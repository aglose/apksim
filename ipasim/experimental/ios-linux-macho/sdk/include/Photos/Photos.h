#ifndef APX_PHOTOS_H
#define APX_PHOTOS_H
#import <AVFoundation/AVFoundation.h>
#import <CoreLocation/CoreLocation.h>
#import <ImageIO/ImageIO.h>
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
// The permission is asked for as on a phone. The library is the app's own: it has the pictures and videos that the app put
// there, in its container. There are no Live Photos (the video of one is only kept) and nothing from a network.
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const PHPhotosErrorDomain;
typedef NS_ERROR_ENUM(PHPhotosErrorDomain, PHPhotosError) {
  PHPhotosErrorInternalError = -1,
  PHPhotosErrorUserCancelled = 3072,
  PHPhotosErrorLibraryVolumeOffline = 3114,
  PHPhotosErrorChangeNotSupported = 3300,
  PHPhotosErrorInvalidResource,  // UNDOCUMENTED: its number
  PHPhotosErrorAccessRestricted = 3310,
  PHPhotosErrorAccessUserDenied = 3311,
};
typedef NS_ENUM(NSInteger, PHAuthorizationStatus) {
  PHAuthorizationStatusNotDetermined = 0,
  PHAuthorizationStatusRestricted,
  PHAuthorizationStatusDenied,
  PHAuthorizationStatusAuthorized,
  PHAuthorizationStatusLimited,
};
typedef NS_ENUM(NSInteger, PHAccessLevel) { PHAccessLevelAddOnly = 1, PHAccessLevelReadWrite = 2 };
typedef NS_ENUM(NSInteger, PHAssetMediaType) {
  PHAssetMediaTypeUnknown = 0,
  PHAssetMediaTypeImage = 1,
  PHAssetMediaTypeVideo = 2,
  PHAssetMediaTypeAudio = 3,
};
typedef NS_OPTIONS(NSUInteger, PHAssetMediaSubtype) {
  PHAssetMediaSubtypeNone = 0,
  PHAssetMediaSubtypePhotoPanorama = 1 << 0,
  PHAssetMediaSubtypePhotoHDR = 1 << 1,
  PHAssetMediaSubtypePhotoScreenshot = 1 << 2,
  PHAssetMediaSubtypePhotoLive = 1 << 3,
};
typedef NS_ENUM(NSInteger, PHAssetEditOperation) {
  PHAssetEditOperationDelete = 1, PHAssetEditOperationContent, PHAssetEditOperationProperties,
};
typedef NS_ENUM(NSInteger, PHCollectionEditOperation) {
  PHCollectionEditOperationDeleteContent = 1, PHCollectionEditOperationRemoveContent, PHCollectionEditOperationAddContent,
  PHCollectionEditOperationCreateContent, PHCollectionEditOperationRearrangeContent, PHCollectionEditOperationDelete,
  PHCollectionEditOperationRename,
};
typedef NS_ENUM(NSInteger, PHAssetResourceType) {
  PHAssetResourceTypePhoto = 1, PHAssetResourceTypeVideo, PHAssetResourceTypeAudio, PHAssetResourceTypeAlternatePhoto,
  PHAssetResourceTypeFullSizePhoto, PHAssetResourceTypeFullSizeVideo, PHAssetResourceTypeAdjustmentData,
  PHAssetResourceTypeAdjustmentBasePhoto, PHAssetResourceTypePairedVideo, PHAssetResourceTypeFullSizePairedVideo,
  PHAssetResourceTypeAdjustmentBasePairedVideo, PHAssetResourceTypeAdjustmentBaseVideo,
};
typedef NS_ENUM(NSInteger, PHAssetCollectionType) {
  PHAssetCollectionTypeAlbum = 1,
  PHAssetCollectionTypeSmartAlbum = 2
};
typedef NS_ENUM(NSInteger, PHAssetCollectionSubtype) {
  PHAssetCollectionSubtypeAlbumRegular = 2,
  PHAssetCollectionSubtypeSmartAlbumGeneric = 200,
  PHAssetCollectionSubtypeSmartAlbumVideos = 202,
  PHAssetCollectionSubtypeSmartAlbumFavorites = 203,
  PHAssetCollectionSubtypeSmartAlbumRecentlyAdded = 206,
  PHAssetCollectionSubtypeSmartAlbumUserLibrary = 209,
  PHAssetCollectionSubtypeAny = NSIntegerMax,
};
typedef NS_ENUM(NSInteger, PHImageContentMode) {
  PHImageContentModeAspectFit = 0,
  PHImageContentModeAspectFill = 1,
  PHImageContentModeDefault = PHImageContentModeAspectFit,
};
typedef NS_ENUM(NSInteger, PHImageRequestOptionsDeliveryMode) {
  PHImageRequestOptionsDeliveryModeOpportunistic = 0,
  PHImageRequestOptionsDeliveryModeHighQualityFormat = 1,
  PHImageRequestOptionsDeliveryModeFastFormat = 2,
};
typedef NS_ENUM(NSInteger, PHImageRequestOptionsResizeMode) {
  PHImageRequestOptionsResizeModeNone = 0,
  PHImageRequestOptionsResizeModeFast,
  PHImageRequestOptionsResizeModeExact,
};
@interface PHObject : NSObject <NSCopying>
@property (nonatomic, copy, readonly) NSString *localIdentifier;
@end
@interface PHFetchOptions : NSObject <NSCopying>
@property (nonatomic, nullable) NSPredicate *predicate;
@property (nonatomic, nullable) NSArray<NSSortDescriptor *> *sortDescriptors;
@property (nonatomic) BOOL includeHiddenAssets;
@property (nonatomic) NSUInteger fetchLimit;
@end
@interface PHFetchResult<__covariant ObjectType> : NSObject <NSCopying, NSFastEnumeration>
@property (readonly) NSUInteger count;
- (ObjectType)objectAtIndex:(NSUInteger)index;
- (ObjectType)objectAtIndexedSubscript:(NSUInteger)idx;
- (BOOL)containsObject:(ObjectType)anObject;
- (NSUInteger)indexOfObject:(ObjectType)anObject;
@property (nonatomic, readonly, nullable) ObjectType firstObject;
@property (nonatomic, readonly, nullable) ObjectType lastObject;
- (NSArray<ObjectType> *)objectsAtIndexes:(NSIndexSet *)indexes;
- (void)enumerateObjectsUsingBlock:(void (^)(ObjectType obj, NSUInteger idx, BOOL *stop))block;
- (NSUInteger)countOfAssetsWithMediaType:(PHAssetMediaType)mediaType;
@end
typedef NS_ENUM(NSInteger, PHAssetPlaybackStyle) {
  PHAssetPlaybackStyleUnsupported, PHAssetPlaybackStyleImage, PHAssetPlaybackStyleImageAnimated, PHAssetPlaybackStyleLivePhoto,
  PHAssetPlaybackStyleVideo, PHAssetPlaybackStyleVideoLooping
};
@interface PHAsset : PHObject
@property (nonatomic, readonly) PHAssetPlaybackStyle playbackStyle;
@property (nonatomic, readonly) PHAssetMediaType mediaType;
@property (nonatomic, readonly) PHAssetMediaSubtype mediaSubtypes;
@property (nonatomic, readonly) NSUInteger pixelWidth, pixelHeight;
@property (nonatomic, readonly, nullable) NSDate *creationDate, *modificationDate;
@property (nonatomic, readonly, nullable) CLLocation *location;
@property (nonatomic, readonly) NSTimeInterval duration;
@property (nonatomic, readonly, getter=isFavorite) BOOL favorite;
@property (nonatomic, readonly, getter=isHidden) BOOL hidden;
- (BOOL)canPerformEditOperation:(PHAssetEditOperation)editOperation;
+ (PHFetchResult<PHAsset *> *)fetchAssetsWithOptions:(nullable PHFetchOptions *)options;
+ (PHFetchResult<PHAsset *> *)fetchAssetsWithMediaType:(PHAssetMediaType)mediaType
                                               options:(nullable PHFetchOptions *)options;
+ (PHFetchResult<PHAsset *> *)fetchAssetsWithLocalIdentifiers:(NSArray<NSString *> *)identifiers
                                                       options:(nullable PHFetchOptions *)options;
@end
@interface PHCollection : PHObject
@property (nonatomic, readonly) BOOL canContainAssets, canContainCollections;
+ (PHFetchResult<PHCollection *> *)fetchTopLevelUserCollectionsWithOptions:(nullable PHFetchOptions *)options;
@property (nonatomic, readonly, nullable) NSString *localizedTitle;
@end
@interface PHAssetCollection : PHCollection
@property (nonatomic, readonly) PHAssetCollectionType assetCollectionType;
@property (nonatomic, readonly) PHAssetCollectionSubtype assetCollectionSubtype;
- (BOOL)canPerformEditOperation:(PHCollectionEditOperation)anOperation;
+ (PHFetchResult<PHAssetCollection *> *)fetchAssetCollectionsWithLocalIdentifiers:(NSArray<NSString *> *)identifiers
                                                                           options:(nullable PHFetchOptions *)options;
+ (PHFetchResult<PHAssetCollection *> *)fetchAssetCollectionsContainingAsset:(PHAsset *)asset
                                                                    withType:(PHAssetCollectionType)type
                                                                     options:(nullable PHFetchOptions *)options;
@property (nonatomic, readonly) NSUInteger estimatedAssetCount;
+ (PHFetchResult<PHAssetCollection *> *)fetchAssetCollectionsWithType:(PHAssetCollectionType)type
                                                              subtype:(PHAssetCollectionSubtype)subtype
                                                              options:(nullable PHFetchOptions *)options;
@end
@interface PHAsset (Collections)
+ (PHFetchResult<PHAsset *> *)fetchAssetsInAssetCollection:(PHAssetCollection *)collection
                                                   options:(nullable PHFetchOptions *)options;
@end
@interface PHObjectPlaceholder : PHObject
@end
// ---- Editing a picture or a video ----
@interface PHAdjustmentData : NSObject
- (instancetype)initWithFormatIdentifier:(NSString *)formatIdentifier formatVersion:(NSString *)formatVersion data:(NSData *)data;
@property (copy, readonly) NSString *formatIdentifier, *formatVersion;
@property (strong, readonly) NSData *data;
@end
@interface PHContentEditingInput : NSObject
@property (nonatomic, readonly) PHAssetPlaybackStyle playbackStyle;
@property (readonly) PHAssetMediaType mediaType;
@property (readonly) PHAssetMediaSubtype mediaSubtypes;
@property (copy, readonly, nullable) NSDate *creationDate;
@property (copy, readonly, nullable) CLLocation *location;
@property (copy, readonly, nullable) NSString *uniformTypeIdentifier;
@property (copy, readonly, nullable) UTType *contentType;
@property (strong, readonly, nullable) PHAdjustmentData *adjustmentData;
@property (strong, readonly, nullable) UIImage *displaySizeImage;
@property (copy, readonly, nullable) NSURL *fullSizeImageURL;
@property (readonly) int fullSizeImageOrientation;
@property (strong, readonly, nullable) AVAsset *avAsset, *audiovisualAsset;
@end
@interface PHContentEditingOutput : NSObject
- (instancetype)initWithContentEditingInput:(PHContentEditingInput *)contentEditingInput;
- (instancetype)initWithPlaceholderForCreatedAsset:(PHObjectPlaceholder *)placeholderForCreatedAsset;
@property (strong, nullable) PHAdjustmentData *adjustmentData;
@property (copy, readonly) NSURL *renderedContentURL;
@property (copy, readonly, nullable) UTType *defaultRenderedContentType;
@property (copy, readonly) NSArray<UTType *> *supportedRenderedContentTypes;
- (nullable NSURL *)renderedContentURLForType:(UTType *)type error:(NSError *_Nullable *_Nullable)error;
@end
@interface PHContentEditingInputRequestOptions : NSObject
@property (nonatomic, copy) BOOL (^canHandleAdjustmentData)(PHAdjustmentData *adjustmentData);
@property (nonatomic, getter=isNetworkAccessAllowed) BOOL networkAccessAllowed;
@property (nonatomic, copy, nullable) void (^progressHandler)(double progress, BOOL *stop);
@property (nonatomic) BOOL skipsDisplaySizeImage;
@end
typedef NSUInteger PHContentEditingInputRequestID;
@interface PHAsset (Editing)
@property (nonatomic, readonly) BOOL hasAdjustments;
@property (nonatomic, readonly, nullable) NSString *adjustmentFormatIdentifier;
@property (nonatomic, readonly, nullable) NSDate *adjustmentTimestamp;
- (PHContentEditingInputRequestID)requestContentEditingInputWithOptions:(nullable PHContentEditingInputRequestOptions *)options
                                                       completionHandler:(void (^)(PHContentEditingInput *_Nullable contentEditingInput, NSDictionary *info))completionHandler;
- (void)cancelContentEditingInputRequest:(PHContentEditingInputRequestID)requestID;
@end
// Only inside of a block of -[PHPhotoLibrary performChanges:completionHandler:].
@interface PHChangeRequest : NSObject
@end
@interface PHAssetChangeRequest : PHChangeRequest
+ (instancetype)changeRequestForAsset:(PHAsset *)asset;
@property (nonatomic, strong, nullable) NSDate *creationDate;
@property (nonatomic, strong, nullable) CLLocation *location;
@property (nonatomic, assign, getter=isFavorite) BOOL favorite;
@property (nonatomic, assign, getter=isHidden) BOOL hidden;
+ (instancetype)creationRequestForAssetFromImage:(UIImage *)image;
+ (nullable instancetype)creationRequestForAssetFromImageAtFileURL:(NSURL *)fileURL;
+ (nullable instancetype)creationRequestForAssetFromVideoAtFileURL:(NSURL *)fileURL;
+ (void)deleteAssets:(id<NSFastEnumeration>)assets;
@property (nonatomic, readonly, nullable) PHObjectPlaceholder *placeholderForCreatedAsset;
@property (nonatomic, strong, nullable) PHContentEditingOutput *contentEditingOutput;
- (void)revertAssetContentToOriginal;
@end
@interface PHAssetResourceCreationOptions : NSObject <NSCopying>
@property (nonatomic, copy, nullable) NSString *originalFilename;
@property (nonatomic, copy, nullable) NSString *uniformTypeIdentifier;
@property (nonatomic, assign) BOOL shouldMoveFile;
@end
// Of a photo or a video, with what belongs to it: another form of it, the video of a Live Photo, or its edited version with the adjustment data.
@interface PHAssetCreationRequest : PHAssetChangeRequest
+ (instancetype)creationRequestForAsset;
+ (BOOL)supportsAssetResourceTypes:(NSArray<NSNumber *> *)types;
- (void)addResourceWithType:(PHAssetResourceType)type fileURL:(NSURL *)fileURL
                    options:(nullable PHAssetResourceCreationOptions *)options;
- (void)addResourceWithType:(PHAssetResourceType)type data:(NSData *)data
                    options:(nullable PHAssetResourceCreationOptions *)options;
@end
@interface PHAssetCollectionChangeRequest : PHChangeRequest
+ (instancetype)creationRequestForAssetCollectionWithTitle:(NSString *)title;
@property (nonatomic, strong, readonly) PHObjectPlaceholder *placeholderForCreatedAssetCollection;
+ (void)deleteAssetCollections:(id<NSFastEnumeration>)assetCollections;
+ (nullable instancetype)changeRequestForAssetCollection:(PHAssetCollection *)assetCollection;
+ (nullable instancetype)changeRequestForAssetCollection:(PHAssetCollection *)assetCollection
                                                  assets:(PHFetchResult<PHAsset *> *)assets;
@property (nonatomic, copy) NSString *title;
- (void)addAssets:(id<NSFastEnumeration>)assets;
- (void)insertAssets:(id<NSFastEnumeration>)assets atIndexes:(NSIndexSet *)indexes;
- (void)removeAssets:(id<NSFastEnumeration>)assets;
- (void)removeAssetsAtIndexes:(NSIndexSet *)indexes;
- (void)replaceAssetsAtIndexes:(NSIndexSet *)indexes withAssets:(id<NSFastEnumeration>)assets;
- (void)moveAssetsAtIndexes:(NSIndexSet *)fromIndexes toIndex:(NSUInteger)toIndex;
@end
@interface PHAssetResource : NSObject
+ (NSArray<PHAssetResource *> *)assetResourcesForAsset:(PHAsset *)asset;
@property (nonatomic, readonly) PHAssetResourceType type;
@property (nonatomic, copy, readonly) NSString *assetLocalIdentifier, *uniformTypeIdentifier, *originalFilename;
@end
@interface PHAssetResourceRequestOptions : NSObject
@property (nonatomic, getter=isNetworkAccessAllowed) BOOL networkAccessAllowed;
@property (nonatomic, copy, nullable) void (^progressHandler)(double progress);
@end
typedef int32_t PHAssetResourceDataRequestID;
@interface PHAssetResourceManager : NSObject
+ (PHAssetResourceManager *)defaultManager;
- (PHAssetResourceDataRequestID)requestDataForAssetResource:(PHAssetResource *)resource
                                                    options:(nullable PHAssetResourceRequestOptions *)options
                                        dataReceivedHandler:(void (^)(NSData *data))handler
                                          completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)writeDataForAssetResource:(PHAssetResource *)resource toFile:(NSURL *)fileURL
                          options:(nullable PHAssetResourceRequestOptions *)options
                completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)cancelDataRequest:(PHAssetResourceDataRequestID)requestID;
@end
@interface PHObjectChangeDetails<ObjectType : PHObject *> : NSObject
@property (atomic, strong, readonly) ObjectType objectBeforeChanges;
@property (atomic, strong, readonly, nullable) ObjectType objectAfterChanges;
@property (atomic, readonly) BOOL assetContentChanged;
@property (atomic, readonly) BOOL objectWasDeleted;
@end
@interface PHFetchResultChangeDetails<ObjectType : PHObject *> : NSObject
@property (atomic, strong, readonly) PHFetchResult<ObjectType> *fetchResultBeforeChanges;
@property (atomic, strong, readonly) PHFetchResult<ObjectType> *fetchResultAfterChanges;
@property (atomic, assign, readonly) BOOL hasIncrementalChanges;
@property (atomic, strong, readonly, nullable) NSIndexSet *removedIndexes, *insertedIndexes, *changedIndexes;
@property (atomic, strong, readonly) NSArray<ObjectType> *removedObjects, *insertedObjects, *changedObjects;
@property (atomic, assign, readonly) BOOL hasMoves;
- (void)enumerateMovesWithBlock:(void (^)(NSUInteger fromIndex, NSUInteger toIndex))handler;
+ (instancetype)changeDetailsFromFetchResult:(PHFetchResult<ObjectType> *)fromResult
                               toFetchResult:(PHFetchResult<ObjectType> *)toResult
                              changedObjects:(NSArray<ObjectType> *)changedObjects;
@end
@interface PHChange : NSObject
- (nullable PHObjectChangeDetails *)changeDetailsForObject:(PHObject *)object NS_REFINED_FOR_SWIFT;
- (nullable PHFetchResultChangeDetails *)changeDetailsForFetchResult:(PHFetchResult *)object NS_REFINED_FOR_SWIFT;
@end
@protocol PHPhotoLibraryChangeObserver <NSObject>
- (void)photoLibraryDidChange:(PHChange *)changeInstance;
@end
@interface PHPhotoLibrary : NSObject
+ (PHPhotoLibrary *)sharedPhotoLibrary;
+ (PHAuthorizationStatus)authorizationStatusForAccessLevel:(PHAccessLevel)accessLevel;
+ (void)requestAuthorizationForAccessLevel:(PHAccessLevel)accessLevel
                                   handler:(void (^)(PHAuthorizationStatus status))handler;
+ (PHAuthorizationStatus)authorizationStatus;
+ (void)requestAuthorization:(void (^)(PHAuthorizationStatus status))handler;
- (void)performChanges:(dispatch_block_t)changeBlock
     completionHandler:(nullable void (^)(BOOL success, NSError *_Nullable error))completionHandler;
- (BOOL)performChangesAndWait:(dispatch_block_t)changeBlock error:(NSError *_Nullable *_Nullable)error;
- (void)registerChangeObserver:(id<PHPhotoLibraryChangeObserver>)observer;
- (void)unregisterChangeObserver:(id<PHPhotoLibraryChangeObserver>)observer;
@end
typedef int32_t PHImageRequestID;
static const PHImageRequestID PHInvalidImageRequestID = 0;
FOUNDATION_EXPORT CGSize const PHImageManagerMaximumSize;
FOUNDATION_EXPORT NSString *const PHImageErrorKey, *const PHImageResultIsDegradedKey, *const PHImageCancelledKey,
    *const PHImageResultIsInCloudKey, *const PHImageResultRequestIDKey;
FOUNDATION_EXPORT NSString *const PHLivePhotoInfoErrorKey, *const PHLivePhotoInfoIsDegradedKey,
    *const PHLivePhotoInfoCancelledKey, *const PHLivePhotoShouldRenderAtPlaybackTime,
    *const PHContentEditingInputErrorKey, *const PHContentEditingInputCancelledKey,
    *const PHContentEditingInputResultIsInCloudKey, *const PHLocalIdentifiersErrorKey, *const PHLocalIdentifierNotFound;
typedef NS_ENUM(NSInteger, PHImageRequestOptionsVersion) {
  PHImageRequestOptionsVersionCurrent = 0, PHImageRequestOptionsVersionUnadjusted, PHImageRequestOptionsVersionOriginal,
};
typedef void (^PHAssetImageProgressHandler)(double progress, NSError *_Nullable error, BOOL *stop, NSDictionary *_Nullable info);
@interface PHVideoRequestOptions : NSObject  // the file is here and is handed out as it is
@property (nonatomic, getter=isNetworkAccessAllowed) BOOL networkAccessAllowed;
@property (nonatomic) NSInteger version, deliveryMode;
@property (nonatomic, copy, nullable) PHAssetImageProgressHandler progressHandler;
@end
@interface PHImageRequestOptions : NSObject <NSCopying>
@property (nonatomic) PHImageRequestOptionsVersion version;
@property (nonatomic) CGRect normalizedCropRect;
@property (nonatomic, copy, nullable) PHAssetImageProgressHandler progressHandler;
@property (nonatomic) PHImageRequestOptionsDeliveryMode deliveryMode;
@property (nonatomic) PHImageRequestOptionsResizeMode resizeMode;
@property (nonatomic, getter=isNetworkAccessAllowed) BOOL networkAccessAllowed;
@property (nonatomic, getter=isSynchronous) BOOL synchronous;
@end
@interface PHImageManager : NSObject
+ (PHImageManager *)defaultManager;
- (PHImageRequestID)requestImageForAsset:(PHAsset *)asset
                              targetSize:(CGSize)targetSize
                             contentMode:(PHImageContentMode)contentMode
                                 options:(nullable PHImageRequestOptions *)options
                           resultHandler:
                               (void (^)(UIImage *_Nullable result, NSDictionary *_Nullable info))resultHandler;
- (PHImageRequestID)requestImageDataAndOrientationForAsset:(PHAsset *)asset
                                                   options:(nullable PHImageRequestOptions *)options
                                             resultHandler:(void (^)(NSData *_Nullable imageData, NSString *_Nullable dataUTI,
                                                                     CGImagePropertyOrientation orientation, NSDictionary *_Nullable info))resultHandler;
- (PHImageRequestID)requestImageDataForAsset:(PHAsset *)asset
                                     options:(nullable PHImageRequestOptions *)options
                               resultHandler:(void (^)(NSData *_Nullable imageData, NSString *_Nullable dataUTI,
                                                       UIImageOrientation orientation, NSDictionary *_Nullable info))resultHandler;
- (PHImageRequestID)requestAVAssetForVideo:(PHAsset *)asset
                                   options:(nullable PHVideoRequestOptions *)options
                             resultHandler:(void (^)(AVAsset *_Nullable asset, AVAudioMix *_Nullable audioMix, NSDictionary *_Nullable info))resultHandler;
- (PHImageRequestID)requestPlayerItemForVideo:(PHAsset *)asset
                                      options:(nullable PHVideoRequestOptions *)options
                                resultHandler:(void (^)(AVPlayerItem *_Nullable playerItem, NSDictionary *_Nullable info))resultHandler;
- (void)cancelImageRequest:(PHImageRequestID)requestID;
@end
@interface PHCachingImageManager : PHImageManager
- (void)startCachingImagesForAssets:(NSArray<PHAsset *> *)assets
                         targetSize:(CGSize)targetSize
                        contentMode:(PHImageContentMode)contentMode
                            options:(nullable PHImageRequestOptions *)options;
- (void)stopCachingImagesForAssets:(NSArray<PHAsset *> *)assets
                        targetSize:(CGSize)targetSize
                       contentMode:(PHImageContentMode)contentMode
                           options:(nullable PHImageRequestOptions *)options;
- (void)stopCachingImagesForAllAssets;
@end
NS_ASSUME_NONNULL_END
#endif
