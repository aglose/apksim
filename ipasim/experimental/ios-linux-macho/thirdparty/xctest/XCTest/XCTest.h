// As much of XCTest as the test suites of the libraries need, run by XCTest.m in the app itself.
#ifndef XCTEST_H
#define XCTEST_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

typedef void (^XCWaitCompletionHandler)(NSError *_Nullable error);
FOUNDATION_EXPORT NSErrorDomain const XCTestErrorDomain;
typedef NS_ENUM(NSInteger, XCTestErrorCode) { XCTestErrorCodeTimeoutWhileWaiting, XCTestErrorCodeFailureWhileWaiting };

@interface XCTestExpectation : NSObject
- (instancetype)initWithDescription:(NSString *)description;
@property(copy) NSString *expectationDescription;
@property(getter=isInverted) BOOL inverted;
@property(nonatomic) NSUInteger expectedFulfillmentCount;
@property(nonatomic) BOOL assertForOverFulfill;
- (void)fulfill;
@end

typedef BOOL (^XCNotificationExpectationHandler)(NSNotification *notification);
typedef BOOL (^XCPredicateExpectationHandler)(void);
typedef BOOL (^XCKeyValueObservingExpectationHandler)(id observedObject, NSDictionary *change);
typedef XCNotificationExpectationHandler XCTNSNotificationExpectationHandler;
typedef XCPredicateExpectationHandler XCTNSPredicateExpectationHandler;
typedef XCKeyValueObservingExpectationHandler XCTKVOExpectationHandler;

@interface XCTNSNotificationExpectation : XCTestExpectation
- (instancetype)initWithName:(NSNotificationName)name object:(nullable id)object notificationCenter:(NSNotificationCenter *)center;
- (instancetype)initWithName:(NSNotificationName)name object:(nullable id)object;
- (instancetype)initWithName:(NSNotificationName)name;
@property(copy, nullable) XCTNSNotificationExpectationHandler handler;
@end
@interface XCTNSPredicateExpectation : XCTestExpectation
- (instancetype)initWithPredicate:(NSPredicate *)predicate object:(nullable id)object;
@property(copy, nullable) XCTNSPredicateExpectationHandler handler;
@end
@interface XCTKVOExpectation : XCTestExpectation
- (instancetype)initWithKeyPath:(NSString *)keyPath object:(id)object expectedValue:(nullable id)value options:(NSKeyValueObservingOptions)options;
- (instancetype)initWithKeyPath:(NSString *)keyPath object:(id)object expectedValue:(nullable id)value;
- (instancetype)initWithKeyPath:(NSString *)keyPath object:(id)object;
@property(copy, nullable) XCTKVOExpectationHandler handler;
@end

typedef NS_ENUM(NSInteger, XCTWaiterResult) {
  XCTWaiterResultCompleted = 1, XCTWaiterResultTimedOut, XCTWaiterResultIncorrectOrder, XCTWaiterResultInvertedFulfillment, XCTWaiterResultInterrupted,
};
@interface XCTWaiter : NSObject
- (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)seconds;
- (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)seconds enforceOrder:(BOOL)order;
+ (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)seconds;
+ (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)seconds enforceOrder:(BOOL)order;
@end

@interface XCTest : NSObject
@property(readonly) NSString *name;
- (void)setUp;
- (void)tearDown;
- (BOOL)setUpWithError:(NSError **)error;
- (BOOL)tearDownWithError:(NSError **)error;
@end

@interface XCTestCase : XCTest
+ (void)setUp;
+ (void)tearDown;
@property(nullable, readonly) NSInvocation *invocation;
@property BOOL continueAfterFailure;
- (void)addTeardownBlock:(void (^)(void))block;
- (void)measureBlock:(void (NS_NOESCAPE ^)(void))block;
- (void)measureMetrics:(NSArray<NSString *> *)metrics automaticallyStartMeasuring:(BOOL)start forBlock:(void (NS_NOESCAPE ^)(void))block;
+ (NSArray<NSString *> *)defaultPerformanceMetrics;
- (void)startMeasuring;
- (void)stopMeasuring;

- (XCTestExpectation *)expectationWithDescription:(NSString *)description;
- (XCTestExpectation *)expectationForNotification:(NSNotificationName)name object:(nullable id)object handler:(nullable XCNotificationExpectationHandler)handler;
- (XCTestExpectation *)expectationForNotification:(NSNotificationName)name object:(nullable id)object notificationCenter:(NSNotificationCenter *)center
                                          handler:(nullable XCNotificationExpectationHandler)handler;
- (XCTestExpectation *)expectationForPredicate:(NSPredicate *)predicate evaluatedWithObject:(nullable id)object
                                       handler:(nullable XCPredicateExpectationHandler)handler;
- (XCTestExpectation *)keyValueObservingExpectationForObject:(id)object keyPath:(NSString *)keyPath expectedValue:(nullable id)value;
- (XCTestExpectation *)keyValueObservingExpectationForObject:(id)object keyPath:(NSString *)keyPath
                                                     handler:(nullable XCKeyValueObservingExpectationHandler)handler;
- (void)waitForExpectationsWithTimeout:(NSTimeInterval)seconds handler:(nullable XCWaitCompletionHandler)handler;
- (void)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations;
- (void)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)seconds;
- (void)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)seconds enforceOrder:(BOOL)order;
@end
FOUNDATION_EXPORT NSString *const XCTPerformanceMetric_WallClockTime;

FOUNDATION_EXPORT void xct_fail(const char *file, int line, NSString *what, NSString *_Nullable format, ...) NS_FORMAT_FUNCTION(4, 5);
FOUNDATION_EXPORT NSString *xct_text(const void *value, const char *type);
FOUNDATION_EXPORT NSString *_Nullable xct_thrown(NSException *_Nullable e);

#define XCT_FAIL(what, ...) xct_fail(__FILE__, __LINE__, what, @"" __VA_ARGS__)
#define XCT_TEXT(v) xct_text(&v, @encode(__typeof__(v)))
#define XCT_TRY(name, ...) \
  @try { __VA_ARGS__ } @catch (NSException *xct_e) { XCT_FAIL(([NSString stringWithFormat:@"%s threw %@", name, xct_thrown(xct_e)])); }

#define XCTFail(...) XCT_FAIL(@"failed", __VA_ARGS__)
#define XCTAssertTrue(e, ...) \
  ({ XCT_TRY("XCTAssertTrue", if (!(e)) XCT_FAIL(@"((" #e ") is true) failed", __VA_ARGS__);) })
#define XCTAssert(e, ...) XCTAssertTrue(e, __VA_ARGS__)
#define XCTAssertFalse(e, ...) \
  ({ XCT_TRY("XCTAssertFalse", if (e) XCT_FAIL(@"((" #e ") is false) failed", __VA_ARGS__);) })
#define XCTAssertNil(e, ...) \
  ({ XCT_TRY("XCTAssertNil", id xct_a = (e); if (xct_a) XCT_FAIL(([NSString stringWithFormat:@"((%s) == nil) failed: \"%@\"", #e, xct_a]), __VA_ARGS__);) })
#define XCTAssertNotNil(e, ...) \
  ({ XCT_TRY("XCTAssertNotNil", if (!(e)) XCT_FAIL(@"((" #e ") != nil) failed", __VA_ARGS__);) })
#define XCT_COMPARE(a, op, b, ...) \
  ({ XCT_TRY("XCTAssert " #op, __typeof__(a) xct_a = (a); __typeof__(b) xct_b = (b); \
             if (!(xct_a op xct_b)) XCT_FAIL(([NSString stringWithFormat:@"((%s) %s (%s)) failed: (\"%@\") and (\"%@\")", #a, #op, #b, XCT_TEXT(xct_a), XCT_TEXT(xct_b)]), __VA_ARGS__);) })
#define XCTAssertEqual(a, b, ...) XCT_COMPARE(a, ==, b, __VA_ARGS__)
#define XCTAssertNotEqual(a, b, ...) XCT_COMPARE(a, !=, b, __VA_ARGS__)
#define XCTAssertGreaterThan(a, b, ...) XCT_COMPARE(a, >, b, __VA_ARGS__)
#define XCTAssertGreaterThanOrEqual(a, b, ...) XCT_COMPARE(a, >=, b, __VA_ARGS__)
#define XCTAssertLessThan(a, b, ...) XCT_COMPARE(a, <, b, __VA_ARGS__)
#define XCTAssertLessThanOrEqual(a, b, ...) XCT_COMPARE(a, <=, b, __VA_ARGS__)
#define XCTAssertIdentical(a, b, ...) XCT_COMPARE(a, ==, b, __VA_ARGS__)
#define XCTAssertNotIdentical(a, b, ...) XCT_COMPARE(a, !=, b, __VA_ARGS__)
#define XCTAssertEqualObjects(a, b, ...) \
  ({ XCT_TRY("XCTAssertEqualObjects", id xct_a = (a), xct_b = (b); \
             if (xct_a != xct_b && ![xct_a isEqual:xct_b]) XCT_FAIL(([NSString stringWithFormat:@"((%s) equal to (%s)) failed: (\"%@\") is not equal to (\"%@\")", #a, #b, xct_a, xct_b]), __VA_ARGS__);) })
#define XCTAssertNotEqualObjects(a, b, ...) \
  ({ XCT_TRY("XCTAssertNotEqualObjects", id xct_a = (a), xct_b = (b); \
             if (xct_a == xct_b || [xct_a isEqual:xct_b]) XCT_FAIL(([NSString stringWithFormat:@"((%s) not equal to (%s)) failed: both \"%@\"", #a, #b, xct_a]), __VA_ARGS__);) })
#define XCTAssertEqualWithAccuracy(a, b, by, ...) \
  ({ XCT_TRY("XCTAssertEqualWithAccuracy", double xct_a = (a), xct_b = (b), xct_by = (by); \
             if (!(xct_a - xct_b <= xct_by && xct_b - xct_a <= xct_by)) XCT_FAIL(([NSString stringWithFormat:@"((%s) equal to (%s) +/- (%s)) failed: %.17g and %.17g", #a, #b, #by, xct_a, xct_b]), __VA_ARGS__);) })
#define XCT_THROWS(e, ok, text, ...) \
  ({ NSException *xct_e = nil; \
     @try { (void)(e); } @catch (NSException *caught) { xct_e = caught; } \
     if (!(ok)) XCT_FAIL(([NSString stringWithFormat:@"(%s %s) failed: %@", #e, text, xct_thrown(xct_e)]), __VA_ARGS__); })
#define XCTAssertThrows(e, ...) XCT_THROWS(e, xct_e, "throws", __VA_ARGS__)
#define XCTAssertThrowsSpecific(e, kind, ...) XCT_THROWS(e, [xct_e isKindOfClass:[kind class]], "throws a " #kind, __VA_ARGS__)
#define XCTAssertThrowsSpecificNamed(e, kind, text, ...) \
  XCT_THROWS(e, [xct_e isKindOfClass:[kind class]] && [xct_e.name isEqualToString:(text)], "throws a named " #kind, __VA_ARGS__)
#define XCTAssertNoThrow(e, ...) XCT_THROWS(e, !xct_e, "does not throw", __VA_ARGS__)
#define XCTUnwrap(e, ...) \
  ({ __typeof__(e) xct_v = (e); \
     if (!xct_v) { XCT_FAIL(@"(" #e ") is nil", __VA_ARGS__); xct_stop(@"XCTUnwrap", NO); } \
     xct_v; })
FOUNDATION_EXPORT void xct_stop(NSString *why, BOOL skipped);
#define XCTSkip(...) xct_stop([NSString stringWithFormat:@"" __VA_ARGS__], YES)
#define XCTSkipIf(e, ...) ({ if (e) XCTSkip(__VA_ARGS__); })
#define XCTSkipUnless(e, ...) ({ if (!(e)) XCTSkip(__VA_ARGS__); })

NS_ASSUME_NONNULL_END
#endif
