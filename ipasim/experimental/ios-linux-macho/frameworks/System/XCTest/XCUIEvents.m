// What a UI test does to an element or a place of the app. DESIGN.md has the whole; the gestures are played by the app's own process
// (UIKit/core/UITestTree.m and Control.m).
#import "XCTestPrivate.h"

XCUIGestureVelocity const XCUIGestureVelocityDefault = -10, XCUIGestureVelocitySlow = -20, XCUIGestureVelocityFast = -30;  // observed
XCUIKeyboardKey const XCUIKeyboardKeyDelete = @"\x7f", XCUIKeyboardKeyReturn = @"\r", XCUIKeyboardKeyEnter = @"\x03", XCUIKeyboardKeyTab = @"\t", XCUIKeyboardKeySpace = @" ",
    XCUIKeyboardKeyEscape = @"\x1b", XCUIKeyboardKeyUpArrow = @"\u2191", XCUIKeyboardKeyDownArrow = @"\u2193", XCUIKeyboardKeyLeftArrow = @"\u2190",
    XCUIKeyboardKeyRightArrow = @"\u2192", XCUIKeyboardKeyForwardDelete = @"\uf728", XCUIKeyboardKeyHome = @"\uf729", XCUIKeyboardKeyEnd = @"\uf72b",
    XCUIKeyboardKeyPageUp = @"\uf72c", XCUIKeyboardKeyPageDown = @"\uf72d";

// ---- Finding where, and the way there and back ----
// The element, and the place where a touch reaches it, once the app is quiet and nothing of the system's is in the way. NO: the test has failed.
// `key` is set instead when the touch is one of a key of the keyboard, which this runner does not draw.
static BOOL reach(XCUIElement *e, NSString *purpose, ApxUINode **node, CGPoint *at, NSString **key) {
  NSString *why = nil;
  for (int i = 0; i < 3; i++) {
    ApxUIInterruptions(e);
    ApxUINode *n = [e _apxNode:purpose];
    if (!n) return NO;
    NSString *answer = ApxUIAsk([NSString stringWithFormat:@"xcui hit %ld", (long)n->number]);
    if ([answer isEqual:@"gone"]) { why = @"it went away meanwhile"; continue; }
    if ([answer isEqual:@"away"]) { why = [NSString stringWithFormat:@"no part of it is on the screen, nor can be scrolled there: %@", n]; ApxUIPass(1); continue; }
    if ([answer isEqual:@"keys"]) { why = @"the keyboard covers this point"; ApxUIPass(1); continue; }
    if ([answer hasPrefix:@"error"]) { why = answer; break; }
    if (node) *node = n;
    if ([answer hasPrefix:@"key "]) {
      if (key) { *key = [answer substringFromIndex:4]; return YES; }
      why = @"a key of the keyboard can only be tapped here";
      break;
    }
    NSArray *parts = [answer componentsSeparatedByString:@" "];
    if (parts.count < 2) { why = answer; break; }
    *at = CGPointMake([parts[0] doubleValue], [parts[1] doubleValue]);
    return YES;
  }
  ApxUIFail(@"Failed to %@: %@", purpose, why);
  return NO;
}
static void play(NSString *purpose, NSString *command) {
  NSString *answer = ApxUIAsk(command);
  if (!ApxUIRunning()) return;  // it was touched, and that ended it: which fails the test when it is over
  if ([answer hasPrefix:@"error"]) ApxUIFail(@"Failed to %@: %@", purpose, answer);
  else ApxUISettle();
}
static void tap(CGPoint at, NSUInteger taps, NSUInteger fingers, double seconds, NSString *purpose, NSString *key) {
  if (key) {
    if (taps != 1 || fingers != 1 || seconds != 0.035) {
      ApxUIUnsupported(@"A multiple tap or long press on a software keyboard key");
      return;
    }
    play(purpose, [@"xcui key " stringByAppendingString:key]);
    return;
  }
  play(purpose, [NSString stringWithFormat:@"xcui tap %f %f %lu %lu %f", at.x, at.y, (unsigned long)taps, (unsigned long)fingers, seconds * 1000]);
}
// The speed of a drag that names none is UNDOCUMENTED, and so are the three that have a name: these are points a second.
static double speed(XCUIGestureVelocity v) { return v == XCUIGestureVelocitySlow ? 500 : v == XCUIGestureVelocityFast ? 2000 : v > 0 ? v : 1000; }
static void drag(CGPoint a, CGPoint b, double press, XCUIGestureVelocity v, double hold, NSString *purpose) {
  double seconds = hypot(b.x - a.x, b.y - a.y) / speed(v);
  play(purpose, [NSString stringWithFormat:@"xcui drag %f %f %f %f %f %f %f", a.x, a.y, b.x, b.y, press * 1000, seconds * 1000, hold * 1000]);
}
static NSString *to(NSString *verb, id what) { return [NSString stringWithFormat:@"%@ %@", verb, what]; }

@implementation XCUIElement (ApxEvents)
- (XCUICoordinate *)coordinateWithNormalizedOffset:(CGVector)offset {
  return [[XCUICoordinate alloc] _apxInitWithElement:self normalized:offset offset:CGVectorMake(0, 0)];
}
- (void)_apxTap:(NSUInteger)taps fingers:(NSUInteger)fingers seconds:(double)seconds purpose:(NSString *)verb {
  CGPoint at = CGPointZero;
  NSString *key = nil, *purpose = to(verb, self);
  if (!taps || !fingers || taps > 50 || fingers > 10) { ApxUIFail(@"Failed to %@: %lu taps with %lu fingers", purpose, (unsigned long)taps, (unsigned long)fingers); return; }
  if (!reach(self, purpose, NULL, &at, &key)) return;
  tap(at, taps, fingers, seconds, purpose, key);
}
- (void)tap { [self _apxTap:1 fingers:1 seconds:0.035 purpose:@"tap"]; }
- (void)doubleTap { [self _apxTap:2 fingers:1 seconds:0.035 purpose:@"double tap"]; }
- (void)twoFingerTap { [self _apxTap:1 fingers:2 seconds:0.035 purpose:@"tap with two fingers"]; }
- (void)tapWithNumberOfTaps:(NSUInteger)taps numberOfTouches:(NSUInteger)touches { [self _apxTap:taps fingers:touches seconds:0.035 purpose:@"tap"]; }
- (void)pressForDuration:(NSTimeInterval)duration { [self _apxTap:1 fingers:1 seconds:duration purpose:@"press"]; }
- (void)pressForDuration:(NSTimeInterval)duration thenDragToElement:(XCUIElement *)other {
  [self pressForDuration:duration thenDragToElement:other withVelocity:XCUIGestureVelocityDefault thenHoldForDuration:0];
}
- (void)pressForDuration:(NSTimeInterval)duration thenDragToElement:(XCUIElement *)other withVelocity:(XCUIGestureVelocity)velocity thenHoldForDuration:(NSTimeInterval)hold {
  CGPoint a = CGPointZero;
  NSString *purpose = [NSString stringWithFormat:@"press and drag %@", self];
  if (!reach(self, purpose, NULL, &a, NULL)) return;
  ApxUINode *end = [other _apxNode:[NSString stringWithFormat:@"drag to %@", other]];
  if (end) drag(a, CGPointMake(CGRectGetMidX(end.frame), CGRectGetMidY(end.frame)), duration, velocity, hold, purpose);
}

- (void)_apxSwipe:(CGVector)way velocity:(XCUIGestureVelocity)velocity name:(NSString *)name {
  CGPoint at = CGPointZero;
  ApxUINode *n = nil;
  NSString *purpose = to([@"swipe " stringByAppendingString:name], self);
  if (!reach(self, purpose, &n, &at, NULL)) return;
  CGRect screen = UIScreen.mainScreen.bounds;
  NSArray *size = [ApxUIAsk(@"xcui screen") componentsSeparatedByString:@" "];
  if (size.count == 2) screen.size = CGSizeMake([size[0] doubleValue], [size[1] doubleValue]);
  CGRect r = CGRectIntersection(n.frame, screen);
  // Observed: through the middle, 200 points far or, where the element is smaller, from 5 points inside of one edge to 5 points inside of the other.
  double length = way.dx ? r.size.width : r.size.height, reach = fmax(1, fmin(100, length / 2 - 5));
  CGPoint mid = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
  CGPoint a = CGPointMake(mid.x - way.dx * reach, mid.y - way.dy * reach), b = CGPointMake(mid.x + way.dx * reach, mid.y + way.dy * reach);
  double s = velocity == XCUIGestureVelocitySlow ? 680 : velocity == XCUIGestureVelocityFast ? 1260 : velocity > 0 ? velocity : 1000;
  play(purpose, [NSString stringWithFormat:@"xcui drag %f %f %f %f 0 %f 0", a.x, a.y, b.x, b.y, 2000 * reach / s]);
}
- (void)swipeUpWithVelocity:(XCUIGestureVelocity)v { [self _apxSwipe:CGVectorMake(0, -1) velocity:v name:@"up"]; }
- (void)swipeDownWithVelocity:(XCUIGestureVelocity)v { [self _apxSwipe:CGVectorMake(0, 1) velocity:v name:@"down"]; }
- (void)swipeLeftWithVelocity:(XCUIGestureVelocity)v { [self _apxSwipe:CGVectorMake(-1, 0) velocity:v name:@"left"]; }
- (void)swipeRightWithVelocity:(XCUIGestureVelocity)v { [self _apxSwipe:CGVectorMake(1, 0) velocity:v name:@"right"]; }
- (void)swipeUp { [self swipeUpWithVelocity:XCUIGestureVelocityDefault]; }
- (void)swipeDown { [self swipeDownWithVelocity:XCUIGestureVelocityDefault]; }
- (void)swipeLeft { [self swipeLeftWithVelocity:XCUIGestureVelocityDefault]; }
- (void)swipeRight { [self swipeRightWithVelocity:XCUIGestureVelocityDefault]; }

- (void)pinchWithScale:(CGFloat)scale velocity:(CGFloat)velocity {
  CGPoint at = CGPointZero;
  ApxUINode *n = nil;
  NSString *purpose = to(@"pinch", self);
  if (scale <= 0 || velocity == 0) { ApxUIFail(@"Failed to %@: scale %g with velocity %g", purpose, scale, velocity); return; }
  if (!reach(self, purpose, &n, &at, NULL)) return;
  // The wider of the two distances fits into the element. Which one Apple's takes is UNDOCUMENTED; the scale is what counts.
  double wide = fmax(40, fmin(n.frame.size.width, n.frame.size.height) * 0.8), k = UIScreen.mainScreen.scale, from = scale > 1 ? wide / scale : wide;
  NSString *scaleOf = ApxUIAsk(@"xcui scale");
  if (scaleOf.doubleValue > 0) k = scaleOf.doubleValue;
  double seconds = fmin(10, fmax(0.1, fabs(scale - 1) / fabs(velocity)));
  play(purpose, [NSString stringWithFormat:@"pinch %f %f %f %f %f", at.x * k, at.y * k, from * k, from * scale * k, seconds * 1000]);
}
- (void)rotate:(CGFloat)rotation withVelocity:(CGFloat)velocity {
  CGPoint at = CGPointZero;
  NSString *purpose = to(@"rotate", self);
  if (velocity == 0) { ApxUIFail(@"Failed to %@: velocity 0", purpose); return; }
  if (reach(self, purpose, NULL, &at, NULL))
    play(purpose, [NSString stringWithFormat:@"xcui twist %f %f %f %f", at.x, at.y, rotation, fmin(60, fabs(rotation / velocity)) * 1000]);
}
- (void)adjustToNormalizedSliderPosition:(CGFloat)position {
  NSString *purpose = to(@"adjust", self);
  CGPoint at = CGPointZero;
  ApxUINode *n = nil;
  position = fmax(0, fmin(1, position));
  // Documented as a best effort: the thumb is dragged there, and once more when it stayed off by more than a hair.
  for (int i = 0; i < 3; i++) {
    if (!reach(self, purpose, &n, &at, NULL)) return;
    if (n->position < 0) { ApxUIFail(@"Failed to %@: it is no slider", purpose); return; }
    if (fabs(n->position - position) < 0.005) return;
    CGRect r = n.frame;
    double thumb = fmin(r.size.height, 28), way = r.size.width - thumb, y = CGRectGetMidY(r);
    double from = r.origin.x + thumb / 2 + way * n->position, target = r.origin.x + thumb / 2 + way * position;
    drag(CGPointMake(from, y), CGPointMake(target, y), 0.05, 300, 0.1, purpose);
    if (!ApxUIRunning()) return;
  }
}
- (void)adjustToPickerWheelValue:(NSString *)value {
  NSString *purpose = to(@"adjust", self);
  CGPoint at = CGPointZero;
  ApxUINode *n = nil;
  if (!reach(self, purpose, &n, &at, NULL)) return;
  if (n.elementType != XCUIElementTypePickerWheel) { ApxUIFail(@"Failed to %@: it is no wheel of a picker", purpose); return; }
  play(purpose, [NSString stringWithFormat:@"xcui wheel %ld %@", (long)n->number, [value stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet]]);
}

- (void)typeText:(NSString *)text {
  NSString *purpose = [NSString stringWithFormat:@"synthesize event: type into %@", self];
  ApxUIInterruptions(self);
  ApxUINode *n = [self _apxNode:purpose];
  if (!n || !text.length) return;
  if (!n->typing) { ApxUIFail(@"Failed to synthesize event: Neither element nor any descendant has keyboard focus. Element: %@", n); return; }
  NSString *escaped = [text stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.alphanumericCharacterSet];
  if (!escaped) { ApxUIFail(@"Failed to %@: the text is not valid Unicode", purpose); return; }
  play(purpose, [@"xcui type " stringByAppendingString:escaped]);
}
- (void)typeKey:(NSString *)key modifierFlags:(XCUIKeyModifierFlags)flags {
  NSString *purpose = [NSString stringWithFormat:@"type a key into %@", self];
  NSDictionary *names = @{XCUIKeyboardKeyDelete : @"DEL", XCUIKeyboardKeyReturn : @"ENTER", XCUIKeyboardKeyEnter : @"ENTER", XCUIKeyboardKeyTab : @"TAB", XCUIKeyboardKeySpace : @"SPACE",
                          XCUIKeyboardKeyEscape : @"ESCAPE", @"\n" : @"ENTER"};
  unichar c = key.length == 1 ? [key characterAtIndex:0] : 0;
  NSString *name = names[key] ?: (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') ? names[key] ?: key.uppercaseString : nil;
  if (!name || flags & (XCUIKeyModifierCapsLock | XCUIKeyModifierFunction)) { ApxUIUnsupported([NSString stringWithFormat:@"XCUIElement.typeKey with the key %@", key]); return; }
  ApxUIInterruptions(self);
  if (![self _apxNode:purpose]) return;
  NSMutableString *command = [NSMutableString stringWithFormat:@"key %@ 1", name];
  if (flags & XCUIKeyModifierShift) [command appendString:@" shift"];
  if (flags & XCUIKeyModifierControl) [command appendString:@" ctrl"];
  if (flags & XCUIKeyModifierOption) [command appendString:@" alt"];
  if (flags & XCUIKeyModifierCommand) [command appendString:@" meta"];
  play(purpose, command);
}
+ (void)performWithKeyModifiers:(XCUIKeyModifierFlags)flags block:(void (NS_NOESCAPE ^)(void))block { ApxUIUnsupported(@"XCUIElement.perform(withKeyModifiers:block:)"); }
// A pointer is another device, which this runner has none of.
- (void)hover { ApxUIUnsupported(@"XCUIElement.hover"); }
- (void)click { ApxUIUnsupported(@"XCUIElement.click"); }
- (void)doubleClick { ApxUIUnsupported(@"XCUIElement.doubleClick"); }
- (void)rightClick { ApxUIUnsupported(@"XCUIElement.rightClick"); }
- (void)clickForDuration:(NSTimeInterval)duration thenDragToElement:(XCUIElement *)other { ApxUIUnsupported(@"XCUIElement.click(forDuration:thenDragTo:)"); }
- (void)clickForDuration:(NSTimeInterval)duration thenDragToElement:(XCUIElement *)other withVelocity:(XCUIGestureVelocity)velocity thenHoldForDuration:(NSTimeInterval)hold {
  ApxUIUnsupported(@"XCUIElement.click(forDuration:thenDragTo:withVelocity:thenHoldForDuration:)");
}
- (void)scrollByDeltaX:(CGFloat)x deltaY:(CGFloat)y { ApxUIUnsupported(@"XCUIElement.scroll(byDeltaX:deltaY:)"); }
@end

// ---- Places ----
@implementation XCUICoordinate {
  CGVector _normalized, _offset;
}
- (instancetype)init { return [self _apxInitWithElement:nil normalized:CGVectorMake(0, 0) offset:CGVectorMake(0, 0)]; }
- (instancetype)_apxInitWithElement:(XCUIElement *)element normalized:(CGVector)normalized offset:(CGVector)offset {
  if ((self = [super init])) { _referencedElement = element; _normalized = normalized; _offset = offset; }
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (XCUICoordinate *)coordinateWithOffset:(CGVector)offset {
  return [[XCUICoordinate alloc] _apxInitWithElement:_referencedElement normalized:_normalized offset:CGVectorMake(_offset.dx + offset.dx, _offset.dy + offset.dy)];
}
- (BOOL)_apxPlace:(CGPoint *)at purpose:(NSString *)purpose {
  ApxUINode *n = [_referencedElement _apxNode:purpose];
  CGRect r = n.frame;
  *at = CGPointMake(r.origin.x + r.size.width * _normalized.dx + _offset.dx, r.origin.y + r.size.height * _normalized.dy + _offset.dy);
  return n != nil;
}
- (CGPoint)screenPoint {
  CGPoint at = CGPointZero;
  return [self _apxPlace:&at purpose:to(@"get the place of", self)] ? at : CGPointZero;
}
- (NSString *)description {
  return [NSString stringWithFormat:@"{%.1f, %.1f} + {%.1f, %.1f} of %@", _normalized.dx, _normalized.dy, _offset.dx, _offset.dy, _referencedElement];
}
- (BOOL)_apxReach:(CGPoint *)at purpose:(NSString *)purpose key:(NSString **)key {
  ApxUIInterruptions(_referencedElement._apxApplication);  // system alerts only, on this coordinate's app
  if (![self _apxPlace:at purpose:purpose]) return NO;
  NSString *answer = ApxUIAsk([NSString stringWithFormat:@"xcui at %f %f", at->x, at->y]);
  if ([answer isEqual:@"ok"]) return YES;
  if (key && [answer hasPrefix:@"key "]) { *key = [answer substringFromIndex:4]; return YES; }
  ApxUIFail(@"Failed to %@: %@", purpose, [answer hasPrefix:@"key"] ? @"unsupported touch on the software keyboard" : answer);
  return NO;
}
- (void)_apxTap:(NSUInteger)taps seconds:(double)seconds purpose:(NSString *)verb {
  CGPoint at;
  NSString *purpose = to(verb, self);
  NSString *key = nil;
  if ([self _apxReach:&at purpose:purpose key:&key]) tap(at, taps, 1, seconds, purpose, key);
}
- (void)tap { [self _apxTap:1 seconds:0.035 purpose:@"tap"]; }
- (void)doubleTap { [self _apxTap:2 seconds:0.035 purpose:@"double tap"]; }
- (void)pressForDuration:(NSTimeInterval)duration { [self _apxTap:1 seconds:duration purpose:@"press"]; }
- (void)pressForDuration:(NSTimeInterval)duration thenDragToCoordinate:(XCUICoordinate *)other {
  [self pressForDuration:duration thenDragToCoordinate:other withVelocity:XCUIGestureVelocityDefault thenHoldForDuration:0];
}
- (void)pressForDuration:(NSTimeInterval)duration thenDragToCoordinate:(XCUICoordinate *)other withVelocity:(XCUIGestureVelocity)velocity thenHoldForDuration:(NSTimeInterval)hold {
  CGPoint a, b;
  NSString *purpose = to(@"press and drag", self);
  if ([self _apxReach:&a purpose:purpose key:NULL] && [other _apxPlace:&b purpose:to(@"drag to", other)]) drag(a, b, duration, velocity, hold, purpose);
}
- (void)hover { ApxUIUnsupported(@"XCUICoordinate.hover"); }
- (void)click { ApxUIUnsupported(@"XCUICoordinate.click"); }
- (void)doubleClick { ApxUIUnsupported(@"XCUICoordinate.doubleClick"); }
- (void)rightClick { ApxUIUnsupported(@"XCUICoordinate.rightClick"); }
- (void)clickForDuration:(NSTimeInterval)duration thenDragToCoordinate:(XCUICoordinate *)other { ApxUIUnsupported(@"XCUICoordinate.click(forDuration:thenDragTo:)"); }
- (void)scrollByDeltaX:(CGFloat)x deltaY:(CGFloat)y { ApxUIUnsupported(@"XCUICoordinate.scroll(byDeltaX:deltaY:)"); }
@end
