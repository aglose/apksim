// Previews of what the runner can show, pictures and text, with a row of arrows where there is more than one.
#import <QuickLook/QuickLook.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "apx.h"

#include "QLExtension.h"

@implementation NSURL (QLPreviewConvenienceAdditions)
- (NSURL *)previewItemURL { return self; }
- (NSString *)previewItemTitle { return self.lastPathComponent; }
@end

@implementation QLPreviewController {
  UINavigationController *_nav;
  UIViewController *_page;
  UIView *_shown;
  UIViewController *_extension;  // whose view that is, if it is one's
  NSUInteger _asked;  // counts what was asked of extensions: an answer to anything but the last is late
  UIBarButtonItem *_share, *_back, *_forward;
}
+ (BOOL)canPreviewItem:(id<QLPreviewItem>)item {
  NSURL *url = item.previewItemURL;
  UTType *type = url.isFileURL ? [UTType typeWithFilenameExtension:url.pathExtension] : nil;
  // What a phone shows, whether or not it can be shown here: that is what an app asks before it offers a preview.
  for (UTType *shown in @[ UTTypeImage, UTTypeText, UTTypePDF, UTTypeAudiovisualContent, UTTypeRTFD, UTTypeSpreadsheet, UTTypePresentation, UTTypeUSDZ, UTTypeZIP ])
    if ([type conformsToType:shown]) return YES;
  if (ApxQLExtensionFor(url)) return YES;
  return [@[ @"doc", @"docx", @"xls", @"xlsx", @"ppt", @"pptx", @"pages", @"numbers", @"key" ] containsObject:url.pathExtension.lowercaseString ?: @""];
}
- (id<QLPreviewItem>)currentPreviewItem {
  NSInteger count = [_dataSource numberOfPreviewItemsInPreviewController:self];
  return _currentPreviewItemIndex >= 0 && _currentPreviewItemIndex < count ? [_dataSource previewController:self previewItemAtIndex:_currentPreviewItemIndex] : nil;
}
- (void)setCurrentPreviewItemIndex:(NSInteger)index {
  _currentPreviewItemIndex = index;
  if (self.isViewLoaded) [self refreshCurrentPreviewItem];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  self.view.backgroundColor = UIColor.systemBackgroundColor;
  _share = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(_apxShare)];
  _back = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"chevron.left"] style:UIBarButtonItemStylePlain target:self action:@selector(_apxBack)];
  _forward = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right"] style:UIBarButtonItemStylePlain target:self action:@selector(_apxForward)];
  _back.accessibilityLabel = @"Previous";
  _forward.accessibilityLabel = @"Next";
  // Shown by itself it brings its own bar. In a navigation controller it uses that one.
  if (!self.navigationController) {
    _page = [UIViewController new];
    _nav = [[UINavigationController alloc] initWithRootViewController:_page];
    _page.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(_apxDone)];
    [self addChildViewController:_nav];
    _nav.view.frame = self.view.bounds;
    _nav.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.view addSubview:_nav.view];
    [_nav didMoveToParentViewController:self];
  } else _page = self;
  [self refreshCurrentPreviewItem];
}
- (void)viewWillAppear:(BOOL)animated {
  [super viewWillAppear:animated];
  if (!_shown) [self refreshCurrentPreviewItem];
}
- (void)reloadData {
  NSInteger count = [_dataSource numberOfPreviewItemsInPreviewController:self];
  if (_currentPreviewItemIndex >= count) _currentPreviewItemIndex = MAX(0, count - 1);
  if (self.isViewLoaded) [self refreshCurrentPreviewItem];
}
- (void)refreshCurrentPreviewItem {
  [_shown removeFromSuperview];
  _shown = nil;
  [_extension willMoveToParentViewController:nil];
  [_extension removeFromParentViewController];
  _extension = nil;
  NSUInteger asked = ++_asked;
  id<QLPreviewItem> item = self.currentPreviewItem;
  if (!item || !_page) return;
  NSString *title = [item respondsToSelector:@selector(previewItemTitle)] ? item.previewItemTitle : nil;
  title = title ?: item.previewItemURL.lastPathComponent;
  _page.navigationItem.title = title;
  NSInteger count = [_dataSource numberOfPreviewItemsInPreviewController:self];
  _page.navigationItem.rightBarButtonItems = count > 1 ? @[ _share, _forward, _back ] : @[ _share ];
  _share.enabled = item.previewItemURL != nil;
  _back.enabled = _currentPreviewItemIndex > 0;
  _forward.enabled = _currentPreviewItemIndex + 1 < count;
  _page.view.backgroundColor = UIColor.systemBackgroundColor;
  NSBundle *extension = ApxQLExtensionFor(item.previewItemURL);
  if (!extension) return [self _apxShow:ApxFilePreviewView(item.previewItemURL, title)];
  [self _apxShow:[UIView new]];  // until it answers
  __weak QLPreviewController *weak = self;
  ApxQLExtensionShow(extension, item.previewItemURL, ^(UIViewController *controller, UIView *view, NSString *itsTitle, NSError *error) {
    QLPreviewController *me = weak;
    if (!me || me->_asked != asked) return;
    if (error) apx_log([NSString stringWithFormat:@"QuickLook: a preview extension failed: %@", error].UTF8String);
    if (controller) [me->_page addChildViewController:me->_extension = controller];
    [me->_shown removeFromSuperview];
    [me _apxShow:view ?: ApxFilePreviewView(item.previewItemURL, title)];
    [controller didMoveToParentViewController:me->_page];
    if (itsTitle && ![item respondsToSelector:@selector(previewItemTitle)]) me->_page.navigationItem.title = itsTitle;
  });
}
- (void)_apxShow:(UIView *)view {
  _shown = view;
  _shown.frame = _page.view.bounds;
  _shown.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [_page.view addSubview:_shown];
}
- (void)_apxBack { self.currentPreviewItemIndex--; }
- (void)_apxForward { self.currentPreviewItemIndex++; }
- (void)_apxShare {
  NSURL *url = self.currentPreviewItem.previewItemURL;
  if (!url) return;
  UIActivityViewController *sheet = [[UIActivityViewController alloc] initWithActivityItems:@[ url ] applicationActivities:nil];
  sheet.popoverPresentationController.barButtonItem = _share;
  [self presentViewController:sheet animated:YES completion:nil];
}
- (void)_apxDone { [self.presentingViewController dismissViewControllerAnimated:YES completion:nil]; }
- (BOOL)_apxLeaving { return self.beingDismissed || self.navigationController.beingDismissed || self.movingFromParentViewController; }
- (void)viewWillDisappear:(BOOL)animated {
  [super viewWillDisappear:animated];
  id<QLPreviewControllerDelegate> d = _delegate;
  if ([self _apxLeaving] && [d respondsToSelector:@selector(previewControllerWillDismiss:)]) [d previewControllerWillDismiss:self];
}
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  id<QLPreviewControllerDelegate> d = _delegate;
  if ([self _apxLeaving] && [d respondsToSelector:@selector(previewControllerDidDismiss:)]) [d previewControllerDidDismiss:self];
}
@end
