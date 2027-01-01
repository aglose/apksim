#import "WebEngine_Private.h"

NSErrorDomain const WKErrorDomain = @"WKErrorDomain";
NSString *const WKWebsiteDataTypeDiskCache = @"WKWebsiteDataTypeDiskCache",
                *const WKWebsiteDataTypeMemoryCache = @"WKWebsiteDataTypeMemoryCache",
                *const WKWebsiteDataTypeCookies = @"WKWebsiteDataTypeCookies",
                *const WKWebsiteDataTypeLocalStorage = @"WKWebsiteDataTypeLocalStorage",
                *const WKWebsiteDataTypeSessionStorage = @"WKWebsiteDataTypeSessionStorage";
NSString *const WKWebsiteDataTypeFetchCache = @"WKWebsiteDataTypeFetchCache",
                *const WKWebsiteDataTypeFileSystem = @"WKWebsiteDataTypeFileSystem",
                *const WKWebsiteDataTypeHashSalt = @"WKWebsiteDataTypeHashSalt",
                *const WKWebsiteDataTypeIndexedDBDatabases = @"WKWebsiteDataTypeIndexedDBDatabases",
                *const WKWebsiteDataTypeMediaKeys = @"WKWebsiteDataTypeMediaKeys",
                *const WKWebsiteDataTypeOfflineWebApplicationCache = @"WKWebsiteDataTypeOfflineWebApplicationCache",
                *const WKWebsiteDataTypeSearchFieldRecentSearches = @"WKWebsiteDataTypeSearchFieldRecentSearches",
                *const WKWebsiteDataTypeServiceWorkerRegistrations = @"WKWebsiteDataTypeServiceWorkerRegistrations",
                *const WKWebsiteDataTypeWebSQLDatabases = @"WKWebsiteDataTypeWebSQLDatabases";

// Private on iOS too, and set by many apps with setValue:forKey:; declared in WebEngine_Private.h and forwarded to the web engine.

@implementation WKPreferences
- (instancetype)init {
  if ((self = [super init])) _javaScriptEnabled = _fraudulentWebsiteWarningEnabled = _textInteractionEnabled = _siteSpecificQuirksModeEnabled = YES;
  return self;
}
@end
@implementation WKWebpagePreferences
- (instancetype)init {
  if ((self = [super init])) _allowsContentJavaScript = YES;
  return self;
}
@end
@implementation WKProcessPool
@end
@implementation WKContentWorld
+ (WKContentWorld *)worldWithName:(NSString *)name {
  static NSMutableDictionary *worlds;
  @synchronized(self) {
    if (!worlds) worlds = [NSMutableDictionary dictionary];
    WKContentWorld *world = worlds[name ?: @""];
    if (!world) {
      world = worlds[name ?: @""] = [self new];
      world->_name = [name copy];
    }
    return world;
  }
}
+ (WKContentWorld *)pageWorld {
  static WKContentWorld *world;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ world = [self new]; });
  return world;
}
+ (WKContentWorld *)defaultClientWorld {
  static WKContentWorld *world;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ world = [self new]; });
  return world;
}
@end
@implementation WKUserScript
- (instancetype)initWithSource:(NSString *)source
                 injectionTime:(WKUserScriptInjectionTime)time
              forMainFrameOnly:(BOOL)main {
  return [self initWithSource:source injectionTime:time forMainFrameOnly:main inContentWorld:WKContentWorld.pageWorld];
}
- (instancetype)initWithSource:(NSString *)source
                 injectionTime:(WKUserScriptInjectionTime)time
              forMainFrameOnly:(BOOL)main
                inContentWorld:(WKContentWorld *)world {
  if ((self = [super init])) {
    __apxWorld = world;
    _source = [source copy];
    _injectionTime = time;
    _forMainFrameOnly = main;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation WKScriptMessage
@end
@implementation WKUserContentController {
  NSMutableSet *_ruleLists;
  NSMutableArray *_scripts;
  NSMutableDictionary *_handlers;
}
- (instancetype)init {
  if ((self = [super init])) {
    _scripts = [NSMutableArray array];
    _handlers = [NSMutableDictionary dictionary];
    _ruleLists = [NSMutableSet set];
    __apxPages = [NSHashTable weakObjectsHashTable];
  }
  return self;
}
- (NSArray *)userScripts { return [_scripts copy]; }
- (void)_apxHandlersChanged { for (APXWebPage *p in __apxPages.allObjects) [p handlersChanged]; }
- (void)addUserScript:(WKUserScript *)script {
  [_scripts addObject:script];
  for (APXWebPage *p in __apxPages.allObjects) [p scriptsChanged];
}
- (void)removeAllUserScripts {
  [_scripts removeAllObjects];
  for (APXWebPage *p in __apxPages.allObjects) [p scriptsChanged];
}
- (NSArray<NSArray *> *)_apxAllHandlers {
  NSMutableArray *all = [NSMutableArray array];
  [_handlers enumerateKeysAndObjectsUsingBlock:^(NSArray *key, NSArray *handler, BOOL *stop) { [all addObject:@[key[1], [key[0] nonretainedObjectValue], handler[1]]]; }];
  return all;
}
static id handler_key(NSString *name, WKContentWorld *world) { return @[[NSValue valueWithNonretainedObject:world], name]; }
- (id)_apxHandler:(NSString *)name world:(WKContentWorld *)world replies:(BOOL *)replies {
  NSArray *handler = _handlers[handler_key(name, world)];
  if (replies) *replies = [handler[1] boolValue];
  return handler[0];
}
- (void)_apxAdd:(id)handler replies:(BOOL)replies world:(WKContentWorld *)world name:(NSString *)name {
  id key = handler_key(name, world);
  if (_handlers[key])
    [NSException raise:NSInvalidArgumentException
                format:@"Attempt to add script message handler with name '%@' when one already exists.", name];
  _handlers[key] = @[handler, @(replies)];
  [self _apxHandlersChanged];
}
- (void)addScriptMessageHandler:(id<WKScriptMessageHandler>)handler name:(NSString *)name {
  [self _apxAdd:handler replies:NO world:WKContentWorld.pageWorld name:name];
}
- (void)addScriptMessageHandler:(id<WKScriptMessageHandler>)handler contentWorld:(WKContentWorld *)world name:(NSString *)name {
  [self _apxAdd:handler replies:NO world:world name:name];
}
- (void)addScriptMessageHandlerWithReply:(id<WKScriptMessageHandlerWithReply>)handler contentWorld:(WKContentWorld *)world name:(NSString *)name {
  [self _apxAdd:handler replies:YES world:world name:name];
}
- (void)removeScriptMessageHandlerForName:(NSString *)name { [self removeScriptMessageHandlerForName:name contentWorld:WKContentWorld.pageWorld]; }
- (void)removeScriptMessageHandlerForName:(NSString *)name contentWorld:(WKContentWorld *)world {
  [_handlers removeObjectForKey:handler_key(name, world)];
  [self _apxHandlersChanged];
}
- (void)removeAllScriptMessageHandlersFromContentWorld:(WKContentWorld *)world {
  for (NSArray *key in _handlers.allKeys) if ([key[0] nonretainedObjectValue] == world) [_handlers removeObjectForKey:key];
  [self _apxHandlersChanged];
}
- (void)removeAllScriptMessageHandlers {
  [_handlers removeAllObjects];
  [self _apxHandlersChanged];
}
- (NSArray<WKContentRuleList *> *)_apxRuleLists { return [_ruleLists copy]; }
- (void)_apxFiltersChanged { for (APXWebPage *p in __apxPages.allObjects) [p filtersChanged]; }
- (void)addContentRuleList:(WKContentRuleList *)list {
  if (!list) return;
  [_ruleLists addObject:list];
  [self _apxFiltersChanged];
}
- (void)removeContentRuleList:(WKContentRuleList *)list {
  [_ruleLists removeObject:list];
  [self _apxFiltersChanged];
}
- (void)removeAllContentRuleLists {
  [_ruleLists removeAllObjects];
  [self _apxFiltersChanged];
}
@end
@implementation APXSchemeTask {
  void (^_steps)(NSURLResponse *, NSData *, NSError *, BOOL);
  void (^_finished)(NSURLResponse *, NSData *, NSError *);
  NSURLResponse *_response;
  NSMutableData *_data;
  enum { ApxTaskRuns, ApxTaskDone, ApxTaskStopped, ApxTaskAbandoned } _state;
}
@synthesize request = _request;
- (instancetype)initWithRequest:(NSURLRequest *)request finished:(void (^)(NSURLResponse *, NSData *, NSError *))finished {
  if ((self = [super init])) {
    _request = [request copy];
    _finished = [finished copy];
    _data = [NSMutableData data];
  }
  return self;
}
- (instancetype)initWithRequest:(NSURLRequest *)request steps:(void (^)(NSURLResponse *, NSData *, NSError *, BOOL))steps {
  if ((self = [super init])) {
    _request = [request copy];
    _steps = [steps copy];
  }
  return self;
}
// UNDOCUMENTED which exception it is.
- (BOOL)_apxRuns:(BOOL)needsResponse {
  if (_state == ApxTaskAbandoned) return NO;
  if (_state != ApxTaskRuns)
    [NSException raise:NSInternalInconsistencyException format:_state == ApxTaskDone ? @"This task has already completed" : @"This task has already been stopped"];
  if (needsResponse && !_response) [NSException raise:NSInternalInconsistencyException format:@"This task has not been sent a response"];
  return YES;
}
- (void)_apxEnd:(NSError *)error {
  _state = ApxTaskDone;
  if (_steps) {
    _steps(nil, nil, error, YES);
    _steps = nil;
    return;
  }
  void (^finished)(NSURLResponse *, NSData *, NSError *) = _finished;
  _finished = nil;
  NSURLResponse *response = _response;
  NSData *data = _data;
  ApxOnMain(^{ finished(error ? nil : response, data, error); });
}
- (void)didReceiveResponse:(NSURLResponse *)response { @synchronized(self) { if ([self _apxRuns:NO]) { if (_steps && !_response) _steps(response, nil, nil, NO); _response = [response copy]; } } }
- (void)didReceiveData:(NSData *)data { @synchronized(self) { if ([self _apxRuns:YES] && data) { if (_steps) _steps(nil, data, nil, NO); else [_data appendData:data]; } } }
- (void)didFinish { @synchronized(self) { if ([self _apxRuns:YES]) [self _apxEnd:nil]; } }
- (void)didFailWithError:(NSError *)error {
  @synchronized(self) {
    if ([self _apxRuns:NO]) [self _apxEnd:error ?: [NSError errorWithDomain:NSURLErrorDomain code:NSURLErrorUnknown userInfo:nil]];
  }
}
- (BOOL)stop {
  @synchronized(self) {
    if (_state != ApxTaskRuns) return NO;
    _state = ApxTaskStopped;
    _finished = nil;
    _steps = nil;
    return YES;
  }
}
- (void)abandon {
  @synchronized(self) {
    if (_state == ApxTaskRuns) _state = ApxTaskAbandoned;
    _finished = nil;
    _steps = nil;
  }
}
@end
@implementation WKWebViewConfiguration {
  NSMutableDictionary<NSString *, id<WKURLSchemeHandler>> *_schemes;
}
static BOOL is_scheme(NSString *s) { return [s rangeOfString:@"^[A-Za-z][A-Za-z0-9+.-]*$" options:NSRegularExpressionSearch].length == s.length && s.length; }
- (void)setURLSchemeHandler:(id<WKURLSchemeHandler>)handler forURLScheme:(NSString *)scheme {
  if (!is_scheme(scheme)) [NSException raise:NSInvalidArgumentException format:@"'%@' is not a valid URL scheme", scheme];
  if ([WKWebView handlesURLScheme:scheme]) [NSException raise:NSInvalidArgumentException format:@"'%@' is a URL scheme that WKWebView handles natively", scheme];
  NSString *key = scheme.lowercaseString;
  // "It is a programmer error to call this method more than once for the same scheme." UNDOCUMENTED what `nil` is for: nothing is registered.
  if (_schemes[key]) [NSException raise:NSInvalidArgumentException format:@"URL scheme '%@' already has a registered URL scheme handler", scheme];
  if (!_schemes) _schemes = [NSMutableDictionary dictionary];
  _schemes[key] = handler;
}
- (NSArray<NSString *> *)_apxSchemes { return _schemes.allKeys ?: @[]; }
- (id<WKURLSchemeHandler>)urlSchemeHandlerForURLScheme:(NSString *)scheme { return scheme ? _schemes[scheme.lowercaseString] : nil; }
- (instancetype)init {
  if ((self = [super init])) {
    _processPool = [WKProcessPool new];
    _preferences = [WKPreferences new];
    _userContentController = [WKUserContentController new];
    _websiteDataStore = [WKWebsiteDataStore defaultDataStore];
    _defaultWebpagePreferences = [WKWebpagePreferences new];
    _allowsAirPlayForMediaPlayback = _allowsPictureInPictureMediaPlayback = YES;
    _upgradeKnownHostsToHTTPS = YES;
    _mediaTypesRequiringUserActionForPlayback = WKAudiovisualMediaTypeAll;
  }
  return self;
}
- (void)setDefaultWebpagePreferences:(WKWebpagePreferences *)p { _defaultWebpagePreferences = p; }
- (id)copyWithZone:(NSZone *)zone {
  WKWebViewConfiguration *c = [WKWebViewConfiguration new];
  c.processPool = _processPool;
  c.preferences = _preferences;
  c.userContentController = _userContentController;
  c.websiteDataStore = _websiteDataStore;
  c.defaultWebpagePreferences = _defaultWebpagePreferences;
  c.applicationNameForUserAgent = _applicationNameForUserAgent;
  c.suppressesIncrementalRendering = _suppressesIncrementalRendering;
  c.allowsInlineMediaPlayback = _allowsInlineMediaPlayback;
  c.allowsAirPlayForMediaPlayback = _allowsAirPlayForMediaPlayback;
  c.allowsPictureInPictureMediaPlayback = _allowsPictureInPictureMediaPlayback;
  c.mediaTypesRequiringUserActionForPlayback = _mediaTypesRequiringUserActionForPlayback;
  c.dataDetectorTypes = _dataDetectorTypes;
  c.webExtensionController = _webExtensionController;
  c.limitsNavigationsToAppBoundDomains = _limitsNavigationsToAppBoundDomains;
  c.upgradeKnownHostsToHTTPS = _upgradeKnownHostsToHTTPS;
  c.allowUniversalAccessFromFileURLs = _allowUniversalAccessFromFileURLs;
  c->_schemes = [_schemes mutableCopy];
  c._apxOpener = self._apxOpener;
  return c;
}
@end

@implementation WKSecurityOrigin
+ (WKSecurityOrigin *)_apxOriginOf:(NSString *)address {
  WKSecurityOrigin *o = [self new];
  NSURL *url = [NSURL URLWithString:address];
  NSString *scheme = url.scheme.lowercaseString;
  BOOL named = url.host.length || [scheme isEqual:@"file"];  // data: and about: have none
  o->_protocol = named ? scheme : @"";
  o->_host = named ? url.host.lowercaseString ?: @"" : @"";
  NSInteger port = url.port.integerValue;
  o->_port = !named || ([scheme isEqual:@"http"] && port == 80) || ([scheme isEqual:@"https"] && port == 443) ? 0 : port;
  return o;
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; protocol = %@; host = %@; port = %ld>", self.class, self, _protocol, _host, (long)_port]; }
@end
@implementation WKSnapshotConfiguration
- (instancetype)init {
  if ((self = [super init])) {
    _rect = CGRectNull;
    _afterScreenUpdates = YES;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  WKSnapshotConfiguration *c = [[self class] new];
  c.rect = _rect;
  c.snapshotWidth = _snapshotWidth;
  c.afterScreenUpdates = _afterScreenUpdates;
  return c;
}
@end
@implementation WKPDFConfiguration
- (instancetype)init {
  if ((self = [super init])) _rect = CGRectNull;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  WKPDFConfiguration *c = [[self class] new];
  c.rect = _rect;
  c.allowTransparentBackground = _allowTransparentBackground;
  return c;
}
@end
@implementation WKFindConfiguration
- (instancetype)init {
  if ((self = [super init])) _wraps = YES;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  WKFindConfiguration *c = [[self class] new];
  c.backwards = _backwards;
  c.caseSensitive = _caseSensitive;
  c.wraps = _wraps;
  return c;
}
@end
@implementation WKFindResult
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation WKFrameInfo
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation WKNavigation
@end
@implementation WKNavigationAction
@end
@implementation WKNavigationResponse
@end
@implementation WKWindowFeatures
@end
@implementation WKBackForwardListItem
@end
@implementation WKBackForwardList
- (instancetype)init {
  if ((self = [super init])) {
    _items = [NSMutableArray array];
    _index = -1;
  }
  return self;
}
- (WKBackForwardListItem *)itemAtIndex:(NSInteger)i {
  i += _index;
  return i >= 0 && i < (NSInteger)_items.count ? _items[i] : nil;
}
- (WKBackForwardListItem *)currentItem { return [self itemAtIndex:0]; }
- (WKBackForwardListItem *)backItem { return [self itemAtIndex:-1]; }
- (WKBackForwardListItem *)forwardItem { return [self itemAtIndex:1]; }
- (NSArray *)backList { return _index > 0 ? [_items subarrayWithRange:NSMakeRange(0, _index)] : @[]; }
- (NSArray *)forwardList {
  NSUInteger from = _index + 1;
  return from < _items.count ? [_items subarrayWithRange:NSMakeRange(from, _items.count - from)] : @[];
}
@end
