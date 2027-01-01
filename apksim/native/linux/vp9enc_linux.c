// VP9 encoding of the screen for `apksim serve`'s video stream on Linux (dev.apksim.video.Vp9Encoder), on
// libvpx (BSD-3-Clause), opened at run time with dlopen: the image installs libvpx9, and without it the stream
// falls back to H.264 or JPEG. Built against libvpx-dev in the image's build stage. Input is a presented frame's
// pixels (BGRA or RGBA), converted to I420 with BT.709's limited-range matrix (named in VP9's header); output is
// [keyframe flag] + one raw VP9 frame, with no reordering (lag = 0) and keyframes only when asked for.
#include <dlfcn.h>
#include <jni.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <vpx/vp8cx.h>
#include <vpx/vpx_encoder.h>

typedef vpx_codec_iface_t *(*Vp9CxFn)(void);
typedef vpx_codec_err_t (*ConfigDefaultFn)(vpx_codec_iface_t *, vpx_codec_enc_cfg_t *, unsigned int);
typedef vpx_codec_err_t (*EncInitVerFn)(vpx_codec_ctx_t *, vpx_codec_iface_t *, const vpx_codec_enc_cfg_t *,
                                        vpx_codec_flags_t, int);
typedef vpx_codec_err_t (*EncConfigSetFn)(vpx_codec_ctx_t *, const vpx_codec_enc_cfg_t *);
typedef vpx_codec_err_t (*ControlFn)(vpx_codec_ctx_t *, int, ...);
typedef vpx_codec_err_t (*EncodeFn)(vpx_codec_ctx_t *, const vpx_image_t *, vpx_codec_pts_t, unsigned long,
                                    vpx_enc_frame_flags_t, unsigned long);
typedef const vpx_codec_cx_pkt_t *(*GetCxDataFn)(vpx_codec_ctx_t *, vpx_codec_iter_t *);
typedef vpx_codec_err_t (*DestroyFn)(vpx_codec_ctx_t *);
typedef vpx_image_t *(*ImgWrapFn)(vpx_image_t *, vpx_img_fmt_t, unsigned int, unsigned int, unsigned int,
                                  unsigned char *);

static struct {
  int loaded;
  Vp9CxFn vp9Cx;
  ConfigDefaultFn configDefault;
  EncInitVerFn encInitVer;
  EncConfigSetFn encConfigSet;
  ControlFn control;
  EncodeFn encode;
  GetCxDataFn getCxData;
  DestroyFn destroy;
  ImgWrapFn imgWrap;
} vpxApi;
static pthread_once_t vpxOnce = PTHREAD_ONCE_INIT;

static void vpxLoadOnce(void) {
  const char *names[] = {"libvpx.so.9", "libvpx.so.8", "libvpx.so.7", "libvpx.so"};
  for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
    void *lib = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
    if (!lib) continue;
    Vp9CxFn cx = (Vp9CxFn)dlsym(lib, "vpx_codec_vp9_cx");
    ConfigDefaultFn cd = (ConfigDefaultFn)dlsym(lib, "vpx_codec_enc_config_default");
    EncInitVerFn ei = (EncInitVerFn)dlsym(lib, "vpx_codec_enc_init_ver");
    EncConfigSetFn ecs = (EncConfigSetFn)dlsym(lib, "vpx_codec_enc_config_set");
    ControlFn ctrl = (ControlFn)dlsym(lib, "vpx_codec_control_");
    EncodeFn enc = (EncodeFn)dlsym(lib, "vpx_codec_encode");
    GetCxDataFn gcd = (GetCxDataFn)dlsym(lib, "vpx_codec_get_cx_data");
    DestroyFn des = (DestroyFn)dlsym(lib, "vpx_codec_destroy");
    ImgWrapFn iw = (ImgWrapFn)dlsym(lib, "vpx_img_wrap");
    if (cx && cd && ei && ecs && ctrl && enc && gcd && des && iw) {
      vpxApi.vp9Cx = cx;
      vpxApi.configDefault = cd;
      vpxApi.encInitVer = ei;
      vpxApi.encConfigSet = ecs;
      vpxApi.control = ctrl;
      vpxApi.encode = enc;
      vpxApi.getCxData = gcd;
      vpxApi.destroy = des;
      vpxApi.imgWrap = iw;
      vpxApi.loaded = 1;
      return;
    }
    dlclose(lib);
  }
}

static int vpxLoad(void) {
  pthread_once(&vpxOnce, vpxLoadOnce);
  return vpxApi.loaded;
}

typedef struct {
  vpx_codec_ctx_t ctx;
  vpx_codec_enc_cfg_t cfg;
  int w, h;
  uint8_t *yuv;
  uint16_t *sums;
  uint8_t *out;
  size_t outCap;
  int64_t pts;
} Vp9Encoder;

static int vp9Threads(void) {
  long n = sysconf(_SC_NPROCESSORS_ONLN);
  if (n <= 2) return 1;
  if (n <= 4) return 2;
  return 4;
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_video_Vp9Encoder_nativeAvailable(JNIEnv *env, jclass c) {
  return vpxLoad() ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jlong JNICALL Java_dev_apksim_video_Vp9Encoder_nativeOpen(JNIEnv *env, jclass c, jint w, jint h, jint kbps) {
  if (!vpxLoad() || w < 16 || h < 16 || (w & 1) || (h & 1) || kbps < 100 || kbps > 100000) return 0;
  Vp9Encoder *e = calloc(1, sizeof *e);
  uint8_t *yuv = malloc((size_t)w * h * 3 / 2);
  uint16_t *sums = malloc((size_t)w * 3 * sizeof *sums);
  if (!e || !yuv || !sums) {
    free(e);
    free(yuv);
    free(sums);
    return 0;
  }
  vpx_codec_iface_t *iface = vpxApi.vp9Cx();
  if (!iface || vpxApi.configDefault(iface, &e->cfg, 0) != VPX_CODEC_OK) {
    free(e);
    free(yuv);
    free(sums);
    return 0;
  }
  e->cfg.g_profile = 0;  // 4:2:0 8-bit: hardware-decoded by WebCodecs across browsers
  e->cfg.g_w = (unsigned int)w;
  e->cfg.g_h = (unsigned int)h;
  e->cfg.g_timebase.num = 1;
  e->cfg.g_timebase.den = 60;
  e->cfg.g_threads = (unsigned int)vp9Threads();
  e->cfg.g_lag_in_frames = 0;
  e->cfg.g_error_resilient = 0;
  e->cfg.rc_end_usage = VPX_CBR;
  e->cfg.rc_target_bitrate = (unsigned int)kbps;
  e->cfg.rc_min_quantizer = 8;
  e->cfg.rc_max_quantizer = 52;
  e->cfg.rc_buf_initial_sz = 300;
  e->cfg.rc_buf_optimal_sz = 400;
  e->cfg.rc_buf_sz = 600;
  e->cfg.kf_mode = VPX_KF_DISABLED;  // keyframes only when asked for
  if (vpxApi.encInitVer(&e->ctx, iface, &e->cfg, 0, VPX_ENCODER_ABI_VERSION) != VPX_CODEC_OK) {
    free(e);
    free(yuv);
    free(sums);
    return 0;
  }
  vpxApi.control(&e->ctx, VP8E_SET_CPUUSED, 9);
  vpxApi.control(&e->ctx, VP9E_SET_TUNE_CONTENT, VP9E_CONTENT_SCREEN);
  vpxApi.control(&e->ctx, VP9E_SET_ROW_MT, 1);
  if (w >= 512) vpxApi.control(&e->ctx, VP9E_SET_TILE_COLUMNS, 2);
  vpxApi.control(&e->ctx, VP9E_SET_COLOR_SPACE, VPX_CS_BT_709);
  vpxApi.control(&e->ctx, VP9E_SET_COLOR_RANGE, 0);
  e->w = w;
  e->h = h;
  e->yuv = yuv;
  e->sums = sums;
  return (jlong)e;
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_video_Vp9Encoder_nativeSetBitrate(JNIEnv *env, jclass c, jlong h, jint kbps) {
  Vp9Encoder *e = (Vp9Encoder *)h;
  if (!e || kbps < 100 || kbps > 100000) return JNI_FALSE;
  vpx_codec_enc_cfg_t next = e->cfg;
  next.rc_target_bitrate = (unsigned int)kbps;
  if (vpxApi.encConfigSet(&e->ctx, &next) != VPX_CODEC_OK) return JNI_FALSE;
  e->cfg = next;
  return JNI_TRUE;
}

JNIEXPORT void JNICALL Java_dev_apksim_video_Vp9Encoder_nativeClose(JNIEnv *env, jclass c, jlong h) {
  Vp9Encoder *e = (Vp9Encoder *)h;
  if (!e) return;
  vpxApi.destroy(&e->ctx);
  free(e->yuv);
  free(e->sums);
  free(e->out);
  free(e);
}

// BT.709, limited range, in 8.8 fixed point; vectorized at -O3 (same as h264enc_linux.c).
static inline __attribute__((always_inline)) void i420Rows(const uint8_t *restrict p, const uint8_t *restrict q,
                                                           uint8_t *restrict y0, uint8_t *restrict y1,
                                                           uint8_t *restrict u, uint8_t *restrict v,
                                                           uint16_t *restrict sums, int w, int ri, int bi) {
  uint16_t *rs = sums, *gs = sums + w, *bs = sums + 2 * w;
  for (int x = 0; x < w; x++) {
    const uint8_t *a = p + 4 * x, *b = q + 4 * x;
    y0[x] = (uint8_t)(16 + ((47 * a[ri] + 157 * a[1] + 16 * a[bi] + 128) >> 8));
    y1[x] = (uint8_t)(16 + ((47 * b[ri] + 157 * b[1] + 16 * b[bi] + 128) >> 8));
    rs[x] = (uint16_t)(a[ri] + b[ri]);
    gs[x] = (uint16_t)(a[1] + b[1]);
    bs[x] = (uint16_t)(a[bi] + b[bi]);
  }
  for (int x = 0; x < w / 2; x++) {
    int r = (rs[2 * x] + rs[2 * x + 1]) >> 2, g = (gs[2 * x] + gs[2 * x + 1]) >> 2, b = (bs[2 * x] + bs[2 * x + 1]) >> 2;
    u[x] = (uint8_t)(128 + ((-26 * r - 87 * g + 112 * b + 128) >> 8));
    v[x] = (uint8_t)(128 + ((112 * r - 102 * g - 10 * b + 128) >> 8));
  }
}

static void toI420(Vp9Encoder *e, const uint8_t *src, int stride, int bgra) {
  int w = e->w, h = e->h, cw = w / 2;
  uint8_t *Y = e->yuv, *U = Y + (size_t)w * h, *V = U + (size_t)cw * (h / 2);
  for (int y = 0; y < h; y += 2) {
    const uint8_t *p = src + (size_t)y * stride;
    uint8_t *y0 = Y + (size_t)y * w, *u = U + (size_t)(y / 2) * cw, *v = V + (size_t)(y / 2) * cw;
    if (bgra) i420Rows(p, p + stride, y0, y0 + w, u, v, e->sums, w, 2, 0);
    else i420Rows(p, p + stride, y0, y0 + w, u, v, e->sums, w, 0, 2);
  }
}

static size_t encodeFrame(Vp9Encoder *e, int key) {
  vpx_image_t img;
  vpxApi.imgWrap(&img, VPX_IMG_FMT_I420, (unsigned int)e->w, (unsigned int)e->h, 1, e->yuv);
  img.planes[0] = e->yuv;
  img.planes[1] = e->yuv + (size_t)e->w * e->h;
  img.planes[2] = img.planes[1] + (size_t)(e->w / 2) * (e->h / 2);
  img.stride[0] = e->w;
  img.stride[1] = img.stride[2] = e->w / 2;
  vpx_enc_frame_flags_t flags = key ? VPX_EFLAG_FORCE_KF : 0;
  if (vpxApi.encode(&e->ctx, &img, e->pts++, 1, flags, VPX_DL_REALTIME) != VPX_CODEC_OK) return 0;
  vpx_codec_iter_t iter = NULL;
  const vpx_codec_cx_pkt_t *pkt;
  while ((pkt = vpxApi.getCxData(&e->ctx, &iter)) != NULL) {
    if (pkt->kind != VPX_CODEC_CX_FRAME_PKT) continue;
    size_t total = 1 + pkt->data.frame.sz;
    if (total > e->outCap) {
      uint8_t *grown = realloc(e->out, total);
      if (!grown) return 0;
      e->out = grown;
      e->outCap = total;
    }
    e->out[0] = (pkt->data.frame.flags & VPX_FRAME_IS_KEY) ? 1 : 0;
    memcpy(e->out + 1, pkt->data.frame.buf, pkt->data.frame.sz);
    return total;
  }
  return 0;
}

JNIEXPORT jbyteArray JNICALL Java_dev_apksim_video_Vp9Encoder_nativeEncode(JNIEnv *env, jclass c, jlong h, jbyteArray pixels,
                                                                           jint stride, jboolean bgra, jlong micros,
                                                                           jboolean key) {
  (void)micros;
  Vp9Encoder *e = (Vp9Encoder *)h;
  if (!e || !pixels) return NULL;
  jsize n = (*env)->GetArrayLength(env, pixels);
  if (stride < e->w * 4 || (size_t)n < (size_t)stride * e->h) return NULL;
  uint8_t *src = (*env)->GetPrimitiveArrayCritical(env, pixels, NULL);
  if (!src) return NULL;
  toI420(e, src, stride, bgra);
  (*env)->ReleasePrimitiveArrayCritical(env, pixels, src, JNI_ABORT);
  size_t at = encodeFrame(e, key);
  if (!at) return NULL;
  jbyteArray out = (*env)->NewByteArray(env, (jsize)at);
  if (out) (*env)->SetByteArrayRegion(env, out, 0, (jsize)at, (const jbyte *)e->out);
  return out;
}
