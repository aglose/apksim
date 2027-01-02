// The part of UIKit that native/ios/uikitmac/shim_input.m and shim_tree.m use, small enough to run on Linux with
// GNUstep Base. It behaves as UIKit does where a check depends on it: hit testing back to front, a delegate that
// -insertText: and -deleteBackward do not ask, controls that fire on a touch lifted inside them.
// GCC's runtime has a fragile ABI: every property needs its instance variable declared.
#ifndef APKSIM_MINI_UIKIT_H
#define APKSIM_MINI_UIKIT_H

#import <Foundation/Foundation.h>
#include <pthread.h>
#include <stdbool.h>
#include <stdint.h>

// Clang's literals (@YES) need these, not GCC's casts.
#undef YES
#undef NO
#define YES __objc_yes
#define NO __objc_no

typedef NSPoint CGPoint;
typedef NSSize CGSize;
typedef NSRect CGRect;
#define CGPointMake NSMakePoint
#define CGSizeMake NSMakeSize
#define CGRectMake NSMakeRect
#define CGPointZero NSZeroPoint
#define CGRectZero NSZeroRect
#define CGRectIsEmpty NSIsEmptyRect
#define CGRectIntersectsRect NSIntersectsRect
#define CGRectGetMidX NSMidX
#define CGRectGetMidY NSMidY
static inline bool CGRectIsNull(CGRect r) { return NSIsEmptyRect(r); }
static inline CGRect CGRectIntersection(CGRect a, CGRect b) { return NSIntersectionRect(a, b); }
static inline bool CGRectContainsPoint(CGRect r, CGPoint p) {
  return p.x >= NSMinX(r) && p.x < NSMaxX(r) && p.y >= NSMinY(r) && p.y < NSMaxY(r);
}

// ---- dispatch and locks, on one thread ----
typedef void (^dispatch_block_t)(void);
typedef void *dispatch_queue_t;
typedef long dispatch_once_t;
#define DISPATCH_QUEUE_SERIAL NULL
static inline dispatch_queue_t dispatch_get_main_queue(void) { return NULL; }
static inline dispatch_queue_t dispatch_queue_create(const char *l, void *a) { (void)l; (void)a; return NULL; }
static inline void dispatch_sync(dispatch_queue_t q, dispatch_block_t b) { (void)q; b(); }
static inline void dispatch_once(dispatch_once_t *o, dispatch_block_t b) { if (!*o) { *o = 1; b(); } }

// ---- UIKit ----
@class UIView, UIWindow, UIViewController, UIWindowScene, UITouch, UIGestureRecognizer, UITextField, UITextView;
typedef struct { CGFloat top, left, bottom, right; } UIEdgeInsets;
typedef uint64_t UIAccessibilityTraits;
enum : uint64_t {
  UIAccessibilityTraitNone = 0, UIAccessibilityTraitButton = 1, UIAccessibilityTraitLink = 2,
  UIAccessibilityTraitImage = 4, UIAccessibilityTraitStaticText = 64, UIAccessibilityTraitNotEnabled = 256,
  UIAccessibilityTraitSearchField = 1024, UIAccessibilityTraitAdjustable = 4096, UIAccessibilityTraitHeader = 65536,
};
typedef NS_ENUM(NSInteger, UITouchPhase) {
  UITouchPhaseBegan, UITouchPhaseMoved, UITouchPhaseStationary, UITouchPhaseEnded, UITouchPhaseCancelled
};
typedef NS_ENUM(NSInteger, UIGestureRecognizerState) {
  UIGestureRecognizerStatePossible, UIGestureRecognizerStateBegan, UIGestureRecognizerStateChanged,
  UIGestureRecognizerStateEnded, UIGestureRecognizerStateCancelled, UIGestureRecognizerStateFailed
};
enum {
  UIControlEventTouchUpInside = 1 << 6, UIControlEventValueChanged = 1 << 12,
  UIControlEventPrimaryActionTriggered = 1 << 13, UIControlEventEditingDidEndOnExit = 1 << 19
};
enum { UITableViewScrollPositionNone = 0, UICollectionViewScrollPositionNone = 0 };
#define UIAccessibilityVoiceOverStatusDidChangeNotification @"UIAccessibilityVoiceOverStatusDidChangeNotification"

@interface NSObject (MiniAccessibility)
@property (readonly) NSArray *accessibilityElements;
- (NSString *)accessibilityLabel;
- (NSString *)accessibilityValue;
- (NSString *)accessibilityHint;
- (UIAccessibilityTraits)accessibilityTraits;
- (CGRect)accessibilityFrame;
- (NSInteger)accessibilityElementCount;
- (id)accessibilityElementAtIndex:(NSInteger)index;
- (BOOL)accessibilityActivate;
@end

// An element of accessibilityElements (or of another element's): counts its activations.
@interface UIAccessibilityElement : NSObject {
  NSString *label, *value, *identifier;
  UIAccessibilityTraits traits;
  CGRect accessibilityFrameInContainerSpace;
  NSArray *children;
  int activations;
}
@property (retain) NSString *label, *value, *identifier;
@property UIAccessibilityTraits traits;
@property CGRect accessibilityFrameInContainerSpace;
@property (retain) NSArray *children;
@property int activations;
@end

// Named as SwiftUI's own are, which is how the shim tells them.
@interface MiniSwiftUIAccessibilityNode : UIAccessibilityElement
@end

@interface UIResponder : NSObject
- (UIResponder *)nextResponder;
- (BOOL)isFirstResponder;
- (BOOL)becomeFirstResponder;
- (BOOL)resignFirstResponder;
- (void)selectAll:(id)sender;
- (void)copy:(id)sender;
- (void)paste:(id)sender;
- (void)cut:(id)sender;
@end

@interface UIEvent : NSObject {
 @public
  NSMutableArray<UITouch *> *touches;
}
- (void)_clearTouches;
- (void)_addTouch:(UITouch *)t forDelayedDelivery:(BOOL)d;
@end

@interface UITouch : NSObject {
  UIWindow *window;
  UIView *view;
  UITouchPhase phase;
  NSTimeInterval timestamp;
  NSUInteger tapCount;
  CGPoint location;
}
@property (retain) UIWindow *window;
@property (retain) UIView *view;
@property UITouchPhase phase;
@property NSTimeInterval timestamp;
@property NSUInteger tapCount;
@property (readonly) CGPoint location;
@end

@interface UITraitCollection : NSObject
@property (readonly) CGFloat displayScale;
@end

@interface UIView : UIResponder {
  NSMutableArray<UIView *> *_subs;
  CGRect frame, bounds;
  BOOL hidden, userInteractionEnabled, clipsToBounds, isAccessibilityElement;
  CGFloat alpha, contentScaleFactor;
  UIView *superview;
  NSArray<UIGestureRecognizer *> *gestureRecognizers;
  NSString *accessibilityLabel, *accessibilityValue, *accessibilityHint, *accessibilityIdentifier;
  UIAccessibilityTraits accessibilityTraits;
  NSArray *elements;
  UIViewController *controller;
}
@property CGRect frame, bounds;
@property (getter=isHidden) BOOL hidden;
@property CGFloat alpha, contentScaleFactor;
@property BOOL userInteractionEnabled, clipsToBounds, isAccessibilityElement;
@property (assign) UIView *superview;
@property (readonly) NSArray<UIView *> *subviews;
@property (retain) NSArray<UIGestureRecognizer *> *gestureRecognizers;
@property (retain) NSString *accessibilityLabel, *accessibilityValue, *accessibilityHint, *accessibilityIdentifier;
@property UIAccessibilityTraits accessibilityTraits;
@property (retain) NSArray *elements;
@property (assign) UIViewController *controller;
@property (readonly) UIWindow *window;
@property (readonly) UITraitCollection *traitCollection;
- (instancetype)initWithFrame:(CGRect)frame;
- (void)addSubview:(UIView *)v;
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e;
- (CGPoint)convertPoint:(CGPoint)p toView:(UIView *)v;
- (CGRect)convertRect:(CGRect)r fromView:(UIView *)v;
- (CGRect)convertRect:(CGRect)r fromCoordinateSpace:(id)space;
@end

@interface UIScreen : NSObject
@property (readonly) id coordinateSpace;
@end

@interface UIWindow : UIView {
  CGFloat windowLevel;
  BOOL keyWindow;
  UIViewController *rootViewController;
  UIWindowScene *windowScene;
  UIScreen *screen;
}
@property CGFloat windowLevel;
@property (getter=isKeyWindow) BOOL keyWindow;
@property (retain) UIViewController *rootViewController;
@property (assign) UIWindowScene *windowScene;
@property (retain) UIScreen *screen;
@end

@interface UIViewController : UIResponder {
  UIView *view;
  UIViewController *parentViewController;
}
@property (retain) UIView *view;
@property (readonly) UIView *viewIfLoaded;
@property (assign) UIViewController *parentViewController;
@end

@interface UIControl : UIView {
  BOOL enabled;
  int taps;
  NSUInteger events;
}
@property (getter=isEnabled) BOOL enabled;
@property int taps;           // Touch-up-insides received.
@property NSUInteger events;  // Every control event sent, or-ed together.
- (void)sendActionsForControlEvents:(NSUInteger)e;
@end

@interface UILabel : UIView {
  NSString *text;
}
@property (retain) NSString *text;
@end
@interface UIButton : UIControl {
  NSString *currentTitle;
}
@property (retain) NSString *currentTitle;
@property (readonly) UILabel *titleLabel;
@end
@interface UISwitch : UIControl {
  BOOL on;
}
@property (getter=isOn) BOOL on;
- (void)setOn:(BOOL)on animated:(BOOL)a;
@end
@interface UISlider : UIControl
@end
@interface UIImageView : UIView
@end
@interface UISegmentedControl : UIControl {
  NSInteger selectedSegmentIndex;
}
@property NSInteger selectedSegmentIndex;
@property (readonly) NSUInteger numberOfSegments;
- (NSString *)titleForSegmentAtIndex:(NSUInteger)i;
@end
@interface UINavigationItem : NSObject {
  NSString *title;
}
@property (retain) NSString *title;
@end
@interface UINavigationBar : UIView {
  UINavigationItem *topItem;
}
@property (retain) UINavigationItem *topItem;
@end
@interface UISearchBar : UIView {
  NSString *text, *placeholder;
}
@property (retain) NSString *text, *placeholder;
@end

@interface UIScrollView : UIView {
  BOOL scrollEnabled;
  CGPoint contentOffset;
  CGSize contentSize;
  UIEdgeInsets adjustedContentInset;
}
@property BOOL scrollEnabled;
@property CGPoint contentOffset;
@property CGSize contentSize;
@property UIEdgeInsets adjustedContentInset;
- (void)setContentOffset:(CGPoint)o animated:(BOOL)a;
@end

@protocol UIKeyInput <NSObject>
- (void)insertText:(NSString *)text;
- (void)deleteBackward;
@end
@interface UITextPosition : NSObject {
 @public
  NSUInteger offset;
}
@end
@interface UITextRange : NSObject {
  UITextPosition *start, *end;
}
@property (retain) UITextPosition *start, *end;
@end
@protocol UITextInput <UIKeyInput>
@property (retain) UITextRange *selectedTextRange;
@property (readonly) UITextPosition *beginningOfDocument;
- (NSInteger)offsetFromPosition:(UITextPosition *)from toPosition:(UITextPosition *)to;
@end

@protocol UITextFieldDelegate <NSObject>
@optional
- (BOOL)textFieldShouldReturn:(UITextField *)f;
- (BOOL)textField:(UITextField *)f shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)s;
@end
@protocol UITextViewDelegate <NSObject>
@optional
- (BOOL)textView:(UITextView *)v shouldChangeTextInRange:(NSRange)range replacementText:(NSString *)s;
@end

@interface UITextField : UIControl <UITextInput> {
  NSString *text, *placeholder;
  BOOL secureTextEntry;
  id<UITextFieldDelegate> delegate;
  NSRange selection;
}
@property (retain) NSString *text, *placeholder;
@property BOOL secureTextEntry;
@property (assign) id<UITextFieldDelegate> delegate;
@property NSRange selection;
@end
@interface UITextView : UIScrollView <UITextInput> {
  NSString *text;
  BOOL editable;
  id<UITextViewDelegate> delegate;
  NSRange selection;
}
@property (retain) NSString *text;
@property BOOL editable;
@property (assign) id<UITextViewDelegate> delegate;
@property NSRange selection;
@end

@interface UITableViewCell : UIView
@end
@protocol UITableViewDelegate <NSObject>
@optional
- (void)tableView:(id)tv didSelectRowAtIndexPath:(NSIndexPath *)ip;
@end
@interface UITableView : UIScrollView {
  id<UITableViewDelegate> delegate;
}
@property (assign) id<UITableViewDelegate> delegate;
- (NSIndexPath *)indexPathForCell:(UITableViewCell *)c;
- (void)selectRowAtIndexPath:(NSIndexPath *)ip animated:(BOOL)a scrollPosition:(NSInteger)p;
@end
@interface UICollectionViewCell : UIView
@end
@protocol UICollectionViewDelegate <NSObject>
@optional
- (void)collectionView:(id)cv didSelectItemAtIndexPath:(NSIndexPath *)ip;
@end
@interface UICollectionView : UIScrollView {
  id<UICollectionViewDelegate> delegate;
}
@property (assign) id<UICollectionViewDelegate> delegate;
- (NSIndexPath *)indexPathForCell:(UICollectionViewCell *)c;
- (void)selectItemAtIndexPath:(NSIndexPath *)ip animated:(BOOL)a scrollPosition:(NSInteger)p;
@end

@interface UIGestureRecognizer : NSObject {
  BOOL enabled;
  UIGestureRecognizerState state;
}
@property (getter=isEnabled) BOOL enabled;
@property UIGestureRecognizerState state;
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e;
- (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e;
- (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e;
- (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e;
- (void)reset;
@end
@interface UITapGestureRecognizer : UIGestureRecognizer
@end
@interface UILongPressGestureRecognizer : UIGestureRecognizer
@end

@interface UIScene : NSObject
@end
@interface UIWindowScene : UIScene {
  NSMutableArray<UIWindow *> *windows;
}
@property (retain) NSMutableArray<UIWindow *> *windows;
@end

@interface UIApplication : UIResponder {
 @public
  NSMutableSet<UIScene *> *connectedScenes;
  UIEvent *event;
  NSMutableArray<NSString *> *log;  // One "phase window x,y" per event sent.
}
@property (retain) NSMutableSet<UIScene *> *connectedScenes;
+ (UIApplication *)sharedApplication;
- (UIEvent *)_touchesEvent;
- (void)sendEvent:(UIEvent *)e;
@end

@interface UIPasteboard : NSObject {
  NSString *string;
}
@property (retain) NSString *string;
+ (UIPasteboard *)generalPasteboard;
@end

#endif
