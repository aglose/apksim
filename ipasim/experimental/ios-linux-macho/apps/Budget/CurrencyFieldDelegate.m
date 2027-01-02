#import "CurrencyFieldDelegate.h"

#define MAX_DIGITS 9

@implementation CurrencyFieldDelegate

@synthesize amount;

- (id)initWithCurrencyCode:(NSString *)code
{
	if ((self = [super init])) {
		formatter = [[NSNumberFormatter alloc] init];
		[formatter setNumberStyle:NSNumberFormatterCurrencyStyle];
		[formatter setCurrencyCode:code];
		amount = [[NSDecimalNumber zero] retain];
	}
	return self;
}

- (void)dealloc
{
	[formatter release];
	[amount release];
	[super dealloc];
}

- (void)setTarget:(id)aTarget action:(SEL)anAction
{
	target = aTarget;
	action = anAction;
}

- (NSString *)text
{
	return [formatter stringFromNumber:amount];
}

- (BOOL)textField:(UITextField *)textField shouldChangeCharactersInRange:(NSRange)range replacementString:(NSString *)string
{
	NSString *proposed = [[textField text] stringByReplacingCharactersInRange:range withString:string];
	NSCharacterSet *others = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789"] invertedSet];
	NSString *digits = [[proposed componentsSeparatedByCharactersInSet:others] componentsJoinedByString:@""];
	if ([string length] == 0 && [digits length] > 0) {
		/* Backspace over the currency sign or a separator still takes the last digit. */
		NSString *removed = [[textField text] substringWithRange:range];
		if ([removed rangeOfCharacterFromSet:[others invertedSet]].location == NSNotFound)
			digits = [digits substringToIndex:[digits length] - 1];
	}
	unsigned long long mantissa = strtoull([digits UTF8String], NULL, 10);
	if ([[NSString stringWithFormat:@"%llu", mantissa] length] > MAX_DIGITS)
		return NO;

	short exponent = (short)-[formatter maximumFractionDigits];
	[self setAmount:[NSDecimalNumber decimalNumberWithMantissa:mantissa exponent:exponent isNegative:NO]];
	[textField setText:[self text]];
	[target performSelector:action withObject:textField];
	return NO;
}

- (void)textFieldDidBeginEditing:(UITextField *)textField
{
	UITextPosition *end = [textField endOfDocument];
	[textField setSelectedTextRange:[textField textRangeFromPosition:end toPosition:end]];
}

@end
