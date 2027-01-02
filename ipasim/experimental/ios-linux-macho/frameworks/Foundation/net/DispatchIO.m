// dispatch_read, dispatch_write and the channels of dispatch_io, over the sources of runtime/dispatch.c.
//
// What is asked of one descriptor in one direction is done in the order it was asked. A socket or pipe is not blocking for as long as that
// takes; a regular file is read and written on a queue that may block.
#import "Net_Private.h"
#include <stdatomic.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

enum { CHUNK = 1 << 16 };
@class __APXFile;

__attribute__((objc_runtime_name("OS_dispatch_io")))  // Swift's DispatchIO
@interface __APXChannel : NSObject <OS_dispatch_io> {
 @package
  dispatch_io_type_t _type;
  __APXFile *_file;
  dispatch_queue_t _queue;
  void (^_cleanup)(int);
  size_t _low, _high;
  int _error;                     // it could not be made: what is asked of it fails with that
  BOOL _finished;                 // the descriptor is not its any more
  atomic_bool _closed, _stopped;  // _closed: set on _order, so what was asked before the call of dispatch_io_close is not refused
  dispatch_group_t _busy;
  dispatch_queue_t _order;  // of its operations and barriers
}
@end

// One operation.
@interface __APXTransfer : NSObject {
 @package
  __APXChannel *_channel;  // nil: of dispatch_read or dispatch_write, which hands out what there is, once
  BOOL _writes;
  off_t _offset;  // -1: a stream
  size_t _left;
  dispatch_data_t _data;  // read and not yet handed out, or still to be written
  dispatch_queue_t _queue;
  dispatch_io_handler_t _handler;
}
@end
@implementation __APXTransfer
@end

// A descriptor, for as long as something is asked of it or a channel has it. That is over before the last handler is called:
// the handler may close the descriptor, and its number is then soon another file's.
@interface __APXFile : NSObject {
 @package
  int _fd, _flags;
  NSUInteger _users;  // operations of dispatch_read and dispatch_write, and channels
  BOOL _regular;
  dispatch_queue_t _work;
  NSMutableArray<__APXTransfer *> *_transfers[2];  // to read, to write
  dispatch_source_t _wait[2];
}
@end

static NSMutableDictionary<NSNumber *, __APXFile *> *files;
static __APXFile *file_enter(int fd) {  // the caller is one user more
  @synchronized(__APXFile.class) {
    if (!files) files = [NSMutableDictionary dictionary];
    __APXFile *f = files[@(fd)];
    if (f) {
      f->_users++;
      return f;
    }
    f = [__APXFile new];
    struct stat s;
    f->_fd = fd;
    f->_users = 1;
    f->_flags = fcntl(fd, F_GETFL);
    f->_regular = !fstat(fd, &s) && (S_ISREG(s.st_mode) || S_ISDIR(s.st_mode));
    if (!f->_regular && f->_flags >= 0 && !(f->_flags & O_NONBLOCK)) fcntl(fd, F_SETFL, f->_flags | O_NONBLOCK);
    f->_work = dispatch_queue_create("com.apple.libdispatch-io.stream", NULL);
    for (int i = 0; i < 2; i++) f->_transfers[i] = [NSMutableArray array];
    files[@(fd)] = f;
    return f;
  }
}
static void file_leave(__APXFile *f) {
  @synchronized(__APXFile.class) {
    if (--f->_users) return;
    if (!f->_regular && f->_flags >= 0 && !(f->_flags & O_NONBLOCK)) fcntl(f->_fd, F_SETFL, f->_flags);
    [files removeObjectForKey:@(f->_fd)];
  }
}

@implementation __APXFile
- (void)start:(__APXTransfer *)t {
  dispatch_async(_work, ^{
    [self->_transfers[t->_writes] addObject:t];
    if (self->_transfers[t->_writes].count == 1) [self go:t->_writes];
  });
}
static void deliver(__APXTransfer *t, bool done, dispatch_data_t data, int error) {
  dispatch_io_handler_t handler = t->_handler;
  dispatch_async(t->_queue, ^{ handler(done, data, error); });
}
- (void)end:(__APXTransfer *)t error:(int)error {
  [_transfers[t->_writes] removeObjectAtIndex:0];
  if (!t->_channel) file_leave(self);
  if (t->_writes) deliver(t, true, t->_left ? t->_data : nil, error);
  else deliver(t, true, t->_data, error);
  if (t->_channel) dispatch_group_leave(t->_channel->_busy);
}
// As much as can be done now; a source says when there is more.
- (void)go:(BOOL)writes {
  while (_transfers[writes].count) {
    __APXTransfer *t = _transfers[writes][0];
    __APXChannel *c = t->_channel;
    if (c && atomic_load(&c->_stopped)) {
      [self end:t error:ECANCELED];
      continue;
    }
    if (!t->_left) {
      [self end:t error:0];
      continue;
    }
    ssize_t n;
    __attribute__((objc_precise_lifetime, unused)) dispatch_data_t map = nil;  // keeps the bytes for the call, and errno after it
    if (writes) {
      const void *bytes;
      size_t size;
      map = dispatch_data_create_map(t->_data, &bytes, &size);
      n = t->_offset < 0 ? write(_fd, bytes, size) : pwrite(_fd, bytes, size, t->_offset);
    } else {
      size_t most = MIN(t->_left, CHUNK), have = t->_data ? dispatch_data_get_size(t->_data) : 0;
      if (c) most = MIN(most, c->_high > have ? c->_high - have : 1);
      void *bytes = malloc(most);
      n = t->_offset < 0 ? read(_fd, bytes, most) : pread(_fd, bytes, most, t->_offset);
      if (n > 0) {
        dispatch_data_t got = dispatch_data_create(bytes, (size_t)n, NULL, DISPATCH_DATA_DESTRUCTOR_FREE);
        t->_data = t->_data ? dispatch_data_create_concat(t->_data, got) : got;
      } else {
        int error = errno;
        free(bytes);
        errno = error;
      }
    }
    if (n < 0 && errno == EINTR) continue;
    if (n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK)) {
      if (!writes && !c && t->_data) {  // dispatch_read hands out what there is
        [self end:t error:0];
        continue;
      }
      if (!writes && t->_data && dispatch_data_get_size(t->_data) >= c->_low) deliver(t, false, t->_data, 0), t->_data = nil;
      dispatch_source_t wait = dispatch_source_create(writes ? DISPATCH_SOURCE_TYPE_WRITE : DISPATCH_SOURCE_TYPE_READ, (uintptr_t)_fd, 0, _work);
      dispatch_source_set_event_handler(wait, ^{
        dispatch_source_cancel(self->_wait[writes]);
        self->_wait[writes] = nil;
        [self go:writes];
      });
      _wait[writes] = wait;
      dispatch_resume(wait);
      return;
    }
    if (n < 0) {
      [self end:t error:errno];
      continue;
    }
    if (!writes && !n) {  // the end of the file
      if (c && t->_data) deliver(t, false, t->_data, 0), t->_data = nil;
      if (!t->_data) t->_data = dispatch_data_empty;
      [self end:t error:0];
      continue;
    }
    if (t->_left != SIZE_MAX || writes) t->_left -= (size_t)n;
    if (t->_offset >= 0) t->_offset += n;
    if (writes) t->_data = dispatch_data_create_subrange(t->_data, (size_t)n, t->_left);
    else if (c && t->_left && dispatch_data_get_size(t->_data) >= c->_low) deliver(t, false, t->_data, 0), t->_data = nil;
  }
}
// The wait of the first operation ends, if there is one: its channel was stopped.
- (void)look {
  dispatch_async(_work, ^{
    for (int i = 0; i < 2; i++) {
      if (!self->_wait[i]) continue;
      dispatch_source_cancel(self->_wait[i]);
      self->_wait[i] = nil;
      [self go:i];
    }
  });
}
@end

static __APXTransfer *transfer(BOOL writes, off_t offset, size_t length, dispatch_data_t data, dispatch_queue_t queue, dispatch_io_handler_t handler) {
  __APXTransfer *t = [__APXTransfer new];
  t->_writes = writes, t->_offset = offset, t->_left = length, t->_data = data, t->_queue = queue, t->_handler = [handler copy];
  return t;
}
void dispatch_read(dispatch_fd_t fd, size_t length, dispatch_queue_t queue, void (^handler)(dispatch_data_t, int)) {
  [file_enter(fd) start:transfer(NO, -1, length, nil, queue, ^(bool done, dispatch_data_t data, int error) { handler(data ?: dispatch_data_empty, error); })];
}
void dispatch_write(dispatch_fd_t fd, dispatch_data_t data, dispatch_queue_t queue, void (^handler)(dispatch_data_t, int)) {
  [file_enter(fd) start:transfer(YES, -1, dispatch_data_get_size(data), data, queue, ^(bool done, dispatch_data_t left, int error) { handler(left, error); })];
}

@implementation __APXChannel
- (void)finish {
  if (_finished) return;
  _finished = YES;
  void (^cleanup)(int) = _cleanup;
  _cleanup = nil;
  if (_file) file_leave(_file);
  if (cleanup) dispatch_async(_queue, ^{ cleanup(0); });
}
- (void)dealloc { [self finish]; }  // its operations hold it, so all are over
@end

static __APXChannel *channel(dispatch_io_type_t type, __APXFile *file, dispatch_queue_t queue, void (^cleanup)(int)) {
  __APXChannel *c = [__APXChannel new];
  c->_type = type, c->_file = file, c->_queue = queue ?: dispatch_get_global_queue(0, 0), c->_cleanup = [cleanup copy], c->_high = SIZE_MAX;
  c->_busy = dispatch_group_create();
  c->_order = dispatch_queue_create("com.apple.libdispatch-io.channelq", NULL);
  return c;
}
// There is a channel all the same: the cleanup handler is called at once, and the handlers of its operations get the error too.
static dispatch_io_t failed(dispatch_io_type_t type, dispatch_queue_t queue, void (^cleanup)(int), int error) {
  __APXChannel *c = channel(type, nil, queue, nil);
  c->_error = error;
  if (cleanup) dispatch_async(c->_queue, ^{ cleanup(error); });
  return c;
}
dispatch_io_t dispatch_io_create(dispatch_io_type_t type, dispatch_fd_t fd, dispatch_queue_t queue, void (^cleanup)(int)) {
  if (type != DISPATCH_IO_STREAM && type != DISPATCH_IO_RANDOM) return nil;
  if (fcntl(fd, F_GETFL) < 0) return failed(type, queue, cleanup, errno);
  return channel(type, file_enter(fd), queue, cleanup);
}
dispatch_io_t dispatch_io_create_with_path(dispatch_io_type_t type, const char *path, int flags, mode_t mode, dispatch_queue_t queue, void (^cleanup)(int)) {
  if ((type != DISPATCH_IO_STREAM && type != DISPATCH_IO_RANDOM) || !path || path[0] != '/') return nil;
  int fd = open(path, flags | O_CLOEXEC, mode);
  if (fd < 0) return failed(type, queue, cleanup, errno);
  return dispatch_io_create(type, fd, queue, ^(int error) {
    close(fd);
    if (cleanup) cleanup(error);
  });
}
dispatch_io_t dispatch_io_create_with_io(dispatch_io_type_t type, dispatch_io_t io, dispatch_queue_t queue, void (^cleanup)(int)) {
  if (type != DISPATCH_IO_STREAM && type != DISPATCH_IO_RANDOM) return nil;
  __APXChannel *from = (__APXChannel *)io;
  if (from->_error || atomic_load(&from->_closed)) return failed(type, queue, cleanup, from->_error ?: ECANCELED);
  return channel(type, file_enter(from->_file->_fd), queue, ^(int error) {
    (void)io;  // which so keeps the descriptor open
    if (cleanup) cleanup(error);
  });
}
static void start(__APXChannel *c, __APXTransfer *t) {
  t->_channel = c;
  dispatch_async(c->_order, ^{
    if (c->_error || atomic_load(&c->_closed)) return deliver(t, true, t->_writes ? t->_data : nil, c->_error ?: ECANCELED);
    dispatch_group_enter(c->_busy);  // here: a barrier before it does not wait for it
    [c->_file start:t];
  });
}
void dispatch_io_read(dispatch_io_t io, off_t offset, size_t length, dispatch_queue_t queue, dispatch_io_handler_t handler) {
  __APXChannel *c = (__APXChannel *)io;
  start(c, transfer(NO, c->_type == DISPATCH_IO_RANDOM ? offset : -1, length, nil, queue, handler));
}
void dispatch_io_write(dispatch_io_t io, off_t offset, dispatch_data_t data, dispatch_queue_t queue, dispatch_io_handler_t handler) {
  __APXChannel *c = (__APXChannel *)io;
  start(c, transfer(YES, c->_type == DISPATCH_IO_RANDOM ? offset : -1, dispatch_data_get_size(data), data, queue, handler));
}
void dispatch_io_barrier(dispatch_io_t io, dispatch_block_t block) {
  __APXChannel *c = (__APXChannel *)io;
  dispatch_async(c->_order, ^{
    dispatch_group_wait(c->_busy, DISPATCH_TIME_FOREVER);
    block();
  });
}
void dispatch_io_close(dispatch_io_t io, dispatch_io_close_flags_t flags) {
  __APXChannel *c = (__APXChannel *)io;
  if (flags & DISPATCH_IO_STOP) {
    atomic_store(&c->_stopped, true);
    [c->_file look];
  }
  dispatch_async(c->_order, ^{
    if (!atomic_exchange(&c->_closed, true)) dispatch_group_notify(c->_busy, c->_order, ^{ [c finish]; });
  });
}
void dispatch_io_set_high_water(dispatch_io_t io, size_t n) {
  __APXChannel *c = (__APXChannel *)io;
  c->_high = MAX(n, 1), c->_low = MIN(c->_low, c->_high);
}
void dispatch_io_set_low_water(dispatch_io_t io, size_t n) {
  __APXChannel *c = (__APXChannel *)io;
  c->_low = n, c->_high = MAX(c->_high, n);
}
void dispatch_io_set_interval(dispatch_io_t io, uint64_t interval, dispatch_io_interval_flags_t flags) {}  // what comes is handed out at once
dispatch_fd_t dispatch_io_get_descriptor(dispatch_io_t io) {
  __APXChannel *c = (__APXChannel *)io;
  return atomic_load(&c->_closed) || atomic_load(&c->_stopped) || !c->_file ? -1 : c->_file->_fd;
}
