// The private seam between UIKit/core (UIView, UIWindow, UIResponder, UIScrollView, the control commands) and the rest
// of UIKit: Auto Layout (layout/), view controllers (vc/) and controls (controls/). Core calls the apx_* functions and
// implements the "offered by core" methods; layout/, vc/ and controls/ implement the functions.
#import <UIKit/UIKit.h>

// ---- Offered by core ------------------------------------------------------------------------------------------------
@interface UIView (ApxBridge)
// Opaque strong slot for the layout engine's state of this view: a plain ivar, nil at first.
@property (nonatomic, strong) id _apxLayout;
// The controller whose root view this is. Set by UIViewController (unretained both ways: cleared in its dealloc).
// -nextResponder returns it, and its own -nextResponder is the view's superview (or the window).
@property (nonatomic, assign) UIViewController *_apxViewController;
// Recomputes the safe area of this subtree (after a bar, additionalSafeAreaInsets or the frame changed), calling
// safeAreaInsetsDidChange and apx_layout_insets_changed where it differs.
- (void)_apxInvalidateSafeArea;
@end
@interface UIScrollView (ApxBridge)
- (void)_apxBecomePageContent;  // apx_vc_find_content
- (BOOL)_apxHasRows;  // tables, and collections that go down
- (BOOL)_apxSizesOwnContent;  // tables, collections and text: what is tied to their edges does not size their content
@end
@interface UIControl (ApxBridge)
// YES when a tap is what the control is there for: the tap recognizers of the views around it leave it alone. The kit's
// buttons and text fields say so; an app's own subclass of UIControl does not, and there the recognizer gets the tap.
- (BOOL)_apxActsOnTap;
@end

// ---- Layout pass (called by core) -----------------------------------------------------------------------------------
// Core's order for one view that needs layout: controller viewWillLayoutSubviews, [view layoutSubviews], controller
// viewDidLayoutSubviews (controller = _apxViewController, when set).
//
// First thing in -layoutIfNeeded (receiver = root) and in the per-frame layout pass of each window: runs
// updateConstraints where it is needed (children first), solves, and calls setNeedsLayout on the superviews of what
// will move.
void apx_layout_prepare(UIView *root);
// An inputAccessoryView that is as high as its contents gets its new height before the next layout; nil when a
// controller was presented or dismissed (TextEditing.m).
extern __weak UIView *apx_fitting_accessory;
extern BOOL apx_accessory_stale;
void apx_input_view_changed(UIView *view);
void apx_input_views_layout(void);
// The body of -[UIView layoutSubviews] itself (so [super layoutSubviews] places the constrained subviews): sets the
// frames of view's direct subviews through setBounds:/setCenter:.
void apx_layout_subviews(UIView *view);

// ---- Hierarchy and geometry (called by core) ------------------------------------------------------------------------
// After bounds, center or frame changed in any way (also a scroll view's contentOffset).
void apx_layout_direction_changed(UIView *view);  // its constraints count from the other side
void apx_layout_geometry_changed(UIView *view);
// safeAreaInsets or layoutMargins changed.
void apx_layout_insets_changed(UIView *view);
void apx_layout_content_size_changed(UIScrollView *view);
// Before view leaves its superview (also when it moves to another one), while the superview link is still there.
void apx_layout_will_remove(UIView *view);
// After view got a new superview.
void apx_layout_did_add(UIView *view);
// After view.hidden changed: stack views leave hidden views out.
void apx_layout_hidden_changed(UIView *view);
// For every view of a subtree whose window changes: right before its willMoveToWindow:, and right before its
// didMoveToWindow. Drives appearance callbacks of controllers' views and the UIAppearance proxies.
void apx_view_will_move_to_window(UIView *view, UIWindow *window);
void apx_view_did_move_to_window(UIView *view);
// After view, a controller's, has gone from one superview to another in its window.
void apx_view_did_move_in_window(UIView *view);
// Automatic trait tracking around updateConstraints / updateViewConstraints.
void *apx_track_constraints_begin(UIView *view);
void apx_track_constraints_end(void *token);

void ApxFocusShown(UIScrollView *list, NSIndexPath *path);  // the row has a cell: it has the focus if the row had it
void ApxFocusReused(UIView *cell);  // UIFocusSystem.m: the list has taken the cell from its row: the focus stays with the row

// ---- View controllers (called by core) ------------------------------------------------------------------------------
// The safe area of a controller's root view: the inherited insets (from the superview, clipped to the frame) plus the
// controller's additionalSafeAreaInsets and what its container's bars cover.
UIEdgeInsets apx_vc_safe_area(UIViewController *vc, UIEdgeInsets inherited);
// After the safe area of the controller's view changed, and it was told. The page of a navigation controller now looks for its
// content: its view or, down from there through first subviews, also those of child controllers, the first scroll view. That one
// keeps short content clear of the bars, and does so for good: in another place, on another page and under a tab bar too. What
// the app adds, takes away or puts in another order later counts at the next change. UNDOCUMENTED: Apple's text says no more than
// "the content view" and has tab bar controllers too, but this is what the simulator of iOS 26.1 did in each of these cases.
void apx_vc_find_content(UIViewController *vc);
// What the controller's parent set for it with setOverrideTraitCollection:forChildViewController:, or nil.
UITraitCollection *apx_vc_override_traits(UIViewController *vc);
// Tells the one of its traits if they are not those that it was told of last; `before` if it never was. YES: they are not.
BOOL apx_vc_tell_traits(UIViewController *vc, UITraitCollection *before);
BOOL apx_presentation_tell_traits(UIPresentationController *shown, UITraitCollection *before);
UIPresentationController *apx_vc_shown_by(UIViewController *vc);  // if it is presented, or is about to be
extern BOOL apx_vc_overrides_traits;  // somebody did so in this run: a controller, a view, a scene
// A window with controllers in it goes out of sight (hide does it), or has come back: they hear of it like the
// controllers of a view that leaves the window. Those whose views come with the window hear of it from the views.
void apx_vc_window_hides(UIWindow *window, void (^hide)(void));
void apx_vc_window_shown(UIWindow *window);
// A presentation keeps the controller's view, and puts it back into the window at its end.
BOOL apx_vc_view_is_away(UIViewController *vc);
void apx_vc_loses_place(UIViewController *vc);  // it does not: another root has taken the place
// The `back` control command: dismisses the top presentation or pops the visible navigation stack. 1 if it did
// something.
int apx_vc_back(UIWindow *window);
// The top visible controller of the window, through presentations, navigation and tabs.
UIViewController *apx_vc_top(UIWindow *window);
// The one whose supportedInterfaceOrientations count: the root, or what is presented over the whole screen. Containers do
// not ask their children, unless the app overrides them to do so.
UIViewController *apx_vc_that_turns(UIWindow *window);

// ---- First responder and typing (called by core) --------------------------------------------------------------------
// After the first responder changed (either may be nil): shows or hides the keyboard, its notifications, the input
// accessory view and inputView.
void apx_first_responder_changed(UIResponder *before, UIResponder *now);
extern void (*apx_first_responder_watch)(void);  // called then as well, once there is a tool picker of PencilKit
// Whose inputAccessoryView a responder is in, or nil when it is not in the one that is shown.
UIResponder *apx_accessory_owner(UIResponder *responder);
// The `type` command: types into the first responder like the keyboard does, delegate callbacks included ("\n" =
// return,
// "\b" = delete). 0 when it takes no text.
int apx_type_text(UIResponder *responder, NSString *text);

// UIView methods that layout/UIView+AutoLayout.m implements, so core must not (declared in <UIKit/UIViewAutoLayout.h>):
//   constraints, addConstraint(s):, removeConstraint(s):, translatesAutoresizingMaskIntoConstraints,
//   setNeedsUpdateConstraints, needsUpdateConstraints, updateConstraintsIfNeeded, updateConstraints,
//   +requiresConstraintBasedLayout, intrinsicContentSize, invalidateIntrinsicContentSize, contentHuggingPriority...,
//   contentCompressionResistance..., systemLayoutSizeFittingSize..., alignmentRectInsets, alignmentRectForFrame:,
//   frameForAlignmentRect:, viewFor(First|Last)BaselineLayout, all *Anchor properties, layoutGuides, addLayoutGuide:,
//   removeLayoutGuide:, layoutMarginsGuide, readableContentGuide, safeAreaLayoutGuide, keyboardLayoutGuide,
//   hasAmbiguousLayout, constraintsAffectingLayoutForAxis:, exerciseAmbiguityInLayout, and
//   -[UIScrollView contentLayoutGuide] / frameLayoutGuide.
// Core keeps layoutMargins, directionalLayoutMargins, preservesSuperviewLayoutMargins, insetsLayoutMarginsFromSafeArea,
// safeAreaInsets, safeAreaInsetsDidChange, layoutMarginsDidChange, autoresizingMask, sizeThatFits:, sizeToFit.
