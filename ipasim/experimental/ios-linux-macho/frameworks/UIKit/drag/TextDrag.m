// The selected text of a text field or a text view is dragged by a press on it, and dropped at a caret that follows the
// finger. Within one view it moves, into another one it is copied (UNDOCUMENTED, as is the caret behind what was dropped).
// A drag of links and attachments is not there: a press on them opens their menu.
#import "TextDrag_Private.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#include "apx.h"

@implementation UITextDropProposal
- (instancetype)initWithDropOperation:(UIDropOperation)operation {
  if ((self = [super initWithDropOperation:operation])) _useFastSameViewOperations = YES;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  UITextDropProposal *copy = [super copyWithZone:zone];
  copy.dropAction = _dropAction;
  copy.dropProgressMode = _dropProgressMode;
  copy.useFastSameViewOperations = _useFastSameViewOperations;
  copy.dropPerformer = _dropPerformer;
  return copy;
}
@end

@interface ApxTextRequest : NSObject <UITextDragRequest, UITextDropRequest>
@property (nonatomic, strong) UITextRange *dragRange;
@property (nonatomic, strong) NSArray<UIDragItem *> *suggestedItems, *existingItems;
@property (nonatomic, getter=isSelected) BOOL selected;
@property (nonatomic, strong) id<UIDragSession> dragSession;
@property (nonatomic, strong) UITextPosition *dropPosition;
@property (nonatomic, strong) UITextDropProposal *suggestedProposal;
@property (nonatomic, getter=isSameView) BOOL sameView;
@property (nonatomic, strong) id<UIDropSession> dropSession;
@end
@implementation ApxTextRequest
@end

@interface ApxTextDrag : NSObject <UIDragInteractionDelegate, UIDropInteractionDelegate> {
 @package
  __weak ApxTextView *_view;
  __weak id<UITextDragDelegate> _dragDelegate;
  __weak id<UITextDropDelegate> _dropDelegate;
  __weak id<UITextPasteDelegate> _pasteDelegate;
  UITextDragOptions _options;
  UIDragInteraction *_drag;
  UIDropInteraction *_drop;
  BOOL _dragging, _dropping;
  NSRange _source;     // of what is dragged
  NSString *_carried;  // and its text then
  BOOL _moves, _here;  // it is to go from here; it was dropped here
  UITextCursorDropPositionAnimator *_caret;
  UITextDropProposal *_proposal;
  UITextPosition *_at;
  UITextDropEditability _lent;
}
@end
@implementation ApxTextDrag
// ---- From here ----
- (NSArray<UIDragItem *> *)dragInteraction:(UIDragInteraction *)i itemsForBeginningSession:(id<UIDragSession>)session {
  ApxTextView *v = _view;
  if (!apx_text_drags_at(v, [session locationInView:v])) return @[];
  _source = [v _apxRangeOf:v.selectedTextRange];
  _carried = [[v _apxString] substringWithRange:_source];
  UIDragItem *item = [[UIDragItem alloc] initWithItemProvider:[[NSItemProvider alloc] initWithObject:_carried]];
  item.localObject = [v.attributedText attributedSubstringFromRange:_source];
  id<UITextDragDelegate> d = _dragDelegate;
  if (![d respondsToSelector:@selector(textDraggableView:itemsForDrag:)]) return @[ item ];
  ApxTextRequest *r = [ApxTextRequest new];
  r.dragRange = v.selectedTextRange;
  r.suggestedItems = @[ item ];
  r.existingItems = session.items ?: @[];
  r.selected = YES;
  r.dragSession = session;
  return [d textDraggableView:v itemsForDrag:r] ?: @[];
}
- (NSArray<NSValue *> *)_apxLines:(NSRange)range {  // what can be seen of them
  ApxTextView *v = _view;
  NSMutableArray *lines = [NSMutableArray array];
  for (UITextSelectionRect *r in [v selectionRectsForRange:[v _apxRange:range]]) {
    CGRect seen = CGRectIntersection(r.rect, v.bounds);
    if (!CGRectIsEmpty(seen)) [lines addObject:@(seen)];
  }
  return lines;
}
- (UITargetedDragPreview *)_apxPicture:(NSRange)range {
  ApxTextView *v = _view;
  NSArray *lines = [self _apxLines:range];
  if (!lines.count || !v.window) return nil;
  UIDragPreviewParameters *shape = [[UIDragPreviewParameters alloc] initWithTextLineRects:lines];
  CGRect all = shape.visiblePath.bounds;
  UIDragPreviewTarget *there = [[UIDragPreviewTarget alloc] initWithContainer:v center:CGPointMake(CGRectGetMidX(all), CGRectGetMidY(all))];
  return [[UITargetedDragPreview alloc] initWithView:v parameters:shape target:there];
}
- (UITargetedDragPreview *)dragInteraction:(UIDragInteraction *)i previewForLiftingItem:(UIDragItem *)item session:(id<UIDragSession>)session {
  id<UITextDragDelegate> d = _dragDelegate;
  UITargetedDragPreview *p = nil;
  if ([d respondsToSelector:@selector(textDraggableView:dragPreviewForLiftingItem:session:)])
    p = [d textDraggableView:_view dragPreviewForLiftingItem:item session:session];
  return p ?: [self _apxPicture:_source];
}
- (void)dragInteraction:(UIDragInteraction *)i willAnimateLiftWithAnimator:(id<UIDragAnimating>)animator session:(id<UIDragSession>)session {
  id<UITextDragDelegate> d = _dragDelegate;
  if ([d respondsToSelector:@selector(textDraggableView:willAnimateLiftWithAnimator:session:)])
    [d textDraggableView:_view willAnimateLiftWithAnimator:animator session:session];
}
- (void)dragInteraction:(UIDragInteraction *)i sessionWillBegin:(id<UIDragSession>)session {
  _dragging = YES;
  _moves = _here = NO;
  id<UITextDragDelegate> d = _dragDelegate;
  if ([d respondsToSelector:@selector(textDraggableView:dragSessionWillBegin:)]) [d textDraggableView:_view dragSessionWillBegin:session];
}
- (BOOL)dragInteraction:(UIDragInteraction *)i sessionAllowsMoveOperation:(id<UIDragSession>)session { return [_view _apxMayEdit]; }
- (void)dragInteraction:(UIDragInteraction *)i session:(id<UIDragSession>)session didEndWithOperation:(UIDropOperation)operation {
  _dragging = NO;
  _moves = operation == UIDropOperationMove;
  id<UITextDragDelegate> d = _dragDelegate;
  if ([d respondsToSelector:@selector(textDraggableView:dragSessionDidEnd:withOperation:)])
    [d textDraggableView:_view dragSessionDidEnd:session withOperation:operation];
}
- (void)dragInteraction:(UIDragInteraction *)i sessionDidTransferItems:(id<UIDragSession>)session {
  ApxTextView *v = _view;
  if (!_moves || _here) return;  // here: performDrop: has moved it
  if (NSMaxRange(_source) <= [v _apxString].length && [[[v _apxString] substringWithRange:_source] isEqual:_carried])
    apx_text_put(v, _source, [NSAttributedString new], NO);
}
// ---- To here ----
- (ApxTextRequest *)_apxAsk:(id<UIDropSession>)session {
  ApxTextView *v = _view;
  ApxTextRequest *r = [ApxTextRequest new];
  r.dropSession = session;
  r.dropPosition = _at ?: [v closestPositionToPoint:[session locationInView:v]] ?: v.endOfDocument;
  r.sameView = _dragging;
  r.suggestedProposal = [[UITextDropProposal alloc] initWithDropOperation:_dragging && session.allowsMoveOperation ? UIDropOperationMove : UIDropOperationCopy];
  return r;
}
- (BOOL)dropInteraction:(UIDropInteraction *)i canHandleSession:(id<UIDropSession>)session {
  ApxTextView *v = _view;
  NSMutableArray *providers = [NSMutableArray array];
  for (UIDragItem *item in session.items) [providers addObject:item.itemProvider];
  if (!apx_text_takes(v, providers)) return NO;
  if ([v _apxMayEdit] || _lent) return YES;
  id<UITextDropDelegate> d = _dropDelegate;
  if ([d respondsToSelector:@selector(textDroppableView:willBecomeEditableForDrop:)])
    _lent = [d textDroppableView:v willBecomeEditableForDrop:[self _apxAsk:session]];
  if (_lent == UITextDropEditabilityYes && [v isKindOfClass:UITextView.class]) ((UITextView *)v).editable = YES;
  return _lent != UITextDropEditabilityNo;
}
- (void)dropInteraction:(UIDropInteraction *)i sessionDidEnter:(id<UIDropSession>)session {
  _dropping = YES;
  id<UITextDropDelegate> d = _dropDelegate;
  if ([d respondsToSelector:@selector(textDroppableView:dropSessionDidEnter:)]) [d textDroppableView:_view dropSessionDidEnter:session];
}
- (UIDropProposal *)dropInteraction:(UIDropInteraction *)i sessionDidUpdate:(id<UIDropSession>)session {
  ApxTextView *v = _view;
  id<UITextDropDelegate> d = _dropDelegate;
  if ([d respondsToSelector:@selector(textDroppableView:dropSessionDidUpdate:)]) [d textDroppableView:v dropSessionDidUpdate:session];
  UITextPosition *at = [v closestPositionToPoint:[session locationInView:v]] ?: v.endOfDocument;
  BOOL first = !_caret, moved = !_at || [v comparePosition:at toPosition:_at] != NSOrderedSame;
  _at = at;
  if (moved || !_proposal) {
    ApxTextRequest *r = [self _apxAsk:session];
    _proposal = [d respondsToSelector:@selector(textDroppableView:proposalForDrop:)] ? [d textDroppableView:v proposalForDrop:r] : nil;
    _proposal = _proposal ?: r.suggestedProposal;
  }
  BOOL takes = _proposal.operation == UIDropOperationCopy || _proposal.operation == UIDropOperationMove;
  if (first) {
    _caret = [[UITextCursorDropPositionAnimator alloc] initWithTextCursorView:[UIStandardTextCursorView new] textInput:v];
    [v addSubview:_caret.cursorView];
  }
  if (moved || first) [_caret placeCursorAtPosition:_at animated:!first];
  [_caret setCursorVisible:takes && _proposal.dropAction == UITextDropActionInsert animated:!first];
  return _proposal;
}
- (void)_apxForget {
  [_caret.cursorView removeFromSuperview];
  _caret = nil;
  _at = nil;
}
- (void)dropInteraction:(UIDropInteraction *)i sessionDidExit:(id<UIDropSession>)session {
  [self _apxForget];
  _proposal = nil;
  _dropping = NO;
  id<UITextDropDelegate> d = _dropDelegate;
  if ([d respondsToSelector:@selector(textDroppableView:dropSessionDidExit:)]) [d textDroppableView:_view dropSessionDidExit:session];
}
- (void)dropInteraction:(UIDropInteraction *)i performDrop:(id<UIDropSession>)session {
  ApxTextView *v = _view;
  id<UITextDropDelegate> d = _dropDelegate;
  ApxTextRequest *r = [self _apxAsk:session];
  r.suggestedProposal = _proposal ?: r.suggestedProposal;
  UITextDropProposal *p = r.suggestedProposal;
  if ([d respondsToSelector:@selector(textDroppableView:willPerformDrop:)]) [d textDroppableView:v willPerformDrop:r];
  [_caret.cursorView removeFromSuperview];
  _here = _dragging;
  if (p.dropPerformer == UITextDropPerformerDelegate) return;
  NSRange all = NSMakeRange(0, [v _apxString].length), to = NSMakeRange([v _apxIndexOf:r.dropPosition], 0);
  if (p.dropAction == UITextDropActionReplaceAll) to = all;
  else if (p.dropAction == UITextDropActionReplaceSelection) to = [v _apxRangeOf:v.selectedTextRange];
  BOOL lent = _lent != UITextDropEditabilityNo;
  NSRange from = [v _apxClamp:_source];
  // A move takes the text out first, so that a limit on the length does not count it twice. When it is then not taken in
  // where it goes, it comes back to where it was.
  void (^back)(BOOL) = nil;
  if (_dragging && p.dropAction == UITextDropActionInsert) {
    if (to.location >= from.location && to.location <= NSMaxRange(from)) return;  // into itself
    if (p.operation == UIDropOperationMove) {
      id text = [v isKindOfClass:UITextView.class] ? (id)[v.attributedText attributedSubstringFromRange:from] : [[v _apxString] substringWithRange:from];
      if (!apx_text_put(v, from, [NSAttributedString new], lent)) return;
      __weak ApxTextView *weak = v;
      back = ^(BOOL put) {
        ApxTextView *view = weak;
        if (put || !view) return;
        NSUInteger at = [view _apxClamp:NSMakeRange(from.location, 0)].location;  // time may have passed
        [view _apxReplace:NSMakeRange(at, 0) with:text];
        [view _apxSelect:NSMakeRange(at, from.length)];
      };
      if (to.location > from.location) to.location -= from.length;
    }
  }
  NSMutableArray *providers = [NSMutableArray array], *locals = [NSMutableArray array];
  for (UIDragItem *item in session.items) {
    [providers addObject:item.itemProvider];
    id local = item.localObject;
    // Without the fast way, the data is what counts.
    if (_dragging && !p.useFastSameViewOperations) local = nil;
    [locals addObject:local ?: NSNull.null];
  }
  if (_dragging && p.useFastSameViewOperations && session.items.count == 1 && [locals[0] isKindOfClass:NSAttributedString.class]) {
    BOOL put = apx_text_put(v, to, locals[0], lent);
    if (back) back(put);
    return;
  }
  apx_text_paste(v, providers, locals, to, lent, back);
}
- (UITargetedDragPreview *)dropInteraction:(UIDropInteraction *)i previewForDroppingItem:(UIDragItem *)item withDefault:(UITargetedDragPreview *)standard {
  ApxTextView *v = _view;
  id<UITextDropDelegate> d = _dropDelegate;
  CGRect caret = [v caretRectForPosition:v.selectedTextRange.start];
  if (_at || _dragging)  // to where the text is now
    standard = [standard retargetedPreviewWithTarget:[[UIDragPreviewTarget alloc] initWithContainer:v center:CGPointMake(CGRectGetMidX(caret), CGRectGetMidY(caret))]];
  if ([d respondsToSelector:@selector(textDroppableView:previewForDroppingAllItemsWithDefault:)])
    return [d textDroppableView:v previewForDroppingAllItemsWithDefault:standard] ?: standard;
  return standard;
}
- (void)dropInteraction:(UIDropInteraction *)i sessionDidEnd:(id<UIDropSession>)session {
  [self _apxForget];
  _proposal = nil;
  _dropping = NO;
  _lent = UITextDropEditabilityNo;
  id<UITextDropDelegate> d = _dropDelegate;
  if ([d respondsToSelector:@selector(textDroppableView:dropSessionDidEnd:)]) [d textDroppableView:_view dropSessionDidEnd:session];
}
@end

static ApxTextDrag *of(ApxTextView *view) {
  static char key;
  ApxTextDrag *t = objc_getAssociatedObject(view, &key);
  if (t) return t;
  t = [ApxTextDrag new];
  t->_view = view;
  objc_setAssociatedObject(view, &key, t, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  return t;
}
BOOL apx_text_drags_at(ApxTextView *view, CGPoint point) {
  ApxTextDrag *t = of(view);
  if (!view || (t->_drag ? !t->_drag.enabled : !UIDragInteraction.enabledByDefault) || view.secureTextEntry || view.selectedTextRange.empty) return NO;
  for (UITextSelectionRect *r in [view selectionRectsForRange:view.selectedTextRange]) if (CGRectContainsPoint(r.rect, point)) return YES;
  return NO;
}

// Both interactions are made when there is something to drag or a drag comes by, or when the app asks for them.
#define TEXT_DRAG                                                                                                              \
  -(id<UITextDragDelegate>)textDragDelegate { return of((id)self)->_dragDelegate; }                                             \
  -(void)setTextDragDelegate : (id<UITextDragDelegate>)d { of((id)self)->_dragDelegate = d; }                                   \
  -(UIDragInteraction *)textDragInteraction {                                                                                  \
    ApxTextDrag *t = of((id)self);                                                                                             \
    if (!t->_drag) [self addInteraction:t->_drag = [[UIDragInteraction alloc] initWithDelegate:t]];                            \
    return t->_drag;                                                                                                           \
  }                                                                                                                            \
  -(BOOL)isTextDragActive { return of((id)self)->_dragging; }                                                                  \
  -(UITextDragOptions)textDragOptions { return of((id)self)->_options; }                                                       \
  -(void)setTextDragOptions : (UITextDragOptions)options {                                                                     \
    if (options) apx_gap("textDragOptions: dragged text keeps its color");                                                     \
    of((id)self)->_options = options;                                                                                          \
  }                                                                                                                            \
  -(id<UITextDropDelegate>)textDropDelegate { return of((id)self)->_dropDelegate; }                                             \
  -(void)setTextDropDelegate : (id<UITextDropDelegate>)d { of((id)self)->_dropDelegate = d; }                                   \
  -(UIDropInteraction *)textDropInteraction {                                                                                  \
    ApxTextDrag *t = of((id)self);                                                                                             \
    if (!t->_drop) [self addInteraction:t->_drop = [[UIDropInteraction alloc] initWithDelegate:t]];                            \
    return t->_drop;                                                                                                           \
  }                                                                                                                            \
  -(BOOL)isTextDropActive { return of((id)self)->_dropping; }                                                                  \
  -(id<UITextPasteDelegate>)pasteDelegate { return of((id)self)->_pasteDelegate; }                                              \
  -(void)setPasteDelegate : (id<UITextPasteDelegate>)d { of((id)self)->_pasteDelegate = d; }                                    \
  -(void)pasteItemProviders : (NSArray<NSItemProvider *> *)providers {                                                         \
    ApxTextView *v = (id)self;                                                                                                 \
    apx_text_paste(v, providers, nil, [v _apxRangeOf:v.selectedTextRange], NO, nil);                                           \
  }
@implementation UITextView (UITextDragAndDrop)
TEXT_DRAG
@end
@implementation UITextField (UITextDragAndDrop)
TEXT_DRAG
@end

// ---- Pictures of text ----
@implementation UITextDragPreviewRenderer {
  NSRange _glyphs;
  BOOL _known;
  CGRect _first, _body, _last;
  UIImage *_image;
}
- (instancetype)initWithLayoutManager:(NSLayoutManager *)layout range:(NSRange)range { return [self initWithLayoutManager:layout range:range unifyRects:NO]; }
- (instancetype)initWithLayoutManager:(NSLayoutManager *)layout range:(NSRange)range unifyRects:(BOOL)unify {
  if ((self = [super init])) {
    _layoutManager = layout;
    NSUInteger n = layout.textStorage.length;
    range.location = MIN(range.location, n);
    range.length = MIN(range.length, n - range.location);
    _glyphs = [layout glyphRangeForCharacterRange:range actualCharacterRange:NULL];
    NSTextContainer *box = _glyphs.length ? [layout textContainerForGlyphAtIndex:_glyphs.location effectiveRange:NULL] : nil;
    NSMutableArray<NSValue *> *lines = [NSMutableArray array];
    if (box)
      [layout enumerateEnclosingRectsForGlyphRange:_glyphs withinSelectedGlyphRange:NSMakeRange(NSNotFound, 0) inTextContainer:box
                                        usingBlock:^(CGRect r, BOOL *stop) { [lines addObject:@(r)]; }];
    // UNDOCUMENTED: the rectangles are in the text container, those that there are none of are empty, and unified
    // means that all lines are the body.
    CGRect body = CGRectNull;
    for (NSUInteger i = 0; i < lines.count; i++) {
      CGRect r = lines[i].CGRectValue;
      if (unify || (i && i + 1 < lines.count)) body = CGRectUnion(body, r);
      else if (!i) _first = r;
      else _last = r;
    }
    _body = CGRectIsNull(body) ? CGRectZero : body;
  }
  return self;
}
- (void)adjustFirstLineRect:(CGRect *)first bodyRect:(CGRect *)body lastLineRect:(CGRect *)last textOrigin:(CGPoint)origin {}
- (void)_apxAdjust {
  if (_known) return;
  _known = YES;
  [self adjustFirstLineRect:&_first bodyRect:&_body lastLineRect:&_last textOrigin:CGPointZero];
}
- (CGRect)firstLineRect { [self _apxAdjust]; return _first; }
- (CGRect)bodyRect { [self _apxAdjust]; return _body; }
- (CGRect)lastLineRect { [self _apxAdjust]; return _last; }
- (UIImage *)image {
  if (_image) return _image;
  [self _apxAdjust];
  UIBezierPath *shape = [UIBezierPath bezierPath];
  CGRect rects[] = {_first, _body, _last}, all = CGRectNull;
  for (int i = 0; i < 3; i++) {
    if (CGRectIsEmpty(rects[i])) continue;
    [shape appendPath:[UIBezierPath bezierPathWithRect:rects[i]]];
    all = CGRectUnion(all, rects[i]);
  }
  if (CGRectIsNull(all) || all.size.width > 8192 || all.size.height > 8192) return _image = [UIImage new];
  return _image = [[[UIGraphicsImageRenderer alloc] initWithSize:all.size] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    CGContextTranslateCTM(c.CGContext, -all.origin.x, -all.origin.y);
    [shape addClip];
    [self->_layoutManager drawBackgroundForGlyphRange:self->_glyphs atPoint:CGPointZero];
    [self->_layoutManager drawGlyphsForGlyphRange:self->_glyphs atPoint:CGPointZero];
  }];
}
@end
