// Where films come from: a server that gives parts, the app itself, a station without an end. And what files say in words.
#import "Clips.h"

static int asks(NSString *path, NSString *range) {  // how often the server was asked for it; nil: for any part
  int n = 0;
  for (NSString *line in [[NSString stringWithContentsOfURL:remote(@"asked") encoding:NSUTF8StringEncoding error:NULL] componentsSeparatedByString:@"\n"])
    n += [line hasPrefix:F(@"%@ %@", path, range ?: @"")];
  return n;
}
static AVURLAsset *loaded(NSURL *url) {  // or failed
  AVURLAsset *a = [AVURLAsset assetWithURL:url];
  __block BOOL over = NO;
  [a loadValuesAsynchronouslyForKeys:@[ @"duration" ] completionHandler:^{ over = YES; }];
  WAIT(over);
  return a;
}
static NSString *result(AVURLAsset *a) {  // "3 s", or its error
  NSError *error;
  if ([a statusOfValueForKey:@"duration" error:&error] == AVKeyValueStatusLoaded) return F(@"%.3g s", CMTimeGetSeconds(a.duration));
  return F(@"%@ %ld", error.domain, (long)error.code);
}
static NSString *asked(void) { return [NSString stringWithContentsOfURL:remote(@"asked") encoding:NSUTF8StringEncoding error:NULL]; }

void check_ranges(void) {
  NSHTTPCookie *cookie = [NSHTTPCookie cookieWithProperties:@{NSHTTPCookieName : @"a", NSHTTPCookieValue : @"b", NSHTTPCookieDomain : @"127.0.0.1", NSHTTPCookiePath : @"/"}];
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:remote(@"ranges/film.mp4")
                                      options:@{@"AVURLAssetHTTPHeaderFieldsKey" : @{@"X-Token" : @"secret"}, AVURLAssetHTTPUserAgentKey : @"Films/1", AVURLAssetHTTPCookiesKey : @[ cookie ]}];
  AVPlayer *p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:a]];
  Diary *d = [Diary new];
  [d hear:AVPlayerItemNewAccessLogEntryNotification of:p.currentItem as:@"log"];
  CHECK(!p.currentItem.accessLog);
  [p play];
  WAIT([d count:@"log"]);
  WAIT(CMTimeGetSeconds(p.currentTime) > 0.1);
  NEAR(CMTimeGetSeconds(p.currentItem.duration), 3, 0.05);
  INT(a.metadata.count > 0, 1);
  NSArray *lines = [asked() componentsSeparatedByString:@"\n"];
  INT(lines.count, 2);  // the first megabyte and the last one, of more than five
  SAME(lines.firstObject, @"/ranges/film.mp4 bytes=0-1048575 secret Films/1 a=b");
  CHECK([lines.lastObject hasPrefix:@"/ranges/film.mp4 bytes=5242880-"]);
  AVPlayerItemAccessLogEvent *e = p.currentItem.accessLog.events.firstObject;
  INT(e.numberOfMediaRequests, 2);
  CHECK(e.numberOfBytesTransferred > 1 << 20 && e.numberOfBytesTransferred < 3 << 20);
  SAME(e.URI, remote(@"ranges/film.mp4").absoluteString);
  SAME(e.serverAddress, @"127.0.0.1");
  CHECK(e.durationWatched > 0 && e.playbackStartDate && e.numberOfDroppedVideoFrames < 0);
  [d stop];

  p = [AVPlayer playerWithURL:remote(@"absent.mp4")];
  [d hear:AVPlayerItemNewErrorLogEntryNotification of:p.currentItem as:@"error"];
  WAIT([d count:@"error"]);
  AVPlayerItemErrorLogEvent *wrong = p.currentItem.errorLog.events.firstObject;
  INT(wrong.errorStatusCode, 404);
  SAME(wrong.errorDomain, NSURLErrorDomain);
  [d stop];
}

// Servers that send something else than they were asked for.
void check_answers(void) {
  SAME(result(loaded(remote(@"odd/whole/film.mp4"))), @"3 s");
  INT(asks(@"/odd/whole/film.mp4", nil), 1);  // all of it has come: it is not fetched again
  SAME(result(loaded(remote(@"odd/behind/film.mp4"))), @"3 s");
  SAME(result(loaded(remote(@"odd/less/film.mp4"))), @"3 s");
  INT(asks(@"/odd/less/film.mp4", @"all"), 0);  // the rest is asked for, not everything once more
  SAME(result(loaded(remote(@"odd/senseless/film.mp4"))), @"3 s");
  INT(asks(@"/odd/senseless/film.mp4", @"all"), 1);
  // Another film, or another part, is no damaged file.
  NSString *senseless = F(@"NSURLErrorDomain %ld", (long)NSURLErrorCannotParseResponse);
  SAME(result(loaded(remote(@"odd/grown/film.mp4"))), senseless);
  SAME(result(loaded(remote(@"odd/elsewhere/film.mp4"))), senseless);
  SAME(result(loaded(remote(@"odd/other/film.mp4"))), senseless);
  SAME(result(loaded(remote(@"odd/gone/film.mp4"))), F(@"NSURLErrorDomain %ld", (long)NSURLErrorBadServerResponse));
  // Who says how long it is, is no radio station, however long it takes.
  AVURLAsset *late = loaded(remote(@"odd/late/sound.mp3"));
  NEAR(CMTimeGetSeconds(late.duration), 2, 0.1);

  // Cookies go where they belong, also after a redirection, and beside those that the app has anyway.
  NSHTTPCookie * (^cookie)(NSString *, NSString *, BOOL) = ^(NSString *name, NSString *domain, BOOL secure) {
    NSMutableDictionary *p = [@{NSHTTPCookieName : name, NSHTTPCookieValue : @"1", NSHTTPCookieDomain : domain, NSHTTPCookiePath : @"/"} mutableCopy];
    if (secure) p[NSHTTPCookieSecure] = @"TRUE";
    return [NSHTTPCookie cookieWithProperties:p];
  };
  NSHTTPCookie *shared = cookie(@"shared", @"127.0.0.1", NO);
  [NSHTTPCookieStorage.sharedHTTPCookieStorage setCookie:shared];
  NSArray *mine = @[ cookie(@"mine", @"127.0.0.1", NO), cookie(@"bank", @"bank.example", NO), cookie(@"sealed", @"127.0.0.1", YES) ];
  AVURLAsset *a = [AVURLAsset URLAssetWithURL:remote(@"hop") options:@{AVURLAssetHTTPCookiesKey : mine}];
  CHECK(a.playable);
  [NSHTTPCookieStorage.sharedHTTPCookieStorage deleteCookie:shared];
  for (NSString *line in [asked() componentsSeparatedByString:@"\n"]) {
    if (![line hasPrefix:@"/ranges/turned.mov"]) continue;
    check_result([line containsString:@"mine=1"] && [line containsString:@"shared=1"] && ![line containsString:@"bank"] && ![line containsString:@"sealed"], __FILE__, __LINE__, line);
  }
  CHECK(asks(@"/ranges/turned.mov", nil) > 0);
  INT(NSHTTPCookieStorage.sharedHTTPCookieStorage.cookies.count, 0);
}

static NSString *held(void) { return [NSString stringWithContentsOfURL:remote(@"held") encoding:NSUTF8StringEncoding error:NULL]; }
#define LEFT WAIT([held() hasPrefix:@"0 "])  // nobody waits for an answer of the server any more

// Loads that nobody wants any more.
void check_leaving(void) {
  for (int i = 0; i < 150; i++) {  // at any moment, also between two requests
    @autoreleasepool {
      AVURLAsset *a = [AVURLAsset assetWithURL:remote(@"odd/senseless/cancelled.mp4")];
      [a loadValuesAsynchronouslyForKeys:@[ @"duration" ] completionHandler:nil];
      usleep(i * 400);
      [a cancelLoading];
    }
  }
  for (int i = 0; i < 20; i++) {  // at once, and later
    AVURLAsset *a = [AVURLAsset assetWithURL:remote(@"hold/cancelled")];
    __block BOOL over = NO;
    [a loadValuesAsynchronouslyForKeys:@[ @"duration" ] completionHandler:^{ over = YES; }];
    usleep(i * 1000);
    [a cancelLoading];
    WAIT(over);
    INT([a statusOfValueForKey:@"duration" error:NULL], AVKeyValueStatusCancelled);
  }
  PASS(0.5);  // a request that is still to come would come now
  LEFT;
  __weak AVAsset *weak;
  __block BOOL told = NO;
  int before = [[held() componentsSeparatedByString:@" "].lastObject intValue];
  @autoreleasepool {
    AVURLAsset *a = [AVURLAsset assetWithURL:remote(@"hold/dropped")];
    [a loadValuesAsynchronouslyForKeys:@[ @"duration" ] completionHandler:^{ told = YES; }];
    weak = a;
    WAIT([[held() componentsSeparatedByString:@" "].lastObject intValue] > before);
    a = nil;
  }
  WAIT(!weak);
  WAIT(told);
  LEFT;
}

static long memory(void) {  // KB of its own, without what is mapped from files
  char line[256];
  long kb = -1;
  FILE *f = fopen("/proc/self/status", "r");
  while (f && fgets(line, sizeof line, f)) sscanf(line, "RssAnon: %ld", &kb);
  if (f) fclose(f);
  return kb;
}
static BOOL mapped(const char *part) {  // whether a file of that name is still there for us
  char line[4096];
  BOOL any = NO;
  FILE *f = fopen("/proc/self/maps", "r");
  while (f && fgets(line, sizeof line, f)) any |= strstr(line, part) != NULL;
  if (f) fclose(f);
  return any;
}
// Films are larger than the memory: of one on the device only what is looked at is read, and afterwards nothing stays.
void check_memory(void) {
  enum { LARGE = 600 << 20 };
  NSData *film = [NSData dataWithContentsOfURL:clip(@"film.mp4")];
  NSURL *place = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"checkplayer-large.mp4"]];
  FILE *f = fopen(place.fileSystemRepresentation, "wb");
  NSUInteger at = [film rangeOfData:[NSData dataWithBytes:"moov" length:4] options:0 range:NSMakeRange(0, film.length)].location - 4;
  uint32_t hole[2] = {CFSwapInt32HostToBig(LARGE), CFSwapInt32HostToBig('free')};
  fwrite(film.bytes, 1, at, f);
  fwrite(hole, 1, 8, f);
  fseek(f, LARGE - 8, SEEK_CUR);  // on the disk there is nothing of it
  fwrite((const uint8_t *)film.bytes + at, 1, film.length - at, f);
  fclose(f);
  long before = memory();
  AVURLAsset *a = loaded(place);
  SAME(result(a), @"3 s");
  long grown = (memory() - before) >> 10;
  check_result(before > 0 && grown < 200, __FILE__, __LINE__, F(@"a film of 600 MB takes %ld MB", grown));
  CHECK(!mapped("checkplayer-large"));
  unlink(place.fileSystemRepresentation);
  AVURLAsset *other = loaded(remote(@"odd/whole/again.mp4"));  // 5 MB, which came into a file
  SAME(result(other), @"3 s");
  CHECK(!mapped("apksim-media-"));
}

// ---- The app delivers ----
@interface Deliverer : NSObject <AVAssetResourceLoaderDelegate>
@property (nonatomic) NSData *data;
@property (nonatomic) BOOL noRanges, waits;
@property (nonatomic) NSURL *to;  // where "moved" and "later" are
@property (nonatomic, readonly) NSMutableArray<NSString *> *asked;
@end
@implementation Deliverer
- (instancetype)init {
  if ((self = [super init])) _asked = [NSMutableArray array];
  return self;
}
- (BOOL)resourceLoader:(AVAssetResourceLoader *)loader shouldWaitForLoadingOfRequestedResource:(AVAssetResourceLoadingRequest *)r {
  AVAssetResourceLoadingDataRequest *d = r.dataRequest;
  NSString *host = r.request.URL.host;
  @synchronized(_asked) {
    [_asked addObject:F(@"%@%lld+%ld%@", r.contentInformationRequest ? @"info " : @"", d.requestedOffset, (long)d.requestedLength, d.requestsAllDataToEndOfResource ? @" all" : @"")];
  }
  if ([host isEqual:@"refused"]) return NO;
  if (_waits) return YES;
  if ([host isEqual:@"moved"] || ([host isEqual:@"later"] && !r.contentInformationRequest)) {
    r.redirect = [NSURLRequest requestWithURL:_to ?: remote(@"film.mp4")];
    r.response = [[NSHTTPURLResponse alloc] initWithURL:r.request.URL statusCode:302 HTTPVersion:nil headerFields:nil];
    [r finishLoading];
    return YES;
  }
  if ([host isEqual:@"broken"]) {
    [r finishLoadingWithError:[NSError errorWithDomain:@"Films" code:7 userInfo:nil]];
    return YES;
  }
  r.contentInformationRequest.contentType = AVFileTypeMPEG4;
  r.contentInformationRequest.contentLength = _data.length;
  r.contentInformationRequest.byteRangeAccessSupported = !_noRanges;
  NSUInteger end = MIN(_data.length, (NSUInteger)(d.requestedOffset + d.requestedLength));
  dispatch_async(dispatch_get_global_queue(0, 0), ^{  // in small parts, from elsewhere
    while (d.currentOffset < (long long)end) {
      NSUInteger from = (NSUInteger)d.currentOffset;
      [d respondWithData:[self.data subdataWithRange:NSMakeRange(from, MIN(5000, end - from))]];
    }
    [r finishLoading];
  });
  return YES;
}
- (void)resourceLoader:(AVAssetResourceLoader *)loader didCancelLoadingRequest:(AVAssetResourceLoadingRequest *)r {
  @synchronized(_asked) {
    [_asked addObject:r.cancelled ? @"cancelled" : @"cancelled?"];
  }
}
@end
static AVURLAsset *own(NSString *host, Deliverer *d, dispatch_queue_t queue) {
  AVURLAsset *a = [AVURLAsset assetWithURL:[NSURL URLWithString:F(@"films://%@/film.mp4", host)]];
  [a.resourceLoader setDelegate:d queue:queue];
  return a;
}
static BOOL even(NSMutableArray *asked) {  // as many requests as there are ends
  @synchronized(asked) {
    int n = 0;
    for (NSString *s in asked) n += [s isEqual:@"cancelled"] ? -1 : 1;
    return !n;
  }
}
void check_loader(void) {
  Deliverer *d = [Deliverer new];
  d.data = [NSData dataWithContentsOfURL:clip(@"film.mp4")];
  long all = (long)d.data.length;
  AVPlayer *p = [AVPlayer playerWithPlayerItem:[AVPlayerItem playerItemWithAsset:own(@"parts", d, dispatch_get_main_queue())]];
  WAIT(p.currentItem.status != AVPlayerItemStatusUnknown);
  INT(p.currentItem.status, AVPlayerItemStatusReadyToPlay);
  SAME(d.asked, (@[ @"info 0+2", F(@"0+%ld", all) ]));

  d.noRanges = YES;
  [d.asked removeAllObjects];
  AVURLAsset *a = own(@"whole", d, dispatch_queue_create("films", NULL));
  NEAR(CMTimeGetSeconds(a.duration), 3, 0.05);  // waits for it, while another queue delivers
  SAME(d.asked, (@[ @"info 0+2", F(@"0+%ld all", all) ]));

  dispatch_queue_t queue = dispatch_queue_create("more films", NULL);
  NEAR(CMTimeGetSeconds(own(@"moved", d, queue).duration), 3, 0.05);
  NSError *error;
  a = own(@"refused", d, queue);
  INT(a.tracks.count, 0);
  [a statusOfValueForKey:@"tracks" error:&error];
  INT(error.code, NSURLErrorUnsupportedURL);
  a = own(@"broken", d, queue);
  INT(a.tracks.count, 0);
  [a statusOfValueForKey:@"tracks" error:&error];
  SAME(error.domain, @"Films");

  d.waits = YES;
  [d.asked removeAllObjects];
  a = own(@"never", d, dispatch_get_main_queue());
  INT(a.tracks.count, 0);  // it cannot wait here for what only this thread delivers
  WAIT(d.asked.count == 1);
  [a cancelLoading];
  WAIT(d.asked.count == 2);
  SAME(d.asked.lastObject, @"cancelled");
  INT([a statusOfValueForKey:@"tracks" error:NULL], AVKeyValueStatusCancelled);

  // One for a server never asks the delegate, so it can be waited for here.
  a = [AVURLAsset assetWithURL:remote(@"film.mp4")];
  [a.resourceLoader setDelegate:d queue:dispatch_get_main_queue()];
  NEAR(CMTimeGetSeconds(a.duration), 3, 0.05);

  [d.asked removeAllObjects];  // whoever was asked is told that it is over, also when that comes at once
  for (int i = 0; i < 20; i++) {
    a = own(@"never", d, queue);
    [a loadValuesAsynchronouslyForKeys:@[ @"duration" ] completionHandler:nil];
    usleep(i * 200);
    [a cancelLoading];
  }
  PASS(0.5);
  WAIT(even(d.asked));
  @synchronized(d.asked) {
    [d.asked removeAllObjects];
  }
  __weak AVURLAsset *weakAsset;
  @autoreleasepool {
    a = own(@"never", d, dispatch_get_main_queue());
    weakAsset = a;
    [a loadValuesAsynchronouslyForKeys:@[ @"duration" ] completionHandler:nil];
    WAIT(d.asked.count == 1);
    a = nil;
  }
  WAIT(!weakAsset);
  WAIT(d.asked.count == 2);
  __weak Deliverer *weakDelegate = d;
  @autoreleasepool {
    a = own(@"never", d, queue);
    [a loadValuesAsynchronouslyForKeys:@[ @"duration" ] completionHandler:nil];
    WAIT(d.asked.count == 3);
    p = nil;
    a = nil;
    d = nil;
  }
  WAIT(!weakDelegate);
}

// Where the app sends us, it goes on as if that had been asked for: in parts, without an end, and until it is cancelled.
void check_redirects(void) {
  Deliverer *d = [Deliverer new];
  d.data = [NSData dataWithContentsOfURL:clip(@"film.mp4")];
  dispatch_queue_t queue = dispatch_queue_create("redirects", NULL);
  d.to = remote(@"ranges/short.mp4");
  AVURLAsset *a = own(@"moved", d, queue);
  AVPlayerItem *i = [AVPlayerItem playerItemWithAsset:a];
  AVPlayer *p = [AVPlayer playerWithPlayerItem:i];
  [p play];
  WAIT(i.accessLog);
  NEAR(CMTimeGetSeconds(a.duration), 1, 0.05);
  INT(asks(@"/ranges/short.mp4", nil), 2);  // the first megabyte and the last one, of more than five
  AVPlayerItemAccessLogEvent *e = i.accessLog.events.firstObject;
  INT(e.numberOfMediaRequests, 3);  // with the one to the app
  CHECK(e.numberOfBytesTransferred > 1 << 20 && e.numberOfBytesTransferred < 3 << 20);
  d.to = remote(@"radio");
  a = own(@"moved", d, queue);
  CHECK(CMTIME_IS_INDEFINITE(a.duration) && a.playable);
  d.to = nil;
  NEAR(CMTimeGetSeconds(own(@"later", d, queue).duration), 3, 0.05);  // in the middle of it
  d.to = remote(@"ranges/film.mp4");  // which is another one
  a = own(@"later", d, queue);
  INT(a.tracks.count, 0);
  SAME(result(a), F(@"NSURLErrorDomain %ld", (long)NSURLErrorCannotParseResponse));
  d.to = remote(@"absent.mp4");
  a = own(@"moved", d, queue);
  INT(a.tracks.count, 0);
  SAME(result(a), F(@"NSURLErrorDomain %ld", (long)NSURLErrorFileDoesNotExist));
  d.to = remote(@"hold/redirected");
  int before = [[held() componentsSeparatedByString:@" "].lastObject intValue];
  a = own(@"moved", d, queue);
  [a loadValuesAsynchronouslyForKeys:@[ @"duration" ] completionHandler:nil];
  WAIT([[held() componentsSeparatedByString:@" "].lastObject intValue] > before);
  [a cancelLoading];
  LEFT;
}

// Sounds whose headers cannot be true, and some that only look like that.
void check_headers(void) {
  for (NSString *name in @[ @"fast.wav", @"slow.caf", @"infinite.caf", @"tiny.caf", @"negative.caf" ]) {
    AVURLAsset *a = loaded(remote(name));
    check_result([a statusOfValueForKey:@"duration" error:NULL] == AVKeyValueStatusFailed && !a.playable, __FILE__, __LINE__, F(@"%@ is %@", name, result(a)));
  }
  AVURLAsset *a = loaded(remote(@"fraction.caf"));
  SAME(result(a), @"4 s");
  AVPlayer *p = [AVPlayer playerWithURL:remote(@"empty.wav")];  // over at once, and not without an end
  Diary *d = [Diary new];
  [d hear:AVPlayerItemDidPlayToEndTimeNotification of:p.currentItem as:@"end"];
  [p play];
  WAIT([d count:@"end"]);
  CHECK(p.rate == 0 && CMTIME_IS_NUMERIC(p.currentItem.duration) && CMTimeGetSeconds(p.currentItem.duration) == 0);
  [d stop];
  INT(loaded(remote(@"claims.wav")).tracks.firstObject.totalSampleDataLength, 16000);
  CHECK(loaded(remote(@"one.flac")).tracks.firstObject.totalSampleDataLength >= 1000000);
  a = loaded(remote(@"footer.mp3"));
  NEAR(CMTimeGetSeconds(a.duration), 2, 0.1);
  SAME(a.commonMetadata.firstObject.stringValue, @"Behind");
  // The field for its rate is too small for 96 kHz: 0.
  NSData *high = [NSData dataWithContentsOfURL:remote(@"high.m4a")];
  NSError *error;
  AVAudioPlayer *old = [[AVAudioPlayer alloc] initWithData:high error:&error];
  check_result(old && fabs(old.duration - 2) < 0.01, __FILE__, __LINE__, F(@"96 kHz: %@", error));
  a = loaded(remote(@"high.m4a"));
  CMFormatDescriptionRef format = (__bridge CMFormatDescriptionRef)a.tracks.firstObject.formatDescriptions.firstObject;
  INT(CMAudioFormatDescriptionGetStreamBasicDescription(format)->mSampleRate, 96000);
}

void check_radio(void) {
  AVPlayer *p = [AVPlayer playerWithURL:remote(@"radio")];
  [p play];
  WAIT(CMTimeGetSeconds(p.currentTime) > 0.1);
  CHECK(CMTIME_IS_INDEFINITE(p.currentItem.duration));
  INT(p.timeControlStatus, AVPlayerTimeControlStatusPlaying);
}

// ---- Words ----
void check_metadata(void) {
  NSArray *common = [AVAsset assetWithURL:clip(@"film.mp4")].commonMetadata;
  AVMetadataItem *title = [AVMetadataItem metadataItemsFromArray:common filteredByIdentifier:AVMetadataCommonIdentifierTitle].firstObject;
  CHECK(title.stringValue.length > 0);
  SAME(title.commonKey, AVMetadataCommonKeyTitle);
  SAME(title.identifier, AVMetadataIdentifieriTunesMetadataSongName);
  SAME(title.keySpace, AVMetadataKeySpaceiTunes);
  SAME((id)title.key, @"©nam");
  CHECK([AVMetadataItem metadataItemsFromArray:common withKey:AVMetadataCommonKeyArtist keySpace:AVMetadataKeySpaceCommon].count == 1);
  AVAsset *mp3 = [AVAsset assetWithURL:clip(@"sound.mp3")];
  CHECK([mp3.availableMetadataFormats containsObject:AVMetadataFormatID3Metadata]);
  title = [AVMetadataItem metadataItemsFromArray:[mp3 metadataForFormat:AVMetadataFormatID3Metadata] filteredByIdentifier:AVMetadataIdentifierID3MetadataTitleDescription].firstObject;
  CHECK(title.stringValue.length > 0);
  AVMutableMetadataItem *m = [AVMutableMetadataItem metadataItem];  // with nothing in it yet
  CHECK(!m.key && !m.commonKey && !m.keySpace && !m.identifier && !((AVMetadataItem *)[m copy]).key);
  NSString *none = nil;
  CHECK(![AVMetadataItem keyForIdentifier:none] && ![AVMetadataItem keySpaceForIdentifier:none]);
  CHECK(![AVMetadataItem keyForIdentifier:@"none"]);
  m.keySpace = AVMetadataKeySpaceiTunes;
  CHECK(!m.key && !m.commonKey);
  INT(([AVMetadataItem metadataItemsFromArray:@[ m, title ] filteredByIdentifier:AVMetadataCommonIdentifierTitle].count), 1);
  INT(([AVMetadataItem metadataItemsFromArray:@[ m, title ] withKey:AVMetadataCommonKeyTitle keySpace:AVMetadataKeySpaceCommon].count), 1);
  INT(([AVMetadataItem metadataItemsFromArray:@[ m, title ] filteredByIdentifier:none].count), 0);
  m = [AVMutableMetadataItem metadataItem];
  m.identifier = AVMetadataIdentifieriTunesMetadataArtist;
  m.value = @"12.5";
  SAME(m.keySpace, AVMetadataKeySpaceiTunes);
  SAME(m.commonKey, AVMetadataCommonKeyArtist);
  SAME(m.numberValue, @12.5);
  AVMetadataItem *copy = [m copy];
  m.value = @"2026-01-31";
  SAME(copy.stringValue, @"12.5");
  NEAR(m.dateValue.timeIntervalSince1970, 1769817600, 1);
  m.key = @"covr";
  SAME(m.identifier, AVMetadataIdentifieriTunesMetadataCoverArt);
  SAME([AVMetadataItem identifierForKey:@"com.apple.quicktime.make" keySpace:AVMetadataKeySpaceQuickTimeMetadata], AVMetadataIdentifierQuickTimeMetadataMake);
}
void check_selection(void) {
  AVAsset *a = [AVAsset assetWithURL:clip(@"languages.mp4")];
  AVMediaSelectionGroup *g = [a mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible];
  INT(g.options.count, 2);
  SAME(a.availableMediaCharacteristicsWithMediaSelectionOptions, @[ AVMediaCharacteristicAudible ]);
  SAME(g.defaultOption, g.options[0]);
  SAME([g.options[1] displayNameWithLocale:[NSLocale localeWithLocaleIdentifier:@"en_US"]], @"German");
  AVPlayerItem *i = [AVPlayerItem playerItemWithAsset:a];
  Diary *d = [Diary new];
  [d hear:AVPlayerItemMediaSelectionDidChangeNotification of:i as:@"changed"];
  SAME([i.currentMediaSelection selectedMediaOptionInMediaSelectionGroup:g], g.options[0]);
  NSArray *german = [AVMediaSelectionGroup mediaSelectionOptionsFromArray:g.options withLocale:[NSLocale localeWithLocaleIdentifier:@"de_DE"]];
  SAME(german, @[ g.options[1] ]);
  [i selectMediaOption:german.firstObject inMediaSelectionGroup:g];
  SAME([i.currentMediaSelection selectedMediaOptionInMediaSelectionGroup:g], g.options[1]);
  AVMutableMetadataItem *shown = [AVMutableMetadataItem metadataItem];
  shown.identifier = AVMetadataCommonIdentifierTitle;
  shown.value = @"A title";
  i.externalMetadata = @[ shown ];  // a gap
  SAME(((AVPlayerItem *)[i copy]).externalMetadata.firstObject.stringValue, @"A title");
  [i selectMediaOption:nil inMediaSelectionGroup:g];  // this group is never without one
  SAME([i.currentMediaSelection selectedMediaOptionInMediaSelectionGroup:g], g.options[1]);
  [i selectMediaOption:g.options[1] inMediaSelectionGroup:g];
  INT([d count:@"changed"], 1);  // only what changed
  // Automatically: only when the player does so, and then nothing counts as chosen any more.
  AVPlayer *p = [AVPlayer playerWithPlayerItem:i];
  p.appliesMediaSelectionCriteriaAutomatically = NO;
  [i selectMediaOptionAutomaticallyInMediaSelectionGroup:g];
  SAME([i.currentMediaSelection selectedMediaOptionInMediaSelectionGroup:g], g.options[1]);
  CHECK(![i.currentMediaSelection mediaSelectionCriteriaCanBeAppliedAutomaticallyToMediaSelectionGroup:g]);
  p.appliesMediaSelectionCriteriaAutomatically = YES;
  [i selectMediaOptionAutomaticallyInMediaSelectionGroup:g];
  SAME([i.currentMediaSelection selectedMediaOptionInMediaSelectionGroup:g], g.defaultOption);
  CHECK([i.currentMediaSelection mediaSelectionCriteriaCanBeAppliedAutomaticallyToMediaSelectionGroup:g]);
  [i selectMediaOptionAutomaticallyInMediaSelectionGroup:g];
  INT([d count:@"changed"], 2);
  [d stop];
  // Languages with a script or a country.
  NSArray * (^best)(NSString *, NSArray *) = ^(NSString *film, NSArray *wanted) {
    NSArray *all = [loaded(remote(film)) mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible].options;
    return [[AVMediaSelectionGroup mediaSelectionOptionsFromArray:all filteredAndSortedAccordingToPreferredLanguages:wanted] valueForKey:@"extendedLanguageTag"];
  };
  SAME(best(@"chinese.mp4", @[ @"zh-Hant" ]), @[ @"zh-Hant" ]);
  SAME(best(@"chinese.mp4", @[ @"zh-TW" ]), @[ @"zh-Hant" ]);
  SAME(best(@"chinese.mp4", @[ @"zh-Hans-CN" ]), @[ @"zh-Hans" ]);
  SAME(best(@"chinese.mp4", @[ @"zh" ]), (@[ @"zh-Hans", @"zh-Hant" ]));
  SAME(best(@"english.mp4", @[ @"en-GB" ]), (@[ @"en-GB", @"en" ]));
  SAME(best(@"english.mp4", @[ @"de-DE", @"en" ]), (@[ @"de", @"en", @"en-GB" ]));
  CHECK(![[AVAsset assetWithURL:clip(@"film.mp4")] mediaSelectionGroupForMediaCharacteristic:AVMediaCharacteristicAudible]);
}
