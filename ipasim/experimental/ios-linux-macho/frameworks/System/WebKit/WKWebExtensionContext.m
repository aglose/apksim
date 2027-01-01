// The state of a web extension: what it has been given and refused, the windows and tabs that it knows of, and where its files lie as pages.
#import "WebExtension_Private.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

NSErrorDomain const WKWebExtensionContextErrorDomain = @"WKWebExtensionContextErrorDomain";
// UNDOCUMENTED: what these say.
#define NOTE(name) NSNotificationName const WKWebExtensionContext##name##Notification = @"WKWebExtensionContext" #name "Notification";
NOTE(ErrorsDidUpdate)
NOTE(PermissionsWereGranted)
NOTE(PermissionsWereDenied)
NOTE(GrantedPermissionsWereRemoved)
NOTE(DeniedPermissionsWereRemoved)
NOTE(PermissionMatchPatternsWereGranted)
NOTE(PermissionMatchPatternsWereDenied)
NOTE(GrantedPermissionMatchPatternsWereRemoved)
NOTE(DeniedPermissionMatchPatternsWereRemoved)
WKWebExtensionContextNotificationUserInfoKey const WKWebExtensionContextNotificationUserInfoKeyPermissions = @"permissions", WKWebExtensionContextNotificationUserInfoKeyMatchPatterns = @"matchPatterns";
WKWebExtensionDataType const WKWebExtensionDataTypeLocal = @"local", WKWebExtensionDataTypeSession = @"session", WKWebExtensionDataTypeSynchronized = @"synchronized";

static NSError *problem(WKWebExtensionContextError code, NSString *what) { return [NSError errorWithDomain:WKWebExtensionContextErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : what}]; }
static NSString *originOf(NSURL *u) { return [NSString stringWithFormat:@"%@://%@", u.scheme.lowercaseString, u.host.lowercaseString]; }

// ---- The files as pages ----
@interface APXExtensionPages : NSObject <WKURLSchemeHandler> {
@public
  __weak WKWebExtensionContext *context;
}
@end
@implementation APXExtensionPages
- (void)webView:(WKWebView *)web startURLSchemeTask:(id<WKURLSchemeTask>)task {
  NSURL *url = task.request.URL;
  NSData *d = context.loaded && [originOf(url) isEqual:originOf(context.baseURL)] ? [context.webExtension _apxFile:url.path] : nil;
  if (!d) return [task didFailWithError:[NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorFileDoesNotExist userInfo:@{NSURLErrorFailingURLErrorKey : url}]];
  NSString *type = [UTType typeWithFilenameExtension:url.pathExtension].preferredMIMEType ?: @"application/octet-stream";
  [task didReceiveResponse:[[NSURLResponse alloc] initWithURL:url MIMEType:type expectedContentLength:(NSInteger)d.length textEncodingName:[type hasPrefix:@"text/"] ? @"utf-8" : nil]];
  [task didReceiveData:d];
  [task didFinish];
}
- (void)webView:(WKWebView *)web stopURLSchemeTask:(id<WKURLSchemeTask>)task {}
@end

enum { kGranted, kDenied, kGrantedPatterns, kDeniedPatterns, kLists };
@implementation WKWebExtensionContext {
  NSMutableDictionary<id, NSDate *> *_lists[kLists];  // when each ends
  NSMutableArray<NSError *> *_wrong;
  NSMutableArray<id<WKWebExtensionWindow>> *_windows;
  NSMutableArray<id<WKWebExtensionTab>> *_tabs;
  NSHashTable<id<WKWebExtensionTab>> *_touched;  // tabs with a user gesture
  NSArray<WKWebExtensionCommand *> *_commands;
}
@synthesize baseURL = _baseURL, uniqueIdentifier = _uniqueIdentifier, focusedWindow = _focusedWindow, unsupportedAPIs = _unsupportedAPIs, inspectable = _inspectable;
+ (instancetype)contextForExtension:(WKWebExtension *)extension { return [[self alloc] initForExtension:extension]; }
- (instancetype)initForExtension:(WKWebExtension *)extension {
  if (!(self = [super init])) return nil;
  _webExtension = extension, _uniqueIdentifier = NSUUID.UUID.UUIDString.lowercaseString, _unsupportedAPIs = [NSSet set];
  _baseURL = [NSURL URLWithString:[NSString stringWithFormat:@"%@://%@/", kApxExtensionScheme, _uniqueIdentifier]];
  for (int i = 0; i < kLists; i++) _lists[i] = [NSMutableDictionary dictionary];
  _wrong = [NSMutableArray array], _windows = [NSMutableArray array], _tabs = [NSMutableArray array], _touched = [NSHashTable weakObjectsHashTable];
  NSMutableArray *commands = [NSMutableArray array];
  for (NSArray *parts in extension._apxCommands) [commands addObject:[[WKWebExtensionCommand alloc] initApx:parts context:self]];
  _commands = commands;
  return self;
}
// UNDOCUMENTED: what a setter does that is only allowed before the context is loaded.
- (void)_apxFree:(const char *)what { if (_loaded) [NSException raise:NSInternalInconsistencyException format:@"The %s of a web extension cannot be set while it is loaded", what]; }
- (void)setBaseURL:(NSURL *)url {
  [self _apxFree:"base URL"];
  if (!url.scheme || !url.host.length || [WKWebView handlesURLScheme:url.scheme]) [NSException raise:NSInvalidArgumentException format:@"%@ is no base URL for a web extension", url];
  _baseURL = [NSURL URLWithString:[originOf(url) stringByAppendingString:@"/"]];
}
- (void)setUniqueIdentifier:(NSString *)name { [self _apxFree:"identifier"], _uniqueIdentifier = [name copy]; }
- (void)setUnsupportedAPIs:(NSSet *)names { [self _apxFree:"unsupported APIs"], _unsupportedAPIs = [names copy] ?: [NSSet set]; }
- (NSArray<NSError *> *)errors { return [_webExtension.errors arrayByAddingObjectsFromArray:_wrong]; }
- (NSURL *)_apxPage:(NSString *)path { return path.length ? [NSURL URLWithString:path relativeToURL:_baseURL].absoluteURL : nil; }
- (NSURL *)optionsPageURL { return [self _apxPage:_webExtension._apxOptionsPage]; }
- (NSURL *)overrideNewTabPageURL { return [self _apxPage:_webExtension._apxNewTabPage]; }
- (WKWebViewConfiguration *)webViewConfiguration {
  WKWebExtensionControllerConfiguration *own = _webExtensionController.configuration;
  if (!own) return nil;
  WKWebViewConfiguration *c = own.webViewConfiguration;
  c.webExtensionController = _webExtensionController, c.websiteDataStore = own.defaultWebsiteDataStore;
  if (![c urlSchemeHandlerForURLScheme:_baseURL.scheme]) {
    APXExtensionPages *pages = [APXExtensionPages new];
    pages->context = self;
    [c setURLSchemeHandler:pages forURLScheme:_baseURL.scheme];
  }
  return c;
}

// ---- What it was given ----
static void tell(WKWebExtensionContext *c, int list, BOOL added, NSSet *which) {
  if (!which.count) return;
  NSNotificationName names[kLists][2] = {{WKWebExtensionContextGrantedPermissionsWereRemovedNotification, WKWebExtensionContextPermissionsWereGrantedNotification}, {WKWebExtensionContextDeniedPermissionsWereRemovedNotification, WKWebExtensionContextPermissionsWereDeniedNotification}, {WKWebExtensionContextGrantedPermissionMatchPatternsWereRemovedNotification, WKWebExtensionContextPermissionMatchPatternsWereGrantedNotification}, {WKWebExtensionContextDeniedPermissionMatchPatternsWereRemovedNotification, WKWebExtensionContextPermissionMatchPatternsWereDeniedNotification}};
  [NSNotificationCenter.defaultCenter postNotificationName:names[list][added] object:c userInfo:@{list < kGrantedPatterns ? WKWebExtensionContextNotificationUserInfoKeyPermissions : WKWebExtensionContextNotificationUserInfoKeyMatchPatterns : which}];
}
- (NSDictionary *)_apxLive:(int)list {  // without what has ended by now
  NSMutableSet *over = [NSMutableSet set];
  for (id k in _lists[list]) if (_lists[list][k].timeIntervalSinceNow <= 0) [over addObject:k];
  if (over.count) {
    [_lists[list] removeObjectsForKeys:over.allObjects];
    ApxOnMain(^{ tell(self, list, NO, over); });
  }
  return [_lists[list] copy];
}
- (void)_apxSet:(int)list to:(NSDictionary<id, NSDate *> *)all {
  NSMutableSet *was = [NSMutableSet setWithArray:[self _apxLive:list].allKeys], *now = [NSMutableSet set];
  [_lists[list] removeAllObjects];
  for (id k in all) if (all[k].timeIntervalSinceNow > 0) _lists[list][k] = all[k], [now addObject:k];
  NSMutableSet *added = [now mutableCopy], *gone = [was mutableCopy], *moved = [now mutableCopy];
  [added minusSet:was], [gone minusSet:now];
  // What is granted is no longer denied, and the other way round.
  [moved intersectSet:[NSSet setWithArray:_lists[list ^ 1].allKeys]];
  [_lists[list ^ 1] removeObjectsForKeys:moved.allObjects];
  tell(self, list ^ 1, NO, moved), tell(self, list, NO, gone), tell(self, list, YES, added);
}
- (void)_apxPut:(id)key status:(WKWebExtensionContextPermissionStatus)status lists:(int)first until:(NSDate *)date {
  if (status != WKWebExtensionContextPermissionStatusUnknown && status != WKWebExtensionContextPermissionStatusGrantedExplicitly && status != WKWebExtensionContextPermissionStatusDeniedExplicitly) [NSException raise:NSInvalidArgumentException format:@"A permission is granted or denied explicitly, or its status is unknown"];
  if (!key) return;
  int list = first + (status == WKWebExtensionContextPermissionStatusDeniedExplicitly);
  if (status == WKWebExtensionContextPermissionStatusUnknown) {
    for (int i = first; i < first + 2; i++) {
      NSMutableDictionary *all = [[self _apxLive:i] mutableCopy];
      [all removeObjectForKey:key], [self _apxSet:i to:all];
    }
    return;
  }
  NSMutableDictionary *all = [[self _apxLive:list] mutableCopy];
  all[key] = date ?: NSDate.distantFuture, [self _apxSet:list to:all];
}
- (NSDictionary *)grantedPermissions { return [self _apxLive:kGranted]; }
- (void)setGrantedPermissions:(NSDictionary *)all { [self _apxSet:kGranted to:all]; }
- (NSDictionary *)deniedPermissions { return [self _apxLive:kDenied]; }
- (void)setDeniedPermissions:(NSDictionary *)all { [self _apxSet:kDenied to:all]; }
- (NSDictionary *)grantedPermissionMatchPatterns { return [self _apxLive:kGrantedPatterns]; }
- (void)setGrantedPermissionMatchPatterns:(NSDictionary *)all { [self _apxSet:kGrantedPatterns to:all]; }
- (NSDictionary *)deniedPermissionMatchPatterns { return [self _apxLive:kDeniedPatterns]; }
- (void)setDeniedPermissionMatchPatterns:(NSDictionary *)all { [self _apxSet:kDeniedPatterns to:all]; }
- (NSSet *)currentPermissions { return [NSSet setWithArray:self.grantedPermissions.allKeys]; }
- (NSSet *)currentPermissionMatchPatterns { return [NSSet setWithArray:self.grantedPermissionMatchPatterns.allKeys]; }
- (BOOL)hasAccessToAllURLs {
  for (WKWebExtensionMatchPattern *p in self.currentPermissionMatchPatterns) if (p.matchesAllURLs) return YES;
  return NO;
}
- (BOOL)hasAccessToAllHosts {
  for (WKWebExtensionMatchPattern *p in self.currentPermissionMatchPatterns) if (p.matchesAllHosts) return YES;
  return NO;
}

static BOOL given(WKWebExtensionContextPermissionStatus s) { return s == WKWebExtensionContextPermissionStatusGrantedExplicitly || s == WKWebExtensionContextPermissionStatusGrantedImplicitly; }
- (WKWebExtensionContextPermissionStatus)permissionStatusForPermission:(NSString *)permission { return [self permissionStatusForPermission:permission inTab:nil]; }
- (WKWebExtensionContextPermissionStatus)permissionStatusForPermission:(NSString *)permission inTab:(id<WKWebExtensionTab>)tab {
  if (self.deniedPermissions[permission]) return WKWebExtensionContextPermissionStatusDeniedExplicitly;
  if (self.grantedPermissions[permission]) return WKWebExtensionContextPermissionStatusGrantedExplicitly;
  // With the user's gesture in a tab comes the right to know of that tab.
  if ([permission isEqual:WKWebExtensionPermissionTabs] && [self _apxActive:tab]) return WKWebExtensionContextPermissionStatusGrantedImplicitly;
  return [_webExtension.requestedPermissions containsObject:permission] ? WKWebExtensionContextPermissionStatusRequestedExplicitly : WKWebExtensionContextPermissionStatusUnknown;
}
- (BOOL)_apxActive:(id<WKWebExtensionTab>)tab {
  if (!tab || ![_touched containsObject:tab] || !self.grantedPermissions[WKWebExtensionPermissionActiveTab]) return NO;
  return ![tab respondsToSelector:@selector(shouldGrantPermissionsOnUserGestureForWebExtensionContext:)] || [tab shouldGrantPermissionsOnUserGestureForWebExtensionContext:self];
}
- (BOOL)hasPermission:(NSString *)permission { return [self hasPermission:permission inTab:nil]; }
- (BOOL)hasPermission:(NSString *)permission inTab:(id<WKWebExtensionTab>)tab { return given([self permissionStatusForPermission:permission inTab:tab]); }
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forPermission:(NSString *)permission { [self setPermissionStatus:status forPermission:permission expirationDate:nil]; }
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forPermission:(NSString *)permission expirationDate:(NSDate *)date { [self _apxPut:permission status:status lists:kGranted until:date]; }
// UNDOCUMENTED: the order. What was said of this very pattern counts more than what was said of a wider one, and a refusal more than a grant.
- (WKWebExtensionContextPermissionStatus)permissionStatusForMatchPattern:(WKWebExtensionMatchPattern *)pattern { return [self permissionStatusForMatchPattern:pattern inTab:nil]; }
- (WKWebExtensionContextPermissionStatus)permissionStatusForMatchPattern:(WKWebExtensionMatchPattern *)pattern inTab:(id<WKWebExtensionTab>)tab {
  NSDictionary *denied = self.deniedPermissionMatchPatterns, *granted = self.grantedPermissionMatchPatterns;
  if (denied[pattern]) return WKWebExtensionContextPermissionStatusDeniedExplicitly;
  if (granted[pattern]) return WKWebExtensionContextPermissionStatusGrantedExplicitly;
  return [self _apxImplied:^(WKWebExtensionMatchPattern *p) { return [p matchesPattern:pattern]; } asked:[_webExtension.allRequestedMatchPatterns containsObject:pattern] tab:tab];
}
- (WKWebExtensionContextPermissionStatus)_apxImplied:(BOOL (^)(WKWebExtensionMatchPattern *))fits asked:(BOOL)asked tab:(id<WKWebExtensionTab>)tab {
  if ([tab respondsToSelector:@selector(shouldBypassPermissionsForWebExtensionContext:)] && [tab shouldBypassPermissionsForWebExtensionContext:self]) return WKWebExtensionContextPermissionStatusGrantedImplicitly;
  for (WKWebExtensionMatchPattern *p in self.deniedPermissionMatchPatterns) if (fits(p)) return WKWebExtensionContextPermissionStatusDeniedImplicitly;
  for (WKWebExtensionMatchPattern *p in self.grantedPermissionMatchPatterns) if (fits(p)) return WKWebExtensionContextPermissionStatusGrantedImplicitly;
  if (asked) return WKWebExtensionContextPermissionStatusRequestedExplicitly;
  for (WKWebExtensionMatchPattern *p in _webExtension.allRequestedMatchPatterns) if (fits(p)) return WKWebExtensionContextPermissionStatusRequestedImplicitly;
  return _hasRequestedOptionalAccessToAllHosts ? WKWebExtensionContextPermissionStatusRequestedImplicitly : WKWebExtensionContextPermissionStatusUnknown;
}
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forMatchPattern:(WKWebExtensionMatchPattern *)pattern { [self setPermissionStatus:status forMatchPattern:pattern expirationDate:nil]; }
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forMatchPattern:(WKWebExtensionMatchPattern *)pattern expirationDate:(NSDate *)date { [self _apxPut:pattern status:status lists:kGrantedPatterns until:date]; }
static WKWebExtensionMatchPattern *patternOf(NSURL *url) { return url.host.length ? [[WKWebExtensionMatchPattern alloc] initWithScheme:url.scheme host:url.host path:@"/*" error:NULL] : nil; }  // UNDOCUMENTED: all of its host
- (WKWebExtensionContextPermissionStatus)permissionStatusForURL:(NSURL *)url { return [self permissionStatusForURL:url inTab:nil]; }
- (WKWebExtensionContextPermissionStatus)permissionStatusForURL:(NSURL *)url inTab:(id<WKWebExtensionTab>)tab {
  if ([originOf(url) isEqual:originOf(_baseURL)]) return WKWebExtensionContextPermissionStatusGrantedImplicitly;  // its own pages
  WKWebExtensionMatchPattern *own = patternOf(url);
  if (own && self.deniedPermissionMatchPatterns[own]) return WKWebExtensionContextPermissionStatusDeniedExplicitly;
  if (own && self.grantedPermissionMatchPatterns[own]) {
    for (WKWebExtensionMatchPattern *p in self.deniedPermissionMatchPatterns) if ([p matchesURL:url] && ![p matchesPattern:own]) return WKWebExtensionContextPermissionStatusDeniedImplicitly;  // of a part of the host
    return WKWebExtensionContextPermissionStatusGrantedExplicitly;
  }
  WKWebExtensionContextPermissionStatus s = [self _apxImplied:^(WKWebExtensionMatchPattern *p) { return [p matchesURL:url]; } asked:own && [_webExtension.allRequestedMatchPatterns containsObject:own] tab:tab];
  if (given(s) || s == WKWebExtensionContextPermissionStatusDeniedImplicitly || ![self _apxActive:tab] || ![tab respondsToSelector:@selector(urlForWebExtensionContext:)]) return s;
  return own && [patternOf([tab urlForWebExtensionContext:self]) isEqual:own] ? WKWebExtensionContextPermissionStatusGrantedImplicitly : s;
}
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forURL:(NSURL *)url { [self setPermissionStatus:status forURL:url expirationDate:nil]; }
- (void)setPermissionStatus:(WKWebExtensionContextPermissionStatus)status forURL:(NSURL *)url expirationDate:(NSDate *)date { [self _apxPut:patternOf(url) status:status lists:kGrantedPatterns until:date]; }
- (BOOL)hasAccessToURL:(NSURL *)url { return [self hasAccessToURL:url inTab:nil]; }
- (BOOL)hasAccessToURL:(NSURL *)url inTab:(id<WKWebExtensionTab>)tab { return given([self permissionStatusForURL:url inTab:tab]); }
- (BOOL)hasInjectedContent { return _webExtension.hasInjectedContent; }
- (BOOL)hasContentModificationRules { return _webExtension.hasContentModificationRules; }
- (BOOL)hasInjectedContentForURL:(NSURL *)url {
  BOOL (^any)(NSSet *) = ^BOOL(NSSet *all) {
    for (WKWebExtensionMatchPattern *p in all) if ([p matchesURL:url]) return YES;
    return NO;
  };
  for (NSArray<NSSet *> *one in _webExtension._apxInjected) if (any(one[0]) && !any(one[1])) return YES;
  return NO;
}

// ---- What would run ----
- (void)loadBackgroundContentWithCompletionHandler:(void (^)(NSError *))handler {
  NSError *e = !_webExtension.hasBackgroundContent ? problem(WKWebExtensionContextErrorNoBackgroundContent, @"The web extension has no background content") :
      !_loaded ? problem(WKWebExtensionContextErrorNotLoaded, @"The web extension is not loaded") : problem(WKWebExtensionContextErrorBackgroundContentFailedToLoad, @"Background content of web extensions does not run here");
  ApxOnMain(^{ handler(e); });
}
- (WKWebExtensionAction *)actionForTab:(id<WKWebExtensionTab>)tab { return [[WKWebExtensionAction alloc] initApxContext:self tab:tab]; }
- (void)performActionForTab:(id<WKWebExtensionTab>)tab {
  if (tab) [self userGesturePerformedInTab:tab];
  apx_gap("WebKit: the scripts of a web extension do not run: a command or its button does nothing");
}
- (NSArray<WKWebExtensionCommand *> *)commands { return _commands; }
- (void)performCommand:(WKWebExtensionCommand *)command { apx_gap("WebKit: the scripts of a web extension do not run: a command or its button does nothing"); }
- (BOOL)performCommandForKeyCommand:(UIKeyCommand *)key {
  for (WKWebExtensionCommand *c in _commands) {
    if (![c.activationKey isEqual:key.input] || c.modifierFlags != key.modifierFlags) continue;
    [self performCommand:c];
    return NO;  // found, and yet not performed
  }
  return NO;
}
- (NSArray<UIMenuElement *> *)menuItemsForTab:(id<WKWebExtensionTab>)tab { return @[]; }  // scripts make them
- (void)userGesturePerformedInTab:(id<WKWebExtensionTab>)tab { [_touched addObject:tab]; }
- (BOOL)hasActiveUserGestureInTab:(id<WKWebExtensionTab>)tab { return [_touched containsObject:tab]; }
- (void)clearUserGestureInTab:(id<WKWebExtensionTab>)tab { [_touched removeObject:tab]; }

// ---- Windows and tabs ----
- (BOOL)_apxSees:(id<WKWebExtensionWindow>)w { return _hasAccessToPrivateData || ![w respondsToSelector:@selector(isPrivateForWebExtensionContext:)] || ![w isPrivateForWebExtensionContext:self]; }
- (BOOL)_apxSeesTab:(id<WKWebExtensionTab>)t {
  id<WKWebExtensionWindow> w = [t respondsToSelector:@selector(windowForWebExtensionContext:)] ? [t windowForWebExtensionContext:self] : nil;
  for (id<WKWebExtensionWindow> one in w ? nil : _windows) if ([[self _apxTabsOf:one] containsObject:t]) w = one;  // the tab need not know
  return !w || [self _apxSees:w];
}
- (NSArray *)openWindows { return [_windows filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id w, NSDictionary *b) { return [self _apxSees:w]; }]]; }
- (NSSet *)openTabs { return [NSSet setWithArray:[_tabs filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(id t, NSDictionary *b) { return [self _apxSeesTab:t]; }]]]; }
- (id<WKWebExtensionWindow>)focusedWindow {
  id<WKWebExtensionWindow> w = _focusedWindow;
  return w && [self _apxSees:w] ? w : nil;
}
- (NSArray *)_apxTabsOf:(id<WKWebExtensionWindow>)w { return [w respondsToSelector:@selector(tabsForWebExtensionContext:)] ? [w tabsForWebExtensionContext:self] : @[]; }
- (void)didOpenWindow:(id<WKWebExtensionWindow>)w {
  if (![_windows containsObject:w]) [_windows addObject:w];
  for (id<WKWebExtensionTab> t in [self _apxTabsOf:w]) [self didOpenTab:t];
}
- (void)didCloseWindow:(id<WKWebExtensionWindow>)w {
  for (id<WKWebExtensionTab> t in [self _apxTabsOf:w]) [self didCloseTab:t windowIsClosing:YES];
  [_windows removeObject:w];
  if (_focusedWindow == w) _focusedWindow = nil;
}
- (void)didFocusWindow:(id<WKWebExtensionWindow>)w { _focusedWindow = w; }
- (void)didOpenTab:(id<WKWebExtensionTab>)t { if (![_tabs containsObject:t]) [_tabs addObject:t]; }
- (void)didCloseTab:(id<WKWebExtensionTab>)t windowIsClosing:(BOOL)closing { [_tabs removeObject:t], [_touched removeObject:t]; }
- (void)didReplaceTab:(id<WKWebExtensionTab>)old withTab:(id<WKWebExtensionTab>)t { [self didCloseTab:old windowIsClosing:NO], [self didOpenTab:t]; }
// These would only be events for the scripts; a tab that is told of is open.
- (void)didActivateTab:(id<WKWebExtensionTab>)t previousActiveTab:(id<WKWebExtensionTab>)old { [self didOpenTab:t]; }
- (void)didSelectTabs:(NSArray<id<WKWebExtensionTab>> *)all { for (id<WKWebExtensionTab> t in all) [self didOpenTab:t]; }
- (void)didDeselectTabs:(NSArray<id<WKWebExtensionTab>> *)all {}
- (void)didMoveTab:(id<WKWebExtensionTab>)t fromIndex:(NSUInteger)i inWindow:(id<WKWebExtensionWindow>)w {}
- (void)didChangeTabProperties:(WKWebExtensionTabChangedProperties)which forTab:(id<WKWebExtensionTab>)t {
  if (which & WKWebExtensionTabChangedPropertiesURL) [self clearUserGestureInTab:t];
}
- (void)_apxLoadIn:(WKWebExtensionController *)controller {
  _webExtensionController = controller, _loaded = controller != nil;
  [_windows removeAllObjects], [_tabs removeAllObjects], [_touched removeAllObjects], _focusedWindow = nil;
  if (_wrong.count) [_wrong removeAllObjects], [NSNotificationCenter.defaultCenter postNotificationName:WKWebExtensionContextErrorsDidUpdateNotification object:self];
  if (!controller) return;
  id<WKWebExtensionControllerDelegate> d = controller.delegate;
  if ([d respondsToSelector:@selector(webExtensionController:openWindowsForExtensionContext:)]) for (id w in [d webExtensionController:controller openWindowsForExtensionContext:self]) [self didOpenWindow:w];
  _focusedWindow = [d respondsToSelector:@selector(webExtensionController:focusedWindowForExtensionContext:)] ? [d webExtensionController:controller focusedWindowForExtensionContext:self] : _windows.firstObject;
  if (!_webExtension.hasBackgroundContent && !self.hasInjectedContent && !self.hasContentModificationRules) return;
  apx_gap("WebKit: the background content, injected scripts and rules of a web extension do not run: only its manifest, permissions and pages are there");
  if (!_webExtension.hasBackgroundContent) return;
  [_wrong addObject:problem(WKWebExtensionContextErrorBackgroundContentFailedToLoad, @"Background content of web extensions does not run here")];
  [NSNotificationCenter.defaultCenter postNotificationName:WKWebExtensionContextErrorsDidUpdateNotification object:self];
}
@end

// ---- Controllers ----
@implementation WKWebExtensionControllerConfiguration
@synthesize webViewConfiguration = _webViewConfiguration, defaultWebsiteDataStore = _defaultWebsiteDataStore;
+ (instancetype)_apxMade:(BOOL)persistent identifier:(NSUUID *)name {
  WKWebExtensionControllerConfiguration *c = [super new];
  c->_persistent = persistent, c->_identifier = [name copy];
  return c;
}
+ (instancetype)defaultConfiguration { return [self _apxMade:YES identifier:nil]; }
+ (instancetype)nonPersistentConfiguration { return [self _apxMade:NO identifier:nil]; }
+ (instancetype)configurationWithIdentifier:(NSUUID *)identifier { return [self _apxMade:YES identifier:identifier]; }
- (WKWebViewConfiguration *)webViewConfiguration { return [_webViewConfiguration ?: [WKWebViewConfiguration new] copy]; }
- (void)setWebViewConfiguration:(WKWebViewConfiguration *)c { _webViewConfiguration = [c copy]; }
- (WKWebsiteDataStore *)defaultWebsiteDataStore { return _defaultWebsiteDataStore ?: _persistent ? _defaultWebsiteDataStore ?: WKWebsiteDataStore.defaultDataStore : (_defaultWebsiteDataStore = WKWebsiteDataStore.nonPersistentDataStore); }
- (void)setDefaultWebsiteDataStore:(WKWebsiteDataStore *)s { _defaultWebsiteDataStore = s; }
- (id)copyWithZone:(NSZone *)z {
  WKWebExtensionControllerConfiguration *c = [self.class _apxMade:_persistent identifier:_identifier];
  c->_webViewConfiguration = [_webViewConfiguration copy], c->_defaultWebsiteDataStore = self.defaultWebsiteDataStore;
  return c;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self.class _apxMade:[c decodeBoolForKey:@"persistent"] identifier:[c decodeObjectOfClass:NSUUID.class forKey:@"identifier"]]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeBool:_persistent forKey:@"persistent"], [c encodeObject:_identifier forKey:@"identifier"]; }
@end
@implementation WKWebExtensionController {
  NSMutableArray<WKWebExtensionContext *> *_all;
}
@synthesize configuration = _configuration;
- (instancetype)init { return [self initWithConfiguration:[WKWebExtensionControllerConfiguration defaultConfiguration]]; }
- (instancetype)initWithConfiguration:(WKWebExtensionControllerConfiguration *)configuration {
  if ((self = [super init])) _configuration = [configuration copy], _all = [NSMutableArray array];
  return self;
}
- (WKWebExtensionControllerConfiguration *)configuration { return [_configuration copy]; }
- (NSSet *)extensionContexts { return [NSSet setWithArray:_all]; }
- (NSSet *)extensions { return [NSSet setWithArray:[_all valueForKey:@"webExtension"]]; }
- (BOOL)loadExtensionContext:(WKWebExtensionContext *)context error:(NSError **)error {
  NSError *e = context.loaded ? problem(WKWebExtensionContextErrorAlreadyLoaded, @"The web extension is loaded already") : nil;
  for (WKWebExtensionContext *c in _all) {
    if (!e && [originOf(c.baseURL) isEqual:originOf(context.baseURL)]) e = problem(WKWebExtensionContextErrorBaseURLAlreadyInUse, @"Another web extension has this base URL");
    if (!e && [c.uniqueIdentifier isEqual:context.uniqueIdentifier]) e = problem(WKWebExtensionContextErrorAlreadyLoaded, @"A web extension with this identifier is loaded already");
  }
  if (error) *error = e;
  if (e) return NO;
  [_all addObject:context], [context _apxLoadIn:self];
  return YES;
}
- (BOOL)unloadExtensionContext:(WKWebExtensionContext *)context error:(NSError **)error {
  BOOL here = [_all containsObject:context];
  if (error) *error = here ? nil : problem(WKWebExtensionContextErrorNotLoaded, @"The web extension is not loaded");
  if (here) [_all removeObject:context], [context _apxLoadIn:nil];
  return here;
}
- (WKWebExtensionContext *)extensionContextForExtension:(WKWebExtension *)extension {
  for (WKWebExtensionContext *c in _all) if (c.webExtension == extension) return c;
  return nil;
}
- (WKWebExtensionContext *)extensionContextForURL:(NSURL *)url {
  for (WKWebExtensionContext *c in _all) if ([originOf(c.baseURL) isEqual:originOf(url)]) return c;
  return nil;
}
+ (NSSet *)allExtensionDataTypes { return [NSSet setWithObjects:WKWebExtensionDataTypeLocal, WKWebExtensionDataTypeSession, WKWebExtensionDataTypeSynchronized, nil]; }
- (void)fetchDataRecordsOfTypes:(NSSet *)types completionHandler:(void (^)(NSArray<WKWebExtensionDataRecord *> *))handler { ApxOnMain(^{ handler(@[]); }); }
- (void)fetchDataRecordOfTypes:(NSSet *)types forExtensionContext:(WKWebExtensionContext *)context completionHandler:(void (^)(WKWebExtensionDataRecord *))handler { ApxOnMain(^{ handler(nil); }); }
- (void)removeDataOfTypes:(NSSet *)types fromDataRecords:(NSArray *)records completionHandler:(void (^)(void))handler { ApxOnMain(handler); }
- (void)didOpenWindow:(id<WKWebExtensionWindow>)w { for (WKWebExtensionContext *c in _all) [c didOpenWindow:w]; }
- (void)didCloseWindow:(id<WKWebExtensionWindow>)w { for (WKWebExtensionContext *c in _all) [c didCloseWindow:w]; }
- (void)didFocusWindow:(id<WKWebExtensionWindow>)w { for (WKWebExtensionContext *c in _all) [c didFocusWindow:w]; }
- (void)didOpenTab:(id<WKWebExtensionTab>)t { for (WKWebExtensionContext *c in _all) [c didOpenTab:t]; }
- (void)didCloseTab:(id<WKWebExtensionTab>)t windowIsClosing:(BOOL)closing { for (WKWebExtensionContext *c in _all) [c didCloseTab:t windowIsClosing:closing]; }
- (void)didActivateTab:(id<WKWebExtensionTab>)t previousActiveTab:(id<WKWebExtensionTab>)old { for (WKWebExtensionContext *c in _all) [c didActivateTab:t previousActiveTab:old]; }
- (void)didSelectTabs:(NSArray<id<WKWebExtensionTab>> *)all { for (WKWebExtensionContext *c in _all) [c didSelectTabs:all]; }
- (void)didDeselectTabs:(NSArray<id<WKWebExtensionTab>> *)all { for (WKWebExtensionContext *c in _all) [c didDeselectTabs:all]; }
- (void)didMoveTab:(id<WKWebExtensionTab>)t fromIndex:(NSUInteger)i inWindow:(id<WKWebExtensionWindow>)w { for (WKWebExtensionContext *c in _all) [c didMoveTab:t fromIndex:i inWindow:w]; }
- (void)didReplaceTab:(id<WKWebExtensionTab>)old withTab:(id<WKWebExtensionTab>)t { for (WKWebExtensionContext *c in _all) [c didReplaceTab:old withTab:t]; }
- (void)didChangeTabProperties:(WKWebExtensionTabChangedProperties)which forTab:(id<WKWebExtensionTab>)t { for (WKWebExtensionContext *c in _all) [c didChangeTabProperties:which forTab:t]; }
@end
