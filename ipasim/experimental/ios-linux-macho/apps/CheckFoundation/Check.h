// The checks of Foundation: each names itself by its source line and expression, and only failures are printed.
#import <Foundation/Foundation.h>
extern int checks, failures;
void report(BOOL ok, const char *file, int line, const char *what, NSString *detail);
BOOL same(id a, id b);
#define CHECK(...)                                                          \
  do {                                                                      \
    BOOL ok_ = (__VA_ARGS__) ? YES : NO;                                    \
    report(ok_, __FILE__, __LINE__, #__VA_ARGS__, ok_ ? nil : @"is false"); \
  } while (0)
#define SAME(got, ...)                                                                                             \
  do {                                                                                                             \
    id g_ = (got), w_ = (__VA_ARGS__);                                                                             \
    BOOL ok_ = same(g_, w_);                                                                                       \
    report(ok_, __FILE__, __LINE__, #got, ok_ ? nil : [NSString stringWithFormat:@"got <%@>, want <%@>", g_, w_]); \
  } while (0)
#define INT(got, want)                                                                   \
  do {                                                                                   \
    long long g_ = (long long)(got), w_ = (long long)(want);                             \
    report(g_ == w_, __FILE__, __LINE__, #got,                                           \
           g_ == w_ ? nil : [NSString stringWithFormat:@"got %lld, want %lld", g_, w_]); \
  } while (0)
#define REAL(got, want)                                                                                              \
  do {                                                                                                               \
    double g_ = (got), w_ = (want);                                                                                  \
    BOOL ok_ = g_ == w_ || fabs(g_ - w_) < 1e-9;                                                                     \
    report(ok_, __FILE__, __LINE__, #got, ok_ ? nil : [NSString stringWithFormat:@"got %.17g, want %.17g", g_, w_]); \
  } while (0)
#define RANGE(got, loc, len)                                                                                          \
  do {                                                                                                                \
    NSRange g_ = (got), w_ = NSMakeRange(loc, len);                                                                   \
    BOOL ok_ = NSEqualRanges(g_, w_);                                                                                 \
    report(ok_, __FILE__, __LINE__, #got,                                                                             \
           ok_ ? nil : [NSString stringWithFormat:@"got %@, want %@", NSStringFromRange(g_), NSStringFromRange(w_)]); \
  } while (0)
#define THROWS(wanted, ...)                                                             \
  do {                                                                                  \
    NSString *got_ = @"nothing";                                                        \
    @try {                                                                              \
      (void)(__VA_ARGS__);                                                              \
    } @catch (NSException * e_) { got_ = e_.name; }                                     \
    BOOL ok_ = [got_ isEqual:(wanted)];                                                 \
    report(ok_, __FILE__, __LINE__, #__VA_ARGS__,                                       \
           ok_ ? nil : [NSString stringWithFormat:@"threw %@, want %@", got_, wanted]); \
  } while (0)
#define F(...) [NSString stringWithFormat:__VA_ARGS__]
void check_objects(void), check_strings(void), check_format(void), check_numbers(void), check_collections(void),
    check_data(void);
void check_kvc(void), check_kvo(void), check_invocation(void), check_loop(void), check_threads(void),
    check_operations(void);
void check_notifications(void), check_files(void), check_defaults(void), check_bundle(void), check_core(void), check_values(void),
    check_errors(void);
void check_again(void), check_coordination(void);
