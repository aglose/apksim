// Internal vtable for Linux H.264 encoder backends compiled into libh264enc.so.
// Each backend lives in its own translation unit (wels/codec_api.h and x264.h both define NAL_* enums)
// and loads its shared library at run time with dlopen so libh264enc.so links none of them.
#ifndef APKSIM_H264ENC_BACKEND_H
#define APKSIM_H264ENC_BACKEND_H

#include <stddef.h>
#include <stdint.h>

// What a stream says its colours are (its VUI), as ISO/IEC 23091-2 (H.273) numbers; 2 is unspecified.
typedef struct {
  int primaries, transfer, matrix, fullRange;
} H264Colour;

typedef struct {
  const char *name;
  int profiles;  // H264Encoder's bits: what a stream of this one is (1 constrained baseline, 2 baseline, 4 main, 8 high)
  int (*available)(void);
  void *(*open)(int w, int h, int kbps, const H264Colour *colour);
  int (*setBitrate)(void *ctx, int kbps);
  // Encodes I420 pixels (w*h Y, then (w/2)*(h/2) U and V) into *out (*outCap grown as needed):
  // out[0] = 1 for IDR keyframe, 0 for delta, followed by Annex B access unit (SPS+PPS before every IDR).
  // Returns total length (> 1), or 0 on failure.
  size_t (*encode)(void *ctx, const uint8_t *yuv, int w, int h, long long micros, int key,
                   uint8_t **out, size_t *outCap);
  void (*close)(void *ctx);
} H264Backend;

#ifdef APKSIM_WITH_X264
__attribute__((visibility("hidden"))) extern const H264Backend H264_BACKEND_X264;
#endif

#endif
