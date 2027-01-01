// Positions and ranges of text inputs, the keyboard's state and notifications, and the `type` command.
#import "Controls_Private.h"
#import "TextEditing_Private.h"
#include <objc/runtime.h>

@implementation UITextInputTraits
@end
@implementation UITextPosition
@end
@implementation UITextRange
- (BOOL)isEmpty { return YES; }
- (UITextPosition *)start { return nil; }
- (UITextPosition *)end { return nil; }
@end
@implementation UITextSelectionRect
- (CGRect)rect { return CGRectNull; }
- (NSWritingDirection)writingDirection { return NSWritingDirectionLeftToRight; }
- (BOOL)containsStart { return NO; }
- (BOOL)containsEnd { return NO; }
- (BOOL)isVertical { return NO; }
@end
@implementation ApxSelectionRect {
  CGRect _r;
}
@synthesize containsStart = _containsStart, containsEnd = _containsEnd;
+ (instancetype)rect:(CGRect)rect {
  ApxSelectionRect *s = [[self alloc] init];
  s->_r = rect;
  return s;
}
- (CGRect)rect { return _r; }
@end
@implementation ApxTextPosition
+ (instancetype)at:(NSUInteger)index {
  ApxTextPosition *p = [[self alloc] init];
  p->_index = index;
  return p;
}
- (BOOL)isEqual:(id)other {
  return [other isKindOfClass:[ApxTextPosition class]] && ((ApxTextPosition *)other)->_index == _index;
}
- (NSUInteger)hash { return _index; }
@end
@implementation ApxTextRange
+ (instancetype)range:(NSRange)range {
  ApxTextRange *r = [[self alloc] init];
  r->_range = range;
  return r;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (BOOL)isEmpty { return !_range.length; }
- (UITextPosition *)start { return [ApxTextPosition at:_range.location]; }
- (UITextPosition *)end { return [ApxTextPosition at:NSMaxRange(_range)]; }
- (BOOL)isEqual:(id)other {
  return [other isKindOfClass:[ApxTextRange class]] && NSEqualRanges(((ApxTextRange *)other)->_range, _range);
}
- (NSUInteger)hash { return _range.location * 31 + _range.length; }
@end

@implementation UITextInputPasswordRules
+ (instancetype)passwordRulesWithDescriptor:(NSString *)descriptor {
  UITextInputPasswordRules *r = [[self alloc] init];
  r->_passwordRulesDescriptor = [descriptor copy];
  return r;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c { return [super init]; }
- (void)encodeWithCoder:(NSCoder *)c {}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation UITextInputAssistantItem
- (instancetype)init {
  if ((self = [super init])) {
    _leadingBarButtonGroups = _trailingBarButtonGroups = @[];
    _allowsHidingShortcuts = YES;
  }
  return self;
}
@end

NSDictionary *apx_marked_style(void) { return @{NSUnderlineStyleAttributeName : @(NSUnderlineStyleSingle)}; }

@implementation UITextInputStringTokenizer {
  __weak UIResponder<UITextInput> *_input;
}
- (instancetype)initWithTextInput:(UIResponder<UITextInput> *)input {
  if ((self = [super init])) _input = input;
  return self;
}
- (UITextRange *)rangeEnclosingPosition:(UITextPosition *)position withGranularity:(UITextGranularity)granularity
                            inDirection:(UITextDirection)direction {
  UIResponder<UITextInput> *input = _input;
  UITextPosition *begin = input.beginningOfDocument;
  if ([input isKindOfClass:[UISearchTextField class]]) begin = ((UISearchTextField *)input).textualRange.start;  // behind the tokens
  UITextRange *all = [input textRangeFromPosition:begin toPosition:input.endOfDocument];
  NSString *text = [input textInRange:all];
  NSInteger at = MAX(0, [input offsetFromPosition:begin toPosition:position]), n = (NSInteger)text.length;
  if (granularity == UITextGranularityDocument) return all;
  if (granularity == UITextGranularityLine || granularity == UITextGranularitySentence)
    granularity = UITextGranularityParagraph;
  NSCharacterSet *inside = granularity == UITextGranularityParagraph ? NSCharacterSet.newlineCharacterSet.invertedSet
                                                                    : NSCharacterSet.alphanumericCharacterSet;
  NSInteger a = at, b = at;
  if (granularity == UITextGranularityCharacter) {
    b = MIN(at + 1, n);
  } else {
    while (a > 0 && [inside characterIsMember:[text characterAtIndex:(NSUInteger)a - 1]]) a--;
    while (b < n && [inside characterIsMember:[text characterAtIndex:(NSUInteger)b]]) b++;
  }
  if (a == b) return nil;
  return [input textRangeFromPosition:[input positionFromPosition:begin offset:a]
                           toPosition:[input positionFromPosition:begin offset:b]];
}
static BOOL backward(UITextDirection d) {
  return d == UITextStorageDirectionBackward || d == UITextLayoutDirectionLeft || d == UITextLayoutDirectionUp;
}
- (BOOL)isPosition:(UITextPosition *)position atBoundary:(UITextGranularity)granularity
       inDirection:(UITextDirection)direction {
  UITextRange *r = [self rangeEnclosingPosition:position withGranularity:granularity inDirection:direction];
  return r && [_input comparePosition:position toPosition:backward(direction) ? r.start : r.end] == NSOrderedSame;
}
- (UITextPosition *)positionFromPosition:(UITextPosition *)position toBoundary:(UITextGranularity)granularity
                             inDirection:(UITextDirection)direction {
  UIResponder<UITextInput> *input = _input;
  BOOL back = backward(direction);
  // To the next one: a position that is at a boundary goes on, over what is between two units too.
  for (UITextPosition *at = position; at; at = [input positionFromPosition:at offset:back ? -1 : 1]) {
    UITextRange *r = [self rangeEnclosingPosition:at withGranularity:granularity inDirection:direction];
    UITextPosition *edge = back ? r.start : r.end;
    if (edge && [input comparePosition:edge toPosition:position] == (back ? NSOrderedAscending : NSOrderedDescending))
      return edge;
  }
  return back ? input.beginningOfDocument : input.endOfDocument;
}
- (BOOL)isPosition:(UITextPosition *)position withinTextUnit:(UITextGranularity)granularity
       inDirection:(UITextDirection)direction {
  UITextRange *r = [self rangeEnclosingPosition:position withGranularity:granularity inDirection:direction];
  return r && [_input comparePosition:position toPosition:backward(direction) ? r.start : r.end] != NSOrderedSame;
}
@end

// ---- The keyboard ----
//
// No keys are drawn, and taps go through to what a real keyboard would cover. Its frame is announced as an iPhone's,
// and the first responder's inputAccessoryView, or its own inputView, is really shown there.

static __weak UIResponder *current;
static UIView *shown_accessory, *shown_input;
static CGFloat shown_height;  // of the keyboard with its accessory; 0 = hidden
static BOOL settling;         // a change of first responder is being worked out: hide and show make one step
static __weak UIResponder *accessory_owner;  // whose accessory it is; views inside of it can be first responder too
static BOOL accessory_fits;  // as high as its contents...
__weak UIView *apx_fitting_accessory;
BOOL apx_accessory_stale;  // ...which may have changed

static UIWindow *window_of(UIResponder *responder) {
  for (UIResponder *r = responder; r; r = r.nextResponder) {
    if ([r isKindOfClass:[UIView class]])
      return [r isKindOfClass:[UIWindow class]] ? (UIWindow *)r : ((UIView *)r).window;
  }
  return UIApplication.sharedApplication.windows.firstObject;
}

CGFloat apx_keyboard_height(UIWindow *window) { return shown_height; }
static CGFloat keys_height;  // of the system's keys in it, without an accessory; 0 when the app has a view of its own there
static NSUInteger keyboard_revision;
NSUInteger apx_keyboard_revision(void) { return keyboard_revision; }
CGFloat apx_keyboard_keys_height(void) { return current ? keys_height : 0; }
CGFloat apx_keyboard_overlap(UIView *view) {
  if (!shown_height || !view.window) return 0;
  CGRect r = [view convertRect:view.bounds toView:view.window];
  return MAX(0, MIN(CGRectGetMaxY(r) - (view.window.bounds.size.height - shown_height), r.size.height));
}

static void post(NSNotificationName name, CGRect from, CGRect to, NSTimeInterval duration) {
  [NSNotificationCenter.defaultCenter postNotificationName:name object:UIScreen.mainScreen userInfo:@{
    UIKeyboardFrameBeginUserInfoKey : [NSValue valueWithCGRect:from],
    UIKeyboardFrameEndUserInfoKey : [NSValue valueWithCGRect:to],
    UIKeyboardAnimationDurationUserInfoKey : @(duration),
    UIKeyboardAnimationCurveUserInfoKey : @7,
    UIKeyboardIsLocalUserInfoKey : @YES,
    UIKeyboardCenterBeginUserInfoKey : [NSValue valueWithCGPoint:CGPointMake(CGRectGetMidX(from), CGRectGetMidY(from))],
    UIKeyboardCenterEndUserInfoKey : [NSValue valueWithCGPoint:CGPointMake(CGRectGetMidX(to), CGRectGetMidY(to))],
    UIKeyboardBoundsUserInfoKey : [NSValue valueWithCGRect:(CGRect){{0, 0}, to.size}],
  }];
}

static void place(UIView *view, CGRect frame, UIWindow *window) {
  view.translatesAutoresizingMaskIntoConstraints = YES;
  view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleTopMargin;
  view.frame = frame;
  if (view.superview != window) [window addSubview:view];
  else [window bringSubviewToFront:view];
}

static BOOL inside(UIResponder *responder, UIView *view) {
  return view && [responder isKindOfClass:[UIView class]] && [(UIView *)responder isDescendantOfView:view];
}
UIResponder *apx_accessory_owner(UIResponder *responder) { return inside(responder, shown_accessory) ? accessory_owner : nil; }
// The responder's own, or the next one's up the chain, such as a view controller's for the text fields in it.
static UIView *find_accessory(UIResponder *responder) {
  if (inside(responder, shown_accessory)) return shown_accessory;
  for (UIResponder *r = responder; r; r = r.nextResponder) {
    UIView *v = r.inputAccessoryView ?: r.inputAccessoryViewController.view;
    if (!v) continue;
    accessory_owner = r;
    return v;
  }
  return nil;
}
// Its constraints say how high it is, not its frame.
static BOOL sizes_itself(UIView *view) {
  return view.autoresizingMask & UIViewAutoresizingFlexibleHeight ||
         ([view isKindOfClass:[UIInputView class]] && ((UIInputView *)view).allowsSelfSizing);
}
static double accessory_height(UIView *accessory, UIWindow *window, double keyboard) {
  CGRect screen = window ? window.bounds : UIScreen.mainScreen.bounds;
  if (accessory != shown_accessory) accessory_fits = sizes_itself(accessory);
  double h = accessory.bounds.size.height;
  if (accessory_fits) {  // in its place first, for the part of it that is over the home indicator
    if (window) place(accessory, CGRectMake(0, CGRectGetMaxY(screen) - keyboard - h, screen.size.width, h), window);
    h = 0;
  }
  if (h <= 0) h = accessory.intrinsicContentSize.height;
  if (h <= 0) h = [accessory systemLayoutSizeFittingSize:CGSizeMake(screen.size.width, 0)
                           withHorizontalFittingPriority:UILayoutPriorityRequired
                                 verticalFittingPriority:UILayoutPriorityFittingSizeLevel].height;
  return h;
}

static void update_keyboard(UIResponder *responder) {
  UIWindow *window = window_of(responder);
  CGRect screen = window ? window.bounds : UIScreen.mainScreen.bounds;
  apx_accessory_stale = NO;
  BOOL keys = [responder conformsToProtocol:@protocol(UIKeyInput)];
  UIResponder *from_here = responder;
  if ([responder isKindOfClass:[UITextView class]] && !((UITextView *)responder).editable)
    keys = NO, from_here = responder.nextResponder;
  // A controller's accessory goes while it presents another one, and comes back.
  if ([responder isKindOfClass:[UIViewController class]]) {
    UIViewController *above = ((UIViewController *)responder).presentedViewController;
    if (above && !above.beingDismissed) from_here = nil;
  }
  UIView *input = from_here.inputView ?: from_here.inputViewController.view, *accessory = find_accessory(from_here);
  BOOL wants = keys || input || accessory;
  double height = 0, extra = 0;
  if (wants) {
    double safe = window.safeAreaInsets.bottom;
    height = keys ? (safe > 0 ? 336 : 260) : 0;
    if (screen.size.width > screen.size.height) height = MIN(height, 209);
    if (input) {
      height = [input isKindOfClass:[UIInputView class]] && ((UIInputView *)input).allowsSelfSizing ? 0 : input.bounds.size.height;
      if (height <= 0) height = [input systemLayoutSizeFittingSize:UILayoutFittingCompressedSize].height;
      if (height <= 0) height = 260;
      // These reach over the home indicator. Shown before, their height has that part already.
      static char heights;  // @[ its own, as shown ]
      NSArray<NSNumber *> *was = objc_getAssociatedObject(input, &heights);
      if (was || input.autoresizingMask & UIViewAutoresizingFlexibleHeight ||
          [input isKindOfClass:[UIPickerView class]] || [input isKindOfClass:[UIDatePicker class]]) {
        double own = was && was[1].doubleValue == height ? was[0].doubleValue : height;
        height = own + safe;
        objc_setAssociatedObject(input, &heights, @[ @(own), @(height) ], OBJC_ASSOCIATION_RETAIN_NONATOMIC);
      }
    }
    if (accessory) extra = accessory_height(accessory, window, height);
  }
  double total = height + extra, bottom = CGRectGetMaxY(screen), before = shown_height;
  if (shown_input && shown_input != input) [shown_input removeFromSuperview];
  if (shown_accessory && shown_accessory != accessory) [shown_accessory removeFromSuperview];
  shown_input = wants ? input : nil;
  CGFloat new_keys_height = keys && !input ? height : 0;
  if (new_keys_height != keys_height) keyboard_revision++;
  keys_height = new_keys_height;
  shown_accessory = wants ? accessory : nil;
  if (shown_input) place(shown_input, CGRectMake(0, bottom - height, screen.size.width, height), window);
  if (shown_accessory) place(shown_accessory, CGRectMake(0, bottom - total, screen.size.width, extra), window);
  // place() set the mask, which has to say the same when the accessory is shown the next time.
  if (accessory_fits) shown_accessory.autoresizingMask |= UIViewAutoresizingFlexibleHeight;
  apx_fitting_accessory = accessory_fits ? shown_accessory : nil;
  apx_accessory_stale = NO;
  if (total == before) return;
  shown_height = total;
  apx_keyboard_guide_changed();
  CGRect from = CGRectMake(0, bottom - before, screen.size.width, before ?: total);
  CGRect to = CGRectMake(0, bottom - total, screen.size.width, total ?: before);
  const NSTimeInterval duration = 0.25;
  post(UIKeyboardWillChangeFrameNotification, from, to, duration);
  if (total) post(UIKeyboardWillShowNotification, from, to, duration);
  else post(UIKeyboardWillHideNotification, from, to, duration);
  __block NSUInteger mine;
  static NSUInteger change;
  mine = ++change;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (mine != change) return;  // replaced by a later change
    post(UIKeyboardDidChangeFrameNotification, from, to, duration);
    if (total) post(UIKeyboardDidShowNotification, from, to, duration);
    else post(UIKeyboardDidHideNotification, from, to, duration);
  });
}

void apx_input_view_changed(UIView *view) {
  static BOOL measuring;
  if (!view) apx_accessory_stale = YES;
  if (!view || view != shown_accessory || !accessory_fits || measuring) return;
  apx_accessory_stale = YES;
  // Its own frame at once: this can come from its layoutSubviews, and the old height would contradict its constraints.
  measuring = YES;
  CGRect f = view.frame;
  double h = accessory_height(view, nil, 0);
  if (h > 0 && h != f.size.height) view.frame = CGRectMake(f.origin.x, CGRectGetMaxY(f) - h, f.size.width, h);
  measuring = NO;
}
void apx_input_views_layout(void) {
  if (apx_accessory_stale && current) update_keyboard(current);
}

static BOOL on_screen(UIResponder *r) {
  UIView *v = [r isKindOfClass:[UIViewController class]] ? ((UIViewController *)r).viewIfLoaded : (UIView *)r;
  return [v isKindOfClass:[UIView class]] && v.window;
}

void (*apx_first_responder_watch)(void);
void apx_first_responder_changed(UIResponder *before, UIResponder *now) {
  keyboard_revision++;
  current = now;
  if (apx_first_responder_watch) apx_first_responder_watch();
  apx_text_interactions_changed();
  if (before) apx_hide_edit_menu();  // it was about what that one can do
  if ([before respondsToSelector:@selector(_apxEndedEditing)]) [(id)before _apxEndedEditing];
  if (current != now) return;  // the callback moved it on
  // A text field tells its delegate before the keyboard comes, a text view after.
  BOOL late = [now isKindOfClass:[UITextView class]];
  if (now && !late && [now respondsToSelector:@selector(_apxBeganEditing)]) [(id)now _apxBeganEditing];
  if (now) {
    if (current == now) update_keyboard(now);
  } else if (!settling) {
    // From one field straight to the next the keyboard stays: wait to see whether another one takes over.
    settling = YES;
    // The accessory stays when a view inside of it resigns: its owner takes over again.
    UIResponder *owner = apx_accessory_owner(before);
    dispatch_async(dispatch_get_main_queue(), ^{
      settling = NO;
      if (!current && on_screen(owner)) [owner becomeFirstResponder];
      if (!current) update_keyboard(nil);
    });
  }
  if (now && late && current == now && [now respondsToSelector:@selector(_apxBeganEditing)]) [(id)now _apxBeganEditing];
}

void apx_reload_input_views(UIResponder *responder) {
  if (responder && responder == current) update_keyboard(responder);
}

// A view of the app's own with text (UITextInput) is asked before a key changes it. It may do something else instead, as with the return key.
static BOOL takes_key(id<UITextInput> r, NSString *key) {
  if (![r conformsToProtocol:@protocol(UITextInput)] || ![r respondsToSelector:@selector(shouldChangeTextInRange:replacementText:)]) return YES;
  UITextRange *range = r.markedTextRange ?: r.selectedTextRange;
  if (!range) return YES;
  BOOL back = [key isEqualToString:@"\b"];
  if (back && range.empty) {  // the character in front of the cursor
    // All of it, as with an emoji; how many positions that is, is the view's to say.
    UITextRange *all = [r textRangeFromPosition:r.beginningOfDocument toPosition:range.start], *last = nil;
    NSString *before = all ? [r textInRange:all] : nil;
    NSUInteger n = before.length ? [before rangeOfComposedCharacterSequenceAtIndex:before.length - 1].length : 1;
    for (NSInteger k = 1; k <= (NSInteger)n; k++) {
      UITextPosition *from = [r positionFromPosition:range.start offset:-k];
      UITextRange *wider = from ? [r textRangeFromPosition:from toPosition:range.start] : nil;
      if (!wider) break;
      last = wider;
      if ([r textInRange:last].length >= n) break;
    }
    range = last ?: range;
  }
  return [r shouldChangeTextInRange:range replacementText:back ? @"" : key];
}
int apx_type_text(UIResponder *responder, NSString *text) {
  if (!responder) responder = current;
  if (![responder conformsToProtocol:@protocol(UIKeyInput)]) return 0;
  current = responder;
  apx_hide_edit_menu();
  __block BOOL typed = NO;
  [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences
                        usingBlock:^(NSString *key, NSRange range, NSRange enclosing, BOOL *stop) {
    UIResponder<UIKeyInput> *r = (id)current;  // return may have moved it to the next field
    if (![r conformsToProtocol:@protocol(UIKeyInput)]) {
      *stop = YES;
      return;
    }
    keyboard_revision++;
    typed = YES;
    if ([r respondsToSelector:@selector(_apxKey:)]) [(id<ApxTextEditor>)r _apxKey:key];
    else if (!takes_key((id)r, key)) return;
    else if ([key isEqualToString:@"\b"]) [r deleteBackward];
    else [r insertText:key];
  }];
  apx_text_interactions_changed();
  return typed;
}

@implementation UIView (UITextFieldEndEditing)
- (BOOL)endEditing:(BOOL)force {
  UIResponder *r = current;
  if (![r isKindOfClass:[UIView class]] || !r.isFirstResponder || ![(UIView *)r isDescendantOfView:self]) return NO;
  if ([r resignFirstResponder]) return YES;
  if (!force) return NO;
  if ([r respondsToSelector:@selector(_apxForceEnd)]) [(id)r _apxForceEnd];
  return YES;
}
@end
