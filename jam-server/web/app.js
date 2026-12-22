// The guest's page: the app's Music tab in a browser, controlling the host's iPhone. Everything shown is written as
// text, never as HTML, since names come from people and from files' tags.
import { icons } from './icons.js';

const code = location.pathname.split('/')[2] || '';
const base = `/jam/${encodeURIComponent(code)}`;
const store = {
  get(key) { try { return localStorage.getItem('jam.' + key); } catch { return null; } },
  set(key, value) { try { localStorage.setItem('jam.' + key, value); } catch { /* private browsing */ } },
};
const guestID = store.get('id') || (() => {
  const id = [...crypto.getRandomValues(new Uint8Array(16))].map(b => b.toString(16).padStart(2, '0')).join('');
  store.set('id', id);
  return id;
})();

// ---------------------------------------------------------------- small pieces

/** Makes an element: el('div.class', { onclick }, child, 'text'). */
function el(spec, attributes, ...children) {
  if (attributes instanceof Node || typeof attributes === 'string' || Array.isArray(attributes)) {
    children.unshift(attributes);
    attributes = null;
  }
  const [tag, ...classes] = spec.split('.');
  const node = document.createElement(tag || 'div');
  if (classes.length) node.className = classes.join(' ');
  if (tag === 'button') node.type = 'button';
  for (const [key, value] of Object.entries(attributes || {})) {
    if (value === undefined || value === null || value === false) continue;
    if (key.startsWith('on')) node.addEventListener(key.slice(2), value);
    else if (key === 'style') Object.entries(value).forEach(([k, v]) => node.style.setProperty(k, v));
    else if (key === 'label') node.setAttribute('aria-label', value);
    else node.setAttribute(key, value === true ? '' : value);
  }
  for (const child of children.flat()) if (child !== null && child !== undefined && child !== false) node.append(child);
  return node;
}

function icon(name, solid) {
  const svg = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
  svg.setAttribute('viewBox', '0 0 24 24');
  svg.setAttribute('class', solid ? 'icon solid' : 'icon');
  svg.setAttribute('aria-hidden', 'true');
  svg.innerHTML = icons[name] || '';
  return svg;
}

const later = ms => new Promise(done => setTimeout(done, ms));
const plural = n => `${n} ${n === 1 ? 'song' : 'songs'}`;
const clock = ms => {
  const s = Math.max(0, Math.floor(ms / 1000));
  const two = n => String(n).padStart(2, '0');
  return s >= 3600 ? `${Math.floor(s / 3600)}:${two(Math.floor(s % 3600 / 60))}:${two(s % 60)}` : `${Math.floor(s / 60)}:${two(s % 60)}`;
};
const lengthOf = ticks => {
  const minutes = Math.round(ticks / 600000000);
  if (!minutes) return ticks ? 'under a min' : '';
  return minutes >= 60 ? `${Math.floor(minutes / 60)} hr${minutes % 60 ? ` ${minutes % 60} min` : ''}` : `${minutes} min`;
};
const artistsOf = song => (song.artists || []).map(a => a.name).join(', ') || song.albumArtist?.name || '';
const leadOf = song => song.albumArtist?.name || song.artists?.[0]?.name || '';

// ---------------------------------------------------------------- state

const state = {
  joined: false, online: true, hostName: '', now: null, at: 0, queue: [], total: 0, guests: [],
  home: null, favourites: new Map(), hold: null,
};
const listeners = new Set();
/** Runs `update` now and whenever `what` changes, for as long as `node` is on the page. */
function follow(node, what, update) {
  const entry = { node, what, update, seen: false };
  listeners.add(entry);
  update();
}
function tell(what) {
  for (const entry of listeners) {
    if (entry.node.isConnected) entry.seen = true;
    else if (entry.seen) { listeners.delete(entry); continue; }
    if (entry.what === what || entry.what.includes(what)) entry.update();
  }
}
const isFavourite = item => state.favourites.get(item.id) ?? !!item.fav;
const position = () => {
  const now = state.now;
  if (!now) return 0;
  const passed = now.playing && !now.buffering ? performance.now() - state.at : 0;
  return Math.min(now.ms + passed, now.length || Infinity);
};
const currentSong = () => {
  const id = state.now?.song;
  if (!id) return null;
  const queued = state.queue.find(s => s.at === state.now.index && s.id === id) || state.queue.find(s => s.id === id);
  return queued || state.last?.id === id && state.last || null;
};

// ---------------------------------------------------------------- the connection

let socket, retry = 0, over = false, sent = 0, again = 0, heard = 0;
const waiting = new Map();

function connect() {
  if (over) return;
  // One connection at a time: any other, and any waiting to be made, gives way to this one.
  clearTimeout(again);
  const last = socket;
  const scheme = location.protocol === 'https:' ? 'wss' : 'ws';
  const query = new URLSearchParams({ g: guestID, n: store.get('name') || '' });
  const mine = socket = new WebSocket(`${scheme}://${location.host}${base}/ws?${query}`);
  heard = Date.now();
  last?.close();
  mine.onopen = () => { retry = 0; };
  mine.onmessage = event => {
    if (mine !== socket) return;
    heard = Date.now();
    receive(JSON.parse(event.data));
  };
  mine.onclose = () => {
    if (mine !== socket || over) return;
    state.online = false;
    tell('host');
    again = setTimeout(connect, Math.min(8000, 400 * 2 ** retry++));
  };
}
/** Coming back to the page, the phone may have dropped the connection without saying so. */
document.addEventListener('visibilitychange', () => {
  if (document.hidden || !state.joined || over) return;
  if (socket.readyState > 1 || Date.now() - heard > 15000) { retry = 0; connect(); }
});
/** The host's phone says where the song is every ten seconds or so. Long silence means the connection has died without
 *  the browser noticing, as when a phone moves from Wi-Fi to mobile data. */
setInterval(() => {
  if (document.hidden || !state.joined || over || !state.online) return;
  if (socket.readyState === 1 && Date.now() - heard > 35000) connect();
}, 5000);

function receive(message) {
  switch (message.t) {
    case 'host':
      state.online = message.online;
      tell('host');
      break;
    case 'now': {
      const before = state.now;
      const song = currentSong();
      if (song) state.last = song;
      state.now = message.now;
      state.at = performance.now();
      state.hold = null;
      tell('now');
      if (before?.song !== state.now.song) tell('song');
      break;
    }
    case 'queue':
      state.queue = message.songs;
      state.total = message.total;
      tell('queue');
      tell('song');
      break;
    case 'guests':
      state.guests = message.guests;
      tell('guests');
      break;
    case 'home':
      loadHome();
      break;
    case 'changed':
      if (message.what === 'favourite') { state.favourites.set(message.item, message.on); tell('favourite'); }
      if (message.what === 'playlists') tell('playlists');
      break;
    case 'did':
      if (message.by !== (store.get('name') || 'Guest')) toast(`${message.by} ${didText(message)}`);
      break;
    case 'result': {
      const done = waiting.get(message.id);
      waiting.delete(message.id);
      done?.(message);
      break;
    }
    case 'ended': finish('The Jam has ended', 'Ask the host for a new link to join again.'); break;
    case 'removed': finish('You’ve left the Jam', 'The host removed you from this Jam.'); break;
    case 'full': finish('This Jam is full', 'Try again when someone leaves.'); break;
  }
}

const didText = m => ({
  play: m.title ? `is playing ${m.title}` : 'started new music',
  playNext: m.title ? `queued ${m.title} next` : `queued ${plural(m.count)} next`,
  addToQueue: m.title ? `added ${m.title}` : `added ${plural(m.count)}`,
  next: 'skipped the song', previous: 'went back a song', mix: 'started a mix', surprise: 'shuffled the library',
  dj: 'started the DJ', shuffleArtist: 'shuffled an artist',
})[m.a] || 'changed the music';

/** Sends a tap to the host's phone and says so if it didn't get there. */
async function command(action, fields = {}, done) {
  const id = String(++sent);
  const answer = new Promise(resolve => {
    waiting.set(id, resolve);
    setTimeout(() => { if (waiting.delete(id)) resolve({ ok: false, error: 'late' }); }, 20000);
  });
  if (socket?.readyState !== 1) {
    waiting.delete(id);
    toast('Reconnecting. Try again in a moment.');
    settle();
    return false;
  }
  socket.send(JSON.stringify({ t: 'cmd', id, a: action, ...fields }));
  const result = await answer;
  if (result.ok) { if (done) toast(done); return true; }
  settle();
  const host = state.hostName || 'The host';
  toast({
    slow: 'Slow down a little.', away: `${host}’s phone can’t be reached.`, late: `${host}’s phone didn’t answer.`,
    video: `${host} is watching a video.`, empty: 'There’s nothing to play there.', gone: 'That song isn’t in the queue any more.',
  }[result.error] || 'That didn’t work.');
  return false;
}
/** Shows a tap's effect straight away; the phone's own answer replaces it. */
function expect(fields) {
  if (!state.now) return;
  if (!state.hold) state.hold = { now: { ...state.now }, at: state.at };
  const ms = position();
  state.now = { ...state.now, ms, ...fields };
  state.at = performance.now();
  tell('now');
}
function settle() {
  if (!state.hold) return;
  state.now = state.hold.now;
  state.at = state.hold.at;
  state.hold = null;
  tell('now');
}

async function api(path, body) {
  const response = await fetch(`${base}/api/${path}`, {
    method: body ? 'POST' : 'GET', headers: { 'X-Jam-Guest': guestID, ...(body && { 'Content-Type': 'application/json' }) },
    body: body && JSON.stringify(body),
  });
  if (response.status === 410) finish('The Jam has ended', 'Ask the host for a new link to join again.');
  if (!response.ok) throw new Error(String(response.status));
  return response.json();
}

// ---------------------------------------------------------------- what taps do

const ids = songs => songs.map(s => s.id);
/** Plays from the song at `start`. A Jam takes 1,000 songs at a time, so a longer list sends those around it. */
const play = (songs, start = 0) => {
  const first = Math.max(0, Math.min(start - 200, songs.length - 1000));
  return command('play', { songs: ids(songs).slice(first, first + 1000), start: start - first });
};
const shufflePlay = songs => {
  const picked = ids(songs);
  if (picked.length > 1000) {
    for (let i = picked.length - 1; i > 0; i--) {
      const j = Math.floor(Math.random() * (i + 1));
      [picked[i], picked[j]] = [picked[j], picked[i]];
    }
  }
  return command('play', { songs: picked.slice(0, 1000), start: 0, shuffle: true });
};
const playNext = songs => command('playNext', { songs: ids(songs).slice(0, 1000) }, 'Playing next');
const addToQueue = songs => command('addToQueue', { songs: ids(songs).slice(0, 1000) }, 'Added to queue');
const startMix = item => command('mix', { item: item.id }, 'Starting a mix');
const togglePlay = () => {
  const playing = state.now?.playing;
  expect({ playing: !playing });
  command(playing ? 'pause' : 'resume');
};
async function toggleFavourite(item) {
  const on = !isFavourite(item);
  state.favourites.set(item.id, on);
  tell('favourite');
  try { await api(`favourite/${item.id}`, { on }); } catch {
    state.favourites.set(item.id, !on);
    tell('favourite');
    toast('Couldn’t change that favourite.');
  }
}

// ---------------------------------------------------------------- covers

const hue = text => {
  let hash = 7;
  for (const c of text.toLowerCase()) hash = Math.imul(hash, 31) + c.codePointAt(0) | 0;
  return Math.abs(hash % 360);
};
const imageURL = (item, width) => item?.img && `${base}/img/${item.img}?w=${width}${item.tag ? `&tag=${encodeURIComponent(item.tag)}` : ''}`;

/** How much to enlarge a picture that is a square cover with plain bars around it, or 0 when it has none. As CoverTrim
 * does in the app: pictures from video sites have the bars in the file. */
function withoutBars(image, ratio) {
  const side = 96, canvas = el('canvas', { width: side, height: side });
  const context = canvas.getContext('2d', { willReadFrequently: true });
  context.drawImage(image, 0, 0, side, side);
  let data;
  try { ({ data } = context.getImageData(0, 0, side, side)); } catch { return 0; }
  const wide = ratio > 1, long = wide ? ratio : 1 / ratio;
  const colour = (line, across) => { const at = (wide ? across * side + line : line * side + across) * 4; return [data[at], data[at + 1], data[at + 2]]; };
  const plain = colours => {
    const mean = [0, 1, 2].map(i => colours.reduce((sum, c) => sum + c[i], 0) / colours.length);
    return colours.filter(c => c.some((v, i) => Math.abs(v - mean[i]) > 18)).length * 50 <= colours.length;
  };
  const all = Array.from({ length: side }, (_, i) => i);
  let edge = 0;
  while (edge < side / 4 && plain(all.map(l => colour(l, edge))) && plain(all.map(l => colour(l, side - 1 - edge)))) edge++;
  for (const inset of edge ? [edge, 0] : [0]) {
    const short = 1 - 2 * inset / side, bar = Math.floor((1 - short / long) / 2 * side) - 1;
    if (bar < 2) continue;
    const across = all.slice(inset, side - inset);
    if ([all.slice(0, bar), all.slice(side - bar)].every(lines => plain(lines.flatMap(l => across.map(a => colour(l, a)))))) return 1.01 / short;
  }
  return 0;
}

function cover(item, width = 160, symbol = 'music') {
  const box = el('div.cover', icon(item?.type === 'artist' ? 'mic-vocal' : item?.type === 'playlist' ? 'list-music' : symbol));
  if (item?.type === 'artist') box.classList.add('artist');
  const source = imageURL(item, width);
  if (source) {
    const image = el('img', { alt: '', loading: 'lazy', decoding: 'async', draggable: 'false' });
    image.onload = () => {
      // A cover that isn't square, such as a book's, shows whole; an artist's photo is cropped to its circle.
      const ratio = image.naturalWidth / image.naturalHeight;
      // One with bars on every side is enlarged until they're outside too.
      const bars = item.type !== 'artist' && (ratio < .92 || ratio > 1.09) && withoutBars(image, ratio);
      if (bars) image.style.transform = `scale(${bars})`;
      image.classList.add('in');
    };
    image.onerror = () => image.remove();
    image.src = source;
    box.append(image);
  }
  return box;
}
function gradient(from, to, symbol, name, solid) {
  const box = el('div.cover.gradient', { style: { background: `linear-gradient(135deg, ${from}, ${to})` } }, icon(symbol, solid));
  if (name) box.append(el('div.name', name));
  return box;
}
const onRepeatCover = compact => gradient('rgb(33,41,120)', 'rgb(140,51,158)', 'repeat', compact ? '' : 'On Repeat');
const favouritesCover = () => gradient('rgb(74,41,217)', 'rgb(153,204,217)', 'heart', '', true);
const isOnRepeat = list => list.name === 'On Repeat';
const playlistCover = (list, width) => isOnRepeat(list) ? onRepeatCover(true) : cover(list, width);
function mixCover(mix, compact) {
  const box = mix.cover ? cover({ ...mix.cover, type: 'artist' }, 400) : el('div.cover', { style: genreStyle('') });
  box.classList.remove('artist');
  if (!compact) box.append(el('div.band', { style: { '--band': `hsl(${hue(mix.id)} 100% 85%)` } }, el('i'), el('b', mix.label)));
  return box;
}
const genreStyle = name => {
  const h = hue(name);
  return { background: `linear-gradient(135deg, hsl(${h} 48% 40%), hsl(${(h + 29) % 360} 60% 24%))` };
};

// ---------------------------------------------------------------- screens

const app = document.getElementById('app');
const stack = el('div.stack');
const screens = [];

/** Pushes a screen, as the app does; the browser's Back pops it. */
function push(build) {
  const under = screens.at(-1);
  const node = build();
  screens.push(node);
  stack.append(node);
  if (under) {
    node.classList.add('right', 'still');
    node.offsetWidth;
    node.classList.remove('right', 'still');
    under.classList.add('under');
    under.inert = true;
    setTimeout(() => { if (under.classList.contains('under')) under.classList.add('away'); }, 400);
    history.pushState({ depth: screens.length }, '');
  }
}
function pop() {
  if (screens.length < 2) return;
  const top = screens.pop();
  const under = screens.at(-1);
  under.classList.remove('away');
  under.offsetWidth;
  under.classList.remove('under');
  under.inert = false;
  top.classList.add('right');
  top.inert = true;
  setTimeout(() => { top.remove(); tell('gone'); }, 400);
}
history.replaceState({ depth: 1 }, '');
let handled = 0;
window.addEventListener('popstate', event => {
  if (handled) { handled--; return; }
  if (overlays.length) {
    // Back closes what's on top first, without leaving the screen under it.
    overlays.at(-1).close();
    if (screens.length > 1) history.pushState({ depth: screens.length }, '');
    return;
  }
  const depth = event.state?.depth || 1;
  while (screens.length > depth) pop();
});
const back = () => history.back();

function screen(title, { buttons = [], large = false, filter, playing } = {}) {
  const heading = el('div.title.one', title);
  const body = el('div.scroll');
  // Once the page's own Play has scrolled away, one in the bar keeps it in reach.
  const go = playing && el('button.round.go', { label: 'Play', hidden: true, onclick: () => playing().length && play(playing()) }, icon('play', true));
  const node = el('section.screen', { label: title },
    el('header.bar', el('div.side', el('button.round.glass', { label: 'Back', onclick: back }, icon('chevron-left'))), heading, el('div.side', buttons, go)), body);
  if (large) body.append(el('h1.large', title));
  if (filter) body.append(filter);
  body.addEventListener('scroll', () => {
    const row = body.querySelector('.play-row');
    heading.classList.toggle('on', body.scrollTop > (large ? 40 : 230));
    if (go) go.hidden = !row || !playing().length || row.getBoundingClientRect().bottom > body.getBoundingClientRect().top;
  }, { passive: true });
  // A swipe from the left edge goes back, where the browser doesn't do it itself.
  return { node, body, heading };
}

const bones = (count = 8) => Array.from({ length: count }, () => el('div.bone', el('i'), el('b')));
const empty = (title, text, symbol = 'music', retry) => el('div.empty', icon(symbol), el('h2', title), text && el('p', text),
  retry && el('button.pill.glass', { onclick: retry }, 'Try Again'));

/** Fills `into` with what `load` finds: placeholders first, then the content, or why there's none. */
async function fill(into, load, show) {
  const again = async () => {
    into.replaceChildren(...bones());
    try {
      const found = await load();
      into.replaceChildren(...[show(found)].flat().filter(Boolean));
    } catch {
      into.replaceChildren(empty('Couldn’t Load Music', 'Check your connection and try again.', 'triangle-alert', again));
    }
  };
  await again();
}

// ---------------------------------------------------------------- menus, sheets, alerts and notes

const overlays = [];
function overlay(node, { clear = false, onclose } = {}) {
  const shade = el('div.shade', { onclick: () => handle.close() });
  if (clear) shade.classList.add('clear');
  const before = document.activeElement;
  const handle = {
    node,
    close() {
      const at = overlays.indexOf(handle);
      if (at < 0) return;
      overlays.splice(at, 1);
      shade.classList.remove('in');
      node.classList.remove('in');
      shade.style.pointerEvents = node.style.pointerEvents = 'none';
      setTimeout(() => { shade.remove(); node.remove(); tell('gone'); }, 400);
      if (!overlays.length) stack.inert = false;
      before?.focus?.({ preventScroll: true });
      onclose?.();
    },
  };
  // Later layers sit over earlier ones, whatever kind they are.
  const level = 30 + overlays.length * 10;
  shade.style.zIndex = level;
  node.style.zIndex = level + 1;
  overlays.push(handle);
  stack.inert = true;
  app.append(shade, node);
  node.offsetWidth;
  shade.classList.add('in');
  node.classList.add('in');
  return handle;
}
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && overlays.length) overlays.at(-1).close();
  if (event.key === ' ' && state.joined && event.target === document.body) { event.preventDefault(); togglePlay(); }
});

function openMenu(from, entries) {
  const list = el('div.menu.glass', { role: 'menu' });
  let handle;
  for (const entry of entries.filter(Boolean)) {
    if (entry === '-') { list.append(el('hr')); continue; }
    const [name, title, action, options = {}] = entry;
    list.append(el('button', { role: 'menuitem', class: options.red ? 'red' : null, onclick: () => { handle.close(); action(); } },
      icon(name, options.solid), title, options.on && el('span.tick', icon('check'))));
  }
  handle = overlay(list, { clear: true });
  const at = from.getBoundingClientRect ? from.getBoundingClientRect() : { left: from.x, right: from.x, top: from.y, bottom: from.y };
  const width = list.offsetWidth, height = list.offsetHeight;
  const left = Math.max(12, Math.min(at.right - width, innerWidth - width - 12));
  const below = at.bottom + height + 16 < innerHeight;
  const top = below ? at.bottom + 4 : Math.max(12, at.top - height - 4);
  Object.assign(list.style, { left: `${left}px`, top: `${top}px`, transformOrigin: `${at.right - left - 20}px ${below ? 0 : height}px` });
}

function openSheet(title, build, { tall = false, left, onclose, name = 'sheet' } = {}) {
  const body = el('div.scroll');
  const head = el('div.head', el('div', { style: { width: '44px' } }, left), el('b', title),
    el('button.round.glass', { label: 'Close', onclick: () => handle.close() }, icon('x')));
  const node = el(`div.${name}`, { role: 'dialog', 'aria-modal': 'true', label: title }, head, body);
  if (tall) node.classList.add('tall');
  const handle = overlay(node, { onclose });
  dragSheet(node, head, handle, () => node.classList.add('tall'));
  build(body, handle, node);
  return handle;
}
/** Drags a sheet by its top: down to close it, up to make it full height. */
function dragSheet(node, grip, handle, grow) {
  let from = null, across = 0, moved = 0, began = 0;
  grip.addEventListener('pointerdown', event => {
    if (event.target.closest('button, input, .lyrics')) return;
    from = event.clientY; across = event.clientX; moved = 0; began = event.timeStamp;
  });
  grip.addEventListener('pointermove', event => {
    if (from === null) return;
    const y = event.clientY - from;
    if (!node.classList.contains('drag')) {
      // A sideways drag is the cover's own, for changing song. Taking the pointer sooner would keep it from the cover.
      if (Math.abs(y) < 6 || Math.abs(event.clientX - across) > Math.abs(y)) return;
      grip.setPointerCapture(event.pointerId);
      node.classList.add('drag');
    }
    moved = y;
    node.style.transform = `translateY(${Math.max(moved, -12)}px)`;
  });
  const done = event => {
    if (from === null) return;
    from = null;
    node.classList.remove('drag');
    node.style.transform = '';
    const speed = moved / Math.max(1, event.timeStamp - began);
    if (moved > 140 || moved > 30 && speed > .6) handle.close();
    else if (moved < -30) grow?.();
  };
  grip.addEventListener('pointerup', done);
  grip.addEventListener('pointercancel', done);
}

/** Asks a question, with a text field when `value` is given. Resolves to the text, true, or null for Cancel. */
function ask({ title, text, value, placeholder, action, red }) {
  return new Promise(resolve => {
    let answer = null;
    const field = value === undefined ? null : el('input', { value, placeholder, maxlength: 120, enterkeyhint: 'done', autocomplete: 'off', label: placeholder });
    const accept = () => {
      if (field && !field.value.trim()) return;
      answer = field ? field.value.trim() : true;
      handle.close();
    };
    const main = el(`button.${red ? 'red' : 'main'}`, { onclick: accept }, action);
    field?.addEventListener('keydown', event => { if (event.key === 'Enter') accept(); });
    const node = el('div.alert.glass', { role: 'alertdialog', 'aria-modal': 'true', label: title }, el('h2', title), text && el('p', text), field,
      el('div.choices', el('button', { onclick: () => handle.close() }, 'Cancel'), main));
    const handle = overlay(node, { onclose: () => resolve(answer) });
    (field || main).focus();
    field?.select();
  });
}

const note = el('div.toast.glass', { role: 'status', 'aria-live': 'polite' });
let noteTimer;
function toast(text) {
  note.textContent = text;
  note.classList.add('in');
  clearTimeout(noteTimer);
  noteTimer = setTimeout(() => note.classList.remove('in'), 2200);
}

// ---------------------------------------------------------------- songs

function songMenu(song, extra = {}) {
  const liked = isFavourite(song);
  return [
    ['heart', liked ? 'Remove from Favourites' : 'Add to Favourites', () => toggleFavourite(song), { solid: liked }],
    ['circle-plus', 'Add to Playlist…', () => addToPlaylist([song])],
    extra.remove && ['circle-minus', 'Remove from This Playlist', extra.remove, { red: true }],
    ['radio', 'Start Mix', () => startMix(song)],
    extra.album !== false && song.albumID && ['square-stack', 'Go to Album', () => goToAlbum(song)],
    artistOf(song) && ['mic-vocal', 'Go to Artist', () => goToArtist(song)],
    '-',
    ['list-start', 'Play Next', () => playNext([song])],
    ['list-end', 'Add to Queue', () => addToQueue([song])],
  ];
}
/** Opens a song's album or artist from wherever it's shown, putting away what's on top. */
const goToAlbum = song => { closeAll(); openAlbum({ id: song.albumID, type: 'album', name: song.album, img: song.img, tag: song.tag, albumArtist: song.albumArtist }); };
const artistOf = song => [song.albumArtist, ...song.artists || []].find(a => a?.id);
const goToArtist = song => { const artist = artistOf(song); closeAll(); openArtist({ ...artist, type: 'artist', img: artist.id }); };
const closeAll = () => { while (overlays.length) overlays.at(-1).close(); };

/** A song in a list: tap to play, swipe right for Play Next and left for Add to Queue, hold or ••• for the rest. */
function songRow(song, tap, { covers = true, remove, album, tail, artists = true, number } = {}) {
  const marks = el('div.sub');
  const name = el('div.one', song.name);
  const menu = from => openMenu(from, songMenu(song, { remove, album }));
  const more = el('button.more', { label: `More for ${song.name}`, onclick: () => menu(more) }, icon('ellipsis'));
  const inner = el('div.song',
    el('button.main', { onclick: tap }, covers && cover(song, 160), number && el('span.number', String(number)), el('div.words', name, marks)), tail ? tail(song) : more);
  const next = el('div.under.next', icon('list-start')), add = el(`div.under.${remove ? 'del' : 'add'}`, icon(remove ? 'circle-minus' : 'list-end'));
  const row = el('div.swipe', next, add, inner);
  next.hidden = add.hidden = true;
  follow(row, ['song', 'now', 'favourite'], () => {
    const on = state.now?.song === song.id;
    const key = `${on}${on && state.now.playing}${isFavourite(song)}`;
    if (row.dataset.key === key) return;
    row.dataset.key = key;
    inner.classList.toggle('on', on);
    inner.classList.toggle('paused', on && !state.now.playing);
    marks.replaceChildren(...[on && el('span.bars', el('i'), el('i'), el('i')), isFavourite(song) && icon('heart', true),
      artists && el('span.one', artistsOf(song))].filter(Boolean));
  });
  row.addEventListener('contextmenu', event => { event.preventDefault(); if (!tail) menu({ x: event.clientX, y: event.clientY }); });
  if (!tail) swipes(row, inner, next, add, () => playNext([song]), remove || (() => addToQueue([song])), () => menu(more));
  return row;
}

function swipes(row, inner, right, left, onRight, onLeft, onHold) {
  let from = null, dx = 0, sideways = false, hold;
  row.addEventListener('touchstart', event => {
    if (event.touches.length > 1) return;
    from = { x: event.touches[0].clientX, y: event.touches[0].clientY };
    dx = 0; sideways = false;
    inner.classList.remove('back');
    // iPhones don't send a context menu event for a long press.
    hold = setTimeout(() => { from = null; row.held = true; onHold(); }, 500);
  }, { passive: true });
  row.addEventListener('touchmove', event => {
    if (!from) return;
    const x = event.touches[0].clientX - from.x, y = event.touches[0].clientY - from.y;
    if (Math.abs(x) > 8 || Math.abs(y) > 8) clearTimeout(hold);
    if (!sideways) {
      if (Math.abs(y) > 10) { from = null; return; }
      // The screen's edge belongs to the browser's own back swipe.
      if (Math.abs(x) < 12 || from.x < 24) return;
      sideways = true;
      inner.classList.add('moving');
    }
    dx = x;
    right.hidden = dx <= 0;
    left.hidden = dx >= 0;
    inner.style.transform = `translateX(${dx}px)`;
  }, { passive: true });
  const end = () => {
    clearTimeout(hold);
    if (!from) return;
    from = null;
    if (!sideways) return;
    row.held = true;
    const far = Math.abs(dx) > Math.min(130, row.offsetWidth * .35);
    inner.classList.add('back');
    inner.style.transform = '';
    setTimeout(() => { inner.classList.remove('moving', 'back'); right.hidden = left.hidden = true; }, 290);
    if (far) (dx > 0 ? onRight : onLeft)();
  };
  row.addEventListener('touchend', end);
  row.addEventListener('touchcancel', () => { dx = 0; end(); });
  // The tap that ends a swipe or a long press isn't a tap on the song.
  row.addEventListener('click', event => { if (row.held) { row.held = false; event.stopPropagation(); event.preventDefault(); } }, true);
  row.addEventListener('touchstart', () => { row.held = false; }, { passive: true });
}

function playRow(songs, text) {
  const ticks = songs.reduce((sum, s) => sum + (s.ticks || 0), 0);
  return el('div.play-row', el('span', text || [plural(songs.length), lengthOf(ticks)].filter(Boolean).join(' · ')),
    el('button.shuf', { label: 'Shuffle', disabled: !songs.length, onclick: () => shufflePlay(songs) }, icon('shuffle')),
    el('button.go', { label: 'Play', disabled: !songs.length, onclick: () => play(songs) }, icon('play', true)));
}
const songList = (songs, options) => songs.map((song, i) => songRow(song, () => play(songs, i), options));

function albumCard(album) {
  return el('button.album', { onclick: () => openAlbum(album) }, cover(album, 400), el('b.one', album.name), el('small.one', album.albumArtist?.name || album.year || ''));
}
const albumGrid = albums => el('div.albums', albums.map(albumCard));
function itemLine(item) {
  const open = { artist: openArtist, playlist: openPlaylist, album: openAlbum }[item.type];
  const small = item.type === 'playlist' ? item.count !== undefined && plural(item.count) : item.type === 'album' && item.albumArtist?.name;
  return el('button.line', { onclick: () => open(item) }, item.type === 'playlist' ? playlistCover(item, 160) : cover(item, 160),
    el('div', { style: { 'min-width': 0 } }, el('div.one', item.name), small && el('small.one', small)), (() => { const i = icon('chevron-right'); i.classList.add('chev'); return i; })());
}

// ---------------------------------------------------------------- home

async function loadHome() {
  try {
    const found = await api('home');
    if (found.waiting) return;
    state.home = found;
    state.hostName = found.name;
    if (!store.get('accent')) setAccent(found.accent);
    tell('home');
  } catch { if (!state.home) setTimeout(loadHome, 3000); }
}

const sections = { playlists: 'Playlists', favourites: 'Favourites', albums: 'Albums', artists: 'Artists', songs: 'Songs', genres: 'Genres' };

function homeScreen() {
  const initial = el('span');
  const body = el('div.scroll');
  const chip = (title, action, symbol) => el('button.chip', { onclick: action }, symbol && icon(symbol), title);
  const node = el('section.screen', { label: 'Music' },
    el('header.home-bar', el('button.who', { label: 'The Jam', onclick: openPeople }, initial),
      el('div.chips', chip('Search', openSearch, 'search'),
        Object.entries(sections).map(([key, title]) => chip(title, () => openSection(key))), chip('Theme', openTheme, 'palette'))), body);
  const letter = () => { initial.textContent = (store.get('name') || 'G').slice(0, 1).toUpperCase(); };
  follow(node, 'name', letter);
  follow(node, 'home', () => {
    if (!state.home) return body.replaceChildren(...bones(9));
    body.replaceChildren(...homeRows(state.home));
  });
  return node;
}

/** A row of cards. Its heading opens everything in it when there's an `all` to open. */
function row(title, cards, all) {
  if (!cards.length) return [];
  return [el('h2.row-title', all ? el('button', { onclick: all }, title, icon('chevron-right')) : title), el('div.cards', cards)];
}
const bigCard = (picture, text, action, label) => el('button.card.big', { onclick: action, label }, picture, el('p.two', text));
const smallCard = (picture, title, text, action) => el('button.card.small', { onclick: action }, picture, el('b.one', title), el('small.one', text));
const mixCard = mix => bigCard(mixCover(mix), mix.subtitle, () => openMix(mix), `${mix.title}, ${mix.subtitle}`);
const albumSmall = album => smallCard(cover(album, 400), album.name, ['Album', album.albumArtist?.name].filter(Boolean).join(' • '), () => openAlbum(album));

function homeRows(home) {
  const name = (home.name || '').split(' ')[0];
  return [
    quickGrid(home),
    ...row(name ? `Made For ${name}` : 'Made For You', [
      bigCard(gradient('rgb(26,191,217)', 'rgb(64,51,217)', 'audio-lines', 'DJ'), 'Your music, picked and introduced by your own DJ.', () => command('dj', {}, 'Starting the DJ'), 'DJ'),
      home.onRepeat && bigCard(onRepeatCover(), 'The songs you can’t stop playing, updated as you listen.', () => openPlaylist(home.onRepeat), 'On Repeat'),
      bigCard(gradient('rgb(245,115,51)', 'rgb(217,38,115)', 'dices', 'Surprise Me'), 'Your whole library, shuffled.', () => command('surprise', {}, 'Shuffling the library'), 'Surprise Me'),
      ...(home.dailyMixes || []).map(mixCard)].filter(Boolean)),
    ...row('Your Top Mixes', (home.artistMixes || []).map(mixCard)),
    ...row('Recents', (home.recents || []).map(albumSmall)),
    ...row('Your Playlists', (home.playlists || []).map(p => smallCard(playlistCover(p, 400), p.name, ['Playlist', p.count !== undefined && plural(p.count)].filter(Boolean).join(' • '), () => openPlaylist(p))), () => openSection('playlists')),
    ...row('New in Your Library', (home.added || []).map(albumSmall), () => openSection('albums', 'added')),
  ];
}

/** Up to eight shortcuts: On Repeat, favourites, then a mix, a playlist and an album in turn. */
function quickGrid(home) {
  const tiles = [];
  const add = (title, picture, action) => tiles.push(el('button.tile', { onclick: action }, picture, el('span.two', title)));
  if (home.onRepeat) add(home.onRepeat.name, onRepeatCover(true), () => openPlaylist(home.onRepeat));
  add('Favourites', favouritesCover(), () => openSection('favourites'));
  const mixes = [...home.artistMixes || []], playlists = [...home.playlists || []], albums = [...home.recents || []];
  while (tiles.length < 8 && mixes.length + playlists.length + albums.length) {
    const mix = mixes.shift();
    if (mix) add(mix.title, mixCover(mix, true), () => openMix(mix));
    const list = tiles.length < 8 && playlists.shift();
    if (list) add(list.name, playlistCover(list, 160), () => openPlaylist(list));
    const album = tiles.length < 8 && albums.shift();
    if (album) add(album.name, cover(album, 160), () => openAlbum(album));
  }
  return tiles.length > 1 ? el('div.grid8', tiles.slice(0, tiles.length - tiles.length % 2)) : el('div');
}

// ---------------------------------------------------------------- lists

function filterField(placeholder, change) {
  let timer;
  const input = el('input', { type: 'search', placeholder, label: placeholder, enterkeyhint: 'search', autocomplete: 'off', autocapitalize: 'off', spellcheck: 'false' });
  input.addEventListener('input', () => { clearTimeout(timer); timer = setTimeout(() => change(input.value.trim()), 300); });
  return el('div.filter', el('label.field', icon('search'), input));
}

/** A long list that loads a page at a time as it's scrolled. */
function pagedList(body, path, show, options = '') {
  const holder = el('div');
  const end = el('div', { style: { height: '1px' } });
  body.append(holder, end);
  let query = '', found = [], total = 0, turn = 0, busy = false;
  const list = {
    found: () => found,
    total: () => total,
    async page(from) {
      return api(`${path}?from=${from}${query && `&q=${encodeURIComponent(query)}`}${options}`);
    },
    async restart() {
      const mine = ++turn;
      busy = true;
      holder.replaceChildren(...bones());
      try {
        const page = await list.page(0);
        if (mine !== turn) return;
        found = page.items || [];
        total = page.total;
        holder.replaceChildren(...found.length ? show(found, 0, list) : [query ? empty('No Results', `Nothing matches “${query}”.`, 'search') : empty('Nothing Here Yet')]);
      } catch {
        if (mine === turn) holder.replaceChildren(empty('Couldn’t Load Music', 'Check your connection and try again.', 'triangle-alert', list.restart));
        found = []; total = 0;
      } finally { if (mine === turn) { busy = false; more(); } }
    },
    search(text) { query = text; list.restart(); },
    set(text) { options = text; list.restart(); },
  };
  let visible = false;
  async function more() {
    if (!visible || busy || !found.length || found.length >= total) return;
    busy = true;
    const mine = turn;
    try {
      const page = await list.page(found.length);
      if (mine !== turn) return;
      const start = found.length;
      if (!page.items?.length) { total = found.length; return; }
      found = found.concat(page.items);
      holder.append(...show(found, start, list));
    } catch { await later(3000); } finally {
      if (mine === turn) { busy = false; requestAnimationFrame(() => { visible = end.getBoundingClientRect().top < innerHeight + 900; more(); }); }
    }
  }
  new IntersectionObserver(entries => { visible = entries.at(-1).isIntersecting; more(); }, { root: body, rootMargin: '900px' }).observe(end);
  list.restart();
  return list;
}

function openSection(key, sort) {
  push(() => ({ albums: albumsScreen, artists: artistsScreen, songs: songsScreen, genres: genresScreen, playlists: playlistsScreen, favourites: favouritesScreen })[key](sort));
}

function albumsScreen(sort = 'name') {
  const sorts = { name: 'Name', artist: 'Artist', added: 'Recently Added', year: 'Year' };
  const button = el('button.round.glass', { label: 'Sort By', onclick: () => openMenu(button, Object.entries(sorts).map(([key, title]) =>
    ['arrow-down-up', title, () => { sort = key; list.set(`&sort=${key}`); }, { on: sort === key }])) }, icon('arrow-down-up'));
  const { node, body } = screen('Albums', { large: true, buttons: [button], filter: filterField('Search', text => list.search(text)) });
  let grid;
  const list = pagedList(body, 'albums', (found, start) => {
    if (start === 0) return [grid = albumGrid(found)];
    grid.append(...found.slice(start).map(albumCard));
    return [];
  }, `&sort=${sort}`);
  return node;
}
function artistsScreen() {
  const { node, body } = screen('Artists', { large: true, filter: filterField('Search', text => list.search(text)) });
  const list = pagedList(body, 'artists', (found, start) => found.slice(start).map(itemLine));
  return node;
}
function songsScreen() {
  const { node, body } = screen('Songs', { large: true, filter: filterField('Search', text => list.search(text)) });
  /** The app plays up to 500 songs from here, so the rest of them are read before a shuffle. */
  const whole = async () => {
    const songs = [...list.found()];
    while (songs.length < Math.min(500, list.total())) {
      const page = await list.page(songs.length);
      if (!page.items?.length) break;
      songs.push(...page.items);
    }
    return songs.slice(0, 500);
  };
  const run = async action => { try { await action(await whole()); } catch { toast('Couldn’t load the songs.'); } };
  const list = pagedList(body, 'songs', (found, start) => [
    start === 0 && el('div.top', el('div.play-row', el('span', plural(list.total())),
      el('button.shuf', { label: 'Shuffle', onclick: () => run(shufflePlay) }, icon('shuffle')),
      el('button.go', { label: 'Play', onclick: () => run(songs => play(songs)) }, icon('play', true)))),
    ...found.slice(start).map((song, i) => songRow(song, () => {
      const at = start + i, all = list.found(), first = Math.max(0, Math.min(at, all.length - 500));
      play(all.slice(first, first + 500), at - first);
    }))].filter(Boolean));
  return node;
}
function genresScreen() {
  const { node, body } = screen('Genres', { large: true });
  const genres = state.home?.genres || [];
  body.append(genres.length ? genreGrid(genres) : empty('No Genres', '', 'guitar'));
  return node;
}
const genreGrid = genres => el('div.genres', genres.map(g => el('button.genre', { style: genreStyle(g.title), onclick: () => openMix(g) }, el('span.two', g.title))));

function playlistsScreen() {
  const make = async () => {
    const name = await ask({ title: 'New Playlist', value: '', placeholder: 'Name', action: 'Create' });
    if (!name) return;
    try { await api('playlists', { name, songs: [] }); toast('Playlist created'); } catch { toast('Couldn’t create the playlist.'); }
  };
  const { node, body } = screen('Playlists', { large: true, buttons: [el('button.round.glass', { label: 'New Playlist', onclick: make }, icon('plus'))] });
  const holder = el('div');
  body.append(holder);
  let first = true;
  follow(node, 'playlists', () => {
    const load = () => api('playlists');
    const show = ({ items }) => items?.length ? items.map(itemLine) : empty('No Playlists', '', 'list-music');
    if (first) { first = false; fill(holder, load, show); return; }
    load().then(found => holder.replaceChildren(...[show(found)].flat())).catch(() => {});
  });
  return node;
}
function favouritesScreen() {
  const { node, body } = screen('Favourites', { large: true });
  const holder = el('div');
  let kind = 'songs', found;
  const buttons = ['songs', 'albums', 'artists'].map(key => el('button', { onclick: () => { kind = key; show(); } }, sections[key]));
  const show = () => {
    buttons.forEach((b, i) => { const on = ['songs', 'albums', 'artists'][i] === kind; b.classList.toggle('on', on); b.setAttribute('aria-pressed', on); });
    if (!found) return;
    const items = found[kind] || [];
    holder.replaceChildren(...!items.length ? [empty('No Favourites Yet', 'Tap the heart on something you like.', 'heart')]
      : kind === 'songs' ? [el('div.top', playRow(items)), ...songList(items)] : kind === 'albums' ? [albumGrid(items)] : items.map(itemLine));
  };
  body.append(el('div.segment', buttons), holder);
  show();
  fill(holder, () => api('favourites'), result => { found = result; queueMicrotask(show); return []; });
  return node;
}

// ---------------------------------------------------------------- album, artist, playlist, mix

function heartButton(item) {
  const button = el('button.round.glass', { onclick: () => toggleFavourite(item) });
  follow(button, 'favourite', () => {
    const on = isFavourite(item);
    button.replaceChildren(icon('heart', on));
    button.classList.toggle('liked', on);
    button.setAttribute('aria-label', on ? 'Remove from Favourites' : 'Add to Favourites');
  });
  return button;
}

function openAlbum(album) {
  push(() => {
    let songs = [];
    const heart = el('span');
    const more = el('button.round.glass', { label: 'More', onclick: () => openMenu(more, [
      ['circle-plus', 'Add to Playlist…', () => songs.length && addToPlaylist(songs)],
      ['radio', 'Start Mix', () => startMix(album)],
      ['list-start', 'Play Next', () => songs.length && playNext(songs)],
      ['list-end', 'Add to Queue', () => songs.length && addToQueue(songs)]]) }, icon('ellipsis'));
    const { node, body } = screen(album.name || 'Album', { buttons: [heart, more], playing: () => songs });
    const picture = cover(album, 800);
    Object.assign(picture.style, { width: 'min(280px, 70vw)', borderRadius: '14px' });
    const details = el('small'), controls = el('div', playRow([])), holder = el('div');
    const by = album.albumArtist;
    body.append(el('div.top', picture, el('h1', album.name),
      by?.name && el('button.by', { disabled: !by.id, onclick: () => openArtist({ ...by, type: 'artist', img: by.id }) }, by.name), details, controls), holder);
    fill(holder, () => api(`album/${album.id}`), found => {
      songs = found.songs || [];
      heart.replaceWith(heartButton(found.album));
      details.textContent = found.album.year || '';
      controls.replaceChildren(playRow(songs));
      const discs = new Set(songs.map(s => s.disc || 1)).size > 1;
      return songs.flatMap((song, i) => [
        discs && song.disc !== songs[i - 1]?.disc && el('div.disc', `Disc ${song.disc || 1}`),
        songRow(song, () => play(songs, i), { covers: false, album: false, number: song.index || i + 1 })].filter(Boolean));
    });
    return node;
  });
}

function openArtist(artist) {
  push(() => {
    const heart = el('span');
    const { node, body } = screen(artist.name || 'Artist', { buttons: [heart] });
    const picture = cover({ ...artist, type: 'artist' }, 400);
    Object.assign(picture.style, { width: '180px', borderRadius: '50%' });
    const holder = el('div');
    body.append(el('div.top', picture, el('h1', { style: { 'font-size': '34px' } }, artist.name),
      el('div', { style: { display: 'flex', gap: '12px', margin: '12px 0 20px' } },
        el('button.pill.solid', { onclick: () => startMix(artist) }, icon('radio'), 'Mix'),
        el('button.pill.glass', { onclick: () => command('shuffleArtist', { item: artist.id }, `Shuffling ${artist.name}`) }, icon('shuffle'), 'Shuffle'))), holder);
    fill(holder, () => api(`artist/${artist.id}`), found => {
      heart.replaceWith(heartButton(found.artist));
      const heading = text => el('h2', { style: { 'font-size': '20px', 'font-weight': 700, padding: '0 16px 6px' } }, text);
      const about = found.artist.overview && el('button', { style: { display: 'block', padding: '0 16px 20px' }, onclick: () => { text.style.webkitLineClamp = text.style.webkitLineClamp ? '' : '4'; } });
      const text = el('p.two', found.artist.overview || '');
      text.style.webkitLineClamp = '4';
      about?.append(text);
      return [about && heading('About'), about, heading('Discography'), found.albums?.length ? albumGrid(found.albums) : empty('No Albums', '', 'square-stack')];
    });
    return node;
  });
}

function openMix(mix) {
  push(() => {
    let songs = [], saved = false;
    const save = el('button.round.glass', { label: 'Save as Playlist', onclick: async () => {
      if (saved || !songs.length) return;
      save.disabled = true;
      try {
        await api('playlists', { name: mix.title, songs: ids(songs) });
        saved = true;
        save.replaceChildren(icon('check'));
        toast('Saved as a playlist');
      } catch { toast('Couldn’t save the mix.'); }
      save.disabled = saved;
    } }, icon('plus'));
    const { node, body } = screen(mix.title, { buttons: [save], playing: () => songs });
    const picture = mixCover(mix);
    Object.assign(picture.style, { width: 'min(240px, 64vw)', borderRadius: '8px' });
    const controls = el('div', playRow([])), holder = el('div');
    body.append(el('div.top', picture, el('h1', mix.title), mix.subtitle && el('small', mix.subtitle), controls), holder);
    fill(holder, () => api(`mix?id=${encodeURIComponent(mix.id)}`), found => {
      songs = found.songs || [];
      controls.replaceChildren(playRow(songs));
      return songs.length ? songList(songs) : empty('Nothing in This Mix Yet');
    });
    return node;
  });
}

function openPlaylist(list) {
  push(() => {
    const canEdit = !isOnRepeat(list);
    let songs = [], editing = false;
    const change = async (what, body) => {
      try { await api(`playlist/${list.id}/${what}`, body); return true; } catch { toast('Couldn’t change the playlist.'); load(); return false; }
    };
    const button = el('button.round.glass', { label: 'Edit Playlist', onclick: () => {
      if (editing) { editing = false; draw(); return; }
      openMenu(button, [
        ['plus', 'Add Songs', () => addSongs(list, songs)],
        ['arrow-down-up', 'Edit Songs', () => { editing = true; draw(); }],
        ['pencil', 'Rename…', rename], '-', ['trash-2', 'Delete Playlist', remove, { red: true }]]);
    } });
    const { node, body, heading } = screen(list.name, { buttons: canEdit ? [button] : [], playing: () => songs });
    const title = el('h1', list.name), controls = el('div', playRow([])), holder = el('div');
    const picture = playlistCover(list, 400);
    Object.assign(picture.style, { width: 'min(220px, 60vw)', borderRadius: '16px' });
    body.append(el('div.top', picture, title, controls,
      canEdit && el('div', { style: { display: 'flex', 'margin-bottom': '10px' } }, el('button.pill.glass', { onclick: () => addSongs(list, songs) }, icon('plus'), 'Add Songs'))), holder);

    async function rename() {
      const name = await ask({ title: 'Rename Playlist', value: list.name, placeholder: 'Name', action: 'Save' });
      if (!name || name === list.name) return;
      if (await change('rename', { name })) { list = { ...list, name }; title.textContent = heading.textContent = name; }
    }
    async function remove() {
      if (!await ask({ title: `Delete ${list.name}?`, text: 'It goes from the host’s library for good. The songs stay.', action: 'Delete', red: true })) return;
      if (await change('delete', {})) { toast('Playlist deleted'); back(); }
    }
    function takeOut(song) {
      songs = songs.filter(s => s !== song);
      draw();
      change('remove', { entries: [song.entry] });
    }
    function draw() {
      button.replaceChildren(icon(editing ? 'check' : 'ellipsis'));
      button.setAttribute('aria-label', editing ? 'Done' : 'Edit Playlist');
      controls.replaceChildren(playRow(songs));
      if (!songs.length) return holder.replaceChildren(empty('No Songs Yet', canEdit ? 'Add some with the button above.' : ''));
      if (!editing) {
        return holder.replaceChildren(...songs.map((song, i) => songRow(song, () => play(songs, i), { remove: canEdit && song.entry ? () => takeOut(song) : undefined })));
      }
      holder.replaceChildren(...songs.map(song => {
        const row = songRow(song, () => {}, { tail: () => el('span.more.grip', { label: 'Reorder' }, icon('menu')) });
        row.querySelector('.song').prepend(el('button.minus', { label: `Remove ${song.name}`, onclick: () => takeOut(song) }, icon('circle-minus')));
        return row;
      }));
    }
    sortable(holder, body, (from, to) => {
      const [song] = songs.splice(from, 1);
      songs.splice(to, 0, song);
      draw();
      change('move', { entry: song.entry, to });
    });
    async function load() {
      const found = await api(`playlist/${list.id}`);
      songs = found.songs || [];
      return found;
    }
    fill(holder, load, () => { queueMicrotask(draw); return []; });
    let ready = false;
    follow(node, 'playlists', () => { if (ready && !editing) load().then(draw).catch(() => {}); ready = true; });
    draw.call();
    holder.replaceChildren(...bones());
    return node;
  });
}

/** Lets rows be dragged by their grips. Tells `moved` where a row was and where it went. */
function sortable(holder, scroller, moved) {
  holder.addEventListener('pointerdown', event => {
    const grip = event.target.closest('.grip');
    if (!grip) return;
    event.preventDefault();
    const rows = [...holder.children], row = [...rows].find(r => r.contains(grip));
    const from = rows.indexOf(row), height = row.offsetHeight, start = event.clientY + scroller.scrollTop;
    let to = from, y = event.clientY, frame;
    row.classList.add('lifted');
    grip.setPointerCapture(event.pointerId);
    const place = () => {
      const moves = y + scroller.scrollTop - start;
      row.style.transform = `translateY(${moves}px)`;
      to = Math.max(0, Math.min(rows.length - 1, from + Math.round(moves / height)));
      rows.forEach((other, i) => {
        if (other === row) return;
        const shift = i > from && i <= to ? -height : i < from && i >= to ? height : 0;
        other.style.transition = 'transform .2s';
        other.style.transform = shift ? `translateY(${shift}px)` : '';
      });
    };
    const roll = () => {
      const box = scroller.getBoundingClientRect();
      const speed = y < box.top + 60 ? -8 : y > box.bottom - 60 ? 8 : 0;
      if (speed) { scroller.scrollTop += speed; place(); }
      frame = requestAnimationFrame(roll);
    };
    roll();
    const move = e => { y = e.clientY; place(); };
    const end = e => {
      cancelAnimationFrame(frame);
      grip.removeEventListener('pointermove', move);
      grip.removeEventListener('pointerup', end);
      grip.removeEventListener('pointercancel', end);
      rows.forEach(r => { r.style.transition = r.style.transform = ''; });
      row.classList.remove('lifted');
      if (e.type === 'pointerup' && to !== from) moved(from, to);
    };
    grip.addEventListener('pointermove', move);
    grip.addEventListener('pointerup', end);
    grip.addEventListener('pointercancel', end);
  });
}

function addToPlaylist(songs) {
  openSheet('Add to Playlist', (body, handle) => {
    const add = async (list, name) => {
      try {
        if (list) await api(`playlist/${list.id}/add`, { songs: ids(songs) });
        else await api('playlists', { name, songs: ids(songs) });
        toast(`Added to ${list?.name || name}`);
        handle.close();
      } catch { toast('Couldn’t add to the playlist.'); }
    };
    const holder = el('div');
    body.append(el('div.group', el('button.cell.tint', { onclick: async () => {
      const name = await ask({ title: 'New Playlist', value: '', placeholder: 'Name', action: 'Create' });
      if (name) add(null, name);
    } }, icon('plus'), 'New Playlist…')), holder);
    fill(holder, () => api('playlists'), ({ items }) => {
      const lists = (items || []).filter(p => !isOnRepeat(p));
      return lists.length ? el('div.group', lists.map(p => el('button.cell', { onclick: () => add(p) }, cover(p, 160), el('span.one', p.name)))) : [];
    });
  });
}

function addSongs(list, existing) {
  const inside = new Set(ids(existing));
  openSheet('Add Songs', body => {
    const holder = el('div');
    let turn = 0;
    const show = songs => songs.length ? songs.map(song => {
      const mark = el('span.more.tint', icon(inside.has(song.id) ? 'circle-check' : 'circle-plus'));
      return songRow(song, async () => {
        if (mark.dataset.added) return;
        mark.dataset.added = '1';
        mark.replaceChildren(icon('circle-check'));
        inside.add(song.id);
        try { await api(`playlist/${list.id}/add`, { songs: [song.id] }); } catch {
          delete mark.dataset.added;
          mark.replaceChildren(icon('circle-plus'));
          toast('Couldn’t add that song.');
        }
      }, { tail: () => mark });
    }) : empty('No Results', '', 'search');
    const recent = () => fill(holder, () => api('recent'), ({ items }) => items?.length ? [el('div.label', { style: { padding: '4px 16px' } }, 'Recently Played'), ...show(items)] : []);
    body.append(filterField('Songs', text => {
      const mine = ++turn;
      if (!text) return recent();
      api(`search?q=${encodeURIComponent(text)}`).then(({ items }) => { if (mine === turn) holder.replaceChildren(...[show(items.filter(i => i.type === 'song'))].flat()); }).catch(() => toast('Couldn’t search.'));
    }), holder);
    recent();
  }, { tall: true });
}

// ---------------------------------------------------------------- search

const words = { song: 'Song', album: 'Album', artist: 'Artist', playlist: 'Playlist' };
const plain = text => (text || '').normalize('NFKD').replace(/\p{M}/gu, '').toLowerCase().trim();
function score(item, term) {
  const name = plain(item.name), by = plain(item.type === 'artist' ? item.name : leadOf(item));
  let points = name === term ? 10 : name.startsWith(term) ? 7 : name.split(/\s+/).some(w => w.startsWith(term)) ? 5 : name.includes(term) ? 3
    : by.includes(term) || by && term.includes(by) ? 2 : 0;
  if (points && item.type === 'artist') points += 1.5;
  return points;
}
const recents = {
  all() { try { return JSON.parse(store.get('recents.' + code) || '[]'); } catch { return []; } },
  add(item) { recents.save([item, ...recents.all().filter(i => i.id !== item.id)].slice(0, 20)); },
  remove(item) { recents.save(recents.all().filter(i => i.id !== item.id)); },
  save(items) { store.set('recents.' + code, JSON.stringify(items)); },
};

function openSearch() {
  push(() => {
    const input = el('input', { type: 'text', placeholder: 'What do you want to listen to?', label: 'Search music', enterkeyhint: 'search', autocomplete: 'off', autocapitalize: 'off', autocorrect: 'off', spellcheck: 'false' });
    const clear = el('button.dim', { label: 'Clear', hidden: true, onclick: () => { input.value = ''; change(); input.focus(); } }, icon('circle-x'));
    const body = el('div.scroll');
    const node = el('section.screen', { label: 'Search' }, el('header.bar', el('label.field', icon('search'), input, clear),
      el('button.glass', { style: { height: '44px', 'border-radius': '22px', padding: '0 16px' }, onclick: back }, 'Cancel')), body);
    let turn = 0, timer;
    const line = (item, songs, recent) => {
      const open = { artist: openArtist, playlist: openPlaylist, album: openAlbum }[item.type];
      const tap = () => {
        input.blur();
        recents.add(item);
        if (item.type === 'song') play(songs, songs.indexOf(item)); else open(item);
      };
      const more = item.type === 'song' && el('button.more', { label: `More for ${item.name}`, onclick: () => openMenu(more, songMenu(item)) }, icon('ellipsis'));
      const mark = item.type === 'song' && el('button.more', { onclick: () => toggleFavourite(item) });
      const name = el('div.one', item.name);
      const row = el('div.song', el('button.main', { onclick: tap }, item.type === 'playlist' ? playlistCover(item, 160) : cover(item, 160),
        el('div.words', name, el('div.sub', el('span.one', [words[item.type], item.type === 'song' ? artistsOf(item) : item.type === 'album' ? item.albumArtist?.name : ''].filter(Boolean).join(' • '))))),
        more, mark, recent && el('button.more', { label: 'Remove', onclick: () => { recents.remove(item); start(); } }, icon('x')));
      if (item.type === 'artist') row.querySelector('.cover').style.borderRadius = '50%';
      follow(row, ['song', 'favourite'], () => {
        name.classList.toggle('tint', state.now?.song === item.id);
        if (!mark) return;
        const on = isFavourite(item);
        mark.replaceChildren(icon(on ? 'circle-check' : 'circle-plus'));
        mark.style.color = on ? '#34c759' : '';
        mark.setAttribute('aria-label', on ? 'Remove from Favourites' : 'Add to Favourites');
      });
      return row;
    };
    const start = () => {
      const items = recents.all(), genres = state.home?.genres || [];
      const songs = items.filter(i => i.type === 'song');
      body.replaceChildren(...[
        items.length && el('div', { style: { display: 'flex', 'align-items': 'baseline', padding: '12px 16px 6px' } }, el('h2', { style: { flex: 1, 'font-size': '22px', 'font-weight': 700 } }, 'Recent searches'),
          el('button.tint', { style: { 'font-size': '15px' }, onclick: () => { recents.save([]); start(); } }, 'Clear')),
        ...items.map(i => line(i, songs, true)),
        genres.length && el('h2.row-title', { style: { 'padding-top': '18px', 'padding-bottom': '6px' } }, 'Browse all'), genres.length && genreGrid(genres)].filter(Boolean));
    };
    const change = () => {
      clearTimeout(timer);
      const text = input.value.trim(), mine = ++turn;
      clear.hidden = !input.value;
      if (!text) return start();
      timer = setTimeout(async () => {
        if (!body.querySelector('.song')) body.replaceChildren(el('div.spin'));
        try {
          const { items } = await api(`search?q=${encodeURIComponent(text)}`);
          if (mine !== turn) return;
          const term = plain(text);
          const hits = (items || []).map((item, i) => ({ item, i, s: score(item, term) })).sort((a, b) => b.s - a.s || a.i - b.i).map(h => h.item);
          const songs = hits.filter(h => h.type === 'song');
          const names = [...new Set(hits.flatMap(h => [h.name, h.type === 'artist' ? '' : leadOf(h)]).map(n => n.toLowerCase()).filter(n => n.startsWith(text.toLowerCase()) && n !== text.toLowerCase()))].slice(0, 4);
          body.replaceChildren(...names.map(n => el('div.song', el('button.main', { onclick: () => { input.value = n; change(); } }, el('span.dim', icon('search')),
            el('span.one', el('span.dim', n.slice(0, text.length)), n.slice(text.length))), el('button.more', { label: `Fill in ${n}`, onclick: () => { input.value = n + ' '; change(); input.focus(); } }, icon('arrow-up-left')))),
            ...hits.length ? hits.map(h => line(h, songs)) : [empty(`No Results for “${text}”`, 'Check the spelling or try a new search.', 'search')]);
        } catch { if (mine === turn) body.replaceChildren(empty('Couldn’t Search', 'Check your connection and try again.', 'triangle-alert', change)); }
      }, 300);
    };
    input.addEventListener('input', change);
    input.addEventListener('keydown', event => { if (event.key === 'Enter') input.blur(); });
    start();
    setTimeout(() => input.focus({ preventScroll: true }), 50);
    return node;
  });
}

// ---------------------------------------------------------------- the player

function miniPlayer() {
  const holder = el('span'), name = el('b.one'), by = el('small.one');
  const button = el('button', { onclick: togglePlay });
  const progress = el('div.progress', { 'aria-hidden': 'true' }, el('i'));
  const node = el('div.mini.glass.off', el('button.open', { label: 'Open player', onclick: () => { if (!node.swiped) openPlayer(); node.swiped = false; } }, holder, el('div.text', name, by)), button,
    el('button', { label: 'Stop the music', onclick: async () => { if (await ask({ title: 'Stop the music?', text: 'This clears the queue for everyone.', action: 'Stop', red: true })) command('stop'); } }, icon('x')), progress);
  setInterval(() => {
    if (!document.hidden && state.now?.active) progress.firstChild.style.transform = `scaleX(${state.now.length ? position() / state.now.length : 0})`;
  }, 500);
  let picture = '';
  follow(node, ['song', 'now'], () => {
    const song = currentSong(), active = !!state.now?.active;
    node.classList.toggle('off', !active);
    node.inert = !active;
    document.documentElement.style.setProperty('--mini', active ? '64px' : '0px');
    if (!active) return;
    name.textContent = song?.name || state.now.title || '';
    by.textContent = song ? leadOf(song) : state.now.artist || '';
    const key = `${song?.img}`;
    if (picture !== key) { picture = key; holder.replaceChildren(cover(song, 160)); }
    button.replaceChildren(icon(state.now.playing ? 'pause' : 'play', true));
    button.setAttribute('aria-label', state.now.playing ? 'Pause' : 'Play');
    if (!node.isConnected) return;
    document.title = song ? `${song.name} · Fakeflix Jam` : 'Fakeflix Jam';
  });
  // A sideways swipe changes song.
  let from = null;
  node.addEventListener('pointerdown', event => { from = { x: event.clientX, y: event.clientY }; node.swiped = false; });
  node.addEventListener('pointerup', event => {
    if (!from) return;
    const x = event.clientX - from.x, y = event.clientY - from.y;
    from = null;
    if (Math.abs(x) > 60 && Math.abs(x) > Math.abs(y) * 1.5) { node.swiped = true; command(x < 0 ? 'next' : 'previous'); }
    else if (y < -30) { node.swiped = true; openPlayer(); }
  });
  return node;
}

function openPlayer() {
  if (app.querySelector('.player')) return;
  const isBook = () => state.now?.kind !== 'music';
  const backdrop = el('div.backdrop'), centre = el('div.centre');
  const title = el('h1.two'), by = el('button.by.one', { onclick: () => { const song = currentSong(); if (song && artistOf(song)) goToArtist(song); } }), badge = el('span');
  const heart = el('button', { onclick: () => currentSong() && toggleFavourite(currentSong()) });
  const more = el('button.round', { label: 'More', onclick: () => {
    const song = currentSong();
    openMenu(more, [song && ['circle-plus', 'Add to Playlist…', () => addToPlaylist([song])], song && ['radio', 'Start Mix', () => startMix(song)],
      ['sliders-vertical', 'Equaliser', openEqualiser], song?.albumID && ['square-stack', 'Go to Album', () => goToAlbum(song)],
      song && artistOf(song) && ['mic-vocal', 'Go to Artist', () => goToArtist(song)],
      ['sparkles', 'Studio Mode', openStudio]]);
  } }, icon('ellipsis'));
  const slider = el('input', { type: 'range', min: 0, max: 1000, step: 1, label: 'Position' });
  const passed = el('span'), left = el('span');
  let dragging = false, words = false, timer;
  slider.addEventListener('input', () => { dragging = true; tick(); });
  slider.addEventListener('change', () => {
    const ms = Math.round(slider.value / 1000 * (state.now?.length || 0));
    dragging = false;
    expect({ ms });
    command('seek', { ms });
  });
  const playButton = el('button.play', { onclick: togglePlay });
  const nextButton = el('button', { label: 'Next', onclick: () => command('next') }, icon('skip-forward', true));
  const lyricsButton = el('button', { label: 'Lyrics', onclick: () => { words = !words; draw(true); } }, icon('message-square-quote'));
  const shuffle = el('button', { label: 'Shuffle', onclick: () => { expect({ shuffled: !state.now.shuffled }); command('shuffle'); } }, icon('shuffle'));
  const repeat = el('button', { label: 'Repeat', onclick: () => { expect({ repeat: { off: 'all', all: 'one', one: 'off' }[state.now.repeat] }); command('repeat'); } });
  const people = el('button', { label: 'Who’s here', onclick: openPeople }, icon('users'));
  const list = el('button', { label: 'Up Next', onclick: openQueue }, icon('list'));
  const where = el('b.one');
  const bar = el('div.player-bar', el('button.round', { label: 'Close player', onclick: () => handle.close() }, icon('chevron-down')),
    el('div', el('small', 'Playing on'), where), more);
  const body = el('div.body', bar, centre, el('div.names', el('div', title, by, badge), heart),
    el('div.scrub', slider, el('div', passed, left)),
    el('div.controls', shuffle, el('button', { label: 'Previous', onclick: () => command('previous') }, icon('skip-back', true)), playButton, nextButton, repeat),
    el('div.tools', lyricsButton, people, list));
  const node = el('div.sheet.player', { role: 'dialog', 'aria-modal': 'true', label: 'Player' }, backdrop, el('div.dark'), body);
  const handle = overlay(node, { onclose: () => clearInterval(timer) });
  dragSheet(node, body, handle);

  let shown = '';
  function draw(force) {
    const song = currentSong();
    const key = `${state.now?.song}${words}${song?.img}`;
    if (!force && shown === key) return;
    shown = key;
    if (words && song) { centre.replaceChildren(lyricsView(song)); return; }
    const picture = cover(song, 800);
    centre.replaceChildren(picture);
    swipeCover(picture);
  }
  follow(node, ['song', 'now', 'favourite'], () => {
    const now = state.now, song = currentSong();
    if (!now?.active) { if (node.isConnected) handle.close(); return; }
    where.textContent = state.hostName ? `${state.hostName}’s phone` : 'the host’s phone';
    title.textContent = song?.name || now.title || '';
    by.disabled = !song || !artistOf(song);
    by.textContent = song ? [leadOf(song), song.album].filter(Boolean).join(' · ') : now.artist || '';
    badge.replaceChildren(...now.quality ? [el('span.badge', now.lossless && icon('audio-lines'), now.quality, !now.original && el('span.dim', 'Converted'))] : []);
    const image = song && imageURL(song, 160);
    if (backdrop.dataset.image !== (image || '')) { backdrop.dataset.image = image || ''; backdrop.style.backgroundImage = image ? `url("${image}")` : ''; }
    const liked = song && isFavourite(song);
    heart.replaceChildren(icon('heart', liked));
    heart.classList.toggle('liked', !!liked);
    heart.setAttribute('aria-label', liked ? 'Remove from Favourites' : 'Add to Favourites');
    heart.hidden = !song;
    centre.classList.toggle('paused', !now.playing);
    playButton.replaceChildren(icon(now.playing ? 'pause' : 'play', true));
    playButton.setAttribute('aria-label', now.playing ? 'Pause' : 'Play');
    playButton.classList.toggle('wait', !!now.buffering);
    // A book may have another chapter in the same file, and a queue on repeat starts again.
    nextButton.disabled = !isBook() && now.repeat === 'off' && now.index + 1 >= now.count;
    for (const [button, on] of [[lyricsButton, words], [shuffle, now.shuffled], [repeat, now.repeat !== 'off']]) {
      button.classList.toggle('on', !!on);
      button.setAttribute('aria-pressed', !!on);
    }
    repeat.replaceChildren(icon(now.repeat === 'one' ? 'repeat-1' : 'repeat'));
    repeat.disabled = shuffle.disabled = lyricsButton.disabled = isBook();
    draw();
    tick();
  });
  function tick() {
    const length = state.now?.length || 0;
    const ms = dragging ? slider.value / 1000 * length : position();
    if (!dragging) slider.value = length ? Math.round(ms / length * 1000) : 0;
    slider.style.setProperty('--at', `${slider.value / 10}%`);
    slider.setAttribute('aria-valuetext', clock(ms));
    passed.textContent = clock(ms);
    left.textContent = `-${clock(length - ms)}`;
  }
  timer = setInterval(tick, 250);
  lyricsButton.addEventListener('click', () => { lyricsButton.classList.toggle('on', words); });
}

/** Swiping the cover follows the finger, then the next or previous song comes in from the other side. */
function swipeCover(picture) {
  let from = null;
  picture.addEventListener('pointerdown', event => { from = event; picture.setPointerCapture(event.pointerId); picture.dataset.sideways = ''; });
  picture.addEventListener('pointermove', event => {
    if (!from) return;
    const x = event.clientX - from.clientX, y = event.clientY - from.clientY;
    if (!picture.dataset.sideways && Math.abs(x) < Math.abs(y) + 10) return;
    picture.dataset.sideways = '1';
    event.stopPropagation();
    picture.style.transition = 'none';
    picture.style.transform = `translateX(${x}px) rotate(${x / 40}deg)`;
  });
  const end = event => {
    if (!from) return;
    const x = event.clientX - from.clientX, sideways = picture.dataset.sideways;
    from = null;
    picture.style.transition = '';
    picture.style.transform = '';
    if (sideways && Math.abs(x) > 90 && event.type === 'pointerup') command(x < 0 ? 'next' : 'previous');
  };
  picture.addEventListener('pointerup', end);
  picture.addEventListener('pointercancel', end);
}

/** A song's lyrics, the line being sung lit and kept in the middle. */
function lyricsView(song, line) {
  const box = el('div.lyrics', el('div.spin'));
  let lines = [], shown = -1, held = 0;
  box.addEventListener('pointerdown', () => { held = Date.now(); });
  api(`lyrics/${song.id}`).then(found => {
    lines = found.lines || [];
    if (!lines.length) return box.replaceChildren(empty('No Lyrics', '', 'message-square-quote'));
    const timed = lines.some(l => l.start !== undefined);
    box.classList.toggle('timed', timed);
    box.replaceChildren(...lines.map(l => el('p', { onclick: () => { if (l.start !== undefined) { expect({ ms: l.start }); command('seek', { ms: l.start }); } } }, l.text || '♪')));
    if (!timed) return;
    const timer = setInterval(() => {
      if (!box.isConnected) return clearInterval(timer);
      const at = position() + 200;
      let current = -1;
      lines.forEach((l, i) => { if (l.start !== undefined && l.start <= at) current = i; });
      if (current === shown) return;
      box.children[shown]?.classList.remove('on');
      shown = current;
      const p = box.children[current];
      if (!p) return;
      p.classList.add('on');
      if (Date.now() - held > 3000) box.scrollTo({ top: p.offsetTop - box.clientHeight / 2 + p.offsetHeight / 2, behavior: 'smooth' });
    }, 200);
  }).catch(() => box.replaceChildren(empty('No Lyrics', '', 'message-square-quote')));
  return box;
}

function openStudio() {
  const glow = el('div.glow'), holder = el('div'), title = el('h1'), by = el('p.dim'), line = el('div.now-line');
  const node = el('div.studio', { role: 'dialog', 'aria-modal': 'true', label: 'Studio Mode', style: { '--second': 'rgba(255,255,255,.65)' } }, glow, holder, el('div', title, by), line,
    el('button.round.glass.shut', { label: 'Close', onclick: () => handle.close() }, icon('x')));
  let lines = [], shown = '', timer;
  const handle = overlay(node, { onclose: () => clearInterval(timer) });
  follow(node, 'song', () => {
    const song = currentSong();
    if (!song || shown === song.id) return;
    shown = song.id;
    title.textContent = song.name;
    by.textContent = artistsOf(song);
    holder.replaceChildren(cover(song, 800));
    const image = imageURL(song, 160);
    glow.style.backgroundImage = image ? `url("${image}")` : '';
    lines = [];
    line.textContent = '';
    api(`lyrics/${song.id}`).then(found => { if (shown === song.id) lines = (found.lines || []).filter(l => l.start !== undefined); }).catch(() => {});
  });
  timer = setInterval(() => { line.textContent = lines.findLast(l => l.start <= position() + 200)?.text || ''; }, 200);
}

function openQueue() {
  const more = el('button.round.glass', { label: 'More', onclick: () => openMenu(more, [['dices', 'Surprise Me', () => command('surprise', {}, 'Shuffling the library')]]) }, icon('ellipsis'));
  openSheet('Queue', (body, handle, node) => {
    const now = el('div'), label = el('div.label', { style: { padding: '12px 16px 4px' } }), next = el('div');
    body.append(el('div.label', { style: { padding: '4px 16px' } }, 'Now Playing'), now, label, next);
    let upcoming = [], dragging = false;
    const line = (song, isCurrent) => {
      const at = song.at;
      const row = el('div.song', el('button.main', { onclick: () => { if (!isCurrent) command('jump', { index: at, item: song.id }); } }, cover(song, 160),
        el('div.words', el('div.one', { class: isCurrent ? 'one tint' : 'one' }, song.name || 'Unavailable'), el('div.sub', el('span.one', [artistsOf(song), song.by && `Added by ${song.by}`].filter(Boolean).join(' · '))))),
        !isCurrent && el('button.more', { label: `Remove ${song.name}`, onclick: () => take(song) }, icon('circle-minus')),
        !isCurrent && el('span.more.grip', { label: 'Reorder' }, icon('menu')));
      return row;
    };
    const take = song => {
      state.queue = state.queue.filter(s => s !== song).map(s => s.at > song.at ? { ...s, at: s.at - 1 } : s);
      tell('queue');
      command('remove', { index: song.at, item: song.id });
    };
    next.addEventListener('pointerdown', event => { if (event.target.closest('.grip')) dragging = true; }, true);
    const release = () => { if (dragging) { dragging = false; setTimeout(draw); } };
    next.addEventListener('pointerup', release);
    next.addEventListener('pointercancel', release);
    sortable(next, body, (from, to) => {
      const song = upcoming[from], index = song.at, target = upcoming[to].at;
      const moved = [...upcoming];
      moved.splice(to, 0, ...moved.splice(from, 1));
      const first = upcoming[0].at;
      state.queue = [...state.queue.filter(s => !upcoming.includes(s)), ...moved.map((s, i) => ({ ...s, at: first + i }))];
      command('move', { index, item: song.id, to: target });
    });
    function draw() {
      if (dragging) return;
      const index = state.now?.index ?? 0;
      const current = currentSong();
      upcoming = state.queue.filter(s => s.at > index);
      now.replaceChildren(...current ? [line(current, true)] : []);
      label.replaceChildren(icon(state.now?.shuffled ? 'shuffle' : 'list'), state.now?.shuffled ? 'Shuffling' : 'Next Up');
      next.replaceChildren(...upcoming.length ? upcoming.map(s => line(s)) : [el('p.dim', { style: { padding: '10px 16px' } }, 'Nothing queued. Add songs from anywhere in the library.')]);
      const rest = state.total - (state.queue.at(-1)?.at ?? -1) - 1;
      if (rest > 0) next.after(moreText(rest)); else node.querySelector('.rest')?.remove();
    }
    const moreText = rest => { node.querySelector('.rest')?.remove(); return el('p.dim.rest', { style: { padding: '12px 16px' } }, `And ${plural(rest)} more`); };
    const shuffle = el('button.glass', { onclick: () => { expect({ shuffled: !state.now.shuffled }); command('shuffle'); } }, icon('shuffle'), 'Shuffle');
    const timerText = el('span', 'Timer');
    const timer = el('button.glass', { onclick: () => openMenu(timer, [state.now?.sleep > 0 && ['moon', 'Turn Off Timer', () => command('sleep', { minutes: 0 }), { red: true }],
      ...[15, 30, 45, 60].map(m => ['timer', `${m} Minutes`, () => command('sleep', { minutes: m })])]) }, icon('timer'), timerText);
    node.append(el('div.foot', shuffle, timer));
    let key = '';
    follow(node, ['queue', 'song', 'now'], () => {
      const fresh = `${state.now?.index}|${state.now?.song}|${state.now?.shuffled}|${state.total}|${state.queue.map(s => s.id + s.at + (s.by || '')).join()}`;
      if (fresh !== key) { key = fresh; draw(); }
      shuffle.classList.toggle('tint', !!state.now?.shuffled);
      timer.classList.toggle('tint', state.now?.sleep > 0);
      if (!(state.now?.sleep > 0)) timerText.textContent = 'Timer';
    });
    const countdown = setInterval(() => {
      if (!node.isConnected) return clearInterval(countdown);
      if (state.now?.sleep > 0) timerText.textContent = clock(state.now.sleep * 1000 - (performance.now() - state.at));
    }, 500);
  }, { left: more });
}

// ---------------------------------------------------------------- equaliser

const presets = {
  Flat: [0, 0, 0, 0, 0, 0], 'Bass Booster': [6, 4, 1, 0, 0, 0], 'Bass Reducer': [-6, -4, -1, 0, 0, 0],
  'Treble Booster': [0, 0, 0, 1, 4, 6], 'Treble Reducer': [0, 0, 0, -1, -4, -6], 'Vocal Booster': [-2, -1, 2, 4, 3, 0],
  'Spoken Word': [-4, -2, 2, 4, 3, -2], Acoustic: [3, 2, 1, 1, 2, 2], Electronic: [4, 3, 0, -1, 2, 4],
  'Hip-Hop': [5, 4, 1, -1, 1, 2], Pop: [-1, 1, 3, 3, 1, -1], Rock: [4, 2, -1, 0, 2, 4], Loudness: [5, 2, 0, 0, 2, 5],
};
function openEqualiser() {
  openSheet('Equaliser', body => {
    let on = false, gains = [0, 0, 0, 0, 0, 0], busy = 0, timer;
    const send = () => { busy = Date.now(); clearTimeout(timer); timer = setTimeout(() => command('eq', { on, gains }), 120); };
    const toggle = el('button.switch.end', { role: 'switch', label: 'Equaliser', onclick: () => { on = !on; draw(); send(); } });
    const curve = document.createElementNS('http://www.w3.org/2000/svg', 'svg');
    const path = document.createElementNS('http://www.w3.org/2000/svg', 'path');
    Object.entries({ fill: 'none', stroke: 'var(--accent)', 'stroke-width': 3, 'stroke-linecap': 'round' }).forEach(([k, v]) => path.setAttribute(k, v));
    curve.append(path);
    const thumbs = [];
    const bands = el('div.bands', curve, ['60', '150', '400', '1k', '2.4k', '15k'].map((name, i) => {
      const thumb = el('i');
      thumbs.push(thumb);
      const track = el('div.track', { role: 'slider', tabindex: 0, label: `${name} hertz`, 'aria-valuemin': -12, 'aria-valuemax': 12 }, thumb);
      const set = event => {
        const box = track.getBoundingClientRect();
        const value = Math.round(Math.max(-12, Math.min(12, (1 - (event.clientY - box.top - 11) / (box.height - 22)) * 24 - 12)));
        if (value !== gains[i]) { gains = gains.with(i, value); draw(); send(); }
      };
      track.addEventListener('pointerdown', event => { track.setPointerCapture(event.pointerId); set(event); });
      track.addEventListener('pointermove', event => { if (track.hasPointerCapture(event.pointerId)) set(event); });
      track.addEventListener('keydown', event => {
        const by = { ArrowUp: 1, ArrowDown: -1 }[event.key];
        if (by) { event.preventDefault(); gains = gains.with(i, Math.max(-12, Math.min(12, gains[i] + by))); draw(); send(); }
      });
      return el('div.band', track, name);
    }));
    const rows = Object.entries(presets).map(([name, values]) => {
      const tick = el('span.end.tint', icon('check'));
      return { values, tick, node: el('button.cell', { onclick: () => { gains = [...values]; on = true; draw(); send(); } }, name, tick) };
    });
    body.append(el('div.group', el('div.cell', 'Equaliser', toggle)), el('p.note', 'Shapes how music sounds on the host’s iPhone, from bass on the left to treble on the right.'),
      el('div.group', bands), el('div.label', 'Presets'), el('div.group', rows.map(r => r.node)));
    function draw() {
      toggle.classList.toggle('on', on);
      toggle.setAttribute('aria-checked', on);
      bands.classList.toggle('off', !on);
      const width = curve.clientWidth || 320;
      const points = gains.map((g, i) => [width * (i + .5) / 6, 169 - 158 * (g + 12) / 24]);
      path.setAttribute('d', points.map(([x, y], i) => {
        if (!i) return `M${x} ${y}`;
        const [px, py] = points[i - 1], middle = (px + x) / 2;
        return `C${middle} ${py} ${middle} ${y} ${x} ${y}`;
      }).join(''));
      thumbs.forEach((t, i) => {
        t.style.top = `${points[i][1] - 11}px`;
        t.parentElement.setAttribute('aria-valuenow', gains[i]);
      });
      rows.forEach(r => { r.tick.hidden = !on || r.values.join() !== gains.join(); });
    }
    follow(body, 'now', () => {
      // While someone drags here, the phone's slightly older answer doesn't pull the slider back.
      if (Date.now() - busy < 1500 || !state.now?.eq) return draw();
      on = state.now.eq.on;
      gains = [...state.now.eq.gains];
      draw();
    });
    requestAnimationFrame(draw);
  });
}

// ---------------------------------------------------------------- theme and people

const accents = { violet: ['#6b4fd8', '#7a5cf0'], indigo: ['#4859dd', '#5468ed'], blue: ['#0263d5', '#1371ea'], sky: ['#056e9f', '#087db3'], cyan: ['#077285', '#008197'], teal: ['#067470', '#07837e'], mint: ['#077659', '#068665'], green: ['#03791f', '#068824'], olive: ['#5d6f02', '#6a7e00'], amber: ['#886004', '#9a6d05'], orange: ['#a25201', '#b65d01'], red: ['#cd1819', '#de312a'], crimson: ['#cb1153', '#dc2c60'], pink: ['#c02475', '#d13783'], magenta: ['#b127ab', '#c13aba'], purple: ['#9638cc', '#a549dc'], graphite: ['#676767', '#757575'] };
const dark = matchMedia('(prefers-color-scheme: dark)');
let accent = store.get('accent') || 'violet';
function setAccent(name) {
  accent = accents[name] ? name : 'violet';
  document.documentElement.style.setProperty('--accent', accents[accent][dark.matches ? 1 : 0]);
}
dark.addEventListener('change', () => setAccent(accent));

function openTheme() {
  openSheet('Theme Colour', body => {
    const buttons = Object.entries(accents).map(([name, colours]) => el('button', { label: name[0].toUpperCase() + name.slice(1), style: { background: colours[dark.matches ? 1 : 0] }, onclick: () => { store.set('accent', name); setAccent(name); mark(); } }));
    const mark = () => buttons.forEach((b, i) => { const on = Object.keys(accents)[i] === accent; b.replaceChildren(...on ? [icon('check')] : []); b.setAttribute('aria-pressed', on); });
    mark();
    body.append(el('div.group', el('div.swatches', buttons)), el('p.note', 'Changes this page only.'));
  });
}

function openPeople() {
  openSheet(state.hostName ? `${state.hostName}’s Jam` : 'Jam', body => {
    const list = el('div.group');
    follow(body, ['guests', 'host', 'name'], () => {
      const mine = store.get('name') || 'Guest';
      let found = false;
      list.replaceChildren(el('div.cell', icon('smartphone'), state.hostName || 'Host', el('span.end.dim', state.online ? 'Playing the music' : 'Away')),
        ...state.guests.map(name => {
          const me = !found && name === mine;
          found ||= me;
          return el('div.cell', icon('users'), name, me && el('span.end.dim', 'You'));
        }));
    });
    body.append(list, el('div.group', el('button.cell.tint', { onclick: async () => {
      const name = await ask({ title: 'Your Name', value: store.get('name') || '', placeholder: 'Name', action: 'Save' });
      if (!name) return;
      store.set('name', name.slice(0, 24));
      tell('name');
      const old = socket;
      connect();
      old.close();
    } }, icon('pencil'), 'Change Your Name')));
  });
}

// ---------------------------------------------------------------- joining and leaving

function door(title, text, ...rest) {
  return el('div.door', el('div', el('div.mark', icon('audio-lines')), el('h1', title), el('p', text), rest));
}
function finish(title, text) {
  if (over) return;
  over = true;
  closeAll();
  socket?.close();
  app.append(door(title, text));
}
async function join() {
  state.joined = true;
  const gone = el('div.away-bar.glass', { role: 'status' }, icon('wifi-off'), el('span'));
  stack.append(miniPlayer(), gone);
  app.append(stack, note);
  let timer;
  follow(gone, 'host', () => {
    clearTimeout(timer);
    if (state.online) { gone.hidden = true; return; }
    // A blip isn't worth a message.
    timer = setTimeout(() => {
      gone.hidden = false;
      gone.querySelector('span').textContent = socket.readyState === 1 ? `${state.hostName || 'The host'} is away. Music controls are paused.` : 'Reconnecting…';
    }, 1500);
  });
  gone.hidden = true;
  push(homeScreen);
  connect();
  loadHome();
}
async function begin() {
  setAccent(accent);
  let name = '';
  try {
    const home = await api('home');
    name = home.name || '';
    if (!home.waiting) { state.home = home; state.hostName = name; if (!store.get('accent')) setAccent(home.accent); }
  } catch (error) {
    if (over) return;
    if (error.message === '403') return finish('You’ve left the Jam', 'The host removed you from this Jam.');
    app.replaceChildren(door('Can’t Reach the Jam', 'Check your connection and try again.', el('button.pill.solid', { onclick: () => location.reload() }, 'Try Again')));
    return;
  }
  if (store.get('name')) return join();
  const field = el('input', { placeholder: 'Your name', label: 'Your name', maxlength: 24, autocomplete: 'given-name', enterkeyhint: 'go' });
  const enter = () => {
    const mine = field.value.trim();
    if (!mine) { field.focus(); return; }
    store.set('name', mine);
    page.remove();
    join();
  };
  field.addEventListener('keydown', event => { if (event.key === 'Enter') enter(); });
  const page = door(name ? `Join ${name}’s Jam` : 'Join the Jam', 'Pick the music together. It plays from the host’s phone.', field, el('button.pill.solid', { onclick: enter }, 'Join'));
  app.append(page);
}
begin();
