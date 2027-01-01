#ifndef APX_INTENTS_H
#define APX_INTENTS_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, INSiriAuthorizationStatus) {
  INSiriAuthorizationStatusNotDetermined, INSiriAuthorizationStatusRestricted,
  INSiriAuthorizationStatusDenied, INSiriAuthorizationStatusAuthorized,
};
@interface INPreferences : NSObject
+ (INSiriAuthorizationStatus)siriAuthorizationStatus;
+ (void)requestSiriAuthorization:(void (^)(INSiriAuthorizationStatus))handler;
@end

@interface INImage : NSObject
+ (instancetype)imageNamed:(NSString *)name;
+ (instancetype)imageWithImageData:(NSData *)imageData;
+ (instancetype)systemImageNamed:(NSString *)name;
@end

@interface INObject : NSObject
- (instancetype)initWithIdentifier:(nullable NSString *)identifier displayString:(NSString *)display;
- (instancetype)initWithIdentifier:(nullable NSString *)identifier displayString:(NSString *)display
                 pronunciationHint:(nullable NSString *)hint;
- (instancetype)initWithIdentifier:(nullable NSString *)identifier displayString:(NSString *)display
                    subtitleString:(nullable NSString *)subtitle displayImage:(nullable INImage *)image;
- (instancetype)initWithIdentifier:(nullable NSString *)identifier displayString:(NSString *)display
                 pronunciationHint:(nullable NSString *)hint subtitleString:(nullable NSString *)subtitle
                      displayImage:(nullable INImage *)image;
@property(readonly, copy, nullable) NSString *identifier, *pronunciationHint, *subtitleString;
@property(readonly, copy) NSString *displayString;
@property(readonly, nullable) INImage *displayImage;
@end

@interface INObjectCollection<__covariant ObjectType> : NSObject
- (instancetype)initWithItems:(NSArray<ObjectType> *)items;
@property(readonly, copy) NSArray<ObjectType> *allItems;
@end

@interface INSpeakableString : NSObject
- (instancetype)initWithSpokenPhrase:(NSString *)spokenPhrase;
- (instancetype)initWithVocabularyIdentifier:(NSString *)identifier spokenPhrase:(NSString *)phrase
                           pronunciationHint:(nullable NSString *)hint;
@property(readonly, copy, nullable) NSString *vocabularyIdentifier, *pronunciationHint;
@property(readonly, copy) NSString *spokenPhrase;
@end

typedef NS_ENUM(NSInteger, INPersonHandleType) {
  INPersonHandleTypeUnknown, INPersonHandleTypeEmailAddress, INPersonHandleTypePhoneNumber,
};
@interface INPersonHandle : NSObject
- (instancetype)initWithValue:(nullable NSString *)value type:(INPersonHandleType)type;
- (instancetype)initWithValue:(nullable NSString *)value type:(INPersonHandleType)type label:(nullable NSString *)label;
@property(readonly, copy, nullable) NSString *value, *label;
@property(readonly) INPersonHandleType type;
@end

@interface INPerson : NSObject
- (instancetype)initWithPersonHandle:(INPersonHandle *)handle nameComponents:(nullable NSPersonNameComponents *)name
                         displayName:(nullable NSString *)display image:(nullable INImage *)image
                   contactIdentifier:(nullable NSString *)contact customIdentifier:(nullable NSString *)custom;
- (instancetype)initWithPersonHandle:(INPersonHandle *)handle nameComponents:(nullable NSPersonNameComponents *)name
                         displayName:(nullable NSString *)display image:(nullable INImage *)image
                   contactIdentifier:(nullable NSString *)contact customIdentifier:(nullable NSString *)custom isMe:(BOOL)isMe;
@property(readonly) INPersonHandle *personHandle;
@property(readonly, copy, nullable) NSPersonNameComponents *nameComponents;
@property(readonly, copy, nullable) NSString *displayName, *contactIdentifier, *customIdentifier;
@property(readonly, nullable) INImage *image;
@property(readonly) BOOL isMe;
@end

@interface INIntent : NSObject
@property(copy, nullable) NSString *suggestedInvocationPhrase;
- (void)setImage:(nullable INImage *)image forParameterNamed:(NSString *)name;
- (nullable INImage *)imageForParameterNamed:(NSString *)name;
@end

@interface INIntentResponse : NSObject
@property(readonly, nullable) NSUserActivity *userActivity;
@end

NS_SWIFT_NAME(INShortcutReference)
@interface INShortcut : NSObject <NSCopying>
- (nullable instancetype)initWithIntent:(INIntent *)intent;
- (instancetype)initWithUserActivity:(NSUserActivity *)userActivity;
@property(readonly, nullable) INIntent *intent;
@property(readonly, nullable) NSUserActivity *userActivity;
@end

@interface NSUserActivity (INShortcutPhrase)
@property(copy, nullable) NSString *suggestedInvocationPhrase;
@end
@interface INVoiceShortcut : NSObject <NSCopying, NSSecureCoding>
@property(readonly) NSUUID *identifier;
@property(copy, readonly) NSString *invocationPhrase;
@property(copy, readonly) INShortcut *shortcut;
@end
// What the user added in INUIAddVoiceShortcutViewController, kept in the app's data. Nobody listens for the phrases.
@interface INVoiceShortcutCenter : NSObject
@property(class, readonly) INVoiceShortcutCenter *sharedCenter NS_SWIFT_NAME(shared);
- (void)getAllVoiceShortcutsWithCompletion:(void (^)(NSArray<INVoiceShortcut *> *_Nullable voiceShortcuts, NSError *_Nullable error))completionHandler;
- (void)getVoiceShortcutWithIdentifier:(NSUUID *)identifier
                            completion:(void (^)(INVoiceShortcut *_Nullable voiceShortcut, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(getVoiceShortcut(with:completion:));
- (void)setShortcutSuggestions:(NSArray<INShortcut *> *)suggestions;
@end

@interface INParameter : NSObject <NSCopying, NSSecureCoding>  // which value of an interaction a view shows
+ (instancetype)parameterForClass:(Class)aClass keyPath:(NSString *)keyPath NS_SWIFT_NAME(init(for:keyPath:));
@property(copy, readonly) NSString *parameterKeyPath;
@property(readonly) Class parameterClass;
- (void)setIndex:(NSUInteger)index forSubKeyPath:(NSString *)subKeyPath;
- (NSUInteger)indexForSubKeyPath:(NSString *)subKeyPath;
- (BOOL)isEqualToParameter:(INParameter *)parameter;
@end

typedef NS_ENUM(NSInteger, INInteractionDirection) {
  INInteractionDirectionUnspecified, INInteractionDirectionOutgoing, INInteractionDirectionIncoming,
};
@interface INInteraction : NSObject
- (instancetype)initWithIntent:(INIntent *)intent response:(nullable INIntentResponse *)response;
@property(readonly) INIntent *intent;
@property(readonly, nullable) INIntentResponse *intentResponse;
@property(copy) NSString *identifier;
@property(copy, nullable) NSString *groupIdentifier;
@property INInteractionDirection direction;
- (void)donateInteractionWithCompletion:(void (^_Nullable)(NSError *_Nullable error))completion;
+ (void)deleteAllInteractionsWithCompletion:(void (^_Nullable)(NSError *_Nullable error))completion;
+ (void)deleteInteractionsWithIdentifiers:(NSArray<NSString *> *)identifiers completion:(void (^_Nullable)(NSError *_Nullable))completion;
+ (void)deleteInteractionsWithGroupIdentifier:(NSString *)groupIdentifier completion:(void (^_Nullable)(NSError *_Nullable))completion;
@end

@interface INSendMessageIntent : INIntent
- (instancetype)initWithRecipients:(nullable NSArray<INPerson *> *)recipients
              outgoingMessageType:(NSInteger)messageType content:(nullable NSString *)content
               speakableGroupName:(nullable INSpeakableString *)group conversationIdentifier:(nullable NSString *)conversation
                      serviceName:(nullable NSString *)service sender:(nullable INPerson *)sender attachments:(nullable NSArray *)attachments;
@property(readonly, copy, nullable) NSArray<INPerson *> *recipients;
@property(readonly) NSInteger outgoingMessageType;
@property(readonly, copy, nullable) NSString *content, *conversationIdentifier, *serviceName;
@property(readonly, nullable) INSpeakableString *speakableGroupName;
@property(readonly, nullable) INPerson *sender;
@property(readonly, copy, nullable) NSArray *attachments;
@end

@interface INMediaItem : NSObject
- (instancetype)initWithIdentifier:(nullable NSString *)identifier title:(nullable NSString *)title
                              type:(NSInteger)type artwork:(nullable INImage *)artwork;
- (instancetype)initWithIdentifier:(nullable NSString *)identifier title:(nullable NSString *)title
                              type:(NSInteger)type artwork:(nullable INImage *)artwork artist:(nullable NSString *)artist;
@property(readonly, copy, nullable) NSString *identifier, *title, *artist;
@property(readonly, nullable) INImage *artwork;
@property(readonly) NSInteger type;
@end

NS_SWIFT_NAME(INMediaDestinationReference)
@interface INMediaDestination : NSObject <NSCopying>
+ (instancetype)library;
+ (instancetype)playlistDestinationWithName:(NSString *)name NS_SWIFT_NAME(playlist(_:));
@property(readonly, copy, nullable) NSString *playlistName;
@property(readonly) NSInteger mediaDestinationType;
@end

@interface INMediaUserContext : NSObject
@property(copy, nullable) NSNumber *numberOfLibraryItems NS_REFINED_FOR_SWIFT;
@property NSInteger subscriptionStatus;
- (void)becomeCurrent;
@end

@interface INPlayMediaIntent : INIntent
- (instancetype)initWithMediaItems:(nullable NSArray<INMediaItem *> *)items mediaContainer:(nullable INMediaItem *)container
                      playShuffled:(nullable NSNumber *)shuffle playbackRepeatMode:(NSInteger)repeat
                    resumePlayback:(nullable NSNumber *)resume playbackQueueLocation:(NSInteger)location
                     playbackSpeed:(nullable NSNumber *)speed mediaSearch:(nullable id)search;
@property(readonly, copy, nullable) NSArray<INMediaItem *> *mediaItems;
@property(readonly, nullable) INMediaItem *mediaContainer;
@property(readonly, copy, nullable) NSNumber *playShuffled NS_REFINED_FOR_SWIFT;
@property(readonly, copy, nullable) NSNumber *playbackSpeed NS_REFINED_FOR_SWIFT;
@property(readonly, copy, nullable) NSNumber *resumePlayback;
@property(readonly) NSInteger playbackRepeatMode, playbackQueueLocation;
@property(readonly, nullable) id mediaSearch;
@end
@interface INAddMediaIntent : INIntent
- (instancetype)initWithMediaItems:(nullable NSArray<INMediaItem *> *)items mediaSearch:(nullable id)search
                  mediaDestination:(nullable INMediaDestination *)destination;
@property(readonly, copy, nullable) NSArray<INMediaItem *> *mediaItems;
@property(readonly, nullable) id mediaSearch;
@property(readonly, nullable) INMediaDestination *mediaDestination;
@end
@interface INSearchForMediaIntent : INIntent
- (instancetype)initWithMediaItems:(nullable NSArray<INMediaItem *> *)items mediaSearch:(nullable id)search;
@property(readonly, copy, nullable) NSArray<INMediaItem *> *mediaItems;
@property(readonly, nullable) id mediaSearch;
@end

@interface INPlayMediaIntentResponse : INIntentResponse
- (instancetype)initWithCode:(NSInteger)code userActivity:(nullable NSUserActivity *)activity;
@property(readonly) NSInteger code;
@property(copy, nullable) NSDictionary *nowPlayingInfo;
@end
@interface INAddMediaIntentResponse : INIntentResponse
- (instancetype)initWithCode:(NSInteger)code userActivity:(nullable NSUserActivity *)activity;
@property(readonly) NSInteger code;
@end
@interface INSearchForMediaIntentResponse : INIntentResponse
- (instancetype)initWithCode:(NSInteger)code userActivity:(nullable NSUserActivity *)activity;
@property(readonly) NSInteger code;
@property(copy, nullable) NSArray<INMediaItem *> *mediaItems;
@end

@interface INIntentResolutionResult : NSObject
+ (instancetype)unsupported;
+ (instancetype)needsValue;
+ (instancetype)notRequired;
@end
@interface INObjectResolutionResult : INIntentResolutionResult
+ (instancetype)successWithResolvedObject:(INObject *)object;
@end
@interface INMediaItemResolutionResult : INIntentResolutionResult
+ (instancetype)successWithResolvedMediaItem:(INMediaItem *)item;
+ (NSArray<__kindof INMediaItemResolutionResult *> *)successesWithResolvedMediaItems:(NSArray<INMediaItem *> *)items;
@end
@interface INPlayMediaMediaItemResolutionResult : INMediaItemResolutionResult
@end
@interface INAddMediaMediaItemResolutionResult : INMediaItemResolutionResult
@end
NS_ASSUME_NONNULL_END
#endif
