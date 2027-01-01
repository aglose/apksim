#import <MessageUI/MessageUI.h>
#include "apx.h"

NSErrorDomain const MFMailComposeErrorDomain = @"MFMailComposeErrorDomain";
NSString *const MFMessageComposeViewControllerTextMessageAvailabilityDidChangeNotification =
    @"MFMessageComposeViewControllerTextMessageAvailabilityDidChangeNotification";
NSString *const MFMessageComposeViewControllerTextMessageAvailabilityKey =
    @"MFMessageComposeViewControllerTextMessageAvailabilityKey";
NSString *const MFMessageComposeViewControllerAttachmentURL = @"MFMessageComposeViewControllerAttachmentURL",
                *const MFMessageComposeViewControllerAttachmentAlternateFilename =
                    @"MFMessageComposeViewControllerAttachmentAlternateFilename";

// Without an account there is no controller: init gives nil on iOS too.
@implementation MFMailComposeViewController
+ (BOOL)canSendMail { return NO; }
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
  apx_log("MFMailComposeViewController is nil: canSendMail is NO");
  return nil;
}
- (instancetype)init { return [self initWithNibName:nil bundle:nil]; }
- (void)setSubject:(NSString *)subject {}
- (void)setToRecipients:(NSArray *)recipients {}
- (void)setCcRecipients:(NSArray *)recipients {}
- (void)setBccRecipients:(NSArray *)recipients {}
- (void)setMessageBody:(NSString *)body isHTML:(BOOL)html {}
- (void)addAttachmentData:(NSData *)attachment mimeType:(NSString *)type fileName:(NSString *)name {}
- (void)setPreferredSendingEmailAddress:(NSString *)address {}
- (void)insertCollaborationItemProvider:(NSItemProvider *)provider completionHandler:(void (^)(BOOL))completion { completion(NO); }
@end
@implementation MFMailDraft
- (instancetype)initWithSubject:(NSString *)subject body:(NSAttributedString *)body from:(NSString *)from to:(NSArray<NSString *> *)to cc:(NSArray<NSString *> *)cc {
  if ((self = [super init])) _subject = [subject copy] ?: @"", _body = [body copy] ?: [NSAttributedString new], _from = [from copy], _to = [to copy] ?: @[], _cc = [cc copy] ?: @[];
  return self;
}
@end
@implementation MFMessageComposeViewController
+ (BOOL)canSendText { return NO; }
+ (BOOL)canSendSubject { return NO; }
+ (BOOL)canSendAttachments { return NO; }
+ (BOOL)isSupportedAttachmentUTI:(NSString *)uti { return NO; }
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
  apx_log("MFMessageComposeViewController is nil: canSendText is NO");
  return nil;
}
- (instancetype)init { return [self initWithNibName:nil bundle:nil]; }
- (NSArray<NSDictionary *> *)attachments { return nil; }
- (void)disableUserAttachments {}
- (BOOL)insertCollaborationItemProvider:(NSItemProvider *)provider { return NO; }
- (void)setUPIVerificationCodeSendCompletion:(void (^)(BOOL))completion { completion(NO); }
- (BOOL)addAttachmentURL:(NSURL *)url withAlternateFilename:(NSString *)name { return NO; }
- (BOOL)addAttachmentData:(NSData *)data typeIdentifier:(NSString *)uti filename:(NSString *)name { return NO; }
@end
