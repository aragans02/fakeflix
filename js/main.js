// Start-up, and what happens when the TV puts the app away and brings it back.
(() => {
  const F = window.FF, h = F.h;
  F.exit = () => { try { tizen.application.getCurrentApplication().exit(); } catch (e) { F.toast('Press the TV’s Home button to leave.'); } };

  const offline = () => {
    const el = h('div.who', null, h('img.mark', { src: 'img/logo.png', alt: 'Fakeflix' }), h('h1', { style: 'margin-bottom:24px' }, 'Can’t reach the server'),
      h('p', { style: 'color:var(--soft);font-size:30px;margin-bottom:54px' }, 'Check that the server and the TV’s network are on, then try again.'),
      h('div.btns', { z: 'row' }, h('button.btn.f', { onclick: () => { F.pop(); boot(); } }, 'Try again'), F.ownServer ? h('button.btn.f', { onclick: () => F.askServer() }, 'Change server') : null, h('button.btn.f', { onclick: F.exit }, 'Close app')));
    F.push(el, { onback: () => { F.exit(); return true; } }); F.focusFirst(el);
  };
  const first = async () => {
    if (F.ownServer && !F.savedServer()) F.askServer();
    else if (await F.connect()) F.who(); else offline();
    if (window.ffReady) window.ffReady();
  };
  let opened = false;
  const boot = async () => {
    const plays = !opened && F.introOn(); opened = true;
    if (plays && F.ownServer && !F.savedServer()) { await F.intro(Promise.resolve()); return first(); }   // the address box brings up the TV's keyboard, so it comes after
    if (plays) return F.intro(first());
    const clear = F.still();
    await first();
    clear();
  };

  F.boot = boot;

  let away = 0;
  document.addEventListener('visibilitychange', () => {
    if (document.hidden) { away = Date.now(); return; }
    if (away && Date.now() - away > F.REASK_AFTER_MS && !F.playing() && F.me) location.reload();   // also picks up a newly published version
    away = 0;
  });

  F.registerKeys();
  boot();
})();
