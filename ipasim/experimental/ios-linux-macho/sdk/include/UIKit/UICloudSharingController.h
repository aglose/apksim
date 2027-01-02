#ifndef APX_UICLOUDSHARINGCONTROLLER_H
#define APX_UICLOUDSHARINGCONTROLLER_H
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
// Shares records of iCloud, which is not there: the controller shows that, and tells its delegate of an error.
@class CKShare, CKContainer, UICloudSharingController;
@protocol UIActivityItemSource;
typedef NS_OPTIONS(NSUInteger, UICloudSharingPermissionOptions) {  // UNDOCUMENTED: the numbers
  UICloudSharingPermissionStandard = 0, UICloudSharingPermissionAllowPublic = 1 << 0, UICloudSharingPermissionAllowPrivate = 1 << 1,
  UICloudSharingPermissionAllowReadOnly = 1 << 2, UICloudSharingPermissionAllowReadWrite = 1 << 3
} NS_SWIFT_NAME(UICloudSharingController.PermissionOptions);
NS_SWIFT_UI_ACTOR
@protocol UICloudSharingControllerDelegate <NSObject>
- (void)cloudSharingController:(UICloudSharingController *)csc failedToSaveShareWithError:(NSError *)error;
- (nullable NSString *)itemTitleForCloudSharingController:(UICloudSharingController *)csc;
@optional
- (nullable NSData *)itemThumbnailDataForCloudSharingController:(UICloudSharingController *)csc;
- (nullable NSString *)itemTypeForCloudSharingController:(UICloudSharingController *)csc;
- (void)cloudSharingControllerDidSaveShare:(UICloudSharingController *)csc;
- (void)cloudSharingControllerDidStopSharing:(UICloudSharingController *)csc;
@end
NS_SWIFT_UI_ACTOR
@interface UICloudSharingController : UIViewController
- (instancetype)initWithPreparationHandler:
    (void (^)(UICloudSharingController *controller,
              void (^preparationCompletionHandler)(CKShare *_Nullable, CKContainer *_Nullable, NSError *_Nullable)))preparationHandler;
- (instancetype)initWithShare:(CKShare *)share container:(CKContainer *)container;
@property(nonatomic, weak) id<UICloudSharingControllerDelegate> delegate;
@property(nonatomic, readonly, strong, nullable) CKShare *share;
@property(nonatomic) UICloudSharingPermissionOptions availablePermissions;
- (id<UIActivityItemSource>)activityItemSource;
@end
NS_ASSUME_NONNULL_END
#endif
