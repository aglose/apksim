// Groups and what a contact is linked with; events and reminders that repeat.
#import "check.h"
#import <Contacts/Contacts.h>
#import <EventKit/EventKit.h>

static NSString *names(NSArray *groups) { return [[groups valueForKey:@"name"] componentsJoinedByString:@" "]; }
void people(void) {
  CNContactStore *store = [CNContactStore new];
  __block BOOL may = NO;
  [store requestAccessForEntityType:CNEntityTypeContacts completionHandler:^(BOOL ok, NSError *e) { may = ok; }];
  if (!waited(5, ^{ return may; })) { CHECK(NO, "contacts", "no access"); return; }
  NSError *error = nil;
  CNMutableContact *ann = [CNMutableContact new], *ben = [CNMutableContact new];
  ann.givenName = @"Ann", ben.givenName = @"Ben";
  ann.contactRelations = @[ [CNLabeledValue labeledValueWithLabel:@"friend" value:[CNContactRelation contactRelationWithName:@"Ben"]] ];
  ann.socialProfiles = @[ [CNLabeledValue labeledValueWithLabel:nil value:[[CNSocialProfile alloc] initWithUrlString:@"https://example.com/ann" username:@"ann" userIdentifier:nil service:@"Example"]] ];
  ann.instantMessageAddresses = @[ [CNLabeledValue labeledValueWithLabel:nil value:[[CNInstantMessageAddress alloc] initWithUsername:@"ann1" service:@"Jabber"]] ];
  CNMutableGroup *work = [CNMutableGroup new], *team = [CNMutableGroup new];
  work.name = @"Work", team.name = @"Team";
  CNSaveRequest *save = [CNSaveRequest new];
  [save addContact:ann toContainerWithIdentifier:nil];
  [save addContact:ben toContainerWithIdentifier:nil];
  [save addGroup:work toContainerWithIdentifier:nil];
  [save addGroup:team toContainerWithIdentifier:store.defaultContainerIdentifier];
  [save addSubgroup:team toGroup:work];
  [save addMember:ann toGroup:work];
  [save addMember:ben toGroup:work];
  [save addMember:ben toGroup:team];
  CHECK([store executeSaveRequest:save error:&error], "save groups", "%s", error.description.UTF8String);
  SAME(names([store groupsMatchingPredicate:nil error:nil]), @"Team Work", "groups");
  SAME(names([store groupsMatchingPredicate:[CNGroup predicateForSubgroupsInGroupWithIdentifier:work.identifier] error:nil]), @"Team", "subgroups");
  SAME(names([store groupsMatchingPredicate:[CNGroup predicateForGroupsWithIdentifiers:@[ work.identifier ]] error:nil]), @"Work", "group by identifier");
  SAME(names([store groupsMatchingPredicate:[CNGroup predicateForGroupsInContainerWithIdentifier:@"none"] error:nil]), @"", "another container");
  NEAR([store containersMatchingPredicate:[CNContainer predicateForContainerOfGroupWithIdentifier:team.identifier] error:nil].count, 1, 0, "container of a group");
  NSString * (^in)(CNGroup *) = ^(CNGroup *g) {
    NSArray *all = [store unifiedContactsMatchingPredicate:[CNContact predicateForContactsInGroupWithIdentifier:g.identifier]
                                               keysToFetch:@[ CNContactGivenNameKey, CNContactSocialProfilesKey, CNContactRelationsKey, CNContactInstantMessageAddressesKey ] error:nil];
    return [[[all valueForKey:@"givenName"] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@" "];
  };
  SAME(in(work), @"Ann Ben", "members");
  SAME(in(team), @"Ben", "members of a subgroup");
  CNContact *got = [store unifiedContactWithIdentifier:ann.identifier keysToFetch:@[ CNContactSocialProfilesKey, CNContactRelationsKey, CNContactInstantMessageAddressesKey ] error:nil];
  SAME(got.socialProfiles.firstObject.value.urlString, @"https://example.com/ann", "social profile");
  SAME(got.contactRelations.firstObject.value, [CNContactRelation contactRelationWithName:@"Ben"], "relation");
  SAME(got.instantMessageAddresses.firstObject.value.service, @"Jabber", "message address");
  // A circle is refused, and with it all else of its request.
  save = [CNSaveRequest new];
  [save deleteContact:ann];
  [save addSubgroup:work toGroup:team];
  CHECK(![store executeSaveRequest:save error:&error] && error.code == CNErrorCodeContainmentCycle, "a circle of groups", "%s", error.description.UTF8String);
  SAME(in(work), @"Ann Ben", "nothing of it is kept");
  // A predicate that is kept knows of later changes, and what cannot be saved whole is not saved at all.
  NSPredicate *members = [CNContact predicateForContactsInGroupWithIdentifier:team.identifier];
  NSUInteger (^count)(void) = ^{ return [store unifiedContactsMatchingPredicate:members keysToFetch:@[] error:nil].count; };
  NEAR(count(), 1, 0, "one member");
  save = [CNSaveRequest new];
  [save addMember:ann toGroup:team];
  CHECK([store executeSaveRequest:save error:&error], "add a member", "%s", error.description.UTF8String);
  NEAR(count(), 2, 0, "the same predicate, later");
  NSString *file = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/.apksim/contact-groups.plist"], *beside = [file.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"contacts.plist"];
  NSData *was = [NSData dataWithContentsOfFile:beside];
  [NSFileManager.defaultManager setAttributes:@{NSFileImmutable : @YES} ofItemAtPath:file error:nil];
  save = [CNSaveRequest new];
  [save deleteContact:ben];
  CHECK(![store executeSaveRequest:save error:&error] && error.code == CNErrorCodeDataAccessError, "groups that cannot be written", "%s", error.description.UTF8String);
  CHECK(was.length && [[NSData dataWithContentsOfFile:beside] isEqual:was], "the contacts are as before", "they are not");
  [NSFileManager.defaultManager setAttributes:@{NSFileImmutable : @NO} ofItemAtPath:file error:nil];
  NEAR(count(), 2, 0, "nobody is gone");
  save = [CNSaveRequest new];
  work.name = @"Office";
  [save updateGroup:work];
  [save deleteContact:ben];
  [save deleteGroup:team];
  CHECK([store executeSaveRequest:save error:&error], "change groups", "%s", error.description.UTF8String);
  SAME(names([store groupsMatchingPredicate:nil error:nil]), @"Office", "a new name");
  SAME(in(work), @"Ann", "who is gone is no member");
  save = [CNSaveRequest new];
  [save removeMember:ann fromGroup:work];
  CHECK([store executeSaveRequest:save error:&error], "remove a member", "%s", error.description.UTF8String);
  SAME(in(work), @"", "no members");
  save = [CNSaveRequest new];
  [save addMember:ann toGroup:team];
  CHECK(![store executeSaveRequest:save error:&error] && error.code == CNErrorCodeRecordDoesNotExist, "a group that is gone", "%s", error.description.UTF8String);
}

static EKEventStore *events;
static NSDate *day(int y, int m, int d, int h) {
  NSDateComponents *c = [NSDateComponents new];
  c.year = y, c.month = m, c.day = d, c.hour = h;
  return [NSCalendar.currentCalendar dateFromComponents:c];
}
static NSArray<EKEvent *> *between(NSDate *a, NSDate *b) { return [events eventsMatchingPredicate:[events predicateForEventsWithStartDate:a endDate:b calendars:nil]]; }
static NSString *said(NSArray<EKEvent *> *all) {
  NSMutableArray *out = [NSMutableArray array];
  NSDateFormatter *f = [NSDateFormatter new];
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  f.dateFormat = @"M/d";
  for (EKEvent *e in [all sortedArrayUsingSelector:@selector(compareStartDateWithEvent:)]) [out addObject:[f stringFromDate:e.startDate]];
  return [out componentsJoinedByString:@" "];
}
static EKEvent *put(NSString *title, NSDate *start, EKRecurrenceRule *rule) {
  EKEvent *e = [EKEvent eventWithEventStore:events];
  e.title = title, e.startDate = start, e.endDate = [start dateByAddingTimeInterval:3600], e.calendar = events.defaultCalendarForNewEvents;
  if (rule) [e addRecurrenceRule:rule];
  NSError *error = nil;
  CHECK([events saveEvent:e span:EKSpanThisEvent error:&error], "save an event", "%s: %s", title.UTF8String, error.description.UTF8String);
  return e;
}
// What a rule gives in 2025 from `start` on; the event is removed again.
static NSString *gives(NSDate *start, EKRecurrenceRule *rule, NSDate *until) {
  EKEvent *e = put(@"rule", start, rule);
  NSString *s = said(between(day(2025, 1, 1, 0), until));
  [events removeEvent:e span:EKSpanFutureEvents error:nil];
  return s;
}
static EKRecurrenceRule *rule(EKRecurrenceFrequency f, int interval, NSArray *week, NSArray *month, NSArray *positions, int count) {
  return [[EKRecurrenceRule alloc] initRecurrenceWithFrequency:f interval:interval daysOfTheWeek:week daysOfTheMonth:month monthsOfTheYear:nil weeksOfTheYear:nil daysOfTheYear:nil
                                                  setPositions:positions end:count ? [EKRecurrenceEnd recurrenceEndWithOccurrenceCount:count] : nil];
}
void repeats(void) {
  events = [EKEventStore new];
  __block BOOL first = NO, second = NO;
  [events requestAccessToEntityType:EKEntityTypeEvent completion:^(BOOL ok, NSError *e) { first = ok; }];
  [events requestAccessToEntityType:EKEntityTypeReminder completion:^(BOOL ok, NSError *e) { second = ok; }];
  if (!waited(5, ^BOOL { return first && second; })) { CHECK(NO, "events", "no access"); return; }
  NSDate *end = day(2025, 7, 1, 0);
#define D(n) [EKRecurrenceDayOfWeek dayOfWeek:n]
  SAME(gives(day(2025, 1, 30, 9), rule(EKRecurrenceFrequencyDaily, 2, nil, nil, nil, 4), end), @"1/30 2/1 2/3 2/5", "every other day");
  // 2025-01-06 is a Monday.
  SAME(gives(day(2025, 1, 6, 9), rule(EKRecurrenceFrequencyWeekly, 2, @[ D(EKWeekdayMonday), D(EKWeekdayFriday) ], nil, nil, 5), end), @"1/6 1/10 1/20 1/24 2/3", "every other week");
  SAME(gives(day(2025, 1, 31, 9), rule(EKRecurrenceFrequencyMonthly, 1, nil, nil, nil, 3), end), @"1/31 3/31 5/31", "months without the day");
  SAME(gives(day(2025, 1, 31, 9), rule(EKRecurrenceFrequencyMonthly, 1, nil, @[ @-1 ], nil, 3), end), @"1/31 2/28 3/31", "last day of the month");
  SAME(gives(day(2025, 1, 14, 9), rule(EKRecurrenceFrequencyMonthly, 1, @[ [EKRecurrenceDayOfWeek dayOfWeek:EKWeekdayTuesday weekNumber:2] ], nil, nil, 3), end), @"1/14 2/11 3/11", "second Tuesday");
  NSArray *work = @[ D(EKWeekdayMonday), D(EKWeekdayTuesday), D(EKWeekdayWednesday), D(EKWeekdayThursday), D(EKWeekdayFriday) ];
  SAME(gives(day(2025, 1, 31, 9), rule(EKRecurrenceFrequencyMonthly, 1, work, nil, @[ @-1 ], 4), end), @"1/31 2/28 3/31 4/30", "last working day");
  EKRecurrenceRule *until = [[EKRecurrenceRule alloc] initRecurrenceWithFrequency:EKRecurrenceFrequencyDaily interval:1 end:[EKRecurrenceEnd recurrenceEndWithEndDate:day(2025, 1, 4, 9)]];
  SAME(gives(day(2025, 1, 2, 9), until, end), @"1/2 1/3 1/4", "until a date");
  SAME(gives(day(2024, 2, 29, 9), rule(EKRecurrenceFrequencyYearly, 1, nil, nil, nil, 0), day(2028, 12, 1, 0)), @"2/29", "29 February");
  SAME(gives(day(2025, 5, 8, 9), rule(EKRecurrenceFrequencyYearly, 1, nil, nil, nil, 3), day(2030, 1, 1, 0)), @"5/8 5/8 5/8", "years");

  // One of a series is changed, then all from one on, then some are removed.
  EKEvent *run = put(@"Run", day(2025, 3, 3, 8), rule(EKRecurrenceFrequencyDaily, 1, nil, nil, nil, 10));
  NSArray<EKEvent *> *week = between(day(2025, 3, 5, 0), day(2025, 3, 8, 0));
  SAME(said(week), @"3/5 3/6 3/7", "a part of the series");
  week = [week sortedArrayUsingSelector:@selector(compareStartDateWithEvent:)];
  SAME(week[0].eventIdentifier, run.eventIdentifier, "one identifier");
  EKEvent *one = week[1];
  one.title = @"Swim", one.startDate = day(2025, 3, 6, 18), one.endDate = day(2025, 3, 6, 19);
  NSError *error = nil;
  CHECK([events saveEvent:one span:EKSpanThisEvent error:&error], "change one", "%s", error.description.UTF8String);
  CHECK(one.isDetached, "detached", "it is not");
  NSArray *all = [between(day(2025, 3, 1, 0), day(2025, 4, 1, 0)) sortedArrayUsingSelector:@selector(compareStartDateWithEvent:)];
  SAME(said(all), @"3/3 3/4 3/5 3/6 3/7 3/8 3/9 3/10 3/11 3/12", "as many as before");
  SAME([[all subarrayWithRange:NSMakeRange(2, 3)] valueForKey:@"title"], (@[ @"Run", @"Swim", @"Run" ]), "only one has another name");
  EKEvent *later = all[5];
  later.title = @"Ride", later.startDate = day(2025, 3, 8, 10), later.endDate = day(2025, 3, 8, 11);
  CHECK([events saveEvent:later span:EKSpanFutureEvents error:&error], "change those that follow", "%s", error.description.UTF8String);
  all = [between(day(2025, 3, 1, 0), day(2025, 4, 1, 0)) sortedArrayUsingSelector:@selector(compareStartDateWithEvent:)];
  SAME([[all valueForKey:@"title"] componentsJoinedByString:@" "], @"Run Run Run Swim Run Ride Ride Ride Ride Ride", "those that follow");
  CHECK([events removeEvent:all[1] span:EKSpanThisEvent error:&error], "remove one", "%s", error.description.UTF8String);
  CHECK([events removeEvent:all[7] span:EKSpanFutureEvents error:&error], "remove the rest", "%s", error.description.UTF8String);
  SAME(said(between(day(2025, 3, 1, 0), day(2025, 4, 1, 0))), @"3/3 3/5 3/6 3/7 3/8 3/9", "after the removals");
  EKEventStore *other = [EKEventStore new];  // it reads what is kept
  NEAR([other eventsMatchingPredicate:[other predicateForEventsWithStartDate:day(2025, 3, 1, 0) endDate:day(2025, 4, 1, 0) calendars:nil]].count, 6, 0, "another store");

  // Those that left a series go with the dates that follow, also when it is one of them that is removed.
  NSArray<EKEvent *> * (^march)(void) = ^{ return [between(day(2025, 3, 1, 0), day(2025, 4, 1, 0)) sortedArrayUsingSelector:@selector(compareStartDateWithEvent:)]; };
  [events removeEvent:march().firstObject span:EKSpanFutureEvents error:nil];
  for (int own = 0; own < 2; own++) {  // the one that left it, or one before it
    for (EKEvent *e in march()) [events removeEvent:e span:EKSpanFutureEvents error:nil];
    put(@"Walk", day(2025, 3, 3, 8), rule(EKRecurrenceFrequencyDaily, 1, nil, nil, nil, 10));
    EKEvent *left = march()[3];
    left.title = @"Rest";
    CHECK([events saveEvent:left span:EKSpanThisEvent error:&error] && left.isDetached, "change one", "%s", error.description.UTF8String);
    CHECK([events removeEvent:march()[own ? 3 : 2] span:EKSpanFutureEvents error:&error], "remove from there on", "%s", error.description.UTF8String);
    SAME(said(march()), own ? @"3/3 3/4 3/5" : @"3/3 3/4", "what is left before it");
  }
  // The clocks in New York go forward on 9 March: what was taken out stays out when the series moves over that.
  for (int whole = 0; whole < 2; whole++) {
    for (EKEvent *e in march()) [events removeEvent:e span:EKSpanFutureEvents error:nil];
    NSCalendar *there = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
    there.timeZone = [NSTimeZone timeZoneWithName:@"America/New_York"];
    NSDate * (^at8)(int) = ^(int d) { return [there dateWithEra:1 year:2025 month:3 day:d hour:8 minute:0 second:0 nanosecond:0]; };
    EKEvent *e = [EKEvent eventWithEventStore:events];
    e.title = @"Call", e.timeZone = there.timeZone, e.startDate = at8(3), e.endDate = [at8(3) dateByAddingTimeInterval:600], e.calendar = events.defaultCalendarForNewEvents;
    [e addRecurrenceRule:rule(EKRecurrenceFrequencyDaily, 1, nil, nil, nil, 12)];
    CHECK([events saveEvent:e span:EKSpanFutureEvents error:&error], "save", "%s", error.description.UTF8String);
    [events removeEvent:march()[9] span:EKSpanThisEvent error:nil];  // the 12th
    EKEvent *moves = march()[whole ? 0 : 5];  // the 3rd or the 8th, a day or a week later
    moves.startDate = at8(whole ? 10 : 9), moves.endDate = [moves.startDate dateByAddingTimeInterval:600];
    CHECK([events saveEvent:moves span:EKSpanFutureEvents error:&error], "move over the change of clocks", "%s", error.description.UTF8String);
    SAME(said(march()), whole ? @"3/10 3/11 3/12 3/13 3/14 3/15 3/16 3/17 3/18 3/20 3/21" : @"3/3 3/4 3/5 3/6 3/7 3/9 3/10 3/11 3/12 3/14 3/15", "without the one that was taken out");
    for (EKEvent *one in march()) NEAR([there component:NSCalendarUnitHour fromDate:one.startDate], 8, 0, "the hour");
  }

  EKReminder *water = [EKReminder reminderWithEventStore:events];
  water.title = @"Water", water.calendar = events.defaultCalendarForNewReminders;
  water.dueDateComponents = [NSCalendar.currentCalendar components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay fromDate:day(2025, 1, 31, 0)];
  [water addRecurrenceRule:rule(EKRecurrenceFrequencyDaily, 1, nil, nil, nil, 2)];
  CHECK([events saveReminder:water commit:YES error:&error], "save a reminder", "%s", error.description.UTF8String);
  water.completed = YES;
  CHECK([events saveReminder:water commit:YES error:&error], "complete it", "%s", error.description.UTF8String);
  __block NSArray<EKReminder *> *open = nil;
  [events fetchRemindersMatchingPredicate:[events predicateForIncompleteRemindersWithDueDateStarting:nil ending:nil calendars:nil] completion:^(NSArray *r) { open = r ?: @[]; }];
  waited(5, ^BOOL { return open != nil; });
  NEAR(open.count, 1, 0, "the next reminder");
  NEAR(open.firstObject.dueDateComponents.day * 100 + open.firstObject.dueDateComponents.month, 102, 0, "its day");
}
