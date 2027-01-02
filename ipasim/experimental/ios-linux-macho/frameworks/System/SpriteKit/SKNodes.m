// The nodes that show something: sprites, shapes, texts; the camera, films and sounds.
#import "SpriteKit_Private.h"

@implementation SKSpriteNode {
  NSData *_outline;  // what its picture covers, for shadows, and of which picture and size
  SKTexture *_outlined;
  CGRect _outlineIn;
}
@synthesize warpGeometry = _warpGeometry, subdivisionLevels = _subdivisionLevels;
+ (NSArray *)_apxKeys {
  return [@[@"texture", @"size", @"anchorPoint", @"centerRect", @"color", @"colorBlendFactor", @"blendMode", @"lightingBitMask", @"shadowedBitMask", @"shadowCastBitMask", @"normalTexture", @"shader", @"warpGeometry", @"subdivisionLevels"]
      arrayByAddingObjectsFromArray:[super _apxKeys]];
}
- (instancetype)initWithTexture:(SKTexture *)texture color:(UIColor *)color size:(CGSize)size {
  if ((self = [super init])) {
    _texture = texture;
    _color = color ?: UIColor.whiteColor;
    _size = size;
    _anchorPoint = CGPointMake(0.5, 0.5);
    _centerRect = CGRectMake(0, 0, 1, 1);
    _subdivisionLevels = 3;
  }
  return self;
}
- (instancetype)init { return [self initWithTexture:nil color:UIColor.whiteColor size:CGSizeZero]; }
- (instancetype)initWithTexture:(SKTexture *)texture { return [self initWithTexture:texture color:UIColor.whiteColor size:texture ? texture.size : CGSizeZero]; }
- (instancetype)initWithImageNamed:(NSString *)name { return [self initWithTexture:[SKTexture textureWithImageNamed:name]]; }
- (instancetype)initWithColor:(UIColor *)color size:(CGSize)size { return [self initWithTexture:nil color:color size:size]; }
+ (instancetype)spriteNodeWithColor:(UIColor *)color size:(CGSize)size { return [[self alloc] initWithColor:color size:size]; }
+ (instancetype)spriteNodeWithImageNamed:(NSString *)name { return [[self alloc] initWithImageNamed:name]; }
+ (instancetype)spriteNodeWithImageNamed:(NSString *)name normalMapped:(BOOL)normal {
  SKSpriteNode *s = [self spriteNodeWithImageNamed:name];
  if (normal) s.normalTexture = [s.texture textureByGeneratingNormalMap];
  return s;
}
+ (instancetype)spriteNodeWithTexture:(SKTexture *)texture { return [[self alloc] initWithTexture:texture]; }
+ (instancetype)spriteNodeWithTexture:(SKTexture *)texture size:(CGSize)size { return [[self alloc] initWithTexture:texture color:UIColor.whiteColor size:size]; }
+ (instancetype)spriteNodeWithTexture:(SKTexture *)texture normalMap:(SKTexture *)map {
  SKSpriteNode *s = [self spriteNodeWithTexture:texture];
  s.normalTexture = map;
  return s;
}
- (void)setTexture:(SKTexture *)texture {
  if (texture && !_texture && !_size.width && !_size.height) _size = texture.size;
  _texture = texture;
  CHANGED();
}
- (void)setSize:(CGSize)size { _size = size, CHANGED(); }
- (void)setAnchorPoint:(CGPoint)p { _anchorPoint = p, CHANGED(); }
- (void)setCenterRect:(CGRect)r { _centerRect = r, CHANGED(); }
- (void)setColor:(UIColor *)color { _color = color ?: UIColor.whiteColor, CHANGED(); }
- (void)setColorBlendFactor:(CGFloat)f { _colorBlendFactor = MAX(0, MIN(1, f)), CHANGED(); }
- (void)setBlendMode:(SKBlendMode)mode { _blendMode = mode, CHANGED(); }
- (void)setShader:(SKShader *)shader { _shader = shader, CHANGED(); }
- (void)setLightingBitMask:(uint32_t)mask { _lightingBitMask = mask, CHANGED(); }
- (void)setShadowedBitMask:(uint32_t)mask { _shadowedBitMask = mask, CHANGED(); }
- (void)setShadowCastBitMask:(uint32_t)mask { _shadowCastBitMask = mask, CHANGED(); }
- (void)setNormalTexture:(SKTexture *)t { _normalTexture = t, CHANGED(); }
- (void)setWarpGeometry:(SKWarpGeometry *)warp { _warpGeometry = warp, CHANGED(); }
- (void)setSubdivisionLevels:(NSInteger)levels { _subdivisionLevels = levels, CHANGED(); }
- (void)scaleToSize:(CGSize)size {
  if (_size.width) self.xScale = size.width / _size.width;
  if (_size.height) self.yScale = size.height / _size.height;
}
- (CGRect)_apxBounds { return CGRectStandardize(CGRectMake(-_size.width * _anchorPoint.x, -_size.height * _anchorPoint.y, _size.width, _size.height)); }
- (SKBlendMode)_apxBlend { return _blendMode; }
- (CGRect)_apxReach { return _shadowCastBitMask && ApxSKLitBy(_shadowCastBitMask) ? CGRectMake(-1e6, -1e6, 2e6, 2e6) : ApxSKWarpedArea([self _apxBounds], _warpGeometry); }
- (NSData *)_apxShadowed {
  if (self.physicsBody) return self.physicsBody->_shapes;
  CGRect r = [self _apxBounds];
  if (_outline && _outlined == _texture && CGRectEqualToRect(_outlineIn, r)) return _outline;
  NSMutableData *shapes = [NSMutableData new];
  if (_texture) {
    [shapes appendData:[SKPhysicsBody bodyWithTexture:_texture alphaThreshold:0 size:r.size]->_shapes];
    ApxShape *s = shapes.mutableBytes;  // those are around the middle
    for (NSUInteger i = 0; i < shapes.length / sizeof *s; i++)
      for (int k = 0; k < s[i].n; k++) s[i].p[k].x += CGRectGetMidX(r), s[i].p[k].y += CGRectGetMidY(r);
  } else {
    double x = r.origin.x, y = r.origin.y, w = r.size.width, h = r.size.height;
    ApxShape s = {4, {{x, y}, {x + w, y}, {x + w, y + h}, {x, y + h}}};
    [shapes appendBytes:&s length:sizeof s];
  }
  _outline = shapes, _outlined = _texture, _outlineIn = r;
  return shapes;
}
// What is not only a picture is made in steps: the picture, the lights on it, the shader, the warp.
- (void)_apxDraw:(CGContextRef)c {
  if (_shadowCastBitMask && ApxSKLitBy(_shadowCastBitMask)) ApxSKShadow(c, self, _shadowCastBitMask, [self _apxShadowed]);
  BOOL lit = _lightingBitMask && ApxSKLitBy(_lightingBitMask);
  if (!lit && !_shader && !_warpGeometry) return [self _apxPlain:c];
  CGRect r = [self _apxBounds];
  CGFloat scale = ApxSKScale(c);
  double above = ApxSKAlpha;
  CGImageRef picture = NULL;
  if (lit || _warpGeometry) picture = ApxSKPicture(r, &scale, ^(CGContextRef d) {
    [self _apxPlain:d];
    if (!lit) return;
    ApxSKLight(d, r, self, self->_lightingBitMask, self->_shadowedBitMask, self->_normalTexture ? ^(CGContextRef e) { CGContextDrawImage(e, r, self->_normalTexture.CGImage); } : (void (^)(CGContextRef))nil);
  });
  if (_shader) {
    __attribute__((objc_precise_lifetime)) ApxSKPixels *shown = lit && picture ? [ApxSKPixels of:picture] : nil;
    ApxSKPaint paint = {.area = r, .texture = _texture._apxTexels, .shown = shown, .alpha = above, .near = _texture.filteringMode == SKTextureFilteringNearest};
    CGFloat k = _texture ? _colorBlendFactor : 1;
    [_color getRed:paint.mix green:paint.mix + 1 blue:paint.mix + 2 alpha:paint.mix + 3];
    for (int i = 0; i < 3; i++) paint.mix[i] = 1 + (paint.mix[i] - 1) * k;
    if (_texture) paint.mix[3] = 1;
    if (!_warpGeometry) {
      if (ApxSKShade(c, _shader, self, &paint)) { CGImageRelease(picture); return; }
      if (!picture) return [self _apxPlain:c];
    } else {
      paint.alpha = 1;
      const ApxSKPaint *p = &paint;
      __block BOOL done = NO;
      CGImageRef after = ApxSKPicture(r, &scale, ^(CGContextRef d) { done = ApxSKShade(d, self->_shader, self, p); });
      if (done) CGImageRelease(picture), picture = after;
      else CGImageRelease(after);
    }
  }
  if (_warpGeometry) ApxSKWarp(c, r, picture, _warpGeometry, _subdivisionLevels, _texture.filteringMode == SKTextureFilteringNearest && _texture);
  else if (picture) CGContextDrawImage(c, r, picture);
  CGImageRelease(picture);
}
- (void)_apxPlain:(CGContextRef)c {
  CGRect r = [self _apxBounds];
  if (!_texture) {
    CGContextSetFillColorWithColor(c, _color.CGColor);
    CGContextFillRect(c, r);
    return;
  }
  CGImageRef image = [_texture _apxTinted:_color by:_colorBlendFactor];
  if (!image) return;
  CGContextSetInterpolationQuality(c, _texture.filteringMode == SKTextureFilteringNearest ? kCGInterpolationNone : kCGInterpolationDefault);
  CGRect m = CGRectIntersection(_centerRect, CGRectMake(0, 0, 1, 1));
  CGSize whole = _texture.size;
  if (CGRectIsNull(m) || (m.size.width >= 1 && m.size.height >= 1) || (r.size.width == whole.width && r.size.height == whole.height)) {
    CGContextDrawImage(c, r, image);
    return;
  }
  // Nine parts: those at the corners keep their size, unless there is no room for them.
  double iw = CGImageGetWidth(image), ih = CGImageGetHeight(image);
  double fx = MIN(1, r.size.width / MAX(1e-6, whole.width * (1 - m.size.width))), fy = MIN(1, r.size.height / MAX(1e-6, whole.height * (1 - m.size.height)));
  double from[2][4] = {{0, CGRectGetMinX(m), CGRectGetMaxX(m), 1}, {0, CGRectGetMinY(m), CGRectGetMaxY(m), 1}};
  double to[2][4] = {{r.origin.x, r.origin.x + from[0][1] * whole.width * fx, CGRectGetMaxX(r) - (1 - from[0][2]) * whole.width * fx, CGRectGetMaxX(r)},
                     {r.origin.y, r.origin.y + from[1][1] * whole.height * fy, CGRectGetMaxY(r) - (1 - from[1][2]) * whole.height * fy, CGRectGetMaxY(r)}};
  for (int y = 0; y < 3; y++)
    for (int x = 0; x < 3; x++) {
      CGRect source = CGRectMake(from[0][x] * iw, (1 - from[1][y + 1]) * ih, (from[0][x + 1] - from[0][x]) * iw, (from[1][y + 1] - from[1][y]) * ih);
      CGRect target = CGRectMake(to[0][x], to[1][y], to[0][x + 1] - to[0][x], to[1][y + 1] - to[1][y]);
      if (source.size.width < 0.5 || source.size.height < 0.5 || target.size.width <= 0 || target.size.height <= 0) continue;
      CGImageRef part = CGImageCreateWithImageInRect(image, source);
      if (part) CGContextDrawImage(c, target, part);
      CGImageRelease(part);
    }
}
@end

// ---- Shapes ----
@implementation SKShapeNode {
  CGPathRef _path;
}
+ (NSArray *)_apxKeys {
  return [@[@"fillColor", @"strokeColor", @"lineWidth", @"glowWidth", @"lineCap", @"lineJoin", @"miterLimit", @"antialiased", @"blendMode", @"fillTexture", @"_apxOutline"]
      arrayByAddingObjectsFromArray:[super _apxKeys]];
}
- (UIBezierPath *)_apxOutline { return _path ? [UIBezierPath bezierPathWithCGPath:_path] : nil; }
- (void)set_apxOutline:(UIBezierPath *)path { self.path = path.CGPath; }
- (instancetype)init {
  if ((self = [super init])) {
    _fillColor = UIColor.clearColor;
    _strokeColor = UIColor.whiteColor;
    _lineWidth = 1;
    _lineJoin = kCGLineJoinBevel;
    _miterLimit = 10;
    _antialiased = YES;
  }
  return self;
}
- (void)dealloc { CGPathRelease(_path); }
- (CGPathRef)path { return _path; }
- (void)setPath:(CGPathRef)path {
  if (path == _path) return;
  CGPathRef new = path ? CGPathCreateCopy(path) : NULL;
  CGPathRelease(_path);
  _path = new;
  CHANGED();
}
+ (instancetype)shapeNodeWithPath:(CGPathRef)path {
  SKShapeNode *n = [self new];
  n.path = path;
  return n;
}
+ (instancetype)shapeNodeWithPath:(CGPathRef)path centered:(BOOL)centered {
  if (!centered || !path) return [self shapeNodeWithPath:path];
  CGRect r = CGPathGetBoundingBox(path);
  CGT t = CGAffineTransformMakeTranslation(-CGRectGetMidX(r), -CGRectGetMidY(r));
  CGPathRef moved = CGPathCreateCopyByTransformingPath(path, &t);
  SKShapeNode *n = [self shapeNodeWithPath:moved];
  CGPathRelease(moved);
  return n;
}
static CGRect about(CGSize s) { return CGRectMake(-s.width / 2, -s.height / 2, s.width, s.height); }
+ (instancetype)shapeNodeWithRect:(CGRect)r { return [self shapeNodeWithPath:[UIBezierPath bezierPathWithRect:r].CGPath]; }
+ (instancetype)shapeNodeWithRectOfSize:(CGSize)s { return [self shapeNodeWithRect:about(s)]; }
+ (instancetype)shapeNodeWithRect:(CGRect)r cornerRadius:(CGFloat)radius { return [self shapeNodeWithPath:[UIBezierPath bezierPathWithRoundedRect:r cornerRadius:radius].CGPath]; }
+ (instancetype)shapeNodeWithRectOfSize:(CGSize)s cornerRadius:(CGFloat)radius { return [self shapeNodeWithRect:about(s) cornerRadius:radius]; }
+ (instancetype)shapeNodeWithCircleOfRadius:(CGFloat)r { return [self shapeNodeWithEllipseOfSize:CGSizeMake(2 * r, 2 * r)]; }
+ (instancetype)shapeNodeWithEllipseOfSize:(CGSize)s { return [self shapeNodeWithEllipseInRect:about(s)]; }
+ (instancetype)shapeNodeWithEllipseInRect:(CGRect)r { return [self shapeNodeWithPath:[UIBezierPath bezierPathWithOvalInRect:r].CGPath]; }
+ (instancetype)shapeNodeWithPoints:(CGPoint *)points count:(size_t)count {
  UIBezierPath *path = [UIBezierPath new];
  for (size_t i = 0; i < count; i++) i ? [path addLineToPoint:points[i]] : [path moveToPoint:points[i]];
  return [self shapeNodeWithPath:path.CGPath];
}
// A curve through all points: each piece leaves a point in the direction from the one before to the one after.
+ (instancetype)shapeNodeWithSplinePoints:(CGPoint *)p count:(size_t)count {
  UIBezierPath *path = [UIBezierPath new];
  if (count) [path moveToPoint:p[0]];
  for (size_t i = 0; i + 1 < count; i++) {
    CGPoint a = p[i ? i - 1 : 0], b = p[i], c = p[i + 1], d = p[i + 2 < count ? i + 2 : i + 1];
    [path addCurveToPoint:c controlPoint1:CGPointMake(b.x + (c.x - a.x) / 6, b.y + (c.y - a.y) / 6) controlPoint2:CGPointMake(c.x - (d.x - b.x) / 6, c.y - (d.y - b.y) / 6)];
  }
  return [self shapeNodeWithPath:path.CGPath];
}
#define SET(type, name, set) - (void)set:(type)v { _##name = v; CHANGED(); }
SET(UIColor *, fillColor, setFillColor)
SET(UIColor *, strokeColor, setStrokeColor)
SET(SKTexture *, fillTexture, setFillTexture)
SET(CGFloat, lineWidth, setLineWidth)
SET(CGFloat, glowWidth, setGlowWidth)
SET(CGLineCap, lineCap, setLineCap)
SET(CGLineJoin, lineJoin, setLineJoin)
SET(BOOL, antialiased, setAntialiased)
SET(SKBlendMode, blendMode, setBlendMode)
SET(SKShader *, fillShader, setFillShader)
SET(SKShader *, strokeShader, setStrokeShader)
- (CGFloat)lineLength {
  __block CGFloat all = 0;
  __block CGPoint last = CGPointZero, first = CGPointZero;
  if (_path) CGPathApplyWithBlock(_path, ^(const CGPathElement *e) {
    int n = e->type == kCGPathElementAddQuadCurveToPoint ? 2 : e->type == kCGPathElementAddCurveToPoint ? 3 : 1;
    CGPoint a = last, to = e->type == kCGPathElementCloseSubpath ? first : e->points[n - 1];
    if (e->type == kCGPathElementMoveToPoint) first = to;
    else if (n == 1) all += hypot(to.x - a.x, to.y - a.y);
    else for (int i = 1; i <= 32; i++) {
      double t = i / 32., u = 1 - t;
      const CGPoint *q = e->points;
      CGPoint p = n == 2 ? CGPointMake(u * u * a.x + 2 * u * t * q[0].x + t * t * q[1].x, u * u * a.y + 2 * u * t * q[0].y + t * t * q[1].y)
                         : CGPointMake(u * u * u * a.x + 3 * u * u * t * q[0].x + 3 * u * t * t * q[1].x + t * t * t * q[2].x,
                                       u * u * u * a.y + 3 * u * u * t * q[0].y + 3 * u * t * t * q[1].y + t * t * t * q[2].y);
      all += hypot(p.x - last.x, p.y - last.y);
      last = p;
    }
    last = to;
  });
  return all;
}
- (BOOL)_apxStroked { return _lineWidth > 0 && (_strokeShader || (_strokeColor && CGColorGetAlpha(_strokeColor.CGColor) > 0)); }
- (CGRect)_apxBounds {
  if (!_path || CGPathIsEmpty(_path)) return CGRectNull;
  CGFloat out = (self._apxStroked ? _lineWidth / 2 : 0) + _glowWidth;
  return CGRectInset(CGPathGetPathBoundingBox(_path), -out, -out);
}
- (BOOL)_apxHolds:(CGPoint)p { return CGRectContainsPoint([self _apxBounds], p); }
- (SKBlendMode)_apxBlend { return _blendMode; }
- (void)_apxDraw:(CGContextRef)c {
  CGContextSetShouldAntialias(c, _antialiased);
  double above = ApxSKAlpha;
  BOOL filled = NO;
  if (_fillShader) {
    ApxSKPaint paint = {.area = CGPathGetPathBoundingBox(_path), .texture = _fillTexture._apxTexels, .alpha = above};
    [_fillColor getRed:paint.mix green:paint.mix + 1 blue:paint.mix + 2 alpha:paint.mix + 3];
    CGContextSaveGState(c);
    CGContextAddPath(c, _path);
    CGContextClip(c);
    filled = ApxSKShade(c, _fillShader, self, &paint);
    CGContextRestoreGState(c);
  }
  if (!filled && _fillColor && CGColorGetAlpha(_fillColor.CGColor) > 0) {
    CGContextAddPath(c, _path);
    if (_fillTexture) {
      CGContextSaveGState(c);
      CGContextClip(c);
      CGContextDrawImage(c, CGPathGetPathBoundingBox(_path), [_fillTexture _apxTinted:_fillColor by:1]);
      CGContextRestoreGState(c);
    } else {
      CGContextSetFillColorWithColor(c, _fillColor.CGColor);
      CGContextFillPath(c);
    }
  }
  if (!self._apxStroked) return;
  CGContextSetLineCap(c, _lineCap);
  CGContextSetLineJoin(c, _lineJoin);
  CGContextSetMiterLimit(c, _miterLimit);
  if (_strokeShader) {
    ApxSKPaint paint = {.area = CGRectInset(CGPathGetPathBoundingBox(_path), -_lineWidth, -_lineWidth), .alpha = above, .path = _path, .width = _lineWidth};
    [_strokeColor getRed:paint.mix green:paint.mix + 1 blue:paint.mix + 2 alpha:paint.mix + 3];
    CGContextSaveGState(c);
    CGContextSetLineWidth(c, _lineWidth);
    CGContextAddPath(c, _path);
    CGContextReplacePathWithStrokedPath(c);
    CGContextClip(c);
    BOOL done = ApxSKShade(c, _strokeShader, self, &paint);
    CGContextRestoreGState(c);
    if (done) return;
  }
  if (_glowWidth > 0) {  // some lines on top of each other, the widest the faintest
    CGContextSaveGState(c);
    CGContextSetStrokeColorWithColor(c, [_strokeColor colorWithAlphaComponent:CGColorGetAlpha(_strokeColor.CGColor) * 0.2].CGColor);
    for (int i = 4; i > 0; i--) {
      CGContextSetLineWidth(c, _lineWidth + 2 * _glowWidth * i / 4);
      CGContextAddPath(c, _path);
      CGContextStrokePath(c);
    }
    CGContextRestoreGState(c);
  }
  CGContextSetStrokeColorWithColor(c, _strokeColor.CGColor);
  CGContextSetLineWidth(c, _lineWidth);
  CGContextAddPath(c, _path);
  CGContextStrokePath(c);
}
@end

// ---- Texts ----
@implementation SKLabelNode {
  NSAttributedString *_shown;  // nil: to be made again
  CGRect _bounds;
}
+ (NSArray *)_apxKeys {
  return [@[@"text", @"attributedText", @"fontName", @"fontSize", @"fontColor", @"verticalAlignmentMode", @"horizontalAlignmentMode", @"preferredMaxLayoutWidth",
            @"lineBreakMode", @"numberOfLines", @"color", @"colorBlendFactor", @"blendMode"] arrayByAddingObjectsFromArray:[super _apxKeys]];
}
- (instancetype)initWithFontNamed:(NSString *)name {
  if ((self = [super init])) {
    _fontName = [name copy];
    _fontSize = 32;
    _fontColor = UIColor.whiteColor;
    _numberOfLines = 1;
    _lineBreakMode = NSLineBreakByTruncatingTail;
  }
  return self;
}
- (instancetype)init { return [self initWithFontNamed:nil]; }
+ (instancetype)labelNodeWithFontNamed:(NSString *)name { return [[self alloc] initWithFontNamed:name]; }
+ (instancetype)labelNodeWithText:(NSString *)text {
  SKLabelNode *n = [self new];
  n.text = text;
  return n;
}
+ (instancetype)labelNodeWithAttributedText:(NSAttributedString *)text {
  SKLabelNode *n = [self new];
  n.attributedText = text;
  return n;
}
#define AGAIN(type, name, set) - (void)set:(type)v { _##name = v, _shown = nil; CHANGED(); }
AGAIN(CGFloat, fontSize, setFontSize)
AGAIN(UIColor *, fontColor, setFontColor)
AGAIN(SKLabelVerticalAlignmentMode, verticalAlignmentMode, setVerticalAlignmentMode)
AGAIN(SKLabelHorizontalAlignmentMode, horizontalAlignmentMode, setHorizontalAlignmentMode)
AGAIN(CGFloat, preferredMaxLayoutWidth, setPreferredMaxLayoutWidth)
AGAIN(NSLineBreakMode, lineBreakMode, setLineBreakMode)
AGAIN(NSInteger, numberOfLines, setNumberOfLines)
AGAIN(UIColor *, color, setColor)
AGAIN(CGFloat, colorBlendFactor, setColorBlendFactor)
- (void)setBlendMode:(SKBlendMode)m { _blendMode = m, CHANGED(); }
- (void)setText:(NSString *)text {
  if (text == _text || [text isEqual:_text]) return;
  _text = [text copy], _shown = nil;
  CHANGED();
}
- (void)setAttributedText:(NSAttributedString *)text { _attributedText = [text copy], _shown = nil, CHANGED(); }
- (void)setFontName:(NSString *)name { _fontName = [name copy], _shown = nil, CHANGED(); }
- (void)_apxLayOut {
  if (_shown) return;
  _bounds = CGRectNull;
  UIFont *font = (_fontName ? [UIFont fontWithName:_fontName size:_fontSize] : nil) ?: [UIFont systemFontOfSize:_fontSize];
  if (_attributedText) _shown = _attributedText;
  else {
    UIColor *color = _fontColor ?: UIColor.whiteColor;
    if (_color && _colorBlendFactor > 0) color = ApxSKMix(color, _color, _colorBlendFactor);
    NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
    style.alignment = _horizontalAlignmentMode == SKLabelHorizontalAlignmentModeLeft ? NSTextAlignmentLeft :
                      _horizontalAlignmentMode == SKLabelHorizontalAlignmentModeRight ? NSTextAlignmentRight : NSTextAlignmentCenter;
    if (_numberOfLines == 1 && _preferredMaxLayoutWidth > 0) style.lineBreakMode = _lineBreakMode;
    _shown = [[NSAttributedString alloc] initWithString:_text ?: @"" attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color, NSParagraphStyleAttributeName: style}];
  }
  if (!_shown.length) return;
  NSStringDrawingOptions options = NSStringDrawingUsesLineFragmentOrigin;
  CGFloat width = _preferredMaxLayoutWidth > 0 ? _preferredMaxLayoutWidth : CGFLOAT_MAX;
  CGSize size = [_shown boundingRectWithSize:CGSizeMake(width, CGFLOAT_MAX) options:options context:nil].size;
  UIFont *first = [_shown attribute:NSFontAttributeName atIndex:0 effectiveRange:NULL] ?: font;
  CGFloat line = first.lineHeight, w = ceil(size.width), h = ceil(size.height), up = first.ascender;
  if (_numberOfLines > 0 && _preferredMaxLayoutWidth > 0) h = MIN(h, ceil(line * _numberOfLines));
  CGFloat x = _horizontalAlignmentMode == SKLabelHorizontalAlignmentModeLeft ? 0 : _horizontalAlignmentMode == SKLabelHorizontalAlignmentModeRight ? -w : -w / 2;
  CGFloat top = _verticalAlignmentMode == SKLabelVerticalAlignmentModeBaseline ? h - line + up :  // the last line's baseline
                _verticalAlignmentMode == SKLabelVerticalAlignmentModeCenter ? h / 2 : _verticalAlignmentMode == SKLabelVerticalAlignmentModeTop ? 0 : h;
  _bounds = CGRectMake(x, top - h, w, h);
}
- (CGRect)_apxBounds {
  [self _apxLayOut];
  return _bounds;
}
- (SKBlendMode)_apxBlend { return _blendMode; }
- (void)_apxDraw:(CGContextRef)c {
  CGContextScaleCTM(c, 1, -1);
  UIGraphicsPushContext(c);
  [_shown drawWithRect:CGRectMake(_bounds.origin.x, -CGRectGetMaxY(_bounds), _bounds.size.width + 1, _bounds.size.height + 1)
               options:NSStringDrawingUsesLineFragmentOrigin | (_numberOfLines > 0 && _preferredMaxLayoutWidth > 0 ? NSStringDrawingTruncatesLastVisibleLine : 0) context:nil];
  UIGraphicsPopContext();
}
@end

// ---- The camera ----
@implementation SKCameraNode
- (NSSet<SKNode *> *)containedNodeSet {
  NSMutableSet *all = [NSMutableSet new];
  [self.scene enumerateChildNodesWithName:@"//*" usingBlock:^(SKNode *n, BOOL *stop) {
    if (![n isKindOfClass:SKScene.class] && !CGRectIsNull([n _apxBounds]) && [self containsNode:n]) [all addObject:n];
  }];
  return all;
}
- (BOOL)containsNode:(SKNode *)n {
  SKScene *scene = self.scene;
  if (!scene || n.scene != scene) return NO;
  CGRect r = CGRectApplyAffineTransform([n calculateAccumulatedFrame], ApxSKToScene(n.parent));
  CGT t = ApxSKToScene(self);
  if (!(t.a * t.d - t.b * t.c)) return NO;
  return CGRectIntersectsRect(CGRectApplyAffineTransform(r, CGAffineTransformInvert(t)), about(scene.size));
}
@end

@implementation SKReferenceNode {
  NSURL *_url;
  NSString *_name;
}
- (instancetype)initWithURL:(NSURL *)url {
  if ((self = [super init])) {
    _url = url;
    [self resolveReferenceNode];
  }
  return self;
}
- (instancetype)initWithFileNamed:(NSString *)name {
  if ((self = [super init])) {
    _name = [name copy];
    [self resolveReferenceNode];
  }
  return self;
}
+ (instancetype)referenceNodeWithURL:(NSURL *)url { return [[self alloc] initWithURL:url]; }
+ (instancetype)referenceNodeWithFileNamed:(NSString *)name { return [[self alloc] initWithFileNamed:name]; }
- (void)resolveReferenceNode {
  [self removeAllChildren];
  SKNode *n = _name ? [SKNode nodeWithFileNamed:_name] : nil;
  if (_url) apx_gap("SpriteKit: files of Xcode's scene editor (.sks) are not read");
  if (n) [self addChild:n];
  [self didLoadReferenceNode:n];
}
- (void)didLoadReferenceNode:(SKNode *)node {}
@end

// ---- Films ----
@implementation SKVideoNode {
  AVPlayer *_player;
  AVPlayerItemVideoOutput *_output;
  CGImageRef _picture;
  BOOL _sized;
}
- (instancetype)initWithAVPlayer:(AVPlayer *)player {
  if ((self = [super init])) {
    _player = player;
    _anchorPoint = CGPointMake(0.5, 0.5);
    _output = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA)}];
    [player.currentItem addOutput:_output];
  }
  return self;
}
- (instancetype)initWithURL:(NSURL *)url { return [self initWithAVPlayer:[AVPlayer playerWithURL:url]]; }
- (instancetype)initWithFileNamed:(NSString *)name { return [self initWithURL:[NSBundle.mainBundle URLForResource:name withExtension:nil] ?: [NSURL fileURLWithPath:name]]; }
- (instancetype)initWithVideoFileNamed:(NSString *)name { return [self initWithFileNamed:name]; }
- (instancetype)initWithVideoURL:(NSURL *)url { return [self initWithURL:url]; }
+ (SKVideoNode *)videoNodeWithAVPlayer:(AVPlayer *)player { return [[self alloc] initWithAVPlayer:player]; }
+ (SKVideoNode *)videoNodeWithURL:(NSURL *)url { return [[self alloc] initWithURL:url]; }
+ (SKVideoNode *)videoNodeWithFileNamed:(NSString *)name { return [[self alloc] initWithFileNamed:name]; }
+ (SKVideoNode *)videoNodeWithVideoFileNamed:(NSString *)name { return [self videoNodeWithFileNamed:name]; }
+ (SKVideoNode *)videoNodeWithVideoURL:(NSURL *)url { return [self videoNodeWithURL:url]; }
- (void)dealloc { CGImageRelease(_picture); }
- (void)play { [_player play]; }
- (void)pause { [_player pause]; }
- (void)setSize:(CGSize)size { _size = size, _sized = YES, CHANGED(); }
- (void)setAnchorPoint:(CGPoint)p { _anchorPoint = p, CHANGED(); }
- (CGRect)_apxBounds { return CGRectMake(-_size.width * _anchorPoint.x, -_size.height * _anchorPoint.y, _size.width, _size.height); }
- (void)_apxTick:(double)dt {
  if (!_sized && _player.currentItem.presentationSize.width > 0) _size = _player.currentItem.presentationSize, _sized = YES, CHANGED();
  CMTime now = _player.currentTime;
  if (![_output hasNewPixelBufferForItemTime:now]) return;
  CVPixelBufferRef pixels = [_output copyPixelBufferForItemTime:now itemTimeForDisplay:NULL];
  if (!pixels) return;
  static CIContext *context;
  if (!context) context = [CIContext contextWithOptions:nil];
  CIImage *image = [CIImage imageWithCVPixelBuffer:pixels];
  CGImageRef next = [context createCGImage:image fromRect:image.extent];
  CVPixelBufferRelease(pixels);
  if (!next) return;
  CGImageRelease(_picture);
  _picture = next;
  CHANGED();
}
- (void)_apxDraw:(CGContextRef)c { if (_picture) CGContextDrawImage(c, [self _apxBounds], _picture); }
@end

// ---- Sounds ----
// Its sound goes through the scene's engine: the source, a mixer of its own (volume, left and right), the scene's room (obstacles, reverb, speed), and out.
// UNDOCUMENTED: how a place becomes a loudness. Here half the scene's width to the side is one ear's, and as far as that the sound is quieter by a factor of 0.7; nothing is
// heard higher or lower because it moves.
@implementation SKAudioNode {
  AVAudioFile *_file;
  AVAudioMixerNode *_own;
  __weak AVAudioEngine *_in;
  BOOL _begun, _playing, _loops;
  int _waiting;  // how often the file is still to be heard
  unsigned _turn;
}
+ (NSArray *)_apxKeys { return [@[@"autoplayLooped", @"positional"] arrayByAddingObjectsFromArray:[super _apxKeys]]; }
- (instancetype)init { return [self initWithAVAudioNode:nil]; }
- (instancetype)initWithURL:(NSURL *)url {
  AVAudioFile *file = url ? [[AVAudioFile alloc] initForReading:url error:NULL] : nil;
  if ((self = [self initWithAVAudioNode:file ? [AVAudioPlayerNode new] : nil])) _file = file;
  return self;
}
- (instancetype)initWithFileNamed:(NSString *)name { return [self initWithURL:[NSBundle.mainBundle URLForResource:name withExtension:nil]]; }
- (instancetype)initWithAVAudioNode:(AVAudioNode *)node {
  if ((self = [super init])) _autoplayLooped = _positional = YES, _avAudioNode = node, __apxVolume = __apxRate = 1;
  return self;
}
- (void)setAvAudioNode:(AVAudioNode *)node {
  if (node == _avAudioNode) return;
  [self _apxLeave];
  _avAudioNode = node, _file = nil, _begun = NO;
}
- (void)dealloc { [self _apxLeave]; }
- (AVAudioPlayerNode *)_apxPlayer { return [_avAudioNode isKindOfClass:AVAudioPlayerNode.class] ? (AVAudioPlayerNode *)_avAudioNode : nil; }
- (BOOL)_apxJoin {
  SKScene *scene = self.scene;
  if (!scene || !_avAudioNode) return NO;
  AVAudioEngine *engine = scene.audioEngine;
  if (_in != engine) {
    [self _apxLeave];
    if (_avAudioNode.engine && _avAudioNode.engine != engine) {
      apx_gap("SpriteKit: a sound whose node is in another engine than the scene's is left to that one");
      return NO;
    }
    AVAudioFormat *format = _file.processingFormat ?: [_avAudioNode outputFormatForBus:0];
    if (!format.channelCount || !format.sampleRate) format = nil;
    BOOL free = !_avAudioNode.engine || ![engine outputConnectionPointsForNode:_avAudioNode outputBus:0].count;  // an app can have connected it by itself
    if (!_avAudioNode.engine) [engine attachNode:_avAudioNode];
    if (free) {
      AVAudioEnvironmentNode *room = scene._apxRoom;
      _own = [AVAudioMixerNode new];
      [engine attachNode:_own];
      [engine connect:_avAudioNode to:_own format:format];
      [engine connect:_own to:room fromBus:0 toBus:room.nextAvailableInputBus format:[[AVAudioFormat alloc] initStandardFormatWithSampleRate:format.sampleRate ?: 44100 channels:2]];
      _own.renderingAlgorithm = AVAudio3DMixingRenderingAlgorithmStereoPassThrough;
    }
    _in = engine;
    [scene._apxSounds addObject:self];
  }
  [self _apxPlace];
  if (!engine.running) { NSError *error = nil; if (![engine startAndReturnError:&error]) { NSLog(@"SKAudioNode: %@", error.localizedDescription); return NO; } }
  return YES;
}
- (void)_apxLeave:(AVAudioEngine *)engine { if (_in == engine) [self _apxLeave]; }
- (void)_apxLeave {  // it is in no scene any more, or in another one
  AVAudioEngine *engine = _in;
  [self _apxStopSound];
  if (_own) {
    if (_own.engine) [_own.engine detachNode:_own];
    if (engine && _avAudioNode.engine == engine) [engine detachNode:_avAudioNode];
  }
  _own = nil, _in = nil, _begun = NO;
}
- (void)_apxHear {  // the file once more, or for ever: then two of them always wait, so that nothing is missing in between
  AVAudioPlayerNode *player = self._apxPlayer;
  __weak SKAudioNode *weak = self;
  unsigned turn = _turn;
  while (_file && _waiting < (_loops ? 2 : 1)) {
    _waiting++;
    [player scheduleFile:_file atTime:nil completionHandler:^{
      dispatch_async(dispatch_get_main_queue(), ^{
        SKAudioNode *n = weak;
        if (!n || n->_turn != turn) return;
        n->_waiting--;
        if (n->_loops) [n _apxHear];
      });
    }];
  }
}
- (void)_apxPlay {
  _begun = YES;
  if (![self _apxJoin]) return;
  if (!_waiting) [self _apxHear];
  [self._apxPlayer play], _playing = YES;
}
- (void)_apxPause { [self._apxPlayer pause], _playing = NO; }
- (void)_apxStopSound {
  _turn++, _waiting = 0, _playing = NO;
  if (self._apxPlayer.engine) [self._apxPlayer stop];
}
- (void)_apxPlace {
  double pan = __apxPan, near = 1;
  SKScene *scene = self.scene;
  if (_positional && scene.size.width > 0) {
    CGPoint at = [self convertPoint:CGPointZero toNode:scene.listener ?: scene];
    double x = 2 * at.x / scene.size.width, y = 2 * at.y / scene.size.width;
    pan += x, near = 1 / sqrt(1 + x * x + y * y);
  }
  AVAudioPlayerNode *source = (AVAudioPlayerNode *)_avAudioNode;  // or another one that can be mixed
  if (_own && [source conformsToProtocol:@protocol(AVAudioMixing)]) source.volume = MAX(0, __apxVolume) * near, source.pan = MAX(-1, MIN(1, pan));
  else _own.outputVolume = MAX(0, __apxVolume) * near;
  _own.rate = MAX(.5f, MIN(2, __apxRate)), _own.obstruction = MAX(-100, MIN(0, __apxObstruction)), _own.occlusion = MAX(-100, MIN(0, __apxOcclusion)), _own.reverbBlend = MAX(0, MIN(1, __apxReverb));
}
- (void)_apxTick:(double)dt {
  if (_autoplayLooped && !_begun && _avAudioNode) _loops = YES, [self _apxPlay];
  if (_in) [self _apxPlace];
}
@end
