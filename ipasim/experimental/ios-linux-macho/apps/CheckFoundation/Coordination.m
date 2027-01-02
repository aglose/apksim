// NSFileCoordinator with a presenter in the same process, and NSUbiquitousKeyValueStore without an account.
#import "Check.h"

@interface FileWatcher : NSObject <NSFilePresenter>
@property (copy) NSURL *presentedItemURL;
@property (retain) NSOperationQueue *presentedItemOperationQueue;
@property (retain) NSMutableArray<NSString *> *seen;
@end
@implementation FileWatcher
- (void)note:(NSString *)what { @synchronized(self) { [self.seen addObject:what]; } }
- (void)relinquishPresentedItemToWriter:(void (^)(void (^)(void)))writer {
  [self note:@"writer"];
  writer(^{ [self note:@"back"]; });
}
- (void)relinquishPresentedItemToReader:(void (^)(void (^)(void)))reader {
  [self note:@"reader"];
  reader(nil);
}
- (void)savePresentedItemChangesWithCompletionHandler:(void (^)(NSError *))done {
  [self note:@"save"];
  done(nil);
}
- (void)accommodatePresentedItemDeletionWithCompletionHandler:(void (^)(NSError *))done {
  [self note:@"delete"];
  done([NSError errorWithDomain:@"no" code:7 userInfo:nil]);
}
- (void)presentedItemDidChange { [self note:@"changed"]; }
- (void)presentedItemDidMoveToURL:(NSURL *)url { [self note:url.lastPathComponent]; }
- (void)presentedSubitemDidChangeAtURL:(NSURL *)url { [self note:[@"sub " stringByAppendingString:url.lastPathComponent]]; }
@end

// Presenters that write themselves while somebody else's access waits for them.
@interface FileSaver : FileWatcher
@property (copy) NSString *text;
@property BOOL writesWhenBack;
@end
@implementation FileSaver
- (void)save:(NSString *)text {
  [[[NSFileCoordinator alloc] initWithFilePresenter:self] coordinateWritingItemAtURL:self.presentedItemURL options:0 error:NULL byAccessor:^(NSURL *u) {
    [text writeToURL:u atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  }];
}
- (void)relinquishPresentedItemToWriter:(void (^)(void (^)(void)))writer {
  writer(self.writesWhenBack ? ^{ [self save:@"after"]; } : nil);
}
- (void)relinquishPresentedItemToReader:(void (^)(void (^)(void)))reader { reader(nil); }
- (void)savePresentedItemChangesWithCompletionHandler:(void (^)(NSError *))done {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    if (self.text) [self save:self.text];
    done(nil);
  });
}
@end
static FileSaver *saver(NSURL *file, NSString *text, NSOperationQueue *queue) {
  FileSaver *s = [[FileSaver alloc] init];
  s.presentedItemURL = file;
  s.presentedItemOperationQueue = queue;
  s.text = text;
  s.seen = [NSMutableArray array];
  [NSFileCoordinator addFilePresenter:s];
  return s;
}
static BOOL ends(void (^work)(void)) {
  dispatch_semaphore_t end = dispatch_semaphore_create(0);
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    work();
    dispatch_semaphore_signal(end);
  });
  return !dispatch_semaphore_wait(end, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC));
}
static NSString *read_file(NSURL *file) {
  __block NSString *text;
  [[[NSFileCoordinator alloc] init] coordinateReadingItemAtURL:file options:0 error:NULL byAccessor:^(NSURL *u) {
    text = [NSString stringWithContentsOfURL:u encoding:NSUTF8StringEncoding error:NULL];
  }];
  return text;
}
static BOOL check_savers(NSURL *file) {
  FileSaver *one = saver(file, @"saved", [[NSOperationQueue alloc] init]);
  __block NSString *text;
  if (!ends(^{ text = read_file(file); })) return NO;
  SAME(text, @"saved");
  // It writes when the writer is done.
  one.writesWhenBack = YES;
  if (!ends(^{
        [[[NSFileCoordinator alloc] init] coordinateWritingItemAtURL:file options:0 error:NULL byAccessor:^(NSURL *u) {
          [@"writer" writeToURL:u atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        }];
      })) return NO;
  SAME([NSString stringWithContentsOfURL:file encoding:NSUTF8StringEncoding error:NULL], @"after");
  one.writesWhenBack = NO;
  // Two presenters, of which each also asks the other, and several readers.
  FileSaver *two = saver(file, @"saved", [[NSOperationQueue alloc] init]);
  dispatch_group_t all = dispatch_group_create();
  __block int wrong = 0;
  for (int i = 0; i < 40; i++)
    dispatch_group_async(all, dispatch_get_global_queue(0, 0), ^{
      if (i % 4 == 0) [i % 8 ? one : two save:@"saved"];
      else if (![read_file(file) isEqual:@"saved"]) __atomic_fetch_add(&wrong, 1, __ATOMIC_RELAXED);
    });
  if (dispatch_group_wait(all, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC))) return NO;
  INT(wrong, 0);
  [NSFileCoordinator removeFilePresenter:one];
  [NSFileCoordinator removeFilePresenter:two];
  // One on the main queue, while the main thread waits for its own turn.
  FileSaver *main = saver(file, @"main", NSOperationQueue.mainQueue);
  dispatch_semaphore_t begun = dispatch_semaphore_create(0);
  dispatch_group_async(all, dispatch_get_global_queue(0, 0), ^{
    [[[NSFileCoordinator alloc] initWithFilePresenter:nil] coordinateReadingItemAtURL:file options:NSFileCoordinatorReadingWithoutChanges error:NULL byAccessor:^(NSURL *u) {
      dispatch_semaphore_signal(begun);
      usleep(20000);
    }];
    read_file(file);
  });
  // The reader first asks our main-queue presenter to relinquish the file.
  // Pump that queue until it owns the read, then contend for it. Finishing
  // all five writes before the reader starts used to deadlock the test.
  NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:10];
  while (dispatch_semaphore_wait(begun, DISPATCH_TIME_NOW)) {
    if (deadline.timeIntervalSinceNow <= 0) return NO;
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.001]];
  }
  for (int i = 0; i < 5; i++)
    [[[NSFileCoordinator alloc] init] coordinateWritingItemAtURL:file options:0 error:NULL byAccessor:^(NSURL *u) { usleep(5000); }];
  while (dispatch_group_wait(all, DISPATCH_TIME_NOW)) [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
  [NSFileCoordinator removeFilePresenter:main];
  return YES;
}

void check_coordination(void) {
  NSURL *folder = [NSURL fileURLWithPath:NSTemporaryDirectory()], *file = [folder URLByAppendingPathComponent:@"doc.txt"];
  FileWatcher *w = [[FileWatcher alloc] init];
  w.presentedItemURL = file;
  w.presentedItemOperationQueue = [[NSOperationQueue alloc] init];
  w.presentedItemOperationQueue.maxConcurrentOperationCount = 1;
  w.seen = [NSMutableArray array];
  [NSFileCoordinator addFilePresenter:w];
  INT(NSFileCoordinator.filePresenters.count, 1);
  NSFileCoordinator *c = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
  __block int ran = 0;
  NSError *error = nil;
  [c coordinateWritingItemAtURL:file options:0 error:&error byAccessor:^(NSURL *u) {
    ran++;
    [@"x" writeToURL:u atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  }];
  [w.presentedItemOperationQueue waitUntilAllOperationsAreFinished];
  CHECK(ran == 1 && !error);
  SAME(w.seen, @[ @"writer", @"back", @"changed" ]);
  [w.seen removeAllObjects];
  [c coordinateReadingItemAtURL:file options:0 error:NULL byAccessor:^(NSURL *u) { SAME([NSString stringWithContentsOfURL:u encoding:4 error:NULL], @"x"); }];
  SAME(w.seen, @[ @"reader", @"save" ]);
  [w.seen removeAllObjects];
  // The presenter does not agree to the deletion.
  [c coordinateWritingItemAtURL:file options:NSFileCoordinatorWritingForDeleting error:&error byAccessor:^(NSURL *u) { ran++; }];
  CHECK(ran == 1 && error.code == 7);
  [c itemAtURL:file didMoveToURL:[folder URLByAppendingPathComponent:@"moved"]];
  [w.presentedItemOperationQueue waitUntilAllOperationsAreFinished];
  SAME(w.seen, @[ @"writer", @"delete", @"back", @"moved" ]);
  [w.seen removeAllObjects];
  // Its own coordinator does not tell it, and others tell the presenter of the folder.
  [[[NSFileCoordinator alloc] initWithFilePresenter:w] coordinateWritingItemAtURL:file options:0 error:NULL byAccessor:^(NSURL *u) {}];
  w.presentedItemURL = folder;
  [c coordinateWritingItemAtURL:file options:0 error:NULL byAccessor:^(NSURL *u) {}];
  [w.presentedItemOperationQueue waitUntilAllOperationsAreFinished];
  SAME(w.seen, @[ @"writer", @"back", @"sub doc.txt" ]);
  [NSFileCoordinator removeFilePresenter:w];
  INT(NSFileCoordinator.filePresenters.count, 0);

  // Writers take turns, readers do not.
  __block int inside = 0, most = 0;
  dispatch_group_t all = dispatch_group_create();
  for (int i = 0; i < 6; i++)
    dispatch_group_async(all, dispatch_get_global_queue(0, 0), ^{
      [[[NSFileCoordinator alloc] init] coordinateWritingItemAtURL:file options:0 error:NULL byAccessor:^(NSURL *u) {
        most = MAX(most, ++inside);
        usleep(2000);
        inside--;
      }];
    });
  dispatch_group_wait(all, DISPATCH_TIME_FOREVER);
  INT(most, 1);
  dispatch_semaphore_t together = dispatch_semaphore_create(0);
  dispatch_group_async(all, dispatch_get_global_queue(0, 0), ^{
    [[[NSFileCoordinator alloc] init] coordinateReadingItemAtURL:file options:0 error:NULL byAccessor:^(NSURL *u) { dispatch_semaphore_wait(together, DISPATCH_TIME_FOREVER); }];
  });
  [[[NSFileCoordinator alloc] init] coordinateReadingItemAtURL:file options:0 error:NULL byAccessor:^(NSURL *u) { dispatch_semaphore_signal(together); }];
  dispatch_group_wait(all, DISPATCH_TIME_FOREVER);
  dispatch_semaphore_t told = dispatch_semaphore_create(0);
  __block BOOL fine = NO;
  [c coordinateAccessWithIntents:@[ [NSFileAccessIntent readingIntentWithURL:file options:0], [NSFileAccessIntent writingIntentWithURL:folder options:0] ]
                           queue:w.presentedItemOperationQueue
                      byAccessor:^(NSError *e) {
                        fine = !e && NSOperationQueue.currentQueue == w.presentedItemOperationQueue;
                        dispatch_semaphore_signal(told);
                      }];
  dispatch_semaphore_wait(told, DISPATCH_TIME_FOREVER);
  CHECK(fine);

  CHECK(check_savers(file));

  NSUbiquitousKeyValueStore *store = NSUbiquitousKeyValueStore.defaultStore;
  [store setLongLong:1LL << 40 forKey:@"n"];
  [store setObject:@[ @"a" ] forKey:@"cloud-list"];
  [store setBool:YES forKey:@"b"];
  CHECK([store synchronize] && [store longLongForKey:@"n"] == 1LL << 40 && [store boolForKey:@"b"] && ![store stringForKey:@"n"]);
  SAME([store arrayForKey:@"cloud-list"], @[ @"a" ]);
  INT(store.dictionaryRepresentation.count, 3);
  CHECK(![NSUserDefaults.standardUserDefaults objectForKey:@"cloud-list"]);
  [store removeObjectForKey:@"cloud-list"];
  CHECK(![store objectForKey:@"cloud-list"]);
}
