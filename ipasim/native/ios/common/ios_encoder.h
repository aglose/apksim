// Shared H.264, JPEG and PNG encoder for iOS runners: ios_encoder.m (VideoToolbox and Core Graphics) on macOS and Mac
// Catalyst, ios_encoder_linux.c (JPEG and PNG only, needs zlib) elsewhere. Pure C header.
#ifndef APKSIM_IOS_ENCODER_H
#define APKSIM_IOS_ENCODER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ApksimH264Encoder ApksimH264Encoder;

// Owned byte buffer allocated with malloc(); release with apksim_buf_free().
typedef struct {
  uint8_t *data;
  size_t len;
} ApksimBuf;

void apksim_buf_free(ApksimBuf *buf);

// Returns true if VideoToolbox H.264 encoding works on this host (never outside macOS).
bool apksim_h264_available(void);

// Opens a VideoToolbox H.264 session for width x height (rounded down to even
// dimensions, minimum 2x2) at bitrate_kbps (clamped to 100..100000).
// Returns NULL on failure.
ApksimH264Encoder *apksim_h264_open(int width, int height, int bitrate_kbps);

// Actual even dimensions used by the open H.264 session.
int apksim_h264_width(const ApksimH264Encoder *enc);
int apksim_h264_height(const ApksimH264Encoder *enc);

// Updates average bitrate in place (100..100000 kbps). Returns true on success.
bool apksim_h264_set_bitrate(ApksimH264Encoder *enc, int bitrate_kbps);

// Encodes one frame of BGRA (bgra=true) or RGBA (bgra=false) pixels with row
// stride >= width * 4. Writes [keyframe_flag (1 or 0)] + Annex B NAL units
// (with SPS/PPS prepended to keyframes) into out_buf and returns true.
bool apksim_h264_encode(ApksimH264Encoder *enc,
                        const uint8_t *pixels,
                        int stride,
                        bool bgra,
                        int64_t pts_micros,
                        bool force_keyframe,
                        ApksimBuf *out_buf);

void apksim_h264_close(ApksimH264Encoder *enc);

// Encodes BGRA (or RGBA when bgra=false) pixels to JPEG at quality (10..100).
bool apksim_encode_jpeg(const uint8_t *pixels,
                        int width,
                        int height,
                        int stride,
                        bool bgra,
                        int quality,
                        ApksimBuf *out_buf);

// Encodes BGRA (or RGBA when bgra=false) pixels to PNG.
// When opaque is true, strips alpha (RGB PNG, matching FrameStream Stills).
// When prefix_byte >= 0 (e.g. 2 for FrameStream settled still frames), that
// byte is placed at out_buf->data[0] immediately before the PNG bytes.
bool apksim_encode_png(const uint8_t *pixels,
                       int width,
                       int height,
                       int stride,
                       bool bgra,
                       bool opaque,
                       int prefix_byte,
                       ApksimBuf *out_buf);

// Encodes pixels to PNG and writes atomically (tmp + rename) to path.
bool apksim_write_png_file(const char *path,
                           const uint8_t *pixels,
                           int width,
                           int height,
                           int stride,
                           bool bgra,
                           bool opaque);

// Whole-factor k (2..16) box downscale of BGRA pixels matching FrameStream.scaleBgra.
// dst must hold at least tw * th * 4 bytes, with tw <= w / k and th <= h / k.
void apksim_scale_bgra(const uint8_t *src,
                       int w,
                       int h,
                       uint8_t *dst,
                       int tw,
                       int th,
                       int k);

#ifdef __cplusplus
}
#endif

#endif  // APKSIM_IOS_ENCODER_H
