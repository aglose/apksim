// App-owned intent values and the unavailable Siri service.
#import <Intents/Intents.h>
#import "ApxSystem_Private.h"

@implementation INPreferences
+ (INSiriAuthorizationStatus)siriAuthorizationStatus { return INSiriAuthorizationStatusRestricted; }
+ (void)requestSiriAuthorization:(void (^)(INSiriAuthorizationStatus))handler {
  apx_gap("Intents: Siri authorization is unavailable");
  ApxOnMain(^{ handler(INSiriAuthorizationStatusRestricted); });
}
@end

@implementation INImage {
  NSString *_name;
  NSData *_data;
  BOOL _system;
}
+ (instancetype)imageNamed:(NSString *)name {
  INImage *image = [self new];
  image->_name = [name copy];
  return image;
}
+ (instancetype)imageWithImageData:(NSData *)data {
  INImage *image = [self new];
  image->_data = [data copy];
  return image;
}
+ (instancetype)systemImageNamed:(NSString *)name {
  INImage *image = [self imageNamed:name];
  image->_system = YES;
  return image;
}
@end

@implementation INObject
- (instancetype)initWithIdentifier:(NSString *)identifier displayString:(NSString *)display {
  return [self initWithIdentifier:identifier displayString:display pronunciationHint:nil];
}
- (instancetype)initWithIdentifier:(NSString *)identifier displayString:(NSString *)display pronunciationHint:(NSString *)hint {
  return [self initWithIdentifier:identifier displayString:display pronunciationHint:hint subtitleString:nil displayImage:nil];
}
- (instancetype)initWithIdentifier:(NSString *)identifier displayString:(NSString *)display subtitleString:(NSString *)subtitle
                      displayImage:(INImage *)image {
  return [self initWithIdentifier:identifier displayString:display pronunciationHint:nil subtitleString:subtitle displayImage:image];
}
- (instancetype)initWithIdentifier:(NSString *)identifier displayString:(NSString *)display pronunciationHint:(NSString *)hint
                    subtitleString:(NSString *)subtitle displayImage:(INImage *)image {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _displayString = [display copy];
    _pronunciationHint = [hint copy];
    _subtitleString = [subtitle copy];
    _displayImage = image;
  }
  return self;
}
@end
@implementation INObjectCollection
- (instancetype)initWithItems:(NSArray *)items {
  if ((self = [super init])) _allItems = [items copy];
  return self;
}
@end
@implementation INSpeakableString
- (instancetype)initWithSpokenPhrase:(NSString *)phrase {
  if ((self = [super init])) _spokenPhrase = [phrase copy];
  return self;
}
- (instancetype)initWithVocabularyIdentifier:(NSString *)identifier spokenPhrase:(NSString *)phrase pronunciationHint:(NSString *)hint {
  if ((self = [self initWithSpokenPhrase:phrase])) {
    _vocabularyIdentifier = [identifier copy];
    _pronunciationHint = [hint copy];
  }
  return self;
}
@end

@implementation INPersonHandle
- (instancetype)initWithValue:(NSString *)value type:(INPersonHandleType)type {
  return [self initWithValue:value type:type label:nil];
}
- (instancetype)initWithValue:(NSString *)value type:(INPersonHandleType)type label:(NSString *)label {
  if ((self = [super init])) { _value = [value copy]; _type = type; _label = [label copy]; }
  return self;
}
@end
@implementation INPerson
- (instancetype)initWithPersonHandle:(INPersonHandle *)handle nameComponents:(NSPersonNameComponents *)name
                         displayName:(NSString *)display image:(INImage *)image
                   contactIdentifier:(NSString *)contact customIdentifier:(NSString *)custom {
  return [self initWithPersonHandle:handle nameComponents:name displayName:display image:image
                  contactIdentifier:contact customIdentifier:custom isMe:NO];
}
- (instancetype)initWithPersonHandle:(INPersonHandle *)handle nameComponents:(NSPersonNameComponents *)name
                         displayName:(NSString *)display image:(INImage *)image
                   contactIdentifier:(NSString *)contact customIdentifier:(NSString *)custom isMe:(BOOL)isMe {
  if ((self = [super init])) {
    _personHandle = handle;
    _nameComponents = [name copy];
    _displayName = [display copy];
    _image = image;
    _contactIdentifier = [contact copy];
    _customIdentifier = [custom copy];
    _isMe = isMe;
  }
  return self;
}
@end
@implementation INIntent {
  NSMutableDictionary *_images;
}
- (instancetype)init {
  if ((self = [super init])) _images = [NSMutableDictionary dictionary];
  return self;
}
- (void)setImage:(INImage *)image forParameterNamed:(NSString *)name { _images[name] = image; }
- (INImage *)imageForParameterNamed:(NSString *)name { return _images[name]; }
@end
@interface INIntentResponse ()
@property(readwrite) NSUserActivity *userActivity;
@end
@implementation INIntentResponse
@end
@implementation INShortcut
- (instancetype)initWithIntent:(INIntent *)intent {
  if (!intent) return nil;
  if ((self = [super init])) _intent = intent;
  return self;
}
- (instancetype)initWithUserActivity:(NSUserActivity *)activity {
  if ((self = [super init])) _userActivity = activity;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }  // nothing changes it
@end

static void unavailable(void (^completion)(NSError *)) {
  apx_gap("Intents: no interaction donation service");
  if (completion) ApxOnMain(^{
    completion([NSError errorWithDomain:NSCocoaErrorDomain code:NSFeatureUnsupportedError
                               userInfo:@{NSLocalizedDescriptionKey: @"Siri is unavailable"}]);
  });
}
@implementation INInteraction
- (instancetype)initWithIntent:(INIntent *)intent response:(INIntentResponse *)response {
  if ((self = [super init])) {
    _identifier = [[NSUUID UUID] UUIDString];
    _intent = intent;
    _intentResponse = response;
  }
  return self;
}
- (void)donateInteractionWithCompletion:(void (^)(NSError *))completion { unavailable(completion); }
+ (void)deleteAllInteractionsWithCompletion:(void (^)(NSError *))completion { unavailable(completion); }
+ (void)deleteInteractionsWithIdentifiers:(NSArray *)identifiers completion:(void (^)(NSError *))completion { unavailable(completion); }
+ (void)deleteInteractionsWithGroupIdentifier:(NSString *)identifier completion:(void (^)(NSError *))completion { unavailable(completion); }
@end
@implementation INSendMessageIntent
- (instancetype)initWithRecipients:(NSArray *)recipients outgoingMessageType:(NSInteger)messageType content:(NSString *)content
               speakableGroupName:(INSpeakableString *)group conversationIdentifier:(NSString *)conversation
                      serviceName:(NSString *)service sender:(INPerson *)sender attachments:(NSArray *)attachments {
  if ((self = [super init])) {
    _recipients = [recipients copy];
    _outgoingMessageType = messageType;
    _content = [content copy];
    _speakableGroupName = group;
    _conversationIdentifier = [conversation copy];
    _serviceName = [service copy];
    _sender = sender;
    _attachments = [attachments copy];
  }
  return self;
}
@end

@implementation INMediaItem
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title type:(NSInteger)type artwork:(INImage *)artwork {
  return [self initWithIdentifier:identifier title:title type:type artwork:artwork artist:nil];
}
- (instancetype)initWithIdentifier:(NSString *)identifier title:(NSString *)title type:(NSInteger)type
                           artwork:(INImage *)artwork artist:(NSString *)artist {
  if ((self = [super init])) {
    _identifier = [identifier copy];
    _title = [title copy];
    _artist = [artist copy];
    _artwork = artwork;
    _type = type;
  }
  return self;
}
@end
@implementation INMediaDestination
+ (instancetype)library {
  INMediaDestination *destination = [self new];
  destination->_mediaDestinationType = 1;
  return destination;
}
+ (instancetype)playlistDestinationWithName:(NSString *)name {
  INMediaDestination *destination = [self new];
  destination->_mediaDestinationType = 2;
  destination->_playlistName = [name copy];
  return destination;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
@end
@implementation INMediaUserContext
- (void)becomeCurrent { apx_gap("Intents: no media context service"); }
@end
@implementation INPlayMediaIntent
- (instancetype)initWithMediaItems:(NSArray *)items mediaContainer:(INMediaItem *)container playShuffled:(NSNumber *)shuffle
                playbackRepeatMode:(NSInteger)repeat resumePlayback:(NSNumber *)resume playbackQueueLocation:(NSInteger)location
                     playbackSpeed:(NSNumber *)speed mediaSearch:(id)search {
  if ((self = [super init])) {
    _mediaItems = [items copy];
    _mediaContainer = container;
    _playShuffled = [shuffle copy];
    _playbackRepeatMode = repeat;
    _resumePlayback = [resume copy];
    _playbackQueueLocation = location;
    _playbackSpeed = [speed copy];
    _mediaSearch = search;
  }
  return self;
}
@end
@implementation INAddMediaIntent
- (instancetype)initWithMediaItems:(NSArray *)items mediaSearch:(id)search mediaDestination:(INMediaDestination *)destination {
  if ((self = [super init])) {
    _mediaItems = [items copy];
    _mediaSearch = search;
    _mediaDestination = destination;
  }
  return self;
}
@end
@implementation INSearchForMediaIntent
- (instancetype)initWithMediaItems:(NSArray *)items mediaSearch:(id)search {
  if ((self = [super init])) { _mediaItems = [items copy]; _mediaSearch = search; }
  return self;
}
@end

#define MEDIA_RESPONSE(NAME) \
@implementation NAME \
- (instancetype)initWithCode:(NSInteger)code userActivity:(NSUserActivity *)activity { \
  if ((self = [super init])) { _code = code; self.userActivity = activity; } \
  return self; \
} \
@end
MEDIA_RESPONSE(INPlayMediaIntentResponse)
MEDIA_RESPONSE(INAddMediaIntentResponse)
MEDIA_RESPONSE(INSearchForMediaIntentResponse)

@implementation INIntentResolutionResult {
  NSString *_outcome;
  id _value;
}
+ (instancetype)_apxOutcome:(NSString *)outcome value:(id)value {
  INIntentResolutionResult *result = [self new];
  result->_outcome = outcome;
  result->_value = value;
  return result;
}
+ (instancetype)unsupported { return [self _apxOutcome:@"unsupported" value:nil]; }
+ (instancetype)needsValue { return [self _apxOutcome:@"needsValue" value:nil]; }
+ (instancetype)notRequired { return [self _apxOutcome:@"notRequired" value:nil]; }
@end
@implementation INObjectResolutionResult
+ (instancetype)successWithResolvedObject:(INObject *)object { return [self _apxOutcome:@"success" value:object]; }
@end
@implementation INMediaItemResolutionResult
+ (instancetype)successWithResolvedMediaItem:(INMediaItem *)item { return [self _apxOutcome:@"success" value:item]; }
+ (NSArray *)successesWithResolvedMediaItems:(NSArray *)items {
  NSMutableArray *results = [NSMutableArray array];
  for (INMediaItem *item in items) [results addObject:[self successWithResolvedMediaItem:item]];
  return results;
}
@end
@implementation INPlayMediaMediaItemResolutionResult
@end
@implementation INAddMediaMediaItemResolutionResult
@end
