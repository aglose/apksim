#import <XCTest/XCTest.h>
#import <dispatch/dispatch.h>
#include <stdio.h>
#include <stdlib.h>

// Exiting successfully before discovery must not turn the test command green.
__attribute__((constructor)) static void earlyExit(void) {
  if (getenv("CHECK_XCTEST_EARLY_EXIT")) exit(0);
}

static BOOL ready;
@interface ObjCTests : XCTestCase
@end
@implementation ObjCTests {
  int _phase;
}
+ (void)setUp { ready = YES; }
+ (void)tearDown { ready = NO; }
- (BOOL)setUpWithError:(NSError **)error { _phase = 1; return YES; }
- (void)setUp {
  XCTAssertTrue(ready);
  XCTAssertEqual(_phase, 1);
  __weak ObjCTests *weakTest = self;
  [self addTeardownBlock:^{ ObjCTests *test = weakTest; XCTAssertEqual(test->_phase, 2); test->_phase++; }];
  [self addTeardownBlock:^{ ObjCTests *test = weakTest; XCTAssertEqual(test->_phase, 1); test->_phase++; }];
}
- (void)tearDown { XCTAssertEqual(_phase, 3); _phase++; }
- (BOOL)tearDownWithError:(NSError **)error { XCTAssertEqual(_phase, 4); return YES; }
- (NSInteger)testNotVoid { return 42; }
- (void)testWithArgument:(id)arg { XCTFail(@"not a test"); }
- (void)testAssertions {
  int n = 0;
  XCTAssert(++n);
  XCTAssertEqual(n, 1);
  XCTAssertFalse(NO);
  XCTAssertNil(nil);
  XCTAssertNotNil(self.testRun.startDate);
  XCTAssertNotEqual(4, 5);
  XCTAssertEqualObjects(@"one", [@"o" stringByAppendingString:@"ne"]);
  XCTAssertNotEqualObjects(nil, @"other");
  XCTAssertEqualWithAccuracy(1.0, 1.002, 0.01);
  XCTAssertLessThan(2, 3);
  XCTAssertGreaterThan(7, 6);
  XCTAssertThrows([NSException raise:@"expected" format:@"sample exception"]);
  XCTAssertNoThrow([self name]);
  XCTAttachment *item = [XCTAttachment attachmentWithString:@"plain text"];
  item.name = @"attachment";
  [self addAttachment:item];
  __block int measured = 0;
  [self measureBlock:^{ measured++; }];
  XCTAssertEqual(measured, 10);
}
- (void)testWait {
  XCTestExpectation *twice = [self expectationWithDescription:@"twice"];
  twice.expectedFulfillmentCount = 2;
  dispatch_async(dispatch_get_main_queue(), ^{ [twice fulfill]; });
  [NSTimer scheduledTimerWithTimeInterval:0.005 repeats:NO block:^(NSTimer *timer) { [twice fulfill]; }];
  __block BOOL finished = NO;
  [self waitForExpectationsWithTimeout:2 handler:^(NSError *error) { finished = !error; }];
  XCTAssertTrue(finished);
  XCTestExpectation *silent = [self expectationWithDescription:@"silent"];
  silent.inverted = YES;
  [self waitForExpectations:@[silent] timeout:0.005];
  XCTestExpectation *a = [[XCTestExpectation alloc] initWithDescription:@"first"];
  XCTestExpectation *b = [[XCTestExpectation alloc] initWithDescription:@"second"];
  XCTAssertEqual([XCTWaiter waitForExpectations:@[a] timeout:0], XCTWaiterResultTimedOut);
  [b fulfill];
  [a fulfill];
  NSArray *both = @[a, b];
  XCTAssertEqual([XCTWaiter waitForExpectations:both timeout:0 enforceOrder:YES], XCTWaiterResultIncorrectOrder);
  XCTestExpectation *unexpected = [[XCTestExpectation alloc] initWithDescription:@"unexpected"];
  unexpected.inverted = YES;
  [unexpected fulfill];
  XCTAssertEqual([XCTWaiter waitForExpectations:@[unexpected] timeout:0], XCTWaiterResultInvertedFulfillment);
}
- (void)testSkip { XCTSkip(@"skipped <&>"); }
@end

// The CLI runs these as well. The checker expects status 1 and inspects every failure.
@interface FailureTests : XCTestCase
@end
@implementation FailureTests
- (void)testContinue {
  self.continueAfterFailure = YES;
  XCTFail(@"first %@ <&> \"quoted\" 'word'\n\001", @"café 🧪");
  XCTAssertFalse(YES, @"second %d", 2);
}
- (void)testStop {
  [self addTeardownBlock:^{ puts("cleanup after stop"); }];
  self.continueAfterFailure = NO;
  XCTFail(@"stop here");
  XCTFail(@"should never execute");
}
- (void)testWorkerBeforeWait {
  self.continueAfterFailure = NO;
  XCTestExpectation *done = [self expectationWithDescription:@"worker finished"];
  dispatch_semaphore_t sent = dispatch_semaphore_create(0);
  dispatch_async(dispatch_get_global_queue(0, 0), ^{
    XCTFail(@"worker failed");
    [done fulfill];
    dispatch_semaphore_signal(sent);
  });
  // Force the wait to complete without ever entering the main run loop.
  dispatch_semaphore_wait(sent, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
  [self waitForExpectations:@[done] timeout:0];
  XCTFail(@"should never execute");
}
- (void)testException { [NSException raise:@"Unexpected" format:@"test exception"]; }
- (void)testTimeout {
  [self expectationWithDescription:@"missing event"];
  [self waitForExpectationsWithTimeout:0.005 handler:nil];
}
@end

@interface TestObserver : NSObject <XCTestObservation>
@property NSInteger started, finished, skipped;
@property BOOL valid;
@end
@implementation TestObserver
- (void)testCaseWillStart:(XCTestCase *)test { self.started++; }
- (void)testCaseDidFinish:(XCTestCase *)test {
  self.finished++;
  self.skipped += test.testRun.skipCount;
  self.valid &= test.testRun.stopDate != nil && test.testRun.test == test && test.testRun.executionCount == 1;
}
- (void)testSuiteDidFinish:(XCTestSuite *)suite {
  XCTestSuiteRun *run = (XCTestSuiteRun *)suite.testRun;
  self.valid &= run.testRuns.count == suite.tests.count && run.executionCount == suite.testCaseCount && run.hasSucceeded;
}
@end

int main(void) {
  @autoreleasepool {
    TestObserver *observer = [TestObserver new];
    observer.valid = YES;
    [XCTestObservationCenter.sharedTestObservationCenter addTestObserver:observer];
    int result = ApxRunXCTests("ObjCTests,SwiftTests", NULL, NULL);
    [XCTestObservationCenter.sharedTestObservationCenter removeTestObserver:observer];
    printf("observed %ld starts, %ld finishes, %ld skips\n", (long)observer.started, (long)observer.finished, (long)observer.skipped);
    return result || ready || !observer.valid || observer.started != 6 || observer.finished != 6 || observer.skipped != 2;
  }
}
