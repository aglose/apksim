#pragma once
#import <Foundation/Foundation.h>
// The app's own index, in its container: what is put there is found by the app's queries. The system shows it nowhere.
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString *const CSIndexErrorDomain, *const CSSearchQueryErrorDomain;
typedef NS_ENUM(NSInteger, CSIndexErrorCode) {
  CSIndexErrorCodeUnknownError = -1, CSIndexErrorCodeIndexUnavailableError = -1000, CSIndexErrorCodeInvalidItemError = -1001,
  CSIndexErrorCodeInvalidClientStateError = -1002, CSIndexErrorCodeRemoteConnectionError = -1003,
  CSIndexErrorCodeQuotaExceeded = -1004, CSIndexErrorCodeIndexingUnsupported = -1005,
};
typedef NS_ENUM(NSInteger, CSSearchQueryErrorCode) {
  CSSearchQueryErrorCodeUnknown = -2000, CSSearchQueryErrorCodeIndexUnreachable = -2001,
  CSSearchQueryErrorCodeInvalidQuery = -2002, CSSearchQueryErrorCodeCancelled = -2003,
};
FOUNDATION_EXPORT NSString *const CSSearchableItemActionType, *const CSSearchableItemActivityIdentifier;
@interface CSCustomAttributeKey : NSObject <NSCopying>
- (nullable instancetype)initWithKeyName:(NSString *)keyName;
- (nullable instancetype)initWithKeyName:(NSString *)keyName searchable:(BOOL)searchable
                     searchableByDefault:(BOOL)searchableByDefault unique:(BOOL)unique multiValued:(BOOL)multiValued;
@property (readonly, copy) NSString *keyName;
@property (readonly, getter=isSearchable) BOOL searchable;
@property (readonly, getter=isSearchableByDefault) BOOL searchableByDefault;
@property (readonly, getter=isUnique) BOOL unique;
@property (readonly, getter=isMultiValued) BOOL multiValued;
@end
// Somebody whom an item is from or for. The handles are addresses or numbers, and the identifier says which: a property key of Contacts.
@interface CSPerson : NSObject <NSSecureCoding, NSCopying>
- (instancetype)initWithDisplayName:(nullable NSString *)displayName handles:(NSArray<NSString *> *)handles handleIdentifier:(NSString *)handleIdentifier;
@property (readonly, nullable) NSString *displayName;
@property (readonly) NSArray<NSString *> *handles;
@property (readonly) NSString *handleIdentifier;
@property (copy, nullable) NSString *contactIdentifier;
@end
@interface CSSearchableItemAttributeSet : NSObject <NSCopying>
@property (copy, nullable) NSArray<CSPerson *> *authors, *primaryRecipients, *additionalRecipients, *hiddenAdditionalRecipients;
- (void)setValue:(nullable id<NSSecureCoding>)value forCustomKey:(CSCustomAttributeKey *)key;
- (nullable id<NSSecureCoding>)valueForCustomKey:(CSCustomAttributeKey *)key;
- (instancetype)initWithItemContentType:(NSString *)type;
- (instancetype)initWithContentType:(id)type;
@property (copy, nullable) NSString *title, *displayName, *contentDescription, *contentType, *path, *subject, *theme,
    *identifier, *kind, *creator, *comment, *copyright, *relatedUniqueIdentifier, *weakRelatedUniqueIdentifier, *domainIdentifier,
    *textContent, *accountIdentifier, *headline, *instructions, *city, *country, *stateOrProvince, *namedLocation,
    *thoroughfare, *subThoroughfare, *postalCode, *fullyFormattedAddress, *album, *artist, *composer, *lyricist, *musicalGenre,
    *genre, *director, *producer, *information, *version, *role, *rights, *containerTitle, *containerDisplayName,
    *containerIdentifier;
@property (copy, nullable) NSArray<NSString *> *keywords, *alternateNames, *contentTypeTree, *authorNames, *authorEmailAddresses,
    *recipientNames, *recipientEmailAddresses, *emailAddresses, *phoneNumbers, *contributors, *publishers, *organizations,
    *projects, *performers, *participants, *editors, *audiences, *languages, *contactKeywords, *mediaTypes;
@property (copy, nullable) NSDate *metadataModificationDate, *contentCreationDate, *contentModificationDate, *downloadedDate,
    *lastUsedDate, *addedDate, *startDate, *endDate, *dueDate, *completionDate, *timestamp, *recordingDate;
@property (copy, nullable) NSArray<NSDate *> *importantDates;
@property (strong, nullable) NSNumber *rankingHint, *duration, *fileSize, *pageCount, *pixelWidth, *pixelHeight, *latitude,
    *longitude, *altitude, *rating, *playCount, *allDay, *userCreated, *userOwned, *userCurated, *supportsPhoneCall,
    *supportsNavigation, *containerOrder;
@property (copy, nullable) NSData *thumbnailData;
@property (copy, nullable) NSURL *contentURL, *thumbnailURL;
@end
@interface CSSearchableItem : NSObject <NSCopying>
- (instancetype)initWithUniqueIdentifier:(nullable NSString *)identifier domainIdentifier:(nullable NSString *)domain
                           attributeSet:(CSSearchableItemAttributeSet *)attributes;
@property (copy) NSString *uniqueIdentifier;
@property (nullable, copy) NSString *domainIdentifier;
@property (strong) CSSearchableItemAttributeSet *attributeSet;
@property (nullable, copy) NSDate *expirationDate;
@end
typedef void (^ApxIndexCompletion)(NSError *_Nullable);
@class CSSearchableIndex;
@protocol CSSearchableIndexDelegate <NSObject>  // asked by the control command `spotlight reindex`: nothing here loses an index
- (void)searchableIndex:(CSSearchableIndex *)index
    reindexAllSearchableItemsWithAcknowledgementHandler:(void (^)(void))acknowledgementHandler;
- (void)searchableIndex:(CSSearchableIndex *)index
    reindexSearchableItemsWithIdentifiers:(NSArray<NSString *> *)identifiers
                   acknowledgementHandler:(void (^)(void))acknowledgementHandler;
@end
@interface CSSearchableIndex : NSObject
- (instancetype)initWithName:(NSString *)name;
- (instancetype)initWithName:(NSString *)name protectionClass:(nullable NSFileProtectionType)protectionClass;
@property (weak, nullable) id<CSSearchableIndexDelegate> indexDelegate;
@property (nullable, readonly, copy) NSFileProtectionType protectionClass;
- (void)beginIndexBatch;
- (void)endIndexBatchWithClientState:(NSData *)clientState completionHandler:(nullable ApxIndexCompletion)done;
- (void)fetchLastClientStateWithCompletionHandler:(void (^)(NSData *_Nullable clientState, NSError *_Nullable error))completionHandler;
+ (instancetype)defaultSearchableIndex;
+ (BOOL)isIndexingAvailable;
- (void)indexSearchableItems:(NSArray<CSSearchableItem *> *)items completionHandler:(nullable ApxIndexCompletion)done;
- (void)deleteSearchableItemsWithIdentifiers:(NSArray<NSString *> *)identifiers completionHandler:(nullable ApxIndexCompletion)done;
- (void)deleteSearchableItemsWithDomainIdentifiers:(NSArray<NSString *> *)domains completionHandler:(nullable ApxIndexCompletion)done;
- (void)deleteAllSearchableItemsWithCompletionHandler:(nullable ApxIndexCompletion)done;
@end
@interface CSSearchQueryContext : NSObject <NSCopying>
@property (copy) NSArray<NSString *> *fetchAttributes, *filterQueries;
@property (copy, nullable) NSString *keyboardLanguage;
@property NSInteger sourceOptions;
@end
@interface CSSearchQuery : NSObject
- (instancetype)initWithQueryString:(NSString *)queryString queryContext:(nullable CSSearchQueryContext *)queryContext;
- (instancetype)initWithQueryString:(NSString *)queryString attributes:(nullable NSArray<NSString *> *)attributes;
@property (readonly, getter=isCancelled) BOOL cancelled;
@property (readonly) NSUInteger foundItemCount;
@property (copy, nullable) void (^foundItemsHandler)(NSArray<CSSearchableItem *> *items);
@property (copy, nullable) void (^completionHandler)(NSError *_Nullable error);
@property (copy) NSArray<NSFileProtectionType> *protectionClasses;
- (void)start;
- (void)cancel;
@end
// A text in the languages that it is given in: the one of the app, else English, else any.
@interface CSLocalizedString : NSString
- (instancetype)initWithLocalizedStrings:(NSDictionary *)localizedStrings;
- (NSString *)localizedString;
@end
// UNDOCUMENTED: the numbers of both.
typedef NS_ENUM(NSInteger, CSSuggestionKind) { CSSuggestionKindNone, CSSuggestionKindCustom, CSSuggestionKindDefault } NS_SWIFT_NAME(CSSuggestion.SuggestionKind);
typedef NS_ENUM(NSInteger, CSUserInteraction) {
  CSUserInteractionDefault, CSUserInteractionSelect = CSUserInteractionDefault, CSUserInteractionFocus,
} NS_SWIFT_NAME(CSUserQuery.UserInteractionKind);
FOUNDATION_EXPORT NSString *const CSSuggestionHighlightAttributeName;  // of the letters that were typed
@interface CSSuggestion : NSObject <NSSecureCoding, NSCopying>
@property (readonly) NSAttributedString *localizedAttributedSuggestion;
@property (readonly) CSSuggestionKind suggestionKind;
- (NSComparisonResult)compare:(CSSuggestion *)other;
- (NSComparisonResult)compareByRank:(CSSuggestion *)other;
@end
@interface CSUserQueryContext : CSSearchQueryContext
+ (CSUserQueryContext *)userQueryContext;
+ (CSUserQueryContext *)userQueryContextWithCurrentSuggestion:(nullable CSSuggestion *)currentSuggestion;
@property (nonatomic) BOOL enableRankedResults;
@property (nonatomic) BOOL disableSemanticSearch;  // there is none
@property (nonatomic) NSInteger maxResultCount, maxSuggestionCount, maxRankedResultCount;
@end
// Finds the items that have a word for every word that was typed: the last one may go on. Suggestions are words of the app's items.
@interface CSUserQuery : CSSearchQuery
- (instancetype)initWithUserQueryString:(nullable NSString *)userQueryString userQueryContext:(nullable CSUserQueryContext *)userQueryContext;
@property (readonly) NSInteger foundSuggestionCount;
@property (copy, nullable) void (^foundSuggestionsHandler)(NSArray<CSSuggestion *> *suggestions);
+ (void)prepare;
+ (void)prepareProtectionClasses:(NSArray<NSFileProtectionType> *)protectionClasses;
- (void)userEngagedWithItem:(CSSearchableItem *)item visibleItems:(NSArray<CSSearchableItem *> *)visibleItems userInteractionType:(CSUserInteraction)userInteractionType NS_SWIFT_NAME(userEngaged(_:visibleItems:interaction:));
- (void)userEngagedWithSuggestion:(CSSuggestion *)suggestion visibleSuggestions:(NSArray<CSSuggestion *> *)visibleSuggestions userInteractionType:(CSUserInteraction)userInteractionType NS_SWIFT_NAME(userEngaged(_:visibleSuggestions:interaction:));
@end
// ---- Extensions: they run inside the app, when the control command `spotlight` asks for it ----
@interface CSIndexExtensionRequestHandler : NSObject <NSExtensionRequestHandling, CSSearchableIndexDelegate>
@end
@interface CSImportExtension : NSObject <NSExtensionRequestHandling>
- (BOOL)updateAttributes:(CSSearchableItemAttributeSet *)attributes forFileAtURL:(NSURL *)contentURL error:(NSError *_Nullable *_Nullable)error
    NS_SWIFT_NAME(update(_:forFileAt:));
@end
@interface CSSearchableIndexDescription : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly, nullable) NSFileProtectionType protectionClass;
@end
NS_ASSUME_NONNULL_END
