// The app's scripts in a web view: WKUserScript, evaluateJavaScript, callAsyncJavaScript, message handlers and content worlds. They run in
// JavaScriptCore, which is loaded with the first of them. There is no page engine, so `document` has only what the view knows of its page, and
// everything else that belongs to one throws and is a gap with its name. The page's own scripts do not run.
#import "WebKit_Private.h"
#import "WebEngine_Private.h"
#import <JavaScriptCore/JavaScriptCore.h>
#include <dlfcn.h>
#include <objc/runtime.h>

static NSString *const prelude =
    @"(host => {\n"
     "const lacks = name => { host.gap(name); throw new Error(name + ' is not available, as this web view has no page engine') };\n"
     "const closed = (name, known) => new Proxy(known, {\n"
     "  get: (t, k) => k in t || typeof k === 'symbol' ? t[k] : lacks(name + '.' + k),\n"
     "  set: (t, k, v) => { k in t ? t[k] = v : lacks(name + '.' + String(k)); return true } });\n"
     "const known = names => { let o = {}; for (let k in names) { let q = names[k]; Object.defineProperty(o, k, {enumerable: true, configurable: true, get: () => typeof q === 'function' ? q() : host.ask(q)}) } return o };\n"
     "const height = {scrollHeight: 'document.body.scrollHeight', offsetHeight: 'document.body.scrollHeight'};\n"
     "const body = closed('document.body', known({...height, innerText: 'document.body.innerText', textContent: 'document.body.innerText'}));\n"
     "const root = closed('document.documentElement', known({...height, outerHTML: 'document.documentElement.outerHTML'}));\n"
     "const part = f => () => f(String(host.ask('document.URL')).match(/^([^:]+:)(?:\\/\\/([^\\/?#:]*)(?::(\\d+))?)?([^?#]*)(\\?[^#]*)?(#.*)?/) || []);\n"
     "const location = known({href: 'document.URL', protocol: part(m => m[1]), hostname: part(m => m[2] || ''), port: part(m => m[3] || ''), pathname: part(m => m[4]),\n"
     "  host: part(m => (m[2] || '') + (m[3] ? ':' + m[3] : '')), search: part(m => m[5] || ''), hash: part(m => m[6] || ''),\n"
     "  origin: part(m => m[2] ? m[1] + '//' + m[2] + (m[3] ? ':' + m[3] : '') : 'null')});\n"
     "Object.defineProperty(location, 'href', {get: () => host.ask('document.URL'), set: host.go});\n"
     "Object.assign(location, {reload: () => host.go(location.href), assign: host.go, replace: host.go, toString: () => location.href});\n"
     "const waiting = {};\n"
     "const listens = (of, names) => ({addEventListener(name, f) { names.includes(name) ? (waiting[name] = waiting[name] || []).push(f) : lacks(of + '.addEventListener for ' + name) },\n"
     "  removeEventListener(name, f) { waiting[name] = (waiting[name] || []).filter(g => g !== f) }});\n"
     "const page = known({readyState: 'document.readyState', URL: 'document.URL', documentURI: 'document.URL'});\n"
     "Object.assign(page, {body, documentElement: root, ...listens('document', ['DOMContentLoaded', 'readystatechange'])});\n"
     "Object.defineProperty(page, 'title', {get: () => host.ask('document.title'), set: v => host.title(String(v))});\n"
     "Object.defineProperty(page, 'location', {get: () => location, set: host.go});\n"
     "const win = globalThis, document = closed('document', page);\n"
     "const put = (name, value) => Object.defineProperty(win, name, {value, writable: true, configurable: true});\n"
     "put('window', win); put('self', win); put('top', win); put('parent', win); put('document', document);\n"
     "Object.defineProperty(win, 'location', {get: () => location, set: host.go});\n"
     "put('navigator', closed('navigator', known({userAgent: 'navigator.userAgent', language: 'navigator.language', platform: () => 'iPhone', onLine: () => true})));\n"
     "for (let k of ['innerWidth', 'innerHeight', 'devicePixelRatio', 'scrollX', 'scrollY', 'pageXOffset', 'pageYOffset']) Object.defineProperty(win, k, {get: () => host.ask(k), configurable: true});\n"
     "for (let [k, f] of Object.entries(listens('window', ['load', 'DOMContentLoaded']))) put(k, f);\n"
     "put('scrollTo', (x, y) => { typeof x === 'object' ? host.scroll(x.left ?? scrollX, x.top ?? scrollY) : host.scroll(x, y) });\n"
     "const timers = new Map; let last = 0;\n"
     "const timer = every => (f, ms, ...args) => { timers.set(++last, {f, ms: Math.max(+ms || 0, every ? 4 : 0), args, every}); host.timer(last, timers.get(last).ms); return last };\n"
     "put('setTimeout', timer(false)); put('setInterval', timer(true));\n"
     "const clear = id => { timers.delete(id) }; put('clearTimeout', clear); put('clearInterval', clear);\n"
     "const tick = id => { let t = timers.get(id); if (!t) return; t.every ? host.timer(id, t.ms) : timers.delete(id); typeof t.f === 'function' ? t.f(...t.args) : (0, eval)(String(t.f)) };\n"
     "const handlers = {};\n"
     "put('webkit', {messageHandlers: new Proxy({}, {get: (t, name) => typeof name === 'string' && host.handles(name) ? handlers[name] = handlers[name] || {postMessage(message) {\n"
     "  if (!arguments.length) throw new TypeError('Not enough arguments');\n"
     "  if (typeof message === 'function' || typeof message === 'symbol') { let e = new Error('The object can not be cloned.'); e.name = 'DataCloneError'; throw e }\n"
     "  return host.post(name, message) }} : undefined})});\n"
     "for (let k of ['fetch', 'XMLHttpRequest', 'WebSocket', 'localStorage', 'sessionStorage', 'indexedDB', 'history', 'alert', 'confirm', 'prompt', 'open', 'getComputedStyle', 'matchMedia', 'getSelection',\n"
     "  'requestAnimationFrame', 'MutationObserver', 'ResizeObserver', 'IntersectionObserver', 'Event', 'CustomEvent', 'dispatchEvent', 'Node', 'Element', 'HTMLElement', 'Image', 'DOMParser', 'URL', 'URLSearchParams',\n"
     "  'TextEncoder', 'TextDecoder', 'Blob', 'FileReader', 'FormData', 'postMessage', 'crypto', 'screen', 'performance'])\n"
     "  Object.defineProperty(win, k, {get: () => lacks(k), set: v => put(k, v), configurable: true});\n"
     "return {tick, fire(name) { for (let f of waiting[name] || []) typeof f === 'function' ? f.call(name === 'load' ? win : document, {type: name}) : f.handleEvent({type: name});\n"
     "  if (name === 'load' && typeof win.onload === 'function') win.onload({type: name}) }};\n"
     "})";

static NSError *web_script_error(NSInteger code, NSString *why) { return [NSError errorWithDomain:WKErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: why}]; }

// Who waits for a promise. The functions that a script calls when it settles hold this. When nothing can call them any more, or the page is gone,
// the answer is an error: "If the garbage collector reclaims the object before resolution finishes, WebKit returns an error". That one has a code
// of its own, WKErrorJavaScriptAsyncFunctionResultUnreachable, whose number no document says: WKErrorUnknown here.
@interface APXWaiting : NSObject
@property (nonatomic, copy) void (^completion)(id, NSError *);
@end
@implementation APXWaiting
- (void)settle:(id)value error:(NSError *)error {
  void (^completion)(id, NSError *) = _completion;
  _completion = nil;
  if (completion) ApxOnMain(^{ completion(value, error); });
}
- (void)giveUp { [self settle:nil error:web_script_error(WKErrorUnknown, @"The result of the asynchronous function can no longer be reached")]; }
- (void)dealloc { [self giveUp]; }
@end

@implementation APXPageScripts {
  NSHashTable<APXWaiting *> *_waiting;  // weak
  BOOL _looks;
  __weak WKWebView *_view;
  JSVirtualMachine *_machine;
  NSMapTable<WKContentWorld *, JSContext *> *_worlds;
  NSMapTable<JSContext *, JSValue *> *_insides;  // what the prelude gives back
}
- (instancetype)initWithView:(WKWebView *)view {
  if ((self = [super init])) _view = view;
  return self;
}
- (void)dealloc { for (APXWaiting *w in _waiting.allObjects) [w giveUp]; }
- (BOOL)used { return _worlds != nil; }

static void (*collect)(JSContextRef);
static BOOL engine(void) {
  static dispatch_once_t once;
  static BOOL there;
  dispatch_once(&once, ^{
    void *library = dlopen("/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore", RTLD_LAZY);
    there = library && objc_getClass("JSContext");
    if (there) collect = (void (*)(JSContextRef))dlsym(library, "JSGarbageCollect");
  });
  if (!there) apx_gap("WKWebView: scripts (this installation of the runner has no JavaScriptCore)");
  return there;
}
static id host_answer(WKWebView *view, NSString *question) {
  UIScrollView *scroll = view.scrollView;
  if ([question isEqual:@"innerWidth"]) return @(view.bounds.size.width);
  if ([question isEqual:@"innerHeight"]) return @(view.bounds.size.height);
  if ([question isEqual:@"devicePixelRatio"]) return @(UIScreen.mainScreen.scale);
  if ([question isEqual:@"scrollX"] || [question isEqual:@"pageXOffset"]) return @(scroll.contentOffset.x);
  if ([question isEqual:@"scrollY"] || [question isEqual:@"pageYOffset"]) return @(scroll.contentOffset.y);
  if ([question isEqual:@"navigator.language"]) return NSLocale.preferredLanguages.firstObject;
  if ([question isEqual:@"navigator.userAgent"]) return view.customUserAgent ?: APXWebPhoneAgent();
  return [view _apxWebAnswer:question];
}
- (JSContext *)_apxContext:(WKContentWorld *)world {
  if (!_worlds) {
    _machine = [objc_getClass("JSVirtualMachine") new];
    _worlds = [NSMapTable strongToStrongObjectsMapTable];
    _insides = [NSMapTable strongToStrongObjectsMapTable];
  }
  JSContext *context = [_worlds objectForKey:world];
  if (context) return context;
  context = [[objc_getClass("JSContext") alloc] initWithVirtualMachine:_machine];
  [_worlds setObject:context forKey:world];
  __weak APXPageScripts *weak = self;
  __weak WKWebView *view = _view;
  context.exceptionHandler = ^(JSContext *c, JSValue *e) {
    c.exception = e;
    NSString *where = e.isObject && !e[@"sourceURL"].isUndefined ? [NSString stringWithFormat:@" (%@:%@)", e[@"sourceURL"], e[@"line"]] : @"";
    apx_log([NSString stringWithFormat:@"WKWebView: a script threw %@%@", e, where].UTF8String);
  };
  NSDictionary *host = @{
    @"gap": ^(NSString *name) { apx_gap([NSString stringWithFormat:@"WKWebView: %@ for a script of the app (there is no page engine)", name].UTF8String); },
    @"ask": ^(NSString *question) { return host_answer(view, question); },
    @"title": ^(NSString *title) { view.title = title; },
    @"go": ^(NSString *to) {
      NSURL *url = [NSURL URLWithString:to relativeToURL:view.URL].absoluteURL;
      if (url) ApxOnMain(^{ [view loadRequest:[NSURLRequest requestWithURL:url]]; });
    },
    @"scroll": ^(double x, double y) { view.scrollView.contentOffset = CGPointMake(x, y); },
    @"timer": ^(int identifier, double ms) {
      NSTimer *timer = [NSTimer timerWithTimeInterval:ms / 1000 repeats:NO block:^(NSTimer *t) { [weak _apxTick:identifier world:world]; }];
      [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    },
    @"handles": ^(NSString *name) { return (BOOL)([view.configuration.userContentController _apxHandler:name world:world replies:NULL] != nil); },
    @"post": ^(NSString *name, JSValue *body) { return [weak _apxPost:name body:body world:world]; },
  };
  JSValue *inside = [[context evaluateScript:prelude] callWithArguments:@[host]];
  if (inside.isObject) [_insides setObject:inside forKey:context];
  else apx_log([NSString stringWithFormat:@"WKWebView: the prelude of scripts failed: %@", context.exception].UTF8String);
  return context;
}
- (void)_apxTick:(int)identifier world:(WKContentWorld *)world {
  JSContext *context = [_worlds objectForKey:world];
  if (context) [[_insides objectForKey:context] invokeMethod:@"tick" withArguments:@[@(identifier)]];
}
// A message comes to the app after the script. With a handler that replies, the script has a promise for that.
- (id)_apxPost:(NSString *)name body:(JSValue *)body world:(WKContentWorld *)world {
  WKWebView *view = _view;
  WKUserContentController *controller = view.configuration.userContentController;
  BOOL replies;
  id handler = [controller _apxHandler:name world:world replies:&replies];
  if (!handler) return nil;
  WKScriptMessage *message = [WKScriptMessage new];
  message.body = body.toObject ?: [NSNull null];
  message.name = name;
  message.webView = view;
  message.frameInfo = view._apxWebFrame;
  message.world = world;
  if (!replies) {
    ApxOnMain(^{ [handler userContentController:controller didReceiveScriptMessage:message]; });
    return nil;
  }
  JSContext *context = body.context;
  return [objc_getClass("JSValue") valueWithNewPromiseInContext:context fromExecutor:^(JSValue *resolve, JSValue *reject) {
    ApxOnMain(^{
      [handler userContentController:controller didReceiveScriptMessage:message replyHandler:^(id reply, NSString *error) {
        ApxOnMain(^{
          if (error) [reject callWithArguments:@[[objc_getClass("JSValue") valueWithNewErrorFromMessage:error inContext:context]]];
          else [resolve callWithArguments:reply ? @[reply] : @[]];
        });
      }];
    });
  }];
}
- (void)_apxRun:(WKUserScriptInjectionTime)time {
  for (WKUserScript *script in _view.configuration.userContentController.userScripts) {
    if (script.injectionTime != time || !engine()) continue;
    JSContext *context = [self _apxContext:script._apxWorld];
    context.exception = nil;
    [context evaluateScript:script.source];
  }
}
- (void)start { [self _apxRun:WKUserScriptInjectionTimeAtDocumentStart]; }
- (void)end {
  void (^fire)(NSString *) = ^(NSString *event) { for (JSContext *context in [self->_insides copy]) [[self->_insides objectForKey:context] invokeMethod:@"fire" withArguments:@[event]]; };
  fire(@"DOMContentLoaded");  // then the app's scripts for the end of the document: seen in the engine of the plugin `web`
  [self _apxRun:WKUserScriptInjectionTimeAtDocumentEnd];
  fire(@"load");
}
// An abandoned function is a cycle that only the engine's collector ends, and that runs when a script makes much. So while an answer is waited
// for it runs now and then, ever more seldom.
- (void)_apxLook:(NSTimeInterval)after {
  _looks = YES;
  __weak APXPageScripts *weak = self;
  NSTimer *timer = [NSTimer timerWithTimeInterval:after repeats:NO block:^(NSTimer *t) { [weak _apxLooked:after]; }];
  [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
}
- (void)_apxLooked:(NSTimeInterval)after {
  _looks = NO;
  BOOL any = NO;
  for (APXWaiting *w in _waiting.allObjects) any |= w.completion != nil;
  if (!any) return;
  collect([_worlds objectEnumerator].nextObject.JSGlobalContextRef);  // of all worlds, which are in one machine
  [self _apxLook:MIN(after * 2, 60)];
}
static NSError *script_error(JSValue *exception) {
  NSMutableDictionary *info = [@{NSLocalizedDescriptionKey: @"A JavaScript exception occurred"} mutableCopy];
  // UNDOCUMENTED: the keys that a device's error prints.
  info[@"WKJavaScriptExceptionMessage"] = exception.toString;
  if (exception.isObject) {
    if (exception[@"line"].isNumber) info[@"WKJavaScriptExceptionLineNumber"] = exception[@"line"].toNumber;
    if (exception[@"column"].isNumber) info[@"WKJavaScriptExceptionColumnNumber"] = exception[@"column"].toNumber;
  }
  return [NSError errorWithDomain:WKErrorDomain code:WKErrorJavaScriptExceptionOccurred userInfo:info];
}
- (NSString *)stringOf:(NSString *)script {
  JSContext *context = engine() ? [self _apxContext:WKContentWorld.pageWorld] : nil;
  context.exception = nil;
  JSValue *value = [context evaluateScript:script];
  return context.exception || value.isUndefined ? nil : value.toString;
}
- (void)evaluate:(NSString *)script arguments:(NSDictionary *)arguments world:(WKContentWorld *)world completion:(void (^)(id, NSError *))completion {
  @autoreleasepool { [self _apxEvaluate:script arguments:arguments world:world completion:completion]; }  // so that a promise is only kept by scripts
}
- (void)_apxEvaluate:(NSString *)script arguments:(NSDictionary *)arguments world:(WKContentWorld *)world completion:(void (^)(id, NSError *))completion {
  APXWaiting *waiting = [APXWaiting new];
  waiting.completion = completion;
  void (^answer)(id, NSError *) = ^(id value, NSError *error) { [waiting settle:value error:error]; };
  void (^give)(JSValue *) = ^(JSValue *value) {
    // "a value that scripts have and the app cannot": functions, symbols, promises.
    if (value.isSymbol || (value.isObject && ([value isInstanceOf:value.context[@"Function"]] || [value isInstanceOf:value.context[@"Promise"]])))
      answer(nil, web_script_error(WKErrorJavaScriptResultTypeIsUnsupported, @"JavaScript execution returned a result of an unsupported type"));
    else answer(value.toObject, nil);
  };
  if (!engine()) {
    answer(nil, web_script_error(WKErrorUnknown, @"An unknown error occurred"));
    return;
  }
  JSContext *context = [self _apxContext:world];
  context.exception = nil;
  NSArray *names = arguments.allKeys;
  JSValue *value = [context evaluateScript:arguments ? [NSString stringWithFormat:@"(async function(%@) {%@\n})", [names componentsJoinedByString:@", "], script] : script ?: @""];
  if (arguments && !context.exception) {
    NSMutableArray *values = [NSMutableArray array];
    for (NSString *name in names) [values addObject:arguments[name]];
    JSValue *promise = [value callWithArguments:values];
    if (promise.isObject) {
      if (!_waiting) _waiting = [NSHashTable weakObjectsHashTable];
      [_waiting addObject:waiting];
      if (completion && !_looks) [self _apxLook:0.5];
      [promise invokeMethod:@"then" withArguments:@[^(JSValue *v) { give(v); }, ^(JSValue *e) { answer(nil, script_error(e)); }]];
      return;
    }
  }
  if (context.exception) answer(nil, script_error(context.exception));
  else give(value);
}
@end
