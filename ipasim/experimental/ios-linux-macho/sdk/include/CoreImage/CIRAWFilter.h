#ifndef APX_CIRAWFILTER_H
#define APX_CIRAWFILTER_H
#import <CoreImage/CIFilter.h>
#import <ImageIO/ImageIO.h>
NS_ASSUME_NONNULL_BEGIN
typedef NSString *CIRAWDecoderVersion NS_TYPED_ENUM NS_SWIFT_NAME(CIRAWDecoderVersion);
FOUNDATION_EXPORT CIRAWDecoderVersion const CIRAWDecoderVersionNone, CIRAWDecoderVersion6, CIRAWDecoderVersion6DNG, CIRAWDecoderVersion7, CIRAWDecoderVersion7DNG, CIRAWDecoderVersion8,
    CIRAWDecoderVersion8DNG, CIRAWDecoderVersion9, CIRAWDecoderVersion9DNG;

// Reads digital negatives (DNG) without compression or with lossless JPEG. The files of the cameras' makers are not read: no model is
// supported by name, and such a file gives no filter. Of the adjustments there are exposure, white balance, the tone curve, the shadows, the scale and the
// orientation; those that say that they are not supported do nothing.
@interface CIRAWFilter : CIFilter
+ (nullable instancetype)filterWithImageURL:(NSURL *)url;
+ (nullable instancetype)filterWithImageData:(NSData *)data identifierHint:(nullable NSString *)identifierHint;
+ (nullable instancetype)filterWithCVPixelBuffer:(CVPixelBufferRef)buffer properties:(NSDictionary *)properties;
@property (class, readonly) NSArray<NSString *> *supportedCameraModels;
+ (NSArray<NSString *> *)supportedCameraModelsWithVersion:(CIRAWDecoderVersion)version;
@property (readonly) NSArray<CIRAWDecoderVersion> *supportedDecoderVersions;
@property (retain, readwrite) CIRAWDecoderVersion decoderVersion;
@property (readonly) CGSize nativeSize;
@property (readonly) NSDictionary *properties;
@property (readwrite) CGImagePropertyOrientation orientation;
@property (readwrite, getter=isDraftModeEnabled) BOOL draftModeEnabled;
@property (readwrite) float scaleFactor;
@property (readwrite) float exposure, baselineExposure, shadowBias, boostAmount, boostShadowAmount;
@property (readonly, getter=isHighlightRecoverySupported) BOOL highlightRecoverySupported;
@property (readwrite, getter=isHighlightRecoveryEnabled) BOOL highlightRecoveryEnabled;
@property (readwrite, getter=isGamutMappingEnabled) BOOL gamutMappingEnabled;
@property (readonly, getter=isLensCorrectionSupported) BOOL lensCorrectionSupported;
@property (readwrite, getter=isLensCorrectionEnabled) BOOL lensCorrectionEnabled;
@property (readonly, getter=isLuminanceNoiseReductionSupported) BOOL luminanceNoiseReductionSupported;
@property (readwrite) float luminanceNoiseReductionAmount;
@property (readonly, getter=isColorNoiseReductionSupported) BOOL colorNoiseReductionSupported;
@property (readwrite) float colorNoiseReductionAmount;
@property (readonly, getter=isSharpnessSupported) BOOL sharpnessSupported;
@property (readwrite) float sharpnessAmount;
@property (readonly, getter=isContrastSupported) BOOL contrastSupported;
@property (readwrite) float contrastAmount;
@property (readonly, getter=isDetailSupported) BOOL detailSupported;
@property (readwrite) float detailAmount;
@property (readonly, getter=isMoireReductionSupported) BOOL moireReductionSupported;
@property (readwrite) float moireReductionAmount;
@property (readonly, getter=isLocalToneMapSupported) BOOL localToneMapSupported;
@property (readwrite) float localToneMapAmount;
@property (readonly, getter=isDespeckleSupported) BOOL despeckleSupported;
@property (readwrite) float despeckleAmount;
@property (readwrite) float extendedDynamicRangeAmount;
// The white balance, in four ways that say the same: the last one that was set counts.
@property (readwrite) CGPoint neutralChromaticity, neutralLocation;
@property (readwrite) float neutralTemperature, neutralTint;
@property (retain, readwrite, nullable) CIFilter *linearSpaceFilter;
@property (readonly, nullable) CIImage *previewImage, *portraitEffectsMatte, *semanticSegmentationSkinMatte, *semanticSegmentationHairMatte,
    *semanticSegmentationGlassesMatte, *semanticSegmentationSkyMatte, *semanticSegmentationTeethMatte;
@end
@interface CIFilter (CIRAWFilter)  // deprecated: these give a CIRAWFilter
+ (nullable CIFilter *)filterWithImageURL:(NSURL *)url options:(nullable NSDictionary<NSString *, id> *)options;
+ (nullable CIFilter *)filterWithImageData:(NSData *)data options:(nullable NSDictionary<NSString *, id> *)options;
+ (NSArray<NSString *> *)supportedRawCameraModels;
@end
NS_ASSUME_NONNULL_END
#endif
