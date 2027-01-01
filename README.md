<p align="center"><a href="https://github.com/aragans02/fakeflix">Home</a> &nbsp;·&nbsp; <a href="https://github.com/aragans02/fakeflix/tree/iPhone">iPhone and iPad</a> &nbsp;·&nbsp; <a href="https://github.com/aragans02/fakeflix/tree/MacOS">Mac</a> &nbsp;·&nbsp; <b>Samsung TV</b></p>

<p align="center"><img src="https://raw.githubusercontent.com/aragans02/fakeflix/main/docs/images/tizen.png" width="400" alt="Fakeflix for Samsung TV"></p>

# Fakeflix for Samsung TV

Films and shows from your own Jellyfin server, made for the remote. Plain HTML, CSS and JavaScript, with no framework.

**[Download Fakeflix.wgt](https://github.com/aragans02/fakeflix/releases/download/tv-app/Fakeflix.wgt)**, used on Tizen 9 with Jellyfin 12

## Install

You need a computer on the same network as the TV, and the TV in developer mode.

1. Install `Fakeflix.wgt` on the TV with Apps2Samsung, which signs it for your TV. Use the same certificate each time.
2. Open Fakeflix and type the address you use to open Jellyfin, such as `192.168.1.20`.
3. Add a profile with Quick Connect or a password.

To update, download the newest file and install it again.

## What it does

- A profile picker, with Quick Connect so nobody has to type a password on the TV.
- Automatic skipping of intros and credits, preview pictures while seeking, and a next episode countdown.
- A media bar on Home (needs the Media Bar Enhanced plugin).
- An opening animation with its own sound. Any button skips it, and Settings can turn it off.
- Requests through Seerr, and 4K and HDR labels (both need the Jellyfin Enhanced plugin).

## What your server needs

Films and shows work with any Jellyfin server. The media bar, requests, intro skipping, and 4K and HDR labels each need a plugin. **[How to set each one up](https://github.com/aragans02/fakeflix/blob/main/docs/SERVER.md)**

Your Jellyfin sign-in goes only to your own server. Posters for titles you don't have come from TMDB, and trailers from YouTube.

## Made with AI

Most of the code in Fakeflix was written by AI (Anthropic's Claude), directed by [Aragan](https://github.com/aragans02), who uses the apps on their own server. It's an early version that few people have tried, so expect rough edges. Try it with a Jellyfin account that isn't an administrator first.

## Build it yourself

`bash build.sh --public` makes the same `Fakeflix.wgt` as the download. It only needs Python 3.

You can also build it for one server, so the TV never asks for an address and can update without reinstalling. Copy `local.env.example` to `local.env` and fill in `JELLYFIN_HOST` with your server's address on your home network, and `JELLYFIN_SERVER_ID` with the `Id` shown at `http://<your server>:8096/System/Info/Public`. Then run `bash build.sh`. Keep `local.env` and that `Fakeflix.wgt` to yourself, because both hold your server's address.

<details>
<summary>Updating without reinstalling, and notes for developers</summary>

These notes are for a copy built for one server.

### Updating (no reinstall)
The installed app is a shell (`js/loader.js`). Each time it opens it loads `http://<Jellyfin host>:8099/app.json`.
1. Change the source, then run `bash publish.sh <new version>`, such as 1.1.1. The number must go up.
2. Close and reopen the app on the TV. Settings shows the version that is running.

If the server doesn’t answer, the TV uses the last version it downloaded, then the packaged one. A version that never reaches its first screen is skipped until a newer one is published.
Faults on the TV are logged in Jellyfin's container at `/var/log/nginx/fakeflix-tv.log` (no sign-in tokens).

Updates need package 1.2.0 or later: earlier ones lack the content security policy in `config.xml`, and the TV then refuses code from the server (seen on the TV, 27 Dec 2026). If the log shows `rollback`, the update was not accepted.

`tools/tv.py` opens DevTools for the app on the TV: `was_kill` it first, then `launch()` gives a port for `Page(port)`. This restarts the app, so check that nothing is playing.

### Reinstalling
Only needed if `config.xml`, `js/loader.js`, fonts or images change: raise the version in `config.xml` and `data-version` in `index.html`, run `bash build.sh`, and install `Fakeflix.wgt` with Apps2Samsung using the same certificate. The TV runs Tizen 9.

### What it uses on the server
- Jellyfin 12: library, Quick Connect, playback, media segments (Intro Skipper), trickplay
- Media Bar Enhanced: `/MediaBarEnhanced/Config` (number of titles, timing, sort, watched titles)
- Jellyfin Enhanced: `/JellyfinEnhanced/jellyseerr/*` for Seerr as the signed-in user, `/JellyfinEnhanced/tag-cache` for 4K/HDR labels
- Optional trailer page: `server/install-trailer-page.sh` (same web folder; `--remove` undoes it). Without it the media bar shows still pictures and the Trailer button opens the YouTube app.

### Files
`js/config.js` addresses, `js/server.js` asks for one in the public build, `js/core.js` remote and layers, `js/api.js` server calls, `js/player.js` AVPlay and the device profile, `js/intro.js` the opening animation (`js/intro-sound.js` is its sound), the rest are screens.

### Tests
`test/record-fixtures.py` saves a read-only copy of library data, `test/mock.js` serves it on port 9000, `test/check-playback.py` asks the server how every file would play on the TV.

</details>

## Credits

This app shares no code with the iPhone and Mac apps. The font is Inter; its licence is in [fonts/LICENSE.txt](fonts/LICENSE.txt).
