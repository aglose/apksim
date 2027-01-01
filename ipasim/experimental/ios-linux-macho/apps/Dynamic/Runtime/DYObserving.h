// Key-value observing with blocks. An observation ends when the observed object goes away, or on -stop.
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface DYObservation : NSObject
- (void)stop;
@end

@interface NSObject (DYObserving)
- (DYObservation *)dy_observe:(NSString *)keyPath
                      options:(NSKeyValueObservingOptions)options
                        block:(void (^)(id object, NSDictionary<NSKeyValueChangeKey, id> *change))block;
@end

NS_ASSUME_NONNULL_END
