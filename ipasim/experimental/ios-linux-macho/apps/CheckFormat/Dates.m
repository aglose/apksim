#import "Check.h"

static NSCalendar *Cal(NSString *identifier, NSString *zone) {
  NSCalendar *c = [NSCalendar calendarWithIdentifier:identifier];
  c.timeZone = Zone(zone);
  return c;
}
static NSString *Text(NSDate *date, NSString *zone) {
  if (!date) return nil;
  NSDateFormatter *f = [NSDateFormatter new];
  f.locale = Locale(@"en_US_POSIX");
  f.timeZone = Zone(zone);
  f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
  return [f stringFromDate:date];
}
static NSDateComponents *Parts(void (^set)(NSDateComponents *)) {
  NSDateComponents *c = [NSDateComponents new];
  set(c);
  return c;
}
#define LA @"America/Los_Angeles"

void CheckZones(void) {
  NSTimeZone *la = Zone(LA);
  NSDate *summer = At(@"2023-07-04 12:00:00", LA), *winter = At(@"2023-01-04 12:00:00", LA);
  EQN([la secondsFromGMTForDate:summer], -7 * 3600);
  EQN([la secondsFromGMTForDate:winter], -8 * 3600);
  OK([la isDaylightSavingTimeForDate:summer] && ![la isDaylightSavingTimeForDate:winter]);
  EQN([la daylightSavingTimeOffsetForDate:summer], 3600);
  EQ([la abbreviationForDate:summer], @"PDT");
  EQ([la abbreviationForDate:winter], @"PST");
  EQ(Text([la nextDaylightSavingTimeTransitionAfterDate:summer], @"GMT"), @"2023-11-05 09:00:00");
  EQ(Text([la nextDaylightSavingTimeTransitionAfterDate:At(@"2050-01-01", LA)], @"GMT"), @"2050-03-13 10:00:00");
  EQ([la localizedName:NSTimeZoneNameStyleStandard locale:Locale(@"en_US")], @"Pacific Standard Time");
  EQ([la localizedName:NSTimeZoneNameStyleShortDaylightSaving locale:Locale(@"en_US")], @"PDT");
  EQ([la localizedName:NSTimeZoneNameStyleGeneric locale:Locale(@"en_US")], @"Pacific Time");
  EQ([la localizedName:NSTimeZoneNameStyleShortGeneric locale:Locale(@"en_US")], @"PT");
  EQ([Zone(@"Europe/Berlin") localizedName:NSTimeZoneNameStyleDaylightSaving locale:Locale(@"de_DE")],
     @"Mitteleuropäische Sommerzeit");
  EQ([Zone(@"Asia/Kolkata") abbreviationForDate:summer], @"GMT+5:30");
  EQ([NSTimeZone timeZoneForSecondsFromGMT:0].name, @"GMT");
  EQ([NSTimeZone timeZoneForSecondsFromGMT:-12600].name, @"GMT-0330");
  EQN([NSTimeZone timeZoneForSecondsFromGMT:-12600].secondsFromGMT, -12600);
  EQ([NSTimeZone timeZoneWithAbbreviation:@"PST"].name, LA);
  EQN([NSTimeZone timeZoneWithName:@"GMT+0200"].secondsFromGMT, 7200);
  EQ([NSTimeZone timeZoneWithName:@"Nowhere/Land"], nil);
  EQ([NSTimeZone timeZoneWithName:@"PST"].name, @"PST");  // an abbreviation is a name too, of the same zone
  EQN([[NSTimeZone timeZoneWithName:@"PST"] secondsFromGMTForDate:[NSDate dateWithTimeIntervalSince1970:1700000000]], -8 * 3600);
  EQ([NSTimeZone timeZoneWithName:@"../../etc/passwd"], nil);
  OK([NSTimeZone.knownTimeZoneNames containsObject:@"Europe/London"] && NSTimeZone.knownTimeZoneNames.count > 400);
  EQ(NSTimeZone.abbreviationDictionary[@"EST"], @"America/New_York");
  OK([Zone(@"UTC") secondsFromGMTForDate:summer] == 0);
  OK([[NSTimeZone timeZoneWithName:LA] isEqualToTimeZone:la] && ![la isEqual:Zone(@"GMT")]);
  NSTimeZone *before = NSTimeZone.defaultTimeZone;
  NSTimeZone.defaultTimeZone = Zone(@"Asia/Tokyo");
  EQ(NSTimeZone.localTimeZone.name, @"Asia/Tokyo");
  EQ(NSCalendar.currentCalendar.timeZone.name, @"Asia/Tokyo");
  NSTimeZone.defaultTimeZone = before;
}

void CheckCalendar(void) {
  NSCalendar *c = Cal(NSCalendarIdentifierGregorian, LA), *iso = Cal(NSCalendarIdentifierISO8601, @"GMT");
  NSDate *d = At(@"2023-07-04 15:08:09", LA);
  EQN(d.timeIntervalSince1970, 1688508489);
  NSDateComponents *p =
      [c components:NSCalendarUnitEra | NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
                    NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond | NSCalendarUnitWeekday |
                    NSCalendarUnitWeekdayOrdinal | NSCalendarUnitWeekOfYear | NSCalendarUnitWeekOfMonth |
                    NSCalendarUnitYearForWeekOfYear | NSCalendarUnitQuarter
           fromDate:d];
  EQ((@[@(p.era), @(p.year), @(p.month), @(p.day), @(p.hour), @(p.minute), @(p.second)]),
     (@[@1, @2023, @7, @4, @15, @8, @9]));
  EQ((@[@(p.weekday), @(p.weekdayOrdinal), @(p.weekOfYear), @(p.weekOfMonth), @(p.yearForWeekOfYear)]),
     (@[@3, @1, @27, @2, @2023]));
  EQN(p.nanosecond, NSDateComponentUndefined);
  EQN(c.firstWeekday, 1);
  EQN(c.minimumDaysInFirstWeek, 1);
  EQN(iso.firstWeekday, 2);
  EQN(iso.minimumDaysInFirstWeek, 4);
  EQN([iso component:NSCalendarUnitWeekOfYear fromDate:At(@"2021-01-03", @"GMT")], 53);
  EQN([iso component:NSCalendarUnitYearForWeekOfYear fromDate:At(@"2021-01-03", @"GMT")], 2020);
  EQN([iso component:NSCalendarUnitWeekOfYear fromDate:At(@"2024-12-30", @"GMT")], 1);
  EQN([c component:NSCalendarUnitWeekOfYear fromDate:At(@"2023-12-31 12:00:00", LA)], 1);

  // Adding, with the day held inside the month.
  EQ(Text([c dateByAddingUnit:NSCalendarUnitMonth value:1 toDate:At(@"2023-01-31", LA) options:0], LA),
     @"2023-02-28 00:00:00");
  EQ(Text([c dateByAddingUnit:NSCalendarUnitYear value:1 toDate:At(@"2024-02-29", LA) options:0], LA),
     @"2025-02-28 00:00:00");
  EQ(Text([c dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:At(@"2024-03-01", LA) options:0], LA),
     @"2024-02-29 00:00:00");
  EQ(Text([c dateByAddingUnit:NSCalendarUnitMonth value:13 toDate:d options:0], LA), @"2024-08-04 15:08:09");
  EQ(Text([c dateByAddingUnit:NSCalendarUnitDay value:1 toDate:At(@"2023-03-11 12:00:00", LA) options:0], LA),
     @"2023-03-12 12:00:00");
  EQ(Text([c dateByAddingUnit:NSCalendarUnitHour value:24 toDate:At(@"2023-03-11 12:00:00", LA) options:0], LA),
     @"2023-03-12 13:00:00");
  EQ(Text([c dateByAddingUnit:NSCalendarUnitDay value:1 toDate:At(@"2023-03-11 02:30:00", LA) options:0], LA),
     @"2023-03-12 03:30:00");
  NSDateComponents *add = Parts(^(NSDateComponents *x) { x.month = 1, x.day = 1, x.hour = -1; });
  EQ(Text([c dateByAddingComponents:add toDate:At(@"2023-01-31 00:30:00", LA) options:0], LA), @"2023-02-28 23:30:00");
  NSDateComponents *bc = Parts(^(NSDateComponents *x) { x.era = 0, x.year = 2, x.month = 5, x.day = 4; });
  NSDateComponents *later =
      [c components:NSCalendarUnitEra | NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay
           fromDate:[c dateByAddingUnit:NSCalendarUnitYear value:3 toDate:[c dateFromComponents:bc] options:0]];
  EQ((@[@(later.era), @(later.year), @(later.month), @(later.day)]), (@[@1, @2, @5, @4]));  // 2 BC, 1 BC, 1, 2

  // Differences.
  NSDateComponents *diff =
      [c components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour
           fromDate:At(@"2020-02-29 10:00:00", LA)
             toDate:At(@"2023-04-01 09:00:00", LA)
            options:0];
  EQ((@[@(diff.year), @(diff.month), @(diff.day), @(diff.hour)]), (@[@3, @1, @3, @23]));
  EQN([c components:NSCalendarUnitDay fromDate:At(@"2023-03-01", LA) toDate:At(@"2023-04-01", LA) options:0].day, 31);
  EQN([c components:NSCalendarUnitDay fromDate:At(@"2023-04-01", LA) toDate:At(@"2023-03-01", LA) options:0].day, -31);
  EQN([c components:NSCalendarUnitWeekOfYear fromDate:At(@"2023-01-01", LA) toDate:At(@"2023-12-31", LA) options:0]
          .weekOfYear,
      52);
  EQN([c components:NSCalendarUnitMonth fromDate:At(@"2023-01-31", LA) toDate:At(@"2023-02-28", LA) options:0].month,
      1);

  // Dates from components.
  EQ(Text([c dateFromComponents:Parts(^(NSDateComponents *x) { x.year = 2023, x.month = 14, x.day = 32; })], LA),
     @"2024-03-03 00:00:00");
  EQ(Text([c dateFromComponents:Parts(^(NSDateComponents *x) {
               x.year = 2023, x.month = 3, x.day = 12, x.hour = 2, x.minute = 30;
             })], LA), @"2023-03-12 03:30:00");
  EQ(Text([c dateFromComponents:Parts(^(NSDateComponents *x) {
               x.year = 2023, x.month = 11, x.weekday = 5, x.weekdayOrdinal = 4;
             })], LA),
     @"2023-11-23 00:00:00");  // Thanksgiving
  EQ(Text([iso dateFromComponents:Parts(^(NSDateComponents *x) {
                 x.yearForWeekOfYear = 2020, x.weekOfYear = 53, x.weekday = 2;
               })], @"GMT"), @"2020-12-28 00:00:00");
  EQ(Text([c dateFromComponents:Parts(^(NSDateComponents *x) { x.year = 2023; })], LA), @"2023-01-01 00:00:00");
  OK(![Parts(^(NSDateComponents *x) { x.calendar = c, x.year = 2023, x.month = 2, x.day = 30; }) isValidDate]);
  OK([Parts(^(NSDateComponents *x) { x.calendar = c, x.year = 2024, x.month = 2, x.day = 29; }) isValidDate]);

  // Ranges and ordinals.
  OK(NSEqualRanges([c rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitMonth forDate:At(@"2024-02-10", LA)],
                   NSMakeRange(1, 29)));
  OK(NSEqualRanges([c rangeOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitYear forDate:d], NSMakeRange(1, 365)));
  OK(NSEqualRanges([c rangeOfUnit:NSCalendarUnitMonth inUnit:NSCalendarUnitYear forDate:d], NSMakeRange(1, 12)));
  OK(NSEqualRanges([c rangeOfUnit:NSCalendarUnitWeekOfMonth inUnit:NSCalendarUnitMonth forDate:d], NSMakeRange(1, 6)));
  OK(NSEqualRanges([c maximumRangeOfUnit:NSCalendarUnitDay], NSMakeRange(1, 31)));
  OK(NSEqualRanges([c minimumRangeOfUnit:NSCalendarUnitDay], NSMakeRange(1, 28)));
  EQN([c ordinalityOfUnit:NSCalendarUnitDay inUnit:NSCalendarUnitYear forDate:d], 185);
  NSDate *start;
  NSTimeInterval length;
  OK([c rangeOfUnit:NSCalendarUnitMonth startDate:&start interval:&length forDate:d]);
  EQ(Text(start, LA), @"2023-07-01 00:00:00");
  EQN(length, 31 * 86400);
  OK([c rangeOfUnit:NSCalendarUnitWeekOfYear startDate:&start interval:&length forDate:d]);
  EQ(Text(start, LA), @"2023-07-02 00:00:00");
  OK([c rangeOfUnit:NSCalendarUnitDay startDate:&start interval:&length forDate:At(@"2023-03-12 12:00:00", LA)] &&
     length == 23 * 3600);
  EQ(Text([c startOfDayForDate:d], LA), @"2023-07-04 00:00:00");

  // Comparing.
  NSDate *late = At(@"2023-07-04 23:59:59", LA), *next = At(@"2023-07-05 00:00:01", LA);
  OK([c isDate:d inSameDayAsDate:late] && ![c isDate:late inSameDayAsDate:next]);
  EQN([c compareDate:late toDate:next toUnitGranularity:NSCalendarUnitMonth], NSOrderedSame);
  EQN([c compareDate:late toDate:next toUnitGranularity:NSCalendarUnitDay], NSOrderedAscending);
  OK([c isDateInToday:NSDate.date] && [c isDateInTomorrow:[c dateByAddingUnit:NSCalendarUnitDay value:1
                                                                       toDate:NSDate.date
                                                                      options:0]]);
  OK([c isDateInYesterday:[c dateByAddingUnit:NSCalendarUnitDay value:-1 toDate:NSDate.date options:0]]);
  OK([c isDateInWeekend:At(@"2023-07-08", LA)] && ![c isDateInWeekend:d]);
  OK([c nextWeekendStartDate:&start interval:&length options:0 afterDate:d]);
  EQ(Text(start, LA), @"2023-07-08 00:00:00");
  EQN(length, 2 * 86400);

  EQ([Cal(NSCalendarIdentifierGregorian, LA).shortWeekdaySymbols firstObject], @"Sun");
  c.locale = Locale(@"fr_FR");
  EQ(c.monthSymbols[7], @"août");
  EQ(c.weekdaySymbols[0], @"dimanche");
  EQN([Cal(NSCalendarIdentifierGregorian, LA) hash], [Cal(NSCalendarIdentifierGregorian, LA) hash]);
  OK([Cal(NSCalendarIdentifierGregorian, LA) isEqual:Cal(NSCalendarIdentifierGregorian, LA)]);

  // Any date to components and back, and a difference added back.
  c = Cal(NSCalendarIdentifierGregorian, @"Europe/London");
  NSCalendarUnit all = NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay | NSCalendarUnitHour |
                       NSCalendarUnitMinute | NSCalendarUnitSecond;
  srandom(7);
  int wrong = 0;
  for (int i = 0; i < 2000; i++) {
    @autoreleasepool {
      NSDate *a = [NSDate dateWithTimeIntervalSinceReferenceDate:(double)(random() % 3000000000) - 1500000000];
      NSDate *b = [NSDate dateWithTimeIntervalSinceReferenceDate:(double)(random() % 3000000000) - 1500000000];
      NSDate *back = [c dateFromComponents:[c components:all fromDate:a]];
      if (![back isEqual:a] && fabs([back timeIntervalSinceDate:a]) != 3600) wrong++;  // an hour that comes twice
      NSDateComponents *weeks =
          [c components:NSCalendarUnitYearForWeekOfYear | NSCalendarUnitWeekOfYear | NSCalendarUnitWeekday fromDate:a];
      if (![[c dateFromComponents:weeks] isEqual:[c startOfDayForDate:a]]) wrong++;
      NSDateComponents *between = [c components:all fromDate:a toDate:b options:0];
      NSDate *there = [c dateByAddingComponents:between toDate:a options:0];
      if (fabs([there timeIntervalSinceDate:b]) > 3600) wrong++;
    }
  }
  EQN(wrong, 0);
}

void CheckSearch(void) {
  NSCalendar *c = Cal(NSCalendarIdentifierGregorian, LA);
  NSDate *d = At(@"2023-07-04 15:08:09", LA);
  NSDate * (^next)(NSCalendarOptions, void (^)(NSDateComponents *)) =
      ^(NSCalendarOptions o, void (^set)(NSDateComponents *)) {
        return [c nextDateAfterDate:d matchingComponents:Parts(set) options:o];
      };
  EQ(Text(next(NSCalendarMatchNextTime, ^(NSDateComponents *x) { x.hour = 9; }), LA), @"2023-07-05 09:00:00");
  EQ(Text(next(NSCalendarMatchNextTime, ^(NSDateComponents *x) { x.hour = 16, x.minute = 30; }), LA),
     @"2023-07-04 16:30:00");
  EQ(Text(next(NSCalendarMatchNextTime, ^(NSDateComponents *x) { x.weekday = 6; }), LA), @"2023-07-07 00:00:00");
  EQ(Text(next(NSCalendarMatchNextTime, ^(NSDateComponents *x) { x.weekday = 2, x.hour = 8; }), LA),
     @"2023-07-10 08:00:00");
  EQ(Text(next(NSCalendarMatchNextTime, ^(NSDateComponents *x) { x.day = 1; }), LA), @"2023-08-01 00:00:00");
  EQ(Text(next(NSCalendarMatchNextTime, ^(NSDateComponents *x) { x.month = 2, x.day = 29; }), LA),
     @"2024-02-29 00:00:00");
  EQ(Text(next(NSCalendarMatchNextTime | NSCalendarSearchBackwards, ^(NSDateComponents *x) { x.hour = 9; }), LA),
     @"2023-07-04 09:00:00");
  EQ(Text(next(NSCalendarMatchNextTime, ^(NSDateComponents *x) { x.minute = 0; }), LA), @"2023-07-04 16:00:00");
  EQ(Raises(^{ next(0, ^(NSDateComponents *x) { x.hour = 9; }); }), NSInvalidArgumentException);
  // An hour that is not there on the day the clocks go forward.
  NSDate *eve = At(@"2023-03-11 12:00:00", LA);
  EQ(Text([c nextDateAfterDate:eve matchingHour:2 minute:30 second:0 options:NSCalendarMatchNextTime], LA),
     @"2023-03-12 03:00:00");
  EQ(Text([c nextDateAfterDate:eve matchingHour:2 minute:30 second:0
                       options:NSCalendarMatchNextTimePreservingSmallerUnits],
          LA),
     @"2023-03-12 03:30:00");
  EQ(Text([c nextDateAfterDate:eve matchingHour:2 minute:30 second:0 options:NSCalendarMatchStrictly], LA),
     @"2023-03-13 02:30:00");
  EQ(Text([c dateBySettingHour:7 minute:15 second:0 ofDate:d options:0], LA), @"2023-07-04 07:15:00");
  NSMutableArray *found = [NSMutableArray array];
  [c enumerateDatesStartingAfterDate:d
                  matchingComponents:Parts(^(NSDateComponents *x) { x.day = 31, x.hour = 12; })
                             options:NSCalendarMatchStrictly
                          usingBlock:^(NSDate *date, BOOL exact, BOOL *stop) {
                            [found addObject:Text(date, LA)];
                            *stop = found.count == 3;
                          }];
  EQ([found componentsJoinedByString:@" "], @"2023-07-31 12:00:00 2023-08-31 12:00:00 2023-10-31 12:00:00");
  OK([c date:d matchesComponents:Parts(^(NSDateComponents *x) { x.month = 7, x.hour = 15; })]);
}

void CheckDateFormat(void) {
  NSDateFormatter *f = [NSDateFormatter new];
  f.locale = Locale(@"en_US");
  f.timeZone = Zone(LA);
  NSDate *d = [At(@"2023-07-04 15:08:09", LA) dateByAddingTimeInterval:0.25];
  NSString *(^p)(NSString *) = ^(NSString *pattern) { f.dateFormat = pattern; return [f stringFromDate:d]; };
  EQ(p(@"yyyy-MM-dd'T'HH:mm:ssZZZZZ"), @"2023-07-04T15:08:09-07:00");
  EQ(p(@"yyyy-MM-dd'T'HH:mm:ss.SSSXXX"), @"2023-07-04T15:08:09.250-07:00");
  EQ(p(@"EEE, dd MMM yy HH:mm:ss Z"), @"Tue, 04 Jul 23 15:08:09 -0700");
  EQ(p(@"EEEE EEEEE EEEEEE MMMMM"), @"Tuesday T Tu J");
  EQ(p(@"h:mm a, hh K k H"), @"3:08 PM, 03 3 15 15");
  EQ(p(@"'o''clock' h 'h'"), @"o'clock 3 h");
  EQ(p(@"D w W F Q QQQ QQQQ q"), @"185 27 2 1 3 Q3 3rd quarter 3");
  EQ(p(@"G GGGG GGGGG"), @"AD Anno Domini A");
  EQ(p(@"y yy yyy yyyyy YYYY"), @"2023 23 2023 02023 2023");
  EQ(p(@"z zzzz v vvvv VV"), @"PDT Pacific Daylight Time PT Pacific Time America/Los_Angeles");
  EQ(p(@"O OOOO X XX XXX x"), @"GMT-7 GMT-07:00 -07 -0700 -07:00 -07");
  EQ(p(@"S SS SSSS A"), @"2 25 2500 54489250");
  EQ(p(@""), @"");
  EQ([[NSDateFormatter new] stringFromDate:d], @"");

  f.dateFormat = nil;
  f.dateStyle = NSDateFormatterMediumStyle;
  f.timeStyle = NSDateFormatterNoStyle;
  EQ([f stringFromDate:d], @"Jul 4, 2023");
  EQ(f.dateFormat, @"MMM d, y");
  f.locale = Locale(@"de_DE");
  EQ([f stringFromDate:d], @"04.07.2023");
  f.locale = Locale(@"en_US");
  f.doesRelativeDateFormatting = YES;
  EQ([f stringFromDate:NSDate.date], @"Today");
  EQ([f stringFromDate:[NSDate dateWithTimeIntervalSinceNow:-86400]], @"Yesterday");
  EQ([f stringFromDate:d], @"Jul 4, 2023");
  f.timeStyle = NSDateFormatterShortStyle;
  NSCalendar *c = Cal(NSCalendarIdentifierGregorian, LA);
  EQ([f stringFromDate:[c dateBySettingHour:15 minute:0 second:0 ofDate:NSDate.date options:0]],
     @"Today at 3:00" NNB @"PM");
  f.doesRelativeDateFormatting = NO;
  f.AMSymbol = @"am", f.PMSymbol = @"pm";
  f.dateFormat = @"h a";
  EQ([f stringFromDate:d], @"3 pm");
  EQ([NSDateFormatter dateFormatFromTemplate:@"j" options:0 locale:Locale(@"en_US")], @"h" NNB @"a");
  EQ([NSDateFormatter dateFormatFromTemplate:@"j" options:0 locale:Locale(@"de_DE")], @"HH 'Uhr'");
  EQ([NSDateFormatter dateFormatFromTemplate:@"jjmm" options:0 locale:Locale(@"en_US")], @"hh:mm" NNB @"a");
  EQ([NSDateFormatter dateFormatFromTemplate:@"EdMMM" options:0 locale:Locale(@"en_US")], @"EEE, MMM d");
  EQ([NSDateFormatter dateFormatFromTemplate:@"MMMMd" options:0 locale:Locale(@"en_GB")], @"d MMMM");
  EQ([NSDateFormatter dateFormatFromTemplate:@"hmmssSSS" options:0 locale:Locale(@"en_US")], @"h:mm:ss.SSS" NNB @"a");
}

void CheckParsing(void) {
  NSDateFormatter *f = [NSDateFormatter new];
  f.locale = Locale(@"en_US_POSIX");
  f.timeZone = Zone(@"GMT");
  NSString *(^p)(NSString *, NSString *) = ^(NSString *pattern, NSString *text) {
    f.dateFormat = pattern;
    return Text([f dateFromString:text], @"GMT");
  };
  EQ(p(@"yyyy-MM-dd", @"2023-07-04"), @"2023-07-04 00:00:00");
  EQ(p(@"yyyy-MM-dd'T'HH:mm:ssZ", @"2023-07-04T15:08:09+0200"), @"2023-07-04 13:08:09");
  EQ(p(@"yyyy-MM-dd'T'HH:mm:ssZZZZZ", @"2023-07-04T15:08:09Z"), @"2023-07-04 15:08:09");
  EQ(p(@"EEE, dd MMM yyyy HH:mm:ss zzz", @"Tue, 04 Jul 2023 15:08:09 GMT"), @"2023-07-04 15:08:09");
  EQ(p(@"EEE, dd MMM yyyy HH:mm:ss zzz", @"Tue, 04 Jul 2023 15:08:09 PDT"), @"2023-07-04 22:08:09");
  EQ(p(@"MMMM d, y", @"july 4, 2023"), @"2023-07-04 00:00:00");
  EQ(p(@"M/d/yy", @"7/4/23"), @"2023-07-04 00:00:00");
  EQ(p(@"M/d/yy", @"7/4/55"), @"1955-07-04 00:00:00");
  EQ(p(@"h:mm a", @"3:08 PM"), @"2000-01-01 15:08:00");
  EQ(p(@"h:mm a", @"12:08 AM"), @"2000-01-01 00:08:00");
  EQ(p(@"yyyyMMddHHmmss", @"20230704150809"), @"2023-07-04 15:08:09");
  EQ(p(@"yyyy-MM-dd", @"2023-13-04"), nil);
  EQ(p(@"yyyy-MM-dd", @"2023-02-30"), nil);
  EQ(p(@"yyyy-MM-dd", @"2023-07-04 and more"), nil);
  EQ(p(@"yyyy-MM-dd", @""), nil);
  EQ(p(@"yyyy-MM-dd HH:mm", @"2023-07-04"), nil);
  f.dateFormat = @"HH:mm:ss.SSS";
  NEAR([f dateFromString:@"00:00:01.250"].timeIntervalSinceReferenceDate,
       At(@"2000-01-01 00:00:01", @"GMT").timeIntervalSinceReferenceDate + 0.25);
  f.locale = Locale(@"fr_FR");
  EQ(p(@"d MMMM yyyy", @"14 août 2023"), @"2023-08-14 00:00:00");
  f.locale = Locale(@"zh_Hant_TW");
  EQ(p(@"y/M/d Bh:mm", @"2023/7/4 晚上9:30"), @"2023-07-04 21:30:00");
  EQ(p(@"y/M/d Bh:mm", @"2023/7/4 凌晨3:30"), @"2023-07-04 03:30:00");
}

void CheckISO(void) {
  NSISO8601DateFormatter *f = [NSISO8601DateFormatter new];
  NSDate *d = At(@"2023-07-04 15:08:09", @"GMT");
  EQ([f stringFromDate:d], @"2023-07-04T15:08:09Z");
  EQ([f dateFromString:@"2023-07-04T15:08:09Z"], d);
  EQ([f dateFromString:@"2023-07-04T17:08:09+02:00"], d);
  EQ([f dateFromString:@"2023-07-04T15:08:09.123Z"], nil);
  EQ([f dateFromString:@"2023-07-04"], nil);
  f.formatOptions |= NSISO8601DateFormatWithFractionalSeconds;
  EQ([f stringFromDate:[d dateByAddingTimeInterval:0.123]], @"2023-07-04T15:08:09.123Z");
  EQN(rint([[f dateFromString:@"2023-07-04T15:08:09.123Z"] timeIntervalSinceDate:d] * 1000), 123);
  EQ([f dateFromString:@"2023-07-04T15:08:09Z"], nil);
  f.formatOptions = NSISO8601DateFormatWithInternetDateTime;
  f.timeZone = Zone(LA);
  EQ([f stringFromDate:d], @"2023-07-04T08:08:09-07:00");
  f.timeZone = Zone(@"GMT");
  f.formatOptions = NSISO8601DateFormatWithFullDate;
  EQ([f stringFromDate:d], @"2023-07-04");
  EQ(Text([f dateFromString:@"2023-07-04"], @"GMT"), @"2023-07-04 00:00:00");
  f.formatOptions = NSISO8601DateFormatWithYear | NSISO8601DateFormatWithMonth | NSISO8601DateFormatWithDay |
                    NSISO8601DateFormatWithTime;
  EQ([f stringFromDate:d], @"20230704T150809");
  f.formatOptions = NSISO8601DateFormatWithYear | NSISO8601DateFormatWithWeekOfYear | NSISO8601DateFormatWithDay |
                    NSISO8601DateFormatWithDashSeparatorInDate;
  EQ([f stringFromDate:d], @"2023-W27-02");
}

void CheckRelative(void) {
  NSRelativeDateTimeFormatter *f = [NSRelativeDateTimeFormatter new];
  f.locale = Locale(@"en_US");
  NSDate *d = At(@"2023-07-04 12:00:00", @"GMT");
  EQ([f localizedStringForDate:[d dateByAddingTimeInterval:-3600] relativeToDate:d], @"1 hour ago");
  EQ([f localizedStringForDate:[d dateByAddingTimeInterval:90] relativeToDate:d], @"in 1 minute");
  EQ([f localizedStringForDate:[d dateByAddingTimeInterval:-86400 * 10] relativeToDate:d], @"1 week ago");
  EQ([f localizedStringFromTimeInterval:-7200], @"2 hours ago");
  EQ([f localizedStringFromTimeInterval:0], @"in 0 seconds");
  f.unitsStyle = NSRelativeDateTimeFormatterUnitsStyleSpellOut;
  EQ([f localizedStringFromTimeInterval:-7200], @"two hours ago");
  f.unitsStyle = NSRelativeDateTimeFormatterUnitsStyleFull;
  f.dateTimeStyle = NSRelativeDateTimeFormatterStyleNamed;
  EQ([f localizedStringForDate:[d dateByAddingTimeInterval:-86400] relativeToDate:d], @"yesterday");
  EQ([f localizedStringFromTimeInterval:0], @"now");
  f.formattingContext = NSFormattingContextBeginningOfSentence;
  EQ([f localizedStringForDate:[d dateByAddingTimeInterval:86400] relativeToDate:d], @"Tomorrow");
}

void CheckDurations(void) {
  NSDateComponentsFormatter *f = [NSDateComponentsFormatter new];
  NSString *(^s)(NSDateComponentsFormatterUnitsStyle, double) = ^(NSDateComponentsFormatterUnitsStyle style, double t) {
    f.unitsStyle = style;
    return [f stringFromTimeInterval:t];
  };
  EQ(s(NSDateComponentsFormatterUnitsStylePositional, 3930), @"1:05:30");
  EQ(s(NSDateComponentsFormatterUnitsStylePositional, 65), @"1:05");
  EQ(s(NSDateComponentsFormatterUnitsStylePositional, 5), @"5");
  EQ(s(NSDateComponentsFormatterUnitsStyleAbbreviated, 3930), @"1h 5m 30s");
  EQ(s(NSDateComponentsFormatterUnitsStyleShort, 3930), @"1 hr, 5 min, 30 sec");
  EQ(s(NSDateComponentsFormatterUnitsStyleBrief, 3930), @"1hr 5min 30sec");
  EQ(s(NSDateComponentsFormatterUnitsStyleFull, 3930), @"1 hour, 5 minutes, 30 seconds");
  EQ(s(NSDateComponentsFormatterUnitsStyleSpellOut, 3930), @"one hour, five minutes, thirty seconds");
  EQ(s(NSDateComponentsFormatterUnitsStyleFull, 3600), @"1 hour");
  EQ(s(NSDateComponentsFormatterUnitsStyleAbbreviated, 0), @"0s");
  f.allowedUnits = NSCalendarUnitMinute | NSCalendarUnitSecond;
  EQ(s(NSDateComponentsFormatterUnitsStylePositional, 3930), @"65:30");
  f.zeroFormattingBehavior = NSDateComponentsFormatterZeroFormattingBehaviorPad;
  EQ(s(NSDateComponentsFormatterUnitsStylePositional, 5), @"00:05");
  EQ(s(NSDateComponentsFormatterUnitsStylePositional, 65), @"01:05");
  f.allowedUnits = NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond;
  EQ(s(NSDateComponentsFormatterUnitsStylePositional, 65), @"0:01:05");
  f.zeroFormattingBehavior = NSDateComponentsFormatterZeroFormattingBehaviorDefault;
  f.maximumUnitCount = 1;
  EQ(s(NSDateComponentsFormatterUnitsStyleFull, 3500), @"58 minutes");
  f.maximumUnitCount = 0;
  f.allowedUnits = NSCalendarUnitDay | NSCalendarUnitHour;
  EQ(s(NSDateComponentsFormatterUnitsStyleFull, 90000), @"1 day, 1 hour");
  f.includesTimeRemainingPhrase = YES;
  EQ(s(NSDateComponentsFormatterUnitsStyleFull, 90000), @"1 day, 1 hour remaining");
  f.includesTimeRemainingPhrase = NO;
  f.allowedUnits = NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay;
  f.unitsStyle = NSDateComponentsFormatterUnitsStyleFull;
  EQ([f stringFromDate:At(@"2020-01-15", @"GMT") toDate:At(@"2023-03-20", @"GMT")], @"3 years, 2 months, 5 days");
  EQ([f stringFromDateComponents:Parts(^(NSDateComponents *x) { x.month = 1, x.day = 2; })], @"1 month, 2 days");
  EQ([NSDateComponentsFormatter localizedStringFromDateComponents:Parts(^(NSDateComponents *x) { x.hour = 2; })
                                                       unitsStyle:NSDateComponentsFormatterUnitsStyleShort], @"2 hr");
}
