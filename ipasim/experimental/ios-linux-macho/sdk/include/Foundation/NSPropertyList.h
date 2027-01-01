#ifndef APX_NSPROPERTYLIST_H
#define APX_NSPROPERTYLIST_H
#include <Foundation/NSObject.h>
@class NSData, NSString, NSError, NSInputStream, NSOutputStream;
NS_ASSUME_NONNULL_BEGIN
typedef NS_OPTIONS(NSUInteger, NSPropertyListMutabilityOptions) {
  NSPropertyListImmutable = 0,
  NSPropertyListMutableContainers = 1,
  NSPropertyListMutableContainersAndLeaves = 2
};
typedef NS_ENUM(NSUInteger, NSPropertyListFormat) {
  NSPropertyListOpenStepFormat = 1,
  NSPropertyListXMLFormat_v1_0 = 100,
  NSPropertyListBinaryFormat_v1_0 = 200
};
typedef NSPropertyListMutabilityOptions NSPropertyListReadOptions;
typedef NSUInteger NSPropertyListWriteOptions;
@interface NSPropertyListSerialization : NSObject
+ (BOOL)propertyList:(id)plist isValidForFormat:(NSPropertyListFormat)format;
+ (nullable NSData *)dataWithPropertyList:(id)plist
                                   format:(NSPropertyListFormat)format
                                  options:(NSPropertyListWriteOptions)opt
                                    error:(out NSError **)error;
+ (nullable id)propertyListWithData:(NSData *)data
                            options:(NSPropertyListReadOptions)opt
                             format:(nullable NSPropertyListFormat *)format
                              error:(out NSError **)error;
+ (NSInteger)writePropertyList:(id)plist
                      toStream:(NSOutputStream *)stream
                        format:(NSPropertyListFormat)format
                       options:(NSPropertyListWriteOptions)opt
                         error:(out NSError **)error;
+ (nullable id)propertyListWithStream:(NSInputStream *)stream
                              options:(NSPropertyListReadOptions)opt
                               format:(nullable NSPropertyListFormat *)format
                                error:(out NSError **)error;
+ (nullable NSData *)dataFromPropertyList:(id)plist
                                   format:(NSPropertyListFormat)format
                         errorDescription:(out __strong NSString *_Nullable *_Nullable)errorString;
+ (nullable id)propertyListFromData:(NSData *)data
                   mutabilityOption:(NSPropertyListMutabilityOptions)opt
                             format:(nullable NSPropertyListFormat *)format
                   errorDescription:(out __strong NSString *_Nullable *_Nullable)errorString;
@end
NS_ASSUME_NONNULL_END
#endif
