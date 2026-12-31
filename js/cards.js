// Cards and the horizontally scrolling rows they sit in.
(() => {
  const F = window.FF, h = F.h;

  const load = img => { if (img && img._src) { img.onload = () => img.classList.add('ok'); img.onerror = () => img.remove(); img.src = img._src; img._src = null; } };
  F.loadImg = load;
  const art = (src, name, extra) => h('div.art', null, h('div.noart', null, name), src ? h('img', { _src: src, alt: '', decoding: 'async' }) : null, extra);
  F.art = art;

  const label = i => i.Type === 'Episode' ? i.SeriesName : i.Name;
  const epCode = i => i.IndexNumber != null ? `S${i.ParentIndexNumber} E${i.IndexNumber}` : 'Special';
  F.epCode = epCode;

  const overlays = i => {
    const q = F.quality[i.Id], u = i.UserData || {}, out = [];
    if (q) out.push(h('div.tags', null, q.map(t => h('span.tag', null, t))));
    if (i.CommunityRating && i.Type !== 'Episode') out.push(h('div.score', { html: F.icon.star }, i.CommunityRating.toFixed(1)));
    if (u.Played && i.Type !== 'BoxSet') out.push(h('div.seen', { html: F.icon.check }));
    return out;
  };

  F.open = i => {
    if (i.Type === 'BoxSet') return F.collection(i);
    if (i.Type === 'Episode') return F.details(i.SeriesId);
    F.details(i.Id);
  };

  F.cardMenu = i => {
    const u = i.UserData || {};
    F.menu(i.Type === 'Episode' ? `${i.SeriesName}, ${epCode(i)}` : i.Name, [
      i.Type !== 'BoxSet' && i.Type !== 'Series' && { label: u.PlaybackPositionTicks ? 'Resume' : 'Play', run: () => F.play(i) },
      { label: i.Type === 'Episode' ? 'Go to show' : 'Go to details', run: () => F.open(i) },
      i.Type !== 'Episode' && { label: u.IsFavorite ? 'Remove from My List' : 'Add to My List', run: async () => { try { await F.api.fav(i.Id, !u.IsFavorite); u.IsFavorite = !u.IsFavorite; F.toast(u.IsFavorite ? 'Added to My List' : 'Removed from My List'); F.stale(); } catch (e) { F.toast('My List could not be changed. Try again.'); } } },
      { label: u.Played ? 'Mark as unwatched' : 'Mark as watched', run: async () => { try { await F.api.played(i.Id, !u.Played); u.Played = !u.Played; F.toast(u.Played ? 'Marked as watched' : 'Marked as unwatched'); F.stale(); } catch (e) { F.toast('That could not be saved. Try again.'); } } }
    ]);
  };

  F.card = {
    poster: i => h('button.card.poster.f', { onclick: () => F.open(i), _hold: () => F.cardMenu(i), _item: i, 'aria-label': label(i) }, art(F.pic.poster(i), label(i), overlays(i)), h('div.cap', null, label(i))),
    // Continue Watching: OK plays straight away, holding OK gives the other choices.
    resume: i => {
      const u = i.UserData || {}, left = i.RunTimeTicks - (u.PlaybackPositionTicks || 0);
      const time = u.PlaybackPositionTicks ? `${F.mins(left)} left` : i.RunTimeTicks ? F.mins(i.RunTimeTicks) : '';
      return h('button.card.wide.f', { onclick: () => F.play(i), _hold: () => F.cardMenu(i), _item: i, 'aria-label': label(i) },
        art(F.pic.wide(i), label(i), u.PlayedPercentage ? h('div.prog', null, h('i', { style: `width:${u.PlayedPercentage}%` })) : null),
        h('div.cap', null, label(i)), h('div.sub', null, i.Type === 'Episode' ? `${epCode(i)}, ${time}` : time));
    },
    episode: i => {
      const u = i.UserData || {};
      return h('button.card.wide.f', { onclick: () => F.play(i), _hold: () => F.cardMenu(i), _item: i, 'aria-label': i.Name },
        art(F.pic.still(i), i.Name, [u.Played ? h('div.seen', { html: F.icon.check }) : null, u.PlayedPercentage ? h('div.prog', null, h('i', { style: `width:${u.PlayedPercentage}%` })) : null]),
        h('div.cap', null, `${i.IndexNumber != null ? i.IndexNumber + '. ' : ''}${i.Name}`), h('div.plot2', null, i.Overview || ''));
    },
    season: s => {
      const u = s.UserData || {};
      return h('button.card.poster.season.f', { onclick: () => F.season(s, s._show), 'aria-label': s.Name },
        art(F.pic.poster(s) || F.pic.poster(s._show), s.Name, u.Played ? h('div.seen', { html: F.icon.check }) : u.UnplayedItemCount ? h('div.left', null, String(u.UnplayedItemCount)) : null), h('div.cap', null, s.Name));
    },
    // An episode in a season's list: picture on the left, what it's about on the right.
    listed: i => {
      const u = i.UserData || {};
      return h('button.eprow.f', { onclick: () => F.play(i), _hold: () => F.cardMenu(i), _item: i, 'aria-label': i.Name },
        art(F.pic.still(i, 384, 216), i.Name, [u.Played ? h('div.seen', { html: F.icon.check }) : null, u.PlayedPercentage ? h('div.prog', null, h('i', { style: `width:${u.PlayedPercentage}%` })) : null]),
        h('div.eptext', null, h('b', null, `${i.IndexNumber != null ? i.IndexNumber + '. ' : ''}${i.Name}`),
          h('div.meta', null, i.RunTimeTicks ? h('span', null, F.mins(i.RunTimeTicks)) : null, i.CommunityRating ? h('span.star', { html: F.icon.star }, i.CommunityRating.toFixed(1)) : null), h('p', null, i.Overview || '')));
    },
    person: p => h('button.card.person.f', { onclick: () => F.person(p) }, art(p.PrimaryImageTag ? `${F.base}/Items/${p.Id}/Images/Primary?fillWidth=200&fillHeight=200&quality=82&format=Webp&tag=${p.PrimaryImageTag}` : null, p.Name), h('div.cap', null, p.Name), h('div.sub', null, p.Role || '')),
    seerr: r => {
      const s = F.seerrState(r), name = r.title || r.name;
      const el = h('button.card.poster.f', { onclick: () => F.request(r, el), 'aria-label': name }, art(F.pic.tmdb(r.posterPath), name, [r.voteAverage && !s ? h('div.score', { html: F.icon.star }, r.voteAverage.toFixed(1)) : null, s ? h('div.state', null, s) : null]), h('div.cap', null, name));
      return el;
    }
  };

  // A row knows its height up front, so the page never jumps when it fills in.
  const H = { poster: 470, season: 480, resume: 400, episode: 480, person: 380, seerr: 470 };
  F.row = ({ title, kind = 'poster', load: get, key }) => {
    const track = h('div.track', { z: 'row' });
    const box = h('div.rowbox', { style: `height:${H[kind]}px` }, h('h2', null, title || ''), track);
    box._key = key;
    let state = 0;
    const show = from => { const c = track.children; for (let n = Math.max(0, from - 2); n < Math.min(c.length, from + 9); n++) load(c[n].querySelector('img')); };
    box.fill = list => { state = 2; track.replaceChildren(...list.map(i => F.card[kind](i))); track.style.transform = ''; box.hidden = !list.length; show(0); };
    box.need = async () => {
      if (state || !get) return; state = 1;
      try { box.fill(await get()); } catch (e) { state = 0; box.hidden = true; }
    };
    box.reload = async () => {
      if (!get || state !== 2) return;
      let list; try { list = await get(); } catch (e) { return; }
      const at = [...track.children].indexOf(document.activeElement);
      box.fill(list);
      if (at >= 0) F.focus(track.children[Math.min(at, track.children.length - 1)]) || F.focusFirst(F.top());
    };
    track._focus = el => {
      const max = Math.max(0, track.scrollWidth - 1920);
      track.style.transform = `translate3d(${-Math.min(max, Math.max(0, el.offsetLeft - 90))}px,0,0)`;
      show([...track.children].indexOf(el));
    };
    box.setTitle = t => { box.firstChild.textContent = t; };
    return box;
  };

  // Moves a page so the focused row sits well, and loads the rows about to come into view.
  F.follow = (page, { first = 0, headroom = 150 } = {}) => {
    page.addEventListener('focusin', e => {
      const box = e.target.closest('.rowbox'), top = box ? Math.max(0, box.offsetTop - headroom) : first;
      page.style.transform = `translate3d(0,${-top}px,0)`;
      page.dispatchEvent(new CustomEvent('ff:row', { detail: box }));
      let n = box || page.querySelector('.rowbox');
      for (let k = 0; n && k < 4; n = n.nextElementSibling, k++) if (n.need) n.need();
    });
  };
})();
