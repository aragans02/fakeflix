// Top bar, media bar and the home rows.
(() => {
  const F = window.FF, h = F.h;
  const TABS = [['search', null], ['home', 'Home'], ['movies', 'Films'], ['shows', 'Shows']];
  let tabs = {}, now = null, later;

  // ---- top bar ----
  const drawNav = () => {
    const bar = h('div.bar', null, TABS.map(([k, n]) => h('button.f', { _tab: k, 'aria-label': n || 'Search', onclick: () => { go(k); F.move('down'); }, html: n ? null : F.icon.search }, n)));
    const nav = F.$('#nav');
    nav.replaceChildren(h('button.me.f', { onclick: accountMenu }, F.avatar(F.me), h('span', null, F.me.name)), bar);
    nav.hidden = false; nav.classList.remove('away'); nav._last = null;
    nav._enter = () => F.focus([...nav.querySelectorAll('.f')].find(b => b._tab === now));
    nav._focus = el => { clearTimeout(later); if (el._tab && el._tab !== now) later = setTimeout(() => go(el._tab), 320); };
    nav._nav = dir => { if (dir === 'down') { const f = document.activeElement; clearTimeout(later); if (f._tab) go(f._tab); } return dir === 'up'; };
  };
  // The bar sits after the tabs in the page, but above them on screen.
  F.$('#app')._order = z => { const i = z.findIndex(x => x.id === 'nav'); if (i > 0) z.unshift(z.splice(i, 1)[0]); };
  F.navAway = away => F.$('#nav').classList.toggle('away', away);

  const go = k => {
    if (now === k) return;
    if (tabs[now]) { tabs[now].hidden = true; if (tabs[now]._hide) tabs[now]._hide(); }
    now = k;
    if (!tabs[k]) { tabs[k] = { home, movies: () => F.library('Movie'), shows: () => F.library('Series'), search: F.searchTab }[k](); tabs[k].classList.add('tab'); F.$('#tabs').append(tabs[k]); }
    tabs[k].hidden = false; if (tabs[k]._show) tabs[k]._show();
    F.$('#nav').querySelectorAll('.f').forEach(b => b.classList.toggle('sel', b._tab === k));
  };
  F.go = go;

  const accountMenu = () => F.menu(F.me.name, [
    { label: 'Switch profile', run: () => { stopHome(); F.who(); } },
    { label: 'Settings', run: settings }]);

  const settings = () => {
    const SIZES = ['Small', 'Medium', 'Large'], onoff = v => v ? 'On' : 'Off';
    const row = (label, k, show = onoff, step = v => !v) => {
      const val = h('span', null, show(F.set[k]));
      return h('button.f', { onclick: () => { F.set[k] = step(F.set[k]); val.textContent = show(F.set[k]); } }, h('span', null, label), val);
    };
    const opening = () => {
      const val = h('span', null, onoff(F.introOn()));
      return h('button.f', { onclick: () => { F.store.set('intro', !F.introOn()); val.textContent = onoff(F.introOn()); } }, h('span', null, 'Opening animation'), val);
    };
    const el = h('div.settings', null, h('div.title', null, 'Settings'), h('div.list', { z: 'col' },
      row('Skip intros automatically', 'skipIntro'), row('Skip credits automatically', 'skipCredits'), row('Play the next episode automatically', 'nextEp'),
      F.TRAILER_PAGE ? row('Trailers in the media bar', 'trailers') : null, row('Subtitle size', 'subSize', v => SIZES[v], v => (v + 1) % 3), opening()),
    h('p', null, `The opening animation is for everyone on this TV. The other settings are for ${F.me.name} on this TV. Connected to ${F.base.replace(/^https?:\/\//, '')}. Version ${F.VERSION}.`));
    F.push(el, { onclose: () => { if (tabs.home) tabs.home._bar.restart(); } }); F.focusFirst(el);
  };

  // ---- shared: logo, facts line ----
  F.logo = i => { const src = F.pic.logo(i), name = i.SeriesName || i.Name, box = h('div.logo'); if (src) { const im = h('img', { alt: name, src }); im.onerror = () => box.replaceChildren(h('b', null, name)); box.append(im); } else box.append(h('b', null, name)); return box; };
  F.facts = (i, extra) => h('div.meta', null,
    i.ProductionYear ? h('span', null, String(i.ProductionYear)) : null,
    i.RunTimeTicks && i.Type !== 'Series' ? h('span', null, F.mins(i.RunTimeTicks)) : null,
    i.Genres && i.Genres.length ? h('span', null, i.Genres.slice(0, 2).join(', ')) : null,
    i.CommunityRating ? h('span.star', { html: F.icon.star }, i.CommunityRating.toFixed(1)) : null,
    i.CriticRating ? h('span', null, `${Math.round(i.CriticRating)}% critics`) : null,
    i.OfficialRating ? h('span.box', null, i.OfficialRating.replace(/^GB-/, '')) : null,
    (F.quality[i.Id] || []).map(q => h('span.box', null, q)), extra);

  // ---- media bar ----
  const mediaBar = () => {
    const layers = [h('img.bg', { alt: '' }), h('img.bg', { alt: '' })], clip = h('div');
    const stage = h('div.stage', null, layers, clip, h('div.shade'));
    const info = h('div.info'), dots = h('div.dots');
    const btns = h('div.btns', { z: 'row' });
    const hero = h('div.hero', null, info, btns, dots);
    btns.classList.add('info'); btns.style.cssText = 'bottom:62px'; info.style.cssText = 'bottom:164px';
    let list = [], at = 0, side = 0, timer, clipTimer, live = false, playing = false;
    const every = () => Math.max(4000, (F.barCfg && F.barCfg.ShuffleInterval) || 7000);

    const stopClip = () => { clearTimeout(clipTimer); playing = false; clip.replaceChildren(); };
    const tick = () => {
      clearTimeout(timer);
      const d = dots.children[at]; if (!d) return;
      d.firstChild.style.animation = 'none';
      if (!live) return;
      void d.offsetWidth; d.firstChild.style.animation = `fill ${every()}ms linear forwards`;
      timer = setTimeout(() => { if (playing) return; show(at + 1); }, every());
    };
    const startClip = i => {
      const id = F.trailerId(i);
      if (!live || !id || !F.set.trailers || !F.trailerPage || (F.barCfg && F.barCfg.EnableVideoBackdrop === false)) return;
      clipTimer = setTimeout(() => {
        const f = h('iframe', { src: `${F.TRAILER_PAGE}?v=${id}&mute=1`, allow: 'autoplay; encrypted-media', tabindex: '-1' });
        clip.replaceChildren(f);
        clipTimer = setTimeout(() => { if (!playing) stopClip(); }, 9000);   // never started: keep the still picture
      }, 2500);
    };
    window.addEventListener('message', e => {
      const f = clip.firstChild; if (!f || e.source !== f.contentWindow) return;
      if (e.data === 'playing') { playing = true; clearTimeout(clipTimer); clearTimeout(timer); f.classList.add('ok'); const d = dots.children[at]; if (d) { d.firstChild.style.animation = 'none'; d.firstChild.style.transform = 'scaleX(1)'; } }
      if (e.data === 'ended' || e.data === 'error') { const was = playing; stopClip(); if (was) show(at + 1); }
    });

    const show = n => {
      if (!list.length) return;
      at = (n + list.length) % list.length;
      const i = list[at]; stopClip();
      const src = F.pic.back(i), img = new Image(), my = i;
      const swap = () => { if (list[at] !== my) return; const a = layers[side], b = layers[side ^= 1]; b.src = src; b.classList.add('ok'); a.classList.remove('ok'); };
      img.onload = () => (img.decode ? img.decode().then(swap, swap) : swap()); img.src = src;
      info.replaceChildren(F.logo(i), F.facts(i), h('div.plot', null, i.Overview || ''));
      [...dots.children].forEach((d, k) => { d.className = k === at ? 'on' : ''; d.firstChild.style.cssText = ''; });
      const pre = list[(at + 1) % list.length]; setTimeout(() => { if (live) new Image().src = F.pic.back(pre); }, 1500);
      favBtn.innerHTML = (i.UserData || {}).IsFavorite ? F.icon.check : F.icon.plus;
      favBtn.setAttribute('aria-label', (i.UserData || {}).IsFavorite ? 'Remove from My List' : 'Add to My List');
      tick(); startClip(i);
    };
    const favBtn = h('button.btn.round.f', { html: F.icon.plus, onclick: async () => {
      const i = list[at], on = !(i.UserData || {}).IsFavorite;
      try { await F.api.fav(i.Id, on); i.UserData = { ...i.UserData, IsFavorite: on }; favBtn.innerHTML = on ? F.icon.check : F.icon.plus; F.toast(on ? 'Added to My List' : 'Removed from My List'); F.stale(); } catch (e) { F.toast('My List could not be changed. Try again.'); }
    } });
    btns.append(
      h('button.btn.f', { html: F.icon.play, onclick: () => F.playItem(list[at]) }, 'Play'),
      h('button.btn.f', { html: F.icon.info, onclick: () => F.open(list[at]) }, 'Details'),
      favBtn);
    btns._edge = dir => { show(at + (dir === 'right' ? 1 : -1)); if (dir === 'left') btns._last = btns.firstChild; };
    return {
      stage, hero,
      async load() {
        list = await F.api.hero().catch(() => []);
        if (!list.length) { hero.style.height = '140px'; hero.replaceChildren(); return; }
        dots.replaceChildren(...list.map(() => h('i', null, h('b')))); live = true; show(0);
      },
      live(on) { if (live === on || !list.length) return; live = on; if (on) { tick(); startClip(list[at]); } else { clearTimeout(timer); stopClip(); } },
      restart() { if (live && list.length) { stopClip(); tick(); startClip(list[at]); } }
    };
  };

  // ---- home ----
  const home = () => {
    const bar = mediaBar(), page = h('div.page');
    const L = q => () => F.api.list({ limit: 20, ...q });
    const rows = [
      F.row({ title: 'Continue Watching', kind: 'resume', key: 'watch', load: F.api.continueWatching }),
      F.row({ title: 'New Films', load: L({ includeItemTypes: 'Movie', sortBy: 'DateCreated', sortOrder: 'Descending' }) }),
      F.row({ title: 'New Episodes', load: L({ includeItemTypes: 'Series', sortBy: 'DateLastContentAdded,SortName', sortOrder: 'Descending' }) }),
      F.row({ title: 'My List', key: 'watch', load: L({ includeItemTypes: 'Movie,Series', filters: 'IsFavorite', sortBy: 'SortName' }) }),
      F.row({ title: 'Top Rated', load: L({ includeItemTypes: 'Movie,Series', sortBy: 'CommunityRating', sortOrder: 'Descending' }) }),
      ...['Action', 'Comedy', 'Science Fiction', 'Animation', 'Drama', 'Thriller'].map(g => F.row({ title: g, load: L({ includeItemTypes: 'Movie,Series', genres: g, sortBy: 'Random', isPlayed: false }) })),
      F.row({ title: 'Collections', load: L({ includeItemTypes: 'BoxSet', sortBy: 'SortName' }) })
    ];
    page.append(bar.hero, ...rows);
    F.follow(page, { headroom: 70 });
    page.addEventListener('ff:row', e => { const low = !!e.detail; bar.stage.classList.toggle('low', low); F.navAway(low); bar.live(!low && !F.layers.length && !el.hidden); });
    const el = h('div', null, bar.stage, page);
    el._bar = bar;
    const top = () => !page.style.transform || /\(0(px)?, ?-?0px/.test(page.style.transform);
    el._show = () => { F.navAway(!top()); bar.live(top() && !F.layers.length); };
    el._hide = () => bar.live(false);
    el._layer = () => { if (!el.hidden) bar.live(top() && !F.layers.length); };
    el._stale = () => rows.filter(r => r._key === 'watch').forEach(r => r.reload());
    el._top = () => { page.style.transform = ''; page.dispatchEvent(new CustomEvent('ff:row', { detail: null })); };
    bar.load().then(() => { rows[0].need(); rows[1].need(); if (document.activeElement === document.body) F.focusFirst(F.top()); F.ready && F.ready(); setTimeout(F.loadQuality, 6000); });
    return el;
  };

  document.addEventListener('ff:layer', () => { if (tabs.home) tabs.home._layer(); });
  // Something was watched or saved: refresh the rows it affects next time they are on screen.
  F.stale = () => { if (tabs.home) tabs.home._stale(); };

  const stopHome = () => { if (tabs.home) tabs.home._bar.live(false); Object.values(tabs).forEach(t => t.remove()); tabs = {}; now = null; F.$('#nav').hidden = true; };
  F.stopHome = stopHome;
  F.startHome = async () => {
    stopHome(); drawNav();
    if (F.trailerPage === undefined) F.trailerPage = !!F.TRAILER_PAGE && await F.timed(F.TRAILER_PAGE, {}, 1500).then(r => r.ok, () => false);
    go('home');
    F.focus(F.$('#nav')._enter && [...document.querySelectorAll('#nav .f')].find(b => b._tab === 'home'));
    F.ready = () => { const b = tabs.home && tabs.home.querySelector('.hero .btn'); if (b && document.activeElement.closest('#nav')) F.focus(b); F.ready = null; };
  };

  F.rootBack = () => {
    const a = document.activeElement;
    if (a && a.closest('#nav')) { if (now !== 'home') { go('home'); F.enterZone(F.$('#nav')); } else { stopHome(); F.who(); } return; }
    if (tabs[now] && tabs[now]._top) tabs[now]._top();
    F.navAway(false); F.enterZone(F.$('#nav'));
  };
})();
