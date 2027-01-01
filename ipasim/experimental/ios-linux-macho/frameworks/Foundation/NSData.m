// NSData and NSMutableData. APX_NO_ARC
#import "Foundation_Private.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

@interface _NSInlineData : NSData {
  @package
  NSUInteger _length;
  const void *_bytes;
  void (^_done)(void *, NSUInteger);
}
@end
@interface NSConcreteMutableData : NSMutableData {
  @package
  NSUInteger _length, _capacity;
  uint8_t *_bytes;
}
@end
@interface _NSPlaceholderData : NSData
@end
extern const char placeholder_class[] __asm__("_OBJC_CLASS_$__NSPlaceholderData");
static struct { const void *isa; } placeholder = {placeholder_class};
#define CHECK_RANGE(r, n) \
  if ((r).location > (n) || (r).length > (n) - (r).location) \
    APXRaise(NSRangeException, @"*** %@: range {%lu, %lu} exceeds data length %lu", APXMethodName(self, _cmd), \
             (unsigned long)(r).location, (unsigned long)(r).length, (unsigned long)(n))

// Small contents follow the object; large ones have a block of their own.
static _NSInlineData *make(const void *bytes, NSUInteger n) {
  _NSInlineData *d = class_createInstance([_NSInlineData class], n);
  d->_length = n;
  d->_bytes = apx_extra_bytes(d);
  if (n) memcpy(apx_extra_bytes(d), bytes, n);
  return d;
}
static _NSInlineData *adopt(void *bytes, NSUInteger n, void (^done)(void *, NSUInteger)) {
  _NSInlineData *d = class_createInstance([_NSInlineData class], 0);
  d->_length = n;
  d->_bytes = bytes;
  d->_done = [done copy];
  return d;
}
static void (^free_bytes)(void *, NSUInteger) = ^(void *p, NSUInteger n) { free(p); };

@implementation _NSInlineData
- (void)dealloc {
  if (_done) { _done((void *)_bytes, _length); [_done release]; }
  [super dealloc];
}
- (NSUInteger)length { return _length; }
- (const void *)bytes { return _bytes; }
- (id)copyWithZone:(NSZone *)zone {
  // Bytes that whoever made this keeps are read only as long as this lives.
  return _done || _bytes == apx_extra_bytes(self) ? [self retain] : (id)make(_bytes, _length);
}
@end
@implementation _NSPlaceholderData
+ (void)load { apx_class_set_immortal(self); }
- (id)init { return (id)make(NULL, 0); }
- (id)initWithBytes:(const void *)p length:(NSUInteger)n { return (id)make(p, n); }
- (id)initWithData:(NSData *)d { return d ? [d copy] : (id)make(NULL, 0); }  // no second copy of what cannot change
- (id)initWithBytesNoCopy:(void *)p length:(NSUInteger)n deallocator:(void (^)(void *, NSUInteger))done {
  return (id)adopt(p, n, done);
}
- (NSUInteger)length { return 0; }
- (const void *)bytes { return NULL; }
@end

@implementation NSData
+ (id)allocWithZone:(NSZone *)zone { return self == [NSData class] ? (id)&placeholder : class_createInstance(self, 0); }
- (NSUInteger)length {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
- (const void *)bytes {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
- (id)copyWithZone:(NSZone *)zone { return (id)make([self bytes], [self length]); }
- (id)mutableCopyWithZone:(NSZone *)zone {
  return [[NSMutableData alloc] initWithBytes:[self bytes] length:[self length]];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (Class)classForCoder { return [self isKindOfClass:[NSMutableData class]] ? [NSMutableData class] : [NSData class]; }
- (id)initWithCoder:(NSCoder *)c { return [self initWithData:[c decodeObjectForKey:@"NS.data"] ?: [NSData data]]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeObject:[[self copy] autorelease] forKey:@"NS.data"]; }
@end

// A file that is not read but mapped: only what is looked at comes into memory. Behind it are zeros, as behind one that is read.
// Small ones are read, which costs less.
enum { MAP_FROM = 1 << 16, MAP_BEHIND = 1 << 16 };  // the largest page that a processor of this kind has
static void (^unmap_bytes)(void *, NSUInteger) = ^(void *p, NSUInteger n) { munmap(p, n + MAP_BEHIND); };
static NSData *map_file(int fd, NSUInteger n) {
  uint8_t *p = mmap(NULL, n + MAP_BEHIND, PROT_READ, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (p == MAP_FAILED) return nil;
  if (mmap(p, n, PROT_READ, MAP_PRIVATE | MAP_FIXED, fd, 0) == MAP_FAILED) {
    munmap(p, n + MAP_BEHIND);
    return nil;
  }
  return [(NSData *)adopt(p, n, unmap_bytes) autorelease];
}
// Reads a whole file. Sizes of 0 (as /proc has) are read until the end.
static NSData *read_file(NSString *path, NSDataReadingOptions opts, NSError **error) {
  if (!path)
    APXRaise(NSInvalidArgumentException, @"*** -[NSData initWithContentsOfFile:options:error:]: nil file argument");
  int fd = open([path fileSystemRepresentation], O_RDONLY | O_CLOEXEC);
  struct stat st;
  int err = fd < 0 ? errno : fstat(fd, &st) ? errno : S_ISDIR(st.st_mode) ? EISDIR : 0;
  NSUInteger cap = 0, n = 0;
  uint8_t *p = NULL;
  if (!err && opts & (NSDataReadingMappedIfSafe | NSDataReadingMappedAlways) && S_ISREG(st.st_mode) && st.st_size >= MAP_FROM) {
    NSData *mapped = map_file(fd, (NSUInteger)st.st_size);
    if (mapped) { close(fd); return mapped; }
  }
  if (!err) {
    cap = (NSUInteger)st.st_size + 1;
    p = malloc(cap);
    for (;;) {
      if (n == cap) {
        uint8_t *more = realloc(p, cap = cap * 2 + 4096);
        if (!more) free(p);
        p = more;
      }
      if (!p) { err = ENOMEM; break; }
      ssize_t got = read(fd, p + n, cap - n);
      if (got < 0 && errno == EINTR) continue;
      if (got < 0) err = errno;
      if (got <= 0) break;
      n += (NSUInteger)got;
    }
    if (!err) p[n] = 0;  // not part of the data, but there are apps that read on until they find one
  }
  if (fd >= 0) close(fd);
  if (err) {
    free(p);
    if (error) *error = APXPosixError(err, path, NO);
    return nil;
  }
  return [(NSData *)adopt(p, n, free_bytes) autorelease];
}
static BOOL write_file(NSString *path, const uint8_t *p, NSUInteger n, NSDataWritingOptions opts, NSError **error) {
  if (!path) APXRaise(NSInvalidArgumentException, @"*** -[NSData writeToFile:options:error:]: nil file argument");
  const char *to = [path fileSystemRepresentation];
  char *name = NULL;
  int fd;
  if (opts & NSDataWritingAtomic) {
    struct stat st;
    asprintf(&name, "%s.apx-XXXXXX", to);
    fd = mkstemp(name);
    if (fd >= 0) chmod(name, !stat(to, &st) ? st.st_mode & 0777 : 0644);
  } else {
    fd = open(to, O_WRONLY | O_CREAT | O_CLOEXEC | (opts & NSDataWritingWithoutOverwriting ? O_EXCL : O_TRUNC), 0644);
  }
  int err = fd < 0 ? errno : 0;
  while (n && !err) {
    ssize_t done = write(fd, p, n);
    if (done < 0 && errno == EINTR) continue;
    if (done < 0) { err = errno; break; }
    p += done;
    n -= (NSUInteger)done;
  }
  if (fd >= 0 && close(fd) && !err) err = errno;
  if (name) {
    if (!err && opts & NSDataWritingWithoutOverwriting && !access(to, F_OK)) err = EEXIST;
    if (!err && rename(name, to)) err = errno;
    if (err && fd >= 0) unlink(name);
    free(name);
  }
  if (err && error) *error = APXPosixError(err, path, YES);
  return !err;
}

@implementation NSData (NSDataCreation)
+ (id)data { return [[[self alloc] init] autorelease]; }
+ (id)dataWithBytes:(const void *)p length:(NSUInteger)n {
  return [[[self alloc] initWithBytes:p length:n] autorelease];
}
+ (id)dataWithBytesNoCopy:(void *)p length:(NSUInteger)n {
  return [[[self alloc] initWithBytesNoCopy:p length:n] autorelease];
}
+ (id)dataWithBytesNoCopy:(void *)p length:(NSUInteger)n freeWhenDone:(BOOL)f {
  return [[[self alloc] initWithBytesNoCopy:p length:n freeWhenDone:f] autorelease];
}
+ (id)dataWithContentsOfFile:(NSString *)path options:(NSDataReadingOptions)o error:(NSError **)e {
  return [[[self alloc] initWithContentsOfFile:path options:o error:e] autorelease];
}
+ (id)dataWithContentsOfURL:(NSURL *)url options:(NSDataReadingOptions)o error:(NSError **)e {
  return [[[self alloc] initWithContentsOfURL:url options:o error:e] autorelease];
}
+ (id)dataWithContentsOfFile:(NSString *)path {
  return [[[self alloc] initWithContentsOfFile:path] autorelease];
}
+ (id)dataWithContentsOfURL:(NSURL *)url { return [[[self alloc] initWithContentsOfURL:url] autorelease]; }
+ (id)dataWithData:(NSData *)d { return [[[self alloc] initWithData:d] autorelease]; }
- (id)initWithBytes:(const void *)p length:(NSUInteger)n { return [super init]; }
- (id)initWithBytesNoCopy:(void *)p length:(NSUInteger)n {
  return [self initWithBytesNoCopy:p length:n deallocator:free_bytes];
}
- (id)initWithBytesNoCopy:(void *)p length:(NSUInteger)n freeWhenDone:(BOOL)f {
  return [self initWithBytesNoCopy:p length:n deallocator:f ? free_bytes : nil];
}
- (id)initWithBytesNoCopy:(void *)p length:(NSUInteger)n deallocator:(void (^)(void *, NSUInteger))done {
  self = [self initWithBytes:p length:n];
  if (done) done(p, n);
  return self;
}
- (id)initWithContentsOfFile:(NSString *)path options:(NSDataReadingOptions)o error:(NSError **)e {
  NSData *d = read_file(path, o, e);
  if (!d) { [self release]; return nil; }
  return [self initWithData:d];
}
- (id)initWithContentsOfURL:(NSURL *)url options:(NSDataReadingOptions)o error:(NSError **)e {
  if (!url) APXRaise(NSInvalidArgumentException, @"*** %@: nil URL argument", APXMethodName(self, _cmd));
  if ([url isFileURL]) return [self initWithContentsOfFile:[url path] options:o error:e];
  NSURLSession *session = [NSURLSession sharedSession];  // iOS loads it synchronously too
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  __block NSData *body = nil;
  __block NSError *failure = nil;
  [[session dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *r, NSError *err) {
    body = [data retain];
    failure = [err retain];
    dispatch_semaphore_signal(done);
  }] resume];
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  [(id)done release];
  if (e) *e = [failure autorelease];
  if (!body || failure) { [body release]; [self release]; return nil; }
  return [self initWithData:[body autorelease]];
}
// Unlike the methods with options, these do not mind nil: what [bundle pathForResource:ofType:] answers for no file.
- (id)initWithContentsOfFile:(NSString *)path {
  if (!path) { [self release]; return nil; }
  return [self initWithContentsOfFile:path options:0 error:NULL];
}
- (id)initWithContentsOfURL:(NSURL *)url {
  if (!url) { [self release]; return nil; }
  return [self initWithContentsOfURL:url options:0 error:NULL];
}
- (id)initWithData:(NSData *)d {
  if ((id)self == (id)&placeholder) return d ? [d copy] : (id)make(NULL, 0);
  return [self initWithBytes:[d bytes] length:[d length]];
}
@end

@implementation NSData (NSExtendedData)
- (NSString *)description {
  const uint8_t *p = [self bytes];
  NSUInteger n = [self length];
  APXBuf b = {0};
  char t[40];
  APXBufAscii(&b, t, (NSUInteger)snprintf(t, sizeof t, "{length = %lu, bytes = 0x", (unsigned long)n));
  if (!n) { APXBufFree(&b); return @"{length = 0, bytes = 0x}"; }
  // "d3d997af 967d1f43 b405374a 13394d2f ... 28f10282 14af515f ": the first 16 and the last 8 of more than 24 bytes.
  for (NSUInteger i = 0; i < n; i++) {
    if (n > 24 && i == 16) { APXBufAscii(&b, "... ", 4); i = n - 8; }
    APXBufAscii(&b, t, (NSUInteger)snprintf(t, sizeof t, "%02x", p[i]));
    if (n > 24 && (i < 16 ? i % 4 == 3 : (n - i) % 4 == 1)) APXBufAscii(&b, " ", 1);
  }
  APXBufAscii(&b, "}", 1);
  return APXBufString(&b);
}
- (void)getBytes:(void *)out length:(NSUInteger)n { memcpy(out, [self bytes], MIN(n, [self length])); }
- (void)getBytes:(void *)out { memcpy(out, [self bytes], [self length]); }
- (void)getBytes:(void *)out range:(NSRange)r {
  CHECK_RANGE(r, [self length]);
  memcpy(out, (const char *)[self bytes] + r.location, r.length);
}
- (BOOL)isEqualToData:(NSData *)o {
  NSUInteger n = [self length];
  return o == self || (o && [o length] == n && (!n || !memcmp([self bytes], [o bytes], n)));
}
- (BOOL)isEqual:(id)o { return self == o || ([o isKindOfClass:[NSData class]] && [self isEqualToData:o]); }
- (NSUInteger)hash {
  const uint8_t *p = [self bytes];
  NSUInteger n = MIN([self length], 80), h = 5381;
  for (NSUInteger i = 0; i < n; i++) h = h * 33 + p[i];
  return h;
}
- (NSData *)subdataWithRange:(NSRange)r {
  CHECK_RANGE(r, [self length]);
  return [(NSData *)make((const char *)[self bytes] + r.location, r.length) autorelease];
}
- (BOOL)writeToFile:(NSString *)path atomically:(BOOL)a {
  return [self writeToFile:path options:a ? NSDataWritingAtomic : 0 error:NULL];
}
- (BOOL)writeToURL:(NSURL *)url atomically:(BOOL)a {
  return [self writeToURL:url options:a ? NSDataWritingAtomic : 0 error:NULL];
}
- (BOOL)writeToFile:(NSString *)path options:(NSDataWritingOptions)o error:(NSError **)e {
  return write_file(path, [self bytes], [self length], o, e);
}
- (BOOL)writeToURL:(NSURL *)url options:(NSDataWritingOptions)o error:(NSError **)e {
  if ([url isFileURL]) return [self writeToFile:[url path] options:o error:e];
  if (e) *e = APXCocoaError(NSFileWriteUnsupportedSchemeError, nil);
  return NO;
}
- (NSRange)rangeOfData:(NSData *)what options:(NSDataSearchOptions)o range:(NSRange)r {
  CHECK_RANGE(r, [self length]);
  const uint8_t *p = [self bytes], *w = [what bytes];
  NSUInteger n = [what length];
  if (!n || n > r.length) return NSMakeRange(NSNotFound, 0);
  NSUInteger last = NSMaxRange(r) - n;
  if (o & NSDataSearchAnchored) {
    NSUInteger at = o & NSDataSearchBackwards ? last : r.location;
    return memcmp(p + at, w, n) ? NSMakeRange(NSNotFound, 0) : NSMakeRange(at, n);
  }
  if (o & NSDataSearchBackwards) {
    for (NSUInteger i = last + 1; i-- > r.location;) if (p[i] == w[0] && !memcmp(p + i, w, n)) return NSMakeRange(i, n);
    return NSMakeRange(NSNotFound, 0);
  }
  const uint8_t *f = memmem(p + r.location, r.length, w, n);
  return f ? NSMakeRange((NSUInteger)(f - p), n) : NSMakeRange(NSNotFound, 0);
}
- (void)enumerateByteRangesUsingBlock:(void(NS_NOESCAPE ^)(const void *, NSRange, BOOL *))block {
  BOOL stop = NO;
  if ([self length]) block([self bytes], NSMakeRange(0, [self length]), &stop);
}
@end

// ---- Base 64 ----
static const char digits64[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
static char *encode64(const uint8_t *p, NSUInteger n, NSDataBase64EncodingOptions o, NSUInteger *length) {
  NSUInteger line = o & NSDataBase64Encoding64CharacterLineLength   ? 64
                    : o & NSDataBase64Encoding76CharacterLineLength ? 76
                                                                    : 0;
  BOOL cr = o & NSDataBase64EncodingEndLineWithCarriageReturn, lf = o & NSDataBase64EncodingEndLineWithLineFeed;
  if (!cr && !lf) cr = lf = YES;
  NSUInteger size = (n + 2) / 3 * 4, k = 0, col = 0;
  char *s = malloc(size + (line ? size / line * 2 : 0) + 1);
  for (NSUInteger i = 0; i < n; i += 3) {
    if (line && col == line) { if (cr) s[k++] = '\r'; if (lf) s[k++] = '\n'; col = 0; }
    uint32_t v = (uint32_t)p[i] << 16 | (i + 1 < n ? p[i + 1] : 0) << 8 | (i + 2 < n ? p[i + 2] : 0);
    s[k++] = digits64[v >> 18];
    s[k++] = digits64[v >> 12 & 63];
    s[k++] = i + 1 < n ? digits64[v >> 6 & 63] : '=';
    s[k++] = i + 2 < n ? digits64[v & 63] : '=';
    col += 4;
  }
  *length = k;
  return s;
}
static NSData *decode64(const uint8_t *p, NSUInteger n, BOOL lenient) {
  int8_t value[256];
  memset(value, -1, sizeof value);
  for (int i = 0; i < 64; i++) value[(uint8_t)digits64[i]] = (int8_t)i;
  uint8_t *out = malloc(n / 4 * 3 + 4);
  NSUInteger k = 0, have = 0, pad = 0;
  uint32_t bits = 0;
  for (NSUInteger i = 0; i < n; i++) {
    uint8_t c = p[i];
    if (c == '=') { pad++; continue; }
    if (value[c] < 0) { if (lenient) continue; goto bad; }
    if (pad) { if (lenient) break; goto bad; }
    bits = bits << 6 | (uint32_t)value[c];
    if (++have % 4 == 0) {
      out[k++] = (uint8_t)(bits >> 16);
      out[k++] = (uint8_t)(bits >> 8);
      out[k++] = (uint8_t)bits;
    }
  }
  NSUInteger rest = have % 4;
  if (rest == 1 || (rest ? pad != 4 - rest : pad)) goto bad;
  if (rest == 2) out[k++] = (uint8_t)(bits >> 4);
  if (rest == 3) { out[k++] = (uint8_t)(bits >> 10); out[k++] = (uint8_t)(bits >> 2); }
  return [(NSData *)adopt(out, k, free_bytes) autorelease];
bad:
  free(out);
  return nil;
}
@implementation NSData (NSDataBase64Encoding)
// Not one through the other: Swift has one name for both, which a subclass in Swift may override without having the other.
static NSData *init64(NSData *self, NSData *d, NSDataBase64DecodingOptions o) {
  NSData *plain = decode64([d bytes], [d length], o & NSDataBase64DecodingIgnoreUnknownCharacters);
  if (!plain) { [self release]; return nil; }
  return [self initWithData:plain];
}
- (id)initWithBase64EncodedString:(NSString *)s options:(NSDataBase64DecodingOptions)o {
  if (!s) APXRaise(NSInvalidArgumentException, @"*** %@: nil string argument", APXMethodName(self, _cmd));
  return init64(self, [s dataUsingEncoding:NSUTF8StringEncoding], o);
}
- (id)initWithBase64EncodedData:(NSData *)d options:(NSDataBase64DecodingOptions)o { return init64(self, d, o); }
- (NSString *)base64EncodedStringWithOptions:(NSDataBase64EncodingOptions)o {
  NSUInteger n;
  char *s = encode64([self bytes], [self length], o, &n);
  NSString *r = APXStringASCII(s, n);
  free(s);
  return r;
}
- (NSData *)base64EncodedDataWithOptions:(NSDataBase64EncodingOptions)o {
  NSUInteger n;
  char *s = encode64([self bytes], [self length], o, &n);
  return [(NSData *)adopt(s, n, free_bytes) autorelease];
}
@end

// ---- NSMutableData ----
@implementation NSConcreteMutableData
static void grow(NSConcreteMutableData *d, NSUInteger want) {
  if (want <= d->_capacity) return;
  NSUInteger cap = MAX(want, MAX(d->_capacity * 2, 16));
  uint8_t *p = realloc(d->_bytes, cap);
  if (!p) APXRaise(NSMallocException, @"*** out of memory for data of %lu bytes", (unsigned long)want);
  d->_bytes = p;
  d->_capacity = cap;
}
- (void)dealloc { free(_bytes); [super dealloc]; }
- (id)init { return self; }
- (id)initWithBytes:(const void *)p length:(NSUInteger)n {
  if (n) { grow(self, n); memcpy(_bytes, p, n); _length = n; }
  return self;
}
- (id)initWithCapacity:(NSUInteger)n { if (n && n < 1ul << 30) grow(self, n); return self; }
- (id)initWithLength:(NSUInteger)n {
  _bytes = calloc(n ? n : 1, 1);
  if (!_bytes) APXRaise(NSMallocException, @"*** out of memory for data of %lu bytes", (unsigned long)n);
  _length = _capacity = n;
  return self;
}
- (NSUInteger)length { return _length; }
- (const void *)bytes { return _bytes ?: (const void *)""; }
- (void *)mutableBytes { if (!_bytes) grow(self, 1); return _bytes; }
- (void)setLength:(NSUInteger)n {
  grow(self, n);
  if (n > _length) memset(_bytes + _length, 0, n - _length);
  _length = n;
}
- (void)appendBytes:(const void *)p length:(NSUInteger)n {
  if (!n) return;
  if (_bytes && (const uint8_t *)p >= _bytes && (const uint8_t *)p < _bytes + _length) {  // from itself
    NSUInteger at = (NSUInteger)((const uint8_t *)p - _bytes);
    grow(self, _length + n);
    p = _bytes + at;
  } else {
    grow(self, _length + n);
  }
  memcpy(_bytes + _length, p, n);
  _length += n;
}
@end
@implementation NSMutableData
+ (id)allocWithZone:(NSZone *)zone {
  return class_createInstance(self == [NSMutableData class] ? [NSConcreteMutableData class] : self, 0);
}
- (void *)mutableBytes {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
- (NSUInteger)length { return [super length]; }
- (void)setLength:(NSUInteger)n {
  APXRaise(NSInvalidArgumentException, @"*** %@: only defined for abstract class", APXMethodName(self, _cmd));
}
@end
@implementation NSMutableData (NSMutableDataCreation)
+ (id)dataWithCapacity:(NSUInteger)n { return [[[self alloc] initWithCapacity:n] autorelease]; }
+ (id)dataWithLength:(NSUInteger)n { return [[[self alloc] initWithLength:n] autorelease]; }
- (id)initWithCapacity:(NSUInteger)n { return [self init]; }
- (id)initWithLength:(NSUInteger)n { if ((self = [self init])) [self setLength:n]; return self; }
@end
@implementation NSMutableData (NSExtendedMutableData)
- (void)appendBytes:(const void *)p length:(NSUInteger)n {
  NSUInteger at = [self length];
  [self setLength:at + n];
  memcpy((char *)[self mutableBytes] + at, p, n);
}
- (void)appendData:(NSData *)d { [self appendBytes:[d bytes] length:[d length]]; }
- (void)increaseLengthBy:(NSUInteger)n { [self setLength:[self length] + n]; }
- (void)replaceBytesInRange:(NSRange)r withBytes:(const void *)p {
  NSUInteger n = [self length];
  if (r.location > n) CHECK_RANGE(r, n);
  if (NSMaxRange(r) > n) [self setLength:NSMaxRange(r)];
  memmove((char *)[self mutableBytes] + r.location, p, r.length);
}
- (void)resetBytesInRange:(NSRange)r {
  if (r.location > [self length]) CHECK_RANGE(r, [self length]);
  if (NSMaxRange(r) > [self length]) [self setLength:NSMaxRange(r)];
  memset((char *)[self mutableBytes] + r.location, 0, r.length);
}
- (void)setData:(NSData *)d {
  NSData *from = [[d copy] autorelease];
  [self setLength:[from length]];
  if ([from length]) memcpy([self mutableBytes], [from bytes], [from length]);
}
- (void)replaceBytesInRange:(NSRange)r withBytes:(const void *)p length:(NSUInteger)n {
  NSUInteger old = [self length], tail = old - NSMaxRange(r);
  CHECK_RANGE(r, old);
  if (n > r.length) [self setLength:old + n - r.length];
  char *b = [self mutableBytes];
  memmove(b + r.location + n, b + NSMaxRange(r), tail);
  if (p) memcpy(b + r.location, p, n);
  else memset(b + r.location, 0, n);
  if (n < r.length) [self setLength:old + n - r.length];
}
@end
@implementation NSPurgeableData {  // nothing here purges it, so its contents are always there
  NSMutableData *_store;
  NSInteger _uses;
}
- (id)init { if ((self = [super init])) { _store = [[NSMutableData alloc] init]; _uses = 1; } return self; }
- (id)initWithBytes:(const void *)p length:(NSUInteger)n {
  if ((self = [self init])) [_store appendBytes:p length:n];
  return self;
}
- (void)dealloc { [_store release]; [super dealloc]; }
- (NSUInteger)length { return [_store length]; }
- (void)setLength:(NSUInteger)n { [_store setLength:n]; }
- (const void *)bytes { return [_store bytes]; }
- (void *)mutableBytes { return [_store mutableBytes]; }
- (BOOL)beginContentAccess { _uses++; return YES; }
- (void)endContentAccess { _uses--; }
- (void)discardContentIfPossible { if (_uses <= 0) [_store setLength:0]; }
- (BOOL)isContentDiscarded { return NO; }
@end
