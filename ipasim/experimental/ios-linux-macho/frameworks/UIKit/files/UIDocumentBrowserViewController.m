// The document browser: the app's folder Documents, and in it, as "Files", the folder that stands for the Files app.
// The looks are our own: a list, with the button for a new document at its top.
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "Files_Private.h"
#import "VC_Private.h"
#include "apx.h"

NSErrorDomain const UIDocumentBrowserErrorDomain = @"UIDocumentBrowserErrorDomain";
UIDocumentCreationIntent const UIDocumentCreationIntentDefault = @"UIDocumentCreationIntentDefault";

@implementation UIDocumentBrowserAction {
 @package
  void (^_handler)(NSArray<NSURL *> *);
}
- (instancetype)initWithIdentifier:(NSString *)identifier localizedTitle:(NSString *)title availability:(UIDocumentBrowserActionAvailability)availability
                           handler:(void (^)(NSArray<NSURL *> *))handler {
  if ((self = [super init])) {
    _identifier = [identifier copy], _localizedTitle = [title copy];
    _availability = availability;
    _handler = [handler copy];
    _supportedContentTypes = @[ @"public.item" ];
    _supportsMultipleItems = YES;
  }
  return self;
}
- (BOOL)_apxTakes:(NSArray<NSURL *> *)urls {
  if (!urls.count || (urls.count > 1 && !_supportsMultipleItems)) return NO;
  NSMutableArray *types = [NSMutableArray array];
  for (NSString *name in _supportedContentTypes) {
    UTType *type = [UTType typeWithIdentifier:name];
    if (type) [types addObject:type];
  }
  for (NSURL *url in urls) if (!apx_url_has_type(url, types)) return NO;
  return YES;
}
@end

@interface UIDocumentBrowserViewController ()
- (void)_apxPicked:(NSArray<NSURL *> *)urls;
- (void)_apxShare:(NSArray<NSURL *> *)urls from:(UIView *)view;
- (void)_apxRename:(NSURL *)url;
- (BOOL)_apxCreates;
- (void)_apxRefresh;
- (void)_apxCreate:(UIDocumentCreationIntent)intent;
- (BOOL)_apxAllows:(NSURL *)url;
- (UIView *)_apxRowOf:(NSURL *)url;
@end

@interface ApxBrowserList : UITableViewController
@property(nonatomic, weak) UIDocumentBrowserViewController *browser;
@property(nonatomic, copy) NSURL *folder;
@property(nonatomic) BOOL top, choosing;
@end
@implementation ApxBrowserList {
  @public
  NSArray<NSURL *> *_items;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.tableView.accessibilityIdentifier = @"DOC.browser";
  [self refresh];
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self refresh];
}
- (void)refresh {
  NSArray *found = [NSFileManager.defaultManager contentsOfDirectoryAtURL:_folder includingPropertiesForKeys:nil options:NSDirectoryEnumerationSkipsHiddenFiles error:NULL];
  NSMutableArray *items = [[found sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
    return [a.lastPathComponent localizedStandardCompare:b.lastPathComponent];
  }] mutableCopy] ?: [NSMutableArray array];
  NSURL *files = apx_files_folder();
  if (_top && [NSFileManager.defaultManager contentsOfDirectoryAtPath:files.path error:NULL].count) [items insertObject:files atIndex:0];
  _items = items;
  [self.tableView reloadData];
  [self bars];
}
- (NSArray<NSURL *> *)chosen {
  NSMutableArray *urls = [NSMutableArray array];
  for (NSIndexPath *path in self.tableView.indexPathsForSelectedRows) if (path.section == 1) [urls addObject:_items[(NSUInteger)path.row]];
  return urls;
}
- (void)bars {
  UIDocumentBrowserViewController *b = _browser;
  NSMutableArray *leading = [NSMutableArray array], *trailing = [NSMutableArray array];
  self.navigationItem.leftItemsSupplementBackButton = YES;
  if (_choosing) {
    NSArray *chosen = self.chosen;
    [trailing addObject:[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(choose)]];
    if (b.allowsPickingMultipleItems) {
      UIBarButtonItem *open = [[UIBarButtonItem alloc] initWithTitle:apx_kit_string(@"Open") style:UIBarButtonItemStylePlain target:self action:@selector(open)];
      open.enabled = chosen.count > 0;
      [leading addObject:open];
    }
    __weak ApxBrowserList *weak = self;
    for (UIDocumentBrowserAction *a in b.customActions) {
      if (!(a.availability & UIDocumentBrowserActionAvailabilityNavigationBar)) continue;
      UIAction *action = [UIAction actionWithTitle:a.localizedTitle image:a.image identifier:nil handler:^(UIAction *sender) {
        NSArray *urls = weak.chosen;
        [weak choose];
        a->_handler(urls);
      }];
      UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithPrimaryAction:action];
      item.enabled = [a _apxTakes:chosen];
      [leading addObject:item];
    }
  } else {
    [leading addObjectsFromArray:b.additionalLeadingNavigationBarButtonItems];
    BOOL can = b.allowsPickingMultipleItems;
    for (UIDocumentBrowserAction *a in b.customActions) can |= (a.availability & UIDocumentBrowserActionAvailabilityNavigationBar) != 0;
    if (b.allowsDocumentCreation) {
      UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(create)];
      add.enabled = b._apxCreates;
      [trailing addObject:add];
    }
    if (can) [trailing addObject:[[UIBarButtonItem alloc] initWithTitle:apx_kit_string(@"Select") style:UIBarButtonItemStylePlain target:self action:@selector(choose)]];
    [trailing addObjectsFromArray:b.additionalTrailingNavigationBarButtonItems];
  }
  self.navigationItem.leftBarButtonItems = leading;
  self.navigationItem.rightBarButtonItems = trailing;
}
- (void)choose {
  _choosing = !_choosing;
  self.tableView.allowsMultipleSelection = _choosing;
  self.tableView.allowsMultipleSelectionDuringEditing = _choosing;
  [self setEditing:_choosing animated:YES];
  [self bars];
}
- (void)open {
  NSArray *urls = self.chosen;
  [self choose];
  [_browser _apxPicked:urls];
}
- (void)create { [_browser _apxCreate:UIDocumentCreationIntentDefault]; }

- (NSInteger)numberOfSectionsInTableView:(UITableView *)table { return 2; }
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return section ? (NSInteger)_items.count : _browser._apxCreates; }
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"file"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"file"];
  cell.textLabel.textColor = UIColor.labelColor;
  cell.accessoryType = UITableViewCellAccessoryNone;
  cell.detailTextLabel.text = nil;
  if (path.section == 0) {
    cell.textLabel.text = _browser.localizedCreateDocumentActionTitle;
    cell.textLabel.textColor = self.view.tintColor;
    cell.imageView.image = [UIImage systemImageNamed:@"doc.badge.plus"];
    return cell;
  }
  NSURL *url = _items[(NSUInteger)path.row];
  BOOL can = [_browser _apxAllows:url], opens = apx_is_folder(url) && !can;
  cell.textLabel.text = _browser.shouldShowFileExtensions || opens ? url.lastPathComponent : url.lastPathComponent.stringByDeletingPathExtension;
  if (!can && !opens) cell.textLabel.textColor = UIColor.tertiaryLabelColor;
  cell.imageView.image = [UIImage systemImageNamed:opens ? @"folder" : @"doc"];
  if (opens) cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
  NSDate *date = [NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL].fileModificationDate;
  if (!opens && date) cell.detailTextLabel.text = [NSDateFormatter localizedStringFromDate:date dateStyle:NSDateFormatterShortStyle timeStyle:NSDateFormatterShortStyle];
  return cell;
}
- (BOOL)tableView:(UITableView *)table canEditRowAtIndexPath:(NSIndexPath *)path { return path.section == 1 && (!_choosing || [_browser _apxAllows:_items[(NSUInteger)path.row]]); }
- (NSIndexPath *)tableView:(UITableView *)table willSelectRowAtIndexPath:(NSIndexPath *)path {
  if (path.section == 0) return _choosing ? nil : path;
  NSURL *url = _items[(NSUInteger)path.row];
  return [_browser _apxAllows:url] || (!_choosing && apx_is_folder(url)) ? path : nil;
}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
  if (_choosing) return [self bars];
  [table deselectRowAtIndexPath:path animated:YES];
  if (path.section == 0) return [self create];
  NSURL *url = _items[(NSUInteger)path.row];
  if ([_browser _apxAllows:url]) return [_browser _apxPicked:@[ url ]];
  ApxBrowserList *next = [[ApxBrowserList alloc] initWithStyle:UITableViewStylePlain];
  next.browser = _browser;
  next.folder = url;
  next.title = url.lastPathComponent;
  [self.navigationController pushViewController:next animated:YES];
}
- (void)tableView:(UITableView *)table didDeselectRowAtIndexPath:(NSIndexPath *)path {
  if (_choosing) [self bars];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path { return [UISwipeActionsConfiguration configurationWithActions:@[]]; }
- (UIContextMenuConfiguration *)tableView:(UITableView *)table contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)path point:(CGPoint)point {
  if (path.section == 0 || _choosing) return nil;
  NSURL *url = _items[(NSUInteger)path.row];
  UIDocumentBrowserViewController *b = _browser;
  if (![b _apxAllows:url]) return nil;
  UIView *cell = [table cellForRowAtIndexPath:path];
  __weak ApxBrowserList *weak = self;
  NSMutableArray *own = [NSMutableArray array];
  for (UIDocumentBrowserAction *a in b.customActions) {
    if (!(a.availability & UIDocumentBrowserActionAvailabilityMenu) || ![a _apxTakes:@[ url ]]) continue;
    [own addObject:[UIAction actionWithTitle:a.localizedTitle image:a.image identifier:nil handler:^(UIAction *sender) { a->_handler(@[ url ]); }]];
  }
  NSArray *usual = @[
    [UIAction actionWithTitle:apx_kit_string(@"Rename") image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(UIAction *a) { [b _apxRename:url]; }],
    [UIAction actionWithTitle:apx_kit_string(@"Duplicate") image:[UIImage systemImageNamed:@"plus.square.on.square"] identifier:nil handler:^(UIAction *a) {
      [NSFileManager.defaultManager copyItemAtURL:url toURL:apx_free_name(url) error:NULL];
      [weak refresh];
    }],
    [UIAction actionWithTitle:apx_kit_string(@"Share") image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *a) { [b _apxShare:@[ url ] from:cell]; }],
  ];
  UIAction *delete = [UIAction actionWithTitle:apx_kit_string(@"Delete") image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *a) {
    [[[NSFileCoordinator alloc] initWithFilePresenter:nil] coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForDeleting error:NULL
                                                                           byAccessor:^(NSURL *at) { [NSFileManager.defaultManager removeItemAtURL:at error:NULL]; }];
    [weak refresh];
  }];
  delete.attributes = UIMenuElementAttributesDestructive;
  return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^(NSArray *suggested) {
    return [UIMenu menuWithTitle:@"" children:@[
      [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:usual],
      [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:own], delete ]];
  }];
}
@end

// ---- From the row to the document ----
@interface UIDocumentBrowserTransitionController ()
- (instancetype)_apxInitFrom:(UIView *)row __attribute__((objc_method_family(init)));
@end
@implementation UIDocumentBrowserTransitionController {
  __weak UIView *_row;
}
- (instancetype)_apxInitFrom:(UIView *)row {
  if ((self = [super init])) _row = row;
  return self;
}
- (NSTimeInterval)transitionDuration:(id<UIViewControllerContextTransitioning>)context { return 0.35; }
- (void)animateTransition:(id<UIViewControllerContextTransitioning>)context {
  UIViewController *to = [context viewControllerForKey:UITransitionContextToViewControllerKey], *from = [context viewControllerForKey:UITransitionContextFromViewControllerKey];
  UIView *shown = [context viewForKey:UITransitionContextToViewKey], *leaving = [context viewForKey:UITransitionContextFromViewKey];
  BOOL opens = to.presentingViewController == from || (shown && !leaving);
  UIView *moving = (opens ? shown : leaving) ?: (opens ? to.view : from.view), *container = context.containerView, *row = _row;
  if (opens) {
    moving.frame = [context finalFrameForViewController:to];
    [container addSubview:moving];
  } else if (shown) {
    shown.frame = [context finalFrameForViewController:to];
    [container insertSubview:shown atIndex:0];
  }
  CGRect small = row.window ? [row convertRect:row.bounds toView:container] : CGRectInset(moving.frame, moving.frame.size.width / 4, moving.frame.size.height / 4);
  UIView *target = _targetView;
  CGRect full = target.window && [target isDescendantOfView:moving] ? [target convertRect:target.bounds toView:moving] : moving.bounds;
  if (CGRectIsEmpty(full)) full = moving.bounds;
  // The part that shows the document is as wide as the row, and in its middle.
  CGFloat k = small.size.width / MAX(1, full.size.width);
  CGPoint middle = CGPointMake(CGRectGetMidX(moving.bounds), CGRectGetMidY(moving.bounds)), at = CGPointMake(CGRectGetMidX(full), CGRectGetMidY(full));
  CGAffineTransform away = CGAffineTransformMakeTranslation(CGRectGetMidX(small) - moving.center.x + (middle.x - at.x) * k, CGRectGetMidY(small) - moving.center.y + (middle.y - at.y) * k);
  away = CGAffineTransformScale(away, k, k);
  if (opens) moving.transform = away, moving.alpha = 0;
  [UIView animateWithDuration:[self transitionDuration:context] animations:^{
    moving.transform = opens ? CGAffineTransformIdentity : away;
    moving.alpha = opens;
  } completion:^(BOOL done) {
    moving.transform = CGAffineTransformIdentity;
    moving.alpha = 1;
    [context completeTransition:!context.transitionWasCancelled];
  }];
}
@end

// ---- The browser ----
@implementation UIDocumentBrowserViewController {
  NSArray<UTType *> *_types;
  UINavigationController *_nav;
}
- (void)_apxSetUp:(NSArray<UTType *> *)types {
  if (!types) {  // what the app says that it opens
    NSMutableArray *own = [NSMutableArray array];
    for (NSDictionary *d in [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDocumentTypes"]) {
      for (NSString *name in [d isKindOfClass:NSDictionary.class] ? d[@"LSItemContentTypes"] : @[]) {
        UTType *type = [UTType typeWithIdentifier:name];
        if (type) [own addObject:type];
      }
    }
    types = own;
  }
  _types = [types copy];
  _allowsDocumentCreation = YES;
  _defaultDocumentAspectRatio = 2 / 3.0;  // UNDOCUMENTED
  _localizedCreateDocumentActionTitle = apx_kit_string(@"Create Document");
  _additionalLeadingNavigationBarButtonItems = _additionalTrailingNavigationBarButtonItems = @[];
  _customActions = @[];
  if (@available(iOS 13, *)) self.modalPresentationStyle = UIModalPresentationFullScreen;
}
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:name bundle:bundle])) [self _apxSetUp:nil];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self _apxSetUp:nil];
  return self;
}
- (instancetype)initForOpeningContentTypes:(NSArray<UTType *> *)types {
  if ((self = [super initWithNibName:nil bundle:nil])) [self _apxSetUp:types];
  return self;
}
- (instancetype)initForOpeningFilesWithContentTypes:(NSArray<NSString *> *)names {
  NSMutableArray *types = names ? [NSMutableArray array] : nil;
  for (NSString *name in names) {
    UTType *type = [UTType typeWithIdentifier:name];
    if (type) [types addObject:type];
  }
  return [self initForOpeningContentTypes:types];
}
- (NSArray<NSString *> *)allowedContentTypes { return [_types valueForKey:@"identifier"]; }
- (NSArray<NSString *> *)recentDocumentsContentTypes { return self.allowedContentTypes; }
- (NSArray<UTType *> *)contentTypesForRecentDocuments { return _types; }
- (BOOL)_apxAllows:(NSURL *)url { return apx_url_has_type(url, _types); }
- (BOOL)_apxCreates { return _allowsDocumentCreation && [_delegate respondsToSelector:@selector(documentBrowser:didRequestDocumentCreationWithHandler:)]; }

- (NSURL *)_apxDocuments { return [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject; }
- (void)viewDidLoad {
  [super viewDidLoad];
  NSURL *place = self._apxDocuments;
  [NSFileManager.defaultManager createDirectoryAtURL:place withIntermediateDirectories:YES attributes:nil error:NULL];
  char line[1200];
  snprintf(line, sizeof line, "UIDocumentBrowserViewController: shows the files in %s", place.fileSystemRepresentation);
  apx_log(line);
  ApxBrowserList *list = [[ApxBrowserList alloc] initWithStyle:UITableViewStylePlain];
  list.browser = self;
  list.folder = place;
  list.top = YES;
  list.title = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: @"Documents";
  _nav = [[UINavigationController alloc] initWithRootViewController:list];
  [self addChildViewController:_nav];
  _nav.view.frame = self.view.bounds;
  _nav.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self.view addSubview:_nav.view];
  [_nav didMoveToParentViewController:self];
  self.browserUserInterfaceStyle = _browserUserInterfaceStyle;
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  [self _apxRefresh];
}
- (ApxBrowserList *)_apxList { return (ApxBrowserList *)_nav.topViewController; }
- (void)_apxRefresh { for (ApxBrowserList *l in _nav.viewControllers) if (l.isViewLoaded && !l.choosing) [l refresh]; }
- (UIView *)_apxRowOf:(NSURL *)url {
  ApxBrowserList *l = self._apxList;
  NSString *path = url.URLByStandardizingPath.path;
  for (NSUInteger i = 0; i < l->_items.count; i++)
    if ([l->_items[i].URLByStandardizingPath.path isEqualToString:path]) return [l.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:(NSInteger)i inSection:1]];
  return nil;
}
#define CHANGES(type, setter, ivar) \
  -(void)setter:(type)value {       \
    ivar = value;                   \
    [self _apxRefresh];             \
  }
CHANGES(id<UIDocumentBrowserViewControllerDelegate>, setDelegate, _delegate)
CHANGES(BOOL, setAllowsDocumentCreation, _allowsDocumentCreation)
CHANGES(BOOL, setAllowsPickingMultipleItems, _allowsPickingMultipleItems)
CHANGES(BOOL, setShouldShowFileExtensions, _shouldShowFileExtensions)
CHANGES(NSArray *, setAdditionalLeadingNavigationBarButtonItems, _additionalLeadingNavigationBarButtonItems)
CHANGES(NSArray *, setAdditionalTrailingNavigationBarButtonItems, _additionalTrailingNavigationBarButtonItems)
- (void)setCustomActions:(NSArray<UIDocumentBrowserAction *> *)actions {
  _customActions = [actions copy];
  [self _apxRefresh];
}
- (void)setLocalizedCreateDocumentActionTitle:(NSString *)title {
  _localizedCreateDocumentActionTitle = [title copy];
  [self _apxRefresh];
}
- (void)setBrowserUserInterfaceStyle:(UIDocumentBrowserUserInterfaceStyle)style {
  _browserUserInterfaceStyle = style;
  _nav.overrideUserInterfaceStyle = style == UIDocumentBrowserUserInterfaceStyleDark ? UIUserInterfaceStyleDark
                                    : style == UIDocumentBrowserUserInterfaceStyleLight ? UIUserInterfaceStyleLight : UIUserInterfaceStyleUnspecified;
}

- (void)_apxPicked:(NSArray<NSURL *> *)urls {
  id<UIDocumentBrowserViewControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(documentBrowser:didPickDocumentsAtURLs:)]) [d documentBrowser:self didPickDocumentsAtURLs:urls];
  else if ([d respondsToSelector:@selector(documentBrowser:didPickDocumentURLs:)]) [d documentBrowser:self didPickDocumentURLs:urls];
}
- (void)_apxShare:(NSArray<NSURL *> *)urls from:(UIView *)view {
  id<UIDocumentBrowserViewControllerDelegate> d = _delegate;
  NSArray *own = [d respondsToSelector:@selector(documentBrowser:applicationActivitiesForDocumentURLs:)] ? [d documentBrowser:self applicationActivitiesForDocumentURLs:urls] : nil;
  UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:urls applicationActivities:own];
  sheet.popoverPresentationController.sourceView = view;
  if ([d respondsToSelector:@selector(documentBrowser:willPresentActivityViewController:)]) [d documentBrowser:self willPresentActivityViewController:sheet];
  [self presentViewController:sheet animated:YES completion:nil];
}
- (void)_apxRename:(NSURL *)url {
  UIAlertController *ask = [UIAlertController alertControllerWithTitle:apx_kit_string(@"Rename") message:nil preferredStyle:UIAlertControllerStyleAlert];
  [ask addTextFieldWithConfigurationHandler:^(UITextField *field) { field.text = url.lastPathComponent.stringByDeletingPathExtension; }];
  __weak UIAlertController *weak = ask;
  [ask addAction:[UIAlertAction actionWithTitle:apx_kit_string(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
  [ask addAction:[UIAlertAction actionWithTitle:apx_kit_string(@"Done") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
    NSString *name = weak.textFields.firstObject.text;
    [self renameDocumentAtURL:url proposedName:name completionHandler:^(NSURL *now, NSError *error) {
      if (error) NSLog(@"UIDocumentBrowserViewController: %@", error);
    }];
  }]];
  [self presentViewController:ask animated:YES completion:nil];
}

// ---- New documents, and those from elsewhere ----
static NSError *failure(NSError *why) { return why ?: [NSError errorWithDomain:UIDocumentBrowserErrorDomain code:UIDocumentBrowserErrorGeneric userInfo:nil]; }
- (NSURL *)_apxTake:(NSURL *)from into:(NSURL *)folder mode:(UIDocumentBrowserImportMode)mode error:(NSError **)error {
  NSError *e;
  if (![folder.URLByStandardizingPath.path hasPrefix:NSHomeDirectory().stringByStandardizingPath]) {
    *error = [NSError errorWithDomain:UIDocumentBrowserErrorDomain code:UIDocumentBrowserErrorNoLocationAvailable userInfo:nil];
    return nil;
  }
  NSURL *to = apx_free_name([folder URLByAppendingPathComponent:from.lastPathComponent]);
  NSFileManager *files = NSFileManager.defaultManager;
  BOOL ok = mode == UIDocumentBrowserImportModeMove ? [files moveItemAtURL:from toURL:to error:&e] : mode == UIDocumentBrowserImportModeCopy && [files copyItemAtURL:from toURL:to error:&e];
  if (!ok) *error = failure(e);
  [self _apxRefresh];
  return ok ? to : nil;
}
- (void)_apxCreate:(UIDocumentCreationIntent)intent {
  if (!self._apxCreates || _activeDocumentCreationIntent) return;
  _activeDocumentCreationIntent = [intent copy];
  __block BOOL answered = NO;
  [_delegate documentBrowser:self didRequestDocumentCreationWithHandler:^(NSURL *url, UIDocumentBrowserImportMode mode) {
    void (^take)(void) = ^{
      if (answered) return;
      answered = YES;
      id<UIDocumentBrowserViewControllerDelegate> d = self->_delegate;
      if (url && mode != UIDocumentBrowserImportModeNone) {
        NSError *error = nil;
        NSURL *folder = self._apxList.folder ?: self._apxDocuments, *to = [self _apxTake:url into:folder mode:mode error:&error];
        if (to && [d respondsToSelector:@selector(documentBrowser:didImportDocumentAtURL:toDestinationURL:)]) [d documentBrowser:self didImportDocumentAtURL:url toDestinationURL:to];
        else if (!to && [d respondsToSelector:@selector(documentBrowser:failedToImportDocumentAtURL:error:)]) [d documentBrowser:self failedToImportDocumentAtURL:url error:error];
      }
      self->_activeDocumentCreationIntent = nil;
    };
    if (NSThread.isMainThread) take();
    else dispatch_async(dispatch_get_main_queue(), take);
  }];
}
- (void)importDocumentAtURL:(NSURL *)url nextToDocumentAtURL:(NSURL *)neighbour mode:(UIDocumentBrowserImportMode)mode completionHandler:(void (^)(NSURL *, NSError *))completion {
  NSError *error = nil;
  NSURL *to = [self _apxTake:url into:neighbour.URLByDeletingLastPathComponent mode:mode error:&error];
  dispatch_async(dispatch_get_main_queue(), ^{ completion(to, error); });
}
- (void)revealDocumentAtURL:(NSURL *)url importIfNeeded:(BOOL)import completion:(void (^)(NSURL *, NSError *))completion {
  [self loadViewIfNeeded];
  NSError *error = nil;
  NSString *place = self._apxDocuments.URLByStandardizingPath.path, *path = url.URLByStandardizingPath.path;
  BOOL inside = [path hasPrefix:[place stringByAppendingString:@"/"]];
  if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) {
    error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:@{NSURLErrorKey : url}];
    url = nil;
  } else if (!inside && import) url = [self _apxTake:url into:self._apxDocuments mode:UIDocumentBrowserImportModeCopy error:&error];
  if (url && inside) {  // its folder is shown
    NSString *folder = path.stringByDeletingLastPathComponent;
    NSMutableArray *lists = [NSMutableArray arrayWithObject:_nav.viewControllers.firstObject];
    NSURL *at = self._apxDocuments;
    NSString *rest = folder.length > place.length ? [folder substringFromIndex:place.length + 1] : @"";
    for (NSString *name in rest.pathComponents) {
      ApxBrowserList *next = [[ApxBrowserList alloc] initWithStyle:UITableViewStylePlain];
      next.browser = self;
      next.folder = at = [at URLByAppendingPathComponent:name isDirectory:YES];
      next.title = name;
      [lists addObject:next];
    }
    [_nav setViewControllers:lists animated:NO];
  }
  if (url) {
    [self.view layoutIfNeeded];
    ApxBrowserList *l = self._apxList;
    for (NSUInteger i = 0; i < l->_items.count; i++)
      if ([l->_items[i].lastPathComponent isEqualToString:url.lastPathComponent])
        [l.tableView scrollToRowAtIndexPath:[NSIndexPath indexPathForRow:(NSInteger)i inSection:1] atScrollPosition:UITableViewScrollPositionNone animated:NO];
  }
  if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(url, error); });
}
- (void)renameDocumentAtURL:(NSURL *)url proposedName:(NSString *)name completionHandler:(void (^)(NSURL *, NSError *))completion {
  NSError *error = nil;
  NSURL *to = nil;
  name = [name stringByReplacingOccurrencesOfString:@"/" withString:@":"];
  if (!name.length || [name hasPrefix:@"."]) error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteInvalidFileNameError userInfo:nil];
  else {
    if (url.pathExtension.length && ![name.pathExtension isEqualToString:url.pathExtension]) name = [name stringByAppendingPathExtension:url.pathExtension];
    if ([name isEqualToString:url.lastPathComponent]) to = url;
    else {
      to = apx_free_name([url.URLByDeletingLastPathComponent URLByAppendingPathComponent:name]);
      NSFileCoordinator *c = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
      __block NSError *e;
      __block BOOL ok = NO;
      [c coordinateWritingItemAtURL:url options:NSFileCoordinatorWritingForMoving writingItemAtURL:to options:NSFileCoordinatorWritingForReplacing error:&error byAccessor:^(NSURL *from, NSURL *into) {
        ok = [NSFileManager.defaultManager moveItemAtURL:from toURL:into error:&e];
        if (ok) [c itemAtURL:url didMoveToURL:into];
      }];
      if (!ok) to = nil, error = failure(e ?: error);
    }
  }
  [self _apxRefresh];
  dispatch_async(dispatch_get_main_queue(), ^{ completion(to, error); });
}
- (UIDocumentBrowserTransitionController *)transitionControllerForDocumentAtURL:(NSURL *)url { return [[UIDocumentBrowserTransitionController alloc] _apxInitFrom:[self _apxRowOf:url]]; }
- (UIDocumentBrowserTransitionController *)transitionControllerForDocumentURL:(NSURL *)url { return [self transitionControllerForDocumentAtURL:url]; }
@end
\n