// The environment node: a listener, and mono sources around them, each as loud as its distance makes it and between left and right as it lies. The distance models are the
// documentation's formulas. The rest is said there in words only, so it is as simple as it can be: a place is heard by equal-power panning, whatever algorithm was chosen, so what is
// behind sounds like what is in front.
#import "AVFAudio_Private.h"
#include <math.h>
#include <stdlib.h>
#define LOCKED ApxAudioLock(); @try
#define UNLOCK @finally { ApxAudioUnlock(); }

typedef struct { double x, y, z; } Vec;
static Vec vec(AVAudio3DPoint p) { return (Vec){p.x, p.y, p.z}; }
static AVAudio3DPoint point(Vec v) { return (AVAudio3DPoint){(float)v.x, (float)v.y, (float)v.z}; }
static double dot(Vec a, Vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static Vec sum(Vec a, double k, Vec b, double l) { return (Vec){a.x * k + b.x * l, a.y * k + b.y * l, a.z * k + b.z * l}; }
static Vec cross(Vec a, Vec b) { return (Vec){a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x}; }
static BOOL unit(Vec *v) {
  double n = sqrt(dot(*v, *v));
  if (!(n > 1e-9) || !isfinite(n)) return NO;
  *v = sum(*v, 1 / n, *v, 0);
  return YES;
}
static double loud(double decibels) { return pow(10, decibels / 20); }

@interface AVAudioEnvironmentDistanceAttenuationParameters ()
- (instancetype)_initApx __attribute__((objc_method_family(init)));
@end
@implementation AVAudioEnvironmentDistanceAttenuationParameters
- (instancetype)_initApx {
  if ((self = [super init])) {
    _distanceAttenuationModel = AVAudioEnvironmentDistanceAttenuationModelInverse;
    _referenceDistance = _rolloffFactor = 1;
    _maximumDistance = 100000;
  }
  return self;
}
- (double)_apxGain:(double)distance {
  double near = MAX(1e-6, _referenceDistance), far = MAX(near, _maximumDistance), roll = _rolloffFactor > 0 ? _rolloffFactor : 0, d = MAX(near, MIN(far, distance)), g;
  switch (_distanceAttenuationModel) {
    case AVAudioEnvironmentDistanceAttenuationModelExponential: g = pow(d / near, -roll); break;
    case AVAudioEnvironmentDistanceAttenuationModelLinear: g = far > near ? 1 - roll * (d - near) / (far - near) : 1; break;
    default: g = near / (near + roll * (d - near));
  }
  return isfinite(g) ? MAX(0, MIN(1, g)) : 0;
}
@end

@interface AVAudioEnvironmentReverbParameters () {
 @package
  double _seconds;
}
- (instancetype)_initApx __attribute__((objc_method_family(init)));
@end
@implementation AVAudioEnvironmentReverbParameters
- (instancetype)_initApx {
  if ((self = [super init])) {
    _filterParameters = [AVAudioUnitEQFilterParameters new];
    [self loadFactoryReverbPreset:AVAudioUnitReverbPresetMediumHall];  // UNDOCUMENTED: which one it starts with
  }
  return self;
}
- (void)setLevel:(float)level { _level = isfinite(level) ? MAX(-40, MIN(40, level)) : 0; }
- (void)loadFactoryReverbPreset:(AVAudioUnitReverbPreset)preset { _seconds = ApxReverbSeconds(preset); }
@end

@implementation AVAudioEnvironmentNode {
  AVAudio3DPoint _listenerPosition;
  Vec _front, _up, _right;  // of the listener's head, each of length one
  ApxRoom _rooms[2];
  double _state[2][2], _roomRate;  // 0: there are no rooms
}
APX_MIXING
- (instancetype)init {
  if ((self = [super init])) {
    _outputVolume = 1;
    _distanceAttenuationParameters = [[AVAudioEnvironmentDistanceAttenuationParameters alloc] _initApx];
    _reverbParameters = [[AVAudioEnvironmentReverbParameters alloc] _initApx];
    self.listenerAngularOrientation = (AVAudio3DAngularOrientation){0, 0, 0};
  }
  return self;
}
- (void)_apxForget {
  for (int i = 0; i < 2; i++) ApxRoomEnd(&_rooms[i]);
  memset(_state, 0, sizeof _state);
  _roomRate = 0;
}
- (void)dealloc { [self _apxForget]; }
- (void)reset {
  [super reset];
  LOCKED { [self _apxForget]; } UNLOCK
}
- (AVAudioNodeBus)nextAvailableInputBus {
  AVAudioNodeBus bus = 0;
  LOCKED { while ([self _apxEdgeInto:bus]) ++bus; } UNLOCK
  return bus;
}
- (NSUInteger)numberOfInputs { LOCKED { return _in.count + 1; } UNLOCK }
- (NSArray *)applicableRenderingAlgorithms {
  return @[ @(AVAudio3DMixingRenderingAlgorithmAuto), @(AVAudio3DMixingRenderingAlgorithmEqualPowerPanning), @(AVAudio3DMixingRenderingAlgorithmStereoPassThrough) ];
}
- (void)setListenerHeadTrackingEnabled:(BOOL)on {
  if (on) apx_gap("AVAudioEnvironmentNode: following the listener's head (there are no headphones that tell of it)");
  _listenerHeadTrackingEnabled = on;
}

// ---- Where the listener looks ----
// UNDOCUMENTED: the order of the turns. It is yaw, pitch, roll, each about the head's own axis.
static void head(double yaw, double pitch, double roll, Vec *front, Vec *up, Vec *right) {
  Vec f = {sin(yaw), 0, -cos(yaw)}, u = {0, 1, 0}, r = {cos(yaw), 0, sin(yaw)};
  *front = sum(f, cos(pitch), u, sin(pitch));
  u = sum(u, cos(pitch), f, -sin(pitch));
  *up = sum(u, cos(roll), r, sin(roll));
  *right = sum(r, cos(roll), u, -sin(roll));
}
- (AVAudio3DVectorOrientation)listenerVectorOrientation { LOCKED { return (AVAudio3DVectorOrientation){point(_front), point(_up)}; } UNLOCK }
- (void)setListenerVectorOrientation:(AVAudio3DVectorOrientation)to {  // vectors that say no direction change nothing
  Vec f = vec(to.forward), u = vec(to.up);
  if (!unit(&f)) return;
  u = sum(u, 1, f, -dot(u, f));
  if (!unit(&u)) return;
  LOCKED {
    _front = f;
    _up = u;
    _right = cross(f, u);
  } UNLOCK
}
- (AVAudio3DAngularOrientation)listenerAngularOrientation {
  Vec f, u, r, level, side;
  LOCKED { f = _front; u = _up; } UNLOCK
  double yaw = fabs(f.y) > 1 - 1e-9 ? 0 : atan2(f.x, -f.z), pitch = asin(MAX(-1, MIN(1, f.y)));
  head(yaw, pitch, 0, &r, &level, &side);
  double roll = atan2(dot(u, side), dot(u, level)), k = 180 / M_PI;
  return (AVAudio3DAngularOrientation){(float)(yaw * k), (float)(pitch * k), (float)(roll * k)};
}
- (void)setListenerAngularOrientation:(AVAudio3DAngularOrientation)to {
  double k = M_PI / 180;
  if (!isfinite(to.yaw) || !isfinite(to.pitch) || !isfinite(to.roll)) return;
  LOCKED { head(to.yaw * k, to.pitch * k, to.roll * k, &_front, &_up, &_right); } UNLOCK
}
- (AVAudio3DPoint)listenerPosition { LOCKED { return _listenerPosition; } UNLOCK }
- (void)setListenerPosition:(AVAudio3DPoint)to { LOCKED { _listenerPosition = to; } UNLOCK }

// ---- Sound ----
- (void)_apxRender:(UInt32)frames to:(float *const *)to {
  ApxShape shape = self._apxShape;
  if (!shape.channels) return;
  UInt32 heard = MIN(shape.channels, 2);
  float **wet = _reverbParameters.enable ? ApxPlanesNew(heard, frames) : NULL;
  double all = isfinite(_outputVolume) ? MAX(0, _outputVolume) : 0;
  for (ApxAudioEdge *e in _in) {
    AVAudioNode *source = e->_source;
    if (!source) continue;
    BOOL says = [source conformsToProtocol:@protocol(AVAudioMixing)];
    Apx3D p = says ? e->_mixing ? e->_mixing->_place : source->_place : (Apx3D){.rate = 1};
    double volume = MAX(0, !says ? 1 : e->_mixing ? e->_mixing.volume : source->_volume) * all;
    BOOL placed = p.renderingAlgorithm != AVAudio3DMixingRenderingAlgorithmStereoPassThrough &&
                  (p.sourceMode == AVAudio3DMixingSourceModePointSource || (p.sourceMode == AVAudio3DMixingSourceModeSpatializeIfMono && source._apxShape.channels == 1));
    // UNDOCUMENTED: what else is lost on the way through an obstacle. Here it is only the loudness.
    double direct = volume * loud(p.obstruction + p.occlusion), room = wet ? volume * loud(p.occlusion) * p.reverbBlend : 0;
    if (wet) direct *= 1 - p.reverbBlend;
    if (!placed) {  // as a mixer has it; ambience that turns with the head is not made
      float **some = ApxPlanesNew(shape.channels, frames);
      [e give:frames to:some shape:shape speed:p.rate];
      for (UInt32 c = 0; c < shape.channels; c++) for (UInt32 i = 0; i < frames; i++) to[c][i] += some[c][i] * (float)direct;
      if (room > 0) for (UInt32 c = 0; c < heard; c++) for (UInt32 i = 0; i < frames; i++) wet[c][i] += some[c][i] * (float)room;
      free(some);
      e->_heard = NO;
      continue;
    }
    if (p.renderingAlgorithm != AVAudio3DMixingRenderingAlgorithmEqualPowerPanning && p.renderingAlgorithm != AVAudio3DMixingRenderingAlgorithmAuto)
      apx_gap("AVAudioEnvironmentNode: the rendering algorithms with a model of the head, and sound fields (heard by equal-power panning)");
    Vec way = sum(vec(p.position), 1, vec(_listenerPosition), -1);
    double distance = sqrt(dot(way, way)), side = distance > 1e-6 && isfinite(distance) ? dot(way, _right) / distance : 0, gain = [_distanceAttenuationParameters _apxGain:distance];
    double angle = (MAX(-1, MIN(1, side)) + 1) * M_PI / 4;
    float want[2] = {(float)(direct * gain * (heard > 1 ? cos(angle) : 1)), (float)(direct * gain * sin(angle))};
    if (!e->_heard) memcpy(e->_gains, want, sizeof want);
    e->_heard = YES;
    float **some = ApxPlanesNew(1, frames);
    [e give:frames to:some shape:(ApxShape){shape.rate, 1} speed:p.rate];
    for (UInt32 c = 0; c < heard; c++) {  // from where it was to where it is without a step
      float from = e->_gains[c], step = (want[c] - from) / (float)frames;
      for (UInt32 i = 0; i < frames; i++) to[c][i] += some[0][i] * (from + step * (float)(i + 1));
      if (room > 0) for (UInt32 i = 0; i < frames; i++) wet[c][i] += some[0][i] * (float)(room * gain);
    }
    memcpy(e->_gains, want, sizeof want);
    free(some);
  }
  if (!wet) {
    if (_roomRate) [self _apxForget];
    return;
  }
  if (_roomRate != shape.rate) {
    [self _apxForget];
    BOOL made = ApxRoomBegin(&_rooms[0], shape.rate, 0) && ApxRoomBegin(&_rooms[1], shape.rate, 1);
    if (!made) {
      [self _apxForget];
      free(wet);
      return;
    }
    _roomRate = shape.rate;
  }
  AVAudioUnitEQFilterParameters *f = _reverbParameters.filterParameters;
  ApxBiquad q = ApxFilterOf(f, shape.rate);
  float level = (float)loud(_reverbParameters.level);
  for (UInt32 c = 0; c < heard; c++) {
    ApxRoomRun(&_rooms[c], wet[c], frames, _reverbParameters->_seconds, shape.rate, 1);
    if (!f.bypass) ApxBiquadRun(&q, _state[c], wet[c], frames);
    for (UInt32 i = 0; i < frames; i++) to[c][i] += wet[c][i] * level;
  }
  free(wet);
}
@end
