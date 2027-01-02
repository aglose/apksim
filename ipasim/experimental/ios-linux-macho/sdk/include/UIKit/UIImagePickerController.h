#ifndef APX_UIIMAGEPICKERCONTROLLER_H
#define APX_UIIMAGEPICKERCONTROLLER_H
#import <UIKit/UINavigationController.h>
NS_ASSUME_NONNULL_BEGIN
@class UIImagePickerController;
typedef NS_ENUM(NSInteger, UIImagePickerControllerSourceType) {
  UIImagePickerControllerSourceTypePhotoLibrary, UIImagePickerControllerSourceTypeCamera,
  UIImagePickerControllerSourceTypeSavedPhotosAlbum,
} NS_SWIFT_NAME(UIImagePickerController.SourceType);
typedef NS_ENUM(NSInteger, UIImagePickerControllerCameraDevice) {
  UIImagePickerControllerCameraDeviceRear, UIImagePickerControllerCameraDeviceFront,
} NS_SWIFT_NAME(UIImagePickerController.CameraDevice);
typedef NS_ENUM(NSInteger, UIImagePickerControllerQualityType) {
  UIImagePickerControllerQualityTypeHigh, UIImagePickerControllerQualityTypeMedium, UIImagePickerControllerQualityTypeLow,
  UIImagePickerControllerQualityType640x480, UIImagePickerControllerQualityTypeIFrame1280x720,
  UIImagePickerControllerQualityTypeIFrame960x540,
} NS_SWIFT_NAME(UIImagePickerController.QualityType);
typedef NSString *UIImagePickerControllerInfoKey NS_TYPED_ENUM NS_SWIFT_NAME(UIImagePickerController.InfoKey);
UIKIT_EXTERN UIImagePickerControllerInfoKey const UIImagePickerControllerMediaType, UIImagePickerControllerOriginalImage,
    UIImagePickerControllerEditedImage, UIImagePickerControllerCropRect, UIImagePickerControllerMediaURL,
    UIImagePickerControllerReferenceURL, UIImagePickerControllerMediaMetadata, UIImagePickerControllerImageURL,
    UIImagePickerControllerPHAsset;
NS_SWIFT_UI_ACTOR
@protocol UIImagePickerControllerDelegate <NSObject>
@optional
- (void)imagePickerController:(UIImagePickerController *)picker
    didFinishPickingMediaWithInfo:(NSDictionary<UIImagePickerControllerInfoKey, id> *)info;
- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker;
@end
NS_SWIFT_UI_ACTOR
@interface UIImagePickerController : UINavigationController
+ (BOOL)isSourceTypeAvailable:(UIImagePickerControllerSourceType)sourceType;
+ (NSArray<NSString *> *_Nullable)availableMediaTypesForSourceType:(UIImagePickerControllerSourceType)sourceType;
+ (BOOL)isCameraDeviceAvailable:(UIImagePickerControllerCameraDevice)cameraDevice;
@property (nonatomic, weak, nullable) id<UINavigationControllerDelegate, UIImagePickerControllerDelegate> delegate;
@property (nonatomic) UIImagePickerControllerSourceType sourceType;
@property (nonatomic, copy) NSArray<NSString *> *mediaTypes;
@property (nonatomic) BOOL allowsEditing;
@property (nonatomic) UIImagePickerControllerQualityType videoQuality;
@property (nonatomic) NSTimeInterval videoMaximumDuration;
@property (nonatomic) UIImagePickerControllerCameraDevice cameraDevice;
@end
// The first two arguments of the selector are the path and the error, the third is the context.
UIKIT_EXTERN BOOL UIVideoAtPathIsCompatibleWithSavedPhotosAlbum(NSString *videoPath);
UIKIT_EXTERN void UISaveVideoAtPathToSavedPhotosAlbum(NSString *videoPath, id _Nullable completionTarget,
                                                      SEL _Nullable completionSelector, void *_Nullable contextInfo);
NS_ASSUME_NONNULL_END
#endif
