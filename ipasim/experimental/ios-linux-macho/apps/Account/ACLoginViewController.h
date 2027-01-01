#import "ACFormViewController.h"

@interface ACLoginViewController : ACFormViewController
@end

/// What was typed into the registration form, without the passwords, which are not kept anywhere.
@interface ACRegistrationDraft : NSObject <NSSecureCoding>
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *email;
@property (nonatomic) BOOL acceptsTerms;

+ (instancetype)savedDraft;
- (void)save;
+ (void)discard;
@end

@interface ACRegisterViewController : ACFormViewController
@end
