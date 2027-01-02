#ifndef APX_NSTHREAD_H
#define APX_NSTHREAD_H
#include <Foundation/NSDate.h>
#include <Foundation/NSNotification.h>
@class NSMutableDictionary, NSNumber;
NS_ASSUME_NONNULL_BEGIN
@interface NSThread : NSObject
@property(class, readonly, strong) NSThread *currentThread;
+ (void)detachNewThreadWithBlock:(void (^)(void))block;
+ (void)detachNewThreadSelector:(SEL)selector toTarget:(id)target withObject:(nullable id)argument;
+ (BOOL)isMultiThreaded;
@property(readonly, retain) NSMutableDictionary *threadDictionary;
+ (void)sleepUntilDate:(NSDate *)date;
+ (void)sleepForTimeInterval:(NSTimeInterval)ti;
+ (void)exit;
+ (double)threadPriority;
+ (BOOL)setThreadPriority:(double)p;
@property double threadPriority;
@property NSQualityOfService qualityOfService;
@property(class, readonly, copy) NSArray<NSNumber *> *callStackReturnAddresses;
@property(class, readonly, copy) NSArray<NSString *> *callStackSymbols;
@property(nullable, copy) NSString *name;
@property NSUInteger stackSize;
@property(readonly) BOOL isMainThread;
@property(class, readonly) BOOL isMainThread;
@property(class, readonly, strong) NSThread *mainThread;
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithTarget:(id)target selector:(SEL)selector object:(nullable id)argument;
- (instancetype)initWithBlock:(void (^)(void))block;
@property(readonly, getter=isExecuting) BOOL executing;
@property(readonly, getter=isFinished) BOOL finished;
@property(readonly, getter=isCancelled) BOOL cancelled;
- (void)cancel;
- (void)start;
- (void)main;
@end
FOUNDATION_EXPORT NSNotificationName const NSWillBecomeMultiThreadedNotification,
    NSDidBecomeSingleThreadedNotification, NSThreadWillExitNotification;
@interface NSObject (NSThreadPerformAdditions)
- (void)performSelectorOnMainThread:(SEL)aSelector
                         withObject:(nullable id)arg
                      waitUntilDone:(BOOL)wait
                              modes:(nullable NSArray<NSString *> *)array;
- (void)performSelectorOnMainThread:(SEL)aSelector withObject:(nullable id)arg waitUntilDone:(BOOL)wait;
- (void)performSelector:(SEL)aSelector
               onThread:(NSThread *)thr
             withObject:(nullable id)arg
          waitUntilDone:(BOOL)wait
                  modes:(nullable NSArray<NSString *> *)array;
- (void)performSelector:(SEL)aSelector onThread:(NSThread *)thr withObject:(nullable id)arg waitUntilDone:(BOOL)wait;
- (void)performSelectorInBackground:(SEL)aSelector withObject:(nullable id)arg;
@end
NS_ASSUME_NONNULL_END
#endif
