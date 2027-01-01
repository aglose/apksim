#import "../controls/Bars_Private.h"
#import "VC_Private.h"
#import <UIKit/UIPopoverBackgroundView.h>

static const double kArrow = 13, kArrowBase = 26, kCorner = 13;  // how far the arrow reaches, its width at the bubble

@implementation UIPopoverBackgroundView
static void mine(Class c, SEL what) {  // documented: whoever does not override these gets an exception
  [NSException raise:NSInternalInconsistencyException format:@"%@ must be overridden by the subclass %@ of UIPopoverBackgroundView", NSStringFromSelector(what), c];
}
- (CGFloat)arrowOffset { return mine(self.class, _cmd), 0; }
- (void)setArrowOffset:(CGFloat)offset { mine(self.class, _cmd); }
- (UIPopoverArrowDirection)arrowDirection { return mine(self.class, _cmd), UIPopoverArrowDirectionUnknown; }
- (void)setArrowDirection:(UIPopoverArrowDirection)direction { mine(self.class, _cmd); }
+ (CGFloat)arrowBase { return mine(self, _cmd), 0; }
+ (CGFloat)arrowHeight { return mine(self, _cmd), 0; }
+ (UIEdgeInsets)contentViewInsets { return mine(self, _cmd), UIEdgeInsetsZero; }
+ (BOOL)wantsDefaultContentAppearance { return YES; }
@end

// The bubble with its arrow, and the shadow around it. The controller's view fills all of it, as on iOS: what lies in
// the arrow is outside its safe area.
@interface ApxPopoverView : UIView {
 @public
  UIView *_clip, *_content;
  CAShapeLayer *_outline;
  UIPopoverArrowDirection _arrow;
  double _tip;  // where the arrow points, along its side
  UIPopoverBackgroundView *_drawn;  // the app's own bubble, in place of the kit's
  double _arrowHeight;
  UIEdgeInsets _border;  // of the app's bubble, around the content
}
@end
@implementation ApxPopoverView
- (instancetype)initWithContent:(UIView *)content background:(Class)background {
  if ((self = [super initWithFrame:CGRectZero])) {
    _content = content;
    _arrowHeight = kArrow;
    if (background) {
      _drawn = [[background alloc] initWithFrame:CGRectZero];
      _arrowHeight = MAX(0, MIN([background arrowHeight], 200));
      _border = [background contentViewInsets];
      [self addSubview:_drawn];
    }
    _clip = [[UIView alloc] initWithFrame:CGRectZero];
    if (_drawn) {
      // UNDOCUMENTED: how round the corners of the content are, and what its shadow inside the border looks like: a thin line here.
      _clip.layer.cornerRadius = 6;
      _clip.clipsToBounds = YES;
      if ([background wantsDefaultContentAppearance]) _clip.layer.borderWidth = .5, _clip.layer.borderColor = [UIColor colorWithWhite:0 alpha:.3].CGColor;
    } else {
      _outline = [CAShapeLayer layer];
      _clip.layer.mask = _outline;
    }
    [self addSubview:_clip];
    [_clip addSubview:content];
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.2;
    self.layer.shadowRadius = 16;
    self.layer.shadowOffset = CGSizeMake(0, 4);
  }
  return self;
}
- (UIEdgeInsets)_apxArrowInsets {
  return UIEdgeInsetsMake(_arrow == UIPopoverArrowDirectionUp ? _arrowHeight : 0,
                          _arrow == UIPopoverArrowDirectionLeft ? _arrowHeight : 0,
                          _arrow == UIPopoverArrowDirectionDown ? _arrowHeight : 0,
                          _arrow == UIPopoverArrowDirectionRight ? _arrowHeight : 0);
}
// How much larger than its content the bubble is.
- (CGSize)_apxAround { return CGSizeMake(_border.left + _border.right, _border.top + _border.bottom); }
- (UIEdgeInsets)_apxInheritedSafeArea { return _drawn ? UIEdgeInsetsZero : [self _apxArrowInsets]; }
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds, r = UIEdgeInsetsInsetRect(b, [self _apxArrowInsets]);
  if (_drawn) {
    BOOL level = _arrow == UIPopoverArrowDirectionUp || _arrow == UIPopoverArrowDirectionDown;
    double side = level ? b.size.width : b.size.height, half = MIN([_drawn.class arrowBase] / 2, side / 2);
    _drawn.frame = b;
    _drawn.arrowDirection = _arrow;
    _drawn.arrowOffset = MAX(half, MIN(_tip, side - half)) - side / 2;  // documented: from the middle
    _clip.frame = UIEdgeInsetsInsetRect(r, _border);
    _content.frame = _clip.bounds;
    self.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:6].CGPath;
    return;
  }
  _clip.frame = b;
  if (!CGRectEqualToRect(_content.frame, b)) _content.frame = b;
  UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:r cornerRadius:kCorner];
  BOOL level = _arrow == UIPopoverArrowDirectionUp || _arrow == UIPopoverArrowDirectionDown;
  double long_side = level ? b.size.width : b.size.height, half = kArrowBase / 2;
  double at = MAX(kCorner + half, MIN(_tip, long_side - kCorner - half));
  double base = _arrow == UIPopoverArrowDirectionUp     ? CGRectGetMinY(r)
                : _arrow == UIPopoverArrowDirectionDown ? CGRectGetMaxY(r)
                : _arrow == UIPopoverArrowDirectionLeft ? CGRectGetMinX(r)
                                                        : CGRectGetMaxX(r);
  double out = _arrow == UIPopoverArrowDirectionUp || _arrow == UIPopoverArrowDirectionLeft ? -1 : 1;
  CGPoint (^point)(double, double) = ^(double along, double up) {
    double across = base + out * up;
    return level ? CGPointMake(at + along, across) : CGPointMake(across, at + along);
  };
  [path moveToPoint:point(-half, -1)];
  [path addLineToPoint:point(-half, 0)];
  [path addLineToPoint:point(-2, kArrow - 1.5)];
  [path addQuadCurveToPoint:point(2, kArrow - 1.5) controlPoint:point(0, kArrow + 0.5)];
  [path addLineToPoint:point(half, 0)];
  [path addLineToPoint:point(half, -1)];
  [path closePath];
  _outline.frame = b;
  _outline.path = path.CGPath;
  self.layer.shadowPath = path.CGPath;
}
@end

// Around the popover: a tap closes it, but for one on a view that the app has named, which gets it.
@interface ApxPopoverOutside : UIView
@property(nonatomic, weak) UIPopoverPresentationController *owner;
@end
@implementation ApxPopoverOutside
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
  for (UIView *v in _owner.passthroughViews) {
    if (v.window != self.window) continue;
    UIView *hit = [v hitTest:[v convertPoint:point fromView:self] withEvent:event];
    if (hit) return hit;
  }
  return [super hitTest:point withEvent:event];
}
@end

@implementation UIPopoverPresentationController {
  ApxPopoverView *_bubble;
}
@dynamic delegate;
- (instancetype)initWithPresentedViewController:(UIViewController *)presented
                       presentingViewController:(UIViewController *)presenting {
  if ((self = [super initWithPresentedViewController:presented presentingViewController:presenting])) {
    _style = UIModalPresentationPopover;
    _permittedArrowDirections = UIPopoverArrowDirectionAny;
    _arrowDirection = UIPopoverArrowDirectionUnknown;
    _popoverLayoutMargins = UIEdgeInsetsMake(10, 10, 10, 10);
    _sourceRect = CGRectNull;
  }
  return self;
}
- (BOOL)shouldRemovePresentersView { return NO; }
// Either of the two others, under one name.
- (id<UIPopoverPresentationControllerSourceItem>)sourceItem { return _sourceView ?: _barButtonItem; }
- (void)setSourceItem:(id<UIPopoverPresentationControllerSourceItem>)item {
  _sourceView = [item isKindOfClass:UIView.class] ? (UIView *)item : nil;
  _barButtonItem = [item isKindOfClass:UIBarButtonItem.class] ? (UIBarButtonItem *)item : nil;
}
- (UIView *)presentedView {
  if (!_bubble) {
    _bubble = [[ApxPopoverView alloc] initWithContent:_presentedVC.view background:_popoverBackgroundViewClass];
    _bubble->_clip.backgroundColor = _backgroundColor ?: UIColor.systemBackgroundColor;
  }
  return _bubble;
}
- (void)setPopoverBackgroundViewClass:(Class<UIPopoverBackgroundViewMethods>)c {
  if (c && ![(Class)c isSubclassOfClass:UIPopoverBackgroundView.class])
    [NSException raise:NSInvalidArgumentException format:@"popoverBackgroundViewClass must be a subclass of UIPopoverBackgroundView, not %@", c];
  _popoverBackgroundViewClass = c;
}
- (void)setBackgroundColor:(UIColor *)color {
  _backgroundColor = [color copy];
  _bubble->_clip.backgroundColor = color ?: UIColor.systemBackgroundColor;
}
// Only when the delegate keeps a popover on an iPhone; without that it is a sheet (apx_present). It points at the side
// of the source where it fits, below it if it can.
- (CGRect)frameOfPresentedViewInContainerView {
  CGRect safe = UIEdgeInsetsInsetRect(_container.bounds, _container.safeAreaInsets);
  CGRect room = UIEdgeInsetsInsetRect(safe, _popoverLayoutMargins);
  CGSize want = _presentedVC.preferredContentSize;
  if (want.width <= 0 || want.height <= 0) want = CGSizeMake(320, 480);
  double reach = _bubble ? _bubble->_arrowHeight : kArrow;
  CGSize around = [_bubble _apxAround];
  want.width += around.width, want.height += around.height;
  UIView *source = _sourceView ?: _barButtonItem.view;
  CGRect s = source ? [source convertRect:_sourceView && !CGRectIsNull(_sourceRect) ? _sourceRect : source.bounds
                                   toView:_container]
                    : CGRectMake(CGRectGetMidX(room), CGRectGetMidY(room), 0, 0);
  static const UIPopoverArrowDirection order[] = {UIPopoverArrowDirectionUp, UIPopoverArrowDirectionDown,
                                                  UIPopoverArrowDirectionLeft, UIPopoverArrowDirectionRight};
  UIPopoverArrowDirection allowed = _permittedArrowDirections & UIPopoverArrowDirectionAny, best = 0;
  if (!allowed) allowed = UIPopoverArrowDirectionAny;
  double most = -1e9, spare[] = {CGRectGetMaxY(room) - CGRectGetMaxY(s), CGRectGetMinY(s) - CGRectGetMinY(room),
                                 CGRectGetMaxX(room) - CGRectGetMaxX(s), CGRectGetMinX(s) - CGRectGetMinX(room)};
  for (int i = 0; i < 4; i++) {
    if (!(allowed & order[i])) continue;
    double left = MIN(0, spare[i] - reach - (i < 2 ? want.height : want.width));
    if (left > most) most = left, best = order[i];
  }
  _arrowDirection = best;
  BOOL level = best == UIPopoverArrowDirectionUp || best == UIPopoverArrowDirectionDown;
  CGRect f = {CGPointZero, want};
  if (level) {
    f.size.width = MIN(want.width, room.size.width);
    f.size.height = MIN(want.height + reach, MAX(spare[best == UIPopoverArrowDirectionDown], 2 * reach));
    f.origin.x = MAX(CGRectGetMinX(room), MIN(CGRectGetMidX(s) - f.size.width / 2, CGRectGetMaxX(room) - f.size.width));
    f.origin.y = best == UIPopoverArrowDirectionUp ? CGRectGetMaxY(s) : CGRectGetMinY(s) - f.size.height;
  } else {
    f.size.width = MIN(want.width + reach, MAX(spare[best == UIPopoverArrowDirectionLeft ? 2 : 3], 2 * reach));
    f.size.height = MIN(want.height, room.size.height);
    f.origin.x = best == UIPopoverArrowDirectionLeft ? CGRectGetMaxX(s) : CGRectGetMinX(s) - f.size.width;
    f.origin.y =
        MAX(CGRectGetMinY(room), MIN(CGRectGetMidY(s) - f.size.height / 2, CGRectGetMaxY(room) - f.size.height));
  }
  double tip = level ? CGRectGetMidX(s) - f.origin.x : CGRectGetMidY(s) - f.origin.y;
  if (_bubble && (_bubble->_arrow != best || _bubble->_tip != tip)) {
    _bubble->_arrow = best, _bubble->_tip = tip;
    [_bubble _apxInvalidateSafeArea];
    [_bubble setNeedsLayout];
  }
  return f;
}
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)c {
  [super viewWillTransitionToSize:size withTransitionCoordinator:c];
  id<UIPopoverPresentationControllerDelegate> d = self.delegate;
  if (!_sourceView || ![d respondsToSelector:@selector(popoverPresentationController:willRepositionPopoverToRect:inView:)]) return;
  CGRect rect = CGRectIsNull(_sourceRect) ? _sourceView.bounds : _sourceRect;
  CGRect given = rect;
  UIView *view = _sourceView;
  [d popoverPresentationController:self willRepositionPopoverToRect:&rect inView:&view];
  if (view != _sourceView || !CGRectEqualToRect(rect, given)) _sourceRect = rect, _sourceView = view;
}
- (void)_apxWillTransition:(ApxTransition *)t presenting:(BOOL)presenting {
  if (!presenting) return;
  ApxPopoverOutside *outside = [[ApxPopoverOutside alloc] initWithFrame:_container.bounds];
  outside.owner = self;
  outside.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [outside addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxUserDismiss)]];
  [_container insertSubview:outside atIndex:0];
}
@end
