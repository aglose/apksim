#import "WXCityListController.h"
#import "WXFormat.h"

@implementation WXCityListController

@synthesize delegate = _delegate;

- (UIBarButtonItem *)doneItem
{
    return [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(done:)] autorelease];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    [self setTitle:NSLocalizedString(@"Cities", nil)];
    UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add:)];
    [[self navigationItem] setLeftBarButtonItem:[self doneItem]];
    [[self navigationItem] setRightBarButtonItems:[NSArray arrayWithObjects:add, [self editButtonItem], nil]];
    [add release];
}

- (void)setEditing:(BOOL)editing animated:(BOOL)animated
{
    [super setEditing:editing animated:animated];
    // The Edit button turns into a Done of its own: only one of them at a time.
    [[self navigationItem] setLeftBarButtonItem:editing ? nil : [self doneItem] animated:animated];
}

- (void)done:(id)sender
{
    [_delegate cityList:self didFinishAtIndex:NSNotFound];
}

- (void)add:(id)sender
{
    WXCitySearchController *search = [[WXCitySearchController alloc] initWithStyle:UITableViewStylePlain];
    [search setDelegate:self];
    [[self navigationController] pushViewController:search animated:YES];
    [search release];
}

- (void)citySearch:(WXCitySearchController *)search didChooseCity:(WXCity *)city
{
    [[WXCityStore sharedStore] addCity:city];
    [[self tableView] reloadData];
    [[self navigationController] popToViewController:self animated:YES];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return section == 0 ? 1 : (NSInteger)[[WXCityStore sharedStore] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 0 || [[WXCityStore sharedStore] count] > 0)
        return nil;
    return NSLocalizedString(@"Tap + to add a city.", nil);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString *identifier = @"city";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:identifier];
    if (cell == nil)
        cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:identifier] autorelease];
    BOOL here = [indexPath section] == 0;
    WXCity *city = here ? [WXCity currentLocation] : [[WXCityStore sharedStore] cityAtIndex:(NSUInteger)[indexPath row]];
    [[cell textLabel] setText:city.name];
    [[cell detailTextLabel] setText:city.country];
    [[cell imageView] setImage:here ? [UIImage systemImageNamed:@"location.fill"] : nil];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [_delegate cityList:self didFinishAtIndex:[indexPath section] == 0 ? 0 : [indexPath row] + 1];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath { return [indexPath section] == 1; }
- (BOOL)tableView:(UITableView *)tableView canMoveRowAtIndexPath:(NSIndexPath *)indexPath { return [indexPath section] == 1; }

- (NSIndexPath *)tableView:(UITableView *)tableView targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to
{
    return [to section] == 1 ? to : [NSIndexPath indexPathForRow:0 inSection:1]; // the current location stays first
}

- (void)tableView:(UITableView *)tableView moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to
{
    [[WXCityStore sharedStore] moveCityAtIndex:(NSUInteger)[from row] toIndex:(NSUInteger)[to row]];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (style != UITableViewCellEditingStyleDelete)
        return;
    [[WXCityStore sharedStore] removeCityAtIndex:(NSUInteger)[indexPath row]];
    if ([[WXCityStore sharedStore] count] > 0)
        [tableView deleteRowsAtIndexPaths:[NSArray arrayWithObject:indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
    else
        [tableView reloadSections:[NSIndexSet indexSetWithIndex:1] withRowAnimation:UITableViewRowAnimationAutomatic]; // with its footer
}

@end
