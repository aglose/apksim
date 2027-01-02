// Between key-value coding and key-value observing.
#ifndef APX_KVO_PRIVATE_H
#define APX_KVO_PRIVATE_H
#import "Foundation_Private.h"
#include <objc/runtime.h>
FOUNDATION_EXPORT BOOL APXIsObserved(id _Nullable object);
@interface NSOrderedSet (APXKeyValueCoding)
// Takes these for its order and its members; they have to agree with each other.
- (void)_apxKeepOrder:(NSMutableArray *_Nonnull)order members:(NSMutableSet *_Nonnull)members;
@end
#endif
