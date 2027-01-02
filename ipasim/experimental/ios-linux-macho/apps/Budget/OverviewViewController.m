#import "OverviewViewController.h"
#import "EntryViewController.h"
#import "Expense.h"
#import "ExpenseStore.h"
#import "OverviewHeaderView.h"

#define CHART_MONTHS 6

enum { SectionCategories, SectionExpenses, SectionCount };

@interface OverviewViewController ()
- (void)showMonth:(NSDate *)aMonth;
- (NSDate *)month:(NSDate *)aMonth plus:(NSInteger)months;
- (void)presentEntry:(EntryViewController *)entry;
@end

@implementation OverviewViewController

- (id)initWithStore:(ExpenseStore *)aStore
{
	if ((self = [super initWithStyle:UITableViewStyleGrouped])) {
		store = [aStore retain];
		month = [[NSDate date] retain];

		currencyFormatter = [[NSNumberFormatter alloc] init];
		[currencyFormatter setNumberStyle:NSNumberFormatterCurrencyStyle];
		[currencyFormatter setCurrencyCode:[store currencyCode]];
		percentFormatter = [[NSNumberFormatter alloc] init];
		[percentFormatter setNumberStyle:NSNumberFormatterPercentStyle];
		monthFormatter = [[NSDateFormatter alloc] init];
		[monthFormatter setLocalizedDateFormatFromTemplate:@"yMMMM"];
		dayFormatter = [[NSDateFormatter alloc] init];
		[dayFormatter setDateStyle:NSDateFormatterMediumStyle];
		[dayFormatter setTimeStyle:NSDateFormatterNoStyle];

		[self setTitle:NSLocalizedString(@"Budget", nil)];
		[[NSNotificationCenter defaultCenter] addObserver:self
		                                         selector:@selector(storeDidChange:)
		                                             name:ExpenseStoreDidChangeNotification
		                                           object:store];
	}
	return self;
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
	[[header chart] setDelegate:nil];
	[store release];
	[month release];
	[expenses release];
	[categoryTotals release];
	[total release];
	[header release];
	[currencyFormatter release];
	[percentFormatter release];
	[monthFormatter release];
	[dayFormatter release];
	[super dealloc];
}

- (void)viewDidLoad
{
	[super viewDidLoad];

	UIBarButtonItem *add = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
	                                                                     target:self
	                                                                     action:@selector(addExpense:)];
	[[self navigationItem] setRightBarButtonItem:add];
	[add release];
	UIBarButtonItem *export = [[UIBarButtonItem alloc] initWithTitle:NSLocalizedString(@"Export", nil)
	                                                           style:UIBarButtonItemStylePlain
	                                                          target:self
	                                                          action:@selector(exportMonth:)];
	[[self navigationItem] setLeftBarButtonItem:export];
	[export release];

	header = [[OverviewHeaderView alloc] initWithFrame:CGRectZero];
	[header sizeToFit];
	CGRect frame = [header frame];
	frame.size = [header sizeThatFits:[[self tableView] bounds].size];
	[header setFrame:frame];
	[[header previousButton] addTarget:self action:@selector(previousMonth:) forControlEvents:UIControlEventTouchUpInside];
	[[header nextButton] addTarget:self action:@selector(nextMonth:) forControlEvents:UIControlEventTouchUpInside];
	[[header chart] setDelegate:self];
	[[header chart] setAccessibilityLabel:NSLocalizedString(@"Spending in the last 6 months", nil)];
	[[self tableView] setTableHeaderView:header];

	[self showMonth:month];
}

#pragma mark Content

- (NSDate *)month:(NSDate *)aMonth plus:(NSInteger)months
{
	NSDateComponents *offset = [[[NSDateComponents alloc] init] autorelease];
	[offset setMonth:months];
	return [[store calendar] dateByAddingComponents:offset toDate:aMonth options:0];
}

- (void)showMonth:(NSDate *)aMonth
{
	/* The first of the month, so that going back from the 31st does not lose days. */
	NSDateComponents *components = [[store calendar] components:NSCalendarUnitEra | NSCalendarUnitYear | NSCalendarUnitMonth fromDate:aMonth];
	NSDate *first = [[[store calendar] dateFromComponents:components] retain];
	[month release];
	month = first;

	[expenses release];
	expenses = [[store expensesInMonth:month] retain];
	[categoryTotals release];
	categoryTotals = [[store categoryTotalsOfExpenses:expenses] retain];
	[total release];
	total = [[store totalOfExpenses:expenses] retain];

	NSMutableArray *values = [NSMutableArray array];
	NSMutableArray *labels = [NSMutableArray array];
	NSArray *symbols = [monthFormatter shortStandaloneMonthSymbols];
	NSInteger offset;
	for (offset = 1 - CHART_MONTHS; offset <= 0; offset++) {
		NSDate *shown = [self month:month plus:offset];
		[values addObject:[store totalOfExpenses:[store expensesInMonth:shown]]];
		[labels addObject:[symbols objectAtIndex:[[store calendar] component:NSCalendarUnitMonth fromDate:shown] - 1]];
	}

	[[header monthLabel] setText:[monthFormatter stringFromDate:month]];
	[[header totalLabel] setText:[currencyFormatter stringFromNumber:total]];
	[[header chart] setLabels:labels];
	[[header chart] setValues:values];
	[[header chart] setSelectedIndex:CHART_MONTHS - 1];
	[[header nextButton] setEnabled:[[self month:month plus:1] compare:[NSDate date]] != NSOrderedDescending];
	[[[self navigationItem] leftBarButtonItem] setEnabled:[expenses count] > 0];
	[[self tableView] reloadData];
}

- (void)storeDidChange:(NSNotification *)notification
{
	[self showMonth:month];
}

- (void)barChartView:(BarChartView *)chart didSelectBarAtIndex:(NSUInteger)index
{
	[self showMonth:[self month:month plus:(NSInteger)index - (CHART_MONTHS - 1)]];
}

#pragma mark Actions

- (void)previousMonth:(id)sender
{
	[self showMonth:[self month:month plus:-1]];
}

- (void)nextMonth:(id)sender
{
	[self showMonth:[self month:month plus:1]];
}

- (void)addExpense:(id)sender
{
	EntryViewController *entry = [[EntryViewController alloc] initWithExpense:nil store:store];
	[self presentEntry:entry];
	[entry release];
}

- (void)presentEntry:(EntryViewController *)entry
{
	UINavigationController *navigation = [[UINavigationController alloc] initWithRootViewController:entry];
	[self presentViewController:navigation animated:YES completion:NULL];
	[navigation release];
}

- (void)exportMonth:(id)sender
{
	NSError *error = nil;
	NSString *name = [store exportMonth:month error:&error];
	NSString *title, *message;
	if (name != nil) {
		title = NSLocalizedString(@"Export finished", nil);
		message = [NSString stringWithFormat:NSLocalizedString(@"%1$lu expenses in “%2$@”", nil), (unsigned long)[expenses count], name];
	} else {
		title = NSLocalizedString(@"Export failed", nil);
		message = [error localizedDescription];
	}
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
	[self presentViewController:alert animated:YES completion:nil];
}

#pragma mark Table view

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return [expenses count] > 0 ? SectionCount : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return section == SectionCategories ? [categoryTotals count] : [expenses count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if ([expenses count] == 0)
		return nil;
	return section == SectionCategories ? NSLocalizedString(@"Categories", nil) : NSLocalizedString(@"Expenses", nil);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	return [expenses count] == 0 ? NSLocalizedString(@"No expenses this month", nil) : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	static NSString *CategoryIdentifier = @"Category";
	static NSString *ExpenseIdentifier = @"Expense";

	if ([indexPath section] == SectionCategories) {
		UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:CategoryIdentifier];
		if (cell == nil) {
			cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:CategoryIdentifier] autorelease];
			[cell setSelectionStyle:UITableViewCellSelectionStyleNone];
		}
		NSDictionary *row = [categoryTotals objectAtIndex:[indexPath row]];
		NSDecimalNumber *share = [total compare:[NSDecimalNumber zero]] == NSOrderedSame
			? [NSDecimalNumber zero]
			: [[row objectForKey:@"total"] decimalNumberByDividingBy:total];
		[[cell textLabel] setText:[NSString stringWithFormat:@"%@ (%@)", NSLocalizedString([row objectForKey:@"category"], nil),
			[percentFormatter stringFromNumber:share]]];
		[[cell detailTextLabel] setText:[currencyFormatter stringFromNumber:[row objectForKey:@"total"]]];
		return cell;
	}

	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:ExpenseIdentifier];
	if (cell == nil) {
		cell = [[[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:ExpenseIdentifier] autorelease];
		UILabel *amountLabel = [[UILabel alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 110.0f, 30.0f)];
		[amountLabel setTextAlignment:NSTextAlignmentRight];
		[cell setAccessoryView:amountLabel];
		[amountLabel release];
	}
	Expense *expense = [expenses objectAtIndex:[indexPath row]];
	NSString *category = NSLocalizedString([expense category], nil);
	[[cell textLabel] setText:[[expense note] length] > 0 ? [expense note] : category];
	[[cell detailTextLabel] setText:[NSString stringWithFormat:@"%@ · %@", [dayFormatter stringFromDate:[expense date]], category]];
	[(UILabel *)[cell accessoryView] setText:[currencyFormatter stringFromNumber:[expense amount]]];
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	if ([indexPath section] != SectionExpenses)
		return;
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	EntryViewController *entry = [[EntryViewController alloc] initWithExpense:[expenses objectAtIndex:[indexPath row]] store:store];
	[self presentEntry:entry];
	[entry release];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath
{
	return [indexPath section] == SectionExpenses;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath
{
	/* The store's notification reloads the table. */
	if (editingStyle == UITableViewCellEditingStyleDelete)
		[store removeExpense:[expenses objectAtIndex:[indexPath row]]];
}

@end
