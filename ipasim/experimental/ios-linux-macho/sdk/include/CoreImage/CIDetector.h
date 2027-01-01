#ifndef APX_CIDETECTOR_H
#define APX_CIDETECTOR_H
#import <CoreImage/CIFeature.h>
#import <CoreImage/CIImage.h>
@class CIContext;
NS_ASSUME_NONNULL_BEGIN
FOUNDATION_EXPORT NSString *const CIDetectorTypeFace, *const CIDetectorTypeRectangle, *const CIDetectorTypeQRCode, *const CIDetectorTypeText;
FOUNDATION_EXPORT NSString *const CIDetectorAccuracy, *const CIDetectorAccuracyLow, *const CIDetectorAccuracyHigh, *const CIDetectorTracking,
    *const CIDetectorMinFeatureSize, *const CIDetectorMaxFeatureCount, *const CIDetectorNumberOfAngles;
FOUNDATION_EXPORT NSString *const CIDetectorImageOrientation, *const CIDetectorEyeBlink, *const CIDetectorSmile, *const CIDetectorFocalLength,
    *const CIDetectorAspectRatio, *const CIDetectorReturnSubFeatures;

@interface CIDetector : NSObject
+ (nullable CIDetector *)detectorOfType:(NSString *)type context:(nullable CIContext *)context options:(nullable NSDictionary<NSString *, id> *)options;
- (NSArray<CIFeature *> *)featuresInImage:(CIImage *)image;
- (NSArray<CIFeature *> *)featuresInImage:(CIImage *)image options:(nullable NSDictionary<NSString *, id> *)options;
@end
NS_ASSUME_NONNULL_END
#endif
