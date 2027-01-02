#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The keys of what can be edited, in the form's order.
extern NSString *const PBPersonFirstNameKey;
extern NSString *const PBPersonLastNameKey;
extern NSString *const PBPersonCompanyKey;
extern NSString *const PBPersonPhoneKey;
extern NSString *const PBPersonEmailKey;

@interface PBPerson : NSObject
@property(nonatomic, readonly) NSInteger identifier;
@property(nonatomic, copy, nullable) NSString *firstName;
@property(nonatomic, copy, nullable) NSString *lastName;
@property(nonatomic, copy, nullable) NSString *company;
@property(nonatomic, copy, nullable) NSString *phone;
@property(nonatomic, copy, nullable) NSString *email;
@property(nonatomic, copy, nullable) NSString *note;

/// "Ann Smith", or the company of a contact that is not a person.
@property(nonatomic, readonly) NSString *displayName;
@property(nonatomic, readonly) NSString *initials;
/// What the list is sorted and sectioned by.
@property(nonatomic, readonly) NSString *lastNameFirst;
@property(nonatomic, readonly) NSString *firstNameFirst;

+ (NSArray<NSString *> *)editableKeys;
- (instancetype)initWithIdentifier:(NSInteger)identifier;
@end

NS_ASSUME_NONNULL_END
