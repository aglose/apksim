#import <Foundation/Foundation.h>

/* The category names are the English texts, which NSLocalizedString translates. */
extern NSArray *ExpenseCategories(void);

@interface Expense : NSObject
{
	NSString *_uid;
	NSDecimalNumber *_amount;
	NSString *_category;
	NSDate *_date;
	NSString *_note;
}

@property (nonatomic, readonly, copy) NSString *uid;
@property (nonatomic, copy) NSDecimalNumber *amount;
@property (nonatomic, copy) NSString *category;
@property (nonatomic, retain) NSDate *date;
@property (nonatomic, copy) NSString *note;

+ (Expense *)expenseWithAmount:(NSDecimalNumber *)amount category:(NSString *)category date:(NSDate *)date note:(NSString *)note;

/* nil when the dictionary lacks an amount or a valid date */
- (id)initWithDictionary:(NSDictionary *)dictionary;
- (NSDictionary *)dictionaryRepresentation;

- (NSComparisonResult)compareNewestFirst:(Expense *)other;

@end
