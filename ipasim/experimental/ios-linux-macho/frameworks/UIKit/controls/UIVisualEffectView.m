// Materials: a blur of what is behind the view, and over it a flat colour near to what the material looks like.
#import "Controls_Private.h"

@interface UIVisualEffect (ApxDress)
- (void)_apxDress:(UIView *)shade;  // the look of its material
- (double)_apxBlur;  // the radius, 0: none
- (NSArray *)_apxBackdropForTraits:(UITraitCollection *)traits;
@end
@implementation UIVisualEffect
- (void)_apxDress:(UIView *)shade {}
- (double)_apxBlur { return 0; }
- (NSArray *)_apxBackdropForTraits:(UITraitCollection *)traits {
  (void)traits;
  double blur = self._apxBlur;
  return blur > 0 ? @[ @[ @1, @(blur) ] ] : nil;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
+ (BOOL)supportsSecureCoding { return YES; }
@end

@implementation UIBlurEffect {
 @public
  UIBlurEffectStyle _style;
}
+ (UIBlurEffect *)effectWithStyle:(UIBlurEffectStyle)style {
  UIBlurEffect *e = [[self alloc] init];
  e->_style = style;
  return e;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _style = [c decodeIntegerForKey:@"UIBlurEffectStyle"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInteger:_style forKey:@"UIBlurEffectStyle"]; }
- (void)_apxDress:(UIView *)shade {
  shade.backgroundColor = UIAccessibilityIsReduceTransparencyEnabled() ? [self _apxColor] : nil;
}
- (double)_apxBlur { return 29.5; }
- (NSArray *)_apxBackdropForTraits:(UITraitCollection *)traits {
  UIBlurEffectStyle s = _style;
  int kind = 2;  // regular material
  int dark = (traits ?: UITraitCollection.currentTraitCollection).userInterfaceStyle == UIUserInterfaceStyleDark ? 1 : 0;
  switch (s) {
    case UIBlurEffectStyleExtraLight: kind = 3; dark = 0; break;
    case UIBlurEffectStyleLight: kind = 1; dark = 0; break;
    case UIBlurEffectStyleDark: kind = 1; dark = 1; break;
    case UIBlurEffectStyleSystemUltraThinMaterial: kind = 0; break;
    case UIBlurEffectStyleSystemUltraThinMaterialLight: kind = 0; dark = 0; break;
    case UIBlurEffectStyleSystemUltraThinMaterialDark: kind = 0; dark = 1; break;
    case UIBlurEffectStyleSystemThinMaterial: kind = 1; break;
    case UIBlurEffectStyleSystemThinMaterialLight: kind = 1; dark = 0; break;
    case UIBlurEffectStyleSystemThinMaterialDark: kind = 1; dark = 1; break;
    case UIBlurEffectStyleSystemMaterial: kind = 2; break;
    case UIBlurEffectStyleSystemMaterialLight: kind = 2; dark = 0; break;
    case UIBlurEffectStyleSystemMaterialDark: kind = 2; dark = 1; break;
    case UIBlurEffectStyleSystemThickMaterial: kind = 3; break;
    case UIBlurEffectStyleSystemThickMaterialLight: kind = 3; dark = 0; break;
    case UIBlurEffectStyleSystemThickMaterialDark: kind = 3; dark = 1; break;
    case UIBlurEffectStyleSystemChromeMaterial: kind = 4; break;
    case UIBlurEffectStyleSystemChromeMaterialLight: kind = 4; dark = 0; break;
    case UIBlurEffectStyleSystemChromeMaterialDark: kind = 4; dark = 1; break;
    default: break;
  }
  return @[ @[ @4, @(kind), @(dark) ] ];
}
- (BOOL)isEqual:(id)other { return [other isMemberOfClass:[self class]] && ((UIBlurEffect *)other)->_style == _style; }
- (NSUInteger)hash { return _style + 7; }
- (UIColor *)_apxColor {
  UIBlurEffectStyle s = _style;
  double alpha = 0.85;
  switch (s) {
    case UIBlurEffectStyleExtraLight: return [UIColor colorWithWhite:0.97 alpha:0.85];
    case UIBlurEffectStyleLight: return [UIColor colorWithWhite:1 alpha:0.5];
    case UIBlurEffectStyleDark: return [UIColor colorWithWhite:0.11 alpha:0.75];
    case UIBlurEffectStyleSystemUltraThinMaterial: case UIBlurEffectStyleSystemUltraThinMaterialLight:
    case UIBlurEffectStyleSystemUltraThinMaterialDark: alpha = 0.6; break;
    case UIBlurEffectStyleSystemThinMaterial: case UIBlurEffectStyleSystemThinMaterialLight:
    case UIBlurEffectStyleSystemThinMaterialDark: alpha = 0.75; break;
    case UIBlurEffectStyleSystemThickMaterial: case UIBlurEffectStyleSystemThickMaterialLight:
    case UIBlurEffectStyleSystemThickMaterialDark: alpha = 0.93; break;
    case UIBlurEffectStyleSystemChromeMaterial: case UIBlurEffectStyleSystemChromeMaterialLight:
    case UIBlurEffectStyleSystemChromeMaterialDark: alpha = 0.94; break;
    default: break;
  }
  UIColor *light = [UIColor colorWithWhite:0.97 alpha:alpha], *dark = [UIColor colorWithWhite:0.12 alpha:alpha];
  if (s >= UIBlurEffectStyleSystemUltraThinMaterialDark) return dark;
  if (s >= UIBlurEffectStyleSystemUltraThinMaterialLight) return light;
  return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
    return t.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
  }];
}
@end

@implementation UIVibrancyEffect
+ (UIVibrancyEffect *)effectForBlurEffect:(UIBlurEffect *)blur { return [[self alloc] init]; }
+ (UIVibrancyEffect *)effectForBlurEffect:(UIBlurEffect *)blur style:(UIVibrancyEffectStyle)style {
  return [[self alloc] init];
}
@end

@implementation UIVisualEffectView {
  UIView *_shade;
}
- (void)_apxSetUp {
  _shade = [[UIView alloc] initWithFrame:self.bounds];
  _shade.userInteractionEnabled = NO;
  _contentView = [[UIView alloc] initWithFrame:self.bounds];
  for (UIView *v in @[ _shade, _contentView ]) {
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self addSubview:v];
  }
}
- (instancetype)initWithEffect:(UIVisualEffect *)effect {
  if ((self = [self initWithFrame:CGRectZero])) self.effect = effect;
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    UIView *content = [c decodeObjectForKey:@"UIVisualEffectViewContentView"];
    [self _apxSetUp];
    if (content) {
      [_contentView removeFromSuperview];
      _contentView = content;
      [self addSubview:content];
    }
    self.effect = [c decodeObjectForKey:@"UIVisualEffectViewEffect"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeObject:_contentView forKey:@"UIVisualEffectViewContentView"];
  if (_effect) [c encodeObject:_effect forKey:@"UIVisualEffectViewEffect"];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)_apxRefreshEffect {
  _shade.backgroundColor = nil;
  _shade.layer.borderWidth = 0;
  _shade.layer.backgroundFilters =
      _effect && !UIAccessibilityIsReduceTransparencyEnabled() ? [_effect _apxBackdropForTraits:self.traitCollection] : nil;
  [_effect _apxDress:_shade];
}
- (void)setEffect:(UIVisualEffect *)effect {
  _effect = [effect copy];
  [self _apxRefreshEffect];
}
- (void)didMoveToWindow {
  [super didMoveToWindow];
  if (_effect) [self _apxRefreshEffect];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
  [super traitCollectionDidChange:previousTraitCollection];
  if (_effect) [self _apxRefreshEffect];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  // The material has the shape of the view.
  _shade.layer.cornerRadius = self.layer.cornerRadius;
  _shade.layer.cornerCurve = self.layer.cornerCurve;
  _shade.layer.maskedCorners = self.layer.maskedCorners;
}
@end
