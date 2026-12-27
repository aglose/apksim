// AAC and MP3 decoding and AAC encoding for MediaCodec on Linux (dev.apksim.video.SimAudio's natives, the Mac's being
// native/audio.m on AudioToolbox), on libavcodec with only the codecs built in (docker/Dockerfile's AUDIO_DECODERS and
// AUDIO_ENCODERS), linked statically (FFmpeg's symbols stay private: an APK may bring its own FFmpeg). Output is the 16-bit interleaved
// PCM a MediaCodec audio decoder gives (no swresample: the few sample formats libavcodec's decoders return are
// converted here). The AudioTrack side is not here: on Linux it is the Java VirtualOut clock. Opus is decoded by libopus
// (BSD-3-Clause), opened at run time as opusenc_linux.c opens it for its encoder: libavcodec's own decoder needs
// swresample, and the image has libopus0 anyway. The functions used are declared here, so no header is needed.
//
// Synchronous like AudioToolbox's: one access unit in, the PCM it decodes to out (a decoder holding a frame back returns
// none for it and two later). The decoding logic is plain C (aud_*), which native/linux/avaudio_check.c includes with
// AUDEC_NO_JNI to test without a JVM.
#ifdef _WIN32
#include <opus/opus.h>
#else
#include <dlfcn.h>
#endif
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include <libavcodec/avcodec.h>
#include <libavutil/channel_layout.h>
#include <libavutil/frame.h>
#include <libavutil/mem.h>
#include <libavutil/samplefmt.h>

#ifndef AUDEC_NO_JNI
#include <jni.h>
#endif

static struct {
  void *(*create)(int32_t rate, int channels, int *error);
  int (*decode)(void *decoder, const unsigned char *data, int32_t length, int16_t *pcm, int frames, int fec);
  int (*ctl)(void *decoder, int request, ...);
  void (*destroy)(void *decoder);
} opusApi;
static pthread_once_t opusOnce = PTHREAD_ONCE_INIT;

static void opus_load_once(void) {
#ifdef _WIN32
  opusApi.create = (__typeof__(opusApi.create))opus_decoder_create;
  opusApi.decode = (__typeof__(opusApi.decode))opus_decode;
  opusApi.ctl = (__typeof__(opusApi.ctl))opus_decoder_ctl;
  opusApi.destroy = (__typeof__(opusApi.destroy))opus_decoder_destroy;
#else
  const char *names[] = {"libopus.so.0", "libopus.so"
#ifdef AUDEC_OPUS_LIB
                         , AUDEC_OPUS_LIB
#endif
  };
  for (size_t i = 0; i < sizeof names / sizeof *names && !opusApi.create; i++) {
    void *lib = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
    if (!lib) continue;
    void *create = dlsym(lib, "opus_decoder_create");
    *(void **)&opusApi.decode = dlsym(lib, "opus_decode");
    *(void **)&opusApi.ctl = dlsym(lib, "opus_decoder_ctl");
    *(void **)&opusApi.destroy = dlsym(lib, "opus_decoder_destroy");
    if (create && opusApi.decode && opusApi.ctl && opusApi.destroy) *(void **)&opusApi.create = create;
    else dlclose(lib);
  }
#endif
}

static int opus_available(void) {
  pthread_once(&opusOnce, opus_load_once);
  return opusApi.create != NULL;
}

typedef struct {
  void *opus;  // libopus's decoder, and then none of the next three
  AVCodecContext *ctx;
  AVPacket *pkt;
  AVFrame *frame;
  int rate, channels;  // what the stream gives: an HE-AAC config's doubled rate and PS's two channels are in them
} AuDec;

// codec: 0 AAC (config: the AudioSpecificConfig, or none for ADTS), 1 MP3, 2 Opus (one or two channels, 48 kHz out).
static AuDec *aud_create(int codecKind, int rate, int channels, const uint8_t *config, int configLen) {
  if (codecKind == 2) {
    if (channels < 1 || channels > 2 || !opus_available()) return NULL;
    int error = 0;
    void *opus = opusApi.create(48000, channels, &error);
    AuDec *o = opus && !error ? calloc(1, sizeof *o) : NULL;
    if (!o) {
      if (opus) opusApi.destroy(opus);
      return NULL;
    }
    o->opus = opus;
    o->rate = 48000;
    o->channels = channels;
    return o;
  }
  const AVCodec *codec = avcodec_find_decoder(codecKind == 1 ? AV_CODEC_ID_MP3 : AV_CODEC_ID_AAC);
  if (!codec) return NULL;
  AuDec *d = calloc(1, sizeof *d);
  if (!d) return NULL;
  d->ctx = avcodec_alloc_context3(codec);
  d->pkt = av_packet_alloc();
  d->frame = av_frame_alloc();
  if (!d->ctx || !d->pkt || !d->frame) goto fail;
  d->ctx->thread_count = 1;
  if (rate > 0) d->ctx->sample_rate = rate;
  if (channels > 0) av_channel_layout_default(&d->ctx->ch_layout, channels);
  if (config && configLen > 0) {
    d->ctx->extradata = av_mallocz(configLen + AV_INPUT_BUFFER_PADDING_SIZE);
    if (!d->ctx->extradata) goto fail;
    memcpy(d->ctx->extradata, config, configLen);
    d->ctx->extradata_size = configLen;
  }
  if (avcodec_open2(d->ctx, codec, NULL) < 0) goto fail;
  d->rate = d->ctx->sample_rate > 0 ? d->ctx->sample_rate : rate;
  d->channels = d->ctx->ch_layout.nb_channels > 0 ? d->ctx->ch_layout.nb_channels : channels;
  return d;
fail:
  avcodec_free_context(&d->ctx);
  av_packet_free(&d->pkt);
  av_frame_free(&d->frame);
  free(d);
  return NULL;
}

static void aud_release(AuDec *d) {
  if (!d) return;
  if (d->opus) opusApi.destroy(d->opus);
  avcodec_free_context(&d->ctx);
  av_packet_free(&d->pkt);
  av_frame_free(&d->frame);
  free(d);
}

static int16_t to_s16(float v) {
  if (!(v < 1.0f)) v = 1.0f;  // also NaN
  if (v < -1.0f) v = -1.0f;
  return (int16_t)lrintf(v * 32767.0f);
}

// One sample of channel c at index i of a frame, as a float in -1..1.
static float sample_at(const AVFrame *f, int c, int i) {
  int fmt = f->format, ch = f->ch_layout.nb_channels;
  int planar = av_sample_fmt_is_planar(fmt);
  const uint8_t *base = planar ? f->extended_data[c] : f->extended_data[0];
  size_t idx = planar ? (size_t)i : (size_t)i * ch + c;
  switch (av_get_packed_sample_fmt(fmt)) {
    case AV_SAMPLE_FMT_FLT: return ((const float *)base)[idx];
    case AV_SAMPLE_FMT_DBL: return (float)((const double *)base)[idx];
    case AV_SAMPLE_FMT_S16: return ((const int16_t *)base)[idx] / 32768.0f;
    case AV_SAMPLE_FMT_S32: return ((const int32_t *)base)[idx] / 2147483648.0f;
    case AV_SAMPLE_FMT_U8: return (((const uint8_t *)base)[idx] - 128) / 128.0f;
    default: return 0;
  }
}

// Decodes one access unit; the PCM (16-bit, interleaved) is written to out, at most cap bytes. Returns the bytes written,
// or -1 for a unit the decoder refused (it goes on with the next).
static int aud_decode(AuDec *d, const uint8_t *data, int length, uint8_t *out, int cap) {
  if (!d || length <= 0) return -1;
  if (d->opus) {
    int n = opusApi.decode(d->opus, data, length, (int16_t *)out, cap / (2 * d->channels), 0);
    return n < 0 ? -1 : n * 2 * d->channels;
  }
  int r = av_new_packet(d->pkt, length);  // padded, as the decoders read past the end
  if (r < 0) return -1;
  memcpy(d->pkt->data, data, length);
  r = avcodec_send_packet(d->ctx, d->pkt);
  av_packet_unref(d->pkt);
  if (r < 0 && r != AVERROR(EAGAIN)) return -1;
  int written = 0;
  while (avcodec_receive_frame(d->ctx, d->frame) >= 0) {
    AVFrame *f = d->frame;
    int ch = f->ch_layout.nb_channels;
    if (f->sample_rate > 0) d->rate = f->sample_rate;
    if (ch > 0) d->channels = ch;
    for (int i = 0; i < f->nb_samples && ch > 0; i++) {
      if (written + 2 * ch > cap) break;
      for (int c = 0; c < ch; c++) {
        int16_t s = to_s16(sample_at(f, c, i));
        memcpy(out + written, &s, 2);  // little endian, as AudioTrack's PCM_16BIT on every host here
        written += 2;
      }
    }
    av_frame_unref(f);
  }
  return written;
}

static void aud_reset(AuDec *d) {
  if (!d) return;
  if (d->opus) opusApi.ctl(d->opus, 4028 /* OPUS_RESET_STATE */);
  else avcodec_flush_buffers(d->ctx);
}

// AAC-LC encoding, a frame of 1024 samples in and at most a packet out.
typedef struct {
  AVCodecContext *ctx;
  AVPacket *pkt;
  AVFrame *frame;
  int ended;
} AuEnc;

static void aue_release(AuEnc *e) {
  if (!e) return;
  avcodec_free_context(&e->ctx);
  av_packet_free(&e->pkt);
  av_frame_free(&e->frame);
  free(e);
}

static AVCodecContext *aue_open(int rate, int channels, int bitrate) {
  const AVCodec *codec = avcodec_find_encoder(AV_CODEC_ID_AAC);
  AVCodecContext *ctx = codec ? avcodec_alloc_context3(codec) : NULL;
  if (!ctx) return NULL;
  ctx->thread_count = 1;
  ctx->sample_rate = rate;
  ctx->sample_fmt = AV_SAMPLE_FMT_FLTP;
  ctx->time_base = (AVRational){1, rate};
  ctx->bit_rate = bitrate;
  ctx->flags |= AV_CODEC_FLAG_GLOBAL_HEADER;
  av_channel_layout_default(&ctx->ch_layout, channels);
  if (avcodec_open2(ctx, codec, NULL) < 0 || ctx->frame_size != 1024) avcodec_free_context(&ctx);
  return ctx;
}

static AuEnc *aue_create(int rate, int channels, int bitrate) {
  if (channels < 1 || channels > 2) return NULL;
  AuEnc *e = calloc(1, sizeof *e);
  if (!e) return NULL;
  e->ctx = aue_open(rate, channels, bitrate);
  e->pkt = av_packet_alloc();
  e->frame = av_frame_alloc();
  if (e->ctx && e->pkt && e->frame) return e;
  aue_release(e);
  return NULL;
}

// Takes frames (up to 1024) of 16-bit PCM and writes one packet, a raw AAC frame, to out. Returns its length, 0 when there is
// none yet, or -1. With end set no PCM follows: called again without any until it answers 0.
static int aue_encode(AuEnc *e, const uint8_t *pcm, int frames, int end, uint8_t *out, int cap) {
  int channels = e->ctx->ch_layout.nb_channels;
  if (frames < 0 || frames > 1024 || (e->ended && frames > 0)) return -1;
  if (frames > 0) {
    AVFrame *f = e->frame;
    f->nb_samples = frames;
    f->format = AV_SAMPLE_FMT_FLTP;
    f->sample_rate = e->ctx->sample_rate;
    if (av_channel_layout_copy(&f->ch_layout, &e->ctx->ch_layout) < 0 || av_frame_get_buffer(f, 0) < 0) return -1;
    for (int i = 0; i < frames; i++) {
      for (int c = 0; c < channels; c++) {
        int16_t s;
        memcpy(&s, pcm + 2 * (i * channels + c), 2);
        ((float *)f->extended_data[c])[i] = s / 32768.0f;
      }
    }
    f->pts = AV_NOPTS_VALUE;
    int r = avcodec_send_frame(e->ctx, f);
    av_frame_unref(f);
    if (r < 0) return -1;
  }
  if (end && !e->ended) {
    e->ended = 1;
    if (avcodec_send_frame(e->ctx, NULL) < 0) return -1;
  }
  int r = avcodec_receive_packet(e->ctx, e->pkt);
  if (r == AVERROR(EAGAIN) || r == AVERROR_EOF) return 0;
  if (r < 0) return -1;
  int n = e->pkt->size;
  if (n <= cap) memcpy(out, e->pkt->data, n);
  av_packet_unref(e->pkt);
  return n <= cap ? n : -1;
}

// A new stream (after a flush, or the end of one): the encoder has no flush of its own.
static int aue_reset(AuEnc *e) {
  AVCodecContext *next = aue_open(e->ctx->sample_rate, e->ctx->ch_layout.nb_channels, (int)e->ctx->bit_rate);
  if (!next) return -1;
  avcodec_free_context(&e->ctx);
  e->ctx = next;
  e->ended = 0;
  return 0;
}

#ifndef AUDEC_NO_JNI

#define SA(name) Java_dev_apksim_video_SimAudio_##name

JNIEXPORT jlong JNICALL SA(nativeDecoderCreate)(JNIEnv *env, jclass c, jint codec, jint rate, jint channels, jbyteArray config) {
  jbyte *cfg = NULL;
  jsize n = 0;
  if (config) {
    n = (*env)->GetArrayLength(env, config);
    cfg = (*env)->GetByteArrayElements(env, config, NULL);
  }
  AuDec *d = aud_create(codec, rate, channels, (const uint8_t *)cfg, n);
  if (cfg) (*env)->ReleaseByteArrayElements(env, config, cfg, JNI_ABORT);
  return (jlong)(intptr_t)d;
}

JNIEXPORT jint JNICALL SA(nativeDecode)(JNIEnv *env, jclass c, jlong h, jobject in, jint offset, jint length, jobject out,
                                        jint capacity) {
  if (!in || !out || offset < 0 || length <= 0 || capacity < 0) return -1;
  uint8_t *src = (*env)->GetDirectBufferAddress(env, in);
  uint8_t *dst = (*env)->GetDirectBufferAddress(env, out);
  jlong srcCap = (*env)->GetDirectBufferCapacity(env, in);
  jlong dstCap = (*env)->GetDirectBufferCapacity(env, out);
  if (!src || !dst || (jlong)offset + length > srcCap || capacity > dstCap) return -1;
  return aud_decode((AuDec *)(intptr_t)h, src + offset, length, dst, capacity);
}

JNIEXPORT jint JNICALL SA(nativeDecoderRate)(JNIEnv *env, jclass c, jlong h) { return h ? ((AuDec *)(intptr_t)h)->rate : 0; }

JNIEXPORT jint JNICALL SA(nativeDecoderChannels)(JNIEnv *env, jclass c, jlong h) {
  return h ? ((AuDec *)(intptr_t)h)->channels : 0;
}

// libavcodec's AAC decoder finds SBR and parametric stereo signalled in the frames itself: nothing to sniff for.
JNIEXPORT jint JNICALL SA(nativeSniffSbr)(JNIEnv *env, jclass c, jbyteArray config, jobject frame, jint offset, jint length) {
  return 0;
}

JNIEXPORT void JNICALL SA(nativeDecoderReset)(JNIEnv *env, jclass c, jlong h) { aud_reset((AuDec *)(intptr_t)h); }

JNIEXPORT void JNICALL SA(nativeDecoderRelease)(JNIEnv *env, jclass c, jlong h) { aud_release((AuDec *)(intptr_t)h); }

JNIEXPORT jboolean JNICALL SA(nativeOpusAvailable)(JNIEnv *env, jclass c) { return opus_available() ? JNI_TRUE : JNI_FALSE; }

JNIEXPORT jboolean JNICALL SA(nativeEncoderAvailable)(JNIEnv *env, jclass c) {
  return avcodec_find_encoder(AV_CODEC_ID_AAC) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT jlong JNICALL SA(nativeEncoderCreate)(JNIEnv *env, jclass c, jint rate, jint channels, jint bitrate) {
  return (jlong)(intptr_t)aue_create(rate, channels, bitrate);
}

JNIEXPORT jint JNICALL SA(nativeEncode)(JNIEnv *env, jclass c, jlong h, jobject in, jint offset, jint frames, jboolean end, jobject out,
                                        jint capacity) {
  AuEnc *e = (AuEnc *)(intptr_t)h;
  uint8_t *dst = out ? (*env)->GetDirectBufferAddress(env, out) : NULL;
  const uint8_t *src = in && frames > 0 ? (*env)->GetDirectBufferAddress(env, in) : NULL;
  if (!e || !dst || offset < 0 || capacity > (*env)->GetDirectBufferCapacity(env, out)) return -1;
  if (frames > 0 && (!src || (jlong)offset + (jlong)frames * 2 * e->ctx->ch_layout.nb_channels > (*env)->GetDirectBufferCapacity(env, in))) return -1;
  return aue_encode(e, src ? src + offset : NULL, frames, end, dst, capacity);
}

JNIEXPORT void JNICALL SA(nativeEncoderReset)(JNIEnv *env, jclass c, jlong h) { aue_reset((AuEnc *)(intptr_t)h); }

JNIEXPORT void JNICALL SA(nativeEncoderRelease)(JNIEnv *env, jclass c, jlong h) { aue_release((AuEnc *)(intptr_t)h); }

#endif
