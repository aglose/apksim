// Shared VideoToolbox H.264 and CoreGraphics JPEG/PNG encoder for iOS runners.
// Adapts native/h264enc.m for direct native callers (apksim-ios-coresim and
// libapksim_ios_shim.dylib) using only macOS + Mac Catalyst compatible frameworks.
#import "ios_encoder.h"

#import <CoreFoundation/CoreFoundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/ImageIO.h>
#import <VideoToolbox/VideoToolbox.h>

#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// A low-latency session opened here and failed its first frame (seen in macOS VMs):
// fall back to ordinary VideoToolbox sessions for the rest of this process.
static _Atomic int g_low_latency_fails = 0;

struct ApksimH264Encoder {
  VTCompressionSessionRef session;
  int w;
  int h;
  int kbps;
  int low_latency;
  int delivered;
  uint8_t *out;  // [0] keyframe flag, then Annex B
  size_t out_len;
  size_t out_cap;
  int ok;
};

void apksim_buf_free(ApksimBuf *buf) {
  if (!buf) return;
  free(buf->data);
  buf->data = NULL;
  buf->len = 0;
}

static int encoder_append(ApksimH264Encoder *e, const void *p, size_t n) {
  if (n == 0) return 1;
  if (e->out_len > SIZE_MAX - n) return 0;
  if (e->out_len + n > e->out_cap) {
    size_t cap = e->out_cap ? e->out_cap : (1u << 16);
    while (cap < e->out_len + n) {
      if (cap > SIZE_MAX / 2) {
        cap = e->out_len + n;
        break;
      }
      cap *= 2;
    }
    uint8_t *grown = (uint8_t *)realloc(e->out, cap);
    if (!grown) return 0;
    e->out = grown;
    e->out_cap = cap;
  }
  memcpy(e->out + e->out_len, p, n);
  e->out_len += n;
  return 1;
}

static const uint8_t kAnnexBStart[4] = {0, 0, 0, 1};

static void on_encoded(void *ref,
                       void *frame_ref,
                       OSStatus status,
                       VTEncodeInfoFlags flags,
                       CMSampleBufferRef sample) {
  (void)frame_ref;
  (void)flags;
  ApksimH264Encoder *e = (ApksimH264Encoder *)ref;
  if (!e || status != noErr || !sample || !CMSampleBufferDataIsReady(sample)) return;

  int key = 1;
  CFArrayRef attachments = CMSampleBufferGetSampleAttachmentsArray(sample, false);
  if (attachments && CFArrayGetCount(attachments) > 0) {
    CFDictionaryRef a = (CFDictionaryRef)CFArrayGetValueAtIndex(attachments, 0);
    if (a) {
      key = !CFDictionaryContainsKey(a, kCMSampleAttachmentKey_NotSync);
    }
  }

  e->out_len = 0;
  uint8_t flag = (uint8_t)(key ? 1 : 0);
  if (!encoder_append(e, &flag, 1)) return;

  if (key) {
    CMFormatDescriptionRef fmt = CMSampleBufferGetFormatDescription(sample);
    if (fmt) {
      size_t count = 0;
      CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, 0, NULL, NULL, &count, NULL);
      for (size_t i = 0; i < count; i++) {
        const uint8_t *set = NULL;
        size_t len = 0;
        if (CMVideoFormatDescriptionGetH264ParameterSetAtIndex(fmt, i, &set, &len, NULL, NULL) != noErr) {
          continue;
        }
        if (!encoder_append(e, kAnnexBStart, 4) || !encoder_append(e, set, len)) return;
      }
    }
  }

  CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
  if (!block) return;

  size_t length_at_offset = 0;
  size_t total = 0;
  char *data = NULL;
  uint8_t *heap_copy = NULL;
  if (CMBlockBufferGetDataPointer(block, 0, &length_at_offset, &total, &data) != noErr || total == 0) {
    return;
  }
  const uint8_t *bytes = (const uint8_t *)data;
  if (length_at_offset < total) {
    heap_copy = (uint8_t *)malloc(total);
    if (!heap_copy) return;
    if (CMBlockBufferCopyDataBytes(block, 0, total, heap_copy) != noErr) {
      free(heap_copy);
      return;
    }
    bytes = heap_copy;
  }

  // AVCC: 4-byte big-endian length prefix before each NAL unit.
  for (size_t at = 0; at + 4 <= total;) {
    uint32_t nal_len = ((uint32_t)bytes[at] << 24) |
                       ((uint32_t)bytes[at + 1] << 16) |
                       ((uint32_t)bytes[at + 2] << 8) |
                       (uint32_t)bytes[at + 3];
    at += 4;
    if (nal_len > total - at) break;
    if (!encoder_append(e, kAnnexBStart, 4) || !encoder_append(e, bytes + at, nal_len)) {
      free(heap_copy);
      return;
    }
    at += nal_len;
  }
  free(heap_copy);
  e->ok = 1;
}

static void set_vt_int(VTCompressionSessionRef s, CFStringRef key, int v) {
  CFNumberRef n = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &v);
  if (n) {
    VTSessionSetProperty(s, key, n);
    CFRelease(n);
  }
}

static OSStatus open_session(ApksimH264Encoder *e, int low_latency) {
  CFDictionaryRef spec = NULL;
  if (low_latency) {
    const void *spec_keys[] = {kVTVideoEncoderSpecification_EnableLowLatencyRateControl};
    const void *spec_vals[] = {kCFBooleanTrue};
    spec = CFDictionaryCreate(kCFAllocatorDefault, spec_keys, spec_vals, 1,
                              &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  }

  int fmt = (int)kCVPixelFormatType_32BGRA;
  CFNumberRef fmt_num = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &fmt);
  const void *pb_keys[] = {kCVPixelBufferPixelFormatTypeKey};
  const void *pb_vals[] = {fmt_num};
  CFDictionaryRef pb = CFDictionaryCreate(kCFAllocatorDefault, pb_keys, pb_vals, 1,
                                          &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);

  VTCompressionSessionRef session = NULL;
  OSStatus s = VTCompressionSessionCreate(kCFAllocatorDefault, e->w, e->h, kCMVideoCodecType_H264,
                                          spec, pb, kCFAllocatorDefault, on_encoded, e, &session);
  if (spec) CFRelease(spec);
  if (pb) CFRelease(pb);
  if (fmt_num) CFRelease(fmt_num);
  if (s != noErr || !session) return s != noErr ? s : -1;

  e->session = session;
  e->low_latency = low_latency;
  e->delivered = 0;

  VTSessionSetProperty(session, kVTCompressionPropertyKey_RealTime, kCFBooleanTrue);
  VTSessionSetProperty(session, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);
  VTSessionSetProperty(session, kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_High_AutoLevel);
  set_vt_int(session, kVTCompressionPropertyKey_AverageBitRate, e->kbps * 1000);
  // Keyframes only when requested (new subscriber, decoder reset, size change).
  set_vt_int(session, kVTCompressionPropertyKey_MaxKeyFrameInterval, 0x7fffffff);
  set_vt_int(session, kVTCompressionPropertyKey_ExpectedFrameRate, 60);
  // BT.709 VUI so browsers decode colors consistently with Android FrameStream.
  VTSessionSetProperty(session, kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2);
  VTSessionSetProperty(session, kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2);
  VTSessionSetProperty(session, kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2);
  VTCompressionSessionPrepareToEncodeFrames(session);
  return noErr;
}

static void close_session(ApksimH264Encoder *e) {
  if (!e || !e->session) return;
  VTCompressionSessionCompleteFrames(e->session, kCMTimeInvalid);
  VTCompressionSessionInvalidate(e->session);
  CFRelease(e->session);
  e->session = NULL;
}

static int encode_pixel_buffer(ApksimH264Encoder *e, CVPixelBufferRef buf, int64_t micros, bool key) {
  CFDictionaryRef props = NULL;
  if (key) {
    const void *k[] = {kVTEncodeFrameOptionKey_ForceKeyFrame};
    const void *v[] = {kCFBooleanTrue};
    props = CFDictionaryCreate(kCFAllocatorDefault, k, v, 1,
                               &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  }
  e->ok = 0;
  CMTime pts = CMTimeMake(micros, 1000000);
  OSStatus s = VTCompressionSessionEncodeFrame(e->session, buf, pts, kCMTimeInvalid, props, NULL, NULL);
  if (props) CFRelease(props);
  if (s != noErr) return 0;
  VTCompressionSessionCompleteFrames(e->session, pts);
  if (e->ok) e->delivered = 1;
  return e->ok;
}

bool apksim_h264_available(void) {
  static _Atomic int cached = -1;
  int v = atomic_load(&cached);
  if (v >= 0) return v != 0;

  ApksimH264Encoder *probe = apksim_h264_open(64, 64, 1000);
  int works = 0;
  if (probe) {
    uint8_t *zeros = (uint8_t *)calloc(64u * 64u * 4u, 1);
    if (zeros) {
      ApksimBuf tmp = {NULL, 0};
      if (apksim_h264_encode(probe, zeros, 64 * 4, true, 0, true, &tmp)) {
        works = (tmp.len > 1) ? 1 : 0;
        apksim_buf_free(&tmp);
      }
      free(zeros);
    }
    apksim_h264_close(probe);
  }
  atomic_store(&cached, works);
  return works != 0;
}

ApksimH264Encoder *apksim_h264_open(int width, int height, int bitrate_kbps) {
  int ew = width & ~1;
  int eh = height & ~1;
  if (ew < 2 || eh < 2) return NULL;
  if (bitrate_kbps < 100) bitrate_kbps = 100;
  if (bitrate_kbps > 100000) bitrate_kbps = 100000;

  ApksimH264Encoder *e = (ApksimH264Encoder *)calloc(1, sizeof(ApksimH264Encoder));
  if (!e) return NULL;
  e->w = ew;
  e->h = eh;
  e->kbps = bitrate_kbps;

  if ((atomic_load(&g_low_latency_fails) || open_session(e, 1) != noErr) && open_session(e, 0) != noErr) {
    free(e);
    return NULL;
  }
  return e;
}

int apksim_h264_width(const ApksimH264Encoder *enc) {
  return enc ? enc->w : 0;
}

int apksim_h264_height(const ApksimH264Encoder *enc) {
  return enc ? enc->h : 0;
}

bool apksim_h264_set_bitrate(ApksimH264Encoder *enc, int bitrate_kbps) {
  if (!enc || !enc->session || bitrate_kbps < 100 || bitrate_kbps > 100000) return false;
  int bps = bitrate_kbps * 1000;
  CFNumberRef n = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &bps);
  if (!n) return false;
  OSStatus s = VTSessionSetProperty(enc->session, kVTCompressionPropertyKey_AverageBitRate, n);
  CFRelease(n);
  if (s != noErr) return false;
  enc->kbps = bitrate_kbps;
  return true;
}

bool apksim_h264_encode(ApksimH264Encoder *enc,
                        const uint8_t *pixels,
                        int stride,
                        bool bgra,
                        int64_t pts_micros,
                        bool force_keyframe,
                        ApksimBuf *out_buf) {
  if (!enc || !enc->session || !pixels || !out_buf || stride < enc->w * 4) return false;
  out_buf->data = NULL;
  out_buf->len = 0;

  CVPixelBufferPoolRef pool = VTCompressionSessionGetPixelBufferPool(enc->session);
  CVPixelBufferRef buf = NULL;
  if (!pool || CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &buf) != kCVReturnSuccess || !buf) {
    return false;
  }

  CVPixelBufferLockBaseAddress(buf, 0);
  uint8_t *dst = (uint8_t *)CVPixelBufferGetBaseAddress(buf);
  size_t dst_stride = CVPixelBufferGetBytesPerRow(buf);
  for (int y = 0; y < enc->h; y++) {
    uint8_t *d = dst + (size_t)y * dst_stride;
    const uint8_t *s = pixels + (size_t)y * (size_t)stride;
    if (bgra) {
      memcpy(d, s, (size_t)enc->w * 4u);
    } else {
      for (int x = 0; x < enc->w; x++, d += 4, s += 4) {
        d[0] = s[2];
        d[1] = s[1];
        d[2] = s[0];
        d[3] = s[3];
      }
    }
  }
  CVPixelBufferUnlockBaseAddress(buf, 0);

  int ok = encode_pixel_buffer(enc, buf, pts_micros, force_keyframe);
  if (!ok && enc->low_latency && !enc->delivered) {
    close_session(enc);
    if (open_session(enc, 0) == noErr) {
      ok = encode_pixel_buffer(enc, buf, pts_micros, true);
      if (ok) atomic_store(&g_low_latency_fails, 1);
    }
  }
  CVPixelBufferRelease(buf);

  if (!ok || enc->out_len == 0) return false;
  uint8_t *copy = (uint8_t *)malloc(enc->out_len);
  if (!copy) return false;
  memcpy(copy, enc->out, enc->out_len);
  out_buf->data = copy;
  out_buf->len = enc->out_len;
  return true;
}

void apksim_h264_close(ApksimH264Encoder *enc) {
  if (!enc) return;
  close_session(enc);
  free(enc->out);
  free(enc);
}

static CGImageRef create_cg_image(const uint8_t *pixels,
                                  int width,
                                  int height,
                                  int stride,
                                  bool bgra,
                                  bool opaque) {
  if (!pixels || width <= 0 || height <= 0 || stride < width * 4) return NULL;
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  if (!cs) cs = CGColorSpaceCreateDeviceRGB();
  if (!cs) return NULL;

  size_t total = (size_t)stride * (size_t)height;
  CGDataProviderRef provider = CGDataProviderCreateWithData(NULL, pixels, total, NULL);
  if (!provider) {
    CGColorSpaceRelease(cs);
    return NULL;
  }

  CGBitmapInfo info;
  if (bgra) {
    info = kCGBitmapByteOrder32Little | (opaque ? kCGImageAlphaNoneSkipFirst : kCGImageAlphaPremultipliedFirst);
  } else {
    info = kCGBitmapByteOrder32Big | (opaque ? kCGImageAlphaNoneSkipLast : kCGImageAlphaPremultipliedLast);
  }

  CGImageRef img = CGImageCreate((size_t)width, (size_t)height, 8, 32, (size_t)stride,
                                 cs, info, provider, NULL, false, kCGRenderingIntentDefault);
  CGDataProviderRelease(provider);
  CGColorSpaceRelease(cs);
  return img;
}

static bool encode_image_common(const uint8_t *pixels,
                                int width,
                                int height,
                                int stride,
                                bool bgra,
                                bool opaque,
                                CFStringRef uti,
                                CFDictionaryRef props,
                                int prefix_byte,
                                ApksimBuf *out_buf) {
  if (!out_buf) return false;
  out_buf->data = NULL;
  out_buf->len = 0;

  CGImageRef img = create_cg_image(pixels, width, height, stride, bgra, opaque);
  if (!img) return false;

  CFMutableDataRef data = CFDataCreateMutable(kCFAllocatorDefault, 0);
  if (!data) {
    CGImageRelease(img);
    return false;
  }

  CGImageDestinationRef dest = CGImageDestinationCreateWithData(data, uti, 1, NULL);
  if (!dest) {
    CFRelease(data);
    CGImageRelease(img);
    return false;
  }

  CGImageDestinationAddImage(dest, img, props);
  bool ok = CGImageDestinationFinalize(dest);
  CFRelease(dest);
  CGImageRelease(img);

  if (!ok) {
    CFRelease(data);
    return false;
  }

  CFIndex len = CFDataGetLength(data);
  if (len <= 0) {
    CFRelease(data);
    return false;
  }

  size_t prefix_len = (prefix_byte >= 0) ? 1u : 0u;
  uint8_t *buf = (uint8_t *)malloc(prefix_len + (size_t)len);
  if (!buf) {
    CFRelease(data);
    return false;
  }
  if (prefix_len) buf[0] = (uint8_t)(prefix_byte & 0xff);
  memcpy(buf + prefix_len, CFDataGetBytePtr(data), (size_t)len);
  CFRelease(data);

  out_buf->data = buf;
  out_buf->len = prefix_len + (size_t)len;
  return true;
}

bool apksim_encode_jpeg(const uint8_t *pixels,
                        int width,
                        int height,
                        int stride,
                        bool bgra,
                        int quality,
                        ApksimBuf *out_buf) {
  if (quality < 10) quality = 10;
  if (quality > 100) quality = 100;
  double q = (double)quality / 100.0;
  CFNumberRef qnum = CFNumberCreate(kCFAllocatorDefault, kCFNumberDoubleType, &q);
  CFDictionaryRef props = NULL;
  if (qnum) {
    const void *k[] = {kCGImageDestinationLossyCompressionQuality};
    const void *v[] = {qnum};
    props = CFDictionaryCreate(kCFAllocatorDefault, k, v, 1,
                               &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
  }
  bool ok = encode_image_common(pixels, width, height, stride, bgra, true,
                                CFSTR("public.jpeg"), props, -1, out_buf);
  if (props) CFRelease(props);
  if (qnum) CFRelease(qnum);
  return ok;
}

bool apksim_encode_png(const uint8_t *pixels,
                       int width,
                       int height,
                       int stride,
                       bool bgra,
                       bool opaque,
                       int prefix_byte,
                       ApksimBuf *out_buf) {
  return encode_image_common(pixels, width, height, stride, bgra, opaque,
                             CFSTR("public.png"), NULL, prefix_byte, out_buf);
}

bool apksim_write_png_file(const char *path,
                           const uint8_t *pixels,
                           int width,
                           int height,
                           int stride,
                           bool bgra,
                           bool opaque) {
  if (!path || !*path) return false;
  ApksimBuf png = {NULL, 0};
  if (!apksim_encode_png(pixels, width, height, stride, bgra, opaque, -1, &png)) return false;

  static _Atomic uint64_t g_png_seq = 0;
  uint64_t seq = atomic_fetch_add(&g_png_seq, 1) + 1;
  char tmp_path[1120];
  int n = snprintf(tmp_path, sizeof(tmp_path), "%s.tmp.%ld.%llu",
                   path, (long)getpid(), (unsigned long long)seq);
  if (n < 0 || (size_t)n >= sizeof(tmp_path)) {
    apksim_buf_free(&png);
    return false;
  }

  int fd = open(tmp_path, O_WRONLY | O_CREAT | O_TRUNC, 0644);
  if (fd < 0) {
    apksim_buf_free(&png);
    return false;
  }

  size_t written = 0;
  bool ok = true;
  while (written < png.len) {
    ssize_t w = write(fd, png.data + written, png.len - written);
    if (w < 0) {
      if (errno == EINTR) continue;
      ok = false;
      break;
    }
    written += (size_t)w;
  }
  if (close(fd) != 0) ok = false;
  apksim_buf_free(&png);

  if (!ok) {
    unlink(tmp_path);
    return false;
  }
  if (rename(tmp_path, path) != 0) {
    unlink(tmp_path);
    return false;
  }
  return true;
}

static inline uint32_t read_u32_le(const uint8_t *p) {
  return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

static inline void write_u32_le(uint8_t *p, uint32_t v) {
  p[0] = (uint8_t)(v & 0xffu);
  p[1] = (uint8_t)((v >> 8) & 0xffu);
  p[2] = (uint8_t)((v >> 16) & 0xffu);
  p[3] = (uint8_t)((v >> 24) & 0xffu);
}

void apksim_scale_bgra(const uint8_t *src,
                       int w,
                       int h,
                       uint8_t *dst,
                       int tw,
                       int th,
                       int k) {
  if (!src || !dst || w <= 0 || h <= 0 || tw <= 0 || th <= 0 || k < 2 || k > 16) return;
  if (tw * k > w || th * k > h) return;

  const size_t stride = (size_t)w * 4u;
  const uint32_t n = (uint32_t)(k * k);
  const uint32_t half = n / 2u;
  const uint32_t add = half | (half << 16);
  const int pow2 = (k & (k - 1)) == 0;
  unsigned int shift = 0;
  if (pow2) {
    uint32_t tmp = n;
    while (tmp > 1u) {
      tmp >>= 1;
      shift++;
    }
  }

  for (int y = 0; y < th; y++) {
    size_t row = (size_t)(y * k) * stride;
    uint8_t *o = dst + (size_t)y * (size_t)tw * 4u;
    if (k == 2) {
      const uint8_t *r0 = src + row;
      const uint8_t *r1 = src + row + stride;
      for (int x = 0; x < tw; x++, r0 += 8, r1 += 8, o += 4) {
        uint32_t p0 = read_u32_le(r0);
        uint32_t p1 = read_u32_le(r0 + 4);
        uint32_t p2 = read_u32_le(r1);
        uint32_t p3 = read_u32_le(r1 + 4);
        uint32_t lo = (p0 & 0x00FF00FFu) + (p1 & 0x00FF00FFu) +
                      (p2 & 0x00FF00FFu) + (p3 & 0x00FF00FFu) + 0x00020002u;
        uint32_t hi = ((p0 >> 8) & 0x00FF00FFu) + ((p1 >> 8) & 0x00FF00FFu) +
                      ((p2 >> 8) & 0x00FF00FFu) + ((p3 >> 8) & 0x00FF00FFu) + 0x00020002u;
        write_u32_le(o, ((lo >> 2) & 0x00FF00FFu) | ((hi << 6) & 0xFF00FF00u));
      }
      continue;
    }
    for (int x = 0; x < tw; x++, o += 4) {
      uint32_t lo = add;
      uint32_t hi = add;
      const uint8_t *r = src + row + (size_t)(x * k) * 4u;
      for (int yy = 0; yy < k; yy++, r += stride) {
        const uint8_t *p = r;
        for (int xx = 0; xx < k; xx++, p += 4) {
          uint32_t px = read_u32_le(p);
          lo += px & 0x00FF00FFu;
          hi += (px >> 8) & 0x00FF00FFu;
        }
      }
      uint32_t b = pow2 ? ((lo & 0xFFFFu) >> shift) : ((lo & 0xFFFFu) / n);
      uint32_t red = pow2 ? ((lo >> 16) >> shift) : ((lo >> 16) / n);
      uint32_t g = pow2 ? ((hi & 0xFFFFu) >> shift) : ((hi & 0xFFFFu) / n);
      uint32_t a = pow2 ? ((hi >> 16) >> shift) : ((hi >> 16) / n);
      write_u32_le(o, b | (g << 8) | (red << 16) | (a << 24));
    }
  }
}
