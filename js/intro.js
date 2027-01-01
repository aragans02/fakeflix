// The opening: the F pulled in as a ribbon, held while the server answers, then pulled out through the bottom.
// The shapes, timing and sound are the iPhone app's (RibbonIntro.swift on the iPhone branch); change them together.
(() => {
  const F = window.FF, W = 1920, H = 1080, S = 340 / 620, RIGHT = 512 + W / 2 / S, BOTTOM = 511.5 + H / 2 / S;
  // Seconds: the two notes land on FIRST and SECOND, the ribbon goes at LEAVE, the app shows from REVEAL.
  const FIRST = 0.44, SECOND = 0.66, LEAVE = 2.65, REVEAL = 2.98, END = 3.3, SETTLED = 1.2;

  const smooth = v => { v = Math.min(Math.max(v, 0), 1); return v * v * (3 - 2 * v); };
  const arrival = (from, start, landing, t) => {
    if (t >= landing) return 22 * Math.exp(-(t - landing) * 15) * Math.sin((t - landing) * 24);
    return -from * Math.pow(1 - Math.max((t - start) / (landing - start), 0), 1.7);
  };
  // How far each strip is from its place, along its own length.
  const pull = t => {
    if (t > LEAVE) { const out = (BOTTOM + 180) * Math.pow(Math.min((t - LEAVE) / (END - 0.06 - LEAVE), 1), 2.6); return [out, out]; }
    return [arrival(RIGHT + 230, 0, FIRST, t), arrival(RIGHT - 290, 0.2, SECOND, t)];
  };
  // The part of a shape where side(x, y) is above zero.
  const cut = (shape, side) => {
    const kept = [];
    shape.forEach((p, i) => {
      const n = shape[(i + 1) % shape.length], a = side(p[0], p[1]), b = side(n[0], n[1]);
      if (a >= 0) kept.push(p);
      if (a < 0 !== b < 0) { const s = a / (a - b); kept.push([p[0] + (n[0] - p[0]) * s, p[1] + (n[1] - p[1]) * s]); }
    });
    return kept;
  };
  const line = (from, to, steps, at) => Array.from({ length: steps + 1 }, (_, i) => at(from + (to - from) * i / steps));

  // Every shape at a moment, back to front: [colour, outline], in the 1024-point drawing of the icon.
  const LIGHT = 'light', DARK = 'dark', BACK = '#73050c', DEEP = '#9e0a11', RED = '#e6191e', CREASE = '#d56c6e';
  const shapes = t => {
    const [main, mid] = pull(t), out = [];
    const ripple = p => { const tall = 30 * smooth(Math.abs(p) / 620); return d => tall * smooth(d / 420) * Math.sin(d / 105 + t * 17); };
    const wave = ripple(main), ends = f => f ? [f[0] + main, f[0] + 60 + main, f[1] + main, f[1] + 60 + main] : [-140 + main, -88 + main, 785 + main, 821 + main];
    const bar = f => { const e = ends(f), edge = (y, a, b) => line(a, b, 48, m => [603 - m, y + wave(202 - m)]); return cut([...edge(202, e[0], e[2]), ...edge(322, e[1], e[3]).reverse()], x => x - 281); };
    const stem = f => { const e = ends(f), edge = (x, a, b) => line(a, b, 48, m => [x + wave(m - 572), m]); return cut([...edge(401, e[0], e[2]), ...edge(281, e[1], e[3]).reverse()], (x, y) => x + y - 603); };
    const light = [120, 300], dark = [470, 640], whole = stem();

    const open = main < 0 ? smooth(1 + main / 240) : smooth(1 - main / 190);
    if (open > 0) out.push([BACK, [[400, 321], [401 + 46 * open, 321], [400, 322 + 46 * open]]]);
    out.push([DEEP, bar()], [LIGHT, bar(light)], [DARK, bar(dark)]);

    const flap = ripple(mid), edge = (y, a, b) => line(a - mid, b - mid, 20, x => [x, y + flap(x - 401)]);
    const second = cut([...edge(462, 341, 623), ...edge(572, 299, 581).reverse()], x => x - 396), front = cut(second, (x, y) => x + y - 973);
    out.push([RED, front], [BACK, cut(second, (x, y) => 973 - x - y)]);
    out.push([LIGHT, cut(cut(front, (x, y) => x + y - 1050 + mid), (x, y) => 1110 - mid - x - y)]);
    out.push([CREASE, cut(cut(second, (x, y) => x + y - 971), (x, y) => 975 - x - y)]);

    out.push([RED, whole], [LIGHT, stem(light)], [DARK, stem(dark)], [CREASE, cut(whole, (x, y) => 606 - x - y)]);
    return out.filter(s => s[1].length > 2);
  };
  // How strongly the folds catch the light: fully at speed, not at all at rest.
  const sheen = t => Math.min(Math.abs(pull(t + 1 / 240)[0] - pull(t - 1 / 240)[0]) * 120 / 2200, 1);

  const draw = (g, t) => {
    const shine = sheen(t);
    g.setTransform(1, 0, 0, 1, 0, 0); g.clearRect(0, 0, W, H);
    g.setTransform(S, 0, 0, S, W / 2 - 512 * S, H / 2 - 511.5 * S);
    for (const [colour, points] of shapes(t)) {
      g.fillStyle = colour === LIGHT ? `rgba(255,255,255,${0.13 * shine})` : colour === DARK ? `rgba(0,0,0,${0.22 * shine})` : colour;
      g.beginPath(); points.forEach((p, i) => i ? g.lineTo(p[0], p[1]) : g.moveTo(p[0], p[1])); g.closePath(); g.fill();
    }
  };

  // The notes are packed in the code, so they reach the TV with an update as well as with an install.
  const sound = async () => {
    const C = window.AudioContext || window.webkitAudioContext;
    if (!C || !F.INTRO_SOUND) return null;
    try {
      const raw = atob(F.INTRO_SOUND), bytes = new Uint8Array(raw.length);
      for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
      const ctx = new C(), buffer = await ctx.decodeAudioData(bytes.buffer);
      if (ctx.state === 'suspended') await Promise.race([ctx.resume(), F.sleep(100)]);
      if (ctx.state !== 'running') { ctx.close(); return null; }
      return { play() { const s = ctx.createBufferSource(); s.buffer = buffer; s.connect(ctx.destination); s.start(); s.onended = () => this.stop(); }, stop() { if (ctx.state !== 'closed') ctx.close(); } };
    } catch (e) { return null; }
  };

  const canvas = () => {
    const splash = F.$('#splash'), c = F.h('canvas', { width: W, height: H });
    splash.className = ''; splash.replaceChildren(c);
    return [splash, c.getContext('2d')];
  };

  const leave = splash => { const c = splash.firstChild; splash.classList.add('gone'); setTimeout(() => c.remove(), 500); };

  F.introOn = () => F.store.get('intro', true);

  // The F by itself, for a try-again or with the opening switched off. Returns what clears it.
  F.still = () => {
    const [splash, g] = canvas(); draw(g, LEAVE);
    return () => leave(splash);
  };

  // Plays it all. The F holds at least until LEAVE, and for as long as `ready` takes. Any button skips the rest.
  F.intro = async ready => {
    const [splash, g] = canvas();
    let isReady = false, skipped = false, skip;
    const pressed = new Promise(r => { skip = r; });
    const onkey = e => { e.preventDefault(); e.stopImmediatePropagation(); if (e.type === 'keydown' && !e.repeat) { skipped = true; skip(); } };
    ready.then(() => { isReady = true; }, () => { isReady = true; });
    addEventListener('keydown', onkey, true); addEventListener('keyup', onkey, true);

    const notes = await Promise.race([sound(), F.sleep(400).then(() => null)]);
    const played = new Promise(done => {
      let start = null, held = 0, last = 0, still = false;
      const frame = now => {
        if (skipped) return;
        if (start === null) { start = now; if (notes) notes.play(); }
        let t = (now - start) / 1000 - held;
        // Waiting for the server: the clock stops with the F in place.
        if (t > LEAVE && last <= LEAVE && !isReady) { held += t - LEAVE; t = LEAVE; }
        last = t;
        if (t >= END) return done();
        if (t >= REVEAL) splash.classList.add('clear');
        const rests = t > SETTLED && t <= LEAVE;
        if (!rests || !still) draw(g, rests ? LEAVE : t);
        still = rests;
        requestAnimationFrame(frame);
      };
      requestAnimationFrame(frame);
    });
    await Promise.race([played, pressed]);
    if (skipped && notes) notes.stop();
    await ready.catch(() => {});
    leave(splash);
    // The button that skipped it is let go before the app listens, so it doesn't also press something.
    if (skipped) await F.sleep(250);
    removeEventListener('keydown', onkey, true); removeEventListener('keyup', onkey, true);
  };

  if (typeof module !== 'undefined') module.exports = { shapes, sheen };
})();
