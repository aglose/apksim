#ifndef APX_NSTEXTTABLE_H
#define APX_NSTEXTTABLE_H
#import <Foundation/Foundation.h>
#import <UIKit/UIKitDefines.h>
#import <CoreGraphics/CoreGraphics.h>
NS_ASSUME_NONNULL_BEGIN
@class UIColor;
// UNDOCUMENTED: the numbers of all of these, which are those of the order in which the pages are listed.
typedef NS_ENUM(NSInteger, NSTextBlockValueType) { NSTextBlockValueTypeAbsolute, NSTextBlockValueTypePercentage } NS_SWIFT_NAME(NSTextBlock.ValueType);
typedef NS_ENUM(NSInteger, NSTextBlockDimension) {
  NSTextBlockDimensionWidth, NSTextBlockDimensionMinimumWidth, NSTextBlockDimensionMaximumWidth,
  NSTextBlockDimensionHeight, NSTextBlockDimensionMinimumHeight, NSTextBlockDimensionMaximumHeight,
} NS_SWIFT_NAME(NSTextBlock.Dimension);
typedef NS_ENUM(NSInteger, NSTextBlockLayer) { NSTextBlockLayerPadding = -1, NSTextBlockLayerBorder, NSTextBlockLayerMargin } NS_SWIFT_NAME(NSTextBlock.Layer);
typedef NS_ENUM(NSInteger, NSTextBlockVerticalAlignment) {
  NSTextBlockVerticalAlignmentTop, NSTextBlockVerticalAlignmentMiddle, NSTextBlockVerticalAlignmentBottom, NSTextBlockVerticalAlignmentBaseline,
} NS_SWIFT_NAME(NSTextBlock.VerticalAlignment);
typedef NS_ENUM(NSInteger, NSTextTableLayoutAlgorithm) {
  NSTextTableLayoutAlgorithmAutomatic, NSTextTableLayoutAlgorithmFixed,
} NS_SWIFT_NAME(NSTextTable.LayoutAlgorithm);

// The paragraphs of a block have it in their style's textBlocks. TextKit 1, labels without a limit of lines and string drawing lay out the outermost
// block of a paragraph; the blocks in it, percentages of heights and the greatest height have no effect. TextKit 2 shows the paragraphs one below the other.
@interface NSTextBlock : NSObject <NSCopying, NSSecureCoding>
- (instancetype)init NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (void)setValue:(CGFloat)value type:(NSTextBlockValueType)type forDimension:(NSTextBlockDimension)dimension NS_SWIFT_NAME(setValue(_:type:for:));
- (CGFloat)valueForDimension:(NSTextBlockDimension)dimension NS_SWIFT_NAME(value(for:));
- (NSTextBlockValueType)valueTypeForDimension:(NSTextBlockDimension)dimension NS_SWIFT_NAME(valueType(for:));
- (void)setContentWidth:(CGFloat)contentWidth type:(NSTextBlockValueType)type;
@property (nonatomic, readonly) CGFloat contentWidth;
@property (nonatomic, readonly) NSTextBlockValueType contentWidthValueType;
- (void)setWidth:(CGFloat)width type:(NSTextBlockValueType)type forLayer:(NSTextBlockLayer)layer rectEdge:(CGRectEdge)rectEdge NS_SWIFT_NAME(setWidth(_:type:for:rectEdge:));
- (void)setWidth:(CGFloat)width type:(NSTextBlockValueType)type forLayer:(NSTextBlockLayer)layer NS_SWIFT_NAME(setWidth(_:type:for:));
- (CGFloat)widthForLayer:(NSTextBlockLayer)layer rectEdge:(CGRectEdge)rectEdge NS_SWIFT_NAME(width(for:rectEdge:));
- (NSTextBlockValueType)widthValueTypeForLayer:(NSTextBlockLayer)layer rectEdge:(CGRectEdge)rectEdge NS_SWIFT_NAME(widthValueType(for:rectEdge:));
@property (nonatomic) NSTextBlockVerticalAlignment verticalAlignment;
@property (nonatomic, copy, nullable) UIColor *backgroundColor;
- (void)setBorderColor:(nullable UIColor *)borderColor rectEdge:(CGRectEdge)rectEdge;
- (void)setBorderColor:(nullable UIColor *)color;
- (nullable UIColor *)borderColorForRectEdge:(CGRectEdge)rectEdge NS_SWIFT_NAME(borderColor(for:));
@end
@interface NSTextTable : NSTextBlock
@property (nonatomic) NSInteger numberOfColumns;
@property (nonatomic) NSTextTableLayoutAlgorithm layoutAlgorithm;
@property (nonatomic) BOOL collapsesBorders;
@property (nonatomic) BOOL hidesEmptyCells;
@end
// One cell. Rows and columns count from 0.
@interface NSTextTableBlock : NSTextBlock
- (instancetype)initWithTable:(NSTextTable *)table startingRow:(NSInteger)row rowSpan:(NSInteger)rowSpan
               startingColumn:(NSInteger)column columnSpan:(NSInteger)columnSpan NS_DESIGNATED_INITIALIZER;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@property (nonatomic, readonly, strong) NSTextTable *table;
@property (nonatomic, readonly) NSInteger startingRow;
@property (nonatomic, readonly) NSInteger rowSpan;
@property (nonatomic, readonly) NSInteger startingColumn;
@property (nonatomic, readonly) NSInteger columnSpan;
@end
NS_ASSUME_NONNULL_END
#endif
