// The system's file browser, on the folder Files of the app's container.
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Files_Private.h"
#import "VC_Private.h"

@interface UIDocumentPickerViewController ()
- (void)_apxFinish:(NSArray<NSURL *> *)urls;
- (BOOL)_apxAllows:(NSURL *)url;
@property (nonatomic, readonly) NSArray<NSURL *> *_apxExported;
@property (nonatomic, readonly) BOOL _apxFolders;
@end

@interface ApxFileList : UITableViewController
@property (nonatomic, weak) UIDocumentPickerViewController *picker;
@property (nonatomic, copy) NSURL *folder;
@end
@implementation ApxFileList {
  NSArray<NSURL *> *_items;
}
BOOL apx_is_folder(NSURL *url) {
  BOOL folder = NO;
  [NSFileManager.defaultManager fileExistsAtPath:url.path isDirectory:&folder];
  return folder;
}
NSURL *apx_files_folder(void) {
  NSURL *place = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Files"] isDirectory:YES];
  [NSFileManager.defaultManager createDirectoryAtURL:place withIntermediateDirectories:YES attributes:nil error:NULL];
  return place;
}
BOOL apx_url_has_type(NSURL *url, NSArray<UTType *> *types) {
  UTType *type = apx_is_folder(url) ? [UTType typeWithFilenameExtension:url.pathExtension conformingToType:UTTypeDirectory] ?: UTTypeFolder
                                    : [UTType typeWithFilenameExtension:url.pathExtension] ?: UTTypeData;
  for (UTType *wanted in types) if ([type isEqual:wanted] || [type conformsToType:wanted]) return YES;
  return NO;
}
static NSString *shownName(UIDocumentPickerViewController *picker, NSURL *url) {
  return picker.shouldShowFileExtensions || apx_is_folder(url) ? url.lastPathComponent : url.lastPathComponent.stringByDeletingPathExtension;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UIDocumentPickerViewController *picker = _picker;
  self.navigationItem.leftItemsSupplementBackButton = YES;
  UIBarButtonItem *cancel = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(_apxCancel)];
  NSString *done = !picker._apxExported ? (picker._apxFolders || picker.allowsMultipleSelection ? @"Open" : nil)
                   : picker.documentPickerMode == UIDocumentPickerModeMoveToService ? @"Move" : @"Save";
  UIBarButtonItem *act = done ? [[UIBarButtonItem alloc] initWithTitle:apx_kit_string(done) style:UIBarButtonItemStyleDone target:self action:@selector(_apxDone)] : nil;
  if (act) self.navigationItem.leftBarButtonItem = cancel;
  self.navigationItem.rightBarButtonItem = act ?: cancel;
  self.tableView.allowsMultipleSelection = picker.allowsMultipleSelection && !picker._apxExported;
  _items = [[NSFileManager.defaultManager contentsOfDirectoryAtURL:_folder includingPropertiesForKeys:nil
                                                          options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL]
      sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) { return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent]; }];
  if (!_items.count) {
    UILabel *none = [[UILabel alloc] init];
    none.text = @"Folder is Empty";
    none.textColor = UIColor.secondaryLabelColor;
    none.textAlignment = NSTextAlignmentCenter;
    self.tableView.backgroundView = none;
  }
  [self _apxUpdate];
}
- (NSArray<NSURL *> *)_apxChosen {
  NSMutableArray *urls = [NSMutableArray array];
  for (NSIndexPath *path in self.tableView.indexPathsForSelectedRows) [urls addObject:_items[(NSUInteger)path.row]];
  return urls;
}
- (void)_apxUpdate {
  UIDocumentPickerViewController *picker = _picker;
  if (picker.allowsMultipleSelection && !picker._apxExported && !picker._apxFolders)
    self.navigationItem.rightBarButtonItem.enabled = self._apxChosen.count > 0;
}
- (void)_apxCancel { [_picker _apxFinish:nil]; }
- (void)_apxDone {
  UIDocumentPickerViewController *picker = _picker;
  NSArray *chosen = self._apxChosen;
  [picker _apxFinish:picker._apxExported || !chosen.count ? @[ _folder ] : chosen];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return (NSInteger)_items.count; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"file"] ?:
      [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"file"];
  NSURL *url = _items[(NSUInteger)path.row];
  BOOL opens = apx_is_folder(url) && !([_picker _apxAllows:url] && !_picker._apxFolders), can = opens || [_picker _apxAllows:url];
  cell.textLabel.text = shownName(_picker, url);
  cell.textLabel.textColor = can ? UIColor.labelColor : UIColor.tertiaryLabelColor;
  cell.imageView.image = [UIImage systemImageNamed:opens ? @"folder" : @"doc"];
  cell.accessoryType = opens ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
  NSDictionary *about = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL];
  cell.detailTextLabel.text = opens ? nil : [NSString stringWithFormat:@"%@ - %@",
      [NSDateFormatter localizedStringFromDate:about.fileModificationDate ?: [NSDate date] dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterNoStyle],
      [NSByteCountFormatter stringFromByteCount:(long long)about.fileSize countStyle:NSByteCountFormatterCountStyleFile]];
  return cell;
}
- (NSIndexPath *)tableView:(UITableView *)table willSelectRowAtIndexPath:(NSIndexPath *)path {
  NSURL *url = _items[(NSUInteger)path.row];
  return apx_is_folder(url) || [_picker _apxAllows:url] ? path : nil;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
  UIDocumentPickerViewController *picker = _picker;
  NSURL *url = _items[(NSUInteger)path.row];
  if (apx_is_folder(url) && (picker._apxFolders || ![picker _apxAllows:url])) {
    [table deselectRowAtIndexPath:path animated:NO];
    ApxFileList *next = [[ApxFileList alloc] initWithStyle:UITableViewStylePlain];
    next.picker = picker;
    next.folder = url;
    next.title = url.lastPathComponent;
    [self.navigationController pushViewController:next animated:YES];
  } else if (picker.allowsMultipleSelection) [self _apxUpdate];
  else [picker _apxFinish:@[ url ]];
}
- (void)tableView:(UITableView *)table didDeselectRowAtIndexPath:(NSIndexPath *)path { [self _apxUpdate]; }
@end

@interface UIDocumentPickerViewController ()
- (instancetype)_apxInitTypes:(NSArray<UTType *> *)types exported:(NSArray<NSURL *> *)urls mode:(UIDocumentPickerMode)mode __attribute__((objc_method_family(init)));
@end
@implementation UIDocumentPickerViewController {
  NSArray<UTType *> *_types;
  BOOL _copies, _said;
}
- (instancetype)_apxInitTypes:(NSArray<UTType *> *)types exported:(NSArray<NSURL *> *)urls mode:(UIDocumentPickerMode)mode {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _types = [types copy];
    __apxExported = [urls copy];
    _documentPickerMode = mode;
    self.modalPresentationStyle = UIModalPresentationFormSheet;
    for (NSURL *url in urls)
      if (!url.isFileURL || ![NSFileManager.defaultManager fileExistsAtPath:url.path])
        [NSException raise:NSInvalidArgumentException format:@"UIDocumentPickerViewController: there is no file at %@", url];
  }
  return self;
}
- (instancetype)initForOpeningContentTypes:(NSArray<UTType *> *)types asCopy:(BOOL)asCopy {
  return [self _apxInitTypes:types exported:nil mode:asCopy ? UIDocumentPickerModeImport : UIDocumentPickerModeOpen];
}
- (instancetype)initForOpeningContentTypes:(NSArray<UTType *> *)types { return [self initForOpeningContentTypes:types asCopy:NO]; }
- (instancetype)initForExportingURLs:(NSArray<NSURL *> *)urls asCopy:(BOOL)asCopy {
  return [self _apxInitTypes:nil exported:urls mode:asCopy ? UIDocumentPickerModeExportToService : UIDocumentPickerModeMoveToService];
}
- (instancetype)initForExportingURLs:(NSArray<NSURL *> *)urls { return [self initForExportingURLs:urls asCopy:NO]; }
- (instancetype)initWithDocumentTypes:(NSArray<NSString *> *)names inMode:(UIDocumentPickerMode)mode {
  if (mode != UIDocumentPickerModeImport && mode != UIDocumentPickerModeOpen)
    [NSException raise:NSInvalidArgumentException format:@"UIDocumentPickerViewController: this mode needs a URL, not document types"];
  NSMutableArray *types = [NSMutableArray array];
  for (NSString *name in names) {
    UTType *type = [UTType typeWithIdentifier:name];
    if (type) [types addObject:type];
  }
  return [self _apxInitTypes:types exported:nil mode:mode];
}
- (instancetype)initWithURL:(NSURL *)url inMode:(UIDocumentPickerMode)mode { return [self initWithURLs:@[ url ] inMode:mode]; }
- (instancetype)initWithURLs:(NSArray<NSURL *> *)urls inMode:(UIDocumentPickerMode)mode {
  if (mode != UIDocumentPickerModeExportToService && mode != UIDocumentPickerModeMoveToService)
    [NSException raise:NSInvalidArgumentException format:@"UIDocumentPickerViewController: this mode needs document types, not a URL"];
  return [self _apxInitTypes:nil exported:urls mode:mode];
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }

- (BOOL)_apxFolders { return [_types containsObject:UTTypeFolder] || [_types containsObject:UTTypeDirectory]; }
- (BOOL)_apxAllows:(NSURL *)url {
  return !__apxExported && apx_url_has_type(url, _types);
}
- (void)viewDidLoad {
  [super viewDidLoad];
  NSURL *place = apx_files_folder();
  char line[1200];
  snprintf(line, sizeof line, "UIDocumentPickerViewController: shows the files in %s", place.fileSystemRepresentation);
  apx_log(line);
  UINavigationController *nav = [[UINavigationController alloc] init];
  NSMutableArray *lists = [NSMutableArray array];
  for (NSURL *folder in _directoryURL && apx_is_folder(_directoryURL) ? @[ place, _directoryURL ] : @[ place ]) {
    ApxFileList *list = [[ApxFileList alloc] initWithStyle:UITableViewStylePlain];
    list.picker = self;
    list.folder = folder;
    list.title = folder.lastPathComponent;
    [lists addObject:list];
  }
  nav.viewControllers = lists;
  [self addChildViewController:nav];
  nav.view.frame = self.view.bounds;
  nav.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:nav.view];
  [nav didMoveToParentViewController:self];
}
NSURL *apx_free_name(NSURL *url) {
  NSURL *folder = url.URLByDeletingLastPathComponent;
  NSString *name = url.lastPathComponent, *ext = name.pathExtension, *base = name.stringByDeletingPathExtension;
  for (int i = 2; [NSFileManager.defaultManager fileExistsAtPath:url.path]; i++) {
    NSString *next = [NSString stringWithFormat:@"%@ %d", base, i];
    url = [folder URLByAppendingPathComponent:ext.length ? [next stringByAppendingPathExtension:ext] : next];
  }
  return url;
}
// nil: cancelled. Else what was chosen, or the folder to export to.
- (void)_apxFinish:(NSArray<NSURL *> *)urls {
  if (_said) return;
  _said = YES;
  NSFileManager *files = NSFileManager.defaultManager;
  NSError *error;
  NSMutableArray *result = [NSMutableArray array];
  if (__apxExported && urls) {
    for (NSURL *from in __apxExported) {
      NSURL *to = apx_free_name([urls.firstObject URLByAppendingPathComponent:from.lastPathComponent]);
      BOOL ok = _documentPickerMode == UIDocumentPickerModeMoveToService ? [files moveItemAtURL:from toURL:to error:&error] : [files copyItemAtURL:from toURL:to error:&error];
      if (ok) [result addObject:to];
    }
  } else if (urls && _documentPickerMode == UIDocumentPickerModeImport) {
    NSURL *inbox = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
        [NSBundle.mainBundle.bundleIdentifier ?: @"app" stringByAppendingString:@"-Inbox"]] isDirectory:YES];
    [files createDirectoryAtURL:inbox withIntermediateDirectories:YES attributes:nil error:NULL];
    for (NSURL *from in urls) {
      NSURL *to = apx_free_name([inbox URLByAppendingPathComponent:from.lastPathComponent]);
      if ([files copyItemAtURL:from toURL:to error:&error]) [result addObject:to];
    }
  } else if (urls) [result addObjectsFromArray:urls];
  if (error) NSLog(@"UIDocumentPickerViewController: %@", error);
  id<UIDocumentPickerDelegate> d = _delegate;
  if (result.count) {
    if ([d respondsToSelector:@selector(documentPicker:didPickDocumentsAtURLs:)]) [d documentPicker:self didPickDocumentsAtURLs:result];
    else if ([d respondsToSelector:@selector(documentPicker:didPickDocumentAtURL:)])
      for (NSURL *url in result) [d documentPicker:self didPickDocumentAtURL:url];
  } else if ([d respondsToSelector:@selector(documentPickerWasCancelled:)]) [d documentPickerWasCancelled:self];
  if (self.presentingViewController && !self.beingDismissed) [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (self.beingDismissed) [self _apxFinish:nil];  // swiped down
}
@end
