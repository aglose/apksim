#ifndef APX_AVAUDIOSESSIONDETAILS_H
#define APX_AVAUDIOSESSIONDETAILS_H
#import <AVFoundation/AVFoundation.h>
// What a session is connected to, what it would like, and why it stops: routes, inputs, interruptions, muting.
// UNDOCUMENTED: the numbers of the enumerations here, which follow the order of the names.
NS_ASSUME_NONNULL_BEGIN
typedef NS_ENUM(NSInteger, AVAudioSessionErrorCode) {
  AVAudioSessionErrorCodeNone = 0,
  AVAudioSessionErrorCodeBadParam = -50,
  AVAudioSessionErrorCodeCannotInterruptOthers = 1,
  AVAudioSessionErrorCodeCannotStartPlaying,
  AVAudioSessionErrorCodeCannotStartRecording,
  AVAudioSessionErrorCodeExpiredSession,
  AVAudioSessionErrorCodeIncompatibleCategory,
  AVAudioSessionErrorCodeIsBusy,
  AVAudioSessionErrorCodeMediaServicesFailed,
  AVAudioSessionErrorCodeMissingEntitlement,
  AVAudioSessionErrorCodeResourceNotAvailable,
  AVAudioSessionErrorCodeSessionNotActive,
  AVAudioSessionErrorCodeSiriIsRecording,
  AVAudioSessionErrorCodeUnspecified,
  AVAudioSessionErrorCodeInsufficientPriority,
} NS_SWIFT_NAME(AVAudioSession.ErrorCode);
typedef NS_OPTIONS(NSUInteger, AVAudioSessionActivationOptions) { AVAudioSessionActivationOptionNone = 0 };
typedef NS_OPTIONS(NSUInteger, AVAudioSessionDeactivationOptions) {
  AVAudioSessionDeactivationOptionNone = 0,
  AVAudioSessionDeactivationOptionNotifyOthersOnDeactivation = 1,
};
typedef NS_ENUM(NSUInteger, AVAudioSessionRouteSharingPolicy) {
  AVAudioSessionRouteSharingPolicyDefault,
  AVAudioSessionRouteSharingPolicyLongFormAudio,
  AVAudioSessionRouteSharingPolicyLongFormVideo,
  AVAudioSessionRouteSharingPolicyIndependent,
  AVAudioSessionRouteSharingPolicyLongForm = AVAudioSessionRouteSharingPolicyLongFormAudio,
} NS_SWIFT_NAME(AVAudioSession.RouteSharingPolicy);
typedef NS_ENUM(NSUInteger, AVAudioSessionInterruptionReason) {
  AVAudioSessionInterruptionReasonDefault,
  AVAudioSessionInterruptionReasonBuiltInMicMuted,
  AVAudioSessionInterruptionReasonRouteDisconnected,
  AVAudioSessionInterruptionReasonSceneWasBackgrounded,
  AVAudioSessionInterruptionReasonAppWasSuspended,
} NS_SWIFT_NAME(AVAudioSession.InterruptionReason);
typedef NS_ENUM(NSInteger, AVAudioSessionDeactivationSource) {
  AVAudioSessionDeactivationSourceApp,
  AVAudioSessionDeactivationSourceSystem,
} NS_SWIFT_NAME(AVAudioSession.DeactivationSource);
typedef NS_ENUM(NSInteger, AVAudioSessionResumptionRecommendation) {
  AVAudioSessionResumptionRecommendationShouldResume,
  AVAudioSessionResumptionRecommendationShouldNotResume,
} NS_SWIFT_NAME(AVAudioSession.ResumptionRecommendation);
typedef NS_ENUM(NSUInteger, AVAudioSessionPromptStyle) {
  AVAudioSessionPromptStyleNone,
  AVAudioSessionPromptStyleShort,
  AVAudioSessionPromptStyleNormal,
} NS_SWIFT_NAME(AVAudioSession.PromptStyle);
typedef NS_ENUM(NSInteger, AVAudioSessionRenderingMode) {
  AVAudioSessionRenderingModeMonoStereo,
  AVAudioSessionRenderingModeSurround,
  AVAudioSessionRenderingModeSpatialAudio,
  AVAudioSessionRenderingModeDolbyAudio,
  AVAudioSessionRenderingModeDolbyAtmos,
  AVAudioSessionRenderingModeNotApplicable,
} NS_SWIFT_NAME(AVAudioSession.RenderingMode);
typedef NS_ENUM(NSInteger, AVAudioSessionMicrophoneInjectionMode) {
  AVAudioSessionMicrophoneInjectionModeNone,
  AVAudioSessionMicrophoneInjectionModeSpokenAudio,
} NS_SWIFT_NAME(AVAudioSession.MicrophoneInjectionMode);
typedef NS_ENUM(NSUInteger, AVAudioSessionIOType) {
  AVAudioSessionIOTypeNotSpecified,
  AVAudioSessionIOTypeAggregated,
} NS_SWIFT_NAME(AVAudioSession.IOType);
typedef NS_ENUM(NSInteger, AVAudioStereoOrientation) {
  AVAudioStereoOrientationNone,
  AVAudioStereoOrientationPortrait,
  AVAudioStereoOrientationPortraitUpsideDown,
  AVAudioStereoOrientationLandscapeRight,
  AVAudioStereoOrientationLandscapeLeft,
} NS_SWIFT_NAME(AVAudioSession.StereoOrientation);
typedef NS_ENUM(NSUInteger, AVAudioSessionSilenceSecondaryAudioHintType) {
  AVAudioSessionSilenceSecondaryAudioHintTypeBegin,
  AVAudioSessionSilenceSecondaryAudioHintTypeEnd,
} NS_SWIFT_NAME(AVAudioSession.SilenceSecondaryAudioHintType);
typedef NS_ENUM(NSInteger, AVAudioSessionRouteSelection) {
  AVAudioSessionRouteSelectionNone,
  AVAudioSessionRouteSelectionLocal,
  AVAudioSessionRouteSelectionExternal,
} NS_SWIFT_NAME(AVAudioSession.RouteSelection);
typedef NSString *AVAudioSessionLocation NS_TYPED_ENUM NS_SWIFT_NAME(AVAudioSession.Location);
FOUNDATION_EXPORT AVAudioSessionLocation const AVAudioSessionLocationUpper, AVAudioSessionLocationLower;
typedef NSString *AVAudioSessionOrientation NS_TYPED_ENUM NS_SWIFT_NAME(AVAudioSession.Orientation);
FOUNDATION_EXPORT AVAudioSessionOrientation const AVAudioSessionOrientationTop, AVAudioSessionOrientationBottom,
    AVAudioSessionOrientationFront, AVAudioSessionOrientationBack, AVAudioSessionOrientationLeft,
    AVAudioSessionOrientationRight;
typedef NSString *AVAudioSessionPolarPattern NS_TYPED_ENUM NS_SWIFT_NAME(AVAudioSession.PolarPattern);
FOUNDATION_EXPORT AVAudioSessionPolarPattern const AVAudioSessionPolarPatternOmnidirectional,
    AVAudioSessionPolarPatternCardioid, AVAudioSessionPolarPatternSubcardioid, AVAudioSessionPolarPatternStereo;
FOUNDATION_EXPORT AVAudioSessionMode const AVAudioSessionModeDualRoute, AVAudioSessionModeShortFormVideo;
FOUNDATION_EXPORT NSNotificationName const
    AVAudioSessionDidBecomeActiveNotification NS_SWIFT_NAME(AVAudioSession.didBecomeActiveNotification),
    AVAudioSessionDidBecomeInactiveNotification NS_SWIFT_NAME(AVAudioSession.didBecomeInactiveNotification),
    AVAudioSessionResumptionRecommendationNotification NS_SWIFT_NAME(AVAudioSession.resumptionRecommendationNotification),
    AVAudioSessionAvailableInputsChangeNotification NS_SWIFT_NAME(AVAudioSession.availableInputsChangeNotification),
    AVAudioSessionOutputMuteStateChangeNotification NS_SWIFT_NAME(AVAudioSession.outputMuteStateChangeNotification),
    AVAudioSessionUserIntentToUnmuteOutputNotification NS_SWIFT_NAME(AVAudioSession.userIntentToUnmuteOutputNotification),
    AVAudioSessionMicrophoneInjectionCapabilitiesChangeNotification NS_SWIFT_NAME(AVAudioSession.microphoneInjectionCapabilitiesChangeNotification);
FOUNDATION_EXPORT NSString *const AVAudioSessionDeactivationContextKey NS_SWIFT_NAME(AVAudioSession.deactivationContextKey),
    *const AVAudioSessionResumptionContextKey NS_SWIFT_NAME(AVAudioSession.resumptionContextKey),
    *const AVAudioSessionMuteStateKey NS_SWIFT_NAME(AVAudioSession.muteStateKey);

@interface AVAudioSessionDataSourceDescription : NSObject
@property (readonly) NSNumber *dataSourceID;
@property (readonly) NSString *dataSourceName;
@property (readonly, nullable) AVAudioSessionLocation location;
@property (readonly, nullable) AVAudioSessionOrientation orientation;
@property (readonly, nullable) NSArray<AVAudioSessionPolarPattern> *supportedPolarPatterns;
@property (readonly, nullable) AVAudioSessionPolarPattern selectedPolarPattern;
@property (readonly, nullable) AVAudioSessionPolarPattern preferredPolarPattern;
- (BOOL)setPreferredPolarPattern:(nullable AVAudioSessionPolarPattern)pattern error:(NSError **)outError;
@end
@interface AVAudioSessionChannelDescription : NSObject
@property (nonatomic, readonly) NSString *channelName;
@property (nonatomic, readonly) NSUInteger channelNumber;
@property (nonatomic, readonly) NSString *owningPortUID;
@property (nonatomic, readonly) AudioChannelLabel channelLabel;
@end
@interface AVAudioSessionCapability : NSObject
@property (nonatomic, readonly, getter=isSupported) BOOL supported;
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@end
@interface AVAudioSessionPortExtensionBluetoothMicrophone : NSObject
@property (nonatomic, strong, readonly) AVAudioSessionCapability *highQualityRecording;
@property (nonatomic, strong, readonly) AVAudioSessionCapability *farFieldCapture;
@end
@interface AVAudioSessionPortDescription (ApxDetails)
@property(nonatomic, readonly, nullable) NSArray<AVAudioSessionChannelDescription *> *channels;
@property(nonatomic, readonly) BOOL hasHardwareVoiceCallProcessing;
@property(nonatomic, readonly, nullable) NSArray<AVAudioSessionDataSourceDescription *> *dataSources;
@property(nonatomic, readonly, nullable) AVAudioSessionDataSourceDescription *selectedDataSource;
@property(nonatomic, readonly, nullable) AVAudioSessionDataSourceDescription *preferredDataSource;
- (BOOL)setPreferredDataSource:(nullable AVAudioSessionDataSourceDescription *)dataSource error:(NSError **)outError;
@property(nonatomic, readonly, nullable) AVAudioSessionPortExtensionBluetoothMicrophone *bluetoothMicrophoneExtension;
@end

NS_SWIFT_NAME(AVAudioSession.InterruptionContext)
@interface AVAudioSessionInterruptionContext : NSObject
@property (nonatomic, readonly) AVAudioSessionInterruptionReason reason;
@end
NS_SWIFT_NAME(AVAudioSession.DeactivationContext)
@interface AVAudioSessionDeactivationContext : NSObject
@property (nonatomic, readonly) AVAudioSessionDeactivationSource source;
@property (nonatomic, readonly, nullable) AVAudioSessionInterruptionContext *interruptionContext;
@end
NS_SWIFT_NAME(AVAudioSession.ResumptionContext)
@interface AVAudioSessionResumptionContext : NSObject
@property (nonatomic, readonly) AVAudioSessionResumptionRecommendation recommendation;
@end

@interface AVAudioSession (ApxDetails)
- (BOOL)setCategory:(AVAudioSessionCategory)category
                  mode:(AVAudioSessionMode)mode
    routeSharingPolicy:(AVAudioSessionRouteSharingPolicy)policy
               options:(AVAudioSessionCategoryOptions)options
                 error:(NSError **)outError NS_SWIFT_NAME(setCategory(_:mode:policy:options:));
@property(nonatomic, readonly) AVAudioSessionRouteSharingPolicy routeSharingPolicy;
- (void)activateWithOptions:(AVAudioSessionActivationOptions)options
          completionHandler:(void (^)(BOOL activated, NSError *_Nullable error))handler;
- (void)deactivateWithOptions:(AVAudioSessionDeactivationOptions)options
            completionHandler:(void (^)(BOOL deactivated, NSError *_Nullable error))handler;
// ---- Inputs and outputs ----
@property(nonatomic, readonly, nullable) AVAudioSessionPortDescription *preferredInput;
- (BOOL)setPreferredInput:(nullable AVAudioSessionPortDescription *)inPort error:(NSError **)outError;
@property(nonatomic, readonly, nullable) NSArray<AVAudioSessionDataSourceDescription *> *inputDataSources;
@property(nonatomic, readonly, nullable) AVAudioSessionDataSourceDescription *inputDataSource;
- (BOOL)setInputDataSource:(nullable AVAudioSessionDataSourceDescription *)dataSource error:(NSError **)outError;
@property(nonatomic, readonly, nullable) NSArray<AVAudioSessionDataSourceDescription *> *outputDataSources;
@property(nonatomic, readonly, nullable) AVAudioSessionDataSourceDescription *outputDataSource;
- (BOOL)setOutputDataSource:(nullable AVAudioSessionDataSourceDescription *)dataSource error:(NSError **)outError;
@property(nonatomic, readonly) NSInteger maximumInputNumberOfChannels;
@property(nonatomic, readonly) NSInteger maximumOutputNumberOfChannels;
@property(nonatomic, readonly) NSInteger preferredInputNumberOfChannels;
- (BOOL)setPreferredInputNumberOfChannels:(NSInteger)count error:(NSError **)outError;
@property(nonatomic, readonly) NSInteger preferredOutputNumberOfChannels;
- (BOOL)setPreferredOutputNumberOfChannels:(NSInteger)count error:(NSError **)outError;
@property(nonatomic, readonly) NSTimeInterval inputLatency;
@property(nonatomic, readonly) float inputGain;
- (BOOL)setInputGain:(float)gain error:(NSError **)outError;
@property(nonatomic, readonly) AVAudioStereoOrientation inputOrientation;
@property(nonatomic, readonly) AVAudioStereoOrientation preferredInputOrientation;
- (BOOL)setPreferredInputOrientation:(AVAudioStereoOrientation)orientation error:(NSError **)outError;
- (void)prepareRouteSelectionForPlaybackWithCompletionHandler:
    (void (^)(BOOL shouldStartPlayback, AVAudioSessionRouteSelection routeSelection))completionHandler
    NS_SWIFT_NAME(prepareRouteSelectionForPlayback(completionHandler:));
// ---- What the app plays ----
@property(nonatomic, readonly) AVAudioSessionRenderingMode renderingMode;
@property(nonatomic, readonly) NSArray<AVAudioChannelLayout *> *supportedOutputChannelLayouts;
@property(nonatomic, readonly) BOOL supportsMultichannelContent;
- (BOOL)setSupportsMultichannelContent:(BOOL)inValue error:(NSError **)outError;
@property(nonatomic, readonly) BOOL isNowPlayingCandidate;
- (BOOL)setIsNowPlayingCandidate:(BOOL)inValue error:(NSError **)outError;
- (BOOL)setOutputMuted:(BOOL)muted error:(NSError **)outError;
@property(nonatomic, readonly) AVAudioSessionPromptStyle promptStyle;
// ---- Wishes ----
@property(nonatomic, readonly) BOOL prefersInterruptionOnRouteDisconnect;
- (BOOL)setPrefersInterruptionOnRouteDisconnect:(BOOL)inValue error:(NSError **)outError;
@property(nonatomic, readonly) BOOL prefersNoInterruptionsFromSystemAlerts;
- (BOOL)setPrefersNoInterruptionsFromSystemAlerts:(BOOL)inValue error:(NSError **)outError;
@property(nonatomic, readonly) BOOL allowHapticsAndSystemSoundsDuringRecording;
- (BOOL)setAllowHapticsAndSystemSoundsDuringRecording:(BOOL)inValue error:(NSError **)outError;
- (BOOL)setAggregatedIOPreference:(AVAudioSessionIOType)inIOType error:(NSError **)outError;
@property(nonatomic, readonly) BOOL isEchoCancelledInputAvailable;
@property(nonatomic, readonly) BOOL isEchoCancelledInputEnabled;
@property(nonatomic, readonly) BOOL prefersEchoCancelledInput;
- (BOOL)setPrefersEchoCancelledInput:(BOOL)value error:(NSError **)error;
@property(nonatomic, readonly) BOOL isMicrophoneInjectionAvailable;
@property(nonatomic, readonly) AVAudioSessionMicrophoneInjectionMode preferredMicrophoneInjectionMode;
- (BOOL)setPreferredMicrophoneInjectionMode:(AVAudioSessionMicrophoneInjectionMode)inValue error:(NSError **)outError;
@end
NS_ASSUME_NONNULL_END
#endif
