#import "Check.h"
#include <dlfcn.h>
#include <objc/runtime.h>

_Atomic int checks, failed;
void wait_for(BOOL (^good)(void)) {
  NSDate *until = [NSDate dateWithTimeIntervalSinceNow:20];
  while (!good() && until.timeIntervalSinceNow > 0) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:0.02]];
}

@interface Delegate : UIResponder <UIApplicationDelegate, WKNavigationDelegate, WKScriptMessageHandler, WKScriptMessageHandlerWithReply>
@end
@implementation Delegate {
  WKWebView *_web;
  NSMutableArray<NSString *> *_said;
  int _finished;
  void (^_later)(id, NSString *);
  void (^_committed)(Delegate *);
}
- (id)value:(NSString *)script world:(WKContentWorld *)world {
  __block id got;
  __block BOOL done = NO;
  void (^completion)(id, NSError *) = ^(id value, NSError *error) { got = error ?: value; done = YES; };
  if (world) [_web evaluateJavaScript:script inFrame:nil inContentWorld:world completionHandler:completion];
  else [_web evaluateJavaScript:script completionHandler:completion];
  CHECK(!done);  // never at once
  wait_for(^{ return done; });
  CHECK(done);
  return got;
}
- (id)value:(NSString *)script { return [self value:script world:nil]; }
- (id)call:(NSString *)body with:(NSDictionary *)arguments {
  __block id got;
  __block BOOL done = NO;
  [_web callAsyncJavaScript:body arguments:arguments inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:^(id value, NSError *error) { got = error ?: value; done = YES; }];
  wait_for(^{ return done; });
  CHECK(done);
  return got;
}
- (void)load:(NSString *)html {
  int before = _finished;
  [_web loadHTMLString:html baseURL:[NSURL URLWithString:@"https://example.com:8080/dir/page.html?q=1#top"]];
  wait_for(^{ return (BOOL)(self->_finished > before); });
}
- (void)webView:(WKWebView *)web didCommitNavigation:(WKNavigation *)navigation { if (_committed) _committed(self); }
- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation { _finished++; [_said addObject:@"finished"]; }
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m {
  CHECK(m.webView == _web && m.frameInfo.mainFrame);
  [_said addObject:[NSString stringWithFormat:@"%@ %@", m.name, [m.body isKindOfClass:[NSDictionary class]] ? m.body[@"k"] : m.body]];
}
- (void)userContentController:(WKUserContentController *)c didReceiveScriptMessage:(WKScriptMessage *)m replyHandler:(void (^)(id, NSString *))reply {
  if ([m.name isEqual:@"never"]) _later = reply;
  else if ([m.body isEqual:@"bad"]) reply(nil, @"refused");
  else reply([@"reply to " stringByAppendingString:m.body], nil);
}
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  _said = [NSMutableArray array];
  [self performSelector:@selector(check) withObject:nil afterDelay:0];  // no block of the main queue, which would keep the others waiting
  return YES;
}
- (void)check {
  WKWebViewConfiguration *configuration = [WKWebViewConfiguration new];
  WKUserContentController *content = configuration.userContentController;
  _web = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 300, 400) configuration:configuration];
  _web.navigationDelegate = self;
  NSString *page = @"<html><head><title>A page</title></head><body><p>Its text</p></body></html>";
  // What needs no script does not load JavaScriptCore, and with the plugin `web` nothing does: the page's own process runs them.
  BOOL engine = getenv("APKSIM_IOS_PLUGINS") != NULL;
  [self load:page];
  CHECK([[self value:@"document.title"] isEqual:@"A page"] && !objc_getClass("JSContext"));

  // Values.
  NSString *system = [UIDevice.currentDevice.systemVersion stringByReplacingOccurrencesOfString:@"." withString:@"_"];
  CHECK([[self value:@"navigator.userAgent"] containsString:[NSString stringWithFormat:@" OS %@ like Mac OS X", system]]);
  CHECK([[self value:@"1 + 1"] isEqual:@2] && !objc_getClass("JSContext") == engine && [[self value:@"document.title + '!'"] isEqual:@"A page!"]);
  CHECK([[self value:@"({a: [1, 'b', null]})"] isEqual:(@{@"a": @[@1, @"b", NSNull.null]})] && ![self value:@"undefined"] && [self value:@"null"] == NSNull.null);
  CHECK([[self value:@"var kept = 5; kept"] isEqual:@5] && [[self value:@"window.kept + 1"] isEqual:@6]);
  NSError *error = [self value:@"\nnowhere()"];
  CHECK([error isKindOfClass:[NSError class]] && error.code == WKErrorJavaScriptExceptionOccurred && [error.domain isEqual:WKErrorDomain] &&
        [[error.userInfo[@"WKJavaScriptExceptionMessage"] description] containsString:@"nowhere"] && [error.userInfo[@"WKJavaScriptExceptionLineNumber"] isEqual:@2]);
  error = [self value:@"(function() {})"];
  CHECK([error isKindOfClass:[NSError class]] && error.code == WKErrorJavaScriptResultTypeIsUnsupported);
  // What is known of the page, and what is not.
  CHECK([[self value:@"[location.host, location.pathname, location.search, location.hash, location.origin].join(' ')"] isEqual:@"example.com:8080 /dir/page.html ?q=1 #top https://example.com:8080"]);
  CHECK([[self value:@"document.body.innerText.trim() + innerWidth + (document.body.scrollHeight > 0) + document.readyState"] isEqual:@"Its text300truecomplete"]);
  if (engine) CHECK([[self value:@"document.querySelector('p').innerText"] isEqual:@"Its text"]);
  else for (NSString *script in @[@"document.querySelector('p')", @"document.body.style.color = 'red'", @"localStorage.setItem('a', 'b')"]) {
    error = [self value:script];
    CHECK([error isKindOfClass:[NSError class]] && [[error.userInfo[@"WKJavaScriptExceptionMessage"] description] containsString:@"no page engine"]);
  }
  CHECK([[self value:@"document.title = 'Changed'; document.title"] isEqual:@"Changed"] && [_web.title isEqual:@"Changed"]);

  // Asynchronous ones.
  CHECK([[self call:@"await null; return a + b.c" with:@{@"a": @1, @"b": @{@"c": @2}}] isEqual:@3]);
  CHECK([[self call:@"return new Promise(yes => setTimeout(yes, 30, 'late'))" with:nil] isEqual:@"late"]);
  error = [self call:@"throw new Error('async')" with:nil];
  CHECK([error isKindOfClass:[NSError class]] && [[error.userInfo[@"WKJavaScriptExceptionMessage"] description] containsString:@"async"]);
  CHECK([[self call:@"let n = 0; await new Promise(yes => { let t = setInterval(() => { if (++n == 3) { clearInterval(t); yes() } }, 5) }); return n" with:nil] isEqual:@3]);

  // Messages, scripts of the app and their order, worlds.
  [content addScriptMessageHandler:self name:@"app"];
  BOOL raised = NO;
  @try { [content addScriptMessageHandler:self name:@"app"]; } @catch (NSException *e) { raised = YES; }
  CHECK(raised);
  WKContentWorld *own = [WKContentWorld worldWithName:@"own"];
  CHECK(own == [WKContentWorld worldWithName:@"own"] && [own.name isEqual:@"own"] && !WKContentWorld.pageWorld.name && WKContentWorld.pageWorld != WKContentWorld.defaultClientWorld);
  [content addScriptMessageHandlerWithReply:self contentWorld:own name:@"ask"];
  [content addScriptMessageHandlerWithReply:self contentWorld:own name:@"never"];
  [content addUserScript:[[WKUserScript alloc] initWithSource:@"var shared = 1; webkit.messageHandlers.app.postMessage('end ' + document.body.innerText.trim())"
                                                injectionTime:WKUserScriptInjectionTimeAtDocumentEnd forMainFrameOnly:YES]];
  [content addUserScript:[[WKUserScript alloc] initWithSource:@"webkit.messageHandlers.app.postMessage({k: 'start ' + document.readyState});"
                                                               "document.addEventListener('DOMContentLoaded', () => webkit.messageHandlers.app.postMessage('ready'));"
                                                               "window.addEventListener('load', () => webkit.messageHandlers.app.postMessage('load ' + typeof kept))"
                                                injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES]];
  [content addUserScript:[[WKUserScript alloc] initWithSource:@"var mine = 2" injectionTime:WKUserScriptInjectionTimeAtDocumentStart forMainFrameOnly:YES inContentWorld:own]];
  [_said removeAllObjects];
  [self load:page];
  wait_for(^{ return (BOOL)(self->_said.count >= 5); });
  NSArray *messages = [_said filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'app'"]];
  CHECK([messages isEqual:(@[@"app start loading", @"app ready", @"app end Its text", @"app load undefined"])]);  // and a new page has new variables
  CHECK([[self value:@"typeof mine + shared"] isEqual:@"undefined1"] && [[self value:@"mine + typeof shared + typeof webkit.messageHandlers.app" world:own] isEqual:@"2undefinedundefined"]);
  [self value:@"webkit.messageHandlers.ask.postMessage('x').then(v => globalThis.answer = v); webkit.messageHandlers.ask.postMessage('bad').catch(e => globalThis.no = e.message); 0" world:own];
  wait_for(^{ return [[self value:@"globalThis.no !== undefined" world:own] boolValue]; });
  CHECK([[self value:@"answer + ', ' + no" world:own] isEqual:@"reply to x, refused"]);
  [content removeScriptMessageHandlerForName:@"app"];
  CHECK([[self value:@"typeof webkit.messageHandlers.app"] isEqual:@"undefined"]);

  // A promise that never settles is an error: at once if nothing can settle it any more, with the page, and with the view.
  error = [self call:@"await new Promise(() => {})" with:nil];
  CHECK([error isKindOfClass:[NSError class]] && [error.domain isEqual:WKErrorDomain]);
  NSMutableArray *answers = [NSMutableArray array];
  void (^add)(id, NSError *) = ^(id value, NSError *e) { [answers addObject:e ?: value ?: NSNull.null]; };
  [_web evaluateJavaScript:@"var before = 1" completionHandler:nil];
  [_web callAsyncJavaScript:@"await new Promise(yes => setTimeout(yes, 300)); return 1" arguments:nil inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:add];
  [_web callAsyncJavaScript:@"globalThis.kept = new Promise(yes => globalThis.go = yes); return kept" arguments:nil inFrame:nil inContentWorld:own completionHandler:add];
  [_web callAsyncJavaScript:@"return webkit.messageHandlers.never.postMessage('x')" arguments:nil inFrame:nil inContentWorld:own completionHandler:add];
  _committed = ^(Delegate *d) { [d->_web evaluateJavaScript:@"typeof before" completionHandler:add]; };
  [self load:page];
  _committed = nil;
  wait_for(^{ return (BOOL)(answers.count >= 4); });
  CHECK(answers.count == 4);
  NSArray *errors = [answers filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^(id o, NSDictionary *b) { return [o isKindOfClass:[NSError class]]; }]];
  CHECK(errors.count == 3 && [answers containsObject:@"undefined"]);  // and what the delegate asks on the commit is of the new page
  for (NSError *e in errors) CHECK([e.domain isEqual:WKErrorDomain] && e.localizedDescription.length);
  if (_later) _later(@"too late", nil);
  [answers removeAllObjects];
  @autoreleasepool {
    WKWebView *other = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
    [other callAsyncJavaScript:@"await new Promise(yes => setTimeout(yes, 60000))" arguments:nil inFrame:nil inContentWorld:WKContentWorld.pageWorld completionHandler:add];
  }
  wait_for(^{ return (BOOL)(answers.count >= 1); });
  CHECK(answers.count == 1 && [answers[0] isKindOfClass:[NSError class]]);

  // Nothing of a page keeps its view.
  [content removeAllScriptMessageHandlers];
  __weak WKWebView *weak;
  @autoreleasepool {
    WKWebView *other = [[WKWebView alloc] initWithFrame:CGRectZero configuration:configuration];
    weak = other;
    __block BOOL done = NO;
    [other evaluateJavaScript:@"setInterval(() => {}, 10); 1" completionHandler:^(id v, NSError *e) { done = YES; }];
    wait_for(^{ return done; });
  }
  wait_for(^{ return (BOOL)(weak == nil); });
  CHECK(!weak);
  check_schemes();
  check_extensions();
  printf("DONE %d checks, %d failed\n", checks, failed);
  fflush(stdout);
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"Delegate"); } }
