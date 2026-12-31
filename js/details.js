// A film or show's own page.
(() => {
  const F = window.FF, h = F.h;

  F.trailerId = i => { for (const t of i.RemoteTrailers || []) { const m = /(?:v=|youtu\.be\/|embed\/)([\w-]{11})/.exec(t.Url || ''); if (m) return m[1]; } return null; };

  F.trailer = async i => {
    if (i.LocalTrailerCount) { try { const l = await F.call(`/Items/${i.Id}/LocalTrailers`, { q: { userId: F.me.id } }); if (l[0]) return F.play(l[0], { extra: true }); } catch (e) { /* fall back to YouTube */ } }
    const id = F.trailerId(i); if (!id) return;
    if (F.trailerPage) {
      const f = h('iframe', { src: `${F.TRAILER_PAGE}?v=${id}`, allow: 'autoplay; encrypted-media', tabindex: '-1' });
      const el = h('div.trailer', { tabindex: '-1' }, f);
      const heard = e => { if (e.source !== f.contentWindow) return; if (e.data === 'ended') F.pop(); if (e.data === 'error') { F.pop(); F.toast('YouTube won’t play this trailer here.'); } };
      window.addEventListener('message', heard);
      F.push(el, { onclose: () => window.removeEventListener('message', heard), onkey: k => k !== 'back' && (k === 'ok' || k === 'playpause' ? (f.contentWindow.postMessage('toggle', '*'), true) : true) });
      return el.focus();
    }
    // No trailer page: hand over to the TV's YouTube app.
    try { tizen.application.launchAppControl(new tizen.ApplicationControl('http://tizen.org/appcontrol/operation/view', null, null, null, [new tizen.ApplicationControlData('PAYLOAD', [`#play?v=${id}`])]), '111299001912', null, () => F.toast('The YouTube app didn’t open.')); }
    catch (e) { F.toast('Trailers aren’t available here.'); }
  };

  // Play from a card: a show plays its next episode.
  F.playItem = async i => {
    if (i.Type !== 'Series') return F.play(i);
    try {
      let ep = await F.api.nextUp(i.Id);
      if (!ep) ep = (await F.api.episodes(i.Id)).find(e => e.ParentIndexNumber > 0 && e.LocationType !== 'Virtual');
      if (ep) return F.play(ep);
    } catch (e) { return F.toast('The server isn’t answering. Try again.'); }
    F.toast('There are no episodes to play yet.');
  };

  const streams = i => {                      // sound and picture labels from the file itself
    const m = i.MediaStreams || [], v = m.find(s => s.Type === 'Video'), out = [];
    if (v) { if (v.Width > 3000) out.push('4K'); else if (v.Width > 1800) out.push('HD'); if (/DOVI/.test(v.VideoRangeType)) out.push('Dolby Vision'); else if (v.VideoRange === 'HDR') out.push('HDR'); }
    const a = m.filter(s => s.Type === 'Audio');
    if (a.some(s => /atmos/i.test((s.Profile || '') + (s.DisplayTitle || '') + s.AudioSpatialFormat))) out.push('Atmos'); else if (a.some(s => s.Channels >= 6)) out.push('5.1');
    if (m.some(s => s.Type === 'Subtitle')) out.push('CC');
    return out;
  };

  F.details = async id => {
    const page = h('div.page'), bg = h('img.bg', { alt: '' }), stage = h('div.stage', null, bg, h('div.shade'));
    const el = h('div', { tabindex: '-1' }, stage, page);
    let i, closed = false;
    F.push(el, { onclose: () => { closed = true; } }); el.focus();
    try { i = await F.api.item(id); } catch (e) { if (!closed) { F.pop(); F.toast('That title could not be opened. Try again.'); } return; }
    if (closed) return;
    const show = i.Type === 'Series', u = i.UserData = i.UserData || {};
    bg.onload = () => bg.classList.add('ok'); bg.src = F.pic.back(i) || '';

    const playBtn = h('button.btn.f', { html: F.icon.play, onclick: () => show ? F.playItem(i) : F.play(i) }, h('span', null, 'Play'));
    const again = h('button.btn.round.f', { html: F.icon.restart, 'aria-label': 'Play from the beginning', hidden: true, onclick: () => F.play(i, { from: 0 }) });
    const label = async () => {
      if (show) { const ep = await F.api.nextUp(i.Id).catch(() => null); if (ep) playBtn.lastChild.textContent = `${(ep.UserData || {}).PlaybackPositionTicks ? 'Resume' : 'Play'} ${F.epCode(ep)}`; }
      else { const p = u.PlaybackPositionTicks; playBtn.lastChild.textContent = p ? `Resume, ${F.mins(i.RunTimeTicks - p)} left` : 'Play'; again.hidden = !p; }
    };
    const toggle = (key, icons, fn, yes, no) => {
      const b = h('button.btn.f', { onclick: async () => { const on = !u[key]; try { await fn(i.Id, on); u[key] = on; if (key === 'Played') u.PlaybackPositionTicks = 0; draw(); label(); F.stale(); } catch (e) { F.toast('That could not be saved. Try again.'); } } });
      const draw = () => { b.innerHTML = u[key] ? F.icon.check : icons; b.append(u[key] ? yes : no); b.classList.toggle('on', !!u[key]); };
      draw(); return b;
    };
    const btns = h('div.btns', { z: 'row' }, playBtn, again,
      i.LocalTrailerCount || F.trailerId(i) ? h('button.btn.f', { html: F.icon.film, onclick: () => F.trailer(i) }, 'Trailer') : null,
      toggle('IsFavorite', F.icon.plus, F.api.fav, 'My List', 'My List'), toggle('Played', F.icon.check, F.api.played, 'Watched', 'Mark watched'));
    const facts = F.facts({ ...i, Id: null }, streams(i).map(t => h('span.box', null, t)));
    page.append(h('div.dtop', null, h('div.info', null, F.logo(i), facts, h('div.plot', null, i.Overview || ''), btns)));
    F.focus(playBtn); label();

    if (show) {
      const row = F.row({ title: 'Seasons', kind: 'season' });
      page.append(row);
      const draw = async () => {
        let seasons;
        try { seasons = await F.api.seasons(i.Id); } catch (e) { if (!closed) F.toast('The seasons could not be loaded. Press Back and try again.'); return; }
        // Jellyfin calls a season "Virtual" when it has no folder of its own, even if its episodes
        // are there, so a season is only left out when it really has nothing to play.
        if (seasons.some(s => s.LocationType === 'Virtual')) {
          const have = new Set((await F.api.episodes(i.Id).catch(() => [])).filter(e => e.LocationType !== 'Virtual').map(e => e.SeasonId));
          seasons = seasons.filter(s => s.LocationType !== 'Virtual' || have.has(s.Id));
        }
        if (closed) return;
        const tr = row.lastChild, at = [...tr.children].indexOf(tr._last), here = tr.contains(document.activeElement);
        row.fill(seasons.map(s => ({ ...s, _show: i })));
        tr._last = tr.children[at] || null;
        if (here) F.focus(tr._last || tr.firstChild) || F.focus(playBtn);
      };
      el._reload = () => { label(); draw(); };
      draw();
      const tmdb = (i.ProviderIds || {}).Tmdb;
      if (tmdb) F.api.seerr('/tv/' + tmdb).then(tv => {
        if (closed || !F.missingSeasons(tv).length) return;
        btns.append(h('button.btn.f', { html: F.icon.plus, onclick: () => F.request({ ...tv, mediaType: 'tv' }) }, 'Request seasons'));
      }).catch(() => {});
    } else el._reload = async () => { try { i.UserData = Object.assign(u, (await F.api.item(id)).UserData); label(); } catch (e) { /* keep what is shown */ } };

    const cast = (i.People || []).filter(p => p.Type === 'Actor').slice(0, 14);
    if (cast.length) { const r = F.row({ title: 'Cast', kind: 'person' }); r.fill(cast); page.append(r); }
    page.append(F.row({ title: 'More Like This', load: () => F.api.similar(i.Id) }));
    F.follow(page, { headroom: show ? 250 : 330 });
    page.addEventListener('ff:row', e => stage.classList.toggle('low', !!e.detail));
  };

  // One season: its poster on the left, its episodes listed on the right.
  F.season = async (s, show) => {
    const u = s.UserData || {}, list = h('div.eps', { z: 'col' }), scroll = h('div.epscroll'), count = h('span');
    const watched = h('button.btn.f', { onclick: async () => {
      const on = !u.Played;
      try { await F.api.played(s.Id, on); u.Played = on; word(); F.stale(); fill(); } catch (e) { F.toast('That could not be saved. Try again.'); }
    } });
    const word = () => { watched.innerHTML = F.icon.check; watched.append(u.Played ? 'Watched' : 'Mark watched'); watched.classList.toggle('on', !!u.Played); };
    word();
    let eps = [], closed = false;
    const best = () => eps.find(e => (e.UserData || {}).PlaybackPositionTicks) || eps.find(e => !(e.UserData || {}).Played) || eps[0];
    const play = h('button.btn.f', { html: F.icon.play, onclick: () => { const e = best(); if (e) F.play(e); } }, h('span', null, 'Play'));
    const pic = F.art(F.pic.poster(s, 360, 540) || F.pic.poster(show, 360, 540), s.Name); F.loadImg(pic.querySelector('img'));
    const side = h('div.sside', null, pic, h('div.sbtns', { z: 'col' }, play, watched)), btns = side.lastChild;
    const about = s.Overview || show.Overview || '';
    scroll.append(h('div.shead', null, h('div.tagline', null, show.Name), h('div.title', null, s.Name), h('div.meta', null, s.ProductionYear ? h('span', null, String(s.ProductionYear)) : null, count), about ? h('div.plot', null, about) : null), list);
    const el = h('div', { tabindex: '-1' }, side, scroll);
    F.push(el, { onclose: () => { closed = true; const l = F.layers[F.layers.length - 1]; if (l && l.el._reload) l.el._reload(); } });
    el.focus();
    btns._nav = dir => dir === 'right' ? (F.enterZone(list), true) : dir === 'left';
    list._nav = dir => dir === 'left' ? (F.enterZone(btns), true) : dir === 'right';
    const near = n => { for (let k = Math.max(0, n - 2); k < Math.min(list.children.length, n + 6); k++) F.loadImg(list.children[k].querySelector('img')); };
    list._focus = c => {
      near([...list.children].indexOf(c));
      const most = Math.max(0, scroll.offsetHeight + 112 - 1010), y = c === list.firstChild ? 0 : Math.min(most, list.offsetTop + c.offsetTop - 252);
      scroll.style.transform = `translate3d(0,${-y}px,0)`; scroll.firstChild.classList.toggle('off', y > 0);
    };
    const fill = async first => {
      let l; try { l = await F.api.episodes(show.Id, s.Id); } catch (e) { if (!closed) F.toast('The episodes could not be loaded. Press Back and try again.'); return; }
      if (closed) return;
      const at = [...list.children].indexOf(document.activeElement), last = [...list.children].indexOf(list._last);
      eps = l.filter(e => e.LocationType !== 'Virtual');
      count.textContent = `${eps.length} episode${eps.length === 1 ? '' : 's'}`;
      list.replaceChildren(...eps.map(F.card.listed)); near(Math.max(0, at));
      const b = best(); if (b) play.lastChild.textContent = `${(b.UserData || {}).PlaybackPositionTicks ? 'Resume' : 'Play'} ${F.epCode(b)}`;
      list._last = list.children[last] || null;
      if (first) { const n = Math.max(0, eps.indexOf(b)); if (F.top() === el) F.focus(list.children[n]) || F.focus(btns.firstChild); }
      else if (at >= 0) F.focus(list.children[Math.min(at, eps.length - 1)]);
    };
    el._reload = () => fill();
    fill(true);
  };
})();
