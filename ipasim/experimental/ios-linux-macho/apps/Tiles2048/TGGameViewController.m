#import "TGGameViewController.h"
#import "TGBoardView.h"
#import "TGGame.h"
#import "TGGameStore.h"
#import "TGScoreBox.h"
#import "TGTheme.h"

#define TGString(key) NSLocalizedString(key, nil)

@interface TGGameViewController () <TGGameDelegate, UITextFieldDelegate>
@property (nonatomic, strong) TGGame *game;
@property (nonatomic, strong) TGGameStore *store;
@property (nonatomic, strong) UIStackView *contentStack;
@property (nonatomic, strong) UIStackView *headerStack;
@property (nonatomic, strong) TGBoardView *boardView;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *undoButton;
@property (nonatomic, strong) UIView *overlay;
@property (nonatomic, strong) UIImpactFeedbackGenerator *mergeFeedback;
@property (nonatomic, weak) UIAlertAction *startAction;
@end

@implementation TGGameViewController

- (instancetype)initWithGame:(TGGame *)game store:(TGGameStore *)store {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _game = game;
        _store = store;
        _game.delegate = self;
    }
    return self;
}

#pragma mark - View

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
    [button setTitle:title forState:UIControlStateNormal];
    [button setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    [button setTitleColor:[UIColor colorWithWhite:1.0 alpha:0.4] forState:UIControlStateDisabled];
    button.titleLabel.font = [UIFont tg_roundedFontOfSize:16.0 weight:UIFontWeightBold];
    button.backgroundColor = [UIColor tg_button];
    button.layer.cornerRadius = 6.0;
    button.contentEdgeInsets = UIEdgeInsetsMake(10.0, 16.0, 10.0, 16.0);
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor tg_background];
    self.mergeFeedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];

    UILabel *title = [[UILabel alloc] init];
    title.text = @"2048";
    title.font = [UIFont tg_roundedFontOfSize:52.0 weight:UIFontWeightHeavy];
    title.textColor = [UIColor tg_text];
    title.accessibilityTraits = UIAccessibilityTraitHeader;
    [title setContentHuggingPriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    TGScoreBox *score = [[TGScoreBox alloc] initWithTitle:TGString(@"score.title") identifier:@"score"];
    TGScoreBox *best = [[TGScoreBox alloc] initWithTitle:TGString(@"best.title") identifier:@"best"];
    [score bindToObject:self.game keyPath:@"score"];
    [best bindToObject:self.game keyPath:@"best"];

    UIStackView *scores = [[UIStackView alloc] initWithArrangedSubviews:@[ title, score, best ]];
    scores.spacing = 8.0;
    scores.alignment = UIStackViewAlignmentCenter;

    UIButton *newGame = [self buttonWithTitle:TGString(@"button.new") action:@selector(newGameTapped:)];
    self.undoButton = [self buttonWithTitle:TGString(@"button.undo") action:@selector(undoTapped:)];
    UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[ newGame, self.undoButton ]];
    buttons.spacing = 8.0;
    buttons.distribution = UIStackViewDistributionFillEqually;

    UILabel *hint = [[UILabel alloc] init];
    hint.text = TGString(@"hint");
    hint.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    hint.adjustsFontForContentSizeCategory = YES;
    hint.textColor = [UIColor tg_text];
    hint.numberOfLines = 0;

    self.headerStack = [[UIStackView alloc] initWithArrangedSubviews:@[ scores, hint, buttons ]];
    self.headerStack.axis = UILayoutConstraintAxisVertical;
    self.headerStack.spacing = 12.0;

    self.boardView = [[TGBoardView alloc] init];
    [self.boardView showBoard:self.game.board];
    // It gives way before the line below it is cut.
    [self.boardView setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                    forAxis:UILayoutConstraintAxisHorizontal];
    [self.boardView setContentCompressionResistancePriority:UILayoutPriorityDefaultLow
                                                    forAxis:UILayoutConstraintAxisVertical];

    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.statusLabel.textColor = [UIColor tg_text];
    self.statusLabel.textAlignment = NSTextAlignmentCenter;
    self.statusLabel.accessibilityIdentifier = @"status";

    UIStackView *boardStack = [[UIStackView alloc] initWithArrangedSubviews:@[ self.boardView, self.statusLabel ]];
    boardStack.axis = UILayoutConstraintAxisVertical;
    boardStack.spacing = 8.0;

    self.contentStack = [[UIStackView alloc] initWithArrangedSubviews:@[ self.headerStack, boardStack ]];
    self.contentStack.spacing = 20.0;
    self.contentStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.contentStack];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *wide = [self.contentStack.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-32.0];
    wide.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [self.boardView.widthAnchor constraintEqualToAnchor:self.boardView.heightAnchor],
        [self.contentStack.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [self.contentStack.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [self.contentStack.widthAnchor constraintLessThanOrEqualToAnchor:safe.widthAnchor constant:-32.0],
        [self.contentStack.heightAnchor constraintLessThanOrEqualToAnchor:safe.heightAnchor constant:-16.0],
        wide,
    ]];

    static const UISwipeGestureRecognizerDirection directions[] = {
        [TGDirectionUp] = UISwipeGestureRecognizerDirectionUp,
        [TGDirectionRight] = UISwipeGestureRecognizerDirectionRight,
        [TGDirectionDown] = UISwipeGestureRecognizerDirectionDown,
        [TGDirectionLeft] = UISwipeGestureRecognizerDirectionLeft,
    };
    for (TGDirection direction = TGDirectionUp; direction <= TGDirectionLeft; direction++) {
        UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
        swipe.direction = directions[direction];
        [self.view addGestureRecognizer:swipe];
    }

    [self arrangeForSize:self.view.bounds.size];
    [self updateStatus];
    [self showOverlayForState:self.game.state animated:NO];
}

- (void)arrangeForSize:(CGSize)size {
    BOOL landscape = size.width > size.height;
    self.contentStack.axis = landscape ? UILayoutConstraintAxisHorizontal : UILayoutConstraintAxisVertical;
    self.contentStack.alignment = landscape ? UIStackViewAlignmentCenter : UIStackViewAlignmentFill;
}

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self arrangeForSize:size];
        [self.view layoutIfNeeded];
    } completion:nil];
}

- (void)updateStatus {
    NSString *name = self.game.challengeName;
    NSString *format = name ? TGString(@"status.challenge") : TGString(@"status.seed");
    NSString *seed = [NSString stringWithFormat:@"%llu", self.game.seed];
    NSString *moves = [NSString localizedStringWithFormat:TGString(@"moves.count"), (long)self.game.moveCount];
    self.statusLabel.text = [NSString stringWithFormat:format, name ?: seed, moves];
    self.undoButton.enabled = self.game.canUndo;
}

#pragma mark - Actions

- (void)swiped:(UISwipeGestureRecognizer *)recognizer {
    switch (recognizer.direction) {
        case UISwipeGestureRecognizerDirectionUp: [self.game moveInDirection:TGDirectionUp]; break;
        case UISwipeGestureRecognizerDirectionRight: [self.game moveInDirection:TGDirectionRight]; break;
        case UISwipeGestureRecognizerDirectionDown: [self.game moveInDirection:TGDirectionDown]; break;
        case UISwipeGestureRecognizerDirectionLeft: [self.game moveInDirection:TGDirectionLeft]; break;
        default: break;
    }
}

- (void)undoTapped:(id)sender {
    [self.game undo];
}

- (void)againTapped:(id)sender {
    if (self.game.state == TGGameStateWon) {
        [self.game continueAfterWin];
    } else {
        [self.game startWithSeed:self.game.seed];
    }
}

- (void)newGameTapped:(UIButton *)sender {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:TGString(@"button.new")
                                                                  message:nil
                                                           preferredStyle:UIAlertControllerStyleActionSheet];
    [menu addAction:[UIAlertAction actionWithTitle:TGString(@"menu.random")
                                             style:UIAlertActionStyleDefault
                                           handler:^(UIAlertAction *action) {
                                               [self.game startWithSeed:arc4random_uniform(1000000)];
                                           }]];
    [menu addAction:[UIAlertAction actionWithTitle:TGString(@"menu.seed")
                                             style:UIAlertActionStyleDefault
                                           handler:^(UIAlertAction *action) {
                                               [self askForSeed];
                                           }]];
    for (NSDictionary *challenge in self.store.challenges) {
        NSString *title = [NSString stringWithFormat:TGString(@"menu.challenge"), challenge[@"name"]];
        [menu addAction:[UIAlertAction actionWithTitle:title
                                                 style:UIAlertActionStyleDefault
                                               handler:^(UIAlertAction *action) {
                                                   [self.game startChallenge:challenge];
                                               }]];
    }
    [menu addAction:[UIAlertAction actionWithTitle:TGString(@"button.cancel")
                                             style:UIAlertActionStyleCancel
                                           handler:nil]];
    menu.popoverPresentationController.sourceView = sender;
    menu.popoverPresentationController.sourceRect = sender.bounds;
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)askForSeed {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:TGString(@"seed.title")
                                                                   message:TGString(@"seed.message")
                                                            preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"123456";
        field.keyboardType = UIKeyboardTypeNumberPad;
        field.delegate = weakSelf;
        [field addTarget:weakSelf action:@selector(seedChanged:) forControlEvents:UIControlEventEditingChanged];
    }];
    __weak UIAlertController *weakAlert = alert;
    UIAlertAction *start = [UIAlertAction actionWithTitle:TGString(@"button.start")
                                                    style:UIAlertActionStyleDefault
                                                  handler:^(UIAlertAction *action) {
        NSString *text = weakAlert.textFields.firstObject.text;
        [weakSelf.game startWithSeed:strtoull(text.UTF8String, NULL, 10)];
    }];
    start.enabled = NO;
    [alert addAction:[UIAlertAction actionWithTitle:TGString(@"button.cancel")
                                              style:UIAlertActionStyleCancel
                                            handler:nil]];
    [alert addAction:start];
    alert.preferredAction = start;
    self.startAction = start;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)seedChanged:(UITextField *)field {
    self.startAction.enabled = field.text.length > 0;
}

- (BOOL)textField:(UITextField *)textField
    shouldChangeCharactersInRange:(NSRange)range
                replacementString:(NSString *)string {
    NSCharacterSet *others = [NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet;
    return [string rangeOfCharacterFromSet:others].location == NSNotFound &&
           textField.text.length - range.length + string.length <= 12;
}

#pragma mark - TGGameDelegate

- (void)game:(TGGame *)game didMakeMove:(TGMoveResult *)move {
    [self.boardView animateMove:move onBoard:game.board completion:nil];
    if (move.points > 0) {
        [self.mergeFeedback impactOccurred];
        [self.mergeFeedback prepare];
    }
    [self updateStatus];
    [self.store saveGame:game];
}

- (void)gameDidReset:(TGGame *)game {
    [self.boardView showBoard:game.board];
    [self updateStatus];
    [self.store saveGame:game];
}

- (void)game:(TGGame *)game didChangeState:(TGGameState)state {
    [self.store saveGame:game];
    [self showOverlayForState:state animated:YES];
    if (state != TGGameStatePlaying) {
        UINotificationFeedbackGenerator *feedback = [[UINotificationFeedbackGenerator alloc] init];
        [feedback notificationOccurred:state == TGGameStateWon ? UINotificationFeedbackTypeSuccess
                                                               : UINotificationFeedbackTypeError];
    }
}

#pragma mark - Overlay

- (UIView *)overlayForState:(TGGameState)state {
    BOOL won = state == TGGameStateWon;
    UIView *overlay = [[UIView alloc] initWithFrame:self.boardView.bounds];
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    overlay.backgroundColor = won ? [[UIColor tg_colorWithHex:0xEDC22E] colorWithAlphaComponent:0.5]
                                  : [[UIColor tg_colorWithHex:0xEEE4DA] colorWithAlphaComponent:0.73];
    overlay.layer.cornerRadius = self.boardView.layer.cornerRadius;

    UILabel *message = [[UILabel alloc] init];
    message.text = won ? TGString(@"overlay.won") : TGString(@"overlay.over");
    message.font = [UIFont tg_roundedFontOfSize:34.0 weight:UIFontWeightHeavy];
    message.textColor = won ? [UIColor whiteColor] : [UIColor tg_colorWithHex:0x776E65];
    message.textAlignment = NSTextAlignmentCenter;
    message.adjustsFontSizeToFitWidth = YES;

    UIButton *again = [self buttonWithTitle:won ? TGString(@"button.continue") : TGString(@"button.again")
                                     action:@selector(againTapped:)];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ message, again ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentCenter;
    stack.spacing = 16.0;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [overlay addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:overlay.widthAnchor constant:-24.0],
    ]];
    return overlay;
}

- (void)showOverlayForState:(TGGameState)state animated:(BOOL)animated {
    UIView *old = self.overlay;
    self.overlay = nil;
    if (old) {
        [UIView animateWithDuration:animated ? 0.2 : 0.0
                         animations:^{ old.alpha = 0.0; }
                         completion:^(BOOL finished) { [old removeFromSuperview]; }];
    }
    if (state == TGGameStatePlaying) {
        return;
    }
    self.overlay = [self overlayForState:state];
    [self.boardView addSubview:self.overlay];
    if (animated) {
        // Late enough for the last move to be seen.
        self.overlay.alpha = 0.0;
        [UIView animateWithDuration:0.4 delay:0.5 options:0 animations:^{
            self.overlay.alpha = 1.0;
        } completion:nil];
    }
}

@end
