// Wheels: one scroll view for each component. Rows are laid out flat in it (row times height) and shown as on a drum,
// so they are moved and squeezed at every step; only those that show exist.
#import "Pickers_Private.h"
#include <math.h>

static const double ROW = 32, HEIGHT = 216, MARGIN = 9;

@interface ApxWheelRow : UIView
@property(nonatomic) NSInteger row;
@property(nonatomic, strong) UIView *content;
@end
@implementation ApxWheelRow
- (void)setContent:(UIView *)content {
  [_content removeFromSuperview];
  _content = content;
  if (content) [self addSubview:content];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  CGSize s = _content.bounds.size;
  if (s.width <= 0 || s.height <= 0 || [_content isKindOfClass:[UILabel class]])
    s = b.size;  // else as large as the app made it
  _content.bounds = (CGRect){_content.bounds.origin, s};
  _content.center = CGPointMake(CGRectGetMidX(b), CGRectGetMidY(b));
}
@end

@class ApxWheel;
@interface UIPickerView ()
- (UIView *)_apxContentFor:(NSInteger)row wheel:(ApxWheel *)wheel reusing:(UIView *)old;
- (void)_apxWheel:(ApxWheel *)wheel chose:(NSInteger)row;
- (NSString *)_apxTitleOf:(NSInteger)row component:(NSInteger)component;
@end

@interface ApxWheel : UIScrollView <UIScrollViewDelegate>
@property(nonatomic, weak) UIPickerView *picker;
@property(nonatomic) NSInteger component, count, selected;
@property(nonatomic) CGFloat rowHeight;
- (void)turnTo:(NSInteger)row animated:(BOOL)animated byUser:(BOOL)user;
- (void)reload;
- (ApxWheelRow *)visible:(NSInteger)row;
@end
@implementation ApxWheel {
  NSMutableArray<ApxWheelRow *> *_rows;
  NSMutableArray<UIView *> *_spare;
  BOOL _byUser;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _rows = [NSMutableArray array];
    _spare = [NSMutableArray array];
    _rowHeight = ROW;
    self.delegate = self;
    self.showsVerticalScrollIndicator = self.showsHorizontalScrollIndicator = NO;
    self.alwaysBounceVertical = YES;
    self.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.decelerationRate = 0.994;
    self.scrollsToTop = self.transfersVerticalScrollingToParent = NO;
    [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
  }
  return self;
}
- (double)offsetOf:(NSInteger)row { return row * _rowHeight; }
- (NSInteger)rowAt:(double)offset { return MAX(0, MIN(_count - 1, (NSInteger)lround(offset / _rowHeight))); }
- (BOOL)rests { return !self.dragging && !self.decelerating && !_byUser; }

- (void)reload {
  for (ApxWheelRow *r in _rows) {
    if (r.content) [_spare addObject:r.content];
    [r removeFromSuperview];
  }
  [_rows removeAllObjects];
  _selected = MAX(0, MIN(_selected, _count - 1));
  [self place];
}
- (void)refresh {
  for (ApxWheelRow *r in _rows) {
    UIView *new = [_picker _apxContentFor:r.row wheel:self reusing:r.content];
    if (new != r.content) r.content = new;
  }
}
- (void)place {  // after the number of rows or the size changed
  CGSize b = self.bounds.size;
  self.contentSize = CGSizeMake(b.width, _count * _rowHeight + b.height - _rowHeight);
  if ([self rests]) self.contentOffset = CGPointMake(0, [self offsetOf:_selected]);
  [self setNeedsLayout];
}
- (void)setFrame:(CGRect)frame {
  BOOL same = CGSizeEqualToSize(frame.size, self.frame.size);
  [super setFrame:frame];
  if (!same) [self place];
}
// The drum: a row that is d further than the middle is seen at an angle of d / radius.
- (double)radius { return self.bounds.size.height / 2; }
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  double radius = [self radius], top = b.origin.y;
  if (radius <= 0 || _rowHeight <= 0) return;
  NSInteger reach = (NSInteger)floor(radius * 1.35 / _rowHeight), middle = (NSInteger)lround(top / _rowHeight);
  NSInteger first = MAX(0, middle - reach), last = MIN(_count - 1, middle + reach);
  for (NSUInteger i = _rows.count; i-- > 0;) {
    ApxWheelRow *r = _rows[i];
    if (r.row >= first && r.row <= last) continue;
    if (r.content) [_spare addObject:r.content];
    r.content = nil;
    [r removeFromSuperview];
    [_rows removeObjectAtIndex:i];
  }
  for (NSInteger row = first; row <= last; row++) {
    ApxWheelRow *r = [self visible:row];
    if (!r) {
      r = [[ApxWheelRow alloc] initWithFrame:CGRectMake(0, 0, b.size.width, _rowHeight)];
      r.row = row;
      UIView *old = _spare.lastObject;
      if (old) [_spare removeLastObject];
      r.content = [_picker _apxContentFor:row wheel:self reusing:old];
      [self addSubview:r];
      [_rows addObject:r];
    }
    double d = row * _rowHeight - top, angle = d / radius;
    r.bounds = CGRectMake(0, 0, b.size.width, _rowHeight);
    r.center = CGPointMake(CGRectGetMidX(b), top + radius + radius * sin(angle));
    r.transform = CGAffineTransformMakeScale(1, MAX(0.05, cos(angle)));
    double away = fabs(d) / _rowHeight;
    r.alpha = away < 0.5 ? 1 : MAX(0.1, cos(angle) * 0.6);
  }
}
- (ApxWheelRow *)visible:(NSInteger)row {
  for (ApxWheelRow *r in _rows)
    if (r.row == row) return r;
  return nil;
}

// ---- Turning ----

- (void)turnTo:(NSInteger)row animated:(BOOL)animated byUser:(BOOL)user {
  if (_count <= 0) return;
  row = MAX(0, MIN(_count - 1, row));
  if (!user) _selected = row;
  _byUser = user;
  CGPoint to = CGPointMake(0, [self offsetOf:row]);
  if (fabs(to.y - self.contentOffset.y) < 0.01) {
    [self settle];
    return;
  }
  [self setContentOffset:to animated:animated];
  if (!animated) [self settle];
}
- (void)settle {
  BOOL user = _byUser;
  _byUser = NO;
  if (!user) return;
  NSInteger row = [self rowAt:self.contentOffset.y];
  if (row == _selected || _count <= 0) return;
  _selected = row;
  [_picker _apxWheel:self chose:row];
}
- (void)tapped:(UITapGestureRecognizer *)tap {
  double y = [tap locationInView:self].y - self.contentOffset.y - [self radius], radius = [self radius];
  double d = radius * asin(MAX(-1, MIN(1, y / radius)));
  [self turnTo:[self rowAt:self.contentOffset.y + d] animated:YES byUser:YES];
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)s { _byUser = YES; }
- (void)scrollViewWillEndDragging:(UIScrollView *)s
                     withVelocity:(CGPoint)velocity
              targetContentOffset:(inout CGPoint *)target {
  target->y = [self offsetOf:[self rowAt:target->y]];
}
- (void)scrollViewDidEndDragging:(UIScrollView *)s willDecelerate:(BOOL)decelerate {
  if (!decelerate) [self snap];
}
- (void)scrollViewDidEndDecelerating:(UIScrollView *)s {
  if (!self.tracking) [self snap];  // else a finger has stopped it
}
- (void)scrollViewDidEndScrollingAnimation:(UIScrollView *)s { [self snap]; }
- (void)snap {
  double to = [self offsetOf:[self rowAt:self.contentOffset.y]];
  if (fabs(to - self.contentOffset.y) < 0.5) [self settle];
  else [self setContentOffset:CGPointMake(0, to) animated:YES];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  [super touchesEnded:touches withEvent:event];
  if (_byUser && !self.dragging && !self.decelerating) [self snap];
}

// ---- Accessibility: one adjustable element for the wheel, and the rows that show ----

- (BOOL)isAccessibilityElement { return YES; }
- (UIAccessibilityTraits)accessibilityTraits { return UIAccessibilityTraitAdjustable; }
- (NSString *)accessibilityValue { return _count > 0 ? [_picker _apxTitleOf:_selected component:_component] : nil; }
- (void)accessibilityIncrement { [self turnTo:_selected + 1 animated:NO byUser:YES]; }
- (void)accessibilityDecrement { [self turnTo:_selected - 1 animated:NO byUser:YES]; }
@end

@implementation UIPickerView {
  NSMutableArray<ApxWheel *> *_wheels;
  UIView *_bar;
  BOOL _loaded;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if (CGRectIsEmpty(frame)) frame.size = CGSizeMake(frame.size.width ?: 320, frame.size.height ?: HEIGHT);
  if ((self = [super initWithFrame:frame])) [self _apxSetUp];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    _dataSource = [c decodeObjectForKey:@"UIPickerViewDataSource"] ?: [c decodeObjectForKey:@"UIDataSource"];
    _delegate = [c decodeObjectForKey:@"UIPickerViewDelegate"] ?: [c decodeObjectForKey:@"UIDelegate"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c { [super encodeWithCoder:c]; }
- (void)_apxSetUp {
  _wheels = [NSMutableArray array];
  _showsSelectionIndicator = YES;
  self.clipsToBounds = YES;
  _bar = [[UIView alloc] initWithFrame:CGRectZero];
  _bar.backgroundColor = UIColor.tertiarySystemFillColor;
  _bar.layer.cornerRadius = 8;
  _bar.userInteractionEnabled = NO;
  [self addSubview:_bar];
}
- (void)setDataSource:(id<UIPickerViewDataSource>)source {
  _dataSource = source;
  [self _apxForget];
}
- (void)setDelegate:(id<UIPickerViewDelegate>)delegate {
  _delegate = delegate;
  [self _apxForget];
}
- (void)_apxForget {
  _loaded = NO;
  [self setNeedsLayout];
}
- (void)_apxLoad {
  if (_loaded || !_dataSource) return;
  _loaded = YES;
  [self reloadAllComponents];
}
- (ApxWheel *)_apxWheelAt:(NSInteger)component {
  [self _apxLoad];
  if (component < 0 || component >= (NSInteger)_wheels.count) return nil;
  return _wheels[(NSUInteger)component];
}

- (NSInteger)numberOfComponents {
  [self _apxLoad];
  return (NSInteger)_wheels.count;
}
- (NSInteger)numberOfRowsInComponent:(NSInteger)component { return [self _apxWheelAt:component].count; }
- (CGSize)rowSizeForComponent:(NSInteger)component {
  ApxWheel *w = [self _apxWheelAt:component];
  if (w && w.bounds.size.width <= 0) [self layoutIfNeeded];
  return CGSizeMake(w.bounds.size.width, w.rowHeight);
}
- (UIView *)viewForRow:(NSInteger)row forComponent:(NSInteger)component {
  return [[self _apxWheelAt:component] visible:row].content;
}
- (NSInteger)selectedRowInComponent:(NSInteger)component {
  ApxWheel *w = [self _apxWheelAt:component];
  return w && w.count > 0 ? w.selected : -1;
}
- (void)selectRow:(NSInteger)row inComponent:(NSInteger)component animated:(BOOL)animated {
  [[self _apxWheelAt:component] turnTo:row animated:animated && self.window byUser:NO];
}
- (void)reloadAllComponents {
  _loaded = _dataSource != nil;
  NSInteger n = [_dataSource numberOfComponentsInPickerView:self];
  while ((NSInteger)_wheels.count > n) {
    [_wheels.lastObject removeFromSuperview];
    [_wheels removeLastObject];
  }
  while ((NSInteger)_wheels.count < n) {
    ApxWheel *w = [[ApxWheel alloc] initWithFrame:CGRectZero];
    w.picker = self;
    w.component = (NSInteger)_wheels.count;
    [_wheels addObject:w];
    [self addSubview:w];
  }
  for (NSInteger i = 0; i < n; i++) [self reloadComponent:i];
  [self setNeedsLayout];
}
- (void)reloadComponent:(NSInteger)component {
  if (!_loaded) {
    [self _apxLoad];
    return;
  }
  ApxWheel *w = [self _apxWheelAt:component];
  if (!w) return;
  id<UIPickerViewDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(pickerView:rowHeightForComponent:)])
    w.rowHeight = [d pickerView:self rowHeightForComponent:component] ?: ROW;
  w.count = [_dataSource pickerView:self numberOfRowsInComponent:component];
  [w reload];
  [self setNeedsLayout];
}

- (CGSize)intrinsicContentSize { return CGSizeMake(320, HEIGHT); }
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeMake(320, HEIGHT); }
- (void)layoutSubviews {
  [super layoutSubviews];
  [self _apxLoad];
  CGRect b = self.bounds;
  b.size.height -=
      MIN(self.safeAreaInsets.bottom, MAX(0, b.size.height - 100));  // above the home indicator, as an input view
  NSUInteger n = _wheels.count;
  if (!n) return;
  double room = MAX(0, b.size.width - 2 * MARGIN), total = 0, widths[n];
  id<UIPickerViewDelegate> d = _delegate;
  BOOL own = [d respondsToSelector:@selector(pickerView:widthForComponent:)];
  for (NSUInteger i = 0; i < n; i++) {
    widths[i] = own ? [d pickerView:self widthForComponent:(NSInteger)i] : 0;
    if (widths[i] <= 0) widths[i] = room / n;
    total += widths[i];
  }
  double squeeze = total > b.size.width && total > 0 ? b.size.width / total : 1;
  double x = CGRectGetMidX(b) - total * squeeze / 2, high = ROW;
  for (NSUInteger i = 0; i < n; i++) {
    double w = widths[i] * squeeze;
    CGRect frame = CGRectMake(apx_pixel(x), b.origin.y, apx_pixel(w), b.size.height);
    if (!CGRectEqualToRect(_wheels[i].frame, frame)) _wheels[i].frame = frame;
    high = MAX(i ? high : 0, _wheels[i].rowHeight);
    x += w;
  }
  _bar.frame = CGRectMake(b.origin.x + MARGIN, apx_pixel(CGRectGetMidY(b) - high / 2), room, high);
}

- (UIView *)_apxContentFor:(NSInteger)row wheel:(ApxWheel *)wheel reusing:(UIView *)old {
  id<UIPickerViewDelegate> d = _delegate;
  NSInteger component = wheel.component;
  if ([d respondsToSelector:@selector(pickerView:viewForRow:forComponent:reusingView:)])
    return [d pickerView:self viewForRow:row forComponent:component reusingView:old];
  UILabel *l = [old isKindOfClass:[UILabel class]] ? (UILabel *)old : nil;
  if (!l) {
    l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.adjustsFontSizeToFitWidth = YES;
    l.minimumScaleFactor = 0.5;
  }
  l.font = [UIFont systemFontOfSize:23];
  l.textColor = UIColor.labelColor;
  l.textAlignment = NSTextAlignmentCenter;
  NSAttributedString *rich = nil;
  if ([d respondsToSelector:@selector(pickerView:attributedTitleForRow:forComponent:)])
    rich = [d pickerView:self attributedTitleForRow:row forComponent:component];
  if (rich) {
    NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:rich.string attributes:@{
      NSFontAttributeName : l.font, NSForegroundColorAttributeName : UIColor.labelColor}];
    [rich enumerateAttributesInRange:NSMakeRange(0, rich.length) options:0
                          usingBlock:^(NSDictionary<NSAttributedStringKey, id> *a, NSRange range, BOOL *stop) {
      [s addAttributes:a range:range];
    }];
    l.attributedText = s;
    if (![rich.string length] || ![rich attribute:NSParagraphStyleAttributeName atIndex:0 effectiveRange:NULL])
      l.textAlignment = NSTextAlignmentCenter;
  } else {
    l.text = [d respondsToSelector:@selector(pickerView:titleForRow:forComponent:)]
                 ? [d pickerView:self titleForRow:row forComponent:component]
                 : @"?";
  }
  return l;
}
static NSString *text_in(UIView *view) {
  if ([view isKindOfClass:[UILabel class]]) return ((UILabel *)view).text;
  if (view.accessibilityLabel.length) return view.accessibilityLabel;
  for (UIView *v in view.subviews) {
    NSString *s = text_in(v);
    if (s.length) return s;
  }
  return nil;
}
- (NSString *)_apxTitleOf:(NSInteger)row component:(NSInteger)component {
  id<UIPickerViewDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(pickerView:viewForRow:forComponent:reusingView:)])
    return text_in([self viewForRow:row forComponent:component]);
  if ([d respondsToSelector:@selector(pickerView:attributedTitleForRow:forComponent:)]) {
    NSAttributedString *s = [d pickerView:self attributedTitleForRow:row forComponent:component];
    if (s) return s.string;
  }
  return [d respondsToSelector:@selector(pickerView:titleForRow:forComponent:)]
             ? [d pickerView:self titleForRow:row forComponent:component]
             : nil;
}
- (void)_apxWheel:(ApxWheel *)wheel chose:(NSInteger)row {
  id<UIPickerViewDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(pickerView:didSelectRow:inComponent:)])
    [d pickerView:self didSelectRow:row inComponent:wheel.component];
}
- (void)_apxRefresh {
  for (ApxWheel *w in _wheels) [w refresh];
}
- (BOOL)_apxTurns {
  for (ApxWheel *w in _wheels)
    if (![w rests]) return YES;
  return NO;
}
- (BOOL)_apxRevealRow:(NSString *)title {
  if ([_delegate respondsToSelector:@selector(pickerView:viewForRow:forComponent:reusingView:)]) return NO;
  for (ApxWheel *w in _wheels) {
    // From the chosen row outwards: a wheel that goes round has every title many times.
    for (NSInteger k = 0; k < MIN(w.count, 1000); k++) {
      for (int side = -1; side <= 1; side += 2) {
        NSInteger row = w.selected + k * side;
        if (row < 0 || row >= w.count) continue;
        NSString *s = [[self _apxTitleOf:row component:w.component]
            stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (![s.lowercaseString isEqualToString:title]) continue;
        // One short of it, for the tap that follows to choose.
        [w turnTo:row + (row > w.selected ? -1 : 1) animated:NO byUser:NO];
        [w layoutIfNeeded];
        return YES;
      }
    }
  }
  return NO;
}
@end
