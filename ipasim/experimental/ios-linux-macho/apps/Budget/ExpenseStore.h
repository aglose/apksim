#import <Foundation/Foundation.h>

@class Expense;

extern NSString * const ExpenseStoreDidChangeNotification;

/* The expenses of a JSON file, which is written after each change. */
@interface ExpenseStore : NSObject
{
@private
	NSString *path;
	NSString *currencyCode;
	NSMutableArray *expenses;
	NSCalendar *calendar;
}

@property (nonatomic, readonly) NSString *currencyCode;
@property (nonatomic, readonly) NSCalendar *calendar;

- (id)initWithPath:(NSString *)aPath;

- (void)addExpense:(Expense *)expense;
- (void)replaceExpense:(Expense *)old withExpense:(Expense *)expense;
- (void)removeExpense:(Expense *)expense;

/* `month` is any moment of the month */
- (NSArray *)expensesInMonth:(NSDate *)month;
- (NSDecimalNumber *)totalOfExpenses:(NSArray *)someExpenses;
/* Dictionaries with "category" and "total", the largest total first */
- (NSArray *)categoryTotalsOfExpenses:(NSArray *)someExpenses;

- (NSString *)exportMonth:(NSDate *)month error:(NSError **)error;

@end
