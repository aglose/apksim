// Link asserts.m to these functions instead of XCTest. Only our own arguments are printed.
#import <Foundation/Foundation.h>
#include <stdio.h>

@interface XCTestCase : NSObject
- (void)each:(int)which;
@end
@implementation XCTestCase
- (void)each:(int)which {}
@end
#define EXCEPTION(name) __attribute__((objc_exception)) @interface name : NSException @end @implementation name @end
EXCEPTION(_XCTSkipFailureException)
EXCEPTION(_XCTestCaseInterruptionException)

NSString *_XCTDescriptionForValue(NSValue *value) {
  printf("  value of type %s\n", value.objCType);
  return @"DESCRIBED";
}
NSString *_XCTGetCurrentExceptionReasonWithFallback(const void *fallback) {
  if (fallback) abort();
  return @"REASON";
}
NSString *_XCTFailureFormat(NSUInteger which, NSUInteger how) {
  printf("  format %lu %lu\n", (unsigned long)which, (unsigned long)how);
  return @"FORMAT";
}

static void message(NSString *format, va_list args) {
  if (format) printf("  message: %s\n", [[NSString alloc] initWithFormat:format arguments:args].UTF8String);
}
#define SHOW_MESSAGE() do { va_list args; va_start(args, format); message(format, args); va_end(args); } while (0)

void _XCTFailureHandler(XCTestCase *test, BOOL expected, const char *file, NSUInteger line, NSString *condition, NSString *format, ...) {
  printf("  failure %s %d %s:%lu %s\n", test ? "test" : "nil", expected, file, (unsigned long)line, condition.UTF8String);
  SHOW_MESSAGE();
}
_Noreturn void _XCTSkipHandler(const char *file, NSUInteger line, NSString *format, ...) {
  printf("  skip %s:%lu\n", file, (unsigned long)line);
  SHOW_MESSAGE();
  @throw [_XCTSkipFailureException exceptionWithName:@"skip" reason:nil userInfo:nil];
}
_Noreturn void _XCTSkipHandlerForExpectedValue(NSString *expression, BOOL value, const char *file, NSUInteger line, NSString *format, ...) {
  printf("  skip %s %d %s:%lu\n", expression.UTF8String, value, file, (unsigned long)line);
  SHOW_MESSAGE();
  @throw [_XCTSkipFailureException exceptionWithName:@"skip" reason:nil userInfo:nil];
}
_Noreturn void _XCTSkipHandlerForException(NSString *expression, NSException *e, const char *file, NSUInteger line, NSString *format, ...) {
  printf("  skip %s %s %s:%lu\n", expression.UTF8String, e.name.UTF8String, file, (unsigned long)line);
  SHOW_MESSAGE();
  @throw [_XCTSkipFailureException exceptionWithName:@"skip" reason:nil userInfo:nil];
}

int main(void) {
  setvbuf(stdout, NULL, _IONBF, 0);
  XCTestCase *test = [NSClassFromString(@"Calls") new];
  for (int i = 0; i < 56; i++) @autoreleasepool {
    printf("case %d\n", i);
    @try { [test each:i]; } @catch (NSException *e) { printf("  caught %s\n", e.name.UTF8String); }
  }
}
