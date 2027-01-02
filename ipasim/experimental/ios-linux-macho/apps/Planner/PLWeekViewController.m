#import "PLWeekViewController.h"
#import "PLEventStore.h"

@interface PLWeekHeaderView : UITableViewHeaderFooterView
@property (readonly, nonatomic) UILabel *dayLabel;
@property (readonly, nonatomic) UILabel *lengthLabel;
@property (readonly, nonatomic) UIButton *addButton;
@property (copy, nonatomic) void (^addHandler)(void);
@end

@implementation PLWeekHeaderView

- (instancetype)initWithReuseIdentifier:(NSString *)reuseIdentifier
{
    if (self = [super initWithReuseIdentifier:reuseIdentifier]) {
        _dayLabel = [UILabel new];
        _dayLabel.font = [UIFont boldSystemFontOfSize:15];
        _lengthLabel = [UILabel new];
        _lengthLabel.font = [UIFont italicSystemFontOfSize:13];
        _lengthLabel.textColor = UIColor.secondaryLabelColor;
        _addButton = [UIButton buttonWithType:UIButtonTypeContactAdd];
        [_addButton addTarget:self action:@selector(addTapped) forControlEvents:UIControlEventTouchUpInside];
        [_dayLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        NSDictionary *views = @{ @"day" : _dayLabel, @"length" : _lengthLabel, @"add" : _addButton };
        for (UIView *view in views.allValues) {
            view.translatesAutoresizingMaskIntoConstraints = NO;
            [self.contentView addSubview:view];
        }
        [self.contentView addConstraints:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-16-[day]-8-[length]-(>=8)-[add]-16-|"
                                                                                 options:NSLayoutFormatAlignAllCenterY
                                                                                 metrics:nil
                                                                                   views:views]];
        [self.contentView addConstraint:[NSLayoutConstraint constraintWithItem:_dayLabel
                                                                     attribute:NSLayoutAttributeCenterY
                                                                     relatedBy:NSLayoutRelationEqual
                                                                        toItem:self.contentView
                                                                     attribute:NSLayoutAttributeCenterY
                                                                    multiplier:1
                                                                      constant:0]];
    }
    return self;
}

- (void)addTapped
{
    if (self.addHandler) self.addHandler();
}

- (void)prepareForReuse
{
    [super prepareForReuse];
    self.addHandler = nil;
}

@end

@interface PLWeekViewController () <UITableViewDataSource, UITableViewDelegate>
@end

@implementation PLWeekViewController {
    PLEventStore *_store;
    NSCalendar *_calendar;
    NSDate *_weekStart;
    NSArray<NSDate *> *_days;
    NSDictionary<NSDate *, NSArray<PLOccurrence *> *> *_events;
    UITableView *_table;
    UILabel *_rangeLabel;
    NSDateFormatter *_dayFormatter, *_shortFormatter;
}

- (instancetype)initWithStore:(PLEventStore *)store
{
    if (self = [super initWithNibName:nil bundle:nil]) {
        _store = store;
        _calendar = store.calendar;
        _dayFormatter = [NSDateFormatter new];
        [_dayFormatter setLocalizedDateFormatFromTemplate:@"EEEE MMMM d"];
        _shortFormatter = [NSDateFormatter new];
        [_shortFormatter setLocalizedDateFormatFromTemplate:@"MMM d"];
        self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Week" image:[UIImage systemImageNamed:@"list.bullet"] tag:1];
        [self moveToWeekOfDay:NSDate.date];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    _rangeLabel = [UILabel new];
    _rangeLabel.textAlignment = NSTextAlignmentCenter;
    _rangeLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _rangeLabel.textColor = UIColor.secondaryLabelColor;
    _rangeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_rangeLabel];

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.translatesAutoresizingMaskIntoConstraints = NO;
    _table.dataSource = self;
    _table.delegate = self;
    _table.sectionHeaderHeight = 36;
    _table.rowHeight = 36;
    if (@available(iOS 15.0, *)) _table.sectionHeaderTopPadding = 0;
    [_table registerClass:PLWeekHeaderView.class forHeaderFooterViewReuseIdentifier:@"Day"];
    [_table registerClass:UITableViewCell.class forCellReuseIdentifier:@"Event"];
    [self.view addSubview:_table];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSDictionary *views = @{ @"range" : _rangeLabel, @"table" : _table, @"safe" : safe };
    NSMutableArray *constraints = [NSMutableArray array];
    [constraints addObjectsFromArray:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|[table]|" options:0 metrics:nil views:views]];
    [constraints addObjectsFromArray:[NSLayoutConstraint constraintsWithVisualFormat:@"H:|-[range]-|" options:0 metrics:nil views:views]];
    [constraints addObject:[_rangeLabel.topAnchor constraintEqualToAnchor:safe.topAnchor constant:4]];
    [constraints addObjectsFromArray:[NSLayoutConstraint constraintsWithVisualFormat:@"V:[range(24)]-4-[table]|" options:0 metrics:nil views:views]];
    [NSLayoutConstraint activateConstraints:constraints];

    UISwipeGestureRecognizer *next = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(showNextWeek:)];
    next.direction = UISwipeGestureRecognizerDirectionLeft;
    [self.view addGestureRecognizer:next];
    UISwipeGestureRecognizer *previous = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(showPreviousWeek:)];
    previous.direction = UISwipeGestureRecognizerDirectionRight;
    [self.view addGestureRecognizer:previous];

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"This Week"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(showThisWeek:)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Go to…"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(goToDate:)];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self reload];
}

#pragma mark - Weeks

- (void)moveToWeekOfDay:(NSDate *)day
{
    NSDate *start;
    [_calendar rangeOfUnit:NSCalendarUnitWeekOfYear startDate:&start interval:NULL forDate:day];
    _weekStart = start;
}

- (void)reload
{
    NSMutableArray *days = [NSMutableArray array];
    NSMutableDictionary *events = [NSMutableDictionary dictionary];
    for (NSInteger i = 0; i < 7; i++) {
        NSDate *day = [_calendar dateByAddingUnit:NSCalendarUnitDay value:i toDate:_weekStart options:0];
        [days addObject:day];
        events[day] = [_store occurrencesOnDay:day];
    }
    _days = days;
    _events = events;

    // Around New Year the week belongs to a year that is not always the days' own.
    NSDateComponents *week = [_calendar components:NSCalendarUnitWeekOfYear | NSCalendarUnitYearForWeekOfYear fromDate:_weekStart];
    self.navigationItem.title = [NSString stringWithFormat:@"Week %ld, %ld", (long)week.weekOfYear, (long)week.yearForWeekOfYear];
    _rangeLabel.text = [NSString stringWithFormat:@"%@ – %@", [_shortFormatter stringFromDate:_days.firstObject],
                                                  [_shortFormatter stringFromDate:_days.lastObject]];
    [_table reloadData];
}

- (void)showWeek:(NSDate *)day from:(CATransitionSubtype)side
{
    if (side) {
        CATransition *push = [CATransition animation];
        push.type = kCATransitionPush;
        push.subtype = side;
        push.duration = 0.25;
        push.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
        [_table.layer addAnimation:push forKey:@"week"];
    }
    [self moveToWeekOfDay:day];
    [self reload];
}

- (void)showNextWeek:(id)sender
{
    [self showWeek:[_calendar dateByAddingUnit:NSCalendarUnitWeekOfYear value:1 toDate:_weekStart options:0] from:kCATransitionFromRight];
}

- (void)showPreviousWeek:(id)sender
{
    [self showWeek:[_calendar dateByAddingUnit:NSCalendarUnitWeekOfYear value:-1 toDate:_weekStart options:0] from:kCATransitionFromLeft];
}

- (void)showThisWeek:(id)sender
{
    [self showWeek:NSDate.date from:nil];
}

#pragma mark - Prompts

- (void)promptWithTitle:(NSString *)title message:(NSString *)message placeholder:(NSString *)placeholder handler:(void (^)(NSString *text))handler
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.placeholder = placeholder;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"Cancel" style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    UIAlertAction *ok = [UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        handler(weakAlert.textFields.firstObject.text);
    }];
    [alert addAction:ok];
    alert.preferredAction = ok;
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)goToDate:(id)sender
{
    [self promptWithTitle:@"Go to Date" message:nil placeholder:@"2026-12-31" handler:^(NSString *text) {
        NSISO8601DateFormatter *formatter = [NSISO8601DateFormatter new];
        formatter.formatOptions = NSISO8601DateFormatWithFullDate | NSISO8601DateFormatWithDashSeparatorInDate;
        formatter.timeZone = self->_calendar.timeZone;
        NSDate *day = [formatter dateFromString:text];
        if (day) [self showWeek:day from:nil];
    }];
}

/// "Night bus 1:30 2h": a title, a time and how long it takes. Without a time it is an event for the whole day.
- (PLEvent *)eventFromQuickEntry:(NSString *)text onDay:(NSDate *)day
{
    static NSRegularExpression *pattern;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        pattern = [NSRegularExpression regularExpressionWithPattern:@"^(.+?)\\s+([01]?\\d|2[0-3]):([0-5]\\d)(?:\\s+(\\d{1,2})\\s*h)?$"
                                                            options:NSRegularExpressionCaseInsensitive
                                                              error:nil];
    });
    text = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (text.length == 0) return nil;
    NSTextCheckingResult *match = [pattern firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (match == nil) {
        PLEvent *event = [PLEvent eventWithTitle:text start:day minutes:0];
        event.allDay = YES;
        return event;
    }
    NSRange hours = [match rangeAtIndex:4];
    NSDate *start = [_calendar dateBySettingHour:[text substringWithRange:[match rangeAtIndex:2]].integerValue
                                          minute:[text substringWithRange:[match rangeAtIndex:3]].integerValue
                                          second:0
                                          ofDate:day
                                         options:0];
    return [PLEvent eventWithTitle:[text substringWithRange:[match rangeAtIndex:1]]
                             start:start
                           minutes:hours.location == NSNotFound ? 60 : 60 * [text substringWithRange:hours].integerValue];
}

- (void)addToDay:(NSDate *)day
{
    [self promptWithTitle:@"New Event" message:[_dayFormatter stringFromDate:day] placeholder:@"Lunch 12:30 1h" handler:^(NSString *text) {
        PLEvent *event = [self eventFromQuickEntry:text onDay:day];
        if (event == nil) return;
        [self->_store putEvent:event];
        [self reload];
    }];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return _days.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return _events[_days[section]].count;
}

- (UIView *)tableView:(UITableView *)tableView viewForHeaderInSection:(NSInteger)section
{
    NSDate *day = _days[section];
    PLWeekHeaderView *header = [tableView dequeueReusableHeaderFooterViewWithIdentifier:@"Day"];
    NSString *name = [_dayFormatter stringFromDate:day];
    header.dayLabel.text = name;
    header.dayLabel.textColor = [_calendar isDateInToday:day] ? self.view.tintColor : UIColor.labelColor;

    // The days on which the clocks change are an hour shorter or longer.
    NSDate *end = [_calendar dateByAddingUnit:NSCalendarUnitDay value:1 toDate:day options:0];
    NSInteger hours = [_calendar components:NSCalendarUnitHour fromDate:day toDate:end options:0].hour;
    header.lengthLabel.text = hours == 24 ? nil : [NSString stringWithFormat:@"%ld-hour day", (long)hours];

    header.addButton.accessibilityLabel = [@"Add to " stringByAppendingString:name];
    __weak typeof(self) weakSelf = self;
    header.addHandler = ^{ [weakSelf addToDay:day]; };
    return header;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Event" forIndexPath:indexPath];
    PLOccurrence *occurrence = _events[_days[indexPath.section]][indexPath.row];
    UIListContentConfiguration *content = [UIListContentConfiguration valueCellConfiguration];
    content.text = occurrence.event.title;
    content.secondaryText = occurrence.timeText;
    cell.contentConfiguration = content;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

@end
