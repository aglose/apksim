#import <CoreHaptics/CoreHaptics.h>
#include "apx.h"

// Public constant values from a small Xcode program.
CHHapticEventParameterID const CHHapticEventParameterIDHapticIntensity = @"HapticIntensity";
CHHapticEventParameterID const CHHapticEventParameterIDHapticSharpness = @"HapticSharpness";
CHHapticEventType const CHHapticEventTypeHapticContinuous = @"HapticContinuous";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticIntensityControl = @"HapticIntensityControl";
CHHapticEventType const CHHapticEventTypeHapticTransient = @"HapticTransient";
// The names in "Representing haptic patterns in AHAP files", Apple's description of the format.
CHHapticEventParameterID const CHHapticEventParameterIDAttackTime = @"AttackTime";
CHHapticEventParameterID const CHHapticEventParameterIDDecayTime = @"DecayTime";
CHHapticEventParameterID const CHHapticEventParameterIDReleaseTime = @"ReleaseTime";
CHHapticEventParameterID const CHHapticEventParameterIDSustained = @"Sustained";
CHHapticEventParameterID const CHHapticEventParameterIDAudioVolume = @"AudioVolume";
CHHapticEventParameterID const CHHapticEventParameterIDAudioPitch = @"AudioPitch";
CHHapticEventParameterID const CHHapticEventParameterIDAudioPan = @"AudioPan";
CHHapticEventParameterID const CHHapticEventParameterIDAudioBrightness = @"AudioBrightness";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticSharpnessControl = @"HapticSharpnessControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticAttackTimeControl = @"HapticAttackTimeControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticDecayTimeControl = @"HapticDecayTimeControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticReleaseTimeControl = @"HapticReleaseTimeControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioVolumeControl = @"AudioVolumeControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioPanControl = @"AudioPanControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioPitchControl = @"AudioPitchControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioBrightnessControl = @"AudioBrightnessControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioAttackTimeControl = @"AudioAttackTimeControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioDecayTimeControl = @"AudioDecayTimeControl";
CHHapticDynamicParameterID const CHHapticDynamicParameterIDAudioReleaseTimeControl = @"AudioReleaseTimeControl";
CHHapticEventType const CHHapticEventTypeAudioContinuous = @"AudioContinuous";
CHHapticEventType const CHHapticEventTypeAudioCustom = @"AudioCustom";
CHHapticPatternKey const CHHapticPatternKeyVersion = @"Version";
CHHapticPatternKey const CHHapticPatternKeyPattern = @"Pattern";
CHHapticPatternKey const CHHapticPatternKeyEvent = @"Event";
CHHapticPatternKey const CHHapticPatternKeyEventType = @"EventType";
CHHapticPatternKey const CHHapticPatternKeyTime = @"Time";
CHHapticPatternKey const CHHapticPatternKeyEventDuration = @"EventDuration";
CHHapticPatternKey const CHHapticPatternKeyEventWaveformPath = @"EventWaveformPath";
CHHapticPatternKey const CHHapticPatternKeyEventParameters = @"EventParameters";
CHHapticPatternKey const CHHapticPatternKeyParameterID = @"ParameterID";
CHHapticPatternKey const CHHapticPatternKeyParameterValue = @"ParameterValue";
CHHapticPatternKey const CHHapticPatternKeyParameter = @"Parameter";
CHHapticPatternKey const CHHapticPatternKeyParameterCurve = @"ParameterCurve";
CHHapticPatternKey const CHHapticPatternKeyParameterCurveControlPoints = @"ParameterCurveControlPoints";

NSErrorDomain const CoreHapticsErrorDomain = @"com.apple.CoreHaptics";

@interface __APXHapticCapability : NSObject <CHHapticDeviceCapability>
@end
@implementation __APXHapticCapability
- (BOOL)supportsHaptics { return NO; }
- (BOOL)supportsAudio { return NO; }
@end

static NSError *unavailable(void) {
  apx_gap("CoreHaptics: no haptic engine");
  return [NSError errorWithDomain:CoreHapticsErrorDomain code:CHHapticErrorCodeNotSupported
                         userInfo:@{NSLocalizedDescriptionKey: @"This device does not support haptics."}];
}
@implementation CHHapticEngine
+ (id<CHHapticDeviceCapability>)capabilitiesForHardware { return [__APXHapticCapability new]; }
- (instancetype)init { return [self initAndReturnError:NULL]; }
- (instancetype)initAndReturnError:(NSError **)error {
  NSError *e = unavailable();
  if (error) *error = e;
  return nil;
}
- (instancetype)initWithAudioSession:(AVAudioSession *)session error:(NSError **)error {
  return [self initAndReturnError:error];
}
- (BOOL)startAndReturnError:(NSError **)error {
  NSError *e = unavailable();
  if (error) *error = e;
  return NO;
}
- (void)startWithCompletionHandler:(void (^)(NSError *))completion {
  NSError *e = unavailable();
  if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(e); });
}
- (void)stopWithCompletionHandler:(void (^)(NSError *))completion {
  if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(nil); });
}
@end

@implementation CHHapticEventParameter
- (instancetype)initWithParameterID:(CHHapticEventParameterID)parameterID value:(float)value {
  if ((self = [super init])) {
    _parameterID = [parameterID copy];
    _value = value;
  }
  return self;
}
@end
@implementation CHHapticDynamicParameter
- (instancetype)initWithParameterID:(CHHapticDynamicParameterID)parameterID value:(float)value relativeTime:(NSTimeInterval)time {
  if ((self = [super init])) {
    _parameterID = [parameterID copy];
    _value = value;
    _relativeTime = time;
  }
  return self;
}
@end
@implementation CHHapticEvent
- (instancetype)initWithEventType:(CHHapticEventType)type parameters:(NSArray *)parameters relativeTime:(NSTimeInterval)time {
  return [self initWithEventType:type parameters:parameters relativeTime:time duration:0];
}
- (instancetype)initWithEventType:(CHHapticEventType)type parameters:(NSArray *)parameters
                     relativeTime:(NSTimeInterval)time duration:(NSTimeInterval)duration {
  if ((self = [super init])) {
    _type = [type copy];
    _eventParameters = [parameters copy];
    _relativeTime = time;
    _duration = duration;
  }
  return self;
}
@end
@implementation CHHapticParameterCurveControlPoint
- (instancetype)initWithRelativeTime:(NSTimeInterval)time value:(float)value {
  if ((self = [super init])) {
    _relativeTime = time;
    _value = value;
  }
  return self;
}
@end
@implementation CHHapticParameterCurve
- (instancetype)initWithParameterID:(CHHapticDynamicParameterID)parameterID controlPoints:(NSArray *)points relativeTime:(NSTimeInterval)time {
  if ((self = [super init])) {
    _parameterID = [parameterID copy];
    _controlPoints = [points copy];
    _relativeTime = time;
  }
  return self;
}
@end

@interface CHHapticPattern ()
- (instancetype)_apxInitEvents:(NSArray *)events parameters:(NSArray *)parameters curves:(NSArray *)curves __attribute__((objc_method_family(init)));
@end
// There is no player: a pattern is what it was made of.
@implementation CHHapticPattern {
  NSArray<CHHapticEvent *> *_events;
  NSArray<CHHapticDynamicParameter *> *_parameters;
  NSArray<CHHapticParameterCurve *> *_curves;
}
- (instancetype)_apxInitEvents:(NSArray *)events parameters:(NSArray *)parameters curves:(NSArray *)curves {
  if ((self = [super init])) {
    _events = [events copy];
    _parameters = [parameters copy];
    _curves = [curves copy];
    for (CHHapticEvent *event in events) _duration = MAX(_duration, event.relativeTime + event.duration);
    for (CHHapticDynamicParameter *p in parameters) _duration = MAX(_duration, p.relativeTime);
    for (CHHapticParameterCurve *c in curves)
      for (CHHapticParameterCurveControlPoint *p in c.controlPoints) _duration = MAX(_duration, c.relativeTime + p.relativeTime);
  }
  return self;
}
- (instancetype)initWithEvents:(NSArray *)events parameters:(NSArray *)parameters error:(NSError **)error {
  return [self _apxInitEvents:events parameters:parameters curves:@[]];
}
- (instancetype)initWithEvents:(NSArray *)events parameterCurves:(NSArray *)curves error:(NSError **)error {
  return [self _apxInitEvents:events parameters:@[] curves:curves];
}
static BOOL isKind(id value, Class kind) { return !value || [value isKindOfClass:kind]; }
- (instancetype)initWithDictionary:(NSDictionary *)dictionary error:(NSError **)error {
  NSMutableArray *events = [NSMutableArray array], *parameters = [NSMutableArray array], *curves = [NSMutableArray array];
  BOOL ok = [dictionary[CHHapticPatternKeyPattern] isKindOfClass:NSArray.class];
  for (NSDictionary *item in ok ? dictionary[CHHapticPatternKeyPattern] : @[]) {
    if (![item isKindOfClass:NSDictionary.class]) { ok = NO; break; }
    NSDictionary *event = item[CHHapticPatternKeyEvent], *p = item[CHHapticPatternKeyParameter], *curve = item[CHHapticPatternKeyParameterCurve];
    NSDictionary *any = event ?: p ?: curve;
    if (![any isKindOfClass:NSDictionary.class] || !isKind(any[CHHapticPatternKeyTime], NSNumber.class) ||
        !isKind(any[CHHapticPatternKeyEventParameters], NSArray.class) || !isKind(any[CHHapticPatternKeyParameterCurveControlPoints], NSArray.class) ||
        ![any[event ? CHHapticPatternKeyEventType : CHHapticPatternKeyParameterID] isKindOfClass:NSString.class]) { ok = NO; break; }
    double time = [any[CHHapticPatternKeyTime] doubleValue];
    if (event) {
      NSMutableArray *list = [NSMutableArray array];
      for (NSDictionary *x in event[CHHapticPatternKeyEventParameters])
        [list addObject:[[CHHapticEventParameter alloc] initWithParameterID:x[CHHapticPatternKeyParameterID] value:[x[CHHapticPatternKeyParameterValue] floatValue]]];
      if (event[CHHapticPatternKeyEventWaveformPath]) apx_gap("CoreHaptics: an event with a sound file");
      [events addObject:[[CHHapticEvent alloc] initWithEventType:event[CHHapticPatternKeyEventType] parameters:list relativeTime:time
                                                        duration:[event[CHHapticPatternKeyEventDuration] doubleValue]]];
    } else if (p) {
      [parameters addObject:[[CHHapticDynamicParameter alloc] initWithParameterID:p[CHHapticPatternKeyParameterID]
                                                                           value:[p[CHHapticPatternKeyParameterValue] floatValue] relativeTime:time]];
    } else {
      NSMutableArray *points = [NSMutableArray array];
      for (NSDictionary *x in curve[CHHapticPatternKeyParameterCurveControlPoints])
        [points addObject:[[CHHapticParameterCurveControlPoint alloc] initWithRelativeTime:[x[CHHapticPatternKeyTime] doubleValue]
                                                                                     value:[x[CHHapticPatternKeyParameterValue] floatValue]]];
      [curves addObject:[[CHHapticParameterCurve alloc] initWithParameterID:curve[CHHapticPatternKeyParameterID] controlPoints:points relativeTime:time]];
    }
  }
  if (ok) return [self _apxInitEvents:events parameters:parameters curves:curves];
  if (error) *error = [NSError errorWithDomain:CoreHapticsErrorDomain code:CHHapticErrorCodeInvalidPatternDictionary
                                      userInfo:@{NSLocalizedDescriptionKey:@"The dictionary does not describe a pattern."}];
  return nil;
}
- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error {
  NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
  id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:error] : nil;
  if (!json) return nil;
  return [self initWithDictionary:[json isKindOfClass:NSDictionary.class] ? json : @{} error:error];
}
- (NSDictionary *)exportDictionaryAndReturnError:(NSError **)error {
  NSMutableArray *list = [NSMutableArray array];
  for (CHHapticEvent *e in _events) {
    NSMutableArray *values = [NSMutableArray array];
    for (CHHapticEventParameter *p in e.eventParameters)
      [values addObject:@{CHHapticPatternKeyParameterID:p.parameterID, CHHapticPatternKeyParameterValue:@(p.value)}];
    NSMutableDictionary *event = [@{CHHapticPatternKeyEventType:e.type, CHHapticPatternKeyTime:@(e.relativeTime), CHHapticPatternKeyEventParameters:values} mutableCopy];
    if (e.duration) event[CHHapticPatternKeyEventDuration] = @(e.duration);
    [list addObject:@{CHHapticPatternKeyEvent:event}];
  }
  for (CHHapticDynamicParameter *p in _parameters)
    [list addObject:@{CHHapticPatternKeyParameter:@{CHHapticPatternKeyParameterID:p.parameterID, CHHapticPatternKeyTime:@(p.relativeTime), CHHapticPatternKeyParameterValue:@(p.value)}}];
  for (CHHapticParameterCurve *c in _curves) {
    NSMutableArray *points = [NSMutableArray array];
    for (CHHapticParameterCurveControlPoint *p in c.controlPoints)
      [points addObject:@{CHHapticPatternKeyTime:@(p.relativeTime), CHHapticPatternKeyParameterValue:@(p.value)}];
    [list addObject:@{CHHapticPatternKeyParameterCurve:@{CHHapticPatternKeyParameterID:c.parameterID, CHHapticPatternKeyTime:@(c.relativeTime), CHHapticPatternKeyParameterCurveControlPoints:points}}];
  }
  return @{CHHapticPatternKeyVersion:@1.0, CHHapticPatternKeyPattern:list};
}
@end
