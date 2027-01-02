// The caret, the highlight and the handles of a selection as views, for text that an app lays out itself; the magnifier;
// and the caret that shows where a drop goes. Carets do not blink here, as in the kit's own text.
#import <UIKit/UIKit.h>
#include <math.h>
#include "apx.h"

@implementation UIStandardTextCursorView
@synthesize blinking = _blinking;
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.userInteractionEnabled = NO;
    [self tintColorDidChange];
    self.layer.cornerRadius = 1;
  }
  return self;
}
- (void)tintColorDidChange {
  [super tintColorDidChange];
  self.backgroundColor = self.tintColor;
}
- (void)resetBlinkAnimation {}
@end

@interface ApxHighlightView : UIView <UITextSelectionHighlightView>
@end
@implementation ApxHighlightView
@synthesize selectionRects = _selectionRects;
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) self.userInteractionEnabled = NO;
  return self;
}
- (void)setSelectionRects:(NSArray<UITextSelectionRect *> *)rects {
  _selectionRects = rects;
  NSMutableArray<UIView *> *old = [self.subviews mutableCopy];
  CGPoint o = self.frame.origin;
  CGRect seen = CGRectInset(self.superview.bounds, -20, -20);
  NSUInteger n = 0;
  for (UITextSelectionRect *r in rects) {  // no more views than lines that can be seen
    CGRect line = CGRectIntersection(r.rect, seen);
    if (CGRectIsEmpty(line) || n > 500) continue;
    UIView *v = n < old.count ? old[n] : [UIView new];
    if (!v.superview) [self addSubview:v];
    v.frame = CGRectOffset(line, -o.x, -o.y);
    v.backgroundColor = [self.tintColor colorWithAlphaComponent:0.2];
    n++;
  }
  for (NSUInteger i = n; i < old.count; i++) [old[i] removeFromSuperview];
}
@end

static const double kKnob = 5;
@interface ApxHandleView : UIView <UITextSelectionHandleView>
@end
@implementation ApxHandleView
@synthesize direction = _direction, customShape = _customShape;
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.opaque = NO;
    self.backgroundColor = UIColor.clearColor;
    self.userInteractionEnabled = NO;
    self.contentMode = UIViewContentModeRedraw;
  }
  return self;
}
- (BOOL)isVertical { return _direction == NSDirectionalRectEdgeTop || _direction == NSDirectionalRectEdgeBottom; }
- (void)setDirection:(NSDirectionalRectEdge)direction {
  _direction = direction;
  [self setNeedsDisplay];
}
- (void)setCustomShape:(UIBezierPath *)shape {
  _customShape = shape;
  [self setNeedsDisplay];
}
- (BOOL)_apxFirst { return _direction == NSDirectionalRectEdgeLeading || _direction == NSDirectionalRectEdgeTop; }
- (CGRect)preferredFrameForRect:(CGRect)r {  // of the line at that end: a knob above or below it
  double x = CGRectGetMidX(r);
  return CGRectMake(x - kKnob, [self _apxFirst] ? r.origin.y - 2 * kKnob : r.origin.y, 2 * kKnob, r.size.height + 2 * kKnob);
}
- (void)drawRect:(CGRect)dirty {
  [self.tintColor setFill];
  if (_customShape) return [_customShape fill];
  CGSize s = self.bounds.size;
  double top = [self _apxFirst] ? 2 * kKnob : 0;
  UIRectFill(CGRectMake(s.width / 2 - 1, top ? top - kKnob : 0, 2, s.height - kKnob));
  [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(s.width / 2 - kKnob, top ? 0 : s.height - 2 * kKnob, 2 * kKnob, 2 * kKnob)] fill];
}
@end

@implementation UITextSelectionDisplayInteraction {
  BOOL _asked;
}
@synthesize view = _view;
- (instancetype)initWithTextInput:(id<UITextInput>)input delegate:(id<UITextSelectionDisplayInteractionDelegate>)delegate {
  if ((self = [super init])) {
    _textInput = input;
    _delegate = delegate;
    _cursorView = [UIStandardTextCursorView new];
    _highlightView = [ApxHighlightView new];
    ApxHandleView *first = [ApxHandleView new], *last = [ApxHandleView new];
    first.direction = NSDirectionalRectEdgeLeading;
    last.direction = NSDirectionalRectEdgeTrailing;
    _handleViews = @[ first, last ];
  }
  return self;
}
- (NSArray<UIView *> *)_apxViews { return [@[ (UIView *)_highlightView, _cursorView ] arrayByAddingObjectsFromArray:_handleViews ?: @[]]; }
- (void)willMoveToView:(UIView *)view {
  for (UIView *v in [self _apxViews]) [v removeFromSuperview];
}
- (void)didMoveToView:(UIView *)view {
  _view = view;
  [self setNeedsSelectionUpdate];
}
- (void)setActivated:(BOOL)on {
  _activated = on;
  [self setNeedsSelectionUpdate];
}
- (void)setCursorView:(UIView<UITextCursorView> *)view {
  [_cursorView removeFromSuperview];
  _cursorView = view ?: [UIStandardTextCursorView new];
  [self setNeedsSelectionUpdate];
}
- (void)setHighlightView:(UIView<UITextSelectionHighlightView> *)view {
  [_highlightView removeFromSuperview];
  _highlightView = view ?: [ApxHighlightView new];
  [self setNeedsSelectionUpdate];
}
- (void)setHandleViews:(NSArray<UIView<UITextSelectionHandleView> *> *)views {
  for (UIView *v in _handleViews) [v removeFromSuperview];
  _handleViews = [views copy];
  [self setNeedsSelectionUpdate];
}
- (void)setNeedsSelectionUpdate {
  if (_asked) return;
  _asked = YES;
  __weak UITextSelectionDisplayInteraction *weak = self;
  dispatch_async(dispatch_get_main_queue(), ^{ [weak layoutManagedSubviews]; });
}
static BOOL usable(CGRect r) { return !CGRectIsNull(r) && isfinite(r.origin.x + r.origin.y + r.size.width + r.size.height) && r.size.height > 0; }
- (void)layoutManagedSubviews {
  _asked = NO;
  id<UITextInput> input = _textInput;
  id<UITextSelectionDisplayInteractionDelegate> d = _delegate;
  UIView *view = _view;
  UITextRange *range = _activated && view ? input.selectedTextRange : nil;
  UIView *text = [input respondsToSelector:@selector(textInputView)] ? input.textInputView : nil;
  text = text ?: [(id)input isKindOfClass:UIView.class] ? (UIView *)input : view;
  UIView *below = [d respondsToSelector:@selector(selectionContainerViewBelowTextForSelectionDisplayInteraction:)]
                      ? [d selectionContainerViewBelowTextForSelectionDisplayInteraction:self] : nil;
  UIView *into = below ?: view;
  if (range)
    for (UIView *v in [self _apxViews]) {
      if (v.superview == into) continue;
      // Without a view below the text the highlight is at least behind the app's subviews.
      if (v == (UIView *)_highlightView) [into insertSubview:v atIndex:0];
      else [into addSubview:v];
    }
  CGRect caret = range.empty ? [input caretRectForPosition:range.start] : CGRectNull;
  BOOL shows = range && range.empty && usable(caret);
  _cursorView.hidden = !shows;
  if (shows) {
    caret = [into convertRect:caret fromView:text];
    _cursorView.frame = CGRectMake(caret.origin.x, caret.origin.y, MAX(2, caret.size.width), caret.size.height);
    [_cursorView resetBlinkAnimation];
  }
  BOOL some = range && !range.empty;
  _highlightView.hidden = !some;
  if (some) {
    _highlightView.frame = [into convertRect:text.bounds fromView:text];
    _highlightView.bounds = text.bounds;  // so that the rectangles are the text's
    _highlightView.selectionRects = [input selectionRectsForRange:range] ?: @[];
  }
  for (NSUInteger i = 0; i < _handleViews.count; i++) {
    UIView<UITextSelectionHandleView> *h = _handleViews[i];
    BOOL first = h.direction == NSDirectionalRectEdgeLeading || h.direction == NSDirectionalRectEdgeTop;
    CGRect r = some ? [input caretRectForPosition:first ? range.start : range.end] : CGRectNull;
    h.hidden = !some || !usable(r);
    if (!h.hidden) h.frame = [h preferredFrameForRect:[into convertRect:r fromView:text]];
  }
}
@end

// ---- The magnifier ----
@implementation UITextLoupeSession {
  UIView *_lens;
  __weak UIView *_over;
}
// UNDOCUMENTED: its size and how much larger things are in it.
static const CGSize kLens = {120, 44};
static const double kLarger = 1.25, kAbove = 20;
+ (instancetype)beginLoupeSessionAtPoint:(CGPoint)point fromSelectionWidgetView:(UIView *)widget inView:(UIView *)view {
  if (!view.window) return nil;
  UITextLoupeSession *s = [self alloc];
  s = [s _apxInitOver:view];
  [s moveToPoint:point withCaretRect:widget ? [view convertRect:widget.bounds fromView:widget] : (CGRect){point, CGSizeZero} trackingCaret:NO];
  return s;
}
- (instancetype)_apxInitOver:(UIView *)view __attribute__((objc_method_family(init))) {
  if ((self = [super init])) {
    _over = view;
    _lens = [[UIView alloc] initWithFrame:(CGRect){CGPointZero, kLens}];
    _lens.userInteractionEnabled = NO;
    _lens.clipsToBounds = YES;
    _lens.layer.cornerRadius = kLens.height / 2;
    _lens.layer.borderWidth = 1;
    _lens.layer.borderColor = UIColor.separatorColor.CGColor;
    _lens.backgroundColor = UIColor.systemBackgroundColor;
  }
  return self;
}
- (void)moveToPoint:(CGPoint)point withCaretRect:(CGRect)caret trackingCaret:(BOOL)tracks {
  UIView *view = _over;
  UIWindow *window = view.window;
  if (!window || !_lens) return;
  CGPoint middle = caret.size.height > 0 ? CGPointMake(tracks ? CGRectGetMidX(caret) : point.x, CGRectGetMidY(caret)) : point;
  CGSize part = CGSizeMake(kLens.width / kLarger, kLens.height / kLarger);
  UIView *picture = [view resizableSnapshotViewFromRect:CGRectMake(middle.x - part.width / 2, middle.y - part.height / 2, part.width, part.height)
                                     afterScreenUpdates:NO withCapInsets:UIEdgeInsetsZero];
  for (UIView *v in _lens.subviews) [v removeFromSuperview];
  picture.frame = _lens.bounds;
  if (picture) [_lens addSubview:picture];
  if (_lens.superview != window) [window addSubview:_lens];
  CGPoint at = [view convertPoint:CGPointMake(middle.x, MIN(caret.size.height > 0 ? caret.origin.y : point.y, point.y)) toView:nil];
  CGRect room = window.bounds;
  double x = fmax(kLens.width / 2, fmin(at.x, room.size.width - kLens.width / 2));
  double y = at.y - kAbove - kLens.height / 2;
  _lens.center = CGPointMake(x, fmax(kLens.height / 2 + window.safeAreaInsets.top, y));
}
- (void)invalidate {
  [_lens removeFromSuperview];
  _lens = nil;
}
- (void)dealloc {
  UIView *lens = _lens;
  if (lens) dispatch_async(dispatch_get_main_queue(), ^{ [lens removeFromSuperview]; });
}
@end

// ---- The caret of a drop ----
@implementation UITextCursorDropPositionAnimator {
  NSMutableArray<dispatch_block_t> *_along, *_after;
}
- (instancetype)initWithTextCursorView:(UIView<UITextCursorView> *)cursor textInput:(UIView<UITextInput> *)input {
  if ((self = [super init])) {
    _cursorView = cursor;
    _textInput = input;
    _along = [NSMutableArray array];
    _after = [NSMutableArray array];
  }
  return self;
}
- (void)animateAlongsideChanges:(void (^)(void))animation completion:(void (^)(void))completion {  // of the next change
  if (animation) [_along addObject:[animation copy]];
  if (completion) [_after addObject:[completion copy]];
}
- (void)_apxChange:(void (^)(void))change animated:(BOOL)animated {
  NSArray<dispatch_block_t> *along = [_along copy], *after = [_after copy];
  [_along removeAllObjects];
  [_after removeAllObjects];
  void (^all)(void) = ^{
    change();
    for (dispatch_block_t b in along) b();
  };
  void (^done)(BOOL) = ^(BOOL finished) { for (dispatch_block_t b in after) b(); };
  if (animated) return [UIView animateWithDuration:0.1 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:all completion:done];
  all();
  done(YES);
}
- (void)setCursorVisible:(BOOL)visible animated:(BOOL)animated {
  UIView *cursor = _cursorView;
  if (cursor.alpha == (visible ? 1 : 0) && !_along.count && !_after.count) return;
  [self _apxChange:^{ cursor.alpha = visible ? 1 : 0; } animated:animated];
}
- (void)placeCursorAtPosition:(UITextPosition *)position animated:(BOOL)animated {
  UIView<UITextInput> *input = _textInput;
  UIView *cursor = _cursorView;
  CGRect r = position ? [input caretRectForPosition:position] : CGRectNull;
  if (!usable(r)) return;
  UIView *from = [input respondsToSelector:@selector(textInputView)] ? input.textInputView ?: input : input;
  r = [cursor.superview ?: input convertRect:r fromView:from];
  [self _apxChange:^{ cursor.frame = CGRectMake(r.origin.x, r.origin.y, MAX(2, r.size.width), r.size.height); } animated:animated];
}
@end
