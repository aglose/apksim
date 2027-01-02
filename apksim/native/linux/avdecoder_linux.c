// H.264, HEVC and VP9 decoding for MediaCodec, and H.264 for libwebrtc, on Linux (dev.apksim.video.VideoToolbox's
// natives, the Mac's being native/videotoolbox.m), on libavcodec with only the decoders built in (docker/Dockerfile's
// VIDEO_DECODERS), linked statically (docker/Dockerfile builds FFmpeg and this file into libvtdecoder.so; its symbols
// stay private, an APK may bring its own FFmpeg).
//
// Unlike VideoToolbox, libavcodec returns pictures in presentation order and later than the input that carried them,
// so the interface is send / receive: nativeSend gives it an access unit (Annex B) with its pts, nativeReceive returns
// the next finished picture with the pts of the input it came from (0 when none), nativeSend with length 0 starts
// draining at end of stream, nativeReset is a seek. A picture is an AVFrame* (av_frame_clone), released with
// nativeReleasePicture. nativePictureToRgba scales and converts to RGBA or BGRA in one sws_scale; it may run on another
// thread than the decoding one. nativePictureToI420 and i420ToRgba are libwebrtc's (VtH264Decoder, SimEglRenderer).
// One decoding thread per codec (thread_count 1): frame threading would add pictures of delay that MediaCodec's few
// spare input buffers cannot carry.
//
// The decoding logic is plain C (avd_*), which native/linux/avdecoder_check.c includes with AVDEC_NO_JNI to test
// without a JVM.
#include <errno.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include <libavcodec/avcodec.h>
#include <libavutil/frame.h>
#include <libavutil/imgutils.h>
#include <libavutil/pixdesc.h>
#include <libswscale/swscale.h>

#ifndef AVDEC_NO_JNI
#include <jni.h>
#endif

// Pictures a send had to take out of the decoder to make room (avcodec_send_packet answers EAGAIN while output waits).
#define QUEUE_MAX 64

typedef struct {
  AVCodecContext *ctx;
  AVPacket *pkt;
  AVFrame *frame;
  AVFrame *queue[QUEUE_MAX];
  int queued;
  int draining;  // avcodec_send_packet(NULL) was called: a new send needs a flush first
} AvDec;

// codec: 0 H.264, 1 HEVC, 2 VP9 (superframes are split by the decoder's own bitstream filter).
static AvDec *avd_create(int codecKind) {
  const AVCodec *codec = avcodec_find_decoder(codecKind == 2 ? AV_CODEC_ID_VP9 : codecKind == 1 ? AV_CODEC_ID_HEVC : AV_CODEC_ID_H264);
  if (!codec) return NULL;
  AvDec *d = calloc(1, sizeof *d);
  if (!d) return NULL;
  d->ctx = avcodec_alloc_context3(codec);
  d->pkt = av_packet_alloc();
  d->frame = av_frame_alloc();
  if (!d->ctx || !d->pkt || !d->frame) goto fail;
  d->ctx->thread_count = 1;
  if (avcodec_open2(d->ctx, codec, NULL) < 0) goto fail;
  return d;
fail:
  avcodec_free_context(&d->ctx);
  av_packet_free(&d->pkt);
  av_frame_free(&d->frame);
  free(d);
  return NULL;
}

static void avd_clear_queue(AvDec *d) {
  for (int i = 0; i < d->queued; i++) av_frame_free(&d->queue[i]);
  d->queued = 0;
}

static void avd_release(AvDec *d) {
  if (!d) return;
  avd_clear_queue(d);
  avcodec_free_context(&d->ctx);
  av_packet_free(&d->pkt);
  av_frame_free(&d->frame);
  free(d);
}

// Takes one finished picture out of the decoder into the queue; 1 if there was one.
static int avd_pull(AvDec *d) {
  if (d->queued >= QUEUE_MAX) return 0;
  int r = avcodec_receive_frame(d->ctx, d->frame);
  if (r < 0) return 0;
  AVFrame *f = av_frame_clone(d->frame);
  av_frame_unref(d->frame);
  if (!f) return 0;
  d->queue[d->queued++] = f;
  return 1;
}

// One access unit (or parameter sets) with its pts; AV_NOPTS_VALUE (INT64_MIN) for none. Length 0 starts draining.
// 0 on success, a negative AVERROR otherwise (a damaged unit is an error; the decoder goes on with the next).
static int avd_send(AvDec *d, const uint8_t *data, int length, int64_t pts) {
  if (!d) return AVERROR(EINVAL);
  if (length <= 0) {
    if (d->draining) return 0;
    d->draining = 1;
    int r = avcodec_send_packet(d->ctx, NULL);
    while (r == AVERROR(EAGAIN) && avd_pull(d)) r = avcodec_send_packet(d->ctx, NULL);
    return r < 0 && r != AVERROR_EOF ? r : 0;
  }
  if (d->draining) {  // data after the end of stream: a new stream (the pictures drained are queued already)
    while (avd_pull(d)) {}
    avcodec_flush_buffers(d->ctx);
    d->draining = 0;
  }
  int r = av_new_packet(d->pkt, length);  // padded, as the decoders read past the end
  if (r < 0) return r;
  memcpy(d->pkt->data, data, length);
  d->pkt->pts = pts;
  r = avcodec_send_packet(d->ctx, d->pkt);
  while (r == AVERROR(EAGAIN) && avd_pull(d)) r = avcodec_send_packet(d->ctx, d->pkt);
  av_packet_unref(d->pkt);
  return r < 0 ? r : 0;
}

// The next picture in presentation order and its pts, or NULL. Release it with avd_release_picture.
static AVFrame *avd_receive(AvDec *d, int64_t *pts) {
  if (!d) return NULL;
  if (d->queued == 0 && !avd_pull(d)) return NULL;
  AVFrame *f = d->queue[0];
  memmove(d->queue, d->queue + 1, (size_t)(d->queued - 1) * sizeof *d->queue);
  d->queued--;
  *pts = f->pts;
  return f;
}

// A seek: everything inside the decoder goes.
static void avd_reset(AvDec *d) {
  if (!d) return;
  avd_clear_queue(d);
  avcodec_flush_buffers(d->ctx);
  d->draining = 0;
}

static void avd_release_picture(AVFrame *f) { av_frame_free(&f); }

// Scalers are kept between calls: a thread takes the idle one made for its conversion, or makes one, and puts it back
// after (a SwsContext is not thread safe, and several pictures are converted at once when an app shows several streams).
typedef struct {
  int sw, sh, sfmt, dw, dh, dfmt, cs, range;
} ScalerKey;
#define SCALERS 8
static pthread_mutex_t sws_lock = PTHREAD_MUTEX_INITIALIZER;
static struct {
  ScalerKey key;
  struct SwsContext *ctx;
} sws_idle[SCALERS];  // most recently used first

static struct SwsContext *scaler_take(const ScalerKey *k) {
  struct SwsContext *ctx = NULL;
  pthread_mutex_lock(&sws_lock);
  for (int i = 0; i < SCALERS && sws_idle[i].ctx; i++) {
    if (memcmp(&sws_idle[i].key, k, sizeof *k)) continue;
    ctx = sws_idle[i].ctx;
    memmove(&sws_idle[i], &sws_idle[i + 1], (size_t)(SCALERS - 1 - i) * sizeof *sws_idle);
    sws_idle[SCALERS - 1].ctx = NULL;
    break;
  }
  pthread_mutex_unlock(&sws_lock);
  if (ctx) return ctx;
  av_log_set_level(AV_LOG_ERROR);  // swscale warns about the C conversion it sets before the NEON one replaces it
  ctx = sws_getContext(k->sw, k->sh, k->sfmt, k->dw, k->dh, k->dfmt, SWS_BILINEAR, NULL, NULL, NULL);
  // Full-range RGB or limited-range YUV out; the matrix only matters for RGB.
  if (ctx) {
    sws_setColorspaceDetails(ctx, sws_getCoefficients(k->cs), k->range, sws_getCoefficients(SWS_CS_DEFAULT),
                             k->dfmt != AV_PIX_FMT_YUV420P, 0, 1 << 16, 1 << 16);
  }
  return ctx;
}

static void scaler_put(const ScalerKey *k, struct SwsContext *ctx) {
  pthread_mutex_lock(&sws_lock);
  struct SwsContext *oldest = sws_idle[SCALERS - 1].ctx;
  memmove(&sws_idle[1], &sws_idle[0], (SCALERS - 1) * sizeof *sws_idle);
  sws_idle[0].key = *k;
  sws_idle[0].ctx = ctx;
  pthread_mutex_unlock(&sws_lock);
  sws_freeContext(oldest);
}

static int convert(const ScalerKey *k, const uint8_t *const *src, const int *srcStride, uint8_t *const *dst,
                   const int *dstStride) {
  struct SwsContext *ctx = scaler_take(k);
  if (!ctx) return 0;
  int ok = sws_scale(ctx, src, srcStride, 0, k->sh, dst, dstStride) == k->dh;
  scaler_put(k, ctx);
  return ok;
}

// Repeats the last pixel of each row of a picture [w] wide up to [wide]: swscale mixes the chroma of some formats (4:4:0)
// across columns, so what follows a picture's own columns shows in the last of them.
static void repeat_last(uint8_t *const *planes, const int *stride, int format, int w, int wide, int h) {
  const AVPixFmtDescriptor *d = av_pix_fmt_desc_get(format);
  int step[4];
  av_image_fill_max_pixsteps(step, NULL, d);
  for (int p = 0; p < 4 && planes[p]; p++) {
    int from = av_image_get_linesize(format, w, p), to = av_image_get_linesize(format, wide, p);
    int rows = p == 1 || p == 2 ? AV_CEIL_RSHIFT(h, d->log2_chroma_h) : h;
    for (int y = 0; y < rows; y++) {
      uint8_t *row = planes[p] + (ptrdiff_t)y * stride[p];
      for (int x = from; x < to; x++) row[x] = row[x - step[p]];
    }
  }
}

// swscale writes in blocks of its vector instructions, so two kinds of picture go through buffers of ours, and only their
// own columns are copied out (FFmpeg 7.1.5; avdecoder_check.c's check_widths):
//  - RGB at the picture's own size, when the width is no multiple of 16. The x86 code wrote up to 60 bytes past the end of
//    the last row or, where a row has no room, none of its last 1 to 7 columns; the NEON code left out the last column of
//    an odd width. It reads the planes in such blocks too. Converted at the next multiple of 16.
//  - Anything less than 16 pixels wide, I420 included: up to 14 bytes past the end of a plane. Gets rows with room.
static int scale(const ScalerKey *k, const uint8_t *const *src, const int *srcStride, uint8_t *const *dst,
                 const int *dstStride) {
  int wide = (k->dw + 15) & ~15;
  int widen = k->dfmt != AV_PIX_FMT_YUV420P && k->sw == k->dw && k->sh == k->dh && wide != k->dw;
  if (!widen && k->dw >= 16) return convert(k, src, srcStride, dst, dstStride);
  ScalerKey padded = *k;
  uint8_t *from[4] = {0}, *to[4] = {0};
  int fromStride[4], toStride[4], ok = 0;
  if (av_image_alloc(to, toStride, wide, k->dh, k->dfmt, 64) < 0) return 0;
  if (widen) {
    padded.sw = padded.dw = wide;
    if (av_image_alloc(from, fromStride, wide, k->sh, k->sfmt, 32) < 0) goto done;
    av_image_copy(from, fromStride, (const uint8_t **)src, srcStride, k->sfmt, k->sw, k->sh);
    repeat_last(from, fromStride, k->sfmt, k->sw, wide, k->sh);
    src = (const uint8_t *const *)from;
    srcStride = fromStride;
  }
  ok = convert(&padded, src, srcStride, to, toStride);
  if (ok) av_image_copy((uint8_t **)dst, (int *)dstStride, (const uint8_t **)to, toStride, k->dfmt, k->dw, k->dh);
done:
  av_freep(&from[0]);
  av_freep(&to[0]);
  return ok;
}

static int avd_full_range(const AVFrame *f) {
  // yuvj formats are full range whatever the tag says
  return f->color_range == AVCOL_RANGE_JPEG || f->format == AV_PIX_FMT_YUVJ420P || f->format == AV_PIX_FMT_YUVJ422P ||
         f->format == AV_PIX_FMT_YUVJ444P;
}

// Scales a picture to w x h and converts it to RGBA or BGRA bytes (alpha 255) at out, w * 4 bytes a row.
// The matrix and range come from the picture; when unspecified, BT.709 limited from 720 lines up, else BT.601 limited.
static int avd_picture_to_rgba(const AVFrame *f, int w, int h, uint8_t *out, int bgra) {
  if (!f || w <= 0 || h <= 0 || !out) return 0;
  int cs = f->colorspace;
  if (cs == AVCOL_SPC_UNSPECIFIED || cs == AVCOL_SPC_RESERVED || cs == AVCOL_SPC_RGB)
    cs = f->height >= 720 ? AVCOL_SPC_BT709 : AVCOL_SPC_SMPTE170M;
  ScalerKey k = {f->width, f->height, f->format, w, h, bgra ? AV_PIX_FMT_BGRA : AV_PIX_FMT_RGBA, cs, avd_full_range(f)};
  return scale(&k, (const uint8_t *const *)f->data, f->linesize, (uint8_t *const[4]){out}, (const int[4]){w * 4});
}

// A picture as limited-range I420 at its own size, which is what the Mac's decoder gives libwebrtc.
static int avd_picture_to_i420(const AVFrame *f, uint8_t *const dst[3], const int stride[3]) {
  if (!f || !dst[0] || !dst[1] || !dst[2]) return 0;
  if (f->format == AV_PIX_FMT_YUV420P && !avd_full_range(f)) {
    for (int p = 0; p < 3; p++) {
      int w = p ? (f->width + 1) / 2 : f->width, h = p ? (f->height + 1) / 2 : f->height;
      av_image_copy_plane(dst[p], stride[p], f->data[p], f->linesize[p], w, h);
    }
    return 1;
  }
  ScalerKey k = {f->width, f->height, f->format, f->width, f->height, AV_PIX_FMT_YUV420P, SWS_CS_DEFAULT, avd_full_range(f)};
  return scale(&k, (const uint8_t *const *)f->data, f->linesize, (uint8_t *const[4]){dst[0], dst[1], dst[2]},
               (const int[4]){stride[0], stride[1], stride[2]});
}

// Limited-range BT.709 I420 to RGBA or BGRA at the same size, as the Mac's i420ToRgba.
static int avd_i420_to_rgba(const uint8_t *const src[3], const int stride[3], int w, int h, uint8_t *out, int bgra) {
  if (!src[0] || !src[1] || !src[2] || w <= 0 || h <= 0 || !out) return 0;
  ScalerKey k = {w, h, AV_PIX_FMT_YUV420P, w, h, bgra ? AV_PIX_FMT_BGRA : AV_PIX_FMT_RGBA, SWS_CS_ITU709, 0};
  return scale(&k, (const uint8_t *const[4]){src[0], src[1], src[2]}, (const int[4]){stride[0], stride[1], stride[2]},
               (uint8_t *const[4]){out}, (const int[4]){w * 4});
}

#ifndef AVDEC_NO_JNI

#define VT(name) Java_dev_apksim_video_VideoToolbox_##name

JNIEXPORT jlong JNICALL VT(nativeCreate)(JNIEnv *env, jclass c, jint codec) {
  return (jlong)(intptr_t)avd_create(codec);
}

JNIEXPORT void JNICALL VT(nativeRelease)(JNIEnv *env, jclass c, jlong handle) { avd_release((AvDec *)(intptr_t)handle); }

JNIEXPORT jint JNICALL VT(nativeSend)(JNIEnv *env, jclass c, jlong handle, jobject data, jint offset, jint length,
                                      jlong ptsUs) {
  const uint8_t *p = NULL;
  if (length > 0) {
    if (!data || offset < 0) return AVERROR(EINVAL);
    jlong cap = (*env)->GetDirectBufferCapacity(env, data);
    uint8_t *base = (*env)->GetDirectBufferAddress(env, data);
    if (!base || cap < 0 || (jlong)offset + length > cap) return AVERROR(EINVAL);
    p = base + offset;
  }
  return avd_send((AvDec *)(intptr_t)handle, p, length, (int64_t)ptsUs);
}

JNIEXPORT jlong JNICALL VT(nativeReceive)(JNIEnv *env, jclass c, jlong handle, jlongArray pts) {
  int64_t t = 0;
  AVFrame *f = avd_receive((AvDec *)(intptr_t)handle, &t);
  if (!f) return 0;
  jlong v = (jlong)t;
  (*env)->SetLongArrayRegion(env, pts, 0, 1, &v);
  return (jlong)(intptr_t)f;
}

JNIEXPORT void JNICALL VT(nativeReset)(JNIEnv *env, jclass c, jlong handle) { avd_reset((AvDec *)(intptr_t)handle); }

JNIEXPORT void JNICALL VT(nativeReleasePicture)(JNIEnv *env, jclass c, jlong picture) {
  avd_release_picture((AVFrame *)(intptr_t)picture);
}

JNIEXPORT jint JNICALL VT(nativePictureWidth)(JNIEnv *env, jclass c, jlong picture) {
  return picture ? ((AVFrame *)(intptr_t)picture)->width : 0;
}

JNIEXPORT jint JNICALL VT(nativePictureHeight)(JNIEnv *env, jclass c, jlong picture) {
  return picture ? ((AVFrame *)(intptr_t)picture)->height : 0;
}

JNIEXPORT jboolean JNICALL VT(nativePictureToRgba)(JNIEnv *env, jclass c, jlong picture, jint w, jint h, jobject rgba,
                                                   jboolean bgra) {
  if (!picture || w <= 0 || h <= 0 || !rgba) return JNI_FALSE;
  uint8_t *out = (*env)->GetDirectBufferAddress(env, rgba);
  jlong cap = (*env)->GetDirectBufferCapacity(env, rgba);
  if (!out || cap < (jlong)w * h * 4) return JNI_FALSE;
  return avd_picture_to_rgba((AVFrame *)(intptr_t)picture, w, h, out, bgra ? 1 : 0) ? JNI_TRUE : JNI_FALSE;
}

// libwebrtc's planes (JavaI420Buffer): 0 unless each is a direct buffer holding its rows.
static int planes(JNIEnv *env, const jobject buffers[3], const int stride[3], int w, int h, uint8_t *out[3]) {
  for (int p = 0; p < 3; p++) {
    int pw = p ? (w + 1) / 2 : w, ph = p ? (h + 1) / 2 : h;
    out[p] = buffers[p] ? (*env)->GetDirectBufferAddress(env, buffers[p]) : NULL;
    if (!out[p] || pw <= 0 || ph <= 0 || stride[p] < pw ||
        (*env)->GetDirectBufferCapacity(env, buffers[p]) < (jlong)stride[p] * (ph - 1) + pw)
      return 0;
  }
  return 1;
}

JNIEXPORT jboolean JNICALL VT(nativePictureToI420)(JNIEnv *env, jclass c, jlong picture, jobject y, jint sy, jobject u,
                                                   jint su, jobject v, jint sv) {
  AVFrame *f = (AVFrame *)(intptr_t)picture;
  const int stride[3] = {sy, su, sv};
  uint8_t *dst[3];
  if (!f || !planes(env, (const jobject[3]){y, u, v}, stride, f->width, f->height, dst)) return JNI_FALSE;
  return avd_picture_to_i420(f, dst, stride) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL VT(i420ToRgba)(JNIEnv *env, jclass c, jobject y, jint sy, jobject u, jint su, jobject v, jint sv,
                                      jint w, jint h, jobject rgba, jboolean bgra) {
  const int stride[3] = {sy, su, sv};
  uint8_t *src[3];
  uint8_t *out = rgba ? (*env)->GetDirectBufferAddress(env, rgba) : NULL;
  if (!out || !planes(env, (const jobject[3]){y, u, v}, stride, w, h, src)) return;
  if ((*env)->GetDirectBufferCapacity(env, rgba) < (jlong)w * h * 4) return;
  avd_i420_to_rgba((const uint8_t *const *)src, stride, w, h, out, bgra ? 1 : 0);
}

#endif
