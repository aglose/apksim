#ifndef APX_PHOTOSUI_H
#define APX_PHOTOSUI_H
#import <Foundation/NSItemProvider.h>
#import <Photos/Photos.h>
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, PHPickerConfigurationAssetRepresentationMode) {
  PHPickerConfigurationAssetRepresentationModeAutomatic = 0,
  PHPickerConfigurationAssetRepresentationModeCurrent = 1,
  PHPickerConfigurationAssetRepresentationModeCompatible = 2,
} NS_REFINED_FOR_SWIFT;
NS_REFINED_FOR_SWIFT
@interface PHPickerFilter : NSObject <NSCopying>
@property (class, nonatomic, readonly) PHPickerFilter *imagesFilter NS_SWIFT_NAME(images);
@property (class, nonatomic, readonly) PHPickerFilter *videosFilter NS_SWIFT_NAME(videos);
@property (class, nonatomic, readonly) PHPickerFilter *livePhotosFilter NS_SWIFT_NAME(livePhotos);
+ (PHPickerFilter *)anyFilterMatchingSubfilters:(NSArray<PHPickerFilter *> *)subfilters NS_SWIFT_NAME(anyFilterMatchingSubfilters(_:));
@end
NS_REFINED_FOR_SWIFT
@interface PHPickerConfiguration : NSObject <NSCopying>
- (instancetype)initWithPhotoLibrary:(PHPhotoLibrary *)photoLibrary;
@property (nonatomic) PHPickerConfigurationAssetRepresentationMode preferredAssetRepresentationMode;
@property (nonatomic) NSInteger selectionLimit;
@property (nonatomic, copy, nullable) PHPickerFilter *filter;
@property (nonatomic, copy) NSArray<NSString *> *preselectedAssetIdentifiers;
@end
NS_REFINED_FOR_SWIFT __attribute__((swift_bridge("PhotosUI.PHPickerResult")))
@interface PHPickerResult : NSObject
@property (nonatomic, readonly) NSItemProvider *itemProvider;
@property (nonatomic, readonly, nullable) NSString *assetIdentifier;
@end
@class PHPickerViewController;
NS_SWIFT_UI_ACTOR
@protocol PHPickerViewControllerDelegate <NSObject>
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results;
@end
NS_SWIFT_UI_ACTOR
@interface PHPickerViewController : UIViewController  // what the app put into its library; Cancel ends it with no results
- (instancetype)initWithConfiguration:(PHPickerConfiguration *)configuration NS_REFINED_FOR_SWIFT;
@property (nonatomic, copy, readonly) PHPickerConfiguration *configuration NS_REFINED_FOR_SWIFT;
@property (nonatomic, weak, nullable) id<PHPickerViewControllerDelegate> delegate;
@end
NS_ASSUME_NONNULL_END
#endif
