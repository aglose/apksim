#ifndef APX_FOUNDATION_NSMETADATA_H
#define APX_FOUNDATION_NSMETADATA_H
#include <Foundation/NSArray.h>
#include <Foundation/NSDate.h>
#include <Foundation/NSDictionary.h>
#include <Foundation/NSNotification.h>
#include <Foundation/NSPredicate.h>
#include <Foundation/NSSortDescriptor.h>
@class NSMetadataItem, NSMetadataQueryAttributeValueTuple, NSMetadataQueryResultGroup, NSOperationQueue, NSURL;
@protocol NSMetadataQueryDelegate;
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString *const NSMetadataItemFSNameKey;
FOUNDATION_EXPORT NSString *const NSMetadataItemDisplayNameKey;
FOUNDATION_EXPORT NSString *const NSMetadataItemURLKey;
FOUNDATION_EXPORT NSString *const NSMetadataItemPathKey;
FOUNDATION_EXPORT NSString *const NSMetadataItemFSSizeKey;
FOUNDATION_EXPORT NSString *const NSMetadataItemFSCreationDateKey;
FOUNDATION_EXPORT NSString *const NSMetadataItemFSContentChangeDateKey;
FOUNDATION_EXPORT NSString *const NSMetadataItemContentTypeKey;
FOUNDATION_EXPORT NSString *const NSMetadataItemContentTypeTreeKey;
FOUNDATION_EXPORT NSString *const NSMetadataItemIsUbiquitousKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemHasUnresolvedConflictsKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemIsDownloadedKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemDownloadingStatusKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemIsDownloadingKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemIsUploadedKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemIsUploadingKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemPercentDownloadedKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemPercentUploadedKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemDownloadingErrorKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemUploadingErrorKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemDownloadRequestedKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemIsExternalDocumentKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemContainerDisplayNameKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemURLInLocalContainerKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemIsSharedKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousSharedItemCurrentUserRoleKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousSharedItemCurrentUserPermissionsKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousSharedItemOwnerNameComponentsKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousSharedItemMostRecentEditorNameComponentsKey;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemDownloadingStatusNotDownloaded;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemDownloadingStatusDownloaded;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousItemDownloadingStatusCurrent;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousSharedItemRoleOwner;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousSharedItemRoleParticipant;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousSharedItemPermissionsReadOnly;
FOUNDATION_EXPORT NSString *const NSMetadataUbiquitousSharedItemPermissionsReadWrite;
FOUNDATION_EXPORT NSString *const NSMetadataQueryUpdateAddedItemsKey;
FOUNDATION_EXPORT NSString *const NSMetadataQueryUpdateChangedItemsKey;
FOUNDATION_EXPORT NSString *const NSMetadataQueryUpdateRemovedItemsKey;
FOUNDATION_EXPORT NSString *const NSMetadataQueryResultContentRelevanceAttribute;
FOUNDATION_EXPORT NSString *const NSMetadataQueryUbiquitousDocumentsScope;
FOUNDATION_EXPORT NSString *const NSMetadataQueryUbiquitousDataScope;
FOUNDATION_EXPORT NSString *const NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope;
FOUNDATION_EXPORT NSNotificationName const NSMetadataQueryDidStartGatheringNotification;
FOUNDATION_EXPORT NSNotificationName const NSMetadataQueryGatheringProgressNotification;
FOUNDATION_EXPORT NSNotificationName const NSMetadataQueryDidFinishGatheringNotification;
FOUNDATION_EXPORT NSNotificationName const NSMetadataQueryDidUpdateNotification;
// A search among the app's documents in iCloud. Nobody is signed in to iCloud here, so that it begins, ends and has found nothing.
@interface NSMetadataQuery : NSObject
@property(nullable, assign) id<NSMetadataQueryDelegate> delegate;
@property(nullable, copy) NSPredicate *predicate;
@property(copy) NSArray<NSSortDescriptor *> *sortDescriptors;
@property(copy) NSArray<NSString *> *valueListAttributes;
@property(nullable, copy) NSArray<NSString *> *groupingAttributes;
@property NSTimeInterval notificationBatchingInterval;
@property(copy) NSArray *searchScopes;
@property(nullable, copy) NSArray *searchItems;
@property(nullable, retain) NSOperationQueue *operationQueue;
- (BOOL)startQuery;
- (void)stopQuery;
@property(readonly, getter=isStarted) BOOL started;
@property(readonly, getter=isGathering) BOOL gathering;
@property(readonly, getter=isStopped) BOOL stopped;
- (void)disableUpdates;
- (void)enableUpdates;
@property(readonly) NSUInteger resultCount;
- (id)resultAtIndex:(NSUInteger)idx;
- (void)enumerateResultsUsingBlock:(void(NS_NOESCAPE ^)(id result, NSUInteger idx, BOOL *stop))block;
- (void)enumerateResultsWithOptions:(NSEnumerationOptions)opts usingBlock:(void(NS_NOESCAPE ^)(id result, NSUInteger idx, BOOL *stop))block;
@property(readonly, copy) NSArray *results;
- (NSUInteger)indexOfResult:(id)result;
@property(readonly, copy) NSDictionary<NSString *, NSArray<NSMetadataQueryAttributeValueTuple *> *> *valueLists;
@property(readonly, copy) NSArray<NSMetadataQueryResultGroup *> *groupedResults;
- (nullable id)valueOfAttribute:(NSString *)attrName forResultAtIndex:(NSUInteger)idx;
@end
@protocol NSMetadataQueryDelegate <NSObject>
@optional
- (id)metadataQuery:(NSMetadataQuery *)query replacementObjectForResultObject:(NSMetadataItem *)result;
- (id)metadataQuery:(NSMetadataQuery *)query replacementValueForAttribute:(NSString *)attrName value:(id)attrValue;
@end
@interface NSMetadataItem : NSObject
- (nullable id)valueForAttribute:(NSString *)key;
- (nullable NSDictionary<NSString *, id> *)valuesForAttributes:(NSArray<NSString *> *)keys;
@property(readonly, copy) NSArray<NSString *> *attributes;
@end
@interface NSMetadataQueryAttributeValueTuple : NSObject
@property(readonly, copy) NSString *attribute;
@property(nullable, readonly, retain) id value;
@property(readonly) NSUInteger count;
@end
@interface NSMetadataQueryResultGroup : NSObject
@property(readonly, copy) NSString *attribute;
@property(readonly, retain) id value;
@property(nullable, readonly, copy) NSArray<NSMetadataQueryResultGroup *> *subgroups;
@property(readonly) NSUInteger resultCount;
- (id)resultAtIndex:(NSUInteger)idx;
@property(readonly, copy) NSArray *results;
@end
NS_ASSUME_NONNULL_END
#endif
