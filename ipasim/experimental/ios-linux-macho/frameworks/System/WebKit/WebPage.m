// One page of the engine under one WKWebView: loads and their delegate calls in the documented order, the observable properties, the back-forward
// list, scripts and their messages, dialogs, windows, pictures. What the engine only assumes about a frame is never told as the main frame or with
// an origin (webengine/README.md, "Frames").
#import "WebEngine_Private.h"
#import "CGPrivate.h"

@interface APXWebTrust : NSObject <NSURLSessionTaskDelegate>
@property (nonatomic, weak) APXWebPage *page;
@end
@implementation APXWebTrust
- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completion {
  ApxOnMain(^{
    APXWebPage *page = self.page;
    if (page) [page challenge:challenge completion:completion];
    else completion(NSURLSessionAuthChallengePerformDefaultHandling, nil);
  });
}
@end

// Where the pictures are shown, and what a finger touches or a keyboard types into.
@interface APXWebSurface : UIView <UIKeyInput>
@property (nonatomic, weak) APXWebPage *page;
@property (nonatomic) BOOL editing;
@property (nonatomic) UIKeyboardType keyboardType;
@property (nonatomic, getter=isSecureTextEntry) BOOL secureTextEntry;
@end

@interface UIScrollView (ApxWebCore)
- (void)_apxWheel:(CGPoint)delta;
- (BOOL)_apxRevealRect:(CGRect)rect;
@end

static NSString *const clientWorld = @"apx/client";
static NSString *name_of(WKContentWorld *world) {
  if (world == WKContentWorld.defaultClientWorld) return clientWorld;
  return world == WKContentWorld.pageWorld || !world ? @"" : [@"app/" stringByAppendingString:world.name ?: @""];
}
static WKContentWorld *world_of(NSString *name) {
  if ([name isEqual:clientWorld]) return WKContentWorld.defaultClientWorld;
  return name.length > 4 && [name hasPrefix:@"app/"] ? [WKContentWorld worldWithName:[name substringFromIndex:4]] : WKContentWorld.pageWorld;
}
// Nothing is allowed twice: a handler that is called again is a mistake of the app, as WebKit says itself.
static void (^once(NSString *what, void (^done)(id)))(id) {
  __block BOOL called = NO;
  return ^(id answer) {
    if (called) [NSException raise:NSInternalInconsistencyException format:@"Completion handler passed to %@ was called more than once", what];
    called = YES;
    done(answer);
  };
}

static id only_nil(void) {  // NSNull is a value of its own here
  static id none;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ none = [NSObject new]; });
  return none;
}

typedef NS_ENUM(int, ApxWebTold) { ApxWebNothing, ApxWebProvisional, ApxWebHere };

@implementation APXWebPage {
  APXWebEngine *_engine;
  CGSize _size;
  CGFloat _scale;
  APXWebTrust *_trust;                 // under self
  NSMutableDictionary<NSString *, id> *_answers;  // address to the last NSURLResponse or NSError of it; under self
  WKNavigation *_expected;             // of a load that the app asked for and the engine has not begun
  NSURLRequest *_expectedRequest;
  WKNavigationType _expectedType;
  WKNavigation *_navigation;           // of the main frame, now
  ApxWebTold _told;
  BOOL _failed, _ends;                 // _ends: the page is asked for its title before the delegate hears of the end
  uint32_t _flags;                     // of the last STATE
  NSMutableArray<NSArray *> *_later;  // messages that wait for that
  WKNavigationAction *_windowAction;   // the one that a window is opened for
  NSString *_provisional;              // the address of the load that has begun
  BOOL _script, _closed, _reads, _busy;
  BOOL _isReading;                     // _expected waits for the stream of its body, and the engine has not heard of it
  _Atomic uint32_t _bodies;            // counts what ends such a wait
  BOOL _asked;                         // the app has loaded something, or a script has had its empty page
  BOOL _has;                           // a page is there, or was
  NSMutableArray *_waiting;            // what is to be done after that page
  BOOL _dragging, _edgeSwiped;
  CGPoint _dragStart, _dragPoint, _scrollOffset;
  NSUInteger _pendingFilters;
  CGFloat _viewportZoom;
  NSString *_viewportMeta;
  BOOL _viewportKnown, _viewportHasContent;
  UIEdgeInsets _safeArea;
}
- (instancetype)initWithView:(WKWebView *)view {
  if ((self = [super init])) {
    _view = view;
    _script = YES;
    _viewportZoom = 1.0;
    _safeArea = view.safeAreaInsets;
    _answers = [NSMutableDictionary dictionary];
    [self delegateChanged];
    APXWebSurface *s = [APXWebSurface new];
    s.page = self;
    _surface = s;
    [view.configuration.userContentController._apxPages addObject:self];
  }
  return self;
}
- (void)dealloc { [self _apxSetBusy:NO]; }
- (void)_apxSetBusy:(BOOL)busy {
  if (busy == _busy) return;
  _busy = busy;
  apx_drawing(busy ? 1 : -1);
}
- (void)delegateChanged {
  APXWebTrust *t = [APXWebTrust new];
  t.page = self;
  @synchronized(self) { _trust = t; }
}
- (id<NSURLSessionTaskDelegate>)trust { @synchronized(self) { return _trust; } }

// ---- The engine's view ----
- (void)_apxOpen {
  if (_closed) return;
  WKWebView *view = _view;
  if (_number && _engine.runs) return;
  WKWebViewConfiguration *c = view.configuration;
  APXWebPage *opener = c._apxOpener;
  c._apxOpener = nil;
  _engine = [APXWebEngine engineOf:c.websiteDataStore schemes:c._apxSchemes];
  _number = [_engine addPage:self];
  _reads = NO;
  ApxWebOut o = apxweb_begin(APXWEB_OPEN, _number, 0);
  apxweb_put_u32(&o, opener && opener->_engine == _engine ? opener->_number : 0);
  [_engine send:o];
  [self changed];
  [self backgroundChanged];
  _safeArea = view.safeAreaInsets;
  if (fabs([self _apxEffectiveZoom] - 1.0) > 1e-4) [self zoomChanged];
  [self scriptsChanged];
  [self filtersChanged];
  [self handlersChanged];
  _size = CGSizeMake(-1, -1);
  [self resize];
}
- (void)close {
  _closed = YES;  // nothing opens it again: what waited for the empty page is told that there is none
  [self _apxSetBusy:NO];
  NSArray *then = _waiting;
  _waiting = nil;
  for (void (^next)(void) in then) next();
  if (_number) {
    [_engine send:apxweb_begin(APXWEB_CLOSE, _number, 0)];
    [_engine removePage:_number];
  }
  _number = 0;
}
- (void)_apxSend:(unsigned)op with:(void (^)(ApxWebOut *))fields {
  if (_closed) return;
  [self _apxOpen];
  ApxWebOut o = apxweb_begin(op, _number, 0);
  if (fields) fields(&o);
  if (o.n - 4 > APXWEB_LIMIT) { apx_gap("WKWebView: more than 16 MB at once for a page"); free(o.p); return; }
  [_engine send:o];
}
- (void)resize {
  WKWebView *view = _view;
  CGSize size = view.bounds.size;
  CGFloat scale = UIScreen.mainScreen.scale;
  _surface.frame = (CGRect){_surface.frame.origin, size};
  if (!_number || (CGSizeEqualToSize(size, _size) && scale == _scale)) return;
  _size = size;
  _scale = scale;
  [_engine size:size scale:scale of:_number];
  if (_viewportKnown) [self _apxUpdateViewport:_viewportMeta hasContent:_viewportHasContent];
}
- (void)changed {
  if (!_number) return;
  WKWebView *view = _view;
  WKWebViewConfiguration *c = view.configuration;
  NSString *agent = view.customUserAgent, *name = c.applicationNameForUserAgent;
  if (!agent.length && name.length) agent = [NSString stringWithFormat:@"%@ %@", APXWebPhoneAgent(), name];
  [self _apxSend:APXWEB_SETTINGS with:^(ApxWebOut *o) {
    apxweb_put_u32(o, (self->_script && c.preferences.javaScriptEnabled ? APXWEB_SETTING_SCRIPT : 0) |
                          (c.preferences.javaScriptCanOpenWindowsAutomatically ? APXWEB_SETTING_WINDOWS : 0) |
                          (c.mediaTypesRequiringUserActionForPlayback == WKAudiovisualMediaTypeNone ? APXWEB_SETTING_MEDIA : 0) |
                          (c.preferences.allowFileAccessFromFileURLs ? APXWEB_SETTING_FILE_ACCESS : 0) |
                          (c.allowUniversalAccessFromFileURLs ? APXWEB_SETTING_UNIVERSAL_ACCESS : 0));
    APXWebPutString(o, agent);
    apxweb_put_f64(o, c.preferences.minimumFontSize);
  }];
}
- (CGFloat)_apxEffectiveZoom {
  CGFloat s = _view.scrollView ? _view.scrollView.zoomScale : 1.0;
  CGFloat vp = _viewportZoom > 0 ? _viewportZoom : 1.0;
  CGFloat zoom = _view.pageZoom * (isfinite(s) && s > 0 ? s : 1.0) * vp;
  return isfinite(zoom) && zoom > 0 ? zoom : 1.0;
}
- (void)zoomChanged {
  if (!_number) return;
  CGFloat zoom = [self _apxEffectiveZoom];
  if (!isfinite(zoom) || zoom <= 0.05 || zoom >= 20) return;
  [self _apxSend:APXWEB_ZOOM with:^(ApxWebOut *o) { apxweb_put_f64(o, zoom); }];
}
- (void)backgroundChanged {
  WKWebView *view = _view;
  UIColor *color = view.backgroundColor ?: view.underPageBackgroundColor ?: UIColor.whiteColor;
  CGFloat r = 1, g = 1, b = 1, a = 1;
  if (![color getRed:&r green:&g blue:&b alpha:&a]) {
    CGFloat w = 1;
    if ([color getWhite:&w alpha:&a]) r = g = b = w;
  }
  if (view.opaque) a = 1;
  else if (a < 0.001) r = g = b = a = 0;
  r = fmin(1, fmax(0, r)); g = fmin(1, fmax(0, g)); b = fmin(1, fmax(0, b)); a = fmin(1, fmax(0, a));
  _surface.opaque = (a >= 0.999);
  _surface.backgroundColor = a < 0.999 ? UIColor.clearColor : color;
  if (!_number) return;
  [self _apxSend:APXWEB_BACKGROUND with:^(ApxWebOut *o) {
    apxweb_put_f64(o, r); apxweb_put_f64(o, g); apxweb_put_f64(o, b); apxweb_put_f64(o, a);
  }];
}
static NSString *sanitize_media_type(NSString *raw) {
  if (!raw.length) return @"";
  NSString *trimmed = [[raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
  NSMutableString *out = [NSMutableString string];
  for (NSUInteger i = 0; i < trimmed.length && out.length < 32; i++) {
    unichar c = [trimmed characterAtIndex:i];
    if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-') [out appendFormat:@"%c", (char)c];
    else return @"";
  }
  return out;
}
static NSString *media_type_script(NSString *initial) {
  return [NSString stringWithFormat:
      @"(() => {\n"
       "  const key = Symbol.for('apksim.mediaType');\n"
       "  const realMM = window.matchMedia ? window.matchMedia.bind(window) : null;\n"
       "  let current = '%@';\n"
       "  const orig = new WeakMap();\n"
       "  const lists = new Set();\n"
       "  const rewrite = (q, t) => !t ? q : q.split(',').map(part => {\n"
       "    const m = part.match(/^(\\s*)(not\\s+|only\\s+)?([a-z][a-z0-9-]*)(\\s+and\\b.*|\\s*)$/i);\n"
       "    if (!m) return part;\n"
       "    const pre = m[1], mod = (m[2] || '').trim().toLowerCase(), ty = m[3].toLowerCase(), rest = m[4];\n"
       "    if (ty === 'all') return part;\n"
       "    if (ty === t) return pre + (mod ? mod + ' ' : '') + 'screen' + rest;\n"
       "    if (ty === 'screen') return pre + (mod === 'not' ? 'all' : 'not all');\n"
       "    return part;\n"
       "  }).join(',');\n"
       "  const applyMedia = list => {\n"
       "    if (!list) return;\n"
       "    if (!orig.has(list)) orig.set(list, list.mediaText);\n"
       "    const next = rewrite(orig.get(list), current);\n"
       "    if (list.mediaText !== next) list.mediaText = next;\n"
       "  };\n"
       "  const walk = rules => {\n"
       "    for (const r of rules) {\n"
       "      if (r.type === 4 && r.media) applyMedia(r.media);\n"
       "      if (r.cssRules) try { walk(r.cssRules); } catch (e) {}\n"
       "    }\n"
       "  };\n"
       "  const applySheets = () => {\n"
       "    for (const el of document.querySelectorAll('link[rel~=\"stylesheet\"][media], style[media]')) {\n"
       "      if (!orig.has(el)) orig.set(el, el.getAttribute('media') || '');\n"
       "      const next = rewrite(orig.get(el), current);\n"
       "      if (el.getAttribute('media') !== next) el.setAttribute('media', next);\n"
       "    }\n"
       "    for (const s of document.styleSheets) {\n"
       "      try {\n"
       "        if (s.media && s.media.mediaText) applyMedia(s.media);\n"
       "        if (s.cssRules) walk(s.cssRules);\n"
       "      } catch (e) {}\n"
       "    }\n"
       "  };\n"
       "  if (realMM) {\n"
       "    window.matchMedia = q => {\n"
       "      const raw = String(q);\n"
       "      let inner = realMM(rewrite(raw, current));\n"
       "      const listeners = new Set();\n"
       "      const rec = { raw, matches: inner.matches, listeners, onchange: null, proxy: null, inner: null };\n"
       "      const fire = now => {\n"
       "        if (now === rec.matches) return;\n"
       "        rec.matches = now;\n"
       "        const ev = { type: 'change', media: rec.raw, matches: now, target: rec.proxy };\n"
       "        if (rec.onchange) rec.onchange(ev);\n"
       "        for (const fn of listeners) fn(ev);\n"
       "      };\n"
       "      const onNative = () => fire(rec.inner.matches);\n"
       "      const rebind = () => {\n"
       "        if (rec.inner && rec.inner.removeEventListener) rec.inner.removeEventListener('change', onNative);\n"
       "        rec.inner = realMM(rewrite(raw, current));\n"
       "        if (rec.inner && rec.inner.addEventListener) rec.inner.addEventListener('change', onNative);\n"
       "        return rec.inner;\n"
       "      };\n"
       "      rebind();\n"
       "      const proxy = {\n"
       "        get media() { return raw; },\n"
       "        get matches() { return rec.inner.matches; },\n"
       "        get onchange() { return rec.onchange; },\n"
       "        set onchange(f) { rec.onchange = f; },\n"
       "        addEventListener(type, fn) { if (type === 'change' && fn) listeners.add(fn); },\n"
       "        removeEventListener(type, fn) { if (type === 'change') listeners.delete(fn); },\n"
       "        addListener(fn) { if (fn) listeners.add(fn); },\n"
       "        removeListener(fn) { listeners.delete(fn); },\n"
       "        dispatchEvent(ev) { if (rec.onchange) rec.onchange(ev); for (const fn of listeners) fn(ev); return true; }\n"
       "      };\n"
       "      rec.proxy = proxy;\n"
       "      rec.rebind = () => fire(rebind().matches);\n"
       "      lists.add(rec);\n"
       "      return proxy;\n"
       "    };\n"
       "  }\n"
       "  const update = t => {\n"
       "    current = t || '';\n"
       "    if (document.readyState !== 'loading') applySheets();\n"
       "    if (realMM) for (const rec of lists) rec.rebind();\n"
       "  };\n"
       "  Object.defineProperty(window, key, { value: update, configurable: true });\n"
       "  if (current) {\n"
       "    if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', applySheets, { once: true });\n"
       "    else applySheets();\n"
       "  }\n"
       "})()",
      initial ?: @""];
}
static NSString *safe_area_script(UIEdgeInsets i) {
  double t = isfinite(i.top) && i.top > 0 ? i.top : 0, r = isfinite(i.right) && i.right > 0 ? i.right : 0,
         b = isfinite(i.bottom) && i.bottom > 0 ? i.bottom : 0, l = isfinite(i.left) && i.left > 0 ? i.left : 0;
  return [NSString stringWithFormat:
      @"(() => {\n"
       "  const top = %.2f, right = %.2f, bottom = %.2f, left = %.2f;\n"
       "  const apply = () => {\n"
       "    const r = document.documentElement;\n"
       "    if (!r) return;\n"
       "    r.style.setProperty('--safe-area-inset-top', top + 'px');\n"
       "    r.style.setProperty('--safe-area-inset-right', right + 'px');\n"
       "    r.style.setProperty('--safe-area-inset-bottom', bottom + 'px');\n"
       "    r.style.setProperty('--safe-area-inset-left', left + 'px');\n"
       "    if (!top && !right && !bottom && !left) return;\n"
       "    const rx = /env\\(\\s*safe-area-inset-(top|right|bottom|left)(\\s*,[^)]*)?\\)/gi;\n"
       "    const sub = s => s.replace(rx, 'var(--safe-area-inset-$1$2)');\n"
       "    const walk = rules => {\n"
       "      for (const rule of rules) {\n"
       "        if (rule.style && rule.style.cssText && rule.style.cssText.indexOf('safe-area-inset-') !== -1) {\n"
       "          for (let k = 0; k < rule.style.length; k++) {\n"
       "            const p = rule.style[k], v = rule.style.getPropertyValue(p);\n"
       "            if (v && v.indexOf('safe-area-inset-') !== -1)\n"
       "              rule.style.setProperty(p, sub(v), rule.style.getPropertyPriority(p));\n"
       "          }\n"
       "        }\n"
       "        if (rule.cssRules) try { walk(rule.cssRules); } catch (e) {}\n"
       "      }\n"
       "    };\n"
       "    for (const sheet of document.styleSheets) { try { if (sheet.cssRules) walk(sheet.cssRules); } catch (e) {} }\n"
       "    for (const el of document.querySelectorAll('[style*=\"safe-area-inset-\"]')) {\n"
       "      const t = el.getAttribute('style');\n"
       "      if (t && t.indexOf('safe-area-inset-') !== -1) el.setAttribute('style', sub(t));\n"
       "    }\n"
       "  };\n"
       "  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', apply, { once: true });\n"
       "  else apply();\n"
       "})()",
      t, r, b, l];
}
- (void)safeAreaChanged {
  UIEdgeInsets now = _view.safeAreaInsets;
  if (UIEdgeInsetsEqualToEdgeInsets(now, _safeArea)) return;
  _safeArea = now;
  if (!_number) return;
  [self scriptsChanged];
  if (_has && _engine.runs && !_waiting)
    [self _apxEvaluate:safe_area_script(_safeArea) arguments:nil frame:nil world:WKContentWorld.defaultClientWorld completion:nil];
}
- (void)mediaTypeChanged {
  if (!_number) return;
  [self scriptsChanged];
  if (_has && _engine.runs && !_waiting) {
    NSString *t = sanitize_media_type(_view.mediaType);
    NSString *call = [NSString stringWithFormat:@"(() => { const f = window[Symbol.for('apksim.mediaType')]; if (f) f('%@'); })()", t];
    [self _apxEvaluate:call arguments:nil frame:nil world:WKContentWorld.pageWorld completion:nil];
  }
}
- (void)_apxUpdateViewport:(NSString *)meta hasContent:(BOOL)hasContent {
  _viewportKnown = YES;
  _viewportMeta = [meta copy];
  _viewportHasContent = hasContent;
  CGFloat w = _view.bounds.size.width;
  CGFloat target = 1.0;
  if (w > 0 && hasContent) {
    if (!meta) {
      target = w < 980.0 ? w / 980.0 : 1.0;
    } else {
      CGFloat wScale = 0, iScale = 0;
      NSCharacterSet *sep = [NSCharacterSet characterSetWithCharactersInString:@",;"];
      for (NSString *raw in [meta componentsSeparatedByCharactersInSet:sep]) {
        NSArray<NSString *> *kv = [raw componentsSeparatedByString:@"="];
        if (kv.count != 2) continue;
        NSString *k = [[kv[0] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
        NSString *v = [[kv[1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] lowercaseString];
        if ([k isEqual:@"width"]) {
          if ([v isEqual:@"device-width"]) wScale = 1.0;
          else {
            double n = v.doubleValue;
            if (isfinite(n) && n > 0) wScale = w / n;
          }
        } else if ([k isEqual:@"initial-scale"]) {
          double s = v.doubleValue;
          if (isfinite(s) && s > 0) iScale = s;
        }
      }
      if (iScale > 0) target = iScale;
      else if (wScale > 0) target = wScale;
      target = fmin(5.0, fmax(0.1, target));
    }
  }
  if (fabs(target - _viewportZoom) > 1e-4) {
    _viewportZoom = target;
    [self zoomChanged];
  }
}
- (void)handlersChanged {
  if (!_number) return;
  NSMutableArray *list = [NSMutableArray array];
  for (NSArray *h in _view.configuration.userContentController._apxAllHandlers) [list addObjectsFromArray:@[h[0], name_of(h[1]), [h[2] boolValue] ? @"reply" : @""]];
  [self _apxSend:APXWEB_HANDLERS with:^(ApxWebOut *o) { APXWebPutList(o, list); }];
}
// What a phone's pages find and this engine tells otherwise.
static NSString *const phone = @"(() => { const say = (of, name, value) => Object.defineProperty(of, name, {get: () => value, configurable: true, enumerable: true}), n = Navigator.prototype;\n"
    "say(n, 'platform', 'iPhone'); say(n, 'maxTouchPoints', 5); say(n, 'vendor', 'Apple Computer, Inc.'); delete n.serviceWorker })()";
- (void)_apxScript:(NSString *)source world:(NSString *)world flags:(uint32_t)flags {
  [self _apxSend:APXWEB_SCRIPT with:^(ApxWebOut *o) { APXWebPutString(o, world); apxweb_put_u32(o, flags); APXWebPutString(o, source); }];
}
- (void)scriptsChanged {
  if (!_number) return;
  [self _apxSend:APXWEB_SCRIPTS_CLEAR with:nil];
  [self _apxScript:phone world:@"" flags:APXWEB_SCRIPT_ALL_FRAMES];
  [self _apxScript:media_type_script(sanitize_media_type(_view.mediaType)) world:@"" flags:APXWEB_SCRIPT_ALL_FRAMES];
  [self _apxScript:safe_area_script(_safeArea) world:clientWorld flags:APXWEB_SCRIPT_AT_END | APXWEB_SCRIPT_ALL_FRAMES];
  for (WKUserScript *s in _view.configuration.userContentController.userScripts)
    [self _apxScript:s.source world:name_of(s._apxWorld)
               flags:(s.injectionTime == WKUserScriptInjectionTimeAtDocumentEnd ? APXWEB_SCRIPT_AT_END : 0) | (s.forMainFrameOnly ? 0 : APXWEB_SCRIPT_ALL_FRAMES)];
}
- (void)filtersChanged {
  if (!_number) return;
  [self _apxSend:APXWEB_FILTERS_CLEAR with:nil];
  uint32_t page = _number;
  for (WKContentRuleList *list in _view.configuration.userContentController._apxRuleLists) {
    if (!list._apxText.length) continue;
    NSString *ident = list.identifier ?: @"", *text = list._apxText;
    _pendingFilters++;
    [_engine ask:^(uint64_t q) {
      ApxWebOut o = apxweb_begin(APXWEB_FILTER, page, q);
      APXWebPutString(&o, ident);
      APXWebPutString(&o, text);
      return o;
    } page:page answer:^(ApxWebIn *in) {
      (void)in;
      if (self->_pendingFilters > 0) self->_pendingFilters--;
    }];
  }
}

// ---- Loads that the app asks for ----
// A new view has an empty page for scripts. The engine has none before the first load, so it gets one, of which nobody hears.
- (BOOL)blanks { return _waiting != nil; }
- (void)_apxWithPage:(void (^)(void))then {
  if (_waiting) { [_waiting addObject:then]; return; }
  if (_asked) { then(); return; }
  _asked = YES;
  _waiting = [NSMutableArray arrayWithObject:then];
  [self _apxSend:APXWEB_LOAD_DATA with:^(ApxWebOut *o) { for (NSString *s in @[@"", @"text/html", @"utf-8", @"about:blank"]) APXWebPutString(o, s); }];
}
- (void)_apxLoad:(void (^)(void))load {
  if (_waiting) { [_waiting addObject:load]; return; }
  if (_pendingFilters > 0 && _engine.runs)
    [_engine waitUntil:^{ return (BOOL)(self->_pendingFilters == 0 || !self->_engine.runs); } seconds:2];
  _asked = YES;
  load();
}
- (void)_apxBlank:(int)op number:(uint64_t)number in:(ApxWebIn *)in {
  if (op == APXWEB_POLICY) { [self _apxDecide:number yes:YES page:0]; return; }
  if (op == APXWEB_FRAME) { [self _apxPicture]; return; }
  if (op != APXWEB_ENDED && (op != APXWEB_LOAD_STATE || apxweb_u32(in) != APXWEB_LOAD_FINISHED)) return;
  NSArray *then = _waiting;
  _waiting = nil;
  _has = op != APXWEB_ENDED;
  if (op == APXWEB_ENDED) [self _apxEnded];
  for (void (^next)(void) in then) next();
}
- (WKNavigation *)_apxExpect:(NSURLRequest *)request type:(WKNavigationType)type {
  [self _apxOpen];
  [self _apxSetBusy:YES];
  _bodies++, _isReading = NO;
  _expectedRequest = request;
  _expectedType = type;
  WKWebView *view = _view;
  view.URL = request.URL;
  view.loading = YES;
  view.estimatedProgress = 0.1;
  return _expected = [WKNavigation new];
}
- (WKNavigation *)load:(NSURLRequest *)request reads:(NSURL *)folder {
  WKNavigation *n = [self _apxExpect:request type:WKNavigationTypeOther];
  NSInputStream *stream = request.HTTPBody ? nil : request.HTTPBodyStream;
  if (!stream) {
    [self _apxLoad:^{ [self _apxAsk:request reads:folder]; }];
    return n;
  }
  // The engine takes the body whole: it is read first, and off the main thread, which may be the one that fills the stream. A load that is
  // stopped, or gives way to another, reads no further.
  uint32_t turn = _bodies;
  _isReading = YES;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSMutableData *body = [NSMutableData data];
    size_t room = 1 << 16;
    uint8_t *piece = malloc(room);
    NSInteger got = 0;
    [stream open];
    while (self->_bodies == turn && body.length <= APXWEB_WHOLE && (got = [stream read:piece maxLength:room]) > 0) [body appendBytes:piece length:got];
    NSError *error = got < 0 ? stream.streamError ?: APXWebError(NSURLErrorDomain, NSURLErrorRequestBodyStreamExhausted, @"request body stream exhausted", request.URL) : nil;
    [stream close];
    free(piece);
    ApxOnMain(^{
      if (self->_bodies != turn) return;  // it was stopped, or another load came
      self->_isReading = NO;
      if (error) {
        [self _apxNever:error];
        return;
      }
      NSMutableURLRequest *whole = [request mutableCopy];
      whole.HTTPBody = body;
      [self _apxLoad:^{ [self _apxAsk:whole reads:folder]; }];
    });
  });
  return n;
}
// A load that fails before the engine is asked, with the calls of one that it begins.
- (void)_apxNever:(NSError *)error {
  WKNavigation *n = _expected;
  _expected = nil;
  _expectedRequest = nil;
  if (_told != ApxWebNothing) [self _apxStopped];
  _navigation = n;
  ApxOnMain(^{
    if (self->_navigation != n || self->_expected) return;
    self->_told = ApxWebProvisional;
    WKWebView *view = self->_view;
    if ([view.navigationDelegate respondsToSelector:@selector(webView:didStartProvisionalNavigation:)]) [view.navigationDelegate webView:view didStartProvisionalNavigation:n];
    [self _apxFail:error];
  });
}
- (void)_apxSetReads:(NSString *)path {
  if (path.length) {
    _reads = YES;
    [self _apxSend:APXWEB_READS with:^(ApxWebOut *o) { APXWebPutString(o, path); }];
  } else if (_reads) {
    _reads = NO;
    [self _apxSend:APXWEB_READS with:^(ApxWebOut *o) { APXWebPutString(o, @""); }];
  }
}
// Longer than anyone means it: the load fails, so that the app hears of it.
- (BOOL)_apxTooLarge:(NSData *)data for:(NSURL *)url {
  if (data.length <= APXWEB_WHOLE) return NO;
  apx_gap("WKWebView: loading a page or sending a body of more than 256 MB");
  [self _apxNever:APXWebError(NSURLErrorDomain, NSURLErrorDataLengthExceedsMaximum, @"resource exceeds maximum size", url)];
  return YES;
}
- (void)_apxAsk:(NSURLRequest *)request reads:(NSURL *)folder {
  NSURL *url = request.URL;
  if (url.isFileURL) {
    NSString *path = [_engine folder:(folder ?: url.URLByDeletingLastPathComponent).path of:url.path];
    BOOL there = path && [NSFileManager.defaultManager isReadableFileAtPath:url.path];
    if (!there) {  // the engine shows an empty page for these, and a device tells what is wrong
      [self _apxNever:APXWebError(NSURLErrorDomain, path ? NSURLErrorFileDoesNotExist : NSURLErrorNoPermissionsToReadFile, path ? @"The requested URL was not found on this server." : @"You do not have permission to access the requested resource.", url)];
      return;
    }
    [self _apxSetReads:path];
  } else [self _apxSetReads:nil];
  NSData *body = request.HTTPBody;
  if ([self _apxTooLarge:body for:url]) return;
  if (body.length > APXWEB_PART) [self _apxOpen];  // for its number
  uint64_t kept = body.length > APXWEB_PART ? [_engine keep:body of:_number] : 0;
  [self _apxSend:APXWEB_LOAD with:^(ApxWebOut *o) {
    APXWebPutString(o, request.HTTPMethod ?: @"GET");
    APXWebPutString(o, url ? url.absoluteString : @"about:blank");
    NSMutableArray *headers = [NSMutableArray array];
    [request.allHTTPHeaderFields enumerateKeysAndObjectsUsingBlock:^(NSString *name, NSString *value, BOOL *stop) { [headers addObjectsFromArray:@[name, value]]; }];
    APXWebPutList(o, headers);
    apxweb_put_bytes(o, body.bytes, kept ? 0 : body.length);
    apxweb_put_u64(o, kept);
  }];
}
- (WKNavigation *)load:(NSData *)data type:(NSString *)type encoding:(NSString *)encoding base:(NSURL *)base {
  WKNavigation *n = [self _apxExpect:[NSURLRequest requestWithURL:base] type:WKNavigationTypeOther];
  [self _apxLoad:^{ [self _apxAsk:data type:type encoding:encoding base:base]; }];
  return n;
}
- (void)_apxAsk:(NSData *)data type:(NSString *)type encoding:(NSString *)encoding base:(NSURL *)base {
  if ([self _apxTooLarge:data for:base]) return;
  NSString *path = base.isFileURL ? [_engine folder:base.hasDirectoryPath ? base.path : base.URLByDeletingLastPathComponent.path of:base.path] : nil;
  [self _apxSetReads:path];
  NSUInteger at = 0;
  for (; data.length - at > APXWEB_PART; at += APXWEB_PART) [self _apxSend:APXWEB_PIECE with:^(ApxWebOut *o) { apxweb_put_bytes(o, (const char *)data.bytes + at, APXWEB_PART); }];
  [self _apxSend:APXWEB_LOAD_DATA with:^(ApxWebOut *o) {
    apxweb_put_bytes(o, (const char *)data.bytes + at, data.length - at);
    APXWebPutString(o, type); APXWebPutString(o, encoding); APXWebPutString(o, base.absoluteString);
  }];
}
- (WKNavigation *)go:(WKBackForwardListItem *)item {
  WKBackForwardList *list = _view.backForwardList;
  NSUInteger at = [list.items indexOfObjectIdenticalTo:item];
  if (at == NSNotFound || !_number) return nil;
  int32_t steps = (int32_t)((NSInteger)at - list.index);
  if (!steps) return [self reload:NO];
  WKNavigation *n = [self _apxExpect:[NSURLRequest requestWithURL:item.URL] type:WKNavigationTypeBackForward];
  [self _apxSend:APXWEB_GO with:^(ApxWebOut *o) { apxweb_put_u32(o, (uint32_t)steps); }];
  return n;
}
- (WKNavigation *)reload:(BOOL)fromOrigin {
  if (!_number || !_view.URL) return nil;
  WKNavigation *n = [self _apxExpect:[NSURLRequest requestWithURL:_view.URL] type:WKNavigationTypeReload];
  [self _apxSend:APXWEB_RELOAD with:^(ApxWebOut *o) { apxweb_put_u32(o, fromOrigin); }];
  return n;
}
- (void)stop {
  if (!_number) return;
  if (_expected) {  // the engine may not have heard of it: there is no start to report an end of
    _bodies++, _isReading = NO;
    _expected = nil;
    _expectedRequest = nil;
    [self _apxIdle];
  }
  [self _apxSend:APXWEB_STOP with:nil];
}

// ---- What the engine tells ----
- (void)answered:(NSURLResponse *)response error:(NSError *)error url:(NSString *)url {
  @synchronized(self) {
    if (_answers.count > 200) [_answers removeAllObjects];  // only what is asked about in a moment matters
    _answers[url] = response ?: error;
  }
}
- (id)_apxAnswerOf:(NSString *)url { @synchronized(self) { return _answers[url]; } }
// Ends the wait for the title, if there is one, and what has waited for it goes on in its order.
- (void)_apxGoOn {
  if (!_ends) return;
  _ends = NO;
  [self _apxFinished];
  while (!_ends && _later.count) {
    NSArray *next = _later.firstObject;
    [_later removeObjectAtIndex:0];
    NSData *fields = next[2];
    ApxWebIn in = {fields.bytes, (const uint8_t *)fields.bytes + fields.length, false};
    [self said:[next[0] intValue] number:[next[1] unsignedLongLongValue] in:&in];
  }
}
- (void)said:(int)op number:(uint64_t)number in:(ApxWebIn *)in {
  if (_waiting) { [self _apxBlank:op number:number in:in]; return; }
  if (_ends) {
    uint32_t kind = 0;
    if (op == APXWEB_POLICY) memcpy(&kind, in->at, 4);
    // Then the page's process does not answer before this is
    if (op == APXWEB_DIALOG || op == APXWEB_ENDED || kind == APXWEB_POLICY_OPEN || _later.count >= 256) [self _apxGoOn];
    else if (op != APXWEB_FRAME) {
      NSData *fields = [NSData dataWithBytes:in->at length:(size_t)(in->end - in->at)];
      if (!_later) _later = [NSMutableArray array];
      [_later addObject:@[@(op), @(number), fields]];
      return;
    }
  }
  switch (op) {
    case APXWEB_STATE: [self _apxState:in]; break;
    case APXWEB_LOAD_STATE: { uint32_t what = apxweb_u32(in); [self _apxLoad:what url:APXWebString(in)]; break; }
    case APXWEB_FAILED: [self _apxFailed:in]; break;
    case APXWEB_POLICY: [self _apxPolicy:number in:in]; break;
    case APXWEB_MESSAGE: [self _apxMessage:number in:in]; break;
    case APXWEB_DIALOG: [self _apxDialog:number in:in]; break;
    case APXWEB_TOUCH_UNUSED: [self _apxTouchUnused:in]; break;
    case APXWEB_EDITING: [self _apxEditing:in]; break;
    case APXWEB_FRAME: [self _apxPicture]; break;
    case APXWEB_CLOSED: if ([_view.UIDelegate respondsToSelector:@selector(webViewDidClose:)]) [_view.UIDelegate webViewDidClose:_view]; break;
    case APXWEB_ENDED: [self _apxEnded]; break;
  }
}
- (void)_apxSetURL:(NSString *)text {
  NSURL *url = text.length ? [NSURL URLWithString:text] : nil;
  if (url && ![url isEqual:_view.URL]) _view.URL = url;
}
- (void)_apxState:(ApxWebIn *)in {
  WKWebView *view = _view;
  NSString *url = APXWebString(in), *title = APXWebString(in);
  double progress = apxweb_f64(in);
  _flags = apxweb_u32(in);
  if (!_expected) [self _apxSetURL:url];
  if (![title isEqual:view.title ?: @""]) view.title = title;
  // The end of a load is told with its delegate call, after the title
  if (_flags & 1 && !_expected) {
    if (!view.loading) view.loading = YES;
    if (progress != view.estimatedProgress) view.estimatedProgress = progress;
  }
  BOOL back = (_flags & 2) != 0, forward = (_flags & 4) != 0;
  if (view.canGoBack != back) view.canGoBack = back;
  if (view.canGoForward != forward) view.canGoForward = forward;
  if (!(_flags & 1) && _told == ApxWebNothing && !_expected && view.loading) [self _apxIdle];
  WKBackForwardListItem *now = view.backForwardList.currentItem;
  if (_told == ApxWebNothing && now && ![now.URL.absoluteString isEqual:url]) [self _apxList:nil];  // another place in the page
}
- (void)_apxIdle {
  WKWebView *view = _view;
  if (view.loading) view.loading = NO;
}
// Its list as ours: what stays keeps its object, as apps compare them.
- (void)_apxList:(void (^)(void))done {
  [_engine ask:^(uint64_t n) { return apxweb_begin(APXWEB_HISTORY, self->_number, n); } page:_number answer:^(ApxWebIn *in) {
    if (in) {
      WKBackForwardList *list = self->_view.backForwardList;
      uint32_t index = apxweb_u32(in), count = apxweb_u32(in) / 3;
      NSMutableArray *items = [NSMutableArray array];
      for (uint32_t i = 0; i < count; i++) {
        NSString *first = APXWebString(in), *address = APXWebString(in), *title = APXWebString(in);
        WKBackForwardListItem *old = i < list.items.count ? list.items[i] : nil;
        NSURL *url = [NSURL URLWithString:address] ?: [NSURL URLWithString:@"about:blank"];
        if (![old.URL isEqual:url]) {
          old = [WKBackForwardListItem new];
          old.URL = url;
          old.initialURL = [NSURL URLWithString:first] ?: url;
        }
        old.title = title;
        [items addObject:old];
      }
      [list.items setArray:items];
      list.index = index < items.count ? (NSInteger)index : -1;
    }
    if (done) done();
  }];
}
- (void)_apxLoad:(uint32_t)what url:(NSString *)url {
  WKWebView *view = _view;
  id<WKNavigationDelegate> d = view.navigationDelegate;
  switch (what) {
    case APXWEB_LOAD_STARTED:
      if (_told != ApxWebNothing && !_failed) [self _apxStopped];
      _navigation = (_isReading ? nil : _expected) ?: [WKNavigation new];
      if (!_isReading) _expected = nil, _expectedRequest = nil;  // else it is the page's own, and the app's comes later
      _told = ApxWebProvisional;
      _failed = NO;
      _provisional = url;
      [self _apxSetURL:url];
      if (!view.loading) view.loading = YES;
      if ([d respondsToSelector:@selector(webView:didStartProvisionalNavigation:)]) [d webView:view didStartProvisionalNavigation:_navigation];
      break;
    case APXWEB_LOAD_REDIRECTED:
      _provisional = url;
      [self _apxSetURL:url];
      if ([d respondsToSelector:@selector(webView:didReceiveServerRedirectForProvisionalNavigation:)]) [d webView:view didReceiveServerRedirectForProvisionalNavigation:_navigation];
      break;
    case APXWEB_LOAD_COMMITTED: {
      if (_told == ApxWebNothing) break;
      _told = ApxWebHere;
      _has = YES;
      _scrollOffset = CGPointZero;
      _dragging = NO;
      _viewportKnown = NO;
      _viewportMeta = nil;
      _viewportHasContent = NO;
      if (fabs(_viewportZoom - 1.0) > 1e-4) {
        _viewportZoom = 1.0;
        [self zoomChanged];
      }
      if ([view.scrollView isKindOfClass:APXWebScrollView.class]) [(APXWebScrollView *)view.scrollView _apxSyncOffset:CGPointZero];
      _surface.frame = (CGRect){CGPointZero, view.bounds.size};
      if (![[NSURL URLWithString:url].scheme.lowercaseString isEqual:@"file"]) [self _apxSetReads:nil];
      [self _apxSetURL:url];
      WKNavigation *n = _navigation;
      // The list knows the page when the delegate hears of it. The engine's own process answers that, which waits for nothing.
      __block BOOL known = NO;
      [self _apxList:^{ known = YES; }];
      [_engine waitUntil:^{ return known; }];
      if ([d respondsToSelector:@selector(webView:didCommitNavigation:)]) [d webView:view didCommitNavigation:n];
      break;
    }
    case APXWEB_LOAD_FINISHED: {
      if (_failed || _told == ApxWebNothing) {
        _failed = NO;
        _told = ApxWebNothing;
        if (!_expected) [self _apxIdle];
        break;
      }
      // The title may come after the end, and apps read it there
      _ends = YES;
      uint32_t page = _number;
      WKNavigation *n = _navigation;
      [self _apxList:nil];
      [_engine ask:^(uint64_t q) {
        ApxWebOut o = apxweb_begin(APXWEB_EVAL, page, q);
        APXWebPutString(&o, clientWorld); apxweb_put_u64(&o, 0);
        APXWebPutString(&o, @"[document.title, document.scrollingElement ? document.scrollingElement.scrollWidth : 0, document.scrollingElement ? document.scrollingElement.scrollHeight : 0, (() => { const m = document.querySelector('meta[name=\"viewport\" i]'); return m ? (m.getAttribute('content') || '') : null; })(), Boolean(document.body && document.body.childNodes.length)]");
        APXWebPutString(&o, @""); apxweb_put_u8(&o, APXWEB_UNDEFINED);
        return o;
      } page:page answer:^(ApxWebIn *in) {
        if (!self->_ends || self->_navigation != n) return;
        if (in && apxweb_u32(in) == APXWEB_RESULT_VALUE) {
          id raw = APXWebValue(in);
          if ([raw isKindOfClass:NSArray.class] && [raw count] >= 3) {
            NSString *title = raw[0];
            if ([title isKindOfClass:NSString.class] && ![title isEqual:self->_view.title ?: @""]) self->_view.title = title;
            if ([raw count] >= 5) {
              NSString *meta = [raw[3] isKindOfClass:NSString.class] ? raw[3] : nil;
              BOOL hasContent = [raw[4] isKindOfClass:NSNumber.class] && [raw[4] boolValue];
              [self _apxUpdateViewport:meta hasContent:hasContent];
            }
            if ([raw[1] isKindOfClass:NSNumber.class] && [raw[2] isKindOfClass:NSNumber.class]) {
              CGFloat z = [self _apxEffectiveZoom];
              [self _apxUpdateContentSize:CGSizeMake([raw[1] doubleValue] * z, [raw[2] doubleValue] * z)];
            }
          }
        }
        [self _apxGoOn];
      }];
      break;
    }
  }
}
- (void)_apxFinished {
  WKWebView *view = _view;
  WKNavigation *n = _navigation;
  _told = ApxWebNothing;
  view.backForwardList.currentItem.title = view.title;
  if (!_expected) {
    view.estimatedProgress = 1;
    [self _apxIdle];
  }
  if ([view.navigationDelegate respondsToSelector:@selector(webView:didFinishNavigation:)]) [view.navigationDelegate webView:view didFinishNavigation:n];
  if (!_expected && _told == ApxWebNothing && _busy && _number && _engine.runs) {
    uint32_t page = _number;
    [_engine ask:^(uint64_t q) { return apxweb_begin(APXWEB_FENCE, page, q); } page:page answer:^(ApxWebIn *in) {
      if (!self->_expected && self->_told == ApxWebNothing) [self _apxSetBusy:NO];
    }];
  } else if (!_expected && _told == ApxWebNothing) {
    [self _apxSetBusy:NO];
  }
}
- (void)_apxFail:(NSError *)error {
  WKWebView *view = _view;
  id<WKNavigationDelegate> d = view.navigationDelegate;
  ApxWebTold told = _told;
  WKNavigation *n = _navigation;
  if (told == ApxWebNothing) { if (!_expected) [self _apxSetBusy:NO]; return; }  // the delegate has not heard of a start
  if (!_has && !_expected) _asked = NO;
  _told = ApxWebNothing;
  if (!_expected) { [self _apxIdle]; [self _apxSetBusy:NO]; }
  // A handler of the app hears first that it can stop, and the address is that of the page which stays
  if (error.code == NSURLErrorCancelled && _provisional) [_engine stop:_provisional of:_number];
  if (told == ApxWebProvisional && !_expected) view.URL = view.backForwardList.currentItem.URL;
  apx_log([@"WKWebView: " stringByAppendingString:error.localizedDescription ?: @"failed"].UTF8String);
  if (told == ApxWebProvisional && [d respondsToSelector:@selector(webView:didFailProvisionalNavigation:withError:)]) [d webView:view didFailProvisionalNavigation:n withError:error];
  if (told == ApxWebHere && [d respondsToSelector:@selector(webView:didFailNavigation:withError:)]) [d webView:view didFailNavigation:n withError:error];
}
- (void)_apxStopped { [self _apxFail:APXWebError(NSURLErrorDomain, NSURLErrorCancelled, @"cancelled", _view.URL)]; }
- (void)_apxFailed:(ApxWebIn *)in {
  NSString *url = APXWebString(in);
  int32_t code = (int32_t)apxweb_u32(in);
  NSString *text = APXWebString(in);
  if (code == 101 && ![@[@"http", @"https", @"file"] containsObject:[NSURL URLWithString:url].scheme.lowercaseString ?: @""]) code = NSURLErrorUnsupportedURL, text = @"unsupported URL";  // another app's scheme
  NSError *known = [self _apxAnswerOf:url];  // with what the network found out, a server's certificate for one
  NSError *error = [known isKindOfClass:NSError.class] && (known.code == code || (code == NSURLErrorUnknown && ![known.domain isEqual:NSURLErrorDomain])) ? known  // an app's handler has errors of its own
      : APXWebError(code >= 100 && code < 200 ? @"WebKitErrorDomain" : NSURLErrorDomain, code, code == NSURLErrorCancelled ? @"cancelled" : text, [NSURL URLWithString:url]);
  if (_told == ApxWebNothing && _expected && !_isReading) {  // an address that it does not even begin with
    WKNavigation *n = _expected;
    _expected = nil;
    _expectedRequest = nil;
    if (code == NSURLErrorCancelled || code == 102) { [self _apxIdle]; return; }
    _navigation = n;
    _told = ApxWebProvisional;
    id<WKNavigationDelegate> d = _view.navigationDelegate;
    if ([d respondsToSelector:@selector(webView:didStartProvisionalNavigation:)]) [d webView:_view didStartProvisionalNavigation:n];
  }
  _failed = YES;
  [self _apxFail:error];
}
- (void)_apxEnded {
  WKWebView *view = _view;
  _told = ApxWebNothing;
  _failed = NO;
  _bodies++, _isReading = NO;
  _expected = nil;
  _expectedRequest = nil;
  [self _apxIdle];
  [self _apxSetBusy:NO];
  APXWebSurface *s = (APXWebSurface *)_surface;
  if (s.editing) { s.editing = NO; if (s.isFirstResponder) [s resignFirstResponder]; }
  view.title = @"";
  if ([view.navigationDelegate respondsToSelector:@selector(webViewWebContentProcessDidTerminate:)]) [view.navigationDelegate webViewWebContentProcessDidTerminate:view];
}
// The whole program: for this view the same as the end of its page. The next load starts another one.
- (void)engineEnded:(BOOL)asked {
  _number = 0;
  _engine = nil;
  _asked = _has = _reads = _dragging = NO;
  [self _apxSetBusy:NO];
  NSArray *then = _waiting;
  _waiting = nil;
  for (void (^next)(void) in then) ApxOnMain(next);
  [_later removeAllObjects];
  _ends = NO;
  [_view.backForwardList.items removeAllObjects];
  _view.backForwardList.index = -1;
  if (_view.canGoBack) _view.canGoBack = NO;
  if (_view.canGoForward) _view.canGoForward = NO;
  if (!asked) [self _apxEnded];
}

// ---- Decisions ----
- (WKFrameInfo *)_apxFrame:(uint64_t)frame main:(BOOL)main url:(NSString *)url origin:(NSString *)origin {
  WKFrameInfo *f = [WKFrameInfo new];
  f._apxFrame = main ? 0 : frame ?: UINT64_MAX;
  f.mainFrame = main;
  f.webView = _view;
  f.securityOrigin = [WKSecurityOrigin _apxOriginOf:origin ?: @""];
  f.request = [NSURLRequest requestWithURL:[NSURL URLWithString:url ?: @""] ?: [NSURL URLWithString:@"about:blank"]];
  return f;
}
- (WKFrameInfo *)_apxUnknownFrame { return [self _apxFrame:0 main:NO url:@"about:blank" origin:@""]; }
- (void)_apxDecide:(uint64_t)number yes:(BOOL)yes page:(uint32_t)page {
  if (!_number) return;
  ApxWebOut o = apxweb_begin(APXWEB_DECIDE, 0, number);
  apxweb_put_u32(&o, yes);
  apxweb_put_u32(&o, page);
  [_engine send:o];
}
- (void)_apxPolicy:(uint64_t)number in:(ApxWebIn *)in {
  WKWebView *view = _view;
  uint32_t kind = apxweb_u32(in), type = apxweb_u32(in), flags = apxweb_u32(in);
  NSString *method = APXWebString(in), *url = APXWebString(in);
  uint64_t source = apxweb_u64(in);
  NSString *source_url = APXWebString(in);
  uint64_t target = apxweb_u64(in);
  NSString *target_url = APXWebString(in);
  uint32_t status = apxweb_u32(in);
  NSString *mime = APXWebString(in);
  BOOL main = (flags & APXWEB_POLICY_TARGET_MAIN) != 0, sure = !(flags & APXWEB_POLICY_ASSUMED);
  id<WKNavigationDelegate> d = view.navigationDelegate;
  if (kind == APXWEB_POLICY_RESPONSE) {
    WKNavigationResponse *r = [WKNavigationResponse new];
    r.forMainFrame = main;
    r.canShowMIMEType = (flags & APXWEB_POLICY_SHOWS) != 0;
    NSURLResponse *known = [self _apxAnswerOf:url];
    NSURL *address = [NSURL URLWithString:url];
    r.response = [known isKindOfClass:NSURLResponse.class] ? known
        : status ? [[NSHTTPURLResponse alloc] initWithURL:address statusCode:status HTTPVersion:@"HTTP/1.1" headerFields:mime.length ? @{@"Content-Type": mime} : @{}]
                 : [[NSURLResponse alloc] initWithURL:address MIMEType:mime expectedContentLength:-1 textEncodingName:nil];
    void (^decided)(id) = once(@"-webView:decidePolicyForNavigationResponse:decisionHandler:", ^(NSNumber *policy) {
      if (policy.integerValue == WKNavigationResponsePolicyDownload) {
        [self _apxDecide:number yes:NO page:0];
        NSURLRequest *req = [NSURLRequest requestWithURL:r.response.URL ?: address];
        WKDownload *dl = [[WKDownload alloc] _initApxWithRequest:req webView:view frame:[view _apxWebFrame]];
        if ([d respondsToSelector:@selector(webView:navigationResponse:didBecomeDownload:)])
          [d webView:view navigationResponse:r didBecomeDownload:dl];
        [dl _apxStart];
        return;
      }
      [self _apxDecide:number yes:policy.integerValue == WKNavigationResponsePolicyAllow page:0];
    });
    if ([d respondsToSelector:@selector(webView:decidePolicyForNavigationResponse:decisionHandler:)])
      [d webView:view decidePolicyForNavigationResponse:r decisionHandler:^(WKNavigationResponsePolicy p) { decided(@(p)); }];
    else decided(@(r.canShowMIMEType ? WKNavigationResponsePolicyAllow : WKNavigationResponsePolicyCancel));
    return;
  }
  WKNavigationAction *a = [WKNavigationAction new];
  a.navigationType = type < 5 ? (WKNavigationType)type : WKNavigationTypeOther;
  a.sourceFrame = sure && flags & APXWEB_POLICY_SOURCE ? [self _apxFrame:source main:source == target && main url:source_url origin:source_url] : [self _apxUnknownFrame];
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url] ?: [NSURL URLWithString:@"about:blank"]];
  request.HTTPMethod = method;
  a.request = request;
  // The app's own load: with the request that it gave, and from no frame but the main one
  if (kind == APXWEB_POLICY_NAVIGATION && main && sure && _expectedRequest && !_isReading && (_expectedType == a.navigationType || a.navigationType == WKNavigationTypeOther)) {
    a.navigationType = _expectedType;
    if ([_expectedRequest.URL.absoluteString isEqual:url]) a.request = _expectedRequest;
    a.sourceFrame = [self _apxFrame:0 main:YES url:view.URL.absoluteString origin:view.URL.absoluteString];
  }
  if (kind == APXWEB_POLICY_NAVIGATION)  // "nil if this is a new window navigation" and only then
    a.targetFrame = main ? [self _apxFrame:0 main:YES url:target_url origin:target_url] : flags & APXWEB_POLICY_TARGET && sure ? [self _apxFrame:target main:NO url:target_url origin:target_url] : [self _apxUnknownFrame];
  if (kind == APXWEB_POLICY_OPEN) {
    if (_windowAction && [_windowAction.request.URL isEqual:a.request.URL]) a = _windowAction;
    _windowAction = nil;
    [self _apxWindow:number action:a];
    return;
  }
  void (^decided)(id, WKWebpagePreferences *) = ^(NSNumber *policy, WKWebpagePreferences *p) {
    BOOL download = policy.integerValue == WKNavigationActionPolicyDownload;
    BOOL yes = policy.integerValue == WKNavigationActionPolicyAllow;
    if (yes && kind == APXWEB_POLICY_WINDOW) self->_windowAction = a;
    BOOL script = p ? p.allowsContentJavaScript : view.configuration.defaultWebpagePreferences.allowsContentJavaScript;
    if (yes && main && script != self->_script) { self->_script = script; [self changed]; }
    if (!yes && main && self->_expected && !self->_isReading && self->_told == ApxWebNothing) {
      self->_expected = nil;
      self->_expectedRequest = nil;
      if (!self->_has) self->_asked = NO;
      [self _apxIdle];
      [self _apxSetBusy:NO];
      if (view.backForwardList.currentItem) view.URL = view.backForwardList.currentItem.URL;
    }
    [self _apxDecide:number yes:yes page:0];
    if (download) {
      WKDownload *dl = [[WKDownload alloc] _initApxWithRequest:a.request webView:view frame:a.sourceFrame];
      if ([d respondsToSelector:@selector(webView:navigationAction:didBecomeDownload:)])
        [d webView:view navigationAction:a didBecomeDownload:dl];
      [dl _apxStart];
    }
  };
  if ([d respondsToSelector:@selector(webView:decidePolicyForNavigationAction:preferences:decisionHandler:)]) {
    WKWebpagePreferences *p = [WKWebpagePreferences new], *from = view.configuration.defaultWebpagePreferences;
    p.allowsContentJavaScript = from.allowsContentJavaScript;
    p.preferredContentMode = from.preferredContentMode;
    __block WKWebpagePreferences *with = nil;
    void (^answer)(id) = once(@"-webView:decidePolicyForNavigationAction:preferences:decisionHandler:", ^(NSNumber *policy) { decided(policy, with); });
    [d webView:view decidePolicyForNavigationAction:a preferences:p decisionHandler:^(WKNavigationActionPolicy policy, WKWebpagePreferences *chosen) { with = chosen; answer(@(policy)); }];
  } else if ([d respondsToSelector:@selector(webView:decidePolicyForNavigationAction:decisionHandler:)]) {
    void (^answer)(id) = once(@"-webView:decidePolicyForNavigationAction:decisionHandler:", ^(NSNumber *policy) { decided(policy, nil); });
    [d webView:view decidePolicyForNavigationAction:a decisionHandler:^(WKNavigationActionPolicy policy) { answer(@(policy)); }];
  } else decided(@(WKNavigationActionPolicyAllow), nil);
}
- (void)_apxWindow:(uint64_t)number action:(WKNavigationAction *)action {
  WKWebView *view = _view, *made = nil;
  if ([view.UIDelegate respondsToSelector:@selector(webView:createWebViewWithConfiguration:forNavigationAction:windowFeatures:)]) {
    WKWebViewConfiguration *c = [view.configuration copy];
    c._apxOpener = self;
    made = [view.UIDelegate webView:view createWebViewWithConfiguration:c forNavigationAction:action windowFeatures:[WKWindowFeatures new]];
    if (made && made.configuration._apxOpener != self)
      [NSException raise:NSInternalInconsistencyException format:@"Returned WKWebView was not created with the given configuration."];
  }
  if (made) [made._apxPage _apxOpen];
  [self _apxDecide:number yes:made != nil page:made ? made._apxPage.number : 0];
}
- (void)challenge:(NSURLAuthenticationChallenge *)challenge completion:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))completion {
  WKWebView *view = _view;
  id<WKNavigationDelegate> d = view.navigationDelegate;
  if ([d respondsToSelector:@selector(webView:didReceiveAuthenticationChallenge:completionHandler:)]) [d webView:view didReceiveAuthenticationChallenge:challenge completionHandler:completion];
  else completion(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}

// ---- Scripts ----
static NSError *script_error(ApxWebIn *in, uint32_t kind, BOOL frame) {
  if (kind == APXWEB_RESULT_GONE)
    return frame ? APXWebError(WKErrorDomain, WKErrorJavaScriptInvalidFrameTarget, @"JavaScript execution targeted an invalid frame", nil)
                 : APXWebError(WKErrorDomain, WKErrorWebContentProcessTerminated, @"The Web Content process was terminated", nil);
  if (kind == APXWEB_RESULT_UNSUPPORTED) return APXWebError(WKErrorDomain, WKErrorJavaScriptResultTypeIsUnsupported, @"JavaScript execution returned a result of an unsupported type", nil);
  NSMutableDictionary *info = [@{NSLocalizedDescriptionKey: @"A JavaScript exception occurred"} mutableCopy];
  info[@"WKJavaScriptExceptionMessage"] = APXWebString(in);  // UNDOCUMENTED: the keys that a device's error prints
  info[@"WKJavaScriptExceptionLineNumber"] = @(apxweb_u32(in));
  info[@"WKJavaScriptExceptionColumnNumber"] = @(apxweb_u32(in));
  NSString *where = APXWebString(in);
  if (where.length) info[@"WKJavaScriptExceptionSourceURL"] = [NSURL URLWithString:where];
  return [NSError errorWithDomain:WKErrorDomain code:WKErrorJavaScriptExceptionOccurred userInfo:info];
}
- (void)evaluate:(NSString *)script arguments:(NSDictionary *)arguments frame:(WKFrameInfo *)frame world:(WKContentWorld *)world completion:(void (^)(id, NSError *))completion {
  [self _apxOpen];
  if (!_view || (frame && (frame.webView != _view || frame._apxFrame == UINT64_MAX))) {
    if (completion) ApxOnMain(^{ completion(nil, script_error(NULL, APXWEB_RESULT_GONE, frame != nil)); });
    return;
  }
  [self _apxWithPage:^{ [self _apxEvaluate:script arguments:arguments frame:frame world:world completion:completion]; }];
}
- (void)_apxEvaluate:(NSString *)script arguments:(NSDictionary *)arguments frame:(WKFrameInfo *)frame world:(WKContentWorld *)world completion:(void (^)(id, NSError *))completion {
  uint32_t page = _number;
  if (_closed || !_engine.runs) {
    if (completion) ApxOnMain(^{ completion(nil, script_error(NULL, APXWEB_RESULT_GONE, NO)); });
    return;
  }
  ApxWebOut encoded = {0};
  BOOL fine = APXWebPutValue(&encoded, arguments);
  if (!fine) {
    free(encoded.p);
    if (completion) ApxOnMain(^{ completion(nil, APXWebError(WKErrorDomain, WKErrorJavaScriptExceptionOccurred, @"An argument has a type that JavaScript has no form for", nil)); });
    return;
  }
  NSData *argBytes = [NSData dataWithBytesNoCopy:encoded.p length:encoded.n freeWhenDone:YES];
  [_engine ask:^(uint64_t n) {
    ApxWebOut o = apxweb_begin(APXWEB_EVAL, page, n);
    APXWebPutString(&o, name_of(world)); apxweb_put_u64(&o, frame._apxFrame); APXWebPutString(&o, script); APXWebPutString(&o, @"");
    apxweb_put(&o, argBytes.bytes, argBytes.length);
    return o;
  } page:page answer:^(ApxWebIn *in) {
    if (!completion) return;
    uint32_t kind = in ? apxweb_u32(in) : APXWEB_RESULT_GONE;
    if (kind == APXWEB_RESULT_VALUE) { completion(APXWebValue(in), nil); return; }
    if (in) apxweb_check_value(in, 0);  // over it
    completion(nil, script_error(in, kind, frame._apxFrame != 0));
  }];
}
// As a script would write it: UIWebView's scripts give a text.
static NSString *text_of(id value) {
  if (!value || value == NSNull.null) return @"";
  if ([value isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return [value boolValue] ? @"true" : @"false";
  if ([value isKindOfClass:NSArray.class]) {
    NSMutableArray *parts = [NSMutableArray array];
    for (id v in value) [parts addObject:text_of(v)];
    return [parts componentsJoinedByString:@","];
  }
  return [value isKindOfClass:NSDictionary.class] ? @"[object Object]" : [value description];
}
- (NSString *)stringOf:(NSString *)script {
  if (_closed) return nil;
  __block BOOL done = NO;
  __block NSString *text = nil;
  [self evaluate:script arguments:nil frame:nil world:WKContentWorld.pageWorld completion:^(id value, NSError *error) { done = YES; text = error ? nil : text_of(value); }];
  if (_engine.runs) [_engine waitUntil:^{ return done; }];
  return text;
}
- (void)_apxMessage:(uint64_t)number in:(ApxWebIn *)in {
  WKWebView *view = _view;
  NSString *name = APXWebString(in);
  WKContentWorld *world = world_of(APXWebString(in));
  uint64_t frame = apxweb_u64(in);
  BOOL main = apxweb_u32(in) != 0;
  NSString *url = APXWebString(in), *origin = APXWebString(in);
  WKUserContentController *controller = view.configuration.userContentController;
  BOOL replies = NO;
  id handler = [controller _apxHandler:name world:world replies:&replies];
  WKScriptMessage *m = [WKScriptMessage new];
  m.body = APXWebValue(in) ?: NSNull.null;
  m.name = name;
  m.webView = view;
  m.world = world;
  m.frameInfo = [self _apxFrame:frame main:main url:url origin:origin];
  if (!number) {
    if (handler && !replies) [handler userContentController:controller didReceiveScriptMessage:m];
    return;
  }
  void (^reply)(id, NSString *) = ^(id value, NSString *error) {
    if (!self->_number) return;
    ApxWebOut o = apxweb_begin(APXWEB_REPLY, self->_number, number);
    ApxWebOut v = {0};
    BOOL fine = APXWebPutValue(&v, error ? nil : value);
    apxweb_put_u32(&o, error || !fine);
    APXWebPutString(&o, error ?: fine ? @"" : @"The reply has a type that JavaScript has no form for");
    apxweb_put(&o, v.p, v.n);
    free(v.p);
    if (o.n - 4 > APXWEB_LIMIT) {
      free(o.p);
      o = apxweb_begin(APXWEB_REPLY, self->_number, number);
      apxweb_put_u32(&o, 1);
      APXWebPutString(&o, @"The reply is too large");
      apxweb_put_u8(&o, APXWEB_UNDEFINED);
    }
    [self->_engine send:o];
  };
  if (!handler || !replies) { reply(nil, @"The handler was removed"); return; }
  void (^only)(id) = once(@"-userContentController:didReceiveScriptMessage:replyHandler:", ^(NSArray *both) { reply(both[0] == only_nil() ? nil : both[0], both[1] == only_nil() ? nil : both[1]); });
  [handler userContentController:controller didReceiveScriptMessage:m replyHandler:^(id value, NSString *error) { only(@[value ?: only_nil(), error ?: only_nil()]); }];
}
- (void)_apxDialog:(uint64_t)number in:(ApxWebIn *)in {
  WKWebView *view = _view;
  id<WKUIDelegate> d = view.UIDelegate;
  uint32_t kind = apxweb_u32(in);
  NSString *message = APXWebString(in), *text = APXWebString(in);
  uint64_t frame = apxweb_u64(in);
  BOOL main = apxweb_u32(in) != 0;
  NSString *url = APXWebString(in), *origin = APXWebString(in);
  WKFrameInfo *f = frame ? [self _apxFrame:frame main:main url:url origin:origin] : [self _apxUnknownFrame];
  static NSString *const names[] = {@"-webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:", @"-webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:",
                                    @"-webView:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:", @"the panel"};
  void (^answer)(id) = once(names[MIN(kind, 3u)], ^(NSString *value) {  // nil: no
    if (!self->_number) return;
    ApxWebOut o = apxweb_begin(APXWEB_DIALOG_ANSWER, 0, number);
    apxweb_put_u32(&o, value != nil);
    APXWebPutString(&o, value);
    if (o.n - 4 > APXWEB_LIMIT) {
      free(o.p);
      apx_gap("WKWebView: dialog answer larger than 16 MB");
      o = apxweb_begin(APXWEB_DIALOG_ANSWER, 0, number);
      apxweb_put_u32(&o, 0);
      APXWebPutString(&o, @"");
    }
    [self->_engine send:o];
  });
  if (kind == 0 && [d respondsToSelector:@selector(webView:runJavaScriptAlertPanelWithMessage:initiatedByFrame:completionHandler:)])
    [d webView:view runJavaScriptAlertPanelWithMessage:message initiatedByFrame:f completionHandler:^{ answer(@""); }];
  else if (kind == 1 && [d respondsToSelector:@selector(webView:runJavaScriptConfirmPanelWithMessage:initiatedByFrame:completionHandler:)])
    [d webView:view runJavaScriptConfirmPanelWithMessage:message initiatedByFrame:f completionHandler:^(BOOL yes) { answer(yes ? @"" : nil); }];
  else if (kind == 2 && [d respondsToSelector:@selector(webView:runJavaScriptTextInputPanelWithPrompt:defaultText:initiatedByFrame:completionHandler:)])
    [d webView:view runJavaScriptTextInputPanelWithPrompt:message defaultText:text initiatedByFrame:f completionHandler:answer];
  else answer(kind == 3 ? @"" : nil);  // "if you do not implement this method, the web view behaves as if the user selected Cancel"; to leave a page is not asked on a phone
}

// ---- Pictures ----
static void picture_over(void *keep) { apx_web_picture_done(keep); }
- (void)_apxPicture {
  ApxWebPicture p;
  if (![_engine picture:&p of:_number]) return;
  // The engine's memory itself: it draws the next picture into the other half
  static const cairo_user_data_key_t key;
  cairo_surface_t *s = cairo_image_surface_create_for_data(p.pixels, CAIRO_FORMAT_ARGB32, p.width, p.height, p.width * 4);
  if (cairo_surface_status(s) || cairo_surface_set_user_data(s, &key, p.keep, picture_over)) { cairo_surface_destroy(s); apx_web_picture_done(p.keep); return; }
  CGImageRef image = ApxCGImageCreateWithSurface(s);
  cairo_surface_destroy(s);
  _surface.layer.contentsScale = p.scale;
  _surface.layer.contents = (__bridge id)image;
  CGImageRelease(image);
}
- (void)snapshot:(WKSnapshotConfiguration *)c completion:(void (^)(UIImage *, NSError *))completion {
  [self _apxOpen];
  void (^take)(void) = ^{
    CGImageRef all = (__bridge CGImageRef)self->_surface.layer.contents;
    CGFloat scale = self->_surface.layer.contentsScale;
    CGRect whole = (CGRect){CGPointZero, self->_view.bounds.size}, rect = !c || CGRectIsNull(c.rect) ? whole : CGRectIntersection(c.rect, whole);
    if (!all || CGRectIsEmpty(rect)) { completion(nil, APXWebError(WKErrorDomain, WKErrorUnknown, @"An unknown error occurred", nil)); return; }
    CGSize size = rect.size;
    if (c.snapshotWidth.doubleValue > 0) size = CGSizeMake(c.snapshotWidth.doubleValue, size.height * c.snapshotWidth.doubleValue / size.width);
    // A copy: the picture's memory is drawn into again
    UIGraphicsBeginImageContextWithOptions(size, NO, scale);
    [[UIImage imageWithCGImage:all scale:scale orientation:UIImageOrientationUp]
        drawInRect:CGRectMake(-rect.origin.x * size.width / rect.size.width, -rect.origin.y * size.height / rect.size.height, whole.size.width * size.width / rect.size.width,
                              whole.size.height * size.height / rect.size.height)];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    completion(image, nil);
  };
  if (c && !c.afterScreenUpdates && _surface.layer.contents) { ApxOnMain(take); return; }
  uint32_t page = _number;
  [_engine ask:^(uint64_t n) { return apxweb_begin(APXWEB_FENCE, page, n); } page:page answer:^(ApxWebIn *in) { take(); }];
}
- (void)touch:(UITouch *)touch phase:(uint32_t)phase finger:(uint32_t)finger {
  if (!_number) return;
  CGPoint p = [touch locationInView:_surface];
  uint32_t when = (uint32_t)(uint64_t)(touch.timestamp * 1000);
  [self _apxSend:APXWEB_TOUCH with:^(ApxWebOut *o) { apxweb_put_u32(o, phase); apxweb_put_u32(o, finger); apxweb_put_f64(o, p.x); apxweb_put_f64(o, p.y); apxweb_put_u32(o, when); }];
}

// ---- Keyboard, scrolling and nodes ----
- (void)_apxEditing:(ApxWebIn *)in {
  BOOL on = apxweb_u32(in) != 0;
  uint32_t purpose = apxweb_u32(in);
  (void)apxweb_u32(in);  // hints
  APXWebSurface *s = (APXWebSurface *)_surface;
  s.editing = on;
  s.secureTextEntry = (purpose == 6);
  s.keyboardType = purpose == 1 ? UIKeyboardTypeNumberPad : purpose == 2 ? UIKeyboardTypeDecimalPad : purpose == 3 ? UIKeyboardTypePhonePad
      : purpose == 4 ? UIKeyboardTypeURL : purpose == 5 ? UIKeyboardTypeEmailAddress : UIKeyboardTypeDefault;
  if (on) [s becomeFirstResponder];
  else if (s.isFirstResponder) [s resignFirstResponder];
}
- (void)text:(NSString *)text {
  if (!_number || !text.length) return;
  [self _apxSend:APXWEB_TEXT with:^(ApxWebOut *o) { APXWebPutString(o, text); }];
}
- (void)key:(uint32_t)sym modifiers:(uint32_t)modifiers {
  if (!_number) return;
  [self _apxSend:APXWEB_KEY with:^(ApxWebOut *o) { apxweb_put_u32(o, 1); apxweb_put_u32(o, sym); apxweb_put_u32(o, modifiers); }];
  [self _apxSend:APXWEB_KEY with:^(ApxWebOut *o) { apxweb_put_u32(o, 0); apxweb_put_u32(o, sym); apxweb_put_u32(o, modifiers); }];
}
- (void)blur {
  if (!_number || !_engine.runs) return;
  [self evaluate:@"if (document.activeElement && document.activeElement.blur) document.activeElement.blur();" arguments:nil frame:nil world:WKContentWorld.defaultClientWorld completion:nil];
}
- (void)_apxUpdateContentSize:(CGSize)size {
  if (!isfinite(size.width) || !isfinite(size.height)) return;
  CGSize bounds = _view.bounds.size;
  _view.scrollView.contentSize = CGSizeMake(MAX(size.width, bounds.width), MAX(size.height, bounds.height));
}
- (void)_apxApplyScrollResult:(ApxWebIn *)in {
  if (!in || apxweb_u32(in) != APXWEB_RESULT_VALUE) return;
  id raw = APXWebValue(in);
  if (![raw isKindOfClass:NSArray.class] || [raw count] < 4) return;
  if (![raw[2] isKindOfClass:NSNumber.class] || ![raw[3] isKindOfClass:NSNumber.class]) return;
  double x = [raw[2] doubleValue], y = [raw[3] doubleValue];
  if (!isfinite(x) || !isfinite(y)) return;
  CGFloat z = [self _apxEffectiveZoom];
  _scrollOffset = CGPointMake(x * z, y * z);
  APXWebScrollView *sv = (APXWebScrollView *)_view.scrollView;
  if ([sv isKindOfClass:APXWebScrollView.class]) [sv _apxSyncOffset:_scrollOffset];
  _surface.frame = (CGRect){_scrollOffset, _view.bounds.size};
}
- (void)_apxTouchUnused:(ApxWebIn *)in {
  uint32_t phase = apxweb_u32(in), finger = apxweb_u32(in);
  double x = apxweb_f64(in), y = apxweb_f64(in);
  if (finger != 0) return;
  if (phase == 0) { _dragging = YES; _edgeSwiped = NO; _dragStart = _dragPoint = CGPointMake(x, y); }
  else if (phase == 1 && _dragging) {
    CGPoint delta = CGPointMake(_dragPoint.x - x, _dragPoint.y - y);
    _dragPoint = CGPointMake(x, y);
    if (_view.allowsBackForwardNavigationGestures && !_edgeSwiped) {
      CGFloat dx = x - _dragStart.x, dy = y - _dragStart.y;
      if (_dragStart.x <= 24 && dx >= 60 && fabs(dx) > 2 * fabs(dy) && _view.canGoBack) { _edgeSwiped = YES; [_view goBack]; return; }
      if (_dragStart.x >= _view.bounds.size.width - 24 && dx <= -60 && fabs(dx) > 2 * fabs(dy) && _view.canGoForward) { _edgeSwiped = YES; [_view goForward]; return; }
    }
    if (_view.scrollView.scrollEnabled && (fabs(delta.x) > 0.25 || fabs(delta.y) > 0.25)) [self scrollAt:CGPointMake(x, y) by:delta];
  } else { _dragging = NO; _edgeSwiped = NO; }
}
- (void)scrollAt:(CGPoint)point by:(CGPoint)delta {
  if (!_number || !_engine.runs || !isfinite(delta.x) || !isfinite(delta.y)) return;
  CGFloat z = [self _apxEffectiveZoom];
  uint32_t page = _number;
  [_engine ask:^(uint64_t q) {
    ApxWebOut o = apxweb_begin(APXWEB_SCROLL, page, q);
    apxweb_put_f64(&o, point.x / z); apxweb_put_f64(&o, point.y / z); apxweb_put_f64(&o, delta.x / z); apxweb_put_f64(&o, delta.y / z);
    return o;
  } page:page answer:^(ApxWebIn *in) { [self _apxApplyScrollResult:in]; }];
}
- (void)scrollTo:(CGPoint)offset {
  if (!_number || !_engine.runs || !isfinite(offset.x) || !isfinite(offset.y)) return;
  CGPoint delta = CGPointMake(offset.x - _scrollOffset.x, offset.y - _scrollOffset.y);
  if (fabs(delta.x) < 0.5 && fabs(delta.y) < 0.5) return;
  CGSize b = _view.bounds.size;
  [self scrollAt:CGPointMake(b.width / 2, b.height / 2) by:delta];
}
- (BOOL)revealRect:(CGRect)rect {
  if (!_number || !_has || !_engine.runs) return NO;
  CGRect b = _view.scrollView.bounds;
  CGFloat dx = 0, dy = 0;
  if (CGRectGetMaxY(rect) > CGRectGetMaxY(b)) dy = CGRectGetMaxY(rect) - CGRectGetMaxY(b) + 20;
  else if (CGRectGetMinY(rect) < CGRectGetMinY(b)) dy = CGRectGetMinY(rect) - CGRectGetMinY(b) - 20;
  if (CGRectGetMaxX(rect) > CGRectGetMaxX(b)) dx = CGRectGetMaxX(rect) - CGRectGetMaxX(b) + 20;
  else if (CGRectGetMinX(rect) < CGRectGetMinX(b)) dx = CGRectGetMinX(rect) - CGRectGetMinX(b) - 20;
  if (fabs(dx) < 1 && fabs(dy) < 1) return NO;
  CGPoint before = _scrollOffset;
  CGFloat z = [self _apxEffectiveZoom];
  __block BOOL done = NO;
  uint32_t page = _number;
  [_engine ask:^(uint64_t q) {
    ApxWebOut o = apxweb_begin(APXWEB_SCROLL, page, q);
    apxweb_put_f64(&o, (b.size.width / 2) / z); apxweb_put_f64(&o, (b.size.height / 2) / z); apxweb_put_f64(&o, dx / z); apxweb_put_f64(&o, dy / z);
    return o;
  } page:page answer:^(ApxWebIn *in) { [self _apxApplyScrollResult:in]; done = YES; }];
  [_engine waitUntil:^{ return done; } seconds:2];
  return fabs(_scrollOffset.x - before.x) >= 1 || fabs(_scrollOffset.y - before.y) >= 1;
}
- (NSArray *)accessibilityElements {
  if (!_number || !_has || !_engine.runs || _waiting || _closed) return @[];
  __block BOOL done = NO;
  __block id raw = nil;
  uint32_t page = _number;
  [_engine ask:^(uint64_t q) { return apxweb_begin(APXWEB_NODES, page, q); } page:page answer:^(ApxWebIn *in) {
    if (in && apxweb_u32(in) == APXWEB_RESULT_VALUE) raw = APXWebValue(in);
    done = YES;
  }];
  [_engine waitUntil:^{ return done; } seconds:5];
  if (![raw isKindOfClass:NSArray.class]) return @[];
  UIScrollView *sv = _view.scrollView;
  id<UICoordinateSpace> screen = UIScreen.mainScreen.coordinateSpace;
  CGPoint off = sv.contentOffset;
  NSMutableArray *out = [NSMutableArray array];
  for (id item in raw) {
    if (![item isKindOfClass:NSArray.class] || [item count] < 8) continue;
    NSArray *row = item;
    if (![row[0] isKindOfClass:NSString.class] || ![row[1] isKindOfClass:NSString.class] || ![row[2] isKindOfClass:NSString.class] ||
        ![row[3] isKindOfClass:NSNumber.class] || ![row[4] isKindOfClass:NSNumber.class] || ![row[5] isKindOfClass:NSNumber.class] ||
        ![row[6] isKindOfClass:NSNumber.class] || ![row[7] isKindOfClass:NSNumber.class]) continue;
    double x = [row[3] doubleValue], y = [row[4] doubleValue], w = [row[5] doubleValue], h = [row[6] doubleValue];
    if (!isfinite(x) || !isfinite(y) || !isfinite(w) || !isfinite(h) || w <= 0 || h <= 0) continue;
    CGFloat z = [self _apxEffectiveZoom];
    NSString *role = row[0], *name = row[1], *value = row[2];
    uint32_t flags = [row[7] unsignedIntValue];
    UIAccessibilityElement *el = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:sv];
    el.accessibilityFrame = [sv convertRect:CGRectMake(off.x + x * z, off.y + y * z, w * z, h * z) toCoordinateSpace:screen];
    el.accessibilityLabel = name.length ? name : value;
    if (value.length && ![value isEqual:el.accessibilityLabel]) el.accessibilityValue = value;
    UIAccessibilityTraits traits = UIAccessibilityTraitNone;
    if ([role isEqual:@"link"]) traits |= UIAccessibilityTraitLink;
    else if ([role isEqual:@"heading"]) traits |= UIAccessibilityTraitHeader;
    else if ([role isEqual:@"image"]) traits |= UIAccessibilityTraitImage;
    else if ([role isEqual:@"searchbox"]) traits |= UIAccessibilityTraitSearchField;
    else if ([role isEqual:@"slider"]) traits |= UIAccessibilityTraitAdjustable;
    else if ([role isEqual:@"text"]) traits |= UIAccessibilityTraitStaticText;
    else if (flags & APXWEB_NODE_PRESSABLE) traits |= UIAccessibilityTraitButton;
    if (flags & APXWEB_NODE_DISABLED) traits |= UIAccessibilityTraitNotEnabled;
    if (flags & APXWEB_NODE_CHECKED) traits |= UIAccessibilityTraitSelected;
    el.accessibilityTraits = traits;
    [out addObject:el];
  }
  return out;
}
@end

@implementation APXWebScrollView {
  BOOL _syncing;
  CGFloat _webZoom;
  CGFloat _pinchStart;
  UIPinchGestureRecognizer *_webPinch;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _webZoom = 1.0;
    self.minimumZoomScale = 1.0;
    self.maximumZoomScale = 5.0;
    _webPinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(_apxWebPinch:)];
    [self addGestureRecognizer:_webPinch];
  }
  return self;
}
- (CGFloat)zoomScale { return _webZoom > 0 ? _webZoom : 1.0; }
- (void)setZoomScale:(CGFloat)scale { [self setZoomScale:scale animated:NO]; }
- (void)setZoomScale:(CGFloat)scale animated:(BOOL)animated {
  (void)animated;
  if (!isfinite(scale) || scale <= 0) return;
  CGFloat lo = self.minimumZoomScale > 0 ? self.minimumZoomScale : 1.0;
  CGFloat hi = self.maximumZoomScale >= lo ? self.maximumZoomScale : lo;
  CGFloat clamped = fmin(hi, fmax(lo, scale));
  if (fabs(clamped - _webZoom) < 1e-4) return;
  _webZoom = clamped;
  [_page zoomChanged];
  id<UIScrollViewDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(scrollViewDidZoom:)]) [d scrollViewDidZoom:self];
}
- (void)_apxWebPinch:(UIPinchGestureRecognizer *)g {
  if (g.state == UIGestureRecognizerStateBegan) {
    _pinchStart = self.zoomScale;
    id<UIScrollViewDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(scrollViewWillBeginZooming:withView:)]) [d scrollViewWillBeginZooming:self withView:_page.surface];
  } else if (g.state == UIGestureRecognizerStateChanged) {
    if (isfinite(g.scale) && g.scale > 0) [self setZoomScale:_pinchStart * g.scale animated:NO];
  } else if (g.state == UIGestureRecognizerStateEnded || g.state == UIGestureRecognizerStateCancelled) {
    id<UIScrollViewDelegate> d = self.delegate;
    if ([d respondsToSelector:@selector(scrollViewDidEndZooming:withView:atScale:)])
      [d scrollViewDidEndZooming:self withView:_page.surface atScale:self.zoomScale];
  }
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (g == self.panGestureRecognizer) return NO;  // touches go to the page first; unused ones scroll via APXWEB_TOUCH_UNUSED
  return [super gestureRecognizerShouldBegin:g];
}
- (void)_apxSyncOffset:(CGPoint)offset {
  _syncing = YES;
  self.contentOffset = offset;
  _syncing = NO;
}
- (void)setContentOffset:(CGPoint)offset {
  [super setContentOffset:offset];
  if (!_syncing) {
    _page.surface.frame = (CGRect){self.contentOffset, self.bounds.size};
    [_page scrollTo:self.contentOffset];
  }
}
- (void)_apxWheel:(CGPoint)delta {
  if (!self.scrollEnabled) return;
  [_page scrollAt:CGPointMake(self.bounds.size.width / 2, self.bounds.size.height / 2) by:delta];
}
- (BOOL)_apxRevealRect:(CGRect)rect { return [_page revealRect:rect]; }
- (NSArray *)accessibilityElements { return [_page accessibilityElements]; }
@end

@implementation APXWebSurface {
  __weak UITouch *_fingers[10];
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.multipleTouchEnabled = YES;
    self.layer.contentsGravity = kCAGravityTopLeft;
  }
  return self;
}
- (BOOL)canBecomeFirstResponder { return _editing; }
- (BOOL)resignFirstResponder {
  BOOL ok = [super resignFirstResponder];
  if (ok && _editing) { _editing = NO; [_page blur]; }
  return ok;
}
- (BOOL)hasText { return YES; }
- (void)insertText:(NSString *)text {
  if (!text.length) return;
  NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
  for (NSUInteger i = 0; i < lines.count; i++) {
    NSString *part = lines[i];
    if ([part isEqual:@"\t"]) [_page key:0xff09 modifiers:0];
    else if (part.length) [_page text:part];
    if (i + 1 < lines.count) [_page key:0xff0d modifiers:0];
  }
}
- (void)deleteBackward { [_page key:0xff08 modifiers:0]; }
static uint32_t wpe_modifiers(UIKeyModifierFlags f) {
  return ((f & UIKeyModifierControl) ? 1u : 0u) | ((f & UIKeyModifierShift) ? 2u : 0u) | ((f & UIKeyModifierAlternate) ? 4u : 0u) | ((f & UIKeyModifierCommand) ? 8u : 0u);
}
static uint32_t x11_sym(UIKey *k) {
  switch (k.keyCode) {
    case UIKeyboardHIDUsageKeyboardLeftArrow: return 0xff51;
    case UIKeyboardHIDUsageKeyboardUpArrow: return 0xff52;
    case UIKeyboardHIDUsageKeyboardRightArrow: return 0xff53;
    case UIKeyboardHIDUsageKeyboardDownArrow: return 0xff54;
    case UIKeyboardHIDUsageKeyboardEscape: return 0xff1b;
    case UIKeyboardHIDUsageKeyboardTab: return 0xff09;
    case UIKeyboardHIDUsageKeyboardHome: return 0xff50;
    case UIKeyboardHIDUsageKeyboardEnd: return 0xff57;
    case UIKeyboardHIDUsageKeyboardPageUp: return 0xff55;
    case UIKeyboardHIDUsageKeyboardPageDown: return 0xff56;
    default: return 0;
  }
}
- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
  BOOL handled = NO;
  for (UIPress *p in presses) {
    uint32_t sym = x11_sym(p.key);
    if (sym) { [_page key:sym modifiers:wpe_modifiers(p.key.modifierFlags)]; handled = YES; }
  }
  if (!handled) [super pressesBegan:presses withEvent:event];
}
- (void)_apxTouches:(NSSet<UITouch *> *)touches phase:(uint32_t)phase {
  for (UITouch *t in touches) {
    int at = -1;
    for (int i = 0; i < 10; i++) if (_fingers[i] == t) at = i;
    if (at < 0 && !phase) for (int i = 9; i >= 0; i--) if (!_fingers[i]) at = i;
    if (at < 0) continue;
    _fingers[at] = phase < 2 ? t : nil;
    [_page touch:t phase:phase finger:(uint32_t)at];
  }
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxTouches:touches phase:0]; }
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxTouches:touches phase:1]; }
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxTouches:touches phase:2]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxTouches:touches phase:3]; }
@end
