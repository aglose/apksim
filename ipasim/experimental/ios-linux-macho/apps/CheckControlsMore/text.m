// Text of the app's own, its menu and its look, and symbols that give way to others.
#import "more.h"

@interface LinesPage : Page
@end
@implementation LinesPage
- (void)viewDidLoad {
  [super viewDidLoad];
  NSArray *rows = @[ [UIAction actionWithTitle:@"A title which is so long that it takes several lines in every menu there is on a phone" image:nil identifier:nil handler:^(UIAction *a) {}],
                     [UIAction actionWithTitle:@"Short" image:nil identifier:nil handler:^(UIAction *a) {}] ];
  for (int i = 0; i < 2; i++) {
    UIMenu *menu = [UIMenu menuWithTitle:@"" children:@[]];
    if (i) {
      UIMenuDisplayPreferences *p = [UIMenuDisplayPreferences new];
      p.maximumNumberOfTitleLines = 1;
      menu.displayPreferences = p;
    }
    menu = [menu menuByReplacingChildren:rows];
    UIButton *b = [self button:i ? @"One line" : @"All lines" at:CGRectMake(40, 100 + 60 * i, 150, 44) does:^{}];
    b.menu = menu;
    b.showsMenuAsPrimaryAction = YES;
  }
}
@end

// One line of letters, each 20 points wide.
@interface Place : UITextPosition
@property(nonatomic) NSInteger at;
@end
@implementation Place
@end
@interface Span : UITextRange
@property(nonatomic) NSInteger from, to;
@end
static Place *place(NSInteger at) { Place *p = [Place new]; p.at = at; return p; }
static Span *span(NSInteger a, NSInteger b) { Span *s = [Span new]; s.from = MIN(a, b), s.to = MAX(a, b); return s; }
@implementation Span
- (UITextPosition *)start { return place(_from); }
- (UITextPosition *)end { return place(_to); }
- (BOOL)isEmpty { return _from == _to; }
@end
@interface Box : UITextSelectionRect
@property(nonatomic) CGRect box;
@end
@implementation Box
- (CGRect)rect { return _box; }
@end

@interface Letters : UIView <UITextInput>
@property(nonatomic, strong) NSMutableString *text;
@property(nonatomic, strong) Span *chosen;
@end
@implementation Letters {
  UITextInputStringTokenizer *_tokenizer;
}
@synthesize inputDelegate, markedTextStyle;
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _text = [@"some words here" mutableCopy];
    _chosen = span(0, 0);
    self.backgroundColor = [UIColor colorWithWhite:.95 alpha:1];
  }
  return self;
}
- (void)drawRect:(CGRect)r {
  for (NSUInteger i = 0; i < _text.length; i++)
    [[_text substringWithRange:NSMakeRange(i, 1)] drawAtPoint:CGPointMake(20 * i + 4, 20) withAttributes:@{ NSFontAttributeName : [UIFont systemFontOfSize:20] }];
}
- (BOOL)canBecomeFirstResponder { return YES; }
- (BOOL)hasText { return _text.length > 0; }
- (void)insertText:(NSString *)t {
  [_text replaceCharactersInRange:NSMakeRange(_chosen.from, _chosen.to - _chosen.from) withString:t];
  _chosen = span(_chosen.from + t.length, _chosen.from + t.length);
  [self setNeedsDisplay];
}
- (void)deleteBackward {
  if (_chosen.empty && _chosen.from) _chosen = span(_chosen.from - 1, _chosen.from);
  [self insertText:@""];
}
- (UITextRange *)selectedTextRange { return _chosen; }
- (void)setSelectedTextRange:(UITextRange *)r { _chosen = (Span *)r; say(@"chosen %ld %ld", (long)_chosen.from, (long)_chosen.to); }
- (UITextRange *)markedTextRange { return nil; }
- (void)setMarkedText:(NSString *)t selectedRange:(NSRange)r {}
- (void)unmarkText {}
- (UITextPosition *)beginningOfDocument { return place(0); }
- (UITextPosition *)endOfDocument { return place(_text.length); }
- (id<UITextInputTokenizer>)tokenizer { return _tokenizer ?: (_tokenizer = [[UITextInputStringTokenizer alloc] initWithTextInput:self]); }
- (NSString *)textInRange:(UITextRange *)r { return [_text substringWithRange:NSMakeRange(((Span *)r).from, ((Span *)r).to - ((Span *)r).from)]; }
- (void)replaceRange:(UITextRange *)r withText:(NSString *)t { _chosen = (Span *)r; [self insertText:t]; }
- (UITextRange *)textRangeFromPosition:(UITextPosition *)a toPosition:(UITextPosition *)b { return span(((Place *)a).at, ((Place *)b).at); }
- (UITextPosition *)positionFromPosition:(UITextPosition *)p offset:(NSInteger)n {
  NSInteger to = ((Place *)p).at + n;
  return to < 0 || to > (NSInteger)_text.length ? nil : place(to);
}
- (UITextPosition *)positionFromPosition:(UITextPosition *)p inDirection:(UITextLayoutDirection)d offset:(NSInteger)n {
  return [self positionFromPosition:p offset:d == UITextLayoutDirectionLeft || d == UITextLayoutDirectionUp ? -n : n];
}
- (NSComparisonResult)comparePosition:(UITextPosition *)a toPosition:(UITextPosition *)b { return [@(((Place *)a).at) compare:@(((Place *)b).at)]; }
- (NSInteger)offsetFromPosition:(UITextPosition *)a toPosition:(UITextPosition *)b { return ((Place *)b).at - ((Place *)a).at; }
- (UITextPosition *)positionWithinRange:(UITextRange *)r farthestInDirection:(UITextLayoutDirection)d { return d == UITextLayoutDirectionLeft ? r.start : r.end; }
- (UITextRange *)characterRangeByExtendingPosition:(UITextPosition *)p inDirection:(UITextLayoutDirection)d { return span(((Place *)p).at, d == UITextLayoutDirectionLeft ? 0 : _text.length); }
- (NSWritingDirection)baseWritingDirectionForPosition:(UITextPosition *)p inDirection:(UITextStorageDirection)d { return NSWritingDirectionLeftToRight; }
- (void)setBaseWritingDirection:(NSWritingDirection)w forRange:(UITextRange *)r {}
- (CGRect)firstRectForRange:(UITextRange *)r { return CGRectMake(20 * ((Span *)r).from, 18, 20 * (((Span *)r).to - ((Span *)r).from), 28); }
- (CGRect)caretRectForPosition:(UITextPosition *)p { return CGRectMake(20 * ((Place *)p).at - 1, 18, 2, 28); }
- (NSArray<UITextSelectionRect *> *)selectionRectsForRange:(UITextRange *)r { Box *b = [Box new]; b.box = [self firstRectForRange:r]; return @[ b ]; }
- (UITextPosition *)closestPositionToPoint:(CGPoint)p { return place(MAX(0, MIN((NSInteger)_text.length, (NSInteger)round(p.x / 20)))); }
- (UITextPosition *)closestPositionToPoint:(CGPoint)p withinRange:(UITextRange *)r { return [self closestPositionToPoint:p]; }
- (UITextRange *)characterRangeAtPoint:(CGPoint)p { return nil; }
- (BOOL)canPerformAction:(SEL)a withSender:(id)sender { return a == @selector(copy:) && !_chosen.empty; }
- (void)copy:(id)sender { say(@"copied %@", [self textInRange:_chosen]); }
- (UIMenu *)editMenuForTextRange:(UITextRange *)r suggestedActions:(NSArray<UIMenuElement *> *)all {
  return [UIMenu menuWithTitle:@"" children:[all arrayByAddingObject:[UIAction actionWithTitle:@"Shout" image:nil identifier:nil handler:^(UIAction *a) { say(@"shouted"); }]]];
}
@end

@interface OwnTextPage : Page
@end
@implementation OwnTextPage
- (void)viewDidLoad {
  [super viewDidLoad];
  for (int i = 0; i < 2; i++) {
    Letters *l = [[Letters alloc] initWithFrame:CGRectMake(40, 200 + 200 * i, 320, 64)];
    l.isAccessibilityElement = YES;
    l.accessibilityLabel = i ? @"to read" : @"to write";
    UITextInteraction *t = [UITextInteraction textInteractionForMode:i ? UITextInteractionModeNonEditable : UITextInteractionModeEditable];
    t.textInput = l;
    [l addInteraction:t];
    [self.view addSubview:l];
  }
}
@end

@interface FormatPage : Page <UITextFormattingViewControllerDelegate>
@end
@implementation FormatPage
- (void)viewDidLoad {
  [super viewDidLoad];
  __weak FormatPage *me = self;
  [self button:@"Format it" at:CGRectMake(40, 80, 150, 44) does:^{ [me open:[[UITextFormattingViewController alloc] init]]; }];
  [self button:@"All of it" at:CGRectMake(40, 130, 150, 44) does:^{
    NSMutableArray *groups = [NSMutableArray array];
    for (NSString *key in @[ UITextFormattingViewControllerFormattingStylesComponentKey, UITextFormattingViewControllerFontSizeComponentKey, UITextFormattingViewControllerListStylesComponentKey,
                             UITextFormattingViewControllerTextIndentationComponentKey, UITextFormattingViewControllerLineHeightComponentKey,
                             UITextFormattingViewControllerHighlightComponentKey, UITextFormattingViewControllerTextAlignmentAndJustificationComponentKey ])
      [groups addObject:[[UITextFormattingViewControllerComponentGroup alloc] initWithComponents:@[
        [[UITextFormattingViewControllerComponent alloc] initWithComponentKey:key preferredSize:UITextFormattingViewControllerComponentSizeLarge] ]]];
    UITextFormattingViewControllerConfiguration *c = [[UITextFormattingViewControllerConfiguration alloc] initWithGroups:groups];
    c.formattingStyles = @[ [[UITextFormattingViewControllerFormattingStyle alloc] initWithStyleKey:@"head" title:@"Heading" attributes:@{ NSFontAttributeName : [UIFont boldSystemFontOfSize:20] }] ];
    [me open:[[UITextFormattingViewController alloc] initWithConfiguration:c]];
  }];
}
- (void)open:(UITextFormattingViewController *)f {
  f.delegate = self;
  NSMutableAttributedString *s = [[NSMutableAttributedString alloc] initWithString:@"bold" attributes:@{ NSFontAttributeName : [UIFont boldSystemFontOfSize:20], NSForegroundColorAttributeName : UIColor.redColor }];
  [s appendAttributedString:[[NSAttributedString alloc] initWithString:@"line" attributes:@{ NSUnderlineStyleAttributeName : @1 }]];
  UITextFormattingViewControllerFormattingDescriptor *d = [[UITextFormattingViewControllerFormattingDescriptor alloc] initWithString:s range:NSMakeRange(0, s.length)];
  CHECK(d.fonts.count == 1 && d.textColors.count == 1 && d.underlinePresent && !d.strikethroughPresent &&
        [d.textAlignments isEqual:[NSSet setWithObject:UITextFormattingViewControllerTextAlignmentNatural]], "what the text looks like");
  d = [[UITextFormattingViewControllerFormattingDescriptor alloc] initWithString:s range:NSMakeRange(100, NSUIntegerMax)];
  CHECK(!d.fonts && d.underlinePresent, "past the end, what stands before it");
  f.formattingDescriptor = [[UITextFormattingViewControllerFormattingDescriptor alloc] initWithString:s range:NSMakeRange(0, s.length)];
  f.modalPresentationStyle = UIModalPresentationPageSheet;
  f.sheetPresentationController.detents = @[ UISheetPresentationControllerDetent.mediumDetent ];
  [self presentViewController:f animated:YES completion:nil];
}
- (void)textFormattingViewController:(UITextFormattingViewController *)f didChangeValue:(UITextFormattingViewControllerChangeValue *)c {
  say(@"change %@ number %@ alignment %ld list %@ highlight %@ style %@ color %d", c.changeType, c.numberValue, (long)c.textAlignment, c.textList, c.highlight, c.formattingStyleKey, c.color != nil);
}
- (BOOL)textFormattingViewController:(UITextFormattingViewController *)f shouldPresentColorPicker:(UIColorPickerViewController *)p {
  say(@"asked for the colors, red %d", [p.selectedColor isEqual:UIColor.redColor]);
  return YES;
}
- (void)textFormattingDidFinish:(UITextFormattingViewController *)f { say(@"formatting finished"); }
@end

@interface SymbolsPage : Page
@end
@implementation SymbolsPage
- (void)viewDidLoad {
  [super viewDidLoad];
  UIButtonConfiguration *c = [UIButtonConfiguration plainButtonConfiguration];
  c.image = [UIImage systemImageNamed:@"star"];
  c.symbolContentTransition = [[UISymbolContentTransition alloc] initWith_apxStart:.6 speed:1 effect:@"kept"];
  CHECK([((UIButtonConfiguration *)[c copy]).symbolContentTransition._apxEffect isEqual:@"kept"], "a copy has it");
  UIButton *b = [UIButton buttonWithConfiguration:c primaryAction:nil];
  b.frame = CGRectMake(40, 100, 60, 60);
  [self.view addSubview:b];
  UINavigationBar *bar = [[UINavigationBar alloc] initWithFrame:CGRectMake(0, 200, 400, 44)];
  UINavigationItem *item = [[UINavigationItem alloc] initWithTitle:@""];
  UIBarButtonItem *star = [[UIBarButtonItem alloc] initWithImage:c.image style:UIBarButtonItemStylePlain target:nil action:NULL];
  item.rightBarButtonItem = star;
  bar.items = @[ item ];
  [self.view addSubview:bar];
  after(.5, ^{
    CHECK(moving(b) == 0 && moving(bar) == 0, "nothing moves at first");
    c.title = @"T";
    b.configuration = c;
    [b layoutIfNeeded];
    CHECK(moving(b) == 0, "nor with the same symbol");
    c.image = [UIImage systemImageNamed:@"star.fill"];
    b.configuration = c;
    [b layoutIfNeeded];
    CHECK(moving(b) == 1, "the button's new symbol grows");
    [star _apxSetSymbolImage:c.image transition:c.symbolContentTransition];
    [bar layoutIfNeeded];
    after(.05, ^{
      CHECK(moving(bar) == 1 && star.image == c.image, "and so does the bar's");
      after(.6, ^{
        CHECK(moving(b) == 0 && moving(bar) == 0, "for a moment");
        say(@"done Symbols");
      });
    });
  });
}
static int moving(UIView *v) {
  int n = [v.layer animationForKey:@"symbolContent"] != nil;
  for (UIView *s in v.subviews) n += moving(s);
  return n;
}
@end
