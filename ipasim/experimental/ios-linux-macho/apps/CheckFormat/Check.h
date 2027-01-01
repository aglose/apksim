#import <Foundation/Foundation.h>

extern int gChecks;
void Report(const char *file, int line, NSString *what, NSString *detail);
void Same(const char *file, int line, NSString *what, id got, id want);
NSString *Raises(void (^block)(void));  // the name of the exception, or nil

// Values are what iOS 17 gives (its documentation, or ICU 73 with Apple's known differences), never what this code
// printed.
#define OK(...) ((__VA_ARGS__) ? (void)gChecks++ : (gChecks++, Report(__FILE__, __LINE__, @#__VA_ARGS__, nil)))
#define EQ(got, ...) Same(__FILE__, __LINE__, @#got, (got), (__VA_ARGS__))
#define EQN(got, ...) Same(__FILE__, __LINE__, @#got, @(got), @(__VA_ARGS__))
#define NEAR(got, want) \
  ({ \
    double g = (got), w = (want); \
    gChecks++; \
    if (!(fabs(g - w) <= 1e-9 * MAX(fabs(w), 1))) \
      Report(__FILE__, __LINE__, @#got, [NSString stringWithFormat:@"got %.17g, want %.17g", g, w]); \
  })
#define NB @"\u00a0"   // no-break space
#define NNB @"\u202f"  // narrow no-break space, before AM and PM since iOS 17

NSLocale *Locale(NSString *identifier);
NSTimeZone *Zone(NSString *name);
NSDate *At(NSString *local, NSString *zone);  // "2023-07-04 15:08:09"

void CheckSets(void), CheckIndexes(void), CheckAttributed(void), CheckScanner(void), CheckDecimal(void),
    CheckNumbers(void), CheckSpelling(void),
    CheckOtherDigits(void), CheckBytes(void), CheckZones(void), CheckLocales(void),
    CheckCalendar(void), CheckSearch(void), CheckDateFormat(void), CheckTemplates(void), CheckParsing(void),
    CheckISO(void), CheckRelative(void), CheckDurations(void), CheckIntervals(void), CheckMeasurements(void),
    CheckNumberTable(void), CheckDateTable(void), CheckRelativeTable(void), CheckUnitTable(void), CheckProgress(void),
    CheckUndo(void), CheckArchive(void), CheckThreads(void), CheckOdd(void);
