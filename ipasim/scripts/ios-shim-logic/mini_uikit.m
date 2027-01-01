#import "mini_uikit.h"
#import <objc/runtime.h>

// GCC's Objective-C runtime has no objc_msgSend: look the method up with the argument registers kept, then jump to it.
#if defined(__x86_64__)
__asm__(
    ".text\n.globl objc_msgSend\n.type objc_msgSend,@function\nobjc_msgSend:\n"
    "  push %rbp\n  mov %rsp,%rbp\n  sub $176,%rsp\n"
    "  mov %rdi,(%rsp)\n  mov %rsi,8(%rsp)\n  mov %rdx,16(%rsp)\n  mov %rcx,24(%rsp)\n"
    "  mov %r8,32(%rsp)\n  mov %r9,40(%rsp)\n"
    "  movups %xmm0,48(%rsp)\n  movups %xmm1,64(%rsp)\n  movups %xmm2,80(%rsp)\n  movups %xmm3,96(%rsp)\n"
    "  movups %xmm4,112(%rsp)\n  movups %xmm5,128(%rsp)\n  movups %xmm6,144(%rsp)\n  movups %xmm7,160(%rsp)\n"
    "  call objc_msg_lookup@PLT\n  mov %rax,%r11\n"
    "  mov (%rsp),%rdi\n  mov 8(%rsp),%rsi\n  mov 16(%rsp),%rdx\n  mov 24(%rsp),%rcx\n"
    "  mov 32(%rsp),%r8\n  mov 40(%rsp),%r9\n"
    "  movups 48(%rsp),%xmm0\n  movups 64(%rsp),%xmm1\n  movups 80(%rsp),%xmm2\n  movups 96(%rsp),%xmm3\n"
    "  movups 112(%rsp),%xmm4\n  movups 128(%rsp),%xmm5\n  movups 144(%rsp),%xmm6\n  movups 160(%rsp),%xmm7\n"
    "  leave\n  jmp *%r11\n");
#elif defined(__aarch64__)
__asm__(
    ".text\n.globl objc_msgSend\n.type objc_msgSend,%function\nobjc_msgSend:\n"
    "  stp x29,x30,[sp,#-208]!\n  mov x29,sp\n"
    "  stp x0,x1,[sp,#16]\n  stp x2,x3,[sp,#32]\n  stp x4,x5,[sp,#48]\n  stp x6,x7,[sp,#64]\n"
    "  stp q0,q1,[sp,#80]\n  stp q2,q3,[sp,#112]\n  stp q4,q5,[sp,#144]\n  stp q6,q7,[sp,#176]\n"
    "  bl objc_msg_lookup\n  mov x16,x0\n"
    "  ldp x0,x1,[sp,#16]\n  ldp x2,x3,[sp,#32]\n  ldp x4,x5,[sp,#48]\n  ldp x6,x7,[sp,#64]\n"
    "  ldp q0,q1,[sp,#80]\n  ldp q2,q3,[sp,#112]\n  ldp q4,q5,[sp,#144]\n  ldp q6,q7,[sp,#176]\n"
    "  ldp x29,x30,[sp],#208\n  br x16\n");
#endif

static UIResponder *gFirst;

@implementation NSObject (MiniAccessibility)
- (NSArray *)accessibilityElements { return nil; }
- (NSString *)accessibilityLabel { return nil; }
- (NSString *)accessibilityValue { return nil; }
- (NSString *)accessibilityHint { return nil; }
- (UIAccessibilityTraits)accessibilityTraits { return 0; }
- (CGRect)accessibilityFrame { return CGRectZero; }
- (NSInteger)accessibilityElementCount { return NSNotFound; }
- (id)accessibilityElementAtIndex:(NSInteger)index { (void)index; return nil; }
- (BOOL)accessibilityActivate { return NO; }
@end

@implementation UIAccessibilityElement
@synthesize label, value, identifier, traits, accessibilityFrameInContainerSpace, children, activations;
- (NSString *)accessibilityLabel { return label; }
- (NSString *)accessibilityValue { return value; }
- (NSString *)accessibilityIdentifier { return identifier; }
- (UIAccessibilityTraits)accessibilityTraits { return traits; }
- (NSArray *)accessibilityElements { return children; }
- (BOOL)accessibilityActivate { activations++; return YES; }
@end
@implementation MiniSwiftUIAccessibilityNode
@end

@implementation UIResponder
- (UIResponder *)nextResponder { return nil; }
- (BOOL)isFirstResponder { return gFirst == self; }
- (BOOL)becomeFirstResponder { gFirst = self; return YES; }
- (BOOL)resignFirstResponder { if (gFirst == self) gFirst = nil; return YES; }
- (void)selectAll:(id)s { (void)s; }
- (void)copy:(id)s { (void)s; }
- (void)paste:(id)s { (void)s; }
- (void)cut:(id)s { (void)s; }
@end

@implementation UIEvent
- (instancetype)init { if ((self = [super init])) touches = [NSMutableArray new]; return self; }
- (void)_clearTouches { [touches removeAllObjects]; }
- (void)_addTouch:(UITouch *)t forDelayedDelivery:(BOOL)d { (void)d; [touches addObject:t]; }
@end

@implementation UITouch
@synthesize window, view, phase, timestamp, tapCount, location;
- (void)_setLocationInWindow:(CGPoint)p resetPrevious:(BOOL)r { (void)r; location = p; }
@end

@implementation UITraitCollection
- (CGFloat)displayScale { return 2.0; }
@end

@implementation UIView
@synthesize bounds, hidden, alpha, contentScaleFactor, userInteractionEnabled, clipsToBounds, isAccessibilityElement;
@synthesize superview, gestureRecognizers, accessibilityLabel, accessibilityValue, accessibilityHint;
@synthesize accessibilityIdentifier, accessibilityTraits, elements, controller, frame;
- (instancetype)initWithFrame:(CGRect)f {
  if ((self = [super init])) {
    _subs = [NSMutableArray new];
    frame = f;
    bounds = CGRectMake(0, 0, f.size.width, f.size.height);
    alpha = 1.0;
    userInteractionEnabled = YES;
  }
  return self;
}
- (instancetype)init { return [self initWithFrame:CGRectZero]; }
- (NSArray<UIView *> *)subviews { return [NSArray arrayWithArray:_subs]; }
- (void)addSubview:(UIView *)v { v.superview = self; [_subs addObject:v]; }
- (NSArray *)accessibilityElements { return elements; }
- (UITraitCollection *)traitCollection { return [UITraitCollection new]; }
- (UIResponder *)nextResponder { return controller ? (UIResponder *)controller : superview; }
- (UIWindow *)window {
  UIView *v = self;
  while (v.superview) v = v.superview;
  return [v isKindOfClass:[UIWindow class]] ? (UIWindow *)v : nil;
}
- (CGPoint)convertPoint:(CGPoint)p toView:(UIView *)to {
  for (UIView *v = self; v && v != to; v = v.superview) {
    if ([v isKindOfClass:[UIWindow class]]) break;
    p.x += v.frame.origin.x - v.bounds.origin.x;
    p.y += v.frame.origin.y - v.bounds.origin.y;
  }
  return p;
}
- (CGRect)convertRect:(CGRect)r fromView:(UIView *)v {
  r.origin = [v convertPoint:r.origin toView:self];
  return r;
}
- (CGRect)convertRect:(CGRect)r fromCoordinateSpace:(id)s { (void)s; return r; }
- (UIView *)hitTest:(CGPoint)p withEvent:(UIEvent *)e {
  if (hidden || !userInteractionEnabled || alpha < 0.01 || !CGRectContainsPoint(bounds, p)) return nil;
  for (UIView *s in [_subs reverseObjectEnumerator]) {
    CGPoint q = CGPointMake(p.x - s.frame.origin.x + s.bounds.origin.x, p.y - s.frame.origin.y + s.bounds.origin.y);
    UIView *hit = [s hitTest:q withEvent:e];
    if (hit) return hit;
  }
  return self;
}
@end

@implementation UIScreen
- (id)coordinateSpace { return self; }
@end
@implementation UIWindow
@synthesize windowLevel, keyWindow, rootViewController, windowScene, screen;
@end
@implementation UIViewController
@synthesize view, parentViewController;
- (UIView *)viewIfLoaded { return view; }
- (void)setView:(UIView *)v { view = [v retain]; v.controller = self; }
@end

@implementation UIControl
@synthesize enabled, taps, events;
- (instancetype)initWithFrame:(CGRect)f { if ((self = [super initWithFrame:f])) enabled = YES; return self; }
- (void)sendActionsForControlEvents:(NSUInteger)e { events |= e; if (e & UIControlEventTouchUpInside) taps++; }
@end
@implementation UILabel
@synthesize text;
@end
@implementation UIButton
@synthesize currentTitle;
- (UILabel *)titleLabel { return nil; }
@end
@implementation UISwitch
@synthesize on;
- (void)setOn:(BOOL)v animated:(BOOL)a { (void)a; on = v; }
@end
@implementation UISlider
@end
@implementation UIImageView
@end
@implementation UISegmentedControl
@synthesize selectedSegmentIndex;
- (NSUInteger)numberOfSegments { return 0; }
- (NSString *)titleForSegmentAtIndex:(NSUInteger)i { (void)i; return nil; }
@end
@implementation UINavigationItem
@synthesize title;
@end
@implementation UINavigationBar
@synthesize topItem;
@end
@implementation UISearchBar
@synthesize text, placeholder;
@end
@implementation UIScrollView
@synthesize scrollEnabled, contentOffset, contentSize, adjustedContentInset;
- (instancetype)initWithFrame:(CGRect)f { if ((self = [super initWithFrame:f])) scrollEnabled = YES; return self; }
- (void)setContentOffset:(CGPoint)o animated:(BOOL)a { (void)a; self.contentOffset = o; }
@end

@implementation UITextPosition
@end
@implementation UITextRange
@synthesize start, end;
@end
static UITextPosition *position(NSUInteger at) {
  UITextPosition *p = [UITextPosition new];
  p->offset = at;
  return p;
}

// The text input both kinds of field share, as UIKit's do: neither method asks the delegate. The runtime does not see
// the protocols clang records for them.
#define TEXT_INPUT \
  - (BOOL)conformsToProtocol:(Protocol *)p { (void)p; return YES; } \
  - (UITextRange *)selectedTextRange { \
    UITextRange *r = [UITextRange new]; \
    r.start = position(selection.location); \
    r.end = position(NSMaxRange(selection)); \
    return r; \
  } \
  - (void)setSelectedTextRange:(UITextRange *)r { (void)r; } \
  - (UITextPosition *)beginningOfDocument { return position(0); } \
  - (NSInteger)offsetFromPosition:(UITextPosition *)a toPosition:(UITextPosition *)b { \
    return (NSInteger)b->offset - (NSInteger)a->offset; \
  } \
  - (void)insertText:(NSString *)s { \
    self.text = [(text ?: @"") stringByReplacingCharactersInRange:selection withString:s]; \
    selection = NSMakeRange(selection.location + s.length, 0); \
  } \
  - (void)deleteBackward { \
    NSRange r = selection; \
    if (r.length == 0 && r.location > 0) r = [text rangeOfComposedCharacterSequenceAtIndex:r.location - 1]; \
    self.text = [(text ?: @"") stringByReplacingCharactersInRange:r withString:@""]; \
    selection = NSMakeRange(r.location, 0); \
  }

@implementation UITextField
@synthesize text, placeholder, secureTextEntry, delegate, selection;
TEXT_INPUT
@end
@implementation UITextView
@synthesize text, editable, delegate, selection;
TEXT_INPUT
@end

@implementation UITableViewCell
@end
@implementation UITableView
@synthesize delegate;
- (NSIndexPath *)indexPathForCell:(UITableViewCell *)c { (void)c; return nil; }
- (void)selectRowAtIndexPath:(NSIndexPath *)ip animated:(BOOL)a scrollPosition:(NSInteger)p { (void)ip; (void)a; (void)p; }
@end
@implementation UICollectionViewCell
@end
@implementation UICollectionView
@synthesize delegate;
- (NSIndexPath *)indexPathForCell:(UICollectionViewCell *)c { (void)c; return nil; }
- (void)selectItemAtIndexPath:(NSIndexPath *)ip animated:(BOOL)a scrollPosition:(NSInteger)p { (void)ip; (void)a; (void)p; }
@end

@implementation UIGestureRecognizer
@synthesize enabled, state;
- (void)touchesBegan:(NSSet *)t withEvent:(UIEvent *)e { (void)t; (void)e; }
- (void)touchesMoved:(NSSet *)t withEvent:(UIEvent *)e { (void)t; (void)e; }
- (void)touchesEnded:(NSSet *)t withEvent:(UIEvent *)e { (void)t; (void)e; }
- (void)touchesCancelled:(NSSet *)t withEvent:(UIEvent *)e { (void)t; (void)e; }
- (void)reset {}
@end
@implementation UITapGestureRecognizer
@end
@implementation UILongPressGestureRecognizer
@end

@implementation UIScene
@end
@implementation UIWindowScene
@synthesize windows;
@end

@implementation UIApplication
@synthesize connectedScenes;
+ (UIApplication *)sharedApplication {
  static UIApplication *app;
  if (!app) {
    app = [UIApplication new];
    app->event = [UIEvent new];
    app->log = [NSMutableArray new];
    app.connectedScenes = [NSMutableSet set];
  }
  return app;
}
- (UIEvent *)_touchesEvent { return event; }
- (void)sendEvent:(UIEvent *)e {
  static NSString *const phases[] = {@"began", @"moved", @"stationary", @"ended", @"cancelled"};
  for (UITouch *t in e->touches) {
    [log addObject:[NSString stringWithFormat:@"%@ %@ %g,%g", phases[t.phase], t.window.accessibilityIdentifier,
                                              t.location.x, t.location.y]];
    if (t.phase != UITouchPhaseEnded) continue;
    for (UIView *v = t.view; v; v = v.superview) {
      if (![v isKindOfClass:[UIControl class]]) continue;
      if ([t.window hitTest:t.location withEvent:nil] == t.view) {
        [(UIControl *)v sendActionsForControlEvents:UIControlEventTouchUpInside];
      }
      break;
    }
  }
}
@end

@implementation UIPasteboard
@synthesize string;
+ (UIPasteboard *)generalPasteboard {
  static UIPasteboard *p;
  if (!p) p = [UIPasteboard new];
  return p;
}
@end
