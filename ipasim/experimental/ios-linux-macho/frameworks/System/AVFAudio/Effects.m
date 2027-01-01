// The units that change sound on its way. How each one sounds is only said in words in the documentation; the formulas are public ones, named in Signal.h.
#import "AVFAudio_Private.h"
#include <math.h>
#include <stdlib.h>

@implementation AVAudioUnit {
  AudioComponentDescription _component;
}
- (instancetype)_initApxDescription:(AudioComponentDescription)desc {
  if ((self = [super init])) _component = desc;
  return self;
}
- (AudioComponentDescription)audioComponentDescription {
  if (!_component.componentType) apx_gap("AVAudioUnit: no system audio component");
  return _component;
}
- (NSString *)name { return NSStringFromClass(self.class); }  // UNDOCUMENTED, as the next two
- (NSString *)manufacturerName { return @"Apple"; }
- (NSUInteger)version { return 1; }
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  if (_component.componentType) apx_gap("AVAudioUnit: a component by its description (the sound goes through it unchanged)");
  [self _apxInput:frames to:to];
}
@end

@implementation AVAudioUnitEffect
- (instancetype)initWithAudioComponentDescription:(AudioComponentDescription)desc { return [super _initApxDescription:desc]; }
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  if (_bypass || !self._apxKnown) return [super _apxRender:frames to:to];
  [self _apxInput:frames to:to];
  [self _apxWork:frames on:to shape:self._apxShape];
}
- (BOOL)_apxKnown { return NO; }
- (void)_apxWork:(UInt32)frames on:(float *const *)samples shape:(ApxShape)shape {}
@end
@implementation AVAudioUnitTimeEffect
- (instancetype)initWithAudioComponentDescription:(AudioComponentDescription)desc { return [super _initApxDescription:desc]; }
@end

// UNDOCUMENTED: out-of-range settings saturate at the documented endpoints.
#define PARAMETER(type, name, Name, low, high) \
  @synthesize name = _##name; \
  - (type)name { @synchronized (self) { return _##name; } } \
  - (void)set##Name:(type)value { @synchronized (self) { if (!isnan(value)) _##name = MAX(low, MIN(high, value)); } }

// ---- Time ----
@implementation AVAudioUnitVarispeed {
  ApxAudioFeed *_feed;
}
- (instancetype)init {
  if ((self = [super init])) {
    _rate = 1;
    _feed = [ApxAudioFeed new];
  }
  return self;
}
PARAMETER(float, rate, Rate, 0.25f, 4)
- (void)reset {
  [super reset];
  ApxAudioLock();
  [_feed reset];
  ApxAudioUnlock();
}
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  ApxShape shape = self._apxShape;
  [_feed give:frames to:to shape:shape from:shape speed:self.bypass ? 1 : self.rate source:^(UInt32 n, float *const *planes) { [self _apxInput:n to:planes]; }];
}
@end

@implementation AVAudioUnitTimePitch {
  ApxAudioFeed *_feed;
  ApxStretch _stretch;
  ApxShape _shape;  // that it is for
  float _parts;
  const float *_ready;  // of the last step, what was not given yet
  int _left;
}
- (instancetype)init {
  if ((self = [super init])) {
    _rate = 1;
    _overlap = 8;
    _feed = [ApxAudioFeed new];
  }
  return self;
}
- (void)dealloc { ApxStretchEnd(&_stretch); }
PARAMETER(float, rate, Rate, 1.f / 32, 32)
PARAMETER(float, overlap, Overlap, 3, 32)
PARAMETER(float, pitch, Pitch, -2400, 2400)
- (void)_apxForget {
  ApxStretchEnd(&_stretch);
  _left = 0;
}
- (void)reset {
  [super reset];
  ApxAudioLock();
  [_feed reset];
  [self _apxForget];
  ApxAudioUnlock();
}
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  // The sound is stretched to what the pitch then takes back: an octave up is twice as many frames, given twice as fast.
  ApxShape shape = self._apxShape;
  double up = self.bypass ? 1 : pow(2, self.pitch / 1200), speed = (self.bypass ? 1 : self.rate) / up;
  if (_stretch.channels && (_shape.channels != shape.channels || _shape.rate != shape.rate || _parts != self.overlap)) [self _apxForget];
  [_feed give:frames to:to shape:shape from:shape speed:up source:^(UInt32 n, float *const *planes) {
    if (!self->_stretch.channels) {
      if (speed == 1) return [self _apxInput:n to:planes];
      self->_shape = shape;
      self->_parts = self.overlap;
      if (!ApxStretchBegin(&self->_stretch, (int)shape.channels, shape.rate, self->_parts)) return;
    }
    for (UInt32 done = 0; done < n;) {
      if (!self->_left) {
        for (int64_t need; (need = ApxStretchNeeds(&self->_stretch, speed)) > 0;) {
          UInt32 some = (UInt32)MIN(need, APX_AUDIO_MOST);
          float **in = ApxPlanesNew(shape.channels, some), *room = ApxStretchRoom(&self->_stretch, some);
          if (!room) return free(in);
          [self _apxInput:some to:in];
          for (UInt32 i = 0; i < some; i++) for (UInt32 c = 0; c < shape.channels; c++) *room++ = in[c][i];
          free(in);
        }
        self->_ready = ApxStretchStep(&self->_stretch, speed);
        self->_left = self->_stretch.hop;
      }
      for (; self->_left && done < n; self->_left--, done++) for (UInt32 c = 0; c < shape.channels; c++) planes[c][done] = *self->_ready++;
    }
  }];
}
@end

// ---- Filters ----
@implementation AVAudioUnitEQFilterParameters
- (instancetype)init {  // UNDOCUMENTED: a band starts bypassed at 1 kHz with one octave of bandwidth
  if ((self = [super init])) {
    _frequency = 1000;
    _bandwidth = 1;
    _bypass = YES;
  }
  return self;
}
PARAMETER(float, frequency, Frequency, 20, AVAudioSession.sharedInstance.sampleRate / 2)
PARAMETER(float, bandwidth, Bandwidth, 0.05f, 5)
PARAMETER(float, gain, Gain, -96, 24)
@end
ApxBiquad ApxFilterOf(AVAudioUnitEQFilterParameters *b, double rate) {
  static const int kinds[] = {APX_PEAK, APX_LOW_PASS, APX_HIGH_PASS, APX_LOW_PASS, APX_HIGH_PASS, APX_BAND_PASS, APX_NOTCH, APX_LOW_SHELF, APX_HIGH_SHELF, APX_LOW_SHELF, APX_HIGH_SHELF};
  AVAudioUnitEQFilterType type = b.filterType;
  if (type < 0 || type > AVAudioUnitEQFilterTypeResonantHighShelf) return (ApxBiquad){.b0 = 1};
  BOOL plain = type == AVAudioUnitEQFilterTypeLowPass || type == AVAudioUnitEQFilterTypeHighPass || type == AVAudioUnitEQFilterTypeLowShelf || type == AVAudioUnitEQFilterTypeHighShelf;
  return ApxBiquadMake(kinds[type], rate, b.frequency, plain ? 0 : b.bandwidth, b.gain);
}
@implementation AVAudioUnitEQ {
  NSMutableData *_state;  // two values for each band and channel
}
- (instancetype)init { return [self initWithNumberOfBands:1]; }
- (instancetype)initWithNumberOfBands:(NSUInteger)count {
  if ((self = [super init])) {
    NSMutableArray *bands = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; ++i) [bands addObject:[AVAudioUnitEQFilterParameters new]];
    _bands = [bands copy];
  }
  return self;
}
PARAMETER(float, globalGain, GlobalGain, -96, 24)
- (void)reset {
  [super reset];
  ApxAudioLock();
  _state = nil;
  ApxAudioUnlock();
}
- (BOOL)_apxKnown { return YES; }
- (void)_apxWork:(UInt32)frames on:(float *const *)samples shape:(ApxShape)shape {
  NSUInteger size = _bands.count * shape.channels * 2 * sizeof(double);
  if (_state.length != size) _state = [NSMutableData dataWithLength:size];
  double (*state)[2] = _state.mutableBytes;
  for (AVAudioUnitEQFilterParameters *b in _bands) {
    BOOL works = !b.bypass;
    ApxBiquad q = ApxFilterOf(b, shape.rate);
    for (UInt32 c = 0; c < shape.channels; c++, state++) {
      if (works) ApxBiquadRun(&q, *state, samples[c], frames);
      else (*state)[0] = (*state)[1] = 0;
    }
  }
  float all = powf(10, self.globalGain / 20);
  if (all != 1) for (UInt32 c = 0; c < shape.channels; c++) for (UInt32 i = 0; i < frames; i++) samples[c][i] *= all;
}
@end

// ---- Echoes ----
@implementation AVAudioUnitDelay {
  ApxDelay _lines[APX_MOST_CHANNELS];
  ApxShape _shape;
}
- (instancetype)init {
  if ((self = [super init])) {
    _delayTime = 1;
    _feedback = 50;
    _lowPassCutoff = 15000;
    _wetDryMix = 100;
  }
  return self;
}
- (void)_apxForget { for (int i = 0; i < APX_MOST_CHANNELS; i++) ApxDelayEnd(&_lines[i]); _shape = (ApxShape){0}; }
- (void)dealloc { [self _apxForget]; }
PARAMETER(NSTimeInterval, delayTime, DelayTime, 0, 2)
PARAMETER(float, feedback, Feedback, -100, 100)
PARAMETER(float, lowPassCutoff, LowPassCutoff, 10, AVAudioSession.sharedInstance.sampleRate / 2)
PARAMETER(float, wetDryMix, WetDryMix, 0, 100)
- (void)reset {
  [super reset];
  ApxAudioLock();
  [self _apxForget];
  ApxAudioUnlock();
}
- (BOOL)_apxKnown { return YES; }
- (void)_apxWork:(UInt32)frames on:(float *const *)samples shape:(ApxShape)shape {
  if (_shape.channels != shape.channels || _shape.rate != shape.rate) {
    [self _apxForget];
    for (UInt32 c = 0; c < shape.channels; c++) if (!ApxDelayBegin(&_lines[c], (int64_t)(2 * shape.rate) + 1)) return [self _apxForget];
    _shape = shape;
  }
  double wet = self.wetDryMix / 100, keep = exp(-2 * M_PI * self.lowPassCutoff / shape.rate);
  for (UInt32 c = 0; c < shape.channels; c++) ApxDelayRun(&_lines[c], samples[c], frames, llround(self.delayTime * shape.rate), self.feedback / 100, keep, 1 - wet, wet);
}
@end

double ApxReverbSeconds(AVAudioUnitReverbPreset preset) {
  switch (preset) {  // UNDOCUMENTED: how long each one is heard
    case AVAudioUnitReverbPresetSmallRoom: return 0.4;
    case AVAudioUnitReverbPresetMediumRoom: return 0.7;
    case AVAudioUnitReverbPresetLargeRoom: return 1;
    case AVAudioUnitReverbPresetLargeRoom2: return 1.2;
    case AVAudioUnitReverbPresetLargeHall: return 2.6;
    case AVAudioUnitReverbPresetLargeHall2: return 3;
    case AVAudioUnitReverbPresetPlate: return 1.5;
    case AVAudioUnitReverbPresetMediumChamber: return 1.1;
    case AVAudioUnitReverbPresetLargeChamber: return 1.6;
    case AVAudioUnitReverbPresetCathedral: return 5;
    default: return 1.8;
  }
}
@implementation AVAudioUnitReverb {
  ApxRoom _rooms[APX_MOST_CHANNELS];
  ApxShape _shape;
  double _seconds;
}
- (instancetype)init {
  if ((self = [super init])) [self loadFactoryPreset:AVAudioUnitReverbPresetMediumHall];
  return self;
}
- (void)_apxForget { for (int i = 0; i < APX_MOST_CHANNELS; i++) ApxRoomEnd(&_rooms[i]); _shape = (ApxShape){0}; }
- (void)dealloc { [self _apxForget]; }
PARAMETER(float, wetDryMix, WetDryMix, 0, 100)
- (void)loadFactoryPreset:(AVAudioUnitReverbPreset)preset { _seconds = ApxReverbSeconds(preset); }
- (void)reset {
  [super reset];
  ApxAudioLock();
  [self _apxForget];
  ApxAudioUnlock();
}
- (BOOL)_apxKnown { return YES; }
- (void)_apxWork:(UInt32)frames on:(float *const *)samples shape:(ApxShape)shape {
  if (_shape.channels != shape.channels || _shape.rate != shape.rate) {
    [self _apxForget];
    for (UInt32 c = 0; c < shape.channels; c++) if (!ApxRoomBegin(&_rooms[c], shape.rate, (int)c)) return [self _apxForget];
    _shape = shape;
  }
  for (UInt32 c = 0; c < shape.channels; c++) ApxRoomRun(&_rooms[c], samples[c], frames, _seconds, shape.rate, self.wetDryMix / 100);
}
@end

@implementation AVAudioUnitDistortion
- (instancetype)init {
  if ((self = [super init])) {
    _preGain = -6;
    _wetDryMix = 50;
  }
  return self;
}
PARAMETER(float, preGain, PreGain, -80, 20)
PARAMETER(float, wetDryMix, WetDryMix, 0, 100)
- (void)loadFactoryPreset:(AVAudioUnitDistortionPreset)preset { apx_gap("AVAudioUnitDistortion: presets (all sound the same: loud parts are bent)"); }
- (BOOL)_apxKnown { return YES; }
- (void)_apxWork:(UInt32)frames on:(float *const *)samples shape:(ApxShape)shape {
  float gain = powf(10, self.preGain / 20) * 4, wet = self.wetDryMix / 100;
  for (UInt32 c = 0; c < shape.channels; c++) for (UInt32 i = 0; i < frames; i++) samples[c][i] = samples[c][i] * (1 - wet) + tanhf(samples[c][i] * gain) * wet;
}
@end
