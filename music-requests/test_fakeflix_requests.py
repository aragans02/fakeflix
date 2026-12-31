"""Runs whole rounds against stand-ins for Jellyfin, Lidarr, Seerr and MusicBrainz."""
import contextlib
import io
import json
import unittest
from unittest import mock

import fakeflix_requests
from fakeflix_requests import Helper, Refused, SetupError

ENV = {'JELLYFIN_URL': 'http://jellyfin', 'JELLYFIN_KEY': 'j', 'LIDARR_URL': 'http://lidarr/', 'LIDARR_KEY': 'l'}


def album(name, artist, kind='Album', mbid=None):
    return {'title': name, 'albumType': kind, 'foreignAlbumId': mbid or f'mb-{name}', 'artist': {'artistName': artist}}


class Servers:
    def __init__(self, tracks, catalogue=(), seerr=(), recordings=()):
        self.users = [{'Id': 'aa-1', 'Name': 'Ann'}]
        self.saved = {('aa-1', 'fakeflix-imports'): {
            'CustomPrefs': {'i.X': json.dumps({'id': 'X', 'name': 'Mix', 'tracks': tracks}), 'other': 'kept'}}}
        self.catalogue, self.seerr, self.recordings = list(catalogue), list(seerr), recordings
        self.albums, self.searched, self.added = [], [], []

    def http(self, url, data=None, method=None, headers=None, tries=3):
        if 'musicbrainz' in url:
            if self.recordings is None:
                raise OSError('down')
            return {'recordings': list(self.recordings)}
        if url.startswith('http://seerr/'):
            return {'results': self.seerr, 'pageInfo': {'results': len(self.seerr)}}
        if url.startswith('http://jellyfin/'):
            path = url.removeprefix('http://jellyfin')
            if path == '/Users':
                return self.users
            name, query = path.removeprefix('/DisplayPreferences/').split('?')
            key = (query.split('&')[0].removeprefix('userId='), name)
            if data is None:
                return json.loads(json.dumps(self.saved.get(key, {'CustomPrefs': {}})))
            self.saved[key] = data
            return None
        path = url.removeprefix('http://lidarr/api/v1')
        if path.startswith('/album/lookup'):
            return json.loads(json.dumps(self.catalogue))
        if path == '/album' and data:
            self.added.append(data)
            self.albums.append({**data, 'id': len(self.albums) + 1})
            return self.albums[-1]
        if path == '/album/monitor':
            for known in self.albums:
                known['monitored'] |= known['id'] in data['albumIds']
            return None
        if path == '/command':
            self.searched += (data or {}).get('albumIds', [])
            return []
        return {'/album': self.albums, '/rootfolder': [{'path': '/music'}, {'path': '/more/'}],
                '/qualityprofile': [{'id': 1, 'name': 'Any'}, {'id': 2, 'name': 'Lossless'}],
                '/metadataprofile': [{'id': 7, 'name': 'Standard'}]}[path]

    def run(self, dry_run=False, **settings):
        with mock.patch.object(fakeflix_requests, 'http', self.http), mock.patch('time.sleep'), \
                contextlib.redirect_stdout(io.StringIO()) as out:
            Helper({**ENV, **settings}, dry_run).run()
        self.output = out.getvalue()
        return self.saved.get(('aa-1', 'fakeflix-requests'), {}).get('CustomPrefs', {})


class Rounds(unittest.TestCase):
    song = {'title': 'Song', 'artists': ['Band']}

    def test_asks_for_a_missing_song_once(self):
        servers = Servers([self.song, {**self.song, 'songID': 'here'}], [album('Song', 'Band', 'Single')])
        statuses = servers.run()
        self.assertEqual(statuses['r.X.0'], 'requested:Song')
        self.assertNotIn('r.X.1', statuses)
        self.assertTrue(statuses['helper'].startswith('ok '))
        servers.run()
        self.assertEqual((len(servers.added), servers.searched), (1, [1]))

    def test_a_new_artist_is_not_monitored(self):
        servers = Servers([self.song], [album('Song', 'Band', 'Single')])
        servers.run(LIDARR_QUALITY_PROFILE='lossless', LIDARR_ROOT_FOLDER='/more')
        artist = servers.added[0]['artist']
        self.assertEqual((artist['monitored'], artist['qualityProfileId'], artist['rootFolderPath']), (False, 2, '/more/'))
        self.assertEqual(artist['addOptions']['albumsToMonitor'], ['mb-Song'])

    def test_a_setting_lidarr_does_not_have_stops_the_round(self):
        servers = Servers([self.song])
        with self.assertRaisesRegex(SetupError, 'It has: Any, Lossless'):
            servers.run(LIDARR_QUALITY_PROFILE='Best')
        self.assertEqual(len(servers.saved), 1)

    def test_finds_the_album_a_song_is_on(self):
        group = {'id': 'g', 'title': 'Record', 'primary-type': 'Album'}
        servers = Servers([self.song], [album('Record', 'Band', mbid='g')],
                          recordings=[{'title': 'Song', 'releases': [{'release-group': group}]}])
        self.assertEqual(servers.run()['r.X.0'], 'requested:Record')

    def test_nothing_found_is_said_only_when_everything_was_asked(self):
        self.assertEqual(Servers([self.song]).run()['r.X.0'], 'notfound')
        self.assertNotIn('r.X.0', Servers([self.song], recordings=None).run())

    def test_prefers_the_plain_release_to_one_with_extra_words(self):
        servers = Servers([{**self.song, 'kind': 'album'}], [album('Song (Bootlegs)', 'Band'), album('Song', 'Band')])
        self.assertEqual(servers.run()['r.X.0'], 'requested:Song')

    def test_searches_even_when_monitoring_fails(self):
        servers = Servers([self.song], [album('Song', 'Band', 'Single')])
        real = servers.http
        def failing(url, *rest, **more):
            if url.endswith('/album/monitor'):
                raise Refused(500, '')
            return real(url, *rest, **more)
        servers.http = failing
        servers.run()
        self.assertEqual(servers.searched, [1])

    def test_a_dry_run_changes_nothing(self):
        servers = Servers([self.song], [album('Song', 'Band', 'Single')])
        servers.run(dry_run=True)
        self.assertIn('requested:Song', servers.output)
        self.assertEqual((servers.added, servers.searched, len(servers.saved)), ([], [], 1))

    def test_seerr_says_who_may_ask(self):
        seerr = {'SEERR_URL': 'http://seerr', 'SEERR_KEY': 's'}
        for permissions, state in ((32, 'ok'), (2, 'ok'), (64, 'denied')):
            servers = Servers([self.song], [album('Song', 'Band', 'Single')],
                              [{'jellyfinUserId': 'AA1', 'permissions': permissions}])
            self.assertTrue(servers.run(**seerr)['helper'].startswith(state + ' '))
            self.assertEqual(len(servers.added), state == 'ok')

    def test_nobody_may_ask_while_seerr_is_down(self):
        servers = Servers([self.song], [album('Song', 'Band', 'Single')])
        real = servers.http
        def down(url, *rest, **more):
            if url.startswith('http://seerr/'):
                raise Refused(500, '')
            return real(url, *rest, **more)
        servers.http = down
        with self.assertRaises(Refused):
            servers.run(SEERR_URL='http://seerr', SEERR_KEY='s')
        self.assertEqual(servers.added, [])

    def test_an_unreadable_import_does_not_stop_the_others(self):
        servers = Servers([self.song], [album('Song', 'Band', 'Single')])
        prefs = servers.saved['aa-1', 'fakeflix-imports']['CustomPrefs']
        servers.saved['aa-1', 'fakeflix-imports']['CustomPrefs'] = {'i.A': '{', 'i.B': '[]', 'i.C': '{"tracks": [3]}', **prefs}
        self.assertEqual(servers.run()['r.X.0'], 'requested:Song')

    def test_settings_are_checked(self):
        for wrong in ({**ENV, 'LIDARR_KEY': ''}, {**ENV, 'SEERR_URL': 'http://seerr'}):
            with self.assertRaises(SetupError):
                Helper(wrong)


if __name__ == '__main__':
    unittest.main()
