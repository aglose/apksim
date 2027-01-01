// What the system does for a provider that leaves its files to it (NSFileProviderReplicatedExtension): it keeps a folder for each domain, takes what
// the provider lists into it, fetches a file when somebody reads it, and tells the provider what was changed on disk. The provider is an extension of
// the app and runs in the app's process, one object for each domain.
//
// The work of a domain is a list of operations that one queue does in turn. They are those that a test of the provider sees. An operation that failed
// stays, and its item is pending, until the provider signals that something is new or that the error is gone.
//
// A file that is not downloaded has a hidden placeholder in its place (.NAME.placeholder). Nothing watches the folder: it is looked through after a
// coordinated write, and before anything that a provider or a test asks for.
// UNDOCUMENTED: when the root is listed (at once), how names that collide are told apart ("name 2"), and what an operation that is no longer in the list
// fails with (cannotSynchronize).
#import "FileProvider_Private.h"

enum { MOST = 100000, DEEP = 128, TRIES = 3 };  // items of a domain, folders in folders, attempts at one operation
static const int64_t LIMIT = 120 * NSEC_PER_SEC;  // for one answer of the provider

@interface NSFileProviderDomainVersion ()
- (NSComparisonResult)_apxCompare:(NSFileProviderDomainVersion *)o;
@end

// ---- Answers of a provider, which may come on any queue, twice, or never ----
@interface ApxFPAnswer : NSObject {
 @package
  id _value, _other;
  NSError *_error;
  NSUInteger _fields;
  BOOL _fetch, _over;
  dispatch_semaphore_t _done;
}
@end
@implementation ApxFPAnswer
- (instancetype)init {
  if ((self = [super init])) _done = dispatch_semaphore_create(0);
  return self;
}
- (void)take:(dispatch_block_t)values {
  @synchronized(self) {
    if (_over) return;
    _over = YES;
    values();
  }
  dispatch_semaphore_signal(_done);
}
- (void)wait {
  if (dispatch_semaphore_wait(_done, dispatch_time(DISPATCH_TIME_NOW, LIMIT)))
    [self take:^{ self->_error = ApxFPError(NSFileProviderErrorCannotSynchronize, @"The provider did not answer."); }];
}
@end

// ---- Listing ----
@interface ApxFPObserver : NSObject <NSFileProviderEnumerationObserver, NSFileProviderChangeObserver> {
 @package
  NSMutableArray<ApxFPItem *> *_items;
  NSMutableArray<NSString *> *_gone;
  NSData *_next;
  BOOL _more, _over;
  NSError *_error;
  dispatch_semaphore_t _done;
}
@end
@implementation ApxFPObserver
- (instancetype)init {
  if ((self = [super init])) _items = [NSMutableArray array], _gone = [NSMutableArray array], _done = dispatch_semaphore_create(0);
  return self;
}
- (void)didEnumerateItems:(NSArray<id<NSFileProviderItem>> *)items {
  @synchronized(self) {
    for (id<NSFileProviderItem> one in items) {
      ApxFPItem *i = _over || _items.count >= MOST ? nil : [ApxFPItem from:one];
      if (i) [_items addObject:i];
    }
  }
}
- (void)didUpdateItems:(NSArray<id<NSFileProviderItem>> *)items { [self didEnumerateItems:items]; }
- (void)didDeleteItemsWithIdentifiers:(NSArray<NSString *> *)identifiers {
  @synchronized(self) { if (!_over && _gone.count < MOST) [_gone addObjectsFromArray:identifiers]; }
}
- (void)_apxEnd:(NSData *)next more:(BOOL)more error:(NSError *)error {
  @synchronized(self) {
    if (_over) return;
    _over = YES, _next = [next copy], _more = more, _error = error;
  }
  dispatch_semaphore_signal(_done);
}
- (void)finishEnumeratingUpToPage:(NSData *)next { [self _apxEnd:next more:next != nil error:nil]; }
- (void)finishEnumeratingChangesUpToSyncAnchor:(NSData *)anchor moreComing:(BOOL)more { [self _apxEnd:anchor more:more error:nil]; }
- (void)finishEnumeratingWithError:(NSError *)error { [self _apxEnd:nil more:NO error:error ?: ApxFPError(NSFileProviderErrorCannotSynchronize, @"The provider failed.")]; }
- (void)wait {
  if (dispatch_semaphore_wait(_done, dispatch_time(DISPATCH_TIME_NOW, LIMIT))) [self finishEnumeratingWithError:ApxFPError(NSFileProviderErrorCannotSynchronize, @"The provider did not answer.")];
}
@end

// ---- What is known of an item and of its file ----
@interface ApxFPRecord : NSObject {
 @package
  ApxFPItem *_item;
  BOOL _here;  // the folder was listed, the file downloaded
  BOOL _new;   // the provider has not made it yet: the identifier is one of our own
  BOOL _lost;  // no longer on disk, and the provider does not know yet
  uint64_t _node, _size;
  int64_t _time;
}
@end
@implementation ApxFPRecord
- (void)see:(const struct stat *)s { _node = s->st_ino, _size = (uint64_t)s->st_size, _time = s->st_mtimespec.tv_sec * 1000000000LL + s->st_mtimespec.tv_nsec; }
- (BOOL)same:(const struct stat *)s { return _size == (uint64_t)s->st_size && _time == s->st_mtimespec.tv_sec * 1000000000LL + s->st_mtimespec.tv_nsec; }
@end

#define ROOT NSFileProviderRootContainerItemIdentifier
#define TRASH NSFileProviderTrashContainerItemIdentifier
#define DISK NSFileProviderTestingOperationSideDisk
#define PROVIDER NSFileProviderTestingOperationSideFileProvider
#define FILES [NSFileManager defaultManager]

@implementation ApxFPEngine {
  NSFileProviderDomain *_domain;
  dispatch_queue_t _queue;
  NSMutableDictionary<NSString *, ApxFPRecord *> *_known;
  NSMutableArray<ApxFPOperation *> *_waiting, *_failed;
  NSMutableArray<dispatch_block_t> *_stable;
  NSData *_anchor;
  NSURL *_state;
  BOOL _interactive, _closed, _importing, _dirty, _hereChanged, _listed;
  NSSet *_told;  // the pending items as the provider was last told
  // Items whose folder is not known yet, by that folder and then by their own identifiers; the folder of each; and the folders that were looked up for them.
  NSMutableDictionary<NSString *, NSMutableDictionary<NSString *, ApxFPOperation *> *> *_orphans;
  NSMutableDictionary<NSString *, NSString *> *_orphaned;
  NSMutableSet<NSString *> *_sought;
}
static NSMutableDictionary<NSString *, ApxFPEngine *> *gEngines;  // guarded by itself
static const char HERE;
+ (void)initialize {
  if (self == [ApxFPEngine class]) gEngines = [NSMutableDictionary dictionary];
}
static NSURL *home(NSString *identifier) {
  return [[ApxFPStorage() URLByAppendingPathComponent:@"Domains" isDirectory:YES] URLByAppendingPathComponent:ApxFPFolderName(identifier) isDirectory:YES];
}
+ (ApxFPEngine *)of:(NSFileProviderDomain *)asked {
  NSString *identifier = asked.identifier;
  Class class = ApxFPProviderClass();
  if (!identifier || ![class conformsToProtocol:@protocol(NSFileProviderReplicatedExtension)]) return nil;
  @synchronized(gEngines) {
    ApxFPEngine *e = gEngines[identifier];
    NSFileProviderDomain *domain = e ? nil : ApxFPDomain(identifier);
    if (!domain.replicated) return e;
    e = [self new];
    e->_domain = domain, e->_interactive = (domain.testingModes & NSFileProviderDomainTestingModeInteractive) != 0;
    e->_queue = dispatch_queue_create("file-provider", NULL);
    dispatch_queue_set_specific(e->_queue, &HERE, (__bridge void *)e, NULL);
    e->_known = [NSMutableDictionary dictionary], e->_waiting = [NSMutableArray array], e->_failed = [NSMutableArray array], e->_stable = [NSMutableArray array];
    e->_orphans = [NSMutableDictionary dictionary], e->_orphaned = [NSMutableDictionary dictionary], e->_sought = [NSMutableSet set];
    e->_folder = home(identifier).path, e->_told = [NSSet set];
    e->_state = [[ApxFPStorage() URLByAppendingPathComponent:@".sync" isDirectory:YES] URLByAppendingPathComponent:ApxFPFolderName(identifier)];
    [FILES createDirectoryAtPath:e->_folder withIntermediateDirectories:YES attributes:nil error:NULL];
    [FILES createDirectoryAtURL:e->_state.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    [e _apxLoad];
    e.disconnected = domain.disconnected;
    gEngines[identifier] = e;
    dispatch_async(e->_queue, ^{  // before anything else there: the provider may already ask the manager while it is made
      e->_provider = [[class alloc] initWithDomain:domain];
      if (!e->_provider) e->_closed = YES;
    });
    BOOL never = ![FILES fileExistsAtPath:e->_state.path] && [FILES contentsOfDirectoryAtPath:e->_folder error:NULL].count;
    if (never) [e later:^{ [e import:ROOT]; }];  // files that the provider was never asked about: the domain was made from a folder
    else if (!e->_known[ROOT]->_here) [e later:^{ [e _apxAdd:NSFileProviderTestingOperationTypeChildrenEnumeration side:PROVIDER identifier:ROOT item:nil]; }];
    return e;
  }
}
+ (ApxFPEngine *)holding:(NSURL *)url inside:(NSString **)path {
  NSString *file = url.URLByStandardizingPath.path, *all = [ApxFPStorage() URLByAppendingPathComponent:@"Domains"].URLByStandardizingPath.path;
  if (![file hasPrefix:[all stringByAppendingString:@"/"]]) return nil;
  NSString *rest = [file substringFromIndex:all.length + 1], *name = rest.pathComponents.firstObject;
  for (NSFileProviderDomain *d in ApxFPDomains()) {
    if (![ApxFPFolderName(d.identifier) isEqual:name]) continue;
    if (path) *path = rest.length > name.length ? [rest substringFromIndex:name.length + 1] : @"";
    return [self of:d];
  }
  return nil;
}
static NSURL *preserving(void) { return [[ApxFPStorage() URLByAppendingPathComponent:@"Preserved"] URLByAppendingPathComponent:[NSUUID UUID].UUIDString isDirectory:YES]; }
// Without the app's provider nobody knows what it has, so all of the folder is preserved.
static NSURL *apart(NSURL *folder) {
  NSURL *to = preserving();
  if (![FILES contentsOfDirectoryAtPath:folder.path error:NULL].count) return nil;
  [FILES createDirectoryAtURL:to.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
  return [FILES moveItemAtURL:folder toURL:to error:NULL] ? to : nil;
}
+ (void)forget:(NSFileProviderDomain *)domain mode:(NSFileProviderDomainRemovalMode)mode then:(void (^)(NSURL *))done {
  ApxFPEngine *e;
  @synchronized(gEngines) {
    e = gEngines[domain.identifier];
    [gEngines removeObjectForKey:domain.identifier];
  }
  dispatch_async(e ? e->_queue : dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
    NSURL *folder = home(domain.identifier), *kept = nil;
    if (mode != NSFileProviderDomainRemovalModeRemoveAll) kept = e ? [e _apxPreserve:mode] : apart(folder);
    if (e && !e->_closed) {
      e->_closed = YES;
      [e->_provider invalidate];
    }
    [FILES removeItemAtURL:[[ApxFPStorage() URLByAppendingPathComponent:@".sync"] URLByAppendingPathComponent:ApxFPFolderName(domain.identifier)] error:NULL];
    [FILES removeItemAtURL:folder error:NULL];
    done(kept);
  });
}
// Moves what is to be kept out of the domain: the files that the provider does not have as they are, or every one that is here.
- (NSURL *)_apxPreserve:(NSFileProviderDomainRemovalMode)mode {
  [self scan];
  NSURL *to = preserving();
  BOOL any = NO;
  for (NSString *identifier in _known) {
    ApxFPRecord *r = _known[identifier];
    if (r->_item.folder || !r->_here || r->_lost || (mode == NSFileProviderDomainRemovalModePreserveDirtyUserData && ![self _apxOwes:identifier])) continue;
    NSString *path = [self pathOf:identifier];
    if (!path) continue;
    NSURL *there = [to URLByAppendingPathComponent:[path substringFromIndex:_folder.length + 1]];
    [FILES createDirectoryAtURL:there.URLByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    any |= [FILES moveItemAtURL:[NSURL fileURLWithPath:path] toURL:there error:NULL];
  }
  return any ? to : nil;
}

// ---- The queue ----
- (void)later:(dispatch_block_t)block {
  dispatch_async(_queue, ^{ [self _apxDo:block]; });
}
- (NSString *)domain { return _domain.identifier; }
+ (BOOL)working { return dispatch_get_specific(&HERE) != NULL; }
- (void)now:(dispatch_block_t)block {
  if (dispatch_get_specific(&HERE) == (__bridge void *)self) return block();  // the provider asks in the middle of an operation
  if (!NSThread.isMainThread) return dispatch_sync(_queue, ^{ [self _apxDo:block]; });
  // The provider may need the main thread for its answer.
  dispatch_semaphore_t over = dispatch_semaphore_create(0);
  dispatch_async(_queue, ^{
    [self _apxDo:block];
    dispatch_semaphore_signal(over);
  });
  while (dispatch_semaphore_wait(over, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_MSEC)))
    [[NSRunLoop currentRunLoop] runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.005]];
}
- (void)_apxDo:(dispatch_block_t)block {
  @autoreleasepool {
    if (!_closed) {
      if (![FILES fileExistsAtPath:_folder]) [self _apxStartOver];
      block();
      [self _apxDrain];
    } else {
      block();
    }
  }
}
- (void)_apxDrain {
  for (int n = 0; !_interactive && _waiting.count && n < 4 * MOST && !self.disconnected && !_closed; n++) {
    @autoreleasepool {
      ApxFPOperation *o = _waiting[0];
      [_waiting removeObjectAtIndex:0];
      [self _apxPerform:o];
    }
  }
  [self _apxReadVersion];
  if (!_waiting.count && _importing) {
    _importing = NO;
    if ([(id)_provider respondsToSelector:@selector(importDidFinishWithCompletionHandler:)]) [_provider importDidFinishWithCompletionHandler:^{}];
  }
  if (_hereChanged) {
    _hereChanged = NO, _dirty = YES, _generation++;
    if ([(id)_provider respondsToSelector:@selector(materializedItemsDidChangeWithCompletionHandler:)]) [_provider materializedItemsDidChangeWithCompletionHandler:^{}];
    [self _apxPost:NSFileProviderMaterializedSetDidChange];
  }
  if (!_waiting.count) [self _apxGiveUp];
  NSMutableSet *pending = [NSMutableSet set];
  for (ApxFPOperation *o in _failed) if (o.itemIdentifier) [pending addObject:o.itemIdentifier];
  if (![pending isEqual:_told]) {
    _told = pending, _generation++;
    if ([(id)_provider respondsToSelector:@selector(pendingItemsDidChangeWithCompletionHandler:)]) [_provider pendingItemsDidChangeWithCompletionHandler:^{}];
    [self _apxPost:NSFileProviderPendingSetDidChange];
  }
  if (_dirty) [self _apxSave];
  if (_waiting.count) return;
  NSArray<dispatch_block_t> *stable = _stable;
  _stable = [NSMutableArray array];
  for (dispatch_block_t done in stable) done();
}
- (void)_apxPost:(NSString *)name {
  ApxOnMain(^{ [NSNotificationCenter.defaultCenter postNotificationName:name object:nil]; });
}
- (void)whenStable:(dispatch_block_t)done { [_stable addObject:[done copy]]; }
- (void)_apxReadVersion {
  if (![(id)_provider conformsToProtocol:@protocol(NSFileProviderDomainState)]) return;
  NSFileProviderDomainVersion *v = ((id<NSFileProviderDomainState>)_provider).domainVersion;
  if (v && (!_version || [v _apxCompare:_version] == NSOrderedDescending)) _version = v;  // a lower one is ignored, as documented
}
- (NSFileProviderRequest *)_apxRequest {
  NSFileProviderRequest *r = [NSFileProviderRequest new];
  r.domainVersion = _version;
  return r;
}

// ---- Kept over launches ----
// Whether it is, or leads to, a change that the provider is to hear of.
static BOOL owes(ApxFPOperation *o) {
  return o.side == PROVIDER ? o.type >= NSFileProviderTestingOperationTypeCreation && o.type <= NSFileProviderTestingOperationTypeDeletion
                            : o.type == NSFileProviderTestingOperationTypeIngestion || o.type == NSFileProviderTestingOperationTypeCollisionResolution;
}
- (void)_apxSave {
  NSMutableArray *all = [NSMutableArray array];
  for (ApxFPRecord *r in _known.allValues)
    [all addObject:@{@"item" : [r->_item plist], @"here" : @(r->_here), @"new" : @(r->_new), @"lost" : @(r->_lost), @"node" : @(r->_node), @"size" : @(r->_size), @"time" : @(r->_time)}];
  // What the provider has yet to hear of, also what was only seen on disk so far. The rest comes again when it lists its items.
  NSMutableArray *owed = [NSMutableArray array];
  for (ApxFPOperation *o in [_waiting arrayByAddingObjectsFromArray:_failed])
    if (o.itemIdentifier && owes(o)) [owed addObject:@[ @(o.type), o.itemIdentifier, @(o.changedFields), @(o.side), @(o.item != nil), @(o->_create), @(o->_modify) ]];
  NSMutableDictionary *d = [@{@"items" : all, @"owed" : owed} mutableCopy];
  d[@"anchor"] = _anchor;
  [[NSPropertyListSerialization dataWithPropertyList:d format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL] writeToURL:_state options:NSDataWritingAtomic error:NULL];
  _dirty = NO;
}
- (ApxFPRecord *)_apxContainer:(NSString *)identifier {
  ApxFPRecord *r = [ApxFPRecord new];
  ApxFPItem *i = r->_item = [ApxFPItem new];
  i.itemIdentifier = i.parentItemIdentifier = identifier, i.filename = identifier == ROOT ? _domain.displayName : @".Trash", i.contentType = UTTypeFolder;
  i.capabilities = NSFileProviderItemCapabilitiesAllowsAll;
  i.itemVersion = [[NSFileProviderItemVersion alloc] initWithContentVersion:[NSData data] metadataVersion:[NSData data]];
  return r;
}
- (void)_apxLoad {
  _known[ROOT] = [self _apxContainer:ROOT];
  if (_domain.supportsSyncingTrash) _known[TRASH] = [self _apxContainer:TRASH];
  NSData *data = [NSData dataWithContentsOfURL:_state];
  NSDictionary *d = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:NULL] : nil;
  if (![d isKindOfClass:[NSDictionary class]] || ![d[@"items"] isKindOfClass:[NSArray class]]) return;
  _anchor = [d[@"anchor"] isKindOfClass:[NSData class]] ? d[@"anchor"] : nil;
  for (NSDictionary *one in d[@"items"]) {
    if (![one isKindOfClass:[NSDictionary class]]) continue;
    ApxFPRecord *r = [ApxFPRecord new];
    if (!(r->_item = [ApxFPItem fromPlist:one[@"item"]])) continue;
    r->_here = [one[@"here"] boolValue], r->_new = [one[@"new"] boolValue], r->_lost = [one[@"lost"] boolValue];
    r->_node = [one[@"node"] unsignedLongLongValue], r->_size = [one[@"size"] unsignedLongLongValue], r->_time = [one[@"time"] longLongValue];
    _known[r->_item.itemIdentifier] = r;
  }
  for (NSArray *one in [d[@"owed"] isKindOfClass:[NSArray class]] ? d[@"owed"] : @[]) {
    if (![one isKindOfClass:[NSArray class]] || one.count != 7 || ![one[1] isKindOfClass:[NSString class]]) continue;
    ApxFPRecord *r = _known[one[1]];
    ApxFPOperation *o = r ? [ApxFPOperation type:[one[0] integerValue] side:[one[3] integerValue] identifier:one[1] item:[one[4] boolValue] ? r->_item : nil] : nil;
    if (!o || !owes(o)) continue;
    o = [self _apxAdd:o.type side:o.side identifier:one[1] item:o.item];
    o.changedFields = [one[2] unsignedIntegerValue], o->_create = [one[5] unsignedIntegerValue], o->_modify = [one[6] unsignedIntegerValue];
  }
}
// The folder is gone, all of it: that is no wish to delete everything at the provider.
- (void)_apxStartOver {
  [FILES createDirectoryAtPath:_folder withIntermediateDirectories:YES attributes:nil error:NULL];
  [_known removeAllObjects], [_waiting removeAllObjects], [_failed removeAllObjects];
  [_orphans removeAllObjects], [_orphaned removeAllObjects], [_sought removeAllObjects];
  [FILES removeItemAtURL:_state error:NULL];
  _anchor = nil, _listed = NO;
  [self _apxLoad];
  [self _apxAdd:NSFileProviderTestingOperationTypeChildrenEnumeration side:PROVIDER identifier:ROOT item:nil];
}

// ---- Where an item is ----
static NSString *diskName(ApxFPItem *i) { return [i.filename stringByReplacingOccurrencesOfString:@"/" withString:@":"]; }
- (NSString *)_apxPlace:(NSString *)name in:(NSString *)parent {
  NSMutableArray *parts = [NSMutableArray array];
  if (name) [parts addObject:name];
  for (int deep = 0; ![parent isEqual:ROOT]; deep++) {
    ApxFPRecord *r = _known[parent];
    if (!r || !r->_item.folder || deep > DEEP) return nil;  // unknown, or folders in a ring
    [parts insertObject:diskName(r->_item) atIndex:0];
    if ([parent isEqual:TRASH]) break;
    parent = r->_item.parentItemIdentifier;
  }
  return parts.count ? [_folder stringByAppendingPathComponent:[parts componentsJoinedByString:@"/"]] : _folder;
}
- (NSString *)pathOf:(NSString *)identifier {
  ApxFPRecord *r = _known[identifier];
  if (!r) return nil;
  if ([identifier isEqual:ROOT]) return _folder;
  if ([identifier isEqual:TRASH]) return [self _apxPlace:nil in:TRASH];
  return [self _apxPlace:diskName(r->_item) in:r->_item.parentItemIdentifier];
}
static NSString *hidden(NSString *path) { return ApxFPPlaceholder([NSURL fileURLWithPath:path]).path; }
- (NSString *)_apxFileOf:(ApxFPRecord *)r {
  NSString *path = [self pathOf:r->_item.itemIdentifier];
  return r->_here || r->_item.folder || !path ? path : hidden(path);
}
- (NSString *)identifierAt:(NSString *)path {
  NSString *at = ROOT;
  for (NSString *part in path.pathComponents) {
    NSString *next = nil;
    for (NSString *identifier in _known) {
      ApxFPRecord *r = _known[identifier];
      if (!r->_lost && ![identifier isEqual:at] && [r->_item.parentItemIdentifier isEqual:at] && [diskName(r->_item) isEqual:part]) next = identifier;
    }
    if (!next && [at isEqual:ROOT] && [part isEqual:@".Trash"] && _known[TRASH]) next = TRASH;
    if (!next) return nil;
    at = next;
  }
  return at;
}
static ApxFPItem *itemOf(ApxFPRecord *r) { return r ? r->_item : nil; }
- (ApxFPItem *)known:(NSString *)identifier {
  ApxFPRecord *r = identifier ? _known[identifier] : nil;
  return r && !r->_lost ? r->_item : nil;
}
- (NSArray<NSString *> *)_apxBelow:(NSString *)top {  // it and everything in it
  NSMutableDictionary<NSString *, NSMutableArray *> *children = [NSMutableDictionary dictionary];
  for (NSString *identifier in _known) {
    NSString *parent = _known[identifier]->_item.parentItemIdentifier;
    if ([parent isEqual:identifier]) continue;
    [children[parent] = children[parent] ?: [NSMutableArray array] addObject:identifier];
  }
  NSMutableOrderedSet *all = [NSMutableOrderedSet orderedSetWithObject:top];
  for (NSUInteger i = 0; i < all.count; i++) [all addObjectsFromArray:children[all[i]] ?: @[]];
  return all.array;
}
// Whether the provider has yet to hear of a change of it.
- (ApxFPOperation *)_apxOwes:(NSString *)identifier {
  for (NSArray<ApxFPOperation *> *some in @[ _waiting, _failed ])
    for (ApxFPOperation *o in some)
      if ([o.itemIdentifier isEqual:identifier] && owes(o)) return o;
  return nil;
}

- (void)_apxForget:(NSString *)top {
  NSSet *all = [NSSet setWithArray:[self _apxBelow:top]];
  for (NSString *one in all) {
    if (_known[one] && _known[one]->_here) _hereChanged = YES;
    [_known removeObjectForKey:one];
  }
  for (NSMutableArray<ApxFPOperation *> *some in @[ _waiting, _failed ])
    for (NSUInteger i = some.count; i--;)
      if ([all containsObject:some[i].itemIdentifier]) [some removeObjectAtIndex:i];
}

// ---- Operations ----
- (ApxFPOperation *)_apxAdd:(NSFileProviderTestingOperationType)type side:(NSFileProviderTestingOperationSide)side identifier:(NSString *)identifier item:(ApxFPItem *)item {
  ApxFPOperation *o = [ApxFPOperation type:type side:side identifier:identifier item:item];
  o.targetItemBaseVersion = itemOf(_known[o.itemIdentifier]).itemVersion;
  o.domainVersion = _version;
  // The same thing again takes the place of one that waits or has failed.
  for (NSMutableArray<ApxFPOperation *> *some in @[ _waiting, _failed ])
    for (NSUInteger i = some.count; i--;) {
      ApxFPOperation *old = some[i];
      if (old.type != type || old.side != side || ![old.itemIdentifier isEqual:o.itemIdentifier]) continue;
      o.changedFields |= old.changedFields;
      if (old.targetItemBaseVersion) o.targetItemBaseVersion = old.targetItemBaseVersion;
      [some removeObjectAtIndex:i];
    }
  if (_waiting.count < 4 * MOST) [_waiting addObject:o];
  _dirty = YES;
  return o;
}
- (NSError *)_apxPerform:(ApxFPOperation *)o {
  o->_tries++;
  NSError *error = nil;
  BOOL disk = o.side == DISK;
  switch (o.type) {
    case NSFileProviderTestingOperationTypeIngestion: error = disk ? [self _apxTakeFromDisk:o] : [self _apxTakeFromProvider:o]; break;
    case NSFileProviderTestingOperationTypeLookup: error = [self _apxLookUp:o.itemIdentifier]; break;
    case NSFileProviderTestingOperationTypeCreation: error = disk ? [self _apxPut:o.item] : [self _apxCreate:o]; break;
    case NSFileProviderTestingOperationTypeModification: error = disk ? [self _apxChange:o.item fields:o.changedFields] : [self _apxModify:o]; break;
    case NSFileProviderTestingOperationTypeDeletion: error = disk ? [self _apxDrop:o.itemIdentifier] : [self _apxDelete:o]; break;
    case NSFileProviderTestingOperationTypeContentFetch: error = [self _apxFetch:o.itemIdentifier]; break;
    case NSFileProviderTestingOperationTypeChildrenEnumeration: error = [self _apxList:o.itemIdentifier]; break;
    case NSFileProviderTestingOperationTypeCollisionResolution:
      if (_known[o.itemIdentifier] && !_known[o.itemIdentifier]->_new) [self _apxAdd:NSFileProviderTestingOperationTypeModification side:PROVIDER identifier:nil item:o.item].changedFields = NSFileProviderItemFilename;
      break;
  }
  o->_error = error;
  if (error) [_failed addObject:o];
  _dirty = YES;
  return error;
}
- (void)retry {
  NSArray *again = _failed;
  [_sought removeAllObjects];
  _failed = [NSMutableArray array];
  for (ApxFPOperation *o in again) o->_tries = 0;
  [_waiting addObjectsFromArray:again];
}

// ---- From the provider to the disk ----
- (void)_apxAdopt:(NSString *)identifier {
  NSString *parent = _orphaned[identifier];
  if (!parent) return;
  [_orphans[parent] removeObjectForKey:identifier];
  if (!_orphans[parent].count) [_orphans removeObjectForKey:parent];
  [_orphaned removeObjectForKey:identifier];
}
// The folder is there now: what waited for it goes on.
- (void)_apxHere:(NSString *)parent {
  NSDictionary<NSString *, ApxFPOperation *> *all = _orphans[parent];
  if (!all) return;
  [_orphans removeObjectForKey:parent];
  [_orphaned removeObjectsForKeys:all.allKeys];
  [_waiting addObjectsFromArray:all.allValues];
}
- (void)_apxGiveUp {
  for (NSDictionary<NSString *, ApxFPOperation *> *some in _orphans.allValues)
    for (ApxFPOperation *o in some.allValues) {
      o->_error = ApxFPError(NSFileProviderErrorNoSuchItem, @"The item is in a folder that the provider does not know.");
      [_failed addObject:o];
    }
  [_orphans removeAllObjects], [_orphaned removeAllObjects], [_sought removeAllObjects];
}
- (NSError *)_apxTakeFromProvider:(ApxFPOperation *)o {
  ApxFPItem *item = o.item;
  ApxFPRecord *r = _known[o.itemIdentifier];
  if ([o.itemIdentifier isEqual:ROOT] || [o.itemIdentifier isEqual:TRASH]) return nil;
  [self _apxAdopt:o.itemIdentifier];  // this is newer than one that waits for its folder
  if (!item) {
    if (r) [self _apxAdd:NSFileProviderTestingOperationTypeDeletion side:DISK identifier:o.itemIdentifier item:nil];
    return nil;
  }
  NSString *parent = item.parentItemIdentifier;
  if ([parent isEqual:TRASH] && !_known[TRASH]) {  // the provider's trash is not shown, so what goes there leaves
    if (r) [self _apxAdd:NSFileProviderTestingOperationTypeDeletion side:DISK identifier:o.itemIdentifier item:nil];
    return nil;
  }
  if (!_known[parent]) {  // it waits until the folder is there. Folders in a ring never are
    [_orphans[parent] = _orphans[parent] ?: [NSMutableDictionary dictionary] setObject:o forKey:o.itemIdentifier];
    _orphaned[o.itemIdentifier] = parent;
    if (![_sought containsObject:parent]) {
      [_sought addObject:parent];
      [self _apxAdd:NSFileProviderTestingOperationTypeLookup side:PROVIDER identifier:parent item:nil];
    }
    return nil;
  }
  if (!r) {
    [self _apxAdd:NSFileProviderTestingOperationTypeCreation side:DISK identifier:nil item:item];
    return nil;
  }
  if ([self _apxOwes:o.itemIdentifier]) return nil;  // the provider answers with the item when it has heard of our change
  NSFileProviderItemFields fields = ApxFPChanges(r->_item, item);
  if (fields) [self _apxAdd:NSFileProviderTestingOperationTypeModification side:DISK identifier:nil item:item].changedFields = fields;
  else r->_item = item;
  return nil;
}
// A path in the folder that nothing has yet: the name, or the name with a number.
- (NSString *)_apxFree:(ApxFPItem *)item not:(NSString *)own {
  NSString *name = diskName(item), *path = [self _apxPlace:name in:item.parentItemIdentifier], *ending = name.pathExtension, *stem = name.stringByDeletingPathExtension;
  struct stat s;
  for (int n = 2; path && n < 10000; n++) {
    if ([path isEqual:own] || (lstat(path.fileSystemRepresentation, &s) && lstat(hidden(path).fileSystemRepresentation, &s))) return path;
    NSString *next = [NSString stringWithFormat:@"%@ %d", stem, n];
    path = [self _apxPlace:ending.length ? [next stringByAppendingPathExtension:ending] : next in:item.parentItemIdentifier];
  }
  return nil;
}
// Takes the name that it got on disk.
- (void)_apxNamed:(NSString *)path record:(ApxFPRecord *)r {
  if ([path.lastPathComponent isEqual:diskName(r->_item)]) return;
  r->_item = [r->_item copy];
  r->_item.filename = path.lastPathComponent;
  [self _apxAdd:NSFileProviderTestingOperationTypeCollisionResolution side:DISK identifier:nil item:r->_item];
}
- (void)_apxSee:(ApxFPRecord *)r {
  struct stat s;
  if (!lstat([self _apxFileOf:r].fileSystemRepresentation, &s)) [r see:&s];
}
static NSError *notOnDisk(void) { return [NSError errorWithDomain:NSPOSIXErrorDomain code:errno ?: EIO userInfo:nil]; }
- (NSError *)_apxPut:(ApxFPItem *)item {
  if (_known[item.itemIdentifier]) return [self _apxChange:item fields:ApxFPChanges(_known[item.itemIdentifier]->_item, item)];
  if (_known.count >= MOST) return ApxFPError(NSFileProviderErrorCannotSynchronize, @"The domain has too many items.");
  NSString *path = [self _apxFree:item not:nil];
  if (!path) return ApxFPError(NSFileProviderErrorNoSuchItem, @"The folder of the item is not here.");
  [FILES createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
  NSError *error = nil;
  if (item.folder) {
    if (mkdir(path.fileSystemRepresentation, 0755)) return notOnDisk();
  } else {
    if ([item.contentType conformsToType:UTTypeSymbolicLink]) apx_gap("FileProvider: a symbolic link of a provider is kept as a file without content");
    if (![NSFileProviderManager writePlaceholderAtURL:[NSURL fileURLWithPath:hidden(path)] withMetadata:item error:&error]) return error;
  }
  ApxFPRecord *r = [ApxFPRecord new];
  r->_item = item;
  _known[item.itemIdentifier] = r;
  [self _apxNamed:path record:r];
  [self _apxSee:r];
  [self _apxHere:item.itemIdentifier];
  if (!item.folder && item.contentPolicy == NSFileProviderContentPolicyDownloadEagerlyAndKeepDownloaded)
    [self _apxAdd:NSFileProviderTestingOperationTypeContentFetch side:PROVIDER identifier:item.itemIdentifier item:nil];
  return nil;
}
// Moves its file to where `item` says, and makes that the item.
- (NSError *)_apxBecome:(ApxFPItem *)item record:(ApxFPRecord *)r {
  NSString *from = [self pathOf:r->_item.itemIdentifier];
  for (NSString *up = item.parentItemIdentifier, *last = nil; up && ![up isEqual:last]; last = up, up = itemOf(_known[up]).parentItemIdentifier)
    if ([up isEqual:r->_item.itemIdentifier]) return ApxFPError(NSFileProviderErrorCannotSynchronize, @"A folder cannot be in itself.");
  NSString *to = [self _apxFree:item not:from];
  if (!from || !to) return ApxFPError(NSFileProviderErrorNoSuchItem, @"The folder of the item is not here.");
  if (![from isEqual:to]) {
    BOOL placeholder = !r->_here && !item.folder;
    [FILES createDirectoryAtPath:to.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:NULL];
    if (rename((placeholder ? hidden(from) : from).fileSystemRepresentation, (placeholder ? hidden(to) : to).fileSystemRepresentation)) return notOnDisk();
  }
  r->_item = item;
  [self _apxNamed:to record:r];
  return nil;
}
- (NSError *)_apxChange:(ApxFPItem *)item fields:(NSFileProviderItemFields)fields {
  ApxFPRecord *r = _known[item.itemIdentifier];
  if (!r) return [self _apxPut:item];
  struct stat s;
  if (r->_here && !item.folder && fields & NSFileProviderItemContents && !lstat([self pathOf:item.itemIdentifier].fileSystemRepresentation, &s) && ![r same:&s]) {
    [self scan];  // it was written to meanwhile: the provider gets that, with the version it was made from, and decides
    return nil;
  }
  NSError *error = [self _apxBecome:item record:r];
  if (error || item.folder || !(fields & NSFileProviderItemContents)) return error;
  if (r->_here && item.contentPolicy == NSFileProviderContentPolicyDownloadLazilyAndEvictOnRemoteUpdate) return [self _apxEmpty:r];
  if (r->_here || item.contentPolicy == NSFileProviderContentPolicyDownloadEagerlyAndKeepDownloaded)
    [self _apxAdd:NSFileProviderTestingOperationTypeContentFetch side:PROVIDER identifier:item.itemIdentifier item:nil];
  else
    [NSFileProviderManager writePlaceholderAtURL:[NSURL fileURLWithPath:hidden([self pathOf:item.itemIdentifier])] withMetadata:item error:&error], [self _apxSee:r];
  return error;
}
- (NSError *)_apxDrop:(NSString *)identifier {
  ApxFPRecord *r = _known[identifier];
  if (!r) return nil;
  NSArray *all = [self _apxBelow:identifier];
  for (NSString *one in all)
    if ([self _apxOwes:one]) return ApxFPError(NSFileProviderErrorUnsyncedEdits, @"Something in it was changed here.");
  NSString *path = [self _apxFileOf:r];
  NSError *error = nil;
  if (path && [FILES fileExistsAtPath:path] && ![FILES removeItemAtPath:path error:&error]) return error;
  [self _apxForget:identifier];
  return nil;
}
- (NSError *)_apxEmpty:(ApxFPRecord *)r {
  NSString *path = [self pathOf:r->_item.itemIdentifier];
  NSError *error = nil;
  if (![NSFileProviderManager writePlaceholderAtURL:[NSURL fileURLWithPath:hidden(path)] withMetadata:r->_item error:&error]) return error;
  unlink(path.fileSystemRepresentation);
  r->_here = NO, _hereChanged = YES;
  [self _apxSee:r];
  return nil;
}
- (NSError *)_apxFetch:(NSString *)identifier {
  ApxFPRecord *r = _known[identifier];
  if (!r || r->_item.folder || r->_lost) return r ? nil : ApxFPError(NSFileProviderErrorNoSuchItem, @"There is no such item.");
  NSString *path = [self pathOf:identifier];
  struct stat s;
  if (!path) return ApxFPError(NSFileProviderErrorNoSuchItem, @"The folder of the item is not here.");
  ApxFPAnswer *a = [ApxFPAnswer new];
  void (^take)(NSURL *, id<NSFileProviderItem>, NSError *) = ^(NSURL *url, id<NSFileProviderItem> item, NSError *error) {
    [a take:^{ a->_value = url, a->_other = item ? [ApxFPItem from:item] : nil, a->_error = error; }];
  };
  if (r->_here && [(id)_provider conformsToProtocol:@protocol(NSFileProviderIncrementalContentFetching)])
    [(id<NSFileProviderIncrementalContentFetching>)_provider fetchContentsForItemWithIdentifier:identifier version:r->_item.itemVersion usingExistingContentsAtURL:[NSURL fileURLWithPath:path]
                                                                                existingVersion:r->_item.itemVersion request:[self _apxRequest] completionHandler:take];
  else
    [_provider fetchContentsForItemWithIdentifier:identifier version:nil request:[self _apxRequest] completionHandler:take];
  [a wait];
  if (a->_error) return a->_error;
  NSString *got = ((NSURL *)a->_value).path;
  if (!got || lstat(got.fileSystemRepresentation, &s) || !S_ISREG(s.st_mode)) return ApxFPError(NSFileProviderErrorCannotSynchronize, @"The provider gave no file.");
  if (r->_here && !lstat(path.fileSystemRepresentation, &s) && ![r same:&s]) {  // written to meanwhile
    [self scan];
    return nil;
  }
  NSError *error = nil;
  if (rename(got.fileSystemRepresentation, path.fileSystemRepresentation)) {
    unlink(path.fileSystemRepresentation);
    if (![FILES moveItemAtPath:got toPath:path error:&error]) return error;
  }
  if (!r->_here) unlink(hidden(path).fileSystemRepresentation), r->_here = YES, _hereChanged = YES;
  ApxFPItem *item = a->_other;
  if (item && [item.itemIdentifier isEqual:identifier]) error = [self _apxBecome:item record:r];
  if (r->_item.contentModificationDate) [FILES setAttributes:@{NSFileModificationDate : r->_item.contentModificationDate} ofItemAtPath:[self pathOf:identifier] error:NULL];
  [self _apxSee:r];
  return error;
}
- (NSError *)_apxLookUp:(NSString *)identifier {
  ApxFPAnswer *a = [ApxFPAnswer new];
  [_provider itemForIdentifier:identifier request:[self _apxRequest] completionHandler:^(id<NSFileProviderItem> item, NSError *error) {
    [a take:^{ a->_value = item ? [ApxFPItem from:item] : nil, a->_error = error; }];
  }];
  [a wait];
  ApxFPItem *item = a->_value;
  if (!item) return a->_error ?: ApxFPError(NSFileProviderErrorNoSuchItem, @"The provider has no such item.");
  ApxFPOperation *o = [ApxFPOperation type:NSFileProviderTestingOperationTypeIngestion side:PROVIDER identifier:nil item:item];
  [_waiting insertObject:o atIndex:0];  // before what waits for it
  return nil;
}
- (void)lookUp:(NSString *)identifier {
  if (!_known[identifier]) [self _apxAdd:NSFileProviderTestingOperationTypeLookup side:PROVIDER identifier:identifier item:nil];
}

// ---- Listing ----
- (id<NSFileProviderEnumerator>)_apxEnumerator:(NSString *)container error:(NSError **)error {
  NSError *failed = nil;
  id<NSFileProviderEnumerator> e = [_provider enumeratorForContainerItemIdentifier:container request:[self _apxRequest] error:&failed];
  if (!e && error) *error = failed ?: ApxFPError(NSFileProviderErrorNoSuchItem, @"The provider lists no such folder.");
  return e;
}
- (ApxFPObserver *)_apxAll:(id<NSFileProviderEnumerator>)e {
  ApxFPObserver *all = nil;
  NSData *page = NSFileProviderInitialPageSortedByName;
  for (int n = 0; page && n < MOST; n++) {
    ApxFPObserver *o = [ApxFPObserver new];
    [e enumerateItemsForObserver:o startingAtPage:page];
    [o wait];
    if (all) [all->_items addObjectsFromArray:o->_items], all->_error = o->_error;
    else all = o;
    if (all->_items.count >= MOST || [o->_next isEqual:page]) break;
    page = o->_error ? nil : o->_next;
  }
  return all;
}
- (void)_apxGive:(NSArray<ApxFPItem *> *)items gone:(NSArray<NSString *> *)gone {
  for (ApxFPItem *i in items) [self _apxAdd:NSFileProviderTestingOperationTypeIngestion side:PROVIDER identifier:nil item:i];
  for (NSString *identifier in gone) [self _apxAdd:NSFileProviderTestingOperationTypeIngestion side:PROVIDER identifier:identifier item:nil];
}
- (NSError *)_apxList:(NSString *)container {
  ApxFPRecord *r = _known[container];
  if (!r || !r->_item.folder) return ApxFPError(NSFileProviderErrorNoSuchItem, @"There is no such folder.");
  NSError *error = nil;
  id<NSFileProviderEnumerator> e = [self _apxEnumerator:container error:&error];
  if (!e) return error;
  ApxFPObserver *all = [self _apxAll:e];
  [e invalidate];
  if (all->_error) return all->_error;
  NSMutableSet *there = [NSMutableSet set];
  for (ApxFPItem *i in all->_items) [there addObject:i.itemIdentifier];
  NSMutableArray *gone = [NSMutableArray array];
  for (NSString *identifier in _known) {
    ApxFPRecord *one = _known[identifier];
    if ([one->_item.parentItemIdentifier isEqual:container] && ![identifier isEqual:container] && !one->_new && ![there containsObject:identifier]) [gone addObject:identifier];
  }
  [self _apxGive:all->_items gone:gone];
  if (!r->_here) r->_here = YES, _hereChanged = YES;
  return nil;
}
// The working set: what changed since the last time, or everything when there is no such time.
- (void)_apxWorkingSet {
  id<NSFileProviderEnumerator> e = [self _apxEnumerator:NSFileProviderWorkingSetContainerItemIdentifier error:NULL];
  if (!e) return;
  BOOL changes = [(id)e respondsToSelector:@selector(enumerateChangesForObserver:fromSyncAnchor:)];
  for (int n = 0; _anchor && changes && n < MOST; n++) {
    ApxFPObserver *o = [ApxFPObserver new];
    [e enumerateChangesForObserver:o fromSyncAnchor:_anchor];
    [o wait];
    if (o->_error) {
      if ([o->_error.domain isEqual:NSFileProviderErrorDomain] && o->_error.code == NSFileProviderErrorSyncAnchorExpired) _anchor = nil;
      else [e invalidate];
      if (_anchor) return;
      break;
    }
    [self _apxGive:o->_items gone:o->_gone];
    if (o->_next) _anchor = o->_next;
    if (!o->_more) return [e invalidate];
  }
  NSData *anchor = nil;
  if (changes && [(id)e respondsToSelector:@selector(currentSyncAnchorWithCompletionHandler:)]) {
    ApxFPAnswer *a = [ApxFPAnswer new];
    [e currentSyncAnchorWithCompletionHandler:^(NSData *now) { [a take:^{ a->_value = [now copy]; }]; }];
    [a wait];
    anchor = a->_value;
  }
  ApxFPObserver *all = [self _apxAll:e];
  [self _apxGive:all->_items gone:@[]];
  if (!all->_error) _anchor = anchor;
  [e invalidate];
}
- (void)signal:(NSString *)container {
  if (self.disconnected || _closed) return;
  [self retry];
  if ([container isEqual:NSFileProviderWorkingSetContainerItemIdentifier]) [self _apxWorkingSet];
  else if (_known[container]) [self _apxAdd:NSFileProviderTestingOperationTypeChildrenEnumeration side:PROVIDER identifier:container item:nil];
}

// ---- From the disk to the provider ----
- (NSError *)_apxTakeFromDisk:(ApxFPOperation *)o {
  ApxFPRecord *r = _known[o.itemIdentifier];
  if (!r) return nil;
  if (!o.item) {
    if (r->_new) [self _apxForget:o.itemIdentifier];  // the provider never heard of it
    else [self _apxAdd:NSFileProviderTestingOperationTypeDeletion side:PROVIDER identifier:o.itemIdentifier item:r->_item];
  } else if (r->_new) {
    [self _apxAdd:NSFileProviderTestingOperationTypeCreation side:PROVIDER identifier:nil item:o.item]->_create = o->_create;
  } else {
    ApxFPOperation *m = [self _apxAdd:NSFileProviderTestingOperationTypeModification side:PROVIDER identifier:nil item:o.item];
    m.changedFields |= o.changedFields, m->_modify = o->_modify;
  }
  return nil;
}
- (void)_apxFound:(NSString *)identifier item:(ApxFPItem *)item fields:(NSFileProviderItemFields)fields {
  ApxFPOperation *o = [self _apxAdd:NSFileProviderTestingOperationTypeIngestion side:DISK identifier:identifier item:item];
  o.changedFields |= fields;
  if (_importing) o->_create = NSFileProviderCreateItemMayAlreadyExist;
}
// Compares the folder with what is known. A file that is known by its number and has not changed was moved.
- (void)scan {
  NSMutableDictionary<NSString *, NSString *> *missing = [NSMutableDictionary dictionary];  // identifiers by the paths of their files
  for (NSString *identifier in _known) {
    ApxFPRecord *r = _known[identifier];
    NSString *path = r->_lost || [identifier isEqual:ROOT] || [identifier isEqual:TRASH] ? nil : [self _apxFileOf:r];
    if (path) missing[path] = identifier;
  }
  NSMutableArray<NSString *> *names = [NSMutableArray array], *folders = [NSMutableArray arrayWithObject:_folder];
  NSMutableArray<NSValue *> *stats = [NSMutableArray array];
  NSString *trash = [_folder stringByAppendingPathComponent:@".Trash"];
  for (NSUInteger at = 0, seen = 0; at < folders.count && seen < MOST; at++) {
    for (NSString *name in [[FILES contentsOfDirectoryAtPath:folders[at] error:NULL] sortedArrayUsingSelector:@selector(compare:)]) {
      NSString *path = [folders[at] stringByAppendingPathComponent:name], *identifier = missing[path];
      struct stat s;
      if (lstat(path.fileSystemRepresentation, &s) || (!S_ISDIR(s.st_mode) && !S_ISREG(s.st_mode)) || ++seen > MOST) continue;
      if (S_ISDIR(s.st_mode) && folders.count < MOST) [folders addObject:path];
      if (!identifier && [path isEqual:trash]) continue;  // but a provider may have an item of that name
      if (!identifier) {
        [names addObject:path], [stats addObject:[NSValue valueWithBytes:&s objCType:@encode(struct stat)]];
        continue;
      }
      [missing removeObjectForKey:path];
      ApxFPRecord *r = _known[identifier];
      if (!r->_here || r->_item.folder || [r same:&s]) continue;
      ApxFPItem *now = [r->_item copy];
      now.documentSize = @((long long)s.st_size), now.contentModificationDate = [FILES attributesOfItemAtPath:path error:NULL].fileModificationDate;
      r->_item = now;
      [r see:&s];
      [self _apxFound:identifier item:now fields:NSFileProviderItemContents | NSFileProviderItemContentModificationDate];
    }
  }
  NSMutableDictionary<NSNumber *, NSString *> *byNode = [NSMutableDictionary dictionary];
  NSSet *without = [NSSet setWithArray:missing.allValues];
  for (NSString *identifier in without) byNode[@(_known[identifier]->_node)] = identifier;
  NSMutableDictionary<NSString *, NSString *> *there = [NSMutableDictionary dictionaryWithObject:ROOT forKey:_folder];  // identifiers of folders by path
  if (_known[TRASH]) there[trash] = TRASH;
  for (NSString *identifier in _known)
    if (_known[identifier]->_item.folder && ![without containsObject:identifier] && !_known[identifier]->_lost) {
      NSString *path = [self pathOf:identifier];
      if (path) there[path] = identifier;
    }
  for (NSUInteger i = 0; i < names.count; i++) {  // a folder comes before what is in it
    NSString *path = names[i], *name = path.lastPathComponent, *parent = there[path.stringByDeletingLastPathComponent];
    struct stat s;
    [stats[i] getValue:&s];
    NSString *identifier = byNode[@((uint64_t)s.st_ino)];
    ApxFPRecord *r = identifier ? _known[identifier] : nil;
    BOOL placeholder = [name hasPrefix:@"."] && [name hasSuffix:@".placeholder"] && name.length > 13;
    if (placeholder) name = [name substringWithRange:NSMakeRange(1, name.length - 13)];
    if (!parent) continue;
    if (r && r->_item.folder == !!S_ISDIR(s.st_mode) && (r->_item.folder || [r same:&s]) && placeholder == (!r->_item.folder && !r->_here)) {
      [byNode removeObjectForKey:@((uint64_t)s.st_ino)];
      [missing removeObjectsForKeys:[missing allKeysForObject:identifier]];
      if (r->_item.folder) there[path] = identifier;
      ApxFPItem *now = [r->_item copy];
      NSFileProviderItemFields fields = 0;
      if (![diskName(now) isEqual:name]) now.filename = name, fields |= NSFileProviderItemFilename;
      if (![now.parentItemIdentifier isEqual:parent]) now.parentItemIdentifier = parent, fields |= NSFileProviderItemParentItemIdentifier;
      r->_item = now;
      if (fields) [self _apxFound:identifier item:now fields:fields];
      continue;
    }
    if (placeholder || _known.count >= MOST) continue;
    ApxFPRecord *empty = nil;  // written where a file is that was not downloaded: that is its content now
    for (NSString *one in _known) {
      ApxFPRecord *k = _known[one];
      if (!k->_here && !k->_lost && !k->_item.folder && S_ISREG(s.st_mode) && [k->_item.parentItemIdentifier isEqual:parent] && [diskName(k->_item) isEqual:name]) empty = k;
    }
    if (empty) {
      unlink(hidden(path).fileSystemRepresentation);
      [missing removeObjectsForKeys:[missing allKeysForObject:empty->_item.itemIdentifier]];
      ApxFPItem *now = [empty->_item copy];
      now.documentSize = @((long long)s.st_size), now.contentModificationDate = [FILES attributesOfItemAtPath:path error:NULL].fileModificationDate;
      empty->_item = now, empty->_here = YES, _hereChanged = YES;
      [empty see:&s];
      [self _apxFound:now.itemIdentifier item:now fields:NSFileProviderItemContents | NSFileProviderItemContentModificationDate];
      continue;
    }
    r = [ApxFPRecord new];
    r->_new = r->_here = YES, _hereChanged = YES;
    identifier = [@"apx-new-" stringByAppendingString:[NSUUID UUID].UUIDString];
    r->_item = [ApxFPItem at:path name:name about:&s identifier:identifier parent:parent];
    [r see:&s];
    _known[identifier] = r;
    if (r->_item.folder) there[path] = identifier;
    [self _apxFound:identifier item:r->_item fields:0];
  }
  // Of what is gone the topmost is told: a folder goes with what was in it.
  NSSet *gone = [NSSet setWithArray:missing.allValues];
  for (NSString *identifier in gone) {
    ApxFPRecord *r = _known[identifier];
    r->_lost = YES;
    if (r->_here) _hereChanged = YES;
    if (![gone containsObject:r->_item.parentItemIdentifier]) [self _apxFound:identifier item:nil fields:0];
  }
}
// The identifier that the provider gave to one that was new here.
- (void)_apxRename:(NSString *)old to:(ApxFPItem *)item {
  NSString *identifier = item.itemIdentifier;
  ApxFPRecord *r = _known[old];
  if ([old isEqual:identifier]) return;
  if (_known[identifier]) {  // as documented: the new one takes the place of the one that had it
    NSString *gone = [self _apxFileOf:_known[identifier]];  // of one that is deleted here it may be the path of the new one
    if (gone && !_known[identifier]->_lost && ![gone isEqual:[self _apxFileOf:r]]) [FILES removeItemAtPath:gone error:NULL];
    [self _apxForget:identifier];
  }
  [_known removeObjectForKey:old];
  _known[identifier] = r;
  ApxFPItem *same = [r->_item copy];
  same.itemIdentifier = identifier;
  r->_item = same;
  for (NSString *one in _known) {
    ApxFPRecord *child = _known[one];
    if (![child->_item.parentItemIdentifier isEqual:old]) continue;
    child->_item = [child->_item copy];
    child->_item.parentItemIdentifier = identifier;
  }
  for (NSArray<ApxFPOperation *> *some in @[ _waiting, _failed ])
    for (ApxFPOperation *o in some) {
      if ([o.itemIdentifier isEqual:old]) o.itemIdentifier = identifier;
      if (!o.item) continue;
      ApxFPItem *i = [o.item copy];
      if ([i.itemIdentifier isEqual:old]) i.itemIdentifier = identifier;
      if ([i.parentItemIdentifier isEqual:old]) i.parentItemIdentifier = identifier;
      o.item = i;
    }
}
// An item that an answer brings. One that cannot be kept is an error: without it the provider would have said that there is none.
static ApxFPItem *answered(id<NSFileProviderItem> item, NSError *__strong *error) {
  ApxFPItem *i = item ? [ApxFPItem from:item] : nil;
  if (item && !i && !*error) *error = ApxFPError(NSFileProviderErrorCannotSynchronize, @"The provider answered with an item that has no identifier, or no name that fits a disk.");
  return i;
}
// What the provider made of a new or changed item: that is the item from now on.
- (NSError *)_apxSettle:(ApxFPRecord *)r answer:(ApxFPAnswer *)a asked:(NSFileProviderItemFields)asked {
  ApxFPItem *item = a->_value;
  NSData *before = r->_item.itemVersion.contentVersion;
  NSFileProviderItemFields still = a->_fields & asked;
  if (still && still != asked) [self _apxAdd:NSFileProviderTestingOperationTypeModification side:PROVIDER identifier:nil item:item].changedFields = still;
  else if (still) return ApxFPError(NSFileProviderErrorCannotSynchronize, @"The provider took none of the changes.");
  [self _apxHere:item.itemIdentifier];
  NSError *error = [self _apxBecome:item record:r];
  BOOL other = !(asked & NSFileProviderItemContents) && ![before isEqual:item.itemVersion.contentVersion];
  if (!error && !item.folder && (a->_fetch || other) && r->_here) [self _apxAdd:NSFileProviderTestingOperationTypeContentFetch side:PROVIDER identifier:item.itemIdentifier item:nil];
  return error;
}
// The file as it is now, for the provider to read: it may take its time, or move it away.
- (NSURL *)_apxCopy:(ApxFPRecord *)r {
  NSString *path = [self pathOf:r->_item.itemIdentifier];
  NSURL *to = [[[NSFileProviderManager managerForDomain:_domain] temporaryDirectoryURLWithError:NULL] URLByAppendingPathComponent:[@"upload-" stringByAppendingString:[NSUUID UUID].UUIDString]];
  return path && [FILES copyItemAtPath:path toPath:to.path error:NULL] ? to : nil;
}
static BOOL is(NSError *e, NSInteger code) { return [e.domain isEqual:NSFileProviderErrorDomain] && e.code == code; }
- (NSError *)_apxCollided:(ApxFPOperation *)o record:(ApxFPRecord *)r error:(NSError *)error {
  if (!is(error, NSFileProviderErrorFilenameCollision) || o->_tries >= TRIES) return error;
  // The name is another item's at the provider: this one gets the next free one, and is offered again.
  NSString *from = [self pathOf:r->_item.itemIdentifier], *name = diskName(r->_item), *ending = name.pathExtension;
  ApxFPItem *item = [r->_item copy];
  NSString *next = [name.stringByDeletingPathExtension stringByAppendingFormat:@" %d", o->_tries + 1];
  item.filename = ending.length ? [next stringByAppendingPathExtension:ending] : next;
  NSString *to = [self _apxFree:item not:nil];
  if (!from || !to || rename(from.fileSystemRepresentation, to.fileSystemRepresentation)) return error;
  item.filename = to.lastPathComponent;
  r->_item = item;
  o.item = item;
  o.changedFields |= NSFileProviderItemFilename;
  [_waiting addObject:o];
  return nil;
}
- (NSError *)_apxCreate:(ApxFPOperation *)o {
  ApxFPRecord *r = _known[o.itemIdentifier];
  if (!r || !r->_new || r->_lost) return nil;
  ApxFPRecord *parent = _known[r->_item.parentItemIdentifier];
  if (!parent || parent->_new) return ApxFPError(NSFileProviderErrorNoSuchItem, @"The provider does not have the folder of the item yet.");
  BOOL folder = r->_item.folder;
  NSFileProviderItemFields fields = (folder ? 0 : NSFileProviderItemContents) | NSFileProviderItemFilename | NSFileProviderItemParentItemIdentifier | NSFileProviderItemCreationDate |
                                    NSFileProviderItemContentModificationDate | NSFileProviderItemFileSystemFlags;
  NSURL *contents = folder ? nil : [self _apxCopy:r];
  if (!folder && !contents) return notOnDisk();
  ApxFPAnswer *a = [ApxFPAnswer new];
  [_provider createItemBasedOnTemplate:r->_item fields:fields contents:contents options:o->_create request:[self _apxRequest]
                     completionHandler:^(id<NSFileProviderItem> item, NSFileProviderItemFields still, BOOL fetch, NSError *error) {
    [a take:^{ a->_error = error, a->_value = answered(item, &a->_error), a->_fields = still, a->_fetch = fetch; }];
  }];
  [a wait];
  if (contents) [FILES removeItemAtURL:contents error:NULL];
  if (a->_error) return is(a->_error, NSFileProviderErrorExcludedFromSync) ? nil : [self _apxCollided:o record:r error:a->_error];
  if (!a->_value) {  // as documented: it is not to be here
    [FILES removeItemAtPath:[self pathOf:o.itemIdentifier] ?: @"" error:NULL];
    [self _apxForget:o.itemIdentifier];
    return nil;
  }
  [self _apxRename:o.itemIdentifier to:a->_value];
  r->_new = NO;
  if (folder && o->_create & NSFileProviderCreateItemMayAlreadyExist) r->_here = NO;  // the provider may have more in it: it is listed when somebody looks
  return [self _apxSettle:r answer:a asked:fields];
}
- (NSError *)_apxModify:(ApxFPOperation *)o {
  ApxFPRecord *r = _known[o.itemIdentifier];
  if (!r || r->_new || r->_lost) return nil;
  NSURL *contents = o.changedFields & NSFileProviderItemContents && !r->_item.folder && r->_here ? [self _apxCopy:r] : nil;
  ApxFPAnswer *a = [ApxFPAnswer new];
  [_provider modifyItem:r->_item baseVersion:o.targetItemBaseVersion ?: r->_item.itemVersion changedFields:o.changedFields contents:contents options:o->_modify request:[self _apxRequest]
      completionHandler:^(id<NSFileProviderItem> item, NSFileProviderItemFields still, BOOL fetch, NSError *error) {
        [a take:^{ a->_error = error, a->_value = answered(item, &a->_error), a->_fields = still, a->_fetch = fetch; }];
      }];
  [a wait];
  if (contents) [FILES removeItemAtURL:contents error:NULL];
  if (a->_error) return [self _apxCollided:o record:r error:a->_error];
  if (!a->_value) a->_value = r->_item;
  if (![((ApxFPItem *)a->_value).itemIdentifier isEqual:o.itemIdentifier]) return ApxFPError(NSFileProviderErrorCannotSynchronize, @"The provider answered with another item.");
  return [self _apxSettle:r answer:a asked:o.changedFields];
}
- (NSError *)_apxDelete:(ApxFPOperation *)o {
  ApxFPRecord *r = _known[o.itemIdentifier];
  if (!r) return nil;
  ApxFPAnswer *a = [ApxFPAnswer new];
  [_provider deleteItemWithIdentifier:o.itemIdentifier baseVersion:r->_item.itemVersion options:r->_item.folder ? NSFileProviderDeleteItemRecursive : 0 request:[self _apxRequest]
                    completionHandler:^(NSError *error) { [a take:^{ a->_error = error; }]; }];
  [a wait];
  BOOL refused = is(a->_error, NSFileProviderErrorDeletionRejected);
  if (a->_error && !refused && !is(a->_error, NSFileProviderErrorNoSuchItem)) return a->_error;
  [self _apxForget:o.itemIdentifier];
  // It comes back, and with a folder what the provider lists in it when that is asked for.
  if (refused) [self _apxAdd:NSFileProviderTestingOperationTypeCreation side:DISK identifier:nil item:r->_item];
  return nil;
}

// ---- What the manager is asked for ----
- (NSError *)_apxAtOnce:(NSFileProviderTestingOperationType)type of:(NSString *)identifier {
  if (self.disconnected) return ApxFPError(NSFileProviderErrorServerUnreachable, @"The domain is disconnected.");
  ApxFPOperation *o = [self _apxAdd:type side:PROVIDER identifier:identifier item:nil];
  if (_interactive) return ApxFPError(NSFileProviderErrorCannotSynchronize, @"The domain waits for its test to run the operations.");
  [_waiting removeObjectIdenticalTo:o];
  NSError *error = [self _apxPerform:o];
  [_failed removeObjectIdenticalTo:o];
  return error;
}
- (NSError *)materialize:(NSString *)identifier {
  ApxFPRecord *r = _known[identifier];
  if (!r || r->_lost) return ApxFPError(NSFileProviderErrorNoSuchItem, @"There is no such item.");
  if (r->_here) return nil;
  return [self _apxAtOnce:r->_item.folder ? NSFileProviderTestingOperationTypeChildrenEnumeration : NSFileProviderTestingOperationTypeContentFetch of:identifier];
}
- (NSError *)evict:(NSString *)identifier {
  ApxFPRecord *r = _known[identifier];
  if (!r || r->_lost) return ApxFPError(NSFileProviderErrorNoSuchItem, @"There is no such item.");
  if (!r->_here) return nil;
  if (!r->_item.folder) {
    if (r->_new || [self _apxOwes:identifier]) return ApxFPError(NSFileProviderErrorUnsyncedEdits, @"The provider does not have the changes of the item.");
    if (!(r->_item.capabilities & NSFileProviderItemCapabilitiesAllowsEvicting) || r->_item.contentPolicy == NSFileProviderContentPolicyDownloadEagerlyAndKeepDownloaded)
      return ApxFPError(NSFileProviderErrorNonEvictable, @"The item has to stay.");
    return [self _apxEmpty:r];
  }
  NSArray *all = [self _apxBelow:identifier];
  for (NSString *one in all) {
    ApxFPRecord *child = _known[one];
    if (child == r || child->_item.folder) continue;
    NSError *error = [self evict:one];
    if (error) return [NSError errorWithDomain:NSFileProviderErrorDomain code:NSFileProviderErrorNonEvictableChildren
                                      userInfo:@{NSMultipleUnderlyingErrorsKey : @[ error ], NSUnderlyingErrorKey : error, NSLocalizedDescriptionKey : @"Something in it has to stay."}];
  }
  // The list of what is in it goes too. The next one who looks into it has it listed again.
  for (NSString *one in all) {
    ApxFPRecord *child = _known[one];
    if (child == r) continue;
    if (child->_new) return ApxFPError(NSFileProviderErrorUnsyncedEdits, @"The provider does not have something in it.");
  }
  for (NSString *name in [FILES contentsOfDirectoryAtPath:[self pathOf:identifier] error:NULL])
    if (![[[self pathOf:identifier] stringByAppendingPathComponent:name] isEqual:[_folder stringByAppendingPathComponent:@".Trash"]] || ![@[ TRASH, @"" ] containsObject:[self identifierAt:@".Trash"] ?: @""])
      [FILES removeItemAtPath:[[self pathOf:identifier] stringByAppendingPathComponent:name] error:NULL];
  for (NSString *one in all) if (_known[one] && _known[one] != r) [self _apxForget:one];
  r->_here = NO, _hereChanged = YES;
  return nil;
}
- (NSError *)modify:(NSString *)identifier fields:(NSFileProviderItemFields)fields options:(NSFileProviderModifyItemOptions)options {
  ApxFPRecord *r = _known[identifier];
  if (!r || r->_lost || r->_new) return ApxFPError(NSFileProviderErrorNoSuchItem, @"There is no such item.");
  ApxFPOperation *o = [self _apxAdd:NSFileProviderTestingOperationTypeModification side:PROVIDER identifier:nil item:r->_item];
  o.changedFields |= fields, o->_modify = options;
  return nil;
}
// Offers everything below it to the provider again, which says what it is.
- (NSError *)import:(NSString *)identifier {
  ApxFPRecord *r = _known[identifier];
  if (!r || r->_lost) return ApxFPError(NSFileProviderErrorNoSuchItem, @"There is no such item.");
  [self scan];
  NSArray *all = [self _apxBelow:identifier];
  for (NSString *one in all) {
    ApxFPRecord *child = _known[one];
    if (child == r || [one isEqual:TRASH]) continue;
    if (!child->_here && !child->_item.folder) [FILES removeItemAtPath:[self _apxFileOf:child] ?: @"" error:NULL];  // without its content it is listed again
  }
  for (NSString *one in all) if (_known[one] && _known[one] != r && ![one isEqual:TRASH]) [self _apxForget:one];
  _importing = YES;
  [self scan];
  [self _apxAdd:NSFileProviderTestingOperationTypeChildrenEnumeration side:PROVIDER identifier:identifier item:nil];
  return nil;
}
- (NSArray<ApxFPItem *> *)materialized {
  NSMutableArray *all = [NSMutableArray array];
  for (NSString *identifier in [_known.allKeys sortedArrayUsingSelector:@selector(compare:)])
    if (_known[identifier]->_here && !_known[identifier]->_new && !_known[identifier]->_lost) [all addObject:_known[identifier]->_item];
  return all;
}
- (NSArray<ApxFPItem *> *)pending {
  NSMutableDictionary<NSString *, ApxFPItem *> *all = [NSMutableDictionary dictionary];
  for (NSArray<ApxFPOperation *> *some in @[ _waiting, _failed ])
    for (ApxFPOperation *o in some) {
      ApxFPRecord *r = _known[o.itemIdentifier];
      if (!r || r->_new || (!o->_error && apx_now() - o->_since < 1)) continue;  // as documented: known to the provider, and for more than a second
      ApxFPItem *i = [r->_item copy];
      if (o.type == NSFileProviderTestingOperationTypeContentFetch || o.side == DISK) i.downloadingError = o->_error;
      else i.uploadingError = o->_error;
      all[o.itemIdentifier] = i;
    }
  return all.allValues;
}
- (NSArray<ApxFPOperation *> *)operations {
  [self scan];
  return [_waiting copy];
}
- (NSDictionary *)run:(NSArray<ApxFPOperation *> *)operations {
  NSMutableDictionary *errors = [NSMutableDictionary dictionary];
  for (ApxFPOperation *o in operations) {
    NSError *error;
    if ([_waiting indexOfObjectIdenticalTo:o] == NSNotFound) {
      error = ApxFPError(NSFileProviderErrorCannotSynchronize, @"The operation is no longer one that can be run.");
    } else {
      [_waiting removeObjectIdenticalTo:o];
      error = [self _apxPerform:o];
    }
    if (error) errors[(id)o] = error;
  }
  return errors;
}
@end
