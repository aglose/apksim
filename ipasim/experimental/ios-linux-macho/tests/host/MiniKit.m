// The least a kit must define for the host to start: a root class, constant strings, blocks and protocols; and exceptions.
// tests/host.py uses it to test the runtime without Foundation.
// APX_NO_ARC
#include <Block.h>
#include <objc/objc-internal.h>
#include <objc/runtime.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
__attribute__((objc_root_class)) @interface NSObject { Class isa; } @end
@implementation NSObject
+ (void)load {}
+ (void)initialize {}
+ (id)alloc { return class_createInstance(self, 0); }
+ (id)new { return [[self alloc] init]; }
+ (Class)class { return self; }
+ (Class)superclass { return class_getSuperclass(self); }
+ (BOOL)respondsToSelector:(SEL)s { return class_respondsToSelector(object_getClass(self), s); }
+ (id)retain { return self; }
+ (oneway void)release {}
+ (id)autorelease { return self; }
- (id)init { return self; }
- (Class)class { return object_getClass(self); }
- (id)self { return self; }
- (id)retain { return _objc_rootRetain(self); }
- (oneway void)release { _objc_rootRelease(self); }
- (id)autorelease { return _objc_rootAutorelease(self); }
- (unsigned long)retainCount { return _objc_rootRetainCount(self); }
- (void)dealloc { _objc_rootDealloc(self); }
- (BOOL)isKindOfClass:(Class)c { for (Class k = object_getClass(self); k; k = class_getSuperclass(k)) if (k == c) return 1; return 0; }
- (BOOL)respondsToSelector:(SEL)s { return class_respondsToSelector(object_getClass(self), s); }
- (BOOL)isEqual:(id)o { return self == o; }
@end
@interface NSBlock : NSObject @end
@implementation NSBlock
- (id)retain { return _Block_copy(self); }
- (id)copy { return _Block_copy(self); }
- (oneway void)release { _Block_release(self); }
@end
@interface Protocol : NSObject @end
@implementation Protocol @end
@interface MiniString : NSObject { @public unsigned long flags; const char *s; unsigned long n; } @end
@implementation MiniString
- (id)retain { return self; }
- (oneway void)release {}
- (id)autorelease { return self; }
- (const char *)UTF8String { return s; }
- (unsigned long)length { return n; }
- (id)description { return self; }
@end
__attribute__((objc_exception)) @interface NSException : NSObject { id name, reason; } @end
@implementation NSException
+ (id)exceptionWithName:(id)n reason:(id)r { NSException *e = [[self new] autorelease]; e->name = n; e->reason = r; return e; }
- (id)name { return name; }
- (id)reason { return reason; }
@end
__asm__(".globl ___CFConstantStringClassReference\n.set ___CFConstantStringClassReference, _OBJC_CLASS_$_MiniString\n");
