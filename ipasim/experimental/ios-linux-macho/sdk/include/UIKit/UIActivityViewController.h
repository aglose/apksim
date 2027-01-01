#ifndef APX_UIACTIVITYVIEWCONTROLLER_H
#define APX_UIACTIVITYVIEWCONTROLLER_H
#import <UIKit/UIViewController.h>
NS_ASSUME_NONNULL_BEGIN
@class LPLinkMetadata;
// UNDOCUMENTED: the numbers.
typedef NS_ENUM(NSInteger, UIActivityCollaborationMode) { UIActivityCollaborationModeSendCopy, UIActivityCollaborationModeCollaborate };
// Given by the configuration of what is shared (UIActivityItemsConfigurationMetadataKeyCollaborationModeRestrictions). Here only copies are sent: if
// that is disabled, the sheet offers nothing else and says why.
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIActivityViewController.CollaborationModeRestriction)
@interface UIActivityCollaborationModeRestriction : NSObject <NSCopying, NSSecureCoding>
@property(nonatomic, readonly) UIActivityCollaborationMode disabledMode;
@property(nonatomic, copy, readonly, nullable) NSString *alertTitle;
@property(nonatomic, copy, readonly, nullable) NSString *alertMessage;
@property(nonatomic, copy, readonly, nullable) NSString *alertDismissButtonTitle;
@property(nonatomic, copy, readonly, nullable) NSString *alertRecoverySuggestionButtonTitle;
@property(nonatomic, copy, readonly, nullable) NSURL *alertRecoverySuggestionButtonLaunchURL;
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)initWithDisabledMode:(UIActivityCollaborationMode)disabledMode;
- (instancetype)initWithDisabledMode:(UIActivityCollaborationMode)disabledMode alertTitle:(NSString *)alertTitle alertMessage:(NSString *)alertMessage;
- (instancetype)initWithDisabledMode:(UIActivityCollaborationMode)disabledMode alertTitle:(NSString *)alertTitle alertMessage:(NSString *)alertMessage
             alertDismissButtonTitle:(NSString *)alertDismissButtonTitle;
- (instancetype)initWithDisabledMode:(UIActivityCollaborationMode)disabledMode alertTitle:(NSString *)alertTitle alertMessage:(NSString *)alertMessage
             alertDismissButtonTitle:(NSString *)alertDismissButtonTitle alertRecoverySuggestionButtonTitle:(NSString *)alertRecoverySuggestionButtonTitle
              alertRecoverySuggestionButtonLaunchURL:(NSURL *)alertRecoverySuggestionButtonLaunchURL;
@end
@protocol UIActivityItemsConfigurationReading;
typedef NSString *UIActivityType NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(UIActivity.ActivityType);
UIKIT_EXTERN UIActivityType const UIActivityTypePostToFacebook, UIActivityTypePostToTwitter, UIActivityTypeMessage,
    UIActivityTypeMail, UIActivityTypePrint, UIActivityTypeCopyToPasteboard, UIActivityTypeAssignToContact,
    UIActivityTypeSaveToCameraRoll, UIActivityTypeAddToReadingList, UIActivityTypeAirDrop;
typedef NS_ENUM(NSInteger, UIActivityCategory) { UIActivityCategoryAction, UIActivityCategoryShare } NS_SWIFT_NAME(UIActivity.Category);
NS_SWIFT_UI_ACTOR
@interface UIActivity : NSObject
@property (class, nonatomic, readonly) UIActivityCategory activityCategory;
@property (nonatomic, readonly) UIActivityType activityType;
@property(nonatomic, readonly, nullable) NSString *activityTitle;
@property(nonatomic, readonly, nullable) UIImage *activityImage;
- (BOOL)canPerformWithActivityItems:(NSArray *)activityItems;
- (void)prepareWithActivityItems:(NSArray *)activityItems;
- (void)performActivity;
- (void)activityDidFinish:(BOOL)completed;
@end
NS_SWIFT_UI_ACTOR
@protocol UIActivityItemSource <NSObject>
@required
- (id)activityViewControllerPlaceholderItem:(UIViewController *)activityViewController;
- (nullable id)activityViewController:(UIViewController *)activityViewController itemForActivityType:(nullable UIActivityType)activityType;
@optional
- (NSString *)activityViewController:(UIViewController *)activityViewController subjectForActivityType:(nullable UIActivityType)activityType;
- (nullable LPLinkMetadata *)activityViewControllerLinkMetadata:(UIViewController *)activityViewController;
@end
@interface UIActivityItemProvider : NSOperation <UIActivityItemSource>
- (instancetype)initWithPlaceholderItem:(id)placeholderItem NS_DESIGNATED_INITIALIZER;
@property(nonatomic, readonly, nullable) id placeholderItem;
@property (nonatomic, readonly) UIActivityType activityType;
@property (nonatomic, readonly) id item;
@end
typedef void (^UIActivityViewControllerCompletionHandler)(UIActivityType _Nullable activityType, BOOL completed);
typedef void (^UIActivityViewControllerCompletionWithItemsHandler)(UIActivityType _Nullable activityType, BOOL completed,
                                                                   NSArray *_Nullable returnedItems, NSError *_Nullable activityError);
NS_SWIFT_UI_ACTOR
@interface UIActivityViewController : UIViewController
- (instancetype)initWithActivityItems:(NSArray *)activityItems
                applicationActivities:(NSArray<__kindof UIActivity *> *_Nullable)applicationActivities;
- (instancetype)initWithActivityItemsConfiguration:(id<UIActivityItemsConfigurationReading>)activityItemsConfiguration;
@property(nonatomic, copy, nullable) UIActivityViewControllerCompletionWithItemsHandler completionWithItemsHandler;
@property(nonatomic, copy, nullable) UIActivityViewControllerCompletionHandler completionHandler;  // deprecated, called without the other
@property(nonatomic, copy, nullable) NSArray<UIActivityType> *excludedActivityTypes;
@end
NS_ASSUME_NONNULL_END
#endif
