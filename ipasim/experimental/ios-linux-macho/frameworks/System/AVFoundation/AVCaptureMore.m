// A phone without a camera (AVCapture.m): the rest of what apps name.
#include "apx.h"
#import <AVFoundation/AVFoundation.h>
#import <objc/runtime.h>

@implementation AVFrameRateRange
@end
@implementation AVCaptureDeviceFormat
- (BOOL)isVideoStabilizationModeSupported:(AVCaptureVideoStabilizationMode)mode { return mode == AVCaptureVideoStabilizationModeOff; }
@end
@implementation AVCaptureInputPort
@end
@implementation AVCaptureInput (ApxPorts)
- (NSArray *)ports { return @[]; }
@end
@implementation AVCaptureDeviceInput (ApxPorts)
- (NSArray *)portsWithMediaType:(AVMediaType)type sourceDeviceType:(AVCaptureDeviceType)device sourceDevicePosition:(AVCaptureDevicePosition)position { return @[]; }
@end

// No instance exists; what a device without such parts answers.
@implementation AVCaptureDevice (ApxFormats)
- (AVCaptureDeviceType)deviceType { return AVCaptureDeviceTypeBuiltInWideAngleCamera; }
- (NSString *)modelID { return @""; }
- (NSString *)manufacturer { return @""; }
- (BOOL)isConnected { return NO; }
- (BOOL)isSuspended { return NO; }
- (NSArray *)formats { return @[]; }
- (AVCaptureDeviceFormat *)activeFormat { return (id _Nonnull)nil; }
- (void)setActiveFormat:(AVCaptureDeviceFormat *)format {}
- (CMTime)activeVideoMinFrameDuration { return kCMTimeInvalid; }
- (void)setActiveVideoMinFrameDuration:(CMTime)time {}
- (CMTime)activeVideoMaxFrameDuration { return kCMTimeInvalid; }
- (void)setActiveVideoMaxFrameDuration:(CMTime)time {}
- (CGFloat)videoZoomFactor { return 1; }
- (void)setVideoZoomFactor:(CGFloat)factor {}
- (CGFloat)minAvailableVideoZoomFactor { return 1; }
- (CGFloat)maxAvailableVideoZoomFactor { return 1; }
- (BOOL)isTorchAvailable { return NO; }
- (BOOL)isFlashAvailable { return NO; }
- (BOOL)isFocusPointOfInterestSupported { return NO; }
- (BOOL)isExposurePointOfInterestSupported { return NO; }
- (CGPoint)focusPointOfInterest { return CGPointMake(0.5, 0.5); }
- (void)setFocusPointOfInterest:(CGPoint)p {}
- (CGPoint)exposurePointOfInterest { return CGPointMake(0.5, 0.5); }
- (void)setExposurePointOfInterest:(CGPoint)p {}
- (AVCaptureExposureMode)exposureMode { return AVCaptureExposureModeLocked; }
- (void)setExposureMode:(AVCaptureExposureMode)mode {}
- (AVCaptureWhiteBalanceMode)whiteBalanceMode { return AVCaptureWhiteBalanceModeLocked; }
- (void)setWhiteBalanceMode:(AVCaptureWhiteBalanceMode)mode {}
- (BOOL)isSubjectAreaChangeMonitoringEnabled { return NO; }
- (void)setSubjectAreaChangeMonitoringEnabled:(BOOL)on {}
- (BOOL)isExposureModeSupported:(AVCaptureExposureMode)mode { return NO; }
- (BOOL)isWhiteBalanceModeSupported:(AVCaptureWhiteBalanceMode)mode { return NO; }
- (BOOL)setTorchModeOnWithLevel:(float)level error:(NSError **)error { return NO; }
- (BOOL)supportsAVCaptureSessionPreset:(AVCaptureSessionPreset)preset { return NO; }
- (void)rampToVideoZoomFactor:(CGFloat)factor withRate:(float)rate {}
@end
@implementation AVCaptureDeviceRotationCoordinator
- (instancetype)initWithDevice:(AVCaptureDevice *)device previewLayer:(CALayer *)layer {
  if ((self = [super init])) _device = device, _previewLayer = layer;
  return self;
}
// What the documentation gives for a phone that is held upright.
- (CGFloat)videoRotationAngleForHorizonLevelPreview { return 90; }
- (CGFloat)videoRotationAngleForHorizonLevelCapture { return 90; }
@end

// ---- Connections, which only an app makes, and which are never active ----
@interface ApxJoined : NSObject {
 @package
  NSArray *_ports;
  __weak AVCaptureOutput *_output;
  __weak AVCaptureVideoPreviewLayer *_layer;
  CGFloat _angle;
  BOOL _mirrored, _automatic;
  AVCaptureVideoStabilizationMode _steady;
}
@end
@implementation ApxJoined
@end
@implementation AVCaptureConnection (ApxPorts)
static ApxJoined *more(AVCaptureConnection *c) {
  static char key;
  ApxJoined *j = objc_getAssociatedObject(c, &key);
  if (!j) {
    j = [ApxJoined new];
    j->_automatic = YES;
    objc_setAssociatedObject(c, &key, j, OBJC_ASSOCIATION_RETAIN);
  }
  return j;
}
+ (instancetype)connectionWithInputPorts:(NSArray *)ports output:(AVCaptureOutput *)output { return [[self alloc] initWithInputPorts:ports output:output]; }
+ (instancetype)connectionWithInputPort:(AVCaptureInputPort *)port videoPreviewLayer:(AVCaptureVideoPreviewLayer *)layer { return [[self alloc] initWithInputPort:port videoPreviewLayer:layer]; }
- (instancetype)initWithInputPorts:(NSArray *)ports output:(AVCaptureOutput *)output {
  if ((self = [self init])) more(self)->_ports = [ports copy], more(self)->_output = output;
  return self;
}
- (instancetype)initWithInputPort:(AVCaptureInputPort *)port videoPreviewLayer:(AVCaptureVideoPreviewLayer *)layer {
  if ((self = [self init])) more(self)->_ports = port ? @[ port ] : @[], more(self)->_layer = layer;
  return self;
}
- (NSArray *)inputPorts { return more(self)->_ports ?: @[]; }
- (AVCaptureOutput *)output { return more(self)->_output; }
- (AVCaptureVideoPreviewLayer *)videoPreviewLayer { return more(self)->_layer; }
- (BOOL)isVideoRotationAngleSupported:(CGFloat)angle { return NO; }
- (CGFloat)videoRotationAngle { return more(self)->_angle; }
- (void)setVideoRotationAngle:(CGFloat)angle { more(self)->_angle = angle; }
- (BOOL)isVideoMirroringSupported { return NO; }
- (BOOL)isVideoMirrored { return more(self)->_mirrored; }
- (void)setVideoMirrored:(BOOL)yes { more(self)->_mirrored = yes; }
- (BOOL)automaticallyAdjustsVideoMirroring { return more(self)->_automatic; }
- (void)setAutomaticallyAdjustsVideoMirroring:(BOOL)yes { more(self)->_automatic = yes; }
- (BOOL)isVideoStabilizationSupported { return NO; }
- (AVCaptureVideoStabilizationMode)preferredVideoStabilizationMode { return more(self)->_steady; }
- (void)setPreferredVideoStabilizationMode:(AVCaptureVideoStabilizationMode)mode { more(self)->_steady = mode; }
- (AVCaptureVideoStabilizationMode)activeVideoStabilizationMode { return AVCaptureVideoStabilizationModeOff; }
@end

// ---- Outputs ----
@implementation AVCaptureAudioDataOutput {
  __weak id<AVCaptureAudioDataOutputSampleBufferDelegate> _receiver;
}
- (void)setSampleBufferDelegate:(id<AVCaptureAudioDataOutputSampleBufferDelegate>)delegate queue:(dispatch_queue_t)queue {
  if (delegate && !queue) [NSException raise:NSInvalidArgumentException format:@"*** -[AVCaptureAudioDataOutput setSampleBufferDelegate:queue:] NULL queue passed"];
  _receiver = delegate;
  _sampleBufferCallbackQueue = delegate ? queue : nil;
}
- (id<AVCaptureAudioDataOutputSampleBufferDelegate>)sampleBufferDelegate { return _receiver; }
- (NSDictionary *)audioSettings { return _audioSettings ?: @{}; }
- (NSDictionary *)recommendedAudioSettingsForAssetWriterWithOutputFileType:(AVFileType)type { return nil; }  // it has no connection
@end
@implementation AVCaptureFileOutput
- (instancetype)init {
  if ((self = [super init])) _maxRecordedDuration = kCMTimeInvalid;
  return self;
}
- (CMTime)recordedDuration { return kCMTimeZero; }
- (void)startRecordingToOutputFileURL:(NSURL *)url recordingDelegate:(id<AVCaptureFileOutputRecordingDelegate>)delegate {
  [NSException raise:NSInvalidArgumentException format:@"*** -[%@ startRecordingToOutputFileURL:recordingDelegate:] No active/enabled connections", self.class];
}
- (void)stopRecording {}
@end
@implementation AVCaptureMovieFileOutput
- (instancetype)init {
  if ((self = [super init])) _movieFragmentInterval = CMTimeMake(10, 1);
  return self;
}
- (NSArray *)availableVideoCodecTypes { return @[]; }  // they come with a connection
- (NSDictionary *)outputSettingsForConnection:(AVCaptureConnection *)connection { return @{}; }
- (void)setOutputSettings:(NSDictionary *)settings forConnection:(AVCaptureConnection *)connection {}
@end

// ---- Sessions ----
@implementation AVCaptureSession (ApxConnections)
- (NSArray *)connections { return @[]; }
- (void)addInputWithNoConnections:(AVCaptureInput *)input { [self addInput:input]; }
- (void)addOutputWithNoConnections:(AVCaptureOutput *)output { [self addOutput:output]; }
- (BOOL)canAddConnection:(AVCaptureConnection *)connection { return NO; }  // there is no input with a port
- (void)addConnection:(AVCaptureConnection *)connection { [NSException raise:NSInvalidArgumentException format:@"*** -[AVCaptureSession addConnection:] Can't add %@", connection]; }
- (void)removeConnection:(AVCaptureConnection *)connection {}
#define KEPT(name, set)                                                                                            \
  -(BOOL)name { return ![objc_getAssociatedObject(self, @selector(name)) boolValue]; }                             \
  -(void)set : (BOOL)yes { objc_setAssociatedObject(self, @selector(name), @(!yes), OBJC_ASSOCIATION_RETAIN); }
KEPT(usesApplicationAudioSession, setUsesApplicationAudioSession)
KEPT(automaticallyConfiguresApplicationAudioSession, setAutomaticallyConfiguresApplicationAudioSession)
KEPT(automaticallyConfiguresCaptureDeviceForWideColor, setAutomaticallyConfiguresCaptureDeviceForWideColor)
@end
@implementation AVCaptureMultiCamSession
+ (BOOL)isMultiCamSupported { return NO; }
@end
@implementation AVMetadataFaceObject
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

// ---- Depth, and outputs together: no camera, no data ----
@implementation AVDepthData
+ (instancetype)depthDataFromDictionaryRepresentation:(NSDictionary *)about error:(NSError **)error {
  apx_gap("AVFoundation: the depth of a picture (AVDepthData)");
  if (error) *error = [NSError errorWithDomain:AVFoundationErrorDomain code:AVErrorUnknown userInfo:@{NSLocalizedDescriptionKey : @"The depth of a picture cannot be read here."}];
  return nil;
}
@end
@implementation AVCaptureDepthDataOutput
- (instancetype)init {
  if ((self = [super init])) _alwaysDiscardsLateDepthData = _filteringEnabled = YES;
  return self;
}
- (void)setDelegate:(id<AVCaptureDepthDataOutputDelegate>)delegate callbackQueue:(dispatch_queue_t)queue {
  if (delegate && !queue) [NSException raise:NSInvalidArgumentException format:@"*** -[AVCaptureDepthDataOutput setDelegate:callbackQueue:] a delegate needs a queue"];
  _delegate = delegate, _delegateCallbackQueue = queue;
}
@end
@implementation AVCaptureSynchronizedData
- (CMTime)timestamp { return kCMTimeInvalid; }
@end
@implementation AVCaptureSynchronizedSampleBufferData
@end
@implementation AVCaptureSynchronizedMetadataObjectData
@end
@implementation AVCaptureSynchronizedDepthData
@end
@implementation AVCaptureSynchronizedDataCollection
- (AVCaptureSynchronizedData *)synchronizedDataForCaptureOutput:(AVCaptureOutput *)output { return nil; }
- (AVCaptureSynchronizedData *)objectForKeyedSubscript:(AVCaptureOutput *)output { return nil; }
- (NSUInteger)count { return 0; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained[])room count:(NSUInteger)n { return 0; }
@end
@implementation AVCaptureDataOutputSynchronizer
- (instancetype)initWithDataOutputs:(NSArray *)outputs {
  if (!outputs.count) [NSException raise:NSInvalidArgumentException format:@"*** -[AVCaptureDataOutputSynchronizer initWithDataOutputs:] needs an output"];
  if ((self = [super init])) _dataOutputs = [outputs copy];
  return self;
}
- (void)setDelegate:(id<AVCaptureDataOutputSynchronizerDelegate>)delegate queue:(dispatch_queue_t)queue {
  if (delegate && !queue) [NSException raise:NSInvalidArgumentException format:@"*** -[AVCaptureDataOutputSynchronizer setDelegate:queue:] a delegate needs a queue"];
  _delegate = delegate, _delegateCallbackQueue = queue;
}
@end
