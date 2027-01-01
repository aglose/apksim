#ifndef APX_UICONVERSATIONCONTEXT_H
#define APX_UICONVERSATIONCONTEXT_H
#import <UIKit/UITextField.h>
#import <UIKit/UITextView.h>
NS_ASSUME_NONNULL_BEGIN
// What a text field or view that answers a message knows of the conversation, for replies that a keyboard suggests.
// The keyboard here suggests none.
@class NSPersonNameComponents;
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIConversationContext.Entry)
@interface UIConversationEntry : NSObject
@property(nonatomic, copy) NSString *text;
@property(nonatomic, copy) NSString *senderIdentifier;
@property(nonatomic, copy) NSDate *sentDate;
@property(nonatomic, copy) NSString *entryIdentifier;
@property(nonatomic, copy, nullable) NSString *replyThreadIdentifier;
@property(nonatomic, copy) NSSet<NSString *> *primaryRecipientIdentifiers;
@end
NS_SWIFT_UI_ACTOR
@interface UIConversationContext : NSObject
@property(nonatomic, copy) NSString *threadIdentifier;
@property(nonatomic, copy) NSArray<UIConversationEntry *> *entries;
@property(nonatomic, copy) NSSet<NSString *> *selfIdentifiers;
@property(nonatomic, copy) NSSet<NSString *> *responsePrimaryRecipientIdentifiers;
@property(nonatomic, copy) NSDictionary<NSString *, NSPersonNameComponents *> *participantNameByIdentifier;
@end
// UNDOCUMENTED: the numbers of these two.
typedef NS_ENUM(NSInteger, UIMailConversationEntryKind) {
  UIMailConversationEntryKindNone, UIMailConversationEntryKindPersonal, UIMailConversationEntryKindPromotion,
  UIMailConversationEntryKindSocial, UIMailConversationEntryKindTransaction, UIMailConversationEntryKindNews
} NS_SWIFT_NAME(UIMailConversationEntry.Kind);
typedef NS_ENUM(NSInteger, UIMessageConversationEntryDataKind) {
  UIMessageConversationEntryDataKindText, UIMessageConversationEntryDataKindAttachment, UIMessageConversationEntryDataKindOther
} NS_SWIFT_NAME(UIMessageConversationEntry.DataKind);
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIMailConversationContext.MailEntry)
@interface UIMailConversationEntry : UIConversationEntry
@property(nonatomic) UIMailConversationEntryKind kind;
@property(nonatomic, copy) NSSet<NSString *> *responseSecondaryRecipientIdentifiers;
@end
NS_SWIFT_UI_ACTOR
@interface UIMailConversationContext : UIConversationContext
@property(nonatomic, copy) NSString *responseSubject;
@property(nonatomic) BOOL responseHasCustomSignature;
@property(nonatomic, copy) NSSet<NSString *> *responseSecondaryRecipientIdentifiers;
@end
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(UIMessageConversationContext.MessageEntry)
@interface UIMessageConversationEntry : UIConversationEntry
@property(nonatomic) UIMessageConversationEntryDataKind dataKind;
@property(nonatomic) BOOL wasSentBySelf;
@end
NS_SWIFT_UI_ACTOR
@interface UIMessageConversationContext : UIConversationContext
@property(nonatomic, getter=isJunk) BOOL junk NS_SWIFT_NAME(isJunk);
@end
NS_SWIFT_UI_ACTOR
@interface UIInputSuggestion : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end
NS_SWIFT_UI_ACTOR
@interface UISmartReplySuggestion : UIInputSuggestion
@property(nonatomic, copy, readonly) NSString *smartReply;
@end
NS_SWIFT_UI_ACTOR
@interface UIPhotoSearchSuggestion : UIInputSuggestion
@property(nonatomic, copy, readonly) NSArray<NSString *> *whoValues;
@property(nonatomic, copy, readonly) NSArray<NSString *> *whatValues;
@property(nonatomic, copy, readonly) NSArray<NSString *> *whereValues;
@property(nonatomic, copy, readonly) NSArray<NSString *> *whenValues;
@end
@interface UITextView (UIConversationContext)
@property(nonatomic, strong, nullable) UIConversationContext *conversationContext;
@end
@interface UITextField (UIConversationContext)
@property(nonatomic, strong, nullable) UIConversationContext *conversationContext;
@end
NS_ASSUME_NONNULL_END
#endif
