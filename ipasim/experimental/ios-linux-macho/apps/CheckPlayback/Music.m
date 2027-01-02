// Instruments and sequences, rendered by hand: what is heard when is exact then.
#import "Check.h"
#import <AudioToolbox/AudioToolbox.h>
#include <mach/mach_time.h>

enum { RATE = 44100 };
static NSURL *fetched(NSString *name) {
  NSURL *to = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
  [[NSData dataWithContentsOfURL:remote(name)] writeToURL:to atomically:YES];
  return to;
}
static AVAudioFormat *format(void) { return [[AVAudioFormat alloc] initStandardFormatWithSampleRate:RATE channels:2]; }
static AVAudioEngine *byHand(AVAudioNode *node) {
  AVAudioEngine *e = [AVAudioEngine new];
  CHECK([e enableManualRenderingMode:AVAudioEngineManualRenderingModeOffline format:format() maximumFrameCount:4096 error:NULL]);
  [e attachNode:node];
  [e connect:node to:e.mainMixerNode format:format()];
  return e;
}
static AVAudioPCMBuffer *render(AVAudioEngine *e, double seconds) {
  AVAudioFrameCount left = (AVAudioFrameCount)lround(seconds * RATE);
  AVAudioPCMBuffer *all = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format() frameCapacity:left], *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:format() frameCapacity:4096];
  while (left) {
    AVAudioFrameCount n = MIN(1000, left);
    if ([e renderOffline:n toBuffer:b error:NULL] != AVAudioEngineManualRenderingStatusSuccess) break;
    for (int c = 0; c < 2; c++) memcpy(all.floatChannelData[c] + all.frameLength, b.floatChannelData[c], n * sizeof(float));
    all.frameLength += n;
    left -= n;
  }
  return all;
}
static double loud(AVAudioPCMBuffer *b, double from, double to, int c) {  // root of the mean square
  double sum = 0;
  int a = (int)(from * RATE), z = MIN((int)b.frameLength, (int)(to * RATE));
  for (int i = a; i < z; i++) sum += b.floatChannelData[c][i] * b.floatChannelData[c][i];
  return z > a ? sqrt(sum / (z - a)) : 0;
}
static double tone(AVAudioPCMBuffer *b, double from, double to, double hertz, int c) {  // how much of the sound is of this frequency: 0 to 1
  double x = 0, y = 0, all = 0;
  int a = (int)(from * RATE), z = MIN((int)b.frameLength, (int)(to * RATE));
  for (int i = a; i < z; i++) {
    double v = b.floatChannelData[c][i];
    x += v * cos(2 * M_PI * hertz * i / RATE), y += v * sin(2 * M_PI * hertz * i / RATE), all += v * v;
  }
  return all > 0 ? 2 * (x * x + y * y) / ((z - a) * all) : 0;
}
static int onset(AVAudioPCMBuffer *b, int from) {  // the first frame that is not silent
  for (int i = from; i < (int)b.frameLength; i++) if (fabsf(b.floatChannelData[0][i]) + fabsf(b.floatChannelData[1][i]) > 1e-5f) return i;
  return -1;
}
static NSURL *wave(NSString *name, int root, int loop) {  // 441 Hz, a tenth of a second, with a `smpl` chunk
  enum { FRAMES = 4400 };
  NSMutableData *d = [NSMutableData data];
  void (^word)(uint32_t) = ^(uint32_t v) { [d appendBytes:&v length:4]; };
  void (^half)(int) = ^(int v) { [d appendBytes:&(uint16_t){(uint16_t)v} length:2]; };
  [d appendBytes:"RIFF" length:4], word(4 + 24 + 8 + 2 * FRAMES + (root >= 0 ? 8 + 60 : 0)), [d appendBytes:"WAVEfmt " length:8], word(16);
  half(1), half(1), word(RATE), word(2 * RATE), half(2), half(16);
  if (root >= 0) {
    [d appendBytes:"smpl" length:4], word(60);
    word(0), word(0), word(0), word((uint32_t)root), word(0), word(0), word(0), word(1), word(0), word(0), word(0), word(0), word((uint32_t)loop), word(0), word(0);
  }
  [d appendBytes:"data" length:4], word(2 * FRAMES);
  for (int i = 0; i < FRAMES; i++) half((int)lround(20000 * sin(2 * M_PI * i / 100)));
  NSURL *u = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
  [d writeToURL:u atomically:YES];
  return u;
}

void check_instruments(void) {
  AVAudioUnitSampler *s = [AVAudioUnitSampler new];
  AVAudioEngine *e = byHand(s);
  CHECK([e startAndReturnError:NULL]);
  CHECK([s conformsToProtocol:@protocol(AVAudioMixing)]);
  INT(s.numberOfInputs, 0);
  NEAR(loud(render(e, 0.1), 0, 0.1, 0), 0, 0);
  [s startNote:69 withVelocity:100 onChannel:0];
  AVAudioPCMBuffer *b = render(e, 0.5);  // nothing is loaded: a tone that is made here
  CHECK(onset(b, 0) >= 0 && onset(b, 0) < 10);
  CHECK(tone(b, 0.1, 0.5, 440, 0) > 0.5);
  double full = loud(b, 0.1, 0.2, 0);
  [s stopNote:69 onChannel:0];
  b = render(e, 1);
  NEAR(loud(b, 0.9, 1, 0), 0, 1e-5);

  // Bend, volume, pan and the pedal.
  [s sendPitchBend:16383 onChannel:0];
  [s startNote:69 withVelocity:100 onChannel:0];
  CHECK(tone(render(e, 0.4), 0.1, 0.4, 440 * exp2(2 / 12.0), 0) > 0.5);
  [s sendPitchBend:8192 onChannel:0];
  [s sendController:64 withValue:127 onChannel:0];
  [s stopNote:69 onChannel:0];
  CHECK(loud(render(e, 0.4), 0.3, 0.4, 0) > full * 0.3);
  [s sendController:64 withValue:0 onChannel:0];
  render(e, 1);
  [s sendMIDIEvent:0xb0 data1:7 data2:50];
  [s startNote:69 withVelocity:100 onChannel:0];
  NEAR(loud(render(e, 0.2), 0.1, 0.2, 0) / full, 0.25, 0.02);
  [s sendController:120 withValue:0 onChannel:0];
  [s sendController:7 withValue:100 onChannel:0];
  s.stereoPan = 100;
  s.overallGain = -200;
  NEAR(s.overallGain, -90, 0);
  s.overallGain = -6.0206f;
  [s startNote:69 withVelocity:100 onChannel:0];
  b = render(e, 0.2);
  NEAR(loud(b, 0.1, 0.2, 0), 0, 1e-6);
  NEAR(loud(b, 0.1, 0.2, 1) / full, 0.5, 0.05);
  [s sendController:123 withValue:0 onChannel:0];
  s.overallGain = 0;
  s.stereoPan = 0;
  render(e, 1);

  // A sound of its own, with its key and a loop.
  NSError *error;
  CHECK([s loadInstrumentAtURL:wave(@"tone.wav", 69, 4399) error:&error]);
  [s startNote:81 withVelocity:127 onChannel:3];
  b = render(e, 0.5);
  CHECK(tone(b, 0.01, 0.5, 882, 0) > 0.95);
  NEAR(loud(b, 0.3, 0.5, 0), 20000 / 32768.0 * M_SQRT1_2 * 100 * 100 / 127.0 / 127, 0.01);  // the volume that a channel has at first
  s.globalTuning = -1200;
  CHECK(tone(render(e, 0.2), 0.01, 0.2, 441, 0) > 0.9);
  s.globalTuning = 0;
  [s stopNote:81 onChannel:3];
  render(e, 0.5);
  CHECK(([s loadAudioFilesAtURLs:@[ wave(@"a.wav", -1, 0), wave(@"b.wav", -1, 0) ] error:&error]));  // on two keys, as recorded
  [s startNote:61 withVelocity:127 onChannel:0];
  b = render(e, 0.2);
  CHECK(tone(b, 0.01, 0.09, 441, 0) > 0.95);
  NEAR(loud(b, 0.11, 0.2, 0), 0, 1e-6);  // it ends
  [s startNote:62 withVelocity:127 onChannel:0];
  INT(onset(render(e, 0.05), 0), -1);

  // A sound bank.
  NSURL *bank = fetched(@"bank.sf2");
  CHECK([s loadSoundBankInstrumentAtURL:bank program:0 bankMSB:kAUSampler_DefaultMelodicBankMSB bankLSB:0 error:&error]);
  [s startNote:57 withVelocity:127 onChannel:0];  // its zone says that 57 is the root; it loops
  CHECK(tone(render(e, 0.4), 0.05, 0.4, 441, 0) > 0.95);
  [s stopNote:57 onChannel:0];
  render(e, 0.2);
  [s startNote:69 withVelocity:127 onChannel:0];  // the other zone: on the right, once
  b = render(e, 0.2);
  NEAR(loud(b, 0, 0.04, 0), 0, 1e-4);
  CHECK(tone(b, 0, 0.04, 441, 1) > 0.95);
  NEAR(loud(b, 0.05, 0.2, 1), 0, 1e-6);
  CHECK([s loadSoundBankInstrumentAtURL:bank program:0 bankMSB:kAUSampler_DefaultPercussionBankMSB bankLSB:0 error:&error]);
  CHECK([s loadSoundBankInstrumentAtURL:bank program:7 bankMSB:3 bankLSB:0 error:&error]);
  error = nil;
  CHECK(![s loadSoundBankInstrumentAtURL:bank program:5 bankMSB:kAUSampler_DefaultMelodicBankMSB bankLSB:0 error:&error] && error);
  error = nil;
  CHECK(![s loadSoundBankInstrumentAtURL:wave(@"no.dls", -1, 0) program:0 bankMSB:0 bankLSB:0 error:&error] && error);
  error = nil;
  CHECK(![s loadInstrumentAtURL:[NSURL fileURLWithPath:@"/none.aupreset"] error:&error] && error);
  [e stop];
  AVAudioUnitComponentManager *m = [AVAudioUnitComponentManager sharedAudioUnitComponentManager];
  INT([m componentsMatchingDescription:(AudioComponentDescription){0}].count, 0);
}

// What a SoundFont does to pitch, filter and loudness while a key sounds.
void check_modulation(void) {
  AVAudioUnitSampler *s = [AVAudioUnitSampler new];
  AVAudioEngine *e = byHand(s);
  CHECK([e startAndReturnError:NULL]);
  NSError *error;
  CHECK([s loadSoundBankInstrumentAtURL:fetched(@"moves.sf2") program:0 bankMSB:kAUSampler_DefaultMelodicBankMSB bankLSB:0 error:&error]);
  AVAudioPCMBuffer *(^play)(int, int, double) = ^(int key, int velocity, double seconds) {
    [s sendController:120 withValue:0 onChannel:0];
    [s startNote:(uint8_t)key withVelocity:(uint8_t)velocity onChannel:0];
    return render(e, seconds);
  };
  AVAudioPCMBuffer *b = play(20, 127, 0.5);
  double plain = loud(b, 0.1, 0.5, 0);
  NEAR(plain, 20000 / 32768.0 * M_SQRT1_2 * 0.1 * 100 * 100 / 127.0 / 127, 1e-4);
  CHECK(tone(b, 0, 0.5, 441, 0) > 0.99);

  // The filter: half of the 20 dB are lost, the peak is 20 dB above that.
  NEAR(loud(play(21, 127, 0.3), 0.2, 0.3, 0) / plain, pow(10, 0.5), 0.05);
  NEAR(loud(play(22, 127, 0.3), 0.2, 0.3, 0) / plain, M_SQRT1_2, 0.01);
  NEAR(loud(play(28, 127, 0.3), 0.2, 0.3, 0) / plain, 1, 0.01);  // opened by two octaves
  double quiet = loud(play(20, 32, 0.3), 0.2, 0.3, 0);
  NEAR(quiet / plain, 32 * 32 / 127.0 / 127, 1e-3);
  CHECK(loud(play(22, 32, 0.3), 0.2, 0.3, 0) / quiet < 0.2);  // and closed by a soft key

  // Vibrato, tremolo, envelope.
  b = play(23, 127, 0.6);
  CHECK(tone(b, 0.12, 0.13, 882, 0) > 0.95 && tone(b, 0.245, 0.255, 441, 0) > 0.9 && tone(b, 0.365, 0.385, 220.5, 0) > 0.95);
  b = play(24, 127, 0.6);
  NEAR(loud(b, 0.02, 0.09, 0) / plain, 1, 0.01);
  NEAR(loud(b, 0.22, 0.23, 0) / plain, pow(10, 0.5), 0.1);
  NEAR(loud(b, 0.47, 0.48, 0) / plain, pow(10, -0.5), 0.03);
  b = play(25, 127, 0.6);
  CHECK(tone(b, 0, 0.09, 882, 0) > 0.98 && tone(b, 0.35, 0.6, 441 * M_SQRT2, 0) > 0.98);
  [s stopNote:25 onChannel:0];
  CHECK(tone(render(e, 0.2), 0.02, 0.06, 441, 0) > 0.95);
  b = play(84, 127, 0.1);  // held for a tenth of a second at key 60, a quarter of that two octaves higher
  CHECK(loud(b, 0.01, 0.024, 0) > plain * 0.9 && loud(b, 0.03, 0.1, 0) < plain * 1e-3);

  // Modulators of the file, and those that every file has.
  NEAR(loud(play(26, 30, 0.2), 0.1, 0.2, 0), loud(play(26, 127, 0.2), 0.1, 0.2, 0), 1e-4);
  CHECK(loud(play(26, 30, 0.2), 0.1, 0.2, 0) > plain * 0.99);
  play(27, 127, 0.1);
  [s sendController:74 withValue:64 onChannel:0];  // while it sounds; what the preset says adds to the instrument
  CHECK(tone(render(e, 0.3), 0.01, 0.3, 441 * M_SQRT2, 0) > 0.98);
  CHECK(tone(play(20, 127, 0.3), 0, 0.3, 441 * exp2(0.25), 0) > 0.98);
  [s sendController:121 withValue:0 onChannel:0];
  CHECK(tone(play(20, 127, 0.5), 0, 0.5, 441, 0) > 0.99);
  [s sendController:1 withValue:127 onChannel:0];
  CHECK(tone(render(e, 0.5), 0, 0.5, 441, 0) < 0.6);
  [s sendController:1 withValue:0 onChannel:0];
  CHECK(tone(render(e, 0.5), 0, 0.5, 441, 0) > 0.99);
  [s sendPressure:127 onChannel:0];
  CHECK(tone(render(e, 0.5), 0, 0.5, 441, 0) < 0.6);
  [s sendPressure:0 onChannel:0];
  [s sendPitchBend:16383 onChannel:0];
  CHECK(tone(render(e, 0.5), 0.01, 0.5, 441 * exp2(2 / 12.0), 0) > 0.99);
  [s sendPitchBend:8192 onChannel:0];
  [s sendController:10 withValue:127 onChannel:0];
  b = render(e, 0.1);
  CHECK(loud(b, 0.01, 0.1, 0) < plain * 0.02 && loud(b, 0.01, 0.1, 1) > plain);
  [s sendController:10 withValue:96 onChannel:0];  // half of the way
  b = render(e, 0.1);
  NEAR(loud(b, 0.01, 0.1, 0) / loud(b, 0.01, 0.1, 1), tan(M_PI / 8), 0.01);
  [e stop];
}

void check_sequences(void) {
  AVAudioUnitSampler *s = [AVAudioUnitSampler new];
  AVAudioEngine *e = byHand(s);
  AVAudioSequencer *q = [[AVAudioSequencer alloc] initWithAudioEngine:e];
  NSError *error;
  NEAR([q secondsForBeats:4], 2, 1e-9);  // 120 beats a minute
  CHECK([q loadFromURL:fetched(@"song.mid") options:0 error:&error]);
  INT(q.tracks.count, 2);
  INT(q.tempoTrack.timeResolution, 480);
  SAME(q.userInfo[AVAudioSequencerInfoDictionaryKeyTitle], @"Title");
  NEAR([q.userInfo[AVAudioSequencerInfoDictionaryKeyTempo] doubleValue], 120, 1e-6);
  AVMusicTrack *t = q.tracks.lastObject;
  NEAR(t.lengthInBeats, 2, 1e-9);
  NEAR(t.lengthInSeconds, 0.75, 1e-6);  // the second beat is twice as fast
  NEAR([q beatsForSeconds:0.75], 2, 1e-6);
  NSMutableString *all = [NSMutableString string];
  [t enumerateEventsInRange:AVMakeBeatRange(0, AVMusicTimeStampEndOfTrack) usingBlock:^(AVMusicEvent *v, AVMusicTimeStamp *beat, BOOL *remove) {
    if ([v isKindOfClass:AVMIDINoteEvent.class]) [all appendFormat:@"%g:%u/%u-%g ", *beat, ((AVMIDINoteEvent *)v).channel, ((AVMIDINoteEvent *)v).key, ((AVMIDINoteEvent *)v).duration];
    else if ([v isKindOfClass:AVMIDIProgramChangeEvent.class]) [all appendFormat:@"%g:p%u ", *beat, ((AVMIDIProgramChangeEvent *)v).programNumber];
    else if ([v isKindOfClass:AVMIDISysexEvent.class]) [all appendFormat:@"%g:x%u ", *beat, ((AVMIDISysexEvent *)v).sizeInBytes];
  }];
  SAME(all, @"0:p16 0:0/69-0.5 1:1/72-1 2:x3 ");

  // Played to the frame.
  CHECK([e startAndReturnError:NULL]);
  CHECK(!q.playing);
  render(e, 0.1);
  CHECK([q startAndReturnError:&error] && q.playing);
  AVAudioPCMBuffer *b = render(e, 1);
  CHECK(onset(b, 0) >= 0 && onset(b, 0) < 10);
  CHECK(tone(b, 0.05, 0.25, 440, 0) > 0.3);
  NEAR(loud(b, 0.45, 0.499, 0), 0, 1e-4);  // it ended at a quarter of a second
  NEAR(onset(b, (int)(0.45 * RATE)), 0.5 * RATE, 10);
  CHECK(tone(b, 0.55, 0.75, 440 * exp2(3 / 12.0), 0) > 0.3);
  NEAR(q.currentPositionInSeconds, 1, 1e-6);
  NEAR(q.currentPositionInBeats, 3, 1e-6);
  uint64_t host = [q hostTimeForBeats:3 error:&error];
  NEAR([q beatsForHostTime:host error:&error], 3, 1e-3);
  [q stop];
  CHECK(!q.playing && [q hostTimeForBeats:1 error:&error] == 0);
  render(e, 0.5);

  // Faster, from the middle.
  q.currentPositionInBeats = 1;
  NEAR(q.currentPositionInSeconds, 0.5, 1e-6);
  q.rate = 2;
  [q startAndReturnError:NULL];
  b = render(e, 0.4);
  CHECK(onset(b, 0) >= 0 && onset(b, 0) < 10);
  NEAR(q.currentPositionInSeconds, 1.3, 1e-6);
  [q stop];
  q.rate = 1;
  render(e, 1);

  // Tracks made by hand: loops, offsets, silence, users' events.
  AVAudioSequencer *o = [[AVAudioSequencer alloc] initWithAudioEngine:e];
  AVMusicTrack *one = [o createAndAppendTrack], *two = [o createAndAppendTrack];
  one.destinationAudioUnit = s;
  two.destinationAudioUnit = s;
  [o.tempoTrack addEvent:[[AVExtendedTempoEvent alloc] initWithTempo:60] atBeat:0];
  CHECK(thrown(^{ [o.tempoTrack addEvent:[[AVMIDINoteEvent alloc] initWithChannel:0 key:1 velocity:1 duration:1] atBeat:0]; }));
  [s loadInstrumentAtURL:wave(@"tone.wav", 69, 4399) error:NULL];
  AVMIDINoteEvent *note = [[AVMIDINoteEvent alloc] initWithChannel:0 key:69 velocity:127 duration:0.05];
  [one addEvent:note atBeat:0.1];
  note.key = 81;  // the track has a copy
  [two addEvent:note atBeat:0.1];
  [two addEvent:[[AVMusicUserEvent alloc] initWithData:[@"mine" dataUsingEncoding:NSUTF8StringEncoding]] atBeat:0.2];
  NEAR(one.lengthInBeats, 0.15, 1e-9);
  one.loopRange = AVMakeBeatRange(0, 0.25);
  one.loopingEnabled = YES;
  one.numberOfLoops = 3;
  two.muted = YES;
  [o startAndReturnError:NULL];
  b = render(e, 1.2);
  for (int i = 0; i < 3; i++) {
    NEAR(onset(b, (int)((0.25 * i + (i ? -0.02 : 0)) * RATE)), (0.1 + 0.25 * i) * RATE, 4);
    CHECK(tone(b, 0.11 + 0.25 * i, 0.14 + 0.25 * i, 441, 0) > 0.9);
  }
  INT(onset(b, (int)(0.8 * RATE)), -1);
  [o stop];
  two.muted = NO;
  two.soloed = YES;
  two.offsetTime = 0.3;
  __block NSString *heard;
  __block double when = 0;
  [o setUserCallback:^(AVMusicTrack *track, NSData *data, AVMusicTimeStamp beat) {
    when = beat;
    heard = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
  }];
  o.currentPositionInBeats = 0;
  [o startAndReturnError:NULL];
  b = render(e, 0.6);
  NEAR(onset(b, 0), 0.4 * RATE, 4);
  CHECK(tone(b, 0.41, 0.44, 882, 0) > 0.9);
  WAIT(heard);
  SAME(heard, @"mine");
  NEAR(when, 0.2, 1e-9);
  [o stop];
  [e stop];

  // Edits.
  [one cutEventsInRange:AVMakeBeatRange(0, 0.05)];
  NEAR(one.lengthInBeats, 0.1, 1e-9);
  [one copyEventsInRange:AVMakeBeatRange(0, AVMusicTimeStampEndOfTrack) fromTrack:two insertAtBeat:0];
  [one moveEventsInRange:AVMakeBeatRange(0, 0.15) byAmount:1];
  __block int count = 0;
  [one enumerateEventsInRange:AVMakeBeatRange(0, AVMusicTimeStampEndOfTrack) usingBlock:^(AVMusicEvent *v, AVMusicTimeStamp *beat, BOOL *remove) {
    count++;
    *remove = [v isKindOfClass:AVMusicUserEvent.class];
  }];
  INT(count, 3);
  count = 0;
  [one enumerateEventsInRange:AVMakeBeatRange(0, AVMusicTimeStampEndOfTrack) usingBlock:^(AVMusicEvent *v, AVMusicTimeStamp *beat, BOOL *remove) { count++; }];
  INT(count, 2);
  [one clearEventsInRange:AVMakeBeatRange(0, 10)];
  one.lengthInBeats = 0;
  NEAR(one.lengthInBeats, 0, 0);

  // Files: written, and read again.
  NSURL *out = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"out.mid"]];
  [NSFileManager.defaultManager removeItemAtURL:out error:NULL];
  CHECK([q writeToURL:out SMPTEResolution:0 replaceExisting:NO error:&error]);
  CHECK(![q writeToURL:out SMPTEResolution:0 replaceExisting:NO error:&error]);
  AVAudioSequencer *again = [AVAudioSequencer new];
  CHECK([again loadFromURL:out options:0 error:&error]);
  INT(again.tracks.count, 2);
  NEAR(again.tracks.lastObject.lengthInSeconds, 0.75, 1e-6);
  SAME([again dataWithSMPTEResolution:0 error:NULL], [NSData dataWithContentsOfURL:out]);
  error = nil;
  CHECK(![again startAndReturnError:&error] && error);
  CHECK([again loadFromURL:fetched(@"both.mid") options:AVMusicSequenceLoadSMF_ChannelsToTracks error:NULL]);
  INT(again.tracks.count, 2);
  CHECK([again loadFromURL:fetched(@"both.mid") options:0 error:NULL]);
  INT(again.tracks.count, 1);
  CHECK(![again loadFromData:[@"no file" dataUsingEncoding:NSUTF8StringEncoding] options:0 error:&error]);
}

void check_midi(void) {
  NSError *error;
  AVMIDIPlayer *p = [[AVMIDIPlayer alloc] initWithContentsOfURL:fetched(@"song.mid") soundBankURL:fetched(@"bank.sf2") error:&error];
  SAME(error, nil);
  NEAR(p.duration, 0.75, 1e-6);
  NEAR(p.rate, 1, 0);
  [p prepareToPlay];
  __block int ended = 0;
  NSDate *began = [NSDate date];
  [p play:^{ ended++; }];
  CHECK(p.playing);
  WAIT(ended);
  CHECK(-began.timeIntervalSinceNow > 0.7);
  CHECK(!p.playing);
  NEAR(p.currentPosition, 0.75, 0.01);
  p.currentPosition = 0.1;
  p.rate = 0.5;
  [p play:nil];
  rest(0.3);
  CHECK(p.currentPosition > 0.12);
  [p stop];
  CHECK(!p.playing);
  CHECK([[AVMIDIPlayer alloc] initWithData:[NSData dataWithContentsOfURL:remote(@"both.mid")] soundBankURL:nil error:NULL]);
  SAME([[AVMIDIPlayer alloc] initWithData:[NSData data] soundBankURL:nil error:&error], nil);
  CHECK(error);
}

static AVAudioPCMBuffer *from(AVAudioSequencer *q, AVAudioEngine *e, double beat, double seconds) {
  q.currentPositionInBeats = beat;
  [q startAndReturnError:NULL];
  AVAudioPCMBuffer *b = render(e, seconds);
  [q stop];
  return b;
}
// What lies at the edges: of a cycle, of a note, of what a file can hold.
void check_edges(void) {
  AVAudioUnitSampler *s = [AVAudioUnitSampler new];
  AVAudioEngine *e = byHand(s);
  [s loadInstrumentAtURL:wave(@"tone.wav", 69, 4399) error:NULL];
  AVAudioSequencer *q = [[AVAudioSequencer alloc] initWithAudioEngine:e];
  AVMusicTrack *t = [q createAndAppendTrack];
  t.destinationAudioUnit = s;
  [e startAndReturnError:NULL];
  [q.tempoTrack addEvent:[[AVExtendedTempoEvent alloc] initWithTempo:60] atBeat:0];
  // In the last half of a frame of the first thousand, and one without a length: it is heard, and ends.
  [t addEvent:[[AVMIDINoteEvent alloc] initWithChannel:0 key:69 velocity:127 duration:0.05] atBeat:999.7 / RATE];
  [t addEvent:[[AVMIDINoteEvent alloc] initWithChannel:0 key:69 velocity:127 duration:0] atBeat:0.5];
  AVAudioPCMBuffer *b = from(q, e, 0, 1);
  NEAR(onset(b, 0), 1000, 3);
  NEAR(onset(b, (int)(0.4 * RATE)), 0.5 * RATE, 3);
  NEAR(loud(b, 0.8, 1, 0), 0, 1e-5);
  // Rates that are none change nothing.
  q.rate = 0, q.rate = NAN, q.rate = -1;
  NEAR(q.rate, 1, 0);

  // Bytes as they are stay so in a file that is written.
  CHECK([q loadFromURL:fetched(@"escape.mid") options:0 error:NULL]);
  NSData *d = [q dataWithSMPTEResolution:0 error:NULL];
  CHECK([d rangeOfData:[NSData dataWithBytes:"\xf7\x02\xf3\x01" length:4] options:0 range:NSMakeRange(0, d.length)].length);
  CHECK([d rangeOfData:[NSData dataWithBytes:"\xf0\x03\x01\x02\xf7" length:5] options:0 range:NSMakeRange(0, d.length)].length);

  // A long piece: ten thousand tempos, and seventy thousand volumes before the last one, which is the loud one.
  CHECK([q loadFromURL:fetched(@"long.mid") options:0 error:NULL]);
  t = q.tracks.lastObject;
  t.destinationAudioUnit = s;
  NSDate *began = [NSDate date];
  b = from(q, e, 200, 0.4);
  CHECK(onset(b, 0) >= 0 && loud(b, 0, 0.1, 0) > 0.1);
  NEAR(loud(b, 0.35, 0.4, 0), 0, 1e-5);
  b = from(q, e, 0, 1);  // thirty thousand notes in half a second: all end
  CHECK(-began.timeIntervalSinceNow < 6 * slowness());
  [s sendController:7 withValue:127 onChannel:0];
  render(e, 1);
  NEAR(loud(render(e, 0.1), 0, 0.1, 0), 0, 1e-5);
  [e stop];
}
