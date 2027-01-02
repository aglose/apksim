// Streams that are downloaded, and played when nobody serves them any more.
#import "Check.h"

@interface Saver : NSObject <AVAssetDownloadDelegate>
@property NSMutableArray<NSString *> *said;
@property NSURL *place;
@property NSError *error;
@property BOOL over;
@property int times;  // that it ended
@property CMTimeRange last, expected;
@property NSArray *variants;
@property (copy) void (^each)(NSURLSessionTask *);
@end
@implementation Saver
- (instancetype)init {
  if ((self = [super init])) _said = [NSMutableArray array];
  return self;
}
- (void)say:(NSString *)what {
  if (![_said.lastObject isEqual:what]) [_said addObject:what];
}
- (void)URLSession:(NSURLSession *)s assetDownloadTask:(AVAssetDownloadTask *)t willDownloadToURL:(NSURL *)place {
  [self say:@"to"];
  self.place = place;
}
- (void)URLSession:(NSURLSession *)s assetDownloadTask:(AVAssetDownloadTask *)t willDownloadVariants:(NSArray *)variants {
  [self say:@"variants"];
  self.variants = variants;
}
- (void)URLSession:(NSURLSession *)s assetDownloadTask:(AVAssetDownloadTask *)t didResolveMediaSelection:(AVMediaSelection *)m { [self say:@"selection"]; }
- (void)URLSession:(NSURLSession *)s assetDownloadTask:(AVAssetDownloadTask *)t didLoadTimeRange:(CMTimeRange)range totalTimeRangesLoaded:(NSArray *)all timeRangeExpectedToLoad:(CMTimeRange)expected {
  [self say:@"range"];
  self.last = range;
  self.expected = expected;
  INT(all.count, 1);
  CHECK(CMTimeCompare(CMTimeRangeGetEnd([all[0] CMTimeRangeValue]), CMTimeRangeGetEnd(range)) == 0);
  if (self.each) self.each(t);
}
- (void)URLSession:(NSURLSession *)s assetDownloadTask:(AVAssetDownloadTask *)t didFinishDownloadingToURL:(NSURL *)place {
  [self say:@"finished"];
  SAME(place, self.place);
}
- (void)URLSession:(NSURLSession *)s aggregateAssetDownloadTask:(AVAggregateAssetDownloadTask *)t willDownloadToURL:(NSURL *)place {
  [self say:@"to"];
  self.place = place;
}
- (void)URLSession:(NSURLSession *)s aggregateAssetDownloadTask:(AVAggregateAssetDownloadTask *)t didLoadTimeRange:(CMTimeRange)range totalTimeRangesLoaded:(NSArray *)all timeRangeExpectedToLoad:(CMTimeRange)expected forMediaSelection:(AVMediaSelection *)m {
  [self say:@"range"];
}
- (void)URLSession:(NSURLSession *)s aggregateAssetDownloadTask:(AVAggregateAssetDownloadTask *)t didCompleteForMediaSelection:(AVMediaSelection *)m {
  AVMediaSelectionGroup *g = [t.URLAsset mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible];
  [self say:[m selectedMediaOptionInMediaSelectionGroup:g].displayName ?: @"none"];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)t didCompleteWithError:(NSError *)error {
  self.error = error;
  self.times++;
  self.over = YES;
}
@end

static AVAssetDownloadURLSession *session(Saver *s) {
  return [AVAssetDownloadURLSession sessionWithConfiguration:[NSURLSessionConfiguration backgroundSessionConfigurationWithIdentifier:NSUUID.UUID.UUIDString]
                                       assetDownloadDelegate:s
                                               delegateQueue:NSOperationQueue.mainQueue];
}
static AVURLAsset *asset(NSString *name) { return [AVURLAsset URLAssetWithURL:remote(name) options:nil]; }
static NSInteger served_(void) { return [[NSString stringWithContentsOfURL:remote(@"count") encoding:NSUTF8StringEncoding error:NULL] integerValue]; }
static BOOL there(NSURL *u) { return u && [NSFileManager.defaultManager fileExistsAtPath:u.path]; }
static Saver *save(NSString *name, NSDictionary *options) {
  Saver *s = [Saver new];
  AVAssetDownloadTask *t = [session(s) assetDownloadTaskWithURLAsset:asset(name) assetTitle:@"A/title: 1" assetArtworkData:nil options:options];
  INT(t.state, NSURLSessionTaskStateSuspended);
  [t resume];
  WAIT(s.over);
  if (!s.error) INT(t.progress.completedUnitCount, t.progress.totalUnitCount);
  return s;
}
static void playsWithoutServer(NSURL *place, double seconds) {
  NSInteger before = served_();
  // As an app does it at its next start: from the path below its home folder.
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:[[NSURL fileURLWithPath:NSHomeDirectory()] URLByAppendingPathComponent:place.relativePath] options:nil];
  CHECK(a.assetCache.isPlayableOffline);
  AVPlayer *p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:a]];
  WAIT(p.currentItem.status);
  INT(p.currentItem.status, AVPlayerItemStatusReadyToPlay);
  NEAR(CMTimeGetSeconds(a.duration), seconds, 0.1);
  [p play];
  WAIT(CMTimeGetSeconds(p.currentTime) > seconds - 0.4);
  INT(served_(), before + 1);
}

void check_saved(void) {
  Saver *s = save(@"tongues.m3u8", nil);
  SAME(s.error, nil);
  SAME([s.said componentsJoinedByString:@" "], @"to variants selection range finished");
  CHECK([s.place.relativePath hasPrefix:@"Library/"]);
  SAME(s.place.pathExtension, @"movpkg");
  NEAR(CMTimeGetSeconds(s.expected.duration), 1, 0.01);
  INT(s.variants.count, 1);
  playsWithoutServer(s.place, 1);
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:s.place options:nil];
  AVMediaSelectionGroup *g = [a mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible];
  INT([a.assetCache mediaSelectionOptionsInMediaSelectionGroup:g].count, 3);  // by default all of them
  SAME(asset(@"short.m3u8").assetCache, nil);

  AVMutableAssetDownloadStorageManagementPolicy *policy = [AVMutableAssetDownloadStorageManagementPolicy new];
  policy.priority = AVAssetDownloadedAssetEvictionPriorityImportant;
  policy.expirationDate = [NSDate dateWithTimeIntervalSince1970:4e9];
  AVAssetDownloadStorageManager *m = AVAssetDownloadStorageManager.sharedDownloadStorageManager;
  SAME([m storageManagementPolicyForURL:s.place], nil);
  [m setStorageManagementPolicy:policy forURL:s.place];
  SAME([m storageManagementPolicyForURL:s.place].priority, AVAssetDownloadedAssetEvictionPriorityImportant);
  SAME([m storageManagementPolicyForURL:s.place].expirationDate, policy.expirationDate);

  // Locked by a key that anybody may fetch: it stays locked beside its key.
  s = save(@"locked.m3u8", nil);
  SAME(s.error, nil);
  playsWithoutServer(s.place, CMTimeGetSeconds(s.expected.duration));
  NSData *one = nil, *lock = [NSData dataWithContentsOfURL:remote(@"locked0.ts")];
  for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:s.place.path error:NULL])
    if ([name hasSuffix:@"-0.ts"]) one = [NSData dataWithContentsOfURL:[s.place URLByAppendingPathComponent:name]];
  CHECK(lock.length && [one isEqual:lock]);

  s = save(@"parts.m3u8", nil);  // fragments, with a map
  SAME(s.error, nil);
  playsWithoutServer(s.place, CMTimeGetSeconds(s.expected.duration));

  // Dates go along.
  s = save(@"notes.m3u8", nil);
  a = [AVURLAsset URLAssetWithURL:s.place options:nil];
  AVPlayer *p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:a]];
  WAIT(p.currentItem.status);
  NEAR(p.currentItem.currentDate.timeIntervalSince1970, 1709247599.5, 0.01);

  // What cannot be had.
  for (NSString *name in @[ @"live.m3u8", @"n0.ts", @"nothing.m3u8", @"hole.m3u8" ]) {
    s = save(name, nil);
    CHECK(s.error);
    CHECK(![s.said containsObject:@"finished"]);
    CHECK(!there(s.place));
  }
}

void check_variants(void) {
  double (^width)(Saver *) = ^(Saver *s) { return ((AVAssetVariant *)s.variants.firstObject).videoAttributes.presentationSize.width; };
  NEAR(width(save(@"choice.m3u8", nil)), 640, 0);  // the largest one
  NEAR(width(save(@"choice.m3u8", @{AVAssetDownloadTaskMinimumRequiredMediaBitrateKey : @150000})), 320, 0);
  NEAR(width(save(@"choice.m3u8", @{AVAssetDownloadTaskMinimumRequiredPresentationSizeKey : [NSValue valueWithCGSize:CGSizeMake(200, 100)]})), 320, 0);

  AVURLAsset *a = asset(@"choice.m3u8");
  AVAssetDownloadConfiguration *c = [AVAssetDownloadConfiguration downloadConfigurationWithAsset:a title:@""];
  CHECK(c.optimizesAuxiliaryContentConfigurations && !c.downloadsInterstitialAssets);
  c.primaryContentConfiguration.variantQualifiers =
      @[ [AVAssetVariantQualifier assetVariantQualifierWithPredicate:[NSPredicate predicateWithFormat:@"peakBitRate > 50000 AND peakBitRate < 150000"]] ];
  AVAssetDownloadContentConfiguration *more = [AVAssetDownloadContentConfiguration new];
  more.variantQualifiers = @[ [AVAssetVariantQualifier
      assetVariantQualifierWithPredicate:[AVAssetVariantQualifier predicateForPresentationWidth:320 operatorType:NSEqualToPredicateOperatorType]] ];
  c.auxiliaryContentConfigurations = @[ more ];
  Saver *s = [Saver new];
  AVAssetDownloadTask *t = [session(s) assetDownloadTaskWithConfiguration:c];
  [t resume];
  WAIT(s.over);
  SAME(s.error, nil);
  INT(s.variants.count, 2);
  NEAR(width(s), 160, 0);
  a = [AVURLAsset URLAssetWithURL:s.place options:nil];
  INT(a.variants.count, 2);
  INT([a mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible].options.count, 1);  // only what is chosen by itself

  // Several selections, one after the other.
  a = asset(@"tongues.m3u8");
  AVMediaSelectionGroup *g = [a mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible];
  AVMutableMediaSelection *german = [a.preferredMediaSelection mutableCopy];
  if (g.options.count > 1) [german selectMediaOption:g.options[1] inMediaSelectionGroup:g];
  s = [Saver new];
  [[session(s) aggregateAssetDownloadTaskWithURLAsset:a mediaSelections:@[ a.preferredMediaSelection, german ] assetTitle:@"" assetArtworkData:nil options:nil] resume];
  WAIT(s.over);
  SAME(s.error, nil);
  SAME([s.said componentsJoinedByString:@" "], @"to range English range Deutsch");
  INT([[AVURLAsset URLAssetWithURL:s.place options:nil] mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible].options.count, 2);

  // Cancelled on the way: nothing is left.
  s = [Saver new];
  s.each = ^(NSURLSessionTask *task) { [task cancel]; };
  t = [session(s) assetDownloadTaskWithURLAsset:asset(@"notes.m3u8") assetTitle:@"x" assetArtworkData:nil options:nil];
  [t resume];
  WAIT(s.over);
  INT(s.error.code, NSURLErrorCancelled);
  WAIT(!there(t.destinationURL));
  AVAssetDownloadURLSession *over = session(s);
  [over invalidateAndCancel];
  SAME([over assetDownloadTaskWithURLAsset:a assetTitle:@"x" assetArtworkData:nil options:nil], nil);
}

// Cancelled at any moment it ends once, with nothing left of it; a part of a film that nobody could play is no film.
void check_stops(void) {
  NSMutableArray<Saver *> *all = [NSMutableArray array];
  NSMutableArray<AVAssetDownloadTask *> *tasks = [NSMutableArray array];
  for (int i = 0; i < 8; i++) {
    Saver *s = [Saver new];
    AVAssetDownloadTask *t = [session(s) assetDownloadTaskWithURLAsset:asset(@"notes.m3u8") assetTitle:@"x" assetArtworkData:nil options:nil];
    [all addObject:s], [tasks addObject:t];
    [t resume];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, i * 4 * NSEC_PER_MSEC), dispatch_get_global_queue(0, 0), ^{ [t cancel]; });
  }
  for (Saver *s in all) WAIT(s.over);
  rest(0.2);
  for (NSUInteger i = 0; i < all.count; i++) {
    INT(all[i].times, 1);
    INT([all[i].said containsObject:@"finished"], !all[i].error);
    INT(there(all[i].place ?: tasks[i].destinationURL), !all[i].error);
  }
  for (NSString *name in @[ @"half.m3u8", @"open.m3u8" ]) {  // the second variant is locked, or goes on
    AVAssetDownloadConfiguration *c = [AVAssetDownloadConfiguration downloadConfigurationWithAsset:asset(name) title:@""];
    c.primaryContentConfiguration.variantQualifiers = @[ [AVAssetVariantQualifier assetVariantQualifierWithPredicate:[NSPredicate predicateWithFormat:@"peakBitRate < 150000"]] ];
    AVAssetDownloadContentConfiguration *more = [AVAssetDownloadContentConfiguration new];
    more.variantQualifiers = @[ [AVAssetVariantQualifier assetVariantQualifierWithPredicate:[NSPredicate predicateWithFormat:@"peakBitRate > 150000"]] ];
    c.auxiliaryContentConfigurations = @[ more ];
    Saver *s = [Saver new];
    [[session(s) assetDownloadTaskWithConfiguration:c] resume];
    WAIT(s.over);
    CHECK(s.error);
    CHECK(![s.said containsObject:@"finished"] && !there(s.place));
  }
}
