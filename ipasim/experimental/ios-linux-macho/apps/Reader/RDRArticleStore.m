#import "RDRArticleStore.h"
#import "RDRFeedClient.h"

NSNotificationName const RDRStoreDidChangeNotification = @"RDRStoreDidChangeNotification";
NSNotificationName const RDRStoreArticleDidChangeNotification = @"RDRStoreArticleDidChangeNotification";
NSString *const RDRStoreArticleKey = @"article";

static NSString *const kFeedURLKey = @"FeedURL";
static NSString *const kFeedTitleKey = @"FeedTitle";
static NSString *const kReadIdentifiersKey = @"ReadArticles";
static const NSUInteger kMaxSavedArticles = 60;

@interface RDRArticleStore ()
@property (nonatomic, readwrite) RDRStoreState state;
@property (nonatomic, copy, readwrite, nullable) NSURL *feedURL;
@property (nonatomic, copy, readwrite, nullable) NSString *feedTitle;
@property (nonatomic, readwrite) BOOL showsSavedCopy;
@property (nonatomic, strong, readwrite, nullable) NSError *refreshError;
@property (nonatomic, strong, readwrite, nullable) NSError *loadMoreError;
@property (nonatomic, strong) NSMutableArray<RDRArticle *> *mutableArticles;
@property (nonatomic, strong) NSMutableSet<NSString *> *readIdentifiers;
@property (nonatomic) NSInteger nextPage;
@property (nonatomic, strong, nullable) RDRFeedClient *client;
@property (nonatomic, strong, nullable) NSURLSessionTask *currentTask;
@end

@implementation RDRArticleStore

- (instancetype)init {
    if ((self = [super init])) {
        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
        _feedURL = [defaults URLForKey:kFeedURLKey];
        _feedTitle = [defaults stringForKey:kFeedTitleKey];
        _readIdentifiers = [NSMutableSet setWithArray:[defaults stringArrayForKey:kReadIdentifiersKey] ?: @[]];
        _mutableArticles = [NSMutableArray array];
        _state = _feedURL ? RDRStoreStateIdle : RDRStoreStateNoFeed;
        if (_feedURL) {
            _client = [[RDRFeedClient alloc] initWithFeedURL:_feedURL];
            [_mutableArticles addObjectsFromArray:[self savedArticles]];
        }
    }
    return self;
}

- (NSArray<RDRArticle *> *)articles {
    return [self.mutableArticles copy];
}

- (NSUInteger)unreadCount {
    NSPredicate *unread = [NSPredicate predicateWithBlock:^BOOL(RDRArticle *article, NSDictionary *bindings) {
        return ![self.readIdentifiers containsObject:article.identifier];
    }];
    return [self.mutableArticles filteredArrayUsingPredicate:unread].count;
}

- (BOOL)hasMore {
    return self.nextPage > 0;
}

- (void)notify {
    [[NSNotificationCenter defaultCenter] postNotificationName:RDRStoreDidChangeNotification object:self];
}

#pragma mark - Loading

- (void)subscribeToFeedAtURL:(NSURL *)url {
    [self.currentTask cancel];
    self.currentTask = nil;
    if (![url isEqual:self.feedURL]) {
        [self.mutableArticles removeAllObjects];
        self.feedTitle = nil;
        self.nextPage = 0;
    }
    self.feedURL = url;
    self.client = url ? [[RDRFeedClient alloc] initWithFeedURL:url] : nil;
    self.state = url ? RDRStoreStateIdle : RDRStoreStateNoFeed;
    self.showsSavedCopy = NO;
    self.refreshError = nil;
    self.loadMoreError = nil;
    [[NSUserDefaults standardUserDefaults] setURL:url forKey:kFeedURLKey];
    [self notify];
    if (url) {
        [self refresh];
    }
}

- (void)refresh {
    if (!self.client || self.state == RDRStoreStateRefreshing) {
        return;
    }
    [self.currentTask cancel]; // a page that is still loading belongs to the old list
    self.state = RDRStoreStateRefreshing;
    self.loadMoreError = nil;
    [self notify];

    __weak typeof(self) weakSelf = self;
    self.currentTask = [self.client fetchPage:1 completion:^(RDRFeedPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        self.currentTask = nil;
        self.state = RDRStoreStateIdle;
        self.refreshError = error;
        self.showsSavedCopy = error != nil && self.mutableArticles.count > 0;
        if (page) {
            self.feedTitle = page.feedTitle;
            [self.mutableArticles setArray:page.articles];
            self.nextPage = page.nextPage;
            [self save];
        }
        [self notify];
    }];
}

- (void)loadMore {
    if (self.state != RDRStoreStateIdle || !self.hasMore) {
        return;
    }
    self.state = RDRStoreStateLoadingMore;
    self.loadMoreError = nil;
    [self notify];

    __weak typeof(self) weakSelf = self;
    self.currentTask = [self.client fetchPage:self.nextPage completion:^(RDRFeedPage *page, NSError *error) {
        __strong typeof(weakSelf) self = weakSelf;
        if (!self) {
            return;
        }
        self.currentTask = nil;
        self.state = RDRStoreStateIdle;
        self.loadMoreError = error;
        if (page) {
            // An article published meanwhile moves the pages: the last ones come twice.
            for (RDRArticle *article in page.articles) {
                if (![self.mutableArticles containsObject:article]) {
                    [self.mutableArticles addObject:article];
                }
            }
            self.nextPage = page.nextPage;
            [self save];
        }
        [self notify];
    }];
}

#pragma mark - Read state

- (BOOL)isRead:(RDRArticle *)article {
    return [self.readIdentifiers containsObject:article.identifier];
}

- (void)setRead:(BOOL)read forArticle:(RDRArticle *)article {
    if (read == [self isRead:article]) {
        return;
    }
    if (read) {
        [self.readIdentifiers addObject:article.identifier];
    } else {
        [self.readIdentifiers removeObject:article.identifier];
    }
    [self saveReadIdentifiers];
    [[NSNotificationCenter defaultCenter] postNotificationName:RDRStoreArticleDidChangeNotification
                                                        object:self
                                                      userInfo:@{ RDRStoreArticleKey : article }];
}

- (void)markAllRead {
    [self.readIdentifiers addObjectsFromArray:[self.mutableArticles valueForKey:@"identifier"]];
    [self saveReadIdentifiers];
    [self notify];
}

- (void)saveReadIdentifiers {
    [[NSUserDefaults standardUserDefaults] setObject:self.readIdentifiers.allObjects forKey:kReadIdentifiersKey];
}

#pragma mark - Offline copy

- (NSURL *)savedArticlesURL {
    NSURL *caches = [[NSFileManager defaultManager] URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    return [caches URLByAppendingPathComponent:@"Articles.archive"];
}

- (NSArray<RDRArticle *> *)savedArticles {
    NSData *data = [NSData dataWithContentsOfURL:[self savedArticlesURL]];
    if (!data) {
        return @[];
    }
    NSError *error = nil;
    NSSet *classes = [NSSet setWithObjects:[NSArray class], [RDRArticle class], nil];
    NSArray *articles = [NSKeyedUnarchiver unarchivedObjectOfClasses:classes fromData:data error:&error];
    if (!articles) {
        NSLog(@"Reader: the saved articles cannot be read: %@", error);
    }
    return articles ?: @[];
}

- (void)save {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:self.feedTitle forKey:kFeedTitleKey];
    NSArray *articles = self.articles;
    if (articles.count > kMaxSavedArticles) {
        articles = [articles subarrayWithRange:NSMakeRange(0, kMaxSavedArticles)];
    }
    NSError *error = nil;
    NSData *data = [NSKeyedArchiver archivedDataWithRootObject:articles requiringSecureCoding:YES error:&error];
    if (![data writeToURL:[self savedArticlesURL] options:NSDataWritingAtomic error:&error]) {
        NSLog(@"Reader: cannot save the articles: %@", error);
    }
}

@end
