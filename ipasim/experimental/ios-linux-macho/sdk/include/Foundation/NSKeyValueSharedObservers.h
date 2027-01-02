#ifndef APX_FOUNDATION_NSKEYVALUESHAREDOBSERVERS_H
#define APX_FOUNDATION_NSKEYVALUESHAREDOBSERVERS_H
#include <Foundation/NSKeyValueObserving.h>
NS_ASSUME_NONNULL_BEGIN
// A set of observers that many objects of one class get at once.
@interface NSKeyValueSharedObserversSnapshot : NSObject
- (instancetype)init NS_UNAVAILABLE;
@end
@interface NSKeyValueSharedObservers : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (id)initWithObservableClass:(Class)observableClass;
- (void)addSharedObserver:(NSObject *)observer
                   forKey:(NSString *)key
                  options:(NSKeyValueObservingOptions)options
                  context:(nullable void *)context;
- (NSKeyValueSharedObserversSnapshot *)snapshot;
@end
@interface NSObject (NSKeyValueSharedObserverRegistration)
- (void)setSharedObservers:(nullable NSKeyValueSharedObserversSnapshot *)sharedObservers;
@end
NS_ASSUME_NONNULL_END
#endif
