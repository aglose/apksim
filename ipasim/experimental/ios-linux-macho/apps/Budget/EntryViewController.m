#import "EntryViewController.h"
#import "CurrencyFieldDelegate.h"
#import "Expense.h"
#import "ExpenseStore.h"

#define ROW_HEIGHT 48.0f
#define CAPTION_WIDTH 110.0f
#define MARGIN 16.0f

@interface EntryViewController ()
- (UITextField *)addRowWithCaption:(NSString *)caption;
- (UIToolbar *)inputToolbar;
- (void)updateFields;
- (UITextField *)activeField;
@end

@implementation EntryViewController

- (id)initWithExpense:(Expense *)expense store:(ExpenseStore *)store
{
	if ((self = [super initWithNibName:nil bundle:nil])) {
		_store = [store retain];
		_expense = [expense retain];
		_category = [(expense ? [expense category] : [ExpenseCategories() objectAtIndex:0]) copy];
		_date = [(expense ? [expense date] : [NSDate date]) retain];
		_amountDelegate = [[CurrencyFieldDelegate alloc] initWithCurrencyCode:[store currencyCode]];
		if (expense != nil)
			[_amountDelegate setAmount:[expense amount]];
		_dateFormatter = [[NSDateFormatter alloc] init];
		[_dateFormatter setDateStyle:NSDateFormatterLongStyle];
		_rows = [[NSMutableArray alloc] init];
		[self setTitle:expense ? NSLocalizedString(@"Edit expense", nil) : NSLocalizedString(@"New expense", nil)];
	}
	return self;
}

- (void)dealloc
{
	[_amountField setDelegate:nil];
	[_categoryPicker setDelegate:nil];
	[_categoryPicker setDataSource:nil];
	[_store release];
	[_expense release];
	[_category release];
	[_date release];
	[_amountDelegate release];
	[_dateFormatter release];
	[_amountField release];
	[_categoryField release];
	[_dateField release];
	[_noteField release];
	[_fields release];
	[_rows release];
	[_categoryPicker release];
	[_datePicker release];
	[_stepControl release];
	[super dealloc];
}

#pragma mark View

- (UITextField *)addRowWithCaption:(NSString *)caption
{
	UIView *row = [[UIView alloc] initWithFrame:CGRectZero];
	[row setBackgroundColor:[UIColor secondarySystemGroupedBackgroundColor]];

	UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(MARGIN, 0.0f, CAPTION_WIDTH, ROW_HEIGHT)];
	[label setText:caption];
	[row addSubview:label];
	[label release];

	UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(MARGIN + CAPTION_WIDTH, 0.0f, 100.0f, ROW_HEIGHT)];
	[field setTextAlignment:NSTextAlignmentRight];
	[field setContentVerticalAlignment:UIControlContentVerticalAlignmentCenter];
	[field setAccessibilityLabel:caption];
	[field setTag:1];
	[row addSubview:field];

	UIView *line = [[UIView alloc] initWithFrame:CGRectMake(MARGIN, ROW_HEIGHT - 0.5f, 100.0f, 0.5f)];
	[line setBackgroundColor:[UIColor separatorColor]];
	[line setTag:2];
	[row addSubview:line];
	[line release];

	[[self view] addSubview:row];
	[_rows addObject:row];
	[row release];
	return field;  /* owned by the caller */
}

- (UIToolbar *)inputToolbar
{
	UIToolbar *toolbar = [[[UIToolbar alloc] initWithFrame:CGRectMake(0.0f, 0.0f, 320.0f, 44.0f)] autorelease];
	[toolbar setAutoresizingMask:UIViewAutoresizingFlexibleWidth];

	NSArray *titles = [NSArray arrayWithObjects:NSLocalizedString(@"Previous", nil), NSLocalizedString(@"Next", nil), nil];
	_stepControl = [[UISegmentedControl alloc] initWithItems:titles];
	[_stepControl setMomentary:YES];
	[_stepControl addTarget:self action:@selector(step:) forControlEvents:UIControlEventValueChanged];
	UIBarButtonItem *steps = [[[UIBarButtonItem alloc] initWithCustomView:_stepControl] autorelease];
	UIBarButtonItem *space = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace
	                                                                        target:nil
	                                                                        action:NULL] autorelease];
	UIBarButtonItem *done = [[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
	                                                                       target:self
	                                                                       action:@selector(endEditing:)] autorelease];
	[toolbar setItems:[NSArray arrayWithObjects:steps, space, done, nil]];
	return toolbar;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	[[self view] setBackgroundColor:[UIColor systemGroupedBackgroundColor]];

	[[self navigationItem] setLeftBarButtonItem:[[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel
	                                                                                           target:self
	                                                                                           action:@selector(cancel:)] autorelease]];
	[[self navigationItem] setRightBarButtonItem:[[[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave
	                                                                                            target:self
	                                                                                            action:@selector(save:)] autorelease]];

	_amountField = [self addRowWithCaption:NSLocalizedString(@"Amount", nil)];
	[_amountField setFont:[UIFont boldSystemFontOfSize:22.0f]];
	[_amountField setKeyboardType:UIKeyboardTypeNumberPad];
	[_amountField setDelegate:_amountDelegate];

	_categoryField = [self addRowWithCaption:NSLocalizedString(@"Category", nil)];
	_categoryPicker = [[UIPickerView alloc] init];
	[_categoryPicker setDataSource:self];
	[_categoryPicker setDelegate:self];
	[_categoryPicker selectRow:[ExpenseCategories() indexOfObject:_category] inComponent:0 animated:NO];
	[_categoryField setInputView:_categoryPicker];

	_dateField = [self addRowWithCaption:NSLocalizedString(@"Date", nil)];
	_datePicker = [[UIDatePicker alloc] init];
	[_datePicker setDatePickerMode:UIDatePickerModeDate];
	[_datePicker setPreferredDatePickerStyle:UIDatePickerStyleWheels];
	[_datePicker setMaximumDate:[NSDate date]];
	[_datePicker setDate:_date];
	[_datePicker addTarget:self action:@selector(dateChanged:) forControlEvents:UIControlEventValueChanged];
	[_dateField setInputView:_datePicker];

	_noteField = [self addRowWithCaption:NSLocalizedString(@"Note", nil)];
	[_noteField setPlaceholder:NSLocalizedString(@"optional", nil)];
	[_noteField setText:[_expense note]];
	[_noteField setReturnKeyType:UIReturnKeyDone];
	[_noteField setDelegate:self];

	_fields = [[NSArray alloc] initWithObjects:_amountField, _categoryField, _dateField, _noteField, nil];
	UIToolbar *toolbar = [self inputToolbar];
	for (UITextField *field in _fields)
		[field setInputAccessoryView:toolbar];
	[self updateFields];
}

- (void)viewWillLayoutSubviews
{
	[super viewWillLayoutSubviews];
	UIEdgeInsets safe = [[self view] safeAreaInsets];
	CGRect bounds = [[self view] bounds];
	CGFloat y = safe.top + 24.0f;
	for (UIView *row in _rows) {
		[row setFrame:CGRectMake(0.0f, y, CGRectGetWidth(bounds), ROW_HEIGHT)];
		CGFloat right = CGRectGetWidth(bounds) - safe.right;
		UIView *caption = [[row subviews] objectAtIndex:0];
		[caption setFrame:CGRectMake(safe.left + MARGIN, 0.0f, CAPTION_WIDTH, ROW_HEIGHT)];
		CGFloat fieldLeft = CGRectGetMaxX([caption frame]);
		[[row viewWithTag:1] setFrame:CGRectMake(fieldLeft, 0.0f, right - MARGIN - fieldLeft, ROW_HEIGHT)];
		[[row viewWithTag:2] setFrame:CGRectMake(safe.left + MARGIN, ROW_HEIGHT - 0.5f, CGRectGetWidth(bounds), 0.5f)];
		y += ROW_HEIGHT;
	}
}

- (void)viewDidAppear:(BOOL)animated
{
	[super viewDidAppear:animated];
	if (_expense == nil && [self activeField] == nil)
		[_amountField becomeFirstResponder];
}

- (void)updateFields
{
	[_amountField setText:[_amountDelegate text]];
	[_categoryField setText:NSLocalizedString(_category, nil)];
	[_dateField setText:[_dateFormatter stringFromDate:_date]];
}

- (UITextField *)activeField
{
	for (UITextField *field in _fields)
		if ([field isFirstResponder])
			return field;
	return nil;
}

#pragma mark Actions

- (void)step:(UISegmentedControl *)sender
{
	NSInteger index = [_fields indexOfObject:[self activeField]] + ([sender selectedSegmentIndex] == 0 ? -1 : 1);
	index = (index + [_fields count]) % [_fields count];
	[[_fields objectAtIndex:index] becomeFirstResponder];
}

- (void)endEditing:(id)sender
{
	[[self view] endEditing:YES];
}

- (void)dateChanged:(UIDatePicker *)sender
{
	[_date release];
	_date = [[sender date] retain];
	[self updateFields];
}

- (void)cancel:(id)sender
{
	[self dismissViewControllerAnimated:YES completion:NULL];
}

- (void)save:(id)sender
{
	if ([[_amountDelegate amount] compare:[NSDecimalNumber zero]] != NSOrderedDescending) {
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"No amount", nil)
		                                                               message:NSLocalizedString(@"Enter an amount greater than zero.", nil)
		                                                        preferredStyle:UIAlertControllerStyleAlert];
		__block UITextField *field = _amountField;
		[alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:^(UIAlertAction *action) {
			[field becomeFirstResponder];
		}]];
		[self presentViewController:alert animated:YES completion:nil];
		return;
	}
	NSString *note = [[_noteField text] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	/* The file keeps days, so the order in the list must not depend on the time. */
	NSDate *day = [[_store calendar] startOfDayForDate:_date];
	Expense *expense = [Expense expenseWithAmount:[_amountDelegate amount] category:_category date:day note:note];
	if (_expense != nil)
		[_store replaceExpense:_expense withExpense:expense];
	else
		[_store addExpense:expense];
	[self dismissViewControllerAnimated:YES completion:NULL];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField
{
	[textField resignFirstResponder];
	return NO;
}

#pragma mark Category picker

- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)pickerView
{
	return 1;
}

- (NSInteger)pickerView:(UIPickerView *)pickerView numberOfRowsInComponent:(NSInteger)component
{
	return [ExpenseCategories() count];
}

- (NSString *)pickerView:(UIPickerView *)pickerView titleForRow:(NSInteger)row forComponent:(NSInteger)component
{
	return NSLocalizedString([ExpenseCategories() objectAtIndex:row], nil);
}

- (void)pickerView:(UIPickerView *)pickerView didSelectRow:(NSInteger)row inComponent:(NSInteger)component
{
	[_category release];
	_category = [[ExpenseCategories() objectAtIndex:row] copy];
	[self updateFields];
}

@end
