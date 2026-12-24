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
        for (const c of [Touch, TouchList, TouchEvent]) if (!(c.name in W)) define(W, c.name, {value: c, writable: true, configurable: true});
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
          const a = t.closest && t.closest('a[href]'), img = t.localName === 'img' && t.src;
          if (a) {
            const h = a.href;
            for (const [scheme, type] of [['tel:', 2], ['geo:0,0?q=', 3], ['mailto:', 4]]) if (h.startsWith(scheme)) return [type, decodeURIComponent(h.slice(scheme.length))];
            return img ? [8, t.src] : [7, h];
          }
          if (img) return [5, t.src];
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
        // The text field of the same form an input method's Next goes to (Chromium: NextFocusableElementForImeAndAutofill).
        function beside(e, step) {
          const all = e.form ? [...e.form.elements].filter(n => (kind(n) && n.tabIndex >= 0 && n.getClientRects().length) || n === e) : [];
          return all[all.indexOf(e) + step] || null;
        }
        function field() {
          const e = active(), t = kind(e);
          if (!t) return closed(e) ? {k: 'field', unknown: true} : {k: 'field'};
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
          return {k: 'field', i: id(e), t, m: e.inputMode || '', a: e.enterKeyHint || '', c: (e.getAttribute('autocapitalize') || '').toLowerCase(),
            off: (e.getAttribute('autocomplete') || (e.form && e.form.getAttribute('autocomplete')) || '').toLowerCase() === 'off', raw: e.getAttribute('autocorrect') === 'off',
            was: passwords.has(e), next: !!beside(e, 1), text: text.slice(0, LIMIT), s: Math.min(start, LIMIT), e: Math.min(end, LIMIT)};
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
          if (now === last && !((tapped || edited) && f.t)) return;
          last = now;
          post({...f, tap: !!tapped, user: navigator.userActivation.hasBeenActive});
        }
        window.apksimReport = report;
        let waiting = false;
        const later = () => { if (!waiting) { waiting = true; setTimeout(() => { waiting = false; now(); }, 0); } };
        const now = () => { if (document.hasFocus()) report(false); else last = ''; };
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
          const now = JSON.stringify({k: 'scroll', x: scrollX, y: scrollY, mx: Math.max(0, d.scrollWidth - visualViewport.width), my: Math.max(0, d.scrollHeight - visualViewport.height), n: sent});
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
   * In a page from a file, for an app that allows no more: its scripts read no file and no content by fetch() or XMLHttpRequest. WebKit would let them (webview.m, `create`).
   * They hear what they hear of any request that fails: nothing answers that address.
   */
  static final String NO_READING = """
      (function () {
        if (self.origin !== 'file://') return;
        var refused = 'file:///apksim-refused', X = XMLHttpRequest.prototype, open = X.open, send = X.send, ask = self.fetch;
        var waits = new WeakSet();  // whose send() returns with the answer: WebKit does not throw where there is none
        function to(url) {
          try {
            return /^(file|content):$/.test(new URL(url, document.baseURI).protocol) ? refused : url;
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
}
