// The public build knows no server, so the TV asks for one and remembers it.
(() => {
  const F = window.FF, h = F.h;
  F.ownServer = !F.SERVERS.length;
  if (!F.ownServer) return;

  F.savedServer = () => F.store.get('server', null);
  const use = s => { F.base = s.url; F.SIGN_IN_ADDRESS = s.url.replace(/^https?:\/\//, ''); F.local = isHome(new URL(s.url).hostname); };

  // A home network's own names and addresses. Anywhere else, http is used only when it was typed.
  const isHome = n => /^(10\.|127\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.)[\d.]+$/.test(n) || !n.includes('.') || /\.(local|lan|home|internal|home\.arpa)$/.test(n);

  // What someone types ("192.168.1.20", "jellyfin.example.com/media") as the addresses to try, best first.
  F.addresses = typed => {
    const t = typed.trim().replace(/\/+$/, '').replace(/\/web(\/.*)?$/, '');
    if (/^https?:?$/i.test(t)) return [];
    let u;
    try { u = new URL(/^https?:\/\//i.test(t) ? t : 'http://' + t); } catch (e) { return []; }
    if (!u.hostname || u.username || /\s/.test(t)) return [];
    const path = u.pathname.replace(/\/+$/, '');
    if (/^https?:\/\//i.test(t)) return [u.origin + path];
    const typedPort = /^[^/]*:(\d+)/.exec(t), port = typedPort ? ':' + typedPort[1] : '';
    const safe = `https://${u.hostname}${port}${path}`;
    if (!isHome(u.hostname)) return [safe];
    return port ? [`http://${u.hostname}${port}${path}`, safe] : [`http://${u.hostname}:8096${path}`, safe, `http://${u.hostname}${path}`];
  };

  const ask = async url => {
    const r = await F.timed(url + '/System/Info/Public', {}, 6000), i = await r.json();
    if (!r.ok || !i.Id || !i.Version) throw new Error('not Jellyfin');
    return i;
  };

  // Sign-ins only ever go to the server they were made on, so its ID has to match each time.
  F.reconnect = async () => {
    const s = F.savedServer();
    for (let n = 0; s && n < 3; n++) {
      try { if ((await ask(s.url)).Id === s.id) { use(s); return true; } return false; } catch (e) { await F.sleep(1000); }
    }
    return false;
  };

  F.askServer = () => {
    const err = h('div.err'), was = F.savedServer();
    let busy = false;
    const field = h('input.field.f', { placeholder: 'Such as 192.168.1.20', autocomplete: 'off', autocapitalize: 'off', spellcheck: 'false', inputmode: 'url', value: was ? was.url : '', _ok: () => go() });
    const button = h('button.btn.f', { onclick: () => go() }, 'Connect');
    const go = async () => {
      if (busy) return;
      const list = F.addresses(field.value);
      if (!list.length) { err.textContent = 'Type your server’s address.'; return F.focus(field); }
      busy = true; err.textContent = ''; button.textContent = 'Connecting…';
      for (const url of list) {
        try {
          const i = await ask(url);
          if (!field.isConnected) return;
          if (was && was.id !== i.Id) F.forgetProfiles();
          const s = { url, id: i.Id }; F.store.set('server', s); use(s);
          F.closeAll(); return F.who();
        } catch (e) { /* try the next one */ }
      }
      if (!field.isConnected) return;
      busy = false; button.textContent = 'Connect';
      err.textContent = 'No Jellyfin server answered there. Check the address and try again.'; F.focus(field);
    };
    const el = h('div', null, h('div.join', null, h('div.how', { z: 'col' }, h('h1', null, 'Connect to your server'),
      h('p.hint', null, 'Type the address you use to open Jellyfin.'), field, err, button)));
    F.push(el, { onback: () => { if (F.layers.length > 1) return false; F.exit(); return true; } });
    F.focus(was ? button : field);
  };

  F.changeServer = profiles => {
    if (!profiles.length) return F.askServer();
    F.menu('Change server? Profiles on this TV are removed if it’s a different one.', [{ label: 'Change server', run: () => F.askServer() }, { label: 'Cancel', run: () => {} }]);
  };
})();
