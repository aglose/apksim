// Content configurations of table and collection cells, and the view that shows them.
#import "Controls_Private.h"
#include <objc/runtime.h>

// Whether the value of every property is the same.
BOOL apx_same_properties(NSObject *a, id b) {
  if (a == b) return YES;
  if (![b isMemberOfClass:[a class]]) return NO;
  for (Class c = [a class]; c && c != [NSObject class]; c = [c superclass]) {
    unsigned n = 0;
    objc_property_t *all = class_copyPropertyList(c, &n);
    BOOL same = YES;
    for (unsigned i = 0; i < n && same; i++) {
      NSString *key = @(property_getName(all[i]));
      id x = [a valueForKey:key], y = [b valueForKey:key];
      same = x == y || [x isEqual:y];
    }
    free(all);
    if (!same) return NO;
  }
  return YES;
}
BOOL apx_same_kind(id<UIContentConfiguration> a, id<UIContentConfiguration> b) {
  if ([(id)a class] != [(id)b class]) return NO;
  return ![(id)a respondsToSelector:@selector(_apxIsLike:)] || [(id)a _apxIsLike:b];
}
void apx_configure(UIView<UIContentView> *view, id<UIContentConfiguration> c) {
  if ([(id)c respondsToSelector:@selector(_apxPutInto:)]) [(id)c _apxPutInto:view];
  else view.configuration = c;
}

@implementation UIViewConfigurationState {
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
  UIViewConfigurationState *s = [[[self class] alloc] init];
  s.disabled = _disabled, s.highlighted = _highlighted, s.selected = _selected, s.focused = _focused;
  s.pinned = _pinned, s->_traits = _traits, s->_custom = [_custom mutableCopy];
  return s;
}
- (BOOL)isEqual:(id)other {
  if (self == other) return YES;
  if (![other isKindOfClass:[UIViewConfigurationState class]]) return NO;
  UIViewConfigurationState *s = other;
  return s.disabled == _disabled && s.highlighted == _highlighted && s.selected == _selected && s.focused == _focused &&
         s.pinned == _pinned && (s->_traits == _traits || [s.traitCollection isEqual:self.traitCollection]) &&
         (s->_custom == _custom || [s->_custom ?: @{} isEqual:_custom ?: @{}]);
}
- (NSUInteger)hash { return _disabled | _highlighted << 1 | _selected << 2 | _focused << 3; }
@end
@implementation UICellConfigurationState
- (id)copyWithZone:(NSZone *)zone {
  UICellConfigurationState *s = [super copyWithZone:zone];
  s.editing = _editing, s.expanded = _expanded, s.swiped = _swiped, s.reordering = _reordering;
  return s;
}
- (BOOL)isEqual:(id)other {
  if (![super isEqual:other]) return NO;
  if (![other isKindOfClass:[UICellConfigurationState class]]) return NO;
  UICellConfigurationState *s = other;
  return s.editing == _editing && s.expanded == _expanded && s.swiped == _swiped && s.reordering == _reordering;
}
@end

@implementation UIListContentTextProperties
- (BOOL)isEqual:(id)other { return apx_same_properties(self, other); }
- (NSUInteger)hash { return _font.hash; }
- (id)copyWithZone:(NSZone *)zone {
  UIListContentTextProperties *p = [[[self class] alloc] init];
  p.font = _font, p.color = _color, p.alignment = _alignment, p.lineBreakMode = _lineBreakMode;
  p.numberOfLines = _numberOfLines, p.adjustsFontSizeToFitWidth = _adjustsFontSizeToFitWidth;
  p.minimumScaleFactor = _minimumScaleFactor, p.transform = _transform;
  p.adjustsFontForContentSizeCategory = _adjustsFontForContentSizeCategory;
  p.showsExpansionTextWhenTruncated = _showsExpansionTextWhenTruncated;
  p.colorTransformer = _colorTransformer, p.allowsDefaultTighteningForTruncation = _allowsDefaultTighteningForTruncation;
  return p;
}
- (UIColor *)resolvedColor { return _colorTransformer ? _colorTransformer(_color) : _color; }
- (void)_apxApplyTo:(UILabel *)label text:(NSString *)text rich:(NSAttributedString *)rich {
  label.numberOfLines = _numberOfLines;
  label.lineBreakMode = _lineBreakMode;
  label.adjustsFontSizeToFitWidth = _adjustsFontSizeToFitWidth;
  label.minimumScaleFactor = _minimumScaleFactor;
  label.textAlignment = _alignment == UIListContentTextAlignmentCenter      ? NSTextAlignmentCenter
                        : _alignment == UIListContentTextAlignmentJustified ? NSTextAlignmentJustified
                                                                            : NSTextAlignmentNatural;
  if (_transform == UIListContentTextTransformUppercase) text = text.uppercaseString;
  else if (_transform == UIListContentTextTransformLowercase) text = text.lowercaseString;
  else if (_transform == UIListContentTextTransformCapitalized) text = text.capitalizedString;
  if (rich) label.attributedText = nil;
  label.font = _font;
  label.textColor = self.resolvedColor;
  if (rich) label.attributedText = rich;
  else label.text = text;
}
@end
@implementation UIListContentImageProperties
- (BOOL)isEqual:(id)other { return apx_same_properties(self, other); }
- (NSUInteger)hash { return _tintColor.hash; }
- (id)copyWithZone:(NSZone *)zone {
  UIListContentImageProperties *p = [[[self class] alloc] init];
  p.preferredSymbolConfiguration = _preferredSymbolConfiguration, p.tintColor = _tintColor;
  p.cornerRadius = _cornerRadius, p.maximumSize = _maximumSize, p.reservedLayoutSize = _reservedLayoutSize;
  p.tintColorTransformer = _tintColorTransformer;
  return p;
}
- (UIColor *)resolvedTintColorForTintColor:(UIColor *)tintColor {
  UIColor *color = _tintColor ?: tintColor;
  return _tintColorTransformer ? _tintColorTransformer(color) : color;
}
@end

@implementation UIListContentConfiguration
@synthesize text = _text, secondaryText = _secondaryText;
- (BOOL)isEqual:(id)other { return apx_same_properties(self, other); }
- (NSUInteger)hash { return self.text.hash ^ self.secondaryText.hash; }
static UIListContentConfiguration *make(double size, UIFontWeight weight, UIColor *color, double size2,
                                        UIColor *color2) {
  UIListContentConfiguration *c = [[UIListContentConfiguration alloc] init];
  c->_textProperties = [[UIListContentTextProperties alloc] init];
  c->_secondaryTextProperties = [[UIListContentTextProperties alloc] init];
  c->_imageProperties = [[UIListContentImageProperties alloc] init];
  c->_textProperties.font = [UIFont systemFontOfSize:size weight:weight];
  c->_textProperties.color = color;
  c->_secondaryTextProperties.font = [UIFont systemFontOfSize:size2];
  c->_secondaryTextProperties.color = color2;
  c->_directionalLayoutMargins = NSDirectionalEdgeInsetsMake(11, 0, 11, 8);
  c->_imageToTextPadding = 16;
  c->_textToSecondaryTextHorizontalPadding = 8;
  c->_textToSecondaryTextVerticalPadding = 3;
  for (UIListContentTextProperties *p in @[ c->_textProperties, c->_secondaryTextProperties ]) {
    p.lineBreakMode = NSLineBreakByTruncatingTail;
    p.adjustsFontForContentSizeCategory = YES;
  }
  return c;
}
+ (instancetype)cellConfiguration {
  return make(17, UIFontWeightRegular, UIColor.labelColor, 12, UIColor.labelColor);
}
+ (instancetype)subtitleCellConfiguration {
  return make(17, UIFontWeightRegular, UIColor.labelColor, 12, UIColor.labelColor);
}
+ (instancetype)valueCellConfiguration {
  UIListContentConfiguration *c = make(17, UIFontWeightRegular, UIColor.labelColor, 17, UIColor.secondaryLabelColor);
  c.prefersSideBySideTextAndSecondaryText = YES;
  return c;
}
+ (instancetype)plainHeaderConfiguration {
  UIListContentConfiguration *c = make(17, UIFontWeightSemibold, UIColor.labelColor, 12, UIColor.secondaryLabelColor);
  c.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(4, 0, 4, 8);
  return c;
}
+ (instancetype)plainFooterConfiguration {
  UIListContentConfiguration *c =
      make(17, UIFontWeightRegular, UIColor.secondaryLabelColor, 12, UIColor.secondaryLabelColor);
  c.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(4, 0, 4, 8);
  return c;
}
+ (instancetype)groupedHeaderConfiguration {
  UIListContentConfiguration *c =
      make(13, UIFontWeightRegular, UIColor.secondaryLabelColor, 13, UIColor.secondaryLabelColor);
  c.textProperties.transform = 1;
  c.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(17, 0, 5, 8);
  return c;
}
+ (instancetype)groupedFooterConfiguration {
  UIListContentConfiguration *c =
      make(13, UIFontWeightRegular, UIColor.secondaryLabelColor, 13, UIColor.secondaryLabelColor);
  c.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(8, 0, 11, 8);
  return c;
}
+ (instancetype)sidebarCellConfiguration { return [self cellConfiguration]; }
+ (instancetype)sidebarHeaderConfiguration { return [self plainHeaderConfiguration]; }
- (instancetype)init {
  if ((self = [super init])) {
    _directionalLayoutMargins = NSDirectionalEdgeInsetsMake(11, 0, 11, 8);
    _axesPreservingSuperviewLayoutMargins = UIAxisHorizontal;
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UIListContentConfiguration *c = [[[self class] alloc] init];
  c->_textProperties = [_textProperties copy], c->_secondaryTextProperties = [_secondaryTextProperties copy];
  c->_imageProperties = [_imageProperties copy];
  c->_image = _image, c->_text = _text, c->_secondaryText = _secondaryText;
  c->_attributedText = _attributedText, c->_secondaryAttributedText = _secondaryAttributedText;
  c->_directionalLayoutMargins = _directionalLayoutMargins;
  c->_axesPreservingSuperviewLayoutMargins = _axesPreservingSuperviewLayoutMargins;
  c->_prefersSideBySideTextAndSecondaryText = _prefersSideBySideTextAndSecondaryText;
  c->_imageToTextPadding = _imageToTextPadding;
  c->_textToSecondaryTextHorizontalPadding = _textToSecondaryTextHorizontalPadding;
  c->_textToSecondaryTextVerticalPadding = _textToSecondaryTextVerticalPadding;
  return c;
}
- (void)setText:(NSString *)text {
  _text = [text copy];
  _attributedText = nil;
}
- (NSString *)text { return _text ?: _attributedText.string; }
- (void)setAttributedText:(NSAttributedString *)text {
  _attributedText = [text copy];
  _text = nil;
}
- (void)setSecondaryText:(NSString *)text {
  _secondaryText = [text copy];
  _secondaryAttributedText = nil;
}
- (NSString *)secondaryText { return _secondaryText ?: _secondaryAttributedText.string; }
- (void)setSecondaryAttributedText:(NSAttributedString *)text {
  _secondaryAttributedText = [text copy];
  _secondaryText = nil;
}
- (__kindof UIView<UIContentView> *)makeContentView {
  return [[UIListContentView alloc] initWithConfiguration:self];
}
- (instancetype)updatedConfigurationForState:(id<UIConfigurationState>)state {
  UIListContentConfiguration *c = [self copy];
  if ([(id)state isKindOfClass:[UIViewConfigurationState class]] && ((UIViewConfigurationState *)state).disabled)
    c.textProperties.color = c.secondaryTextProperties.color = UIColor.tertiaryLabelColor;
  return c;
}
@end

@implementation UIListContentView {
  UILabel *_first, *_second;
  UIImageView *_picture;
}
- (instancetype)initWithConfiguration:(UIListContentConfiguration *)configuration {
  if ((self = [super initWithFrame:CGRectZero])) {
    self.preservesSuperviewLayoutMargins = YES;
    self.configuration = configuration;
  }
  return self;
}
- (UILabel *)_apxLabel:(UILabel *)label shown:(BOOL)shown {
  if (!label && shown) [self addSubview:label = [[UILabel alloc] initWithFrame:CGRectZero]];
  label.hidden = !shown;
  return label;
}
- (void)setConfiguration:(UIListContentConfiguration *)c {
  if (c && ![c isKindOfClass:[UIListContentConfiguration class]])
    [NSException raise:NSInvalidArgumentException
                format:@"Unsupported configuration for UIListContentView: %@", c];
  _configuration = c = [c copy];
  _first = [self _apxLabel:_first shown:c.text.length > 0];
  _second = [self _apxLabel:_second shown:c.secondaryText.length > 0];
  [c.textProperties _apxApplyTo:_first text:c.text rich:c.attributedText];
  [c.secondaryTextProperties _apxApplyTo:_second text:c.secondaryText rich:c.secondaryAttributedText];
  if (c.image && !_picture) {
    _picture = [[UIImageView alloc] initWithFrame:CGRectZero];
    _picture.contentMode = UIViewContentModeScaleAspectFit;
    _picture.clipsToBounds = YES;
    [self addSubview:_picture];
  }
  _picture.hidden = !c.image;
  _picture.image = c.image;
  _picture.layer.cornerRadius = c.imageProperties.cornerRadius;
  _picture.tintColor = c.imageProperties.tintColorTransformer
                           ? [c.imageProperties resolvedTintColorForTintColor:self.tintColor]
                           : c.imageProperties.tintColor;  // nil too: the view may be another row's, used again
  [self invalidateIntrinsicContentSize];
  [self setNeedsLayout];
}
- (CGSize)_apxPictureSize {
  CGSize s = _configuration.image.size, most = _configuration.imageProperties.maximumSize;
  if (s.width <= 0 || s.height <= 0) return CGSizeZero;
  double k = 1;
  if (most.width > 0) k = MIN(k, most.width / s.width);
  if (most.height > 0) k = MIN(k, most.height / s.height);
  return CGSizeMake(s.width * k, s.height * k);
}
// What the longest text needs for each of its lines not to be broken.
- (double)_apxTextWidth {
  UIListContentConfiguration *c = _configuration;
  NSDirectionalEdgeInsets m = c.directionalLayoutMargins, own = self.directionalLayoutMargins;
  if (c.axesPreservingSuperviewLayoutMargins & UIAxisHorizontal) m.leading = MAX(m.leading, own.leading), m.trailing = MAX(m.trailing, own.trailing);
  double text = 0;
  for (UILabel *l in @[_first ?: NSNull.null, _second ?: NSNull.null])
    if ((id)l != NSNull.null && !l.hidden) text = MAX(text, [l sizeThatFits:CGSizeMake(1e6, 0)].width);
  double picture = c.image ? MAX([self _apxPictureSize].width, c.imageProperties.reservedLayoutSize.width) + c.imageToTextPadding : 0;
  return apx_ceil(m.leading + picture + text + m.trailing);
}
// Places everything for a width and answers the height. The sides follow the cell's layout margins where those are
// larger, unless the configuration says that they are not to.
- (double)_apxPlace:(double)width height:(double)height move:(BOOL)move {
  UIListContentConfiguration *c = _configuration;
  NSDirectionalEdgeInsets m = c.directionalLayoutMargins, own = self.directionalLayoutMargins;
  UIAxis keeps = c.axesPreservingSuperviewLayoutMargins;
  if (keeps & UIAxisHorizontal) m.leading = MAX(m.leading, own.leading), m.trailing = MAX(m.trailing, own.trailing);
  if (keeps & UIAxisVertical) m.top = MAX(m.top, own.top), m.bottom = MAX(m.bottom, own.bottom);
  double left = m.leading, right = m.trailing, x = left;
  CGSize picture = [self _apxPictureSize];
  double room = MAX(picture.width, c.imageProperties.reservedLayoutSize.width);
  if (c.image) x += MAX(room, 0) + c.imageToTextPadding;
  double w = MAX(0, width - x - right);
  BOOL one = _first && !_first.hidden, two = _second && !_second.hidden;
  CGSize a = one ? [_first sizeThatFits:CGSizeMake(w, 0)] : CGSizeZero;
  CGSize b = two ? [_second sizeThatFits:CGSizeMake(w, 0)] : CGSizeZero;
  double gap = c.textToSecondaryTextHorizontalPadding, vertical = one && two ? c.textToSecondaryTextVerticalPadding : 0;
  BOOL beside = c.prefersSideBySideTextAndSecondaryText && one && two && a.width + gap + b.width <= w;
  double text = beside ? MAX(a.height, b.height) : a.height + b.height + vertical;
  double need = MAX(text, MAX(picture.height, c.imageProperties.reservedLayoutSize.height)) + m.top + m.bottom;
  if (!move) return need;
  double middle = m.top + (height - m.top - m.bottom) / 2, y = middle - text / 2;
  BOOL rtl = apx_right_to_left(self);
  CGRect (^at)(double, double, double, double) = ^(double fx, double fy, double fw, double fh) {
    return CGRectMake(rtl ? width - fx - fw : fx, apx_pixel(fy), fw, fh);
  };
  _picture.frame = at(left + (room - picture.width) / 2, middle - picture.height / 2, picture.width, picture.height);
  if (beside) {
    _first.frame = at(x, middle - a.height / 2, MIN(a.width, w), a.height);
    _second.frame = at(x + w - b.width, middle - b.height / 2, b.width, b.height);
  } else {
    _first.frame = at(x, y, w, a.height);
    _second.frame = at(x, y + a.height + vertical, w, b.height);
  }
  return need;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGSize s = self.bounds.size;
  [self _apxPlace:s.width height:s.height move:YES];
}
- (CGSize)_apxSizeForWidth:(CGFloat)width {
  double wide = width > 0 ? width : 1e6;
  return CGSizeMake(UIViewNoIntrinsicMetric, apx_ceil([self _apxPlace:wide height:0 move:NO]));
}
- (BOOL)_apxSizeDependsOnWidth { return YES; }
- (CGSize)intrinsicContentSize { return [self _apxSizeForWidth:0]; }
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeMake(size.width, [self _apxSizeForWidth:size.width].height); }
@end
