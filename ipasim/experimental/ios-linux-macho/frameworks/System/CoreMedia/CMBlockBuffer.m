// A block buffer: pieces of memory that follow each other, each with who owns it.
#include "Buffer_Private.h"

@interface ApxMemory : NSObject {
 @package
  char *_bytes;
  size_t _length;
  CFAllocatorRef _allocator;  // NULL: nobody's
  CMBlockBufferCustomBlockSource _source;
  BOOL _custom, _later;  // later: to be allocated when it is needed
}
@end
@implementation ApxMemory
- (void)dealloc {
  if (_bytes && _custom) { if (_source.FreeBlock) _source.FreeBlock(_source.refCon, _bytes, _length); }
  else if (_bytes && _allocator) CFAllocatorDeallocate(_allocator, _bytes);
  if (_allocator) CFRelease(_allocator);
}
- (BOOL)_apxFill {
  @synchronized (self) {
    if (_bytes || !_later) return _bytes != NULL;
    _bytes = _custom ? _source.AllocateBlock(_source.refCon, _length) : CFAllocatorAllocate(_allocator, (CFIndex)_length, 0);
    return _bytes != NULL;
  }
}
@end
@interface ApxPiece : NSObject {
 @package
  ApxMemory *_memory;
  size_t _from, _length;
}
@end
@implementation ApxPiece
@end
@interface ApxBlockBuffer : ApxMediaBuffer {
 @package
  NSMutableArray<ApxPiece *> *_pieces;
}
@end
@implementation ApxBlockBuffer
@end
static ApxBlockBuffer *bb(CMBlockBufferRef b) { return (__bridge ApxBlockBuffer *)b; }

CFTypeID CMBlockBufferGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxBlockBuffer.class; }
size_t CMBlockBufferGetDataLength(CMBlockBufferRef b) {
  size_t all = 0;
  if (b) for (ApxPiece *p in bb(b)->_pieces) all += p->_length;
  return all;
}
Boolean CMBlockBufferIsEmpty(CMBlockBufferRef b) { return !b || !bb(b)->_pieces.count; }
OSStatus CMBlockBufferCreateEmpty(CFAllocatorRef allocator, uint32_t capacity, CMBlockBufferFlags flags, CMBlockBufferRef *out) {
  if (!out) return kCMBlockBufferBadPointerParameterErr;
  ApxBlockBuffer *b = [ApxBlockBuffer new];
  b->_pieces = [NSMutableArray array];
  *out = (CMBlockBufferRef)CFBridgingRetain(b);
  return 0;
}
OSStatus CMBlockBufferAppendMemoryBlock(CMBlockBufferRef b, void *memory, size_t length, CFAllocatorRef allocator, const CMBlockBufferCustomBlockSource *source,
                                        size_t offset, size_t size, CMBlockBufferFlags flags) {
  if (!b) return kCMBlockBufferBadPointerParameterErr;
  if (!length || !size || size > length) return kCMBlockBufferBadLengthParameterErr;
  if (offset > length - size) return kCMBlockBufferBadOffsetParameterErr;
  if (source && (source->version || (!memory && !source->AllocateBlock))) return kCMBlockBufferBadCustomBlockSourceErr;
  ApxMemory *m = [ApxMemory new];
  m->_length = length;
  m->_bytes = memory;
  m->_later = !memory;
  if (source) {
    m->_custom = YES;
    m->_source = *source;
  } else if (allocator != kCFAllocatorNull) m->_allocator = CFRetain(allocator ?: CFAllocatorGetDefault());
  else if (!memory) return kCMBlockBufferBlockAllocationFailedErr;
  if (flags & kCMBlockBufferAssureMemoryNowFlag && ![m _apxFill]) return kCMBlockBufferBlockAllocationFailedErr;
  ApxPiece *p = [ApxPiece new];
  p->_memory = m;
  p->_from = offset;
  p->_length = size;
  [bb(b)->_pieces addObject:p];
  return 0;
}
OSStatus CMBlockBufferCreateWithMemoryBlock(CFAllocatorRef a, void *memory, size_t length, CFAllocatorRef allocator, const CMBlockBufferCustomBlockSource *source,
                                            size_t offset, size_t size, CMBlockBufferFlags flags, CMBlockBufferRef *out) {
  if (!out) return kCMBlockBufferBadPointerParameterErr;
  CMBlockBufferRef b = NULL;
  CMBlockBufferCreateEmpty(a, 1, flags, &b);
  OSStatus e = CMBlockBufferAppendMemoryBlock(b, memory, length, allocator, source, offset, size, flags);
  if (e) CFRelease(b);
  *out = e ? NULL : b;
  return e;
}
OSStatus CMBlockBufferAppendBufferReference(CMBlockBufferRef b, CMBlockBufferRef target, size_t offset, size_t size, CMBlockBufferFlags flags) {
  if (!b || !target) return kCMBlockBufferBadPointerParameterErr;
  size_t all = CMBlockBufferGetDataLength(target);
  if (!size && !offset) size = all;  // as documented: all of it
  if (offset > all) return kCMBlockBufferBadOffsetParameterErr;
  if (size > all - offset) return kCMBlockBufferBadLengthParameterErr;
  if (!size) return flags & kCMBlockBufferPermitEmptyReferenceFlag ? 0 : kCMBlockBufferEmptyBBufErr;
  for (ApxPiece *p in [bb(target)->_pieces copy]) {
    if (offset >= p->_length) { offset -= p->_length; continue; }
    ApxPiece *part = [ApxPiece new];
    part->_memory = p->_memory;
    part->_from = p->_from + offset;
    part->_length = MIN(size, p->_length - offset);
    [bb(b)->_pieces addObject:part];
    offset = 0;
    if (!(size -= part->_length)) break;
  }
  return 0;
}
OSStatus CMBlockBufferCreateWithBufferReference(CFAllocatorRef a, CMBlockBufferRef target, size_t offset, size_t size, CMBlockBufferFlags flags, CMBlockBufferRef *out) {
  if (!out) return kCMBlockBufferBadPointerParameterErr;
  CMBlockBufferRef b = NULL;
  CMBlockBufferCreateEmpty(a, 1, flags, &b);
  OSStatus e = CMBlockBufferAppendBufferReference(b, target, offset, size, flags);
  if (e) CFRelease(b);
  *out = e ? NULL : b;
  return e;
}
OSStatus CMBlockBufferAssureBlockMemory(CMBlockBufferRef b) {
  if (!b) return kCMBlockBufferBadPointerParameterErr;
  for (ApxPiece *p in bb(b)->_pieces) if (![p->_memory _apxFill]) return kCMBlockBufferBlockAllocationFailedErr;
  return 0;
}
// `each` gets every stretch of the range.
static OSStatus walk(CMBlockBufferRef b, size_t offset, size_t size, BOOL fill, void (^each)(char *bytes, size_t length)) {
  if (!b) return kCMBlockBufferBadPointerParameterErr;
  size_t all = CMBlockBufferGetDataLength(b);
  if (!all) return kCMBlockBufferEmptyBBufErr;
  if (offset > all) return kCMBlockBufferBadOffsetParameterErr;
  if (size > all - offset) return kCMBlockBufferBadLengthParameterErr;
  for (ApxPiece *p in bb(b)->_pieces) {
    if (!size) break;
    if (offset >= p->_length) { offset -= p->_length; continue; }
    if (fill ? ![p->_memory _apxFill] : !p->_memory->_bytes) return fill ? kCMBlockBufferBlockAllocationFailedErr : kCMBlockBufferUnallocatedBlockErr;
    size_t n = MIN(size, p->_length - offset);
    each(p->_memory->_bytes + p->_from + offset, n);
    size -= n;
    offset = 0;
  }
  return 0;
}
OSStatus CMBlockBufferCopyDataBytes(CMBlockBufferRef b, size_t offset, size_t size, void *to) {
  if (!to) return kCMBlockBufferBadPointerParameterErr;
  __block char *at = to;
  return walk(b, offset, size, NO, ^(char *bytes, size_t n) { memcpy(at, bytes, n); at += n; });
}
OSStatus CMBlockBufferReplaceDataBytes(const void *from, CMBlockBufferRef b, size_t offset, size_t size) {
  if (!from) return kCMBlockBufferBadPointerParameterErr;
  __block const char *at = from;
  return walk(b, offset, size, YES, ^(char *bytes, size_t n) { memcpy(bytes, at, n); at += n; });
}
OSStatus CMBlockBufferFillDataBytes(char fill, CMBlockBufferRef b, size_t offset, size_t size) {
  if (!size && b) size = CMBlockBufferGetDataLength(b) - offset;
  return walk(b, offset, size, YES, ^(char *bytes, size_t n) { memset(bytes, fill, n); });
}
OSStatus CMBlockBufferCreateContiguous(CFAllocatorRef a, CMBlockBufferRef source, CFAllocatorRef allocator, const CMBlockBufferCustomBlockSource *custom, size_t offset,
                                       size_t size, CMBlockBufferFlags flags, CMBlockBufferRef *out) {
  if (!out || !source) return kCMBlockBufferBadPointerParameterErr;
  size_t all = CMBlockBufferGetDataLength(source);
  if (!size && offset <= all) size = all - offset;
  if (!(flags & kCMBlockBufferAlwaysCopyDataFlag) && CMBlockBufferIsRangeContiguous(source, offset, size))
    return CMBlockBufferCreateWithBufferReference(a, source, offset, size, flags, out);
  CMBlockBufferRef b = NULL;
  OSStatus e = CMBlockBufferCreateWithMemoryBlock(a, NULL, size, allocator, custom, 0, size, flags | kCMBlockBufferAssureMemoryNowFlag, &b);
  char *to = NULL;
  if (!e) e = CMBlockBufferGetDataPointer(b, 0, NULL, NULL, &to);
  if (!e) e = CMBlockBufferCopyDataBytes(source, offset, size, to);
  if (e && b) CFRelease(b);
  *out = e ? NULL : b;
  return e;
}
OSStatus CMBlockBufferGetDataPointer(CMBlockBufferRef b, size_t offset, size_t *here, size_t *total, char **pointer) {
  size_t all = b ? CMBlockBufferGetDataLength(b) : 0;
  if (total) *total = all;
  if (b && all && offset >= all) return kCMBlockBufferBadOffsetParameterErr;
  __block size_t length = 0;
  __block char *at = NULL;
  OSStatus e = walk(b, offset, all - offset, YES, ^(char *bytes, size_t n) {
    if (at) return;
    at = bytes;
    length = n;
  });
  if (here) *here = length;
  if (pointer) *pointer = at;
  return e;
}
Boolean CMBlockBufferIsRangeContiguous(CMBlockBufferRef b, size_t offset, size_t size) {
  size_t all = b ? CMBlockBufferGetDataLength(b) : 0;
  if (!all || offset > all) return false;
  if (!size) size = all - offset;
  for (ApxPiece *p in bb(b)->_pieces) {
    if (offset >= p->_length) { offset -= p->_length; continue; }
    return size <= p->_length - offset;
  }
  return false;
}
