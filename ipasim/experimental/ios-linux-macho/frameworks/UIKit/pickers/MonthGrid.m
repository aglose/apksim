// The calendar of the inline and compact styles: a month of days, the arrows to other months, and wheels for the month
// and year behind the title.
#import "Pickers_Private.h"

static const double HEAD = 44, NAMES = 22, CELL = 44;

@interface ApxDayCell : UIControl
@property(nonatomic, strong) NSDate *day;
@property(nonatomic, strong) UILabel *number;
@end
@implementation ApxDayCell
- (BOOL)_apxActsOnTap { return YES; }
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _number = [[UILabel alloc] initWithFrame:CGRectZero];
    _number.textAlignment = NSTextAlignmentCenter;
    _number.clipsToBounds = YES;
    [self addSubview:_number];
  }
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  double side = MIN(MIN(self.bounds.size.width, self.bounds.size.height), 44);
  _number.frame = CGRectMake((self.bounds.size.width - side) / 2, (self.bounds.size.height - side) / 2, side, side);
  _number.layer.cornerRadius = side / 2;
}
- (BOOL)isAccessibilityElement { return YES; }
- (UIAccessibilityTraits)accessibilityTraits {
  return UIAccessibilityTraitButton | (self.selected ? UIAccessibilityTraitSelected : 0) |
         (self.enabled ? 0 : UIAccessibilityTraitNotEnabled);
}
@end

@implementation ApxMonthGrid {
  __weak UIDatePicker *_picker;
  NSDate *_month;  // a moment of the month that shows
  UIButton *_title, *_back, *_on;
  UIView *_names, *_days;
  NSMutableArray<ApxDayCell *> *_cells;
  ApxDateWheels *_wheels;
}
+ (CGFloat)height { return HEAD + NAMES + 6 * CELL + 6; }
- (instancetype)initWithPicker:(UIDatePicker *)picker {
  if ((self = [super initWithFrame:CGRectMake(0, 0, 320, [ApxMonthGrid height])])) {
    _picker = picker;
    _cells = [NSMutableArray array];
    _title = [UIButton buttonWithType:UIButtonTypeCustom];
    _title.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    [_title setTitleColor:UIColor.labelColor forState:UIControlStateNormal];
    [_title addTarget:self action:@selector(_apxToggleWheels) forControlEvents:UIControlEventTouchUpInside];
    _title.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    _back = [self _apxArrow:ApxGlyphChevronBack label:apx_kit_string(@"Previous Month") action:@selector(_apxBack)];
    _on = [self _apxArrow:ApxGlyphChevronForward label:apx_kit_string(@"Next Month") action:@selector(_apxOn)];
    _names = [[UIView alloc] initWithFrame:CGRectZero];
    _days = [[UIView alloc] initWithFrame:CGRectZero];
    for (UIView *v in @[ _title, _names, _days ]) [self addSubview:v];
    UISwipeGestureRecognizer *left = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(_apxSwiped:)];
    left.direction = UISwipeGestureRecognizerDirectionLeft;
    UISwipeGestureRecognizer *right = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(_apxSwiped:)];
    right.direction = UISwipeGestureRecognizerDirectionRight;
    [_days addGestureRecognizer:left];
    [_days addGestureRecognizer:right];
    [self show:NO];
  }
  return self;
}
- (UIButton *)_apxArrow:(ApxGlyph)glyph label:(NSString *)label action:(SEL)action {
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  [b setImage:apx_glyph(glyph, 20) forState:UIControlStateNormal];
  b.accessibilityLabel = label;
  [b addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
  [self addSubview:b];
  return b;
}
- (void)show:(BOOL)animated {
  _month = _picker.date;
  [self _apxFill];
  [_wheels show:animated];
}
- (void)_apxMove:(NSInteger)months {
  NSCalendar *c = [_picker _apxCalendar];
  NSDate *first = nil;
  if (![c rangeOfUnit:NSCalendarUnitMonth startDate:&first interval:NULL forDate:_month]) return;
  NSDate *to = [c dateByAddingUnit:NSCalendarUnitMonth value:months toDate:first options:0];
  if (!to || ![_picker _apxAllows:to unit:NSCalendarUnitMonth]) return;
  _month = to;
  [self _apxFill];
}
- (void)_apxBack { [self _apxMove:-1]; }
- (void)_apxOn { [self _apxMove:1]; }
- (void)_apxSwiped:(UISwipeGestureRecognizer *)s {
  [self _apxMove:(s.direction == UISwipeGestureRecognizerDirectionLeft) != apx_right_to_left(self) ? 1 : -1];
}
- (void)_apxToggleWheels {
  if (_wheels) {
    [_wheels removeFromSuperview];
    _wheels = nil;
  } else {
    _wheels = [[ApxDateWheels alloc] initWithPicker:_picker mode:UIDatePickerModeYearAndMonth];
    [self addSubview:_wheels];
    _month = _picker.date;  // the wheels are about the date
  }
  _names.hidden = _days.hidden = _back.hidden = _on.hidden = _wheels != nil;
  [self _apxFill];
  [self setNeedsLayout];
}

- (void)_apxFill {
  UIDatePicker *p = _picker;
  NSCalendar *c = [p _apxCalendar];
  [_title setTitle:[p _apxText:_month template:@"yMMMM"] forState:UIControlStateNormal];
  [_title setTitleColor:_wheels ? self.tintColor : UIColor.labelColor forState:UIControlStateNormal];
  NSArray<NSString *> *names =
      c.shortStandaloneWeekdaySymbols.count ? c.shortStandaloneWeekdaySymbols : c.shortWeekdaySymbols;
  NSUInteger week = MAX(1, names.count), start = (c.firstWeekday - 1) % week;
  while (_names.subviews.count < week) {
    UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
    l.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    l.textColor = UIColor.tertiaryLabelColor;
    l.textAlignment = NSTextAlignmentCenter;
    [_names addSubview:l];
  }
  for (NSUInteger i = 0; i < names.count; i++)
    ((UILabel *)_names.subviews[i]).text = [names[(start + i) % week] uppercaseStringWithLocale:[p _apxLocale]];

  NSDate *first = nil;
  if (![c rangeOfUnit:NSCalendarUnitMonth startDate:&first interval:NULL forDate:_month]) return;
  NSUInteger days = [c rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:first].length;
  NSUInteger blank = ((NSUInteger)[c component:NSCalendarUnitWeekday fromDate:first] - 1 + week - start) % week;
  while (_cells.count < days) {
    ApxDayCell *cell = [[ApxDayCell alloc] initWithFrame:CGRectZero];
    [cell addTarget:self action:@selector(_apxChose:) forControlEvents:UIControlEventTouchUpInside];
    [_cells addObject:cell];
    [_days addSubview:cell];
  }
  for (NSUInteger i = 0; i < _cells.count; i++) {
    ApxDayCell *cell = _cells[i];
    cell.hidden = i >= days;
    if (cell.hidden) continue;
    NSDate *day = [c dateByAddingUnit:NSCalendarUnitDay value:(NSInteger)i toDate:first options:0];
    BOOL today = [c isDateInToday:day], chosen = [c isDate:day inSameDayAsDate:p.date];
    cell.day = day;
    cell.selected = chosen;
    cell.enabled = p.enabled && [p _apxAllows:day unit:NSCalendarUnitDay];
    cell.tag = (NSInteger)(i + blank);
    cell.accessibilityLabel = [p _apxText:day template:@"EEEEMMMMd"];
    UILabel *l = cell.number;
    l.text = apx_number((NSInteger)i + 1, 1, [p _apxLocale]);
    l.font = [UIFont systemFontOfSize:chosen ? 24 : 20 weight:chosen ? UIFontWeightMedium : UIFontWeightRegular];
    UIColor *tint = self.tintColor;
    l.backgroundColor = !chosen ? UIColor.clearColor : today ? tint : [tint colorWithAlphaComponent:0.12];
    l.textColor = !cell.enabled ? UIColor.tertiaryLabelColor : chosen && today ? UIColor.whiteColor
        : chosen || today ? tint : UIColor.labelColor;
  }
  _back.enabled = [p _apxAllows:[c dateByAddingUnit:NSCalendarUnitMonth value:-1 toDate:first options:0]
                           unit:NSCalendarUnitMonth];
  _on.enabled = [p _apxAllows:[c dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:first options:0]
                         unit:NSCalendarUnitMonth];
  [self setNeedsLayout];
}
- (void)tintColorDidChange {
  [super tintColorDidChange];
  [self _apxFill];
}
- (void)_apxChose:(ApxDayCell *)cell {
  UIDatePicker *p = _picker;
  NSCalendar *c = [p _apxCalendar];
  NSCalendarUnit time = NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
  NSDateComponents *now = [c components:time fromDate:p.date];
  NSDate *date = [c dateBySettingHour:now.hour minute:now.minute second:now.second ofDate:cell.day options:0];
  [p _apxPicked:date ?: cell.day];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  CGRect b = self.bounds;
  double side = 8, w = b.size.width - 2 * side;
  BOOL rtl = apx_right_to_left(self);
  double title = MIN(w - 100, [_title sizeThatFits:CGSizeMake(w, HEAD)].width + 8);
  _title.frame = CGRectMake(rtl ? b.size.width - side - 8 - title : side + 8, 0, title, HEAD);
  CGRect far = CGRectMake(rtl ? side : b.size.width - side - 44, 0, 44, HEAD);
  _on.frame = far;
  _back.frame = CGRectOffset(far, rtl ? 48 : -48, 0);
  _names.frame = CGRectMake(side, HEAD, w, NAMES);
  _days.frame = CGRectMake(side, HEAD + NAMES, w, b.size.height - HEAD - NAMES);
  _wheels.frame = CGRectMake(0, HEAD, b.size.width, 216);
  NSUInteger week = MAX(1, _names.subviews.count);
  double column = w / week;
  for (NSUInteger i = 0; i < week && i < _names.subviews.count; i++)
    _names.subviews[i].frame = CGRectMake((rtl ? week - 1 - i : i) * column, 0, column, NAMES);
  for (ApxDayCell *cell in _cells) {
    NSUInteger at = (NSUInteger)cell.tag % week, line = (NSUInteger)cell.tag / week;
    cell.frame = CGRectMake((rtl ? week - 1 - at : at) * column, line * CELL, column, CELL);
  }
}
@end
