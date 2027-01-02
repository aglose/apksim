#import "PLAgendaViewController.h"
#import "PLEventStore.h"

typedef NS_ENUM(NSInteger, PLAgendaScope) { PLAgendaUpcoming, PLAgendaPast, PLAgendaAll };

static const NSInteger PLAgendaDays = 60;

@interface PLAgendaDataSource : UITableViewDiffableDataSource<NSDate *, PLOccurrence *>
@property (copy, nonatomic) NSString * (^titleForDay)(NSDate *day);
@end

@implementation PLAgendaDataSource

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return self.titleForDay(self.snapshot.sectionIdentifiers[section]);
}

@end

@implementation PLAgendaViewController {
    PLEventStore *_store;
    PLAgendaDataSource *_source;
    UISegmentedControl *_scope;
    NSDateFormatter *_dayFormatter;
    NSRelativeDateTimeFormatter *_relativeFormatter;
}

- (instancetype)initWithStore:(PLEventStore *)store
{
    if (self = [super initWithStyle:UITableViewStyleInsetGrouped]) {
        _store = store;
        _dayFormatter = [NSDateFormatter new];
        [_dayFormatter setLocalizedDateFormatFromTemplate:@"EEE d MMM"];
        _relativeFormatter = [NSRelativeDateTimeFormatter new];
        _relativeFormatter.dateTimeStyle = NSRelativeDateTimeFormatterStyleNamed;
        self.tabBarItem = [[UITabBarItem alloc] initWithTitle:@"Agenda" image:[UIImage systemImageNamed:@"clock"] tag:2];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    _scope = [[UISegmentedControl alloc] initWithItems:@[ @"Upcoming", @"Past", @"All" ]];
    _scope.selectedSegmentIndex = [NSUserDefaults.standardUserDefaults integerForKey:@"agendaScope"];
    [_scope addTarget:self action:@selector(scopeChanged:) forControlEvents:UIControlEventValueChanged];
    self.navigationItem.titleView = _scope;

    [self.tableView registerClass:UITableViewCell.class forCellReuseIdentifier:@"Event"];
    _source = [[PLAgendaDataSource alloc] initWithTableView:self.tableView
                                               cellProvider:^UITableViewCell *(UITableView *tableView, NSIndexPath *indexPath, PLOccurrence *occurrence) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Event" forIndexPath:indexPath];
        UIListContentConfiguration *content = UIListContentConfiguration.subtitleCellConfiguration;
        content.text = occurrence.event.title;
        content.secondaryText = occurrence.timeText;
        content.secondaryTextProperties.color = UIColor.secondaryLabelColor;
        cell.contentConfiguration = content;
        return cell;
    }];
    __weak typeof(self) weakSelf = self;
    _source.titleForDay = ^(NSDate *day) { return [weakSelf titleForDay:day]; };
    _source.defaultRowAnimation = UITableViewRowAnimationFade;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self applyAnimated:NO];
}

- (void)scopeChanged:(UISegmentedControl *)sender
{
    [NSUserDefaults.standardUserDefaults setInteger:sender.selectedSegmentIndex forKey:@"agendaScope"];
    [self applyAnimated:YES];
}

- (NSString *)titleForDay:(NSDate *)day
{
    NSCalendar *calendar = _store.calendar;
    NSDateComponents *difference = [calendar components:NSCalendarUnitDay
                                               fromDate:[calendar startOfDayForDate:NSDate.date]
                                                 toDate:day
                                                options:0];
    return [NSString stringWithFormat:@"%@, %@", [_dayFormatter stringFromDate:day],
                                      [_relativeFormatter localizedStringFromDateComponents:difference]];
}

- (void)applyAnimated:(BOOL)animated
{
    NSCalendar *calendar = _store.calendar;
    NSDate *today = [calendar startOfDayForDate:NSDate.date];
    PLAgendaScope scope = _scope.selectedSegmentIndex;
    NSDate *from = scope == PLAgendaUpcoming ? today : [calendar dateByAddingUnit:NSCalendarUnitDay value:-PLAgendaDays toDate:today options:0];
    NSDate *to = scope == PLAgendaPast ? today : [calendar dateByAddingUnit:NSCalendarUnitDay value:PLAgendaDays toDate:today options:0];

    NSDiffableDataSourceSnapshot<NSDate *, PLOccurrence *> *snapshot = [NSDiffableDataSourceSnapshot new];
    for (PLOccurrence *occurrence in [_store occurrencesFrom:from to:to]) {
        NSDate *day = [calendar startOfDayForDate:occurrence.start];
        if ([snapshot indexOfSectionIdentifier:day] == NSNotFound) [snapshot appendSectionsWithIdentifiers:@[ day ]];
        [snapshot appendItemsWithIdentifiers:@[ occurrence ] intoSectionWithIdentifier:day];
    }
    [_source applySnapshot:snapshot animatingDifferences:animated];

    UILabel *empty = nil;
    if (snapshot.numberOfItems == 0) {
        empty = [UILabel new];
        empty.text = @"Nothing planned";
        empty.textAlignment = NSTextAlignmentCenter;
        empty.textColor = UIColor.secondaryLabelColor;
    }
    self.tableView.backgroundView = empty;
}

@end
