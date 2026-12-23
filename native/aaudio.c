// Opt-in AAudio shared PCM callback output on the macOS default device.
// Values and calling conventions match the NDK's aaudio/AAudio.h.
#include <AudioToolbox/AudioToolbox.h>
#include <dispatch/dispatch.h>
#include <math.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

enum { BAD_ARGUMENT = -898, INTERNAL = -896, BAD_STATE = -895, UNSUPPORTED = -890,
       UNAVAILABLE = -889, NO_MEMORY = -887, TIMEOUT = -885, INVALID_FORMAT = -883 };
enum { OPEN = 2, STARTED = 4, PAUSED = 6, FLUSHED = 8, STOPPED = 10, CLOSING = 11 };
typedef struct Stream Stream;
typedef int (*Data)(Stream *, void *, void *, int);
typedef void (*Error)(Stream *, void *, int);
typedef struct {
  int rate, channels, format, direction, device, callbackFrames, capacity, usage, content, session;
  int mode, sharing, policy, spatial, spatialized, mask, preset, privacy;
  Data data;
  void *user;
  Error error;
  void *errorUser;
} Builder;

struct Stream {
  Builder b;
  AudioUnit unit;
  int bytes, available;
  unsigned char *samples;
  _Atomic int state;
  _Atomic int64_t written, read;
  _Atomic int signal;
};

static _Atomic int enabled;
void aaudio_set_enabled(int on) { enabled = on; }
int aaudio_enabled(void) { return enabled; }

static int createStreamBuilder(Builder **out) {
  if (!out) return BAD_ARGUMENT;
  Builder *b = *out = calloc(1, sizeof *b);
  if (!b) return NO_MEMORY;
  b->usage = 1;
  b->content = 2;
  b->policy = 1;
  b->session = -1;
  b->sharing = 1;
  b->preset = 6;
  return 0;
}
static int deleteBuilder(Builder *b) { free(b); return 0; }
static void setDataCallback(Builder *b, Data fn, void *user) { b->data = fn; b->user = user; }
static void setErrorCallback(Builder *b, Error fn, void *user) { b->error = fn; b->errorUser = user; }

static void reportSignal(void *unused) {
  fprintf(stderr, "[apksim] AAudio rendered non-silent PCM (muted output)\n");
}

// CoreAudio can ask for a different quantum than the app. Keep leftover samples across callbacks.
static OSStatus render(void *ctx, AudioUnitRenderActionFlags *flags, const AudioTimeStamp *ts, UInt32 bus,
                       UInt32 frames, AudioBufferList *list) {
  Stream *s = ctx;
  AudioBuffer *out = &list->mBuffers[0];
  if (!out->mData || frames > out->mDataByteSize / s->bytes) return kAudio_ParamError;
  unsigned char *dst = out->mData;
  memset(dst, 0, frames * s->bytes);
  while (frames && s->state == STARTED) {
    if (!s->available) {
      int count = s->b.callbackFrames;
      memset(s->samples, 0, count * s->bytes);
      if (s->b.data(s, s->b.user, s->samples, count)) {
        s->state = STOPPED;
        break;
      }
      s->written += count;
      s->available = count;
    }
    int n = frames < (UInt32)s->available ? (int)frames : s->available;
    memcpy(dst, s->samples + (s->b.callbackFrames - s->available) * s->bytes, n * s->bytes);
    s->available -= n;
    s->read += n;
    dst += n * s->bytes;
    frames -= n;
    if (!s->signal) {
      const unsigned char *chunk = dst - n * s->bytes;
      for (int i = 0; i < n * s->b.channels; i++) {
        int active = s->b.format == 2 ? fabsf(((const float *)chunk)[i]) > 0.00003f : ((const int16_t *)chunk)[i] != 0;
        if (active) {
          s->signal = 1;
          dispatch_async_f(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), NULL, reportSignal);
          break;
        }
      }
    }
  }
  return noErr;
}

static int closeStream(Stream *s) {
  if (!s) return BAD_ARGUMENT;
  s->state = CLOSING;
  if (s->unit) {
    AudioOutputUnitStop(s->unit);
    AudioUnitUninitialize(s->unit);
    AudioComponentInstanceDispose(s->unit);
  }
  fprintf(stderr, "[apksim] AAudio rendered %lld frames\n", s->read);
  free(s->samples);
  free(s);
  return 0;
}

static int openStream(Builder *builder, Stream **out) {
  if (!builder || !out) return BAD_ARGUMENT;
  *out = NULL;
  Builder b = *builder;
  if (b.direction || !b.data || b.device) return UNSUPPORTED;
  if (b.mask == 1) b.channels = 1;       // AAUDIO_CHANNEL_MONO
  else if (b.mask == 3) b.channels = 2;  // AAUDIO_CHANNEL_STEREO
  else if (b.mask) return UNSUPPORTED;
  if (!b.rate) b.rate = 48000;
  if (!b.channels) b.channels = 2;
  if (!b.format) b.format = 2;
  if (!b.callbackFrames) b.callbackFrames = 192;
  if (b.channels < 1 || b.channels > 2 || b.rate < 8000 || b.rate > 192000 ||
      b.callbackFrames < 1 || b.callbackFrames > 16384 || b.capacity < 0) return BAD_ARGUMENT;
  if (b.format != 1 && b.format != 2) return INVALID_FORMAT;
  b.mode = 10;
  b.sharing = 1;
  b.capacity = b.callbackFrames;
  AudioComponentDescription desc = {kAudioUnitType_Output, kAudioUnitSubType_DefaultOutput, kAudioUnitManufacturer_Apple, 0, 0};
  AudioComponent comp = AudioComponentFindNext(NULL, &desc);
  if (!comp) return UNAVAILABLE;
  Stream *s = calloc(1, sizeof *s);
  if (!s) return NO_MEMORY;
  s->b = b;
  s->bytes = b.channels * (b.format == 2 ? 4 : 2);
  s->samples = calloc(b.callbackFrames, s->bytes);
  if (!s->samples) { free(s); return NO_MEMORY; }
  AudioStreamBasicDescription fmt = {0};
  fmt.mSampleRate = b.rate;
  fmt.mFormatID = kAudioFormatLinearPCM;
  fmt.mFormatFlags = kAudioFormatFlagIsPacked | (b.format == 2 ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger);
  fmt.mBitsPerChannel = b.format == 2 ? 32 : 16;
  fmt.mChannelsPerFrame = b.channels;
  fmt.mBytesPerFrame = fmt.mBytesPerPacket = s->bytes;
  fmt.mFramesPerPacket = 1;
  AURenderCallbackStruct cb = {render, s};
  OSStatus status = AudioComponentInstanceNew(comp, &s->unit);
  if (!status) status = AudioUnitSetProperty(s->unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &fmt, sizeof fmt);
  if (!status) status = AudioUnitSetProperty(s->unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input, 0, &cb, sizeof cb);
  if (!status) status = AudioUnitInitialize(s->unit);
  if (!status) status = AudioUnitSetParameter(s->unit, kHALOutputParam_Volume, kAudioUnitScope_Global, 0, 0, 0);
  if (status) {
    fprintf(stderr, "[apksim] AAudio output unavailable (%d)\n", (int)status);
    closeStream(s);
    return UNAVAILABLE;
  }
  s->state = OPEN;
  *out = s;
  fprintf(stderr, "[apksim] AAudio output %d Hz, %d channels, %d frames\n", b.rate, b.channels, b.callbackFrames);
  return 0;
}

static int requestStart(Stream *s) {
  if (s->state == CLOSING) return BAD_STATE;
  s->state = STARTED;
  if (AudioOutputUnitStart(s->unit) == noErr) return 0;
  s->state = STOPPED;
  return UNAVAILABLE;
}
static int halt(Stream *s, int state) {
  if (s->state == CLOSING) return BAD_STATE;
  s->state = state;
  if (AudioOutputUnitStop(s->unit) != noErr) return INTERNAL;
  if (state != PAUSED) s->available = 0;
  return 0;
}
static int requestStop(Stream *s) { return halt(s, STOPPED); }
static int requestPause(Stream *s) { return halt(s, PAUSED); }
static int requestFlush(Stream *s) { return s->state == STARTED ? BAD_STATE : halt(s, FLUSHED); }
static int release(Stream *s) { return halt(s, CLOSING); }
static int getState(Stream *s) { return s->state; }
static int64_t getFramesRead(Stream *s) { return s->read; }
static int64_t getFramesWritten(Stream *s) { return s->written; }
static int waitForStateChange(Stream *s, int current, int *next, int64_t timeout) {
  if (!next) return BAD_ARGUMENT;
  uint64_t start = clock_gettime_nsec_np(CLOCK_MONOTONIC);
  while ((*next = s->state) == current) {
    if (timeout <= 0 || clock_gettime_nsec_np(CLOCK_MONOTONIC) - start >= (uint64_t)timeout) return TIMEOUT;
    nanosleep(&(struct timespec){.tv_nsec = 1000000}, NULL);
  }
  return 0;
}
static int setBufferSizeInFrames(Stream *s, int frames) { return frames < 0 ? BAD_ARGUMENT : s->b.capacity; }
static int noIO(Stream *s, void *data, int frames, int64_t timeout) { return UNSUPPORTED; }
static int getTimestamp(Stream *s, int clock, int64_t *pos, int64_t *time) { return UNSUPPORTED; }
static int getXRunCount(Stream *s) { return UNSUPPORTED; }
static int isMMapUsed(Stream *s) { return 0; }
static int getMMapPolicy(void) { return 1; }
static int setMMapPolicy(int policy) { return policy == 1 ? 0 : UNSUPPORTED; }
static const char *convertResultToText(int code) {
  switch (code) {
    case 0: return "AAUDIO_OK";
    case BAD_ARGUMENT: return "AAUDIO_ERROR_ILLEGAL_ARGUMENT";
    case BAD_STATE: return "AAUDIO_ERROR_INVALID_STATE";
    case UNSUPPORTED: return "AAUDIO_ERROR_UNIMPLEMENTED";
    case UNAVAILABLE: return "AAUDIO_ERROR_UNAVAILABLE";
    case TIMEOUT: return "AAUDIO_ERROR_TIMEOUT";
    case INVALID_FORMAT: return "AAUDIO_ERROR_INVALID_FORMAT";
    default: return "AAUDIO_ERROR";
  }
}

#define PROPERTIES(X) \
  X(SampleRate, rate) X(ChannelCount, channels) X(Format, format) X(Direction, direction) X(DeviceId, device) \
  X(FramesPerDataCallback, callbackFrames) X(BufferCapacityInFrames, capacity) X(Usage, usage) X(ContentType, content) \
  X(SessionId, session) X(SharingMode, sharing) X(PerformanceMode, mode) X(AllowedCapturePolicy, policy) \
  X(ChannelMask, mask) X(InputPreset, preset) X(SpatializationBehavior, spatial)
#define PROP(name, field) static void set##name(Builder *b, int x) { b->field = x; } \
  static int get##name(Stream *s) { return s->b.field; }
PROPERTIES(PROP)
#undef PROP
#define E(key, fn) if (!strcmp(name, "AAudio" key)) return (void *)fn;
#define S(fn) E("Stream_" #fn, fn)
#define B(fn) E("StreamBuilder_" #fn, fn)
#define PROP(key, field) E("StreamBuilder_set" #key, set##key) E("Stream_get" #key, get##key)
void *aaudio_lookup(const char *name) {
  if (strncmp(name, "AAudio", 6) || !aaudio_enabled()) return NULL;
  PROPERTIES(PROP)
  E("_createStreamBuilder", createStreamBuilder)
  E("_convertResultToText", convertResultToText)
  E("_getMMapPolicy", getMMapPolicy)
  E("_setMMapPolicy", setMMapPolicy)
  E("StreamBuilder_delete", deleteBuilder)
  E("StreamBuilder_setSamplesPerFrame", setChannelCount)
  E("Stream_getSamplesPerFrame", getChannelCount)
  E("Stream_getBufferSizeInFrames", getBufferCapacityInFrames)
  E("Stream_getFramesPerBurst", getFramesPerDataCallback)
  E("Stream_close", closeStream)
  E("Stream_read", noIO)
  E("Stream_write", noIO)
  B(openStream) B(setDataCallback) B(setErrorCallback)
  S(requestStart) S(requestPause) S(requestStop) S(requestFlush) S(release)
  S(getState) S(waitForStateChange) S(setBufferSizeInFrames) S(getXRunCount)
  S(getFramesRead) S(getFramesWritten) S(getTimestamp) S(isMMapUsed)
  return NULL;
}
