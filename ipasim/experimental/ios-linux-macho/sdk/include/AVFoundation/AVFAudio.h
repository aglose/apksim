#ifndef APX_AVFAUDIO_H
#define APX_AVFAUDIO_H
#import <AVFoundation/AVBase.h>
#import <CoreAudioTypes/CoreAudioTypes.h>
#import <CoreMedia/CoreMedia.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString *const AVFormatIDKey,
    *const AVSampleRateKey, *const AVNumberOfChannelsKey, *const AVLinearPCMBitDepthKey,
                                                              *const AVLinearPCMIsBigEndianKey,
                                                                  *const AVLinearPCMIsFloatKey,
                                                                      *const AVLinearPCMIsNonInterleaved,
                                                                          *const AVEncoderAudioQualityKey,
                                                                              *const AVEncoderBitRateKey;
typedef NS_ENUM(NSInteger, AVAudioQuality) {
  AVAudioQualityMin = 0,
  AVAudioQualityLow = 0x20,
  AVAudioQualityMedium = 0x40,
  AVAudioQualityHigh = 0x60,
  AVAudioQualityMax = 0x7F,
};

// ---- PCM formats and the engine ----
typedef UInt32 AVAudioFrameCount, AVAudioChannelCount;
typedef SInt64 AVAudioFramePosition;
typedef NSUInteger AVAudioNodeBus;
typedef NS_ENUM(NSUInteger, AVAudioCommonFormat) {
  AVAudioOtherFormat, AVAudioPCMFormatFloat32, AVAudioPCMFormatFloat64, AVAudioPCMFormatInt16, AVAudioPCMFormatInt32,
};
@interface AVAudioChannelLayout : NSObject <NSSecureCoding>
- (nullable instancetype)initWithLayoutTag:(AudioChannelLayoutTag)layoutTag;
- (instancetype)initWithLayout:(const AudioChannelLayout *)layout;
@property (readonly) AudioChannelLayoutTag layoutTag;
@property (readonly) const AudioChannelLayout *layout;
@property (readonly) AVAudioChannelCount channelCount;
@end
@interface AVAudioFormat : NSObject <NSSecureCoding>
- (instancetype)initStandardFormatWithSampleRate:(double)sampleRate channelLayout:(AVAudioChannelLayout *)layout;
- (instancetype)initWithCommonFormat:(AVAudioCommonFormat)format sampleRate:(double)sampleRate interleaved:(BOOL)interleaved channelLayout:(AVAudioChannelLayout *)layout;
- (nullable instancetype)initWithStreamDescription:(const AudioStreamBasicDescription *)asbd channelLayout:(nullable AVAudioChannelLayout *)layout;
@property (readonly, nullable) AVAudioChannelLayout *channelLayout;
- (nullable instancetype)initStandardFormatWithSampleRate:(double)sampleRate channels:(AVAudioChannelCount)channels;
- (nullable instancetype)initWithCommonFormat:(AVAudioCommonFormat)format sampleRate:(double)sampleRate
                                    channels:(AVAudioChannelCount)channels interleaved:(BOOL)interleaved;
- (nullable instancetype)initWithStreamDescription:(const AudioStreamBasicDescription *)description;
- (nullable instancetype)initWithSettings:(NSDictionary<NSString *, id> *)settings;
- (instancetype)initWithCMAudioFormatDescription:(CMAudioFormatDescriptionRef)formatDescription NS_SWIFT_NAME(init(cmAudioFormatDescription:));
@property (readonly) CMAudioFormatDescriptionRef formatDescription;
@property (nullable, retain) NSData *magicCookie;
@property (readonly) AVAudioCommonFormat commonFormat;
@property (readonly, getter=isStandard) BOOL standard;
@property (readonly, getter=isInterleaved) BOOL interleaved;
@property (readonly) AVAudioChannelCount channelCount;
@property (readonly) double sampleRate;
@property (readonly) const AudioStreamBasicDescription *streamDescription;
@property (readonly) NSDictionary<NSString *, id> *settings;
@end

@interface AVAudioBuffer : NSObject <NSCopying, NSMutableCopying>
@property (readonly) AVAudioFormat *format;
@property (readonly) const AudioBufferList *audioBufferList;
@property (readonly) AudioBufferList *mutableAudioBufferList;
@end
@interface AVAudioPCMBuffer : AVAudioBuffer
- (nullable instancetype)initWithPCMFormat:(AVAudioFormat *)format frameCapacity:(AVAudioFrameCount)capacity;
@property (readonly) AVAudioFrameCount frameCapacity;
@property AVAudioFrameCount frameLength;
@property (readonly) NSInteger stride;
@property (readonly) float * _Nonnull const * _Nullable floatChannelData;
@property (readonly) int16_t * _Nonnull const * _Nullable int16ChannelData;
@property (readonly) int32_t * _Nonnull const * _Nullable int32ChannelData;
@end
typedef UInt32 AVAudioPacketCount;
@interface AVAudioCompressedBuffer : AVAudioBuffer
- (instancetype)initWithFormat:(AVAudioFormat *)format packetCapacity:(AVAudioPacketCount)packetCapacity;
- (instancetype)initWithFormat:(AVAudioFormat *)format packetCapacity:(AVAudioPacketCount)packetCapacity maximumPacketSize:(NSInteger)maximumPacketSize;
@property (readonly) AVAudioPacketCount packetCapacity;
@property AVAudioPacketCount packetCount;
@property (readonly) NSInteger maximumPacketSize;
@property (readonly) void *data;
@property (readonly) uint32_t byteCapacity;
@property uint32_t byteLength;
@property (readonly, nullable) AudioStreamPacketDescription *packetDescriptions;
@end

typedef NS_ENUM(NSInteger, AVAudioConverterPrimeMethod) { AVAudioConverterPrimeMethod_Pre = 0, AVAudioConverterPrimeMethod_Normal = 1, AVAudioConverterPrimeMethod_None = 2 };
typedef struct AVAudioConverterPrimeInfo {
  AVAudioFrameCount leadingFrames, trailingFrames;
} AVAudioConverterPrimeInfo;
typedef NS_ENUM(NSInteger, AVAudioConverterInputStatus) {
  AVAudioConverterInputStatus_HaveData = 0, AVAudioConverterInputStatus_NoDataNow = 1, AVAudioConverterInputStatus_EndOfStream = 2,
};
typedef NS_ENUM(NSInteger, AVAudioConverterOutputStatus) {
  AVAudioConverterOutputStatus_HaveData = 0, AVAudioConverterOutputStatus_InputRanDry = 1, AVAudioConverterOutputStatus_EndOfStream = 2, AVAudioConverterOutputStatus_Error = 3,
};
typedef AVAudioBuffer *_Nullable (^AVAudioConverterInputBlock)(AVAudioPacketCount inNumberOfPackets, AVAudioConverterInputStatus *outStatus);
// To PCM, from PCM or from what the plugin "video" decodes. There are no encoders, so what is only about them is nil or 0.
@interface AVAudioConverter : NSObject
- (nullable instancetype)initFromFormat:(AVAudioFormat *)fromFormat toFormat:(AVAudioFormat *)toFormat;
@property (readonly) AVAudioFormat *inputFormat, *outputFormat;
@property (retain) NSArray<NSNumber *> *channelMap;
@property (nullable, retain) NSData *magicCookie;
@property BOOL downmix, dither;
@property NSInteger sampleRateConverterQuality;
@property (nullable, retain) NSString *sampleRateConverterAlgorithm;
@property AVAudioConverterPrimeMethod primeMethod;
@property AVAudioConverterPrimeInfo primeInfo;
@property NSInteger bitRate;
@property (nullable, retain) NSString *bitRateStrategy;
@property (readonly) NSInteger maximumOutputPacketSize;
@property (readonly, nullable) NSArray<NSNumber *> *availableEncodeBitRates, *applicableEncodeBitRates, *availableEncodeSampleRates, *applicableEncodeSampleRates,
    *availableEncodeChannelLayoutTags;
- (BOOL)convertToBuffer:(AVAudioPCMBuffer *)outputBuffer fromBuffer:(const AVAudioPCMBuffer *)inputBuffer error:(NSError **)error;
- (AVAudioConverterOutputStatus)convertToBuffer:(AVAudioBuffer *)outputBuffer error:(NSError **)outError withInputFromBlock:(AVAudioConverterInputBlock)inputBlock;
- (void)reset;
@end

@interface AVAudioTime : NSObject
+ (instancetype)timeWithHostTime:(uint64_t)hostTime;
+ (instancetype)timeWithSampleTime:(AVAudioFramePosition)sampleTime atRate:(double)sampleRate;
+ (instancetype)timeWithHostTime:(uint64_t)hostTime sampleTime:(AVAudioFramePosition)sampleTime atRate:(double)sampleRate;
+ (uint64_t)hostTimeForSeconds:(NSTimeInterval)seconds;
+ (NSTimeInterval)secondsForHostTime:(uint64_t)hostTime;
- (instancetype)initWithHostTime:(uint64_t)hostTime;
- (instancetype)initWithSampleTime:(AVAudioFramePosition)sampleTime atRate:(double)sampleRate;
- (instancetype)initWithHostTime:(uint64_t)hostTime sampleTime:(AVAudioFramePosition)sampleTime atRate:(double)sampleRate;
@property (readonly, getter=isHostTimeValid) BOOL hostTimeValid;
@property (readonly, getter=isSampleTimeValid) BOOL sampleTimeValid;
@property (readonly) uint64_t hostTime;
@property (readonly) AVAudioFramePosition sampleTime;
@property (readonly) double sampleRate;
@property (readonly) AudioTimeStamp audioTimeStamp;
@end

// A place in metres: x to the right, y up, z to the back. Angles are degrees.
struct AVAudio3DPoint { float x, y, z; };
typedef struct AVAudio3DPoint AVAudio3DPoint;
typedef struct AVAudio3DPoint AVAudio3DVector;
struct AVAudio3DVectorOrientation { AVAudio3DVector forward, up; };
typedef struct AVAudio3DVectorOrientation AVAudio3DVectorOrientation;
struct AVAudio3DAngularOrientation { float yaw, pitch, roll; };
typedef struct AVAudio3DAngularOrientation AVAudio3DAngularOrientation;
static inline AVAudio3DPoint AVAudioMake3DPoint(float x, float y, float z) { return (AVAudio3DPoint){x, y, z}; }
static inline AVAudio3DVector AVAudioMake3DVector(float x, float y, float z) { return (AVAudio3DVector){x, y, z}; }
static inline AVAudio3DVectorOrientation AVAudioMake3DVectorOrientation(AVAudio3DVector forward, AVAudio3DVector up) { return (AVAudio3DVectorOrientation){forward, up}; }
static inline AVAudio3DAngularOrientation AVAudioMake3DAngularOrientation(float yaw, float pitch, float roll) { return (AVAudio3DAngularOrientation){yaw, pitch, roll}; }
// UNDOCUMENTED: the numbers of these enumerations and of the environment's, but for the documented defaults' names.
typedef NS_ENUM(NSInteger, AVAudio3DMixingRenderingAlgorithm) {
  AVAudio3DMixingRenderingAlgorithmEqualPowerPanning, AVAudio3DMixingRenderingAlgorithmSphericalHead, AVAudio3DMixingRenderingAlgorithmHRTF, AVAudio3DMixingRenderingAlgorithmSoundField,
  AVAudio3DMixingRenderingAlgorithmStereoPassThrough, AVAudio3DMixingRenderingAlgorithmHRTFHQ, AVAudio3DMixingRenderingAlgorithmAuto,
};
typedef NS_ENUM(NSInteger, AVAudio3DMixingSourceMode) {
  AVAudio3DMixingSourceModeSpatializeIfMono, AVAudio3DMixingSourceModeBypass, AVAudio3DMixingSourceModePointSource, AVAudio3DMixingSourceModeAmbienceBed,
};
typedef NS_ENUM(NSInteger, AVAudio3DMixingPointSourceInHeadMode) { AVAudio3DMixingPointSourceInHeadModeMono, AVAudio3DMixingPointSourceInHeadModeBypass };
// What a mixer makes of the bus that a node is connected to; the second one is for the environment node.
@protocol AVAudio3DMixing <NSObject>
@property (nonatomic) AVAudio3DMixingRenderingAlgorithm renderingAlgorithm;
@property (nonatomic) AVAudio3DMixingSourceMode sourceMode;
@property (nonatomic) AVAudio3DMixingPointSourceInHeadMode pointSourceInHeadMode;
@property (nonatomic) float rate, reverbBlend, obstruction, occlusion;
@property (nonatomic) AVAudio3DPoint position;
@end
@protocol AVAudioStereoMixing <NSObject>
@property float pan;
@end
@class AVAudioEngine, AVAudioNode, AVAudioMixingDestination;
@protocol AVAudioMixing <AVAudioStereoMixing, AVAudio3DMixing>
@property float volume;
- (nullable AVAudioMixingDestination *)destinationForMixer:(AVAudioNode *)mixer bus:(AVAudioNodeBus)bus;
@end
@interface AVAudioConnectionPoint : NSObject
- (nullable instancetype)initWithNode:(AVAudioNode *)node bus:(AVAudioNodeBus)bus;
@property (readonly, weak, nullable) AVAudioNode *node;
@property (readonly) AVAudioNodeBus bus;
@end
@interface AVAudioMixingDestination : NSObject <AVAudioMixing>
@property (readonly) AVAudioConnectionPoint *connectionPoint;
@property float volume, pan;
@end

typedef void (^AVAudioNodeTapBlock)(AVAudioPCMBuffer *buffer, AVAudioTime *when);
@interface AVAudioNode : NSObject
@property (readonly, weak, nullable) AVAudioEngine *engine;
@property (readonly) NSUInteger numberOfInputs, numberOfOutputs;
@property (readonly, nullable) AVAudioTime *lastRenderTime;
- (AVAudioFormat *)inputFormatForBus:(AVAudioNodeBus)bus;
- (AVAudioFormat *)outputFormatForBus:(AVAudioNodeBus)bus;
- (nullable NSString *)nameForInputBus:(AVAudioNodeBus)bus;
- (nullable NSString *)nameForOutputBus:(AVAudioNodeBus)bus;
@property (readonly) NSTimeInterval latency, outputPresentationLatency;
- (void)installTapOnBus:(AVAudioNodeBus)bus bufferSize:(AVAudioFrameCount)bufferSize format:(nullable AVAudioFormat *)format block:(AVAudioNodeTapBlock)tapBlock;
- (void)removeTapOnBus:(AVAudioNodeBus)bus;
- (void)reset;
@end
@interface AVAudioMixerNode : AVAudioNode <AVAudioMixing>
@property float volume, pan;
@property float outputVolume;
@property (readonly) AVAudioNodeBus nextAvailableInputBus;
@end
@interface AVAudioIONode : AVAudioNode
@property (readonly) NSTimeInterval presentationLatency;
- (BOOL)setVoiceProcessingEnabled:(BOOL)enabled error:(NSError **)outError;
@property (readonly, getter=isVoiceProcessingEnabled) BOOL voiceProcessingEnabled;
@end
@interface AVAudioOutputNode : AVAudioIONode
@end
typedef const AudioBufferList *_Nullable (^AVAudioIONodeInputBlock)(AVAudioFrameCount inNumberOfFrames);
@interface AVAudioInputNode : AVAudioIONode <AVAudioMixing>
@property float volume, pan;
- (BOOL)setManualRenderingInputPCMFormat:(AVAudioFormat *)format inputBlock:(AVAudioIONodeInputBlock)block;
@end

typedef OSStatus (^AVAudioSourceNodeRenderBlock)(BOOL *isSilence, const AudioTimeStamp *timestamp,
                                                 AVAudioFrameCount frameCount, AudioBufferList *outputData);
typedef OSStatus (^AVAudioSinkNodeReceiverBlock)(const AudioTimeStamp *timestamp, AVAudioFrameCount frameCount,
                                                 const AudioBufferList *inputData);
@interface AVAudioSourceNode : AVAudioNode <AVAudioMixing>
- (instancetype)initWithRenderBlock:(AVAudioSourceNodeRenderBlock)block;
- (instancetype)initWithFormat:(AVAudioFormat *)format renderBlock:(AVAudioSourceNodeRenderBlock)block;
@property float volume, pan;
@end
@interface AVAudioSinkNode : AVAudioNode
- (instancetype)initWithReceiverBlock:(AVAudioSinkNodeReceiverBlock)block;
@end
@interface AVAudioUnit : AVAudioNode
@property (readonly) AudioComponentDescription audioComponentDescription;
@property (readonly) NSString *name, *manufacturerName;
@property (readonly) NSUInteger version;
@end
@interface AVAudioUnitEffect : AVAudioUnit
@property BOOL bypass;
- (instancetype)initWithAudioComponentDescription:(AudioComponentDescription)description;
@end
@interface AVAudioUnitTimeEffect : AVAudioUnit
@property BOOL bypass;
- (instancetype)initWithAudioComponentDescription:(AudioComponentDescription)description;
@end
@interface AVAudioUnitVarispeed : AVAudioUnitTimeEffect
@property float rate;
@end
@interface AVAudioUnitTimePitch : AVAudioUnitTimeEffect
@property float pitch, rate, overlap;
@end
typedef NS_ENUM(NSInteger, AVAudioUnitEQFilterType) {
  AVAudioUnitEQFilterTypeParametric, AVAudioUnitEQFilterTypeLowPass, AVAudioUnitEQFilterTypeHighPass,
  AVAudioUnitEQFilterTypeResonantLowPass, AVAudioUnitEQFilterTypeResonantHighPass, AVAudioUnitEQFilterTypeBandPass,
  AVAudioUnitEQFilterTypeBandStop, AVAudioUnitEQFilterTypeLowShelf, AVAudioUnitEQFilterTypeHighShelf,
  AVAudioUnitEQFilterTypeResonantLowShelf, AVAudioUnitEQFilterTypeResonantHighShelf,
};
@interface AVAudioUnitEQFilterParameters : NSObject
@property AVAudioUnitEQFilterType filterType;
@property float bandwidth, frequency, gain;
@property BOOL bypass;
@end
@interface AVAudioUnitEQ : AVAudioUnitEffect
- (instancetype)initWithNumberOfBands:(NSUInteger)numberOfBands;
@property (readonly) NSArray<AVAudioUnitEQFilterParameters *> *bands;
@property float globalGain;
@end
@interface AVAudioUnitDelay : AVAudioUnitEffect
@property NSTimeInterval delayTime;
@property float feedback, lowPassCutoff, wetDryMix;
@end
// UNDOCUMENTED: the numbers of this enumeration and of the next one, which are in the order of the names.
typedef NS_ENUM(NSInteger, AVAudioUnitReverbPreset) {
  AVAudioUnitReverbPresetSmallRoom, AVAudioUnitReverbPresetMediumRoom, AVAudioUnitReverbPresetLargeRoom, AVAudioUnitReverbPresetLargeRoom2,
  AVAudioUnitReverbPresetMediumHall, AVAudioUnitReverbPresetLargeHall, AVAudioUnitReverbPresetMediumHall2, AVAudioUnitReverbPresetMediumHall3, AVAudioUnitReverbPresetLargeHall2,
  AVAudioUnitReverbPresetPlate, AVAudioUnitReverbPresetMediumChamber, AVAudioUnitReverbPresetLargeChamber, AVAudioUnitReverbPresetCathedral,
};
@interface AVAudioUnitReverb : AVAudioUnitEffect
- (void)loadFactoryPreset:(AVAudioUnitReverbPreset)preset;
@property float wetDryMix;
@end
// A listener in a space, and what is connected to it around them.
typedef NS_ENUM(NSInteger, AVAudioEnvironmentDistanceAttenuationModel) {
  AVAudioEnvironmentDistanceAttenuationModelExponential, AVAudioEnvironmentDistanceAttenuationModelInverse, AVAudioEnvironmentDistanceAttenuationModelLinear,
};
typedef NS_ENUM(NSInteger, AVAudioEnvironmentOutputType) {
  AVAudioEnvironmentOutputTypeAuto, AVAudioEnvironmentOutputTypeHeadphones, AVAudioEnvironmentOutputTypeBuiltInSpeakers, AVAudioEnvironmentOutputTypeExternalSpeakers,
};
@interface AVAudioEnvironmentDistanceAttenuationParameters : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic) AVAudioEnvironmentDistanceAttenuationModel distanceAttenuationModel;
@property (nonatomic) float referenceDistance, maximumDistance, rolloffFactor;
@end
@interface AVAudioEnvironmentReverbParameters : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic) BOOL enable;
@property (nonatomic) float level;
@property (nonatomic, readonly) AVAudioUnitEQFilterParameters *filterParameters;
- (void)loadFactoryReverbPreset:(AVAudioUnitReverbPreset)preset;
@end
@interface AVAudioEnvironmentNode : AVAudioNode <AVAudioMixing>
- (instancetype)init NS_DESIGNATED_INITIALIZER;
@property float volume, pan;
@property (nonatomic) AVAudioEnvironmentOutputType outputType;
@property (nonatomic) float outputVolume;
@property (nonatomic, readonly) AVAudioNodeBus nextAvailableInputBus;
@property (nonatomic) AVAudio3DPoint listenerPosition;
@property (nonatomic) AVAudio3DVectorOrientation listenerVectorOrientation;
@property (nonatomic) AVAudio3DAngularOrientation listenerAngularOrientation;
@property (nonatomic, getter=isListenerHeadTrackingEnabled) BOOL listenerHeadTrackingEnabled;
@property (nonatomic, readonly) AVAudioEnvironmentDistanceAttenuationParameters *distanceAttenuationParameters;
@property (nonatomic, readonly) AVAudioEnvironmentReverbParameters *reverbParameters;
@property (nonatomic, readonly) NSArray<NSNumber *> *applicableRenderingAlgorithms;
@end
typedef NS_ENUM(NSInteger, AVAudioUnitDistortionPreset) {
  AVAudioUnitDistortionPresetDrumsBitBrush, AVAudioUnitDistortionPresetDrumsBufferBeats, AVAudioUnitDistortionPresetDrumsLoFi, AVAudioUnitDistortionPresetMultiBrokenSpeaker,
  AVAudioUnitDistortionPresetMultiCellphoneConcert, AVAudioUnitDistortionPresetMultiDecimated1, AVAudioUnitDistortionPresetMultiDecimated2, AVAudioUnitDistortionPresetMultiDecimated3,
  AVAudioUnitDistortionPresetMultiDecimated4, AVAudioUnitDistortionPresetMultiDistortedFunk, AVAudioUnitDistortionPresetMultiDistortedCubed, AVAudioUnitDistortionPresetMultiDistortedSquared,
  AVAudioUnitDistortionPresetMultiEcho1, AVAudioUnitDistortionPresetMultiEcho2, AVAudioUnitDistortionPresetMultiEchoTight1, AVAudioUnitDistortionPresetMultiEchoTight2,
  AVAudioUnitDistortionPresetMultiEverythingIsBroken, AVAudioUnitDistortionPresetSpeechAlienChatter, AVAudioUnitDistortionPresetSpeechCosmicInterference,
  AVAudioUnitDistortionPresetSpeechGoldenPi, AVAudioUnitDistortionPresetSpeechRadioTower, AVAudioUnitDistortionPresetSpeechWaves,
};
@interface AVAudioUnitDistortion : AVAudioUnitEffect
- (void)loadFactoryPreset:(AVAudioUnitDistortionPreset)preset;
@property float preGain, wetDryMix;
@end
// Reads what AVFoundation reads, compressed sound with the plugin "video", and writes PCM to WAVE, AIFF, AIFC and CAF.
@interface AVAudioFile : NSObject
- (nullable instancetype)initForReading:(NSURL *)fileURL error:(NSError **)error;
- (nullable instancetype)initForReading:(NSURL *)fileURL commonFormat:(AVAudioCommonFormat)format
                            interleaved:(BOOL)interleaved error:(NSError **)error;
- (nullable instancetype)initForWriting:(NSURL *)fileURL settings:(NSDictionary<NSString *, id> *)settings error:(NSError **)error;
- (nullable instancetype)initForWriting:(NSURL *)fileURL settings:(NSDictionary<NSString *, id> *)settings
                           commonFormat:(AVAudioCommonFormat)format interleaved:(BOOL)interleaved error:(NSError **)error;
- (void)close;
- (BOOL)readIntoBuffer:(AVAudioPCMBuffer *)buffer error:(NSError **)error;
- (BOOL)readIntoBuffer:(AVAudioPCMBuffer *)buffer frameCount:(AVAudioFrameCount)frames error:(NSError **)error;
- (BOOL)writeFromBuffer:(const AVAudioPCMBuffer *)buffer error:(NSError **)error;
@property (readonly, getter=isOpen) BOOL open NS_SWIFT_NAME(isOpen);
@property (readonly) NSURL *url;
@property (readonly) AVAudioFormat *fileFormat, *processingFormat;
@property (readonly) AVAudioFramePosition length;
@property AVAudioFramePosition framePosition;
@end

// UNDOCUMENTED: the numbers of these three.
typedef NS_ENUM(NSInteger, AVAudioEngineManualRenderingMode) { AVAudioEngineManualRenderingModeOffline = 0, AVAudioEngineManualRenderingModeRealtime = 1 };
typedef NS_ENUM(NSInteger, AVAudioEngineManualRenderingStatus) {
  AVAudioEngineManualRenderingStatusError = -1, AVAudioEngineManualRenderingStatusSuccess = 0,
  AVAudioEngineManualRenderingStatusInsufficientDataFromInputNode = 1, AVAudioEngineManualRenderingStatusCannotDoInCurrentContext = 2,
};
typedef NS_ENUM(OSStatus, AVAudioEngineManualRenderingError) {
  AVAudioEngineManualRenderingErrorInitialized = -1, AVAudioEngineManualRenderingErrorInvalidMode = -2, AVAudioEngineManualRenderingErrorNotRunning = -3,
};
typedef AVAudioEngineManualRenderingStatus (^AVAudioEngineManualRenderingBlock)(AVAudioFrameCount numberOfFrames, AudioBufferList *outBuffer, OSStatus *_Nullable outError);
FOUNDATION_EXPORT NSNotificationName const AVAudioEngineConfigurationChangeNotification;
@interface AVAudioEngine : NSObject
@property (readonly) AVAudioMixerNode *mainMixerNode;
@property (readonly) AVAudioOutputNode *outputNode;
@property (readonly) AVAudioInputNode *inputNode;
@property (readonly, getter=isRunning) BOOL running;
@property (readonly, copy) NSSet<AVAudioNode *> *attachedNodes;
- (void)attachNode:(AVAudioNode *)node;
- (void)detachNode:(AVAudioNode *)node;
- (void)connect:(AVAudioNode *)node1 to:(AVAudioNode *)node2 format:(nullable AVAudioFormat *)format;
- (void)connect:(AVAudioNode *)node1 to:(AVAudioNode *)node2 fromBus:(AVAudioNodeBus)bus1
          toBus:(AVAudioNodeBus)bus2 format:(nullable AVAudioFormat *)format;
- (void)connect:(AVAudioNode *)sourceNode toConnectionPoints:(NSArray<AVAudioConnectionPoint *> *)destNodes fromBus:(AVAudioNodeBus)sourceBus
         format:(nullable AVAudioFormat *)format;
- (BOOL)connect:(AVAudioNode *)node1 to:(AVAudioNode *)node2 format:(nullable AVAudioFormat *)format error:(NSError **)error NS_SWIFT_NAME(connectNode(_:to:format:));
- (BOOL)connect:(AVAudioNode *)node1 to:(AVAudioNode *)node2 fromBus:(AVAudioNodeBus)bus1 toBus:(AVAudioNodeBus)bus2 format:(nullable AVAudioFormat *)format
          error:(NSError **)error NS_SWIFT_NAME(connectNode(_:to:fromBus:toBus:format:));
- (BOOL)connect:(AVAudioNode *)sourceNode toConnectionPoints:(NSArray<AVAudioConnectionPoint *> *)destNodes fromBus:(AVAudioNodeBus)sourceBus
         format:(nullable AVAudioFormat *)format error:(NSError **)error NS_SWIFT_NAME(connectNode(_:to:fromBus:format:));
- (void)disconnectNodeInput:(AVAudioNode *)node;
- (void)disconnectNodeInput:(AVAudioNode *)node bus:(AVAudioNodeBus)bus;
- (void)disconnectNodeOutput:(AVAudioNode *)node;
- (void)disconnectNodeOutput:(AVAudioNode *)node bus:(AVAudioNodeBus)bus;
- (nullable AVAudioConnectionPoint *)inputConnectionPointForNode:(AVAudioNode *)node inputBus:(AVAudioNodeBus)bus;
- (NSArray<AVAudioConnectionPoint *> *)outputConnectionPointsForNode:(AVAudioNode *)node outputBus:(AVAudioNodeBus)bus;
- (void)prepare;
- (BOOL)startAndReturnError:(NSError **)error;
- (void)pause;
- (void)stop;
- (void)reset;
@property (getter=isAutoShutdownEnabled) BOOL autoShutdownEnabled;  // here nothing is spared by it
- (BOOL)enableManualRenderingMode:(AVAudioEngineManualRenderingMode)mode format:(AVAudioFormat *)pcmFormat maximumFrameCount:(AVAudioFrameCount)maximumFrameCount
                            error:(NSError **)outError;
- (void)disableManualRenderingMode;
- (AVAudioEngineManualRenderingStatus)renderOffline:(AVAudioFrameCount)numberOfFrames toBuffer:(AVAudioPCMBuffer *)buffer error:(NSError **)outError __attribute__((swift_error(nonnull_error)));
@property (readonly) AVAudioEngineManualRenderingBlock manualRenderingBlock;
@property (readonly) BOOL isInManualRenderingMode;
@property (readonly) AVAudioEngineManualRenderingMode manualRenderingMode;
@property (readonly) AVAudioFormat *manualRenderingFormat;
@property (readonly) AVAudioFrameCount manualRenderingMaximumFrameCount;
@property (readonly) AVAudioFramePosition manualRenderingSampleTime;
@end

typedef NS_OPTIONS(NSUInteger, AVAudioPlayerNodeBufferOptions) {
  AVAudioPlayerNodeBufferLoops = 1, AVAudioPlayerNodeBufferInterrupts = 2, AVAudioPlayerNodeBufferInterruptsAtLoop = 4,
};
typedef NS_ENUM(NSInteger, AVAudioPlayerNodeCompletionCallbackType) {
  AVAudioPlayerNodeCompletionDataConsumed, AVAudioPlayerNodeCompletionDataRendered, AVAudioPlayerNodeCompletionDataPlayedBack,
};
typedef void (^AVAudioNodeCompletionHandler)(void);
typedef void (^AVAudioPlayerNodeCompletionHandler)(AVAudioPlayerNodeCompletionCallbackType callbackType);
@interface AVAudioPlayerNode : AVAudioNode <AVAudioMixing>
@property (readonly, getter=isPlaying) BOOL playing;
@property float volume, pan;
- (void)play;
- (void)playAtTime:(nullable AVAudioTime *)when;
- (BOOL)playAndReturnError:(NSError **)outError NS_SWIFT_NAME(playAudio());
- (BOOL)playAtTime:(nullable AVAudioTime *)when error:(NSError **)outError NS_SWIFT_NAME(playAudio(at:));
- (void)pause;
- (void)stop;
- (nullable AVAudioTime *)nodeTimeForPlayerTime:(AVAudioTime *)playerTime;
- (nullable AVAudioTime *)playerTimeForNodeTime:(AVAudioTime *)nodeTime;
- (void)prepareWithFrameCount:(AVAudioFrameCount)frameCount;
- (void)scheduleBuffer:(AVAudioPCMBuffer *)buffer completionHandler:(nullable AVAudioNodeCompletionHandler)completionHandler;
- (void)scheduleBuffer:(AVAudioPCMBuffer *)buffer atTime:(nullable AVAudioTime *)when
               options:(AVAudioPlayerNodeBufferOptions)options completionHandler:(nullable AVAudioNodeCompletionHandler)completionHandler;
- (void)scheduleBuffer:(AVAudioPCMBuffer *)buffer completionCallbackType:(AVAudioPlayerNodeCompletionCallbackType)callbackType
     completionHandler:(nullable AVAudioPlayerNodeCompletionHandler)completionHandler;
- (void)scheduleBuffer:(AVAudioPCMBuffer *)buffer atTime:(nullable AVAudioTime *)when
               options:(AVAudioPlayerNodeBufferOptions)options completionCallbackType:(AVAudioPlayerNodeCompletionCallbackType)callbackType
     completionHandler:(nullable AVAudioPlayerNodeCompletionHandler)completionHandler;
- (void)scheduleFile:(AVAudioFile *)file atTime:(nullable AVAudioTime *)when completionHandler:(nullable AVAudioNodeCompletionHandler)completionHandler;
- (void)scheduleFile:(AVAudioFile *)file atTime:(nullable AVAudioTime *)when completionCallbackType:(AVAudioPlayerNodeCompletionCallbackType)callbackType
     completionHandler:(nullable AVAudioPlayerNodeCompletionHandler)completionHandler;
- (void)scheduleSegment:(AVAudioFile *)file startingFrame:(AVAudioFramePosition)startFrame frameCount:(AVAudioFrameCount)numberFrames
                 atTime:(nullable AVAudioTime *)when completionHandler:(nullable AVAudioNodeCompletionHandler)completionHandler;
- (void)scheduleSegment:(AVAudioFile *)file startingFrame:(AVAudioFramePosition)startFrame frameCount:(AVAudioFrameCount)numberFrames
                 atTime:(nullable AVAudioTime *)when completionCallbackType:(AVAudioPlayerNodeCompletionCallbackType)callbackType
     completionHandler:(nullable AVAudioPlayerNodeCompletionHandler)completionHandler;
@end

// ---- Session ----
typedef NSString *AVAudioSessionCategory NS_TYPED_ENUM NS_SWIFT_NAME(AVAudioSession.Category);
FOUNDATION_EXPORT AVAudioSessionCategory const AVAudioSessionCategoryAmbient, AVAudioSessionCategorySoloAmbient,
    AVAudioSessionCategoryPlayback, AVAudioSessionCategoryRecord, AVAudioSessionCategoryPlayAndRecord,
    AVAudioSessionCategoryMultiRoute;
typedef NSString *AVAudioSessionMode NS_TYPED_ENUM NS_SWIFT_NAME(AVAudioSession.Mode);
FOUNDATION_EXPORT AVAudioSessionMode const AVAudioSessionModeDefault, AVAudioSessionModeVoiceChat,
    AVAudioSessionModeGameChat, AVAudioSessionModeVideoRecording, AVAudioSessionModeMeasurement,
    AVAudioSessionModeMoviePlayback, AVAudioSessionModeVideoChat, AVAudioSessionModeSpokenAudio,
    AVAudioSessionModeVoicePrompt;
typedef NSString *AVAudioSessionPort NS_TYPED_ENUM NS_SWIFT_NAME(AVAudioSession.Port);
FOUNDATION_EXPORT AVAudioSessionPort const AVAudioSessionPortBuiltInMic, AVAudioSessionPortHeadsetMic,
    AVAudioSessionPortLineOut, AVAudioSessionPortHeadphones, AVAudioSessionPortBluetoothA2DP,
    AVAudioSessionPortBuiltInReceiver, AVAudioSessionPortBuiltInSpeaker, AVAudioSessionPortHDMI,
    AVAudioSessionPortAirPlay, AVAudioSessionPortBluetoothLE, AVAudioSessionPortBluetoothHFP;
typedef NS_OPTIONS(NSUInteger, AVAudioSessionCategoryOptions) {
  AVAudioSessionCategoryOptionMixWithOthers = 0x1,
  AVAudioSessionCategoryOptionDuckOthers = 0x2,
  AVAudioSessionCategoryOptionAllowBluetooth = 0x4,
  AVAudioSessionCategoryOptionDefaultToSpeaker = 0x8,
  AVAudioSessionCategoryOptionInterruptSpokenAudioAndMixWithOthers = 0x11,
  AVAudioSessionCategoryOptionAllowBluetoothA2DP = 0x20,
  AVAudioSessionCategoryOptionAllowAirPlay = 0x40,
  AVAudioSessionCategoryOptionAllowBluetoothHFP = AVAudioSessionCategoryOptionAllowBluetooth,
  // UNDOCUMENTED: the bits of these, one after the other.
  AVAudioSessionCategoryOptionOverrideMutedMicrophoneInterruption = 0x80,
  AVAudioSessionCategoryOptionBluetoothHighQualityRecording = 0x100,
  AVAudioSessionCategoryOptionFarFieldInput = 0x200,
} NS_SWIFT_NAME(AVAudioSession.CategoryOptions);
typedef NS_OPTIONS(NSUInteger, AVAudioSessionSetActiveOptions) {
  AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation = 1
} NS_SWIFT_NAME(AVAudioSession.SetActiveOptions);
typedef NS_ENUM(NSUInteger, AVAudioSessionPortOverride) {
  AVAudioSessionPortOverrideNone = 0,
  AVAudioSessionPortOverrideSpeaker = 'spkr',
} NS_SWIFT_NAME(AVAudioSession.PortOverride);
typedef NS_ENUM(NSUInteger, AVAudioSessionRecordPermission) {
  AVAudioSessionRecordPermissionUndetermined = 'undt',
  AVAudioSessionRecordPermissionDenied = 'deny',
  AVAudioSessionRecordPermissionGranted = 'grnt',
} NS_SWIFT_NAME(AVAudioSession.RecordPermission);
typedef NS_ENUM(NSUInteger, AVAudioSessionInterruptionType) {
  AVAudioSessionInterruptionTypeBegan = 1,
  AVAudioSessionInterruptionTypeEnded = 0,
} NS_SWIFT_NAME(AVAudioSession.InterruptionType);
typedef NS_OPTIONS(NSUInteger, AVAudioSessionInterruptionOptions) { AVAudioSessionInterruptionOptionShouldResume = 1 }
    NS_SWIFT_NAME(AVAudioSession.InterruptionOptions);
typedef NS_ENUM(NSUInteger, AVAudioSessionRouteChangeReason) {
  AVAudioSessionRouteChangeReasonUnknown = 0,
  AVAudioSessionRouteChangeReasonNewDeviceAvailable = 1,
  AVAudioSessionRouteChangeReasonOldDeviceUnavailable = 2,
  AVAudioSessionRouteChangeReasonCategoryChange = 3,
  AVAudioSessionRouteChangeReasonOverride = 4,
  AVAudioSessionRouteChangeReasonWakeFromSleep = 5,  // UNDOCUMENTED, like the next two: in the order of the names
  AVAudioSessionRouteChangeReasonNoSuitableRouteForCategory = 6,
  AVAudioSessionRouteChangeReasonRouteConfigurationChange = 7,
} NS_SWIFT_NAME(AVAudioSession.RouteChangeReason);
FOUNDATION_EXPORT NSNotificationName const AVAudioSessionInterruptionNotification NS_SWIFT_NAME(AVAudioSession.interruptionNotification),
    AVAudioSessionRouteChangeNotification NS_SWIFT_NAME(AVAudioSession.routeChangeNotification), AVAudioSessionMediaServicesWereLostNotification NS_SWIFT_NAME(AVAudioSession.mediaServicesWereLostNotification),
    AVAudioSessionMediaServicesWereResetNotification NS_SWIFT_NAME(AVAudioSession.mediaServicesWereResetNotification), AVAudioSessionSilenceSecondaryAudioHintNotification NS_SWIFT_NAME(AVAudioSession.silenceSecondaryAudioHintNotification);
FOUNDATION_EXPORT NSString *const AVAudioSessionInterruptionTypeKey, *const AVAudioSessionInterruptionOptionKey,
    *const AVAudioSessionRouteChangeReasonKey, *const AVAudioSessionRouteChangePreviousRouteKey;
@interface AVAudioSessionPortDescription : NSObject
@property (readonly) AVAudioSessionPort portType;
@property (readonly) NSString *portName;
@property (readonly) NSString *UID;
@property (readonly, getter=isSpatialAudioEnabled) BOOL spatialAudioEnabled;
@end
@interface AVAudioSessionRouteDescription : NSObject
@property (readonly) NSArray<AVAudioSessionPortDescription *> *inputs;
@property (readonly) NSArray<AVAudioSessionPortDescription *> *outputs;
@end
@interface AVAudioSession : NSObject
+ (AVAudioSession *)sharedInstance;
@property (readonly) AVAudioSessionCategory category;
@property (readonly) AVAudioSessionMode mode;
@property (readonly) AVAudioSessionCategoryOptions categoryOptions;
@property (readonly) NSArray<AVAudioSessionCategory> *availableCategories;
@property (readonly) NSArray<AVAudioSessionMode> *availableModes;
- (BOOL)setCategory:(AVAudioSessionCategory)category error:(NSError **)outError;
- (BOOL)setCategory:(AVAudioSessionCategory)category
        withOptions:(AVAudioSessionCategoryOptions)options
              error:(NSError **)outError NS_SWIFT_NAME(setCategory(_:options:));
- (BOOL)setCategory:(AVAudioSessionCategory)category
               mode:(AVAudioSessionMode)mode
            options:(AVAudioSessionCategoryOptions)options
              error:(NSError **)outError;
- (BOOL)setMode:(AVAudioSessionMode)mode error:(NSError **)outError;
- (BOOL)setActive:(BOOL)active error:(NSError **)outError;
- (BOOL)setActive:(BOOL)active withOptions:(AVAudioSessionSetActiveOptions)options error:(NSError **)outError
    NS_SWIFT_NAME(setActive(_:options:));
- (BOOL)overrideOutputAudioPort:(AVAudioSessionPortOverride)portOverride error:(NSError **)outError;
- (BOOL)setPreferredSampleRate:(double)sampleRate error:(NSError **)outError;
- (BOOL)setPreferredIOBufferDuration:(NSTimeInterval)duration error:(NSError **)outError;
@property (readonly) AVAudioSessionRecordPermission recordPermission;
- (void)requestRecordPermission:(void (^)(BOOL granted))response;
@property (readonly, getter=isOtherAudioPlaying) BOOL otherAudioPlaying;
@property (readonly) BOOL secondaryAudioShouldBeSilencedHint;
@property (readonly) AVAudioSessionRouteDescription *currentRoute;
@property (readonly, nullable) NSArray<AVAudioSessionPortDescription *> *availableInputs;
@property (readonly, getter=isInputAvailable) BOOL inputAvailable;
@property (readonly) float outputVolume;
@property (readonly, getter=isOutputMuted) BOOL outputMuted;
@property (readonly, getter=isInputGainSettable) BOOL inputGainSettable;
@property (readonly) double sampleRate;
@property (readonly) double preferredSampleRate;
@property (readonly) NSInteger inputNumberOfChannels;
@property (readonly) NSInteger outputNumberOfChannels;
@property (readonly) NSTimeInterval outputLatency;
@property (readonly) NSTimeInterval IOBufferDuration;
@property (readonly) NSTimeInterval preferredIOBufferDuration;
@end

typedef NS_ENUM(NSInteger, AVAudioApplicationRecordPermission) {
  AVAudioApplicationRecordPermissionUndetermined = 'undt',
  AVAudioApplicationRecordPermissionDenied = 'deny',
  AVAudioApplicationRecordPermissionGranted = 'grnt',
} NS_SWIFT_NAME(AVAudioApplication.recordPermission);
@interface AVAudioApplication : NSObject
@property (class, readonly, strong) AVAudioApplication *sharedInstance NS_SWIFT_NAME(shared);
@property (readonly) AVAudioApplicationRecordPermission recordPermission;
+ (void)requestRecordPermissionWithCompletionHandler:(void (^)(BOOL granted))response;
@property (readonly, getter=isInputMuted) BOOL inputMuted;
- (BOOL)setInputMuted:(BOOL)muted error:(NSError **)error;
@end

// ---- Player: silent, in real time ----
@class AVAudioPlayer;
@protocol AVAudioPlayerDelegate <NSObject>
@optional
- (void)audioPlayerDidFinishPlaying:(AVAudioPlayer *)player successfully:(BOOL)flag;
- (void)audioPlayerDecodeErrorDidOccur:(AVAudioPlayer *)player error:(nullable NSError *)error;
@end
@interface AVAudioPlayer : NSObject
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)outError;
- (nullable instancetype)initWithData:(NSData *)data error:(NSError **)outError;
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url
                                  fileTypeHint:(nullable NSString *)utiString
                                         error:(NSError **)outError;
- (nullable instancetype)initWithData:(NSData *)data
                         fileTypeHint:(nullable NSString *)utiString
                                error:(NSError **)outError;
- (BOOL)prepareToPlay;
- (BOOL)play;
- (BOOL)playAtTime:(NSTimeInterval)time;
- (void)pause;
- (void)stop;
@property (readonly, getter=isPlaying) BOOL playing;
@property (readonly) NSUInteger numberOfChannels;
@property (readonly) NSTimeInterval duration;
@property (weak, nullable) id<AVAudioPlayerDelegate> delegate;
@property (readonly, nullable) NSURL *url;
@property (readonly, nullable) NSData *data;
@property float pan;
@property float volume;
- (void)setVolume:(float)volume fadeDuration:(NSTimeInterval)duration;
@property BOOL enableRate;
@property float rate;
@property NSTimeInterval currentTime;
@property (readonly) NSTimeInterval deviceCurrentTime;
@property NSInteger numberOfLoops;
@property (readonly) NSDictionary<NSString *, id> *settings;
@property (getter=isMeteringEnabled) BOOL meteringEnabled;
- (void)updateMeters;
- (float)peakPowerForChannel:(NSUInteger)channelNumber;
- (float)averagePowerForChannel:(NSUInteger)channelNumber;
@end

// ---- Recorder: refuses to record ----
@class AVAudioRecorder;
@protocol AVAudioRecorderDelegate <NSObject>
@optional
- (void)audioRecorderDidFinishRecording:(AVAudioRecorder *)recorder successfully:(BOOL)flag;
- (void)audioRecorderEncodeErrorDidOccur:(AVAudioRecorder *)recorder error:(nullable NSError *)error;
@end
@interface AVAudioRecorder : NSObject
- (nullable instancetype)initWithURL:(NSURL *)url
                            settings:(NSDictionary<NSString *, id> *)settings
                               error:(NSError **)outError;
- (BOOL)prepareToRecord;
- (BOOL)record;
- (BOOL)recordForDuration:(NSTimeInterval)duration;
- (void)pause;
- (void)stop;
- (BOOL)deleteRecording;
@property (readonly, getter=isRecording) BOOL recording;
@property (readonly) NSURL *url;
@property (readonly) NSDictionary<NSString *, id> *settings;
@property (weak, nullable) id<AVAudioRecorderDelegate> delegate;
@property (readonly) NSTimeInterval currentTime;
@property (getter=isMeteringEnabled) BOOL meteringEnabled;
- (void)updateMeters;
- (float)peakPowerForChannel:(NSUInteger)channelNumber;
- (float)averagePowerForChannel:(NSUInteger)channelNumber;
@end

// ---- Speech: silent, in the time it would take ----
typedef NS_ENUM(NSInteger, AVSpeechBoundary) { AVSpeechBoundaryImmediate, AVSpeechBoundaryWord };
typedef NS_ENUM(NSInteger, AVSpeechSynthesisVoiceQuality) {
  AVSpeechSynthesisVoiceQualityDefault = 1,
  AVSpeechSynthesisVoiceQualityEnhanced,
};
FOUNDATION_EXPORT const float AVSpeechUtteranceMinimumSpeechRate, AVSpeechUtteranceMaximumSpeechRate,
    AVSpeechUtteranceDefaultSpeechRate;
FOUNDATION_EXPORT NSString *const AVSpeechSynthesisVoiceIdentifierAlex;
@interface AVSpeechSynthesisVoice : NSObject <NSSecureCoding>
+ (NSArray<AVSpeechSynthesisVoice *> *)speechVoices;
+ (NSString *)currentLanguageCode;
+ (nullable AVSpeechSynthesisVoice *)voiceWithLanguage:(nullable NSString *)languageCode;
+ (nullable AVSpeechSynthesisVoice *)voiceWithIdentifier:(NSString *)identifier;
@property (readonly) NSString *language;
@property (readonly) NSString *identifier;
@property (readonly) NSString *name;
@property (readonly) AVSpeechSynthesisVoiceQuality quality;
@end
@interface AVSpeechUtterance : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)speechUtteranceWithString:(NSString *)string;
+ (instancetype)speechUtteranceWithAttributedString:(NSAttributedString *)string;
- (instancetype)initWithString:(NSString *)string;
- (instancetype)initWithAttributedString:(NSAttributedString *)string;
@property (nullable) AVSpeechSynthesisVoice *voice;
@property (readonly) NSString *speechString;
@property (readonly) NSAttributedString *attributedSpeechString;
@property float rate;
@property float pitchMultiplier;
@property float volume;
@property NSTimeInterval preUtteranceDelay;
@property NSTimeInterval postUtteranceDelay;
@end
@class AVSpeechSynthesizer, AVSpeechSynthesisMarker;
@protocol AVSpeechSynthesizerDelegate <NSObject>
@optional
- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didStartSpeechUtterance:(AVSpeechUtterance *)utterance;
- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didFinishSpeechUtterance:(AVSpeechUtterance *)utterance;
- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didPauseSpeechUtterance:(AVSpeechUtterance *)utterance;
- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didContinueSpeechUtterance:(AVSpeechUtterance *)utterance;
- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer didCancelSpeechUtterance:(AVSpeechUtterance *)utterance;
- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer
          willSpeakMarker:(AVSpeechSynthesisMarker *)marker
                utterance:(AVSpeechUtterance *)utterance;
- (void)speechSynthesizer:(AVSpeechSynthesizer *)synthesizer
    willSpeakRangeOfSpeechString:(NSRange)characterRange
                       utterance:(AVSpeechUtterance *)utterance;
@end
@interface AVSpeechSynthesizer : NSObject
@property (weak, nullable) id<AVSpeechSynthesizerDelegate> delegate;
@property (readonly, getter=isSpeaking) BOOL speaking;
@property (readonly, getter=isPaused) BOOL paused;
@property BOOL usesApplicationAudioSession;
- (void)speakUtterance:(AVSpeechUtterance *)utterance;
- (BOOL)stopSpeakingAtBoundary:(AVSpeechBoundary)boundary;
- (BOOL)pauseSpeakingAtBoundary:(AVSpeechBoundary)boundary;
- (BOOL)continueSpeaking;
@end
NS_ASSUME_NONNULL_END
#import <AVFoundation/AVFAudioMusic.h>
#import <AVFoundation/AVAudioSessionDetails.h>
#import <AVFoundation/AVSpeechSynthesisMarker.h>
#endif
