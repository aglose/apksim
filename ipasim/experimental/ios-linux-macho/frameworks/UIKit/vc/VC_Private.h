// View controllers' internals: appearance states, transitions, presentations.
#import "Controls_Private.h"
#import "Resources_Private.h"

typedef NS_ENUM(NSInteger, ApxAppearance) { ApxDisappeared, ApxAppearing, ApxAppeared, ApxDisappearing };

@class ApxTransition, ApxCurledPage;

@interface UIViewController () {
 @public
  UIView *_view;
  BOOL _ownsView;  // the view's _apxViewController is this one
  __unsafe_unretained UIViewController *_parent;
  NSMutableArray<UIViewController *> *_children;
  UIViewController *_presented;
  __unsafe_unretained UIViewController *_presenting;
  ApxAppearance _appearance;
  BOOL _appearAnimated, _saidAppearing;
  BOOL _managed;  // its container (or a presentation) runs its appearance callbacks, not the window hooks
  BOOL _beingPresented, _beingDismissed, _movingToParent, _movingFromParent;
  BOOL _removed;  // by the app, with -removeFromParentViewController, from a parent that lets it go when its move is over
  BOOL _loadingView;
  UITraitCollection *_containerTraits;  // _apxSetOwnTraits:forChild: of this container
  __weak UIViewController *_containerOfTraits;
  UIPresentationController *_presentationController;
  ApxTransition *_transition;  // running with this controller as container or presenter
  UINavigationItem *_navigationItem;
  UITabBarItem *_tabBarItem;
  NSString *_nib;
  NSBundle *_bundle;
  UIStoryboard *_storyboard;
  id _storyboardSource;  // what a storyboard keeps about the scene: its view's nib, its segues
}
- (UIEdgeInsets)_apxInsetsForChild:(UIViewController *)child inherited:(UIEdgeInsets)inherited;  // containers with bars
- (void)_apxAddChild:(UIViewController *)child;  // containment alone; the public methods also go to the list of tabs or the stack
- (void)_apxLeaveParent;
- (void)_apxSetOwnTraits:(UITraitCollection *)traits forChild:(UIViewController *)child;  // a container's; the app's own override goes over them
- (BOOL)_apxLetGoOf:(UIViewController *)child;  // YES: it was on such a list, and has left with its place there
- (BOOL)_apxPlacesChildren;  // a container of UIKit, which puts their views in place
- (NSArray<UIViewController *> *)_apxVisibleChildren;  // those that appear and disappear with it
- (void)_apxPrepareToAppear;  // containers put the visible child's view in place
- (UIViewController *)_apxTopChild;  // the child the user sees in front
- (BOOL)_apxBack;  // the `back` command
- (void)_apxLayoutContainer;  // called when its view lays out, before viewDidLayoutSubviews
- (void)_apxScrolled:(UIScrollView *)scroll;
- (void)_apxItemChanged;  // a child's navigationItem or tabBarItem changed
- (void)_apxDidAppear;  // after viewDidAppear:
- (double)_apxCollapsed;  // how much of a large title scrolling has put away
- (void)_apxAnimateIn:(ApxTransition *)transition;  // presentation and dismissal that is not the usual slide
- (void)_apxAnimateOut:(ApxTransition *)transition;
- (BOOL)_apxHasOwnAnimation;
- (BOOL)_apxHidesBottomBar;  // hidesBottomBarWhenPushed somewhere in what it shows
@end
@interface UINavigationController (ApxInternal)
- (void)_apxRelayout:(BOOL)animated;  // its bars' heights changed
@end

// Appearance callbacks of a controller and the children that come with it. Ending runs children first.
void apx_vc_begin(UIViewController *vc, BOOL appearing, BOOL animated);
void apx_vc_end(UIViewController *vc);
// The end of a move for one that stays: it goes at once when its container has left the screen meanwhile.
void apx_vc_arrive(UIViewController *vc);
void apx_vc_release(UIViewController *vc);  // the end of _managed, unless a presentation has its view
UIViewController *apx_vc_root(UIViewController *vc);  // its topmost parent

// A container's child with what it presents in its own context (ContextPresentation.m). For any other child this is about
// its view alone.
UIPresentationController *apx_vc_in_context(UIViewController *vc);  // of what it presents there, or nil
BOOL apx_vc_is_covered(UIViewController *vc);  // that is there in place of the child's view: the child does not appear
ApxAppearance apx_vc_seen(UIViewController *vc);  // of the one that is seen there
UIView *apx_vc_gather(UIViewController *vc);  // all in one view, to be moved or taken out
void apx_vc_place(UIViewController *vc, CGRect frame);
// The child's views belong to the container that is its parent now. One that has it on its list still, or in a move that
// is not over, leaves them alone when that is another one.
BOOL apx_vc_is_elsewhere(UIViewController *vc, UIViewController *container);
// That, or the app has put its view in a place of its own, outside the container's: there it stays when the child leaves.
// An animator does the same for as long as its move runs, so this is asked before one, or where there was none.
BOOL apx_vc_is_given_away(UIViewController *vc, UIViewController *container);
// Puts it in there, each by itself again.
void apx_vc_show(UIViewController *vc, UIViewController *container, UIView *room, CGRect frame);
// With an animator, which may have put its views anywhere, it is from there.
void apx_vc_take_out(UIViewController *vc, UIViewController *container, BOOL leaves, BOOL animator);
// A child that is popped, or is no tab any more, ends what it presents there. One that the app removes from its parent
// may only be on its way to another, or come back: it goes on presenting, out of sight.
void apx_vc_context_ends(UIViewController *vc);
void apx_vc_context_leaves(UIViewController *vc);
void apx_vc_view_moved(UIViewController *vc);  // into a window, out of it, or in it: in a container of the app's own
                                               // what it presents follows
void apx_vc_finish_presentations(UIViewController *vc);
void apx_vc_present_beside(UIViewController *vc);  // where its view is now, or in its place

// The root view of a container: lays out its controller's bars and children in layoutSubviews.
__attribute__((objc_runtime_name("UILayoutContainerView"))) @interface ApxContainerView : UIView
@end

@interface ApxTransition : NSObject <UIViewControllerContextTransitioning, UIViewControllerTransitionCoordinator>
@property(nonatomic, strong) UIViewController *from, *to;
@property(nonatomic, strong) UIView *fromView, *toView;
@property(nonatomic, strong) UIView *container;
@property(nonatomic) CGRect fromStart, fromEnd, toStart, toEnd;
@property(nonatomic) BOOL animates;
@property(nonatomic) UIModalPresentationStyle style;
@property(nonatomic) NSTimeInterval duration;
@property(nonatomic, strong) id<UIViewControllerAnimatedTransitioning> animator;
@property(nonatomic, strong) id<UIViewControllerInteractiveTransitioning> interactor;
@property(nonatomic, copy) void (^before)(void);      // state the default animation starts from
@property(nonatomic, copy) void (^animations)(void);  // the default animation
@property(nonatomic, copy) void (^finished)(BOOL completed);
@property(nonatomic) UIInterfaceOrientation turnsFrom, turnsTo;  // of the device; 0: it does not turn
- (void)run;
- (void)finishNow;
- (BOOL)_apxStarting;  // it is still being set up
- (void)follow;  // the change is made already: only what was asked to run alongside
// For UIPercentDrivenInteractiveTransition.
- (void)_apxStart;                 // the animator, by itself
- (void)_apxScrub;                 // the same, with time standing still
- (BOOL)_apxDone;
- (BOOL)_apxHeld;                  // the user moves it
- (void)_apxSeek:(double)percent;
- (void)_apxGoOn:(BOOL)on speed:(double)speed timing:(id<UITimingCurveProvider>)timing;
@end
@interface UIPercentDrivenInteractiveTransition () {
 @package
  ApxTransition *_context;  // while it runs
  BOOL _deciding;           // it tells the context, and moves on itself
}
@end
@interface UIPercentDrivenInteractiveTransition (ApxTransition)
- (void)_apxLetGo:(ApxTransition *)context;
@end

// The pages of a UIPageViewController that curl (PageCurl.m).
@interface ApxBook : NSObject <UIGestureRecognizerDelegate>
@property(nonatomic) UIPageViewControllerSpineLocation spine;
@property(nonatomic, copy) NSArray<UIViewController *> *given;  // by the app while it is asked where the spine goes
@property(nonatomic, readonly) UIView *room;  // where they are
@property(nonatomic, readonly) NSArray<UIViewController *> *pages;
@property(nonatomic, readonly) NSArray<UIGestureRecognizer *> *gestures;
- (instancetype)initWithOwner:(UIPageViewController *)owner spine:(UIPageViewControllerSpineLocation)spine;
- (void)setPages:(NSArray<UIViewController *> *)pages forward:(BOOL)forward animated:(BOOL)animated completion:(void (^)(BOOL))completion;
- (void)layout;
@end
@interface ApxCurledPage : UIView <UIViewControllerAnimatedTransitioning>
@property(nonatomic) BOOL up;
- (instancetype)initOf:(UIViewController *)presenter frame:(CGRect)frame;
- (void)curl:(double)seconds then:(void (^)(void))done;
@end

@interface UIPresentationController () {
 @public
  UIView *_container;
  UIModalPresentationStyle _style;
  __weak UIViewController *_presentedVC;
  UIViewController *_presentingVC;
  // While it keeps the presenter's view: where that one goes back to.
  BOOL _keepsView;
  __weak UIView *_place;
  NSInteger _placeIndex;
  CGRect _placeFrame;
  CGSize _placeSize;  // of the superview, then
  NSArray<NSLayoutConstraint *> *_placeConstraints;
  BOOL _inContext;  // the container is beside the presenter's view, not in the window
  ApxCurledPage *_curled;  // the presenter, with the style of a partial curl
  UIView *_wrapper;  // has the container while the child is away
  enum { ApxNothing, ApxDismissed, ApxCalledOff } _untold;  // how it ended, until it has heard so
}
- (void)_apxLayout;
- (void)_apxWillTransition:(ApxTransition *)transition presenting:(BOOL)presenting;
- (BOOL)_apxUserDismiss;  // swipe, tap outside, back; asks the delegate
- (BOOL)_apxDismissByHand;  // the same whatever the style: a zoomed page can be dragged away from a full screen too
@end
void apx_present(UIViewController *presented, UIViewController *source, BOOL animated, void (^completion)(void));
void apx_dismiss(UIViewController *presenter, BOOL animated, void (^completion)(void));
void apx_vc_gone_first(UIViewController *vc);  // ends its dismissal, if it is on its way out

UIPresentationController *apx_make_presentation(UIViewController *presented, UIViewController *presenting,
                                                UIViewController *source);
id<UILayoutSupport> apx_layout_support(UIViewController *vc, BOOL bottom);
void apx_vc_status_bar_changed(void);
// Tells the watcher (its _apxScrolled:) when the scroll view scrolls: bars that follow it. nil stops.
void apx_vc_watch_scroll(UIScrollView *scroll, UIViewController *watcher);
// The scroll view of a controller that a bar at the top (or bottom) lies over; nil when it has none.
UIScrollView *apx_vc_content_scroll(UIViewController *vc);
@interface UITabBarController (ApxScroll)
- (void)_apxTabScrolled:(UIScrollView *)scroll;  // the content of a tab moves
@end
// The animator of its preferredTransition when it comes over the other one or leaves it, or nil, and the finger that moves it back.
id<UIViewControllerAnimatedTransitioning> apx_vc_preferred_animator(UIViewController *vc, UIViewController *other, BOOL comes);
id<UIViewControllerInteractiveTransitioning> apx_vc_preferred_hand(UIViewController *vc);
BOOL apx_vc_zooms(UIViewController *vc);  // it goes back into the view that it grew from
@interface UISheetPresentationController (ApxDrag)
- (BOOL)_apxIsSmallest;  // a drag down takes the sheet away, and no longer to a smaller detent
@end
BOOL apx_vc_in_sheet(UIViewController *vc);
// Where content starts below the bars now: the adjusted top inset less what a collapsed large title gave free.
double apx_vc_visible_top(UIScrollView *scroll);
