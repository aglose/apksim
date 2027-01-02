// The app's file provider, whose server is a dictionary, and what the system does with it.
#import "Check.h"
#import <FileProvider/FileProvider.h>

// ---- The server ----
@interface Remote : NSObject <NSFileProviderItem>
@property (nonatomic, copy) NSString *itemIdentifier, *parentItemIdentifier, *filename;
@property (copy) NSData *data;  // nil for a folder
@property int version;
@property (nonatomic) NSFileProviderItemCapabilities capabilities;
@end
@implementation Remote
- (UTType *)contentType { return self.data ? UTTypePlainText : UTTypeFolder; }
- (NSNumber *)documentSize { return self.data ? @(self.data.length) : nil; }
- (NSFileProviderItemVersion *)itemVersion {
  NSData *v = [[NSString stringWithFormat:@"%d", self.version] dataUsingEncoding:NSUTF8StringEncoding];
  return [[NSFileProviderItemVersion alloc] initWithContentVersion:self.data ? v : [NSData data] metadataVersion:v];
}
@end
static NSMutableDictionary<NSString *, Remote *> *server;
static NSMutableArray<NSString *> *changed;  // identifiers, in the order of their changes
static NSMutableArray<NSString *> *asked;    // what the provider was called for
static NSError *refusal;                     // of the next uploads
static NSString *importsAt;  // the beginning of the name of a new file at which the provider asks for an import
static BOOL rejects;                         // to delete something
static NSError *stubborn;                    // of a deletion
static BOOL byName;                          // a server whose identifiers are the names
static int next;
static NSObject *lock;
static void say(NSString *what) {
  @synchronized(lock) { [asked addObject:what]; }
}
static BOOL wasAsked(NSString *what) {
  @synchronized(lock) { return [asked containsObject:what]; }
}
static Remote *put(NSString *identifier, NSString *parent, NSString *name, NSString *text) {
  @synchronized(lock) {
    Remote *r = [Remote new];
    r.itemIdentifier = identifier, r.parentItemIdentifier = parent, r.filename = name, r.data = [text dataUsingEncoding:NSUTF8StringEncoding];
    r.version = server[identifier].version + 1, r.capabilities = NSFileProviderItemCapabilitiesAllowsAll;
    server[identifier] = r;
    [changed addObject:identifier];
    return r;
  }
}
static Remote *named(NSString *name) {
  @synchronized(lock) {
    for (Remote *r in server.allValues) if ([r.filename isEqual:name]) return r;
    return nil;
  }
}
static NSString *textOf(NSString *name) {
  NSData *d = named(name).data;
  return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
}

@interface Lister : NSObject <NSFileProviderEnumerator>
@property (copy) NSString *of;
@end
@implementation Lister
- (void)invalidate {}
- (void)enumerateItemsForObserver:(id<NSFileProviderEnumerationObserver>)o startingAtPage:(NSData *)page {
  // Two pages, and on another queue: both are allowed.
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSMutableArray *all = [NSMutableArray array];
    @synchronized(lock) {
      for (NSString *key in [server.allKeys sortedArrayUsingSelector:@selector(compare:)])
        if ([server[key].parentItemIdentifier isEqual:self.of] || [self.of isEqual:NSFileProviderWorkingSetContainerItemIdentifier]) [all addObject:server[key]];
    }
    BOOL first = [page isEqual:NSFileProviderInitialPageSortedByName] || [page isEqual:NSFileProviderInitialPageSortedByDate];
    NSUInteger half = all.count / 2;
    [o didEnumerateItems:first ? [all subarrayWithRange:NSMakeRange(0, half)] : [all subarrayWithRange:NSMakeRange(half, all.count - half)]];
    [o finishEnumeratingUpToPage:first ? [@"2" dataUsingEncoding:NSUTF8StringEncoding] : nil];
  });
}
- (void)enumerateChangesForObserver:(id<NSFileProviderChangeObserver>)o fromSyncAnchor:(NSData *)anchor {
  int from = [[NSString alloc] initWithData:anchor encoding:NSUTF8StringEncoding].intValue;
  NSData *to;
  @synchronized(lock) {
    for (NSUInteger i = from; i < changed.count; i++) {
      Remote *r = server[changed[i]];
      if (r) [o didUpdateItems:@[ r ]];
      else [o didDeleteItemsWithIdentifiers:@[ changed[i] ]];
    }
    to = [[NSString stringWithFormat:@"%lu", (unsigned long)changed.count] dataUsingEncoding:NSUTF8StringEncoding];
  }
  [o finishEnumeratingChangesUpToSyncAnchor:to moreComing:NO];
}
- (void)currentSyncAnchorWithCompletionHandler:(void (^)(NSData *))done {
  @synchronized(lock) { done([[NSString stringWithFormat:@"%lu", (unsigned long)changed.count] dataUsingEncoding:NSUTF8StringEncoding]); }
}
@end

// ---- A service of the provider's own ----
@protocol Counting
- (void)countItemsWithReply:(void (^)(NSInteger))reply;
@end
@interface Counter : NSObject <NSFileProviderServiceSource, NSXPCListenerDelegate, Counting>
@property (strong) NSXPCListener *listener;
@end
@implementation Counter
- (NSString *)serviceName { return @"dev.apksim.count"; }
- (NSXPCListenerEndpoint *)makeListenerEndpointAndReturnError:(NSError **)error {
  self.listener = [NSXPCListener anonymousListener];
  self.listener.delegate = self;
  [self.listener resume];
  return self.listener.endpoint;
}
- (BOOL)listener:(NSXPCListener *)l shouldAcceptNewConnection:(NSXPCConnection *)c {
  c.exportedInterface = [NSXPCInterface interfaceWithProtocol:@protocol(Counting)];
  c.exportedObject = self;
  [c resume];
  return YES;
}
- (void)countItemsWithReply:(void (^)(NSInteger))reply {
  @synchronized(lock) { reply(server.count); }
}
@end

// ---- The provider ----
@interface FilesProvider : NSObject <NSFileProviderReplicatedExtension, NSFileProviderServicing, NSFileProviderDomainState>
@property (strong) NSFileProviderDomain *domain;
@property (strong) Counter *counter;
@property (nonatomic, strong) NSFileProviderDomainVersion *domainVersion;
@end
@implementation FilesProvider
- (instancetype)initWithDomain:(NSFileProviderDomain *)domain {
  if ((self = [super init])) self.domain = domain, self.counter = [Counter new], self.domainVersion = [NSFileProviderDomainVersion new].next;
  return self;
}
- (NSDictionary *)userInfo { return @{}; }
- (void)invalidate { say(@"invalidate"); }
- (id<NSFileProviderEnumerator>)enumeratorForContainerItemIdentifier:(NSString *)container request:(NSFileProviderRequest *)request error:(NSError **)error {
  Lister *l = [Lister new];
  l.of = container;
  return l;
}
- (NSProgress *)itemForIdentifier:(NSString *)identifier request:(NSFileProviderRequest *)request completionHandler:(void (^)(NSFileProviderItem, NSError *))done {
  say(@"lookup");
  @synchronized(lock) { done(server[identifier], server[identifier] ? nil : [NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorNoSuchItem userInfo:nil]); }
  return [NSProgress new];
}
- (NSProgress *)fetchContentsForItemWithIdentifier:(NSString *)identifier version:(NSFileProviderItemVersion *)version request:(NSFileProviderRequest *)request
                                 completionHandler:(void (^)(NSURL *, NSFileProviderItem, NSError *))done {
  Remote *r;
  @synchronized(lock) { r = server[identifier]; }
  say([@"fetch " stringByAppendingString:r.filename]);
  NSURL *to = [[[NSFileProviderManager managerForDomain:self.domain] temporaryDirectoryURLWithError:NULL] URLByAppendingPathComponent:[NSUUID UUID].UUIDString];
  [r.data writeToURL:to atomically:NO];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ done(to, r, nil); });
  return [NSProgress new];
}
- (NSProgress *)createItemBasedOnTemplate:(NSFileProviderItem)item fields:(NSFileProviderItemFields)fields contents:(NSURL *)url options:(NSFileProviderCreateItemOptions)options
                                  request:(NSFileProviderRequest *)request
                        completionHandler:(void (^)(NSFileProviderItem, NSFileProviderItemFields, BOOL, NSError *))done {
  say([NSString stringWithFormat:@"create %@%@", item.filename, options & NSFileProviderCreateItemMayAlreadyExist ? @"?" : @""]);
  if (refusal) return done(nil, 0, NO, refusal), [NSProgress new];
  if (importsAt && [item.filename hasPrefix:importsAt]) {
    importsAt = nil;
    [[NSFileProviderManager managerForDomain:self.domain] reimportItemsBelowItemWithIdentifier:NSFileProviderRootContainerItemIdentifier completionHandler:^(NSError *e) {}];
  }
  Remote *there = named(item.filename);
  if (!byName && there && [there.parentItemIdentifier isEqual:item.parentItemIdentifier]) {
    if (options & NSFileProviderCreateItemMayAlreadyExist) return done(there, 0, YES, nil), [NSProgress new];
    return done(nil, 0, NO, [NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorFilenameCollision userInfo:@{NSFileProviderErrorItemKey : there}]), [NSProgress new];
  }
  NSString *text = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL] : nil;
  done(put(byName ? item.filename : [NSString stringWithFormat:@"made-%d", ++next], item.parentItemIdentifier, item.filename, text), 0, NO, nil);
  return [NSProgress new];
}
- (NSProgress *)modifyItem:(NSFileProviderItem)item baseVersion:(NSFileProviderItemVersion *)version changedFields:(NSFileProviderItemFields)fields contents:(NSURL *)url
                   options:(NSFileProviderModifyItemOptions)options request:(NSFileProviderRequest *)request
         completionHandler:(void (^)(NSFileProviderItem, NSFileProviderItemFields, BOOL, NSError *))done {
  Remote *old;
  @synchronized(lock) { old = server[item.itemIdentifier]; }
  say([NSString stringWithFormat:@"modify %@%s%s%s", item.filename, fields & NSFileProviderItemContents ? " contents" : "", fields & NSFileProviderItemFilename ? " name" : "",
                                 [version isEqual:old.itemVersion] ? "" : " of another version"]);
  if (refusal) return done(nil, 0, NO, refusal), [NSProgress new];
  NSString *text = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL] : old.data ? [[NSString alloc] initWithData:old.data encoding:NSUTF8StringEncoding] : nil;
  done(put(item.itemIdentifier, item.parentItemIdentifier, item.filename, text), 0, NO, nil);
  return [NSProgress new];
}
- (NSProgress *)deleteItemWithIdentifier:(NSString *)identifier baseVersion:(NSFileProviderItemVersion *)version options:(NSFileProviderDeleteItemOptions)options
                                 request:(NSFileProviderRequest *)request completionHandler:(void (^)(NSError *))done {
  say([@"delete " stringByAppendingString:identifier]);
  if (stubborn) return done(stubborn), [NSProgress new];
  if (rejects) return done([NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorDeletionRejected userInfo:nil]), [NSProgress new];
  @synchronized(lock) {
    [server removeObjectForKey:identifier];
    [changed addObject:identifier];
  }
  done(nil);
  return [NSProgress new];
}
- (void)importDidFinishWithCompletionHandler:(void (^)(void))done { say(@"imported"), done(); }
- (void)materializedItemsDidChangeWithCompletionHandler:(void (^)(void))done { say(@"materialized"), done(); }
- (void)pendingItemsDidChangeWithCompletionHandler:(void (^)(void))done { say(@"pending"), done(); }
- (NSProgress *)supportedServiceSourcesForItemIdentifier:(NSString *)identifier completionHandler:(void (^)(NSArray<id<NSFileProviderServiceSource>> *, NSError *))done {
  done(@[ self.counter ], nil);
  return [NSProgress new];
}
@end

// ---- What the system lists ----
@interface Watcher : NSObject <NSFileProviderEnumerationObserver>
@property (copy) NSArray<NSFileProviderItem> *items;
@property BOOL over;
@end
@implementation Watcher
- (void)didEnumerateItems:(NSArray<NSFileProviderItem> *)items { self.items = items; }
- (void)finishEnumeratingUpToPage:(NSData *)next { self.over = YES; }
- (void)finishEnumeratingWithError:(NSError *)error { self.over = YES; }
@end
static NSArray<NSFileProviderItem> *listed(id<NSFileProviderEnumerator> e) {
  Watcher *w = [Watcher new];
  [e enumerateItemsForObserver:w startingAtPage:NSFileProviderInitialPageSortedByName];
  CHECK(waits(^{ return w.over; }));
  return w.items;
}

static NSError *result(void (^call)(void (^done)(NSError *))) {
  __block BOOL over = NO;
  __block NSError *error = nil;
  call(^(NSError *e) { error = e, over = YES; });
  return waits(^{ return over; }) ? error : [NSError errorWithDomain:@"no answer" code:0 userInfo:nil];
}
#define DONE(...) result(^(void (^done)(NSError *)) { __VA_ARGS__; })
static NSURL *urlOf(NSFileProviderManager *m, NSString *identifier) {
  __block NSURL *found = nil;
  __block BOOL over = NO;
  [m getUserVisibleURLForItemIdentifier:identifier completionHandler:^(NSURL *url, NSError *e) { found = url, over = YES; }];
  waits(^{ return over; });
  return found;
}
static NSString *reads(NSURL *url) {
  __block NSString *text = nil;
  [[NSFileCoordinator new] coordinateReadingItemAtURL:url options:0 error:NULL byAccessor:^(NSURL *at) { text = [NSString stringWithContentsOfURL:at encoding:NSUTF8StringEncoding error:NULL]; }];
  return text;
}
static void writes(NSURL *url, NSString *text) {
  [[NSFileCoordinator new] coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForReplacing error:NULL byAccessor:^(NSURL *at) {
    [text writeToURL:at atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  }];
}
static void start(void) {
  lock = [NSObject new], server = [NSMutableDictionary dictionary], changed = [NSMutableArray array], asked = [NSMutableArray array];
  put(@"docs", NSFileProviderRootContainerItemIdentifier, @"Docs", nil);
  put(@"plan", @"docs", @"plan.txt", @"one");
  put(@"note", NSFileProviderRootContainerItemIdentifier, @"note.txt", @"hello");
}

static void checkSync(void) {
  NSFileProviderDomain *d = [[NSFileProviderDomain alloc] initWithIdentifier:@"sync" displayName:@"Sync"];
  SAME(DONE([NSFileProviderManager addDomain:d completionHandler:done]), nil);
  NSFileProviderManager *m = [NSFileProviderManager managerForDomain:d];
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);

  // Nothing is downloaded until it is read, and then it is.
  NSURL *note = urlOf(m, @"note"), *root = urlOf(m, NSFileProviderRootContainerItemIdentifier);
  SAME(note.lastPathComponent, @"note.txt");
  CHECK(![note checkResourceIsReachableAndReturnError:NULL] && !wasAsked(@"fetch note.txt"));
  SAME(reads(note), @"hello");
  CHECK(wasAsked(@"fetch note.txt") && wasAsked(@"materialized"));
  SAME(reads([root URLByAppendingPathComponent:@"Docs/plan.txt"]), @"one");
  CHECK([[listed([m enumeratorForMaterializedItems]) valueForKey:@"itemIdentifier"] containsObject:@"note"]);
  __block NSString *found = nil;
  [NSFileProviderManager getIdentifierForUserVisibleFileAtURL:note completionHandler:^(NSString *identifier, NSString *domain, NSError *e) { found = [domain stringByAppendingPathComponent:identifier]; }];
  CHECK(waits(^{ return (BOOL)(found != nil); }));
  SAME(found, @"sync/note");

  // What changes at the server arrives, with a new name, new contents and a file that goes
  put(@"note", @"docs", @"note 1.txt", @"hello again");
  put(@"more", @"docs", @"more.txt", @"more");
  @synchronized(lock) { [server removeObjectForKey:@"plan"], [changed addObject:@"plan"]; }
  SAME(DONE([m signalEnumeratorForContainerItemIdentifier:NSFileProviderWorkingSetContainerItemIdentifier completionHandler:done]), nil);
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  CHECK(![note checkResourceIsReachableAndReturnError:NULL]);
  note = urlOf(m, @"note");
  SAME(note.path, [root.path stringByAppendingPathComponent:@"Docs/note 1.txt"]);
  SAME([NSString stringWithContentsOfURL:note encoding:NSUTF8StringEncoding error:NULL], @"hello again");  // it was here, so it was fetched again
  SAME(urlOf(m, @"plan"), nil);

  // What changes on disk goes to the server: a new file and folder, an edit, a new name, a deletion
  [[NSFileManager defaultManager] createDirectoryAtURL:[root URLByAppendingPathComponent:@"New"] withIntermediateDirectories:NO attributes:nil error:NULL];
  writes([root URLByAppendingPathComponent:@"New/a.txt"], @"a");
  writes(note, @"edited");
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME(textOf(@"a.txt"), @"a");
  SAME(named(@"a.txt").parentItemIdentifier, named(@"New").itemIdentifier);
  SAME(textOf(@"note 1.txt"), @"edited");
  CHECK(wasAsked(@"modify note 1.txt contents"));
  NSURL *better = [root URLByAppendingPathComponent:@"New/better.txt"];
  [[NSFileManager defaultManager] moveItemAtURL:note toURL:better error:NULL];
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  CHECK(wasAsked(@"modify better.txt name"));
  SAME(named(@"better.txt").itemIdentifier, @"note");
  NSString *a = named(@"a.txt").itemIdentifier;
  [[NSFileManager defaultManager] removeItemAtURL:[root URLByAppendingPathComponent:@"New/a.txt"] error:NULL];
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  CHECK(wasAsked([@"delete " stringByAppendingString:a]) && !named(@"a.txt"));
  rejects = YES;
  [[NSFileManager defaultManager] removeItemAtURL:better error:NULL];
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  rejects = NO;
  SAME(reads(urlOf(m, @"note")), @"edited");  // it came back

  // A name that the server has already, where this side does not know it yet
  put(@"twin", NSFileProviderRootContainerItemIdentifier, @"twin.txt", @"theirs");
  writes([root URLByAppendingPathComponent:@"twin.txt"], @"mine");
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  int mine = 0;
  @synchronized(lock) {
    for (Remote *r in server.allValues) if ([r.data isEqual:[@"mine" dataUsingEncoding:NSUTF8StringEncoding]] && [r.filename hasPrefix:@"twin "]) mine++;
  }
  CHECK(mine == 1);
  SAME(textOf(@"twin.txt"), @"theirs");

  // An upload that fails leaves the item pending until the provider says that it can go on
  refusal = [NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorNotAuthenticated userInfo:nil];
  __block int told = 0;
  id watch = [NSNotificationCenter.defaultCenter addObserverForName:NSFileProviderPendingSetDidChange object:nil queue:nil usingBlock:^(NSNotification *n) { told++; }];
  writes(urlOf(m, @"note"), @"later");
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  CHECK(waits(^{ return (BOOL)(told > 0); }) && wasAsked(@"pending"));
  id<NSFileProviderPendingSetEnumerator> pending = [m enumeratorForPendingItems];
  NSArray<NSFileProviderItem> *left = listed(pending);
  CHECK(left.count == 1 && ((id<NSFileProviderItem>)left[0]).uploadingError.code == NSFileProviderErrorNotAuthenticated && pending.domainVersion != nil && pending.refreshInterval > 0);
  CHECK(DONE([m evictItemWithIdentifier:@"note" completionHandler:done]).code == NSFileProviderErrorUnsyncedEdits);
  NSError *was = refusal;
  refusal = nil;
  SAME(DONE([m signalErrorResolved:was completionHandler:done]), nil);
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME(textOf(@"better.txt"), @"later");
  CHECK(listed([m enumeratorForPendingItems]).count == 0);
  [NSNotificationCenter.defaultCenter removeObserver:watch];

  // The provider asks for an import while it is given a new file: that comes after this one, and offers it again
  importsAt = @"midway";
  NSURL *midway = [root URLByAppendingPathComponent:@"midway.txt"];
  writes(midway, @"midway");
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  CHECK(!importsAt && wasAsked(@"create midway.txt?") && listed([m enumeratorForPendingItems]).count == 0);
  SAME(textOf(@"midway.txt"), @"midway");
  SAME(reads(urlOf(m, named(@"midway.txt").itemIdentifier)), @"midway");

  // Evicting, and downloading again
  note = urlOf(m, @"note");
  SAME(DONE([m evictItemWithIdentifier:@"note" completionHandler:done]), nil);
  CHECK(![note checkResourceIsReachableAndReturnError:NULL]);
  SAME(DONE([m requestDownloadForItemWithIdentifier:@"note" requestedRange:NSMakeRange(NSNotFound, 0) completionHandler:done]), nil);
  SAME([NSString stringWithContentsOfURL:note encoding:NSUTF8StringEncoding error:NULL], @"later");
  SAME(DONE([m evictItemWithIdentifier:@"docs" completionHandler:done]), nil);
  SAME(reads([root URLByAppendingPathComponent:@"Docs/more.txt"]), @"more");  // the folder was listed again for it
  put(@"kept", @"docs", @"kept.txt", @"k").capabilities = NSFileProviderItemCapabilitiesAllowsReading;
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME(reads(urlOf(m, @"kept")), @"k");
  CHECK(DONE([m evictItemWithIdentifier:@"kept" completionHandler:done]).code == NSFileProviderErrorNonEvictable);
  NSError *children = DONE([m evictItemWithIdentifier:@"docs" completionHandler:done]);
  CHECK(children.code == NSFileProviderErrorNonEvictableChildren && [children.userInfo[NSMultipleUnderlyingErrorsKey] count] == 1);
  SAME(DONE([m requestModificationOfFields:NSFileProviderItemContents forItemWithIdentifier:@"note" options:0 completionHandler:done]), nil);
  SAME(DONE([m waitForChangesOnItemsBelowItemWithIdentifier:NSFileProviderRootContainerItemIdentifier completionHandler:done]), nil);
  CHECK(wasAsked(@"modify better.txt contents"));

  // The provider's service, asked by name and by the file
  __block NSInteger count = 0;
  __block NSXPCConnection *line = nil;
  void (^use)(NSFileProviderService *) = ^(NSFileProviderService *s) {
    [s getFileProviderConnectionWithCompletionHandler:^(NSXPCConnection *c, NSError *e) {
      c.remoteObjectInterface = [NSXPCInterface interfaceWithProtocol:@protocol(Counting)];
      [c resume];
      line = c;
      [[c remoteObjectProxyWithErrorHandler:^(NSError *failed) { count = -1; }] countItemsWithReply:^(NSInteger n) { count = n; }];
    }];
  };
  [m getServiceWithName:@"dev.apksim.count" itemIdentifier:@"note" completionHandler:^(NSFileProviderService *s, NSError *e) { use(s); }];
  CHECK(waits(^{ return (BOOL)(count != 0); }) && count == (NSInteger)server.count);
  count = 0;
  [[NSFileManager defaultManager] getFileProviderServicesForItemAtURL:note completionHandler:^(NSDictionary<NSString *, NSFileProviderService *> *all, NSError *e) { use(all[@"dev.apksim.count"]); }];
  CHECK(waits(^{ return (BOOL)(count != 0); }) && count == (NSInteger)server.count);
  [line invalidate];

  // The domain goes, and leaves what was downloaded
  __block NSURL *preserved = nil;
  SAME(DONE([NSFileProviderManager removeDomain:d mode:NSFileProviderDomainRemovalModePreserveDownloadedUserData
                              completionHandler:^(NSURL *at, NSError *e) { preserved = at, done(e); }]), nil);
  SAME([NSString stringWithContentsOfURL:[preserved URLByAppendingPathComponent:@"New/better.txt"] encoding:NSUTF8StringEncoding error:NULL], @"later");
  CHECK(wasAsked(@"invalidate") && ![root checkResourceIsReachableAndReturnError:NULL]);
}

// A test of the provider runs the steps itself.
static NSArray *step(NSFileProviderManager *m, NSFileProviderTestingOperationType type) {
  NSMutableArray *some = [NSMutableArray array];
  for (id<NSFileProviderTestingOperation> o in [m listAvailableTestingOperationsWithError:NULL]) if (o.type == type) [some addObject:o];
  return some;
}
static void checkSteps(void) {
  start();
  NSFileProviderDomain *d = [[NSFileProviderDomain alloc] initWithIdentifier:@"steps" displayName:@"Steps"];
  NSFileProviderManager *m = [NSFileProviderManager managerForDomain:d];
  NSError *error = nil;
  SAME([m listAvailableTestingOperationsWithError:&error], nil);
  CHECK(error.code == NSFileProviderErrorProviderDomainNotFound);
  d.testingModes = NSFileProviderDomainTestingModeAlwaysEnabled | NSFileProviderDomainTestingModeInteractive;
  SAME(DONE([NSFileProviderManager addDomain:d completionHandler:done]), nil);
  NSArray *lists = step(m, NSFileProviderTestingOperationTypeChildrenEnumeration);
  CHECK(lists.count == 1 && [lists[0] conformsToProtocol:@protocol(NSFileProviderTestingChildrenEnumeration)]);
  SAME([(id<NSFileProviderTestingChildrenEnumeration>)lists[0] itemIdentifier], NSFileProviderRootContainerItemIdentifier);
  SAME([m runTestingOperations:lists error:&error], @{});
  CHECK([m runTestingOperations:lists error:&error].count == 1);  // it was done
  NSArray *news = step(m, NSFileProviderTestingOperationTypeIngestion);
  CHECK(news.count == 2 && [(id<NSFileProviderTestingIngestion>)news[0] side] == NSFileProviderTestingOperationSideFileProvider);
  SAME([m runTestingOperations:news error:&error], @{});
  NSArray<id<NSFileProviderTestingCreation>> *makes = step(m, NSFileProviderTestingOperationTypeCreation);
  CHECK(makes.count == 2 && makes[0].targetSide == NSFileProviderTestingOperationSideDisk && [makes[0].sourceItem.filename length]);
  SAME([m runTestingOperations:makes error:&error], @{});
  CHECK([m listAvailableTestingOperationsWithError:NULL].count == 0);

  // A file made here is taken in, then created at the provider, which refuses once.
  NSURL *root = urlOf(m, NSFileProviderRootContainerItemIdentifier);
  [@"mine" writeToURL:[root URLByAppendingPathComponent:@"mine.txt"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
  news = step(m, NSFileProviderTestingOperationTypeIngestion);
  CHECK(news.count == 1 && [(id<NSFileProviderTestingIngestion>)news[0] side] == NSFileProviderTestingOperationSideDisk);
  SAME([(id<NSFileProviderTestingIngestion>)news[0] item].filename, @"mine.txt");
  [m runTestingOperations:news error:NULL];
  makes = step(m, NSFileProviderTestingOperationTypeCreation);
  CHECK(makes.count == 1 && makes[0].targetSide == NSFileProviderTestingOperationSideFileProvider && !named(@"mine.txt"));
  refusal = [NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorInsufficientQuota userInfo:nil];
  NSDictionary *errors = [m runTestingOperations:makes error:NULL];
  CHECK([errors[makes[0]] code] == NSFileProviderErrorInsufficientQuota);
  refusal = nil;
  SAME(DONE([m signalErrorResolved:[NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorInsufficientQuota userInfo:nil] completionHandler:done]), nil);
  SAME([m runTestingOperations:step(m, NSFileProviderTestingOperationTypeCreation) error:NULL], @{});
  SAME(textOf(@"mine.txt"), @"mine");
  SAME(DONE([NSFileProviderManager removeDomain:d completionHandler:done]), nil);
}

// What a server may do that a disk does not expect.
static void checkOdd(void) {
  start();
  NSFileProviderDomain *d = [[NSFileProviderDomain alloc] initWithIdentifier:@"odd" displayName:@"Odd"];
  SAME(DONE([NSFileProviderManager addDomain:d completionHandler:done]), nil);
  NSFileProviderManager *m = [NSFileProviderManager managerForDomain:d];
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  NSURL *root = urlOf(m, NSFileProviderRootContainerItemIdentifier);
  // A folder with the name of the trash is no trash. An item may come before its folder, and that before its own. Folders in a ring are nowhere.
  put(@"deep", @"mid", @"deep.txt", @"deep"), put(@"mid", @"far", @"Mid", nil), put(@"far", NSFileProviderRootContainerItemIdentifier, @"Far", nil);
  put(@"bin", NSFileProviderRootContainerItemIdentifier, @".Trash", nil);
  put(@"ring", @"gnir", @"Ring", nil), put(@"gnir", @"ring", @"Gnir", nil), put(@"self", @"self", @"Self", nil);
  SAME(DONE([m signalEnumeratorForContainerItemIdentifier:NSFileProviderWorkingSetContainerItemIdentifier completionHandler:done]), nil);
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME(urlOf(m, @"deep").path, [root.path stringByAppendingPathComponent:@"Far/Mid/deep.txt"]);
  SAME(urlOf(m, @"ring"), nil);
  NSUInteger lookups;
  @synchronized(lock) { lookups = [asked filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF == 'lookup'"]].count; }
  CHECK(lookups > 0 && lookups < 20);
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  CHECK(named(@".Trash") && !wasAsked(@"delete bin"));
  // A name that a disk has and this side does not keep: the file stays.
  NSURL *longest = [root URLByAppendingPathComponent:[@"" stringByPaddingToLength:85 withString:@"長" startingAtIndex:0]];
  [@"long" writeToURL:longest atomically:NO encoding:NSUTF8StringEncoding error:NULL];  // its own name leaves no room for a temporary one
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  CHECK(wasAsked([@"create " stringByAppendingString:longest.lastPathComponent]) && [longest checkResourceIsReachableAndReturnError:NULL]);
  // A new file gets the identifier of the one that was deleted here, which the server does not know yet.
  byName = YES;
  NSURL *again = [root URLByAppendingPathComponent:@"again.txt"];
  writes(again, @"first");
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  stubborn = [NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorServerUnreachable userInfo:nil];
  [[NSFileManager defaultManager] removeItemAtURL:again error:NULL];
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  CHECK(wasAsked(@"delete again.txt"));
  writes(again, @"second");
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME([NSString stringWithContentsOfURL:again encoding:NSUTF8StringEncoding error:NULL], @"second");
  SAME(textOf(@"again.txt"), @"second");
  byName = NO, stubborn = nil;
  [NSFileProviderManager removeAllDomainsWithCompletionHandler:nil];  // nobody has to wait for it
  SAME(DONE([NSFileProviderManager removeAllDomainsWithCompletionHandler:done]), nil);
  // When all domains are gone the same one can come at once, and stays.
  start();
  __block BOOL added = NO;
  [NSFileProviderManager removeAllDomainsWithCompletionHandler:^(NSError *e) {
    [NSFileProviderManager addDomain:d completionHandler:^(NSError *wrong) { added = !e && !wrong; }];
  }];
  CHECK(waits(^{ return added; }));
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME(reads(urlOf(m, @"note")), @"hello");
  SAME(DONE([NSFileProviderManager removeDomain:d completionHandler:done]), nil);
}

static void checkImport(void) {
  start();
  NSURL *old = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:@"old"];
  [[NSFileManager defaultManager] createDirectoryAtURL:[old URLByAppendingPathComponent:@"Docs"] withIntermediateDirectories:YES attributes:nil error:NULL];
  [@"hello" writeToURL:[old URLByAppendingPathComponent:@"note.txt"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
  [@"own" writeToURL:[old URLByAppendingPathComponent:@"Docs/own.txt"] atomically:NO encoding:NSUTF8StringEncoding error:NULL];
  NSFileProviderDomain *d = [[NSFileProviderDomain alloc] initWithIdentifier:@"import" displayName:@"Import"];
  SAME(DONE([NSFileProviderManager importDomain:d fromDirectoryAtURL:old completionHandler:done]), nil);
  CHECK(![old checkResourceIsReachableAndReturnError:NULL]);
  NSFileProviderManager *m = [NSFileProviderManager managerForDomain:d];
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  CHECK(wasAsked(@"create note.txt?") && wasAsked(@"create own.txt?") && wasAsked(@"imported"));
  SAME(named(@"own.txt").parentItemIdentifier, @"docs");
  SAME(urlOf(m, @"note").lastPathComponent, @"note.txt");
  CHECK(DONE([NSFileProviderManager importDomain:d fromDirectoryAtURL:old completionHandler:done]).code == NSFileWriteFileExistsError);
  SAME(DONE([NSFileProviderManager removeAllDomainsWithCompletionHandler:done]), nil);
}
void checkFiles(void) {
  start();
  NSFileProviderDomainVersion *v = [NSFileProviderDomainVersion new];
  CHECK([v.next isEqual:v.next] && ![v.next isEqual:v]);
  SAME([NSKeyedUnarchiver unarchivedObjectOfClass:[NSFileProviderDomainVersion class] fromData:[NSKeyedArchiver archivedDataWithRootObject:v.next requiringSecureCoding:YES error:NULL] error:NULL], v.next);
  checkSync();
  checkSteps();
  checkOdd();
  checkImport();
}

// What is kept over a launch: a domain with a file that was downloaded, and a change that the provider refused; and what was done while a domain was
// disconnected, of which one hears after the launch and the other is removed.
static void away(NSString *identifier) {
  start();
  NSFileProviderDomain *d = [[NSFileProviderDomain alloc] initWithIdentifier:identifier displayName:identifier];
  SAME(DONE([NSFileProviderManager addDomain:d completionHandler:done]), nil);
  NSFileProviderManager *m = [NSFileProviderManager managerForDomain:d];
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  NSURL *root = urlOf(m, NSFileProviderRootContainerItemIdentifier);
  SAME(reads(urlOf(m, @"note")), @"hello");
  SAME(reads([root URLByAppendingPathComponent:@"Docs/plan.txt"]), @"one");
  SAME(DONE([m disconnectWithReason:@"" options:0 completionHandler:done]), nil);
  writes(urlOf(m, @"note"), @"edited away");
  writes([root URLByAppendingPathComponent:@"made away.txt"], @"made");
  if ([identifier isEqual:@"away"]) [[NSFileCoordinator new] coordinateWritingItemAtURL:[root URLByAppendingPathComponent:@"Docs/plan.txt"] options:NSFileCoordinatorWritingForDeleting error:NULL
                                                                             byAccessor:^(NSURL *at) { [[NSFileManager defaultManager] removeItemAtURL:at error:NULL]; }];
  CHECK(!wasAsked(@"modify note.txt contents"));
}
static void checkAway(void) {
  start();
  NSFileProviderManager *m = [NSFileProviderManager managerForDomain:[[NSFileProviderDomain alloc] initWithIdentifier:@"away" displayName:@"away"]];
  SAME(DONE([m reconnectWithCompletionHandler:done]), nil);
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME(textOf(@"note.txt"), @"edited away");
  SAME(textOf(@"made away.txt"), @"made");
  CHECK(wasAsked(@"delete plan"));
  // Nobody has asked for this one since the launch.
  __block NSURL *preserved = nil;
  SAME(DONE([NSFileProviderManager removeDomain:[[NSFileProviderDomain alloc] initWithIdentifier:@"left" displayName:@"left"] mode:NSFileProviderDomainRemovalModePreserveDirtyUserData
                              completionHandler:^(NSURL *at, NSError *e) { preserved = at, done(e); }]), nil);
  SAME([NSString stringWithContentsOfURL:[preserved URLByAppendingPathComponent:@"note.txt"] encoding:NSUTF8StringEncoding error:NULL], @"edited away");
  SAME([NSString stringWithContentsOfURL:[preserved URLByAppendingPathComponent:@"made away.txt"] encoding:NSUTF8StringEncoding error:NULL], @"made");
  CHECK(preserved && ![[preserved URLByAppendingPathComponent:@"Docs/plan.txt"] checkResourceIsReachableAndReturnError:NULL]);  // the provider has it as it is
}
void checkKeep(void) {
  away(@"away"), away(@"left");
  start();
  NSFileProviderDomain *d = [[NSFileProviderDomain alloc] initWithIdentifier:@"kept" displayName:@"Kept"];
  SAME(DONE([NSFileProviderManager addDomain:d completionHandler:done]), nil);
  NSFileProviderManager *m = [NSFileProviderManager managerForDomain:d];
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME(reads(urlOf(m, @"note")), @"hello");
  refusal = [NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorServerUnreachable userInfo:nil];
  writes(urlOf(m, @"note"), @"written before");
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
}
BOOL checkAgain(void) {  // NO: this is the first launch
  __block NSArray<NSFileProviderDomain *> *found = nil;
  [NSFileProviderManager getDomainsWithCompletionHandler:^(NSArray *all, NSError *e) { found = all; }];
  waits(^{ return (BOOL)(found != nil); });
  NSUInteger at = [[found valueForKey:@"identifier"] indexOfObject:@"kept"];
  if (!found || at == NSNotFound) return NO;
  checkAway();
  start();
  NSFileProviderManager *m = [NSFileProviderManager managerForDomain:found[at]];
  NSURL *note = urlOf(m, @"note");
  SAME([NSString stringWithContentsOfURL:note encoding:NSUTF8StringEncoding error:NULL], @"written before");
  SAME(DONE([m waitForStabilizationWithCompletionHandler:done]), nil);
  SAME(textOf(@"note.txt"), @"written before");
  CHECK(!wasAsked(@"fetch note.txt"));
  SAME(reads([urlOf(m, @"docs") URLByAppendingPathComponent:@"plan.txt"]), @"one");
  SAME(DONE([NSFileProviderManager removeAllDomainsWithCompletionHandler:done]), nil);
  return YES;
}
