// IOSurface: a block of memory with a shape, that Core Video, Metal and Core Animation use without copying it. The app is the only process, so
// nothing is shared with others: ports and XPC objects of surfaces are not there.
#import "IOSurface_Private.h"
#include "CGPrivate.h"
#include <pthread.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <time.h>
#include "apx.h"

// GUESS: the text of the keys. Apps use the constants.
#define K(name) const CFStringRef kIOSurface##name = CFSTR("IOSurface" #name);
#define KO(name) K(name) const IOSurfacePropertyKey IOSurfacePropertyKey##name = @"IOSurface" #name;
KO(AllocSize) KO(Width) KO(Height) KO(BytesPerRow) KO(BytesPerElement) KO(ElementWidth) KO(ElementHeight) KO(Offset) KO(PixelFormat) KO(CacheMode) KO(Name)
KO(PixelSizeCastingAllowed) KO(PlaneInfo) KO(PlaneWidth) KO(PlaneHeight) KO(PlaneBytesPerRow) KO(PlaneOffset) KO(PlaneSize) KO(PlaneBase)
KO(PlaneBytesPerElement) KO(PlaneElementWidth) KO(PlaneElementHeight)
K(ColorSpace) K(ICCProfile) K(IsGlobal) K(Subsampling) K(ContentHeadroom) K(PlaneBitsPerElement) K(PlaneComponentBitDepths) K(PlaneComponentBitOffsets)
K(PlaneComponentNames) K(PlaneComponentTypes) K(PlaneComponentRanges)
const IOSurfacePropertyKey IOSurfacePropertyAllocSizeKey = @"IOSurfaceAllocSize";

enum { ROW = 64, PAGE = 16384, MOST = 4 };  // GUESS: rows and planes begin at multiples of 64 bytes, as Core Video's do here
#define UP(n, to) (((n) + (to) - 1) & ~(size_t)((to) - 1))
#define CANNOT_LOCK ((kern_return_t)0xe00002cc)  // kIOReturnCannotLock

typedef struct { size_t width, height, row, element, wide, high, offset, base, size; } Plane;
static pthread_mutex_t gLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t gIdle = PTHREAD_COND_INITIALIZER;
static NSMapTable<NSNumber *, IOSurface *> *gAll;
static IOSurfaceID gLast;

@implementation IOSurface {
  Plane _whole, _plane[MOST];
  size_t _planes, _size, _mapped;
  uint8_t *_memory;
  OSType _format;
  IOSurfaceID _number;
  uint32_t _seed, _state;
  int32_t _uses, _shown, _working;
  BOOL _casts;
  NSMutableDictionary *_values;
  cairo_surface_t *_picture, *_copy;  // over the memory; a copy when the format is not Cairo's
}
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder { apx_gap("IOSurface: archiving one, which is for another process"); }
- (instancetype)initWithCoder:(NSCoder *)coder { return nil; }
- (CFTypeID)_cfTypeID { return (CFTypeID)(__bridge void *)IOSurface.class; }
static BOOL number(NSDictionary *d, CFStringRef key, size_t *out) {  // NO: not a size
  id v = d[(__bridge NSString *)key];
  if (!v) return YES;
  if (![v isKindOfClass:NSNumber.class] || [v longLongValue] < 0 || [v longLongValue] > 1ll << 32) return NO;
  *out = [v unsignedLongLongValue];
  return YES;
}
static size_t row_of(const Plane *p) { return UP((p->width + p->wide - 1) / p->wide * p->element, ROW); }
static size_t rows_of(const Plane *p) { return (p->height + p->high - 1) / p->high; }
static BOOL bytes_of(const Plane *p, size_t *out) { return !__builtin_mul_overflow(p->row, rows_of(p), out) && *out <= 1ul << 32; }
- (instancetype)initWithProperties:(NSDictionary<IOSurfacePropertyKey, id> *)d {
  if (!(self = [super init])) return nil;
  Plane *w = &_whole;
  w->element = w->wide = w->high = 1;
  size_t format = 0, given = 0;
  if (!number(d, kIOSurfaceWidth, &w->width) || !number(d, kIOSurfaceHeight, &w->height) || !number(d, kIOSurfaceBytesPerElement, &w->element) ||
      !number(d, kIOSurfaceElementWidth, &w->wide) || !number(d, kIOSurfaceElementHeight, &w->high) || !number(d, kIOSurfaceBytesPerRow, &w->row) ||
      !number(d, kIOSurfaceOffset, &w->offset) || !number(d, kIOSurfacePixelFormat, &format) || !number(d, kIOSurfaceAllocSize, &given) || !w->wide || !w->high || w->element > 1 << 16) return nil;
  _format = (OSType)format;
  size_t least = (w->width + w->wide - 1) / w->wide * w->element, end = 0;
  NSArray *planes = d[IOSurfacePropertyKeyPlaneInfo];
  if (planes) {
    if (![planes isKindOfClass:NSArray.class] || !planes.count || planes.count > MOST || !w->width || !w->height) return nil;
    _planes = planes.count;
    end = w->offset;
    for (size_t i = 0; i < _planes; i++) {
      Plane *p = &_plane[i];
      NSDictionary *of = planes[i];
      p->element = p->wide = p->high = 1;
      p->offset = UP(end, ROW);
      if (![of isKindOfClass:NSDictionary.class] || !number(of, kIOSurfacePlaneWidth, &p->width) || !number(of, kIOSurfacePlaneHeight, &p->height) ||
          !number(of, kIOSurfacePlaneBytesPerElement, &p->element) || !number(of, kIOSurfacePlaneElementWidth, &p->wide) ||
          !number(of, kIOSurfacePlaneElementHeight, &p->high) || !number(of, kIOSurfacePlaneBytesPerRow, &p->row) || !p->wide || !p->high || p->element > 1 << 16) return nil;
      if (!p->row) p->row = row_of(p);
      if (p->row < (p->width + p->wide - 1) / p->wide * p->element) return nil;
      size_t all;
      if (!bytes_of(p, &all)) return nil;
      p->size = all;
      if (!number(of, kIOSurfacePlaneSize, &p->size) || !number(of, kIOSurfacePlaneOffset, &p->offset)) return nil;
      p->base = p->offset;
      if (!number(of, kIOSurfacePlaneBase, &p->base) || p->size < all) return nil;
      end = MAX(end, MAX(p->offset, p->base) + p->size);
    }
    if (!w->row) w->row = _plane[0].row;
  } else {
    if (!w->row) w->row = row_of(w);
    if (w->row < least) return nil;
    if (!bytes_of(w, &end)) return nil;
    end += w->offset;
  }
  _size = given ?: end;
  if (!_size || _size < end || _size > 1ul << 32) return nil;
  // Pages that nobody has written cost nothing. Some to spare, as the memory begins where a page of a device would.
  _mapped = UP(_size, PAGE) + PAGE;
  _memory = mmap(NULL, _mapped, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
  if (_memory == MAP_FAILED) { _memory = NULL; return nil; }
  _casts = [d[IOSurfacePropertyKeyPixelSizeCastingAllowed] boolValue];
  id name = d[IOSurfacePropertyKeyName];
  if (name) _values = [@{IOSurfacePropertyKeyName: name} mutableCopy];
  pthread_mutex_lock(&gLock);
  _number = ++gLast;
  if (!gAll) gAll = [NSMapTable strongToWeakObjectsMapTable];
  [gAll setObject:self forKey:@(_number)];
  pthread_mutex_unlock(&gLock);
  return self;
}
- (void)dealloc {
  if (_picture) { cairo_surface_finish(_picture); cairo_surface_destroy(_picture); }
  if (_copy) cairo_surface_destroy(_copy);
  if (_memory) munmap(_memory, _mapped);
}
static uint8_t *base(IOSurface *s) { return (uint8_t *)UP((uintptr_t)s->_memory, PAGE); }
static const Plane *plane(IOSurface *s, size_t i) {  // one without planes answers for itself. UNDOCUMENTED
  static const Plane none;
  return !s ? &none : i < s->_planes ? &s->_plane[i] : !i ? &s->_whole : &none;
}

// Until Metal is done with it. NO: that takes longer than anything should.
- (BOOL)_apxWait {
  if (!__atomic_load_n(&_working, __ATOMIC_ACQUIRE)) return YES;
  struct timespec end;
  clock_gettime(CLOCK_REALTIME, &end);
  end.tv_sec += 5;
  pthread_mutex_lock(&gLock);
  int e = 0;
  while (_working && !e) e = pthread_cond_timedwait(&gIdle, &gLock, &end);
  pthread_mutex_unlock(&gLock);
  return !e;
}
- (void)_apxWork:(int)by {
  pthread_mutex_lock(&gLock);
  _working += by;
  if (by < 0) _seed++;
  if (!_working) pthread_cond_broadcast(&gIdle);
  pthread_mutex_unlock(&gLock);
}
- (void)_apxShown:(int)by { __atomic_add_fetch(&_shown, by, __ATOMIC_SEQ_CST); }
- (kern_return_t)lockWithOptions:(IOSurfaceLockOptions)options seed:(uint32_t *)seed {
  if (options & kIOSurfaceLockAvoidSync && __atomic_load_n(&_working, __ATOMIC_ACQUIRE)) return CANNOT_LOCK;
  if (![self _apxWait]) return CANNOT_LOCK;
  if (seed) *seed = self.seed;
  return kIOSurfaceSuccess;
}
- (kern_return_t)unlockWithOptions:(IOSurfaceLockOptions)options seed:(uint32_t *)seed {
  uint32_t now = options & kIOSurfaceLockReadOnly ? self.seed : __atomic_add_fetch(&_seed, 1, __ATOMIC_SEQ_CST);
  if (seed) *seed = now;
  return kIOSurfaceSuccess;
}
- (NSInteger)allocationSize { return (NSInteger)_size; }
- (NSInteger)width { return (NSInteger)_whole.width; }
- (NSInteger)height { return (NSInteger)_whole.height; }
- (NSInteger)bytesPerRow { return (NSInteger)_whole.row; }
- (NSInteger)bytesPerElement { return (NSInteger)_whole.element; }
- (NSInteger)elementWidth { return (NSInteger)_whole.wide; }
- (NSInteger)elementHeight { return (NSInteger)_whole.high; }
- (void *)baseAddress { return base(self) + _whole.offset; }
- (OSType)pixelFormat { return _format; }
- (uint32_t)seed { return __atomic_load_n(&_seed, __ATOMIC_SEQ_CST); }
- (uint32_t)surfaceID { return _number; }
- (NSUInteger)planeCount { return _planes; }
- (NSInteger)widthOfPlaneAtIndex:(NSUInteger)i { return (NSInteger)plane(self, i)->width; }
- (NSInteger)heightOfPlaneAtIndex:(NSUInteger)i { return (NSInteger)plane(self, i)->height; }
- (NSInteger)bytesPerRowOfPlaneAtIndex:(NSUInteger)i { return (NSInteger)plane(self, i)->row; }
- (NSInteger)bytesPerElementOfPlaneAtIndex:(NSUInteger)i { return (NSInteger)plane(self, i)->element; }
- (NSInteger)elementWidthOfPlaneAtIndex:(NSUInteger)i { return (NSInteger)plane(self, i)->wide; }
- (NSInteger)elementHeightOfPlaneAtIndex:(NSUInteger)i { return (NSInteger)plane(self, i)->high; }
- (void *)baseAddressOfPlaneAtIndex:(NSUInteger)i {
  const Plane *p = plane(self, i);
  return !p->row ? NULL : base(self) + (_planes ? p->base : p->offset);
}
- (void)setAttachment:(id)value forKey:(NSString *)key {
  if (!value || !key) return;
  @synchronized (self) { if (!_values) _values = [NSMutableDictionary new]; _values[key] = value; }
}
- (id)attachmentForKey:(NSString *)key { @synchronized (self) { return key ? _values[key] : nil; } }
- (void)removeAttachmentForKey:(NSString *)key { @synchronized (self) { if (key) [_values removeObjectForKey:key]; } }
- (void)setAllAttachments:(NSDictionary<NSString *, id> *)d { @synchronized (self) { _values = [d mutableCopy]; } }
- (NSDictionary<NSString *, id> *)allAttachments { @synchronized (self) { return _values.count ? [_values copy] : nil; } }
- (void)removeAllAttachments { @synchronized (self) { _values = nil; } }
- (BOOL)isInUse { return __atomic_load_n(&_uses, __ATOMIC_SEQ_CST) > 0 || __atomic_load_n(&_shown, __ATOMIC_SEQ_CST) > 0; }
- (void)incrementUseCount { __atomic_add_fetch(&_uses, 1, __ATOMIC_SEQ_CST); }
- (void)decrementUseCount { __atomic_sub_fetch(&_uses, 1, __ATOMIC_SEQ_CST); }
- (int32_t)localUseCount { return __atomic_load_n(&_uses, __ATOMIC_SEQ_CST); }
- (BOOL)allowsPixelSizeCasting { return _casts; }
- (kern_return_t)setPurgeable:(IOSurfacePurgeabilityState)state oldState:(IOSurfacePurgeabilityState *)old {  // nothing is ever purged
  @synchronized (self) {
    if (old) *old = _state;
    if (state != kIOSurfacePurgeableKeepCurrent) _state = state;
  }
  return kIOSurfaceSuccess;
}
- (NSString *)description { return [NSString stringWithFormat:@"<IOSurface: %p> id = %u, %zu x %zu", self, _number, _whole.width, _whole.height]; }

static float half(uint16_t h) {
  union { uint32_t i; float f; } u = {.i = (uint32_t)(h & 0x7fff) << 13};
  u.f *= 0x1p112f;  // the exponent of a half is 112 less
  return h >> 15 ? -u.f : u.f;
}
static uint8_t byte(float v) { return (uint8_t)((v > 0 ? v < 1 ? v : 1 : 0) * 255 + .5f); }
// Main thread. The colour space that was attached is not looked at: numbers are taken as sRGB's.
- (cairo_surface_t *)_apxPicture {  // with its alpha, whether or not the layer is opaque: documented for the contents of a layer
  if (_planes || _whole.wide != 1 || _whole.high != 1 || _whole.width > 32767 || _whole.height > 32767 || !_whole.width || !_whole.height ||
      (_format != 'BGRA' && _format != 'RGBA' && _format != 'RGhA') || _whole.element != (_format == 'RGhA' ? 8u : 4u)) {
    char text[80];
    snprintf(text, sizeof text, "CALayer: an IOSurface of the pixel format 0x%08x as contents", (unsigned)_format);
    apx_gap(text);
    return NULL;
  }
  [self _apxWait];
  int w = (int)_whole.width, h = (int)_whole.height;
  int as = CAIRO_FORMAT_ARGB32;
  uint8_t *from = self.baseAddress;
  if (_format == 'BGRA' && !(_whole.row % 4)) {
    if (!_picture) _picture = cairo_image_surface_create_for_data(from, as, w, h, (int)_whole.row);
    if (cairo_surface_status(_picture)) return NULL;
    cairo_surface_mark_dirty(_picture);
    return _picture;
  }
  if (_copy) cairo_surface_destroy(_copy);
  _copy = cairo_image_surface_create(as, w, h);
  if (cairo_surface_status(_copy)) return NULL;
  uint8_t *to = cairo_image_surface_get_data(_copy);
  size_t row = (size_t)cairo_image_surface_get_stride(_copy);
  for (int y = 0; y < h; y++, from += _whole.row, to += row)
    for (int x = 0; x < w; x++) {
      const uint16_t *p = (const uint16_t *)(from + x * 8);
      for (int k = 0; k < 4; k++) to[x * 4 + k] = _format == 'RGhA' ? byte(half(p[k < 3 ? 2 - k : 3])) : from[x * 4 + (k < 3 ? 2 - k : 3)];
    }
  cairo_surface_mark_dirty(_copy);
  return _copy;
}
@end

// ---- The same in C ----
static IOSurface *io(IOSurfaceRef s) { return (__bridge IOSurface *)s; }
CFTypeID IOSurfaceGetTypeID(void) { return (CFTypeID)(__bridge void *)IOSurface.class; }
IOSurfaceRef IOSurfaceCreate(CFDictionaryRef d) { return (IOSurfaceRef)CFBridgingRetain([[IOSurface alloc] initWithProperties:(__bridge NSDictionary *)d]); }
IOSurfaceRef IOSurfaceLookup(IOSurfaceID number) {
  IOSurface *s;
  pthread_mutex_lock(&gLock);
  @autoreleasepool { s = [gAll objectForKey:@(number)]; }
  pthread_mutex_unlock(&gLock);
  return (IOSurfaceRef)CFBridgingRetain(s);
}
IOSurfaceID IOSurfaceGetID(IOSurfaceRef s) { return io(s).surfaceID; }
kern_return_t IOSurfaceLock(IOSurfaceRef s, IOSurfaceLockOptions o, uint32_t *seed) { return s ? [io(s) lockWithOptions:o seed:seed] : KERN_INVALID_ARGUMENT; }
kern_return_t IOSurfaceUnlock(IOSurfaceRef s, IOSurfaceLockOptions o, uint32_t *seed) { return s ? [io(s) unlockWithOptions:o seed:seed] : KERN_INVALID_ARGUMENT; }
size_t IOSurfaceGetAllocSize(IOSurfaceRef s) { return (size_t)io(s).allocationSize; }
size_t IOSurfaceGetWidth(IOSurfaceRef s) { return (size_t)io(s).width; }
size_t IOSurfaceGetHeight(IOSurfaceRef s) { return (size_t)io(s).height; }
size_t IOSurfaceGetBytesPerElement(IOSurfaceRef s) { return (size_t)io(s).bytesPerElement; }
size_t IOSurfaceGetBytesPerRow(IOSurfaceRef s) { return (size_t)io(s).bytesPerRow; }
void *IOSurfaceGetBaseAddress(IOSurfaceRef s) { return io(s).baseAddress; }
size_t IOSurfaceGetElementWidth(IOSurfaceRef s) { return (size_t)io(s).elementWidth; }
size_t IOSurfaceGetElementHeight(IOSurfaceRef s) { return (size_t)io(s).elementHeight; }
OSType IOSurfaceGetPixelFormat(IOSurfaceRef s) { return io(s).pixelFormat; }
uint32_t IOSurfaceGetSeed(IOSurfaceRef s) { return io(s).seed; }
size_t IOSurfaceGetPlaneCount(IOSurfaceRef s) { return io(s).planeCount; }
size_t IOSurfaceGetWidthOfPlane(IOSurfaceRef s, size_t i) { return plane(io(s), i)->width; }
size_t IOSurfaceGetHeightOfPlane(IOSurfaceRef s, size_t i) { return plane(io(s), i)->height; }
size_t IOSurfaceGetBytesPerElementOfPlane(IOSurfaceRef s, size_t i) { return plane(io(s), i)->element; }
size_t IOSurfaceGetBytesPerRowOfPlane(IOSurfaceRef s, size_t i) { return plane(io(s), i)->row; }
void *IOSurfaceGetBaseAddressOfPlane(IOSurfaceRef s, size_t i) { return [io(s) baseAddressOfPlaneAtIndex:i]; }
size_t IOSurfaceGetElementWidthOfPlane(IOSurfaceRef s, size_t i) { return plane(io(s), i)->wide; }
size_t IOSurfaceGetElementHeightOfPlane(IOSurfaceRef s, size_t i) { return plane(io(s), i)->high; }
void IOSurfaceSetValue(IOSurfaceRef s, CFStringRef key, CFTypeRef value) { [io(s) setAttachment:(__bridge id)value forKey:(__bridge NSString *)key]; }
CFTypeRef IOSurfaceCopyValue(IOSurfaceRef s, CFStringRef key) { return CFBridgingRetain([io(s) attachmentForKey:(__bridge NSString *)key]); }
void IOSurfaceRemoveValue(IOSurfaceRef s, CFStringRef key) { [io(s) removeAttachmentForKey:(__bridge NSString *)key]; }
void IOSurfaceSetValues(IOSurfaceRef s, CFDictionaryRef all) {
  for (NSString *key in (__bridge NSDictionary *)all) [io(s) setAttachment:((__bridge NSDictionary *)all)[key] forKey:key];
}
CFDictionaryRef IOSurfaceCopyAllValues(IOSurfaceRef s) { return CFBridgingRetain([io(s) allAttachments]); }
void IOSurfaceRemoveAllValues(IOSurfaceRef s) { [io(s) removeAllAttachments]; }
static BOOL is(CFStringRef key, CFStringRef a, CFStringRef b) { return key && (CFEqual(key, a) || CFEqual(key, b)); }
size_t IOSurfaceGetPropertyMaximum(CFStringRef key) {  // GUESS: the largest texture that Metal has here, and a row of its largest pixels
  if (is(key, kIOSurfaceWidth, kIOSurfacePlaneWidth) || is(key, kIOSurfaceHeight, kIOSurfacePlaneHeight)) return 16384;
  return is(key, kIOSurfaceBytesPerRow, kIOSurfacePlaneBytesPerRow) ? 16384 * 16 : 0;
}
size_t IOSurfaceGetPropertyAlignment(CFStringRef key) {
  return is(key, kIOSurfaceBytesPerRow, kIOSurfacePlaneBytesPerRow) || is(key, kIOSurfaceOffset, kIOSurfacePlaneOffset) || is(key, kIOSurfacePlaneBase, kIOSurfacePlaneBase) ? ROW : 1;
}
size_t IOSurfaceAlignProperty(CFStringRef key, size_t value) { return UP(value, IOSurfaceGetPropertyAlignment(key)); }
void IOSurfaceIncrementUseCount(IOSurfaceRef s) { [io(s) incrementUseCount]; }
void IOSurfaceDecrementUseCount(IOSurfaceRef s) { [io(s) decrementUseCount]; }
int32_t IOSurfaceGetUseCount(IOSurfaceRef s) { return io(s).localUseCount; }
Boolean IOSurfaceIsInUse(IOSurfaceRef s) { return io(s).isInUse; }
Boolean IOSurfaceAllowsPixelSizeCasting(IOSurfaceRef s) { return io(s).allowsPixelSizeCasting; }
kern_return_t IOSurfaceSetPurgeable(IOSurfaceRef s, uint32_t state, uint32_t *old) { return s ? [io(s) setPurgeable:state oldState:old] : KERN_INVALID_ARGUMENT; }
