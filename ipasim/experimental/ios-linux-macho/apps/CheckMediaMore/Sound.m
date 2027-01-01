// The audio engine, rendered by hand: every sample is known beforehand.
#import <AVFoundation/AVFoundation.h>
#include <math.h>
#import "Check.h"

static AVAudioFormat *mono(void) { return [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:1]; }
static AVAudioFormat *stereo(void) { return [[AVAudioFormat alloc] initStandardFormatWithSampleRate:48000 channels:2]; }
static AVAudioPCMBuffer *filled(AVAudioFormat *f, AVAudioFrameCount n, float (^value)(AVAudioFrameCount i, int channel)) {
  AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:f frameCapacity:n];
  b.frameLength = n;
  for (int c = 0; c < (int)f.channelCount; c++) for (AVAudioFrameCount i = 0; i < n; i++) b.floatChannelData[c][i] = value(i, c);
  return b;
}
static AVAudioPCMBuffer *flat(AVAudioFrameCount n, float v) { return filled(mono(), n, ^float(AVAudioFrameCount i, int c) { return v; }); }
static AVAudioEngine *byHand(AVAudioFormat *f) {
  AVAudioEngine *e = [AVAudioEngine new];
  NSError *error = nil;
  CHECK([e enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:f maximumFrameCount:48000 error:&error] && !error);
  return e;
}
static AVAudioPCMBuffer *render(AVAudioEngine *e, AVAudioFrameCount n) {
  AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:e.manualRenderingFormat frameCapacity:n];
  NSError *error = nil;
  CHECK([e renderOffline:n toBuffer:b error:&error] == AVAudioEngineManualRenderingStatusSuccess && !error && b.frameLength == n);
  return b;
}
static float at(AVAudioPCMBuffer *b, int c, int i) { return b.floatChannelData[c][i]; }
static double loudness(AVAudioPCMBuffer *b, int from, int to) {
  double sum = 0;
  for (int i = from; i < to; i++) sum += at(b, 0, i) * at(b, 0, i);
  return sqrt(sum / (to - from));
}
static double pitch(AVAudioPCMBuffer *b, int from, int to) {  // by how often it crosses zero upwards
  int first = -1, last = 0, n = 0;
  for (int i = from + 1; i < to; i++) if (at(b, 0, i - 1) < 0 && at(b, 0, i) >= 0) {
    if (first < 0) first = i; else n++;
    last = i;
  }
  return n ? n * 48000.0 / (last - first) : 0;
}
static void drain(void) {  // what was told so far
  [NSThread sleepForTimeInterval:0.1];
}

static void modes(void) {
  AVAudioEngine *e = [AVAudioEngine new];
  NSError *error = nil;
  AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:stereo() frameCapacity:64];
  CHECK([e renderOffline:64 toBuffer:b error:&error] == AVAudioEngineManualRenderingStatusError && error.code == AVAudioEngineManualRenderingErrorInvalidMode && !b.frameLength);
  CHECK(!e.isInManualRenderingMode && !e.manualRenderingMaximumFrameCount);
  e = byHand(stereo());
  CHECK(e.isInManualRenderingMode && e.manualRenderingMaximumFrameCount == 48000 && [e.outputNode outputFormatForBus:0].channelCount == 2);
  error = nil;
  CHECK([e renderOffline:64 toBuffer:b error:&error] == AVAudioEngineManualRenderingStatusError && error.code == AVAudioEngineManualRenderingErrorNotRunning);
  (void)e.mainMixerNode;
  CHECK([e startAndReturnError:nil] && e.running);
  error = nil;
  CHECK(![e enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:stereo() maximumFrameCount:64 error:&error] && error.code == AVAudioEngineManualRenderingErrorInitialized);
  render(e, 100);
  render(e, 28);
  CHECK(e.manualRenderingSampleTime == 128);
  OSStatus status = 1;
  AudioBufferList *list = b.mutableAudioBufferList;
  CHECK(e.manualRenderingBlock(64, list, &status) == AVAudioEngineManualRenderingStatusSuccess && !status && e.manualRenderingSampleTime == 192);
  [e stop];
  [e disableManualRenderingMode];
  CHECK(!e.isInManualRenderingMode);
}
static void graph(void) {
  AVAudioEngine *e = byHand(stereo());
  AVAudioPlayerNode *p = [AVAudioPlayerNode new];
  AVAudioUnitEQ *eq = [AVAudioUnitEQ new];
  [e attachNode:p];
  [e attachNode:eq];
  [e connect:p to:eq format:mono()];
  [e connect:eq to:e.mainMixerNode format:nil];
  CHECK([e inputConnectionPointForNode:eq inputBus:0].node == p && ![e inputConnectionPointForNode:p inputBus:0]);
  CHECK([e outputConnectionPointsForNode:eq outputBus:0].firstObject.node == e.mainMixerNode && [e.mainMixerNode outputFormatForBus:0].channelCount == 2);
  NSError *error = nil;
  CHECK(![e connect:e.mainMixerNode to:eq format:nil error:&error] && error);  // round in a circle
  CHECK([e outputConnectionPointsForNode:p outputBus:0].count == 1);
  [e disconnectNodeInput:eq bus:0];
  CHECK(![e outputConnectionPointsForNode:p outputBus:0].count && [e outputConnectionPointsForNode:eq outputBus:0].count == 1);
  // One output into two mixers' buses.
  AVAudioMixerNode *side = [AVAudioMixerNode new];
  [e attachNode:side];
  [e connect:p toConnectionPoints:@[[[AVAudioConnectionPoint alloc] initWithNode:e.mainMixerNode bus:5], [[AVAudioConnectionPoint alloc] initWithNode:side bus:0]] fromBus:0 format:mono()];
  [e connect:side to:e.mainMixerNode fromBus:0 toBus:6 format:stereo()];
  [p destinationForMixer:side bus:0].volume = 0.25;
  CHECK(p.volume == 1 && [p destinationForMixer:e.mainMixerNode bus:5].volume == 1 && ![p destinationForMixer:side bus:3]);
  [e startAndReturnError:nil];
  [p play];
  [p scheduleBuffer:filled(mono(), 200, ^float(AVAudioFrameCount i, int c) { return i / 1000.f; }) completionHandler:nil];
  AVAudioPCMBuffer *b = render(e, 200);
  NEAR(at(b, 0, 100), 0.125, 1e-5);
  NEAR(at(b, 1, 199), 0.24875, 1e-5);
  [e stop];
}
static void playing(void) {
  AVAudioEngine *e = byHand(stereo());
  AVAudioPlayerNode *p = [AVAudioPlayerNode new];
  [e attachNode:p];
  [e connect:p to:e.mainMixerNode format:mono()];
  [e startAndReturnError:nil];
  __block int done = 0, rendered = 0;
  [p scheduleBuffer:flat(100, 0.5) completionHandler:^{ done++; }];
  [p scheduleBuffer:flat(100, 0.25) atTime:[AVAudioTime timeWithSampleTime:150 atRate:48000] options:0 completionCallbackType:AVAudioPlayerNodeCompletionDataRendered
      completionHandler:^(AVAudioPlayerNodeCompletionCallbackType type) { rendered += type == AVAudioPlayerNodeCompletionDataRendered; }];
  AVAudioPCMBuffer *b = render(e, 50);
  NEAR(at(b, 0, 10), 0, 0);  // it does not play yet
  AVAudioFramePosition now = p.lastRenderTime.sampleTime;
  CHECK(now == 0 && p.lastRenderTime.sampleRate == 48000);
  [p playAtTime:[AVAudioTime timeWithSampleTime:80 atRate:48000]];
  b = render(e, 300);  // from 50 on
  NEAR(at(b, 0, 29), 0, 0);
  NEAR(at(b, 0, 30), 0.5, 1e-6);
  NEAR(at(b, 1, 129), 0.5, 1e-6);
  NEAR(at(b, 0, 130), 0, 0);
  NEAR(at(b, 0, 179), 0, 0);
  NEAR(at(b, 0, 180), 0.25, 1e-6);
  NEAR(at(b, 0, 279), 0.25, 1e-6);
  NEAR(at(b, 0, 280), 0, 0);
  drain();
  CHECK(done == 1 && rendered == 1);
  // Its own timeline began at 80 and stands still in a pause.
  CHECK([p playerTimeForNodeTime:[AVAudioTime timeWithSampleTime:350 atRate:48000]].sampleTime == 270);
  [p pause];
  CHECK(![p playerTimeForNodeTime:[AVAudioTime timeWithSampleTime:350 atRate:48000]]);
  render(e, 100);
  [p play];
  CHECK([p playerTimeForNodeTime:[AVAudioTime timeWithSampleTime:450 atRate:48000]].sampleTime == 270 && [p nodeTimeForPlayerTime:[AVAudioTime timeWithSampleTime:0 atRate:48000]].sampleTime == 180);
  // Volume and pan.
  p.volume = 0.5;
  p.pan = -0.5;
  e.mainMixerNode.outputVolume = 0.5;
  [p scheduleBuffer:flat(10, 0.8f) completionHandler:nil];
  b = render(e, 20);
  NEAR(at(b, 0, 5), 0.2, 1e-6);
  NEAR(at(b, 1, 5), 0.1, 1e-6);
  p.volume = e.mainMixerNode.outputVolume = 1;
  p.pan = 0;
  // Loops, what waits for one, and what does not.
  AVAudioPCMBuffer *ramp = filled(mono(), 10, ^float(AVAudioFrameCount i, int c) { return (i + 1) / 100.f; });
  done = 0;
  [p scheduleBuffer:ramp atTime:nil options:AVAudioPlayerNodeBufferLoops completionHandler:^{ done++; }];
  b = render(e, 25);
  NEAR(at(b, 0, 0), 0.01, 1e-6);
  NEAR(at(b, 0, 19), 0.1, 1e-6);
  NEAR(at(b, 0, 24), 0.05, 1e-6);
  [p scheduleBuffer:flat(5, 0.5) atTime:nil options:AVAudioPlayerNodeBufferInterruptsAtLoop | AVAudioPlayerNodeBufferLoops completionHandler:^{ done += 10; }];
  b = render(e, 25);
  NEAR(at(b, 0, 4), 0.1, 1e-6);
  NEAR(at(b, 0, 5), 0.5, 1e-6);
  NEAR(at(b, 0, 24), 0.5, 1e-6);
  drain();
  CHECK(done == 1);
  [p scheduleBuffer:flat(5, 0.75) atTime:nil options:AVAudioPlayerNodeBufferInterrupts completionHandler:^{ done += 100; }];
  b = render(e, 10);
  NEAR(at(b, 0, 0), 0.75, 1e-6);
  NEAR(at(b, 0, 5), 0, 0);
  drain();
  CHECK(done == 111);
  [p scheduleBuffer:ramp completionHandler:^{ done += 1000; }];
  [p stop];
  drain();
  CHECK(done == 1111 && !p.playing);
  BOOL raised = NO;
  @try { [p scheduleBuffer:filled(stereo(), 5, ^float(AVAudioFrameCount i, int c) { return 0; }) completionHandler:nil]; } @catch (NSException *x) { raised = YES; }
  CHECK(raised);
  [e stop];
}
// Buffers whose channels are not those of the connection that the player got afterwards.
static void misfits(void) {
  for (int have = 1; have <= 3; have++) for (int want = 1; want <= 2; want++) {
    AVAudioEngine *e = byHand(want == 1 ? mono() : stereo());
    AVAudioPlayerNode *p = [AVAudioPlayerNode new];
    [e attachNode:p];
    AVAudioFormat *f = have < 3 ? have == 1 ? mono() : stereo() : [[AVAudioFormat alloc] initWithCommonFormat:AVAudioPCMFormatFloat32 sampleRate:48000 interleaved:NO
                                                                      channelLayout:[[AVAudioChannelLayout alloc] initWithLayoutTag:kAudioChannelLayoutTag_MPEG_3_0_A]];
    [p scheduleBuffer:filled(f, 100, ^float(AVAudioFrameCount i, int c) { return c ? c * 0.25f : 0.125f; }) completionHandler:nil];
    [e connect:p to:e.mainMixerNode format:want == 1 ? mono() : stereo()];
    [e startAndReturnError:nil];
    [p play];
    AVAudioPCMBuffer *b = render(e, 200);
    NEAR(at(b, 0, 50), want == 2 || have == 1 ? 0.125 : have == 2 ? 0.1875 : 0.875 / 3, 1e-5);
    if (want == 2) NEAR(at(b, 1, 99), have == 1 ? 0.125 : 0.25, 1e-5);
    NEAR(at(b, 0, 100), 0, 0);
    [e stop];
  }
}
// What waits for the end of a loop lets those play that came before it and do not loop.
static void queued(void) {
  AVAudioEngine *e = byHand(mono());
  AVAudioPlayerNode *p = [AVAudioPlayerNode new];
  [e attachNode:p];
  [e connect:p to:e.mainMixerNode format:mono()];
  [e startAndReturnError:nil];
  [p scheduleBuffer:flat(10, 0.125) completionHandler:nil];
  [p scheduleBuffer:flat(10, 0.25) atTime:nil options:AVAudioPlayerNodeBufferLoops completionHandler:nil];
  [p scheduleBuffer:flat(10, 0.5) atTime:nil options:AVAudioPlayerNodeBufferInterruptsAtLoop completionHandler:nil];
  [p play];
  AVAudioPCMBuffer *b = render(e, 40);
  NEAR(at(b, 0, 9), 0.125, 1e-6);
  NEAR(at(b, 0, 10), 0.25, 1e-6);
  NEAR(at(b, 0, 19), 0.25, 1e-6);
  NEAR(at(b, 0, 20), 0.5, 1e-6);
  NEAR(at(b, 0, 30), 0, 0);
  [e stop];
}
// A source and an effect that somebody listens to, before a sink: each is rendered once. The nodes are in a set, so their order is another one each time.
static void once(void) {
  for (int round = 0; round < 12; round++) {
    AVAudioEngine *e = byHand(mono());
    __block double made = 0, sunk = 0;
    __block BOOL timed = YES;
    AVAudioSourceNode *s = [[AVAudioSourceNode alloc] initWithFormat:mono() renderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *t, AVAudioFrameCount n, AudioBufferList *data) {
      for (AVAudioFrameCount i = 0; i < n; i++) ((float *)data->mBuffers[0].mData)[i] = (float)(made + i);
      made += n;
      return 0;
    }];
    AVAudioSinkNode *sink = [[AVAudioSinkNode alloc] initWithReceiverBlock:^OSStatus(const AudioTimeStamp *t, AVAudioFrameCount n, const AudioBufferList *data) {
      if (((float *)data->mBuffers[0].mData)[0] != (float)sunk) timed = NO;
      sunk += n;
      return 0;
    }];
    AVAudioMixerNode *between = [AVAudioMixerNode new];
    for (AVAudioNode *n in @[ s, between, sink ]) [e attachNode:n];
    (void)e.mainMixerNode;
    [e connect:s to:between format:mono()];
    [e connect:between to:sink format:mono()];
    for (AVAudioNode *n in @[ s, between ]) [n installTapOnBus:0 bufferSize:4800 format:nil block:^(AVAudioPCMBuffer *b, AVAudioTime *when) {}];
    CHECK([e startAndReturnError:nil]);
    for (int i = 0; i < 4; i++) render(e, 256);
    CHECK(made == 1024 && sunk == 1024 && timed);
    [e stop];
  }
}
static void files(void) {
  NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"ramp.wav"]];
  AVAudioFile *w = [[AVAudioFile alloc] initForWriting:url settings:@{AVFormatIDKey:@(kAudioFormatLinearPCM), AVSampleRateKey:@24000, AVNumberOfChannelsKey:@1, AVLinearPCMBitDepthKey:@32, AVLinearPCMIsFloatKey:@YES} error:nil];
  AVAudioFormat *f = w.processingFormat;
  CHECK([w writeFromBuffer:filled(f, 24000, ^float(AVAudioFrameCount i, int c) { return sinf(i * 2 * (float)M_PI * 440 / 24000) / 2; }) error:nil]);
  [w close];
  AVAudioFile *r = [[AVAudioFile alloc] initForReading:url error:nil];
  AVAudioEngine *e = byHand(stereo());
  AVAudioPlayerNode *p = [AVAudioPlayerNode new];
  [e attachNode:p];
  [e connect:p to:e.mainMixerNode format:mono()];  // twice the rate of the file
  [e startAndReturnError:nil];
  [p scheduleSegment:r startingFrame:6000 frameCount:12000 atTime:nil completionHandler:nil];
  [p play];
  AVAudioPCMBuffer *b = render(e, 30000);
  for (int i = 200; i < 23000; i += 371) NEAR(at(b, 0, i), sin((6000 + i / 2.0) * 2 * M_PI * 440 / 24000) / 2, 2e-3);
  NEAR(loudness(b, 24100, 30000), 0, 1e-6);
  [e stop];
}
static AVAudioPCMBuffer *through(AVAudioNode *effect, double hertz, AVAudioFrameCount frames) {
  AVAudioEngine *e = byHand(mono());
  AVAudioSourceNode *s = [[AVAudioSourceNode alloc] initWithFormat:mono() renderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *t, AVAudioFrameCount n, AudioBufferList *data) {
    float *p = data->mBuffers[0].mData;
    for (AVAudioFrameCount i = 0; i < n; i++) p[i] = hertz ? (float)sin((t->mSampleTime + i) * 2 * M_PI * hertz / 48000) : t->mSampleTime + i == 0;
    return 0;
  }];
  [e attachNode:s];
  [e attachNode:effect];
  [e connect:s to:effect format:mono()];
  [e connect:effect to:e.mainMixerNode format:mono()];
  [e startAndReturnError:nil];
  AVAudioPCMBuffer *b = render(e, frames);
  [e stop];
  [e detachNode:effect];
  return b;
}
static void effects(void) {
  AVAudioUnitEQ *eq = [[AVAudioUnitEQ alloc] initWithNumberOfBands:1];
  AVAudioUnitEQFilterParameters *band = eq.bands[0];
  const double plain = M_SQRT1_2;
  NEAR(loudness(through(eq, 1000, 9600), 4800, 9600), plain, 1e-3);
  band.bypass = NO;
  band.filterType = AVAudioUnitEQFilterTypeLowPass;
  band.frequency = 1000;
  NEAR(loudness(through(eq, 1000, 9600), 4800, 9600), plain * M_SQRT1_2, 2e-3);  // 3 dB down at its frequency
  CHECK(loudness(through(eq, 8000, 9600), 4800, 9600) < 0.02);
  NEAR(loudness(through(eq, 100, 9600), 4800, 9600), plain, 1e-2);
  band.filterType = AVAudioUnitEQFilterTypeHighPass;
  CHECK(loudness(through(eq, 100, 9600), 4800, 9600) < 0.02);
  band.filterType = AVAudioUnitEQFilterTypeParametric;
  band.gain = 6;
  NEAR(loudness(through(eq, 1000, 9600), 4800, 9600), plain * pow(10, 0.3), 1e-2);
  band.filterType = AVAudioUnitEQFilterTypeBandStop;
  CHECK(loudness(through(eq, 1000, 19200), 9600, 19200) < 0.01);
  band.filterType = AVAudioUnitEQFilterTypeLowShelf;
  band.gain = -20;
  NEAR(loudness(through(eq, 50, 19200), 9600, 19200), plain / 10, 1e-2);
  eq.globalGain = -6;
  band.bypass = YES;
  NEAR(loudness(through(eq, 1000, 9600), 4800, 9600), plain * pow(10, -0.3), 1e-2);
  eq.bypass = YES;
  NEAR(loudness(through(eq, 1000, 9600), 4800, 9600), plain, 1e-3);

  AVAudioUnitVarispeed *speed = [AVAudioUnitVarispeed new];
  NEAR(pitch(through(speed, 440, 24000), 1000, 24000), 440, 1);
  speed.rate = 2;
  NEAR(pitch(through(speed, 440, 24000), 1000, 24000), 880, 1);
  AVAudioUnitTimePitch *time = [AVAudioUnitTimePitch new];
  time.rate = 2;  // faster at the same pitch
  AVAudioPCMBuffer *b = through(time, 440, 48000);
  NEAR(pitch(b, 4800, 48000), 440, 5);
  NEAR(loudness(b, 4800, 48000), plain, 0.05);
  time.rate = 1;
  time.pitch = 1200;  // an octave up at the same speed
  b = through(time, 440, 48000);
  NEAR(pitch(b, 4800, 48000), 880, 10);

  AVAudioUnitDelay *delay = [AVAudioUnitDelay new];
  CHECK(delay.delayTime == 1 && delay.feedback == 50 && delay.lowPassCutoff == 15000 && delay.wetDryMix == 100);
  delay.delayTime = 0.01;
  delay.wetDryMix = 50;
  delay.lowPassCutoff = 24000;
  b = through(delay, 0, 4800);
  NEAR(at(b, 0, 0), 0.5, 1e-6);
  NEAR(at(b, 0, 480), 0.5, 0.05);
  NEAR(at(b, 0, 960), 0.25, 0.05);
  NEAR(at(b, 0, 700), 0, 1e-3);
  AVAudioUnitReverb *room = [AVAudioUnitReverb new];
  [room loadFactoryPreset:AVAudioUnitReverbPresetCathedral];
  room.wetDryMix = 100;
  b = through(room, 0, 48000);
  CHECK(loudness(b, 24000, 28000) > 1e-4 && loudness(b, 2000, 6000) > loudness(b, 40000, 44000));
}
static void listening(void) {
  AVAudioEngine *e = byHand(stereo());
  AVAudioPlayerNode *p = [AVAudioPlayerNode new];
  [e attachNode:p];
  [e connect:p to:e.mainMixerNode format:mono()];
  __block AVAudioFrameCount heard = 0;
  __block float level = 0;
  __block AVAudioFramePosition second = 0;
  [e.mainMixerNode installTapOnBus:0 bufferSize:4800 format:nil block:^(AVAudioPCMBuffer *b, AVAudioTime *when) {
    heard += b.frameLength;
    level = b.floatChannelData[1][100];
    second = when.sampleTime;
  }];
  [e startAndReturnError:nil];
  [p scheduleBuffer:flat(9600, 0.5) completionHandler:nil];
  [p play];
  render(e, 9700);
  drain();
  CHECK(heard == 9600 && level == 0.5 && second == 4800);
  [e.mainMixerNode removeTapOnBus:0];
  render(e, 9600);
  drain();
  CHECK(heard == 9600);
  [e stop];
  // What the app gives goes in through the input node.
  e = byHand(mono());
  AVAudioPCMBuffer *given = flat(256, 0.125);
  __block int calls = 0;
  CHECK([e.inputNode setManualRenderingInputPCMFormat:mono() inputBlock:^const AudioBufferList *(AVAudioFrameCount n) { return ++calls > 1 ? NULL : given.audioBufferList; }]);
  [e connect:e.inputNode to:e.mainMixerNode format:mono()];
  [e startAndReturnError:nil];
  AVAudioPCMBuffer *b = render(e, 256);
  NEAR(at(b, 0, 200), 0.125, 1e-6);
  CHECK([e renderOffline:256 toBuffer:b error:nil] == AVAudioEngineManualRenderingStatusInsufficientDataFromInputNode);
  [e stop];
}
static void live(void) {  // with the clock
  AVAudioEngine *e = [AVAudioEngine new];
  AVAudioPlayerNode *p = [AVAudioPlayerNode new];
  __block int asked = 0, sunk = 0;
  __block BOOL timed = YES;
  __block double last = -1;
  AVAudioSourceNode *s = [[AVAudioSourceNode alloc] initWithRenderBlock:^OSStatus(BOOL *silent, const AudioTimeStamp *t, AVAudioFrameCount n, AudioBufferList *data) {
    if (last >= 0 && t->mSampleTime != last) timed = NO;
    last = t->mSampleTime + n;
    asked += n;
    for (AVAudioFrameCount i = 0; i < n; i++) ((float *)data->mBuffers[0].mData)[i] = 0.25;
    return 0;
  }];
  AVAudioSinkNode *sink = [[AVAudioSinkNode alloc] initWithReceiverBlock:^OSStatus(const AudioTimeStamp *t, AVAudioFrameCount n, const AudioBufferList *data) {
    if (((float *)data->mBuffers[0].mData)[0] == 0.25f) sunk += n;
    return 0;
  }];
  for (AVAudioNode *n in @[p, s, sink]) [e attachNode:n];
  [e connect:p to:e.mainMixerNode format:mono()];
  [e connect:s to:sink format:mono()];
  CHECK(!p.lastRenderTime);
  CHECK([e startAndReturnError:nil]);
  dispatch_semaphore_t over = dispatch_semaphore_create(0);
  NSDate *began = NSDate.date;
  AVAudioTime *in100ms = [AVAudioTime timeWithHostTime:p.lastRenderTime.hostTime + [AVAudioTime hostTimeForSeconds:0.2]];
  [p scheduleBuffer:flat(4800, 0.1f) atTime:nil options:0 completionCallbackType:AVAudioPlayerNodeCompletionDataPlayedBack completionHandler:^(AVAudioPlayerNodeCompletionCallbackType t) { dispatch_semaphore_signal(over); }];
  [p playAtTime:in100ms];
  CHECK(!dispatch_semaphore_wait(over, dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC)));
  CHECK(-began.timeIntervalSinceNow > 0.25);
  AVAudioTime *t = p.lastRenderTime;
  CHECK(t.hostTimeValid && t.sampleTime > 9600 && [p playerTimeForNodeTime:t].sampleTime < t.sampleTime);
  [e pause];
  int then = asked;
  CHECK(then > 9600 && sunk == then && timed);
  [NSThread sleepForTimeInterval:0.1];
  CHECK(asked == then && !p.lastRenderTime);
  CHECK([e startAndReturnError:nil]);
  [NSThread sleepForTimeInterval:0.2];
  [e stop];
  CHECK(asked > then && timed);
}
void checkSound(void) {
  modes();
  graph();
  playing();
  misfits();
  queued();
  once();
  files();
  effects();
  listening();
  live();
}
