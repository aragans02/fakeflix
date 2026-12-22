package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"
)

func id(n int) string { return fmt.Sprintf("%032x", n) }

const (
	musicView = 1
	albumID   = 10
	artistID  = 11
	songA     = 20
	songB     = 21
	film      = 30
	mixList   = 40
	bookList  = 41
	repeatID  = 42
	chapter   = 50
)

// standIn is a small Jellyfin that records the changes it's asked for.
type standIn struct {
	*httptest.Server
	mu      sync.Mutex
	changes []string
	// failures is how many times looking up songs by ID fails before it works.
	failures int
	// gone is a playlist that's listed but can't be opened.
	gone string
}

func (s *standIn) fails() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.failures > 0 {
		s.failures--
		return true
	}
	return false
}

func (s *standIn) made() []string {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]string(nil), s.changes...)
}

func jellyfinStandIn(t *testing.T) *standIn {
	t.Helper()
	song := func(n int, name string) string {
		return fmt.Sprintf(`{"Id":"%s","Type":"Audio","Name":"%s","AlbumId":"%s","Album":"Tides","AlbumPrimaryImageTag":"t",
			"ArtistItems":[{"Id":"%s","Name":"Wren"}],"PlaylistItemId":"%s"}`, id(n), name, id(albumID), id(artistID), id(n+100))
	}
	songs := map[string]string{id(songA): song(songA, "One"), id(songB): song(songB, "Two")}
	s := &standIn{}
	s.Server = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if !strings.Contains(r.Header.Get("Authorization"), `Token="good"`) {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		if r.Method != http.MethodGet {
			s.mu.Lock()
			s.changes = append(s.changes, r.Method+" "+r.URL.Path)
			s.mu.Unlock()
			if r.URL.Path == "/Playlists" {
				fmt.Fprintf(w, `{"Id":"%s"}`, id(99))
			}
			return
		}
		list := func(items ...string) {
			fmt.Fprintf(w, `{"Items":[%s],"TotalRecordCount":%d}`, strings.Join(items, ","), len(items))
		}
		query := r.URL.Query()
		switch {
		case r.URL.Path == "/Users/Me":
			fmt.Fprintf(w, `{"Id":"%s","Name":"Sam"}`, id(5))
		case r.URL.Path == "/UserViews":
			list(fmt.Sprintf(`{"Id":"%s","CollectionType":"music"}`, id(musicView)),
				fmt.Sprintf(`{"Id":"%s","CollectionType":"movies"}`, id(2)))
		case r.URL.Path == "/Items" && query.Get("includeItemTypes") == "Playlist":
			list(fmt.Sprintf(`{"Id":"%s","Type":"Playlist","Name":"Sunday"}`, id(mixList)),
				fmt.Sprintf(`{"Id":"%s","Type":"Playlist","Name":"Chapters"}`, id(bookList)),
				fmt.Sprintf(`{"Id":"%s","Type":"Playlist","Name":"On Repeat"}`, id(repeatID)))
		case r.URL.Path == "/Playlists/"+id(bookList)+"/Items":
			list(song(chapter, "Chapter 1"))
		case s.gone != "" && r.URL.Path == "/Playlists/"+s.gone+"/Items":
			w.WriteHeader(http.StatusNotFound)
		case strings.HasPrefix(r.URL.Path, "/Playlists/"):
			list(songs[id(songA)])
		case r.URL.Path == "/Items" && query.Get("ids") != "" && s.fails():
			w.WriteHeader(http.StatusServiceUnavailable)
		case r.URL.Path == "/Items" && query.Get("ids") != "":
			var found []string
			for _, one := range strings.Split(query.Get("ids"), ",") {
				if songs[one] != "" && query.Get("parentId") == id(musicView) {
					found = append(found, songs[one])
				}
			}
			list(found...)
		case r.URL.Path == "/Items" && query.Get("includeItemTypes") == "Audio":
			// A server that ignores the filter must not put films in front of guests.
			list(songs[id(songA)], songs[id(songB)], fmt.Sprintf(`{"Id":"%s","Type":"Movie","Name":"Film"}`, id(film)))
		default:
			list()
		}
	}))
	t.Cleanup(s.Close)
	return s
}

type line struct {
	t      *testing.T
	socket *websocket.Conn
}

func (l line) send(message string) {
	l.t.Helper()
	if err := l.socket.Write(l.t.Context(), websocket.MessageText, []byte(message)); err != nil {
		l.t.Fatal(err)
	}
}

// next waits for a message of one kind, passing over others.
func (l line) next(kind string) map[string]any {
	l.t.Helper()
	ctx, done := context.WithTimeout(l.t.Context(), 5*time.Second)
	defer done()
	for {
		_, data, err := l.socket.Read(ctx)
		if err != nil {
			l.t.Fatalf("waiting for %q: %v", kind, err)
		}
		var message map[string]any
		_ = json.Unmarshal(data, &message)
		if message["t"] == kind {
			return message
		}
	}
}

type stage struct {
	t       *testing.T
	library *standIn
	relay   *httptest.Server
}

func newStage(t *testing.T) *stage {
	library := jellyfinStandIn(t)
	relay := httptest.NewServer(newServer(library.URL).routes())
	t.Cleanup(relay.Close)
	return &stage{t, library, relay}
}

func (s *stage) dial(path string, header http.Header) (line, *http.Response, error) {
	socket, response, err := websocket.Dial(s.t.Context(), s.relay.URL+path, &websocket.DialOptions{HTTPHeader: header})
	if err == nil {
		socket.SetReadLimit(1 << 20)
		s.t.Cleanup(func() { _ = socket.CloseNow() })
	}
	return line{s.t, socket}, response, err
}

func (s *stage) host(hello string) (line, string, string) {
	s.t.Helper()
	phone, _, err := s.dial("/jam/host", http.Header{"Authorization": {`MediaBrowser Token="good"`}})
	if err != nil {
		s.t.Fatal(err)
	}
	phone.send(hello)
	jam := phone.next("jam")
	return phone, jam["code"].(string), jam["key"].(string)
}

const tess = "aaaaaaaaaaaaaaaaaaaaaaaa"

func (s *stage) guest(code, guest, name string) line {
	s.t.Helper()
	page, _, err := s.dial("/jam/"+code+"/ws?g="+guest+"&n="+name, nil)
	if err != nil {
		s.t.Fatal(err)
	}
	return page
}

func (s *stage) ask(method, code, path, body string) (int, map[string]any) {
	s.t.Helper()
	request, _ := http.NewRequest(method, s.relay.URL+"/jam/"+code+"/api/"+path, strings.NewReader(body))
	request.Header.Set("X-Jam-Guest", tess)
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		s.t.Fatal(err)
	}
	defer response.Body.Close()
	var out map[string]any
	_ = json.NewDecoder(response.Body).Decode(&out)
	return response.StatusCode, out
}

func TestOnlyAnAccountCanHost(t *testing.T) {
	s := newStage(t)
	for _, auth := range []string{"", `MediaBrowser Token="bad"`} {
		_, response, err := s.dial("/jam/host", http.Header{"Authorization": {auth}})
		if err == nil || response.StatusCode != http.StatusUnauthorized {
			t.Errorf("%q was let in", auth)
		}
	}
}

func TestCommandReachesThePhoneAndIsAnswered(t *testing.T) {
	s := newStage(t)
	phone, code, _ := s.host(`{"t":"hello"}`)
	page := s.guest(code, tess, "Tess")
	if status, _ := s.ask("GET", code, "songs", ""); status != 200 {
		t.Fatal(status)
	}
	page.send(`{"t":"cmd","id":"7","a":"play","songs":["` + id(film) + `","` + id(songA) + `","` + id(songB) + `"],"start":2}`)
	command := phone.next("cmd")
	songs := command["songs"].([]any)
	if len(songs) != 2 || command["start"] != 1.0 || command["name"] != "Tess" {
		t.Fatalf("the film should be left out and the start kept on the same song: %v", command)
	}
	phone.send(`{"t":"result","cid":"` + command["cid"].(string) + `","ok":true}`)
	if result := page.next("result"); result["id"] != "7" || result["ok"] != true {
		t.Fatal(result)
	}
	phone.send(`{"t":"queue","index":1,"ids":["` + id(songA) + `","` + id(songB) + `"]}`)
	queue := page.next("queue")
	first := queue["songs"].([]any)[0].(map[string]any)
	if first["id"] != id(songB) || first["at"] != 1.0 || first["by"] != "Tess" || queue["total"] != 2.0 {
		t.Fatal(queue)
	}
}

func TestBadCommandsStopHere(t *testing.T) {
	s := newStage(t)
	_, code, _ := s.host(`{"t":"hello"}`)
	page := s.guest(code, tess, "Tess")
	for _, command := range []string{
		`"a":"format"`, `"a":"seek","ms":-1`, `"a":"eq","gains":[1]`, `"a":"play","songs":[]`, `"a":"jump","item":"../x"`,
		`"a":"play","songs":["` + id(film) + `"]`, `"a":"mix","item":"` + id(film) + `"`,
	} {
		page.send(`{"t":"cmd","id":"1",` + command + `}`)
		if result := page.next("result"); result["ok"] != false {
			t.Errorf("%s was accepted", command)
		}
	}
}

func TestOnlyMusicPlaylistsCanBeChanged(t *testing.T) {
	s := newStage(t)
	_, code, _ := s.host(`{"t":"hello"}`)
	_, lists := s.ask("GET", code, "playlists", "")
	if len(lists["items"].([]any)) != 2 {
		t.Fatalf("the audiobook playlist should be left out: %v", lists)
	}
	for _, target := range []int{bookList, repeatID, film, albumID, musicView} {
		if status, _ := s.ask("POST", code, "playlist/"+id(target)+"/delete", "{}"); status != 404 {
			t.Errorf("deleting %d answered %d", target, status)
		}
	}
	if status, _ := s.ask("POST", code, "favourite/"+id(film), `{"on":true}`); status != 404 {
		t.Errorf("a film could be made a favourite: %d", status)
	}
	if changes := s.library.made(); len(changes) != 0 {
		t.Fatalf("the server was changed: %v", changes)
	}
	if status, _ := s.ask("POST", code, "playlist/"+id(mixList)+"/delete", "{}"); status != 200 {
		t.Fatal(status)
	}
	if changes := s.library.made(); len(changes) != 1 || changes[0] != "DELETE /Items/"+id(mixList) {
		t.Fatal(changes)
	}
}

func TestRemovedGuestStaysOut(t *testing.T) {
	s := newStage(t)
	phone, code, _ := s.host(`{"t":"hello"}`)
	page := s.guest(code, tess, "Tess")
	page.next("host")
	phone.send(`{"t":"remove","guest":"` + tess + `"}`)
	page.next("removed")
	s.guest(code, tess, "Tess").next("removed")
	if status, _ := s.ask("GET", code, "songs", ""); status != http.StatusForbidden {
		t.Fatal(status)
	}
}

func TestNewLinkAndEndCloseTheOldOne(t *testing.T) {
	s := newStage(t)
	phone, code, _ := s.host(`{"t":"hello"}`)
	page := s.guest(code, tess, "Tess")
	page.next("host")
	phone.send(`{"t":"relink"}`)
	fresh := phone.next("jam")["code"].(string)
	page.next("ended")
	if status, _ := s.ask("GET", code, "songs", ""); status != http.StatusGone || fresh == code {
		t.Fatal(status)
	}
	page = s.guest(fresh, tess, "Tess")
	page.next("host")
	phone.send(`{"t":"end"}`)
	page.next("ended")
	if status, _ := s.ask("GET", fresh, "songs", ""); status != http.StatusGone {
		t.Fatal(status)
	}
}

func TestPhoneComesBackToTheSameJam(t *testing.T) {
	s := newStage(t)
	phone, code, key := s.host(`{"t":"hello"}`)
	page := s.guest(code, tess, "Tess")
	page.next("host")
	_ = phone.socket.CloseNow()
	if page.next("host")["online"] != false {
		t.Fatal("guests should hear the phone has gone")
	}
	if _, again, _ := s.host(`{"t":"hello","code":"` + code + `","key":"` + key + `"}`); again != code {
		t.Fatal("the link changed")
	}
	// Someone with only the link can't take the Jam over.
	if _, other, _ := s.host(`{"t":"hello","code":"` + code + `","key":"` + secret() + `"}`); other == code {
		t.Fatal("the wrong key was accepted")
	}
	// The service restarted, so it has no memory of the Jam.
	restarted := newStage(t)
	if _, again, _ := restarted.host(`{"t":"hello","code":"` + code + `","key":"` + key + `"}`); again != code {
		t.Fatal("the link should survive a restart")
	}
}

func TestNewLinkMissedByThePhoneLeavesTheOldOneClosed(t *testing.T) {
	s := newStage(t)
	phone, code, key := s.host(`{"t":"hello"}`)
	phone.send(`{"t":"relink"}`)
	fresh := phone.next("jam")["code"].(string)
	_ = phone.socket.CloseNow()
	// The phone dropped before it heard, so it still gives the old code.
	if _, again, _ := s.host(`{"t":"hello","code":"` + code + `","key":"` + key + `"}`); again != fresh {
		t.Fatal("the phone should be told the new link")
	}
	if status, _ := s.ask("GET", code, "songs", ""); status != http.StatusGone {
		t.Fatalf("the old link works again: %d", status)
	}
}

func TestQueueSurvivesAServerThatFailsForAMoment(t *testing.T) {
	waits := queueWaits
	queueWaits = []time.Duration{0, 10 * time.Millisecond, 10 * time.Millisecond}
	t.Cleanup(func() { queueWaits = waits })
	s := newStage(t)
	s.library.failures = 1
	phone, code, _ := s.host(`{"t":"hello"}`)
	page := s.guest(code, tess, "Tess")
	page.next("host")
	phone.send(`{"t":"queue","index":0,"ids":["` + id(songA) + `"]}`)
	name := func(queue map[string]any) any { return queue["songs"].([]any)[0].(map[string]any)["name"] }
	if first := name(page.next("queue")); first != "" {
		t.Fatalf("the song should hold its place without a name: %v", first)
	}
	if second := name(page.next("queue")); second != "One" {
		t.Fatalf("the song should have its name once the server answers: %v", second)
	}
}

func TestOldQueueDoesNotReplaceANewerOne(t *testing.T) {
	j := &jam{known: map[string]item{id(songA): {ID: id(songA), Type: "song"}}, queueTurn: 2}
	if j.showQueue(1, 0, []string{id(songA)}, 1, true) || j.queue != nil {
		t.Fatal("an older queue was shown")
	}
	if !j.showQueue(2, 0, []string{id(songA)}, 1, false) {
		t.Fatal("the newest queue should show")
	}
}

func TestAPlaylistThatHasGoneLeavesTheOthers(t *testing.T) {
	s := newStage(t)
	s.library.gone = id(repeatID)
	_, code, _ := s.host(`{"t":"hello"}`)
	status, lists := s.ask("GET", code, "playlists", "")
	if status != 200 || len(lists["items"].([]any)) != 1 {
		t.Fatalf("%d %v", status, lists)
	}
}

func TestNames(t *testing.T) {
	for given, want := range map[string]string{
		"  Tess \n B ": "Tess B", "": "Guest", "\u202e\x00": "Guest", strings.Repeat("a", 60): strings.Repeat("a", 24),
	} {
		if got := cleanName(given); got != want {
			t.Errorf("%q became %q", given, got)
		}
	}
}
