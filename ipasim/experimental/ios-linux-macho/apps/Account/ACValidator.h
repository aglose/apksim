#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, ACPasswordStrength) {
    ACPasswordStrengthUnacceptable,
    ACPasswordStrengthFair,
    ACPasswordStrengthStrong,
};

/// Each method answers what is wrong with a value, for showing below its field, or nil.
@interface ACValidator : NSObject
+ (nullable NSString *)problemWithName:(nullable NSString *)name;
+ (nullable NSString *)problemWithEmail:(nullable NSString *)email;
+ (nullable NSString *)problemWithPassword:(nullable NSString *)password;
+ (nullable NSString *)problemWithServerAddress:(nullable NSString *)address;
+ (ACPasswordStrength)strengthOfPassword:(NSString *)password;
@end

NS_ASSUME_NONNULL_END
