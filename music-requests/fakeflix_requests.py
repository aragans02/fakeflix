#!/usr/bin/env python3
"""Asks Lidarr for the songs that Fakeflix users are missing.

Fakeflix keeps each user's imported Spotify and Apple Music playlists, and the music they ask for from search, in that
user's Jellyfin display preferences ('fakeflix-imports', client 'Fakeflix'): one JSON record per import under the key
'i.<id>', with every track and, for those already in the library, the Jellyfin song it matched.

For each user, this finds the tracks with no song yet and asks Lidarr for the release each one is on: the artist stays
unmonitored, only that release is monitored, and Lidarr searches for it once. What it did goes in the user's
'fakeflix-requests' preferences, under 'r.<importID>.<index>', as 'requested:<album>' or 'notfound', and the app shows
it. The app itself adds songs to the playlists once Jellyfin has them.

It also stamps 'helper' there with 'ok <time>' or 'denied <time>', at most every half hour, which is how the app knows
that this server can fetch music. The app stops believing a stamp after two hours.

Settings come from the environment; README.md lists them. Python's own library is all it needs.

Usage: fakeflix_requests.py [--dry-run] [--every MINUTES]
"""
import argparse
import difflib
import json
import os
import re
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

USER_AGENT = 'FakeflixRequests/1.0 ( https://github.com/aragans02/fakeflix )'
MUSICBRAINZ = 'https://musicbrainz.org/ws/2'
SEERR_MAY_REQUEST = 2 | 16 | 32  # Admin, Manage Requests, Request
STAMP_SECONDS = 1800
# What a record or an answer that isn't as expected raises. Any Jellyfin user can write their own records.
UNREADABLE = (ValueError, KeyError, TypeError, AttributeError, IndexError)


class SetupError(Exception):
    """A setting is missing or doesn't match what the servers have."""


class Refused(Exception):
    """A server answered with an error. The message never includes the address or a key."""

    def __init__(self, status, text):
        super().__init__(f'{status} {" ".join(text.split())[:200]}')
        self.status = status
        self.text = text


def log(message):
    print(message, flush=True)


def http(url, data=None, method=None, headers=None, tries=3):
    body = None if data is None else json.dumps(data).encode()
    for attempt in range(tries):
        last = attempt == tries - 1
        try:
            request = urllib.request.Request(
                url, data=body, method=method or ('GET' if data is None else 'POST'),
                headers={'Content-Type': 'application/json', 'User-Agent': USER_AGENT, **(headers or {})})
            with urllib.request.urlopen(request, timeout=120) as response:
                answer = response.read()
            return json.loads(answer) if answer else None
        except urllib.error.HTTPError as error:
            if error.code < 500 or last:
                raise Refused(error.code, error.read()[:2000].decode('utf-8', 'replace')) from None
        except (OSError, ValueError):
            if last:
                raise
        time.sleep(3 * (attempt + 1))


# Names

def norm(text):
    text = (text or '').lower()
    text = re.sub(r'\s*-\s*(single|ep)$', '', text)
    text = re.sub(r'[\(\[][^\)\]]*[\)\]]', '', text)
    text = re.sub(r'\s+(feat\.?|ft\.?|featuring)\s+.*$', '', text)
    text = re.sub(r'[^\w\s]', ' ', text)
    return re.sub(r'\s+', ' ', text).strip()


def first_artist(name):
    return re.split(r'\s*(?:,|&| x | feat\.?| ft\.?| and )\s*', name or '', flags=re.I)[0].strip()


def alike(a, b):
    return difflib.SequenceMatcher(None, norm(a), norm(b)).ratio()


class Helper:
    def __init__(self, env, dry_run=False):
        missing = [name for name in ('JELLYFIN_URL', 'JELLYFIN_KEY', 'LIDARR_URL', 'LIDARR_KEY') if not env.get(name)]
        if missing:
            raise SetupError('Missing settings: ' + ', '.join(missing))
        if bool(env.get('SEERR_URL')) != bool(env.get('SEERR_KEY')):
            raise SetupError('Set both SEERR_URL and SEERR_KEY, or neither.')
        self.env = env
        self.dry_run = dry_run
        self.albums = None
        self.new_artist = None
        self.musicbrainz_last = 0.0

    # Servers

    def lidarr(self, path, data=None, method=None):
        return http(self.env['LIDARR_URL'].rstrip('/') + '/api/v1' + path, data, method,
                    {'X-Api-Key': self.env['LIDARR_KEY']})

    def jellyfin(self, path, data=None):
        return http(self.env['JELLYFIN_URL'].rstrip('/') + path, data,
                    headers={'Authorization': f'MediaBrowser Token="{self.env["JELLYFIN_KEY"]}"'})

    def preferences(self, user, name):
        return self.jellyfin(f'/DisplayPreferences/{name}?userId={user}&client=Fakeflix')

    def save_preferences(self, user, name, body):
        body['Client'] = 'Fakeflix'
        self.jellyfin(f'/DisplayPreferences/{name}?userId={user}&client=Fakeflix', body)

    def allowed_users(self):
        """The Jellyfin users whose linked Seerr account may request, or None for everyone, when Seerr isn't used."""
        if not self.env.get('SEERR_URL'):
            return None
        found, skip = set(), 0
        while True:
            page = http(f'{self.env["SEERR_URL"].rstrip("/")}/api/v1/user?take=100&skip={skip}',
                        headers={'X-Api-Key': self.env['SEERR_KEY']})
            users = page.get('results') or []
            for user in users:
                if user.get('jellyfinUserId') and (user.get('permissions') or 0) & SEERR_MAY_REQUEST:
                    found.add(user['jellyfinUserId'].replace('-', '').lower())
            skip += len(users)
            if not users or skip >= (page.get('pageInfo') or {}).get('results', 0):
                return found

    # Finding the release a track is on

    def lookup(self, term, title, artist):
        """Lidarr's best answer to a search, and how alike it is, from 0 to 1."""
        answers = self.lidarr('/album/lookup?term=' + urllib.parse.quote(term)) or []
        best, score, exactness = None, 0.0, 0.0
        for album in answers[:15]:
            fit = alike(album['title'], title) * 0.6 + alike(album['artist']['artistName'], artist) * 0.4
            # Between equals, the title without extra words in brackets wins.
            whole = difflib.SequenceMatcher(None, album['title'].lower(), (title or '').lower()).ratio()
            if (fit, whole) > (score, exactness):
                best, score, exactness = album, fit, whole
        return best, score

    def exact(self, release_group, title, artist):
        best, _ = self.lookup('lidarr:' + release_group, title, artist)
        return best if best and best.get('foreignAlbumId') == release_group else None

    def release_groups(self, title, artist):
        """The MusicBrainz release groups that hold a recording: its single first, then EPs, albums and the rest."""
        # MusicBrainz allows one request a second.
        time.sleep(max(0.0, self.musicbrainz_last + 1.1 - time.time()))
        self.musicbrainz_last = time.time()
        query = 'recording:"%s" AND artist:"%s"' % (norm(title), re.sub(r'["\\]', ' ', artist))
        try:
            found = http(f'{MUSICBRAINZ}/recording?fmt=json&limit=10&query=' + urllib.parse.quote(query)) or {}
        except (Refused, OSError, ValueError) as error:
            log(f'  MusicBrainz did not answer, so only Lidarr is searched: {error}')
            return None
        rank = {'Single': 0, 'EP': 1, 'Album': 2}
        groups = {}
        for recording in found.get('recordings', []):
            if alike(recording.get('title', ''), title) < 0.8:
                continue
            for release in recording.get('releases', []):
                group = release.get('release-group', {})
                if not group.get('id') or release.get('status', 'Official') != 'Official':
                    continue
                kind = rank.get(group.get('primary-type'), 3)
                # A single only counts as the song's own when it's named after it.
                if kind == 0 and alike(group.get('title', ''), title) < 0.8:
                    kind = 1
                key = (kind + (3 if group.get('secondary-types') else 0), release.get('date') or '9999')
                if group['id'] not in groups or key < groups[group['id']][0]:
                    groups[group['id']] = (key, group.get('title', ''))
        return [(group, name) for group, (_, name) in sorted(groups.items(), key=lambda item: item[1][0])]

    def resolve(self, track):
        """The Lidarr release to ask for: the song's single if there is one, or else the EP or album it's on."""
        title = track['title']
        artist = first_artist((track.get('artists') or [''])[0])
        if track.get('kind') == 'album':
            # A whole release, asked for from search. Its MusicBrainz ID is exact.
            if track.get('mbid') and (found := self.exact(track['mbid'], title, artist)):
                return found
            best, score = self.lookup(f'{artist} {norm(title)}', title, artist)
            return best if score >= 0.75 else None
        answer = self.release_groups(title, artist)
        groups = answer or []
        for group, name in groups[:2]:
            if alike(name, title) < 0.8:
                break
            if found := self.exact(group, name, artist):
                return found
        best, score = self.lookup(f'{artist} {norm(title)}', title, artist)
        if score >= 0.85 and best.get('albumType') == 'Single':
            return best
        if track.get('album'):
            best, score = self.lookup(f'{artist} {norm(track["album"])}', track['album'], artist)
            if score >= 0.75:
                return best
        for group, name in groups[:4]:
            if found := self.exact(group, name, artist):
                return found
            best, score = self.lookup(f'{artist} {norm(name)}', name, artist)
            if score >= 0.8:
                return best
        if answer is None:
            raise OSError('not found in Lidarr, so it is tried again when MusicBrainz answers')
        return None

    # Asking for it

    def choose(self, setting, path, name_key):
        """The one of Lidarr's root folders or profiles that a setting names, or its first when nothing is set."""
        options = self.lidarr(path) or []
        wanted = self.env.get(setting)
        for option in options:
            if not wanted or option[name_key].rstrip('/').lower() == wanted.rstrip('/').lower():
                return option
        names = ', '.join(option[name_key] for option in options) or 'none'
        raise SetupError(f'{setting or path} not found in Lidarr. It has: {names}')

    def artist_settings(self):
        """How an artist that Lidarr doesn't have yet is added: unmonitored, so only what's asked for is fetched."""
        if self.new_artist is None:
            self.new_artist = {
                'rootFolderPath': self.choose('LIDARR_ROOT_FOLDER', '/rootfolder', 'path')['path'],
                'qualityProfileId': self.choose('LIDARR_QUALITY_PROFILE', '/qualityprofile', 'name')['id'],
                'metadataProfileId': self.choose('LIDARR_METADATA_PROFILE', '/metadataprofile', 'name')['id'],
                'monitored': False, 'monitorNewItems': 'none'}
        return self.new_artist

    def request(self, album):
        """Has Lidarr monitor a release, adding it first if needed. Returns its ID there."""
        if self.albums is None:
            self.albums = {known['foreignAlbumId']: known for known in self.lidarr('/album') or []}
        foreign = album['foreignAlbumId']
        known = self.albums.get(foreign)
        if known is None:
            only_this = {'monitor': 'none', 'albumsToMonitor': [foreign], 'searchForMissingAlbums': False}
            album = {**album, 'monitored': True, 'addOptions': {'searchForNewAlbum': False},
                     'artist': {**album['artist'], **self.artist_settings(), 'addOptions': only_this}}
            try:
                known = self.lidarr('/album', album)
            except Refused as refused:
                if 'AlbumExists' not in refused.text:
                    raise
                known = self.lidarr('/album?foreignAlbumId=' + foreign)[0]
            self.albums[foreign] = known
        if not known.get('monitored'):
            self.lidarr('/album/monitor', {'albumIds': [known['id']], 'monitored': True}, 'PUT')
            known['monitored'] = True
        return known['id']

    def keep_monitored(self, ids):
        """Monitors the releases again once Lidarr has read their artists. When it first reads a new artist it settles
        what to monitor by itself, which would undo a second release asked for in the meantime."""
        for _ in range(60):
            if not any(command['name'] == 'RefreshArtist' and command['status'] in ('queued', 'started')
                       for command in self.lidarr('/command') or []):
                break
            time.sleep(2)
        self.lidarr('/album/monitor', {'albumIds': ids, 'monitored': True}, 'PUT')

    # One round

    def run(self):
        self.albums = None
        self.new_artist = None
        if not self.dry_run:
            self.artist_settings()
        allowed = self.allowed_users()
        to_search = set()
        for user in self.jellyfin('/Users'):
            may = allowed is None or user['Id'].replace('-', '').lower() in allowed
            try:
                self.serve(user, may, to_search)
            except (Refused, OSError, *UNREADABLE) as error:
                # One user's trouble mustn't stop everyone else's.
                log(f'{user.get("Name")}: skipped this time: {type(error).__name__} {error}')
        ids = sorted(to_search)
        if ids:
            try:
                self.keep_monitored(ids)
            except (Refused, OSError, *UNREADABLE) as error:
                # These are already written down as asked for, so the search below must still go out.
                log(f'Could not check what Lidarr monitors: {type(error).__name__} {error}')
        for start in range(0, len(ids), 50):
            self.lidarr('/command', {'name': 'AlbumSearch', 'albumIds': ids[start:start + 50]})
        if ids:
            log(f'Lidarr is searching for {len(ids)} release(s)')

    def serve(self, user, may, to_search):
        saved = self.preferences(user['Id'], 'fakeflix-requests')
        statuses = saved.get('CustomPrefs') or {}
        before = dict(statuses)
        state = 'ok' if may else 'denied'
        stamp = (statuses.get('helper') or '').split(' ')
        fresh = len(stamp) == 2 and stamp[0] == state and stamp[1].isdigit() \
            and time.time() - int(stamp[1]) < STAMP_SECONDS
        if not fresh:
            statuses['helper'] = f'{state} {int(time.time())}'
        try:
            if may:
                self.serve_imports(user, statuses, to_search)
        finally:
            # Whatever was asked for is written down even when something later failed, so it isn't asked for twice.
            if statuses != before and not self.dry_run:
                saved['CustomPrefs'] = statuses
                self.save_preferences(user['Id'], 'fakeflix-requests', saved)

    def serve_imports(self, user, statuses, to_search):
        imports = self.preferences(user['Id'], 'fakeflix-imports').get('CustomPrefs') or {}
        done = {}
        for name, record in imports.items():
            if not name.startswith('i.') or not record:
                continue
            try:
                self.serve_import(user, json.loads(record), statuses, done, to_search)
            except UNREADABLE as error:
                log(f'{user["Name"]}: one import could not be read: {type(error).__name__} {error}')

    def serve_import(self, user, record, statuses, done, to_search):
        for index, track in enumerate(record['tracks']):
            key = f'r.{record["id"]}.{index}'
            if track.get('songID') or statuses.get(key):
                continue
            song = (track['title'].lower(), tuple(artist.lower() for artist in track.get('artists') or []),
                    track.get('kind'), track.get('mbid'))
            if song not in done:
                try:
                    album = self.resolve(track)
                    if album and not self.dry_run:
                        to_search.add(self.request(album))
                except (Refused, OSError, *UNREADABLE) as error:
                    # Nothing is written down, so it's tried again next time.
                    log(f'  {track["title"]}: {type(error).__name__} {error}')
                    continue
                done[song] = f'requested:{album["title"]}' if album else 'notfound'
            statuses[key] = done[song]
            log(f'{user["Name"]} / {record.get("name")}: {track["title"]} -> {done[song]}')


def main():
    options = argparse.ArgumentParser(description='Asks Lidarr for the songs that Fakeflix users are missing.')
    options.add_argument('--dry-run', action='store_true', help='say what would be asked for, and change nothing')
    options.add_argument('--every', type=float, metavar='MINUTES', help='keep running, with this long between rounds')
    options = options.parse_args()
    while True:
        try:
            Helper(os.environ, options.dry_run).run()
        except SetupError as error:
            sys.exit(str(error))
        except (Refused, OSError, ValueError) as error:
            if options.every is None:
                sys.exit(f'{type(error).__name__} {error}')
            log(f'Will try again: {type(error).__name__} {error}')
        if options.every is None:
            return
        time.sleep(max(options.every, 1) * 60)


if __name__ == '__main__':
    main()
