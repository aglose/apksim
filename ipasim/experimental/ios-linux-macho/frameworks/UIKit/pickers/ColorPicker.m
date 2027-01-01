// UIColorWell and UIColorPickerViewController: a grid of colors, and a slider for each part of the chosen one. The pages Spectrum and Sliders
// and the eyedropper of iOS are not here.
#import "Pickers_Private.h"
#import <UIKit/UIKit.h>

static const int kColumns = 12, kRows = 10;
/// The first row is gray, the others go from dark to light in one hue a column.
static UIColor *swatch(int row, int column) {
  if (!row) return [UIColor colorWithWhite:1 - column / (CGFloat)(kColumns - 1) alpha:1];
  CGFloat hue = fmod(0.55 + column / (CGFloat)kColumns, 1), f = (row - 1) / (CGFloat)(kRows - 2);
  return [UIColor colorWithHue:hue saturation:f < 0.5 ? 1 : 1 - (f - 0.5) * 1.7 brightness:f < 0.5 ? 0.3 + f * 1.4 : 1 alpha:1];
}

@interface ApxColorGrid : UIControl
@property(nonatomic, strong) UIColor *chosen;
@end
@implementation ApxColorGrid
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel { return @"Color grid"; }
- (void)drawRect:(CGRect)r {
  CGFloat w = self.bounds.size.width / kColumns, h = self.bounds.size.height / kRows;
  for (int y = 0; y < kRows; y++)
    for (int x = 0; x < kColumns; x++) {
      [swatch(y, x) setFill];
      UIRectFill(CGRectMake(x * w, y * h, w + 0.5, h + 0.5));
    }
}
- (BOOL)take:(UITouch *)t {
  CGPoint p = [t locationInView:self];
  int x = p.x * kColumns / self.bounds.size.width, y = p.y * kRows / self.bounds.size.height;
  if (p.x < 0 || p.y < 0 || x >= kColumns || y >= kRows) return YES;
  self.chosen = swatch(y, x);
  [self sendActionsForControlEvents:UIControlEventValueChanged];
  return YES;
}
- (BOOL)beginTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e { return [self take:t]; }
- (BOOL)continueTrackingWithTouch:(UITouch *)t withEvent:(UIEvent *)e { return [self take:t]; }
@end

@implementation UIColorPickerViewController {
  ApxColorGrid *_grid;
  NSArray<UISlider *> *_sliders;
  UIView *_shown;
}
- (void)_apxSetUp {
  _selectedColor = UIColor.blackColor;
  _supportsAlpha = YES;
  if (!self.title) self.title = @"Colors";
}
- (instancetype)init {
  if ((self = [super initWithNibName:nil bundle:nil])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) [self _apxSetUp];
  return self;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UIView *v = self.view;
  v.backgroundColor = UIColor.systemBackgroundColor;
  UILabel *title = [UILabel new];
  title.text = self.title;
  title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
  UIButton *close = [UIButton buttonWithType:UIButtonTypeClose];
  close.accessibilityLabel = @"Close";
  [close addTarget:self action:@selector(_apxFinish) forControlEvents:UIControlEventTouchUpInside];
  _grid = [ApxColorGrid new];
  _grid.layer.cornerRadius = 8;
  _grid.clipsToBounds = YES;
  [_grid addTarget:self action:@selector(_apxPicked) forControlEvents:UIControlEventValueChanged];
  _shown = [UIView new];
  _shown.layer.cornerRadius = 8;
  NSMutableArray *rows = [NSMutableArray arrayWithObjects:_grid, nil], *sliders = [NSMutableArray new];
  for (NSString *name in @[ @"Red", @"Green", @"Blue", @"Opacity" ]) {
    UISlider *s = [UISlider new];
    s.accessibilityLabel = name;
    [s addTarget:self action:@selector(_apxSlid:) forControlEvents:UIControlEventValueChanged];
    [s addTarget:self action:@selector(_apxReleased) forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside];
    UILabel *l = [UILabel new];
    l.text = name;
    l.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ l, s ]];
    row.spacing = 12;
    [l.widthAnchor constraintEqualToConstant:60].active = YES;
    row.hidden = sliders.count == 3 && !_supportsAlpha;
    [sliders addObject:s];
    [rows addObject:row];
  }
  _sliders = sliders;
  [rows addObject:_shown];
  UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:rows];
  all.axis = UILayoutConstraintAxisVertical;
  all.spacing = 14;
  for (UIView *s in @[ title, close, all ]) {
    s.translatesAutoresizingMaskIntoConstraints = NO;
    [v addSubview:s];
  }
  UILayoutGuide *g = v.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [title.topAnchor constraintEqualToAnchor:g.topAnchor constant:16], [title.centerXAnchor constraintEqualToAnchor:g.centerXAnchor],
    [close.centerYAnchor constraintEqualToAnchor:title.centerYAnchor], [close.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
    [all.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:16], [all.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
    [all.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
    [_grid.heightAnchor constraintEqualToAnchor:_grid.widthAnchor multiplier:kRows / (CGFloat)kColumns],
    [_shown.heightAnchor constraintEqualToConstant:44],
  ]];
  [self _apxShow];
}
- (void)_apxShow {
  CGFloat c[4] = {0, 0, 0, 1};
  [_selectedColor getRed:c green:c + 1 blue:c + 2 alpha:c + 3];
  for (int i = 0; i < 4 && _sliders; i++) _sliders[i].value = c[i];
  _shown.backgroundColor = _selectedColor;
}
- (void)setSelectedColor:(UIColor *)color {
  _selectedColor = color ?: UIColor.blackColor;
  [self _apxShow];
}
- (void)setSupportsAlpha:(BOOL)on {
  _supportsAlpha = on;
  _sliders.lastObject.superview.hidden = !on;
}
- (void)_apxTell:(BOOL)continuously {
  id<UIColorPickerViewControllerDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(colorPickerViewController:didSelectColor:continuously:)])
    [d colorPickerViewController:self didSelectColor:_selectedColor continuously:continuously];
  else if ([d respondsToSelector:@selector(colorPickerViewControllerDidSelectColor:)]) [d colorPickerViewControllerDidSelectColor:self];
}
- (void)_apxPicked {
  self.selectedColor = [_grid.chosen colorWithAlphaComponent:_supportsAlpha ? _sliders[3].value : 1];
  [self _apxTell:NO];
}
- (void)_apxSlid:(UISlider *)s {
  _selectedColor = [UIColor colorWithRed:_sliders[0].value green:_sliders[1].value blue:_sliders[2].value alpha:_supportsAlpha ? _sliders[3].value : 1];
  _shown.backgroundColor = _selectedColor;
  [self _apxTell:YES];
}
- (void)_apxReleased { [self _apxTell:NO]; }
- (void)_apxFinish { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)viewDidDisappear:(BOOL)animated {
  [super viewDidDisappear:animated];
  if ([_delegate respondsToSelector:@selector(colorPickerViewControllerDidFinish:)]) [_delegate colorPickerViewControllerDidFinish:self];
}
@end

@interface UIColorWell () <UIColorPickerViewControllerDelegate>
@end
@implementation UIColorWell {
  UIView *_fill;
  CAGradientLayer *_ring;
}
- (void)_apxSetUp {
  _supportsAlpha = YES;
  _ring = [CAGradientLayer layer];
  _ring.type = kCAGradientLayerConic;
  _ring.startPoint = CGPointMake(0.5, 0.5);
  _ring.endPoint = CGPointMake(0.5, 0);
  NSMutableArray *colors = [NSMutableArray new];
  for (int i = 0; i <= 6; i++) [colors addObject:(id)[UIColor colorWithHue:i / 6.0 saturation:0.9 brightness:1 alpha:1].CGColor];
  _ring.colors = colors;
  [self.layer addSublayer:_ring];
  _fill = [UIView new];
  _fill.userInteractionEnabled = NO;
  _fill.layer.borderWidth = 2.5;
  [self addSubview:_fill];
  [self addTarget:self action:@selector(_apxOpen) forControlEvents:UIControlEventTouchUpInside];
}
- (instancetype)initWithFrame:(CGRect)f {
  if ((self = [super initWithFrame:f])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) [self _apxSetUp];
  return self;
}
- (CGSize)intrinsicContentSize { return CGSizeMake(28, 28); }
- (CGSize)sizeThatFits:(CGSize)s { return CGSizeMake(28, 28); }
- (void)layoutSubviews {
  [super layoutSubviews];
  CGFloat d = MIN(self.bounds.size.width, self.bounds.size.height);
  CGRect r = CGRectMake((self.bounds.size.width - d) / 2, (self.bounds.size.height - d) / 2, d, d);
  _ring.frame = r;
  _ring.cornerRadius = d / 2;
  _fill.frame = CGRectInset(r, 3, 3);
  _fill.layer.cornerRadius = d / 2 - 3;
  _fill.backgroundColor = _selectedColor ?: UIColor.systemBackgroundColor;
  _fill.layer.borderColor = UIColor.systemBackgroundColor.CGColor;
}
- (void)setSelectedColor:(UIColor *)color {
  _selectedColor = color;
  [self setNeedsLayout];
}
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel { return super.accessibilityLabel ?: _title ?: @"Color well"; }
- (UIAccessibilityTraits)accessibilityTraits { return UIAccessibilityTraitButton | (self.enabled ? 0 : UIAccessibilityTraitNotEnabled); }
- (void)setEnabled:(BOOL)on {
  [super setEnabled:on];
  self.alpha = on ? 1 : 0.5;
}
- (BOOL)_apxActsOnTap { return YES; }
- (void)_apxOpen {
  UIViewController *top = self.window.rootViewController;
  while (top.presentedViewController) top = top.presentedViewController;
  UIColorPickerViewController *p = [UIColorPickerViewController new];
  if (_title) p.title = _title;
  p.supportsAlpha = _supportsAlpha;
  if (_selectedColor) p.selectedColor = _selectedColor;
  p.delegate = self;
  [top presentViewController:p animated:YES completion:nil];
}
- (void)colorPickerViewController:(UIColorPickerViewController *)p didSelectColor:(UIColor *)color continuously:(BOOL)continuously {
  self.selectedColor = color;
  [self sendActionsForControlEvents:UIControlEventValueChanged];
}
@end
