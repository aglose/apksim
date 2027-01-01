// What draws overlays. A renderer's own space is that of the map points, from the corner of its overlay's rectangle.
#import "MapKit_Private.h"

@implementation MKOverlayRenderer
- (instancetype)initWithOverlay:(id<MKOverlay>)overlay {
  if ((self = [super init])) {
    _overlay = overlay;
    _alpha = 1;
  }
  return self;
}
- (CGFloat)contentScaleFactor { return UIScreen.mainScreen.scale; }
- (CGPoint)pointForMapPoint:(MKMapPoint)mapPoint {
  MKMapPoint o = _overlay.boundingMapRect.origin;
  return CGPointMake(mapPoint.x - o.x, mapPoint.y - o.y);
}
- (MKMapPoint)mapPointForPoint:(CGPoint)point {
  MKMapPoint o = _overlay.boundingMapRect.origin;
  return (MKMapPoint){point.x + o.x, point.y + o.y};
}
- (CGRect)rectForMapRect:(MKMapRect)mapRect {
  MKMapPoint o = _overlay.boundingMapRect.origin;
  return CGRectMake(mapRect.origin.x - o.x, mapRect.origin.y - o.y, mapRect.size.width, mapRect.size.height);
}
- (MKMapRect)mapRectForRect:(CGRect)rect {
  MKMapPoint o = _overlay.boundingMapRect.origin;
  return (MKMapRect){{rect.origin.x + o.x, rect.origin.y + o.y}, {rect.size.width, rect.size.height}};
}
- (void)setAlpha:(CGFloat)alpha {
  _alpha = alpha;
  [self setNeedsDisplay];
}
- (void)setBlendMode:(CGBlendMode)mode {
  _blendMode = mode;
  [self setNeedsDisplay];
}
- (BOOL)canDrawMapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale { return YES; }
- (void)drawMapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale inContext:(CGContextRef)context {}
- (void)setNeedsDisplay {
  UIView *ground = __apxGround;
  if (!ground) return;
  if (NSThread.isMainThread) [ground setNeedsDisplay];
  else ApxOnMain(^{ [ground setNeedsDisplay]; });
}
- (void)setNeedsDisplayInMapRect:(MKMapRect)mapRect { [self setNeedsDisplay]; }
- (void)setNeedsDisplayInMapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale { [self setNeedsDisplay]; }
- (void)_apxDrawInContext:(CGContextRef)context mapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale
                   origin:(MKMapPoint)origin turn:(double)turn scale:(double)scale {
  if (![self canDrawMapRect:mapRect zoomScale:zoomScale]) return;
  MKMapPoint o = _overlay.boundingMapRect.origin;
  if (!isfinite(o.x) || !isfinite(o.y)) return;
  CGContextSaveGState(context);
  CGContextSetAlpha(context, _alpha);
  if (_blendMode != kCGBlendModeNormal) CGContextSetBlendMode(context, _blendMode);
  CGContextTranslateCTM(context, (o.x + turn - origin.x) / scale, (o.y - origin.y) / scale);
  CGContextScaleCTM(context, 1.0 / scale, 1.0 / scale);
  [self drawMapRect:mapRect zoomScale:zoomScale inContext:context];
  CGContextRestoreGState(context);
}
@end

@implementation MKOverlayPathRenderer {
  CGPathRef _path;
}
@synthesize path = _path;
- (instancetype)initWithOverlay:(id<MKOverlay>)overlay {
  if ((self = [super initWithOverlay:overlay])) {
    _lineJoin = kCGLineJoinRound;
    _lineCap = kCGLineCapRound;
    _miterLimit = 10;
  }
  return self;
}
- (void)dealloc { CGPathRelease(_path); }
- (void)setPath:(CGPathRef)path {
  CGPathRef old = _path;
  _path = CGPathRetain(path);
  CGPathRelease(old);
  [self setNeedsDisplay];
}
- (CGPathRef)path {
  if (!_path) [self createPath];
  return _path;
}
- (void)createPath {}  // for subclasses, which set the path
- (void)invalidatePath { self.path = NULL; }
#define REDRAWN(Setter, type, ivar) - (void)set##Setter:(type)v { ivar = v; [self setNeedsDisplay]; }
REDRAWN(FillColor, UIColor *, _fillColor)
REDRAWN(StrokeColor, UIColor *, _strokeColor)
REDRAWN(LineWidth, CGFloat, _lineWidth)
REDRAWN(LineJoin, CGLineJoin, _lineJoin)
REDRAWN(LineCap, CGLineCap, _lineCap)
REDRAWN(MiterLimit, CGFloat, _miterLimit)
REDRAWN(LineDashPhase, CGFloat, _lineDashPhase)
- (void)setLineDashPattern:(NSArray<NSNumber *> *)pattern {
  _lineDashPattern = [pattern copy];
  [self setNeedsDisplay];
}
- (void)applyStrokePropertiesToContext:(CGContextRef)context atZoomScale:(MKZoomScale)zoomScale {
  double k = zoomScale > 0 ? 1 / zoomScale : 1;
  if (_strokeColor) CGContextSetStrokeColorWithColor(context, _strokeColor.CGColor);
  CGContextSetLineWidth(context, (_lineWidth > 0 ? _lineWidth : 1) * k);  // UNDOCUMENTED: how wide 0 is
  CGContextSetLineJoin(context, _lineJoin);
  CGContextSetMiterLimit(context, _miterLimit);
  CGFloat dash[16], sum = 0;
  size_t n = 0;
  for (NSNumber *one in _lineDashPattern)
    if (n < 16) dash[n] = MAX(0, one.doubleValue) * k, sum += dash[n++];
  BOOL dashed = n && sum > 0;
  CGContextSetLineCap(context, dashed && _lineCap == kCGLineCapRound ? kCGLineCapButt : _lineCap);  // round ends would fill short gaps
  CGContextSetLineDash(context, _lineDashPhase * k, dash, dashed ? n : 0);
}
- (void)applyFillPropertiesToContext:(CGContextRef)context atZoomScale:(MKZoomScale)zoomScale {
  if (_fillColor) CGContextSetFillColorWithColor(context, _fillColor.CGColor);
}
- (void)strokePath:(CGPathRef)path inContext:(CGContextRef)context {
  if (!path) return;
  CGContextBeginPath(context);
  CGContextAddPath(context, path);
  CGContextStrokePath(context);
}
- (void)fillPath:(CGPathRef)path inContext:(CGContextRef)context {
  if (!path) return;
  CGContextBeginPath(context);
  CGContextAddPath(context, path);
  CGContextEOFillPath(context);  // the inside of an inner polygon stays free
}
- (void)drawMapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale inContext:(CGContextRef)context {
  CGPathRef path = self.path;
  if (!path) return;
  if (_fillColor) {
    [self applyFillPropertiesToContext:context atZoomScale:zoomScale];
    [self fillPath:path inContext:context];
  }
  if (!_strokeColor) return;
  [self applyStrokePropertiesToContext:context atZoomScale:zoomScale];
  [self strokePath:path inContext:context];
}
- (void)_apxAdd:(MKMultiPoint *)points to:(CGMutablePathRef)path closed:(BOOL)closed {
  const MKMapPoint *p = points.points;
  NSUInteger n = points.pointCount;
  for (NSUInteger i = 0; i < n; i++) {
    CGPoint at = [self pointForMapPoint:p[i]];
    if (i) CGPathAddLineToPoint(path, NULL, at.x, at.y);
    else CGPathMoveToPoint(path, NULL, at.x, at.y);
  }
  if (n && closed) CGPathCloseSubpath(path);
}
- (void)_apxAddPolygon:(MKPolygon *)polygon to:(CGMutablePathRef)path {
  [self _apxAdd:polygon to:path closed:YES];
  for (MKPolygon *inside in polygon.interiorPolygons) [self _apxAdd:inside to:path closed:YES];
}
@end
// `code` fills a new path, which becomes the renderer's.
#define CREATE(code)                             \
  -(void)createPath {                            \
    CGMutablePathRef path = CGPathCreateMutable(); \
    code;                                        \
    self.path = path;                            \
    CGPathRelease(path);                         \
  }
#define NO_FILL                                  \
  -(void)fillPath : (CGPathRef)path inContext : (CGContextRef)context {}
@implementation MKPolylineRenderer
- (instancetype)initWithOverlay:(id<MKOverlay>)overlay {
  if ((self = [super initWithOverlay:overlay])) _strokeEnd = 1;
  return self;
}
- (instancetype)initWithPolyline:(MKPolyline *)polyline { return [self initWithOverlay:polyline]; }
- (MKPolyline *)polyline { return (MKPolyline *)self.overlay; }
- (void)setStrokeStart:(CGFloat)v {
  _strokeStart = v;
  [self invalidatePath];
}
- (void)setStrokeEnd:(CGFloat)v {
  _strokeEnd = v;
  [self invalidatePath];
}
// The line from one part of its length to another.
- (void)_apxPiece:(double)from to:(double)to in:(CGMutablePathRef)path {
  MKPolyline *line = self.polyline;
  if (![line isKindOfClass:MKMultiPoint.class] || !(to > from) || line.pointCount < 2) return;
  const MKMapPoint *p = line.points;
  double all = 0, sum = 0;
  for (NSUInteger i = 1, n = line.pointCount; i < n; i++) all += hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y);
  CGPoint at = [self pointForMapPoint:[line _apxPointAt:from]];
  CGPathMoveToPoint(path, NULL, at.x, at.y);
  for (NSUInteger i = 1, n = line.pointCount; i < n && all > 0; i++) {
    sum += hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y);
    if (sum / all <= from) continue;
    if (sum / all >= to) break;
    at = [self pointForMapPoint:p[i]];
    CGPathAddLineToPoint(path, NULL, at.x, at.y);
  }
  at = [self pointForMapPoint:[line _apxPointAt:to]];
  CGPathAddLineToPoint(path, NULL, at.x, at.y);
}
CREATE({
  if (_strokeStart <= 0 && _strokeEnd >= 1) [self _apxAdd:self.polyline to:path closed:NO];
  else [self _apxPiece:MAX(0, _strokeStart) to:MIN(1, _strokeEnd) in:path];
})
NO_FILL
@end
@implementation MKGradientPolylineRenderer
- (void)setColors:(NSArray<UIColor *> *)colors atLocations:(NSArray<NSNumber *> *)locations {
  _colors = [colors copy];
  _locations = [locations copy];
  [self setNeedsDisplay];
}
- (UIColor *)_apxColorAt:(double)part {
  NSUInteger n = MIN(_colors.count, _locations.count);
  if (!n) return self.strokeColor;
  if (part <= _locations[0].doubleValue) return _colors[0];
  for (NSUInteger i = 1; i < n; i++) {
    double a = _locations[i - 1].doubleValue, b = _locations[i].doubleValue;
    if (part > b) continue;
    double f = b > a ? (part - a) / (b - a) : 1, c[4], d[4];
    [_colors[i - 1] getRed:&c[0] green:&c[1] blue:&c[2] alpha:&c[3]];
    [_colors[i] getRed:&d[0] green:&d[1] blue:&d[2] alpha:&d[3]];
    return [UIColor colorWithRed:c[0] + (d[0] - c[0]) * f green:c[1] + (d[1] - c[1]) * f blue:c[2] + (d[2] - c[2]) * f alpha:c[3] + (d[3] - c[3]) * f];
  }
  return _colors[n - 1];
}
// Pieces of one colour each, so short that no step is seen.
- (void)drawMapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale inContext:(CGContextRef)context {
  double from = MAX(0, self.strokeStart), to = MIN(1, self.strokeEnd);
  if (!(to > from) || !_colors.count) return [super drawMapRect:mapRect zoomScale:zoomScale inContext:context];
  MKMapRect r = self.polyline.boundingMapRect;
  int n = (int)MIN(128, MAX(8, (r.size.width + r.size.height) * zoomScale / 6));
  [self applyStrokePropertiesToContext:context atZoomScale:zoomScale];
  for (int i = 0; i < n; i++) {
    double a = from + (to - from) * i / n, b = from + (to - from) * (i + 1) / n;
    CGMutablePathRef path = CGPathCreateMutable();
    [self _apxPiece:a to:MIN(to, b + (to - from) / n / 4) in:path];  // a little over the next one, or a seam is seen
    CGContextSetStrokeColorWithColor(context, [self _apxColorAt:(a + b) / 2].CGColor);
    CGContextSetLineCap(context, i == 0 || i == n - 1 ? self.lineCap : kCGLineCapButt);
    [self strokePath:path inContext:context];
    CGPathRelease(path);
  }
}
@end
@implementation MKPolygonRenderer
- (instancetype)initWithPolygon:(MKPolygon *)polygon { return [self initWithOverlay:polygon]; }
- (MKPolygon *)polygon { return (MKPolygon *)self.overlay; }
CREATE([self _apxAddPolygon:self.polygon to:path])
@end
@implementation MKMultiPolylineRenderer
- (instancetype)initWithMultiPolyline:(MKMultiPolyline *)multiPolyline { return [self initWithOverlay:multiPolyline]; }
- (MKMultiPolyline *)multiPolyline { return (MKMultiPolyline *)self.overlay; }
CREATE({ for (MKPolyline *line in self.multiPolyline.polylines) [self _apxAdd:line to:path closed:NO]; })
NO_FILL
@end
@implementation MKMultiPolygonRenderer
- (instancetype)initWithMultiPolygon:(MKMultiPolygon *)multiPolygon { return [self initWithOverlay:multiPolygon]; }
- (MKMultiPolygon *)multiPolygon { return (MKMultiPolygon *)self.overlay; }
CREATE({ for (MKPolygon *polygon in self.multiPolygon.polygons) [self _apxAddPolygon:polygon to:path]; })
@end
@implementation MKCircleRenderer
- (instancetype)initWithOverlay:(id<MKOverlay>)overlay {
  if ((self = [super initWithOverlay:overlay])) _strokeEnd = 1;
  return self;
}
- (instancetype)initWithCircle:(MKCircle *)circle { return [self initWithOverlay:circle]; }
- (MKCircle *)circle { return (MKCircle *)self.overlay; }
CREATE(CGPathAddEllipseInRect(path, NULL, [self rectForMapRect:self.overlay.boundingMapRect]))
// UNDOCUMENTED: a part of the outline begins at the right and goes clockwise.
- (void)strokePath:(CGPathRef)path inContext:(CGContextRef)context {
  if (_strokeStart <= 0 && _strokeEnd >= 1) return [super strokePath:path inContext:context];
  double from = MAX(0, _strokeStart), to = MIN(1, _strokeEnd);
  if (!(to > from)) return;
  CGRect r = CGPathGetBoundingBox(path);
  CGContextBeginPath(context);
  CGContextAddArc(context, CGRectGetMidX(r), CGRectGetMidY(r), r.size.width / 2, from * 2 * M_PI, to * 2 * M_PI, 0);
  CGContextStrokePath(context);
}
- (void)setStrokeStart:(CGFloat)v {
  _strokeStart = v;
  [self setNeedsDisplay];
}
- (void)setStrokeEnd:(CGFloat)v {
  _strokeEnd = v;
  [self setNeedsDisplay];
}
@end

// ---- Map tiles ----
@implementation MKTileOverlay
- (instancetype)initWithURLTemplate:(NSString *)URLTemplate {
  if ((self = [super init])) {
    _URLTemplate = [URLTemplate copy];
    _tileSize = CGSizeMake(256, 256);
    _minimumZ = 0;
    _maximumZ = 21;
  }
  return self;
}
- (CLLocationCoordinate2D)coordinate { return CLLocationCoordinate2DMake(0, 0); }
- (MKMapRect)boundingMapRect { return MKMapRectWorld; }
- (BOOL)intersectsMapRect:(MKMapRect)mapRect { return MKMapRectIntersectsRect(MKMapRectWorld, mapRect); }
- (NSURL *)URLForTilePath:(MKTileOverlayPath)path {
  if (!_URLTemplate.length) return [NSURL URLWithString:@"about:blank"];
  NSMutableString *s = [_URLTemplate mutableCopy];
  [s replaceOccurrencesOfString:@"{x}" withString:@(path.x).stringValue options:0 range:NSMakeRange(0, s.length)];
  [s replaceOccurrencesOfString:@"{y}" withString:@(path.y).stringValue options:0 range:NSMakeRange(0, s.length)];
  [s replaceOccurrencesOfString:@"{z}" withString:@(path.z).stringValue options:0 range:NSMakeRange(0, s.length)];
  NSInteger sc = path.contentScaleFactor >= 1.5 ? (NSInteger)llround(path.contentScaleFactor) : 1;
  [s replaceOccurrencesOfString:@"{scale}" withString:@(sc).stringValue options:0 range:NSMakeRange(0, s.length)];
  return [NSURL URLWithString:s] ?: [NSURL URLWithString:@"about:blank"];
}
- (void)loadTileAtPath:(MKTileOverlayPath)path result:(void (^)(NSData *, NSError *))result {
  if (!result) return;
  NSURL *url = [self URLForTilePath:path];
  if (!url || [url.absoluteString isEqual:@"about:blank"]) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
      result(nil, [NSError errorWithDomain:MKErrorDomain code:MKErrorUnknown userInfo:nil]);
    });
    return;
  }
  if (url.isFileURL) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
      NSError *err = nil;
      NSData *data = [NSData dataWithContentsOfURL:url options:0 error:&err];
      result(data, err);
    });
    return;
  }
  NSURLSessionDataTask *task =
      [NSURLSession.sharedSession dataTaskWithURL:url
                                completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                                  if (error) { result(nil, error); return; }
                                  NSHTTPURLResponse *http = [response isKindOfClass:NSHTTPURLResponse.class]
                                                                ? (NSHTTPURLResponse *)response : nil;
                                  if (http && (http.statusCode < 200 || http.statusCode >= 300)) {
                                    result(nil, [NSError errorWithDomain:MKErrorDomain code:MKErrorServerFailure
                                                                userInfo:@{@"status" : @(http.statusCode)}]);
                                    return;
                                  }
                                  result(data, nil);
                                }];
  [task resume];
}
@end

enum { MOST_TILES = 128 };  // in one drawing
@implementation MKTileOverlayRenderer {
  NSCache<NSString *, id> *_cache;
  NSMutableSet<NSString *> *_pending;
  NSUInteger _gen;
}
- (instancetype)initWithTileOverlay:(MKTileOverlay *)overlay {
  if ((self = [super initWithOverlay:overlay])) {
    _cache = [NSCache new];
    _cache.countLimit = 2 * MOST_TILES;  // or those that are seen would push each other out, and be loaded again and again
    _pending = [NSMutableSet set];
  }
  return self;
}
- (void)reloadData {
  @synchronized(self) {
    _gen++;
    [_cache removeAllObjects];
    [_pending removeAllObjects];
  }
  [self setNeedsDisplay];
}
- (void)drawMapRect:(MKMapRect)mapRect zoomScale:(MKZoomScale)zoomScale inContext:(CGContextRef)context {
  MKTileOverlay *tile = (MKTileOverlay *)self.overlay;
  if (![tile isKindOfClass:MKTileOverlay.class] || !isfinite(zoomScale) || zoomScale <= 0) return;
  double tileW = tile.tileSize.width > 0 ? tile.tileSize.width : 256.0;
  NSInteger minZ = MAX((NSInteger)0, tile.minimumZ), maxZ = MIN((NSInteger)21, MAX(minZ, tile.maximumZ));
  double rawZ = log2(zoomScale * MKMapSizeWorld.width / tileW);
  NSInteger z = isfinite(rawZ) ? MAX(minZ, MIN(maxZ, (NSInteger)llround(rawZ))) : minZ;
  if (!isfinite(mapRect.origin.x) || !isfinite(mapRect.origin.y) || !(fabs(mapRect.size.width) <= 4 * MKMapSizeWorld.width) || !(fabs(mapRect.size.height) <= 4 * MKMapSizeWorld.height)) return;
  NSInteger count, x0, x1, y0, y1;
  double span;
  for (;; z--) {  // larger tiles where there would be too many
    count = (NSInteger)1 << z, span = MKMapSizeWorld.width / (double)count;
    x0 = (NSInteger)floor(mapRect.origin.x / span), x1 = (NSInteger)floor((mapRect.origin.x + mapRect.size.width - 1e-6) / span);
    y0 = MAX((NSInteger)0, (NSInteger)floor(mapRect.origin.y / span));
    y1 = MIN(count - 1, (NSInteger)floor((mapRect.origin.y + mapRect.size.height - 1e-6) / span));
    if (x1 < x0 || y1 < y0) return;
    if ((x1 - x0 + 1) * (y1 - y0 + 1) <= MOST_TILES) break;
    if (z <= minZ) return;
  }
  CGFloat scale = self.contentScaleFactor;
  UIGraphicsPushContext(context);
  for (NSInteger ty = y0; ty <= y1; ty++) {
    NSInteger py = tile.geometryFlipped ? (count - 1 - ty) : ty;
    for (NSInteger tx = x0; tx <= x1; tx++) {
      NSInteger wx = ((tx % count) + count) % count;
      NSString *key = [NSString stringWithFormat:@"%ld/%ld/%ld@%.0f", (long)z, (long)wx, (long)py, scale];
      id cached = nil;
      BOOL start = NO;
      NSUInteger gen = 0;
      @synchronized(self) {
        cached = [_cache objectForKey:key];
        if (!cached && ![_pending containsObject:key]) {
          [_pending addObject:key];
          start = YES;
          gen = _gen;
        }
      }
      if ([cached isKindOfClass:UIImage.class]) {
        CGRect r = [self rectForMapRect:MKMapRectMake(tx * span, ty * span, span, span)];
        [(UIImage *)cached drawInRect:r];
      } else if (start) {
        MKTileOverlayPath path = {wx, py, z, scale};
        __weak MKTileOverlayRenderer *weak = self;
        [tile loadTileAtPath:path result:^(NSData *data, NSError *error) {
          MKTileOverlayRenderer *s = weak;
          if (!s) return;
          UIImage *img = !error && data.length ? [UIImage imageWithData:data] : nil;
          BOOL changed = NO;
          @synchronized(s) {
            if (s->_gen == gen) {
              [s->_pending removeObject:key];
              [s->_cache setObject:img ?: (id)NSNull.null forKey:key];
              changed = img != nil;
            }
          }
          if (changed) [s setNeedsDisplay];
        }];
      }
    }
  }
  UIGraphicsPopContext();
}
@end
