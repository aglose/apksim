// An app's file provider: its domains, which are kept, and what the system does with it. The provider is an extension of the app and runs in the app's
// process. There is no Files app: what asks for a file is a coordinated read, or the app itself. UNDOCUMENTED: the numbers of the enums, in the order of the documentation.
#ifndef APX_FILEPROVIDER_H
#define APX_FILEPROVIDER_H
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *NSFileProviderItemIdentifier NS_EXTENSIBLE_STRING_ENUM;
typedef NSString *NSFileProviderDomainIdentifier NS_EXTENSIBLE_STRING_ENUM;
typedef NSData *NSFileProviderPage NS_TYPED_EXTENSIBLE_ENUM;
typedef NSData *NSFileProviderSyncAnchor NS_TYPED_EXTENSIBLE_ENUM;
FOUNDATION_EXPORT NSFileProviderItemIdentifier const NSFileProviderRootContainerItemIdentifier NS_SWIFT_NAME(NSFileProviderItemIdentifier.rootContainer),
    NSFileProviderWorkingSetContainerItemIdentifier NS_SWIFT_NAME(NSFileProviderItemIdentifier.workingSet),
    NSFileProviderTrashContainerItemIdentifier NS_SWIFT_NAME(NSFileProviderItemIdentifier.trashContainer);
FOUNDATION_EXPORT NSFileProviderPage const NSFileProviderInitialPageSortedByName NS_SWIFT_NAME(NSFileProviderPage.initialPageSortedByName),
    NSFileProviderInitialPageSortedByDate NS_SWIFT_NAME(NSFileProviderPage.initialPageSortedByDate);

FOUNDATION_EXPORT NSErrorDomain const NSFileProviderErrorDomain;
FOUNDATION_EXPORT NSString *const NSFileProviderErrorCollidingItemKey, *const NSFileProviderErrorItemKey, *const NSFileProviderErrorNonExistentItemIdentifierKey;
typedef NS_ERROR_ENUM(NSFileProviderErrorDomain, NSFileProviderErrorCode) {
  NSFileProviderErrorNotAuthenticated = -1000, NSFileProviderErrorFilenameCollision, NSFileProviderErrorSyncAnchorExpired,
  NSFileProviderErrorPageExpired = NSFileProviderErrorSyncAnchorExpired, NSFileProviderErrorInsufficientQuota, NSFileProviderErrorServerUnreachable,
  NSFileProviderErrorNoSuchItem, NSFileProviderErrorDirectoryNotEmpty, NSFileProviderErrorProviderNotFound, NSFileProviderErrorProviderTranslocated,
  NSFileProviderErrorOlderExtensionVersionRunning, NSFileProviderErrorNewerExtensionVersionFound, NSFileProviderErrorCannotSynchronize,
  NSFileProviderErrorNonEvictableChildren, NSFileProviderErrorUnsyncedEdits, NSFileProviderErrorNonEvictable, NSFileProviderErrorDeletionRejected,
  NSFileProviderErrorVersionNoLongerAvailable, NSFileProviderErrorDomainDisabled, NSFileProviderErrorExcludedFromSync,
  NSFileProviderErrorApplicationExtensionNotFound, NSFileProviderErrorProviderDomainNotFound, NSFileProviderErrorProviderDomainTemporarilyUnavailable,
  NSFileProviderErrorLocalVersionConflictingWithServer
};

// ---- Items ----
typedef NS_OPTIONS(NSUInteger, NSFileProviderItemCapabilities) {
  NSFileProviderItemCapabilitiesAllowsReading = 1 << 0, NSFileProviderItemCapabilitiesAllowsWriting = 1 << 1,
  NSFileProviderItemCapabilitiesAllowsReparenting = 1 << 2, NSFileProviderItemCapabilitiesAllowsRenaming = 1 << 3,
  NSFileProviderItemCapabilitiesAllowsTrashing = 1 << 4, NSFileProviderItemCapabilitiesAllowsDeleting = 1 << 5,
  NSFileProviderItemCapabilitiesAllowsEvicting = 1 << 6, NSFileProviderItemCapabilitiesAllowsExcludingFromSync = 1 << 7,
  NSFileProviderItemCapabilitiesAllowsAddingSubItems = NSFileProviderItemCapabilitiesAllowsWriting,
  NSFileProviderItemCapabilitiesAllowsContentEnumerating = NSFileProviderItemCapabilitiesAllowsReading,
  NSFileProviderItemCapabilitiesAllowsAll = (1 << 7) - 1
};
typedef NS_OPTIONS(NSUInteger, NSFileProviderItemFields) {
  NSFileProviderItemContents = 1 << 0, NSFileProviderItemFilename = 1 << 1, NSFileProviderItemParentItemIdentifier = 1 << 2,
  NSFileProviderItemLastUsedDate = 1 << 3, NSFileProviderItemTagData = 1 << 4, NSFileProviderItemFavoriteRank = 1 << 5,
  NSFileProviderItemCreationDate = 1 << 6, NSFileProviderItemContentModificationDate = 1 << 7, NSFileProviderItemFileSystemFlags = 1 << 8,
  NSFileProviderItemExtendedAttributes = 1 << 9, NSFileProviderItemTypeAndCreator = 1 << 10
};
typedef NS_OPTIONS(NSUInteger, NSFileProviderFileSystemFlags) {
  NSFileProviderFileSystemUserExecutable = 1 << 0, NSFileProviderFileSystemUserReadable = 1 << 1, NSFileProviderFileSystemUserWritable = 1 << 2,
  NSFileProviderFileSystemHidden = 1 << 3, NSFileProviderFileSystemPathExtensionHidden = 1 << 4
};
typedef NS_ENUM(NSInteger, NSFileProviderContentPolicy) {
  NSFileProviderContentPolicyInherited, NSFileProviderContentPolicyDownloadLazily, NSFileProviderContentPolicyDownloadLazilyAndEvictOnRemoteUpdate,
  NSFileProviderContentPolicyDownloadEagerlyAndKeepDownloaded
};
typedef NS_OPTIONS(NSUInteger, NSFileProviderCreateItemOptions) {
  NSFileProviderCreateItemMayAlreadyExist = 1 << 0, NSFileProviderCreateItemDeletionConflicted = 1 << 1
};
typedef NS_OPTIONS(NSUInteger, NSFileProviderDeleteItemOptions) { NSFileProviderDeleteItemRecursive = 1 << 0 };
typedef NS_OPTIONS(NSUInteger, NSFileProviderModifyItemOptions) {
  NSFileProviderModifyItemMayAlreadyExist = 1 << 0, NSFileProviderModifyItemFailOnConflict = 1 << 1,
  NSFileProviderModifyItemIsImmediateUploadRequestByPresentingApplication = 1 << 2
};
@interface NSFileProviderItemVersion : NSObject
@property (class, nonatomic, readonly) NSData *beforeFirstSyncComponent;
@property (nonatomic, readonly) NSData *contentVersion, *metadataVersion;
- (instancetype)initWithContentVersion:(NSData *)contentVersion metadataVersion:(NSData *)metadataVersion;
@end
@protocol NSFileProviderItem <NSObject>
@property (nonatomic, readonly, copy) NSFileProviderItemIdentifier itemIdentifier, parentItemIdentifier;
@property (nonatomic, readonly, copy) NSString *filename;
@optional
@property (nonatomic, readonly, copy) NSString *typeIdentifier;
@property (nonatomic, readonly, copy) UTType *contentType;
@property (nonatomic, readonly) NSFileProviderItemCapabilities capabilities;
@property (nonatomic, readonly) NSFileProviderFileSystemFlags fileSystemFlags;
@property (nonatomic, readonly) NSFileProviderContentPolicy contentPolicy;
@property (nonatomic, readonly, copy, nullable) NSNumber *documentSize, *childItemCount, *favoriteRank;
@property (nonatomic, readonly, copy, nullable) NSDate *creationDate, *contentModificationDate, *lastUsedDate;
@property (nonatomic, readonly, copy, nullable) NSData *tagData;
@property (nonatomic, readonly, strong, nullable) NSData *versionIdentifier;
@property (nonatomic, readonly, strong) NSFileProviderItemVersion *itemVersion;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, NSData *> *extendedAttributes;
@property (nonatomic, readonly, copy, nullable) NSString *symlinkTargetPath;
@property (nonatomic, readonly, getter=isTrashed) BOOL trashed;
@property (nonatomic, readonly, getter=isUploaded) BOOL uploaded;
@property (nonatomic, readonly, getter=isUploading) BOOL uploading;
@property (nonatomic, readonly, getter=isDownloaded) BOOL downloaded;
@property (nonatomic, readonly, getter=isDownloading) BOOL downloading;
@property (nonatomic, readonly, getter=isMostRecentVersionDownloaded) BOOL mostRecentVersionDownloaded;
@property (nonatomic, readonly, getter=isShared) BOOL shared;
@property (nonatomic, readonly, getter=isSharedByCurrentUser) BOOL sharedByCurrentUser;
@property (nonatomic, readonly, copy, nullable) NSError *uploadingError, *downloadingError;
@property (nonatomic, readonly, strong, nullable) NSPersonNameComponents *ownerNameComponents, *mostRecentEditorNameComponents;
@property (nonatomic, readonly, strong, nullable) NSDictionary *userInfo;
@end
typedef id<NSFileProviderItem> NSFileProviderItem;

// ---- Listing them ----
@protocol NSFileProviderEnumerationObserver <NSObject>
- (void)didEnumerateItems:(NSArray<id<NSFileProviderItem>> *)updatedItems;
- (void)finishEnumeratingUpToPage:(nullable NSFileProviderPage)nextPage NS_SWIFT_NAME(finishEnumerating(upTo:));
- (void)finishEnumeratingWithError:(NSError *)error;
@optional
@property (nonatomic, readonly) NSInteger suggestedPageSize;
@end
@protocol NSFileProviderChangeObserver <NSObject>
- (void)didUpdateItems:(NSArray<id<NSFileProviderItem>> *)updatedItems;
- (void)didDeleteItemsWithIdentifiers:(NSArray<NSFileProviderItemIdentifier> *)deletedItemIdentifiers;
- (void)finishEnumeratingChangesUpToSyncAnchor:(NSFileProviderSyncAnchor)anchor moreComing:(BOOL)moreComing;
- (void)finishEnumeratingWithError:(NSError *)error;
@optional
@property (nonatomic, readonly) NSInteger suggestedBatchSize;
@end
@protocol NSFileProviderEnumerator <NSObject>
- (void)invalidate;
- (void)enumerateItemsForObserver:(id<NSFileProviderEnumerationObserver>)observer startingAtPage:(NSFileProviderPage)page;
@optional
- (void)enumerateChangesForObserver:(id<NSFileProviderChangeObserver>)observer fromSyncAnchor:(NSFileProviderSyncAnchor)syncAnchor;
- (void)currentSyncAnchorWithCompletionHandler:(void (^)(NSFileProviderSyncAnchor _Nullable currentAnchor))completionHandler;
@end
@interface NSFileProviderDomainVersion : NSObject <NSSecureCoding>
- (NSFileProviderDomainVersion *)next;
@end
@interface NSFileProviderRequest : NSObject
@property (nonatomic, readonly, strong, nullable) NSFileProviderDomainVersion *domainVersion;
@property (nonatomic, readonly) BOOL isSystemRequest, isFileViewerRequest;
@property (nonatomic, readonly, copy, nullable) NSURL *requestingExecutable;
@end

// ---- What a provider implements ----
@class NSFileProviderDomain;
@protocol NSFileProviderEnumerating <NSObject>
- (nullable id<NSFileProviderEnumerator>)enumeratorForContainerItemIdentifier:(NSFileProviderItemIdentifier)containerItemIdentifier
    request:(NSFileProviderRequest *)request error:(NSError **)error NS_SWIFT_NAME(enumerator(for:request:));
@end
@protocol NSFileProviderThumbnailing <NSObject>
- (NSProgress *)fetchThumbnailsForItemIdentifiers:(NSArray<NSFileProviderItemIdentifier> *)itemIdentifiers requestedSize:(CGSize)size
    perThumbnailCompletionHandler:(void (^)(NSFileProviderItemIdentifier identifier, NSData *_Nullable imageData, NSError *_Nullable error))perThumbnailCompletionHandler
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
@end
@protocol NSFileProviderReplicatedExtension <NSObject, NSFileProviderEnumerating>
- (instancetype)initWithDomain:(NSFileProviderDomain *)domain;
- (void)invalidate;
- (NSProgress *)itemForIdentifier:(NSFileProviderItemIdentifier)identifier request:(NSFileProviderRequest *)request
    completionHandler:(void (^)(NSFileProviderItem _Nullable, NSError *_Nullable))completionHandler;
- (NSProgress *)fetchContentsForItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier version:(nullable NSFileProviderItemVersion *)requestedVersion
    request:(NSFileProviderRequest *)request
    completionHandler:(void (^)(NSURL *_Nullable fileContents, NSFileProviderItem _Nullable item, NSError *_Nullable error))completionHandler;
- (NSProgress *)createItemBasedOnTemplate:(NSFileProviderItem)itemTemplate fields:(NSFileProviderItemFields)fields contents:(nullable NSURL *)url
    options:(NSFileProviderCreateItemOptions)options request:(NSFileProviderRequest *)request
    completionHandler:(void (^)(NSFileProviderItem _Nullable createdItem, NSFileProviderItemFields stillPendingFields, BOOL shouldFetchContent,
        NSError *_Nullable error))completionHandler NS_SWIFT_NAME(createItem(basedOn:fields:contents:options:request:completionHandler:));
- (NSProgress *)modifyItem:(NSFileProviderItem)item baseVersion:(NSFileProviderItemVersion *)version changedFields:(NSFileProviderItemFields)changedFields
    contents:(nullable NSURL *)newContents options:(NSFileProviderModifyItemOptions)options request:(NSFileProviderRequest *)request
    completionHandler:(void (^)(NSFileProviderItem _Nullable item, NSFileProviderItemFields stillPendingFields, BOOL shouldFetchContent,
        NSError *_Nullable error))completionHandler;
- (NSProgress *)deleteItemWithIdentifier:(NSFileProviderItemIdentifier)identifier baseVersion:(NSFileProviderItemVersion *)version
    options:(NSFileProviderDeleteItemOptions)options request:(NSFileProviderRequest *)request
    completionHandler:(void (^)(NSError *_Nullable))completionHandler;
@optional
- (void)importDidFinishWithCompletionHandler:(void (^)(void))completionHandler;
- (void)materializedItemsDidChangeWithCompletionHandler:(void (^)(void))completionHandler;
- (void)pendingItemsDidChangeWithCompletionHandler:(void (^)(void))completionHandler;
@end

@protocol NSFileProviderIncrementalContentFetching <NSObject>
- (NSProgress *)fetchContentsForItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier version:(nullable NSFileProviderItemVersion *)requestedVersion
    usingExistingContentsAtURL:(NSURL *)existingContents existingVersion:(NSFileProviderItemVersion *)existingVersion request:(NSFileProviderRequest *)request
    completionHandler:(void (^)(NSURL *_Nullable fileContents, NSFileProviderItem _Nullable item, NSError *_Nullable error))completionHandler;
@end
@protocol NSFileProviderDomainState <NSObject>
@property (nonatomic, readonly) NSFileProviderDomainVersion *domainVersion;
@property (nonatomic, strong, readonly, nonnull) NSDictionary *userInfo;
@end
// A channel of the provider's own to apps
@protocol NSFileProviderServiceSource
@property (nonatomic, copy, readonly) NSFileProviderServiceName serviceName;
- (nullable NSXPCListenerEndpoint *)makeListenerEndpointAndReturnError:(NSError **)error;
@optional
@property (nonatomic, readonly, getter=isRestricted) BOOL restricted;
@end
@protocol NSFileProviderServicing <NSObject>
- (NSProgress *)supportedServiceSourcesForItemIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
    completionHandler:(void (^)(NSArray<id<NSFileProviderServiceSource>> *_Nullable, NSError *_Nullable))completionHandler
    NS_SWIFT_NAME(supportedServiceSources(for:completionHandler:));
@end
// What the Files app would ask: nobody does here
typedef NSString *NSFileProviderExtensionActionIdentifier NS_EXTENSIBLE_STRING_ENUM;
typedef NSString *NSFileProviderItemDecorationIdentifier NS_EXTENSIBLE_STRING_ENUM;
@protocol NSFileProviderCustomAction <NSObject>
- (NSProgress *)performActionWithIdentifier:(NSFileProviderExtensionActionIdentifier)actionIdentifier
    onItemsWithIdentifiers:(NSArray<NSFileProviderItemIdentifier> *)itemIdentifiers completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
@end
@protocol NSFileProviderItemDecorating <NSFileProviderItem>
@property (nonatomic, strong, readonly, nullable) NSArray<NSFileProviderItemDecorationIdentifier> *decorations;
@end

// ---- Steps of the system's work, for tests of a provider ----
// UNDOCUMENTED: the numbers of these enums, in the order of the work.
typedef NS_ENUM(NSInteger, NSFileProviderTestingOperationType) {
  NSFileProviderTestingOperationTypeIngestion, NSFileProviderTestingOperationTypeLookup, NSFileProviderTestingOperationTypeCreation,
  NSFileProviderTestingOperationTypeModification, NSFileProviderTestingOperationTypeDeletion, NSFileProviderTestingOperationTypeContentFetch,
  NSFileProviderTestingOperationTypeChildrenEnumeration, NSFileProviderTestingOperationTypeCollisionResolution
};
typedef NS_ENUM(NSUInteger, NSFileProviderTestingOperationSide) { NSFileProviderTestingOperationSideDisk, NSFileProviderTestingOperationSideFileProvider };
@protocol NSFileProviderTestingOperation <NSObject>
@property (nonatomic, readonly) NSFileProviderTestingOperationType type;
@end
@protocol NSFileProviderTestingIngestion <NSFileProviderTestingOperation>
@property (nonatomic, readonly) NSFileProviderTestingOperationSide side;
@property (nonatomic, readonly) NSFileProviderItemIdentifier itemIdentifier;
@property (nonatomic, readonly, nullable) NSFileProviderItem item;
@end
@protocol NSFileProviderTestingLookup <NSFileProviderTestingOperation>
@property (nonatomic, readonly) NSFileProviderTestingOperationSide side;
@property (nonatomic, readonly) NSFileProviderItemIdentifier itemIdentifier;
@end
@protocol NSFileProviderTestingCreation <NSFileProviderTestingOperation>
@property (nonatomic, readonly) NSFileProviderTestingOperationSide targetSide;
@property (nonatomic, readonly) NSFileProviderItem sourceItem;
@property (nonatomic, readonly, nullable) NSFileProviderDomainVersion *domainVersion;
@end
@protocol NSFileProviderTestingModification <NSFileProviderTestingOperation>
@property (nonatomic, readonly) NSFileProviderTestingOperationSide targetSide;
@property (nonatomic, readonly) NSFileProviderItem sourceItem;
@property (nonatomic, readonly) NSFileProviderItemIdentifier targetItemIdentifier;
@property (nonatomic, readonly) NSFileProviderItemVersion *targetItemBaseVersion;
@property (nonatomic, readonly) NSFileProviderItemFields changedFields;
@property (nonatomic, readonly, nullable) NSFileProviderDomainVersion *domainVersion;
@end
@protocol NSFileProviderTestingDeletion <NSFileProviderTestingOperation>
@property (nonatomic, readonly) NSFileProviderTestingOperationSide targetSide;
@property (nonatomic, readonly) NSFileProviderItemIdentifier sourceItemIdentifier, targetItemIdentifier;
@property (nonatomic, readonly) NSFileProviderItemVersion *targetItemBaseVersion;
@property (nonatomic, readonly, nullable) NSFileProviderDomainVersion *domainVersion;
@end
@protocol NSFileProviderTestingContentFetch <NSFileProviderTestingOperation>
@property (nonatomic, readonly) NSFileProviderTestingOperationSide side;
@property (nonatomic, readonly) NSFileProviderItemIdentifier itemIdentifier;
@end
@protocol NSFileProviderTestingChildrenEnumeration <NSFileProviderTestingOperation>
@property (nonatomic, readonly) NSFileProviderTestingOperationSide side;
@property (nonatomic, readonly) NSFileProviderItemIdentifier itemIdentifier;
@end
@protocol NSFileProviderTestingCollisionResolution <NSFileProviderTestingOperation>
@property (nonatomic, readonly) NSFileProviderTestingOperationSide side;
@property (nonatomic, readonly) NSFileProviderItem renamedItem;
@end

// ---- Domains and the manager ----
typedef NS_OPTIONS(NSUInteger, NSFileProviderDomainTestingModes) {
  NSFileProviderDomainTestingModeAlwaysEnabled = 1 << 0, NSFileProviderDomainTestingModeInteractive = 1 << 1
} NS_SWIFT_NAME(NSFileProviderDomain.TestingModes);
@interface NSFileProviderDomain : NSObject
- (instancetype)initWithIdentifier:(NSFileProviderDomainIdentifier)identifier displayName:(NSString *)displayName;
- (instancetype)initWithIdentifier:(NSFileProviderDomainIdentifier)identifier displayName:(NSString *)displayName
     pathRelativeToDocumentStorage:(NSString *)pathRelativeToDocumentStorage;
@property (readonly, copy) NSFileProviderDomainIdentifier identifier;
@property (readonly, copy) NSString *displayName, *pathRelativeToDocumentStorage;
@property (readonly, getter=isDisconnected) BOOL disconnected;
@property (readonly) BOOL userEnabled;
@property (readonly, getter=isReplicated) BOOL replicated;
@property (readwrite, getter=isHidden) BOOL hidden;
@property (readwrite) BOOL supportsSyncingTrash, supportsStringSearchRequest;
@property (readwrite, copy, nullable) NSDictionary *userInfo;
@property (readonly, nullable) NSData *backingStoreIdentity;
@property (readwrite) NSFileProviderDomainTestingModes testingModes;
@end
typedef NS_ENUM(NSInteger, NSFileProviderDomainRemovalMode) {
  NSFileProviderDomainRemovalModeRemoveAll, NSFileProviderDomainRemovalModePreserveDirtyUserData, NSFileProviderDomainRemovalModePreserveDownloadedUserData
} NS_SWIFT_NAME(NSFileProviderManager.DomainRemovalMode);
typedef NS_OPTIONS(NSUInteger, NSFileProviderManagerDisconnectionOptions) { NSFileProviderManagerDisconnectionOptionsTemporary = 1 << 0 }
    NS_SWIFT_NAME(NSFileProviderManager.DisconnectionOptions);
FOUNDATION_EXPORT NSNotificationName const NSFileProviderDomainDidChange, NSFileProviderMaterializedSetDidChange, NSFileProviderPendingSetDidChange;
@protocol NSFileProviderPendingSetEnumerator <NSFileProviderEnumerator>
@property (nonatomic, readonly, nullable) NSFileProviderDomainVersion *domainVersion;
@property (nonatomic, readonly) NSTimeInterval refreshInterval;
@property (nonatomic, readonly, getter=isMaximumSizeReached) BOOL maximumSizeReached;
@end
@interface NSFileProviderManager : NSObject
@property (class, readonly) NSFileProviderManager *defaultManager NS_SWIFT_NAME(default);
+ (nullable instancetype)managerForDomain:(NSFileProviderDomain *)domain;
@property (nonatomic, readonly) NSString *providerIdentifier;
@property (nonatomic, readonly) NSURL *documentStorageURL;
+ (NSURL *)placeholderURLForURL:(NSURL *)url;
+ (BOOL)writePlaceholderAtURL:(NSURL *)placeholderURL withMetadata:(NSFileProviderItem)metadata error:(NSError **)error;
+ (void)addDomain:(NSFileProviderDomain *)domain completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
+ (void)removeDomain:(NSFileProviderDomain *)domain completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
+ (void)removeDomain:(NSFileProviderDomain *)domain mode:(NSFileProviderDomainRemovalMode)mode
    completionHandler:(void (^)(NSURL *_Nullable preservedLocation, NSError *_Nullable error))completionHandler;
+ (void)getDomainsWithCompletionHandler:(void (^)(NSArray<NSFileProviderDomain *> *domains, NSError *_Nullable error))completionHandler;
+ (void)removeAllDomainsWithCompletionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)disconnectWithReason:(NSString *)localizedReason options:(NSFileProviderManagerDisconnectionOptions)options
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)reconnectWithCompletionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)signalEnumeratorForContainerItemIdentifier:(NSFileProviderItemIdentifier)containerItemIdentifier
    completionHandler:(void (^)(NSError *_Nullable error))completion NS_SWIFT_NAME(signalEnumerator(for:completionHandler:));
- (void)signalErrorResolved:(NSError *)error completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)registerURLSessionTask:(NSURLSessionTask *)task forItemWithIdentifier:(NSFileProviderItemIdentifier)identifier
    completionHandler:(void (^)(NSError *_Nullable error))completion NS_SWIFT_NAME(register(_:forItemWithIdentifier:completionHandler:));
- (void)getUserVisibleURLForItemIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
    completionHandler:(void (^)(NSURL *_Nullable userVisibleFile, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(getUserVisibleURL(for:completionHandler:));
+ (void)getIdentifierForUserVisibleFileAtURL:(NSURL *)url
    completionHandler:(void (^)(NSFileProviderItemIdentifier _Nullable itemIdentifier, NSFileProviderDomainIdentifier _Nullable domainIdentifier,
        NSError *_Nullable error))completionHandler;
- (void)evictItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)reimportItemsBelowItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)waitForStabilizationWithCompletionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)waitForChangesOnItemsBelowItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (nullable NSURL *)temporaryDirectoryURLWithError:(NSError **)error;
- (nullable NSURL *)stateDirectoryURLWithError:(NSError **)error;
- (NSProgress *)globalProgressForKind:(NSProgressFileOperationKind)kind;
+ (void)importDomain:(NSFileProviderDomain *)domain fromDirectoryAtURL:(NSURL *)url completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)requestDownloadForItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier requestedRange:(NSRange)rangeToMaterialize
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)requestModificationOfFields:(NSFileProviderItemFields)fields forItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
    options:(NSFileProviderModifyItemOptions)options completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(requestModification(of:forItemWithIdentifier:options:completionHandler:));
- (void)getServiceWithName:(NSFileProviderServiceName)serviceName itemIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
    completionHandler:(void (^)(NSFileProviderService *_Nullable service, NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(getService(named:for:completionHandler:));
- (id<NSFileProviderEnumerator>)enumeratorForMaterializedItems;
- (id<NSFileProviderPendingSetEnumerator>)enumeratorForPendingItems;
- (nullable NSArray<id<NSFileProviderTestingOperation>> *)listAvailableTestingOperationsWithError:(NSError **)error NS_SWIFT_NAME(listAvailableTestingOperations());
- (nullable NSDictionary<id<NSFileProviderTestingOperation>, NSError *> *)runTestingOperations:(NSArray<id<NSFileProviderTestingOperation>> *)operations
    error:(NSError **)error NS_SWIFT_NAME(run(_:));
@end

@interface NSFileProviderExtension : NSObject  // the superclass of a provider that keeps the files itself
- (nullable NSFileProviderItem)itemForIdentifier:(NSFileProviderItemIdentifier)identifier error:(NSError **)error;
- (nullable NSURL *)URLForItemWithPersistentIdentifier:(NSFileProviderItemIdentifier)identifier;
- (nullable NSFileProviderItemIdentifier)persistentIdentifierForItemAtURL:(NSURL *)url;
- (void)providePlaceholderAtURL:(NSURL *)url completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)startProvidingItemAtURL:(NSURL *)url completionHandler:(void (^)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(startProvidingItem(at:completionHandler:));
- (void)stopProvidingItemAtURL:(NSURL *)url NS_SWIFT_NAME(stopProvidingItem(at:));
- (void)itemChangedAtURL:(NSURL *)url NS_SWIFT_NAME(itemChanged(at:));
- (nullable id<NSFileProviderEnumerator>)enumeratorForContainerItemIdentifier:(NSFileProviderItemIdentifier)containerItemIdentifier error:(NSError **)error
    NS_SWIFT_NAME(enumerator(for:));
- (void)importDocumentAtURL:(NSURL *)fileURL toParentItemIdentifier:(NSFileProviderItemIdentifier)parentItemIdentifier
    completionHandler:(void (^)(NSFileProviderItem _Nullable importedDocumentItem, NSError *_Nullable error))completionHandler;
- (void)createDirectoryWithName:(NSString *)directoryName inParentItemIdentifier:(NSFileProviderItemIdentifier)parentItemIdentifier
    completionHandler:(void (^)(NSFileProviderItem _Nullable createdDirectoryItem, NSError *_Nullable error))completionHandler;
- (void)renameItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier toName:(NSString *)itemName
    completionHandler:(void (^)(NSFileProviderItem _Nullable renamedItem, NSError *_Nullable error))completionHandler;
- (void)reparentItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier toParentItemWithIdentifier:(NSFileProviderItemIdentifier)parentItemIdentifier
    newName:(nullable NSString *)newName
    completionHandler:(void (^)(NSFileProviderItem _Nullable reparentedItem, NSError *_Nullable error))completionHandler;
- (void)trashItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
    completionHandler:(void (^)(NSFileProviderItem _Nullable trashedItem, NSError *_Nullable error))completionHandler;
- (void)untrashItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier toParentItemIdentifier:(nullable NSFileProviderItemIdentifier)parentItemIdentifier
    completionHandler:(void (^)(NSFileProviderItem _Nullable untrashedItem, NSError *_Nullable error))completionHandler;
- (void)deleteItemWithIdentifier:(NSFileProviderItemIdentifier)itemIdentifier completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)setLastUsedDate:(nullable NSDate *)lastUsedDate forItemIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
    completionHandler:(void (^)(NSFileProviderItem _Nullable recentlyUsedItem, NSError *_Nullable error))completionHandler;
- (void)setTagData:(nullable NSData *)tagData forItemIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
    completionHandler:(void (^)(NSFileProviderItem _Nullable taggedItem, NSError *_Nullable error))completionHandler;
- (void)setFavoriteRank:(nullable NSNumber *)favoriteRank forItemIdentifier:(NSFileProviderItemIdentifier)itemIdentifier
    completionHandler:(void (^)(NSFileProviderItem _Nullable favoriteItem, NSError *_Nullable error))completionHandler;
- (NSProgress *)fetchThumbnailsForItemIdentifiers:(NSArray<NSFileProviderItemIdentifier> *)itemIdentifiers requestedSize:(CGSize)size
    perThumbnailCompletionHandler:(void (^)(NSFileProviderItemIdentifier identifier, NSData *_Nullable imageData, NSError *_Nullable error))perThumbnailCompletionHandler
    completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (nullable NSArray<id<NSFileProviderServiceSource>> *)supportedServiceSourcesForItemIdentifier:(NSFileProviderItemIdentifier)itemIdentifier error:(NSError **)error
    NS_SWIFT_NAME(supportedServiceSources(for:));
@property (nonatomic, readonly, nullable) NSFileProviderDomain *domain;
@property (nonatomic, readonly) NSString *providerIdentifier;
@property (nonatomic, readonly) NSURL *documentStorageURL;
+ (BOOL)writePlaceholderAtURL:(NSURL *)placeholderURL withMetadata:(NSDictionary<NSURLResourceKey, id> *)metadata error:(NSError **)error;
+ (NSURL *)placeholderURLForURL:(NSURL *)url;
@end
NS_ASSUME_NONNULL_END
#endif
