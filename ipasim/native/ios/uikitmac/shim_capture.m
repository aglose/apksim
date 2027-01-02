// In-process UIWindow/CALayer BGRA framebuffer capture for UIKitForMac apps.
// Renders visible UIWindow presentation layers into a reusable BGRA CGBitmapContext
// on the main thread and hands pixels directly to native/ios/common/ios_protocol + ios_encoder.
#import "shim_capture.h"
#import "shim_tree.h"

#include "../common/ios_encoder.h"

#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/lock.h>
#include <math.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// ---- CAMetalLayer / MTKView / Skiko GPU Drawable Capture ----
// CALayer -renderInContext: skips CAMetalLayer GPU contents. We force framebufferOnly=NO
// and hook MTLCommandBuffer -presentDrawable: + CAMetalDrawable -present to snapshot the
// completed MTLTexture bytes (BGRA/RGBA) via -getBytes:bytesPerRow:fromRegion:mipmapLevel:
// with zero Metal/IOSurface link dependencies and zero Screen Recording permissions.
typedef struct { NSUInteger x, y, z; } ApksimMTLOrigin;
typedef struct { NSUInteger width, height, depth; } ApksimMTLSize;
typedef struct { ApksimMTLOrigin origin; ApksimMTLSize size; } ApksimMTLRegion;

@interface ApksimMetalSnapshot : NSObject {
 @public
  os_unfair_lock lock;
  uint8_t *pixels;
  size_t capacity;
  int width;
  int height;
  BOOL isBGRA;
  uint64_t generation;  // Counts the snapshots taken into pixels.
}
@end

@implementation ApksimMetalSnapshot
- (instancetype)init {
  self = [super init];
  if (self) lock = OS_UNFAIR_LOCK_INIT;
  return self;
}
- (void)dealloc {
  free(pixels);
  pixels = NULL;
}
@end

static const void *kApksimMetalSnapshotKey = &kApksimMetalSnapshotKey;
static const void *kApksimVideoOutputKey = &kApksimVideoOutputKey;
static const void *kApksimVideoLastSnapKey = &kApksimVideoLastSnapKey;
static const void *kApksimCompletionCaptureKey = &kApksimCompletionCaptureKey;

@protocol ApksimVideoOutputInit <NSObject>
- (instancetype)initWithPixelBufferAttributes:(nullable NSDictionary *)pixelBufferAttributes;
@end

static void attach_video_output_to_item(id item) {
  if (!item) return;
  if (objc_getAssociatedObject(item, kApksimVideoOutputKey)) return;
  Class voCls = NSClassFromString(@"AVPlayerItemVideoOutput");
  if (!voCls || ![voCls instancesRespondToSelector:@selector(initWithPixelBufferAttributes:)]) return;
  NSDictionary *attrs = @{(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)};
  id vo = [(id<ApksimVideoOutputInit>)[voCls alloc] initWithPixelBufferAttributes:attrs];
  SEL selAddOut = NSSelectorFromString(@"addOutput:");
  if (vo && [item respondsToSelector:selAddOut]) {
    ((void (*)(id, SEL, id))objc_msgSend)(item, selAddOut, vo);
    objc_setAssociatedObject(item, kApksimVideoOutputKey, vo, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }
}

static void hook_avplayer_capture_classes(void) {
  static dispatch_once_t avOnce;
  dispatch_once(&avOnce, ^{
    Class playerCls = NSClassFromString(@"AVPlayer");
    if (playerCls) {
      SEL selPlay = NSSelectorFromString(@"play");
      Method mPlay = class_getInstanceMethod(playerCls, selPlay);
      if (mPlay) {
        IMP origPlay = method_getImplementation(mPlay);
        IMP newPlay = imp_implementationWithBlock(^(id selfObj) {
          SEL selItem = NSSelectorFromString(@"currentItem");
          if ([selfObj respondsToSelector:selItem]) {
            attach_video_output_to_item(((id (*)(id, SEL))objc_msgSend)(selfObj, selItem));
          }
          ((void (*)(id, SEL))origPlay)(selfObj, selPlay);
        });
        method_setImplementation(mPlay, newPlay);
      }
      SEL selReplace = NSSelectorFromString(@"replaceCurrentItemWithPlayerItem:");
      Method mRep = class_getInstanceMethod(playerCls, selReplace);
      if (mRep) {
        IMP origRep = method_getImplementation(mRep);
        IMP newRep = imp_implementationWithBlock(^(id selfObj, id item) {
          attach_video_output_to_item(item);
          ((void (*)(id, SEL, id))origRep)(selfObj, selReplace, item);
        });
        method_setImplementation(mRep, newRep);
      }
    }
  });
}

// Draws a video layer's current frame; returns the rect drawn in rootLayer's space, CGRectNull when none was.
static CGRect composite_avplayer_layer(CALayer *layer, CALayer *rootLayer, CGContextRef ctx, CGColorSpaceRef cs,
                                       CGRect clip) {
  Class plCls = NSClassFromString(@"AVPlayerLayer");
  Class voCls = NSClassFromString(@"AVPlayerItemVideoOutput");
  if (!plCls || !voCls || ![layer isKindOfClass:plCls]) return CGRectNull;

  SEL selPlayer = NSSelectorFromString(@"player");
  SEL selItem = NSSelectorFromString(@"currentItem");
  if (![layer respondsToSelector:selPlayer]) return CGRectNull;
  id player = ((id (*)(id, SEL))objc_msgSend)(layer, selPlayer);
  id item = (player && [player respondsToSelector:selItem])
      ? ((id (*)(id, SEL))objc_msgSend)(player, selItem) : nil;

  ApksimMetalSnapshot *snap = objc_getAssociatedObject(layer, kApksimVideoLastSnapKey);
  if (!snap) {
    snap = [[ApksimMetalSnapshot alloc] init];
    objc_setAssociatedObject(layer, kApksimVideoLastSnapKey, snap, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  }

  if (item) {
    attach_video_output_to_item(item);
    id vo = objc_getAssociatedObject(item, kApksimVideoOutputKey);
    if (vo) {
      SEL selCurTime = NSSelectorFromString(@"currentTime");
      SEL selHasNew = NSSelectorFromString(@"hasNewPixelBufferForItemTime:");
      SEL selCopyPB = NSSelectorFromString(@"copyPixelBufferForItemTime:itemTimeForDisplay:");
      if ([item respondsToSelector:selCurTime] && [vo respondsToSelector:selCopyPB]) {
        CMTime t = ((CMTime (*)(id, SEL))objc_msgSend)(item, selCurTime);
        BOOL shouldCopy = ![vo respondsToSelector:selHasNew] ||
            ((BOOL (*)(id, SEL, CMTime))objc_msgSend)(vo, selHasNew, t) ||
            (snap->pixels == NULL);
        if (shouldCopy) {
          CVPixelBufferRef pb = ((CVPixelBufferRef (*)(id, SEL, CMTime, CMTime *))objc_msgSend)(
              vo, selCopyPB, t, NULL);
          if (pb) {
            if (CVPixelBufferLockBaseAddress(pb, 1) == kCVReturnSuccess) {
              size_t w = CVPixelBufferGetWidth(pb);
              size_t h = CVPixelBufferGetHeight(pb);
              size_t srcBpr = CVPixelBufferGetBytesPerRow(pb);
              uint8_t *src = (uint8_t *)CVPixelBufferGetBaseAddress(pb);
              if (src && w > 0 && h > 0 && w <= 4096 && h <= 4096) {
                size_t dstBpr = w * 4u;
                size_t needed = dstBpr * h;
                os_unfair_lock_lock(&snap->lock);
                if (!snap->pixels || snap->capacity < needed) {
                  uint8_t *grown = (uint8_t *)realloc(snap->pixels, needed);
                  if (grown) { snap->pixels = grown; snap->capacity = needed; }
                }
                if (snap->pixels && snap->capacity >= needed) {
                  for (size_t row = 0; row < h; row++) {
                    memcpy(snap->pixels + row * dstBpr, src + row * srcBpr, dstBpr);
                  }
                  snap->width = (int)w;
                  snap->height = (int)h;
                  snap->isBGRA = YES;
                }
                os_unfair_lock_unlock(&snap->lock);
              }
              CVPixelBufferUnlockBaseAddress(pb, 1);
            }
            CVPixelBufferRelease(pb);
          }
        }
      }
    }
  }

  // The picture is not the layer's size: videoGravity letterboxes it (the default) or has it overflow.
  CGRect box = layer.bounds;
  SEL selVideoRect = NSSelectorFromString(@"videoRect");
  if ([layer respondsToSelector:selVideoRect]) {
    CGRect videoRect = ((CGRect (*)(id, SEL))objc_msgSend)(layer, selVideoRect);
    if (!CGRectIsEmpty(videoRect)) box = videoRect;
  }
  CGRect dst = [rootLayer convertRect:box fromLayer:layer];
  CGRect area = CGRectIntersection(clip, [rootLayer convertRect:layer.bounds fromLayer:layer]);
  CGRect drawn = CGRectNull;

  os_unfair_lock_lock(&snap->lock);
  if (snap->pixels && snap->width > 0 && snap->height > 0 && cs) {
    size_t bpr = (size_t)snap->width * 4u;
    size_t sz = bpr * (size_t)snap->height;
    CGBitmapInfo bi = (CGBitmapInfo)kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst;
    CGDataProviderRef prov = CGDataProviderCreateWithData(NULL, snap->pixels, sz, NULL);
    if (prov) {
      CGImageRef img = CGImageCreate((size_t)snap->width, (size_t)snap->height, 8, 32, bpr,
                                     cs, bi, prov, NULL, false, kCGRenderingIntentDefault);
      if (img) {
        if (!CGRectIsEmpty(dst) && !CGRectIsEmpty(area)) {
          CGContextSaveGState(ctx);
          CGContextClipToRect(ctx, area);
          CGContextTranslateCTM(ctx, dst.origin.x, dst.origin.y + dst.size.height);
          CGContextScaleCTM(ctx, 1.0, -1.0);
          CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, dst.size.width, dst.size.height), img);
          CGContextRestoreGState(ctx);
          drawn = CGRectIntersection(area, dst);
        }
        CGImageRelease(img);
      }
      CGDataProviderRelease(prov);
    }
  }
  os_unfair_lock_unlock(&snap->lock);
  return drawn;
}

static os_unfair_lock gMetalHookLock = OS_UNFAIR_LOCK_INIT;
static NSMutableSet<NSString *> *gHookedMetalClasses = nil;
static IMP gOrigMetalSetFramebufferOnly = NULL;
static IMP gOrigMetalNextDrawable = NULL;

static ApksimMetalSnapshot *metal_snapshot_for_layer(CALayer *layer, BOOL create) {
  if (!layer) return nil;
  ApksimMetalSnapshot *snap = objc_getAssociatedObject(layer, kApksimMetalSnapshotKey);
  if (!snap && create) {
    snap = [[ApksimMetalSnapshot alloc] init];
    // Atomic: Metal's threads set it while the main thread reads it.
    objc_setAssociatedObject(layer, kApksimMetalSnapshotKey, snap, OBJC_ASSOCIATION_RETAIN);
  }
  return snap;
}

static uint8_t unorm8(double v) {
  return v >= 1.0 ? 255 : v > 0.0 ? (uint8_t)(v * 255.0 + 0.5) : 0;  // NaN too is 0.
}

static double half_value(uint16_t h) {
  int e = (h >> 10) & 31;
  double m = (double)(h & 1023) / 1024.0;
  double v = e == 31 ? (m != 0.0 ? 0.0 : 65536.0) : e ? ldexp(1.0 + m, e - 15) : ldexp(m, -14);
  return (h & 0x8000) ? -v : v;
}

// Bytes per texel of a CAMetalLayer pixel format other than the 8-bit ones, or 0 for one that is not known.
static size_t wide_texel_bytes(unsigned long fmt) {
  switch (fmt) {
    case 90:   // RGB10A2Unorm
    case 94:   // BGR10A2Unorm
    case 554:  // BGR10_XR
    case 555:  // BGR10_XR_sRGB
      return 4;
    case 115:  // RGBA16Float
    case 552:  // BGRA10_XR
    case 553:  // BGRA10_XR_sRGB
      return 8;
    default:
      return 0;
  }
}

// Turns count tightly packed texels of such a format into BGRA8 in place (no texel grows). XR components are
// (x - 384) / 510; what is outside 0..1 (extended range) is clamped.
static void wide_texels_to_bgra8(uint8_t *buf, size_t count, unsigned long fmt) {
  static uint8_t half8[65536], unorm10[1024], xr10[1024];
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    for (int i = 0; i < 65536; i++) half8[i] = unorm8(half_value((uint16_t)i));
    for (int i = 0; i < 1024; i++) {
      unorm10[i] = unorm8(i / 1023.0);
      xr10[i] = unorm8((i - 384) / 510.0);
    }
  });
  size_t bytes = wide_texel_bytes(fmt);
  for (size_t i = 0; i < count; i++) {
    uint8_t *d = buf + i * 4;
    if (bytes == 4) {
      uint32_t v;
      memcpy(&v, buf + i * 4, 4);
      const uint8_t *lut = fmt >= 554 ? xr10 : unorm10;
      uint8_t lo = lut[v & 1023], mid = lut[(v >> 10) & 1023], hi = lut[(v >> 20) & 1023];
      d[0] = fmt == 90 ? hi : lo;
      d[1] = mid;
      d[2] = fmt == 90 ? lo : hi;
      d[3] = fmt >= 554 ? 255 : (uint8_t)((v >> 30) * 85);
    } else {
      uint16_t c[4];
      memcpy(c, buf + i * 8, 8);
      if (fmt == 115) {
        d[0] = half8[c[2]];
        d[1] = half8[c[1]];
        d[2] = half8[c[0]];
        d[3] = half8[c[3]];
      } else {
        for (int k = 0; k < 4; k++) d[k] = xr10[c[k] >> 6];
      }
    }
  }
}

static void capture_metal_texture_into_layer(CALayer *layer, id tex) {
  if (!layer || !tex) return;
  SEL selW = NSSelectorFromString(@"width");
  SEL selH = NSSelectorFromString(@"height");
  SEL selFmt = NSSelectorFromString(@"pixelFormat");
  SEL selGetBytes = NSSelectorFromString(@"getBytes:bytesPerRow:fromRegion:mipmapLevel:");
  if (![tex respondsToSelector:selW] || ![tex respondsToSelector:selH] || ![tex respondsToSelector:selGetBytes]) {
    return;
  }
  NSUInteger w = ((NSUInteger (*)(id, SEL))objc_msgSend)(tex, selW);
  NSUInteger h = ((NSUInteger (*)(id, SEL))objc_msgSend)(tex, selH);
  if (w == 0 || h == 0 || w > 4096 || h > 4096) return;

  NSUInteger fmt = [tex respondsToSelector:selFmt]
      ? ((NSUInteger (*)(id, SEL))objc_msgSend)(tex, selFmt) : 80;
  // MTLPixelFormatRGBA8Unorm=70, RGBA8Unorm_sRGB=71, BGRA8Unorm=80, BGRA8Unorm_sRGB=81
  BOOL isBGRA = (fmt != 70 && fmt != 71);
  BOOL is8Bit = (fmt == 70 || fmt == 71 || fmt == 80 || fmt == 81);
  size_t texelBytes = is8Bit ? 4u : wide_texel_bytes((unsigned long)fmt);
  if (texelBytes == 0) {
    static _Atomic int warned = 0;
    if (atomic_exchange(&warned, 1) == 0) {
      fprintf(stderr, "[apksim] capture: a CAMetalLayer uses MTLPixelFormat %lu, which is not captured\n",
              (unsigned long)fmt);
    }
    return;
  }

  ApksimMetalSnapshot *snap = metal_snapshot_for_layer(layer, YES);
  if (!snap) return;

  size_t bpr = (size_t)w * texelBytes;
  size_t needed = bpr * (size_t)h;
  os_unfair_lock_lock(&snap->lock);
  if (!snap->pixels || snap->capacity < needed) {
    uint8_t *grown = (uint8_t *)realloc(snap->pixels, needed);
    if (!grown) {
      os_unfair_lock_unlock(&snap->lock);
      return;
    }
    snap->pixels = grown;
    snap->capacity = needed;
  }
  ApksimMTLRegion region = {{0, 0, 0}, {w, h, 1}};
  ((void (*)(id, SEL, void *, NSUInteger, ApksimMTLRegion, NSUInteger))objc_msgSend)(
      tex, selGetBytes, snap->pixels, (NSUInteger)bpr, region, 0);
  if (!is8Bit) wide_texels_to_bgra8(snap->pixels, (size_t)w * (size_t)h, (unsigned long)fmt);
  snap->generation++;
  snap->width = (int)w;
  snap->height = (int)h;
  snap->isBGRA = isBGRA;
  os_unfair_lock_unlock(&snap->lock);
}

static void attach_cmd_buffer_capture(id selfObj, id drawable) {
  if (!selfObj || !drawable) return;
  SEL selLayer = NSSelectorFromString(@"layer");
  SEL selTex = NSSelectorFromString(@"texture");
  SEL selCompleted = NSSelectorFromString(@"addCompletedHandler:");
  if ([drawable respondsToSelector:selLayer] && [drawable respondsToSelector:selTex] &&
      [selfObj respondsToSelector:selCompleted]) {
    CALayer *ml = ((id (*)(id, SEL))objc_msgSend)(drawable, selLayer);
    id tex = ((id (*)(id, SEL))objc_msgSend)(drawable, selTex);
    if (ml && tex) {
      __weak CALayer *weakLayer = ml;
      ((void (*)(id, SEL, void (^)(id)))objc_msgSend)(selfObj, selCompleted, ^(id cb) {
        (void)cb;
        CALayer *strongLayer = weakLayer;
        if (strongLayer) capture_metal_texture_into_layer(strongLayer, tex);
      });
      objc_setAssociatedObject(drawable, kApksimCompletionCaptureKey, @YES, OBJC_ASSOCIATION_RETAIN);
    }
  }
}

static uint64_t metal_snapshot_generation(CALayer *layer) {
  ApksimMetalSnapshot *snap = metal_snapshot_for_layer(layer, NO);
  if (!snap) return 0;
  os_unfair_lock_lock(&snap->lock);
  uint64_t generation = snap->generation;
  os_unfair_lock_unlock(&snap->lock);
  return generation;
}

static void capture_drawable_now(id drawable) {
  if (!drawable) return;
  // -presentDrawable: calls -present once the commands are scheduled, before the GPU has drawn: its completion
  // handler reads the texture.
  if (objc_getAssociatedObject(drawable, kApksimCompletionCaptureKey)) return;
  SEL selLayer = NSSelectorFromString(@"layer");
  SEL selTex = NSSelectorFromString(@"texture");
  if ([drawable respondsToSelector:selLayer] && [drawable respondsToSelector:selTex]) {
    CALayer *ml = ((id (*)(id, SEL))objc_msgSend)(drawable, selLayer);
    id tex = ((id (*)(id, SEL))objc_msgSend)(drawable, selTex);
    if (ml && tex) {
      capture_metal_texture_into_layer(ml, tex);
      // An app that presents the drawable itself (commit, waitUntilScheduled, present) does so while the GPU may still
      // be drawing it: with no newer frame by then, read it again when it is surely done.
      uint64_t generation = metal_snapshot_generation(ml);
      __weak CALayer *weakLayer = ml;
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(50 * NSEC_PER_MSEC)),
                     dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
                       CALayer *strongLayer = weakLayer;
                       if (strongLayer && metal_snapshot_generation(strongLayer) == generation) {
                         capture_metal_texture_into_layer(strongLayer, tex);
                       }
                     });
    }
  }
}

static void hook_cmd_buffer_class(Class cls) {
  if (!cls) return;
  NSString *key = [NSString stringWithFormat:@"cb:%s", class_getName(cls)];
  os_unfair_lock_lock(&gMetalHookLock);
  if (!gHookedMetalClasses) gHookedMetalClasses = [NSMutableSet set];
  if ([gHookedMetalClasses containsObject:key]) {
    os_unfair_lock_unlock(&gMetalHookLock);
    return;
  }
  [gHookedMetalClasses addObject:key];
  os_unfair_lock_unlock(&gMetalHookLock);

  SEL selPresent = NSSelectorFromString(@"presentDrawable:");
  Method m = class_getInstanceMethod(cls, selPresent);
  if (m) {
    IMP origImp = method_getImplementation(m);
    IMP newImp = imp_implementationWithBlock(^(id selfObj, id drawable) {
      attach_cmd_buffer_capture(selfObj, drawable);
      ((void (*)(id, SEL, id))origImp)(selfObj, selPresent, drawable);
    });
    method_setImplementation(m, newImp);
  }

  for (NSString *selName in @[@"presentDrawable:atTime:", @"presentDrawable:afterMinimumDuration:"]) {
    SEL selTimed = NSSelectorFromString(selName);
    Method mt = class_getInstanceMethod(cls, selTimed);
    if (mt) {
      IMP origImp = method_getImplementation(mt);
      IMP newImp = imp_implementationWithBlock(^(id selfObj, id drawable, double val) {
        attach_cmd_buffer_capture(selfObj, drawable);
        ((void (*)(id, SEL, id, double))origImp)(selfObj, selTimed, drawable, val);
      });
      method_setImplementation(mt, newImp);
    }
  }
}

static void hook_drawable_class(Class cls) {
  if (!cls) return;
  NSString *key = [NSString stringWithFormat:@"dr:%s", class_getName(cls)];
  os_unfair_lock_lock(&gMetalHookLock);
  if (!gHookedMetalClasses) gHookedMetalClasses = [NSMutableSet set];
  if ([gHookedMetalClasses containsObject:key]) {
    os_unfair_lock_unlock(&gMetalHookLock);
    return;
  }
  [gHookedMetalClasses addObject:key];
  os_unfair_lock_unlock(&gMetalHookLock);

  SEL selPresent = NSSelectorFromString(@"present");
  Method m = class_getInstanceMethod(cls, selPresent);
  if (m) {
    IMP origImp = method_getImplementation(m);
    IMP newImp = imp_implementationWithBlock(^(id selfObj) {
      capture_drawable_now(selfObj);
      ((void (*)(id, SEL))origImp)(selfObj, selPresent);
    });
    method_setImplementation(m, newImp);
  }

  for (NSString *selName in @[@"presentAtTime:", @"presentAfterMinimumDuration:"]) {
    SEL selTimed = NSSelectorFromString(selName);
    Method mt = class_getInstanceMethod(cls, selTimed);
    if (mt) {
      IMP origImp = method_getImplementation(mt);
      IMP newImp = imp_implementationWithBlock(^(id selfObj, double val) {
        capture_drawable_now(selfObj);
        ((void (*)(id, SEL, double))origImp)(selfObj, selTimed, val);
      });
      method_setImplementation(mt, newImp);
    }
  }
}

static void swizzled_metal_set_fb_only(id selfObj, SEL _cmd, BOOL flag) {
  (void)flag;
  if (gOrigMetalSetFramebufferOnly) {
    ((void (*)(id, SEL, BOOL))gOrigMetalSetFramebufferOnly)(selfObj, _cmd, NO);
  }
}

static id swizzled_metal_next_drawable(id selfObj, SEL _cmd) {
  // Ensure framebufferOnly is NO so textures remain CPU-readable on Apple Silicon.
  if (gOrigMetalSetFramebufferOnly) {
    ((void (*)(id, SEL, BOOL))gOrigMetalSetFramebufferOnly)(
        selfObj, NSSelectorFromString(@"setFramebufferOnly:"), NO);
  }
  // Lazily hook the concrete MTLCommandBuffer class for this device once.
  SEL selDev = NSSelectorFromString(@"device");
  if ([selfObj respondsToSelector:selDev]) {
    id dev = ((id (*)(id, SEL))objc_msgSend)(selfObj, selDev);
    if (dev) {
      static dispatch_once_t cbHookOnce;
      dispatch_once(&cbHookOnce, ^{
        SEL selNewQ = NSSelectorFromString(@"newCommandQueue");
        SEL selCB = NSSelectorFromString(@"commandBuffer");
        if ([dev respondsToSelector:selNewQ]) {
          id q = ((id (*)(id, SEL))objc_msgSend)(dev, selNewQ);
          if (q && [q respondsToSelector:selCB]) {
            id cb = ((id (*)(id, SEL))objc_msgSend)(q, selCB);
            if (cb) hook_cmd_buffer_class([cb class]);
          }
        }
      });
    }
  }
  id drawable = gOrigMetalNextDrawable ? ((id (*)(id, SEL))gOrigMetalNextDrawable)(selfObj, _cmd) : nil;
  if (drawable) {
    hook_drawable_class([drawable class]);
    objc_setAssociatedObject(drawable, kApksimCompletionCaptureKey, nil, OBJC_ASSOCIATION_RETAIN);
  }
  return drawable;
}

static void install_metal_capture_hooks(void) {
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    Class mlCls = NSClassFromString(@"CAMetalLayer");
    if (!mlCls) return;
    Method mFb = class_getInstanceMethod(mlCls, NSSelectorFromString(@"setFramebufferOnly:"));
    if (mFb) {
      gOrigMetalSetFramebufferOnly = method_getImplementation(mFb);
      method_setImplementation(mFb, (IMP)swizzled_metal_set_fb_only);
    }
    Method mNext = class_getInstanceMethod(mlCls, NSSelectorFromString(@"nextDrawable"));
    if (mNext) {
      gOrigMetalNextDrawable = method_getImplementation(mNext);
      method_setImplementation(mNext, (IMP)swizzled_metal_next_drawable);
    }
  });
}

// Draws a layer that lies above GPU content again, over the part that content covered.
static void repaint_layer_above(CALayer *layer, CALayer *rootLayer, CGContextRef ctx, CGRect covered) {
  if (layer.hidden || layer.opacity <= 0.001f || CGRectIsEmpty(covered)) return;
  CGPoint o = [rootLayer convertPoint:CGPointZero fromLayer:layer];
  CGPoint x = [rootLayer convertPoint:CGPointMake(1.0, 0.0) fromLayer:layer];
  CGPoint y = [rootLayer convertPoint:CGPointMake(0.0, 1.0) fromLayer:layer];
  if (!isfinite(o.x + o.y + x.x + x.y + y.x + y.y)) return;
  CGContextSaveGState(ctx);
  CGContextClipToRect(ctx, covered);
  CGContextConcatCTM(ctx, CGAffineTransformMake(x.x - o.x, x.y - o.y, y.x - o.x, y.y - o.y, o.x, o.y));
  [(layer.presentationLayer ?: layer) renderInContext:ctx];
  CGContextRestoreGState(ctx);
}

// Draws the Metal and video content under layer, which -renderInContext: leaves out, over what it drew. As that hides
// whatever is above the content (labels on a game, buttons on a map, an alert), those layers are drawn once more.
// Returns the rect covered in rootLayer's space (CGRectNull: none); clip is what layer's ancestors leave visible.
static CGRect composite_metal_sublayers(CALayer *layer, CALayer *rootLayer, CGContextRef ctx,
                                        CGColorSpaceRef cs, CGRect clip, int depth) {
  if (!layer || layer.hidden || layer.opacity <= 0.001f || depth > 256) return CGRectNull;
  if (layer.masksToBounds) {
    clip = CGRectIntersection(clip, [rootLayer convertRect:layer.bounds fromLayer:layer]);
  }
  if (CGRectIsEmpty(clip)) return CGRectNull;
  CGRect covered = composite_avplayer_layer(layer, rootLayer, ctx, cs, clip);
  ApksimMetalSnapshot *snap = metal_snapshot_for_layer(layer, NO);
  if (snap) {
    os_unfair_lock_lock(&snap->lock);
    if (snap->pixels && snap->width > 0 && snap->height > 0 && cs) {
      size_t bpr = (size_t)snap->width * 4u;
      size_t sz = bpr * (size_t)snap->height;
      // An opaque layer (CAMetalLayer's default) shows its colors whatever alpha the app left in the texture.
      BOOL opaque = layer.opaque;
      CGBitmapInfo bi = snap->isBGRA
          ? ((CGBitmapInfo)kCGBitmapByteOrder32Little |
             (CGBitmapInfo)(opaque ? kCGImageAlphaNoneSkipFirst : kCGImageAlphaPremultipliedFirst))
          : ((CGBitmapInfo)kCGBitmapByteOrder32Big |
             (CGBitmapInfo)(opaque ? kCGImageAlphaNoneSkipLast : kCGImageAlphaPremultipliedLast));
      CGDataProviderRef prov = CGDataProviderCreateWithData(NULL, snap->pixels, sz, NULL);
      if (prov) {
        CGImageRef img = CGImageCreate((size_t)snap->width, (size_t)snap->height, 8, 32, bpr,
                                       cs, bi, prov, NULL, false, kCGRenderingIntentDefault);
        if (img) {
          CGRect dst = [rootLayer convertRect:layer.bounds fromLayer:layer];
          if (!CGRectIsEmpty(dst)) {
            BOOL bottomOriginTexture = NO;
            SEL selGeoFlip = NSSelectorFromString(@"isGeometryFlipped");
            if ([layer respondsToSelector:selGeoFlip] &&
                ((BOOL (*)(id, SEL))objc_msgSend)(layer, selGeoFlip)) {
              bottomOriginTexture = YES;
            }
            if (!bottomOriginTexture) {
              Class skViewCls = NSClassFromString(@"SKView");
              SEL selDel = NSSelectorFromString(@"delegate");
              if (skViewCls && [layer respondsToSelector:selDel]) {
                id del = ((id (*)(id, SEL))objc_msgSend)(layer, selDel);
                if (del && [del isKindOfClass:skViewCls]) {
                  bottomOriginTexture = YES;
                }
              }
            }
            CGContextSaveGState(ctx);
            CGContextClipToRect(ctx, clip);
            if (bottomOriginTexture) {
              CGContextDrawImage(ctx, dst, img);
            } else {
              CGContextTranslateCTM(ctx, dst.origin.x, dst.origin.y + dst.size.height);
              CGContextScaleCTM(ctx, 1.0, -1.0);
              CGContextDrawImage(ctx, CGRectMake(0.0, 0.0, dst.size.width, dst.size.height), img);
            }
            CGContextRestoreGState(ctx);
            covered = CGRectUnion(covered, CGRectIntersection(clip, dst));
          }
          CGImageRelease(img);
        }
        CGDataProviderRelease(prov);
      }
    }
    os_unfair_lock_unlock(&snap->lock);
  }
  NSArray<CALayer *> *subs = [layer.sublayers copy];
  for (CALayer *sub in subs) {
    if (sub.zPosition == 0.0) continue;
    subs = [subs sortedArrayWithOptions:NSSortStable usingComparator:^NSComparisonResult(CALayer *a, CALayer *b) {
      return a.zPosition < b.zPosition ? NSOrderedAscending
          : a.zPosition > b.zPosition ? NSOrderedDescending : NSOrderedSame;
    }];
    break;
  }
  for (CALayer *sub in subs) {
    repaint_layer_above(sub, rootLayer, ctx, CGRectIntersection(covered, clip));
    covered = CGRectUnion(covered, composite_metal_sublayers(sub, rootLayer, ctx, cs, clip, depth + 1));
  }
  return covered;
}

@interface ApksimCaptureDriver : NSObject
@property (nonatomic, strong, nullable) CADisplayLink *displayLink;
- (void)onDisplayLink:(CADisplayLink *)link;
@end

static os_unfair_lock gServerLock = OS_UNFAIR_LOCK_INIT;
static ApksimServer *gServer = NULL;
static ApksimCaptureDriver *gDriver = nil;

// Reusable BGRA capture buffer (accessed on main thread only).
static uint8_t *gPixelBuf = NULL;
static size_t gPixelCap = 0;
static CGColorSpaceRef gColorSpace = NULL;

// Shared atomic/locked telemetry read from control/settle threads.
static _Atomic uint64_t gFrameCount = 0;
static _Atomic uint64_t gLastPixelHash = 0;
static _Atomic int64_t gLastChangeNanos = 0;
static _Atomic int64_t gLastCaptureNanos = 0;
static _Atomic int gMaxFps = 60;
static _Atomic int gStreamingActive = 0;
static _Atomic int gRedrawPending = 0;
static _Atomic int gShutdown = 0;

static os_unfair_lock gDimLock = OS_UNFAIR_LOCK_INIT;
static int gLastWidth = 0;
static int gLastHeight = 0;
static double gLastScale = 2.0;

static void run_capture_main_sync(dispatch_block_t block) {
  if ([NSThread isMainThread]) {
    block();
  } else {
    dispatch_sync(dispatch_get_main_queue(), block);
  }
}

// 64-bit FNV-1a style hash of every captured BGRA pixel, in four lanes so the multiplications overlap. All of them
// count: with a width that is a multiple of 4, sampling some words never sees a caret in the others' columns.
static uint64_t hash_pixels(const uint8_t *buf, size_t len) {
  const uint64_t prime = 1099511628211ULL;
  uint64_t h = 14695981039346656037ULL;
  uint64_t lane[4] = {h, h + 1, h + 2, h + 3};
  // Combine exact byte length so size changes always differ.
  h ^= (uint64_t)len;
  h *= prime;
  size_t i = 0;
  for (; i + 32 <= len; i += 32) {
    uint64_t word[4];
    memcpy(word, buf + i, 32);
    for (int k = 0; k < 4; k++) lane[k] = (lane[k] ^ word[k]) * prime;
  }
  for (int k = 0; k < 4; k++) {
    h ^= lane[k];
    h *= prime;
  }
  for (; i < len; i++) {
    h ^= buf[i];
    h *= 1099511628211ULL;
  }
  return h;
}

// Renders all visible UIWindows into gPixelBuf as 32-bit premultiplied BGRA.
// Must run on the main thread. Returns YES when a valid frame was rendered.
static BOOL render_windows_on_main(int *wOut, int *hOut, double *scaleOut, BOOL *changedOut) {
  NSArray<UIWindow *> *windows = apksim_shim_all_windows(YES);
  if (windows.count == 0) return NO;

  UIWindow *primary = apksim_shim_key_window() ?: windows.firstObject;
  if (!primary) return NO;

  CGFloat scale = apksim_shim_display_scale(primary);
  CGRect primaryBounds = primary.bounds;
  int w = (int)llround(primaryBounds.size.width * scale);
  int h = (int)llround(primaryBounds.size.height * scale);
  if (w < 2 || h < 2) return NO;
  if (w > 8192) w = 8192;
  if (h > 8192) h = 8192;

  size_t needed = (size_t)w * (size_t)h * 4;
  if (!gPixelBuf || gPixelCap < needed) {
    uint8_t *grown = realloc(gPixelBuf, needed);
    if (!grown) return NO;
    gPixelBuf = grown;
    gPixelCap = needed;
  }
  memset(gPixelBuf, 0, needed);

  if (!gColorSpace) {
    gColorSpace = CGColorSpaceCreateDeviceRGB();
  }
  if (!gColorSpace) return NO;

  // PremultipliedFirst + ByteOrder32Little lays out bytes as B, G, R, A in memory,
  // matching kCVPixelFormatType_32BGRA and FrameStream's BGRA pixel order.
  CGBitmapInfo bitmapInfo = (CGBitmapInfo)kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst;
  CGContextRef ctx = CGBitmapContextCreate(gPixelBuf, (size_t)w, (size_t)h, 8, (size_t)w * 4, gColorSpace, bitmapInfo);
  if (!ctx) return NO;

  // Flip CoreGraphics bottom-left origin to UIKit top-left origin and scale points -> pixels.
  CGContextTranslateCTM(ctx, 0.0, (CGFloat)h);
  CGContextScaleCTM(ctx, scale, -scale);

  // Fill opaque background (matches dark/light interface style) before compositing windows.
  BOOL isDark = (primary.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark);
  if (isDark) {
    CGContextSetRGBFillColor(ctx, 0.0, 0.0, 0.0, 1.0);
  } else {
    CGContextSetRGBFillColor(ctx, 1.0, 1.0, 1.0, 1.0);
  }
  CGContextFillRect(ctx, CGRectMake(0.0, 0.0, primaryBounds.size.width, primaryBounds.size.height));

  for (UIWindow *win in windows) {
    CGContextSaveGState(ctx);
    CGPoint origin = win.frame.origin;
    if (origin.x != 0.0 || origin.y != 0.0) {
      CGContextTranslateCTM(ctx, origin.x - primary.frame.origin.x, origin.y - primary.frame.origin.y);
    }
    CALayer *layer = win.layer.presentationLayer ?: win.layer;
    [layer renderInContext:ctx];
    (void)composite_metal_sublayers(win.layer, win.layer, ctx, gColorSpace, win.layer.bounds, 0);
    CGContextRestoreGState(ctx);
  }
  CGContextRelease(ctx);

  os_unfair_lock_lock(&gDimLock);
  gLastWidth = w;
  gLastHeight = h;
  gLastScale = (double)scale;
  os_unfair_lock_unlock(&gDimLock);

  uint64_t hVal = hash_pixels(gPixelBuf, needed);
  uint64_t prevHash = atomic_exchange(&gLastPixelHash, hVal);
  BOOL changed = (hVal != prevHash);
  int64_t now = apksim_mono_nanos();
  if (changed) {
    atomic_store(&gLastChangeNanos, now);
  }
  atomic_store(&gLastCaptureNanos, now);
  atomic_fetch_add(&gFrameCount, 1);

  if (wOut) *wOut = w;
  if (hOut) *hOut = h;
  if (scaleOut) *scaleOut = (double)scale;
  if (changedOut) *changedOut = changed;
  return YES;
}

static void capture_and_push_on_main(BOOL forceRedraw) {
  if (atomic_load(&gShutdown)) return;
  int w = 0, h = 0;
  if (!render_windows_on_main(&w, &h, NULL, NULL)) return;
  os_unfair_lock_lock(&gServerLock);
  if (gServer && !atomic_load(&gShutdown)) {
    apksim_server_push_frame(gServer, gPixelBuf, w, h, w * 4, true);
    if (forceRedraw) {
      apksim_server_force_redraw(gServer);
    }
  }
  os_unfair_lock_unlock(&gServerLock);
}

@implementation ApksimCaptureDriver

- (void)onDisplayLink:(CADisplayLink *)link {
  (void)link;
  if (atomic_load(&gShutdown)) return;
  BOOL forced = atomic_exchange(&gRedrawPending, 0) != 0;
  if (!forced && !atomic_load(&gStreamingActive)) return;

  int maxFps = atomic_load(&gMaxFps);
  if (maxFps < 1) maxFps = 1;
  if (maxFps > 120) maxFps = 120;

  if (!forced) {
    int64_t minIntervalNs = 1000000000LL / (int64_t)maxFps;
    int64_t now = apksim_mono_nanos();
    int64_t last = atomic_load(&gLastCaptureNanos);
    if (last > 0 && (now - last) < (minIntervalNs - 1000000LL)) {
      return;
    }
  }
  capture_and_push_on_main(forced);
}

@end

static void ensure_display_link_on_main(BOOL shouldRun) {
  if (atomic_load(&gShutdown)) return;
  if (!gDriver) {
    gDriver = [[ApksimCaptureDriver alloc] init];
  }
  if (shouldRun) {
    if (!gDriver.displayLink) {
      CADisplayLink *link = [CADisplayLink displayLinkWithTarget:gDriver selector:@selector(onDisplayLink:)];
      int fps = atomic_load(&gMaxFps);
      if (fps < 1) fps = 1;
      if (fps > 120) fps = 120;
      if (@available(iOS 15.0, macCatalyst 15.0, *)) {
        link.preferredFrameRateRange = CAFrameRateRangeMake((float)fps, (float)fps, (float)fps);
      }
      [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
      gDriver.displayLink = link;
    }
    gDriver.displayLink.paused = NO;
  } else {
    if (gDriver.displayLink) {
      gDriver.displayLink.paused = YES;
    }
  }
}

void apksim_shim_capture_install_hooks(void) {
  install_metal_capture_hooks();
  hook_avplayer_capture_classes();
}

void apksim_shim_capture_init(ApksimServer *server, int maxFps) {
  install_metal_capture_hooks();
  hook_avplayer_capture_classes();
  atomic_store(&gShutdown, 0);
  os_unfair_lock_lock(&gServerLock);
  gServer = server;
  os_unfair_lock_unlock(&gServerLock);
  if (maxFps >= 1 && maxFps <= 120) {
    atomic_store(&gMaxFps, maxFps);
  }
  atomic_store(&gLastChangeNanos, apksim_mono_nanos());
}

void apksim_shim_capture_set_streaming(BOOL active) {
  dispatch_async(dispatch_get_main_queue(), ^{
    // One viewer leaving as another arrives (a page reload) reports the two in either order: ask who is there now.
    BOOL on = active;
    os_unfair_lock_lock(&gServerLock);
    if (gServer) on = apksim_server_has_subscribers(gServer) ? YES : NO;
    os_unfair_lock_unlock(&gServerLock);
    atomic_store(&gStreamingActive, on ? 1 : 0);
    ensure_display_link_on_main(on);
    if (on) {
      capture_and_push_on_main(YES);
    }
  });
}

void apksim_shim_capture_request_redraw(void) {
  atomic_store(&gRedrawPending, 1);
  dispatch_async(dispatch_get_main_queue(), ^{
    NSArray<UIWindow *> *wins = apksim_shim_all_windows(YES);
    for (UIWindow *w in wins) {
      [w setNeedsDisplay];
      [w setNeedsLayout];
    }
    capture_and_push_on_main(YES);
    atomic_store(&gRedrawPending, 0);
  });
}

void apksim_shim_capture_set_max_fps(int maxFps) {
  if (maxFps < 1) maxFps = 1;
  if (maxFps > 120) maxFps = 120;
  atomic_store(&gMaxFps, maxFps);
  dispatch_async(dispatch_get_main_queue(), ^{
    if (gDriver.displayLink) {
      if (@available(iOS 15.0, macCatalyst 15.0, *)) {
        gDriver.displayLink.preferredFrameRateRange =
            CAFrameRateRangeMake((float)maxFps, (float)maxFps, (float)maxFps);
      }
    }
  });
}

int apksim_shim_capture_get_max_fps(void) {
  return atomic_load(&gMaxFps);
}

BOOL apksim_shim_capture_shot(NSString *path, NSError **errorOut) {
  if (path.length == 0) {
    if (errorOut) {
      *errorOut = [NSError errorWithDomain:@"dev.apksim.ios.uikitmac.capture"
                                      code:1
                                  userInfo:@{NSLocalizedDescriptionKey: @"empty screenshot path"}];
    }
    return NO;
  }

  __block uint8_t *copyBuf = NULL;
  __block int w = 0;
  __block int h = 0;
  __block BOOL captured = NO;

  run_capture_main_sync(^{
    if (!render_windows_on_main(&w, &h, NULL, NULL)) return;
    size_t n = (size_t)w * (size_t)h * 4;
    copyBuf = malloc(n);
    if (!copyBuf) return;
    memcpy(copyBuf, gPixelBuf, n);
    captured = YES;
  });

  if (!captured || !copyBuf) {
    free(copyBuf);
    if (errorOut) {
      *errorOut = [NSError errorWithDomain:@"dev.apksim.ios.uikitmac.capture"
                                      code:2
                                  userInfo:@{NSLocalizedDescriptionKey: @"no visible UIWindow to capture"}];
    }
    return NO;
  }

  // Encode and write PNG off the main thread so UI stays responsive.
  const char *cpath = [path fileSystemRepresentation];
  bool ok = apksim_write_png_file(cpath, copyBuf, w, h, w * 4, true, true);
  free(copyBuf);
  if (!ok && errorOut) {
    *errorOut = [NSError errorWithDomain:@"dev.apksim.ios.uikitmac.capture"
                                    code:3
                                userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"failed to write PNG to %@", path]}];
  }
  return ok ? YES : NO;
}

BOOL apksim_shim_capture_sample_changed(void) {
  __block BOOL changed = NO;
  run_capture_main_sync(^{
    (void)render_windows_on_main(NULL, NULL, NULL, &changed);
  });
  return changed;
}

void apksim_shim_capture_dimensions(int *widthOut, int *heightOut, double *scaleOut) {
  os_unfair_lock_lock(&gDimLock);
  BOOL known = gLastWidth > 0 && gLastHeight > 0;
  os_unfair_lock_unlock(&gDimLock);

  // The last frame's size is out of date after a rotation or resize until the next capture, so the window is asked.
  // Once a size is known the wait is short: `stats` has to answer while the app keeps the main thread busy.
  dispatch_block_t refresh = ^{
    UIWindow *win = apksim_shim_key_window();
    if (win) {
      CGFloat sc = apksim_shim_display_scale(win);
      os_unfair_lock_lock(&gDimLock);
      gLastWidth = (int)llround(win.bounds.size.width * sc);
      gLastHeight = (int)llround(win.bounds.size.height * sc);
      gLastScale = (double)sc;
      os_unfair_lock_unlock(&gDimLock);
    }
  };
  if (!known || [NSThread isMainThread]) {
    run_capture_main_sync(refresh);
  } else {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
      refresh();
      dispatch_semaphore_signal(sem);
    });
    (void)dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)));
  }

  os_unfair_lock_lock(&gDimLock);
  int w = gLastWidth;
  int h = gLastHeight;
  double s = gLastScale;
  os_unfair_lock_unlock(&gDimLock);

  if (widthOut) *widthOut = w;
  if (heightOut) *heightOut = h;
  if (scaleOut) *scaleOut = s;
}

uint64_t apksim_shim_capture_frame_count(void) {
  return atomic_load(&gFrameCount);
}

int64_t apksim_shim_capture_last_change_nanos(void) {
  return atomic_load(&gLastChangeNanos);
}

static void release_capture_resources_on_main(void) {
  if (gDriver.displayLink) {
    [gDriver.displayLink invalidate];
    gDriver.displayLink = nil;
  }
  free(gPixelBuf);
  gPixelBuf = NULL;
  gPixelCap = 0;
  if (gColorSpace) {
    CGColorSpaceRelease(gColorSpace);
    gColorSpace = NULL;
  }
}

void apksim_shim_capture_shutdown(void) {
  atomic_store(&gStreamingActive, 0);
  atomic_store(&gShutdown, 1);

  // Detach gServer under gServerLock first so any in-flight CADisplayLink push completes
  // before the caller destroys the ApksimServer, and no subsequent tick can touch it.
  os_unfair_lock_lock(&gServerLock);
  gServer = NULL;
  os_unfair_lock_unlock(&gServerLock);

  // Avoid unbounded dispatch_sync to main queue: during early quit, --timeout, or atexit
  // before UIApplicationMain runs, the main queue may not be pumping.
  if ([NSThread isMainThread]) {
    release_capture_resources_on_main();
  } else {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    dispatch_async(dispatch_get_main_queue(), ^{
      release_capture_resources_on_main();
      dispatch_semaphore_signal(sem);
    });
    (void)dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(200 * NSEC_PER_MSEC)));
  }
}
