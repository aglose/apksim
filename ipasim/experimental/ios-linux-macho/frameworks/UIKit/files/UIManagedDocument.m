// A document over Core Data. The app works with a context of the main thread; saving hands what changed to a context of another thread,
// and that one writes it to the store when the document is written.
#import <CoreData/CoreData.h>
#import <UIKit/UIKit.h>

// UNDOCUMENTED where in the document's folder it is.
static NSString *const kMore = @"AdditionalContent";

@implementation UIManagedDocument {
  NSManagedObjectContext *_context, *_writer;
  NSManagedObjectModel *_model;
  NSPersistentStoreCoordinator *_stores;
}
+ (NSString *)persistentStoreName { return @"persistentStore"; }
- (NSString *)persistentStoreTypeForFileType:(NSString *)type { return NSSQLiteStoreType; }
- (NSManagedObjectModel *)managedObjectModel {
  @synchronized(self) {
    if (!_model) _model = [NSManagedObjectModel mergedModelFromBundles:@[ NSBundle.mainBundle ]];
    return _model;
  }
}
- (NSPersistentStoreCoordinator *)_apxStores {
  NSManagedObjectModel *model = self.managedObjectModel;
  @synchronized(self) {
    if (!_stores) _stores = [[NSPersistentStoreCoordinator alloc] initWithManagedObjectModel:model];
    return _stores;
  }
}
- (NSManagedObjectContext *)managedObjectContext {
  NSPersistentStoreCoordinator *stores = self._apxStores;
  @synchronized(self) {
    if (_context) return _context;
    _writer = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSPrivateQueueConcurrencyType];
    _writer.persistentStoreCoordinator = stores;
    _context = [[NSManagedObjectContext alloc] initWithConcurrencyType:NSMainQueueConcurrencyType];
    _context.parentContext = _writer;
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxChanged:) name:NSManagedObjectContextObjectsDidChangeNotification object:_context];
    return _context;
  }
}
- (void)_apxChanged:(NSNotification *)note {
  if (_context.hasChanges) [self updateChangeCount:UIDocumentChangeDone];
}
- (NSUndoManager *)undoManager { return self.managedObjectContext.undoManager ?: super.undoManager; }
- (void)setUndoManager:(NSUndoManager *)undo {
  [super setUndoManager:undo];
  self.managedObjectContext.undoManager = super.undoManager;
}
- (BOOL)hasUnsavedChanges { return super.hasUnsavedChanges || _context.hasChanges; }

- (NSURL *)_apxStoreIn:(NSURL *)folder { return [folder URLByAppendingPathComponent:[self.class persistentStoreName]]; }
- (BOOL)configurePersistentStoreCoordinatorForURL:(NSURL *)url ofType:(NSString *)type modelConfiguration:(NSString *)configuration
                                     storeOptions:(NSDictionary *)options error:(NSError **)error {
  return [self._apxStores addPersistentStoreWithType:[self persistentStoreTypeForFileType:type] configuration:configuration URL:url options:options error:error] != nil;
}
- (BOOL)readFromURL:(NSURL *)url error:(NSError **)error {
  if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) {
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:@{NSURLErrorKey : url}];
    return NO;
  }
  NSManagedObjectContext *context = self.managedObjectContext;
  if (_stores.persistentStores.count) {  // back to what is in the file
    [_writer performBlockAndWait:^{ [self->_writer reset]; }];
    if (NSThread.isMainThread) [context reset];
    else dispatch_sync(dispatch_get_main_queue(), ^{ [context reset]; });
  } else if (![self configurePersistentStoreCoordinatorForURL:[self _apxStoreIn:url] ofType:self.fileType ?: @"public.data" modelConfiguration:_modelConfiguration
                                                 storeOptions:_persistentStoreOptions error:error]) return NO;
  NSURL *more = [url URLByAppendingPathComponent:kMore];
  return ![NSFileManager.defaultManager fileExistsAtPath:more.path] || [self readAdditionalContentFromURL:more error:error];
}
- (BOOL)loadFromContents:(id)contents ofType:(NSString *)type error:(NSError **)error { return YES; }

// For subclasses, which have something to add.
- (BOOL)readAdditionalContentFromURL:(NSURL *)url error:(NSError **)error { return YES; }
- (id)additionalContentForURL:(NSURL *)url error:(NSError **)error { return NSNull.null; }
- (BOOL)writeAdditionalContent:(id)content toURL:(NSURL *)url originalContentsURL:(NSURL *)original error:(NSError **)error { return YES; }

// The store is there before the context is saved, which needs one.
- (BOOL)_apxStoreAt:(NSURL *)url error:(NSError **)error {
  return _stores.persistentStores.count || ([NSFileManager.defaultManager createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:error] &&
    [self configurePersistentStoreCoordinatorForURL:[self _apxStoreIn:url] ofType:self.savingFileType ?: @"public.data" modelConfiguration:_modelConfiguration
                                       storeOptions:_persistentStoreOptions error:error]);
}
- (void)saveToURL:(NSURL *)url forSaveOperation:(UIDocumentSaveOperation)operation completionHandler:(void (^)(BOOL))completion {
  NSError *error = nil;
  (void)self.managedObjectContext;
  if ([self _apxStoreAt:url error:&error]) return [super saveToURL:url forSaveOperation:operation completionHandler:completion];
  [self handleError:error ?: [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil] userInteractionPermitted:YES];
  dispatch_async(dispatch_get_main_queue(), ^{ if (completion) completion(NO); });
}
- (id)contentsForType:(NSString *)type error:(NSError **)error {
  id more = [self additionalContentForURL:[self.fileURL URLByAppendingPathComponent:kMore] error:error];
  if (!more) return nil;
  return [self.managedObjectContext save:error] ? more : nil;
}
- (BOOL)writeContents:(id)contents toURL:(NSURL *)url forSaveOperation:(UIDocumentSaveOperation)operation originalContentsURL:(NSURL *)original error:(NSError **)error {
  NSFileManager *files = NSFileManager.defaultManager;
  NSURL *store = [self _apxStoreIn:url], *more = [url URLByAppendingPathComponent:kMore];
  if (![files createDirectoryAtURL:url withIntermediateDirectories:YES attributes:nil error:error]) return NO;
  NSPersistentStore *now = _stores.persistentStores.firstObject;
  __block NSError *failure;
  if (!now) {
    if (![self _apxStoreAt:url error:error]) return NO;
  } else if (![[_stores URLForPersistentStore:now].URLByStandardizingPath isEqual:store.URLByStandardizingPath]) {  // saved under another name: it goes on there
    if (![_stores migratePersistentStore:now toURL:store options:_persistentStoreOptions withType:[self persistentStoreTypeForFileType:self.savingFileType ?: @"public.data"] error:error]) return NO;
  }
  __block BOOL ok;
  [_writer performBlockAndWait:^{
    NSError *e = nil;
    ok = !self->_writer.hasChanges || [self->_writer save:&e];
    failure = e;
  }];
  if (!ok) {
    if (error) *error = failure;
    return NO;
  }
  if (!contents || contents == NSNull.null) return YES;
  if (![files createDirectoryAtURL:more withIntermediateDirectories:YES attributes:nil error:error]) return NO;
  return [self writeAdditionalContent:contents toURL:more originalContentsURL:[original URLByAppendingPathComponent:kMore] error:error];
}
@end
