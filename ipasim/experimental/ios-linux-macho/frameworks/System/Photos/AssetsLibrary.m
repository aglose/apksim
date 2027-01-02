// AssetsLibrary over the permission that Photos asks for: a library with nothing in it.
#import <AssetsLibrary/AssetsLibrary.h>
#import <Photos/Photos.h>

NSString *const ALAssetsLibraryErrorDomain = @"ALAssetsLibraryErrorDomain";
NSString *const ALAssetsLibraryChangedNotification = @"ALAssetsLibraryChangedNotification";
NSString *const ALErrorInvalidProperty = @"ALErrorInvalidProperty";
NSString *const ALAssetTypePhoto = @"ALAssetTypePhoto", *const ALAssetTypeVideo = @"ALAssetTypeVideo",
                *const ALAssetTypeUnknown = @"ALAssetTypeUnknown";
#define PROPERTY(name) NSString *const name = @#name
PROPERTY(ALAssetPropertyType);
PROPERTY(ALAssetPropertyLocation);
PROPERTY(ALAssetPropertyDuration);
PROPERTY(ALAssetPropertyOrientation);
PROPERTY(ALAssetPropertyDate);
PROPERTY(ALAssetPropertyRepresentations);
PROPERTY(ALAssetPropertyURLs);
PROPERTY(ALAssetPropertyAssetURL);
PROPERTY(ALAssetsGroupPropertyName);
PROPERTY(ALAssetsGroupPropertyType);
PROPERTY(ALAssetsGroupPropertyPersistentID);
PROPERTY(ALAssetsGroupPropertyURL);

// Nobody gets one of these three: they are here for the names.
@implementation ALAssetRepresentation
- (NSString *)UTI { return nil; }
- (CGSize)dimensions { return CGSizeZero; }
- (long long)size { return 0; }
- (NSUInteger)getBytes:(uint8_t *)buffer
            fromOffset:(long long)offset
                length:(NSUInteger)length
                 error:(NSError **)error {
  return 0;
}
- (CGImageRef)fullResolutionImage { return NULL; }
- (CGImageRef)fullScreenImage { return NULL; }
- (NSURL *)url { return nil; }
- (NSDictionary *)metadata { return nil; }
- (ALAssetOrientation)orientation { return ALAssetOrientationUp; }
- (float)scale { return 1; }
- (NSString *)filename { return nil; }
@end
@implementation ALAsset
- (id)valueForProperty:(NSString *)property { return ALErrorInvalidProperty; }
- (ALAssetRepresentation *)defaultRepresentation { return nil; }
- (ALAssetRepresentation *)representationForUTI:(NSString *)uti { return nil; }
- (CGImageRef)thumbnail { return NULL; }
- (CGImageRef)aspectRatioThumbnail { return NULL; }
@end
@implementation ALAssetsGroup
- (id)valueForProperty:(NSString *)property { return ALErrorInvalidProperty; }
- (CGImageRef)posterImage { return NULL; }
- (void)setAssetsFilter:(ALAssetsFilter *)filter {}
- (NSInteger)numberOfAssets { return 0; }
- (void)enumerateAssetsUsingBlock:(ALAssetsGroupEnumerationResultsBlock)block {
  [self enumerateAssetsWithOptions:0 usingBlock:block];
}
- (void)enumerateAssetsWithOptions:(NSEnumerationOptions)options
                        usingBlock:(ALAssetsGroupEnumerationResultsBlock)block {
  BOOL stop = NO;
  if (block) block(nil, NSNotFound, &stop);  // the end
}
- (BOOL)addAsset:(ALAsset *)asset { return NO; }
@end
@implementation ALAssetsFilter
+ (ALAssetsFilter *)allPhotos { return [self new]; }
+ (ALAssetsFilter *)allVideos { return [self new]; }
+ (ALAssetsFilter *)allAssets { return [self new]; }
@end

static void on_main(dispatch_block_t block) { dispatch_async(dispatch_get_main_queue(), block); }
static NSError *error(NSInteger code) {
  return [NSError errorWithDomain:ALAssetsLibraryErrorDomain code:code userInfo:nil];
}
@implementation ALAssetsLibrary
+ (ALAuthorizationStatus)authorizationStatus {
  return MIN((NSInteger)[PHPhotoLibrary authorizationStatus], ALAuthorizationStatusAuthorized);
}
// The first use asks the person.
- (void)_apxAllowed:(void (^)(void))yes denied:(ALAssetsLibraryAccessFailureBlock)no {
  [PHPhotoLibrary requestAuthorization:^(PHAuthorizationStatus s) {
    on_main(^{
      if (s >= PHAuthorizationStatusAuthorized) yes();
      else if (no) no(error(ALAssetsLibraryAccessUserDeniedError));
    });
  }];
}
- (void)enumerateGroupsWithTypes:(ALAssetsGroupType)types
                      usingBlock:(ALAssetsLibraryGroupsEnumerationResultsBlock)block
                    failureBlock:(ALAssetsLibraryAccessFailureBlock)failure {
  [self _apxAllowed:^{
    BOOL stop = NO;
    if (block) block(nil, &stop);
  } denied:failure];
}
- (void)assetForURL:(NSURL *)url
        resultBlock:(ALAssetsLibraryAssetForURLResultBlock)result
       failureBlock:(ALAssetsLibraryAccessFailureBlock)failure {
  [self _apxAllowed:^{ if (result) result(nil); } denied:failure];
}
- (void)groupForURL:(NSURL *)url
        resultBlock:(ALAssetsLibraryGroupResultBlock)result
       failureBlock:(ALAssetsLibraryAccessFailureBlock)failure {
  [self _apxAllowed:^{ if (result) result(nil); } denied:failure];
}
- (void)addAssetsGroupAlbumWithName:(NSString *)name
                        resultBlock:(ALAssetsLibraryGroupResultBlock)result
                       failureBlock:(ALAssetsLibraryAccessFailureBlock)failure {
  [self _apxAllowed:^{ if (failure) failure(error(ALAssetsLibraryWriteFailedError)); } denied:failure];
}
- (void)_apxWriteFails:(void (^)(NSURL *, NSError *))done {
  [self _apxAllowed:^{ if (done) done(nil, error(ALAssetsLibraryWriteFailedError)); }
          denied:^(NSError *e) { if (done) done(nil, e); }];
}
- (void)writeImageToSavedPhotosAlbum:(CGImageRef)image
                         orientation:(ALAssetOrientation)orientation
                     completionBlock:(ALAssetsLibraryWriteImageCompletionBlock)done { [self _apxWriteFails:done]; }
- (void)writeImageToSavedPhotosAlbum:(CGImageRef)image
                            metadata:(NSDictionary *)metadata
                     completionBlock:(ALAssetsLibraryWriteImageCompletionBlock)done { [self _apxWriteFails:done]; }
- (void)writeImageDataToSavedPhotosAlbum:(NSData *)data
                                metadata:(NSDictionary *)metadata
                         completionBlock:(ALAssetsLibraryWriteImageCompletionBlock)done { [self _apxWriteFails:done]; }
- (void)writeVideoAtPathToSavedPhotosAlbum:(NSURL *)url completionBlock:(ALAssetsLibraryWriteVideoCompletionBlock)done {
  [self _apxWriteFails:done];
}
- (BOOL)videoAtPathIsCompatibleWithSavedPhotosAlbum:(NSURL *)url { return NO; }
@end
