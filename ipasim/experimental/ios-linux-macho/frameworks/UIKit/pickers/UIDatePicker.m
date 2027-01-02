// UIDatePicker: the date, its limits, and which views show it (wheels, a calendar, or two small buttons that open
// them).
#import "Pickers_Private.h"
#include <math.h>

static const double PILL = 34, GAP = 6, TIME_ROW = 46;

@interface ApxDatePill : UIControl
@property(nonatomic, strong) UILabel *label;
@property(nonatomic) UIDatePickerMode opens;
@end
@implementation ApxDatePill
- (BOOL)_apxActsOnTap { return YES; }
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.backgroundColor = UIColor.tertiarySystemFillColor;
    self.layer.cornerRadius = 8;
    _label = [[UILabel alloc] initWithFrame:CGRectZero];
    _label.font = [UIFont systemFontOfSize:17];
    _label.textAlignment = NSTextAlignmentCenter;
    _label.adjustsFontSizeToFitWidth = YES;
    _label.minimumScaleFactor = 0.5;
    [self addSubview:_label];
  }
  return self;
}
- (void)layoutSubviews {
  [super layoutSubviews];
  _label.frame = CGRectInset(self.bounds, 4, 0);
}
- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  _label.textColor = enabled ? UIColor.labelColor : UIColor.tertiaryLabelColor;
}
- (CGSize)sizeThatFits:(CGSize)size { return CGSizeMake(apx_ceil([_label sizeThatFits:CGSizeZero].width) + 22, PILL); }
- (BOOL)isAccessibilityElement { return YES; }
- (UIAccessibilityTraits)accessibilityTraits { return UIAccessibilityTraitButton; }
- (NSString *)accessibilityLabel { return _opens == UIDatePickerModeTime ? @"Time Picker" : @"Date Picker"; }
- (NSString *)accessibilityValue { return _label.text; }
@end

// What a small button opens, over the window; a touch outside of it closes it.
@interface ApxDatePopup : UIView
@property(nonatomic, strong) UIView *content;
@property(nonatomic, copy) void (^closed)(void);
@end
@implementation ApxDatePopup {
  UIView *_panel;
}
- (instancetype)initWithContent:(UIView *)content size:(CGSize)size from:(UIView *)source {
  UIWindow *window = source.window;
  if ((self = [super initWithFrame:window.bounds])) {
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.accessibilityViewIsModal = YES;
    _content = content;
    CGRect from = [source convertRect:source.bounds toView:window];
    CGRect room = CGRectInset(UIEdgeInsetsInsetRect(self.bounds, window.safeAreaInsets), 8, 8);
    BOOL below = CGRectGetMaxY(from) + 8 + size.height <= CGRectGetMaxY(room);
    double y = below ? CGRectGetMaxY(from) + 8 : from.origin.y - 8 - size.height;
    double x = CGRectGetMidX(from) - size.width / 2;
    x = MAX(room.origin.x, MIN(x, CGRectGetMaxX(room) - size.width));
    y = MAX(room.origin.y, MIN(y, CGRectGetMaxY(room) - size.height));
    _panel = [[UIView alloc] initWithFrame:CGRectMake(x, y, size.width, size.height)];
    _panel.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    _panel.layer.cornerRadius = 13;
    _panel.layer.shadowOpacity = 0.25;
    _panel.layer.shadowRadius = 24;
    _panel.layer.shadowOffset = CGSizeMake(0, 8);
    content.frame = _panel.bounds;
    [_panel addSubview:content];
    [self addSubview:_panel];
    [window addSubview:self];
    self.alpha = 0;
    [UIView animateWithDuration:0.15 animations:^{ self.alpha = 1; }];
  }
  return self;
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
  if (!CGRectContainsPoint(_panel.frame, [touches.anyObject locationInView:self])) [self close:YES];
}
- (BOOL)accessibilityPerformEscape { return [self close:YES], YES; }
- (void)close:(BOOL)animated {
  BOOL first = self.userInteractionEnabled;
  self.userInteractionEnabled = NO;
  void (^closed)(void) = _closed;
  _closed = nil;  // first: the app may take the picker away when it hears of it, which closes this again
  if (closed) closed();
  if (!animated) return [self removeFromSuperview];  // now, also when it was fading: the picker may be going
  if (!first) return;
  [UIView animateWithDuration:0.15
      animations:^{ self.alpha = 0; }
      completion:^(BOOL done) { [self removeFromSuperview]; }];
}
@end

// Private on iOS as well: apps look for them among the properties and set them with key-value coding. Nothing here
// highlights today, so there is nothing to do for the second one.
@interface UIDatePicker ()
@property(nonatomic, strong) UIColor *textColor;
@property(nonatomic) BOOL highlightsToday;
@end
@implementation UIDatePicker {
  NSDate *_date;
  NSTimeInterval _countDown;
  NSMutableDictionary<NSString *, NSDateFormatter *> *_formatters;
  NSCalendar *_effective;
  BOOL _stale;  // the views are of another style, mode or locale
  ApxDateWheels *_wheels;
  ApxMonthGrid *_grid;
  ApxDatePill *_dayPill, *_timePill;
  UILabel *_timeName;
  __weak ApxDatePopup *_popup;
  CGSize _ownSize;  // the size it gave itself, which follows the style until the app sets another
}
@synthesize locale = _locale, calendar = _calendar, timeZone = _timeZone;
- (void)setTextColor:(UIColor *)color {
  _textColor = color;
  [self _apxShow:NO];
}

- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    [self _apxSetUp];
    if (CGSizeEqualToSize(frame.size, CGSizeZero)) [self _apxTakeSize];
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    [self _apxSetUp];
    _datePickerMode = [c decodeIntegerForKey:@"UIDatePickerMode"];
    if ([c containsValueForKey:@"UIPreferredDatePickerStyle"])
      _preferredDatePickerStyle = [c decodeIntegerForKey:@"UIPreferredDatePickerStyle"];
    if ([c containsValueForKey:@"UIMinuteInterval"]) self.minuteInterval = [c decodeIntegerForKey:@"UIMinuteInterval"];
    if ([c containsValueForKey:@"UICountDownDuration"]) _countDown = [c decodeDoubleForKey:@"UICountDownDuration"];
    _minimumDate = [c decodeObjectForKey:@"UIMinimumDate"];
    _maximumDate = [c decodeObjectForKey:@"UIMaximumDate"];
    NSDate *date = [c decodeObjectForKey:@"UIDate"];
    if (date) _date = date;
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeInteger:_datePickerMode forKey:@"UIDatePickerMode"];
  [c encodeInteger:_preferredDatePickerStyle forKey:@"UIPreferredDatePickerStyle"];
  [c encodeInteger:_minuteInterval forKey:@"UIMinuteInterval"];
  [c encodeDouble:_countDown forKey:@"UICountDownDuration"];
  if (_minimumDate) [c encodeObject:_minimumDate forKey:@"UIMinimumDate"];
  if (_maximumDate) [c encodeObject:_maximumDate forKey:@"UIMaximumDate"];
  [c encodeObject:_date forKey:@"UIDate"];
}
- (void)_apxSetUp {
  _datePickerMode = UIDatePickerModeDateAndTime;
  _minuteInterval = 1;
  _roundsToMinuteInterval = YES;
  _date = [NSDate date];
  _formatters = [NSMutableDictionary dictionary];
  _stale = YES;
}

// ---- What it stands for ----

- (NSLocale *)locale { return _locale ?: NSLocale.currentLocale; }
- (NSCalendar *)calendar { return _calendar ?: NSCalendar.currentCalendar; }
- (void)setLocale:(NSLocale *)locale {
  _locale = locale;
  [self _apxChanged];
}
- (void)setCalendar:(NSCalendar *)calendar {
  _calendar = [calendar copy];
  [self _apxChanged];
}
- (void)setTimeZone:(NSTimeZone *)zone {
  _timeZone = zone;
  [self _apxChanged];
}
- (NSLocale *)_apxLocale { return _locale ?: _calendar.locale ?: NSLocale.currentLocale; }
- (NSCalendar *)_apxCalendar {
  if (!_effective) {
    _effective = [self.calendar copy];
    _effective.locale = [self _apxLocale];
    if (_timeZone) _effective.timeZone = _timeZone;
  }
  return _effective;
}
- (NSDateFormatter *)_apxFormatter:(NSString *)key {
  NSDateFormatter *f = _formatters[key];
  if (f) return f;
  f = [[NSDateFormatter alloc] init];
  NSCalendar *c = [self _apxCalendar];
  f.locale = [self _apxLocale];
  f.calendar = c;
  f.timeZone = c.timeZone;
  if ([key isEqualToString:@"date"]) {
    f.dateStyle = NSDateFormatterMediumStyle;
    f.timeStyle = NSDateFormatterNoStyle;
  } else if ([key isEqualToString:@"time"]) {
    f.dateStyle = NSDateFormatterNoStyle;
    f.timeStyle = NSDateFormatterShortStyle;
  } else {
    [f setLocalizedDateFormatFromTemplate:key];
  }
  _formatters[key] = f;
  return f;
}
- (NSString *)_apxText:(NSDate *)date template:(NSString *)template {
  return date ? [[self _apxFormatter:template] stringFromDate:date] ?: @"" : @"";
}
- (NSString *)_apxPattern:(NSString *)template {
  return [NSDateFormatter dateFormatFromTemplate:template options:0 locale:[self _apxLocale]] ?: template;
}

- (BOOL)_apxCountsDown { return _datePickerMode == UIDatePickerModeCountDownTimer; }
- (BOOL)_apxLimited {  // limits the wrong way round are none
  return ![self _apxCountsDown] &&
         !(_minimumDate && _maximumDate && [_minimumDate compare:_maximumDate] == NSOrderedDescending);
}
- (BOOL)_apxAllows:(NSDate *)date unit:(NSCalendarUnit)unit {
  if (![self _apxLimited] || !date) return YES;
  NSCalendar *c = [self _apxCalendar];
  if (_minimumDate && [c compareDate:date toDate:_minimumDate toUnitGranularity:unit] == NSOrderedAscending) return NO;
  return !_maximumDate || [c compareDate:date toDate:_maximumDate toUnitGranularity:unit] != NSOrderedDescending;
}
- (NSDate *)_apxFitted:(NSDate *)date {
  if ([self _apxLimited]) {
    if (_minimumDate) date = [date laterDate:_minimumDate];
    if (_maximumDate) date = [date earlierDate:_maximumDate];
  }
  BOOL time = _datePickerMode == UIDatePickerModeTime || _datePickerMode == UIDatePickerModeDateAndTime;
  if (!time || _minuteInterval <= 1 || !_roundsToMinuteInterval) return date;
  NSCalendar *c = [self _apxCalendar];
  NSDateComponents *at = [c components:NSCalendarUnitMinute | NSCalendarUnitSecond fromDate:date];
  NSInteger over = at.minute % _minuteInterval;
  return over ? [date dateByAddingTimeInterval:-(double)(over * 60 + at.second)] : date;
}

- (NSDate *)date { return _date; }
- (void)setDate:(NSDate *)date { [self setDate:date animated:NO]; }
- (void)setDate:(NSDate *)date animated:(BOOL)animated {
  if (!date) [NSException raise:NSInternalInconsistencyException format:@"Invalid parameter not satisfying: date"];
  _date = [self _apxFitted:date];
  [self _apxShow:animated && self.window];
}
- (void)setMinimumDate:(NSDate *)date {
  _minimumDate = date;
  [self setDate:_date animated:NO];
}
- (void)setMaximumDate:(NSDate *)date {
  _maximumDate = date;
  [self setDate:_date animated:NO];
}
- (NSTimeInterval)countDownDuration { return _countDown; }
- (void)setCountDownDuration:(NSTimeInterval)seconds {
  double minutes = floor(MAX(0, MIN(seconds, 86340)) / 60);
  _countDown = (minutes - fmod(minutes, _minuteInterval)) * 60;
  [self _apxShow:NO];
}
- (void)setMinuteInterval:(NSInteger)minutes {
  _minuteInterval = minutes > 0 && minutes <= 30 && 60 % minutes == 0 ? minutes : 1;
  _date = [self _apxFitted:_date];
  self.countDownDuration = _countDown;
  [self _apxChanged];
}
- (void)setRoundsToMinuteInterval:(BOOL)rounds {
  _roundsToMinuteInterval = rounds;
  [self setDate:_date animated:NO];
}
- (void)setDatePickerMode:(UIDatePickerMode)mode {
  if (mode == _datePickerMode) return;
  _datePickerMode = mode;
  _date = [self _apxFitted:_date];
  [self _apxChanged];
}
- (void)setPreferredDatePickerStyle:(UIDatePickerStyle)style {
  if (style == _preferredDatePickerStyle) return;
  _preferredDatePickerStyle = style;
  [self _apxChanged];
}
- (UIDatePickerStyle)datePickerStyle {
  if (_datePickerMode == UIDatePickerModeCountDownTimer || _datePickerMode == UIDatePickerModeYearAndMonth)
    return UIDatePickerStyleWheels;
  return _preferredDatePickerStyle ?: UIDatePickerStyleCompact;
}
- (void)setEnabled:(BOOL)enabled {
  BOOL changes = enabled != self.enabled;
  [super setEnabled:enabled];
  if (changes) [self _apxChanged];
}

- (void)_apxPicked:(NSDate *)date {
  NSDate *before = _date;
  _date = [self _apxFitted:date];
  [self _apxShow:YES];
  if (![before isEqualToDate:_date]) apx_send_value_changed(self);
}
- (void)_apxPickedDuration:(NSTimeInterval)seconds {
  NSTimeInterval before = _countDown;
  _countDown = MAX(60.0 * _minuteInterval, seconds);  // a user cannot choose nothing
  [self _apxShow:YES];
  if (before != _countDown) apx_send_value_changed(self);
}

// ---- Its views ----

- (void)_apxChanged {
  _effective = nil;
  [_formatters removeAllObjects];
  _stale = YES;
  [_popup close:NO];
  [self invalidateIntrinsicContentSize];
  [self setNeedsLayout];
  if (CGSizeEqualToSize(self.bounds.size, _ownSize) && _ownSize.height > 0) [self _apxTakeSize];
}
- (void)_apxTakeSize {
  CGRect b = self.bounds;
  b.size = _ownSize = [self sizeThatFits:CGSizeZero];
  self.bounds = b;
  self.frame = (CGRect){self.frame.origin, _ownSize};
}
- (ApxDatePill *)_apxPill:(UIDatePickerMode)opens {
  ApxDatePill *pill = [[ApxDatePill alloc] initWithFrame:CGRectZero];
  pill.opens = opens;
  pill.enabled = self.enabled;
  [pill addTarget:self action:@selector(_apxOpen:) forControlEvents:UIControlEventTouchUpInside];
  [self addSubview:pill];
  return pill;
}
- (void)_apxBuild {
  if (!_stale) return;
  _stale = NO;
  for (UIView *v in @[ _wheels ?: (id)NSNull.null, _grid ?: (id)NSNull.null, _dayPill ?: (id)NSNull.null,
                       _timePill ?: (id)NSNull.null, _timeName ?: (id)NSNull.null ])
    if (v != (id)NSNull.null) [v removeFromSuperview];
  _wheels = nil;
  _grid = nil;
  _dayPill = _timePill = nil;
  _timeName = nil;
  UIDatePickerStyle style = self.datePickerStyle;
  BOOL day = _datePickerMode != UIDatePickerModeTime, time = _datePickerMode != UIDatePickerModeDate;
  if (style == UIDatePickerStyleWheels || (style == UIDatePickerStyleInline && !day)) {
    _wheels = [[ApxDateWheels alloc] initWithPicker:self mode:_datePickerMode];
    [self addSubview:_wheels];
  } else if (style == UIDatePickerStyleInline) {
    _grid = [[ApxMonthGrid alloc] initWithPicker:self];
    [self addSubview:_grid];
    if (time) {
      _timeName = [[UILabel alloc] initWithFrame:CGRectZero];
      _timeName.text = apx_kit_string(@"Time");
      _timeName.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
      [self addSubview:_timeName];
      _timePill = [self _apxPill:UIDatePickerModeTime];
    }
  } else {
    if (day) _dayPill = [self _apxPill:UIDatePickerModeDate];
    if (time) _timePill = [self _apxPill:UIDatePickerModeTime];
  }
  [self _apxShow:NO];
}
- (void)_apxShow:(BOOL)animated {
  if (_stale) return;
  [_wheels show:animated];
  [_grid show:animated];
  UIView *open = _popup.content;
  if (open) [(ApxDateWheels *)open show:animated];
  if (!_dayPill && !_timePill) return;
  _dayPill.label.text = [self _apxText:_date template:@"date"];
  _timePill.label.text = [self _apxText:_date template:@"time"];
  [self invalidateIntrinsicContentSize];
  [self setNeedsLayout];
  if (CGSizeEqualToSize(self.bounds.size, _ownSize) && !_grid) [self _apxTakeSize];
}
- (void)_apxOpen:(ApxDatePill *)pill {
  if (_popup) return [_popup close:YES];
  if (!self.window) return;
  [self.window endEditing:NO];
  BOOL time = pill.opens == UIDatePickerModeTime;
  UIView *content = time ? [[ApxDateWheels alloc] initWithPicker:self mode:UIDatePickerModeTime]
                         : [[ApxMonthGrid alloc] initWithPicker:self];
  content.tintColor = self.tintColor;
  ApxDatePopup *popup =
      [[ApxDatePopup alloc] initWithContent:content
                                       size:time ? CGSizeMake(220, 216) : CGSizeMake(320, [ApxMonthGrid height])
                                       from:pill];
  pill.label.textColor = self.tintColor;
  __weak UIDatePicker *weak = self;
  popup.closed = ^{
    pill.label.textColor = UIColor.labelColor;
    [weak sendActionsForControlEvents:UIControlEventEditingDidEnd];
  };
  _popup = popup;
  [self sendActionsForControlEvents:UIControlEventEditingDidBegin];
}
- (void)willMoveToWindow:(UIWindow *)window {
  [super willMoveToWindow:window];
  if (!window) [_popup close:NO];
}
- (CGSize)sizeThatFits:(CGSize)size {
  UIDatePickerStyle style = self.datePickerStyle;
  if (style == UIDatePickerStyleWheels) return CGSizeMake(320, 216);
  if (style == UIDatePickerStyleInline) {
    if (_datePickerMode == UIDatePickerModeTime) return CGSizeMake(320, 216);
    return CGSizeMake(320, [ApxMonthGrid height] + (_datePickerMode == UIDatePickerModeDate ? 0 : TIME_ROW));
  }
  [self _apxBuild];
  double w = _dayPill ? [_dayPill sizeThatFits:CGSizeZero].width : 0;
  if (_timePill) w += [_timePill sizeThatFits:CGSizeZero].width + (_dayPill ? GAP : 0);
  return CGSizeMake(w, PILL);
}
- (CGSize)intrinsicContentSize { return [self sizeThatFits:CGSizeZero]; }
- (void)layoutSubviews {
  [super layoutSubviews];
  [self _apxBuild];
  CGRect b = self.bounds;
  _wheels.frame = b;
  BOOL rtl = apx_right_to_left(self);
  if (_grid) {
    double month = b.size.height - (_timePill ? TIME_ROW : 0), w = [_timePill sizeThatFits:CGSizeZero].width;
    _grid.frame = CGRectMake(0, 0, b.size.width, month);
    _timePill.frame = CGRectMake(rtl ? 16 : b.size.width - 16 - w, month + (TIME_ROW - PILL) / 2, w, PILL);
    _timeName.frame = CGRectMake(rtl ? b.size.width - 136 : 16, month, 120, TIME_ROW);
    return;
  }
  if (!_dayPill && !_timePill) return;
  double day = _dayPill ? [_dayPill sizeThatFits:CGSizeZero].width : 0;
  double time = _timePill ? [_timePill sizeThatFits:CGSizeZero].width : 0;
  double gap = _dayPill && _timePill ? GAP : 0, all = day + gap + time;
  if (all > b.size.width && all > gap) {
    double squeeze = MAX(0, b.size.width - gap) / (all - gap);
    day *= squeeze, time *= squeeze, all = b.size.width;
  }
  double x = (b.size.width - all) / 2;
  switch (self.effectiveContentHorizontalAlignment) {
    case UIControlContentHorizontalAlignmentLeft: x = 0; break;
    case UIControlContentHorizontalAlignmentRight: x = b.size.width - all; break;
    default: break;
  }
  double h = MIN(PILL, b.size.height), y = apx_pixel((b.size.height - h) / 2);
  x = apx_pixel(x);
  _dayPill.frame = CGRectMake(rtl ? x + time + gap : x, y, day, h);
  _timePill.frame = CGRectMake(rtl ? x : x + day + gap, y, time, h);
}
@end
