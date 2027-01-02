#import "Collection_Private.h"
#import "UIKitCore_Private.h"
#include <math.h>

@interface UIListContentView (ApxWidth)
- (double)_apxTextWidth;
@end
CGSize apx_fitting_size(UIView *content, UIView *configured, CGSize size, BOOL fitsWidth, BOOL fitsHeight) {
  UIView *v = configured && !apx_has_constraints(content) ? configured : content;
  if (!v || (!fitsWidth && !fitsHeight)) return size;
  CGSize fit;
  if ([v isKindOfClass:[UIListContentView class]]) {
    // Text fills what it is given. GUESS: an estimate that is too narrow for it grows, as a published app's headers want.
    if (fitsWidth) size.width = MAX(size.width, [(UIListContentView *)v _apxTextWidth]);
    if (fitsWidth) return CGSizeMake(size.width, [v sizeThatFits:size].height);
    fit = [v sizeThatFits:size];
  } else if (apx_has_constraints(v) || v == configured) {
    fit = [v systemLayoutSizeFittingSize:size
             withHorizontalFittingPriority:fitsWidth ? UILayoutPriorityFittingSizeLevel : UILayoutPriorityRequired
                   verticalFittingPriority:fitsHeight ? UILayoutPriorityFittingSizeLevel : UILayoutPriorityRequired];
  } else {
    return size;
  }
  if (!fitsWidth || fit.width <= 0) fit.width = size.width;
  if (!fitsHeight || fit.height <= 0) fit.height = size.height;
  return fit;
}

@implementation UICollectionReusableView
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _reuseIdentifier = [[c decodeObjectForKey:@"UIReuseIdentifier"] copy];
  return self;
}
- (NSString *)reuseIdentifier { return _reuseIdentifier; }
- (void)prepareForReuse {}
- (void)applyLayoutAttributes:(UICollectionViewLayoutAttributes *)attributes {}
- (void)willTransitionFromLayout:(UICollectionViewLayout *)from toLayout:(UICollectionViewLayout *)to {}
- (void)didTransitionFromLayout:(UICollectionViewLayout *)from toLayout:(UICollectionViewLayout *)to {}
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)a {
  BOOL either = !a->_fitsWidth && !a->_fitsHeight;  // a layout of the app's own
  CGSize s = apx_fitting_size(self, nil, a.size, a->_fitsWidth || either, a->_fitsHeight || either);
  if (CGSizeEqualToSize(s, a.size)) return a;
  a = [a copy];
  CGPoint origin = a.frame.origin;
  a.frame = (CGRect){origin, s};
  return a;
}
- (void)_apxConfigure {}
// Only what differs from what the layout said last: an app may have hidden the view itself since then.
- (void)_apxApply:(UICollectionViewLayoutAttributes *)a {
  UICollectionViewLayoutAttributes *old = _attributes;
  _attributes = a;
  if (old == a || [old isEqual:a]) return;
  self.hidden = a->_hidden;
  self.alpha = a->_alpha;
  if (a->_turned || (old && old->_turned) || !CATransform3DIsIdentity(self.transform3D))
    self.transform3D = a->_transform3D;
  [self applyLayoutAttributes:a];
}
@end

@interface _UICollectionViewCellContentView : UIView
@end
@implementation _UICollectionViewCellContentView
@end

@implementation UICollectionViewCell {
  UIView<UIContentView> *_configured;  // the content view, when a configuration made it
  UIView *_fill;
  BOOL _needsConfiguration, _configuring, _expanded;
}
@synthesize contentView = _contentView;
- (void)_apxSetUp {
  _contentView = [[_UICollectionViewCellContentView alloc] initWithFrame:self.bounds];
  _contentView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self addSubview:_contentView];
  _automaticallyUpdatesContentConfiguration = _automaticallyUpdatesBackgroundConfiguration = YES;
  _needsConfiguration = YES;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    UIView *content = [c decodeObjectForKey:@"UIContentView"];
    [self _apxSetUp];
    if (content && content != self) {
      [_contentView removeFromSuperview];
      _contentView = content;
      content.frame = self.bounds;
      content.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
      if (content.superview != self) [self addSubview:content];
    }
    UIView *back = [c decodeObjectForKey:@"UIBackgroundView"],
           *lit = [c decodeObjectForKey:@"UISelectedBackgroundView"];
    if (back) self.backgroundView = back;
    if (lit) self.selectedBackgroundView = lit;
  }
  return self;
}
- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)a {
  BOOL either = !a->_fitsWidth && !a->_fitsHeight;
  CGSize s = [self _apxSizeFor:a.size width:a->_fitsWidth || either height:a->_fitsHeight || either];
  if (CGSizeEqualToSize(s, a.size)) return a;
  a = [a copy];
  CGPoint origin = a.frame.origin;
  a.frame = (CGRect){origin, s};
  return a;
}
- (UIView *)_apxConfigured { return _configured; }
- (CGSize)_apxSizeFor:(CGSize)size width:(BOOL)fitsWidth height:(BOOL)fitsHeight {
  if (apx_has_constraints(self)) return apx_fitting_size(self, nil, size, fitsWidth, fitsHeight);
  return apx_fitting_size(_contentView, _configured, size, fitsWidth, fitsHeight);
}
- (CGSize)systemLayoutSizeFittingSize:(CGSize)size
        withHorizontalFittingPriority:(UILayoutPriority)across
              verticalFittingPriority:(UILayoutPriority)down {
  [self _apxConfigure];
  UIView *v = apx_has_constraints(self) ? nil : _contentView;
  if (!v)
    return [super systemLayoutSizeFittingSize:size withHorizontalFittingPriority:across verticalFittingPriority:down];
  return [v systemLayoutSizeFittingSize:size withHorizontalFittingPriority:across verticalFittingPriority:down];
}

// ---- Configurations ----

- (UICellConfigurationState *)configurationState {
  UICellConfigurationState *s = [[UICellConfigurationState alloc] init];
  s.selected = _selected, s.highlighted = _highlighted, s.disabled = !self.userInteractionEnabled;
  s.editing = _attributes && [_collection _apxEdits:_attributes->_indexPath], s.expanded = _expanded;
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
  UICellConfigurationState *state = self.configurationState;
  [self updateConfigurationUsingState:state];
  [self _apxDressFor:state];
  _configuring = NO;
}
- (void)_apxDressFor:(UICellConfigurationState *)state {}
- (void)_apxChanged {
  if (_configuring) return [self setNeedsLayout];
  [self setNeedsUpdateConfiguration];
  [_collection _apxRefit:self];
}
- (void)updateConfigurationUsingState:(UICellConfigurationState *)state {
  if (_automaticallyUpdatesContentConfiguration && _contentConfiguration)
    self.contentConfiguration = [_contentConfiguration updatedConfigurationForState:state];
  if (_automaticallyUpdatesBackgroundConfiguration && _backgroundConfiguration)
    [self _apxSetBackground:[_backgroundConfiguration updatedConfigurationForState:state]];
  if (_configurationUpdateHandler) _configurationUpdateHandler(self, state);
}
- (void)setConfigurationUpdateHandler:(UICollectionViewCellConfigurationUpdateHandler)handler {
  _configurationUpdateHandler = [handler copy];
  [self setNeedsUpdateConfiguration];
}
- (void)setContentConfiguration:(id<UIContentConfiguration>)c {
  id<UIContentConfiguration> old = _contentConfiguration;
  _contentConfiguration = [(id)c copy];
  if (c && _configured && apx_same_kind(c, old)) {
    apx_configure(_configured, _contentConfiguration);
  } else {
    UIView *now = c ? [_contentConfiguration makeContentView] : nil;
    if (!now && !_configured) return;
    if (!now) now = [[UIView alloc] initWithFrame:CGRectZero];
    now.translatesAutoresizingMaskIntoConstraints = YES;
    now.frame = _contentView.frame;
    now.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self insertSubview:now aboveSubview:_contentView];
    [_contentView removeFromSuperview];
    _contentView = now;
    _configured = c ? (id)now : nil;
  }
  [self setNeedsLayout];
  if (!_configuring) [_collection _apxRefit:self];
}
- (void)_apxContentSizeChanged { [_collection _apxRefit:self]; }
- (UIBackgroundConfiguration *)defaultBackgroundConfiguration { return [UIBackgroundConfiguration clearConfiguration]; }
- (void)setBackgroundConfiguration:(UIBackgroundConfiguration *)c { [self _apxSetBackground:c]; }
- (void)_apxSetBackground:(UIBackgroundConfiguration *)c {  // by the cell itself, which a list's cell tells from the app's
  _backgroundConfiguration = [c copy];
  if (!c) {
    [_fill removeFromSuperview];
    _fill = nil;
    return;
  }
  if (!_fill) {
    _fill = [[UIView alloc] initWithFrame:self.bounds];
    [self insertSubview:_fill atIndex:0];
  }
  UIColor *color = c.backgroundColor;
  if (c.backgroundColorTransformer) color = c.backgroundColorTransformer(color ?: self.tintColor);
  _fill.userInteractionEnabled = c.customView != nil;
  apx_fill_background(_fill, c, color);
  [self setNeedsLayout];
}

// ---- State ----

static void light(UIView *v, BOOL on) {
  for (UIView *s in v.subviews) {
    if (s.userInteractionEnabled || [s isKindOfClass:[UIControl class]]) continue;
    if ([s respondsToSelector:@selector(setHighlighted:)]) [(UILabel *)s setHighlighted:on];
    light(s, on);
  }
}
- (void)_apxStateChanged {
  BOOL lit = _selected || _highlighted;
  _selectedBackgroundView.alpha = lit ? 1 : 0;
  light(_contentView, lit);
  [self setNeedsUpdateConfiguration];
}
- (void)setSelected:(BOOL)selected {
  if (selected == _selected) return;
  _selected = selected;
  [self _apxStateChanged];
}
- (void)setHighlighted:(BOOL)highlighted {
  if (highlighted == _highlighted) return;
  _highlighted = highlighted;
  [self _apxStateChanged];
}
- (void)setBackgroundView:(UIView *)view {
  if (view == _backgroundView) return;
  [_backgroundView removeFromSuperview];
  _backgroundView = view;
  if (!view) return;
  view.frame = self.bounds;
  view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  [self insertSubview:view atIndex:_fill ? 1 : 0];
}
- (void)setSelectedBackgroundView:(UIView *)view {
  if (view == _selectedBackgroundView) return;
  [_selectedBackgroundView removeFromSuperview];
  _selectedBackgroundView = view;
  if (!view) return;
  view.frame = self.bounds;
  view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
  view.alpha = _selected || _highlighted ? 1 : 0;
  [self insertSubview:view belowSubview:_contentView];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  [self _apxConfigure];
  if (!_fill) return;
  UIBackgroundConfiguration *c = _backgroundConfiguration;
  NSDirectionalEdgeInsets i = c.backgroundInsets;
  BOOL rtl = apx_right_to_left(self);
  CGRect f = UIEdgeInsetsInsetRect(self.bounds, UIEdgeInsetsMake(i.top, rtl ? i.trailing : i.leading, i.bottom,
                                                                 rtl ? i.leading : i.trailing));
  _fill.frame = f;
  CALayer *l = _fill.layer;
  l.cornerRadius = MIN(c.cornerRadius, MIN(f.size.width, f.size.height) / 2);
  l.borderWidth = c.strokeColor ? c.strokeWidth : 0;
  l.borderColor = [(c.strokeColor ?: self.tintColor) resolvedColorWithTraitCollection:self.traitCollection].CGColor;
}
- (void)_apxPlaceFill:(double)shift {
  _backgroundView.frame = _selectedBackgroundView.frame = CGRectOffset(self.bounds, shift, 0);
  if (shift) _fill.frame = CGRectOffset(_fill.frame, shift, 0);
}
- (void)_apxSetExpanded:(BOOL)expanded {
  if (expanded == _expanded) return;
  _expanded = expanded;
  [self setNeedsUpdateConfiguration];
}
@end
