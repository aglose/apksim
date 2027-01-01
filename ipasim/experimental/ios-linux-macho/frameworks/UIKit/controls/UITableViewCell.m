#import "Table_Private.h"

static const double kEditWidth = 38, kReorderWidth = 36;

// What editing puts at the two sides of a cell. Apps look for the controls by the names of their classes, and for the image
// view in them to give it a picture of their own, which stays until the cell shows something else there.
@interface ApxSignPicture : UIImageView
@end
@implementation ApxSignPicture
- (void)setImage:(UIImage *)image {
  if (image != self.image) self.backgroundColor = nil, self.layer.borderWidth = 0;
  [super setImage:image];
}
@end
@interface ApxCellSign : UIControl
@end
@implementation ApxCellSign {
  ApxSignPicture *_picture;
  UIImage *_image;
  UIColor *_fill;
}
- (void)show:(UIImage *)image color:(UIColor *)color fill:(UIColor *)fill {  // no fill: a circle to be chosen
  if (_picture && image == _image && (fill == _fill || [fill isEqual:_fill])) return;
  _image = image, _fill = fill;
  if (!_picture) {
    _picture = [[ApxSignPicture alloc] initWithFrame:self.bounds];
    _picture.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _picture.contentMode = UIViewContentModeCenter;
    [self addSubview:_picture];
  }
  _picture.image = image;
  _picture.tintColor = color;
  _picture.backgroundColor = fill;
  _picture.layer.cornerRadius = fill == UIColor.clearColor ? 0 : 11;
  _picture.layer.borderWidth = fill ? 0 : 1.5;
  _picture.layer.borderColor = UIColor.tertiaryLabelColor.CGColor;
}
@end
@interface UITableViewCellEditControl : ApxCellSign
@end
@implementation UITableViewCellEditControl
@end
@interface UITableViewCellReorderControl : ApxCellSign
@end
@implementation UITableViewCellReorderControl
@end

// iOS's names. The delegate of a tap recognizer on the whole screen asks a touch's view for the first one, to leave the rows alone.
// The names that apps look for among the subviews of a cell, to hide the line or to move it.
@interface _UITableViewCellSeparatorView : UIView
@end
@implementation _UITableViewCellSeparatorView
@end
@interface UITableViewCellContentView : UIView
@end
@implementation UITableViewCellContentView
@end
@interface UITableViewLabel : UILabel
@end
@implementation UITableViewLabel
@end

@implementation UITableViewCell {
  UITableViewCellStyle _style;
  UIView *_line, *_topLine, *_gray, *_fill;
  UIView<UIContentView> *_configured;
  UIControl *_mark;  // the accessory UIKit draws
  ApxCellSign *_edit, *_reorder;
  BOOL _rounded, _clipped;  // by the cell itself
  BOOL _needsConfiguration, _configuring;
}
@synthesize contentView = _contentView, imageView = _imageView, textLabel = _textLabel,
            detailTextLabel = _detailTextLabel, separatorInset = _separatorInset;

- (void)_apxSetUp {
  _contentView = [[UITableViewCellContentView alloc] initWithFrame:self.bounds];
  [self addSubview:_contentView];
  _selectionStyle = UITableViewCellSelectionStyleDefault;
  _shouldIndentWhileEditing = YES;
  _automaticallyUpdatesContentConfiguration = _automaticallyUpdatesBackgroundConfiguration = YES;
  _indentationWidth = 10;
  _margin = 16;
  _needsConfiguration = YES;
  [self _apxGiveMargins];
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
  if ((self = [super initWithFrame:CGRectMake(0, 0, 320, 44)])) {
    _style = style;
    _reuseIdentifier = [identifier copy];
    [self _apxSetUp];
  }
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame { return [self initWithFrame:frame reuseIdentifier:nil]; }
- (instancetype)initWithFrame:(CGRect)frame reuseIdentifier:(NSString *)identifier {
  if ((self = [self initWithStyle:UITableViewCellStyleDefault reuseIdentifier:identifier])) self.frame = frame;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    UIView *content = [c decodeObjectForKey:@"UIContentView"];
    [self _apxSetUp];
    if (content) {
      [_contentView removeFromSuperview];
      _contentView = content;
      if (content.superview != self) [self addSubview:content];
    }
    _style = [c decodeIntegerForKey:@"UITableViewCellStyle"];
    _reuseIdentifier = [[c decodeObjectForKey:@"UIReuseIdentifier"] copy];
    _textLabel = [c decodeObjectForKey:@"UITextLabel"];
    _detailTextLabel = [c decodeObjectForKey:@"UIDetailTextLabel"];
    _imageView = [c decodeObjectForKey:@"UIImageView"];
    if ([c containsValueForKey:@"UISelectionStyle"]) _selectionStyle = [c decodeIntegerForKey:@"UISelectionStyle"];
    _accessoryType = [c decodeIntegerForKey:@"UIAccessoryType"];
    _editingAccessoryType = [c decodeIntegerForKey:@"UIEditingAccessoryType"];
    if ([c containsValueForKey:@"UIIndentationWidth"]) _indentationWidth = [c decodeDoubleForKey:@"UIIndentationWidth"];
    _indentationLevel = [c decodeIntegerForKey:@"UIIndentationLevel"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeObject:_contentView forKey:@"UIContentView"];
  [c encodeInteger:_style forKey:@"UITableViewCellStyle"];
  if (_reuseIdentifier) [c encodeObject:_reuseIdentifier forKey:@"UIReuseIdentifier"];
  if (_textLabel) [c encodeObject:_textLabel forKey:@"UITextLabel"];
  if (_detailTextLabel) [c encodeObject:_detailTextLabel forKey:@"UIDetailTextLabel"];
  if (_imageView) [c encodeObject:_imageView forKey:@"UIImageView"];
  [c encodeInteger:_selectionStyle forKey:@"UISelectionStyle"];
  [c encodeInteger:_accessoryType forKey:@"UIAccessoryType"];
  [c encodeInteger:_editingAccessoryType forKey:@"UIEditingAccessoryType"];
  [c encodeDouble:_indentationWidth forKey:@"UIIndentationWidth"];
  [c encodeInteger:_indentationLevel forKey:@"UIIndentationLevel"];
}
- (void)_apxSetReuseIdentifier:(NSString *)identifier { _reuseIdentifier = [identifier copy]; }
// The content view's margins: smaller towards an accessory, which has room of its own.
- (void)_apxGiveMargins {
  BOOL accessory = _editing ? _editingAccessoryType || _editingAccessoryView : _accessoryType || _accessoryView;
  NSDirectionalEdgeInsets m = NSDirectionalEdgeInsetsMake(11, _margin, 11, accessory ? 8 : _margin);
  [_contentView _apxChangeMargins:_givenMargins to:m];
  _givenMargins = m;
}
- (void)_apxTableChanged {
  [self _apxGiveMargins];
  [self setNeedsLayout];
}
- (void)setBackgroundColor:(UIColor *)color {
  _ownBackground = YES;  // the table leaves it alone
  [super setBackgroundColor:color];
}

// ---- Parts ----

- (UILabel *)_apxLabel {
  UILabel *l = [[UITableViewLabel alloc] initWithFrame:CGRectZero];
  [_contentView addSubview:l];
  [self setNeedsLayout];
  return l;
}
- (UILabel *)textLabel {
  if (_textLabel || _configured) return _textLabel;
  _textLabel = [self _apxLabel];
  if (_style == UITableViewCellStyleValue2) {
    _textLabel.font = [UIFont systemFontOfSize:12];
    _textLabel.textColor = self.tintColor;
    _textLabel.textAlignment = NSTextAlignmentRight;
  }
  return _textLabel;
}
- (UILabel *)detailTextLabel {
  if (_detailTextLabel || _configured || _style == UITableViewCellStyleDefault) return _detailTextLabel;
  _detailTextLabel = [self _apxLabel];
  _detailTextLabel.font = [UIFont systemFontOfSize:_style == UITableViewCellStyleValue1 ? 17 : 12];
  if (_style == UITableViewCellStyleValue1) _detailTextLabel.textColor = UIColor.secondaryLabelColor;
  return _detailTextLabel;
}
- (UIImageView *)imageView {
  if (_imageView || _configured || _style == UITableViewCellStyleValue2) return _imageView;
  _imageView = [[UIImageView alloc] initWithFrame:CGRectZero];
  [_contentView addSubview:_imageView];
  [self setNeedsLayout];
  return _imageView;
}

// ---- Configurations ----

- (UICellConfigurationState *)configurationState {
  UICellConfigurationState *s = [[UICellConfigurationState alloc] init];
  s.selected = _selected, s.highlighted = _highlighted, s.editing = _editing, s.swiped = _shift != 0;
  s.disabled = !self.userInteractionEnabled;
  return s;
}
- (void)setNeedsUpdateConfiguration {
  _needsConfiguration = YES;
  [self setNeedsLayout];
}
- (void)_apxConfigure {
  if (!_needsConfiguration || _configuring) return;
  _needsConfiguration = NO;
  _configuring = YES;
  [self updateConfigurationUsingState:self.configurationState];
  _configuring = NO;
}
- (void)updateConfigurationUsingState:(UICellConfigurationState *)state {
  if (_automaticallyUpdatesContentConfiguration && _contentConfiguration)
    self.contentConfiguration = [_contentConfiguration updatedConfigurationForState:state];
  if (_automaticallyUpdatesBackgroundConfiguration && _backgroundConfiguration)
    self.backgroundConfiguration = [_backgroundConfiguration updatedConfigurationForState:state];
  if (_configurationUpdateHandler) _configurationUpdateHandler(self, state);
}
- (void)setConfigurationUpdateHandler:(UITableViewCellConfigurationUpdateHandler)handler {
  _configurationUpdateHandler = [handler copy];
  [self setNeedsUpdateConfiguration];
}
- (UIListContentConfiguration *)defaultContentConfiguration {
  switch (_style) {
    case UITableViewCellStyleValue1:
    case UITableViewCellStyleValue2: return [UIListContentConfiguration valueCellConfiguration];
    case UITableViewCellStyleSubtitle: return [UIListContentConfiguration subtitleCellConfiguration];
    default: return [UIListContentConfiguration cellConfiguration];
  }
}
- (void)setContentConfiguration:(id<UIContentConfiguration>)c {
  id<UIContentConfiguration> old = _contentConfiguration;
  _contentConfiguration = [(id)c copy];
  if (c && _configured && apx_same_kind(c, old)) {
    apx_configure(_configured, _contentConfiguration);
  } else {
    [_configured removeFromSuperview];
    _configured = nil;
    if (c) {
      [_textLabel removeFromSuperview], [_detailTextLabel removeFromSuperview], [_imageView removeFromSuperview];
      _textLabel = _detailTextLabel = nil, _imageView = nil;
      _configured = [_contentConfiguration makeContentView];
      _configured.translatesAutoresizingMaskIntoConstraints = YES;
      _configured.frame = _contentView.bounds;
      _configured.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
      [_contentView addSubview:_configured];
    }
  }
  [self setNeedsLayout];
}
- (void)setBackgroundConfiguration:(UIBackgroundConfiguration *)c {
  _backgroundConfiguration = [c copy];
  [_fill removeFromSuperview];
  _fill = nil;
  if (c) {
    _fill = [[UIView alloc] initWithFrame:self.bounds];
    _fill.userInteractionEnabled = c.customView != nil;
    UIColor *color = c.backgroundColor;
    if (c.backgroundColorTransformer) color = c.backgroundColorTransformer(color ?: self.tintColor);
    apx_fill_background(_fill, c, color);
    _fill.layer.cornerRadius = c.cornerRadius;
    _fill.layer.borderWidth = c.strokeWidth;
    _fill.layer.borderColor = c.strokeColor.CGColor;
    [self insertSubview:_fill atIndex:0];
    self.backgroundColor = UIColor.clearColor;
  }
  [self setNeedsLayout];
}

// ---- State ----

- (void)prepareForReuse {
  if (_highlighted) [self setHighlighted:NO animated:NO];
}
static void light(UIView *v, BOOL on) {
  if ([v isKindOfClass:[UILabel class]]) ((UILabel *)v).highlighted = on;
  else if ([v isKindOfClass:[UIImageView class]]) ((UIImageView *)v).highlighted = on;
  else if ([v isKindOfClass:[UIControl class]]) return;
  for (UIView *sub in v.subviews) light(sub, on);
}
- (UIView *)_apxLitBackground {
  if (_wantsSelect && _editing) return _multipleSelectionBackgroundView;
  if (_selectedBackgroundView) return _selectedBackgroundView;
  if (!_gray) {
    _gray = [[UIView alloc] initWithFrame:self.bounds];
    _gray.backgroundColor = UIColor.systemGray4Color;
    _gray.userInteractionEnabled = NO;
  }
  return _gray;
}
- (void)_apxStateChanged {
  BOOL colours = _selectionStyle != UITableViewCellSelectionStyleNone, lit = _selected || _highlighted;
  UIView *v = lit && colours ? [self _apxLitBackground] : nil;
  if (_gray != v) [_gray removeFromSuperview];
  if (_selectedBackgroundView != v) [_selectedBackgroundView removeFromSuperview];
  if (_multipleSelectionBackgroundView != v) [_multipleSelectionBackgroundView removeFromSuperview];
  if (v && v.superview != self) [self insertSubview:v belowSubview:_contentView];
  if (colours) light(_contentView, lit);
  [self setNeedsUpdateConfiguration];
}
- (void)setSelected:(BOOL)selected { [self setSelected:selected animated:NO]; }
- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
  if (selected == _selected) return;
  _selected = selected;
  [self _apxStateChanged];
}
- (void)setHighlighted:(BOOL)highlighted { [self setHighlighted:highlighted animated:NO]; }
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
  if (highlighted == _highlighted) return;
  _highlighted = highlighted;
  [self _apxStateChanged];
}
- (void)setSelectedBackgroundView:(UIView *)view {
  if (view == _selectedBackgroundView) return;
  [_selectedBackgroundView removeFromSuperview];
  _selectedBackgroundView = view;
  if (_selected || _highlighted) [self _apxStateChanged];
}
- (void)setBackgroundView:(UIView *)view {
  if (view == _backgroundView) return;
  [_backgroundView removeFromSuperview];
  _backgroundView = view;
  if (view) [self insertSubview:view atIndex:0];
  [self setNeedsLayout];
}
- (void)setEditing:(BOOL)editing { [self setEditing:editing animated:NO]; }
- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
  if (editing == _editing) return;
  UITableViewCellStateMask s = editing ? UITableViewCellStateShowingEditControlMask : UITableViewCellStateDefaultMask;
  [self willTransitionToState:s];
  _editing = editing;
  [self _apxStateChanged];
  if (animated && self.window) [UIView animateWithDuration:0.25 animations:^{ [self layoutIfNeeded]; }];
  [self didTransitionToState:s];
}
- (void)willTransitionToState:(UITableViewCellStateMask)state {
}
- (void)didTransitionToState:(UITableViewCellStateMask)state {
}
- (UITableViewCellEditingStyle)editingStyle { return _editStyle; }
- (BOOL)showingDeleteConfirmation { return _actions && !_actions.leading; }

#define CHANGE(setter, type, ivar) \
  -(void)setter : (type)value {    \
    ivar = value;                  \
    [self setNeedsLayout];         \
  }
CHANGE(setAccessoryType, UITableViewCellAccessoryType, _accessoryType)
CHANGE(setEditingAccessoryType, UITableViewCellAccessoryType, _editingAccessoryType)
CHANGE(setIndentationLevel, NSInteger, _indentationLevel)
CHANGE(setIndentationWidth, CGFloat, _indentationWidth)
CHANGE(setShowsReorderControl, BOOL, _showsReorderControl)
- (void)setAccessoryView:(UIView *)view {
  if (view == _accessoryView) return;
  [_accessoryView removeFromSuperview];
  _accessoryView = view;
  [self setNeedsLayout];
}
- (void)setEditingAccessoryView:(UIView *)view {
  if (view == _editingAccessoryView) return;
  [_editingAccessoryView removeFromSuperview];
  _editingAccessoryView = view;
  [self setNeedsLayout];
}
- (void)setSeparatorInset:(UIEdgeInsets)inset {
  _separatorInset = inset;
  _ownInset = YES;
  [self setNeedsLayout];
}
- (UIEdgeInsets)separatorInset {
  if (_ownInset) return _separatorInset;
  UIEdgeInsets i = _tableInset;
  if (i.left < 0) i.left = _margin;  // the table's automatic value
  return i;
}

// ---- Sizes ----

- (double)_apxLine { return _lines ? 1 / UIScreen.mainScreen.scale : 0; }
- (BOOL)_apxShowsEdit { return _editing && (_editStyle != UITableViewCellEditingStyleNone || _wantsSelect); }
- (BOOL)_apxMoves { return _editing && _canMove && _showsReorderControl; }
// The view at the trailing edge, made when it is missing.
- (UIView *)_apxAccessory {
  UIView *own = _editing ? _editingAccessoryView : _accessoryView;
  UIView *other = _editing ? _accessoryView : _editingAccessoryView;
  if (other != own && other.superview == self) [other removeFromSuperview];
  UITableViewCellAccessoryType type = _editing ? _editingAccessoryType : _accessoryType;
  if (_mark && (own || _mark.tag != type)) {
    [_mark removeFromSuperview];
    _mark = nil;
  }
  if (own || type == UITableViewCellAccessoryNone || _mark) return own ?: _mark;
  UIControl *mark = [[UIControl alloc] initWithFrame:CGRectZero];
  mark.tag = type;
  double x = 0;
  BOOL detail = type == UITableViewCellAccessoryDetailButton || type == UITableViewCellAccessoryDetailDisclosureButton;
  BOOL check = type == UITableViewCellAccessoryCheckmark;
  if (detail) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeDetailDisclosure];
    b.frame = CGRectMake(0, 0, 24, 44);
    b.accessibilityLabel = @"More Info";
    [b addTarget:self action:@selector(_apxAccessoryTapped) forControlEvents:UIControlEventTouchUpInside];
    [mark addSubview:b];
    x = type == UITableViewCellAccessoryDetailDisclosureButton ? 32 : 24;
  }
  if (type != UITableViewCellAccessoryDetailButton) {
    UIImageView *v = [[UIImageView alloc] initWithFrame:CGRectMake(x, 0, check ? 18 : 12, 44)];
    v.image = apx_glyph(check ? ApxGlyphCheck : ApxGlyphChevronForward, 14);
    v.contentMode = UIViewContentModeCenter;
    if (!check) v.tintColor = UIColor.tertiaryLabelColor;
    [mark addSubview:v];
    x = CGRectGetMaxX(v.frame);
  }
  mark.userInteractionEnabled = detail;
  mark.bounds = CGRectMake(0, 0, x, 44);
  return _mark = mark;
}
- (void)_apxContentSizeChanged { [_table _apxRefit:self]; }
- (void)_apxAccessoryTapped { [_table _apxAccessoryTapped:self]; }
static CGSize size_of(UIView *v) {
  CGSize s = v.bounds.size;
  return s.width > 0 ? s : [v sizeThatFits:CGSizeZero];
}
// Where the content view is: x and width.
- (void)_apxContentX:(double *)x width:(double *)w accessory:(UIView *)accessory in:(double)width {
  double left = _safe.left, right = _safe.right;
  if ([self _apxShowsEdit] && _shouldIndentWhileEditing) left += kEditWidth;
  if ([self _apxMoves]) right += kReorderWidth;
  if (accessory) right += size_of(accessory).width + _margin + (accessory == _mark ? 8 : 0);
  *x = left;
  *w = MAX(0, width - left - right);
}
- (double)_apxLeft { return _margin + _indentationLevel * _indentationWidth; }
- (double)_apxRight {
  BOOL accessory = _editing ? _editingAccessoryType || _editingAccessoryView : _accessoryType || _accessoryView;
  return accessory ? 0 : _margin;
}
- (CGSize)sizeThatFits:(CGSize)size {
  double x, w, width = size.width > 0 ? size.width : self.bounds.size.width;
  [self _apxContentX:&x width:&w accessory:[self _apxAccessory] in:width];
  w -= [self _apxLeft] + [self _apxRight];
  UIImage *image = _imageView.image;
  if (image) w -= image.size.width + _margin;
  CGSize a = _textLabel.text.length ? [_textLabel sizeThatFits:CGSizeMake(w, 0)] : CGSizeZero;
  CGSize b = _detailTextLabel.text.length ? [_detailTextLabel sizeThatFits:CGSizeMake(w, 0)] : CGSizeZero;
  double text = _style == UITableViewCellStyleSubtitle ? a.height + b.height : MAX(a.height, b.height);
  return CGSizeMake(width, MAX(44, MAX(text > 0 ? text + 22 : 0, image.size.height)));
}
// Without the separator.
- (CGSize)systemLayoutSizeFittingSize:(CGSize)size
        withHorizontalFittingPriority:(UILayoutPriority)across
              verticalFittingPriority:(UILayoutPriority)down {
  [self _apxConfigure];
  [self _apxGiveMargins];
  if (size.width <= 0)
    return [super systemLayoutSizeFittingSize:size withHorizontalFittingPriority:across verticalFittingPriority:down];
  double x, w, h = 0;
  [self _apxContentX:&x width:&w accessory:[self _apxAccessory] in:size.width];
  if (apx_has_constraints(self))
    h = [super systemLayoutSizeFittingSize:size withHorizontalFittingPriority:across
                   verticalFittingPriority:down].height;
  if (h <= 0) h = apx_content_height(_contentView, _configured, w);
  if (h > 0 && [_configured isKindOfClass:[UIListContentView class]]) h = MAX(h, 44 - [self _apxLine]);
  if (h <= 0) h = MAX(0, [self sizeThatFits:CGSizeMake(size.width, 0)].height - [self _apxLine]);
  return CGSizeMake(size.width, h);
}

- (void)_apxPlaceLabels {
  CGSize c = _contentView.bounds.size;
  double left = [self _apxLeft], right = [self _apxRight], middle = c.height / 2;
  BOOL rtl = apx_right_to_left(self);
  CGRect (^at)(double, double, double, double) = ^(double x, double y, double w, double h) {
    return CGRectMake(rtl ? c.width - x - w : x, apx_pixel(y), w, h);
  };
  UIImage *image = _imageView.image;
  if (image) {
    CGSize s = image.size;
    if (s.height > c.height && s.height > 0) s = CGSizeMake(s.width * c.height / s.height, c.height);
    _imageView.frame = at(left, middle - s.height / 2, s.width, s.height);
    left += s.width + _margin;
  } else if (_imageView) {
    _imageView.frame = CGRectZero;
  }
  double w = MAX(0, c.width - left - right);
  CGSize a = _textLabel.text.length ? [_textLabel sizeThatFits:CGSizeMake(w, 0)] : CGSizeZero;
  CGSize b = _detailTextLabel.text.length ? [_detailTextLabel sizeThatFits:CGSizeMake(w, 0)] : CGSizeZero;
  a.width = MIN(a.width, w), b.width = MIN(b.width, w);
  if (_style == UITableViewCellStyleSubtitle) {
    double y = middle - (a.height + b.height) / 2;
    _textLabel.frame = at(left, y, w, a.height);
    _detailTextLabel.frame = at(left, y + a.height, w, b.height);
  } else if (_style == UITableViewCellStyleValue1) {
    // The title goes first, the value gets what is left of the line.
    double value = MIN(b.width, MAX(0, w - a.width - (a.width > 0 ? 8 : 0)));
    _textLabel.frame = at(left, middle - a.height / 2, a.width, a.height);
    _detailTextLabel.frame = at(left + w - value, middle - b.height / 2, value, b.height);
  } else if (_style == UITableViewCellStyleValue2) {
    _textLabel.frame = at(left, middle - a.height / 2, 91, a.height);
    _detailTextLabel.frame = at(left + 97, middle - b.height / 2, MAX(0, w - 97), b.height);
  } else {
    _textLabel.frame = at(left, 0, w, c.height);
  }
}
- (ApxCellSign *)_apxSign:(ApxCellSign *)v class:(Class)kind image:(UIImage *)image color:(UIColor *)color fill:(UIColor *)fill {
  if (!v) [self addSubview:v = [[kind alloc] initWithFrame:CGRectZero]];
  [v show:image color:color fill:fill];
  return v;
}
- (void)_apxMakeEditSign:(CGRect)frame {
  BOOL adds = _editStyle == UITableViewCellEditingStyleInsert, made = !_edit;
  UIImage *image = _wantsSelect ? (_selected ? apx_glyph(ApxGlyphCheck, 13) : nil)
                                : apx_glyph(adds ? ApxGlyphPlus : ApxGlyphMinus, 13);
  UIColor *fill = _wantsSelect ? (_selected ? self.tintColor : nil)
                               : adds ? UIColor.systemGreenColor : UIColor.systemRedColor;
  _edit = [self _apxSign:_edit class:[UITableViewCellEditControl class] image:image color:UIColor.whiteColor fill:fill];
  _edit.userInteractionEnabled = !_wantsSelect;
  _edit.isAccessibilityElement = !_wantsSelect;
  _edit.accessibilityLabel = _wantsSelect ? nil : adds ? @"Insert" : @"Remove";
  _edit.accessibilityTraits = UIAccessibilityTraitButton;
  if (!made) return;
  [_edit addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxSignTapped)]];
  _edit.frame = CGRectOffset(frame, apx_right_to_left(self) ? 38 : -38, 0);
}
- (void)_apxMakeReorderSign:(CGRect)frame {
  BOOL made = !_reorder;
  _reorder = [self _apxSign:_reorder class:[UITableViewCellReorderControl class] image:apx_glyph(ApxGlyphReorder, 22)
                      color:UIColor.tertiaryLabelColor fill:UIColor.clearColor];
  if (!made) return;
  _reorder.frame = CGRectOffset(frame, apx_right_to_left(self) ? -kReorderWidth : kReorderWidth, 0);
  _reorder.userInteractionEnabled = YES;
  _reorder.isAccessibilityElement = YES;
  _reorder.accessibilityLabel = apx_kit_string(@"Reorder");
  UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                  action:@selector(_apxDragged:)];
  g.minimumPressDuration = 0;
  [_reorder addGestureRecognizer:g];
}
// Only their places are animated: they slide in.
- (void)_apxPlaceSigns:(CGRect)b {
  BOOL rtl = apx_right_to_left(self);
  if ([self _apxShowsEdit]) {
    CGRect f = CGRectMake((rtl ? b.size.width - _safe.left - 16 - 22 : _safe.left + 16) + _shift, apx_pixel(b.size.height / 2 - 11), 22, 22);
    [UIView performWithoutAnimation:^{ [self _apxMakeEditSign:f]; }];
    _edit.frame = f;
  } else if (_edit) {
    [_edit removeFromSuperview];
    _edit = nil;
  }
  if ([self _apxMoves]) {
    CGRect f = CGRectMake(rtl ? _safe.right + 4 : b.size.width - _safe.right - kReorderWidth - 4, 0, kReorderWidth, b.size.height);
    [UIView performWithoutAnimation:^{ [self _apxMakeReorderSign:f]; }];
    _reorder.frame = f;
  } else if (_reorder) {
    [_reorder removeFromSuperview];
    _reorder = nil;
  }
}
- (void)_apxSignTapped { [_table _apxSignTapped:self]; }
- (void)_apxDragged:(UIGestureRecognizer *)g { [_table _apxReorder:g cell:self]; }

// The separator, and the line above a grouped section.
- (UIView *)_apxLine:(UIView *)line shown:(BOOL)shown frame:(CGRect)frame {
  if (!shown) {
    [line removeFromSuperview];
    return nil;
  }
  if (!line) {
    line = [[_UITableViewCellSeparatorView alloc] initWithFrame:frame];
    line.userInteractionEnabled = NO;
    [self addSubview:line];
  }
  line.backgroundColor = _lineColor ?: UIColor.separatorColor;
  line.frame = frame;
  return line;
}
- (void)layoutSubviews {
  [self _apxConfigure];
  [self _apxGiveMargins];
  CGRect b = self.bounds;
  double line = [self _apxLine], x, w;
  UIView *accessory = [self _apxAccessory];
  [self _apxContentX:&x width:&w accessory:accessory in:b.size.width];
  BOOL rtl = apx_right_to_left(self);
  CGRect f = CGRectMake((rtl ? b.size.width - x - w : x) + _shift, 0, w, MAX(0, b.size.height - line));
  if (!CGRectEqualToRect(f, _contentView.frame)) _contentView.frame = f;
  [super layoutSubviews];
  if (!_configured && (_textLabel || _detailTextLabel || _imageView)) [self _apxPlaceLabels];
  if (accessory) {
    if (accessory.superview != self) [self addSubview:accessory];
    CGSize s = size_of(accessory);
    double gap = accessory == _mark ? 8 : 0;
    accessory.frame = CGRectMake(rtl ? CGRectGetMinX(f) - gap - s.width : CGRectGetMaxX(f) + gap,
                                 apx_pixel((b.size.height - line - s.height) / 2), s.width, s.height);
  }
  CGRect all = CGRectMake(_shift, 0, b.size.width, b.size.height);
  _backgroundView.frame = _fill.frame = _gray.frame = _selectedBackgroundView.frame = all;
  _multipleSelectionBackgroundView.frame = all;
  [self _apxPlaceSigns:b];

  BOOL closing = _grouped && _last;
  UIEdgeInsets i = self.separatorInset;
  if (!_ownInset && _imageView.image && !_configured)
    i.left = rtl ? f.size.width - CGRectGetMaxX(_textLabel.frame) : CGRectGetMinX(_textLabel.frame);
  if ([self _apxShowsEdit]) i.left += kEditWidth;
  if (rtl) i = UIEdgeInsetsMake(i.top, i.right, i.bottom, i.left);  // the left inset is the leading one
  double left = closing ? 0 : i.left + (rtl ? _safe.right : _safe.left),
         right = closing ? 0 : i.right + (rtl ? _safe.left : _safe.right);
  _line = [self _apxLine:_line shown:_lines && !(closing && _corners)
                   frame:CGRectMake(left, b.size.height - line, MAX(0, b.size.width - left - right), line)];
  _topLine = [self _apxLine:_topLine shown:_lines && _grouped && _first && !_corners
                      frame:CGRectMake(0, 0, b.size.width, line)];
  // The corners of an inset section are the table's; else they are the app's, which makes cards of its cells.
  double radius = _corners ? 10 : 0;
  if ((_corners || _rounded) && self.layer.cornerRadius != radius) self.layer.cornerRadius = radius;
  if (_corners || _rounded)
    self.layer.maskedCorners = (_corners & 1 || !_corners ? kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner : 0) |
                               (_corners & 2 || !_corners ? kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner : 0);
  _rounded = _corners != 0;
  BOOL clips = _corners || _shift != 0;
  if (clips ? !self.clipsToBounds : _clipped) self.clipsToBounds = _clipped = clips;
  double wide = fabs(_shift);
  _actions.frame = CGRectMake(_actions.leading ? 0 : b.size.width - wide, 0, wide, b.size.height);
}
- (void)tintColorDidChange {
  [super tintColorDidChange];
  if (_style == UITableViewCellStyleValue2) _textLabel.textColor = self.tintColor;
  [self setNeedsLayout];
}
@end
