// What Apple's documentation says of VisionKit (https://developer.apple.com/documentation/visionkit) for Objective-C: the document camera.
#ifndef APX_VISIONKIT_H
#define APX_VISIONKIT_H
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
NS_ASSUME_NONNULL_BEGIN
@class VNDocumentCameraScan, VNDocumentCameraViewController;
@protocol VNDocumentCameraViewControllerDelegate <NSObject>
@optional
- (void)documentCameraViewController:(VNDocumentCameraViewController *)controller didFinishWithScan:(VNDocumentCameraScan *)scan;
- (void)documentCameraViewControllerDidCancel:(VNDocumentCameraViewController *)controller;
- (void)documentCameraViewController:(VNDocumentCameraViewController *)controller didFailWithError:(NSError *)error;
@end

@interface VNDocumentCameraViewController : UIViewController
@property (class, nonatomic, readonly, getter=isSupported) BOOL supported;
@property (nonatomic, weak, nullable) id<VNDocumentCameraViewControllerDelegate> delegate;
@end

@interface VNDocumentCameraScan : NSObject
@property (nonatomic, readonly) NSUInteger pageCount;
@property (nonatomic, strong, readonly) NSString *title;
- (UIImage *)imageOfPageAtIndex:(NSUInteger)index NS_SWIFT_NAME(imageOfPage(at:));
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_ASSUME_NONNULL_END
#endif
