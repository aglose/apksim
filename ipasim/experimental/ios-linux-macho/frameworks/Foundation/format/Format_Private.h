// What the dates, locales and formatters share.
#ifndef APX_FORMAT_PRIVATE_H
#define APX_FORMAT_PRIVATE_H
#import "Foundation/Foundation_Private.h"
#include "LocaleData.h"
#include <pthread.h>
NS_ASSUME_NONNULL_BEGIN

// ---- Threads ----
// Several threads may use one formatter, and one of them may set something meanwhile. A method that starts with HOLD
// has the formatter for itself until it returns or raises; those that it calls may say HOLD again.
@interface NSFormatter () {
 @package
  pthread_mutex_t _apxLock;
}
@end
NS_INLINE pthread_mutex_t *APXHold(pthread_mutex_t *lock) { pthread_mutex_lock(lock); return lock; }
NS_INLINE void APXLetGo(pthread_mutex_t *_Nonnull *_Nonnull lock) { pthread_mutex_unlock(*lock); }
#define HOLD pthread_mutex_t *held __attribute__((cleanup(APXLetGo), unused)) = APXHold(&_apxLock)

// ---- Days and clock times ----
#define UNIX_TO_REFERENCE 978307200LL  // seconds from 1970 to 2001
// Days since 1970-01-01 of a calendar date (month 1...12, day may be anything); year 0 is 1 BC. Julian before
// 1582-10-15, as ICU's Gregorian calendar.
FOUNDATION_EXPORT long APXDaysFromDate(long year, int month, long day);
FOUNDATION_EXPORT void APXDateFromDays(long days, long *year, int *month, int *day);
FOUNDATION_EXPORT int APXDaysInMonth(long year, int month);
NS_INLINE long APXFloorDiv(long a, long b) { return a / b - (a % b != 0 && (a < 0) != (b < 0)); }
NS_INLINE long APXFloorMod(long a, long b) { return a - APXFloorDiv(a, b) * b; }
NS_INLINE int APXWeekday(long days) { return (int)APXFloorMod(days + 4, 7) + 1; }  // 1 = Sunday

typedef struct {
  long year;   // 0 = 1 BC
  int month, day, hour, minute, second, nanosecond, weekday;
  long days;   // since 1970-01-01, local
  int offset;  // seconds from GMT
} APXFields;
FOUNDATION_EXPORT APXFields APXFieldsAt(NSTimeInterval reference, NSTimeZone *zone);
// Local clock time (seconds since 1970-01-01 00:00 local) to a reference time. In a gap: moved forward by it; repeated:
// the first, or the second with last.
FOUNDATION_EXPORT NSTimeInterval APXReferenceFromLocal(double local, NSTimeZone *zone, BOOL last);

// Seconds from GMT at a reference time.
FOUNDATION_EXPORT int APXZoneOffset(NSTimeZone *zone, NSTimeInterval reference, BOOL *_Nullable daylight);

// ---- Locale data ----
// Keys: M.<form><width>.<1-12> months, D.<form><width>.<0-6> days, Q quarters, P day periods (form f = in a date, s =
// alone; width w a s n), E.<w|a|n>.<0|1> eras; d.X t.X date and time patterns by style (X = F L M S), g.X how both
// join, h.M the same for an interval of times, s.<skeleton>, a.<field>, i.<skeleton>.<field> intervals;
// r.<unit>.<l|s|n>.* relative times; n.* number symbols and patterns, c.s c.a c.n currency symbol, narrow symbol,
// names; l.* lists; q.* quotes; u.<l|s|n>.* units; L T S names of languages, regions, scripts; z.* time zones; R.s R.o
// number spelling rules. "root" has data by region.
FOUNDATION_EXPORT const char *_Nullable APXLoc(int loc, const char *key);  // NULL when there is none
FOUNDATION_EXPORT const char *_Nullable APXLocF(int loc, const char *format, ...) __attribute__((format(printf, 2, 3)));
FOUNDATION_EXPORT NSString *_Nullable APXLocString(int loc, const char *key);
FOUNDATION_EXPORT const char *_Nullable APXRootData(const char *table, const char *_Nullable item);  // key "table.item"
FOUNDATION_EXPORT int APXLocaleIndex(NSLocale *_Nullable locale);  // the data to use; nil: the current locale's
FOUNDATION_EXPORT const char *APXLocaleLanguage(NSLocale *_Nullable locale);
FOUNDATION_EXPORT const char *APXLocaleRegion(
    NSLocale *_Nullable locale);  // "" when the locale names none and has no likely one
FOUNDATION_EXPORT const char *APXLangOfData(int loc);
FOUNDATION_EXPORT const char *APXPluralLang(int loc);  // for apx_plural_cardinal
// The form of a "|"-separated list of plural forms ("name|1{0} day|o{0} days") for a number; NULL when there is none.
// kind 0: by category (0...5); 'p' or 'd' (display name): that part. Copies into buf.
FOUNDATION_EXPORT const char *_Nullable APXPluralForm(const char *_Nullable forms, int category, int kind, char *buf,
                                                      size_t size);
extern const char *_Nonnull const APXPluralNames[6];
// A unit's forms at a width (l s n; a width without its own takes the next wider), and a number with the unit.
FOUNDATION_EXPORT const char *_Nullable APXUnitForms(int loc, char width, const char *unit);
FOUNDATION_EXPORT NSString *_Nullable APXUnitString(int loc, char width, const char *unit, int category,
                                                    NSString *number);
// Appends pattern with {0} and {1} replaced.
FOUNDATION_EXPORT void APXBufPattern(APXBuf *b, const char *pattern, NSString *a0, NSString *_Nullable a1);
FOUNDATION_EXPORT NSString *APXPattern(const char *pattern, NSString *a0, NSString *_Nullable a1);
FOUNDATION_EXPORT NSString *APXJoinList(int loc, const char *kind, NSArray<NSString *> *items);  // kind std ul us un
FOUNDATION_EXPORT NSString *APXCapitalizeFirst(NSString *s);
// The zero of the locale's digits: '0', or U+0660 where numbers are written ٠١٢. APXLocalDigits puts them for 0...9.
FOUNDATION_EXPORT unichar APXZeroDigit(int loc);
FOUNDATION_EXPORT NSString *APXLetterNumber(int loc, long v);  // of a numbering system without ten digits in a row ("roman"); nil: it is written with digits
FOUNDATION_EXPORT NSString *APXLocalDigits(int loc, NSString *text);
// The value of a decimal digit of any of the scripts that formatted text may come in, or -1.
NS_INLINE int APXDigitValue(uint32_t c) {
  if (c < 0x80) return c >= '0' && c <= '9' ? (int)c - '0' : -1;
  static const uint16_t zeros[] = {0x660, 0x6f0, 0x966, 0x9e6, 0xe50, 0xff10};
  for (int i = 0; i < 6; i++)
    if (c >= zeros[i] && c < zeros[i] + 10u) return (int)c - zeros[i];
  return -1;
}
// The integer with the locale's grouping and digits; the CLDR plural category of what a formatter printed for v.
FOUNDATION_EXPORT int APXPluralOfFormatted(int loc, double v, NSString *text, NSString *decimalSeparator);
FOUNDATION_EXPORT NSString *_Nullable APXZoneName(NSTimeZone *zone, int loc, const char *region,
                                                  NSTimeInterval reference, char width,
                                                  char kind);  // width l s; kind s d g
FOUNDATION_EXPORT NSString *APXZoneGMT(int loc, int offset, char width);
// Number spelling (RBNF): rules "R.s" or "R.o"; nil when the language has none.
FOUNDATION_EXPORT NSString *_Nullable APXSpell(int loc, const char *rules, NSNumber *number);

@interface NSCalendar ()
- (NSDate *)apx_adding:(long)n unit:(NSCalendarUnit)unit to:(NSDate *)date;
@end
NS_ASSUME_NONNULL_END
#endif
