#ifndef APX_AVKIT_H
#define APX_AVKIT_H
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class AVPlayerViewController;
// UNDOCUMENTED: the numbers, which are only in the order of the names. No film is rated here, and nothing of what fails is told with them.
extern NSErrorDomain const AVKitErrorDomain;
typedef NS_ERROR_ENUM(AVKitErrorDomain, AVKitError) {
  AVKitErrorUnknown, AVKitErrorContentRatingUnknown, AVKitErrorContentDisallowedByPasscode, AVKitErrorPictureInPictureStartFailed, AVKitErrorContentDisallowedByProfile
};
// Where in an item's film another one is shown, or stands in it.
@interface AVInterstitialTimeRange : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithTimeRange:(CMTimeRange)timeRange;
@property (readonly) CMTimeRange timeRange;
@end
@interface AVPlayerItem (AVKitAdditions)
@property (nonatomic, readonly) NSArray<AVInterstitialTimeRange *> *interstitialTimeRanges;  // from the playlist, or from an AVPlayerInterstitialEventController
@end
typedef NS_OPTIONS(NSUInteger, AVVideoFrameAnalysisType) {  // UNDOCUMENTED: the numbers
  AVVideoFrameAnalysisTypeDefault = 1 << 0, AVVideoFrameAnalysisTypeText = 1 << 1, AVVideoFrameAnalysisTypeSubject = 1 << 2,
  AVVideoFrameAnalysisTypeVisualSearch = 1 << 3, AVVideoFrameAnalysisTypeMachineReadableCode = 1 << 4,
};
typedef NS_ENUM(NSInteger, AVDisplayDynamicRange) { AVDisplayDynamicRangeAutomatic, AVDisplayDynamicRangeStandard, AVDisplayDynamicRangeConstrainedHigh, AVDisplayDynamicRangeHigh };
@protocol AVPlayerViewControllerDelegate <NSObject>
@optional
- (void)playerViewController:(AVPlayerViewController *)playerViewController
    willBeginFullScreenPresentationWithAnimationCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator;
- (void)playerViewController:(AVPlayerViewController *)playerViewController
    willEndFullScreenPresentationWithAnimationCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator;
- (void)playerViewController:(AVPlayerViewController *)playerViewController
    restoreUserInterfaceForFullScreenExitWithCompletionHandler:(void (^)(BOOL restored))completionHandler;
- (void)playerViewController:(AVPlayerViewController *)playerViewController willPresentInterstitialTimeRange:(AVInterstitialTimeRange *)interstitial
    NS_SWIFT_NAME(playerViewController(_:willPresent:));
- (void)playerViewController:(AVPlayerViewController *)playerViewController didPresentInterstitialTimeRange:(AVInterstitialTimeRange *)interstitial
    NS_SWIFT_NAME(playerViewController(_:didPresent:));
// Never called, as there is no picture in picture here.
- (BOOL)playerViewControllerShouldAutomaticallyDismissAtPictureInPictureStart:(AVPlayerViewController *)playerViewController;
- (void)playerViewControllerWillStartPictureInPicture:(AVPlayerViewController *)playerViewController;
- (void)playerViewControllerDidStartPictureInPicture:(AVPlayerViewController *)playerViewController;
- (void)playerViewController:(AVPlayerViewController *)playerViewController failedToStartPictureInPictureWithError:(NSError *)error;
- (void)playerViewControllerWillStopPictureInPicture:(AVPlayerViewController *)playerViewController;
- (void)playerViewControllerDidStopPictureInPicture:(AVPlayerViewController *)playerViewController;
- (void)playerViewController:(AVPlayerViewController *)playerViewController
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL restored))completionHandler;
@end
@interface AVPlayerViewController : UIViewController  // with controls; the film itself is black
@property (nonatomic, nullable) AVPlayer *player;
@property (nonatomic) BOOL showsPlaybackControls;
@property (nonatomic, copy) AVLayerVideoGravity videoGravity;
@property (nonatomic, readonly, getter=isReadyForDisplay) BOOL readyForDisplay;
@property (nonatomic, readonly, nullable) UIView *contentOverlayView;
@property (nonatomic) BOOL allowsPictureInPicturePlayback;
@property (nonatomic) BOOL entersFullScreenWhenPlaybackBegins;
@property (nonatomic) BOOL exitsFullScreenWhenPlaybackEnds;
@property (nonatomic) BOOL requiresLinearPlayback;
@property (nonatomic) BOOL updatesNowPlayingInfoCenter;
@property (nonatomic) BOOL canStartPictureInPictureAutomaticallyFromInline;
@property (nonatomic) BOOL allowsVideoFrameAnalysis API_AVAILABLE(ios(16.0));
@property (nonatomic) AVVideoFrameAnalysisType videoFrameAnalysisTypes API_AVAILABLE(ios(17.0));  // nothing looks at the pictures
@property (nonatomic, readonly) UIAction *toggleLookupAction API_AVAILABLE(ios(17.0));             // so this one is disabled
@property (nonatomic) BOOL showsTimecodes;
@property (nonatomic) AVDisplayDynamicRange preferredDisplayDynamicRange API_AVAILABLE(ios(26.0));  // the screen has only the standard one
@property (nonatomic, readonly) CGRect videoBounds;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id> *pixelBufferAttributes;
@property (nonatomic, weak, nullable) id<AVPlayerViewControllerDelegate> delegate;
@end
@class AVRoutePickerView;
NS_SWIFT_UI_ACTOR
@protocol AVRoutePickerViewDelegate <NSObject>
@optional
- (void)routePickerViewWillBeginPresentingRoutes:(AVRoutePickerView *)routePickerView;
- (void)routePickerViewDidEndPresentingRoutes:(AVRoutePickerView *)routePickerView;
@end
// The runner has one route, the phone itself, and the list that a tap shows says so.
NS_SWIFT_UI_ACTOR
@interface AVRoutePickerView : UIView
@property (nonatomic, nullable, weak) id<AVRoutePickerViewDelegate> delegate;
@property (nonatomic, strong, null_resettable) UIColor *activeTintColor;
@property (nonatomic) BOOL prioritizesVideoDevices;
@end

// The list of microphones, over the view that it belongs to.
@class AVInputPickerInteraction;
NS_SWIFT_UI_ACTOR NS_SWIFT_NAME(AVInputPickerInteraction.Delegate)
@protocol AVInputPickerInteractionDelegate <NSObject>
@optional
- (void)inputPickerInteractionWillBeginPresenting:(AVInputPickerInteraction *)inputPickerInteraction;
- (void)inputPickerInteractionDidEndPresenting:(AVInputPickerInteraction *)inputPickerInteraction;
- (void)inputPickerInteractionWillBeginDismissing:(AVInputPickerInteraction *)inputPickerInteraction;
- (void)inputPickerInteractionDidEndDismissing:(AVInputPickerInteraction *)inputPickerInteraction;
@end
NS_SWIFT_UI_ACTOR
@interface AVInputPickerInteraction : NSObject <UIInteraction>
- (instancetype)init;
- (instancetype)initWithAudioSession:(AVAudioSession *)audioSession;
@property (nonatomic, strong) AVAudioSession *audioSession;
@property (nonatomic, weak, nullable) id<AVInputPickerInteractionDelegate> delegate;
@property (nonatomic, readonly, getter=isPresented) BOOL presented;
- (void)present;
- (void)dismiss;
@end

// A menu with the subtitles of a film, for an app's own controls. How they look cannot be chosen: there is no MediaAccessibility.
typedef NS_OPTIONS(NSInteger, AVLegibleMediaOptionsMenuContents) {  // UNDOCUMENTED: the numbers
  AVLegibleMediaOptionsMenuContentsLegible = 1 << 0, AVLegibleMediaOptionsMenuContentsCaptionAppearance = 1 << 1,
  AVLegibleMediaOptionsMenuContentsAll = AVLegibleMediaOptionsMenuContentsLegible | AVLegibleMediaOptionsMenuContentsCaptionAppearance,
} NS_SWIFT_NAME(AVLegibleMediaOptionsMenuController.MenuContents);
typedef NS_ENUM(NSInteger, AVLegibleMediaOptionsMenuStateChangeReason) {
  AVLegibleMediaOptionsMenuStateChangeReasonNone, AVLegibleMediaOptionsMenuStateChangeReasonLanguageMismatch
} NS_SWIFT_NAME(AVLegibleMediaOptionsMenuController.StateChangeReason);
typedef struct AVLegibleMediaOptionsMenuState {
  BOOL enabled;
  AVLegibleMediaOptionsMenuStateChangeReason reason;
} AVLegibleMediaOptionsMenuState;
@class AVLegibleMediaOptionsMenuController;
NS_SWIFT_NAME(AVLegibleMediaOptionsMenuController.Delegate)
@protocol AVLegibleMediaOptionsMenuControllerDelegate <NSObject>
@optional
- (void)legibleMenuController:(AVLegibleMediaOptionsMenuController *)menuController didChangeMenuState:(AVLegibleMediaOptionsMenuState)state NS_SWIFT_NAME(legibleMenuController(_:didChange:));
- (void)legibleMenuController:(AVLegibleMediaOptionsMenuController *)menuController didRequestCaptionPreviewForProfileID:(NSString *)profileID;  // never
- (void)legibleMenuControllerDidRequestStoppingSubtitleCaptionPreview:(AVLegibleMediaOptionsMenuController *)menuController;                     // never
@end
@interface AVLegibleMediaOptionsMenuController : NSObject
- (instancetype)initWithPlayer:(nullable AVPlayer *)player;
- (nullable UIMenu *)menuWithContents:(AVLegibleMediaOptionsMenuContents)contents NS_SWIFT_NAME(menu(contents:));
@property (nonatomic, readonly) AVLegibleMediaOptionsMenuState menuState;
@property (nonatomic, nullable) AVPlayer *player;
@property (nonatomic, weak, nullable) id<AVLegibleMediaOptionsMenuControllerDelegate> delegate;
@end

// The speeds that an app's own menu offers.
@interface AVPlaybackSpeed : NSObject
@property (class, nonatomic, readonly) NSArray<AVPlaybackSpeed *> *systemDefaultSpeeds;
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithRate:(float)rate localizedName:(NSString *)localizedName;
@property (nonatomic, readonly) float rate;
@property (nonatomic, readonly) NSString *localizedName, *localizedNumericName;
@end
@interface AVPlayerViewController (ApxSpeeds)  // the controls have a menu with them, unless there are none
@property (nonatomic, copy) NSArray<AVPlaybackSpeed *> *speeds;
@property (nonatomic, readonly, nullable) AVPlaybackSpeed *selectedSpeed;
- (void)selectSpeed:(AVPlaybackSpeed *)speed;
@end

// Buttons of the phone that take a picture. There are none here, so the handlers are never called.
typedef NS_ENUM(NSUInteger, AVCaptureEventPhase) { AVCaptureEventPhaseBegan, AVCaptureEventPhaseEnded, AVCaptureEventPhaseCancelled };  // UNDOCUMENTED: the numbers
@interface AVCaptureEvent : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) AVCaptureEventPhase phase;
@property (nonatomic, readonly) BOOL shouldPlaySound;
@end
@interface AVCaptureEventSound : NSObject  // which only an event could play
@property (class, nonatomic, readonly) AVCaptureEventSound *cameraShutterSound NS_SWIFT_NAME(cameraShutter);
@property (class, nonatomic, readonly) AVCaptureEventSound *beginVideoRecordingSound NS_SWIFT_NAME(beginVideoRecording);
@property (class, nonatomic, readonly) AVCaptureEventSound *endVideoRecordingSound NS_SWIFT_NAME(endVideoRecording);
- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
@end
@interface AVCaptureEvent (ApxSound)
- (BOOL)playSound:(AVCaptureEventSound *)sound NS_SWIFT_NAME(play(_:));
@end
@interface AVCaptureEventInteraction : NSObject <UIInteraction>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithEventHandler:(void (^)(AVCaptureEvent *event))handler;
- (instancetype)initWithPrimaryEventHandler:(void (^)(AVCaptureEvent *event))primaryHandler secondaryEventHandler:(void (^)(AVCaptureEvent *event))secondaryHandler;
@property (nonatomic, readwrite, getter=isEnabled) BOOL enabled;
@property (class, nonatomic, readwrite) BOOL defaultCaptureSoundDisabled;
@end

@class AVPictureInPictureController;
@protocol AVPictureInPictureSampleBufferPlaybackDelegate <NSObject>
- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController setPlaying:(BOOL)playing;
- (CMTimeRange)pictureInPictureControllerTimeRangeForPlayback:(AVPictureInPictureController *)pictureInPictureController;
- (BOOL)pictureInPictureControllerIsPlaybackPaused:(AVPictureInPictureController *)pictureInPictureController;
- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController didTransitionToRenderSize:(CMVideoDimensions)newRenderSize;
- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController skipByInterval:(CMTime)skipInterval completionHandler:(void (^)(void))completionHandler;
@optional
- (BOOL)pictureInPictureControllerShouldProhibitBackgroundAudioPlayback:(AVPictureInPictureController *)pictureInPictureController;
@end
@interface AVPictureInPictureVideoCallViewController : UIViewController
@end
NS_SWIFT_NAME(AVPictureInPictureController.ContentSource)
@interface AVPictureInPictureControllerContentSource : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithPlayerLayer:(AVPlayerLayer *)playerLayer;
- (instancetype)initWithSampleBufferDisplayLayer:(AVSampleBufferDisplayLayer *)sampleBufferDisplayLayer playbackDelegate:(id<AVPictureInPictureSampleBufferPlaybackDelegate>)playbackDelegate;
- (instancetype)initWithActiveVideoCallSourceView:(UIView *)sourceView contentViewController:(AVPictureInPictureVideoCallViewController *)contentViewController;
@property (nonatomic, readonly, nullable) AVPlayerLayer *playerLayer;
@property (nonatomic, readonly, nullable) AVSampleBufferDisplayLayer *sampleBufferDisplayLayer;
@property (nonatomic, weak, readonly, nullable) id<AVPictureInPictureSampleBufferPlaybackDelegate> sampleBufferPlaybackDelegate;
@property (nonatomic, weak, readonly, nullable) UIView *activeVideoCallSourceView;
@property (nonatomic, readonly, nullable) AVPictureInPictureVideoCallViewController *activeVideoCallContentViewController;
@end
NS_SWIFT_UI_ACTOR
@protocol AVPictureInPictureControllerDelegate <NSObject>
@optional
- (void)pictureInPictureControllerWillStartPictureInPicture:(AVPictureInPictureController *)pictureInPictureController;
- (void)pictureInPictureControllerDidStartPictureInPicture:(AVPictureInPictureController *)pictureInPictureController;
- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController failedToStartPictureInPictureWithError:(NSError *)error;
- (void)pictureInPictureControllerWillStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController;
- (void)pictureInPictureControllerDidStopPictureInPicture:(AVPictureInPictureController *)pictureInPictureController;
- (void)pictureInPictureController:(AVPictureInPictureController *)pictureInPictureController
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler:(void (^)(BOOL restored))completionHandler;
@end
// Not supported, as on the devices for which +isPictureInPictureSupported says so.
@interface AVPictureInPictureController : NSObject
@property (class, nonatomic, readonly, getter=isPictureInPictureSupported) BOOL pictureInPictureSupported;
- (instancetype)init NS_UNAVAILABLE;
- (nullable instancetype)initWithPlayerLayer:(AVPlayerLayer *)playerLayer;
- (nullable instancetype)initWithContentSource:(AVPictureInPictureControllerContentSource *)contentSource;
@property (nonatomic, strong, nullable) AVPictureInPictureControllerContentSource *contentSource;
- (void)invalidatePlaybackState;
@property (nonatomic, readonly, nullable) AVPlayerLayer *playerLayer;
@property (nonatomic, weak, nullable) id<AVPictureInPictureControllerDelegate> delegate;
- (void)startPictureInPicture;
- (void)stopPictureInPicture;
@property (nonatomic, readonly, getter=isPictureInPicturePossible) BOOL pictureInPicturePossible;
@property (nonatomic, readonly, getter=isPictureInPictureActive) BOOL pictureInPictureActive;
@property (nonatomic, readonly, getter=isPictureInPictureSuspended) BOOL pictureInPictureSuspended;
@property (nonatomic) BOOL canStartPictureInPictureAutomaticallyFromInline, requiresLinearPlayback;
@end
NS_ASSUME_NONNULL_END
#endif
