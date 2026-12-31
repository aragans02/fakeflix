<p align="center"><a href="https://github.com/aragans02/fakeflix">Home</a> &nbsp;·&nbsp; <a href="https://github.com/aragans02/fakeflix/tree/iPhone">iPhone and iPad</a> &nbsp;·&nbsp; <a href="https://github.com/aragans02/fakeflix/tree/MacOS">Mac</a> &nbsp;·&nbsp; <b>Samsung TV</b></p>

<p align="center"><img src="https://raw.githubusercontent.com/aragans02/fakeflix/main/docs/images/tizen.png" width="400" alt="Fakeflix for Samsung TV"></p>

# Fakeflix for Samsung TV

Films and shows from your own Jellyfin server, made for the remote. Plain HTML, CSS and JavaScript, with no framework.

**[Download the source](https://github.com/aragans02/fakeflix/archive/refs/heads/Tizen.zip)** and build it with your server's address. There's no ready-made app, because each copy is made for one server.

## Install

You need Python 3 on a Mac or Linux computer, and a TV in developer mode. It's used on Tizen 9 with Jellyfin 12.

1. Copy `local.env.example` to `local.env`. Fill in `JELLYFIN_HOST` with your server's address on your home network, and `JELLYFIN_SERVER_ID` with the `Id` shown at `http://<your server>:8096/System/Info/Public`.
2. Run `bash build.sh`. It makes `Fakeflix.wgt`.
3. Install `Fakeflix.wgt` on the TV with Apps2Samsung. Use the same certificate each time.

Keep `local.env` and the `Fakeflix.wgt` you build to yourself, because both hold your server's address.

## What it does

- A profile picker, with Quick Connect so nobody has to type a password on the TV.
- Automatic skipping of intros and credits, preview pictures while seeking, and a next episode countdown.
- A media bar on Home (needs the Media Bar Enhanced plugin).
- Requests through Seerr, and 4K and HDR labels (both need the Jellyfin Enhanced plugin).

<details>
<summary>Updating without reinstalling, and notes for developers</summary>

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
`js/config.js` addresses, `js/core.js` remote and layers, `js/api.js` server calls, `js/player.js` AVPlay and the device profile, the rest are screens.

### Tests
`test/record-fixtures.py` saves a read-only copy of library data, `test/mock.js` serves it on port 9000, `test/check-playback.py` asks the server how every file would play on the TV.

</details>

## Credits

This app shares no code with the iPhone and Mac apps. The font is Inter; its licence is in [fonts/LICENSE.txt](fonts/LICENSE.txt).
