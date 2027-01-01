#import <XCTest/XCTest.h>
#include "apx.h"

@interface XCTestRun ()
@property(nonatomic, readonly) NSArray<XCTIssue *> *_apxIssues;
@property(nonatomic, copy) NSString *_apxSkip;
- (void)_apxReport:(NSString *)cls name:(NSString *)name;  // begins what results.c has of it
- (void)_apxReported:(BOOL)keep;
@end
@interface XCTestCase ()
- (void)_apxStop;  // the test ends here, or as soon as it can
@end
void ApxXCTAwaits(BOOL begins);  // between these an async function of the test runs, or an observer

NSString *ApxTestMethod(SEL selector);
void ApxTestEvent(SEL event, id value);
// Exception types referenced by the compiled assertion macros (EVIDENCE.md).
__attribute__((objc_exception))
@interface _XCTSkipFailureException : NSException
@end
__attribute__((objc_exception))
@interface _XCTestCaseInterruptionException : NSException
@end
_Noreturn void ApxXCTSkipHere(NSString *message);
@interface XCTestExpectation ()
- (unsigned long long)_apxOrder;
- (void)_apxLook;  // whoever waits calls it again and again
@end
@interface XCTAttachment ()
@property(nonatomic, readonly) NSData *_apxData;
@end

// ---- UI tests (DESIGN.md) ----
#define APX_INIT __attribute__((objc_method_family(init)))
BOOL ApxUITesting(void);                      // this process runs UI tests of an app in another one
void ApxUIPass(NSTimeInterval seconds);       // lets that much time go by, with the main loop running
void ApxUIFail(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);  // and ends the test, whatever continueAfterFailure says: as observed
void ApxUIUnsupported(NSString *name);        // something of XCUITest that is not implemented: a gap, and the end of the test's success
void ApxUITestBegins(XCTestCase *test);
void ApxUITestEnds(XCTestCase *test);         // records what went wrong without anybody having asked: a gap, an app that crashed
id<NSObject> ApxUIAddMonitor(NSString *description, BOOL (^handler)(XCUIElement *));
void ApxUIRemoveMonitor(id<NSObject> monitor);
void ApxUIAttachments(XCTestCase *test, NSArray<XCTAttachment *> *kept);

// What an element was when somebody looked.
@interface ApxUINode : NSObject <XCUIElementSnapshot> {
 @public
  NSInteger number;
  BOOL typing, behind, keyboardFocus;  // behind: something presented is over it
  BOOL accessibilityElement, clipsChildren, syntheticKeyboard;
  double position;  // of a slider, 0 to 1; of anything else -1
}
@property(nonatomic, copy) NSArray<ApxUINode *> *children;
@property(nonatomic) XCUIElementType elementType;
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *label;
@property(nonatomic, copy) NSString *placeholderValue;
@property(nonatomic) id value;
@property(nonatomic) CGRect frame;
@property(nonatomic, getter=isEnabled) BOOL enabled;
@property(nonatomic, getter=isSelected) BOOL selected;
- (BOOL)_apxIsCalled:(NSString *)name;  // by one of its identifying properties
@end
ApxUINode *ApxUITree(BOOL system);  // now; nil when that app does not run, which is no failure yet: whoever asks says what it means
NSString *ApxUITypeName(XCUIElementType type);

// ---- The app under test (Application.m) ----
BOOL ApxUIRunning(void);
NSUInteger ApxUILaunchGeneration(void);
NSString *ApxUITargetName(void);
NSString *ApxUIWhyNot(void);                                     // how the app ended
NSString *ApxUIAsk(NSString *command);                           // one command of the control channel; "error: ..." when there is no answer
BOOL ApxUIDo(NSString *what, NSString *command);                 // the same, and a failure of the test unless it says ok
void ApxUISettle(void);                                          // until the app is quiet, or a while
void ApxUIInterruptions(XCUIElement *target);                    // before an event: brings the app to the front, and hands an alert that is in the way to the monitors
@interface XCUIElement ()
- (instancetype)_apxInitWithQuery:(XCUIElementQuery *)query index:(NSInteger)index APX_INIT;  // -1: the only one, -2: the first
@property(nonatomic) ApxUINode *_apxBound;                        // what it has to be still, or nil
- (XCUIApplication *)_apxApplication;
- (NSArray<ApxUINode *> *)_apxIn:(ApxUINode *)tree;               // none, one, or several where only one was asked for
- (ApxUINode *)_apxNode:(NSString *)purpose;                      // looks a few times; fails the test when it is not there
- (NSString *)_apxName;
@end
@interface XCUIElementQuery ()
- (instancetype)_apxInitWithBase:(XCUIElement *)base type:(XCUIElementType)type children:(BOOL)children APX_INIT;
- (NSArray<ApxUINode *> *)_apxIn:(ApxUINode *)tree;
- (XCUIApplication *)_apxApplication;
- (NSString *)_apxWords;
- (NSString *)_apxStep;
- (NSString *)_apxMissing:(ApxUINode *)tree;                      // why it found none, in words
@end
@interface XCUIApplication ()
@property(nonatomic, readonly) BOOL _apxIsSystem;
@property(nonatomic, readonly) BOOL _apxIsCurrent;  // this proxy owns the channel, or shows its system alerts
@property(nonatomic, readonly) NSString *_apxTargetName;
@end
@interface XCUICoordinate ()
- (instancetype)_apxInitWithElement:(XCUIElement *)element normalized:(CGVector)normalized offset:(CGVector)offset APX_INIT;
@end
@interface XCUIScreenshot ()
- (instancetype)_apxInitWithImage:(UIImage *)image data:(NSData *)png APX_INIT;
@end
@interface XCUIScreen ()
- (instancetype)_apxInit APX_INIT;
@end
