// What the files of UIKit/core share. Other parts of the kit use UIKit/layout/UIKitBridge_Private.h.
#ifndef UIKITCORE_PRIVATE_H
#define UIKITCORE_PRIVATE_H
#import <UIKit/UIKit.h>
#import "Resources_Private.h"
#import <UIKit/UIGestureRecognizerSubclass.h>
#include "../../QuartzCore/QuartzCore_Private.h"
#include "../layout/UIKitBridge_Private.h"

// ---- UIView (UIView.m) ----
@interface UIView () {
 @package
  CALayer *_layer;
  NSMutableArray<UIView *> *_subviews;
  __unsafe_unretained UIView *_superview;
  __unsafe_unretained UIWindow *_window;
  NSUInteger _askedForFirst;  // becomeFirstResponder came while it was in no window: how many had asked by then
  UIColor *_backgroundColor, *_tintColor;
  NSMutableArray<UIGestureRecognizer *> *_gestureRecognizers;
  NSMutableDictionary *_rare;  // what few views have: masks, interactions, trait handlers...
  UIEdgeInsets _safeArea;
  UIEdgeInsets _margins;
  NSInteger _tag;
  UIViewContentMode _contentMode;
  UIViewAutoresizing _autoresizing;
  UIUserInterfaceStyle _overrideStyle, _shownStyle;
  UITraitCollection *_told;  // the traits it was made with, or was last told of
  UIViewTintAdjustmentMode _tintMode;
  UISemanticContentAttribute _semantic;
  char _direction;  // 0, or 1 + the layout direction that it and what is in it has (ApxViewSetDirection)
  BOOL _elevated;  // it and what is in it lies above the screen: a sheet, a popover (ApxViewElevate)
  id _apxLayoutState;
  __unsafe_unretained UIViewController *_controller;
  unsigned _interaction : 1, _multiTouch : 1, _exclusive : 1, _resizesSubviews : 1, _clearsContext : 1,
      _preservesMargins : 1, _ignoreSafeAreaInMargins : 1, _marginsSet : 1, _marginsAreDirectional : 1, _tintSeen : 1,
      _safeAreaPasses : 1;
  uint16_t _traitMask[3];  // automatic trait tracking: 0=layout, 1=constraints, 2=draw
}
- (void)_apxStart;  // before a frame or a nib says anything; both ways of making a view call it
- (void)_apxSetWindow:(UIWindow *)window;
- (void)_apxTraitsChanged:(UITraitCollection *)previous;
- (void)_apxCatchUpWithTraits;  // of a window: with its scene's, and what happened while it was away
- (void)_apxTintChanged;
- (void)_apxSafeAreaFromParent;
- (UIEdgeInsets)_apxInheritedSafeArea;
@end
BOOL ApxViewClassDraws(Class c);
UIView *ApxViewOfLayer(CALayer *layer);
void ApxCornersApply(UIView *view);                // UICornerConfiguration.m: its radii for its size and place
void ApxCornersMoved(UIView *view, BOOL resized);  // the same for what is in it too, also after it scrolled or went to another view
void ApxCornersOfLayer(UIView *view);              // its layer's cornerRadius is another
void ApxAutoresize(UIView *view, CGSize before, CGSize after);  // its superview changed from one size to the other

// ---- Animations (UIView+Animation.m) ----
typedef struct { double damping, velocity, mass, stiffness, c; BOOL on; } ApxSpring;  // mass > 0: explicit parameters
@class ApxKeyPath;
@interface ApxAnimState : NSObject {
 @package
  double _duration, _delay, _repeatCount;
  UIViewAnimationOptions _options;
  CAMediaTimingFunction *_curve;
  ApxSpring _spring;
  BOOL _autoreverses, _enabled, _allFinished, _closed;
  int _pending;
  void (^_completion)(BOOL);
  // beginAnimations:context:
  NSString *_name;
  void *_context;
  __weak id _delegate;
  SEL _willStart, _didStop;
  // Keyframe animations: the whole, and where the current keyframe is in it.
  BOOL _keyframes;
  double _frameStart, _frameLength;
  NSMutableSet *_touched;
  NSMutableDictionary<NSString *, ApxKeyPath *> *_paths;  // cubic and paced ones: a change is one animation through all keyframes
  // UIViewPropertyAnimator
  ApxClock *_clock;
  NSMutableArray *_changes;  // ApxChange
}
@end
@interface ApxChange : NSObject {
 @package
  CALayer *_layer;
  NSString *_key, *_animKey;
  id _from, _to;
}
@end
ApxAnimState *ApxAnimCurrent(void);
void ApxAnimPush(ApxAnimState *s);
void ApxAnimPop(void);  // completes at once (next turn) when nothing was animated
CAAnimation *ApxAnimTimed(ApxAnimState *s, CABasicAnimation *a, CALayer *layer);
// A page that turns: the view goes from the picture to what it has now.
CGImageRef ApxViewPicture(UIView *view) CF_RETURNS_RETAINED;
void ApxViewCurl(UIView *view, id from, ApxCurl curl, id back, double start, double end, double duration, CAMediaTimingFunction *timing,
                 void (^done)(BOOL));

// ---- Traits and screen ----
UITraitCollection *ApxMainTraits(void);
void ApxTraitsUpdate(void (^change)(void));  // appearance, size, text size: tells every window
UIEdgeInsets ApxScreenSafeArea(void);
extern UIInterfaceOrientation ApxOrientation;
UIInterfaceOrientationMask ApxInfoOrientations(BOOL pad);  // what the app's Info.plist allows
int ApxScreenSetSize(const char *spec);  // a device's name or WxH[@SCALE] in pixels; 0 when it is neither
void ApxScreenRotate(UIInterfaceOrientation to);
void ApxDeviceHeld(UIInterfaceOrientation how);  // the user turned it: it stays so over a `restart`
extern UIInterfaceOrientation ApxDeviceTurned;  // how the device is held, which the interface follows when it may
BOOL ApxOrientationLocked(void);  // the controller on top wants it to stay as it is
BOOL ApxOrientationAllowed(UIInterfaceOrientation to);  // by the app and the controller on top
void ApxFollowDevice(void);  // turns the interface as the device is held, or to what is allowed now
void ApxFollowTop(void);     // another controller fills the screen: the interface turns if that one needs it, and back after it
int ApxScreenResize(const char *spec);  // the same for a running app
// UIKit/vc: tells the windows' controllers, while the screen is still the old one. Call the result after the change.
void (^apx_vc_screen_will_change(CGSize size, UITraitCollection *traits, UIInterfaceOrientation to))(void);
const char *ApxScreenDeviceName(void);
const char *ApxTextSizeName(void);  // of the user's text size, as `simctl ui` calls it
BOOL ApxSetFontScale(double scale);
BOOL ApxSetTextSize(const char *name);
UITraitCollection *ApxTraitsWithStyle(UIUserInterfaceStyle style);
UITraitCollection *ApxTraitsOfView(UIView *view);
UITraitCollection *ApxTraitsAround(UIView *view);  // of its controller: without what the view sets for itself and what is in it
extern BOOL ApxStylesVary;  // a view or a controller had a style of its own in this run
void ApxTraitsReadCollection(UITraitCollection *traits);
void ApxTraitDidReadBit(UITraitCollection *traits, int bit);
void ApxTraitDidReadIdentifier(UITraitCollection *traits, NSString *identifier);
// SwiftUI's environment says where lines begin for a part of the screen: the trait of this view and of what is in it.
void ApxViewSetDirection(UIView *view, UITraitEnvironmentLayoutDirection direction);
void ApxViewElevate(UIView *view);  // before it has a window
// A view that SwiftUI puts around another one for a modifier, where a phone may have none. What is in it can reach out of it, under the
// bars: its safe area is worked out as if this view were not there.
void ApxViewPassSafeArea(UIView *view);
// Makes t the current one until what this returns is put back: nil for the app's own, which may change meanwhile.
UITraitCollection *ApxSwapTraits(UITraitCollection *t);

// ---- View controllers (UIKit/vc/UIViewController.m) ----
@interface UIViewController ()
- (void)_apxSetExtensionContext:(NSExtensionContext *)context;  // of the root controller of an app extension
@end

// ---- Windows and the application (UIWindow.m, UIApplication.m) ----
@interface UIWindow () {
 @package
  UIViewController *_rootController;
  __weak UIWindowScene *_scene;
  UIWindowLevel _level;
  __weak UIResponder *_firstResponder;
  NSUndoManager *_undo;
  NSUInteger _order;  // among windows of one level
  BOOL _screenSized, _handingOver;
}
- (void)_apxScreenChanged;
- (BOOL)_apxIsSystem;  // an alert or banner of the system, which the app's lists of windows leave out
@end
NSArray<UIWindow *> *apx_app_windows(void);
extern NSMutableArray<UIWindow *> *ApxWindows;  // visible ones, bottom to top
extern __weak UIWindow *ApxKeyWindow;
UIResponder *ApxFirstResponder(void);
BOOL ApxGoTogether(UIGestureRecognizer *a, UIGestureRecognizer *b);  // what their delegates say
BOOL ApxFocusKey(UIKeyboardHIDUsage code, UIKeyModifierFlags flags, UIResponder *first);  // UIFocusSystem.m: YES when the focus used it
char *ApxPencilCommand(int argc, char **argv);  // UIPencilInteraction.m
char *ApxHingeCommand(int argc, char **argv);
UIHingeStatus ApxHingeStatus(void);  // unknown: there is no hinge
void ApxHingeMoved(void);            // UIArrangementViewController.m
char *ApxDictateCommand(const char *text);  // InputSuggestions.m
char *ApxSuggestCommand(int argc, char **argv, const char *text);
char *ApxBandCommand(int argc, char **argv);    // UIBandSelectionInteraction.m
UIWindow *ApxMainWindow(void);  // the key window, else the topmost ordinary one
void ApxAppBackground(void);
void ApxAppForeground(void);
void ApxAppResignActive(void);
void ApxAppWillTerminate(void);
int ApxAppOpenURL(NSURL *url, BOOL inApp);
UIApplicationState ApxAppState(void);
// The window for a storyboard: the one that the delegate's getter makes, for a delegate that wants one of a class of its own, else a new one.
UIWindow *ApxDelegateWindow(id delegate, UIWindowScene *scene);
void ApxKeep(id object);  // for as long as the process runs
// Scenes (UIScene.m). An app without a scene manifest has one all the same, without a delegate.
extern UIWindowScene *ApxScene;
void ApxSceneImplicit(void);
void ApxSceneConnect(NSDictionary *manifest, NSURL *url, NSUserActivity *activity);
BOOL ApxSceneHasDelegate(void);  // the app uses the scene life cycle
BOOL ApxSceneStep(NSNotificationName step);  // tells the delegate and posts; NO when the application is to be told
int ApxSceneOpen(NSURL *url, NSUserActivity *activity, NSString *source);
void ApxSceneDisconnect(void);
void ApxSceneGeometryChanged(void);  // tells the scene's delegate, if it did change
void ApxSceneChanged(UIInterfaceOrientation orientation, UITraitCollection *traits);  // what they were before
BOOL ApxSceneShows(UIWindow *window);  // gives a window its scene; NO for one that belongs to none
void ApxUIRegister(void);

// ---- Touches (UITouch.m, UIGestureRecognizer.m) ----
typedef struct { int id; UITouchPhase phase; CGPoint at; } ApxFinger;  // screen points
// Everything that changed at one moment. Runs the whole path: hit test, recognizers, views.
void ApxTouchesSend(const ApxFinger *fingers, int count);
int ApxTouchesDown(void);  // fingers on the screen
void ApxTouchesReset(void);
void ApxWindowDeliver(UIWindow *window, UIEvent *event);  // -[UIWindow sendEvent:]
// A press whose recognizers wait (double tap), a delayed touch: things `settle` waits for.
int ApxGesturesPending(void);

// The clock of touches. While a scripted gesture runs it moves by the script's steps, so that a slow machine does not
// turn a tap into a long press or a flick into a drag; otherwise it runs with apx_now().
double ApxTouchNow(void);
void ApxTouchScript(double advance);  // one step further, running what became due; < 0 ends the script
typedef struct ApxTouchTimer ApxTouchTimer;
ApxTouchTimer *ApxTouchTimerStart(double delay, void (^fire)(void));
void ApxTouchTimerStop(ApxTouchTimer **timer);  // and sets it to NULL

@interface UITouch () {
 @package
  int _finger;
  CGPoint _at, _before, _downAt;  // screen points
  double _time, _downTime;
  UITouchPhase _phase;
  NSUInteger _taps;
  UIWindow *_window;
  UIView *_view;
  NSMutableArray<UIGestureRecognizer *> *_recognizers;
  // What the view has not been told yet (phases), and whether it is still told anything.
  NSMutableArray<NSNumber *> *_queue;
  BOOL _viewDone, _beganSent, _over;
  double _delayUntil;  // delaysContentTouches of a scroll view around the view
  ApxTouchTimer *_delayTimer;
}
@end
@interface UIEvent () {
 @package
  NSMutableSet<UITouch *> *_touches;
  double _time;
  UIEventType _type;
  UIEventSubtype _subtype;
}
@end
@interface UIPress () {
 @package
  double _time;
  UIPressPhase _phase;
  UIPressType _type;
  UIWindow *_window;
  id _responder;
  UIKey *_key;
}
@end
@interface UIPressesEvent () {
 @package
  NSSet<UIPress *> *_presses;
  BOOL _taken;  // SwiftUI's onKeyPress handled it: a field does not type it too
}
@end
@interface UIGestureRecognizer () {
 @package
  __unsafe_unretained UIView *_view;
  __weak id<UIGestureRecognizerDelegate> _delegate;
  UIGestureRecognizerState _state, _wanted;  // _wanted: recognised, but waiting for others to fail
  NSMutableArray *_targets;
  NSMutableArray<UITouch *> *_touches;       // on the screen now
  NSMutableArray<UITouch *> *_seen;          // since the last reset
  CGPoint _lastAt;                           // centre of the touches, screen points
  NSHashTable<UIGestureRecognizer *> *_waitsFor;  // requireGestureRecognizerToFail:
  UIGestureRecognizerState _told;  // the last one that observers heard of
  BOOL _enabled, _cancels, _delaysBegan, _delaysEnded, _exclusive, _asked, _recognised;
  NSArray<NSNumber *> *_types, *_pressTypes;
  NSString *_name;
}
// No touch is down but it may still recognise: a double tap between its taps.
- (BOOL)_apxBetweenTouches;
- (void)_apxTellState:(UIGestureRecognizerState)state;  // sets it, and those who observe it hear of it
- (void)_apxFire;  // the actions, with the state as it is
@end
void ApxGestureSetState(UIGestureRecognizer *g, UIGestureRecognizerState state);
CGPoint ApxTouchesCentre(NSArray<UITouch *> *touches);  // screen points
CGPoint ApxFromScreen(CGPoint p, UIView *view);
void ApxGesturesProcess(void);  // after a timer changed a recognizer
void ApxGestureForget(UIGestureRecognizer *g);  // it was removed or disabled
UIScrollView *ApxScrollViewAround(UIView *view);  // nearest ancestor that is one
// A key of a hardware keyboard, by the control channel's names. -1: no such key, 0: nobody wanted it.
int ApxKeyPress(const char *name, UIKeyModifierFlags flags);

// ---- Scroll views (UIScrollView.m) ----
@interface UIScrollView (ApxCore)
- (void)_apxWheel:(CGPoint)delta;
- (BOOL)_apxRevealRect:(CGRect)rect;  // jumps so that rect (own coordinates) is visible; YES when it moved
- (UIEdgeInsets)_apxSafeAreaLeftForContent;
// Where a flick ends, before the delegate is asked: for collection views, whose layouts have a say. Velocity per ms.
- (CGPoint)_apxTargetOffset:(CGPoint)target velocity:(CGPoint)velocity;
// The content grew or moved while the view may be on its way: scrolls by that much, and a drag or a flick goes on from
// there, to the edges of the content as it is now.
- (void)_apxFollow:(CGPoint)by;
- (void)_apxSetOffset:(CGPoint)offset;  // the runner moves it, and not the app
@end

// ---- Accessibility and nodes ----
NSArray *ApxAccessibilityElementsOf(id container);  // nil when it has none of its own
void ApxAccessibilityFocus(id element);              // VoiceOver's cursor; nil: nowhere
BOOL ApxAccessibilityIsFocused(id element);
void ApxAccessibilityScreenIsAnother(void);  // a controller came or went
void ApxAccessibilityMoved(UIAccessibilityNotifications notification, id argument);  // the app says that the screen or the layout is another
void ApxVoiceOver(BOOL on);
@interface UIScreenshotService ()
- (instancetype)_apxInitWithScene:(UIWindowScene *)scene __attribute__((objc_method_family(init)));
@end
char *ApxScreenshotCommand(NSString *file);  // file: where the app's PDF goes, or nil
// Where the drag from the place with one name to that with the other begins and ends, in points of the screen; or what is wrong.
char *ApxVoiceOverDrag(NSString *text, CGPoint *from, CGPoint *to);
char *ApxVoiceOverCommand(int argc, char **argv, NSString *text, CGPoint *tap);  // NULL: tap there, in points of the screen
BOOL ApxReveal(UIView *view, CGRect rect);          // scrolls all around the view until it shows
char *ApxControlCommand(const char *raw, int argc, char **argv);
char *ApxNodes(int tree, int all, int ids);
BOOL ApxViewShows(UIView *view);  // not hidden, and not transparent
char *ApxXCUICommand(const char *raw, int argc, char **argv);  // UITestTree.m
void ApxGestureTap(CGPoint at, int taps, int fingers, double hold);  // Control.m; points of the screen, seconds
void ApxGestureDrag(CGPoint from, CGPoint to, double press, double seconds, double hold);
void ApxGestureTwist(CGPoint at, double radians, double seconds);
char *ApxViewTree(void);
BOOL ApxSaysNothingYet(void);  // `nodes` is empty, and the app draws its own screen: such engines make their words when they are first asked
BOOL ApxFindText(NSString *text, CGPoint *at);  // device pixels to tap; scrolls it into view
#endif
