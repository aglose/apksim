#import "Check.h"

@interface CTRows : NSObject <UIPickerViewDataSource, UIPickerViewDelegate>
@property (nonatomic, strong) NSMutableArray<NSMutableArray<NSString *> *> *rows;
@property (nonatomic) int chosen;
@end
@implementation CTRows
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)v { return (NSInteger)_rows.count; }
- (NSInteger)pickerView:(UIPickerView *)v numberOfRowsInComponent:(NSInteger)c {
  return (NSInteger)_rows[(NSUInteger)c].count;
}
- (NSString *)pickerView:(UIPickerView *)v titleForRow:(NSInteger)r forComponent:(NSInteger)c {
  return _rows[(NSUInteger)c][(NSUInteger)r];
}
- (CGFloat)pickerView:(UIPickerView *)v widthForComponent:(NSInteger)c { return c ? 60 : 150; }
- (void)pickerView:(UIPickerView *)v didSelectRow:(NSInteger)r inComponent:(NSInteger)c { _chosen++; }
@end

@interface CTCounter : NSObject
@property (nonatomic) int count;
@end
@implementation CTCounter
- (void)changed:(id)sender { _count++; }
@end

static NSDate *at(NSString *text) {
  NSDateFormatter *f = [[NSDateFormatter alloc] init];
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  f.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
  f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
  return [f dateFromString:text];
}

void check_pickers(UIView *place) {
  CTRows *rows = [[CTRows alloc] init];
  rows.rows = [@[ [@[ @"a", @"b", @"c", @"d" ] mutableCopy], [@[ @"1", @"2" ] mutableCopy] ] mutableCopy];
  UIPickerView *v = [[UIPickerView alloc] init];
  NEAR(v.intrinsicContentSize.height, 216);
  v.dataSource = rows;
  v.delegate = rows;
  CHECK(v.numberOfComponents == 2 && [v numberOfRowsInComponent:0] == 4 && [v numberOfRowsInComponent:1] == 2);
  CHECK([v selectedRowInComponent:0] == 0);
  [v selectRow:2 inComponent:0 animated:NO];
  CHECK([v selectedRowInComponent:0] == 2 && [v selectedRowInComponent:1] == 0);
  v.frame = CGRectMake(0, 0, 320, 216);
  [place addSubview:v];
  [v layoutIfNeeded];
  CHECK([v selectedRowInComponent:0] == 2);
  NEAR([v rowSizeForComponent:0].width, 150);
  SAME(((UILabel *)[v viewForRow:3 forComponent:0]).text, @"d");
  CHECK([v viewForRow:3 forComponent:1] == nil);
  // Fewer rows than the chosen one: the last is chosen, and none of this is the user's doing.
  [rows.rows[0] removeObjectsInRange:NSMakeRange(1, 3)];
  [v reloadComponent:0];
  CHECK([v selectedRowInComponent:0] == 0 && [v numberOfRowsInComponent:0] == 1);
  [rows.rows removeObjectAtIndex:0];
  [v reloadAllComponents];
  CHECK(v.numberOfComponents == 1 && [v numberOfRowsInComponent:0] == 2);
  CHECK(rows.chosen == 0);

  UIDatePicker *d = [[UIDatePicker alloc] init];
  CTCounter *counter = [[CTCounter alloc] init];
  [d addTarget:counter action:@selector(changed:) forControlEvents:UIControlEventValueChanged];
  CHECK(d.datePickerMode == UIDatePickerModeDateAndTime && d.minuteInterval == 1 && d.minimumDate == nil &&
        d.maximumDate == nil);
  CHECK(d.preferredDatePickerStyle == UIDatePickerStyleAutomatic && d.datePickerStyle == UIDatePickerStyleCompact);
  CHECK(fabs(d.date.timeIntervalSinceNow) < 5);
  SAME(d.calendar.calendarIdentifier, NSCalendarIdentifierGregorian);
  d.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
  d.date = at(@"2026-06-03 09:43:20");
  SAME(d.date, at(@"2026-06-03 09:43:20"));
  d.minimumDate = at(@"2026-06-10 00:00:00");
  SAME(d.date, at(@"2026-06-10 00:00:00"));
  d.maximumDate = at(@"2026-06-20 00:00:00");
  d.date = at(@"2027-01-01 00:00:00");
  SAME(d.date, at(@"2026-06-20 00:00:00"));
  d.maximumDate = at(@"2026-06-01 00:00:00");  // before the minimum: neither counts
  d.date = at(@"2027-01-01 00:00:00");
  SAME(d.date, at(@"2027-01-01 00:00:00"));
  d.minimumDate = d.maximumDate = nil;
  d.minuteInterval = 7;
  CHECK(d.minuteInterval == 1);
  d.minuteInterval = 15;
  d.date = at(@"2026-06-03 09:43:20");
  SAME(d.date, at(@"2026-06-03 09:30:00"));
  d.datePickerMode = UIDatePickerModeCountDownTimer;
  CHECK(d.datePickerStyle == UIDatePickerStyleWheels);
  d.countDownDuration = 3600 + 46 * 60;
  NEAR(d.countDownDuration, 3600 + 45 * 60);
  d.datePickerMode = UIDatePickerModeDate;
  d.preferredDatePickerStyle = UIDatePickerStyleInline;
  CHECK(d.datePickerStyle == UIDatePickerStyleInline);
  CHECK(d.intrinsicContentSize.width == 320 && d.intrinsicContentSize.height > 280);
  d.preferredDatePickerStyle = UIDatePickerStyleWheels;
  NEAR(d.intrinsicContentSize.height, 216);
  CHECK(counter.count == 0);

  // What a compact one has opened goes with it, also when it is just fading out.
  for (int closing = 0; closing < 2; closing++) {
    UIDatePicker *small = [[UIDatePicker alloc] init];
    small.datePickerMode = UIDatePickerModeTime;
    [place addSubview:small];
    [small layoutIfNeeded];
    UIWindow *window = place.window;
    NSUInteger before = window.subviews.count;
    UIControl *pill = (UIControl *)small.subviews.firstObject;
    [pill sendActionsForControlEvents:UIControlEventTouchUpInside];
    CHECK(window && window.subviews.count == before + 1);
    if (closing) [pill sendActionsForControlEvents:UIControlEventTouchUpInside];
    [small removeFromSuperview];
    CHECK(window.subviews.count == before);
  }
  // The app takes it away itself when it hears of the end.
  UIDatePicker *once = [[UIDatePicker alloc] init];
  once.datePickerMode = UIDatePickerModeTime;
  [place addSubview:once];
  [once layoutIfNeeded];
  __block int ends = 0;
  __weak UIDatePicker *weak = once;
  [once addAction:[UIAction actionWithHandler:^(UIAction *a) {
          if (++ends < 5) [weak removeFromSuperview];
        }]
      forControlEvents:UIControlEventEditingDidEnd];
  UIControl *shown = (UIControl *)once.subviews.firstObject;
  [shown sendActionsForControlEvents:UIControlEventTouchUpInside];
  [shown sendActionsForControlEvents:UIControlEventTouchUpInside];
  CHECK(ends == 1 && !once.superview);
}
