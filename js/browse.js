// Film and show libraries, collections and "everything with this person".
(() => {
  const F = window.FF, h = F.h;
  const COLS = 7, W = 252, HGT = 424, PAGE = 70;

  // Only the rows near the screen exist in the page, however big the library is.
  F.grid = ({ fetch, y0, onrow, card = 'poster' }) => {
    const el = h('div.grid', { z: 'grid' }), cells = new Map();
    let total = 0, items = [], at = 0, loading = {}, gen = 0;
    const fill = async p => {
      if (loading[p]) return; loading[p] = true; const g = gen;
      try { const r = await fetch(p * PAGE, PAGE); if (g !== gen) return; total = r.TotalRecordCount; r.Items.forEach((x, n) => { items[p * PAGE + n] = x; }); el.style.height = Math.ceil(total / COLS) * HGT + 'px'; draw(); }
      catch (e) { loading[p] = false; }
    };
    const draw = () => {
      const row = Math.floor(at / COLS), a = Math.max(0, (row - 2) * COLS), b = Math.min(total, (row + 4) * COLS);
      for (const [n, c] of cells) if (n < a || n >= b) { cells.delete(n); c.remove(); }
      for (let n = a; n < b; n++) {
        if (!items[n]) { fill(Math.floor(n / PAGE)); continue; }
        if (cells.has(n)) continue;
        const c = F.card[card](items[n]);
        c.style.left = 90 + (n % COLS) * W + 'px'; c.style.top = Math.floor(n / COLS) * HGT + 'px'; c._n = n;
        F.loadImg(c.querySelector('img')); cells.set(n, c); el.append(c);
      }
    };
    const to = n => { at = n; draw(); const c = cells.get(n); if (c) F.focus(c); return !!c; };
    el._focus = c => { at = c._n; draw(); onrow && onrow(Math.floor(at / COLS) * HGT); };
    el._enter = () => total ? to(at) : false;
    el._nav = dir => {
      const c = at % COLS;
      if (dir === 'left') return c ? to(at - 1) : true;
      if (dir === 'right') return c < COLS - 1 && at + 1 < total ? to(at + 1) : true;
      if (dir === 'up') return at >= COLS ? to(at - COLS) : false;
      const last = Math.floor((total - 1) / COLS), r = Math.floor(at / COLS);
      if (r < last) return to(Math.min(total - 1, at + COLS));
      return true;
    };
    el.reset = async () => { gen++; loading = {}; items = []; total = 0; at = 0; cells.clear(); el.replaceChildren(); onrow && onrow(0); await fill(0); };
    el.count = () => total;
    return el;
  };

  const chips = (list, on, pick, live) => {          // live: moving onto a chip is enough, no OK needed
    const z = h('div.chips', { z: 'row' }); let soon;
    const choose = (b, k) => { clearTimeout(soon); if (b.classList.contains('on')) return; z.querySelectorAll('.on').forEach(x => x.classList.remove('on')); b.classList.add('on'); pick(k); };
    z.append(...list.map(([k, n]) => h('button.chip.f' + (k === on ? '.on' : ''), { _pick: b => choose(b, k), onclick: e => choose(e.currentTarget, k) }, n)));
    if (live) z._nav = (dir, c) => { if (dir === 'down') c._pick(c); return false; };
    z._focus = c => { if (live) { clearTimeout(soon); soon = setTimeout(() => c._pick(c), 220); } z.style.transform = `translate3d(${-Math.min(Math.max(0, z.scrollWidth - 1740), Math.max(0, c.offsetLeft - 700))}px,0,0)`; };
    return z;
  };
  F.chips = chips;

  const SORT = { added: ['DateCreated', 'Descending'], name: ['SortName', 'Ascending'], rating: ['CommunityRating', 'Descending'], year: ['ProductionYear,SortName', 'Descending'] };
  F.library = type => {
    let sort = 'added', genre = null;
    const page = h('div.page'), msg = h('div.empty', { hidden: true }, 'Nothing here matches that genre.');
    const grid = F.grid({
      fetch: (s, n) => F.api.page({ includeItemTypes: type, sortBy: type === 'Series' && sort === 'added' ? 'DateLastContentAdded' : SORT[sort][0], sortOrder: SORT[sort][1], genres: genre }, s, n),
      onrow: y => { page.style.transform = `translate3d(0,${y ? -(y + 230) : 0}px,0)`; F.navAway(y > 0); }
    });
    const again = () => grid.reset().then(() => { msg.hidden = grid.count() > 0; });
    const sorts = chips([['added', 'Recently added'], ['name', 'A to Z'], ['rating', 'Top rated'], ['year', 'Newest']], sort, k => { sort = k; again(); });
    const gbox = h('div', { style: 'margin-top:16px;height:58px' });
    const head = h('div', { style: 'padding:148px 90px 0;height:330px' }, sorts, gbox);
    page.append(head, msg, grid);
    head.addEventListener('focusin', () => { page.style.transform = ''; F.navAway(false); });
    F.api.genres(type).then(g => gbox.append(chips([[null, 'All genres'], ...g.map(x => [x, x])], null, k => { genre = k; again(); }))).catch(() => {});
    const el = h('div', null, page);
    el._show = () => F.navAway(!!page.style.transform && !/\(0(px)?, ?0px/.test(page.style.transform));
    el._top = () => { page.style.transform = ''; };
    again();
    return el;
  };

  const listing = (title, get) => {
    const page = h('div.page', { style: 'padding-top:90px' }), items = get();
    const grid = F.grid({ fetch: async () => { const l = await items; return { Items: l, TotalRecordCount: l.length }; }, onrow: y => { page.style.transform = `translate3d(0,${-y}px,0)`; } });
    page.append(h('div.title', { style: 'padding:0 90px 34px' }, title), grid);
    const el = F.push(h('div', null, page));
    grid.reset().then(() => { if (!F.enterZone(grid)) page.append(h('div.empty', null, 'Nothing in the library yet. Press Back to return.')); });
    return el;
  };
  F.collection = i => listing(i.Name, () => F.api.list({ parentId: i.Id, recursive: false, sortBy: 'PremiereDate,SortName', limit: 70 }));
  F.person = p => listing(p.Name, () => F.api.list({ personIds: p.Id, includeItemTypes: 'Movie,Series', sortBy: 'PremiereDate', sortOrder: 'Descending', limit: 70 }));
})();
