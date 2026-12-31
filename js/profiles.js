// "Who's watching?" and adding a person to this TV.
(() => {
  const F = window.FF, h = F.h;
  const COLOURS = ['#c4402f', '#2f6fc4', '#2f9464', '#8a4fc4', '#c48a2f', '#2f9aa8', '#c43f7f', '#5b6472'];
  const all = () => F.store.get('profiles', []);
  const save = l => F.store.set('profiles', l);
  const colour = id => COLOURS[parseInt(id.slice(0, 6), 16) % COLOURS.length];

  F.avatar = p => {
    const el = h('div.avatar', { style: `background:${colour(p.id)}` }, p.name[0].toUpperCase()), src = F.pic.user(p);
    if (src) { const im = h('img', { alt: '' }); im.onload = () => el.replaceChildren(im); im.src = src; }
    return el;
  };

  F.who = () => {
    F.me = null;
    F.closeAll();
    let managing = false;
    const people = h('div.people', { z: 'wrap' }), title = h('h1'), foot = h('div.btns', { z: 'row' });
    const el = h('div.who', null, h('img.mark', { src: 'img/logo.png', alt: 'Fakeflix' }), title, people, foot);
    const draw = () => {
      const l = all(), small = l.length > 6 ? '.small' : '';
      title.textContent = managing ? 'Choose a profile to remove from this TV' : l.length ? 'Who’s watching?' : 'Add yourself to get started';
      people.replaceChildren(...l.map(p => h('button.pf.f' + small + (managing ? '.gone-soon' : ''), { onclick: () => managing ? remove(p) : choose(p) }, F.avatar(p), h('span', null, p.name))),
        ...(managing ? [] : [h('button.pf.f' + small, { onclick: () => F.join() }, h('div.avatar.plus', { html: F.icon.plus }), h('span', null, 'Add profile'))]));
      foot.replaceChildren(...(l.length ? [h('button.btn.f', { onclick: () => { managing = !managing; draw(); F.focusFirst(people); } }, managing ? 'Done' : 'Manage profiles')] : []), ...(F.ownServer && !managing ? [h('button.btn.f', { onclick: () => F.changeServer(all()) }, 'Change server')] : []));
      const last = l.findIndex(p => p.id === F.store.get('last'));
      F.focus(people.children[Math.max(0, last)]);
    };
    const remove = p => F.menu(`Remove ${p.name} from this TV?`, [
      { label: 'Remove', run: () => {
        F.call('/Sessions/Logout', { method: 'POST', as: p }).catch(() => {});
        save(all().filter(x => x.id !== p.id)); F.store.del('set.' + p.id); managing = all().length > 0; draw();
      } },
      { label: 'Keep', run: () => {} }]);
    el._redraw = draw;
    F.push(el, { who: true, onback: () => { if (managing) { managing = false; draw(); } else F.exit(); return true; } });
    draw();
  };

  F.forgetProfiles = () => { all().forEach(p => F.store.del('set.' + p.id)); save([]); F.store.del('last'); F.store.del('quality'); F.quality = {}; };

  const choose = async p => {
    if (F.me) return;
    F.me = p; F.store.set('last', p.id);
    try {
      const u = await F.call('/Users/Me', { ms: 8000 });
      p.name = u.Name; p.tag = u.PrimaryImageTag || null;
      save(all().map(x => x.id === p.id ? p : x));
    } catch (e) {
      if (F.me !== p) return;                       // expired: already sent to sign in again
      F.me = null;
      if (e.status !== 401) F.toast('The server isn’t answering. Check that it’s on, then try again.');
      return;
    }
    F.pop();
    F.startHome();
  };

  F.onExpired = p => {
    save(all().filter(x => x.id !== p.id));
    F.who();
    F.toast(`${p.name} has been signed out. Add the profile again to carry on.`);
  };

  const joined = async (r, deviceId) => {
    const p = { id: r.User.Id, name: r.User.Name, tag: r.User.PrimaryImageTag || null, token: r.AccessToken, deviceId };
    save([...all().filter(x => x.id !== p.id), p]);
    F.store.set('last', p.id);
    F.pop();
    const who = F.layers.find(l => l.who); if (who) who.el._redraw();
    F.toast(`${p.name} can now watch on this TV`);
  };

  // Quick Connect: a code on the TV, approved from a phone or computer. No typing with the remote.
  F.join = async () => {
    const deviceId = F.newDeviceId(), as = { deviceId };
    let live = true, timer;
    const code = h('div.code', null, '······');
    const el = h('div', null, h('div.join', null,
      h('div.how', null, h('h1', null, 'Add your profile'),
        h('ol', null,
          h('li', null, 'On your phone or computer, open ', h('b', null, F.SIGN_IN_ADDRESS), ' and sign in as yourself.'),
          h('li', null, 'Open your user menu and choose ', h('b', null, 'Quick Connect'), '.'),
          h('li', null, 'Type in the code shown here.')),
        h('div.btns', { z: 'row' }, h('button.btn.f', { onclick: () => byPassword() }, 'Use a password instead'), h('button.btn.f', { onclick: () => F.pop() }, 'Cancel'))),
      code));
    F.push(el, { onclose: () => { live = false; clearTimeout(timer); } });
    F.focusFirst(el);
    const start = async () => {
      let q;
      try { q = await F.call('/QuickConnect/Initiate', { method: 'POST', as }); }
      catch (e) { if (live) { code.textContent = 'No code'; F.toast('Quick Connect isn’t available. Use a password instead.'); } return; }
      if (!live) return;
      code.textContent = q.Code;
      const began = Date.now();
      const poll = async () => {
        if (!live) return;
        if (Date.now() - began > 9 * 60000) return start();
        try {
          const s = await F.call('/QuickConnect/Connect', { q: { secret: q.Secret }, as });
          if (!live) return;
          if (s.Authenticated) return joined(await F.call('/Users/AuthenticateWithQuickConnect', { method: 'POST', body: { Secret: q.Secret }, as }), deviceId);
        } catch (e) { if (e.status === 404 || e.status === 401) return start(); }
        timer = setTimeout(poll, 2500);
      };
      poll();
    };
    start();
  };

  const byPassword = () => {
    F.pop();
    const deviceId = F.newDeviceId(), err = h('div.err');
    const name = h('input.field.f', { placeholder: 'Username', autocomplete: 'off', _ok: () => F.focus(pw) });
    const pw = h('input.field.f', { type: 'password', placeholder: 'Password', _ok: () => go() });
    const go = async () => {
      if (!name.value) return F.focus(name);
      err.textContent = '';
      try { await joined(await F.call('/Users/AuthenticateByName', { method: 'POST', body: { Username: name.value, Pw: pw.value }, as: { deviceId } }), deviceId); }
      catch (e) { err.textContent = e.status === 401 ? 'That username and password don’t match.' : 'The server isn’t answering. Try again.'; F.focus(name); }
    };
    const el = h('div', null, h('div.join', null, h('div.how', { z: 'col' }, h('h1', null, 'Sign in'), name, pw, err, h('button.btn.f', { onclick: go }, 'Sign in'))));
    F.push(el); F.focus(name);
  };
})();
