#import "PLMonthViewController.h"
#import "PLDayCell.h"
#import "PLEditorViewController.h"
#import "PLEventStore.h"
#import "PLMonthLayout.h"

static NSString *const PLDayIdentifier = @"Day";
static NSString *const PLWeekdaysIdentifier = @"Weekdays";
static const NSInteger PLShownDays = 6 * 7;

@interface PLMonthViewController () <UICollectionViewDataSource, UICollectionViewDelegate, UITableViewDataSource, UITableViewDelegate>
@end

@implementation PLMonthViewController {
    PLEventStore *_store;
    NSCalendar *_calendar;
    NSDate *_month;     // its first day
    NSDate *_firstDay;  // of the grid, in _month or the month before
    NSDate *_selectedDay;
    NSCountedSet<NSDate *> *_eventDays;
    NSArray<PLOccurrence *> *_dayEvents;

    UICollectionView *_grid;
    UITableView *_list;
    UILabel *_emptyLabel;
    NSDateFormatter *_titleFormatter, *_dayFormatter;
}

- (instancetype)initWithStore:(PLEventStore *)store
{
    if (self = [super initWithNibName:nil bundle:nil]) {
        _store = store;
        _calendar = store.calendar;
        _titleFormatter = [NSDateFormatter new];
        [_titleFormatter setLocalizedDateFormatFromTemplate:@"MMMM yyyy"];
        _dayFormatter = [NSDateFormatter new];
        _dayFormatter.dateStyle = NSDateFormatterFullStyle;
        self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Month" image:[UIImage systemImageNamed:@"calendar"] tag:0];
        [self moveToDay:NSDate.date];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(reload)
                                                   name:PLEventStoreDidChangeNotification
                                                 object:store];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(reload)
                                                   name:NSCalendarDayChangedNotification
                                                 object:nil];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    PLMonthLayout *layout = [PLMonthLayout new];
    layout.weekendColumns = [self weekendColumns];
    _grid = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    _grid.backgroundColor = UIColor.clearColor;
    _grid.scrollEnabled = NO;
    _grid.dataSource = self;
    _grid.delegate = self;
    _grid.accessibilityIdentifier = @"month-grid";
    [_grid registerClass:PLDayCell.class forCellWithReuseIdentifier:PLDayIdentifier];
    [_grid registerClass:PLWeekdaysView.class
        forSupplementaryViewOfKind:UICollectionElementKindSectionHeader
               withReuseIdentifier:PLWeekdaysIdentifier];

    _list = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _list.dataSource = self;
    _list.delegate = self;
    _list.tableFooterView = [UIView new];
    _emptyLabel = [UILabel new];
    _emptyLabel.text = @"No Events";
    _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _emptyLabel.textColor = UIColor.secondaryLabelColor;

    for (UIView *view in @[ _grid, _list ]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
        [view.leadingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.leadingAnchor].active = YES;
        [view.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor].active = YES;
    }
    [_grid.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor].active = YES;
    [_grid.heightAnchor constraintEqualToConstant:24 + 6 * 46].active = YES;
    [_list.topAnchor constraintEqualToAnchor:_grid.bottomAnchor constant:8].active = YES;
    [_list.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor].active = YES;

    for (NSNumber *direction in @[ @(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight) ]) {
        UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
        swipe.direction = direction.unsignedIntegerValue;
        [_grid addGestureRecognizer:swipe];
    }

    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"Today"
                                                                             style:UIBarButtonItemStylePlain
                                                                            target:self
                                                                            action:@selector(showToday:)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                           target:self
                                                                                           action:@selector(addEvent:)];
    [self reload];
}

#pragma mark - Days

- (NSIndexSet *)weekendColumns
{
    NSMutableIndexSet *columns = [NSMutableIndexSet indexSet];
    for (NSInteger column = 0; column < 7; column++) {
        if ([_calendar isDateInWeekend:[self dayAtIndex:column]]) [columns addIndex:column];
    }
    return columns;
}

- (NSDate *)dayAtIndex:(NSInteger)index
{
    return [_calendar dateByAddingUnit:NSCalendarUnitDay value:index toDate:_firstDay options:0];
}

- (void)moveToDay:(NSDate *)day
{
    _selectedDay = [_calendar startOfDayForDate:day];
    NSDate *month;
    [_calendar rangeOfUnit:NSCalendarUnitMonth startDate:&month interval:NULL forDate:day];
    _month = month;
    NSInteger weekday = [_calendar component:NSCalendarUnitWeekday fromDate:month];
    NSInteger before = (weekday - (NSInteger)_calendar.firstWeekday + 7) % 7;
    _firstDay = [_calendar dateByAddingUnit:NSCalendarUnitDay value:-before toDate:month options:0];
}

- (void)showDay:(NSDate *)day
{
    [self moveToDay:day];
    if (self.isViewLoaded) [self reload];
}

- (void)reload
{
    if (!self.isViewLoaded) return;
    self.navigationItem.title = [_titleFormatter stringFromDate:_month];
    _eventDays = [NSCountedSet set];
    for (PLOccurrence *occurrence in [_store occurrencesFrom:_firstDay to:[self dayAtIndex:PLShownDays]]) {
        [_eventDays addObject:[_calendar startOfDayForDate:occurrence.start]];
    }
    [_grid reloadData];
    NSInteger selected = [_calendar components:NSCalendarUnitDay fromDate:_firstDay toDate:_selectedDay options:0].day;
    [_grid selectItemAtIndexPath:[NSIndexPath indexPathForItem:selected inSection:0] animated:NO scrollPosition:UICollectionViewScrollPositionNone];
    [self reloadList];
}

- (void)reloadList
{
    _dayEvents = [_store occurrencesOnDay:_selectedDay];
    _list.backgroundView = _dayEvents.count == 0 ? _emptyLabel : nil;
    [_list reloadData];
}

#pragma mark - Actions

- (void)showToday:(id)sender
{
    [self showDay:NSDate.date];
}

- (void)swiped:(UISwipeGestureRecognizer *)swipe
{
    BOOL forward = swipe.direction == UISwipeGestureRecognizerDirectionLeft;
    [UIView transitionWithView:_grid
                      duration:0.25
                       options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{
                        [self showDay:[self->_calendar dateByAddingUnit:NSCalendarUnitMonth value:forward ? 1 : -1 toDate:self->_month options:0]];
                    }
                    completion:nil];
}

- (void)addEvent:(id)sender
{
    NSDate *start = [_calendar dateBySettingHour:9 minute:0 second:0 ofDate:_selectedDay options:0];
    [self editEvent:[PLEvent eventWithTitle:@"" start:start minutes:60] isNew:YES];
}

- (void)editEvent:(PLEvent *)event isNew:(BOOL)isNew
{
    PLEditorViewController *editor = [[PLEditorViewController alloc] initWithEvent:event isNew:isNew];
    __weak typeof(self) weakSelf = self;
    editor.completion = ^(PLEditorResult result, PLEvent *edited) {
        __strong typeof(weakSelf) self = weakSelf;
        if (self == nil) return;
        if (result == PLEditorResultSaved) [self->_store putEvent:edited];
        if (result == PLEditorResultDeleted) [self->_store removeEvent:edited];
        [self dismissViewControllerAnimated:YES completion:nil];
    };
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:editor] animated:YES completion:nil];
}

#pragma mark - Grid

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section
{
    return PLShownDays;
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath
{
    PLDayCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:PLDayIdentifier forIndexPath:indexPath];
    NSDate *day = [self dayAtIndex:indexPath.item];
    NSInteger events = [_eventDays countForObject:day];
    [cell showDay:[_calendar component:NSCalendarUnitDay fromDate:day]
            today:[_calendar isDateInToday:day]
          inMonth:[_calendar isDate:day equalToDate:_month toUnitGranularity:NSCalendarUnitMonth]
           events:events];
    NSString *label = [_dayFormatter stringFromDate:day];
    if (events > 0) label = [label stringByAppendingFormat:@", %ld event%@", (long)events, events == 1 ? @"" : @"s"];
    cell.accessibilityLabel = label;
    return cell;
}

- (UICollectionReusableView *)collectionView:(UICollectionView *)collectionView
           viewForSupplementaryElementOfKind:(NSString *)kind
                                 atIndexPath:(NSIndexPath *)indexPath
{
    PLWeekdaysView *header = [collectionView dequeueReusableSupplementaryViewOfKind:kind
                                                                withReuseIdentifier:PLWeekdaysIdentifier
                                                                       forIndexPath:indexPath];
    [header showCalendar:_calendar];
    return header;
}

- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath
{
    NSDate *day = [self dayAtIndex:indexPath.item];
    if ([_calendar isDate:day equalToDate:_month toUnitGranularity:NSCalendarUnitMonth]) {
        _selectedDay = day;
        [self reloadList];
    } else {
        [self showDay:day];
    }
}

#pragma mark - The day's events

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return _dayEvents.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Event"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"Event"];
    PLOccurrence *occurrence = _dayEvents[indexPath.row];
    cell.textLabel.text = occurrence.event.title;
    cell.detailTextLabel.text = occurrence.timeText;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self editEvent:[_dayEvents[indexPath.row].event copy] isNew:NO];
}

@end
