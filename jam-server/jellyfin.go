package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

// ref names an artist.
type ref struct {
	ID   string `json:"id,omitempty"`
	Name string `json:"name"`
}

// item is a song, album, artist or playlist, in the short form guests and the app are sent.
type item struct {
	ID          string `json:"id"`
	Type        string `json:"type"`
	Name        string `json:"name"`
	Artists     []ref  `json:"artists,omitempty"`
	AlbumArtist *ref   `json:"albumArtist,omitempty"`
	Album       string `json:"album,omitempty"`
	AlbumID     string `json:"albumID,omitempty"`
	// Img and Tag are the item whose cover to show, and the cover's version.
	Img      string `json:"img,omitempty"`
	Tag      string `json:"tag,omitempty"`
	Ticks    int64  `json:"ticks,omitempty"`
	Index    int    `json:"index,omitempty"`
	Disc     int    `json:"disc,omitempty"`
	Year     int    `json:"year,omitempty"`
	Count    int    `json:"count,omitempty"`
	Fav      bool   `json:"fav,omitempty"`
	Entry    string `json:"entry,omitempty"`
	Overview string `json:"overview,omitempty"`
}

type nameID struct {
	Name string `json:"Name"`
	ID   string `json:"Id"`
}

type dto struct {
	ID                   string            `json:"Id"`
	Type                 string            `json:"Type"`
	Name                 string            `json:"Name"`
	Album                string            `json:"Album"`
	AlbumID              string            `json:"AlbumId"`
	AlbumPrimaryImageTag string            `json:"AlbumPrimaryImageTag"`
	AlbumArtist          string            `json:"AlbumArtist"`
	AlbumArtists         []nameID          `json:"AlbumArtists"`
	Artists              []string          `json:"Artists"`
	ArtistItems          []nameID          `json:"ArtistItems"`
	ImageTags            map[string]string `json:"ImageTags"`
	RunTimeTicks         int64             `json:"RunTimeTicks"`
	IndexNumber          int               `json:"IndexNumber"`
	ParentIndexNumber    int               `json:"ParentIndexNumber"`
	ProductionYear       int               `json:"ProductionYear"`
	ChildCount           int               `json:"ChildCount"`
	PlaylistItemID       string            `json:"PlaylistItemId"`
	MediaType            string            `json:"MediaType"`
	CollectionType       string            `json:"CollectionType"`
	Overview             string            `json:"Overview"`
	UserData             struct {
		IsFavorite bool `json:"IsFavorite"`
	} `json:"UserData"`
}

type page struct {
	Items []dto `json:"Items"`
	Total int   `json:"TotalRecordCount"`
}

var kinds = map[string]string{"Audio": "song", "MusicAlbum": "album", "MusicArtist": "artist", "Playlist": "playlist"}

// short turns Jellyfin's item into the short form, or reports false for anything that isn't music.
func (d dto) short() (item, bool) {
	kind, ok := kinds[d.Type]
	if !ok || !plainID(d.ID) {
		return item{}, false
	}
	it := item{
		ID: d.ID, Type: kind, Name: d.Name, Album: d.Album, AlbumID: d.AlbumID, Ticks: d.RunTimeTicks,
		Index: d.IndexNumber, Disc: d.ParentIndexNumber, Year: d.ProductionYear, Count: d.ChildCount,
		Fav: d.UserData.IsFavorite, Entry: d.PlaylistItemID, Overview: d.Overview,
	}
	if len(d.ArtistItems) > 0 {
		for _, a := range d.ArtistItems {
			it.Artists = append(it.Artists, ref{a.ID, a.Name})
		}
	} else {
		for _, a := range d.Artists {
			it.Artists = append(it.Artists, ref{"", a})
		}
	}
	if len(d.AlbumArtists) > 0 {
		it.AlbumArtist = &ref{d.AlbumArtists[0].ID, d.AlbumArtists[0].Name}
	} else if d.AlbumArtist != "" {
		it.AlbumArtist = &ref{"", d.AlbumArtist}
	}
	if kind == "song" && d.AlbumID != "" && d.AlbumPrimaryImageTag != "" {
		it.Img, it.Tag = d.AlbumID, d.AlbumPrimaryImageTag
	} else if tag := d.ImageTags["Primary"]; tag != "" {
		it.Img, it.Tag = d.ID, tag
	}
	return it, true
}

// plainID reports whether s is a Jellyfin ID and so safe in a path.
func plainID(s string) bool {
	if len(s) < 32 || len(s) > 36 {
		return false
	}
	for _, c := range s {
		if !(c >= '0' && c <= '9' || c >= 'a' && c <= 'f' || c >= 'A' && c <= 'F' || c == '-') {
			return false
		}
	}
	return true
}

type statusError int

func (e statusError) Error() string { return "the server answered " + strconv.Itoa(int(e)) }

// jellyfin talks to the server as the host, with the sign-in the app lent for the Jam.
type jellyfin struct {
	base   string
	auth   string
	userID string
	http   *http.Client
}

var sharedHTTP = &http.Client{
	Timeout: 25 * time.Second,
	Transport: &http.Transport{
		MaxIdleConnsPerHost: 16, MaxConnsPerHost: 24, IdleConnTimeout: 90 * time.Second,
	},
	// A redirect would carry the sign-in somewhere else.
	CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
}

func (j *jellyfin) raw(ctx context.Context, method, path string, query url.Values, body any) (*http.Response, error) {
	var reader io.Reader
	if body != nil {
		data, err := json.Marshal(body)
		if err != nil {
			return nil, err
		}
		reader = bytes.NewReader(data)
	}
	target := j.base + path
	if len(query) > 0 {
		target += "?" + query.Encode()
	}
	request, err := http.NewRequestWithContext(ctx, method, target, reader)
	if err != nil {
		return nil, errors.New("bad request")
	}
	request.Header.Set("Authorization", j.auth)
	if body != nil {
		request.Header.Set("Content-Type", "application/json")
	}
	response, err := j.http.Do(request)
	if err != nil {
		// The error text holds the address; it goes no further.
		return nil, errors.New("the server can't be reached")
	}
	if response.StatusCode >= 300 {
		response.Body.Close()
		return nil, statusError(response.StatusCode)
	}
	return response, nil
}

func (j *jellyfin) call(ctx context.Context, method, path string, query url.Values, body, into any) error {
	response, err := j.raw(ctx, method, path, query, body)
	if err != nil {
		return err
	}
	defer response.Body.Close()
	if into == nil {
		_, _ = io.Copy(io.Discard, io.LimitReader(response.Body, 1<<20))
		return nil
	}
	return json.NewDecoder(io.LimitReader(response.Body, 64<<20)).Decode(into)
}

// signIn checks the sign-in the app sent and finds whose it is.
func signIn(ctx context.Context, base, auth string) (*jellyfin, string, error) {
	j := &jellyfin{base: base, auth: auth, http: sharedHTTP}
	var me nameID
	if err := j.call(ctx, "GET", "/Users/Me", nil, nil, &me); err != nil {
		return nil, "", err
	}
	if !plainID(me.ID) {
		return nil, "", errors.New("no user")
	}
	j.userID = me.ID
	return j, me.Name, nil
}

func (j *jellyfin) musicViews(ctx context.Context) ([]string, error) {
	var found page
	if err := j.call(ctx, "GET", "/UserViews", url.Values{"userId": {j.userID}}, nil, &found); err != nil {
		return nil, err
	}
	var ids []string
	for _, view := range found.Items {
		if view.CollectionType == "music" && plainID(view.ID) {
			ids = append(ids, view.ID)
		}
	}
	return ids, nil
}

const listFields = "PrimaryImageAspectRatio,SortName"

func (j *jellyfin) items(ctx context.Context, parent, types string, more url.Values) ([]item, int, error) {
	query := url.Values{
		"userId": {j.userID}, "recursive": {"true"}, "includeItemTypes": {types}, "fields": {listFields},
		"enableUserData": {"true"}, "imageTypeLimit": {"1"}, "enableImageTypes": {"Primary"},
	}
	if parent != "" {
		query.Set("parentId", parent)
	}
	for key, values := range more {
		query[key] = values
	}
	return j.list(ctx, "/Items", query)
}

func (j *jellyfin) list(ctx context.Context, path string, query url.Values) ([]item, int, error) {
	var found page
	if err := j.call(ctx, "GET", path, query, nil, &found); err != nil {
		return nil, 0, err
	}
	return shorten(found.Items), found.Total, nil
}

func shorten(found []dto) []item {
	items := make([]item, 0, len(found))
	for _, d := range found {
		if it, ok := d.short(); ok {
			items = append(items, it)
		}
	}
	return items
}

// songs reads songs by ID, in the order asked for, leaving out any that aren't in the music libraries.
func (j *jellyfin) songs(ctx context.Context, views, ids []string) (map[string]item, error) {
	found := map[string]item{}
	for _, view := range views {
		for start := 0; start < len(ids); start += 100 {
			batch := ids[start:min(start+100, len(ids))]
			songs, _, err := j.items(ctx, view, "Audio", url.Values{"ids": {strings.Join(batch, ",")}})
			if err != nil {
				return nil, err
			}
			for _, song := range songs {
				found[song.ID] = song
			}
		}
	}
	return found, nil
}

// playlists finds the user's music playlists: like the app, those that are empty or start with a song from a music
// library, since Jellyfin keeps audiobook playlists in the same place.
func (j *jellyfin) playlists(ctx context.Context, views []string) ([]item, error) {
	query := url.Values{
		"userId": {j.userID}, "recursive": {"true"}, "includeItemTypes": {"Playlist"},
		"fields": {listFields + ",ChildCount"}, "sortBy": {"SortName"}, "enableUserData": {"true"},
	}
	var all page
	if err := j.call(ctx, "GET", "/Items", query, nil, &all); err != nil {
		return nil, err
	}
	keep := make([]bool, len(all.Items))
	errs := make([]error, len(all.Items))
	var group sync.WaitGroup
	limit := make(chan struct{}, 8)
	for i, list := range all.Items {
		if list.MediaType != "" && list.MediaType != "Audio" && list.MediaType != "Unknown" || !plainID(list.ID) {
			continue
		}
		group.Add(1)
		go func() {
			defer group.Done()
			limit <- struct{}{}
			defer func() { <-limit }()
			var first page
			errs[i] = j.call(ctx, "GET", "/Playlists/"+list.ID+"/Items",
				url.Values{"userId": {j.userID}, "limit": {"1"}}, nil, &first)
			if errors.Is(errs[i], statusError(403)) || errors.Is(errs[i], statusError(404)) {
				// Deleted since the list was read, or not this user's to open. The rest of the list still shows.
				errs[i] = nil
				return
			}
			if errs[i] != nil {
				return
			}
			if len(first.Items) == 0 {
				keep[i] = true
				return
			}
			if first.Items[0].Type != "Audio" {
				return
			}
			inMusic, err := j.songs(ctx, views, []string{first.Items[0].ID})
			errs[i], keep[i] = err, len(inMusic) > 0
		}()
	}
	group.Wait()
	var music []dto
	for i, list := range all.Items {
		if errs[i] != nil {
			return nil, errs[i]
		}
		if keep[i] {
			music = append(music, list)
		}
	}
	return shorten(music), nil
}

func (j *jellyfin) playlistSongs(ctx context.Context, id string) ([]item, error) {
	songs, _, err := j.list(ctx, "/Playlists/"+id+"/Items",
		url.Values{"userId": {j.userID}, "fields": {listFields}, "enableUserData": {"true"}, "imageTypeLimit": {"1"}})
	return songs, err
}

type lyric struct {
	Text  string `json:"text"`
	Start *int64 `json:"start,omitempty"`
}

func (j *jellyfin) lyrics(ctx context.Context, id string) ([]lyric, error) {
	var found struct {
		Lyrics []struct {
			Text  string `json:"Text"`
			Start *int64 `json:"Start"`
		} `json:"Lyrics"`
	}
	err := j.call(ctx, "GET", "/Audio/"+id+"/Lyrics", nil, nil, &found)
	if errors.Is(err, statusError(404)) {
		return []lyric{}, nil
	}
	if err != nil {
		return nil, err
	}
	lines := make([]lyric, 0, len(found.Lyrics))
	for _, line := range found.Lyrics {
		out := lyric{Text: line.Text}
		if line.Start != nil {
			ms := *line.Start / 10_000
			out.Start = &ms
		}
		lines = append(lines, out)
	}
	return lines, nil
}

// image passes on an item's cover, small and as WebP.
func (j *jellyfin) image(ctx context.Context, id, tag string, width int) (*http.Response, error) {
	query := url.Values{"maxWidth": {fmt.Sprint(width)}, "quality": {"80"}, "format": {"Webp"}}
	if tag != "" {
		query.Set("tag", tag)
	}
	return j.raw(ctx, "GET", "/Items/"+id+"/Images/Primary", query, nil)
}
