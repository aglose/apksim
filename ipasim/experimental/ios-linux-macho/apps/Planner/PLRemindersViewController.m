#import "PLRemindersViewController.h"
#import "PLReminderScheduler.h"

@implementation PLRemindersViewController {
    PLReminderScheduler *_scheduler;
    NSArray<UNNotificationRequest *> *_requests;
    BOOL _allowed;
}

- (instancetype)initWithScheduler:(PLReminderScheduler *)scheduler
{
    if (self = [super initWithStyle:UITableViewStyleGrouped]) {
        _scheduler = scheduler;
        _allowed = YES;
        self.title = @"Reminders";
        self.tabBarItem.image = [UIImage systemImageNamed:@"bell"];
        self.tabBarItem.tag = 3;
        // The tab's badge counts them also before the screen was opened.
        [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:PLRemindersDidChangeNotification object:nil];
        [self refresh];
    }
    return self;
}

- (void)refresh
{
    [_scheduler fetchPending:^(NSArray<UNNotificationRequest *> *requests, BOOL allowed) {
        self->_allowed = allowed;
        self->_requests = [requests sortedArrayUsingComparator:^NSComparisonResult(UNNotificationRequest *a, UNNotificationRequest *b) {
            return [a.content.title compare:b.content.title];
        }];
        self.navigationController.tabBarItem.badgeValue = requests.count > 0 ? @(requests.count).stringValue : nil;
        if (self.isViewLoaded) [self.tableView reloadData];
    }];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return _requests.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (!_allowed) return @"Notifications are turned off for Planner. You can allow them in Settings.";
    return _requests.count == 0 ? @"No reminders are waiting." : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Request"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Request"];
    UNNotificationRequest *request = _requests[indexPath.row];
    UNCalendarNotificationTrigger *trigger = (UNCalendarNotificationTrigger *)request.trigger;
    cell.textLabel.text = request.content.title;
    NSString *next = [NSDateFormatter localizedStringFromDate:trigger.nextTriggerDate
                                                    dateStyle:NSDateFormatterMediumStyle
                                                    timeStyle:NSDateFormatterShortStyle];
    cell.detailTextLabel.text = trigger.repeats ? [next stringByAppendingString:@", repeats"] : next;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

@end
