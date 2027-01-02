// The materials of iOS 26 as plain ones: a blur, a translucent colour and a thin bright edge. Nothing is bent, glass in one
// container does not flow together, and glass that reacts to a touch does not.
#import "Controls_Private.h"
#include "apx.h"

@implementation UIGlassEffect {
  UIGlassEffectStyle _style;
}
+ (UIGlassEffect *)effectWithStyle:(UIGlassEffectStyle)style {
  UIGlassEffect *e = [[self alloc] init];
  e->_style = style;
  return e;
}
- (id)copyWithZone:(NSZone *)zone {
  UIGlassEffect *e = [[self.class alloc] init];
  e->_style = _style, e->_interactive = _interactive, e->_tintColor = _tintColor;
  return e;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _style = [c decodeIntegerForKey:@"apxStyle"], _interactive = [c decodeBoolForKey:@"apxInteractive"];
    _tintColor = [c decodeObjectOfClass:UIColor.class forKey:@"apxTint"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeInteger:_style forKey:@"apxStyle"];
  [c encodeBool:_interactive forKey:@"apxInteractive"];
  if (_tintColor) [c encodeObject:_tintColor forKey:@"apxTint"];
}
- (BOOL)isEqual:(id)other {
  if (![other isMemberOfClass:self.class]) return NO;
  UIGlassEffect *o = other;
  return o->_style == _style && o->_interactive == _interactive && (o->_tintColor == _tintColor || [o->_tintColor isEqual:_tintColor]);
}
- (NSUInteger)hash { return (NSUInteger)_style + 31; }
- (void)_apxDress:(UIView *)shade {
  if (!UIAccessibilityIsReduceTransparencyEnabled()) {
    shade.backgroundColor = nil;
    shade.layer.borderWidth = 0;
    return;
  }
  double alpha = _style == UIGlassEffectStyleClear ? 0.3 : 0.72;
  UIColor *tint = _tintColor;
  shade.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
    if (tint) return [[tint resolvedColorWithTraitCollection:t] colorWithAlphaComponent:CGColorGetAlpha([tint resolvedColorWithTraitCollection:t].CGColor) * (alpha + 0.1)];
    return [UIColor colorWithWhite:t.userInterfaceStyle == UIUserInterfaceStyleDark ? 0.16 : 1 alpha:alpha];
  }];
  shade.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
  shade.layer.borderWidth = 0.5;
}
- (double)_apxBlur { return _style == UIGlassEffectStyleClear ? 2 : 15; }
- (NSArray *)_apxBackdropForTraits:(UITraitCollection *)traits {
  UITraitCollection *t = traits ?: UITraitCollection.currentTraitCollection;
  int dark = t.userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0;
  CGFloat r = 0, g = 0, b = 0, a = 0;
  if (_tintColor) [[_tintColor resolvedColorWithTraitCollection:t] getRed:&r green:&g blue:&b alpha:&a];
  return @[ @[ @5, @(_style == UIGlassEffectStyleClear ? 1 : 0), @(dark), @(r), @(g), @(b), @(a) ] ];
}
@end
@implementation UIGlassContainerEffect
- (id)copyWithZone:(NSZone *)zone {
  UIGlassContainerEffect *e = [[self.class alloc] init];
  e.spacing = _spacing;
  return e;
}
@end
@implementation UIColorEffect {
  UIColor *_color;
}
+ (instancetype)effectWithColor:(UIColor *)color {
  UIColorEffect *e = [[self alloc] init];
  e->_color = color;
  return e;
}
- (BOOL)isEqual:(id)other { return [other isMemberOfClass:self.class] && (((UIColorEffect *)other)->_color == _color || [((UIColorEffect *)other)->_color isEqual:_color]); }
- (NSUInteger)hash { return _color.hash; }
- (void)_apxDress:(UIView *)shade { shade.backgroundColor = _color; }
@end

// ---- A background that goes on under the bars ----
@class ApxEchoLayer;
void ApxCAEchoOf(ApxEchoLayer *echo, CALayer *source, UIEdgeInsets room);  // QuartzCore/CALayerKinds.m
@interface ApxEchoView : UIView
@end
@implementation ApxEchoView
+ (Class)layerClass { return NSClassFromString(@"ApxEchoLayer"); }
@end
// The content is in the safe area; around it are its reflections, blurred.
@implementation UIBackgroundExtensionView {
  ApxEchoView *_echo;
}
- (void)_apxSetUp {
  _automaticallyPlacesContentView = YES;
  _echo = [[ApxEchoView alloc] initWithFrame:CGRectZero];
  _echo.userInteractionEnabled = NO;
  [self addSubview:_echo];
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) [self _apxSetUp];
  return self;
}
- (void)setContentView:(UIView *)view {
  if (view == _contentView) return;
  if (_contentView.superview == self) [_contentView removeFromSuperview];
  _contentView = view;
  if (view) [self addSubview:view];
  [self setNeedsLayout];
}
- (void)setAutomaticallyPlacesContentView:(BOOL)places {
  _automaticallyPlacesContentView = places;
  [self setNeedsLayout];
}
- (void)safeAreaInsetsDidChange {
  [super safeAreaInsetsDidChange];
  [self setNeedsLayout];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  if (_automaticallyPlacesContentView) _contentView.frame = UIEdgeInsetsInsetRect(b, self.safeAreaInsets);
  CGRect f = _contentView.frame;
  _echo.hidden = !_contentView || CGRectIsEmpty(f);
  _echo.frame = f;
  ApxCAEchoOf((ApxEchoLayer *)_echo.layer, _contentView.layer,
              UIEdgeInsetsMake(MAX(0, CGRectGetMinY(f) - CGRectGetMinY(b)), MAX(0, CGRectGetMinX(f) - CGRectGetMinX(b)),
                               MAX(0, CGRectGetMaxY(b) - CGRectGetMaxY(f)), MAX(0, CGRectGetMaxX(b) - CGRectGetMaxX(f))));
}
@end

// ---- The app's own bars over the edge of a scroll view ----
// Behind the elements what scrolls fades into the background of the scroll view, as behind the bars of the system: a wash that is
// the first subview of their container.
@interface ApxEdgeWash : UIView
@property (nonatomic, weak) UIScrollEdgeElementContainerInteraction *of;
@end
@implementation ApxEdgeWash
+ (Class)layerClass { return CAGradientLayer.class; }
- (void)layoutSubviews {
  [super layoutSubviews];
  UIScrollView *s = _of.scrollView;
  UIRectEdge edge = _of.edge;
  UIScrollEdgeEffect *e = edge == UIRectEdgeBottom ? s.bottomEdgeEffect : edge == UIRectEdgeLeft ? s.leftEdgeEffect
                          : edge == UIRectEdgeRight ? s.rightEdgeEffect : s.topEdgeEffect;
  self.hidden = !s || e.hidden;
  if (self.hidden) return;
  UIColor *ground = [s.backgroundColor ?: UIColor.systemBackgroundColor resolvedColorWithTraitCollection:self.traitCollection];
  if (CGColorGetAlpha(ground.CGColor) < 0.01) ground = [UIColor.systemBackgroundColor resolvedColorWithTraitCollection:self.traitCollection];
  BOOL hard = e.style == UIScrollEdgeEffectStyle.hardStyle;  // UNDOCUMENTED: how much of what is below shows
  CAGradientLayer *g = (CAGradientLayer *)self.layer;
  g.colors = @[ (id)[ground colorWithAlphaComponent:0.95].CGColor, (id)[ground colorWithAlphaComponent:hard ? 0.95 : 0].CGColor ];
  g.locations = @[ @0.4, @1 ];
  CGPoint from = edge == UIRectEdgeBottom ? CGPointMake(0.5, 1) : edge == UIRectEdgeLeft ? CGPointMake(0, 0.5) : edge == UIRectEdgeRight ? CGPointMake(1, 0.5) : CGPointMake(0.5, 0);
  g.startPoint = from, g.endPoint = CGPointMake(1 - from.x, 1 - from.y);
}
@end
@implementation UIScrollEdgeElementContainerInteraction {
  ApxEdgeWash *_wash;
}
@synthesize view = _view;
- (instancetype)init {
  if ((self = [super init])) _edge = UIRectEdgeTop;
  return self;
}
- (void)willMoveToView:(UIView *)view {
  [_wash removeFromSuperview], _wash = nil;
}
- (void)didMoveToView:(UIView *)view {
  _view = view;
  if (!view) return;
  _wash = [[ApxEdgeWash alloc] initWithFrame:view.bounds];
  _wash.of = self;
  [NSNotificationCenter.defaultCenter addObserver:_wash selector:@selector(setNeedsLayout) name:@"ApxEdgeEffectChanged" object:nil];
  _wash.userInteractionEnabled = NO;
  _wash.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [view insertSubview:_wash atIndex:0];
}
- (void)setScrollView:(UIScrollView *)view {
  _scrollView = view;
  [_wash setNeedsLayout];
}
- (void)setEdge:(UIRectEdge)edge {
  _edge = edge;
  [_wash setNeedsLayout];
}
@end
