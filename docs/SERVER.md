# What your server needs

Fakeflix works with any Jellyfin server you can sign in to. Most of it needs nothing else. A few features need a plugin or a small extra program on the server, and Fakeflix can't add those for you: they have to be set up by whoever runs the server.

| Feature | What it needs | Apps |
| --- | --- | --- |
| Films, shows, music, audiobooks, downloads, mixes, the equaliser, search, Siri | Nothing extra | Whichever apps have them |
| Spotify and Apple Music playlists, from songs you already have | Nothing extra | iPhone, iPad, Mac |
| [Requests for films and shows](#requests-for-films-and-shows) | Seerr and the Jellyfin Enhanced plugin | All |
| [Skip intro and credits](#skip-intro-and-credits) | The Intro Skipper plugin | All |
| [Lyrics](#lyrics) | Lyrics files, or the LrcLib plugin | iPhone, iPad, Mac |
| [Jam](#jam) | The Jam service and a reverse proxy | iPhone, iPad, Mac |
| [Requests for missing music](#requests-for-missing-music) | Lidarr and the music request helper | iPhone, iPad, Mac |
| [Media bar and 4K labels](#media-bar-and-4k-labels) | The Media Bar Enhanced and Jellyfin Enhanced plugins | Samsung TV |

The plugins are made by other people, and each has its own page for questions. To add one, go to Dashboard > Plugins in Jellyfin's web app, add its repository address, install it from the catalogue and restart Jellyfin.

## Requests for films and shows

1. Set up [Seerr](https://github.com/seerr-team/seerr) and connect it to your Jellyfin server, Radarr and Sonarr.
2. In Seerr, go to Settings > Users and turn on Jellyfin sign-in.
3. Install [Jellyfin Enhanced](https://github.com/n00bcodr/Jellyfin-Enhanced) from this repository address:
   ```
   https://raw.githubusercontent.com/n00bcodr/jellyfin-plugins/main/manifest.json
   ```
4. In the plugin's Seerr settings, enter Seerr's address and its API key, which is in Seerr under Settings > General. Press Test Connection.
5. In Seerr, go to Users > Import Jellyfin Users, and give each person permission to request.

Search in Fakeflix then shows titles you don't have, with a button to request them.

## Skip intro and credits

Install [Intro Skipper](https://github.com/intro-skipper/intro-skipper) from this repository address, then let its scheduled task go through your shows:

```
https://intro-skipper.org/manifest.json
```

Fakeflix reads the times from Jellyfin, so any other plugin that adds intro and credits segments works too.

## Lyrics

Fakeflix shows the lyrics Jellyfin has for a song. Jellyfin [reads them](https://jellyfin.org/docs/general/server/media/music/) from a file with the same name beside the song, such as `01 Song.lrc` for `01 Song.mp3`. The [LrcLib plugin](https://github.com/jellyfin/jellyfin-plugin-lrclib) can download them for you.

## Jam

Guests scan a QR code and choose the music from their browser while it plays on your phone. This needs a small program beside Jellyfin, and a reverse proxy that serves it at `/jam/` on the same address as Jellyfin.

**1. Run the service.** With Docker, on the computer that runs Jellyfin:

```sh
mkdir fakeflix && cd fakeflix
curl -O https://raw.githubusercontent.com/aragans02/fakeflix/main/server/compose.yml
docker compose up -d --build
```

This expects Jellyfin on port 8096 of the same computer. If yours is somewhere else, copy [`.env.example`](../server/.env.example) to `.env` beside `compose.yml` and change `JELLYFIN_URL` first. To run it without Docker, see the [Jam service's page](../jam-server/README.md#without-docker).

**2. Send `/jam/` to it from your reverse proxy.**

- **nginx or Nginx Proxy Manager:** add [this location](../jam-server/deploy/nginx.conf) to Jellyfin's site. In Nginx Proxy Manager, paste it in the Advanced tab of Jellyfin's proxy host.
- **Caddy:** use [this site](../jam-server/deploy/Caddyfile) in place of your Jellyfin one.
- **Another proxy:** send every path that starts with `/jam/` to port 8098, keep the path as it is, and allow WebSockets.

If the proxy runs in a container or on another computer, `127.0.0.1` won't reach Jam. Set `JAM_BIND` in `.env` to this computer's address on your network, and use that address in the proxy.

**3. Check it.** Open `https://<your Jellyfin address>/jam/health` in a browser. It should say `{"jam":1}`. Then start a Jam from the player in Fakeflix.

Guests need an address they can reach. If your server only has a home address, Jam works for people on your Wi-Fi. If you open Jellyfin straight on port 8096 without a proxy, you need one in front of both, and that address added to the server in Fakeflix.

Anyone with a Jam's link can control the music and edit your music playlists until it ends, so share it only with people you trust. While a Jam runs, the service holds your Jellyfin sign-in in memory. Guests never get it.

## Requests for missing music

When an imported playlist has songs you don't own, or you ask for music from search, this helper asks [Lidarr](https://lidarr.audio) for them. Without it, Fakeflix only lists what's missing.

You need Lidarr already working, with a root folder, an indexer and a download client. Its root folder should be in your Jellyfin music library.

1. Get `compose.yml` as [for Jam](#jam), and [`.env.example`](../server/.env.example) too. Copy `.env.example` to `.env`.
2. Fill in `JELLYFIN_KEY` (Jellyfin: Dashboard > API Keys) and `LIDARR_KEY` (Lidarr: Settings > General). Change the addresses if they aren't on this computer.
3. If you use Seerr, fill in `SEERR_URL` and `SEERR_KEY` as well. Then only people allowed to request in Seerr can ask for music. **Without Seerr, everyone with an account on your Jellyfin server can.**
4. Start it with `docker compose --profile music up -d --build`.

`docker compose logs music-requests` shows what it's doing. Fakeflix notices the helper after its first round, and the helper then checks for new requests every 5 minutes. Its [own page](../music-requests/README.md) has a trial run that changes nothing, and how to run it without Docker.

Lidarr fetches whole releases, so asking for one song can bring its whole album. Use it only for music you have the right to download.

## Media bar and 4K labels

These are for the Samsung TV app.

- The media bar on Home needs [Media Bar Enhanced](https://github.com/CodeDevMLH/jellyfin-plugin-media-bar-enhanced), from this repository address:
  ```
  https://raw.githubusercontent.com/CodeDevMLH/jellyfin-plugin-manifest/refs/heads/main/manifest.json
  ```
- The 4K and HDR labels need [Jellyfin Enhanced](#requests-for-films-and-shows), the same plugin as for requests.

## Updating the extras

In the folder with `compose.yml`:

```sh
docker compose --profile music build --pull --no-cache
docker compose up -d
```

If you use the music request helper, make the last line `docker compose --profile music up -d`.
