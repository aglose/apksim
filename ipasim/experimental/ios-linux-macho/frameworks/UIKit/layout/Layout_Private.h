// Auto Layout's own types: the per-view state, the engine of a host view, constraint internals.
//
// A host is a view whose size is given from outside: the root of a hierarchy, or a view that translates its
// autoresizing mask. Each host has its own engine, which places the constrained views below it down to the next hosts,
// so that a change in a table cell solves a few constraints instead of the window's. A constraint that reaches through
// a host from outside (state->crossed) merges that host into the outer engine.
#import "UIKitBridge_Private.h"

@class ApxEngine;

@interface ApxLayoutState : NSObject {
 @public
  __unsafe_unretained UIView *view;
  BOOL translates;                       // translatesAutoresizingMaskIntoConstraints
  BOOL needsUpdate, subtreeNeedsUpdate;  // updateConstraints
  BOOL intrinsicValid;
  BOOL insetsUsed, keyboardUsed;
  // Of a scroll view, and 1 << axis each. The first two are found out anew by each solution.
  unsigned char offsetUsed;   // something in it is tied to a place in the visible part, which scrolling moves
  unsigned char contentOpen;  // its constraints leave this side of the content open
  unsigned char contentOurs;  // the engine wrote this side of the content's size, not the app
  double offset[2];           // that the solution is for
  int crossed;  // active constraints that go through this view: from something inside it to something outside
  int outside;  // active constraints on this view itself that are installed on an ancestor
  float hug[2], resist[2];
  CGSize intrinsic;
  NSMutableArray<NSLayoutConstraint *> *constraints;
  NSMutableArray<UILayoutGuide *> *guides;
  UILayoutGuide *margins, *readable, *safe, *content, *frame;
  UIKeyboardLayoutGuide *keyboard;
  ApxEngine *engine;
  // The last solution that placed this view: its alignment rectangle in the host's coordinates.
  unsigned solution;
  double rect[4];
  UIEdgeInsets align;
  int item;  // while an engine is being built
  unsigned build;
  void (^sizeTold)(void);  // another layout than this one goes by the view's size (SwiftUI's)
}
@end
// `told` is called at each invalidateIntrinsicContentSize of the view (Representables.swift).
void ApxViewTellSize(UIView *view, void (^told)(void));
BOOL ApxViewHasConstraints(UIView *view);

@interface ApxEngine : NSObject {
 @public
  __unsafe_unretained UIView *host;
  BOOL dirty, solving;
  unsigned solution;
  CGSize size;  // the host's size it was solved for
  NSMutableDictionary<NSString *, NSLayoutConstraint *> *doubts;  // conflicts that may end with the margins
  __weak UIView *wished;  // for the next solution: a place and size where the constraints leave a choice
  double wish[4];
}
@end

typedef NS_ENUM(NSInteger, ApxGuideKind) {
  ApxGuideUser, ApxGuideMargins, ApxGuideReadable, ApxGuideSafeArea, ApxGuideContent, ApxGuideFrame, ApxGuideKeyboard,
};
@interface UILayoutGuide () {
 @public
  ApxGuideKind _kind;
  __unsafe_unretained UIView *_owner;
  unsigned _solution;
  double _rect[4];
  UIEdgeInsets _from;  // constants of system guides while building
  int _item;
  unsigned _build;
}
+ (instancetype)_apxGuideOfKind:(ApxGuideKind)kind owner:(UIView *)owner;
@end

@interface NSLayoutAnchor () {
 @public
  __weak id _item;
  NSLayoutAttribute _attribute;
  NSLayoutAnchor *_minus;  // anchorWithOffsetToAnchor: this anchor's position minus that one's
}
+ (instancetype)_apxAnchorWithItem:(id)item attribute:(NSLayoutAttribute)attribute;
@end

@interface NSLayoutConstraint () {
 @public
  __weak id _first, _second;
  __unsafe_unretained id _rawFirst, _rawSecond;  // valid while installed
  __unsafe_unretained UIView *_installedOn;
  NSLayoutAttribute _attribute1, _attribute2;
  NSLayoutRelation _relation;
  double _multiplier, _constant;
  UILayoutPriority _priority;
  BOOL _guide1, _guide2;      // the item is a layout guide
  BOOL _content1, _content2;  // a scroll view, seen from inside: its edges are those of its content
  BOOL _selfOnly;             // about the view it is installed on and nothing else: solved where that view is placed
  BOOL _reported;
  unsigned long _sequence;
  NSArray<ApxLayoutState *> *_crossed;
  NSLayoutAnchor *_minus1, *_minus2;
}
- (void)_apxInstallOn:(UIView *)common;
- (UIView *)_apxCommon;
@end

@interface UIView (ApxLayoutInternal)
// Views whose height depends on the width they get (multi-line labels, unscrollable text views) answer YES, and the
// size for a width; their intrinsicContentSize is the size without a width limit.
- (BOOL)_apxSizeDependsOnWidth;
- (CGSize)_apxSizeForWidth:(CGFloat)width;
// Distances of the first baseline from the top and of the last one from the bottom.
- (CGFloat)_apxFirstBaseline;
- (CGFloat)_apxLastBaseline;
// Where the text goes when the view is higher than its intrinsic height, for which the two above are: 0 at the top,
// 0.5 in the middle, 1 at the bottom. Negative: they are for any height.
- (CGFloat)_apxTextPlace;
// The place of a view in its superview that the constraints give it, for tests and the controls: null when not placed.
- (void)_apxInvalidatePlacement;  // solve again the engine that places this view
@end

ApxLayoutState *apx_state(UIView *view);        // created when missing
UIView *apx_content_host(UIView *view);         // the host whose engine places view's subviews
void apx_invalidate_content(UIView *view);      // solve again what places view's subviews
void apx_invalidate_place(UIView *view);        // solve again what places view
double apx_pixel(double points);                // rounded to the screen's pixels
// The active constraints between a view's hierarchy and what lies around it: they end when it leaves its superview.
NSArray<NSLayoutConstraint *> *apx_layout_reaching_into(UIView *view);
void apx_keyboard_guide_changed(void);
CGFloat apx_keyboard_overlap(UIView *view);     // how much of the view's bottom the keyboard covers (vc/ or controls/)
// About the engine's solution: a view's or a guide's place and size, or one of its attributes.
BOOL apx_layout_ambiguous(id item, BOOL guide, NSLayoutAttribute attribute);
NSArray<NSLayoutConstraint *> *apx_layout_affecting(id item, BOOL guide, NSLayoutAttribute attribute, int axis);
int apx_layout_axis(NSLayoutAttribute attribute);
