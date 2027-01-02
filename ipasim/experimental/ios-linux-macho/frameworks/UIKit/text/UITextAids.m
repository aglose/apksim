// Handwriting, text interactions, placeholders and the spelling checker. Nobody writes with a pencil here, so the first only
// says so; there is no dictionary of words, so the checker finds every text right and says once that it did not look.
#import <UIKit/UIKit.h>
#include "apx.h"
#import "../controls/TextEditing_Private.h"

@implementation UIScribbleInteraction
@synthesize view = _view;
+ (BOOL)isPencilInputExpected { return NO; }
- (instancetype)initWithDelegate:(id<UIScribbleInteractionDelegate>)delegate { if ((self = [super init])) _delegate = delegate; return self; }
- (void)willMoveToView:(UIView *)view {}
- (void)didMoveToView:(UIView *)view { _view = view; }
@end
@implementation UIIndirectScribbleInteraction
@synthesize view = _view;
- (instancetype)initWithDelegate:(id<UIIndirectScribbleInteractionDelegate>)delegate { if ((self = [super init])) _delegate = delegate; return self; }
- (void)willMoveToView:(UIView *)view {}
- (void)didMoveToView:(UIView *)view { _view = view; }
@end

// ---- Selecting by touch in a view of the app's own (UITextInput) ----
//
// A tap puts the caret there, and one at the caret brings the edit menu; two select a word. A long press moves the caret, or selects a word in
// text that is only to be read. The ends of a selection have handles to pull. UNDOCUMENTED: all of that but for the names; and that a pan
// from anywhere else selects too, where nothing scrolls.

static const double kKnob = 5, kReach = 22;  // a handle's radius, and how far from it a finger takes hold of it

@interface ApxTextMarks : UIView
@property(nonatomic) CGRect caret, first, last;  // null: not there. The other two: where the selection begins and ends
@property(nonatomic, copy) NSArray<NSValue *> *rects;
@end
@implementation ApxTextMarks
- (CGPoint)knobAt:(BOOL)end {
  CGRect r = end ? _last : _first;
  return CGPointMake(CGRectGetMidX(r), end ? CGRectGetMaxY(r) + kKnob : CGRectGetMinY(r) - kKnob);
}
- (void)drawRect:(CGRect)dirty {
  UIColor *tint = self.tintColor;
  CGPoint o = self.frame.origin;
  CGContextTranslateCTM(UIGraphicsGetCurrentContext(), -o.x, -o.y);
  [[tint colorWithAlphaComponent:.2] setFill];
  for (NSValue *v in _rects) UIRectFillUsingBlendMode(v.CGRectValue, kCGBlendModeNormal);
  [tint setFill];
  if (!CGRectIsNull(_caret)) UIRectFill(CGRectMake(_caret.origin.x, _caret.origin.y, MAX(2, _caret.size.width), _caret.size.height));
  if (!_rects.count) return;
  for (int end = 0; end < 2; end++) {
    CGRect r = end ? _last : _first;
    UIRectFill(CGRectMake(CGRectGetMidX(r) - 1, r.origin.y, 2, r.size.height));
    CGPoint k = [self knobAt:end];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(k.x - kKnob, k.y - kKnob, 2 * kKnob, 2 * kKnob)] fill];
  }
}
@end

static NSHashTable<UITextInteraction *> *interactions;
@interface UITextInteraction () <UITextInputDelegate, UIGestureRecognizerDelegate, ApxMenuOwner>
- (void)_apxShowMarks;
@end
void apx_text_interactions_changed(void) {
  for (UITextInteraction *i in interactions.allObjects) [i _apxShowMarks];
}

@implementation UITextInteraction {
  UITapGestureRecognizer *_tap, *_doubleTap;
  UILongPressGestureRecognizer *_press;
  UIPanGestureRecognizer *_pan;
  UITextPosition *_anchor;  // the end of the selection that stays while the other one is pulled
  UITextRange *_word;       // what a press began with
  CGPoint _shift;           // from the finger to the text that it moves
  BOOL _pulls;              // a handle, or else it selects from where it began
  UIGestureRecognizer *_by;  // the one that has begun
  ApxTextMarks *_marks;
}
@synthesize view = _view;
+ (instancetype)textInteractionForMode:(UITextInteractionMode)mode {
  UITextInteraction *i = [self new];
  i->_textInteractionMode = mode;
  return i;
}
- (instancetype)init {
  if ((self = [super init])) {
    if (!interactions) interactions = [NSHashTable weakObjectsHashTable];
    [interactions addObject:self];
    _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxTap:)];
    _doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(_apxDoubleTap:)];
    _doubleTap.numberOfTapsRequired = 2;
    _press = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPress:)];
    _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(_apxPan:)];
    for (UIGestureRecognizer *g in self.gesturesForFailureRequirements) g.cancelsTouchesInView = NO, g.delegate = self;
  }
  return self;
}
- (NSArray<UIGestureRecognizer *> *)gesturesForFailureRequirements { return @[ _tap, _doubleTap, _press, _pan ]; }
- (void)willMoveToView:(UIView *)view {
  if (!_view || _view == view) return;
  for (UIGestureRecognizer *g in self.gesturesForFailureRequirements) [_view removeGestureRecognizer:g];
  id<UITextInput> input = [self _apxTarget];
  if (input.inputDelegate == self) input.inputDelegate = nil;
  [_marks removeFromSuperview];
  _marks = nil;
}
- (void)didMoveToView:(UIView *)view {
  _view = view;
  if (!view) return;
  for (UIGestureRecognizer *g in self.gesturesForFailureRequirements) [view addGestureRecognizer:g];
  [self _apxShowMarks];
}
- (void)setTextInput:(UIResponder<UITextInput> *)input {
  id<UITextInput> old = [self _apxTarget];
  if (old && old != input && old.inputDelegate == self) old.inputDelegate = nil;
  _textInput = input;
  [self _apxShowMarks];
}
- (UIResponder<UITextInput> *)_apxTarget {
  if (_textInput) return _textInput;
  return [_view conformsToProtocol:@protocol(UITextInput)] ? (UIResponder<UITextInput> *)_view : nil;
}
// What the positions of the text are in.
- (UIView *)_apxTextView {
  id<UITextInput> input = [self _apxTarget];
  UIView *v = [input respondsToSelector:@selector(textInputView)] ? input.textInputView : nil;
  return v ?: [input isKindOfClass:[UIView class]] ? (UIView *)input : _view;
}

// ---- What is drawn ----

- (void)selectionWillChange:(id<UITextInput>)input {}
- (void)textWillChange:(id<UITextInput>)input {}
- (void)selectionDidChange:(id<UITextInput>)input { [self _apxShowMarks]; }
- (void)textDidChange:(id<UITextInput>)input { [self _apxShowMarks]; }
static BOOL usable(CGRect r) { return !CGRectIsNull(r) && isfinite(r.origin.x + r.origin.y + r.size.width + r.size.height) && r.size.height > 0; }
- (void)_apxShowMarks {
  UIResponder<UITextInput> *input = [self _apxTarget];
  // The kit's own text draws these itself.
  if (!input || !_view || [input isKindOfClass:[UITextView class]] || [input isKindOfClass:[UITextField class]]) return;
  if (!input.inputDelegate) input.inputDelegate = self;  // it says what the app changes
  UITextRange *range = input.selectedTextRange;
  NSMutableArray *rects = [NSMutableArray array];
  CGRect caret = CGRectNull, first = CGRectNull, last = CGRectNull, all = CGRectNull;
  if (range && range.empty) {
    if (_textInteractionMode == UITextInteractionModeEditable && input.isFirstResponder) caret = [input caretRectForPosition:range.start];
    if (usable(caret)) all = caret = CGRectMake(caret.origin.x, caret.origin.y, MAX(2, caret.size.width), caret.size.height);
    else caret = CGRectNull;
  } else if (range) {
    for (UITextSelectionRect *r in [input selectionRectsForRange:range])
      if (usable(r.rect) && r.rect.size.width > 0) [rects addObject:[NSValue valueWithCGRect:r.rect]], all = CGRectUnion(all, r.rect);
    first = [input caretRectForPosition:range.start], last = [input caretRectForPosition:range.end];
    if (!usable(first) || !usable(last)) [rects removeAllObjects];
    if (rects.count) all = CGRectInset(CGRectUnion(all, CGRectUnion(first, last)), -2 * kKnob - 2, -2 * kKnob - 2);
  }
  if (!rects.count && CGRectIsNull(caret)) {
    [_marks removeFromSuperview];
    _marks = nil;
    return;
  }
  UIView *into = [self _apxTextView];
  if (!_marks) {
    _marks = [[ApxTextMarks alloc] initWithFrame:CGRectZero];
    _marks.backgroundColor = UIColor.clearColor;
    _marks.opaque = NO;
    _marks.userInteractionEnabled = NO;
    _marks.layer.zPosition = 1;
  }
  if (_marks.superview != into) [into addSubview:_marks];
  // Never larger than what can be seen of it, whatever the app answers.
  CGRect seen = CGRectInset(into.bounds, -4 * kKnob, -4 * kKnob);
  _marks.frame = CGRectIntersectsRect(all, seen) ? CGRectIntegral(CGRectIntersection(all, seen)) : CGRectZero;
  _marks.caret = caret, _marks.first = first, _marks.last = last, _marks.rects = rects;
  [_marks setNeedsDisplay];
}

// ---- The edit menu ----

- (void)_apxMenuWillShow {}
- (void)_apxMenuWillHide {}
- (UIMenuControllerArrowDirection)_apxMenuDirection { return UIMenuControllerArrowDefault; }
- (void)_apxShowMenu {
  UIResponder<UITextInput> *input = [self _apxTarget];
  UITextRange *range = input.selectedTextRange;
  UIView *into = [self _apxTextView];
  if (!range || !into.window) return;
  CGRect at = CGRectNull;
  if (!range.empty)
    for (UITextSelectionRect *r in [input selectionRectsForRange:range]) if (usable(r.rect)) at = CGRectUnion(at, r.rect);
  if (CGRectIsNull(at)) at = [input caretRectForPosition:range.start];
  if (!usable(at)) return;
  at = CGRectIntersection(at, into.bounds);
  apx_show_edit_menu(into, CGRectIsNull(at) ? into.bounds : at, input, self, ^UIMenu *(NSArray<UIMenuElement *> *suggested) {
    return [input respondsToSelector:@selector(editMenuForTextRange:suggestedActions:)] ? [input editMenuForTextRange:range suggestedActions:suggested] : nil;
  });
}

// ---- Fingers ----

- (BOOL)_apxBegin:(UIGestureRecognizer *)g at:(CGPoint)p {
  id<UITextInteractionDelegate> d = _delegate;
  if (_by || ![self _apxTarget] || !_view) return NO;
  if ([d respondsToSelector:@selector(interactionShouldBegin:atPoint:)] && ![d interactionShouldBegin:self atPoint:p]) return NO;
  _by = g;
  if ([d respondsToSelector:@selector(interactionWillBegin:)]) [d interactionWillBegin:self];
  return YES;
}
- (void)_apxEnd {
  _by = nil;
  _anchor = nil, _word = nil;
  id<UITextInteractionDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(interactionDidEnd:)]) [d interactionDidEnd:self];
}
- (void)_apxSelect:(UITextRange *)range {
  id<UITextInput> input = [self _apxTarget];
  if (!range) return;
  id<UITextInputDelegate> d = input.inputDelegate;
  [d selectionWillChange:input];
  input.selectedTextRange = range;
  [d selectionDidChange:input];
  if (d != self) [self _apxShowMarks];
}
- (void)_apxSelectFrom:(UITextPosition *)a to:(UITextPosition *)b {
  id<UITextInput> input = [self _apxTarget];
  if (!a || !b) return;
  BOOL turned = [input comparePosition:a toPosition:b] == NSOrderedDescending;
  [self _apxSelect:[input textRangeFromPosition:turned ? b : a toPosition:turned ? a : b]];
}
- (UITextRange *)_apxWordAt:(UITextPosition *)p {
  id<UITextInputTokenizer> t = [self _apxTarget].tokenizer;
  if (!p) return nil;
  return [t rangeEnclosingPosition:p withGranularity:UITextGranularityWord inDirection:UITextStorageDirectionForward]
             ?: [t rangeEnclosingPosition:p withGranularity:UITextGranularityWord inDirection:UITextStorageDirectionBackward];
}
- (void)_apxTap:(UITapGestureRecognizer *)g {
  if (g.state != UIGestureRecognizerStateEnded || ![self _apxBegin:g at:[g locationInView:_view]]) return;
  UIResponder<UITextInput> *input = [self _apxTarget];
  BOOL was = input.isFirstResponder;
  if (_textInteractionMode == UITextInteractionModeEditable && !was && input.canBecomeFirstResponder) [input becomeFirstResponder];
  UITextPosition *p = [input closestPositionToPoint:[g locationInView:[self _apxTextView]]];
  UITextRange *old = input.selectedTextRange;
  BOOL again = was && p && old.empty && _textInteractionMode == UITextInteractionModeEditable && [input comparePosition:p toPosition:old.start] == NSOrderedSame;
  if (p) [self _apxSelectFrom:p to:p];
  if (again) [self _apxShowMenu];
  else apx_hide_edit_menu();
  [self _apxEnd];
}
- (void)_apxDoubleTap:(UITapGestureRecognizer *)g {
  if (g.state != UIGestureRecognizerStateEnded || ![self _apxBegin:g at:[g locationInView:_view]]) return;
  UITextPosition *p = [[self _apxTarget] closestPositionToPoint:[g locationInView:[self _apxTextView]]];
  UITextRange *word = [self _apxWordAt:p];
  if (word) [self _apxSelect:word];
  else [self _apxSelectFrom:p to:p];
  [self _apxShowMenu];
  [self _apxEnd];
}
- (void)_apxPress:(UILongPressGestureRecognizer *)g {
  UIResponder<UITextInput> *input = [self _apxTarget];
  UITextPosition *p = [input closestPositionToPoint:[g locationInView:[self _apxTextView]]];
  BOOL edits = _textInteractionMode == UITextInteractionModeEditable;
  if (g.state == UIGestureRecognizerStateBegan) {
    if (![self _apxBegin:g at:[g locationInView:_view]]) return (void)(g.enabled = NO, g.enabled = YES);
    apx_hide_edit_menu();
    if (edits && !input.isFirstResponder && input.canBecomeFirstResponder) [input becomeFirstResponder];
    if (!edits && (_word = [self _apxWordAt:p])) [self _apxSelect:_word];
  }
  if (_by != g) return;
  if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) {
    if (edits) [self _apxSelectFrom:p to:p];
    else if (_word && p) {  // the word stays in it, whichever way the finger goes
      BOOL before = [input comparePosition:p toPosition:_word.start] == NSOrderedAscending;
      BOOL after = [input comparePosition:p toPosition:_word.end] == NSOrderedDescending;
      [self _apxSelectFrom:before ? p : _word.start to:after ? p : _word.end];
    }
  } else {
    if (g.state == UIGestureRecognizerStateEnded) [self _apxShowMenu];
    [self _apxEnd];
  }
}
// The end of the selection whose handle is there: 0 the first, 1 the last, -1 none.
- (int)_apxHandleAt:(CGPoint)p {
  if (!_marks.rects.count) return -1;
  int best = -1;
  double least = kReach;
  for (int end = 0; end < 2; end++) {
    CGPoint k = [_marks knobAt:end];
    double far = hypot(k.x - p.x, k.y - p.y);
    if (far < least) least = far, best = end;
  }
  return best;
}
- (CGPoint)_apxStart {
  UIView *v = [self _apxTextView];
  CGPoint p = [_pan locationInView:v], t = [_pan translationInView:v];
  return CGPointMake(p.x - t.x, p.y - t.y);
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
  if (g != _pan || [self _apxHandleAt:[self _apxStart]] >= 0) return YES;
  for (UIView *v = _view; v; v = v.superview)
    if ([v isKindOfClass:[UIScrollView class]] && ((UIScrollView *)v).scrollEnabled) return NO;
  return YES;
}
- (void)_apxPan:(UIPanGestureRecognizer *)g {
  id<UITextInput> input = [self _apxTarget];
  UIView *v = [self _apxTextView];
  CGPoint p = [g locationInView:v];
  if (g.state == UIGestureRecognizerStateBegan) {
    CGPoint start = [self _apxStart];
    if (![self _apxBegin:g at:[v convertPoint:start toView:_view]]) return;
    apx_hide_edit_menu();
    int end = [self _apxHandleAt:start];
    UITextRange *range = input.selectedTextRange;
    CGRect line = end == 1 ? _marks.last : _marks.first;
    _shift = end < 0 ? CGPointZero : CGPointMake(CGRectGetMidX(line) - start.x, CGRectGetMidY(line) - start.y);
    _pulls = end >= 0;
    _anchor = end < 0 ? [input closestPositionToPoint:start] : end ? range.start : range.end;
  }
  if (_by != g) return;
  if (_anchor && g.state != UIGestureRecognizerStateCancelled && g.state != UIGestureRecognizerStateFailed) {
    UITextPosition *to = [input closestPositionToPoint:CGPointMake(p.x + _shift.x, p.y + _shift.y)];
    // Pulled by a handle, one letter stays.
    if (to && (!_pulls || [input comparePosition:to toPosition:_anchor] != NSOrderedSame)) [self _apxSelectFrom:_anchor to:to];
  }
  if (g.state == UIGestureRecognizerStateBegan || g.state == UIGestureRecognizerStateChanged) return;
  if (g.state == UIGestureRecognizerStateEnded) [self _apxShowMenu];
  [self _apxEnd];
}
@end

@implementation UITextPlaceholder
- (NSArray<UITextSelectionRect *> *)rects { return @[]; }
@end

@implementation UITextChecker {
  NSMutableOrderedSet<NSString *> *_ignored;
}
static NSString *const LEARNED = @"ApxLearnedWords";
+ (NSArray<NSString *> *)availableLanguages { return @[]; }
+ (NSArray<NSString *> *)_apxLearned { return [NSUserDefaults.standardUserDefaults stringArrayForKey:LEARNED] ?: @[]; }
+ (void)learnWord:(NSString *)word { if (![self hasLearnedWord:word]) [NSUserDefaults.standardUserDefaults setObject:[self._apxLearned arrayByAddingObject:word] forKey:LEARNED]; }
+ (BOOL)hasLearnedWord:(NSString *)word { return [self._apxLearned containsObject:word]; }
+ (void)unlearnWord:(NSString *)word {
  NSMutableArray *all = [self._apxLearned mutableCopy];
  [all removeObject:word];
  [NSUserDefaults.standardUserDefaults setObject:all forKey:LEARNED];
}
- (NSRange)rangeOfMisspelledWordInString:(NSString *)s range:(NSRange)range startingAt:(NSInteger)start wrap:(BOOL)wrap language:(NSString *)language {
  apx_gap("UITextChecker: there is no dictionary, so no word is found wrong");
  return NSMakeRange(NSNotFound, 0);
}
- (NSArray<NSString *> *)guessesForWordRange:(NSRange)range inString:(NSString *)s language:(NSString *)language { return nil; }
- (NSArray<NSString *> *)completionsForPartialWordRange:(NSRange)range inString:(NSString *)s language:(NSString *)language { return nil; }
- (void)ignoreWord:(NSString *)word { if (!_ignored) _ignored = [NSMutableOrderedSet new]; [_ignored addObject:word]; }
- (NSArray<NSString *> *)ignoredWords { return _ignored.array; }
- (void)setIgnoredWords:(NSArray<NSString *> *)words { _ignored = words ? [NSMutableOrderedSet orderedSetWithArray:words] : nil; }
@end
