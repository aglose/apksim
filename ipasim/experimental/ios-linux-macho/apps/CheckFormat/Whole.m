// What concerns every class of the folder: archives, copies, and use from several threads at once.
#import "Check.h"
#include <stdlib.h>
#include <unistd.h>

void CheckArchive(void) {
  NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:@"Hello wörld" attributes:@{
    @"a": @1
  }];
  [text addAttribute:@"b" value:@"two" range:NSMakeRange(6, 5)];
  NSMutableIndexSet *indexes = [NSMutableIndexSet indexSetWithIndexesInRange:NSMakeRange(3, 4)];
  [indexes addIndex:100];
  NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierISO8601];
  calendar.timeZone = Zone(@"Asia/Tokyo");
  calendar.firstWeekday = 7;
  NSDateComponents *parts = [NSDateComponents new];
  parts.year = 2023, parts.hour = 5;
  NSUInteger path[] = {1, 2, 3};
  NSArray *all = @[
    [NSDate dateWithTimeIntervalSinceReferenceDate:710193600.25],
    [[NSUUID alloc] initWithUUIDString:@"E621E1F8-C36C-495A-93FC-0C247A3E6E5F"], [text copy], [indexes copy],
    [NSIndexPath indexPathWithIndexes:path length:3], [NSDecimalNumber decimalNumberWithString:@"-12.345"],
    Locale(@"de_DE"), Zone(@"Europe/Paris"), calendar, parts,
    [[NSDateInterval alloc] initWithStartDate:[NSDate dateWithTimeIntervalSinceReferenceDate:5] duration:60],
    [[NSMeasurement alloc] initWithDoubleValue:5 unit:NSUnitLength.miles], NSUnitTemperature.celsius,
    [NSCharacterSet characterSetWithCharactersInString:@"aé😀"], NSCharacterSet.decimalDigitCharacterSet
  ];
  for (id object in all) {
    NSString *name = NSStringFromClass([object class]);
    NSError *error = nil;
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:object requiringSecureCoding:YES error:&error];
    if (!data) Same(__FILE__, __LINE__, [@"archiving " stringByAppendingString:name], error, nil);
    if (!data) continue;
    id back = [NSKeyedUnarchiver
        unarchivedObjectOfClasses:[NSSet setWithObjects:[object classForCoder], NSString.class, NSNumber.class, nil]
                         fromData:data
                            error:&error];
    if (!back) back = error;
    Same(__FILE__, __LINE__, [@"unarchiving " stringByAppendingString:name], back, object);
    Same(__FILE__, __LINE__, [@"copy of " stringByAppendingString:name], [object copy], object);
    if ([[object copy] hash] != [object hash])
      Report(__FILE__, __LINE__, [@"hash of a copy of " stringByAppendingString:name], nil);
  }
}

// Runs work(round, thread) for each round on four threads that begin it at the same time.
static void together(int rounds, void (^work)(int, int)) {
  __block _Atomic int here = 0;
  dispatch_group_t group = dispatch_group_create();
  for (int t = 0; t < 4; t++) {
    dispatch_group_enter(group);
    [NSThread detachNewThreadWithBlock:^{
      for (int i = 0; i < rounds; i++) {
        here++;
        while (here < 4 * (i + 1)) usleep(0);
        @autoreleasepool { work(i, t); }
      }
      dispatch_group_leave(group);
    }];
  }
  dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
}
// Values that do something when a formatter reads them.
static void (^when_read)(void);
@interface ReadDate : NSDate
@end
@implementation ReadDate
- (NSTimeInterval)timeIntervalSinceReferenceDate {
  if (when_read) when_read();
  return 0;
}
@end
@interface ReadNumber : NSNumber
@end
@implementation ReadNumber
- (const char *)objCType { return "d"; }
- (double)doubleValue {
  if (when_read) when_read();
  return 5;
}
@end
// Whether another thread is done with `set` while `use` still reads one of the values above.
static BOOL set_during(void (^use)(void), void (^set)(void)) {
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  __block BOOL read = NO, during = NO;
  when_read = ^{
    if (read) return;
    read = YES;
    [NSThread detachNewThreadWithBlock:^{
      set();
      dispatch_semaphore_signal(done);
    }];
    during = !dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 3 / 10));
  };
  use();
  OK(read);
  if (read && !during) dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  when_read = nil;
  return during;
}
// A limit or a date is not taken from a formatter that is reading it.
static void check_setting_waits(void) {
  NSNumberFormatter *n = [NSNumberFormatter new];
  n.locale = Locale(@"en_US");
  void (^whole)(void) = ^{ EQ([n numberFromString:@"5"], @5); };
  void (^part)(void) = ^{
    id got = nil;
    NSRange range = NSMakeRange(0, 1);
    OK([n getObjectValue:&got forString:@"5 " range:&range error:NULL]);
    EQ(got, @5);
  };
  for (void (^use)(void) in @[ whole, part ]) {
    n.minimum = [ReadNumber new];
    OK(!set_during(use, ^{ n.minimum = nil; }));
    n.maximum = [ReadNumber new];
    OK(!set_during(use, ^{ n.maximum = @9; }));
    OK(!n.minimum && [n.maximum isEqual:@9] && ![n numberFromString:@"10"]);
    n.maximum = nil;
  }
  NSDateFormatter *d = [NSDateFormatter new];
  d.locale = Locale(@"en_US");
  d.timeZone = Zone(@"GMT");
  d.dateFormat = @"d.M.yy";
  void (^use)(void) = ^{ EQ([d dateFromString:@"2.1.01"], At(@"2001-01-02", @"GMT")); };
  d.defaultDate = [ReadDate new];
  OK(!set_during(use, ^{ d.defaultDate = nil; }));
  d.twoDigitStartDate = [ReadDate new];
  OK(!set_during(use, ^{ d.twoDigitStartDate = At(@"1901-01-01", @"GMT"); }));
  OK(!d.defaultDate);
  EQ([d dateFromString:@"2.1.01"], At(@"1901-01-02", @"GMT"));
}
// Formatters that nobody has used yet, and ones that are changed while others use them.
static void check_shared_formatters(void) {
  enum { kRounds = 1500 };
  NSMutableArray *numbers = [NSMutableArray array], *dates = [NSMutableArray array], *units = [NSMutableArray array];
  for (int i = 0; i < kRounds; i++) {
    NSNumberFormatter *n = [NSNumberFormatter new];
    n.locale = Locale(@"de_DE");
    n.numberStyle = NSNumberFormatterCurrencyStyle;
    [numbers addObject:n];
    NSDateFormatter *d = [NSDateFormatter new];
    d.locale = Locale(@"en_US");
    d.timeZone = Zone(@"America/Los_Angeles");
    d.dateStyle = NSDateFormatterMediumStyle, d.timeStyle = NSDateFormatterShortStyle;
    [dates addObject:d];
    [units addObject:i & 1 ? [NSMassFormatter new] : [NSMeasurementFormatter new]];
  }
  NSDate *when = At(@"2023-07-04 22:08:09", @"GMT");
  __block _Atomic int wrong = 0;
  together(kRounds, ^(int i, int t) {
    if (![[numbers[i] stringFromNumber:@-1234.5] isEqualToString:@"-1.234,50" NB @"€"]) wrong++;
    if (![[dates[i] stringFromDate:when] isEqualToString:@"Jul 4, 2023 at 3:08" NNB @"PM"]) wrong++;
    if (![[units[i] numberFormatter].locale.localeIdentifier isEqualToString:@"en_US"]) wrong++;
  });
  EQN((int)wrong, 0);

  NSNumberFormatter *n = numbers[0];
  NSDateFormatter *d = dates[0];
  NSSet *amounts = [NSSet setWithObjects:@"-7,50" NB @"€", @"minus 7,50" NB @"€", @"-7,5", @"minus 7,5", nil];
  NSSet *days = [NSSet setWithObjects:@"Jul 4, 2023 at 3:08" NNB @"PM", @"4. Juli 2023", nil];
  together(kRounds, ^(int i, int t) {
    if (t) {
      if (![amounts containsObject:[n stringFromNumber:@-7.5]]) wrong++;
      if (![days containsObject:[d stringFromDate:when]]) wrong++;
    } else {
      n.numberStyle = i & 1 ? NSNumberFormatterCurrencyStyle : NSNumberFormatterDecimalStyle;
      n.negativePrefix = i & 2 ? [NSString stringWithFormat:@"%@ ", @"minus"] : nil;
      d.dateFormat = [NSString stringWithFormat:@"%@", i & 1 ? @"MMM d, y 'at' h:mm\u202fa" : @"d. 'Juli' y"];
    }
  });
  EQN((int)wrong, 0);

  // More languages than one keeps in mind.
  static NSString *const ids[] = {@"en", @"de", @"fr", @"es", @"it", @"ja", @"ru", @"pt", @"nl", @"sv", @"da", @"nb",
                                  @"fi", @"pl", @"cs", @"tr", @"ko", @"zh_CN", @"uk", @"he"};
  enum { kLanguages = sizeof ids / sizeof *ids };
  NSMutableArray *spelling = [NSMutableArray array], *words = [NSMutableArray array];
  for (int i = 0; i < kLanguages; i++) {
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.locale = Locale(ids[i]);
    f.numberStyle = NSNumberFormatterSpellOutStyle;
    [spelling addObject:f];
    [words addObject:[f stringFromNumber:@1234567]];
  }
  together(kRounds, ^(int i, int t) {
    int k = (i + t * 5) % kLanguages;
    if (![[spelling[k] stringFromNumber:@1234567] isEqualToString:words[k]]) wrong++;
  });
  EQN((int)wrong, 0);
}

void CheckThreads(void) {
  check_setting_waits();
  check_shared_formatters();
  NSDateFormatter *dates = [NSDateFormatter new];
  dates.locale = Locale(@"en_US");
  dates.timeZone = Zone(@"America/Los_Angeles");
  dates.dateStyle = NSDateFormatterFullStyle;
  NSNumberFormatter *numbers = [NSNumberFormatter new];
  numbers.locale = Locale(@"de_DE");
  numbers.numberStyle = NSNumberFormatterCurrencyStyle;
  NSDate *d = At(@"2023-07-04 22:08:09", @"GMT");
  __block _Atomic int wrong = 0;
  dispatch_group_t group = dispatch_group_create();
  for (int t = 0; t < 6; t++) {
    dispatch_group_async(group, dispatch_get_global_queue(0, 0), ^{
      static NSString *const ids[] = {@"en_US", @"de_DE", @"fr_FR", @"ja_JP", @"ru_RU", @"zh_CN"};
      for (int i = 0; i < 100; i++) {
        @autoreleasepool {
          if (![[dates stringFromDate:d] isEqualToString:@"Tuesday, July 4, 2023"]) wrong++;
          if (![[numbers stringFromNumber:@1234.5] isEqualToString:@"1.234,50" NB @"€"]) wrong++;
          if (![[dates dateFromString:@"Tuesday, July 4, 2023"] isEqual:At(@"2023-07-04", @"America/Los_Angeles")])
            wrong++;
          NSDateFormatter *own = [NSDateFormatter new];
          own.locale = Locale(ids[(t + i) % 6]);
          [own setLocalizedDateFormatFromTemplate:@"yMMMEdjmm"];
          if (![own stringFromDate:d].length) wrong++;
          if (![[NSCalendar currentCalendar] startOfDayForDate:d]) wrong++;
        }
      }
    });
  }
  dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
  EQN((int)wrong, 0);

  // How long the usual things take: an app makes a formatter for each row of a table.
  NSDate *start = NSDate.date;
  for (int i = 0; i < 1000; i++) {
    @autoreleasepool {
      NSDateFormatter *f = [NSDateFormatter new];
      f.dateStyle = NSDateFormatterMediumStyle;
      f.timeStyle = NSDateFormatterShortStyle;
      [f stringFromDate:d];
    }
  }
  NSTimeInterval made = -start.timeIntervalSinceNow;
  start = NSDate.date;
  for (int i = 0; i < 1000; i++) {
    @autoreleasepool {
      NSNumberFormatter *f = [NSNumberFormatter new];
      f.numberStyle = NSNumberFormatterCurrencyStyle;
      [f stringFromNumber:@(i * 1.1)];
    }
  }
  NSLog(@"1000 new date formatters %.0f ms, number formatters %.0f ms", made * 1000,
        -start.timeIntervalSinceNow * 1000);
}

static NSString *random_text(const char *letters, int most) {
  NSString *all = @(letters);
  NSMutableString *s = [NSMutableString string];
  for (int n = random() % (most + 1); n > 0; n--) [s appendFormat:@"%C", [all characterAtIndex:random() % all.length]];
  return s;
}

// Odd input: nothing may crash, hang or raise. CHECK_SEED gives other input, and more of it.
void CheckOdd(void) {
  const char *seed = getenv("CHECK_SEED");
  int rounds = seed ? 1500 : 300;
  srandom(seed ? atoi(seed) : 11);
  NSArray *ids = @[
    @"en_US", @"de_DE", @"ja_JP", @"zh_TW", @"", @"xx", @"_", @"en__POSIX", @"zh-Hant-HK", @"sr@calendar=buddhist",
    @"a-b-c-d-e"
  ];
  const double times[] = {0, 1e300, -1e300, NAN, INFINITY, -63114076800, 64092211200, -9e15, 9e15, 0.1};
  NSCalendar *c = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  c.timeZone = Zone(@"America/New_York");
  NSCalendarUnit all = 0xfffe & ~(1 << 8);
  for (int i = 0; i < rounds; i++) {
    @autoreleasepool {
      NSLocale *locale = Locale(ids[random() % ids.count]);
      NSDate *date = [NSDate dateWithTimeIntervalSinceReferenceDate:i % 7 ? (double)random() - 5e8 : times[i / 7 % 10]];
      NSDateFormatter *f = [NSDateFormatter new];
      f.locale = locale;
      f.lenient = i & 1;
      f.dateFormat = random_text("yyyyMMMMddEEhhHHmmssSSaazzZZXxOvVGQqLcewWDFkKBb'' -/:.,Rj\u00e9\U0001f600", 14);
      NSString *text = [f stringFromDate:date];
      [f dateFromString:text];
      [f dateFromString:random_text("0123456789 -/:.,TZ+ampmJulMonday\u5348", 20)];
      [f setLocalizedDateFormatFromTemplate:random_text("yMdEjhHmsaBGzvQwLcSJC", 8)];
      [f stringFromDate:date];
      NSNumberFormatter *n = [NSNumberFormatter new];
      n.locale = locale;
      n.numberStyle = random() % 11;
      [n stringFromNumber:@(times[i % 10])];
      n.positiveFormat = random_text("##00,.;%\u00a4E+-'@abc", 12);
      n.maximumFractionDigits = random() % 400;
      n.minimumIntegerDigits = random() % 400;
      text = [n stringFromNumber:@(i % 3 ? random() / 1e4 : times[i % 10])];
      [n numberFromString:text];
      [n numberFromString:random_text("0123456789.,-+E%$\u00a4()", 12)];
      (void)[NSDecimalNumber decimalNumberWithString:random_text("0123456789.-+eE", 60)].stringValue;
      NSScanner *s = [NSScanner scannerWithString:random_text("0123456789.,-+eExX abc\n", 20)];
      while (!s.atEnd && ([s scanDouble:NULL] || [s scanHexLongLong:NULL] || [s scanUpToString:@"a" intoString:NULL] ||
                          [s scanString:@"a" intoString:NULL])) {}
      NSDateComponents *p = [c components:all fromDate:date];
      [c dateFromComponents:p];
      [c components:NSCalendarUnitYear | NSCalendarUnitDay fromDate:date toDate:NSDate.date options:0];
      [c nextDateAfterDate:date matchingUnit:NSCalendarUnitHour value:random() % 30 options:NSCalendarMatchNextTime];
      NSDateComponentsFormatter *d = [NSDateComponentsFormatter new];
      d.unitsStyle = random() % 6;
      d.allowedUnits = random() & all &
                       (NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour |
                        NSCalendarUnitMinute | NSCalendarUnitSecond | NSCalendarUnitWeekOfMonth);
      [d stringFromTimeInterval:i % 3 ? random() % 100000 : times[i % 10]];
      [NSByteCountFormatter stringFromByteCount:((long long)random() << 33) + random() countStyle:random() % 4];
      [[NSISO8601DateFormatter new] dateFromString:random_text("0123456789-:TZ+.", 25)];
      (void)[[NSUUID alloc] initWithUUIDString:random_text("0123456789abcdef-", 40)];
      [locale localizedStringForLocaleIdentifier:random_text("enUSzh_-@=TWHant", 12)];
      [NSTimeZone timeZoneWithName:random_text("GMT+-0123456789:/", 10)];
      NSDateIntervalFormatter *between = [NSDateIntervalFormatter new];
      between.locale = locale;
      between.dateTemplate = random_text("yMdEjmsz", 6);
      [between stringFromDate:date toDate:[NSDate dateWithTimeIntervalSinceReferenceDate:times[i % 10]]];
      gChecks++;
    }
  }
}
