#ifndef APX_NSURLCACHE_H
#define APX_NSURLCACHE_H
#include <Foundation/NSObject.h>
@class NSData, NSDictionary, NSURLRequest, NSURLResponse, NSDate, NSString, NSURL,
    NSURLSessionDataTask;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSUInteger, NSURLCacheStoragePolicy) {
  NSURLCacheStorageAllowed,
  NSURLCacheStorageAllowedInMemoryOnly,
  NSURLCacheStorageNotAllowed,
};
@interface NSCachedURLResponse : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithResponse:(NSURLResponse *)response data:(NSData *)data;
- (instancetype)initWithResponse:(NSURLResponse *)response
                            data:(NSData *)data
                        userInfo:(nullable NSDictionary *)userInfo
                   storagePolicy:(NSURLCacheStoragePolicy)storagePolicy;
@property(readonly, copy) NSURLResponse *response;
@property(readonly, copy) NSData *data;
@property(nullable, readonly, copy) NSDictionary *userInfo;
@property(readonly) NSURLCacheStoragePolicy storagePolicy;
@end
@interface NSURLCache : NSObject
@property(class, strong) NSURLCache *sharedURLCache;
- (instancetype)initWithMemoryCapacity:(NSUInteger)memoryCapacity
                          diskCapacity:(NSUInteger)diskCapacity
                              diskPath:(nullable NSString *)path;
- (instancetype)initWithMemoryCapacity:(NSUInteger)memoryCapacity
                          diskCapacity:(NSUInteger)diskCapacity
                          directoryURL:(nullable NSURL *)directoryURL NS_REFINED_FOR_SWIFT;
- (nullable NSCachedURLResponse *)cachedResponseForRequest:(NSURLRequest *)request;
- (void)storeCachedResponse:(NSCachedURLResponse *)cachedResponse forRequest:(NSURLRequest *)request;
- (void)removeCachedResponseForRequest:(NSURLRequest *)request;
- (void)removeAllCachedResponses;
- (void)removeCachedResponsesSinceDate:(NSDate *)date;
@property NSUInteger memoryCapacity;
@property NSUInteger diskCapacity;
@property(readonly) NSUInteger currentMemoryUsage;
@property(readonly) NSUInteger currentDiskUsage;
- (void)storeCachedResponse:(NSCachedURLResponse *)cachedResponse forDataTask:(NSURLSessionDataTask *)dataTask;
- (void)getCachedResponseForDataTask:(NSURLSessionDataTask *)dataTask
                   completionHandler:(void (^)(NSCachedURLResponse *_Nullable cachedResponse))completionHandler;
- (void)removeCachedResponseForDataTask:(NSURLSessionDataTask *)dataTask;
@end
NS_ASSUME_NONNULL_END
#endif
