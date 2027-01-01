// Films as files: their headers, which say where the samples lie, can be read, edited and written without the samples; and films that grow by fragments.
#ifndef APX_AVMOVIE_H
#define APX_AVMOVIE_H
#import <AVFoundation/AVFoundation.h>
NS_ASSUME_NONNULL_BEGIN
@class AVMovieTrack, AVMutableMovieTrack, AVMediaDataStorage;
// UNDOCUMENTED: the numbers of both.
typedef NS_OPTIONS(NSUInteger, AVMovieWritingOptions) {
  AVMovieWritingAddMovieHeaderToDestination = 1 << 0,
  AVMovieWritingTruncateDestinationToMovieHeaderOnly = 1 << 1,
};
typedef NS_OPTIONS(NSUInteger, AVAssetReferenceRestrictions) {
  AVAssetReferenceRestrictionForbidNone = 0,
  AVAssetReferenceRestrictionForbidRemoteReferenceToLocal = 1 << 0,
  AVAssetReferenceRestrictionForbidLocalReferenceToRemote = 1 << 1,
  AVAssetReferenceRestrictionForbidCrossSiteReference = 1 << 2,
  AVAssetReferenceRestrictionForbidLocalReferenceToLocal = 1 << 3,
  AVAssetReferenceRestrictionForbidAll = 15,
  AVAssetReferenceRestrictionDefaultPolicy = AVAssetReferenceRestrictionForbidLocalReferenceToRemote,
};
FOUNDATION_EXPORT NSString *const AVMovieReferenceRestrictionsKey;

@interface AVMediaDataStorage : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithURL:(NSURL *)URL options:(nullable NSDictionary<NSString *, id> *)options;
- (nullable NSURL *)URL;
@end

@interface AVMovie : AVAsset <NSMutableCopying>
+ (NSArray<AVFileType> *)movieTypes;
+ (instancetype)movieWithURL:(NSURL *)URL options:(nullable NSDictionary<NSString *, id> *)options;
+ (instancetype)movieWithData:(NSData *)data options:(nullable NSDictionary<NSString *, id> *)options;
- (instancetype)initWithURL:(NSURL *)URL options:(nullable NSDictionary<NSString *, id> *)options;
- (instancetype)initWithData:(NSData *)data options:(nullable NSDictionary<NSString *, id> *)options;
@property (nonatomic, readonly, nullable) NSURL *URL;
@property (nonatomic, readonly, nullable) NSData *data;
@property (nonatomic, readonly, nullable) AVMediaDataStorage *defaultMediaDataStorage;
@property (nonatomic, readonly) BOOL canContainMovieFragments;
@property (nonatomic, readonly) BOOL containsMovieFragments;
- (nullable NSData *)movieHeaderWithFileType:(AVFileType)fileType error:(NSError *_Nullable *_Nullable)outError NS_SWIFT_NAME(makeMovieHeader(fileType:));
- (BOOL)writeMovieHeaderToURL:(NSURL *)URL fileType:(AVFileType)fileType options:(AVMovieWritingOptions)options error:(NSError *_Nullable *_Nullable)outError NS_SWIFT_NAME(writeHeader(to:fileType:options:));
- (BOOL)isCompatibleWithFileType:(AVFileType)fileType NS_SWIFT_NAME(is(compatibleWithFileType:));
@property (nonatomic, readonly) NSArray<AVMovieTrack *> *tracks;
- (nullable AVMovieTrack *)trackWithTrackID:(CMPersistentTrackID)trackID;
- (NSArray<AVMovieTrack *> *)tracksWithMediaType:(AVMediaType)mediaType;
- (NSArray<AVMovieTrack *> *)tracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
- (void)loadTrackWithTrackID:(CMPersistentTrackID)trackID completionHandler:(void (^)(AVMovieTrack *_Nullable_result, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaType:(AVMediaType)mediaType completionHandler:(void (^)(NSArray<AVMovieTrack *> *_Nullable, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic
                        completionHandler:(void (^)(NSArray<AVMovieTrack *> *_Nullable, NSError *_Nullable))completionHandler;
@end

@interface AVMutableMovie : AVMovie
+ (nullable instancetype)movieWithURL:(NSURL *)URL options:(nullable NSDictionary<NSString *, id> *)options error:(NSError *_Nullable *_Nullable)outError;
+ (nullable instancetype)movieWithData:(NSData *)data options:(nullable NSDictionary<NSString *, id> *)options error:(NSError *_Nullable *_Nullable)outError;
+ (nullable instancetype)movieWithSettingsFromMovie:(nullable AVMovie *)movie options:(nullable NSDictionary<NSString *, id> *)options error:(NSError *_Nullable *_Nullable)outError;
- (nullable instancetype)initWithURL:(NSURL *)URL options:(nullable NSDictionary<NSString *, id> *)options error:(NSError *_Nullable *_Nullable)outError;
- (nullable instancetype)initWithData:(NSData *)data options:(nullable NSDictionary<NSString *, id> *)options error:(NSError *_Nullable *_Nullable)outError;
- (nullable instancetype)initWithSettingsFromMovie:(nullable AVMovie *)movie options:(nullable NSDictionary<NSString *, id> *)options error:(NSError *_Nullable *_Nullable)outError;
@property (nonatomic) float preferredRate;
@property (nonatomic) float preferredVolume;
@property (nonatomic) CGAffineTransform preferredTransform;
@property (nonatomic) CMTimeScale timescale;
@property (nonatomic, copy) NSArray<AVMetadataItem *> *metadata;
@property (nonatomic, getter=isModified) BOOL modified;
@property (nonatomic, copy, nullable) AVMediaDataStorage *defaultMediaDataStorage;
@property (nonatomic) CMTime interleavingPeriod;
- (BOOL)insertTimeRange:(CMTimeRange)timeRange ofAsset:(AVAsset *)asset atTime:(CMTime)startTime copySampleData:(BOOL)copySampleData error:(NSError *_Nullable *_Nullable)outError;
- (void)insertEmptyTimeRange:(CMTimeRange)timeRange;
- (void)removeTimeRange:(CMTimeRange)timeRange;
- (void)scaleTimeRange:(CMTimeRange)timeRange toDuration:(CMTime)duration;
- (nullable AVMutableMovieTrack *)mutableTrackCompatibleWithTrack:(AVAssetTrack *)track NS_SWIFT_NAME(mutableTrack(compatibleWith:));
- (nullable AVMutableMovieTrack *)addMutableTrackWithMediaType:(AVMediaType)mediaType copySettingsFromTrack:(nullable AVAssetTrack *)track options:(nullable NSDictionary<NSString *, id> *)options NS_SWIFT_NAME(addMutableTrack(withMediaType:copySettingsFrom:options:));
- (NSArray<AVMutableMovieTrack *> *)addMutableTracksCopyingSettingsFromTracks:(NSArray<AVAssetTrack *> *)existingTracks options:(nullable NSDictionary<NSString *, id> *)options NS_SWIFT_NAME(addMutableTracksCopyingSettings(from:options:));
- (void)removeTrack:(AVMovieTrack *)track;
@property (nonatomic, readonly) NSArray<AVMutableMovieTrack *> *tracks;
- (nullable AVMutableMovieTrack *)trackWithTrackID:(CMPersistentTrackID)trackID;
- (NSArray<AVMutableMovieTrack *> *)tracksWithMediaType:(AVMediaType)mediaType;
- (NSArray<AVMutableMovieTrack *> *)tracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
- (void)loadTrackWithTrackID:(CMPersistentTrackID)trackID completionHandler:(void (^)(AVMutableMovieTrack *_Nullable_result, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaType:(AVMediaType)mediaType completionHandler:(void (^)(NSArray<AVMutableMovieTrack *> *_Nullable, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic
                        completionHandler:(void (^)(NSArray<AVMutableMovieTrack *> *_Nullable, NSError *_Nullable))completionHandler;
@end

@interface AVMovieTrack : AVAssetTrack
@property (nonatomic, readonly) CMTimeRange mediaPresentationTimeRange;
@property (nonatomic, readonly) CMTimeRange mediaDecodeTimeRange;
@property (nonatomic, readonly) NSInteger alternateGroupID;
@property (nonatomic, copy, readonly, nullable) AVMediaDataStorage *mediaDataStorage;
@end
@interface AVMutableMovieTrack : AVMovieTrack
@property (nonatomic, copy, nullable) AVMediaDataStorage *mediaDataStorage;
@property (nonatomic, copy, nullable) NSURL *sampleReferenceBaseURL;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic) NSInteger alternateGroupID;
@property (nonatomic, getter=isModified) BOOL modified;
@property (nonatomic, readonly) BOOL hasProtectedContent;
@property (nonatomic) CMTimeScale timescale;
@property (nonatomic, copy, nullable) NSString *languageCode;
@property (nonatomic, copy, nullable) NSString *extendedLanguageTag;
@property (nonatomic) CGSize naturalSize;
@property (nonatomic) CGAffineTransform preferredTransform;
@property (nonatomic) NSInteger layer;
@property (nonatomic) CGSize cleanApertureDimensions;
@property (nonatomic) CGSize productionApertureDimensions;
@property (nonatomic) CGSize encodedPixelsDimensions;
@property (nonatomic) float preferredVolume;
@property (nonatomic) NSInteger preferredMediaChunkSize;
@property (nonatomic) CMTime preferredMediaChunkDuration;
@property (nonatomic) NSInteger preferredMediaChunkAlignment;
@property (nonatomic, copy) NSArray<AVMetadataItem *> *metadata;
- (BOOL)insertTimeRange:(CMTimeRange)timeRange ofTrack:(AVAssetTrack *)track atTime:(CMTime)startTime copySampleData:(BOOL)copySampleData error:(NSError *_Nullable *_Nullable)outError;
- (void)insertEmptyTimeRange:(CMTimeRange)timeRange;
- (void)removeTimeRange:(CMTimeRange)timeRange;
- (void)scaleTimeRange:(CMTimeRange)timeRange toDuration:(CMTime)duration;
- (BOOL)appendSampleBuffer:(CMSampleBufferRef)sampleBuffer decodeTime:(nullable CMTime *)outDecodeTime presentationTime:(nullable CMTime *)outPresentationTime error:(NSError *_Nullable *_Nullable)outError;
- (BOOL)insertMediaTimeRange:(CMTimeRange)mediaTimeRange intoTimeRange:(CMTimeRange)trackTimeRange;
- (void)replaceFormatDescription:(CMFormatDescriptionRef)formatDescription withFormatDescription:(CMFormatDescriptionRef)newFormatDescription;
- (void)addTrackAssociationToTrack:(AVMovieTrack *)movieTrack type:(AVTrackAssociationType)trackAssociationType;
- (void)removeTrackAssociationToTrack:(AVMovieTrack *)movieTrack type:(AVTrackAssociationType)trackAssociationType;
@end

// ---- Files that grow ----
@protocol AVFragmentMinding
@property (nonatomic, readonly, getter=isAssociatedWithFragmentMinder) BOOL associatedWithFragmentMinder;
@end
@interface AVFragmentedAssetTrack : AVAssetTrack
@end
@interface AVFragmentedAsset : AVURLAsset <AVFragmentMinding>
+ (instancetype)fragmentedAssetWithURL:(NSURL *)URL options:(nullable NSDictionary<NSString *, id> *)options;
@property (nonatomic, readonly) NSArray<AVFragmentedAssetTrack *> *tracks;
- (nullable AVFragmentedAssetTrack *)trackWithTrackID:(CMPersistentTrackID)trackID;
- (NSArray<AVFragmentedAssetTrack *> *)tracksWithMediaType:(AVMediaType)mediaType;
- (NSArray<AVFragmentedAssetTrack *> *)tracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
- (void)loadTrackWithTrackID:(CMPersistentTrackID)trackID completionHandler:(void (^)(AVFragmentedAssetTrack *_Nullable_result, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaType:(AVMediaType)mediaType completionHandler:(void (^)(NSArray<AVFragmentedAssetTrack *> *_Nullable, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic
                        completionHandler:(void (^)(NSArray<AVFragmentedAssetTrack *> *_Nullable, NSError *_Nullable))completionHandler;
@end
@interface AVFragmentedMovieTrack : AVMovieTrack
@end
@interface AVFragmentedMovie : AVMovie <AVFragmentMinding>
@property (nonatomic, readonly) NSArray<AVFragmentedMovieTrack *> *tracks;
- (nullable AVFragmentedMovieTrack *)trackWithTrackID:(CMPersistentTrackID)trackID;
- (NSArray<AVFragmentedMovieTrack *> *)tracksWithMediaType:(AVMediaType)mediaType;
- (NSArray<AVFragmentedMovieTrack *> *)tracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic;
- (void)loadTrackWithTrackID:(CMPersistentTrackID)trackID completionHandler:(void (^)(AVFragmentedMovieTrack *_Nullable_result, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaType:(AVMediaType)mediaType completionHandler:(void (^)(NSArray<AVFragmentedMovieTrack *> *_Nullable, NSError *_Nullable))completionHandler;
- (void)loadTracksWithMediaCharacteristic:(AVMediaCharacteristic)mediaCharacteristic
                        completionHandler:(void (^)(NSArray<AVFragmentedMovieTrack *> *_Nullable, NSError *_Nullable))completionHandler;
@end
// Looks into the files of its assets again every now and then, and tells what has changed on the main thread (AVAssetDurationDidChangeNotification, ...).
@interface AVFragmentedAssetMinder : NSObject
+ (instancetype)fragmentedAssetMinderWithAsset:(AVAsset<AVFragmentMinding> *)asset mindingInterval:(NSTimeInterval)mindingInterval;
- (instancetype)initWithAsset:(AVAsset<AVFragmentMinding> *)asset mindingInterval:(NSTimeInterval)mindingInterval;
@property (nonatomic) NSTimeInterval mindingInterval;
@property (nonatomic, readonly) NSArray<AVAsset<AVFragmentMinding> *> *assets;
- (void)addFragmentedAsset:(AVAsset<AVFragmentMinding> *)asset;
- (void)removeFragmentedAsset:(AVAsset<AVFragmentMinding> *)asset;
@end
@interface AVFragmentedMovieMinder : AVFragmentedAssetMinder
+ (instancetype)fragmentedMovieMinderWithMovie:(AVFragmentedMovie *)movie mindingInterval:(NSTimeInterval)mindingInterval;
- (instancetype)initWithMovie:(AVFragmentedMovie *)movie mindingInterval:(NSTimeInterval)mindingInterval;
@property (nonatomic, readonly) NSArray<AVFragmentedMovie *> *movies;
- (void)addFragmentedMovie:(AVFragmentedMovie *)movie NS_SWIFT_NAME(add(_:));
- (void)removeFragmentedMovie:(AVFragmentedMovie *)movie NS_SWIFT_NAME(remove(_:));
@end
NS_ASSUME_NONNULL_END
#endif
