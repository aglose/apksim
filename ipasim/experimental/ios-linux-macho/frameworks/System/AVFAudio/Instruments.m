// Instruments: what comes in is MIDI, and Synth.c makes sound of it. UNDOCUMENTED: what an instrument plays that has nothing loaded; here tones that are
// made for each kind of General MIDI's programs, and drums on channel 10 (9, as they are counted here) unless it is a sampler.
#import <AudioToolbox/AudioToolbox.h>
#import "AVFAudio_Private.h"
#include <math.h>
#include <stdlib.h>
#include "Synth.h"

@interface AVAudioUnit ()
- (instancetype)_initApxDescription:(AudioComponentDescription)desc __attribute__((objc_method_family(init)));
@end

// An instrument with what its sounds lie in.
@interface ApxSounds : NSObject {
 @package
  ApxInstrument _instrument;
  id _keeps;
}
@end
@implementation ApxSounds
- (void)dealloc { ApxInstrumentEnd(&_instrument); }
@end

typedef struct { double after; ApxMidiMessage message; } Waiting;
enum { MOST_WAITING = 65536 };

@interface AVAudioUnitMIDIInstrument () {
 @package
  ApxSynth *_synth;
  ApxAudioFeed *_feed;
  ApxSounds *_one;  // a sampler's, for every channel and program; nil: programs
  NSData *_bank;
  NSMutableDictionary<NSNumber *, ApxSounds *> *_programs;  // by bank and program
  int _bankOf[16], _programOf[16];
  Waiting *_waiting;
  size_t _waits, _room;
  double _loud, _side;  // a sampler's
}
@end
static NSError *unloadable(OSStatus status, NSString *why) {  // UNDOCUMENTED: the domain and the numbers
  return [NSError errorWithDomain:NSOSStatusErrorDomain code:status userInfo:@{NSLocalizedDescriptionKey : why}];
}
@implementation AVAudioUnitMIDIInstrument
APX_MIXING
- (instancetype)initWithAudioComponentDescription:(AudioComponentDescription)desc {
  if ((self = [super _initApxDescription:desc])) [self _apxSetUp];
  return self;
}
- (instancetype)init {
  if ((self = [super init])) [self _apxSetUp];
  return self;
}
- (void)_apxSetUp {
  _synth = calloc(1, sizeof *_synth);
  if (!_synth) [NSException raise:NSMallocException format:@"There is no memory for an instrument."];
  ApxSynthBegin(_synth, 44100);
  _feed = [ApxAudioFeed new];
  _programs = [NSMutableDictionary dictionary];
  _loud = 1;
}
- (void)dealloc {
  free(_synth);
  free(_waiting);
}
- (NSUInteger)numberOfInputs { return 0; }
- (void)reset {
  [super reset];
  ApxAudioLock();
  [self _apxQuiet];
  [_feed reset];
  ApxAudioUnlock();
}
- (void)_apxStopped { [self _apxQuiet]; }
- (void)_apxQuiet {
  ApxSynthQuiet(_synth);
  _waits = 0;
}
- (BOOL)_apxDrums:(int)channel { return channel == 9; }
// The instrument for a channel's program. The banks of General MIDI 2: 120 is drums, 121 the others. SoundFonts have drums in bank 128.
- (ApxSounds *)_apxSoundsOf:(int)channel {
  if (_one) return _one;
  int msb = _bankOf[channel] >> 7, lsb = _bankOf[channel] & 0x7f, program = _programOf[channel];
  BOOL drums = msb == kAUSampler_DefaultPercussionBankMSB || (msb != kAUSampler_DefaultMelodicBankMSB && [self _apxDrums:channel]);
  int bank = drums ? 128 : msb == kAUSampler_DefaultMelodicBankMSB ? lsb : msb;
  NSNumber *name = @(bank << 8 | program);
  ApxSounds *s = _programs[name];
  if (s) return s;
  s = [ApxSounds new];
  int wrong = APX_BANK_NONE;
  if (_bank) {
    s->_keeps = _bank;
    // One that the file does not have is played by the nearest one it has: the first bank, the first drums.
    int tries[3][2] = {{bank, program}, {drums ? 128 : 0, drums ? 0 : program}, {0, 0}};
    for (int i = 0; i < 3 && wrong == APX_BANK_NONE; i++) wrong = ApxSoundFontRead(_bank.bytes, _bank.length, tries[i][0], tries[i][1], &s->_instrument);
  } else if (ApxToneMake(program, drums, &s->_instrument)) {
    wrong = APX_BANK_FINE;
  }
  if (wrong) apx_log([NSString stringWithFormat:@"no sound for program %d of bank %d", program, bank].UTF8String);
  return _programs[name] = s;
}
- (void)_apxDo:(ApxMidiMessage)m {
  int channel = m.status & 15;
  switch (m.status & 0xf0) {
    case 0x80: return ApxSynthNote(_synth, channel, m.a, 0);
    case 0x90:
      if (m.b) _synth->channels[channel].instrument = &[self _apxSoundsOf:channel]->_instrument;
      return ApxSynthNote(_synth, channel, m.a, m.b);
    case 0xb0:
      if (m.a == 0) _bankOf[channel] = m.b << 7 | (_bankOf[channel] & 0x7f);
      else if (m.a == 32) _bankOf[channel] = (_bankOf[channel] & ~0x7f) | m.b;
      return ApxSynthControl(_synth, channel, m.a, m.b);
    case 0xa0: return ApxSynthPress(_synth, channel, m.a, m.b);
    case 0xc0: _programOf[channel] = m.a; return;
    case 0xd0: return ApxSynthPress(_synth, channel, -1, m.a);
    case 0xe0: return ApxSynthBend(_synth, channel, m.b << 7 | m.a);
    default: return;
  }
}
- (void)_apxSend:(ApxMidiMessage)m after:(double)seconds {
  m.a &= 0x7f;
  m.b &= 0x7f;
  // A key that is let go still finds a place when there is none for others, or its note would never end. But when nobody renders, nobody takes them away.
  if (_waits >= ((m.status & 0xf0) == 0x80 ? 4 * MOST_WAITING : MOST_WAITING)) return;
  if (_waits == _room) {
    size_t more = _room ? _room * 2 : 64;
    Waiting *all = realloc(_waiting, more * sizeof *all);
    if (!all) return;
    _waiting = all;
    _room = more;
  }
  size_t i = _waits++;
  for (; i && _waiting[i - 1].after > seconds; i--) _waiting[i] = _waiting[i - 1];
  _waiting[i] = (Waiting){seconds, m};
}
- (void)_apxNow:(ApxMidiMessage)m {
  ApxAudioLock();
  [self _apxSend:m after:0];
  ApxAudioUnlock();
}
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  ApxShape shape = self._apxShape;
  if (!shape.channels) return;
  if (_synth->rate != shape.rate) {
    ApxSynthQuiet(_synth);
    _synth->rate = shape.rate;
  }
  float **own = ApxPlanesNew(2, frames);
  double since = (double)(_at - _lastFrame);  // frames of this cycle that were given already
  size_t next = 0;
  for (UInt32 done = 0; done < frames;) {
    UInt32 until = frames;
    while (next < _waits) {
      double at = _waiting[next].after * shape.rate - since;
      if (at >= frames) break;
      if (at > done + 0.5) {
        until = (UInt32)MIN(frames, lround(at));
        break;
      }
      ApxMidiMessage m = _waiting[next++].message;
      [self _apxDo:m];
    }
    ApxSynthRun(_synth, own[0] + done, own[1] + done, until - done);
    done = until;
  }
  // What lies in the last half of a frame belongs to this cycle: in the next one its time would mean another place.
  while (next < _waits && _waiting[next].after * shape.rate - since < frames) [self _apxDo:_waiting[next++].message];
  // What is left belongs to a part of this cycle that nobody has asked for so far.
  memmove(_waiting, _waiting + next, (_waits - next) * sizeof *_waiting);
  _waits -= next;
  double left = _loud * MIN(1, 1 - _side), right = _loud * MIN(1, 1 + _side);
  for (UInt32 i = 0; i < frames; i++) {
    float l = (float)(own[0][i] * left), r = (float)(own[1][i] * right);
    if (shape.channels == 1) to[0][i] = (l + r) / 2;
    else to[0][i] = l, to[1][i] = r;
  }
  free(own);
}
- (BOOL)_apxBank:(NSURL *)url error:(NSError **)error {
  NSData *file = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error];
  if (!file) return NO;
  if (ApxSoundFontCount(file.bytes, file.length) < 0) {
    apx_gap("AVFAudio: a sound bank that is no SoundFont 2 file (DLS is not read)");
    if (error) *error = unloadable(kAudioFileUnsupportedFileTypeError, @"The sound bank is no SoundFont 2 file.");
    return NO;
  }
  ApxAudioLock();
  [self _apxForget];
  _bank = file;
  ApxAudioUnlock();
  return YES;
}
- (void)_apxForget {
  for (ApxSounds *s in _programs.allValues) ApxSynthForget(_synth, &s->_instrument);
  [_programs removeAllObjects];
  if (_one) ApxSynthForget(_synth, &_one->_instrument);
  _one = nil;
}
- (void)startNote:(uint8_t)note withVelocity:(uint8_t)velocity onChannel:(uint8_t)channel { [self _apxNow:(ApxMidiMessage){0x90 | (channel & 15), note, velocity}]; }
- (void)stopNote:(uint8_t)note onChannel:(uint8_t)channel { [self _apxNow:(ApxMidiMessage){0x80 | (channel & 15), note, 0}]; }
- (void)sendController:(uint8_t)c withValue:(uint8_t)v onChannel:(uint8_t)channel { [self _apxNow:(ApxMidiMessage){0xb0 | (channel & 15), c, v}]; }
- (void)sendPitchBend:(uint16_t)v onChannel:(uint8_t)channel { [self _apxNow:(ApxMidiMessage){0xe0 | (channel & 15), v & 0x7f, v >> 7 & 0x7f}]; }
- (void)sendPressure:(uint8_t)v onChannel:(uint8_t)channel { [self _apxNow:(ApxMidiMessage){0xd0 | (channel & 15), v, 0}]; }
- (void)sendPressureForKey:(uint8_t)key withValue:(uint8_t)v onChannel:(uint8_t)channel { [self _apxNow:(ApxMidiMessage){0xa0 | (channel & 15), key, v}]; }
- (void)sendProgramChange:(uint8_t)program onChannel:(uint8_t)channel { [self _apxNow:(ApxMidiMessage){0xc0 | (channel & 15), program, 0}]; }
- (void)sendProgramChange:(uint8_t)program bankMSB:(uint8_t)msb bankLSB:(uint8_t)lsb onChannel:(uint8_t)channel {
  [self sendController:0 withValue:msb onChannel:channel];
  [self sendController:32 withValue:lsb onChannel:channel];
  [self sendProgramChange:program onChannel:channel];
}
- (void)sendMIDIEvent:(uint8_t)status data1:(uint8_t)a data2:(uint8_t)b { [self _apxNow:(ApxMidiMessage){status, a, b}]; }
- (void)sendMIDIEvent:(uint8_t)status data1:(uint8_t)a { [self _apxNow:(ApxMidiMessage){status, a, 0}]; }
- (void)sendMIDISysExEvent:(NSData *)data {}  // each maker's own
@end

@implementation AVAudioUnitSampler
- (BOOL)_apxDrums:(int)channel { return NO; }
- (void)_apxTake:(ApxSounds *)s {
  ApxAudioLock();
  [self _apxForget];
  _one = s;
  ApxAudioUnlock();
}
- (BOOL)loadSoundBankInstrumentAtURL:(NSURL *)url program:(uint8_t)program bankMSB:(uint8_t)msb bankLSB:(uint8_t)lsb error:(NSError **)error {
  NSData *file = url ? [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:error] : nil;
  if (!file) return NO;
  ApxSounds *s = [ApxSounds new];
  s->_keeps = file;
  int bank = msb == kAUSampler_DefaultPercussionBankMSB ? 128 : msb == kAUSampler_DefaultMelodicBankMSB ? lsb : msb;
  int wrong = ApxSoundFontRead(file.bytes, file.length, bank, program, &s->_instrument);
  if (wrong) {
    if (wrong == APX_BANK_BAD) apx_gap("AVFAudio: a sound bank that is no SoundFont 2 file (DLS is not read)");
    if (error) *error = wrong == APX_BANK_BAD ? unloadable(kAudioFileUnsupportedFileTypeError, @"The sound bank is no SoundFont 2 file.")
                                              : unloadable(kAudio_ParamError, @"The sound bank has no such instrument.");
    return NO;
  }
  [self _apxTake:s];
  return YES;
}
- (BOOL)loadInstrumentAtURL:(NSURL *)url error:(NSError **)error {
  if ([@[ @"aupreset", @"exs" ] containsObject:url.pathExtension.lowercaseString ?: @""]) {
    apx_gap("AVAudioUnitSampler: aupreset and EXS24 instruments (their formats are not public)");
    if (error) *error = unloadable(kAudioFileUnsupportedFileTypeError, @"Instruments of this kind cannot be read.");
    return NO;
  }
  return url && [self loadAudioFilesAtURLs:@[ url ] error:error];
}
// UNDOCUMENTED: where a file goes that does not say it. One alone is on the whole keyboard, with C4 (60) as it was recorded; several lie on keys one beside the
// other from there on.
- (BOOL)loadAudioFilesAtURLs:(NSArray<NSURL *> *)urls error:(NSError **)error {
  ApxSounds *s = [ApxSounds new];
  NSMutableArray *keeps = [NSMutableArray array];
  s->_keeps = keeps;
  s->_instrument.zones = calloc(urls.count + 1, sizeof(ApxZone));
  if (!s->_instrument.zones) return NO;
  int next = 60;
  for (NSURL *url in urls) {
    AVAudioFile *f = [[AVAudioFile alloc] initForReading:url commonFormat:AVAudioPCMFormatFloat32 interleaved:NO error:error];
    if (!f) return NO;
    AVAudioFramePosition most = (AVAudioFramePosition)(600 * f.processingFormat.sampleRate);  // ten minutes: it is all in memory
    AVAudioPCMBuffer *b = [[AVAudioPCMBuffer alloc] initWithPCMFormat:f.processingFormat frameCapacity:(AVAudioFrameCount)MAX(1, MIN(most, f.length))];
    if (!b || ![f readIntoBuffer:b error:error] || !b.frameLength) {
      if (error && !*error) *error = unloadable(kAudioFileInvalidFileError, @"There is no sound in the file.");
      return NO;
    }
    int channels = (int)MIN(2, b.format.channelCount), at = s->_instrument.count;
    ApxZone z = {.floats = b.floatChannelData[0], .count = b.frameLength, .stride = 1, .to = b.frameLength, .rate = b.format.sampleRate, .root = 60, .scale = 100, .highKey = 127,
                 .highVelocity = 127, .key = -1, .velocity = -1, .volume.release = 0.05};
    NSData *bytes = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
    if (!ApxWavePlace(bytes.bytes, bytes.length, &z) && urls.count > 1) {
      z.root = z.lowKey = z.highKey = MIN(127, next);
      next++;
    }
    if (z.loopFrom < 0 || z.loopTo > z.to || z.loopFrom >= z.loopTo) z.loop = 0;
    [keeps addObject:b];
    if (channels > 1) {
      ApxZone *all = realloc(s->_instrument.zones, (size_t)(at + 2 + (int)urls.count + 1) * sizeof *all);
      if (!all) return NO;
      s->_instrument.zones = all;
      z.pan = -1;
      z.decibels += 3.01;  // each side has the loudness of the middle then
      all[s->_instrument.count++] = z;
      z.floats = b.floatChannelData[1];
      z.pan = 1;
    }
    s->_instrument.zones[s->_instrument.count++] = z;
  }
  [self _apxTake:s];
  return YES;
}
#define LIMITED(name, Name, low, high, after) \
  - (void)set##Name:(float)v { \
    if (isnan(v)) return; \
    ApxAudioLock(); \
    _##name = MAX(low, MIN(high, v)); \
    after; \
    ApxAudioUnlock(); \
  }
LIMITED(overallGain, OverallGain, -90, 12, _loud = pow(10, _overallGain / 20))
LIMITED(stereoPan, StereoPan, -100, 100, _side = _stereoPan / 100)
LIMITED(globalTuning, GlobalTuning, -2400, 2400, _synth->tuning = _globalTuning)
- (float)masterGain { return _overallGain; }
- (void)setMasterGain:(float)v { self.overallGain = v; }
@end

@implementation AVAudioUnitGenerator
APX_MIXING
- (instancetype)initWithAudioComponentDescription:(AudioComponentDescription)desc { return [super _initApxDescription:desc]; }
- (NSUInteger)numberOfInputs { return 0; }
- (void)_apxRender:(UInt32)frames to:(float *const *)to { apx_gap("AVAudioUnitGenerator: the system's generators (silence)"); }
@end

NSNotificationName const AVAudioUnitComponentManagerRegistrationsChangedNotification = @"AVAudioUnitComponentManagerRegistrationsChangedNotification";
@implementation AVAudioUnitComponent
@end
@implementation AVAudioUnitComponentManager
+ (instancetype)sharedAudioUnitComponentManager {
  static AVAudioUnitComponentManager *one;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ one = [self new]; });
  return one;
}
- (NSArray *)tagNames { return @[]; }
- (NSArray *)standardLocalizedTagNames { return @[]; }
- (NSArray *)componentsMatchingPredicate:(NSPredicate *)predicate { return @[]; }
- (NSArray *)componentsPassingTest:(BOOL (^)(AVAudioUnitComponent *, BOOL *))test { return @[]; }
- (NSArray *)componentsMatchingDescription:(AudioComponentDescription)desc { return @[]; }
@end
