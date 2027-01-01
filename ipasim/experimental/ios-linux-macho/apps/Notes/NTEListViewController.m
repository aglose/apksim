#import "NTEListViewController.h"
#import "NTEEditorViewController.h"
#import "NTENoteCell.h"
#import "NTENoteStore.h"
#import "NTEUndoBar.h"

@interface NTEListViewController () <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate, NTEEditorViewControllerDelegate>
@property (nonatomic, strong) NTENoteStore *store;
@property (nonatomic, copy) NSArray<NTESection *> *sections;
@property (nonatomic, copy, nullable) NSString *query;

@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UISearchBar *searchBar;
@property (nonatomic, strong) UIView *emptyView;
@property (nonatomic, strong) UILabel *emptyLabel;
@property (nonatomic, strong) UIButton *samplesButton;
@property (nonatomic, strong) UIBarButtonItem *composeItem;
@property (nonatomic, strong) UIBarButtonItem *sortItem;
@property (nonatomic, strong) NSUndoManager *deletions;
@end

@implementation NTEListViewController

- (instancetype)initWithStore:(NTENoteStore *)store {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _store = store;
        _sections = @[];
        _deletions = [[NSUndoManager alloc] init];
        self.title = NSLocalizedString(@"Notes", nil);
    }
    return self;
}

#pragma mark - View

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    self.tableView = [[UITableView alloc] initWithFrame:self.view.bounds style:UITableViewStylePlain];
    self.tableView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    self.tableView.estimatedRowHeight = 64;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.tableView.tableFooterView = [[UIView alloc] init];
    [self.tableView registerClass:[NTENoteCell class] forCellReuseIdentifier:NTENoteCell.reuseIdentifier];
    [self.view addSubview:self.tableView];

    self.searchBar = [[UISearchBar alloc] init];
    self.searchBar.placeholder = NSLocalizedString(@"Search Notes", nil);
    self.searchBar.searchBarStyle = UISearchBarStyleMinimal;
    self.searchBar.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.searchBar.delegate = self;
    [self.searchBar sizeToFit];
    self.tableView.tableHeaderView = self.searchBar;

    [self buildEmptyView];

    self.composeItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCompose
                                                                     target:self
                                                                     action:@selector(composeTapped:)];
    self.sortItem = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"Sort", nil) menu:[self sortMenu]];
    self.navigationItem.leftBarButtonItem = self.editButtonItem;
    self.navigationItem.rightBarButtonItems = @[ self.composeItem, self.sortItem ];
    [self reload];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    NSIndexPath *selected = self.tableView.indexPathForSelectedRow;
    if (selected) [self.tableView deselectRowAtIndexPath:selected animated:animated];
    [self reload];
}

- (void)buildEmptyView {
    self.emptyLabel = [[UILabel alloc] init];
    self.emptyLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
    self.emptyLabel.textColor = [UIColor secondaryLabelColor];
    self.emptyLabel.textAlignment = NSTextAlignmentCenter;
    self.emptyLabel.numberOfLines = 0;
    self.samplesButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.samplesButton setTitle:NSLocalizedString(@"Add Sample Notes", nil) forState:UIControlStateNormal];
    [self.samplesButton addTarget:self action:@selector(samplesTapped:) forControlEvents:UIControlEventTouchUpInside];

    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ self.emptyLabel, self.samplesButton ]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    self.emptyView = [[UIView alloc] initWithFrame:self.tableView.bounds];
    [self.emptyView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.centerXAnchor constraintEqualToAnchor:self.emptyView.centerXAnchor],
        [stack.centerYAnchor constraintEqualToAnchor:self.emptyView.centerYAnchor],
        [stack.widthAnchor constraintLessThanOrEqualToAnchor:self.emptyView.widthAnchor constant:-48],
    ]];
}

#pragma mark - Content

- (void)reload {
    self.sections = [self.store sectionsMatchingQuery:self.query];
    [self.tableView reloadData];
    [self updateChrome];
}

- (void)updateChrome {
    NSUInteger total = self.store.notes.count;
    BOOL empty = self.sections.count == 0;
    if (empty) {
        self.emptyLabel.text = self.query.length > 0
            ? [NSString stringWithFormat:NSLocalizedString(@"No Results for “%@”", nil), self.query]
            : NSLocalizedString(@"No Notes", nil);
        self.samplesButton.hidden = total > 0 || self.query.length > 0;
    }
    self.tableView.backgroundView = empty ? self.emptyView : nil;
    self.editButtonItem.enabled = !empty || self.editing;
}

- (NTENote *)noteAtIndexPath:(NSIndexPath *)indexPath {
    return self.sections[indexPath.section].notes[indexPath.row];
}

- (nullable NSIndexPath *)indexPathOfNote:(NTENote *)note inSections:(NSArray<NTESection *> *)sections {
    __block NSIndexPath *found = nil;
    [sections enumerateObjectsUsingBlock:^(NTESection *section, NSUInteger index, BOOL *stop) {
        NSUInteger row = [section.notes indexOfObject:note];
        if (row == NSNotFound) return;
        found = [NSIndexPath indexPathForRow:row inSection:index];
        *stop = YES;
    }];
    return found;
}

/// Animates one note out of, into or within the list, after the store has changed.
- (void)animateChangeOfNote:(NTENote *)note completion:(nullable void (^)(void))completion {
    NSArray<NTESection *> *old = self.sections;
    NSArray<NTESection *> *new = [self.store sectionsMatchingQuery:self.query];
    NSIndexPath *from = [self indexPathOfNote:note inSections:old];
    NSIndexPath *to = [self indexPathOfNote:note inSections:new];
    NSArray<NSString *> *newTitles = [new valueForKey:@"title"];
    NSArray<NSString *> *oldTitles = [old valueForKey:@"title"];

    [self.tableView performBatchUpdates:^{
        self.sections = new;
        if (from) {
            if ([newTitles containsObject:oldTitles[from.section]]) {
                [self.tableView deleteRowsAtIndexPaths:@[ from ] withRowAnimation:UITableViewRowAnimationAutomatic];
            } else {
                [self.tableView deleteSections:[NSIndexSet indexSetWithIndex:from.section] withRowAnimation:UITableViewRowAnimationFade];
            }
        }
        if (to) {
            if ([oldTitles containsObject:newTitles[to.section]]) {
                [self.tableView insertRowsAtIndexPaths:@[ to ] withRowAnimation:UITableViewRowAnimationAutomatic];
            } else {
                [self.tableView insertSections:[NSIndexSet indexSetWithIndex:to.section] withRowAnimation:UITableViewRowAnimationFade];
            }
        }
    } completion:^(BOOL finished) {
        if (completion) completion();
    }];
    [self updateChrome];
}

#pragma mark - Actions

- (void)composeTapped:(id)sender {
    [self.searchBar resignFirstResponder];
    [self openNote:[self.store addNoteWithText:@"" date:[NSDate date]] editing:YES];
}

- (void)samplesTapped:(id)sender {
    [self.store addSampleNotes];
    [self reload];
}

- (UIMenu *)sortMenu {
    __weak typeof(self) weakSelf = self;
    UIAction * (^choice)(NSString *, NTESortOrder) = ^UIAction *(NSString *title, NTESortOrder order) {
        UIAction *action = [UIAction actionWithTitle:title image:nil identifier:nil handler:^(UIAction *chosen) {
            weakSelf.store.sortOrder = order;
            weakSelf.sortItem.menu = [weakSelf sortMenu];
            [weakSelf reload];
        }];
        action.state = weakSelf.store.sortOrder == order ? UIMenuElementStateOn : UIMenuElementStateOff;
        return action;
    };
    return [UIMenu menuWithTitle:NSLocalizedString(@"Sort Notes", nil)
                        children:@[
                            choice(NSLocalizedString(@"Date Edited", nil), NTESortOrderDate),
                            choice(NSLocalizedString(@"Title", nil), NTESortOrderTitle),
                        ]];
}

- (void)openNote:(NTENote *)note editing:(BOOL)editing {
    NTEEditorViewController *editor = [[NTEEditorViewController alloc] initWithNote:note];
    editor.delegate = self;
    editor.startsEditing = editing;
    [self.navigationController pushViewController:editor animated:YES];
}

- (void)deleteNoteAtIndexPath:(NSIndexPath *)indexPath {
    NTENote *note = [self noteAtIndexPath:indexPath];
    [self.store removeNote:note];
    [self.deletions registerUndoWithTarget:self handler:^(NTEListViewController *target) {
        [target.store restoreNote:note];
        [target animateChangeOfNote:note completion:nil];
    }];
    [self.deletions setActionName:NSLocalizedString(@"Delete Note", nil)];
    [self animateChangeOfNote:note completion:nil];

    __weak typeof(self) weakSelf = self;
    [NTEUndoBar showInView:self.view
                   message:[NSString stringWithFormat:NSLocalizedString(@"“%@” deleted", nil), note.title]
               actionTitle:NSLocalizedString(@"Undo", nil)
                   handler:^{
                       if (weakSelf.deletions.canUndo) [weakSelf.deletions undo];
                   }];
}

- (void)setEditing:(BOOL)editing animated:(BOOL)animated {
    [super setEditing:editing animated:animated];
    [self.tableView setEditing:editing animated:animated];
    self.composeItem.enabled = !editing;
    self.sortItem.enabled = !editing;
    self.searchBar.userInteractionEnabled = !editing;
    self.searchBar.alpha = editing ? 0.4 : 1;
    [self updateChrome];
}

#pragma mark - NTEEditorViewControllerDelegate

- (void)editor:(NTEEditorViewController *)editor didChangeText:(NSString *)text ofNote:(NTENote *)note {
    [self.store updateNote:note text:text];
}

- (void)editor:(NTEEditorViewController *)editor didFinishWithNote:(NTENote *)note {
    if (note.blank) [self.store removeNote:note];
    [self reload];
}

- (void)editor:(NTEEditorViewController *)editor deleteNote:(NTENote *)note {
    [self.navigationController popToViewController:self animated:YES];
    [self reload];  // a note that was just written is not in the list yet
    NSIndexPath *indexPath = [self indexPathOfNote:note inSections:self.sections];
    if (indexPath) [self deleteNoteAtIndexPath:indexPath];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.sections[section].notes.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.sections[section].title;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    NTENoteCell *cell = [tableView dequeueReusableCellWithIdentifier:NTENoteCell.reuseIdentifier forIndexPath:indexPath];
    [cell configureWithNote:[self noteAtIndexPath:indexPath] highlighting:self.query];
    return cell;
}

- (void)tableView:(UITableView *)tableView
    commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
     forRowAtIndexPath:(NSIndexPath *)indexPath {
    if (editingStyle == UITableViewCellEditingStyleDelete) [self deleteNoteAtIndexPath:indexPath];
}

- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath {
    return self.sections[indexPath.section].pinnedSection && self.query.length == 0;
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)source toIndexPath:(NSIndexPath *)destination {
    [self.store movePinnedNoteFromIndex:source.row toIndex:destination.row];
    self.sections = [self.store sectionsMatchingQuery:self.query];
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [self.searchBar resignFirstResponder];
    [self openNote:[self noteAtIndexPath:indexPath] editing:NO];
}

- (NSIndexPath *)tableView:(UITableView *)tableView
    targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)source
                         toProposedIndexPath:(NSIndexPath *)proposed {
    if (proposed.section == source.section) return proposed;
    // Dates decide the order below the pinned notes: a note dragged there stays the last pinned one.
    NSInteger last = [tableView numberOfRowsInSection:source.section] - 1;
    return [NSIndexPath indexPathForRow:proposed.section < source.section ? 0 : last inSection:source.section];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    NTENote *note = [self noteAtIndexPath:indexPath];
    NSString *title = note.pinned ? NSLocalizedString(@"Unpin", nil) : NSLocalizedString(@"Pin", nil);
    UIContextualAction *pin = [UIContextualAction
        contextualActionWithStyle:UIContextualActionStyleNormal
                            title:title
                          handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
                              [self.store setPinned:!note.pinned forNote:note];
                              completion(YES);
                              [self animateChangeOfNote:note completion:nil];
                          }];
    pin.backgroundColor = [UIColor systemOrangeColor];
    return [UISwipeActionsConfiguration configurationWithActions:@[ pin ]];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView
    trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    UIContextualAction *delete = [UIContextualAction
        contextualActionWithStyle:UIContextualActionStyleDestructive
                            title:NSLocalizedString(@"Delete", nil)
                          handler:^(UIContextualAction *action, UIView *sourceView, void (^completion)(BOOL)) {
                              [self deleteNoteAtIndexPath:indexPath];
                              completion(YES);
                          }];
    return [UISwipeActionsConfiguration configurationWithActions:@[ delete ]];
}

#pragma mark - UISearchBarDelegate

- (void)searchBarTextDidBeginEditing:(UISearchBar *)searchBar {
    [searchBar setShowsCancelButton:YES animated:YES];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)searchText {
    self.query = [searchText stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    [self reload];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
}

- (void)searchBarCancelButtonClicked:(UISearchBar *)searchBar {
    searchBar.text = nil;
    self.query = nil;
    [searchBar resignFirstResponder];
    [searchBar setShowsCancelButton:NO animated:YES];
    [self reload];
}

@end
