// Films and sounds that are written, and assets that are exported to a file.
#ifndef APX_AVASSETWRITER_H
#define APX_AVASSETWRITER_H
#import <AVFoundation/AVFoundation.h>
@class UTType;
NS_ASSUME_NONNULL_BEGIN
@class AVAssetWriterInput, AVAssetWriterInputGroup, AVMetadataItemFilter, AVAssetSegmentReport, AVTimedMetadataGroup;
@protocol AVAssetWriterDelegate;
typedef NS_ENUM(NSInteger, AVAssetWriterStatus) { AVAssetWriterStatusUnknown, AVAssetWriterStatusWriting, AVAssetWriterStatusCompleted, AVAssetWriterStatusFailed, AVAssetWriterStatusCancelled } NS_SWIFT_NAME(AVAssetWriter.Status);
typedef NSString *AVFileTypeProfile NS_TYPED_ENUM;
FOUNDATION_EXPORT AVFileTypeProfile const AVFileTypeProfileMPEG4AppleHLS, AVFileTypeProfileMPEG4CMAFCompliant;
@interface AVAssetWriter : NSObject
+ (nullable instancetype)assetWriterWithURL:(NSURL *)outputURL fileType:(AVFileType)outputFileType error:(NSError *_Nullable *_Nullable)outError;
- (nullable instancetype)initWithURL:(NSURL *)outputURL fileType:(AVFileType)outputFileType error:(NSError *_Nullable *_Nullable)outError NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithContentType:(UTType *)outputContentType NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, copy, readonly) NSURL *outputURL;
@property (nonatomic, copy, readonly) AVFileType outputFileType;
@property (nonatomic, readonly) NSArray<AVMediaType> *availableMediaTypes;
@property (readonly) AVAssetWriterStatus status;
@property (readonly, nullable) NSError *error;
@property (nonatomic, copy) NSArray<AVMetadataItem *> *metadata;
@property (nonatomic) BOOL shouldOptimizeForNetworkUse;
@property (nonatomic, copy, nullable) NSURL *directoryForTemporaryFiles;
@property (nonatomic, readonly) NSArray<AVAssetWriterInput *> *inputs;
- (BOOL)canApplyOutputSettings:(nullable NSDictionary<NSString *, id> *)outputSettings forMediaType:(AVMediaType)mediaType;
- (BOOL)canAddInput:(AVAssetWriterInput *)input;
- (void)addInput:(AVAssetWriterInput *)input;
- (BOOL)startWriting;
- (void)startSessionAtSourceTime:(CMTime)startTime;
- (void)endSessionAtSourceTime:(CMTime)endTime;
- (void)cancelWriting;
- (BOOL)finishWriting;
- (void)finishWritingWithCompletionHandler:(void (^NS_SWIFT_SENDABLE)(void))handler;
@property (nonatomic) CMTime movieFragmentInterval, initialMovieFragmentInterval;
@property (nonatomic) NSInteger initialMovieFragmentSequenceNumber;
@property (nonatomic) BOOL producesCombinableFragments;
@property (nonatomic) CMTime overallDurationHint;
@property (nonatomic) CMTimeScale movieTimeScale;
@property (nonatomic, readonly) NSArray<AVAssetWriterInputGroup *> *inputGroups;
- (BOOL)canAddInputGroup:(AVAssetWriterInputGroup *)inputGroup;
- (void)addInputGroup:(AVAssetWriterInputGroup *)inputGroup;
@property (nonatomic) CMTime preferredOutputSegmentInterval, initialSegmentStartTime;
@property (nonatomic, copy, nullable) AVFileTypeProfile outputFileTypeProfile;
@property (weak, nullable) id<AVAssetWriterDelegate> delegate;
- (void)flushSegment;
@end
typedef NS_ENUM(NSInteger, AVAssetSegmentType) { AVAssetSegmentTypeInitialization = 1, AVAssetSegmentTypeSeparable = 2 };
@interface AVAssetSegmentReportSampleInformation : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) CMTime presentationTimeStamp;
@property (nonatomic, readonly) NSInteger offset, length;
@property (nonatomic, readonly) BOOL isSyncSample;
@end
@interface AVAssetSegmentTrackReport : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) CMPersistentTrackID trackID;
@property (nonatomic, readonly) AVMediaType mediaType;
@property (nonatomic, readonly) CMTime earliestPresentationTimeStamp, duration;
@property (nonatomic, readonly, nullable) AVAssetSegmentReportSampleInformation *firstVideoSampleInformation;
@end
@interface AVAssetSegmentReport : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) AVAssetSegmentType segmentType;
@property (nonatomic, readonly) NSArray<AVAssetSegmentTrackReport *> *trackReports;
@end
@protocol AVAssetWriterDelegate <NSObject>
@optional
- (void)assetWriter:(AVAssetWriter *)writer didOutputSegmentData:(NSData *)segmentData segmentType:(AVAssetSegmentType)segmentType segmentReport:(nullable AVAssetSegmentReport *)segmentReport;
- (void)assetWriter:(AVAssetWriter *)writer didOutputSegmentData:(NSData *)segmentData segmentType:(AVAssetSegmentType)segmentType;
@end

typedef NSString *AVAssetWriterInputMediaDataLocation NS_TYPED_ENUM NS_SWIFT_NAME(AVAssetWriterInput.MediaDataLocation);
FOUNDATION_EXPORT AVAssetWriterInputMediaDataLocation const AVAssetWriterInputMediaDataLocationInterleavedWithMainMediaData,
    AVAssetWriterInputMediaDataLocationBeforeMainMediaDataNotInterleaved, AVAssetWriterInputMediaDataLocationSparselyInterleavedWithMainMediaData;
@interface AVAssetWriterInputPassDescription : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) NSArray<NSValue *> *sourceTimeRanges;
@end
@interface AVAssetWriterInput : NSObject
+ (instancetype)assetWriterInputWithMediaType:(AVMediaType)mediaType outputSettings:(nullable NSDictionary<NSString *, id> *)outputSettings;
+ (instancetype)assetWriterInputWithMediaType:(AVMediaType)mediaType outputSettings:(nullable NSDictionary<NSString *, id> *)outputSettings sourceFormatHint:(nullable CMFormatDescriptionRef)sourceFormatHint;
- (instancetype)initWithMediaType:(AVMediaType)mediaType outputSettings:(nullable NSDictionary<NSString *, id> *)outputSettings;
- (instancetype)initWithMediaType:(AVMediaType)mediaType outputSettings:(nullable NSDictionary<NSString *, id> *)outputSettings sourceFormatHint:(nullable CMFormatDescriptionRef)sourceFormatHint NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) AVMediaType mediaType;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, id> *outputSettings;
@property (nonatomic, readonly, nullable) CMFormatDescriptionRef sourceFormatHint;
@property (nonatomic, copy) NSArray<AVMetadataItem *> *metadata;
@property (nonatomic, readonly, getter=isReadyForMoreMediaData) BOOL readyForMoreMediaData;
@property (nonatomic) BOOL expectsMediaDataInRealTime;
- (void)requestMediaDataWhenReadyOnQueue:(dispatch_queue_t)queue usingBlock:(void (^NS_SWIFT_SENDABLE)(void))block;
- (BOOL)appendSampleBuffer:(CMSampleBufferRef)sampleBuffer;
- (void)markAsFinished;
@property (nonatomic, copy, nullable) NSString *languageCode;
@property (nonatomic, copy, nullable) NSString *extendedLanguageTag;
@property (nonatomic) CGSize naturalSize;
@property (nonatomic) CGAffineTransform transform;
@property (nonatomic) float preferredVolume;
@property (nonatomic) BOOL marksOutputTrackAsEnabled;
@property (nonatomic) CMTimeScale mediaTimeScale;
@property (nonatomic) CMTime preferredMediaChunkDuration;
@property (nonatomic) NSInteger preferredMediaChunkAlignment;
@property (nonatomic, copy, nullable) NSURL *sampleReferenceBaseURL;
@property (nonatomic, copy) AVAssetWriterInputMediaDataLocation mediaDataLocation;
- (BOOL)canAddTrackAssociationWithTrackOfInput:(AVAssetWriterInput *)input type:(NSString *)trackAssociationType;
- (void)addTrackAssociationWithTrackOfInput:(AVAssetWriterInput *)input type:(NSString *)trackAssociationType;
@property (nonatomic) BOOL performsMultiPassEncodingIfSupported;
@property (nonatomic, readonly) BOOL canPerformMultiplePasses;
@property (readonly, nullable) AVAssetWriterInputPassDescription *currentPassDescription;
- (void)respondToEachPassDescriptionOnQueue:(dispatch_queue_t)queue usingBlock:(dispatch_block_t)block;
- (void)markCurrentPassAsFinished;
@end
@interface AVAssetWriterInputGroup : AVMediaSelectionGroup
+ (instancetype)assetWriterInputGroupWithInputs:(NSArray<AVAssetWriterInput *> *)inputs defaultInput:(nullable AVAssetWriterInput *)defaultInput;
- (instancetype)initWithInputs:(NSArray<AVAssetWriterInput *> *)inputs defaultInput:(nullable AVAssetWriterInput *)defaultInput;
@property (nonatomic, readonly) NSArray<AVAssetWriterInput *> *inputs;
@property (nonatomic, readonly, nullable) AVAssetWriterInput *defaultInput;
@end
@interface AVAssetWriterInputPixelBufferAdaptor : NSObject
+ (instancetype)assetWriterInputPixelBufferAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input sourcePixelBufferAttributes:(nullable NSDictionary<NSString *, id> *)sourcePixelBufferAttributes;
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input sourcePixelBufferAttributes:(nullable NSDictionary<NSString *, id> *)sourcePixelBufferAttributes NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) AVAssetWriterInput *assetWriterInput;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, id> *sourcePixelBufferAttributes;
@property (nonatomic, readonly, nullable) CVPixelBufferPoolRef pixelBufferPool;
- (BOOL)appendPixelBuffer:(CVPixelBufferRef)pixelBuffer withPresentationTime:(CMTime)presentationTime;
@end
@interface AVAssetWriterInputMetadataAdaptor : NSObject
+ (instancetype)assetWriterInputMetadataAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input;
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) AVAssetWriterInput *assetWriterInput;
- (BOOL)appendTimedMetadataGroup:(AVTimedMetadataGroup *)timedMetadataGroup;
@end

typedef NSString *AVOutputSettingsPreset NS_TYPED_ENUM;
FOUNDATION_EXPORT AVOutputSettingsPreset const AVOutputSettingsPreset640x480 NS_SWIFT_NAME(preset640x480), AVOutputSettingsPreset960x540 NS_SWIFT_NAME(preset960x540),
    AVOutputSettingsPreset1280x720 NS_SWIFT_NAME(preset1280x720), AVOutputSettingsPreset1920x1080 NS_SWIFT_NAME(preset1920x1080),
    AVOutputSettingsPreset3840x2160 NS_SWIFT_NAME(preset3840x2160), AVOutputSettingsPresetHEVC1920x1080 NS_SWIFT_NAME(hevc1920x1080),
    AVOutputSettingsPresetHEVC3840x2160 NS_SWIFT_NAME(hevc3840x2160);
@interface AVOutputSettingsAssistant : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (NSArray<AVOutputSettingsPreset> *)availableOutputSettingsPresets;
+ (nullable instancetype)outputSettingsAssistantWithPreset:(AVOutputSettingsPreset)presetIdentifier;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, id> *audioSettings;
@property (nonatomic, readonly, nullable) NSDictionary<NSString *, id> *videoSettings;
@property (nonatomic, readonly) AVFileType outputFileType;
@property (nonatomic, retain, nullable) __attribute__((NSObject)) CMAudioFormatDescriptionRef sourceAudioFormat;
@property (nonatomic, retain, nullable) __attribute__((NSObject)) CMVideoFormatDescriptionRef sourceVideoFormat;
@property (nonatomic) CMTime sourceVideoAverageFrameDuration, sourceVideoMinFrameDuration;
@end

typedef NS_ENUM(NSInteger, AVAssetExportSessionStatus) {
  AVAssetExportSessionStatusUnknown, AVAssetExportSessionStatusWaiting, AVAssetExportSessionStatusExporting, AVAssetExportSessionStatusCompleted,
  AVAssetExportSessionStatusFailed, AVAssetExportSessionStatusCancelled
} NS_SWIFT_NAME(AVAssetExportSession.Status);
typedef NS_ENUM(NSInteger, AVAssetTrackGroupOutputHandling) { AVAssetTrackGroupOutputHandlingNone = 0, AVAssetTrackGroupOutputHandlingPreserveAlternateTracks = 1 };
@interface AVAssetExportSession : NSObject
- (nullable instancetype)initWithAsset:(AVAsset *)asset presetName:(NSString *)presetName NS_DESIGNATED_INITIALIZER;
+ (nullable instancetype)exportSessionWithAsset:(AVAsset *)asset presetName:(NSString *)presetName;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly) NSString *presetName;
@property (nonatomic, retain, readonly) AVAsset *asset;
@property (nonatomic, copy, nullable) AVFileType outputFileType;
@property (nonatomic, copy, nullable) NSURL *outputURL;
@property (nonatomic) BOOL shouldOptimizeForNetworkUse;
@property (nonatomic) BOOL allowsParallelizedExport;
@property (nonatomic, readonly) AVAssetExportSessionStatus status;
@property (nonatomic, readonly, nullable) NSError *error;
@property (nonatomic, readonly) float progress;
- (void)exportAsynchronouslyWithCompletionHandler:(void (^NS_SWIFT_SENDABLE)(void))handler;
- (void)cancelExport;
+ (NSArray<NSString *> *)allExportPresets;
+ (NSArray<NSString *> *)exportPresetsCompatibleWithAsset:(AVAsset *)asset;
+ (void)determineCompatibilityOfExportPreset:(NSString *)presetName withAsset:(AVAsset *)asset outputFileType:(nullable AVFileType)outputFileType completionHandler:(void (^NS_SWIFT_SENDABLE)(BOOL compatible))handler;
@property (nonatomic, readonly) NSArray<AVFileType> *supportedFileTypes;
- (void)determineCompatibleFileTypesWithCompletionHandler:(void (^NS_SWIFT_SENDABLE)(NSArray<AVFileType> *compatibleFileTypes))handler;
@property (nonatomic) CMTimeRange timeRange;
@property (nonatomic, readonly) CMTime maxDuration;
@property (nonatomic, readonly) long long estimatedOutputFileLength;
@property (nonatomic) long long fileLengthLimit;
- (void)estimateMaximumDurationWithCompletionHandler:(void (^NS_SWIFT_SENDABLE)(CMTime estimatedMaximumDuration, NSError *_Nullable error))handler;
- (void)estimateOutputFileLengthWithCompletionHandler:(void (^NS_SWIFT_SENDABLE)(int64_t estimatedOutputFileLength, NSError *_Nullable error))handler;
@property (nonatomic, copy, nullable) NSArray<AVMetadataItem *> *metadata;
@property (nonatomic, retain, nullable) AVMetadataItemFilter *metadataItemFilter;
@property (nonatomic, copy) AVAudioTimePitchAlgorithm audioTimePitchAlgorithm;
@property (nonatomic, copy, nullable) AVAudioMix *audioMix;
@property (nonatomic, copy, nullable) AVVideoComposition *videoComposition;
@property (nonatomic, readonly, nullable) id<AVVideoCompositing> customVideoCompositor;
@property (nonatomic) AVAssetTrackGroupOutputHandling audioTrackGroupHandling;
@property (nonatomic) BOOL canPerformMultiplePassesOverSourceMediaData;
@property (nonatomic, copy, nullable) NSURL *directoryForTemporaryFiles;
@end
NS_ASSUME_NONNULL_END
#endif
