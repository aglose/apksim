#ifndef APX_FOUNDATION_NSOBJECT_H
#define APX_FOUNDATION_NSOBJECT_H
#include <Foundation/NSZone.h>
#include <objc/NSObject.h>
@class NSInvocation, NSMethodSignature, NSCoder, NSString, NSEnumerator, NSArray, NSDictionary, Protocol;
NS_ASSUME_NONNULL_BEGIN
@protocol NSCopying
- (id)copyWithZone:(nullable NSZone *)zone;
@end
@protocol NSMutableCopying
- (id)mutableCopyWithZone:(nullable NSZone *)zone;
@end
@protocol NSCoding
- (void)encodeWithCoder:(NSCoder *)coder;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@end
@protocol NSSecureCoding <NSCoding>
@required
@property(class, readonly) BOOL supportsSecureCoding;
@end
@protocol NSDiscardableContent
- (BOOL)beginContentAccess;
- (void)endContentAccess;
- (void)discardContentIfPossible;
- (BOOL)isContentDiscarded;
@end

@interface NSObject (NSCoderMethods)
@property(class, readonly) NSInteger version;
+ (void)setVersion:(NSInteger)aVersion;
@property(readonly) Class classForCoder;
- (nullable id)replacementObjectForCoder:(NSCoder *)coder;
- (nullable id)awakeAfterUsingCoder:(NSCoder *)coder;
@end

@interface NSObject (NSDiscardableContentProxy)
@property(readonly, retain) id autoContentAccessingProxy;
@end

// Values passed between ARC and Core Foundation. All CF types of this runtime are Objective-C objects.
#if __has_feature(objc_arc)
NS_INLINE CF_RETURNS_RETAINED CFTypeRef _Nullable CFBridgingRetain(id _Nullable X) {
  return (__bridge_retained CFTypeRef)X;
}
NS_INLINE id _Nullable CFBridgingRelease(CFTypeRef CF_CONSUMED _Nullable X) { return (__bridge_transfer id)X; }
#else
NS_INLINE CF_RETURNS_RETAINED CFTypeRef _Nullable CFBridgingRetain(id _Nullable X) {
  return X ? CFRetain((CFTypeRef)X) : NULL;
}
NS_INLINE id _Nullable CFBridgingRelease(CFTypeRef CF_CONSUMED _Nullable X) { return [(id)X autorelease]; }
#endif
NS_ASSUME_NONNULL_END
#endif
