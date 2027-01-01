#ifndef APX_MESSAGEUI_H
#define APX_MESSAGEUI_H
#import <UIKit/UIKit.h>
// This phone has no mail account and no SIM card: canSendMail and canSendText are NO, and the controllers have nothing
// to show.
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const MFMailComposeErrorDomain;
typedef NS_ENUM(NSInteger, MFMailComposeResult) {
  MFMailComposeResultCancelled,
  MFMailComposeResultSaved,
  MFMailComposeResultSent,
  MFMailComposeResultFailed,
};
typedef NS_ENUM(NSInteger, MFMailComposeErrorCode) {
  MFMailComposeErrorCodeSaveFailed,
  MFMailComposeErrorCodeSendFailed
};
typedef NS_ENUM(NSInteger, MFMailComposeControllerDeferredAction) {
  MFMailComposeControllerDeferredActionAddMissingRecipients,
  MFMailComposeControllerDeferredActionAdjustInsertionPoint,
  MFMailComposeControllerDeferredActionNone,
};
@class MFMailComposeViewController, MFMessageComposeViewController;
@protocol MFMailComposeViewControllerDelegate <NSObject>
@optional
- (void)mailComposeController:(MFMailComposeViewController *)controller
          didFinishWithResult:(MFMailComposeResult)result
                        error:(nullable NSError *)error;
@end
@interface MFMailComposeViewController : UINavigationController
+ (BOOL)canSendMail;
@property (nonatomic, weak, nullable) id<MFMailComposeViewControllerDelegate> mailComposeDelegate;
- (void)setSubject:(NSString *)subject;
- (void)setToRecipients:(nullable NSArray<NSString *> *)toRecipients;
- (void)setCcRecipients:(nullable NSArray<NSString *> *)ccRecipients;
- (void)setBccRecipients:(nullable NSArray<NSString *> *)bccRecipients;
- (void)setMessageBody:(NSString *)body isHTML:(BOOL)isHTML;
- (void)addAttachmentData:(NSData *)attachment mimeType:(NSString *)mimeType fileName:(NSString *)filename;
- (void)setPreferredSendingEmailAddress:(NSString *)emailAddress;
- (void)insertCollaborationItemProvider:(NSItemProvider *)itemProvider
                      completionHandler:(void (^)(BOOL inserted))completionHandler;
@end
// The text and the addresses of a mail that is not sent yet.
@interface MFMailDraft : NSObject
- (instancetype)initWithSubject:(NSString *)subject body:(NSAttributedString *)body from:(NSString *)from to:(NSArray<NSString *> *)to cc:(NSArray<NSString *> *)cc;
@property (nonatomic, readonly) NSString *subject;
@property (nonatomic, readonly) NSAttributedString *body;
@property (nonatomic, readonly, nullable) NSString *from;
@property (nonatomic, readonly) NSArray<NSString *> *to, *cc;
@end
typedef NS_ENUM(NSInteger, MessageComposeResult) {
  MessageComposeResultCancelled,
  MessageComposeResultSent,
  MessageComposeResultFailed,
};
FOUNDATION_EXPORT NSString *const MFMessageComposeViewControllerTextMessageAvailabilityDidChangeNotification;
FOUNDATION_EXPORT NSString *const MFMessageComposeViewControllerTextMessageAvailabilityKey;
FOUNDATION_EXPORT NSString *const MFMessageComposeViewControllerAttachmentURL,
    *const MFMessageComposeViewControllerAttachmentAlternateFilename;
@protocol MFMessageComposeViewControllerDelegate <NSObject>
- (void)messageComposeViewController:(MFMessageComposeViewController *)controller
                 didFinishWithResult:(MessageComposeResult)result;
@end
@interface MFMessageComposeViewController : UINavigationController
+ (BOOL)canSendText;
+ (BOOL)canSendSubject;
+ (BOOL)canSendAttachments;
+ (BOOL)isSupportedAttachmentUTI:(NSString *)uti;
@property (nonatomic, weak, nullable) id<MFMessageComposeViewControllerDelegate> messageComposeDelegate;
@property (nonatomic, copy, nullable) NSArray<NSString *> *recipients;
@property (nonatomic, copy, nullable) NSString *body;
@property (nonatomic, copy, nullable) NSString *subject;
@property (nonatomic, copy, readonly, nullable) NSArray<NSDictionary *> *attachments;
- (void)disableUserAttachments;
- (BOOL)insertCollaborationItemProvider:(NSItemProvider *)itemProvider;
- (void)setUPIVerificationCodeSendCompletion:(void (^)(BOOL didSend))completion;
- (BOOL)addAttachmentURL:(NSURL *)attachmentURL withAlternateFilename:(nullable NSString *)alternateFilename;
- (BOOL)addAttachmentData:(NSData *)attachmentData typeIdentifier:(NSString *)uti filename:(NSString *)filename;
@end
NS_ASSUME_NONNULL_END
#endif
