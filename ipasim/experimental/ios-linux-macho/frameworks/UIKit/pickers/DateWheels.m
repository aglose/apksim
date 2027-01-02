// A date picker's wheels. Wheels that go round (hours, minutes, months, days) have their values many times over.
#import "Pickers_Private.h"

static const NSInteger TURNS = 200, DAYS = 10000;
static const NSCalendarUnit PARTS = NSCalendarUnitEra | NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
                                    NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;

@interface ApxDateWheels () <UIPickerViewDataSource, UIPickerViewDelegate>
@end
@implementation ApxDateWheels {
  __weak UIDatePicker *_picker;
  UIPickerView *_wheels;
  UIDatePickerMode _mode;
  // One letter per wheel: D day of the year, M month, d day, y year, h hour, m minute, a before or after noon,
  // H and N hours and minutes to count down.
  NSString *_kinds;
  NSString *_hourPattern, *_dayPattern, *_yearPattern;
  NSArray<NSString *> *_months;
  NSDate *_today, *_shown;  // the start of today; the date that the wheels show
  UILabel *_hours, *_minutes;
}
- (instancetype)initWithPicker:(UIDatePicker *)picker mode:(UIDatePickerMode)mode {
  if ((self = [super initWithFrame:CGRectMake(0, 0, 320, 216)])) {
    _picker = picker;
    _mode = mode;
    [self _apxChooseKinds];
    _wheels = [[UIPickerView alloc] initWithFrame:self.bounds];
    _wheels.dataSource = self;
    _wheels.delegate = self;
    [self addSubview:_wheels];
    if (mode == UIDatePickerModeCountDownTimer) {
      _hours = [self _apxUnit];
      _minutes = [self _apxUnit];
    }
    [self show:NO];
  }
  return self;
}
- (UILabel *)_apxUnit {
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectZero];
  l.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
  l.userInteractionEnabled = NO;
  [self addSubview:l];
  return l;
}
- (NSString *)_apxOrder:(NSString *)letters in:(NSString *)pattern {
  NSMutableString *order = [NSMutableString string];
  BOOL quoted = NO;
  for (NSUInteger i = 0; i < pattern.length; i++) {
    unichar c = [pattern characterAtIndex:i];
    if (c == '\'') quoted = !quoted;
    if (quoted) continue;
    if (c == 'L') c = 'M';
    if (c == 'u' || c == 'U' || c == 'r') c = 'y';
    if (c == 'H' || c == 'K' || c == 'k') c = 'h';
    if (c == 'b' || c == 'B') c = 'a';
    NSString *one = [NSString stringWithCharacters:&c length:1];
    if ([letters containsString:one] && ![order containsString:one]) [order appendString:one];
  }
  return order;
}
- (void)_apxChooseKinds {
  UIDatePicker *p = _picker;
  _dayPattern = [p _apxPattern:@"d"];
  _yearPattern = [p _apxPattern:@"y"];
  _hourPattern = [p _apxPattern:@"jmm"];
  NSCalendar *c = [p _apxCalendar];
  _months = c.standaloneMonthSymbols.count ? c.standaloneMonthSymbols : c.monthSymbols;
  _today = [c startOfDayForDate:[NSDate date]];
  NSString *time = [self _apxOrder:@"hma" in:_hourPattern];
  switch ((NSInteger)_mode) {
    case UIDatePickerModeTime: _kinds = time; break;
    case UIDatePickerModeDate: _kinds = [self _apxOrder:@"dMy" in:[p _apxPattern:@"yMMMMd"]]; break;
    case UIDatePickerModeYearAndMonth: _kinds = [self _apxOrder:@"My" in:[p _apxPattern:@"yMMMM"]]; break;
    case UIDatePickerModeCountDownTimer: _kinds = @"HN"; break;
    default: _kinds = [@"D" stringByAppendingString:time]; break;
  }
}
- (void)layoutSubviews {
  [super layoutSubviews];
  _wheels.frame = self.bounds;
  if (!_hours) return;
  double middle = CGRectGetMidX(self.bounds), y = CGRectGetMidY(self.bounds) - 11 - self.safeAreaInsets.bottom / 2;
  _hours.frame = CGRectMake(middle - 130 + 86, y, 60, 22);
  _minutes.frame = CGRectMake(middle + 86, y, 60, 22);
}
- (CGFloat)pickerView:(UIPickerView *)v widthForComponent:(NSInteger)i {
  switch ([_kinds characterAtIndex:(NSUInteger)i]) {
    case 'D': return 144;
    case 'M': return 142;
    case 'd': return 56;
    case 'y': return 82;
    case 'H':
    case 'N': return 130;
    default: return _mode == UIDatePickerModeTime ? 62 : 50;
  }
}

// ---- Rows and what they stand for ----

- (NSInteger)_apxMinuteStep { return MAX(1, _picker.minuteInterval); }
- (NSInteger)_apxPeriod:(unichar)kind {  // of a wheel that goes round, or 0
  switch (kind) {
    case 'h': return 24;  // passing noon turns the wheel for a.m. and p.m.
    case 'm':
    case 'N': return 60 / [self _apxMinuteStep];
    case 'M': return MAX(1, (NSInteger)_months.count);
    case 'd': return (NSInteger)[[_picker _apxCalendar] maximumRangeOfUnit:NSCalendarUnitDay].length ?: 31;
  }
  return 0;
}
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)v { return (NSInteger)_kinds.length; }
- (NSInteger)pickerView:(UIPickerView *)v numberOfRowsInComponent:(NSInteger)i {
  unichar kind = [_kinds characterAtIndex:(NSUInteger)i];
  NSInteger period = [self _apxPeriod:kind];
  if (period) return period * TURNS;
  return kind == 'a' ? 2 : kind == 'H' ? 24 : kind == 'D' ? 2 * DAYS + 1 : 9999;
}
// The value of a row: 0-based for months and days.
- (NSInteger)_apxValue:(NSInteger)row kind:(unichar)kind {
  NSInteger period = [self _apxPeriod:kind], v = period ? row % period : row;
  if (kind == 'm' || kind == 'N') return v * [self _apxMinuteStep];
  return kind == 'y' ? row + 1 : v;
}
- (NSInteger)_apxChosen:(unichar)kind {
  NSRange at = [_kinds rangeOfString:[NSString stringWithCharacters:&kind length:1]];
  return at.length ? [self _apxValue:[_wheels selectedRowInComponent:(NSInteger)at.location] kind:kind] : -1;
}
- (void)_apxTurn:(unichar)kind to:(NSInteger)value animated:(BOOL)animated {
  NSRange at = [_kinds rangeOfString:[NSString stringWithCharacters:&kind length:1]];
  if (!at.length) return;
  NSInteger component = (NSInteger)at.location, period = [self _apxPeriod:kind];
  NSInteger now = [_wheels selectedRowInComponent:component], row = value;
  if (kind == 'm' || kind == 'N') row = value / [self _apxMinuteStep];
  if (kind == 'y') row = value - 1;
  if (period) {  // the nearest of its rows, unless the wheel has come close to an end
    NSInteger rows = period * TURNS;
    if (now < 2 * period || now >= rows - 2 * period) now = rows / 2 + period / 2;
    NSInteger ahead = ((row - now) % period + period) % period;
    row = now + (ahead > period / 2 ? ahead - period : ahead);
  }
  if (row != [_wheels selectedRowInComponent:component])
    [_wheels selectRow:row inComponent:component animated:animated];
}
- (NSDate *)_apxDay:(NSInteger)row {
  return [[_picker _apxCalendar] dateByAddingUnit:NSCalendarUnitDay value:row - DAYS toDate:_today options:0];
}

- (void)show:(BOOL)animated {
  UIDatePicker *p = _picker;
  if (_mode == UIDatePickerModeCountDownTimer) {
    NSInteger minutes = (NSInteger)(p.countDownDuration / 60);
    [self _apxTurn:'H' to:minutes / 60 animated:animated];
    [self _apxTurn:'N' to:minutes % 60 animated:animated];
    _hours.text = [self _apxNameOf:NSCalendarUnitHour count:minutes / 60];
    _minutes.text = [self _apxNameOf:NSCalendarUnitMinute count:minutes % 60];
    _hours.textColor = _minutes.textColor = p.textColor ?: UIColor.labelColor;
    [_wheels _apxRefresh];  // the rows are in the same colour
    return;
  }
  NSCalendar *c = [p _apxCalendar];
  _shown = p.date;
  NSDateComponents *is = [c components:PARTS fromDate:_shown];
  if ([_kinds containsString:@"D"]) {
    NSDate *day = [c startOfDayForDate:_shown];
    NSInteger days = [c components:NSCalendarUnitDay fromDate:_today toDate:day options:0].day;
    if (days > DAYS - 100 || days < 100 - DAYS) {  // the wheel is not that long: it is moved there
      _today = day;
      days = 0;
      [_wheels _apxRefresh];
    }
    [self _apxTurn:'D' to:DAYS + days animated:animated];
  }
  [self _apxTurn:'y' to:is.year animated:animated];
  [self _apxTurn:'M' to:is.month - 1 animated:animated];
  [self _apxTurn:'d' to:is.day - 1 animated:animated];
  [self _apxTurn:'h' to:is.hour animated:animated];
  [self _apxTurn:'m' to:is.minute animated:animated];
  [self _apxTurn:'a' to:is.hour >= 12 animated:animated];
  [_wheels _apxRefresh];  // which values are possible depends on the others
}
- (NSString *)_apxNameOf:(NSCalendarUnit)unit count:(NSInteger)n {
  NSDateComponentsFormatter *f = [[NSDateComponentsFormatter alloc] init];
  f.unitsStyle =
      unit == NSCalendarUnitHour ? NSDateComponentsFormatterUnitsStyleFull : NSDateComponentsFormatterUnitsStyleShort;
  f.allowedUnits = unit;
  f.calendar = [_picker _apxCalendar];
  NSDateComponents *parts = [[NSDateComponents alloc] init];
  [parts setValue:n forComponent:unit];
  NSMutableCharacterSet *number = [NSMutableCharacterSet decimalDigitCharacterSet];
  [number formUnionWithCharacterSet:NSCharacterSet.whitespaceCharacterSet];
  return [[f stringFromDateComponents:parts] stringByTrimmingCharactersInSet:number];
}

// The date with one part replaced; a day that the month does not have becomes its last.
- (NSDate *)_apxDateWith:(unichar)kind value:(NSInteger)value {
  NSCalendar *c = [_picker _apxCalendar];
  NSDate *from = _shown ?: _picker.date;
  NSDateComponents *to = [c components:PARTS fromDate:from];
  switch (kind) {
    case 'D': {
      NSDateComponents *day = [c components:PARTS fromDate:[self _apxDay:value]];
      to.era = day.era, to.year = day.year, to.month = day.month, to.day = day.day;
      break;
    }
    case 'y': to.year = value; break;
    case 'M': to.month = value + 1; break;
    case 'd': to.day = value + 1; break;
    case 'h': to.hour = value; break;
    case 'm': to.minute = value; break;
    case 'a': to.hour = to.hour % 12 + (value ? 12 : 0); break;
  }
  if (kind == 'h' || kind == 'm' || kind == 'a' || kind == 'D') to.second = 0;
  NSInteger day = to.day;
  to.day = 1;
  NSDate *month = [c dateFromComponents:to];
  NSInteger days = (NSInteger)[c rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:month].length;
  to.day = MIN(day, days);
  return [c dateFromComponents:to] ?: from;
}
- (BOOL)_apxPossible:(NSInteger)value kind:(unichar)kind {
  UIDatePicker *p = _picker;
  if (kind == 'd') {
    NSUInteger days = [[p _apxCalendar] rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:_shown].length;
    if (value >= (NSInteger)days) return NO;
  }
  if (!p.minimumDate && !p.maximumDate) return YES;
  NSCalendarUnit unit = kind == 'y' ? NSCalendarUnitYear : kind == 'M' ? NSCalendarUnitMonth
      : kind == 'd' || kind == 'D' ? NSCalendarUnitDay : kind == 'h' ? NSCalendarUnitHour : NSCalendarUnitMinute;
  if (kind == 'a') return YES;
  return [p _apxAllows:kind == 'D' ? [self _apxDay:value] : [self _apxDateWith:kind value:value] unit:unit];
}

// ---- The wheels' texts and turns ----

static NSString *filled(NSString *pattern, unichar letter, NSString *number) {  // "d日" -> "15日"
  NSMutableString *s = [NSMutableString string];
  BOOL quoted = NO, done = NO;
  for (NSUInteger i = 0; i < pattern.length; i++) {
    unichar c = [pattern characterAtIndex:i];
    if (c == '\'') {
      quoted = !quoted;
    } else if (quoted || !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'))) {
      [s appendFormat:@"%C", c];
    } else if (c == letter && !done) {
      [s appendString:number];
      done = YES;
    }
  }
  return done ? [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] : number;
}
- (NSString *)_apxTitle:(unichar)kind row:(NSInteger)row {
  UIDatePicker *p = _picker;
  NSInteger v = [self _apxValue:row kind:kind];
  switch (kind) {
    case 'D': {
      NSDate *day = [self _apxDay:v];
      if ([[p _apxCalendar] isDateInToday:day]) {
        NSDateFormatter *f = [[NSDateFormatter alloc] init];
        f.locale = [p _apxLocale];
        f.calendar = [p _apxCalendar];
        f.timeZone = [p _apxCalendar].timeZone;
        f.dateStyle = NSDateFormatterMediumStyle;
        f.timeStyle = NSDateFormatterNoStyle;
        f.doesRelativeDateFormatting = YES;
        return [f stringFromDate:day];
      }
      return [[p _apxText:day template:@"EEEMMMd"] stringByReplacingOccurrencesOfString:@"," withString:@""];
    }
    case 'M': return v < (NSInteger)_months.count ? _months[(NSUInteger)v] : @"";
    case 'd': return filled(_dayPattern, 'd', apx_number(v + 1, 1, [p _apxLocale]));
    case 'y': return filled(_yearPattern, 'y', apx_number(v, 1, [p _apxLocale]));
    case 'h': {
      if ([_hourPattern containsString:@"HH"]) return apx_number(v, 2, [p _apxLocale]);
      if ([_hourPattern containsString:@"H"]) return apx_number(v, 1, [p _apxLocale]);
      if ([_hourPattern containsString:@"K"]) return apx_number(v % 12, 1, [p _apxLocale]);
      return apx_number(v % 12 ?: 12, 1, [p _apxLocale]);
    }
    case 'm': return apx_number(v, 2, [p _apxLocale]);
    case 'a': return v ? [p _apxCalendar].PMSymbol : [p _apxCalendar].AMSymbol;
  }
  return apx_number(v, 1, [p _apxLocale]);
}
- (NSAttributedString *)pickerView:(UIPickerView *)v attributedTitleForRow:(NSInteger)row forComponent:(NSInteger)i {
  unichar kind = [_kinds characterAtIndex:(NSUInteger)i];
  NSMutableParagraphStyle *style = [[NSMutableParagraphStyle alloc] init];
  style.alignment = kind == 'D' ? NSTextAlignmentRight : NSTextAlignmentCenter;
  BOOL possible = kind == 'H' || kind == 'N' || [self _apxPossible:[self _apxValue:row kind:kind] kind:kind];
  UIDatePicker *p = _picker;
  UIColor *color = possible && p.enabled ? p.textColor ?: UIColor.labelColor : UIColor.tertiaryLabelColor;
  return [[NSAttributedString alloc]
      initWithString:[self _apxTitle:kind row:row]
          attributes:@{NSParagraphStyleAttributeName : style, NSForegroundColorAttributeName : color}];
}
- (void)pickerView:(UIPickerView *)v didSelectRow:(NSInteger)row inComponent:(NSInteger)i {
  unichar kind = [_kinds characterAtIndex:(NSUInteger)i];
  UIDatePicker *p = _picker;
  if (kind == 'H' || kind == 'N') {
    [p _apxPickedDuration:([self _apxChosen:'H'] * 60 + [self _apxChosen:'N']) * 60.0];
    return;
  }
  [p _apxPicked:[self _apxDateWith:kind value:[self _apxValue:row kind:kind]]];
}
@end
