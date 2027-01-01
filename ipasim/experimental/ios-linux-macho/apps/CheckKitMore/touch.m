// Text that is dragged and pasted, what a drag opens, the pencil, the band, and a selection drawn for an app's own text.
#import "more.h"

@interface TextDropPage : Page <UITextViewDelegate, UITextDragDelegate, UITextDropDelegate, UITextPasteDelegate>
@end
@implementation TextDropPage {
  UITextView *_from, *_to;
  UITextField *_field;
  int _refuses;  // 1: what is put into the first text, 2: also when it goes by way of the pasteboard's types
}
- (void)viewDidLoad {
  [super viewDidLoad];
  _from = [[UITextView alloc] initWithFrame:CGRectMake(20, 100, 300, 60)];
  _to = [[UITextView alloc] initWithFrame:CGRectMake(20, 180, 300, 90)];
  _field = [[UITextField alloc] initWithFrame:CGRectMake(20, 290, 300, 40)];
  for (UITextView *v in @[ _from, _to ]) {
    v.font = [UIFont systemFontOfSize:20];
    v.backgroundColor = UIColor.secondarySystemBackgroundColor;
    [self.view addSubview:v];
  }
  _field.borderStyle = UITextBorderStyleRoundedRect;
  [self.view addSubview:_field];
  _from.text = @"one two three";
  _to.text = @"kept";
  _to.editable = NO;
  _from.textDragDelegate = self;
  _from.delegate = self;
  _to.textDropDelegate = self;
  _to.pasteDelegate = self;
  __weak TextDropPage *weak = self;
  UIButton *opens = [self button:@"Opens" at:CGRectMake(20, 360, 120, 44) does:^{ say(@"opened"); }];
  opens.springLoaded = YES;
  CHECK(opens.springLoaded && !_field.textDragActive && !_field.textDropActive, "as documented at first");
  [self button:@"Second" at:CGRectMake(160, 360, 120, 44) does:^{
    TextDropPage *me = weak;
    [me->_from becomeFirstResponder];
    me->_from.selectedRange = [me->_from.text rangeOfString:@"two"];
    CGRect r = [me->_from convertRect:[me->_from firstRectForRange:me->_from.selectedTextRange] toView:nil];
    say(@"at %d %d", (int)(CGRectGetMidX(r) * 2), (int)(CGRectGetMidY(r) * 2));
  }];
  [self button:@"Paste" at:CGRectMake(20, 420, 120, 44) does:^{
    TextDropPage *me = weak;
    UIPasteboard.generalPasteboard.string = @"pasted";
    me->_to.editable = YES;
    me->_to.selectedRange = NSMakeRange(0, 0);
    [me->_to paste:nil];
    after(0.2, ^{ say(@"now %@", me->_to.text); });
  }];
  [self button:@"Texts" at:CGRectMake(160, 420, 120, 44) does:^{
    TextDropPage *me = weak;
    say(@"texts [%@] [%@] [%@]", me->_from.text, me->_to.text, me->_field.text);
  }];
  [self button:@"Refuse" at:CGRectMake(20, 480, 120, 44) does:^{
    TextDropPage *me = weak;
    me->_refuses = (me->_refuses + 1) % 3;
    me->_from.textDropDelegate = me->_refuses == 2 ? me : nil;
    say(@"refuses %d", me->_refuses);
  }];
  UITextDropProposal *p = [[UITextDropProposal alloc] initWithDropOperation:UIDropOperationCopy];
  CHECK(p.useFastSameViewOperations && p.dropAction == UITextDropActionInsert && p.dropPerformer == UITextDropPerformerView, "a proposal");
}
- (BOOL)textView:(UITextView *)v shouldChangeTextInRange:(NSRange)r replacementText:(NSString *)text {
  if (!_refuses || !text.length) return YES;
  say(@"refused %@", text);
  return NO;
}
- (NSArray<UIDragItem *> *)textDraggableView:(UIView<UITextDraggable> *)view itemsForDrag:(id<UITextDragRequest>)r {
  say(@"drags %@", [view textInRange:r.dragRange]);
  return r.suggestedItems;
}
- (void)textDraggableView:(UIView<UITextDraggable> *)view dragSessionDidEnd:(id<UIDragSession>)session withOperation:(UIDropOperation)operation {
  say(@"drag ended %lu", (unsigned long)operation);
}
- (UITextDropEditability)textDroppableView:(UIView<UITextDroppable> *)view willBecomeEditableForDrop:(id<UITextDropRequest>)drop {
  return UITextDropEditabilityTemporary;
}
- (UITextDropProposal *)textDroppableView:(UIView<UITextDroppable> *)view proposalForDrop:(id<UITextDropRequest>)drop {
  if (view == _from) {
    UITextDropProposal *move = [[UITextDropProposal alloc] initWithDropOperation:UIDropOperationMove];
    move.useFastSameViewOperations = NO;
    return move;
  }
  if (drop.sameView) say(@"FAIL it is another view");
  UITextDropProposal *p = [[UITextDropProposal alloc] initWithDropOperation:UIDropOperationCopy];
  p.dropAction = UITextDropActionReplaceAll;
  return p;
}
- (void)textPasteConfigurationSupporting:(id<UITextPasteConfigurationSupporting>)view transformPasteItem:(id<UITextPasteItem>)item {
  [item.itemProvider loadObjectOfClass:NSString.class completionHandler:^(id text, NSError *error) { [item setStringResult:[text uppercaseString]]; }];
}
@end

@interface PencilPage : Page <UIPencilInteractionDelegate>
@end
@implementation PencilPage {
  NSMutableArray<UIView *> *_boxes;
}
- (void)viewDidLoad {
  [super viewDidLoad];
  UIView *pad = [[UIView alloc] initWithFrame:CGRectMake(20, 100, 320, 400)];
  pad.backgroundColor = UIColor.secondarySystemBackgroundColor;
  [self.view addSubview:pad];
  [pad addInteraction:[[UIPencilInteraction alloc] initWithDelegate:self]];
  _boxes = [NSMutableArray array];
  for (int i = 0; i < 6; i++) {
    UIView *box = [[UIView alloc] initWithFrame:CGRectMake(20 + 100 * (i % 3), 40 + 100 * (i / 3), 60, 60)];
    box.backgroundColor = hue(i / 6.0);
    [pad addSubview:box];
    [_boxes addObject:box];
  }
  __block int moves = 0;
  UIBandSelectionInteraction *band = [[UIBandSelectionInteraction alloc] initWithSelectionHandler:^(UIBandSelectionInteraction *b) {
    if (b.state == UIBandSelectionInteractionStateBegan) moves = 0;
    if (b.state == UIBandSelectionInteractionStateSelecting) moves++;
    NSMutableArray *in = [NSMutableArray array];
    for (UIView *box in self->_boxes) if (CGRectIntersectsRect(box.frame, b.selectionRect)) [in addObject:@([self->_boxes indexOfObject:box])];
    if (b.state == UIBandSelectionInteractionStateEnded) say(@"band %@ after %d with %d", [in componentsJoinedByString:@","], moves > 3, b.initialModifierFlags == UIKeyModifierShift);
  }];
  band.shouldBeginHandler = ^BOOL(UIBandSelectionInteraction *b, CGPoint p) { return p.y < 300; };
  [pad addInteraction:band];
}
- (void)pencilInteraction:(UIPencilInteraction *)i didReceiveTap:(UIPencilInteractionTap *)tap {
  say(@"tap %g %g prefers %ld", tap.hoverPose.location.x, tap.hoverPose.location.y, (long)UIPencilInteraction.preferredTapAction);
}
- (void)pencilInteraction:(UIPencilInteraction *)i didReceiveSqueeze:(UIPencilInteractionSqueeze *)squeeze {
  say(@"squeeze %ld %s", (long)squeeze.phase, squeeze.hoverPose ? "over" : "away");
}
@end

@interface SelectionPage : Page
@end
@implementation SelectionPage {
  UITextView *_text;
  UITextLoupeSession *_loupe;
}
- (void)viewDidAppear:(BOOL)animated {
  [super viewDidAppear:animated];
  _text = [[UITextView alloc] initWithFrame:CGRectMake(20, 200, 300, 120)];
  _text.font = [UIFont systemFontOfSize:20];
  _text.text = @"The first line is long enough for a second and even a third one";
  [self.view addSubview:_text];
  UIView *over = [[UIView alloc] initWithFrame:_text.frame];
  over.userInteractionEnabled = NO;
  [self.view addSubview:over];
  UITextSelectionDisplayInteraction *shows = [[UITextSelectionDisplayInteraction alloc] initWithTextInput:_text delegate:(id)self];
  [over addInteraction:shows];
  shows.activated = YES;
  _text.selectedRange = NSMakeRange(4, 0);
  [shows layoutManagedSubviews];
  CGRect caret = [_text caretRectForPosition:_text.selectedTextRange.start];
  CHECK(!shows.cursorView.hidden && shows.highlightView.hidden && fabs(shows.cursorView.frame.origin.x - caret.origin.x) < 1, "a caret");
  _text.selectedRange = NSMakeRange(4, 40);
  [shows layoutManagedSubviews];
  CHECK(shows.cursorView.hidden && !shows.highlightView.hidden && shows.highlightView.subviews.count >= 2 && !shows.handleViews[1].hidden, "a highlight and handles");
  CHECK(shows.handleViews[0].frame.origin.y < shows.handleViews[1].frame.origin.y, "the handles at its ends");
  shows.activated = NO;
  [shows layoutManagedSubviews];
  CHECK(shows.highlightView.hidden && shows.handleViews[0].hidden, "nothing");
  _text.selectedRange = NSMakeRange(0, 0);

  UITextDragPreviewRenderer *r = [[UITextDragPreviewRenderer alloc] initWithLayoutManager:_text.layoutManager range:NSMakeRange(4, 50)];
  CHECK(r.firstLineRect.size.width > 0 && r.lastLineRect.origin.y > r.firstLineRect.origin.y && r.image.size.height > 40, "a picture of text (%g)", r.image.size.height);
  UITextDragPreviewRenderer *one = [[UITextDragPreviewRenderer alloc] initWithLayoutManager:_text.layoutManager range:NSMakeRange(4, 50) unifyRects:YES];
  CHECK(CGRectIsEmpty(one.firstLineRect) && one.bodyRect.size.height >= r.image.size.height - 1, "in one piece");

  UIStandardTextCursorView *cursor = [UIStandardTextCursorView new];
  [_text addSubview:cursor];
  UITextCursorDropPositionAnimator *a = [[UITextCursorDropPositionAnimator alloc] initWithTextCursorView:cursor textInput:_text];
  __block BOOL along = NO;
  [a animateAlongsideChanges:^{ along = YES; } completion:nil];
  [a placeCursorAtPosition:_text.endOfDocument animated:NO];
  CGRect end = [_text caretRectForPosition:_text.endOfDocument];
  CHECK(along && fabs(cursor.frame.origin.y - end.origin.y) < 1, "the caret of a drop");
  [cursor removeFromSuperview];

  UIPreviewAction *action = [UIPreviewAction actionWithTitle:@"Share" style:UIPreviewActionStyleDefault handler:^(UIPreviewAction *x, UIViewController *c) {}];
  CHECK([action.title isEqual:@"Share"] && action.handler && self.previewActionItems.count == 0, "an action of a preview");
  UIViewController *c = self;
  after(0.3, ^{
    self->_loupe = [UITextLoupeSession beginLoupeSessionAtPoint:CGPointMake(100, 22) fromSelectionWidgetView:nil inView:self->_text];
    CHECK(self->_loupe != nil && c.view.window, "a magnifier");
    [self->_loupe moveToPoint:CGPointMake(120, 22) withCaretRect:CGRectMake(120, 10, 2, 24) trackingCaret:YES];
    say(@"done Selection");
  });
}
@end
