#pragma once
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, OSLogStoreScope) { OSLogStoreSystem = 0, OSLogStoreCurrentProcessIdentifier = 1 };
typedef NS_OPTIONS(NSUInteger, OSLogEnumeratorOptions) { OSLogEnumeratorReverse = 1 };
@interface OSLogEntry : NSObject @end
@interface OSLogEntryLog : OSLogEntry @end
@interface OSLogPosition : NSObject @end
@interface OSLogStore : NSObject
+ (nullable instancetype)storeWithScope:(OSLogStoreScope)scope error:(NSError **)error;
+ (nullable instancetype)localStoreAndReturnError:(NSError **)error;
+ (nullable instancetype)storeWithURL:(NSURL *)url error:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
