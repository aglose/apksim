// H.264 encoding of the screen for `apksim serve`'s video stream on Linux (dev.apksim.video.H264Encoder), on
// OpenH264 (BSD), opened at run time: the image installs libopenh264-7, and without it the stream stays JPEG. Built
// against its headers (libopenh264-dev in the image's build stage). Input is a presented frame's pixels (BGRA or RGBA,
// as Bitmap memory holds them here), converted to I420 with BT.709's limited-range matrix, which the stream's VUI names;
// output one access unit in Annex B, the SPS and PPS in front of every keyframe (IDR). The settings and the rate
// handling below were chosen with h264enc_bench.c on real frames (docs/internals/serve-and-beam.md "Linux encoder").
#include <dlfcn.h>
#include <jni.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <wels/codec_api.h>

typedef int (*CreateFn)(ISVCEncoder **);
typedef void (*DestroyFn)(ISVCEncoder *);

static CreateFn create;
static DestroyFn destroy;

static int load(void) {
  if (create) return 1;
  const char *names[] = {"libopenh264.so.7", "libopenh264.so.8", "libopenh264.so.6", "libopenh264.so"};
  for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
    void *lib = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
    if (!lib) continue;
    CreateFn c = (CreateFn)dlsym(lib, "WelsCreateSVCEncoder");
    DestroyFn d = (DestroyFn)dlsym(lib, "WelsDestroySVCEncoder");
    if (c && d) {
      destroy = d;
      create = c;
      return 1;
    }
    dlclose(lib);
  }
  return 0;
}

typedef struct {
  ISVCEncoder *enc;
  int w, h;
  uint8_t *yuv;  // I420: w*h luma, then two (w/2)*(h/2) chroma planes
  uint16_t *sums;  // toI420's column sums of a row pair: 3 planes of w
  uint8_t *out;
  size_t outCap;
  int kbps;
  int maxBps;  // spatial layer peak set at open (0 if left to level's own)
  long long lastMs;  // the last frame's present time (ms; 0 before the first)
  double gapMs;  // the time between frames, smoothed
  int rate;  // the target the encoder has now (bits/s)
} Encoder;

// OpenH264 budgets every frame as bitrate / frame rate, the rate fixed at 60 (its most), while the stream's frames
// come only when the screen changes: up to 120 a second while dragging, none on a still screen. So the target is
// scaled by the time between frames (smoothed, each gap counted up to RATE_GAP_MS): at 120 fps a frame gets half the
// 60 fps share, which keeps the average near --bitrate; after a pause the next frames (a new screen, the stream's
// two refinements of a still one) get up to RATE_MAX times it. The first frame counts as after a short pause
// (RATE_FIRST_GAP_MS), which also lowers the encoder's starting quantizer. RATE_MAX 3, not more: 6 sharpened a new
// screen a little more (+1.3 dB) for frames a quarter bigger (90 against 72 KB), each one waiting on a slow link.
#define RATE_GAP_MS 100
#define RATE_FIRST_GAP_MS 33
#define RATE_MIN 0.5
#define RATE_MAX 3.0

static void setRate(Encoder *e, long long ms) {
  if (e->lastMs) {
    double d = (double)(ms - e->lastMs);
    d = d < 0 ? 0 : d > RATE_GAP_MS ? RATE_GAP_MS : d;
    e->gapMs = e->gapMs * 0.75 + d * 0.25;
  }
  e->lastMs = ms ? ms : 1;
  double f = e->gapMs * 60 / 1000;
  f = f < RATE_MIN ? RATE_MIN : f > RATE_MAX ? RATE_MAX : f;
  double wantD = e->kbps * 1000.0 * f;
  if (wantD > 200000000.0) wantD = 200000000.0;
  int want = (int)wantD;
  if (e->rate && abs(want - e->rate) <= e->rate / 10) return;  // within 10%: no change
  SBitrateInfo target = {SPATIAL_LAYER_ALL, want};  // under the peak nativeOpen set
  if ((*e->enc)->SetOption(e->enc, ENCODER_OPTION_BITRATE, &target) != cmResultSuccess) return;
  e->rate = want;
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_video_H264Encoder_nativeAvailable(JNIEnv *env, jclass c) {
  return load() ? JNI_TRUE : JNI_FALSE;
}

// An encoder initialized for w x h at kbps, or NULL; peakBps: spatial layer peak to set (0: leave to the level's own).
static ISVCEncoder *openEncoder(int w, int h, int kbps, int peakBps) {
  ISVCEncoder *enc = NULL;
  if (create(&enc) != 0 || !enc) return NULL;
  SEncParamExt p;
  memset(&p, 0, sizeof p);
  (*enc)->GetDefaultParams(enc, &p);
  // The camera preset, not SCREEN_CONTENT_REAL_TIME: on phone screens (scrolls, new screens, still ones) it encoded
  // 3-5x faster (2 ms against 9 a phone frame on arm64; a new screen 6 against 24-55 ms, where the screen preset's
  // scene detection encodes twice) at about the same quality for the bits, better once the rate handling below
  // gives a still screen its share. Background detection blurred what changed little; scene-change detection made
  // keyframes nobody asked for.
  p.iUsageType = CAMERA_VIDEO_REAL_TIME;
  p.bEnableBackgroundDetection = false;
  p.bEnableSceneChangeDetect = false;
  p.iPicWidth = w;
  p.iPicHeight = h;
  p.iTargetBitrate = kbps * 1000;
  p.iRCMode = RC_BITRATE_MODE;
  p.fMaxFrameRate = 60;
  p.iSpatialLayerNum = 1;
  p.iTemporalLayerNum = 1;
  p.uiIntraPeriod = 0;  // keyframes only when asked for
  p.bEnableFrameSkip = false;  // every frame comes out: the stream skips unchanged ones itself
  p.iMultipleThreadIdc = 1;
  SSpatialLayerConfig *l = &p.sSpatialLayers[0];
  l->iVideoWidth = w;
  l->iVideoHeight = h;
  l->fFrameRate = 60;
  l->iSpatialBitrate = kbps * 1000;
  // Room for setRate's targets and live adaptive bitrate up to 16 Mbps (OpenH264's ENCODER_OPTION_MAX_BITRATE does not
  // raise the spatial layer peak after open). OpenH264 clamps the peak to the level's (level 5.1's 288 Mbps, which is
  // also what an unset one becomes), so up to --bitrate's 100000 it opens with the same SPS level and keyframes as with
  // no peak set; should a version refuse it, nativeOpen tries again without (the peak then the level's own).
  if (peakBps > 0) l->iMaxSpatialBitrate = p.iMaxBitrate = peakBps;
  l->sSliceArgument.uiSliceMode = SM_SINGLE_SLICE;
  l->bVideoSignalTypePresent = true;
  l->uiVideoFormat = VF_UNDEF;
  l->bFullRange = false;
  l->bColorDescriptionPresent = true;
  l->uiColorPrimaries = CP_BT709;
  l->uiTransferCharacteristics = TRC_BT709;
  l->uiColorMatrix = CM_BT709;
#ifdef H264ENC_BENCH
  benchTune(&p);  // h264enc_bench.c: the settings it compares
#endif
  if ((*enc)->InitializeExt(enc, &p) == 0) return enc;
  destroy(enc);
  return NULL;
}

static int initialPeakBps(int kbps) {
  int base = kbps > 16000 ? kbps : 16000;
  int64_t peak = (int64_t)base * 1000 * (int)(RATE_MAX * 2);
  return peak > 200000000 ? 200000000 : (int)peak;
}

JNIEXPORT jlong JNICALL Java_dev_apksim_video_H264Encoder_nativeOpen(JNIEnv *env, jclass c, jint w, jint h, jint kbps) {
  if (!load()) return 0;
  int peak = initialPeakBps(kbps);
  ISVCEncoder *enc = openEncoder(w, h, kbps, peak);
  if (!enc) {
    peak = 0;
    enc = openEncoder(w, h, kbps, 0);
  }
  if (!enc) return 0;
  int format = videoFormatI420;
  (*enc)->SetOption(enc, ENCODER_OPTION_DATAFORMAT, &format);
  Encoder *e = calloc(1, sizeof(Encoder));
  uint8_t *yuv = malloc((size_t)w * h * 3 / 2);
  uint16_t *sums = malloc((size_t)w * 3 * sizeof *sums);
  if (!e || !yuv || !sums) {  // H264Encoder.open reports no encoder
    free(e);
    free(yuv);
    free(sums);
    (*enc)->Uninitialize(enc);
    destroy(enc);
    return 0;
  }
  e->enc = enc;
  e->w = w;
  e->h = h;
  e->yuv = yuv;
  e->sums = sums;
  e->kbps = kbps;
  e->maxBps = peak;
  e->gapMs = RATE_FIRST_GAP_MS;
  return (jlong)e;
}

JNIEXPORT jboolean JNICALL Java_dev_apksim_video_H264Encoder_nativeSetBitrate(JNIEnv *env, jclass c, jlong h, jint kbps) {
  Encoder *e = (Encoder *)h;
  if (!e || !e->enc || kbps < 100 || kbps > 100000) return JNI_FALSE;
  // OpenH264 does not raise the spatial layer peak after InitializeExt: if setRate's scaled target would exceed the
  // open peak, return false so FrameStream reopens with a higher peak; otherwise never lower the peak.
  int64_t need = (int64_t)kbps * 1000 * (int)RATE_MAX;
  if (need > 200000000) need = 200000000;
  if (e->maxBps > 0 && need > e->maxBps) return JNI_FALSE;
  SBitrateInfo targetInfo = {SPATIAL_LAYER_ALL, kbps * 1000};
  if ((*e->enc)->SetOption(e->enc, ENCODER_OPTION_BITRATE, &targetInfo) != cmResultSuccess) return JNI_FALSE;
  e->kbps = kbps;
  e->rate = 0;  // force setRate() on the next frame to apply the scaled target
  return JNI_TRUE;
}

JNIEXPORT void JNICALL Java_dev_apksim_video_H264Encoder_nativeClose(JNIEnv *env, jclass c, jlong h) {
  Encoder *e = (Encoder *)h;
  if (!e) return;
  (*e->enc)->Uninitialize(e->enc);
  destroy(e->enc);
  free(e->yuv);
  free(e->sums);
  free(e->out);
  free(e);
}

// BT.709, limited range, in 8.8 fixed point; chroma from each 2x2 block's average. A row pair in two loops that the
// compiler vectorizes at -O3 (NEON's ld4, SSE): luma and the column sums per pixel, then chroma from pairs of sums.
// 0.25 ms a phone frame on arm64 against 1.5 for the per-block loop it replaced, with the same output.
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

static void toI420(Encoder *e, const uint8_t *src, int stride, int bgra) {
  int w = e->w, h = e->h, cw = w / 2;
  uint8_t *Y = e->yuv, *U = Y + (size_t)w * h, *V = U + (size_t)cw * (h / 2);
  for (int y = 0; y < h; y += 2) {
    const uint8_t *p = src + (size_t)y * stride;
    uint8_t *y0 = Y + (size_t)y * w, *u = U + (size_t)(y / 2) * cw, *v = V + (size_t)(y / 2) * cw;
    if (bgra) i420Rows(p, p + stride, y0, y0 + w, u, v, e->sums, w, 2, 0);  // constant offsets: one loop each
    else i420Rows(p, p + stride, y0, y0 + w, u, v, e->sums, w, 0, 2);
  }
}

// Encodes the frame in e->yuv into e->out: [keyframe flag] + Annex B. Returns its length, 0 on failure.
static size_t encodeFrame(Encoder *e, long long micros, int key) {
  setRate(e, micros / 1000);
  if (key) (*e->enc)->ForceIntraFrame(e->enc, true);  // the C vtable's (the layer argument is C++'s)
  SSourcePicture pic;
  memset(&pic, 0, sizeof pic);
  pic.iColorFormat = videoFormatI420;
  pic.iPicWidth = e->w;
  pic.iPicHeight = e->h;
  pic.iStride[0] = e->w;
  pic.iStride[1] = pic.iStride[2] = e->w / 2;
  pic.pData[0] = e->yuv;
  pic.pData[1] = e->yuv + (size_t)e->w * e->h;
  pic.pData[2] = pic.pData[1] + (size_t)(e->w / 2) * (e->h / 2);
  pic.uiTimeStamp = micros / 1000;
  SFrameBSInfo info;
  memset(&info, 0, sizeof info);
  if ((*e->enc)->EncodeFrame(e->enc, &pic, &info) != cmResultSuccess || info.eFrameType == videoFrameTypeSkip
      || info.eFrameType == videoFrameTypeInvalid) {
    return 0;
  }
  size_t total = 1;
  for (int i = 0; i < info.iLayerNum; i++) {
    for (int j = 0; j < info.sLayerInfo[i].iNalCount; j++) total += info.sLayerInfo[i].pNalLengthInByte[j];
  }
  if (total > e->outCap) {
    uint8_t *grown = realloc(e->out, total);
    if (!grown) return 0;  // the old buffer stays; a failed encode, which FrameStream retries
    e->out = grown;
    e->outCap = total;
  }
  // Each layer's NAL units sit one after another in its buffer, with their start codes.
  size_t at = 0;
  e->out[at++] = info.eFrameType == videoFrameTypeIDR;  // a decoder can start only there
  for (int i = 0; i < info.iLayerNum; i++) {
    size_t len = 0;
    for (int j = 0; j < info.sLayerInfo[i].iNalCount; j++) len += info.sLayerInfo[i].pNalLengthInByte[j];
    memcpy(e->out + at, info.sLayerInfo[i].pBsBuf, len);
    at += len;
  }
  return at;
}

/**
 * Encodes one frame (rows of stride bytes, the encoder's width and height of them; BGRA unless bgra is false) and
 * returns [keyframe flag] + Annex B, or null.
 */
JNIEXPORT jbyteArray JNICALL Java_dev_apksim_video_H264Encoder_nativeEncode(JNIEnv *env, jclass c, jlong h, jbyteArray pixels,
                                                                            jint stride, jboolean bgra, jlong micros,
                                                                            jboolean key) {
  Encoder *e = (Encoder *)h;
  jsize n = (*env)->GetArrayLength(env, pixels);
  if (stride < e->w * 4 || (size_t)n < (size_t)stride * e->h) return NULL;
  uint8_t *src = (*env)->GetPrimitiveArrayCritical(env, pixels, NULL);
  if (!src) return NULL;
  toI420(e, src, stride, bgra);
  (*env)->ReleasePrimitiveArrayCritical(env, pixels, src, JNI_ABORT);
  size_t at = encodeFrame(e, micros, key);
  if (!at) return NULL;
  jbyteArray out = (*env)->NewByteArray(env, (jsize)at);
  if (out) (*env)->SetByteArrayRegion(env, out, 0, (jsize)at, (const jbyte *)e->out);
  return out;
}
