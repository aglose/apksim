#import "Controls_Private.h"

@interface ApxSegment : NSObject {
 @public
  NSString *title;
  UIImage *image;
  UIAction *action;
  BOOL disabled;
  double width;
  CGSize shift;
  UIView *view;
  UILabel *label;
  UIImageView *picture, *fill;
}
@end
@implementation ApxSegment
@end

// What accessibility and the nodes list see of a segment.
@interface ApxSegmentView : UIView
@property(nonatomic, weak) ApxSegment *segment;
@property(nonatomic) BOOL on;
@end
@implementation ApxSegmentView
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel {
  ApxSegment *s = _segment;
  return s ? s->title ?: s->image.accessibilityLabel : nil;
}
- (UIAccessibilityTraits)accessibilityTraits {
  ApxSegment *s = _segment;
  return UIAccessibilityTraitButton | (_on ? UIAccessibilityTraitSelected : 0) |
         (s && s->disabled ? UIAccessibilityTraitNotEnabled : 0);
}
@end

@implementation UISegmentedControl {
  NSMutableArray<ApxSegment *> *_all;
  UIView *_plate;
  NSMutableArray<UIImageView *> *_lines;
  NSMutableDictionary<NSNumber *, NSDictionary *> *_attributes;
  NSInteger _pressed;
  NSMutableDictionary<NSNumber *, UIImage *> *_fills;     // the app's own look, by state
  NSMutableDictionary<NSString *, UIImage *> *_dividers;  // by the states to the left and right
  NSMutableDictionary<NSNumber *, NSValue *> *_moved;     // the contents, by UISegmentedControlSegment
}
- (BOOL)_apxActsOnTap { return YES; }
- (void)_apxSetUp {
  _all = [NSMutableArray array];
  _lines = [NSMutableArray array];
  _selectedSegmentIndex = _pressed = UISegmentedControlNoSegment;
  self.backgroundColor = UIColor.tertiarySystemFillColor;
  self.layer.cornerRadius = 9;
  self.clipsToBounds = YES;
  _plate = [[UIView alloc] initWithFrame:CGRectZero];
  _plate.userInteractionEnabled = NO;
  _plate.layer.cornerRadius = 7;
  _plate.layer.shadowOpacity = 0.12;
  _plate.layer.shadowRadius = 4;
  _plate.layer.shadowOffset = CGSizeMake(0, 3);
  [self addSubview:_plate];
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithItems:(NSArray *)items {
  if ((self = [self initWithFrame:CGRectZero])) {
    for (id i in items) {
      if ([i isKindOfClass:[UIImage class]]) [self insertSegmentWithImage:i atIndex:_all.count animated:NO];
      else if ([i isKindOfClass:[UIAction class]]) [self insertSegmentWithAction:i atIndex:_all.count animated:NO];
      else [self insertSegmentWithTitle:i atIndex:_all.count animated:NO];
    }
    CGSize s = [self sizeThatFits:CGSizeZero];
    self.frame = CGRectMake(0, 0, s.width, s.height);
  }
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame actions:(NSArray<UIAction *> *)actions {
  if ((self = [self initWithFrame:frame]))
    for (UIAction *a in actions) [self insertSegmentWithAction:a atIndex:_all.count animated:NO];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    for (id s in [c decodeObjectForKey:@"UISegments"]) {
      NSString *title = [s valueForKey:@"_apxNibTitle"];
      UIImage *image = [s valueForKey:@"_apxNibImage"];
      NSUInteger at = _all.count;
      if (image) [self insertSegmentWithImage:image atIndex:at animated:NO];
      else [self insertSegmentWithTitle:title ?: @"" atIndex:at animated:NO];
      if ([[s valueForKey:@"_apxNibDisabled"] boolValue]) [self setEnabled:NO forSegmentAtIndex:at];
      double width = [[s valueForKey:@"_apxNibWidth"] doubleValue];
      if (width > 0) [self setWidth:width forSegmentAtIndex:at];
    }
    if ([c containsValueForKey:@"UISelectedSegmentIndex"])
      _selectedSegmentIndex = [c decodeIntegerForKey:@"UISelectedSegmentIndex"];
    else if (_all.count) _selectedSegmentIndex = 0;
  }
  return self;
}

- (void)_apxInsertSegment:(ApxSegment *)s at:(NSUInteger)index {
  ApxSegmentView *v = [[ApxSegmentView alloc] initWithFrame:CGRectZero];
  v.segment = s;
  v.userInteractionEnabled = NO;
  s->view = v;
  s->label = [[UILabel alloc] initWithFrame:CGRectZero];
  s->label.textAlignment = NSTextAlignmentCenter;
  s->label.lineBreakMode = NSLineBreakByTruncatingTail;
  s->picture = [[UIImageView alloc] initWithFrame:CGRectZero];
  s->picture.contentMode = UIViewContentModeCenter;
  [v addSubview:s->label];
  [v addSubview:s->picture];
  [self addSubview:v];
  NSUInteger at = MIN(index, _all.count);
  [_all insertObject:s atIndex:at];
  if (_selectedSegmentIndex >= (NSInteger)at) _selectedSegmentIndex++;
  [self _apxContentChanged];
}
- (void)_apxContentChanged {
  apx_invalidate_content(self);
  [self setNeedsLayout];
}
- (void)insertSegmentWithTitle:(NSString *)title atIndex:(NSUInteger)index animated:(BOOL)animated {
  ApxSegment *s = [[ApxSegment alloc] init];
  s->title = [title copy];
  [self _apxInsertSegment:s at:index];
}
- (void)insertSegmentWithImage:(UIImage *)image atIndex:(NSUInteger)index animated:(BOOL)animated {
  ApxSegment *s = [[ApxSegment alloc] init];
  s->image = image;
  [self _apxInsertSegment:s at:index];
}
- (void)insertSegmentWithAction:(UIAction *)action atIndex:(NSUInteger)index animated:(BOOL)animated {
  ApxSegment *s = [[ApxSegment alloc] init];
  s->action = action;
  s->title = action.image ? nil : action.title;
  s->image = action.image;
  [self _apxInsertSegment:s at:index];
}
- (void)removeSegmentAtIndex:(NSUInteger)index animated:(BOOL)animated {
  if (!_all.count) return;
  index = MIN(index, _all.count - 1);
  [_all[index]->view removeFromSuperview];
  [_all removeObjectAtIndex:index];
  if (_selectedSegmentIndex == (NSInteger)index) _selectedSegmentIndex = UISegmentedControlNoSegment;
  else if (_selectedSegmentIndex > (NSInteger)index) _selectedSegmentIndex--;
  [self _apxContentChanged];
}
- (void)removeAllSegments {
  for (ApxSegment *s in _all) [s->view removeFromSuperview];
  [_all removeAllObjects];
  _selectedSegmentIndex = UISegmentedControlNoSegment;
  [self _apxContentChanged];
}
- (NSUInteger)numberOfSegments { return _all.count; }
// Past the last segment the last one is meant.
- (ApxSegment *)_apxAt:(NSUInteger)index { return _all.count ? _all[MIN(index, _all.count - 1)] : nil; }
- (void)setTitle:(NSString *)title forSegmentAtIndex:(NSUInteger)index {
  ApxSegment *s = [self _apxAt:index];
  if (!s) return;
  s->title = [title copy], s->image = nil;
  [self _apxContentChanged];
}
- (NSString *)titleForSegmentAtIndex:(NSUInteger)index {
  ApxSegment *s = [self _apxAt:index];
  return s ? s->title : nil;
}
- (void)setImage:(UIImage *)image forSegmentAtIndex:(NSUInteger)index {
  ApxSegment *s = [self _apxAt:index];
  if (!s) return;
  s->image = image, s->title = nil;
  [self _apxContentChanged];
}
- (UIImage *)imageForSegmentAtIndex:(NSUInteger)index {
  ApxSegment *s = [self _apxAt:index];
  return s ? s->image : nil;
}
- (void)setWidth:(CGFloat)width forSegmentAtIndex:(NSUInteger)index {
  ApxSegment *s = [self _apxAt:index];
  if (s) s->width = width;
  [self _apxContentChanged];
}
- (CGFloat)widthForSegmentAtIndex:(NSUInteger)index {
  ApxSegment *s = [self _apxAt:index];
  return s ? s->width : 0;
}
- (void)setContentOffset:(CGSize)offset forSegmentAtIndex:(NSUInteger)index {
  ApxSegment *s = [self _apxAt:index];
  if (s) s->shift = offset;
  [self setNeedsLayout];
}
- (CGSize)contentOffsetForSegmentAtIndex:(NSUInteger)index {
  ApxSegment *s = [self _apxAt:index];
  return s ? s->shift : CGSizeZero;
}
- (void)setEnabled:(BOOL)enabled forSegmentAtIndex:(NSUInteger)index {
  ApxSegment *s = [self _apxAt:index];
  if (s) s->disabled = !enabled;
  [self setNeedsLayout];
}
- (BOOL)isEnabledForSegmentAtIndex:(NSUInteger)index {
  ApxSegment *s = [self _apxAt:index];
  return s && !s->disabled;
}
- (void)setSelectedSegmentIndex:(NSInteger)index {
  if (index >= (NSInteger)_all.count) index = (NSInteger)_all.count - 1;
  _selectedSegmentIndex = index < 0 ? UISegmentedControlNoSegment : index;
  [self setNeedsLayout];
}
- (void)setSelectedSegmentTintColor:(UIColor *)color {
  _selectedSegmentTintColor = color;
  [self setNeedsLayout];
}
- (void)setApportionsSegmentWidthsByContent:(BOOL)byContent {
  _apportionsSegmentWidthsByContent = byContent;
  [self _apxContentChanged];
}
- (void)setTitleTextAttributes:(NSDictionary *)attributes forState:(UIControlState)state {
  if (!_attributes) _attributes = [NSMutableDictionary dictionary];
  if (attributes) _attributes[@(state)] = [attributes copy];
  else [_attributes removeObjectForKey:@(state)];
  [self _apxContentChanged];
}
- (NSDictionary *)titleTextAttributesForState:(UIControlState)state { return _attributes[@(state)]; }
// Images of the app's own replace the whole look: no plate, no rounded corners.
- (void)setBackgroundImage:(UIImage *)image forState:(UIControlState)state barMetrics:(NSInteger)metrics {
  if (metrics != UIBarMetricsDefault) return;
  if (!_fills) _fills = [NSMutableDictionary dictionary];
  if (image) _fills[@(state)] = image;
  else [_fills removeObjectForKey:@(state)];
  BOOL own = _fills.count > 0;
  if (state == UIControlStateNormal || !own) {
    self.backgroundColor = own ? UIColor.clearColor : UIColor.tertiarySystemFillColor;
    self.layer.cornerRadius = own ? 0 : 9;
  }
  [self setNeedsLayout];
}
- (UIImage *)backgroundImageForState:(UIControlState)state barMetrics:(NSInteger)metrics {
  return metrics == UIBarMetricsDefault ? _fills[@(state)] : nil;
}
- (void)setContentPositionAdjustment:(UIOffset)by
                      forSegmentType:(UISegmentedControlSegment)type
                          barMetrics:(NSInteger)metrics {
  if (metrics != UIBarMetricsDefault) return;
  if (!_moved) _moved = [NSMutableDictionary dictionary];
  _moved[@(type)] = [NSValue valueWithUIOffset:by];
  [self setNeedsLayout];
}
- (UIOffset)contentPositionAdjustmentForSegmentType:(UISegmentedControlSegment)type barMetrics:(NSInteger)metrics {
  return metrics == UIBarMetricsDefault ? _moved[@(type)].UIOffsetValue : UIOffsetZero;
}
- (UIOffset)_apxMoved:(NSUInteger)index {
  UISegmentedControlSegment type = _all.count == 1         ? UISegmentedControlSegmentAlone
                                   : index == 0            ? UISegmentedControlSegmentLeft
                                   : index + 1 < _all.count ? UISegmentedControlSegmentCenter
                                                           : UISegmentedControlSegmentRight;
  return (_moved[@(type)] ?: _moved[@(UISegmentedControlSegmentAny)]).UIOffsetValue;
}
static NSString *between(UIControlState left, UIControlState right) {
  return [NSString stringWithFormat:@"%lu,%lu", (unsigned long)left, (unsigned long)right];
}
- (void)setDividerImage:(UIImage *)image
    forLeftSegmentState:(UIControlState)left
      rightSegmentState:(UIControlState)right
             barMetrics:(NSInteger)metrics {
  if (metrics != UIBarMetricsDefault) return;
  if (!_dividers) _dividers = [NSMutableDictionary dictionary];
  if (image) _dividers[between(left, right)] = image;
  else [_dividers removeObjectForKey:between(left, right)];
  [self setNeedsLayout];
}
- (UIImage *)dividerImageForLeftSegmentState:(UIControlState)left
                           rightSegmentState:(UIControlState)right
                                  barMetrics:(NSInteger)metrics {
  return metrics == UIBarMetricsDefault ? _dividers[between(left, right)] : nil;
}
- (UIImage *)_apxFillOf:(ApxSegment *)s on:(BOOL)on {
  UIImage *normal = _fills[@(UIControlStateNormal)];
  if (s->disabled || !self.enabled) return _fills[@(UIControlStateDisabled)] ?: normal;
  return on ? _fills[@(UIControlStateSelected)] ?: _fills[@(UIControlStateHighlighted)] ?: normal : normal;
}

- (NSDictionary *)_apxAttributes:(BOOL)on enabled:(BOOL)enabled {
  NSMutableDictionary *a = [NSMutableDictionary dictionary];
  a[NSFontAttributeName] = [UIFont systemFontOfSize:13 weight:on ? UIFontWeightSemibold : UIFontWeightMedium];
  a[NSForegroundColorAttributeName] = enabled ? UIColor.labelColor : UIColor.tertiaryLabelColor;
  [a addEntriesFromDictionary:_attributes[@(UIControlStateNormal)] ?: @{}];
  if (on) [a addEntriesFromDictionary:_attributes[@(UIControlStateSelected)] ?: @{}];
  if (!enabled) [a addEntriesFromDictionary:_attributes[@(UIControlStateDisabled)] ?: @{}];
  return a;
}
- (double)_apxContentWidth:(ApxSegment *)s {
  if (s->image) return s->image.size.width + 20;
  double w = 0;
  for (int on = 0; on < 2; on++)
    w = MAX(w, [s->title ?: @"" sizeWithAttributes:[self _apxAttributes:on enabled:YES]].width);
  return ceil(w) + 20;
}
- (CGSize)intrinsicContentSize {
  double widest = 0, sum = 0, fixed = 0;
  NSUInteger loose = 0;
  for (ApxSegment *s in _all) {
    if (s->width > 0) {
      fixed += s->width;
      continue;
    }
    double w = [self _apxContentWidth:s];
    widest = MAX(widest, w), sum += w, loose++;
  }
  return CGSizeMake(fixed + (_apportionsSegmentWidthsByContent ? sum : widest * loose) + MAX(0, (double)_all.count - 1),
                    31);
}
// Its frame has a point below what it aligns by.
- (UIEdgeInsets)alignmentRectInsets { return UIEdgeInsetsMake(0, 0, 1, 0); }
- (CGSize)sizeThatFits:(CGSize)size {
  CGSize own = self.intrinsicContentSize;
  return CGSizeMake(own.width, own.height + 1);
}

- (void)_apxFrames:(CGRect *)out {
  NSUInteger n = _all.count;
  double total = self.bounds.size.width, fixed = 0, sum = 0;
  for (ApxSegment *s in _all) {
    if (s->width > 0) fixed += s->width;
    else sum += _apportionsSegmentWidthsByContent ? [self _apxContentWidth:s] : 1;
  }
  double x = 0;
  BOOL rtl = apx_right_to_left(self);
  for (NSUInteger i = 0; i < n; i++) {
    ApxSegment *s = _all[i];
    double part = _apportionsSegmentWidthsByContent ? [self _apxContentWidth:s] : 1;
    double w = s->width > 0 ? s->width : MAX(0, total - fixed) * part / MAX(sum, 1e-9);
    out[i] = CGRectMake(rtl ? total - x - w : x, 0, w, self.bounds.size.height);
    x += w;
  }
}
- (void)layoutSubviews {
  [super layoutSubviews];
  NSUInteger n = _all.count;
  CGRect frames[n + 1];
  [self _apxFrames:frames];
  NSInteger shown = _momentary ? _pressed : _selectedSegmentIndex;
  BOOL own = _fills.count > 0;
  _plate.hidden = shown < 0 || own;
  _plate.backgroundColor =
      _selectedSegmentTintColor ?: [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *t) {
        return t.userInterfaceStyle == UIUserInterfaceStyleDark
                   ? [UIColor colorWithRed:0.39 green:0.39 blue:0.4 alpha:1]
                   : UIColor.whiteColor;
      }];
  if (shown >= 0) _plate.frame = CGRectInset(frames[shown], 2, 2);
  while (_lines.count + 1 < n) {
    UIImageView *line = [[UIImageView alloc] initWithFrame:CGRectZero];
    line.userInteractionEnabled = NO;
    [self insertSubview:line atIndex:0];
    [_lines addObject:line];
  }
  for (NSUInteger i = 0; i < _lines.count; i++) {
    BOOL there = i + 1 < n && shown != (NSInteger)i && shown != (NSInteger)i + 1;
    _lines[i].hidden = !there;
    double x = i + 1 < n ? MAX(frames[i].origin.x, frames[i + 1].origin.x) : 0;
    UIImage *image = nil;
    if (_dividers.count && i + 1 < n) {
      UIControlState left = shown == (NSInteger)i ? UIControlStateSelected : UIControlStateNormal,
                     right = shown == (NSInteger)i + 1 ? UIControlStateSelected : UIControlStateNormal;
      image = _dividers[between(left, right)] ?: _dividers[between(0, 0)];
      _lines[i].hidden = NO;
    }
    _lines[i].image = image;
    _lines[i].backgroundColor = image || _dividers.count ? nil : UIColor.separatorColor;
    if (image) _lines[i].frame = CGRectMake(x - image.size.width / 2, 0, image.size.width, self.bounds.size.height);
    else if (there) _lines[i].frame = CGRectMake(x, 7, 1, self.bounds.size.height - 14);
    if (image) [self bringSubviewToFront:_lines[i]];
  }
  for (NSUInteger i = 0; i < n; i++) {
    ApxSegment *s = _all[i];
    BOOL on = (NSInteger)i == shown, enabled = !s->disabled && self.enabled;
    s->view.frame = frames[i];
    ((ApxSegmentView *)s->view).on = (NSInteger)i == _selectedSegmentIndex;
    if (own && !s->fill) [s->view insertSubview:s->fill = [[UIImageView alloc] initWithFrame:CGRectZero] atIndex:0];
    s->fill.frame = s->view.bounds;
    s->fill.image = own ? [self _apxFillOf:s on:on] : nil;
    UIOffset moved = [self _apxMoved:i];
    CGRect inside =
        CGRectOffset(s->view.bounds, s->shift.width + moved.horizontal, s->shift.height + moved.vertical);
    NSDictionary *a = [self _apxAttributes:on enabled:enabled];
    s->label.hidden = s->image != nil;
    s->picture.hidden = s->image == nil;
    s->label.frame = CGRectInset(inside, 5, 0);
    if (!s->image) s->label.attributedText = [[NSAttributedString alloc] initWithString:s->title ?: @"" attributes:a];
    s->picture.frame = inside;
    s->picture.image = s->image;
    s->picture.tintColor = a[NSForegroundColorAttributeName];
  }
}

- (NSInteger)_apxSegmentAt:(CGPoint)p {
  CGRect frames[_all.count + 1];
  [self _apxFrames:frames];
  for (NSUInteger i = 0; i < _all.count; i++)
    if (p.x >= frames[i].origin.x && p.x < CGRectGetMaxX(frames[i]))
      return _all[i]->disabled ? UISegmentedControlNoSegment : (NSInteger)i;
  return UISegmentedControlNoSegment;
}
- (BOOL)beginTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  _pressed = [self _apxSegmentAt:[touch locationInView:self]];
  if (_momentary) [self setNeedsLayout];
  return _pressed >= 0;
}
- (BOOL)continueTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event { return YES; }
- (void)endTrackingWithTouch:(UITouch *)touch withEvent:(UIEvent *)event {
  CGPoint p = [touch locationInView:self];
  NSInteger at = p.y > -30 && p.y < self.bounds.size.height + 30 ? [self _apxSegmentAt:p] : UISegmentedControlNoSegment;
  _pressed = UISegmentedControlNoSegment;
  if (at >= 0 && (_momentary || at != _selectedSegmentIndex)) {
    _selectedSegmentIndex = at;
    [self setNeedsLayout];
    if (self.window && !_momentary) [UIView animateWithDuration:0.2 animations:^{ [self layoutIfNeeded]; }];
    [_all[(NSUInteger)at]->action _apxPerformWithSender:self];
    apx_send_value_changed(self);
    if (_momentary) _selectedSegmentIndex = UISegmentedControlNoSegment;
  }
  [self setNeedsLayout];
}
- (void)cancelTrackingWithEvent:(UIEvent *)event {
  _pressed = UISegmentedControlNoSegment;
  [self setNeedsLayout];
}
- (BOOL)isAccessibilityElement { return NO; }
@end
