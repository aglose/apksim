#include "Check.h"
int failures, checks;
BOOL gives(JSContext *context, NSString *script, NSString *text) {
  NSString *s = [[context evaluateScript:script] toString];
  if ([s isEqual:text]) return YES;
  printf("%s gives %s, not %s (exception %s)\n", script.UTF8String, s.UTF8String, text.UTF8String, [context.exception toString].UTF8String);
  return NO;
}
int main(void) {
  @autoreleasepool { check_c(); }
  @autoreleasepool { check_values(); }
  @autoreleasepool { check_exports(); }
  @autoreleasepool { check_lifetimes(); }
  printf("%d checks, %d failures\n", checks, failures);
  return failures != 0;
}
