// Pieces of films and sounds one after the other, and beside each other: an asset that is played, read and exported as any other.
#ifndef APX_AVCOMPOSITION_H
#define APX_AVCOMPOSITION_H
#import <AVFoundation/AVFoundation.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT AVTrackAssociationType const AVTrackAssociationTypeAudioFallback, AVTrackAssociationTypeChapterList, AVTrackAssociationTypeForcedSubtitlesOnly,
    AVTrackAssociationTypeSelectionFollower, AVTrackAssociationTypeTimecode, AVTrackAssociationTypeMetadataReferent;
@interface AVAssetTrackSegment : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) CMTimeMapping timeMapping;
@property (nonatomic, readonly, getter=isEmpty) BOOL empty;
@end
@interface AVCompositionTrackSegment : AVAssetTrackSegment
+ (instancetype)compositionTrackSegmentWithURL:(NSURL *)URL trackID:(CMPersistentTrackID)trackID sourceTimeRange:(CMTimeRange)sourceTimeRange targetTimeRange:(CMTimeRange)targetTimeRange;
- (instancetype)initWithURL:(NSURL *)URL trackID:(CMPersistentTrackID)trackID sourceTimeRange:(CMTimeRange)sourceTimeRange targetTimeRange:(CMTimeRange)targetTimeRange;
+ (instancetype)compositionTrackSegmentWithTimeRange:(CMTimeRange)timeRange;
- (instancetype)initWithTimeRange:(CMTimeRange)timeRange;
@property (nonatomic, readonly, nullable) NSURL *sourceURL;
@property (nonatomic, readonly) CMPersistentTrackID sourceTrackID;
@end
@interface AVCompositionTrackFormatDescriptionReplacement : NSObject
@property (nonatomic, readonly) CMFormatDescriptionRef originalFormatDescription;
@property (nonatomic, readonly) CMFormatDescriptionRef replacementFormatDescription;
@end
@interface AVCompositionTrack : AVAssetTrack
@property (nonatomic, copy, readonly) NSArray<AVCompositionTrackSegment *> *segments;
- (nullable AVCompositionTrackSegment *)segmentForTrackTime:(CMTime)trackTime;
@property (readonly) NSArray<AVCompositionTrackFormatDescriptionReplacement *> *formatDescriptionReplacements;
@end
@interface AVMutableCompositionTrack : AVCompositionTrack
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic) CMTimeScale naturalTimeScale;
@property (nonatomic, copy, nullable) NSString *languageCode;
@property (nonatomic, copy, nullable) NSString *extendedLanguageTag;
@property (nonatomic) CGAffineTransform preferredTransform;
@property (nonatomic) float preferredVolume;
@property (nonatomic, copy, null_resettable) NSArray<AVCompositionTrackSegment *> *segments;
- (BOOL)insertTimeRange:(CMTimeRange)timeRange ofTrack:(AVAssetTrack *)track atTime:(CMTime)startTime error:(NSError *_Nullable *_Nullable)outError;
- (BOOL)insertTimeRanges:(NSArray<NSValue *> *)timeRanges ofTracks:(NSArray<AVAssetTrack *> *)tracks atTime:(CMTime)startTime error:(NSError *_Nullable *_Nullable)outError;
- (void)insertEmptyTimeRange:(CMTimeRange)timeRange;
- (void)removeTimeRange:(CMTimeRange)timeRange;
- (void)scaleTimeRange:(CMTimeRange)timeRange toDuration:(CMTime)duration;
- (BOOL)validateTrackSegments:(NSArray<AVCompositionTrackSegment *> *)trackSegments error:(NSError *_Nullable *_Nullable)outError NS_SWIFT_NAME(validateSegments(_:));
- (void)addTrackAssociationToTrack:(AVCompositionTrack *)compositionTrack type:(AVTrackAssociationType)trackAssociationType;
- (void)removeTrackAssociationToTrack:(AVCompositionTrack *)compositionTrack type:(AVTrackAssociationType)trackAssociationType;
- (void)replaceFormatDescription:(CMFormatDescriptionRef)originalFormatDescription withFormatDescription:(nullable CMFormatDescriptionRef)replacementFormatDescription;
@end
@interface AVComposition : AVAsset <NSMutableCopying>
@property (nonatomic, readonly) NSArray<AVCompositionTrack *> *tracks;
@property (nonatomic, readonly) CGSize naturalSize;
@property (nonatomic, copy, readonly) NSDictionary<NSString *, id> *URLAssetInitializationOptions;
- (nullable AVCompositionTrack *)trackWithTrackID:(CMPersistentTrackID)trackID;
- (NSArray<AVCompositionTrack *> *)tracksWithMediaType:(AVMediaType)mediaType;
- (NSArray<AVCompositionTrack *> *)tracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
- (void)loadTrackWithTrackID:(CMPersistentTrackID)trackID completionHandler:(void (^)(AVCompositionTrack *_Nullable_result, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaType:(AVMediaType)mediaType completionHandler:(void (^)(NSArray<AVCompositionTrack *> *_Nullable, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic
                        completionHandler:(void (^)(NSArray<AVCompositionTrack *> *_Nullable, NSError *_Nullable))completionHandler;
@end
@interface AVMutableComposition : AVComposition
+ (instancetype)composition;
+ (instancetype)compositionWithURLAssetInitializationOptions:(nullable NSDictionary<NSString *, id> *)URLAssetInitializationOptions;
@property (nonatomic, readonly) NSArray<AVMutableCompositionTrack *> *tracks;
@property (nonatomic) CGSize naturalSize;
- (nullable AVMutableCompositionTrack *)trackWithTrackID:(CMPersistentTrackID)trackID;
- (NSArray<AVMutableCompositionTrack *> *)tracksWithMediaType:(AVMediaType)mediaType;
- (NSArray<AVMutableCompositionTrack *> *)tracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
- (void)loadTrackWithTrackID:(CMPersistentTrackID)trackID completionHandler:(void (^)(AVMutableCompositionTrack *_Nullable_result, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaType:(AVMediaType)mediaType completionHandler:(void (^)(NSArray<AVMutableCompositionTrack *> *_Nullable, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic
                        completionHandler:(void (^)(NSArray<AVMutableCompositionTrack *> *_Nullable, NSError *_Nullable))completionHandler;
- (BOOL)insertTimeRange:(CMTimeRange)timeRange ofAsset:(AVAsset *)asset atTime:(CMTime)startTime error:(NSError *_Nullable *_Nullable)outError;
- (void)insertTimeRange:(CMTimeRange)timeRange ofAsset:(AVAsset *)asset atTime:(CMTime)startTime completionHandler:(void (^)(NSError *_Nullable error))completionHandler;
- (void)insertEmptyTimeRange:(CMTimeRange)timeRange;
- (void)removeTimeRange:(CMTimeRange)timeRange;
- (void)scaleTimeRange:(CMTimeRange)timeRange toDuration:(CMTime)duration;
- (nullable AVMutableCompositionTrack *)addMutableTrackWithMediaType:(AVMediaType)mediaType preferredTrackID:(CMPersistentTrackID)preferredTrackID;
- (void)removeTrack:(AVCompositionTrack *)track;
- (nullable AVMutableCompositionTrack *)mutableTrackCompatibleWithTrack:(AVAssetTrack *)track NS_SWIFT_NAME(mutableTrack(compatibleWith:));
@end
NS_ASSUME_NONNULL_END
#endif
