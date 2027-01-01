#ifndef APX_NSITEMPROVIDER_H
#define APX_NSITEMPROVIDER_H
#include <Foundation/NSArray.h>
#include <Foundation/NSData.h>
#include <Foundation/NSDictionary.h>
#include <Foundation/NSError.h>
#include <Foundation/NSProgress.h>
#include <Foundation/NSURL.h>
NS_ASSUME_NONNULL_BEGIN
@protocol NSItemProviderWriting <NSObject>
@property (class, nonatomic, readonly, copy) NSArray<NSString *> *writableTypeIdentifiersForItemProvider;
- (nullable NSProgress *)loadDataWithTypeIdentifier:(NSString *)typeIdentifier
                   forItemProviderCompletionHandler:(void (^)(NSData *_Nullable data, NSError *_Nullable error))completionHandler;
@end
@protocol NSItemProviderReading <NSObject>
@property (class, nonatomic, readonly, copy) NSArray<NSString *> *readableTypeIdentifiersForItemProvider;
+ (nullable instancetype)objectWithItemProviderData:(NSData *)data
                                     typeIdentifier:(NSString *)typeIdentifier
                                              error:(NSError **)outError;
@end
FOUNDATION_EXPORT NSString *const NSItemProviderErrorDomain;
typedef NS_ENUM(NSInteger, NSItemProviderErrorCode) {
  NSItemProviderUnknownError = -1,
  NSItemProviderItemUnavailableError = -1000,
  NSItemProviderUnexpectedValueClassError = -1100,
  NSItemProviderUnavailableCoercionError = -1200,
};
@interface NSString (NSItemProvider) <NSItemProviderReading, NSItemProviderWriting>
@end
@interface NSURL (NSItemProvider) <NSItemProviderReading, NSItemProviderWriting>
@end
typedef NS_ENUM(NSInteger, NSItemProviderRepresentationVisibility) {
  NSItemProviderRepresentationVisibilityAll = 0,
  NSItemProviderRepresentationVisibilityTeam = 1,
  NSItemProviderRepresentationVisibilityOwnProcess = 3,
};
typedef NS_OPTIONS(NSInteger, NSItemProviderFileOptions) { NSItemProviderFileOptionOpenInPlace = 1 };
typedef void (^NSItemProviderCompletionHandler)(__kindof id<NSSecureCoding> _Nullable item, NSError *_Null_unspecified error);
typedef void (^NSItemProviderLoadHandler)(NSItemProviderCompletionHandler _Null_unspecified completionHandler, Class _Null_unspecified expectedValueClass,
                                          NSDictionary *_Null_unspecified options);
// Hands out one object, or what is registered by type: strings, URLs and images can be loaded from it.
@interface NSItemProvider : NSObject <NSCopying>
- (instancetype)init;
- (instancetype)initWithObject:(id<NSItemProviderWriting>)object;
- (instancetype)initWithItem:(nullable id<NSSecureCoding>)item typeIdentifier:(nullable NSString *)typeIdentifier;
- (nullable instancetype)initWithContentsOfURL:(null_unspecified NSURL *)fileURL;
@property (copy, readonly) NSArray<NSString *> *registeredTypeIdentifiers;
@property (atomic, copy, nullable) NSString *suggestedName;
// The visibility is kept to by what other apps would load, and there are none here.
- (void)registerObject:(id<NSItemProviderWriting>)object visibility:(NSItemProviderRepresentationVisibility)visibility;
- (void)registerObjectOfClass:(Class<NSItemProviderWriting>)aClass
                   visibility:(NSItemProviderRepresentationVisibility)visibility
                  loadHandler:(NSProgress *_Nullable (^)(void (^completionHandler)(__kindof id<NSItemProviderWriting> _Nullable object, NSError *_Nullable error)))loadHandler;
- (void)registerDataRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                         visibility:(NSItemProviderRepresentationVisibility)visibility
                                        loadHandler:(NSProgress *_Nullable (^)(void (^completionHandler)(NSData *_Nullable data, NSError *_Nullable error)))loadHandler;
- (void)registerFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                        fileOptions:(NSItemProviderFileOptions)fileOptions
                                         visibility:(NSItemProviderRepresentationVisibility)visibility
                                        loadHandler:(NSProgress *_Nullable (^)(void (^completionHandler)(NSURL *_Nullable url, BOOL coordinated, NSError *_Nullable error)))loadHandler;
- (void)registerItemForTypeIdentifier:(NSString *)typeIdentifier loadHandler:(NSItemProviderLoadHandler)loadHandler;
- (NSArray<NSString *> *)registeredTypeIdentifiersWithFileOptions:(NSItemProviderFileOptions)fileOptions;
- (BOOL)hasRepresentationConformingToTypeIdentifier:(NSString *)typeIdentifier fileOptions:(NSItemProviderFileOptions)fileOptions;
- (BOOL)hasItemConformingToTypeIdentifier:(NSString *)typeIdentifier;
- (BOOL)canLoadObjectOfClass:(Class<NSItemProviderReading>)aClass;
- (NSProgress *)loadObjectOfClass:(Class<NSItemProviderReading>)aClass
                completionHandler:(void (^)(__kindof id<NSItemProviderReading> _Nullable object, NSError *_Nullable error))completionHandler;
- (NSProgress *)loadDataRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                               completionHandler:(void (^)(NSData *_Nullable data, NSError *_Nullable error))completionHandler;
// The file is gone once the handler has returned.
- (NSProgress *)loadFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                      completionHandler:(void (^)(NSURL *_Nullable url, NSError *_Nullable error))completionHandler;
- (NSProgress *)loadInPlaceFileRepresentationForTypeIdentifier:(NSString *)typeIdentifier
                                             completionHandler:(void (^)(NSURL *_Nullable url, BOOL isInPlace, NSError *_Nullable error))completionHandler;
- (void)loadItemForTypeIdentifier:(NSString *)typeIdentifier
                          options:(nullable NSDictionary *)options
                completionHandler:(nullable void (^)(id _Nullable item, NSError *_Null_unspecified error))completionHandler;
@end
NS_ASSUME_NONNULL_END
#endif
