#import "Expense.h"

NSArray *ExpenseCategories(void)
{
	static NSArray *categories = nil;
	if (categories == nil)
		categories = [[NSArray alloc] initWithObjects:@"Food", @"Transport", @"Rent", @"Leisure", @"Health", @"Other", nil];
	return categories;
}

/* Files have the same dates and numbers whatever the region is. */
static NSLocale *FileLocale(void)
{
	static NSLocale *locale = nil;
	if (locale == nil)
		locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
	return locale;
}

static NSDateFormatter *FileDateFormatter(void)
{
	static NSDateFormatter *formatter = nil;
	if (formatter == nil) {
		formatter = [[NSDateFormatter alloc] init];
		[formatter setLocale:FileLocale()];
		[formatter setDateFormat:@"yyyy-MM-dd"];
	}
	return formatter;
}

@implementation Expense

@synthesize uid = _uid;
@synthesize amount = _amount;
@synthesize category = _category;
@synthesize date = _date;
@synthesize note = _note;

+ (Expense *)expenseWithAmount:(NSDecimalNumber *)amount category:(NSString *)category date:(NSDate *)date note:(NSString *)note
{
	Expense *expense = [[[self alloc] init] autorelease];
	[expense setAmount:amount];
	[expense setCategory:category];
	[expense setDate:date];
	[expense setNote:note];
	return expense;
}

- (id)init
{
	self = [super init];
	if (self != nil) {
		_uid = [[[NSUUID UUID] UUIDString] copy];
		_amount = [[NSDecimalNumber zero] copy];
		_category = @"Other";
		_date = [[NSDate date] retain];
		_note = @"";
	}
	return self;
}

- (id)initWithDictionary:(NSDictionary *)dictionary
{
	self = [self init];
	if (self == nil)
		return nil;

	id amount = [dictionary objectForKey:@"amount"];
	/* Version 1 of the file had numbers, version 2 has strings, which keep every digit. */
	if ([amount isKindOfClass:[NSNumber class]])
		amount = [amount stringValue];
	NSDecimalNumber *number = nil;
	if ([amount isKindOfClass:[NSString class]])
		number = [NSDecimalNumber decimalNumberWithString:amount locale:FileLocale()];
	NSDate *date = nil;
	if ([[dictionary objectForKey:@"date"] isKindOfClass:[NSString class]])
		date = [FileDateFormatter() dateFromString:[dictionary objectForKey:@"date"]];
	if (number == nil || [number isEqualToNumber:[NSDecimalNumber notANumber]] || date == nil) {
		[self release];
		return nil;
	}

	[self setAmount:number];
	[self setDate:date];
	NSString *uid = [dictionary objectForKey:@"id"];
	if ([uid isKindOfClass:[NSString class]]) {
		[_uid release];
		_uid = [uid copy];
	}
	NSString *category = [dictionary objectForKey:@"category"];
	if ([ExpenseCategories() containsObject:category])
		[self setCategory:category];
	id note = [dictionary objectForKey:@"note"];
	if (note != nil && note != [NSNull null])
		[self setNote:note];
	return self;
}

- (NSDictionary *)dictionaryRepresentation
{
	id note = [_note length] > 0 ? (id)_note : (id)[NSNull null];
	return [NSDictionary dictionaryWithObjectsAndKeys:
		_uid, @"id",
		[_amount descriptionWithLocale:FileLocale()], @"amount",
		_category, @"category",
		[FileDateFormatter() stringFromDate:_date], @"date",
		note, @"note",
		nil];
}

- (NSComparisonResult)compareNewestFirst:(Expense *)other
{
	NSComparisonResult result = [[other date] compare:_date];
	if (result == NSOrderedSame)
		result = [[other amount] compare:_amount];
	if (result == NSOrderedSame)
		result = [_uid compare:[other uid]];
	return result;
}

- (void)dealloc
{
	[_uid release];
	[_amount release];
	[_category release];
	[_date release];
	[_note release];
	[super dealloc];
}

@end
