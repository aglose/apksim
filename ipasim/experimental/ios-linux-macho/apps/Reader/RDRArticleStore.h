#import <Foundation/Foundation.h>
#import "RDRArticle.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, RDRStoreState) {
    RDRStoreStateNoFeed,
    RDRStoreStateIdle,
    RDRStoreStateRefreshing,
    RDRStoreStateLoadingMore,
};

/// The list, the state or the error changed.
extern NSNotificationName const RDRStoreDidChangeNotification;
/// One article became read or unread; userInfo[RDRStoreArticleKey] is the article.
extern NSNotificationName const RDRStoreArticleDidChangeNotification;
extern NSString *const RDRStoreArticleKey;

/// The subscribed feed: what has been loaded of it, what has been read, and the copy kept for offline reading.
@interface RDRArticleStore : NSObject
@property (nonatomic, readonly) RDRStoreState state;
@property (nonatomic, copy, readonly, nullable) NSURL *feedURL;
@property (nonatomic, copy, readonly, nullable) NSString *feedTitle;
@property (nonatomic, copy, readonly) NSArray<RDRArticle *> *articles;
@property (nonatomic, readonly) NSUInteger unreadCount;
@property (nonatomic, readonly) BOOL hasMore;
/// The list is the saved copy, because the last refresh failed.
@property (nonatomic, readonly) BOOL showsSavedCopy;
@property (nonatomic, strong, readonly, nullable) NSError *refreshError;
@property (nonatomic, strong, readonly, nullable) NSError *loadMoreError;

- (void)subscribeToFeedAtURL:(nullable NSURL *)url;
- (void)refresh;
- (void)loadMore;

- (BOOL)isRead:(RDRArticle *)article;
- (void)setRead:(BOOL)read forArticle:(RDRArticle *)article;
- (void)markAllRead;
- (void)save;
@end

NS_ASSUME_NONNULL_END
