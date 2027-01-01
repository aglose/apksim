#ifndef APX_JSVALUE_H
#define APX_JSVALUE_H
#include <JavaScriptCore/JavaScript.h>
#if defined(__OBJC__) && JSC_OBJC_API_ENABLED
#import <CoreGraphics/CoreGraphics.h>
@class JSContext;
typedef id JSValueProperty;
JS_EXPORT @interface JSValue : NSObject
@property (readonly, strong) JSContext *_Null_unspecified context;
+ (null_unspecified JSValue *)valueWithObject:(null_unspecified id)value inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithBool:(BOOL)value inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithDouble:(double)value inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithInt32:(int32_t)value inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithUInt32:(uint32_t)value inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithNewObjectInContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithNewArrayInContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithNewRegularExpressionFromPattern:(null_unspecified NSString *)pattern flags:(null_unspecified NSString *)flags inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithNewErrorFromMessage:(null_unspecified NSString *)message inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithNewPromiseInContext:(null_unspecified JSContext *)context fromExecutor:(void (^ _Null_unspecified)(JSValue *_Null_unspecified resolve, JSValue *_Null_unspecified reject))callback;
+ (null_unspecified JSValue *)valueWithNewPromiseResolvedWithResult:(null_unspecified id)result inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithNewPromiseRejectedWithReason:(null_unspecified id)reason inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithNewSymbolFromDescription:(null_unspecified NSString *)description inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithNullInContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithUndefinedInContext:(null_unspecified JSContext *)context;
+ (nullable JSValue *)valueWithNewBigIntFromString:(nonnull NSString *)string inContext:(nonnull JSContext *)context;
+ (nullable JSValue *)valueWithNewBigIntFromInt64:(int64_t)int64 inContext:(nonnull JSContext *)context;
+ (nullable JSValue *)valueWithNewBigIntFromUInt64:(uint64_t)uint64 inContext:(nonnull JSContext *)context;
+ (nullable JSValue *)valueWithNewBigIntFromDouble:(double)value inContext:(nonnull JSContext *)context;
- (null_unspecified id)toObject;
- (null_unspecified id)toObjectOfClass:(null_unspecified Class)expectedClass;
- (BOOL)toBool;
- (double)toDouble;
- (int32_t)toInt32;
- (uint32_t)toUInt32;
- (int64_t)toInt64;
- (uint64_t)toUInt64;
- (null_unspecified NSNumber *)toNumber;
- (null_unspecified NSString *)toString;
- (null_unspecified NSDate *)toDate;
- (null_unspecified NSArray *)toArray;
- (null_unspecified NSDictionary *)toDictionary;
@property (readonly) BOOL isUndefined, isNull, isBoolean, isNumber, isString, isObject, isArray, isDate, isSymbol, isBigInt;
- (BOOL)isInstanceOf:(null_unspecified id)value;
- (BOOL)isEqualToObject:(null_unspecified id)value;
- (BOOL)isEqualWithTypeCoercionToObject:(null_unspecified id)value;
- (JSRelationCondition)compareJSValue:(nonnull JSValue *)other;
- (JSRelationCondition)compareInt64:(int64_t)other;
- (JSRelationCondition)compareUInt64:(uint64_t)other;
- (JSRelationCondition)compareDouble:(double)other;
- (null_unspecified JSValue *)callWithArguments:(null_unspecified NSArray *)arguments;
- (null_unspecified JSValue *)constructWithArguments:(null_unspecified NSArray *)arguments;
- (null_unspecified JSValue *)invokeMethod:(null_unspecified NSString *)method withArguments:(null_unspecified NSArray *)arguments;
@end
@interface JSValue (StructSupport)
+ (null_unspecified JSValue *)valueWithPoint:(CGPoint)point inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithRange:(NSRange)range inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithRect:(CGRect)rect inContext:(null_unspecified JSContext *)context;
+ (null_unspecified JSValue *)valueWithSize:(CGSize)size inContext:(null_unspecified JSContext *)context;
- (CGPoint)toPoint;
- (NSRange)toRange;
- (CGRect)toRect;
- (CGSize)toSize;
@end
@interface JSValue (PropertyAccess)
- (null_unspecified JSValue *)valueForProperty:(null_unspecified JSValueProperty)property;
- (void)setValue:(null_unspecified id)value forProperty:(null_unspecified JSValueProperty)property;
- (BOOL)deleteProperty:(null_unspecified JSValueProperty)property;
- (BOOL)hasProperty:(null_unspecified JSValueProperty)property;
- (void)defineProperty:(null_unspecified JSValueProperty)property descriptor:(null_unspecified id)descriptor;
- (null_unspecified JSValue *)valueAtIndex:(NSUInteger)index;
- (void)setValue:(null_unspecified id)value atIndex:(NSUInteger)index;
@end
@interface JSValue (SubscriptSupport)
- (null_unspecified JSValue *)objectForKeyedSubscript:(null_unspecified id)key;
- (null_unspecified JSValue *)objectAtIndexedSubscript:(NSUInteger)index;
- (void)setObject:(null_unspecified id)object forKeyedSubscript:(null_unspecified id)key;
- (void)setObject:(null_unspecified id)object atIndexedSubscript:(NSUInteger)index;
@end
@interface JSValue (JSValueRefSupport)
+ (null_unspecified JSValue *)valueWithJSValueRef:(null_unspecified JSValueRef)value inContext:(null_unspecified JSContext *)context;
@property (readonly) JSValueRef _Null_unspecified JSValueRef;
@end
JS_EXPORT NSString *const _Null_unspecified JSPropertyDescriptorWritableKey;
JS_EXPORT NSString *const _Null_unspecified JSPropertyDescriptorEnumerableKey;
JS_EXPORT NSString *const _Null_unspecified JSPropertyDescriptorConfigurableKey;
JS_EXPORT NSString *const _Null_unspecified JSPropertyDescriptorValueKey;
JS_EXPORT NSString *const _Null_unspecified JSPropertyDescriptorGetKey;
JS_EXPORT NSString *const _Null_unspecified JSPropertyDescriptorSetKey;
#endif
#endif
