// Opt-in libx264 H.264 High Profile backend for Linux (`--build-arg ENABLE_X264=1` in docker/Dockerfile).
// Kept out of the public Apache-2.0 image (libx264 is GPL); compiled only when APKSIM_WITH_X264 is defined and
// opened at run time with dlopen. Uses High Profile (CABAC, 8x8dct), superfast + zerolatency, sliced multi-threading,
// CRF 20 with VBV maxrate = kbps, and live x264_encoder_reconfig for adaptive bitrate without keyframes.
#ifdef APKSIM_WITH_X264

#include "h264enc_backend.h"
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <x264.h>

#define X264_STR2(x) #x
#define X264_STR(x) X264_STR2(x)

typedef int (*ParamDefaultPresetFn)(x264_param_t *, const char *, const char *);
typedef int (*ParamApplyProfileFn)(x264_param_t *, const char *);
typedef void (*PictureInitFn)(x264_picture_t *);
typedef x264_t *(*EncoderOpenFn)(x264_param_t *);
typedef void (*EncoderParametersFn)(x264_t *, x264_param_t *);
typedef int (*EncoderReconfigFn)(x264_t *, x264_param_t *);
typedef int (*EncoderEncodeFn)(x264_t *, x264_nal_t **, int *, x264_picture_t *, x264_picture_t *);
typedef void (*EncoderCloseFn)(x264_t *);

static struct {
  int loaded;
  ParamDefaultPresetFn paramDefaultPreset;
  ParamApplyProfileFn paramApplyProfile;
  PictureInitFn pictureInit;
  EncoderOpenFn encoderOpen;
  EncoderParametersFn encoderParameters;
  EncoderReconfigFn encoderReconfig;
  EncoderEncodeFn encoderEncode;
  EncoderCloseFn encoderClose;
} x264Api;
static pthread_once_t x264Once = PTHREAD_ONCE_INIT;

static void x264LoadOnce(void) {
  const char *openSym = "x264_encoder_open_" X264_STR(X264_BUILD);
  const char *names[] = {
    "libx264.so." X264_STR(X264_BUILD),
    "libx264.so.164",
    "libx264.so.165",
    "libx264.so.163",
    "libx264.so",
  };
  for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
    void *lib = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
    if (!lib) continue;
    ParamDefaultPresetFn pdp = (ParamDefaultPresetFn)dlsym(lib, "x264_param_default_preset");
    ParamApplyProfileFn pap = (ParamApplyProfileFn)dlsym(lib, "x264_param_apply_profile");
    PictureInitFn pi = (PictureInitFn)dlsym(lib, "x264_picture_init");
    EncoderOpenFn eo = (EncoderOpenFn)dlsym(lib, openSym);
    EncoderParametersFn ep = (EncoderParametersFn)dlsym(lib, "x264_encoder_parameters");
    EncoderReconfigFn er = (EncoderReconfigFn)dlsym(lib, "x264_encoder_reconfig");
    EncoderEncodeFn ee = (EncoderEncodeFn)dlsym(lib, "x264_encoder_encode");
    EncoderCloseFn ec = (EncoderCloseFn)dlsym(lib, "x264_encoder_close");
    if (pdp && pap && pi && eo && ep && er && ee && ec) {
      x264Api.paramDefaultPreset = pdp;
      x264Api.paramApplyProfile = pap;
      x264Api.pictureInit = pi;
      x264Api.encoderOpen = eo;
      x264Api.encoderParameters = ep;
      x264Api.encoderReconfig = er;
      x264Api.encoderEncode = ee;
      x264Api.encoderClose = ec;
      x264Api.loaded = 1;
      return;
    }
    dlclose(lib);
  }
}

static int x264Load(void) {
  pthread_once(&x264Once, x264LoadOnce);
  return x264Api.loaded;
}

typedef struct {
  x264_t *enc;
  x264_param_t param;
  int64_t lastPts;
} X264Ctx;

static int x264Threads(void) {
  long n = sysconf(_SC_NPROCESSORS_ONLN);
  if (n <= 2) return 1;
  if (n <= 4) return 2;
  return 4;
}

static int x264Available(void) {
  return x264Load();
}

static void *x264Open(int w, int h, int kbps, const H264Colour *colour) {
  if (!x264Load()) return NULL;
  X264Ctx *c = calloc(1, sizeof *c);
  if (!c) return NULL;
  if (x264Api.paramDefaultPreset(&c->param, "superfast", "zerolatency") != 0) {
    free(c);
    return NULL;
  }
  x264_param_t *p = &c->param;
  p->i_width = w;
  p->i_height = h;
  p->i_csp = X264_CSP_I420;
  p->i_fps_num = 60;
  p->i_fps_den = 1;
  p->b_vfr_input = 0;  // VFR lookahead buffers 1 frame to compute duration; 0 keeps 0-frame latency
  p->i_keyint_max = X264_KEYINT_MAX_INFINITE;
  p->i_scenecut_threshold = 0;  // keyframes only when asked for
  p->i_threads = x264Threads();
  p->b_sliced_threads = 1;
  p->b_repeat_headers = 1;
  p->b_annexb = 1;
  p->i_log_level = X264_LOG_NONE;
  // CRF 20 capped by VBV at kbps: static/simple screens stay tiny while motion uses up to kbps cleanly.
  p->rc.i_rc_method = X264_RC_CRF;
  p->rc.f_rf_constant = 20.0f;
  p->rc.i_vbv_max_bitrate = kbps;
  p->rc.i_vbv_buffer_size = kbps / 2 > 100 ? kbps / 2 : 100;
  p->vui.i_colorprim = colour->primaries;
  p->vui.i_transfer = colour->transfer;
  p->vui.i_colmatrix = colour->matrix;
  p->vui.b_fullrange = colour->fullRange;
  if (x264Api.paramApplyProfile(p, "high") != 0) {
    free(c);
    return NULL;
  }
  c->enc = x264Api.encoderOpen(p);
  if (!c->enc) {
    free(c);
    return NULL;
  }
  x264Api.encoderParameters(c->enc, &c->param);
  c->lastPts = -1;
  return c;
}

static int x264SetBitrate(void *ctx, int kbps) {
  X264Ctx *c = (X264Ctx *)ctx;
  if (!c || !c->enc) return 0;
  x264_param_t next = c->param;
  next.rc.i_vbv_max_bitrate = kbps;
  next.rc.i_vbv_buffer_size = kbps / 2 > 100 ? kbps / 2 : 100;
  if (x264Api.encoderReconfig(c->enc, &next) != 0) return 0;
  c->param = next;
  return 1;
}

static size_t x264Encode(void *ctx, const uint8_t *yuv, int w, int h, long long micros, int key,
                         uint8_t **out, size_t *outCap) {
  X264Ctx *c = (X264Ctx *)ctx;
  x264_picture_t in, outPic;
  x264Api.pictureInit(&in);
  in.img.i_csp = X264_CSP_I420;
  in.img.i_plane = 3;
  in.img.i_stride[0] = w;
  in.img.i_stride[1] = in.img.i_stride[2] = w / 2;
  in.img.plane[0] = (uint8_t *)yuv;
  in.img.plane[1] = (uint8_t *)(yuv + (size_t)w * h);
  in.img.plane[2] = in.img.plane[1] + (size_t)(w / 2) * (h / 2);
  int64_t pts = micros / 1000;
  if (c->lastPts >= 0 && pts <= c->lastPts) pts = c->lastPts + 1;
  c->lastPts = pts;
  in.i_pts = pts;
  in.i_type = key ? X264_TYPE_IDR : X264_TYPE_P;
  x264_nal_t *nals = NULL;
  int nnals = 0;
  int bytes = x264Api.encoderEncode(c->enc, &nals, &nnals, &in, &outPic);
  if (bytes <= 0 || nnals <= 0 || !nals || !nals[0].p_payload) return 0;
  size_t total = 1 + (size_t)bytes;
  if (total > *outCap) {
    uint8_t *grown = realloc(*out, total);
    if (!grown) return 0;
    *out = grown;
    *outCap = total;
  }
  (*out)[0] = outPic.b_keyframe ? 1 : 0;
  // x264 lays out all NAL payloads contiguously starting at nals[0].p_payload (bytes in total).
  memcpy(*out + 1, nals[0].p_payload, (size_t)bytes);
  return total;
}

static void x264Close(void *ctx) {
  X264Ctx *c = (X264Ctx *)ctx;
  if (!c) return;
  if (c->enc) x264Api.encoderClose(c->enc);
  free(c);
}

__attribute__((visibility("hidden"))) const H264Backend H264_BACKEND_X264 = {
  .name = "x264",
  .profiles = 8,
  .available = x264Available,
  .open = x264Open,
  .setBitrate = x264SetBitrate,
  .encode = x264Encode,
  .close = x264Close,
};

#endif
