#import "WXCityViewController.h"
#import "WXFormat.h"
#import "WXHourCell.h"

static NSString * const WXHourCellIdentifier = @"hour";
static const NSTimeInterval WXForecastLifetime = 15 * 60;

@interface WXCityViewController ()
- (void)showForecast;
- (void)showNotice:(NSString *)text button:(NSString *)title action:(SEL)action;
@end

@implementation WXCityViewController

@synthesize city = _city;

- (id)initWithCity:(WXCity *)city
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _city = [city copy];
        _loader = [[WXFeedLoader alloc] init];
        [_loader setDelegate:self];
        if ([_city isCurrentLocation]) {
            _locator = [[WXLocator alloc] init];
            [_locator setDelegate:self];
        }
        [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(unitsDidChange:) name:WXUnitsDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_loader setDelegate:nil];
    [_locator setDelegate:nil];
    [_hoursView setDataSource:nil];
    [_hoursView setDelegate:nil];
    [_loader release];
    [_locator release];
    [_city release];
    [_forecast release];
    [_scrollView release];
    [_nameLabel release];
    [_timeLabel release];
    [_temperatureLabel release];
    [_conditionLabel release];
    [_rangeLabel release];
    [_summaryLabel release];
    [_hoursView release];
    [_daysView release];
    [_humidityLabel release];
    [_windLabel release];
    [_noticeView release];
    [_noticeLabel release];
    [_noticeButton release];
    [_skeleton release];
    [super dealloc];
}

#pragma mark Views

- (UILabel *)newLabelWithSize:(CGFloat)size weight:(UIFontWeight)weight
{
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero];
    [label setTranslatesAutoresizingMaskIntoConstraints:NO];
    [label setFont:[UIFont systemFontOfSize:size weight:weight]];
    [label setTextColor:[UIColor whiteColor]];
    [label setTextAlignment:NSTextAlignmentCenter];
    return label;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    UIView *view = [self view];
    _scrollView = [[UIScrollView alloc] initWithFrame:[view bounds]];
    [_scrollView setAutoresizingMask:UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight];
    [_scrollView setAlwaysBounceVertical:YES];
    [view addSubview:_scrollView];

    _nameLabel = [self newLabelWithSize:32.0 weight:UIFontWeightRegular];
    [_nameLabel setAdjustsFontSizeToFitWidth:YES];
    [_nameLabel setMinimumScaleFactor:0.5];
    _timeLabel = [self newLabelWithSize:15.0 weight:UIFontWeightRegular];
    _temperatureLabel = [self newLabelWithSize:84.0 weight:UIFontWeightThin];
    _conditionLabel = [self newLabelWithSize:20.0 weight:UIFontWeightMedium];
    _rangeLabel = [self newLabelWithSize:17.0 weight:UIFontWeightRegular];
    _summaryLabel = [self newLabelWithSize:15.0 weight:UIFontWeightRegular];
    [_summaryLabel setNumberOfLines:0];
    _humidityLabel = [self newLabelWithSize:15.0 weight:UIFontWeightRegular];
    _windLabel = [self newLabelWithSize:15.0 weight:UIFontWeightRegular];

    UICollectionViewFlowLayout *layout = [[UICollectionViewFlowLayout alloc] init];
    [layout setScrollDirection:UICollectionViewScrollDirectionHorizontal];
    [layout setItemSize:CGSizeMake(60.0, 108.0)];
    [layout setMinimumLineSpacing:0.0];
    [layout setMinimumInteritemSpacing:0.0];
    [layout setSectionInset:UIEdgeInsetsMake(0.0, 12.0, 0.0, 12.0)];
    _hoursView = [[UICollectionView alloc] initWithFrame:CGRectZero collectionViewLayout:layout];
    [layout release];
    [_hoursView setTranslatesAutoresizingMaskIntoConstraints:NO];
    [_hoursView setBackgroundColor:[UIColor colorWithWhite:0.0 alpha:0.12]];
    [_hoursView setShowsHorizontalScrollIndicator:NO];
    [_hoursView registerClass:[WXHourCell class] forCellWithReuseIdentifier:WXHourCellIdentifier];
    [_hoursView setDataSource:self];
    [_hoursView setDelegate:self];

    _daysView = [[UIStackView alloc] initWithFrame:CGRectZero];
    [_daysView setTranslatesAutoresizingMaskIntoConstraints:NO];
    [_daysView setAxis:UILayoutConstraintAxisVertical];
    [_daysView setDistribution:UIStackViewDistributionFillEqually];

    NSDictionary *views = NSDictionaryOfVariableBindings(_nameLabel, _timeLabel, _temperatureLabel, _conditionLabel, _rangeLabel,
                                                         _summaryLabel, _hoursView, _daysView, _humidityLabel, _windLabel);
    for (UIView *subview in [views allValues])
        [_scrollView addSubview:subview];
    NSMutableArray *constraints = [NSMutableArray array];
    for (NSString *format in [NSArray arrayWithObjects:
            @"H:|-20-[_nameLabel]-20-|", @"H:|-20-[_timeLabel]-20-|", @"H:|-20-[_temperatureLabel]-20-|", @"H:|-20-[_conditionLabel]-20-|",
            @"H:|-20-[_rangeLabel]-20-|", @"H:|-20-[_summaryLabel]-20-|", @"H:|[_hoursView]|", @"H:|-20-[_daysView]-20-|",
            @"H:|-20-[_humidityLabel(==_windLabel)]-[_windLabel]-20-|", nil])
        [constraints addObjectsFromArray:[NSLayoutConstraint constraintsWithVisualFormat:format options:0 metrics:nil views:views]];
    [constraints addObjectsFromArray:[NSLayoutConstraint constraintsWithVisualFormat:
        @"V:|-24-[_nameLabel]-2-[_timeLabel]-4-[_temperatureLabel]-0-[_conditionLabel]-4-[_rangeLabel]-14-[_summaryLabel]-14-[_hoursView(==108)]-12-[_daysView]-16-[_humidityLabel]-24-|"
        options:0 metrics:nil views:views]];
    [constraints addObject:[NSLayoutConstraint constraintWithItem:_windLabel attribute:NSLayoutAttributeFirstBaseline relatedBy:NSLayoutRelationEqual
        toItem:_humidityLabel attribute:NSLayoutAttributeFirstBaseline multiplier:1.0 constant:0.0]];
    [constraints addObject:[NSLayoutConstraint constraintWithItem:_hoursView attribute:NSLayoutAttributeWidth relatedBy:NSLayoutRelationEqual
        toItem:_scrollView attribute:NSLayoutAttributeWidth multiplier:1.0 constant:0.0]];
    [NSLayoutConstraint activateConstraints:constraints];

    _skeleton = [[WXSkeletonView alloc] initWithFrame:[view bounds]];
    [_skeleton setAutoresizingMask:UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight];
    [_skeleton setHidden:YES];
    [view addSubview:_skeleton];

    _noticeLabel = [self newLabelWithSize:17.0 weight:UIFontWeightRegular];
    [_noticeLabel setNumberOfLines:0];
    _noticeButton = [[UIButton buttonWithType:UIButtonTypeSystem] retain];
    [[_noticeButton titleLabel] setFont:[UIFont boldSystemFontOfSize:17.0]];
    _noticeView = [[UIStackView alloc] initWithArrangedSubviews:[NSArray arrayWithObjects:_noticeLabel, _noticeButton, nil]];
    [_noticeView setTranslatesAutoresizingMaskIntoConstraints:NO];
    [_noticeView setAxis:UILayoutConstraintAxisVertical];
    [_noticeView setAlignment:UIStackViewAlignmentCenter];
    [_noticeView setSpacing:16.0];
    [view addSubview:_noticeView];
    [[[_noticeView centerYAnchor] constraintEqualToAnchor:[view centerYAnchor]] setActive:YES];
    [[[_noticeView centerXAnchor] constraintEqualToAnchor:[view centerXAnchor]] setActive:YES];
    [[[_noticeView widthAnchor] constraintLessThanOrEqualToAnchor:[view widthAnchor] constant:-64.0] setActive:YES];

    [self reload];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reload) object:nil];
    [self performSelector:@selector(reload) withObject:nil afterDelay:WXForecastLifetime];
}

- (void)viewDidDisappear:(BOOL)animated
{
    [super viewDidDisappear:animated];
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reload) object:nil];
}

- (void)showSkeleton
{
    [_noticeView setHidden:YES];
    if (_forecast != nil)
        return; // the old one stays on screen meanwhile
    [_scrollView setHidden:YES];
    [_skeleton startAnimating];
}

- (void)showNotice:(NSString *)text button:(NSString *)title action:(SEL)action
{
    [_skeleton stopAnimating];
    [_scrollView setHidden:YES];
    [_noticeView setHidden:NO];
    [_noticeLabel setText:text];
    [_noticeButton removeTarget:self action:NULL forControlEvents:UIControlEventTouchUpInside];
    [_noticeButton setTitle:title forState:UIControlStateNormal];
    [_noticeButton addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
}

- (UIView *)rowForDay:(WXDay *)day
{
    UIStackView *row = [[[UIStackView alloc] initWithFrame:CGRectZero] autorelease];
    [row setSpacing:12.0];
    [row setAlignment:UIStackViewAlignmentCenter];
    UILabel *name = [self newLabelWithSize:18.0 weight:UIFontWeightRegular];
    [name setText:[WXFormat weekday:day.day]];
    [name setTextAlignment:NSTextAlignmentNatural];
    [name setContentHuggingPriority:UILayoutPriorityDefaultLow - 1 forAxis:UILayoutConstraintAxisHorizontal];
    UIImageView *icon = [[UIImageView alloc] initWithImage:[WXFormat imageOfCondition:day.condition]];
    [icon setTintColor:[UIColor whiteColor]];
    [icon setContentMode:UIViewContentModeScaleAspectFit];
    [[[icon widthAnchor] constraintEqualToConstant:28.0] setActive:YES];
    UILabel *low = [self newLabelWithSize:18.0 weight:UIFontWeightRegular], *high = [self newLabelWithSize:18.0 weight:UIFontWeightRegular];
    [low setText:[WXFormat temperature:day.low]];
    [low setAlpha:0.6];
    [high setText:[WXFormat temperature:day.high]];
    for (UILabel *label in [NSArray arrayWithObjects:low, high, nil]) {
        [label setTextAlignment:NSTextAlignmentRight];
        [[[label widthAnchor] constraintEqualToConstant:48.0] setActive:YES];
    }
    for (UIView *view in [NSArray arrayWithObjects:name, icon, low, high, nil]) {
        [row addArrangedSubview:view];
        [view release];
    }
    [[[row heightAnchor] constraintGreaterThanOrEqualToConstant:38.0] setActive:YES];
    return row;
}

- (void)showForecast
{
    [_skeleton stopAnimating];
    [_noticeView setHidden:YES];
    [_scrollView setHidden:NO];
    WXDay *today = [_forecast.days count] > 0 ? [_forecast.days objectAtIndex:0] : nil;
    NSString *name = _forecast.city.name ? _forecast.city.name : _city.name;
    NSTimeZone *zone = [_forecast.city ? _forecast.city : _city timeZone];
    [_nameLabel setText:name];
    [_timeLabel setText:[NSString stringWithFormat:NSLocalizedString(@"Local time %@", nil), [WXFormat time:_forecast.updated inZone:zone]]];
    [_temperatureLabel setText:_forecast.current ? [WXFormat temperatureWithUnit:_forecast.current.temperature] : @"--"];
    [_conditionLabel setText:[WXFormat nameOfCondition:_forecast.current.condition]];
    [_rangeLabel setText:today ? [NSString stringWithFormat:@"H:%@  L:%@", [WXFormat temperature:today.high], [WXFormat temperature:today.low]] : nil];
    [_summaryLabel setText:_forecast.summary];
    [_humidityLabel setText:[NSString stringWithFormat:NSLocalizedString(@"Humidity %@", nil), [WXFormat percent:_forecast.humidity]]];
    [_windLabel setText:[NSString stringWithFormat:NSLocalizedString(@"Wind %@", nil), [WXFormat speed:_forecast.windSpeed]]];
    for (UIView *row in [_daysView arrangedSubviews])
        [row removeFromSuperview];
    for (WXDay *day in _forecast.days)
        [_daysView addArrangedSubview:[self rowForDay:day]];
    [_hoursView reloadData];
}

- (void)unitsDidChange:(NSNotification *)notification
{
    if (_forecast != nil && [self isViewLoaded] && ![_scrollView isHidden])
        [self showForecast];
}

#pragma mark Loading

- (void)reload
{
    if (![self isViewLoaded])
        return;
    if (![_city isCurrentLocation]) {
        [self showSkeleton];
        [_loader loadForecastForCity:_city];
    } else if ([_locator authorized]) {
        [self showSkeleton];
        [_locator locate];
    } else if ([_locator canAsk]) {
        [self showNotice:NSLocalizedString(@"See the weather where you are.", nil) button:NSLocalizedString(@"Use My Location", nil) action:@selector(askForLocation:)];
    } else {
        [self showNotice:NSLocalizedString(@"Location access is turned off for this app.", nil) button:NSLocalizedString(@"Open Settings", nil) action:@selector(openSettings:)];
    }
}

- (void)askForLocation:(id)sender
{
    [_locator ask];
}

- (void)openSettings:(id)sender
{
    [[UIApplication sharedApplication] openURL:[NSURL URLWithString:UIApplicationOpenSettingsURLString] options:[NSDictionary dictionary] completionHandler:nil];
}

- (void)locatorDidChangeAuthorization:(WXLocator *)locator
{
    [self reload];
}

- (void)locator:(WXLocator *)locator didFindLocation:(CLLocation *)location
{
    [_loader loadForecastForCoordinate:[location coordinate]];
}

- (void)locator:(WXLocator *)locator didFailWithError:(NSError *)error
{
    if (_forecast == nil)
        [self showNotice:NSLocalizedString(@"Your location could not be found.", nil) button:NSLocalizedString(@"Try Again", nil) action:@selector(reload)];
}

- (void)feedLoader:(WXFeedLoader *)loader didFinishWithParser:(WXFeedParser *)parser
{
    [_forecast autorelease];
    _forecast = [[parser forecast] retain];
    [self showForecast];
}

- (void)feedLoader:(WXFeedLoader *)loader didFailWithError:(NSError *)error
{
    [_forecast release];
    _forecast = nil;
    [self showNotice:[error localizedDescription] button:NSLocalizedString(@"Try Again", nil) action:@selector(reload)];
}

#pragma mark Hours

- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section
{
    return (NSInteger)[_forecast.hours count];
}

- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath
{
    WXHourCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:WXHourCellIdentifier forIndexPath:indexPath];
    WXHour *hour = [_forecast.hours objectAtIndex:(NSUInteger)[indexPath item]];
    NSTimeZone *zone = [_forecast.city ? _forecast.city : _city timeZone];
    [cell.hourLabel setText:[indexPath item] == 0 ? NSLocalizedString(@"Now", nil) : [WXFormat hour:hour.date inZone:zone]];
    [cell.iconView setImage:[WXFormat imageOfCondition:hour.condition]];
    [cell.temperatureLabel setText:[WXFormat temperature:hour.temperature]];
    return cell;
}

@end
