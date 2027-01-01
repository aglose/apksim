#ifndef APX_NSMETHODSIGNATURE_H
#define APX_NSMETHODSIGNATURE_H
#include <Foundation/NSObject.h>
NS_ASSUME_NONNULL_BEGIN
@interface NSMethodSignature : NSObject
+ (nullable NSMethodSignature *)signatureWithObjCTypes:(const char *)types;
@property(readonly) NSUInteger numberOfArguments;
- (const char *)getArgumentTypeAtIndex:(NSUInteger)idx NS_RETURNS_INNER_POINTER;
@property(readonly) NSUInteger frameLength;
- (BOOL)isOneway;
@property(readonly) const char *methodReturnType NS_RETURNS_INNER_POINTER;
@property(readonly) NSUInteger methodReturnLength;
@end
NS_ASSUME_NONNULL_END
#endif
