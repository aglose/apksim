#ifndef APX_UIVIDEOEDITORCONTROLLER_H
#define APX_UIVIDEOEDITORCONTROLLER_H
#import <UIKit/UIImagePickerController.h>
#import <UIKit/UINavigationController.h>
NS_ASSUME_NONNULL_BEGIN
@class UIVideoEditorController;
NS_SWIFT_UI_ACTOR
@protocol UIVideoEditorControllerDelegate <NSObject>
@optional
- (void)videoEditorController:(UIVideoEditorController *)editor didSaveEditedVideoToPath:(NSString *)editedVideoPath;
- (void)videoEditorController:(UIVideoEditorController *)editor didFailWithError:(NSError *)error;
- (void)videoEditorControllerDidCancel:(UIVideoEditorController *)editor;
@end
// Takes a piece out of a movie: two sliders for its ends. The app closes it.
NS_SWIFT_UI_ACTOR
@interface UIVideoEditorController : UINavigationController
+ (BOOL)canEditVideoAtPath:(NSString *)videoPath NS_SWIFT_NAME(canEditVideo(atPath:));
@property (nonatomic, weak, nullable) id<UINavigationControllerDelegate, UIVideoEditorControllerDelegate> delegate;
@property (nonatomic, copy) NSString *videoPath;
@property (nonatomic) NSTimeInterval videoMaximumDuration;
@property (nonatomic) UIImagePickerControllerQualityType videoQuality;
@end
NS_ASSUME_NONNULL_END
#endif
