// Runs in every frame, in a world of its own: it sees the same page, but none of the page's scripts can see or change it. `tell(kind, address, from,
// to)` is the extension's. Frames name themselves and each other by their path from the main one, as "0,2": indexes of `window.frames`, which may be
// read across origins.
(() => {
  const path = w => {
    const p = [];
    for (; w !== w.parent; w = w.parent) {
      let i = 0;
      while (i < w.parent.length && w.parent[i] !== w) i++;
      if (i === w.parent.length) return '?';        // in a shadow tree: not in the list
      p.unshift(i);
    }
    return p.join(',');
  };
  const target = name => {
    switch ((name || '').toLowerCase()) {
      case '': case '_self': return path(window);
      case '_top': return '';
      case '_parent': return path(parent);
      case '_blank': return 'new';
    }
    for (let w = window; ; w = w.parent) {          // the names of the children of this frame and of those above it
      try { const f = w[name]; if (f && f.window === f && f !== f.parent) return path(f); } catch (e) {}
      if (w === w.parent) return 'new';
    }
  };
  const all = (root, tag, out) => {
    for (const e of root.querySelectorAll('*')) { if (tag.test(e.localName)) out.push(e); if (e.shadowRoot) all(e.shadowRoot, tag, out); }
    return out;
  };
  const kids = () => all(document, /^(iframe|frame|object)$/, []).map(e => {
    let i = 0;
    while (e.contentWindow && i < frames.length && frames[i] !== e.contentWindow) i++;
    return [e, e.contentWindow && i < frames.length ? i : -1];
  });

  // --- who navigates ---
  if (window.navigation) navigation.addEventListener('navigate', e => { if (e.isTrusted && !e.hashChange) tell('navigate', e.destination.url, path(window), path(window)); });
  // 'tap': the user's own, also when no link is seen in it (a closed shadow tree), as the last one is what counts. What the page's listeners do with it
  // afterwards, another target or nothing at all, is not seen here.
  addEventListener('click', e => {
    const a = e.composedPath().find(n => n.href && /^a(rea)?$/i.test(n.localName || '')), kind = e.isTrusted ? 'tap' : 'click';
    if (!a) { if (e.isTrusted) tell(kind, '', path(window), '?'); return; }
    tell(kind, String(a.href.baseVal === undefined ? a.href : a.href.baseVal), path(window), target(a.target.baseVal === undefined ? a.target : a.target.baseVal));
  }, true);
  addEventListener('formdata', e => {
    const f = e.target;
    if (!e.isTrusted || !(f instanceof HTMLFormElement)) return;       // in a closed shadow tree another element is named
    const get = Object.getOwnPropertyDescriptor(HTMLFormElement.prototype, 'action').get;       // a field may be called `action`
    tell('form', get.call(f), path(window), target(f.getAttribute('target')));
  }, true);

  let mark, marks = 0;
  // --- what is there ---
  const editable = e => e.isContentEditable || e.localName === 'textarea' || (e.localName === 'input' && !/^(button|submit|reset|checkbox|radio|range|file|image|color|hidden)$/.test(e.type));
  const pressable = e => /^(a|area)$/.test(e.localName) && e.hasAttribute('href') || /^(button|summary|select|textarea|input|label)$/.test(e.localName) || e.hasAttribute('onclick')
    || /^(button|link|checkbox|radio|switch|tab|menuitem|option|textbox|searchbox|combobox|slider)$/.test(e.getAttribute('role') || '') || (e.isContentEditable && !(e.parentElement && e.parentElement.isContentEditable));
  const children = e => e.shadowRoot ? e.shadowRoot.childNodes : e.localName === 'slot' && e.assignedNodes().length ? e.assignedNodes() : e.childNodes;
  const skipped = /^(script|style|template|noscript|head|meta|link|title|datalist|option|optgroup)$/;
  const shown = (e, s) => s.display !== 'none' && s.visibility === 'visible' && s.opacity !== '0' && e.getAttribute('aria-hidden') !== 'true';
  const plain = s => s.replace(/\s+/g, ' ').trim().slice(0, 2000);
  const text = n => {
    if (n.nodeType === 3) return n.data;
    if (n.nodeType !== 1 || skipped.test(n.localName)) return '';
    const s = getComputedStyle(n);
    if (!shown(n, s) && s.display !== 'contents') return '';
    if (n.localName === 'br') return ' ';
    if (n.localName === 'img') return n.alt || '';
    const t = Array.from(children(n), text).join('');
    return /^inline|contents/.test(s.display) ? t : ` ${t} `;
  };
  const byIds = (e, ids) => ids.split(/\s+/).map(i => e.getRootNode().getElementById(i)).filter(Boolean).map(text).join(' ');
  const name = e => plain((e.getAttribute('aria-labelledby') && byIds(e, e.getAttribute('aria-labelledby'))) || e.getAttribute('aria-label') || (e.labels && Array.from(e.labels, text).join(' '))
    || (/^(submit|button|reset)$/.test(e.type) && e.localName === 'input' && (e.value || e.type)) || (!editable(e) && e.localName !== 'select' && text(e)) || e.getAttribute('placeholder') || e.getAttribute('alt') || e.title || '');
  const role = e => e.getAttribute('role') || (/^(a|area)$/.test(e.localName) ? 'link' : e.localName === 'select' ? 'combobox' : e.localName === 'textarea' || e.isContentEditable ? 'textbox'
    : e.localName === 'label' ? 'label' : e.localName !== 'input' ? 'button' : { checkbox: 'checkbox', radio: 'radio', range: 'slider', search: 'searchbox', submit: 'button', button: 'button', reset: 'button', image: 'button', file: 'button' }[e.type] || 'textbox');
  const nodes = (dx, dy) => {
    const out = [], v = window === top && window.visualViewport, scale = v ? v.scale : 1, left = v ? v.offsetLeft : 0, up = v ? v.offsetTop : 0;
    let focus = document.activeElement;
    while (focus && focus.shadowRoot && focus.shadowRoot.activeElement) focus = focus.shadowRoot.activeElement;
    const add = (r, role, name, value, flags) => { if (r.width > 0 && r.height > 0 && out.length < 5000) out.push([role, name, value, dx + (r.x - left) * scale, dy + (r.y - up) * scale, r.width * scale, r.height * scale, flags]); };
    const around = list => { const r = document.createRange(); r.setStartBefore(list[0]); r.setEndAfter(list[list.length - 1]); return r.getBoundingClientRect(); };
    const walk = e => {
      if (skipped.test(e.localName) || e.localName === 'iframe') return;
      const s = getComputedStyle(e);
      if (!shown(e, s) && s.display !== 'contents') { if (s.visibility !== 'visible' && s.display !== 'none') for (const c of children(e)) if (c.nodeType === 1) walk(c); return; }
      if (pressable(e) && !(e.localName === 'label' && e.control)) {
        const on = e.checked || e.getAttribute('aria-checked') === 'true', secret = e.type === 'password', edits = editable(e);
        add(e.getBoundingClientRect(), role(e), name(e), secret ? '•'.repeat(e.value.length) : e.localName === 'select' ? plain(e.selectedOptions[0] ? e.selectedOptions[0].label : '') : e.isContentEditable ? plain(text(e)) : edits || e.type === 'range' ? e.value : '',
          1 | (edits ? 2 : 0) | (e === focus ? 4 : 0) | (e.disabled || e.getAttribute('aria-disabled') === 'true' ? 8 : 0) | (on ? 16 : 0) | (secret ? 32 : 0));
        return;
      }
      if (e.localName === 'img' || e.localName === 'svg' || e.getAttribute('role') === 'img') { const n = name(e); if (n) add(e.getBoundingClientRect(), 'image', n, '', 0); return; }
      const h = /^h[1-6]$/.test(e.localName) || e.getAttribute('role') === 'heading' ? 'heading' : 'text';
      let run = [];
      const flush = () => { const t = run.length && plain(run.map(text).join('')); if (t) add(around(run), h, t, '', 0); run = []; };
      const inline = n => n.nodeType === 3 || (n.nodeType === 1 && !n.shadowRoot && !/^(slot|img|svg|iframe)$/.test(n.localName) && !pressable(n) && /^inline$/.test(getComputedStyle(n).display) && Array.from(n.childNodes).every(inline));
      for (const c of children(e)) {
        if (c.nodeType === 8 || (c.nodeType === 3 && !run.length && !c.data.trim())) continue;
        if (inline(c)) { run.push(c); continue; }
        flush();
        if (c.nodeType === 1) walk(c);
      }
      flush();
    };
    if (document.documentElement) walk(document.documentElement);
    return [out, kids().filter(k => k[1] >= 0).map(([e, i]) => { const r = e.getBoundingClientRect(); return [i, dx + (r.x + e.clientLeft - left) * scale, dy + (r.y + e.clientTop - up) * scale]; })];
  };

  // --- scrolling by an exact distance: what is under the point, then what is around it. Gives what is left over ---
  const scroll = (x, y, dx, dy) => {
    let e = document.elementFromPoint(x, y);
    while (e && e.shadowRoot && e.shadowRoot.elementFromPoint(x, y) && e.shadowRoot.elementFromPoint(x, y) !== e) e = e.shadowRoot.elementFromPoint(x, y);
    const move = n => { const a = n.scrollLeft, b = n.scrollTop; n.scrollBy({ left: dx, top: dy, behavior: 'instant' }); dx -= n.scrollLeft - a; dy -= n.scrollTop - b; };
    const root = document.scrollingElement;
    for (; e && e !== root; e = e.assignedSlot || e.parentElement || (e.getRootNode().host || null)) {
      const s = getComputedStyle(e);
      if ((/auto|scroll/.test(s.overflowY) && e.scrollHeight > e.clientHeight) || (/auto|scroll/.test(s.overflowX) && e.scrollWidth > e.clientWidth)) move(e);
      if (!dx && !dy) break;
    }
    if (root && (dx || dy)) move(root);
    return [Math.abs(dx) < 1 ? 0 : dx, Math.abs(dy) < 1 ? 0 : dy, scrollX, scrollY];
  };
  const kidAt = (x, y) => {
    const e = document.elementFromPoint(x, y), k = e && kids().find(k => k[0] === e && k[1] >= 0);
    if (!k) return null;
    const r = e.getBoundingClientRect();
    return [k[1], x - r.x - e.clientLeft, y - r.y - e.clientTop];
  };

  return {
    there: () => window.parent ? 'yes' : '', path: () => path(window), origin: () => self.origin, nodes, scroll, kidAt,
    // The first animation frame's picture has all changes until now. An animation without an effect makes the engine draw on, also when nothing moves, so that
    // the helper can count pictures. Three frames later the engine has long taken the first; it does not begin one before it is through with the one before.
    fence: () => document.hidden || !document.documentElement ? Promise.resolve(false) : new Promise(done => requestAnimationFrame(() => {
      if (!marks++) mark = document.documentElement.animate([{ opacity: 1 }, { opacity: 1 }], 1e9);
      let n = 3;
      const next = () => n-- ? requestAnimationFrame(next) : done(true);
      next();
    })),
    unfence: () => { if (marks && !--marks) mark.cancel(); return ''; },
    // The frame that this one holds and that is about to load `address`, or this one if a refresh tag here names it.
    find: address => {
      const k = kids().find(([e]) => e.hasAttribute('srcdoc') ? address === 'about:srcdoc' : (e.src || e.data) === address);
      if (k) return k[1] < 0 ? '?' : [path(window), k[1]].filter(p => p !== '').join(',');
      for (const m of document.querySelectorAll('meta[http-equiv=refresh i]')) {
        const u = /url\s*=\s*['"]?([^'"]*)/i.exec(m.content);
        try { if (u && new URL(u[1], document.baseURI).href === address) return path(window); } catch (e) {}
      }
      return null;
    },
  };
})()
