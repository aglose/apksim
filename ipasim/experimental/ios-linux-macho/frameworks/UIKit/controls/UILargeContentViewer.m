// What is too large to grow in its bar is shown in the middle of the screen while a finger stays on it.
#import "Controls_Private.h"
#include "../core/UIKitCore_Private.h"

NSNotificationName const UILargeContentViewerInteractionEnabledStatusDidChangeNotification = @"UILargeContentViewerInteractionEnabledStatusDidChangeNotification";

@implementation UIView (UILargeContentViewer)
static id rare(UIView *v, NSString *key) { return v->_rare[key]; }
static void setRare(UIView *v, NSString *key, id value) {
  if (!v->_rare && value) v->_rare = [NSMutableDictionary dictionary];
  v->_rare[key] = value;
}
- (BOOL)showsLargeContentViewer { return [rare(self, @"large") boolValue]; }
- (void)setShowsLargeContentViewer:(BOOL)on { setRare(self, @"large", @(on)); }
// What an app has not said is what the view shows.
- (NSString *)largeContentTitle {
  NSString *own = rare(self, @"largeTitle");
  if (own) return own;
  return [self isKindOfClass:UIButton.class] ? ((UIButton *)self).currentTitle : [self isKindOfClass:UILabel.class] ? ((UILabel *)self).text : nil;
}
- (void)setLargeContentTitle:(NSString *)title { setRare(self, @"largeTitle", [title copy]); }
- (UIImage *)largeContentImage {
  UIImage *own = rare(self, @"largeImage");
  if (own) return own;
  return [self isKindOfClass:UIButton.class] ? ((UIButton *)self).currentImage : [self isKindOfClass:UIImageView.class] ? ((UIImageView *)self).image : nil;
}
- (void)setLargeContentImage:(UIImage *)image { setRare(self, @"largeImage", image); }
- (BOOL)scalesLargeContentImage { return [rare(self, @"largeScales") boolValue]; }
- (void)setScalesLargeContentImage:(BOOL)scales { setRare(self, @"largeScales", @(scales)); }
- (UIEdgeInsets)largeContentImageInsets { return [rare(self, @"largeInsets") UIEdgeInsetsValue]; }
- (void)setLargeContentImageInsets:(UIEdgeInsets)insets { setRare(self, @"largeInsets", [NSValue valueWithUIEdgeInsets:insets]); }
@end

@interface ApxLargePanel : UIView
@end
@implementation ApxLargePanel
@end

@implementation UILargeContentViewerInteraction {
  UILongPressGestureRecognizer *_press;
  ApxLargePanel *_panel;
  id<UILargeContentViewerItem> _item;
}
@synthesize view = _view;
static BOOL enabled(void) { return UIContentSizeCategoryIsAccessibilityCategory(UIScreen.mainScreen.traitCollection.preferredContentSizeCategory); }
+ (void)initialize {
  if (self != UILargeContentViewerInteraction.class) return;
  __block BOOL was = enabled();
  [NSNotificationCenter.defaultCenter addObserverForName:UIContentSizeCategoryDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
    if (enabled() == was) return;
    was = !was;
    [NSNotificationCenter.defaultCenter postNotificationName:UILargeContentViewerInteractionEnabledStatusDidChangeNotification object:nil];
  }];
}
+ (BOOL)isEnabled { return enabled(); }
- (instancetype)init { return [self initWithDelegate:nil]; }
- (instancetype)initWithDelegate:(id<UILargeContentViewerInteractionDelegate>)delegate {
  if ((self = [super init])) {
    _delegate = delegate;
    _press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPressed:)];
    _press.delegate = (id<UIGestureRecognizerDelegate>)self;
  }
  return self;
}
- (UIGestureRecognizer *)gestureRecognizerForExclusionRelationship { return _press; }
- (void)willMoveToView:(UIView *)view {
  [_press.view removeGestureRecognizer:_press];
  [self _apxHide];
}
- (void)didMoveToView:(UIView *)view {
  _view = view;
  [view addGestureRecognizer:_press];
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g { return enabled(); }
- (id<UILargeContentViewerItem>)_apxItemAt:(CGPoint)p {
  UIView *view = _view;
  if ([_delegate respondsToSelector:@selector(largeContentViewerInteraction:itemAtPoint:)]) {
    id<UILargeContentViewerItem> i = [_delegate largeContentViewerInteraction:self itemAtPoint:p];
    return i.showsLargeContentViewer ? i : nil;
  }
  for (UIView *v = [view hitTest:p withEvent:nil]; v; v = v == view ? nil : v.superview) if (v.showsLargeContentViewer) return v;
  return nil;
}
- (void)_apxHide {
  [_panel removeFromSuperview];
  _panel = nil, _item = nil;
}
- (void)_apxPressed:(UILongPressGestureRecognizer *)press {
  UIView *view = _view;
  CGPoint p = [press locationInView:view];
  if (press.state == UIGestureRecognizerStateBegan || press.state == UIGestureRecognizerStateChanged) return [self _apxShow:[self _apxItemAt:p]];
  if (press.state == UIGestureRecognizerStateEnded && [_delegate respondsToSelector:@selector(largeContentViewerInteraction:didEndOnItem:atPoint:)])
    [_delegate largeContentViewerInteraction:self didEndOnItem:[self _apxItemAt:p] atPoint:p];
  [self _apxHide];
}
// UNDOCUMENTED: how it looks. A material of 260 points with the picture, large when it may be scaled, and the title below it.
- (void)_apxShow:(id<UILargeContentViewerItem>)item {
  if (item == _item && _panel) return;
  [self _apxHide];
  UIViewController *c = [_delegate respondsToSelector:@selector(viewControllerForLargeContentViewerInteraction:)] ? [_delegate viewControllerForLargeContentViewerInteraction:self] : nil;
  UIView *in = c.viewIfLoaded ?: _view.window;
  if (!item || !in) return;
  _item = item;
  _panel = [[ApxLargePanel alloc] initWithFrame:CGRectZero];
  _panel.userInteractionEnabled = NO;
  UIVisualEffectView *ground = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
  UIImageView *picture = [[UIImageView alloc] initWithImage:item.largeContentImage];
  UILabel *title = [[UILabel alloc] initWithFrame:CGRectZero];
  title.text = item.largeContentTitle;
  title.font = [UIFont systemFontOfSize:28 weight:UIFontWeightSemibold];
  title.numberOfLines = 3;
  title.textAlignment = NSTextAlignmentCenter;
  for (UIView *v in @[ ground, picture, title ]) [_panel addSubview:v];
  double w = MIN(260, in.bounds.size.width - 40);
  CGSize s = picture.image.size;
  if (item.scalesLargeContentImage && s.width > 0 && s.height > 0) {
    double k = 100 / MAX(s.width, s.height);
    s = CGSizeMake(s.width * k, s.height * k);
    picture.contentMode = UIViewContentModeScaleAspectFit;
  }
  UIEdgeInsets i = item.largeContentImageInsets;
  CGSize t = title.text.length ? [title sizeThatFits:CGSizeMake(w - 32, 200)] : CGSizeZero;
  double y = 28;
  if (picture.image) picture.frame = CGRectMake((w - s.width) / 2 + i.left - i.right, y + i.top - i.bottom, s.width, s.height), y += s.height + 16;
  title.frame = CGRectMake(16, y, w - 32, t.height);
  double h = y + t.height + 28;
  _panel.frame = CGRectMake((in.bounds.size.width - w) / 2, (in.bounds.size.height - h) / 2, w, h);
  ground.frame = _panel.bounds;
  _panel.layer.cornerRadius = 20;
  _panel.clipsToBounds = YES;
  [in addSubview:_panel];
}
@end
