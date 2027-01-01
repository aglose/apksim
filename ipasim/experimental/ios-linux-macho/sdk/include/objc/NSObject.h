#ifndef APX_OBJC_NSOBJECT_H
#define APX_OBJC_NSOBJECT_H
#ifdef __OBJC__
#include <objc/objc.h>
#include <objc/NSObjCRuntime.h>
@class NSInvocation, NSMethodSignature, NSString, Protocol;
struct _NSZone;
// Without a word on nil, as Apple's: an app's own method may say either.
@protocol NSObject
- (BOOL)isEqual:(id)object;
@property(readonly) NSUInteger hash;
@property(readonly) Class superclass;
- (Class)class;
- (instancetype)self;
- (id)performSelector:(SEL)aSelector;
- (id)performSelector:(SEL)aSelector withObject:(id)object;
- (id)performSelector:(SEL)aSelector withObject:(id)object1 withObject:(id)object2;
- (BOOL)isProxy;
- (BOOL)isKindOfClass:(Class)aClass;
- (BOOL)isMemberOfClass:(Class)aClass;
- (BOOL)conformsToProtocol:(Protocol *)aProtocol;
- (BOOL)respondsToSelector:(SEL)aSelector;
- (instancetype)retain OBJC_ARC_UNAVAILABLE;
- (oneway void)release OBJC_ARC_UNAVAILABLE;
- (instancetype)autorelease OBJC_ARC_UNAVAILABLE;
- (NSUInteger)retainCount OBJC_ARC_UNAVAILABLE;
- (struct _NSZone *)zone OBJC_ARC_UNAVAILABLE;
@property(readonly, copy) NSString *description;
@optional
@property(readonly, copy) NSString *debugDescription;
@end

#pragma clang assume_nonnull begin
OBJC_ROOT_CLASS
@interface NSObject <NSObject> {
  Class isa;
}
+ (void)load;
+ (void)initialize;
- (instancetype)init OBJC_DESIGNATED_INITIALIZER;
+ (instancetype)new;
+ (instancetype)allocWithZone:(nullable struct _NSZone *)zone;
+ (instancetype)alloc;
- (void)dealloc;
- (void)finalize;
- (id)copy;
- (id)mutableCopy;
+ (id)copyWithZone:(nullable struct _NSZone *)zone OBJC_ARC_UNAVAILABLE;
+ (id)mutableCopyWithZone:(nullable struct _NSZone *)zone OBJC_ARC_UNAVAILABLE;
+ (BOOL)instancesRespondToSelector:(null_unspecified SEL)aSelector;
+ (BOOL)conformsToProtocol:(Protocol *)protocol;
- (null_unspecified IMP)methodForSelector:(null_unspecified SEL)aSelector;
+ (null_unspecified IMP)instanceMethodForSelector:(null_unspecified SEL)aSelector;
- (void)doesNotRecognizeSelector:(null_unspecified SEL)aSelector;
- (nullable id)forwardingTargetForSelector:(null_unspecified SEL)aSelector;
- (void)forwardInvocation:(NSInvocation *)anInvocation;
- (nullable NSMethodSignature *)methodSignatureForSelector:(SEL)aSelector;
+ (nullable NSMethodSignature *)instanceMethodSignatureForSelector:(SEL)aSelector;
+ (BOOL)isSubclassOfClass:(Class)aClass;
+ (BOOL)resolveClassMethod:(null_unspecified SEL)sel;
+ (BOOL)resolveInstanceMethod:(null_unspecified SEL)sel;
+ (NSUInteger)hash;
+ (nullable Class)superclass;
+ (Class)class;
+ (NSString *)description;
+ (NSString *)debugDescription;
- (BOOL)allowsWeakReference;
- (BOOL)retainWeakReference;
@end
#pragma clang assume_nonnull end
#endif
#endif
