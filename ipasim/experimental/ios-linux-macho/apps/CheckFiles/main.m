// Documents, file packages, the document picker, previews and drag and drop.
#import <AVKit/AVKit.h>
#import <QuickLook/QuickLook.h>
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static int failures;
static void check(BOOL ok, int line, NSString *what) {
  if (ok) return;
  failures++;
  NSLog(@"FAIL %d: %@", line, what);
}
#define CHECK(x) check(!!(x), __LINE__, @#x)
static NSURL *folder(void) { return [NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]; }

// ---- Documents ----
@interface Note : UIDocument
@property (nonatomic, copy) NSString *text;
@property (nonatomic) BOOL refuses;
@end
@implementation Note
- (id)contentsForType:(NSString *)type error:(NSError **)error { return [_text ?: @"" dataUsingEncoding:NSUTF8StringEncoding]; }
- (BOOL)loadFromContents:(id)contents ofType:(NSString *)type error:(NSError **)error {
  if (_refuses) {
    if (error) *error = [NSError errorWithDomain:@"Note" code:7 userInfo:nil];
    return NO;
  }
  _text = [[NSString alloc] initWithData:contents encoding:NSUTF8StringEncoding];
  return YES;
}
@end
@interface Album : UIDocument
@property (nonatomic, strong) NSFileWrapper *pages;
@end
@implementation Album
- (id)contentsForType:(NSString *)type error:(NSError **)error { return _pages; }
- (BOOL)loadFromContents:(id)contents ofType:(NSString *)type error:(NSError **)error {
  _pages = contents;
  return [contents isKindOfClass:NSFileWrapper.class];
}
@end

static void wrappers(void) {
  NSFileWrapper *all = [[NSFileWrapper alloc] initDirectoryWithFileWrappers:@{}];
  NSString *first = [all addRegularFileWithContents:[@"one" dataUsingEncoding:NSUTF8StringEncoding] preferredFilename:@"page.txt"];
  NSString *second = [all addRegularFileWithContents:[@"two" dataUsingEncoding:NSUTF8StringEncoding] preferredFilename:@"page.txt"];
  CHECK([first isEqual:@"page.txt"] && ![second isEqual:first] && all.fileWrappers.count == 2);
  CHECK(all.directory && !all.regularFile && [[all keyForFileWrapper:all.fileWrappers[second]] isEqual:second]);
  NSURL *url = [folder() URLByAppendingPathComponent:@"wrapped"];
  NSError *error;
  CHECK([all writeToURL:url options:NSFileWrapperWritingAtomic originalContentsURL:nil error:&error]);
  NSFileWrapper *read = [[NSFileWrapper alloc] initWithURL:url options:NSFileWrapperReadingImmediate error:&error];
  CHECK(read.fileWrappers.count == 2 && [read.fileWrappers[@"page.txt"].regularFileContents isEqual:[@"one" dataUsingEncoding:NSUTF8StringEncoding]]);

  CHECK(![[NSFileWrapper alloc] initWithURL:[folder() URLByAppendingPathComponent:@"none"] options:0 error:&error] && error.code == NSFileReadNoSuchFileError);
}

static NSString *coordinated(NSURL *url) {
  __block NSString *text;
  [[[NSFileCoordinator alloc] init] coordinateReadingItemAtURL:url options:0 error:NULL byAccessor:^(NSURL *at) {
    text = [NSString stringWithContentsOfURL:at encoding:NSUTF8StringEncoding error:NULL];
  }];
  return text;
}
// Somebody else reads the file of an open document, on whatever thread: its changes are saved first.
static void read_by_others(Note *note, void (^done)(void)) {
  NSURL *url = note.fileURL;
  note.text = @"third";
  [note updateChangeCount:UIDocumentChangeDone];
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    NSString *read = coordinated(url);
    dispatch_async(dispatch_get_main_queue(), ^{
      CHECK([read isEqual:@"third"] && !note.hasUnsavedChanges);
      CHECK([coordinated(url) isEqual:@"third"]);
      note.text = @"fourth";
      [note updateChangeCount:UIDocumentChangeDone];
      CHECK([coordinated(url) isEqual:@"fourth"] && !note.hasUnsavedChanges);
      __block int times = 0;
      [note revertToContentsOfURL:url completionHandler:^(BOOL ok) {
        CHECK(ok && ++times == 1 && [note.text isEqual:@"fourth"]);
        done();
      }];
      for (int i = 0; i < 20; i++)
        [[[NSFileCoordinator alloc] init] coordinateWritingItemAtURL:url options:0 error:NULL byAccessor:^(NSURL *at) { usleep(500); }];
    });
  });
}

static void documents(void (^done)(void)) {
  NSURL *url = [folder() URLByAppendingPathComponent:@"a note.txt"];
  [NSFileManager.defaultManager removeItemAtURL:url error:NULL];
  Note *note = [[Note alloc] initWithFileURL:url];
  CHECK(note.documentState & UIDocumentStateClosed);
  CHECK([note.fileType isEqual:@"public.plain-text"]);
  note.text = @"first";
  [note saveToURL:url forSaveOperation:UIDocumentSaveForCreating completionHandler:^(BOOL saved) {
    CHECK(saved && NSThread.isMainThread && !note.hasUnsavedChanges);
    CHECK([[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL] isEqual:@"first"]);
    note.text = @"second";
    [note updateChangeCount:UIDocumentChangeDone];
    CHECK(note.hasUnsavedChanges);
    [note closeWithCompletionHandler:^(BOOL closed) {
      CHECK(closed && note.documentState & UIDocumentStateClosed);
      CHECK([[NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL] isEqual:@"third"]);
      Note *other = [[Note alloc] initWithFileURL:url];
      [other openWithCompletionHandler:^(BOOL opened) {
        CHECK(opened && [other.text isEqual:@"third"] && !(other.documentState & UIDocumentStateClosed) && other.fileModificationDate);
        Note *bad = [[Note alloc] initWithFileURL:url];
        bad.refuses = YES;
        [bad openWithCompletionHandler:^(BOOL badly) {
          CHECK(!badly && bad.documentState & UIDocumentStateClosed);
          NSURL *book = [folder() URLByAppendingPathComponent:@"book.album"];
          Album *album = [[Album alloc] initWithFileURL:book];
          album.pages = [[NSFileWrapper alloc] initDirectoryWithFileWrappers:@{@"1" : [[NSFileWrapper alloc] initRegularFileWithContents:[@"x" dataUsingEncoding:NSUTF8StringEncoding]]}];
          [album saveToURL:book forSaveOperation:UIDocumentSaveForCreating completionHandler:^(BOOL kept) {
            CHECK(kept);
            Album *back = [[Album alloc] initWithFileURL:book];
            [back openWithCompletionHandler:^(BOOL found) {
              CHECK(found && back.pages.fileWrappers.count == 1);
              read_by_others(other, done);
            }];
          }];
        }];
      }];
    }];
    note.text = @"third";  // the save has taken the text along already: closed is what has it all
    [note updateChangeCount:UIDocumentChangeDone];
  }];
}

// ---- The screen ----
@interface Root : UIViewController <UIDocumentPickerDelegate, QLPreviewControllerDataSource, QLPreviewControllerDelegate, UIDragInteractionDelegate, UIDropInteractionDelegate, UITableViewDataSource, UITableViewDragDelegate, AVRoutePickerViewDelegate>
@end
@implementation Root {
  UILabel *_status, *_target;
  UITableView *_table;
  NSMutableArray<NSString *> *_rows, *_calls;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.whiteColor;
  _calls = [NSMutableArray array];
  _status = [[UILabel alloc] initWithFrame:CGRectMake(10, 60, 370, 40)];
  _status.numberOfLines = 0;
  _status.font = [UIFont systemFontOfSize:12];
  [self.view addSubview:_status];
  NSArray *titles = @[ @"Pick", @"Copy", @"Export", @"Preview" ];
  for (NSUInteger i = 0; i < titles.count; i++) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    b.frame = CGRectMake(10 + 90 * i, 110, 80, 40);
    b.tag = (NSInteger)i;
    [b setTitle:titles[i] forState:UIControlStateNormal];
    [b addTarget:self action:@selector(act:) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:b];
  }
  UILabel *source = [[UILabel alloc] initWithFrame:CGRectMake(20, 180, 100, 60)];
  source.text = @"Source";
  source.backgroundColor = UIColor.yellowColor;
  source.userInteractionEnabled = YES;
  UIDragInteraction *drag = [[UIDragInteraction alloc] initWithDelegate:self];
  CHECK(drag.enabled == UIDragInteraction.enabledByDefault);
  drag.enabled = YES;
  [source addInteraction:drag];
  [self.view addSubview:source];
  _target = [[UILabel alloc] initWithFrame:CGRectMake(220, 180, 150, 60)];
  _target.text = @"Target";
  _target.backgroundColor = UIColor.lightGrayColor;
  _target.userInteractionEnabled = YES;
  [_target addInteraction:[[UIDropInteraction alloc] initWithDelegate:self]];
  [self.view addSubview:_target];
  AVRoutePickerView *routes = [[AVRoutePickerView alloc] initWithFrame:CGRectMake(20, 260, 60, 44)];
  routes.delegate = self;
  [self.view addSubview:routes];
  _rows = [@[ @"Row A", @"Row B", @"Row C" ] mutableCopy];
  _table = [[UITableView alloc] initWithFrame:CGRectMake(0, 320, 390, 200)];
  _table.rowHeight = 50;
  _table.dataSource = self;
  _table.dragDelegate = self;
  _table.dragInteractionEnabled = YES;
  CHECK(_table.dragDelegate == self && !_table.dropDelegate && !_table.hasActiveDrag);
  [self.view addSubview:_table];
  CHECK([UIFocusSystem focusSystemForEnvironment:self] == nil);
  CHECK(!AVPictureInPictureController.pictureInPictureSupported);

  NSURL *files = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Files"] isDirectory:YES];
  [NSFileManager.defaultManager removeItemAtURL:files error:NULL];
  [NSFileManager.defaultManager createDirectoryAtURL:[files URLByAppendingPathComponent:@"Letters"] withIntermediateDirectories:YES attributes:nil error:NULL];
  [@"dear" writeToURL:[files URLByAppendingPathComponent:@"Letters/dear.txt"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  [@"{}" writeToURL:[files URLByAppendingPathComponent:@"data.json"] atomically:YES encoding:NSUTF8StringEncoding error:NULL];
  CHECK([QLPreviewController canPreviewItem:[files URLByAppendingPathComponent:@"Letters/dear.txt"]]);
  CHECK(![QLPreviewController canPreviewItem:[files URLByAppendingPathComponent:@"what.unknownkind"]]);
  [[[UIGraphicsPDFRenderer alloc] initWithBounds:CGRectMake(0, 0, 100, 100)] writePDFToURL:[files URLByAppendingPathComponent:@"leaflet.pdf"] withActions:^(UIGraphicsPDFRendererContext *c) {
    for (UIColor *color in @[ UIColor.redColor, UIColor.blueColor, UIColor.greenColor, UIColor.blackColor ]) {
      [c beginPage];
      [color setFill];
      UIRectFill(CGRectMake(0, 0, 100, 50));
    }
  } error:NULL];
  wrappers();
  documents(^{ [self say:failures ? @"documents failed" : @"documents done"]; });
}
- (void)say:(NSString *)what {
  NSLog(@"SAID %@", what);
  _status.text = what;
}
- (void)act:(UIButton *)button {
  UIViewController *shown;
  if (button.tag == 3) {
    QLPreviewController *preview = [QLPreviewController new];
    preview.dataSource = self;
    preview.delegate = self;
    shown = preview;
  } else {
    UIDocumentPickerViewController *picker;
    if (button.tag == 2) {
      NSURL *url = [folder() URLByAppendingPathComponent:@"out.txt"];
      [@"out" writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:NULL];
      picker = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[ url ] asCopy:YES];
    } else picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[ UTTypePlainText ] asCopy:button.tag == 1];
    picker.shouldShowFileExtensions = YES;
    picker.delegate = self;
    shown = picker;
  }
  [self presentViewController:shown animated:NO completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)picker didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
  NSURL *url = urls.firstObject;
  BOOL access = [url startAccessingSecurityScopedResource];
  NSString *text = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:NULL];
  if (access) [url stopAccessingSecurityScopedResource];
  BOOL inside = [url.path containsString:@"/Files/"];
  [self say:[NSString stringWithFormat:@"picked %@ %@ %@", url.lastPathComponent, text, inside ? @"in place" : @"copied"]];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)picker { [self say:@"cancelled"]; }

- (NSInteger)numberOfPreviewItemsInPreviewController:(QLPreviewController *)controller { return 3; }
- (id<QLPreviewItem>)previewController:(QLPreviewController *)controller previewItemAtIndex:(NSInteger)index {
  return [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:index == 2 ? @"Files/leaflet.pdf" : index ? @"Files/data.json" : @"Files/Letters/dear.txt"]];
}
- (void)previewControllerDidDismiss:(QLPreviewController *)controller { [self say:@"preview closed"]; }
- (void)routePickerViewWillBeginPresentingRoutes:(AVRoutePickerView *)view { [_calls addObject:@"routes"]; }
- (void)routePickerViewDidEndPresentingRoutes:(AVRoutePickerView *)view { [self say:[_calls.lastObject stringByAppendingString:@" closed"]]; }

// ---- A view to another ----
- (NSArray<UIDragItem *> *)dragInteraction:(UIDragInteraction *)interaction itemsForBeginningSession:(id<UIDragSession>)session {
  [_calls removeAllObjects];
  session.localContext = @"context";
  UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:[[NSItemProvider alloc] initWithObject:@"carried"]];
  item.localObject = self;
  return @[ item ];
}
- (void)dragInteraction:(UIDragInteraction *)interaction sessionWillBegin:(id<UIDragSession>)session { [_calls addObject:@"begin"]; }
- (void)dragInteraction:(UIDragInteraction *)interaction session:(id<UIDragSession>)session didEndWithOperation:(UIDropOperation)operation {
  [_calls addObject:[NSString stringWithFormat:@"end%lu", (unsigned long)operation]];
  if (operation == UIDropOperationCancel) [self say:[_calls componentsJoinedByString:@" "]];
}
- (BOOL)dropInteraction:(UIDropInteraction *)interaction canHandleSession:(id<UIDropSession>)session { return [session canLoadObjectsOfClass:NSString.class]; }
- (void)dropInteraction:(UIDropInteraction *)interaction sessionDidEnter:(id<UIDropSession>)session { [_calls addObject:@"enter"]; }
- (void)dropInteraction:(UIDropInteraction *)interaction sessionDidExit:(id<UIDropSession>)session { [_calls addObject:@"exit"]; }
- (UIDropProposal *)dropInteraction:(UIDropInteraction *)interaction sessionDidUpdate:(id<UIDropSession>)session {
  CHECK([session hasItemsConformingToTypeIdentifiers:@[ @"public.text" ]] && [(id)session.localDragSession.localContext isEqual:@"context"]);
  CHECK(CGRectContainsPoint(_target.bounds, [session locationInView:_target]));
  return [[UIDropProposal alloc] initWithDropOperation:UIDropOperationCopy];
}
- (void)dropInteraction:(UIDropInteraction *)interaction performDrop:(id<UIDropSession>)session {
  [_calls addObject:@"perform"];
  [session loadObjectsOfClass:NSString.class completion:^(NSArray<NSString *> *texts) { self->_target.text = texts.firstObject; }];
}
- (void)dropInteraction:(UIDropInteraction *)interaction concludeDrop:(id<UIDropSession>)session {
  [_calls addObject:@"conclude"];
  [self say:[_calls componentsJoinedByString:@" "]];
}

// ---- The rows of a table ----
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)_rows.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"row"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"row"];
  cell.textLabel.text = _rows[(NSUInteger)path.row];
  return cell;
}
- (NSArray<UIDragItem *> *)tableView:(UITableView *)table itemsForBeginningDragSession:(id<UIDragSession>)session atIndexPath:(NSIndexPath *)path {
  return @[ [[UIDragItem alloc] initWithItemProvider:[NSItemProvider new]] ];
}
- (void)tableView:(UITableView *)table moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
  NSString *row = _rows[(NSUInteger)from.row];
  [_rows removeObjectAtIndex:(NSUInteger)from.row];
  [_rows insertObject:row atIndex:(NSUInteger)to.row];
  [self say:[_rows componentsJoinedByString:@", "]];
}
@end

@interface Delegate : UIResponder <UIApplicationDelegate>
@property (strong, nonatomic) UIWindow *window;
@end
@implementation Delegate
- (BOOL)application:(UIApplication *)app didFinishLaunchingWithOptions:(NSDictionary *)options {
  _window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  _window.rootViewController = [Root new];
  [_window makeKeyAndVisible];
  return YES;
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(Delegate.class)); } }
