#import "MediaSource.h"
#import "AVPlayer_Private.h"
#import "ResourceLoader_Private.h"
#include <errno.h>
#include "../../../runtime/apx.h"
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static NSError *networkError(NSInteger code, NSString *text, NSURL *url, NSError *cause) {
  NSMutableDictionary *info = [@{NSLocalizedDescriptionKey : text} mutableCopy];
  info[NSURLErrorFailingURLErrorKey] = url;
  info[NSUnderlyingErrorKey] = cause;
  return [NSError errorWithDomain:NSURLErrorDomain code:code userInfo:info];
}
NSError *ApxMediaMissing(NSURL *url) {
  return networkError(NSURLErrorFileDoesNotExist, @"The requested URL was not found on this server.", url, nil);
}
// UNDOCUMENTED: which errors a player has for a server's answers. These are what apps report of iOS.
static NSError *errorOfStatus(NSInteger status, NSURL *url) {
  if (status == 401 || status == 403)
    return networkError(NSURLErrorNoPermissionsToReadFile, @"You do not have permission to access the requested resource.", url, nil);
  if (status == 404 || status == 410) return ApxMediaMissing(url);
  return networkError(NSURLErrorBadServerResponse, @"There was a bad response from the server.", url, nil);
}
static NSError *cancelled(NSURL *url) { return networkError(NSURLErrorCancelled, @"cancelled", url, nil); }
static NSError *tooLong(void) { return ApxMediaError(AVErrorFileFailedToParse, @"Cannot Open", @"This media may be damaged."); }
static NSError *senseless(NSURL *url) { return networkError(NSURLErrorCannotParseResponse, @"cannot parse response", url, nil); }

@implementation ApxRequest
- (ApxRequest *)again {
  ApxRequest *r = [ApxRequest new];
  r->_kind = _kind, r->_media = _media, r->_index = _index, r->_seconds = _seconds, r->_rate = _rate, r->_grows = _grows;
  return r;
}
@end
@implementation ApxMediaSource
- (ApxRequest *)begins:(NSURL *)url at:(int64_t)at length:(int64_t)n {
  ApxRequest *r = _about ? _about.again : [ApxRequest new];
  r->_url = url;
  r->_at = at;
  r->_length = n;
  r->_begun = [NSDate date];
  r->_from = apx_now();
  return r;
}
- (void)ends:(ApxRequest *)r bytes:(int64_t)bytes status:(int)status error:(NSError *)error {
  r->_over = [NSDate date];
  r->_took = apx_now() - r->_from;
  r->_bytes = bytes;
  r->_status = status;
  r->_error = error;
  if (_hears) _hears(r);
}
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [super init])) _url = url;
  return self;
}
- (BOOL)open { return NO; }
- (int64_t)readAt:(int64_t)at into:(void *)to length:(size_t)n { return -1; }
- (void)cancel {
  @synchronized(self) {
    _cancelled = YES;
  }
}
- (void)close {}
- (BOOL)fits {  // NO: see _error
  if (!_most || _live || _length <= _most) return YES;
  _error = tooLong();
  return NO;
}
- (NSData *)whole {
  if (_length > INT32_MAX) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)_length];
  int64_t got = [self readAt:0 into:d.mutableBytes length:d.length];
  if (got < 0) return nil;
  d.length = (NSUInteger)got;
  return d;
}
@end

// An app can truncate its file while playing. A mapping could then raise SIGBUS.
// Keep the descriptor open and treat an unexpected EOF as a failed media read.
@interface ApxLocalSource : ApxMediaSource {
  int _fd;
}
@end
@implementation ApxLocalSource
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [super initWithURL:url])) _fd = -1;
  return self;
}
- (BOOL)open {
  [self close];
  _fd = open(_url.fileSystemRepresentation, O_RDONLY | O_NONBLOCK | O_CLOEXEC);
  struct stat st;
  if (_fd < 0 || fstat(_fd, &st) || !S_ISREG(st.st_mode)) {
    _error = _fd < 0 && errno == EACCES ? errorOfStatus(403, _url) : ApxMediaMissing(_url);
    [self close];
    return NO;
  }
  _length = st.st_size;
  if ([self fits]) return YES;
  [self close];
  return NO;
}
- (int64_t)readAt:(int64_t)at into:(void *)to length:(size_t)n {
  if (at < 0 || at >= _length) return 0;
  n = MIN(n, (size_t)(_length - at));
  size_t done = 0;
  while (done < n) {
    ssize_t got = pread(_fd, (uint8_t *)to + done, n - done, at + (int64_t)done);
    if (got < 0 && errno == EINTR) continue;
    if (got <= 0) { _error = senseless(_url); return -1; }
    done += (size_t)got;
  }
  return (int64_t)done;
}
- (void)close { if (_fd >= 0) { close(_fd); _fd = -1; } }
- (void)dealloc { if (_fd >= 0) close(_fd); }
@end

// ---- What was downloaded into a temporary file ----
@interface ApxFileSource : ApxMediaSource {
 @package
  NSData *_data;
}
@end
@implementation ApxFileSource
- (BOOL)take:(NSURL *)file {
  NSError *error;
  struct stat st;  // a device or a pipe has no end, or never begins
  if (!stat(file.fileSystemRepresentation, &st) && !S_ISREG(st.st_mode)) {
    _error = ApxMediaMissing(_url);
    return NO;
  }
  _data = [NSData dataWithContentsOfURL:file options:NSDataReadingMappedIfSafe error:&error];
  _length = _data.length;
  if (!_data) _error = error.code == NSFileReadNoPermissionError ? errorOfStatus(403, _url) : ApxMediaMissing(_url);
  return _data != nil;
}
- (BOOL)open { return [self take:_url] && [self fits]; }
- (int64_t)readAt:(int64_t)at into:(void *)to length:(size_t)n {
  if (at < 0 || (NSUInteger)at >= _data.length) return 0;
  n = MIN(n, _data.length - (NSUInteger)at);
  memcpy(to, (const uint8_t *)_data.bytes + at, n);
  return n;
}
- (NSData *)whole { return _data; }
- (void)close { _data = nil; }  // an asset keeps its source for the logs, and that may be for long
@end

// ---- Blocks of a megabyte, which are asked for as they are needed and kept for a while ----
enum { BLOCK = 1 << 20, KEPT = 16 };
@interface ApxBlockSource : ApxFileSource {  // when all of it is there at once, it is _data that is read
  NSMutableDictionary<NSNumber *, NSData *> *_blocks;
  NSMutableArray<NSNumber *> *_order;
}
- (NSData *)fetch:(int64_t)at length:(int64_t)n;  // nil: see _error. When _data is there afterwards, that counts.
@end
@implementation ApxBlockSource
- (void)keep:(NSData *)block at:(int64_t)number {
  if (!_blocks) {
    _blocks = [NSMutableDictionary dictionary];
    _order = [NSMutableArray array];
  }
  if (_order.count >= KEPT) {
    [_blocks removeObjectForKey:_order[0]];
    [_order removeObjectAtIndex:0];
  }
  _blocks[@(number)] = block;
  [_order addObject:@(number)];
}
- (NSData *)fetch:(int64_t)at length:(int64_t)n { return nil; }
- (void)close {
  [super close];
  _blocks = nil;
  _order = nil;
}
- (int64_t)readAt:(int64_t)at into:(void *)to length:(size_t)n {
  int64_t done = 0;
  while (!_data && done < (int64_t)n && at >= 0 && at < _length) {
    int64_t number = at / BLOCK, inside = at % BLOCK;
    NSData *block = _blocks[@(number)];
    if (!block) {
      int64_t whole = MIN(BLOCK, _length - number * BLOCK);
      block = _cancelled ? nil : [self fetch:number * BLOCK length:whole];
      if (_data) break;  // it came as a whole
      if (!block) return -1;
      if ((int64_t)block.length < whole) return -1;
      [self keep:block at:number];
    }
    size_t part = (size_t)MIN((int64_t)n - done, (int64_t)block.length - inside);
    memcpy((uint8_t *)to + done, (const uint8_t *)block.bytes + inside, part);
    done += part;
    at += part;
  }
  if (!_data) return done;
  int64_t more = [super readAt:at into:(uint8_t *)to + done length:n - (size_t)done];
  return more < 0 ? more : done + more;
}
- (NSData *)whole {
  if (_data || _length > INT32_MAX) return _data;
  NSMutableData *d = [NSMutableData dataWithLength:(NSUInteger)_length];
  return [self readAt:0 into:d.mutableBytes length:d.length] == _length ? _data ?: d : nil;
}
@end

// ---- A server: ranges, or the whole when it does not know them ----
static const double LIVE_SECONDS = 3;
@interface ApxServerSource : ApxBlockSource <NSURLSessionDataDelegate> {
 @package
  __weak AVAssetResourceLoader *_loader;  // or nil: it may answer challenges, and say that requests tell what they are for
  NSURLSession *_session;
  NSDictionary *_options;
  NSCondition *_change;  // guards what follows: the answer to one request
  NSHTTPURLResponse *_answer;
  NSFileHandle *_file;
  NSURL *_place;
  NSError *_wrong;
  NSDate *_answeredAt;
  NSURLSessionTaskMetrics *_metrics;
  BOOL _over, _enough;
  int64_t _came, _wanted;  // _wanted: of a part no more than this is taken; 0: all that comes
}
@end
typedef struct { long long from, to, whole; } Range;  // "bytes 0-1048575/7340032"; whole: -1 when the server does not say it
static BOOL rangeOf(NSHTTPURLResponse *answer, Range *r) {
  *r = (Range){-1, -1, -1};
  NSString *text = answer.statusCode == 206 ? [answer valueForHTTPHeaderField:@"Content-Range"] : nil;
  if (!text || sscanf(text.lowercaseString.UTF8String, "bytes %lld-%lld/%lld", &r->from, &r->to, &r->whole) < 2) return NO;
  return r->from >= 0 && r->to >= r->from && (r->whole < 0 || r->whole > r->to);
}

@implementation ApxServerSource
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options {
  if ((self = [super initWithURL:url])) {
    _options = options;
    _change = [NSCondition new];
  }
  return self;
}
- (NSURLRequest *)request:(NSString *)range {
  NSMutableURLRequest *r = [NSMutableURLRequest requestWithURL:_url];
  NSDictionary *own = _options[@"AVURLAssetHTTPHeaderFieldsKey"];  // not in Apple's documentation, but in many apps
  if ([own isKindOfClass:NSDictionary.class])
    [own enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) { [r setValue:[value description] forHTTPHeaderField:[key description]]; }];
  if (_options[AVURLAssetHTTPUserAgentKey]) [r setValue:[_options[AVURLAssetHTTPUserAgentKey] description] forHTTPHeaderField:@"User-Agent"];
  if ([_options[AVURLAssetAllowsCellularAccessKey] isEqual:@NO]) r.allowsCellularAccess = NO;
  [r setValue:range forHTTPHeaderField:@"Range"];
  AVAssetResourceLoader *loader = _loader;
  if (loader.sendsCommonMediaClientDataAsHTTPHeaders) [self tell:r of:loader];
  return r;
}
// Common Media Client Data, CTA-5004: what a request is for, in headers with keys in the order of the alphabet. What is not known is left out.
- (void)tell:(NSMutableURLRequest *)r of:(AVAssetResourceLoader *)loader {
  ApxRequest *a = _about;
  NSString *type = !a || !a->_kind ? nil : a->_kind == 'mast' || a->_kind == 'list' ? @"m" : a->_kind == 'keyy' ? @"k" : a->_kind == 'mapp' ? @"i"
                 : a->_media == 'soun' ? @"a" : a->_media == 'sbtl' ? @"c" : a->_media == 'vide' ? @"v" : @"av";
  NSMutableArray *object = [NSMutableArray array], *session = [NSMutableArray array];
  if (a && a->_kind == 'segm' && a->_rate > 0) [object addObject:[NSString stringWithFormat:@"br=%lld", (long long)llround(a->_rate / 1000)]];
  if (a && a->_kind == 'segm' && a->_seconds > 0) [object addObject:[NSString stringWithFormat:@"d=%lld", (long long)llround(a->_seconds * 1000)]];
  if (type) [object addObject:[@"ot=" stringByAppendingString:type]];
  if (a && a->_kind) [session addObject:@"sf=h"];
  [session addObject:[NSString stringWithFormat:@"sid=\"%@\"", loader._apxSession]];
  if (a && (a->_kind == 'segm' || a->_kind == 'mapp')) [session addObject:a->_grows ? @"st=l" : @"st=v"];
  if (object.count) [r setValue:[object componentsJoinedByString:@","] forHTTPHeaderField:@"CMCD-Object"];
  [r setValue:[session componentsJoinedByString:@","] forHTTPHeaderField:@"CMCD-Session"];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)task didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)metrics {
  [_change lock];
  _metrics = metrics;
  [_change unlock];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)task didReceiveChallenge:(NSURLAuthenticationChallenge *)challenge
    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))answer {
  AVAssetResourceLoader *loader = _loader;
  if (loader) [loader _apxChallenge:challenge answer:answer];
  else answer(NSURLSessionAuthChallengePerformDefaultHandling, nil);
}
// The cookies of the option go only where they belong, as all others, and through redirections too. UNDOCUMENTED: that those which the
// server sets during such a load are forgotten with it.
- (NSURLSessionConfiguration *)configuration {
  NSURLSessionConfiguration *c = NSURLSessionConfiguration.defaultSessionConfiguration;
  NSArray *cookies = _options[AVURLAssetHTTPCookiesKey];
  if (![cookies isKindOfClass:NSArray.class] || !cookies.count) return c;
  NSHTTPCookieStorage *all = NSURLSessionConfiguration.ephemeralSessionConfiguration.HTTPCookieStorage;
  for (NSHTTPCookie *one in [c.HTTPCookieStorage.cookies ?: @[] arrayByAddingObjectsFromArray:cookies]) [all setCookie:one];
  c.HTTPCookieStorage = all;
  return c;
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response
    completionHandler:(void (^)(NSURLSessionResponseDisposition))go {
  [_change lock];
  _answer = [response isKindOfClass:NSHTTPURLResponse.class] ? (NSHTTPURLResponse *)response : nil;
  _answeredAt = [NSDate date];
  [_change signal];
  [_change unlock];
  go(NSURLSessionResponseAllow);
}
- (void)URLSession:(NSURLSession *)s dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
  NSError *error;
  BOOL fine = [_file writeData:data error:&error];
  [_change lock];
  _came += data.length;
  if (!fine) _wrong = error;
  if (_wanted && _came > _wanted && _answer.statusCode == 206) _enough = YES;
  if (_most && _came > _most) _wrong = _wrong ?: tooLong();
  BOOL stop = _wrong || _enough;
  [_change unlock];
  if (stop) [task cancel];
}
- (void)URLSession:(NSURLSession *)s task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
  [_change lock];
  if (!_wrong && !_enough) _wrong = error;
  _over = YES;
  [_change signal];
  [_change unlock];
}
// The answer is in _answer and _place afterwards; NO: see _error. A sound that never ends counts as live.
- (BOOL)ask:(NSString *)range atMost:(int64_t)wanted {
  _answer = nil;
  _answeredAt = nil;
  _metrics = nil;
  _wrong = nil;
  _over = _enough = NO;
  _came = 0;
  _wanted = wanted;
  _place = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"apksim-media-" stringByAppendingString:NSUUID.UUID.UUIDString]]];
  [NSData.data writeToURL:_place atomically:NO];
  _file = [NSFileHandle fileHandleForWritingAtPath:_place.path];
  NSURLRequest *request = [self request:range];
  NSURLSessionTask *task = nil;
  @synchronized(self) {  // a session that was cancelled gives no tasks: it raises
    if (!_cancelled) {
      if (!_session) {  // of its own: classes that the app has registered for its requests do not see those of players
        NSOperationQueue *queue = [NSOperationQueue new];
        queue.maxConcurrentOperationCount = 1;
        _session = [NSURLSession sessionWithConfiguration:[self configuration] delegate:self delegateQueue:queue];
      }
      task = [_session dataTaskWithRequest:request];
    }
  }
  if (task) _requests++;
  long long from = 0, to = -1;
  sscanf(range.UTF8String ?: "", "bytes=%lld-%lld", &from, &to);
  ApxRequest *note = task ? [self begins:_url at:from length:MAX(0, to - from + 1)] : nil;
  [task resume];
  [_change lock];
  double began = 0;
  while (!_over && task) {
    Range part;  // who says where it ends has an end
    BOOL endless = _answer && _answer.expectedContentLength < 0 && [_answer.MIMEType hasPrefix:@"audio/"] && !rangeOf(_answer, &part);
    if (!endless) {
      [_change wait];
      continue;
    }
    if (!began) began = apx_now();
    // UNDOCUMENTED: how iOS tells a radio station from a slow file. It goes on for longer than a file would.
    if (![_change waitUntilDate:[NSDate dateWithTimeIntervalSinceNow:began + LIVE_SECONDS - apx_now()]] && !_over) {
      _live = YES;
      break;
    }
  }
  NSError *wrong = _wrong;
  _transferred += _came;
  [_change unlock];
  if (_live) [task cancel];
  [_file closeFile];
  _status = _answer.statusCode;
  if (_answer.URL) _final = _answer.URL;
  if (_answer.MIMEType) _type = _answer.MIMEType;
  if (note) {
    note->_answered = _answeredAt;
    note->_headers = _answer.allHeaderFields;
    note->_metrics = _metrics;
    [self ends:note bytes:_came status:_status error:_live ? nil : _cancelled ? cancelled(_url) : wrong ?: _status >= 400 && _status != 416 ? errorOfStatus(_status, _url) : nil];
  }
  if (_live) return YES;
  if (_cancelled || !task) wrong = cancelled(_url);
  if (!wrong && _status >= 400) wrong = errorOfStatus(_status, _url);
  if (wrong) _error = wrong;
  return !wrong;
}
- (void)forget {
  if (_place) [[NSFileManager defaultManager] removeItemAtURL:_place error:NULL];  // what is mapped stays
}
- (int64_t)size {
  struct stat st;
  return stat(_place.fileSystemRepresentation, &st) ? 0 : st.st_size;
}
- (NSData *)part:(int64_t)most {  // no more than that is read: a server may send a whole film when a part was asked for
  return [[NSFileHandle fileHandleForReadingAtPath:_place.path] readDataUpToLength:(NSUInteger)most error:NULL];
}
- (BOOL)all {
  Range part;
  BOOL fine = [self ask:nil atMost:0];
  if (fine && !_live && rangeOf(_answer, &part) && (part.from || (part.whole >= 0 && part.whole != self.size))) {
    _error = senseless(_url);
    fine = NO;
  }
  fine = fine && (_live || [self take:_place]);
  [self forget];
  return fine;
}
- (BOOL)open { return [self begin] && [self fits]; }
- (BOOL)begin {
  BOOL fine = [self ask:[NSString stringWithFormat:@"bytes=0-%d", BLOCK - 1] atMost:0];
  if (!fine && _status == 416 && !_cancelled) {  // an empty file has no ranges
    [self forget];
    _error = nil;
    return [self all];
  }
  if (!fine || _live) {
    [self forget];
    return fine;
  }
  int64_t size = self.size;
  Range part;
  if (_status != 206 || (rangeOf(_answer, &part) && !part.from && part.whole == size)) {  // all of it, asked for or not
    fine = [self take:_place];
    [self forget];
    return fine;
  }
  NSData *block = rangeOf(_answer, &part) && !part.from && part.whole > size ? [self part:BLOCK] : nil;
  [self forget];
  if (!block.length) return [self all];
  _length = part.whole;
  block = [self complete:block at:0 length:MIN(_length, BLOCK)];
  if (block) [self keep:block at:0];
  return block || _data;
}
// Some servers send less than was asked for: the rest is asked for too, as long as that leads anywhere.
enum { PARTS = 64 };
- (NSData *)complete:(NSData *)first at:(int64_t)at length:(int64_t)n {  // nil: see _error, or _data when it came as a whole
  if ((int64_t)first.length >= n) return first;
  NSMutableData *all = [first mutableCopy];
  for (int i = 0; i < PARTS && (int64_t)all.length < n; i++) {
    NSData *more = [self one:at + (int64_t)all.length length:n - (int64_t)all.length];
    if (!more) return nil;
    [all appendData:more];
  }
  if ((int64_t)all.length >= n) return all;
  _error = senseless(_url);
  return nil;
}
- (NSData *)one:(int64_t)at length:(int64_t)n {  // the beginning of that part at least; nil: see _error or _data
  BOOL fine = [self ask:[NSString stringWithFormat:@"bytes=%lld-%lld", (long long)at, (long long)(at + n - 1)] atMost:n];
  NSData *block = nil;
  Range part;
  if (fine && _live) {  // it was a film before
    _live = NO;
    _error = senseless(_url);
  } else if (fine && _status == 206) {  // another film's part, or another part, is no part of this one
    if (rangeOf(_answer, &part) && part.from == at && (part.whole < 0 || part.whole == _length)) block = [self part:n];
    if (!block.length) {
      block = nil;
      _error = senseless(_url);
    }
  } else if (fine && self.size == _length) {  // now it sends the whole
    [self take:_place];
  } else if (fine) {
    _error = senseless(_url);
  }
  [self forget];
  return block;
}
- (NSData *)fetch:(int64_t)at length:(int64_t)n {
  NSData *first = [self one:at length:n];
  return first ? [self complete:first at:at length:n] : nil;
}
- (void)close {
  [super close];
  @synchronized(self) {
    [_session finishTasksAndInvalidate];  // a session holds its delegate until then
    _session = nil;
  }
}
- (void)cancel {
  @synchronized(self) {
    [super cancel];
    [_session invalidateAndCancel];
    _session = nil;
  }
}
@end

// ---- The app itself, through the delegate of AVAssetResourceLoader ----
// UNDOCUMENTED: the ranges that iOS asks for. As apps report of it, the first request wants the kind of content and two bytes.
@interface ApxLoaderSource : ApxBlockSource {
  AVAssetResourceLoader *_loader;
  AVAssetResourceLoadingRequest *_now;
  ApxMediaSource *_other;  // where the app has sent us: all that is wanted from then on comes from there
  BOOL _ranges;
  int _ownRequests;
  int64_t _ownBytes;
  AVAssetResourceRenewalRequest *_renewal;  // that the app has not answered; under @synchronized(self), as the next two
  NSURLRequest *_sent;                      // where the last one sends us
  BOOL _closed;
}
@end
@implementation ApxLoaderSource
- (instancetype)initWithURL:(NSURL *)url loader:(AVAssetResourceLoader *)loader {
  if ((self = [super initWithURL:url])) _loader = loader;
  return self;
}
- (AVAssetResourceLoadingRequest *)ask:(int64_t)at length:(int64_t)n toEnd:(BOOL)toEnd info:(BOOL)info {  // nil: see _error
  AVAssetResourceLoadingRequest *r = [[AVAssetResourceLoadingRequest alloc] _initApxWithURL:_url at:at length:n toEnd:toEnd info:info];
  @synchronized(self) {
    if (_cancelled) {
      _error = cancelled(_url);
      return nil;
    }
    _now = r;
  }
  _requests = ++_ownRequests;
  ApxRequest *note = [self begins:_url at:at length:toEnd ? 0 : n];
  NSError *wrong = [_loader _apxLoad:r];
  [self ends:note bytes:(int64_t)r->_apxData.length status:0 error:r->_apxRedirect ? nil : wrong];
  @synchronized(self) {
    _now = nil;
  }
  _transferred = _ownBytes += r->_apxData.length;
  if (r->_apxRedirect) {
    _error = nil;
    return r;
  }
  if (wrong) _error = wrong;
  return wrong ? nil : r;
}
- (BOOL)open { return [self begin] && [self fits]; }
- (BOOL)begin {
  AVAssetResourceLoadingRequest *r = [self ask:0 length:2 toEnd:NO info:YES];
  if (!r) return NO;
  if (r->_apxRedirect) return [self follow:r->_apxRedirect];
  _type = r.contentInformationRequest.contentType;
  [self renew:r];
  _length = r.contentInformationRequest.contentLength;
  _ranges = r.contentInformationRequest.byteRangeAccessSupported;
  if (_ranges && _length > 0) return YES;
  r = [self ask:0 length:_length > 0 ? _length : INT32_MAX toEnd:YES info:NO];
  if (!r) return NO;
  if (r->_apxRedirect) return [self follow:r->_apxRedirect];
  _data = r->_apxData;
  _length = _data.length;
  return YES;
}
// UNDOCUMENTED: what comes of a renewal. Here the app may send all that is read from then on somewhere else, and say when it wants to be asked again;
// that is so as long as the film is open.
- (void)renew:(AVAssetResourceLoadingRequest *)before {
  NSDate *date = before.contentInformationRequest.renewalDate;
  if (!date || !isfinite(date.timeIntervalSinceNow)) return;
  __weak ApxLoaderSource *weak = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(1e9, MAX(0.05, date.timeIntervalSinceNow)) * NSEC_PER_SEC)), dispatch_get_global_queue(0, 0), ^{
    ApxLoaderSource *s = weak;
    if (!s) return;
    AVAssetResourceRenewalRequest *r = [[AVAssetResourceRenewalRequest alloc] _initApxWithURL:s->_url at:0 length:2 toEnd:NO info:YES];
    @synchronized(s) {
      if (s->_cancelled || s->_closed || s->_renewal) return;
      s->_renewal = r;
    }
    NSError *wrong = [s->_loader _apxLoad:r];
    @synchronized(s) {
      s->_renewal = nil;
      if (s->_cancelled || s->_closed) return;
      if (!wrong && r->_apxRedirect) s->_sent = r->_apxRedirect;
    }
    if (!wrong && !r->_apxRedirect) [s renew:r];
  });
}
- (void)takeOver {
  _requests = _ownRequests + _other->_requests;
  _transferred = _ownBytes + _other->_transferred;
  _status = _other->_status;
  _error = _other->_error;
}
- (BOOL)follow:(NSURLRequest *)to {
  ApxMediaSource *other = ApxMediaSourceOf(to.URL, @{@"AVURLAssetHTTPHeaderFieldsKey" : to.allHTTPHeaderFields ?: @{}}, nil);
  other->_most = _most;
  other->_about = _about;
  other->_hears = _hears;
  @synchronized(self) {
    if (_cancelled) {
      _error = cancelled(_url);
      return NO;
    }
    _other = other;
  }
  BOOL fine = [other open];
  [self takeOver];
  if (fine && _length > 0 && _ranges && (other->_live || other->_length != _length)) {  // in the middle of a film: it has to be the same one
    _error = senseless(_url);
    fine = NO;
  }
  if (!fine) {
    @synchronized(self) {
      _other = nil;
    }
    [other close];
    return NO;
  }
  _length = other->_length;
  _final = other->_final ?: other->_url;
  _type = other->_type;
  _live = other->_live;
  return YES;
}
- (NSData *)fetch:(int64_t)at length:(int64_t)n {
  NSURLRequest *sent;
  @synchronized(self) { sent = _sent; }
  if (sent) return [self follow:sent] ? [NSData data] : nil;
  AVAssetResourceLoadingRequest *r = [self ask:at length:n toEnd:NO info:NO];
  if (!r) return nil;
  if (r->_apxRedirect) return [self follow:r->_apxRedirect] ? [NSData data] : nil;
  if ((int64_t)r->_apxData.length >= n) return r->_apxData;
  _error = networkError(NSURLErrorNetworkConnectionLost, @"The network connection was lost.", _url, nil);
  return nil;
}
- (int64_t)readAt:(int64_t)at into:(void *)to length:(size_t)n {
  if (!_other) {
    int64_t got = [super readAt:at into:to length:n];
    if (!_other) return got;
  }
  int64_t got = [_other readAt:at into:to length:n];
  [self takeOver];
  return got;
}
- (NSData *)whole {
  NSData *all = _other ? nil : [super whole];
  if (!_other) return all;
  all = [_other whole];
  [self takeOver];
  return all;
}
- (void)close {
  AVAssetResourceLoadingRequest *r;
  @synchronized(self) {
    _closed = YES;
    r = _renewal;
  }
  if (r) [_loader _apxCancel:r];
  [super close];
  [_other close];
}
- (void)cancel {
  AVAssetResourceLoadingRequest *r, *renewal;
  ApxMediaSource *other;
  @synchronized(self) {
    [super cancel];
    r = _now;
    renewal = _renewal;
    other = _other;
  }
  if (r) [_loader _apxCancel:r];
  if (renewal) [_loader _apxCancel:renewal];
  [other cancel];
}
@end

@interface ApxNoSource : ApxMediaSource
@end
@implementation ApxNoSource
- (BOOL)open {
  apx_gap([NSString stringWithFormat:@"AVFoundation: media with the scheme '%@'", _url.scheme].UTF8String);
  _error = networkError(NSURLErrorUnsupportedURL, @"unsupported URL", _url, nil);
  return NO;
}
@end

static BOOL onServer(NSURL *url) {
  NSString *scheme = url.scheme.lowercaseString;
  return [scheme isEqual:@"http"] || [scheme isEqual:@"https"];
}
BOOL ApxMediaAsksLoader(NSURL *url, AVAssetResourceLoader *loader) { return !url.isFileURL && !onServer(url) && loader.delegate; }
ApxMediaSource *ApxMediaSourceOf(NSURL *url, NSDictionary *options, AVAssetResourceLoader *loader) {
  if (url.isFileURL) return [[ApxLocalSource alloc] initWithURL:url];
  if (onServer(url)) {
    ApxServerSource *s = [[ApxServerSource alloc] initWithURL:url options:options];
    s->_loader = loader;
    return s;
  }
  if (ApxMediaAsksLoader(url, loader)) return [[ApxLoaderSource alloc] initWithURL:url loader:loader];
  return [[ApxNoSource alloc] initWithURL:url];
}
