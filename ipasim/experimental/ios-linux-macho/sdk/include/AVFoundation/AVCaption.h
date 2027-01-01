// Captions: texts with a time, a place and styles; what formats can keep of them; and tracks of them, written and read.
#ifndef APX_AVCAPTION_H
#define APX_AVCAPTION_H
#import <AVFoundation/AVFoundation.h>
NS_ASSUME_NONNULL_BEGIN
@class AVCaptionRegion, AVCaptionRuby, AVAssetWriterInput, AVAssetReaderTrackOutput;
// UNDOCUMENTED: the numbers of all of these. They are in the order in which the documentation names them.
typedef NS_ENUM(NSInteger, AVCaptionUnitsType) { AVCaptionUnitsTypeUnspecified = 0, AVCaptionUnitsTypeCells, AVCaptionUnitsTypePercent };
typedef NS_ENUM(NSInteger, AVCaptionFontWeight) { AVCaptionFontWeightUnknown = 0, AVCaptionFontWeightNormal, AVCaptionFontWeightBold } NS_SWIFT_NAME(AVCaption.FontWeight);
typedef NS_ENUM(NSInteger, AVCaptionFontStyle) { AVCaptionFontStyleUnknown = 0, AVCaptionFontStyleNormal, AVCaptionFontStyleItalic } NS_SWIFT_NAME(AVCaption.FontStyle);
typedef NS_OPTIONS(NSUInteger, AVCaptionDecoration) {
  AVCaptionDecorationNone = 0, AVCaptionDecorationUnderline = 1 << 0, AVCaptionDecorationLineThrough = 1 << 1, AVCaptionDecorationOverline = 1 << 2
} NS_SWIFT_NAME(AVCaption.Decoration);
typedef NS_ENUM(NSInteger, AVCaptionTextAlignment) {
  AVCaptionTextAlignmentStart = 0, AVCaptionTextAlignmentEnd, AVCaptionTextAlignmentCenter, AVCaptionTextAlignmentLeft, AVCaptionTextAlignmentRight
} NS_SWIFT_NAME(AVCaption.TextAlignment);
typedef NS_ENUM(NSInteger, AVCaptionAnimation) { AVCaptionAnimationNone = 0, AVCaptionAnimationCharacterReveal } NS_SWIFT_NAME(AVCaption.Animation);
typedef NS_ENUM(NSInteger, AVCaptionTextCombine) {
  AVCaptionTextCombineAll = -1, AVCaptionTextCombineNone = 0, AVCaptionTextCombineOneDigit, AVCaptionTextCombineTwoDigits, AVCaptionTextCombineThreeDigits, AVCaptionTextCombineFourDigits
} NS_SWIFT_NAME(AVCaption.TextCombine);
typedef NS_ENUM(NSInteger, AVCaptionRubyPosition) { AVCaptionRubyPositionBefore = 0, AVCaptionRubyPositionAfter } NS_SWIFT_NAME(AVCaptionRuby.Position);
typedef NS_ENUM(NSInteger, AVCaptionRubyAlignment) {
  AVCaptionRubyAlignmentStart = 0, AVCaptionRubyAlignmentCenter, AVCaptionRubyAlignmentDistributeSpaceBetween, AVCaptionRubyAlignmentDistributeSpaceAround
} NS_SWIFT_NAME(AVCaptionRuby.Alignment);
typedef NS_ENUM(NSInteger, AVCaptionRegionDisplayAlignment) {
  AVCaptionRegionDisplayAlignmentBefore = 0, AVCaptionRegionDisplayAlignmentCenter, AVCaptionRegionDisplayAlignmentAfter
} NS_SWIFT_NAME(AVCaptionRegion.DisplayAlignment);
typedef NS_ENUM(NSInteger, AVCaptionRegionScroll) { AVCaptionRegionScrollNone = 0, AVCaptionRegionScrollRollUp } NS_SWIFT_NAME(AVCaptionRegion.Scroll);
typedef NS_ENUM(NSInteger, AVCaptionRegionWritingMode) {
  AVCaptionRegionWritingModeLeftToRightAndTopToBottom = 0, AVCaptionRegionWritingModeTopToBottomAndRightToLeft
} NS_SWIFT_NAME(AVCaptionRegion.WritingMode);
typedef struct AVCaptionDimension { CGFloat value; AVCaptionUnitsType units; } AVCaptionDimension;
typedef struct AVCaptionPoint { AVCaptionDimension x, y; } AVCaptionPoint;
typedef struct AVCaptionSize { AVCaptionDimension width, height; } AVCaptionSize;
FOUNDATION_EXPORT AVCaptionDimension AVCaptionDimensionMake(CGFloat value, AVCaptionUnitsType units);
FOUNDATION_EXPORT AVCaptionPoint AVCaptionPointMake(AVCaptionDimension x, AVCaptionDimension y);
FOUNDATION_EXPORT AVCaptionSize AVCaptionSizeMake(AVCaptionDimension width, AVCaptionDimension height);

@interface AVCaptionRegion : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
@property (class, readonly) AVCaptionRegion *appleITTTopRegion NS_SWIFT_NAME(appleITTTop);
@property (class, readonly) AVCaptionRegion *appleITTBottomRegion NS_SWIFT_NAME(appleITTBottom);
@property (class, readonly) AVCaptionRegion *appleITTLeftRegion NS_SWIFT_NAME(appleITTLeft);
@property (class, readonly) AVCaptionRegion *appleITTRightRegion NS_SWIFT_NAME(appleITTRight);
@property (class, readonly) AVCaptionRegion *subRipTextBottomRegion NS_SWIFT_NAME(subRipTextBottom);
@property (nonatomic, readonly, nullable) NSString *identifier;
@property (nonatomic, readonly) AVCaptionPoint origin;
@property (nonatomic, readonly) AVCaptionSize size;
@property (nonatomic, readonly) AVCaptionRegionScroll scroll;
@property (nonatomic, readonly) AVCaptionRegionDisplayAlignment displayAlignment;
@property (nonatomic, readonly) AVCaptionRegionWritingMode writingMode;
@end
@interface AVMutableCaptionRegion : AVCaptionRegion
- (instancetype)init;
- (instancetype)initWithIdentifier:(NSString *)identifier;
@property (nonatomic) AVCaptionPoint origin;
@property (nonatomic) AVCaptionSize size;
@property (nonatomic) AVCaptionRegionScroll scroll;
@property (nonatomic) AVCaptionRegionDisplayAlignment displayAlignment;
@property (nonatomic) AVCaptionRegionWritingMode writingMode;
@end
@interface AVCaptionRuby : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithText:(NSString *)text;
- (instancetype)initWithText:(NSString *)text position:(AVCaptionRubyPosition)position alignment:(AVCaptionRubyAlignment)alignment;
@property (readonly) NSString *text;
@property (readonly) AVCaptionRubyPosition position;
@property (readonly) AVCaptionRubyAlignment alignment;
@end

// UNDOCUMENTED: the names in Objective-C of the methods for styles; the documentation has them for Swift only.
@interface AVCaption : NSObject <NSCopying, NSMutableCopying, NSSecureCoding>
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithText:(NSString *)text timeRange:(CMTimeRange)timeRange NS_SWIFT_NAME(init(_:timeRange:));
@property (nonatomic, readonly) NSString *text;
@property (nonatomic, readonly) CMTimeRange timeRange;
@property (nonatomic, readonly, nullable) AVCaptionRegion *region;
@property (nonatomic, readonly) AVCaptionTextAlignment textAlignment;
@property (nonatomic, readonly) AVCaptionAnimation animation;
- (nullable CGColorRef)textColorAtIndex:(NSInteger)index range:(nullable NSRange *)outRange NS_REFINED_FOR_SWIFT;
- (nullable CGColorRef)backgroundColorAtIndex:(NSInteger)index range:(nullable NSRange *)outRange NS_REFINED_FOR_SWIFT;
- (AVCaptionFontWeight)fontWeightAtIndex:(NSInteger)index range:(nullable NSRange *)outRange NS_REFINED_FOR_SWIFT;
- (AVCaptionFontStyle)fontStyleAtIndex:(NSInteger)index range:(nullable NSRange *)outRange NS_REFINED_FOR_SWIFT;
- (AVCaptionDecoration)decorationAtIndex:(NSInteger)index range:(nullable NSRange *)outRange NS_REFINED_FOR_SWIFT;
- (AVCaptionTextCombine)textCombineAtIndex:(NSInteger)index range:(nullable NSRange *)outRange NS_REFINED_FOR_SWIFT;
- (nullable AVCaptionRuby *)rubyAtIndex:(NSInteger)index range:(nullable NSRange *)outRange NS_REFINED_FOR_SWIFT;
@end
@interface AVMutableCaption : AVCaption
@property (nonatomic, copy) NSString *text;
@property (nonatomic) CMTimeRange timeRange;
@property (nonatomic, copy, nullable) AVCaptionRegion *region;
@property (nonatomic) AVCaptionTextAlignment textAlignment;
@property (nonatomic) AVCaptionAnimation animation;
- (void)setTextColor:(CGColorRef)color inRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setBackgroundColor:(CGColorRef)color inRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setFontWeight:(AVCaptionFontWeight)fontWeight inRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setFontStyle:(AVCaptionFontStyle)fontStyle inRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setDecoration:(AVCaptionDecoration)decoration inRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setTextCombine:(AVCaptionTextCombine)textCombine inRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)setRuby:(AVCaptionRuby *)ruby inRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)removeTextColorInRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)removeBackgroundColorInRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)removeFontWeightInRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)removeFontStyleInRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)removeDecorationInRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)removeTextCombineInRange:(NSRange)range NS_REFINED_FOR_SWIFT;
- (void)removeRubyInRange:(NSRange)range NS_REFINED_FOR_SWIFT;
@end

@interface AVCaptionGroup : NSObject
- (instancetype)init NS_UNAVAILABLE;
- (instancetype)initWithCaptions:(NSArray<AVCaption *> *)captions timeRange:(CMTimeRange)timeRange;
- (instancetype)initWithTimeRange:(CMTimeRange)timeRange;
@property (nonatomic, readonly) CMTimeRange timeRange;
@property (nonatomic, readonly) NSArray<AVCaption *> *captions;
@end
@interface AVCaptionGrouper : NSObject
- (void)addCaption:(AVCaption *)input;
- (NSArray<AVCaptionGroup *> *)flushAddedCaptionsIntoGroupsUpToTime:(CMTime)upToTime NS_SWIFT_NAME(flushAddedCaptions(upTo:));
@end

// ---- What a format can keep ----
typedef NSString *AVCaptionSettingsKey NS_TYPED_ENUM;
FOUNDATION_EXPORT AVCaptionSettingsKey const AVCaptionMediaTypeKey, AVCaptionMediaSubTypeKey, AVCaptionTimeCodeFrameDurationKey, AVCaptionUseDropFrameTimeCodeKey;
typedef NSString *AVCaptionConversionWarningType NS_TYPED_ENUM NS_SWIFT_NAME(AVCaptionConversionWarning.WarningType);
FOUNDATION_EXPORT AVCaptionConversionWarningType const AVCaptionConversionWarningTypeExcessMediaData;
typedef NSString *AVCaptionConversionAdjustmentType NS_TYPED_ENUM NS_SWIFT_NAME(AVCaptionConversionAdjustment.AdjustmentType);
FOUNDATION_EXPORT AVCaptionConversionAdjustmentType const AVCaptionConversionAdjustmentTypeTimeRange;
@interface AVCaptionFormatConformer : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)captionFormatConformerWithConversionSettings:(NSDictionary<AVCaptionSettingsKey, id> *)conversionSettings;
- (instancetype)initWithConversionSettings:(NSDictionary<AVCaptionSettingsKey, id> *)conversionSettings;
@property (nonatomic) BOOL conformsCaptionsToTimeRange;
- (nullable AVCaption *)conformedCaptionForCaption:(AVCaption *)caption error:(NSError *_Nullable *_Nullable)outError;
@end
@interface AVCaptionConversionAdjustment : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (readonly) AVCaptionConversionAdjustmentType adjustmentType;
@end
@interface AVCaptionConversionTimeRangeAdjustment : AVCaptionConversionAdjustment
@property (readonly) CMTime startTimeOffset;
@property (readonly) CMTime durationOffset;
@end
@interface AVCaptionConversionWarning : NSObject
- (instancetype)init NS_UNAVAILABLE;
@property (readonly) AVCaptionConversionWarningType warningType;
@property (readonly) NSRange rangeOfCaptions;
@property (readonly, nullable) AVCaptionConversionAdjustment *adjustment;
@end
typedef NS_ENUM(NSInteger, AVCaptionConversionValidatorStatus) {
  AVCaptionConversionValidatorStatusUnknown = 0, AVCaptionConversionValidatorStatusValidating, AVCaptionConversionValidatorStatusCompleted, AVCaptionConversionValidatorStatusStopped
} NS_SWIFT_NAME(AVCaptionConversionValidator.Status);
@interface AVCaptionConversionValidator : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)captionConversionValidatorWithCaptions:(NSArray<AVCaption *> *)captions timeRange:(CMTimeRange)timeRange conversionSettings:(NSDictionary<AVCaptionSettingsKey, id> *)conversionSettings;
- (instancetype)initWithCaptions:(NSArray<AVCaption *> *)captions timeRange:(CMTimeRange)timeRange conversionSettings:(NSDictionary<AVCaptionSettingsKey, id> *)conversionSettings;
@property (readonly) AVCaptionConversionValidatorStatus status;
@property (readonly) NSArray<AVCaption *> *captions;
@property (readonly) CMTimeRange timeRange;
@property (readonly) NSArray<AVCaptionConversionWarning *> *warnings;
- (void)validateCaptionConversionWithWarningHandler:(void (^)(AVCaptionConversionWarning *_Nullable warning))handler NS_SWIFT_NAME(validateCaptionConversion(warningHandler:));
- (void)stopValidating;
@end

// ---- Drawing ----
NS_SWIFT_NAME(AVCaptionRenderer.Scene)
@interface AVCaptionRendererScene : NSObject <NSCopying>
@property (readonly) CMTimeRange timeRange;
@property (readonly) BOOL hasActiveCaptions;
@property (readonly) BOOL needsPeriodicRefresh;
@end
@interface AVCaptionRenderer : NSObject
@property (nonatomic, copy) NSArray<AVCaption *> *captions;
@property (nonatomic) CGRect bounds;
- (NSArray<AVCaptionRendererScene *> *)captionSceneChangesInRange:(CMTimeRange)consideredTimeRange NS_SWIFT_NAME(captionSceneChanges(in:));
- (void)renderInContext:(CGContextRef)ctx forTime:(CMTime)time NS_SWIFT_NAME(render(in:for:));
@end

// ---- Tracks ----
@interface AVAssetWriterInputCaptionAdaptor : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)assetWriterInputCaptionAdaptorWithAssetWriterInput:(AVAssetWriterInput *)input;
- (instancetype)initWithAssetWriterInput:(AVAssetWriterInput *)input;
@property (nonatomic, readonly) AVAssetWriterInput *assetWriterInput;
- (BOOL)appendCaption:(AVCaption *)caption NS_SWIFT_NAME(append(_:));
- (BOOL)appendCaptionGroup:(AVCaptionGroup *)captionGroup NS_SWIFT_NAME(append(_:));
@end
@class AVAssetReaderOutputCaptionAdaptor;
@protocol AVAssetReaderCaptionValidationHandling <NSObject>
@optional
- (void)captionAdaptor:(AVAssetReaderOutputCaptionAdaptor *)adaptor didVendCaption:(AVCaption *)caption skippingUnsupportedSourceSyntaxElements:(NSArray<NSString *> *)syntaxElements;
@end
@interface AVAssetReaderOutputCaptionAdaptor : NSObject
- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)assetReaderOutputCaptionAdaptorWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)trackOutput;
- (instancetype)initWithAssetReaderTrackOutput:(AVAssetReaderTrackOutput *)trackOutput;
@property (nonatomic, readonly) AVAssetReaderTrackOutput *assetReaderTrackOutput;
@property (weak, nullable) id<AVAssetReaderCaptionValidationHandling> validationDelegate;
- (nullable AVCaptionGroup *)nextCaptionGroup;
- (NSArray<AVCaption *> *)captionsNotPresentInPreviousGroupsInCaptionGroup:(AVCaptionGroup *)captionGroup NS_SWIFT_NAME(captionsNotPresentInPreviousGroups(in:));
@end
NS_ASSUME_NONNULL_END
#endif
