// Run with scripts/aaudio-output-check.sh. Include the shim to read back the actual
// AudioUnit gain before starting output and to test irregular render sizes directly.
#include "../native/aaudio.c"
#include <assert.h>
#include <unistd.h>

static int fill(Stream *stream, void *user, void *data, int frames) {
  assert(frames == 128);
  int *counter = user;
  for (int i = 0; i < frames; i++) {
    if (stream->b.format == 1) {
      ((int16_t *)data)[i] = ++*counter;
    } else {
      float *stereo = data;
      stereo[2 * i] = .02f;
      stereo[2 * i + 1] = -.02f;
    }
  }
  return 0;
}

static void irregularPulls(void) {
  int counter = 0;
  int16_t samples[128], output[200];
  Stream s = {.b = {.channels = 1, .format = 1, .callbackFrames = 128, .data = fill, .user = &counter},
              .state = STARTED, .bytes = 2, .samples = (unsigned char *)samples};
  AudioBufferList list = {.mNumberBuffers = 1, .mBuffers = {{1, sizeof output, output}}};
  assert(render(&s, NULL, NULL, 0, 201, &list) == kAudio_ParamError);
  assert(render(&s, NULL, NULL, 0, 77, &list) == noErr);
  for (int i = 0; i < 77; i++) assert(output[i] == i + 1);
  assert(render(&s, NULL, NULL, 0, 200, &list) == noErr);
  for (int i = 0; i < 200; i++) assert(output[i] == i + 78);
  assert(getFramesWritten(&s) == 384 && getFramesRead(&s) == 277);
}

static void waitForFrames(Stream *s, int64_t previous) {
  for (int i = 0; i < 500; i++) {
    if (s->signal && getFramesRead(s) > previous) return;
    usleep(10000);
  }
  assert(0 && "no non-silent output within 5 seconds");
}

int main(void) {
  alarm(20);
  aaudio_set_enabled(0);
  assert(!aaudio_lookup("AAudio_createStreamBuilder"));
  aaudio_set_enabled(1);
  assert(aaudio_lookup("AAudio_createStreamBuilder") == createStreamBuilder);
  assert(aaudio_lookup("AAudioStreamBuilder_setDataCallback") == setDataCallback);
  assert(aaudio_lookup("AAudioStream_requestStart") == requestStart);
  assert(!aaudio_lookup("AAudio_unknown"));
  irregularPulls();

  Builder *b;
  Stream *s;
  assert(createStreamBuilder(&b) == 0);
  assert(openStream(b, &s) == UNSUPPORTED && !s); // no data callback
  setDataCallback(b, fill, NULL);
  setFramesPerDataCallback(b, 128);
  setDirection(b, 1);
  assert(openStream(b, &s) == UNSUPPORTED && !s); // input
  setDirection(b, 0);
  setFormat(b, 2);
  setChannelMask(b, 7);
  assert(openStream(b, &s) == UNSUPPORTED && !s);
  setChannelMask(b, 1);
  assert(openStream(b, &s) == 0);
  assert(getChannelCount(s) == 1 && getChannelMask(s) == 1);
  assert(closeStream(s) == 0);
  setChannelMask(b, 3);
  setSampleRate(b, 48000);
  assert(openStream(b, &s) == 0);
  assert(getChannelCount(s) == 2 && getChannelMask(s) == 3);
  assert(deleteBuilder(b) == 0);
  AudioUnitParameterValue gain = 1;
  assert(AudioUnitGetParameter(s->unit, kHALOutputParam_Volume, kAudioUnitScope_Global, 0, &gain) == noErr);
  assert(gain == 0);
  assert(getState(s) == OPEN && requestStart(s) == 0);
  waitForFrames(s, 0);
  assert(requestPause(s) == 0);
  int64_t played = getFramesRead(s);
  usleep(100000);
  assert(getState(s) == PAUSED && getFramesRead(s) == played);
  assert(requestFlush(s) == 0 && requestStart(s) == 0);
  waitForFrames(s, played);
  assert(requestStop(s) == 0 && getState(s) == STOPPED);
  assert(release(s) == 0 && closeStream(s) == 0);
  puts("PASS: AAudio lookup, PCM continuity, muted output, pause, flush, restart and teardown");
  return 0;
}
