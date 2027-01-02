#ifndef APX_AVBASE_H
#define APX_AVBASE_H
#import <CoreMedia/CoreMedia.h>
#import <CoreVideo/CoreVideo.h>
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSErrorDomain const AVFoundationErrorDomain;
FOUNDATION_EXPORT NSString *const AVErrorDeviceKey, *const AVErrorTimeKey, *const AVErrorMediaTypeKey;
typedef NS_ENUM(NSInteger, AVError) {
  AVErrorUnknown = -11800,
  AVErrorOutOfMemory = -11801,
  AVErrorSessionNotRunning = -11803,
  AVErrorDeviceAlreadyUsedByAnotherSession = -11804,
  AVErrorNoDataCaptured = -11805,
  AVErrorDeviceNotConnected = -11814,
  AVErrorMediaServicesWereReset = -11819,
  AVErrorDecodeFailed = -11821,
  AVErrorFileFormatNotRecognized = -11828,
  AVErrorFileFailedToParse = -11829,
  AVErrorContentIsProtected = -11831,
  AVErrorNoImageAtTime = -11832,
  AVErrorDecoderNotFound = -11833,
  AVErrorOperationNotAllowed = -11862,
  AVErrorOperationCancelled = -11878,
  AVErrorOperationNotSupportedForAsset = -11838,
  AVErrorOperationInterrupted = -11847,
  AVErrorDecoderTemporarilyUnavailable = -11839,
  AVErrorContentIsNotAuthorized = -11835,
  AVErrorServerIncorrectlyConfigured = -11850,
  AVErrorApplicationIsNotAuthorizedToUseDevice = -11852,
  // UNDOCUMENTED: the numbers from here on. An app compares names.
  AVErrorCompositionTrackSegmentsNotContiguous = -11901,
  AVErrorInvalidCompositionTrackSegmentDuration = -11902,
  AVErrorInvalidCompositionTrackSegmentSourceStartTime = -11903,
  AVErrorInvalidCompositionTrackSegmentSourceDuration = -11904,
  AVErrorNoSourceTrack = -11905,
  AVErrorInvalidSourceMedia = -11906,
  AVErrorInvalidVideoComposition = -11907,
  AVErrorVideoCompositorFailed = -11908,
  AVErrorEncoderNotFound = -11909,
  AVErrorEncoderTemporarilyUnavailable = -11910,
  AVErrorEncodeFailed = -11911,
  AVErrorExportFailed = -11912,
  AVErrorFileAlreadyExists = -11913,
  AVErrorDiskFull = -11914,
  AVErrorInvalidOutputURLPathExtension = -11915,
  AVErrorOperationNotSupportedForPreset = -11916,
  AVErrorIncompatibleAsset = -11917,
  AVErrorMaximumDurationReached = -11918,
  AVErrorMaximumFileSizeReached = -11919,
  AVErrorUnsupportedOutputSettings = -11920,
  AVErrorSessionWasInterrupted = -11921,
  AVErrorDeviceInUseByAnotherApplication = -11922,
  AVErrorDeviceWasDisconnected = -11923,
  AVErrorDeviceLockedForConfigurationByAnotherProcess = -11924,
  AVErrorFailedToLoadMediaData = -11925,
};
typedef NSString *AVMediaType NS_TYPED_ENUM;
typedef NSString *AVContentKeySystem NS_TYPED_ENUM;
FOUNDATION_EXPORT AVMediaType const AVMediaTypeVideo, AVMediaTypeAudio, AVMediaTypeText, AVMediaTypeMetadata,
    AVMediaTypeMuxed;
typedef NSString *AVFileType NS_TYPED_ENUM;
typedef NSString *AVMetadataKeySpace NS_TYPED_ENUM;
typedef NSString *AVMetadataFormat NS_TYPED_ENUM;
typedef NSString *AVMetadataKey NS_TYPED_ENUM;
typedef NSString *AVMetadataIdentifier NS_TYPED_ENUM;
typedef NSString *AVMetadataExtraAttributeKey NS_TYPED_ENUM;
FOUNDATION_EXPORT AVMetadataExtraAttributeKey const AVMetadataExtraAttributeInfoKey, AVMetadataExtraAttributeBaseURIKey, AVMetadataExtraAttributeValueURIKey;
FOUNDATION_EXPORT AVFileType const AVFileTypeQuickTimeMovie NS_SWIFT_NAME(mov);
FOUNDATION_EXPORT AVFileType const AVFileTypeMPEG4 NS_SWIFT_NAME(mp4);
FOUNDATION_EXPORT AVFileType const AVFileTypeAppleM4A NS_SWIFT_NAME(m4a);
FOUNDATION_EXPORT AVFileType const AVFileTypeAppleM4V NS_SWIFT_NAME(m4v);
FOUNDATION_EXPORT AVFileType const AVFileTypeWAVE NS_SWIFT_NAME(wav);
FOUNDATION_EXPORT AVFileType const AVFileTypeCoreAudioFormat NS_SWIFT_NAME(caf);
FOUNDATION_EXPORT AVFileType const AVFileTypeAIFF NS_SWIFT_NAME(aiff);
FOUNDATION_EXPORT AVFileType const AVFileTypeMPEGLayer3 NS_SWIFT_NAME(mp3);
typedef NSString *AVLayerVideoGravity NS_TYPED_ENUM;
FOUNDATION_EXPORT AVLayerVideoGravity const AVLayerVideoGravityResize, AVLayerVideoGravityResizeAspect,
    AVLayerVideoGravityResizeAspectFill;
// The largest rectangle of that shape in the middle of the other one.
typedef NSString *AVVideoCodecType NS_TYPED_ENUM;  // the names: AVConstants.h
FOUNDATION_EXPORT CGRect AVMakeRectWithAspectRatioInsideRect(CGSize aspectRatio, CGRect boundingRect);
@interface NSValue (NSValueAVFoundationExtensions)
+ (NSValue *)valueWithCMTime:(CMTime)time;
@property (readonly) CMTime CMTimeValue;
+ (NSValue *)valueWithCMTimeRange:(CMTimeRange)timeRange;
@property (readonly) CMTimeRange CMTimeRangeValue;
+ (NSValue *)valueWithCMTimeMapping:(CMTimeMapping)timeMapping;
@property (readonly) CMTimeMapping CMTimeMappingValue;
@end
// What tells an AVMetricEventStream of its events.
@protocol AVMetricEventStreamPublisher
@end
NS_ASSUME_NONNULL_END
#endif
