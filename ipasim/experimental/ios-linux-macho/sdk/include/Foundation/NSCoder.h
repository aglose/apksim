#ifndef APX_NSCODER_H
#define APX_NSCODER_H
#include <Foundation/NSObject.h>
@class NSString, NSData, NSSet<ObjectType>, NSError, NSArray<ObjectType>, NSDictionary<KeyType, ObjectType>;
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, NSDecodingFailurePolicy) {
  NSDecodingFailurePolicyRaiseException,
  NSDecodingFailurePolicySetErrorAndReturn,
};
@interface NSCoder : NSObject
- (void)encodeValueOfObjCType:(const char *)type at:(const void *)addr;
- (void)encodeDataObject:(NSData *)data;
- (nullable NSData *)decodeDataObject;
- (void)decodeValueOfObjCType:(const char *)type at:(void *)data size:(NSUInteger)size;
- (NSInteger)versionForClassName:(NSString *)className;
@end
@interface NSCoder (NSExtendedCoder)
- (void)encodeObject:(nullable id)object;
- (void)encodeBycopyObject:(nullable id)object;
- (void)encodeRootObject:(id)rootObject;
- (void)encodeBytes:(nullable const void *)byteaddr length:(NSUInteger)length;
- (nullable void *)decodeBytesWithReturnedLength:(NSUInteger *)lengthp NS_RETURNS_INNER_POINTER;
- (void)encodeArrayOfObjCType:(const char *)type count:(NSUInteger)count at:(const void *)array;
- (void)decodeArrayOfObjCType:(const char *)itemType count:(NSUInteger)count at:(void *)array;
- (void)decodeValueOfObjCType:(const char *)type at:(void *)data;
- (void)encodePropertyList:(id)aPropertyList;
- (nullable id)decodePropertyList;
- (nullable id)decodeObject;
- (void)encodeConditionalObject:(nullable id)object;
@property(readonly) unsigned int systemVersion;
@property(readonly) BOOL allowsKeyedCoding;
- (void)encodeObject:(nullable id)object forKey:(NSString *)key;
- (void)encodeConditionalObject:(nullable id)object forKey:(NSString *)key;
- (void)encodeBool:(BOOL)value forKey:(NSString *)key;
- (void)encodeInt:(int)value forKey:(NSString *)key;
- (void)encodeInt32:(int32_t)value forKey:(NSString *)key;
- (void)encodeInt64:(int64_t)value forKey:(NSString *)key;
- (void)encodeFloat:(float)value forKey:(NSString *)key;
- (void)encodeDouble:(double)value forKey:(NSString *)key;
- (void)encodeInteger:(NSInteger)value forKey:(NSString *)key;
- (void)encodeBytes:(nullable const uint8_t *)bytes length:(NSUInteger)length forKey:(NSString *)key;
- (BOOL)containsValueForKey:(NSString *)key;
- (nullable id)decodeObjectForKey:(NSString *)key;
- (BOOL)decodeBoolForKey:(NSString *)key;
- (int)decodeIntForKey:(NSString *)key;
- (int32_t)decodeInt32ForKey:(NSString *)key;
- (int64_t)decodeInt64ForKey:(NSString *)key;
- (float)decodeFloatForKey:(NSString *)key;
- (double)decodeDoubleForKey:(NSString *)key;
- (NSInteger)decodeIntegerForKey:(NSString *)key;
- (nullable const uint8_t *)decodeBytesForKey:(NSString *)key
                               returnedLength:(nullable NSUInteger *)lengthp NS_RETURNS_INNER_POINTER;
@property(readonly) BOOL requiresSecureCoding;
- (nullable id)decodeObjectOfClass:(Class)aClass forKey:(NSString *)key;
- (nullable id)decodeObjectOfClasses:(nullable NSSet<Class> *)classes forKey:(NSString *)key;
- (nullable NSArray *)decodeArrayOfObjectsOfClass:(Class)cls forKey:(NSString *)key;
- (nullable NSArray *)decodeArrayOfObjectsOfClasses:(NSSet<Class> *)classes forKey:(NSString *)key;
- (nullable NSDictionary *)decodeDictionaryWithKeysOfClass:(Class)keyCls
                                            objectsOfClass:(Class)objectCls
                                                    forKey:(NSString *)key;
- (nullable NSDictionary *)decodeDictionaryWithKeysOfClasses:(NSSet<Class> *)keyClasses
                                           objectsOfClasses:(NSSet<Class> *)objectClasses
                                                     forKey:(NSString *)key;
- (nullable id)decodeTopLevelObjectAndReturnError:(NSError **)error NS_SWIFT_UNAVAILABLE("Use 'decodeTopLevelObject() throws' instead");
- (nullable id)decodeTopLevelObjectForKey:(NSString *)key error:(NSError **)error NS_SWIFT_UNAVAILABLE("Use 'decodeTopLevelObject(forKey:) throws' instead");
- (nullable id)decodeTopLevelObjectOfClass:(Class)aClass forKey:(NSString *)key error:(NSError **)error NS_SWIFT_UNAVAILABLE("Use 'decodeTopLevelObject(of:forKey:) throws' instead");
- (nullable id)decodeTopLevelObjectOfClasses:(nullable NSSet<Class> *)classes
                                      forKey:(NSString *)key
                                       error:(NSError **)error NS_SWIFT_UNAVAILABLE("Use 'decodeTopLevelObject(of:forKey:) throws' instead");
- (nullable id)decodePropertyListForKey:(NSString *)key;
@property(nullable, readonly, copy) NSSet<Class> *allowedClasses;
- (void)failWithError:(NSError *)error;
@property(readonly) NSDecodingFailurePolicy decodingFailurePolicy;
@property(nullable, readonly, copy) NSError *error;
@end
NS_ASSUME_NONNULL_END
#endif
