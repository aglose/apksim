#import "Bars_Private.h"
#import <objc/message.h>

@interface UIButtonConfiguration (ApxButton)
- (UIFont *)_apxTitleFont;
- (UIColor *)_apxForegroundForButton:(UIButton *)button;
- (UIColor *)_apxBackgroundForButton:(UIButton *)button;
- (CGFloat)_apxCornerRadiusForSize:(CGSize)size;
@end
@interface UIButton (ApxMenu)
- (void)_apxShowMenu;
@end
void apx_show_menu_ordered(UIMenu *menu, UIView *source, NSInteger order, void (^chosen)(UIAction *action));

typedef NS_ENUM(NSInteger, Slot) {
  SlotTitle,
  SlotRich,
  SlotColor,
  SlotShadow,
  SlotImage,
  SlotBackground,
  SlotSymbol,
  SlotCount
};

// iOS's name: apps that change the font of every label leave out this one, or look for it.
@interface UIButtonLabel : UILabel
@end
@implementation UIButtonLabel
@end

@implementation UIButton {
  NSMutableDictionary<NSNumber *, id> *_slots[SlotCount];
  UILabel *_titleLabel, *_subtitleLabel;
  UIImageView *_imageView, *_backgroundView;
  UIView *_fill;  // a configuration's background
  UIActivityIndicatorView *_spinner;
  UIFont *_font;
  UIImage *_symbol;  // the one that the configuration showed last
  BOOL _configured, _staleConfiguration, _placing;
}
@dynamic tintColor, showsMenuAsPrimaryAction;
- (BOOL)_apxActsOnTap { return YES; }

- (void)_apxSetUp {
  _adjustsImageWhenDisabled = _adjustsImageWhenHighlighted = YES;
  _automaticallyUpdatesConfiguration = YES;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame primaryAction:(UIAction *)action {
  if ((self = [self initWithFrame:frame])) [self _apxAdopt:action];
  return self;
}
- (void)_apxAdopt:(UIAction *)action {
  if (!action) return;
  if (action.title.length) [self setTitle:action.title forState:UIControlStateNormal];
  if (action.image) [self setImage:action.image forState:UIControlStateNormal];
  [self addAction:action forControlEvents:UIControlEventPrimaryActionTriggered];
}
+ (instancetype)buttonWithType:(UIButtonType)type {
  UIButton *b = [[self alloc] initWithFrame:CGRectZero];
  [b _apxBeOfType:type];
  if (type != UIButtonTypeCustom && b->_slots[SlotImage]) [b sizeToFit];
  return b;
}
- (void)_apxBeOfType:(UIButtonType)type {
  _buttonType = type;
  switch (type) {
    case UIButtonTypeDetailDisclosure: case UIButtonTypeInfoLight: case UIButtonTypeInfoDark:
      [self setImage:apx_glyph(ApxGlyphInfo, 22) forState:UIControlStateNormal];
      if (!self.accessibilityLabel) self.accessibilityLabel = apx_kit_string(@"More Info");
      break;
    case UIButtonTypeContactAdd: [self setImage:apx_glyph(ApxGlyphPlus, 22) forState:UIControlStateNormal]; break;
    case UIButtonTypeClose:
      [self setImage:[apx_glyph(ApxGlyphClear, 30) imageWithTintColor:UIColor.secondaryLabelColor
                                                        renderingMode:UIImageRenderingModeAlwaysOriginal]
            forState:UIControlStateNormal];
      if (!self.accessibilityLabel) self.accessibilityLabel = apx_kit_string(@"Close");
      break;
    default: break;
  }
}
+ (instancetype)buttonWithType:(UIButtonType)type primaryAction:(UIAction *)action {
  UIButton *b = [self buttonWithType:type];
  [b _apxAdopt:action];
  return b;
}
+ (instancetype)buttonWithConfiguration:(UIButtonConfiguration *)configuration primaryAction:(UIAction *)action {
  UIButton *b = [self buttonWithType:UIButtonTypeSystem];
  UIButtonConfiguration *c = [configuration copy];
  if (action.title.length && !c.title) c.title = action.title;
  if (action.image && !c.image) c.image = action.image;
  b.configuration = c;
  if (action) [b addAction:action forControlEvents:UIControlEventPrimaryActionTriggered];
  return b;
}
+ (instancetype)systemButtonWithImage:(UIImage *)image target:(id)target action:(SEL)action {
  UIButton *b = [self buttonWithType:UIButtonTypeSystem];
  [b setImage:image forState:UIControlStateNormal];
  [b addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
  [b sizeToFit];
  return b;
}
+ (instancetype)systemButtonWithPrimaryAction:(UIAction *)action {
  return [self buttonWithType:UIButtonTypeSystem primaryAction:action];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    [self _apxBeOfType:[c decodeIntegerForKey:@"UIButtonType"]];
    _font = [c decodeObjectForKey:@"UIFont"];
    NSDictionary *contents = [c decodeObjectForKey:@"UIButtonStatefulContent"];
    for (NSNumber *state in contents) {
      id content = contents[state];
      UIControlState s = state.unsignedIntegerValue;
      NSString *title = [content valueForKey:@"title"];
      if (title) [self setTitle:title forState:s];
      UIColor *color = [content valueForKey:@"titleColor"];
      if (color) [self setTitleColor:color forState:s];
      UIColor *shadow = [content valueForKey:@"shadowColor"];
      if (shadow) [self setTitleShadowColor:shadow forState:s];
      UIImage *image = [content valueForKey:@"image"], *background = [content valueForKey:@"backgroundImage"];
      if (image) [self setImage:image forState:s];
      if (background) [self setBackgroundImage:background forState:s];
      NSAttributedString *rich = [content valueForKey:@"attributedTitle"];
      if (rich) [self setAttributedTitle:rich forState:s];
      UIImageSymbolConfiguration *symbol = [content valueForKey:@"symbolConfiguration"];
      if (symbol) [self setPreferredSymbolConfiguration:symbol forImageInState:s];
    }
    if ([c containsValueForKey:@"UIContentEdgeInsets"])
      self.contentEdgeInsets = [c decodeUIEdgeInsetsForKey:@"UIContentEdgeInsets"];
    if ([c containsValueForKey:@"UIImageEdgeInsets"])
      self.imageEdgeInsets = [c decodeUIEdgeInsetsForKey:@"UIImageEdgeInsets"];
    if ([c containsValueForKey:@"UITitleEdgeInsets"])
      self.titleEdgeInsets = [c decodeUIEdgeInsetsForKey:@"UITitleEdgeInsets"];
    if ([c containsValueForKey:@"UILineBreakMode"])
      self.titleLabel.lineBreakMode = [c decodeIntegerForKey:@"UILineBreakMode"];
    UIButtonConfiguration *configuration = [c decodeObjectForKey:@"UIButtonConfiguration"];
    if (configuration) self.configuration = configuration;
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  static NSString *const names[SlotCount] = {@"title", @"attributedTitle", @"titleColor", @"shadowColor", @"image", @"backgroundImage", @"symbolConfiguration"};
  [super encodeWithCoder:c];
  [c encodeInteger:_buttonType forKey:@"UIButtonType"];
  UIFont *font = _titleLabel ? _titleLabel.font : _font;
  if (font) [c encodeObject:font forKey:@"UIFont"];
  NSMutableDictionary<NSNumber *, id> *contents = [NSMutableDictionary dictionary];
  for (int slot = 0; slot < SlotCount; slot++) {
    for (NSNumber *state in _slots[slot]) {
      if (!contents[state]) contents[state] = [NSClassFromString(@"UIButtonContent") new];
      [contents[state] setValue:_slots[slot][state] forKey:names[slot]];
    }
  }
  if (contents.count) [c encodeObject:contents forKey:@"UIButtonStatefulContent"];
  [c encodeUIEdgeInsets:self.contentEdgeInsets forKey:@"UIContentEdgeInsets"];
  [c encodeUIEdgeInsets:self.imageEdgeInsets forKey:@"UIImageEdgeInsets"];
  [c encodeUIEdgeInsets:self.titleEdgeInsets forKey:@"UITitleEdgeInsets"];
  if (_titleLabel) [c encodeInteger:_titleLabel.lineBreakMode forKey:@"UILineBreakMode"];
  if (_configuration) [c encodeObject:_configuration forKey:@"UIButtonConfiguration"];
}

- (BOOL)_apxIsSystem { return _buttonType != UIButtonTypeCustom; }

// ---- Per-state values ----

// A state without a value of its own shows the normal state's.
- (id)_apx:(Slot)slot state:(UIControlState)state { return _slots[slot][@(state)] ?: _slots[slot][@0]; }
- (void)_apxSet:(Slot)slot value:(id)value state:(UIControlState)state {
  if (!_slots[slot]) _slots[slot] = [NSMutableDictionary dictionary];
  id old = _slots[slot][@(state)];
  if (old == value) return;
  if (value) _slots[slot][@(state)] = value;
  else [_slots[slot] removeObjectForKey:@(state)];
  [self _apxChanged];
}
- (void)_apxChanged {
  [self invalidateIntrinsicContentSize];
  if (_configuration) _staleConfiguration = YES;
  [self _apxShowState];
  [self setNeedsLayout];
}
- (void)setTitle:(NSString *)title forState:(UIControlState)state {
  [self _apxSet:SlotTitle value:[title copy] state:state];
}
- (void)setAttributedTitle:(NSAttributedString *)title forState:(UIControlState)state {
  [self _apxSet:SlotRich value:[title copy] state:state];
}
- (void)setTitleColor:(UIColor *)color forState:(UIControlState)state {
  [self _apxSet:SlotColor value:color state:state];
}
- (void)setTitleShadowColor:(UIColor *)color forState:(UIControlState)state {
  [self _apxSet:SlotShadow value:color state:state];
}
- (void)setImage:(UIImage *)image forState:(UIControlState)state { [self _apxSet:SlotImage value:image state:state]; }
- (void)setBackgroundImage:(UIImage *)image forState:(UIControlState)state {
  [self _apxSet:SlotBackground value:image state:state];
}
- (void)setPreferredSymbolConfiguration:(UIImageSymbolConfiguration *)configuration
                        forImageInState:(UIControlState)state {
  [self _apxSet:SlotSymbol value:configuration state:state];
}
- (NSString *)titleForState:(UIControlState)state { return [self _apx:SlotTitle state:state]; }
- (NSAttributedString *)attributedTitleForState:(UIControlState)state { return [self _apx:SlotRich state:state]; }
- (UIColor *)titleShadowColorForState:(UIControlState)state { return [self _apx:SlotShadow state:state]; }
- (UIImage *)imageForState:(UIControlState)state { return [self _apx:SlotImage state:state]; }
- (UIImage *)backgroundImageForState:(UIControlState)state { return [self _apx:SlotBackground state:state]; }
- (UIColor *)titleColorForState:(UIControlState)state {
  UIColor *color = _slots[SlotColor][@(state)];
  if (color) return color;
  if ([self _apxIsSystem] && state & UIControlStateDisabled) return UIColor.tertiaryLabelColor;
  return _slots[SlotColor][@0] ?: [self _apxIsSystem] ? self.tintColor : UIColor.whiteColor;
}
- (NSString *)currentTitle { return [self titleForState:self.state]; }
- (UIColor *)currentTitleColor { return [self titleColorForState:self.state]; }
- (UIColor *)currentTitleShadowColor { return [self titleShadowColorForState:self.state]; }
- (UIImage *)currentImage { return [self imageForState:self.state]; }
- (UIImage *)currentBackgroundImage { return [self backgroundImageForState:self.state]; }
- (NSAttributedString *)currentAttributedTitle { return [self attributedTitleForState:self.state]; }

// ---- Views ----

- (UILabel *)titleLabel {
  if (!_titleLabel) {
    _titleLabel = [[UIButtonLabel alloc] initWithFrame:CGRectZero];
    _titleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    _titleLabel.font = _font ?: [UIFont systemFontOfSize:[self _apxIsSystem] ? 15 : 18];
  }
  return _titleLabel;
}
- (UILabel *)subtitleLabel { return _subtitleLabel; }
- (UIImageView *)imageView {
  if (!_imageView) {
    _imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
    _imageView.contentMode = UIViewContentModeScaleToFill;
  } else if (_imageView.image && !_configuration && !_placing && self.layer.needsLayout) {
    [self _apxPlaceImage];
  }
  return _imageView;
}
// Apps work out insets from the image view's size as soon as they have set the image. Those that override
// imageRectForContentRect: may ask for the image view in it.
- (void)_apxPlaceImage {
  if (CGRectIsEmpty(self.bounds) || !CGAffineTransformIsIdentity(_imageView.transform)) return;
  _placing = YES;
  _imageView.frame = [self imageRectForContentRect:[self contentRectForBounds:self.bounds]];
  _placing = NO;
}

- (void)_apxShow:(UIView *)view below:(UIView *)above {
  if (view.superview == self) return;
  if (above.superview == self) [self insertSubview:view belowSubview:above];
  else [self addSubview:view];
}

- (void)_apxShowState {
  if (_configuration) return [self setNeedsLayout];
  UIControlState state = self.state;
  UIImage *background = [self backgroundImageForState:state], *image = [self imageForState:state];
  if (background || _backgroundView) {
    if (!_backgroundView) {
      _backgroundView = [[UIImageView alloc] initWithFrame:self.bounds];
      [self insertSubview:_backgroundView atIndex:0];
    }
    _backgroundView.image = background;
  }
  if (image || _imageView) {
    UIImageView *view = self.imageView;
    UIImageSymbolConfiguration *symbol = [self _apx:SlotSymbol state:state];
    if (symbol != view.preferredSymbolConfiguration) view.preferredSymbolConfiguration = symbol;
    // A system button shows its images in the tint colour, unless they say otherwise.
    if ([self _apxIsSystem] && image.renderingMode == UIImageRenderingModeAutomatic)
      image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    view.image = image;
    view.hidden = !image;
    [self _apxShow:view below:_titleLabel];
  }
  NSString *title = [self titleForState:state];
  NSAttributedString *rich = [self attributedTitleForState:state];
  if (title || rich || _titleLabel) {
    UILabel *label = self.titleLabel;
    if (rich) {
      label.attributedText = rich;
    } else {
      label.text = title;
      label.textColor = [self titleColorForState:state];
      UIColor *shadow = [self titleShadowColorForState:state];
      if (shadow || label.shadowColor) label.shadowColor = shadow;
    }
    [self _apxShow:label below:nil];
  }
  BOOL down = self.highlighted, off = !self.enabled;
  if ([self _apxIsSystem]) {
    BOOL own = _slots[SlotColor][@(UIControlStateHighlighted)] || _slots[SlotRich][@(UIControlStateHighlighted)];
    _titleLabel.alpha = down && !own ? 0.2 : 1;
    _imageView.alpha = down ? 0.2 : off ? 0.35 : 1;
  } else {
    BOOL ownDown = _slots[SlotImage][@(state)] != nil;
    _imageView.alpha = down && _adjustsImageWhenHighlighted && !ownDown ? 0.6
                       : off && _adjustsImageWhenDisabled && !ownDown   ? 0.4
                                                                        : 1;
  }
}

- (void)setHighlighted:(BOOL)highlighted {
  if (highlighted == self.highlighted) return;
  [super setHighlighted:highlighted];
  [self _apxStateChanged];
}
- (void)setSelected:(BOOL)selected {
  if (selected == self.selected) return;
  [super setSelected:selected];
  [self _apxStateChanged];
}
- (void)setEnabled:(BOOL)enabled {
  if (enabled == self.enabled) return;
  [super setEnabled:enabled];
  [self _apxStateChanged];
}
- (void)_apxStateChanged {
  CGSize old = _titleLabel.text.length || _imageView.image ? [self intrinsicContentSize] : CGSizeZero;
  [self _apxShowState];
  if (_configuration || _configurationUpdateHandler) [self setNeedsUpdateConfiguration];
  else if (!CGSizeEqualToSize(old, [self intrinsicContentSize])) [self invalidateIntrinsicContentSize];
  [self setNeedsLayout];
}
- (void)tintColorDidChange {
  [super tintColorDidChange];
  [self _apxShowState];
  if (_configuration) [self setNeedsUpdateConfiguration];
}
- (void)didMoveToSuperview {
  [super didMoveToSuperview];
  [self _apxShowState];
}

// ---- Sizes and layout ----

#define INSETS(setter, ivar)           \
  -(void)setter : (UIEdgeInsets)value { \
    ivar = value;                      \
    [self invalidateIntrinsicContentSize]; \
    [self setNeedsLayout];             \
  }
INSETS(setContentEdgeInsets, _contentEdgeInsets)
INSETS(setTitleEdgeInsets, _titleEdgeInsets)
INSETS(setImageEdgeInsets, _imageEdgeInsets)

- (CGSize)_apxImageSize { return _imageView && !_imageView.hidden ? _imageView.intrinsicContentSize : CGSizeZero; }
- (CGSize)_apxTitleSizeForWidth:(CGFloat)width {
  if (!_titleLabel.text.length) return CGSizeZero;
  return _titleLabel.numberOfLines == 1 ? _titleLabel.intrinsicContentSize
                                        : [_titleLabel sizeThatFits:CGSizeMake(width, 0)];
}
- (CGSize)_apxSizeForWidth:(CGFloat)width {
  if (_configuration) return [self _apxConfiguredSizeForWidth:width];
  UIEdgeInsets i = _contentEdgeInsets;
  CGSize image = [self _apxImageSize];
  if (image.width < 0) image = CGSizeZero;
  CGSize title = [self _apxTitleSizeForWidth:width > 0 ? width - i.left - i.right - image.width : 0];
  BOOL insets = !UIEdgeInsetsEqualToEdgeInsets(i, UIEdgeInsetsZero);
  double w = image.width + title.width, h = MAX(image.height, title.height);
  if (!insets) {
    // Buttons without insets of their own keep some room above and below the title.
    if (title.height > 0 || image.height <= 0)
      h = MAX(image.height, (title.height ?: apx_ceil(self.titleLabel.font.lineHeight)) + 12);
    if (image.width <= 0) w = MAX(w, 30);
  }
  CGSize background = [self backgroundImageForState:self.state].size;
  return apx_ceil_size(
      CGSizeMake(MAX(w + i.left + i.right, background.width), MAX(h + i.top + i.bottom, background.height)));
}
- (CGSize)intrinsicContentSize { return [self _apxSizeForWidth:0]; }
- (CGSize)sizeThatFits:(CGSize)size { return [self _apxSizeForWidth:_titleLabel.numberOfLines == 1 ? 0 : size.width]; }
- (BOOL)_apxSizeDependsOnWidth {
  return _configuration
             ? _configuration.titleLineBreakMode == NSLineBreakByWordWrapping || _titleLabel.numberOfLines != 1
             : _titleLabel && _titleLabel.numberOfLines != 1;
}

- (CGRect)backgroundRectForBounds:(CGRect)bounds { return bounds; }
- (CGRect)contentRectForBounds:(CGRect)bounds { return UIEdgeInsetsInsetRect(bounds, _contentEdgeInsets); }

- (UIControlContentHorizontalAlignment)_apxHorizontal {
  UIControlContentHorizontalAlignment a = self.contentHorizontalAlignment;
  BOOL rtl = apx_right_to_left(self);
  if (a == UIControlContentHorizontalAlignmentLeading)
    return rtl ? UIControlContentHorizontalAlignmentRight : UIControlContentHorizontalAlignmentLeft;
  if (a == UIControlContentHorizontalAlignmentTrailing)
    return rtl ? UIControlContentHorizontalAlignmentLeft : UIControlContentHorizontalAlignmentRight;
  return a;
}
// Where a piece of the group "image, title" goes inside its own inset area: the group is aligned as if the area were
// the whole content, so insets of +10 left and -10 right move a piece by 10.
- (CGRect)_apxPlace:(CGSize)size in:(CGRect)area before:(double)before after:(double)after {
  double group = before + size.width + after, x = area.origin.x + before;
  switch ([self _apxHorizontal]) {
    case UIControlContentHorizontalAlignmentCenter: x += (area.size.width - group) / 2; break;
    case UIControlContentHorizontalAlignmentRight: x += area.size.width - group; break;
    case UIControlContentHorizontalAlignmentFill: size.width = MAX(0, area.size.width - before - after); break;
    default: break;
  }
  double y = area.origin.y;
  switch (self.contentVerticalAlignment) {
    case UIControlContentVerticalAlignmentCenter: y += (area.size.height - size.height) / 2; break;
    case UIControlContentVerticalAlignmentBottom: y += area.size.height - size.height; break;
    case UIControlContentVerticalAlignmentFill: size.height = area.size.height; break;
    default: break;
  }
  return CGRectMake(apx_pixel(x), apx_pixel(y), size.width, size.height);
}
- (void)_apxImage:(CGSize *)image title:(CGSize *)title in:(CGRect)content {
  CGRect ia = UIEdgeInsetsInsetRect(content, _imageEdgeInsets), ta = UIEdgeInsetsInsetRect(content, _titleEdgeInsets);
  *image = [self _apxImageSize];
  image->width = MIN(MAX(image->width, 0), MAX(ia.size.width, 0));
  image->height = MIN(MAX(image->height, 0), MAX(ia.size.height, 0));
  double room = MAX(0, ta.size.width - image->width);
  *title = [self _apxTitleSizeForWidth:room];
  title->width = MIN(title->width, room);
  title->height = MIN(title->height, MAX(ta.size.height, 0));
}
- (CGRect)titleRectForContentRect:(CGRect)content {
  CGSize image, title;
  [self _apxImage:&image title:&title in:content];
  BOOL rtl = apx_right_to_left(self);
  return [self _apxPlace:title in:UIEdgeInsetsInsetRect(content, _titleEdgeInsets) before:rtl ? 0 : image.width
                   after:rtl ? image.width : 0];
}
- (CGRect)imageRectForContentRect:(CGRect)content {
  CGSize image, title;
  [self _apxImage:&image title:&title in:content];
  BOOL rtl = apx_right_to_left(self);
  if ([self _apxHorizontal] == UIControlContentHorizontalAlignmentFill && title.width > 0)
    return CGRectMake(content.origin.x, content.origin.y + (content.size.height - image.height) / 2, image.width,
                      image.height);
  return [self _apxPlace:image in:UIEdgeInsetsInsetRect(content, _imageEdgeInsets) before:rtl ? title.width : 0
                   after:rtl ? 0 : title.width];
}

- (void)layoutSubviews {
  if (_staleConfiguration || (_configuration && !_configured)) {
    _staleConfiguration = NO;
    [self updateConfiguration];
  }
  [super layoutSubviews];
  if (_configuration) return [self _apxLayoutConfiguration];
  CGRect content = [self contentRectForBounds:self.bounds];
  if (_backgroundView) _backgroundView.frame = [self backgroundRectForBounds:self.bounds];
  if (_imageView.superview == self) _imageView.frame = [self imageRectForContentRect:content];
  if (_titleLabel.superview == self) _titleLabel.frame = [self titleRectForContentRect:content];
}

// ---- Configurations ----

- (void)setConfiguration:(UIButtonConfiguration *)configuration {
  if (_configuration && !configuration) {
    [_fill removeFromSuperview];
    [_subtitleLabel removeFromSuperview];
    [_spinner removeFromSuperview];
    _fill = nil, _subtitleLabel = nil, _spinner = nil;
  }
  _configuration = [configuration copy];
  _configured = NO;
  [self _apxApplyConfiguration];
  [self invalidateIntrinsicContentSize];
  [self setNeedsLayout];
}
- (void)setConfigurationUpdateHandler:(UIButtonConfigurationUpdateHandler)handler {
  _configurationUpdateHandler = [handler copy];
  [self setNeedsUpdateConfiguration];
}
- (void)setNeedsUpdateConfiguration {
  _staleConfiguration = YES;
  [self setNeedsLayout];
}
- (void)updateConfiguration {
  if (_configurationUpdateHandler) _configurationUpdateHandler(self);
  [self _apxApplyConfiguration];
}

- (NSAttributedString *)_apxText:(NSString *)text
                            rich:(NSAttributedString *)rich
                            font:(UIFont *)font
                           color:(UIColor *)color
                     transformer:(UIConfigurationTextAttributesTransformer)transformer {
  if (!text.length && !rich.length) return nil;
  NSMutableAttributedString *s = rich ? [rich mutableCopy] : [[NSMutableAttributedString alloc] initWithString:text];
  NSDictionary *base = @{NSFontAttributeName : font, NSForegroundColorAttributeName : color};
  [[s copy] enumerateAttributesInRange:NSMakeRange(0, s.length) options:0
                            usingBlock:^(NSDictionary<NSAttributedStringKey, id> *a, NSRange range, BOOL *stop) {
    NSMutableDictionary *all = [base mutableCopy];
    [all addEntriesFromDictionary:a];
    [s setAttributes:transformer ? transformer(all) : all range:range];
  }];
  return s;
}

- (void)_apxApplyConfiguration {
  if (!_configuration) return;
  _configured = YES;
  UIButtonConfiguration *c =
      _automaticallyUpdatesConfiguration ? [_configuration updatedConfigurationForButton:self] : _configuration;
  UIColor *color = [c _apxForegroundForButton:self];
  UIFont *font = [c _apxTitleFont];
  NSString *title = c.title ?: [self titleForState:self.state];
  NSAttributedString *rich = c.attributedTitle ?: c.title ? nil : [self attributedTitleForState:self.state];
  NSAttributedString *shown = [self _apxText:title
                                        rich:rich
                                        font:font
                                       color:color
                                 transformer:c.titleTextAttributesTransformer];
  if (shown || _titleLabel) {
    UILabel *label = self.titleLabel;
    label.numberOfLines = c.titleLineBreakMode == NSLineBreakByWordWrapping ? 0 : 1;
    label.lineBreakMode = c.titleLineBreakMode;
    label.attributedText = shown;
    label.alpha = 1;
    [self _apxShow:label below:nil];
  }
  NSAttributedString *sub = [self _apxText:c.subtitle
                                      rich:c.attributedSubtitle
                                      font:[UIFont preferredFontForTextStyle:UIFontTextStyleCaption1]
                                     color:color
                               transformer:c.subtitleTextAttributesTransformer];
  if (sub || _subtitleLabel) {
    if (!_subtitleLabel) _subtitleLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    _subtitleLabel.numberOfLines = 0;
    _subtitleLabel.attributedText = sub;
    [self _apxShow:_subtitleLabel below:nil];
  }
  UIImage *image = c.showsActivityIndicator ? nil : c.image ?: [self imageForState:self.state];
  if (image || _imageView) {
    UIImageView *view = self.imageView;
    UIImage *given = image;
    if (image.renderingMode == UIImageRenderingModeAutomatic && image.isSymbolImage)
      image = [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    view.preferredSymbolConfiguration =
        c.preferredSymbolConfigurationForImage ?: [UIImageSymbolConfiguration configurationWithFont:font];
    view.tintColor = c.imageColorTransformer ? c.imageColorTransformer(color) : color;
    view.image = image;
    view.hidden = !image;
    view.alpha = 1;
    if (_symbol && given && ![given isEqual:_symbol]) [c.symbolContentTransition _apxPlayOn:view];
    _symbol = given;
    [self _apxShow:view below:_titleLabel];
  }
  if (c.showsActivityIndicator && !_spinner) {
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    [self addSubview:_spinner];
    [_spinner startAnimating];
  } else if (!c.showsActivityIndicator && _spinner) {
    [_spinner removeFromSuperview];
    _spinner = nil;
  }
  _spinner.color = color;
  UIBackgroundConfiguration *b = c.background;
  if (!_fill) {
    _fill = [[UIView alloc] initWithFrame:self.bounds];
    _fill.userInteractionEnabled = NO;
    [self insertSubview:_fill atIndex:0];
  }
  apx_fill_background(_fill, b, [c _apxBackgroundForButton:self]);
  _fill.layer.borderWidth = b.strokeWidth;
  _fill.layer.borderColor = (b.strokeColor ?: self.tintColor).CGColor;
  [self invalidateIntrinsicContentSize];
}

- (CGSize)_apxMarkSize {
  if (_spinner) return _spinner.intrinsicContentSize;
  return [self _apxImageSize];
}
- (BOOL)_apxStacked {
  NSDirectionalRectEdge p = _configuration.imagePlacement;
  return p == NSDirectionalRectEdgeTop || p == NSDirectionalRectEdgeBottom;
}
- (CGSize)_apxTextSizeForWidth:(double)width title:(CGSize *)title subtitle:(CGSize *)subtitle {
  CGSize box = CGSizeMake(width > 0 ? width : 0, 0);
  *title = _titleLabel.text.length ? [_titleLabel sizeThatFits:box] : CGSizeZero;
  *subtitle = _subtitleLabel.text.length ? [_subtitleLabel sizeThatFits:box] : CGSizeZero;
  double gap = title->height > 0 && subtitle->height > 0 ? _configuration.titlePadding : 0;
  return CGSizeMake(MAX(title->width, subtitle->width), title->height + gap + subtitle->height);
}
- (CGSize)_apxConfiguredSizeForWidth:(CGFloat)width {
  if (!_configured || _staleConfiguration) _staleConfiguration = NO, [self updateConfiguration];
  NSDirectionalEdgeInsets i = _configuration.contentInsets;
  CGSize mark = [self _apxMarkSize], title, sub;
  BOOL stacked = [self _apxStacked];
  double inner = width > 0 ? width - i.leading - i.trailing : 0;
  BOOL has = mark.width > 0, words = _titleLabel.text.length || _subtitleLabel.text.length;
  double gap = has && words ? _configuration.imagePadding : 0;
  CGSize text = [self _apxTextSizeForWidth:inner > 0 && !stacked ? inner - mark.width - gap : inner
                                     title:&title
                                  subtitle:&sub];
  double w = stacked ? MAX(mark.width, text.width) : mark.width + gap + text.width;
  double h = stacked ? mark.height + gap + text.height : MAX(mark.height, text.height);
  if (!has && !words) h = apx_ceil([_configuration _apxTitleFont].lineHeight);
  return apx_ceil_size(CGSizeMake(w + i.leading + i.trailing, h + i.top + i.bottom));
}
- (void)_apxLayoutConfiguration {
  CGRect bounds = self.bounds;
  UIButtonConfiguration *c = _configuration;
  BOOL rtl = apx_right_to_left(self), stacked = [self _apxStacked];
  NSDirectionalEdgeInsets b = c.background.backgroundInsets, i = c.contentInsets;
  _fill.frame = UIEdgeInsetsInsetRect(
      bounds, UIEdgeInsetsMake(b.top, rtl ? b.trailing : b.leading, b.bottom, rtl ? b.leading : b.trailing));
  _fill.layer.cornerRadius = [c _apxCornerRadiusForSize:_fill.bounds.size];
  CGRect area = UIEdgeInsetsInsetRect(
      bounds, UIEdgeInsetsMake(i.top, rtl ? i.trailing : i.leading, i.bottom, rtl ? i.leading : i.trailing));
  CGSize mark = [self _apxMarkSize], title, sub;
  BOOL has = mark.width > 0, words = _titleLabel.text.length || _subtitleLabel.text.length;
  double gap = has && words ? c.imagePadding : 0;
  CGSize text = [self _apxTextSizeForWidth:stacked ? area.size.width : area.size.width - mark.width - gap
                                     title:&title
                                  subtitle:&sub];
  text.width = MIN(text.width, stacked ? area.size.width : MAX(0, area.size.width - mark.width - gap));
  CGSize group = stacked ? CGSizeMake(MAX(mark.width, text.width), mark.height + gap + text.height)
                         : CGSizeMake(mark.width + gap + text.width, MAX(mark.height, text.height));
  double x = area.origin.x, y = area.origin.y + (area.size.height - group.height) / 2;
  UIControlContentHorizontalAlignment h = [self _apxHorizontal];
  if (h == UIControlContentHorizontalAlignmentCenter) x += (area.size.width - group.width) / 2;
  else if (h == UIControlContentHorizontalAlignmentRight) x += area.size.width - group.width;
  else if (h == UIControlContentHorizontalAlignmentFill)
    text.width += area.size.width - group.width, group.width = area.size.width;
  if (self.contentVerticalAlignment == UIControlContentVerticalAlignmentTop) y = area.origin.y;
  else if (self.contentVerticalAlignment == UIControlContentVerticalAlignmentBottom)
    y = CGRectGetMaxY(area) - group.height;
  BOOL first = c.imagePlacement == NSDirectionalRectEdgeTop || c.imagePlacement == NSDirectionalRectEdgeLeading ||
               !c.imagePlacement;
  if (!stacked && rtl) first = !first;
  CGPoint at_mark, at_text;
  if (stacked) {
    at_mark = CGPointMake(x + (group.width - mark.width) / 2, first ? y : y + text.height + gap);
    at_text = CGPointMake(x + (group.width - text.width) / 2, first ? y + mark.height + gap : y);
  } else {
    at_mark = CGPointMake(first ? x : x + text.width + gap, y + (group.height - mark.height) / 2);
    at_text = CGPointMake(first ? x + mark.width + gap : x, y + (group.height - text.height) / 2);
  }
  CGRect m = CGRectMake(apx_pixel(at_mark.x), apx_pixel(at_mark.y), mark.width, mark.height);
  if (_spinner) _spinner.frame = m;
  else _imageView.frame = m;
  NSTextAlignment align =
      c.titleAlignment == UIButtonConfigurationTitleAlignmentCenter || stacked   ? NSTextAlignmentCenter
      : (c.titleAlignment == UIButtonConfigurationTitleAlignmentTrailing) != rtl ? NSTextAlignmentRight
                                                                                 : NSTextAlignmentLeft;
  double pad = title.height > 0 && sub.height > 0 ? c.titlePadding : 0;
  for (int k = 0; k < 2; k++) {
    UILabel *label = k ? _subtitleLabel : _titleLabel;
    CGSize size = k ? sub : title;
    if (!label) continue;
    double w = MIN(size.width, text.width), dx = align == NSTextAlignmentCenter  ? (text.width - w) / 2
                                                 : align == NSTextAlignmentRight ? text.width - w
                                                                                 : 0;
    label.frame =
        CGRectMake(apx_pixel(at_text.x + dx), apx_pixel(at_text.y + (k ? title.height + pad : 0)), w, size.height);
  }
}

// ---- Touches and menus ----

- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  [super endTrackingWithTouch:touch withEvent:event];
  if (_changesSelectionAsPrimaryAction && !_menu && self.touchInside) self.selected = !self.selected;
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  BOOL track = [super beginTrackingWithTouch:touch withEvent:event];
  if (_menu && self.showsMenuAsPrimaryAction) {
    [self _apxShowMenu];
    return NO;
  }
  return track;
}
- (void)_apxShowMenu {
  __weak UIButton *weak = self;
  UIMenu *menu = _menu;
  BOOL single = _changesSelectionAsPrimaryAction || menu.options & UIMenuOptionsSingleSelection;
  apx_show_menu_ordered(menu, self, _preferredMenuElementOrder, ^(UIAction *action) {
    UIButton *button = weak;
    if (!button || !single) return;
    for (UIMenuElement *e in menu.children)
      if ([e isKindOfClass:[UIAction class]])
        ((UIAction *)e).state = e == action ? UIMenuElementStateOn : UIMenuElementStateOff;
    if (button->_changesSelectionAsPrimaryAction) [button setTitle:action.title forState:UIControlStateNormal];
  });
}
- (void)setMenu:(UIMenu *)menu {
  _menu = menu;
  if (_changesSelectionAsPrimaryAction && self.showsMenuAsPrimaryAction) {
    UIMenuElement *chosen = menu.selectedElements.firstObject ?: menu.children.firstObject;
    if (chosen) [self setTitle:chosen.title forState:UIControlStateNormal];
  }
}

// ---- Baselines and accessibility ----

- (UIView *)viewForFirstBaselineLayout { return _titleLabel.text.length ? _titleLabel : self; }
- (UIView *)viewForLastBaselineLayout { return _titleLabel.text.length ? _titleLabel : self; }
// The title is centred, so its baselines follow from the button's own height.
- (CGFloat)_apxFirstBaseline {
  if (!_titleLabel.text.length) return 0;
  double title = _titleLabel.intrinsicContentSize.height;
  return (self.intrinsicContentSize.height - title) / 2 + [_titleLabel _apxFirstBaseline];
}
- (CGFloat)_apxLastBaseline {
  if (!_titleLabel.text.length) return 0;
  double title = _titleLabel.intrinsicContentSize.height;
  return (self.intrinsicContentSize.height - title) / 2 + [_titleLabel _apxLastBaseline];
}
- (CGFloat)_apxTextPlace {
  UIControlContentVerticalAlignment a = self.contentVerticalAlignment;
  if (!_titleLabel.text.length) return -1;
  return a == UIControlContentVerticalAlignmentTop ? 0 : a == UIControlContentVerticalAlignmentBottom ? 1 : 0.5;
}
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel {
  return [super accessibilityLabel] ?: _titleLabel.text.length ? _titleLabel.text : _imageView.image.accessibilityLabel;
}
- (UIAccessibilityTraits)accessibilityTraits {
  return [super accessibilityTraits] | UIAccessibilityTraitButton | (self.selected ? UIAccessibilityTraitSelected : 0) |
         (self.enabled ? 0 : UIAccessibilityTraitNotEnabled);
}
@end
