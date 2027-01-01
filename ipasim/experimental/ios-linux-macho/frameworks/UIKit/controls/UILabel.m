#import "Controls_Private.h"
#import "UIKit/gfx/UIFont_Private.h"

@implementation UILabel {
  NSAttributedString *_rich;      // what was set through attributedText
  NSAttributedString *_shown;     // with the label's own attributes filled in
  ApxTextLayout *_drawn;          // laid out for the last size
}
@synthesize text = _text, font = _font, textColor = _textColor;

- (void)_apxSetUp {
  self.userInteractionEnabled = NO;
  self.opaque = NO;
  self.contentMode = UIViewContentModeRedraw;
  _numberOfLines = 1;
  _enabled = YES;
  _lineBreakMode = NSLineBreakByTruncatingTail;
  _textAlignment = NSTextAlignmentNatural;
  _shadowOffset = CGSizeMake(0, -1);
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    self.userInteractionEnabled = ![c containsValueForKey:@"UIUserInteractionDisabled"] ||
                                  ![c decodeBoolForKey:@"UIUserInteractionDisabled"];
    _font = [c decodeObjectForKey:@"UIFont"];
    _textColor = [c decodeObjectForKey:@"UITextColor"];
    _highlightedTextColor = [c decodeObjectForKey:@"UIHighlightedColor"];
    _shadowColor = [c decodeObjectForKey:@"UIShadowColor"];
    if ([c containsValueForKey:@"UINumberOfLines"]) _numberOfLines = [c decodeIntegerForKey:@"UINumberOfLines"];
    if ([c containsValueForKey:@"UILineBreakMode"]) _lineBreakMode = [c decodeIntegerForKey:@"UILineBreakMode"];
    if ([c containsValueForKey:@"UITextAlignment"]) _textAlignment = [c decodeIntegerForKey:@"UITextAlignment"];
    _adjustsFontSizeToFitWidth = [c decodeBoolForKey:@"UIAdjustsFontSizeToFit"];
    _minimumScaleFactor = [c decodeDoubleForKey:@"UIMinimumScaleFactor"];
    _preferredMaxLayoutWidth = [c decodeDoubleForKey:@"UIPreferredMaxLayoutWidth"];
    _text = [[c decodeObjectForKey:@"UIText"] copy];
    NSAttributedString *rich = [c decodeObjectForKey:@"UIAttributedText"];
    if (rich) self.attributedText = rich;
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  if (_font) [c encodeObject:_font forKey:@"UIFont"];
  if (_textColor) [c encodeObject:_textColor forKey:@"UITextColor"];
  if (_highlightedTextColor) [c encodeObject:_highlightedTextColor forKey:@"UIHighlightedColor"];
  if (_shadowColor) [c encodeObject:_shadowColor forKey:@"UIShadowColor"];
  [c encodeInteger:_numberOfLines forKey:@"UINumberOfLines"];
  [c encodeInteger:_lineBreakMode forKey:@"UILineBreakMode"];
  [c encodeInteger:_textAlignment forKey:@"UITextAlignment"];
  [c encodeBool:_adjustsFontSizeToFitWidth forKey:@"UIAdjustsFontSizeToFit"];
  [c encodeDouble:_minimumScaleFactor forKey:@"UIMinimumScaleFactor"];
  [c encodeDouble:_preferredMaxLayoutWidth forKey:@"UIPreferredMaxLayoutWidth"];
  if (_rich) [c encodeObject:_rich forKey:@"UIAttributedText"];
  else if (_text) [c encodeObject:_text forKey:@"UIText"];
}

- (UIFont *)font { return _font ?: [UIFont systemFontOfSize:17]; }
- (UIColor *)textColor { return _textColor ?: UIColor.labelColor; }

- (void)_apxChanged {
  _shown = nil;
  _drawn = nil;
  [self invalidateIntrinsicContentSize];
  [self setNeedsDisplay];
}

- (NSString *)text { return _rich ? _rich.string : _text; }
- (void)setText:(NSString *)text {
  if (!_rich && (text == _text || [text isEqualToString:_text])) return;
  if (_rich && _rich.length) {  // the attributes of the first character become the label's
    NSDictionary *a = [_rich attributesAtIndex:0 effectiveRange:NULL];
    if (a[NSFontAttributeName]) _font = a[NSFontAttributeName];
    if (a[NSForegroundColorAttributeName]) _textColor = a[NSForegroundColorAttributeName];
  }
  _rich = nil;
  _text = [text copy];
  [self _apxChanged];
}
- (NSAttributedString *)attributedText {
  if (_rich) return _rich;
  return _text ? [[NSAttributedString alloc] initWithString:_text
                                                 attributes:[self _apxAttributesWithColor:self.textColor]]
               : nil;
}
// The label takes the font and colour of the first character for its own. What of the text has none keeps those it had.
static NSAttributedString *filled(NSAttributedString *text, NSAttributedStringKey key, id value) {
  __block NSMutableAttributedString *m = nil;
  [text enumerateAttribute:key inRange:NSMakeRange(0, text.length) options:0 usingBlock:^(id has, NSRange r, BOOL *stop) {
    if (has || !value) return;
    if (!m) m = [text mutableCopy];
    [m addAttribute:key value:value range:r];
  }];
  return m ?: text;
}
- (void)setAttributedText:(NSAttributedString *)text {
  _rich = [text copy];
  _text = nil;
  if (_rich.length) {
    NSDictionary *a = [_rich attributesAtIndex:0 effectiveRange:NULL];
    if (a[NSFontAttributeName]) _rich = filled(_rich, NSFontAttributeName, self.font);
    if (a[NSForegroundColorAttributeName]) _rich = filled(_rich, NSForegroundColorAttributeName, self.textColor);
    if (a[NSFontAttributeName]) _font = a[NSFontAttributeName];
    if (a[NSForegroundColorAttributeName]) _textColor = a[NSForegroundColorAttributeName];
    NSParagraphStyle *p = a[NSParagraphStyleAttributeName];
    if (p) _textAlignment = p.alignment;
  }
  [self _apxChanged];
}
- (void)_apxSetAttribute:(NSAttributedStringKey)key value:(id)value {
  if (!_rich) return;
  NSMutableAttributedString *m = [_rich mutableCopy];
  NSRange all = NSMakeRange(0, m.length);
  if (value) [m addAttribute:key value:value range:all];
  else [m removeAttribute:key range:all];
  _rich = [m copy];
}
- (void)setFont:(UIFont *)font {
  if (font == _font || [font isEqual:_font]) return;
  _font = font;
  [self _apxSetAttribute:NSFontAttributeName value:self.font];
  [self _apxChanged];
}
- (void)setTextColor:(UIColor *)color {
  if (color == _textColor || [color isEqual:_textColor]) return;
  _textColor = color;
  [self _apxSetAttribute:NSForegroundColorAttributeName value:self.textColor];
  _shown = nil, _drawn = nil;
  [self setNeedsDisplay];
}
- (void)_apxRestyle {
  if (_rich) {
    NSParagraphStyle *old =
        _rich.length ? [_rich attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL] : nil;
    NSMutableParagraphStyle *p = old ? [old mutableCopy] : [[NSMutableParagraphStyle alloc] init];
    p.alignment = _textAlignment;
    p.lineBreakMode = _lineBreakMode;
    [self _apxSetAttribute:NSParagraphStyleAttributeName value:p];
  }
  [self _apxChanged];
}
#define SET(type, setter, ivar, change) \
  -(void)setter : (type)value {         \
    if (value == ivar) return;          \
    ivar = value;                       \
    change;                             \
  }
SET(NSTextAlignment, setTextAlignment, _textAlignment, [self _apxRestyle])
SET(NSLineBreakMode, setLineBreakMode, _lineBreakMode, [self _apxRestyle])
SET(NSInteger, setNumberOfLines, _numberOfLines, [self _apxChanged])
SET(BOOL, setAdjustsFontSizeToFitWidth, _adjustsFontSizeToFitWidth, [self _apxChanged])
SET(CGFloat, setMinimumScaleFactor, _minimumScaleFactor, [self _apxChanged])
SET(CGFloat, setMinimumFontSize, _minimumFontSize, [self _apxChanged])
SET(UIBaselineAdjustment, setBaselineAdjustment, _baselineAdjustment, [self setNeedsDisplay])
SET(CGFloat, setPreferredMaxLayoutWidth, _preferredMaxLayoutWidth, [self invalidateIntrinsicContentSize])
SET(UIColor *, setHighlightedTextColor, _highlightedTextColor, [self _apxColorChanged])
SET(BOOL, setHighlighted, _highlighted, [self _apxColorChanged])
SET(BOOL, setEnabled, _enabled, [self _apxColorChanged])
SET(UIColor *, setShadowColor, _shadowColor, [self _apxColorChanged])
- (void)setShadowOffset:(CGSize)offset {
  _shadowOffset = offset;
  if (_shadowColor) [self _apxColorChanged];
}
- (void)_apxColorChanged {
  _shown = nil, _drawn = nil;
  [self setNeedsDisplay];
}
- (void)traitCollectionDidChange:(UITraitCollection *)previous {
  [super traitCollectionDidChange:previous];
  UITraitCollection *now = self.traitCollection;
  if (previous.layoutDirection != now.layoutDirection) [self _apxColorChanged];  // its lines begin at the other side
  if (!_adjustsFontForContentSizeCategory || !apx_text_size_differs(previous, now)) return;
  _font = apx_font_for_traits(_font, now);
  _rich = [apx_text_for_traits(_rich, now) copy];
  [self _apxChanged];
}

- (NSParagraphStyle *)_apxParagraph {
  NSMutableParagraphStyle *p = [[NSMutableParagraphStyle alloc] init];
  p.alignment = _textAlignment;
  p.lineBreakMode = _lineBreakMode;
  return p;
}
- (NSDictionary *)_apxAttributesWithColor:(UIColor *)color {
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  a[NSFontAttributeName] = self.font;
  a[NSForegroundColorAttributeName] = color;
  a[NSParagraphStyleAttributeName] = [self _apxParagraph];
  if (_shadowColor) {
    NSShadow *shadow = [[NSShadow alloc] init];
    shadow.shadowColor = _shadowColor;
    shadow.shadowOffset = _shadowOffset;
    a[NSShadowAttributeName] = shadow;
  }
  return a;
}
// Natural alignment is that of the interface, whatever the text is written in.
- (NSParagraphStyle *)_apxAligned:(NSParagraphStyle *)style {
  if (style.alignment != NSTextAlignmentNatural) return style;
  NSMutableParagraphStyle *p = [style mutableCopy];
  p.alignment = apx_right_to_left(self) ? NSTextAlignmentRight : NSTextAlignmentLeft;
  return p;
}
- (void)setSemanticContentAttribute:(UISemanticContentAttribute)attribute {
  [super setSemanticContentAttribute:attribute];
  [self _apxColorChanged];
}
- (NSAttributedString *)_apxShown {
  if (_shown) return _shown;
  UIColor *color = _highlighted && _highlightedTextColor ? _highlightedTextColor : self.textColor;
  if (!_enabled) color = [color colorWithAlphaComponent:0.44];
  NSMutableDictionary *own = [[self _apxAttributesWithColor:color] mutableCopy];
  own[NSParagraphStyleAttributeName] = [self _apxAligned:own[NSParagraphStyleAttributeName]];
  if (!_rich) return _shown = [[NSAttributedString alloc] initWithString:_text ?: @"" attributes:own];
  NSMutableAttributedString *m = [_rich mutableCopy];
  BOOL recolor = !_enabled || (_highlighted && _highlightedTextColor);
  [_rich enumerateAttributesInRange:NSMakeRange(0, m.length) options:0
                         usingBlock:^(NSDictionary<NSAttributedStringKey, id> *a, NSRange range, BOOL *stop) {
    for (NSAttributedStringKey key in own)
      if (!a[key] || (recolor && [key isEqualToString:NSForegroundColorAttributeName]))
        [m addAttribute:key value:own[key] range:range];
    NSParagraphStyle *p = a[NSParagraphStyleAttributeName];
    if (p.alignment == NSTextAlignmentNatural && p)
      [m addAttribute:NSParagraphStyleAttributeName value:[self _apxAligned:p] range:range];
  }];
  return _shown = m;
}

- (ApxTextLayout *)_apxLayoutForSize:(CGSize)size lines:(NSInteger)lines {
  ApxTextLayout *l = [[ApxTextLayout alloc] initWithAttributedString:[self _apxShown] size:size];
  l.maximumNumberOfLines = lines;
  l.truncation = _lineBreakMode;
  l.limitsToHeight = size.height > 0 && size.height < 1e6;
  if (_adjustsFontSizeToFitWidth && size.width > 0 && size.width < 1e6)
    l.minimumScaleFactor = _minimumScaleFactor > 0 ? MIN(_minimumScaleFactor, 1)
                           : _minimumFontSize > 0  ? MIN(_minimumFontSize / fmax(self.font.pointSize, 1), 1)
                                                   : 0.01;
  return l;
}

- (CGRect)textRectForBounds:(CGRect)bounds limitedToNumberOfLines:(NSInteger)lines {
  if (!self.text.length) return CGRectMake(bounds.origin.x, bounds.origin.y, 0, 0);
  ApxTextLayout *l = [self _apxLayoutForSize:bounds.size lines:lines];
  CGSize used = apx_ceil_size(l.usedSize);
  used.width = MIN(used.width, MAX(bounds.size.width, 0));
  double x = bounds.origin.x, spare = bounds.size.width - used.width;
  BOOL rtl = apx_right_to_left(self);
  if (_textAlignment == NSTextAlignmentCenter) x += spare / 2;
  else if (_textAlignment == NSTextAlignmentRight || (rtl && _textAlignment != NSTextAlignmentLeft)) x += spare;
  double y = bounds.origin.y;
  if (bounds.size.height < 1e6) y += MAX(0, (bounds.size.height - used.height) / 2);
  return CGRectMake(x, y, used.width, used.height);
}

- (void)drawRect:(CGRect)rect { [self drawTextInRect:self.bounds]; }

- (void)drawTextInRect:(CGRect)rect {
  if (!self.text.length || rect.size.width <= 0) return;
  if (!_drawn || !CGSizeEqualToSize(_drawn.size, rect.size))
    _drawn = [self _apxLayoutForSize:rect.size lines:_numberOfLines];
  double height = _drawn.usedSize.height, y = rect.origin.y + (rect.size.height - height) / 2;
  if (_drawn.actualScaleFactor < 1 && _baselineAdjustment == UIBaselineAdjustmentAlignBaselines) {
    // The shrunken text stands on the baseline that the text at its full size would have.
    UIFont *font = self.font;
    y = rect.origin.y + (rect.size.height - font.lineHeight) / 2 + font.ascender - _drawn.firstBaseline;
  }
  [_drawn drawAtPoint:CGPointMake(rect.origin.x, apx_pixel(y))];
}

// ---- Sizes ----

- (CGSize)_apxSizeForWidth:(CGFloat)width {
  CGRect r = [self textRectForBounds:CGRectMake(0, 0, width > 0 ? width : 1e7, 1e7)
              limitedToNumberOfLines:_numberOfLines];
  return apx_ceil_size(r.size);
}
- (BOOL)_apxSizeDependsOnWidth { return _numberOfLines != 1 && _preferredMaxLayoutWidth <= 0; }
- (CGSize)intrinsicContentSize { return [self _apxSizeForWidth:_numberOfLines == 1 ? 0 : _preferredMaxLayoutWidth]; }
- (CGSize)sizeThatFits:(CGSize)size { return [self _apxSizeForWidth:_numberOfLines == 1 ? 0 : size.width]; }
- (UIFont *)_apxFontAtEnd:(BOOL)end {
  if (!_rich.length) return self.font;
  return [_rich attribute:NSFontAttributeName atIndex:end ? _rich.length - 1 : 0 effectiveRange:NULL] ?: self.font;
}
- (CGFloat)_apxFirstBaseline { return [self _apxFontAtEnd:NO].ascender; }
- (CGFloat)_apxLastBaseline {
  UIFont *f = [self _apxFontAtEnd:YES];
  return apx_ceil(f.lineHeight) - f.ascender;
}

// ---- Accessibility ----

- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel { return [super accessibilityLabel] ?: self.text; }
- (UIAccessibilityTraits)accessibilityTraits { return [super accessibilityTraits] | UIAccessibilityTraitStaticText; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@: %p; frame = %@; text = '%@'; userInteractionEnabled = %@; layer = %@>",
                                    [self class], self, NSStringFromCGRect(self.frame), self.text ?: @"",
                                    self.userInteractionEnabled ? @"YES" : @"NO", self.layer];
}
@end
