#ifndef APX_CIFILTER_H
#define APX_CIFILTER_H
#import <CoreImage/CIImage.h>
NS_ASSUME_NONNULL_BEGIN
@protocol CIFilterConstructor;
FOUNDATION_EXPORT NSString *const kCIOutputImageKey, *const kCIInputImageKey, *const kCIInputBackgroundImageKey, *const kCIInputMaskImageKey,
    *const kCIInputTimeKey, *const kCIInputTransformKey, *const kCIInputScaleKey, *const kCIInputAspectRatioKey, *const kCIInputCenterKey,
    *const kCIInputRadiusKey, *const kCIInputAngleKey, *const kCIInputWidthKey, *const kCIInputSharpnessKey, *const kCIInputIntensityKey,
    *const kCIInputEVKey, *const kCIInputSaturationKey, *const kCIInputColorKey, *const kCIInputBrightnessKey, *const kCIInputContrastKey,
    *const kCIInputExtentKey, *const kCIInputTargetImageKey;
FOUNDATION_EXPORT NSString *const kCIAttributeFilterName, *const kCIAttributeFilterDisplayName, *const kCIAttributeFilterCategories,
    *const kCIAttributeClass, *const kCIAttributeType, *const kCIAttributeMin, *const kCIAttributeMax, *const kCIAttributeSliderMin,
    *const kCIAttributeSliderMax, *const kCIAttributeDefault, *const kCIAttributeIdentity, *const kCIAttributeName, *const kCIAttributeDisplayName;
FOUNDATION_EXPORT NSString *const kCICategoryBlur, *const kCICategoryColorAdjustment, *const kCICategoryColorEffect,
    *const kCICategoryCompositeOperation, *const kCICategoryGenerator, *const kCICategoryGeometryAdjustment, *const kCICategoryBuiltIn,
    *const kCICategoryStillImage;

@interface CIFilter : NSObject <NSSecureCoding, NSCopying>
@property (readonly, nonatomic, nullable) CIImage *outputImage;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, getter=isEnabled) BOOL enabled;
@property (nonatomic, readonly) NSArray<NSString *> *inputKeys;
@property (nonatomic, readonly) NSArray<NSString *> *outputKeys;
@property (nonatomic, readonly) NSDictionary<NSString *, id> *attributes;
- (void)setDefaults;
+ (nullable CIFilter *)filterWithName:(NSString *)name;
+ (nullable CIFilter *)filterWithName:(NSString *)name keysAndValues:key0, ... NS_REQUIRES_NIL_TERMINATION;
+ (nullable CIFilter *)filterWithName:(NSString *)name withInputParameters:(nullable NSDictionary<NSString *, id> *)parameters
    NS_SWIFT_NAME(init(name:parameters:));
+ (NSArray<NSString *> *)filterNamesInCategory:(nullable NSString *)category;
+ (NSArray<NSString *> *)filterNamesInCategories:(nullable NSArray<NSString *> *)categories;
+ (nullable NSString *)localizedNameForFilterName:(NSString *)name;
+ (void)registerFilterName:(NSString *)name constructor:(id<CIFilterConstructor>)anObject classAttributes:(NSDictionary<NSString *, id> *)attributes
    NS_SWIFT_NAME(registerName(_:constructor:classAttributes:));
@end
NS_ASSUME_NONNULL_END
#endif
