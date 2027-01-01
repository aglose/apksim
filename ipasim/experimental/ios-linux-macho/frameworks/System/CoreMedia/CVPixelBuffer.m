// Core Video's pixel buffers: plain memory, or an IOSurface's when the attributes ask for one or it was made from one.
#include "Buffer_Private.h"
#import <IOSurface/IOSurface.h>
#include <stdlib.h>

#define S(name) const CFStringRef name = CFSTR(#name);
#define KEY(name, value) const CFStringRef name = CFSTR(value);
KEY(kCVPixelBufferPixelFormatTypeKey, "PixelFormatType") KEY(kCVPixelBufferWidthKey, "Width") KEY(kCVPixelBufferHeightKey, "Height")
// GUESS: the text of these keys and values. An app compares them by name, and nothing here writes them to a file.
KEY(kCVPixelBufferMemoryAllocatorKey, "MemoryAllocator") KEY(kCVPixelBufferExtendedPixelsLeftKey, "ExtendedPixelsLeft")
KEY(kCVPixelBufferExtendedPixelsTopKey, "ExtendedPixelsTop") KEY(kCVPixelBufferExtendedPixelsRightKey, "ExtendedPixelsRight")
KEY(kCVPixelBufferExtendedPixelsBottomKey, "ExtendedPixelsBottom") KEY(kCVPixelBufferBytesPerRowAlignmentKey, "BytesPerRowAlignment")
KEY(kCVPixelBufferPlaneAlignmentKey, "PlaneAlignment") KEY(kCVPixelBufferCGBitmapContextCompatibilityKey, "CGBitmapContextCompatibility")
KEY(kCVPixelBufferCGImageCompatibilityKey, "CGImageCompatibility") KEY(kCVPixelBufferOpenGLCompatibilityKey, "OpenGLCompatibility")
KEY(kCVPixelBufferOpenGLESCompatibilityKey, "OpenGLESCompatibility") KEY(kCVPixelBufferMetalCompatibilityKey, "MetalCompatibility")
KEY(kCVPixelBufferIOSurfacePropertiesKey, "IOSurfaceProperties") KEY(kCVPixelBufferIOSurfaceCoreAnimationCompatibilityKey, "IOSurfaceCoreAnimationCompatibility") KEY(kCVPixelBufferOpenGLESTextureCacheCompatibilityKey, "OpenGLESTextureCacheCompatibility")
KEY(kCVPixelBufferPoolMinimumBufferCountKey, "MinimumBufferCount") KEY(kCVPixelBufferPoolMaximumBufferAgeKey, "MaximumBufferAge")
KEY(kCVPixelBufferPoolAllocationThresholdKey, "BufferPoolAllocationThreshold")
S(kCVBufferPropagatedAttachmentsKey) S(kCVBufferNonPropagatedAttachmentsKey) S(kCVImageBufferCGColorSpaceKey) S(kCVImageBufferCleanApertureKey) S(kCVImageBufferCleanApertureWidthKey) S(kCVImageBufferCleanApertureHeightKey)
S(kCVImageBufferCleanApertureHorizontalOffsetKey) S(kCVImageBufferCleanApertureVerticalOffsetKey)
S(kCVImageBufferPixelAspectRatioKey) S(kCVImageBufferPixelAspectRatioHorizontalSpacingKey) S(kCVImageBufferPixelAspectRatioVerticalSpacingKey)
S(kCVImageBufferGammaLevelKey) S(kCVImageBufferICCProfileKey) S(kCVImageBufferYCbCrMatrixKey) S(kCVImageBufferYCbCrMatrix_ITU_R_709_2)
S(kCVImageBufferYCbCrMatrix_ITU_R_601_4) S(kCVImageBufferYCbCrMatrix_SMPTE_240M_1995) S(kCVImageBufferYCbCrMatrix_ITU_R_2020)
S(kCVImageBufferColorPrimariesKey) S(kCVImageBufferColorPrimaries_ITU_R_709_2) S(kCVImageBufferColorPrimaries_EBU_3213)
S(kCVImageBufferColorPrimaries_SMPTE_C) S(kCVImageBufferColorPrimaries_ITU_R_2020) S(kCVImageBufferColorPrimaries_P3_D65)
S(kCVImageBufferTransferFunctionKey) S(kCVImageBufferTransferFunction_ITU_R_709_2) S(kCVImageBufferTransferFunction_SMPTE_240M_1995)
S(kCVImageBufferTransferFunction_UseGamma) S(kCVImageBufferTransferFunction_ITU_R_2020) S(kCVImageBufferTransferFunction_sRGB)
S(kCVImageBufferTransferFunction_ITU_R_2100_HLG) S(kCVImageBufferTransferFunction_SMPTE_ST_2084_PQ) S(kCVImageBufferTransferFunction_SMPTE_ST_428_1)
S(kCVImageBufferTransferFunction_Linear) S(kCVImageBufferChromaLocationTopFieldKey) S(kCVImageBufferChromaLocationBottomFieldKey)
S(kCVImageBufferChromaLocation_Left) S(kCVImageBufferChromaLocation_Center) S(kCVImageBufferChromaLocation_TopLeft) S(kCVImageBufferChromaLocation_Top)
S(kCVImageBufferChromaLocation_BottomLeft) S(kCVImageBufferChromaLocation_Bottom) S(kCVImageBufferChromaLocation_DV420)

@implementation ApxMediaBuffer
- (CFTypeID)_cfTypeID { return (CFTypeID)(__bridge void *)self.class; }
@end

@interface ApxPixelBuffer : ApxMediaBuffer {
 @package
  size_t _width, _height, _planes, _size, _wide[4], _high[4], _row[4];
  uint8_t *_memory, *_at[4];
  void *_info;  // the record that says where the planes are
  IOSurface *_surface;  // whose memory it is, or nil
  OSType _format;
  CVPixelBufferReleaseBytesCallback _free;
  CVPixelBufferReleasePlanarBytesCallback _freePlanes;
  void *_context;
}
@end
@implementation ApxPixelBuffer
- (void)dealloc {
  if (_free) _free(_context, _at[0]);
  if (_freePlanes) _freePlanes(_context, _memory, _size, _planes, (const void **)_at);
  if (!_free && !_freePlanes && !_surface) free(_info);
}
@end
@interface ApxPixelBufferPool : NSObject {
 @package
  NSDictionary *_pool, *_buffer;
}
@end
@implementation ApxPixelBufferPool
- (CFTypeID)_cfTypeID { return (CFTypeID)(__bridge void *)self.class; }
@end
static ApxPixelBuffer *px(CVBufferRef b) { return (__bridge ApxPixelBuffer *)b; }

// ---- Attachments ----
static NSMutableDictionary *dict(ApxMediaBuffer *b, uint32_t mode) {
  mode = mode == kCVAttachmentMode_ShouldPropagate;
  return b->_attached[mode] ?: (b->_attached[mode] = [NSMutableDictionary dictionary]);
}
void CMSetAttachment(CMAttachmentBearerRef target, CFStringRef key, CFTypeRef value, CMAttachmentMode mode) {
  if (!target || !key) return;
  ApxMediaBuffer *b = ns(target);
  @synchronized (b) {
    [b->_attached[!mode] removeObjectForKey:ns(key)];
    dict(b, mode)[ns(key)] = ns(value);
  }
}
CFTypeRef CMGetAttachment(CMAttachmentBearerRef target, CFStringRef key, CMAttachmentMode *mode) {
  if (!target || !key) return NULL;
  ApxMediaBuffer *b = ns(target);
  @synchronized (b) {
    for (uint32_t m = 0; m < 2; m++) {
      id value = b->_attached[m][ns(key)];
      if (!value) continue;
      if (mode) *mode = m;
      return (__bridge CFTypeRef)value;
    }
  }
  return NULL;
}
void CMRemoveAttachment(CMAttachmentBearerRef target, CFStringRef key) {
  ApxMediaBuffer *b = ns(target);
  @synchronized (b) { for (int m = 0; m < 2; m++) [b->_attached[m] removeObjectForKey:ns(key)]; }
}
void CMRemoveAllAttachments(CMAttachmentBearerRef target) {
  ApxMediaBuffer *b = ns(target);
  @synchronized (b) { b->_attached[0] = b->_attached[1] = nil; }
}
CFDictionaryRef CMCopyDictionaryOfAttachments(CFAllocatorRef allocator, CMAttachmentBearerRef target, CMAttachmentMode mode) {
  ApxMediaBuffer *b = ns(target);
  @synchronized (b) {
    NSDictionary *d = b->_attached[mode == kCMAttachmentMode_ShouldPropagate];
    return d.count ? CFBridgingRetain([d copy]) : NULL;
  }
}
void CMSetAttachments(CMAttachmentBearerRef target, CFDictionaryRef all, CMAttachmentMode mode) {
  for (id key in (__bridge NSDictionary *)all) CMSetAttachment(target, (__bridge CFStringRef)key, (__bridge CFTypeRef)((__bridge NSDictionary *)all)[key], mode);
}
void CMPropagateAttachments(CMAttachmentBearerRef source, CMAttachmentBearerRef destination) {
  CFDictionaryRef all = CMCopyDictionaryOfAttachments(NULL, source, kCMAttachmentMode_ShouldPropagate);
  if (!all) return;
  CMSetAttachments(destination, all, kCMAttachmentMode_ShouldPropagate);
  CFRelease(all);
}
CVBufferRef CVBufferRetain(CVBufferRef b) { return b ? (CVBufferRef)CFRetain(b) : NULL; }
void CVBufferRelease(CVBufferRef b) { if (b) CFRelease(b); }
void CVBufferSetAttachment(CVBufferRef b, CFStringRef key, CFTypeRef value, CVAttachmentMode mode) { CMSetAttachment(b, key, value, mode); }
CFTypeRef CVBufferGetAttachment(CVBufferRef b, CFStringRef key, CVAttachmentMode *mode) { return CMGetAttachment(b, key, mode); }
CFTypeRef CVBufferCopyAttachment(CVBufferRef b, CFStringRef key, CVAttachmentMode *mode) {
  CFTypeRef value = CMGetAttachment(b, key, mode);
  return value ? CFRetain(value) : NULL;
}
Boolean CVBufferHasAttachment(CVBufferRef b, CFStringRef key) { return CMGetAttachment(b, key, NULL) != NULL; }
void CVBufferRemoveAttachment(CVBufferRef b, CFStringRef key) { CMRemoveAttachment(b, key); }
void CVBufferRemoveAllAttachments(CVBufferRef b) { CMRemoveAllAttachments(b); }
CFDictionaryRef CVBufferGetAttachments(CVBufferRef b, CVAttachmentMode mode) {
  ApxPixelBuffer *p = px(b);
  @synchronized (p) { return p ? (__bridge CFDictionaryRef)dict(p, mode) : NULL; }
}
CFDictionaryRef CVBufferCopyAttachments(CVBufferRef b, CVAttachmentMode mode) { return CMCopyDictionaryOfAttachments(NULL, b, mode); }
void CVBufferSetAttachments(CVBufferRef b, CFDictionaryRef all, CVAttachmentMode mode) { CMSetAttachments(b, all, mode); }
void CVBufferPropagateAttachments(CVBufferRef from, CVBufferRef to) { CMPropagateAttachments(from, to); }

// ---- Pixels ----
static int bytes_of(OSType f) {  // of a pixel; 0: none that is known, or in planes
  switch (f) {
    case kCVPixelFormatType_32ARGB: case kCVPixelFormatType_32BGRA: case kCVPixelFormatType_32ABGR: case kCVPixelFormatType_32RGBA:
    case kCVPixelFormatType_OneComponent32Float: return 4;
    case kCVPixelFormatType_24RGB: case kCVPixelFormatType_24BGR: return 3;
    case kCVPixelFormatType_422YpCbCr8: case kCVPixelFormatType_422YpCbCr8_yuvs: case kCVPixelFormatType_16LE565:
    case kCVPixelFormatType_TwoComponent8: case kCVPixelFormatType_OneComponent16Half: return 2;
    case kCVPixelFormatType_OneComponent8: return 1;
    case kCVPixelFormatType_64RGBAHalf: return 8;
  }
  return 0;
}
static int planes_of(OSType f, int *bytes) {
  *bytes = f == kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange || f == kCVPixelFormatType_420YpCbCr10BiPlanarFullRange ? 2 : 1;
  if (f == kCVPixelFormatType_420YpCbCr8Planar || f == kCVPixelFormatType_420YpCbCr8PlanarFullRange) return 3;
  return f == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange || f == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange || *bytes == 2 ? 2 : 0;
}
static CVReturn no_format(OSType f) {
  apx_gap([NSString stringWithFormat:@"Core Video: pixel format 0x%08x", (unsigned)f].UTF8String);
  return kCVReturnInvalidPixelFormat;
}
CFTypeID CVPixelBufferGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxPixelBuffer.class; }
CFTypeID CVPixelBufferPoolGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxPixelBufferPool.class; }
CVPixelBufferRef CVPixelBufferRetain(CVPixelBufferRef b) { return CVBufferRetain(b); }
void CVPixelBufferRelease(CVPixelBufferRef b) { CVBufferRelease(b); }

CVReturn CVPixelBufferCreate(CFAllocatorRef allocator, size_t width, size_t height, OSType format, CFDictionaryRef attributes, CVPixelBufferRef *out) {
  if (!out) return kCVReturnInvalidArgument;
  *out = NULL;
  if (!width || !height || width > 1 << 16 || height > 1 << 16) return kCVReturnInvalidSize;
  NSDictionary *a = (__bridge NSDictionary *)attributes;
  size_t align = [a[ns(kCVPixelBufferBytesPerRowAlignmentKey)] unsignedIntegerValue];
  if (!align) align = 64;  // GUESS: that of a device
  if (align & (align - 1)) return kCVReturnInvalidPixelBufferAttributes;
#define UP(n) (((n) + align - 1) & ~(align - 1))
  ApxPixelBuffer *b = [ApxPixelBuffer new];
  b->_width = width;
  b->_height = height;
  b->_format = format;
  int each, count = planes_of(format, &each), size = bytes_of(format);
  size_t head = 0;
  if (count) {
    head = UP(sizeof(CVPlanarPixelBufferInfo_YCbCrPlanar));
    b->_planes = (size_t)count;
    for (int i = 0; i < count; i++) {
      b->_wide[i] = i ? (width + 1) / 2 : width;
      b->_high[i] = i ? (height + 1) / 2 : height;
      b->_row[i] = UP(b->_wide[i] * (size_t)each * (i && count == 2 ? 2 : 1));
      b->_size += b->_row[i] * b->_high[i];
    }
  } else if (size) {
    b->_wide[0] = width;
    b->_high[0] = height;
    b->_row[0] = UP(width * (size_t)size);
    b->_size = b->_row[0] * height;
  } else return no_format(format);
  void *memory;
  NSDictionary *wanted = a[ns(kCVPixelBufferIOSurfacePropertiesKey)];
  if (wanted) {
    NSMutableDictionary *d = [wanted isKindOfClass:NSDictionary.class] ? [wanted mutableCopy] : [NSMutableDictionary new];
    d[ns(kIOSurfaceWidth)] = @(width), d[ns(kIOSurfaceHeight)] = @(height), d[ns(kIOSurfacePixelFormat)] = @(format);
    d[ns(kIOSurfaceBytesPerElement)] = @(count ? 1 : size), d[ns(kIOSurfaceBytesPerRow)] = @(b->_row[0]), d[ns(kIOSurfaceAllocSize)] = @(head + b->_size);
    NSMutableArray *planes = [NSMutableArray new];
    size_t from = head;
    for (int i = 0; i < count; from += b->_row[i] * b->_high[i], i++)
      [planes addObject:@{ns(kIOSurfacePlaneWidth): @(b->_wide[i]), ns(kIOSurfacePlaneHeight): @(b->_high[i]), ns(kIOSurfacePlaneBytesPerRow): @(b->_row[i]),
                          ns(kIOSurfacePlaneBytesPerElement): @(each * (i && count == 2 ? 2 : 1)), ns(kIOSurfacePlaneOffset): @(from)}];
    if (count) d[ns(kIOSurfacePlaneInfo)] = planes;
    b->_surface = [[IOSurface alloc] initWithProperties:d];
    if (!b->_surface) return kCVReturnAllocationFailed;
    memory = b->_surface.baseAddress;
  } else {
    if (posix_memalign(&memory, align < 64 ? 64 : align, head + b->_size)) return kCVReturnAllocationFailed;
    memset(memory, 0, head + b->_size);
  }
  b->_info = memory;
  uint8_t *at = b->_memory = (uint8_t *)memory + head;
  CVPlanarComponentInfo *parts = memory;
  for (size_t i = 0; i < (b->_planes ?: 1); at += b->_row[i] * b->_high[i], i++) {
    b->_at[i] = at;
    if (b->_planes) parts[i] = (CVPlanarComponentInfo){(int32_t)CFSwapInt32HostToBig((uint32_t)(at - (uint8_t *)memory)), CFSwapInt32HostToBig((uint32_t)b->_row[i])};
  }
  *out = (CVPixelBufferRef)CFBridgingRetain(b);
  return kCVReturnSuccess;
}
CVReturn CVPixelBufferCreateWithIOSurface(CFAllocatorRef allocator, IOSurfaceRef surface, CFDictionaryRef attributes, CVPixelBufferRef *out) {
  if (!out || !surface) return kCVReturnInvalidArgument;
  *out = NULL;
  IOSurface *s = (__bridge IOSurface *)surface;
  if (!s.width || !s.height) return kCVReturnInvalidSize;
  ApxPixelBuffer *b = [ApxPixelBuffer new];
  b->_surface = s;
  b->_width = (size_t)s.width, b->_height = (size_t)s.height;
  b->_format = s.pixelFormat;
  b->_planes = s.planeCount;
  b->_size = (size_t)s.allocationSize;
  b->_memory = b->_info = s.baseAddress;
  for (size_t i = 0; i < (b->_planes ?: 1); i++) {
    b->_at[i] = [s baseAddressOfPlaneAtIndex:i];
    b->_wide[i] = (size_t)[s widthOfPlaneAtIndex:i], b->_high[i] = (size_t)[s heightOfPlaneAtIndex:i], b->_row[i] = (size_t)[s bytesPerRowOfPlaneAtIndex:i];
  }
  *out = (CVPixelBufferRef)CFBridgingRetain(b);
  return kCVReturnSuccess;
}
IOSurfaceRef CVPixelBufferGetIOSurface(CVPixelBufferRef b) { return b ? (__bridge IOSurfaceRef)px(b)->_surface : NULL; }
CVReturn CVPixelBufferCreateWithBytes(CFAllocatorRef allocator, size_t width, size_t height, OSType format, void *base, size_t row, CVPixelBufferReleaseBytesCallback done,
                                      void *context, CFDictionaryRef attributes, CVPixelBufferRef *out) {
  if (!out || !base) return kCVReturnInvalidArgument;
  *out = NULL;
  if (!width || !height) return kCVReturnInvalidSize;
  int size = bytes_of(format);
  if (!size) return no_format(format);
  if (row < width * (size_t)size) return kCVReturnInvalidArgument;
  ApxPixelBuffer *b = [ApxPixelBuffer new];
  b->_width = b->_wide[0] = width;
  b->_height = b->_high[0] = height;
  b->_format = format;
  b->_row[0] = row;
  b->_size = row * height;
  b->_memory = b->_at[0] = base;
  b->_free = done;
  b->_context = context;
  *out = (CVPixelBufferRef)CFBridgingRetain(b);
  return kCVReturnSuccess;
}
CVReturn CVPixelBufferCreateWithPlanarBytes(CFAllocatorRef allocator, size_t width, size_t height, OSType format, void *data, size_t size, size_t planes, void *at[],
                                            size_t wide[], size_t high[], size_t row[], CVPixelBufferReleasePlanarBytesCallback done, void *context,
                                            CFDictionaryRef attributes, CVPixelBufferRef *out) {
  if (!out || !at || !wide || !high || !row || !planes || planes > 4) return kCVReturnInvalidArgument;
  *out = NULL;
  ApxPixelBuffer *b = [ApxPixelBuffer new];
  b->_width = width;
  b->_height = height;
  b->_format = format;
  b->_planes = planes;
  b->_size = size;
  b->_memory = data;
  for (size_t i = 0; i < planes; i++) {
    b->_at[i] = at[i];
    b->_wide[i] = wide[i];
    b->_high[i] = high[i];
    b->_row[i] = row[i];
  }
  b->_freePlanes = done;
  b->_context = context;
  *out = (CVPixelBufferRef)CFBridgingRetain(b);
  return kCVReturnSuccess;
}
CVReturn CVPixelBufferLockBaseAddress(CVPixelBufferRef b, CVPixelBufferLockFlags flags) {
  if (!b) return kCVReturnInvalidArgument;
  IOSurface *s = px(b)->_surface;
  return s && [s lockWithOptions:flags & kCVPixelBufferLock_ReadOnly ? kIOSurfaceLockReadOnly : 0 seed:NULL] ? kCVReturnError : kCVReturnSuccess;
}
CVReturn CVPixelBufferUnlockBaseAddress(CVPixelBufferRef b, CVPixelBufferLockFlags flags) {
  if (!b) return kCVReturnInvalidArgument;
  [px(b)->_surface unlockWithOptions:flags & kCVPixelBufferLock_ReadOnly ? kIOSurfaceLockReadOnly : 0 seed:NULL];
  return kCVReturnSuccess;
}
size_t CVPixelBufferGetWidth(CVPixelBufferRef b) { return b ? px(b)->_width : 0; }
size_t CVPixelBufferGetHeight(CVPixelBufferRef b) { return b ? px(b)->_height : 0; }
OSType CVPixelBufferGetPixelFormatType(CVPixelBufferRef b) { return b ? px(b)->_format : 0; }
void *CVPixelBufferGetBaseAddress(CVPixelBufferRef b) {
  if (!b) return NULL;
  return px(b)->_planes ? px(b)->_info : px(b)->_at[0];
}
size_t CVPixelBufferGetBytesPerRow(CVPixelBufferRef b) { return b ? px(b)->_row[0] : 0; }
size_t CVPixelBufferGetDataSize(CVPixelBufferRef b) { return b ? px(b)->_size : 0; }
Boolean CVPixelBufferIsPlanar(CVPixelBufferRef b) { return b && px(b)->_planes; }
size_t CVPixelBufferGetPlaneCount(CVPixelBufferRef b) { return b ? px(b)->_planes : 0; }
#define PLANE(b, i) ((b) && (i) < (px(b)->_planes ?: 1))
size_t CVPixelBufferGetWidthOfPlane(CVPixelBufferRef b, size_t i) { return PLANE(b, i) ? px(b)->_wide[i] : 0; }
size_t CVPixelBufferGetHeightOfPlane(CVPixelBufferRef b, size_t i) { return PLANE(b, i) ? px(b)->_high[i] : 0; }
void *CVPixelBufferGetBaseAddressOfPlane(CVPixelBufferRef b, size_t i) { return PLANE(b, i) ? px(b)->_at[i] : NULL; }
size_t CVPixelBufferGetBytesPerRowOfPlane(CVPixelBufferRef b, size_t i) { return PLANE(b, i) ? px(b)->_row[i] : 0; }
void CVPixelBufferGetExtendedPixels(CVPixelBufferRef b, size_t *left, size_t *right, size_t *top, size_t *bottom) {
  if (left) *left = 0;
  if (right) *right = 0;
  if (top) *top = 0;
  if (bottom) *bottom = 0;
}
CVReturn CVPixelBufferFillExtendedPixels(CVPixelBufferRef b) { return b ? kCVReturnSuccess : kCVReturnInvalidArgument; }
CGSize CVImageBufferGetEncodedSize(CVImageBufferRef b) { return CGSizeMake(CVPixelBufferGetWidth(b), CVPixelBufferGetHeight(b)); }
CGSize CVImageBufferGetDisplaySize(CVImageBufferRef b) { return CVImageBufferGetEncodedSize(b); }
CGRect CVImageBufferGetCleanRect(CVImageBufferRef b) { return (CGRect){CGPointZero, CVImageBufferGetEncodedSize(b)}; }
Boolean CVImageBufferIsFlipped(CVImageBufferRef b) { return true; }

// ---- Pools: they make a buffer each time ----
CVPixelBufferPoolRef CVPixelBufferPoolRetain(CVPixelBufferPoolRef p) { return p ? (CVPixelBufferPoolRef)CFRetain(p) : NULL; }
void CVPixelBufferPoolRelease(CVPixelBufferPoolRef p) { if (p) CFRelease(p); }
CVReturn CVPixelBufferPoolCreate(CFAllocatorRef allocator, CFDictionaryRef pool, CFDictionaryRef buffer, CVPixelBufferPoolRef *out) {
  if (!out) return kCVReturnInvalidArgument;
  NSDictionary *b = (__bridge NSDictionary *)buffer;
  *out = NULL;
  if (![b[ns(kCVPixelBufferWidthKey)] integerValue] || ![b[ns(kCVPixelBufferHeightKey)] integerValue] || !b[ns(kCVPixelBufferPixelFormatTypeKey)])
    return kCVReturnInvalidPixelBufferAttributes;
  ApxPixelBufferPool *p = [ApxPixelBufferPool new];
  p->_pool = [(__bridge NSDictionary *)pool copy];
  p->_buffer = [b copy];
  *out = (CVPixelBufferPoolRef)CFBridgingRetain(p);
  return kCVReturnSuccess;
}
CFDictionaryRef CVPixelBufferPoolGetAttributes(CVPixelBufferPoolRef p) { return p ? (__bridge CFDictionaryRef)((__bridge ApxPixelBufferPool *)p)->_pool : NULL; }
CFDictionaryRef CVPixelBufferPoolGetPixelBufferAttributes(CVPixelBufferPoolRef p) { return p ? (__bridge CFDictionaryRef)((__bridge ApxPixelBufferPool *)p)->_buffer : NULL; }
CVReturn CVPixelBufferPoolCreatePixelBuffer(CFAllocatorRef allocator, CVPixelBufferPoolRef p, CVPixelBufferRef *out) {
  if (!p) return kCVReturnInvalidArgument;
  NSDictionary *b = ((__bridge ApxPixelBufferPool *)p)->_buffer;
  id format = b[ns(kCVPixelBufferPixelFormatTypeKey)];
  if ([format isKindOfClass:NSArray.class]) format = [format firstObject];
  return CVPixelBufferCreate(allocator, [b[ns(kCVPixelBufferWidthKey)] unsignedIntegerValue], [b[ns(kCVPixelBufferHeightKey)] unsignedIntegerValue],
                             [format unsignedIntValue], (__bridge CFDictionaryRef)b, out);
}
