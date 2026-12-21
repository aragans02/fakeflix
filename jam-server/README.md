# Jam service

Lets guests control the music on one person's iPhone from a web page, much like a Spotify Jam. The Fakeflix app starts a
Jam and shows a QR code; anyone with the link gets the Music tab in their browser. The music itself only ever plays on
the iPhone.

## How it fits together

- The app opens a WebSocket to `/jam/host` with its normal Jellyfin sign-in. The service checks it with the server and
  keeps it in memory for that Jam only. Guests never receive it.
- Guests open `/jam/<code>`. The code is 144 random bits, and whoever has it can control the music.
- Browsing goes from the page to this service to Jellyfin. Taps on playback go to the app, which does them and reports
  what's playing.
- Guests can open, play and change only what came from a music library. Films, books and other people's accounts can't be
  reached, and playlist changes work on music playlists only.
- A Jam ends when the host ends it, after 12 hours, or when the phone has been away for 30 minutes. Nothing is written to
  disk, and nothing about guests or music is logged.

## Installing

It's one program with no other files. Build it for a Linux server and run it beside Jellyfin:

```sh
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' -o jam .
```

| Setting | Default | |
| --- | --- | --- |
| `JAM_LISTEN` | `127.0.0.1:8098` | Where it listens. Keep it local and put the proxy in front. |
| `JAM_JELLYFIN` | `http://127.0.0.1:8096` | The Jellyfin server. |

`deploy/fakeflix-jam.service` runs it with systemd. `deploy/nginx.conf` is the location to add to the site that already
serves Jellyfin, so that `/jam/` shares its https address. The app looks for `/jam/health` at each of the server's
addresses, and needs one that guests can reach from anywhere.

## Checking changes

`go vet ./... && go test ./...` runs against a stand-in Jellyfin.

The page's icons are from [Lucide](https://lucide.dev) (ISC licence, noted in `web/icons.js`).
