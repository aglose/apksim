#import <UIKit/UIBezierPath.h>
#import <UIKit/UIGraphics.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

@implementation UIBezierPath {
  CGMutablePathRef _path;
  CGPathRef _shared;  // what -CGPath last returned: immutable, valid until the path changes
  CGFloat *_dash;
  NSInteger _dashCount;
  CGFloat _dashPhase;
}
- (instancetype)init {
  if ((self = [super init])) {
    _path = CGPathCreateMutable();
    _lineWidth = 1;
    _miterLimit = 10;
    _flatness = 0.6;
  }
  return self;
}
- (void)dealloc {
  CGPathRelease(_path);
  CGPathRelease(_shared);
  free(_dash);
}
- (CGMutablePathRef)_apxEdit {
  CGPathRelease(_shared);
  _shared = NULL;
  return _path;
}
+ (instancetype)bezierPath { return [[self alloc] init]; }
+ (instancetype)bezierPathWithRect:(CGRect)rect {
  UIBezierPath *p = [[self alloc] init];
  CGPathAddRect(p->_path, NULL, rect);
  return p;
}
+ (instancetype)bezierPathWithOvalInRect:(CGRect)rect {
  UIBezierPath *p = [[self alloc] init];
  CGPathAddEllipseInRect(p->_path, NULL, rect);
  return p;
}
+ (instancetype)bezierPathWithRoundedRect:(CGRect)rect cornerRadius:(CGFloat)radius {
  return [self bezierPathWithRoundedRect:rect
                       byRoundingCorners:UIRectCornerAllCorners
                             cornerRadii:CGSizeMake(radius, radius)];
}
+ (instancetype)bezierPathWithRoundedRect:(CGRect)rect
                        byRoundingCorners:(UIRectCorner)corners
                              cornerRadii:(CGSize)radii {
  UIBezierPath *p = [[self alloc] init];
  CGMutablePathRef path = p->_path;
  rect = CGRectStandardize(rect);
  CGFloat r = fmax(0, fmin(radii.width, fmin(rect.size.width, rect.size.height) / 2)), k = r * (1 - 0.5522847498307936);
  CGFloat x0 = CGRectGetMinX(rect), y0 = CGRectGetMinY(rect), x1 = CGRectGetMaxX(rect), y1 = CGRectGetMaxY(rect);
  CGFloat tl = corners & UIRectCornerTopLeft ? r : 0, tr = corners & UIRectCornerTopRight ? r : 0,
          bl = corners & UIRectCornerBottomLeft ? r : 0, br = corners & UIRectCornerBottomRight ? r : 0;
  CGPathMoveToPoint(path, NULL, x0 + tl, y0);
  CGPathAddLineToPoint(path, NULL, x1 - tr, y0);
  if (tr > 0) CGPathAddCurveToPoint(path, NULL, x1 - k, y0, x1, y0 + k, x1, y0 + r);
  CGPathAddLineToPoint(path, NULL, x1, y1 - br);
  if (br > 0) CGPathAddCurveToPoint(path, NULL, x1, y1 - k, x1 - k, y1, x1 - r, y1);
  CGPathAddLineToPoint(path, NULL, x0 + bl, y1);
  if (bl > 0) CGPathAddCurveToPoint(path, NULL, x0 + k, y1, x0, y1 - k, x0, y1 - r);
  CGPathAddLineToPoint(path, NULL, x0, y0 + tl);
  if (tl > 0) CGPathAddCurveToPoint(path, NULL, x0, y0 + k, x0 + k, y0, x0 + r, y0);
  CGPathCloseSubpath(path);
  return p;
}
+ (instancetype)bezierPathWithArcCenter:(CGPoint)center
                                 radius:(CGFloat)radius
                             startAngle:(CGFloat)a
                               endAngle:(CGFloat)b
                              clockwise:(BOOL)clockwise {
  UIBezierPath *p = [[self alloc] init];
  [p addArcWithCenter:center radius:radius startAngle:a endAngle:b clockwise:clockwise];
  return p;
}
+ (instancetype)bezierPathWithCGPath:(CGPathRef)path {
  UIBezierPath *p = [[self alloc] init];
  if (path) CGPathAddPath(p->_path, NULL, path);
  return p;
}
- (CGPathRef)CGPath {
  if (!_shared) _shared = CGPathCreateCopy(_path);
  return (CGPathRef)CFAutorelease(CGPathRetain(_shared));  // apps keep it longer than the bezier path
}
- (void)setCGPath:(CGPathRef)path {
  CGMutablePathRef copy = path ? CGPathCreateMutableCopy(path) : CGPathCreateMutable();
  CGPathRelease([self _apxEdit]);
  _path = copy;
}
- (void)moveToPoint:(CGPoint)p { CGPathMoveToPoint([self _apxEdit], NULL, p.x, p.y); }
- (void)addLineToPoint:(CGPoint)p { CGPathAddLineToPoint([self _apxEdit], NULL, p.x, p.y); }
- (void)addCurveToPoint:(CGPoint)p controlPoint1:(CGPoint)a controlPoint2:(CGPoint)b {
  CGPathAddCurveToPoint([self _apxEdit], NULL, a.x, a.y, b.x, b.y, p.x, p.y);
}
- (void)addQuadCurveToPoint:(CGPoint)p controlPoint:(CGPoint)c {
  CGPathAddQuadCurveToPoint([self _apxEdit], NULL, c.x, c.y, p.x, p.y);
}
- (void)addArcWithCenter:(CGPoint)c
                  radius:(CGFloat)r
              startAngle:(CGFloat)a
                endAngle:(CGFloat)b
               clockwise:(BOOL)clockwise {
  // Clockwise on the screen, where y goes down, is Core Graphics' counterclockwise.
  CGPathAddArc([self _apxEdit], NULL, c.x, c.y, r, a, b, !clockwise);
}
- (void)closePath { CGPathCloseSubpath([self _apxEdit]); }
- (void)removeAllPoints { self.CGPath = NULL; }
- (void)appendPath:(UIBezierPath *)other {
  if (other) CGPathAddPath([self _apxEdit], NULL, other->_path);
}
- (void)applyTransform:(CGAffineTransform)t {
  CGMutablePathRef moved = CGPathCreateMutableCopyByTransformingPath(_path, &t);
  CGPathRelease([self _apxEdit]);
  _path = moved;
}
- (BOOL)isEmpty { return CGPathIsEmpty(_path); }
- (CGRect)bounds { return CGPathGetPathBoundingBox(_path); }
- (CGPoint)currentPoint { return CGPathGetCurrentPoint(_path); }
- (BOOL)containsPoint:(CGPoint)p { return CGPathContainsPoint(_path, NULL, p, _usesEvenOddFillRule); }

typedef struct { int type; CGPoint p[3]; } Piece;
typedef struct { Piece *at; size_t n; } Pieces;
static void collect(void *info, const CGPathElement *e) {
  Pieces *all = info;
  Piece *p = &all->at[all->n++];
  p->type = e->type;
  int n = e->type == kCGPathElementCloseSubpath          ? 0
          : e->type == kCGPathElementAddCurveToPoint     ? 3
          : e->type == kCGPathElementAddQuadCurveToPoint ? 2
                                                         : 1;
  for (int i = 0; i < n; i++) p->p[i] = e->points[i];
}
static void count(void *info, const CGPathElement *e) { ++*(size_t *)info; }

- (UIBezierPath *)bezierPathByReversingPath {
  UIBezierPath *out = [self copy];
  [out removeAllPoints];
  size_t n = 0;
  CGPathApply(_path, &n, count);
  Pieces all = {calloc(n + 1, sizeof(Piece)), 0};
  CGPathApply(_path, &all, collect);
  for (size_t end = n; end > 0;) {  // subpaths from the last, each from its end
    size_t start = end - 1;
    while (start > 0 && all.at[start].type != kCGPathElementMoveToPoint) start--;
    bool closed = false, moved = false;
    for (size_t i = end; i-- > start;) {
      Piece *p = &all.at[i];
      if (p->type == kCGPathElementCloseSubpath) {
        closed = true;
        continue;
      }
      static const int last[] = {0, 0, 1, 2};
      if (!moved) [out moveToPoint:p->p[last[p->type]]], moved = true;
      if (i == start) break;
      CGPoint to = all.at[i - 1].p[last[all.at[i - 1].type]];
      if (p->type == kCGPathElementAddCurveToPoint)
        [out addCurveToPoint:to controlPoint1:p->p[1] controlPoint2:p->p[0]];
      else if (p->type == kCGPathElementAddQuadCurveToPoint) [out addQuadCurveToPoint:to controlPoint:p->p[0]];
      else [out addLineToPoint:to];
    }
    if (closed) [out closePath];
    end = start;
  }
  free(all.at);
  return out;
}

- (void)setLineDash:(const CGFloat *)pattern count:(NSInteger)n phase:(CGFloat)phase {
  free(_dash);
  _dash = NULL;
  _dashCount = pattern && n > 0 ? n : 0;
  _dashPhase = phase;
  if (_dashCount) {
    _dash = malloc(n * sizeof *_dash);
    memcpy(_dash, pattern, n * sizeof *_dash);
  }
}
- (void)getLineDash:(CGFloat *)pattern count:(NSInteger *)n phase:(CGFloat *)phase {
  if (pattern && _dashCount) memcpy(pattern, _dash, _dashCount * sizeof *_dash);
  if (n) *n = _dashCount;
  if (phase) *phase = _dashPhase;
}

- (void)_apxPaint:(CGPathDrawingMode)mode blend:(CGBlendMode)blend alpha:(CGFloat)alpha set:(BOOL)set {
  CGContextRef c = UIGraphicsGetCurrentContext();
  if (!c) return;
  CGContextSaveGState(c);
  if (set) {
    CGContextSetBlendMode(c, blend);
    CGContextSetAlpha(c, alpha);
  }
  if (mode == kCGPathStroke) {
    CGContextSetLineWidth(c, _lineWidth);
    CGContextSetLineCap(c, _lineCapStyle);
    CGContextSetLineJoin(c, _lineJoinStyle);
    CGContextSetMiterLimit(c, _miterLimit);
    CGContextSetLineDash(c, _dashPhase, _dash, _dashCount);
  }
  CGContextBeginPath(c);
  CGContextAddPath(c, _path);
  CGContextDrawPath(c, mode);
  CGContextRestoreGState(c);
}
- (void)fill {
  [self _apxPaint:_usesEvenOddFillRule ? kCGPathEOFill : kCGPathFill blend:kCGBlendModeNormal alpha:1 set:NO];
}
- (void)stroke { [self _apxPaint:kCGPathStroke blend:kCGBlendModeNormal alpha:1 set:NO]; }
- (void)fillWithBlendMode:(CGBlendMode)mode alpha:(CGFloat)alpha {
  [self _apxPaint:_usesEvenOddFillRule ? kCGPathEOFill : kCGPathFill blend:mode alpha:alpha set:YES];
}
- (void)strokeWithBlendMode:(CGBlendMode)mode alpha:(CGFloat)alpha {
  [self _apxPaint:kCGPathStroke blend:mode alpha:alpha set:YES];
}
- (void)addClip {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGContextBeginPath(c);
  CGContextAddPath(c, _path);
  if (_usesEvenOddFillRule) CGContextEOClip(c); else CGContextClip(c);
}

- (id)copyWithZone:(NSZone *)zone {
  UIBezierPath *p = [[[self class] alloc] init];
  p.CGPath = _path;
  p.lineWidth = _lineWidth;
  p.lineCapStyle = _lineCapStyle;
  p.lineJoinStyle = _lineJoinStyle;
  p.miterLimit = _miterLimit;
  p.flatness = _flatness;
  p.usesEvenOddFillRule = _usesEvenOddFillRule;
  [p setLineDash:_dash count:_dashCount phase:_dashPhase];
  return p;
}
- (BOOL)isEqual:(id)object {
  if (object == self) return YES;
  if (![object isKindOfClass:[UIBezierPath class]]) return NO;
  UIBezierPath *o = object;
  return CGPathEqualToPath(_path, o->_path) && _lineWidth == o->_lineWidth &&
         _usesEvenOddFillRule == o->_usesEvenOddFillRule && _lineCapStyle == o->_lineCapStyle &&
         _lineJoinStyle == o->_lineJoinStyle;
}
- (NSUInteger)hash { return [(__bridge id)_path hash]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (void)encodeWithCoder:(NSCoder *)coder {
  size_t n = 0;
  CGPathApply(_path, &n, count);
  Pieces all = {calloc(n + 1, sizeof(Piece)), 0};
  CGPathApply(_path, &all, collect);
  [coder encodeObject:[NSData dataWithBytes:all.at length:n * sizeof(Piece)] forKey:@"UIBezierPathElements"];
  free(all.at);
  [coder encodeDouble:_lineWidth forKey:@"UIBezierPathLineWidth"];
  [coder encodeInteger:_lineCapStyle forKey:@"UIBezierPathLineCapStyle"];
  [coder encodeInteger:_lineJoinStyle forKey:@"UIBezierPathLineJoinStyle"];
  [coder encodeBool:_usesEvenOddFillRule forKey:@"UIBezierPathUsesEvenOddFillRule"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [self init])) return nil;
  NSData *data = [coder decodeObjectOfClass:[NSData class] forKey:@"UIBezierPathElements"];
  const Piece *p = data.bytes;
  for (size_t i = 0; i < data.length / sizeof(Piece); i++, p++) {
    if (p->type == kCGPathElementMoveToPoint) [self moveToPoint:p->p[0]];
    if (p->type == kCGPathElementAddLineToPoint) [self addLineToPoint:p->p[0]];
    if (p->type == kCGPathElementAddQuadCurveToPoint) [self addQuadCurveToPoint:p->p[1] controlPoint:p->p[0]];
    if (p->type == kCGPathElementAddCurveToPoint)
      [self addCurveToPoint:p->p[2] controlPoint1:p->p[0] controlPoint2:p->p[1]];
    if (p->type == kCGPathElementCloseSubpath) [self closePath];
  }
  _lineWidth = [coder decodeDoubleForKey:@"UIBezierPathLineWidth"];
  _lineCapStyle = (CGLineCap)[coder decodeIntegerForKey:@"UIBezierPathLineCapStyle"];
  _lineJoinStyle = (CGLineJoin)[coder decodeIntegerForKey:@"UIBezierPathLineJoinStyle"];
  _usesEvenOddFillRule = [coder decodeBoolForKey:@"UIBezierPathUsesEvenOddFillRule"];
  return self;
}
@end
