#ifndef APX_ACCESSIBILITY_H
#define APX_ACCESSIBILITY_H
// What an app tells of a chart and of an element's details. Values with nobody to read them out: written, kept and read back.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSUInteger, AXCustomContentImportance) { AXCustomContentImportanceDefault, AXCustomContentImportanceHigh } NS_SWIFT_NAME(AXCustomContent.Importance);
@interface AXCustomContent : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)customContentWithLabel:(NSString *)label value:(NSString *)value;
+ (instancetype)customContentWithAttributedLabel:(NSAttributedString *)label attributedValue:(NSAttributedString *)value;
@property(nonatomic, readonly, copy) NSString *label, *value;
@property(nonatomic, readonly, copy) NSAttributedString *attributedLabel, *attributedValue;
@property(nonatomic) AXCustomContentImportance importance;
@end
@protocol AXCustomContentProvider <NSObject>
@property(nonatomic, copy, nullable) NSArray<AXCustomContent *> *accessibilityCustomContent;
@end

@protocol AXDataAxisDescriptor <NSCopying>
@property(nonatomic, copy) NSString *title;
@property(nonatomic, copy) NSAttributedString *attributedTitle;
@end
typedef NS_ENUM(NSInteger, AXNumericDataAxisDescriptorScaleType) { AXScaleTypeLinear, AXScaleTypeLog10, AXScaleTypeLn } NS_SWIFT_NAME(AXNumericDataAxisDescriptor.ScaleType);
@interface AXNumericDataAxisDescriptor : NSObject <AXDataAxisDescriptor>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithTitle:(NSString *)title lowerBound:(double)lower upperBound:(double)upper gridlinePositions:(nullable NSArray<NSNumber *> *)lines
    valueDescriptionProvider:(NSString * (^)(double))provider NS_REFINED_FOR_SWIFT;
- (instancetype)initWithAttributedTitle:(NSAttributedString *)title lowerBound:(double)lower upperBound:(double)upper gridlinePositions:(nullable NSArray<NSNumber *> *)lines
    valueDescriptionProvider:(NSString * (^)(double))provider NS_REFINED_FOR_SWIFT;
@property(nonatomic) AXNumericDataAxisDescriptorScaleType scaleType;
@property(nonatomic) double lowerBound NS_REFINED_FOR_SWIFT, upperBound NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy) NSString * (^valueDescriptionProvider)(double);
@property(nonatomic, copy) NSArray<NSNumber *> *gridlinePositions NS_REFINED_FOR_SWIFT;
@end
@interface AXCategoricalDataAxisDescriptor : NSObject <AXDataAxisDescriptor>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithTitle:(NSString *)title categoryOrder:(NSArray<NSString *> *)order;
- (instancetype)initWithAttributedTitle:(NSAttributedString *)title categoryOrder:(NSArray<NSString *> *)order;
@property(nonatomic, copy) NSArray<NSString *> *categoryOrder;
@end

@interface AXDataPointValue : NSObject <NSCopying>
+ (instancetype)valueWithNumber:(double)number;
+ (instancetype)valueWithCategory:(NSString *)category;
@property(nonatomic) double number;
@property(nonatomic, copy, nullable) NSString *category;
@end
@interface AXDataPoint : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithX:(AXDataPointValue *)x y:(nullable AXDataPointValue *)y NS_REFINED_FOR_SWIFT;
- (instancetype)initWithX:(AXDataPointValue *)x y:(nullable AXDataPointValue *)y additionalValues:(nullable NSArray<AXDataPointValue *> *)more NS_REFINED_FOR_SWIFT;
- (instancetype)initWithX:(AXDataPointValue *)x y:(nullable AXDataPointValue *)y additionalValues:(nullable NSArray<AXDataPointValue *> *)more label:(nullable NSString *)label NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy) AXDataPointValue *xValue;
@property(nonatomic, copy, nullable) AXDataPointValue *yValue;
@property(nonatomic, copy) NSArray<AXDataPointValue *> *additionalValues;
@property(nonatomic, copy, nullable) NSString *label;
@property(nonatomic, copy, nullable) NSAttributedString *attributedLabel;
@end
@interface AXDataSeriesDescriptor : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithName:(NSString *)name isContinuous:(BOOL)continuous dataPoints:(NSArray<AXDataPoint *> *)points;
- (instancetype)initWithAttributedName:(NSAttributedString *)name isContinuous:(BOOL)continuous dataPoints:(NSArray<AXDataPoint *> *)points;
@property(nonatomic, copy, nullable) NSString *name;
@property(nonatomic, copy) NSAttributedString *attributedName;
@property(nonatomic) BOOL isContinuous;
@property(nonatomic, copy) NSArray<AXDataPoint *> *dataPoints;
@end

typedef NS_ENUM(NSInteger, AXChartDescriptorContentDirection) {
  AXChartContentDirectionLeftToRight, AXChartContentDirectionRightToLeft, AXChartContentDirectionTopToBottom, AXChartContentDirectionBottomToTop,
  AXChartContentDirectionRadialClockwise, AXChartContentDirectionRadialCounterClockwise
} NS_SWIFT_NAME(AXChartDescriptor.ContentDirection);
@interface AXChartDescriptor : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithTitle:(nullable NSString *)title summary:(nullable NSString *)summary xAxisDescriptor:(id<AXDataAxisDescriptor>)x
    yAxisDescriptor:(nullable AXNumericDataAxisDescriptor *)y series:(NSArray<AXDataSeriesDescriptor *> *)series NS_REFINED_FOR_SWIFT;
- (instancetype)initWithTitle:(nullable NSString *)title summary:(nullable NSString *)summary xAxisDescriptor:(id<AXDataAxisDescriptor>)x
    yAxisDescriptor:(nullable AXNumericDataAxisDescriptor *)y additionalAxes:(nullable NSArray<id<AXDataAxisDescriptor>> *)axes series:(NSArray<AXDataSeriesDescriptor *> *)series NS_REFINED_FOR_SWIFT;
- (instancetype)initWithAttributedTitle:(nullable NSAttributedString *)title summary:(nullable NSString *)summary xAxisDescriptor:(id<AXDataAxisDescriptor>)x
    yAxisDescriptor:(nullable AXNumericDataAxisDescriptor *)y additionalAxes:(nullable NSArray<id<AXDataAxisDescriptor>> *)axes series:(NSArray<AXDataSeriesDescriptor *> *)series NS_REFINED_FOR_SWIFT;
@property(nonatomic, copy, nullable) NSString *title, *summary;
@property(nonatomic, copy, nullable) NSAttributedString *attributedTitle;
@property(nonatomic) AXChartDescriptorContentDirection contentDirection;
@property(nonatomic) CGRect contentFrame;
@property(nonatomic, copy) NSArray<AXDataSeriesDescriptor *> *series;
@property(nonatomic, strong) id<AXDataAxisDescriptor> xAxis;
@property(nonatomic, strong, nullable) AXNumericDataAxisDescriptor *yAxis;
@property(nonatomic, copy, nullable) NSArray<id<AXDataAxisDescriptor>> *additionalAxes NS_REFINED_FOR_SWIFT;
@end
@protocol AXChart <NSObject>
@property(nonatomic, strong, nullable) AXChartDescriptor *accessibilityChartDescriptor;
@end
// Not public: what AccessibilityNotification in Swift calls. 0: an announcement, 1: another layout, 2: another screen, 3: a page was scrolled
FOUNDATION_EXPORT void _ApxAccessibilityPost(int what, id _Nullable argument);
NS_ASSUME_NONNULL_END
#endif
