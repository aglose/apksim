// `nodes`, `viewtree` and `tap-text`: the texts of the other iOS runners (docs/internals/ios-protocol.md), which the
// tools parse. Rects are device pixels.
#import "UIKitCore_Private.h"
#import <IOSurface/IOSurfaceObjC.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

@interface UIPickerView (ApxWheels)
- (BOOL)_apxRevealRow:(NSString *)title;
@end

#define DEPTH 256
#define LIMIT 4000

static NSString *quoted(NSString *v) {
  if (!v.length) return @"";
  NSString *s = [v stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
  s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
  s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
  return [s stringByReplacingOccurrencesOfString:@"\r" withString:@"\\r"];
}
// In a `nodes tree` record tabs separate fields and \x1e records.
static NSString *flat(NSString *v) {
  if (!v.length) return @"";
  for (NSString *sep in @[ @"\t", @"\n", @"\r", @"\x1e" ])
    v = [v stringByReplacingOccurrencesOfString:sep withString:@" "];
  return v;
}
static double pixels(void) {
  int w, h;
  double scale;
  ApxScreenSize(&w, &h, &scale);
  return scale;
}
static CGRect scaled(CGRect r) {
  double k = pixels();
  return CGRectMake(r.origin.x * k, r.origin.y * k, r.size.width * k, r.size.height * k);
}
static CGRect screenRect(UIView *v) {
  return scaled([v convertRect:v.bounds toCoordinateSpace:[UIScreen mainScreen].coordinateSpace]);
}
static CGRect elementRect(id e) { return scaled([e accessibilityFrame]); }
static CGRect wholeScreen(void) { return scaled([UIScreen mainScreen].bounds); }

static NSString *textOf(UIView *v) {
  if ([v isKindOfClass:[UILabel class]]) return ((UILabel *)v).text ?: @"";
  if ([v isKindOfClass:[UIButton class]]) return ((UIButton *)v).currentTitle ?: ((UIButton *)v).titleLabel.text ?: @"";
  if ([v isKindOfClass:[UITextField class]]) return ((UITextField *)v).text ?: @"";
  if ([v isKindOfClass:[UITextView class]]) return ((UITextView *)v).text ?: @"";
  if ([v isKindOfClass:[UISearchBar class]]) return ((UISearchBar *)v).text ?: @"";
  if ([v isKindOfClass:[UISegmentedControl class]]) {
    UISegmentedControl *s = (UISegmentedControl *)v;
    NSInteger i = s.selectedSegmentIndex;
    return i >= 0 && i < (NSInteger)s.numberOfSegments ? [s titleForSegmentAtIndex:i] ?: @"" : @"";
  }
  if ([v isKindOfClass:[UINavigationBar class]]) return ((UINavigationBar *)v).topItem.title ?: @"";
  return @"";
}
static NSString *hintOf(UIView *v) {
  NSString *p = nil;
  if ([v isKindOfClass:[UITextField class]]) p = ((UITextField *)v).placeholder;
  if ([v isKindOfClass:[UISearchBar class]]) p = ((UISearchBar *)v).placeholder;
  return p.length ? p : v.accessibilityHint ?: @"";
}
static NSString *labelOf(UIView *v, NSString *text) {
  NSString *label = v.accessibilityLabel ?: @"", *value = v.accessibilityValue ?: @"";
  BOOL says = value.length && ![value isEqualToString:text];
  if (!label.length || [label isEqualToString:text]) return says ? value : @"";
  return says && ![value isEqualToString:label] ? [NSString stringWithFormat:@"%@ (%@)", label, value] : label;
}
static BOOL editable(UIView *v) {
  if ([v isKindOfClass:[UITextField class]]) return ((UITextField *)v).enabled;
  if ([v isKindOfClass:[UITextView class]]) return ((UITextView *)v).editable;
  return [v isKindOfClass:[UISearchBar class]];
}
static BOOL secret(UIView *v) { return [v isKindOfClass:[UITextField class]] && ((UITextField *)v).secureTextEntry; }
static BOOL has(UIView *v, Class recognizer) {
  for (UIGestureRecognizer *g in v->_gestureRecognizers) {
    if (g.enabled && [g isKindOfClass:recognizer]) return YES;
  }
  return NO;
}
@interface UIGestureRecognizer (ApxSwiftUI)
- (BOOL)_apxIsTap;  // SwiftUI's one kind for all gestures says it
@end
static BOOL hasSwiftUITap(UIView *v) {
  for (UIGestureRecognizer *g in v->_gestureRecognizers) {
    if (g.enabled && [g respondsToSelector:@selector(_apxIsTap)] && [g _apxIsTap]) return YES;
  }
  return NO;
}
static BOOL clickable(UIView *v) {
  if (!v.userInteractionEnabled) return NO;
  if ([v isKindOfClass:[UIControl class]]) return ((UIControl *)v).enabled;
  if ([v isKindOfClass:[UITableViewCell class]] || [v isKindOfClass:[UICollectionViewCell class]]) return YES;
  if (v.accessibilityTraits & (UIAccessibilityTraitButton | UIAccessibilityTraitLink)) return YES;
  return has(v, [UITapGestureRecognizer class]) || hasSwiftUITap(v);
}
static BOOL longClickable(UIView *v) {
  return v.userInteractionEnabled && has(v, [UILongPressGestureRecognizer class]);
}
static BOOL scrollable(UIView *v) {
  if (![v isKindOfClass:[UIScrollView class]]) return NO;
  UIScrollView *s = (UIScrollView *)v;
  CGSize c = s.contentSize, b = s.bounds.size;
  return s.scrollEnabled && (c.height > b.height + 1 || c.width > b.width + 1);
}
static NSString *traitRole(UIAccessibilityTraits t) {
  if (t & UIAccessibilityTraitButton) return @"Button";
  if (t & UIAccessibilityTraitLink) return @"Link";
  if (t & UIAccessibilityTraitHeader) return @"Header";
  if (t & UIAccessibilityTraitSearchField) return @"SearchField";
  if (t & UIAccessibilityTraitAdjustable) return @"Slider";
  if (t & UIAccessibilityTraitImage) return @"Image";
  if (t & UIAccessibilityTraitStaticText) return @"StaticText";
  return nil;
}
static NSString *roleOf(UIView *v) {
  if ([v isKindOfClass:[UISwitch class]]) return @"Switch";  // it has the button trait
  NSString *r = traitRole(v.accessibilityTraits);
  if (r) return r;
  if ([v isKindOfClass:[UIButton class]]) return @"Button";
  if ([v isKindOfClass:[UITextField class]] || [v isKindOfClass:[UITextView class]]) return @"EditText";
  if ([v isKindOfClass:[UISlider class]]) return @"Slider";
  if ([v isKindOfClass:[UILabel class]]) return @"TextView";
  if ([v isKindOfClass:[UIImageView class]]) return @"ImageView";
  if ([v isKindOfClass:[UIScrollView class]]) return @"ScrollView";
  return NSStringFromClass([v class]);
}
static NSString *identifierOf(id e) {
  return [e respondsToSelector:@selector(accessibilityIdentifier)] ? [e accessibilityIdentifier] ?: @"" : @"";
}

static char *copied(NSString *s) { return strdup(s.UTF8String ?: ""); }

// ---- nodes ----
typedef struct { BOOL tree, ids; int count; CGRect screen; } Walk;

static void record(NSMutableString *out, int depth, id e, NSString *identifier, NSString *flags, CGRect r,
                   NSString *text, NSString *desc, NSString *hint, int number) {
  [out appendFormat:@"%d\t%@\t%@\t%@\t%d,%d,%d,%d\t%@\t%@\t%@", depth, NSStringFromClass([e class]), flat(identifier),
                    flags, (int)llround(CGRectGetMinX(r)), (int)llround(CGRectGetMinY(r)),
                    (int)llround(CGRectGetMaxX(r)), (int)llround(CGRectGetMaxY(r)), flat(text), flat(desc), flat(hint)];
  if (number) [out appendFormat:@"\tv%d", number];
  [out appendString:@"\x1e"];
}
static void appendRect(NSMutableString *out, CGRect r) {
  [out appendFormat:@"[%d,%d,%d,%d] ", (int)llround(CGRectGetMinX(r)), (int)llround(CGRectGetMinY(r)),
                    (int)llround(CGRectGetMaxX(r)), (int)llround(CGRectGetMaxY(r))];
}
static void appendField(NSMutableString *out, NSString *name, NSString *value) {
  if (value.length) [out appendFormat:@"%@=\"%@\" ", name, quoted(value)];
}
static void elementNodes(id e, int depth, Walk *w, NSHashTable *seen, NSMutableString *out) {
  if (depth > DEPTH || w->count >= LIMIT || [e isKindOfClass:[UIView class]] || [seen containsObject:e]) return;
  [seen addObject:e];
  int number = ++w->count;
  CGRect r = elementRect(e);
  NSString *text = [e accessibilityLabel] ?: @"", *hint = [e accessibilityHint] ?: @"",
           *value = [e accessibilityValue] ?: @"";
  NSString *desc = [value isEqualToString:text] ? @"" : value, *identifier = identifierOf(e);
  UIAccessibilityTraits t = [e accessibilityTraits];
  BOOL off = (t & UIAccessibilityTraitNotEnabled) != 0, away = !CGRectIntersectsRect(r, w->screen);
  BOOL click = (t & (UIAccessibilityTraitButton | UIAccessibilityTraitLink)) && !off;
  if (w->tree) {
    NSString *flags = [NSString stringWithFormat:@"%s%s%s", click ? "c" : "", off ? "d" : "", away ? "" : "v"];
    record(out, depth, e, identifier, flags, r, text, desc, hint, w->ids ? number : 0);
  } else if (text.length || hint.length || desc.length || identifier.length || click) {
    appendRect(out, r);
    if (click) [out appendString:@"clickable "];
    if (away) [out appendString:@"offscreen "];
    appendField(out, @"text", text);
    appendField(out, @"hint", hint);
    appendField(out, @"desc", desc);
    appendField(out, @"id", identifier);
    appendField(out, @"role", traitRole(t) ?: NSStringFromClass([e class]));
    if (click) [out appendString:@"actions=\"click\" "];
    [out appendString:@"; "];
  }
  for (id c in ApxAccessibilityElementsOf(e)) elementNodes(c, depth + 1, w, seen, out);
}
// A view that is fading out is transparent already by its alpha, and still to be seen: a toast is there until it is gone.
BOOL ApxViewShows(UIView *v) {
  if (v.hidden) return NO;
  return v.alpha > 0.001 || (v.layer.animationKeys.count && v.layer.presentationLayer.opacity > 0.01);
}
static void viewNodes(UIView *v, int depth, Walk *w, NSHashTable *seen, NSMutableString *out) {
  if (!ApxViewShows(v) || depth > DEPTH || w->count >= LIMIT) return;
  int number = ++w->count;
  CGRect r = screenRect(v);
  NSString *text = textOf(v), *hint = hintOf(v), *desc = labelOf(v, text),
           *identifier = v.accessibilityIdentifier ?: @"";
  BOOL edit = editable(v), pass = secret(v), click = clickable(v), hold = longClickable(v), scroll = scrollable(v);
  BOOL away = !CGRectIntersectsRect(r, w->screen);
  if (w->tree) {
    BOOL isSwitch = [v isKindOfClass:[UISwitch class]];
    BOOL off = [v isKindOfClass:[UIControl class]] && !((UIControl *)v).enabled;
    // Readers skip what is under a record that is not visible; a view that does not clip can have visible subviews.
    BOOL visible = !away || (!v.clipsToBounds && v->_subviews.count > 0);
    NSString *flags =
        [NSString stringWithFormat:@"%s%s%s%s%s%s%s%s%s", click ? "c" : "", hold ? "l" : "", edit ? "e" : "",
                                   isSwitch ? "k" : "", isSwitch && ((UISwitch *)v).on ? "K" : "", scroll ? "s" : "",
                                   pass ? "p" : "", off ? "d" : "", visible ? "v" : ""];
    record(out, depth, v, identifier, flags, r, pass ? @"" : text, desc, hint, w->ids ? number : 0);
  } else if (text.length || hint.length || desc.length || identifier.length || edit || click ||
             v.isAccessibilityElement) {
    appendRect(out, r);
    if (edit) [out appendString:pass ? @"password-field " : @"field "];
    if (click) [out appendString:@"clickable "];
    if (away) [out appendString:@"offscreen "];
    appendField(out, @"text", pass && text.length ? @"•••" : text);
    appendField(out, @"hint", hint);
    appendField(out, @"desc", desc);
    appendField(out, @"id", identifier);
    appendField(out, @"role", roleOf(v));
    NSMutableArray *actions = [NSMutableArray array];
    if (click) [actions addObject:@"click"];
    if (hold) [actions addObject:@"long-click"];
    if (edit) [actions addObject:@"set-text"];
    if (scroll) [actions addObject:@"scroll"];
    appendField(out, @"actions", [actions componentsJoinedByString:@","]);
    [out appendString:@"; "];
  }
  for (UIView *s in v.subviews) viewNodes(s, depth + 1, w, seen, out);
  for (id e in ApxAccessibilityElementsOf(v)) elementNodes(e, depth + 1, w, seen, out);
}
static NSHashTable *newSeen(void) {
  return
      [[NSHashTable alloc] initWithOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality
                                  capacity:64];
}
char *ApxNodes(int tree, int all, int ids) {
  NSMutableString *out = [NSMutableString string];
  Walk w = {.tree = tree != 0, .ids = ids != 0, .screen = wholeScreen()};
  for (UIWindow *window in [ApxWindows copy]) {
    if (!all && window.alpha <= 0.001) continue;
    viewNodes(window, 0, &w, newSeen(), out);
  }
  return copied(out);
}
// A view on the screen, half as large as that or more, with a picture that the app draws by itself.
static BOOL drawsItself(UIView *v, CGFloat least, int depth) {
  if (!ApxViewShows(v) || depth > DEPTH) return NO;
  CGRect r = CGRectIntersection(screenRect(v), wholeScreen());
  if (!CGRectIsNull(r) && r.size.width * r.size.height >= least) {
    if ([v.layer.contents isKindOfClass:IOSurface.class]) return YES;
    // Or that it is going to draw: its first picture may take a while, and until then only the kind of layer tells. Flutter's is its own.
    const char *app = NSBundle.mainBundle.bundlePath.fileSystemRepresentation;
    for (Class c = [v.layer class]; c && c != CALayer.class; c = [c superclass]) {
      const char *image = class_getImageName(c);
      if (!strcmp(class_getName(c), "CAMetalLayer") || !strcmp(class_getName(c), "CAEAGLLayer") || (app && image && !strncmp(image, app, strlen(app)))) return YES;
    }
  }
  for (UIView *s in v.subviews) if (drawsItself(s, least, depth + 1)) return YES;
  return NO;
}
BOOL ApxSaysNothingYet(void) {
  CGRect all = wholeScreen();
  BOOL engine = NO;
  for (UIWindow *w in [ApxWindows copy]) engine |= drawsItself(w, all.size.width * all.size.height / 2, 0);
  if (!engine) return NO;
  char *nodes = ApxNodes(0, 0, 0);
  BOOL nothing = !*nodes;
  free(nodes);
  return nothing;
}

// ---- viewtree ----
static void indent(NSMutableString *out, int depth) {
  for (int i = 0; i < depth; i++) [out appendString:@"  "];
}
static void appendPlace(NSMutableString *out, id e, NSString *identifier, CGRect r) {
  [out appendString:NSStringFromClass([e class])];
  if (identifier.length) [out appendFormat:@" #%@", quoted(identifier)];
  [out appendFormat:@" @%d,%d %dx%d", (int)llround(r.origin.x), (int)llround(r.origin.y), (int)llround(r.size.width),
                    (int)llround(r.size.height)];
}
static void elementTree(id e, int depth, int *count, NSHashTable *seen, NSMutableString *out) {
  if (depth > DEPTH || *count >= LIMIT || [e isKindOfClass:[UIView class]] || [seen containsObject:e]) return;
  [seen addObject:e];
  (*count)++;
  indent(out, depth);
  appendPlace(out, e, identifierOf(e), elementRect(e));
  UIAccessibilityTraits t = [e accessibilityTraits];
  if (t & (UIAccessibilityTraitButton | UIAccessibilityTraitLink)) [out appendString:@" click"];
  if (t & UIAccessibilityTraitNotEnabled) [out appendString:@" disabled"];
  NSString *label = [e accessibilityLabel], *value = [e accessibilityValue];
  if (label.length) [out appendFormat:@" text=\"%@\"", quoted(label)];
  if (value.length && ![value isEqualToString:label]) [out appendFormat:@" a11y=\"%@\"", quoted(value)];
  [out appendString:@"\n"];
  for (id c in ApxAccessibilityElementsOf(e)) elementTree(c, depth + 1, count, seen, out);
}
static void viewTree(UIView *v, int depth, int *count, NSHashTable *seen, NSMutableString *out) {
  if (depth > DEPTH || *count >= LIMIT) return;
  (*count)++;
  indent(out, depth);
  appendPlace(out, v, v.accessibilityIdentifier, screenRect(v));
  if (v.hidden) [out appendString:@" hidden"];
  if (v.alpha < 0.999) [out appendFormat:@" alpha=%.2f", v.alpha];
  if (!v.userInteractionEnabled) [out appendString:@" no-touch"];
  if (clickable(v)) [out appendString:@" click"];
  if (longClickable(v)) [out appendString:@" longclick"];
  if (v.isFirstResponder) [out appendString:@" focused"];
  NSString *text = textOf(v), *label = v.accessibilityLabel;
  if (text.length) [out appendFormat:@" text=\"%@\"", secret(v) ? @"•••" : quoted(text)];
  if (label.length && ![label isEqualToString:text]) [out appendFormat:@" a11y=\"%@\"", quoted(label)];
  [out appendString:@"\n"];
  for (UIView *s in v.subviews) viewTree(s, depth + 1, count, seen, out);
  for (id e in ApxAccessibilityElementsOf(v)) elementTree(e, depth + 1, count, seen, out);
}
char *ApxViewTree(void) {
  NSArray<UIWindow *> *windows = [ApxWindows copy];
  if (!windows.count) return copied(@"(no windows)\n");
  NSMutableString *out = [NSMutableString string];
  [windows enumerateObjectsUsingBlock:^(UIWindow *w, NSUInteger i, BOOL *stop) {
    CGRect r = screenRect(w);
    [out appendFormat:@"window %lu: %@@%d,%d %dx%d%@%@\n", (unsigned long)i, NSStringFromClass([w class]),
                      (int)llround(r.origin.x), (int)llround(r.origin.y), (int)llround(r.size.width),
                      (int)llround(r.size.height), w.isKeyWindow ? @" focused" : @"", w.hidden ? @" hidden" : @""];
    int count = 0;
    viewTree(w, 1, &count, newSeen(), out);
    [out appendFormat:@"  (%d %@)\n", count, count == 1 ? @"view" : @"views"];
  }];
  return copied(out);
}

// ---- tap-text ----
static BOOL same(NSString *s, NSString *wanted) {
  if (!s.length) return NO;
  s = [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  return s.length && [s.lowercaseString isEqualToString:wanted];
}
// Scrolls every scroll view around the view until the rect (the view's coordinates) shows.
BOOL ApxReveal(UIView *v, CGRect r) {
  BOOL moved = NO;
  // An element inside the view itself, such as a link of a text view.
  if ([v isKindOfClass:[UIScrollView class]] && !CGRectContainsRect(v.bounds, r))
    moved = [(UIScrollView *)v _apxRevealRect:r];
  for (UIScrollView *s = ApxScrollViewAround(v); s; s = ApxScrollViewAround(s)) {
    moved |= [s _apxRevealRect:[v convertRect:r toView:s]];
  }
  if (moved) ApxCACommit();
  return moved;
}
static BOOL covered(CGPoint at,
                    UIView *v) {  // something else than the view, its insides or what it is in gets a tap there
  double k = pixels();
  CGPoint p = CGPointMake(at.x / k, at.y / k);
  for (UIWindow *w in ApxWindows.reverseObjectEnumerator) {
    UIView *hit = [w hitTest:ApxFromScreen(p, w) withEvent:nil];
    if (hit) return ![hit isDescendantOfView:v] && ![v isDescendantOfView:hit];
  }
  return YES;
}
static BOOL centre(UIView *host, CGRect local, CGPoint *at) {
  CGRect screen = wholeScreen();
  id<UICoordinateSpace> space = [UIScreen mainScreen].coordinateSpace;
  for (int attempt = 0; attempt < 2; attempt++) {
    CGRect px = scaled([host convertRect:local toCoordinateSpace:space]), part = CGRectIntersection(px, screen);
    // What scrolls and clips around it cuts away.
    for (UIView *v = host; v && !CGRectIsNull(part); v = v->_superview) {
      if (v.clipsToBounds) part = CGRectIntersection(part, screenRect(v));
    }
    BOOL shows = !CGRectIsNull(part) && part.size.width > 0 && part.size.height > 0;
    if (shows) *at = CGPointMake(CGRectGetMidX(part), CGRectGetMidY(part));
    if (shows && part.size.height >= fmin(px.size.height, 40) - 1 && !covered(*at, host)) return YES;
    if (attempt || !ApxReveal(host, local)) return shows;
  }
  return NO;
}
static BOOL findElement(id e, UIView *host, NSString *wanted, int depth, NSHashTable *seen, CGPoint *at) {
  if (depth > DEPTH || [e isKindOfClass:[UIView class]] || [seen containsObject:e]) return NO;
  [seen addObject:e];
  if (same([e accessibilityLabel], wanted) || same([e accessibilityValue], wanted) ||
      same([e accessibilityHint], wanted) || same(identifierOf(e), wanted)) {
    CGRect local = [host convertRect:[e accessibilityFrame] fromCoordinateSpace:[UIScreen mainScreen].coordinateSpace];
    if (centre(host, local, at)) return YES;
  }
  for (id c in ApxAccessibilityElementsOf(e)) {
    if (findElement(c, host, wanted, depth + 1, seen, at)) return YES;
  }
  return NO;
}
static BOOL findView(UIView *v, NSString *wanted, int depth, NSHashTable *seen, CGPoint *at) {
  if (v.hidden || v.alpha <= 0.001 || depth > DEPTH) return NO;
  if (same(textOf(v), wanted) || same(v.accessibilityLabel, wanted) || same(hintOf(v), wanted) ||
      same(v.accessibilityIdentifier, wanted)) {
    if (centre(v, v.bounds, at)) {
      // A view that names another place to be tapped, as the row of a switch does, is tapped there.
      CGRect f = v.accessibilityFrame;
      CGPoint p = v.accessibilityActivationPoint;
      if (fabs(p.x - CGRectGetMidX(f)) > 1 || fabs(p.y - CGRectGetMidY(f)) > 1) {
        CGRect px = scaled(CGRectMake(p.x, p.y, 0, 0));
        if (CGRectContainsPoint(wholeScreen(), px.origin)) *at = px.origin;
      }
      return YES;
    }
  }
  // A window's own subviews are presentations over what they cover: topmost first.
  NSArray *subviews = depth ? v.subviews : v.subviews.reverseObjectEnumerator.allObjects;
  for (UIView *s in subviews) {
    if (findView(s, wanted, depth + 1, seen, at)) return YES;
  }
  for (id e in ApxAccessibilityElementsOf(v)) {
    if (findElement(e, v, wanted, depth + 1, seen, at)) return YES;
  }
  return NO;
}
// Rows of a picker's wheel exist only while they show: turns to one of that name.
static BOOL turnWheel(UIView *v, NSString *wanted, int depth) {
  if (v.hidden || v.alpha <= 0.001 || depth > DEPTH) return NO;
  if ([v isKindOfClass:[UIPickerView class]] && [(UIPickerView *)v _apxRevealRow:wanted]) return YES;
  for (UIView *s in v.subviews) {
    if (turnWheel(s, wanted, depth + 1)) return YES;
  }
  return NO;
}
BOOL ApxFindText(NSString *text, CGPoint *at) {
  NSString *wanted =
      [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
  if (!wanted.length) return NO;
  for (UIWindow *w in ApxWindows.reverseObjectEnumerator.allObjects) {
    if (w.alpha > 0.001 && findView(w, wanted, 0, newSeen(), at)) return YES;
  }
  for (UIWindow *w in ApxWindows.reverseObjectEnumerator.allObjects) {
    if (turnWheel(w, wanted, 0)) return findView(w, wanted, 0, newSeen(), at);
  }
  return NO;
}
