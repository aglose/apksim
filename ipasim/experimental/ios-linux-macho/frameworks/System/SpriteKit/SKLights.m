// Lights: how bright they make a sprite, and the shadows behind what stands in their way.
#import "SpriteKit_Private.h"

static int alive;  // how many lights there are at all: without any, nobody looks for them
@implementation SKLightNode
+ (NSArray *)_apxKeys { return [@[@"enabled", @"categoryBitMask", @"ambientColor", @"lightColor", @"shadowColor", @"falloff"] arrayByAddingObjectsFromArray:[super _apxKeys]]; }
- (instancetype)init {
  if ((self = [super init])) {
    _enabled = YES;
    _categoryBitMask = 1;
    _ambientColor = UIColor.blackColor;
    _lightColor = UIColor.whiteColor;
    _shadowColor = [UIColor.blackColor colorWithAlphaComponent:0.5];
    _falloff = 1;
    __atomic_add_fetch(&alive, 1, __ATOMIC_RELAXED);
  }
  return self;
}
- (void)dealloc { __atomic_sub_fetch(&alive, 1, __ATOMIC_RELAXED); }
#define SET(type, name, set) - (void)set:(type)v { _##name = v, CHANGED(); }
SET(BOOL, enabled, setEnabled)
SET(uint32_t, categoryBitMask, setCategoryBitMask)
SET(UIColor *, ambientColor, setAmbientColor)
SET(UIColor *, lightColor, setLightColor)
SET(UIColor *, shadowColor, setShadowColor)
SET(CGFloat, falloff, setFalloff)
@end

enum { kLights = 16 };
typedef struct {
  CGPoint at;  // in the scene
  float light[3], ambient[3], shadow[4], falloff, z;
  uint32_t mask;
} Light;
typedef struct {
  Light light[kLights];
  int count;
  float height;
  __unsafe_unretained NSMutableArray *fallen;  // @[number of the light, UIBezierPath in the scene]: the shadows drawn so far
} Lights;
static Lights now;

static float heightOf(SKNode *n) {
  float z = 0;
  for (; n; n = n.parent) z += n.zPosition;
  return z;
}
static void collect(SKNode *n, Lights *all) {
  if (n.hidden || all->count == kLights) return;
  if ([n isKindOfClass:SKLightNode.class] && ((SKLightNode *)n).enabled) {
    SKLightNode *l = (SKLightNode *)n;
    Light *to = &all->light[all->count++];
    CGT t = ApxSKToScene(l);
    CGFloat v[3][4] = {{0}};
    UIColor *colors[3] = {l.lightColor, l.ambientColor, l.shadowColor};
    for (int i = 0; i < 3; i++) [colors[i] getRed:v[i] green:v[i] + 1 blue:v[i] + 2 alpha:v[i] + 3];
    *to = (Light){.at = {t.tx, t.ty}, .falloff = MAX(0, l.falloff), .z = heightOf(l), .mask = l.categoryBitMask};
    for (int i = 0; i < 4; i++) {
      if (i < 3) to->light[i] = v[0][i], to->ambient[i] = v[1][i];
      to->shadow[i] = v[2][i];
    }
  }
  for (SKNode *k in n.children) collect(k, all);
}
// UNDOCUMENTED: a light hangs above the plane of the scene, a quarter of the scene's longer side high.
void ApxSKWithLights(SKNode *node, void (^draw)(void)) {
  Lights before = now;
  NSMutableArray *fallen = [NSMutableArray new];
  now = (Lights){.fallen = fallen};
  if (__atomic_load_n(&alive, __ATOMIC_RELAXED)) {
    SKNode *top = node;
    while (top.parent) top = top.parent;
    CGSize s = [top isKindOfClass:SKScene.class] ? ((SKScene *)top).size : CGSizeMake(1024, 1024);
    now.height = MAX(1, MAX(s.width, s.height) / 4);
    collect(top, &now);
  }
  draw();
  now = before;
  [fallen removeAllObjects];
}
BOOL ApxSKLitBy(uint32_t mask) {
  for (int i = 0; i < now.count; i++) if (now.light[i].mask & mask) return YES;
  return NO;
}

// Brightness: the ambient light, and for each light the cosine of the angle in which it comes, less with the distance.
// UNDOCUMENTED: that is (height / distance) to the falloff; a normal map adds a highlight of a quarter of the light, to the 32nd power.
void ApxSKLight(CGContextRef c, CGRect area, SKNode *node, uint32_t lit, uint32_t shadowed, void (^normals)(CGContextRef)) {
  uint8_t *out = CGBitmapContextGetData(c);
  int w = (int)CGBitmapContextGetWidth(c), h = (int)CGBitmapContextGetHeight(c);
  size_t row = CGBitmapContextGetBytesPerRow(c);
  CGT t = ApxSKToScene(node);
  if (!out || w < 1 || h < 1 || !(area.size.width > 0) || !(area.size.height > 0)) return;
  CGImageRef picture = normals ? ApxSKPictureOf(area, w, h, normals) : NULL;
  ApxSKPixels *map = picture ? [ApxSKPixels of:picture] : nil;
  CGImageRelease(picture);
  if (map && (map->_w != w || map->_h != h)) map = nil;
  ApxSKPixels *shade[kLights] = {nil};
  float z = heightOf(node);
  if (shadowed && t.a * t.d - t.b * t.c) for (int i = 0; i < now.count; i++) {
    if (!(now.light[i].mask & shadowed & lit) || z >= now.light[i].z) continue;
    CGMutablePathRef all = CGPathCreateMutable();
    CGT back = CGAffineTransformInvert(t);
    for (NSArray *f in now.fallen) if ([f[0] intValue] == i) CGPathAddPath(all, &back, ((UIBezierPath *)f[1]).CGPath);
    CGImageRef dark = CGPathIsEmpty(all) ? NULL : ApxSKPictureOf(area, w, h, ^(CGContextRef d) { CGContextAddPath(d, all), CGContextFillPath(d); });
    CGPathRelease(all);
    if (dark) shade[i] = [ApxSKPixels of:dark];
    CGImageRelease(dark);
    if (shade[i] && (shade[i]->_w != w || shade[i]->_h != h)) shade[i] = nil;
  }
  double sx = hypot(t.a, t.b) ?: 1, sy = hypot(t.c, t.d) ?: 1;
  float ax = t.a / sx, ay = t.b / sx, bx = t.c / sy, by = t.d / sy, H = now.height;
  const uint8_t *covers[kLights] = {NULL};
  size_t rows[kLights] = {0};
  for (int i = 0; i < kLights; i++) if (shade[i]) covers[i] = shade[i]->_p, rows[i] = shade[i]->_row;
  const uint8_t *const *cover = covers;
  const size_t *step = rows;
  const uint8_t *facing = map ? map->_p : NULL;
  size_t facingRow = map ? map->_row : 0;
  Lights all = now;
  all.fallen = nil;
  dispatch_apply((size_t)(h + 15) / 16, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(size_t part) {
    for (int y = (int)part * 16; y < h && y < (int)part * 16 + 16; y++)
      for (int x = 0; x < w; x++) {
        uint8_t *p = out + (size_t)y * row + (size_t)x * 4;
        if (!p[3]) continue;
        double px = area.origin.x + (x + .5) / w * area.size.width, py = area.origin.y + (1 - (y + .5) / h) * area.size.height;
        double X = t.a * px + t.c * py + t.tx, Y = t.b * px + t.d * py + t.ty;
        float n[3] = {0, 0, 1}, sum[3] = {0}, shine[3] = {0};
        const uint8_t *q = facing ? facing + (size_t)y * facingRow + (size_t)x * 4 : NULL;
        if (q && q[3] > 127) {
          float a = q[0] / 127.5f - 1, b = q[1] / 127.5f - 1, k = q[2] / 127.5f - 1, l = sqrtf(a * a + b * b + k * k);
          if (l > .01f) n[0] = (a * ax + b * bx) / l, n[1] = (a * ay + b * by) / l, n[2] = k / l;
        }
        for (int i = 0; i < all.count; i++) {
          const Light *l = &all.light[i];
          if (!(l->mask & lit)) continue;
          float dx = l->at.x - X, dy = l->at.y - Y, D = sqrtf(dx * dx + dy * dy + H * H), far = l->falloff == 1 ? H / D : powf(H / D, l->falloff);
          float turned = fmaxf(0, (n[0] * dx + n[1] * dy + n[2] * H) / D) * far, dark = cover[i] ? cover[i][(size_t)y * step[i] + (size_t)x * 4 + 3] / 255.f * l->shadow[3] : 0, glint = 0;
          if (q) {
            float m = sqrtf(dx * dx + dy * dy + (H + D) * (H + D));
            glint = .25f * powf(fmaxf(0, (n[0] * dx + n[1] * dy + n[2] * (H + D)) / m), 32) * far * (1 - dark);
          }
          for (int k = 0; k < 3; k++) sum[k] += l->ambient[k] + turned * (l->light[k] * (1 - dark) + l->shadow[k] * dark), shine[k] += glint * l->light[k];
        }
        for (int k = 0; k < 3; k++) p[k] = (uint8_t)fminf(p[3], p[k] * sum[k] + p[3] * shine[k] + .5f);
      }
  });
}

// ---- Shadows ----
static double cross(ApxV2 o, ApxV2 a, ApxV2 b) { return (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x); }
static int byPlace(const void *a, const void *b) {
  const ApxV2 *p = a, *q = b;
  return p->x < q->x ? -1 : p->x > q->x ? 1 : p->y < q->y ? -1 : p->y > q->y;
}
static void around(CGMutablePathRef to, ApxV2 *p, int n) {  // adds the convex shape around the points, always turning the same way
  ApxV2 h[4 * APX_SHAPE + 2];
  int k = 0;
  qsort(p, n, sizeof *p, byPlace);
  for (int i = 0; i < n; i++) {
    while (k > 1 && cross(h[k - 2], h[k - 1], p[i]) <= 0) k--;
    h[k++] = p[i];
  }
  for (int i = n - 2, least = k + 1; i >= 0; i--) {
    while (k >= least && cross(h[k - 2], h[k - 1], p[i]) <= 0) k--;
    h[k++] = p[i];
  }
  for (int i = 0; i < k - 1; i++) i ? CGPathAddLineToPoint(to, NULL, h[i].x, h[i].y) : CGPathMoveToPoint(to, NULL, h[i].x, h[i].y);
  if (k > 1) CGPathCloseSubpath(to);
}
void ApxSKShadow(CGContextRef c, SKNode *node, uint32_t mask, NSData *shapes) {
  CGT t = ApxSKToScene(node);
  if (!(t.a * t.d - t.b * t.c)) return;
  CGT back = CGAffineTransformInvert(t);
  const ApxShape *s = shapes.bytes;
  NSUInteger count = shapes.length / sizeof *s;
  double reach = 80 * now.height;  // far outside of the scene
  for (int i = 0; i < now.count; i++) {
    const Light *l = &now.light[i];
    if (!(l->mask & mask)) continue;
    CGMutablePathRef all = CGPathCreateMutable();
    for (NSUInteger k = 0; k < count; k++) {
      ApxV2 p[2 * APX_SHAPE];
      int n = 0, left = 0, right = 0;
      for (int j = 0; j < s[k].n; j++) {
        CGPoint q = CGPointApplyAffineTransform(CGPointMake(s[k].p[j].x, s[k].p[j].y), t);
        double dx = q.x - l->at.x, dy = q.y - l->at.y, d = hypot(dx, dy) ?: 1;
        p[n++] = (ApxV2){q.x, q.y}, p[n++] = (ApxV2){q.x + dx / d * reach, q.y + dy / d * reach};
      }
      for (int j = 0; j < s[k].n; j++) {
        double side = cross(p[2 * j], p[2 * ((j + 1) % s[k].n)], (ApxV2){l->at.x, l->at.y});
        left += side > 0, right += side < 0;
      }
      if (s[k].n > 1 && (s[k].n == 2 || (left && right))) around(all, p, n);  // not of a shape that the light is in
    }
    if (!CGPathIsEmpty(all)) {
      CGContextSaveGState(c);
      CGContextSetAlpha(c, 1);
      CGContextSetBlendMode(c, kCGBlendModeNormal);
      CGContextConcatCTM(c, back);
      CGContextSetRGBFillColor(c, l->shadow[0], l->shadow[1], l->shadow[2], l->shadow[3]);
      CGContextAddPath(c, all);
      CGContextFillPath(c);
      CGContextRestoreGState(c);
      [now.fallen addObject:@[@(i), [UIBezierPath bezierPathWithCGPath:all]]];
    }
    CGPathRelease(all);
  }
}
