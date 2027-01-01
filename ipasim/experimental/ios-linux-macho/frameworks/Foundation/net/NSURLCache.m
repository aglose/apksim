// The cache: what was used last in memory, and on disk one file per response below Library/Caches, where it outlives the app.
#import "URLLoading_Private.h"
#include <CommonCrypto/CommonDigest.h>

@implementation NSCachedURLResponse {
  NSURLResponse *_response;
  NSData *_data;
  NSDictionary *_userInfo;
  NSURLCacheStoragePolicy _policy;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithResponse:(NSURLResponse *)r data:(NSData *)d userInfo:(NSDictionary *)u storagePolicy:(NSURLCacheStoragePolicy)p {
  if ((self = [super init])) {
    _response = [r copy];
    _data = [d copy];
    _userInfo = [u copy];
    _policy = p;
  }
  return self;
}
- (instancetype)initWithResponse:(NSURLResponse *)r data:(NSData *)d {
  return [self initWithResponse:r data:d userInfo:nil storagePolicy:NSURLCacheStorageAllowed];
}
- (NSURLResponse *)response { return _response; }
- (NSData *)data { return _data; }
- (NSDictionary *)userInfo { return _userInfo; }
- (NSURLCacheStoragePolicy)storagePolicy { return _policy; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_response forKey:@"response"];
  [c encodeObject:_data forKey:@"data"];
  [c encodeInteger:_policy forKey:@"storagePolicy"];
  if (_userInfo && [NSPropertyListSerialization propertyList:_userInfo isValidForFormat:NSPropertyListBinaryFormat_v1_0])
    [c encodeObject:_userInfo forKey:@"userInfo"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  return [self initWithResponse:[c decodeObjectOfClass:[NSURLResponse class] forKey:@"response"]
                           data:[c decodeObjectOfClass:[NSData class] forKey:@"data"]
                       userInfo:[c decodeObjectOfClasses:[NSSet setWithObjects:[NSDictionary class], [NSArray class], [NSString class],
                                                              [NSNumber class], [NSDate class], [NSData class], nil] forKey:@"userInfo"]
                  storagePolicy:[c decodeIntegerForKey:@"storagePolicy"]];
}
@end

@interface __APXCacheEntry : NSObject <NSSecureCoding> {
 @public
  NSCachedURLResponse *_cached;
  NSURLRequest *_request;
  double _date;
  NSUInteger _size, _used;
}
@end
@implementation __APXCacheEntry
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_cached forKey:@"cached"];
  [c encodeObject:_request forKey:@"request"];
  [c encodeDouble:_date forKey:@"date"];
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super init])) {
    _cached = [c decodeObjectOfClass:[NSCachedURLResponse class] forKey:@"cached"];
    _request = [c decodeObjectOfClass:[NSURLRequest class] forKey:@"request"];
    _date = [c decodeDoubleForKey:@"date"];
    if (!_cached.response || !_request) return nil;
    _size = _cached.data.length + 512;
  }
  return self;
}
@end
@interface __APXCacheFile : NSObject {
 @public
  double _date;
  NSUInteger _size, _used;
}
@end
@implementation __APXCacheFile
@end

@implementation NSURLCache {
  NSMutableDictionary<NSString *, __APXCacheEntry *> *_entries;
  NSMutableDictionary<NSString *, __APXCacheFile *> *_files;  // by name; nil until the folder has been read
  NSString *_folder;
  NSUInteger _memory, _disk, _size, _diskSize, _clock;
}
static NSURLCache *shared;
+ (NSURLCache *)sharedURLCache {
  @synchronized(self) {
    if (!shared) shared = [[NSURLCache alloc] initWithMemoryCapacity:512000 diskCapacity:10000000 diskPath:nil];
    return shared;
  }
}
+ (void)setSharedURLCache:(NSURLCache *)c { @synchronized(self) { shared = c; } }
// The path is a folder's name in Library/Caches; without one it is the app's identifier.
- (instancetype)initWithMemoryCapacity:(NSUInteger)m diskCapacity:(NSUInteger)d diskPath:(NSString *)path {
  if ((self = [super init])) {
    _entries = [NSMutableDictionary dictionary];
    _memory = m;
    _disk = d;
    if (!path.length) path = NSBundle.mainBundle.bundleIdentifier ?: @"URLCache";
    if (!path.isAbsolutePath)
      path = [NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject stringByAppendingPathComponent:path];
    _folder = [path stringByAppendingPathComponent:@"fsCachedData"];
  }
  return self;
}
- (instancetype)initWithMemoryCapacity:(NSUInteger)m diskCapacity:(NSUInteger)d directoryURL:(NSURL *)url {
  return [self initWithMemoryCapacity:m diskCapacity:d diskPath:url.path];
}
- (instancetype)init { return [self initWithMemoryCapacity:512000 diskCapacity:10000000 diskPath:nil]; }

static NSString *keyOf(NSURLRequest *r) {
  if ([r.HTTPMethod caseInsensitiveCompare:@"GET"] != NSOrderedSame) return nil;
  return [r.URL.absoluteString componentsSeparatedByString:@"#"].firstObject;
}
// Two requests that differ in a header the response varies with do not share it.
static BOOL variesTo(__APXCacheEntry *e, NSURLRequest *r) {
  NSHTTPURLResponse *h = (NSHTTPURLResponse *)e->_cached.response;
  if (![h isKindOfClass:[NSHTTPURLResponse class]]) return NO;
  for (NSString *part in [h.allHeaderFields[@"Vary"] componentsSeparatedByString:@","]) {
    NSString *name = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if ([name isEqualToString:@"*"]) return YES;
    NSString *a = [e->_request valueForHTTPHeaderField:name], *b = [r valueForHTTPHeaderField:name];
    if (a != b && ![a isEqualToString:b]) return YES;
  }
  return NO;
}

// ---- In memory, and on disk; all of it under the lock ----
- (void)_apxForget:(NSString *)key {
  if (_entries[key]) _size -= _entries[key]->_size;
  [_entries removeObjectForKey:key];
}
- (void)_apxRemember:(__APXCacheEntry *)e key:(NSString *)key {
  [self _apxForget:key];
  if (e->_size > _memory) return;
  _size += e->_size;
  e->_used = ++_clock;
  _entries[key] = e;
  [self _apxTrim];
}
static NSString *fileOf(NSString *key) {
  NSData *utf8 = [key dataUsingEncoding:NSUTF8StringEncoding];
  unsigned char sha[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(utf8.bytes, (CC_LONG)utf8.length, sha);
  char hex[2 * sizeof sha + 1];
  for (size_t i = 0; i < sizeof sha; i++) snprintf(hex + 2 * i, 3, "%02x", sha[i]);
  return @(hex);
}
- (NSMutableDictionary<NSString *, __APXCacheFile *> *)_apxFiles {
  if (_files) return _files;
  _files = [NSMutableDictionary dictionary];
  NSFileManager *fm = NSFileManager.defaultManager;
  for (NSString *name in [fm contentsOfDirectoryAtPath:_folder error:NULL]) {
    NSDictionary *a = [fm attributesOfItemAtPath:[_folder stringByAppendingPathComponent:name] error:NULL];
    if (name.length != 2 * CC_SHA256_DIGEST_LENGTH || !a) continue;
    __APXCacheFile *f = [__APXCacheFile new];
    f->_size = (NSUInteger)a.fileSize;
    f->_date = a.fileModificationDate.timeIntervalSinceReferenceDate;
    _diskSize += f->_size;
    _files[name] = f;
  }
  return _files;
}
- (void)_apxDelete:(NSString *)name {
  if ([self _apxFiles][name]) _diskSize -= _files[name]->_size;
  [_files removeObjectForKey:name];
  unlink([_folder stringByAppendingPathComponent:name].fileSystemRepresentation);
}
- (void)_apxWrite:(__APXCacheEntry *)e key:(NSString *)key {
  NSString *name = fileOf(key);
  NSData *data = _disk && e->_cached.storagePolicy == NSURLCacheStorageAllowed
                     ? [NSKeyedArchiver archivedDataWithRootObject:e requiringSecureCoding:YES error:NULL] : nil;
  [self _apxDelete:name];
  if (!data || data.length > _disk) return;
  [NSFileManager.defaultManager createDirectoryAtPath:_folder withIntermediateDirectories:YES attributes:nil error:NULL];
  if (![data writeToFile:[_folder stringByAppendingPathComponent:name] atomically:YES]) return;
  __APXCacheFile *f = [__APXCacheFile new];
  f->_size = data.length;
  f->_date = e->_date;
  f->_used = ++_clock;
  _diskSize += f->_size;
  _files[name] = f;
  [self _apxTrim];
}
- (__APXCacheEntry *)_apxRead:(NSString *)key {
  if (!_disk) return nil;
  NSString *name = fileOf(key);
  NSData *data = [NSData dataWithContentsOfFile:[_folder stringByAppendingPathComponent:name]];
  __APXCacheEntry *e = data ? [NSKeyedUnarchiver unarchivedObjectOfClass:[__APXCacheEntry class] fromData:data error:NULL] : nil;
  return e && [keyOf(e->_request) isEqualToString:key] ? e : nil;
}
- (void)_apxTrim {  // the least recently used go first; of those from an earlier run, the oldest
  while (_size > _memory) {
    NSString *oldest = nil;
    for (NSString *k in _entries) if (!oldest || _entries[k]->_used < _entries[oldest]->_used) oldest = k;
    if (!oldest) break;
    [self _apxForget:oldest];
  }
  while (_diskSize > _disk) {
    NSString *oldest = nil;
    for (NSString *n in _files) {
      __APXCacheFile *f = _files[n], *o = oldest ? _files[oldest] : nil;
      if (!o || f->_used < o->_used || (f->_used == o->_used && f->_date < o->_date)) oldest = n;
    }
    if (!oldest) break;
    [self _apxDelete:oldest];
  }
}

- (NSCachedURLResponse *)cachedResponseForRequest:(NSURLRequest *)request {
  NSString *k = keyOf(request);
  if (!k) return nil;
  @synchronized(self) {
    __APXCacheEntry *e = _entries[k];
    if (!e && (e = [self _apxRead:k])) [self _apxRemember:e key:k];
    if (!e || variesTo(e, request)) return nil;
    e->_used = ++_clock;
    if (_files) {
      __APXCacheFile *f = _files[fileOf(k)];
      if (f) f->_used = _clock;
    }
    return e->_cached;
  }
}
- (void)storeCachedResponse:(NSCachedURLResponse *)c forRequest:(NSURLRequest *)request {
  NSString *k = keyOf(request);
  if (!k || !c || c.storagePolicy == NSURLCacheStorageNotAllowed) return;
  __APXCacheEntry *e = [__APXCacheEntry new];
  e->_cached = c;
  e->_request = [request copy];
  e->_date = NSDate.timeIntervalSinceReferenceDate;
  e->_size = c.data.length + 512;
  @synchronized(self) {
    [self _apxRemember:e key:k];
    [self _apxWrite:e key:k];
  }
}
- (void)removeCachedResponseForRequest:(NSURLRequest *)request {
  NSString *k = keyOf(request);
  if (!k) return;
  @synchronized(self) {
    [self _apxForget:k];
    [self _apxDelete:fileOf(k)];
  }
}
- (void)removeAllCachedResponses {
  @synchronized(self) {
    [_entries removeAllObjects];
    _size = 0;
    for (NSString *name in [self _apxFiles].allKeys) [self _apxDelete:name];
  }
}
- (void)removeCachedResponsesSinceDate:(NSDate *)date {
  double since = date.timeIntervalSinceReferenceDate;
  @synchronized(self) {
    for (NSString *k in _entries.allKeys) if (_entries[k]->_date >= since) [self _apxForget:k];
    for (NSString *n in [self _apxFiles].allKeys) if (_files[n]->_date >= since) [self _apxDelete:n];
  }
}
- (NSUInteger)memoryCapacity { return _memory; }
- (void)setMemoryCapacity:(NSUInteger)n { @synchronized(self) { _memory = n; [self _apxTrim]; } }
- (NSUInteger)diskCapacity { return _disk; }
- (void)setDiskCapacity:(NSUInteger)n { @synchronized(self) { _disk = n; [self _apxFiles]; [self _apxTrim]; } }
- (NSUInteger)currentMemoryUsage { @synchronized(self) { return _size; } }
- (NSUInteger)currentDiskUsage { @synchronized(self) { [self _apxFiles]; return _diskSize; } }
- (void)storeCachedResponse:(NSCachedURLResponse *)c forDataTask:(NSURLSessionDataTask *)t { [self storeCachedResponse:c forRequest:t.currentRequest]; }
- (void)getCachedResponseForDataTask:(NSURLSessionDataTask *)t completionHandler:(void (^)(NSCachedURLResponse *))handler {
  handler([self cachedResponseForRequest:t.currentRequest]);
}
- (void)removeCachedResponseForDataTask:(NSURLSessionDataTask *)t { [self removeCachedResponseForRequest:t.currentRequest]; }
@end

// ---- RFC 9111, for a private cache ----
static BOOL directive(NSString *header, NSString *name, NSString **value) {
  for (NSString *part in [header componentsSeparatedByString:@","]) {
    NSString *d = [part stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet].lowercaseString;
    if ([d isEqualToString:name]) return YES;
    if ([d hasPrefix:[name stringByAppendingString:@"="]]) {
      if (value) *value = [[d substringFromIndex:name.length + 1] stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"\""]];
      return YES;
    }
  }
  return NO;
}
APXFreshness APXCacheFreshness(NSCachedURLResponse *cached, NSURLRequest *request) {
  NSHTTPURLResponse *r = (NSHTTPURLResponse *)cached.response;
  if (![r isKindOfClass:[NSHTTPURLResponse class]]) return APXFresh;
  NSString *control = r.allHeaderFields[@"Cache-Control"], *asked = [request valueForHTTPHeaderField:@"Cache-Control"], *v = nil;
  if (directive(control, @"no-cache", NULL) || directive(asked, @"no-cache", NULL)) return APXStale;
  NSDate *date = APXHTTPDate(r.allHeaderFields[@"Date"] ?: @"");
  if (!date) return APXStale;
  double age = MAX(0, -date.timeIntervalSinceNow) + [r.allHeaderFields[@"Age"] doubleValue], lifetime = 0;
  NSDate *changed = APXHTTPDate(r.allHeaderFields[@"Last-Modified"] ?: @"");
  if (directive(control, @"max-age", &v) && v) lifetime = v.doubleValue;
  else if (r.allHeaderFields[@"Expires"]) lifetime = [APXHTTPDate(r.allHeaderFields[@"Expires"]) timeIntervalSinceDate:date];
  else if (changed) lifetime = [date timeIntervalSinceDate:changed] / 10;
  v = nil;
  if (directive(asked, @"max-age", &v) && v) lifetime = MIN(lifetime, v.doubleValue);
  return age < lifetime ? APXFresh : APXStale;
}
BOOL APXMayCache(NSURLRequest *request, NSHTTPURLResponse *r) {
  if ([request.HTTPMethod caseInsensitiveCompare:@"GET"] || [request valueForHTTPHeaderField:@"Range"]) return NO;
  if (r.statusCode != 200 && r.statusCode != 203 && r.statusCode != 300 && r.statusCode != 301 && r.statusCode != 410) return NO;
  NSString *control = r.allHeaderFields[@"Cache-Control"];
  if (directive(control, @"no-store", NULL) || directive([request valueForHTTPHeaderField:@"Cache-Control"], @"no-store", NULL)) return NO;
  // Without a lifetime or a validator it could never be used again.
  return directive(control, @"max-age", NULL) || r.allHeaderFields[@"Expires"] || r.allHeaderFields[@"ETag"] || r.allHeaderFields[@"Last-Modified"];
}
