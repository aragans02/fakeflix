// Search the library and Seerr together, and request what's missing.
(() => {
  const F = window.FF, h = F.h;
  // Seerr's status numbers: 2 asked for, 3 on its way, 4 partly here, 5 here
  F.seerrState = r => ({ 2: 'Requested', 3: 'On its way', 4: 'Partly in library', 5: 'In library' })[(r.mediaInfo || {}).status] || null;

  F.missingSeasons = tv => {
    const have = {};
    ((tv.mediaInfo || {}).seasons || []).forEach(s => { if (s.status > 1 && s.status < 6) have[s.seasonNumber] = 1; });
    ((tv.mediaInfo || {}).requests || []).forEach(q => { if (q.status !== 3) (q.seasons || []).forEach(s => { have[s.seasonNumber] = 1; }); });
    return (tv.seasons || []).filter(s => s.seasonNumber > 0 && s.episodeCount !== 0 && !have[s.seasonNumber]);
  };

  F.request = async (r, card) => {
    const tv = r.mediaType === 'tv', state = F.seerrState(r), name = r.title || r.name, year = (r.releaseDate || r.firstAirDate || '').slice(0, 4);
    const right = h('div.r', null, h('h1', null, name), h('div.meta', null, year ? h('span', null, year) : null, h('span', null, tv ? 'Show' : 'Film'), r.voteAverage ? h('span.star', { html: F.icon.star }, r.voteAverage.toFixed(1)) : null, state ? h('span.box', null, state) : null), h('div.plot', null, r.overview || ''));
    const pic = F.art(F.pic.tmdb(r.posterPath), name); F.loadImg(pic.querySelector('img'));
    const el = h('div', { tabindex: '-1' }, h('div.panel.req', null, pic, right));
    let closed = false;
    F.push(el, { sheet: true, onclose: () => { closed = true; } }); el.classList.add('sheet'); el.focus();

    const btns = h('div.btns', { z: 'row' }), close = h('button.btn.f', { onclick: () => F.pop() }, 'Close');
    const send = async (body, b) => {
      b.disabled = true; F.focus(close);
      try {
        await F.api.seerr('/request', { method: 'POST', body });
        if (!closed) F.pop();
        F.toast(`${name} has been requested`);
        if (card) { r.mediaInfo = { ...(r.mediaInfo || {}), status: 2 }; const n = F.card.seerr(r); F.loadImg(n.querySelector('img')); const had = document.activeElement === card; card.replaceWith(n); if (had) F.focus(n); }
      } catch (e) {
        b.disabled = false; F.focus(b);
        const m = e.body && (e.body.message || e.body.error);
        F.toast(typeof m === 'string' ? `Not requested: ${m}` : 'The request didn’t go through. Try again.');
      }
    };
    if (tv) {
      let full; try { full = await F.api.seerr('/tv/' + r.id); } catch (e) { full = null; }
      if (closed) return;
      const miss = full ? F.missingSeasons(full) : [], pick = new Set(miss.map(s => s.seasonNumber));
      if (miss.length) {
        const go = h('button.btn.f', { onclick: () => send({ mediaType: 'tv', mediaId: r.id, seasons: [...pick] }, go) });
        const word = () => { go.textContent = pick.size === miss.length ? (miss.length === 1 ? 'Request season' : `Request all ${miss.length} seasons`) : `Request ${pick.size} season${pick.size === 1 ? '' : 's'}`; go.disabled = !pick.size; };
        word();
        const z = h('div.seasons', { z: 'wrap' }, miss.map(s => h('button.chip.f.on', { onclick: e => { const n = s.seasonNumber; if (pick.has(n)) pick.delete(n); else pick.add(n); e.currentTarget.classList.toggle('on', pick.has(n)); word(); } }, 'Season ' + s.seasonNumber)));
        z._focus = c => { z.scrollTop = Math.max(0, c.offsetTop - z.offsetTop - 70); };
        if (miss.length > 1) right.append(z);
        btns.append(go);
      } else if (!full) right.append(h('div.err', null, 'Seerr isn’t answering, so this can’t be requested right now.'));
    } else if (!state) { const go = h('button.btn.f', { onclick: () => send({ mediaType: 'movie', mediaId: r.id }, go) }, 'Request film'); btns.append(go); }
    btns.append(close); right.append(btns); F.focus(btns.firstChild);
  };

  const wanted = l => (l.results || []).filter(r => (r.mediaType === 'movie' || r.mediaType === 'tv') && (r.mediaInfo || {}).status !== 5);

  F.searchTab = () => {
    const input = h('input.f', { placeholder: 'Films and shows', _ok: () => { input.readOnly = false; input.blur(); input.focus(); } });
    const field = h('div.sfield', { z: 'row', html: F.icon.search }, input);
    const keys = h('div.keys', { z: 'row' });
    const mine = F.row({ title: 'In Your Library' }), ask = F.row({ title: 'Popular Right Now', kind: 'seerr' });
    mine.hidden = true; ask.hidden = true;
    const msg = h('div.empty', { hidden: true }), page = h('div.page', null, field, keys, msg, mine, ask);
    let turn = 0, timer, trending;

    input.readOnly = true;                             // typed with the keys below; OK opens the TV's own keyboard
    input.addEventListener('blur', () => { input.readOnly = true; });
    input.addEventListener('input', () => changed());
    F.imeDone = () => { input.readOnly = true; F.enterZone(keys); };
    const put = t => { input.value = t; changed(); };
    const changed = () => { clearTimeout(timer); timer = setTimeout(run, 380); };
    const run = async () => {
      const q = input.value.trim(), my = ++turn;
      if (q.length < 2) {
        mine.fill([]); msg.hidden = true; ask.setTitle('Popular Right Now');
        if (!trending) trending = await F.api.seerr('/discover/trending', { q: { page: 1 } }).then(wanted).catch(() => null);
        if (my === turn) ask.fill((trending || []).slice(0, 20));
        return;
      }
      const a = F.api.list({ searchTerm: q, includeItemTypes: 'Movie,Series,BoxSet', limit: 20 }).catch(() => []);
      const b = F.api.seerr(`/search?query=${encodeURIComponent(q)}&page=1`).then(wanted).catch(() => null);
      const found = await a; if (my !== turn) return;
      msg.hidden = true; mine.fill(found);
      const more = await b; if (my !== turn) return;
      ask.setTitle('Not in Your Library'); ask.fill((more || []).slice(0, 20));
      msg.hidden = found.length + (more || []).length > 0;
      msg.textContent = more ? `Nothing found for “${q}”. Check the spelling or try fewer words.` : `Nothing in your library for “${q}”, and Seerr isn’t answering right now.`;
    };

    const sets = ['abcdefghijklmnopqrstuvwxyz', '1234567890&:\'-!'];
    const draw = n => {
      const k = (label, fn, cls = '', html) => h('button.key.f' + cls, { onclick: fn, html, 'aria-label': html ? 'Delete' : null }, label);
      keys.replaceChildren(k('space', () => put(input.value + ' '), '.word'), ...[...sets[n]].map(c => k(c, () => put(input.value + c))), k(n ? 'abc' : '123', () => { draw(1 - n); F.focus(keys.children[keys.children.length - 2]); }, '.word'), k(null, () => put(input.value.slice(0, -1)), '', F.icon.back));
      keys._last = null;
      keys.children[keys.children.length - 1]._hold = () => put('');
    };
    draw(0);
    keys._edge = dir => F.focus(dir === 'left' ? keys.lastChild : keys.firstChild);
    keys._enter = dir => F.focus(keys._last && keys._last.isConnected ? keys._last : keys.children[1]);
    F.follow(page, { headroom: 150 });
    page.addEventListener('ff:row', e => F.navAway(!!e.detail));
    const el = h('div', null, page);
    // one press up from the top bar lands on the letters, not the text field
    field._enter = dir => dir === 'down' ? F.enterZone(keys, dir) : F.focus(input);
    el._show = () => { F.navAway(false); page.style.transform = ''; };
    el._top = () => { page.style.transform = ''; };
    run();
    return el;
  };
})();
