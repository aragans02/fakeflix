// node test/server.test.js: which addresses the public build tries for what someone types.
const assert = require('assert');
global.window = { FF: { SERVERS: [], h: () => {}, store: { get: (k, d) => d } } };
require('../js/server.js');
const a = window.FF.addresses;
assert.deepStrictEqual(a('192.168.1.20'), ['http://192.168.1.20:8096', 'https://192.168.1.20', 'http://192.168.1.20']);
assert.deepStrictEqual(a(' 192.168.1.20:8096/ '), ['http://192.168.1.20:8096', 'https://192.168.1.20:8096']);
assert.deepStrictEqual(a('nas.local'), ['http://nas.local:8096', 'https://nas.local', 'http://nas.local']);
// Away from home a guess is never plain http, so a password can't be sent in the clear by accident.
assert.deepStrictEqual(a('jellyfin.example.com'), ['https://jellyfin.example.com']);
assert.deepStrictEqual(a('example.com:8443/jellyfin'), ['https://example.com:8443/jellyfin']);
assert.deepStrictEqual(a('10.example.com'), ['https://10.example.com']);
assert.deepStrictEqual(a('http://example.com/jellyfin/web/#/home'), ['http://example.com/jellyfin']);
assert.deepStrictEqual(a('https://example.com/web/index.html'), ['https://example.com']);
for (const bad of ['', '   ', 'my server', 'http://', 'http://me:secret@example.com']) assert.deepStrictEqual(a(bad), [], bad);
console.log('ok');
