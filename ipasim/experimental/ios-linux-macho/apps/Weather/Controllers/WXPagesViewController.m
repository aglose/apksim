#import "WXPagesViewController.h"
#import "WXCityViewController.h"
#import "WXFormat.h"

static const CGFloat WXBarHeight = 48.0;

@implementation WXPagesViewController

- (id)init
{
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _pages = [[NSMutableDictionary alloc] init];
        NSNotificationCenter *center = [NSNotificationCenter defaultCenter];
        [center addObserver:self selector:@selector(citiesDidChange:) name:WXCitiesDidChangeNotification object:nil];
        [center addObserver:self selector:@selector(unitsDidChange:) name:WXUnitsDidChangeNotification object:nil];
    }
    return self;
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [_pager release];
    [_pageControl release];
    [_unitsButton release];
    [_listButton release];
    [_sky release];
    [_pages release];
    [super dealloc];
}

- (UIStatusBarStyle)preferredStatusBarStyle
{
    return UIStatusBarStyleLightContent;
}

#pragma mark Pages

- (NSInteger)pageCount
{
    return 1 + (NSInteger)[[WXCityStore sharedStore] count];
}

- (WXCityViewController *)pageAtIndex:(NSInteger)index
{
    if (index < 0 || index >= [self pageCount])
        return nil;
    WXCity *city = index == 0 ? [WXCity currentLocation] : [[WXCityStore sharedStore] cityAtIndex:(NSUInteger)index - 1];
    NSString *key = city.identifier ? city.identifier : @"";
    WXCityViewController *page = [_pages objectForKey:key];
    if (page == nil) {
        page = [[[WXCityViewController alloc] initWithCity:city] autorelease];
        [_pages setObject:page forKey:key];
    }
    return page;
}

- (NSInteger)indexOfPage:(UIViewController *)page
{
    WXCity *city = [(WXCityViewController *)page city];
    if ([city isCurrentLocation])
        return 0;
    NSInteger i, count = [self pageCount];
    for (i = 1; i < count; i++)
        if ([[[WXCityStore sharedStore] cityAtIndex:(NSUInteger)i - 1] isEqual:city])
            return i;
    return NSNotFound;
}

- (void)showPageAtIndex:(NSInteger)index animated:(BOOL)animated
{
    NSInteger current = [self indexOfPage:[[_pager viewControllers] lastObject]];
    UIPageViewControllerNavigationDirection direction = current != NSNotFound && index < current
        ? UIPageViewControllerNavigationDirectionReverse : UIPageViewControllerNavigationDirectionForward;
    [_pager setViewControllers:[NSArray arrayWithObject:[self pageAtIndex:index]] direction:direction animated:animated completion:nil];
    [_pageControl setNumberOfPages:[self pageCount]];
    [_pageControl setCurrentPage:index];
}

- (void)reloadAllPages
{
    [_pages removeAllObjects];
    if ([self isViewLoaded])
        [self showPageAtIndex:MIN([_pageControl currentPage], [self pageCount] - 1) animated:NO];
}

- (void)citiesDidChange:(NSNotification *)notification
{
    NSInteger index = [self indexOfPage:[[_pager viewControllers] lastObject]];
    [self showPageAtIndex:index == NSNotFound ? 0 : index animated:NO];
}

- (UIViewController *)pageViewController:(UIPageViewController *)controller viewControllerBeforeViewController:(UIViewController *)page
{
    NSInteger index = [self indexOfPage:page];
    return index == NSNotFound ? nil : [self pageAtIndex:index - 1];
}

- (UIViewController *)pageViewController:(UIPageViewController *)controller viewControllerAfterViewController:(UIViewController *)page
{
    NSInteger index = [self indexOfPage:page];
    return index == NSNotFound ? nil : [self pageAtIndex:index + 1];
}

- (void)pageViewController:(UIPageViewController *)controller didFinishAnimating:(BOOL)finished previousViewControllers:(NSArray *)previous transitionCompleted:(BOOL)completed
{
    if (completed)
        [_pageControl setCurrentPage:[self indexOfPage:[[controller viewControllers] lastObject]]];
}

- (void)pageControlChanged:(UIPageControl *)sender
{
    [self showPageAtIndex:[sender currentPage] animated:YES];
}

#pragma mark View

- (void)viewDidLoad
{
    [super viewDidLoad];
    _sky = [[CAGradientLayer alloc] init];
    [_sky setColors:[NSArray arrayWithObjects:
        (id)[[UIColor colorWithRed:0.16 green:0.42 blue:0.76 alpha:1.0] CGColor],
        (id)[[UIColor colorWithRed:0.45 green:0.67 blue:0.90 alpha:1.0] CGColor], nil]];
    [[[self view] layer] addSublayer:_sky];

    _pager = [[UIPageViewController alloc] initWithTransitionStyle:UIPageViewControllerTransitionStyleScroll
                                             navigationOrientation:UIPageViewControllerNavigationOrientationHorizontal
                                                           options:nil];
    [_pager setDataSource:self];
    [_pager setDelegate:self];
    [self addChildViewController:_pager];
    [[self view] addSubview:[_pager view]];
    [_pager didMoveToParentViewController:self];

    _pageControl = [[UIPageControl alloc] initWithFrame:CGRectZero];
    [_pageControl addTarget:self action:@selector(pageControlChanged:) forControlEvents:UIControlEventValueChanged];
    [_pageControl setAccessibilityIdentifier:@"pages"];
    [[self view] addSubview:_pageControl];

    _unitsButton = [[UIButton buttonWithType:UIButtonTypeSystem] retain];
    [_unitsButton addTarget:self action:@selector(toggleUnits:) forControlEvents:UIControlEventTouchUpInside];
    [[_unitsButton titleLabel] setFont:[UIFont systemFontOfSize:20.0 weight:UIFontWeightMedium]];
    [[self view] addSubview:_unitsButton];
    _listButton = [[UIButton buttonWithType:UIButtonTypeSystem] retain];
    [_listButton setImage:[UIImage systemImageNamed:@"list.bullet"] forState:UIControlStateNormal];
    [_listButton setAccessibilityLabel:NSLocalizedString(@"Cities", nil)];
    [_listButton addTarget:self action:@selector(showCities:) forControlEvents:UIControlEventTouchUpInside];
    [[self view] addSubview:_listButton];

    [self unitsDidChange:nil];
    [self showPageAtIndex:0 animated:NO];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    CGRect bounds = [[self view] bounds];
    UIEdgeInsets safe = [[self view] safeAreaInsets];
    CGRect area = UIEdgeInsetsInsetRect(bounds, safe), bar, pages;
    CGRectDivide(area, &bar, &pages, WXBarHeight, CGRectMaxYEdge);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_sky setFrame:bounds];
    [CATransaction commit];
    [[_pager view] setFrame:CGRectMake(bounds.origin.x, pages.origin.y, bounds.size.width, pages.size.height)];
    [_unitsButton setFrame:CGRectMake(CGRectGetMinX(bar) + 8.0, CGRectGetMinY(bar), 64.0, WXBarHeight)];
    [_listButton setFrame:CGRectMake(CGRectGetMaxX(bar) - 72.0, CGRectGetMinY(bar), 64.0, WXBarHeight)];
    [_pageControl setFrame:CGRectInset(bar, 80.0, 0.0)];
}

- (void)unitsDidChange:(NSNotification *)notification
{
    [_unitsButton setTitle:[WXFormat usesFahrenheit] ? @"\u00B0F" : @"\u00B0C" forState:UIControlStateNormal];
}

- (void)toggleUnits:(id)sender
{
    [WXFormat setUsesFahrenheit:![WXFormat usesFahrenheit]];
}

- (void)showCities:(id)sender
{
    WXCityListController *list = [[WXCityListController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    [list setDelegate:self];
    UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:list];
    [[navigation view] setTintColor:[UIColor systemBlueColor]];
    [self presentViewController:navigation animated:YES completion:nil];
    [navigation release];
    [list release];
}

- (void)cityList:(WXCityListController *)list didFinishAtIndex:(NSInteger)index
{
    if (index != NSNotFound)
        [self showPageAtIndex:index animated:NO];
    [self dismissViewControllerAnimated:YES completion:nil];
}

@end
