#import "Check.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int gChecks;
static int gFailures;

void Report(const char *file, int line, NSString *what, NSString *detail) {
  gFailures++;
  const char *name = strrchr(file, '/');
  printf("FAIL %s:%d: %s%s%s\n", name ? name + 1 : file, line, what.UTF8String, detail ? ": " : "",
         detail ? detail.UTF8String : "");
  fflush(stdout);
}
static NSString *visible(id value) {
  if (![value isKindOfClass:[NSString class]]) return [value description];
  NSString *s = [value stringByReplacingOccurrencesOfString:@"\u00a0" withString:@"<nbsp>"];
  s = [s stringByReplacingOccurrencesOfString:@"\u202f" withString:@"<nnbsp>"];
  return [s stringByReplacingOccurrencesOfString:@"\u2009" withString:@"<thin>"];
}
void Same(const char *file, int line, NSString *what, id got, id want) {
  gChecks++;
  if (got == want || [got isEqual:want]) return;
  Report(file, line, what, [NSString stringWithFormat:@"got \"%@\", want \"%@\"", visible(got), visible(want)]);
}
NSString *Raises(void (^block)(void)) {
  @try {
    block();
  } @catch (NSException *e) {
    return e.name;
  }
  return nil;
}

NSLocale *Locale(NSString *identifier) { return [NSLocale localeWithLocaleIdentifier:identifier]; }
NSTimeZone *Zone(NSString *name) { return [NSTimeZone timeZoneWithName:name]; }
NSDate *At(NSString *local, NSString *zone) {
  int y, m, d, h = 0, min = 0, s = 0;
  sscanf(local.UTF8String, "%d-%d-%d %d:%d:%d", &y, &m, &d, &h, &min, &s);
  NSCalendar *c = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
  c.timeZone = Zone(zone);
  NSDateComponents *parts = [NSDateComponents new];
  parts.year = y, parts.month = m, parts.day = d, parts.hour = h, parts.minute = min, parts.second = s;
  return [c dateFromComponents:parts];
}

int main(int argc, char **argv) {
  static const struct { const char *name; void (*run)(void);
  } groups[] = {
      {"sets", CheckSets},
      {"indexes", CheckIndexes},
      {"attributed", CheckAttributed},
      {"undo", CheckUndo},
      {"progress", CheckProgress},
      {"scanner", CheckScanner},
      {"bytes", CheckBytes},
      {"measurements", CheckMeasurements},
      {"decimal", CheckDecimal},
      {"numbers", CheckNumbers},
      {"spelling", CheckSpelling},
      {"digits", CheckOtherDigits},
      {"locales", CheckLocales},
      {"tnumbers", CheckNumberTable},
      {"tdates", CheckDateTable},
      {"trelative", CheckRelativeTable},
      {"tunits", CheckUnitTable},
      {"intervals", CheckIntervals},
      {"zones", CheckZones},
      {"calendar", CheckCalendar},
      {"search", CheckSearch},
      {"dates", CheckDateFormat},
      {"parsing", CheckParsing},
      {"iso", CheckISO},
      {"relative", CheckRelative},
      {"durations", CheckDurations},
      {"archive", CheckArchive},
      {"threads", CheckThreads},
      {"odd", CheckOdd},
  };
  const char *only = getenv("CHECK_ONLY");  // groups to run, with commas
  int total = 0, bad = 0;
  for (size_t i = 0; i < sizeof groups / sizeof *groups; i++) {
    const char *at = only ? strstr(only, groups[i].name) : "";
    if (!at || (at != only && *at && at[-1] != ',')) continue;
    int checks = gChecks, failures = gFailures;
    @autoreleasepool {
      @try {
        groups[i].run();
      } @catch (NSException *e) {
        Report("main.m", __LINE__, @(groups[i].name), [NSString stringWithFormat:@"raised %@: %@", e.name, e.reason]);
      }
    }
    checks = gChecks - checks, failures = gFailures - failures;
    if (failures) printf("FAIL %s: %d of %d checks\n", groups[i].name, failures, checks);
    else printf("PASS %s (%d checks)\n", groups[i].name, checks);
    fflush(stdout);
    total += checks, bad += failures;
  }
  printf("%d checks, %d failed\n", total, bad);
  return bad ? 1 : 0;
}
