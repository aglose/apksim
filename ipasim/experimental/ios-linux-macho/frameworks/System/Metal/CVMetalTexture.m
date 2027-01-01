// Pixel buffers as textures: the same memory, so nothing is copied and there is nothing to keep in a cache.
#import "Metal_Private.h"
#import "Buffer_Private.h"
#import <CoreVideo/CoreVideo.h>

const CFStringRef kCVMetalTextureCacheMaximumTextureAgeKey = CFSTR("MaximumTextureAge"), kCVMetalTextureUsage = CFSTR("MetalTextureUsage"), kCVMetalTextureStorageMode = CFSTR("MetalTextureStorageMode");
@interface ApxTextureCache : NSObject { @package NSDictionary *_attributes; }
@end
@implementation ApxTextureCache
- (CFTypeID)_cfTypeID { return (CFTypeID)(__bridge void *)self.class; }
@end
@interface ApxImageTexture : ApxMediaBuffer { @package id<MTLTexture> _texture; }
@end
@implementation ApxImageTexture
@end
CFTypeID CVMetalTextureGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxImageTexture.class; }
CFTypeID CVMetalTextureCacheGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxTextureCache.class; }
CVReturn CVMetalTextureCacheCreate(CFAllocatorRef allocator, CFDictionaryRef attributes, id<MTLDevice> device, CFDictionaryRef textures, CVMetalTextureCacheRef *out) {
  if (!device || !out) return kCVReturnInvalidArgument;
  ApxTextureCache *c = [ApxTextureCache new];
  c->_attributes = [(__bridge NSDictionary *)textures copy];
  *out = (CVMetalTextureCacheRef)CFBridgingRetain(c);
  return kCVReturnSuccess;
}
CVReturn CVMetalTextureCacheCreateTextureFromImage(CFAllocatorRef allocator, CVMetalTextureCacheRef cache, CVImageBufferRef image, CFDictionaryRef attributes, MTLPixelFormat format, size_t width, size_t height,
                                                   size_t plane, CVMetalTextureRef *out) {
  if (!cache || !image || !out) return kCVReturnInvalidArgument;
  *out = NULL;
  BOOL planar = CVPixelBufferIsPlanar(image);
  const GxFormat *f = apxg_format((int)format);
  if (planar ? plane >= CVPixelBufferGetPlaneCount(image) : plane != 0) return kCVReturnInvalidArgument;
  size_t row = planar ? CVPixelBufferGetBytesPerRowOfPlane(image, plane) : CVPixelBufferGetBytesPerRow(image), high = planar ? CVPixelBufferGetHeightOfPlane(image, plane) : CVPixelBufferGetHeight(image);
  uint8_t *at = planar ? CVPixelBufferGetBaseAddressOfPlane(image, plane) : CVPixelBufferGetBaseAddress(image);
  if (!f || f->block_w > 1 || !width || !height || height > high || width * f->bytes > row) return kCVReturnPixelBufferNotMetalCompatible;
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:width height:height mipmapped:NO];
  NSNumber *usage = ((__bridge NSDictionary *)attributes)[(__bridge NSString *)kCVMetalTextureUsage] ?: ((__bridge ApxTextureCache *)cache)->_attributes[(__bridge NSString *)kCVMetalTextureUsage];
  if (usage) d.usage = usage.unsignedIntegerValue;
  ApxImageTexture *t = [ApxImageTexture new];
  t->_texture = [[ApxTexture alloc] initWithDescriptor:d bytes:at row:row keeping:(__bridge id)image];
  ApxTexture *over = (ApxTexture *)t->_texture;
  over->_surface = (__bridge IOSurface *)CVPixelBufferGetIOSurface(image), over->_plane = over->_surface ? plane : 0;
  *out = (CVMetalTextureRef)CFBridgingRetain(t);
  return kCVReturnSuccess;
}
void CVMetalTextureCacheFlush(CVMetalTextureCacheRef cache, CVOptionFlags options) {}
id<MTLTexture> CVMetalTextureGetTexture(CVMetalTextureRef image) { return image ? ((__bridge ApxImageTexture *)image)->_texture : nil; }
Boolean CVMetalTextureIsFlipped(CVMetalTextureRef image) { return true; }  // the first row is the top one
void CVMetalTextureGetCleanTexCoords(CVMetalTextureRef image, float ll[2], float lr[2], float ur[2], float ul[2]) {
  ll[0] = 0, ll[1] = 1, lr[0] = 1, lr[1] = 1, ur[0] = 1, ur[1] = 0, ul[0] = 0, ul[1] = 0;
}
