// A phone without a camera and a microphone, as the iOS simulator is one: no devices, and sessions that run without
// inputs.
#import <AVFoundation/AVFoundation.h>
#import "ApxSystem_Private.h"

#define K(type, name) type const name = @ #name;
K(AVCaptureDeviceType, AVCaptureDeviceTypeBuiltInWideAngleCamera)
K(AVCaptureDeviceType, AVCaptureDeviceTypeBuiltInTelephotoCamera)
    K(AVCaptureDeviceType, AVCaptureDeviceTypeBuiltInUltraWideCamera) K(AVCaptureDeviceType,
                                                                        AVCaptureDeviceTypeBuiltInDualCamera)
        K(AVCaptureDeviceType, AVCaptureDeviceTypeBuiltInTrueDepthCamera) K(AVCaptureDeviceType,
                                                                            AVCaptureDeviceTypeBuiltInMicrophone)
            K(AVCaptureSessionPreset, AVCaptureSessionPresetPhoto) K(AVCaptureSessionPreset, AVCaptureSessionPresetHigh)
                K(AVCaptureSessionPreset, AVCaptureSessionPresetMedium)
                    K(AVCaptureSessionPreset, AVCaptureSessionPresetLow) K(AVCaptureSessionPreset,
                                                                           AVCaptureSessionPreset640x480)
                        K(AVCaptureSessionPreset, AVCaptureSessionPreset1280x720) K(AVCaptureSessionPreset,
                                                                                    AVCaptureSessionPreset1920x1080)
                            K(AVCaptureSessionPreset, AVCaptureSessionPreset3840x2160)
                                K(NSNotificationName, AVCaptureSessionRuntimeErrorNotification)
                                    K(NSNotificationName, AVCaptureSessionDidStartRunningNotification)
                                        K(NSNotificationName, AVCaptureSessionDidStopRunningNotification)
                                            K(NSNotificationName, AVCaptureSessionWasInterruptedNotification)
                                                K(NSNotificationName, AVCaptureSessionInterruptionEndedNotification)
                                                    K(NSString *, AVCaptureSessionErrorKey) AVMetadataObjectType const
    AVMetadataObjectTypeQRCode = @"org.iso.QRCode",
    AVMetadataObjectTypeEAN13Code = @"org.gs1.EAN-13", AVMetadataObjectTypeEAN8Code = @"org.gs1.EAN-8",
    AVMetadataObjectTypeUPCECode = @"org.gs1.UPC-E", AVMetadataObjectTypeCode39Code = @"org.iso.Code39",
    AVMetadataObjectTypeCode93Code = @"com.intermec.Code93", AVMetadataObjectTypeCode128Code = @"org.iso.Code128",
    AVMetadataObjectTypePDF417Code = @"org.iso.PDF417", AVMetadataObjectTypeAztecCode = @"org.iso.Aztec",
    AVMetadataObjectTypeDataMatrixCode = @"org.iso.DataMatrix", AVMetadataObjectTypeFace = @"face";

static NSString *serviceOf(AVMediaType type) {
  if ([type isEqualToString:AVMediaTypeVideo]) return @"camera";
  if ([type isEqualToString:AVMediaTypeAudio]) return @"microphone";
  [NSException raise:NSInvalidArgumentException format:@"*** Media type must be either video or audio"];
  return nil;
}
@implementation AVCaptureDevice
+ (NSArray *)devices { return @[]; }
+ (NSArray *)devicesWithMediaType:(AVMediaType)type { return @[]; }
+ (AVCaptureDevice *)defaultDeviceWithMediaType:(AVMediaType)type { return nil; }
+ (AVCaptureDevice *)defaultDeviceWithDeviceType:(AVCaptureDeviceType)device
                                       mediaType:(AVMediaType)type
                                        position:(AVCaptureDevicePosition)p {
  return nil;
}
+ (AVCaptureDevice *)deviceWithUniqueID:(NSString *)identifier { return nil; }
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(AVMediaType)type {
  NSInteger a = ApxPermission(serviceOf(type));
  return !a      ? AVAuthorizationStatusNotDetermined
         : a > 0 ? AVAuthorizationStatusAuthorized
                 : AVAuthorizationStatusDenied;
}
+ (void)requestAccessForMediaType:(AVMediaType)type completionHandler:(void (^)(BOOL))handler {
  BOOL camera = [serviceOf(type) isEqualToString:@"camera"];
  ApxPermissionAskSimple(serviceOf(type), camera ? @"NSCameraUsageDescription" : @"NSMicrophoneUsageDescription",
                         camera ? @"Access the Camera" : @"Access the Microphone", ^(NSInteger answer) {
    dispatch_async(dispatch_get_global_queue(0, 0), ^{ handler(answer > 0); });
  });
}
// No instance exists; these are what a device without such parts answers.
- (BOOL)hasMediaType:(AVMediaType)type { return NO; }
- (BOOL)lockForConfiguration:(NSError **)error { return NO; }
- (void)unlockForConfiguration {}
- (BOOL)isTorchModeSupported:(AVCaptureTorchMode)mode { return NO; }
- (BOOL)isFocusModeSupported:(AVCaptureFocusMode)mode { return NO; }
@end
@implementation AVCaptureDeviceDiscoverySession
+ (instancetype)discoverySessionWithDeviceTypes:(NSArray *)types
                                      mediaType:(AVMediaType)type
                                       position:(AVCaptureDevicePosition)position {
  return [self new];
}
- (NSArray *)devices { return @[]; }
@end
@implementation AVCaptureInput
@end
@implementation AVCaptureDeviceInput
+ (instancetype)deviceInputWithDevice:(AVCaptureDevice *)device error:(NSError **)error {
  return [[self alloc] initWithDevice:device error:error];
}
- (instancetype)initWithDevice:(AVCaptureDevice *)device error:(NSError **)error {
  if (error)
    *error = [NSError errorWithDomain:AVFoundationErrorDomain code:AVErrorDeviceNotConnected userInfo:@{
      NSLocalizedDescriptionKey : @"Cannot Record",
      NSLocalizedFailureReasonErrorKey : @"No device"
    }];
  return nil;
}
@end
@implementation AVCaptureConnection
- (BOOL)isActive { return NO; }
- (BOOL)isVideoOrientationSupported { return NO; }
@end
@implementation AVCaptureOutput
- (NSArray *)connections { return @[]; }
- (AVCaptureConnection *)connectionWithMediaType:(AVMediaType)type { return nil; }
@end
@implementation AVCaptureVideoDataOutput {
  __weak id<AVCaptureVideoDataOutputSampleBufferDelegate> _receiver;
}
- (void)setSampleBufferDelegate:(id<AVCaptureVideoDataOutputSampleBufferDelegate>)delegate
                          queue:(dispatch_queue_t)queue {
  _receiver = delegate;
}
- (id<AVCaptureVideoDataOutputSampleBufferDelegate>)sampleBufferDelegate { return _receiver; }
- (NSDictionary *)videoSettings { return _videoSettings ?: @{}; }
@end
@implementation AVMetadataObject
@end
@implementation AVMetadataMachineReadableCodeObject
@end
@implementation AVCaptureMetadataOutput
- (void)setMetadataObjectsDelegate:(id<AVCaptureMetadataOutputObjectsDelegate>)delegate queue:(dispatch_queue_t)queue {}
- (NSArray *)availableMetadataObjectTypes { return @[]; }  // the types come with a video input
- (NSArray *)metadataObjectTypes { return @[]; }
- (void)setMetadataObjectTypes:(NSArray *)types {
  if (types.count)
    [NSException raise:NSInvalidArgumentException
                format:@"*** -[AVCaptureMetadataOutput setMetadataObjectTypes:] Unsupported type found "
                       @"- use -availableMetadataObjectTypes"];
}
@end
@implementation AVCapturePhoto
- (NSData *)fileDataRepresentation { return nil; }
@end
@implementation AVCapturePhotoSettings
+ (instancetype)photoSettings { return [self new]; }
- (instancetype)init {
  static _Atomic int64_t last;
  if ((self = [super init])) _uniqueID = ++last;
  return self;
}
// UNDOCUMENTED: that a copy keeps the number; +photoSettingsFromPhotoSettings: is what gives another.
- (id)copyWithZone:(NSZone *)zone {
  AVCapturePhotoSettings *copy = [[self.class allocWithZone:zone] init];
  copy->_uniqueID = _uniqueID;
  copy.flashMode = _flashMode;
  return copy;
}
@end
@implementation AVCapturePhotoOutput
- (NSArray<NSNumber *> *)supportedFlashModes { return @[ @(AVCaptureFlashModeOff) ]; }
- (NSArray<NSNumber *> *)availablePhotoPixelFormatTypes { return @[]; }
- (NSArray<NSNumber *> *)availableRawPhotoPixelFormatTypes { return @[]; }
- (void)capturePhotoWithSettings:(AVCapturePhotoSettings *)settings
                        delegate:(id<AVCapturePhotoCaptureDelegate>)delegate {
  [NSException raise:NSInvalidArgumentException
              format:@"*** -[AVCapturePhotoOutput capturePhotoWithSettings:delegate:] No active and "
                     @"enabled video connection"];
}
@end
@implementation AVCaptureSession {
  NSMutableArray *_in, *_out;
}
- (instancetype)init {
  if ((self = [super init])) {
    apx_gap("AVCaptureSession (this phone has no camera)");
    _in = [NSMutableArray array];
    _out = [NSMutableArray array];
    _sessionPreset = AVCaptureSessionPresetHigh;
  }
  return self;
}
- (BOOL)canSetSessionPreset:(AVCaptureSessionPreset)preset { return YES; }
- (NSArray *)inputs { return [_in copy]; }
- (NSArray *)outputs { return [_out copy]; }
- (BOOL)canAddInput:(AVCaptureInput *)input { return input && ![_in containsObject:input]; }
- (BOOL)canAddOutput:(AVCaptureOutput *)output {
  return output && ![_out containsObject:output] && ![output isKindOfClass:AVCaptureDepthDataOutput.class];  // no camera here tells depth
}
- (void)addInput:(AVCaptureInput *)input {
  if (![self canAddInput:input])
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVCaptureSession addInput:] Can't add %@", input];
  [_in addObject:input];
}
- (void)addOutput:(AVCaptureOutput *)output {
  if (![self canAddOutput:output])
    [NSException raise:NSInvalidArgumentException format:@"*** -[AVCaptureSession addOutput:] Can't add %@", output];
  [_out addObject:output];
}
- (void)removeInput:(AVCaptureInput *)input { [_in removeObject:input]; }
- (void)removeOutput:(AVCaptureOutput *)output { [_out removeObject:output]; }
- (void)beginConfiguration {}
- (void)commitConfiguration {}
- (void)_apxRun:(BOOL)run {
  if (run == _running) return;
  [self willChangeValueForKey:@"running"];
  _running = run;
  [self didChangeValueForKey:@"running"];
  NSString *name = run ? AVCaptureSessionDidStartRunningNotification : AVCaptureSessionDidStopRunningNotification;
  ApxOnMain(^{ [[NSNotificationCenter defaultCenter] postNotificationName:name object:self]; });
}
- (void)startRunning { [self _apxRun:YES]; }
- (void)stopRunning { [self _apxRun:NO]; }
@end
@implementation AVCaptureVideoPreviewLayer {
  AVLayerVideoGravity _gravity;
}
+ (instancetype)layerWithSession:(AVCaptureSession *)session { return [[self alloc] initWithSession:session]; }
- (instancetype)initWithSession:(AVCaptureSession *)session {
  if ((self = [super init])) _session = session;
  return self;
}
- (AVLayerVideoGravity)videoGravity { return _gravity ?: AVLayerVideoGravityResizeAspect; }
- (void)setVideoGravity:(AVLayerVideoGravity)gravity { _gravity = [gravity copy]; }
- (AVCaptureConnection *)connection { return nil; }
@end
