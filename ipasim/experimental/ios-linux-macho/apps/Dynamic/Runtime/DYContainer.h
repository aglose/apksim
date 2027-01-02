// A small dependency-injection container: protocols are bound to classes or blocks, and properties typed id<Protocol>
// marked with the DYInject protocol are filled in by reading their declarations.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@protocol DYInject
@end

@interface DYContainerException : NSException
@property (nonatomic, readonly, copy) NSArray<NSString *> *path;  // what was being resolved
@end

extern NSExceptionName const DYUnboundException;
extern NSExceptionName const DYCycleException;

@interface DYContainer : NSObject
- (void)bind:(Protocol *)protocol toClass:(Class)cls;
- (void)bind:(Protocol *)protocol shared:(BOOL)shared toBlock:(id (^)(DYContainer *container))block;
- (id)resolve:(Protocol *)protocol;  // raises a DYContainerException when it cannot
- (void)injectInto:(id)object;
- (id)objectForKeyedSubscript:(Protocol *)protocol;
@end

NS_ASSUME_NONNULL_END
