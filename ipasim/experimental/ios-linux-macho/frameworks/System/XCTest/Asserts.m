// What the assertions in Objective-C call when Xcode has compiled them. Which functions a bundle imports, with what they are called and what
// Apple's makes of it was observed with a file of our own: ios_app/UITests/Experiments (asserts.m, printer.m, apple.m). EVIDENCE.md has the table.
// Our own headers' macros do not come here.
#import "XCTestPrivate.h"
#include <string.h>

_Noreturn void objc_exception_rethrow(void);  // runtime/eh.c

@implementation _XCTSkipFailureException
@end
@implementation _XCTestCaseInterruptionException
@end

// The macros' first argument: which assertion it is. The second: how it went wrong.
enum { Fail, IsNil, NotNil, EqualObjects, NotEqualObjects, Equal, NotEqual, EqualWithAccuracy, NotEqualWithAccuracy, Greater, GreaterOrEqual, Less, LessOrEqual, True, False,
       Throws, ThrowsSpecific, ThrowsSpecificNamed, NoThrow, NoThrowSpecific, NoThrowSpecificNamed, Assertions };
enum { Wrong, Raised, Other, Calm };

// A format for what the macro has: the expressions as text, then what they were, or the reason of an exception that came instead.
NSString *_XCTFailureFormat(NSUInteger assertion, NSUInteger how) {
  static NSString *const wrong[Assertions] = {
      [Fail] = @"failed",
      [IsNil] = @"((%@) == nil) failed: \"%@\"",
      [NotNil] = @"((%@) != nil) failed",
      [EqualObjects] = @"((%@) equal to (%@)) failed: (\"%@\") is not equal to (\"%@\")",
      [NotEqualObjects] = @"((%@) not equal to (%@)) failed: (\"%@\") is equal to (\"%@\")",
      [Equal] = @"((%@) equal to (%@)) failed: (\"%@\") is not equal to (\"%@\")",
      [NotEqual] = @"((%@) not equal to (%@)) failed: (\"%@\") is equal to (\"%@\")",
      [EqualWithAccuracy] = @"((%@) equal to (%@) +/- (%@)) failed: (\"%@\") is not equal to (\"%@\") +/- (\"%@\")",
      [NotEqualWithAccuracy] = @"((%@) not equal to (%@) +/- (%@)) failed: (\"%@\") is equal to (\"%@\") +/- (\"%@\")",
      [Greater] = @"((%@) greater than (%@)) failed: (\"%@\") is not greater than (\"%@\")",
      [GreaterOrEqual] = @"((%@) greater than or equal to (%@)) failed: (\"%@\") is less than (\"%@\")",
      [Less] = @"((%@) less than (%@)) failed: (\"%@\") is not less than (\"%@\")",
      [LessOrEqual] = @"((%@) less than or equal to (%@)) failed: (\"%@\") is greater than (\"%@\")",
      [True] = @"((%@) is true) failed",
      [False] = @"((%@) is false) failed",
      [Throws] = @"((%@) throws) failed: did not throw",
      [ThrowsSpecific] = @"((%@) throws <%@>) failed: throwing <%@, \"%@\">",
      [ThrowsSpecificNamed] = @"((%@) throws <%@, \"%@\">) failed: throwing <%@, \"%@\", \"%@\">",
      [NoThrow] = @"((%@) does not throw) failed: throwing \"%@\"",
      [NoThrowSpecific] = @"((%@) does not throw <%@>) failed: throwing <%@, \"%@\">",
      [NoThrowSpecificNamed] = @"((%@) does not throw <%@, \"%@\">) failed: throwing <%@, \"%@\", \"%@\">",
  };
  if (assertion < Assertions) {
    if (how == Wrong) return wrong[assertion];
    if (how == Raised && assertion >= IsNil && assertion <= False)
      return [[wrong[assertion] componentsSeparatedByString:@" failed"].firstObject stringByAppendingString:@" failed: throwing \"%@\""];
    if (how == Other && assertion == ThrowsSpecific) return @"((%@) throws <%@>) failed: did not throw";
    if (how == Other && assertion == ThrowsSpecificNamed) return @"((%@) throws <%@, \"%@\">) failed: throwing an unknown exception";
    if (how == Calm && assertion == ThrowsSpecificNamed) return @"((%@) throws <%@, \"%@\">) failed: did not throw";
  }
  return [NSString stringWithFormat:@"failed (unsupported assertion %lu, %lu)", (unsigned long)assertion, (unsigned long)how];
}

// Of a number, a struct or whatever else was compared. Numbers were observed; the bytes of anything else are UNDOCUMENTED.
NSString *_XCTDescriptionForValue(NSValue *value) {
  const char *type = value.objCType;
  while (*type && strchr("rnNoORV", *type)) type++;  // const and the like
#define SAID(code, c_type, format, as) case code: { c_type v; [value getValue:&v]; return [NSString stringWithFormat:format, (as)v]; }
  if (type[0] && !type[1]) switch (*type) {
    SAID('c', char, @"%d", int) SAID('C', unsigned char, @"%u", unsigned) SAID('s', short, @"%d", int) SAID('S', unsigned short, @"%u", unsigned)
    SAID('i', int, @"%d", int) SAID('I', unsigned, @"%u", unsigned) SAID('l', int, @"%d", int) SAID('L', unsigned, @"%u", unsigned)
    SAID('q', long long, @"%lld", long long) SAID('Q', unsigned long long, @"%llu", unsigned long long)
    SAID('f', float, @"%f", double) SAID('d', double, @"%.12g", double)
    case 'B': { bool v; [value getValue:&v]; return v ? @"YES" : @"NO"; }
  }
  if (*type == '^') {
    void *v;
    [value getValue:&v];
    return v ? [NSString stringWithFormat:@"%p", v] : @"0x0";
  }
  return value.description;
}

// Called in the macro's @catch, of an exception of any kind.
NSString *_XCTGetCurrentExceptionReasonWithFallback(const void *fallback) {
  (void)fallback;  // The client passes null. Its pointee type and non-null behavior are unknown.
  @try { objc_exception_rethrow(); }
  @catch (NSException *e) { return [NSString stringWithFormat:@"%@: %@", e.name, e.reason]; }
  @catch (id object) { return [NSString stringWithFormat:@"%@", object]; }
  @catch (...) { return @"an exception that is no object"; }
}

static NSString *said(NSString *format, va_list args) { return format.length ? [[NSString alloc] initWithFormat:format arguments:args] : nil; }

// `asserted`: the assertion went wrong, and not what is in it. The macros give no test: it is the one that runs.
void _XCTFailureHandler(XCTestCase *test, BOOL asserted, const char *file, NSUInteger line, NSString *condition, NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *message = said(format, args);
  va_end(args);
  ApxXCTFailureHandler(test ?: _XCTCurrentTestCase(), asserted, file ? @(file) : nil, line, condition, message ? @"%@" : nil, message);
}

static _Noreturn void skip(NSString *why, NSString *message) {
  ApxXCTSkipHere(why.length && message.length ? [NSString stringWithFormat:@"%@ - %@", why, message] : message.length ? message : why);
}
_Noreturn void _XCTSkipHandler(const char *file, NSUInteger line, NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *message = said(format, args);
  va_end(args);
  skip(nil, message);
}
// Of XCTSkipIf and XCTSkipUnless, with what the expression should not have been.
_Noreturn void _XCTSkipHandlerForExpectedValue(NSString *expression, BOOL value, const char *file, NSUInteger line, NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *message = said(format, args);
  va_end(args);
  skip([NSString stringWithFormat:@"(%@) is %@", expression, value ? @"true" : @"not true"], message);
}
// Of the same two, when the expression threw: nil is for an exception that is no NSException.
_Noreturn void _XCTSkipHandlerForException(NSString *expression, NSException *exception, const char *file, NSUInteger line, NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *message = said(format, args);
  va_end(args);
  skip([NSString stringWithFormat:@"(%@) threw %@", expression, exception ? [NSString stringWithFormat:@"exception %@: \"%@\"", exception.name, exception.reason] : @"an unknown exception"], message);
}
