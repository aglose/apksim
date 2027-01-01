// NSDataDetector: what it finds, and above all what it does not.
#import "Check.h"
#import <objc/message.h>

static NSArray<NSTextCheckingResult *> *found(NSTextCheckingTypes types, NSString *s) {
  return [[NSDataDetector dataDetectorWithTypes:types error:NULL] matchesInString:s options:0 range:NSMakeRange(0, s.length)];
}
static NSArray<NSString *> *parts(NSTextCheckingTypes types, NSString *s) {
  NSMutableArray *all = [NSMutableArray array];
  for (NSTextCheckingResult *r in found(types, s)) [all addObject:[s substringWithRange:r.range]];
  return all;
}
static NSString *written(NSTextCheckingResult *r, NSString *format) {
  NSDateFormatter *f = [[NSDateFormatter alloc] init];
  f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
  f.timeZone = r.timeZone ?: NSTimeZone.defaultTimeZone;
  f.dateFormat = format;
  return r.date ? [f stringFromDate:r.date] : nil;
}
static NSString *when(NSString *s) { return written(found(NSTextCheckingTypeDate, s).firstObject, @"yyyy-MM-dd HH:mm"); }

static void dates(void) {
  SAME(when(@"We meet on March 5th, 2031 at 3:30 PM."), @"2031-03-05 15:30");
  SAME(when(@"Mon, 5 Apr 2032, 09:05"), @"2032-04-05 09:05");
  SAME(when(@"am 7. Oktober 2031 um 14:15 Uhr"), @"2031-10-07 14:15");
  SAME(when(@"le 14 juillet 2031 à 20h30"), @"2031-07-14 20:30");
  SAME(when(@"el 3 de mayo de 2031"), @"2031-05-03 12:00");
  SAME(when(@"due 2031-02-28"), @"2031-02-28 12:00");
  SAME(when(@"log 2031-02-28T23:59:01Z ok"), @"2031-02-28 23:59");
  SAME(when(@"am 24.12.2031 geschlossen"), @"2031-12-24 12:00");
  SAME(when(@"on 4/25/2031"), @"2031-04-25 12:00");
  SAME(when(@"noon on March 5, 2031"), @"2031-03-05 12:00");
  NSTextCheckingResult *r = found(NSTextCheckingTypeDate, @"June 3, 2031 from 10:00 to 11:30 EST").firstObject;
  SAME(written(r, @"HH:mm"), @"10:00");
  NEAR(r.duration, 5400, 0);
  NEAR(r.timeZone.secondsFromGMT, -5 * 3600, 0);
  NEAR(found(NSTextCheckingTypeDate, @"June 3, 2031, 11-1pm").firstObject.duration, 7200, 0);
  // Counted from today.
  NSCalendar *c = NSCalendar.currentCalendar;
  NSDate *tomorrow = [c dateByAddingUnit:NSCalendarUnitDay value:1 toDate:NSDate.date options:0];
  r = found(NSTextCheckingTypeDate, @"See you tomorrow at 5pm!").firstObject;
  CHECK([c isDate:r.date inSameDayAsDate:tomorrow] && [c component:NSCalendarUnitHour fromDate:r.date] == 17);
  r = found(NSTextCheckingTypeDate, @"Lunch next Friday?").firstObject;
  CHECK([c component:NSCalendarUnitWeekday fromDate:r.date] == 6 && r.date.timeIntervalSinceNow > 0);
  SAME(parts(NSTextCheckingTypeDate, @"Friday at 7pm, or 8:30 am"), (@[ @"Friday at 7pm", @"8:30 am" ]));
  r = found(NSTextCheckingTypeDate, @"May 5").firstObject;
  CHECK(fabs(r.date.timeIntervalSinceNow) < 184 * 86400.0);
  for (NSString *none in @[ @"you may 5 times", @"5 may be right", @"John 3:16", @"version 1.2.10", @"it is 24/7", @"a ratio of 16:9", @"2031-13-40", @"February 30, 2031", @"on Friday", @"pages 3-5",
                            @"march 3 abreast", @"127.0.0.1", @"25:99", @"1/2 cup", @"Room 1015", @"10.5 kg", @"at 5", @"half of 2031" ])
    SAME(parts(NSTextCheckingTypeDate, none), @[]);
}

static void addresses(void) {
  NSString *s = @"Write to 221 Old Mill Road, Apt 4, Springfield, IL 62701, USA soon.";
  NSTextCheckingResult *r = found(NSTextCheckingTypeAddress, s).firstObject;
  SAME([s substringWithRange:r.range], @"221 Old Mill Road, Apt 4, Springfield, IL 62701, USA");
  SAME(r.addressComponents, (@{NSTextCheckingStreetKey : @"221 Old Mill Road, Apt 4", NSTextCheckingCityKey : @"Springfield", NSTextCheckingStateKey : @"IL", NSTextCheckingZIPKey : @"62701", NSTextCheckingCountryKey : @"USA"}));
  NSDictionary *(^of)(NSString *) = ^(NSString *text) { return found(NSTextCheckingTypeAddress, text).firstObject.addressComponents; };
  SAME(of(@"12 W 5th St.\nNew York, NY 10011-0001"), (@{NSTextCheckingStreetKey : @"12 W 5th St.", NSTextCheckingCityKey : @"New York", NSTextCheckingStateKey : @"NY", NSTextCheckingZIPKey : @"10011-0001"}));
  SAME(of(@"at 7 High Street, Oxford OX1 4AA, UK"), (@{NSTextCheckingStreetKey : @"7 High Street", NSTextCheckingCityKey : @"Oxford", NSTextCheckingZIPKey : @"OX1 4AA", NSTextCheckingCountryKey : @"UK"}));
  SAME(of(@"100 Queen St, Toronto, ON M5H 2N2"), (@{NSTextCheckingStreetKey : @"100 Queen St", NSTextCheckingCityKey : @"Toronto", NSTextCheckingStateKey : @"ON", NSTextCheckingZIPKey : @"M5H 2N2"}));
  SAME(of(@"Büro: Lange Hauptstraße 5a, 10115 Berlin, Deutschland"), (@{NSTextCheckingStreetKey : @"Lange Hauptstraße 5a", NSTextCheckingZIPKey : @"10115", NSTextCheckingCityKey : @"Berlin", NSTextCheckingCountryKey : @"Deutschland"}));
  SAME(of(@"Prinsengracht 12, 1015 AB Amsterdam"), (@{NSTextCheckingStreetKey : @"Prinsengracht 12", NSTextCheckingZIPKey : @"1015 AB", NSTextCheckingCityKey : @"Amsterdam"}));
  SAME(of(@"10 rue des Lilas, 75011 Paris"), (@{NSTextCheckingStreetKey : @"10 rue des Lilas", NSTextCheckingZIPKey : @"75011", NSTextCheckingCityKey : @"Paris"}));
  SAME(of(@"Via Roma 12, 00184 Roma"), (@{NSTextCheckingStreetKey : @"Via Roma 12", NSTextCheckingZIPKey : @"00184", NSTextCheckingCityKey : @"Roma"}));
  for (NSString *none in @[ @"I walked 5 miles on the Road", @"12 Angry Men", @"3 Way Street", @"Chapter 4, Springfield", @"in 10115 Berlin", @"the 5 Best Places in Austin" ]) SAME(parts(NSTextCheckingTypeAddress, none), @[]);
}

static void others(void) {
  NSTextCheckingTypes flight = NSTextCheckingTypeTransitInformation;
  NSTextCheckingResult *r = found(flight, @"My flight UA 1234 leaves").firstObject;
  SAME(r.components, (@{NSTextCheckingAirlineKey : @"United Airlines", NSTextCheckingFlightKey : @"1234"}));
  SAME(parts(flight, @"Lufthansa LH400, then Flight number BA12"), (@[ @"Lufthansa LH400", @"BA12" ]));
  SAME(parts(flight, @"UA 1234, AA 12, room AC 100, as 12, my flight at 12"), @[]);
  NSArray<NSValue *> *(^parcels)(NSString *) = ^(NSString *s) { return ((NSArray * (*)(Class, SEL, NSString *))objc_msgSend)(NSDataDetector.class, NSSelectorFromString(@"_apxParcelsIn:"), s); };
  SAME(parcels(@"UPS 1Z999AA10123456784 sent"), @[ [NSValue valueWithRange:NSMakeRange(4, 18)] ]);
  SAME(parcels(@"RB123456785GB"), @[ [NSValue valueWithRange:NSMakeRange(0, 13)] ]);
  SAME(parcels(@"1Z999AA10123456785 RB123456784GB 9400100000000000000001 123456789012 card 4111 1111 1111 1111"), @[]);
  // Each has its place, and the same characters are not two things.
  NSString *s = @"apksim.dev on 2031-02-03, +1 555 010 9999, 7 High Street, Oxford OX1 4AA";
  SAME(parts(NSTextCheckingAllTypes, s), (@[ @"apksim.dev", @"2031-02-03", @"+1 555 010 9999", @"7 High Street, Oxford OX1 4AA" ]));
  // A copy in an archive has the date and the parts.
  r = found(NSTextCheckingTypeAddress, s).firstObject;
  NSTextCheckingResult *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:NSTextCheckingResult.class fromData:[NSKeyedArchiver archivedDataWithRootObject:r requiringSecureCoding:YES error:nil] error:nil];
  SAME(kept, r);
  // Long texts of what looks like the beginning of something.
  NSMutableString *much = [NSMutableString string];
  for (int i = 0; i < 4000; i++) [much appendString:@"12 Main 5 Mar 3:1 Aa A 1Z99 "];
  NSDate *begin = NSDate.date;
  found(NSTextCheckingAllTypes, much);
  check(-begin.timeIntervalSinceNow < 8, "detect.m", __LINE__, [NSString stringWithFormat:@"a long text took %g s", -begin.timeIntervalSinceNow]);
}
void detectors(void) { dates(), addresses(), others(); }
