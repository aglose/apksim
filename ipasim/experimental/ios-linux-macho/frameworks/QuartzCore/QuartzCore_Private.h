// Shared by QuartzCore's files and UIKit/core: the layer's storage, the commit cycle and the animation clock.
#ifndef QUARTZCORE_PRIVATE_H
#define QUARTZCORE_PRIVATE_H
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIGeometry.h>
#include "../CoreGraphics/CGPrivate.h"
#include "apx.h"

@class UIView, ApxAnimRecord, ApxLayerBefore, ApxTransaction, ApxClock;

// Plain values of a layer: copied in one assignment to its presentation copy.
typedef struct {
  CGRect bounds;
  CGPoint position, anchorPoint;
  CGFloat zPosition, anchorPointZ;
  CATransform3D transform, sublayerTransform;
  CGRect contentsRect, contentsCenter;
  CGFloat contentsScale, rasterizationScale;
  CGFloat cornerRadius, borderWidth, shadowRadius;
  CGSize shadowOffset;
  float opacity, shadowOpacity, minificationFilterBias;
  CACornerMask maskedCorners;
  CGFloat radii[4];  // with `ownRadii`, in place of the two: top left, top right, bottom left, bottom right
  CAEdgeAntialiasingMask edgeAntialiasingMask;
  // CAMediaTiming
  CFTimeInterval beginTime, duration, timeOffset, repeatDuration;
  float speed, repeatCount;
  unsigned hidden : 1, doubleSided : 1, geometryFlipped : 1, masksToBounds : 1, opaque : 1,
      needsDisplayOnBoundsChange : 1, drawsAsynchronously : 1, allowsEdgeAntialiasing : 1, allowsGroupOpacity : 1,
      shouldRasterize : 1, autoreverses : 1, hasTransform : 1, hasSublayerTransform : 1, ownRadii : 1;
} ApxLayerValues;

@interface CALayer () {
 @package
  ApxLayerValues _v;
  NSMutableArray<CALayer *> *_sublayers;
  __unsafe_unretained CALayer *_superlayer;  // the parent clears it when it goes away
  __weak id<CALayerDelegate> _delegate;
  __unsafe_unretained UIView *_view;  // the delegate when it is a view, which clears it when it goes away
  id _contents;
  CGColorRef _backgroundColor, _borderColor, _shadowColor;
  CGPathRef _shadowPath;
  CALayer *_mask;
  NSString *_contentsGravity, *_name, *_minificationFilter, *_magnificationFilter, *_cornerCurve, *_contentsFormat,
      *_fillMode;
  NSDictionary *_actions, *_style;
  NSArray *_filters, *_backgroundFilters;
  id _compositingFilter;
  NSMutableDictionary *_extra;  // keys CALayer has no property for, and @dynamic properties of subclasses
  NSMutableArray<ApxAnimRecord *> *_anims;
  __unsafe_unretained CALayer *_model;  // set on presentation copies only
  ApxLayerBefore *_before;         // how it was at the last commit, if it has changed since
  cairo_surface_t *_backing;       // what display drew; _contents wins
  cairo_surface_t *_shadowCache;   // A8, device pixels
  double _shadowKey[12];
  CGPathRef _shadowCachePath;      // the path it was made from, NULL for the outline of the bounds
  CGPoint _shadowOrigin;
  unsigned _layoutRun;  // the last run of the layout that came here, and how often it did
  unsigned char _layouts;
  BOOL _restless;   // it did not settle the last time
  BOOL _cut;        // its last run was ended
  unsigned char _cuts;  // since it is restless
  BOOL _committed;  // apart from the bits below, because the main thread sets it on another thread's layers too
  unsigned _needsLayout : 1, _subNeedsLayout : 1, _needsDisplay : 1, _subNeedsDisplay : 1, _inLayout : 1, _isMask : 1,
      _isRoot : 1, _delegateHasActions : 1, _ownActions : 1,
      _movesFirst : 1;  // setFrame: is between the position and the bounds
}
// Draws what a subclass shows in place of (or over) contents, in the layer's own coordinates.
- (void)_apxDrawContentInCairo:(cairo_t *)cr alpha:(double)alpha;
// YES when _apxDrawContentInCairo: draws something, so group opacity is needed with a background or a border.
- (BOOL)_apxHasOwnContent;
- (void)_apxGetRadii:(CGFloat *)radii;  // four, as in ApxLayerValues
- (void)_apxSetRadii:(const CGFloat *)radii;
// Everything _apxDrawContentInCairo: can reach: the bounds, or a shape's path with its line.
- (CGRect)_apxContentReach;
@end

@interface CAAnimation () {
 @package
  CFTimeInterval _beginTime, _duration, _timeOffset, _repeatDuration;
  float _speed, _repeatCount;
  BOOL _autoreverses, _removedOnCompletion;
  NSString *_fillMode;
  CAMediaTimingFunction *_timingFunction;
  id<CAAnimationDelegate> _delegate;
  CAFrameRateRange _frameRange;
  NSMutableDictionary *_extra;
  // UIKit's: called when the animation ends, before the delegate. Not archived.
  void (^_apxDone)(BOOL finished);
  ApxClock *_apxClock;      // a UIViewPropertyAnimator drives the time
  BOOL _apxTouchThrough;    // UIViewAnimationOptionAllowUserInteraction
  double _apxDelay;  // of a UIView animation: from the commit, like the start of those without one
}
@end

// Time of the animations of one UIViewPropertyAnimator.
@interface ApxClock : NSObject {
 @package
  double _time;     // position at _since, in seconds of the animation
  double _since;    // apx_now() when it was last set
  double _rate;     // 0 paused, 1 forwards, -1 backwards
  double _length;
  BOOL _done;
}
- (double)now;
@end

@interface ApxAnimRecord : NSObject {
 @package
  CAAnimation *_anim;
  NSString *_key;
  __weak CALayer *_layer;  // the layer ends its records when it goes away, perhaps on another thread
  double _added, _begin;  // the layer's time when it was added and when it begins (scaled); NAN until the commit
  double _scale;          // ApxAnimScale when it was added
  double _since;          // how long ago it ended, while a late frame puts several in order
  BOOL _started, _told, _over, _unmet;
  NSArray<ApxTransaction *> *_transactions;
}
@end

// A page that turns about an edge. When it comes, the new state is the page, else the one from before.
typedef struct {
  BOOL on, comes;
  CGRectEdge spine;  // where the page is held
  BOOL middle;       // the spine is in the middle, seen from that edge: the back of the page is the new state's other half
  double roll;       // how much of the back is seen at most, 0: all
} ApxCurl;
@interface CATransition () {
 @package
  id _apxFrom;       // CGImage taken before the change (UIView transitions), else what the last commit showed
  int _apxFlip;      // 0, or 1..4: flip from left, right, top, bottom
  ApxCurl _apxCurl;
  id _apxBack;       // CGImage for the back of a page that turns; without one its front shows through
}
@end

@interface CADisplayLink () {
 @package
  BOOL _apxFinite;  // the kit's own, which ends by itself: `settle` waits for it
}
@end

@interface CAMediaTimingFunction ()
- (double)_apxSolve:(double)x;
@end
@interface CASpringAnimation ()
- (double)_apxValueAt:(double)t;
@end

// ---- The commit cycle (CACommit.m) ----
// Something changed: a commit (layout, display, start of animations) runs at the end of this turn of the main loop.
void ApxCASetDirty(void);
// Between 1 and -1 on the main thread: what changes is a frame of something that goes on for ever, and `settle` does not wait for it.
void ApxCAEndless(int by);
// The picture changed without needing a commit (an animation frame).
void ApxCANeedsRender(void);
int ApxCANeedsRenderFlag(void);
void ApxCADidRender(void);
int ApxCALate(void);
void ApxCACommit(void);
void ApxCACommitPending(void);  // if a commit is due at the end of this turn: now
// Finite animations are running or about to.
int ApxCABusy(void);
// Root layers, bottom to top, whose trees are laid out and drawn; the hook prepares UIKit's layout before each pass.
extern NSArray<CALayer *> *(*ApxCARoots)(void);
extern void (*ApxCAPrepareLayout)(CALayer *root);
extern void (*ApxCADidCommit)(void);
// The steps of an update, for UIKit's update links: a frame begins, its display links are done, a commit begins, and is over.
enum { ApxPhaseFrame, ApxPhaseLinked, ApxPhaseCommit, ApxPhaseCommitted };
extern void (*ApxCAPhase)(int step);
void ApxCAUpdate(void);  // a commit at the end of this turn, though nothing has changed
// Draws the roots into a cairo context scaled to device pixels.
// Whether the renderer does all of them, see "Effects" there.
// An effect that somebody else computes: a shader of SwiftUI's (Metal). `pixels` are premultiplied, 0xAARRGGBB; `matrix` takes the layer's
// coordinates to those of the picture.
@protocol ApxPictureFilter
- (void)_apxFilter:(uint32_t *)pixels width:(int)width height:(int)height row:(size_t)row matrix:(CGAffineTransform)matrix bounds:(CGRect)bounds;
- (CGSize)_apxReach;  // how far out of the layer it may draw
@end
BOOL ApxCAKnowsFilters(NSArray *filters);
BOOL ApxCAKnowsCompositing(id filter);
void ApxCARenderRoots(cairo_t *cr, double scale);
// Paints a picture through `m`, which leads from its pixels to those of `to`; both premultiplied ARGB. `color` (RGBA,
// not premultiplied) multiplies it, NULL leaves it; `add` adds the light instead of covering.
void ApxCAPaintThrough(cairo_surface_t *from, cairo_surface_t *to, CATransform3D m, const double *color, BOOL add);
// Draws one layer's tree in its own coordinates (bounds origin at bounds.origin).
void ApxCARenderLayer(CALayer *layer, cairo_t *cr, BOOL presentation, BOOL snapshot);
void ApxCARenderInContext(CALayer *layer, cairo_t *cr);
// The same as it is at `time` of a film that is put together: what is animated begins at its beginTime, not when the layer comes on the screen.
void ApxCARenderFilmLayer(CALayer *layer, cairo_t *cr, double time);
extern _Thread_local BOOL ApxDrawingFilm;
// A picture of the layer's bounds as it was last shown, +1.
CGImageRef ApxCASnapshot(CALayer *layer, CGRect rect, double scale, BOOL presentation) CF_RETURNS_RETAINED;
// What a transition starts from, +1: the same, but with the layer's opacity, and empty when it is hidden.
CGImageRef ApxCAStateOf(CALayer *layer) CF_RETURNS_RETAINED;
void ApxCALayoutTree(CALayer *layer);
void ApxCADisplayTree(CALayer *layer);
void ApxCAFrameNow(void);  // steps display links and animations to apx_now()
// How many animations and emitters of other threads are not in the main thread's lists yet. The main thread must not go
// up from a layer that another one owns, which may be letting the layers above it go. So while there are any, a commit
// goes down from the roots, and what it meets there is the main thread's from then on.
extern int ApxCAUnmet;
void ApxCACountUnmet(int by);
@interface CALayer (ApxMet)
- (void)_apxMet;  // called for every layer that such a commit goes through
@end

// ---- Animations (CALayer+Animations.m) ----
extern double ApxAnimScale;  // 0 = instantly
double ApxLayerTime(CALayer *layer, double t);  // from CACurrentMediaTime to the layer's time
void ApxAnimationsCommit(double now);  // begins what was added since the last commit
void ApxAnimationsStep(double now);    // starts and ends: delegates and completions
int ApxAnimationsState(void);          // 0 none, 1 endless ones only, 2 finite ones
CALayer *ApxLayerForRender(CALayer *layer, double now);  // the layer itself when nothing animates it
void ApxLayerEndAll(CALayer *layer);
// The transition running on the layer and how far it is, or nil.
CATransition *ApxLayerTransition(CALayer *layer, double now, double *progress);
id ApxInterpolate(id from, id to, double p);
id ApxCurveThrough(id a, id b, id c, id d, double p);
id ApxValueAdd(id a, id b);
id ApxValueSubtract(id a, id b);
BOOL ApxValueIsFinite(id value);  // YES for what has no numbers too
CFTimeInterval ApxSpringSettling(double mass, double stiffness, double damping, double velocity);

// ---- Particles (CAEmitterLayer.m) ----
int ApxFilmsState(unsigned render);     // of AVFoundation's layers: 1 while one plays, 2 when it has a new picture. Both are without an end. render: how often the screen was drawn
BOOL ApxFilmsLate(void);     // what was drawn last does not have the pictures of now
BOOL ApxFilmsWork(void);     // one that stands still waits for its picture
int ApxEmittersState(void);  // as ApxAnimationsState: 1 while one goes on emitting, 2 while the last particles fade

// ---- Transactions (CATransaction.m) ----
@interface ApxTransaction : NSObject {
 @package
  NSMutableDictionary *_values;
  int _animations;
  BOOL _committed, _implicit;
}
@end
NSArray<ApxTransaction *> *ApxTransactionsOpen(void);  // those with a completion block to tell about an animation
void ApxTransactionAnimationEnded(NSArray<ApxTransaction *> *list);
void ApxTransactionFlushImplicit(void);

// ---- Layer internals (CALayer.m) ----
BOOL ApxLayerHasDrawing(CALayer *layer);
CGAffineTransform ApxLayerToParent(
    CALayer *l);  // includes position, anchor, transform and the parent's sublayerTransform
// YES when that is no affine map, as with m34 and a turn out of the plane: then *m has it, without what concerns z.
BOOL ApxLayerPerspective(CALayer *l, CATransform3D *m);
CATransform3D ApxLayerDeepToParent(CALayer *l);  // with what z does
CGRect ApxLayerRectToParent(CALayer *l, CGRect r);
NSArray<CALayer *> *ApxLayerSorted(CALayer *layer);
void ApxLayersCommitted(void);
CALayer *ApxLayerRoot(CALayer *layer);
// Around a change of a property: the first finds the action, which starts from the old value, the second runs it.
id<CAAction> ApxLayerWillChange(CALayer *layer, NSString *key);  // of what one of Apple's subclasses adds
id<CAAction> ApxLayerWillChangeExtra(CALayer *layer, NSString *key);  // of a value in _extra
void ApxLayerDidChange(CALayer *layer, NSString *key, id<CAAction> action);
// In a window since the last commit or longer.
BOOL ApxLayerIsShown(CALayer *layer);

// ---- The last commit's layers (CALayer+Before.m) ----
// Before any change of a layer that shows; the others for its sublayers, for _extra and for a subclass's variables.
void ApxLayerRemember(CALayer *layer);
void ApxLayerRememberTree(CALayer *layer);
void ApxLayerRememberExtra(CALayer *layer);
void ApxLayerRememberKind(CALayer *layer);
void ApxLayersForget(void);  // at the commit
// What the layer showed at the last commit, in its bounds of then. NULL when it was in no window.
CGImageRef ApxLayerPictureBefore(CALayer *layer) CF_RETURNS_RETAINED;
extern BOOL ApxDrawingBefore;  // that is being drawn: animations added since the commit do not count

// ---- KVC (CALayer+KVC.m) ----
id ApxLayerValue(CALayer *layer, NSString *keyPath);  // fast path of -valueForKeyPath:
id ApxLayerValueToAnimate(CALayer *layer, NSString *path);  // the same, and a clear colour for none
void ApxLayerSetPresentationValue(CALayer *layer, NSString *keyPath, id value);

// ---- Implemented by UIKit/core (UIView.m, UIScreen.m) ----
void ApxScreenSize(int *width, int *height, double *scale);
@protocol ApxLayerView
- (BOOL)_apxDrawsLayer;  // drawRect: or a layer delegate drawing method is implemented by the class
@end
extern BOOL ApxViewAnimationActive;  // inside an animation block
void ApxViewLayerGeometryChanged(id view, CALayer *layer, CGRect oldBounds, BOOL boundsChanged);  // any layer a view is the delegate of
void ApxViewLayerRounded(id view, CALayer *layer);  // the same, with another cornerRadius or other maskedCorners
#endif
