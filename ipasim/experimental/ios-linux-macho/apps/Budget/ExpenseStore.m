#import "ExpenseStore.h"
#import "Expense.h"

NSString * const ExpenseStoreDidChangeNotification = @"ExpenseStoreDidChangeNotification";

@interface ExpenseStore (Private)
- (void)load;
- (BOOL)save;
- (NSString *)csvField:(NSString *)text separator:(NSString *)separator;
@end

@implementation ExpenseStore

@synthesize currencyCode, calendar;

- (id)initWithPath:(NSString *)aPath
{
	if ((self = [super init])) {
		path = [aPath copy];
		expenses = [[NSMutableArray alloc] init];
		calendar = [[NSCalendar currentCalendar] retain];
		currencyCode = [[[NSLocale currentLocale] objectForKey:NSLocaleCurrencyCode] copy];
		if (currencyCode == nil)
			currencyCode = @"USD";
		[self load];
	}
	return self;
}

- (void)dealloc
{
	[path release];
	[currencyCode release];
	[expenses release];
	[calendar release];
	[super dealloc];
}

#pragma mark Changes

- (void)didChange
{
	[expenses sortUsingSelector:@selector(compareNewestFirst:)];
	[self save];
	[[NSNotificationCenter defaultCenter] postNotificationName:ExpenseStoreDidChangeNotification object:self];
}

- (void)addExpense:(Expense *)expense
{
	[expenses addObject:expense];
	[self didChange];
}

- (void)replaceExpense:(Expense *)old withExpense:(Expense *)expense
{
	NSUInteger index = [expenses indexOfObjectIdenticalTo:old];
	if (index == NSNotFound)
		[expenses addObject:expense];
	else
		[expenses replaceObjectAtIndex:index withObject:expense];
	[self didChange];
}

- (void)removeExpense:(Expense *)expense
{
	[expenses removeObjectIdenticalTo:expense];
	[self didChange];
}

#pragma mark Queries

- (NSArray *)expensesInMonth:(NSDate *)month
{
	NSDate *start = nil;
	NSTimeInterval length = 0;
	if (![calendar rangeOfUnit:NSCalendarUnitMonth startDate:&start interval:&length forDate:month])
		return [NSArray array];
	NSDate *end = [start dateByAddingTimeInterval:length];
	NSPredicate *predicate = [NSPredicate predicateWithFormat:@"date >= %@ AND date < %@", start, end];
	return [expenses filteredArrayUsingPredicate:predicate];
}

- (NSDecimalNumber *)totalOfExpenses:(NSArray *)someExpenses
{
	NSDecimalNumber *total = [NSDecimalNumber zero];
	NSEnumerator *enumerator = [someExpenses objectEnumerator];
	Expense *expense;
	while ((expense = [enumerator nextObject]))
		total = [total decimalNumberByAdding:[expense amount]];
	return total;
}

static NSInteger CompareTotals(id left, id right, void *context)
{
	NSComparisonResult result = [[right objectForKey:@"total"] compare:[left objectForKey:@"total"]];
	if (result == NSOrderedSame)
		result = [[left objectForKey:@"category"] caseInsensitiveCompare:[right objectForKey:@"category"]];
	return result;
}

- (NSArray *)categoryTotalsOfExpenses:(NSArray *)someExpenses
{
	NSMutableDictionary *totals = [NSMutableDictionary dictionary];
	for (Expense *expense in someExpenses) {
		NSDecimalNumber *sum = [totals objectForKey:[expense category]];
		sum = sum ? [sum decimalNumberByAdding:[expense amount]] : [expense amount];
		[totals setObject:sum forKey:[expense category]];
	}
	NSMutableArray *result = [NSMutableArray arrayWithCapacity:[totals count]];
	for (NSString *category in totals)
		[result addObject:[NSDictionary dictionaryWithObjectsAndKeys:category, @"category", [totals objectForKey:category], @"total", nil]];
	[result sortUsingFunction:CompareTotals context:NULL];
	return result;
}

#pragma mark Files

- (void)load
{
	NSData *data = [NSData dataWithContentsOfFile:path];
	if (data == nil)
		return;
	NSError *error = nil;
	NSDictionary *root = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
	if (![root isKindOfClass:[NSDictionary class]]) {
		NSLog(@"Budget: %@ is not readable: %@", [path lastPathComponent], error);
		return;
	}
	NSString *code = [root objectForKey:@"currency"];
	if ([code isKindOfClass:[NSString class]]) {
		[currencyCode release];
		currencyCode = [code copy];
	}
	for (NSDictionary *dictionary in [root objectForKey:@"expenses"]) {
		Expense *expense = [[Expense alloc] initWithDictionary:dictionary];
		if (expense != nil)
			[expenses addObject:expense];
		else
			NSLog(@"Budget: skipped %@", dictionary);
		[expense release];
	}
	[expenses sortUsingSelector:@selector(compareNewestFirst:)];
}

- (BOOL)save
{
	NSDictionary *root = [NSDictionary dictionaryWithObjectsAndKeys:
		[NSNumber numberWithInt:2], @"version",
		currencyCode, @"currency",
		[expenses valueForKey:@"dictionaryRepresentation"], @"expenses",
		nil];
	NSError *error = nil;
	NSData *data = [NSJSONSerialization dataWithJSONObject:root
	                                               options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
	                                                 error:&error];
	if (data == nil) {
		NSLog(@"Budget: cannot encode: %@", error);
		return NO;
	}
	/* The file before this change is kept next to it. */
	NSFileManager *manager = [NSFileManager defaultManager];
	NSString *backup = [[path stringByDeletingPathExtension] stringByAppendingPathExtension:@"bak"];
	if ([manager fileExistsAtPath:path]) {
		[manager removeItemAtPath:backup error:NULL];
		if (![manager copyItemAtPath:path toPath:backup error:&error])
			NSLog(@"Budget: no backup: %@", [error localizedDescription]);
	}
	if (![data writeToFile:path options:NSDataWritingAtomic error:&error]) {
		NSLog(@"Budget: cannot save: %@", [error localizedDescription]);
		return NO;
	}
	return YES;
}

- (NSString *)csvField:(NSString *)text separator:(NSString *)separator
{
	NSMutableCharacterSet *special = [NSMutableCharacterSet characterSetWithCharactersInString:@"\"\r\n"];
	[special addCharactersInString:separator];
	if ([text rangeOfCharacterFromSet:special].location == NSNotFound)
		return text;
	return [NSString stringWithFormat:@"\"%@\"", [text stringByReplacingOccurrencesOfString:@"\"" withString:@"\"\""]];
}

- (NSString *)exportMonth:(NSDate *)month error:(NSError **)error
{
	/* Spreadsheets expect a semicolon where the comma is the decimal separator. */
	NSLocale *locale = [NSLocale currentLocale];
	NSString *separator = [[locale objectForKey:NSLocaleDecimalSeparator] isEqualToString:@","] ? @";" : @",";
	NSDateFormatter *dates = [[[NSDateFormatter alloc] init] autorelease];
	[dates setLocale:[[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"] autorelease]];
	[dates setDateFormat:@"yyyy-MM-dd"];

	NSMutableString *csv = [NSMutableString stringWithString:@"\ufeff"];
	[csv appendString:[[NSArray arrayWithObjects:NSLocalizedString(@"Date", nil), NSLocalizedString(@"Category", nil),
		NSLocalizedString(@"Amount", nil), NSLocalizedString(@"Note", nil), nil] componentsJoinedByString:separator]];
	[csv appendString:@"\r\n"];
	for (Expense *expense in [self expensesInMonth:month]) {
		NSArray *fields = [NSArray arrayWithObjects:
			[dates stringFromDate:[expense date]],
			[self csvField:NSLocalizedString([expense category], nil) separator:separator],
			[[expense amount] descriptionWithLocale:locale],
			[self csvField:[expense note] separator:separator],
			nil];
		[csv appendFormat:@"%@\r\n", [fields componentsJoinedByString:separator]];
	}
	[dates setDateFormat:@"yyyy-MM"];
	NSString *name = [NSString stringWithFormat:@"Budget-%@.csv", [dates stringFromDate:month]];
	NSString *file = [[path stringByDeletingLastPathComponent] stringByAppendingPathComponent:name];
	return [csv writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:error] ? name : nil;
}

@end
