#import "XCTestPrivate.h"
#include "apx.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ---- Where a failure ends a test ----
// By an exception, which must not go through what called the test's code when that is an async function of Swift, a block of GCD or a timer: the
// process would end. All of these run from a run loop. So a failure in one of them, or on another thread, is remembered, and the test ends when the
// loop is over that the test itself has run, by waiting for something: as observed.
static _Atomic(BOOL) stopping;  // the test is to end where it can
static int loops;      // of the main thread, that run inside of this phase of the test
static int awaited;    // an async function of the test runs, or an observer of the tests, and goes on to its end
static int phases;     // of a test, that run now: only guarded() catches what stopHere() throws
static void stopHere(void) {
  if (!stopping || !NSThread.isMainThread || loops || awaited || !phases) return;
  stopping = NO;
  @throw [[_XCTestCaseInterruptionException alloc] initWithName:@"_XCTestCaseInterruptionException" reason:@"Interrupting test" userInfo:nil];
}
static void watchLoops(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    CFRunLoopObserverRef o = CFRunLoopObserverCreateWithHandler(NULL, kCFRunLoopEntry | kCFRunLoopExit, true, LONG_MAX, ^(CFRunLoopObserverRef observer, CFRunLoopActivity what) {
      if (what == kCFRunLoopEntry) loops++;
      else if (loops && !--loops) stopHere();
    });
    CFRunLoopAddObserver(CFRunLoopGetMain(), o, kCFRunLoopCommonModes);
    CFRelease(o);
  });
}
void ApxXCTAwaits(BOOL begins) { awaited += begins ? 1 : -1; }  // the overlay's, too
static XCTestRun *current;
static XCTestRun *activeRun(void) { @synchronized(XCTest.class) { return current; } }
static void setRun(XCTestRun *run) { @synchronized(XCTest.class) { current = run; } }
XCTestCase *_XCTCurrentTestCase(void) {
  XCTest *test = activeRun().test;
  return [test isKindOfClass:XCTestCase.class] ? (XCTestCase *)test : nil;
}
static BOOL astray;  // something failed where no test runs: in an observer of the bundle
void ApxXCTFailureHandler(XCTestCase *test, BOOL expected, NSString *file, NSUInteger line, NSString *condition, NSString *format, ...) {
  if (format.length) {
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    condition = [NSString stringWithFormat:@"%@ - %@", condition, message];
  }
  if (test) [test recordFailureWithDescription:condition inFile:file atLine:line expected:expected];
  else if (activeRun()) [activeRun() recordFailureWithDescription:condition inFile:file atLine:line expected:expected];
  else { astray = YES; printf("error: outside of the tests: %s\n", condition.UTF8String); }
}
void ApxXCTFail(NSString *message, NSString *file, NSUInteger line) {
  ApxXCTFailureHandler(_XCTCurrentTestCase(), YES, file, line, message, nil);
}
void _XCTSkip(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *message = format ? [[NSString alloc] initWithFormat:format arguments:args] : @"skipped";
  va_end(args);
  ApxXCTSkipHere(message);
}
_Noreturn void ApxXCTSkipHere(NSString *message) {
  @throw [[_XCTSkipFailureException alloc] initWithName:@"_XCTSkipFailureException" reason:message userInfo:nil];
}

// Exceptions stop just this phase. A failed setup or teardown block cannot prevent the remaining cleanup.
static BOOL guarded(XCTestRun *run, void (NS_NOESCAPE ^body)(void)) {
  watchLoops();
  stopping = NO;
  loops = 0;
  phases++;
  @try { body(); return YES; }
  @catch (NSException *e) {
    if ([e isKindOfClass:_XCTSkipFailureException.class]) run._apxSkip = e.reason ?: @"skipped";
    else if (![e isKindOfClass:_XCTestCaseInterruptionException.class])
      [run recordFailureWithDescription:[NSString stringWithFormat:@"%@: %@", e.name, e.reason] inFile:nil atLine:0 expected:NO];
  } @catch (id object) {
    [run recordFailureWithDescription:[NSString stringWithFormat:@"Unexpected exception: %@", object] inFile:nil atLine:0 expected:NO];
  } @finally { phases--; }
  return NO;
}

// Tells the observers. Observed: the code of one goes on after a failure, and when that ends the test, the test begins with its end: YES.
static BOOL tell(SEL event, id value) {
  stopping = NO;
  ApxXCTAwaits(YES);
  ApxTestEvent(event, value);
  ApxXCTAwaits(NO);
  BOOL over = stopping;
  stopping = NO;
  return over;
}

@implementation XCTest
- (NSString *)name { return NSStringFromClass(self.class); }
- (NSUInteger)testCaseCount { return 1; }
- (Class)testRunClass { return XCTestRun.class; }
- (void)runTest { [self performTest:[[self.testRunClass alloc] initWithTest:self]]; }
- (void)performTest:(XCTestRun *)run {
  _testRun = run;
  [run start];
  [run stop];
}
- (void)_apxBegin:(XCTestRun *)run {
  _testRun = run;
  setRun(run);
  [run start];
}
- (void)setUp {}
- (void)tearDown {}
- (void)setUpWithCompletionHandler:(void (^)(NSError *))completion { completion(nil); }
- (void)tearDownWithCompletionHandler:(void (^)(NSError *))completion { completion(nil); }
- (BOOL)setUpWithError:(NSError **)error { return YES; }
- (BOOL)tearDownWithError:(NSError **)error { return YES; }
@end

// Swift exposes a throwing method as a BOOL method with an NSError out parameter.
static NSString *const throwsSuffix = @"AndReturnError:";
static NSString *const asyncSuffix = @"WithCompletionHandler:";
NSString *ApxTestMethod(SEL selector) {
  if (!selector) return @"(no invocation)";
  NSString *name = NSStringFromSelector(selector);
  for (NSString *suffix in @[throwsSuffix, asyncSuffix])
    if ([name hasSuffix:suffix]) return [name substringToIndex:name.length - suffix.length];
  return name;
}
static BOOL isTest(Method method) {
  SEL sel = method_getName(method);
  if (strncmp(sel_getName(sel), "test", 4)) return NO;
  char type[8], arg[32];
  method_getReturnType(method, type, sizeof type);
  unsigned n = method_getNumberOfArguments(method);
  if (n == 2) return type[0] == 'v' && !strchr(sel_getName(sel), ':');
  if (n != 3) return NO;
  method_getArgumentType(method, 2, arg, sizeof arg);
  NSString *name = NSStringFromSelector(sel);
  if ([name hasSuffix:throwsSuffix]) return (type[0] == 'B' || type[0] == 'c') && !strncmp(arg, "^@", 2);
  return [name hasSuffix:asyncSuffix] && type[0] == 'v' && !strncmp(arg, "@?", 2);
}
static void thrown(XCTestRun *run, NSError *error) {
  if ([error.domain isEqual:@"ApxXCTSkip"]) run._apxSkip = error.localizedDescription;
  else if (![error.domain isEqual:@"ApxXCTUnwrap"])
    [run recordIssue:[[XCTIssue alloc] initWithType:XCTIssueTypeThrownError compactDescription:error.localizedDescription ?: @"Test returned an error"
        detailedDescription:nil sourceCodeContext:[XCTSourceCodeContext new] associatedError:error attachments:@[]]];
}
void ApxXCTThrown(NSError *error) { thrown(activeRun(), error); }

@implementation XCTestCase {
  NSMutableArray *_teardowns, *_attachments, *_waiting;
}
+ (XCTestSuite *)defaultTestSuite { return [XCTestSuite testSuiteForTestCaseClass:self]; }
+ (NSArray *)testInvocations {
  NSMutableSet *names = [NSMutableSet set];
  for (Class cls = self; cls && cls != XCTestCase.class; cls = class_getSuperclass(cls)) {
    unsigned count;
    Method *methods = class_copyMethodList(cls, &count);
    for (unsigned i = 0; i < count; i++) if (isTest(methods[i])) [names addObject:NSStringFromSelector(method_getName(methods[i]))];
    free(methods);
  }
  NSMutableArray *result = [NSMutableArray array];
  for (NSString *name in [names.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
    SEL sel = NSSelectorFromString(name);
    NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:[self instanceMethodSignatureForSelector:sel]];
    invocation.selector = sel;
    [result addObject:invocation];
  }
  return result;
}
+ (instancetype)testCaseWithInvocation:(NSInvocation *)invocation { return [[self alloc] initWithInvocation:invocation]; }
+ (instancetype)testCaseWithSelector:(SEL)selector { return [[self alloc] initWithSelector:selector]; }
- (instancetype)initWithSelector:(SEL)selector {
  NSInvocation *invocation = [NSInvocation invocationWithMethodSignature:[self.class instanceMethodSignatureForSelector:selector]];
  invocation.selector = selector;
  return [self initWithInvocation:invocation];
}
- (instancetype)init { return [self initWithInvocation:nil]; }
- (instancetype)initWithInvocation:(NSInvocation *)invocation {
  if ((self = [super init])) {
    _invocation = invocation;
    _continueAfterFailure = YES;
    _teardowns = [NSMutableArray array];
    _attachments = [NSMutableArray array];
    _waiting = [NSMutableArray array];
  }
  return self;
}
- (NSString *)name { return [NSString stringWithFormat:@"-[%@ %@]", NSStringFromClass(self.class), ApxTestMethod(_invocation.selector)]; }
- (Class)testRunClass { return XCTestCaseRun.class; }
+ (void)setUp {}
+ (void)tearDown {}
- (void)addTeardownBlock:(void (^)(void))block { [_teardowns addObject:[block copy]]; }
- (void)addAttachment:(XCTAttachment *)attachment { [_attachments addObject:attachment]; }
- (void)_apxStop {
  if (!self.testRun || activeRun() != self.testRun) return;
  stopping = YES;
  stopHere();
}
- (void)recordIssue:(XCTIssue *)issue {
  [self.testRun recordIssue:issue];
  if (!_continueAfterFailure) [self _apxStop];
}
- (void)recordFailureWithDescription:(NSString *)text inFile:(NSString *)file atLine:(NSInteger)line expected:(BOOL)expected {
  [self.testRun recordFailureWithDescription:text inFile:file atLine:line expected:expected];
  if (!_continueAfterFailure) [self _apxStop];
}
- (void)measureBlock:(void (NS_NOESCAPE ^)(void))block {
  double start = NSProcessInfo.processInfo.systemUptime;
  for (int i = 0; i < 10; i++) @autoreleasepool { block(); }
  printf("%s measured %.6f seconds on average\n", self.name.UTF8String, (NSProcessInfo.processInfo.systemUptime - start) / 10);
}
- (XCTestExpectation *)expectationWithDescription:(NSString *)description {
  XCTestExpectation *e = [[XCTestExpectation alloc] initWithDescription:description];
  e.assertForOverFulfill = YES;
  [_waiting addObject:e];
  return e;
}
- (void)waitForExpectationsWithTimeout:(NSTimeInterval)seconds handler:(XCWaitCompletionHandler)handler {
  if (!_waiting.count) { XCTFail(@"No expectations to wait for"); return; }
  [self _apxWait:[_waiting copy] timeout:seconds order:NO handler:handler];
}
- (void)waitForExpectations:(NSArray *)all timeout:(NSTimeInterval)seconds {
  [self waitForExpectations:all timeout:seconds enforceOrder:NO];
}
- (void)waitForExpectations:(NSArray *)all timeout:(NSTimeInterval)seconds enforceOrder:(BOOL)order {
  [self _apxWait:all timeout:seconds order:order handler:nil];
}
- (void)_apxWait:(NSArray *)all timeout:(NSTimeInterval)seconds order:(BOOL)order handler:(XCWaitCompletionHandler)handler {
  [_waiting removeObjectsInArray:all];
  XCTWaiterResult result = [XCTWaiter waitForExpectations:all timeout:seconds enforceOrder:order];
  // A worker may have failed and fulfilled the expectation before the waiter needed a run loop.
  stopHere();
  BOOL ok = result == XCTWaiterResultCompleted;
  if (handler) handler(ok ? nil : [NSError errorWithDomain:XCTestErrorDomain
      code:result == XCTWaiterResultTimedOut ? XCTestErrorCodeTimeoutWhileWaiting : XCTestErrorCodeFailureWhileWaiting userInfo:nil]);
  if (!ok) {
    NSString *reason = result == XCTWaiterResultTimedOut ? @"timed out" : result == XCTWaiterResultIncorrectOrder ? @"incorrect order" :
                       result == XCTWaiterResultInvertedFulfillment ? @"inverted expectation fulfilled" : @"interrupted";
    XCTFail(@"Asynchronous wait %@: %@", reason, [all componentsJoinedByString:@", "]);
  }
}
- (XCTestExpectation *)expectationForPredicate:(NSPredicate *)predicate evaluatedWithObject:(id)object handler:(BOOL (^)(void))handler {
  XCTNSPredicateExpectation *e = [[XCTNSPredicateExpectation alloc] initWithPredicate:predicate object:object];
  e.handler = handler;
  [_waiting addObject:e];
  return e;
}
- (id<NSObject>)addUIInterruptionMonitorWithDescription:(NSString *)description handler:(BOOL (^)(XCUIElement *))handler { return ApxUIAddMonitor(description, handler); }
- (void)removeUIInterruptionMonitor:(id<NSObject>)monitor { ApxUIRemoveMonitor(monitor); }
- (BOOL)_apxAwait:(void (NS_NOESCAPE ^)(void (^done)(NSError *)))body {
  XCTestExpectation *done = [[XCTestExpectation alloc] initWithDescription:self.name];
  __block NSError *error = nil;
  ApxXCTAwaits(YES);
  @try {
    body(^(NSError *e) { error = e; [done fulfill]; });
    // A UI test takes as long as it takes: it is the app that it waits for.
    [self waitForExpectations:@[ done ] timeout:ApxUITesting() ? 3600 : 60];
  } @finally { ApxXCTAwaits(NO); }
  if (error) thrown(self.testRun, error);
  stopHere();
  return !error;
}
- (void)invokeTest {
  SEL sel = _invocation.selector;
  if (!sel) { XCTFail(@"Missing test invocation"); return; }
  if ([NSStringFromSelector(sel) hasSuffix:throwsSuffix]) {
    NSError *error = nil;
    if (!((BOOL (*)(id, SEL, NSError **))[self methodForSelector:sel])(self, sel, &error)) thrown(self.testRun, error);
  } else if ([NSStringFromSelector(sel) hasSuffix:asyncSuffix]) {
    IMP imp = [self methodForSelector:sel];
    // ObjC encodes both Swift completion blocks as @?. Require a recognized Swift thunk symbol
    // so stripped binaries fail cleanly instead of silently ignoring a thrown error.
    char symbol[1024];
    apx_symbolize((const void *)imp, symbol, sizeof symbol);
    if (strstr(symbol, "YaKFTo + 0")) {
      [self _apxAwait:^(void (^done)(NSError *)) { ((void (*)(id, SEL, void (^)(NSError *)))imp)(self, sel, done); }];
    } else if (strstr(symbol, "YaFTo + 0")) {
      [self _apxAwait:^(void (^done)(NSError *)) { ((void (*)(id, SEL, void (^)(void)))imp)(self, sel, ^{ done(nil); }); }];
    } else {
      XCTSourceCodeLocation *loc = [[XCTSourceCodeLocation alloc] initWithFilePath:@"" lineNumber:0];
      XCTSourceCodeContext *ctx = [[XCTSourceCodeContext alloc] initWithLocation:loc];
      XCTIssue *issue = [[XCTIssue alloc] initWithType:XCTIssueTypeSystem
                                    compactDescription:@"Cannot determine async test completion signature (missing Swift thunk symbol)"
                                   detailedDescription:nil sourceCodeContext:ctx associatedError:nil attachments:@[]];
      [self.testRun recordIssue:issue];
      return;
    }
  } else if (_invocation.methodSignature.numberOfArguments == 2) {
    ((void (*)(id, SEL))[self methodForSelector:sel])(self, sel);
  } else [_invocation invokeWithTarget:self];
}
- (BOOL)_apxOverrides:(SEL)selector { return [self methodForSelector:selector] != [XCTest instanceMethodForSelector:selector]; }
- (void)performTest:(XCTestRun *)run {
  XCTestRun *outer = activeRun();
  [self _apxBegin:run];
  [run _apxReport:NSStringFromClass(self.class) name:ApxTestMethod(_invocation.selector)];
  printf("Test Case '%s' started.\n", self.name.UTF8String);
  ApxUITestBegins(self);
  BOOL over = tell(@selector(testCaseWillStart:), self);
  if (!over) guarded(run, ^{
    NSError *error = nil;
    if ([self _apxOverrides:@selector(setUpWithCompletionHandler:)]) {
      if (![self _apxAwait:^(void (^done)(NSError *)) { [self setUpWithCompletionHandler:done]; }]) return;
    }
    if (![self setUpWithError:&error]) { thrown(run, error); return; }
    [self setUp];
    [self invokeTest];
  });
  while (_teardowns.count) {
    void (^block)(void) = _teardowns.lastObject;
    [_teardowns removeLastObject];
    guarded(run, block);
  }
  guarded(run, ^{ [self tearDown]; });
  guarded(run, ^{
    NSError *error = nil;
    if (![self tearDownWithError:&error]) thrown(run, error);
  });
  if ([self _apxOverrides:@selector(tearDownWithCompletionHandler:)])
    guarded(run, ^{ [self _apxAwait:^(void (^done)(NSError *)) { [self tearDownWithCompletionHandler:done]; }]; });
  if (_waiting.count && !run._apxSkip && !run.totalFailureCount)
    guarded(run, ^{ XCTFail(@"Unwaited expectations: %@", [self->_waiting componentsJoinedByString:@", "]); });
  [_waiting removeAllObjects];
  ApxUITestEnds(self);
  [run stop];
  tell(@selector(testCaseDidFinish:), self);
  if (run.hasSucceeded) {
    for (XCTAttachment *item in [_attachments copy]) if (item.lifetime == XCTAttachmentLifetimeDeleteOnSuccess) [_attachments removeObject:item];
  }
  ApxUIAttachments(self, _attachments);
  if (run.hasBeenSkipped) printf("skipped: %s\n", run._apxSkip.UTF8String);
  printf("Test Case '%s' %s (%.3f seconds).\n", self.name.UTF8String, !run.hasSucceeded ? "failed" : run.hasBeenSkipped ? "skipped" : "passed", run.testDuration);
  [run _apxReported:YES];
  setRun(outer);
}
@end

static BOOL matches(NSString *filter, NSString *cls, NSString *method) {
  if (!filter.length) return NO;
  NSString *shortName = [cls componentsSeparatedByString:@"."].lastObject;
  for (NSString *part in [filter componentsSeparatedByString:@","]) {
    NSArray *pair = [part componentsSeparatedByString:@"/"];
    if (![pair.firstObject isEqual:cls] && ![pair.firstObject isEqual:shortName]) continue;
    if (pair.count == 1 || (pair.count == 2 && (!method || [pair.lastObject isEqual:method]))) return YES;
  }
  return NO;
}

@implementation XCTestSuite {
  NSString *_title;
  NSMutableArray *_children;
  Class _caseClass;
}
+ (instancetype)testSuiteWithName:(NSString *)name { return [[self alloc] initWithName:name]; }
- (instancetype)init { return [self initWithName:NSStringFromClass(self.class)]; }
- (instancetype)initWithName:(NSString *)name {
  if ((self = [super init])) { _title = [name copy]; _children = [NSMutableArray array]; }
  return self;
}
- (NSString *)name { return _title; }
- (Class)testRunClass { return XCTestSuiteRun.class; }
- (void)addTest:(XCTest *)test { [_children addObject:test]; }
- (NSArray *)tests { return [_children copy]; }
- (NSUInteger)testCaseCount {
  NSUInteger count = 0;
  for (XCTest *test in _children) count += test.testCaseCount;
  return count;
}
+ (instancetype)testSuiteForTestCaseClass:(Class)cls {
  XCTestSuite *suite = [self testSuiteWithName:NSStringFromClass(cls)];
  suite->_caseClass = cls;
  for (NSInvocation *invocation in [cls testInvocations]) [suite addTest:[cls testCaseWithInvocation:invocation]];
  return suite;
}
+ (instancetype)testSuiteForTestCaseWithName:(NSString *)name {
  Class cls = NSClassFromString(name);
  if ([cls isSubclassOfClass:XCTestCase.class]) return [self testSuiteForTestCaseClass:cls];
  return [self _apxDiscover:nil only:name skip:nil];
}
+ (instancetype)defaultTestSuite { return [self _apxDiscover:nil only:nil skip:nil]; }
+ (instancetype)testSuiteForBundlePath:(NSString *)path { return [self _apxDiscover:path only:nil skip:nil]; }
+ (instancetype)_apxDiscover:(NSString *)path only:(NSString *)only skip:(NSString *)omit {
  XCTestSuite *root = [self testSuiteWithName:@"All tests"];
  NSMutableArray *found = [NSMutableArray array];
  unsigned count;
  Class *classes = objc_copyClassList(&count);
  for (unsigned i = 0; i < count; i++) {
    Class cls = classes[i], parent = class_getSuperclass(cls);
    while (parent && parent != XCTestCase.class) parent = class_getSuperclass(parent);
    if (!parent) continue;
    if (path) {
      const char *image = class_getImageName(cls);
      if (!image || (![@(image) isEqual:path] && ![[@(image) stringByDeletingLastPathComponent] isEqual:path])) continue;
    }
    if (!only.length || matches(only, NSStringFromClass(cls), nil)) [found addObject:cls];
  }
  free(classes);
  for (Class cls in [found sortedArrayUsingComparator:^NSComparisonResult(Class a, Class b) {
    return [NSStringFromClass(a) compare:NSStringFromClass(b)];
  }]) {
    XCTestSuite *suite = [cls defaultTestSuite];
    for (XCTestCase *test in suite.tests) {
      if (![test isKindOfClass:XCTestCase.class]) continue;
      NSString *method = ApxTestMethod(test.invocation.selector), *name = NSStringFromClass(cls);
      if ((only.length && !matches(only, name, method)) || matches(omit, name, method)) [suite->_children removeObjectIdenticalTo:test];
    }
    if (suite.testCaseCount) [root addTest:suite];
  }
  return root;
}
- (void)performTest:(XCTestRun *)run {
  XCTestRun *outer = activeRun();
  [self _apxBegin:run];
  [run _apxReport:self.name name:@"class fixtures"];
  printf("Test Suite '%s' started.\n", self.name.UTF8String);
  tell(@selector(testSuiteWillStart:), self);
  if (guarded(run, ^{ [self setUp]; [self->_caseClass setUp]; })) {
    for (XCTest *child in self.tests) @autoreleasepool {
      [child runTest];
      [(XCTestSuiteRun *)run addTestRun:child.testRun];
    }
  }
  guarded(run, ^{ [self->_caseClass tearDown]; });
  guarded(run, ^{ [self tearDown]; });
  [run stop];
  tell(@selector(testSuiteDidFinish:), self);
  printf("Test Suite '%s' %s.\n", self.name.UTF8String, !run.hasSucceeded ? "failed" : run.hasBeenSkipped ? "skipped" : "passed");
  printf("Executed %lu tests, with %lu tests skipped and %lu failures (%lu unexpected) in %.3f (%.3f) seconds\n",
         (unsigned long)run.executionCount, (unsigned long)run.skipCount, (unsigned long)run.totalFailureCount,
         (unsigned long)run.unexpectedExceptionCount, run.testDuration, run.totalDuration);
  [run _apxReported:run._apxIssues.count || run._apxSkip];
  setRun(outer);
}
@end

int ApxRunXCTests(const char *only, const char *omit, const char *path) {
  @autoreleasepool {
    int wrong = apx_report_to(path, "All tests");
    if (wrong) { fprintf(stderr, "XCTest: cannot write %s: %s\n", path, strerror(wrong)); return 1; }
    tell(@selector(testBundleWillStart:), NSBundle.mainBundle);
    XCTestSuite *suite = [XCTestSuite _apxDiscover:nil only:only ? @(only) : nil skip:omit ? @(omit) : nil];
    [suite runTest];
    tell(@selector(testBundleDidFinish:), NSBundle.mainBundle);
    if (path && !apx_report_write(NULL)) return 1;
    if (!suite.testCaseCount) {
      fprintf(stderr, "XCTest: no tests selected for %s%s%s\n", only ?: "this bundle", omit ? " without " : "", omit ?: "");
      return 1;
    }
    if (suite.testRun.hasSucceeded && (!suite.testRun.executionCount || suite.testRun.hasBeenSkipped)) {
      fprintf(stderr, "XCTest: all selected tests were skipped\n");
      return 1;
    }
    return suite.testRun.hasSucceeded && !astray ? 0 : 1;
  }
}
