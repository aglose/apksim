// The tree of objects, cameras, lights and skeletons.
#import "ModelIO_Private.h"

void ApxMDLJoin(MDLAxisAlignedBoundingBox *box, V3 p) { box->minBounds = simd_min(box->minBounds, p), box->maxBounds = simd_max(box->maxBounds, p); }
MDLAxisAlignedBoundingBox ApxMDLMoved(MDLAxisAlignedBoundingBox b, M4 m) {
  MDLAxisAlignedBoundingBox r = ApxNoBounds;
  if (b.minBounds.x > b.maxBounds.x) return b;
  for (int i = 0; i < 8; i++) ApxMDLJoin(&r, apx_point(m, (V3){i & 1 ? b.maxBounds.x : b.minBounds.x, i & 2 ? b.maxBounds.y : b.minBounds.y, i & 4 ? b.maxBounds.z : b.minBounds.z}));
  return r;
}
void *ApxMDLRoom(size_t count, size_t size) { return size && count > ((size_t)2 << 30) / size ? NULL : calloc(MAX(1, count), size); }

@implementation MDLObjectContainer {
  NSMutableArray<MDLObject *> *_all;
}
- (instancetype)init { if ((self = [super init])) _all = [NSMutableArray new]; return self; }
- (void)addObject:(MDLObject *)o { if (o && [_all indexOfObjectIdenticalTo:o] == NSNotFound) [_all addObject:o]; }
- (void)removeObject:(MDLObject *)o { [_all removeObjectIdenticalTo:o]; }
- (MDLObject *)objectAtIndexedSubscript:(NSUInteger)i { return _all[i]; }
- (NSUInteger)count { return _all.count; }
- (NSArray<MDLObject *> *)objects { return [_all copy]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)state objects:(id __unsafe_unretained[])buffer count:(NSUInteger)n { return [_all countByEnumeratingWithState:state objects:buffer count:n]; }
@end

@implementation MDLObject {
  NSMutableDictionary<NSString *, id<MDLComponent>> *_parts;
  NSMutableArray<NSString *> *_order;
}
@synthesize name = _name;
- (instancetype)init { if ((self = [super init])) _parts = [NSMutableDictionary new], _order = [NSMutableArray new], _name = @""; return self; }
- (NSArray<id<MDLComponent>> *)components { NSMutableArray *a = [NSMutableArray new]; for (NSString *k in _order) [a addObject:_parts[k]]; return a; }
- (void)setComponent:(id<MDLComponent>)c forProtocol:(Protocol *)p {
  NSString *k = p ? NSStringFromProtocol(p) : nil;
  if (!k) return;
  if (!_parts[k] && c) [_order addObject:k];
  if (!c) [_order removeObject:k];
  _parts[k] = c;
  if (p == @protocol(MDLObjectContainerComponent)) for (MDLObject *o in ((id<MDLObjectContainerComponent>)c).objects) o.parent = self;
}
- (id<MDLComponent>)componentConformingToProtocol:(Protocol *)p { return p ? _parts[NSStringFromProtocol(p)] : nil; }
- (id<MDLComponent>)objectForKeyedSubscript:(Protocol *)p { return [self componentConformingToProtocol:p]; }
- (void)setObject:(id<MDLComponent>)c forKeyedSubscript:(Protocol *)p { [self setComponent:c forProtocol:p]; }
- (id<MDLTransformComponent>)transform { return (id)[self componentConformingToProtocol:@protocol(MDLTransformComponent)]; }
- (void)setTransform:(id<MDLTransformComponent>)t { [self setComponent:t forProtocol:@protocol(MDLTransformComponent)]; }
- (id<MDLObjectContainerComponent>)children { return (id)[self componentConformingToProtocol:@protocol(MDLObjectContainerComponent)]; }
- (void)setChildren:(id<MDLObjectContainerComponent>)c { [self setComponent:c forProtocol:@protocol(MDLObjectContainerComponent)]; }
- (void)addChild:(MDLObject *)child {
  for (MDLObject *o = self; o; o = o.parent) if (o == child) { NSLog(@"MDLObject: an object cannot be below itself"); return; }
  if (!self.children) self.children = [MDLObjectContainer new];
  if (child) [self.children addObject:child], child.parent = self;
}
static NSString *plain(NSString *name) {
  static NSCharacterSet *others;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ others = [NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789:-_."].invertedSet; });
  return [[name componentsSeparatedByCharactersInSet:others] componentsJoinedByString:@"_"] ?: @"";
}
- (NSString *)path {
  NSString *p = @"";
  int n = 0;
  for (MDLObject *o = self; o && n < ApxMostDepth; o = o.parent, n++) p = [NSString stringWithFormat:@"/%@%@", plain(o.name), p];
  return p;
}
- (MDLObject *)objectAtPath:(NSString *)path {  // UNDOCUMENTED: from below this object; its own name may come first when the path begins with a slash
  NSMutableArray<NSString *> *names = [[path componentsSeparatedByString:@"/"] mutableCopy];
  [names removeObject:@""];
  if ([path hasPrefix:@"/"] && [names.firstObject isEqual:plain(self.name)]) { MDLObject *o = [self _apxNamed:names from:1]; if (o) return o; }
  return names.count ? [self _apxNamed:names from:0] : nil;
}
- (MDLObject *)_apxNamed:(NSArray<NSString *> *)names from:(NSUInteger)i {
  if (i >= names.count) return self;
  if (i > ApxMostDepth) return nil;
  for (MDLObject *o in self.children.objects) if ([plain(o.name) isEqual:names[i]] || [o.name isEqual:names[i]]) { MDLObject *found = [o _apxNamed:names from:i + 1]; if (found) return found; }
  return nil;
}
- (void)enumerateChildObjectsOfClass:(Class)c root:(MDLObject *)root usingBlock:(void (^)(MDLObject *, BOOL *))block stopPointer:(BOOL *)stop {  // UNDOCUMENTED: the root is asked too
  BOOL own = NO;
  int left = ApxMostObjects;
  [self _apxFrom:root ?: self class:c block:block stop:stop ?: &own depth:0 left:&left];
}
- (void)_apxFrom:(MDLObject *)o class:(Class)c block:(void (^)(MDLObject *, BOOL *))block stop:(BOOL *)stop depth:(int)depth left:(int *)left {
  if (*stop || depth > ApxMostDepth || --*left < 0) return;
  if (!c || [o isKindOfClass:c]) block(o, stop);
  for (MDLObject *b in o.children.objects) { if (*stop) return; [self _apxFrom:b class:c block:block stop:stop depth:depth + 1 left:left]; }
}
- (MDLAxisAlignedBoundingBox)_apxOwnBounds { return ApxNoBounds; }
- (MDLAxisAlignedBoundingBox)boundingBoxAtTime:(NSTimeInterval)time {  // in its own space
  int left = ApxMostObjects;
  MDLAxisAlignedBoundingBox r = ApxNoBounds;
  [self _apxBounds:&r at:matrix_identity_float4x4 time:time depth:0 left:&left];
  return r;
}
- (void)_apxBounds:(MDLAxisAlignedBoundingBox *)r at:(M4)m time:(NSTimeInterval)time depth:(int)depth left:(int *)left {
  if (depth > ApxMostDepth || --*left < 0) return;
  MDLAxisAlignedBoundingBox own = [self _apxOwnBounds];
  if (own.minBounds.x <= own.maxBounds.x) own = ApxMDLMoved(own, m), ApxMDLJoin(r, own.minBounds), ApxMDLJoin(r, own.maxBounds);
  [self.instance _apxBounds:r at:m time:time depth:depth + 1 left:left];
  for (MDLObject *o in self.children.objects) {
    id<MDLTransformComponent> t = o.transform;
    M4 local = !t ? matrix_identity_float4x4 : [(id)t respondsToSelector:@selector(localTransformAtTime:)] ? [t localTransformAtTime:time] : t.matrix;
    [o _apxBounds:r at:t.resetsTransform ? local : simd_mul(m, local) time:time depth:depth + 1 left:left];
  }
}
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p; name = \"%@\"; %lu children>", self.class, self, self.name, (unsigned long)self.children.count]; }
@end

// ---- Cameras ----
@implementation MDLCamera
- (instancetype)init {
  if ((self = [super init])) {
    _nearVisibilityDistance = .1, _farVisibilityDistance = 1000;  // UNDOCUMENTED: both
    _worldToMetersConversionScale = 1, _focalLength = 50, _focusDistance = 2.5, _fieldOfView = 54, _fStop = 5.6, _maximumCircleOfConfusion = .05, _shutterOpenInterval = 1 / 48., _sensorVerticalAperture = 24, _sensorAspect = 1.5;
    _sensorEnlargement = (V2){1, 1}, _exposure = (V3){1, 1, 1}, _exposureCompression = (V2){1, 1};
  }
  return self;
}
// Documented: 54 degrees are 50 mm and 24 mm. UNDOCUMENTED: that is no height of a lens's picture (it would be 27), so 54 degrees is what one has at first, and what is set later follows the lens: twice the arc tangent of half the height by the length.
- (void)setFocalLength:(float)v { _focalLength = v, _fieldOfView = 2 * atan2f(_sensorVerticalAperture / 2, MAX(1e-6f, v)) * 180 / M_PI; }
- (void)setSensorVerticalAperture:(float)v { _sensorVerticalAperture = v, self.focalLength = _focalLength; }
- (void)setFieldOfView:(float)v { _fieldOfView = v, _focalLength = _sensorVerticalAperture / 2 / tanf(MAX(.01f, MIN(179, v)) * M_PI / 360); }
- (M4)_apxProjection:(float)shift {  // UNDOCUMENTED: the distances between near and far become 0 to 1, as Metal has them; without perspective the height is that of a view at the distance of the focus
  float n = _nearVisibilityDistance, f = _farVisibilityDistance, half = tanf(MAX(.01f, MIN(179, _fieldOfView)) * M_PI / 360), aspect = _sensorAspect > 0 ? _sensorAspect : 1;
  if (!(n > 0)) n = 1e-3;
  if (!(f > n)) f = n + 1;
  M4 m = {0};
  if (_projection == MDLCameraProjectionOrthographic) {
    float h = half * MAX(1e-3f, _focusDistance);
    m.columns[0].x = _sensorEnlargement.x / (h * aspect), m.columns[1].y = _sensorEnlargement.y / h, m.columns[2].z = -1 / (f - n), m.columns[3] = (V4){0, 0, -n / (f - n), 1};
    return m;
  }
  float height = MAX(1e-6f, _sensorVerticalAperture);
  m.columns[0].x = _sensorEnlargement.x / (half * aspect), m.columns[1].y = _sensorEnlargement.y / half;
  m.columns[2] = (V4){2 * (_sensorShift.x + shift) / (height * aspect), 2 * _sensorShift.y / height, -f / (f - n), -1}, m.columns[3].z = -f * n / (f - n);
  return m;
}
- (M4)projectionMatrix { return [self _apxProjection:0]; }
- (void)_apxTurn:(V3)to from:(V3)from {
  M4 above = self.parent ? [MDLTransform globalTransformWithObject:self.parent atTime:0] : matrix_identity_float4x4;
  V3 z = apx_unit(from - to, (V3){0, 0, 1}), x = apx_unit(simd_cross((V3){0, 1, 0}, z), (V3){1, 0, 0}), y = simd_cross(z, x);
  M4 m = {{simd_make_float4(x, 0), simd_make_float4(y, 0), simd_make_float4(z, 0), simd_make_float4(from, 1)}};
  if (simd_determinant(above)) m = simd_mul(simd_inverse(above), m);
  if (!self.transform) self.transform = [[MDLTransform alloc] initWithMatrix:m];
  else self.transform.matrix = m;
}
- (V3)_apxPlace { return [MDLTransform globalTransformWithObject:self atTime:0].columns[3].xyz; }
- (void)lookAt:(V3)to { [self _apxTurn:to from:self._apxPlace]; }
- (void)lookAt:(V3)to from:(V3)from { [self _apxTurn:to from:from]; }
- (void)frameBoundingBox:(MDLAxisAlignedBoundingBox)b setNearAndFar:(BOOL)set {  // from where +z points, so far away that a ball around the box fits
  if (b.minBounds.x > b.maxBounds.x) return;
  V3 middle = (b.minBounds + b.maxBounds) / 2;
  float r = MAX(1e-4f, simd_length(b.maxBounds - b.minBounds) / 2), half = MAX(.01f, MIN(179, _fieldOfView)) * M_PI / 360;
  if (_sensorAspect > 0 && _sensorAspect < 1) half = atanf(tanf(half) * _sensorAspect);
  float d = r / sinf(half);
  [self lookAt:middle from:middle + (V3){0, 0, d}];
  if (set) _nearVisibilityDistance = MAX(d - r, d * 1e-3f), _farVisibilityDistance = d + r;
}
- (V3)rayTo:(vector_int2)pixel forViewPort:(vector_int2)size {  // UNDOCUMENTED: pixels are counted from the upper left
  float half = tanf(MAX(.01f, MIN(179, _fieldOfView)) * M_PI / 360), aspect = size.y > 0 ? size.x / (float)size.y : 1;
  float x = size.x > 0 ? 2 * (pixel.x + .5f) / size.x - 1 : 0, y = size.y > 0 ? 1 - 2 * (pixel.y + .5f) / size.y : 0;
  return apx_point([MDLTransform globalTransformWithObject:self atTime:0], (V3){x * half * aspect, y * half, -1});
}
- (MDLTexture *)bokehKernelWithSize:(vector_int2)size {  // white where light passes the blades
  int w = MAX(1, MIN(4096, size.x)), h = MAX(1, MIN(4096, size.y)), blades = (int)MIN(64, _apertureBladeCount);
  NSMutableData *d = [NSMutableData dataWithLength:(size_t)w * h];
  uint8_t *p = d.mutableBytes;
  for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
    int in = 0;
    for (int s = 0; s < 16; s++) {
      float u = 2 * (x + (s % 4 + .5f) / 4) / w - 1, v = 2 * (y + (s / 4 + .5f) / 4) / h - 1, r = sqrtf(u * u + v * v);
      if (blades > 2) { float part = 2 * M_PI / blades, a = fmodf(atan2f(v, u) + 4 * (float)M_PI, part) - part / 2; r *= cosf(a) / cosf(part / 2); }
      in += r <= 1;
    }
    p[(size_t)y * w + x] = in * 255 / 16;
  }
  return [[MDLTexture alloc] initWithData:d topLeftOrigin:YES name:@"bokeh" dimensions:(vector_int2){w, h} rowStride:w channelCount:1 channelEncoding:MDLTextureChannelEncodingUInt8 isCube:NO];
}
@end
@implementation MDLStereoscopicCamera
- (instancetype)init { if ((self = [super init])) _interPupillaryDistance = 63; return self; }  // UNDOCUMENTED: as far as people's eyes are apart
- (M4)_apxView:(float)side turned:(float)degrees {  // the eye is beside the middle, and turned to it
  M4 eye = matrix_identity_float4x4;
  float scale = self.worldToMetersConversionScale > 0 ? self.worldToMetersConversionScale : 1, a = degrees * M_PI / 180;
  eye.columns[0] = (V4){cosf(a), 0, -sinf(a), 0}, eye.columns[2] = (V4){sinf(a), 0, cosf(a), 0}, eye.columns[3].x = side * _interPupillaryDistance / 2000 / scale;
  return simd_inverse(simd_mul([MDLTransform globalTransformWithObject:self atTime:0], eye));
}
- (M4)leftViewMatrix { return [self _apxView:-1 turned:-_leftVergence]; }
- (M4)rightViewMatrix { return [self _apxView:1 turned:_rightVergence]; }
// Eyes that are not turned shift their pictures: focal length by distance between the eyes by that of the point they look at, half for each.
- (float)_apxShift { return self.focalLength * _interPupillaryDistance / MAX(1e-3f, self.focusDistance * 1000) / 2; }
- (M4)leftProjectionMatrix { return [self _apxProjection:_leftVergence ? 0 : self._apxShift]; }
- (M4)rightProjectionMatrix { return [self _apxProjection:_rightVergence ? 0 : -self._apxShift]; }
@end

// ---- Lights ----
void ApxMDLHarmonics(V3 d, int level, float *to) {  // the real functions; along y first, then z, then x
  float x = d.x, y = d.y, z = d.z;
  float all[16] = {0.282095f, 0.488603f * y, 0.488603f * z, 0.488603f * x, 1.092548f * x * y, 1.092548f * y * z, 0.315392f * (3 * z * z - 1), 1.092548f * x * z, 0.546274f * (x * x - y * y),
                   0.590044f * y * (3 * x * x - y * y), 2.890611f * x * y * z, 0.457046f * y * (5 * z * z - 1), 0.373176f * z * (5 * z * z - 3), 0.457046f * x * (5 * z * z - 1), 1.445306f * z * (x * x - y * y), 0.590044f * x * (x * x - 3 * y * y)};
  memcpy(to, all, (size_t)(level + 1) * (level + 1) * 4);
}
static NSData *harmonics(int level, V3 (^light)(V3 direction)) {  // red, then green, then blue
  int n = (level + 1) * (level + 1);
  double sum[48] = {0};
  for (int face = 0; face < 6; face++) for (int j = 0; j < 32; j++) for (int i = 0; i < 32; i++) {
    float u = (i + .5f) / 16 - 1, v = (j + .5f) / 16 - 1, f[16], area = 4 / (1024 * powf(1 + u * u + v * v, 1.5f));
    V3 d = ApxMDLCubeDirection(face, u, v), c = light(d);
    ApxMDLHarmonics(d, level, f);
    for (int k = 0; k < n; k++) for (int part = 0; part < 3; part++) sum[part * n + k] += (double)c[part] * f[k] * area;
  }
  NSMutableData *all = [NSMutableData dataWithLength:n * 12];
  for (int k = 0; k < n * 3; k++) ((float *)all.mutableBytes)[k] = sum[k];
  return all;
}
@implementation MDLLight {
  CGColorRef _told;
}
- (instancetype)init { if ((self = [super init])) _colorSpace = (__bridge NSString *)kCGColorSpaceSRGB; return self; }
- (void)dealloc { CGColorRelease(_told); }
- (V3)_apxAt:(V3)p { return (V3){0, 0, 0}; }
- (CGColorRef)irradianceAtPoint:(V3)p { return [self irradianceAtPoint:p colorSpace:NULL]; }
- (CGColorRef)irradianceAtPoint:(V3)p colorSpace:(CGColorSpaceRef)space {  // kept by the light until it is asked again
  CGColorRef c = ApxMDLMakeColor([self _apxAt:p]);
  if (space && CGColorSpaceGetModel(space) == kCGColorSpaceModelRGB) { CGColorRef in = CGColorCreateCopyByMatchingToColorSpace(space, kCGRenderingIntentDefault, c, NULL); if (in) CGColorRelease(c), c = in; }
  CGColorRelease(_told);
  return _told = c;
}
@end
@implementation MDLPhysicallyPlausibleLight
- (instancetype)init {
  if ((self = [super init])) {
    self.lightType = MDLLightTypePoint, _lumens = 800, _innerConeAngle = _outerConeAngle = 22.5, _attenuationStartDistance = 1, _attenuationEndDistance = 2;  // UNDOCUMENTED: the kind and the lumens
    [self setColorByTemperature:6500];
  }
  return self;
}
- (void)dealloc { CGColorRelease(_color); }
- (void)setColor:(CGColorRef)c { CGColorRetain(c), CGColorRelease(_color), _color = c; }
- (void)setColorByTemperature:(float)kelvin {
  V3 g = ApxMDLGlow(kelvin);
  for (int i = 0; i < 3; i++) g[i] = g[i] <= .0031308f ? 12.92f * g[i] : 1.055f * powf(g[i], 1 / 2.4f) - .055f;
  CGColorRef c = ApxMDLMakeColor(g);
  self.color = c, CGColorRelease(c);
}
- (float)_apxTowards:(V3)d { return 1; }  // how bright it is that way, in its own space
- (V3)_apxAt:(V3)p {  // UNDOCUMENTED: candela by the square of the distance, 1 where the color is as it was set and 800 lumens shine from one unit away
  M4 m = [MDLTransform globalTransformWithObject:self atTime:0];
  V3 c = ApxMDLColor(_color).xyz * (_lumens / 800), to = p - m.columns[3].xyz;
  float d = simd_length(to);
  if (self.lightType == MDLLightTypeAmbient || self.lightType == MDLLightTypeDirectional) return c;
  if (d >= _attenuationEndDistance) return (V3){0, 0, 0};
  if (d > _attenuationStartDistance) c *= (_attenuationEndDistance - d) / (_attenuationEndDistance - _attenuationStartDistance);
  V3 way = apx_unit(to, (V3){0, 0, -1}), own = apx_unit(apx_direction(simd_transpose(m), way), (V3){0, 0, -1});
  if (self.lightType == MDLLightTypeSpot) {
    float a = acosf(MAX(-1, MIN(1, -own.z))) * 180 / M_PI;
    if (a > _outerConeAngle) return (V3){0, 0, 0};
    if (a > _innerConeAngle) c *= (_outerConeAngle - a) / (_outerConeAngle - _innerConeAngle);
  }
  return c * [self _apxTowards:own] / MAX(1e-4f, d * d);
}
@end
@implementation MDLAreaLight
- (instancetype)init { if ((self = [super init])) self.lightType = MDLLightTypeDiscArea, _areaRadius = .5, _superEllipticPower = (V2){2, 2}, _aspect = 1; return self; }  // UNDOCUMENTED: all but that 2 is an ellipse
- (float)_apxTowards:(V3)d { return self.lightType == MDLLightTypeLinear ? sqrtf(MAX(0, 1 - d.x * d.x)) : MAX(0, -d.z); }  // a surface shines most straight ahead, a line to its sides
@end
@implementation MDLPhotometricLight {
  NSData *_candela;  // doubles, 180 rows from below upward by 360 around
}
- (instancetype)initWithIESProfile:(NSURL *)url {
  if (!(self = [super init])) return nil;
  self.lightType = MDLLightTypePhotometric, _profile = url;
  NSData *file = url ? [NSData dataWithContentsOfURL:url] : nil;
  NSString *text = file.length && file.length < 8 << 20 ? [[NSString alloc] initWithData:file encoding:NSISOLatin1StringEncoding] : nil;
  NSRange tilt = text ? [text rangeOfString:@"TILT="] : NSMakeRange(NSNotFound, 0);
  if (tilt.location == NSNotFound) return nil;
  NSRange line = [text lineRangeForRange:tilt];
  const char *s = [text substringFromIndex:NSMaxRange(line)].UTF8String;
  __block const char *at = s;
  __block BOOL good = YES;
  double (^next)(void) = ^double {
    while (*at && strchr(", \t\r\n", *at)) at++;
    char *end;
    double v = strtod(at, &end);
    if (end == at || !isfinite(v)) { good = NO; return 0; }
    at = end;
    return v;
  };
  if ([[text substringWithRange:line] rangeOfString:@"INCLUDE"].location != NSNotFound) { next(); double n = next(); if (!(n >= 0 && n <= 1000)) return nil; for (int i = 0; i < 2 * (int)n; i++) next(); }
  double head[13];
  for (int i = 0; i < 13; i++) head[i] = next();
  if (!good || !(head[3] >= 1 && head[3] <= 2000) || !(head[4] >= 1 && head[4] <= 2000) || head[5] != 1) return nil;  // type C, the one of buildings' lamps
  int nv = head[3], nh = head[4];
  NSMutableData *room = [NSMutableData dataWithLength:(nv + nh + (size_t)nv * nh) * 8], *table = [NSMutableData dataWithLength:180 * 360 * 8];
  double *v = room.mutableBytes, *h = v + nv, *c = h + nh, *to = table.mutableBytes, last, all = 0;
  for (int i = 0; i < nv + nh + nv * nh && good; i++) v[i] = next();
  for (int i = 1; i < nv && good; i++) good = v[i] > v[i - 1];
  for (int i = 1; i < nh && good; i++) good = h[i] > h[i - 1];
  if (!good) return nil;
  last = h[nh - 1];
  for (int row = 0; row < 180; row++) for (int k = 0; k < 360; k++) {
    double up = row + .5, around = k + .5;  // from straight down
    if (last <= 90 && nh > 1) around = around > 180 ? 360 - around : around, around = around > 90 ? 180 - around : around;
    else if (last <= 180 && nh > 1) around = around > 180 ? 360 - around : around;
    if (up < v[0] || up > v[nv - 1]) continue;
    int i = 0, j = 0;
    while (i < nv - 2 && v[i + 1] < up) i++;
    while (j < nh - 2 && h[j + 1] < around) j++;
    double a = nv > 1 ? (up - v[i]) / (v[i + 1] - v[i]) : 0, b = nh > 1 ? MAX(0, MIN(1, (around - h[j]) / (h[j + 1] - h[j]))) : 0;
    int i1 = MIN(nv - 1, i + 1), j1 = MIN(nh - 1, j + 1);
    double x = (c[j * nv + i] * (1 - a) + c[j * nv + i1] * a) * (1 - b) + (c[j1 * nv + i] * (1 - a) + c[j1 * nv + i1] * a) * b;
    to[row * 360 + k] = MAX(0, x * head[2]), all += to[row * 360 + k] * sin(up * M_PI / 180) * M_PI / 180 * M_PI / 180;
  }
  _candela = table;
  if (all > 0) self.lumens = all;
  return self;
}
- (double)_apxCandela:(V3)d {  // straight down in the file is along -z here, as where lights point
  if (!_candela) return self.lumens / (4 * M_PI);  // made without a file: the same everywhere
  int row = MIN(179, acosf(MAX(-1, MIN(1, -d.z))) * 180 / M_PI), k = MIN(359, (atan2f(d.y, d.x) + 2 * M_PI) * 180 / M_PI - 360 * (d.y >= 0));
  return ((const double *)_candela.bytes)[row * 360 + MAX(0, k)];
}
- (float)_apxTowards:(V3)d { double all = self.lumens / (4 * M_PI); return all > 0 ? [self _apxCandela:d] / all : 0; }
- (void)generateSphericalHarmonicsFromLight:(NSUInteger)level {
  _sphericalHarmonicsLevel = MIN(3, level), _sphericalHarmonicsCoefficients = harmonics((int)_sphericalHarmonicsLevel, ^V3(V3 d) { return (V3){1, 1, 1} * (float)[self _apxCandela:d]; });
}
- (void)generateCubemapFromLight:(NSUInteger)size {
  int n = (int)MAX(1, MIN(1024, size));
  NSMutableData *all = [NSMutableData dataWithLength:(size_t)n * n * 6 * 4];
  for (int y = 0; y < n * 6; y++) for (int x = 0; x < n; x++) ((float *)all.mutableBytes)[(size_t)y * n + x] = [self _apxCandela:ApxMDLCubeDirection(y / n, 2 * (x + .5f) / n - 1, 2 * (y % n + .5f) / n - 1)];
  _lightCubeMap = [[MDLTexture alloc] initWithData:all topLeftOrigin:YES name:self.name dimensions:(vector_int2){n, n * 6} rowStride:n * 4 channelCount:1 channelEncoding:MDLTextureChannelEncodingFloat32 isCube:YES];
}
@end
@implementation MDLLightProbe
- (instancetype)initWithReflectiveTexture:(MDLTexture *)reflective irradianceTexture:(MDLTexture *)irradiance {
  if ((self = [super init])) _reflectiveTexture = reflective, _irradianceTexture = irradiance, self.lightType = MDLLightTypeProbe;
  return self;
}
- (void)_apxLevel:(NSUInteger)level of:(NSData *)d { _sphericalHarmonicsLevel = level, _sphericalHarmonicsCoefficients = [d copy]; }
- (void)generateSphericalHarmonicsFromIrradiance:(NSUInteger)level {
  MDLTexture *t = _irradianceTexture;
  if (!t.isCube || !t._apxFloats) return;
  [self _apxLevel:MIN(3, level) of:harmonics((int)MIN(3, level), ^V3(V3 d) { return [t _apxAlong:d]; })];
}
- (V3)_apxAt:(V3)p { return _irradianceTexture.isCube ? [_irradianceTexture _apxAlong:(V3){0, 1, 0}] : (V3){0, 0, 0}; }  // UNDOCUMENTED: what comes from above
@end

@implementation MDLAsset (LightProbes)
+ (NSArray<MDLLightProbe *> *)placeLightProbesWithDensity:(float)value heuristic:(MDLProbePlacement)type usingIrradianceDataSource:(id<MDLLightProbeIrradianceDataSource>)source {
  int n = (int)MAX(1, MIN(32, value));
  MDLAxisAlignedBoundingBox b = source.boundingBox;
  NSMutableArray<MDLLightProbe *> *all = [NSMutableArray new];
  if (!(b.minBounds.x <= b.maxBounds.x)) return all;
  BOOL asks = [source respondsToSelector:@selector(sphericalHarmonicsCoefficientsAtPosition:)];
  NSUInteger level = asks && [source respondsToSelector:@selector(sphericalHarmonicsLevel)] ? MIN(3, source.sphericalHarmonicsLevel) : 0, bytes = (level + 1) * (level + 1) * 12;
  for (int k = 0; k < n; k++) for (int j = 0; j < n; j++) for (int i = 0; i < n; i++) {
    V3 p = b.minBounds + (b.maxBounds - b.minBounds) * ((V3){i, j, k} + .5f) / (float)n;
    NSData *d = asks ? [source sphericalHarmonicsCoefficientsAtPosition:p] : nil;
    if (d.length < bytes) d = nil;
    if (type == MDLProbePlacementIrradianceDistribution && d) {  // UNDOCUMENTED: one is left out where the nearest that is there sees the same light within a twentieth
      MDLLightProbe *near = nil;
      float least = INFINITY;
      for (MDLLightProbe *o in all) { float l = simd_distance(o.transform.matrix.columns[3].xyz, p); if (l < least) least = l, near = o; }
      const float *x = d.bytes, *y = near.sphericalHarmonicsCoefficients.bytes;
      float off = 0, size = 0;
      for (NSUInteger c = 0; y && c < bytes / 4; c++) off += fabsf(x[c] - y[c]), size += fabsf(x[c]) + fabsf(y[c]);
      if (y && off <= size / 40) continue;
    }
    MDLLightProbe *probe = [[MDLLightProbe alloc] initWithReflectiveTexture:nil irradianceTexture:nil];
    M4 m = matrix_identity_float4x4;
    m.columns[3].xyz = p, probe.transform = [[MDLTransform alloc] initWithMatrix:m];
    if (d) [probe _apxLevel:level of:d];
    [all addObject:probe];
  }
  return all;
}
@end

// ---- Skeletons ----
@implementation MDLSkeleton
- (instancetype)initWithName:(NSString *)name jointPaths:(NSArray<NSString *> *)paths {
  if ((self = [super init])) self.name = name, _jointPaths = [paths copy] ?: @[], _jointBindTransforms = [[MDLMatrix4x4Array alloc] initWithElementCount:paths.count], _jointRestTransforms = [[MDLMatrix4x4Array alloc] initWithElementCount:paths.count];
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  MDLSkeleton *o = [[self.class alloc] initWithName:self.name jointPaths:_jointPaths];
  o->_jointBindTransforms = [_jointBindTransforms copy], o->_jointRestTransforms = [_jointRestTransforms copy], o.transform = self.transform;
  return o;
}
@end
@implementation MDLPackedJointAnimation
- (instancetype)initWithName:(NSString *)name jointPaths:(NSArray<NSString *> *)paths {
  if ((self = [super init])) {
    self.name = name, _jointPaths = [paths copy] ?: @[];
    _translations = [[MDLAnimatedVector3Array alloc] initWithElementCount:paths.count], _scales = [[MDLAnimatedVector3Array alloc] initWithElementCount:paths.count];
    _rotations = [[MDLAnimatedQuaternionArray alloc] initWithElementCount:paths.count];
  }
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  MDLPackedJointAnimation *o = [[self.class alloc] initWithName:self.name jointPaths:_jointPaths];
  o->_translations = [_translations copy], o->_scales = [_scales copy], o->_rotations = [_rotations copy];
  return o;
}
@end
@implementation MDLAnimationBindComponent
- (instancetype)init { if ((self = [super init])) _geometryBindTransform = matrix_identity_double4x4; return self; }
- (id)copyWithZone:(NSZone *)zone {
  MDLAnimationBindComponent *o = [self.class new];
  o.skeleton = _skeleton, o.jointAnimation = _jointAnimation, o.jointPaths = _jointPaths, o.geometryBindTransform = _geometryBindTransform;
  return o;
}
@end
