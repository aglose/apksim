// ScreenCaptureKit from Apple's documentation, as on a phone whose owner does not let the app record: the picker is not available, and a stream does not start.
#ifndef SCREENCAPTUREKIT_H
#define SCREENCAPTUREKIT_H
#import <CoreGraphics/CoreGraphics.h>
#import <CoreMedia/CoreMedia.h>
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
@class SCStream, SCContentFilter, SCContentSharingPicker;
FOUNDATION_EXPORT NSErrorDomain const SCStreamErrorDomain;
typedef NS_ERROR_ENUM(SCStreamErrorDomain, SCStreamErrorCode) {
  SCStreamErrorUserDeclined = -3801, SCStreamErrorFailedToStart = -3802, SCStreamErrorMissingEntitlements = -3803, SCStreamErrorFailedApplicationConnectionInvalid = -3804,
  SCStreamErrorFailedApplicationConnectionInterrupted = -3805, SCStreamErrorFailedNoMatchingApplicationContext = -3806, SCStreamErrorAttemptToStartStreamState = -3807,
  SCStreamErrorAttemptToStopStreamState = -3808, SCStreamErrorAttemptToUpdateFilterState = -3809, SCStreamErrorAttemptToConfigState = -3810, SCStreamErrorInternalError = -3811,
  SCStreamErrorInvalidParameter = -3812, SCStreamErrorNoWindowList = -3813, SCStreamErrorNoDisplayList = -3814, SCStreamErrorNoCaptureSource = -3815, SCStreamErrorRemovingStream = -3816,
  SCStreamErrorUserStopped = -3817, SCStreamErrorFailedToStartAudioCapture = -3818, SCStreamErrorFailedToStopAudioCapture = -3819, SCStreamErrorFailedToStartMicrophoneCapture = -3820,
  SCStreamErrorSystemStoppedStream = -3821, SCStreamErrorInsufficientStorage = -3822, SCStreamErrorNotSupported = -3823, SCStreamErrorMissingBackgroundMode = -3824
};
typedef NS_ENUM(NSInteger, SCStreamOutputType) { SCStreamOutputTypeScreen, SCStreamOutputTypeAudio, SCStreamOutputTypeMicrophone };
typedef NS_ENUM(NSInteger, SCFrameStatus) { SCFrameStatusComplete, SCFrameStatusIdle, SCFrameStatusBlank, SCFrameStatusSuspended, SCFrameStatusStarted, SCFrameStatusStopped };
typedef NS_ENUM(NSInteger, SCStreamType) { SCStreamTypeWindow, SCStreamTypeDisplay };
typedef NS_ENUM(NSInteger, SCCaptureResolutionType) { SCCaptureResolutionAutomatic, SCCaptureResolutionBest, SCCaptureResolutionNominal };
typedef NS_ENUM(NSInteger, SCShareableContentStyle) { SCShareableContentStyleNone, SCShareableContentStyleWindow, SCShareableContentStyleDisplay, SCShareableContentStyleApplication };
typedef NS_ENUM(NSInteger, SCCaptureDynamicRange) { SCCaptureDynamicRangeSDR, SCCaptureDynamicRangeHDRLocalDisplay, SCCaptureDynamicRangeHDRCanonicalDisplay };
typedef NSString *SCStreamFrameInfo NS_TYPED_ENUM;
FOUNDATION_EXPORT SCStreamFrameInfo const SCStreamFrameInfoStatus, SCStreamFrameInfoDisplayTime, SCStreamFrameInfoScaleFactor, SCStreamFrameInfoContentScale, SCStreamFrameInfoContentRect,
    SCStreamFrameInfoBoundingRect, SCStreamFrameInfoScreenRect, SCStreamFrameInfoDirtyRects, SCStreamFrameInfoPresenterOverlayContentRect, SCStreamFrameInfoVideoOrientation;

@interface SCStreamConfiguration : NSObject
@property(nonatomic) size_t width, height;
@property(nonatomic) BOOL scalesToFit, preservesAspectRatio, showsCursor, capturesAudio, excludesCurrentProcessAudio, captureMicrophone;
@property(nonatomic) CGRect sourceRect, destinationRect;
@property(nonatomic) OSType pixelFormat;
@property(nonatomic) CMTime minimumFrameInterval;
@property(nonatomic) NSInteger queueDepth, sampleRate, channelCount;
@property(nonatomic) SCCaptureResolutionType captureResolution;
@property(nonatomic) SCCaptureDynamicRange captureDynamicRange;
@property(nonatomic, strong, nullable) NSString *streamName, *microphoneCaptureDeviceID;
@end

// Only the picker makes one, and that lets nobody pick.
@interface SCContentFilter : NSObject
@property(nonatomic, readonly) CGRect contentRect;
@property(nonatomic, readonly) float pointPixelScale;
@property(nonatomic, readonly) SCShareableContentStyle style;
@end

@protocol SCStreamOutput <NSObject>
@optional
- (void)stream:(SCStream *)stream didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer ofType:(SCStreamOutputType)type;
@end
@protocol SCStreamDelegate <NSObject>
@optional
- (void)stream:(SCStream *)stream didStopWithError:(NSError *)error;
- (void)streamDidBecomeActive:(SCStream *)stream;
- (void)streamDidBecomeInactive:(SCStream *)stream;
@end
@interface SCStream : NSObject
@property(nonatomic, readonly, nullable) CMClockRef synchronizationClock;
@property(nonatomic, readonly, getter=isCapturing) BOOL capturing;
- (instancetype)initWithFilter:(SCContentFilter *)contentFilter configuration:(SCStreamConfiguration *)streamConfig delegate:(nullable id<SCStreamDelegate>)delegate;
- (BOOL)addStreamOutput:(id<SCStreamOutput>)output type:(SCStreamOutputType)type sampleHandlerQueue:(nullable dispatch_queue_t)sampleHandlerQueue error:(NSError **)error;
- (BOOL)removeStreamOutput:(id<SCStreamOutput>)output type:(SCStreamOutputType)type error:(NSError **)error;
- (void)updateContentFilter:(SCContentFilter *)contentFilter completionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
- (void)updateConfiguration:(SCStreamConfiguration *)streamConfig completionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
- (void)startCaptureWithCompletionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
- (void)stopCaptureWithCompletionHandler:(nullable void (^)(NSError *_Nullable error))completionHandler;
@end

@protocol SCContentSharingPickerObserver <NSObject>
- (void)contentSharingPicker:(SCContentSharingPicker *)picker didCancelForStream:(nullable SCStream *)stream;
- (void)contentSharingPicker:(SCContentSharingPicker *)picker didUpdateWithFilter:(SCContentFilter *)filter forStream:(nullable SCStream *)stream;
- (void)contentSharingPickerStartDidFailWithError:(NSError *)error;
@end
@interface SCContentSharingPicker : NSObject
@property(class, readonly) SCContentSharingPicker *sharedPicker NS_SWIFT_NAME(shared);
@property(nonatomic, getter=isActive) BOOL active;
@property(nonatomic, readonly, getter=isAvailable) BOOL available;
- (void)addObserver:(id<SCContentSharingPickerObserver>)observer NS_SWIFT_NAME(add(_:));
- (void)removeObserver:(id<SCContentSharingPickerObserver>)observer NS_SWIFT_NAME(remove(_:));
- (void)present;
- (void)presentPickerUsingContentStyle:(SCShareableContentStyle)contentStyle NS_SWIFT_NAME(present(using:));
- (void)presentPickerForStream:(SCStream *)stream NS_SWIFT_NAME(present(for:));
- (void)presentPickerForStream:(SCStream *)stream usingContentStyle:(SCShareableContentStyle)contentStyle NS_SWIFT_NAME(present(for:using:));
- (void)presentPickerForCurrentApplication;
@end
NS_ASSUME_NONNULL_END
#endif
