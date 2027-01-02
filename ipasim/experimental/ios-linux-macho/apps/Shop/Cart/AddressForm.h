#import <UIKit/UIKit.h>

// Name, street, city and postcode in a stack view inside a scroll view that makes room for the keyboard.
@interface AddressForm : UIViewController
@property (nonatomic, copy) void (^onChange)(BOOL valid);
@property (nonatomic, readonly) NSDictionary<NSString *, NSString *> *values;
@property (nonatomic, readonly) BOOL valid;
@property (nonatomic, readonly) BOOL changed;
@end
