// The only code that is fixed in the installed app. It runs the newest published version:
// from the server if it answers, else the last one downloaded, else the copy inside the package.
(() => {
  // Empty in the public build, which only ever runs its own copy and sends no reports.
  const FROM = 'http://__JELLYFIN_HOST__:8099/app.json', SHELL = 1;
  const get = k => { try { return localStorage.getItem('ffl.' + k); } catch (e) { return null; } };
  const set = (k, v) => { try { v == null ? localStorage.removeItem('ffl.' + k) : localStorage.setItem('ffl.' + k, v); } catch (e) { /* storage full */ } };
  const newer = (a, b) => { const x = String(a).split('.').map(Number), y = String(b).split('.').map(Number); for (let i = 0; i < 3; i++) if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) > (y[i] || 0); return false; };
  const own = document.documentElement.dataset.version;

  // Short problem reports, so faults on the TV can be read on the server. Sign-in tokens are cut out.
  let sent = 0;
  window.ffReport = (kind, text) => {
    if (!FROM || sent++ > 20) return;
    const t = String(text).replace(/(ApiKey|Token|secret)(=|%3D|":?"?)[^&"\s]+/gi, '$1=x').slice(0, 600);
    fetch(FROM.replace('app.json', 'log') + '?v=' + (window.ffVersion || own) + '&k=' + encodeURIComponent(kind) + '&m=' + encodeURIComponent(t), { mode: 'no-cors' }).catch(() => {});
  };
  window.addEventListener('error', e => { if (e.message) window.ffReport('error', e.message + ' @' + e.lineno + ' ' + ((e.error && e.error.stack) || '')); });
  window.addEventListener('unhandledrejection', e => window.ffReport('promise', (e.reason && (e.reason.stack || e.reason.message)) || e.reason));

  document.addEventListener('securitypolicyviolation', e => { if (!/object-src/.test(e.effectiveDirective)) window.ffReport('blocked', e.effectiveDirective + ' ' + e.blockedURI); });

  const packaged = () => { window.ffVersion = own; set('trying', null); const s = document.createElement('script'); s.src = 'js/app.js'; document.body.append(s); };
  const run = b => {
    if (get('bad') === b.version) return packaged();
    // Marked twice in a row means that version never gets as far as its first screen.
    const n = get('trying') === b.version + ' 1' ? 2 : 1;
    if (get('trying') === b.version + ' 2') { set('bad', b.version); set('trying', null); window.ffReport('rollback', b.version); return packaged(); }
    set('trying', b.version + ' ' + n); window.ffVersion = b.version;
    const body = document.getElementById('root').innerHTML, css = document.createElement('style'), js = document.createElement('script');
    css.textContent = b.css; document.head.append(css); document.getElementById('css').disabled = true;
    document.getElementById('root').innerHTML = b.body;
    js.textContent = b.js; document.body.append(js);
    if (!window.ffStarted) {                       // it fell over straight away: undo and use the packaged copy now
      css.remove(); js.remove(); document.getElementById('css').disabled = false; document.getElementById('root').innerHTML = body; delete window.FF;
      set('bad', b.version); window.ffReport('rollback', b.version); packaged();
    }
  };
  window.ffReady = () => set('trying', null);      // called once the first screen is up

  (async () => {
    if (!FROM) return packaged();
    let b = null;
    const c = new AbortController(), t = setTimeout(() => c.abort(), 3000);
    try { const r = await fetch(FROM + '?t=' + Date.now(), { signal: c.signal }); if (r.ok) { b = JSON.parse(await r.text()); if (b.shell > SHELL) b = null; else set('app', JSON.stringify(b)); } } catch (e) { /* use a saved copy */ }
    clearTimeout(t);
    if (!b) try { b = JSON.parse(get('app')); } catch (e) { b = null; }
    if (b && b.js && !newer(own, b.version)) run(b); else packaged();
  })();
})();
