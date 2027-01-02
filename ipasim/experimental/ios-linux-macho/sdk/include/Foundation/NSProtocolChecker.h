#ifndef APX_NSPROTOCOLCHECKER_H
#define APX_NSPROTOCOLCHECKER_H
#include <Foundation/NSProxy.h>
NS_ASSUME_NONNULL_BEGIN
@interface NSProtocolChecker : NSProxy
+ (instancetype)protocolCheckerWithTarget:(NSObject *)anObject protocol:(Protocol *)aProtocol;
- (instancetype)initWithTarget:(NSObject *)anObject protocol:(Protocol *)aProtocol;
@property (readonly) Protocol *protocol;
@property (nullable, readonly, retain) NSObject *target;
@end
NS_ASSUME_NONNULL_END
#endif
