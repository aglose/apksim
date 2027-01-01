// A web extension: what its manifest.json says (https://developer.mozilla.org/docs/Mozilla/Add-ons/WebExtensions/manifest.json), in the user's language.
#import "WebExtension_Private.h"

NSErrorDomain const WKWebExtensionErrorDomain = @"WKWebExtensionErrorDomain";
#define PERMISSION(name, text) WKWebExtensionPermission const WKWebExtensionPermission##name = @text;
PERMISSION(ActiveTab, "activeTab")
PERMISSION(Alarms, "alarms")
PERMISSION(ClipboardWrite, "clipboardWrite")
PERMISSION(ContextMenus, "contextMenus")
PERMISSION(Cookies, "cookies")
PERMISSION(DeclarativeNetRequest, "declarativeNetRequest")
PERMISSION(DeclarativeNetRequestFeedback, "declarativeNetRequestFeedback")
PERMISSION(DeclarativeNetRequestWithHostAccess, "declarativeNetRequestWithHostAccess")
PERMISSION(Menus, "menus")
PERMISSION(NativeMessaging, "nativeMessaging")
PERMISSION(Scripting, "scripting")
PERMISSION(Storage, "storage")
PERMISSION(Tabs, "tabs")
PERMISSION(UnlimitedStorage, "unlimitedStorage")
PERMISSION(WebNavigation, "webNavigation")
PERMISSION(WebRequest, "webRequest")

static NSError *problem(WKWebExtensionError code, NSString *what) { return [NSError errorWithDomain:WKWebExtensionErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : what}]; }
static id typed(id d, NSString *key, Class class) {
  id v = [d isKindOfClass:NSDictionary.class] ? d[key] : nil;
  return [v isKindOfClass:class] ? v : nil;
}
#define TEXT(d, key) ((NSString *)typed(d, key, NSString.class))
#define DICT(d, key) ((NSDictionary *)typed(d, key, NSDictionary.class))
static NSArray<NSString *> *texts(id d, NSString *key) {
  NSMutableArray *all = [NSMutableArray array];
  for (id one in typed(d, key, NSArray.class)) if ([one isKindOfClass:NSString.class]) [all addObject:one];
  return all;
}

@implementation WKWebExtension {
  NSDictionary<NSString *, NSData *> *_files;  // of an archive
  NSURL *_folder;                              // else where they are
  NSMutableArray<NSError *> *_wrong;
  NSDictionary *_words, *_otherWords;  // messages in the user's language and in the extension's own
}
+ (void)extensionWithAppExtensionBundle:(NSBundle *)bundle completionHandler:(void (^)(WKWebExtension *, NSError *))handler { [self extensionWithResourceBaseURL:bundle.resourceURL completionHandler:handler]; }
+ (void)extensionWithResourceBaseURL:(NSURL *)url completionHandler:(void (^)(WKWebExtension *, NSError *))handler {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    NSError *e;
    WKWebExtension *made = [[self alloc] initApx:url error:&e];
    dispatch_async(dispatch_get_main_queue(), ^{ handler(made, made ? nil : e); });
  });
}
- (instancetype)initApx:(NSURL *)url error:(NSError **)error {
  if (!(self = [super init])) return nil;
  BOOL folder = NO;
  if (!url.isFileURL || ![NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&folder]) return *error = problem(WKWebExtensionErrorResourceNotFound, [NSString stringWithFormat:@"There is no web extension at %@", url]), nil;
  if (folder) _folder = url.URLByResolvingSymlinksInPath;
  else {
    NSData *d = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
    if (!(_files = d ? ApxUnzip(d) : nil)) return *error = problem(WKWebExtensionErrorInvalidArchive, @"The web extension is no ZIP archive that can be read"), nil;
  }
  NSData *text = [self _apxFile:@"manifest.json"];
  if (!text) return *error = problem(WKWebExtensionErrorResourceNotFound, @"The web extension has no manifest.json"), nil;
  NSDictionary *all = [NSJSONSerialization JSONObjectWithData:text options:0 error:NULL];
  if (![all isKindOfClass:NSDictionary.class]) return *error = problem(WKWebExtensionErrorInvalidManifest, @"The web extension's manifest.json is no JSON object"), nil;
  _manifest = all, _wrong = [NSMutableArray array];
  [self _apxRead];
  _errors = [_wrong copy];
  return self;
}
- (void)_apxEntry:(NSString *)what { [self _apxWrong:WKWebExtensionErrorInvalidManifestEntry what:what]; }
- (void)_apxWrong:(WKWebExtensionError)code what:(NSString *)what {
  NSError *e = problem(code, what);
  if (![_wrong containsObject:e]) [_wrong addObject:e];
}
- (NSData *)_apxFile:(NSString *)path {
  while ([path hasPrefix:@"/"]) path = [path substringFromIndex:1];
  if (!path.length || [path.pathComponents containsObject:@".."]) return nil;
  if (_files) return _files[path];
  NSString *base = [_folder.path stringByAppendingString:@"/"], *whole = [base stringByAppendingString:path].stringByResolvingSymlinksInPath;
  return [whole hasPrefix:base] ? [NSData dataWithContentsOfFile:whole] : nil;
}

// ---- Languages ----
- (NSDictionary *)_apxMessages:(NSString *)locale {
  NSData *d = [self _apxFile:[NSString stringWithFormat:@"_locales/%@/messages.json", locale]];
  NSDictionary *all = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:NULL] : nil;
  if (![all isKindOfClass:NSDictionary.class]) return nil;
  NSMutableDictionary *lower = [NSMutableDictionary dictionary];  // names of messages know no case
  for (NSString *k in all) lower[k.lowercaseString] = all[k];
  return lower;
}
- (NSString *)_apxMessage:(NSString *)name {
  NSDictionary *one = DICT(_words, name.lowercaseString) ?: DICT(_otherWords, name.lowercaseString), *places = DICT(one, @"placeholders");
  NSString *text = TEXT(one, @"message");
  for (NSString *k in places) {
    NSString *with = TEXT(places[k], @"content");
    if (with) text = [text stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"$%@$", k] withString:with options:NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
  }
  return [text stringByReplacingOccurrencesOfString:@"$$" withString:@"$"];
}
- (NSString *)_apxText:(NSString *)raw {  // with __MSG_name__ replaced
  if (![raw containsString:@"__MSG_"]) return raw.length ? raw : nil;
  NSMutableString *all = [raw mutableCopy];
  NSRegularExpression *e = [NSRegularExpression regularExpressionWithPattern:@"__MSG_([A-Za-z0-9_@]+?)__" options:0 error:NULL];
  for (NSTextCheckingResult *r in [e matchesInString:raw options:0 range:NSMakeRange(0, raw.length)].reverseObjectEnumerator) [all replaceCharactersInRange:r.range withString:[self _apxMessage:[raw substringWithRange:[r rangeAtIndex:1]]] ?: @""];
  return all.length ? all : nil;
}

// ---- The manifest ----
// UNDOCUMENTED: a permission that is neither known nor a match pattern is given as it is.
- (void)_apxSort:(NSArray<NSString *> *)all names:(NSMutableSet *)names patterns:(NSMutableSet *)patterns {
  for (NSString *one in all) {
    if (![one isEqual:@"<all_urls>"] && ![one containsString:@"://"]) [names addObject:one];
    else [self _apxPattern:one to:patterns];
  }
}
- (void)_apxPattern:(NSString *)one to:(NSMutableSet *)patterns {
  NSError *e;
  WKWebExtensionMatchPattern *p = [[WKWebExtensionMatchPattern alloc] initWithString:one error:&e];
  if (p) [patterns addObject:p];
  else [self _apxEntry:e.localizedDescription];
}
- (NSArray *)_apxShortcut:(NSString *)text {  // the key and the flags of "Ctrl+Shift+Y"
  static NSDictionary *keys;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableDictionary *all = [@{@"Comma" : @",", @"Period" : @".", @"Space" : @" ", @"Up" : UIKeyInputUpArrow, @"Down" : UIKeyInputDownArrow, @"Left" : UIKeyInputLeftArrow, @"Right" : UIKeyInputRightArrow, @"PageUp" : UIKeyInputPageUp, @"PageDown" : UIKeyInputPageDown, @"Home" : UIKeyInputHome, @"End" : UIKeyInputEnd, @"Delete" : UIKeyInputDelete} mutableCopy];
    NSArray *f = @[ UIKeyInputF1, UIKeyInputF2, UIKeyInputF3, UIKeyInputF4, UIKeyInputF5, UIKeyInputF6, UIKeyInputF7, UIKeyInputF8, UIKeyInputF9, UIKeyInputF10, UIKeyInputF11, UIKeyInputF12 ];
    for (NSUInteger i = 0; i < f.count; i++) all[[NSString stringWithFormat:@"F%lu", (unsigned long)i + 1]] = f[i];
    keys = all;
  });
  UIKeyModifierFlags flags = 0;
  NSArray<NSString *> *parts = [text componentsSeparatedByString:@"+"];
  for (NSUInteger i = 0; i + 1 < parts.count; i++) {
    NSString *m = [parts[i] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([m isEqual:@"Ctrl"] || [m isEqual:@"Command"]) flags |= UIKeyModifierCommand;  // as on a Mac, Ctrl is the command key and MacCtrl the control key
    else if ([m isEqual:@"MacCtrl"]) flags |= UIKeyModifierControl;
    else if ([m isEqual:@"Alt"] || [m isEqual:@"Option"]) flags |= UIKeyModifierAlternate;
    else if ([m isEqual:@"Shift"]) flags |= UIKeyModifierShift;
    else return nil;
  }
  NSString *last = [parts.lastObject stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet], *key = keys[last] ?: last.length == 1 ? last.lowercaseString : nil;
  if (keys[last]) key = keys[last];
  return key && (flags || [last hasPrefix:@"F"]) ? @[ key, @(flags) ] : nil;
}
- (void)_apxRead {
  NSNumber *version = typed(_manifest, @"manifest_version", NSNumber.class);
  _manifestVersion = version.doubleValue;
  if (_manifestVersion != 2 && _manifestVersion != 3) [self _apxWrong:WKWebExtensionErrorUnsupportedManifestVersion what:@"The manifest has a manifest_version that is not known: 2 or 3 are"];
  NSString *own = TEXT(_manifest, @"default_locale");
  if (own && [own rangeOfString:@"^[A-Za-z0-9_-]+$" options:NSRegularExpressionSearch].location == NSNotFound) [self _apxEntry:@"The default_locale of the manifest names no language"];
  else if (own) {
    _defaultLocale = [NSLocale localeWithLocaleIdentifier:own], _otherWords = [self _apxMessages:own];
    if (!_otherWords) [self _apxEntry:@"The manifest has a default_locale without messages"];
    for (NSString *tag in NSLocale.preferredLanguages) {
      NSString *name = [tag stringByReplacingOccurrencesOfString:@"-" withString:@"_"];
      if ((_words = [self _apxMessages:name] ?: [self _apxMessages:[name componentsSeparatedByString:@"_"][0]])) break;
    }
  }
  _version = [TEXT(_manifest, @"version") copy], _displayVersion = [self _apxText:TEXT(_manifest, @"version_name")] ?: _version;
  _displayName = [self _apxText:TEXT(_manifest, @"name")], _displayShortName = [self _apxText:TEXT(_manifest, @"short_name")], _displayDescription = [self _apxText:TEXT(_manifest, @"description")];
  if (!_displayName) [self _apxEntry:@"The manifest has no name"];
  if (!_version) [self _apxEntry:@"The manifest has no version"];
  _displayActionLabel = [self _apxText:TEXT(self._apxAction, @"default_title")];

  NSMutableSet *names = [NSMutableSet set], *patterns = [NSMutableSet set], *mayNames = [NSMutableSet set], *mayPatterns = [NSMutableSet set];
  [self _apxSort:texts(_manifest, @"permissions") names:names patterns:patterns], [self _apxSort:texts(_manifest, @"optional_permissions") names:mayNames patterns:mayPatterns];
  for (NSString *one in texts(_manifest, @"host_permissions")) [self _apxPattern:one to:patterns];
  for (NSString *one in texts(_manifest, @"optional_host_permissions")) [self _apxPattern:one to:mayPatterns];
  [mayNames minusSet:names], [mayPatterns minusSet:patterns];
  _requestedPermissions = names, _requestedPermissionMatchPatterns = patterns, _optionalPermissions = mayNames, _optionalPermissionMatchPatterns = mayPatterns;

  NSMutableSet *everywhere = [patterns mutableCopy];
  NSMutableArray *injected = [NSMutableArray array];
  for (id one in typed(_manifest, @"content_scripts", NSArray.class)) {
    NSMutableSet *there = [NSMutableSet set], *not = [NSMutableSet set];
    for (NSString *p in texts(one, @"matches")) [self _apxPattern:p to:there];
    for (NSString *p in texts(one, @"exclude_matches")) [self _apxPattern:p to:not];
    if (!there.count || (!texts(one, @"js").count && !texts(one, @"css").count)) [self _apxEntry:@"An entry of content_scripts matches nothing or has nothing to inject"];
    else [injected addObject:@[ there, not ]], [everywhere unionSet:there];
  }
  __apxInjected = injected;
  for (NSString *p in texts(DICT(_manifest, @"externally_connectable"), @"matches")) [self _apxPattern:p to:everywhere];
  _allRequestedMatchPatterns = everywhere, _hasInjectedContent = injected.count != 0;

  NSDictionary *back = DICT(_manifest, @"background");
  _hasBackgroundContent = texts(back, @"scripts").count || TEXT(back, @"page").length || TEXT(back, @"service_worker").length;
  if (back && !_hasBackgroundContent) [self _apxEntry:@"The background of the manifest names no script, page or worker"];
  NSNumber *stays = typed(back, @"persistent", NSNumber.class);
  _hasPersistentBackgroundContent = _hasBackgroundContent && !TEXT(back, @"service_worker").length && (stays ? stays.boolValue : _manifestVersion == 2);
  if (_hasPersistentBackgroundContent) [self _apxWrong:WKWebExtensionErrorInvalidBackgroundPersistence what:@"Background content cannot be persistent on this platform"];

  __apxOptionsPage = [TEXT(DICT(_manifest, @"options_ui"), @"page") ?: TEXT(_manifest, @"options_page") copy], __apxNewTabPage = [TEXT(DICT(_manifest, @"chrome_url_overrides"), @"newtab") copy];
  _hasOptionsPage = __apxOptionsPage.length != 0, _hasOverrideNewTabPage = __apxNewTabPage.length != 0;
  NSUInteger rules = 0;
  for (id one in typed(DICT(_manifest, @"declarative_net_request"), @"rule_resources", NSArray.class)) {
    if (TEXT(one, @"id").length && TEXT(one, @"path").length) rules++;
    else [self _apxWrong:WKWebExtensionErrorInvalidDeclarativeNetRequestEntry what:@"An entry of rule_resources has no id or no path"];
  }
  _hasContentModificationRules = rules != 0;

  NSMutableArray *commands = [NSMutableArray array];
  NSDictionary *asked = DICT(_manifest, @"commands");
  for (NSString *k in [asked.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    NSDictionary *keys = DICT(asked[k], @"suggested_key");
    NSString *text = TEXT(keys, @"ios") ?: TEXT(keys, @"mac") ?: TEXT(keys, @"default") ?: TEXT(asked[k], @"suggested_key");
    NSArray *shortcut = text ? [self _apxShortcut:text] : nil;
    if (text && !shortcut) [self _apxEntry:[NSString stringWithFormat:@"%@ is no shortcut of a command", text]];
    // UNDOCUMENTED: the title of a command that has no description.
    NSString *title = [self _apxText:TEXT(asked[k], @"description")] ?: ([k hasPrefix:@"_execute_"] ? _displayActionLabel ?: _displayName : nil) ?: k;
    [commands addObject:@[ k, title, shortcut[0] ?: @"", shortcut[1] ?: @0 ]];
  }
  __apxCommands = commands, _hasCommands = commands.count != 0;
}
- (NSDictionary *)_apxAction { return DICT(_manifest, @"action") ?: DICT(_manifest, @"browser_action") ?: DICT(_manifest, @"page_action"); }
- (BOOL)supportsManifestVersion:(double)version { return _manifestVersion >= version; }

// ---- Icons ----
- (UIImage *)_apxImage:(id)icons size:(CGSize)size {  // the smallest that is large enough, else the largest
  if ([icons isKindOfClass:NSString.class]) icons = @{@"0" : icons};
  if (![icons isKindOfClass:NSDictionary.class]) return nil;
  CGFloat scale = UIScreen.mainScreen.scale, need = MAX(size.width, size.height) * scale;
  NSArray<NSString *> *sizes = [[icons allKeys] sortedArrayUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return [@(a.doubleValue) compare:@(b.doubleValue)]; }];
  NSUInteger first = 0;
  while (first + 1 < sizes.count && sizes[first].doubleValue < need) first++;
  NSMutableArray *order = [NSMutableArray array];
  for (NSUInteger i = first; i < sizes.count; i++) [order addObject:sizes[i]];
  for (NSUInteger i = first; i-- > 0;) [order addObject:sizes[i]];
  for (NSString *k in order) {  // one that cannot be read gives way to the next
    NSString *path = TEXT(icons, k);
    NSData *d = path ? [self _apxFile:path] : nil;
    UIImage *image = d ? [UIImage imageWithData:d scale:scale] : nil;
    if (image) return image;
  }
  return nil;
}
- (UIImage *)iconForSize:(CGSize)size { return [self _apxImage:_manifest[@"icons"] size:size]; }
- (UIImage *)actionIconForSize:(CGSize)size { return [self _apxImage:self._apxAction[@"default_icon"] size:size] ?: [self iconForSize:size]; }
@end

// ---- Commands and the button ----
@implementation WKWebExtensionCommand
- (instancetype)initApx:(NSArray *)parts context:(WKWebExtensionContext *)context {
  if ((self = [super init])) _webExtensionContext = context, _identifier = parts[0], _title = parts[1], _activationKey = [parts[2] length] ? parts[2] : nil, _modifierFlags = [parts[3] integerValue];
  return self;
}
- (UIMenuElement *)menuItem {
  __weak WKWebExtensionCommand *me = self;
  return [UIAction actionWithTitle:_title image:nil identifier:nil handler:^(UIAction *a) { if (me) [me.webExtensionContext performCommand:me]; }];
}
- (UIKeyCommand *)keyCommand {
  if (!_activationKey) return nil;
  UIKeyCommand *k = [UIKeyCommand keyCommandWithInput:_activationKey modifierFlags:_modifierFlags action:@selector(_apxPerformWebExtensionCommand:)];
  k.discoverabilityTitle = _title;
  return k;
}
@end
@interface UIApplication (ApxWebExtensions)
@end
@implementation UIApplication (ApxWebExtensions)  // the last responder that is asked
- (void)_apxPerformWebExtensionCommand:(UIKeyCommand *)command { apx_gap("WebKit: the scripts of a web extension do not run: a command or its button does nothing"); }
@end
@implementation WKWebExtensionAction
- (instancetype)initApxContext:(WKWebExtensionContext *)context tab:(id<WKWebExtensionTab>)tab {
  if ((self = [super init])) _webExtensionContext = context, _associatedTab = tab, _badgeText = @"", _enabled = YES, _menuItems = @[], _label = context.webExtension.displayActionLabel ?: context.webExtension.displayName ?: @"";
  return self;
}
- (UIImage *)iconForSize:(CGSize)size { return [_webExtensionContext.webExtension actionIconForSize:size]; }
- (void)closePopup {}
@end
