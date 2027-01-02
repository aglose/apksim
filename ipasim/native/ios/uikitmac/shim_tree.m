// In-process UIWindow/UIView hierarchy and UIAccessibility inspection for UIKitForMac apps.
// Mirrors the wire format of ViewTree.java and Nodes.java so apksim tooling (drive.py,
// crawl.py, mcp.py) works identically across Android and iOS.
#import "shim_tree.h"
#import "shim_input.h"

#import <objc/message.h>
#include <dlfcn.h>
#include <math.h>

static BOOL gCatalystA11yEnabled = NO;

// Enables in-process UIKit/SwiftUI accessibility so _UIHostingView populates its
// SwiftUI.AccessibilityNode tree (accessibilityElements). Because launcher.m isolates
// HOME / CFFIXED_USER_HOME into the app's data slot, this never touches host prefs.
static void ensure_catalyst_a11y_enabled_on_main(void) {
  if (gCatalystA11yEnabled) return;
  gCatalystA11yEnabled = YES;

  // 1. Activate process-local AppKit AXEnhancedUserInterface.
  Class nsAppCls = NSClassFromString(@"NSApplication");
  if (nsAppCls) {
    SEL selShared = NSSelectorFromString(@"sharedApplication");
    if ([nsAppCls respondsToSelector:selShared]) {
      id nsApp = ((id (*)(id, SEL))objc_msgSend)(nsAppCls, selShared);
      if (nsApp) {
        SEL selSetEnh = NSSelectorFromString(@"accessibilitySetEnhancedUserInterfaceAttribute:");
        SEL selSetVal = NSSelectorFromString(@"accessibilitySetValue:forAttribute:");
        if ([nsApp respondsToSelector:selSetEnh]) {
          ((void (*)(id, SEL, id))objc_msgSend)(nsApp, selSetEnh, @YES);
        } else if ([nsApp respondsToSelector:selSetVal]) {
          ((void (*)(id, SEL, id, id))objc_msgSend)(nsApp, selSetVal, @YES, @"AXEnhancedUserInterface");
        }
      }
    }
  }

  // 2. Enable UIKit/SwiftUI application accessibility bridge via libAccessibility.dylib.
  void *axLib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_LAZY);
  if (axLib) {
    typedef void (*AXSSetEnabledFn)(unsigned char);
    AXSSetEnabledFn setFn = (AXSSetEnabledFn)dlsym(axLib, "_AXSApplicationAccessibilitySetEnabled");
    if (setFn) {
      setFn(1);
    }
  }
  UIApplication *app = [UIApplication sharedApplication];
  SEL selStatus = NSSelectorFromString(@"_accessibilityStatusChanged:");
  if (app && [app respondsToSelector:selStatus]) {
    ((void (*)(id, SEL, id))objc_msgSend)(app, selStatus, nil);
  }
  [[NSNotificationCenter defaultCenter] postNotificationName:UIAccessibilityVoiceOverStatusDidChangeNotification
                                                      object:nil];

  // Pump the main runloop briefly once so SwiftUI's AccessibilityBridge builds its nodes.
  [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.08]];
}

static void run_tree_main_sync(dispatch_block_t block) {
  if ([NSThread isMainThread]) {
    block();
  } else {
    dispatch_sync(dispatch_get_main_queue(), block);
  }
}

NSArray<UIWindow *> *apksim_shim_all_windows(BOOL visibleOnly) {
  UIApplication *app = [UIApplication sharedApplication];
  if (!app) return @[];

  NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
  for (UIScene *scene in app.connectedScenes) {
    if (![scene isKindOfClass:[UIWindowScene class]]) continue;
    UIWindowScene *ws = (UIWindowScene *)scene;
    for (UIWindow *w in ws.windows) {
      if (visibleOnly && (w.hidden || w.alpha <= 0.001 || CGRectIsEmpty(w.bounds))) continue;
      [windows addObject:w];
    }
  }

  [windows sortUsingComparator:^NSComparisonResult(UIWindow *a, UIWindow *b) {
    if (a.windowLevel < b.windowLevel) return NSOrderedAscending;
    if (a.windowLevel > b.windowLevel) return NSOrderedDescending;
    return NSOrderedSame;
  }];
  return windows;
}

UIWindow *apksim_shim_key_window(void) {
  UIApplication *app = [UIApplication sharedApplication];
  if (!app) return nil;

  for (UIScene *scene in app.connectedScenes) {
    if (![scene isKindOfClass:[UIWindowScene class]]) continue;
    UIWindowScene *ws = (UIWindowScene *)scene;
    for (UIWindow *w in ws.windows) {
      if (w.isKeyWindow && !w.hidden) return w;
    }
  }
  NSArray<UIWindow *> *vis = apksim_shim_all_windows(YES);
  return vis.lastObject;
}

CGFloat apksim_shim_display_scale(UIWindow *window) {
  if (window) {
    CGFloat s = window.traitCollection.displayScale;
    if (s > 0.0) return s;
    if (window.contentScaleFactor > 0.0) return window.contentScaleFactor;
  }
  return 2.0;
}

CGPoint apksim_shim_window_offset(UIWindow *window) {
  if (!window) return CGPointZero;
#ifdef APKSIM_SIM_SHIM_ONLY
  return window.frame.origin;  // The simulator's framebuffer is the whole screen.
#else
  UIWindow *primary = apksim_shim_key_window() ?: window;
  return CGPointMake(window.frame.origin.x - primary.frame.origin.x,
                     window.frame.origin.y - primary.frame.origin.y);
#endif
}

// Bounds the recursion only (`seen` stops cycles): React Native and nested SwiftUI hierarchies pass 48 levels.
static const int kMaxTreeDepth = 256;

// Visited elements, by identity. Holds them strongly: an accessibilityElements getter that makes its elements
// afresh would otherwise free them mid-walk, and the next container's, at the same addresses, would look visited.
static NSHashTable *new_seen_set(void) {
  return [[NSHashTable alloc] initWithOptions:(NSPointerFunctionsStrongMemory |
                                               NSPointerFunctionsObjectPointerPersonality)
                                     capacity:256];
}

// Escapes quotes, backslashes, and line breaks identically to Nodes.quote().
static NSString *quote_value(NSString *v) {
  if (v.length == 0) return @"";
  NSMutableString *s = [v mutableCopy];
  [s replaceOccurrencesOfString:@"\\" withString:@"\\\\" options:0 range:NSMakeRange(0, s.length)];
  [s replaceOccurrencesOfString:@"\"" withString:@"\\\"" options:0 range:NSMakeRange(0, s.length)];
  [s replaceOccurrencesOfString:@"\n" withString:@"\\n" options:0 range:NSMakeRange(0, s.length)];
  [s replaceOccurrencesOfString:@"\r" withString:@"\\r" options:0 range:NSMakeRange(0, s.length)];
  return s;
}

// A `nodes tree` field: fields are separated by tabs and records by \x1e, so those and line breaks become spaces.
static NSString *flat_value(NSString *v) {
  if (v.length == 0) return @"";
  NSMutableString *s = [v mutableCopy];
  for (NSString *sep in @[@"\t", @"\n", @"\r", @"\x1e"]) {
    [s replaceOccurrencesOfString:sep withString:@" " options:0 range:NSMakeRange(0, s.length)];
  }
  return s;
}

// One `nodes tree` record exactly as Nodes.tree() writes it (scripts/crawl.py parses both): depth, class, id, flags,
// bounds, text, description, hint and, with `ids`, the node's id.
static void append_tree_record(NSMutableString *out, int depth, id el, NSString *resId, NSString *flags,
                               int l, int t, int r, int b, NSString *text, NSString *desc, NSString *hint,
                               int nodeId) {
  [out appendFormat:@"%d\t%@\t%@\t%@\t%d,%d,%d,%d\t%@\t%@\t%@", depth,
      NSStringFromClass([el class]) ?: @"UIView", flat_value(resId), flags, l, t, r, b,
      flat_value(text), flat_value(desc), flat_value(hint)];
  if (nodeId > 0) [out appendFormat:@"\tv%d", nodeId];
  [out appendString:@"\x1e"];
}

static NSString *extract_view_text(UIView *v) {
  if ([v isKindOfClass:[UILabel class]]) {
    return ((UILabel *)v).text ?: @"";
  }
  if ([v isKindOfClass:[UIButton class]]) {
    UIButton *btn = (UIButton *)v;
    return btn.currentTitle ?: btn.titleLabel.text ?: @"";
  }
  if ([v isKindOfClass:[UITextField class]]) {
    return ((UITextField *)v).text ?: @"";
  }
  if ([v isKindOfClass:[UITextView class]]) {
    return ((UITextView *)v).text ?: @"";
  }
  if ([v isKindOfClass:[UISearchBar class]]) {
    return ((UISearchBar *)v).text ?: @"";
  }
  if ([v isKindOfClass:[UISegmentedControl class]]) {
    UISegmentedControl *seg = (UISegmentedControl *)v;
    NSInteger idx = seg.selectedSegmentIndex;
    if (idx >= 0 && (NSUInteger)idx < seg.numberOfSegments) {
      return [seg titleForSegmentAtIndex:(NSUInteger)idx] ?: @"";
    }
  }
  if ([v isKindOfClass:[UINavigationBar class]]) {
    return ((UINavigationBar *)v).topItem.title ?: @"";
  }
  return @"";
}

static NSString *extract_view_hint(UIView *v) {
  if ([v isKindOfClass:[UITextField class]]) {
    NSString *ph = ((UITextField *)v).placeholder;
    if (ph.length > 0) return ph;
  }
  if ([v isKindOfClass:[UISearchBar class]]) {
    NSString *ph = ((UISearchBar *)v).placeholder;
    if (ph.length > 0) return ph;
  }
  return v.accessibilityHint ?: @"";
}

static NSString *extract_view_desc(UIView *v, NSString *text) {
  NSString *label = v.accessibilityLabel ?: @"";
  NSString *val = v.accessibilityValue ?: @"";
  if (label.length > 0 && ![label isEqualToString:text]) {
    if (val.length > 0 && ![val isEqualToString:label] && ![val isEqualToString:text]) {
      return [NSString stringWithFormat:@"%@ (%@)", label, val];
    }
    return label;
  }
  if (val.length > 0 && ![val isEqualToString:text]) {
    return val;
  }
  return @"";
}

static BOOL view_is_editable(UIView *v) {
  if ([v isKindOfClass:[UITextField class]]) return ((UITextField *)v).enabled;
  if ([v isKindOfClass:[UITextView class]]) return ((UITextView *)v).editable;
  if ([v isKindOfClass:[UISearchBar class]]) return YES;
  return NO;
}

static BOOL view_is_password(UIView *v) {
  if ([v isKindOfClass:[UITextField class]]) return ((UITextField *)v).secureTextEntry;
  return NO;
}

static BOOL view_is_clickable(UIView *v) {
  if (!v.userInteractionEnabled) return NO;
  if ([v isKindOfClass:[UIControl class]]) return ((UIControl *)v).enabled;
  if ([v isKindOfClass:[UITableViewCell class]] || [v isKindOfClass:[UICollectionViewCell class]]) return YES;
  UIAccessibilityTraits traits = v.accessibilityTraits;
  if ((traits & UIAccessibilityTraitButton) || (traits & UIAccessibilityTraitLink)) return YES;
  for (UIGestureRecognizer *gr in v.gestureRecognizers) {
    if (gr.enabled && [gr isKindOfClass:[UITapGestureRecognizer class]]) return YES;
  }
  return NO;
}

static BOOL view_is_long_clickable(UIView *v) {
  if (!v.userInteractionEnabled) return NO;
  for (UIGestureRecognizer *gr in v.gestureRecognizers) {
    if (gr.enabled && [gr isKindOfClass:[UILongPressGestureRecognizer class]]) return YES;
  }
  return NO;
}

static BOOL view_is_scrollable(UIView *v) {
  if (![v isKindOfClass:[UIScrollView class]]) return NO;
  UIScrollView *sv = (UIScrollView *)v;
  if (!sv.scrollEnabled) return NO;
  return sv.contentSize.height > sv.bounds.size.height + 1.0 ||
         sv.contentSize.width > sv.bounds.size.width + 1.0;
}

static NSString *view_role(UIView *v) {
  if ([v isKindOfClass:[UISwitch class]]) return @"Switch";  // UIKit gives a switch the button trait too
  UIAccessibilityTraits traits = v.accessibilityTraits;
  if (traits & UIAccessibilityTraitButton) return @"Button";
  if (traits & UIAccessibilityTraitLink) return @"Link";
  if (traits & UIAccessibilityTraitHeader) return @"Header";
  if (traits & UIAccessibilityTraitSearchField) return @"SearchField";
  if (traits & UIAccessibilityTraitAdjustable) return @"Slider";
  if (traits & UIAccessibilityTraitImage) return @"Image";
  if (traits & UIAccessibilityTraitStaticText) return @"StaticText";

  if ([v isKindOfClass:[UIButton class]]) return @"Button";
  if ([v isKindOfClass:[UITextField class]] || [v isKindOfClass:[UITextView class]]) return @"EditText";
  if ([v isKindOfClass:[UISlider class]]) return @"Slider";
  if ([v isKindOfClass:[UILabel class]]) return @"TextView";
  if ([v isKindOfClass:[UIImageView class]]) return @"ImageView";
  if ([v isKindOfClass:[UIScrollView class]]) return @"ScrollView";
  return NSStringFromClass([v class]) ?: @"UIView";
}

// A window-space rect in device pixels of the captured frame.
static CGRect frame_pixels(CGRect r, UIWindow *w, CGFloat scale) {
  CGPoint off = apksim_shim_window_offset(w);
  return CGRectMake((r.origin.x + off.x) * scale, (r.origin.y + off.y) * scale,
                    r.size.width * scale, r.size.height * scale);
}

static CGRect pixel_rect_in_window(UIView *v, UIWindow *w, CGFloat scale) {
  return frame_pixels([w convertRect:v.bounds fromView:v], w, scale);
}

// Collects non-UIView accessibility child elements (e.g. SwiftUI AccessibilityNode / UIAccessibilityElement).
static NSArray *collect_a11y_elements(id container) {
  if (!container) return nil;
  if ([container respondsToSelector:@selector(accessibilityElements)]) {
    id raw = [(NSObject *)container accessibilityElements];
    if ([raw isKindOfClass:[NSArray class]] && [(NSArray *)raw count] > 0) {
      return (NSArray *)raw;
    }
  }
  SEL selAuto = NSSelectorFromString(@"automationElements");
  if ([container respondsToSelector:selAuto]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id raw = [container performSelector:selAuto];
#pragma clang diagnostic pop
    if ([raw isKindOfClass:[NSArray class]] && [(NSArray *)raw count] > 0) {
      return (NSArray *)raw;
    }
  }
  SEL selUnsorted = NSSelectorFromString(@"_accessibilityNodeChildrenUnsorted");
  if ([container respondsToSelector:selUnsorted]) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
    id raw = [container performSelector:selUnsorted];
#pragma clang diagnostic pop
    if ([raw isKindOfClass:[NSArray class]] && [(NSArray *)raw count] > 0) {
      return (NSArray *)raw;
    }
  }
  if ([container respondsToSelector:@selector(accessibilityElementCount)] &&
      [container respondsToSelector:@selector(accessibilityElementAtIndex:)]) {
    NSInteger cnt = [(NSObject *)container accessibilityElementCount];
    if (cnt > 0 && cnt != NSNotFound && cnt <= 2048) {
      NSMutableArray *arr = [NSMutableArray arrayWithCapacity:(NSUInteger)cnt];
      for (NSInteger i = 0; i < cnt; i++) {
        id el = [(NSObject *)container accessibilityElementAtIndex:i];
        if (el) [arr addObject:el];
      }
      if (arr.count > 0) return arr;
    }
  }
  return nil;
}

static NSString *a11y_elem_string(id el, SEL sel) {
  if (!el || ![el respondsToSelector:sel]) return @"";
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
  id v = [el performSelector:sel];
#pragma clang diagnostic pop
  if ([v isKindOfClass:[NSString class]]) return (NSString *)v;
  if ([v isKindOfClass:[NSAttributedString class]]) return [(NSAttributedString *)v string] ?: @"";
  return @"";
}

static CGRect a11y_elem_pixel_rect(id el, UIView *hostView, UIWindow *win, CGFloat scale) {
  CGRect pts = CGRectZero;
  if ([el respondsToSelector:@selector(accessibilityFrameInContainerSpace)]) {
    CGRect cf = [(UIAccessibilityElement *)el accessibilityFrameInContainerSpace];
    if (!CGRectIsEmpty(cf) && hostView) {
      pts = [win convertRect:cf fromView:hostView];
    }
  }
  if (CGRectIsEmpty(pts) && [el respondsToSelector:@selector(accessibilityFrame)]) {
    CGRect sf = [(NSObject *)el accessibilityFrame];
    if (!CGRectIsEmpty(sf)) {
      if (win.screen) {
        pts = [win convertRect:sf fromCoordinateSpace:win.screen.coordinateSpace];
      } else {
        pts = sf;
      }
    }
  }
  return frame_pixels(pts, win, scale);
}

static NSString *a11y_traits_role(UIAccessibilityTraits traits, id el) {
  if (traits & UIAccessibilityTraitButton) return @"Button";
  if (traits & UIAccessibilityTraitLink) return @"Link";
  if (traits & UIAccessibilityTraitHeader) return @"Header";
  if (traits & UIAccessibilityTraitSearchField) return @"SearchField";
  if (traits & UIAccessibilityTraitAdjustable) return @"Slider";
  if (traits & UIAccessibilityTraitImage) return @"Image";
  if (traits & UIAccessibilityTraitStaticText) return @"StaticText";
  return NSStringFromClass([el class]) ?: @"AccessibilityElement";
}

static void walk_a11y_viewtree(id el, UIView *hostView, UIWindow *win, CGFloat scale,
                               int depth, NSHashTable *seen,
                               NSMutableString *out, int *count) {
  if (!el || depth > kMaxTreeDepth || *count >= 4000) return;
  if ([el isKindOfClass:[UIView class]]) return;  // UIViews are walked via subviews.
  if ([seen containsObject:el]) return;
  [seen addObject:el];

  (*count)++;
  for (int i = 0; i < depth; i++) [out appendString:@"  "];

  NSString *clsName = NSStringFromClass([el class]) ?: @"AccessibilityElement";
  [out appendString:clsName];

  NSString *aid = a11y_elem_string(el, @selector(accessibilityIdentifier));
  if (aid.length > 0) {
    [out appendFormat:@" #%@", quote_value(aid)];
  }

  CGRect px = a11y_elem_pixel_rect(el, hostView, win, scale);
  [out appendFormat:@" @%d,%d %dx%d",
      (int)llround(px.origin.x), (int)llround(px.origin.y),
      (int)llround(px.size.width), (int)llround(px.size.height)];

  UIAccessibilityTraits traits = [el respondsToSelector:@selector(accessibilityTraits)]
      ? [(NSObject *)el accessibilityTraits] : UIAccessibilityTraitNone;
  if ((traits & UIAccessibilityTraitButton) || (traits & UIAccessibilityTraitLink)) {
    [out appendString:@" click"];
  }
  if (traits & UIAccessibilityTraitNotEnabled) {
    [out appendString:@" disabled"];
  }

  NSString *label = a11y_elem_string(el, @selector(accessibilityLabel));
  NSString *val = a11y_elem_string(el, @selector(accessibilityValue));
  if (label.length > 0) {
    [out appendFormat:@" text=\"%@\"", quote_value(label)];
  }
  if (val.length > 0 && ![val isEqualToString:label]) {
    [out appendFormat:@" a11y=\"%@\"", quote_value(val)];
  }
  [out appendString:@"\n"];

  NSArray *children = collect_a11y_elements(el);
  for (id ch in children) {
    walk_a11y_viewtree(ch, hostView, win, scale, depth + 1, seen, out, count);
  }
}

static void walk_viewtree(UIView *v, UIWindow *win, CGFloat scale, int depth,
                          NSHashTable *seen, NSMutableString *out, int *count) {
  if (!v || depth > kMaxTreeDepth || *count >= 4000) return;
  if ([seen containsObject:v]) return;
  [seen addObject:v];

  (*count)++;
  for (int i = 0; i < depth; i++) [out appendString:@"  "];

  NSString *clsName = NSStringFromClass([v class]) ?: @"UIView";
  [out appendString:clsName];

  NSString *aid = v.accessibilityIdentifier;
  if (aid.length > 0) {
    [out appendFormat:@" #%@", quote_value(aid)];
  }

  CGRect px = pixel_rect_in_window(v, win, scale);
  [out appendFormat:@" @%d,%d %dx%d",
      (int)llround(px.origin.x), (int)llround(px.origin.y),
      (int)llround(px.size.width), (int)llround(px.size.height)];

  if (v.hidden) [out appendString:@" hidden"];
  if (v.alpha < 0.999) [out appendFormat:@" alpha=%.2f", v.alpha];
  if (!v.userInteractionEnabled) [out appendString:@" no-touch"];
  if (view_is_clickable(v)) [out appendString:@" click"];
  if (view_is_long_clickable(v)) [out appendString:@" longclick"];
  if ([v isFirstResponder]) [out appendString:@" focused"];

  NSString *text = extract_view_text(v);
  if (text.length > 0) {
    [out appendFormat:@" text=\"%@\"", view_is_password(v) ? @"•••" : quote_value(text)];
  }
  NSString *alabel = v.accessibilityLabel;
  if (alabel.length > 0 && ![alabel isEqualToString:text]) {
    [out appendFormat:@" a11y=\"%@\"", quote_value(alabel)];
  }
  [out appendString:@"\n"];

  for (UIView *sub in v.subviews) {
    walk_viewtree(sub, win, scale, depth + 1, seen, out, count);
  }
  // Walk non-UIView accessibility children (SwiftUI Text/Button/etc. inside HostingView).
  NSArray *a11yChildren = collect_a11y_elements(v);
  for (id ch in a11yChildren) {
    walk_a11y_viewtree(ch, v, win, scale, depth + 1, seen, out, count);
  }
}

NSString *apksim_shim_tree_viewtree_lines(void) {
  __block NSString *tree = nil;
  run_tree_main_sync(^{
    ensure_catalyst_a11y_enabled_on_main();
    NSArray<UIWindow *> *wins = apksim_shim_all_windows(NO);
    if (wins.count == 0) {
      tree = @"(no windows)\n";
      return;
    }
    NSMutableString *b = [NSMutableString string];
    for (NSUInteger i = 0; i < wins.count; i++) {
      UIWindow *w = wins[i];
      CGFloat scale = apksim_shim_display_scale(w);
      CGRect px = pixel_rect_in_window(w, w, scale);
      [b appendFormat:@"window %lu: %@@%d,%d %dx%d%@%@\n",
          (unsigned long)i,
          NSStringFromClass([w class]) ?: @"UIWindow",
          (int)llround(px.origin.x), (int)llround(px.origin.y),
          (int)llround(px.size.width), (int)llround(px.size.height),
          w.isKeyWindow ? @" focused" : @"",
          w.hidden ? @" hidden" : @""];
      int count = 0;
      NSHashTable *seen = new_seen_set();
      walk_viewtree(w, w, scale, 1, seen, b, &count);
      [b appendFormat:@"  (%d %@)\n", count, count == 1 ? @"view" : @"views"];
    }
    tree = [b copy];
  });
  return tree;
}

NSString *apksim_shim_tree_viewtree(NSString *outFile) {
  NSString *tree = apksim_shim_tree_viewtree_lines();
  if (outFile.length > 0) {
    NSError *err = nil;
    if (![tree writeToFile:outFile atomically:YES encoding:NSUTF8StringEncoding error:&err]) {
      return [NSString stringWithFormat:@"error: failed to write viewtree: %@", err.localizedDescription];
    }
    NSArray<NSString *> *lines = [tree componentsSeparatedByString:@"\n"];
    NSUInteger lineCount = lines.count > 0 && [lines.lastObject length] == 0 ? lines.count - 1 : lines.count;
    return [NSString stringWithFormat:@"ok, %lu lines in %@", (unsigned long)lineCount, outFile];
  }

  NSString *trimmed = [tree stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  return [trimmed stringByReplacingOccurrencesOfString:@"\n" withString:@"; "];
}

static void walk_a11y_nodes(id el, UIView *hostView, UIWindow *win, CGFloat scale, CGRect winPx,
                            int depth, BOOL treeMode, BOOL includeIds,
                            NSHashTable *seen, int *seqId, NSMutableString *out) {
  if (!el || depth > kMaxTreeDepth || *seqId >= 4000) return;
  if ([el isKindOfClass:[UIView class]]) return;
  if ([seen containsObject:el]) return;
  [seen addObject:el];

  int myId = ++(*seqId);
  CGRect px = a11y_elem_pixel_rect(el, hostView, win, scale);
  int l = (int)llround(px.origin.x);
  int t = (int)llround(px.origin.y);
  int r = (int)llround(px.origin.x + px.size.width);
  int b = (int)llround(px.origin.y + px.size.height);

  NSString *text = a11y_elem_string(el, @selector(accessibilityLabel));
  NSString *hint = a11y_elem_string(el, @selector(accessibilityHint));
  NSString *val = a11y_elem_string(el, @selector(accessibilityValue));
  NSString *desc = (val.length > 0 && ![val isEqualToString:text]) ? val : @"";
  NSString *resId = a11y_elem_string(el, @selector(accessibilityIdentifier));

  UIAccessibilityTraits traits = [el respondsToSelector:@selector(accessibilityTraits)]
      ? [(NSObject *)el accessibilityTraits] : UIAccessibilityTraitNone;
  BOOL clickable = ((traits & UIAccessibilityTraitButton) != 0 || (traits & UIAccessibilityTraitLink) != 0) &&
                   ((traits & UIAccessibilityTraitNotEnabled) == 0);
  BOOL offscreen = !CGRectIntersectsRect(px, winPx);
  BOOL useful = text.length > 0 || hint.length > 0 || desc.length > 0 || resId.length > 0 || clickable;

  if (treeMode) {
    NSString *flags = [NSString stringWithFormat:@"%s%s%s", clickable ? "c" : "",
        (traits & UIAccessibilityTraitNotEnabled) ? "d" : "", offscreen ? "" : "v"];
    append_tree_record(out, depth, el, resId, flags, l, t, r, b, text, desc, hint, includeIds ? myId : 0);
  } else if (useful) {
    [out appendFormat:@"[%d,%d,%d,%d] ", l, t, r, b];
    if (clickable) [out appendString:@"clickable "];
    if (offscreen) [out appendString:@"offscreen "];
    if (text.length > 0) [out appendFormat:@"text=\"%@\" ", quote_value(text)];
    if (hint.length > 0) [out appendFormat:@"hint=\"%@\" ", quote_value(hint)];
    if (desc.length > 0) [out appendFormat:@"desc=\"%@\" ", quote_value(desc)];
    if (resId.length > 0) [out appendFormat:@"id=\"%@\" ", quote_value(resId)];
    [out appendFormat:@"role=\"%@\" ", quote_value(a11y_traits_role(traits, el))];
    if (clickable) [out appendString:@"actions=\"click\" "];
    [out appendString:@"; "];
  }

  NSArray *children = collect_a11y_elements(el);
  for (id ch in children) {
    walk_a11y_nodes(ch, hostView, win, scale, winPx, depth + 1, treeMode, includeIds, seen, seqId, out);
  }
}

static void walk_nodes(UIView *v, UIWindow *win, CGFloat scale, CGRect winPx, int depth,
                       BOOL treeMode, BOOL includeIds, NSHashTable *seen,
                       int *seqId, NSMutableString *out) {
  if (!v || v.hidden || v.alpha <= 0.001 || depth > kMaxTreeDepth || *seqId >= 4000) return;
  if ([seen containsObject:v]) return;
  [seen addObject:v];

  int myId = ++(*seqId);
  CGRect px = pixel_rect_in_window(v, win, scale);
  int l = (int)llround(px.origin.x);
  int t = (int)llround(px.origin.y);
  int r = (int)llround(px.origin.x + px.size.width);
  int b = (int)llround(px.origin.y + px.size.height);

  NSString *text = extract_view_text(v);
  NSString *hint = extract_view_hint(v);
  NSString *desc = extract_view_desc(v, text);
  NSString *resId = v.accessibilityIdentifier ?: @"";
  BOOL editable = view_is_editable(v);
  BOOL password = view_is_password(v);
  BOOL clickable = view_is_clickable(v);
  BOOL longClickable = view_is_long_clickable(v);
  BOOL scrollable = view_is_scrollable(v);
  BOOL offscreen = !CGRectIntersectsRect(px, winPx);

  BOOL useful = text.length > 0 || hint.length > 0 || desc.length > 0 ||
                resId.length > 0 || editable || clickable || v.isAccessibilityElement;

  NSMutableArray<NSString *> *actions = [NSMutableArray array];
  if (clickable) [actions addObject:@"click"];
  if (longClickable) [actions addObject:@"long-click"];
  if (editable) [actions addObject:@"set-text"];
  if (scrollable) [actions addObject:@"scroll"];

  if (treeMode) {
    BOOL isSwitch = [v isKindOfClass:[UISwitch class]];
    BOOL disabled = [v isKindOfClass:[UIControl class]] && !((UIControl *)v).enabled;
    // A reader skips everything under a record that is not visible, and a view that does not clip can have visible
    // children while it is empty or off screen itself.
    BOOL visible = !offscreen || (!v.clipsToBounds && v.subviews.count > 0);
    NSString *flags = [NSString stringWithFormat:@"%s%s%s%s%s%s%s%s%s", clickable ? "c" : "",
        longClickable ? "l" : "", editable ? "e" : "", isSwitch ? "k" : "",
        (isSwitch && ((UISwitch *)v).isOn) ? "K" : "", scrollable ? "s" : "", password ? "p" : "",
        disabled ? "d" : "", visible ? "v" : ""];
    append_tree_record(out, depth, v, resId, flags, l, t, r, b, password ? @"" : text, desc, hint,
                       includeIds ? myId : 0);
  } else if (useful) {
    [out appendFormat:@"[%d,%d,%d,%d] ", l, t, r, b];
    if (editable) [out appendString:password ? @"password-field " : @"field "];
    if (clickable) [out appendString:@"clickable "];
    if (offscreen) [out appendString:@"offscreen "];
    if (text.length > 0) [out appendFormat:@"text=\"%@\" ", password ? @"•••" : quote_value(text)];
    if (hint.length > 0) [out appendFormat:@"hint=\"%@\" ", quote_value(hint)];
    if (desc.length > 0) [out appendFormat:@"desc=\"%@\" ", quote_value(desc)];
    if (resId.length > 0) [out appendFormat:@"id=\"%@\" ", quote_value(resId)];
    [out appendFormat:@"role=\"%@\" ", quote_value(view_role(v))];
    if (actions.count > 0) {
      [out appendFormat:@"actions=\"%@\" ", [actions componentsJoinedByString:@","]];
    }
    [out appendString:@"; "];
  }

  for (UIView *sub in v.subviews) {
    walk_nodes(sub, win, scale, winPx, depth + 1, treeMode, includeIds, seen, seqId, out);
  }
  NSArray *a11yChildren = collect_a11y_elements(v);
  for (id ch in a11yChildren) {
    walk_a11y_nodes(ch, v, win, scale, winPx, depth + 1, treeMode, includeIds, seen, seqId, out);
  }
}

NSString *apksim_shim_tree_nodes(BOOL treeMode, BOOL includeAll, BOOL includeIds) {
  __block NSString *result = @"";
  run_tree_main_sync(^{
    ensure_catalyst_a11y_enabled_on_main();
    NSArray<UIWindow *> *wins = apksim_shim_all_windows(!includeAll);
    NSMutableString *out = [NSMutableString string];
    int seqId = 0;
    for (UIWindow *w in wins) {
      CGFloat scale = apksim_shim_display_scale(w);
      CGRect winPx = pixel_rect_in_window(w, w, scale);
      NSHashTable *seen = new_seen_set();
      walk_nodes(w, w, scale, winPx, 0, treeMode, includeIds, seen, &seqId, out);
    }
    result = [out copy];
  });
  return result;
}

static BOOL a11y_elem_matches_query(id el, NSString *wantLower) {
  NSCharacterSet *ws = [NSCharacterSet whitespaceAndNewlineCharacterSet];
  NSString *label = [a11y_elem_string(el, @selector(accessibilityLabel)) stringByTrimmingCharactersInSet:ws];
  if (label.length > 0 && [label.lowercaseString isEqualToString:wantLower]) return YES;
  NSString *val = [a11y_elem_string(el, @selector(accessibilityValue)) stringByTrimmingCharactersInSet:ws];
  if (val.length > 0 && [val.lowercaseString isEqualToString:wantLower]) return YES;
  NSString *hint = [a11y_elem_string(el, @selector(accessibilityHint)) stringByTrimmingCharactersInSet:ws];
  if (hint.length > 0 && [hint.lowercaseString isEqualToString:wantLower]) return YES;
  NSString *aid = [a11y_elem_string(el, @selector(accessibilityIdentifier)) stringByTrimmingCharactersInSet:ws];
  if (aid.length > 0 && [aid.lowercaseString isEqualToString:wantLower]) return YES;
  return NO;
}

// The centre of the part of px that is on screen; NO when none is, as a tap there would reach nothing.
static BOOL visible_centre(CGRect px, UIWindow *win, CGFloat scale, int *cxOut, int *cyOut) {
  CGRect vis = CGRectIntersection(px, pixel_rect_in_window(win, win, scale));
  if (CGRectIsNull(vis) || vis.size.width <= 0.0 || vis.size.height <= 0.0) return NO;
  *cxOut = (int)llround(CGRectGetMidX(vis));
  *cyOut = (int)llround(CGRectGetMidY(vis));
  return YES;
}

static BOOL find_centre_in_a11y(id el, UIView *hostView, UIWindow *win, CGFloat scale,
                                NSString *wantLower, int depth, NSHashTable *seen,
                                int *cxOut, int *cyOut, id __autoreleasing *matchedA11yOut) {
  if (!el || depth > kMaxTreeDepth || [el isKindOfClass:[UIView class]]) return NO;
  if ([seen containsObject:el]) return NO;
  [seen addObject:el];

  if (a11y_elem_matches_query(el, wantLower)) {
    CGRect px = a11y_elem_pixel_rect(el, hostView, win, scale);
    BOOL onScreen = visible_centre(px, win, scale, cxOut, cyOut);
    // A SwiftUI element is activated, not tapped, which works off screen too.
    if (!onScreen && px.size.width > 0.0 && px.size.height > 0.0 &&
        [NSStringFromClass([el class]) containsString:@"SwiftUI"]) {
      *cxOut = (int)llround(CGRectGetMidX(px));
      *cyOut = (int)llround(CGRectGetMidY(px));
      onScreen = YES;
    }
    if (onScreen) {
      if (matchedA11yOut) *matchedA11yOut = el;
      return YES;
    }
  }
  NSArray *children = collect_a11y_elements(el);
  for (id ch in children) {
    if (find_centre_in_a11y(ch, hostView, win, scale, wantLower, depth + 1, seen,
                            cxOut, cyOut, matchedA11yOut)) {
      return YES;
    }
  }
  return NO;
}

static BOOL view_matches_query(UIView *v, NSString *wantLower) {
  NSString *text = [extract_view_text(v) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (text.length > 0 && [text.lowercaseString isEqualToString:wantLower]) return YES;

  NSString *label = [v.accessibilityLabel stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (label.length > 0 && [label.lowercaseString isEqualToString:wantLower]) return YES;

  NSString *hint = [extract_view_hint(v) stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (hint.length > 0 && [hint.lowercaseString isEqualToString:wantLower]) return YES;

  NSString *aid = [v.accessibilityIdentifier stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (aid.length > 0 && [aid.lowercaseString isEqualToString:wantLower]) return YES;

  return NO;
}

static BOOL find_centre_in_view(UIView *v, UIWindow *win, CGFloat scale, NSString *wantLower,
                                int depth, NSHashTable *seen, int *cxOut, int *cyOut,
                                id __autoreleasing *matchedA11yOut) {
  if (!v || v.hidden || v.alpha <= 0.001 || depth > kMaxTreeDepth) return NO;
  if ([seen containsObject:v]) return NO;
  [seen addObject:v];

  if (view_matches_query(v, wantLower)) {
    if (visible_centre(pixel_rect_in_window(v, win, scale), win, scale, cxOut, cyOut)) return YES;
  }
  // A window's own subviews are its presentations (a sheet, an alert) over what they cover: topmost first.
  NSArray<UIView *> *subs = depth == 0 ? v.subviews.reverseObjectEnumerator.allObjects : v.subviews;
  for (UIView *sub in subs) {
    if (find_centre_in_view(sub, win, scale, wantLower, depth + 1, seen, cxOut, cyOut, matchedA11yOut)) {
      return YES;
    }
  }
  NSArray *a11yChildren = collect_a11y_elements(v);
  for (id ch in a11yChildren) {
    if (find_centre_in_a11y(ch, v, win, scale, wantLower, depth + 1, seen, cxOut, cyOut, matchedA11yOut)) {
      return YES;
    }
  }
  return NO;
}

NSString *apksim_shim_tree_tap_text(NSString *query) {
  NSString *trimmed = [query stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (trimmed.length == 0) return @"not found: ";
  NSString *wantLower = trimmed.lowercaseString;

  __block BOOL found = NO;
  __block BOOL activated = NO;
  __block int cx = 0, cy = 0;
  run_tree_main_sync(^{
    ensure_catalyst_a11y_enabled_on_main();
    NSArray<UIWindow *> *wins = apksim_shim_all_windows(YES);
    // Search topmost windows first so alerts/sheets win over background windows.
    for (UIWindow *w in [wins reverseObjectEnumerator]) {
      CGFloat scale = apksim_shim_display_scale(w);
      NSHashTable *seen = new_seen_set();
      id matchedA11y = nil;
      if (find_centre_in_view(w, w, scale, wantLower, 0, seen, &cx, &cy, &matchedA11y)) {
        found = YES;
        // For non-UIView SwiftUI accessibility nodes (e.g. SwiftUI.AccessibilityNode buttons),
        // invoking accessibilityActivate directly triggers SwiftUI button actions that do not
        // dispatch through UIKit UIControl target-action. Other frameworks (e.g. Compose
        // Multiplatform AccessibilityElement) route through real coordinate touch dispatch.
        if (matchedA11y && [matchedA11y respondsToSelector:@selector(accessibilityActivate)]) {
          NSString *clsName = NSStringFromClass([matchedA11y class]) ?: @"";
          if ([clsName containsString:@"SwiftUI"]) {
            activated = [(NSObject *)matchedA11y accessibilityActivate];
          }
        }
        return;
      }
    }
  });

  if (!found) {
    return [NSString stringWithFormat:@"not found: %@", trimmed];
  }
#ifdef APKSIM_SIM_SHIM_ONLY
  return [NSString stringWithFormat:@"%@ %d,%d", activated ? @"activated" : @"hidtap", cx, cy];
#else
  if (!activated) {
    (void)apksim_shim_input_tap(cx, cy);
  }
  return [NSString stringWithFormat:@"tapped %d,%d", cx, cy];
#endif
}

static BOOL find_id_in_a11y(id el, UIView *hostView, UIWindow *win, CGFloat scale, NSString *wantId,
                            int depth, NSHashTable *seen, int *cxOut, int *cyOut,
                            id __autoreleasing *matchedA11yOut) {
  if (!el || depth > kMaxTreeDepth || [el isKindOfClass:[UIView class]]) return NO;
  if ([seen containsObject:el]) return NO;
  [seen addObject:el];

  NSString *aid = a11y_elem_string(el, @selector(accessibilityIdentifier));
  if (aid.length > 0 && [aid isEqualToString:wantId]) {
    if (visible_centre(a11y_elem_pixel_rect(el, hostView, win, scale), win, scale, cxOut, cyOut)) {
      if (matchedA11yOut) *matchedA11yOut = el;
      return YES;
    }
  }
  for (id ch in collect_a11y_elements(el)) {
    if (find_id_in_a11y(ch, hostView, win, scale, wantId, depth + 1, seen, cxOut, cyOut, matchedA11yOut)) {
      return YES;
    }
  }
  return NO;
}

static BOOL find_id_in_view(UIView *v, UIWindow *win, CGFloat scale, NSString *wantId,
                            int depth, NSHashTable *seen, int *cxOut, int *cyOut,
                            id __autoreleasing *matchedA11yOut) {
  if (!v || v.hidden || v.alpha <= 0.001 || depth > kMaxTreeDepth) return NO;
  if ([seen containsObject:v]) return NO;
  [seen addObject:v];

  NSString *aid = v.accessibilityIdentifier;
  if (aid.length > 0 && [aid isEqualToString:wantId]) {
    if (visible_centre(pixel_rect_in_window(v, win, scale), win, scale, cxOut, cyOut)) return YES;
  }
  NSArray<UIView *> *subs = depth == 0 ? v.subviews.reverseObjectEnumerator.allObjects : v.subviews;
  for (UIView *sub in subs) {
    if (find_id_in_view(sub, win, scale, wantId, depth + 1, seen, cxOut, cyOut, matchedA11yOut)) {
      return YES;
    }
  }
  for (id ch in collect_a11y_elements(v)) {
    if (find_id_in_a11y(ch, v, win, scale, wantId, depth + 1, seen, cxOut, cyOut, matchedA11yOut)) {
      return YES;
    }
  }
  return NO;
}

NSString *apksim_shim_tree_tap_id(NSString *resId) {
  NSString *trimmed = [resId stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  if (trimmed.length == 0) return @"not found: ";

  __block BOOL found = NO;
  __block BOOL activated = NO;
  __block int cx = 0, cy = 0;
  run_tree_main_sync(^{
    ensure_catalyst_a11y_enabled_on_main();
    NSArray<UIWindow *> *wins = apksim_shim_all_windows(YES);
    for (UIWindow *w in [wins reverseObjectEnumerator]) {
      CGFloat scale = apksim_shim_display_scale(w);
      NSHashTable *seen = new_seen_set();
      id matchedA11y = nil;
      if (find_id_in_view(w, w, scale, trimmed, 0, seen, &cx, &cy, &matchedA11y)) {
        found = YES;
        if (matchedA11y && [matchedA11y respondsToSelector:@selector(accessibilityActivate)]) {
          NSString *clsName = NSStringFromClass([matchedA11y class]) ?: @"";
          if ([clsName containsString:@"SwiftUI"]) {
            activated = [(NSObject *)matchedA11y accessibilityActivate];
          }
        }
        return;
      }
    }
  });

  if (!found) {
    return [NSString stringWithFormat:@"not found: %@", trimmed];
  }
#ifdef APKSIM_SIM_SHIM_ONLY
  return [NSString stringWithFormat:@"%@ %d,%d", activated ? @"activated" : @"hidtap", cx, cy];
#else
  if (!activated) {
    (void)apksim_shim_input_tap(cx, cy);
  }
  return [NSString stringWithFormat:@"tapped %d,%d", cx, cy];
#endif
}

static void find_swiftui_a11y_at_point(id el, UIView *hostView, UIWindow *win, CGFloat scale,
                                       CGPoint ptPx, int depth, NSHashTable *seen,
                                       id __strong *bestElem, double *bestArea, BOOL *bestIsControl) {
  if (!el || depth > kMaxTreeDepth || [el isKindOfClass:[UIView class]]) return;
  if ([seen containsObject:el]) return;
  [seen addObject:el];

  NSString *clsName = NSStringFromClass([el class]) ?: @"";
  if ([clsName containsString:@"SwiftUI"]) {
    CGRect r = a11y_elem_pixel_rect(el, hostView, win, scale);
    if (r.size.width > 0.0 && r.size.height > 0.0 && CGRectContainsPoint(r, ptPx)) {
      UIAccessibilityTraits traits = [el respondsToSelector:@selector(accessibilityTraits)]
          ? [(NSObject *)el accessibilityTraits] : UIAccessibilityTraitNone;
      BOOL disabled = (traits & UIAccessibilityTraitNotEnabled) != 0;
      BOOL isControl = ((traits & UIAccessibilityTraitButton) != 0 ||
                        (traits & UIAccessibilityTraitLink) != 0 ||
                        (traits & UIAccessibilityTraitAdjustable) != 0);
      double area = (double)r.size.width * (double)r.size.height;
      if (!disabled && [el respondsToSelector:@selector(accessibilityActivate)]) {
        if (!*bestElem || (isControl && !*bestIsControl) ||
            (isControl == *bestIsControl && area < *bestArea)) {
          *bestElem = el;
          *bestArea = area;
          *bestIsControl = isControl;
        }
      }
    }
  }
  NSArray *children = collect_a11y_elements(el);
  for (id ch in children) {
    find_swiftui_a11y_at_point(ch, hostView, win, scale, ptPx, depth + 1, seen,
                               bestElem, bestArea, bestIsControl);
  }
}

static void walk_views_for_swiftui_at_point(UIView *v, UIWindow *win, CGFloat scale,
                                            CGPoint ptPx, int depth, NSHashTable *seen,
                                            id __strong *bestElem, double *bestArea, BOOL *bestIsControl) {
  if (!v || v.hidden || v.alpha <= 0.001 || depth > kMaxTreeDepth) return;
  if ([seen containsObject:v]) return;
  [seen addObject:v];

  for (UIView *sub in v.subviews) {
    walk_views_for_swiftui_at_point(sub, win, scale, ptPx, depth + 1, seen,
                                    bestElem, bestArea, bestIsControl);
  }
  NSArray *a11yChildren = collect_a11y_elements(v);
  for (id ch in a11yChildren) {
    find_swiftui_a11y_at_point(ch, v, win, scale, ptPx, depth + 1, seen,
                               bestElem, bestArea, bestIsControl);
  }
}

// The root view of the presentation hitView is in (the window's root view controller, or a presented sheet or alert).
// What that presentation covers is still in the window, and has elements at the same point.
static UIView *presentation_root(UIView *hitView, UIWindow *window) {
  if (hitView.window != window) return window;
  UIResponder *r = hitView;
  while (r && ![r isKindOfClass:[UIViewController class]]) r = r.nextResponder;
  UIViewController *vc = (UIViewController *)r;
  while (vc.parentViewController) vc = vc.parentViewController;
  return vc.viewIfLoaded ?: window;
}

BOOL apksim_shim_tree_activate_swiftui_at(UIWindow *window, UIView *hitView, double px, double py) {
  if (!window) return NO;
  ensure_catalyst_a11y_enabled_on_main();
  CGFloat scale = apksim_shim_display_scale(window);
  CGPoint ptPx = CGPointMake((CGFloat)px, (CGFloat)py);
  NSHashTable *seen = new_seen_set();
  id bestElem = nil;
  double bestArea = 1e30;
  BOOL bestIsControl = NO;
  walk_views_for_swiftui_at_point(presentation_root(hitView, window), window, scale, ptPx, 0, seen,
                                  &bestElem, &bestArea, &bestIsControl);
  if (bestElem && [bestElem respondsToSelector:@selector(accessibilityActivate)]) {
    return [(NSObject *)bestElem accessibilityActivate];
  }
  return NO;
}
