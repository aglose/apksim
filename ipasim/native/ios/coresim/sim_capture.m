// Fast headless CoreSimulator framebuffer capture.
// Primary path: attaches to SimDeviceIO's SimDisplayIOSurfaceRenderable IOSurface
// (zero-copy seed check, up to 60-120 fps).
// Automatic fallback: `xcrun simctl io <udid> screenshot --type=png` decoded via ImageIO.
#import "sim_capture.h"
#include "sim_limits.h"
#import "ios_encoder.h"

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <IOSurface/IOSurface.h>
#import <ImageIO/ImageIO.h>

#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

// Minimal @protocol mirrors for private CoreSimulator/SimulatorKit display ports.
@protocol ApksimSimDisplayRenderableProto <NSObject>
@optional
- (id)ioSurface;
- (id)framebufferSurface;
- (id)surface;
- (id)state;
- (id)backingStore;
- (void)registerCallbackWithUUID:(NSUUID *)uuid ioSurfaceChangeCallback:(void (^)(id surface))callback;
- (void)unregisterCallbackWithUUID:(NSUUID *)uuid;
- (void)registerCallbackWithUUID:(NSUUID *)uuid ioSurfaceChangeCallback:(void (^)(id surface))callback queue:(dispatch_queue_t)queue;
@end

@protocol ApksimSimDisplayDescriptorProto <ApksimSimDisplayRenderableProto>
@optional
- (unsigned short)displayClass;
- (unsigned int)defaultWidthForDisplay;
- (unsigned int)defaultHeightForDisplay;
- (double)mainScreenScale;
@end

@protocol ApksimSimIOPortProto <ApksimSimDisplayRenderableProto>
@optional
- (id<ApksimSimDisplayDescriptorProto>)descriptor;
- (id<ApksimSimDisplayRenderableProto>)consumer;
- (id)uuid;
@end

@protocol ApksimSimDeviceIOProto <NSObject>
@optional
- (NSArray *)ioPorts;
@end

@protocol ApksimSimFramebufferServiceProto <NSObject>
@optional
+ (id)mainScreenFramebufferServiceForDevice:(id)device error:(NSError **)error;
+ (id)framebufferServiceWithPort:(id)port deviceDimensions:(CGSize)dims scaledDimensions:(CGSize)scaledDims error:(NSError **)error;
- (id)ioSurface;
- (id)framebufferSurface;
- (id)surface;
- (void)resume;
- (void)registerClient:(id)client onQueue:(dispatch_queue_t)queue;
@end

@protocol ApksimSimDeviceForCaptureProto <NSObject>
@optional
- (id<ApksimSimDeviceIOProto>)io;
- (id)deviceType;
@end

@protocol ApksimSimDeviceTypeProto <NSObject>
@optional
- (CGSize)mainScreenSize;
- (float)mainScreenScale;
@end

struct ApksimSimCapture {
  ApksimSimPool *pool;
  ApksimServer *server;

  void *simkit_dl;
  CFTypeRef renderable_cf;   // Retained display port/consumer if callback registered
  CFTypeRef cb_uuid_cf;      // Retained NSUUID for unregisterCallbackWithUUID:

  pthread_mutex_t lock;
  pthread_cond_t cond;
  bool running;
  bool streaming;
  bool redraw_pending;
  int max_fps;

  IOSurfaceRef surface;
  uint32_t last_seed;
  bool iosurface_attached;
  bool logged_fallback;

  int width;
  int height;
  double scale;
  _Atomic uint64_t frames;
  _Atomic int64_t last_change_ns;

  // Reusable scratch buffer for IOSurface copy or fallback PNG decode (capture thread only).
  uint8_t *scratch;
  size_t scratch_cap;

  pthread_t thread;
  bool thread_started;
};

// The capture that surface callbacks may still touch. CoreSimulator can call one after
// sim_capture_destroy: not every version has the unregister method, and a call may be on its way.
static pthread_mutex_t g_live_lock = PTHREAD_MUTEX_INITIALIZER;
static ApksimSimCapture *g_live;

static struct timespec realtime_plus_ms(int64_t ms) {
  struct timespec ts;
  clock_gettime(CLOCK_REALTIME, &ts);
  if (ms < 1) ms = 1;
  ts.tv_sec += (time_t)(ms / 1000);
  ts.tv_nsec += (long)((ms % 1000) * 1000000LL);
  if (ts.tv_nsec >= 1000000000L) {
    ts.tv_sec += 1;
    ts.tv_nsec -= 1000000000L;
  }
  return ts;
}

static void capture_update_surface(ApksimSimCapture *cap, id surface_obj) {
  if (!cap) return;
  IOSurfaceRef new_surf = NULL;
  if (surface_obj) {
    CFTypeRef cf = (__bridge CFTypeRef)surface_obj;
    if (CFGetTypeID(cf) == IOSurfaceGetTypeID()) {
      new_surf = (IOSurfaceRef)cf;
      CFRetain(new_surf);
    }
  }
  pthread_mutex_lock(&cap->lock);
  if (cap->surface != new_surf) {
    if (cap->surface) CFRelease(cap->surface);
    cap->surface = new_surf;
    cap->last_seed = 0;
    if (new_surf) {
      int w = (int)IOSurfaceGetWidth(new_surf);
      int h = (int)IOSurfaceGetHeight(new_surf);
      if (w > 0 && h > 0) {
        cap->width = w;
        cap->height = h;
      }
      cap->iosurface_attached = true;
      atomic_store(&cap->last_change_ns, apksim_mono_nanos());
    }
    cap->redraw_pending = true;
    pthread_cond_broadcast(&cap->cond);
  } else if (new_surf) {
    CFRelease(new_surf);
  }
  pthread_mutex_unlock(&cap->lock);
}

static BOOL try_bind_renderable(ApksimSimCapture *cap, id obj) {
  if (!obj) return NO;
  id<ApksimSimDisplayRenderableProto> target = (id<ApksimSimDisplayRenderableProto>)obj;
  BOOL matched = NO;

  if ([target respondsToSelector:@selector(ioSurface)]) {
    id s = [target ioSurface];
    if (s) {
      capture_update_surface(cap, s);
      matched = YES;
    }
  }
  if (!matched && [target respondsToSelector:@selector(framebufferSurface)]) {
    id s = [target framebufferSurface];
    if (s) {
      capture_update_surface(cap, s);
      matched = YES;
    }
  }
  if (!matched && [target respondsToSelector:@selector(surface)]) {
    id s = [target surface];
    if (s) {
      capture_update_surface(cap, s);
      matched = YES;
    }
  }

  if (!cap->renderable_cf &&
      [target respondsToSelector:@selector(registerCallbackWithUUID:ioSurfaceChangeCallback:)]) {
    NSUUID *uuid = [NSUUID UUID];
    cap->renderable_cf = CFBridgingRetain(target);
    cap->cb_uuid_cf = CFBridgingRetain(uuid);
    ApksimSimCapture *raw_cap = cap;
    [target registerCallbackWithUUID:uuid
             ioSurfaceChangeCallback:^(id surf) {
               pthread_mutex_lock(&g_live_lock);
               if (g_live == raw_cap) capture_update_surface(raw_cap, surf);
               pthread_mutex_unlock(&g_live_lock);
             }];
    matched = YES;
  }

  return matched || cap->iosurface_attached;
}

static void attach_iosurface(ApksimSimCapture *cap) {
  @autoreleasepool {
    const char *simkit_paths[] = {
        "/Library/Developer/PrivateFrameworks/SimulatorKit.framework/SimulatorKit",
        "/Applications/Xcode.app/Contents/Developer/Library/PrivateFrameworks/SimulatorKit.framework/SimulatorKit",
        NULL};
    for (int i = 0; simkit_paths[i]; i++) {
      cap->simkit_dl = dlopen(simkit_paths[i], RTLD_LAZY | RTLD_GLOBAL);
      if (cap->simkit_dl) break;
    }

    void *dev_ptr = sim_pool_sim_device(cap->pool);
    if (!dev_ptr) return;
    id<ApksimSimDeviceForCaptureProto> dev = (__bridge id<ApksimSimDeviceForCaptureProto>)dev_ptr;

    if ([dev respondsToSelector:@selector(deviceType)]) {
      id<ApksimSimDeviceTypeProto> dt = [dev deviceType];
      if (dt && [dt respondsToSelector:@selector(mainScreenScale)]) {
        float sc = [dt mainScreenScale];
        if (sc >= 1.0f && sc <= 4.0f) cap->scale = (double)sc;
      }
      if (dt && [dt respondsToSelector:@selector(mainScreenSize)]) {
        CGSize sz = [dt mainScreenSize];
        if (sz.width > 0 && sz.height > 0) {
          cap->width = (int)sz.width;
          cap->height = (int)sz.height;
        }
      }
    }

    // 1. Inspect SimDeviceIO ioPorts: on Xcode 13-26, SimDisplayIOSurfaceRenderable may live on
    //    the port's descriptor (SimDisplayDescriptorState), descriptor.state, consumer, or port itself.
    NSMutableArray<NSString *> *seenClasses = [NSMutableArray array];
    if ([dev respondsToSelector:@selector(io)]) {
      id<ApksimSimDeviceIOProto> io = [dev io];
      if (io && [io respondsToSelector:@selector(ioPorts)]) {
        NSArray *ports = [io ioPorts];
        if ([ports isKindOfClass:[NSArray class]]) {
          for (id port_obj in ports) {
            id<ApksimSimIOPortProto> port = port_obj;
            id<ApksimSimDisplayDescriptorProto> desc =
                [port respondsToSelector:@selector(descriptor)] ? [port descriptor] : nil;
            if (seenClasses.count < 8) {
              [seenClasses addObject:[NSString stringWithFormat:@"%@/%@",
                                                                NSStringFromClass([port_obj class]),
                                                                desc ? NSStringFromClass([desc class]) : @"nil"]];
            }
            if (desc && [desc respondsToSelector:@selector(displayClass)]) {
              if ([desc displayClass] != 0) continue;
            }

            if (desc && try_bind_renderable(cap, desc)) break;
            if (desc && [desc respondsToSelector:@selector(state)]) {
              if (try_bind_renderable(cap, [desc state])) break;
            }
            if (try_bind_renderable(cap, port)) break;
            if ([port respondsToSelector:@selector(consumer)]) {
              if (try_bind_renderable(cap, [port consumer])) break;
            }
          }
        }
      }
    }

    // 2. Fallback: SimulatorKit's SimDeviceFramebufferService when exposed.
    if (!cap->iosurface_attached && !cap->renderable_cf) {
      Class fbCls = NSClassFromString(@"SimDeviceFramebufferService");
      if (fbCls && [fbCls respondsToSelector:@selector(mainScreenFramebufferServiceForDevice:error:)]) {
        NSError *fbErr = nil;
        id svc = [(id<ApksimSimFramebufferServiceProto>)fbCls mainScreenFramebufferServiceForDevice:dev
                                                                                             error:&fbErr];
        if (svc) {
          if ([svc respondsToSelector:@selector(resume)]) {
            [(id<ApksimSimFramebufferServiceProto>)svc resume];
          }
          (void)try_bind_renderable(cap, svc);
        }
      }
    }

    if (!cap->iosurface_attached && !cap->renderable_cf && seenClasses.count > 0) {
      fprintf(stderr, "[apksim] coresim capture: ioPorts probed (%s), no IOSurface selector matched\n",
              [[seenClasses componentsJoinedByString:@", "] UTF8String]);
      fflush(stderr);
    }
  }
}

// Copies the live IOSurface into cap->scratch (packed BGRA) and pushes to server.
// Returns true if a frame was captured (or unchanged seed skipped cleanly).
static bool capture_from_iosurface(ApksimSimCapture *cap, bool force, bool push_to_stream,
                                   const char *save_png_path) {
  IOSurfaceRef surf = NULL;
  uint32_t prev_seed = 0;

  pthread_mutex_lock(&cap->lock);
  if (cap->surface) {
    surf = cap->surface;
    CFRetain(surf);
    prev_seed = cap->last_seed;
  }
  pthread_mutex_unlock(&cap->lock);

  if (!surf) return false;

  const void *seen = surf;
  uint32_t seed = IOSurfaceGetSeed(surf);
  if (!force && !save_png_path && seed != 0 && seed == prev_seed) {
    CFRelease(surf);
    return true;  // Unchanged frame; zero copy!
  }

  if (IOSurfaceLock(surf, kIOSurfaceLockReadOnly, NULL) != kIOReturnSuccess) {
    CFRelease(surf);
    return false;
  }

  int w = (int)IOSurfaceGetWidth(surf);
  int h = (int)IOSurfaceGetHeight(surf);
  size_t bpr = IOSurfaceGetBytesPerRow(surf);
  const uint8_t *base = (const uint8_t *)IOSurfaceGetBaseAddress(surf);
  OSType pixfmt = IOSurfaceGetPixelFormat(surf);
  bool is_bgra = (pixfmt != 'RGBA');

  bool ok = false;
  if (base && w > 0 && h > 0 && bpr >= (size_t)w * 4u) {
    size_t packed = (size_t)w * (size_t)h * 4u;
    if (save_png_path) {
      ok = apksim_write_png_file(save_png_path, base, w, h, (int)bpr, is_bgra, true);
    } else if (push_to_stream) {
      if (cap->scratch_cap < packed) {
        uint8_t *ns = (uint8_t *)realloc(cap->scratch, packed);
        if (ns) {
          cap->scratch = ns;
          cap->scratch_cap = packed;
        }
      }
      if (cap->scratch && cap->scratch_cap >= packed) {
        for (int y = 0; y < h; y++) {
          uint8_t *d = cap->scratch + (size_t)y * (size_t)w * 4u;
          const uint8_t *s = base + (size_t)y * bpr;
          if (is_bgra) {
            memcpy(d, s, (size_t)w * 4u);
          } else {
            for (int x = 0; x < w; x++, d += 4, s += 4) {
              d[0] = s[2];
              d[1] = s[1];
              d[2] = s[0];
              d[3] = s[3];
            }
          }
        }
        ok = true;
      }
    } else {
      ok = true;
    }
  }

  IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL);
  CFRelease(surf);

  if (ok) {
    pthread_mutex_lock(&cap->lock);
    cap->width = w;
    cap->height = h;
    // Only a pushed frame counts as seen: a `shot` between two ticks must not hide it from the stream.
    if (push_to_stream && cap->surface == seen && seed != prev_seed) {
      cap->last_seed = seed;
      atomic_store(&cap->last_change_ns, apksim_mono_nanos());
    }
    pthread_mutex_unlock(&cap->lock);

    if (push_to_stream && !save_png_path && cap->scratch) {
      apksim_server_push_frame(cap->server, cap->scratch, w, h, w * 4, true);
      atomic_fetch_add(&cap->frames, 1);
    }
  }
  return ok;
}

// Fallback path: `xcrun simctl --set <pool> io <udid> screenshot --type=png <tmp_png>`
// decoded to packed BGRA via ImageIO + CoreGraphics.
static bool capture_from_simctl(ApksimSimCapture *cap, bool push_to_stream, const char *save_png_path) {
  if (!cap->logged_fallback && push_to_stream) {
    cap->logged_fallback = true;
    fprintf(stderr, "[apksim] coresim capture: using simctl io screenshot fallback\n");
    fflush(stderr);
  }

  char tmp_png[256];
  const char *target_png = save_png_path;
  bool is_tmp = false;
  if (!target_png) {
    static _Atomic uint64_t g_shot_seq = 0;
    uint64_t seq = atomic_fetch_add(&g_shot_seq, 1) + 1;
    snprintf(tmp_png, sizeof(tmp_png), "/tmp/apksim-shot-%ld-%llu.png",
             (long)getpid(), (unsigned long long)seq);
    target_png = tmp_png;
    is_tmp = true;
  }

  const char *udid = sim_pool_udid(cap->pool);
  const char *args[] = {"io", udid, "screenshot", "--type=png", target_png, NULL};
  char why[384] = "";
  if (sim_pool_simctl_why(cap->pool, args, SIM_SHOT_MS, NULL, why, sizeof(why)) != 0) {
    if (!push_to_stream) {  // a stream asks many times a second
      fprintf(stderr, "[apksim] coresim: simctl io screenshot failed: %s\n", why);
      fflush(stderr);
    }
    if (is_tmp) unlink(tmp_png);
    return false;
  }

  if (save_png_path) {
    // Still probe dimensions if unknown.
    if (cap->width <= 0 || cap->height <= 0) {
      CFURLRef url = CFURLCreateFromFileSystemRepresentation(
          kCFAllocatorDefault, (const UInt8 *)save_png_path, (CFIndex)strlen(save_png_path), false);
      if (url) {
        CGImageSourceRef src = CGImageSourceCreateWithURL(url, NULL);
        if (src) {
          CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
          if (img) {
            pthread_mutex_lock(&cap->lock);
            cap->width = (int)CGImageGetWidth(img);
            cap->height = (int)CGImageGetHeight(img);
            pthread_mutex_unlock(&cap->lock);
            CGImageRelease(img);
          }
          CFRelease(src);
        }
        CFRelease(url);
      }
    }
    return true;
  }

  // Decode PNG into cap->scratch (packed BGRA) and push to FrameStream.
  bool ok = false;
  CFURLRef url = CFURLCreateFromFileSystemRepresentation(
      kCFAllocatorDefault, (const UInt8 *)tmp_png, (CFIndex)strlen(tmp_png), false);
  if (url) {
    CGImageSourceRef src = CGImageSourceCreateWithURL(url, NULL);
    if (src) {
      CGImageRef img = CGImageSourceCreateImageAtIndex(src, 0, NULL);
      if (img) {
        int w = (int)CGImageGetWidth(img);
        int h = (int)CGImageGetHeight(img);
        size_t packed = (size_t)w * (size_t)h * 4u;
        if (w > 0 && h > 0) {
          if (cap->scratch_cap < packed) {
            uint8_t *ns = (uint8_t *)realloc(cap->scratch, packed);
            if (ns) {
              cap->scratch = ns;
              cap->scratch_cap = packed;
            }
          }
          if (cap->scratch && cap->scratch_cap >= packed) {
            CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            if (!cs) cs = CGColorSpaceCreateDeviceRGB();
            if (cs) {
              CGContextRef ctx = CGBitmapContextCreate(
                  cap->scratch, (size_t)w, (size_t)h, 8, (size_t)w * 4u, cs,
                  kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst);
              if (ctx) {
                CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), img);
                CGContextRelease(ctx);
                pthread_mutex_lock(&cap->lock);
                cap->width = w;
                cap->height = h;
                pthread_mutex_unlock(&cap->lock);
                if (push_to_stream) {
                  apksim_server_push_frame(cap->server, cap->scratch, w, h, w * 4, true);
                  atomic_fetch_add(&cap->frames, 1);
                  atomic_store(&cap->last_change_ns, apksim_mono_nanos());
                }
                ok = true;
              }
              CGColorSpaceRelease(cs);
            }
          }
        }
        CGImageRelease(img);
      }
      CFRelease(src);
    }
    CFRelease(url);
  }
  if (is_tmp) unlink(tmp_png);
  return ok;
}

static void *capture_loop(void *arg) {
  ApksimSimCapture *cap = (ApksimSimCapture *)arg;
  for (;;) {
    bool active = false;
    bool redraw = false;
    int fps = 60;
    bool has_surf = false;

    pthread_mutex_lock(&cap->lock);
    while (cap->running && !cap->streaming && !cap->redraw_pending) {
      pthread_cond_wait(&cap->cond, &cap->lock);
    }
    if (!cap->running) {
      pthread_mutex_unlock(&cap->lock);
      return NULL;
    }
    active = cap->streaming;
    redraw = cap->redraw_pending;
    cap->redraw_pending = false;
    fps = cap->max_fps;
    has_surf = (cap->surface != NULL);
    pthread_mutex_unlock(&cap->lock);

    if (active || redraw) {
      int64_t t0 = apksim_mono_nanos();
      if (has_surf) {
        (void)capture_from_iosurface(cap, redraw, true, NULL);
      } else {
        (void)capture_from_simctl(cap, true, NULL);
      }
      int64_t elapsed_ms = (apksim_mono_nanos() - t0) / 1000000LL;
      // Fallback simctl screenshot is capped around ~6 fps to avoid CPU spikes.
      int eff_fps = has_surf ? fps : (fps < 6 ? fps : 6);
      if (eff_fps < 1) eff_fps = 1;
      int64_t period_ms = 1000LL / eff_fps;
      int64_t sleep_ms = period_ms - elapsed_ms;
      if (sleep_ms > 0) {
        pthread_mutex_lock(&cap->lock);
        if (cap->running && !cap->redraw_pending) {
          struct timespec ts = realtime_plus_ms(sleep_ms);
          pthread_cond_timedwait(&cap->cond, &cap->lock, &ts);
        }
        pthread_mutex_unlock(&cap->lock);
      }
    }
  }
}

ApksimSimCapture *sim_capture_create(ApksimSimPool *pool, ApksimServer *server, int max_fps) {
  if (!pool) return NULL;
  ApksimSimCapture *cap = (ApksimSimCapture *)calloc(1, sizeof(ApksimSimCapture));
  if (!cap) return NULL;
  cap->pool = pool;
  cap->server = server;
  cap->max_fps = (max_fps >= 1 && max_fps <= 120) ? max_fps : 60;
  cap->scale = 3.0;
  cap->running = true;
  atomic_init(&cap->frames, 0);
  atomic_init(&cap->last_change_ns, apksim_mono_nanos());
  pthread_mutex_init(&cap->lock, NULL);
  pthread_cond_init(&cap->cond, NULL);

  pthread_mutex_lock(&g_live_lock);
  g_live = cap;
  pthread_mutex_unlock(&g_live_lock);
  attach_iosurface(cap);

  // If IOSurface wasn't immediately attached, probe initial dimensions once via simctl.
  if (cap->width <= 0 || cap->height <= 0) {
    (void)capture_from_simctl(cap, false, NULL);
  }
  if (cap->width <= 0 || cap->height <= 0) {
    cap->width = 1179;
    cap->height = 2556;
  }

  return cap;
}

void sim_capture_set_server(ApksimSimCapture *cap, ApksimServer *server) {
  if (!cap) return;
  pthread_mutex_lock(&cap->lock);
  cap->server = server;
  pthread_mutex_unlock(&cap->lock);
}

bool sim_capture_start(ApksimSimCapture *cap) {
  if (!cap || cap->thread_started) return false;
  if (pthread_create(&cap->thread, NULL, capture_loop, cap) != 0) return false;
  cap->thread_started = true;
  return true;
}

void sim_capture_set_streaming(ApksimSimCapture *cap, bool active) {
  if (!cap) return;
  pthread_mutex_lock(&cap->lock);
  cap->streaming = active;
  if (active) cap->redraw_pending = true;
  pthread_cond_broadcast(&cap->cond);
  pthread_mutex_unlock(&cap->lock);
}

void sim_capture_request_redraw(ApksimSimCapture *cap) {
  if (!cap) return;
  pthread_mutex_lock(&cap->lock);
  cap->redraw_pending = true;
  pthread_cond_broadcast(&cap->cond);
  pthread_mutex_unlock(&cap->lock);
}

void sim_capture_set_max_fps(ApksimSimCapture *cap, int max_fps) {
  if (!cap) return;
  if (max_fps < 1) max_fps = 1;
  if (max_fps > 120) max_fps = 120;
  pthread_mutex_lock(&cap->lock);
  cap->max_fps = max_fps;
  pthread_cond_broadcast(&cap->cond);
  pthread_mutex_unlock(&cap->lock);
}

int sim_capture_max_fps(const ApksimSimCapture *cap) {
  if (!cap) return 60;
  ApksimSimCapture *m = (ApksimSimCapture *)cap;
  pthread_mutex_lock(&m->lock);
  int v = m->max_fps;
  pthread_mutex_unlock(&m->lock);
  return v;
}

bool sim_capture_shot(ApksimSimCapture *cap, const char *out_png_path) {
  if (!cap || !out_png_path || !out_png_path[0]) return false;
  pthread_mutex_lock(&cap->lock);
  bool has_surf = (cap->surface != NULL);
  pthread_mutex_unlock(&cap->lock);
  if (has_surf && capture_from_iosurface(cap, true, false, out_png_path)) {
    return true;
  }
  return capture_from_simctl(cap, false, out_png_path);
}

// The pixels of a `simctl io screenshot`, for the caller to free; NULL when there is none. The buffer is not
// cap->scratch, which belongs to the capture thread.
static uint8_t *screenshot_pixels(ApksimSimCapture *cap, size_t *out_len) {
  char png[] = "/tmp/apksim-settle-XXXXXX";
  int fd = mkstemp(png);
  if (fd < 0) return NULL;
  close(fd);
  uint8_t *pixels = NULL;
  if (capture_from_simctl(cap, false, png)) {
    CFURLRef url = CFURLCreateFromFileSystemRepresentation(
        kCFAllocatorDefault, (const UInt8 *)png, (CFIndex)strlen(png), false);
    CGImageSourceRef src = url ? CGImageSourceCreateWithURL(url, NULL) : NULL;
    CGImageRef img = src ? CGImageSourceCreateImageAtIndex(src, 0, NULL) : NULL;
    CGColorSpaceRef cs = img ? CGColorSpaceCreateDeviceRGB() : NULL;
    if (cs) {
      size_t w = CGImageGetWidth(img);
      size_t h = CGImageGetHeight(img);
      pixels = (uint8_t *)calloc(h, w * 4u);
      CGContextRef ctx = pixels ? CGBitmapContextCreate(pixels, w, h, 8, w * 4u, cs,
                                                        kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst)
                                : NULL;
      if (ctx) {
        CGContextDrawImage(ctx, CGRectMake(0, 0, (CGFloat)w, (CGFloat)h), img);
        CGContextRelease(ctx);
        *out_len = w * h * 4u;
      } else {
        free(pixels);
        pixels = NULL;
      }
      CGColorSpaceRelease(cs);
    }
    if (img) CGImageRelease(img);
    if (src) CFRelease(src);
    if (url) CFRelease(url);
  }
  unlink(png);
  return pixels;
}

bool sim_capture_wait_settle(ApksimSimCapture *cap, int max_ms, int quiet_ms) {
  if (!cap) return true;
  if (max_ms <= 0) max_ms = 5000;
  if (quiet_ms <= 0) quiet_ms = 250;

  int64_t start = apksim_mono_nanos();
  int64_t deadline = start + (int64_t)max_ms * 1000000LL;
  int64_t quiet_ns = (int64_t)quiet_ms * 1000000LL;

  const void *seen_surf = NULL;
  uint32_t seen_seed = 0;
  int64_t quiet_since = start;
  for (;;) {
    // Looked up each time: after a surface change the old one never updates again.
    pthread_mutex_lock(&cap->lock);
    const void *surf = cap->surface;
    uint32_t cur_seed = surf ? IOSurfaceGetSeed(cap->surface) : 0;
    pthread_mutex_unlock(&cap->lock);
    if (!surf) break;

    int64_t now = apksim_mono_nanos();
    if (surf != seen_surf || cur_seed != seen_seed) {
      seen_surf = surf;
      seen_seed = cur_seed;
      quiet_since = now;
    } else if (now - quiet_since >= quiet_ns) {
      return true;
    }
    if (now >= deadline) return false;
    usleep(16000);
  }

  // Without a live IOSurface: until two screenshots with quiet_ms between them are the same. There are always two, so
  // that a short max_ms still tells a still screen from a moving one.
  int wait_ms = quiet_ms < max_ms ? quiet_ms : max_ms;
  size_t last_len = 0;
  uint8_t *last = screenshot_pixels(cap, &last_len);
  bool settled = false;
  while (last && !settled) {
    usleep((useconds_t)wait_ms * 1000u);
    size_t len = 0;
    uint8_t *now = screenshot_pixels(cap, &len);
    settled = now && len == last_len && memcmp(now, last, len) == 0;
    free(last);
    last = now;
    last_len = len;
    if (apksim_mono_nanos() >= deadline) break;
  }
  free(last);
  return settled;
}

int sim_capture_width(const ApksimSimCapture *cap) {
  if (!cap) return 0;
  ApksimSimCapture *m = (ApksimSimCapture *)cap;
  pthread_mutex_lock(&m->lock);
  int v = m->width;
  pthread_mutex_unlock(&m->lock);
  return v;
}

int sim_capture_height(const ApksimSimCapture *cap) {
  if (!cap) return 0;
  ApksimSimCapture *m = (ApksimSimCapture *)cap;
  pthread_mutex_lock(&m->lock);
  int v = m->height;
  pthread_mutex_unlock(&m->lock);
  return v;
}

double sim_capture_scale(const ApksimSimCapture *cap) {
  return cap ? cap->scale : 3.0;
}

uint64_t sim_capture_frame_count(const ApksimSimCapture *cap) {
  return cap ? atomic_load(&cap->frames) : 0;
}

bool sim_capture_using_iosurface(const ApksimSimCapture *cap) {
  if (!cap) return false;
  ApksimSimCapture *m = (ApksimSimCapture *)cap;
  pthread_mutex_lock(&m->lock);
  bool v = m->iosurface_attached;
  pthread_mutex_unlock(&m->lock);
  return v;
}

void sim_capture_stop(ApksimSimCapture *cap) {
  if (!cap) return;
  pthread_mutex_lock(&cap->lock);
  cap->running = false;
  pthread_cond_broadcast(&cap->cond);
  pthread_mutex_unlock(&cap->lock);

  if (cap->thread_started) {
    pthread_join(cap->thread, NULL);
    cap->thread_started = false;
  }
}

void sim_capture_destroy(ApksimSimCapture *cap) {
  if (!cap) return;
  sim_capture_stop(cap);
  pthread_mutex_lock(&g_live_lock);
  if (g_live == cap) g_live = NULL;
  pthread_mutex_unlock(&g_live_lock);

  @autoreleasepool {
    if (cap->renderable_cf && cap->cb_uuid_cf) {
      id<ApksimSimDisplayRenderableProto> target = (__bridge id<ApksimSimDisplayRenderableProto>)cap->renderable_cf;
      NSUUID *uuid = (__bridge NSUUID *)cap->cb_uuid_cf;
      if ([target respondsToSelector:@selector(unregisterCallbackWithUUID:)]) {
        [target unregisterCallbackWithUUID:uuid];
      }
    }
    if (cap->renderable_cf) CFRelease(cap->renderable_cf);
    if (cap->cb_uuid_cf) CFRelease(cap->cb_uuid_cf);
  }

  if (cap->surface) CFRelease(cap->surface);
  if (cap->simkit_dl) dlclose(cap->simkit_dl);
  free(cap->scratch);
  pthread_cond_destroy(&cap->cond);
  pthread_mutex_destroy(&cap->lock);
  free(cap);
}
