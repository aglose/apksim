#ifndef APX_XCTEST_H
#define APX_XCTEST_H
#import <Foundation/Foundation.h>
#import <XCUIAutomation/XCUIAutomation.h>

NS_ASSUME_NONNULL_BEGIN
@class XCTestRun, XCTestCase, XCTestSuite, XCTestExpectation, XCTIssue, XCTAttachment;

@interface XCTest : NSObject
@property(readonly, copy) NSString *name;
@property(readonly) NSUInteger testCaseCount;
@property(readonly, nullable) Class testRunClass;
@property(readonly, strong, nullable) XCTestRun *testRun;
- (void)runTest NS_SWIFT_NAME(run());
- (void)performTest:(XCTestRun *)run NS_SWIFT_NAME(perform(_:));
- (void)setUp;
- (void)setUpWithCompletionHandler:(void (^)(NSError *_Nullable))completion NS_SWIFT_ASYNC_NAME(setUp());
- (void)tearDownWithCompletionHandler:(void (^)(NSError *_Nullable))completion NS_SWIFT_ASYNC_NAME(tearDown());
- (void)tearDown;
- (BOOL)setUpWithError:(NSError **)error NS_SWIFT_NAME(setUpWithError());
- (BOOL)tearDownWithError:(NSError **)error NS_SWIFT_NAME(tearDownWithError());
@end

@interface XCTestRun : NSObject
+ (instancetype)testRunWithTest:(XCTest *)test;
- (instancetype)initWithTest:(XCTest *)test;
@property(readonly, strong) XCTest *test;
@property(readonly, strong, nullable) NSDate *startDate, *stopDate;
@property(readonly) NSTimeInterval totalDuration, testDuration;
@property(readonly) NSUInteger testCaseCount, executionCount, skipCount, failureCount, unexpectedExceptionCount, totalFailureCount;
@property(readonly) BOOL hasSucceeded, hasBeenSkipped;
- (void)start;
- (void)stop;
- (void)recordIssue:(XCTIssue *)issue NS_SWIFT_NAME(record(_:));
- (void)recordFailureWithDescription:(NSString *)description inFile:(nullable NSString *)file atLine:(NSInteger)line expected:(BOOL)expected;
@end

@interface XCTestCaseRun : XCTestRun
@end

@interface XCTestSuiteRun : XCTestRun
@property(readonly, copy) NSArray<XCTestRun *> *testRuns;
- (void)addTestRun:(XCTestRun *)run;
@end

typedef void (^XCWaitCompletionHandler)(NSError *_Nullable error);
FOUNDATION_EXPORT NSErrorDomain const XCTestErrorDomain;
typedef NS_ENUM(NSInteger, XCTestErrorCode) { XCTestErrorCodeTimeoutWhileWaiting, XCTestErrorCodeFailureWhileWaiting };

__attribute__((swift_attr("@objcMembers")))
@interface XCTestCase : XCTest
@property(class, readonly, strong) XCTestSuite *defaultTestSuite;
@property(class, readonly, copy) NSArray<NSInvocation *> *testInvocations;
+ (instancetype)testCaseWithInvocation:(nullable NSInvocation *)invocation;
+ (instancetype)testCaseWithSelector:(SEL)selector;
- (instancetype)initWithInvocation:(nullable NSInvocation *)invocation;
- (instancetype)initWithSelector:(SEL)selector;
@property(strong, nullable) NSInvocation *invocation;
- (void)invokeTest;
+ (void)setUp;
+ (void)tearDown;
- (void)addTeardownBlock:(void (^)(void))block NS_REFINED_FOR_SWIFT;
- (id<NSObject>)addUIInterruptionMonitorWithDescription:(NSString *)description handler:(BOOL (^)(XCUIElement *))handler
    NS_SWIFT_NAME(addUIInterruptionMonitor(withDescription:handler:));
- (void)removeUIInterruptionMonitor:(id<NSObject>)monitor;
- (XCTestExpectation *)expectationForPredicate:(NSPredicate *)predicate evaluatedWithObject:(nullable id)object handler:(nullable BOOL (^)(void))handler
    NS_SWIFT_NAME(expectation(for:evaluatedWith:handler:));
@property BOOL continueAfterFailure;
- (void)recordIssue:(XCTIssue *)issue NS_SWIFT_NAME(record(_:));
- (void)recordFailureWithDescription:(NSString *)description inFile:(nullable NSString *)file atLine:(NSInteger)line expected:(BOOL)expected;
- (XCTestExpectation *)expectationWithDescription:(NSString *)description NS_SWIFT_NAME(expectation(description:));
- (void)waitForExpectationsWithTimeout:(NSTimeInterval)timeout handler:(nullable XCWaitCompletionHandler)handler
    NS_SWIFT_NAME(waitForExpectations(timeout:handler:));
- (void)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)timeout NS_SWIFT_NAME(wait(for:timeout:));
- (void)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)timeout enforceOrder:(BOOL)order
    NS_SWIFT_NAME(wait(for:timeout:enforceOrder:));
- (void)addAttachment:(XCTAttachment *)attachment NS_SWIFT_NAME(add(_:));
- (void)measureBlock:(void (NS_NOESCAPE ^)(void))block NS_SWIFT_NAME(measure(_:));
@end

@interface XCTestSuite : XCTest
@property(class, readonly, strong) XCTestSuite *defaultTestSuite;
+ (instancetype)testSuiteForTestCaseWithName:(NSString *)name;
+ (instancetype)testSuiteForTestCaseClass:(Class)testCaseClass;
+ (instancetype)testSuiteForBundlePath:(NSString *)path;
+ (instancetype)testSuiteWithName:(NSString *)name;
- (instancetype)initWithName:(NSString *)name;
- (void)addTest:(XCTest *)test;
@property(readonly, copy) NSArray<XCTest *> *tests;
@end

@interface XCTestExpectation : NSObject
- (instancetype)initWithDescription:(NSString *)description;
@property(copy) NSString *expectationDescription;
@property(getter=isInverted) BOOL inverted;
@property NSUInteger expectedFulfillmentCount;
@property BOOL assertForOverFulfill;
- (void)fulfill;
@end

typedef BOOL (^XCPredicateExpectationHandler)(void);
@interface XCTNSPredicateExpectation : XCTestExpectation
- (instancetype)initWithPredicate:(NSPredicate *)predicate object:(nullable id)object;
@property(copy, nullable) XCPredicateExpectationHandler handler;
@property(readonly, strong, nullable) id object;
@property(readonly, copy) NSPredicate *predicate;
@end

typedef NS_ENUM(NSInteger, XCTWaiterResult) {
  XCTWaiterResultCompleted = 1, XCTWaiterResultTimedOut, XCTWaiterResultIncorrectOrder,
  XCTWaiterResultInvertedFulfillment, XCTWaiterResultInterrupted
} NS_SWIFT_NAME(XCTWaiter.Result);
@interface XCTWaiter : NSObject
+ (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)timeout NS_SWIFT_NAME(wait(for:timeout:));
+ (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)timeout enforceOrder:(BOOL)order
    NS_SWIFT_NAME(wait(for:timeout:enforceOrder:));
- (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)timeout NS_SWIFT_NAME(wait(for:timeout:));
- (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)expectations timeout:(NSTimeInterval)timeout enforceOrder:(BOOL)order
    NS_SWIFT_NAME(wait(for:timeout:enforceOrder:));
@end

@interface XCTSourceCodeLocation : NSObject
- (instancetype)initWithFilePath:(NSString *)filePath lineNumber:(NSInteger)lineNumber;
- (instancetype)initWithFileURL:(NSURL *)fileURL lineNumber:(NSInteger)lineNumber;
@property(readonly, copy) NSURL *fileURL;
@property(readonly) NSInteger lineNumber;
@end
@interface XCTSourceCodeContext : NSObject
- (instancetype)initWithLocation:(nullable XCTSourceCodeLocation *)location;
@property(readonly, strong, nullable) XCTSourceCodeLocation *location;
@end

typedef NS_ENUM(NSInteger, XCTIssueType) {
  XCTIssueTypeAssertionFailure = 0, XCTIssueTypePerformanceRegression = 3, XCTIssueTypeSystem = 4,
  XCTIssueTypeThrownError = 1, XCTIssueTypeUncaughtException = 2, XCTIssueTypeUnmatchedExpectedFailure = 5
};
@interface XCTIssue : NSObject
- (instancetype)initWithType:(XCTIssueType)type compactDescription:(NSString *)description;
- (instancetype)initWithType:(XCTIssueType)type compactDescription:(NSString *)description
         detailedDescription:(nullable NSString *)details sourceCodeContext:(XCTSourceCodeContext *)context
             associatedError:(nullable NSError *)error attachments:(NSArray<XCTAttachment *> *)attachments;
@property(readonly) XCTIssueType type;
@property(readonly, copy) NSString *compactDescription;
@property(readonly, copy, nullable) NSString *detailedDescription;
@property(readonly, strong) XCTSourceCodeContext *sourceCodeContext;
@property(readonly, strong, nullable) NSError *associatedError;
@property(readonly, copy) NSArray<XCTAttachment *> *attachments;
@end

@protocol XCTActivity <NSObject>
@property(readonly, copy) NSString *name;
- (void)addAttachment:(XCTAttachment *)attachment NS_SWIFT_NAME(add(_:));
@end
@interface XCTContext : NSObject
+ (void)runActivityNamed:(NSString *)name block:(void (NS_NOESCAPE ^)(id<XCTActivity>))block NS_REFINED_FOR_SWIFT;
@end

typedef NS_ENUM(NSInteger, XCTAttachmentLifetime) {
  XCTAttachmentLifetimeDeleteOnSuccess = 1, XCTAttachmentLifetimeKeepAlways = 0
} NS_SWIFT_NAME(XCTAttachment.Lifetime);
typedef NS_ENUM(NSInteger, XCTImageQuality) {
  XCTImageQualityLow = 2, XCTImageQualityMedium = 1, XCTImageQualityOriginal = 0
} NS_SWIFT_NAME(XCTAttachment.ImageQuality);
@interface XCTAttachment : NSObject
+ (instancetype)attachmentWithImage:(UIImage *)image;
+ (instancetype)attachmentWithImage:(UIImage *)image quality:(XCTImageQuality)quality;
+ (instancetype)attachmentWithScreenshot:(XCUIScreenshot *)screenshot;
+ (instancetype)attachmentWithScreenshot:(XCUIScreenshot *)screenshot quality:(XCTImageQuality)quality;
+ (instancetype)attachmentWithData:(NSData *)data uniformTypeIdentifier:(NSString *)identifier;
+ (instancetype)attachmentWithString:(NSString *)string;
@property(copy, nullable) NSString *name;
@property XCTAttachmentLifetime lifetime;
@property(readonly, copy) NSString *uniformTypeIdentifier;
@end

@protocol XCTestObservation <NSObject>
@optional
- (void)testBundleWillStart:(NSBundle *)testBundle;
- (void)testBundleDidFinish:(NSBundle *)testBundle;
- (void)testSuiteWillStart:(XCTestSuite *)suite;
- (void)testSuiteDidFinish:(XCTestSuite *)suite;
- (void)testCaseWillStart:(XCTestCase *)testCase;
- (void)testCaseDidFinish:(XCTestCase *)testCase;
- (void)testCase:(XCTestCase *)testCase didRecordIssue:(XCTIssue *)issue;
- (void)testSuite:(XCTestSuite *)suite didRecordIssue:(XCTIssue *)issue;
- (void)testCase:(XCTestCase *)testCase didFailWithDescription:(NSString *)description inFile:(nullable NSString *)file atLine:(NSInteger)line;
- (void)testSuite:(XCTestSuite *)suite didFailWithDescription:(NSString *)description inFile:(nullable NSString *)file atLine:(NSInteger)line;
@end
@interface XCTestObservationCenter : NSObject
@property(class, readonly, strong) XCTestObservationCenter *sharedTestObservationCenter NS_SWIFT_NAME(shared);
- (void)addTestObserver:(id<XCTestObservation>)observer;
- (void)removeTestObserver:(id<XCTestObservation>)observer;
@end

FOUNDATION_EXPORT void ApxXCTThrown(NSError *error);
FOUNDATION_EXPORT int ApxRunXCTests(const char *_Nullable only_filter, const char *_Nullable skip_filter, const char *_Nullable junit_path);
FOUNDATION_EXPORT XCTestCase *_Nullable _XCTCurrentTestCase(void);
FOUNDATION_EXPORT void ApxXCTFailureHandler(XCTestCase *_Nullable test, BOOL expected, NSString *_Nullable file, NSUInteger line,
                                            NSString *condition, NSString *_Nullable format, ...);
FOUNDATION_EXPORT void ApxXCTFail(NSString *message, NSString *file, NSUInteger line);
FOUNDATION_EXPORT void _XCTSkip(NSString *_Nullable format, ...) __attribute__((noreturn));

#define APX_XCT_FAIL(what, ...) ApxXCTFailureHandler(_XCTCurrentTestCase(), YES, @__FILE__, __LINE__, what, ##__VA_ARGS__, nil)
#define APX_XCT_CHECK(ok, what, ...) do { if (!(ok)) APX_XCT_FAIL(what, ##__VA_ARGS__); } while (0)
#define XCTFail(...) APX_XCT_FAIL(@"failed", ##__VA_ARGS__)
#define XCTAssert(e, ...) APX_XCT_CHECK((e), @"XCTAssert failed: " #e, ##__VA_ARGS__)
#define XCTAssertTrue(e, ...) APX_XCT_CHECK((e), @"XCTAssertTrue failed: " #e, ##__VA_ARGS__)
#define XCTAssertFalse(e, ...) APX_XCT_CHECK(!(e), @"XCTAssertFalse failed: " #e, ##__VA_ARGS__)
#define XCTAssertNil(e, ...) APX_XCT_CHECK(!(e), @"XCTAssertNil failed: " #e, ##__VA_ARGS__)
#define XCTAssertNotNil(e, ...) APX_XCT_CHECK((e), @"XCTAssertNotNil failed: " #e, ##__VA_ARGS__)
#define APX_XCT_COMPARE(a, op, b, ...) APX_XCT_CHECK((a) op (b), @"XCTAssert failed: " #a " " #op " " #b, ##__VA_ARGS__)
#define XCTAssertEqual(a, b, ...) APX_XCT_COMPARE(a, ==, b, ##__VA_ARGS__)
#define XCTAssertNotEqual(a, b, ...) APX_XCT_COMPARE(a, !=, b, ##__VA_ARGS__)
#define XCTAssertGreaterThan(a, b, ...) APX_XCT_COMPARE(a, >, b, ##__VA_ARGS__)
#define XCTAssertGreaterThanOrEqual(a, b, ...) APX_XCT_COMPARE(a, >=, b, ##__VA_ARGS__)
#define XCTAssertLessThan(a, b, ...) APX_XCT_COMPARE(a, <, b, ##__VA_ARGS__)
#define XCTAssertLessThanOrEqual(a, b, ...) APX_XCT_COMPARE(a, <=, b, ##__VA_ARGS__)
#define APX_XCT_OBJECTS(a, b, equal, ...) do { id apx_a = (a), apx_b = (b); \
  APX_XCT_CHECK((apx_a == apx_b || [apx_a isEqual:apx_b]) == (equal), @"Object comparison failed: " #a ", " #b, ##__VA_ARGS__); } while (0)
#define XCTAssertEqualObjects(a, b, ...) APX_XCT_OBJECTS(a, b, YES, ##__VA_ARGS__)
#define XCTAssertNotEqualObjects(a, b, ...) APX_XCT_OBJECTS(a, b, NO, ##__VA_ARGS__)
#define XCTAssertEqualWithAccuracy(a, b, by, ...) do { double apx_a = (a), apx_b = (b), apx_d = (by); \
  APX_XCT_CHECK(apx_a == apx_b || __builtin_fabs(apx_a - apx_b) <= apx_d, @"Accuracy comparison failed: " #a ", " #b, ##__VA_ARGS__); } while (0)
#define APX_XCT_THROWS(e, expected, ...) do { BOOL apx_threw = NO; \
  @try { (void)(e); } @catch (NSException *apx_exception) { apx_threw = YES; } \
  APX_XCT_CHECK(apx_threw == (expected), @"Exception check failed: " #e, ##__VA_ARGS__); } while (0)
#define XCTAssertThrows(e, ...) APX_XCT_THROWS(e, YES, ##__VA_ARGS__)
#define XCTAssertNoThrow(e, ...) APX_XCT_THROWS(e, NO, ##__VA_ARGS__)
#define XCTSkip(...) _XCTSkip(__VA_ARGS__ __VA_OPT__(,) nil)
#define XCTSkipIf(e, ...) do { if (e) XCTSkip(__VA_ARGS__); } while (0)
#define XCTSkipUnless(e, ...) XCTSkipIf(!(e), ##__VA_ARGS__)
NS_ASSUME_NONNULL_END
#endif
