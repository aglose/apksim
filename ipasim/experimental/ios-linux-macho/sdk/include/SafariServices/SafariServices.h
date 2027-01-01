#ifndef APX_SAFARISERVICES_H
#define APX_SAFARISERVICES_H
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const SFErrorDomain, SFAuthenticationErrorDomain, SFContentBlockerErrorDomain,
    SSReadingListErrorDomain;
FOUNDATION_EXPORT NSString *const SFExtensionMessageKey, *const SFExtensionProfileKey;
typedef NS_ERROR_ENUM(SFErrorDomain, SFErrorCode) {
  SFErrorLoadingInterrupted,
  SFErrorNoAttachmentFound,
  SFErrorNoExtensionFound,
  SFErrorInternalError,
  SFErrorMaximumAttemptsExceeded,
  SFErrorMissingEntitlement,
};
typedef NS_ENUM(NSInteger, SFContentBlockerErrorCode) {
  SFContentBlockerNoExtensionFound,
  SFContentBlockerNoAttachmentFound,
  SFContentBlockerLoadingInterrupted,
};
typedef NS_ERROR_ENUM(SFAuthenticationErrorDomain, SFAuthenticationError) { SFAuthenticationErrorCanceledLogin };
typedef NS_ERROR_ENUM(SSReadingListErrorDomain, SSReadingListErrorCode) { SSReadingListErrorURLSchemeNotAllowed };
typedef void (^SFAuthenticationCompletionHandler)(NSURL *_Nullable callbackURL, NSError *_Nullable error);
@class SFSafariViewController;
@interface SFSafariViewControllerActivityButton : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithTemplateImage:(UIImage *)templateImage extensionIdentifier:(NSString *)extensionIdentifier;
@property (nonatomic, copy, readonly, nullable) UIImage *templateImage;
@property (nonatomic, copy, readonly, nullable) NSString *extensionIdentifier;
@end
@interface SFSafariViewControllerPrewarmingToken : NSObject
- (void)invalidate;
@end
@interface SFSafariViewControllerDataStore : NSObject
@property (class, nonatomic, readonly) SFSafariViewControllerDataStore *defaultDataStore NS_SWIFT_NAME(default);
- (void)clearWebsiteDataWithCompletionHandler:(void (^_Nullable)(void))completion
    NS_SWIFT_NAME(clearWebsiteData(completionHandler:));
@end
@interface SFAuthenticationSession : NSObject
- (instancetype)initWithURL:(NSURL *)URL
    callbackURLScheme:(nullable NSString *)callbackURLScheme
    completionHandler:(SFAuthenticationCompletionHandler)completionHandler;
- (BOOL)start;
- (void)cancel;
@end
@interface SFContentBlockerState : NSObject
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@end
@interface SFContentBlockerManager : NSObject  // Safari has no extensions here
+ (void)getStateOfContentBlockerWithIdentifier:(NSString *)identifier
    completionHandler:(void (^)(SFContentBlockerState *_Nullable state, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(getStateOfContentBlocker(withIdentifier:completionHandler:));
+ (void)reloadContentBlockerWithIdentifier:(NSString *)identifier
    completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(reloadContentBlocker(withIdentifier:completionHandler:));
@end
@interface SSReadingList : NSObject
+ (nullable SSReadingList *)defaultReadingList NS_SWIFT_NAME(default());
+ (BOOL)supportsURL:(NSURL *)URL;
- (BOOL)addReadingListItemWithURL:(NSURL *)URL
    title:(nullable NSString *)title
    previewText:(nullable NSString *)previewText
    error:(NSError **)error NS_SWIFT_NAME(addItem(with:title:previewText:));
@end
typedef NS_ENUM(NSInteger, SFSafariViewControllerDismissButtonStyle) {
  SFSafariViewControllerDismissButtonStyleDone,
  SFSafariViewControllerDismissButtonStyleClose,
  SFSafariViewControllerDismissButtonStyleCancel,
};
@interface SFSafariViewControllerConfiguration : NSObject <NSCopying>
@property (nonatomic) BOOL entersReaderIfAvailable;
@property (nonatomic) BOOL barCollapsingEnabled;
@property (nonatomic, copy, nullable) SFSafariViewControllerActivityButton *activityButton;
@end
@protocol SFSafariViewControllerDelegate <NSObject>
@optional
- (NSArray<UIActivity *> *)safariViewController:(SFSafariViewController *)controller
                          activityItemsForURL:(NSURL *)URL
                                        title:(nullable NSString *)title;
- (NSArray<NSString *> *)safariViewController:(SFSafariViewController *)controller
                  excludedActivityTypesForURL:(NSURL *)URL
                                        title:(nullable NSString *)title;
- (void)safariViewControllerDidFinish:(SFSafariViewController *)controller;
- (void)safariViewController:(SFSafariViewController *)controller didCompleteInitialLoad:(BOOL)didLoadSuccessfully;
- (void)safariViewController:(SFSafariViewController *)controller initialLoadDidRedirectToURL:(NSURL *)URL;
- (void)safariViewControllerWillOpenInBrowser:(SFSafariViewController *)controller;
@end
@interface SFSafariViewController : UIViewController  // shows the address, not the page
- (instancetype)initWithURL:(NSURL *)URL;
- (instancetype)initWithURL:(NSURL *)URL configuration:(SFSafariViewControllerConfiguration *)configuration;
- (instancetype)initWithURL:(NSURL *)URL entersReaderIfAvailable:(BOOL)entersReaderIfAvailable;
+ (SFSafariViewControllerPrewarmingToken *)prewarmConnectionsToURLs:(NSArray<NSURL *> *)URLs
    NS_SWIFT_NAME(prewarmConnections(to:));
@property (nonatomic, weak, nullable) id<SFSafariViewControllerDelegate> delegate;
@property (nonatomic, readonly, copy) SFSafariViewControllerConfiguration *configuration;
@property (nonatomic, nullable) UIColor *preferredBarTintColor;
@property (nonatomic, nullable) UIColor *preferredControlTintColor;
@property (nonatomic) SFSafariViewControllerDismissButtonStyle dismissButtonStyle;
@end
NS_ASSUME_NONNULL_END
#endif
