// Shows one document: opens and closes it, and says in the bar what it is. Without one there is the launch view, with a title, up to two
// buttons and the browser below them. The looks of that are our own.
#import "Files_Private.h"
#import "VC_Private.h"
#include "apx.h"

@interface UIDocumentBrowserViewController (ApxCreate)
- (void)_apxCreate:(UIDocumentCreationIntent)intent;
@end

@implementation UIDocumentViewControllerLaunchOptions
- (instancetype)init {
  if ((self = [super init])) {
    _title = [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleDisplayName"] ?: [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleName"] ?: @"";
    _background = [UIBackgroundConfiguration clearConfiguration];
    _background.backgroundColor = UIColor.secondarySystemBackgroundColor;
    _primaryAction = [UIDocumentViewControllerLaunchOptions createDocumentActionWithIntent:UIDocumentCreationIntentDefault];
  }
  return self;
}
- (UIDocumentBrowserViewController *)browserViewController {
  if (!_browserViewController) _browserViewController = [[UIDocumentBrowserViewController alloc] initForOpeningContentTypes:nil];
  return _browserViewController;
}
// The browser is that of the controller whose button was tapped.
+ (UIAction *)createDocumentActionWithIntent:(UIDocumentCreationIntent)intent {
  return [UIAction actionWithTitle:apx_kit_string(@"Create Document") image:nil identifier:nil handler:^(UIAction *action) {
    UIResponder *r = [action.sender isKindOfClass:UIResponder.class] ? action.sender : nil;
    while (r && ![r isKindOfClass:UIDocumentViewController.class]) r = r.nextResponder;
    [((UIDocumentViewController *)r).launchOptions.browserViewController _apxCreate:intent];
  }];
}
@end

@interface ApxLaunchView : UIView
@end
@implementation ApxLaunchView {
  @public
  UIView *_ground, *_behind, *_before, *_browser;
  UILabel *_title, *_subtitle;
  UIButton *_first, *_second;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  UIEdgeInsets safe = self.safeAreaInsets;
  double wide = MIN(b.size.width - 48, 420), left = (b.size.width - wide) / 2, middle = floor(b.size.height * 0.55);
  _ground.frame = b;
  _browser.frame = CGRectMake(0, middle, b.size.width, b.size.height - middle);
  CGRect top = CGRectMake(0, safe.top, b.size.width, middle - safe.top);
  _behind.frame = _before.frame = top;
  double heights[4], total = 0;
  UIView *parts[4] = {_title, _subtitle, _first, _second};
  for (int i = 0; i < 4; i++) {
    heights[i] = !parts[i] ? 0 : i < 2 ? ceil([parts[i] sizeThatFits:CGSizeMake(wide, 1000)].height) : 50;
    total += heights[i] ? heights[i] + 12 : 0;
  }
  double y = MAX(top.origin.y, CGRectGetMaxY(top) - total - 24);
  for (int i = 0; i < 4; i++) {
    parts[i].frame = CGRectMake(left, y, wide, heights[i]);
    if (heights[i]) y += heights[i] + 12;
  }
}
@end

@interface UIDocumentViewController () <UINavigationItemRenameDelegate>
@end
@implementation UIDocumentViewController {
  ApxLaunchView *_launch;
  UIDocument *_told;  // that the subclass was told of
  UIBarButtonItem *_undo, *_redo, *_back;
  UIViewController *_shownBrowser;
  UIBarButtonItemGroup *_undoRedoItemGroup;
}
- (instancetype)initWithDocument:(UIDocument *)document {
  if ((self = [super initWithNibName:nil bundle:nil])) _document = document;
  return self;
}
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle { return [super initWithNibName:name bundle:bundle]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super initWithCoder:coder]; }
- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (UIDocumentViewControllerLaunchOptions *)launchOptions {
  if (!_launchOptions) _launchOptions = [UIDocumentViewControllerLaunchOptions new];
  return _launchOptions;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  if (!self.view.backgroundColor) self.view.backgroundColor = UIColor.systemBackgroundColor;
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (_document) [self openDocumentWithCompletionHandler:^(BOOL ok) {}];
  else [self _apxLaunch:YES];
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if (self.beingDismissed || self.movingFromParentViewController || self.navigationController.beingDismissed) [self _apxClose:_document];
}
- (void)_apxClose:(UIDocument *)document {
  if (document && !(document.documentState & UIDocumentStateClosed)) [document closeWithCompletionHandler:nil];
}

// ---- The launch view ----
- (void)_apxLaunch:(BOOL)on {
  if (on == (_launch != nil) || (on && !self.isViewLoaded)) return;
  if (!on) {
    ApxLaunchView *old = _launch;
    _launch = nil;
    UIViewController *browser = _shownBrowser;
    _shownBrowser = nil;
    [browser willMoveToParentViewController:nil];
    [UIView animateWithDuration:UIView.areAnimationsEnabled && self.view.window ? 0.25 : 0 animations:^{ old.alpha = 0; } completion:^(BOOL done) {
      [old removeFromSuperview];
      if (browser.parentViewController == self) [browser removeFromParentViewController];
    }];
    return;
  }
  UIDocumentViewControllerLaunchOptions *o = self.launchOptions;
  ApxLaunchView *v = _launch = [[ApxLaunchView alloc] initWithFrame:self.view.bounds];
  v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  v.backgroundColor = UIColor.systemBackgroundColor;
  v->_ground = [UIView new];
  v->_ground.backgroundColor = o.background.backgroundColor;
  if (o.background.customView) {
    o.background.customView.frame = v->_ground.bounds;
    o.background.customView.autoresizingMask = v.autoresizingMask;
    [v->_ground addSubview:o.background.customView];
  } else if (o.background.image) {
    UIImageView *image = [[UIImageView alloc] initWithImage:o.background.image];
    image.contentMode = o.background.imageContentMode;
    image.clipsToBounds = YES;
    image.frame = v->_ground.bounds;
    image.autoresizingMask = v.autoresizingMask;
    [v->_ground addSubview:image];
  }
  [v addSubview:v->_ground];
  if ((v->_behind = o.backgroundAccessoryView)) [v addSubview:v->_behind];
  UILabel *(^label)(NSString *, UIFontTextStyle) = ^UILabel *(NSString *text, UIFontTextStyle style) {
    if (!text.length) return nil;
    UILabel *l = [UILabel new];
    l.text = text;
    l.font = [UIFont preferredFontForTextStyle:style];
    l.textAlignment = NSTextAlignmentCenter;
    l.numberOfLines = 0;
    [v addSubview:l];
    return l;
  };
  v->_title = label(o.title, UIFontTextStyleLargeTitle);
  v->_subtitle = label(o.subtitle, UIFontTextStyleSubheadline);
  UIButton *(^button)(UIAction *, UIButtonConfiguration *) = ^UIButton *(UIAction *action, UIButtonConfiguration *looks) {
    if (!action) return nil;
    UIButton *b = [UIButton buttonWithConfiguration:looks primaryAction:action];
    [v addSubview:b];
    return b;
  };
  v->_first = button(o.primaryAction, [UIButtonConfiguration filledButtonConfiguration]);
  v->_second = button(o.secondaryAction, [UIButtonConfiguration grayButtonConfiguration]);
  if ((v->_before = o.foregroundAccessoryView)) [v addSubview:v->_before];
  UIViewController *browser = _shownBrowser = o.browserViewController;
  [self addChildViewController:browser];
  v->_browser = browser.view;
  v->_browser.layer.cornerRadius = 16;
  v->_browser.layer.maskedCorners = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner;
  v->_browser.clipsToBounds = YES;
  [v addSubview:v->_browser];
  [self.view addSubview:v];
  [browser didMoveToParentViewController:self];
}

// ---- The document ----
- (void)setDocument:(UIDocument *)document {
  if (document == _document) return;
  UIDocument *old = _document;
  if (old) [NSNotificationCenter.defaultCenter removeObserver:self name:nil object:old];
  _document = document;
  _told = nil;
  [self _apxClose:old];
  if (!self.isViewLoaded) return;
  if (document) [self openDocumentWithCompletionHandler:^(BOOL ok) {}];
  else {
    [self _apxLaunch:YES];
    [self _apxBar];
  }
}
- (void)openDocumentWithCompletionHandler:(void (^)(BOOL))completion {
  UIDocument *document = _document;
  if (!document) return completion ? completion(NO) : (void)0;
  [self loadViewIfNeeded];
  void (^opened)(BOOL) = ^(BOOL ok) {
    if (document != self->_document) ok = NO;
    if (ok && self->_told != document) {
      self->_told = document;
      NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
      for (NSNotificationName name in @[ NSUndoManagerDidCloseUndoGroupNotification, NSUndoManagerDidUndoChangeNotification, NSUndoManagerDidRedoChangeNotification ]) {
        [center removeObserver:self name:name object:nil];
        [center addObserver:self selector:@selector(_apxUndoChanged) name:name object:document.undoManager];
      }
      [center addObserver:self selector:@selector(_apxDocumentChanged) name:UIDocumentStateChangedNotification object:document];
      [self _apxLaunch:NO];
      [self _apxBar];
      [self documentDidOpen];
    }
    if (completion) completion(ok);
  };
  if (document.documentState & UIDocumentStateClosed) [document openWithCompletionHandler:opened];
  else opened(YES);
}
- (void)documentDidOpen {}
- (void)navigationItemDidUpdate {}
- (NSUndoManager *)undoManager { return _document.undoManager ?: super.undoManager; }

// ---- The bar ----
- (UIBarButtonItemGroup *)undoRedoItemGroup {
  if (!_undoRedoItemGroup) {
    _undo = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemUndo target:self action:@selector(_apxUndo)];
    _redo = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRedo target:self action:@selector(_apxRedo)];
    _undoRedoItemGroup = [UIBarButtonItemGroup fixedGroupWithRepresentativeItem:nil items:@[ _undo, _redo ]];
    [self _apxUndoChanged];
  }
  return _undoRedoItemGroup;
}
- (void)_apxUndo { [_document.undoManager undo]; }
- (void)_apxRedo { [_document.undoManager redo]; }
- (void)_apxUndoChanged {
  _undo.enabled = _told && _told.undoManager.canUndo;
  _redo.enabled = _told && _told.undoManager.canRedo;
}
- (void)_apxDocumentChanged {
  if (_document && ![self.navigationItem.title isEqualToString:_document.localizedName]) [self _apxBar];
}
- (void)_apxBar {
  UINavigationItem *item = self.navigationItem;
  UIDocument *document = _told;
  item.title = document.localizedName;
  item.documentProperties = document ? [[UIDocumentProperties alloc] initWithURL:document.fileURL] : nil;
  item.renameDelegate = document ? self : nil;
  item.trailingItemGroups = document ? @[ self.undoRedoItemGroup ] : @[];
  // Back to the documents, when it is not another controller that opened it.
  BOOL alone = document && _launchOptions && self.navigationController.viewControllers.firstObject == self && !self.presentingViewController;
  if (alone && !item.leftBarButtonItems.count) {
    _back = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"chevron.backward"] style:UIBarButtonItemStylePlain target:self action:@selector(_apxToDocuments)];
    _back.accessibilityLabel = apx_kit_string(@"Back");
    item.leftBarButtonItem = _back;
  } else if (!alone && _back && item.leftBarButtonItem == _back) item.leftBarButtonItem = nil;
  [self _apxUndoChanged];
  [self navigationItemDidUpdate];
}
- (void)_apxToDocuments { self.document = nil; }
- (void)navigationItem:(UINavigationItem *)item didEndRenamingWithTitle:(NSString *)title {
  UIDocument *document = _document;
  [self.launchOptions.browserViewController renameDocumentAtURL:document.fileURL proposedName:title completionHandler:^(NSURL *url, NSError *error) {
    if (error) NSLog(@"UIDocumentViewController: %@", error);
    else [document presentedItemDidMoveToURL:url];
    if (document == self->_document) [self _apxBar];
  }];
}
@end
