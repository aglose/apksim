// In-process UIKit touch, gesture, and keyboard input synthesis for UIKitForMac apps.
// Uses runtime ObjC selector checks for UITouch/UIEvent dispatch with a direct UIKit
// hit-test / UIControl / UIScrollView / UIResponder fallback when private selectors differ.
#import "shim_input.h"
#import "shim_tree.h"

#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#include <math.h>
#include <unistd.h>

static os_unfair_lock gInputLock = OS_UNFAIR_LOCK_INIT;
static int gLastDownX = -1;
static int gLastDownY = -1;

// Active touch state for incremental `touch down|move|up|cancel` commands (main thread only).
static UITouch *gActiveTouch = nil;
static UIWindow *gActiveWindow = nil;
static UIView *gActiveHitView = nil;
static CGPoint gActivePointPts = {0, 0};
static CGPoint gActiveDownPointPts = {0, 0};

static void run_main_sync(dispatch_block_t block) {
  if ([NSThread isMainThread]) {
    block();
  } else {
    dispatch_sync(dispatch_get_main_queue(), block);
  }
}

static dispatch_queue_t gesture_queue(void) {
  static dispatch_queue_t q = nil;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    q = dispatch_queue_create("dev.apksim.ios.uikitmac.input", DISPATCH_QUEUE_SERIAL);
  });
  return q;
}

static void record_last_down(double x, double y) {
  os_unfair_lock_lock(&gInputLock);
  gLastDownX = (int)llround(x);
  gLastDownY = (int)llround(y);
  os_unfair_lock_unlock(&gInputLock);
}

NSString *apksim_shim_input_last_down(void) {
  os_unfair_lock_lock(&gInputLock);
  int x = gLastDownX;
  int y = gLastDownY;
  os_unfair_lock_unlock(&gInputLock);
  if (x < 0 || y < 0) return @"none";
  return [NSString stringWithFormat:@"%d,%d", x, y];
}

// Converts device pixels of the captured frame to a window's points.
static CGPoint point_in_window(UIWindow *win, double px, double py) {
  CGFloat scale = apksim_shim_display_scale(win);
  CGPoint off = apksim_shim_window_offset(win);
  return CGPointMake((CGFloat)(px / scale) - off.x, (CGFloat)(py / scale) - off.y);
}

// Finds the window a touch at (px, py) lands in and converts device pixels to its points: the key window, or an app
// window drawn above it (an alert's or an overlay's own window) that has a view there.
static UIWindow *resolve_window_and_point(double px, double py, CGPoint *ptOut) {
  UIWindow *win = apksim_shim_key_window();
  if (!win) return nil;
  for (UIWindow *w in [apksim_shim_all_windows(YES) reverseObjectEnumerator]) {
    if (w == win) break;
    // UIKit's own windows (text effects, keyboard) cover the whole screen and are left out.
    NSString *cls = NSStringFromClass([w class]) ?: @"";
    if (w.windowScene != win.windowScene || [cls hasPrefix:@"UITextEffects"] ||
        [cls hasPrefix:@"UIRemoteKeyboard"] || [cls hasPrefix:@"_UI"]) {
      continue;
    }
    UIView *hit = [w hitTest:point_in_window(w, px, py) withEvent:nil];
    if (hit && hit != w) {
      win = w;
      break;
    }
  }
  if (ptOut) *ptOut = point_in_window(win, px, py);
  return win;
}

// Helper to pick the first selector supported by an object (handles private selector naming across OS versions).
static SEL pick_selector(id obj, const char *primary, const char *fallback) {
  SEL s = NSSelectorFromString([NSString stringWithUTF8String:primary]);
  if ([obj respondsToSelector:s]) return s;
  if (fallback) {
    SEL f = NSSelectorFromString([NSString stringWithUTF8String:fallback]);
    if ([obj respondsToSelector:f]) return f;
  }
  return NULL;
}

// Safely configures a UITouch using runtime-checked selectors (no private headers).
static UITouch *create_synthetic_touch(UIWindow *window, CGPoint pt, UITouchPhase phase, NSUInteger tapCount) {
  UITouch *touch = [[UITouch alloc] init];
  if (!touch) return nil;

  SEL selWindow = pick_selector(touch, "setWindow:", "_setWindow:");
  SEL selView = pick_selector(touch, "setView:", "_setView:");
  SEL selLoc = pick_selector(touch, "_setLocationInWindow:resetPrevious:", NULL);
  SEL selPhase = pick_selector(touch, "setPhase:", "_setPhase:");
  SEL selTs = pick_selector(touch, "setTimestamp:", "_setTimestamp:");
  SEL selInitTs = pick_selector(touch, "setInitialTouchTimestamp:", NULL);
  SEL selTap = pick_selector(touch, "setTapCount:", "_setTapCount:");
  SEL selIsTap = pick_selector(touch, "setIsTap:", NULL);
  SEL selFirst = pick_selector(touch, "_setIsFirstTouchForView:", NULL);
  SEL selTouchId = pick_selector(touch, "_setTouchIdentifier:", NULL);
  SEL selPathIdx = pick_selector(touch, "_setPathIndex:", NULL);
  SEL selPathId = pick_selector(touch, "_setPathIdentity:", NULL);

  if (!selWindow || !selLoc || !selPhase || !selTs) {
    return nil;
  }

  UIView *hit = [window hitTest:pt withEvent:nil] ?: window;
  NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
  static uint32_t sTouchId = 1;

  ((void (*)(id, SEL, id))objc_msgSend)(touch, selWindow, window);
  if (selView) {
    ((void (*)(id, SEL, id))objc_msgSend)(touch, selView, hit);
  }
  ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, selLoc, pt, YES);
  ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(touch, selPhase, phase);
  ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, selTs, now);
  if (selInitTs) {
    ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, selInitTs, now);
  }
  if (selTap) {
    ((void (*)(id, SEL, NSUInteger))objc_msgSend)(touch, selTap, tapCount);
  }
  if (selIsTap) {
    ((void (*)(id, SEL, BOOL))objc_msgSend)(touch, selIsTap, tapCount > 0);
  }
  if (selFirst) {
    ((void (*)(id, SEL, BOOL))objc_msgSend)(touch, selFirst, YES);
  }
  if (selTouchId) {
    ((void (*)(id, SEL, uint32_t))objc_msgSend)(touch, selTouchId, ++sTouchId);
  }
  if (selPathIdx) {
    ((void (*)(id, SEL, uint8_t))objc_msgSend)(touch, selPathIdx, 1);
  }
  if (selPathId) {
    ((void (*)(id, SEL, uint8_t))objc_msgSend)(touch, selPathId, 1);
  }
  return touch;
}

static BOOL update_synthetic_touch(UITouch *touch, UIView *hitView, CGPoint pt, UITouchPhase phase) {
  if (!touch) return NO;
  SEL selLoc = pick_selector(touch, "_setLocationInWindow:resetPrevious:", NULL);
  SEL selPhase = pick_selector(touch, "setPhase:", "_setPhase:");
  SEL selTs = pick_selector(touch, "setTimestamp:", "_setTimestamp:");
  if (!selLoc || !selPhase || !selTs) {
    return NO;
  }
  if (hitView && !touch.view) {
    SEL selView = pick_selector(touch, "setView:", "_setView:");
    if (selView) {
      ((void (*)(id, SEL, id))objc_msgSend)(touch, selView, hitView);
    }
  }
  ((void (*)(id, SEL, CGPoint, BOOL))objc_msgSend)(touch, selLoc, pt, NO);
  ((void (*)(id, SEL, UITouchPhase))objc_msgSend)(touch, selPhase, phase);
  ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(touch, selTs, NSProcessInfo.processInfo.systemUptime);
  return YES;
}

static BOOL dispatch_touches_event(NSArray<UITouch *> *touches, UIView *hitView) {
  if (touches.count == 0) return NO;
  UIApplication *app = [UIApplication sharedApplication];
  if (!app) return NO;

  SEL selTouchesEvent = NSSelectorFromString(@"_touchesEvent");
  if (![app respondsToSelector:selTouchesEvent]) return NO;
  UIEvent *event = ((id (*)(id, SEL))objc_msgSend)(app, selTouchesEvent);
  if (!event) return NO;

  SEL selClear = NSSelectorFromString(@"_clearTouches");
  SEL selAdd = NSSelectorFromString(@"_addTouch:forDelayedDelivery:");
  SEL selTs = NSSelectorFromString(@"_setTimestamp:");
  if (![event respondsToSelector:selClear] || ![event respondsToSelector:selAdd]) {
    return NO;
  }

  // Capture target view and phase before _clearTouches / sendEvent: (UIKit clears
  // touch.view when clearing/finishing a UITouchesEvent).
  UITouch *primary = touches.firstObject;
  UIView *hit = hitView ?: primary.view;
  UITouchPhase phase = primary.phase;

  ((void (*)(id, SEL))objc_msgSend)(event, selClear);
  SEL selView = pick_selector(primary, "setView:", "_setView:");
  SEL selAddGR = NSSelectorFromString(@"_addGestureRecognizersFromContainer:toTouch:");
  BOOL hasAddGR = [event respondsToSelector:selAddGR];

  for (UITouch *t in touches) {
    if (hit && !t.view && selView) {
      ((void (*)(id, SEL, id))objc_msgSend)(t, selView, hit);
    }
    ((void (*)(id, SEL, id, BOOL))objc_msgSend)(event, selAdd, t, NO);
    if (hasAddGR && hit) {
      ((void (*)(id, SEL, id, id))objc_msgSend)(event, selAddGR, hit, t);
    }
  }
  if ([event respondsToSelector:selTs]) {
    ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(event, selTs, NSProcessInfo.processInfo.systemUptime);
  }

  // Deliver to enabled UIGestureRecognizers BEFORE [app sendEvent:event] (which clears
  // event.allTouches on UITouchPhaseEnded) while event.allTouches and
  // touchesForGestureRecognizer: are populated. This drives Compose Multiplatform's
  // OverlayInputView recognizers, SwiftUI, and custom gesture recognizers headlessly.
  if (hit) {
    NSSet<UITouch *> *touchSet = [NSSet setWithArray:touches];
    for (UIView *v = hit; v != nil; v = v.superview) {
      NSArray<UIGestureRecognizer *> *grs = [v.gestureRecognizers copy];
      for (UIGestureRecognizer *gr in grs) {
        if (!gr.enabled) continue;
        NSString *grName = NSStringFromClass([gr class]) ?: @"";
        if ([grName hasPrefix:@"_UI"] || [grName containsString:@"Hover"]) {
          continue;
        }
        if (phase == UITouchPhaseBegan) {
          [gr touchesBegan:touchSet withEvent:event];
        } else if (phase == UITouchPhaseMoved) {
          [gr touchesMoved:touchSet withEvent:event];
        } else if (phase == UITouchPhaseEnded) {
          [gr touchesEnded:touchSet withEvent:event];
        } else if (phase == UITouchPhaseCancelled) {
          [gr touchesCancelled:touchSet withEvent:event];
        }
        NSInteger stAfter = gr.state;
        // When a recognizer transitions to Began/Changed/Ended outside UIGestureEnvironment,
        // dispatch its UIKit target-action pairs and reset it on terminal states so subsequent
        // gestures work cleanly.
        if (stAfter == UIGestureRecognizerStateBegan ||
            stAfter == UIGestureRecognizerStateChanged ||
            stAfter == UIGestureRecognizerStateEnded) {
          @try {
            NSArray *targets = [gr valueForKey:@"_targets"];
            for (id pair in targets) {
              id target = [pair valueForKey:@"target"];
              SEL action = NULL;
              Ivar iv = class_getInstanceVariable([pair class], "_action");
              if (iv) {
                action = *(SEL *)((uint8_t *)(__bridge void *)pair + ivar_getOffset(iv));
              }
              if (target && action && [target respondsToSelector:action]) {
                ((void (*)(id, SEL, id))objc_msgSend)(target, action, gr);
              }
            }
          } @catch (NSException *e) {
            (void)e;
          }
        }
        if (stAfter == UIGestureRecognizerStateEnded ||
            stAfter == UIGestureRecognizerStateCancelled ||
            stAfter == UIGestureRecognizerStateFailed) {
          [gr reset];
          gr.state = UIGestureRecognizerStatePossible;
        }
      }
    }
  }

  // Also deliver to UIApplication/UIWindow for UIControl and responder-based views.
  [app sendEvent:event];
  return YES;
}

// High-level UIKit fallback when private UITouch event synthesis is unavailable.
static BOOL fallback_tap_in_window(UIWindow *window, CGPoint pt) {
  UIView *hit = [window hitTest:pt withEvent:nil];
  if (!hit) return NO;

  for (UIView *v = hit; v != nil; v = v.superview) {
    if ([v isKindOfClass:[UISwitch class]]) {
      UISwitch *sw = (UISwitch *)v;
      if (sw.enabled) {
        [sw setOn:!sw.isOn animated:YES];
        [sw sendActionsForControlEvents:UIControlEventValueChanged];
        return YES;
      }
    }
    if ([v isKindOfClass:[UITextField class]]) {
      UITextField *tf = (UITextField *)v;
      if (tf.enabled) {
        [tf becomeFirstResponder];
        return YES;
      }
    }
    if ([v isKindOfClass:[UITextView class]]) {
      UITextView *tv = (UITextView *)v;
      if (tv.editable) {
        [tv becomeFirstResponder];
        return YES;
      }
    }
    if ([v isKindOfClass:[UIControl class]]) {
      UIControl *ctrl = (UIControl *)v;
      if (ctrl.enabled) {
        [ctrl sendActionsForControlEvents:UIControlEventTouchUpInside];
        return YES;
      }
    }
    if ([v isKindOfClass:[UITableViewCell class]]) {
      UITableViewCell *cell = (UITableViewCell *)v;
      UIView *p = cell.superview;
      while (p && ![p isKindOfClass:[UITableView class]]) p = p.superview;
      if ([p isKindOfClass:[UITableView class]]) {
        UITableView *tv = (UITableView *)p;
        NSIndexPath *ip = [tv indexPathForCell:cell];
        id<UITableViewDelegate> tvDelegate = tv.delegate;
        if (ip && [tvDelegate respondsToSelector:@selector(tableView:didSelectRowAtIndexPath:)]) {
          [tv selectRowAtIndexPath:ip animated:YES scrollPosition:UITableViewScrollPositionNone];
          [tvDelegate tableView:tv didSelectRowAtIndexPath:ip];
          return YES;
        }
      }
    }
    if ([v isKindOfClass:[UICollectionViewCell class]]) {
      UICollectionViewCell *cell = (UICollectionViewCell *)v;
      UIView *p = cell.superview;
      while (p && ![p isKindOfClass:[UICollectionView class]]) p = p.superview;
      if ([p isKindOfClass:[UICollectionView class]]) {
        UICollectionView *cv = (UICollectionView *)p;
        NSIndexPath *ip = [cv indexPathForCell:cell];
        id<UICollectionViewDelegate> cvDelegate = cv.delegate;
        if (ip && [cvDelegate respondsToSelector:@selector(collectionView:didSelectItemAtIndexPath:)]) {
          [cv selectItemAtIndexPath:ip animated:YES scrollPosition:UICollectionViewScrollPositionNone];
          [cvDelegate collectionView:cv didSelectItemAtIndexPath:ip];
          return YES;
        }
      }
    }
    if ([v accessibilityActivate]) {
      return YES;
    }
  }
  return NO;
}

// The innermost scroll view at pt with content to scroll along the axis (a carousel's row inside a list does not take
// a vertical scroll), else the innermost one.
static UIScrollView *find_scroll_view_at(UIWindow *window, CGPoint pt, BOOL vertical) {
  UIView *hit = [window hitTest:pt withEvent:nil];
  UIScrollView *innermost = nil;
  for (UIView *v = hit; v != nil; v = v.superview) {
    if ([v isKindOfClass:[UIScrollView class]]) {
      UIScrollView *sv = (UIScrollView *)v;
      if (!sv.scrollEnabled) continue;
      UIEdgeInsets inset = sv.adjustedContentInset;
      CGFloat room = vertical ? sv.contentSize.height + inset.top + inset.bottom - sv.bounds.size.height
                              : sv.contentSize.width + inset.left + inset.right - sv.bounds.size.width;
      if (room > 0.5) return sv;
      if (!innermost) innermost = sv;
    }
  }
  return innermost;
}

static BOOL fallback_scroll_in_window(UIWindow *window, CGPoint startPt, CGFloat dx, CGFloat dy) {
  UIScrollView *sv = find_scroll_view_at(window, startPt, fabs(dy) >= fabs(dx));
  if (!sv) return NO;
  CGPoint off = sv.contentOffset;
  UIEdgeInsets inset = sv.adjustedContentInset;
  CGFloat minX = -inset.left;
  CGFloat minY = -inset.top;
  CGFloat maxX = fmax(minX, sv.contentSize.width - sv.bounds.size.width + inset.right);
  CGFloat maxY = fmax(minY, sv.contentSize.height - sv.bounds.size.height + inset.bottom);
  off.x = fmin(maxX, fmax(minX, off.x - dx));
  off.y = fmin(maxY, fmax(minY, off.y - dy));
  [sv setContentOffset:off animated:NO];
  return YES;
}

BOOL apksim_shim_input_tap(double x, double y) {
  record_last_down(x, y);
  __block BOOL ok = NO;
  dispatch_sync(gesture_queue(), ^{
    __block UIWindow *win = nil;
    __block UIView *hitView = nil;
    __block CGPoint pt = CGPointZero;
    __block UITouch *touch = nil;

    run_main_sync(^{
      win = resolve_window_and_point(x, y, &pt);
      if (!win) return;
      touch = create_synthetic_touch(win, pt, UITouchPhaseBegan, 1);
      if (touch) {
        hitView = touch.view;
        ok = dispatch_touches_event(@[touch], hitView);
      }
    });

    if (touch && ok) {
      usleep(35000);  // 35ms realistic press duration across runloop ticks
      run_main_sync(^{
        update_synthetic_touch(touch, hitView, pt, UITouchPhaseEnded);
        ok = dispatch_touches_event(@[touch], hitView);
        // SwiftUI hosting views do not dispatch synthetic UITouches to SwiftUI.Button actions;
        // activate the SwiftUI accessibility node at (x, y) when the hit view is SwiftUI-hosted.
        if (hitView && [NSStringFromClass([hitView class]) containsString:@"SwiftUI"]) {
          (void)apksim_shim_tree_activate_swiftui_at(win, hitView, x, y);
        }
      });
      return;
    }

    run_main_sync(^{
      if (!win) return;
      ok = fallback_tap_in_window(win, pt);
    });
  });
  return ok;
}

BOOL apksim_shim_input_touch(NSString *action, double x, double y) {
  if ([action isEqualToString:@"down"]) {
    record_last_down(x, y);
  }
  __block BOOL ok = NO;
  run_main_sync(^{
    // A touch belongs to the window it went down in until it is lifted.
    BOOL isDown = [action isEqualToString:@"down"];
    CGPoint pt = CGPointZero;
    UIWindow *win = gActiveWindow;
    if (isDown || !win) {
      win = resolve_window_and_point(x, y, &pt);
    } else {
      pt = point_in_window(win, x, y);
    }
    if (!win) return;

    if (isDown) {
      if (gActiveTouch) {
        update_synthetic_touch(gActiveTouch, gActiveHitView, gActivePointPts, UITouchPhaseCancelled);
        dispatch_touches_event(@[gActiveTouch], gActiveHitView);
        gActiveTouch = nil;
        gActiveHitView = nil;
      }
      gActiveWindow = win;
      gActivePointPts = pt;
      gActiveDownPointPts = pt;
      gActiveTouch = create_synthetic_touch(win, pt, UITouchPhaseBegan, 1);
      if (gActiveTouch) {
        gActiveHitView = gActiveTouch.view;
        ok = dispatch_touches_event(@[gActiveTouch], gActiveHitView);
      } else {
        ok = YES;  // Fallback defers to up.
      }
    } else if ([action isEqualToString:@"move"]) {
      CGPoint prev = gActivePointPts;
      gActivePointPts = pt;
      if (gActiveTouch) {
        update_synthetic_touch(gActiveTouch, gActiveHitView, pt, UITouchPhaseMoved);
        ok = dispatch_touches_event(@[gActiveTouch], gActiveHitView);
      } else if (gActiveWindow) {
        ok = fallback_scroll_in_window(gActiveWindow, prev, pt.x - prev.x, pt.y - prev.y);
      }
    } else if ([action isEqualToString:@"up"]) {
      double moveDist = hypot((double)(pt.x - gActiveDownPointPts.x),
                              (double)(pt.y - gActiveDownPointPts.y));
      if (gActiveTouch) {
        UIView *upHit = gActiveHitView;
        update_synthetic_touch(gActiveTouch, gActiveHitView, pt, UITouchPhaseEnded);
        ok = dispatch_touches_event(@[gActiveTouch], gActiveHitView);
        if (moveDist <= 14.0 && upHit &&
            [NSStringFromClass([upHit class]) containsString:@"SwiftUI"]) {
          (void)apksim_shim_tree_activate_swiftui_at(win, upHit, x, y);
        }
        gActiveTouch = nil;
        gActiveHitView = nil;
        gActiveWindow = nil;
      } else if (gActiveWindow) {
        // Without a synthesized touch a `move` scrolled already: only an unmoved finger is a tap.
        ok = moveDist > 14.0 || fallback_tap_in_window(win, pt);
        gActiveWindow = nil;
      }
    } else if ([action isEqualToString:@"cancel"]) {
      if (gActiveTouch) {
        update_synthetic_touch(gActiveTouch, gActiveHitView, pt, UITouchPhaseCancelled);
        ok = dispatch_touches_event(@[gActiveTouch], gActiveHitView);
        gActiveTouch = nil;
        gActiveHitView = nil;
      } else {
        ok = YES;
      }
      gActiveWindow = nil;
    }
  });
  return ok;
}

static BOOL perform_linear_gesture(double x1, double y1, double x2, double y2, int durationMs, BOOL holdBeforeLift) {
  if (durationMs < 16) durationMs = 300;
  if (durationMs > 10000) durationMs = 10000;
  record_last_down(x1, y1);

  __block BOOL ok = NO;
  dispatch_sync(gesture_queue(), ^{
    __block UIWindow *win = nil;
    __block UIView *hitView = nil;
    __block CGPoint startPt = CGPointZero;
    __block CGPoint endPt = CGPointZero;
    __block UITouch *touch = nil;

    run_main_sync(^{
      win = resolve_window_and_point(x1, y1, &startPt);
      if (!win) return;
      CGFloat scale = apksim_shim_display_scale(win);
      endPt = CGPointMake(startPt.x + (CGFloat)((x2 - x1) / scale), startPt.y + (CGFloat)((y2 - y1) / scale));
      touch = create_synthetic_touch(win, startPt, UITouchPhaseBegan, 1);
      if (touch) {
        hitView = touch.view;
        ok = dispatch_touches_event(@[touch], hitView);
      }
    });

    if (!win) return;

    int steps = durationMs / 16;
    if (steps < 2) steps = 2;
    useconds_t stepUs = (useconds_t)(((int64_t)durationMs * 1000) / steps);

    if (!touch || !ok) {
      // Fallback scroll when UITouch private setters are unavailable.
      run_main_sync(^{
        ok = fallback_scroll_in_window(win, startPt, endPt.x - startPt.x, endPt.y - startPt.y);
      });
      return;
    }

    for (int i = 1; i <= steps; i++) {
      usleep(stepUs);
      double t = (double)i / (double)steps;
      CGPoint cur = CGPointMake(startPt.x + (endPt.x - startPt.x) * (CGFloat)t,
                                startPt.y + (endPt.y - startPt.y) * (CGFloat)t);
      run_main_sync(^{
        update_synthetic_touch(touch, hitView, cur, UITouchPhaseMoved);
        dispatch_touches_event(@[touch], hitView);
      });
    }

    // `drag` holds briefly at the endpoint before lifting so VelocityTracker sees zero release velocity (no fling).
    if (holdBeforeLift) {
      for (int h = 0; h < 8; h++) {
        usleep(15000);  // ~120 ms total hold
        run_main_sync(^{
          update_synthetic_touch(touch, hitView, endPt, UITouchPhaseStationary);
          dispatch_touches_event(@[touch], hitView);
        });
      }
    }

    run_main_sync(^{
      update_synthetic_touch(touch, hitView, endPt, UITouchPhaseEnded);
      ok = dispatch_touches_event(@[touch], hitView);

      // UISwipeGestureRecognizer uses private _UIGestureEnvironment velocity gating that
      // does not fire on synthetic UITouches; trigger direction-matched recognizers on swipe.
      if (!holdBeforeLift && hitView) {
        CGFloat dx = endPt.x - startPt.x;
        CGFloat dy = endPt.y - startPt.y;
        NSUInteger dirBit = 0;
        if (fabs(dx) >= fabs(dy) && fabs(dx) >= 24.0) {
          dirBit = dx > 0 ? (1u << 0) : (1u << 1);  // Right=1, Left=2
        } else if (fabs(dy) >= 24.0) {
          dirBit = dy < 0 ? (1u << 2) : (1u << 3);  // Up=4, Down=8
        }
        Class swipeCls = NSClassFromString(@"UISwipeGestureRecognizer");
        SEL selDir = NSSelectorFromString(@"direction");
        if (dirBit != 0 && swipeCls) {
          BOOL fired = NO;
          for (UIView *v = hitView; v != nil && !fired; v = v.superview) {
            NSArray<UIGestureRecognizer *> *grs = [v.gestureRecognizers copy];
            for (UIGestureRecognizer *gr in grs) {
              if (!gr.enabled || ![gr isKindOfClass:swipeCls] || ![gr respondsToSelector:selDir]) continue;
              NSUInteger grDir = ((NSUInteger (*)(id, SEL))objc_msgSend)(gr, selDir);
              if ((grDir & dirBit) == 0) continue;
              @try {
                NSArray *targets = [gr valueForKey:@"_targets"];
                for (id pair in targets) {
                  id target = [pair valueForKey:@"target"];
                  SEL action = NULL;
                  Ivar iv = class_getInstanceVariable([pair class], "_action");
                  if (iv) {
                    action = *(SEL *)((uint8_t *)(__bridge void *)pair + ivar_getOffset(iv));
                  }
                  if (target && action && [target respondsToSelector:action]) {
                    ((void (*)(id, SEL, id))objc_msgSend)(target, action, gr);
                    fired = YES;
                  }
                }
              } @catch (NSException *e) {
                (void)e;
              }
              if (fired) break;
            }
          }
        }
      }
    });
  });
  return ok;
}

BOOL apksim_shim_input_swipe(double x1, double y1, double x2, double y2, int durationMs) {
  return perform_linear_gesture(x1, y1, x2, y2, durationMs, NO);
}

BOOL apksim_shim_input_drag(double x1, double y1, double x2, double y2, int durationMs) {
  return perform_linear_gesture(x1, y1, x2, y2, durationMs, YES);
}

BOOL apksim_shim_input_pinch(double cx, double cy, double fromDist, double toDist, int durationMs) {
  if (durationMs < 16) durationMs = 300;
  if (durationMs > 10000) durationMs = 10000;
  record_last_down(cx, cy);

  __block BOOL ok = NO;
  dispatch_sync(gesture_queue(), ^{
    __block UIWindow *win = nil;
    __block UIView *hitView = nil;
    __block CGPoint center = CGPointZero;
    __block CGFloat r0 = 0, r1 = 0;
    __block UITouch *tA = nil;
    __block UITouch *tB = nil;

    run_main_sync(^{
      win = resolve_window_and_point(cx, cy, &center);
      if (!win) return;
      CGFloat scale = apksim_shim_display_scale(win);
      r0 = (CGFloat)((fromDist * 0.5) / scale);
      r1 = (CGFloat)((toDist * 0.5) / scale);
      CGPoint pA = CGPointMake(center.x - r0, center.y);
      CGPoint pB = CGPointMake(center.x + r0, center.y);
      tA = create_synthetic_touch(win, pA, UITouchPhaseBegan, 1);
      tB = create_synthetic_touch(win, pB, UITouchPhaseBegan, 1);
      if (tA && tB) {
        hitView = tA.view ?: tB.view;
        ok = dispatch_touches_event(@[tA, tB], hitView);
      }
    });

    if (!win || !tA || !tB) return;

    int steps = durationMs / 16;
    if (steps < 2) steps = 2;
    useconds_t stepUs = (useconds_t)(((int64_t)durationMs * 1000) / steps);

    for (int i = 1; i <= steps; i++) {
      usleep(stepUs);
      double t = (double)i / (double)steps;
      CGFloat r = r0 + (r1 - r0) * (CGFloat)t;
      CGPoint pA = CGPointMake(center.x - r, center.y);
      CGPoint pB = CGPointMake(center.x + r, center.y);
      run_main_sync(^{
        update_synthetic_touch(tA, hitView, pA, UITouchPhaseMoved);
        update_synthetic_touch(tB, hitView, pB, UITouchPhaseMoved);
        dispatch_touches_event(@[tA, tB], hitView);
      });
    }

    CGPoint eA = CGPointMake(center.x - r1, center.y);
    CGPoint eB = CGPointMake(center.x + r1, center.y);
    run_main_sync(^{
      update_synthetic_touch(tA, hitView, eA, UITouchPhaseEnded);
      update_synthetic_touch(tB, hitView, eB, UITouchPhaseEnded);
      ok = dispatch_touches_event(@[tA, tB], hitView);
    });
  });
  return ok;
}

BOOL apksim_shim_input_wheel(double x, double y, double amount) {
  __block BOOL ok = NO;
  run_main_sync(^{
    CGPoint pt = CGPointZero;
    UIWindow *win = resolve_window_and_point(x, y, &pt);
    if (!win) return;
    // A positive amount scrolls up (reveals the content above), as Android's AXIS_VSCROLL; scaled to points.
    CGFloat dy = (CGFloat)(amount * 40.0);
    ok = fallback_scroll_in_window(win, pt, 0, dy);
  });
  return ok;
}

// Recursively locates the current first responder in a view hierarchy.
static UIResponder *find_first_responder_in_view(UIView *view) {
  if (!view || view.hidden) return nil;
  if ([view isFirstResponder]) return view;
  for (UIView *sub in view.subviews) {
    UIResponder *found = find_first_responder_in_view(sub);
    if (found) return found;
  }
  return nil;
}

static UIResponder *current_first_responder(void) {
  NSArray<UIWindow *> *wins = apksim_shim_all_windows(YES);
  for (UIWindow *w in [wins reverseObjectEnumerator]) {
    UIResponder *r = find_first_responder_in_view(w);
    if (r) return r;
  }
  return nil;
}

// The characters a key press replaces: the selection, or for a delete at a caret the character before it.
static NSRange edited_range(id<UITextInput> input, NSString *content, BOOL deleting) {
  NSRange range = NSMakeRange(content.length, 0);
  UITextRange *sel = input.selectedTextRange;
  if (sel) {
    NSInteger from = [input offsetFromPosition:input.beginningOfDocument toPosition:sel.start];
    NSInteger to = [input offsetFromPosition:input.beginningOfDocument toPosition:sel.end];
    if (from >= 0 && to >= from && (NSUInteger)to <= content.length) {
      range = NSMakeRange((NSUInteger)from, (NSUInteger)(to - from));
    }
  }
  if (deleting && range.length == 0 && range.location > 0) {
    range = [content rangeOfComposedCharacterSequenceAtIndex:range.location - 1];
  }
  return range;
}

// Asks a text view's delegate about an edit. UIKit does this for its keyboard, not in -insertText: and
// -deleteBackward, so without it a field that formats or limits what is typed never does.
static BOOL delegate_allows_edit(UIResponder *r, NSString *text, BOOL deleting) {
  if ([r isKindOfClass:[UITextField class]]) {
    UITextField *tf = (UITextField *)r;
    id<UITextFieldDelegate> d = tf.delegate;
    if (![d respondsToSelector:@selector(textField:shouldChangeCharactersInRange:replacementString:)]) return YES;
    NSRange range = edited_range((id<UITextInput>)tf, tf.text ?: @"", deleting);
    if (deleting && range.length == 0) return YES;
    return [d textField:tf shouldChangeCharactersInRange:range replacementString:text];
  }
  if ([r isKindOfClass:[UITextView class]]) {
    UITextView *tv = (UITextView *)r;
    id<UITextViewDelegate> d = tv.delegate;
    if (![d respondsToSelector:@selector(textView:shouldChangeTextInRange:replacementText:)]) return YES;
    NSRange range = edited_range((id<UITextInput>)tv, tv.text ?: @"", deleting);
    if (deleting && range.length == 0) return YES;
    return [d textView:tv shouldChangeTextInRange:range replacementText:text];
  }
  return YES;
}

static BOOL insert_text(UIResponder *r, NSString *text) {
  if (![r conformsToProtocol:@protocol(UIKeyInput)]) return NO;
  if (delegate_allows_edit(r, text, NO)) [(id<UIKeyInput>)r insertText:text];
  return YES;
}

BOOL apksim_shim_input_type(NSString *text) {
  if (!text) return NO;
  if (text.length == 0) {
    __block BOOL focused = NO;
    run_main_sync(^{
      focused = [current_first_responder() conformsToProtocol:@protocol(UIKeyInput)];
    });
    return focused;
  }
  // One character (as the user sees it: an emoji or a letter with its accents whole) per main queue turn, to whatever
  // has the focus then: a one-digit-per-box code entry moves it after each.
  __block BOOL ok = NO;
  NSUInteger i = 0;
  while (i < text.length) {
    NSRange ch = [text rangeOfComposedCharacterSequenceAtIndex:i];
    __block BOOL typed = NO;
    run_main_sync(^{
      typed = insert_text(current_first_responder(), [text substringWithRange:ch]);
    });
    if (!typed) break;
    ok = YES;
    i = NSMaxRange(ch);
  }
  return ok;
}

BOOL apksim_shim_input_key(NSString *keyName, int count, NSArray<NSString *> *modifiers) {
  if (keyName.length == 0) return NO;
  if (count < 1) count = 1;
  if (count > 500) count = 500;

  NSString *upper = keyName.uppercaseString;
  BOOL hasShift = NO, hasCtrlOrMeta = NO;
  for (NSString *m in modifiers) {
    NSString *lm = m.lowercaseString;
    if ([lm isEqualToString:@"shift"]) hasShift = YES;
    if ([lm isEqualToString:@"ctrl"] || [lm isEqualToString:@"meta"] || [lm isEqualToString:@"cmd"]) {
      hasCtrlOrMeta = YES;
    }
  }

  __block BOOL ok = NO;
  run_main_sync(^{
    UIResponder *r = current_first_responder();
    if (!r) return;

    // Handle common clipboard/selection shortcuts (Ctrl/Cmd + A/C/V/X).
    if (hasCtrlOrMeta && upper.length == 1) {
      unichar ch = [upper characterAtIndex:0];
      if (ch == 'A' && [r respondsToSelector:@selector(selectAll:)]) {
        [r selectAll:nil];
        ok = YES;
        return;
      }
      if (ch == 'C' && [r respondsToSelector:@selector(copy:)]) {
        [r copy:nil];
        ok = YES;
        return;
      }
      if (ch == 'V' && [r respondsToSelector:@selector(paste:)]) {
        [r paste:nil];
        ok = YES;
        return;
      }
      if (ch == 'X' && [r respondsToSelector:@selector(cut:)]) {
        [r cut:nil];
        ok = YES;
        return;
      }
    }

    if ([upper isEqualToString:@"ESCAPE"] || [upper isEqualToString:@"ESC"]) {
      [r resignFirstResponder];
      ok = YES;
      return;
    }

    // Any other shortcut types nothing.
    if (hasCtrlOrMeta && upper.length == 1) return;

    if (![r conformsToProtocol:@protocol(UIKeyInput)]) {
      return;
    }
    id<UIKeyInput> keyInput = (id<UIKeyInput>)r;

    for (int i = 0; i < count; i++) {
      if ([upper isEqualToString:@"DEL"] || [upper isEqualToString:@"BACKSPACE"] || [upper isEqualToString:@"DELETE"]) {
        if (delegate_allows_edit(r, @"", YES)) [keyInput deleteBackward];
        ok = YES;
      } else if ([upper isEqualToString:@"ENTER"] || [upper isEqualToString:@"RETURN"]) {
        if ([r isKindOfClass:[UITextField class]]) {
          UITextField *tf = (UITextField *)r;
          id<UITextFieldDelegate> tfDelegate = tf.delegate;
          BOOL asks = [tfDelegate respondsToSelector:@selector(textFieldShouldReturn:)];
          if (!asks || [tfDelegate textFieldShouldReturn:tf]) {
            [tf sendActionsForControlEvents:UIControlEventEditingDidEndOnExit | UIControlEventPrimaryActionTriggered];
          }
          if (!asks) [tf resignFirstResponder];
        } else {
          (void)insert_text(r, @"\n");
        }
        ok = YES;
      } else if ([upper isEqualToString:@"SPACE"]) {
        (void)insert_text(r, @" ");
        ok = YES;
      } else if ([upper isEqualToString:@"TAB"]) {
        (void)insert_text(r, @"\t");
        ok = YES;
      } else if (keyName.length == 1) {
        NSString *chStr = hasShift ? upper : keyName.lowercaseString;
        (void)insert_text(r, chStr);
        ok = YES;
      }
    }
  });
  return ok;
}

BOOL apksim_shim_input_paste(void) {
  __block BOOL ok = NO;
  run_main_sync(^{
    NSString *str = UIPasteboard.generalPasteboard.string;
    if (!str) return;
    UIResponder *r = current_first_responder();
    if (r) ok = insert_text(r, str);
  });
  return ok;
}
