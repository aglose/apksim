#ifndef APX_COREHAPTICS_H
#define APX_COREHAPTICS_H
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

typedef NSString *CHHapticEventType NS_TYPED_EXTENSIBLE_ENUM;
typedef NSString *CHHapticEventParameterID NS_TYPED_EXTENSIBLE_ENUM;
typedef NSString *CHHapticDynamicParameterID NS_TYPED_EXTENSIBLE_ENUM;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDHapticIntensity;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDHapticSharpness;
FOUNDATION_EXPORT CHHapticEventType const CHHapticEventTypeHapticContinuous;
FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticIntensityControl;
FOUNDATION_EXPORT CHHapticEventType const CHHapticEventTypeHapticTransient;

typedef NSString *CHHapticPatternKey NS_TYPED_ENUM;
FOUNDATION_EXPORT CHHapticEventParameterID const CHHapticEventParameterIDAttackTime,
    CHHapticEventParameterIDDecayTime,
    CHHapticEventParameterIDReleaseTime,
    CHHapticEventParameterIDSustained,
    CHHapticEventParameterIDAudioVolume,
    CHHapticEventParameterIDAudioPitch,
    CHHapticEventParameterIDAudioPan,
    CHHapticEventParameterIDAudioBrightness;
FOUNDATION_EXPORT CHHapticDynamicParameterID const CHHapticDynamicParameterIDHapticSharpnessControl,
    CHHapticDynamicParameterIDHapticAttackTimeControl,
    CHHapticDynamicParameterIDHapticDecayTimeControl,
    CHHapticDynamicParameterIDHapticReleaseTimeControl,
    CHHapticDynamicParameterIDAudioVolumeControl,
    CHHapticDynamicParameterIDAudioPanControl,
    CHHapticDynamicParameterIDAudioPitchControl,
    CHHapticDynamicParameterIDAudioBrightnessControl,
    CHHapticDynamicParameterIDAudioAttackTimeControl,
    CHHapticDynamicParameterIDAudioDecayTimeControl,
    CHHapticDynamicParameterIDAudioReleaseTimeControl;
FOUNDATION_EXPORT CHHapticEventType const CHHapticEventTypeAudioContinuous, CHHapticEventTypeAudioCustom;
FOUNDATION_EXPORT CHHapticPatternKey const CHHapticPatternKeyVersion,
    CHHapticPatternKeyPattern,
    CHHapticPatternKeyEvent,
    CHHapticPatternKeyEventType,
    CHHapticPatternKeyTime,
    CHHapticPatternKeyEventDuration,
    CHHapticPatternKeyEventWaveformPath,
    CHHapticPatternKeyEventParameters,
    CHHapticPatternKeyParameterID,
    CHHapticPatternKeyParameterValue,
    CHHapticPatternKeyParameter,
    CHHapticPatternKeyParameterCurve,
    CHHapticPatternKeyParameterCurveControlPoints;

FOUNDATION_EXPORT NSErrorDomain const CoreHapticsErrorDomain;
typedef NS_ERROR_ENUM(CoreHapticsErrorDomain, CHHapticErrorCode) {
  CHHapticErrorCodeNotSupported = -4809, CHHapticErrorCodeInvalidPatternDictionary = -4813  // GUESS: the second one's value
};
@class AVAudioSession;

@protocol CHHapticDeviceCapability <NSObject>
@property(nonatomic, readonly) BOOL supportsAudio, supportsHaptics;
@end

@interface CHHapticEngine : NSObject
+ (id<CHHapticDeviceCapability>)capabilitiesForHardware;
- (nullable instancetype)initAndReturnError:(NSError **)error;
- (nullable instancetype)initWithAudioSession:(nullable AVAudioSession *)session error:(NSError **)error;
- (BOOL)startAndReturnError:(NSError **)error;
- (void)startWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable))completion;
- (void)stopWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable))completion;
@end

@interface CHHapticEventParameter : NSObject
@property(nonatomic, readonly) CHHapticEventParameterID parameterID;
@property(nonatomic) float value;
- (instancetype)initWithParameterID:(CHHapticEventParameterID)parameterID value:(float)value;
@end

@interface CHHapticDynamicParameter : NSObject
@property(nonatomic, readonly) CHHapticDynamicParameterID parameterID;
@property(nonatomic) float value;
@property(nonatomic) NSTimeInterval relativeTime;
- (instancetype)initWithParameterID:(CHHapticDynamicParameterID)parameterID value:(float)value relativeTime:(NSTimeInterval)time;
@end

@interface CHHapticEvent : NSObject
@property(nonatomic, readonly) CHHapticEventType type;
@property(nonatomic, copy) NSArray<CHHapticEventParameter *> *eventParameters;
@property(nonatomic) NSTimeInterval relativeTime, duration;
- (instancetype)initWithEventType:(CHHapticEventType)type parameters:(NSArray<CHHapticEventParameter *> *)parameters
                     relativeTime:(NSTimeInterval)time;
- (instancetype)initWithEventType:(CHHapticEventType)type parameters:(NSArray<CHHapticEventParameter *> *)parameters
                     relativeTime:(NSTimeInterval)time duration:(NSTimeInterval)duration;
@end

@interface CHHapticParameterCurveControlPoint : NSObject
@property(nonatomic) NSTimeInterval relativeTime;
@property(nonatomic) float value;
- (instancetype)initWithRelativeTime:(NSTimeInterval)time value:(float)value;
@end

@interface CHHapticParameterCurve : NSObject
@property(nonatomic, readonly) CHHapticDynamicParameterID parameterID;
@property(nonatomic) NSTimeInterval relativeTime;
@property(nonatomic, readonly) NSArray<CHHapticParameterCurveControlPoint *> *controlPoints;
- (instancetype)initWithParameterID:(CHHapticDynamicParameterID)parameterID
                      controlPoints:(NSArray<CHHapticParameterCurveControlPoint *> *)controlPoints relativeTime:(NSTimeInterval)time;
@end

@interface CHHapticPattern : NSObject
@property(nonatomic, readonly) NSTimeInterval duration;
- (nullable instancetype)initWithEvents:(NSArray<CHHapticEvent *> *)events
                            parameters:(NSArray<CHHapticDynamicParameter *> *)parameters error:(NSError **)error;
- (nullable instancetype)initWithEvents:(NSArray<CHHapticEvent *> *)events
                       parameterCurves:(NSArray<CHHapticParameterCurve *> *)parameterCurves error:(NSError **)error;
- (nullable instancetype)initWithDictionary:(NSDictionary<CHHapticPatternKey, id> *)patternDict error:(NSError **)error;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)ahapURL error:(NSError **)error;
- (nullable NSDictionary<CHHapticPatternKey, id> *)exportDictionaryAndReturnError:(NSError **)error;
@end
NS_ASSUME_NONNULL_END
#endif
