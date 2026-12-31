// Playback: Samsung AVPlay on the TV, a plain <video> in a desktop browser for testing.
(() => {
  const F = window.FF, h = F.h, TICK = 1e4;     // Jellyfin counts 10,000 ticks per millisecond
  const onTv = () => { try { return !!webapis.avplay; } catch (e) { return false; } };

  // What a 2023 Q60C plays without help. DTS, TrueHD and picture subtitles are left out on
  // purpose, so the server converts only those.
  const RANGES = 'SDR|HDR10|HDR10Plus|HLG|DOVIWithHDR10|DOVIWithHDR10Plus|DOVIWithHLG|DOVIWithSDR|DOVIWithEL|DOVIWithELHDR10Plus';
  const profile = () => ({
    MaxStreamingBitrate: F.local ? 120e6 : 20e6, MaxStaticBitrate: F.local ? 120e6 : 20e6, MusicStreamingTranscodingBitrate: 384000,
    DirectPlayProfiles: [
      { Container: 'mkv,mp4,m4v,mov,ts,m2ts,avi', Type: 'Video', VideoCodec: 'h264,hevc,mpeg2video,mpeg4,vc1,vp9,av1', AudioCodec: 'aac,mp3,ac3,eac3,opus,flac,vorbis,pcm_s16le' },
      { Container: 'webm', Type: 'Video', VideoCodec: 'vp8,vp9,av1', AudioCodec: 'opus,vorbis' }],
    TranscodingProfiles: [{ Container: 'ts', Type: 'Video', Protocol: 'hls', Context: 'Streaming', VideoCodec: 'h264,hevc', AudioCodec: 'aac,ac3,eac3', MaxAudioChannels: '6', MinSegments: 2, BreakOnNonKeyFrames: false }],
    ContainerProfiles: [],
    CodecProfiles: [
      { Type: 'Video', Codec: 'h264', Conditions: [{ Condition: 'LessThanEqual', Property: 'VideoLevel', Value: '51', IsRequired: false }, { Condition: 'LessThanEqual', Property: 'VideoBitDepth', Value: '8', IsRequired: false }] },
      { Type: 'Video', Codec: 'hevc', Conditions: [{ Condition: 'LessThanEqual', Property: 'VideoLevel', Value: '183', IsRequired: false }, { Condition: 'EqualsAny', Property: 'VideoRangeType', Value: RANGES, IsRequired: false }] },
      { Type: 'Video', Conditions: [{ Condition: 'LessThanEqual', Property: 'Width', Value: '3840', IsRequired: false }] }],
    SubtitleProfiles: [{ Format: 'vtt', Method: 'External' }]
  });

  // ---- the two engines share one small interface ----
  const avEngine = (box, on) => {
    const av = webapis.avplay; let pos = 0, seeking = false, queued = null, dead = false;
    box.append(h('object', { type: 'application/avplayer' }));
    const safe = fn => { try { return fn(); } catch (e) { return undefined; } };
    const state = () => safe(() => av.getState());
    const seek = ms => {
      if (seeking) { queued = ms; return; }
      seeking = true; pos = ms;
      const done = () => { seeking = false; if (queued != null) { const q = queued; queued = null; seek(q); } else on.time(pos); };
      try { av.seekTo(Math.max(0, Math.round(ms)), done, done); } catch (e) { done(); }
    };
    return {
      open(url, startMs, uhd) {
        return new Promise((ok, no) => {
          try {
            av.open(url);
            av.setListener({
              onbufferingstart: () => on.wait(true), onbufferingcomplete: () => on.wait(false),
              oncurrentplaytime: t => { if (!seeking && !dead) { pos = t; on.time(t); } },
              onstreamcompleted: () => { if (!dead) on.end(); },
              onerror: e => { if (!dead) on.error(e); }, onerrormsg: () => {}, onevent: () => {}, onsubtitlechange: () => {}, ondrmevent: () => {}
            });
            av.setDisplayRect(0, 0, 1920, 1080);
            safe(() => av.setDisplayMethod('PLAYER_DISPLAY_MODE_LETTER_BOX'));
            if (uhd) safe(() => av.setStreamingProperty('SET_MODE_4K', 'TRUE'));
            safe(() => av.setTimeoutForBuffering(20));
            av.prepareAsync(() => {
              if (dead) return;
              safe(() => av.setSilentSubtitle(true));
              const go = () => { try { av.play(); ok(); } catch (e) { no(e); } };
              if (startMs > 1000) { pos = startMs; try { av.seekTo(Math.round(startMs), go, go); } catch (e) { go(); } } else go();
            }, no);
          } catch (e) { no(e); }
        });
      },
      play: () => safe(() => av.play()), pause: () => safe(() => av.pause()), seek,
      time: () => pos, paused: () => state() === 'PAUSED',
      audio(n) {
        try { const t = av.getTotalTrackInfo().filter(x => x.type === 'AUDIO'); if (!t[n]) return false; av.setSelectTrack('AUDIO', t[n].index); return true; } catch (e) { return false; }
      },
      sleep: () => safe(() => av.suspend()), wake: () => safe(() => av.restore()),
      close() { dead = true; safe(() => av.stop()); safe(() => av.close()); }
    };
  };
  const webEngine = (box, on) => {
    const v = h('video', { playsinline: true }); box.append(v); let dead = false;
    v.ontimeupdate = () => on.time(v.currentTime * 1000); v.onwaiting = () => on.wait(true); v.onplaying = () => on.wait(false);
    v.onended = () => !dead && on.end(); v.onerror = () => !dead && on.error('media');
    return {
      open: (url, ms) => new Promise((ok, no) => { v.src = url; v.onloadedmetadata = () => { v.currentTime = ms / 1000; v.play().then(ok, no); }; setTimeout(() => no(new Error('timeout')), 15000); }),
      play: () => v.play(), pause: () => v.pause(), seek: ms => { v.currentTime = ms / 1000; }, time: () => v.currentTime * 1000, paused: () => v.paused,
      audio: () => true, sleep: () => v.pause(), wake: () => {}, close() { dead = true; v.pause(); v.removeAttribute('src'); v.load(); }
    };
  };

  let open = null;                                  // only one player at a time
  F.playing = () => !!open;

  F.play = async (item, opts = {}) => {
    if (open) return;
    const me = open = { closed: false };
    let info = item, src, sess, engine, segs = [], next = null, dur = (item.RunTimeTicks || 0) / TICK, now = 0;
    let audioIx = null, subIx = null, tried = false, cues = [], cueAt = 0, scrubTo = null, commit, hide, ready = false, card = null, ended = false, lastReport = 0, pauseTimer, usedSeg = {}, started = false;

    // ---- screen ----
    const stage = h('div'), wait = h('div.wait'), subs = h('div.subs.s' + F.set.subSize), skip = h('div.skip', { z: 'col' });
    const back = F.pic.back(item), cover = h('div.cover', null, back ? h('img', { src: back, alt: '' }) : null);
    const head = h('div.head'), fillBar = h('i'), knob = h('div.knob'), peek = h('div.peek', { hidden: true });
    const scrub = h('button.scrub.f', { 'aria-label': 'Position' }, h('div.rail', null, fillBar), knob);
    const t1 = h('span'), t2 = h('span');
    const tool = (ic, name, fn) => h('button.btn.round.f', { html: F.icon[ic], 'aria-label': name, onclick: fn });
    const bNext = tool('next', 'Next episode', () => goNext()), bSubs = tool('subs', 'Subtitles', () => subMenu()), bAudio = tool('audio', 'Audio', () => audioMenu());
    const tools = h('div.tools', { z: 'row' }, tool('restart', 'Start again', () => { seek(0); flash(); }), bAudio, bSubs, bNext);
    const osd = h('div.osd', null, head, tools, peek, h('div', { z: 'row' }, scrub), h('div.times', null, t1, t2));
    const veil = h('div.veil'), paused = h('div.paused');
    const el = h('div.player', { tabindex: '-1' }, stage, veil, paused, subs, osd, skip, cover, wait);
    bNext.hidden = true;

    const shown = () => osd.classList.contains('show');
    const setOsd = on => {
      osd.classList.toggle('show', on); subs.classList.toggle('up', on);
      clearTimeout(hide);
      if (on) { paint(); hide = setTimeout(() => { if (engine && !engine.paused() && scrubTo == null) setOsd(false); }, 4500); if (!osd.contains(document.activeElement) && !skip.contains(document.activeElement)) F.focus(scrub); }
      else { peek.hidden = true; const b = skip.querySelector('.f'); if (b) F.focus(b); else el.focus(); }
    };
    const flash = () => setOsd(true);

    const paint = () => {
      const at = scrubTo != null ? scrubTo : now, p = dur ? Math.min(1, at / dur) : 0;
      fillBar.style.transform = `scaleX(${p})`; knob.style.left = p * 1740 + 'px';
      t1.textContent = F.clock(at / 1000); t2.textContent = '-' + F.clock((dur - at) / 1000);
      if (scrubTo != null) preview(at, p);
    };
    // Trickplay sheets are already on the server for the whole library.
    const preview = (at, p) => {
      const t = src && ((info.Trickplay || {})[src.Id] || {}), w = t && Object.keys(t)[0]; if (!w) return;
      const s = t[w], n = Math.min(s.ThumbnailCount - 1, Math.floor(at / s.Interval)), per = s.TileWidth * s.TileHeight, k = n % per;
      const url = `${F.base}/Videos/${info.Id}/Trickplay/${w}/${Math.floor(n / per)}.jpg?ApiKey=${F.me.token}&mediaSourceId=${src.Id}`;
      peek.hidden = false; peek.style.width = s.Width + 'px'; peek.style.height = s.Height + 'px';
      peek.style.left = Math.max(90, Math.min(1830 - s.Width, 90 + p * 1740 - s.Width / 2)) + 'px';
      if (peek._u !== url) { peek._u = url; peek.style.backgroundImage = `url("${url}")`; }
      peek.style.backgroundPosition = `-${(k % s.TileWidth) * s.Width}px -${Math.floor(k / s.TileWidth) * s.Height}px`;
    };

    const seek = ms => { if (!engine || !ready) return; now = Math.max(0, Math.min(dur - 1500, ms)); cueAt = 0; subs.textContent = ''; engine.seek(now); paint(); report('Progress'); };
    let runs = 0, lastStep = 0;
    const step = dir => {
      if (!ready) return;
      const t = Date.now(); runs = t - lastStep < 350 ? runs + 1 : 0; lastStep = t;
      const jump = runs > 24 ? 120e3 : runs > 10 ? 60e3 : runs > 4 ? 30e3 : 10e3;      // speeds up while held
      scrubTo = Math.max(0, Math.min(dur - 3000, (scrubTo != null ? scrubTo : now) + dir * jump));
      setOsd(true); F.focus(scrub); clearTimeout(commit); commit = setTimeout(land, 700);
    };
    const land = () => { clearTimeout(commit); if (scrubTo == null) return; const t = scrubTo; scrubTo = null; peek.hidden = true; seek(t); setOsd(true); };
    const toggle = () => {
      if (!ready) return;
      if (engine.paused()) { engine.play(); quiet(); setOsd(false); } else {
        engine.pause(); setOsd(true);
        pauseTimer = setTimeout(() => {                                               // pause screen
          paused.replaceChildren(F.logo(info), info.Type === 'Episode' ? h('div.tagline', null, `${F.epCode(info)}, ${info.Name}`) : F.facts(info), h('div.plot', null, info.Overview || ''));
          paused.classList.add('show'); veil.classList.add('show');
        }, 5000);
      }
      report('Progress');
    };
    const quiet = () => { clearTimeout(pauseTimer); paused.classList.remove('show'); veil.classList.remove('show'); };

    // ---- telling Jellyfin where we are ----
    const report = kind => {
      if (!sess || opts.extra) return Promise.resolve();
      lastReport = Date.now();
      return F.call('/Sessions/Playing' + (kind ? '/' + kind : ''), { method: 'POST', as: who, body: {
        ItemId: info.Id, MediaSourceId: src.Id, PlaySessionId: sess, PositionTicks: Math.round(now) * TICK, IsPaused: !!(engine && engine.paused()), CanSeek: true,
        PlayMethod: src._method, AudioStreamIndex: audioIx, SubtitleStreamIndex: subIx == null ? -1 : subIx } }).catch(() => {});
    };
    const who = F.me;
    const endServer = () => { if (src && src._method === 'Transcode') F.call('/Videos/ActiveEncodings', { method: 'DELETE', as: who, q: { deviceId: who.deviceId, playSessionId: sess } }).catch(() => {}); };

    // ---- starting, and restarting when a track needs the server's help ----
    const start = async (from, forceServer) => {
      ready = false; wait.hidden = false; cues = []; subs.textContent = '';
      if (engine) { engine.close(); engine = null; endServer(); }
      stage.replaceChildren();
      const r = await F.call(`/Items/${info.Id}/PlaybackInfo`, { method: 'POST', ms: 40000, q: { userId: F.me.id }, body: {
        UserId: F.me.id, DeviceProfile: profile(), StartTimeTicks: Math.round(from) * TICK, AutoOpenLiveStream: true, MaxStreamingBitrate: profile().MaxStreamingBitrate,
        MediaSourceId: src ? src.Id : undefined, AudioStreamIndex: audioIx == null ? undefined : audioIx, SubtitleStreamIndex: subIx == null ? undefined : subIx,
        EnableDirectPlay: !forceServer, EnableDirectStream: !forceServer, AllowVideoStreamCopy: forceServer !== 'full', AllowAudioStreamCopy: forceServer !== 'full' } });
      if (me.closed) return;
      if (r.ErrorCode || !r.MediaSources || !r.MediaSources.length) throw new Error(r.ErrorCode || 'NoSource');
      src = r.MediaSources[0]; sess = r.PlaySessionId;
      if (audioIx == null) audioIx = src.DefaultAudioStreamIndex;
      if (subIx == null) subIx = src.DefaultSubtitleStreamIndex == null ? -1 : src.DefaultSubtitleStreamIndex;
      if (src.RunTimeTicks) dur = src.RunTimeTicks / TICK;
      let url;
      if (src.SupportsDirectPlay && !forceServer) { src._method = 'DirectPlay'; url = `${F.base}/Videos/${info.Id}/stream.${(src.Container || 'mkv').split(',')[0]}?static=true&mediaSourceId=${src.Id}&deviceId=${F.me.deviceId}&playSessionId=${sess}&ApiKey=${F.me.token}${src.ETag ? '&tag=' + src.ETag : ''}`; }
      else if (src.TranscodingUrl) { src._method = 'Transcode'; url = F.base + src.TranscodingUrl; }
      else throw new Error('NoCompatibleStream');
      const v = src.MediaStreams.find(s => s.Type === 'Video') || {};
      now = from;
      engine = (onTv() ? avEngine : webEngine)(stage, {
        time: t => { if (!ready) return; now = t; every(); }, wait: w => { wait.hidden = !w; },
        end: () => finish(), error: e => failed(e) });
      await engine.open(url, from, v.Width > 3000);
      if (me.closed) return engine && engine.close();
      if (src._method === 'DirectPlay') { const l = audios(), n = l.findIndex(s => s.Index === audioIx); if (n > 0) engine.audio(n); }
      ready = true; wait.hidden = true; cover.classList.add('off');
      loadSubs(); report(started ? 'Progress' : ''); started = true;
    };
    const failed = async e => {
      if (me.closed) return;
      const at = now;
      if (window.ffReport) window.ffReport('player', `${(e && (e.name || e.message)) || e} item ${info.Id} ${src ? src._method + ' ' + src.Container : ''} at ${Math.round(at / 1000)}s try ${tried}`);
      if (!tried) { tried = true; try { return await start(at, true); } catch (x) { if (me.closed) return; e = x; } }
      if (tried !== 'full' && !me.closed) { tried = 'full'; try { return await start(at, 'full'); } catch (x) { if (me.closed) return; e = x; } }
      close(); F.toast('This couldn’t be played. The file may be damaged, or the server may be busy.');
    };

    // ---- tracks ----
    const audios = () => src.MediaStreams.filter(s => s.Type === 'Audio' && !s.IsExternal);
    const canPlay = s => /^(aac|mp3|ac3|eac3|opus|flac|vorbis|pcm_s16le)$/.test(s.Codec);
    const LANG = { eng: 'English', tam: 'Tamil', jpn: 'Japanese', kor: 'Korean', und: 'Unknown language' };
    const lang = s => s.LocalizedLanguage || LANG[s.Language] || s.Language || 'Unknown language';
    const audioMenu = () => { F.menu('Audio', audios().map(s => ({ label: s.Title && s.Title.length < 34 ? s.Title : lang(s), note: `${s.Codec === 'eac3' ? 'Dolby Digital Plus' : s.Codec === 'ac3' ? 'Dolby Digital' : (s.Codec || '').toUpperCase()} ${s.Channels > 2 ? s.ChannelLayout || s.Channels + ' channels' : 'stereo'}`, on: s.Index === audioIx, run: () => {
      if (s.Index === audioIx) return;
      audioIx = s.Index;
      if (src._method === 'DirectPlay' && canPlay(s) && engine.audio(audios().indexOf(s))) return report('Progress');
      start(now, src._method === 'Transcode' && tried ? tried : false).catch(failed);
    } }))); };
    const subMenu = () => { const l = src.MediaStreams.filter(s => s.Type === 'Subtitle'); F.menu('Subtitles', [{ label: 'Off', on: subIx < 0, run: () => pickSub(-1) }, ...l.slice(0, 9).map(s => ({ label: lang(s) + (s.IsForced ? ', forced' : '') + (s.IsHearingImpaired ? ', described' : ''), note: s.IsTextSubtitleStream ? '' : 'picture', on: s.Index === subIx, run: () => pickSub(s.Index) }))]); };
    const stream = ix => src.MediaStreams.find(s => s.Index === ix);
    const pickSub = ix => {
      const wasBurnt = subIx >= 0 && stream(subIx) && !stream(subIx).IsTextSubtitleStream, burn = ix >= 0 && !stream(ix).IsTextSubtitleStream;
      subIx = ix;
      if (burn || wasBurnt) start(now, false).catch(failed); else { loadSubs(); report('Progress'); }   // picture subtitles are drawn in by the server
    };
    const loadSubs = async () => {
      cues = []; cueAt = 0; subs.textContent = '';
      const s = subIx >= 0 && stream(subIx); if (!s || !s.IsTextSubtitleStream) return;
      const my = subIx;
      try {
        const r = await F.call(`/Videos/${info.Id}/${src.Id}/Subtitles/${subIx}/0/Stream.js`, { ms: 90000 });
        if (me.closed || my !== subIx) return;
        cues = r.TrackEvents.map(c => [c.StartPositionTicks / TICK, c.EndPositionTicks / TICK, clean(c.Text)]).sort((a, b) => a[0] - b[0]);
      } catch (e) { if (!me.closed) F.toast('Those subtitles could not be loaded.'); }
    };
    const clean = t => { const d = new DOMParser().parseFromString(t.replace(/\{\\[^}]*\}/g, '').replace(/\\N/gi, '\n').replace(/<br\s*\/?>/gi, '\n'), 'text/html'); return d.body.textContent.trim(); };
    const drawSubs = () => {
      if (!cues.length) return;
      if (cueAt && cues[cueAt - 1] && cues[cueAt - 1][0] > now) cueAt = 0;
      while (cueAt < cues.length && cues[cueAt][0] <= now) cueAt++;
      let out = []; for (let k = Math.max(0, cueAt - 4); k < cueAt; k++) if (cues[k][1] > now) out.push(cues[k][2]);
      out = out.join('\n'); if (subs._t !== out) { subs._t = out; subs.textContent = out; }
    };

    // ---- intros, credits and the next episode ----
    const every = () => {
      drawSubs();
      if (shown() && scrubTo == null) paint();
      if (Date.now() - lastReport > 10000) report('Progress');
      const s = segs.find(x => now >= x.a - 200 && now < x.b - 1500);
      if (s && card !== s) return offer(s);
      if (!s && card && card !== 'next') clearCard();
      if (!card && next && !usedSeg.next && !segs.some(x => x.t === 'Outro') && dur - now < 25000) upNext();     // no credits marker
    };
    const clearCard = () => { card = null; const had = skip.contains(document.activeElement); skip.replaceChildren(); if (had) { if (shown()) F.focus(scrub); else el.focus(); } };
    const offer = s => {
      if (s.t === 'Outro') {
        if (next && dur - s.b < 20000) { if (!usedSeg.next) upNext(s); return; }
        if (usedSeg[s.a]) return;
        if (F.set.skipCredits && dur - s.b > 5000) { usedSeg[s.a] = 1; seek(s.b); return F.toast('Skipped the credits'); }
        if (dur - s.b <= 5000) return;
      } else {
        if (usedSeg[s.a] === 2) return;
        if (F.set.skipIntro && !usedSeg[s.a] && s.t !== 'Preview') { usedSeg[s.a] = 1; seek(s.b); return F.toast(s.t === 'Recap' ? 'Skipped the recap' : 'Skipped the intro'); }
      }
      card = s;
      const b = h('button.btn.f', { onclick: () => { usedSeg[s.a] = 2; clearCard(); seek(s.b); } }, { Intro: 'Skip intro', Recap: 'Skip recap', Outro: 'Skip credits', Preview: 'Skip preview', Commercial: 'Skip advert' }[s.t] || 'Skip');
      skip.replaceChildren(b); if (!shown()) F.focus(b);
    };
    const upNext = s => {
      usedSeg.next = 1; card = 'next';
      let left = 10; const auto = F.set.nextEp && (s ? F.set.skipCredits : true);
      const go = h('button.btn.f', { html: F.icon.play, onclick: () => goNext() }, h('span', null, 'Play now'));
      const stay = h('button.btn.f', { onclick: () => { clearInterval(me.count); clearCard(); } }, 'Keep watching');
      const pic = F.pic.still(next);
      skip.replaceChildren(h('div.next', null, pic ? h('img', { src: pic, alt: '' }) : null, h('b', null, next.Name), h('span', null, `Next episode, ${F.epCode(next)}`), h('div.btns', { z: 'row' }, go, stay)));
      if (!shown()) F.focus(go);
      if (auto) { const word = () => { go.lastChild.textContent = `Playing in ${left}`; }; word(); me.count = setInterval(() => { if (engine && engine.paused()) return; if (--left <= 0) goNext(); else word(); }, 1000); }
    };
    const goNext = () => { if (!next || me.closed) return; const n = next; now = Math.max(now, dur * .95); close(true).then(() => F.play(n, { from: 0 })); };
    const finish = () => { if (ended || me.closed) return; ended = true; now = dur; if (next && F.set.nextEp && !(usedSeg.next && !card)) return goNext(); close(); };

    // ---- leaving ----
    const close = silent => {
      if (me.closed) return Promise.resolve();
      me.closed = true;
      [commit, hide, pauseTimer].forEach(clearTimeout); clearInterval(me.count);
      document.removeEventListener('visibilitychange', sleeper);
      if (engine) engine.close();
      const told = report('Stopped'); endServer();
      while (F.layers.length && F.layers[F.layers.length - 1].el !== el) F.pop();      // an open track menu
      document.documentElement.classList.remove('playing'); F.pop(); open = null;
      try { webapis.appcommon.setScreenSaver(webapis.appcommon.AppCommonScreenSaverState.SCREEN_SAVER_ON); } catch (e) { /* not a TV */ }
      if (!silent) told.then(() => { F.stale(); const l = F.layers[F.layers.length - 1]; if (l && l.el._reload) l.el._reload(); });
      return Promise.resolve();
    };
    const sleeper = () => { if (!engine) return; if (document.hidden) { report('Progress'); engine.sleep(); } else { engine.wake(); setOsd(true); } };

    const onkey = (k, e) => {
      if (F.layers[F.layers.length - 1].el !== el) return false;
      if (k === 'back') { if (e.repeat) return true; if (scrubTo != null) { scrubTo = null; clearTimeout(commit); setOsd(true); } else if (shown() && ready && !engine.paused()) setOsd(false); else close(); return true; }
      if (k === 'stop') { close(); return true; }
      if (k === 'playpause' || (k === 'play' && engine && engine.paused()) || (k === 'pause' && engine && !engine.paused())) { if (!e.repeat) { land(); toggle(); } return true; }
      if (k === 'ff') { step(1); return true; } if (k === 'rw') { step(-1); return true; }
      if (k === 'next' && next) { goNext(); return true; }
      const a = document.activeElement, onSkip = skip.contains(a);
      quiet();
      if (k === 'left' || k === 'right') {
        if (a === scrub || (!shown() && !(onSkip && card === 'next'))) { step(k === 'right' ? 1 : -1); return true; }
        if (shown()) setOsd(true);
        return false;
      }
      if (k === 'ok') {
        if (e.repeat) return true;
        if (onSkip || (shown() && a !== scrub && osd.contains(a))) return false;
        if (scrubTo != null) land(); else toggle();
        return true;
      }
      if (k === 'up' || k === 'down') {
        if (!shown()) { setOsd(true); F.focus(scrub); return true; }
        setOsd(true);
        if (k === 'up') { if (a === scrub) F.enterZone(tools); else if (tools.contains(a) && card) F.focusFirst(skip); return true; }
        if (tools.contains(a)) F.focus(scrub); else if (onSkip) F.enterZone(tools); else setOsd(false);
        return true;
      }
      return false;
    };
    // the subtitles, audio and next buttons sit above the bar on screen
    tools._enter = () => F.focus(tools._last && !tools._last.hidden ? tools._last : [bSubs, bAudio].find(b => !b.hidden) || tools.firstChild);

    F.push(el, { onkey, player: true });
    document.documentElement.classList.add('playing'); el.focus();
    document.addEventListener('visibilitychange', sleeper);
    try { webapis.appcommon.setScreenSaver(webapis.appcommon.AppCommonScreenSaverState.SCREEN_SAVER_OFF); } catch (e) { /* not a TV */ }

    try {
      info = await F.api.item(item.Id); if (me.closed) return;
      head.replaceChildren(h('b', null, info.SeriesName || info.Name), h('span', null, info.Type === 'Episode' ? `${F.epCode(info)}, ${info.Name}` : info.ProductionYear || ''));
      const from = opts.from != null ? opts.from : ((info.UserData || {}).PlaybackPositionTicks || 0) / TICK;
      F.api.segments(info.Id).then(l => { segs = (l || []).filter(x => x.EndTicks - x.StartTicks > 3e7).map(x => ({ t: x.Type, a: x.StartTicks / TICK, b: x.EndTicks / TICK })); });
      if (info.Type === 'Episode') F.api.following(info).then(n => { next = n; bNext.hidden = !n; }).catch(() => {});
      await start(from, false).catch(failed);
      if (me.closed || !src) return;
      bAudio.hidden = audios().length < 2; bSubs.hidden = !src.MediaStreams.some(s => s.Type === 'Subtitle');
    } catch (e) { if (!me.closed) { close(); F.toast('The server isn’t answering. Try again.'); } }
  };
})();
