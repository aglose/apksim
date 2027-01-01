// Web extensions: match patterns, what a manifest says, permissions, windows and tabs, files as pages. And the menu of a link.
#import "Check.h"
#define PLEASE(...) NSLog(@"PLEASE %@", [NSString stringWithFormat:__VA_ARGS__])  // check.py gives this command
#define SAME(a, b) CHECK([(a) isEqual:(b)])

static NSURL *url(NSString *s) { return [NSURL URLWithString:s]; }
static WKWebExtensionMatchPattern *pattern(NSString *s) { return [[WKWebExtensionMatchPattern alloc] initWithString:s error:NULL]; }
static BOOL raises(void (^f)(void)) { @try { f(); } @catch (NSException *e) { return YES; } return NO; }
static BOOL covers(NSString *a, NSString *b) { return [pattern(a) matchesPattern:pattern(b)]; }
static BOOL fits(NSString *p, NSString *u) { return [pattern(p) matchesURL:url(u)]; }
static void patterns(void) {
  CHECK(fits(@"*://*.example.com/a/*", @"https://example.com/a/") && fits(@"*://*.example.com/a/*", @"http://x.y.example.com/a/b?c") && !fits(@"*://*.example.com/a/*", @"https://notexample.com/a/") && !fits(@"*://*.example.com/a/*", @"https://example.com/b"));
  CHECK(fits(@"https://example.com/*b*d", @"https://example.com/abcabcd") && !fits(@"https://example.com/*b*d", @"https://example.com/abcabce") && !fits(@"https://example.com/*", @"http://example.com/"));
  CHECK(fits(@"https://example.com/a?q=*", @"https://example.com/a?q=1#part") && fits(@"https://example.com:81/*", @"https://example.com:81/") && !fits(@"https://example.com:81/*", @"https://example.com/"));
  CHECK(fits(@"<all_urls>", @"http://a.b/c") && !fits(@"<all_urls>", @"apx-page://a/b") && !fits(@"*://*/*", @"apx-page://a/b"));
  CHECK([pattern(@"https://a.b/c") matchesURL:url(@"http://a.b/d") options:WKWebExtensionMatchPatternOptionsIgnoreSchemes | WKWebExtensionMatchPatternOptionsIgnorePaths] && ![pattern(@"https://a.b/c") matchesURL:url(@"http://a.b/d") options:WKWebExtensionMatchPatternOptionsIgnorePaths]);
  CHECK(covers(@"<all_urls>", @"*://*/*") && !covers(@"*://a.b/*", @"<all_urls>") && covers(@"*://*.b.c/*", @"https://*.a.b.c/x*") && !covers(@"https://b.c/*", @"https://*.b.c/*") && !covers(@"https://b.c/a", @"https://b.c/*"));
  CHECK([pattern(@"https://b.c/a") matchesPattern:pattern(@"https://b.c/*") options:WKWebExtensionMatchPatternOptionsMatchBidirectionally]);
  NSString *many = [@"" stringByPaddingToLength:4000 withString:@"a*" startingAtIndex:0], *text = [@"" stringByPaddingToLength:4000 withString:@"a" startingAtIndex:0];
  CHECK(!fits([NSString stringWithFormat:@"https://a.b/%@b", many], [@"https://a.b/" stringByAppendingString:text]));  // in no endless time
  NSDictionary *bad = @{@"nothing": @(WKWebExtensionMatchPatternErrorInvalidScheme), @"ftp://a.b/*": @(WKWebExtensionMatchPatternErrorInvalidScheme), @"https://a.*.b/": @(WKWebExtensionMatchPatternErrorInvalidHost), @"https:///x": @(WKWebExtensionMatchPatternErrorInvalidHost), @"https://a.b": @(WKWebExtensionMatchPatternErrorInvalidPath)};
  for (NSString *s in bad) {
    NSError *e;
    CHECK(![[WKWebExtensionMatchPattern alloc] initWithString:s error:&e] && [e.domain isEqual:WKWebExtensionMatchPatternErrorDomain] && e.code == [bad[s] integerValue]);
  }
  CHECK(raises(^{ [WKWebExtensionMatchPattern registerCustomURLScheme:@"not valid"]; }));
  [WKWebExtensionMatchPattern registerCustomURLScheme:@"apx-mine"];
  CHECK(fits(@"apx-mine://a/*", @"apx-mine://a/b") && fits(@"<all_urls>", @"apx-mine://a/b"));
  WKWebExtensionMatchPattern *p = pattern(@"HTTPS://*.Example.com/A*"), *back = [NSKeyedUnarchiver unarchivedObjectOfClass:WKWebExtensionMatchPattern.class fromData:[NSKeyedArchiver archivedDataWithRootObject:p requiringSecureCoding:YES error:NULL] error:NULL];
  CHECK([p.string isEqual:@"https://*.example.com/A*"] && [p.scheme isEqual:@"https"] && [p.host isEqual:@"*.example.com"] && [p.path isEqual:@"/A*"] && !p.matchesAllHosts && [back isEqual:p] && back.hash == p.hash);
  CHECK(WKWebExtensionMatchPattern.allURLsMatchPattern.matchesAllURLs && !WKWebExtensionMatchPattern.allHostsAndSchemesMatchPattern.matchesAllURLs && WKWebExtensionMatchPattern.allHostsAndSchemesMatchPattern.matchesAllHosts);
}

// ---- Files ----
static void put(NSMutableData *d, uint32_t v, int n) { for (int i = 0; i < n; i++, v >>= 8) [d appendBytes:&(uint8_t){v} length:1]; }
static NSData *zip(NSDictionary<NSString *, NSData *> *files) {  // stored as they are
  NSMutableData *all = [NSMutableData new], *index = [NSMutableData new];
  for (NSString *name in files) {
    NSData *n = [name dataUsingEncoding:NSUTF8StringEncoding], *f = files[name];
    uint32_t at = (uint32_t)all.length, size = (uint32_t)f.length, length = (uint32_t)n.length;
    put(all, 0x04034b50, 4), put(all, 20, 2), put(all, 0, 4), put(all, 0, 4), put(all, 0, 4), put(all, size, 4), put(all, size, 4), put(all, length, 4), [all appendData:n], [all appendData:f];
    put(index, 0x02014b50, 4), put(index, 20, 2), put(index, 20, 2), put(index, 0, 4), put(index, 0, 4), put(index, 0, 4), put(index, size, 4), put(index, size, 4), put(index, length, 4), put(index, 0, 4), put(index, 0, 4), put(index, 0, 2), put(index, at, 4), [index appendData:n];
  }
  uint32_t at = (uint32_t)all.length, count = (uint32_t)files.count;
  [all appendData:index], put(all, 0x06054b50, 4), put(all, 0, 4), put(all, count, 2), put(all, count, 2), put(all, (uint32_t)index.length, 4), put(all, at, 4), put(all, 0, 2);
  return all;
}
static NSData *png(CGFloat side) {
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(side, side) format:f] PNGDataWithActions:^(UIGraphicsImageRendererContext *c) { [UIColor.redColor setFill], [c fillRect:CGRectMake(0, 0, side, side)]; }];
}
static NSData *text(NSString *s) { return [s dataUsingEncoding:NSUTF8StringEncoding]; }
static NSURL *place(NSString *name) { return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]]; }
static id load(NSURL *from) {
  __block id got;
  [WKWebExtension extensionWithResourceBaseURL:from completionHandler:^(WKWebExtension *x, NSError *e) { CHECK(NSThread.isMainThread && !x != !e), got = x ?: e; }];
  CHECK(!got);
  wait_for(^{ return (BOOL)(got != nil); });
  return got;
}
static id made(NSString *name, NSDictionary *manifest, NSDictionary<NSString *, NSData *> *more, BOOL packed) {
  NSMutableDictionary *files = [NSMutableDictionary dictionaryWithDictionary:more];
  files[@"manifest.json"] = [NSJSONSerialization dataWithJSONObject:manifest options:0 error:NULL];
  NSURL *to = place(name);
  if (packed) [zip(files) writeToURL:to atomically:YES];
  else for (NSString *path in files) {
    NSURL *file = [to URLByAppendingPathComponent:path];
    [NSFileManager.defaultManager createDirectoryAtURL:file.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    [files[path] writeToURL:file atomically:YES];
  }
  return load(to);
}
static NSDictionary *manifest(void) {
  return @{@"manifest_version": @3, @"name": @"__MSG_Name__", @"short_name": @"Short", @"description": @"By __MSG_who__, __MSG_none__", @"version": @"1.2", @"version_name": @"1.2 beta", @"default_locale": @"de",
    @"icons": @{@"16": @"i/16.png", @"64": @"i/64.png", @"512": @"i/none.png"}, @"action": @{@"default_title": @"Press __MSG_who__", @"default_icon": @{@"32": @"i/32.png"}},
    @"permissions": @[ @"tabs", @"activeTab", @"storage" ], @"optional_permissions": @[ @"cookies", @"tabs" ], @"host_permissions": @[ @"https://*.example.com/*", @"bad://x/*" ], @"optional_host_permissions": @[ @"*://*/*" ],
    @"content_scripts": @[ @{@"matches": @[ @"https://news.test/*" ], @"exclude_matches": @[ @"https://news.test/no/*" ], @"js": @[ @"c.js" ]} ],
    @"background": @{@"service_worker": @"b.js"}, @"options_ui": @{@"page": @"options.html"}, @"chrome_url_overrides": @{@"newtab": @"new.html"},
    @"declarative_net_request": @{@"rule_resources": @[ @{@"id": @"r", @"enabled": @YES, @"path": @"r.json"} ]},
    @"commands": @{@"go": @{@"description": @"Go __MSG_who__", @"suggested_key": @{@"default": @"Ctrl+Shift+G", @"mac": @"MacCtrl+Alt+Left"}}, @"plain": @{}, @"_execute_action": @{@"suggested_key": @{@"default": @"Nope+Y"}}}};
}
static NSDictionary *files(void) {
  return @{@"i/16.png": png(16), @"i/32.png": png(32), @"i/64.png": png(64), @"options.html": text(@"<title>Options</title><p>Of the extension</p>"),
    @"_locales/de/messages.json": text(@"{\"name\": {\"message\": \"Deutsch\"}, \"who\": {\"message\": \"$ONE$ und ich\", \"placeholders\": {\"one\": {\"content\": \"du\"}}}}"),
    @"_locales/en/messages.json": text(@"{\"NAME\": {\"message\": \"English\"}}")};
}
static WKWebExtension *manifests(void) {
  WKWebExtension *last;
  for (int packed = 0; packed < 2; packed++) {
    WKWebExtension *x = last = made(packed ? @"x.zip" : @"x", manifest(), files(), packed);
    CHECK([x isKindOfClass:WKWebExtension.class]);
    if (![x isKindOfClass:WKWebExtension.class]) return nil;
    SAME(x.displayName, @"English"), SAME(x.displayDescription, @"By du und ich, "), SAME(x.displayActionLabel, @"Press du und ich"), SAME(x.displayShortName, @"Short");
    CHECK([x.version isEqual:@"1.2"] && [x.displayVersion isEqual:@"1.2 beta"] && x.manifestVersion == 3 && [x supportsManifestVersion:2] && ![x supportsManifestVersion:4] && [x.defaultLocale.localeIdentifier isEqual:@"de"]);
    SAME(x.requestedPermissions, ([NSSet setWithObjects:WKWebExtensionPermissionTabs, WKWebExtensionPermissionActiveTab, WKWebExtensionPermissionStorage, nil])), SAME(x.optionalPermissions, [NSSet setWithObject:WKWebExtensionPermissionCookies]);
    SAME(x.requestedPermissionMatchPatterns, [NSSet setWithObject:pattern(@"https://*.example.com/*")]), SAME(x.optionalPermissionMatchPatterns, [NSSet setWithObject:pattern(@"*://*/*")]);
    SAME(x.allRequestedMatchPatterns, ([NSSet setWithObjects:pattern(@"https://*.example.com/*"), pattern(@"https://news.test/*"), nil]));
    CHECK(x.hasBackgroundContent && !x.hasPersistentBackgroundContent && x.hasInjectedContent && x.hasOptionsPage && x.hasOverrideNewTabPage && x.hasCommands && x.hasContentModificationRules);
    CHECK(x.errors.count == 2 && x.errors[0].code == WKWebExtensionErrorInvalidManifestEntry && [x.errors[0].domain isEqual:WKWebExtensionErrorDomain]);  // a pattern and a shortcut
    CGFloat scale = UIScreen.mainScreen.scale;
    CHECK([x iconForSize:CGSizeMake(5, 5)].size.width * scale == 16 && [x iconForSize:CGSizeMake(20, 20)].size.width * scale == 64 && [x iconForSize:CGSizeMake(100, 100)].size.width * scale == 64 && [x actionIconForSize:CGSizeMake(60, 60)].size.width * scale == 32);
  }
  // An older one, where hosts are among the permissions.
  WKWebExtension *old = made(@"old", @{@"manifest_version": @2, @"name": @"Old", @"version": @"1", @"permissions": @[ @"tabs", @"http://a.b/*" ], @"background": @{@"scripts": @[ @"b.js" ]}}, @{}, NO);
  CHECK(old.requestedPermissions.count == 1 && [old.requestedPermissionMatchPatterns containsObject:pattern(@"http://a.b/*")] && old.hasPersistentBackgroundContent && old.errors.count == 1 && old.errors[0].code == WKWebExtensionErrorInvalidBackgroundPersistence);
  WKWebExtension *odd = made(@"odd", @{@"manifest_version": @"3", @"permissions": @{}, @"content_scripts": @[ @1, @{} ], @"icons": @[], @"commands": @{@"a": @2}, @"background": @3, @"default_locale": @"../x"}, @{}, NO);
  CHECK([odd isKindOfClass:WKWebExtension.class] && odd.errors.count == 5 && ![odd iconForSize:CGSizeMake(1, 1)] && !odd.displayName);
  CHECK([load(place(@"nowhere")) code] == WKWebExtensionErrorResourceNotFound);
  [text(@"no archive") writeToURL:place(@"bad.zip") atomically:YES];
  CHECK([load(place(@"bad.zip")) code] == WKWebExtensionErrorInvalidArchive);
  [zip(@{@"manifest.json": text(@"[1")}) writeToURL:place(@"bad.zip") atomically:YES];
  CHECK([load(place(@"bad.zip")) code] == WKWebExtensionErrorInvalidManifest);
  return last;
}

// ---- The browser ----
@interface Tab : NSObject <WKWebExtensionTab>
@property (nonatomic, weak) id<WKWebExtensionWindow> window;
@property (nonatomic) NSURL *url;
@property (nonatomic) BOOL refuses, bypasses, silent;
@end
@implementation Tab
- (BOOL)respondsToSelector:(SEL)s { return !(_silent && s == @selector(windowForWebExtensionContext:)) && [super respondsToSelector:s]; }
- (id<WKWebExtensionWindow>)windowForWebExtensionContext:(WKWebExtensionContext *)c { return _window; }
- (NSURL *)urlForWebExtensionContext:(WKWebExtensionContext *)c { return _url; }
- (BOOL)shouldGrantPermissionsOnUserGestureForWebExtensionContext:(WKWebExtensionContext *)c { return !_refuses; }
- (BOOL)shouldBypassPermissionsForWebExtensionContext:(WKWebExtensionContext *)c { return _bypasses; }
@end
@interface Window : NSObject <WKWebExtensionWindow>
@property (nonatomic) NSArray<Tab *> *tabs;
@property (nonatomic) BOOL secret;
@end
@implementation Window
- (NSArray<id<WKWebExtensionTab>> *)tabsForWebExtensionContext:(WKWebExtensionContext *)c { return _tabs; }
- (BOOL)isPrivateForWebExtensionContext:(WKWebExtensionContext *)c { return _secret; }
@end
static Window *windowOf(NSString *where) {
  Window *w = [Window new];
  Tab *t = [Tab new];
  t.window = w, t.url = url(where), w.tabs = @[ t ];
  return w;
}
@interface Browser : NSObject <WKWebExtensionControllerDelegate, WKUIDelegate>
@property (nonatomic) NSArray<Window *> *windows;
@property (nonatomic) NSMutableArray<NSString *> *said;
@property (nonatomic) UIMenu *(^menu)(NSArray *);
@end
@implementation Browser
- (NSArray<id<WKWebExtensionWindow>> *)webExtensionController:(WKWebExtensionController *)c openWindowsForExtensionContext:(WKWebExtensionContext *)x { return _windows; }
- (void)webView:(WKWebView *)w contextMenuConfigurationForElement:(WKContextMenuElementInfo *)e completionHandler:(void (^)(UIContextMenuConfiguration *))done {
  [_said addObject:[@"asked " stringByAppendingString:e.linkURL.absoluteString]];
  done([UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^(NSArray *suggested) {
    if (self.menu) return self.menu(suggested);
    return [UIMenu menuWithTitle:@"" children:@[ [UIAction actionWithTitle:@"Mine" image:nil identifier:nil handler:^(UIAction *a) { [self.said addObject:@"mine"]; }] ]];
  }]);
}
- (void)webView:(WKWebView *)w contextMenuWillPresentForElement:(WKContextMenuElementInfo *)e { [_said addObject:[@"shows " stringByAppendingString:e.linkURL.path]]; }
- (void)webView:(WKWebView *)w contextMenuDidEndForElement:(WKContextMenuElementInfo *)e { [_said addObject:[@"ends " stringByAppendingString:e.linkURL.path]]; }
@end

static void permissions(WKWebExtension *x) {
  WKWebExtensionContext *c = [WKWebExtensionContext contextForExtension:x];
  NSMutableArray<NSString *> *told = [NSMutableArray array];
  NSArray *names = @[ WKWebExtensionContextPermissionsWereGrantedNotification, WKWebExtensionContextPermissionsWereDeniedNotification, WKWebExtensionContextGrantedPermissionsWereRemovedNotification, WKWebExtensionContextDeniedPermissionsWereRemovedNotification,
    WKWebExtensionContextPermissionMatchPatternsWereGrantedNotification, WKWebExtensionContextGrantedPermissionMatchPatternsWereRemovedNotification ];
  NSMutableArray *observers = [NSMutableArray array];
  for (NSString *n in names) [observers addObject:[NSNotificationCenter.defaultCenter addObserverForName:n object:c queue:nil usingBlock:^(NSNotification *note) {
    NSSet *all = note.userInfo[WKWebExtensionContextNotificationUserInfoKeyPermissions] ?: note.userInfo[WKWebExtensionContextNotificationUserInfoKeyMatchPatterns];
    [told addObject:[NSString stringWithFormat:@"%lu %@", (unsigned long)[names indexOfObject:n], [all.anyObject description]]];
  }]];
#define TOLD(text) (SAME([told componentsJoinedByString:@", "], text), [told removeAllObjects])
  CHECK([c permissionStatusForPermission:@"tabs"] == WKWebExtensionContextPermissionStatusRequestedExplicitly && ![c hasPermission:@"tabs"] && [c permissionStatusForPermission:@"alarms"] == WKWebExtensionContextPermissionStatusUnknown);
  [c setPermissionStatus:WKWebExtensionContextPermissionStatusGrantedExplicitly forPermission:@"tabs"];
  CHECK([c hasPermission:@"tabs"] && [c.currentPermissions isEqual:[NSSet setWithObject:@"tabs"]] && [c.grantedPermissions[@"tabs"] isEqual:NSDate.distantFuture]);
  TOLD(@"0 tabs");
  [c setPermissionStatus:WKWebExtensionContextPermissionStatusDeniedExplicitly forPermission:@"tabs"];
  CHECK(![c hasPermission:@"tabs"] && !c.grantedPermissions.count && c.deniedPermissions.count == 1);
  TOLD(@"2 tabs, 1 tabs");
  [c setPermissionStatus:WKWebExtensionContextPermissionStatusUnknown forPermission:@"tabs"];
  CHECK([c permissionStatusForPermission:@"tabs"] == WKWebExtensionContextPermissionStatusRequestedExplicitly);
  TOLD(@"3 tabs");
  CHECK(raises(^{ [c setPermissionStatus:WKWebExtensionContextPermissionStatusGrantedImplicitly forPermission:@"tabs"]; }));
  [c setPermissionStatus:WKWebExtensionContextPermissionStatusGrantedExplicitly forPermission:@"storage" expirationDate:[NSDate dateWithTimeIntervalSinceNow:0.3]];
  CHECK([c hasPermission:@"storage"]);
  wait_for(^{ return (BOOL)![c hasPermission:@"storage"]; });
  wait_for(^{ return (BOOL)(told.count == 2); });
  TOLD(@"0 storage, 2 storage");

  NSURL *shop = url(@"https://shop.example.com/a"), *other = url(@"http://other.test/");
  CHECK([c permissionStatusForURL:shop] == WKWebExtensionContextPermissionStatusRequestedImplicitly && [c permissionStatusForURL:other] == WKWebExtensionContextPermissionStatusUnknown && ![c hasAccessToURL:shop]);
  c.hasRequestedOptionalAccessToAllHosts = YES;
  CHECK([c permissionStatusForURL:other] == WKWebExtensionContextPermissionStatusRequestedImplicitly);
  [c setPermissionStatus:WKWebExtensionContextPermissionStatusGrantedExplicitly forMatchPattern:pattern(@"https://*.example.com/*")];
  TOLD(@"4 https://*.example.com/*");
  CHECK([c permissionStatusForURL:shop] == WKWebExtensionContextPermissionStatusGrantedImplicitly && [c permissionStatusForMatchPattern:pattern(@"https://*.example.com/*")] == WKWebExtensionContextPermissionStatusGrantedExplicitly && !c.hasAccessToAllHosts);
  [c setPermissionStatus:WKWebExtensionContextPermissionStatusDeniedExplicitly forURL:shop];
  CHECK(![c hasAccessToURL:shop] && [c hasAccessToURL:url(@"https://example.com/")] && [c.deniedPermissionMatchPatterns.allKeys isEqual:@[ pattern(@"https://shop.example.com/*") ]]);
  // A refusal of a part of a host holds, whether the host was given by itself or with others; one of more than the host does not.
  c.deniedPermissionMatchPatterns = @{pattern(@"https://shop.example.com/private/*"): NSDate.distantFuture};
  CHECK([c hasAccessToURL:shop] && ![c hasAccessToURL:url(@"https://shop.example.com/private/x")]);
  [c setPermissionStatus:WKWebExtensionContextPermissionStatusGrantedExplicitly forURL:shop];
  CHECK([c permissionStatusForURL:shop] == WKWebExtensionContextPermissionStatusGrantedExplicitly && [c permissionStatusForURL:url(@"https://shop.example.com/private/x")] == WKWebExtensionContextPermissionStatusDeniedImplicitly);
  c.deniedPermissionMatchPatterns = @{pattern(@"https://*.example.com/*"): NSDate.distantFuture};
  CHECK([c hasAccessToURL:shop] && ![c hasAccessToURL:url(@"https://example.com/")]);
  c.deniedPermissionMatchPatterns = @{pattern(@"https://shop.example.com/*"): NSDate.distantFuture};
  c.grantedPermissionMatchPatterns = @{WKWebExtensionMatchPattern.allURLsMatchPattern: NSDate.distantFuture};
  CHECK(c.hasAccessToAllHosts && c.hasAccessToAllURLs && [c hasAccessToURL:other] && ![c hasAccessToURL:shop]);
  c.grantedPermissionMatchPatterns = @{}, c.deniedPermissionMatchPatterns = @{};

  // With the user's gesture the extension may see that tab.
  Tab *tab = windowOf(@"http://other.test/page").tabs[0];
  [c setPermissionStatus:WKWebExtensionContextPermissionStatusGrantedExplicitly forPermission:WKWebExtensionPermissionActiveTab];
  CHECK(![c hasAccessToURL:other inTab:tab] && ![c hasActiveUserGestureInTab:tab]);
  [c userGesturePerformedInTab:tab];
  CHECK([c hasActiveUserGestureInTab:tab] && [c hasAccessToURL:other inTab:tab] && ![c hasAccessToURL:other] && ![c hasAccessToURL:url(@"http://third.test/") inTab:tab] && [c hasPermission:@"tabs" inTab:tab]);
  tab.refuses = YES;
  CHECK(![c hasAccessToURL:other inTab:tab]);
  tab.refuses = NO, [c clearUserGestureInTab:tab];
  CHECK(![c hasAccessToURL:other inTab:tab]);
  tab.bypasses = YES;
  CHECK([c hasAccessToURL:other inTab:tab]);
  CHECK([c hasInjectedContentForURL:url(@"https://news.test/a")] && ![c hasInjectedContentForURL:url(@"https://news.test/no/a")] && ![c hasInjectedContentForURL:other]);
  for (id o in observers) [NSNotificationCenter.defaultCenter removeObserver:o];
}
static void contexts(WKWebExtension *x) {
  Browser *browser = [Browser new];
  Window *open = windowOf(@"https://a.test/"), *secret = windowOf(@"https://b.test/"), *later = windowOf(@"https://c.test/");
  secret.secret = YES, browser.windows = @[ open, secret ];
  WKWebExtensionController *all = [[WKWebExtensionController alloc] initWithConfiguration:WKWebExtensionControllerConfiguration.nonPersistentConfiguration];
  all.delegate = browser;
  WKWebExtensionContext *c = [[WKWebExtensionContext alloc] initForExtension:x], *twin = [[WKWebExtensionContext alloc] initForExtension:x];
  CHECK([c.baseURL.scheme isEqual:@"webkit-extension"] && [c.baseURL.host isEqual:c.uniqueIdentifier] && ![c.uniqueIdentifier isEqual:twin.uniqueIdentifier] && !c.loaded && !c.webViewConfiguration);
  CHECK(raises(^{ c.baseURL = url(@"https://a.b/"); }));
  c.baseURL = url(@"mine-ext://one/some/path"), c.uniqueIdentifier = @"one", twin.baseURL = url(@"mine-ext://ONE");
  SAME(c.baseURL.absoluteString, @"mine-ext://one/"), SAME(c.optionsPageURL.absoluteString, @"mine-ext://one/options.html"), SAME(c.overrideNewTabPageURL.absoluteString, @"mine-ext://one/new.html");
  NSError *e;
  __block NSError *failed_to;
  [c loadBackgroundContentWithCompletionHandler:^(NSError *error) { failed_to = error; }];
  wait_for(^{ return (BOOL)(failed_to != nil); });
  CHECK(failed_to.code == WKWebExtensionContextErrorNotLoaded && ![all unloadExtensionContext:c error:&e] && e.code == WKWebExtensionContextErrorNotLoaded);
  CHECK([all loadExtensionContext:c error:&e] && !e && c.loaded && c.webExtensionController == all && [all.extensions isEqual:[NSSet setWithObject:x]] && [all extensionContextForExtension:x] == c && [all extensionContextForURL:c.optionsPageURL] == c);
  CHECK(c.errors.count == x.errors.count + 1 && c.errors.lastObject.code == WKWebExtensionContextErrorBackgroundContentFailedToLoad);  // and says so
  CHECK(![all loadExtensionContext:c error:&e] && e.code == WKWebExtensionContextErrorAlreadyLoaded && ![all loadExtensionContext:twin error:&e] && e.code == WKWebExtensionContextErrorBaseURLAlreadyInUse);
  CHECK(raises(^{ c.uniqueIdentifier = @"two"; }));
  SAME(c.openWindows, @[ open ]);
  CHECK(c.openTabs.count == 1 && c.focusedWindow == (id)open);
  secret.tabs[0].silent = YES;  // it does not say whose it is; its window does
  CHECK(c.openTabs.count == 1);
  secret.tabs[0].silent = NO;
  c.hasAccessToPrivateData = YES;
  CHECK(c.openWindows.count == 2 && c.openTabs.count == 2);
  [all didOpenWindow:later], [all didFocusWindow:later], [all didCloseWindow:open];
  CHECK([c.openWindows isEqual:(@[ secret, later ])] && [c.openTabs containsObject:later.tabs[0]] && ![c.openTabs containsObject:open.tabs[0]] && c.focusedWindow == (id)later);
  Tab *more = [Tab new];
  more.window = later, [all didOpenTab:more], [all didReplaceTab:later.tabs[0] withTab:more];
  CHECK(c.openTabs.count == 2 && [c.openTabs containsObject:more]);

  SAME(([c.commands valueForKey:@"identifier"]), (@[ @"_execute_action", @"go", @"plain" ]));
  WKWebExtensionCommand *go = c.commands[1];
  CHECK([c.commands[0].title isEqual:@"Press du und ich"] && [go.title isEqual:@"Go du und ich"] && [go.activationKey isEqual:UIKeyInputLeftArrow] && go.modifierFlags == (UIKeyModifierControl | UIKeyModifierAlternate) && [go.menuItem.title isEqual:go.title]);
  CHECK([go.keyCommand.input isEqual:UIKeyInputLeftArrow] && !c.commands[2].keyCommand && ![c performCommandForKeyCommand:go.keyCommand]);
  WKWebExtensionAction *action = [c actionForTab:more];
  CHECK([action.label isEqual:@"Press du und ich"] && action.enabled && !action.presentsPopup && !action.badgeText.length && action.associatedTab == (id)more && [action iconForSize:CGSizeMake(9, 9)]);

  // Its files are pages.
  WKWebViewConfiguration *configuration = c.webViewConfiguration;
  CHECK(configuration.webExtensionController == all && [configuration.copy webExtensionController] == all && !configuration.websiteDataStore.persistent);
  WKWebView *web = [[WKWebView alloc] initWithFrame:CGRectMake(0, 0, 100, 100) configuration:configuration];
  [web loadRequest:[NSURLRequest requestWithURL:c.optionsPageURL]];
  wait_for(^{ return [web.title isEqual:@"Options"]; });
  SAME(web.title, @"Options");
  __block NSArray *records;
  [all fetchDataRecordsOfTypes:WKWebExtensionController.allExtensionDataTypes completionHandler:^(NSArray *r) { records = r; }];
  wait_for(^{ return (BOOL)(records != nil); });
  CHECK(records && !records.count);
  CHECK([all unloadExtensionContext:c error:&e] && !c.loaded && !all.extensionContexts.count && !c.openWindows.count && c.errors.count == x.errors.count && !c.webExtensionController);
  CHECK(!raises(^{ c.uniqueIdentifier = @"two"; }));
}
static void menus(void) {
  if (getenv("APKSIM_IOS_PLUGINS")) return;  // there a page is no text view
  Browser *browser = [Browser new];
  browser.said = [NSMutableArray array];
  UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  window.rootViewController = [UIViewController new], window.rootViewController.view.backgroundColor = UIColor.whiteColor;
  [window makeKeyAndVisible];
  WKWebView *web = [[WKWebView alloc] initWithFrame:CGRectMake(20, 150, 300, 300)];
  web.UIDelegate = browser;
  [window.rootViewController.view addSubview:web];
  [web loadHTMLString:@"<title>Links</title><h1><a href='to/there'>LINKLINKLINK LINKLINKLINK LINKLINKLINK</a></h1>" baseURL:url(@"https://example.com/dir/page")];
  wait_for(^{ return [web.title isEqual:@"Links"]; });
  UITextView *view = web.scrollView.subviews.firstObject;
  [window layoutIfNeeded];
  CGRect line = [view convertRect:[view firstRectForRange:[view textRangeFromPosition:view.beginningOfDocument toPosition:[view positionFromPosition:view.beginningOfDocument offset:8]]] toView:nil];
  CGFloat scale = UIScreen.mainScreen.scale;
  int x = CGRectGetMidX(line) * scale, y = CGRectGetMidY(line) * scale;  // commands are in pixels
  PLEASE(@"touch down %d %d", x, y);
  wait_for(^{ return (BOOL)(browser.said.count >= 2); });
  PLEASE(@"touch up %d %d", x, y);
  PLEASE(@"tap-text Mine");
  wait_for(^{ return (BOOL)(browser.said.count >= 4); });
  SAME(browser.said.firstObject, @"asked https://example.com/dir/to/there");
  SAME([NSSet setWithArray:browser.said], ([NSSet setWithObjects:@"asked https://example.com/dir/to/there", @"shows /dir/to/there", @"ends /dir/to/there", @"mine", nil]));
  // A menu of nothing is none, and what is suggested can be one.
  [browser.said removeAllObjects];
  browser.menu = ^(NSArray *suggested) { return [UIMenu menuWithTitle:@"" children:@[]]; };
  PLEASE(@"touch down %d %d", x, y);
  wait_for(^{ return (BOOL)(browser.said.count >= 1); });
  PLEASE(@"touch up %d %d", x, y);
  browser.menu = ^(NSArray *suggested) { return [UIMenu menuWithTitle:@"" children:suggested]; };
  PLEASE(@"touch down %d %d", x, y);
  wait_for(^{ return (BOOL)(browser.said.count >= 3); });
  PLEASE(@"touch up %d %d", x, y);
  CHECK(!view.selectedRange.length);
  PLEASE(@"tap-text Copy Link");
  wait_for(^{ return (BOOL)(browser.said.count >= 4); });
  SAME(browser.said, (@[ @"asked https://example.com/dir/to/there", @"asked https://example.com/dir/to/there", @"shows /dir/to/there", @"ends /dir/to/there" ]));
  SAME(UIPasteboard.generalPasteboard.URL.absoluteString, @"https://example.com/dir/to/there");
  window.hidden = YES;
}
void check_extensions(void) {
  patterns();
  WKWebExtension *x = manifests();
  if (x) permissions(x), contexts(x);
  menus();
}
