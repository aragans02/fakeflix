# Fakeflix TV

A light Jellyfin app for the living room Samsung TV. Plain HTML, CSS and JavaScript, no framework and no build step.

This is the Tizen branch of Fakeflix. The iPhone and Mac apps are on the `iPhone` and `MacOS` branches, and share no code with it.

## Setting up
Copy `local.env.example` to `local.env` and fill in the addresses. It stays out of git, and `bundle.py` puts its values into the built app. `HOMELAB` in it is the folder with `ssh.sh`, which publishing and the server scripts use, and `services.env`, which the library tests use.

## Updating (no reinstall)
The installed app is a shell (`js/loader.js`). Each time it opens it loads `http://<Jellyfin host>:8099/app.json`.
1. Change the source, then run `bash publish.sh <new version>`, such as 1.1.1. The number must go up.
2. Close and reopen the app on the TV. Settings shows the version that is running.

If atlas doesn't answer, the TV uses the last version it downloaded, then the packaged one. A version that never reaches its first screen is skipped until a newer one is published.
Faults on the TV are logged in Jellyfin's container at `/var/log/nginx/fakeflix-tv.log` (no sign-in tokens).

Updates need package 1.2.0 or later: earlier ones lack the content security policy in `config.xml`, and the TV then refuses code from atlas (seen on the TV, 27 Dec 2026). If the log shows `rollback`, the update was not accepted.

`tools/tv.py` opens DevTools for the app on the TV: `was_kill` it first, then `launch()` gives a port for `Page(port)`. This restarts the app, so check that nothing is playing.

## Reinstalling
Only needed if `config.xml`, `js/loader.js`, fonts or images change: raise the version in `config.xml` and `data-version` in `index.html`, run `bash build.sh`, and install `Fakeflix.wgt` with Apps2Samsung using the same certificate. The TV runs Tizen 9.

## What it uses on the server
- Jellyfin 12: library, Quick Connect, playback, media segments (Intro Skipper), trickplay
- Media Bar Enhanced: `/MediaBarEnhanced/Config` (number of titles, timing, sort, watched titles)
- Jellyfin Enhanced: `/JellyfinEnhanced/jellyseerr/*` for Seerr as the signed-in user, `/JellyfinEnhanced/tag-cache` for 4K/HDR labels
- Optional trailer page: `server/install-trailer-page.sh` (same web folder; `--remove` undoes it). Without it the media bar shows still pictures and the Trailer button opens the YouTube app.

## Files
`js/config.js` addresses, `js/core.js` remote and layers, `js/api.js` server calls, `js/player.js` AVPlay and the device profile, the rest are screens.

## Tests
`test/record-fixtures.py` saves a read-only copy of library data, `test/mock.js` serves it on port 9000, `test/check-playback.py` asks the server how every file would play on the TV.
