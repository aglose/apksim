// A calendar view: months that are turned with a finger, the arrows and the wheels, decorations, limits and the three selections.
#import <UIKit/UIKit.h>

static NSString *text(NSDateComponents *d) {
  if (!d) return @"none";
  if (d.weekOfYear != NSDateComponentUndefined) return [NSString stringWithFormat:@"week %d of %d", (int)d.weekOfYear, (int)d.yearForWeekOfYear];
  return [NSString stringWithFormat:@"%d-%d-%d", (int)d.year, (int)d.month, d.day == NSDateComponentUndefined ? 0 : (int)d.day];
}
static NSDateComponents *day(NSInteger y, NSInteger m, NSInteger d) {
  NSDateComponents *c = [NSDateComponents new];
  c.year = y; c.month = m; c.day = d;
  return c;
}

@interface AppDelegate : UIResponder <UIApplicationDelegate, UICalendarViewDelegate, UICalendarSelectionSingleDateDelegate,
                                      UICalendarSelectionMultiDateDelegate, UICalendarSelectionWeekOfYearDelegate>
@property (strong, nonatomic) UIWindow *window;
@property (strong, nonatomic) UICalendarView *calendar;
@property (strong, nonatomic) UILabel *says;
@property (nonatomic) BOOL starred;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)a didFinishLaunchingWithOptions:(NSDictionary *)o {
  UIViewController *page = [UIViewController new];
  page.view.backgroundColor = UIColor.whiteColor;
  UICalendarView *c = self.calendar = [UICalendarView new];
  NSCalendar *g = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  g.firstWeekday = 1;
  c.calendar = g;
  c.locale = [NSLocale localeWithLocaleIdentifier:@"en_US"];
  c.timeZone = [NSTimeZone timeZoneWithName:@"UTC"];
  c.delegate = self;
  c.availableDateRange = [[NSDateInterval alloc] initWithStartDate:[g dateFromComponents:day(2024, 1, 10)] endDate:[g dateFromComponents:day(2024, 5, 20)]];
  c.visibleDateComponents = day(2024, 3, 1);
  c.selectionBehavior = [[UICalendarSelectionSingleDate alloc] initWithDelegate:self];
  c.translatesAutoresizingMaskIntoConstraints = NO;
  self.says = [UILabel new];
  self.says.text = @"-";
  UIStackView *buttons = [[UIStackView alloc] initWithFrame:CGRectMake(10, 760, 380, 40)];
  buttons.distribution = UIStackViewDistributionFillEqually;
  for (NSString *name in @[ @"one", @"many", @"weeks", @"star", @"april", @"state" ]) {
    UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
    [b setTitle:name forState:UIControlStateNormal];
    [b addTarget:self action:NSSelectorFromString(name) forControlEvents:UIControlEventTouchUpInside];
    [buttons addArrangedSubview:b];
  }
  self.says.frame = CGRectMake(20, 700, 360, 40);
  [page.view addSubview:c];
  [page.view addSubview:self.says];
  [page.view addSubview:buttons];
  [NSLayoutConstraint activateConstraints:@[
    [c.topAnchor constraintEqualToAnchor:page.view.safeAreaLayoutGuide.topAnchor],
    [c.leadingAnchor constraintEqualToAnchor:page.view.leadingAnchor], [c.trailingAnchor constraintEqualToAnchor:page.view.trailingAnchor]]];
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = page;
  [self.window makeKeyAndVisible];
  return YES;
}
- (void)say:(NSString *)text { self.says.text = text; }
- (void)one {
  UICalendarSelectionSingleDate *s = [[UICalendarSelectionSingleDate alloc] initWithDelegate:self];
  self.calendar.selectionBehavior = s;
  s.selectedDate = day(2024, 3, 14);
  [self say:@"now one"];
}
- (void)many {
  UICalendarSelectionMultiDate *s = [[UICalendarSelectionMultiDate alloc] initWithDelegate:self];
  s.selectedDates = @[ day(2024, 3, 4) ];
  self.calendar.selectionBehavior = s;
  [self say:@"now many"];
}
- (void)weeks {
  self.calendar.selectionBehavior = [[UICalendarSelectionWeekOfYear alloc] initWithDelegate:self];
  [self say:@"now weeks"];
}
- (void)star {
  self.starred = YES;
  [self.calendar reloadDecorationsForDateComponents:@[ day(2024, 3, 6) ] animated:YES];
}
- (void)april { [self.calendar setVisibleDateComponents:day(2024, 4, 9) animated:YES]; }

// What stands in the log: the days that say they are chosen, and those that cannot be, as VoiceOver hears it.
- (void)state {
  NSMutableArray *chosen = [NSMutableArray array], *off = [NSMutableArray array], *todo = [NSMutableArray arrayWithObject:self.calendar];
  while (todo.count) {
    UIView *v = todo.lastObject;
    [todo removeLastObject];
    [todo addObjectsFromArray:v.subviews];
    CGRect at = [v convertRect:v.bounds toView:self.calendar];
    if (!v.isAccessibilityElement || !v.accessibilityLabel || !CGRectContainsPoint(self.calendar.bounds, CGPointMake(CGRectGetMidX(at), CGRectGetMidY(at)))) continue;
    if (v.accessibilityTraits & UIAccessibilityTraitSelected) [chosen addObject:v.accessibilityLabel];
    if (v.accessibilityTraits & UIAccessibilityTraitNotEnabled) [off addObject:v.accessibilityLabel];
  }
  NSLog(@"chosen <%@> off <%@>", [chosen componentsJoinedByString:@"|"], [off componentsJoinedByString:@"|"]);
}

- (UICalendarViewDecoration *)calendarView:(UICalendarView *)v decorationForDateComponents:(NSDateComponents *)d {
  if (d.month != 3) return nil;
  if (d.day == 5) return [UICalendarViewDecoration decorationWithColor:UIColor.redColor size:UICalendarViewDecorationSizeLarge];
  if (d.day == 6 && self.starred)
    return [UICalendarViewDecoration decorationWithImage:[UIImage systemImageNamed:@"star.fill"] color:UIColor.greenColor size:UICalendarViewDecorationSizeLarge];
  if (d.day == 7)
    return [UICalendarViewDecoration decorationWithCustomViewProvider:^{
      UILabel *l = [UILabel new];
      l.text = @"tea";
      l.font = [UIFont systemFontOfSize:11];
      return l;
    }];
  return d.day == 8 ? [UICalendarViewDecoration new] : nil;
}
- (void)calendarView:(UICalendarView *)v didChangeVisibleDateComponentsFrom:(NSDateComponents *)d {
  NSLog(@"month %@ after %@", text(v.visibleDateComponents), text(d));
}
- (BOOL)dateSelection:(UICalendarSelectionSingleDate *)s canSelectDate:(NSDateComponents *)d { return d.day != 15 || !d; }
- (void)dateSelection:(UICalendarSelectionSingleDate *)s didSelectDate:(NSDateComponents *)d {
  [self say:[NSString stringWithFormat:@"day %@ %d", text(d), s.selectedDate == d || [s.selectedDate isEqual:d]]];
}
- (BOOL)multiDateSelection:(UICalendarSelectionMultiDate *)s canSelectDate:(NSDateComponents *)d { return s.selectedDates.count < 3; }
- (BOOL)multiDateSelection:(UICalendarSelectionMultiDate *)s canDeselectDate:(NSDateComponents *)d { return d.day != 4; }
- (void)tell:(UICalendarSelectionMultiDate *)s {
  [self say:[NSString stringWithFormat:@"days %@", [[s.selectedDates valueForKey:@"day"] componentsJoinedByString:@","]]];
  [s updateSelectableDates];
}
- (void)multiDateSelection:(UICalendarSelectionMultiDate *)s didSelectDate:(NSDateComponents *)d { [self tell:s]; }
- (void)multiDateSelection:(UICalendarSelectionMultiDate *)s didDeselectDate:(NSDateComponents *)d { [self tell:s]; }
- (void)weekOfYearSelection:(UICalendarSelectionWeekOfYear *)s didSelectWeekOfYear:(NSDateComponents *)w { [self say:text(w)]; }
@end
int main(int argc, char **argv) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"AppDelegate"); }
}
