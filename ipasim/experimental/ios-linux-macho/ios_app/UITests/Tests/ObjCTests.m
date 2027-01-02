#import <XCTest/XCTest.h>

// The same interface from Objective-C.
@interface ObjCTests : XCTestCase
@end

@implementation ObjCTests {
  XCUIApplication *_app;
}
- (void)setUp {
  self.continueAfterFailure = NO;
  _app = [[XCUIApplication alloc] init];
  _app.launchArguments = @[ @"--reset" ];
  [_app launch];
}
- (void)testAlert {
  [_app.buttons[@"Show Alert"] tap];
  XCUIElement *alert = _app.alerts.element;
  XCTAssertTrue([alert waitForExistenceWithTimeout:5]);
  XCTAssertEqual(alert.elementType, XCUIElementTypeAlert);
  [alert.buttons[@"Cancel"] tap];
  XCTAssertEqualObjects(_app.staticTexts[@"status"].label, @"Kept");
}
- (void)testSwipeAndCells {
  [_app.tabBars.buttons[@"Names"] tap];
  XCUIElement *first = _app.staticTexts[@"Name 0"];
  XCTAssertTrue(first.isHittable);
  [_app.tables.element swipeUpWithVelocity:XCUIGestureVelocityFast];
  XCTAssertFalse(first.exists && first.isHittable);
}
- (void)testFails {
  XCTAssertFalse(_app.staticTexts[@"status"].exists, @"It is there");
}
@end
