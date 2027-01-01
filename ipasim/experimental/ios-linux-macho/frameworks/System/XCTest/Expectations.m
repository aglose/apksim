#import "XCTestPrivate.h"

NSErrorDomain const XCTestErrorDomain = @"com.apple.XCTestErrorDomain";

@implementation XCTestExpectation {
  NSUInteger _fulfilled;
  unsigned long long _order;
}
- (instancetype)init { return [self initWithDescription:@"expectation"]; }
- (instancetype)initWithDescription:(NSString *)description {
  if ((self = [super init])) {
    _expectationDescription = [description copy];
    _expectedFulfillmentCount = 1;
  }
  return self;
}
- (NSString *)description { return self.expectationDescription; }
- (void)fulfill {
  static unsigned long long sequence;
  BOOL excess;
  @synchronized(XCTestExpectation.class) {
    if (++_fulfilled == _expectedFulfillmentCount) _order = ++sequence;
    excess = _fulfilled > _expectedFulfillmentCount && _assertForOverFulfill;
  }
  if (excess) XCTFail(@"Expectation fulfilled too many times: %@", self.expectationDescription);
}
- (unsigned long long)_apxOrder { return _order; }
- (void)_apxLook {}
@end

@implementation XCTNSPredicateExpectation {
  double _next;
}
- (instancetype)initWithPredicate:(NSPredicate *)predicate object:(id)object {
  if ((self = [super initWithDescription:[NSString stringWithFormat:@"Expect predicate `%@` for object %@", predicate, object]])) {
    _predicate = [predicate copy];
    _object = object;
  }
  return self;
}
- (void)_apxLook {
  double now = NSProcessInfo.processInfo.systemUptime;
  if (now < _next || [self _apxOrder]) return;
  if ([_predicate evaluateWithObject:_object] && (!_handler || _handler())) [self fulfill];
  _next = NSProcessInfo.processInfo.systemUptime + 0.1;
}
@end

// A nested waiter may outlive its caller's timeout. It must return first so the outer one can finish.
typedef struct Wait {
  double end;
  struct Wait *outer;
} Wait;
static __thread Wait *active;

@implementation XCTWaiter
+ (XCTWaiterResult)waitForExpectations:(NSArray *)all timeout:(NSTimeInterval)seconds {
  return [self waitForExpectations:all timeout:seconds enforceOrder:NO];
}
+ (XCTWaiterResult)waitForExpectations:(NSArray *)all timeout:(NSTimeInterval)seconds enforceOrder:(BOOL)order {
  return [[self new] waitForExpectations:all timeout:seconds enforceOrder:order];
}
- (XCTWaiterResult)waitForExpectations:(NSArray *)all timeout:(NSTimeInterval)seconds {
  return [self waitForExpectations:all timeout:seconds enforceOrder:NO];
}
- (XCTWaiterResult)waitForExpectations:(NSArray *)all timeout:(NSTimeInterval)seconds enforceOrder:(BOOL)order {
  NSProcessInfo *clock = NSProcessInfo.processInfo;
  Wait wait = {clock.systemUptime + MAX(0, seconds), active};
  active = &wait;
  @try {
    for (;;) @autoreleasepool {
      BOOL pending = NO, inverted = NO;
      for (XCTestExpectation *e in all) [e _apxLook];  // not under the lock: it can take its time, and fail the test
      unsigned long long previous = 0;
      @synchronized(XCTestExpectation.class) {
        for (XCTestExpectation *e in all) {
          unsigned long long index = [e _apxOrder];
          if (e.isInverted) {
            if (index) return XCTWaiterResultInvertedFulfillment;
            inverted = YES;
          } else if (!index) pending = YES;
          else if (order && (pending || index < previous)) return XCTWaiterResultIncorrectOrder;
          else previous = index;
        }
      }
      if (!pending && !inverted) return XCTWaiterResultCompleted;
      double now = clock.systemUptime;
      for (Wait *outer = wait.outer; outer; outer = outer->outer) if (now >= outer->end) return XCTWaiterResultInterrupted;
      if (now >= wait.end) return pending ? XCTWaiterResultTimedOut : XCTWaiterResultCompleted;
      // The main loop services UIKit, timers and the main dispatch queue. A worker may have no sources.
      double slice = MIN(0.005, wait.end - now);
      if (![NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:slice]])
        [NSThread sleepForTimeInterval:slice];
    }
  } @finally { active = wait.outer; }
}
@end
