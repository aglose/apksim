// The layers with a picture of their own. What they draw goes straight into the frame, not through a backing store.
#import "QuartzCore_Private.h"
#import <UIKit/UIGraphics.h>
#import <UIKit/UIColor.h>
#include "../UIKit/gfx/ApxTextLayout.h"
#include <math.h>
#include <stdlib.h>

#define CHANGE(self, key, code)                        \
  do {                                                 \
    id<CAAction> action_ = ApxLayerWillChange(self, key); \
    code;                                              \
    ApxLayerDidChange(self, key, action_);             \
  } while (0)
#define NUMBER(type, name, Name)                         \
  -(type)name {                                          \
    return _##name;                                      \
  }                                                      \
  -(void)set##Name : (type)value {                       \
    if (_##name == value) return;                        \
    CHANGE(self, @ #name, _##name = value);              \
  }
#define COPIED(type, name, Name)                         \
  -(type)name {                                          \
    return _##name;                                      \
  }                                                      \
  -(void)set##Name : (type)value {                       \
    CHANGE(self, @ #name, _##name = [value copy]);       \
  }
#define COLOR(name, Name)                                                                       \
  -(CGColorRef)name {                                                                           \
    return _##name;                                                                             \
  }                                                                                             \
  -(void)set##Name : (CGColorRef)value {                                                        \
    if (_##name == value) return;                                                               \
    CHANGE(self, @ #name, CGColorRef old = _##name; _##name = CGColorRetain(value); CGColorRelease(old)); \
  }

static void setAlphaColor(cairo_t *cr, CGColorRef color, double alpha) {
  CGFloat c[4] = {0, 0, 0, 0};
  if (color) ApxCGColorGetRGBA(color, c);
  cairo_set_source_rgba(cr, c[0], c[1], c[2], c[3] * alpha);
}

// ---- CAShapeLayer ----
CAShapeLayerFillRule const kCAFillRuleNonZero = @"non-zero", kCAFillRuleEvenOdd = @"even-odd";
CAShapeLayerLineJoin const kCALineJoinMiter = @"miter", kCALineJoinRound = @"round", kCALineJoinBevel = @"bevel";
CAShapeLayerLineCap const kCALineCapButt = @"butt", kCALineCapRound = @"round", kCALineCapSquare = @"square";

@implementation CAShapeLayer {
  CGPathRef _path;
  CGColorRef _fillColor, _strokeColor;
  CGFloat _strokeStart, _strokeEnd, _lineWidth, _miterLimit, _lineDashPhase;
  NSString *_fillRule, *_lineCap, *_lineJoin;
  NSArray<NSNumber *> *_lineDashPattern;
}
- (instancetype)init {
  if ((self = [super init])) {
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    _fillColor = CGColorCreate(space, (CGFloat[]){0, 0, 0, 1});
    CGColorSpaceRelease(space);
    _strokeEnd = _lineWidth = 1;
    _miterLimit = 10;
    _fillRule = kCAFillRuleNonZero;
    _lineCap = kCALineCapButt;
    _lineJoin = kCALineJoinMiter;
  }
  return self;
}
- (instancetype)initWithLayer:(id)layer {
  if ((self = [super initWithLayer:layer]) && [layer isKindOfClass:[CAShapeLayer class]]) {
    CAShapeLayer *o = layer;
    _path = CGPathRetain(o->_path);
    _fillColor = CGColorRetain(o->_fillColor);
    _strokeColor = CGColorRetain(o->_strokeColor);
    _strokeStart = o->_strokeStart;
    _strokeEnd = o->_strokeEnd;
    _lineWidth = o->_lineWidth;
    _miterLimit = o->_miterLimit;
    _lineDashPhase = o->_lineDashPhase;
    _fillRule = o->_fillRule;
    _lineCap = o->_lineCap;
    _lineJoin = o->_lineJoin;
    _lineDashPattern = o->_lineDashPattern;
  }
  return self;
}
- (void)dealloc {
  CGPathRelease(_path);
  CGColorRelease(_fillColor);
  CGColorRelease(_strokeColor);
}
- (CGPathRef)path {
  return _path;
}
- (void)setPath:(CGPathRef)path {
  if (path == _path && !path) return;
  CGPathRef copy = path ? CGPathCreateCopy(path) : NULL, old = _path;
  CHANGE(self, @"path", _path = copy);
  CGPathRelease(old);
}
COLOR(fillColor, FillColor)
COLOR(strokeColor, StrokeColor)
NUMBER(CGFloat, strokeStart, StrokeStart)
NUMBER(CGFloat, strokeEnd, StrokeEnd)
NUMBER(CGFloat, lineWidth, LineWidth)
NUMBER(CGFloat, miterLimit, MiterLimit)
NUMBER(CGFloat, lineDashPhase, LineDashPhase)
COPIED(NSString *, fillRule, FillRule)
COPIED(NSString *, lineCap, LineCap)
COPIED(NSString *, lineJoin, LineJoin)
COPIED(NSArray<NSNumber *> *, lineDashPattern, LineDashPattern)
- (id)valueForKey:(NSString *)key {
  if ([key isEqualToString:@"path"]) return (__bridge id)_path;
  if ([key isEqualToString:@"fillColor"]) return (__bridge id)_fillColor;
  if ([key isEqualToString:@"strokeColor"]) return (__bridge id)_strokeColor;
  return [super valueForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
  if ([key isEqualToString:@"path"]) self.path = (__bridge CGPathRef)value;
  else if ([key isEqualToString:@"fillColor"]) self.fillColor = (__bridge CGColorRef)value;
  else if ([key isEqualToString:@"strokeColor"]) self.strokeColor = (__bridge CGColorRef)value;
  else [super setValue:value forKey:key];
}
- (BOOL)_apxHasOwnContent {
  return _path != NULL;
}
- (CGRect)_apxContentReach {
  if (!_path) return self.bounds;
  double line = 0;
  if (_strokeColor && _lineWidth > 0)
    line = _lineWidth * ([_lineJoin isEqualToString:kCALineJoinMiter] ? fmax(2, _miterLimit) : 2) / 2;
  return CGRectUnion(self.bounds, CGRectInset(CGPathGetBoundingBox(_path), -line, -line));
}
// Leaves in cr only the part of its path between two fractions of its length.
static void trimPath(cairo_t *cr, double from, double to) {
  cairo_path_t *flat = cairo_copy_path_flat(cr);
  double total = 0, x = 0, y = 0, sx = 0, sy = 0;
  for (int pass = 0; pass < 2; pass++) {
    double at = 0, a = from * total, b = to * total;
    BOOL open = NO;
    if (pass) cairo_new_path(cr);
    for (int i = 0; i < flat->num_data; i += flat->data[i].header.length) {
      cairo_path_data_t *d = &flat->data[i];
      double nx = sx, ny = sy;
      if (d->header.type == CAIRO_PATH_MOVE_TO) {
        x = sx = d[1].point.x;
        y = sy = d[1].point.y;
        open = NO;
        continue;
      }
      if (d->header.type == CAIRO_PATH_LINE_TO) {
        nx = d[1].point.x;
        ny = d[1].point.y;
      }
      double len = hypot(nx - x, ny - y);
      if (!pass) {
        total += len;
      } else if (len > 0 && at + len > a && at < b) {
        double s = fmax(0, (a - at) / len), e = fmin(1, (b - at) / len);
        if (!open) cairo_move_to(cr, x + (nx - x) * s, y + (ny - y) * s);
        cairo_line_to(cr, x + (nx - x) * e, y + (ny - y) * e);
        open = YES;
      }
      at += len;
      x = nx;
      y = ny;
    }
  }
  cairo_path_destroy(flat);
}
- (void)_apxDrawContentInCairo:(cairo_t *)cr alpha:(double)alpha {
  if (!_path) return;
  cairo_new_path(cr);
  ApxCairoAddPath(cr, _path);
  if (_fillColor && CGColorGetAlpha(_fillColor) > 0) {
    cairo_set_fill_rule(cr, [_fillRule isEqualToString:kCAFillRuleEvenOdd] ? CAIRO_FILL_RULE_EVEN_ODD
                                                                           : CAIRO_FILL_RULE_WINDING);
    setAlphaColor(cr, _fillColor, alpha);
    cairo_fill_preserve(cr);
    cairo_set_fill_rule(cr, CAIRO_FILL_RULE_WINDING);
  }
  double from = fmax(0, _strokeStart), to = fmin(1, _strokeEnd);
  if (_strokeColor && _lineWidth > 0 && CGColorGetAlpha(_strokeColor) > 0 && to > from) {
    if (from > 0 || to < 1) trimPath(cr, from, to);
    cairo_set_line_width(cr, _lineWidth);
    cairo_set_line_cap(cr, [_lineCap isEqualToString:kCALineCapRound]    ? 1
                           : [_lineCap isEqualToString:kCALineCapSquare] ? 2
                                                                         : 0);
    cairo_set_line_join(cr, [_lineJoin isEqualToString:kCALineJoinRound]   ? 1
                            : [_lineJoin isEqualToString:kCALineJoinBevel] ? 2
                                                                           : 0);
    cairo_set_miter_limit(cr, _miterLimit);
    int n = (int)MIN(_lineDashPattern.count, 32u);
    double dash[32], sum = 0;
    for (int i = 0; i < n; i++) sum += dash[i] = fmax(0, _lineDashPattern[i].doubleValue);
    cairo_set_dash(cr, dash, sum > 0 ? n : 0, _lineDashPhase);
    setAlphaColor(cr, _strokeColor, alpha);
    cairo_stroke(cr);
    cairo_set_dash(cr, dash, 0, 0);
  }
  cairo_new_path(cr);
}
@end

// ---- CAGradientLayer ----
CAGradientLayerType const kCAGradientLayerAxial = @"axial", kCAGradientLayerRadial = @"radial",
                          kCAGradientLayerConic = @"conic";
@implementation CAGradientLayer {
  NSArray *_colors;
  NSArray<NSNumber *> *_locations;
  CGPoint _startPoint, _endPoint;
  NSString *_type;
}
- (instancetype)init {
  if ((self = [super init])) {
    _startPoint = CGPointMake(0.5, 0);
    _endPoint = CGPointMake(0.5, 1);
    _type = kCAGradientLayerAxial;
  }
  return self;
}
- (instancetype)initWithLayer:(id)layer {
  if ((self = [super initWithLayer:layer]) && [layer isKindOfClass:[CAGradientLayer class]]) {
    CAGradientLayer *o = layer;
    _colors = o->_colors;
    _locations = o->_locations;
    _startPoint = o->_startPoint;
    _endPoint = o->_endPoint;
    _type = o->_type;
  }
  return self;
}
COPIED(NSArray *, colors, Colors)
COPIED(NSArray<NSNumber *> *, locations, Locations)
COPIED(NSString *, type, Type)
- (CGPoint)startPoint {
  return _startPoint;
}
- (void)setStartPoint:(CGPoint)p {
  if (!CGPointEqualToPoint(p, _startPoint)) CHANGE(self, @"startPoint", _startPoint = p);
}
- (CGPoint)endPoint {
  return _endPoint;
}
- (void)setEndPoint:(CGPoint)p {
  if (!CGPointEqualToPoint(p, _endPoint)) CHANGE(self, @"endPoint", _endPoint = p);
}
- (BOOL)_apxHasOwnContent {
  return _colors.count > 0;
}
// Where a stop is: as given, or evenly spread, and never before the one that precedes it.
- (double)_apxPlaceOf:(NSUInteger)i after:(double)last {
  NSUInteger n = _colors.count;
  double at = i < _locations.count ? _locations[i].doubleValue : n > 1 ? (double)i / (n - 1) : 0;
  return fmin(1, fmax(last, at));
}
// The colours go round the start point, clockwise from the direction of the end point: thin wedges of one colour each,
// in the unit square.
- (void)_apxDrawConeInCairo:(cairo_t *)cr alpha:(double)alpha {
  enum { STEPS = 360 };
  NSUInteger n = _colors.count, next = 0;
  double from = atan2(_endPoint.y - _startPoint.y, _endPoint.x - _startPoint.x);
  double far = 2 * (2 + fabs(_startPoint.x) + fabs(_startPoint.y)), at[2] = {0, 0};
  CGFloat c[2][4] = {{0}};
  cairo_rectangle(cr, 0, 0, 1, 1);
  cairo_clip(cr);
  cairo_set_antialias(cr, CAIRO_ANTIALIAS_NONE);  // so that no seam shows between two of them
  for (int i = 0; i < STEPS; i++) {
    double t = (i + 0.5) / STEPS;
    while (next < n && (!next || at[1] < t)) {
      at[0] = at[1];
      memcpy(c[0], c[1], sizeof c[0]);
      at[1] = [self _apxPlaceOf:next after:at[0]];
      ApxCGColorGetRGBA((__bridge CGColorRef)_colors[next], c[1]);
      if (!next++) memcpy(c[0], c[1], sizeof c[0]);
    }
    double f = at[1] > at[0] ? fmin(1, (t - at[0]) / (at[1] - at[0])) : 1, a = c[0][3] + (c[1][3] - c[0][3]) * f, q[3];
    for (int j = 0; j < 3; j++) q[j] = (c[0][j] * c[0][3] * (1 - f) + c[1][j] * c[1][3] * f) / (a > 0 ? a : 1);
    cairo_set_source_rgba(cr, q[0], q[1], q[2], a * alpha);
    cairo_new_path(cr);
    cairo_move_to(cr, _startPoint.x, _startPoint.y);
    for (int side = 0; side < 2; side++) {
      double angle = from + 2 * M_PI * (i + side) / STEPS;
      cairo_line_to(cr, _startPoint.x + far * cos(angle), _startPoint.y + far * sin(angle));
    }
    cairo_fill(cr);
  }
  cairo_new_path(cr);
}
- (void)_apxDrawContentInCairo:(cairo_t *)cr alpha:(double)alpha {
  NSUInteger n = _colors.count;
  if (!n) return;
  CGRect b = _v.bounds;
  if (b.size.width <= 0 || b.size.height <= 0) return;
  // The unit square is stretched over the bounds, and the gradient with it.
  cairo_translate(cr, b.origin.x, b.origin.y);
  cairo_scale(cr, b.size.width, b.size.height);
  cairo_pattern_t *g;
  CGPoint s = _startPoint, e = _endPoint;
  BOOL radial = [_type isEqualToString:kCAGradientLayerRadial];
  if ([_type isEqualToString:kCAGradientLayerConic]) {
    [self _apxDrawConeInCairo:cr alpha:alpha];
    return;
  }
  if (radial) {
    double rx = fabs(e.x - s.x), ry = fabs(e.y - s.y);
    if (rx <= 0) rx = 1e-6;
    if (ry <= 0) ry = 1e-6;
    g = cairo_pattern_create_radial(0, 0, 0, 0, 0, 1);
    cairo_matrix_t m;
    cairo_matrix_init(&m, 1 / rx, 0, 0, 1 / ry, -s.x / rx, -s.y / ry);
    cairo_pattern_set_matrix(g, &m);
  } else {
    g = cairo_pattern_create_linear(s.x, s.y, e.x, e.y);
  }
  // Stops are blended premultiplied: between a colour and clear, cairo needs help to keep the hue.
  double at[2] = {0, 0};
  CGFloat c[2][4];
  for (NSUInteger i = 0; i < n; i++) {
    at[1] = [self _apxPlaceOf:i after:at[0]];
    ApxCGColorGetRGBA((__bridge CGColorRef)_colors[i], c[1]);
    c[1][3] *= alpha;
    if (i && c[0][3] != c[1][3]) {
      for (int k = 1; k < 8; k++) {
        double f = k / 8.0, a = c[0][3] + (c[1][3] - c[0][3]) * f, q[3];
        for (int j = 0; j < 3; j++) q[j] = (c[0][j] * c[0][3] * (1 - f) + c[1][j] * c[1][3] * f) / (a > 0 ? a : 1);
        cairo_pattern_add_color_stop_rgba(g, at[0] + (at[1] - at[0]) * f, q[0], q[1], q[2], a);
      }
    }
    cairo_pattern_add_color_stop_rgba(g, at[1], c[1][0], c[1][1], c[1][2], c[1][3]);
    at[0] = at[1];
    memcpy(c[0], c[1], sizeof c[0]);
  }
  cairo_pattern_set_extend(g, CAIRO_EXTEND_PAD);
  cairo_set_source(cr, g);
  cairo_pattern_destroy(g);
  cairo_rectangle(cr, 0, 0, 1, 1);
  cairo_fill(cr);
}
@end

// ---- CATextLayer ----
CATextLayerTruncationMode const kCATruncationNone = @"none", kCATruncationStart = @"start", kCATruncationEnd = @"end",
                                kCATruncationMiddle = @"middle";
CATextLayerAlignmentMode const kCAAlignmentNatural = @"natural", kCAAlignmentLeft = @"left",
                               kCAAlignmentRight = @"right", kCAAlignmentCenter = @"center",
                               kCAAlignmentJustified = @"justified";
@implementation CATextLayer {
  id _string, _font;
  CGFloat _fontSize;
  CGColorRef _foregroundColor;
  BOOL _wrapped;
  NSString *_truncationMode, *_alignmentMode;
  ApxTextLayout *_layout;
}
@synthesize allowsFontSubpixelQuantization = _quantized;
- (instancetype)init {
  if ((self = [super init])) {
    _fontSize = 36;
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    _foregroundColor = CGColorCreate(space, (CGFloat[]){1, 1, 1, 1});
    CGColorSpaceRelease(space);
    _truncationMode = kCATruncationNone;
    _alignmentMode = kCAAlignmentNatural;
  }
  return self;
}
- (instancetype)initWithLayer:(id)layer {
  if ((self = [super initWithLayer:layer]) && [layer isKindOfClass:[CATextLayer class]]) {
    CATextLayer *o = layer;
    _string = o->_string;
    _font = o->_font;
    _fontSize = o->_fontSize;
    _foregroundColor = CGColorRetain(o->_foregroundColor);
    _wrapped = o->_wrapped;
    _truncationMode = o->_truncationMode;
    _alignmentMode = o->_alignmentMode;
  }
  return self;
}
- (void)dealloc {
  CGColorRelease(_foregroundColor);
}
- (id)string {
  return _string;
}
- (void)setString:(id)string {
  CHANGE(self, @"string", _string = [string copy]; _layout = nil);
}
- (CFTypeRef)font {
  return (__bridge CFTypeRef)_font;
}
- (void)setFont:(CFTypeRef)font {
  CHANGE(self, @"font", _font = (__bridge id)font; _layout = nil);
}
- (CGFloat)fontSize {
  return _fontSize;
}
- (void)setFontSize:(CGFloat)size {
  if (size != _fontSize) CHANGE(self, @"fontSize", _fontSize = size; _layout = nil);
}
- (CGColorRef)foregroundColor {
  return _foregroundColor;
}
- (void)setForegroundColor:(CGColorRef)c {
  if (c == _foregroundColor) return;
  CGColorRef old = _foregroundColor;
  CHANGE(self, @"foregroundColor", _foregroundColor = CGColorRetain(c); _layout = nil);
  CGColorRelease(old);
}
- (BOOL)isWrapped {
  return _wrapped;
}
- (void)setWrapped:(BOOL)wrapped {
  CHANGE(self, @"wrapped", _wrapped = wrapped; _layout = nil);
}
- (NSString *)truncationMode {
  return _truncationMode;
}
- (void)setTruncationMode:(NSString *)mode {
  CHANGE(self, @"truncationMode", _truncationMode = [mode copy]; _layout = nil);
}
- (NSString *)alignmentMode {
  return _alignmentMode;
}
- (void)setAlignmentMode:(NSString *)mode {
  CHANGE(self, @"alignmentMode", _alignmentMode = [mode copy]; _layout = nil);
}
- (id)valueForKey:(NSString *)key {
  return [key isEqualToString:@"foregroundColor"] ? (__bridge id)_foregroundColor : [super valueForKey:key];
}
- (void)setValue:(id)value forKey:(NSString *)key {
  if ([key isEqualToString:@"foregroundColor"]) self.foregroundColor = (__bridge CGColorRef)value;
  else [super setValue:value forKey:key];
}
- (UIFont *)_apxFont {
  if ([_font isKindOfClass:[UIFont class]]) return [(UIFont *)_font fontWithSize:_fontSize];
  NSString *name = [_font isKindOfClass:[NSString class]] ? _font : nil;
  return (name ? [UIFont fontWithName:name size:_fontSize] : nil) ?: [UIFont fontWithName:@"Helvetica" size:_fontSize]
                                                                         ?: [UIFont systemFontOfSize:_fontSize];
}
- (ApxTextLayout *)_apxLayout {
  CGSize size = CGSizeMake(_wrapped || ![_truncationMode isEqualToString:kCATruncationNone] ||
                                   ![_alignmentMode isEqualToString:kCAAlignmentNatural]
                               ? _v.bounds.size.width
                               : CGFLOAT_MAX,
                           CGFLOAT_MAX);
  if (_layout) {
    if (_layout.size.width != size.width) _layout.size = size;
    return _layout;
  }
  NSAttributedString *text = _string;
  NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
  style.alignment = [_alignmentMode isEqualToString:kCAAlignmentRight]    ? NSTextAlignmentRight
                    : [_alignmentMode isEqualToString:kCAAlignmentCenter] ? NSTextAlignmentCenter
                                                                          : NSTextAlignmentNatural;
  if ([text isKindOfClass:[NSAttributedString class]]) {  // brings its fonts and colours, but not where it stands
    NSMutableAttributedString *placed = [text mutableCopy];
    [text enumerateAttribute:NSParagraphStyleAttributeName inRange:NSMakeRange(0, text.length) options:0
                  usingBlock:^(id own, NSRange r, BOOL *stop) {
                    if (!own) [placed addAttribute:NSParagraphStyleAttributeName value:style range:r];
                  }];
    text = placed;
  } else {
    text = [[NSAttributedString alloc] initWithString:_string ? [_string description] : @""
                                           attributes:@{
                                             NSFontAttributeName : [self _apxFont],
                                             NSForegroundColorAttributeName : _foregroundColor
                                                 ? [UIColor colorWithCGColor:_foregroundColor]
                                                 : [UIColor clearColor],
                                             NSParagraphStyleAttributeName : style
                                           }];
  }
  _layout = [[ApxTextLayout alloc] initWithAttributedString:text size:size];
  if (!_wrapped) _layout.maximumNumberOfLines = 1;
  _layout.truncation = [_truncationMode isEqualToString:kCATruncationEnd]      ? NSLineBreakByTruncatingTail
                       : [_truncationMode isEqualToString:kCATruncationStart]  ? NSLineBreakByTruncatingHead
                       : [_truncationMode isEqualToString:kCATruncationMiddle] ? NSLineBreakByTruncatingMiddle
                                                                               : NSLineBreakByWordWrapping;
  return _layout;
}
- (CGSize)preferredFrameSize {
  if (!_string) return CGSizeZero;
  CGSize s = [self _apxLayout].usedSize;
  return CGSizeMake(ceil(s.width), ceil(s.height));
}
- (BOOL)_apxHasOwnContent {
  return _string != nil;
}
- (void)_apxDrawContentInCairo:(cairo_t *)cr alpha:(double)alpha {
  if (!_string) return;
  cairo_rectangle(cr, _v.bounds.origin.x, _v.bounds.origin.y, _v.bounds.size.width, _v.bounds.size.height);
  cairo_clip(cr);
  if (alpha < 1) cairo_push_group(cr);
  CGContextRef ctx = ApxCGContextCreateWithCairo(cr, _v.contentsScale);
  UIGraphicsPushContext(ctx);
  [[self _apxLayout] drawAtPoint:_v.bounds.origin];
  UIGraphicsPopContext();
  CGContextRelease(ctx);
  if (alpha < 1) {
    cairo_pop_group_to_source(cr);
    cairo_paint_with_alpha(cr, alpha);
  }
}
@end

// ---- CAReplicatorLayer: the renderer draws the sublayers once per instance ----
@implementation CAReplicatorLayer {
  NSInteger _instanceCount;
  double _instanceDelay;
  CATransform3D _instanceTransform;
  CGColorRef _instanceColor;
  float _instanceRedOffset, _instanceGreenOffset, _instanceBlueOffset, _instanceAlphaOffset;
}
@synthesize preservesDepth = _preservesDepth;
- (instancetype)init {
  if ((self = [super init])) {
    _instanceCount = 1;
    _instanceTransform = CATransform3DIdentity;
  }
  return self;
}
- (instancetype)initWithLayer:(id)layer {
  if ((self = [super initWithLayer:layer]) && [layer isKindOfClass:[CAReplicatorLayer class]]) {
    CAReplicatorLayer *o = layer;
    _instanceCount = o->_instanceCount;
    _instanceDelay = o->_instanceDelay;
    _instanceTransform = o->_instanceTransform;
    _instanceColor = CGColorRetain(o->_instanceColor);
    _instanceRedOffset = o->_instanceRedOffset, _instanceGreenOffset = o->_instanceGreenOffset;
    _instanceBlueOffset = o->_instanceBlueOffset, _instanceAlphaOffset = o->_instanceAlphaOffset;
  }
  return self;
}
- (void)dealloc {
  CGColorRelease(_instanceColor);
}
NUMBER(NSInteger, instanceCount, InstanceCount)
NUMBER(CFTimeInterval, instanceDelay, InstanceDelay)
NUMBER(float, instanceAlphaOffset, InstanceAlphaOffset)
- (CATransform3D)instanceTransform {
  return _instanceTransform;
}
- (void)setInstanceTransform:(CATransform3D)t {
  CHANGE(self, @"instanceTransform", _instanceTransform = t);
}
- (CGColorRef)instanceColor {
  return _instanceColor;
}
- (void)setInstanceColor:(CGColorRef)c {
  CGColorRef old = _instanceColor;
  CHANGE(self, @"instanceColor", _instanceColor = CGColorRetain(c));
  CGColorRelease(old);
}
NUMBER(float, instanceRedOffset, InstanceRedOffset)
NUMBER(float, instanceGreenOffset, InstanceGreenOffset)
NUMBER(float, instanceBlueOffset, InstanceBlueOffset)
@end

// ---- CAScrollLayer ----
CAScrollLayerScrollMode const kCAScrollNone = @"none", kCAScrollVertically = @"vertically",
                              kCAScrollHorizontally = @"horizontally", kCAScrollBoth = @"both";
@implementation CAScrollLayer
@synthesize scrollMode = _scrollMode;
- (void)scrollToPoint:(CGPoint)p {
  NSString *mode = _scrollMode ?: kCAScrollBoth;
  CGRect b = self.bounds;
  if ([mode isEqualToString:kCAScrollBoth] || [mode isEqualToString:kCAScrollHorizontally]) b.origin.x = p.x;
  if ([mode isEqualToString:kCAScrollBoth] || [mode isEqualToString:kCAScrollVertically]) b.origin.y = p.y;
  self.bounds = b;
}
- (void)scrollToRect:(CGRect)r {
  CGRect b = self.bounds;
  CGPoint p = b.origin;
  if (CGRectGetMaxX(r) > CGRectGetMaxX(b)) p.x = CGRectGetMaxX(r) - b.size.width;
  if (r.origin.x < p.x) p.x = r.origin.x;
  if (CGRectGetMaxY(r) > CGRectGetMaxY(b)) p.y = CGRectGetMaxY(r) - b.size.height;
  if (r.origin.y < p.y) p.y = r.origin.y;
  [self scrollToPoint:p];
}
@end

@implementation CATransformLayer
@end

@implementation CATiledLayer
@synthesize levelsOfDetail = _levels, levelsOfDetailBias = _bias, tileSize = _tileSize;
+ (CFTimeInterval)fadeDuration {
  return 0.25;
}
- (instancetype)init {
  if ((self = [super init])) {
    _levels = 1;
    _tileSize = CGSizeMake(256, 256);
  }
  return self;
}
@end

// ---- Beside another layer its reflections, blurred: SwiftUI's backgroundExtensionEffect ----
@interface ApxEchoLayer : CALayer
@end
@implementation ApxEchoLayer {
  __weak CALayer *_source;
  UIEdgeInsets _room;  // how far they reach at each side of the bounds, which are as large as the source
}
static const double kEchoBlur = 20;  // UNDOCUMENTED: how much
- (instancetype)initWithLayer:(id)layer {
  if ((self = [super initWithLayer:layer]) && [layer isKindOfClass:[ApxEchoLayer class]]) {
    _source = ((ApxEchoLayer *)layer)->_source;
    _room = ((ApxEchoLayer *)layer)->_room;
  }
  return self;
}
- (BOOL)_apxHasOwnContent { return _source != nil; }
- (CGRect)_apxContentReach { return CGRectMake(-_room.left, -_room.top, _v.bounds.size.width + _room.left + _room.right, _v.bounds.size.height + _room.top + _room.bottom); }
// What the other one shows now, whatever is animated in it, but not where it is or how it is turned.
- (void)_apxDrawContentInCairo:(cairo_t *)cr alpha:(double)alpha {
  static _Thread_local int depth;
  CALayer *source = _source;
  double w = _v.bounds.size.width, h = _v.bounds.size.height, more = 3 * kEchoBlur;
  if (!source || depth > 3 || w <= 0 || h <= 0) return;  // one that is in its own picture would have no end
  CGRect all = [self _apxContentReach];
  if (CGRectEqualToRect(all, _v.bounds)) return;
  cairo_matrix_t m;
  cairo_get_matrix(cr, &m);
  // Small, which nobody sees in a blur, and with as much around as the blur reaches: it has no edge of its own then.
  double scale = fmin(sqrt(fabs(m.xx * m.yy - m.xy * m.yx)) / 4, 2048 / (fmax(all.size.width, all.size.height) + 2 * more));
  CGRect made = CGRectInset(all, -more, -more);
  cairo_surface_t *s = cairo_image_surface_create(CAIRO_FORMAT_ARGB32, (int)ceil(made.size.width * scale), (int)ceil(made.size.height * scale));
  cairo_t *c = cairo_create(s);
  cairo_scale(c, scale, scale);
  cairo_translate(c, -made.origin.x, -made.origin.y);
  depth++;
  for (int y = (int)floor(CGRectGetMinY(made) / h); y * h < CGRectGetMaxY(made); y++) {
    for (int x = (int)floor(CGRectGetMinX(made) / w); x * w < CGRectGetMaxX(made); x++) {
      if (abs(x) > 8 || abs(y) > 8) continue;  // of a view that is all but a line
      cairo_save(c);
      cairo_translate(c, (x + (x & 1)) * w, (y + (y & 1)) * h);
      cairo_scale(c, x & 1 ? -1 : 1, y & 1 ? -1 : 1);
      cairo_rectangle(c, 0, 0, w, h);
      cairo_clip(c);
      ApxCARenderLayer(source, c, YES, NO);
      cairo_restore(c);
    }
  }
  depth--;
  cairo_destroy(c);
  ApxBlurColors(s, kEchoBlur * scale);
  cairo_save(cr);
  cairo_new_path(cr);
  cairo_rectangle(cr, all.origin.x, all.origin.y, all.size.width, all.size.height);
  cairo_rectangle(cr, 0, 0, w, h);
  cairo_set_fill_rule(cr, CAIRO_FILL_RULE_EVEN_ODD);
  cairo_clip(cr);
  cairo_translate(cr, made.origin.x, made.origin.y);
  cairo_scale(cr, 1 / scale, 1 / scale);
  cairo_set_source_surface(cr, s, 0, 0);
  cairo_paint_with_alpha(cr, alpha);
  cairo_restore(cr);
  cairo_surface_destroy(s);
}
void ApxCAEchoOf(ApxEchoLayer *echo, CALayer *source, UIEdgeInsets room) {
  echo->_source = source;
  echo->_room = room;
  [echo setNeedsLayout];  // for a frame
}
@end
