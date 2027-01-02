// More of capturing. There is no camera and no microphone here (AVCapture.m), so no format, port or face ever comes: these are for apps that name them.
#ifndef APX_AVCAPTUREMORE_H
#define APX_AVCAPTUREMORE_H
#import <AVFoundation/AVFoundation.h>
NS_ASSUME_NONNULL_BEGIN
@class AVCaptureFileOutput;
@interface AVFrameRateRange : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (readonly) Float64 minFrameRate, maxFrameRate;
@property (readonly) CMTime maxFrameDuration, minFrameDuration;
@end
typedef NS_ENUM(NSInteger, AVCaptureVideoStabilizationMode) {
  AVCaptureVideoStabilizationModeOff = 0, AVCaptureVideoStabilizationModeStandard = 1, AVCaptureVideoStabilizationModeCinematic = 2,
  AVCaptureVideoStabilizationModeCinematicExtended = 3, AVCaptureVideoStabilizationModePreviewOptimized = 4,
  AVCaptureVideoStabilizationModeCinematicExtendedEnhanced = 5, AVCaptureVideoStabilizationModeLowLatency = 6, AVCaptureVideoStabilizationModeAuto = -1
};
typedef NS_ENUM(NSInteger, AVCaptureAutoFocusSystem) { AVCaptureAutoFocusSystemNone, AVCaptureAutoFocusSystemContrastDetection, AVCaptureAutoFocusSystemPhaseDetection } NS_SWIFT_NAME(AVCaptureDevice.Format.AutoFocusSystem);
typedef NS_ENUM(NSInteger, AVCaptureExposureMode) { AVCaptureExposureModeLocked, AVCaptureExposureModeAutoExpose, AVCaptureExposureModeContinuousAutoExposure, AVCaptureExposureModeCustom } NS_SWIFT_NAME(AVCaptureDevice.ExposureMode);
typedef NS_ENUM(NSInteger, AVCaptureWhiteBalanceMode) { AVCaptureWhiteBalanceModeLocked, AVCaptureWhiteBalanceModeAutoWhiteBalance, AVCaptureWhiteBalanceModeContinuousAutoWhiteBalance } NS_SWIFT_NAME(AVCaptureDevice.WhiteBalanceMode);
NS_SWIFT_NAME(AVCaptureDevice.Format)
@interface AVCaptureDeviceFormat : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) AVMediaType mediaType;
@property (nonatomic, readonly) CMFormatDescriptionRef formatDescription;
@property (nonatomic, readonly) NSArray<AVFrameRateRange *> *videoSupportedFrameRateRanges;
@property (nonatomic, readonly) float videoFieldOfView;
@property (nonatomic, readonly, getter=isVideoBinned) BOOL videoBinned;
@property (nonatomic, readonly, getter=isVideoHDRSupported) BOOL videoHDRSupported;
@property (nonatomic, readonly, getter=isMultiCamSupported) BOOL multiCamSupported;
@property (nonatomic, readonly) CGFloat videoMaxZoomFactor, videoZoomFactorUpscaleThreshold;
@property (nonatomic, readonly) CMTime minExposureDuration, maxExposureDuration;
@property (nonatomic, readonly) float minISO, maxISO;
@property (nonatomic, readonly) AVCaptureAutoFocusSystem autoFocusSystem;
@property (nonatomic, readonly) NSArray<AVCaptureDeviceFormat *> *supportedDepthDataFormats;
- (BOOL)isVideoStabilizationModeSupported:(AVCaptureVideoStabilizationMode)videoStabilizationMode;
@end
@interface AVCaptureDevice (ApxFormats)
@property (nonatomic, readonly) AVCaptureDeviceType deviceType;
@property (nonatomic, readonly) NSString *modelID, *manufacturer;
@property (nonatomic, readonly, getter=isConnected) BOOL connected;
@property (nonatomic, readonly, getter=isSuspended) BOOL suspended;
@property (nonatomic, readonly) NSArray<AVCaptureDeviceFormat *> *formats;
@property (nonatomic, retain, null_resettable) AVCaptureDeviceFormat *activeFormat;
@property (nonatomic) CMTime activeVideoMinFrameDuration, activeVideoMaxFrameDuration;
@property (nonatomic) CGFloat videoZoomFactor;
@property (nonatomic, readonly) CGFloat minAvailableVideoZoomFactor, maxAvailableVideoZoomFactor;
@property (nonatomic, readonly, getter=isTorchAvailable) BOOL torchAvailable;
@property (nonatomic, readonly, getter=isFlashAvailable) BOOL flashAvailable;
@property (nonatomic, readonly, getter=isFocusPointOfInterestSupported) BOOL focusPointOfInterestSupported;
@property (nonatomic, readonly, getter=isExposurePointOfInterestSupported) BOOL exposurePointOfInterestSupported;
@property (nonatomic) CGPoint focusPointOfInterest, exposurePointOfInterest;
@property (nonatomic) AVCaptureExposureMode exposureMode;
@property (nonatomic) AVCaptureWhiteBalanceMode whiteBalanceMode;
@property (nonatomic, getter=isSubjectAreaChangeMonitoringEnabled) BOOL subjectAreaChangeMonitoringEnabled;
- (BOOL)isExposureModeSupported:(AVCaptureExposureMode)exposureMode;
- (BOOL)isWhiteBalanceModeSupported:(AVCaptureWhiteBalanceMode)whiteBalanceMode;
- (BOOL)setTorchModeOnWithLevel:(float)torchLevel error:(NSError *_Nullable *_Nullable)outError;
- (BOOL)supportsAVCaptureSessionPreset:(AVCaptureSessionPreset)preset;
- (void)rampToVideoZoomFactor:(CGFloat)factor withRate:(float)rate;
@end
NS_SWIFT_NAME(AVCaptureDevice.RotationCoordinator)
@interface AVCaptureDeviceRotationCoordinator : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithDevice:(AVCaptureDevice *)device previewLayer:(nullable CALayer *)previewLayer;
@property (nonatomic, weak, readonly, nullable) AVCaptureDevice *device;
@property (nonatomic, weak, readonly, nullable) CALayer *previewLayer;
@property (nonatomic, readonly) CGFloat videoRotationAngleForHorizonLevelPreview, videoRotationAngleForHorizonLevelCapture;
@end
NS_SWIFT_NAME(AVCaptureInput.Port)
@interface AVCaptureInputPort : NSObject
@property (nonatomic, readonly) AVCaptureInput *input;
@property (nonatomic, readonly) AVMediaType mediaType;
@property (nonatomic, readonly, nullable) CMFormatDescriptionRef formatDescription;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly, nullable) CMClockRef clock;
@property (nonatomic, readonly, nullable) AVCaptureDeviceType sourceDeviceType;
@property (nonatomic, readonly) AVCaptureDevicePosition sourceDevicePosition;
@end
@interface AVCaptureInput (ApxPorts)
@property (nonatomic, readonly) NSArray<AVCaptureInputPort *> *ports;
@end
@interface AVCaptureDeviceInput (ApxPorts)
- (NSArray<AVCaptureInputPort *> *)portsWithMediaType:(nullable AVMediaType)mediaType sourceDeviceType:(nullable AVCaptureDeviceType)sourceDeviceType sourceDevicePosition:(AVCaptureDevicePosition)sourceDevicePosition;
@end
@interface AVCaptureConnection (ApxPorts)
+ (instancetype)connectionWithInputPorts:(NSArray<AVCaptureInputPort *> *)ports output:(AVCaptureOutput *)output;
+ (instancetype)connectionWithInputPort:(AVCaptureInputPort *)port videoPreviewLayer:(AVCaptureVideoPreviewLayer *)layer;
- (instancetype)initWithInputPorts:(NSArray<AVCaptureInputPort *> *)ports output:(AVCaptureOutput *)output;
- (instancetype)initWithInputPort:(AVCaptureInputPort *)port videoPreviewLayer:(AVCaptureVideoPreviewLayer *)layer;
@property (nonatomic, readonly) NSArray<AVCaptureInputPort *> *inputPorts;
@property (nonatomic, readonly, nullable) AVCaptureOutput *output;
@property (nonatomic, readonly, nullable) AVCaptureVideoPreviewLayer *videoPreviewLayer;
- (BOOL)isVideoRotationAngleSupported:(CGFloat)videoRotationAngle;
@property (nonatomic) CGFloat videoRotationAngle;
@property (nonatomic, readonly, getter=isVideoMirroringSupported) BOOL supportsVideoMirroring;
@property (nonatomic, getter=isVideoMirrored) BOOL videoMirrored;
@property (nonatomic) BOOL automaticallyAdjustsVideoMirroring;
@property (nonatomic, readonly, getter=isVideoStabilizationSupported) BOOL supportsVideoStabilization;
@property (nonatomic) AVCaptureVideoStabilizationMode preferredVideoStabilizationMode;
@property (nonatomic, readonly) AVCaptureVideoStabilizationMode activeVideoStabilizationMode;
@end
@class AVCaptureAudioDataOutput;
@protocol AVCaptureAudioDataOutputSampleBufferDelegate <NSObject>
@optional
- (void)captureOutput:(AVCaptureOutput *)output didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer fromConnection:(AVCaptureConnection *)connection NS_SWIFT_NAME(captureOutput(_:didOutput:from:));
@end
@interface AVCaptureAudioDataOutput : AVCaptureOutput
- (void)setSampleBufferDelegate:(nullable id<AVCaptureAudioDataOutputSampleBufferDelegate>)sampleBufferDelegate queue:(nullable dispatch_queue_t)sampleBufferCallbackQueue;
@property (nonatomic, readonly, nullable) id<AVCaptureAudioDataOutputSampleBufferDelegate> sampleBufferDelegate;
@property (nonatomic, readonly, nullable) dispatch_queue_t sampleBufferCallbackQueue;
@property (nonatomic, copy, null_resettable) NSDictionary<NSString *, id> *audioSettings;
- (nullable NSDictionary<NSString *, id> *)recommendedAudioSettingsForAssetWriterWithOutputFileType:(AVFileType)outputFileType;
@end
@protocol AVCaptureFileOutputRecordingDelegate <NSObject>
@optional
- (void)captureOutput:(AVCaptureFileOutput *)output didStartRecordingToOutputFileAtURL:(NSURL *)fileURL fromConnections:(NSArray<AVCaptureConnection *> *)connections NS_SWIFT_NAME(fileOutput(_:didStartRecordingTo:from:));
@required
- (void)captureOutput:(AVCaptureFileOutput *)output didFinishRecordingToOutputFileAtURL:(NSURL *)outputFileURL fromConnections:(NSArray<AVCaptureConnection *> *)connections
                error:(nullable NSError *)error NS_SWIFT_NAME(fileOutput(_:didFinishRecordingTo:from:error:));
@end
@interface AVCaptureFileOutput : AVCaptureOutput  // recording raises, as without an active connection
@property (nonatomic, readonly, nullable) NSURL *outputFileURL;
- (void)startRecordingToOutputFileURL:(NSURL *)outputFileURL recordingDelegate:(id<AVCaptureFileOutputRecordingDelegate>)delegate NS_SWIFT_NAME(startRecording(to:recordingDelegate:));
- (void)stopRecording;
@property (nonatomic, readonly, getter=isRecording) BOOL recording;
@property (nonatomic, readonly) CMTime recordedDuration;
@property (nonatomic, readonly) int64_t recordedFileSize;
@property (nonatomic) CMTime maxRecordedDuration;
@property (nonatomic) int64_t maxRecordedFileSize, minFreeDiskSpaceLimit;
@end
@interface AVCaptureMovieFileOutput : AVCaptureFileOutput
@property (nonatomic) CMTime movieFragmentInterval;
@property (nonatomic, copy, nullable) NSArray<AVMetadataItem *> *metadata;
@property (nonatomic, readonly) NSArray<AVVideoCodecType> *availableVideoCodecTypes;
- (NSDictionary<NSString *, id> *)outputSettingsForConnection:(AVCaptureConnection *)connection;
- (void)setOutputSettings:(nullable NSDictionary<NSString *, id> *)outputSettings forConnection:(AVCaptureConnection *)connection;
@end
@interface AVCaptureSession (ApxConnections)
@property (nonatomic, readonly) NSArray<AVCaptureConnection *> *connections;
- (void)addInputWithNoConnections:(AVCaptureInput *)input;
- (void)addOutputWithNoConnections:(AVCaptureOutput *)output;
- (BOOL)canAddConnection:(AVCaptureConnection *)connection;
- (void)addConnection:(AVCaptureConnection *)connection;
- (void)removeConnection:(AVCaptureConnection *)connection;
@property (nonatomic) BOOL usesApplicationAudioSession, automaticallyConfiguresApplicationAudioSession, automaticallyConfiguresCaptureDeviceForWideColor;
@end
@interface AVCaptureMultiCamSession : AVCaptureSession
@property (class, nonatomic, readonly, getter=isMultiCamSupported) BOOL multiCamSupported;
@property (nonatomic, readonly) float hardwareCost, systemPressureCost;
@end
@interface AVMetadataFaceObject : AVMetadataObject <NSCopying>
@property (readonly) NSInteger faceID;
@property (readonly) BOOL hasRollAngle, hasYawAngle;
@property (readonly) CGFloat rollAngle, yawAngle;
@end
// Depth, and several outputs together. There is no camera, so none of it ever comes; apps that can do without it ask first.
typedef NS_ENUM(NSInteger, AVCaptureOutputDataDroppedReason) {
  AVCaptureOutputDataDroppedReasonNone, AVCaptureOutputDataDroppedReasonLateData, AVCaptureOutputDataDroppedReasonOutOfBuffers, AVCaptureOutputDataDroppedReasonDiscontinuity
} NS_SWIFT_NAME(AVCaptureOutput.DataDroppedReason);
@interface AVDepthData : NSObject  // of a picture's file: an error, for no picture is read with its depth here
- (instancetype)init NS_UNAVAILABLE;
+ (nullable instancetype)depthDataFromDictionaryRepresentation:(NSDictionary *)imageSourceAuxDataInfoDictionary error:(NSError *_Nullable *_Nullable)outError;
@end
@class AVCaptureDepthDataOutput;
@protocol AVCaptureDepthDataOutputDelegate <NSObject>
@optional
- (void)depthDataOutput:(AVCaptureDepthDataOutput *)output didOutputDepthData:(AVDepthData *)depthData timestamp:(CMTime)timestamp connection:(AVCaptureConnection *)connection NS_SWIFT_NAME(depthDataOutput(_:didOutput:timestamp:connection:));
- (void)depthDataOutput:(AVCaptureDepthDataOutput *)output didDropDepthData:(AVDepthData *)depthData timestamp:(CMTime)timestamp connection:(AVCaptureConnection *)connection
                 reason:(AVCaptureOutputDataDroppedReason)reason NS_SWIFT_NAME(depthDataOutput(_:didDrop:timestamp:connection:reason:));
@end
@interface AVCaptureDepthDataOutput : AVCaptureOutput  // no session takes it
- (instancetype)init;
- (void)setDelegate:(nullable id<AVCaptureDepthDataOutputDelegate>)delegate callbackQueue:(nullable dispatch_queue_t)callbackQueue;
@property (nonatomic, weak, readonly, nullable) id<AVCaptureDepthDataOutputDelegate> delegate;
@property (nonatomic, readonly, nullable) dispatch_queue_t delegateCallbackQueue;
@property (nonatomic) BOOL alwaysDiscardsLateDepthData;
@property (nonatomic, getter=isFilteringEnabled) BOOL filteringEnabled;
@end
@interface AVCaptureSynchronizedData : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (readonly) CMTime timestamp;
@end
@interface AVCaptureSynchronizedSampleBufferData : AVCaptureSynchronizedData
@property (readonly) CMSampleBufferRef sampleBuffer;
@property (readonly) BOOL sampleBufferWasDropped;
@property (readonly) AVCaptureOutputDataDroppedReason droppedReason;
@end
@interface AVCaptureSynchronizedMetadataObjectData : AVCaptureSynchronizedData
@property (readonly) NSArray<__kindof AVMetadataObject *> *metadataObjects;
@end
@interface AVCaptureSynchronizedDepthData : AVCaptureSynchronizedData
@property (readonly) AVDepthData *depthData;
@property (readonly) BOOL depthDataWasDropped;
@property (readonly) AVCaptureOutputDataDroppedReason droppedReason;
@end
@interface AVCaptureSynchronizedDataCollection : NSObject <NSFastEnumeration>
- (instancetype)init NS_UNAVAILABLE;
- (nullable AVCaptureSynchronizedData *)synchronizedDataForCaptureOutput:(AVCaptureOutput *)captureOutput NS_SWIFT_NAME(synchronizedData(for:));
- (nullable AVCaptureSynchronizedData *)objectForKeyedSubscript:(AVCaptureOutput *)key;
@property (readonly) NSUInteger count;
@end
@class AVCaptureDataOutputSynchronizer;
@protocol AVCaptureDataOutputSynchronizerDelegate <NSObject>
- (void)dataOutputSynchronizer:(AVCaptureDataOutputSynchronizer *)synchronizer didOutputSynchronizedDataCollection:(AVCaptureSynchronizedDataCollection *)synchronizedDataCollection
    NS_SWIFT_NAME(dataOutputSynchronizer(_:didOutput:));
@end
@interface AVCaptureDataOutputSynchronizer : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithDataOutputs:(NSArray<AVCaptureOutput *> *)dataOutputs NS_DESIGNATED_INITIALIZER;
@property (retain, readonly) NSArray<AVCaptureOutput *> *dataOutputs;
- (void)setDelegate:(nullable id<AVCaptureDataOutputSynchronizerDelegate>)delegate queue:(nullable dispatch_queue_t)delegateCallbackQueue;
@property (nonatomic, weak, readonly, nullable) id<AVCaptureDataOutputSynchronizerDelegate> delegate;
@property (nonatomic, readonly, nullable) dispatch_queue_t delegateCallbackQueue;
@end
NS_ASSUME_NONNULL_END
#endif
