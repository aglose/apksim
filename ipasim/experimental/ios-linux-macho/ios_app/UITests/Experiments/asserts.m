// What the assertions of XCTest for Objective-C call, when Xcode compiles them. Each is used once here, so that the imports of this file's object
// name it, and called with values that are known again. printer.m or Apple's XCTest is behind them (run.sh).
#import <XCTest/XCTest.h>

@interface Calls : XCTestCase
@end
@implementation Calls
- (void)skipped { XCTSkip(@"inside"); }
- (void)each:(int)which {
  int four = 4, five = 5;
  id nothing = nil;
  void (^raise)(void) = ^{ [NSException raise:@"Raised" format:@"the reason"]; };
  void (^calm)(void) = ^{};
  void (^other)(void) = ^{ @throw @"no exception, an NSString"; };
  switch (which) {
    case 0: XCTFail(@"message %d %@", 11, @"twelve"); break;
    case 1: XCTFail(); break;
    case 2: XCTAssertNil(@"something", @"message %d", 11); break;
    case 3: XCTAssertNotNil(nothing); break;
    case 4: XCTAssert(four == five); break;
    case 5: XCTAssertTrue(four == five); break;
    case 6: XCTAssertFalse(four != five); break;
    case 7: XCTAssertEqualObjects(@"left", @"right"); break;
    case 8: XCTAssertNotEqualObjects(@"left", @"left"); break;
    case 9: XCTAssertEqual(four, five); break;
    case 10: XCTAssertNotEqual(four, four); break;
    case 11: XCTAssertEqualWithAccuracy(1.0, 2.0, 0.5); break;
    case 12: XCTAssertNotEqualWithAccuracy(1.0, 1.25, 0.5); break;
    case 13: XCTAssertGreaterThan(four, five); break;
    case 14: XCTAssertGreaterThanOrEqual(four, five); break;
    case 15: XCTAssertLessThan(five, four); break;
    case 16: XCTAssertLessThanOrEqual(five, four); break;
    case 17: XCTAssertThrows(calm()); break;
    case 18: XCTAssertThrowsSpecific(calm(), NSException); break;
    case 19: XCTAssertThrowsSpecific(raise(), Calls); break;
    case 20: XCTAssertThrowsSpecificNamed(calm(), NSException, @"Wanted"); break;
    case 21: XCTAssertThrowsSpecificNamed(raise(), NSException, @"Wanted"); break;
    case 22: XCTAssertThrowsSpecific(other(), NSException); break;
    case 23: XCTAssertNoThrow(raise()); break;
    case 24: XCTAssertNoThrowSpecific(raise(), NSException); break;
    case 25: XCTAssertNoThrowSpecificNamed(raise(), NSException, @"Raised"); break;
    case 26: XCTAssertNoThrow(other()); break;
    case 27: XCTAssertThrowsSpecificNamed(other(), NSException, @"Wanted"); break;
    case 28: XCTAssertTrue((raise(), YES), @"message"); break;
    case 29: XCTAssertEqual((other(), four), five); break;
    case 30: XCTAssertEqual(CGRectMake(1, 2, 3, 4).size.width, (CGFloat)9); break;
    case 31: XCTSkip(@"message %d %@", 11, @"twelve"); break;
    case 32: XCTSkip(); break;
    case 33: XCTSkipIf(four == 4, @"message %d", 11); break;
    case 34: XCTSkipUnless(four == 5); break;
    case 35: XCTAssertThrows(calm(), @"message %d %@", 11, @"twelve"); break;
    case 36: XCTAssertNoThrowSpecific(raise(), NSException, @"message %d", 11); break;
    case 37: XCTAssertNoThrowSpecificNamed(raise(), NSException, @"Another"); break;
    case 38: XCTAssertNoThrowSpecific(other(), NSException); break;
    case 39: XCTAssertNoThrowSpecificNamed(other(), NSException, @"Raised"); break;
    case 40: XCTAssertThrowsSpecificNamed(raise(), NSException, @"Raised"); break;
    case 41: XCTAssertNil((raise(), @"x")); break;
    case 42: XCTSkipIf((raise(), YES), @"message"); break;
    case 43: XCTAssertThrows([self skipped]); break;
    case 44: XCTAssertEqualObjects(nothing, @"right", @"message"); break;
    case 45: XCTAssertEqualObjects((raise(), @"left"), @"right"); break;
    case 46: XCTAssertEqualWithAccuracy((raise(), 1.0), 2.0, 0.5); break;
#ifdef __cplusplus  // compiled as Objective-C++ too: what a C++ exception makes of them
    case 47: XCTAssertTrue((throw 1, YES)); break;
    case 48: XCTAssertEqual((throw 1, four), five); break;
    case 49: XCTAssertThrowsSpecific((throw 1, 0), NSException); break;
    case 50: XCTAssertThrowsSpecificNamed((throw 1, 0), NSException, @"Wanted"); break;
    case 51: XCTAssertNoThrow((throw 1, 0)); break;
    case 52: XCTAssertNoThrowSpecific((throw 1, 0), NSException); break;
    case 53: XCTAssertNoThrowSpecificNamed((throw 1, 0), NSException, @"Wanted"); break;
    case 54: XCTSkipIf((throw 1, YES)); break;
    case 55: XCTAssertNil((throw 1, nothing)); break;
#endif
  }
}
@end
