#ifndef APX_CIFILTERGENERATOR_H
#define APX_CIFILTERGENERATOR_H
#import <CoreImage/CIFilterConstructor.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString *const kCIFilterGeneratorExportedKey, *const kCIFilterGeneratorExportedKeyTargetObject, *const kCIFilterGeneratorExportedKeyName;

// Several filters, connected, that make one: the chain itself and what a filter made of it lets one set.
@interface CIFilterGenerator : NSObject <NSSecureCoding, NSCopying, CIFilterConstructor>
+ (CIFilterGenerator *)filterGenerator;
+ (nullable CIFilterGenerator *)filterGeneratorWithContentsOfURL:(NSURL *)aURL;
- (nullable id)initWithContentsOfURL:(NSURL *)aURL;
- (void)connectObject:(id)sourceObject withKey:(nullable NSString *)sourceKey toObject:(id)targetObject withKey:(NSString *)targetKey;
- (void)disconnectObject:(id)sourceObject withKey:(NSString *)sourceKey toObject:(id)targetObject withKey:(NSString *)targetKey;
- (void)exportKey:(NSString *)key fromObject:(id)targetObject withName:(nullable NSString *)exportedKeyName;
- (void)removeExportedKey:(NSString *)exportedKeyName;
@property (nonatomic, readonly) NSDictionary *exportedKeys;
- (void)setAttributes:(NSDictionary *)attributes forExportedKey:(NSString *)key;
@property (nonatomic, retain) NSDictionary *classAttributes;
- (CIFilter *)filter;
- (void)registerFilterName:(NSString *)name;
- (BOOL)writeToURL:(NSURL *)aURL atomically:(BOOL)flag;
@end
NS_ASSUME_NONNULL_END
#endif
