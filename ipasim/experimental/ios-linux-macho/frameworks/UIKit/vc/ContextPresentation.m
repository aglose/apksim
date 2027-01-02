// What a child presents in its own context (definesPresentationContext) lies beside the child's view in the container's,
// or in its place. When the container moves the child or takes it away, all of that goes along: it is gathered in one
// view for as long.
#import "VC_Private.h"

__attribute__((objc_runtime_name("UIViewControllerWrapperView"))) @interface ApxWrapperView : UIView
@end
@implementation ApxWrapperView
@end

UIPresentationController *apx_vc_in_context(UIViewController *vc) {
  UIPresentationController *pc = vc && vc->_presented ? vc->_presented->_presentationController : nil;
  return pc && pc->_inContext && pc->_container ? pc : nil;
}
BOOL apx_vc_is_covered(UIViewController *vc) {
  UIPresentationController *pc = apx_vc_in_context(vc);
  return pc && pc->_keepsView && !vc->_transition;  // until that is over both are there
}
ApxAppearance apx_vc_seen(UIViewController *vc) {
  while (apx_vc_is_covered(vc)) vc = vc->_presented;
  return vc->_appearance;
}
// It is found by what is in it: the presentation may end, or begin, while it is there.
static UIView *wrapper_of(UIViewController *vc) {
  UIPresentationController *pc = apx_vc_in_context(vc);
  UIView *up = vc->_view.superview, *other = pc ? pc->_container.superview : nil;
  return [up isKindOfClass:[ApxWrapperView class]]      ? up
         : [other isKindOfClass:[ApxWrapperView class]] ? other
                                                        : nil;
}

UIView *apx_vc_gather(UIViewController *vc) {
  if (!vc) return nil;
  UIPresentationController *pc = apx_vc_in_context(vc);
  UIView *wrapper = wrapper_of(vc), *view = vc->_view;
  if (!pc) return wrapper ?: view;
  UIView *box = pc->_container;
  if (!wrapper) {
    wrapper = [[ApxWrapperView alloc] initWithFrame:box.frame];
    wrapper.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [box.superview insertSubview:wrapper aboveSubview:box];
  }
  pc->_wrapper = wrapper;
  // An animator may have put the child's view elsewhere, also one that is not to be seen now.
  if (apx_vc_is_covered(vc)) [view removeFromSuperview];
  else if (view.superview != wrapper) [wrapper insertSubview:view atIndex:0];
  if (box.superview != wrapper) [wrapper addSubview:box];
  apx_vc_place(vc, wrapper.frame);
  return wrapper;
}

void apx_vc_place(UIViewController *vc, CGRect frame) {
  UIPresentationController *pc = apx_vc_in_context(vc);
  UIView *wrapper = wrapper_of(vc), *view = vc->_view;
  if (wrapper) {
    if (!CGRectEqualToRect(wrapper.frame, frame)) wrapper.frame = frame;
    frame = wrapper.bounds;
  }
  if (!CGRectEqualToRect(view.frame, frame)) view.frame = frame;
  if (!pc) return;
  UIView *box = pc->_container, *room = box.superview;
  if (!CGRectEqualToRect(box.frame, frame)) box.frame = frame;
  if (!pc->_keepsView) return;
  pc->_place = room;
  pc->_placeIndex = (NSInteger)[room.subviews indexOfObjectIdenticalTo:box];
  pc->_placeFrame = frame;
  pc->_placeSize = room.bounds.size;
}

BOOL apx_vc_is_elsewhere(UIViewController *vc, UIViewController *container) {
  return vc && vc->_parent && vc->_parent != container;
}
static BOOL has_own_place(UIViewController *vc, UIViewController *container) {
  UIView *view = vc->_view;
  if ([view.superview isKindOfClass:[ApxWrapperView class]]) view = view.superview;
  return view.superview && ![view isDescendantOfView:container->_view];
}
BOOL apx_vc_is_given_away(UIViewController *vc, UIViewController *container) {
  return vc && (apx_vc_is_elsewhere(vc, container) || has_own_place(vc, container));
}
// The child's view lies neither where what it presents does, nor in that.
static BOOL is_apart(UIViewController *vc) {
  UIView *up = vc->_view.superview, *box = apx_vc_in_context(vc)->_container;
  return up && up != box.superview && ![up isKindOfClass:[ApxWrapperView class]] && ![up isDescendantOfView:box];
}
// Off all they are in: what the child presents, its view, unless that stays, and the wrapper.
static void take_apart(UIViewController *vc, UIView *box, BOOL stays) {
  UIView *wrapper = wrapper_of(vc);
  [box removeFromSuperview];
  if (!stays) [vc->_view removeFromSuperview];
  [wrapper removeFromSuperview];
}
static void context_ends(UIViewController *vc, BOOL stays) {
  UIPresentationController *pc = apx_vc_in_context(vc);
  if (!pc) return;
  UIView *box = pc->_container;
  if (apx_vc_is_covered(vc) && !stays) [vc->_view removeFromSuperview];
  apx_vc_loses_place(vc);
  // It is dismissed before its views go: what it hears of that is that it is being dismissed.
  apx_dismiss(vc, NO, nil);
  take_apart(vc, box, stays);
}

void apx_vc_show(UIViewController *vc, UIViewController *container, UIView *room, CGRect frame) {
  [vc loadViewIfNeeded];
  if (apx_vc_is_elsewhere(vc, container)) return;
  UIPresentationController *pc = apx_vc_in_context(vc);
  if ((!apx_vc_is_covered(vc) && vc->_view.superview != room) || (pc && pc->_container.superview != room)) {
    UIView *all = apx_vc_gather(vc);
    if (all.superview != room) {
      apx_vc_place(vc, frame);
      [room addSubview:all];
    }
    if (all != vc->_view) {
      for (UIView *v in [all.subviews copy]) [room insertSubview:v belowSubview:all];
      [all removeFromSuperview];
    }
  }
  apx_vc_place(vc, frame);
}

void apx_vc_take_out(UIViewController *vc, UIViewController *container, BOOL leaves, BOOL animator) {
  // The app may also have made it the root of a window already.
  if (!vc || apx_vc_is_elsewhere(vc, container) || (vc->_view && vc->_view.window.rootViewController == vc)) return;
  UIPresentationController *pc = apx_vc_in_context(vc);
  BOOL ends = leaves && !vc->_removed;
  if (!animator && has_own_place(vc, container)) {
    if (ends) context_ends(vc, YES);
    else if (pc) [wrapper_of(vc) ?: pc->_container removeFromSuperview];
  } else if (ends) {
    context_ends(vc, NO);
    take_apart(vc, nil, NO);
  } else {
    [apx_vc_gather(vc) removeFromSuperview];
  }
}

// ---- A child that leaves its parent ----

void apx_vc_context_ends(UIViewController *vc) {
  if (apx_vc_in_context(vc)) context_ends(vc, is_apart(vc));
}

void apx_vc_context_leaves(UIViewController *vc) {
  UIPresentationController *pc = apx_vc_in_context(vc);
  if (!pc) return;
  if (!vc->_presented->_beingDismissed) apx_vc_finish_presentations(vc);
  if (apx_vc_in_context(vc) != pc) return;
  UIView *box = pc->_container;
  // If the child's view lies there still, either it goes when that does, or both stay.
  if (wrapper_of(vc)) take_apart(vc, box, is_apart(vc));
  else if (vc->_presented->_beingDismissed || vc->_view.superview != box.superview) [box removeFromSuperview];
  apx_vc_loses_place(vc);
}

// The containers of UIKit see to both views themselves. With one of the app's own, which knows only the child's, what
// that presents has to go after it. One that had no parent when it began to present is not a child.
static BOOL may_follow(UIViewController *vc) {
  UIPresentationController *pc = apx_vc_in_context(vc);
  return pc && !pc->_presentingVC && !vc->_transition && !vc->_presented->_beingDismissed &&
         ![vc->_parent _apxPlacesChildren] &&
         ![vc->_view isDescendantOfView:pc->_container];  // where an animator may have left it
}
static BOOL follows(UIViewController *vc) {
  return may_follow(vc) && vc->_view.superview != apx_vc_in_context(vc)->_container.superview;
}
void apx_vc_view_moved(UIViewController *vc) {
  UIPresentationController *pc = apx_vc_in_context(vc);
  if (!pc) return;
  if (!vc->_view.window) {
    if (follows(vc) && !pc->_keepsView) [pc->_container removeFromSuperview];
    return;
  }
  // At once within the window: what it lay in may go in the same turn, and it would hear that it leaves and comes back.
  UIView *view = vc->_view, *box = pc->_container;
  BOOL moved = box.window == view.window && follows(vc);
  if (moved)
    [UIView performWithoutAnimation:^{
      box.frame = view.frame;
      [view.superview insertSubview:box aboveSubview:view];
    }];
  // The rest in the next turn: the app gives the view its frame, or constraints, right after it has put it there, and may
  // tell the containers later too.
  BOOL (^goes)(void) = ^BOOL { return vc->_view.window && (moved ? may_follow(vc) : follows(vc)); };
  dispatch_async(dispatch_get_main_queue(), ^{
    if (!goes()) return;
    [vc->_view.window layoutIfNeeded];
    if (goes()) apx_vc_present_beside(vc);
  });
}
