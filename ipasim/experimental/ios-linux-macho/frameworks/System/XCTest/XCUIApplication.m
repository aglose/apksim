// The app under test, the device it is on, and what gets into a test's way. DESIGN.md has the whole; the process is runtime/uitest.c.
#import "XCTestPrivate.h"
#include <stdlib.h>

static NSString *const springboard = @"com.apple.springboard";
static NSUInteger generation;
NSUInteger ApxUILaunchGeneration(void) { return generation; }
static int current;         // index of the last launch, 0 is the primary app
static BOOL expected;       // it was launched, and nobody asked for its end
static long gapsAtStart, gapsTold;

BOOL ApxUITesting(void) { return apx_param("uiTarget") != NULL; }
BOOL ApxUIRunning(void) { return apx_target_running(NULL) == 1; }
NSString *ApxUITargetName(void) { return [NSString stringWithFormat:@"'%@'", @(apx_target_id(current) ?: "")]; }
void ApxUIPass(NSTimeInterval seconds) {
  NSDate *end = [NSDate dateWithTimeIntervalSinceNow:seconds];
  while (end.timeIntervalSinceNow > 0) @autoreleasepool {
    double slice = fmin(0.02, end.timeIntervalSinceNow);
    if (![NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:slice]]) [NSThread sleepForTimeInterval:fmax(0, slice)];
  }
}
void ApxUIFail(NSString *format, ...) {
  va_list args;
  va_start(args, format);
  NSString *text = [[NSString alloc] initWithFormat:format arguments:args];
  va_end(args);
  XCTestCase *test = _XCTCurrentTestCase();
  ApxXCTFailureHandler(test, YES, nil, 0, text, nil);
  [test _apxStop];
}
void ApxUIUnsupported(NSString *what) {
  apx_gap(what.UTF8String);
  gapsTold++;
  ApxXCTFailureHandler(_XCTCurrentTestCase(), YES, nil, 0, [what stringByAppendingString:@" is not implemented on Linux"], nil);
}
NSString *ApxUIAsk(NSString *command) {
  char *answer = apx_target_command(command.UTF8String, 150);
  NSString *text = answer ? @(answer) : ApxUIRunning() ? @"error: the app does not answer" : @"error: the app has ended";
  free(answer);
  return text ?: @"error: the answer is not UTF-8";
}
BOOL ApxUIDo(NSString *what, NSString *command) {
  NSString *answer = ApxUIAsk(command);
  if (![answer hasPrefix:@"error"]) return YES;
  ApxUIFail(@"Failed to %@: %@", what, ApxUIRunning() ? answer : ApxUIWhyNot());
  return NO;
}
NSString *ApxUIWhyNot(void) {
  int status = 0;
  if (apx_target_running(&status) == 1) return @"it runs";
  return status < 0 ? [NSString stringWithFormat:@"Application %@ is not running", ApxUITargetName()]
                    : [NSString stringWithFormat:@"Application %@ is not running: it ended with status %d", ApxUITargetName(), status];
}
// An app that never rests (an endless animation) is not waited for longer than this.
void ApxUISettle(void) { if (ApxUIRunning()) ApxUIAsk(@"settle 3000 80"); }

// ---- Around each test ----
@interface _ApxMonitor : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) BOOL (^handler)(XCUIElement *);
@end
@implementation _ApxMonitor
@end
static NSMutableArray<_ApxMonitor *> *monitors;

// Each app takes the initial grants once and keeps its own resets, including those made while another app runs.
static NSMutableArray<NSString *> *answers(int slot) {
  static NSMutableDictionary<NSNumber *, NSMutableArray<NSString *> *> *pending;
  if (!pending) pending = [NSMutableDictionary dictionary];
  if (!pending[@(slot)]) {
    pending[@(slot)] = [NSMutableArray array];
    const char *given = apx_param("permissions");
    if (given) [pending[@(slot)] addObject:@(given)];
  }
  return pending[@(slot)];
}
static void endTarget(void) {
  expected = NO;
  generation++;
  apx_target_end();
}
void ApxUITestBegins(XCTestCase *test) {
  // The previous test has reported crashes and captured its failure screenshot. A companion left
  // open, even by a failed test, must not block the next test's primary launch.
  if (current != 0) {
    endTarget();
    current = 0;
  }
  gapsAtStart = apx_gap_uses(NULL, 0);
  gapsTold = 0;
  monitors = [NSMutableArray array];
}
// An app that ended by itself: the test has failed, also when it goes on with another launch.
static void noticeEnd(XCTestCase *test) {
  if (!expected || ApxUIRunning()) return;
  expected = NO;
  int status = 0;
  apx_target_running(&status);
  [test.testRun recordFailureWithDescription:[NSString stringWithFormat:@"Application %@ ended by itself with status %d: its log is above", ApxUITargetName(), status] inFile:nil atLine:0 expected:YES];
}
void ApxUITestEnds(XCTestCase *test) {
  if (!ApxUITesting()) return;
  [monitors removeAllObjects];
  char last[512];
  long met = apx_gap_uses(last, sizeof last) - gapsAtStart;
  if (met > gapsTold) [test.testRun recordFailureWithDescription:[NSString stringWithFormat:@"The test used what is not implemented on Linux: %s", last] inFile:nil atLine:0 expected:YES];
  noticeEnd(test);
}
id<NSObject> ApxUIAddMonitor(NSString *description, BOOL (^handler)(XCUIElement *)) {
  _ApxMonitor *m = [_ApxMonitor new];
  m.name = description;
  m.handler = handler;
  [monitors addObject:m];
  return m;
}
void ApxUIRemoveMonitor(id<NSObject> monitor) { [monitors removeObjectIdenticalTo:(_ApxMonitor *)monitor]; }

static void collect(ApxUINode *n, XCUIElementType type, NSMutableArray<ApxUINode *> *into) {
  for (ApxUINode *c in n.children) {
    if (c.elementType == type || type == XCUIElementTypeAny) [into addObject:c];
    collect(c, type, into);
  }
}
static ApxUINode *systemAlert(void) {
  NSMutableArray *all = [NSMutableArray array];
  collect(ApxUITree(YES), XCUIElementTypeAlert, all);
  return all.lastObject;
}
// An alert of the app itself, when it is in the way of this element.
static ApxUINode *ownAlert(XCUIElement *target) {
  if (!target || [target isKindOfClass:XCUIApplication.class] || [target _apxApplication]._apxIsSystem) return nil;
  ApxUINode *tree = ApxUITree(NO);
  NSMutableArray<ApxUINode *> *all = [NSMutableArray array], *inside = [NSMutableArray array];
  if (tree) collect(tree, XCUIElementTypeAlert, all);
  if (!all.count) return nil;
  NSArray<ApxUINode *> *found = [target _apxIn:tree];
  collect(all.lastObject, XCUIElementTypeAny, inside);
  return found.count != 1 || found[0] == all.lastObject || [inside indexOfObjectIdenticalTo:found[0]] != NSNotFound ? nil : all.lastObject;
}
static ApxUINode *defaultButton(ApxUINode *alert) {
  NSMutableArray<ApxUINode *> *all = [NSMutableArray array];
  collect(alert, XCUIElementTypeButton, all);
  for (ApxUINode *b in all) if ([b.label isEqual:@"Cancel"]) return b;
  for (ApxUINode *b in all.reverseObjectEnumerator) if (![b.label isEqual:@"Don\u2019t Allow"]) return b;  // of three (a place's) UNDOCUMENTED
  return all.lastObject;
}
// Observed: before each event an app in the background comes to the front, and a system alert is given to the monitors, the last added first; so
// is an alert of the app itself that is over the element (not over a coordinate). What none of them handles is answered for the test: with
// Cancel where there is one, and else with the button that the alert is for ("Allow").
void ApxUIInterruptions(XCUIElement *target) {
  static BOOL handling;
  XCUIApplication *app = target._apxApplication;
  if (!app._apxIsCurrent) return;
  ApxUISettle();
  if (handling || !ApxUIRunning() || app._apxIsSystem) return;  // observed: a test that answers the alert itself is let to
  handling = YES;
  @try {
    for (int i = 0; i < 5; i++) {
      ApxUINode *alert = systemAlert();
      BOOL own = !alert && (alert = ownAlert(target)) != nil;
      if (!app._apxIsCurrent) return;
      if (!alert) break;
      BOOL handled = NO;
      XCUIElement *shown = (own ? app : [[XCUIApplication alloc] initWithBundleIdentifier:springboard]).alerts.firstMatch;
      for (_ApxMonitor *m in monitors.reverseObjectEnumerator.allObjects) {
        if ([monitors indexOfObjectIdenticalTo:m] == NSNotFound) continue;
        handled = m.handler(shown);
        if (!app._apxIsCurrent || !ApxUIRunning()) return;
        if (handled) break;
      }
      if (!handled) {
        alert = own ? ownAlert(target) : systemAlert();  // whose numbers are the last
        if (!app._apxIsCurrent) return;
        ApxUINode *button = defaultButton(alert);
        if (!button) return;
        apx_log([NSString stringWithFormat:@"UI test: no monitor handled the alert '%@', answered with '%@'", alert.label, button.label].UTF8String);
        NSArray *at = [ApxUIAsk([NSString stringWithFormat:@"xcui hit %ld", (long)button->number]) componentsSeparatedByString:@" "];
        if (at.count < 2) return;
        ApxUIAsk([NSString stringWithFormat:@"xcui tap %@ %@", at[0], at[1]]);
      }
      ApxUISettle();
    }
    if ([ApxUIAsk(@"xcui state") hasPrefix:@"background"]) {
      ApxUIDo(@"activate the application", @"resume");
      ApxUISettle();
    }
  } @finally { handling = NO; }
}

// ---- Accessibility audits ----
@implementation XCUIAccessibilityAuditIssue
- (instancetype)_apxInitWithType:(XCUIAccessibilityAuditType)type element:(XCUIElement *)element
                         summary:(NSString *)summary detail:(NSString *)detail APX_INIT {
  if ((self = [super init])) {
    _auditType = type;
    _element = element;
    _compactDescription = [summary copy];
    _detailedDescription = [detail copy];
  }
  return self;
}
@end

static NSString *unsupportedAudits(XCUIAccessibilityAuditType types) {
  if (!types) return @"an empty selection";
  uint64_t missing = types & ~(XCUIAccessibilityAuditTypeHitRegion | XCUIAccessibilityAuditTypeSufficientElementDescription);
  if (!missing) return nil;
  NSMutableArray *names = [NSMutableArray array];
  if (types == XCUIAccessibilityAuditTypeAll) [names addObject:@"all"];
  static const struct { uint64_t bit; NSString *name; } checks[] = {
      {XCUIAccessibilityAuditTypeContrast, @"contrast"}, {XCUIAccessibilityAuditTypeDynamicType, @"dynamicType"},
      {XCUIAccessibilityAuditTypeElementDetection, @"elementDetection"}, {XCUIAccessibilityAuditTypeTextClipped, @"textClipped"},
      {XCUIAccessibilityAuditTypeTrait, @"trait"}};
  for (size_t i = 0; i < sizeof checks / sizeof *checks; i++) {
    if (missing & checks[i].bit) [names addObject:checks[i].name];
    missing &= ~checks[i].bit;
  }
  if (missing && types != XCUIAccessibilityAuditTypeAll) [names addObject:[NSString stringWithFormat:@"0x%llx", (unsigned long long)missing]];
  return [names componentsJoinedByString:@", "];
}

// UNDOCUMENTED approximation. The tree has frames in points, not extended touch areas. Use the iOS HIG minimum
// (28 x 28), not the default size. A placeholder can name a field, but a test identifier is never spoken.
static BOOL auditControl(XCUIElementType type) {
  switch (type) {
    case XCUIElementTypeButton: case XCUIElementTypeLink: case XCUIElementTypeSwitch: case XCUIElementTypeSlider:
    case XCUIElementTypeTextField: case XCUIElementTypeSecureTextField: case XCUIElementTypeSearchField:
    case XCUIElementTypeTextView: case XCUIElementTypePageIndicator: return YES;
    default: return NO;
  }
}
static BOOL hasWords(NSString *s) { return [s stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length != 0; }

// Keep the original child indices, even across hidden subtrees. A handler can query an element (taking another
// snapshot) without changing which nodes are being audited or relying on their transient control-channel numbers.
static void auditChildren(ApxUINode *parent, XCUIElement *base, CGRect screen, XCUIAccessibilityAuditType types,
                          void (NS_NOESCAPE ^report)(XCUIAccessibilityAuditIssue *)) {
  XCUIElementQuery *children = [base childrenMatchingType:XCUIElementTypeAny];
  NSUInteger index = 0;
  for (ApxUINode *n in parent.children) {
    NSUInteger i = index++;
    XCUIElementType kind = n.elementType;
    if (n->behind || kind == XCUIElementTypeKeyboard) continue;
    CGRect part = CGRectIntersection(n.frame, screen);
    BOOL visible = n->accessibilityElement && !CGRectIsEmpty(part), control = auditControl(kind);
    BOOL clips = n->clipsChildren || kind == XCUIElementTypeWindow;
    if (clips && CGRectIsEmpty(part)) continue;
    BOOL small = visible && (types & XCUIAccessibilityAuditTypeHitRegion) && (control || kind == XCUIElementTypeOther) && n.enabled &&
                 (n.frame.size.width < 28 || n.frame.size.height < 28);
    BOOL missing = visible && (types & XCUIAccessibilityAuditTypeSufficientElementDescription) &&
                   (control || kind == XCUIElementTypeOther || kind == XCUIElementTypeImage || kind == XCUIElementTypeStaticText) &&
                   !hasWords(n.label) && !hasWords(n.placeholderValue) &&
                   !(kind == XCUIElementTypeTextView && [n.value isKindOfClass:NSString.class] && hasWords(n.value));
    // A button's title and icon are parts of the same control.
    BOOL descend = n.children.count && kind != XCUIElementTypeButton && kind != XCUIElementTypeLink;
    if (!small && !missing && !descend) continue;
    XCUIElement *element = [children elementBoundByIndex:i];
    element._apxBound = n;
    if (small || missing) {
      NSString *what = [NSString stringWithFormat:@"%@ '%@' at (%.1f, %.1f)", ApxUITypeName(kind), n.identifier.length ? n.identifier : n.label, n.frame.origin.x, n.frame.origin.y];
      if (small) {
        NSString *detail = [NSString stringWithFormat:@"%@ measures %.1f by %.1f points. Provide at least 28 by 28 points.", what, n.frame.size.width, n.frame.size.height];
        report([[XCUIAccessibilityAuditIssue alloc] _apxInitWithType:XCUIAccessibilityAuditTypeHitRegion element:element summary:@"Small hit region" detail:detail]);
      }
      if (missing) {
        NSString *detail = [NSString stringWithFormat:@"%@ has no descriptive accessibility label.", what];
        report([[XCUIAccessibilityAuditIssue alloc] _apxInitWithType:XCUIAccessibilityAuditTypeSufficientElementDescription element:element
                                                             summary:@"Missing accessibility description" detail:detail]);
      }
    }
    if (descend) auditChildren(n, element, clips ? part : screen, types, report);
  }
}

// ---- The app ----
// The child greets us before it loads the app. Only a reply from its main thread shows that it started.
static BOOL launchReply(NSString *command, NSString *reply, BOOL valid) {
  if (!ApxUIRunning()) {
    expected = NO;  // report this exit once, with its status
    ApxUIFail(@"Failed to launch: %@", ApxUIWhyNot());
  } else if (!valid) {
    expected = NO;
    apx_target_end();
    ApxUIFail(@"Failed to launch %@: %@ returned '%@'", ApxUITargetName(), command, reply);
  } else return YES;
  return NO;
}
// settle wraps even an error from on_main in "not settled". Accept only the busy replies of probe() in runtime/main.c:
// an animation can go on forever, but the main thread has to have answered the last probe.
static BOOL settledOrBusy(NSString *reply) {
  if ([reply isEqual:@"settled"]) return YES;
  NSString *prefix = @"error: not settled within 10000 ms: ";
  if (![reply hasPrefix:prefix]) return NO;
  return [@[ @"animations running", @"the screen is still changing", @"graphics work is under way", @"work is queued on the main thread",
             @"identical frames with work queued on the main thread", @"it was quiet for too short a time" ]
      containsObject:[reply substringFromIndex:prefix.length]];
}

@implementation XCUIApplication {
  NSString *_identifier;  // nil means the primary app, even after a companion launches
  int _slot;
}
+ (instancetype)new { return [[self alloc] init]; }
- (instancetype)init {
  if ((self = [super _apxInitWithQuery:nil index:-1])) { _launchArguments = @[]; _launchEnvironment = @{}; }
  return self;
}
- (instancetype)initWithBundleIdentifier:(NSString *)identifier {
  if ((self = [super _apxInitWithQuery:nil index:-1])) {
    _launchArguments = @[];
    _launchEnvironment = @{};
    _identifier = [identifier copy];
    _slot = -1;
    for (int i = 0; apx_target_id(i); i++) if ([_identifier isEqual:@(apx_target_id(i))]) { _slot = i; break; }
  }
  return self;
}
- (instancetype)_apxInitWithQuery:(XCUIElementQuery *)query index:(NSInteger)index { return [self init]; }
- (XCUIApplication *)_apxApplication { return self; }
- (BOOL)_apxIsSystem { return [_identifier isEqual:springboard]; }
- (XCUIElement *)firstMatch { return self; }
- (NSString *)_apxTargetName { return [NSString stringWithFormat:@"'%@'", _identifier ?: @(apx_target_id(0) ?: "")]; }
- (NSString *)_apxName { return [@"Target Application " stringByAppendingString:self._apxTargetName]; }
- (BOOL)_apxRegistered:(NSString *)method {
  if (!ApxUITesting()) { ApxUIFail(@"XCUIApplication.%@: there is no app under test: UI tests run with --xcuitest", method); return NO; }
  // A snapshot and its event share a channel. No second thread may switch children between them.
  if (apx_target_id(1) && !apx_is_main_thread()) {
    ApxUIFail(@"XCUIApplication.%@: --xcui-app requires UI operations on the main thread", method);
    return NO;
  }
  if (_slot >= 0 || (self._apxIsSystem && [method isEqual:@"elements"])) return YES;
  if (self._apxIsSystem) ApxUIUnsupported([NSString stringWithFormat:@"XCUIApplication.%@ of %@", method, springboard]);
  else ApxUIFail(@"XCUIApplication.%@: no app registered for %@. Supply it with --xcui-app", method, self._apxTargetName);
  return NO;
}
- (BOOL)_apxIsCurrent { return [self _apxRegistered:@"elements"] && (self._apxIsSystem || _slot == current); }
- (BOOL)_apxIsTarget:(NSString *)method {
  if (![self _apxRegistered:method]) return NO;
  if (_slot == current || !ApxUIRunning()) return YES;
  ApxUIFail(@"XCUIApplication.%@: terminate %@ before using %@", method, ApxUITargetName(), self._apxTargetName);
  return NO;
}
- (BOOL)_apxLaunch {
  NSUInteger args = _launchArguments.count, i = 0;
  const char **a = calloc(args + 1, sizeof *a), **e = calloc(_launchEnvironment.count + 1, sizeof *e);
  NSMutableArray *kept = [NSMutableArray array];
  for (NSUInteger k = 0; k < args; k++) a[k] = _launchArguments[k].UTF8String;
  for (NSString *key in _launchEnvironment) {
    [kept addObject:[NSString stringWithFormat:@"%@=%@", key, _launchEnvironment[key]]];
    e[i++] = [kept.lastObject UTF8String];
  }
  noticeEnd(_XCTCurrentTestCase());
  expected = NO;
  generation++;
  current = _slot;
  NSMutableArray *toAnswer = answers(_slot);
  // They are kept with the app's data, so each goes to one launch only: a grant that was given must not undo a reset at the launch after it.
  apx_target_option("--permissions", toAnswer.count ? [toAnswer componentsJoinedByString:@","].UTF8String : "ask");
  char *why = apx_target_launch(_slot, a, e, 120);
  free(a);
  free(e);
  if (why) {
    NSString *text = @(why);
    free(why);
    ApxUIFail(@"Failed to launch %@: %@", ApxUITargetName(), text);
    return NO;
  }
  expected = YES;
  // The app takes the option in when it first asks, and this one may end before. `ask` changes nothing, and takes it in now.
  if (toAnswer.count) {
    NSString *reply = ApxUIAsk(@"permission ask");
    if (!launchReply(@"permission ask", reply, [reply isEqual:@"ok"])) return NO;
    [toAnswer removeAllObjects];
  }
  NSString *reply = ApxUIAsk(@"xcui state");
  NSArray<NSString *> *state = [reply componentsSeparatedByString:@" "];
  BOOL valid = state.count == 2 && ([state[0] isEqual:@"foreground"] || [state[0] isEqual:@"background"]) && state[1].length;
  if (!launchReply(@"xcui state", reply, valid)) return NO;
  if (![state[1] isEqual:@(apx_target_id(_slot))]) {
    expected = NO;
    apx_target_end();
    ApxUIFail(@"Failed to launch %@: the app reported bundle identifier '%@'", self._apxTargetName, state[1]);
    return NO;
  }
  reply = ApxUIAsk(@"settle 10000 80");
  return launchReply(@"settle", reply, settledOrBusy(reply));
}
- (void)launch { if ([self _apxIsTarget:@"launch"]) [self _apxLaunch]; }
- (void)terminate {
  if (![self _apxRegistered:@"terminate"] || _slot != current) return;
  noticeEnd(_XCTCurrentTestCase());
  endTarget();
}
- (void)activate {
  if (![self _apxIsTarget:@"activate"]) return;
  if (!ApxUIRunning()) {
    if (![self _apxLaunch]) return;  // observed: with its arguments too
  } else if (self.state != XCUIApplicationStateRunningForeground) ApxUIDo(@"activate the application", @"resume");
  ApxUISettle();
}
- (void)openURL:(NSURL *)url {
  if (![self _apxIsTarget:@"open"]) return;
  if (!ApxUIRunning() && ![self _apxLaunch]) return;
  if (ApxUIDo([NSString stringWithFormat:@"open %@", url], [@"open " stringByAppendingString:url.absoluteString ?: @""])) ApxUISettle();
}
- (XCUIApplicationState)state {
  if (![self _apxRegistered:@"state"]) return XCUIApplicationStateUnknown;
  if (_slot != current || !ApxUIRunning()) return XCUIApplicationStateNotRunning;
  NSString *state = ApxUIAsk(@"xcui state");
  return [state hasPrefix:@"foreground"] ? XCUIApplicationStateRunningForeground : [state hasPrefix:@"background"] ? XCUIApplicationStateRunningBackground
         : ApxUIRunning() ? XCUIApplicationStateUnknown : XCUIApplicationStateNotRunning;
}
- (BOOL)waitForState:(XCUIApplicationState)state timeout:(NSTimeInterval)timeout {
  double end = NSProcessInfo.processInfo.systemUptime + timeout;
  for (;;) {
    if (self.state == state) return YES;
    double left = end - NSProcessInfo.processInfo.systemUptime;
    if (left <= 0) return NO;
    ApxUIPass(fmin(left, 0.1));
  }
}
- (void)resetAuthorizationStatusForResource:(XCUIProtectedResource)resource {
  if (![self _apxRegistered:@"resetAuthorizationStatus"]) return;
  NSString *what = resource == XCUIProtectedResourceContacts ? @"contacts" : resource == XCUIProtectedResourceCalendar ? @"calendar" : resource == XCUIProtectedResourceReminders ? @"reminders"
                   : resource == XCUIProtectedResourcePhotos ? @"photos" : resource == XCUIProtectedResourceMicrophone ? @"microphone" : resource == XCUIProtectedResourceCamera ? @"camera"
                   : resource == XCUIProtectedResourceHomeKit ? @"home" : resource == XCUIProtectedResourceBluetooth ? @"bluetooth" : resource == XCUIProtectedResourceLocation ? @"location"
                   : resource == XCUIProtectedResourceHealth ? @"health" : nil;
  if (!what) ApxUIUnsupported([NSString stringWithFormat:@"XCUIApplication.resetAuthorizationStatus for the resource %ld", (long)resource]);
  else if (_slot != current || !ApxUIRunning()) [answers(_slot) addObject:[@"reset " stringByAppendingString:what]];
  else ApxUIDo(@"reset an authorization", [@"permission reset " stringByAppendingString:what]);
}
- (BOOL)performAccessibilityAuditWithAuditTypes:(XCUIAccessibilityAuditType)types issueHandler:(BOOL (NS_NOESCAPE ^)(XCUIAccessibilityAuditIssue *))handler error:(NSError **)error {
  NSString *missing = unsupportedAudits(types), *why = nil;
  if (missing) {
    NSString *what = [@"XCUIApplication.performAccessibilityAudit for " stringByAppendingString:missing];
    why = [what stringByAppendingString:@" is not implemented on Linux"];
    ApxUIUnsupported(what);
  } else if (self.state != XCUIApplicationStateRunningForeground) {
    why = @"Accessibility audit requires a foreground application";
  } else {
    ApxUISettle();
    ApxUINode *tree = ApxUITree(NO);
    if (tree.children.count && !CGRectIsEmpty(tree.frame)) {
      auditChildren(tree, self, tree.frame, types, ^(XCUIAccessibilityAuditIssue *issue) {
        if (handler && handler(issue)) return;
        NSString *text = [NSString stringWithFormat:@"Accessibility audit: %@. %@", issue.compactDescription, issue.detailedDescription];
        ApxXCTFailureHandler(_XCTCurrentTestCase(), YES, nil, 0, text, nil);
      });
      return YES;  // The audit ran. The findings above are test failures, not errors starting the audit.
    }
    why = @"Accessibility audit could not read an application window";
  }
  if (error) *error = [NSError errorWithDomain:XCTestErrorDomain code:0 userInfo:@{NSLocalizedDescriptionKey : why}];
  return NO;
}
@end

// ---- Pictures ----
@implementation XCUIScreenshot
- (instancetype)init { return [self _apxInitWithImage:nil data:nil]; }
- (instancetype)_apxInitWithImage:(UIImage *)image data:(NSData *)png {
  if ((self = [super init])) { _image = image; _PNGRepresentation = [png copy]; }
  return self;
}
@end
static XCUIScreenshot *shoot(CGRect part) {
  static int count;
  NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"uitest-%d-%d.png", getpid(), ++count]];
  XCUIScreenshot *shot = nil;
  if (!ApxUIRunning()) ApxUIFail(@"Failed to get a screenshot: %@", ApxUIWhyNot());
  else if (ApxUIDo(@"get a screenshot", [@"shot " stringByAppendingString:path])) {
    NSData *png = [NSData dataWithContentsOfFile:path];
    UIImage *image = [UIImage imageWithData:png];
    double scale = ApxUIAsk(@"xcui scale").doubleValue;
    if (image && scale > 0) image = [UIImage imageWithCGImage:image.CGImage scale:scale orientation:UIImageOrientationUp];
    if (image && !CGRectIsNull(part)) {
      CGRect r = CGRectIntersection(CGRectMake(part.origin.x * image.scale, part.origin.y * image.scale, part.size.width * image.scale, part.size.height * image.scale),
                                    CGRectMake(0, 0, CGImageGetWidth(image.CGImage), CGImageGetHeight(image.CGImage)));
      CGImageRef cut = CGRectIsEmpty(r) ? NULL : CGImageCreateWithImageInRect(image.CGImage, CGRectIntegral(r));
      image = cut ? [UIImage imageWithCGImage:cut scale:image.scale orientation:UIImageOrientationUp] : nil;
      CGImageRelease(cut);
      png = image ? UIImagePNGRepresentation(image) : nil;
    }
    if (image && png) shot = [[XCUIScreenshot alloc] _apxInitWithImage:image data:png];
    else ApxUIFail(@"Failed to get a screenshot: nothing of it is on the screen");
  }
  [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
  return shot ?: [[XCUIScreenshot alloc] _apxInitWithImage:[UIImage new] data:[NSData data]];
}
@implementation XCUIElement (ApxPictures)
- (XCUIScreenshot *)screenshot {
  if (self._apxApplication == self) {
    if (self._apxApplication._apxIsCurrent) return shoot(CGRectNull);
    ApxUIFail(@"Failed to get a screenshot: Application %@ is not running", self._apxApplication._apxTargetName);
    return [[XCUIScreenshot alloc] _apxInitWithImage:[UIImage new] data:[NSData data]];
  }
  ApxUINode *n = [self _apxNode:[NSString stringWithFormat:@"get a screenshot of %@", self]];
  if (n && n->syntheticKeyboard) {
    ApxUIUnsupported(@"Screenshots of the software keyboard");
    n = nil;
  }
  return n ? shoot(n.frame) : [[XCUIScreenshot alloc] _apxInitWithImage:[UIImage new] data:[NSData data]];
}
@end
@implementation XCUIScreen
- (instancetype)init { return [self _apxInit]; }
- (instancetype)_apxInit { return [super init]; }
+ (XCUIScreen *)mainScreen {
  static XCUIScreen *screen;
  if (!screen) screen = [[self alloc] _apxInit];
  return screen;
}
+ (NSArray<XCUIScreen *> *)screens { return @[ self.mainScreen ]; }
- (XCUIScreenshot *)screenshot { return shoot(CGRectNull); }
@end

void ApxUIAttachments(XCTestCase *test, NSArray<XCTAttachment *> *kept) {
  const char *folder = apx_param("uiAttachments");
  if (!folder) return;
  NSString *dir = [@(folder) stringByAppendingPathComponent:[NSString stringWithFormat:@"%@.%@", NSStringFromClass(test.class), ApxTestMethod(test.invocation.selector)]];
  NSDictionary *endings = @{@"public.png" : @"png", @"public.jpeg" : @"jpg", @"public.plain-text" : @"txt", @"public.json" : @"json", @"public.xml" : @"xml", @"public.utf8-plain-text" : @"txt"};
  NSMutableArray<NSArray *> *files = [NSMutableArray array];
  [kept enumerateObjectsUsingBlock:^(XCTAttachment *a, NSUInteger i, BOOL *stop) {
    NSString *name = [[a.name ?: @"attachment" componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"/\n\r\0"]] componentsJoinedByString:@"_"];
    NSString *ending = endings[a.uniformTypeIdentifier ?: @""] ?: @"data";
    if ([name.pathExtension isEqual:ending]) name = name.stringByDeletingPathExtension;
    [files addObject:@[ [NSString stringWithFormat:@"%lu %@.%@", (unsigned long)i + 1, name, ending], a._apxData ?: [NSData data] ]];
  }];
  // As Xcode does by itself: what the screen showed when the test failed.
  if (ApxUITesting() && test.testRun.totalFailureCount && ApxUIRunning()) {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"uitest-%d-failure.png", getpid()]];
    NSData *png = [ApxUIAsk([@"shot " stringByAppendingString:path]) hasPrefix:@"error"] ? nil : [NSData dataWithContentsOfFile:path];
    [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
    if (png) [files addObject:@[ @"failure.png", png ]];
  }
  if (!files.count) return;
  NSError *error = nil;
  BOOL ok = [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:&error];
  for (NSArray *f in files) ok = ok && [f[1] writeToFile:[dir stringByAppendingPathComponent:f[0]] options:NSDataWritingAtomic error:&error];
  if (!ok) [test.testRun recordFailureWithDescription:[NSString stringWithFormat:@"Cannot write the attachments: %@", error.localizedDescription] inFile:nil atLine:0 expected:NO];
}

// ---- The device ----
@implementation XCUILocation
- (instancetype)initWithLocation:(CLLocation *)location {
  if ((self = [super init])) _location = [location copy];
  return self;
}
- (NSString *)debugDescription { return [NSString stringWithFormat:@"<XCUILocation: %@>", _location]; }
@end

@implementation XCUIDevice
+ (XCUIDevice *)sharedDevice {
  static XCUIDevice *device;
  if (!device) device = [self new];
  return device;
}
// The device is there without the app, and stays as it is when the app ends: what it is set to goes to the app that runs, and to each one launched
// from now on. Observed: 0 until a test turns it.
static NSString *const orientations[] = {@"unknown", @"portrait", @"portraitUpsideDown", @"landscapeLeft", @"landscapeRight"};
static UIDeviceOrientation held;
- (UIDeviceOrientation)orientation { return held; }
- (void)setOrientation:(UIDeviceOrientation)orientation {
  if (orientation < 1 || orientation > 4) { ApxUIUnsupported([NSString stringWithFormat:@"XCUIDevice.orientation = %ld", (long)orientation]); return; }
  held = orientation;
  apx_target_option("--orientation", @(orientation).stringValue.UTF8String);
  if (ApxUIRunning() && ApxUIDo(@"turn the device", [@"xcui orientation " stringByAppendingString:orientations[orientation]])) ApxUISettle();
}
static BOOL dark(void) {
  const char *now = apx_param("appearance");
  return now && !strcasecmp(now, "dark");
}
- (XCUIDeviceAppearance)appearance { return dark() ? XCUIDeviceAppearanceDark : XCUIDeviceAppearanceLight; }
- (void)setAppearance:(XCUIDeviceAppearance)appearance {
  if (appearance != XCUIDeviceAppearanceDark && appearance != XCUIDeviceAppearanceLight) { ApxUIUnsupported(@"XCUIDevice.appearance = .unspecified"); return; }
  const char *to = appearance == XCUIDeviceAppearanceDark ? "dark" : "light";
  apx_set_param("appearance", to);
  apx_target_option("--appearance", to);
  if (ApxUIRunning() && ApxUIDo(@"change the appearance", [@"appearance " stringByAppendingString:@(to)])) ApxUISettle();
}
// Only Home has a device button command in UIKit/core/Control.m. Asking about an absent button is valid.
static NSString *buttonCommand(XCUIDeviceButton button) {
  return button == XCUIDeviceButtonHome ? @"home" : nil;
}
- (BOOL)hasHardwareButton:(XCUIDeviceButton)button {
  return buttonCommand(button) != nil;
}
- (void)pressButton:(XCUIDeviceButton)button {
  NSString *command = buttonCommand(button);
  if (!command) ApxUIUnsupported([NSString stringWithFormat:@"XCUIDevice.press of button %ld", (long)button]);
  else if (ApxUIRunning() && ApxUIDo(@"press Home", command)) ApxUISettle();
}
- (BOOL)supportsPointerInteraction { return NO; }
- (XCUISiriService *)siriService { ApxUIUnsupported(@"XCUIDevice.siriService"); return nil; }
- (XCUISystem *)system { ApxUIUnsupported(@"XCUIDevice.system"); return nil; }
static XCUILocation *proxyLocation;
- (XCUILocation *)location { return proxyLocation; }
- (void)setLocation:(XCUILocation *)location {
  // The runner keeps the original --location as the device's own fix. Clearing the proxy restores it.
  NSString *value = @(apx_param("location") ?: "none");
  if (location) {
    CLLocation *fix = location.location;
    if (!fix || !CLLocationCoordinate2DIsValid(fix.coordinate)) {
      ApxUIFail(@"Cannot simulate an invalid location: %@", location.debugDescription);
      return;
    }
    // CLLocationManager's place() reads the same value on launch and on a move.
    value = [NSString stringWithFormat:@"%.17g %.17g %.17g xcui %.17g %.17g %.17g %.17g %.17g %.17g",
             fix.coordinate.latitude, fix.coordinate.longitude, fix.altitude, fix.course, fix.speed,
             fix.horizontalAccuracy, fix.verticalAccuracy, fix.courseAccuracy, fix.speedAccuracy];
  }
  BOOL running = ApxUIRunning();
  if (running && !ApxUIDo(@"set the device location", [@"location " stringByAppendingString:value])) return;
  proxyLocation = location;
  apx_target_option("--location", value.UTF8String);
  if (running) ApxUISettle();
}
@end
