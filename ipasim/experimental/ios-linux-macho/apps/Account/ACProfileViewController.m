#import "ACProfileViewController.h"

typedef NS_ENUM(NSInteger, ACSection) {
    ACSectionProfile,
    ACSectionActivity,
    ACSectionSecurity,
    ACSectionPages,
    ACSectionLogOut,
    ACSectionCount,
};

@interface ACProfileViewController ()
@property (nonatomic, strong) ACSession *session;
@property (nonatomic, copy) NSDictionary *profile;
@property (nonatomic, copy) NSArray<NSDictionary *> *activity;
@property (nonatomic, strong) NSError *error;
@property (nonatomic, strong) UISwitch *biometricsSwitch;
@property (nonatomic, strong) NSISO8601DateFormatter *parser;
@property (nonatomic, strong) NSDateFormatter *formatter;
@end

@implementation ACProfileViewController

- (instancetype)initWithSession:(ACSession *)session
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _session = session;
        _parser = [[NSISO8601DateFormatter alloc] init];
        _formatter = [[NSDateFormatter alloc] init];
        _formatter.dateStyle = NSDateFormatterMediumStyle;
        _formatter.timeStyle = NSDateFormatterShortStyle;
        self.title = NSLocalizedString(@"Account", nil);
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemRefresh target:self action:@selector(reload)];
    self.navigationItem.backButtonTitle = NSLocalizedString(@"Back", nil);
    self.biometricsSwitch = [[UISwitch alloc] init];
    self.biometricsSwitch.accessibilityIdentifier = @"biometrics";
    [self.biometricsSwitch addTarget:self action:@selector(biometricsChanged) forControlEvents:UIControlEventValueChanged];
    [self reload];
}

- (void)reload
{
    // Both at once; when the token is too old both are refused, and one renewal serves both.
    dispatch_group_t group = dispatch_group_create();
    __block NSError *failure = nil;
    __block NSDictionary *profile = nil, *activity = nil;
    self.navigationItem.rightBarButtonItem.enabled = NO;
    dispatch_group_enter(group);
    [self.session.client get:@"/api/profile" completion:^(NSDictionary *json, NSError *error) {
        profile = json;
        failure = failure ?: error;
        dispatch_group_leave(group);
    }];
    dispatch_group_enter(group);
    [self.session.client get:@"/api/activity" completion:^(NSDictionary *json, NSError *error) {
        activity = json;
        failure = failure ?: error;
        dispatch_group_leave(group);
    }];
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        self.navigationItem.rightBarButtonItem.enabled = YES;
        self.profile = profile ?: self.profile;
        self.activity = activity[@"entries"] ?: self.activity;
        self.error = failure;
        [self.tableView reloadData];
    });
}

- (void)biometricsChanged
{
    BOOL wanted = self.biometricsSwitch.on;
    [self.session changeUnlocksWithBiometrics:wanted completion:^(BOOL changed) {
        [self.biometricsSwitch setOn:changed ? wanted : !wanted animated:YES];
    }];
}

- (NSArray<NSArray<NSString *> *> *)pages
{
    return @[
        @[ NSLocalizedString(@"Terms of Service", nil), @"/terms" ],
        @[ NSLocalizedString(@"Statement", nil), @"/statement" ],
        @[ NSLocalizedString(@"Partner Offers", nil), @"/partner" ],
    ];
}

#pragma mark - UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return ACSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    switch ((ACSection)section) {
        case ACSectionProfile: return 3;
        case ACSectionActivity: return self.activity.count;
        case ACSectionSecurity: return self.session.biometricsAvailable ? 2 : 1;
        case ACSectionPages: return self.pages.count;
        case ACSectionLogOut: return 1;
        case ACSectionCount: break;
    }
    return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    switch ((ACSection)section) {
        case ACSectionActivity: return self.activity.count > 0 ? NSLocalizedString(@"Recent activity", nil) : nil;
        case ACSectionSecurity: return NSLocalizedString(@"Security", nil);
        default: return nil;
    }
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return section == ACSectionProfile ? self.error.localizedDescription : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString * const identifier = @"row";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:identifier];
    cell.accessoryView = nil;
    cell.accessoryType = UITableViewCellAccessoryNone;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.textLabel.textColor = [UIColor labelColor];
    cell.textLabel.textAlignment = NSTextAlignmentNatural;
    cell.detailTextLabel.text = nil;

    switch ((ACSection)indexPath.section) {
        case ACSectionProfile: {
            NSString *key = @[ @"name", @"email", @"plan" ][indexPath.row];
            cell.textLabel.text = @[ NSLocalizedString(@"Name", nil), NSLocalizedString(@"Email", nil), NSLocalizedString(@"Plan", nil) ][indexPath.row];
            cell.detailTextLabel.text = self.profile[key] ?: @"\u2013";
            break;
        }
        case ACSectionActivity: {
            NSDictionary *entry = self.activity[indexPath.row];
            NSDate *date = [self.parser dateFromString:entry[@"at"]];
            cell.textLabel.text = entry[@"what"];
            cell.detailTextLabel.text = date ? [self.formatter stringFromDate:date] : nil;
            break;
        }
        case ACSectionSecurity:
            if (indexPath.row == 0) {
                NSArray<NSString *> *names = [self.session cookieNames];
                cell.textLabel.text = NSLocalizedString(@"Cookies", nil);
                cell.detailTextLabel.text = names.count > 0 ? [names componentsJoinedByString:@", "] : NSLocalizedString(@"None", nil);
            } else {
                cell.textLabel.text = [NSString stringWithFormat:NSLocalizedString(@"Unlock with %@", nil), self.session.biometricsName];
                self.biometricsSwitch.on = self.session.unlocksWithBiometrics;
                cell.accessoryView = self.biometricsSwitch;
            }
            break;
        case ACSectionPages:
            cell.textLabel.text = self.pages[indexPath.row][0];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            break;
        case ACSectionLogOut:
            cell.textLabel.text = NSLocalizedString(@"Log Out", nil);
            cell.textLabel.textColor = [UIColor systemRedColor];
            cell.selectionStyle = UITableViewCellSelectionStyleDefault;
            break;
        case ACSectionCount:
            break;
    }
    return cell;
}

#pragma mark - UITableViewDelegate

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == ACSectionPages) {
        NSArray<NSString *> *page = self.pages[indexPath.row];
        ACPageViewController *controller = [[ACPageViewController alloc] initWithSession:self.session title:page[0] path:page[1]];
        [self.navigationController pushViewController:controller animated:YES];
    } else if (indexPath.section == ACSectionLogOut) {
        [tableView deselectRowAtIndexPath:indexPath animated:YES];
        [self confirmLogOutFromView:[tableView cellForRowAtIndexPath:indexPath]];
    }
}

- (void)confirmLogOutFromView:(UIView *)view
{
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil message:NSLocalizedString(@"You will need your password to come back.", nil) preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Log Out Now", nil) style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self.session logOut];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = view;
    sheet.popoverPresentationController.sourceRect = view.bounds;
    [self presentViewController:sheet animated:YES completion:nil];
}

@end

@implementation ACPageViewController {
    ACSession *_session;
    NSString *_path;
    UITextView *_textView;
}

- (instancetype)initWithSession:(ACSession *)session title:(NSString *)title path:(NSString *)path
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _session = session;
        _path = [path copy];
        self.title = title;
    }
    return self;
}

- (void)loadView
{
    _textView = [[UITextView alloc] init];
    _textView.editable = NO;
    _textView.alwaysBounceVertical = YES;
    _textView.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    _textView.textContainerInset = UIEdgeInsetsMake(16, 12, 16, 12);
    _textView.accessibilityIdentifier = @"page";
    self.view = _textView;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    __weak ACPageViewController *weakSelf = self;
    [_session.client loadPage:_path completion:^(NSString *text, NSError *error) {
        ACPageViewController *controller = weakSelf;
        if (!controller) {
            return;
        }
        if ([error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled) { // no PIN
            [controller.navigationController popViewControllerAnimated:YES];
            return;
        }
        controller->_textView.text = text ?: error.localizedDescription;
        controller->_textView.textColor = error ? [UIColor secondaryLabelColor] : [UIColor labelColor];
    }];
}

@end
