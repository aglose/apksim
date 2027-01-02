#ifndef APX_AVFOUNDATION_H
#define APX_AVFOUNDATION_H
#import <AVFoundation/AVBase.h>
#import <AVFoundation/AVFAudio.h>
NS_ASSUME_NONNULL_BEGIN
// ---- Assets: what files say about themselves. Their pictures and samples need the plugin "video". ----
typedef NS_ENUM(NSInteger, AVKeyValueStatus) {
  AVKeyValueStatusUnknown,
  AVKeyValueStatusLoading,
  AVKeyValueStatusLoaded,
  AVKeyValueStatusFailed,
  AVKeyValueStatusCancelled,
};
@protocol AVAsynchronousKeyValueLoading
- (AVKeyValueStatus)statusOfValueForKey:(NSString *)key error:(NSError *_Nullable *_Nullable)outError;
- (void)loadValuesAsynchronouslyForKeys:(NSArray<NSString *> *)keys completionHandler:(nullable void (^)(void))handler;
@end
@class AVAsset, AVPlayer, AVPlayerItem, AVAssetResourceLoader, AVAssetResourceLoadingRequest;
typedef NSString *AVMediaCharacteristic NS_TYPED_ENUM;

// What is known of a film or a sound: title, artist, picture. Read from MPEG-4 and QuickTime files, ID3 tags and FLAC.
@interface AVMetadataItem : NSObject <NSCopying, NSMutableCopying, AVAsynchronousKeyValueLoading>
@property (nonatomic, readonly, copy, nullable) AVMetadataIdentifier identifier;
@property (nonatomic, readonly, copy, nullable) NSString *extendedLanguageTag;
@property (nonatomic, readonly, copy, nullable) NSLocale *locale;
@property (nonatomic, readonly) CMTime time;
@property (nonatomic, readonly) CMTime duration;
@property (nonatomic, readonly, copy, nullable) NSString *dataType;
@property (nonatomic, readonly, copy, nullable) id<NSObject, NSCopying> value;
@property (nonatomic, readonly, copy, nullable) NSDictionary<AVMetadataExtraAttributeKey, id> *extraAttributes;
@property (nonatomic, readonly, nullable) NSDate *startDate;
@property (nonatomic, readonly, nullable) NSString *stringValue;
@property (nonatomic, readonly, nullable) NSNumber *numberValue;
@property (nonatomic, readonly, nullable) NSDate *dateValue;
@property (nonatomic, readonly, nullable) NSData *dataValue;
@property (nonatomic, readonly, copy, nullable) id<NSObject, NSCopying> key;
@property (nonatomic, readonly, copy, nullable) AVMetadataKey commonKey;
@property (nonatomic, readonly, copy, nullable) AVMetadataKeySpace keySpace;
+ (nullable AVMetadataIdentifier)identifierForKey:(id)key keySpace:(AVMetadataKeySpace)keySpace;
+ (nullable AVMetadataKeySpace)keySpaceForIdentifier:(AVMetadataIdentifier)identifier NS_SWIFT_NAME(keySpace(forIdentifier:));
+ (nullable id)keyForIdentifier:(AVMetadataIdentifier)identifier NS_SWIFT_NAME(key(forIdentifier:));
+ (NSArray<AVMetadataItem *> *)metadataItemsFromArray:(NSArray<AVMetadataItem *> *)metadataItems filteredByIdentifier:(AVMetadataIdentifier)identifier;
+ (NSArray<AVMetadataItem *> *)metadataItemsFromArray:(NSArray<AVMetadataItem *> *)metadataItems
                                              withKey:(nullable id)key
                                             keySpace:(nullable AVMetadataKeySpace)keySpace;
+ (NSArray<AVMetadataItem *> *)metadataItemsFromArray:(NSArray<AVMetadataItem *> *)metadataItems
            filteredAndSortedAccordingToPreferredLanguages:(NSArray<NSString *> *)preferredLanguages;
@end
@interface AVMutableMetadataItem : AVMetadataItem
@property (nonatomic, readwrite, copy, nullable) AVMetadataIdentifier identifier;
@property (nonatomic, readwrite, copy, nullable) NSString *extendedLanguageTag;
@property (nonatomic, readwrite, copy, nullable) NSLocale *locale;
@property (nonatomic, readwrite) CMTime time;
@property (nonatomic, readwrite) CMTime duration;
@property (nonatomic, readwrite, copy, nullable) NSString *dataType;
@property (nonatomic, readwrite, copy, nullable) id<NSObject, NSCopying> value;
@property (nonatomic, readwrite, copy, nullable) NSDictionary<AVMetadataExtraAttributeKey, id> *extraAttributes;
@property (nonatomic, readwrite, nullable) NSDate *startDate;
@property (nonatomic, readwrite, copy, nullable) id<NSObject, NSCopying> key;
@property (nonatomic, readwrite, copy, nullable) AVMetadataKeySpace keySpace;
+ (AVMutableMetadataItem *)metadataItem;
@end

// ---- Tracks that are alternatives to each other: languages, subtitles. Subtitles are not drawn. ----
@class AVMediaSelectionGroup;
@interface AVMediaSelectionOption : NSObject <NSCopying>
@property (nonatomic, readonly) AVMediaType mediaType;
@property (nonatomic, readonly) NSArray<NSNumber *> *mediaSubTypes;
- (BOOL)hasMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
@property (nonatomic, readonly, getter=isPlayable) BOOL playable;
@property (nonatomic, readonly, nullable) NSString *extendedLanguageTag;
@property (nonatomic, readonly, nullable) NSLocale *locale;
@property (nonatomic, readonly) NSArray<AVMetadataItem *> *commonMetadata;
@property (nonatomic, readonly) NSString *displayName;
- (NSString *)displayNameWithLocale:(NSLocale *)locale NS_SWIFT_NAME(displayName(with:));
- (nullable AVMediaSelectionOption *)associatedMediaSelectionOptionInMediaSelectionGroup:(AVMediaSelectionGroup *)mediaSelectionGroup;
@end
@interface AVMediaSelectionGroup : NSObject <NSCopying>
@property (nonatomic, readonly) NSArray<AVMediaSelectionOption *> *options;
@property (nonatomic, readonly, nullable) AVMediaSelectionOption *defaultOption;
@property (nonatomic, readonly) BOOL allowsEmptySelection;
+ (NSArray<AVMediaSelectionOption *> *)playableMediaSelectionOptionsFromArray:(NSArray<AVMediaSelectionOption *> *)mediaSelectionOptions
    NS_SWIFT_NAME(playableMediaSelectionOptions(from:));
+ (NSArray<AVMediaSelectionOption *> *)mediaSelectionOptionsFromArray:(NSArray<AVMediaSelectionOption *> *)mediaSelectionOptions
                                                           withLocale:(NSLocale *)locale NS_SWIFT_NAME(mediaSelectionOptions(from:with:));
+ (NSArray<AVMediaSelectionOption *> *)mediaSelectionOptionsFromArray:(NSArray<AVMediaSelectionOption *> *)mediaSelectionOptions
                       filteredAndSortedAccordingToPreferredLanguages:(NSArray<NSString *> *)preferredLanguages
    NS_SWIFT_NAME(mediaSelectionOptions(from:filteredAndSortedAccordingToPreferredLanguages:));
+ (NSArray<AVMediaSelectionOption *> *)mediaSelectionOptionsFromArray:(NSArray<AVMediaSelectionOption *> *)mediaSelectionOptions
                                          withMediaCharacteristics:(NSArray<AVMediaCharacteristic> *)mediaCharacteristics
    NS_SWIFT_NAME(mediaSelectionOptions(from:withMediaCharacteristics:));
+ (NSArray<AVMediaSelectionOption *> *)mediaSelectionOptionsFromArray:(NSArray<AVMediaSelectionOption *> *)mediaSelectionOptions
                                       withoutMediaCharacteristics:(NSArray<AVMediaCharacteristic> *)mediaCharacteristics
    NS_SWIFT_NAME(mediaSelectionOptions(from:withoutMediaCharacteristics:));
@end
@interface AVMediaSelection : NSObject <NSCopying, NSMutableCopying>
@property (nonatomic, readonly, weak, nullable) AVAsset *asset;
- (nullable AVMediaSelectionOption *)selectedMediaOptionInMediaSelectionGroup:(AVMediaSelectionGroup *)mediaSelectionGroup;
- (BOOL)mediaSelectionCriteriaCanBeAppliedAutomaticallyToMediaSelectionGroup:(AVMediaSelectionGroup *)mediaSelectionGroup;
@end
@interface AVMutableMediaSelection : AVMediaSelection
- (void)selectMediaOption:(nullable AVMediaSelectionOption *)mediaSelectionOption inMediaSelectionGroup:(AVMediaSelectionGroup *)mediaSelectionGroup;
@end

// ---- Who delivers the bytes when the URL's scheme is the app's own ----
@interface AVAssetResourceLoadingRequestor : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) BOOL providesExpiredSessionReports;
@end
@interface AVAssetResourceLoadingContentInformationRequest : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, nullable) NSString *contentType;
@property (nonatomic, readonly, nullable) NSArray<NSString *> *allowedContentTypes;
@property (nonatomic) long long contentLength;
@property (nonatomic, getter=isByteRangeAccessSupported) BOOL byteRangeAccessSupported;
@property (nonatomic, copy, nullable) NSDate *renewalDate;
@property (nonatomic, getter=isEntireLengthAvailableOnDemand) BOOL entireLengthAvailableOnDemand API_AVAILABLE(ios(16.0));
@end
@interface AVAssetResourceLoadingDataRequest : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) long long requestedOffset;
@property (nonatomic, readonly) NSInteger requestedLength;
@property (nonatomic, readonly) BOOL requestsAllDataToEndOfResource;
@property (nonatomic, readonly) long long currentOffset;
- (void)respondWithData:(NSData *)data;
@end
@interface AVAssetResourceLoadingRequest : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) NSURLRequest *request;
@property (nonatomic, readonly) AVAssetResourceLoadingRequestor *requestor;
@property (nonatomic, readonly, getter=isFinished) BOOL finished;
@property (nonatomic, readonly, getter=isCancelled) BOOL cancelled;
@property (nonatomic, readonly, nullable) AVAssetResourceLoadingContentInformationRequest *contentInformationRequest;
@property (nonatomic, readonly, nullable) AVAssetResourceLoadingDataRequest *dataRequest;
@property (nonatomic, copy, nullable) NSURLResponse *response;
@property (nonatomic, copy, nullable) NSURLRequest *redirect;
- (void)finishLoading;
- (void)finishLoadingWithError:(nullable NSError *)error;
- (void)finishLoadingWithResponse:(nullable NSURLResponse *)response data:(nullable NSData *)data redirect:(nullable NSURLRequest *)redirect
    API_DEPRECATED("Use the properties and finishLoading", ios(6.0, 7.0));
- (nullable NSData *)streamingContentKeyRequestDataForApp:(NSData *)appIdentifier contentIdentifier:(NSData *)contentIdentifier options:(nullable NSDictionary<NSString *, id> *)options
                                                    error:(NSError **)outError;
- (nullable NSData *)persistentContentKeyFromKeyVendorResponse:(NSData *)keyVendorResponse options:(nullable NSDictionary<NSString *, id> *)options error:(NSError **)outError;
@end
@interface AVAssetResourceRenewalRequest : AVAssetResourceLoadingRequest
@end
@protocol AVAssetResourceLoaderDelegate <NSObject>
@optional
- (BOOL)resourceLoader:(AVAssetResourceLoader *)resourceLoader
    shouldWaitForLoadingOfRequestedResource:(AVAssetResourceLoadingRequest *)loadingRequest;
- (BOOL)resourceLoader:(AVAssetResourceLoader *)resourceLoader
    shouldWaitForRenewalOfRequestedResource:(AVAssetResourceRenewalRequest *)renewalRequest;
- (void)resourceLoader:(AVAssetResourceLoader *)resourceLoader didCancelLoadingRequest:(AVAssetResourceLoadingRequest *)loadingRequest;
- (BOOL)resourceLoader:(AVAssetResourceLoader *)resourceLoader
    shouldWaitForResponseToAuthenticationChallenge:(NSURLAuthenticationChallenge *)authenticationChallenge;
- (void)resourceLoader:(AVAssetResourceLoader *)resourceLoader
    didCancelAuthenticationChallenge:(NSURLAuthenticationChallenge *)authenticationChallenge;
@end
@interface AVAssetResourceLoader : NSObject  // asked only for schemes that the runner cannot load itself
- (instancetype)init NS_UNAVAILABLE;
- (void)setDelegate:(nullable id<AVAssetResourceLoaderDelegate>)delegate queue:(nullable dispatch_queue_t)delegateQueue;
@property (nonatomic, readonly, weak, nullable) id<AVAssetResourceLoaderDelegate> delegate;
@property (nonatomic, readonly, nullable) dispatch_queue_t delegateQueue;
@property (nonatomic) BOOL preloadsEligibleContentKeys;
@property (nonatomic) BOOL sendsCommonMediaClientDataAsHTTPHeaders;
@end
@interface AVAssetTrack : NSObject <NSCopying, AVAsynchronousKeyValueLoading>
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly, weak, nullable) AVAsset *asset;
@property (nonatomic, readonly) CMPersistentTrackID trackID;
@property (nonatomic, readonly) AVMediaType mediaType;
@property (nonatomic, readonly) NSArray *formatDescriptions;
@property (nonatomic, readonly, getter=isPlayable) BOOL playable;
@property (nonatomic, readonly, getter=isDecodable) BOOL decodable;
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly, getter=isSelfContained) BOOL selfContained;
@property (nonatomic, readonly) long long totalSampleDataLength;
- (BOOL)hasMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
@property (nonatomic, readonly) CMTimeRange timeRange;
@property (nonatomic, readonly) CMTimeScale naturalTimeScale;
@property (nonatomic, readonly) float estimatedDataRate;
@property (nonatomic, readonly, nullable) NSString *languageCode;
@property (nonatomic, readonly, nullable) NSString *extendedLanguageTag;
@property (nonatomic, readonly) CGSize naturalSize;
@property (nonatomic, readonly) CGAffineTransform preferredTransform;
@property (nonatomic, readonly) float preferredVolume;
@property (nonatomic, readonly) float nominalFrameRate;
@property (nonatomic, readonly) CMTime minFrameDuration;
@property (nonatomic, readonly) BOOL requiresFrameReordering;
@property (nonatomic, readonly) NSArray<AVMetadataItem *> *commonMetadata;
@property (nonatomic, readonly) NSArray<AVMetadataItem *> *metadata;
@end
@class AVAssetTrackSegment, AVCompositionTrack, AVVideoComposition, AVAudioMix;
@protocol AVVideoCompositing;
typedef NSString *AVTrackAssociationType NS_TYPED_ENUM NS_SWIFT_NAME(AVAssetTrack.AssociationType);
@interface AVAssetTrack (AVAssetTrackSegments)
@property (nonatomic, copy, readonly) NSArray<AVAssetTrackSegment *> *segments;
- (nullable AVAssetTrackSegment *)segmentForTrackTime:(CMTime)trackTime;
- (CMTime)samplePresentationTimeForTrackTime:(CMTime)trackTime;
- (void)loadSegmentForTrackTime:(CMTime)trackTime completionHandler:(void (^)(AVAssetTrackSegment *_Nullable_result, NSError *_Nullable))completionHandler;
- (void)loadSamplePresentationTimeForTrackTime:(CMTime)trackTime completionHandler:(void (^)(CMTime, NSError *_Nullable))completionHandler;
@property (nonatomic, readonly) NSArray<AVMetadataFormat> *availableMetadataFormats;
- (NSArray<AVMetadataItem *> *)metadataForFormat:(AVMetadataFormat)format;
@property (nonatomic, readonly) NSArray<AVTrackAssociationType> *availableTrackAssociationTypes;
- (NSArray<AVAssetTrack *> *)associatedTracksOfType:(AVTrackAssociationType)trackAssociationType;
@end
FOUNDATION_EXPORT NSString *const AVURLAssetPreferPreciseDurationAndTimingKey;
@interface AVAsset : NSObject <NSCopying, AVAsynchronousKeyValueLoading>
+ (instancetype)assetWithURL:(NSURL *)URL;
@property (nonatomic, readonly) CMTime duration;
@property (nonatomic, readonly) float preferredRate;
@property (nonatomic, readonly) float preferredVolume;
@property (nonatomic, readonly) CGAffineTransform preferredTransform;
@property (nonatomic, readonly) BOOL providesPreciseDurationAndTiming;
@property (nonatomic, readonly) NSArray<AVAssetTrack *> *tracks;
- (CMPersistentTrackID)unusedTrackID;
- (nullable AVAssetTrack *)compatibleTrackForCompositionTrack:(AVCompositionTrack *)compositionTrack NS_SWIFT_NAME(compatibleTrack(for:));
- (nullable AVAssetTrack *)trackWithTrackID:(CMPersistentTrackID)trackID;
- (NSArray<AVAssetTrack *> *)tracksWithMediaType:(AVMediaType)mediaType;
- (NSArray<AVAssetTrack *> *)tracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
// _Nullable_result: that there is none is an answer, and no error; `async` functions return an optional.
- (void)loadTrackWithTrackID:(CMPersistentTrackID)trackID
           completionHandler:(void (^)(AVAssetTrack *_Nullable_result, NSError *_Nullable))completionHandler API_AVAILABLE(ios(15.0));
- (void)loadTracksWithMediaType:(AVMediaType)mediaType
              completionHandler:(void (^)(NSArray<AVAssetTrack *> *_Nullable, NSError *_Nullable))completionHandler API_AVAILABLE(ios(15.0));
- (void)loadTracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic
                        completionHandler:(void (^)(NSArray<AVAssetTrack *> *_Nullable, NSError *_Nullable))completionHandler API_AVAILABLE(ios(15.0));
@property (nonatomic, readonly, getter=isPlayable) BOOL playable;
@property (nonatomic, readonly, getter=isReadable) BOOL readable;
@property (nonatomic, readonly, getter=isExportable) BOOL exportable;
@property (nonatomic, readonly, getter=isComposable) BOOL composable;
@property (nonatomic, readonly) BOOL hasProtectedContent;
@property (nonatomic, readonly) BOOL canContainFragments;
@property (nonatomic, readonly) BOOL containsFragments;
@property (nonatomic, readonly) CMTime overallDurationHint;
- (void)cancelLoading;
@property (nonatomic, readonly, nullable) AVMetadataItem *creationDate;
@property (nonatomic, readonly, nullable) NSString *lyrics;
@property (nonatomic, readonly) NSArray<AVMetadataItem *> *commonMetadata;
@property (nonatomic, readonly) NSArray<AVMetadataItem *> *metadata;
@property (nonatomic, readonly) NSArray<AVMetadataFormat> *availableMetadataFormats;
- (NSArray<AVMetadataItem *> *)metadataForFormat:(AVMetadataFormat)format;
- (void)loadMetadataForFormat:(AVMetadataFormat)format
            completionHandler:(void (^)(NSArray<AVMetadataItem *> *_Nullable, NSError *_Nullable))completionHandler
    NS_SWIFT_NAME(loadMetadata(for:completionHandler:)) API_AVAILABLE(ios(15.0));
@end
@interface AVAsset (AVAssetMediaSelection)
@property (nonatomic, readonly) NSArray<AVMediaCharacteristic> *availableMediaCharacteristicsWithMediaSelectionOptions;
- (nullable AVMediaSelectionGroup *)mediaSelectionGroupForMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
- (void)loadMediaSelectionGroupForMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic
                                    completionHandler:(void (^)(AVMediaSelectionGroup *_Nullable_result, NSError *_Nullable))completionHandler
    NS_SWIFT_NAME(loadMediaSelectionGroup(for:completionHandler:)) API_AVAILABLE(ios(15.0));
@property (nonatomic, readonly) AVMediaSelection *preferredMediaSelection;
@end
// The renditions of an HTTP Live Streaming playlist. Playlists are not read, so an asset has none and nobody gets one.
@interface AVAssetVariantVideoAttributes : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) CGSize presentationSize;
@property (nonatomic, readonly) double nominalFrameRate NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) NSArray<NSNumber *> *codecTypes NS_REFINED_FOR_SWIFT;
@end
@interface AVAssetVariant : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) double peakBitRate NS_REFINED_FOR_SWIFT;  // negative: not known
@property (nonatomic, readonly) double averageBitRate NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly, nullable) AVAssetVariantVideoAttributes *videoAttributes;
@end
@interface AVURLAsset : AVAsset
+ (NSArray<AVFileType> *)audiovisualTypes;
+ (NSArray<NSString *> *)audiovisualMIMETypes;
+ (BOOL)isPlayableExtendedMIMEType:(NSString *)extendedMIMEType;
+ (instancetype)URLAssetWithURL:(NSURL *)URL options:(nullable NSDictionary<NSString *, id> *)options;
- (instancetype)initWithURL:(NSURL *)URL options:(nullable NSDictionary<NSString *, id> *)options;
@property (nonatomic, readonly, copy) NSURL *URL;
@property (nonatomic, readonly) AVAssetResourceLoader *resourceLoader;
@property (nonatomic, readonly) NSArray<AVAssetVariant *> *variants API_AVAILABLE(ios(15.0));
@end
typedef NS_ENUM(NSInteger, AVAssetImageGeneratorResult) {
  AVAssetImageGeneratorSucceeded,
  AVAssetImageGeneratorFailed,
  AVAssetImageGeneratorCancelled,
} NS_SWIFT_NAME(AVAssetImageGenerator.Result);
typedef void (^AVAssetImageGeneratorCompletionHandler)(CMTime requestedTime, CGImageRef _Nullable image,
                                                       CMTime actualTime, AVAssetImageGeneratorResult result,
                                                       NSError *_Nullable error);
@interface AVAssetImageGenerator : NSObject  // every picture fails with AVErrorDecoderNotFound without the plugin "video"
+ (instancetype)assetImageGeneratorWithAsset:(AVAsset *)asset;
- (instancetype)initWithAsset:(AVAsset *)asset;
@property (nonatomic, readonly) AVAsset *asset;
@property (nonatomic) BOOL appliesPreferredTrackTransform;
@property (nonatomic) CGSize maximumSize;
@property (nonatomic, copy, nullable) AVVideoComposition *videoComposition;
@property (nonatomic, readonly, nullable) id<AVVideoCompositing> customVideoCompositor;
@property (nonatomic) CMTime requestedTimeToleranceBefore;
@property (nonatomic) CMTime requestedTimeToleranceAfter;
- (nullable CGImageRef)copyCGImageAtTime:(CMTime)requestedTime
                              actualTime:(nullable CMTime *)actualTime
                                   error:(NSError *_Nullable *_Nullable)outError CF_RETURNS_RETAINED;
- (void)generateCGImagesAsynchronouslyForTimes:(NSArray<NSValue *> *)requestedTimes
                             completionHandler:(AVAssetImageGeneratorCompletionHandler)handler;
- (void)generateCGImageAsynchronouslyForTime:(CMTime)requestedTime
                           completionHandler:(void (^)(CGImageRef _Nullable image, CMTime actualTime, NSError *_Nullable error))handler
    API_AVAILABLE(ios(16.0)) NS_SWIFT_DISABLE_ASYNC;
- (void)cancelAllCGImageGeneration;
@end

// ---- Reading samples: as they are in the file, or decoded with the plugin "video" ----
typedef NS_ENUM(NSInteger, AVAssetReaderStatus) {
  AVAssetReaderStatusUnknown = 0,
  AVAssetReaderStatusReading = 1,
  AVAssetReaderStatusCompleted = 2,
  AVAssetReaderStatusFailed = 3,
  AVAssetReaderStatusCancelled = 4,
} NS_SWIFT_NAME(AVAssetReader.Status);
@interface AVAssetReaderOutput : NSObject
@property (nonatomic, readonly) AVMediaType mediaType;
@property (nonatomic) BOOL alwaysCopiesSampleData;
@property (nonatomic) BOOL supportsRandomAccess;
- (nullable CMSampleBufferRef)copyNextSampleBuffer CF_RETURNS_RETAINED;
- (void)resetForReadingTimeRanges:(NSArray<NSValue *> *)timeRanges;
- (void)markConfigurationAsFinal;
@end
@interface AVAssetReaderTrackOutput : AVAssetReaderOutput
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)assetReaderTrackOutputWithTrack:(AVAssetTrack *)track outputSettings:(nullable NSDictionary<NSString *, id> *)outputSettings;
- (instancetype)initWithTrack:(AVAssetTrack *)track outputSettings:(nullable NSDictionary<NSString *, id> *)outputSettings;
@property (nonatomic, readonly) AVAssetTrack *track;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, id> *outputSettings;
@property (nonatomic, copy) NSString *audioTimePitchAlgorithm;
@end
@class AVTimedMetadataGroup;
@interface AVAssetReaderOutputMetadataAdaptor : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)assetReaderOutputMetadataAdaptorWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)trackOutput;
- (instancetype)initWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)trackOutput NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly) AVAssetReaderTrackOutput *assetReaderTrackOutput;
- (nullable AVTimedMetadataGroup *)nextTimedMetadataGroup;
@end
@interface AVAudioMixInputParameters : NSObject <NSCopying, NSMutableCopying>
@property (nonatomic, readonly) CMPersistentTrackID trackID;
@property (nonatomic, readonly, copy, nullable) NSString *audioTimePitchAlgorithm;
- (BOOL)getVolumeRampForTime:(CMTime)time startVolume:(nullable float *)startVolume endVolume:(nullable float *)endVolume timeRange:(nullable CMTimeRange *)timeRange;
@end
@interface AVMutableAudioMixInputParameters : AVAudioMixInputParameters
+ (instancetype)audioMixInputParametersWithTrack:(nullable AVAssetTrack *)track;
+ (instancetype)audioMixInputParameters;
@property (nonatomic) CMPersistentTrackID trackID;
@property (nonatomic, copy, nullable) NSString *audioTimePitchAlgorithm;
- (void)setVolumeRampFromStartVolume:(float)startVolume toEndVolume:(float)endVolume timeRange:(CMTimeRange)timeRange;
- (void)setVolume:(float)volume atTime:(CMTime)time;
@end
@interface AVAudioMix : NSObject <NSCopying, NSMutableCopying>
@property (nonatomic, readonly, copy) NSArray<AVAudioMixInputParameters *> *inputParameters;
@end
@interface AVMutableAudioMix : AVAudioMix
+ (instancetype)audioMix;
@property (nonatomic, copy) NSArray<AVAudioMixInputParameters *> *inputParameters;
@end
@interface AVAssetReaderAudioMixOutput : AVAssetReaderOutput
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)assetReaderAudioMixOutputWithAudioTracks:(NSArray<AVAssetTrack *> *)audioTracks audioSettings:(nullable NSDictionary<NSString *, id> *)audioSettings;
- (instancetype)initWithAudioTracks:(NSArray<AVAssetTrack *> *)audioTracks audioSettings:(nullable NSDictionary<NSString *, id> *)audioSettings;
@property (nonatomic, readonly) NSArray<AVAssetTrack *> *audioTracks;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, id> *audioSettings;
@property (nonatomic, copy, nullable) AVAudioMix *audioMix;
@property (nonatomic, copy) NSString *audioTimePitchAlgorithm;
@end
@interface AVAssetReader : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (nullable instancetype)assetReaderWithAsset:(AVAsset *)asset error:(NSError *_Nullable *_Nullable)outError;
- (nullable instancetype)initWithAsset:(AVAsset *)asset error:(NSError *_Nullable *_Nullable)outError;
@property (nonatomic, readonly) AVAsset *asset;
@property (readonly) AVAssetReaderStatus status;
@property (readonly, nullable) NSError *error;
@property (nonatomic) CMTimeRange timeRange;
@property (nonatomic, readonly) NSArray<AVAssetReaderOutput *> *outputs;
- (BOOL)canAddOutput:(AVAssetReaderOutput *)output;
- (void)addOutput:(AVAssetReaderOutput *)output;
- (BOOL)startReading;
- (void)cancelReading;
@end

// ---- Playing: time passes; there are pictures with the plugin "video", and there is no loudspeaker ----
typedef NS_ENUM(NSInteger, AVPlayerItemStatus) {
  AVPlayerItemStatusUnknown = 0,
  AVPlayerItemStatusReadyToPlay = 1,
  AVPlayerItemStatusFailed = 2,
} NS_SWIFT_NAME(AVPlayerItem.Status);
FOUNDATION_EXPORT NSNotificationName const AVPlayerItemTimeJumpedNotification, AVPlayerItemDidPlayToEndTimeNotification,
    AVPlayerItemFailedToPlayToEndTimeNotification, AVPlayerItemPlaybackStalledNotification,
    AVPlayerItemNewAccessLogEntryNotification, AVPlayerItemNewErrorLogEntryNotification;
FOUNDATION_EXPORT NSString *const AVPlayerItemFailedToPlayToEndTimeErrorKey;
typedef NSString *AVAudioTimePitchAlgorithm NS_TYPED_ENUM;
@interface AVPlayerItemTrack : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly, nullable) AVAssetTrack *assetTrack;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly) float currentVideoFrameRate;
@end
// What it took to load an item from a server or from the app. An event for each variant that was played.
@interface AVPlayerItemAccessLogEvent : NSObject <NSCopying>
@property (nonatomic, readonly) NSInteger numberOfMediaRequests;
@property (nonatomic, readonly, nullable) NSDate *playbackStartDate;
@property (nonatomic, readonly, nullable) NSString *URI;
@property (nonatomic, readonly, nullable) NSString *serverAddress;
@property (nonatomic, readonly) NSInteger numberOfServerAddressChanges;
@property (nonatomic, readonly, nullable) NSString *playbackSessionID;
@property (nonatomic, readonly) NSTimeInterval playbackStartOffset;
@property (nonatomic, readonly) NSTimeInterval segmentsDownloadedDuration;
@property (nonatomic, readonly) NSTimeInterval durationWatched;
@property (nonatomic, readonly) NSInteger numberOfStalls;
@property (nonatomic, readonly) long long numberOfBytesTransferred;
@property (nonatomic, readonly) NSTimeInterval transferDuration;
@property (nonatomic, readonly) double observedBitrate;
@property (nonatomic, readonly) double indicatedBitrate;
@property (nonatomic, readonly) double indicatedAverageBitrate;
@property (nonatomic, readonly) double averageVideoBitrate;
@property (nonatomic, readonly) double averageAudioBitrate;
@property (nonatomic, readonly) NSInteger numberOfDroppedVideoFrames;
@property (nonatomic, readonly) NSTimeInterval startupTime;
@property (nonatomic, readonly) NSInteger downloadOverdue;
@property (nonatomic, readonly) double observedBitrateStandardDeviation;
@property (nonatomic, readonly, nullable) NSString *playbackType;
@property (nonatomic, readonly) NSInteger mediaRequestsWWAN;
@property (nonatomic, readonly) double switchBitrate;
@property (nonatomic, readonly) NSInteger numberOfSegmentsDownloaded API_DEPRECATED("Use numberOfMediaRequests", ios(4.3, 7.0));
@property (nonatomic, readonly) double observedMaxBitrate API_DEPRECATED("Use observedBitrateStandardDeviation", ios(4.3, 15.0));
@property (nonatomic, readonly) double observedMinBitrate API_DEPRECATED("Use observedBitrateStandardDeviation", ios(4.3, 15.0));
@end
@interface AVPlayerItemAccessLog : NSObject <NSCopying>
@property (nonatomic, readonly) NSArray<AVPlayerItemAccessLogEvent *> *events;
- (nullable NSData *)extendedLogData;
@property (nonatomic, readonly) NSStringEncoding extendedLogDataStringEncoding;
@end
@interface AVPlayerItemErrorLogEvent : NSObject <NSCopying>
@property (nonatomic, readonly, nullable) NSDate *date;
@property (nonatomic, readonly, nullable) NSString *URI;
@property (nonatomic, readonly, nullable) NSString *serverAddress;
@property (nonatomic, readonly, nullable) NSString *playbackSessionID;
@property (nonatomic, readonly) NSInteger errorStatusCode;
@property (nonatomic, readonly) NSString *errorDomain;
@property (nonatomic, readonly, nullable) NSString *errorComment;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, NSString *> *allHTTPResponseHeaderFields;
@end
@interface AVPlayerItemErrorLog : NSObject <NSCopying>
@property (nonatomic, readonly) NSArray<AVPlayerItemErrorLogEvent *> *events;
- (nullable NSData *)extendedLogData;
@property (nonatomic, readonly) NSStringEncoding extendedLogDataStringEncoding;
@end
@class AVPlayerItemOutput;
@protocol AVPlayerItemOutputPullDelegate <NSObject>
@optional
- (void)outputMediaDataWillChange:(AVPlayerItemOutput *)sender;
- (void)outputSequenceWasFlushed:(AVPlayerItemOutput *)output;
@end
@interface AVPlayerItemOutput : NSObject
- (CMTime)itemTimeForHostTime:(CFTimeInterval)hostTimeInSeconds;
- (CMTime)itemTimeForMachAbsoluteTime:(int64_t)machAbsoluteTime;
@property (nonatomic) BOOL suppressesPlayerRendering;
@end
@interface AVPlayerItemVideoOutput : AVPlayerItemOutput  // BGRA, 420v, 420f and x420
- (instancetype)initWithPixelBufferAttributes:(nullable NSDictionary<NSString *, id> *)pixelBufferAttributes;
- (instancetype)initWithOutputSettings:(nullable NSDictionary<NSString *, id> *)outputSettings;
- (BOOL)hasNewPixelBufferForItemTime:(CMTime)itemTime;
- (nullable CVPixelBufferRef)copyPixelBufferForItemTime:(CMTime)itemTime itemTimeForDisplay:(nullable CMTime *)outItemTimeForDisplay CF_RETURNS_RETAINED;
- (void)setDelegate:(nullable id<AVPlayerItemOutputPullDelegate>)delegate queue:(nullable dispatch_queue_t)delegateQueue;
- (void)requestNotificationOfMediaDataChangeWithAdvanceInterval:(NSTimeInterval)interval;
@property (nonatomic, readonly, weak, nullable) id<AVPlayerItemOutputPullDelegate> delegate;
@property (nonatomic, readonly, nullable) dispatch_queue_t delegateQueue;
@end
@interface AVPlayerItem : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)playerItemWithURL:(NSURL *)URL;
+ (instancetype)playerItemWithAsset:(AVAsset *)asset;
+ (instancetype)playerItemWithAsset:(AVAsset *)asset automaticallyLoadedAssetKeys:(nullable NSArray<NSString *> *)keys;
- (instancetype)initWithURL:(NSURL *)URL;
- (instancetype)initWithAsset:(AVAsset *)asset;
- (instancetype)initWithAsset:(AVAsset *)asset automaticallyLoadedAssetKeys:(nullable NSArray<NSString *> *)keys;
@property (nonatomic, readonly) AVPlayerItemStatus status;
@property (nonatomic, readonly, nullable) NSError *error;
@property (nonatomic, readonly) AVAsset *asset;
@property (nonatomic, readonly) NSArray<AVPlayerItemTrack *> *tracks;
@property (nonatomic, readonly) NSArray<NSString *> *automaticallyLoadedAssetKeys;
@property (nonatomic, readonly) CMTime duration;
@property (nonatomic, readonly) CGSize presentationSize;
@property (nonatomic, readonly) NSArray<NSValue *> *loadedTimeRanges;
@property (nonatomic, readonly) NSArray<NSValue *> *seekableTimeRanges;
@property (nonatomic, readonly, getter=isPlaybackLikelyToKeepUp) BOOL playbackLikelyToKeepUp;
@property (nonatomic, readonly, getter=isPlaybackBufferFull) BOOL playbackBufferFull;
@property (nonatomic, readonly, getter=isPlaybackBufferEmpty) BOOL playbackBufferEmpty;
@property (nonatomic, readonly) BOOL canPlayFastForward, canPlaySlowForward, canPlayReverse, canPlaySlowReverse, canPlayFastReverse;
@property (nonatomic, readonly) BOOL canStepForward, canStepBackward;
@property (nonatomic) CMTime forwardPlaybackEndTime;
@property (nonatomic) CMTime reversePlaybackEndTime;
@property (nonatomic) NSTimeInterval preferredForwardBufferDuration;
@property (nonatomic) BOOL canUseNetworkResourcesForLiveStreamingWhilePaused;
@property (nonatomic) double preferredPeakBitRate;
@property (nonatomic) double preferredPeakBitRateForExpensiveNetworks API_AVAILABLE(ios(15.0));
@property (nonatomic) CGSize preferredMaximumResolution;
@property (nonatomic) CGSize preferredMaximumResolutionForExpensiveNetworks API_AVAILABLE(ios(15.0));
@property (nonatomic, copy) AVAudioTimePitchAlgorithm audioTimePitchAlgorithm;
@property (nonatomic, copy, nullable) AVAudioMix *audioMix;
@property (nonatomic, copy, nullable) AVVideoComposition *videoComposition;
@property (nonatomic, readonly, nullable) id<AVVideoCompositing> customVideoCompositor;
@property (nonatomic) BOOL seekingWaitsForVideoCompositionRendering;
- (CMTime)currentTime;
- (nullable NSDate *)currentDate;
- (void)seekToTime:(CMTime)time completionHandler:(nullable void (^)(BOOL finished))completionHandler;
- (void)seekToTime:(CMTime)time
      toleranceBefore:(CMTime)toleranceBefore
       toleranceAfter:(CMTime)toleranceAfter
    completionHandler:(nullable void (^)(BOOL finished))completionHandler;
- (BOOL)seekToDate:(NSDate *)date completionHandler:(nullable void (^)(BOOL finished))completionHandler;
- (void)cancelPendingSeeks;
- (void)stepByCount:(NSInteger)stepCount;
- (nullable AVPlayerItemAccessLog *)accessLog;
- (nullable AVPlayerItemErrorLog *)errorLog;
@property (nonatomic, readonly) AVMediaSelection *currentMediaSelection;
- (void)selectMediaOption:(nullable AVMediaSelectionOption *)mediaSelectionOption inMediaSelectionGroup:(AVMediaSelectionGroup *)mediaSelectionGroup;
- (void)selectMediaOptionAutomaticallyInMediaSelectionGroup:(AVMediaSelectionGroup *)mediaSelectionGroup;
@property (nonatomic, copy) NSArray<AVMetadataItem *> *externalMetadata;
- (void)addOutput:(AVPlayerItemOutput *)output;
- (void)removeOutput:(AVPlayerItemOutput *)output;
@property (nonatomic, readonly) NSArray<AVPlayerItemOutput *> *outputs;
@end
typedef NS_ENUM(NSInteger, AVPlayerStatus) { AVPlayerStatusUnknown, AVPlayerStatusReadyToPlay, AVPlayerStatusFailed }
    NS_SWIFT_NAME(AVPlayer.Status);
typedef NS_ENUM(NSInteger, AVPlayerTimeControlStatus) {
  AVPlayerTimeControlStatusPaused,
  AVPlayerTimeControlStatusWaitingToPlayAtSpecifiedRate,
  AVPlayerTimeControlStatusPlaying,
} NS_SWIFT_NAME(AVPlayer.TimeControlStatus);
typedef NS_ENUM(NSInteger, AVPlayerActionAtItemEnd) {
  AVPlayerActionAtItemEndAdvance,
  AVPlayerActionAtItemEndPause,
  AVPlayerActionAtItemEndNone,
} NS_SWIFT_NAME(AVPlayer.ActionAtItemEnd);
typedef NS_ENUM(NSInteger, AVPlayerAudiovisualBackgroundPlaybackPolicy) {
  AVPlayerAudiovisualBackgroundPlaybackPolicyAutomatic = 1,
  AVPlayerAudiovisualBackgroundPlaybackPolicyPauses = 2,
  AVPlayerAudiovisualBackgroundPlaybackPolicyContinuesIfPossible = 3,
} API_AVAILABLE(ios(15.0));
typedef NSString *AVPlayerWaitingReason NS_TYPED_ENUM NS_SWIFT_NAME(AVPlayer.WaitingReason);
FOUNDATION_EXPORT AVPlayerWaitingReason const AVPlayerWaitingToMinimizeStallsReason NS_SWIFT_NAME(toMinimizeStalls);
FOUNDATION_EXPORT AVPlayerWaitingReason const AVPlayerWaitingWhileEvaluatingBufferingRateReason NS_SWIFT_NAME(evaluatingBufferingRate);
FOUNDATION_EXPORT AVPlayerWaitingReason const AVPlayerWaitingWithNoItemToPlayReason NS_SWIFT_NAME(noItemToPlay);
FOUNDATION_EXPORT AVPlayerWaitingReason const AVPlayerWaitingForCoordinatedPlaybackReason API_AVAILABLE(ios(15.0));
FOUNDATION_EXPORT AVPlayerWaitingReason const AVPlayerWaitingDuringInterstitialEventReason API_AVAILABLE(ios(15.0));
typedef NSString *AVPlayerRateDidChangeReason NS_TYPED_ENUM NS_SWIFT_NAME(AVPlayer.RateDidChangeReason) API_AVAILABLE(ios(15.0));
FOUNDATION_EXPORT NSNotificationName const AVPlayerRateDidChangeNotification API_AVAILABLE(ios(15.0)) NS_SWIFT_NAME(AVPlayer.rateDidChangeNotification);
FOUNDATION_EXPORT NSString *const AVPlayerRateDidChangeReasonKey API_AVAILABLE(ios(15.0)) NS_SWIFT_NAME(AVPlayer.rateDidChangeReasonKey);
FOUNDATION_EXPORT NSString *const AVPlayerRateDidChangeOriginatingParticipantKey API_AVAILABLE(ios(15.0))
    NS_SWIFT_NAME(AVPlayer.rateDidChangeOriginatingParticipantKey);
FOUNDATION_EXPORT AVPlayerRateDidChangeReason const AVPlayerRateDidChangeReasonSetRateCalled API_AVAILABLE(ios(15.0)),
    AVPlayerRateDidChangeReasonSetRateFailed API_AVAILABLE(ios(15.0)),
    AVPlayerRateDidChangeReasonAudioSessionInterrupted API_AVAILABLE(ios(15.0)),
    AVPlayerRateDidChangeReasonAppBackgrounded API_AVAILABLE(ios(15.0));
@interface AVPlayer : NSObject
+ (instancetype)playerWithURL:(NSURL *)URL;
+ (instancetype)playerWithPlayerItem:(nullable AVPlayerItem *)item;
- (instancetype)initWithURL:(NSURL *)URL;
- (instancetype)initWithPlayerItem:(nullable AVPlayerItem *)item;
@property (nonatomic, readonly) AVPlayerStatus status;
@property (nonatomic, readonly, nullable) NSError *error;
@property (nonatomic) float rate;
@property (nonatomic) float defaultRate API_AVAILABLE(ios(16.0));
@property (nonatomic, readonly) AVPlayerTimeControlStatus timeControlStatus;
@property (nonatomic, readonly, nullable) AVPlayerWaitingReason reasonForWaitingToPlay;
@property (nonatomic) BOOL automaticallyWaitsToMinimizeStalling;
@property (nonatomic, readonly, nullable) AVPlayerItem *currentItem;
@property (nonatomic) AVPlayerActionAtItemEnd actionAtItemEnd;
@property (nonatomic) float volume;
@property (nonatomic, getter=isMuted) BOOL muted;
@property (nonatomic) BOOL appliesMediaSelectionCriteriaAutomatically;
@property (nonatomic) BOOL allowsExternalPlayback;
@property (nonatomic, readonly, getter=isExternalPlaybackActive) BOOL externalPlaybackActive;
@property (nonatomic) BOOL usesExternalPlaybackWhileExternalScreenIsActive;
@property (nonatomic, copy) AVLayerVideoGravity externalPlaybackVideoGravity;
@property (nonatomic) BOOL preventsDisplaySleepDuringVideoPlayback;
@property (nonatomic) AVPlayerAudiovisualBackgroundPlaybackPolicy audiovisualBackgroundPlaybackPolicy API_AVAILABLE(ios(15.0));
@property (class, nonatomic, readonly) BOOL eligibleForHDRPlayback;
@property (class, nonatomic, getter=isObservationEnabled) BOOL observationEnabled API_AVAILABLE(ios(26.0));
- (void)play;
- (void)pause;
- (void)playImmediatelyAtRate:(float)rate;
- (void)setRate:(float)rate time:(CMTime)itemTime atHostTime:(CMTime)hostClockTime;
- (void)prerollAtRate:(float)rate completionHandler:(nullable void (^)(BOOL finished))completionHandler;
- (void)cancelPendingPrerolls;
- (void)replaceCurrentItemWithPlayerItem:(nullable AVPlayerItem *)item;
- (CMTime)currentTime;
- (void)seekToDate:(NSDate *)date;
- (void)seekToDate:(NSDate *)date completionHandler:(void (^)(BOOL finished))completionHandler;
- (void)seekToTime:(CMTime)time;
- (void)seekToTime:(CMTime)time completionHandler:(void (^)(BOOL finished))completionHandler;
- (void)seekToTime:(CMTime)time toleranceBefore:(CMTime)toleranceBefore toleranceAfter:(CMTime)toleranceAfter;
- (void)seekToTime:(CMTime)time
      toleranceBefore:(CMTime)toleranceBefore
       toleranceAfter:(CMTime)toleranceAfter
    completionHandler:(void (^)(BOOL finished))completionHandler;
- (id)addPeriodicTimeObserverForInterval:(CMTime)interval
                                   queue:(nullable dispatch_queue_t)queue
                              usingBlock:(void (^)(CMTime time))block;
- (id)addBoundaryTimeObserverForTimes:(NSArray<NSValue *> *)times
                                queue:(nullable dispatch_queue_t)queue
                           usingBlock:(void (^)(void))block;
- (void)removeTimeObserver:(id)observer;
@end
@interface AVQueuePlayer : AVPlayer
+ (instancetype)queuePlayerWithItems:(NSArray<AVPlayerItem *> *)items;
- (instancetype)initWithItems:(NSArray<AVPlayerItem *> *)items;
- (NSArray<AVPlayerItem *> *)items;
- (void)advanceToNextItem;
- (BOOL)canInsertItem:(AVPlayerItem *)item afterItem:(nullable AVPlayerItem *)afterItem;
- (void)insertItem:(AVPlayerItem *)item afterItem:(nullable AVPlayerItem *)afterItem;
- (void)removeItem:(AVPlayerItem *)item;
- (void)removeAllItems;
@end
typedef NS_ENUM(NSInteger, AVPlayerLooperStatus) {
  AVPlayerLooperStatusUnknown = 0,
  AVPlayerLooperStatusReady = 1,
  AVPlayerLooperStatusFailed = 2,
  AVPlayerLooperStatusCancelled = 3,
} NS_SWIFT_NAME(AVPlayerLooper.Status);
typedef NS_ENUM(NSInteger, AVPlayerLooperItemOrdering) {
  AVPlayerLooperItemOrderingLoopingItemsPrecedeExistingItems = 0,
  AVPlayerLooperItemOrderingLoopingItemsFollowExistingItems = 1,
} NS_SWIFT_NAME(AVPlayerLooper.ItemOrdering);
@interface AVPlayerLooper : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)playerLooperWithPlayer:(AVQueuePlayer *)player templateItem:(AVPlayerItem *)itemToLoop timeRange:(CMTimeRange)loopRange;
+ (instancetype)playerLooperWithPlayer:(AVQueuePlayer *)player templateItem:(AVPlayerItem *)itemToLoop;
- (instancetype)initWithPlayer:(AVQueuePlayer *)player templateItem:(AVPlayerItem *)itemToLoop timeRange:(CMTimeRange)loopRange;
- (instancetype)initWithPlayer:(AVQueuePlayer *)player
                  templateItem:(AVPlayerItem *)itemToLoop
                     timeRange:(CMTimeRange)loopRange
         existingItemsOrdering:(AVPlayerLooperItemOrdering)itemOrdering API_AVAILABLE(ios(16.0)) NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly) AVPlayerLooperStatus status;
@property (nonatomic, readonly, nullable) NSError *error;
- (void)disableLooping;
@property (nonatomic, readonly) NSInteger loopCount;
@property (nonatomic, readonly) NSArray<AVPlayerItem *> *loopingPlayerItems;
@end
@interface AVPlayerLayer : CALayer  // without the plugin "video" it says where a picture would be that there is no decoder
+ (AVPlayerLayer *)playerLayerWithPlayer:(nullable AVPlayer *)player;
@property (nonatomic, nullable) AVPlayer *player;
@property (copy) AVLayerVideoGravity videoGravity;
@property (nonatomic, readonly, getter=isReadyForDisplay) BOOL readyForDisplay;
@property (nonatomic, readonly) CGRect videoRect;
@property (nonatomic, copy, nullable) NSDictionary<NSString *, id> *pixelBufferAttributes;
@end

// ---- Capture: a phone without a camera ----
typedef NS_ENUM(NSInteger, AVAuthorizationStatus) {
  AVAuthorizationStatusNotDetermined = 0,
  AVAuthorizationStatusRestricted = 1,
  AVAuthorizationStatusDenied = 2,
  AVAuthorizationStatusAuthorized = 3,
};
typedef NS_ENUM(NSInteger, AVCaptureDevicePosition) {
  AVCaptureDevicePositionUnspecified = 0,
  AVCaptureDevicePositionBack = 1,
  AVCaptureDevicePositionFront = 2,
} NS_SWIFT_NAME(AVCaptureDevice.Position);
typedef NS_ENUM(NSInteger, AVCaptureFlashMode) { AVCaptureFlashModeOff, AVCaptureFlashModeOn, AVCaptureFlashModeAuto }
    NS_SWIFT_NAME(AVCaptureDevice.FlashMode);
typedef NS_ENUM(NSInteger, AVCaptureTorchMode) { AVCaptureTorchModeOff, AVCaptureTorchModeOn, AVCaptureTorchModeAuto }
    NS_SWIFT_NAME(AVCaptureDevice.TorchMode);
typedef NS_ENUM(NSInteger, AVCaptureFocusMode) {
  AVCaptureFocusModeLocked,
  AVCaptureFocusModeAutoFocus,
  AVCaptureFocusModeContinuousAutoFocus,
} NS_SWIFT_NAME(AVCaptureDevice.FocusMode);
typedef NS_ENUM(NSInteger, AVCaptureVideoOrientation) {
  AVCaptureVideoOrientationPortrait = 1,
  AVCaptureVideoOrientationPortraitUpsideDown = 2,
  AVCaptureVideoOrientationLandscapeRight = 3,
  AVCaptureVideoOrientationLandscapeLeft = 4,
};
typedef NSString *AVCaptureDeviceType NS_TYPED_ENUM NS_SWIFT_NAME(AVCaptureDevice.DeviceType);
FOUNDATION_EXPORT AVCaptureDeviceType const AVCaptureDeviceTypeBuiltInWideAngleCamera,
    AVCaptureDeviceTypeBuiltInTelephotoCamera, AVCaptureDeviceTypeBuiltInUltraWideCamera,
    AVCaptureDeviceTypeBuiltInDualCamera, AVCaptureDeviceTypeBuiltInTrueDepthCamera,
    AVCaptureDeviceTypeBuiltInMicrophone;
typedef NSString *AVCaptureSessionPreset NS_TYPED_ENUM NS_SWIFT_NAME(AVCaptureSession.Preset);
FOUNDATION_EXPORT AVCaptureSessionPreset const AVCaptureSessionPresetPhoto;
FOUNDATION_EXPORT AVCaptureSessionPreset const AVCaptureSessionPresetHigh;
FOUNDATION_EXPORT AVCaptureSessionPreset const AVCaptureSessionPresetMedium;
FOUNDATION_EXPORT AVCaptureSessionPreset const AVCaptureSessionPresetLow;
FOUNDATION_EXPORT AVCaptureSessionPreset const AVCaptureSessionPreset640x480 NS_SWIFT_NAME(vga640x480);
FOUNDATION_EXPORT AVCaptureSessionPreset const AVCaptureSessionPreset1280x720 NS_SWIFT_NAME(hd1280x720);
FOUNDATION_EXPORT AVCaptureSessionPreset const AVCaptureSessionPreset1920x1080 NS_SWIFT_NAME(hd1920x1080);
FOUNDATION_EXPORT AVCaptureSessionPreset const AVCaptureSessionPreset3840x2160 NS_SWIFT_NAME(hd4K3840x2160);
typedef NSString *AVMetadataObjectType NS_TYPED_ENUM NS_SWIFT_NAME(AVMetadataObject.ObjectType);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypeQRCode NS_SWIFT_NAME(qr);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypeEAN13Code NS_SWIFT_NAME(ean13);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypeEAN8Code NS_SWIFT_NAME(ean8);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypeUPCECode NS_SWIFT_NAME(upce);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypeCode39Code NS_SWIFT_NAME(code39);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypeCode93Code NS_SWIFT_NAME(code93);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypeCode128Code NS_SWIFT_NAME(code128);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypePDF417Code NS_SWIFT_NAME(pdf417);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypeAztecCode NS_SWIFT_NAME(aztec);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypeDataMatrixCode NS_SWIFT_NAME(dataMatrix);
FOUNDATION_EXPORT AVMetadataObjectType const AVMetadataObjectTypeFace;
FOUNDATION_EXPORT NSNotificationName const AVCaptureSessionRuntimeErrorNotification,
    AVCaptureSessionDidStartRunningNotification, AVCaptureSessionDidStopRunningNotification,
    AVCaptureSessionWasInterruptedNotification, AVCaptureSessionInterruptionEndedNotification;
FOUNDATION_EXPORT NSString *const AVCaptureSessionErrorKey;
@interface AVCaptureDevice : NSObject
+ (NSArray<AVCaptureDevice *> *)devices;
+ (NSArray<AVCaptureDevice *> *)devicesWithMediaType:(AVMediaType)mediaType;
+ (nullable AVCaptureDevice *)defaultDeviceWithMediaType:(AVMediaType)mediaType NS_SWIFT_NAME(default(for:));
+ (nullable AVCaptureDevice *)defaultDeviceWithDeviceType:(AVCaptureDeviceType)deviceType
                                                mediaType:(nullable AVMediaType)mediaType
                                                 position:(AVCaptureDevicePosition)position NS_SWIFT_NAME(default(_:for:position:));
+ (nullable AVCaptureDevice *)deviceWithUniqueID:(NSString *)deviceUniqueID;
+ (AVAuthorizationStatus)authorizationStatusForMediaType:(AVMediaType)mediaType NS_SWIFT_NAME(authorizationStatus(for:));
+ (void)requestAccessForMediaType:(AVMediaType)mediaType completionHandler:(void (^)(BOOL granted))handler
    NS_SWIFT_NAME(requestAccess(for:completionHandler:));
@property (nonatomic, readonly) NSString *uniqueID;
@property (nonatomic, readonly) NSString *localizedName;
@property (nonatomic, readonly) AVCaptureDevicePosition position;
@property (nonatomic, readonly) BOOL hasFlash;
@property (nonatomic, readonly) BOOL hasTorch;
@property (nonatomic) AVCaptureTorchMode torchMode;
@property (nonatomic) AVCaptureFocusMode focusMode;
- (BOOL)hasMediaType:(AVMediaType)mediaType;
- (BOOL)lockForConfiguration:(NSError *_Nullable *_Nullable)outError;
- (void)unlockForConfiguration;
- (BOOL)isTorchModeSupported:(AVCaptureTorchMode)mode;
- (BOOL)isFocusModeSupported:(AVCaptureFocusMode)mode;
@end
NS_SWIFT_NAME(AVCaptureDevice.DiscoverySession)
@interface AVCaptureDeviceDiscoverySession : NSObject
+ (instancetype)discoverySessionWithDeviceTypes:(NSArray<AVCaptureDeviceType> *)deviceTypes
                                      mediaType:(nullable AVMediaType)mediaType
                                       position:(AVCaptureDevicePosition)position;
@property (nonatomic, readonly) NSArray<AVCaptureDevice *> *devices;
@end
@interface AVCaptureInput : NSObject
@end
@interface AVCaptureDeviceInput : AVCaptureInput
+ (nullable instancetype)deviceInputWithDevice:(AVCaptureDevice *)device error:(NSError *_Nullable *_Nullable)outError;
- (nullable instancetype)initWithDevice:(AVCaptureDevice *)device error:(NSError *_Nullable *_Nullable)outError;
@property (nonatomic, readonly) AVCaptureDevice *device;
@end
@interface AVCaptureConnection : NSObject
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly, getter=isActive) BOOL active;
@property (nonatomic, readonly, getter=isVideoOrientationSupported) BOOL supportsVideoOrientation;
@property (nonatomic) AVCaptureVideoOrientation videoOrientation;
@end
@interface AVCaptureOutput : NSObject
@property (nonatomic, readonly) NSArray<AVCaptureConnection *> *connections;
- (nullable AVCaptureConnection *)connectionWithMediaType:(AVMediaType)mediaType;
@end
@class AVCaptureVideoDataOutput;
@protocol AVCaptureVideoDataOutputSampleBufferDelegate <NSObject>
@optional
- (void)captureOutput:(AVCaptureOutput *)output
    didOutputSampleBuffer:(CMSampleBufferRef)sampleBuffer
           fromConnection:(AVCaptureConnection *)connection NS_SWIFT_NAME(captureOutput(_:didOutput:from:));
@end
@interface AVCaptureVideoDataOutput : AVCaptureOutput
- (void)setSampleBufferDelegate:(nullable id<AVCaptureVideoDataOutputSampleBufferDelegate>)delegate
                          queue:(nullable dispatch_queue_t)queue;
@property (nonatomic, readonly, nullable) id<AVCaptureVideoDataOutputSampleBufferDelegate> sampleBufferDelegate;
@property (nonatomic, copy, null_resettable) NSDictionary<NSString *, id> *videoSettings;
@property (nonatomic) BOOL alwaysDiscardsLateVideoFrames;
@end
@interface AVMetadataObject : NSObject
@property (readonly) CMTime time;
@property (readonly) CGRect bounds;
@property (readonly) AVMetadataObjectType type;
@end
@interface AVMetadataMachineReadableCodeObject : AVMetadataObject
@property (readonly, nullable) NSString *stringValue;
@end
@class AVCaptureMetadataOutput;
@protocol AVCaptureMetadataOutputObjectsDelegate <NSObject>
@optional
- (void)captureOutput:(AVCaptureMetadataOutput *)output
    didOutputMetadataObjects:(NSArray<__kindof AVMetadataObject *> *)metadataObjects
              fromConnection:(AVCaptureConnection *)connection NS_SWIFT_NAME(metadataOutput(_:didOutput:from:));
@end
@interface AVCaptureMetadataOutput : AVCaptureOutput
- (void)setMetadataObjectsDelegate:(nullable id<AVCaptureMetadataOutputObjectsDelegate>)delegate
                             queue:(nullable dispatch_queue_t)queue;
@property (nonatomic, readonly) NSArray<AVMetadataObjectType> *availableMetadataObjectTypes;
@property (nonatomic, copy, null_resettable) NSArray<AVMetadataObjectType> *metadataObjectTypes;
@property (nonatomic) CGRect rectOfInterest;
@end
@interface AVCapturePhoto : NSObject
- (nullable NSData *)fileDataRepresentation;
@end
@interface AVCapturePhotoSettings : NSObject <NSCopying>
+ (instancetype)photoSettings;
@property (nonatomic, readonly) int64_t uniqueID;
@property (nonatomic) AVCaptureFlashMode flashMode;
@end
@class AVCapturePhotoOutput, AVCaptureDevice;
@protocol AVCapturePhotoCaptureDelegate <NSObject>
@optional
- (void)captureOutput:(AVCapturePhotoOutput *)output
    didFinishProcessingPhoto:(AVCapturePhoto *)photo
                       error:(nullable NSError *)error NS_SWIFT_NAME(photoOutput(_:didFinishProcessingPhoto:error:));
@end
@interface AVCapturePhotoOutput : AVCaptureOutput  // capturing raises, as without an active video connection
- (void)capturePhotoWithSettings:(AVCapturePhotoSettings *)settings
                        delegate:(id<AVCapturePhotoCaptureDelegate>)delegate;
@property (nonatomic, readonly) NSArray<NSNumber *> *supportedFlashModes NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) NSArray<NSNumber *> *availablePhotoPixelFormatTypes NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) NSArray<NSNumber *> *availableRawPhotoPixelFormatTypes NS_REFINED_FOR_SWIFT;
@end
@interface AVCaptureSession : NSObject
- (BOOL)canSetSessionPreset:(AVCaptureSessionPreset)preset;
@property (nonatomic, copy) AVCaptureSessionPreset sessionPreset;
@property (nonatomic, readonly) NSArray<__kindof AVCaptureInput *> *inputs;
@property (nonatomic, readonly) NSArray<__kindof AVCaptureOutput *> *outputs;
- (BOOL)canAddInput:(AVCaptureInput *)input;
- (void)addInput:(AVCaptureInput *)input;
- (void)removeInput:(AVCaptureInput *)input;
- (BOOL)canAddOutput:(AVCaptureOutput *)output;
- (void)addOutput:(AVCaptureOutput *)output;
- (void)removeOutput:(AVCaptureOutput *)output;
- (void)beginConfiguration;
- (void)commitConfiguration;
@property (nonatomic, readonly, getter=isRunning) BOOL running;
@property (nonatomic, readonly, getter=isInterrupted) BOOL interrupted;
- (void)startRunning;
- (void)stopRunning;
@end
@interface AVCaptureVideoPreviewLayer : CALayer
+ (instancetype)layerWithSession:(AVCaptureSession *)session;
- (instancetype)initWithSession:(AVCaptureSession *)session;
@property (nonatomic, nullable) AVCaptureSession *session;
@property (copy) AVLayerVideoGravity videoGravity;
@property (nonatomic, readonly, nullable) AVCaptureConnection *connection;
@end
NS_ASSUME_NONNULL_END
#import <AVFoundation/AVConstants.h>
#import <AVFoundation/AVAssetDownloadTask.h>
#import <AVFoundation/AVContentKeySession.h>
#import <AVFoundation/AVSampleBuffer.h>
#import <AVFoundation/AVComposition.h>
#import <AVFoundation/AVVideoComposition.h>
#import <AVFoundation/AVMetadataGroup.h>
#import <AVFoundation/AVAssetWriter.h>
#import <AVFoundation/AVPlayerItemMore.h>
#import <AVFoundation/AVPlaybackMore.h>
#import <AVFoundation/AVCaptureMore.h>
#import <AVFoundation/AVMovie.h>
#import <AVFoundation/AVCaption.h>
#import <AVFoundation/AVMetrics.h>
#endif
