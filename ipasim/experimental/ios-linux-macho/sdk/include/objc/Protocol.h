#ifndef APX_OBJC_PROTOCOL_H
#define APX_OBJC_PROTOCOL_H
#ifdef __OBJC__
#include <objc/NSObject.h>
@interface Protocol : NSObject
- (BOOL)isEqual:(nullable id)other;
@end
#else
#include <objc/runtime.h>  // has the type for C
#endif
#endif
