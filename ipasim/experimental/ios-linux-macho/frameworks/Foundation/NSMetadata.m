// NSMetadataQuery without iCloud: it gathers, and there is nothing.
#import "Foundation_Private.h"

// UNDOCUMENTED: all values of the names.
NSString *const NSMetadataItemFSNameKey = @"kMDItemFSName";
NSString *const NSMetadataItemDisplayNameKey = @"kMDItemDisplayName";
NSString *const NSMetadataItemURLKey = @"kMDItemURL";
NSString *const NSMetadataItemPathKey = @"kMDItemPath";
NSString *const NSMetadataItemFSSizeKey = @"kMDItemFSSize";
NSString *const NSMetadataItemFSCreationDateKey = @"kMDItemFSCreationDate";
NSString *const NSMetadataItemFSContentChangeDateKey = @"kMDItemFSContentChangeDate";
NSString *const NSMetadataItemContentTypeKey = @"kMDItemContentType";
NSString *const NSMetadataItemContentTypeTreeKey = @"kMDItemContentTypeTree";
NSString *const NSMetadataItemIsUbiquitousKey = @"NSMetadataItemIsUbiquitous";
NSString *const NSMetadataUbiquitousItemHasUnresolvedConflictsKey = @"NSMetadataUbiquitousItemHasUnresolvedConflicts";
NSString *const NSMetadataUbiquitousItemIsDownloadedKey = @"NSMetadataUbiquitousItemIsDownloaded";
NSString *const NSMetadataUbiquitousItemDownloadingStatusKey = @"NSMetadataUbiquitousItemDownloadingStatus";
NSString *const NSMetadataUbiquitousItemIsDownloadingKey = @"NSMetadataUbiquitousItemIsDownloading";
NSString *const NSMetadataUbiquitousItemIsUploadedKey = @"NSMetadataUbiquitousItemIsUploaded";
NSString *const NSMetadataUbiquitousItemIsUploadingKey = @"NSMetadataUbiquitousItemIsUploading";
NSString *const NSMetadataUbiquitousItemPercentDownloadedKey = @"NSMetadataUbiquitousItemPercentDownloaded";
NSString *const NSMetadataUbiquitousItemPercentUploadedKey = @"NSMetadataUbiquitousItemPercentUploaded";
NSString *const NSMetadataUbiquitousItemDownloadingErrorKey = @"NSMetadataUbiquitousItemDownloadingError";
NSString *const NSMetadataUbiquitousItemUploadingErrorKey = @"NSMetadataUbiquitousItemUploadingError";
NSString *const NSMetadataUbiquitousItemDownloadRequestedKey = @"NSMetadataUbiquitousItemDownloadRequested";
NSString *const NSMetadataUbiquitousItemIsExternalDocumentKey = @"NSMetadataUbiquitousItemIsExternalDocument";
NSString *const NSMetadataUbiquitousItemContainerDisplayNameKey = @"NSMetadataUbiquitousItemContainerDisplayName";
NSString *const NSMetadataUbiquitousItemURLInLocalContainerKey = @"NSMetadataUbiquitousItemURLInLocalContainer";
NSString *const NSMetadataUbiquitousItemIsSharedKey = @"NSMetadataUbiquitousItemIsShared";
NSString *const NSMetadataUbiquitousSharedItemCurrentUserRoleKey = @"NSMetadataUbiquitousSharedItemCurrentUserRole";
NSString *const NSMetadataUbiquitousSharedItemCurrentUserPermissionsKey = @"NSMetadataUbiquitousSharedItemCurrentUserPermissions";
NSString *const NSMetadataUbiquitousSharedItemOwnerNameComponentsKey = @"NSMetadataUbiquitousSharedItemOwnerNameComponents";
NSString *const NSMetadataUbiquitousSharedItemMostRecentEditorNameComponentsKey = @"NSMetadataUbiquitousSharedItemMostRecentEditorNameComponents";
NSString *const NSMetadataUbiquitousItemDownloadingStatusNotDownloaded = @"NSMetadataUbiquitousItemDownloadingStatusNotDownloaded";
NSString *const NSMetadataUbiquitousItemDownloadingStatusDownloaded = @"NSMetadataUbiquitousItemDownloadingStatusDownloaded";
NSString *const NSMetadataUbiquitousItemDownloadingStatusCurrent = @"NSMetadataUbiquitousItemDownloadingStatusCurrent";
NSString *const NSMetadataUbiquitousSharedItemRoleOwner = @"NSMetadataUbiquitousSharedItemRoleOwner";
NSString *const NSMetadataUbiquitousSharedItemRoleParticipant = @"NSMetadataUbiquitousSharedItemRoleParticipant";
NSString *const NSMetadataUbiquitousSharedItemPermissionsReadOnly = @"NSMetadataUbiquitousSharedItemPermissionsReadOnly";
NSString *const NSMetadataUbiquitousSharedItemPermissionsReadWrite = @"NSMetadataUbiquitousSharedItemPermissionsReadWrite";
NSString *const NSMetadataQueryUpdateAddedItemsKey = @"NSMetadataQueryUpdateAddedItems";
NSString *const NSMetadataQueryUpdateChangedItemsKey = @"NSMetadataQueryUpdateChangedItems";
NSString *const NSMetadataQueryUpdateRemovedItemsKey = @"NSMetadataQueryUpdateRemovedItems";
NSString *const NSMetadataQueryResultContentRelevanceAttribute = @"NSMetadataQueryResultContentRelevanceAttribute";
NSString *const NSMetadataQueryUbiquitousDocumentsScope = @"NSMetadataQueryUbiquitousDocumentsScope";
NSString *const NSMetadataQueryUbiquitousDataScope = @"NSMetadataQueryUbiquitousDataScope";
NSString *const NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope = @"NSMetadataQueryAccessibleUbiquitousExternalDocumentsScope";
NSNotificationName const NSMetadataQueryDidStartGatheringNotification = @"NSMetadataQueryDidStartGatheringNotification";
NSNotificationName const NSMetadataQueryGatheringProgressNotification = @"NSMetadataQueryGatheringProgressNotification";
NSNotificationName const NSMetadataQueryDidFinishGatheringNotification = @"NSMetadataQueryDidFinishGatheringNotification";
NSNotificationName const NSMetadataQueryDidUpdateNotification = @"NSMetadataQueryDidUpdateNotification";

@implementation NSMetadataQuery {
  NSUInteger _run;  // counts the starts: what an earlier one still had to tell is not told
}
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _valueListAttributes = _searchScopes = @[];
  _sortDescriptors = @[];
  _notificationBatchingInterval = 1;
  return self;
}
- (void)_apxTell:(NSNotificationName)name run:(NSUInteger)run {
  dispatch_block_t tell = ^{
    if (self->_run != run || self->_stopped) return;
    if (name == NSMetadataQueryDidFinishGatheringNotification) self->_gathering = NO;
    [NSNotificationCenter.defaultCenter postNotificationName:name object:self];
  };
  if (_operationQueue) [_operationQueue addOperationWithBlock:tell];
  else dispatch_async(dispatch_get_main_queue(), tell);
}
- (BOOL)startQuery {
  if (_started && !_stopped) return NO;
  _started = _gathering = YES;
  _stopped = NO;
  [self _apxTell:NSMetadataQueryDidStartGatheringNotification run:++_run];
  [self _apxTell:NSMetadataQueryDidFinishGatheringNotification run:_run];
  return YES;
}
- (void)stopQuery { _stopped = YES, _gathering = NO; }
- (void)disableUpdates {}
- (void)enableUpdates {}
- (NSArray *)results { return @[]; }
- (NSUInteger)resultCount { return 0; }
- (id)resultAtIndex:(NSUInteger)i { return [@[] objectAtIndex:i]; }
- (void)enumerateResultsUsingBlock:(void(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))block {}
- (void)enumerateResultsWithOptions:(NSEnumerationOptions)o usingBlock:(void(NS_NOESCAPE ^)(id, NSUInteger, BOOL *))block {}
- (NSUInteger)indexOfResult:(id)r { return NSNotFound; }
- (NSDictionary *)valueLists {
  NSMutableDictionary *all = [NSMutableDictionary dictionary];
  for (NSString *a in _valueListAttributes) all[a] = @[];
  return all;
}
- (NSArray *)groupedResults { return @[]; }
- (id)valueOfAttribute:(NSString *)a forResultAtIndex:(NSUInteger)i { return [@[] objectAtIndex:i]; }
@end
// None of these come from a query here; an app that makes one gets an empty one.
@implementation NSMetadataItem
- (NSArray *)attributes { return @[]; }
- (id)valueForAttribute:(NSString *)key { return nil; }
- (NSDictionary *)valuesForAttributes:(NSArray *)keys { return @{}; }
@end
@implementation NSMetadataQueryAttributeValueTuple
@end
@implementation NSMetadataQueryResultGroup
- (NSArray *)results { return @[]; }
- (id)resultAtIndex:(NSUInteger)i { return [@[] objectAtIndex:i]; }
@end
