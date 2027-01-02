#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "apx.h"

NSNotificationName const UIDocumentStateChangedNotification = @"UIDocumentStateChangedNotification";

// The main thread may wait in a coordinated access that this document has to let go on.
@interface NSFileCoordinator (ApxMain)
+ (void)_apxOnMain:(dispatch_block_t)work;
@end

// Changes are counted, as a token says which of them a save took along: those made while it ran stay unsaved.
@implementation UIDocument {
  dispatch_queue_t _files;
  NSUInteger _change, _saved;  // the number of the last change, and that of the last one in the file
  UIDocumentState _state;
  NSUndoManager *_undo;
  NSURL *_url;
  NSOperationQueue *_presented;
  ApxTimer *_autosave;
}
@synthesize fileModificationDate = _fileModificationDate;
- (instancetype)initWithFileURL:(NSURL *)url {
  if (!url.isFileURL) [NSException raise:NSInvalidArgumentException format:@"UIDocument: %@ is not a file URL", url];
  if ((self = [super init])) {
    _url = [url copy];
    _state = UIDocumentStateClosed;
    _files = dispatch_queue_create("UIDocument File Access", NULL);
    _presented = [NSOperationQueue new];
    _presented.maxConcurrentOperationCount = 1;
  }
  return self;
}
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }
- (NSURL *)fileURL { @synchronized (self) { return _url; } }
- (NSURL *)presentedItemURL { return self.fileURL; }
- (NSOperationQueue *)presentedItemOperationQueue { return _presented; }
- (NSString *)localizedName { return self.fileURL.lastPathComponent.stringByDeletingPathExtension; }
- (NSString *)fileType {
  NSString *type;
  [self.fileURL getResourceValue:&type forKey:NSURLTypeIdentifierKey error:NULL];
  return type ?: [UTType typeWithFilenameExtension:self.fileURL.pathExtension].identifier;
}
- (NSString *)savingFileType { return self.fileType; }
- (NSProgress *)progress { return nil; }  // nothing is downloaded, and UIDocumentStateProgressAvailable is never set
- (NSString *)fileNameExtensionForType:(NSString *)type saveOperation:(UIDocumentSaveOperation)operation {
  return [UTType typeWithIdentifier:type ?: @""].preferredFilenameExtension ?: self.fileURL.pathExtension;
}

- (UIDocumentState)documentState { return _state; }
- (void)_apxState:(UIDocumentState)state {
  if (state == _state) return;
  _state = state;
  [NSNotificationCenter.defaultCenter postNotificationName:UIDocumentStateChangedNotification object:self];
}
- (void)disableEditing {}  // for subclasses, as is the next
- (void)enableEditing {}

// ---- Reading ----
- (BOOL)loadFromContents:(id)contents ofType:(NSString *)type error:(NSError **)error {
  [NSException raise:NSInternalInconsistencyException format:@"%@ has to override -loadFromContents:ofType:error:", self.class];
  return NO;
}
- (BOOL)readFromURL:(NSURL *)url error:(NSError **)error {
  NSNumber *folder;
  [url getResourceValue:&folder forKey:NSURLIsDirectoryKey error:NULL];
  id contents = folder.boolValue ? [[NSFileWrapper alloc] initWithURL:url options:0 error:error] : [NSData dataWithContentsOfURL:url options:0 error:error];
  if (!contents) return NO;
  __block BOOL ok;
  __block NSError *failure;
  // Apple's documentation has it called on the main thread, while the file is read on another one.
  dispatch_block_t load = ^{
    NSError *e = nil;
    ok = [self loadFromContents:contents ofType:self.fileType error:&e];
    failure = e;
  };
  if (NSThread.isMainThread) load();
  else {
    dispatch_semaphore_t loaded = dispatch_semaphore_create(0);
    [NSFileCoordinator _apxOnMain:^{
      load();
      dispatch_semaphore_signal(loaded);
    }];
    dispatch_semaphore_wait(loaded, DISPATCH_TIME_FOREVER);
  }
  if (!ok && error) *error = failure;
  return ok;
}
- (void)performAsynchronousFileAccessUsingBlock:(void (^)(void))block { dispatch_async(_files, block); }
- (void)_apxRead:(NSURL *)url then:(void (^)(BOOL))done {
  [self performAsynchronousFileAccessUsingBlock:^{
    __block BOOL ok = NO;
    __block NSError *failure;
    NSError *denied;
    [[[NSFileCoordinator alloc] initWithFilePresenter:self] coordinateReadingItemAtURL:url options:0 error:&denied byAccessor:^(NSURL *at) {
      NSError *e = nil;
      ok = [self readFromURL:at error:&e];
      failure = e;
    }];
    NSDate *date = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL].fileModificationDate;
    [NSFileCoordinator _apxOnMain:^{
      if (ok) self.fileModificationDate = date;
      else [self handleError:denied ?: failure ?: [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadUnknownError userInfo:nil] userInteractionPermitted:YES];
      done(ok);
    }];
  }];
}
- (void)openWithCompletionHandler:(void (^)(BOOL))completion {
  [self _apxRead:self.fileURL then:^(BOOL ok) {
    if (ok) {
      [self _apxOpened];
      [self updateChangeCount:UIDocumentChangeCleared];
      [self _apxState:UIDocumentStateNormal];
    }
    if (completion) completion(ok);
  }];
}
- (void)_apxOpened {
  [NSFileCoordinator addFilePresenter:self];
  [NSNotificationCenter.defaultCenter removeObserver:self name:UIApplicationDidEnterBackgroundNotification object:nil];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(_apxBackground) name:UIApplicationDidEnterBackgroundNotification object:nil];
}
- (void)_apxBackground { [self autosaveWithCompletionHandler:nil]; }
- (void)closeWithCompletionHandler:(void (^)(BOOL))completion { [self _apxClose:completion again:YES]; }
- (void)_apxClose:(void (^)(BOOL))completion again:(BOOL)again {
  void (^end)(BOOL) = ^(BOOL ok) {
    // Changed while it was saved, or before the answer came. Once: an app may count a change each time that it is asked for the contents.
    if (ok && again && self.hasUnsavedChanges) { [self _apxClose:completion again:NO]; return; }
    if (ok) {
      [NSFileCoordinator removeFilePresenter:self];
      [NSNotificationCenter.defaultCenter removeObserver:self name:UIApplicationDidEnterBackgroundNotification object:nil];
      [self _apxState:UIDocumentStateClosed];
    }
    if (completion) completion(ok);
  };
  if (self.hasUnsavedChanges) [self autosaveWithCompletionHandler:end];
  else [NSFileCoordinator _apxOnMain:^{ end(YES); }];
}
- (void)revertToContentsOfURL:(NSURL *)url completionHandler:(void (^)(BOOL))completion {
  [self disableEditing];
  [self _apxState:_state | UIDocumentStateEditingDisabled];
  [self _apxRead:url then:^(BOOL ok) {
    if (ok) {
      [self->_undo removeAllActions];
      [self updateChangeCount:UIDocumentChangeCleared];
    }
    [self enableEditing];
    [self _apxState:self->_state & ~UIDocumentStateEditingDisabled];
    if (completion) completion(ok);
  }];
}

// ---- Changes ----
- (NSUndoManager *)undoManager {
  if (!_undo) self.undoManager = nil;
  return _undo;
}
- (void)setUndoManager:(NSUndoManager *)undo {
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  for (NSNotificationName name in @[ NSUndoManagerDidCloseUndoGroupNotification, NSUndoManagerDidUndoChangeNotification, NSUndoManagerDidRedoChangeNotification ]) {
    if (_undo) [center removeObserver:self name:name object:_undo];
  }
  _undo = undo ?: [NSUndoManager new];
  [center addObserver:self selector:@selector(_apxDid:) name:NSUndoManagerDidCloseUndoGroupNotification object:_undo];
  [center addObserver:self selector:@selector(_apxDid:) name:NSUndoManagerDidUndoChangeNotification object:_undo];
  [center addObserver:self selector:@selector(_apxDid:) name:NSUndoManagerDidRedoChangeNotification object:_undo];
}
- (void)_apxDid:(NSNotification *)note {
  if ([note.name isEqual:NSUndoManagerDidUndoChangeNotification]) [self updateChangeCount:UIDocumentChangeUndone];
  else if ([note.name isEqual:NSUndoManagerDidRedoChangeNotification]) [self updateChangeCount:UIDocumentChangeRedone];
  else if (!_undo.isUndoing && !_undo.isRedoing && _undo.groupingLevel == 0) [self updateChangeCount:UIDocumentChangeDone];
}
- (BOOL)hasUnsavedChanges { return _change != _saved; }
- (void)updateChangeCount:(UIDocumentChangeKind)change {
  if (change == UIDocumentChangeCleared) _saved = _change;
  else {
    _change++;  // an undone change too is not in the file
    [self _apxAutosaveSoon];
  }
}
- (id)changeCountTokenForSaveOperation:(UIDocumentSaveOperation)operation { return @(_change); }
- (void)updateChangeCountWithToken:(id)token forSaveOperation:(UIDocumentSaveOperation)operation { _saved = [token unsignedIntegerValue]; }
static void autosave(void *context) {
  UIDocument *document = (__bridge_transfer UIDocument *)context;
  document->_autosave = NULL;
  if (!(document->_state & UIDocumentStateClosed)) [document autosaveWithCompletionHandler:nil];
}
// GUESS: how long after a change.
- (void)_apxAutosaveSoon {
  if (_autosave || _state & UIDocumentStateClosed || !NSThread.isMainThread) return;
  _autosave = apx_timer_start(apx_now() + 5, 0, autosave, (__bridge_retained void *)self);
}

// ---- Writing ----
- (id)contentsForType:(NSString *)type error:(NSError **)error {
  [NSException raise:NSInternalInconsistencyException format:@"%@ has to override -contentsForType:error:", self.class];
  return nil;
}
- (NSDictionary *)fileAttributesToWriteToURL:(NSURL *)url forSaveOperation:(UIDocumentSaveOperation)operation error:(NSError **)error { return @{}; }
- (BOOL)writeContents:(id)contents toURL:(NSURL *)url forSaveOperation:(UIDocumentSaveOperation)operation
  originalContentsURL:(NSURL *)original error:(NSError **)error {
  if ([contents isKindOfClass:NSFileWrapper.class]) return [contents writeToURL:url options:NSFileWrapperWritingAtomic originalContentsURL:original error:error];
  if ([contents isKindOfClass:NSData.class]) return [contents writeToURL:url options:NSDataWritingAtomic error:error];
  [NSException raise:NSInvalidArgumentException format:@"UIDocument writes data and file wrappers, not %@", [contents class]];
  return NO;
}
- (BOOL)writeContents:(id)contents andAttributes:(NSDictionary *)attributes safelyToURL:(NSURL *)url
     forSaveOperation:(UIDocumentSaveOperation)operation error:(NSError **)error {
  __block BOOL ok = NO;
  __block NSError *failure;
  NSError *denied;
  [[[NSFileCoordinator alloc] initWithFilePresenter:self] coordinateWritingItemAtURL:url
      options:operation == UIDocumentSaveForOverwriting ? NSFileCoordinatorWritingForReplacing : 0 error:&denied byAccessor:^(NSURL *at) {
    NSError *e = nil;
    ok = [self writeContents:contents toURL:at forSaveOperation:operation originalContentsURL:self.fileURL error:&e];
    if (ok && attributes.count) ok = [NSFileManager.defaultManager setAttributes:attributes ofItemAtPath:at.path error:&e];
    failure = e;
  }];
  if (!ok && error) *error = denied ?: failure;
  return ok;
}
- (void)saveToURL:(NSURL *)url forSaveOperation:(UIDocumentSaveOperation)operation completionHandler:(void (^)(BOOL))completion {
  NSError *error = nil;
  id token = [self changeCountTokenForSaveOperation:operation];
  id contents = [self contentsForType:self.savingFileType ?: @"public.data" error:&error];
  void (^end)(NSError *) = ^(NSError *failure) {
    if (failure) {
      [self _apxState:self->_state | UIDocumentStateSavingError];
      [self handleError:failure userInteractionPermitted:YES];
    } else {
      @synchronized (self) { self->_url = [url copy]; }
      [self updateChangeCountWithToken:token forSaveOperation:operation];
      UIDocumentState state = self->_state & ~UIDocumentStateSavingError;
      if (operation == UIDocumentSaveForCreating && state & UIDocumentStateClosed) {  // a new document is open once it is saved
        state &= ~UIDocumentStateClosed;
        [self _apxOpened];
      }
      [self _apxState:state];
    }
    if (completion) completion(!failure);
  };
  NSError *unknown = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil];
  if (!contents) { [NSFileCoordinator _apxOnMain:^{ end(error ?: unknown); }]; return; }
  [self performAsynchronousFileAccessUsingBlock:^{
    NSError *failure = nil;
    NSDictionary *attributes = [self fileAttributesToWriteToURL:url forSaveOperation:operation error:&failure];
    BOOL ok = attributes && [self writeContents:contents andAttributes:attributes safelyToURL:url forSaveOperation:operation error:&failure];
    NSDate *date = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL].fileModificationDate;
    [NSFileCoordinator _apxOnMain:^{
      if (ok) self.fileModificationDate = date;
      end(ok ? nil : failure ?: unknown);
    }];
  }];
}
- (void)autosaveWithCompletionHandler:(void (^)(BOOL))completion {
  if (self.hasUnsavedChanges) [self saveToURL:self.fileURL forSaveOperation:UIDocumentSaveForOverwriting completionHandler:completion];
  else if (completion) [NSFileCoordinator _apxOnMain:^{ completion(YES); }];
}

// ---- Errors and other writers ----
- (void)handleError:(NSError *)error userInteractionPermitted:(BOOL)permitted {
  NSLog(@"UIDocument: %@: %@", self.fileURL.lastPathComponent, error);
  [self finishedHandlingError:error recovered:NO];
}
- (void)finishedHandlingError:(NSError *)error recovered:(BOOL)recovered {}
- (void)userInteractionNoLongerPermittedForError:(NSError *)error {}
- (void)presentedItemDidMoveToURL:(NSURL *)url { @synchronized (self) { _url = [url copy]; } }
- (void)presentedItemDidChange {
  [NSFileCoordinator _apxOnMain:^{
    NSDate *date = [NSFileManager.defaultManager attributesOfItemAtPath:self.fileURL.path error:NULL].fileModificationDate;
    if (!date || [date isEqual:self.fileModificationDate] || self->_state & UIDocumentStateClosed) return;
    if (self.hasUnsavedChanges) [self _apxState:self->_state | UIDocumentStateInConflict];
    else [self revertToContentsOfURL:self.fileURL completionHandler:nil];
  }];
}
- (void)savePresentedItemChangesWithCompletionHandler:(void (^)(NSError *))completion {
  [NSFileCoordinator _apxOnMain:^{
    [self autosaveWithCompletionHandler:^(BOOL ok) { completion(ok ? nil : [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:nil]); }];
  }];
}
@end
