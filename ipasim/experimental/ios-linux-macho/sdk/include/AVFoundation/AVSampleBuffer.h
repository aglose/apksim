// Sample buffers that an app has itself, shown and played by a timebase.
#ifndef APX_AVSAMPLEBUFFER_H
#define APX_AVSAMPLEBUFFER_H
#import <AVFoundation/AVFoundation.h>
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <QuartzCore/QuartzCore.h>
NS_ASSUME_NONNULL_BEGIN
@class AVSampleBufferVideoRenderer;
typedef NS_ENUM(NSInteger, AVQueuedSampleBufferRenderingStatus) {
  AVQueuedSampleBufferRenderingStatusUnknown = 0, AVQueuedSampleBufferRenderingStatusRendering = 1, AVQueuedSampleBufferRenderingStatusFailed = 2,
};
typedef NS_OPTIONS(NSUInteger, AVAudioSpatializationFormats) {
  AVAudioSpatializationFormatNone = 0, AVAudioSpatializationFormatMonoAndStereo = 0x3, AVAudioSpatializationFormatMultichannel = 0x4,
  AVAudioSpatializationFormatMonoStereoAndMultichannel = 0x7,
};
FOUNDATION_EXPORT NSNotificationName const AVSampleBufferDisplayLayerReadyForDisplayDidChangeNotification, AVSampleBufferRenderSynchronizerRateDidChangeNotification,
    AVSampleBufferVideoRendererDidFailToDecodeNotification, AVSampleBufferVideoRendererRequiresFlushToResumeDecodingDidChangeNotification,
    AVSampleBufferAudioRendererWasFlushedAutomaticallyNotification;
FOUNDATION_EXPORT NSString *const AVSampleBufferVideoRendererDidFailToDecodeNotificationErrorKey, *const AVSampleBufferAudioRendererFlushTimeKey;

@protocol AVQueuedSampleBufferRendering <NSObject>
@property (retain, readonly) __attribute__((NSObject)) CMTimebaseRef timebase;
- (void)enqueueSampleBuffer:(CMSampleBufferRef)sampleBuffer NS_SWIFT_NAME(enqueue(_:));
- (void)flush;
@property (readonly, getter=isReadyForMoreMediaData) BOOL readyForMoreMediaData;
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^)(void))block NS_SWIFT_NAME(requestMediaDataWhenReady(on:using:));
- (void)stopRequestingMediaData;
@property (nonatomic, readonly) BOOL hasSufficientMediaDataForReliablePlaybackStart;
@end

@interface AVVideoPerformanceMetrics : NSObject
@property (nonatomic, readonly) NSInteger totalNumberOfFrames, numberOfDroppedFrames, numberOfCorruptedFrames, numberOfFramesDisplayedUsingOptimizedCompositing;
@property (nonatomic, readonly) NSTimeInterval totalAccumulatedFrameDelay;
@end

@interface AVSampleBufferVideoRenderer : NSObject <AVQueuedSampleBufferRendering>
@property (nonatomic, readonly) AVQueuedSampleBufferRenderingStatus status;
@property (nonatomic, readonly, nullable) NSError *error;
@property (nonatomic, readonly) BOOL requiresFlushToResumeDecoding;
- (void)flushWithRemovalOfDisplayedImage:(BOOL)removeDisplayedImage completionHandler:(void (^_Nullable)(void))handler
    NS_SWIFT_NAME(flush(removingDisplayedImage:completionHandler:));
- (void)expectMinimumUpcomingSampleBufferPresentationTime:(CMTime)minimumUpcomingPresentationTime;
- (void)expectMonotonicallyIncreasingUpcomingSampleBufferPresentationTimes;
- (void)resetUpcomingSampleBufferPresentationTimeExpectations;
- (nullable CVPixelBufferRef)copyDisplayedPixelBuffer CF_RETURNS_RETAINED NS_SWIFT_NAME(displayedPixelBuffer());
- (void)loadVideoPerformanceMetricsWithCompletionHandler:(void (^)(AVVideoPerformanceMetrics *_Nullable videoPerformanceMetrics))completionHandler;
@end

// Its pictures need the plugin "video" when they are compressed, and nothing when they are pixel buffers.
@interface AVSampleBufferDisplayLayer : CALayer <AVQueuedSampleBufferRendering>
@property (nonatomic, readonly) AVSampleBufferVideoRenderer *sampleBufferRenderer;
@property (retain, nullable) __attribute__((NSObject)) CMTimebaseRef controlTimebase;
@property (copy) AVLayerVideoGravity videoGravity;
@property (nonatomic, readonly, getter=isReadyForDisplay) BOOL readyForDisplay;
@property (nonatomic, readonly) AVQueuedSampleBufferRenderingStatus status;
@property (nonatomic, readonly, nullable) NSError *error;
@property (nonatomic, readonly) BOOL requiresFlushToResumeDecoding;
@property (nonatomic) BOOL preventsCapture, preventsDisplaySleepDuringVideoPlayback, preventsAutomaticBackgroundingDuringVideoPlayback;
@property (nonatomic, readonly) BOOL outputObscuredDueToInsufficientExternalProtection;
- (void)flushAndRemoveImage;
@end

// Nobody hears it, as there is no loudspeaker: what it gets goes by as time does.
@interface AVSampleBufferAudioRenderer : NSObject <AVQueuedSampleBufferRendering>
@property (nonatomic, readonly) AVQueuedSampleBufferRenderingStatus status;
@property (nonatomic, readonly, nullable) NSError *error;
@property (nonatomic, copy) AVAudioTimePitchAlgorithm audioTimePitchAlgorithm;
@property (nonatomic) AVAudioSpatializationFormats allowedAudioSpatializationFormats;
@property (nonatomic) float volume;
@property (nonatomic, getter=isMuted) BOOL muted;
- (void)flushFromSourceTime:(CMTime)time completionHandler:(void (^)(BOOL flushSucceeded))completionHandler NS_SWIFT_NAME(flush(fromSourceTime:completionHandler:));
@end

@interface AVSampleBufferRenderSynchronizer : NSObject
@property (retain, readonly) __attribute__((NSObject)) CMTimebaseRef timebase;
@property (nonatomic) float rate;
@property (nonatomic) BOOL delaysRateChangeUntilHasSufficientMediaData;
@property (nonatomic, readonly) NSArray<id<AVQueuedSampleBufferRendering>> *renderers;
- (CMTime)currentTime;
- (void)setRate:(float)rate time:(CMTime)time NS_SWIFT_NAME(setRate(_:time:));
- (void)setRate:(float)rate time:(CMTime)time atHostTime:(CMTime)hostTime NS_SWIFT_NAME(setRate(_:time:atHostTime:));
- (void)addRenderer:(id<AVQueuedSampleBufferRendering>)renderer;
- (void)removeRenderer:(id<AVQueuedSampleBufferRendering>)renderer atTime:(CMTime)time completionHandler:(void (^_Nullable)(BOOL didRemoveRenderer))completionHandler
    NS_SWIFT_NAME(removeRenderer(_:at:completionHandler:));
- (id)addPeriodicTimeObserverForInterval:(CMTime)interval queue:(nullable dispatch_queue_t)queue usingBlock:(void (^)(CMTime time))block
    NS_SWIFT_NAME(addPeriodicTimeObserver(forInterval:queue:using:));
- (id)addBoundaryTimeObserverForTimes:(NSArray<NSValue *> *)times queue:(nullable dispatch_queue_t)queue usingBlock:(void (^)(void))block
    NS_SWIFT_NAME(addBoundaryTimeObserver(forTimes:queue:using:));
- (void)removeTimeObserver:(id)observer;
@end
NS_ASSUME_NONNULL_END
#endif
