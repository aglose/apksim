// What Apple's documentation says of PencilKit (https://developer.apple.com/documentation/pencilkit). In Swift the classes of values are
// structures (overlays/PencilKit), as the documentation has it, and the classes themselves are called ...Reference.
#ifndef APX_PENCILKIT_H
#define APX_PENCILKIT_H
#import <UIKit/UIKit.h>
NS_ASSUME_NONNULL_BEGIN
@class PKCanvasView, PKDrawing, PKStroke, PKStrokePath, PKStrokePoint, PKToolPicker, PKToolPickerItem, PKToolPickerCustomItem;

FOUNDATION_EXPORT CFStringRef const PKAppleDrawingTypeIdentifier;

typedef NS_ENUM(NSInteger, PKContentVersion) {
  PKContentVersion1 NS_SWIFT_NAME(version1) = 1,
  PKContentVersion2 NS_SWIFT_NAME(version2) = 2,
  PKContentVersion3 NS_SWIFT_NAME(version3) = 3,
  PKContentVersion4 NS_SWIFT_NAME(version4) = 4,
  PKContentVersionLatest NS_SWIFT_NAME(latest) = PKContentVersion4,
};

typedef NSString *PKInkType NS_TYPED_ENUM NS_SWIFT_NAME(__PKInkType);
FOUNDATION_EXPORT PKInkType const PKInkTypePen;
FOUNDATION_EXPORT PKInkType const PKInkTypePencil;
FOUNDATION_EXPORT PKInkType const PKInkTypeMarker;
FOUNDATION_EXPORT PKInkType const PKInkTypeMonoline;
FOUNDATION_EXPORT PKInkType const PKInkTypeFountainPen;
FOUNDATION_EXPORT PKInkType const PKInkTypeWatercolor;
FOUNDATION_EXPORT PKInkType const PKInkTypeCrayon;
FOUNDATION_EXPORT PKInkType const PKInkTypeReed;

typedef NS_ENUM(NSInteger, PKEraserType) {
  PKEraserTypeVector,
  PKEraserTypeBitmap,
  PKEraserTypeFixedWidthBitmap,
} NS_SWIFT_NAME(__PKEraserType);

typedef NS_ENUM(NSUInteger, PKCanvasViewDrawingPolicy) {
  PKCanvasViewDrawingPolicyDefault,
  PKCanvasViewDrawingPolicyAnyInput,
  PKCanvasViewDrawingPolicyPencilOnly,
};

NS_SWIFT_NAME(__PKFloatRange)
@interface PKFloatRange : NSObject <NSCopying>
- (instancetype)initWithLowerBound:(CGFloat)lowerBound upperBound:(CGFloat)upperBound;
@property (nonatomic, readonly) CGFloat lowerBound;
@property (nonatomic, readonly) CGFloat upperBound;
@end

NS_SWIFT_NAME(PKInkReference)
@interface PKInk : NSObject <NSCopying>
@property (nonatomic, readonly) UIColor *color;
@property (nonatomic, readonly) PKInkType inkType;
@property (nonatomic, readonly) PKContentVersion requiredContentVersion;
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color NS_SWIFT_NAME(init(inkType:color:));
@end

NS_SWIFT_NAME(PKStrokePointReference)
@interface PKStrokePoint : NSObject <NSCopying>
@property (nonatomic, readonly) CGPoint location;
@property (nonatomic, readonly) NSTimeInterval timeOffset;
@property (nonatomic, readonly) CGSize size;
@property (nonatomic, readonly) CGFloat opacity;
@property (nonatomic, readonly) CGFloat force;
@property (nonatomic, readonly) CGFloat azimuth;
@property (nonatomic, readonly) CGFloat altitude;
@property (nonatomic, readonly) CGFloat secondaryScale;
@property (nonatomic, readonly) CGFloat threshold;
- (instancetype)initWithLocation:(CGPoint)location timeOffset:(NSTimeInterval)timeOffset size:(CGSize)size opacity:(CGFloat)opacity
    force:(CGFloat)force azimuth:(CGFloat)azimuth altitude:(CGFloat)altitude;
- (instancetype)initWithLocation:(CGPoint)location timeOffset:(NSTimeInterval)timeOffset size:(CGSize)size opacity:(CGFloat)opacity
    force:(CGFloat)force azimuth:(CGFloat)azimuth altitude:(CGFloat)altitude secondaryScale:(CGFloat)secondaryScale;
- (instancetype)initWithLocation:(CGPoint)location timeOffset:(NSTimeInterval)timeOffset size:(CGSize)size opacity:(CGFloat)opacity
    force:(CGFloat)force azimuth:(CGFloat)azimuth altitude:(CGFloat)altitude secondaryScale:(CGFloat)secondaryScale threshold:(CGFloat)threshold;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_SWIFT_NAME(PKStrokePathReference)
@interface PKStrokePath : NSObject <NSCopying>
@property (nonatomic, readonly) NSUInteger count;
@property (nonatomic, readonly) NSDate *creationDate;
- (instancetype)initWithControlPoints:(NSArray<PKStrokePoint *> *)controlPoints creationDate:(NSDate *)creationDate
    NS_DESIGNATED_INITIALIZER NS_SWIFT_NAME(init(controlPoints:creationDate:));
- (PKStrokePoint *)pointAtIndex:(NSUInteger)i NS_SWIFT_NAME(point(at:));
- (PKStrokePoint *)objectAtIndexedSubscript:(NSUInteger)i;
- (CGPoint)interpolatedLocationAt:(CGFloat)parametricValue NS_SWIFT_NAME(interpolatedLocation(at:));
- (PKStrokePoint *)interpolatedPointAt:(CGFloat)parametricValue NS_SWIFT_NAME(interpolatedPoint(at:));
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByDistance:(CGFloat)distanceStep
    usingBlock:(void (NS_NOESCAPE ^)(PKStrokePoint *point, BOOL *stop))block NS_SWIFT_NAME(enumerateInterpolatedPoints(in:strideByDistance:using:));
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByTime:(NSTimeInterval)timeStep
    usingBlock:(void (NS_NOESCAPE ^)(PKStrokePoint *point, BOOL *stop))block NS_SWIFT_NAME(enumerateInterpolatedPoints(in:strideByTime:using:));
- (void)enumerateInterpolatedPointsInRange:(PKFloatRange *)range strideByParametricStep:(CGFloat)parametricStep
    usingBlock:(void (NS_NOESCAPE ^)(PKStrokePoint *point, BOOL *stop))block NS_SWIFT_NAME(enumerateInterpolatedPoints(in:strideByParametricStep:using:));
- (CGFloat)parametricValue:(CGFloat)parametricValue offsetByDistance:(CGFloat)distanceStep NS_SWIFT_NAME(parametricValue(_:offsetByDistance:));
- (CGFloat)parametricValue:(CGFloat)parametricValue offsetByTime:(NSTimeInterval)timeStep NS_SWIFT_NAME(parametricValue(_:offsetByTime:));
@end

NS_SWIFT_NAME(PKStrokeReference)
@interface PKStroke : NSObject <NSCopying>
@property (nonatomic, readonly) PKInk *ink;
@property (nonatomic, readonly) CGAffineTransform transform;
@property (nonatomic, readonly) PKStrokePath *path;
@property (nonatomic, readonly, nullable) UIBezierPath *mask;
@property (nonatomic, readonly) CGRect renderBounds;
@property (nonatomic, readonly) NSArray<PKFloatRange *> *maskedPathRanges;
@property (nonatomic, readonly) uint32_t randomSeed;
@property (nonatomic, readonly) PKContentVersion requiredContentVersion;
- (instancetype)initWithInk:(PKInk *)ink strokePath:(PKStrokePath *)strokePath transform:(CGAffineTransform)transform mask:(nullable UIBezierPath *)mask;
- (instancetype)initWithInk:(PKInk *)ink strokePath:(PKStrokePath *)strokePath transform:(CGAffineTransform)transform mask:(nullable UIBezierPath *)mask
    randomSeed:(uint32_t)randomSeed;
- (instancetype)init NS_UNAVAILABLE;
@end

NS_SWIFT_NAME(PKDrawingReference)
@interface PKDrawing : NSObject <NSCopying, NSSecureCoding>
@property (nonatomic, readonly) NSArray<PKStroke *> *strokes;
@property (nonatomic, readonly) CGRect bounds;
@property (nonatomic, readonly) PKContentVersion requiredContentVersion;
- (instancetype)init;
- (instancetype)initWithStrokes:(NSArray<PKStroke *> *)strokes;
- (nullable instancetype)initWithData:(NSData *)data error:(NSError **)error;
- (NSData *)dataRepresentation;
- (UIImage *)imageFromRect:(CGRect)rect scale:(CGFloat)scale NS_SWIFT_NAME(image(from:scale:));
- (PKDrawing *)drawingByApplyingTransform:(CGAffineTransform)transform NS_SWIFT_NAME(applying(_:));
- (PKDrawing *)drawingByAppendingDrawing:(PKDrawing *)drawing NS_SWIFT_NAME(appending(_:));
- (PKDrawing *)drawingByAppendingStrokes:(NSArray<PKStroke *> *)strokes NS_SWIFT_NAME(appendingStrokes(_:));
@end

NS_SWIFT_NAME(PKToolReference)
@interface PKTool : NSObject <NSCopying>
- (instancetype)init NS_UNAVAILABLE;
@end

NS_SWIFT_NAME(PKInkingToolReference)
@interface PKInkingTool : PKTool
@property (nonatomic, readonly) PKInkType inkType;
@property (nonatomic, readonly) UIColor *color;
@property (nonatomic, readonly) CGFloat width;
@property (nonatomic, readonly) CGFloat azimuth;
@property (nonatomic, readonly) PKInk *ink;
@property (nonatomic, readonly) PKContentVersion requiredContentVersion;
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color width:(CGFloat)width azimuth:(CGFloat)angle NS_SWIFT_NAME(init(inkType:color:width:azimuth:));
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color width:(CGFloat)width NS_SWIFT_NAME(init(inkType:color:width:));
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color NS_SWIFT_NAME(init(inkType:color:));
- (instancetype)initWithInk:(PKInk *)ink width:(CGFloat)width NS_SWIFT_NAME(init(ink:width:));
+ (CGFloat)defaultWidthForInkType:(PKInkType)inkType NS_SWIFT_NAME(defaultWidth(forInkType:));
+ (CGFloat)minimumWidthForInkType:(PKInkType)inkType NS_SWIFT_NAME(minimumWidth(forInkType:));
+ (CGFloat)maximumWidthForInkType:(PKInkType)inkType NS_SWIFT_NAME(maximumWidth(forInkType:));
+ (UIColor *)convertColor:(UIColor *)color fromUserInterfaceStyle:(UIUserInterfaceStyle)fromUserInterfaceStyle to:(UIUserInterfaceStyle)toUserInterfaceStyle
    NS_SWIFT_NAME(convert(_:from:to:));
@end

NS_SWIFT_NAME(PKEraserToolReference)
@interface PKEraserTool : PKTool
@property (nonatomic, readonly) PKEraserType eraserType;
@property (nonatomic, readonly) CGFloat width;
- (instancetype)initWithEraserType:(PKEraserType)eraserType NS_SWIFT_NAME(init(eraserType:));
- (instancetype)initWithEraserType:(PKEraserType)eraserType width:(CGFloat)width NS_SWIFT_NAME(init(eraserType:width:));
+ (CGFloat)defaultWidthForEraserType:(PKEraserType)eraserType NS_SWIFT_NAME(defaultWidth(for:));
+ (CGFloat)minimumWidthForEraserType:(PKEraserType)eraserType NS_SWIFT_NAME(minimumWidth(for:));
+ (CGFloat)maximumWidthForEraserType:(PKEraserType)eraserType NS_SWIFT_NAME(maximumWidth(for:));
@end

NS_SWIFT_NAME(PKLassoToolReference)
@interface PKLassoTool : PKTool
- (instancetype)init NS_DESIGNATED_INITIALIZER;
@end

@protocol PKToolPickerObserver <NSObject>
@optional
- (void)toolPickerSelectedToolDidChange:(PKToolPicker *)toolPicker NS_SWIFT_NAME(toolPickerSelectedToolDidChange(_:));
- (void)toolPickerSelectedToolItemDidChange:(PKToolPicker *)toolPicker NS_SWIFT_NAME(toolPickerSelectedToolItemDidChange(_:));
- (void)toolPickerIsRulerActiveDidChange:(PKToolPicker *)toolPicker NS_SWIFT_NAME(toolPickerIsRulerActiveDidChange(_:));
- (void)toolPickerVisibilityDidChange:(PKToolPicker *)toolPicker NS_SWIFT_NAME(toolPickerVisibilityDidChange(_:));
- (void)toolPickerFramesObscuredDidChange:(PKToolPicker *)toolPicker NS_SWIFT_NAME(toolPickerFramesObscuredDidChange(_:));
@end

NS_SWIFT_UI_ACTOR
@protocol PKCanvasViewDelegate <NSObject, UIScrollViewDelegate>
@optional
- (void)canvasViewDrawingDidChange:(PKCanvasView *)canvasView NS_SWIFT_NAME(canvasViewDrawingDidChange(_:));
- (void)canvasViewDidFinishRendering:(PKCanvasView *)canvasView NS_SWIFT_NAME(canvasViewDidFinishRendering(_:));
- (void)canvasViewDidBeginUsingTool:(PKCanvasView *)canvasView NS_SWIFT_NAME(canvasViewDidBeginUsingTool(_:));
- (void)canvasViewDidEndUsingTool:(PKCanvasView *)canvasView NS_SWIFT_NAME(canvasViewDidEndUsingTool(_:));
@end

@interface PKCanvasView : UIScrollView <PKToolPickerObserver>
@property (nonatomic, weak, nullable) id<PKCanvasViewDelegate> delegate;
@property (nonatomic, copy) PKDrawing *drawing NS_REFINED_FOR_SWIFT;
@property (nonatomic, copy) PKTool *tool NS_REFINED_FOR_SWIFT;
@property (nonatomic, getter=isRulerActive) BOOL rulerActive;
@property (nonatomic, readonly) UIGestureRecognizer *drawingGestureRecognizer;
@property (nonatomic, assign) PKCanvasViewDrawingPolicy drawingPolicy;
@property (nonatomic, assign, getter=isDrawingEnabled) BOOL drawingEnabled;
@property (nonatomic) BOOL allowsFingerDrawing;
@property (nonatomic, assign) PKContentVersion maximumSupportedContentVersion;
@end

NS_SWIFT_UI_ACTOR
@interface PKToolPickerItem : NSObject <NSCopying>
@property (nonatomic, readonly) NSString *identifier;
@property (nonatomic, readonly, nullable) PKTool *tool NS_REFINED_FOR_SWIFT;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface PKToolPickerInkingItem : PKToolPickerItem
- (instancetype)initWithInkType:(PKInkType)inkType NS_REFINED_FOR_SWIFT;
- (instancetype)initWithInkType:(PKInkType)inkType color:(UIColor *)color NS_REFINED_FOR_SWIFT;
- (instancetype)initWithInkType:(PKInkType)inkType width:(CGFloat)width NS_REFINED_FOR_SWIFT;
- (instancetype)initWithInkType:(PKInkType)inkType color:(UIColor *)color width:(CGFloat)width NS_REFINED_FOR_SWIFT;
- (instancetype)initWithInkType:(PKInkType)inkType color:(UIColor *)color width:(CGFloat)width identifier:(nullable NSString *)identifier
    NS_SWIFT_NAME(init(__inkType:color:width:identifier:));
- (instancetype)initWithInkType:(PKInkType)inkType color:(UIColor *)color width:(CGFloat)width azimuth:(CGFloat)azimuth identifier:(nullable NSString *)identifier
    NS_SWIFT_NAME(init(__inkType:color:width:azimuth:identifier:));
@property (nonatomic, readonly) PKInkingTool *inkingTool NS_REFINED_FOR_SWIFT;
@property (nonatomic, assign) BOOL allowsColorSelection;
@end
@interface PKToolPickerEraserItem : PKToolPickerItem
- (instancetype)initWithEraserType:(PKEraserType)eraserType NS_SWIFT_NAME(init(__eraserType:));
- (instancetype)initWithEraserType:(PKEraserType)eraserType width:(CGFloat)width NS_SWIFT_NAME(init(__eraserType:width:));
@property (nonatomic, readonly) PKEraserTool *eraserTool NS_REFINED_FOR_SWIFT;
@end
@interface PKToolPickerLassoItem : PKToolPickerItem
- (instancetype)init NS_DESIGNATED_INITIALIZER;
@property (nonatomic, readonly) PKLassoTool *lassoTool NS_REFINED_FOR_SWIFT;
@end
@interface PKToolPickerRulerItem : PKToolPickerItem
- (instancetype)init NS_DESIGNATED_INITIALIZER;
@end
@interface PKToolPickerScribbleItem : PKToolPickerItem
- (instancetype)init NS_DESIGNATED_INITIALIZER;
@end

typedef NS_OPTIONS(NSUInteger, PKToolPickerCustomItemControlOptions) {
  PKToolPickerCustomItemControlOptionsNone = 0,
  PKToolPickerCustomItemControlOptionsWidth = 1 << 0,
  PKToolPickerCustomItemControlOptionsOpacity = 1 << 1,
} NS_SWIFT_NAME(PKToolPickerCustomItem.ControlOptions);
NS_SWIFT_NAME(__PKToolPickerCustomItemConfiguration)
@interface PKToolPickerCustomItemConfiguration : NSObject <NSCopying>
- (instancetype)initWithIdentifier:(NSString *)identifier name:(NSString *)name;
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy, nullable) UIImage * (^imageProvider)(PKToolPickerCustomItem *toolItem);
@property (nonatomic, copy, nullable) UIViewController * (^viewControllerProvider)(PKToolPickerCustomItem *toolItem);
@property (nonatomic) CGFloat defaultWidth;
@property (nonatomic, copy) NSDictionary<NSNumber *, UIImage *> *widthVariants;
@property (nonatomic, strong) UIColor *defaultColor;
@property (nonatomic) BOOL allowsColorSelection;
@property (nonatomic) PKToolPickerCustomItemControlOptions toolAttributeControls;
@end
@interface PKToolPickerCustomItem : PKToolPickerItem
- (instancetype)initWithConfiguration:(PKToolPickerCustomItemConfiguration *)configuration NS_SWIFT_NAME(init(__configuration:));
@property (nonatomic, readonly, copy) PKToolPickerCustomItemConfiguration *configuration NS_REFINED_FOR_SWIFT;
@property (nonatomic, strong) UIColor *color;
@property (nonatomic, assign) BOOL allowsColorSelection;
@property (nonatomic, assign) CGFloat width;
- (void)reloadImage;
@end

NS_SWIFT_UI_ACTOR
NS_SWIFT_NAME(PKToolPicker.Delegate)
@protocol PKToolPickerDelegate <NSObject>
@end

NS_SWIFT_UI_ACTOR
@interface PKToolPicker : NSObject
+ (nullable PKToolPicker *)sharedToolPickerForWindow:(UIWindow *)window NS_SWIFT_NAME(shared(for:));
- (instancetype)init;
- (instancetype)initWithToolItems:(NSArray<PKToolPickerItem *> *)items NS_SWIFT_NAME(init(toolItems:));
@property (class, nonatomic, readonly) NSArray<PKToolPickerItem *> *defaultToolItems;
@property (nonatomic, readonly) NSArray<PKToolPickerItem *> *toolItems;
@property (nonatomic, weak, nullable) id<PKToolPickerDelegate> delegate;
@property (nonatomic, strong, nullable) UIBarButtonItem *accessoryItem;
@property (nonatomic, copy) PKTool *selectedTool NS_REFINED_FOR_SWIFT;
@property (nonatomic, strong) PKToolPickerItem *selectedToolItem;
@property (nonatomic, copy) NSString *selectedToolItemIdentifier;
@property (nonatomic, getter=isRulerActive) BOOL rulerActive;
@property (nonatomic, readonly) BOOL isVisible;
@property (nonatomic) BOOL showsDrawingPolicyControls;
@property (nonatomic, copy, nullable) NSString *stateAutosaveName;
@property (nonatomic, assign) PKContentVersion maximumSupportedContentVersion;
@property (nonatomic) UIUserInterfaceStyle overrideUserInterfaceStyle;
@property (nonatomic) UIUserInterfaceStyle colorUserInterfaceStyle;
@property (nonatomic, assign) CGFloat colorMaximumLinearExposure;
- (void)addObserver:(id<PKToolPickerObserver>)observer NS_SWIFT_NAME(addObserver(_:));
- (void)removeObserver:(id<PKToolPickerObserver>)observer NS_SWIFT_NAME(removeObserver(_:));
- (void)setVisible:(BOOL)visible forFirstResponder:(UIResponder *)responder NS_SWIFT_NAME(setVisible(_:forFirstResponder:));
- (CGRect)frameObscuredInView:(UIView *)view NS_SWIFT_NAME(frameObscured(in:));
@end

// UNDOCUMENTED: the numbers.
// The palette that belongs to a responder and to those that come after it, without telling the picker of each of them.
typedef NS_ENUM(NSInteger, PKToolPickerVisibility) { PKToolPickerVisibilityInherited, PKToolPickerVisibilityInactive, PKToolPickerVisibilityHidden, PKToolPickerVisibilityVisible };
NS_SWIFT_UI_ACTOR
@interface PKResponderState : NSObject
@property (nonatomic, strong, nullable) PKToolPicker *activeToolPicker;
@property (nonatomic) PKToolPickerVisibility toolPickerVisibility NS_REFINED_FOR_SWIFT;
@end
@interface UIResponder (PencilKitResponderState)
@property (nonatomic, readonly) PKResponderState *pencilKitResponderState;
@end
NS_ASSUME_NONNULL_END
#endif
