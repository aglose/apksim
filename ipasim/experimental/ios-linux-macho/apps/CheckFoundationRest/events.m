// Events that repeat, and the pages that make and show events.
#import "Check.h"
#import <EventKitUI/EventKitUI.h>
static NSDate *day(int month, int d, int hour) {
  NSDateComponents *c = [NSDateComponents new];
  c.year = 2031, c.month = month, c.day = d, c.hour = hour;
  return [NSCalendar.currentCalendar dateFromComponents:c];
}
static NSArray<EKEvent *> *between(EKEventStore *s, NSDate *a, NSDate *b) {
  return [[s eventsMatchingPredicate:[s predicateForEventsWithStartDate:a endDate:b calendars:nil]] sortedArrayUsingSelector:@selector(compareStartDateWithEvent:)];
}
@interface Asked : NSObject <EKEventEditViewDelegate, EKEventViewDelegate, EKCalendarChooserDelegate>
@end
@implementation Asked {
 @public
  int ended, chosen;
  EKEventEditViewAction action;
}
- (void)eventEditViewController:(EKEventEditViewController *)c didCompleteWithAction:(EKEventEditViewAction)a { ended++, action = a; }
- (void)eventViewController:(EKEventViewController *)c didCompleteWithAction:(EKEventViewAction)a {}
- (void)calendarChooserSelectionDidChange:(EKCalendarChooser *)c { chosen++; }
@end
static UIView *find(UIView *v, BOOL (^good)(UIView *)) {
  if (good(v)) return v;
  for (UIView *s in v.subviews) {
    UIView *f = find(s, good);
    if (f) return f;
  }
  return nil;
}
static UITextField *field(UIView *v, NSString *hint) {
  return (id)find(v, ^BOOL(UIView *x) { return [x isKindOfClass:UITextField.class] && [((UITextField *)x).placeholder isEqual:hint]; });
}
static BOOL shows(UIView *v, NSString *text) {
  return find(v, ^BOOL(UIView *x) { return [x isKindOfClass:UILabel.class] && [((UILabel *)x).text containsString:text]; }) != nil;
}
static void press(UIBarButtonItem *b) { [UIApplication.sharedApplication sendAction:b.action to:b.target from:b forEvent:nil]; }
void events(void) {
  EKEventStore *s = [EKEventStore new];
  __block int granted = -1;
  [s requestFullAccessToEventsWithCompletion:^(BOOL ok, NSError *e) { granted = ok; }];
  NEED(waits(^{ return (BOOL)(granted >= 0); }) && granted == 1);
  NSError *e;
  EKEvent *v = [EKEvent eventWithEventStore:s];
  v.title = @"Choir", v.startDate = day(3, 3, 19), v.endDate = day(3, 3, 21), v.calendar = s.defaultCalendarForNewEvents;
  v.recurrenceRules = @[[[EKRecurrenceRule alloc] initRecurrenceWithFrequency:EKRecurrenceFrequencyWeekly interval:1 daysOfTheWeek:@[[EKRecurrenceDayOfWeek dayOfWeek:EKWeekdayMonday], [EKRecurrenceDayOfWeek dayOfWeek:EKWeekdayThursday]]
                                                                 daysOfTheMonth:nil monthsOfTheYear:nil weeksOfTheYear:nil daysOfTheYear:nil setPositions:nil end:[EKRecurrenceEnd recurrenceEndWithOccurrenceCount:6]]];
  CHECK([s saveEvent:v span:EKSpanFutureEvents error:&e]);
  NSArray<EKEvent *> *all = between(s, day(3, 1, 0), day(5, 1, 0));
  CHECK(all.count == 6);
  SAME(all.count > 1 ? all[1].startDate : nil, day(3, 6, 19));
  if (all.count == 6) {
    CHECK([s removeEvent:all[1] span:EKSpanThisEvent error:&e]);
    all[2].title = @"Concert";
    CHECK([s saveEvent:all[2] span:EKSpanThisEvent error:&e]);
    NSArray<EKEvent *> *now = between(s, day(3, 1, 0), day(5, 1, 0));
    SAME([[now valueForKey:@"title"] componentsJoinedByString:@" "], @"Choir Concert Choir Choir Choir");
    CHECK(now.count == 5 && now[1].isDetached && !now[2].isDetached);
    CHECK([s removeEvent:now[3] span:EKSpanFutureEvents error:&e]);
    CHECK(between(s, day(3, 1, 0), day(5, 1, 0)).count == 3);
  }
  // "The last Friday of every month", without an end.
  EKEvent *m = [EKEvent eventWithEventStore:s];
  m.title = @"Pay", m.startDate = day(6, 27, 9), m.endDate = day(6, 27, 10), m.calendar = s.defaultCalendarForNewEvents;
  m.recurrenceRules = @[[[EKRecurrenceRule alloc] initRecurrenceWithFrequency:EKRecurrenceFrequencyMonthly interval:1 daysOfTheWeek:@[[EKRecurrenceDayOfWeek dayOfWeek:EKWeekdayFriday weekNumber:-1]]
                                                                 daysOfTheMonth:nil monthsOfTheYear:nil weeksOfTheYear:nil daysOfTheYear:nil setPositions:nil end:nil]];
  EKStructuredLocation *office = [EKStructuredLocation locationWithTitle:@"Office"];
  office.geoLocation = [[CLLocation alloc] initWithLatitude:52.5 longitude:13.4], office.radius = 80;
  EKAlarm *arriving = [EKAlarm alarmWithRelativeOffset:0];
  arriving.structuredLocation = office, arriving.proximity = EKAlarmProximityEnter;
  m.structuredLocation = office, m.alarms = @[arriving];
  CHECK([s saveEvent:m span:EKSpanThisEvent error:&e]);
  EKEvent *kept = [[EKEventStore new] eventWithIdentifier:m.eventIdentifier];
  SAME(kept.structuredLocation, office);
  SAME(kept.location, @"Office");
  CHECK([kept.alarms.firstObject isEqual:arriving] && kept.alarms.firstObject.proximity == EKAlarmProximityEnter && !kept.hasAttendees && kept.birthdayPersonID == -1);
  all = between(s, day(7, 1, 0), day(9, 1, 0));
  SAME([all valueForKey:@"startDate"], (@[day(7, 25, 9), day(8, 29, 9)]));

  UIViewController *root = UIApplication.sharedApplication.delegate.window.rootViewController;
  Asked *asked = [Asked new];
  EKEventEditViewController *page = [EKEventEditViewController new];
  page.eventStore = s, page.editViewDelegate = asked;
  __block BOOL up = NO;
  [root presentViewController:page animated:NO completion:^{ up = YES; }];
  NEED(waits(^{ return up; }));
  [page.view layoutIfNeeded];
  UITextField *title = field(page.view, @"Title");
  CHECK(title);
  title.text = @"Lunch";
  field(page.view, @"Location or Video Call").text = @"Canteen";
  SAME(page.topViewController.navigationItem.rightBarButtonItem.title, @"Add");
  press(page.topViewController.navigationItem.rightBarButtonItem);
  CHECK(asked->ended == 1 && asked->action == EKEventEditViewActionSaved);
  EKEvent *made = [[EKEventStore new] eventWithIdentifier:page.event.eventIdentifier];
  SAME(made.title, @"Lunch");
  SAME(made.location, @"Canteen");
  up = NO;
  [page dismissViewControllerAnimated:NO completion:^{ up = YES; }];
  NEED(waits(^{ return up; }));
  CHECK(asked->ended == 1);

  EKEventViewController *look = [EKEventViewController new];
  look.event = made, look.allowsEditing = YES, look.delegate = asked;
  UINavigationController *n = [[UINavigationController alloc] initWithRootViewController:look];
  up = NO;
  [root presentViewController:n animated:NO completion:^{ up = YES; }];
  NEED(waits(^{ return up; }) && waits(^{ return shows(n.view, @"Lunch"); }) && shows(n.view, @"Canteen"));
  press(look.navigationItem.rightBarButtonItem);
  NEED(waits(^{ return (BOOL)([look.presentedViewController isKindOfClass:EKEventEditViewController.class] && field(look.presentedViewController.view, @"Title")); }));
  EKEventEditViewController *inner = (id)look.presentedViewController;
  field(inner.view, @"Title").text = @"Late lunch";
  press(inner.topViewController.navigationItem.rightBarButtonItem);
  NEED(waits(^{ return (BOOL)(!look.presentedViewController && shows(n.view, @"Late lunch")); }));

  EKCalendarChooser *c = [[EKCalendarChooser alloc] initWithSelectionStyle:EKCalendarChooserSelectionStyleSingle displayStyle:EKCalendarChooserDisplayAllCalendars entityType:EKEntityTypeEvent eventStore:s];
  c.delegate = asked, c.showsDoneButton = YES;
  [n pushViewController:c animated:NO];
  [n.view layoutIfNeeded];
  UITableView *t = (id)find(c.view, ^BOOL(UIView *x) { return [x isKindOfClass:UITableView.class]; });
  CHECK(t && c.selectedCalendars.count == 0);
  [t.delegate tableView:t didSelectRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
  CHECK(asked->chosen == 1 && c.selectedCalendars.count == 1);
  [root dismissViewControllerAnimated:NO completion:nil];
}
