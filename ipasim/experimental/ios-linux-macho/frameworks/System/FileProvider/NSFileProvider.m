// The domains of an app's file provider, kept in its data, and the manager through which the app and its provider ask for things. What is done for a
// provider that leaves its files to the system is in FPEngine.m. One that keeps them itself has a folder of its own, and is asked for a file that is
// read there and for its services.
// UNDOCUMENTED: the numbers of the errors, the bytes of the first pages, and how a placeholder is called and written.
#import <FileProvider/FileProvider.h>
#import "FileProvider_Private.h"
#include <dlfcn.h>

NSFileProviderItemIdentifier const NSFileProviderRootContainerItemIdentifier = @"NSFileProviderRootContainerItemIdentifier";
NSFileProviderItemIdentifier const NSFileProviderWorkingSetContainerItemIdentifier = @"NSFileProviderWorkingSetContainerItemIdentifier";
NSFileProviderItemIdentifier const NSFileProviderTrashContainerItemIdentifier = @"NSFileProviderTrashContainerItemIdentifier";
// They are constant to who uses them, but a data object is not one that a compiler can write down.
NSData *gByName __asm("_NSFileProviderInitialPageSortedByName") __attribute__((used)), *gByDate __asm("_NSFileProviderInitialPageSortedByDate") __attribute__((used));
NSErrorDomain const NSFileProviderErrorDomain = @"NSFileProviderErrorDomain";
NSString *const NSFileProviderErrorCollidingItemKey = @"NSFileProviderErrorCollidingItem";
NSString *const NSFileProviderErrorItemKey = @"NSFileProviderErrorItem";
NSString *const NSFileProviderErrorNonExistentItemIdentifierKey = @"NSFileProviderErrorNonExistentItemIdentifier";
NSNotificationName const NSFileProviderDomainDidChange = @"NSFileProviderDomainDidChange";
NSNotificationName const NSFileProviderMaterializedSetDidChange = @"NSFileProviderMaterializedSetDidChange";
NSNotificationName const NSFileProviderPendingSetDidChange = @"NSFileProviderPendingSetDidChange";
__attribute__((constructor)) static void pages(void) {
  @autoreleasepool {
    gByName = [@"apx-name" dataUsingEncoding:NSUTF8StringEncoding];
    gByDate = [@"apx-date" dataUsingEncoding:NSUTF8StringEncoding];
  }
}

NSError *ApxFPError(NSInteger code, NSString *text) {
  return [NSError errorWithDomain:NSFileProviderErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : text}];
}
static void answer(void (^completion)(NSError *), NSError *error) {
  if (completion) dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ completion(error); });
}
static void nobody(void) { apx_gap("FileProvider: a provider that keeps its files itself is asked only for a file that is read and for its services"); }

@implementation NSFileProviderItemVersion
+ (NSData *)beforeFirstSyncComponent { return [@"apx-before-first-sync" dataUsingEncoding:NSUTF8StringEncoding]; }
- (instancetype)initWithContentVersion:(NSData *)content metadataVersion:(NSData *)metadata {
  if ((self = [super init])) _contentVersion = [content copy], _metadataVersion = [metadata copy];
  return self;
}
- (BOOL)isEqual:(NSFileProviderItemVersion *)o {
  return self == o || ([o isKindOfClass:[NSFileProviderItemVersion class]] && [o.contentVersion isEqual:_contentVersion] && [o.metadataVersion isEqual:_metadataVersion]);
}
- (NSUInteger)hash { return _contentVersion.hash; }
@end
@implementation NSFileProviderRequest
@end

@implementation NSFileProviderDomain
- (instancetype)initWithIdentifier:(NSString *)identifier displayName:(NSString *)name { return [self _initApx:identifier name:name path:nil]; }
- (instancetype)initWithIdentifier:(NSString *)identifier displayName:(NSString *)name pathRelativeToDocumentStorage:(NSString *)path {
  return [self _initApx:identifier name:name path:path];
}
- (instancetype)_initApx:(NSString *)identifier name:(NSString *)name path:(NSString *)path {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _displayName = [name copy] ?: @"";
    _pathRelativeToDocumentStorage = [path copy] ?: @"";
    _replicated = !path;  // as documented: such a domain is one of a provider whose files the system keeps
    _userEnabled = YES;
  }
  return self;
}
- (NSDictionary *)_apxPlist {
  NSMutableDictionary *d = [@{@"id" : _identifier, @"name" : _displayName, @"hidden" : @(_hidden), @"off" : @(_disconnected), @"trash" : @(_supportsSyncingTrash),
                              @"search" : @(_supportsStringSearchRequest), @"testing" : @(_testingModes)} mutableCopy];
  if (!_replicated) d[@"path"] = _pathRelativeToDocumentStorage;
  if (_userInfo && [NSPropertyListSerialization propertyList:_userInfo isValidForFormat:NSPropertyListBinaryFormat_v1_0]) d[@"info"] = _userInfo;
  return d;
}
+ (NSFileProviderDomain *)_apxFromPlist:(NSDictionary *)d {
  if (![d isKindOfClass:[NSDictionary class]] || ![d[@"id"] isKindOfClass:[NSString class]]) return nil;
  NSString *name = d[@"name"], *path = d[@"path"];
  NSFileProviderDomain *o = [[self alloc] _initApx:d[@"id"] name:[name isKindOfClass:[NSString class]] ? name : nil path:[path isKindOfClass:[NSString class]] ? path : nil];
  o.hidden = [d[@"hidden"] boolValue], o.disconnected = [d[@"off"] boolValue], o.supportsSyncingTrash = [d[@"trash"] boolValue];
  o.supportsStringSearchRequest = [d[@"search"] boolValue], o.testingModes = [d[@"testing"] unsignedIntegerValue], o.userInfo = [d[@"info"] isKindOfClass:[NSDictionary class]] ? d[@"info"] : nil;
  return o;
}
- (NSString *)description { return [NSString stringWithFormat:@"<NSFileProviderDomain: %@ (%@)>", _identifier, _displayName]; }
@end

// The list on disk, changed by `change`, which gives NO to leave it as it is.
static BOOL domains(BOOL (^change)(NSMutableDictionary<NSString *, NSFileProviderDomain *> *all)) {
  static NSObject *lock;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ lock = [NSObject new]; });
  @synchronized(lock) {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    NSArray *kept = ApxStoreRead(@"file-provider");
    if ([kept isKindOfClass:[NSArray class]])
      for (NSDictionary *d in kept) {
        NSFileProviderDomain *one = [NSFileProviderDomain _apxFromPlist:d];
        if (one) all[one.identifier] = one;
      }
    if (!change(all)) return NO;
    NSMutableArray *plists = [NSMutableArray array];
    for (NSString *key in [all.allKeys sortedArrayUsingSelector:@selector(compare:)]) [plists addObject:[all[key] _apxPlist]];
    ApxStoreWrite(@"file-provider", plists.count ? plists : nil);
  }
  ApxOnMain(^{ [NSNotificationCenter.defaultCenter postNotificationName:NSFileProviderDomainDidChange object:nil]; });
  return YES;
}
NSFileProviderDomain *ApxFPDomain(NSString *identifier) {
  __block NSFileProviderDomain *found;
  domains(^BOOL(NSMutableDictionary *all) {
    found = all[identifier];
    return NO;
  });
  return found;
}
NSArray<NSFileProviderDomain *> *ApxFPDomains(void) {
  __block NSArray *found;
  domains(^BOOL(NSMutableDictionary *all) {
    found = [all objectsForKeys:[all.allKeys sortedArrayUsingSelector:@selector(compare:)] notFoundMarker:NSNull.null];
    return NO;
  });
  return found;
}
// The extension of the app that is its file provider. It has no process of its own: its code is loaded into the app.
static NSBundle *extension(void) {
  static NSBundle *found;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSString *folder = [[NSBundle mainBundle].bundlePath stringByAppendingPathComponent:@"PlugIns"];
    for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:folder error:NULL]) {
      NSBundle *bundle = [name.pathExtension isEqual:@"appex"] ? [NSBundle bundleWithPath:[folder stringByAppendingPathComponent:name]] : nil;
      NSDictionary *info = bundle.infoDictionary[@"NSExtension"];
      if ([info isKindOfClass:[NSDictionary class]] && [info[@"NSExtensionPointIdentifier"] isEqual:@"com.apple.fileprovider-nonui"]) found = bundle;
    }
  });
  return found;
}
Class ApxFPProviderClass(void) {
  static Class class;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSBundle *bundle = extension();
    NSString *program = bundle.infoDictionary[@"CFBundleExecutable"], *principal = bundle ? bundle.infoDictionary[@"NSExtension"][@"NSExtensionPrincipalClass"] : nil;
    if ([program isKindOfClass:[NSString class]] && program.length)
      dlopen([bundle.bundlePath stringByAppendingPathComponent:program].fileSystemRepresentation, RTLD_NOW | RTLD_LOCAL);
    class = [principal isKindOfClass:[NSString class]] ? NSClassFromString(principal) : nil;
    if (bundle && !class) apx_gap("FileProvider: the class of the app's provider is not in its extension");
  });
  return class;
}
static NSError *unknown(void) { return ApxFPError(NSFileProviderErrorProviderDomainNotFound, @"There is no such domain"); }
NSURL *ApxFPStorage(void) {
  NSURL *library = [[NSFileManager defaultManager] URLsForDirectory:NSLibraryDirectory inDomains:NSUserDomainMask].firstObject;
  NSURL *url = [library.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"File Provider Storage" isDirectory:YES];
  [[NSFileManager defaultManager] createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:NULL];
  return url;
}
NSURL *ApxFPPlaceholder(NSURL *url) {
  return [url.URLByDeletingLastPathComponent URLByAppendingPathComponent:[NSString stringWithFormat:@".%@.placeholder", url.lastPathComponent]];
}

NSString *ApxFPFolderName(NSString *identifier) {
  // The identifier is the app's text: no path is made of it as it is.
  NSString *of = [[identifier dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0] ?: @"";
  of = [of stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
  return of.length > 200 ? [NSString stringWithFormat:@"%@-%lu", [of substringToIndex:180], (unsigned long)of.hash] : of;
}

// ---- A provider that keeps its files itself: one for each domain, and one for the app without any ----
@interface NSFileProviderExtension () { @package NSFileProviderDomain *_apxOf; }
@end
static NSMutableDictionary<NSString *, id> *gKeepers;
id ApxFPKeeper(NSFileProviderDomain *domain) {
  Class class = ApxFPProviderClass();
  if (![class isSubclassOfClass:[NSFileProviderExtension class]]) return nil;
  NSString *key = domain.identifier ?: @"";
  @synchronized(gKeepers) {
    NSFileProviderExtension *e = gKeepers[key];
    if (e) return e;
    e = [class alloc];
    e->_apxOf = domain;  // it may ask for it while it is made
    e = [e init];
    if (e) gKeepers[key] = e;
    return e;
  }
}
// The domain whose folder has the file: the one with the longest path.
static NSFileProviderDomain *keeping(NSURL *url) {
  NSString *path = url.URLByStandardizingPath.path;
  NSFileProviderDomain *best = nil;
  for (NSFileProviderDomain *d in ApxFPDomains()) {
    NSString *folder = [ApxFPStorage() URLByAppendingPathComponent:d.pathRelativeToDocumentStorage].URLByStandardizingPath.path;
    if (!d.replicated && [path hasPrefix:[folder stringByAppendingString:@"/"]] && d.pathRelativeToDocumentStorage.length > best.pathRelativeToDocumentStorage.length) best = d;
  }
  return best;
}

// ---- When a file is read or written through a file coordinator ----
// NSFileCoordinator.m calls it before a read (`after` NO), which waits until the file is here, and after a write.
static NSError *access_file(NSURL *url, NSString *purpose, BOOL after) {
  if (!ApxFPProviderClass()) return nil;
  NSURL *all = ApxFPStorage();
  if (![url.URLByStandardizingPath.path hasPrefix:[all.URLByStandardizingPath.path stringByAppendingString:@"/"]]) return nil;
  if ([ApxFPEngine working] || [purpose isEqual:NSFileProviderManager.defaultManager.providerIdentifier]) return nil;  // the provider itself
  NSString *path = nil;
  ApxFPEngine *e = [ApxFPEngine holding:url inside:&path];
  if (e && after) return [e later:^{ [e scan]; }], nil;
  if (e) {
    // One folder after the other, as each may still have to be listed.
    NSArray<NSString *> *parts = path.pathComponents;
    for (NSUInteger n = 0; n <= parts.count; n++) {
      __block NSError *error = nil;
      __block BOOL known = YES;
      [e now:^{
        NSString *identifier = [e identifierAt:[[parts subarrayWithRange:NSMakeRange(0, n)] componentsJoinedByString:@"/"]];
        known = identifier != nil;
        if (known) error = [e materialize:identifier];
      }];
      if (error || !known) return error;  // what nobody knows is the reader's to find missing
    }
    return nil;
  }
  id keeper = ApxFPKeeper(keeping(url));
  if (after) return [keeper itemChangedAtURL:url], nil;
  if (!keeper || [url checkResourceIsReachableAndReturnError:NULL]) return nil;
  dispatch_semaphore_t over = dispatch_semaphore_create(0);
  __block NSError *failed = nil;
  [keeper startProvidingItemAtURL:url completionHandler:^(NSError *error) {
    failed = error;
    dispatch_semaphore_signal(over);
  }];
  for (int n = 0; n < 12000 && dispatch_semaphore_wait(over, dispatch_time(DISPATCH_TIME_NOW, (NSThread.isMainThread ? 1 : 10) * NSEC_PER_MSEC)); n++)
    if (NSThread.isMainThread) [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
  return failed;
}
extern NSError *(*ApxFileAccess)(NSURL *url, NSString *purpose, BOOL after);
__attribute__((constructor)) static void hook(void) {
  @autoreleasepool { gKeepers = [NSMutableDictionary dictionary]; }
  ApxFileAccess = access_file;
}

@implementation NSFileProviderService {
  id<NSFileProviderServiceSource> _source;
}
+ (instancetype)_apxFrom:(id<NSFileProviderServiceSource>)source {
  NSFileProviderService *s = [self new];
  s->_source = source, s->_name = [source.serviceName copy];
  return s;
}
- (void)getFileProviderConnectionWithCompletionHandler:(void (^)(NSXPCConnection *, NSError *))completion {
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    NSError *error = nil;
    NSXPCListenerEndpoint *there = [self->_source makeListenerEndpointAndReturnError:&error];
    completion(there ? [[NSXPCConnection alloc] initWithListenerEndpoint:there] : nil, there ? nil : error ?: ApxFPError(NSFileProviderErrorProviderNotFound, @"The service gave no endpoint."));
  });
}
@end

// What the system lists for a provider: all of it at once, and changes only as "it is as it was" or "ask again".
@interface ApxFPSet : NSObject <NSFileProviderPendingSetEnumerator> {
 @package
  ApxFPEngine *_engine;
  BOOL _pending;
}
+ (instancetype)of:(ApxFPEngine *)engine pending:(BOOL)pending;
@end
@implementation ApxFPSet
+ (instancetype)of:(ApxFPEngine *)engine pending:(BOOL)pending {
  ApxFPSet *s = [self new];
  s->_engine = engine, s->_pending = pending;
  return s;
}
- (NSTimeInterval)refreshInterval { return 1; }
- (BOOL)isMaximumSizeReached { return NO; }
- (NSFileProviderDomainVersion *)domainVersion { return _engine.version; }
- (void)invalidate {}
static NSData *anchor(ApxFPEngine *e) { return [[NSString stringWithFormat:@"apx-%lu", (unsigned long)e.generation] dataUsingEncoding:NSUTF8StringEncoding]; }
- (void)enumerateItemsForObserver:(id<NSFileProviderEnumerationObserver>)observer startingAtPage:(NSData *)page {
  ApxFPEngine *e = _engine;
  if (!e) return [observer finishEnumeratingWithError:unknown()];
  [e later:^{
    [observer didEnumerateItems:self->_pending ? [e pending] : [e materialized]];
    [observer finishEnumeratingUpToPage:nil];
  }];
}
- (void)enumerateChangesForObserver:(id<NSFileProviderChangeObserver>)observer fromSyncAnchor:(NSData *)from {
  ApxFPEngine *e = _engine;
  if (!e) return [observer finishEnumeratingWithError:unknown()];
  [e later:^{
    if ([from isEqual:anchor(e)]) [observer finishEnumeratingChangesUpToSyncAnchor:from moreComing:NO];
    else [observer finishEnumeratingWithError:ApxFPError(NSFileProviderErrorSyncAnchorExpired, @"The set has changed: list it again.")];
  }];
}
- (void)currentSyncAnchorWithCompletionHandler:(void (^)(NSData *))completion {
  ApxFPEngine *e = _engine;
  if (!e) return completion(nil);
  [e later:^{ completion(anchor(e)); }];
}
@end

@implementation NSFileProviderManager {
  NSFileProviderDomain *_domain;
}
+ (NSFileProviderManager *)defaultManager {
  static NSFileProviderManager *manager;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ manager = [self new]; });
  return manager;
}
+ (instancetype)managerForDomain:(NSFileProviderDomain *)domain {
  if (!domain) return nil;
  NSFileProviderManager *m = [self new];
  m->_domain = domain;
  return m;
}
- (NSString *)providerIdentifier { return [NSBundle mainBundle].bundleIdentifier ?: @""; }
- (NSURL *)documentStorageURL { return ApxFPStorage(); }
+ (NSURL *)placeholderURLForURL:(NSURL *)url { return ApxFPPlaceholder(url); }
+ (BOOL)writePlaceholderAtURL:(NSURL *)url withMetadata:(NSFileProviderItem)item error:(NSError **)error {
  NSMutableDictionary *d = [@{@"name" : item.filename ?: @""} mutableCopy];
  if ([item respondsToSelector:@selector(documentSize)]) d[@"size"] = item.documentSize;
  return [[NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:error] writeToURL:url options:NSDataWritingAtomic error:error];
}
+ (void)addDomain:(NSFileProviderDomain *)domain completionHandler:(void (^)(NSError *))completion {
  if (!extension()) return answer(completion, ApxFPError(NSFileProviderErrorApplicationExtensionNotFound, @"The app has no file provider"));
  if (!domain.identifier) return answer(completion, unknown());
  domains(^BOOL(NSMutableDictionary *all) {
    all[domain.identifier] = domain;
    return YES;
  });
  if (![ApxFPEngine of:domain] && !domain.replicated) nobody();
  answer(completion, nil);
}

+ (void)removeDomain:(NSFileProviderDomain *)domain mode:(NSFileProviderDomainRemovalMode)mode completionHandler:(void (^)(NSURL *, NSError *))completion {
  if (mode != NSFileProviderDomainRemovalModeRemoveAll) (void)[ApxFPEngine of:domain];  // that knows what is to be preserved, and there is none for a domain that is gone
  BOOL ok = domain.identifier && domains(^BOOL(NSMutableDictionary *all) {
    BOOL there = all[domain.identifier] != nil;
    [all removeObjectForKey:domain.identifier];
    return there;
  });
  if (!ok) return answer(^(NSError *error) { completion(nil, error); }, unknown());
  @synchronized(gKeepers) { [gKeepers removeObjectForKey:domain.identifier]; }
  if (domain.replicated) [ApxFPEngine forget:domain mode:mode then:^(NSURL *preserved) { completion(preserved, nil); }];
  else answer(^(NSError *error) { completion(nil, nil); }, nil);
}
+ (void)removeDomain:(NSFileProviderDomain *)domain completionHandler:(void (^)(NSError *))completion {
  [self removeDomain:domain mode:NSFileProviderDomainRemovalModeRemoveAll completionHandler:^(NSURL *preserved, NSError *error) { completion(error); }];
}
+ (void)removeAllDomainsWithCompletionHandler:(void (^)(NSError *))completion {
  dispatch_group_t all = dispatch_group_create();
  for (NSFileProviderDomain *d in ApxFPDomains()) {
    if (!d.replicated) continue;
    dispatch_group_enter(all);
    [ApxFPEngine forget:d mode:NSFileProviderDomainRemovalModeRemoveAll then:^(NSURL *preserved) { dispatch_group_leave(all); }];
  }
  @synchronized(gKeepers) { [gKeepers removeAllObjects]; }
  domains(^BOOL(NSMutableDictionary *all) {
    BOOL any = all.count > 0;
    [all removeAllObjects];
    return any;
  });
  dispatch_group_notify(all, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    if (completion) completion(nil);
  });  // the folders are gone, so the same domain may come again
}
+ (void)getDomainsWithCompletionHandler:(void (^)(NSArray<NSFileProviderDomain *> *, NSError *))completion {
  NSArray *found = ApxFPDomains();
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ completion(found, nil); });
}
- (void)_apxConnect:(BOOL)on completion:(void (^)(NSError *))completion {
  NSString *identifier = _domain.identifier;
  BOOL ok = identifier && domains(^BOOL(NSMutableDictionary<NSString *, NSFileProviderDomain *> *all) {
    all[identifier].disconnected = !on;
    return all[identifier] != nil;
  });
  if (ok) {
    ApxFPEngine *e = [ApxFPEngine of:_domain];
    _domain.disconnected = e.disconnected = !on;
    if (on) [e later:^{ [e retry]; }];
  }
  answer(completion, ok ? nil : unknown());
}
- (void)disconnectWithReason:(NSString *)reason options:(NSFileProviderManagerDisconnectionOptions)options completionHandler:(void (^)(NSError *))completion {
  [self _apxConnect:NO completion:completion];
}
- (void)reconnectWithCompletionHandler:(void (^)(NSError *))completion { [self _apxConnect:YES completion:completion]; }
// Does it with the domain's files, or says why it cannot.
- (void)_apxWith:(void (^)(ApxFPEngine *e, void (^done)(NSError *)))work completion:(void (^)(NSError *))completion {
  if (_domain && !ApxFPDomain(_domain.identifier)) return answer(completion, unknown());
  ApxFPEngine *e = [ApxFPEngine of:_domain];
  if (!e) {
    nobody();
    return answer(completion, nil);  // it is taken, as the app has done its part
  }
  [e later:^{ work(e, ^(NSError *error) { answer(completion, error); }); }];
}
- (void)signalEnumeratorForContainerItemIdentifier:(NSString *)identifier completionHandler:(void (^)(NSError *))completion {
  [self _apxWith:^(ApxFPEngine *e, void (^done)(NSError *)) {
    [e scan];
    [e signal:identifier ?: NSFileProviderWorkingSetContainerItemIdentifier];
    done(nil);
  } completion:completion];
}
- (void)signalErrorResolved:(NSError *)error completionHandler:(void (^)(NSError *))completion {
  [self _apxWith:^(ApxFPEngine *e, void (^done)(NSError *)) {
    [e retry];
    done(nil);
  } completion:completion];
}
- (void)registerURLSessionTask:(NSURLSessionTask *)task forItemWithIdentifier:(NSString *)identifier completionHandler:(void (^)(NSError *))completion {
  answer(completion, !_domain || ApxFPDomain(_domain.identifier) ? nil : unknown());  // there is no window of the system that would show how far it is
}
- (void)waitForStabilizationWithCompletionHandler:(void (^)(NSError *))completion {
  [self _apxWith:^(ApxFPEngine *e, void (^done)(NSError *)) {
    [e scan];
    [e signal:NSFileProviderWorkingSetContainerItemIdentifier];
    [e whenStable:^{ done(nil); }];
  } completion:completion];
}
- (void)waitForChangesOnItemsBelowItemWithIdentifier:(NSString *)identifier completionHandler:(void (^)(NSError *))completion {
  [self _apxWith:^(ApxFPEngine *e, void (^done)(NSError *)) {
    if (![e known:identifier]) return done(noItem(identifier));
    [e scan];  // everything that was changed: more than was asked for
    [e whenStable:^{ done(nil); }];
  } completion:completion];
}
static NSError *noItem(NSString *identifier) {
  return [NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorNoSuchItem
                         userInfo:identifier ? @{NSFileProviderErrorNonExistentItemIdentifierKey : identifier} : nil];
}
// What needs an item. A provider that keeps its files itself has none that the system knows.
- (void)_apxOn:(NSString *)identifier do:(NSError * (^)(ApxFPEngine *e))work completion:(void (^)(NSError *))completion {
  if (![ApxFPEngine of:_domain]) return answer(completion, noItem(identifier));
  [self _apxWith:^(ApxFPEngine *e, void (^done)(NSError *)) {
    [e scan];
    done([e known:identifier] ? work(e) : noItem(identifier));
  } completion:completion];
}
- (void)evictItemWithIdentifier:(NSString *)identifier completionHandler:(void (^)(NSError *))completion {
  [self _apxOn:identifier do:^(ApxFPEngine *e) { return [e evict:identifier]; } completion:completion];
}
- (void)requestDownloadForItemWithIdentifier:(NSString *)identifier requestedRange:(NSRange)range completionHandler:(void (^)(NSError *))completion {
  [self _apxOn:identifier do:^(ApxFPEngine *e) { return [e materialize:identifier]; } completion:completion];  // all of it, as a file is here or not
}
- (void)requestModificationOfFields:(NSFileProviderItemFields)fields forItemWithIdentifier:(NSString *)identifier options:(NSFileProviderModifyItemOptions)options
                  completionHandler:(void (^)(NSError *))completion {
  [self _apxOn:identifier do:^(ApxFPEngine *e) { return [e modify:identifier fields:fields options:options]; } completion:completion];
}
- (void)reimportItemsBelowItemWithIdentifier:(NSString *)identifier completionHandler:(void (^)(NSError *))completion {
  [self _apxOn:identifier do:^(ApxFPEngine *e) { return [e import:identifier]; } completion:completion];
}
+ (void)importDomain:(NSFileProviderDomain *)domain fromDirectoryAtURL:(NSURL *)url completionHandler:(void (^)(NSError *))completion {
  NSError *error = nil;
  if (!domain.replicated || ![ApxFPProviderClass() conformsToProtocol:@protocol(NSFileProviderReplicatedExtension)])
    return answer(completion, [NSError errorWithDomain:NSCocoaErrorDomain code:NSFeatureUnsupportedError userInfo:nil]);
  if (ApxFPDomain(domain.identifier)) return answer(completion, [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteFileExistsError userInfo:nil]);
  NSFileManager *files = [NSFileManager defaultManager];
  NSURL *to = [[ApxFPStorage() URLByAppendingPathComponent:@"Domains"] URLByAppendingPathComponent:ApxFPFolderName(domain.identifier)];
  [files createDirectoryAtURL:to.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
  [files removeItemAtURL:to error:NULL];  // left over from a domain that is no more
  if (![files moveItemAtURL:url toURL:to error:&error]) return answer(completion, error);
  [self addDomain:domain completionHandler:completion];  // it sees that the files are new, and imports them
}
- (void)getUserVisibleURLForItemIdentifier:(NSString *)identifier completionHandler:(void (^)(NSURL *, NSError *))completion {
  ApxFPEngine *e = [ApxFPEngine of:_domain];
  if (!e) {
    id keeper = ApxFPKeeper(_domain);
    NSURL *url = identifier && [keeper respondsToSelector:@selector(URLForItemWithPersistentIdentifier:)] ? [keeper URLForItemWithPersistentIdentifier:identifier] : nil;
    return answer(^(NSError *error) { completion(url, error); }, url ? nil : noItem(identifier));
  }
  [e later:^{
    if (![e known:identifier] && identifier) [e lookUp:identifier];
    [e later:^{
      NSString *path = [e known:identifier] ? [e pathOf:identifier] : nil;
      NSURL *url = path ? [NSURL fileURLWithPath:path isDirectory:[e known:identifier].folder] : nil;
      answer(^(NSError *error) { completion(url, error); }, url ? nil : noItem(identifier));
    }];
  }];
}
+ (void)getIdentifierForUserVisibleFileAtURL:(NSURL *)url completionHandler:(void (^)(NSString *, NSString *, NSError *))completion {
  NSString *path = nil;
  ApxFPEngine *e = [ApxFPEngine holding:url inside:&path];
  if (!e) return answer(^(NSError *error) { completion(nil, nil, error); }, noItem(nil));
  [e later:^{
    NSString *found = [e identifierAt:path];
    answer(^(NSError *error) { completion(found, found ? e.domain : nil, error); }, found ? nil : noItem(nil));
  }];
}

// ---- The two sets, and the operations of a test ----
- (id<NSFileProviderEnumerator>)enumeratorForMaterializedItems { return [ApxFPSet of:[ApxFPEngine of:_domain] pending:NO]; }
- (id<NSFileProviderPendingSetEnumerator>)enumeratorForPendingItems { return [ApxFPSet of:[ApxFPEngine of:_domain] pending:YES]; }
- (ApxFPEngine *)_apxTest:(NSError **)error {
  ApxFPEngine *e = ApxFPDomain(_domain.identifier).testingModes & NSFileProviderDomainTestingModeInteractive ? [ApxFPEngine of:_domain] : nil;
  if (!e && error) *error = ApxFPDomain(_domain.identifier) ? [NSError errorWithDomain:NSCocoaErrorDomain code:NSFeatureUnsupportedError userInfo:nil] : unknown();
  return e;
}
- (NSArray<id<NSFileProviderTestingOperation>> *)listAvailableTestingOperationsWithError:(NSError **)error {
  ApxFPEngine *e = [self _apxTest:error];
  __block NSArray *found;
  [e now:^{ found = [e operations]; }];
  return found;
}
- (NSDictionary<id<NSFileProviderTestingOperation>, NSError *> *)runTestingOperations:(NSArray<id<NSFileProviderTestingOperation>> *)operations error:(NSError **)error {
  ApxFPEngine *e = [self _apxTest:error];
  __block NSDictionary *errors;
  [e now:^{ errors = [e run:(NSArray *)operations]; }];
  return errors;
}

// ---- Services ----
// All of an item, by name. The provider is asked on its queue, and may take its time.
static void services(NSFileProviderDomain *domain, NSString *identifier, void (^done)(NSDictionary<NSString *, NSFileProviderService *> *, NSError *)) {
  void (^take)(NSArray *, NSError *) = ^(NSArray<id<NSFileProviderServiceSource>> *sources, NSError *error) {
    NSMutableDictionary *all = [NSMutableDictionary dictionary];
    for (id<NSFileProviderServiceSource> one in sources) {
      NSFileProviderService *s = [NSFileProviderService _apxFrom:one];
      if (s.name) all[s.name] = s;
    }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ done(sources ? all : nil, sources ? nil : error ?: noItem(identifier)); });
  };
  ApxFPEngine *e = [ApxFPEngine of:domain];
  if (e) return [e later:^{
    id provider = e.provider;
    if ([provider respondsToSelector:@selector(supportedServiceSourcesForItemIdentifier:completionHandler:)])
      [(id<NSFileProviderServicing>)provider supportedServiceSourcesForItemIdentifier:identifier completionHandler:take];
    else take(@[], nil);
  }];
  NSError *error = nil;
  id keeper = ApxFPKeeper(domain);
  NSArray *sources = [keeper respondsToSelector:@selector(supportedServiceSourcesForItemIdentifier:error:)] ? [keeper supportedServiceSourcesForItemIdentifier:identifier error:&error] : nil;
  take(sources, error);
}
- (void)getServiceWithName:(NSString *)name itemIdentifier:(NSString *)identifier completionHandler:(void (^)(NSFileProviderService *, NSError *))completion {
  services(_domain, identifier, ^(NSDictionary *all, NSError *error) { completion(name ? all[name] : nil, error); });
}
- (NSURL *)_apxFolder:(NSString *)name error:(NSError **)error {
  NSString *of = ApxFPFolderName(_domain.identifier ?: @"default");
  NSURL *url = [[ApxFPStorage() URLByAppendingPathComponent:name isDirectory:YES] URLByAppendingPathComponent:of isDirectory:YES];
  return [[NSFileManager defaultManager] createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:error] ? url : nil;
}
- (NSURL *)temporaryDirectoryURLWithError:(NSError **)error { return [self _apxFolder:@".tmp" error:error]; }
- (NSURL *)stateDirectoryURLWithError:(NSError **)error { return [self _apxFolder:@".state" error:error]; }
- (NSProgress *)globalProgressForKind:(NSProgressFileOperationKind)kind {
  NSProgress *p = [NSProgress progressWithTotalUnitCount:0];
  p.kind = NSProgressKindFile;
  p.fileOperationKind = kind;
  return p;
}
@end

@implementation NSFileProviderExtension
static NSError *notHere(void) { return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFeatureUnsupportedError userInfo:nil]; }  // for what a subclass did not take over
- (NSFileProviderItem)itemForIdentifier:(NSString *)identifier error:(NSError **)error {
  if (error) *error = [NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorNoSuchItem userInfo:nil];
  return nil;
}
- (NSURL *)URLForItemWithPersistentIdentifier:(NSString *)identifier { return nil; }
- (NSString *)persistentIdentifierForItemAtURL:(NSURL *)url { return nil; }
- (void)providePlaceholderAtURL:(NSURL *)url completionHandler:(void (^)(NSError *))completion { completion(notHere()); }
- (void)startProvidingItemAtURL:(NSURL *)url completionHandler:(void (^)(NSError *))completion { completion(notHere()); }
- (void)stopProvidingItemAtURL:(NSURL *)url {}
- (void)itemChangedAtURL:(NSURL *)url {}
- (id<NSFileProviderEnumerator>)enumeratorForContainerItemIdentifier:(NSString *)identifier error:(NSError **)error {
  if (error) *error = notHere();
  return nil;
}
#define ITEM(first, type, second, type2) \
  -(void)first:(type)a second:(type2)b completionHandler:(void (^)(NSFileProviderItem, NSError *))completion { completion(nil, notHere()); }
ITEM(importDocumentAtURL, NSURL *, toParentItemIdentifier, NSString *)
ITEM(createDirectoryWithName, NSString *, inParentItemIdentifier, NSString *)
ITEM(renameItemWithIdentifier, NSString *, toName, NSString *)
ITEM(untrashItemWithIdentifier, NSString *, toParentItemIdentifier, NSString *)
ITEM(setLastUsedDate, NSDate *, forItemIdentifier, NSString *)
ITEM(setTagData, NSData *, forItemIdentifier, NSString *)
ITEM(setFavoriteRank, NSNumber *, forItemIdentifier, NSString *)
- (void)reparentItemWithIdentifier:(NSString *)identifier toParentItemWithIdentifier:(NSString *)parent newName:(NSString *)name
                 completionHandler:(void (^)(NSFileProviderItem, NSError *))completion { completion(nil, notHere()); }
- (void)trashItemWithIdentifier:(NSString *)identifier completionHandler:(void (^)(NSFileProviderItem, NSError *))completion { completion(nil, notHere()); }
- (void)deleteItemWithIdentifier:(NSString *)identifier completionHandler:(void (^)(NSError *))completion { completion(notHere()); }
- (NSProgress *)fetchThumbnailsForItemIdentifiers:(NSArray<NSString *> *)identifiers requestedSize:(CGSize)size
                    perThumbnailCompletionHandler:(void (^)(NSString *, NSData *, NSError *))each completionHandler:(void (^)(NSError *))completion {
  completion(notHere());
  return [NSProgress progressWithTotalUnitCount:0];
}
- (NSArray<id<NSFileProviderServiceSource>> *)supportedServiceSourcesForItemIdentifier:(NSString *)identifier error:(NSError **)error { return @[]; }
- (NSFileProviderDomain *)domain { return _apxOf; }
- (NSString *)providerIdentifier { return NSFileProviderManager.defaultManager.providerIdentifier; }
- (NSURL *)documentStorageURL { return ApxFPStorage(); }
+ (NSURL *)placeholderURLForURL:(NSURL *)url { return ApxFPPlaceholder(url); }
+ (BOOL)writePlaceholderAtURL:(NSURL *)url withMetadata:(NSDictionary<NSURLResourceKey, id> *)metadata error:(NSError **)error {
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[@"name"] = metadata[NSURLNameKey], d[@"size"] = metadata[NSURLFileSizeKey];
  return [[NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:error] writeToURL:url options:NSDataWritingAtomic error:error];
}
@end

@implementation NSFileManager (ApxFileProvider)
- (void)getFileProviderServicesForItemAtURL:(NSURL *)url completionHandler:(void (^)(NSDictionary<NSString *, NSFileProviderService *> *, NSError *))completion {
  NSString *path = nil;
  ApxFPEngine *e = [ApxFPEngine holding:url inside:&path];
  if (e) return [e later:^{
    NSString *identifier = [e identifierAt:path];
    if (identifier) services(ApxFPDomain(e.domain), identifier, completion);
    else answer(^(NSError *error) { completion(nil, error); }, noItem(nil));
  }];
  NSFileProviderDomain *domain = keeping(url);
  NSString *identifier = [url.URLByStandardizingPath.path hasPrefix:ApxFPStorage().URLByStandardizingPath.path] ? [ApxFPKeeper(domain) persistentIdentifierForItemAtURL:url] : nil;
  if (identifier) services(domain, identifier, completion);
  else answer(^(NSError *error) { completion(nil, error); }, [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:url ? @{NSURLErrorKey : url} : nil]);
}
@end
