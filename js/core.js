// Helpers, icons, remote-control navigation and the layer stack.
(() => {
  const F = window.FF;

  F.h = (tag, props, ...kids) => {
    const [name, ...cls] = tag.split('.');
    const el = document.createElement(name || 'div');
    if (cls.length) el.className = cls.join(' ');
    for (const k in props || {}) {
      const v = props[k];
      if (v == null || v === false) continue;
      if (k === 'html') el.innerHTML = v;            // icons only, never server text
      else if (k === 'z') el.dataset.z = v;
      else if (k === 'style') el.style.cssText = v;
      else if (k.startsWith('on') || k.startsWith('_') || k === 'value') el[k] = v;
      else el.setAttribute(k, v === true ? '' : v);
    }
    for (const c of kids.flat()) if (c != null && c !== false) el.append(c);
    return el;
  };
  const h = F.h;
  F.$ = (s, r = document) => r.querySelector(s);
  F.sleep = ms => new Promise(r => setTimeout(r, ms));

  F.store = {
    get(k, d) { try { const v = localStorage.getItem('ff.' + k); return v == null ? d : JSON.parse(v); } catch (e) { return d; } },
    set(k, v) { try { localStorage.setItem('ff.' + k, JSON.stringify(v)); } catch (e) { /* storage full */ } },
    del(k) { try { localStorage.removeItem('ff.' + k); } catch (e) { /* ignore */ } }
  };

  const svg = (d, fill) => `<svg viewBox="0 0 24 24" ${fill ? 'fill="currentColor"' : 'fill="none" stroke="currentColor" stroke-width="2.2" stroke-linecap="round" stroke-linejoin="round"'}>${d}</svg>`;
  F.icon = {
    play: svg('<path d="M7 4.2v15.6c0 .8.9 1.3 1.6.8l12-7.8c.6-.4.6-1.3 0-1.7l-12-7.7C7.9 2.900 7 3.400 7 4.200z"/>', 1),
    plus: svg('<path d="M12 5v14M5 12h14"/>'), check: svg('<path d="M4.500 12.500l5 5 10-11"/>'),
    info: svg('<path d="M12 11v6M12 7.200v.1"/><circle cx="12" cy="12" r="9.500"/>'),
    search: svg('<circle cx="10.500" cy="10.500" r="6.500"/><path d="M15.500 15.500L21 21"/>'),
    star: svg('<path d="M12 2.500l2.900 6.100 6.600.9-4.800 4.600 1.200 6.600L12 17.500l-5.900 3.200 1.200-6.600L2.500 9.500l6.600-.9z"/>', 1),
    film: svg('<rect x="3" y="5" width="18" height="14" rx="2.500"/><path d="M10 9.200v5.600l4.800-2.800z"/>'),
    restart: svg('<path d="M4 12a8 8 0 1 0 2.600-5.900L4 8.500M4 3.500v5h5"/>'),
    subs: svg('<rect x="2.500" y="5" width="19" height="14" rx="3"/><path d="M6.500 12h4M13.500 12h4M6.500 15.300h7M16.500 15.300h1"/>'),
    audio: svg('<path d="M4 10v4M8 7v10M12 4v16M16 8v8M20 10.500v3"/>'),
    next: svg('<path d="M5 5v14l10-7zM18.500 5v14"/>'),
    back: svg('<path d="M9 5.500h11.500v13H9L2.500 12zM12 9.500l5 5M17 9.500l-5 5"/>'),
    list: svg('<path d="M4 6h16M4 12h16M4 18h10"/>')
  };

  // ---- toast ----
  let toastTimer;
  F.toast = msg => {
    const t = F.$('#toast'); t.textContent = msg; t.classList.add('show');
    clearTimeout(toastTimer); toastTimer = setTimeout(() => t.classList.remove('show'), 3200);
  };

  // ---- layers: anything on top of the tabs (details, sheets, player) ----
  const layers = [];
  F.layers = layers;
  F.top = () => layers.length ? layers[layers.length - 1].el : F.$('#app');
  F.push = (el, opts = {}) => {
    const from = document.activeElement;
    const under = layers.length ? layers[layers.length - 1].el : F.$('#app');
    el.classList.add('layer');
    layers.push({ el, from, under, ...opts });
    F.$('#layers').append(el);
    if (!opts.sheet) under.classList.add('covered');
    document.dispatchEvent(new CustomEvent('ff:layer'));
    return el;
  };
  F.pop = () => {
    const l = layers.pop(); if (!l) return;
    if (l.onclose) l.onclose();
    l.el.remove(); l.under.classList.remove('covered');
    if (l.from && l.from.isConnected) l.from.focus({ preventScroll: true }); else F.focusFirst(l.under);
    document.dispatchEvent(new CustomEvent('ff:layer'));
  };
  F.closeAll = () => { while (layers.length) F.pop(); };

  // ---- focus. Zones ([data-z] = row | col | grid) hold focusable .f items ----
  const vis = el => el.offsetParent !== null || el.getClientRects().length > 0;
  const items = z => [...z.querySelectorAll('.f')].filter(e => !e.disabled && vis(e));
  F.focus = el => { if (el) el.focus({ preventScroll: true }); return !!el; };
  F.focusFirst = root => F.focus([...root.querySelectorAll('.f')].find(e => !e.disabled && vis(e)));
  const enter = (z, dir) => {
    if (z._enter) return z._enter(dir);
    const list = items(z);
    if (!list.length) return false;
    return F.focus(z._last && z._last.isConnected && list.includes(z._last) ? z._last : list[0]);
  };
  F.enterZone = enter;

  F.move = dir => {
    const cur = document.activeElement, root = F.top();
    if (!cur || cur === document.body || !root.contains(cur)) return F.focusFirst(root);
    const z = cur.closest('[data-z]');
    if (cur._nav && cur._nav(dir)) return;
    if (!z) return F.focusFirst(root);
    if (z._nav && z._nav(dir, cur)) return;
    const kind = z.dataset.z, step = dir === 'left' || dir === 'up' ? -1 : 1, along = dir === 'left' || dir === 'right';
    const list = items(z), i = list.indexOf(cur);
    if (kind === 'wrap') {                         // wrapped chips: nearest item on the next line
      if (along) { if (list[i + step]) F.focus(list[i + step]); return; }
      const lines = list.filter(e => step > 0 ? e.offsetTop > cur.offsetTop : e.offsetTop < cur.offsetTop);
      if (lines.length) {
        const top = step > 0 ? Math.min(...lines.map(e => e.offsetTop)) : Math.max(...lines.map(e => e.offsetTop));
        return F.focus(lines.filter(e => e.offsetTop === top).sort((a, b) => Math.abs(a.offsetLeft - cur.offsetLeft) - Math.abs(b.offsetLeft - cur.offsetLeft))[0]);
      }
    } else if ((kind === 'row') === along) {
      const n = list[i + step];
      if (n) return F.focus(n);
      if (z._edge) z._edge(dir);
      return;
    }
    if (along) return;
    // leave the zone up or down
    const zones = [...root.querySelectorAll('[data-z]')].filter(vis);
    if (root._order) root._order(zones);
    for (let k = zones.indexOf(z) + step; k >= 0 && k < zones.length; k += step) if (enter(zones[k], dir)) return;
  };

  document.addEventListener('focusin', e => {
    const z = e.target.closest('[data-z]');
    if (z) { z._last = e.target; if (z._focus) z._focus(e.target); }
  });

  // ---- keys ----
  const KEY = { 37: 'left', 38: 'up', 39: 'right', 40: 'down', 13: 'ok', 10009: 'back', 27: 'back', 415: 'play', 19: 'pause', 10252: 'playpause', 413: 'stop', 417: 'ff', 412: 'rw', 10232: 'prev', 10233: 'next' };
  let held = null, holdTimer;
  const isInput = el => el && el.tagName === 'INPUT';

  document.addEventListener('keydown', e => {
    const k = KEY[e.keyCode] || (e.keyCode === 8 && !isInput(document.activeElement) ? 'back' : null);
    if (!k) {
      if (e.keyCode === 65376 || e.keyCode === 65385) document.activeElement.blur && F.imeDone && F.imeDone(); // TV keyboard Done / Cancel
      return;
    }
    const layer = layers[layers.length - 1];
    if (layer && layer.onkey && layer.onkey(k, e)) { e.preventDefault(); return; }
    if (isInput(document.activeElement) && (k === 'left' || k === 'right')) return;
    e.preventDefault();
    if (k === 'ok') {
      if (e.repeat || held) return;
      const el = document.activeElement;
      held = el;
      if (el && el._hold) holdTimer = setTimeout(() => { if (held === el) { held = null; el._hold(); } }, 600);
      return;
    }
    if (k === 'back') { if (!e.repeat) F.back(); return; }
    if (['left', 'right', 'up', 'down'].includes(k)) F.move(k);
  });
  document.addEventListener('keyup', e => {
    if (KEY[e.keyCode] !== 'ok') return;
    clearTimeout(holdTimer);
    const el = held; held = null;
    if (!el || el !== document.activeElement) return;
    if (isInput(el)) { if (el._ok) el._ok(); } else el.click();
  });
  F.back = () => { if (layers.length) { const l = layers[layers.length - 1]; if (!l.onback || !l.onback()) F.pop(); } else if (F.rootBack) F.rootBack(); };

  // an embedded trailer must never keep the remote
  window.addEventListener('blur', () => setTimeout(() => {
    if (document.activeElement && document.activeElement.tagName === 'IFRAME') { window.focus(); F.enterZone(F.top().querySelector('[data-z]')); }
  }, 0));

  F.registerKeys = () => {
    try {
      ['MediaPlay', 'MediaPause', 'MediaPlayPause', 'MediaStop', 'MediaFastForward', 'MediaRewind', 'MediaTrackPrevious', 'MediaTrackNext']
        .forEach(k => { try { tizen.tvinputdevice.registerKey(k); } catch (e) { /* not on this remote */ } });
    } catch (e) { /* not a TV */ }
  };

  // ---- small shared bits ----
  F.menu = (title, rows) => {
    const list = h('div.list', { z: 'col' }, rows.filter(Boolean).map(r => {
      const b = h('button.f', { onclick: () => { F.pop(); r.run(); } }, h('span', null, r.label), r.note ? h('span', null, r.note) : null);
      if (r.on) list0 = b;
      return b;
    }));
    F.push(h('div.sheet', null, h('div.panel', null, h('h1', null, title), list)), { sheet: true });
    F.focus(list0 && list.contains(list0) ? list0 : list.querySelector('.f')); list0 = null;
  };
  let list0 = null;
  F.clock = s => { s = Math.max(0, Math.floor(s)); const H = Math.floor(s / 3600), m = Math.floor(s / 60) % 60, x = String(s % 60).padStart(2, '0'); return H ? `${H}:${String(m).padStart(2, '0')}:${x}` : `${m}:${x}`; };
  F.mins = ticks => { const m = Math.max(1, Math.round(ticks / 6e8)); return m >= 60 ? `${Math.floor(m / 60)}h ${m % 60}m` : `${m}m`; };
})();
