#ifndef APX_AVASSETDOWNLOADTASK_H
#define APX_AVASSETDOWNLOADTASK_H
#import <AVFoundation/AVAsset.h>
#import <Foundation/NSURLSession.h>
NS_ASSUME_NONNULL_BEGIN
@class AVMediaSelection, AVMediaSelectionGroup, AVMediaSelectionOption, AVPlayerMediaSelectionCriteria;
// Downloads of HTTP Live Streams that have an end: each becomes a folder that AVURLAsset opens like the stream itself. A download ends with the app: it
// does not go on in the background, and one that was cancelled or failed leaves nothing behind.
FOUNDATION_EXPORT NSString *const AVAssetDownloadTaskMinimumRequiredMediaBitrateKey, *const AVAssetDownloadTaskMinimumRequiredPresentationSizeKey,
    *const AVAssetDownloadTaskMediaSelectionKey, *const AVAssetDownloadTaskMediaSelectionPrefersMultichannelKey,
    *const AVAssetDownloadTaskPrefersHDRKey, *const AVAssetDownloadTaskPrefersLosslessAudioKey;

@interface AVAssetVariantQualifier : NSObject <NSCopying>
+ (instancetype)assetVariantQualifierWithPredicate:(NSPredicate *)predicate;  // over AVAssetVariant
+ (instancetype)assetVariantQualifierWithVariant:(AVAssetVariant *)variant;
+ (NSPredicate *)predicateForPresentationWidth:(CGFloat)width operatorType:(NSPredicateOperatorType)operatorType;
+ (NSPredicate *)predicateForPresentationHeight:(CGFloat)height operatorType:(NSPredicateOperatorType)operatorType;
// Nothing is known here of a variant's sound before it is loaded: what asks for some channels, a rate or a kind fits no variant.
+ (NSPredicate *)predicateForChannelCount:(NSInteger)channelCount operatorType:(NSPredicateOperatorType)operatorType;
+ (NSPredicate *)predicateForChannelCount:(NSInteger)channelCount
                     mediaSelectionOption:(nullable AVMediaSelectionOption *)mediaSelectionOption
                             operatorType:(NSPredicateOperatorType)operatorType;
+ (NSPredicate *)predicateForAudioSampleRate:(double)sampleRate operatorType:(NSPredicateOperatorType)operatorType;
+ (NSPredicate *)predicateForAudioSampleRate:(double)sampleRate
                        mediaSelectionOption:(nullable AVMediaSelectionOption *)mediaSelectionOption
                                operatorType:(NSPredicateOperatorType)operatorType;
+ (NSPredicate *)predicateForBinauralAudio:(BOOL)isBinauralAudio;
+ (NSPredicate *)predicateForBinauralAudio:(BOOL)isBinauralAudio mediaSelectionOption:(nullable AVMediaSelectionOption *)mediaSelectionOption;
+ (NSPredicate *)predicateForImmersiveAudio:(BOOL)isImmersiveAudio;
+ (NSPredicate *)predicateForImmersiveAudio:(BOOL)isImmersiveAudio mediaSelectionOption:(nullable AVMediaSelectionOption *)mediaSelectionOption;
+ (NSPredicate *)predicateForDownmixAudio:(BOOL)isDownmixAudio;
+ (NSPredicate *)predicateForDownmixAudio:(BOOL)isDownmixAudio mediaSelectionOption:(nullable AVMediaSelectionOption *)mediaSelectionOption;
@end
@interface AVAssetDownloadContentConfiguration : NSObject <NSCopying>
@property (nonatomic, copy) NSArray<AVAssetVariantQualifier *> *variantQualifiers;
@property (nonatomic, copy) NSArray<AVMediaSelection *> *mediaSelections;
@end
@interface AVAssetDownloadConfiguration : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
+ (instancetype)downloadConfigurationWithAsset:(AVURLAsset *)asset title:(NSString *)title;
@property (nonatomic, copy, nullable) NSData *artworkData;  // for the list of downloads in Settings, which is not here
@property (nonatomic, readonly) AVAssetDownloadContentConfiguration *primaryContentConfiguration;
@property (nonatomic, copy) NSArray<AVAssetDownloadContentConfiguration *> *auxiliaryContentConfigurations;
@property (nonatomic) BOOL optimizesAuxiliaryContentConfigurations;
@property (nonatomic) BOOL downloadsInterstitialAssets;  // they are not downloaded: a gap says so
- (void)setInterstitialMediaSelectionCriteria:(NSArray<AVPlayerMediaSelectionCriteria *> *)criteria
                       forMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
@end

@interface AVAssetDownloadTask : NSURLSessionTask
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nonatomic, readonly) AVURLAsset *URLAsset;
@property (nonatomic, readonly) NSURL *destinationURL;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, id> *options;
@property (nonatomic, readonly) NSArray<NSValue *> *loadedTimeRanges;
@end
@interface AVAggregateAssetDownloadTask : NSURLSessionTask
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nonatomic, readonly) AVURLAsset *URLAsset;
@end
@protocol AVAssetDownloadDelegate <NSURLSessionTaskDelegate>
@optional
- (void)URLSession:(NSURLSession *)session assetDownloadTask:(AVAssetDownloadTask *)assetDownloadTask willDownloadToURL:(NSURL *)location;
- (void)URLSession:(NSURLSession *)session
       assetDownloadTask:(AVAssetDownloadTask *)assetDownloadTask
    willDownloadVariants:(NSArray<AVAssetVariant *> *)variants;
- (void)URLSession:(NSURLSession *)session
           assetDownloadTask:(AVAssetDownloadTask *)assetDownloadTask
    didResolveMediaSelection:(AVMediaSelection *)resolvedMediaSelection;
- (void)URLSession:(NSURLSession *)session
          assetDownloadTask:(AVAssetDownloadTask *)assetDownloadTask
           didLoadTimeRange:(CMTimeRange)timeRange
      totalTimeRangesLoaded:(NSArray<NSValue *> *)loadedTimeRanges
    timeRangeExpectedToLoad:(CMTimeRange)timeRangeExpectedToLoad;
- (void)URLSession:(NSURLSession *)session assetDownloadTask:(AVAssetDownloadTask *)assetDownloadTask didFinishDownloadingToURL:(NSURL *)location;
- (void)URLSession:(NSURLSession *)session
    aggregateAssetDownloadTask:(AVAggregateAssetDownloadTask *)aggregateAssetDownloadTask
             willDownloadToURL:(NSURL *)location;
- (void)URLSession:(NSURLSession *)session
    aggregateAssetDownloadTask:(AVAggregateAssetDownloadTask *)aggregateAssetDownloadTask
              didLoadTimeRange:(CMTimeRange)timeRange
         totalTimeRangesLoaded:(NSArray<NSValue *> *)loadedTimeRanges
       timeRangeExpectedToLoad:(CMTimeRange)timeRangeExpectedToLoad
             forMediaSelection:(AVMediaSelection *)mediaSelection;
- (void)URLSession:(NSURLSession *)session
      aggregateAssetDownloadTask:(AVAggregateAssetDownloadTask *)aggregateAssetDownloadTask
    didCompleteForMediaSelection:(AVMediaSelection *)mediaSelection;
@end
@interface AVAssetDownloadURLSession : NSURLSession
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
+ (AVAssetDownloadURLSession *)sessionWithConfiguration:(NSURLSessionConfiguration *)configuration
                                  assetDownloadDelegate:(nullable id<AVAssetDownloadDelegate>)delegate
                                          delegateQueue:(nullable NSOperationQueue *)delegateQueue;
- (AVAssetDownloadTask *)assetDownloadTaskWithConfiguration:(AVAssetDownloadConfiguration *)downloadConfiguration
    NS_SWIFT_NAME(makeAssetDownloadTask(downloadConfiguration:));
- (nullable AVAssetDownloadTask *)assetDownloadTaskWithURLAsset:(AVURLAsset *)URLAsset
                                                     assetTitle:(NSString *)title
                                               assetArtworkData:(nullable NSData *)artworkData
                                                        options:(nullable NSDictionary<NSString *, id> *)options
    NS_SWIFT_NAME(makeAssetDownloadTask(asset:assetTitle:assetArtworkData:options:));
- (nullable AVAssetDownloadTask *)assetDownloadTaskWithURLAsset:(AVURLAsset *)URLAsset
                                                 destinationURL:(NSURL *)destinationURL
                                                        options:(nullable NSDictionary<NSString *, id> *)options
    NS_SWIFT_NAME(makeAssetDownloadTask(asset:destinationURL:options:));
- (nullable AVAggregateAssetDownloadTask *)aggregateAssetDownloadTaskWithURLAsset:(AVURLAsset *)URLAsset
                                                                  mediaSelections:(NSArray<AVMediaSelection *> *)mediaSelections
                                                                       assetTitle:(NSString *)title
                                                                 assetArtworkData:(nullable NSData *)artworkData
                                                                          options:(nullable NSDictionary<NSString *, id> *)options
    NS_SWIFT_NAME(aggregateAssetDownloadTask(with:mediaSelections:assetTitle:assetArtworkData:options:));
@end

// What is in a folder that was downloaded.
@interface AVAssetCache : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@property (nonatomic, readonly, getter=isPlayableOffline) BOOL playableOffline;
- (NSArray<AVMediaSelectionOption *> *)mediaSelectionOptionsInMediaSelectionGroup:(AVMediaSelectionGroup *)mediaSelectionGroup;
@end
@interface AVURLAsset (AVURLAssetCache)
@property (nonatomic, readonly, nullable) AVAssetCache *assetCache;  // nil for what does not lie on this device
@end

// When the system may delete a download. It never does here; what an app sets is kept with the download.
typedef NSString *AVAssetDownloadedAssetEvictionPriority NS_TYPED_ENUM;
FOUNDATION_EXPORT AVAssetDownloadedAssetEvictionPriority const AVAssetDownloadedAssetEvictionPriorityImportant,
    AVAssetDownloadedAssetEvictionPriorityDefault;
@interface AVAssetDownloadStorageManagementPolicy : NSObject <NSCopying, NSMutableCopying>
@property (nonatomic, readonly, copy) AVAssetDownloadedAssetEvictionPriority priority;
@property (nonatomic, readonly, copy) NSDate *expirationDate;
@end
@interface AVMutableAssetDownloadStorageManagementPolicy : AVAssetDownloadStorageManagementPolicy
@property (nonatomic, copy) AVAssetDownloadedAssetEvictionPriority priority;
@property (nonatomic, copy) NSDate *expirationDate;
@end
@interface AVAssetDownloadStorageManager : NSObject
+ (AVAssetDownloadStorageManager *)sharedDownloadStorageManager NS_SWIFT_NAME(shared());
- (void)setStorageManagementPolicy:(AVAssetDownloadStorageManagementPolicy *)storageManagementPolicy forURL:(NSURL *)downloadStorageURL;
- (nullable AVAssetDownloadStorageManagementPolicy *)storageManagementPolicyForURL:(NSURL *)downloadStorageURL;
@end
@interface AVAssetDownloadTask (AVMetricEventStreamPublisher) <AVMetricEventStreamPublisher>
@end
NS_ASSUME_NONNULL_END
#endif
