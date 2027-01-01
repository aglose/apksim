#import "RDRFeedViewController.h"
#import "RDRArticleCell.h"
#import "RDRArticleViewController.h"

static NSString *const kHeaderIdentifier = @"Header";

/// Shown behind an empty list: a line, an explanation and a button.
@interface RDRPlaceholderView : UIView
- (instancetype)initWithTitle:(NSString *)title message:(NSString *)message button:(NSString *)button target:(id)target action:(SEL)action;
@end

@implementation RDRPlaceholderView

- (instancetype)initWithTitle:(NSString *)title message:(NSString *)message button:(NSString *)buttonTitle target:(id)target action:(SEL)action {
    if ((self = [super initWithFrame:CGRectZero])) {
        UILabel *titleLabel = [[UILabel alloc] init];
        titleLabel.text = title;
        titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleTitle2];
        titleLabel.textAlignment = NSTextAlignmentCenter;
        titleLabel.numberOfLines = 0;

        UILabel *messageLabel = [[UILabel alloc] init];
        messageLabel.text = message;
        messageLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        messageLabel.textColor = [UIColor secondaryLabelColor];
        messageLabel.textAlignment = NSTextAlignmentCenter;
        messageLabel.numberOfLines = 0;

        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:buttonTitle forState:UIControlStateNormal];
        button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
        [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];

        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ titleLabel, messageLabel, button ]];
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 8;
        [stack setCustomSpacing:20 afterView:messageLabel];
        [self addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.centerYAnchor constraintEqualToAnchor:self.safeAreaLayoutGuide.centerYAnchor],
            [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:40],
            [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-40],
        ]];
    }
    return self;
}

@end

@interface RDRFeedViewController ()
@property (nonatomic, strong) RDRArticleStore *store;
@property (nonatomic, copy) NSArray<RDRArticle *> *articles; // what the table shows
@property (nonatomic, strong) UIActivityIndicatorView *footerSpinner;
@property (nonatomic, strong) UIButton *footerButton;
@property (nonatomic, strong) UIBarButtonItem *markAllItem;
@end

@implementation RDRFeedViewController

- (instancetype)initWithStore:(RDRArticleStore *)store {
    if ((self = [super initWithStyle:UITableViewStylePlain])) {
        _store = store;
        _articles = store.articles;
    }
    return self;
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 112;
    self.tableView.sectionHeaderHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedSectionHeaderHeight = 28;
    [self.tableView registerClass:[RDRArticleCell class] forCellReuseIdentifier:RDRArticleCell.reuseIdentifier];
    [self.tableView registerClass:[RDRListHeaderView class] forHeaderFooterViewReuseIdentifier:kHeaderIdentifier];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                           target:self
                                                                                           action:@selector(addFeed:)];
    self.markAllItem = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"Mark All", nil)
                                                        style:UIBarButtonItemStylePlain
                                                       target:self
                                                       action:@selector(confirmMarkAll:)];
    self.navigationItem.leftBarButtonItem = self.markAllItem;
    self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;

    self.refreshControl = [[UIRefreshControl alloc] init];
    [self.refreshControl addTarget:self action:@selector(refreshPulled:) forControlEvents:UIControlEventValueChanged];

    [self buildFooter];

    NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
    [center addObserver:self selector:@selector(storeDidChange:) name:RDRStoreDidChangeNotification object:self.store];
    [center addObserver:self selector:@selector(articleDidChange:) name:RDRStoreArticleDidChangeNotification object:self.store];
    [self showStore];
    [self.store refresh];
}

- (void)buildFooter {
    UIView *footer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, 56)];
    footer.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.footerSpinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.footerSpinner.center = CGPointMake(CGRectGetMidX(footer.bounds), CGRectGetMidY(footer.bounds));
    self.footerSpinner.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin;
    [footer addSubview:self.footerSpinner];
    self.footerButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.footerButton.frame = footer.bounds;
    self.footerButton.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    [self.footerButton addTarget:self action:@selector(retryLoadingMore:) forControlEvents:UIControlEventTouchUpInside];
    [footer addSubview:self.footerButton];
    self.tableView.tableFooterView = footer;
}

#pragma mark - Store

- (void)storeDidChange:(NSNotification *)notification {
    [self showStore];
}

- (void)articleDidChange:(NSNotification *)notification {
    NSUInteger row = [self.articles indexOfObject:notification.userInfo[RDRStoreArticleKey]];
    if (row != NSNotFound) {
        [self.tableView reloadRowsAtIndexPaths:@[ [NSIndexPath indexPathForRow:row inSection:0] ] withRowAnimation:UITableViewRowAnimationNone];
    }
    [self updateHeader];
}

- (void)showStore {
    RDRArticleStore *store = self.store;
    self.title = store.feedTitle ?: NSLocalizedString(@"Reader", nil);
    self.articles = store.articles;
    self.markAllItem.enabled = store.unreadCount > 0;
    [self.tableView reloadData];

    if (store.state != RDRStoreStateRefreshing && self.refreshControl.isRefreshing) {
        [self.refreshControl endRefreshing];
    }
    [self showPlaceholder];
    [self showFooter];
    [self showBanner:store.showsSavedCopy ? [self bannerTextForError:store.refreshError] : nil];
}

- (void)showPlaceholder {
    RDRArticleStore *store = self.store;
    UIView *background = nil;
    if (self.articles.count == 0) {
        if (store.state == RDRStoreStateNoFeed) {
            background = [[RDRPlaceholderView alloc] initWithTitle:NSLocalizedString(@"No Feed Yet", nil)
                                                           message:NSLocalizedString(@"Add the address of a news feed to start reading.", nil)
                                                            button:NSLocalizedString(@"Add Feed", nil)
                                                            target:self
                                                            action:@selector(addFeed:)];
        } else if (store.state == RDRStoreStateRefreshing) {
            UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleLarge];
            [spinner startAnimating];
            background = spinner;
        } else if (store.refreshError) {
            background = [[RDRPlaceholderView alloc] initWithTitle:NSLocalizedString(@"Can\u2019t Load Articles", nil)
                                                           message:store.refreshError.localizedDescription
                                                            button:NSLocalizedString(@"Try Again", nil)
                                                            target:self
                                                            action:@selector(retry:)];
        } else {
            background = [[RDRPlaceholderView alloc] initWithTitle:NSLocalizedString(@"Nothing Here", nil)
                                                           message:NSLocalizedString(@"This feed has no articles.", nil)
                                                            button:NSLocalizedString(@"Refresh", nil)
                                                            target:self
                                                            action:@selector(retry:)];
        }
    }
    self.tableView.backgroundView = background;
    self.tableView.separatorStyle = background ? UITableViewCellSeparatorStyleNone : UITableViewCellSeparatorStyleSingleLine;
}

- (void)showFooter {
    RDRArticleStore *store = self.store;
    self.tableView.tableFooterView.hidden = self.articles.count == 0;
    if (store.state == RDRStoreStateLoadingMore) {
        [self.footerSpinner startAnimating];
        self.footerButton.hidden = YES;
        return;
    }
    [self.footerSpinner stopAnimating];
    self.footerButton.hidden = store.state == RDRStoreStateRefreshing || store.refreshError || (store.hasMore && !store.loadMoreError);
    self.footerButton.enabled = store.loadMoreError != nil;
    [self.footerButton setTitle:NSLocalizedString(@"Couldn\u2019t load more. Tap to retry.", nil) forState:UIControlStateNormal];
    [self.footerButton setTitle:NSLocalizedString(@"You\u2019re all caught up", nil) forState:UIControlStateDisabled];
}

- (NSString *)bannerTextForError:(NSError *)error {
    return [error.domain isEqualToString:NSURLErrorDomain]
        ? NSLocalizedString(@"You\u2019re offline. Showing saved articles.", nil)
        : NSLocalizedString(@"Couldn\u2019t refresh. Showing saved articles.", nil);
}

- (void)showBanner:(NSString *)text {
    if (!text) {
        self.tableView.tableHeaderView = nil;
        return;
    }
    UILabel *label = [[UILabel alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.text = text;
    label.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    label.numberOfLines = 0;
    label.textAlignment = NSTextAlignmentCenter;
    UIView *banner = [[UIView alloc] init];
    banner.backgroundColor = [[UIColor systemYellowColor] colorWithAlphaComponent:0.35];
    [banner addSubview:label];
    // Below 1000: the header is measured before the table gives it a width.
    NSLayoutConstraint *trailing = [label.trailingAnchor constraintEqualToAnchor:banner.trailingAnchor constant:-16];
    trailing.priority = UILayoutPriorityRequired - 1;
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintEqualToAnchor:banner.leadingAnchor constant:16],
        trailing,
        [label.topAnchor constraintEqualToAnchor:banner.topAnchor constant:10],
        [label.bottomAnchor constraintEqualToAnchor:banner.bottomAnchor constant:-10],
    ]];
    CGSize fitting = [banner systemLayoutSizeFittingSize:CGSizeMake(self.tableView.bounds.size.width, 0)
                           withHorizontalFittingPriority:UILayoutPriorityRequired
                                 verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    banner.frame = CGRectMake(0, 0, self.tableView.bounds.size.width, fitting.height);
    self.tableView.tableHeaderView = banner;
}

- (NSString *)countText {
    NSUInteger unread = self.store.unreadCount;
    if (unread == 0) {
        return NSLocalizedString(@"No unread articles", nil);
    }
    return unread == 1 ? NSLocalizedString(@"1 unread article", nil)
                       : [NSString localizedStringWithFormat:NSLocalizedString(@"%lu unread articles", nil), (unsigned long)unread];
}

- (void)updateHeader {
    RDRListHeaderView *header = (RDRListHeaderView *)[self.tableView headerViewForSection:0];
    header.countLabel.text = [self countText];
    self.markAllItem.enabled = self.store.unreadCount > 0;
}

#pragma mark - Actions

- (void)refreshPulled:(UIRefreshControl *)sender {
    if (self.store.feedURL) {
        [self.store refresh];
    } else {
        [sender endRefreshing];
    }
}

- (void)retry:(id)sender {
    [self.store refresh];
}

- (void)retryLoadingMore:(id)sender {
    [self.store loadMore];
}

- (void)addFeed:(id)sender {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"Add Feed", nil)
                                                                   message:NSLocalizedString(@"Enter the address of a JSON feed.", nil)
                                                            preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction *add = [UIAlertAction actionWithTitle:NSLocalizedString(@"Subscribe", nil)
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
        NSString *text = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        [self.store subscribeToFeedAtURL:[NSURL URLWithString:text]];
    }];
    add.enabled = NO;
    __weak UIAlertAction *weakAdd = add;
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = @"https://example.com/feed.json";
        field.keyboardType = UIKeyboardTypeURL;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        [field addAction:[UIAction actionWithHandler:^(UIAction *action) {
            NSURL *url = [NSURL URLWithString:((UITextField *)action.sender).text ?: @""];
            weakAdd.enabled = [url.scheme hasPrefix:@"http"] && url.host.length > 0;
        }] forControlEvents:UIControlEventEditingChanged];
    }];
    [alert addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:add];
    alert.preferredAction = add;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmMarkAll:(UIBarButtonItem *)sender {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Mark All as Read", nil)
                                              style:UIAlertActionStyleDestructive
                                            handler:^(UIAlertAction *action) {
        [self.store markAllRead];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = sender;
    [self presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Table view

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return (NSInteger)self.articles.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    RDRArticleCell *cell = [tableView dequeueReusableCellWithIdentifier:RDRArticleCell.reuseIdentifier forIndexPath:indexPath];
    RDRArticle *article = self.articles[indexPath.row];
    [cell configureWithArticle:article read:[self.store isRead:article]];
    return cell;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section {
    if (self.articles.count == 0) {
        return nil;
    }
    RDRListHeaderView *header = [tableView dequeueReusableHeaderFooterViewWithIdentifier:kHeaderIdentifier];
    header.countLabel.text = [self countText];
    return header;
}

- (CGFloat)tableView:(UITableView *)tableView heightForHeaderInSection:(NSInteger)section {
    return self.articles.count == 0 ? 0 : UITableViewAutomaticDimension;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath {
    if ([self isNearEnd:indexPath]) {
        // Not from here: the store's change reloads the table, which is laying itself out now.
        dispatch_async(dispatch_get_main_queue(), ^{
            [self loadMoreIfNeeded];
        });
    }
}

- (BOOL)isNearEnd:(NSIndexPath *)indexPath {
    return indexPath && indexPath.row >= (NSInteger)self.articles.count - 3;
}

/// Looks again, because the page may have arrived or failed since. After a failure it is up to the reader.
- (void)loadMoreIfNeeded {
    if (!self.store.loadMoreError && [self isNearEnd:self.tableView.indexPathsForVisibleRows.lastObject]) {
        [self.store loadMore];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    RDRArticle *article = self.articles[indexPath.row];
    [self.store setRead:YES forArticle:article];
    RDRArticleViewController *controller = [[RDRArticleViewController alloc] initWithArticle:article store:self.store];
    [self.navigationController pushViewController:controller animated:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    RDRArticle *article = self.articles[indexPath.row];
    BOOL read = [self.store isRead:article];
    UIContextualAction *toggle = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
                                                                         title:read ? NSLocalizedString(@"Unread", nil) : NSLocalizedString(@"Read", nil)
                                                                       handler:^(UIContextualAction *action, UIView *view, void (^done)(BOOL)) {
        [self.store setRead:!read forArticle:article];
        done(YES);
    }];
    toggle.backgroundColor = [UIColor systemBlueColor];
    return [UISwipeActionsConfiguration configurationWithActions:@[ toggle ]];
}

@end
