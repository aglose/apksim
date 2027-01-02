#import <UIKit/UIKit.h>

@class Expense, ExpenseStore, CurrencyFieldDelegate;

/* The form for a new expense, or for changing an existing one. */
@interface EntryViewController : UIViewController <UIPickerViewDataSource, UIPickerViewDelegate, UITextFieldDelegate>
{
	ExpenseStore *_store;
	Expense *_expense;
	NSString *_category;
	NSDate *_date;
	CurrencyFieldDelegate *_amountDelegate;
	NSDateFormatter *_dateFormatter;

	UITextField *_amountField;
	UITextField *_categoryField;
	UITextField *_dateField;
	UITextField *_noteField;
	NSArray *_fields;
	NSMutableArray *_rows;
	UIPickerView *_categoryPicker;
	UIDatePicker *_datePicker;
	UISegmentedControl *_stepControl;
}

/* `expense` is nil for a new one */
- (id)initWithExpense:(Expense *)expense store:(ExpenseStore *)store;

@end
