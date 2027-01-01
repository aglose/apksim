#ifndef APX_NSPOINTERARRAY_H
#define APX_NSPOINTERARRAY_H
#include <Foundation/NSArray.h>
#include <Foundation/NSPointerFunctions.h>
NS_ASSUME_NONNULL_BEGIN
@interface NSPointerArray : NSObject <NSFastEnumeration, NSCopying>
- (instancetype)initWithOptions:(NSPointerFunctionsOptions)options NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithPointerFunctions:(NSPointerFunctions *)functions NS_DESIGNATED_INITIALIZER;
+ (NSPointerArray *)pointerArrayWithPointerFunctions:(NSPointerFunctions *)functions;
@property(readonly, copy) NSPointerFunctions *pointerFunctions;
+ (NSPointerArray *)pointerArrayWithOptions:(NSPointerFunctionsOptions)options;
- (nullable void *)pointerAtIndex:(NSUInteger)index;
- (void)addPointer:(nullable void *)pointer;
- (void)removePointerAtIndex:(NSUInteger)index;
- (void)insertPointer:(nullable void *)item atIndex:(NSUInteger)index;
- (void)replacePointerAtIndex:(NSUInteger)index withPointer:(nullable void *)item;
- (void)compact;
@property NSUInteger count;
+ (NSPointerArray *)strongObjectsPointerArray;
+ (NSPointerArray *)weakObjectsPointerArray;
@property(readonly, copy) NSArray *allObjects;
@end
NS_ASSUME_NONNULL_END
#endif
