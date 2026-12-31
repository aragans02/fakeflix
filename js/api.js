// Jellyfin 12 API, plus the plugin endpoints the app relies on.
(() => {
  const F = window.FF;
  F.base = null; F.me = null;
  const newId = () => 'fftv-' + Array.from(crypto.getRandomValues(new Uint8Array(12)), b => b.toString(16).padStart(2, '0')).join('');
  F.newDeviceId = newId;

  const auth = (token, dev) => `MediaBrowser Client="Fakeflix TV", Device="Samsung TV", DeviceId="${dev}", Version="${F.VERSION}"` + (token ? `, Token="${token}"` : '');

  const timed = (url, opt = {}, ms = 20000) => {
    const c = new AbortController(), t = setTimeout(() => c.abort(), ms);
    return fetch(url, { ...opt, signal: c.signal }).finally(() => clearTimeout(t));
  };
  F.timed = timed;

  // Pick the first address that answers as the right server.
  F.connect = async () => {
    if (F.ownServer) return F.reconnect();
    for (const s of [...F.SERVERS, ...F.SERVERS, ...F.SERVERS]) {
      try {
        const r = await timed(s + '/System/Info/Public', {}, 3500);
        const i = await r.json();
        if (i.Id === F.SERVER_ID) { F.base = s; F.local = s.startsWith('http://'); return true; }
      } catch (e) { await F.sleep(1000); /* then try again */ }
    }
    return false;
  };

  F.call = async (path, { method = 'GET', body, q, as, ms } = {}) => {
    const who = as || F.me || {};
    let url = F.base + path;
    if (q) { const p = new URLSearchParams(); for (const k in q) if (q[k] != null) p.append(k, q[k]); url += (path.includes('?') ? '&' : '?') + p; }
    const headers = { Authorization: auth(who.token, who.deviceId) };
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const r = await timed(url, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) }, ms);
    if (r.status === 401 && who.token && !as) { F.onExpired && F.onExpired(who); }
    if (!r.ok) { const e = new Error('HTTP ' + r.status); e.status = r.status; try { e.body = await r.json(); } catch (x) { /* no body */ } throw e; }
    const t = await r.text();
    return t ? JSON.parse(t) : null;
  };
  const call = F.call;
  const uid = () => F.me.id;

  // Only what a card shows, so list replies stay small.
  const CARD = { enableImageTypes: 'Primary,Thumb,Backdrop,Logo', imageTypeLimit: 1, enableTotalRecordCount: false, collapseBoxSetItems: false };
  const HERO = 'Overview,Genres,RemoteTrailers';
  const list = q => call('/Items', { q: { userId: uid(), recursive: true, ...CARD, ...q } }).then(r => r.Items);

  F.api = {
    list,
    async continueWatching() {
      const [a, b] = await Promise.all([
        call('/UserItems/Resume', { q: { userId: uid(), mediaTypes: 'Video', limit: 16, fields: 'Overview', ...CARD } }),
        call('/Shows/NextUp', { q: { userId: uid(), limit: 16, enableResumable: false, fields: 'Overview', ...CARD } })
      ]);
      const seen = new Set(), out = [];
      for (const i of [...a.Items, ...b.Items]) { const k = i.SeriesId || i.Id; if (!seen.has(k)) { seen.add(k); out.push(i); } }
      return out.slice(0, 20);
    },
    page: (q, start, limit) => call('/Items', { q: { userId: uid(), recursive: true, ...CARD, enableTotalRecordCount: true, startIndex: start, limit, ...q } }),
    async hero() {
      const c = await call('/MediaBarEnhanced/Config').catch(() => ({}));
      F.barCfg = c;
      if (c.IsEnabled === false) return [];
      const items = await list({
        includeItemTypes: 'Movie,Series', sortBy: c.SortBy && c.SortBy !== 'Original' && c.SortBy !== 'RecentlyAddedWeighted' ? c.SortBy : 'Random', sortOrder: c.SortOrder,
        hasOverview: true, imageTypes: 'Logo,Backdrop', isPlayed: c.IncludeWatchedContent ? null : false, limit: Math.min(c.MaxItems || 12, 20), fields: HERO
      });
      return items;
    },
    item: id => call('/Items/' + id, { q: { userId: uid() } }),
    seasons: id => call(`/Shows/${id}/Seasons`, { q: { userId: uid(), ...CARD } }).then(r => r.Items),
    episodes: (id, seasonId) => call(`/Shows/${id}/Episodes`, { q: { userId: uid(), seasonId, fields: 'Overview', ...CARD } }).then(r => r.Items),
    nextUp: id => call('/Shows/NextUp', { q: { userId: uid(), seriesId: id, limit: 1, ...CARD } }).then(r => r.Items[0]),
    similar: id => call(`/Items/${id}/Similar`, { q: { userId: uid(), limit: 14, ...CARD } }).then(r => r.Items),
    async following(ep) {
      const r = await call(`/Shows/${ep.SeriesId}/Episodes`, { q: { userId: uid(), startItemId: ep.Id, limit: 2, fields: 'Overview', ...CARD } });
      return r.Items.find((x, i) => i > 0 && x.Id !== ep.Id && x.LocationType !== 'Virtual') || null;
    },
    genres: type => call('/Genres', { q: { userId: uid(), includeItemTypes: type, recursive: true, enableImages: false } }).then(r => r.Items.map(g => g.Name)),
    fav: (id, on) => call('/UserFavoriteItems/' + id, { method: on ? 'POST' : 'DELETE', q: { userId: uid() } }),
    played: (id, on) => call('/UserPlayedItems/' + id, { method: on ? 'POST' : 'DELETE', q: { userId: uid() } }),
    segments: id => call('/MediaSegments/' + id).then(r => r.Items).catch(() => []),
    // Seerr, through Jellyfin Enhanced, so each request is made as the person watching.
    seerr: (path, opt) => call('/JellyfinEnhanced/jellyseerr' + path, opt)
  };

  // ---- pictures, always asked for at the size they are drawn ----
  const pic = (id, type, tag, w, hh, q = 82) => id && tag ? `${F.base}/Items/${id}/Images/${type}?fillWidth=${w}&fillHeight=${hh}&quality=${q}&format=Webp&tag=${tag}` : null;
  const T = (i, t) => (i.ImageTags || {})[t];
  F.pic = {
    poster: (i, w = 240, hh = 360) => i.Type === 'Episode' ? pic(i.SeriesId, 'Primary', i.SeriesPrimaryImageTag, w, hh) : pic(i.Id, 'Primary', T(i, 'Primary'), w, hh),
    wide: (i, w = 440, hh = 248) => pic(i.Id, 'Thumb', i.Type !== 'Episode' && T(i, 'Thumb'), w, hh) || pic(i.ParentThumbItemId, 'Thumb', i.ParentThumbImageTag, w, hh)
      || pic(i.Id, 'Backdrop/0', (i.BackdropImageTags || [])[0], w, hh) || pic(i.ParentBackdropItemId, 'Backdrop/0', (i.ParentBackdropImageTags || [])[0], w, hh) || pic(i.Id, 'Primary', T(i, 'Primary'), w, hh),
    still: (i, w = 440, hh = 248) => pic(i.Id, 'Primary', T(i, 'Primary'), w, hh) || F.pic.wide(i, w, hh),
    back: i => pic(i.Id, 'Backdrop/0', (i.BackdropImageTags || [])[0], 1920, 1080, 78) || pic(i.ParentBackdropItemId, 'Backdrop/0', (i.ParentBackdropImageTags || [])[0], 1920, 1080, 78),
    logo: i => { const id = T(i, 'Logo') ? i.Id : i.ParentLogoItemId, tag = T(i, 'Logo') || i.ParentLogoImageTag; return id && tag ? `${F.base}/Items/${id}/Images/Logo?maxWidth=640&maxHeight=190&quality=90&format=Webp&tag=${tag}` : null; },
    user: p => p.tag ? `${F.base}/UserImage?userId=${p.id}&tag=${p.tag}` : null,
    tmdb: (path, size = 'w342') => path ? `https://image.tmdb.org/t/p/${size}${path}` : null
  };

  // ---- 4K / HDR labels ----
  // Jellyfin Enhanced already works these out, but its list is over 3 MB. A worker
  // boils it down to the few titles that have a label, once a day.
  F.quality = F.store.get('quality', {}).map || {};
  F.loadQuality = () => {
    if (Date.now() - (F.store.get('quality', {}).at || 0) < 864e5) return;
    const src = `onmessage=async e=>{try{const r=await fetch(e.data.url,{headers:{Authorization:e.data.auth}});const d=await r.json();const out={};
      for(const id in d.items){const s=d.items[id].StreamData;if(!s)continue;const t=[];
        if((s.Streams||[]).some(x=>x.Type==='Video'&&x.Width>3000))t.push('4K');
        const l=(s.DistinctQualities||[]).filter(x=>x.Category==='dynamicRange').map(x=>x.Label);
        if(l.includes('Dolby Vision'))t.push('Dolby Vision');else if(l.some(x=>/HDR|HLG/.test(x)))t.push('HDR');
        if(t.length)out[id]=t}
      postMessage(out)}catch(x){postMessage(null)}}`;
    try {
      const w = new Worker(URL.createObjectURL(new Blob([src], { type: 'text/javascript' })));
      w.onmessage = e => { w.terminate(); if (e.data) { F.quality = e.data; F.store.set('quality', { at: Date.now(), map: e.data }); } };
      w.postMessage({ url: `${F.base}/JellyfinEnhanced/tag-cache/${uid()}`, auth: auth(F.me.token, F.me.deviceId) });
    } catch (e) { /* labels are optional */ }
  };

  // ---- per-person settings ----
  const DEF = { skipIntro: true, skipCredits: true, nextEp: true, trailers: true, subSize: 1 };
  F.set = new Proxy({}, {
    get: (_, k) => ({ ...DEF, ...F.store.get('set.' + (F.me ? F.me.id : ''), {}) })[k],
    set: (_, k, v) => { const key = 'set.' + F.me.id; F.store.set(key, { ...F.store.get(key, {}), [k]: v }); return true; }
  });
})();
