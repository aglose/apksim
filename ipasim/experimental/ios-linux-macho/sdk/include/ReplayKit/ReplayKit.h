#ifndef APX_REPLAYKIT_H
#define APX_REPLAYKIT_H
#import <CoreMedia/CoreMedia.h>
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class RPScreenRecorder, RPPreviewViewController, RPBroadcastController, RPBroadcastHandler, RPBroadcastSampleHandler,
    RPBroadcastMP4ClipHandler, RPBroadcastActivityViewController, RPSystemBroadcastPickerView,
    RPBroadcastConfiguration;
@protocol RPScreenRecorderDelegate, RPPreviewViewControllerDelegate, RPBroadcastControllerDelegate,
    RPBroadcastActivityViewControllerDelegate;
typedef NS_ENUM(NSInteger, RPCameraPosition) {
  RPCameraPositionBack,
  RPCameraPositionFront,
};
typedef NS_ENUM(NSInteger, RPSampleBufferType) {
  RPSampleBufferTypeAudioApp,
  RPSampleBufferTypeAudioMic,
  RPSampleBufferTypeVideo,
};
typedef NS_ENUM(NSInteger, RPRecordingErrorCode) {
  RPRecordingErrorCodeSuccessful NS_SWIFT_NAME(codeSuccessful),
  RPRecordingErrorActivePhoneCall,
  RPRecordingErrorAttemptToStartInRecordingState,
  RPRecordingErrorAttemptToStopNonRecording,
  RPRecordingErrorBroadcastInvalidSession,
  RPRecordingErrorBroadcastSetupFailed,
  RPRecordingErrorCarPlay NS_SWIFT_NAME(carPlay),
  RPRecordingErrorContentResize NS_SWIFT_NAME(contentResize),
  RPRecordingErrorDisabled,
  RPRecordingErrorEntitlements,
  RPRecordingErrorFailed,
  RPRecordingErrorFailedApplicationConnectionInterrupted,
  RPRecordingErrorFailedApplicationConnectionInvalid,
  RPRecordingErrorFailedAssetWriterExportCanceled,
  RPRecordingErrorFailedAssetWriterExportFailed,
  RPRecordingErrorFailedAssetWriterFailedToSave,
  RPRecordingErrorFailedAssetWriterInWrongState,
  RPRecordingErrorFailedIncorrectTimeStamps,
  RPRecordingErrorFailedMediaServicesFailure,
  RPRecordingErrorFailedNoAssetWriter,
  RPRecordingErrorFailedNoMatchingApplicationContext,
  RPRecordingErrorFailedToObtainURL,
  RPRecordingErrorFailedToProcessFirstSample,
  RPRecordingErrorFailedToRemoveFile,
  RPRecordingErrorFailedToStartCaptureStack,
  RPRecordingErrorFailedToStart,
  RPRecordingErrorFailedToSave,
  RPRecordingErrorFilePermissions,
  RPRecordingErrorInsufficientStorage,
  RPRecordingErrorInterrupted,
  RPRecordingErrorInvalidParameter,
  RPRecordingErrorPhotoFailure,
  RPRecordingErrorRecordingInvalidSession,
  RPRecordingErrorSystemDormancy,
  RPRecordingErrorUnknown,
  RPRecordingErrorUserDeclined,
  RPRecordingErrorVideoMixingFailure,
  RPRecordingErrorExportClipToURLInProgress,
};
FOUNDATION_EXPORT NSString *const RPApplicationInfoBundleIdentifierKey;
FOUNDATION_EXPORT NSString *const RPVideoSampleOrientationKey;
FOUNDATION_EXPORT NSErrorDomain const RPRecordingErrorDomain;
@protocol RPScreenRecorderDelegate <NSObject>
@optional
- (void)screenRecorder:(RPScreenRecorder *)screenRecorder
    didStopRecordingWithPreviewViewController:(nullable RPPreviewViewController *)previewViewController
    error:(nullable NSError *)error NS_SWIFT_NAME(screenRecorder(_:didStopRecordingWith:error:));
- (void)screenRecorderDidChangeAvailability:(RPScreenRecorder *)screenRecorder;
- (void)screenRecorder:(RPScreenRecorder *)screenRecorder didStopRecordingWithError:(NSError *)error
    previewViewController:(nullable RPPreviewViewController *)previewViewController;
@end
@protocol RPPreviewViewControllerDelegate <NSObject>
@optional
- (void)previewControllerDidFinish:(RPPreviewViewController *)previewController;
- (void)previewController:(RPPreviewViewController *)previewController
    didFinishWithActivityTypes:(NSSet<NSString *> *)activityTypes;
@end
@protocol RPBroadcastControllerDelegate <NSObject>
@optional
- (void)broadcastController:(RPBroadcastController *)broadcastController didFinishWithError:(nullable NSError *)error;
- (void)broadcastController:(RPBroadcastController *)broadcastController
    didUpdateServiceInfo:(NSDictionary<NSString *, NSObject<NSCoding> *> *)serviceInfo;
- (void)broadcastController:(RPBroadcastController *)broadcastController didUpdateBroadcastURL:(NSURL *)broadcastURL
    NS_SWIFT_NAME(broadcastController(_:didUpdateBroadcast:));
@end
@protocol RPBroadcastActivityViewControllerDelegate <NSObject>
- (void)broadcastActivityViewController:(RPBroadcastActivityViewController *)broadcastActivityViewController
    didFinishWithBroadcastController:(nullable RPBroadcastController *)broadcastController
    error:(nullable NSError *)error NS_SWIFT_NAME(broadcastActivityViewController(_:didFinishWith:error:));
@end
@interface RPScreenRecorder : NSObject
+ (RPScreenRecorder *)sharedRecorder NS_SWIFT_NAME(shared());
@property (nonatomic, readonly, getter=isAvailable) BOOL available;
@property (nonatomic, readonly, getter=isRecording) BOOL recording;
@property (nonatomic, getter=isMicrophoneEnabled) BOOL microphoneEnabled;
@property (nonatomic, getter=isCameraEnabled) BOOL cameraEnabled;
@property (nonatomic, readonly, nullable) UIView *cameraPreviewView;
@property (nonatomic) RPCameraPosition cameraPosition;
@property (nonatomic, weak, nullable) id<RPScreenRecorderDelegate> delegate;
- (void)startRecordingWithHandler:(void (^_Nullable)(NSError *_Nullable error))handler
    NS_SWIFT_NAME(startRecording(handler:));
- (void)stopRecordingWithHandler:(void (^_Nullable)(RPPreviewViewController *_Nullable previewViewController, NSError *_Nullable error))handler
    NS_SWIFT_NAME(stopRecording(handler:));
- (void)stopRecordingWithOutputURL:(NSURL *)url
    completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(stopRecording(withOutput:completionHandler:));
- (void)startCaptureWithHandler:(void (^_Nullable)(CMSampleBufferRef sampleBuffer, RPSampleBufferType bufferType, NSError *_Nullable error))captureHandler
    completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(startCapture(handler:completionHandler:));
- (void)stopCaptureWithHandler:(void (^_Nullable)(NSError *_Nullable error))handler
    NS_SWIFT_NAME(stopCapture(handler:));
- (void)discardRecordingWithHandler:(void (^)(void))handler NS_SWIFT_NAME(discardRecording(handler:));
- (void)startRecordingWithMicrophoneEnabled:(BOOL)microphoneEnabled
    handler:(void (^_Nullable)(NSError *_Nullable error))handler
    NS_SWIFT_NAME(startRecording(withMicrophoneEnabled:handler:));
- (void)startClipBufferingWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(startClipBuffering(completionHandler:));
- (void)stopClipBufferingWithCompletionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(stopClipBuffering(completionHandler:));
- (void)exportClipToURL:(NSURL *)url duration:(NSTimeInterval)duration
    completionHandler:(void (^_Nullable)(NSError *_Nullable error))completionHandler
    NS_SWIFT_NAME(exportClip(to:duration:completionHandler:));
- (instancetype)init;
@end
@interface RPPreviewViewController : UIViewController <NSCoding>
@property (nonatomic, weak, nullable) id<RPPreviewViewControllerDelegate> previewControllerDelegate;
@end
@interface RPBroadcastController : NSObject
@property (nonatomic, readonly) NSURL *broadcastURL;
- (void)startBroadcastWithHandler:(void (^)(NSError *_Nullable error))handler NS_SWIFT_NAME(startBroadcast(handler:));
- (void)pauseBroadcast;
- (void)resumeBroadcast;
- (void)finishBroadcastWithHandler:(void (^)(NSError *_Nullable error))handler NS_SWIFT_NAME(finishBroadcast(handler:));
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, NSObject<NSCoding> *> *serviceInfo;
@property (nonatomic, readonly, nullable) NSString *broadcastExtensionBundleID;
@property (nonatomic, readonly, getter=isBroadcasting) BOOL broadcasting;
@property (nonatomic, readonly, getter=isPaused) BOOL paused;
@property (nonatomic, weak, nullable) id<RPBroadcastControllerDelegate> delegate;
@end
@interface RPBroadcastHandler : NSObject
- (void)updateServiceInfo:(NSDictionary<NSString *, NSObject<NSCoding> *> *)serviceInfo;
- (void)updateBroadcastURL:(NSURL *)broadcastURL NS_SWIFT_NAME(updateBroadcast(_:));
@end
@interface RPBroadcastSampleHandler : RPBroadcastHandler
- (void)broadcastStartedWithSetupInfo:(nullable NSDictionary<NSString *, NSObject *> *)setupInfo
    NS_SWIFT_NAME(broadcastStarted(withSetupInfo:));
- (void)broadcastPaused;
- (void)broadcastResumed;
- (void)broadcastFinished;
- (void)broadcastAnnotatedWithApplicationInfo:(NSDictionary *)applicationInfo
    NS_SWIFT_NAME(broadcastAnnotated(withApplicationInfo:));
- (void)processSampleBuffer:(CMSampleBufferRef)sampleBuffer withType:(RPSampleBufferType)sampleBufferType
    NS_SWIFT_NAME(processSampleBuffer(_:with:));
- (void)finishBroadcastWithError:(NSError *)error;
@end
@interface RPBroadcastMP4ClipHandler : RPBroadcastHandler
- (void)finishedProcessingMP4ClipWithUpdatedBroadcastConfiguration:(nullable RPBroadcastConfiguration *)broadcastConfiguration
    error:(nullable NSError *)error
    NS_SWIFT_NAME(finishedProcessingMP4Clip(withUpdatedBroadcastConfiguration:error:));
- (void)processMP4ClipWithURL:(nullable NSURL *)mp4ClipURL
    setupInfo:(nullable NSDictionary<NSString *, NSObject *> *)setupInfo finished:(BOOL)finished
    NS_SWIFT_NAME(processMP4Clip(with:setupInfo:finished:));
@end
@interface RPBroadcastActivityViewController : UIViewController <NSCoding>
+ (void)loadBroadcastActivityViewControllerWithHandler:(void (^)(RPBroadcastActivityViewController *_Nullable broadcastActivityViewController, NSError *_Nullable error))handler
    NS_SWIFT_NAME(load(handler:));
+ (void)loadBroadcastActivityViewControllerWithPreferredExtension:(nullable NSString *)preferredExtension
    handler:(void (^)(RPBroadcastActivityViewController *_Nullable broadcastActivityViewController, NSError *_Nullable error))handler
    NS_SWIFT_NAME(load(withPreferredExtension:handler:));
@property (nonatomic, weak, nullable) id<RPBroadcastActivityViewControllerDelegate> delegate;
@end
@interface RPSystemBroadcastPickerView : UIView <NSCoding>
@property (nonatomic, nullable) NSString *preferredExtension;
@property (nonatomic) BOOL showsMicrophoneButton;
@end
@interface RPBroadcastConfiguration : NSObject <NSSecureCoding>
@property (nonatomic) NSTimeInterval clipDuration;
@property (nonatomic, nullable) NSDictionary<NSString *, NSObject<NSCoding, NSSecureCoding> *>
    *videoCompressionProperties;
@end
NS_ASSUME_NONNULL_END
#endif
