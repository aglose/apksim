// ANGLE's compiled shaders, kept between launches: libglcache, loaded by nativegl.c with ANGLE, so an app that makes no
// GL call loads neither.
//
// ANGLE turns each GLES shader into Metal source, and Metal compiles that when the program links: 15-60 ms each, one after
// another on the thread that links, over 60 programs before an app with an older Flutter engine shows a frame. macOS keeps
// what it compiled by its source, but ANGLE writes a shader's structs in an order that changes with every launch, so the
// source was a new one each time. Here a library is kept under a key that does not see that order.
//
// - Where it hooks: MTLDevice's newLibraryWithSource (both forms), for calls from ANGLE's library; the device's other
//   users (AGSL, gpushader.m: its sources have the app's own names in them, ANGLE among them) go through untouched. A compiled library is written with -[_MTLLibrary
//   serializeToURL:error:], which is not public: without it nothing is kept, only compiled side by side. It is read with the public newLibraryWithData.
// - Where it is kept: <cache>/shaders/<ANGLE's UUID and the macOS build, hashed>/<package>.pack. On a miss the other
//   apps' packs there are asked (apps built with one engine share nearly all of its shaders), and what they had is added
//   to this app's own.
// - A pack is replaced whole (a temporary file renamed over it), under a lock, with what another process saved since. An
//   entry has a checksum: a damaged or cut-off file loses those entries and is written anew.
// docs/internals/native.md "Native EGL".
#import <CommonCrypto/CommonDigest.h>
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>
#import <objc/runtime.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <mach-o/loader.h>
#include <objc/message.h>
#include <pthread.h>
#include <stdatomic.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <sys/sysctl.h>
#include <sys/time.h>
#include <zlib.h>

// A pack: MAGIC, then entries one after another, each an Entry and its library, padded to 8 bytes.
static const char MAGIC[16] = "apksim shaders1";
typedef struct {
  uint8_t key[CC_SHA256_DIGEST_LENGTH];
  uint32_t size, crc;
} Entry;
enum { ENTRY_BYTES = sizeof(Entry), PACK_MAX = 16 << 20, FOLDER_MAX = 128 << 20, UNUSED_DAYS = 30 };

@interface APKSIMShaderPack : NSObject {
 @public
  NSData *map;  // the file, mapped: replaced by rename, never written in place
  NSMutableArray<NSData *> *order;  // keys, as they are in the file
  NSMutableDictionary<NSData *, NSNumber *> *at;  // key -> its Entry's offset
}
@end
@implementation APKSIMShaderPack
@end

static NSString *folder, *own_path;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;  // guards what follows
static APKSIMShaderPack *own;
static NSArray<APKSIMShaderPack *> *others;  // nil until the first miss
static NSMutableDictionary<NSData *, NSData *> *fresh;  // not in the own pack yet
static NSMutableSet<NSData *> *used;  // this launch: kept first when a pack is full
static int save_due, told, hits, shared, compiled;
static double compile_ms, last_use;
static int can_keep;  // serializeToURL is there
static dispatch_queue_t saver;

// A library that is not compiled yet, handed to ANGLE at once: ANGLE asks a library for its functions when a program is
// first drawn with, not when it links. An engine that links 60 programs before its first frame then has them compiled
// beside it and waits only for those the frame uses, which go first. macOS compiles two at a time for a process, however
// many are asked for (shouldMaximizeConcurrentCompilation changes nothing for sources), so no more are handed to it.
enum { COMPILERS = 2 };
@interface APKSIMPendingLibrary : NSObject {
 @public
  dispatch_group_t done;
  void (^compile)(void);
  id<MTLLibrary> library;  // nil when Metal refused the source
  NSError *error;
}
@end
static NSMutableArray<APKSIMPendingLibrary *> *queued;  // under `lock`, as is:
static int compiling;

// Starts [wanted] now if it is still queued, else the next ones while there is a compiler free.
static void compile_next(APKSIMPendingLibrary *wanted) {
  for (;;) {
    pthread_mutex_lock(&lock);
    APKSIMPendingLibrary *p = wanted ? ([queued containsObject:wanted] ? wanted : nil) : compiling < COMPILERS ? queued.firstObject : nil;
    if (p) {
      [queued removeObjectIdenticalTo:p];
      compiling++;
    }
    pthread_mutex_unlock(&lock);
    if (!p) return;
    p->compile();
    p->compile = nil;
  }
}

@implementation APKSIMPendingLibrary
- (id<MTLLibrary>)wait {
  compile_next(self);
  dispatch_group_wait(done, DISPATCH_TIME_FOREVER);
  return library;
}
- (id)forwardingTargetForSelector:(SEL)selector {
  return [self wait];
}
- (id<MTLFunction>)newFunctionWithName:(NSString *)name {
  return [[self wait] newFunctionWithName:name];
}
- (id<MTLFunction>)newFunctionWithName:(NSString *)name constantValues:(MTLFunctionConstantValues *)values error:(NSError **)out {
  if ([self wait]) return [library newFunctionWithName:name constantValues:values error:out];
  if (out) *out = error;
  return nil;
}
@end
static NSMutableDictionary<NSData *, APKSIMPendingLibrary *> *pending;  // under `lock`

static double now_ms(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1e6; }

static APKSIMShaderPack *pack_open(NSString *path) {
  APKSIMShaderPack *p = [APKSIMShaderPack new];
  p->order = [NSMutableArray new];
  p->at = [NSMutableDictionary new];
  p->map = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedAlways error:nil];
  const uint8_t *b = p->map.bytes;
  size_t n = p->map.length, i = sizeof MAGIC;
  if (n < i || memcmp(b, MAGIC, sizeof MAGIC)) return p;
  while (i + ENTRY_BYTES <= n) {
    const Entry *e = (const Entry *)(b + i);
    if (!e->size || e->size > n - i - ENTRY_BYTES) break;  // cut off
    NSData *key = [NSData dataWithBytes:e->key length:sizeof e->key];
    if (!p->at[key]) [p->order addObject:key];
    p->at[key] = @(i);
    i += ENTRY_BYTES + ((e->size + 7) & ~(size_t)7);
  }
  return p;
}

// The library kept under [key], pointing into the mapped file, or nil: none, or damaged.
static NSData *pack_get(APKSIMShaderPack *p, NSData *key) {
  NSNumber *at = p ? p->at[key] : nil;
  if (!at) return nil;
  const Entry *e = (const Entry *)((const uint8_t *)p->map.bytes + at.unsignedLongValue);
  if (crc32(0, (const uint8_t *)(e + 1), e->size) != e->crc) return nil;
  NSData *map = p->map;
  return [[NSData alloc] initWithBytesNoCopy:(void *)(e + 1) length:e->size deallocator:^(void *bytes, NSUInteger length) {
    (void)bytes, (void)length, (void)map;  // the mapping lives as long as its last library
  }];
}

// A struct's lines without the numbers of its padding (`char ANGLE_24_pad[12];`), which count in the order of the structs
// and are named nowhere else.
static void digest_struct(const char *s, const char *end, unsigned char *digest) {
  CC_SHA256_CTX c;
  CC_SHA256_Init(&c);
  while (s < end) {
    static const char pad[] = "  char ANGLE_";
    size_t n = strcspn(s, "\n") + 1;
    if (!strncmp(s, pad, sizeof pad - 1)) {
      size_t digits = strspn(s + sizeof pad - 1, "0123456789");
      CC_SHA256_Update(&c, pad, sizeof pad - 1);
      s += sizeof pad - 1 + digits;
      n -= sizeof pad - 1 + digits;
    }
    CC_SHA256_Update(&c, s, (CC_LONG)n);
    s += n;
  }
  CC_SHA256_Final(digest, &c);
}

// The same for two sources that differ in the order of their structs only (each a `struct NAME`, `{`, ... `};` of whole
// lines), which means nothing in Metal's language as both compile, and for the same options.
static NSData *key_of(const char *s, MTLCompileOptions *o) {
  CC_SHA256_CTX all;
  CC_SHA256_Init(&all);
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"  // what ANGLE sets; mathMode follows it
  NSString *options = o ? [NSString stringWithFormat:@"%d %d %lu %ld %@ %@", (int)o.fastMathEnabled, (int)o.preserveInvariance,
      (unsigned long)o.languageVersion, (long)o.optimizationLevel, @(o.libraryType), o.preprocessorMacros] : @"-";
#pragma clang diagnostic pop
  CC_SHA256_Update(&all, options.UTF8String, (CC_LONG)strlen(options.UTF8String) + 1);
  NSMutableArray<NSData *> *structs = [NSMutableArray new];
  while (*s) {
    size_t line = strcspn(s, "\n");
    const char *end = NULL;
    if (!strncmp(s, "struct ", 7) && !strncmp(s + line, "\n{\n", 3)) end = strstr(s + line, "\n};\n");
    if (end) {
      line = (size_t)(end + 3 - s);
      unsigned char d[CC_SHA256_DIGEST_LENGTH];
      digest_struct(s, end + 1, d);
      [structs addObject:[NSData dataWithBytes:d length:sizeof d]];
    } else if (line) {
      CC_SHA256_Update(&all, s, (CC_LONG)line);
      CC_SHA256_Update(&all, "\n", 1);
    }
    s += line;
    if (*s) s++;
  }
  [structs sortUsingComparator:^(NSData *a, NSData *b) {
    int c = memcmp(a.bytes, b.bytes, CC_SHA256_DIGEST_LENGTH);
    return c < 0 ? NSOrderedAscending : c ? NSOrderedDescending : NSOrderedSame;
  }];
  for (NSData *d in structs) CC_SHA256_Update(&all, d.bytes, (CC_LONG)d.length);
  unsigned char d[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256_Final(d, &all);
  return [NSData dataWithBytes:d length:sizeof d];
}

static NSArray<NSString *> *packs_newest_first(void) {
  NSFileManager *fm = NSFileManager.defaultManager;
  NSMutableArray *found = [NSMutableArray new];
  for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:nil]) {
    NSString *path = [folder stringByAppendingPathComponent:name];
    struct stat st;
    if ([name hasSuffix:@".pack"] && !lstat(path.fileSystemRepresentation, &st) && S_ISREG(st.st_mode)) [found addObject:@[ @(st.st_mtime), path, @(st.st_size) ]];
  }
  [found sortUsingComparator:^(NSArray *a, NSArray *b) { return [b[0] compare:a[0]]; }];
  return found;
}

// Packs not used lately go, then the ones used longest ago until the rest fit; so do other ANGLE's and macOS's folders,
// and the temporary files of a save that was killed.
static void sweep(void) {
  NSFileManager *fm = NSFileManager.defaultManager;
  time_t now = time(NULL);
  size_t total = 0;
  for (NSArray *p in packs_newest_first()) {
    total += [p[2] unsignedLongValue];
    if (![p[1] isEqual:own_path] && (total > FOLDER_MAX || now - [p[0] longValue] > UNUSED_DAYS * 86400L)) [fm removeItemAtPath:p[1] error:nil];
  }
  struct stat st;
  for (NSString *name in [fm contentsOfDirectoryAtPath:folder error:nil]) {
    NSString *path = [folder stringByAppendingPathComponent:name];
    if ([name hasSuffix:@".tmp"] && !lstat(path.fileSystemRepresentation, &st) && now - st.st_mtime > 3600) [fm removeItemAtPath:path error:nil];
  }
  NSString *root = folder.stringByDeletingLastPathComponent;
  for (NSString *name in [fm contentsOfDirectoryAtPath:root error:nil]) {
    NSString *path = [root stringByAppendingPathComponent:name];
    if (![path isEqual:folder] && !lstat(path.fileSystemRepresentation, &st) && now - st.st_mtime > UNUSED_DAYS * 86400L) [fm removeItemAtPath:path error:nil];
  }
}

static void save(void) {
  pthread_mutex_lock(&lock);
  save_due = 0;
  NSDictionary<NSData *, NSData *> *add = [fresh copy];
  NSSet *kept = [used copy];
  pthread_mutex_unlock(&lock);
  if (!add.count) return;
  int fd = open([folder stringByAppendingPathComponent:@"save.lock"].fileSystemRepresentation, O_CREAT | O_RDWR | O_CLOEXEC, 0644);
  for (int i = 0; fd >= 0 && flock(fd, LOCK_EX | LOCK_NB) && i < 20; i++) usleep(100000);  // a stopped process may hold it
  APKSIMShaderPack *disk = pack_open(own_path);
  // What this launch used first, as the pack's limit drops the end; then as it was.
  NSMutableArray<NSArray *> *all = [NSMutableArray new];
  for (int pass = 0; pass < 2; pass++) {
    for (NSData *key in disk->order) {
      if ([kept containsObject:key] != !pass || add[key]) continue;
      NSData *d = pack_get(disk, key);
      if (d) [all addObject:@[ key, d ]];
    }
    if (!pass) for (NSData *key in add) [all addObject:@[ key, add[key] ]];
  }
  NSMutableData *out = [NSMutableData dataWithBytes:MAGIC length:sizeof MAGIC];
  for (NSArray *kv in all) {
    NSData *d = kv[1];
    if (out.length + ENTRY_BYTES + d.length + 8 > PACK_MAX) continue;
    Entry e = {.size = (uint32_t)d.length, .crc = (uint32_t)crc32(0, d.bytes, (uInt)d.length)};
    memcpy(e.key, [kv[0] bytes], sizeof e.key);
    [out appendBytes:&e length:sizeof e];
    [out appendData:d];
    [out increaseLengthBy:-d.length & 7];
  }
  NSString *tmp = [own_path stringByAppendingFormat:@".%d.tmp", getpid()];
  int ok = [out writeToFile:tmp atomically:NO] && !rename(tmp.fileSystemRepresentation, own_path.fileSystemRepresentation);
  if (!ok) unlink(tmp.fileSystemRepresentation);
  if (ok) {
    APKSIMShaderPack *p = pack_open(own_path);
    pthread_mutex_lock(&lock);
    own = p;
    for (NSData *key in add) if (fresh[key] == add[key]) [fresh removeObjectForKey:key];
    pthread_mutex_unlock(&lock);
  }
  static int swept;
  if (!swept++) sweep();
  if (fd >= 0) close(fd);
}

// Called with `lock` held: written within a second, so that a launch that is quit early keeps most of what it compiled.
static void keep(NSData *key, NSData *library) {
  fresh[key] = library;
  if (save_due++) return;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), saver, ^{ @autoreleasepool { save(); } });
}

// One line for a launch's shaders, once none came for two seconds.
static void tell(void) {
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), saver, ^{
    pthread_mutex_lock(&lock);
    int quiet = now_ms() - last_use > 1900;
    int h = hits, s = shared, c = compiled;
    double ms = compile_ms;
    pthread_mutex_unlock(&lock);
    if (!quiet) return tell();
    fprintf(stderr, "[apksim] GL shaders: %d from the cache", h);
    if (s) fprintf(stderr, " (%d of them another app's)", s);
    fprintf(stderr, c ? ", %d compiled in %.0f ms\n" : "\n", c, ms);
  });
}

static id<MTLLibrary> cached(id<MTLDevice> device, NSData *key) {
  pthread_mutex_lock(&lock);
  last_use = now_ms();
  if (!told++) tell();
  NSData *d = fresh[key] ?: pack_get(own, key);
  int another = 0;
  if (!d) {
    if (!others) {
      NSMutableArray *found = [NSMutableArray new];
      for (NSArray *p in packs_newest_first()) if (![p[1] isEqual:own_path] && found.count < 32) [found addObject:pack_open(p[1])];
      others = found;
    }
    for (APKSIMShaderPack *p in others) if ((d = pack_get(p, key))) break;
    another = d != nil;
  }
  pthread_mutex_unlock(&lock);
  if (!d) return nil;
  dispatch_data_t data = dispatch_data_create(d.bytes, d.length, NULL, ^{ (void)d; });
  id<MTLLibrary> library = [device newLibraryWithData:data error:nil];
  if (!library.functionNames.count) return nil;
  pthread_mutex_lock(&lock);
  hits++;
  shared += another;
  [used addObject:key];
  if (another) keep(key, d);
  pthread_mutex_unlock(&lock);
  return library;
}

static void compiled_one(NSData *key, id<MTLLibrary> library, double ms) {
  pthread_mutex_lock(&lock);
  compiled++;
  compile_ms += ms;
  last_use = now_ms();
  pthread_mutex_unlock(&lock);
  static atomic_int number;
  int n = atomic_fetch_add(&number, 1);
  dispatch_async(saver, ^{ @autoreleasepool {
    NSString *tmp = [own_path stringByAppendingFormat:@".%d.%d.tmp", getpid(), n];
    BOOL (*serialize)(id, SEL, NSURL *, NSError **) = (void *)objc_msgSend;
    NSData *d = nil;
    if (can_keep && serialize(library, sel_registerName("serializeToURL:error:"), [NSURL fileURLWithPath:tmp], nil)) d = [NSData dataWithContentsOfFile:tmp];
    unlink(tmp.fileSystemRepresentation);
    pthread_mutex_lock(&lock);
    [pending removeObjectForKey:key];
    if (d.length && d.length < PACK_MAX / 4) {
      [used addObject:key];
      keep(key, d);
    }
    pthread_mutex_unlock(&lock);
  } });
}

typedef id<MTLLibrary> (*Sync)(id, SEL, NSString *, MTLCompileOptions *, NSError **) __attribute__((ns_returns_retained));
typedef void (*Async)(id, SEL, NSString *, MTLCompileOptions *, MTLNewLibraryCompletionHandler);
static Sync real_sync;
static Async real_async;

static const void *angle;  // where ANGLE's library is mapped

static NSData *angle_key(NSString *source, MTLCompileOptions *options, const void *caller) {
  Dl_info from;
  if (!dladdr(caller, &from) || from.dli_fbase != angle) return nil;
  const char *s = source.UTF8String;
  return s ? key_of(s, options) : nil;
}

__attribute__((ns_returns_retained))
static id<MTLLibrary> new_library(id self, SEL cmd, NSString *source, MTLCompileOptions *options, NSError **error) {
  NSData *key = angle_key(source, options, __builtin_return_address(0));
  if (!key) return real_sync(self, cmd, source, options, error);  // (outside the pool, which would take the error with it)
  @autoreleasepool {
    id<MTLLibrary> library = cached(self, key);
    if (library) return library;
    pthread_mutex_lock(&lock);
    APKSIMPendingLibrary *p = pending[key];
    if (!p) {
      NSString *text = [NSString stringWithUTF8String:source.UTF8String];  // compiled after the caller's memory may be gone
      MTLCompileOptions *with = [options copy];
      p = pending[key] = [APKSIMPendingLibrary new];
      dispatch_group_t group = p->done = dispatch_group_create();
      dispatch_group_enter(group);
      p->compile = ^{
        double from = now_ms();
        real_async(self, @selector(newLibraryWithSource:options:completionHandler:), text, with, ^(id<MTLLibrary> made, NSError *failure) {
          p->library = made;
          p->error = failure;
          if (!made) {  // perhaps for want of memory: asked again, it is compiled again
            pthread_mutex_lock(&lock);
            [pending removeObjectForKey:key];
            pthread_mutex_unlock(&lock);
          }
          dispatch_group_leave(group);
          if (made) compiled_one(key, made, now_ms() - from);
          else fprintf(stderr, "[apksim] GL shaders: Metal refused one of ANGLE's, programs with it do not draw: %.600s\n", failure.localizedDescription.UTF8String);
          pthread_mutex_lock(&lock);
          compiling--;
          pthread_mutex_unlock(&lock);
          compile_next(nil);
        });
      };
      [queued addObject:p];
    }
    pthread_mutex_unlock(&lock);
    compile_next(nil);
    return (id)p;
  }
}

static void new_library_async(id self, SEL cmd, NSString *source, MTLCompileOptions *options, MTLNewLibraryCompletionHandler done) {
  @autoreleasepool {
    NSData *key = angle_key(source, options, __builtin_return_address(0));
    id<MTLLibrary> library = key ? cached(self, key) : nil;
    if (library) {
      dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{ done(library, nil); });
      return;
    }
    double from = now_ms();
    real_async(self, cmd, source, options, !key ? done : ^(id<MTLLibrary> made, NSError *error) {
      if (made) compiled_one(key, made, now_ms() - from);
      done(made, error);
    });
  }
}

// A name for what the libraries depend on beside their source: the ANGLE that [symbol] is in, and this macOS.
static NSString *environment(void *symbol) {
  Dl_info info;
  if (!dladdr(symbol, &info)) return nil;
  CC_SHA256_CTX c;
  CC_SHA256_Init(&c);
  const struct mach_header_64 *h = info.dli_fbase;
  const uint8_t *p = (const uint8_t *)(h + 1);
  for (uint32_t i = 0; i < h->ncmds; i++, p += ((const struct load_command *)p)->cmdsize) {
    if (((const struct load_command *)p)->cmd == LC_UUID) CC_SHA256_Update(&c, ((const struct uuid_command *)p)->uuid, 16);
  }
  char build[64] = "";
  size_t n = sizeof build;
  sysctlbyname("kern.osversion", build, &n, NULL, 0);
  CC_SHA256_Update(&c, build, (CC_LONG)strlen(build));
  unsigned char d[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256_Final(d, &c);
  return [NSString stringWithFormat:@"%02x%02x%02x%02x%02x%02x%02x%02x", d[0], d[1], d[2], d[3], d[4], d[5], d[6], d[7]];
}

// Starts keeping the shaders ANGLE (the library [symbol] is in) compiles in the folder [root], as the app [name]'s. Before
// the first display of ANGLE's: its own shaders are compiled with that.
void glcache_start(const char *root, const char *name, void *symbol) {
  @autoreleasepool {
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    NSString *env = device ? environment(symbol) : nil;
    Class library = objc_getClass("_MTLLibrary");
    Dl_info info;
    if (!env || !dladdr(symbol, &info)) return;
    angle = info.dli_fbase;
    can_keep = library && class_getInstanceMethod(library, sel_registerName("serializeToURL:error:"));
    folder = [@(root) stringByAppendingPathComponent:env];
    if (![NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil]) return;
    own_path = [folder stringByAppendingPathComponent:[@(name) stringByAppendingString:@".pack"]];
    saver = dispatch_queue_create("apksim-gl-cache", dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    fresh = [NSMutableDictionary new];
    used = [NSMutableSet new];
    pending = [NSMutableDictionary new];
    queued = [NSMutableArray new];
    own = pack_open(own_path);
    struct stat st;  // in use, for the sweeps: noted once a day
    for (NSString *p in @[ own_path, folder ]) if (!stat(p.fileSystemRepresentation, &st) && time(NULL) - st.st_mtime > 86400) utimes(p.fileSystemRepresentation, NULL);
    Class c = object_getClass(device);
    Method sync = class_getInstanceMethod(c, @selector(newLibraryWithSource:options:error:));
    Method async = class_getInstanceMethod(c, @selector(newLibraryWithSource:options:completionHandler:));
    real_sync = (Sync)method_getImplementation(sync);
    real_async = (Async)method_getImplementation(async);
    method_setImplementation(sync, (IMP)new_library);
    method_setImplementation(async, (IMP)new_library_async);
  }
}

// For scripts/gl-cache-check.m: this launch's libraries from the cache, how many of those another app's, compiled, and not written yet.
void glcache_counts(int counts[4]) {
  pthread_mutex_lock(&lock);
  counts[0] = hits, counts[1] = shared, counts[2] = compiled, counts[3] = (int)(pending.count + fresh.count);
  pthread_mutex_unlock(&lock);
}
