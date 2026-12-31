# Music request helper

Asks Lidarr for the songs that Fakeflix users are missing: those in the playlists they import from Spotify and Apple Music, and those they ask for from search. The easiest way to run it is with Docker, as [the server guide](../docs/SERVER.md#requests-for-missing-music) explains. This page is for running it without Docker, and for how it works.

## Without Docker

It's one Python file with nothing to install beside Python 3.9 or later. On a Linux server with systemd, from a copy of this repository:

```sh
cd music-requests
sudo install -m 755 fakeflix_requests.py /usr/local/bin/
sudo install -m 600 settings.env.example /etc/fakeflix-requests.env
sudo install -m 644 deploy/fakeflix-requests.* /etc/systemd/system/
sudoedit /etc/fakeflix-requests.env
sudo systemctl enable --now fakeflix-requests.timer
```

It then runs every 5 minutes. `journalctl -u fakeflix-requests` shows what it did.

## Trying it first

`--dry-run` says what it would ask for and changes nothing:

```sh
docker compose --profile music run --rm music-requests python3 -u /app/fakeflix_requests.py --dry-run
```

## How it works

- Fakeflix keeps each person's imports in their display preferences in Jellyfin. The helper reads those with your Jellyfin API key, and writes back what it did so that the app can show it.
- For each missing song it looks for the song's single, then the EP or album it's on, with MusicBrainz and Lidarr's own search. It sends them song, artist and album names, and nothing about who asked.
- A new artist is added to Lidarr unmonitored, with only the chosen release monitored. Lidarr searches for it straight away.
- Each song is asked for once. If Lidarr can't find a download, search again in Lidarr.
- When the songs arrive in Jellyfin, the app adds them to the playlist the next time it checks.

Both API keys give full control of their servers. Keep the settings file private. The helper listens on no port, so nothing needs opening for it.

## Checking changes

`python3 -m unittest` in this folder runs whole rounds against stand-ins for each server.
