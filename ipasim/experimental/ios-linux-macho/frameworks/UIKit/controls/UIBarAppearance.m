#import "Bars_Private.h"

@implementation UIBarButtonItemStateAppearance
- (instancetype)init {
  if ((self = [super init])) _titleTextAttributes = @{};
  return self;
}
- (void)_apxTake:(UIBarButtonItemStateAppearance *)o {
  _titleTextAttributes = o->_titleTextAttributes, _titlePositionAdjustment = o->_titlePositionAdjustment,
  _backgroundImage = o->_backgroundImage;
}
@end
@implementation UIBarButtonItemAppearance
- (instancetype)init { return [self initWithStyle:UIBarButtonItemStylePlain]; }
- (instancetype)initWithStyle:(UIBarButtonItemStyle)style {
  if ((self = [super init])) [self configureWithDefaultForStyle:style];
  return self;
}
- (void)configureWithDefaultForStyle:(UIBarButtonItemStyle)style {
  _normal = [[UIBarButtonItemStateAppearance alloc] init];
  _highlighted = [[UIBarButtonItemStateAppearance alloc] init];
  _disabled = [[UIBarButtonItemStateAppearance alloc] init];
  _focused = [[UIBarButtonItemStateAppearance alloc] init];
}
- (id)copyWithZone:(NSZone *)zone {
  UIBarButtonItemAppearance *a = [[[self class] alloc] init];
  [a->_normal _apxTake:_normal], [a->_highlighted _apxTake:_highlighted], [a->_disabled _apxTake:_disabled],
      [a->_focused _apxTake:_focused];
  return a;
}
@end

@implementation UIBarAppearance
- (instancetype)init {
  if ((self = [super init])) {
    [self _apxSetUp];
    [self configureWithDefaultBackground];
  }
  return self;
}
- (void)_apxSetUp { _backgroundImageContentMode = UIViewContentModeScaleToFill; }
- (instancetype)initWithIdiom:(UIUserInterfaceIdiom)idiom { return [self init]; }
- (instancetype)initWithBarAppearance:(UIBarAppearance *)a {
  if ((self = [self init])) [self _apxTakeBackground:a];
  return self;
}
- (void)_apxTakeBackground:(UIBarAppearance *)a {
  _backgroundEffect = a.backgroundEffect, _backgroundColor = a.backgroundColor, _backgroundImage = a.backgroundImage;
  _backgroundImageContentMode = a.backgroundImageContentMode, _shadowColor = a.shadowColor,
  _shadowImage = a.shadowImage;
}
- (void)configureWithDefaultBackground {
  _backgroundEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial];
  _backgroundColor = nil, _backgroundImage = nil, _shadowImage = nil;
  _shadowColor = [UIColor colorWithWhite:0 alpha:0.3];
}
- (void)configureWithOpaqueBackground {
  _backgroundEffect = nil, _backgroundImage = nil, _shadowImage = nil;
  _backgroundColor = UIColor.systemBackgroundColor;
  _shadowColor = [UIColor colorWithWhite:0 alpha:0.3];
}
- (void)configureWithTransparentBackground {
  _backgroundEffect = nil, _backgroundImage = nil, _shadowImage = nil, _backgroundColor = nil, _shadowColor = nil;
}
- (id)copyWithZone:(NSZone *)zone { return [[[self class] alloc] initWithBarAppearance:self]; }
@end

@implementation UINavigationBarAppearance
- (void)_apxSetUp {
  [super _apxSetUp];
  _titleTextAttributes = _largeTitleTextAttributes = @{};
  _buttonAppearance = [[UIBarButtonItemAppearance alloc] init];
  _backButtonAppearance = [[UIBarButtonItemAppearance alloc] init];
  _doneButtonAppearance = [[UIBarButtonItemAppearance alloc] initWithStyle:UIBarButtonItemStyleDone];
}
- (void)setBackIndicatorImage:(UIImage *)image transitionMaskImage:(UIImage *)mask {
  _backIndicatorImage = image, _backIndicatorTransitionMaskImage = mask;
}
- (instancetype)initWithBarAppearance:(UIBarAppearance *)o {
  if ((self = [super initWithBarAppearance:o]) && [o isKindOfClass:[UINavigationBarAppearance class]]) {
    UINavigationBarAppearance *a = (UINavigationBarAppearance *)o;
    _titleTextAttributes = a->_titleTextAttributes, _largeTitleTextAttributes = a->_largeTitleTextAttributes;
    _titlePositionAdjustment = a->_titlePositionAdjustment, _buttonAppearance = [a->_buttonAppearance copy];
    _doneButtonAppearance = [a->_doneButtonAppearance copy], _backButtonAppearance = [a->_backButtonAppearance copy];
    _backIndicatorImage = a->_backIndicatorImage,
    _backIndicatorTransitionMaskImage = a->_backIndicatorTransitionMaskImage;
  }
  return self;
}
@end
@implementation UIToolbarAppearance
- (void)_apxSetUp {
  [super _apxSetUp];
  _buttonAppearance = [[UIBarButtonItemAppearance alloc] init];
  _doneButtonAppearance = [[UIBarButtonItemAppearance alloc] initWithStyle:UIBarButtonItemStyleDone];
}
- (instancetype)initWithBarAppearance:(UIBarAppearance *)o {
  if ((self = [super initWithBarAppearance:o]) && [o isKindOfClass:[UIToolbarAppearance class]]) {
    UIToolbarAppearance *a = (UIToolbarAppearance *)o;
    _buttonAppearance = [a->_buttonAppearance copy], _doneButtonAppearance = [a->_doneButtonAppearance copy];
  }
  return self;
}
@end

@implementation UITabBarItemStateAppearance
- (instancetype)init {
  if ((self = [super init])) _titleTextAttributes = _badgeTextAttributes = @{};
  return self;
}
- (void)_apxTake:(UITabBarItemStateAppearance *)o {
  _titleTextAttributes = o->_titleTextAttributes, _badgeTextAttributes = o->_badgeTextAttributes,
  _iconColor = o->_iconColor;
  _badgeBackgroundColor = o->_badgeBackgroundColor, _titlePositionAdjustment = o->_titlePositionAdjustment;
  _badgePositionAdjustment = o->_badgePositionAdjustment,
  _badgeTitlePositionAdjustment = o->_badgeTitlePositionAdjustment;
}
@end
@implementation UITabBarItemAppearance
- (instancetype)init { return [self initWithStyle:0]; }
- (instancetype)initWithStyle:(UIBarButtonItemStyle)style {
  if ((self = [super init])) {
    _normal = [[UITabBarItemStateAppearance alloc] init];
    _selected = [[UITabBarItemStateAppearance alloc] init];
    _disabled = [[UITabBarItemStateAppearance alloc] init];
    _focused = [[UITabBarItemStateAppearance alloc] init];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UITabBarItemAppearance *a = [[[self class] alloc] init];
  [a->_normal _apxTake:_normal], [a->_selected _apxTake:_selected], [a->_disabled _apxTake:_disabled],
      [a->_focused _apxTake:_focused];
  return a;
}
@end
@implementation UITabBarAppearance
- (void)_apxSetUp {
  [super _apxSetUp];
  _stackedLayoutAppearance = [[UITabBarItemAppearance alloc] init];
  _inlineLayoutAppearance = [[UITabBarItemAppearance alloc] init];
  _compactInlineLayoutAppearance = [[UITabBarItemAppearance alloc] init];
}
- (instancetype)initWithBarAppearance:(UIBarAppearance *)o {
  if ((self = [super initWithBarAppearance:o]) && [o isKindOfClass:[UITabBarAppearance class]]) {
    UITabBarAppearance *a = (UITabBarAppearance *)o;
    _stackedLayoutAppearance = [a->_stackedLayoutAppearance copy],
    _inlineLayoutAppearance = [a->_inlineLayoutAppearance copy];
    _compactInlineLayoutAppearance = [a->_compactInlineLayoutAppearance copy];
    _selectionIndicatorTintColor = a->_selectionIndicatorTintColor,
    _selectionIndicatorImage = a->_selectionIndicatorImage;
  }
  return self;
}
@end

@interface _UIBarBackgroundShadowView : UIImageView
@end
@implementation _UIBarBackgroundShadowView
@end
@implementation _UIBarBackground {
  UIView *_paint;
  UIVisualEffectView *_effect;
  UIImageView *_line, *_picture;
  BOOL _bottom;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.userInteractionEnabled = NO;
    _paint = [[UIView alloc] initWithFrame:CGRectZero];
    _effect = [[UIVisualEffectView alloc] initWithEffect:nil];
    _line = [[_UIBarBackgroundShadowView alloc] initWithFrame:CGRectZero];
    [self addSubview:_paint];
    [self addSubview:_effect];
    [self addSubview:_line];
  }
  return self;
}
// What apps change by themselves stays: the background's own colour and alpha, and whether its line is hidden.
- (void)showAppearance:(UIBarAppearance *)a hairlineAtBottom:(BOOL)bottom {
  _bottom = bottom;
  _effect.effect = a.backgroundEffect;
  _effect.hidden = !a.backgroundEffect;
  _paint.backgroundColor = a.backgroundColor;
  if (a.backgroundImage && !_picture) {  // not before: apps take the first image view that is less than a point high for the line
    _picture = [[UIImageView alloc] initWithFrame:self.bounds];
    _picture.clipsToBounds = YES;
    [self insertSubview:_picture aboveSubview:_effect];
  }
  _picture.image = a.backgroundImage;
  _picture.contentMode = a ? a.backgroundImageContentMode : UIViewContentModeScaleToFill;
  _picture.hidden = !a.backgroundImage;
  _line.backgroundColor = _hidesShadow ? nil : a.shadowImage ? [UIColor colorWithPatternImage:a.shadowImage] : a.shadowColor;
  [self setNeedsLayout];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  _paint.frame = _effect.frame = _picture.frame = b;
  double h = 1 / (UIScreen.mainScreen.scale ?: 1);
  _line.frame = CGRectMake(0, _bottom ? b.size.height : -h, b.size.width, h);
}
@end

UINavigationBarAppearance *apx_edge_look(UIBarAppearance *look, UIScrollEdgeEffect *edge) {
  if (!edge || (!edge.hidden && edge.style == UIScrollEdgeEffectStyle.automaticStyle)) return (id)look;
  look = [look copy];
  if (edge.hidden) [look configureWithTransparentBackground];
  else if (edge.style == UIScrollEdgeEffectStyle.softStyle) look.shadowColor = nil, look.shadowImage = nil;
  else if (!look.shadowColor && !look.shadowImage) look.shadowColor = UIColor.separatorColor;
  return (id)look;
}

UIFont *apx_title_font(void) { return [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]; }
