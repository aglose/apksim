#import "WXCitySearchController.h"

static const NSTimeInterval WXTypingPause = 0.4;

@implementation WXCitySearchController

@synthesize delegate = _delegate;

- (void)dealloc
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_searchBar setDelegate:nil];
    [_searchBar release];
    [_loader setDelegate:nil];
    [_loader release];
    [_results release];
    [_messageLabel release];
    [super dealloc];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    _loader = [[WXFeedLoader alloc] init];
    [_loader setDelegate:self];

    _searchBar = [[UISearchBar alloc] initWithFrame:CGRectZero];
    [_searchBar setPlaceholder:NSLocalizedString(@"City", nil)];
    [_searchBar setAutocorrectionType:UITextAutocorrectionTypeNo];
    [_searchBar setDelegate:self];
    [[self navigationItem] setTitleView:_searchBar];

    _messageLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    [_messageLabel setTextAlignment:NSTextAlignmentCenter];
    [_messageLabel setTextColor:[UIColor secondaryLabelColor]];
    [_messageLabel setNumberOfLines:0];
    [[self tableView] setBackgroundView:_messageLabel];
    [[self tableView] setTableFooterView:[[[UIView alloc] initWithFrame:CGRectZero] autorelease]]; // no lines below the last row
    [[self tableView] setKeyboardDismissMode:UIScrollViewKeyboardDismissModeOnDrag];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    [_searchBar becomeFirstResponder];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    [_loader cancel];
}

- (void)showResults:(NSArray *)results message:(NSString *)message
{
    [results retain];
    [_results release];
    _results = results;
    [_messageLabel setText:message];
    [[self tableView] reloadData];
}

- (void)search:(NSString *)text
{
    [_loader loadCitiesMatching:text];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(NSString *)text
{
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
    text = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if ([text length] == 0) {
        [_loader cancel];
        [self showResults:nil message:nil];
        return;
    }
    [self performSelector:@selector(search:) withObject:text afterDelay:WXTypingPause];
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar
{
    [searchBar resignFirstResponder];
}

- (void)feedLoader:(WXFeedLoader *)loader didFinishWithParser:(WXFeedParser *)parser
{
    NSString *none = [NSString stringWithFormat:NSLocalizedString(@"No city matches \u201C%@\u201D.", nil), [_searchBar text]];
    [self showResults:[parser cities] message:[[parser cities] count] == 0 ? none : nil];
}

- (void)feedLoader:(WXFeedLoader *)loader didFailWithError:(NSError *)error
{
    [self showResults:nil message:[error localizedDescription]];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return (NSInteger)[_results count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"result"];
    if (cell == nil)
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"result"] autorelease];
    WXCity *city = [_results objectAtIndex:(NSUInteger)[indexPath row]];
    BOOL added = [[WXCityStore sharedStore] containsCity:city];
    [[cell textLabel] setText:city.name];
    [[cell textLabel] setTextColor:added ? [UIColor secondaryLabelColor] : [UIColor labelColor]];
    [[cell detailTextLabel] setText:city.country];
    [cell setAccessoryType:added ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [_delegate citySearch:self didChooseCity:[_results objectAtIndex:(NSUInteger)[indexPath row]]];
}

@end
