#import <UIKit/UIKit.h>

/*
 * Formats an amount while it is typed: the digits fill the number from the right, as at a till, so that 1 2 3 4 reads
 * 0,01 € 0,12 € 1,23 € 12,34 €.
 */
@interface CurrencyFieldDelegate : NSObject <UITextFieldDelegate>
{
	NSNumberFormatter *formatter;
	NSDecimalNumber *amount;
	id target;
	SEL action;
}

@property (nonatomic, retain) NSDecimalNumber *amount;

- (id)initWithCurrencyCode:(NSString *)code;
- (NSString *)text;
- (void)setTarget:(id)aTarget action:(SEL)anAction;

@end
