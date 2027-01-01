// Runs every test of the app on its main thread, one after the other, in an app with a window, as Xcode's hosted tests are, when "Run" is tapped.
// A line for each says how it went, and one at the end how all did. $XCT_ONLY and $XCT_SKIP name tests ("Class" or "Class/test",
// with commas between), $XCT_SLOW multiplies the time expectations have.
#import <UIKit/UIKit.h>
#import <XCTest/XCTest.h>
#include <objc/runtime.h>

NSErrorDomain const XCTestErrorDomain = @"com.apple.XCTestErrorDomain";
NSString *const XCTPerformanceMetric_WallClockTime = @"com.apple.XCTPerformanceMetric_WallClockTime";
static NSString *const Stop = @"xct_stop", *const Skip = @"xct_skip";
static XCTestCase *current;
static NSString *currentName;
static int failures;
static double slow = 1;

void xct_fail(const char *file, int line, NSString *what, NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *more = format ? [[NSString alloc] initWithFormat:format arguments:args] : @"";
  va_end(args);
  const char *name = strrchr(file, '/');
  @synchronized(Stop) { failures++; }
  NSString *flat = [[NSString stringWithFormat:@"%@%s%@", what, more.length ? " - " : "", more] stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
  printf("%s:%d: error: -[%s] : %s\n", name ? name + 1 : file, line, currentName.UTF8String, flat.UTF8String);
  if (!current.continueAfterFailure && NSThread.isMainThread) xct_stop(@"after a failure", NO);
}
void xct_stop(NSString *why, BOOL skipped) { @throw [NSException exceptionWithName:skipped ? Skip : Stop reason:why userInfo:nil]; }
NSString *xct_thrown(NSException *e) {
  if ([e.name isEqual:Stop] || [e.name isEqual:Skip]) @throw e;
  return e ? [NSString stringWithFormat:@"%@: %@", e.name, e.reason] : @"nothing thrown";
}
NSString *xct_text(const void *v, const char *type) {
  while (*type && strchr("rnNoORV", *type)) type++;
  switch (*type) {
    case '@': case '#': return [NSString stringWithFormat:@"%@", *(__unsafe_unretained id *)v];
    case 'f': return [NSString stringWithFormat:@"%g", *(float *)v];
    case 'd': return [NSString stringWithFormat:@"%.17g", *(double *)v];
    case 'c': return [NSString stringWithFormat:@"%d", *(signed char *)v];
    case 'C': case 'B': return [NSString stringWithFormat:@"%u", *(unsigned char *)v];
    case 's': return [NSString stringWithFormat:@"%d", *(short *)v];
    case 'S': return [NSString stringWithFormat:@"%u", *(unsigned short *)v];
    case 'i': return [NSString stringWithFormat:@"%d", *(int *)v];
    case 'I': return [NSString stringWithFormat:@"%u", *(unsigned *)v];
    case 'l': case 'q': return [NSString stringWithFormat:@"%lld", *(long long *)v];
    case 'L': case 'Q': return [NSString stringWithFormat:@"%llu", *(unsigned long long *)v];
    case '^': case '*': case ':': return [NSString stringWithFormat:@"%p", *(void **)v];
  }
  return [NSString stringWithFormat:@"a %s", type];
}

// ---- Expectations ----

@implementation XCTestExpectation {
 @public
  NSUInteger _count;
  BOOL _over;
  double _when;
}
- (instancetype)initWithDescription:(NSString *)description {
  if ((self = [super init])) _expectationDescription = [description copy], _expectedFulfillmentCount = 1;
  return self;
}
- (instancetype)init { return [self initWithDescription:@""]; }
- (NSString *)description { return _expectationDescription; }
- (void)fulfill {
  @synchronized(self) {
    _count++;
    if (_count == _expectedFulfillmentCount) _when = NSProcessInfo.processInfo.systemUptime;
    if (_count > _expectedFulfillmentCount && _assertForOverFulfill && !_over) {
      _over = YES;
      XCT_FAIL(([NSString stringWithFormat:@"API violation - multiple calls made to -[XCTestExpectation fulfill] for %@.", self]));
    }
  }
  CFRunLoopWakeUp(CFRunLoopGetMain());
}
- (BOOL)met {
  @synchronized(self) { return _count >= _expectedFulfillmentCount; }
}
- (void)look {}
- (void)end {}
@end

@implementation XCTNSNotificationExpectation {
  id _seen;
  NSNotificationCenter *_center;
}
- (instancetype)initWithName:(NSNotificationName)name object:(id)object notificationCenter:(NSNotificationCenter *)center {
  if ((self = [super initWithDescription:[NSString stringWithFormat:@"Expect notification '%@' from %@", name, object ?: @"any object"]])) {
    __weak XCTNSNotificationExpectation *me = self;
    _center = center;
    _seen = [center addObserverForName:name object:object queue:nil usingBlock:^(NSNotification *n) {
      XCTNSNotificationExpectation *one = me;
      if (one && (!one.handler || one.handler(n))) {
        [one fulfill];
        [one end];
      }
    }];
  }
  return self;
}
- (instancetype)initWithName:(NSNotificationName)name object:(id)object {
  return [self initWithName:name object:object notificationCenter:NSNotificationCenter.defaultCenter];
}
- (instancetype)initWithName:(NSNotificationName)name { return [self initWithName:name object:nil]; }
- (void)end {
  if (_seen) [_center removeObserver:_seen];
  _seen = nil;
}
@end

@implementation XCTNSPredicateExpectation {
  NSPredicate *_predicate;
  id _object;
}
- (instancetype)initWithPredicate:(NSPredicate *)predicate object:(id)object {
  if ((self = [super initWithDescription:[NSString stringWithFormat:@"Expect predicate `%@` for object %@", predicate, object]])) _predicate = predicate, _object = object;
  return self;
}
- (void)look {
  if (!self.met && [_predicate evaluateWithObject:_object] && (!_handler || _handler())) [self fulfill];
}
@end

@implementation XCTKVOExpectation {
  id _object, _value;
  NSString *_path;
  BOOL _any;
}
- (instancetype)initWithKeyPath:(NSString *)path object:(id)object expectedValue:(id)value options:(NSKeyValueObservingOptions)options {
  if ((self = [super initWithDescription:[NSString stringWithFormat:@"Expect value of '%@' of %@", path, object]])) {
    _object = object, _path = [path copy], _value = value;
    [object addObserver:self forKeyPath:path options:options context:(__bridge void *)Stop];
  }
  return self;
}
- (instancetype)initWithKeyPath:(NSString *)path object:(id)object expectedValue:(id)value {
  return [self initWithKeyPath:path object:object expectedValue:value options:NSKeyValueObservingOptionInitial | NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld];
}
- (instancetype)initWithKeyPath:(NSString *)path object:(id)object {
  _any = YES;
  return [self initWithKeyPath:path object:object expectedValue:nil options:NSKeyValueObservingOptionNew | NSKeyValueObservingOptionOld];
}
- (void)observeValueForKeyPath:(NSString *)path ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
  if (self.met) return;
  id now = [object valueForKeyPath:path];
  if (_handler ? _handler(object, change) : _any || now == _value || [now isEqual:_value]) [self fulfill];
}
- (void)end {
  [_object removeObserver:self forKeyPath:_path context:(__bridge void *)Stop];
  _object = nil;
}
- (void)dealloc {
  if (_object) [self end];
}
@end

@implementation XCTWaiter
+ (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)all timeout:(NSTimeInterval)seconds enforceOrder:(BOOL)order {
  BOOL inverted = [[all valueForKey:@"inverted"] containsObject:@YES];
  double end = NSProcessInfo.processInfo.systemUptime + seconds * (inverted ? 1 : slow);
  XCTWaiterResult result = XCTWaiterResultTimedOut;
  while (result == XCTWaiterResultTimedOut) {
    BOOL done = YES;
    double last = 0;
    for (XCTestExpectation *e in all) {
      [e look];
      BOOL met = e.met;
      if (e.inverted && met) result = XCTWaiterResultInvertedFulfillment;
      if (!met) done = NO;
      if (order && met && e->_when < last) result = XCTWaiterResultIncorrectOrder;
      if (met) last = e->_when;
    }
    if (done && result == XCTWaiterResultTimedOut) result = XCTWaiterResultCompleted;
    double left = end - NSProcessInfo.processInfo.systemUptime;
    if (result != XCTWaiterResultTimedOut) break;
    if (left <= 0) {
      BOOL only = inverted;  // what must not happen did not, and the rest did
      for (XCTestExpectation *e in all) only &= e.inverted || e.met;
      if (only) result = XCTWaiterResultCompleted;
      break;
    }
    NSDate *until = [NSDate dateWithTimeIntervalSinceNow:MIN(left, 0.05)];
    if (![NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:until]) [NSThread sleepUntilDate:until];
  }
  for (XCTestExpectation *e in all) [e end];
  return result;
}
+ (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)all timeout:(NSTimeInterval)seconds {
  return [self waitForExpectations:all timeout:seconds enforceOrder:NO];
}
- (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)all timeout:(NSTimeInterval)seconds {
  return [XCTWaiter waitForExpectations:all timeout:seconds enforceOrder:NO];
}
- (XCTWaiterResult)waitForExpectations:(NSArray<XCTestExpectation *> *)all timeout:(NSTimeInterval)seconds enforceOrder:(BOOL)order {
  return [XCTWaiter waitForExpectations:all timeout:seconds enforceOrder:order];
}
@end

// ---- Cases ----

@implementation XCTest
- (NSString *)name { return @""; }
- (void)setUp {}
- (void)tearDown {}
- (BOOL)setUpWithError:(NSError **)error { return YES; }
- (BOOL)tearDownWithError:(NSError **)error { return YES; }
@end

@implementation XCTestCase {
 @public
  NSMutableArray<XCTestExpectation *> *_waiting;
  NSMutableArray<void (^)(void)> *_after;
  NSInvocation *_invocation;
}
+ (void)setUp {}
+ (void)tearDown {}
- (instancetype)init {
  if ((self = [super init])) _waiting = [NSMutableArray array], _after = [NSMutableArray array], _continueAfterFailure = YES;
  return self;
}
- (NSInvocation *)invocation { return _invocation; }
- (NSString *)name { return [NSString stringWithFormat:@"-[%@ %@]", self.class, NSStringFromSelector(_invocation.selector)]; }
- (void)addTeardownBlock:(void (^)(void))block { [_after addObject:[block copy]]; }
+ (NSArray<NSString *> *)defaultPerformanceMetrics { return @[ XCTPerformanceMetric_WallClockTime ]; }
- (void)startMeasuring {}
- (void)stopMeasuring {}
- (void)measureMetrics:(NSArray<NSString *> *)metrics automaticallyStartMeasuring:(BOOL)start forBlock:(void (NS_NOESCAPE ^)(void))block { [self measureBlock:block]; }
- (void)measureBlock:(void (NS_NOESCAPE ^)(void))block {  // ten times, as there: some tests count
  double begin = NSProcessInfo.processInfo.systemUptime;
  for (int i = 0; i < 10; i++) @autoreleasepool { block(); }
  printf("%s measured: %.4f s on average\n", self.name.UTF8String, (NSProcessInfo.processInfo.systemUptime - begin) / 10);
}
- (XCTestExpectation *)waitingFor:(XCTestExpectation *)e {
  e.assertForOverFulfill = YES;
  [_waiting addObject:e];
  return e;
}
- (XCTestExpectation *)expectationWithDescription:(NSString *)description {
  return [self waitingFor:[[XCTestExpectation alloc] initWithDescription:description]];
}
- (XCTestExpectation *)expectationForNotification:(NSNotificationName)name object:(id)object handler:(XCNotificationExpectationHandler)handler {
  return [self expectationForNotification:name object:object notificationCenter:NSNotificationCenter.defaultCenter handler:handler];
}
- (XCTestExpectation *)expectationForNotification:(NSNotificationName)name object:(id)object notificationCenter:(NSNotificationCenter *)center
                                          handler:(XCNotificationExpectationHandler)handler {
  XCTNSNotificationExpectation *e = [[XCTNSNotificationExpectation alloc] initWithName:name object:object notificationCenter:center];
  e.handler = handler;
  return [self waitingFor:e];
}
- (XCTestExpectation *)expectationForPredicate:(NSPredicate *)predicate evaluatedWithObject:(id)object handler:(XCPredicateExpectationHandler)handler {
  XCTNSPredicateExpectation *e = [[XCTNSPredicateExpectation alloc] initWithPredicate:predicate object:object];
  e.handler = handler;
  return [self waitingFor:e];
}
- (XCTestExpectation *)keyValueObservingExpectationForObject:(id)object keyPath:(NSString *)path expectedValue:(id)value {
  return [self waitingFor:value ? [[XCTKVOExpectation alloc] initWithKeyPath:path object:object expectedValue:value] : [[XCTKVOExpectation alloc] initWithKeyPath:path object:object]];
}
- (XCTestExpectation *)keyValueObservingExpectationForObject:(id)object keyPath:(NSString *)path handler:(XCKeyValueObservingExpectationHandler)handler {
  XCTKVOExpectation *e = [[XCTKVOExpectation alloc] initWithKeyPath:path object:object];
  e.handler = handler;
  return [self waitingFor:e];
}
- (void)wait:(NSArray<XCTestExpectation *> *)all timeout:(double)seconds order:(BOOL)order handler:(XCWaitCompletionHandler)handler {
  XCTWaiterResult r = [XCTWaiter waitForExpectations:all timeout:seconds enforceOrder:order];
  [_waiting removeObjectsInArray:all];
  NSMutableArray *left = [NSMutableArray array];
  for (XCTestExpectation *e in all)
    if (e.met == e.inverted) [left addObject:e];
  if (handler)
    handler(r == XCTWaiterResultCompleted ? nil : [NSError errorWithDomain:XCTestErrorDomain
                                                                     code:r == XCTWaiterResultTimedOut ? XCTestErrorCodeTimeoutWhileWaiting : XCTestErrorCodeFailureWhileWaiting
                                                                 userInfo:nil]);
  if (r == XCTWaiterResultTimedOut)
    XCT_FAIL(([NSString stringWithFormat:@"Asynchronous wait failed: Exceeded timeout of %g seconds, with unfulfilled expectations: %@", seconds, [left componentsJoinedByString:@", "]]));
  else if (r != XCTWaiterResultCompleted)
    XCT_FAIL(([NSString stringWithFormat:@"Asynchronous wait failed: %s", r == XCTWaiterResultIncorrectOrder ? "fulfilled in the wrong order" : "fulfilled inverted expectation"]));
}
- (void)waitForExpectationsWithTimeout:(NSTimeInterval)seconds handler:(XCWaitCompletionHandler)handler {
  if (!_waiting.count) XCT_FAIL(@"API violation - call made to wait without any expectations having been set.");
  [self wait:[_waiting copy] timeout:seconds order:NO handler:handler];
}
- (void)waitForExpectations:(NSArray<XCTestExpectation *> *)all { [self wait:all timeout:600 order:NO handler:nil]; }
- (void)waitForExpectations:(NSArray<XCTestExpectation *> *)all timeout:(NSTimeInterval)seconds { [self wait:all timeout:seconds order:NO handler:nil]; }
- (void)waitForExpectations:(NSArray<XCTestExpectation *> *)all timeout:(NSTimeInterval)seconds enforceOrder:(BOOL)order {
  [self wait:all timeout:seconds order:order handler:nil];
}
@end

// ---- The run ----

static BOOL listed(const char *variable, Class c, SEL test) {
  NSArray *names = [NSProcessInfo.processInfo.environment[@(variable)] componentsSeparatedByString:@","];
  return [names containsObject:NSStringFromClass(c)] || [names containsObject:[NSString stringWithFormat:@"%@/%@", c, NSStringFromSelector(test)]];
}

// [class, tests of it...], by name
static NSArray<NSArray *> *all_tests(void) {
  NSMutableArray *out = [NSMutableArray array];
  unsigned n;
  Class *classes = objc_copyClassList(&n);
  for (unsigned i = 0; i < n; i++) {
    Class up = class_getSuperclass(classes[i]);
    while (up && up != XCTestCase.class) up = class_getSuperclass(up);
    if (!up) continue;
    NSMutableSet *names = [NSMutableSet set];
    for (Class c = classes[i]; c != XCTestCase.class; c = class_getSuperclass(c)) {
      unsigned m;
      Method *methods = class_copyMethodList(c, &m);
      for (unsigned k = 0; k < m; k++) {
        const char *name = sel_getName(method_getName(methods[k]));
        char type[4];
        method_getReturnType(methods[k], type, sizeof type);
        if (!strncmp(name, "test", 4) && !strchr(name, ':') && type[0] == 'v') [names addObject:@(name)];
      }
      free(methods);
    }
    NSMutableArray *one = [NSMutableArray arrayWithObject:classes[i]];
    for (NSString *name in [names.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
      SEL test = NSSelectorFromString(name);
      if ((!getenv("XCT_ONLY") || listed("XCT_ONLY", classes[i], test)) && !listed("XCT_SKIP", classes[i], test)) [one addObject:name];
    }
    if (one.count > 1) [out addObject:one];
  }
  free(classes);
  return [out sortedArrayUsingComparator:^(NSArray *a, NSArray *b) { return [NSStringFromClass(a[0]) compare:NSStringFromClass(b[0])]; }];
}

static BOOL skipped;
static void guarded(void (^NS_NOESCAPE what)(void)) {
  @try {
    what();
  } @catch (NSException *e) {
    if ([e.name isEqual:Skip]) skipped = YES, printf("skipped: %s\n", e.reason.UTF8String);
    else if (![e.name isEqual:Stop]) {
      current.continueAfterFailure = YES;
      XCT_FAIL(([NSString stringWithFormat:@"caught \"%@\", \"%@\"", e.name, e.reason]));
    }
  }
}

@interface XCTRunner : UIResponder <UIApplicationDelegate>
@property(nonatomic, strong) UIWindow *window;
@end
@implementation XCTRunner {
  NSArray<NSArray *> *_all;
  NSUInteger _class, _test;
  NSMutableArray<XCTestCase *> *_ran;  // XCTest's suites keep every test case, and a test may still get calls after its end
  int _run, _failed, _skipped;
  UIButton *_said;
}
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  self.window.rootViewController.view.backgroundColor = UIColor.whiteColor;
  _said = [UIButton buttonWithType:UIButtonTypeSystem];
  _said.frame = CGRectMake(20, 100, 350, 30);
  [_said setTitle:@"Run" forState:UIControlStateNormal];
  [_said addTarget:self action:@selector(start) forControlEvents:UIControlEventTouchUpInside];
  [self.window.rootViewController.view addSubview:_said];
  [self.window makeKeyAndVisible];
  setvbuf(stdout, NULL, _IOLBF, 0);
  slow = atof(getenv("XCT_SLOW") ?: "1") ?: 1;
  return YES;
}
- (void)start {
  _said.hidden = YES;
  _all = all_tests();
  _ran = [NSMutableArray array];
  [self performSelector:@selector(next) withObject:nil afterDelay:0];
}
- (void)next {  // each test in its own turn of the run loop, and never in a block of the main queue, which would then not run while it waits
  if (_class == _all.count) {
    printf("Executed %d tests, with %d failed, %d skipped\n", _run, _failed, _skipped);
    return;
  }
  NSArray *tests = _all[_class];
  Class c = tests[0];
  if (_test == 0) guarded(^{ [c setUp]; });
  @autoreleasepool { [self run:tests[_test + 1] of:c]; }
  if (++_test + 1 == tests.count) {
    guarded(^{ [c tearDown]; });
    _test = 0, _class++;
  }
  [self performSelector:@selector(next) withObject:nil afterDelay:0];
}
- (void)run:(NSString *)name of:(Class)c {
  SEL test = NSSelectorFromString(name);
  XCTestCase *one = [c new];
  [_ran addObject:one];
  current = one;
  currentName = [NSString stringWithFormat:@"%@ %@", c, name];
  one->_invocation = [NSInvocation invocationWithMethodSignature:[one methodSignatureForSelector:test]];
  one->_invocation.selector = test;
  failures = 0, skipped = NO;
  printf("Test Case '-[%s]' started.\n", currentName.UTF8String);
  double begin = NSProcessInfo.processInfo.systemUptime;
  __block BOOL ready = NO;
  guarded(^{
    NSError *error = nil;
    if (![one setUpWithError:&error]) XCT_FAIL(([NSString stringWithFormat:@"setUpWithError: %@", error]));
    [one setUp];
    ready = YES;
  });
  if (ready) guarded(^{ ((void (*)(id, SEL))[one methodForSelector:test])(one, test); });
  for (void (^block)(void) in one->_after.reverseObjectEnumerator) guarded(block);
  guarded(^{
    [one tearDown];
    [one tearDownWithError:NULL];
  });
  if (one->_waiting.count) XCT_FAIL(([NSString stringWithFormat:@"Failed due to unwaited expectation '%@'.", [one->_waiting componentsJoinedByString:@"', '"]]));
  _run++, _failed += failures > 0, _skipped += skipped;
  printf("Test Case '-[%s]' %s (%.3f seconds).\n", currentName.UTF8String, failures ? "failed" : skipped ? "skipped" : "passed", NSProcessInfo.processInfo.systemUptime - begin);
  current = nil;
}
@end

int main(int argc, char *argv[]) {
  @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"XCTRunner"); }
}
