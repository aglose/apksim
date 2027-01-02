#import "Net_Private.h"
#include "../../../runtime/apx.h"
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

NSString *const NSFileHandleOperationException = @"NSFileHandleOperationException";
NSString *const NSFileHandleReadCompletionNotification = @"NSFileHandleReadCompletionNotification";
NSString *const NSFileHandleReadToEndOfFileCompletionNotification = @"NSFileHandleReadToEndOfFileCompletionNotification";
NSString *const NSFileHandleDataAvailableNotification = @"NSFileHandleDataAvailableNotification";
NSString *const NSFileHandleNotificationDataItem = @"NSFileHandleNotificationDataItem";

@interface __APXFileWatch : NSObject {
 @public
  __weak NSFileHandle *_handle;
  int _fd;
  BOOL _writing;
}
@end
@implementation __APXFileWatch
@end

@interface NSFileHandle ()
- (void)_apxWatch:(BOOL)writing;
@end

@implementation NSFileHandle {
  int _fd;
  BOOL _owned;
  void (^_reader)(NSFileHandle *);
  void (^_writer)(NSFileHandle *);
  BOOL _watching[2];
}
- (instancetype)initWithFileDescriptor:(int)fd closeOnDealloc:(BOOL)owned {
  if ((self = [super init])) {
    _fd = fd;
    _owned = owned;
  }
  return self;
}
- (instancetype)initWithFileDescriptor:(int)fd { return [self initWithFileDescriptor:fd closeOnDealloc:NO]; }
- (instancetype)init { return [self initWithFileDescriptor:-1 closeOnDealloc:NO]; }
- (void)dealloc { if (_owned && _fd >= 0) close(_fd); }
#define STANDARD(name, fd) \
  + (NSFileHandle *)name { \
    static NSFileHandle *h; \
    static dispatch_once_t once; \
    dispatch_once(&once, ^{ h = [[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:NO]; }); \
    return h; \
  }
STANDARD(fileHandleWithStandardInput, 0)
STANDARD(fileHandleWithStandardOutput, 1)
STANDARD(fileHandleWithStandardError, 2)
STANDARD(fileHandleWithNullDevice, open("/dev/null", O_RDWR | O_CLOEXEC))

+ (instancetype)_apxPath:(NSString *)path flags:(int)flags error:(NSError **)error {
  int fd = path ? open(path.fileSystemRepresentation, flags | O_CLOEXEC) : -1;
  if (fd >= 0) return [[self alloc] initWithFileDescriptor:fd closeOnDealloc:YES];
  APXSetError(error, APXPosixError(path ? errno : ENOENT, path, flags != O_RDONLY));
  return nil;
}
+ (instancetype)fileHandleForReadingAtPath:(NSString *)p { return [self _apxPath:p flags:O_RDONLY error:NULL]; }
+ (instancetype)fileHandleForWritingAtPath:(NSString *)p { return [self _apxPath:p flags:O_WRONLY error:NULL]; }
+ (instancetype)fileHandleForUpdatingAtPath:(NSString *)p { return [self _apxPath:p flags:O_RDWR error:NULL]; }
+ (instancetype)fileHandleForReadingFromURL:(NSURL *)u error:(NSError **)e { return [self _apxPath:u.path flags:O_RDONLY error:e]; }
+ (instancetype)fileHandleForWritingToURL:(NSURL *)u error:(NSError **)e { return [self _apxPath:u.path flags:O_WRONLY error:e]; }
+ (instancetype)fileHandleForUpdatingURL:(NSURL *)u error:(NSError **)e { return [self _apxPath:u.path flags:O_RDWR error:e]; }
- (int)fileDescriptor { return _fd; }

// ---- With errors ----
- (BOOL)_apxFailed:(int)err writing:(BOOL)writing error:(NSError **)error {
  APXSetError(error, APXPosixError(err, nil, writing));
  return NO;
}
// Up to `max` bytes; until there are that many, or with `once` only what one read gives.
- (NSData *)_apxRead:(NSUInteger)max once:(BOOL)once error:(NSError **)error {
  NSMutableData *d = [NSMutableData data];
  struct stat st;
  NSUInteger step = 65536;
  if (max > step && !fstat(_fd, &st) && S_ISREG(st.st_mode)) {
    off_t at = lseek(_fd, 0, SEEK_CUR);
    if (at >= 0 && st.st_size > at) step = MAX(step, (NSUInteger)(st.st_size - at) + 1);
  }
  while (d.length < max) {
    NSUInteger had = d.length, want = MIN(step, max - had);
    d.length = had + want;
    ssize_t n = read(_fd, (uint8_t *)d.mutableBytes + had, want);
    int err = errno;
    d.length = had + MAX(n, 0);
    if (n < 0 && err == EINTR) continue;
    if (n < 0) {
      [self _apxFailed:err writing:NO error:error];
      return nil;
    }
    if (n == 0 || once) break;
  }
  return d;
}
- (NSData *)readDataToEndOfFileAndReturnError:(NSError **)e { return [self _apxRead:NSUIntegerMax once:NO error:e]; }
- (NSData *)readDataUpToLength:(NSUInteger)n error:(NSError **)e { return [self _apxRead:n once:NO error:e]; }
- (BOOL)writeData:(NSData *)data error:(NSError **)error {
  const uint8_t *p = data.bytes;
  for (NSUInteger left = data.length; left;) {
    ssize_t n = write(_fd, p, left);
    if (n < 0 && errno == EINTR) continue;
    if (n < 0) return [self _apxFailed:errno writing:YES error:error];
    p += n;
    left -= n;
  }
  return YES;
}
- (BOOL)_apxSeek:(off_t)at from:(int)whence to:(unsigned long long *)offset error:(NSError **)error {
  off_t now = lseek(_fd, at, whence);
  if (now < 0) return [self _apxFailed:errno writing:NO error:error];
  if (offset) *offset = now;
  return YES;
}
- (BOOL)getOffset:(unsigned long long *)o error:(NSError **)e { return [self _apxSeek:0 from:SEEK_CUR to:o error:e]; }
- (BOOL)seekToEndReturningOffset:(unsigned long long *)o error:(NSError **)e { return [self _apxSeek:0 from:SEEK_END to:o error:e]; }
- (BOOL)seekToOffset:(unsigned long long)o error:(NSError **)e { return [self _apxSeek:o from:SEEK_SET to:NULL error:e]; }
- (BOOL)truncateAtOffset:(unsigned long long)o error:(NSError **)e {
  return ftruncate(_fd, o) ? [self _apxFailed:errno writing:YES error:e] : [self seekToOffset:o error:e];
}
- (BOOL)synchronizeAndReturnError:(NSError **)e { return fsync(_fd) ? [self _apxFailed:errno writing:YES error:e] : YES; }
- (BOOL)closeAndReturnError:(NSError **)e {
  self.readabilityHandler = nil;
  self.writeabilityHandler = nil;
  int fd = _fd;
  _fd = -1;
  return fd >= 0 && close(fd) ? [self _apxFailed:errno writing:YES error:e] : YES;
}

// ---- With exceptions ----
- (void)_apxRaise:(NSError *)e in:(SEL)sel {
  NSError *under = e.userInfo[NSUnderlyingErrorKey] ?: e;
  APXRaise(NSFileHandleOperationException, @"*** %@: %s", APXMethodName(self, sel), strerror((int)under.code));
}
#define CHECKED(call) NSError *e = nil; if (!(call)) [self _apxRaise:e in:_cmd]
- (NSData *)availableData {
  struct stat st;
  BOOL file = !fstat(_fd, &st) && S_ISREG(st.st_mode);
  NSData *d;
  CHECKED(d = [self _apxRead:file ? NSUIntegerMax : 65536 once:!file error:&e]);
  return d;
}
- (NSData *)readDataToEndOfFile { NSData *d; CHECKED(d = [self readDataToEndOfFileAndReturnError:&e]); return d; }
- (NSData *)readDataOfLength:(NSUInteger)n { NSData *d; CHECKED(d = [self readDataUpToLength:n error:&e]); return d; }
- (void)writeData:(NSData *)data { CHECKED([self writeData:data error:&e]); }
- (unsigned long long)offsetInFile { unsigned long long o = 0; CHECKED([self getOffset:&o error:&e]); return o; }
- (unsigned long long)seekToEndOfFile { unsigned long long o = 0; CHECKED([self seekToEndReturningOffset:&o error:&e]); return o; }
- (void)seekToFileOffset:(unsigned long long)o { CHECKED([self seekToOffset:o error:&e]); }
- (void)truncateFileAtOffset:(unsigned long long)o { CHECKED([self truncateAtOffset:o error:&e]); }
- (void)synchronizeFile { CHECKED([self synchronizeAndReturnError:&e]); }
- (void)closeFile { [self closeAndReturnError:NULL]; }

// ---- In the background ----
// A thread per handle and direction that waits for the file and calls the handler, until that is nil or the handle is gone.
static void watch(void *context) {
  __APXFileWatch *w = CFBridgingRelease(context);
  for (;;) {
    @autoreleasepool {
      int ready = apx_fd_wait(w->_fd, w->_writing, 100);
      NSFileHandle *h = w->_handle;
      if (!h) return;
      void (^handler)(NSFileHandle *) = nil;
      @synchronized(h) {
        handler = w->_writing ? h->_writer : h->_reader;
        if (!handler || ready < 0 || h->_fd != w->_fd) {
          h->_watching[w->_writing] = NO;
          return;
        }
      }
      if (ready) handler(h);
    }
  }
}
- (void)_apxWatch:(BOOL)writing {  // with the lock
  if (_watching[writing] || _fd < 0) return;
  _watching[writing] = YES;
  __APXFileWatch *w = [__APXFileWatch new];
  w->_handle = self;
  w->_fd = _fd;
  w->_writing = writing;
  apx_worker(watch, (void *)CFBridgingRetain(w));
}
- (void (^)(NSFileHandle *))readabilityHandler { @synchronized(self) { return _reader; } }
- (void (^)(NSFileHandle *))writeabilityHandler { @synchronized(self) { return _writer; } }
- (void)setReadabilityHandler:(void (^)(NSFileHandle *))h {
  @synchronized(self) {
    _reader = [h copy];
    if (h) [self _apxWatch:NO];
  }
}
- (void)setWriteabilityHandler:(void (^)(NSFileHandle *))h {
  @synchronized(self) {
    _writer = [h copy];
    if (h) [self _apxWatch:YES];
  }
}

- (void)_apxBackground:(NSData * (^)(void))work notify:(NSString *)name modes:(NSArray *)modes {
  NSRunLoop *loop = NSRunLoop.currentRunLoop;
  void (^job)(void) = ^{
    NSData *d = work();
    [loop performInModes:modes ?: @[NSDefaultRunLoopMode] block:^{
      [NSNotificationCenter.defaultCenter postNotificationName:name object:self userInfo:d ? @{NSFileHandleNotificationDataItem : d} : nil];
    }];
  };
  dispatch_async(dispatch_get_global_queue(0, 0), job);
}
- (void)readInBackgroundAndNotifyForModes:(NSArray<NSRunLoopMode> *)modes {
  [self _apxBackground:^{ return [self _apxRead:65536 once:YES error:NULL] ?: [NSData data]; } notify:NSFileHandleReadCompletionNotification modes:modes];
}
- (void)readInBackgroundAndNotify { [self readInBackgroundAndNotifyForModes:nil]; }
- (void)readToEndOfFileInBackgroundAndNotifyForModes:(NSArray<NSRunLoopMode> *)modes {
  [self _apxBackground:^{ return [self readDataToEndOfFileAndReturnError:NULL] ?: [NSData data]; } notify:NSFileHandleReadToEndOfFileCompletionNotification
             modes:modes];
}
- (void)readToEndOfFileInBackgroundAndNotify { [self readToEndOfFileInBackgroundAndNotifyForModes:nil]; }
- (void)waitForDataInBackgroundAndNotifyForModes:(NSArray<NSRunLoopMode> *)modes {
  [self _apxBackground:^{
    while (self->_fd >= 0 && !apx_fd_wait(self->_fd, 0, 100)) {}
    return (NSData *)nil;
  } notify:NSFileHandleDataAvailableNotification modes:modes];
}
- (void)waitForDataInBackgroundAndNotify { [self waitForDataInBackgroundAndNotifyForModes:nil]; }
@end

@implementation NSPipe {
  NSFileHandle *_reading, *_writing;
}
+ (NSPipe *)pipe { return [[self alloc] init]; }
- (instancetype)init {
  int fd[2];
  if (!(self = [super init]) || apx_pipe(fd)) return nil;
  _reading = [[NSFileHandle alloc] initWithFileDescriptor:fd[0] closeOnDealloc:YES];
  _writing = [[NSFileHandle alloc] initWithFileDescriptor:fd[1] closeOnDealloc:YES];
  return self;
}
- (NSFileHandle *)fileHandleForReading { return _reading; }
- (NSFileHandle *)fileHandleForWriting { return _writing; }
@end
