// Warps: a grid over a picture, and where its corners are to go.
#import "SpriteKit_Private.h"

@implementation SKWarpGeometry
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone { return self; }  // it never changes
- (instancetype)initWithCoder:(NSCoder *)coder { return [super init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
@end

enum { kMostVertices = 1 << 16 };
@implementation SKWarpGeometryGrid {
 @public
  NSData *_from, *_to;  // vector_float2 each, the lowest row first
}
+ (instancetype)grid { return [[self alloc] init]; }
+ (instancetype)gridWithColumns:(NSInteger)c rows:(NSInteger)r { return [[self alloc] initWithColumns:c rows:r sourcePositions:NULL destPositions:NULL]; }
+ (instancetype)gridWithColumns:(NSInteger)c rows:(NSInteger)r sourcePositions:(const vector_float2 *)from destPositions:(const vector_float2 *)to {
  return [[self alloc] initWithColumns:c rows:r sourcePositions:from destPositions:to];
}
- (instancetype)init { return [self initWithColumns:0 rows:0 sourcePositions:NULL destPositions:NULL]; }
- (instancetype)initWithColumns:(NSInteger)c rows:(NSInteger)r sourcePositions:(const vector_float2 *)from destPositions:(const vector_float2 *)to {
  if (c < 0 || r < 0 || c > kMostVertices || r > kMostVertices || (c + 1) * (r + 1) > kMostVertices) return nil;
  if (!(self = [super init])) return nil;
  _numberOfColumns = c, _numberOfRows = r;
  NSUInteger size = (NSUInteger)self.vertexCount * sizeof(vector_float2);
  NSMutableData *even = nil;
  if (!from || !to) {
    even = [NSMutableData dataWithLength:size];
    vector_float2 *p = even.mutableBytes;
    for (NSInteger y = 0; y <= r; y++) for (NSInteger x = 0; x <= c; x++) *p++ = (vector_float2){c ? x / (float)c : 0, r ? y / (float)r : 0};
  }
  _from = from ? [NSData dataWithBytes:from length:size] : even;
  _to = to ? [NSData dataWithBytes:to length:size] : even;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSInteger c = [coder decodeIntegerForKey:@"columns"], r = [coder decodeIntegerForKey:@"rows"];
  NSData *from = [coder decodeObjectOfClass:NSData.class forKey:@"source"], *to = [coder decodeObjectOfClass:NSData.class forKey:@"dest"];
  if (c < 0 || r < 0 || c > kMostVertices || r > kMostVertices || from.length != (NSUInteger)((c + 1) * (r + 1)) * sizeof(vector_float2) || to.length != from.length) return nil;
  return [self initWithColumns:c rows:r sourcePositions:from.bytes destPositions:to.bytes];
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeInteger:_numberOfColumns forKey:@"columns"], [coder encodeInteger:_numberOfRows forKey:@"rows"];
  [coder encodeObject:_from forKey:@"source"], [coder encodeObject:_to forKey:@"dest"];
}
- (NSInteger)vertexCount { return (_numberOfColumns + 1) * (_numberOfRows + 1); }
static vector_float2 at(NSData *all, NSInteger i) {
  if (i < 0 || (NSUInteger)i >= all.length / sizeof(vector_float2)) [NSException raise:NSRangeException format:@"SKWarpGeometryGrid: there is no vertex %ld", (long)i];
  return ((const vector_float2 *)all.bytes)[i];
}
- (vector_float2)sourcePositionAtIndex:(NSInteger)i { return at(_from, i); }
- (vector_float2)destPositionAtIndex:(NSInteger)i { return at(_to, i); }
- (instancetype)gridByReplacingSourcePositions:(const vector_float2 *)from { return [[self.class alloc] initWithColumns:_numberOfColumns rows:_numberOfRows sourcePositions:from destPositions:_to.bytes]; }
- (instancetype)gridByReplacingDestPositions:(const vector_float2 *)to { return [[self.class alloc] initWithColumns:_numberOfColumns rows:_numberOfRows sourcePositions:_from.bytes destPositions:to]; }
- (BOOL)isEqual:(id)o {
  SKWarpGeometryGrid *g = o;
  return o == self || ([o isKindOfClass:SKWarpGeometryGrid.class] && g.numberOfColumns == _numberOfColumns && [g->_from isEqual:_from] && [g->_to isEqual:_to]);
}
- (NSUInteger)hash { return _to.hash; }
@end

SKWarpGeometry *ApxSKWarpBetween(SKWarpGeometry *a, SKWarpGeometry *b, double t) {
  SKWarpGeometryGrid *p = (id)a, *q = (id)b;
  if (![b isKindOfClass:SKWarpGeometryGrid.class]) return nil;
  if (!a) p = [SKWarpGeometryGrid gridWithColumns:q.numberOfColumns rows:q.numberOfRows];
  if (![p isKindOfClass:SKWarpGeometryGrid.class] || p.numberOfColumns != q.numberOfColumns || p.numberOfRows != q.numberOfRows) return nil;
  if (t >= 1) return b;
  NSMutableData *mixed[2];
  NSData *from[2][2] = {{p->_from, q->_from}, {p->_to, q->_to}};
  for (int i = 0; i < 2; i++) {
    mixed[i] = [from[i][0] mutableCopy];
    vector_float2 *to = mixed[i].mutableBytes;
    const vector_float2 *end = from[i][1].bytes;
    for (NSInteger k = 0; k < p.vertexCount; k++) to[k] += (end[k] - to[k]) * (float)t;
  }
  return [SKWarpGeometryGrid gridWithColumns:p.numberOfColumns rows:p.numberOfRows sourcePositions:mixed[0].bytes destPositions:mixed[1].bytes];
}
CGRect ApxSKWarpedArea(CGRect area, SKWarpGeometry *warp) {
  SKWarpGeometryGrid *g = (id)warp;
  if (!warp || CGRectIsNull(area) || ![warp isKindOfClass:SKWarpGeometryGrid.class] || !g.numberOfColumns || !g.numberOfRows) return area;
  double l = HUGE_VAL, r = -HUGE_VAL, b = HUGE_VAL, t = -HUGE_VAL;
  const vector_float2 *p = g->_to.bytes;
  for (NSInteger i = 0; i < g.vertexCount; i++) l = fmin(l, p[i].x), r = fmax(r, p[i].x), b = fmin(b, p[i].y), t = fmax(t, p[i].y);
  if (!isfinite(r - l + t - b) || r - l > 1000 || t - b > 1000) return CGRectNull;
  return CGRectMake(area.origin.x + l * area.size.width, area.origin.y + b * area.size.height, (r - l) * area.size.width, (t - b) * area.size.height);
}

typedef struct { float x, y, u, v; } Corner;  // in pixels of the target, the first row at the top; u and v in those of the picture
static void triangle(uint8_t *out, size_t row, int w, int h, const Corner k[3], const ApxSKPixels *from, BOOL near) {
  double whole = (double)(k[1].x - k[0].x) * (k[2].y - k[0].y) - (double)(k[1].y - k[0].y) * (k[2].x - k[0].x);
  if (!(fabs(whole) > 1e-9)) return;
  int x0 = MAX(0, floorf(fminf(k[0].x, fminf(k[1].x, k[2].x)))), x1 = MIN(w - 1, ceilf(fmaxf(k[0].x, fmaxf(k[1].x, k[2].x))));
  int y0 = MAX(0, floorf(fminf(k[0].y, fminf(k[1].y, k[2].y)))), y1 = MIN(h - 1, ceilf(fmaxf(k[0].y, fmaxf(k[1].y, k[2].y))));
  double sign = whole > 0 ? 1 : -1;
  for (int y = y0; y <= y1; y++)
    for (int x = x0; x <= x1; x++) {
      double e[3];
      bool in = true;
      for (int i = 0; i < 3 && in; i++) {
        const Corner *a = &k[(i + 1) % 3], *b = &k[(i + 2) % 3];
        double dx = (b->x - a->x) * sign, dy = (b->y - a->y) * sign;
        e[i] = ((double)(b->x - a->x) * (y + .5 - a->y) - (double)(b->y - a->y) * (x + .5 - a->x)) * sign;
        in = e[i] > 0 || (e[i] == 0 && (dy > 0 || (dy == 0 && dx < 0)));  // a pixel on an edge belongs to one side of it
      }
      if (!in) continue;
      double u = 0, v = 0;
      for (int i = 0; i < 3; i++) u += e[i] / fabs(whole) * k[i].u, v += e[i] / fabs(whole) * k[i].v;
      float c[4] = {0};
      double fx = u - .5, fy = v - .5;
      int ix = near ? (int)floor(u) : (int)floor(fx), iy = near ? (int)floor(v) : (int)floor(fy);
      fx = near ? 0 : fx - ix, fy = near ? 0 : fy - iy;
      for (int i = 0; i < (near ? 1 : 4); i++) {
        int sx = MAX(0, MIN(from->_w - 1, ix + (i & 1))), sy = MAX(0, MIN(from->_h - 1, iy + (i >> 1)));
        float part = (i & 1 ? fx : 1 - fx) * (i >> 1 ? fy : 1 - fy);
        const uint8_t *s = from->_p + (size_t)sy * from->_row + (size_t)sx * 4;
        for (int j = 0; j < 4; j++) c[j] += s[j] * part;
      }
      uint8_t *p = out + (size_t)y * row + (size_t)x * 4;
      for (int j = 0; j < 4; j++) p[j] = (uint8_t)fminf(255, c[j] + p[j] * (1 - c[3] / 255) + .5f);
    }
}
// Each cell is divided `levels` times into four; a place in it goes where its share of the cell's four corners says.
// UNDOCUMENTED: that, and that three levels are the default, five the most.
void ApxSKWarp(CGContextRef c, CGRect area, CGImageRef image, SKWarpGeometry *warp, NSInteger levels, BOOL near) {
  SKWarpGeometryGrid *g = (id)warp;
  CGRect to = ApxSKWarpedArea(area, warp);
  ApxSKPixels *from = [ApxSKPixels of:image];
  if (!from) return;
  if (![warp isKindOfClass:SKWarpGeometryGrid.class] || !g.numberOfColumns || !g.numberOfRows) return CGContextDrawImage(c, area, image);
  NSInteger columns = g.numberOfColumns, rows = g.numberOfRows;
  int parts = 1 << MAX(0, MIN(5, levels));
  while (parts > 1 && columns * rows * parts * parts > 200000) parts /= 2;
  const vector_float2 *s = g->_from.bytes, *d = g->_to.bytes;
  CGFloat scale = 2 * ApxSKScale(c);  // twice as fine as it is seen, for smooth edges
  if (MAX(to.size.width, to.size.height) * scale > 2048) scale = 2048 / MAX(to.size.width, to.size.height);
  CGImageRef picture = ApxSKPicture(to, &scale, ^(CGContextRef e) {
    uint8_t *out = CGBitmapContextGetData(e);
    int w = (int)CGBitmapContextGetWidth(e), h = (int)CGBitmapContextGetHeight(e);
    size_t row = CGBitmapContextGetBytesPerRow(e);
    if (!out) return;
    for (NSInteger y = 0; y < rows; y++)
      for (NSInteger x = 0; x < columns; x++) {
        NSInteger i = y * (columns + 1) + x, all[4] = {i, i + 1, i + columns + 1, i + columns + 2};
        for (int n = 0; n < parts * parts; n++) {
          Corner k[4];
          for (int m = 0; m < 4; m++) {
            float fx = (n % parts + (m & 1)) / (float)parts, fy = (n / parts + (m >> 1)) / (float)parts, share[4] = {(1 - fx) * (1 - fy), fx * (1 - fy), (1 - fx) * fy, fx * fy};
            vector_float2 a = 0, b = 0;
            for (int j = 0; j < 4; j++) a += s[all[j]] * share[j], b += d[all[j]] * share[j];
            k[m] = (Corner){(area.origin.x + b.x * area.size.width - to.origin.x) / to.size.width * w, (1 - (area.origin.y + b.y * area.size.height - to.origin.y) / to.size.height) * h,
                            a.x * from->_w, (1 - a.y) * from->_h};
          }
          triangle(out, row, w, h, (Corner[]){k[0], k[1], k[2]}, from, near);
          triangle(out, row, w, h, (Corner[]){k[2], k[1], k[3]}, from, near);
        }
      }
  });
  if (picture) CGContextDrawImage(c, to, picture);
  CGImageRelease(picture);
}
