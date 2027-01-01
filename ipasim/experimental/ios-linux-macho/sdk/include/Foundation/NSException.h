#ifndef APX_NSEXCEPTION_H
#define APX_NSEXCEPTION_H
#include <Foundation/NSDictionary.h>
#include <Foundation/NSString.h>
@class NSNumber;
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSExceptionName const NSGenericException, NSRangeException, NSInvalidArgumentException,
    NSInternalInconsistencyException, NSMallocException, NSObjectInaccessibleException, NSObjectNotAvailableException,
    NSDestinationInvalidException, NSPortTimeoutException, NSInvalidSendPortException, NSInvalidReceivePortException,
    NSPortSendException, NSPortReceiveException, NSOldStyleException, NSInconsistentArchiveException;
__attribute__((__objc_exception__))
@interface NSException : NSObject <NSCopying, NSSecureCoding>
+ (NSException *)exceptionWithName:(NSExceptionName)name
                            reason:(nullable NSString *)reason
                          userInfo:(nullable NSDictionary *)userInfo;
- (instancetype)initWithName:(NSExceptionName)aName
                      reason:(nullable NSString *)aReason
                    userInfo:(nullable NSDictionary *)aUserInfo NS_DESIGNATED_INITIALIZER;
@property(readonly, copy) NSExceptionName name;
@property(nullable, readonly, copy) NSString *reason;
@property(nullable, readonly, copy) NSDictionary *userInfo;
@property(readonly, copy) NSArray<NSNumber *> *callStackReturnAddresses;
@property(readonly, copy) NSArray<NSString *> *callStackSymbols;
- (void)raise;
@end
@interface NSException (NSExceptionRaisingConveniences)
+ (void)raise:(NSExceptionName)name format:(NSString *)format, ... NS_FORMAT_FUNCTION(2, 3);
+ (void)raise:(NSExceptionName)name format:(NSString *)format arguments:(va_list)argList NS_FORMAT_FUNCTION(2, 0);
@end
typedef void NSUncaughtExceptionHandler(NSException *exception);
FOUNDATION_EXPORT NSUncaughtExceptionHandler *_Nullable NSGetUncaughtExceptionHandler(void);
FOUNDATION_EXPORT void NSSetUncaughtExceptionHandler(NSUncaughtExceptionHandler *_Nullable);

@interface NSAssertionHandler : NSObject
@property(class, readonly, strong) NSAssertionHandler *currentHandler;
- (void)handleFailureInMethod:(SEL)selector
                       object:(id)object
                         file:(NSString *)fileName
                   lineNumber:(NSInteger)line
                  description:(nullable NSString *)format, ... NS_FORMAT_FUNCTION(5, 6);
- (void)handleFailureInFunction:(NSString *)functionName
                           file:(NSString *)fileName
                     lineNumber:(NSInteger)line
                    description:(nullable NSString *)format, ... NS_FORMAT_FUNCTION(4, 5);
@end
FOUNDATION_EXPORT NSString *const NSAssertionHandlerKey;
#if defined(NS_BLOCK_ASSERTIONS)
#define NSAssert(condition, desc, ...) do {} while (0)
#define NSCAssert(condition, desc, ...) do {} while (0)
#else
#define NSAssert(condition, desc, ...) \
  do { \
    if (__builtin_expect(!(condition), 0)) { \
      [[NSAssertionHandler currentHandler] handleFailureInMethod:_cmd object:self \
          file:[NSString stringWithUTF8String:__FILE__] lineNumber:__LINE__ description:(desc), ##__VA_ARGS__]; \
    } \
  } while (0)
#define NSCAssert(condition, desc, ...) \
  do { \
    if (__builtin_expect(!(condition), 0)) { \
      [[NSAssertionHandler currentHandler] handleFailureInFunction:[NSString stringWithUTF8String:__PRETTY_FUNCTION__] \
          file:[NSString stringWithUTF8String:__FILE__] lineNumber:__LINE__ description:(desc), ##__VA_ARGS__]; \
    } \
  } while (0)
#endif
#define NSAssert1(condition, desc, a1) NSAssert((condition), (desc), (a1))
#define NSAssert2(condition, desc, a1, a2) NSAssert((condition), (desc), (a1), (a2))
#define NSAssert3(condition, desc, a1, a2, a3) NSAssert((condition), (desc), (a1), (a2), (a3))
#define NSCAssert1(condition, desc, a1) NSCAssert((condition), (desc), (a1))
#define NSCAssert2(condition, desc, a1, a2) NSCAssert((condition), (desc), (a1), (a2))
#define NSParameterAssert(condition) NSAssert((condition), @"Invalid parameter not satisfying: %@", @#condition)
NS_ASSUME_NONNULL_END
#endif
