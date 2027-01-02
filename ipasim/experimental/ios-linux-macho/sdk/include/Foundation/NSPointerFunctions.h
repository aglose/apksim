#ifndef APX_NSPOINTERFUNCTIONS_H
#define APX_NSPOINTERFUNCTIONS_H
#include <Foundation/NSObject.h>
typedef NS_OPTIONS(NSUInteger, NSPointerFunctionsOptions) {
  NSPointerFunctionsStrongMemory = (0UL << 0),
  NSPointerFunctionsOpaqueMemory = (2UL << 0),
  NSPointerFunctionsMallocMemory = (3UL << 0),
  NSPointerFunctionsMachVirtualMemory = (4UL << 0),
  NSPointerFunctionsWeakMemory = (5UL << 0),
  NSPointerFunctionsObjectPersonality = (0UL << 8),
  NSPointerFunctionsOpaquePersonality = (1UL << 8),
  NSPointerFunctionsObjectPointerPersonality = (2UL << 8),
  NSPointerFunctionsCStringPersonality = (3UL << 8),
  NSPointerFunctionsStructPersonality = (4UL << 8),
  NSPointerFunctionsIntegerPersonality = (5UL << 8),
  NSPointerFunctionsCopyIn = (1UL << 16),
};
// How a collection holds, compares and describes the pointers in it. NSMapTable and the others take their options from one.
@interface NSPointerFunctions : NSObject <NSCopying>
- (instancetype)initWithOptions:(NSPointerFunctionsOptions)options;
+ (NSPointerFunctions *)pointerFunctionsWithOptions:(NSPointerFunctionsOptions)options;
@property(nullable) NSUInteger (*hashFunction)(const void *_Nonnull item, NSUInteger (*_Nullable size)(const void *_Nonnull item));
@property(nullable) BOOL (*isEqualFunction)(const void *_Nonnull item1, const void *_Nonnull item2, NSUInteger (*_Nullable size)(const void *_Nonnull item));
@property(nullable) NSUInteger (*sizeFunction)(const void *_Nonnull item);
@property(nullable) NSString *_Nullable (*descriptionFunction)(const void *_Nonnull item);
@property(nullable) void (*relinquishFunction)(const void *_Nonnull item, NSUInteger (*_Nullable size)(const void *_Nonnull item));
@property(nullable) void *_Nonnull (*acquireFunction)(const void *_Nonnull src, NSUInteger (*_Nullable size)(const void *_Nonnull item), BOOL shouldCopy);
@property BOOL usesStrongWriteBarrier;
@property BOOL usesWeakReadAndWriteBarriers;
@end
#endif
