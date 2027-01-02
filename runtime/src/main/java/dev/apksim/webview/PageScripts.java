package dev.apksim.webview;

/**
 * The two scripts every frame of a page starts with, before its own (webview.m adds them to each load; internals/webview.md
 * "Input"). {@link #PAGE} runs beside the page's own scripts, as an object of the window under a name no page can guess:
 * WebKit on a Mac has neither TouchEvent nor a finger, so it makes the touch and pointer events a finger gives a page in
 * Chromium, and says what they did. {@link #WATCH} runs in a world of its own, which the page cannot see: it tells
 * Java of the focused field and of the page's scroll position.
 */
final class PageScripts {
  private PageScripts() {}

  /** The name of {@link #PAGE}'s object, and what its events to {@link #WATCH} are called. */
  static final String KEY = "apksim" + Long.toHexString(new java.security.SecureRandom().nextLong());

  /**
   * One call per MotionEvent, {@code touch(kind, id, points, dx, dy, tap)}: points are [id, x, y] in CSS pixels of the view, and
   * dx, dy how far the finger has come since it left the slop. The answer has p (the page took it: no scroll, no click),
   * s (what scrolls: 1 an element of the page, which is scrolled here, 2 the page itself, which is Java's to scroll) with
   * a (0 both ways, 1 across only, 2 up and down only, 3 neither), for the first finger h (WebView.getHitTestResult), and for a
   * tap click and g (a field whose picker there is none of here).
   *
   * <p>Events a script makes are not trusted ones (isTrusted is false). What needs the browser's own, a click with its focus,
   * links and forms, comes from a real mouse event of WebKit's after the touch (webview.m, nativeTap); the pointer
   * events WebKit makes of that mouse are kept from the page, which has had the finger's.
   */
  static final String PAGE = """
      (function(KEY) {
        if (window[KEY]) return;
        const W = window, D = document, define = Object.defineProperty, P = Element.prototype;
        const listen = EventTarget.prototype.addEventListener, fire = EventTarget.prototype.dispatchEvent;
        const fixed = (o, k, v) => define(o, k, {value: v, enumerable: true, configurable: true});

        // ---- what a page looks for to tell a touch screen
        class Touch {
          constructor(i) {
            for (const k of ['identifier', 'target', 'clientX', 'clientY', 'pageX', 'pageY', 'screenX', 'screenY', 'radiusX', 'radiusY', 'rotationAngle', 'force'])
              fixed(this, k, i && k in i ? i[k] : k === 'target' ? null : 0);
          }
        }
        class TouchList {
          constructor(a) { a.forEach((t, i) => fixed(this, i, t)); define(this, 'length', {value: a.length}); }
          item(i) { return this[i] || null; }
          [Symbol.iterator]() { return Array.prototype[Symbol.iterator].call(this); }
        }
        class TouchEvent extends UIEvent {
          constructor(type, i) {
            i = i || {};
            super(type, i);
            for (const k of ['touches', 'targetTouches', 'changedTouches']) fixed(this, k, i[k] instanceof TouchList ? i[k] : new TouchList(Array.from(i[k] || [])));
            for (const k of ['altKey', 'ctrlKey', 'metaKey', 'shiftKey']) fixed(this, k, !!i[k]);
          }
        }
        for (const c of [Touch, TouchList, TouchEvent]) define(W, c.name, {value: c, writable: true, configurable: true});
        for (const type of ['touchstart', 'touchmove', 'touchend', 'touchcancel']) {
          if ('on' + type in W) continue;
          const set = new WeakMap(), run = function(e) { const f = set.get(this); if (typeof f === 'function' && f.call(this, e) === false) e.preventDefault(); };
          const handler = {configurable: true, enumerable: true,
            get() { return set.get(this || W) || null; },
            set(f) { const t = this || W, had = set.has(t); set.set(t, typeof f === 'function' ? f : null); if (!had) listen.call(t, type, run); }};
          for (const o of [HTMLElement.prototype, SVGElement.prototype, Document.prototype, W]) define(o, 'on' + type, handler);
        }
        define(Navigator.prototype, 'maxTouchPoints', {configurable: true, enumerable: true, get: () => 5});

        // ---- a finger's pointer events, whose ids WebKit does not know
        const held = new Map();  // pointer id -> the element setPointerCapture named
        for (const [name, own] of [['setPointerCapture', (e, id) => { held.set(id, e); }], ['releasePointerCapture', (e, id) => { if (held.get(id) === e) held.delete(id); }],
                                   ['hasPointerCapture', (e, id) => held.get(id) === e]]) {
          const real = P[name];
          define(P, name, {configurable: true, writable: true, enumerable: true, value: function(id) { return id >= 1000 ? own(this, id) : real.call(this, id); }});
        }
        const points = new Map();
        let next = 1000, taken = false, lastNo = false, noMouse = false, cancelled = false, box = null, from = null, way = null, clicking = false;

        // The innermost element at a place, through shadow roots and the frames a script may enter, and that frame's corner.
        function at(x, y) {
          for (let d = D, ox = 0, oy = 0;;) {
            let t = d.elementFromPoint(x - ox, y - oy);
            while (t && t.shadowRoot) {
              const i = t.shadowRoot.elementFromPoint(x - ox, y - oy);
              if (!i || i === t) break;
              t = i;
            }
            let c = null;
            try { c = t && (t.localName === 'iframe' || t.localName === 'frame') && t.contentWindow[KEY] ? t.contentDocument : null; } catch (e) {}
            if (!c) return {t: t || d.documentElement || d, ox, oy};
            const r = t.getBoundingClientRect();
            ox += r.left + t.clientLeft;
            oy += r.top + t.clientTop;
            d = c;
          }
        }
        const view = t => (t.ownerDocument || t).defaultView || W;
        const up = n => n.parentElement || (n.getRootNode && n.getRootNode().host) || null;
        // One further out: past the edge of a frame, the frame's own element.
        function out(n) {
          const e = up(n);
          if (e) return e;
          try { return view(n) === W ? null : view(n).frameElement; } catch (x) { return null; }
        }
        function pointer(type, p, i) {
          const w = view(p.t), box = {pointerId: p.pid, pointerType: 'touch', isPrimary: p.first, width: 20, height: 20, pressure: i.buttons ? 1 : 0, clientX: p.x - p.ox,
            clientY: p.y - p.oy, screenX: p.x, screenY: p.y, button: -1, buttons: 0, view: w, bubbles: true, cancelable: true, composed: true, ...i};
          const to = held.get(p.pid) || p.t, enter = type === 'pointerenter';
          if (!enter && type !== 'pointerleave') {
            const e = new w.PointerEvent(type, box);
            fire.call(to, e);
            return e.defaultPrevented;
          }
          const path = [];
          for (let n = to; n; n = up(n)) path.push(n);
          if (enter) path.reverse();
          for (const n of path) fire.call(n, new w.PointerEvent(type, {...box, bubbles: false, cancelable: false}));
        }
        function gone(p) {
          for (const type of ['pointerout', 'pointerleave']) pointer(type, p, {});
          held.delete(p.pid);
        }
        function touchOf(p) {
          const w = view(p.t), x = p.x - p.ox, y = p.y - p.oy;
          return new (w[KEY] ? w[KEY].Touch : Touch)({identifier: p.id, target: p.t, clientX: x, clientY: y, pageX: x + w.scrollX, pageY: y + w.scrollY, screenX: p.x, screenY: p.y,
            radiusX: 10, radiusY: 10, force: 1});
        }
        // One event for each element that has a finger that changed, as Chromium sends them.
        function touches(type, changed, cancelable) {
          let taken = false;
          const all = [...points.values()].filter(p => p.down);
          for (const t of new Set(changed.map(p => p.t))) {
            const w = view(t), e = new (w[KEY] ? w[KEY].TouchEvent : TouchEvent)(type, {bubbles: true, cancelable, composed: true, view: w, touches: all.map(touchOf),
              targetTouches: all.filter(p => p.t === t).map(touchOf), changedTouches: changed.filter(p => p.t === t).map(touchOf)});
            fire.call(t, e);
            taken = e.defaultPrevented || taken;
          }
          return taken;
        }

        // ---- scrolling
        // The ways touch-action leaves to the browser, from an element out to the one that would scroll: [across, up and down].
        function pans(t, until) {
          let x = true, y = true;
          for (let n = t; n && n !== until; n = out(n)) {
            const a = view(n).getComputedStyle(n).touchAction || 'auto';
            if (/auto|manipulation/.test(a)) continue;
            x = x && /pan-(x|left|right)/.test(a);
            y = y && /pan-(y|up|down)/.test(a);
          }
          return [x, y];
        }
        // Where a finger or a wheel may scroll n, null: the page: [across, up and down]. What is overflow: hidden scrolls by script
        // only, and the body's overflow is its document's where the root has none (a page behind its own dialog).
        const bare = s => s.overflowX === 'visible' && s.overflowY === 'visible';
        const given = d => !!d.body && bare(view(d).getComputedStyle(d.documentElement));
        function ways(n) {
          const d = n ? n.ownerDocument : D, root = !n || n === d.scrollingElement;
          const s = view(d).getComputedStyle(!root ? n : given(d) ? d.body : d.documentElement);
          return [s.overflowX, s.overflowY].map(o => root ? o !== 'hidden' && o !== 'clip' : o === 'auto' || o === 'scroll');
        }
        const room = (n, dx, dy) => (dx > 0 ? n.scrollLeft + n.clientWidth < n.scrollWidth - 0.5 : dx < 0 && n.scrollLeft > 0)
          || (dy > 0 ? n.scrollTop + n.clientHeight < n.scrollHeight - 0.5 : dy < 0 && n.scrollTop > 0);
        // The innermost element under the finger that can go that way at all; null: the page.
        function scroller(t, dx, dy) {
          for (let n = t; n; n = out(n)) {
            const d = n.ownerDocument, root = n === d.scrollingElement;
            if (root && d === D) return null;
            if (!root && n === d.body && given(d)) continue;
            const [x, y] = ways(n);
            if ((x && room(n, dx, 0)) || (y && room(n, 0, dy))) return n;
          }
          return null;
        }
        // From where it was, not by so much: a scroll position is a whole number of CSS pixels.
        function scroll(to) {
          const n = box, x = n.scrollLeft, y = n.scrollTop;
          n.scrollTo({left: from[0] + (way[0] ? to[0] : 0), top: from[1] + (way[1] ? to[1] : 0), behavior: 'instant'});
          return n.scrollLeft !== x || n.scrollTop !== y;
        }

        function hit(t) {
          const named = u => u.replace(/^apksim-file:/, 'file:');  // PageTexts
          const a = t.closest && t.closest('a[href]'), img = t.localName === 'img' && named(t.src);
          if (a) {
            const h = named(a.href);
            for (const [scheme, type] of [['tel:', 2], ['geo:0,0?q=', 3], ['mailto:', 4]]) if (h.startsWith(scheme)) return [type, decodeURIComponent(h.slice(scheme.length))];
            return img ? [8, img] : [7, h];
          }
          if (img) return [5, img];
          return t.isContentEditable || t.localName === 'textarea' || (t.localName === 'input' && !/^(button|checkbox|file|hidden|image|radio|range|reset|submit)$/.test(t.type)) ? [9, null] : [0, null];
        }

        function start(id, x, y) {
          const first = points.size === 0;
          if (first) {
            taken = lastNo = noMouse = cancelled = clicking = false;
            box = null;
          }
          const {t, ox, oy} = at(x, y), p = {id, pid: next++, x, y, ox, oy, t, first, down: true};
          points.set(id, p);
          pointer('pointerover', p, {});
          pointer('pointerenter', p, {});
          if (pointer('pointerdown', p, {button: 0, buttons: 1}) && first) noMouse = true;
          taken = touches('touchstart', [p], true) || taken;
          return {p: taken, h: first ? hit(t) : undefined};
        }
        function move(list, dx, dy) {
          const moved = [];
          for (const [id, x, y] of list) {
            const p = points.get(id);
            if (!p || (p.x === x && p.y === y)) continue;
            p.x = x;
            p.y = y;
            moved.push(p);
            if (!cancelled) pointer('pointermove', p, {buttons: 1});
          }
          const no = lastNo = moved.length ? touches('touchmove', moved, !cancelled) || taken : lastNo;
          if (cancelled) {
            if (box) scroll([-dx, -dy]);
            return {p: false, s: box ? 1 : 2};
          }
          if (no || points.size !== 1 || (!dx && !dy)) return {p: no, s: 0};
          const p = [...points.values()][0], rail = Math.abs(dy) > 1.25 * Math.abs(dx) ? 2 : Math.abs(dx) > 1.25 * Math.abs(dy) ? 1 : 0;
          const n = scroller(p.t, rail === 2 ? 0 : -dx, rail === 1 ? 0 : -dy), pan = pans(p.t, n);
          const x = pan[0] && rail !== 2, y = pan[1] && rail !== 1;
          if (!x && !y) return {p: false, s: 0};
          pointer('pointercancel', p, {cancelable: false});  // the browser has the finger now
          gone(p);
          cancelled = true;
          box = n;
          from = n ? [n.scrollLeft, n.scrollTop] : null;
          way = ways(n);
          way = [x && way[0], y && way[1]];
          return {p: false, s: n ? 1 : 2, a: way[0] ? way[1] ? 0 : 1 : way[1] ? 2 : 3};
        }
        function end(id, x, y, tap, type) {
          const p = points.get(id);
          if (!p) return {p: taken};
          p.x = x;
          p.y = y;
          p.down = false;
          if (!cancelled) {
            pointer(type === 'touchend' ? 'pointerup' : 'pointercancel', p, type === 'touchend' ? {button: 0} : {cancelable: false});
            gone(p);
          }
          const no = touches(type, [p], type === 'touchend' && !cancelled) || taken;
          points.delete(id);
          clicking = tap && !no;
          const kind = clicking && p.t.localName === 'input' && /^(date|time|datetime-local|month|week|color|file)$/i.exec(p.t.getAttribute('type') || '');
          return {p: no, click: clicking, g: kind ? kind[0].toLowerCase() : undefined};
        }

        // ---- the mouse that follows a tap, and <select>, whose menu WebKit would open on the Mac's screen
        const closed = t => t && t.localName === 'select' && !t.multiple && t.size < 2;
        const ask = t => fire.call(t, new CustomEvent(KEY + '-select', {bubbles: true, composed: true}));
        for (const type of ['pointerdown', 'pointerup', 'pointermove', 'pointerover', 'pointerout', 'pointerenter', 'pointerleave', 'pointercancel'])
          listen.call(W, type, e => { if (e.isTrusted && e.pointerType === 'mouse') e.stopImmediatePropagation(); }, true);
        for (const type of ['mousemove', 'mousedown', 'mouseup', 'mouseover', 'mouseout', 'mouseenter', 'mouseleave']) {
          listen.call(W, type, e => {
            const t = e.composedPath()[0];
            if (type === 'mousedown' && closed(t)) {
              e.preventDefault();
              if (e.isTrusted && !t.disabled && !top()[KEY].quiet()) {
                t.focus();
                ask(t);
              }
            }
            if (e.isTrusted && top()[KEY].quiet()) {
              e.preventDefault();
              e.stopImmediatePropagation();
            }
          }, true);
        }
        listen.call(W, 'click', e => { if (e.isTrusted && e.pointerType === 'mouse') fixed(e, 'pointerType', 'touch'); }, true);
        listen.call(W, 'keydown', e => {
          const t = e.composedPath()[0];
          if (!closed(t) || t.disabled || !(e.key === ' ' || e.key === 'Enter' || e.key === 'ArrowDown' || e.key === 'ArrowUp')) return;
          e.preventDefault();
          if (e.isTrusted) ask(t);
        }, true);
        function top() {
          try { return W.top[KEY] ? W.top : W; } catch (e) { return W; }
        }

        define(W, KEY, {value: Object.freeze({
          Touch, TouchEvent,
          quiet: () => noMouse,  // the page prevented the finger's pointerdown: a click, but no mouse events before it
          own: () => String(!cancelled),  // the touch is the page's still: its end is the user's doing, a scroll's is not
          touch(kind, id, list, dx, dy, tap) {
            const [, x, y] = list.find(p => p[0] === id) || [0, 0, 0];
            return JSON.stringify(kind === 0 ? start(id, x, y) : kind === 1 ? move(list, dx, dy) : end(id, x, y, tap, kind === 2 ? 'touchend' : 'touchcancel'));
          },
          // The rest of a fling in the element the finger scrolled: false at its end.
          fling(dx, dy) { return String(!!box && scroll([dx, dy])); },
          flingFrom() { if (box) from = [box.scrollLeft, box.scrollTop]; return ''; },
          wheel(x, y, dx, dy) {
            const {t, ox, oy} = at(x, y), w = view(t);
            const e = new w.WheelEvent('wheel', {deltaX: dx, deltaY: dy, clientX: x - ox, clientY: y - oy, screenX: x, screenY: y, view: w, bubbles: true, cancelable: true, composed: true});
            fire.call(t, e);
            if (e.defaultPrevented) return '';
            const n = scroller(t, dx, dy), [across, down] = ways(n);
            if (n) n.scrollBy({left: across ? dx : 0, top: down ? dy : 0, behavior: 'instant'});
            return n ? '' : (across ? 'x' : '') + (down ? 'y' : '');  // the ways the page itself is to go
          },
          longPress() {
            const p = [...points.values()][0];
            if (!p) return '';
            const w = view(p.t);
            const e = new w.PointerEvent('contextmenu', {pointerId: p.pid, pointerType: 'touch', clientX: p.x - p.ox, clientY: p.y - p.oy, screenX: p.x, screenY: p.y,
              button: 0, view: w, bubbles: true, cancelable: true, composed: true});
            fire.call(p.t, e);
            // On text a device selects a word next.
            const at = !e.defaultPrevented && p.t.ownerDocument.caretRangeFromPoint(p.x - p.ox, p.y - p.oy), n = at && at.startContainer;
            return n && n.nodeType === 3 && n.data.trim() && p.t.contains(n) && w.getComputedStyle(p.t).webkitUserSelect !== 'none' ? 'text' : '';
          },
          // What an input method does in Chromium has a key event around it that names no key.
          composing(type) {
            let d = D;
            for (;;) {
              let c = null;
              try { c = d.activeElement && d.activeElement.contentDocument; } catch (e) {}
              if (!c) break;
              d = c;
            }
            let t = d.activeElement || d.body;
            while (t && t.shadowRoot && t.shadowRoot.activeElement) t = t.shadowRoot.activeElement;
            if (!t) return '';
            const e = new (view(t).KeyboardEvent)(type, {key: 'Unidentified', bubbles: true, cancelable: true, composed: true, view: view(t)});
            for (const k of ['keyCode', 'which']) fixed(e, k, 229);
            fire.call(t, e);
            return '';
          }
        })});
      })('@KEY@');
      """.replace("@KEY@", KEY);

  /** Messages, as JSON: k "field" (what has the focus; {@link PageField}), "scroll" ({@link PageInput}) and "select" ({@link SelectDialog}). */
  static final String WATCH = """
      (function(KEY) {
        const post = m => webkit.messageHandlers.apksim.postMessage(JSON.stringify(m));
        const ids = new WeakMap(), passwords = new WeakSet(), LIMIT = 10000, frame = Math.random();
        let left = false, again = false;  // the field that has the focus lost it and has it back, in the page and not with its window
        let count = 0, last = '', said = '', sent = 0, chosen = null;
        const id = e => { if (!ids.has(e)) ids.set(e, frame + ':' + ++count); return ids.get(e); };
        const TEXT = {text: 'text', search: 'search', password: 'password', url: 'url', email: 'email', tel: 'tel', number: 'number'};

        function active() {
          let e = document.activeElement;
          while (e && e.shadowRoot && e.shadowRoot.activeElement) e = e.shadowRoot.activeElement;
          return e;
        }
        // The element that has the focus is in a shadow root the page has closed: `e`, its host, is all that is seen of it.
        const closed = e => e && !e.shadowRoot && (e.localName.includes('-') ||
          !e.hasAttribute('tabindex') && /^(article|aside|blockquote|div|footer|h[1-6]|header|main|nav|p|section|span)$/.test(e.localName));
        // A frame no report of the top one's comes to, for one of another origin above it: it says itself what has the focus in it.
        const apart = (() => {
          try {
            for (let w = window; w !== w.parent; w = w.parent) if (!w.frameElement) return true;
          } catch (e) { return true; }
          return false;
        })();
        const writable = e => !e.disabled && !e.readOnly;
        function kind(e) {
          if (!e) return null;
          if (e.localName === 'textarea') return writable(e) ? 'textarea' : null;
          if (e.localName === 'input') return writable(e) && !/^(button|checkbox|color|file|hidden|image|radio|range|reset|submit)$/.test(e.type) ? TEXT[e.type] || 'text' : null;
          return e.isContentEditable ? 'editable' : null;
        }
        // Chromium's: sentences unless the field says otherwise, or its form for an input and a textarea. Never an address or a password.
        function capitals(e, t) {
          if (/^(email|url|password)$/.test(t)) return 'none';
          const said = n => {
            const v = (n.getAttribute('autocapitalize') || '').toLowerCase();
            return !v ? '' : v === 'off' || v === 'none' ? 'none' : v === 'words' || v === 'characters' ? v : 'sentences';
          };
          return said(e) || t !== 'editable' && e.form && said(e.form) || 'sentences';
        }
        // Chromium's SupportsInputModeAttribute: an address or a number is what its type says, whatever the inputmode.
        const mode = e => e.localName !== 'input' || /^(text|search|password)$/.test(e.type) ? e.inputMode || '' : '';
        // What was a password once is one still, also where the page shows it as text before it has had the focus.
        const types = new MutationObserver(changes => { if (were(changes)) later(); });
        types.observe(document, {subtree: true, attributes: true, attributeFilter: ['type'], attributeOldValue: true});
        function were(changes) {
          const at = active();
          let its = false;
          for (const c of changes) {
            if (c.target.localName === 'input' && (c.oldValue || '').toLowerCase() === 'password') passwords.add(c.target);
            its ||= c.target === at;
          }
          return its;
        }
        // Where an input method's Next goes (Chromium: NextFocusableElementForImeAndAutofill): the way of the Tab key, to a field or a
        // list of the same form, or of none where this has none. A button that submits is the form's end. Not into frames and shadow roots.
        const FOCUS = 'input,select,textarea,button,a[href],area[href],iframe,summary,audio[controls],video[controls],[tabindex],[contenteditable]';
        const owner = e => 'form' in e ? e.form : e.closest('form');
        const submits = e => e.localName === 'button' ? e.type === 'submit' : e.localName === 'input' && /^(submit|image)$/.test(e.type);
        const reached = e => !e.matches(':disabled') && !e.closest('[inert]') && e.getClientRects().length > 0 && getComputedStyle(e).visibility === 'visible' && (!e.checkVisibility || e.checkVisibility());
        // These have a picker on a device; to WebKit on a Mac they are fields for text.
        const picked = e => /^(color|date|datetime-local|month|time|week)$/i.test(e.getAttribute('type') || '');
        // Within an editable element, a link and one that is only editable, too, are a part of it. A field, a button and the like are not.
        const tab = e => !e.isContentEditable || e.hasAttribute('tabindex') || e.matches('input,select,textarea,button,iframe,summary,audio,video') ? e.tabIndex : e.parentElement?.isContentEditable ? -1 : 0;
        const turn = e => tab(e) || Infinity;  // 1, 2 and so on come before all the others
        function beside(e, step) {
          const all = [...e.getRootNode().querySelectorAll(FOCUS)].filter(n => n === e || tab(n) >= 0);
          if (tab(e) >= 0 && all.some(n => tab(n) > 0)) all.sort((a, b) => turn(a) === turn(b) ? 0 : turn(a) - turn(b));
          const dialog = e.closest('dialog:modal');  // all the rest is inert, though no attribute says so
          let i = all.indexOf(e);
          for (let steps = 0; i >= 0 && steps < 50 && (i += step) >= 0 && i < all.length;) {
            const n = all[i];
            if (dialog && !dialog.contains(n) || !reached(n)) continue;
            steps++;
            if (submits(n)) return null;
            if (owner(n) !== owner(e)) continue;
            if (n.localName === 'select' || n.isContentEditable || n.localName === 'textarea' && writable(n) || n.localName === 'input' && TEXT[n.type] && !picked(n) && writable(n)) return n;
          }
          return null;
        }
        // Not looked for where PageField has another action whatever comes next: this is said with each key.
        const goesOn = (e, t) => !e.enterKeyHint && (t !== 'textarea' && t !== 'editable' || !!e.inputMode);
        function field() {
          const e = active(), t = kind(e);
          if (!t) return closed(e) ? {k: 'field', unknown: true} : {k: 'field'};
          were(types.takeRecords());
          if (t === 'password') passwords.add(e);
          let text, start, end;
          if (t === 'editable') {
            const s = getSelection(), r = s.rangeCount ? s.getRangeAt(0) : null;
            text = e.innerText;
            if (r && e.contains(r.startContainer)) {
              const b = document.createRange();
              b.selectNodeContents(e);
              b.setEnd(r.startContainer, r.startOffset);
              start = b.toString().length;
              end = start + r.toString().length;
            }
          } else {
            text = e.value;
            try { start = e.selectionStart; end = e.selectionEnd; } catch (x) {}
          }
          if (start == null) start = end = text.length;  // a number or an e-mail address does not say
          return {k: 'field', i: id(e), t, m: mode(e), a: e.enterKeyHint || (e.getAttribute('enterkeyhint') || '').toLowerCase(), c: capitals(e, t),
            off: (e.getAttribute('autocomplete') || (e.form && e.form.getAttribute('autocomplete')) || '').toLowerCase() === 'off', raw: e.getAttribute('autocorrect') === 'off',
            was: passwords.has(e), next: goesOn(e, t) && !!beside(e, 1), text: text.slice(0, LIMIT), s: Math.min(start, LIMIT), e: Math.min(end, LIMIT)};
        }
        // `tapped`: the page has just had a tap, which shows the keyboard for the field again. `edited`: an input method changed the
        // field, and its copy with it: what the page made of that counts, also when it is what there was before (maxlength).
        // `last` is what Java has of this frame's: nothing once another frame has the focus.
        function report(tapped, edited) {
          const a = active();
          let f = null;
          if (a && (a.localName === 'iframe' || a.localName === 'frame')) {
            last = '';
            try { if (a.contentWindow.apksimReport) return a.contentWindow.apksimReport(tapped, edited); } catch (e) {}
            f = {k: 'field', elsewhere: true};
          }
          if (!f) f = field();
          if (apart) f.apart = true;
          const now = JSON.stringify(f);
          const back = again;
          again = false;
          if (now === last && !((tapped || edited || back) && f.t)) return;
          last = now;
          post({...f, tap: !!tapped, focus: back, user: navigator.userActivation.hasBeenActive});
        }
        window.apksimReport = report;
        let waiting = false;
        const later = () => { if (!waiting) { waiting = true; setTimeout(() => { waiting = false; now(); }, 0); } };
        const now = () => { if (document.hasFocus()) report(false); else last = ''; };
        addEventListener('focusout', () => { left = document.hasFocus(); }, true);
        addEventListener('focusin', () => { again = left; left = false; }, true);
        for (const type of ['focusin', 'focusout', 'input', 'selectionchange', 'change', 'focus', 'blur']) addEventListener(type, later, true);
        // Before the answer to the key or tap that moved the focus here, which no report of this frame's comes with.
        // And as the focus leaves it: the frame that has it next may be one no script of ours runs in (sandbox="").
        if (apart) {
          addEventListener('focusin', now, true);
          addEventListener('blur', e => { if (e.target === window && !document.hasFocus()) { last = ''; post({k: 'field', left: true}); } }, true);
        }

        // An input method's own edits, which name places in the text.
        window.apksimEdit = (op, a, b) => {
          const e = active(), t = kind(e);
          if (e && e.localName === 'iframe') { try { return e.contentWindow.apksimEdit(op, a, b); } catch (x) { return ''; } }
          if (!t) return '';
          if (op === 'beside') {
            const n = beside(e, a);
            if (n) n.focus();
            return '';
          }
          if (t === 'editable') return '';
          if (op === 'select') e.setSelectionRange(a, b);
          return '';
        };
        // `before` and `after` UTF-16 units around the selection, which stays (InputMethodController::DeleteSurroundingText): each side
        // is selected and deleted, so the page has its input events. Half an emoji is not left.
        window.apksimDelete = (before, after) => {
          const e = active(), t = kind(e), all = getSelection();
          if (e && e.localName === 'iframe') { try { return e.contentWindow.apksimDelete(before, after); } catch (x) { return ''; } }
          if (!t) return '';
          const gone = () => document.execCommand('delete');
          let s = null, end = null;
          try { s = e.selectionStart; end = e.selectionEnd; } catch (x) {}
          if (t !== 'editable' && s != null) {
            const size = () => e.value.length, pair = i => /^[\\ud800-\\udbff][\\udc00-\\udfff]$/.test(e.value.slice(i - 1, i + 1));
            let from = Math.max(0, s - before), to = Math.min(size(), end + after);
            if (before && pair(from)) from--;
            if (after && pair(to)) to++;
            const was = size();
            if (to > end) { e.setSelectionRange(end, to); gone(); }
            const middle = size();
            if (from < s) { e.setSelectionRange(from, s); gone(); }
            const less = middle - size();
            if (size() !== was || from < s || to > end) e.setSelectionRange(s - less, end - less);
          } else {
            // Text with elements in it, and a number or an e-mail address, whose field does not say where the cursor is: a character
            // at a time from there, or from the end of what is selected; or all there is, which that would take long for.
            const keep = t === 'editable' && !all.isCollapsed ? all.getRangeAt(0).cloneRange() : null;
            const long = (t === 'editable' ? e.innerText : e.value).length, side = (n, forward) => {
              if (keep) { const r = keep.cloneRange(); r.collapse(!forward); all.removeAllRanges(); all.addRange(r); }
              else if (!all.isCollapsed) all.collapseToEnd();
              let had = 0;
              if (n >= long) {
                all.modify('extend', forward ? 'forward' : 'backward', 'documentboundary');
                had = all.isCollapsed ? 0 : n;
              }
              while (had < n) {
                all.modify('extend', forward ? 'forward' : 'backward', 'character');
                const now = all.toString().length;
                if (now <= had) break;
                had = now;
              }
              if (had) gone();
            };
            side(after, true);
            side(before, false);
            if (keep) { all.removeAllRanges(); all.addRange(keep); }
          }
          report(false, true);
          return '';
        };

        document.addEventListener(KEY + '-select', e => {
          const s = chosen = e.composedPath()[0];
          post({k: 'select', options: [...s.options].map(o => ({l: o.label, d: o.disabled || (o.parentElement.localName === 'optgroup' && o.parentElement.disabled)})), at: s.selectedIndex});
        }, true);
        window.apksimChoose = i => {
          if (!chosen) { for (const f of document.querySelectorAll('iframe')) try { f.contentWindow.apksimChoose(i); } catch (e) {} return ''; }
          const s = chosen;
          chosen = null;
          if (i < 0 || i === s.selectedIndex) return '';
          s.selectedIndex = i;
          for (const type of ['input', 'change']) s.dispatchEvent(new Event(type, {bubbles: true, composed: type === 'input'}));
          return '';
        };

        if (window !== window.top) return;
        // Where the page is and how far it can go, in CSS pixels, with the number of the last scroll of Java's it has done. What
        // is seen of it is the visual viewport: clientHeight is that of the layout, 1 where the view asks the page for its height.
        function scrolled() {
          const d = document.scrollingElement || document.documentElement;
          if (!d) return;
          const now = JSON.stringify({k: 'scroll', x: scrollX, y: scrollY, mx: Math.max(0, d.scrollWidth - visualViewport.width), my: Math.max(0, d.scrollHeight - visualViewport.height), sh: d.scrollHeight, n: sent});
          if (now === said) return;
          said = now;
          webkit.messageHandlers.apksim.postMessage(now);
        }
        window.apksimScrolled = scrolled;
        window.apksimScrollTo = (x, y, n) => { sent = n; scrollTo({left: x, top: y, behavior: 'instant'}); scrolled(); return scrollX + ' ' + scrollY; };
        addEventListener('scroll', scrolled);
        addEventListener('resize', scrolled);
        addEventListener('load', scrolled);
      })('@KEY@');
      """.replace("@KEY@", KEY);

  /**
   * What {@link PageTree} gives out: the page's elements as Chromium's nodes for Android, made when asked for. In WATCH's world.
   * A node: i its number, r Chromium's role, k the Android class, t text, d description, h hint, n the element's id, u a link's address,
   * w the role in words, y a field's type, s and e its selection, v a range (least, most, now), b left, top, right and bottom in CSS
   * pixels of the view, f flags (PageTree), c the nodes in it.
   */
  static final String TREE = """
      (function(first) {
        if (window.apksimTree) return;
        const LIMIT = 5000, ids = new WeakMap(), nodes = new Map(), seen = new WeakSet();
        let next = first, left = 0, armed = false;
        const id = n => {
          if (!ids.has(n)) { ids.set(n, next); nodes.set(next++, new WeakRef(n)); }
          return ids.get(n);
        };

        // ---- says once that something changed since the last tree
        const note = () => { if (armed) { armed = false; watcher.disconnect(); setTimeout(() => webkit.messageHandlers.apksim.postMessage('{"k":"tree"}'), 30); } };
        const watcher = new MutationObserver(note);
        function observe(root) {
          watcher.observe(root, {subtree: true, childList: true, characterData: true, attributes: true});
          if (seen.has(root)) return;
          seen.add(root);
          for (const type of ['scroll', 'input', 'change', 'focusin', 'focusout', 'load', 'toggle', 'transitionend', 'animationend', 'selectionchange']) root.addEventListener(type, note, true);
          if (root.defaultView) root.defaultView.addEventListener('resize', note);
        }

        const CLASS = {textField: 'EditText', searchBox: 'EditText', spinButton: 'EditText', slider: 'SeekBar', colorWell: 'Spinner', comboBoxSelect: 'Spinner', date: 'Spinner', inputTime: 'Spinner',
          button: 'Button', popUpButton: 'Button', checkBox: 'CheckBox', radioButton: 'RadioButton', radioGroup: 'RadioGroup', switch: 'ToggleButton', toggleButton: 'ToggleButton', canvas: 'Image', image: 'Image',
          meter: 'ProgressBar', progressIndicator: 'ProgressBar', tabList: 'TabWidget', grid: 'GridView', table: 'GridView', list: 'ListView', listBox: 'ListView', descriptionList: 'ListView', staticText: 'TextView'};
        const ARIA = {alert: 'alert', alertdialog: 'alertDialog', article: 'article', banner: 'banner', button: 'button', cell: 'cell', checkbox: 'checkBox', columnheader: 'columnHeader', combobox: 'comboBoxSelect',
          complementary: 'complementary', contentinfo: 'contentInfo', dialog: 'dialog', feed: 'feed', figure: 'figure', form: 'form', grid: 'grid', gridcell: 'cell', group: 'group', heading: 'heading', img: 'image',
          image: 'image', link: 'link', list: 'list', listbox: 'listBox', listitem: 'listItem', log: 'log', main: 'main', menu: 'menu', menubar: 'menuBar', menuitem: 'menuItem', menuitemcheckbox: 'menuItemCheckBox',
          menuitemradio: 'menuItemRadio', meter: 'meter', navigation: 'navigation', none: '', presentation: '', option: 'listBoxOption', progressbar: 'progressIndicator', radio: 'radioButton', radiogroup: 'radioGroup',
          region: 'region', row: 'row', rowgroup: 'rowGroup', rowheader: 'rowHeader', search: 'search', searchbox: 'searchBox', separator: 'splitter', slider: 'slider', spinbutton: 'spinButton', status: 'status',
          switch: 'switch', tab: 'tab', table: 'table', tablist: 'tabList', tabpanel: 'tabPanel', textbox: 'textField', timer: 'timer', toolbar: 'toolbar', tooltip: 'tooltip', tree: 'tree', treeitem: 'treeItem'};
        const HTML = {article: 'article', aside: 'complementary', blockquote: 'blockquote', button: 'button', canvas: 'canvas', caption: 'caption', dd: 'definition', details: 'details', dialog: 'dialog', dl: 'descriptionList',
          dt: 'term', fieldset: 'group', figcaption: 'figcaption', figure: 'figure', h1: 'heading', h2: 'heading', h3: 'heading', h4: 'heading', h5: 'heading', h6: 'heading', hr: 'splitter', iframe: 'iframe', img: 'image',
          label: 'labelText', legend: 'legend', li: 'listItem', main: 'main', menu: 'list', meter: 'meter', nav: 'navigation', ol: 'list', option: 'listBoxOption', output: 'status', p: 'paragraph', pre: 'pre',
          progress: 'progressIndicator', summary: 'disclosureTriangle', table: 'table', tbody: 'rowGroup', td: 'cell', textarea: 'textField', tfoot: 'rowGroup', th: 'columnHeader', thead: 'rowGroup', time: 'time',
          tr: 'row', ul: 'list', video: 'video', audio: 'audio'};
        const INPUT = {button: 'button', submit: 'button', reset: 'button', image: 'button', file: 'button', checkbox: 'checkBox', radio: 'radioButton', range: 'slider', number: 'spinButton', search: 'searchBox', color: 'colorWell',
          date: 'date', month: 'date', week: 'date', 'datetime-local': 'date', time: 'inputTime'};
        const CONTROL = /^(button|checkBox|colorWell|comboBoxSelect|date|inputTime|disclosureTriangle|listBox|menuItem|menuItemCheckBox|menuItemRadio|popUpButton|radioButton|searchBox|slider|spinButton|switch|tab|textField|toggleButton|treeItem|link)$/;
        const CONTENT = /^(button|cell|checkBox|columnHeader|disclosureTriangle|heading|link|listBoxOption|menuItem|menuItemCheckBox|menuItemRadio|popUpButton|radioButton|rowHeader|switch|tab|toggleButton|tooltip|treeItem)$/;
        const CLOSED = /^(button|toggleButton|date|inputTime|colorWell|comboBoxSelect|textField|searchBox|spinButton|image|canvas|slider|meter|progressIndicator|splitter|video|audio)$/;  // nothing in them is told
        const FIELD = /^(textField|searchBox|spinButton)$/, PLAIN = /^(genericContainer|heading|paragraph)$/;
        const squeeze = s => s.replace(/[ \\t\\n\\r\\f]+/g, ' ');

        function role(e) {
          const n = e.localName;
          // A role such as slider would expose the password as a range value.
          if (n === 'input' && e.type === 'password') return 'textField';
          for (const r of (e.getAttribute('role') || '').toLowerCase().split(/\\s+/)) if (r in ARIA) {
            if (ARIA[r] === 'button' && e.hasAttribute('aria-pressed')) return 'toggleButton';
            if (ARIA[r] === 'button' && e.ariaHasPopup && e.ariaHasPopup !== 'false') return 'popUpButton';
            return ARIA[r];
          }
          if (n === 'a' || n === 'area') return e.hasAttribute('href') ? 'link' : '';
          if (n === 'input') return e.type === 'hidden' ? '' : INPUT[e.type] || 'textField';
          if (n === 'select') return e.multiple || e.size > 1 ? 'listBox' : 'comboBoxSelect';
          if (n === 'button') return e.hasAttribute('aria-pressed') ? 'toggleButton' : e.ariaHasPopup && e.ariaHasPopup !== 'false' ? 'popUpButton' : 'button';
          if (n === 'img') return e.getAttribute('alt') === '' ? '' : 'image';
          if (n === 'section' || n === 'form') return label(e) ? (n === 'form' ? 'form' : 'region') : '';
          if ((n === 'header' || n === 'footer') && !e.parentElement?.closest('article,aside,main,nav,section')) return n === 'header' ? 'banner' : 'contentInfo';
          if (e.isContentEditable && !e.parentElement?.isContentEditable) return 'textField';
          return HTML[n] || '';
        }
        // What names an element whatever is in it.
        function label(e) {
          const by = e.getAttribute('aria-labelledby');
          if (by) {
            const t = by.split(/\\s+/).map(i => e.getRootNode().getElementById?.(i)).filter(Boolean).map(l => l.getAttribute('aria-label') || l.textContent).join(' ');
            if (t.trim()) return squeeze(t).trim();
          }
          return squeeze(e.getAttribute('aria-label') || '').trim();
        }
        function named(e, r) {
          const own = label(e), n = e.localName;
          if (own) return own;
          let t = '';
          if (n === 'input' && /^(button|submit|reset)$/.test(e.type)) t = e.value || {submit: 'Submit', reset: 'Reset'}[e.type] || '';
          else if (n === 'img' || n === 'area' || n === 'input' && e.type === 'image') t = e.alt || '';
          else if (n === 'fieldset') t = e.querySelector('legend')?.textContent || '';
          else if (n === 'table') t = e.caption?.textContent || '';
          else if (n === 'svg') t = e.querySelector('title')?.textContent || '';
          if (!t && n !== 'form' && e.labels?.length) t = [...e.labels].map(l => l.textContent).join(' ');
          return squeeze(t).trim();
        }

        const cut = (b, c) => { const at = (v, lo, hi) => Math.min(Math.max(v, lo), hi); return [at(b[0], c[0], c[2]), at(b[1], c[1], c[3]), at(b[2], c[0], c[2]), at(b[3], c[1], c[3])]; };
        const both = (a, c) => { const r = [Math.max(a[0], c[0]), Math.max(a[1], c[1]), Math.min(a[2], c[2]), Math.min(a[3], c[3])]; return [r[0], r[1], Math.max(r[0], r[2]), Math.max(r[1], r[3])]; };
        const place = (r, o) => [r.left + o.x, r.top + o.y, r.right + o.x, r.bottom + o.y];
        const hasArea = b => b[2] > b[0] && b[3] > b[1];
        // The space between two of them is there once, also where one of the two brings its own.
        const words = kids => kids.reduce((t, k, i) => {
          const w = k.t || k.d || words(k.c || []);
          return t + (i && (k.first || kids[i - 1].last) && !/\\s$/.test(t) && !/^\\s/.test(w) ? ' ' : '') + (/ $/.test(t) ? w.replace(/^ /, '') : w);
        }, '');
        // White space alone between two inline elements: no node of its own, but a space in the words of what they are in.
        const spaced = n => { if (n.data.trim() || !n.data) return false; const r = n.ownerDocument.createRange(); r.selectNodeContents(n); return r.getClientRects().length > 0; };

        function text(n, o) {
          const p = n.parentElement || n.getRootNode().host, s = p && getComputedStyle(p);
          if (!s || s.visibility !== 'visible') return [];
          if (p.localName === 'details' && !p.hasAttribute('open')) return [];
          let t = /^(pre|break-spaces)/.test(s.whiteSpace) ? n.data : squeeze(n.data);
          if (!t.trim()) return [];
          const range = n.ownerDocument.createRange();
          range.selectNodeContents(n);
          if (!range.getClientRects().length) return [];
          if (s.textTransform === 'uppercase') t = t.toUpperCase();
          else if (s.textTransform === 'lowercase') t = t.toLowerCase();
          left--;
          return [{i: id(n), r: 'staticText', k: 'android.widget.TextView', t, b: cut(place(range.getBoundingClientRect(), o), o.clip)}];
        }
        // Even the fallback for a form that threw must get past controls named childNodes or shadowRoot.
        const childrenOf = Object.getOwnPropertyDescriptor(Node.prototype, 'childNodes').get;
        const shadowOf = Object.getOwnPropertyDescriptor(Element.prototype, 'shadowRoot').get;
        function inside(e, o) {
          const shadow = shadowOf.call(e), out = [];
          if (shadow) observe(shadow);
          let list = e.localName === 'slot' && e.assignedNodes().length ? e.assignedNodes() : childrenOf.call(shadow || e);
          // A closed details shows its first summary, and elements the page's CSS still draws. Its bare text is left out:
          // an older WebKit gives it boxes though nothing is drawn.
          if (e.localName === 'details' && !e.open) {
            const summary = [...list].find(n => n.localName === 'summary');
            list = [...list].filter(n => n === summary || n.nodeType === 1 && n.checkVisibility());
          }
          let gap = false;
          for (const n of list) {
            if (left <= 0) break;
            const at = out.length;
            if (n.nodeType === 3) out.push(...text(n, o));
            else if (n.nodeType === 1) out.push(...element(n, o));
            if (gap && out.length > at) { out[at].first = true; gap = false; }
            if (n.nodeType === 3 && out.length === at && spaced(n)) gap = true;
          }
          if (gap && out.length) out[out.length - 1].last = true;
          return out;
        }
        // A form's fields stand in the way of its own properties: with one named "title", form.title is that field.
        function element(e, o) {
          try {
            return told(e, o);
          } catch (x) {  // one element nobody can make sense of is not the end of the page
            return inside(e, o);
          }
        }
        function told(e, o) {
          const n = e.localName;
          if (/^(script|style|template|noscript|head|title|meta|link|source|track|datalist|optgroup)$/.test(n) || e.getAttribute('aria-hidden') === 'true' || e.inert) return [];
          const s = getComputedStyle(e);
          if (s.display === 'none' || s.display !== 'contents' && !e.checkVisibility()) return [];
          const r = role(e), svg = n === 'svg', own = e.getAttribute('id');
          if (svg && !r && !named(e)) return [];
          const b = place(e.getBoundingClientRect(), o), seenHere = s.visibility === 'visible';
          let inner = o;
          if (s.position === 'fixed') inner = {...o, clip: o.view};
          let shown = cut(b, inner.clip);
          const doc = e.ownerDocument, page = e === doc.scrollingElement || e === doc.documentElement || e === doc.body && doc.body.scrollHeight <= doc.documentElement.scrollHeight;
          if (!page && s.display !== 'contents' && (s.overflowX !== 'visible' || s.overflowY !== 'visible')) inner = {...inner, clip: both(b, inner.clip)};
          left--;

          const kind = r || (svg ? 'image' : 'genericContainer'), field = FIELD.test(kind);
          let kids = [];
          if (n === 'iframe') {
            let d = null;
            try { d = e.contentDocument; } catch (x) {}
            if (d?.documentElement && seenHere) {
              observe(d);
              const f = {x: b[0] + e.clientLeft, y: b[1] + e.clientTop}, box = both([f.x, f.y, f.x + e.clientWidth, f.y + e.clientHeight], inner.clip);
              kids = inside(d.documentElement, {...f, clip: box, view: box});
            }
          } else if (!CLOSED.test(kind) || kind === 'button' || kind === 'toggleButton') kids = inside(e, inner);
          if (!seenHere) return kids;

          const off = n !== 'form' && e.disabled === true || e.getAttribute('aria-disabled') === 'true' || n !== 'form' && e.matches(':disabled') || (n === 'option' || n === 'optgroup') && !!e.closest('select:disabled');  // in a disabled fieldset, but for what is in its first legend
          const control = CONTROL.test(kind);
          const focusable = !off && ((n === 'form' ? -1 : e.tabIndex) >= 0 || e.hasAttribute('tabindex') || e.isContentEditable && kind === 'textField');
          const pointed = s.cursor === 'pointer' && (!e.parentElement || getComputedStyle(e.parentElement).cursor !== 'pointer');
          const clickable = control || e.hasAttribute('onclick') || !page && pointed && n !== 'iframe';
          const [up, down, back, on] = page ? [0, 0, 0, 0] : [
            /auto|scroll/.test(s.overflowY) && e.scrollTop > 0, /auto|scroll/.test(s.overflowY) && e.scrollTop + e.clientHeight < e.scrollHeight - 1,
            /auto|scroll/.test(s.overflowX) && e.scrollLeft > 0, /auto|scroll/.test(s.overflowX) && e.scrollLeft + e.clientWidth < e.scrollWidth - 1];
          const block = !/^(inline|contents)/.test(s.display);
          if (!r && !svg && !own && !focusable && !clickable && !up && !down && !back && !on || page && !field) {
            if (block && kids.length) { kids[0].first = true; kids[kids.length - 1].last = true; }
            return kids;
          }

          // A display:contents wrapper or one with only positioned children can have no box of its own.
          // Give it the visible children's bounds before merging any text into it.
          if (!hasArea(shown)) {
            for (const {b: child} of kids) {
              if (!hasArea(child)) continue;
              shown = !hasArea(shown) ? child : [Math.min(shown[0], child[0]), Math.min(shown[1], child[1]),
                Math.max(shown[2], child[2]), Math.max(shown[3], child[3])];
            }
          }

          // ---- its name, value and hint
          const plain = kids.length > 0 && kids.every(k => k.r === 'staticText');
          let name = kind === 'genericContainer' || kind === 'paragraph' ? '' : named(e, kind), given = !!name, value = '', hint = '';
          if (!name && CONTENT.test(kind)) name = words(kids).trim();
          if (!name && kind !== 'genericContainer') name = squeeze(e.getAttribute('title') || '').trim();
          if (field) value = e.type === 'password' ? '\\u2022'.repeat(e.value.length) : e.isContentEditable ? e.innerText : e.value ?? '';
          else if (n === 'select' && kind === 'comboBoxSelect') value = e.selectedOptions[0]?.label || '';
          else if (kind === 'comboBoxSelect') value = squeeze(e.innerText || e.value || '').trim();
          else if (n === 'input' && /^(date|inputTime|colorWell|slider)$/.test(kind)) value = e.value;
          else if (n === 'input' && e.type === 'file') name = [name, [...e.files].map(f => f.name).join(', ')].filter(Boolean).join(', ');
          const range = /^(slider|spinButton|progressIndicator|meter)$/.test(kind) && [e.min ?? e.getAttribute('aria-valuemin') ?? 0, e.max ?? e.getAttribute('aria-valuemax') ?? (n === 'progress' ? 1 : 100),
            e.getAttribute('aria-valuenow') ?? (n === 'progress' && e.position < 0 ? '' : e.value ?? '')].map((v, i) => v === '' && i < 2 ? [0, 100][i] : parseFloat(v));
          if (range && !field && !value) value = e.getAttribute('aria-valuetext') || (isNaN(range[2]) ? '' : String(range[2]));
          const about = (e.getAttribute('aria-describedby') || '').split(/\\s+/).map(i => i && e.getRootNode().getElementById?.(i)?.textContent || '').join(' ').trim();
          const placeholder = e.placeholder || e.getAttribute('aria-placeholder') || '';
          const valued = field || kind === 'comboBoxSelect' || /^(date|inputTime|colorWell)$/.test(kind);
          hint = [valued ? name : '', placeholder !== name ? placeholder : '', squeeze(about)].filter(Boolean).join(' ');
          let t = valued ? value : range ? [value, name].filter(Boolean).join(', ') : name;

          // ---- whether what is in it is told apart from it
          const deep = k => k.some(c => c.f & 3 || /^(table|cell|row)$/.test(c.r) || deep(c.c || []));
          const whole = CLOSED.test(kind) || kind !== 'link' && kind !== 'tabPanel' && kind !== 'tabList' && kind !== 'iframe' &&
            (plain && !(focusable && given) || (kind === 'heading' || focusable) && !!t && !(focusable && given) && !deep(kids) || control && !deep(kids));
          if (whole) {
            if (!t && !valued) t = words(kids);
            kids = [];
          }
          if (!t && !kids.length && !control && !focusable && !clickable && !own && !/^(image|canvas|video|audio|iframe|progressIndicator|meter|splitter)$/.test(kind)) return [];
          if (kind === 'image' && !t && e.src) t = decodeURI(e.src.split(/[?#]/)[0].split('/').pop() || '').slice(0, 100);

          const checkable = /^(checkBox|radioButton|switch|toggleButton|menuItemCheckBox|menuItemRadio)$/.test(kind), open = e.getAttribute('aria-expanded') ?? (n === 'summary' && e.parentElement.localName === 'details' ? String(e.parentElement.open) : null);
          const active = e.getRootNode().activeElement === e && n !== 'iframe' && !e.shadowRoot?.activeElement;
          let f = 0;
          const flag = (bit, yes) => { if (yes) f |= bit; };
          flag(1, clickable); flag(2, focusable); flag(4, active); flag(8, checkable); flag(16, checkable && (e.checked ?? (e.getAttribute('aria-checked') || e.getAttribute('aria-pressed')) === 'true'));
          flag(32, off || field && (e.readOnly || e.getAttribute('aria-readonly') === 'true')); flag(64, field); flag(128, e.type === 'password'); flag(256, kind === 'heading');
          flag(512, e.getAttribute('aria-selected') === 'true' || n === 'option' && e.selected); flag(1024, up); flag(2048, down); flag(4096, back); flag(8192, on);
          flag(16384, n === 'textarea' || e.isContentEditable && field); flag(32768, open === 'true'); flag(65536, open === 'false'); flag(131072, kind === 'popUpButton' || kind === 'comboBoxSelect');
          flag(262144, e.getAttribute('aria-invalid') === 'true' || field && value !== '' && e.validity && !e.validity.valid);
          const level = kind === 'heading' && (e.getAttribute('aria-level') || (/^h[1-6]$/.test(n) ? n[1] : '2'));
          const node = {i: id(e), r: kind, k: PLAIN.test(kind) && plain ? 'android.widget.TextView' : kind === 'dialog' ? 'android.app.Dialog' : /^menuItem/.test(kind) ? 'android.view.MenuItem'
            : CLASS[kind] ? 'android.widget.' + CLASS[kind] : 'android.view.View', b: shown, f};
          if (kind === 'link') { if (t) node.d = t; node.u = String(e.href?.baseVal ?? e.href ?? '').replace(/^apksim-file:/, 'file:'); } else if (t || field) node.t = t;
          if (hint) node.h = hint;
          if (own) node.n = own;
          const said = e.getAttribute('aria-roledescription') || (level ? 'heading ' + level : kind === 'link' ? 'link' : '');
          if (said) node.w = said;
          if (field) {
            node.y = n === 'input' ? e.type : 'text';
            try { if (e.selectionStart != null) { node.s = e.selectionStart; node.e = e.selectionEnd; } } catch (x) {}
          }
          if (range && !isNaN(range[2])) node.v = range;
          if (kids.length) node.c = kids;
          if (block) node.first = node.last = true;
          return [node];
        }

        window.apksimTree = () => {
          const d = document.scrollingElement || document.documentElement, v = window.visualViewport;
          const view = [0, 0, Math.max(v.width, innerWidth), Math.max(v.height, innerHeight)];
          left = LIMIT;
          armed = true;
          observe(document);
          const o = {x: 0, y: 0, clip: view, view}, modal = [...document.querySelectorAll('dialog:modal')].pop();
          const c = !document.documentElement ? [] : modal ? element(modal, o) : inside(document.documentElement, o);
          let f = 2;
          if (scrollY > 0) f |= 1024;
          if (d && scrollY + v.height < d.scrollHeight - 1) f |= 2048;
          if (scrollX > 0) f |= 4096;
          if (d && scrollX + v.width < d.scrollWidth - 1) f |= 8192;
          // Count the strings actually sent to Java, after labels and their children have been merged.
          let remaining = 1024 * 1024;
          return JSON.stringify({i: id(document), r: 'rootWebArea', k: 'android.webkit.WebView', t: document.title, b: view, f, c}, (k, x) => {
            if (k === 'first' || k === 'last') return undefined;
            if (typeof x !== 'string' || k === 'k' || k === 'r' || k === 'y') return typeof x === 'number' && !Number.isInteger(x) ? +x.toFixed(2) : x;
            let end = Math.min(x.length, 65536, remaining);
            if (end < x.length) {
              if (k === 'n' || k === 'u') return undefined;  // a prefix is another id or address
              const last = x.charCodeAt(end - 1);
              if (last >= 0xd800 && last <= 0xdbff) end--;
            }
            remaining -= end;
            return x.slice(0, end);
          });
        };

        window.apksimAct = (i, what, w) => {
          let e = nodes.get(i)?.deref();
          if (!e?.isConnected) return '';
          const page = e.nodeType === 9;
          if (page) e = document.scrollingElement || document.documentElement;
          if (e.nodeType === 3) e = e.parentElement || e.getRootNode().host;
          if (what === 'show') e.scrollIntoView({block: 'nearest', inline: 'nearest', behavior: 'instant'});
          else if (what === 'scroll') (page ? window : e).scrollBy({left: w[0] * (page ? innerWidth : e.clientWidth) * 0.8, top: w[1] * (page ? visualViewport.height : e.clientHeight) * 0.8, behavior: 'instant'});
          else if (what === 'focus') e.focus();
          else if (what === 'blur') e.blur();
          else if (what === 'select') { e.focus(); e.setSelectionRange?.(w[0], w[1]); }
          else if (what === 'click') {
            if (e.tabIndex >= 0) e.focus();
            if (e.localName === 'select' && !e.multiple && e.size < 2) e.dispatchEvent(new CustomEvent('@KEY@-select', {bubbles: true, composed: true}));
            else e.click();
          } else if (what === 'text') {
            // As typed over all there was: the page hears beforeinput and input, and change as the field is left.
            e.focus();
            if (e.isContentEditable) e.ownerDocument.getSelection().selectAllChildren(e);
            else e.select();
            if (w) e.ownerDocument.execCommand('insertText', false, w);
            else e.ownerDocument.execCommand('delete');
          }
          return '';
        };
      })""".replace("@KEY@", KEY);

  /**
   * In a page from a file, for an app that allows no more: its scripts read no file and no content by fetch() or XMLHttpRequest. WebKit would let them (webview.m, `create`).
   * They hear what they hear of any request that fails: nothing answers that address.
   */
  static final String NO_READING = """
      (function () {
        if (self.origin !== 'file://' && self.origin !== 'apksim-file://' && location.protocol !== 'apksim-file:') return;  // PageTexts
        var refused = 'file:///apksim-refused', X = XMLHttpRequest.prototype, open = X.open, send = X.send, ask = self.fetch;
        var waits = new WeakSet();  // whose send() returns with the answer: WebKit does not throw where there is none
        function to(url) {
          try {
            return /^(file|content|apksim-file):$/.test(new URL(url, document.baseURI).protocol) ? refused : url;
          } catch (e) {
            return url;
          }
        }
        X.open = {open(method, url) {
          var all = Array.from(arguments);
          if (all.length > 1) all[1] = to(String(url));
          waits.delete(this);
          if (all[1] === refused && all.length > 2 && !all[2]) waits.add(this);
          return open.apply(this, all);
        }}.open;
        X.send = {send(body) {
          if (waits.has(this)) throw new DOMException("Failed to execute 'send' on 'XMLHttpRequest': Failed to load.", 'NetworkError');
          return send.apply(this, arguments);
        }}.send;
        self.fetch = {fetch(what) {
          return to(what instanceof Request ? what.url : String(what)) === refused ? ask.call(self, refused) : ask.apply(self, arguments);
        }}.fetch;
      })()""";

  /**
   * For a view that has some of the web left to PageHandled: WebKit hands no Blob, File or FormData over with such a request, only text and bytes.
   * So a page's fetch, XMLHttpRequest and sendBeacon have them read into bytes first, with the type they would have been sent as. Not what
   * a worker or an HTML form sends, nor by a synchronous XMLHttpRequest, nor a beacon while the page is going.
   */
  static final String BODIES = """
      (function () {
        var ask = self.fetch, R = Request, X = XMLHttpRequest.prototype, open = X.open, send = X.send, header = X.setRequestHeader, abort = X.abort;
        var beacon = navigator.sendBeacon, opened = new WeakMap();
        function kind(o) { return Object.prototype.toString.call(o).slice(8, -1); }  // also of another frame's
        function lost(body) { return /^(Blob|File|FormData)$/.test(kind(body)); }
        // What a beacon may have in all, by the Fetch standard: false tells its page to send it in another way.
        function tooMuch(body) {
          if (kind(body) !== 'FormData') return body.size > 65536;
          var all = 0;
          body.forEach(function (v, name) { all += 100 + name.length + (typeof v === 'string' ? new Blob([v]).size : v.size); });
          return all > 65536;
        }
        self.fetch = {fetch(what, init) {
          var own = init == null ? undefined : init.body, whole = own == null && kind(what) === 'Request' && !what.bodyUsed && !/^(GET|HEAD)$/.test(what.method);
          if (!lost(own) && !whole) return ask.apply(self, arguments);
          return (async function () {
            var r = new R(what, init), body = await r.arrayBuffer();
            return ask.call(self, r.url, {method: r.method, headers: r.headers, body: body.byteLength ? body : undefined, mode: r.mode === 'navigate' ? 'same-origin' : r.mode,
              credentials: r.credentials, cache: r.cache, redirect: r.redirect, referrer: r.referrer === 'about:client' ? undefined : r.referrer,
              referrerPolicy: r.referrerPolicy, integrity: r.integrity, keepalive: r.keepalive, signal: r.signal});
          })();
        }}.fetch;
        X.open = {open(method, url, later) {
          if (opened.get(this)?.aborted) delete this.readyState;
          opened.set(this, {later: arguments.length < 3 || !!later, typed: false});
          return open.apply(this, arguments);
        }}.open;
        X.setRequestHeader = {setRequestHeader(name) {
          var result = header.apply(this, arguments), o = opened.get(this);
          if (o && String(name).toLowerCase() === 'content-type') o.typed = true;
          return result;
        }}.setRequestHeader;
        X.abort = {abort() {
          var x = this, o = opened.get(x);
          if (o && o.aborted) return;
          if (!o || !o.sending) return abort.apply(x, arguments);
          // WebKit still sees an unsent request. Abort it before any handler can open a new one.
          var stopped = {aborted: true};
          opened.set(x, stopped);
          abort.apply(x, arguments);
          Object.defineProperty(x, 'readyState', {value: 4, configurable: true});
          x.dispatchEvent(new Event('readystatechange'));
          [x.upload, x].forEach(function (at) { ['abort', 'loadend'].forEach(function (e) { at.dispatchEvent(new ProgressEvent(e)); }); });
          if (opened.get(x) === stopped) Object.defineProperty(x, 'readyState', {value: 0, configurable: true});
        }}.abort;
        X.send = {send(body) {
          var x = this, o = opened.get(x);
          if (o && o.aborted) throw new DOMException('The request is not open.', 'InvalidStateError');
          if (!lost(body) || !o || !o.later) return send.apply(x, arguments);
          if (o.sending) throw new DOMException("Failed to execute 'send' on 'XMLHttpRequest': The object's state must be OPENED.", 'InvalidStateError');
          o.sending = true;
          var r = new Response(body), type = r.headers.get('content-type');
          r.arrayBuffer().then(function (bytes) {
            if (opened.get(x) !== o) return;
            o.sending = false;
            if (type && !o.typed) header.call(x, 'Content-Type', type);
            send.call(x, bytes);
          });
        }}.send;
        if (beacon) navigator.sendBeacon = {sendBeacon(url, body) {
          if (!lost(body)) return beacon.apply(navigator, arguments);
          if (tooMuch(body)) return false;
          var r = new Response(body), type = r.headers.get('content-type') || '';
          var simple = !type || /^(text\\/plain|application\\/x-www-form-urlencoded|multipart\\/form-data)/i.test(type);
          r.arrayBuffer().then(function (bytes) {
            return ask.call(self, url, {method: 'POST', body: bytes, headers: type ? {'Content-Type': type} : {}, mode: simple ? 'no-cors' : 'cors', credentials: 'include', keepalive: true});
          }).catch(function () {});
          return true;
        }}.sendBeacon;
      })()""";
}
