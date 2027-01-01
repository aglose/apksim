// Blocks of text and tables: what they are told. ApxTextLayout lays them out.
#import <UIKit/UIKit.h>

typedef struct { CGFloat value; NSTextBlockValueType type; } Length;
static Length length_of(CGFloat v, NSTextBlockValueType type) { return (Length){isfinite(v) ? fmin(fmax(v, -1e5), 1e6) : 0, type == NSTextBlockValueTypePercentage ? type : NSTextBlockValueTypeAbsolute}; }

@implementation NSTextBlock {
  Length _dimensions[6], _layers[3][4], _content;
  UIColor *_colors[4];
}
- (instancetype)init { return [super init]; }
+ (BOOL)supportsSecureCoding { return YES; }
// UNDOCUMENTED: the keys of the archive, which are our own.
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
  NSArray *lengths = [c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSNumber.class, nil] forKey:@"apxLengths"];
  for (NSUInteger i = 0; i < 19 && 2 * i + 1 < lengths.count; i++)
    if ([lengths[2 * i] isKindOfClass:NSNumber.class] && [lengths[2 * i + 1] isKindOfClass:NSNumber.class])
      *[self _apxLengthAt:i] = length_of([lengths[2 * i] doubleValue], [lengths[2 * i + 1] integerValue]);
  for (int i = 0; i < 4; i++) _colors[i] = [c decodeObjectOfClass:UIColor.class forKey:[NSString stringWithFormat:@"apxBorder%d", i]];
  _backgroundColor = [c decodeObjectOfClass:UIColor.class forKey:@"apxBackground"];
  _verticalAlignment = [c decodeIntegerForKey:@"apxVerticalAlignment"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  NSMutableArray *lengths = [NSMutableArray array];
  for (NSUInteger i = 0; i < 19; i++) {
    Length *l = [self _apxLengthAt:i];
    [lengths addObjectsFromArray:@[ @(l->value), @(l->type) ]];
  }
  [c encodeObject:lengths forKey:@"apxLengths"];
  for (int i = 0; i < 4; i++) if (_colors[i]) [c encodeObject:_colors[i] forKey:[NSString stringWithFormat:@"apxBorder%d", i]];
  if (_backgroundColor) [c encodeObject:_backgroundColor forKey:@"apxBackground"];
  [c encodeInteger:_verticalAlignment forKey:@"apxVerticalAlignment"];
}
- (Length *)_apxLengthAt:(NSUInteger)i { return i < 6 ? &_dimensions[i] : i < 18 ? &_layers[(i - 6) / 4][(i - 6) % 4] : &_content; }
// Blocks are told apart by which they are, not by what they look like.
- (id)copyWithZone:(NSZone *)zone { return self; }
- (void)setValue:(CGFloat)v type:(NSTextBlockValueType)type forDimension:(NSTextBlockDimension)d {
  if (d >= 0 && d < 6) _dimensions[d] = length_of(v, type);
}
- (CGFloat)valueForDimension:(NSTextBlockDimension)d { return d >= 0 && d < 6 ? _dimensions[d].value : 0; }
- (NSTextBlockValueType)valueTypeForDimension:(NSTextBlockDimension)d { return d >= 0 && d < 6 ? _dimensions[d].type : 0; }
// The width of what is in it. UNDOCUMENTED: that it is the same as the dimension NSTextBlockDimensionWidth.
- (void)setContentWidth:(CGFloat)v type:(NSTextBlockValueType)type { _content = _dimensions[NSTextBlockDimensionWidth] = length_of(v, type); }
- (CGFloat)contentWidth { return _content.value; }
- (NSTextBlockValueType)contentWidthValueType { return _content.type; }
- (void)setWidth:(CGFloat)v type:(NSTextBlockValueType)type forLayer:(NSTextBlockLayer)layer rectEdge:(CGRectEdge)edge {
  if (layer >= NSTextBlockLayerPadding && layer <= NSTextBlockLayerMargin && (int)edge >= 0 && (int)edge < 4) _layers[layer + 1][edge] = length_of(v, type);
}
- (void)setWidth:(CGFloat)v type:(NSTextBlockValueType)type forLayer:(NSTextBlockLayer)layer {
  for (int e = 0; e < 4; e++) [self setWidth:v type:type forLayer:layer rectEdge:(CGRectEdge)e];
}
- (CGFloat)widthForLayer:(NSTextBlockLayer)layer rectEdge:(CGRectEdge)edge {
  return layer >= NSTextBlockLayerPadding && layer <= NSTextBlockLayerMargin && (int)edge >= 0 && (int)edge < 4 ? _layers[layer + 1][edge].value : 0;
}
- (NSTextBlockValueType)widthValueTypeForLayer:(NSTextBlockLayer)layer rectEdge:(CGRectEdge)edge {
  return layer >= NSTextBlockLayerPadding && layer <= NSTextBlockLayerMargin && (int)edge >= 0 && (int)edge < 4 ? _layers[layer + 1][edge].type : 0;
}
- (void)setBorderColor:(UIColor *)color rectEdge:(CGRectEdge)edge { if ((int)edge >= 0 && (int)edge < 4) _colors[edge] = color; }
- (void)setBorderColor:(UIColor *)color { for (int e = 0; e < 4; e++) _colors[e] = color; }
- (UIColor *)borderColorForRectEdge:(CGRectEdge)edge { return (int)edge >= 0 && (int)edge < 4 ? _colors[edge] : nil; }
@end

@implementation NSTextTable
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _numberOfColumns = [c decodeIntegerForKey:@"apxColumns"], _layoutAlgorithm = [c decodeIntegerForKey:@"apxAlgorithm"];
    _collapsesBorders = [c decodeBoolForKey:@"apxCollapses"], _hidesEmptyCells = [c decodeBoolForKey:@"apxHidesEmpty"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeInteger:_numberOfColumns forKey:@"apxColumns"], [c encodeInteger:_layoutAlgorithm forKey:@"apxAlgorithm"];
  [c encodeBool:_collapsesBorders forKey:@"apxCollapses"], [c encodeBool:_hidesEmptyCells forKey:@"apxHidesEmpty"];
}
@end

@implementation NSTextTableBlock
- (instancetype)initWithTable:(NSTextTable *)table startingRow:(NSInteger)row rowSpan:(NSInteger)rows startingColumn:(NSInteger)column columnSpan:(NSInteger)columns {
  if (!table) [NSException raise:NSInvalidArgumentException format:@"Invalid parameter not satisfying: table != nil"];
  if ((self = [super init])) _table = table, _startingRow = row, _rowSpan = rows, _startingColumn = column, _columnSpan = columns;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _table = [c decodeObjectOfClass:NSTextTable.class forKey:@"apxTable"];
    if (!_table) return nil;
    _startingRow = [c decodeIntegerForKey:@"apxRow"], _rowSpan = [c decodeIntegerForKey:@"apxRowSpan"];
    _startingColumn = [c decodeIntegerForKey:@"apxColumn"], _columnSpan = [c decodeIntegerForKey:@"apxColumnSpan"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeObject:_table forKey:@"apxTable"];
  [c encodeInteger:_startingRow forKey:@"apxRow"], [c encodeInteger:_rowSpan forKey:@"apxRowSpan"];
  [c encodeInteger:_startingColumn forKey:@"apxColumn"], [c encodeInteger:_columnSpan forKey:@"apxColumnSpan"];
}
@end
