// Controllers whose whole work is done by others: table and collection controllers, and the system screens a runner
// without a system cannot offer, as placeholders that can be dismissed.
#import <LinkPresentation/LinkPresentation.h>
#import "Photos_Private.h"
#import "VC_Private.h"

@implementation UITableViewController {
  UITableView *_table;
  UIRefreshControl *_refresh;
  UITableViewStyle _style;
  BOOL _appearedOnce;
}
- (instancetype)initWithStyle:(UITableViewStyle)style {
  if ((self = [super initWithNibName:nil bundle:nil])) _style = style, _clearsSelectionOnViewWillAppear = YES;
  return self;
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) _clearsSelectionOnViewWillAppear = YES;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _clearsSelectionOnViewWillAppear = ![c containsValueForKey:@"UIClearsSelectionOnViewWillAppear"] ||
                                       [c decodeBoolForKey:@"UIClearsSelectionOnViewWillAppear"];
    if ([_view isKindOfClass:[UITableView class]]) self.tableView = (UITableView *)_view;  // the archive had it
  }
  return self;
}
- (void)loadView {
  if (apx_load_controller_nib(self)) {
    if (!_table && [_view isKindOfClass:[UITableView class]]) self.tableView = (UITableView *)_view;
    return;
  }
  UITableView *t = [[UITableView alloc] initWithFrame:UIScreen.mainScreen.bounds style:_style];
  t.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  self.tableView = t;
  self.view = t;
}
- (UITableView *)tableView {
  if (!_table && [self.view isKindOfClass:[UITableView class]]) self.tableView = (UITableView *)self.view;
  return _table;
}
- (void)setTableView:(UITableView *)table {
  if (table == _table) return;
  _table = table;
  if (!table.dataSource) table.dataSource = self;
  if (!table.delegate) table.delegate = self;
  if (_refresh) table.refreshControl = _refresh;
  if (!_view || [_view isKindOfClass:[UITableView class]]) self.view = table;
}
- (UIRefreshControl *)refreshControl { return _refresh; }
- (void)setRefreshControl:(UIRefreshControl *)control {
  _refresh = control;
  _table.refreshControl = control;
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  UITableView *t = _table;
  if (!_appearedOnce) {
    _appearedOnce = YES;
    [t reloadData];
  }
  if (_clearsSelectionOnViewWillAppear)
    for (NSIndexPath *p in t.indexPathsForSelectedRows) [t deselectRowAtIndexPath:p animated:animated];
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  [_table flashScrollIndicators];
}
- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
  [super setEditing:editing animated:animated];
  [_table setEditing:editing animated:animated];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)table {
  id<ApxStaticTable> fixed = apx_static_table(self);
  return fixed ? [fixed sections] : 1;
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section {
  return [apx_static_table(self) rowsInSection:section];
}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
  UITableViewCell *cell = [apx_static_table(self) cellAt:path];
  if (cell) return cell;
  [NSException raise:NSInternalInconsistencyException
              format:@"-[%@ tableView:cellForRowAtIndexPath:] is not implemented", [self class]];
  return nil;
}
@end

@interface UICollectionView (ApxController)
- (void)_apxStandardMovement:(BOOL)on;  // items move after a long press, when the data source can move them
@end
@implementation UICollectionViewController {
  UICollectionViewLayout *_layout;
  UICollectionView *_collection;
}
- (instancetype)initWithCollectionViewLayout:(UICollectionViewLayout *)layout {
  if ((self = [super initWithNibName:nil bundle:nil]))
    _layout = layout, _clearsSelectionOnViewWillAppear = _installsStandardGestureForInteractiveMovement = YES;
  return self;
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle]))
    _clearsSelectionOnViewWillAppear = _installsStandardGestureForInteractiveMovement = YES;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _clearsSelectionOnViewWillAppear = ![c containsValueForKey:@"UIClearsSelectionOnViewWillAppear"] ||
                                       [c decodeBoolForKey:@"UIClearsSelectionOnViewWillAppear"];
    _installsStandardGestureForInteractiveMovement = YES;
    for (UIView *v in _view.subviews)  // the archive had it, in its place and with its frame
      if (!_collection && [v isKindOfClass:[UICollectionView class]]) _collection = (UICollectionView *)v;
    if (!_collection.dataSource) _collection.dataSource = self;
    if (!_collection.delegate) _collection.delegate = self;
  }
  return self;
}
- (void)loadView {
  if (apx_load_controller_nib(self)) {
    if (![_view isKindOfClass:[UICollectionView class]]) return;
    // The nib calls the collection the controller's view, and yet it goes into one: what an app adds to `view`, or ties to
    // its edges, is beside the collection and does not scroll.
    UICollectionView *c = (UICollectionView *)_view;
    self.view = [self _apxAround:c];
    _collection = nil;
    self.collectionView = c;
    return;
  }
  if (!_layout)
    [NSException raise:NSInvalidArgumentException
                format:@"UICollectionView must be initialized with a non-nil layout parameter"];
  UICollectionView *c = [[UICollectionView alloc] initWithFrame:UIScreen.mainScreen.bounds
                                           collectionViewLayout:_layout];
  c.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  c.backgroundColor = UIColor.systemBackgroundColor;
  self.view = [self _apxAround:c];
  self.collectionView = c;
}
- (UIView *)_apxAround:(UICollectionView *)c {
  UIView *v = [[UIView alloc] initWithFrame:c.frame];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  c.autoresizingMask = v.autoresizingMask;
  c.translatesAutoresizingMaskIntoConstraints = YES;
  return v;
}
- (UICollectionView *)collectionView {
  [self loadViewIfNeeded];
  return _collection;
}
- (void)setCollectionView:(UICollectionView *)collection {
  if (collection == _collection) return;
  if (_collection != _view) [_collection removeFromSuperview];
  _collection = collection;
  if (!collection.dataSource) collection.dataSource = self;
  if (!collection.delegate) collection.delegate = self;
  if (_view && collection != _view) {
    collection.frame = _view.bounds;
    [_view addSubview:collection];
  }
}
- (UICollectionViewLayout *)collectionViewLayout { return _collection.collectionViewLayout ?: _layout; }
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (_clearsSelectionOnViewWillAppear)
    for (NSIndexPath *p in _collection.indexPathsForSelectedItems)
      [_collection deselectItemAtIndexPath:p animated:animated];
  [_collection _apxStandardMovement:_installsStandardGestureForInteractiveMovement];
}
- (NSInteger)numberOfSectionsInCollectionView:(UICollectionView *)view { return 1; }
- (NSInteger)collectionView:(UICollectionView *)view numberOfItemsInSection:(NSInteger)section { return 0; }
- (UICollectionViewCell *)collectionView:(UICollectionView *)view cellForItemAtIndexPath:(NSIndexPath *)path {
  [NSException raise:NSInternalInconsistencyException
              format:@"-[%@ collectionView:cellForItemAtIndexPath:] is not implemented", [self class]];
  return nil;
}
@end

// ---- Sharing ----

UIActivityType const UIActivityTypePostToFacebook = @"com.apple.UIKit.activity.PostToFacebook",
                     UIActivityTypePostToTwitter = @"com.apple.UIKit.activity.PostToTwitter",
                     UIActivityTypeMessage = @"com.apple.UIKit.activity.Message",
                     UIActivityTypeMail = @"com.apple.UIKit.activity.Mail",
                     UIActivityTypePrint = @"com.apple.UIKit.activity.Print",
                     UIActivityTypeCopyToPasteboard = @"com.apple.UIKit.activity.CopyToPasteboard",
                     UIActivityTypeAssignToContact = @"com.apple.UIKit.activity.AssignToContact",
                     UIActivityTypeSaveToCameraRoll = @"com.apple.UIKit.activity.SaveToCameraRoll",
                     UIActivityTypeAddToReadingList = @"com.apple.UIKit.activity.AddToReadingList",
                     UIActivityTypeAirDrop = @"com.apple.UIKit.activity.AirDrop";

@implementation UIActivity
+ (UIActivityCategory)activityCategory { return UIActivityCategoryAction; }
- (UIActivityType)activityType { return nil; }
- (NSString *)activityTitle { return nil; }
- (UIImage *)activityImage { return nil; }
- (BOOL)canPerformWithActivityItems:(NSArray *)items { return NO; }
- (void)prepareWithActivityItems:(NSArray *)items {}
- (void)performActivity {}
- (void)activityDidFinish:(BOOL)completed {}
@end

@implementation UIActivityItemProvider {  // a value that takes a while to make: -item runs when an activity was chosen
  id _value;
}
- (instancetype)init { return [self initWithPlaceholderItem:nil]; }
- (instancetype)initWithPlaceholderItem:(id)item {
  if ((self = [super init])) _placeholderItem = item;
  return self;
}
- (id)item { return _placeholderItem; }
- (void)main { _value = self.item; }
- (id)activityViewControllerPlaceholderItem:(UIViewController *)controller { return _placeholderItem; }
- (id)activityViewController:(UIViewController *)controller itemForActivityType:(UIActivityType)type {
  _activityType = [type copy];
  if (!self.finished && !self.executing) [self start];
  return _value;
}
@end

@implementation UIActivityCollaborationModeRestriction
- (instancetype)initWithDisabledMode:(UIActivityCollaborationMode)mode {
  if ((self = [super init])) _disabledMode = mode;
  return self;
}
- (instancetype)initWithDisabledMode:(UIActivityCollaborationMode)mode alertTitle:(NSString *)title alertMessage:(NSString *)message {
  if ((self = [self initWithDisabledMode:mode])) _alertTitle = [title copy], _alertMessage = [message copy];
  return self;
}
- (instancetype)initWithDisabledMode:(UIActivityCollaborationMode)mode alertTitle:(NSString *)title alertMessage:(NSString *)message alertDismissButtonTitle:(NSString *)dismiss {
  if ((self = [self initWithDisabledMode:mode alertTitle:title alertMessage:message])) _alertDismissButtonTitle = [dismiss copy];
  return self;
}
- (instancetype)initWithDisabledMode:(UIActivityCollaborationMode)mode alertTitle:(NSString *)title alertMessage:(NSString *)message alertDismissButtonTitle:(NSString *)dismiss
    alertRecoverySuggestionButtonTitle:(NSString *)recovery alertRecoverySuggestionButtonLaunchURL:(NSURL *)url {
  if ((self = [self initWithDisabledMode:mode alertTitle:title alertMessage:message alertDismissButtonTitle:dismiss]))
    _alertRecoverySuggestionButtonTitle = [recovery copy], _alertRecoverySuggestionButtonLaunchURL = [url copy];
  return self;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeInteger:_disabledMode forKey:@"mode"], [c encodeObject:_alertTitle forKey:@"title"], [c encodeObject:_alertMessage forKey:@"message"], [c encodeObject:_alertDismissButtonTitle forKey:@"dismiss"];
  [c encodeObject:_alertRecoverySuggestionButtonTitle forKey:@"recovery"], [c encodeObject:_alertRecoverySuggestionButtonLaunchURL forKey:@"url"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [self initWithDisabledMode:[c decodeIntegerForKey:@"mode"]])) return nil;
  _alertTitle = [c decodeObjectOfClass:NSString.class forKey:@"title"], _alertMessage = [c decodeObjectOfClass:NSString.class forKey:@"message"], _alertDismissButtonTitle = [c decodeObjectOfClass:NSString.class forKey:@"dismiss"];
  _alertRecoverySuggestionButtonTitle = [c decodeObjectOfClass:NSString.class forKey:@"recovery"], _alertRecoverySuggestionButtonLaunchURL = [c decodeObjectOfClass:NSURL.class forKey:@"url"];
  return self;
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; %@ is disabled; %@>", self.class, self, _disabledMode == UIActivityCollaborationModeSendCopy ? @"sending a copy" : @"collaboration", _alertTitle ?: @"no alert"]; }
@end

// Items as text rows, "Copy", the app's own activities and a close button.
@interface UIActivityViewController ()  // private on iOS too
@property(nonatomic, copy) NSArray *activityItems;
@property(nonatomic, copy) NSArray<UIActivity *> *applicationActivities;
@end
@implementation UIActivityViewController {
  NSString *_subject;  // no property is documented, but apps set it by its key: the subject of a mail
  BOOL _said;
  id<UIActivityItemsConfigurationReading> _configuration;
}
- (instancetype)initWithActivityItems:(NSArray *)items applicationActivities:(NSArray<UIActivity *> *)activities {
  if ((self = [super initWithNibName:nil bundle:nil])) {
    _activityItems = [items copy];
    NSMutableArray *can = [NSMutableArray array];
    for (UIActivity *a in activities)
      if ([a canPerformWithActivityItems:items]) [can addObject:a];
    _applicationActivities = can;
  }
  return self;
}
- (instancetype)initWithActivityItemsConfiguration:(id<UIActivityItemsConfigurationReading>)c {
  NSArray *own = [c respondsToSelector:@selector(applicationActivitiesForActivityItemsConfiguration)] ? c.applicationActivitiesForActivityItemsConfiguration : nil;
  if ((self = [self initWithActivityItems:c.itemProvidersForActivityItemsConfiguration applicationActivities:own])) _configuration = c;
  return self;
}
// What the configuration says about an item, or about all of them.
- (id)_apxKnown:(UIActivityItemsConfigurationMetadataKey)key at:(NSUInteger)i {
  id<UIActivityItemsConfigurationReading> c = _configuration;
  id own = [c respondsToSelector:@selector(activityItemsConfigurationMetadataForItemAtIndex:key:)] ? [c activityItemsConfigurationMetadataForItemAtIndex:(NSInteger)i key:key] : nil;
  return own ?: [c respondsToSelector:@selector(activityItemsConfigurationMetadataForKey:)] ? [c activityItemsConfigurationMetadataForKey:key] : nil;
}
- (id)_apxValue:(id)item type:(UIActivityType)type {
  return [item conformsToProtocol:@protocol(UIActivityItemSource)]
             ? [item activityViewController:self itemForActivityType:type]
             : item;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  apx_gap(
      "UIActivityViewController: a sheet with the items, Copy and the app's own activities, nothing else to share to");
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  UIStackView *stack = [[UIStackView alloc] init];
  stack.axis = UILayoutConstraintAxisVertical;
  stack.spacing = 12;
  stack.translatesAutoresizingMaskIntoConstraints = NO;
  for (id item in _activityItems) {
    BOOL source = [item conformsToProtocol:@protocol(UIActivityItemSource)];
    if (source && [item respondsToSelector:@selector(activityViewControllerLinkMetadata:)]) {
      LPLinkMetadata *metadata = [item activityViewControllerLinkMetadata:self];
      if (metadata) {
        [stack addArrangedSubview:[[LPLinkView alloc] initWithMetadata:metadata]];
        continue;
      }
    }
    id shown = source ? [item activityViewControllerPlaceholderItem:self] : item;
    if (_configuration) {
      NSUInteger i = [_activityItems indexOfObjectIdenticalTo:item];
      LPLinkMetadata *link = [self _apxKnown:UIActivityItemsConfigurationMetadataKeyLinkPresentationMetadata at:i];
      if ([link isKindOfClass:LPLinkMetadata.class]) {
        [stack addArrangedSubview:[[LPLinkView alloc] initWithMetadata:link]];
        continue;
      }
      NSString *title = [self _apxKnown:UIActivityItemsConfigurationMetadataKeyTitle at:i];
      NSItemProvider *p = item;
      shown = [title isKindOfClass:NSString.class] ? title : p.suggestedName ?: [UTType typeWithIdentifier:p.registeredTypeIdentifiers.firstObject ?: @""].localizedDescription ?: @"Item";
    }
    UILabel *l = [[UILabel alloc] init];
    l.numberOfLines = 3;
    l.text = [shown isKindOfClass:[NSURL class]] ? [shown absoluteString]
             : [shown isKindOfClass:[UIImage class]] ? @"Image" : [shown description];
    [stack addArrangedSubview:l];
  }
  void (^add)(NSString *, SEL, NSInteger) = ^(NSString *title, SEL action, NSInteger tag) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:title forState:UIControlStateNormal];
    b.tag = tag;
    [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:b];
  };
  UIActivityCollaborationModeRestriction *no = [self _apxNoCopies];
  if (no) add(apx_kit_string(@"Send Copy"), @selector(_apxTellWhy), 0);
  if (!no && ![_excludedActivityTypes containsObject:UIActivityTypeCopyToPasteboard])
    add(apx_kit_string(@"Copy"), @selector(_apxCopy), 0);
  if (!no && ![_excludedActivityTypes containsObject:UIActivityTypePrint] && [self _apxPrinter:YES])
    add(apx_kit_string(@"Print"), @selector(_apxPrint), 0);
  for (NSUInteger i = 0; !no && i < _applicationActivities.count; i++)
    add(_applicationActivities[i].activityTitle ?: @"", @selector(_apxOwn:), (NSInteger)i);
  add(apx_kit_string(@"Close"), @selector(_apxClose), 0);
  [self.view addSubview:stack];
  UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:24],
    [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
    [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
  ]];
}
// Why no copies are to be sent, if that is so.
- (UIActivityCollaborationModeRestriction *)_apxNoCopies {
  NSArray *all = _configuration ? [self _apxKnown:UIActivityItemsConfigurationMetadataKeyCollaborationModeRestrictions at:0] : nil;
  if ([all isKindOfClass:NSArray.class])
    for (UIActivityCollaborationModeRestriction *r in all) if ([r isKindOfClass:UIActivityCollaborationModeRestriction.class] && r.disabledMode == UIActivityCollaborationModeSendCopy) return r;
  return nil;
}
- (void)_apxTellWhy {
  UIActivityCollaborationModeRestriction *r = [self _apxNoCopies];
  if (!r.alertTitle && !r.alertMessage) return;
  UIAlertController *a = [UIAlertController alertControllerWithTitle:r.alertTitle message:r.alertMessage preferredStyle:UIAlertControllerStyleAlert];
  NSURL *url = r.alertRecoverySuggestionButtonLaunchURL;
  if (r.alertRecoverySuggestionButtonTitle && url)
    [a addAction:[UIAlertAction actionWithTitle:r.alertRecoverySuggestionButtonTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
      [self _apxEnd:nil completed:NO];
      [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    }]];
  [a addAction:[UIAlertAction actionWithTitle:r.alertDismissButtonTitle ?: apx_kit_string(@"OK") style:UIAlertActionStyleCancel handler:nil]];
  [self presentViewController:a animated:YES completion:nil];
}
- (void)_apxTell:(UIActivityType)type completed:(BOOL)completed {
  if (_completionWithItemsHandler) _completionWithItemsHandler(type, completed, nil, nil);
  else if (_completionHandler) _completionHandler(type, completed);
}
- (void)_apxEnd:(UIActivityType)type completed:(BOOL)completed {
  if (_said) return;
  _said = YES;
  [self dismissViewControllerAnimated:YES completion:^{ [self _apxTell:type completed:completed]; }];
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (_said) return;
  _said = YES;
  [self _apxTell:nil completed:NO];
}
- (void)_apxClose { [self _apxEnd:nil completed:NO]; }
- (void)_apxCopy {
  if (_configuration) UIPasteboard.generalPasteboard.itemProviders = _activityItems;
  for (id item in _activityItems) {
    id value = [self _apxValue:item type:UIActivityTypeCopyToPasteboard];
    if ([value isKindOfClass:[NSString class]]) UIPasteboard.generalPasteboard.string = value;
    else if ([value isKindOfClass:[NSURL class]]) UIPasteboard.generalPasteboard.URL = value;
    else if ([value isKindOfClass:[UIImage class]]) UIPasteboard.generalPasteboard.image = value;
  }
  [self _apxEnd:UIActivityTypeCopyToPasteboard completed:YES];
}
// The items that printing takes, set up; nil if there is none.
- (UIPrintInteractionController *)_apxPrinter:(BOOL)placeholders {
  UIPrintInteractionController *print = [UIPrintInteractionController new];
  NSMutableArray *items = [NSMutableArray array];
  BOOL drawn = NO;
  for (id item in _activityItems) {
    id value = placeholders && [item conformsToProtocol:@protocol(UIActivityItemSource)]
                   ? [item activityViewControllerPlaceholderItem:self]
                   : [self _apxValue:item type:UIActivityTypePrint];
    if ([value isKindOfClass:[UIPrintInfo class]]) print.printInfo = value;
    else if ([value isKindOfClass:[UIPrintPageRenderer class]]) print.printPageRenderer = value, drawn = YES;
    else if ([value isKindOfClass:[UIPrintFormatter class]]) print.printFormatter = value, drawn = YES;
    else if ([value isKindOfClass:[UIImage class]] ||
             (([value isKindOfClass:[NSURL class]] && [value isFileURL]) && [UIPrintInteractionController canPrintURL:value]) ||
             ([value isKindOfClass:[NSData class]] && [UIPrintInteractionController canPrintData:value]))
      [items addObject:value];
  }
  if (!drawn && !items.count) return nil;
  if (!drawn) print.printingItems = items;
  return print;
}
- (void)_apxPrint {
  UIPrintInteractionController *print = [self _apxPrinter:NO];
  if (_said || !print) return;
  _said = YES;
  [self dismissViewControllerAnimated:YES completion:^{
    [print presentAnimated:YES completionHandler:^(UIPrintInteractionController *done, BOOL completed, NSError *error) {
      [self _apxTell:UIActivityTypePrint completed:completed];
    }];
  }];
}
- (void)_apxOwn:(UIButton *)button {
  UIActivity *a = _applicationActivities[(NSUInteger)button.tag];
  NSMutableArray *values = [NSMutableArray array];
  for (id item in _activityItems) {
    id value = [self _apxValue:item type:a.activityType];
    if (value) [values addObject:value];
  }
  [a prepareWithActivityItems:values];
  [a performActivity];
  [self _apxEnd:a.activityType completed:YES];
}
@end

// ---- Photos ----

UIImagePickerControllerInfoKey const UIImagePickerControllerMediaType = @"UIImagePickerControllerMediaType",
    UIImagePickerControllerOriginalImage = @"UIImagePickerControllerOriginalImage",
    UIImagePickerControllerEditedImage = @"UIImagePickerControllerEditedImage",
    UIImagePickerControllerCropRect = @"UIImagePickerControllerCropRect",
    UIImagePickerControllerMediaURL = @"UIImagePickerControllerMediaURL",
    UIImagePickerControllerReferenceURL = @"UIImagePickerControllerReferenceURL",
    UIImagePickerControllerMediaMetadata = @"UIImagePickerControllerMediaMetadata",
    UIImagePickerControllerImageURL = @"UIImagePickerControllerImageURL",
    UIImagePickerControllerPHAsset = @"UIImagePickerControllerPHAsset";

// A chosen picture is moved and scaled below a square.
@interface _ApxCropController : UIViewController <UIScrollViewDelegate>
@property (nonatomic) UIImage *image;
@property (nonatomic, copy) void (^done)(CGRect pixels);
@end
@implementation _ApxCropController {
  UIScrollView *_scroll;
  UIImageView *_picture;
  UIView *_square;
  CGFloat _side;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.title = @"Move and Scale";
  self.view.backgroundColor = UIColor.blackColor;
  self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Choose" style:UIBarButtonItemStyleDone target:self action:@selector(_apxChoose)];
  _scroll = [[UIScrollView alloc] init];
  _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
  _scroll.showsHorizontalScrollIndicator = _scroll.showsVerticalScrollIndicator = NO;
  _scroll.delegate = self;
  _picture = [[UIImageView alloc] initWithImage:_image];
  _picture.frame = CGRectMake(0, 0, CGImageGetWidth(_image.CGImage), CGImageGetHeight(_image.CGImage));
  [_scroll addSubview:_picture];
  _scroll.contentSize = _picture.frame.size;
  _square = [[UIView alloc] init];
  _square.userInteractionEnabled = NO;
  _square.layer.borderColor = UIColor.whiteColor.CGColor;
  _square.layer.borderWidth = 1;
  [self.view addSubview:_scroll];
  [self.view addSubview:_square];
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)scroll { return _picture; }
// The part of the picture below the square, in its pixels.
- (CGRect)_apxPart {
  CGFloat z = _scroll.zoomScale, w = CGImageGetWidth(_image.CGImage), h = CGImageGetHeight(_image.CGImage), side = MAX(MIN(round(_side / z), MIN(w, h)), 1);
  CGFloat x = round((_scroll.contentOffset.x + _scroll.contentInset.left) / z), y = round((_scroll.contentOffset.y + _scroll.contentInset.top) / z);
  return CGRectMake(MIN(MAX(x, 0), w - side), MIN(MAX(y, 0), h - side), side, side);
}
- (void)viewDidLayoutSubviews {
  [super viewDidLayoutSubviews];
  CGRect all = self.view.bounds, room = UIEdgeInsetsInsetRect(all, self.view.safeAreaInsets);
  CGFloat side = floor(MIN(room.size.width, room.size.height));
  if (side < 1 || (side == _side && CGRectEqualToRect(all, _scroll.frame))) return;
  CGFloat w = _picture.bounds.size.width, h = _picture.bounds.size.height;
  CGRect part = _side ? [self _apxPart] : CGRectMake((w - MIN(w, h)) / 2, (h - MIN(w, h)) / 2, MIN(w, h), MIN(w, h));  // at first the middle
  _side = side;
  _scroll.frame = all;
  _square.frame = CGRectMake(floor(CGRectGetMidX(room) - side / 2), floor(CGRectGetMidY(room) - side / 2), side, side);
  _scroll.contentInset = UIEdgeInsetsMake(CGRectGetMinY(_square.frame), CGRectGetMinX(_square.frame), CGRectGetMaxY(all) - CGRectGetMaxY(_square.frame), CGRectGetMaxX(all) - CGRectGetMaxX(_square.frame));
  _scroll.minimumZoomScale = side / MIN(w, h);  // the square is always full
  _scroll.maximumZoomScale = MAX(4 * _scroll.minimumZoomScale, 2);
  _scroll.zoomScale = side / part.size.width;
  _scroll.contentOffset = CGPointMake(part.origin.x * _scroll.zoomScale - _scroll.contentInset.left, part.origin.y * _scroll.zoomScale - _scroll.contentInset.top);
}
- (void)_apxChoose { if (_done) _done([self _apxPart]); }
@end

@implementation UIImagePickerController {
  ApxPhotoGrid *_grid;
}
@dynamic delegate;
+ (BOOL)isSourceTypeAvailable:(UIImagePickerControllerSourceType)type {
  return type != UIImagePickerControllerSourceTypeCamera;
}
+ (NSArray<NSString *> *)availableMediaTypesForSourceType:(UIImagePickerControllerSourceType)type {
  return [self isSourceTypeAvailable:type] ? @[ @"public.image", @"public.movie" ] : nil;
}
+ (BOOL)isCameraDeviceAvailable:(UIImagePickerControllerCameraDevice)device { return NO; }
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) {
    _mediaTypes = @[ @"public.image" ];
    UIViewController *empty = [[UIViewController alloc] init];
    empty.title = @"Photos";
    empty.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
                                                      target:self
                                                      action:@selector(_apxCancel)];
    [self pushViewController:empty animated:NO];
  }
  return self;
}
- (void)setSourceType:(UIImagePickerControllerSourceType)type {
  if (type == UIImagePickerControllerSourceTypeCamera)
    [NSException raise:NSInvalidArgumentException format:@"Source type 1 not available"];
  _sourceType = type;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak UIImagePickerController *weak = self;
  BOOL images = [_mediaTypes containsObject:@"public.image"], videos = [_mediaTypes containsObject:@"public.movie"];
  _grid = [[ApxPhotoGrid alloc] initWithLimit:1 chosen:nil takes:^BOOL(PHAsset *a) {
    return a.mediaType == PHAssetMediaTypeVideo ? videos : images;
  } changed:^{ [weak _apxPicked]; }];
  UIView *v = self.topViewController.view;
  v.backgroundColor = UIColor.systemBackgroundColor;
  _grid.translatesAutoresizingMaskIntoConstraints = NO;
  [v addSubview:_grid];
  [NSLayoutConstraint activateConstraints:@[
    [_grid.topAnchor constraintEqualToAnchor:v.safeAreaLayoutGuide.topAnchor], [_grid.bottomAnchor constraintEqualToAnchor:v.bottomAnchor],
    [_grid.leadingAnchor constraintEqualToAnchor:v.leadingAnchor], [_grid.trailingAnchor constraintEqualToAnchor:v.trailingAnchor],
  ]];
}
- (void)_apxPicked {
  PHAsset *a = _grid.chosen.firstObject;
  if (!a) return;
  BOOL video = a.mediaType == PHAssetMediaTypeVideo;
  UIImage *whole = video ? nil : ApxPhotoImage(a, 0);
  if (_allowsEditing && video) apx_gap("UIImagePickerController: allowsEditing for videos (they are not trimmed)");
  if (!_allowsEditing || !whole.CGImage) return [self _apxGive:a image:whole crop:CGRectNull];
  _ApxCropController *crop = [[_ApxCropController alloc] init];
  __weak UIImagePickerController *weak = self;
  crop.image = whole;
  crop.done = ^(CGRect part) { [weak _apxGive:a image:whole crop:part]; };
  [self pushViewController:crop animated:YES];
}
// The files that the app gets are copies.
- (void)_apxGive:(PHAsset *)a image:(UIImage *)whole crop:(CGRect)crop {
  BOOL video = a.mediaType == PHAssetMediaTypeVideo;
  NSURL *from = [a _apxURL], *to = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:
      [NSString stringWithFormat:@"%@.%@", [NSUUID UUID].UUIDString, from.pathExtension]]];
  NSMutableDictionary *info = [@{UIImagePickerControllerMediaType : video ? @"public.movie" : @"public.image"} mutableCopy];
  if ([NSFileManager.defaultManager copyItemAtURL:from toURL:to error:NULL])
    info[video ? UIImagePickerControllerMediaURL : UIImagePickerControllerImageURL] = to;
  if ([PHPhotoLibrary authorizationStatus] == PHAuthorizationStatusAuthorized) info[UIImagePickerControllerPHAsset] = a;
  if (!video) {
    info[UIImagePickerControllerOriginalImage] = whole;
    if (!CGRectIsNull(crop)) {  // UNDOCUMENTED: the edited image has the pixels of that part, not scaled
      CGImageRef part = CGImageCreateWithImageInRect(whole.CGImage, crop);
      if (part) info[UIImagePickerControllerEditedImage] = [UIImage imageWithCGImage:part];
      CGImageRelease(part);
      info[UIImagePickerControllerCropRect] = [NSValue valueWithCGRect:crop];
    }
  }
  id<UIImagePickerControllerDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(imagePickerController:didFinishPickingMediaWithInfo:)])
    [d imagePickerController:self didFinishPickingMediaWithInfo:info];
  else [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)_apxCancel {
  id<UIImagePickerControllerDelegate> d = self.delegate;
  if ([d respondsToSelector:@selector(imagePickerControllerDidCancel:)]) [d imagePickerControllerDidCancel:self];
  else [self dismissViewControllerAnimated:YES completion:nil];
}
@end
