package main

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net/http"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/coder/websocket"
)

const (
	jamLife      = 12 * time.Hour
	hostGrace    = 30 * time.Minute
	pingEvery    = 25 * time.Second
	maxGuests    = 40
	maxJams      = 20
	maxSongs     = 1000
	queueWindow  = 300
	hostMessage  = 8 << 20
	guestMessage = 256 << 10
)

type server struct {
	base  string
	mu    sync.Mutex
	jams  map[string]*jam
	tries bucket
}

func newServer(base string) *server {
	return &server{base: base, jams: map[string]*jam{}, tries: bucket{size: 20, perSecond: 0.5}}
}

// bucket limits how often something happens.
type bucket struct {
	mu              sync.Mutex
	size, perSecond float64
	left            float64
	last            time.Time
}

func (b *bucket) take() bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	now := time.Now()
	if b.last.IsZero() {
		b.left = b.size
	} else {
		b.left = min(b.size, b.left+now.Sub(b.last).Seconds()*b.perSecond)
	}
	b.last = now
	if b.left < 1 {
		return false
	}
	b.left--
	return true
}

func secret() string {
	var raw [18]byte
	_, _ = rand.Read(raw[:])
	return base64.RawURLEncoding.EncodeToString(raw[:])
}

// goodSecret reports whether s has the form secret makes.
func goodSecret(s string) bool {
	raw, err := base64.RawURLEncoding.DecodeString(s)
	return err == nil && len(raw) == 18
}

// jam is one host's session. Everything in it, the host's sign-in included, is gone when it ends.
type jam struct {
	key     string
	host    *jellyfin
	views   []string
	expires time.Time

	mu      sync.Mutex
	code    string
	ended   bool
	phone   *peer
	offline time.Time
	guests  map[string]*guest
	banned  map[string]bool
	home    json.RawMessage
	mixes   map[string][]string
	now     json.RawMessage
	queue   []byte
	// queueTurn counts the queues the app has sent, so finding an older one's songs can't replace a newer one.
	queueTurn int
	// known holds everything shown to guests so far. Only these can be opened, played or changed, which keeps films,
	// books and other people's things out of reach even to someone who has an ID.
	known map[string]item
	// lists are the music playlists found on the server: the only things that may be renamed or deleted.
	lists   map[string]bool
	covers  map[string]bool
	addedBy map[string]string
}

type guest struct {
	id, name string
	peers    map[*peer]bool
	limit    bucket
}

// peer is one open WebSocket, written to by one goroutine.
type peer struct {
	out    chan []byte
	cancel context.CancelFunc
}

func (p *peer) send(message []byte) {
	select {
	case p.out <- message:
	default:
		// Too slow to keep up: it reconnects and starts from the current state.
		p.cancel()
	}
}

func (p *peer) write(ctx context.Context, socket *websocket.Conn) {
	defer p.cancel()
	ticker := time.NewTicker(pingEvery)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case message := <-p.out:
			limited, done := context.WithTimeout(ctx, 20*time.Second)
			err := socket.Write(limited, websocket.MessageText, message)
			done()
			if err != nil {
				return
			}
		case <-ticker.C:
			limited, done := context.WithTimeout(ctx, 20*time.Second)
			err := socket.Ping(limited)
			done()
			if err != nil {
				return
			}
		}
	}
}

func pack(fields map[string]any) []byte {
	data, _ := json.Marshal(fields)
	return data
}

func (s *server) find(code string) *jam {
	s.mu.Lock()
	defer s.mu.Unlock()
	j := s.jams[code]
	if j == nil || time.Now().After(j.expires) {
		return nil
	}
	return j
}

func (s *server) sweep(ctx context.Context) {
	ticker := time.NewTicker(time.Minute)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case now := <-ticker.C:
			s.mu.Lock()
			var over []*jam
			for _, j := range s.jams {
				j.mu.Lock()
				gone := j.phone == nil && now.Sub(j.offline) > hostGrace
				j.mu.Unlock()
				if gone || now.After(j.expires) {
					over = append(over, j)
				}
			}
			s.mu.Unlock()
			for _, j := range over {
				s.end(j)
			}
		}
	}
}

func (s *server) end(j *jam) {
	s.mu.Lock()
	j.mu.Lock()
	delete(s.jams, j.code)
	j.ended = true
	phone := j.phone
	peers := j.peersLocked()
	j.guests = map[string]*guest{}
	j.host = nil
	j.mu.Unlock()
	s.mu.Unlock()
	goodbye(peers, "ended")
	if phone != nil {
		goodbye([]*peer{phone}, "ended")
	}
}

// goodbye tells pages why they're being let go, then lets them go.
func goodbye(peers []*peer, why string) {
	for _, p := range peers {
		p.send(pack(map[string]any{"t": why}))
	}
	time.AfterFunc(time.Second, func() {
		for _, p := range peers {
			p.cancel()
		}
	})
}

func (j *jam) peersLocked() []*peer {
	var peers []*peer
	for _, g := range j.guests {
		for p := range g.peers {
			peers = append(peers, p)
		}
	}
	return peers
}

func (j *jam) broadcast(message []byte) {
	j.mu.Lock()
	peers := j.peersLocked()
	j.mu.Unlock()
	for _, p := range peers {
		p.send(message)
	}
}

func (j *jam) toHost(message []byte) bool {
	j.mu.Lock()
	phone := j.phone
	j.mu.Unlock()
	if phone == nil {
		return false
	}
	phone.send(message)
	return true
}

func (j *jam) guestList() []map[string]string {
	j.mu.Lock()
	defer j.mu.Unlock()
	list := []map[string]string{}
	for _, g := range j.guests {
		if len(g.peers) > 0 {
			list = append(list, map[string]string{"id": g.id, "name": g.name})
		}
	}
	sort.Slice(list, func(a, b int) bool {
		if list[a]["name"] != list[b]["name"] {
			return list[a]["name"] < list[b]["name"]
		}
		return list[a]["id"] < list[b]["id"]
	})
	return list
}

func (j *jam) tellGuests() {
	list := j.guestList()
	j.toHost(pack(map[string]any{"t": "guests", "guests": list}))
	// Guest IDs let a page act as that guest, so pages only see names.
	names := make([]string, len(list))
	for i, g := range list {
		names[i] = g["name"]
	}
	j.broadcast(pack(map[string]any{"t": "guests", "guests": names}))
}

// remember makes items ones guests may open and use.
func (j *jam) remember(items ...item) {
	j.mu.Lock()
	defer j.mu.Unlock()
	for _, it := range items {
		if !plainID(it.ID) || kindName(it.Type) == "" {
			continue
		}
		entry := it
		entry.Entry = ""
		if old, ok := j.known[it.ID]; ok && entry.Img == "" {
			entry.Img, entry.Tag = old.Img, old.Tag
		}
		j.known[it.ID] = entry
		if it.Img != "" {
			j.covers[it.Img] = true
		}
		if it.Type == "song" && plainID(it.AlbumID) {
			if _, ok := j.known[it.AlbumID]; !ok {
				j.known[it.AlbumID] = item{
					ID: it.AlbumID, Type: "album", Name: it.Album, AlbumArtist: it.AlbumArtist, Img: it.Img, Tag: it.Tag}
			}
		}
		artists := it.Artists
		if it.AlbumArtist != nil {
			artists = append(artists[:len(artists):len(artists)], *it.AlbumArtist)
		}
		for _, a := range artists {
			if _, ok := j.known[a.ID]; !ok && plainID(a.ID) {
				j.known[a.ID] = item{ID: a.ID, Type: "artist", Name: a.Name, Img: a.ID}
				j.covers[a.ID] = true
			}
		}
	}
}

func kindName(kind string) string {
	switch kind {
	case "song", "album", "artist", "playlist":
		return kind
	}
	return ""
}

func (j *jam) knows(id, kind string) (item, bool) {
	j.mu.Lock()
	defer j.mu.Unlock()
	it, ok := j.known[id]
	return it, ok && (kind == "" || it.Type == kind)
}

// server access for a jam that may have just ended.
func (j *jam) library() (*jellyfin, error) {
	j.mu.Lock()
	defer j.mu.Unlock()
	if j.host == nil {
		return nil, errEnded
	}
	return j.host, nil
}

var errEnded = errors.New("the Jam has ended")

// resolve finds songs by ID, asking the server only for ones not seen yet.
func (j *jam) resolve(ctx context.Context, ids []string) ([]item, error) {
	var missing []string
	asked := map[string]bool{}
	j.mu.Lock()
	for _, id := range ids {
		if _, ok := j.known[id]; !ok && plainID(id) && !asked[id] {
			asked[id] = true
			missing = append(missing, id)
		}
	}
	j.mu.Unlock()
	if len(missing) > 0 {
		host, err := j.library()
		if err != nil {
			return nil, err
		}
		found, err := host.songs(ctx, j.views, missing)
		if err != nil {
			return nil, err
		}
		for _, song := range found {
			j.remember(song)
		}
	}
	songs := make([]item, 0, len(ids))
	j.mu.Lock()
	defer j.mu.Unlock()
	for _, id := range ids {
		if song, ok := j.known[id]; ok && song.Type == "song" {
			songs = append(songs, song)
		}
	}
	return songs, nil
}

// MARK: The host

func (s *server) hostSocket(w http.ResponseWriter, r *http.Request) {
	auth := r.Header.Get("Authorization")
	if auth == "" || len(auth) > 2000 {
		http.Error(w, "sign in", http.StatusUnauthorized)
		return
	}
	if !s.tries.take() {
		http.Error(w, "try again shortly", http.StatusTooManyRequests)
		return
	}
	library, _, err := signIn(r.Context(), s.base, auth)
	if err != nil {
		http.Error(w, "sign in", http.StatusUnauthorized)
		return
	}
	views, err := library.musicViews(r.Context())
	if err != nil || len(views) == 0 {
		http.Error(w, "no music library", http.StatusConflict)
		return
	}
	socket, err := websocket.Accept(w, r, &websocket.AcceptOptions{InsecureSkipVerify: true})
	if err != nil {
		return
	}
	defer socket.CloseNow()
	socket.SetReadLimit(hostMessage)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	var hello struct {
		T, Code, Key string
	}
	first, done := context.WithTimeout(ctx, 15*time.Second)
	_, data, err := socket.Read(first)
	done()
	if err != nil || json.Unmarshal(data, &hello) != nil || hello.T != "hello" {
		return
	}
	j := s.host(library, views, hello.Code, hello.Key)
	if j == nil {
		_ = socket.Write(ctx, websocket.MessageText, pack(map[string]any{"t": "full"}))
		return
	}
	me := &peer{out: make(chan []byte, 256), cancel: cancel}
	j.mu.Lock()
	if j.phone != nil {
		j.phone.cancel()
	}
	j.phone = me
	code := j.code
	j.mu.Unlock()
	me.send(pack(map[string]any{"t": "jam", "code": code, "key": j.key, "expires": j.expires.Unix()}))
	go me.write(ctx, socket)
	j.broadcast(pack(map[string]any{"t": "host", "online": true}))
	j.tellGuests()

	defer func() {
		j.mu.Lock()
		mine := j.phone == me
		if mine {
			j.phone = nil
			j.offline = time.Now()
		}
		j.mu.Unlock()
		if mine {
			j.broadcast(pack(map[string]any{"t": "host", "online": false}))
		}
	}()
	for {
		_, data, err := socket.Read(ctx)
		if err != nil {
			return
		}
		if !s.fromHost(ctx, j, data) {
			// The page's goodbye goes out before the connection closes.
			time.Sleep(500 * time.Millisecond)
			_ = socket.Close(websocket.StatusNormalClosure, "")
			return
		}
	}
}

// host finds the Jam to carry on with, or starts one.
func (s *server) host(library *jellyfin, views []string, code, key string) *jam {
	s.mu.Lock()
	defer s.mu.Unlock()
	// Found by its key rather than its code: an app that lost its connection while making a new link still gives the
	// old code, which must not start working again.
	for _, j := range s.jams {
		if key == "" || subtle.ConstantTimeCompare([]byte(j.key), []byte(key)) != 1 {
			continue
		}
		j.mu.Lock()
		mine := !j.ended && j.host.userID == library.userID && time.Now().Before(j.expires)
		if mine {
			j.host = library
		}
		j.mu.Unlock()
		if mine {
			return j
		}
	}
	if len(s.jams) >= maxJams {
		return nil
	}
	// After a restart here nobody's Jam is remembered. The app's own code and key bring it back, so the link that
	// guests already have keeps working.
	if !goodSecret(code) || !goodSecret(key) || s.jams[code] != nil {
		code, key = secret(), secret()
	}
	now := time.Now()
	j := &jam{
		key: key, host: library, views: views, expires: now.Add(jamLife), code: code,
		offline: now, guests: map[string]*guest{}, banned: map[string]bool{}, mixes: map[string][]string{},
		known: map[string]item{}, lists: map[string]bool{}, covers: map[string]bool{}, addedBy: map[string]string{},
	}
	s.jams[j.code] = j
	return j
}

// fromHost acts on a message from the app, and reports false once the Jam is over.
func (s *server) fromHost(ctx context.Context, j *jam, data []byte) bool {
	var message struct {
		T, Guest, Cid, Error string
		Ok                   bool
		Now                  json.RawMessage
		Home                 json.RawMessage
		Index                int
		IDs                  []string `json:"ids"`
	}
	if json.Unmarshal(data, &message) != nil {
		return true
	}
	switch message.T {
	case "end":
		s.end(j)
		return false
	case "now":
		out := pack(map[string]any{"t": "now", "now": message.Now})
		j.mu.Lock()
		j.now = out
		j.mu.Unlock()
		j.broadcast(out)
	case "queue":
		s.queue(ctx, j, message.Index, message.IDs)
	case "home":
		j.takeHome(ctx, message.Home)
	case "result":
		guestID, id, _ := strings.Cut(message.Cid, "/")
		j.mu.Lock()
		var peers []*peer
		if g := j.guests[guestID]; g != nil {
			for p := range g.peers {
				peers = append(peers, p)
			}
		}
		j.mu.Unlock()
		out := pack(map[string]any{"t": "result", "id": id, "ok": message.Ok, "error": message.Error})
		for _, p := range peers {
			p.send(out)
		}
	case "remove":
		j.mu.Lock()
		j.banned[message.Guest] = true
		var peers []*peer
		if g := j.guests[message.Guest]; g != nil {
			for p := range g.peers {
				peers = append(peers, p)
			}
			delete(j.guests, message.Guest)
		}
		j.mu.Unlock()
		goodbye(peers, "removed")
		j.tellGuests()
	case "relink":
		s.mu.Lock()
		j.mu.Lock()
		delete(s.jams, j.code)
		j.code = secret()
		s.jams[j.code] = j
		peers := j.peersLocked()
		j.guests = map[string]*guest{}
		j.banned = map[string]bool{}
		code := j.code
		j.mu.Unlock()
		s.mu.Unlock()
		goodbye(peers, "ended")
		j.toHost(pack(map[string]any{"t": "jam", "code": code, "key": j.key, "expires": j.expires.Unix()}))
		j.tellGuests()
	}
	return true
}

// queueWaits are the pauses before each try at finding the queue's songs. The app sends a queue once, so a server
// that's slow or away for a moment mustn't lose it.
var queueWaits = []time.Duration{0, 2 * time.Second, 5 * time.Second, 15 * time.Second, 30 * time.Second}

// queue passes on the queue around the song that's on, with who added each song. Songs not seen before are found on
// the server meanwhile, without holding up what else the app says.
func (s *server) queue(ctx context.Context, j *jam, index int, ids []string) {
	if index < 0 || index > len(ids) {
		return
	}
	window := ids[index:min(len(ids), index+queueWindow)]
	j.mu.Lock()
	j.queueTurn++
	turn := j.queueTurn
	j.mu.Unlock()
	if j.showQueue(turn, index, window, len(ids), false) {
		return
	}
	go func() {
		for _, wait := range queueWaits {
			select {
			case <-ctx.Done():
				return
			case <-time.After(wait):
			}
			limited, done := context.WithTimeout(ctx, 20*time.Second)
			_, err := j.resolve(limited, window)
			done()
			// Without an answer the queue still shows, with the names that are known, until there is one.
			if !j.showQueue(turn, index, window, len(ids), true) || err == nil {
				return
			}
		}
	}()
}

// showQueue sends guests the queue, unless the app has sent another since or, when incomplete is false, songs in it
// aren't known yet. It reports whether it did.
func (j *jam) showQueue(turn, index int, window []string, total int, incomplete bool) bool {
	type row struct {
		item
		By string `json:"by,omitempty"`
		At int    `json:"at"`
	}
	rows := make([]row, 0, len(window))
	j.mu.Lock()
	defer j.mu.Unlock()
	if turn != j.queueTurn {
		return false
	}
	for i, id := range window {
		song, ok := j.known[id]
		if !ok {
			if !incomplete {
				return false
			}
			// Something the library no longer has still holds its place.
			song = item{ID: id, Type: "song"}
		}
		rows = append(rows, row{song, j.addedBy[id], index + i})
	}
	j.queue = pack(map[string]any{"t": "queue", "songs": rows, "total": total})
	// Sent while locked, so a newer queue can't overtake it. Sending never waits.
	for _, p := range j.peersLocked() {
		p.send(j.queue)
	}
	return true
}

type mix struct {
	ID       string   `json:"id"`
	Kind     string   `json:"kind"`
	Title    string   `json:"title"`
	Subtitle string   `json:"subtitle"`
	Label    string   `json:"label"`
	Cover    *item    `json:"cover,omitempty"`
	Songs    []string `json:"songs,omitempty"`
}

type home struct {
	Name        string `json:"name"`
	Accent      string `json:"accent"`
	Recents     []item `json:"recents"`
	Added       []item `json:"added"`
	Playlists   []item `json:"playlists"`
	OnRepeat    *item  `json:"onRepeat,omitempty"`
	ArtistMixes []mix  `json:"artistMixes"`
	DailyMixes  []mix  `json:"dailyMixes"`
	Genres      []mix  `json:"genres"`
}

// takeHome keeps the app's Music home for guests, the mixes' songs apart so they load only when opened.
func (j *jam) takeHome(ctx context.Context, data json.RawMessage) {
	var h home
	if json.Unmarshal(data, &h) != nil {
		return
	}
	songs := map[string][]string{}
	var covers []item
	for _, mixes := range [][]mix{h.ArtistMixes, h.DailyMixes, h.Genres} {
		for i := range mixes {
			songs[mixes[i].ID] = mixes[i].Songs
			mixes[i].Songs = nil
			if mixes[i].Cover != nil {
				covers = append(covers, *mixes[i].Cover)
			}
		}
	}
	j.remember(covers...)
	j.remember(h.Recents...)
	j.remember(h.Added...)
	j.remember(h.Playlists...)
	if h.OnRepeat != nil {
		j.remember(*h.OnRepeat)
	}
	out, _ := json.Marshal(h)
	j.mu.Lock()
	j.home, j.mixes = out, songs
	j.mu.Unlock()
	j.broadcast(pack(map[string]any{"t": "home"}))
	// The playlists that may be edited, found on the server rather than taken from the app.
	go func() {
		limited, done := context.WithTimeout(ctx, time.Minute)
		defer done()
		_, _ = j.readPlaylists(limited)
	}()
}

func (j *jam) readPlaylists(ctx context.Context) ([]item, error) {
	host, err := j.library()
	if err != nil {
		return nil, err
	}
	lists, err := host.playlists(ctx, j.views)
	if err != nil {
		return nil, err
	}
	j.remember(lists...)
	j.mu.Lock()
	for _, list := range lists {
		j.lists[list.ID] = true
	}
	j.mu.Unlock()
	return lists, nil
}

// MARK: Guests

// cleanName keeps a guest's name short and printable.
func cleanName(name string) string {
	name = strings.Join(strings.FieldsFunc(name, func(r rune) bool {
		return unicode.IsSpace(r) || !unicode.IsPrint(r)
	}), " ")
	if runes := []rune(name); len(runes) > 24 {
		name = strings.TrimSpace(string(runes[:24]))
	}
	if name == "" {
		return "Guest"
	}
	return name
}

// goodGuestID reports whether id is one the page made for itself: long and random.
func goodGuestID(id string) bool {
	if len(id) < 16 || len(id) > 64 {
		return false
	}
	for _, c := range id {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z') {
			return false
		}
	}
	return true
}

func (s *server) guestSocket(w http.ResponseWriter, r *http.Request) {
	j := s.find(r.PathValue("code"))
	id := r.URL.Query().Get("g")
	if !goodGuestID(id) {
		http.Error(w, "bad request", http.StatusBadRequest)
		return
	}
	// The link itself is the permission, so any page that has it may connect.
	socket, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		InsecureSkipVerify: true, CompressionMode: websocket.CompressionContextTakeover})
	if err != nil {
		return
	}
	defer socket.CloseNow()
	socket.SetReadLimit(guestMessage)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	refuse := func(why string) {
		limited, done := context.WithTimeout(ctx, 5*time.Second)
		defer done()
		_ = socket.Write(limited, websocket.MessageText, pack(map[string]any{"t": why}))
		_ = socket.Close(websocket.StatusNormalClosure, "")
	}
	if j == nil {
		refuse("ended")
		return
	}
	me := &peer{out: make(chan []byte, 64), cancel: cancel}
	j.mu.Lock()
	why := ""
	g := j.guests[id]
	switch {
	case j.ended:
		why = "ended"
	case j.banned[id]:
		why = "removed"
	case g == nil && len(j.guests) >= maxGuests:
		why = "full"
	}
	if why != "" {
		j.mu.Unlock()
		refuse(why)
		return
	}
	if g == nil {
		g = &guest{id: id, peers: map[*peer]bool{}, limit: bucket{size: 30, perSecond: 6}}
		j.guests[id] = g
	}
	g.name = cleanName(r.URL.Query().Get("n"))
	g.peers[me] = true
	online := j.phone != nil
	now, queue := j.now, j.queue
	j.mu.Unlock()

	me.send(pack(map[string]any{"t": "host", "online": online}))
	if now != nil {
		me.send(now)
	}
	if queue != nil {
		me.send(queue)
	}
	go me.write(ctx, socket)
	j.tellGuests()
	defer func() {
		j.mu.Lock()
		delete(g.peers, me)
		if len(g.peers) == 0 && j.guests[id] == g {
			delete(j.guests, id)
		}
		j.mu.Unlock()
		j.tellGuests()
	}()
	for {
		_, data, err := socket.Read(ctx)
		if err != nil {
			return
		}
		if problem := j.command(g, data); problem.why != "" {
			me.send(pack(map[string]any{"t": "result", "id": problem.id, "ok": false, "error": problem.why}))
		}
	}
}

type trouble struct{ id, why string }

type command struct {
	T       string    `json:"t"`
	ID      string    `json:"id"`
	A       string    `json:"a"`
	Songs   []string  `json:"songs"`
	Item    string    `json:"item"`
	Start   int       `json:"start"`
	Shuffle bool      `json:"shuffle"`
	Index   int       `json:"index"`
	To      int       `json:"to"`
	Ms      int64     `json:"ms"`
	Minutes int       `json:"minutes"`
	On      bool      `json:"on"`
	Gains   []float64 `json:"gains"`
}

// command checks what a guest asked for and passes it to the app.
func (j *jam) command(g *guest, data []byte) trouble {
	var c command
	if json.Unmarshal(data, &c) != nil || c.T != "cmd" || len(c.ID) > 40 {
		return trouble{}
	}
	if !g.limit.take() {
		return trouble{c.ID, "slow"}
	}
	// The same guest opening the page again under another name changes it.
	j.mu.Lock()
	name := g.name
	j.mu.Unlock()
	out := map[string]any{
		"t": "cmd", "cid": g.id + "/" + c.ID, "guest": g.id, "name": name, "a": c.A,
	}
	switch c.A {
	case "resume", "pause", "next", "previous", "shuffle", "repeat", "surprise", "dj", "stop":
	case "seek":
		if c.Ms < 0 {
			return trouble{c.ID, "bad"}
		}
		out["ms"] = c.Ms
	case "sleep":
		if c.Minutes < 0 || c.Minutes > 600 {
			return trouble{c.ID, "bad"}
		}
		out["minutes"] = c.Minutes
	case "eq":
		if len(c.Gains) != 6 {
			return trouble{c.ID, "bad"}
		}
		for i := range c.Gains {
			c.Gains[i] = max(-12, min(12, c.Gains[i]))
		}
		out["on"], out["gains"] = c.On, c.Gains
	case "jump", "remove", "move":
		if c.Index < 0 || c.To < 0 || !plainID(c.Item) {
			return trouble{c.ID, "bad"}
		}
		out["index"], out["item"], out["to"] = c.Index, c.Item, c.To
	case "mix", "shuffleArtist":
		it, ok := j.knows(c.Item, "")
		if !ok || c.A == "shuffleArtist" && it.Type != "artist" {
			return trouble{c.ID, "missing"}
		}
		out["songs"] = []item{it}
	case "play", "playNext", "addToQueue":
		if len(c.Songs) == 0 || len(c.Songs) > maxSongs || c.Start < 0 || c.Start >= len(c.Songs) {
			return trouble{c.ID, "bad"}
		}
		// Songs already shown come from memory, so a tap costs the app no request of its own.
		songs := make([]item, 0, len(c.Songs))
		start := 0
		for i, id := range c.Songs {
			song, ok := j.knows(id, "song")
			if !ok {
				continue
			}
			if i == c.Start {
				start = len(songs)
			}
			songs = append(songs, song)
		}
		if len(songs) == 0 {
			return trouble{c.ID, "missing"}
		}
		j.mu.Lock()
		if c.A == "play" {
			j.addedBy = map[string]string{}
		}
		for _, song := range songs {
			j.addedBy[song.ID] = name
		}
		j.mu.Unlock()
		out["songs"], out["start"], out["shuffle"] = songs, start, c.Shuffle
	default:
		return trouble{c.ID, "bad"}
	}
	if !j.toHost(pack(out)) {
		return trouble{c.ID, "away"}
	}
	j.announce(name, c, out)
	return trouble{}
}

// announce lets everyone see what someone just did, for the changes that matter to others.
func (j *jam) announce(name string, c command, out map[string]any) {
	title := ""
	if songs, ok := out["songs"].([]item); ok && len(songs) > 0 {
		at, _ := out["start"].(int)
		title = songs[at].Name
		if c.A != "play" && len(songs) > 1 {
			title = ""
		}
	}
	switch c.A {
	case "play", "playNext", "addToQueue", "next", "previous", "mix", "surprise", "dj", "shuffleArtist":
		count := len(c.Songs)
		j.broadcast(pack(map[string]any{"t": "did", "by": name, "a": c.A, "title": title, "count": count}))
	}
}
