// Opus encoding of the app's sound for `apksim serve`'s tabs on Linux (dev.apksim.video.OpusEncoder), on libopus
// (BSD-3-Clause), opened at run time with dlopen: the image installs libopus0, and without it a tab that asked for
// Opus gets 16-bit PCM as before. Built against libopus-dev in the image's build stage. Input is 48 kHz 16-bit PCM,
// interleaved, one Opus frame per call (AudioTap resamples and frames it); output is one raw Opus packet (RFC 6716),
// which WebCodecs' AudioDecoder takes as is.
#ifdef _WIN32
#include <opus/opus.h>
#else
#include <dlfcn.h>
#endif
#include <jni.h>
#include <opus/opus.h>
#include <pthread.h>
#include <stdint.h>
#include <stdlib.h>

typedef OpusEncoder *(*CreateFn)(opus_int32, int, int, int *);
typedef opus_int32 (*EncodeFn)(OpusEncoder *, const opus_int16 *, int, unsigned char *, opus_int32);
typedef int (*CtlFn)(OpusEncoder *, int, ...);
typedef void (*DestroyFn)(OpusEncoder *);

static struct {
  int loaded;
  CreateFn create;
  EncodeFn encode;
  CtlFn ctl;
  DestroyFn destroy;
} opusApi;
static pthread_once_t opusOnce = PTHREAD_ONCE_INIT;

static void opusLoadOnce(void) {
#ifdef _WIN32
  opusApi.create = (__typeof__(opusApi.create))opus_encoder_create;
  opusApi.encode = (__typeof__(opusApi.encode))opus_encode;
  opusApi.ctl = (__typeof__(opusApi.ctl))opus_encoder_ctl;
  opusApi.destroy = (__typeof__(opusApi.destroy))opus_encoder_destroy;
  opusApi.loaded = 1;
#else
  const char *names[] = {"libopus.so.0", "libopus.so"};
  for (size_t i = 0; i < sizeof names / sizeof *names; i++) {
    void *lib = dlopen(names[i], RTLD_NOW | RTLD_LOCAL);
    if (!lib) continue;
    CreateFn cr = (CreateFn)dlsym(lib, "opus_encoder_create");
    EncodeFn en = (EncodeFn)dlsym(lib, "opus_encode");
    CtlFn ctl = (CtlFn)dlsym(lib, "opus_encoder_ctl");
    DestroyFn de = (DestroyFn)dlsym(lib, "opus_encoder_destroy");
    if (cr && en && ctl && de) {
      opusApi.create = cr;
      opusApi.encode = en;
      opusApi.ctl = ctl;
      opusApi.destroy = de;
      opusApi.loaded = 1;
      return;
    }
    dlclose(lib);
  }
#endif
}

static int opusLoad(void) {
  pthread_once(&opusOnce, opusLoadOnce);
  return opusApi.loaded;
}

typedef struct {
  OpusEncoder *enc;
  int channels;
  int frame;  // samples per channel in a packet, at 48 kHz
  int lookahead;
} OpusStream;

JNIEXPORT jboolean JNICALL Java_dev_apksim_video_OpusEncoder_nativeAvailable(JNIEnv *env, jclass c) {
  return opusLoad() ? JNI_TRUE : JNI_FALSE;
}

/**
 * An encoder for [channels] (1 or 2) at 48 kHz: [bitrate] bits/s, VBR, packets of [frame] samples (480: 10 ms, 960:
 * 20 ms); [lowDelay] picks OPUS_APPLICATION_RESTRICTED_LOWDELAY (CELT only, 2.5 ms lookahead) over
 * OPUS_APPLICATION_AUDIO; [complexity] 0..10. 0 when libopus is missing or refuses.
 */
static OpusStream *opusOpen(int channels, int bitrate, int frame, int lowDelay, int complexity) {
  if (!opusLoad() || channels < 1 || channels > 2 || bitrate < 6000 || bitrate > 510000 || (frame != 480 && frame != 960)
      || complexity < 0 || complexity > 10)
    return NULL;
  int err = 0;
  OpusEncoder *enc = opusApi.create(48000, channels, lowDelay ? OPUS_APPLICATION_RESTRICTED_LOWDELAY : OPUS_APPLICATION_AUDIO, &err);
  if (!enc || err != OPUS_OK) return NULL;
  opusApi.ctl(enc, OPUS_SET_BITRATE(bitrate));
  opusApi.ctl(enc, OPUS_SET_VBR(1));
  opusApi.ctl(enc, OPUS_SET_COMPLEXITY(complexity));
  opus_int32 lookahead = 0;
  opusApi.ctl(enc, OPUS_GET_LOOKAHEAD(&lookahead));
  OpusStream *s = calloc(1, sizeof *s);
  if (!s) {
    opusApi.destroy(enc);
    return NULL;
  }
  s->enc = enc;
  s->channels = channels;
  s->frame = frame;
  s->lookahead = lookahead;
  return s;
}

/** One packet from [frame] interleaved samples per channel: its length, or < 0. */
static int opusEncodeFrame(OpusStream *s, const opus_int16 *pcm, unsigned char *out, int cap) {
  return opusApi.encode(s->enc, pcm, s->frame, out, cap);
}

static void opusClose(OpusStream *s) {
  if (!s) return;
  opusApi.destroy(s->enc);
  free(s);
}

JNIEXPORT jlong JNICALL Java_dev_apksim_video_OpusEncoder_nativeOpen(JNIEnv *env, jclass c, jint channels, jint bitrate,
                                                                     jint frame, jboolean lowDelay, jint complexity) {
  return (jlong)(intptr_t)opusOpen(channels, bitrate, frame, lowDelay, complexity);
}

JNIEXPORT jint JNICALL Java_dev_apksim_video_OpusEncoder_nativeLookahead(JNIEnv *env, jclass c, jlong h) {
  OpusStream *s = (OpusStream *)(intptr_t)h;
  return s ? s->lookahead : 0;
}

/** [pcm] from [offset]: one frame of 16-bit samples, interleaved; [out] gets the packet. Its length, or < 0. */
JNIEXPORT jint JNICALL Java_dev_apksim_video_OpusEncoder_nativeEncode(JNIEnv *env, jclass c, jlong h, jshortArray pcm,
                                                                     jint offset, jbyteArray out) {
  OpusStream *s = (OpusStream *)(intptr_t)h;
  if (!s || !pcm || !out) return -1;
  jsize n = (*env)->GetArrayLength(env, pcm);
  jsize cap = (*env)->GetArrayLength(env, out);
  if (offset < 0 || offset > n - s->frame * s->channels || cap < 1) return -1;
  opus_int16 in[960 * 2];
  unsigned char packet[1500];
  (*env)->GetShortArrayRegion(env, pcm, offset, s->frame * s->channels, in);
  int len = opusEncodeFrame(s, in, packet, cap < (jsize)sizeof packet ? cap : (int)sizeof packet);
  if (len > 0) (*env)->SetByteArrayRegion(env, out, 0, len, (const jbyte *)packet);
  return len;
}

JNIEXPORT void JNICALL Java_dev_apksim_video_OpusEncoder_nativeClose(JNIEnv *env, jclass c, jlong h) {
  opusClose((OpusStream *)(intptr_t)h);
}
