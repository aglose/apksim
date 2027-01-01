#ifndef APX_SOCIAL_H
#define APX_SOCIAL_H
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class ACAccount, SLComposeServiceViewController, SLComposeSheetConfigurationItem, SLComposeViewController, SLRequest;
typedef void (^SLComposeSheetConfigurationItemTapHandler)(void);
typedef void (^SLRequestHandler)(NSData *_Nullable responseData, NSHTTPURLResponse *_Nullable urlResponse,
                                 NSError *_Nullable error);
typedef NS_ENUM(NSInteger, SLComposeViewControllerResult) {
  SLComposeViewControllerResultCancelled,
  SLComposeViewControllerResultDone,
};
typedef NS_ENUM(NSInteger, SLRequestMethod) {
  SLRequestMethodGET NS_SWIFT_NAME(GET),
  SLRequestMethodPOST NS_SWIFT_NAME(POST),
  SLRequestMethodDELETE NS_SWIFT_NAME(DELETE),
  SLRequestMethodPUT NS_SWIFT_NAME(PUT),
};
typedef void (^SLComposeViewControllerCompletionHandler)(SLComposeViewControllerResult result);
FOUNDATION_EXPORT NSString *const SLServiceTypeFacebook;
FOUNDATION_EXPORT NSString *const SLServiceTypeTwitter;
FOUNDATION_EXPORT NSString *const SLServiceTypeSinaWeibo;
FOUNDATION_EXPORT NSString *const SLServiceTypeLinkedIn;
FOUNDATION_EXPORT NSString *const SLServiceTypeTencentWeibo;
@interface SLComposeServiceViewController : UIViewController <NSCoding>
- (null_unspecified NSArray *)configurationItems;
- (void)reloadConfigurationItems;
@property (nonatomic, readonly, null_unspecified) NSString *contentText;
@property (nonatomic, copy, null_unspecified) NSString *placeholder;
@property (nonatomic, readonly, null_unspecified) UITextView *textView;
- (void)pushConfigurationViewController:(null_unspecified UIViewController *)viewController;
- (void)popConfigurationViewController;
- (void)presentationAnimationDidFinish;
- (void)didSelectCancel;
- (void)didSelectPost;
- (void)cancel;
@property (nonatomic, null_unspecified) NSNumber *charactersRemaining;
- (BOOL)isContentValid;
- (void)validateContent;
- (null_unspecified UIView *)loadPreviewView;
@property (nonatomic, null_unspecified) UIViewController *autoCompletionViewController;
@end
@interface SLComposeSheetConfigurationItem : NSObject
- (instancetype)init;
@property (nonatomic, copy, null_unspecified) SLComposeSheetConfigurationItemTapHandler tapHandler;
@property (nonatomic, copy, null_unspecified) NSString *title;
@property (nonatomic, copy, null_unspecified) NSString *value;
@property (nonatomic) BOOL valuePending;
@end
@interface SLComposeViewController : UIViewController <NSCoding>
+ (null_unspecified SLComposeViewController *)composeViewControllerForServiceType:(null_unspecified NSString *)serviceType
    NS_SWIFT_NAME(init(forServiceType:));
+ (BOOL)isAvailableForServiceType:(null_unspecified NSString *)serviceType NS_SWIFT_NAME(isAvailable(forServiceType:));
@property (nonatomic, readonly, null_unspecified) NSString *serviceType;
- (BOOL)setInitialText:(null_unspecified NSString *)text;
- (BOOL)addImage:(null_unspecified UIImage *)image NS_SWIFT_NAME(add(_:));
- (BOOL)addURL:(null_unspecified NSURL *)url NS_SWIFT_NAME(add(_:));
- (BOOL)removeAllImages;
- (BOOL)removeAllURLs;
@property (nonatomic, copy, null_unspecified) SLComposeViewControllerCompletionHandler completionHandler;
@end
@interface SLRequest : NSObject
+ (SLRequest *)requestForServiceType:(null_unspecified NSString *)serviceType
    requestMethod:(SLRequestMethod)requestMethod URL:(null_unspecified NSURL *)url
    parameters:(null_unspecified NSDictionary *)parameters
    NS_SWIFT_NAME(init(forServiceType:requestMethod:url:parameters:));
- (void)performRequestWithHandler:(SLRequestHandler)handler NS_SWIFT_NAME(perform(handler:));
@property (nonatomic, null_unspecified) ACAccount *account;
- (null_unspecified NSURLRequest *)preparedURLRequest;
@property (nonatomic, readonly) SLRequestMethod requestMethod;
@property (nonatomic, readonly, null_unspecified) NSURL *URL NS_SWIFT_NAME(url);
@property (nonatomic, readonly, null_unspecified) NSDictionary *parameters;
- (void)addMultipartData:(null_unspecified NSData *)data withName:(null_unspecified NSString *)name
    type:(null_unspecified NSString *)type filename:(null_unspecified NSString *)filename;
@end
NS_ASSUME_NONNULL_END
#endif
