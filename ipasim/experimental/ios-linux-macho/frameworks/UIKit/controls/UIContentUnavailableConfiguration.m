// What a screen shows in place of content that is not there: an image, two texts and two buttons, one below the other.
#import "Controls_Private.h"
#import <UIKit/UIContentUnavailableConfiguration.h>
#include <objc/runtime.h>

@interface UIContentUnavailableConfiguration ()
- (BOOL)_apxLoading;
@end

@implementation UIContentUnavailableTextProperties
- (BOOL)isEqual:(id)other { return apx_same_properties(self, other); }
- (NSUInteger)hash { return _font.hash; }
- (id)copyWithZone:(NSZone *)zone {
  UIContentUnavailableTextProperties *p = [[[self class] alloc] init];
  p.font = _font, p.color = _color, p.lineBreakMode = _lineBreakMode, p.numberOfLines = _numberOfLines;
  p.adjustsFontSizeToFitWidth = _adjustsFontSizeToFitWidth, p.minimumScaleFactor = _minimumScaleFactor;
  p.allowsDefaultTighteningForTruncation = _allowsDefaultTighteningForTruncation;
  return p;
}
@end
@implementation UIContentUnavailableImageProperties
- (BOOL)isEqual:(id)other { return apx_same_properties(self, other); }
- (NSUInteger)hash { return _tintColor.hash; }
- (id)copyWithZone:(NSZone *)zone {
  UIContentUnavailableImageProperties *p = [[[self class] alloc] init];
  p.preferredSymbolConfiguration = _preferredSymbolConfiguration, p.tintColor = _tintColor, p.cornerRadius = _cornerRadius;
  p.maximumSize = _maximumSize, p.accessibilityIgnoresInvertColors = _accessibilityIgnoresInvertColors;
  return p;
}
@end
@implementation UIContentUnavailableButtonProperties
- (instancetype)init {
  if ((self = [super init])) _enabled = YES;
  return self;
}
- (BOOL)isEqual:(id)other { return apx_same_properties(self, other); }
- (NSUInteger)hash { return _enabled; }
- (id)copyWithZone:(NSZone *)zone {
  UIContentUnavailableButtonProperties *p = [[[self class] alloc] init];
  p.primaryAction = _primaryAction, p.menu = _menu, p.enabled = _enabled;
  return p;
}
@end

@implementation UIContentUnavailableConfigurationState {
  UITraitCollection *_traits;
  NSMutableDictionary<UIConfigurationStateCustomKey, id> *_custom;
}
- (instancetype)initWithTraitCollection:(UITraitCollection *)traits {
  if ((self = [self init])) _traits = traits;
  return self;
}
- (UITraitCollection *)traitCollection { return _traits ?: UITraitCollection.currentTraitCollection; }
- (void)setTraitCollection:(UITraitCollection *)traits { _traits = traits; }
- (id)customStateForKey:(UIConfigurationStateCustomKey)key { return _custom[key]; }
- (void)setCustomState:(id)state forKey:(UIConfigurationStateCustomKey)key {
  if (!_custom) _custom = [NSMutableDictionary dictionary];
  _custom[key] = state;
}
- (id)copyWithZone:(NSZone *)zone {
  UIContentUnavailableConfigurationState *s = [[[self class] alloc] init];
  s.searchText = _searchText, s->_traits = _traits, s->_custom = [_custom mutableCopy];
  return s;
}
- (BOOL)isEqual:(id)other {
  if (self == other) return YES;
  if (![other isKindOfClass:[UIContentUnavailableConfigurationState class]]) return NO;
  UIContentUnavailableConfigurationState *s = other;
  return (s.searchText == _searchText || [s.searchText isEqual:_searchText]) && [s.traitCollection isEqual:self.traitCollection] &&
         [s->_custom ?: @{} isEqual:_custom ?: @{}];
}
- (NSUInteger)hash { return _searchText.hash; }
@end

@implementation UIContentUnavailableConfiguration {
  BOOL _loading, _searching;
}
@synthesize text = _text, secondaryText = _secondaryText;
- (BOOL)isEqual:(id)other {
  return apx_same_properties(self, other) && ((UIContentUnavailableConfiguration *)other)->_loading == _loading &&
         ((UIContentUnavailableConfiguration *)other)->_searching == _searching;
}
- (NSUInteger)hash { return self.text.hash ^ self.secondaryText.hash; }
static UIContentUnavailableTextProperties *text(double size, UIFontWeight weight, UIColor *color) {
  UIContentUnavailableTextProperties *p = [[UIContentUnavailableTextProperties alloc] init];
  p.font = [UIFont systemFontOfSize:size weight:weight];
  p.color = color;
  p.lineBreakMode = NSLineBreakByWordWrapping;
  return p;
}
- (instancetype)init {
  if ((self = [super init])) {
    _imageProperties = [[UIContentUnavailableImageProperties alloc] init];
    _imageProperties.tintColor = UIColor.secondaryLabelColor;
    _imageProperties.preferredSymbolConfiguration = [UIImageSymbolConfiguration configurationWithPointSize:48];
    _textProperties = text(22, UIFontWeightBold, UIColor.labelColor);
    _secondaryTextProperties = text(15, UIFontWeightRegular, UIColor.secondaryLabelColor);
    _button = [UIButtonConfiguration plainButtonConfiguration], _secondaryButton = [UIButtonConfiguration plainButtonConfiguration];
    _buttonProperties = [[UIContentUnavailableButtonProperties alloc] init];
    _secondaryButtonProperties = [[UIContentUnavailableButtonProperties alloc] init];
    _directionalLayoutMargins = NSDirectionalEdgeInsetsMake(16, 16, 16, 16);
    _axesPreservingSuperviewLayoutMargins = UIAxisBoth;
    _imageToTextPadding = 16, _textToSecondaryTextPadding = 8, _textToButtonPadding = 16, _buttonToSecondaryButtonPadding = 8;
    _background = [UIBackgroundConfiguration clearConfiguration];
  }
  return self;
}
+ (instancetype)emptyConfiguration { return [[self alloc] init]; }
+ (instancetype)loadingConfiguration {
  UIContentUnavailableConfiguration *c = [[self alloc] init];
  c->_loading = YES;
  c.text = @"Loading…";
  c.textProperties.font = [UIFont systemFontOfSize:15];
  c.textProperties.color = UIColor.secondaryLabelColor;
  return c;
}
+ (instancetype)searchConfiguration {
  UIContentUnavailableConfiguration *c = [[self alloc] init];
  c->_searching = YES;
  c.image = [UIImage systemImageNamed:@"magnifyingglass"];
  c.text = @"No Results";
  c.secondaryText = @"Check the spelling or try a new search.";
  return c;
}
- (id)copyWithZone:(NSZone *)zone {
  UIContentUnavailableConfiguration *c = [[[self class] alloc] init];
  c->_loading = _loading, c->_searching = _searching;
  c->_image = _image, c->_text = _text, c->_secondaryText = _secondaryText;
  c->_attributedText = _attributedText, c->_secondaryAttributedText = _secondaryAttributedText;
  c->_imageProperties = [_imageProperties copy], c->_textProperties = [_textProperties copy];
  c->_secondaryTextProperties = [_secondaryTextProperties copy];
  c->_button = [_button copy], c->_secondaryButton = [_secondaryButton copy];
  c->_buttonProperties = [_buttonProperties copy], c->_secondaryButtonProperties = [_secondaryButtonProperties copy];
  c->_alignment = _alignment, c->_axesPreservingSuperviewLayoutMargins = _axesPreservingSuperviewLayoutMargins;
  c->_directionalLayoutMargins = _directionalLayoutMargins, c->_imageToTextPadding = _imageToTextPadding;
  c->_textToSecondaryTextPadding = _textToSecondaryTextPadding, c->_textToButtonPadding = _textToButtonPadding;
  c->_buttonToSecondaryButtonPadding = _buttonToSecondaryButtonPadding, c->_background = [_background copy];
  return c;
}
- (void)setText:(NSString *)text { _text = [text copy], _attributedText = nil; }
- (NSString *)text { return _text ?: _attributedText.string; }
- (void)setAttributedText:(NSAttributedString *)text { _attributedText = [text copy], _text = nil; }
- (void)setSecondaryText:(NSString *)text { _secondaryText = [text copy], _secondaryAttributedText = nil; }
- (NSString *)secondaryText { return _secondaryText ?: _secondaryAttributedText.string; }
- (void)setSecondaryAttributedText:(NSAttributedString *)text { _secondaryAttributedText = [text copy], _secondaryText = nil; }
- (BOOL)_apxLoading { return _loading; }
- (__kindof UIView<UIContentView> *)makeContentView { return [[UIContentUnavailableView alloc] initWithConfiguration:self]; }
- (instancetype)updatedConfigurationForState:(id<UIConfigurationState>)state {
  UIContentUnavailableConfiguration *c = [self copy];
  if (_searching && [(id)state isKindOfClass:[UIContentUnavailableConfigurationState class]]) {
    NSString *sought = ((UIContentUnavailableConfigurationState *)state).searchText;
    if (sought.length) c.text = [NSString stringWithFormat:@"No Results for “%@”", sought];
  }
  return c;
}
@end

@implementation UIContentUnavailableView {
  UIScrollView *_scroll;
  UIStackView *_stack;
  UIView *_fill;
}
- (instancetype)initWithConfiguration:(UIContentUnavailableConfiguration *)configuration {
  if ((self = [super initWithFrame:CGRectZero])) {
    self.preservesSuperviewLayoutMargins = YES;
    _scroll = [[UIScrollView alloc] initWithFrame:CGRectZero];
    _scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    _scrollEnabled = YES;
    [self addSubview:_scroll];
    self.configuration = configuration;
  }
  return self;
}
- (void)setScrollEnabled:(BOOL)on { _scrollEnabled = on, [self setNeedsLayout]; }
static UILabel *label(NSString *text, NSAttributedString *rich, UIContentUnavailableTextProperties *p, NSTextAlignment alignment) {
  if (!text.length) return nil;
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
  l.font = p.font, l.textColor = p.color, l.textAlignment = alignment, l.numberOfLines = p.numberOfLines;
  l.lineBreakMode = p.lineBreakMode, l.adjustsFontSizeToFitWidth = p.adjustsFontSizeToFitWidth;
  l.minimumScaleFactor = p.minimumScaleFactor;
  if (rich) l.attributedText = rich;
  else l.text = text;
  return l;
}
static UIButton *button(UIButtonConfiguration *c, UIContentUnavailableButtonProperties *p) {
  if (!c.title.length && !c.attributedTitle.length && !c.image) return nil;
  UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:p.primaryAction];
  b.enabled = p.enabled;
  if (p.menu) b.menu = p.menu, b.showsMenuAsPrimaryAction = p.primaryAction == nil;
  return b;
}
- (void)setConfiguration:(UIContentUnavailableConfiguration *)c {
  if (c && ![c isKindOfClass:[UIContentUnavailableConfiguration class]])
    [NSException raise:NSInvalidArgumentException format:@"Unsupported configuration for UIContentUnavailableView: %@", c];
  _configuration = c = [c copy];
  [_stack removeFromSuperview], [_fill removeFromSuperview];
  _stack = [[UIStackView alloc] initWithFrame:CGRectZero];
  _stack.axis = UILayoutConstraintAxisVertical;
  BOOL natural = c.alignment == UIContentUnavailableAlignmentNatural;
  _stack.alignment = natural ? UIStackViewAlignmentLeading : UIStackViewAlignmentCenter;
  NSTextAlignment alignment = natural ? NSTextAlignmentNatural : NSTextAlignmentCenter;
  void (^add)(UIView *, double) = ^(UIView *v, double after) {
    if (!v) return;
    [self->_stack addArrangedSubview:v];
    [self->_stack setCustomSpacing:after afterView:v];
  };
  if (c._apxLoading) {
    UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    [spinner startAnimating];
    add(spinner, c.imageToTextPadding / 2);
  } else if (c.image) {
    UIImage *image = c.image;
    UIContentUnavailableImageProperties *p = c.imageProperties;
    if (p.preferredSymbolConfiguration && image.symbolImage) image = [image imageByApplyingSymbolConfiguration:p.preferredSymbolConfiguration] ?: image;
    UIImageView *v = [[UIImageView alloc] initWithImage:image];
    v.tintColor = p.tintColor, v.layer.cornerRadius = p.cornerRadius, v.clipsToBounds = YES;
    v.contentMode = UIViewContentModeScaleAspectFit;
    if (p.maximumSize.width > 0) [v.widthAnchor constraintLessThanOrEqualToConstant:p.maximumSize.width].active = YES;
    if (p.maximumSize.height > 0) [v.heightAnchor constraintLessThanOrEqualToConstant:p.maximumSize.height].active = YES;
    add(v, c.imageToTextPadding);
  }
  UILabel *first = label(c.text, c.attributedText, c.textProperties, alignment);
  UILabel *second = label(c.secondaryText, c.secondaryAttributedText, c.secondaryTextProperties, alignment);
  add(first, second ? c.textToSecondaryTextPadding : c.textToButtonPadding);
  add(second, c.textToButtonPadding);
  add(button(c.button, c.buttonProperties), c.buttonToSecondaryButtonPadding);
  add(button(c.secondaryButton, c.secondaryButtonProperties), 0);
  _fill = nil;
  UIBackgroundConfiguration *behind = c.background;
  if (behind.backgroundColor || behind.customView || behind.image || behind.visualEffect) {
    _fill = [[UIView alloc] initWithFrame:self.bounds];
    apx_fill_background(_fill, behind, behind.backgroundColor);
    _fill.layer.cornerRadius = c.background.cornerRadius;
    [self insertSubview:_fill atIndex:0];
  }
  [_scroll addSubview:_stack];
  [self invalidateIntrinsicContentSize];
  [self setNeedsLayout];
}
- (UIEdgeInsets)_apxMargins {
  NSDirectionalEdgeInsets m = _configuration.directionalLayoutMargins, own = self.directionalLayoutMargins;
  UIAxis keeps = _configuration.axesPreservingSuperviewLayoutMargins;
  if (keeps & UIAxisHorizontal) m.leading = MAX(m.leading, own.leading), m.trailing = MAX(m.trailing, own.trailing);
  if (keeps & UIAxisVertical) m.top = MAX(m.top, own.top), m.bottom = MAX(m.bottom, own.bottom);
  BOOL rtl = apx_right_to_left(self);
  return UIEdgeInsetsMake(m.top, rtl ? m.trailing : m.leading, m.bottom, rtl ? m.leading : m.trailing);
}
- (CGSize)_apxStackSize:(double)width {
  return [_stack systemLayoutSizeFittingSize:CGSizeMake(width, 0) withHorizontalFittingPriority:UILayoutPriorityRequired
                       verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize all = self.bounds.size;
  _fill.frame = _scroll.frame = self.bounds;
  UIEdgeInsets m = [self _apxMargins];
  double width = MAX(0, all.width - m.left - m.right), height = apx_ceil([self _apxStackSize:width].height), room = all.height - m.top - m.bottom;
  _stack.frame = CGRectMake(m.left, apx_pixel(m.top + MAX(0, (room - height) / 2)), width, height);
  _scroll.contentSize = CGSizeMake(all.width, MAX(all.height, height + m.top + m.bottom));
  _scroll.scrollEnabled = _scrollEnabled && height > room;
}
- (CGSize)sizeThatFits:(CGSize)size {
  UIEdgeInsets m = [self _apxMargins];
  double width = size.width > 0 ? size.width : 320;
  return CGSizeMake(width, apx_ceil([self _apxStackSize:MAX(0, width - m.left - m.right)].height + m.top + m.bottom));
}
@end

@implementation UIViewController (UIContentUnavailableConfiguration)
static char configuration_key, view_key, waiting_key;
- (id<UIContentConfiguration>)contentUnavailableConfiguration { return objc_getAssociatedObject(self, &configuration_key); }
- (void)setContentUnavailableConfiguration:(id<UIContentConfiguration>)c {
  id<UIContentConfiguration> old = self.contentUnavailableConfiguration;
  c = [[(id)c copy] updatedConfigurationForState:self.contentUnavailableConfigurationState];
  objc_setAssociatedObject(self, &configuration_key, c, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  UIView<UIContentView> *view = objc_getAssociatedObject(self, &view_key);
  if (c && view && old && apx_same_kind(c, old)) return apx_configure(view, c);
  [view removeFromSuperview];
  view = c ? [c makeContentView] : nil;
  objc_setAssociatedObject(self, &view_key, view, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  if (!view) return;
  // Over the visible part of the view: the frame layout guide of one that scrolls.
  UIView *own = self.view;
  view.translatesAutoresizingMaskIntoConstraints = NO;
  [own addSubview:view];
  UILayoutGuide *sides = [own isKindOfClass:[UIScrollView class]] ? ((UIScrollView *)own).frameLayoutGuide : own.safeAreaLayoutGuide;
  [NSLayoutConstraint activateConstraints:@[
    [view.leadingAnchor constraintEqualToAnchor:sides.leadingAnchor], [view.trailingAnchor constraintEqualToAnchor:sides.trailingAnchor],
    [view.topAnchor constraintEqualToAnchor:own.safeAreaLayoutGuide.topAnchor],
    [view.bottomAnchor constraintEqualToAnchor:own.safeAreaLayoutGuide.bottomAnchor],
  ]];
}
- (UIContentUnavailableConfigurationState *)contentUnavailableConfigurationState {
  UIContentUnavailableConfigurationState *s = [[UIContentUnavailableConfigurationState alloc] initWithTraitCollection:self.traitCollection];
  s.searchText = self.navigationItem.searchController.searchBar.text;
  return s;
}
- (void)setNeedsUpdateContentUnavailableConfiguration {
  if (objc_getAssociatedObject(self, &waiting_key)) return;
  objc_setAssociatedObject(self, &waiting_key, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  dispatch_async(dispatch_get_main_queue(), ^{
    objc_setAssociatedObject(self, &waiting_key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self updateContentUnavailableConfigurationUsingState:self.contentUnavailableConfigurationState];
  });
}
- (void)updateContentUnavailableConfigurationUsingState:(UIContentUnavailableConfigurationState *)state {}
@end
