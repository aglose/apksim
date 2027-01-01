#import "Pages.h"
#import <objc/runtime.h>

static void keep(UIView *view, id object) { objc_setAssociatedObject(view, "kept", object, OBJC_ASSOCIATION_RETAIN); }

@interface CTFruit : NSObject <UIPickerViewDataSource, UIPickerViewDelegate>
@end
@implementation CTFruit
- (NSArray *)names {
  return [@"Apple Banana Cherry Date Elderberry Fig Grape Honeydew Imbe Jackfruit Kiwi Lemon"
      componentsSeparatedByString:@" "];
}
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)v { return 3; }
- (NSInteger)pickerView:(UIPickerView *)v numberOfRowsInComponent:(NSInteger)c { return c == 2 ? 3 : 12; }
- (UIView *)pickerView:(UIPickerView *)v viewForRow:(NSInteger)r forComponent:(NSInteger)c reusingView:(UIView *)old {
  UILabel *l = (UILabel *)old ?: [[UILabel alloc] init];
  l.font = [UIFont systemFontOfSize:19];
  l.textAlignment = NSTextAlignmentCenter;
  l.textColor = c == 2 ? @[ UIColor.systemRedColor, UIColor.systemGreenColor, UIColor.systemBlueColor ][(NSUInteger)r]
                       : UIColor.labelColor;
  l.text = c == 0   ? self.names[(NSUInteger)r]
           : c == 1 ? [NSString stringWithFormat:@"%ld kg", (long)r + 1]
                    : @[ @"red", @"green", @"blue" ][(NSUInteger)r];
  return l;
}
- (void)pickerView:(UIPickerView *)v didSelectRow:(NSInteger)r inComponent:(NSInteger)c {
  event(@"%ld in %ld", (long)r, (long)c);
}
@end

@interface CTDates : NSObject
@end
@implementation CTDates
- (void)changed:(UIDatePicker *)picker {
  if (picker.datePickerMode == UIDatePickerModeCountDownTimer) return event(@"%g s", picker.countDownDuration);
  NSDateFormatter *f = [[NSDateFormatter alloc] init];
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  f.dateFormat = @"yyyy-MM-dd HH:mm";
  event(@"%@", [f stringFromDate:picker.date]);
}
@end

static NSDate *day(NSInteger year, NSInteger month, NSInteger day, NSInteger hour, NSInteger minute) {
  NSDateComponents *c = [[NSDateComponents alloc] init];
  c.year = year, c.month = month, c.day = day, c.hour = hour, c.minute = minute;
  return [NSCalendar.currentCalendar dateFromComponents:c];
}

@implementation CTPagesController (Pickers)
- (void)showFruit {
  CTFruit *fruit = [[CTFruit alloc] init];
  UIPickerView *v = [[UIPickerView alloc] initWithFrame:CGRectMake(0, 10, self.page.bounds.size.width, 216)];
  v.accessibilityIdentifier = @"fruit";
  v.dataSource = fruit;
  v.delegate = fruit;
  keep(v, fruit);
  [v selectRow:4 inComponent:0 animated:NO];
  [self.page addSubview:v];
  UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
  b.frame = CGRectMake(20, 240, 200, 40);
  [b setTitle:@"Turn to Kiwi" forState:UIControlStateNormal];
  [b addAction:[UIAction actionWithHandler:^(UIAction *a) { [v selectRow:10 inComponent:0 animated:YES]; }]
      forControlEvents:UIControlEventTouchUpInside];
  [self.page addSubview:b];
  UIPickerView *keys = [[UIPickerView alloc] init];  // instead of the keyboard
  keys.accessibilityIdentifier = @"keys";
  keys.dataSource = fruit;
  UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(20, 290, 300, 40)];
  field.borderStyle = UITextBorderStyleRoundedRect;
  field.accessibilityIdentifier = @"field";
  field.inputView = keys;
  [self.page addSubview:field];
}
- (UIDatePicker *)picker:(UIDatePickerMode)mode style:(UIDatePickerStyle)style at:(CGFloat)y {
  CTDates *dates = [[CTDates alloc] init];
  UIDatePicker *v = [[UIDatePicker alloc] init];
  v.preferredDatePickerStyle = style;
  v.datePickerMode = mode;
  v.date = day(2026, 6, 3, 9, 41);
  [v addTarget:dates action:@selector(changed:) forControlEvents:UIControlEventValueChanged];
  keep(v, dates);
  CGRect f = v.frame;
  f.origin = CGPointMake((self.page.bounds.size.width - f.size.width) / 2, y);
  v.frame = f;
  [self.page addSubview:v];
  return v;
}
- (void)showWheels {
  [self picker:UIDatePickerModeDate style:UIDatePickerStyleWheels at:0].maximumDate = day(2027, 3, 15, 12, 0);
  [self picker:UIDatePickerModeDateAndTime style:UIDatePickerStyleWheels at:216].minuteInterval = 1;
  [self picker:UIDatePickerModeCountDownTimer style:UIDatePickerStyleAutomatic at:432].countDownDuration = 5400;
}
- (void)showCompact {
  [self picker:UIDatePickerModeDateAndTime style:UIDatePickerStyleAutomatic at:20];
  UIDatePicker *german = [self picker:UIDatePickerModeDateAndTime style:UIDatePickerStyleCompact at:80];
  german.locale = [NSLocale localeWithLocaleIdentifier:@"de_DE"];
  [self picker:UIDatePickerModeTime style:UIDatePickerStyleCompact at:140].enabled = NO;
}
- (void)showInline {
  UIDatePicker *v = [self picker:UIDatePickerModeDateAndTime style:UIDatePickerStyleInline at:0];
  v.minimumDate = day(2026, 5, 20, 0, 0);
}
@end
