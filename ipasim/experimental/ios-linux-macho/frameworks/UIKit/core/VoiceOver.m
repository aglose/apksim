// The cursor of a VoiceOver that does not speak: the order in which it would read the screen, the element it is on, and what it does there.
// The command `voiceover` moves it, and so does an app that posts a change of the screen or the layout.
// UNDOCUMENTED on a phone, and chosen here: views come in the order of the tree, a navigation bar before what it stands over.
#import "UIKitCore_Private.h"
#import "../controls/Controls_Private.h"
#include <math.h>
#include <string.h>

// What SwiftUI's views say of their place among the others: nil, or a number, of which the higher comes first.
@interface NSObject (ApxReadingOrder)
- (NSNumber *)_apxAccessibilityPriority;
- (BOOL)_apxAccessibilityContains;  // its elements are in order among themselves
@end

#define DEPTH 256
#define LIMIT 4000

// ---- The order ----
@interface _ApxRead : NSObject {
 @public
  id element;
  double priority;
}
@end
@implementation _ApxRead
@end

static BOOL isContainer(UIView *v) {
  if ([v isKindOfClass:[UIScrollView class]] || [v isKindOfClass:[UITableViewCell class]] ||
      [v isKindOfClass:[UICollectionReusableView class]] || [v.nextResponder isKindOfClass:[UIViewController class]])
    return YES;
  return [v respondsToSelector:@selector(_apxAccessibilityContains)] && [v _apxAccessibilityContains];
}
static BOOL isSilent(UIView *v) {
  return v.hidden || v.alpha <= 0.001 || v.accessibilityElementsHidden;
}
// A modal view, or one that has nothing else in it: SwiftUI puts a view into others of its own.
static BOOL hasModal(UIView *v, int depth) {
  if (isSilent(v) || depth > DEPTH) return NO;
  if (v.accessibilityViewIsModal) return YES;
  UIView *only = nil;
  for (UIView *s in v.subviews) {
    if (isSilent(s)) continue;
    if (only) return NO;
    only = s;
  }
  return only && hasModal(only, depth + 1);
}
// The cells of a list are among its subviews in the order in which they came, which is another after scrolling back.
static NSArray<UIView *> *insideOf(UIView *v) {
  if (![v isKindOfClass:[UITableView class]] && ![v isKindOfClass:[UICollectionView class]]) return v.subviews;
  BOOL rtl = apx_right_to_left(v);
  return [v.subviews sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(UIView *a, UIView *b) {
    CGPoint p = a.frame.origin, q = b.frame.origin;
    if (fabs(p.y - q.y) > 0.5) return p.y < q.y ? NSOrderedAscending : NSOrderedDescending;
    return p.x == q.x ? NSOrderedSame : (p.x < q.x) != rtl ? NSOrderedAscending : NSOrderedDescending;
  }];
}
static void gather(id e, double priority, int depth, NSHashTable *seen, NSMutableArray<_ApxRead *> *out) {
  if (!e || depth > DEPTH || out.count >= LIMIT || [seen containsObject:e]) return;
  [seen addObject:e];
  UIView *v = [e isKindOfClass:[UIView class]] ? e : nil;
  if (v ? isSilent(v) : [e accessibilityElementsHidden]) return;
  if ([e respondsToSelector:@selector(_apxAccessibilityPriority)]) {
    NSNumber *own = [e _apxAccessibilityPriority];
    if (own) priority = own.doubleValue;
  }
  if ([e isAccessibilityElement]) {
    BOOL empty = [v isKindOfClass:[UILabel class]] && !((UILabel *)v).text.length && !v.accessibilityLabel.length;
    if (empty || CGRectIsEmpty([e accessibilityFrame])) return;
    _ApxRead *r = [_ApxRead new];
    r->element = e;
    r->priority = priority;
    [out addObject:r];
    return;
  }
  // The order that an app gives is kept as it is.
  NSArray *given = ApxAccessibilityElementsOf(e);
  BOOL contains = given || (v && isContainer(v));
  NSMutableArray<_ApxRead *> *mine = contains ? [NSMutableArray array] : out;
  NSMutableArray *inside = [NSMutableArray array];
  if (given) {
    [inside addObjectsFromArray:given];
  } else {
    NSArray<UIView *> *subviews = insideOf(v);
    for (UIView *s in subviews)
      if ([s isKindOfClass:[UINavigationBar class]]) [inside addObject:s];
    for (UIView *s in subviews)
      if (![s isKindOfClass:[UINavigationBar class]]) [inside addObject:s];
    // Documented: beside a modal view the others are not there.
    for (UIView *s in subviews.reverseObjectEnumerator) {
      if (!hasModal(s, depth + 1)) continue;
      [inside setArray:@[ s ]];
      break;
    }
  }
  for (id s in inside) gather(s, contains ? 0 : priority, depth + 1, seen, mine);
  if (!contains) return;
  if (!given)
    [mine sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(_ApxRead *a, _ApxRead *b) {
      return a->priority > b->priority ? NSOrderedAscending : a->priority < b->priority ? NSOrderedDescending : NSOrderedSame;
    }];
  for (_ApxRead *r in mine) r->priority = priority;
  [out addObjectsFromArray:mine];
}
static NSArray *order(id from) {
  NSMutableArray<_ApxRead *> *found = [NSMutableArray array];
  NSHashTable *seen = [NSHashTable hashTableWithOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality];
  if (from) {
    gather(from, 0, 0, seen, found);
  } else {
    for (UIWindow *w in ApxWindows) {
      // What a controller presents is all there is to read in its window.
      UIView *top = nil;
      UIViewController *c = apx_vc_top(w);
      if (c.presentingViewController)
        for (top = c.viewIfLoaded; top && top.superview != w;) top = top.superview;
      gather(top ?: w, 0, 0, seen, found);
    }
  }
  NSMutableArray *all = [NSMutableArray array];
  for (_ApxRead *r in found) [all addObject:r->element];
  return all;
}

// ---- The cursor ----
static __weak UIView *gView;  // a view goes when the app lets it go, and its focus with it
static id gElement;           // an element of a drawing may have been made only for the question
static id focused(void) {
  if (gView && !gView.window) return nil;
  return gView ?: gElement;
}
// A control without words of its own has those of what is in it.
static void wordsIn(UIView *v, int depth, NSMutableArray *out) {
  if (isSilent(v) || depth > DEPTH) return;
  NSString *s = v.accessibilityLabel.length ? v.accessibilityLabel : [v isKindOfClass:[UILabel class]] ? ((UILabel *)v).text : nil;
  if (s.length) return [out addObject:s];
  for (UIView *inner in v.subviews) wordsIn(inner, depth + 1, out);
}
static NSString *wordsOf(id e) {
  NSString *label = [e accessibilityLabel];
  if (!label.length && [e isKindOfClass:[UIButton class]]) label = ((UIButton *)e).currentTitle;
  if (!label.length && [e isKindOfClass:[UILabel class]]) label = ((UILabel *)e).text;
  if (!label.length && [e isKindOfClass:[UIView class]]) {
    NSMutableArray *words = [NSMutableArray array];
    wordsIn(e, 0, words);
    label = [words componentsJoinedByString:@", "];
  }
  if (!label.length) label = [e accessibilityValue];
  if (!label.length && [e respondsToSelector:@selector(accessibilityIdentifier)]) label = [e accessibilityIdentifier];
  return label.length ? label : NSStringFromClass([e class]);
}
// Its own, or that of a view that has only this in it, as SwiftUI puts one modifier's view around another's.
static NSString *identifierOf(id e) {
  NSString *own = [e respondsToSelector:@selector(accessibilityIdentifier)] ? [e accessibilityIdentifier] : nil;
  if (own.length || ![e isKindOfClass:UIView.class]) return own;
  for (UIView *v = ((UIView *)e).superview; v && v.subviews.count == 1; v = v.superview)
    if (v.accessibilityIdentifier.length) return v.accessibilityIdentifier;
  return nil;
}
static BOOL isSame(id a, id b) {
  if (a == b) return YES;
  if ([a isKindOfClass:[UIView class]] || [b isKindOfClass:[UIView class]] || !a || !b) return NO;
  return [wordsOf(a) isEqualToString:wordsOf(b)] && CGRectEqualToRect([a accessibilityFrame], [b accessibilityFrame]);
}
void ApxAccessibilityFocus(id e) {
  id was = gView ?: gElement;
  if (was == e) return;
  BOOL isView = [e isKindOfClass:[UIView class]];
  gView = isView ? e : nil;
  gElement = isView ? nil : e;
  [was accessibilityElementDidLoseFocus];
  [e accessibilityElementDidBecomeFocused];
  NSMutableDictionary *info = [NSMutableDictionary dictionary];
  info[UIAccessibilityFocusedElementKey] = e;
  info[UIAccessibilityUnfocusedElementKey] = was;
  info[UIAccessibilityAssistiveTechnologyKey] = UIAccessibilityNotificationVoiceOverIdentifier;
  [[NSNotificationCenter defaultCenter] postNotificationName:UIAccessibilityElementFocusedNotification object:nil userInfo:info];
}
id UIAccessibilityFocusedElement(NSString *identifier) {
  BOOL asked = !identifier || [identifier isEqualToString:UIAccessibilityNotificationVoiceOverIdentifier];
  return asked && UIAccessibilityIsVoiceOverRunning() ? focused() : nil;
}
BOOL ApxAccessibilityIsFocused(id e) { return UIAccessibilityIsVoiceOverRunning() && isSame(focused(), e); }

static id outward(id e) {  // a view's controller comes after it, as for events
  if ([e isKindOfClass:[UIResponder class]] && ![e isKindOfClass:[UIAccessibilityElement class]]) return ((UIResponder *)e).nextResponder;
  return [e respondsToSelector:@selector(accessibilityContainer)] ? [e accessibilityContainer] : nil;
}
static NSUInteger placeOf(id wanted, NSArray *all) {
  if (!wanted) return NSNotFound;
  NSUInteger itself = [all indexOfObjectIdenticalTo:wanted];  // two can have the same words in the same place
  if (itself != NSNotFound) return itself;
  return [all indexOfObjectPassingTest:^BOOL(id e, NSUInteger n, BOOL *stop) { return isSame(e, wanted); }];
}
// Another screen came or went. The cursor stays where it is if that can still be read, and else begins again.
void ApxAccessibilityScreenIsAnother(void) {
  if (!UIAccessibilityIsVoiceOverRunning()) return;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!UIAccessibilityIsVoiceOverRunning()) return;
    NSArray *all = order(nil);
    if (placeOf(focused(), all) == NSNotFound) ApxAccessibilityFocus(all.firstObject);
  });
}
void ApxAccessibilityMoved(UIAccessibilityNotifications notification, id argument) {
  if (!UIAccessibilityIsVoiceOverRunning()) return;
  if ([argument isKindOfClass:[NSString class]] || [argument isKindOfClass:[NSAttributedString class]]) argument = nil;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!UIAccessibilityIsVoiceOverRunning()) return;
    if (argument) {
      id e = order(argument).firstObject;
      if (e) ApxAccessibilityFocus(e);
    } else if (notification == UIAccessibilityScreenChangedNotification || !focused()) {
      ApxAccessibilityFocus(order(nil).firstObject);
    }
  });
}

// ---- Commands ----
static UIView *hostOf(id e) {
  for (int i = 0; e && i < DEPTH; i++) {
    if ([e isKindOfClass:[UIView class]]) return e;
    e = [e respondsToSelector:@selector(accessibilityContainer)] ? [e accessibilityContainer] : nil;
  }
  return nil;
}
static BOOL scrollPage(UIScrollView *s, UIAccessibilityScrollDirection d) {
  CGPoint at = s.contentOffset, to = at;
  UIEdgeInsets in = s.adjustedContentInset;
  CGSize page = CGSizeMake(s.bounds.size.width - in.left - in.right, s.bounds.size.height - in.top - in.bottom);
  if (d == UIAccessibilityScrollDirectionNext || d == UIAccessibilityScrollDirectionPrevious) {
    BOOL next = d == UIAccessibilityScrollDirectionNext, tall = s.contentSize.height > page.height + 0.5;
    d = tall ? (next ? UIAccessibilityScrollDirectionDown : UIAccessibilityScrollDirectionUp)
             : (next ? UIAccessibilityScrollDirectionRight : UIAccessibilityScrollDirectionLeft);
  }
  if (d == UIAccessibilityScrollDirectionDown) to.y += page.height;
  if (d == UIAccessibilityScrollDirectionUp) to.y -= page.height;
  if (d == UIAccessibilityScrollDirectionRight) to.x += page.width;
  if (d == UIAccessibilityScrollDirectionLeft) to.x -= page.width;
  to.x = fmax(-in.left, fmin(to.x, s.contentSize.width + in.right - s.bounds.size.width));
  to.y = fmax(-in.top, fmin(to.y, s.contentSize.height + in.bottom - s.bounds.size.height));
  if (!s.scrollEnabled || (fabs(to.x - at.x) < 0.5 && fabs(to.y - at.y) < 0.5)) return NO;
  [s _apxSetOffset:to];
  return YES;
}
static char *say(NSString *text) { return strdup(text.UTF8String); }
static void reveal(id e) {
  UIView *host = hostOf(e);
  if (host) ApxReveal(host, [host convertRect:[e accessibilityFrame] fromCoordinateSpace:[UIScreen mainScreen].coordinateSpace]);
}
static char *moveTo(id e) {
  ApxAccessibilityFocus(e);
  reveal(e);
  return say(wordsOf(e));
}
void ApxVoiceOver(BOOL on) {
  if (on == UIAccessibilityIsVoiceOverRunning()) return;
  if (!on) ApxAccessibilityFocus(nil);
  apx_set_param("voiceOver", on ? "1" : NULL);
  if (on) ApxAccessibilityMoved(UIAccessibilityScreenChangedNotification, nil);  // before the app hears of it, which may move the cursor itself
  [[NSNotificationCenter defaultCenter] postNotificationName:UIAccessibilityVoiceOverStatusDidChangeNotification object:nil];
  ApxTraitsUpdate(^{});
}
// The places of an element, or itself if it does not say any (an empty list says that there are none).
static BOOL placeNamed(NSString *name, NSArray *all, BOOL drop, CGPoint *at) {
  for (id e in all)
    for (id o = e; o; o = outward(o))
      for (UIAccessibilityLocationDescriptor *d in drop ? [o accessibilityDropPointDescriptors] : [o accessibilityDragSourceDescriptors]) {
        UIView *v = d.view;
        if (![d.name isEqualToString:name] || !v.window) continue;
        *at = [v convertPoint:d.point toCoordinateSpace:[UIScreen mainScreen].coordinateSpace];
        return YES;
      }
  for (id e in all) {
    if ((drop ? [e accessibilityDropPointDescriptors] : [e accessibilityDragSourceDescriptors]) || ![wordsOf(e) isEqualToString:name]) continue;
    *at = [e accessibilityActivationPoint];
    return YES;
  }
  return NO;
}
char *ApxVoiceOverDrag(NSString *text, CGPoint *from, CGPoint *to) {
  if (!UIAccessibilityIsVoiceOverRunning()) return say(@"error: voiceover is off");
  NSRange between = [text rangeOfString:@" > "];
  if (!text || between.location == NSNotFound) return say(@"error: voiceover drag SOURCE > PLACE");
  NSString *source = [text substringToIndex:between.location], *place = [text substringFromIndex:NSMaxRange(between)];
  NSArray *all = order(nil);
  if (!placeNamed(source, all, NO, from)) return say([@"not found: " stringByAppendingString:source]);
  return placeNamed(place, all, YES, to) ? NULL : say([@"not found: " stringByAppendingString:place]);
}
char *ApxVoiceOverCommand(int argc, char **argv, NSString *text, CGPoint *tap) {
#define IS(s) (!strcmp(argv[1], s))
  if (!UIAccessibilityIsVoiceOverRunning()) return say(@"error: voiceover is off");
  NSArray *all = order(nil);
  if (IS("elements")) {
    NSMutableArray *words = [NSMutableArray array];
    for (id e in all) [words addObject:wordsOf(e)];
    NSData *json = [NSJSONSerialization dataWithJSONObject:words options:0 error:NULL];
    return say([[NSString alloc] initWithData:json encoding:NSUTF8StringEncoding]);
  }
  id now = focused();
  NSUInteger place = placeOf(now, all);
  if (now && place == NSNotFound) {  // what it was on is no longer there, or something is over it
    ApxAccessibilityFocus(nil);
    now = nil;
  }
  if (IS("next") || IS("previous")) {
    if (!all.count) return say(@"error: nothing to read");
    if (!now) return moveTo(all.firstObject);
    NSInteger i = (NSInteger)place + (IS("next") ? 1 : -1);
    return i < 0 || i >= (NSInteger)all.count ? say(@"end") : moveTo(all[i]);
  }
  if (IS("focus")) {
    if (!text.length) return say(@"error: voiceover focus TEXT");
    for (id e in all) {
      if (![wordsOf(e) isEqualToString:text] && ![identifierOf(e) isEqualToString:text]) continue;
      return moveTo(e);
    }
    return say([@"not found: " stringByAppendingString:text]);
  }
  if (IS("focused")) return say(now ? wordsOf(now) : @"none");
  // From here on for the element under the cursor, or else for what it is in.
  static const char *const known[] = {"activate", "increment", "decrement", "escape", "magic-tap", "action", "scroll", "zoom"};
  BOOL isKnown = NO;
  for (size_t i = 0; i < sizeof known / sizeof *known; i++) isKnown |= IS(known[i]);
  if (isKnown && !now) return say(@"error: nothing has the focus");
  if (IS("activate")) {
    if ([now accessibilityActivate]) return say(@"ok");
    reveal(now);  // the app may have put the cursor on something that is scrolled away
    *tap = [now accessibilityActivationPoint];  // the caller's to do: a tap takes time
    return NULL;
  }
  if (IS("increment") || IS("decrement")) {
    if (!([now accessibilityTraits] & UIAccessibilityTraitAdjustable) && ![now isKindOfClass:[UISlider class]] && ![now isKindOfClass:[UIStepper class]])
      return say(@"error: not adjustable");
    if (([now isKindOfClass:[UIControl class]] && !((UIControl *)now).enabled) || ([now accessibilityTraits] & UIAccessibilityTraitNotEnabled)) return say(@"error: not enabled");
    IS("increment") ? [now accessibilityIncrement] : [now accessibilityDecrement];
    return say(@"ok");
  }
  if (IS("escape") || IS("magic-tap")) {
    for (id e = now; e; e = outward(e))
      if (IS("escape") ? [e accessibilityPerformEscape] : [e accessibilityPerformMagicTap]) return say(@"ok");
    return say(@"unhandled");
  }
  if (IS("action")) {
    for (id e = now; e; e = outward(e)) {
      for (UIAccessibilityCustomAction *a in [e accessibilityCustomActions]) {
        if (![a.name isEqualToString:text]) continue;
        if (a.actionHandler) return say(a.actionHandler(a) ? @"ok" : @"unhandled");
        id target = a.target;
        if (!target || !a.selector || ![target respondsToSelector:a.selector]) return say(@"unhandled");
        BOOL (*run)(id, SEL, id) = (BOOL (*)(id, SEL, id))[target methodForSelector:a.selector];
        return say(run(target, a.selector, a) ? @"ok" : @"unhandled");
      }
    }
    return say([@"not found: " stringByAppendingString:text ?: @""]);
  }
  if (IS("scroll") && argc > 2) {
    const char *names[] = {"right", "left", "up", "down", "next", "previous"};
    UIAccessibilityScrollDirection d = 0;
    for (int i = 0; i < 6; i++)
      if (!strcmp(argv[2], names[i])) d = i + UIAccessibilityScrollDirectionRight;
    if (!d) return say(@"error: voiceover scroll up|down|left|right|next|previous");
    for (id e = now; e; e = outward(e)) {
      if ([e accessibilityScroll:d]) return say(@"ok");
      if ([e isKindOfClass:[UIScrollView class]] && scrollPage(e, d)) return say(@"ok");
    }
    return say(@"unhandled");
  }
  if (IS("zoom") && argc > 2 && (!strcmp(argv[2], "in") || !strcmp(argv[2], "out"))) {
    CGPoint p = [now accessibilityActivationPoint];
    BOOL in = !strcmp(argv[2], "in");
    for (id e = now; e; e = outward(e))
      if (in ? [e accessibilityZoomInAtPoint:p] : [e accessibilityZoomOutAtPoint:p]) return say(@"ok");
    return say(@"unhandled");
  }
  return say(@"error: voiceover [on|off|elements|focused|next|previous|focus TEXT|activate|action NAME|drag SOURCE > PLACE|increment|decrement|"
             @"scroll DIRECTION|zoom in|out|escape|magic-tap]");
#undef IS
}
