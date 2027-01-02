// The tools. Which widths there are is undocumented: ours.
#import "PencilKit_Private.h"

UIColor *apx_ink_turned(UIColor *color);

@implementation PKTool
- (instancetype)_initApx { return [super init]; }
- (id)copyWithZone:(NSZone *)zone { return self; }
@end

typedef struct { __unsafe_unretained NSString *type; double low, normal, high; } Width;
static Width widthOf(PKInkType type) {
  Width all[] = {{PKInkTypePen, 1, 3, 25}, {PKInkTypePencil, 1.5, 3, 16}, {PKInkTypeMarker, 2.5, 14, 25}, {PKInkTypeMonoline, 1, 3, 25},
                 {PKInkTypeFountainPen, 1.5, 5, 25}, {PKInkTypeWatercolor, 10, 30, 60}, {PKInkTypeCrayon, 8, 16, 50}, {PKInkTypeReed, 1.5, 6, 25}};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
    if ([all[i].type isEqual:type]) return all[i];
  }
  return all[0];
}
@implementation PKInkingTool
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color width:(CGFloat)width azimuth:(CGFloat)angle {
  if ((self = [super _initApx])) {
    Width w = widthOf(type);
    _ink = [[PKInk alloc] initWithInkType:type color:color ?: UIColor.blackColor];
    _width = fmin(w.high, fmax(w.low, width));
    _azimuth = angle;
  }
  return self;
}
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color width:(CGFloat)width {
  BOOL nib = [type isEqual:PKInkTypeFountainPen] || [type isEqual:PKInkTypeReed];
  return [self initWithInkType:type color:color width:width azimuth:nib ? M_PI_4 : 0];
}
- (instancetype)initWithInkType:(PKInkType)type color:(UIColor *)color {
  return [self initWithInkType:type color:color width:widthOf(type).normal];
}
- (instancetype)initWithInk:(PKInk *)ink width:(CGFloat)width { return [self initWithInkType:ink.inkType color:ink.color width:width]; }
- (PKInkType)inkType { return _ink.inkType; }
- (UIColor *)color { return _ink.color; }
- (PKContentVersion)requiredContentVersion { return _ink.requiredContentVersion; }
+ (CGFloat)defaultWidthForInkType:(PKInkType)type { return widthOf(type).normal; }
+ (CGFloat)minimumWidthForInkType:(PKInkType)type { return widthOf(type).low; }
+ (CGFloat)maximumWidthForInkType:(PKInkType)type { return widthOf(type).high; }
+ (UIColor *)convertColor:(UIColor *)color fromUserInterfaceStyle:(UIUserInterfaceStyle)from to:(UIUserInterfaceStyle)to {
  return (from == UIUserInterfaceStyleDark) == (to == UIUserInterfaceStyleDark) ? color : apx_ink_turned(color);
}
- (BOOL)isEqual:(PKInkingTool *)o {
  return [o isKindOfClass:PKInkingTool.class] && [o.ink isEqual:_ink] && o.width == _width && o.azimuth == _azimuth;
}
- (NSUInteger)hash { return _ink.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<PKInkingTool: %p %@ %g>", self, _ink.inkType, _width]; }
@end

@implementation PKEraserTool
- (instancetype)initWithEraserType:(PKEraserType)type width:(CGFloat)width {
  if ((self = [super _initApx])) {
    _eraserType = type;
    _width = fmin([PKEraserTool maximumWidthForEraserType:type], fmax([PKEraserTool minimumWidthForEraserType:type], width));
  }
  return self;
}
- (instancetype)initWithEraserType:(PKEraserType)type { return [self initWithEraserType:type width:[PKEraserTool defaultWidthForEraserType:type]]; }
+ (CGFloat)defaultWidthForEraserType:(PKEraserType)type { return type == PKEraserTypeVector ? 4 : 20; }
+ (CGFloat)minimumWidthForEraserType:(PKEraserType)type { return type == PKEraserTypeVector ? 4 : 5; }
+ (CGFloat)maximumWidthForEraserType:(PKEraserType)type { return type == PKEraserTypeVector ? 4 : 100; }
- (BOOL)isEqual:(PKEraserTool *)o { return [o isKindOfClass:PKEraserTool.class] && o.eraserType == _eraserType && o.width == _width; }
- (NSUInteger)hash { return _eraserType; }
@end

@implementation PKLassoTool
- (instancetype)init { return [super _initApx]; }
- (BOOL)isEqual:(id)o { return [o isKindOfClass:PKLassoTool.class]; }
- (NSUInteger)hash { return 7; }
@end
