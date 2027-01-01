// The app's documents as its first screen: a browser that opens, makes and renames them, and the controller that shows one.
#ifndef UIDOCUMENTBROWSERVIEWCONTROLLER_H
#define UIDOCUMENTBROWSERVIEWCONTROLLER_H
#import <UIKit/UIBarButtonItemGroup.h>
#import <UIKit/UIBackgroundConfiguration.h>
#import <UIKit/UIDocument.h>
#import <UIKit/UIViewController.h>
#import <UIKit/UIViewControllerTransitioning.h>
NS_ASSUME_NONNULL_BEGIN
@class UIAction, UIActivity, UIActivityViewController, UTType, UIDocumentBrowserViewController;
UIKIT_EXTERN NSErrorDomain const UIDocumentBrowserErrorDomain;
typedef NS_ERROR_ENUM(UIDocumentBrowserErrorDomain, UIDocumentBrowserErrorCode) {
  UIDocumentBrowserErrorGeneric = 1,
  UIDocumentBrowserErrorNoLocationAvailable = 2,
};
typedef NS_ENUM(NSUInteger, UIDocumentBrowserImportMode) {
  UIDocumentBrowserImportModeNone,
  UIDocumentBrowserImportModeCopy,
  UIDocumentBrowserImportModeMove,
} NS_SWIFT_NAME(UIDocumentBrowserViewController.ImportMode);
typedef NS_ENUM(NSUInteger, UIDocumentBrowserUserInterfaceStyle) {
  UIDocumentBrowserUserInterfaceStyleWhite,
  UIDocumentBrowserUserInterfaceStyleLight,
  UIDocumentBrowserUserInterfaceStyleDark,
} NS_SWIFT_NAME(UIDocumentBrowserViewController.BrowserUserInterfaceStyle);
typedef NS_OPTIONS(NSInteger, UIDocumentBrowserActionAvailability) {
  UIDocumentBrowserActionAvailabilityMenu = 1,
  UIDocumentBrowserActionAvailabilityNavigationBar = 1 << 1,
} NS_SWIFT_NAME(UIDocumentBrowserAction.Availability);
typedef NSString *UIDocumentCreationIntent NS_TYPED_EXTENSIBLE_ENUM NS_SWIFT_NAME(UIDocument.CreationIntent);
UIKIT_EXTERN UIDocumentCreationIntent const UIDocumentCreationIntentDefault;

NS_SWIFT_UI_ACTOR
@interface UIDocumentBrowserAction : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithIdentifier:(NSString *)identifier
                    localizedTitle:(NSString *)localizedTitle
                      availability:(UIDocumentBrowserActionAvailability)availability
                           handler:(void (^)(NSArray<NSURL *> *))handler NS_DESIGNATED_INITIALIZER;
@property(nonatomic, readonly) NSString *identifier;
@property(nonatomic, readonly) NSString *localizedTitle;
@property(nonatomic, readonly) UIDocumentBrowserActionAvailability availability;
@property(nonatomic, strong, nullable) UIImage *image;
@property(nonatomic, copy) NSArray<NSString *> *supportedContentTypes;
@property(nonatomic) BOOL supportsMultipleItems;
@end

NS_SWIFT_UI_ACTOR
@interface UIDocumentBrowserTransitionController : NSObject <UIViewControllerAnimatedTransitioning>
- (instancetype)init NS_UNAVAILABLE;
@property(nonatomic, strong, nullable) NSProgress *loadingProgress;
@property(nonatomic, weak, nullable) UIView *targetView;
@end

NS_SWIFT_UI_ACTOR
@protocol UIDocumentBrowserViewControllerDelegate <NSObject>
@optional
- (void)documentBrowser:(UIDocumentBrowserViewController *)controller didPickDocumentURLs:(NSArray<NSURL *> *)documentURLs;
- (void)documentBrowser:(UIDocumentBrowserViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)documentURLs;
- (void)documentBrowser:(UIDocumentBrowserViewController *)controller
    didRequestDocumentCreationWithHandler:(void (^)(NSURL *_Nullable urlToImport, UIDocumentBrowserImportMode importMode))importHandler;
- (void)documentBrowser:(UIDocumentBrowserViewController *)controller didImportDocumentAtURL:(NSURL *)sourceURL toDestinationURL:(NSURL *)destinationURL;
- (void)documentBrowser:(UIDocumentBrowserViewController *)controller failedToImportDocumentAtURL:(NSURL *)documentURL error:(NSError *_Nullable)error;
- (NSArray<__kindof UIActivity *> *)documentBrowser:(UIDocumentBrowserViewController *)controller applicationActivitiesForDocumentURLs:(NSArray<NSURL *> *)documentURLs;
- (void)documentBrowser:(UIDocumentBrowserViewController *)controller willPresentActivityViewController:(UIActivityViewController *)activityViewController;
@end

NS_SWIFT_UI_ACTOR
@interface UIDocumentBrowserViewController : UIViewController <NSCoding>
- (instancetype)initForOpeningFilesWithContentTypes:(nullable NSArray<NSString *> *)allowedContentTypes;
- (instancetype)initForOpeningContentTypes:(nullable NSArray<UTType *> *)contentTypes;
- (instancetype)initWithNibName:(nullable NSString *)nibName bundle:(nullable NSBundle *)bundle;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@property(nonatomic, weak, nullable) id<UIDocumentBrowserViewControllerDelegate> delegate;
@property(nonatomic) BOOL allowsDocumentCreation;
@property(nonatomic, copy) NSString *localizedCreateDocumentActionTitle;
@property(nonatomic) CGFloat defaultDocumentAspectRatio;
@property(nonatomic) BOOL allowsPickingMultipleItems;
@property(nonatomic, copy, readonly) NSArray<NSString *> *allowedContentTypes;
@property(nonatomic, copy, readonly) NSArray<NSString *> *recentDocumentsContentTypes;
@property(nonatomic, copy, readonly) NSArray<UTType *> *contentTypesForRecentDocuments;
@property(nonatomic) BOOL shouldShowFileExtensions;
@property(nonatomic, strong) NSArray<UIBarButtonItem *> *additionalLeadingNavigationBarButtonItems;
@property(nonatomic, strong) NSArray<UIBarButtonItem *> *additionalTrailingNavigationBarButtonItems;
@property(nonatomic, copy) NSArray<UIDocumentBrowserAction *> *customActions;
@property(nonatomic) UIDocumentBrowserUserInterfaceStyle browserUserInterfaceStyle;
@property(nonatomic, readonly, nullable) UIDocumentCreationIntent activeDocumentCreationIntent;
- (void)revealDocumentAtURL:(NSURL *)url
             importIfNeeded:(BOOL)importIfNeeded
                 completion:(nullable void (^)(NSURL *_Nullable revealedDocumentURL, NSError *_Nullable error))completion;
- (void)importDocumentAtURL:(NSURL *)documentURL
        nextToDocumentAtURL:(NSURL *)neighbourURL
                       mode:(UIDocumentBrowserImportMode)importMode
          completionHandler:(void (^)(NSURL *_Nullable, NSError *_Nullable))completion;
- (void)renameDocumentAtURL:(NSURL *)documentURL
               proposedName:(NSString *)proposedName
          completionHandler:(void (^)(NSURL *_Nullable finalURL, NSError *_Nullable error))completionHandler;
- (UIDocumentBrowserTransitionController *)transitionControllerForDocumentAtURL:(NSURL *)documentURL NS_SWIFT_NAME(transitionController(forDocumentAt:));
- (UIDocumentBrowserTransitionController *)transitionControllerForDocumentURL:(NSURL *)documentURL NS_SWIFT_NAME(transitionController(forDocumentURL:));
@end

NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIDocumentViewController.LaunchOptions)
@interface UIDocumentViewControllerLaunchOptions : NSObject
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy, nullable) NSString *subtitle;
@property(nonatomic, copy) UIBackgroundConfiguration *background;
@property(nonatomic, strong, nullable) UIView *backgroundAccessoryView;
@property(nonatomic, strong, nullable) UIView *foregroundAccessoryView;
@property(nonatomic, copy, nullable) UIAction *primaryAction;
@property(nonatomic, copy, nullable) UIAction *secondaryAction;
@property(nonatomic, strong, nullable) UIView *documentTargetView;
@property(nonatomic, strong) UIDocumentBrowserViewController *browserViewController;
+ (UIAction *)createDocumentActionWithIntent:(UIDocumentCreationIntent)intent;
@end

NS_SWIFT_UI_ACTOR
@interface UIDocumentViewController : UIViewController
- (instancetype)initWithDocument:(nullable UIDocument *)document;
- (instancetype)initWithNibName:(nullable NSString *)nibName bundle:(nullable NSBundle *)bundle;
- (nullable instancetype)initWithCoder:(NSCoder *)coder;
@property(nonatomic, strong, nullable) __kindof UIDocument *document;
@property(nonatomic, strong) UIDocumentViewControllerLaunchOptions *launchOptions;
@property(nonatomic, readonly) UIBarButtonItemGroup *undoRedoItemGroup;
- (void)openDocumentWithCompletionHandler:(void (^)(BOOL success))completionHandler;
- (void)documentDidOpen;          // for subclasses, as is the next
- (void)navigationItemDidUpdate;
@end
NS_ASSUME_NONNULL_END
#endif
