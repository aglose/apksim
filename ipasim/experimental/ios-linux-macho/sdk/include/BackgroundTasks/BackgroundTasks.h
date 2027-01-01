#pragma once
#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const BGTaskSchedulerErrorDomain;
typedef NS_ERROR_ENUM(BGTaskSchedulerErrorDomain, BGTaskSchedulerErrorCode) {
  BGTaskSchedulerErrorCodeUnavailable = 1, BGTaskSchedulerErrorCodeTooManyPendingTaskRequests, BGTaskSchedulerErrorCodeNotPermitted,
  BGTaskSchedulerErrorCodeImmediateRunIneligible
};
@interface BGTaskRequest : NSObject <NSCopying>
- (instancetype)initWithIdentifier:(NSString *)identifier;
@property (readonly, copy) NSString *identifier;
@property (nullable, copy) NSDate *earliestBeginDate;
@end
@interface BGAppRefreshTaskRequest : BGTaskRequest @end
@interface BGProcessingTaskRequest : BGTaskRequest
@property BOOL requiresNetworkConnectivity, requiresExternalPower;
@end
@interface BGHealthResearchTaskRequest : BGProcessingTaskRequest @end
@interface BGContinuedProcessingTaskRequest : BGTaskRequest
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title subtitle:(NSString *)subtitle;
@property (readonly, copy) NSString *title, *subtitle;
@property NSInteger strategy;
@property NSUInteger requiredResources;
@end
@interface BGTask : NSObject
@property (readonly) NSString *identifier;
@property (nullable, copy) void (^expirationHandler)(void);
- (void)setTaskCompletedWithSuccess:(BOOL)success;
@end
@interface BGAppRefreshTask : BGTask @end
@interface BGProcessingTask : BGTask @end
@interface BGHealthResearchTask : BGProcessingTask @end
@interface BGContinuedProcessingTask : BGTask <NSProgressReporting>
@property (readonly) NSString *title, *subtitle;
- (void)updateTitle:(NSString *)title subtitle:(NSString *)subtitle;
@end
// Tasks that were submitted wait for the control command `background launch IDENTIFIER`; one that continues starts at once.
@interface BGTaskScheduler : NSObject
@property (class, readonly) BGTaskScheduler *sharedScheduler;
- (BOOL)registerForTaskWithIdentifier:(NSString *)identifier usingQueue:(nullable dispatch_queue_t)queue launchHandler:(void (^)(BGTask *))handler;
- (BOOL)submitTaskRequest:(BGTaskRequest *)taskRequest error:(NSError **)error;
- (void)cancelTaskRequestWithIdentifier:(NSString *)identifier;
- (void)cancelAllTaskRequests;
- (void)getPendingTaskRequestsWithCompletionHandler:(void (^)(NSArray<BGTaskRequest *> *))handler;
@end
NS_ASSUME_NONNULL_END
