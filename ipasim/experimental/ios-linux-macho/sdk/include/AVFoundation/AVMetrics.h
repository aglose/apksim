// What a player or a download did, one event after the other, for who measures it.
#ifndef APX_AVMETRICS_H
#define APX_AVMETRICS_H
#import <AVFoundation/AVFoundation.h>
#import <AVFoundation/AVContentKeySession.h>
NS_ASSUME_NONNULL_BEGIN
@class AVMetricEvent, AVMetricEventStream, AVMetricMediaResourceRequestEvent;
typedef NS_ENUM(NSInteger, AVMetricPlaybackMode) { AVMetricPlaybackModeLocal = 0, AVMetricPlaybackModeAirPlayVideo };  // UNDOCUMENTED: the numbers

@class AVContentKeySpecifier;
@protocol AVMetricEventStreamSubscriber
- (void)publisher:(id<AVMetricEventStreamPublisher>)publisher didReceiveEvent:(AVMetricEvent *)event;
@end
@interface AVMetricEventStream : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)eventStream;
- (BOOL)addPublisher:(id<AVMetricEventStreamPublisher>)publisher;
- (BOOL)setSubscriber:(nullable id<AVMetricEventStreamSubscriber>)subscriber queue:(nullable dispatch_queue_t)queue;
- (void)subscribeToMetricEvent:(Class)metricEventClass;
- (void)subscribeToMetricEvents:(NSArray<Class> *)metricEventClasses;
- (void)subscribeToAllMetricEvents;
@end
@interface AVPlayerItem (AVMetricEventStreamPublisher) <AVMetricEventStreamPublisher>
@end

@interface AVMetricEvent : NSObject <NSSecureCoding>
- (instancetype)init NS_UNAVAILABLE;
@property (readonly) NSDate *date;
@property (readonly) CMTime mediaTime;
@property (nullable, readonly) NSString *sessionID;
@end
@interface AVMetricErrorEvent : AVMetricEvent
@property (readonly) NSError *error;
@property (readonly) BOOL didRecover;
@end
@interface AVMetricMediaResourceRequestEvent : AVMetricEvent
@property (nullable, readonly) NSURL *url;
@property (nullable, readonly) NSString *serverAddress;
@property (readonly) NSDate *requestStartTime;
@property (readonly) NSDate *requestEndTime;
@property (readonly) NSDate *responseStartTime;
@property (readonly) NSDate *responseEndTime;
@property (readonly) NSRange byteRange;
@property (readonly, getter=wasReadFromCache) BOOL readFromCache;
@property (nullable, readonly) AVMetricErrorEvent *errorEvent;
@property (nullable, readonly) NSURLSessionTaskMetrics *networkTransactionMetrics;
@end
@interface AVMetricHLSPlaylistRequestEvent : AVMetricEvent
@property (nullable, readonly) NSURL *url;
@property (readonly) BOOL isMultivariantPlaylist;
@property (readonly) AVMediaType mediaType;
@property (nullable, readonly) AVMetricMediaResourceRequestEvent *mediaResourceRequestEvent;
@end
@interface AVMetricHLSMediaSegmentRequestEvent : AVMetricEvent
@property (nullable, readonly) NSURL *url;
@property (readonly) BOOL isMapSegment;
@property (readonly) AVMediaType mediaType;
@property (readonly) NSRange byteRange;
@property (readonly) NSURL *indexFileURL;
@property (readonly) NSTimeInterval segmentDuration;
@property (nullable, readonly) AVMetricMediaResourceRequestEvent *mediaResourceRequestEvent;
@end
@interface AVMetricContentKeyRequestEvent : AVMetricEvent
@property (readonly) AVContentKeySpecifier *contentKeySpecifier;
@property (readonly) AVMediaType mediaType;
@property (readonly) BOOL isClientInitiated;
@property (nullable, readonly) AVMetricMediaResourceRequestEvent *mediaResourceRequestEvent;
@end
@interface AVMetricPlayerItemLikelyToKeepUpEvent : AVMetricEvent
@property (nullable, readonly) AVAssetVariant *variant;
@property (readonly) NSTimeInterval timeTaken;
@property (readonly) NSArray<NSValue *> *loadedTimeRanges NS_REFINED_FOR_SWIFT;
@end
@interface AVMetricPlayerItemInitialLikelyToKeepUpEvent : AVMetricPlayerItemLikelyToKeepUpEvent
@property (readonly) NSArray<AVMetricHLSPlaylistRequestEvent *> *playlistRequestEvents;
@property (readonly) NSArray<AVMetricHLSMediaSegmentRequestEvent *> *mediaSegmentRequestEvents;
@property (readonly) NSArray<AVMetricContentKeyRequestEvent *> *contentKeyRequestEvents;
@end
@interface AVMetricPlayerItemRateChangeEvent : AVMetricEvent
@property (readonly) double rate;
@property (readonly) double previousRate;
@property (nullable, readonly) AVAssetVariant *variant;
@end
@interface AVMetricPlayerItemStallEvent : AVMetricPlayerItemRateChangeEvent
@end
@interface AVMetricPlayerItemSeekEvent : AVMetricPlayerItemRateChangeEvent
@end
@interface AVMetricPlayerItemSeekDidCompleteEvent : AVMetricPlayerItemRateChangeEvent
@property (readonly) BOOL didSeekInBuffer;
@end
@interface AVMetricMediaRendition : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nullable, readonly) NSString *stableID;
@property (nullable, readonly) NSURL *URL;
@end
@interface AVMetricPlayerItemVariantSwitchStartEvent : AVMetricEvent
@property (nullable, readonly) AVAssetVariant *fromVariant;
@property (readonly) AVAssetVariant *toVariant;
@property (readonly) NSArray<NSValue *> *loadedTimeRanges NS_REFINED_FOR_SWIFT;
@property (readonly) AVMetricMediaRendition *videoRendition;
@property (readonly) AVMetricMediaRendition *audioRendition;
@property (readonly) AVMetricMediaRendition *subtitleRendition;
@end
@interface AVMetricPlayerItemVariantSwitchEvent : AVMetricEvent
@property (nullable, readonly) AVAssetVariant *fromVariant;
@property (readonly) AVAssetVariant *toVariant;
@property (readonly) NSArray<NSValue *> *loadedTimeRanges NS_REFINED_FOR_SWIFT;
@property (readonly) BOOL didSucceed;
@property (readonly) AVMetricMediaRendition *videoRendition;
@property (readonly) AVMetricMediaRendition *audioRendition;
@property (readonly) AVMetricMediaRendition *subtitleRendition;
@end
@interface AVMetricPlayerItemPlaybackSummaryEvent : AVMetricEvent
@property (nullable, readonly) AVMetricErrorEvent *errorEvent;
@property (readonly) NSInteger recoverableErrorCount;
@property (readonly) NSInteger stallCount;
@property (readonly) NSInteger variantSwitchCount;
@property (readonly) NSInteger playbackDuration;
@property (readonly) NSInteger mediaResourceRequestCount;
@property (readonly) NSTimeInterval timeSpentRecoveringFromStall;
@property (readonly) NSTimeInterval timeSpentInInitialStartup;
@property (readonly) NSInteger timeWeightedAverageBitrate;
@property (readonly) NSInteger timeWeightedPeakBitrate;
@end
@interface AVMetricDownloadSummaryEvent : AVMetricEvent
@property (nullable, readonly) AVMetricErrorEvent *errorEvent;
@property (readonly) NSInteger recoverableErrorCount;
@property (readonly) NSInteger mediaResourceRequestCount;
@property (readonly) NSInteger bytesDownloadedCount;
@property (readonly) NSTimeInterval downloadDuration;
@property (readonly) NSArray<AVAssetVariant *> *variants;
@end
@interface AVMetricPlaybackModeSwitchEvent : AVMetricEvent  // never told: there is no AirPlay
@property (readonly) AVMetricPlaybackMode mode;
@end
NS_ASSUME_NONNULL_END
#endif
