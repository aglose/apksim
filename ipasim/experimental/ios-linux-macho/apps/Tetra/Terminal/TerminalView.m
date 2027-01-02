#import "TerminalView.h"

@interface TetraPosition : UITextPosition
@property (nonatomic, readonly) NSUInteger index;
+ (instancetype)at:(NSUInteger)index;
@end
@implementation TetraPosition
+ (instancetype)at:(NSUInteger)index {
  TetraPosition *position = [self new];
  position->_index = index;
  return position;
}
@end

@interface TetraRange : UITextRange
@property (nonatomic, readonly) NSRange range;
+ (instancetype)with:(NSRange)range;
@end
@implementation TetraRange
+ (instancetype)with:(NSRange)range {
  TetraRange *result = [self new];
  result->_range = range;
  return result;
}
- (UITextPosition *)start { return [TetraPosition at:self.range.location]; }
- (UITextPosition *)end { return [TetraPosition at:NSMaxRange(self.range)]; }
- (BOOL)isEmpty { return self.range.length == 0; }
@end

static void add_element(void *context, CFStringRef text, CGRect frame);

@interface TerminalView () {
 @public
  NSMutableArray<UIAccessibilityElement *> *_elements;
}
@end

@implementation TerminalView {
  NSMutableString *_text;
  NSRange _selection;
  NSMutableArray<NSString *> *_history;
  NSUInteger _historyIndex;
  CFRunLoopTimerRef _blink;
  CFRunLoopObserverRef _observer;
  BOOL _dirty, _caretOn;
  UITextInputStringTokenizer *_tokenizer;
}

@synthesize inputDelegate, markedTextStyle, inputAccessoryView;

static void blink(CFRunLoopTimerRef timer, void *info) {
  TerminalView *view = (__bridge TerminalView *)info;
  if (!view.isFirstResponder) return;
  view->_caretOn = !view->_caretOn;
  [view setNeedsDisplayInRect:CGRectInset(screen_caret(view->_screen), -1, -1)];
}

static void before_waiting(CFRunLoopObserverRef observer, CFRunLoopActivity activity, void *info) {
  TerminalView *view = (__bridge TerminalView *)info;
  if (!view->_dirty) return;
  view->_dirty = NO;
  [view setNeedsDisplay];
}

- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  _screen = screen_create(14);
  _text = [NSMutableString string];
  _history = [NSMutableArray array];
  _elements = [NSMutableArray array];
  self.contentMode = UIViewContentModeRedraw;
  self.opaque = YES;
  [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];

  // Neither is retained by its context: both end in -dealloc.
  CFRunLoopTimerContext timer = {.info = (__bridge void *)self};
  _blink = CFRunLoopTimerCreate(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 0.6, 0.6, 0, 0, blink, &timer);
  CFRunLoopAddTimer(CFRunLoopGetMain(), _blink, kCFRunLoopCommonModes);
  CFRunLoopObserverContext context = {.info = (__bridge void *)self};
  _observer = CFRunLoopObserverCreate(kCFAllocatorDefault, kCFRunLoopBeforeWaiting | kCFRunLoopExit, true, 0, before_waiting, &context);
  CFRunLoopAddObserver(CFRunLoopGetMain(), _observer, kCFRunLoopCommonModes);
  return self;
}

- (void)dealloc {
  CFRunLoopTimerInvalidate(_blink);
  CFRelease(_blink);
  CFRunLoopObserverInvalidate(_observer);
  CFRelease(_observer);
  screen_free(_screen);
}

- (void)changed { _dirty = YES; }

- (void)drawRect:(CGRect)rect {
  BOOL caret = self.isFirstResponder && _caretOn && _selection.length == 0;
  screen_draw(_screen, UIGraphicsGetCurrentContext(), self.bounds, (__bridge CFStringRef)_text, caret ? (CFIndex)_selection.location : -1);
  if (!CGRectContainsRect(rect, self.bounds)) return;  // only the caret
  _drawCount++;
  [_elements removeAllObjects];
  screen_each_row(_screen, add_element, (__bridge void *)self);
  UIAccessibilityPostNotification(UIAccessibilityLayoutChangedNotification, nil);
}

#pragma mark - Accessibility: one element for each row

static void add_element(void *context, CFStringRef text, CGRect frame) {
  TerminalView *view = (__bridge TerminalView *)context;
  UIAccessibilityElement *element = [[UIAccessibilityElement alloc] initWithAccessibilityContainer:view];
  element.accessibilityLabel = [(__bridge NSString *)text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  element.accessibilityFrameInContainerSpace = frame;
  element.accessibilityTraits = UIAccessibilityTraitStaticText;
  [view->_elements addObject:element];
}

- (BOOL)isAccessibilityElement { return NO; }
- (NSArray *)accessibilityElements { return [_elements copy]; }

#pragma mark - Responder

- (BOOL)canBecomeFirstResponder { return YES; }

- (BOOL)becomeFirstResponder {
  BOOL became = [super becomeFirstResponder];
  _caretOn = YES;
  [self changed];
  return became;
}

- (BOOL)resignFirstResponder {
  [self changed];
  return [super resignFirstResponder];
}

- (void)tapped:(UITapGestureRecognizer *)tap {
  if (!self.isFirstResponder) [self becomeFirstResponder];
  [inputDelegate selectionWillChange:self];
  _selection = NSMakeRange((NSUInteger)screen_index_at(_screen, (__bridge CFStringRef)_text, [tap locationInView:self].x), 0);
  [inputDelegate selectionDidChange:self];
  [self changed];
}

- (NSArray<UIKeyCommand *> *)keyCommands {
  UIKeyCommand *clear = [UIKeyCommand keyCommandWithInput:@"k" modifierFlags:UIKeyModifierCommand action:@selector(clearScreen:)];
  clear.discoverabilityTitle = @"Clear";
  NSArray *commands = @[
    [UIKeyCommand keyCommandWithInput:UIKeyInputUpArrow modifierFlags:0 action:@selector(older:)],
    [UIKeyCommand keyCommandWithInput:UIKeyInputDownArrow modifierFlags:0 action:@selector(newer:)],
    [UIKeyCommand keyCommandWithInput:@"u" modifierFlags:UIKeyModifierControl action:@selector(killLine:)], clear
  ];
  if (@available(iOS 15, *)) [commands setValue:@YES forKey:@"wantsPriorityOverSystemBehavior"];
  return commands;
}

- (void)clearScreen:(UIKeyCommand *)command {
  screen_clear(_screen);
  [self changed];
}

- (void)killLine:(UIKeyCommand *)command { self.line = @""; }

- (void)older:(UIKeyCommand *)command {
  if (_historyIndex == 0) return;
  self.line = _history[--_historyIndex];
}

- (void)newer:(UIKeyCommand *)command {
  if (_historyIndex >= _history.count) return;
  _historyIndex++;
  self.line = _historyIndex < _history.count ? _history[_historyIndex] : @"";
}

#pragma mark - UIKeyInput

- (NSString *)line { return [_text copy]; }
- (void)setLine:(NSString *)line {
  [inputDelegate textWillChange:self];
  [_text setString:line];
  _selection = NSMakeRange(_text.length, 0);
  [inputDelegate textDidChange:self];
  [self changed];
}

- (BOOL)hasText { return _text.length > 0; }

- (void)insertText:(NSString *)text {
  for (;;) {
    NSRange end = [text rangeOfString:@"\n"];
    NSString *part = end.location == NSNotFound ? text : [text substringToIndex:end.location];
    [_text replaceCharactersInRange:_selection withString:part];
    _selection = NSMakeRange(_selection.location + part.length, 0);
    if (end.location == NSNotFound) break;
    [self submit];
    text = [text substringFromIndex:NSMaxRange(end)];
  }
  _caretOn = YES;
  [self changed];
}

- (void)deleteBackward {
  if (_selection.length == 0) {
    if (_selection.location == 0) return;
    _selection = [_text rangeOfComposedCharacterSequenceAtIndex:_selection.location - 1];  // a whole emoji
  }
  [_text deleteCharactersInRange:_selection];
  _selection.length = 0;
  [self changed];
}

- (void)submit {
  NSString *line = self.line;
  if (line.length && ![line isEqualToString:_history.lastObject]) [_history addObject:line];
  _historyIndex = _history.count;
  self.line = @"";
  [self.delegate terminalView:self didEnterLine:line];
}

// UITextInputTraits: commands are not prose.
- (UITextAutocorrectionType)autocorrectionType { return UITextAutocorrectionTypeNo; }
- (UITextAutocapitalizationType)autocapitalizationType { return UITextAutocapitalizationTypeNone; }
- (UIKeyboardAppearance)keyboardAppearance { return UIKeyboardAppearanceDark; }
- (UIReturnKeyType)returnKeyType { return UIReturnKeyGo; }

#pragma mark - UITextInput

- (NSString *)textInRange:(UITextRange *)range {
  NSRange r = NSIntersectionRange([(TetraRange *)range range], NSMakeRange(0, _text.length));
  return [_text substringWithRange:r];
}
- (void)replaceRange:(UITextRange *)range withText:(NSString *)text {
  NSRange r = [(TetraRange *)range range];
  [_text replaceCharactersInRange:r withString:text];
  _selection = NSMakeRange(r.location + text.length, 0);
  [self changed];
}
- (UITextRange *)selectedTextRange { return [TetraRange with:_selection]; }
- (void)setSelectedTextRange:(UITextRange *)range {
  _selection = [(TetraRange *)range range];
  [self changed];
}
- (UITextRange *)markedTextRange { return nil; }
- (void)setMarkedText:(NSString *)text selectedRange:(NSRange)range { [self insertText:text ?: @""]; }
- (void)unmarkText { }
- (UITextPosition *)beginningOfDocument { return [TetraPosition at:0]; }
- (UITextPosition *)endOfDocument { return [TetraPosition at:_text.length]; }
- (UITextRange *)textRangeFromPosition:(UITextPosition *)from toPosition:(UITextPosition *)to {
  NSUInteger a = [(TetraPosition *)from index], b = [(TetraPosition *)to index];
  return [TetraRange with:NSMakeRange(MIN(a, b), MAX(a, b) - MIN(a, b))];
}
- (UITextPosition *)positionFromPosition:(UITextPosition *)position offset:(NSInteger)offset {
  NSInteger index = (NSInteger)[(TetraPosition *)position index] + offset;
  return index < 0 || index > (NSInteger)_text.length ? nil : [TetraPosition at:(NSUInteger)index];
}
- (UITextPosition *)positionFromPosition:(UITextPosition *)position inDirection:(UITextLayoutDirection)direction offset:(NSInteger)offset {
  BOOL back = direction == UITextLayoutDirectionLeft || direction == UITextLayoutDirectionUp;
  return [self positionFromPosition:position offset:back ? -offset : offset];
}
- (NSComparisonResult)comparePosition:(UITextPosition *)position toPosition:(UITextPosition *)other {
  return [@([(TetraPosition *)position index]) compare:@([(TetraPosition *)other index])];
}
- (NSInteger)offsetFromPosition:(UITextPosition *)from toPosition:(UITextPosition *)to {
  return (NSInteger)[(TetraPosition *)to index] - (NSInteger)[(TetraPosition *)from index];
}
- (id<UITextInputTokenizer>)tokenizer {
  if (!_tokenizer) _tokenizer = [[UITextInputStringTokenizer alloc] initWithTextInput:self];
  return _tokenizer;
}
- (UITextPosition *)positionWithinRange:(UITextRange *)range farthestInDirection:(UITextLayoutDirection)direction {
  BOOL back = direction == UITextLayoutDirectionLeft || direction == UITextLayoutDirectionUp;
  return back ? range.start : range.end;
}
- (UITextRange *)characterRangeByExtendingPosition:(UITextPosition *)position inDirection:(UITextLayoutDirection)direction {
  UITextPosition *other = [self positionFromPosition:position inDirection:direction offset:1];
  return other ? [self textRangeFromPosition:position toPosition:other] : nil;
}
- (NSWritingDirection)baseWritingDirectionForPosition:(UITextPosition *)position inDirection:(UITextStorageDirection)direction {
  return NSWritingDirectionLeftToRight;
}
- (void)setBaseWritingDirection:(NSWritingDirection)direction forRange:(UITextRange *)range { }
- (CGRect)firstRectForRange:(UITextRange *)range { return screen_caret(_screen); }
- (CGRect)caretRectForPosition:(UITextPosition *)position { return screen_caret(_screen); }
- (NSArray<UITextSelectionRect *> *)selectionRectsForRange:(UITextRange *)range { return @[]; }
- (UITextPosition *)closestPositionToPoint:(CGPoint)point {
  return [TetraPosition at:(NSUInteger)screen_index_at(_screen, (__bridge CFStringRef)_text, point.x)];
}
- (UITextPosition *)closestPositionToPoint:(CGPoint)point withinRange:(UITextRange *)range { return [self closestPositionToPoint:point]; }
- (UITextRange *)characterRangeAtPoint:(CGPoint)point {
  return [self characterRangeByExtendingPosition:[self closestPositionToPoint:point] inDirection:UITextLayoutDirectionRight];
}

@end
