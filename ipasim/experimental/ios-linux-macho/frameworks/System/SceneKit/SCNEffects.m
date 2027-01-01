// The photometry files of lights, the light that probes see, and what the settings of a camera come to for Effects.c.
#import "SceneKit_Private.h"
#import "Shader_Private.h"

// ---- IES (the text format of ANSI/IES LM-63) ----
@implementation ApxSCNProfile
+ (ApxSCNProfile *)of:(NSURL *)url {
  static NSCache *known;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ known = [NSCache new], known.countLimit = 32; });
  if (!url) return nil;
  id p = [known objectForKey:url];
  if (!p) {
    NSData *d = url.isFileURL ? [NSData dataWithContentsOfURL:url] : nil;
    p = d.length < 8 << 20 ? [self ofData:d] : nil;
    if (!p) NSLog(@"SCNLight: %@ is not a photometry file that can be read", url.lastPathComponent);
    [known setObject:p ?: NSNull.null forKey:url];
  }
  return p == NSNull.null ? nil : p;
}
+ (ApxSCNProfile *)ofData:(NSData *)data {
  NSString *text = data.length ? [[NSString alloc] initWithData:data encoding:NSISOLatin1StringEncoding] : nil;
  NSRange tilt = text ? [text rangeOfString:@"TILT="] : NSMakeRange(NSNotFound, 0);
  if (tilt.location == NSNotFound) return nil;
  NSRange line = [text lineRangeForRange:tilt];
  BOOL included = [[text substringWithRange:line] rangeOfString:@"INCLUDE"].location != NSNotFound;
  const char *s = [text substringFromIndex:NSMaxRange(line)].UTF8String;
  __block const char *at = s;
  __block BOOL good = YES;
  double (^next)(void) = ^double {
    while (*at == ',' || *at == ' ' || *at == '\t' || *at == '\r' || *at == '\n') at++;
    char *end;
    double v = strtod(at, &end);
    if (end == at || !isfinite(v)) return good = NO, 0.;
    at = end;
    return v;
  };
  if (included) {  // how the lamp dims when it is tilted: which way, how many angles, the angles and the factors
    next();
    double n = next();
    if (!(n >= 0 && n <= 1000)) return nil;
    for (int i = 0; i < 2 * (int)n && good; i++) next();
  }
  double head[13];  // lamps, lumens, factor, vertical angles, horizontal angles, type, units, width, length, height, ballast, future use, watts
  for (int i = 0; i < 13; i++) head[i] = next();
  if (!good || !(head[3] >= 1 && head[3] <= 2000) || !(head[4] >= 1 && head[4] <= 2000)) return nil;
  int type = head[5];  // 1: C, planes through the axis that points down; 2: B and 3: A, planes through an axis across the beam
  if (type != head[5] || type < 1 || type > 3) return nil;
  int nv = head[3], nh = head[4];
  NSMutableData *room = [NSMutableData dataWithLength:(nv + nh + (size_t)nv * nh) * 8];
  double *v = room.mutableBytes, *h = v + nv, *c = h + nh, most = 0;
  for (int i = 0; i < nv + nh + nv * nh && good; i++) v[i] = next();
  if (!good) return nil;
  for (int i = 1; i < nv; i++) if (v[i] <= v[i - 1]) return nil;
  for (int i = 1; i < nh; i++) if (h[i] <= h[i - 1]) return nil;
  for (int i = 0; i < nv * nh; i++) most = MAX(most, c[i]);
  if (!(most > 0)) return nil;
  ApxSCNProfile *p = [self new];
  double last = h[nh - 1];
  for (int j = 0; j < ApxProfileRound; j++)
    for (int i = 0; i < ApxProfileHigh; i++) {
      double a = i * 180. / (ApxProfileHigh - 1), r = j * 360. / ApxProfileRound;
      if (type != 1) {  // the beam is where both angles are 0. Without angles below 0 the other side is the same
        double x = sin(a * M_PI / 180) * cos(r * M_PI / 180), y = sin(a * M_PI / 180) * sin(r * M_PI / 180), z = cos(a * M_PI / 180);
        a = (type == 3 ? asin(MAX(-1, MIN(1, y))) : atan2(y, z)) * 180 / M_PI, r = (type == 3 ? atan2(x, z) : asin(MAX(-1, MIN(1, x)))) * 180 / M_PI;
        if (v[0] >= 0) a = fabs(a);
        if (h[0] >= 0) r = fabs(r);
        if (nh > 1 && (r < h[0] - 1e-6 || r > last + 1e-6)) continue;
      }
      if (a < v[0] - 1e-6 || a > v[nv - 1] + 1e-6) continue;  // nothing shines there
      // one plane is all around, 90 degrees are a quarter and 180 a half that repeat mirrored
      if (type != 1) ;
      else if (last <= 0) r = 0;
      else if (last <= 90) r = fmod(r, 180), r = r > 90 ? 180 - r : r;
      else if (last <= 180 && h[0] < 90) r = r > 180 ? 360 - r : r;
      else if (last <= 270 && h[0] >= 90) r = r < 90 ? 180 - r : r > 270 ? 540 - r : r;
      int x = 0, y = 0;
      while (x + 2 < nh && h[x + 1] <= r) x++;
      while (y + 2 < nv && v[y + 1] <= a) y++;
      int x1 = MIN(x + 1, nh - 1), y1 = MIN(y + 1, nv - 1);
      double fx = x1 > x ? MIN(1, MAX(0, (r - h[x]) / (h[x1] - h[x]))) : 0, fy = y1 > y ? MIN(1, MAX(0, (a - v[y]) / (v[y1] - v[y]))) : 0;
      double low = c[x * nv + y] * (1 - fy) + c[x * nv + y1] * fy, high = c[x1 * nv + y] * (1 - fy) + c[x1 * nv + y1] * fy;
      p->values[j][i] = MAX(0, low + (high - low) * fx) / most;  // UNDOCUMENTED: the intensity of the light is that of the brightest direction
    }
  return p;
}
@end

// ---- Color tables ----
@interface ApxSCNTable : NSObject {
 @public
  int size;
  V4 *cells;
}
@end
@implementation ApxSCNTable
- (void)dealloc { free(cells); }
+ (ApxSCNTable *)of:(id)v {
  static NSMapTable *known;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ known = [NSMapTable weakToStrongObjectsMapTable]; });
  ApxSCNTable *t;
  @synchronized(known) { t = [known objectForKey:v]; }
  if (t) return t->size ? t : nil;
  t = [ApxSCNTable new];
  if ([v conformsToProtocol:@protocol(MTLTexture)] && [v textureType] == MTLTextureType3D) {
    id<MTLTexture> x = v;
    NSUInteger n = x.width;
    BOOL bgra = x.pixelFormat == MTLPixelFormatBGRA8Unorm || x.pixelFormat == MTLPixelFormatBGRA8Unorm_sRGB, floats = x.pixelFormat == MTLPixelFormatRGBA32Float;
    if (n < 2 || n > 64 || x.height != n || x.depth != n || (!bgra && !floats && x.pixelFormat != MTLPixelFormatRGBA8Unorm && x.pixelFormat != MTLPixelFormatRGBA8Unorm_sRGB)) apx_gap("SceneKit: a color table in a texture has up to 64 steps of four bytes or floats");
    else if (!posix_memalign((void **)&t->cells, 16, n * n * n * sizeof *t->cells)) {
      size_t each = floats ? 16 : 4;
      NSMutableData *d = [NSMutableData dataWithLength:n * n * n * each];
      [x getBytes:d.mutableBytes bytesPerRow:n * each bytesPerImage:n * n * each fromRegion:MTLRegionMake3D(0, 0, 0, n, n, n) mipmapLevel:0 slice:0];
      const uint8_t *p = d.bytes;
      const float *f = d.bytes;
      for (size_t i = 0; i < n * n * n; i++, p += 4, f += 4) {
        V3 c = floats ? (V3){f[0], f[1], f[2]} : (V3){p[bgra ? 2 : 0], p[1], p[bgra ? 0 : 2]} / 255.f;
        t->cells[i] = (V4){apx_linear(c.x), apx_linear(c.y), apx_linear(c.z), 1};
      }
      t->size = (int)n;
    }
  } else {
    ApxSCNPicture *p = [ApxSCNPicture of:v];
    int n = p ? p->image.height : 0;
    if (n < 2 || n > 64 || p->image.width != n * n) { if (p) apx_gap("SceneKit: a color table in a picture has as many squares beside each other as each has rows, 64 at most"); }
    else if (!posix_memalign((void **)&t->cells, 16, (size_t)n * n * n * sizeof *t->cells)) {
      for (int b = 0; b < n; b++) for (int g = 0; g < n; g++) for (int r = 0; r < n; r++) {
        const uint8_t *q = p->image.level[0] + 4 * ((size_t)g * n * n + b * n + r);
        t->cells[((size_t)b * n + g) * n + r] = (V4){apx_linear(q[0] / 255.f), apx_linear(q[1] / 255.f), apx_linear(q[2] / 255.f), 1};
      }
      t->size = n;
    }
  }
  if (![v isKindOfClass:CALayer.class]) @synchronized(known) { [known setObject:t forKey:v]; }
  return t->size ? t : nil;
}
@end

@implementation SCNCamera (ApxEffects)
- (BOOL)_apxEffects:(ApxEffects *)e height:(double)pixels time:(double)time keep:(NSMutableArray *)keep {
  *e = (ApxEffects){.focus_samples = (int)MIN(128, MAX(1, self.focalBlurSampleCount)), .blades = (int)MIN(100, MAX(0, self.apertureBladeCount)), .focus_most = 64, .balance = {1, 1, 1}};
  if (self.wantsDepthOfField && self.fStop > 0) {
    // The circle that a point becomes behind a thin lens. UNDOCUMENTED: a unit of the scene is a meter, as the lens is measured in millimeters
    double f = self.focalLength, at = MAX(self.focusDistance * 1000, f * 1.01);
    e->focus = APX_LENS, e->focus_at = at / 1000, e->focus_scale = f * f / self.fStop / (at - f) / 2 / MAX(1e-3, self.sensorHeight) * pixels;
  } else if (self.focalBlurRadius > 0)  // UNDOCUMENTED: the aperture is how much of the distance the change from sharp to blurred takes
    e->focus = APX_RANGE, e->focus_at = self.focalDistance, e->focus_range = MAX(0, self.focalSize), e->focus_soft = MAX(0, self.aperture) * self.focalDistance, e->focus_most = self.focalBlurRadius;
  if (self.wantsHDR) {
    e->fringe = self.colorFringeIntensity, e->fringe_strength = self.colorFringeStrength;
    SCNMaterialProperty *g = self.colorGrading;
    ApxSCNTable *t = g->_apxSet && g.contents ? [ApxSCNTable of:g.contents] : nil;
    if (t) [keep addObject:t], e->grading = t->cells, e->grading_size = t->size;
  }
  e->grain = MAX(0, self.grainIntensity), e->grain_scale = self.grainScale, e->grain_colored = self.grainIsColored, e->seed = (uint32_t)(uint64_t)(fmod(fabs(time), 1e6) * 1000);
  double warm = MIN(100, MAX(-100, self.whiteBalanceTemperature)) / 100, tint = MIN(100, MAX(-100, self.whiteBalanceTint)) / 100;
  if (warm != 0 || tint != 0) e->balances = 1, e->balance = (V3){1 + 0.4 * warm, 1 - 0.4 * tint, 1 - 0.4 * warm};  // UNDOCUMENTED: from -100 to 100; up is warmer, and more magenta
  return e->focus || (e->fringe > 0 && e->fringe_strength != 0) || e->grading || e->grain > 0 || e->balances;
}
- (BOOL)_apxOcclusion:(ApxOcclusion *)o {
  *o = (ApxOcclusion){self.screenSpaceAmbientOcclusionIntensity, self.screenSpaceAmbientOcclusionRadius, self.screenSpaceAmbientOcclusionBias, self.screenSpaceAmbientOcclusionDepthThreshold, self.screenSpaceAmbientOcclusionNormalThreshold};
  return o->intensity > 0 && o->radius > 0 && o->threshold > 0;
}
@end

// ---- Probes ----
static void harmonics(V3 d, float h[9]) {
  h[0] = 0.282095f, h[1] = 0.488603f * d.y, h[2] = 0.488603f * d.z, h[3] = 0.488603f * d.x, h[4] = 1.092548f * d.x * d.y, h[5] = 1.092548f * d.y * d.z;
  h[6] = 0.315392f * (3 * d.z * d.z - 1), h[7] = 1.092548f * d.x * d.z, h[8] = 0.546274f * (d.x * d.x - d.y * d.y);
}
@implementation ApxSCNGlow
+ (M4)eye:(int)face at:(V3)at {  // the six directions, turned as the pictures of a cube are
  static const V3 front[6] = {{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}, {0, 0, 1}, {0, 0, -1}}, up[6] = {{0, 1, 0}, {0, 1, 0}, {0, 0, 1}, {0, 0, -1}, {0, 1, 0}, {0, 1, 0}};
  V3 f = front[face], right = simd_cross(f, up[face]);
  return (M4){{simd_make_float4(right, 0), simd_make_float4(up[face], 0), simd_make_float4(-f, 0), simd_make_float4(at, 1)}};
}
- (void)add:(const V4 *)pixels face:(int)face size:(int)n {
  for (int y = 0; y < n; y++)
    for (int x = 0; x < n; x++) {
      float u = 2 * (x + 0.5f) / n - 1, v = 1 - 2 * (y + 0.5f) / n, l = 1 + u * u + v * v, part = 4 / (l * sqrtf(l) * n * n), h[9];
      M4 e = [ApxSCNGlow eye:face at:(V3){0, 0, 0}];
      V3 c = pixels[y * n + x].xyz * part;
      harmonics(simd_normalize(e.columns[0].xyz * u + e.columns[1].xyz * v - e.columns[2].xyz), h);
      for (int k = 0; k < 9; k++) light[k] += c * h[k];
    }
}
@end
UIImage *ApxSCNImage(const V4 *pixels, int n) {  // of linear colors
  NSMutableData *d = [NSMutableData dataWithLength:(size_t)n * n * 4];
  uint8_t *p = d.mutableBytes;
  for (int i = 0; i < n * n; i++, p += 4) {
    for (int k = 0; k < 3; k++) p[k] = lrintf(apx_srgb(fminf(1, fmaxf(0, pixels[i][k]))) * 255);
    p[3] = 255;
  }
  CGDataProviderRef from = CGDataProviderCreateWithCFData((__bridge CFDataRef)d);
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGImageRef image = CGImageCreate(n, n, 8, 32, (size_t)n * 4, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast, from, NULL, true, kCGRenderingIntentDefault);
  UIImage *i = image ? [UIImage imageWithCGImage:image] : nil;
  CGImageRelease(image), CGColorSpaceRelease(rgb), CGDataProviderRelease(from);
  return i;
}
