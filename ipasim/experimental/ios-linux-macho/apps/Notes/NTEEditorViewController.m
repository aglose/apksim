#import "NTEEditorViewController.h"
#import "NSDate+NTEListing.h"
#import "NTENote.h"
#import "NTENoteStore.h"

static const NSTimeInterval kAutosaveDelay = 0.4;

@interface NTEEditorViewController () <UITextViewDelegate>
@property (nonatomic, strong) NTENote *note;
@property (nonatomic, strong) UITextView *textView;
@property (nonatomic, strong) UILabel *dateLabel;
@property (nonatomic, strong) UILabel *countLabel;
@property (nonatomic, strong) UIBarButtonItem *doneItem;
@property (nonatomic, strong) UIBarButtonItem *shareItem;
@property (nonatomic, strong) UIBarButtonItem *deleteItem;
@property (nonatomic, strong) NSLayoutConstraint *footerBottom;
@property (nonatomic) BOOL dirty;
@end

@implementation NTEEditorViewController

- (instancetype)initWithNote:(NTENote *)note {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _note = note;
        self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
    }
    return self;
}

- (void)dealloc {
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - View

- (void)loadView {
    UIView *root = [[UIView alloc] init];
    root.backgroundColor = [UIColor systemBackgroundColor];

    self.dateLabel = [[UILabel alloc] init];
    self.dateLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.dateLabel.textColor = [UIColor secondaryLabelColor];
    self.dateLabel.textAlignment = NSTextAlignmentCenter;
    self.dateLabel.accessibilityIdentifier = @"note-date";

    self.textView = [[UITextView alloc] init];
    self.textView.delegate = self;
    self.textView.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.textView.textColor = [UIColor labelColor];
    self.textView.alwaysBounceVertical = YES;
    self.textView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    self.textView.textContainerInset = UIEdgeInsetsMake(8, 12, 8, 12);
    self.textView.backgroundColor = [UIColor clearColor];
    self.textView.accessibilityIdentifier = @"note-text";

    self.countLabel = [[UILabel alloc] init];
    self.countLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightRegular];
    self.countLabel.textColor = [UIColor secondaryLabelColor];
    self.countLabel.textAlignment = NSTextAlignmentCenter;

    for (UIView *view in @[ self.dateLabel, self.textView, self.countLabel ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:view];
    }
    UILayoutGuide *safe = root.safeAreaLayoutGuide;
    self.footerBottom = [self.countLabel.bottomAnchor constraintEqualToAnchor:root.bottomAnchor];
    NSLayoutConstraint *aboveHomeIndicator = [self.countLabel.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-6];
    self.footerBottom.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [self.dateLabel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:6],
        [self.dateLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [self.dateLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [self.textView.topAnchor constraintEqualToAnchor:self.dateLabel.bottomAnchor constant:4],
        [self.textView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.textView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.countLabel.topAnchor constraintEqualToAnchor:self.textView.bottomAnchor constant:6],
        [self.countLabel.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.countLabel.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        aboveHomeIndicator,
        self.footerBottom,
    ]];
    self.view = root;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.dateLabel.text = [self.note.modified nte_fullDescription];
    self.textView.text = self.note.text;
    [self styleTitle];
    [self updateCount];

    self.doneItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(doneTapped:)];
    self.shareItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(shareTapped:)];
    self.deleteItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemTrash target:self action:@selector(deleteTapped:)];
    [self updateBarItemsAnimated:NO];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(keyboardWillChange:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [center addObserver:self selector:@selector(flushEdits) name:NTEFlushEditsNotification object:nil];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.startsEditing) {
        self.startsEditing = NO;
        [self.textView becomeFirstResponder];
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.view endEditing:YES];
    [self flushEdits];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (self.isMovingFromParentViewController) [self.delegate editor:self didFinishWithNote:self.note];
}

- (void)updateBarItemsAnimated:(BOOL)animated {
    NSArray<UIBarButtonItem *> *items = @[ self.shareItem, self.deleteItem ];
    if (self.textView.isFirstResponder) items = [@[ self.doneItem ] arrayByAddingObjectsFromArray:items];
    [self.navigationItem setRightBarButtonItems:items animated:animated];
    self.shareItem.enabled = self.textView.text.length > 0;
}

#pragma mark - Text

/// The first line is the title: it is set in a heavier font, as the rest of the text is typed.
- (void)styleTitle {
    NSTextStorage *storage = self.textView.textStorage;
    NSRange all = NSMakeRange(0, storage.length);
    NSRange title = [storage.string lineRangeForRange:NSMakeRange(0, 0)];
    [storage beginEditing];
    [storage addAttribute:NSFontAttributeName value:[UIFont preferredFontForTextStyle:UIFontTextStyleBody] range:all];
    [storage addAttribute:NSFontAttributeName value:[UIFont preferredFontForTextStyle:UIFontTextStyleTitle2] range:title];
    [storage endEditing];
}

- (void)updateCount {
    NSString *text = self.textView.text;
    __block NSUInteger words = 0;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                             options:NSStringEnumerationByWords | NSStringEnumerationSubstringNotRequired
                          usingBlock:^(NSString *word, NSRange range, NSRange enclosing, BOOL *stop) {
                              words++;
                          }];
    __block NSUInteger characters = 0;
    [text enumerateSubstringsInRange:NSMakeRange(0, text.length)
                             options:NSStringEnumerationByComposedCharacterSequences | NSStringEnumerationSubstringNotRequired
                          usingBlock:^(NSString *character, NSRange range, NSRange enclosing, BOOL *stop) {
                              characters++;
                          }];
    self.countLabel.text = [NSString stringWithFormat:@"%lu %@, %lu %@", (unsigned long)words, words == 1 ? @"word" : @"words",
                                                      (unsigned long)characters, characters == 1 ? @"character" : @"characters"];
}

- (void)flushEdits {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushEdits) object:nil];
    if (!self.dirty) return;
    self.dirty = NO;
    [self.delegate editor:self didChangeText:self.textView.text ofNote:self.note];
    self.dateLabel.text = [self.note.modified nte_fullDescription];
}

- (void)textViewDidChange:(UITextView *)textView {
    self.dirty = YES;
    if (textView.markedTextRange == nil) [self styleTitle];
    [self updateCount];
    self.shareItem.enabled = textView.text.length > 0;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(flushEdits) object:nil];
    [self performSelector:@selector(flushEdits) withObject:nil afterDelay:kAutosaveDelay];
}

- (void)textViewDidBeginEditing:(UITextView *)textView {
    [self updateBarItemsAnimated:YES];
}

- (void)textViewDidEndEditing:(UITextView *)textView {
    [self updateBarItemsAnimated:YES];
}

- (void)keyboardWillChange:(NSNotification *)notification {
    NSDictionary *info = notification.userInfo;
    CGRect frame = [self.view convertRect:[info[UIKeyboardFrameEndUserInfoKey] CGRectValue] fromView:nil];
    CGFloat overlap = MAX(0, CGRectGetMaxY(self.view.bounds) - CGRectGetMinY(frame));
    self.footerBottom.constant = overlap > 0 ? -(overlap + 6) : 0;
    UIViewAnimationOptions curve = [info[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16;
    [UIView animateWithDuration:[info[UIKeyboardAnimationDurationUserInfoKey] doubleValue]
                          delay:0
                        options:curve | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{ [self.view layoutIfNeeded]; }
                     completion:nil];
}

#pragma mark - Actions

- (void)doneTapped:(id)sender {
    [self.textView resignFirstResponder];
}

- (void)shareTapped:(UIBarButtonItem *)sender {
    [self flushEdits];
    UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[ self.textView.text ]
                                                                        applicationActivities:nil];
    share.excludedActivityTypes = @[ UIActivityTypeAssignToContact, UIActivityTypeAddToReadingList ];
    share.popoverPresentationController.barButtonItem = sender;
    __weak typeof(self) weakSelf = self;
    share.completionWithItemsHandler = ^(UIActivityType type, BOOL completed, NSArray *returned, NSError *error) {
        if (completed) weakSelf.navigationItem.prompt = NSLocalizedString(@"Shared", nil);
    };
    [self presentViewController:share animated:YES completion:nil];
}

- (void)deleteTapped:(UIBarButtonItem *)sender {
    if (self.note.blank && self.textView.text.length == 0) {
        [self.navigationController popViewControllerAnimated:YES];
        return;
    }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil
                                                                   message:NSLocalizedString(@"You can undo this for a few seconds.", nil)
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Delete Note", nil)
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
                                                [self flushEdits];
                                                if ([self.delegate respondsToSelector:@selector(editor:deleteNote:)]) {
                                                    [self.delegate editor:self deleteNote:self.note];
                                                }
                                            }]];
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = sender;
    [self presentViewController:sheet animated:YES completion:nil];
}

@end
