#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Hands every message of a protocol to all its delegates, held weakly, in the order they were added. A returning method
// gives the last delegate's answer. Optional methods nobody implements do nothing.
@interface DYMulticastDelegate<__covariant P> : NSProxy
+ (P)multicastForProtocol:(Protocol *)protocol;
- (void)addDelegate:(id)delegate;
- (void)removeDelegate:(id)delegate;
@end

// Records messages to replay them later, on anything: [[recorder record] setTitle:@"x"]; [recorder replayOn:label].
@interface DYRecorder : NSObject
- (id)recordFor:(Class)cls;
- (void)replayOn:(id)target;
@property (nonatomic, readonly) NSUInteger count;
@end

// Stands in for a target that would otherwise be retained, such as an NSTimer's.
@interface DYWeakTarget : NSObject
+ (instancetype)weakTargetWithObject:(id)object;
@end

// Created only when the first message arrives.
@interface DYLazy : NSProxy
+ (id)lazyObjectOfClass:(Class)cls with:(id (^)(void))factory;
@end

@interface NSArray<ObjectType> (DYHigherOrder)
// [[names dy_collect] uppercaseString] is an array.
@property (nonatomic, readonly) id dy_collect;
@end

NS_ASSUME_NONNULL_END
