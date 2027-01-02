#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const ACKeychainErrorDomain;

/// Generic passwords of one service.
@interface ACKeychain : NSObject
@property (nonatomic, copy, readonly) NSString *service;

- (instancetype)initWithService:(NSString *)service;
/// Adds the item, or changes the one that is there.
- (BOOL)setData:(NSData *)data forAccount:(NSString *)account error:(NSError **)error;
/// nil without an error when there is no such item.
- (nullable NSData *)dataForAccount:(NSString *)account error:(NSError **)error;
- (BOOL)removeAccount:(NSString *)account error:(NSError **)error;
- (NSArray<NSString *> *)accounts;
@end

NS_ASSUME_NONNULL_END
