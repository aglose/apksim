#ifndef APX_UIDOCUMENTINTERACTIONCONTROLLER_H
#define APX_UIDOCUMENTINTERACTIONCONTROLLER_H
#import <UIKit/UIActionSheet.h>
NS_ASSUME_NONNULL_BEGIN
@class UIBarButtonItem, UIGestureRecognizer, UIImage, UIView, UIViewController;
@protocol UIDocumentInteractionControllerDelegate;
NS_SWIFT_UI_ACTOR
@interface UIDocumentInteractionController : NSObject <UIActionSheetDelegate>
+ (UIDocumentInteractionController *)interactionControllerWithURL:(NSURL *)url;
@property(nonatomic, weak, nullable) id<UIDocumentInteractionControllerDelegate> delegate;
@property(strong, nullable) NSURL *URL;
@property(nonatomic, copy, nullable) NSString *UTI;
@property(copy, nullable) NSString *name;
@property(nonatomic, readonly) NSArray<UIImage *> *icons;
@property(nonatomic, strong, nullable) id annotation;
- (BOOL)presentOptionsMenuFromRect:(CGRect)rect inView:(UIView *)view animated:(BOOL)animated;
- (BOOL)presentOptionsMenuFromBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated;
- (BOOL)presentPreviewAnimated:(BOOL)animated;
- (BOOL)presentOpenInMenuFromRect:(CGRect)rect inView:(UIView *)view animated:(BOOL)animated;
- (BOOL)presentOpenInMenuFromBarButtonItem:(UIBarButtonItem *)item animated:(BOOL)animated;
- (void)dismissPreviewAnimated:(BOOL)animated;
- (void)dismissMenuAnimated:(BOOL)animated;
@property(nonatomic, readonly) NSArray<__kindof UIGestureRecognizer *> *gestureRecognizers;
@end
NS_SWIFT_UI_ACTOR
@protocol UIDocumentInteractionControllerDelegate <NSObject>
@optional
- (UIViewController *)documentInteractionControllerViewControllerForPreview:(UIDocumentInteractionController *)controller;
- (CGRect)documentInteractionControllerRectForPreview:(UIDocumentInteractionController *)controller;
- (nullable UIView *)documentInteractionControllerViewForPreview:(UIDocumentInteractionController *)controller;
- (void)documentInteractionControllerWillBeginPreview:(UIDocumentInteractionController *)controller;
- (void)documentInteractionControllerDidEndPreview:(UIDocumentInteractionController *)controller;
- (void)documentInteractionControllerWillPresentOptionsMenu:(UIDocumentInteractionController *)controller;
- (void)documentInteractionControllerDidDismissOptionsMenu:(UIDocumentInteractionController *)controller;
- (void)documentInteractionControllerWillPresentOpenInMenu:(UIDocumentInteractionController *)controller;
- (void)documentInteractionControllerDidDismissOpenInMenu:(UIDocumentInteractionController *)controller;
- (void)documentInteractionController:(UIDocumentInteractionController *)controller willBeginSendingToApplication:(nullable NSString *)application;
- (void)documentInteractionController:(UIDocumentInteractionController *)controller didEndSendingToApplication:(nullable NSString *)application;
@end
NS_ASSUME_NONNULL_END
#endif
