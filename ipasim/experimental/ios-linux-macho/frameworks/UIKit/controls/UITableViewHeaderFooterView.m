#import "Table_Private.h"

BOOL apx_has_constraints(UIView *view) {
  ApxLayoutState *s = view._apxLayout;
  return s && s->constraints.count > 0;
}
double apx_content_height(UIView *content, UIView *configured, double width) {
  UIView *v = configured && !apx_has_constraints(content) ? configured : content;
  if (v == configured && [v isKindOfClass:[UIListContentView class]])
    return [v sizeThatFits:CGSizeMake(width, 0)].height;
  if (v == content && !apx_has_constraints(v)) return 0;
  return [v systemLayoutSizeFittingSize:CGSizeMake(width, 0)
             withHorizontalFittingPriority:UILayoutPriorityRequired
                   verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
}

@interface _UITableViewHeaderFooterContentView : UIView
@end
@implementation _UITableViewHeaderFooterContentView
@end

@implementation UITableViewHeaderFooterView {
  UIView<UIContentView> *_configured;
  UIView *_fill;
}
@synthesize contentView = _contentView, textLabel = _textLabel, detailTextLabel = _detailTextLabel;
- (instancetype)initWithReuseIdentifier:(NSString *)identifier {
  if ((self = [super initWithFrame:CGRectMake(0, 0, 320, 28)])) {
    _reuseIdentifier = [identifier copy];
    _margin = 16;
    _contentView = [[_UITableViewHeaderFooterContentView alloc] initWithFrame:self.bounds];
    [self addSubview:_contentView];
  }
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [self initWithReuseIdentifier:nil])) self.frame = frame;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _reuseIdentifier = [[c decodeObjectForKey:@"UIReuseIdentifier"] copy];
    _margin = 16;
    _contentView = [c decodeObjectForKey:@"UIContentView"] ?: [[_UITableViewHeaderFooterContentView alloc] initWithFrame:self.bounds];
    if (_contentView.superview != self) [self addSubview:_contentView];
  }
  return self;
}
- (UILabel *)textLabel {
  if (_textLabel || _configured) return _textLabel;
  _textLabel = [[UILabel alloc] initWithFrame:CGRectZero];
  _textLabel.numberOfLines = 0;
  UIListContentTextProperties *p = self.defaultContentConfiguration.textProperties;
  _textLabel.font = p.font;
  _textLabel.textColor = p.color;
  [_contentView addSubview:_textLabel];
  return _textLabel;
}
- (UILabel *)detailTextLabel {
  if (_detailTextLabel || _configured) return _detailTextLabel;
  _detailTextLabel = [[UILabel alloc] initWithFrame:CGRectZero];
  _detailTextLabel.font = [UIFont systemFontOfSize:13];
  [_contentView addSubview:_detailTextLabel];
  return _detailTextLabel;
}
- (void)_apxSetTitle:(NSString *)title {
  _titled = title != nil;
  self.textLabel.text = _grouped && !_footer ? title.uppercaseString : title;
  [self setNeedsLayout];
}
- (UIListContentConfiguration *)defaultContentConfiguration {
  if (_grouped)
    return _footer ? [UIListContentConfiguration groupedFooterConfiguration]
                   : [UIListContentConfiguration groupedHeaderConfiguration];
  return _footer ? [UIListContentConfiguration plainFooterConfiguration]
                 : [UIListContentConfiguration plainHeaderConfiguration];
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
      [_textLabel removeFromSuperview], [_detailTextLabel removeFromSuperview];
      _textLabel = _detailTextLabel = nil;
      _configured = [_contentConfiguration makeContentView];
      _configured.translatesAutoresizingMaskIntoConstraints = YES;
      _configured.frame = _contentView.bounds;
      _configured.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
      [_contentView addSubview:_configured];
    }
  }
  [self setNeedsLayout];
}
- (void)setBackgroundView:(UIView *)view {
  if (view == _backgroundView) return;
  [_backgroundView removeFromSuperview];
  _backgroundView = view;
  if (view) [self insertSubview:view atIndex:0];
  [self setNeedsLayout];
}
- (void)setBackgroundConfiguration:(UIBackgroundConfiguration *)c {
  _backgroundConfiguration = [c copy];
  [_fill removeFromSuperview];
  _fill = nil;
  if (c) {
    _fill = [[UIView alloc] initWithFrame:self.bounds];
    UIColor *color = c.backgroundColor;
    if (c.backgroundColorTransformer) color = c.backgroundColorTransformer(color ?: self.tintColor);
    apx_fill_background(_fill, c, color);
    _fill.layer.cornerRadius = c.cornerRadius;
    _fill.layer.borderWidth = c.strokeWidth;
    _fill.layer.borderColor = c.strokeColor.CGColor;
    [self insertSubview:_fill atIndex:0];
  }
  [self setNeedsLayout];
}
- (void)prepareForReuse {
}
- (double)_apxHeightFor:(double)width {
  width = MAX(0, width - _safe.left - _safe.right);
  double h = apx_content_height(_contentView, _configured, width);
  if (h > 0) return h;
  if (!_textLabel.text.length) return 0;
  double text = [_textLabel sizeThatFits:CGSizeMake(width - 2 * _margin, 0)].height;
  if (!_grouped) return apx_ceil(text + 7.5);  // 28 with one line
  NSDirectionalEdgeInsets m = self.defaultContentConfiguration.directionalLayoutMargins;
  return apx_ceil(text + m.top + m.bottom);
}
- (CGSize)sizeThatFits:(CGSize)size {
  return CGSizeMake(size.width, [self _apxHeightFor:size.width] ?: self.bounds.size.height);
}
- (void)layoutSubviews {
  CGRect b = self.bounds, inner = UIEdgeInsetsInsetRect(b, _safe);
  if (!CGRectEqualToRect(_contentView.frame, inner)) _contentView.frame = inner;
  UIEdgeInsets m = UIEdgeInsetsMake(8, _margin, 8, _margin);
  if (!UIEdgeInsetsEqualToEdgeInsets(_contentView.layoutMargins, m)) _contentView.layoutMargins = m;
  [super layoutSubviews];
  _backgroundView.frame = _fill.frame = b;
  if (!_textLabel) return;
  double w = MAX(0, inner.size.width - 2 * _margin), h = [_textLabel sizeThatFits:CGSizeMake(w, 0)].height;
  // Grouped titles sit near the rows they belong to, plain ones in the middle.
  double y = !_grouped ? (b.size.height - h) / 2 : _footer ? 8 : b.size.height - h - 6;
  _textLabel.frame = CGRectMake(_margin, apx_pixel(y), w, h);
  if (_detailTextLabel.text.length)
    _detailTextLabel.frame =
        CGRectMake(_margin, apx_pixel(y + h), w, [_detailTextLabel sizeThatFits:CGSizeMake(w, 0)].height);
}
@end
