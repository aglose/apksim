// Buttons, axes and pads.
#import "GC_Private.h"

@implementation GCControllerElement
- (NSArray<NSNumber *> *)_apxState { return @[]; }
- (void)_apxPut:(NSArray<NSNumber *> *)state {}
- (void)_apxTell:(NSArray<NSNumber *> *)before {}
- (BOOL)_apxFree {
  GCPhysicalInputProfile *p = _profile;
  return !p || p->_free;
}
- (BOOL)isBoundToSystemGesture { return NO; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@ %@ %@>", self.class, _name, [[self _apxState] componentsJoinedByString:@" "]]; }
@end
static float within(float v, float low) { return v > low ? MIN(v, 1) : low; }  // NaN too

@implementation GCControllerAxisInput
- (NSArray<NSNumber *> *)_apxState { return @[ @(_value) ]; }
- (void)_apxPut:(NSArray<NSNumber *> *)state { _value = within(state[0].floatValue, -1); }
- (void)_apxTell:(NSArray<NSNumber *> *)before {
  if (_value != before[0].floatValue && _valueChangedHandler) _valueChangedHandler(self, _value);
}
- (void)setValue:(float)value {
  if ([self _apxFree]) [self _apxPut:@[ @(value) ]];
}
@end

@implementation GCControllerButtonInput
- (NSArray<NSNumber *> *)_apxState { return @[ @(_value), @(_touched) ]; }
- (void)_apxPut:(NSArray<NSNumber *> *)state {
  _value = within(state[0].floatValue, 0);
  _touched = _value > 0 || (state.count > 1 && state[1].boolValue);
}
- (BOOL)isPressed { return _value > 0; }  // UNDOCUMENTED: how far down that is
- (void)_apxTell:(NSArray<NSNumber *> *)before {
  float was = before[0].floatValue;
  if (_touched != before[1].boolValue && _touchedChangedHandler) _touchedChangedHandler(self, _value, self.pressed, _touched);
  if (_value != was && _valueChangedHandler) _valueChangedHandler(self, _value, self.pressed);
  if ((_value > 0) != (was > 0) && _pressedChangedHandler) _pressedChangedHandler(self, _value, self.pressed);
}
- (void)setValue:(float)value {
  if ([self _apxFree]) [self _apxPut:@[ @(value) ]];
}
@end

@implementation GCControllerDirectionPad
- (NSArray<GCControllerElement *> *)_apxParts { return @[ _xAxis, _yAxis, _left, _right, _down, _up ]; }
- (void)_apxMake {
  _xAxis = [GCControllerAxisInput new];
  _yAxis = [GCControllerAxisInput new];
  _left = [GCControllerButtonInput new];
  _right = [GCControllerButtonInput new];
  _up = [GCControllerButtonInput new];
  _down = [GCControllerButtonInput new];
  NSArray *names = @[ @"X Axis", @"Y Axis", @"Left", @"Right", @"Down", @"Up" ];
  [[self _apxParts] enumerateObjectsUsingBlock:^(GCControllerElement *e, NSUInteger i, BOOL *stop) {
    e->_collection = self;
    e->_profile = self->_profile;
    e->_analog = self->_analog;
    e->_name = [NSString stringWithFormat:@"%@ %@", self->_name, names[i]];
    e->_aliases = [NSSet setWithObject:e->_name];
    e.localizedName = e.unmappedLocalizedName = e->_name;
  }];
}
- (NSArray<NSNumber *> *)_apxState { return @[ @(_xAxis.value), @(_yAxis.value) ]; }
- (void)_apxPut:(NSArray<NSNumber *> *)state {
  float x = within(state[0].floatValue, -1), y = within(state[1].floatValue, -1);
  if (!_analog) {
    x = (x > 0) - (x < 0);
    y = (y > 0) - (y < 0);
  }
  float parts[] = {x, y, -x, x, -y, y};
  int i = 0;
  for (GCControllerElement *e in [self _apxParts]) [e _apxPut:@[ @(parts[i++]) ]];
}
- (void)_apxTell:(NSArray<NSNumber *> *)before {
  float x = before[0].floatValue, y = before[1].floatValue, was[] = {x, y, MAX(-x, 0), MAX(x, 0), MAX(-y, 0), MAX(y, 0)};
  NSArray *parts = [self _apxParts];
  for (int i = 0; i < 6; i++) [parts[i] _apxTell:@[ @(was[i]), @(was[i] > 0) ]];
  if (_valueChangedHandler) _valueChangedHandler(self, _xAxis.value, _yAxis.value);
}
- (void)setValueForXAxis:(float)x yAxis:(float)y {
  if ([self _apxFree]) [self _apxPut:@[ @(x), @(y) ]];
}
@end
// UNDOCUMENTED: the range of a wheel. It is that of every pad here.
@implementation GCDeviceCursor
@end

@implementation GCControllerTouchpad
- (instancetype)init {
  if ((self = [super init])) {
    _button = [GCControllerButtonInput new];
    _touchSurface = [GCControllerDirectionPad new];
    _touchSurface->_analog = YES;
    [(id)_touchSurface _apxMake];
  }
  return self;
}
- (NSArray<NSNumber *> *)_apxState { return [[_touchSurface _apxState] arrayByAddingObjectsFromArray:@[ @(_button.value), @(_touchState != GCTouchStateUp) ]]; }
- (void)_apxPut:(NSArray<NSNumber *> *)state {
  [_touchSurface _apxPut:state];
  [_button _apxPut:@[ state[2] ]];
  _touchState = !state[3].boolValue ? GCTouchStateUp : _touchState == GCTouchStateUp ? GCTouchStateDown : GCTouchStateMoving;
}
- (void)_apxTell:(NSArray<NSNumber *> *)before {
  GCControllerTouchpadHandler h = _touchState == GCTouchStateUp ? _touchUp : _touchState == GCTouchStateDown ? _touchDown : _touchMoved;
  if (h) h(self, _touchSurface.xAxis.value, _touchSurface.yAxis.value, _button.value, _button.pressed);
}
- (void)setValueForXAxis:(float)x yAxis:(float)y touchDown:(BOOL)down buttonValue:(float)value {
  if ([self _apxFree]) [self _apxPut:@[ @(x), @(y), @(value), @(down) ]];
}
@end

// The motor behind a trigger. Nobody feels it: the mode is kept, and the status follows from how far the trigger is down.
@implementation GCDualSenseAdaptiveTrigger {
  float _start, _end;
}
- (void)_apxMode:(GCDualSenseAdaptiveTriggerMode)mode from:(float)start to:(float)end {
  _mode = mode;
  _start = start;
  _end = end;
}
- (void)setModeOff { [self _apxMode:GCDualSenseAdaptiveTriggerModeOff from:0 to:0]; }
- (void)setModeFeedbackWithStartPosition:(float)start resistiveStrength:(float)strength {
  [self _apxMode:strength > 0 ? GCDualSenseAdaptiveTriggerModeFeedback : GCDualSenseAdaptiveTriggerModeOff from:start to:1];
}
static float first(const float *values) {
  for (int i = 0; i < 10; i++) if (values[i] > 0) return i / 10.f;
  return 1;
}
- (void)setModeFeedbackWithResistiveStrengths:(GCDualSenseAdaptiveTriggerPositionalResistiveStrengths)strengths {
  [self _apxMode:GCDualSenseAdaptiveTriggerModeFeedback from:first(strengths.values) to:1];
}
- (void)setModeWeaponWithStartPosition:(float)start endPosition:(float)end resistiveStrength:(float)strength {
  [self _apxMode:strength > 0 ? GCDualSenseAdaptiveTriggerModeWeapon : GCDualSenseAdaptiveTriggerModeOff from:start to:end];
}
- (void)setModeVibrationWithStartPosition:(float)start amplitude:(float)amplitude frequency:(float)frequency {
  [self _apxMode:amplitude > 0 && frequency > 0 ? GCDualSenseAdaptiveTriggerModeVibration : GCDualSenseAdaptiveTriggerModeOff from:start to:1];
}
- (void)setModeVibrationWithAmplitudes:(GCDualSenseAdaptiveTriggerPositionalAmplitudes)amplitudes frequency:(float)frequency {
  [self _apxMode:frequency > 0 ? GCDualSenseAdaptiveTriggerModeVibration : GCDualSenseAdaptiveTriggerModeOff from:first(amplitudes.values) to:1];
}
- (void)setModeSlopeFeedbackWithStartPosition:(float)start endPosition:(float)end startStrength:(float)a endStrength:(float)b {
  [self _apxMode:GCDualSenseAdaptiveTriggerModeSlopeFeedback from:start to:end];
}
- (float)armPosition { return self.value; }
- (GCDualSenseAdaptiveTriggerStatus)status {
  BOOL in = self.value > 0 && self.value >= _start, through = in && self.value >= _end;
  switch (_mode) {
    case GCDualSenseAdaptiveTriggerModeOff: return GCDualSenseAdaptiveTriggerStatusUnknown;
    case GCDualSenseAdaptiveTriggerModeFeedback:
      return in ? GCDualSenseAdaptiveTriggerStatusFeedbackLoadApplied : GCDualSenseAdaptiveTriggerStatusFeedbackNoLoad;
    case GCDualSenseAdaptiveTriggerModeWeapon:
      return through ? GCDualSenseAdaptiveTriggerStatusWeaponFired : in ? GCDualSenseAdaptiveTriggerStatusWeaponFiring : GCDualSenseAdaptiveTriggerStatusWeaponReady;
    case GCDualSenseAdaptiveTriggerModeVibration:
      return in ? GCDualSenseAdaptiveTriggerStatusVibrationIsVibrating : GCDualSenseAdaptiveTriggerStatusVibrationNotVibrating;
    case GCDualSenseAdaptiveTriggerModeSlopeFeedback:
      return through ? GCDualSenseAdaptiveTriggerStatusSlopeFeedbackFinished
             : in    ? GCDualSenseAdaptiveTriggerStatusSlopeFeedbackApplyingLoad
                     : GCDualSenseAdaptiveTriggerStatusSlopeFeedbackReady;
  }
}
@end
