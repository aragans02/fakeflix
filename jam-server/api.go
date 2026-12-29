package main

import (
	"compress/gzip"
	"context"
	"embed"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"unicode/utf8"
)

//go:embed web
var web embed.FS

func (s *server) routes() http.Handler {
	mux := http.NewServeMux()
	assets, _ := fs.Sub(web, "web")
	files := http.StripPrefix("/jam/assets/", http.FileServerFS(assets))
	page := zipped(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-cache")
		w.Header().Set("Etag", assetTag)
		files.ServeHTTP(w, r)
	}))
	mux.HandleFunc("GET /jam/health", func(w http.ResponseWriter, _ *http.Request) {
		answer(w, map[string]any{"jam": 1}, nil)
	})
	mux.HandleFunc("GET /jam/host", s.hostSocket)
	mux.HandleFunc("GET /jam/{code}/ws", s.guestSocket)
	mux.Handle("GET /jam/{code}", zipped(http.HandlerFunc(s.pageFile)))
	mux.Handle("GET /jam/{code}/{$}", http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, "/jam/"+url.PathEscape(r.PathValue("code")), http.StatusFound)
	}))

	api := func(pattern string, handle func(*http.Request, *jam) (any, error)) {
		method, path, _ := strings.Cut(pattern, " ")
		mux.Handle(method+" /jam/{code}/api/"+path, zipped(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			j, why := s.allowed(r)
			if j == nil {
				w.WriteHeader(why)
				return
			}
			r.Body = http.MaxBytesReader(w, r.Body, 256<<10)
			result, err := handle(r, j)
			answer(w, result, err)
		})))
	}
	api("GET home", func(_ *http.Request, j *jam) (any, error) {
		j.mu.Lock()
		defer j.mu.Unlock()
		if j.home == nil {
			return map[string]any{"waiting": true}, nil
		}
		return j.home, nil
	})
	api("GET mix", getMix)
	api("GET albums", getAlbums)
	api("GET artists", getArtists)
	api("GET songs", getSongs)
	api("GET recent", getRecent)
	api("GET album/{id}", getAlbum)
	api("GET artist/{id}", getArtist)
	api("GET playlists", func(r *http.Request, j *jam) (any, error) {
		lists, err := j.readPlaylists(r.Context())
		return map[string]any{"items": lists}, err
	})
	api("GET playlist/{id}", getPlaylist)
	api("GET favourites", getFavourites)
	api("GET search", getSearch)
	api("GET lyrics/{id}", func(r *http.Request, j *jam) (any, error) {
		song, host, err := j.open(r, "song")
		if err != nil {
			return nil, err
		}
		lines, err := host.lyrics(r.Context(), song.ID)
		return map[string]any{"lines": lines}, err
	})
	api("POST favourite/{id}", postFavourite)
	api("POST playlists", postPlaylist)
	api("POST playlist/{id}/{change}", changePlaylist)
	mux.HandleFunc("GET /jam/{code}/img/{id}", s.image)
	// The page's own files sit where a Jam's code would, so they're picked out before the routes are matched.
	return secured(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/jam/assets/") && r.Method == http.MethodGet {
			page.ServeHTTP(w, r)
			return
		}
		mux.ServeHTTP(w, r)
	}))
}

var assetTag = `"` + secret() + `"`

func secured(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		h := w.Header()
		h.Set("X-Content-Type-Options", "nosniff")
		h.Set("Referrer-Policy", "no-referrer")
		h.Set("X-Frame-Options", "DENY")
		h.Set("X-Robots-Tag", "noindex, nofollow")
		h.Set("Content-Security-Policy",
			"default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; "+
				"connect-src 'self' ws: wss:; manifest-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
		next.ServeHTTP(w, r)
	})
}

func (s *server) pageFile(w http.ResponseWriter, _ *http.Request) {
	data, _ := web.ReadFile("web/index.html")
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache")
	_, _ = w.Write(data)
}

// allowed finds the Jam a request belongs to, if the guest making it is still welcome. The guest header also keeps
// other sites from sending changes, since a browser won't add it across sites.
func (s *server) allowed(r *http.Request) (*jam, int) {
	j := s.find(r.PathValue("code"))
	if j == nil {
		return nil, http.StatusGone
	}
	id := r.Header.Get("X-Jam-Guest")
	j.mu.Lock()
	defer j.mu.Unlock()
	if !goodGuestID(id) || j.banned[id] {
		return nil, http.StatusForbidden
	}
	if g := j.guests[id]; g != nil && !g.limit.take() {
		return nil, http.StatusTooManyRequests
	}
	return j, 0
}

var (
	errMissing = errors.New("missing")
	errBad     = errors.New("bad request")
)

func answer(w http.ResponseWriter, result any, err error) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	switch {
	case err == nil:
		_ = json.NewEncoder(w).Encode(result)
		return
	case errors.Is(err, errMissing), errors.Is(err, statusError(404)):
		w.WriteHeader(http.StatusNotFound)
	case errors.Is(err, errBad):
		w.WriteHeader(http.StatusBadRequest)
	case errors.Is(err, errEnded):
		w.WriteHeader(http.StatusGone)
	default:
		w.WriteHeader(http.StatusBadGateway)
	}
	_, _ = io.WriteString(w, "{}")
}

type zipWriter struct {
	http.ResponseWriter
	zip *gzip.Writer
}

func (z zipWriter) Write(data []byte) (int, error) { return z.zip.Write(data) }

func (z zipWriter) WriteHeader(status int) {
	z.Header().Del("Content-Length")
	z.ResponseWriter.WriteHeader(status)
}

func zipped(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Add("Vary", "Accept-Encoding")
		if !strings.Contains(r.Header.Get("Accept-Encoding"), "gzip") || r.Header.Get("Range") != "" ||
			r.Header.Get("If-None-Match") != "" {
			next.ServeHTTP(w, r)
			return
		}
		w.Header().Set("Content-Encoding", "gzip")
		zip, _ := gzip.NewWriterLevel(w, 5)
		defer zip.Close()
		next.ServeHTTP(zipWriter{w, zip}, r)
	})
}

// open finds the item a request names, if it's of the right kind and has been shown to guests.
func (j *jam) open(r *http.Request, kind string) (item, *jellyfin, error) {
	it, ok := j.knows(r.PathValue("id"), kind)
	if !ok {
		return item{}, nil, errMissing
	}
	host, err := j.library()
	return it, host, err
}

const pageSize = 100

func offset(r *http.Request) string {
	n, err := strconv.Atoi(r.URL.Query().Get("from"))
	if err != nil || n < 0 {
		n = 0
	}
	return strconv.Itoa(n)
}

func term(r *http.Request) string {
	q := strings.TrimSpace(r.URL.Query().Get("q"))
	if len(q) > 100 {
		q = strings.ToValidUTF8(q[:100], "")
	}
	return q
}

// view is the library to list. The app shows the first music library, so guests do too.
func (j *jam) view() string { return j.views[0] }

func (j *jam) paged(r *http.Request, types string, more url.Values) (any, error) {
	host, err := j.library()
	if err != nil {
		return nil, err
	}
	more.Set("startIndex", offset(r))
	more.Set("limit", strconv.Itoa(pageSize))
	if q := term(r); q != "" {
		more.Set("searchTerm", q)
	}
	items, total, err := host.items(r.Context(), j.view(), types, more)
	j.remember(items...)
	return map[string]any{"items": items, "total": total}, err
}

func getAlbums(r *http.Request, j *jam) (any, error) {
	sorts := map[string][2]string{
		"name": {"SortName", "Ascending"}, "artist": {"AlbumArtist,SortName", "Ascending"},
		"added": {"DateCreated", "Descending"}, "year": {"ProductionYear,SortName", "Descending"},
	}
	sort, ok := sorts[r.URL.Query().Get("sort")]
	if !ok {
		sort = sorts["name"]
	}
	return j.paged(r, "MusicAlbum", url.Values{"sortBy": {sort[0]}, "sortOrder": {sort[1]}})
}

func getSongs(r *http.Request, j *jam) (any, error) {
	return j.paged(r, "Audio", url.Values{"sortBy": {"SortName"}, "sortOrder": {"Ascending"}})
}

func getRecent(r *http.Request, j *jam) (any, error) {
	host, err := j.library()
	if err != nil {
		return nil, err
	}
	songs, _, err := host.items(r.Context(), j.view(), "Audio",
		url.Values{"sortBy": {"DatePlayed"}, "sortOrder": {"Descending"}, "filters": {"IsPlayed"}, "limit": {"30"}})
	j.remember(songs...)
	return map[string]any{"items": songs}, err
}

func (j *jam) artists(ctx context.Context, host *jellyfin, more url.Values) ([]item, int, error) {
	query := url.Values{
		"userId": {host.userID}, "parentId": {j.view()}, "fields": {listFields}, "sortBy": {"SortName"},
		"enableUserData": {"true"}, "imageTypeLimit": {"1"},
	}
	for key, values := range more {
		query[key] = values
	}
	found, total, err := host.list(ctx, "/Artists", query)
	j.remember(found...)
	return found, total, err
}

func getArtists(r *http.Request, j *jam) (any, error) {
	host, err := j.library()
	if err != nil {
		return nil, err
	}
	more := url.Values{"startIndex": {offset(r)}, "limit": {strconv.Itoa(pageSize)}}
	if q := term(r); q != "" {
		more.Set("searchTerm", q)
	}
	found, total, err := j.artists(r.Context(), host, more)
	return map[string]any{"items": found, "total": total}, err
}

func getAlbum(r *http.Request, j *jam) (any, error) {
	album, host, err := j.open(r, "album")
	if err != nil {
		return nil, err
	}
	songs, _, err := host.items(r.Context(), album.ID, "Audio",
		url.Values{"sortBy": {"ParentIndexNumber,IndexNumber,SortName"}, "sortOrder": {"Ascending"}})
	if err != nil {
		return nil, err
	}
	j.remember(songs...)
	if details, _, err := host.items(r.Context(), j.view(), "MusicAlbum", url.Values{"ids": {album.ID}}); err == nil &&
		len(details) == 1 {
		album = details[0]
		j.remember(album)
	}
	return map[string]any{"album": album, "songs": songs}, nil
}

func getArtist(r *http.Request, j *jam) (any, error) {
	artist, host, err := j.open(r, "artist")
	if err != nil {
		return nil, err
	}
	albums, _, err := host.items(r.Context(), j.view(), "MusicAlbum",
		url.Values{"albumArtistIds": {artist.ID}, "sortBy": {"ProductionYear,SortName"}, "sortOrder": {"Descending"}})
	if err != nil {
		return nil, err
	}
	j.remember(albums...)
	var details dto
	if host.call(r.Context(), "GET", "/Items/"+artist.ID, url.Values{"userId": {host.userID}}, nil, &details) == nil {
		if full, ok := details.short(); ok && full.Type == "artist" {
			artist = full
			j.remember(artist)
		}
	}
	return map[string]any{"artist": artist, "albums": albums}, nil
}

func getPlaylist(r *http.Request, j *jam) (any, error) {
	list, host, err := j.open(r, "playlist")
	if err != nil {
		return nil, err
	}
	songs, err := host.playlistSongs(r.Context(), list.ID)
	if err != nil {
		return nil, err
	}
	j.remember(songs...)
	return map[string]any{"playlist": list, "songs": songs}, nil
}

func getMix(r *http.Request, j *jam) (any, error) {
	j.mu.Lock()
	ids, ok := j.mixes[r.URL.Query().Get("id")]
	j.mu.Unlock()
	if !ok {
		return nil, errMissing
	}
	songs, err := j.resolve(r.Context(), ids)
	return map[string]any{"songs": songs}, err
}

func getFavourites(r *http.Request, j *jam) (any, error) {
	host, err := j.library()
	if err != nil {
		return nil, err
	}
	only := func() url.Values { return url.Values{"isFavorite": {"true"}, "sortBy": {"SortName"}} }
	songs, _, err := host.items(r.Context(), j.view(), "Audio", only())
	if err != nil {
		return nil, err
	}
	albums, _, err := host.items(r.Context(), j.view(), "MusicAlbum", only())
	if err != nil {
		return nil, err
	}
	artists, _, err := j.artists(r.Context(), host, url.Values{"isFavorite": {"true"}})
	if err != nil {
		return nil, err
	}
	j.remember(songs...)
	j.remember(albums...)
	return map[string]any{"songs": songs, "albums": albums, "artists": artists}, nil
}

func getSearch(r *http.Request, j *jam) (any, error) {
	q := term(r)
	if q == "" || !utf8.ValidString(q) {
		return map[string]any{"items": []item{}}, nil
	}
	host, err := j.library()
	if err != nil {
		return nil, err
	}
	var found []item
	for _, view := range j.views {
		items, _, err := host.items(r.Context(), view, "MusicArtist,MusicAlbum,Audio",
			url.Values{"searchTerm": {q}, "limit": {"80"}})
		if err != nil {
			return nil, err
		}
		found = append(found, items...)
	}
	artists, _, err := j.artists(r.Context(), host, url.Values{"searchTerm": {q}, "limit": {"10"}})
	if err != nil {
		return nil, err
	}
	seen := map[string]bool{}
	for _, it := range found {
		seen[it.ID] = true
	}
	for _, it := range artists {
		if !seen[it.ID] {
			found = append(found, it)
		}
	}
	j.mu.Lock()
	for id := range j.lists {
		if list, ok := j.known[id]; ok && strings.Contains(strings.ToLower(list.Name), strings.ToLower(q)) {
			found = append(found, list)
		}
	}
	j.mu.Unlock()
	j.remember(found...)
	return map[string]any{"items": found}, nil
}

// MARK: Changes

func (j *jam) changed(what, id string, on bool) {
	j.toHost(pack(map[string]any{"t": "changed", "what": what, "item": id, "on": on}))
	j.broadcast(pack(map[string]any{"t": "changed", "what": what, "item": id, "on": on}))
}

func postFavourite(r *http.Request, j *jam) (any, error) {
	it, host, err := j.open(r, "")
	if err != nil {
		return nil, err
	}
	var body struct{ On bool }
	if json.NewDecoder(r.Body).Decode(&body) != nil {
		return nil, errBad
	}
	method := "DELETE"
	if body.On {
		method = "POST"
	}
	path := "/UserFavoriteItems/" + it.ID
	if err := host.call(r.Context(), method, path, url.Values{"userId": {host.userID}}, nil, nil); err != nil {
		return nil, err
	}
	it.Fav = body.On
	j.remember(it)
	j.changed("favourite", it.ID, body.On)
	return map[string]any{"on": body.On}, nil
}

// known songs among ids, for adding to a playlist.
func (j *jam) songIDs(ids []string) ([]string, error) {
	if len(ids) > maxSongs {
		return nil, errBad
	}
	good := []string{}
	for _, id := range ids {
		if _, ok := j.knows(id, "song"); ok {
			good = append(good, id)
		}
	}
	return good, nil
}

func playlistName(name string) (string, error) {
	name = strings.TrimSpace(name)
	if name == "" || utf8.RuneCountInString(name) > 120 {
		return "", errBad
	}
	return name, nil
}

func postPlaylist(r *http.Request, j *jam) (any, error) {
	var body struct {
		Name  string
		Songs []string
	}
	if json.NewDecoder(r.Body).Decode(&body) != nil {
		return nil, errBad
	}
	name, err := playlistName(body.Name)
	if err != nil {
		return nil, err
	}
	songs, err := j.songIDs(body.Songs)
	if err != nil {
		return nil, err
	}
	host, err := j.library()
	if err != nil {
		return nil, err
	}
	var made nameID
	err = host.call(r.Context(), "POST", "/Playlists", nil, map[string]any{
		"Name": name, "Ids": songs, "UserId": host.userID, "MediaType": "Audio", "IsPublic": false}, &made)
	if err != nil {
		return nil, err
	}
	list := item{ID: made.ID, Type: "playlist", Name: name, Count: len(songs)}
	j.remember(list)
	j.mu.Lock()
	j.lists[made.ID] = true
	j.mu.Unlock()
	j.changed("playlists", made.ID, true)
	return map[string]any{"playlist": list}, nil
}

const onRepeat = "On Repeat"

func changePlaylist(r *http.Request, j *jam) (any, error) {
	list, host, err := j.open(r, "playlist")
	if err != nil {
		return nil, err
	}
	j.mu.Lock()
	editable := j.lists[list.ID]
	j.mu.Unlock()
	if !editable {
		// Not seen on the server yet, as straight after the Jam started.
		if _, err := j.readPlaylists(r.Context()); err != nil {
			return nil, err
		}
		j.mu.Lock()
		editable = j.lists[list.ID]
		j.mu.Unlock()
	}
	// The app remakes On Repeat itself, so it can't be edited there either.
	if !editable || list.Name == onRepeat {
		return nil, errMissing
	}
	var body struct {
		Songs   []string
		Entries []string
		Entry   string
		To      int
		Name    string
	}
	if json.NewDecoder(r.Body).Decode(&body) != nil {
		return nil, errBad
	}
	ctx, path := r.Context(), "/Playlists/"+list.ID
	switch r.PathValue("change") {
	case "add":
		songs, err := j.songIDs(body.Songs)
		if err != nil {
			return nil, err
		}
		for start := 0; start < len(songs); start += 100 {
			batch := songs[start:min(start+100, len(songs))]
			query := url.Values{"ids": {strings.Join(batch, ",")}, "userId": {host.userID}}
			if err := host.call(ctx, "POST", path+"/Items", query, nil, nil); err != nil {
				return nil, err
			}
		}
	case "remove":
		if len(body.Entries) == 0 || len(body.Entries) > 100 {
			return nil, errBad
		}
		for _, entry := range body.Entries {
			if !plainID(entry) {
				return nil, errBad
			}
		}
		query := url.Values{"entryIds": {strings.Join(body.Entries, ",")}}
		if err := host.call(ctx, "DELETE", path+"/Items", query, nil, nil); err != nil {
			return nil, err
		}
	case "move":
		if !plainID(body.Entry) || body.To < 0 {
			return nil, errBad
		}
		where := path + "/Items/" + body.Entry + "/Move/" + strconv.Itoa(body.To)
		if err := host.call(ctx, "POST", where, nil, nil, nil); err != nil {
			return nil, err
		}
	case "rename":
		name, err := playlistName(body.Name)
		if err != nil {
			return nil, err
		}
		if err := host.call(ctx, "POST", path, nil, map[string]any{"Name": name}, nil); err != nil {
			return nil, err
		}
		list.Name = name
		j.remember(list)
	case "delete":
		if err := host.call(ctx, "DELETE", "/Items/"+list.ID, nil, nil, nil); err != nil {
			return nil, err
		}
		j.mu.Lock()
		delete(j.lists, list.ID)
		delete(j.known, list.ID)
		j.mu.Unlock()
	default:
		return nil, errMissing
	}
	j.changed("playlists", list.ID, true)
	return map[string]any{"ok": true}, nil
}

// image serves a cover. An <img> can't send a header, so the link alone allows it, for covers guests have been shown.
func (s *server) image(w http.ResponseWriter, r *http.Request) {
	j := s.find(r.PathValue("code"))
	id := r.PathValue("id")
	if j == nil || !plainID(id) {
		http.NotFound(w, r)
		return
	}
	j.mu.Lock()
	host := j.host
	_, known := j.known[id]
	known = known || j.covers[id]
	j.mu.Unlock()
	if !known || host == nil {
		http.NotFound(w, r)
		return
	}
	width := 400
	asked, _ := strconv.Atoi(r.URL.Query().Get("w"))
	for _, size := range []int{160, 400, 800} {
		width = size
		if asked <= size {
			break
		}
	}
	tag := r.URL.Query().Get("tag")
	if len(tag) > 64 {
		tag = ""
	}
	response, err := host.image(r.Context(), id, tag, width)
	if err != nil {
		w.Header().Set("Cache-Control", "private, max-age=300")
		http.NotFound(w, r)
		return
	}
	defer response.Body.Close()
	kind := response.Header.Get("Content-Type")
	switch kind {
	case "image/webp", "image/jpeg", "image/png":
	default:
		http.NotFound(w, r)
		return
	}
	w.Header().Set("Content-Type", kind)
	w.Header().Set("Cache-Control", "private, max-age=604800, immutable")
	_, _ = io.Copy(w, io.LimitReader(response.Body, 8<<20))
}
