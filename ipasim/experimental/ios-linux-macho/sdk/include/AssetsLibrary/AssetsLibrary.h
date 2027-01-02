#ifndef APX_ASSETSLIBRARY_H
#define APX_ASSETSLIBRARY_H
#import <CoreGraphics/CoreGraphics.h>
#import <CoreLocation/CoreLocation.h>
#import <Foundation/Foundation.h>
// What Photos replaced in iOS 9. As in Photos there are no pictures here, and saving one fails.
@class ALAsset, ALAssetsGroup, ALAssetRepresentation;
typedef NS_ENUM(NSInteger, ALAuthorizationStatus) {
  ALAuthorizationStatusNotDetermined = 0,
  ALAuthorizationStatusRestricted,
  ALAuthorizationStatusDenied,
  ALAuthorizationStatusAuthorized,
};
typedef NS_ENUM(NSInteger, ALAssetOrientation) {
  ALAssetOrientationUp, ALAssetOrientationDown, ALAssetOrientationLeft, ALAssetOrientationRight,
  ALAssetOrientationUpMirrored, ALAssetOrientationDownMirrored, ALAssetOrientationLeftMirrored,
  ALAssetOrientationRightMirrored,
};
enum {
  ALAssetsGroupLibrary = 1 << 0,
  ALAssetsGroupAlbum = 1 << 1,
  ALAssetsGroupEvent = 1 << 2,
  ALAssetsGroupFaces = 1 << 3,
  ALAssetsGroupSavedPhotos = 1 << 4,
  ALAssetsGroupPhotoStream = 1 << 5,
  ALAssetsGroupAll = 0xFFFFFFFF,
};
typedef NSUInteger ALAssetsGroupType;
enum {
  ALAssetsLibraryUnknownError = -1,
  ALAssetsLibraryWriteFailedError = -3300,
  ALAssetsLibraryWriteBusyError = -3301,
  ALAssetsLibraryWriteInvalidDataError = -3302,
  ALAssetsLibraryWriteIncompatibleDataError = -3303,
  ALAssetsLibraryWriteDataEncodingError = -3304,
  ALAssetsLibraryWriteDiskSpaceError = -3305,
  ALAssetsLibraryDataUnavailableError = -3310,
  ALAssetsLibraryAccessUserDeniedError = -3311,
  ALAssetsLibraryAccessGloballyDeniedError = -3312,
};
extern NSString *const ALAssetsLibraryErrorDomain, *const ALAssetsLibraryChangedNotification;
extern NSString *const ALErrorInvalidProperty, *const ALAssetTypePhoto, *const ALAssetTypeVideo,
    *const ALAssetTypeUnknown;
extern NSString *const ALAssetPropertyType, *const ALAssetPropertyLocation, *const ALAssetPropertyDuration,
    *const ALAssetPropertyOrientation, *const ALAssetPropertyDate, *const ALAssetPropertyRepresentations,
    *const ALAssetPropertyURLs, *const ALAssetPropertyAssetURL;
extern NSString *const ALAssetsGroupPropertyName, *const ALAssetsGroupPropertyType,
    *const ALAssetsGroupPropertyPersistentID, *const ALAssetsGroupPropertyURL;
typedef void (^ALAssetsLibraryGroupsEnumerationResultsBlock)(ALAssetsGroup *group, BOOL *stop);
typedef void (^ALAssetsGroupEnumerationResultsBlock)(ALAsset *result, NSUInteger index, BOOL *stop);
typedef void (^ALAssetsLibraryAssetForURLResultBlock)(ALAsset *asset);
typedef void (^ALAssetsLibraryGroupResultBlock)(ALAssetsGroup *group);
typedef void (^ALAssetsLibraryAccessFailureBlock)(NSError *error);
typedef void (^ALAssetsLibraryWriteImageCompletionBlock)(NSURL *assetURL, NSError *error);
typedef void (^ALAssetsLibraryWriteVideoCompletionBlock)(NSURL *assetURL, NSError *error);

@interface ALAssetRepresentation : NSObject
- (NSString *)UTI;
- (CGSize)dimensions;
- (long long)size;
- (NSUInteger)getBytes:(uint8_t *)buffer fromOffset:(long long)offset length:(NSUInteger)length error:(NSError **)error;
- (CGImageRef)fullResolutionImage CF_RETURNS_NOT_RETAINED;
- (CGImageRef)fullScreenImage CF_RETURNS_NOT_RETAINED;
- (NSURL *)url;
- (NSDictionary *)metadata;
- (ALAssetOrientation)orientation;
- (float)scale;
- (NSString *)filename;
@end
@interface ALAsset : NSObject
- (id)valueForProperty:(NSString *)property;
- (ALAssetRepresentation *)defaultRepresentation;
- (ALAssetRepresentation *)representationForUTI:(NSString *)representationUTI;
- (CGImageRef)thumbnail CF_RETURNS_NOT_RETAINED;
- (CGImageRef)aspectRatioThumbnail CF_RETURNS_NOT_RETAINED;
@end
@interface ALAssetsFilter : NSObject
+ (ALAssetsFilter *)allPhotos;
+ (ALAssetsFilter *)allVideos;
+ (ALAssetsFilter *)allAssets;
@end
@interface ALAssetsGroup : NSObject
- (id)valueForProperty:(NSString *)property;
- (CGImageRef)posterImage CF_RETURNS_NOT_RETAINED;
- (void)setAssetsFilter:(ALAssetsFilter *)filter;
- (NSInteger)numberOfAssets;
- (void)enumerateAssetsUsingBlock:(ALAssetsGroupEnumerationResultsBlock)enumerationBlock;
- (void)enumerateAssetsWithOptions:(NSEnumerationOptions)options
                        usingBlock:(ALAssetsGroupEnumerationResultsBlock)enumerationBlock;
- (BOOL)addAsset:(ALAsset *)asset;
@end
@interface ALAssetsLibrary : NSObject
+ (ALAuthorizationStatus)authorizationStatus;
- (void)enumerateGroupsWithTypes:(ALAssetsGroupType)types
                      usingBlock:(ALAssetsLibraryGroupsEnumerationResultsBlock)enumerationBlock
                    failureBlock:(ALAssetsLibraryAccessFailureBlock)failureBlock;
- (void)assetForURL:(NSURL *)assetURL
        resultBlock:(ALAssetsLibraryAssetForURLResultBlock)resultBlock
       failureBlock:(ALAssetsLibraryAccessFailureBlock)failureBlock;
- (void)groupForURL:(NSURL *)groupURL
        resultBlock:(ALAssetsLibraryGroupResultBlock)resultBlock
       failureBlock:(ALAssetsLibraryAccessFailureBlock)failureBlock;
- (void)addAssetsGroupAlbumWithName:(NSString *)name
                        resultBlock:(ALAssetsLibraryGroupResultBlock)resultBlock
                       failureBlock:(ALAssetsLibraryAccessFailureBlock)failureBlock;
- (void)writeImageToSavedPhotosAlbum:(CGImageRef)imageRef
                         orientation:(ALAssetOrientation)orientation
                     completionBlock:(ALAssetsLibraryWriteImageCompletionBlock)completionBlock;
- (void)writeImageToSavedPhotosAlbum:(CGImageRef)imageRef
                            metadata:(NSDictionary *)metadata
                     completionBlock:(ALAssetsLibraryWriteImageCompletionBlock)completionBlock;
- (void)writeImageDataToSavedPhotosAlbum:(NSData *)imageData
                                metadata:(NSDictionary *)metadata
                         completionBlock:(ALAssetsLibraryWriteImageCompletionBlock)completionBlock;
- (void)writeVideoAtPathToSavedPhotosAlbum:(NSURL *)videoPathURL
                           completionBlock:(ALAssetsLibraryWriteVideoCompletionBlock)completionBlock;
- (BOOL)videoAtPathIsCompatibleWithSavedPhotosAlbum:(NSURL *)videoPathURL;
@end
#endif
