// A model object that codes, copies, compares, describes and maps itself from its declared properties.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const DYModelErrorDomain;
typedef NS_ERROR_ENUM(DYModelErrorDomain, DYModelError) { DYModelErrorInvalidDictionary = 1, DYModelErrorInvalidValue = 2 };

typedef id _Nullable (^DYTransformer)(id value);

@interface DYModel : NSObject <NSSecureCoding, NSCopying>

+ (NSArray<NSString *> *)propertyKeys;  // stored ones: neither computed nor weak
- (nullable instancetype)initWithDictionary:(NSDictionary<NSString *, id> *)dictionary error:(NSError **)error;
+ (nullable NSArray *)modelsWithArray:(NSArray *)array error:(NSError **)error;
- (NSDictionary<NSString *, id> *)dictionaryValue;

// A subclass may implement `+ (DYTransformer)<key>Transformer` for a key, and `- (BOOL)validate<Key>:error:`.
@end

NS_ASSUME_NONNULL_END
