// What Apple's XCTest makes of each case of asserts.m, when that runs in a test: the message of its failure, or the exception that ends the test.
#import <objc/runtime.h>
#import <XCTest/XCTest.h>
@interface Calls : XCTestCase
- (void)each:(int)which;
@end
@interface AppleTests : Calls
@end
@implementation AppleTests
- (void)recordIssue:(XCTIssue *)issue {
  printf("  issue type %ld at line %ld: %s\n", (long)issue.type, (long)issue.sourceCodeContext.location.lineNumber, issue.compactDescription.UTF8String);
}
- (void)testEach {
  setvbuf(stdout, NULL, _IONBF, 0);
  for (int i = 0; i < 56; i++) @autoreleasepool {
    printf("case %d\n", i);
    @try { [self each:i]; }
    @catch (id e) {
      printf("  thrown: %s", class_getName(object_getClass(e)));
      if ([e isKindOfClass:NSException.class]) printf(", an NSException named %s: %s", [e name].UTF8String, [e reason].UTF8String);
      puts("");
    }
  }
  self.continueAfterFailure = NO;
  @try { [super recordIssue:[[XCTIssue alloc] initWithType:XCTIssueTypeAssertionFailure compactDescription:@"on purpose"]]; }
  @catch (NSException *e) { printf("a failure that ends the test: %s named %s: %s\n", class_getName(object_getClass(e)), e.name.UTF8String, e.reason.UTF8String); }
}
// How it writes what was compared.
- (void)testDescriptions {
  int x = 1, *here = (int *)0x1234, *none = NULL;
  Class cls = NSString.class, other = NSArray.class;
  XCTAssertEqual('a', 'b');
  XCTAssertEqual((unsigned char)200, (unsigned char)7);
  XCTAssertEqual((short)-3, (short)3);
  XCTAssertEqual(YES, NO);
  XCTAssertEqual((bool)true, (bool)false);
  XCTAssertEqual(-5L, 5L);
  XCTAssertEqual(~0ULL, 0ULL);
  XCTAssertEqual(NSNotFound, x);
  XCTAssertEqual(0.1, 1.0 / 3);
  XCTAssertEqual(0.1f, 1.0f / 3);
  XCTAssertEqual(1e300, 123456789.0);
  XCTAssertEqual(here, none);
  XCTAssertEqual(@selector(description), @selector(copy));
  XCTAssertEqual(cls, other);
  XCTAssertEqual(@"left", @"right");
  XCTAssertEqual("chars", (const char *)NULL);
}
- (void)testSkip { XCTSkip(@"message %d", 11); }
- (void)testSkipWithoutMessage { XCTSkip(); }
- (void)testSkipIf { XCTSkipIf(1 == 1, @"message"); }
- (void)testSkipIfWithoutMessage { XCTSkipIf(1 == 1); }
- (void)testSkipUnless { XCTSkipUnless(1 == 2, @"message"); }
- (void)testSkipThrown { XCTSkipIf(([NSException raise:@"Raised" format:@"the reason"], YES), @"message"); }
@end
