// Points, the shape of a plane, world maps and scanned objects: only a session makes new ones, and here none does, but what this runner has kept is read,
// changed and kept again. How Apple's archives look inside is not public: one of theirs is refused with the documented error.
#import "ARKit_Private.h"
#import "ApxSystem_Private.h"
#import "apx.h"

NSString *const ARReferenceObjectArchiveExtension = @"arobject";

enum { MOST = 1 << 24 };  // points of one archive
static void keep(NSCoder *c, NSString *key, simd_float3 v) {
  float all[3] = {v.x, v.y, v.z};
  [c encodeObject:[NSData dataWithBytes:all length:sizeof all] forKey:key];
}
static BOOL take(NSCoder *c, NSString *key, simd_float3 *v) {
  NSData *d = [c decodeObjectOfClass:NSData.class forKey:key];
  float all[3];
  if (d.length != sizeof all) return NO;
  [d getBytes:all length:sizeof all];
  *v = (simd_float3){all[0], all[1], all[2]};
  return isfinite(all[0]) && isfinite(all[1]) && isfinite(all[2]);
}
// An array of numbers, whole ones of `size` bytes: a copy, whose address suits vectors.
static NSData *takeAll(NSCoder *c, NSString *key, size_t size) {
  NSData *d = [c decodeObjectOfClass:NSData.class forKey:key];
  return d && d.length % size == 0 && d.length / size <= MOST ? [NSMutableData dataWithData:d] : nil;
}

@implementation ARPointCloud {
  NSData *_points, *_identifiers;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initApxPoints:(NSData *)points identifiers:(NSData *)identifiers {
  if ((self = [super init])) _points = points, _identifiers = identifiers;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  NSData *points = takeAll(c, @"points", sizeof(simd_float3)), *identifiers = takeAll(c, @"identifiers", 8);
  if (!points || identifiers.length / 8 != points.length / sizeof(simd_float3)) return nil;
  return [self initApxPoints:points identifiers:identifiers];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_points forKey:@"points"];
  [c encodeObject:_identifiers forKey:@"identifiers"];
}
- (NSUInteger)count { return _points.length / sizeof(simd_float3); }
- (const simd_float3 *)points { return _points.bytes; }
- (const uint64_t *)identifiers { return _identifiers.bytes; }
@end

@implementation ARPlaneGeometry {
  NSData *_vertices, *_coordinates, *_indices, *_edge;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if (!(self = [super init])) return nil;
  _vertices = takeAll(c, @"vertices", sizeof(simd_float3)), _coordinates = takeAll(c, @"textureCoordinates", sizeof(simd_float2));
  _indices = takeAll(c, @"triangleIndices", 6), _edge = takeAll(c, @"boundaryVertices", sizeof(simd_float3));
  if (!_vertices || !_coordinates || !_indices || !_edge || self.textureCoordinateCount != self.vertexCount) return nil;
  const int16_t *i = _indices.bytes;
  for (NSUInteger k = 0; k < _indices.length / 2; k++) if (i[k] < 0 || i[k] >= (NSInteger)self.vertexCount) return nil;
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_vertices forKey:@"vertices"];
  [c encodeObject:_coordinates forKey:@"textureCoordinates"];
  [c encodeObject:_indices forKey:@"triangleIndices"];
  [c encodeObject:_edge forKey:@"boundaryVertices"];
}
- (NSUInteger)vertexCount { return _vertices.length / sizeof(simd_float3); }
- (NSUInteger)textureCoordinateCount { return _coordinates.length / sizeof(simd_float2); }
- (NSUInteger)triangleCount { return _indices.length / 6; }
- (NSUInteger)boundaryVertexCount { return _edge.length / sizeof(simd_float3); }
- (const simd_float3 *)vertices { return _vertices.bytes; }
- (const simd_float2 *)textureCoordinates { return _coordinates.bytes; }
- (const int16_t *)triangleIndices { return _indices.bytes; }
- (const simd_float3 *)boundaryVertices { return _edge.bytes; }
@end

@implementation ARWorldMap
@synthesize center = _center, extent = _extent, anchors = _anchors, rawFeaturePoints = _rawFeaturePoints;
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSArray *anchors = [c decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, ARAnchor.class, nil] forKey:@"anchors"];
  ARPointCloud *points = [c decodeObjectOfClass:ARPointCloud.class forKey:@"points"];
  BOOL ok = [anchors isKindOfClass:NSArray.class] && points && take(c, @"center", &_center) && take(c, @"extent", &_extent);
  for (id a in ok ? anchors : nil) ok &= [a isKindOfClass:ARAnchor.class];
  if (!ok || !(self = [super init])) {
    apx_gap("ARKit: a world map that this runner has not kept is not read");
    [c failWithError:ApxARError(ARErrorCodeInvalidWorldMap)];
    return nil;
  }
  _anchors = [anchors copy], _rawFeaturePoints = points;
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_anchors forKey:@"anchors"];
  [c encodeObject:_rawFeaturePoints forKey:@"points"];
  keep(c, @"center", _center), keep(c, @"extent", _extent);
}
- (id)copyWithZone:(NSZone *)z {
  ARWorldMap *m = [[self.class allocWithZone:z] init];
  m->_center = _center, m->_extent = _extent, m->_anchors = _anchors, m->_rawFeaturePoints = _rawFeaturePoints;
  return m;
}
- (void)setAnchors:(NSArray *)anchors { _anchors = [anchors copy] ?: @[]; }
@end

@implementation ARReferenceObject
@synthesize center = _center, extent = _extent, scale = _scale, rawFeaturePoints = _rawFeaturePoints;
+ (BOOL)supportsSecureCoding { return YES; }
+ (NSSet<ARReferenceObject *> *)referenceObjectsInGroupNamed:(NSString *)name bundle:(NSBundle *)bundle {
  apx_gap("ARKit: AR resource groups of an asset catalog are not read");
  return nil;
}
- (instancetype)initApxCenter:(simd_float3)center extent:(simd_float3)extent scale:(simd_float3)scale points:(ARPointCloud *)points name:(NSString *)name {
  if ((self = [super init])) _center = center, _extent = extent, _scale = scale, _rawFeaturePoints = points, _name = [name copy];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  simd_float3 center, extent, scale;
  ARPointCloud *points = [c decodeObjectOfClass:ARPointCloud.class forKey:@"points"];
  if (!points || !take(c, @"center", &center) || !take(c, @"extent", &extent) || !take(c, @"scale", &scale)) {
    [c failWithError:ApxARError(ARErrorCodeInvalidReferenceObject)];
    return nil;
  }
  return [self initApxCenter:center extent:extent scale:scale points:points name:[c decodeObjectOfClass:NSString.class forKey:@"name"]];
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_rawFeaturePoints forKey:@"points"];
  [c encodeObject:_name forKey:@"name"];
  keep(c, @"center", _center), keep(c, @"extent", _extent), keep(c, @"scale", _scale);
}
- (instancetype)initWithArchiveURL:(NSURL *)url error:(NSError **)error {
  NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
  NSKeyedUnarchiver *u = data ? [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:NULL] : nil;
  ARReferenceObject *o = [u decodeObjectOfClass:ARReferenceObject.class forKey:@"object"];
  if (o) return o;
  if (data) apx_gap("ARKit: a scanned object that this runner has not written is not read");
  if (error) *error = ApxARError(data ? ARErrorCodeInvalidReferenceObject : ARErrorCodeFileIOFailed);
  return nil;
}
- (BOOL)exportObjectToURL:(NSURL *)url previewImage:(UIImage *)image error:(NSError **)error {
  NSKeyedArchiver *a = [[NSKeyedArchiver alloc] initRequiringSecureCoding:YES];
  [a encodeObject:self forKey:@"object"];
  if (image) [a encodeObject:UIImagePNGRepresentation(image) forKey:@"preview"];  // for who looks at the file: it is not read
  if (url && [a.encodedData writeToURL:url options:NSDataWritingAtomic error:NULL]) return YES;
  if (error) *error = ApxARError(ARErrorCodeFileIOFailed);
  return NO;
}
// The object where another origin is, that `t` leads to from the one it has. Units that are longer make the numbers smaller, and the scale makes up for it.
- (ARReferenceObject *)referenceObjectByApplyingTransform:(simd_float4x4)t {
  simd_float4x4 back = simd_inverse(t);
  simd_float3 size = _extent * _scale, extent = {0, 0, 0}, physical = {0, 0, 0}, scale = _scale;
  if (!isfinite(simd_length(back.columns[0]) + simd_length(back.columns[1]) + simd_length(back.columns[2]) + simd_length(back.columns[3]))) return self;  // it has no way back
  for (int i = 0; i < 3; i++) {
    simd_float3 axis = back.columns[i].xyz;
    extent += simd_abs(axis) * _extent[i];
    for (int k = 0; k < 3; k++) physical[k] += fabsf(axis[k]) * simd_length(t.columns[k].xyz) * size[i];
  }
  for (int k = 0; k < 3; k++) scale[k] = extent[k] > 0 ? physical[k] / extent[k] : _scale[k] * simd_length(t.columns[k].xyz);
  NSMutableData *points = [NSMutableData dataWithLength:_rawFeaturePoints.count * sizeof(simd_float3)];
  simd_float3 *to = points.mutableBytes;
  const simd_float3 *from = _rawFeaturePoints.points;
  for (NSUInteger i = 0; i < _rawFeaturePoints.count; i++) to[i] = simd_mul(back, simd_make_float4(from[i], 1)).xyz;
  ARPointCloud *cloud = [[ARPointCloud alloc] initApxPoints:points identifiers:[NSData dataWithBytes:_rawFeaturePoints.identifiers length:_rawFeaturePoints.count * 8]];
  return [[ARReferenceObject alloc] initApxCenter:simd_mul(back, simd_make_float4(_center, 1)).xyz extent:extent scale:scale points:cloud name:_name];
}
// UNDOCUMENTED: when two cannot be merged; here when their boxes do not touch, or their units differ. A point that both have is there once.
- (ARReferenceObject *)referenceObjectByMergingObject:(ARReferenceObject *)other error:(NSError **)error {
  simd_float3 low = _center - _extent / 2, high = _center + _extent / 2, l = other.center - other.extent / 2, h = other.center + other.extent / 2;
  BOOL apart = !other || simd_length(_scale - other.scale) > 1e-3f * simd_length(_scale);
  for (int i = 0; i < 3; i++) apart |= l[i] > high[i] || h[i] < low[i];
  if (apart || _rawFeaturePoints.count + other.rawFeaturePoints.count > MOST) {
    if (error) *error = ApxARError(ARErrorCodeObjectMergeFailed);
    return nil;
  }
  low = simd_min(low, l), high = simd_max(high, h);
  NSMutableData *points = [NSMutableData new], *names = [NSMutableData new];
  NSMutableSet<NSNumber *> *seen = [NSMutableSet new];
  for (ARPointCloud *c in @[ _rawFeaturePoints, other.rawFeaturePoints ])
    for (NSUInteger i = 0; i < c.count; i++) {
      uint64_t name = c.identifiers[i];
      if ([seen containsObject:@(name)]) continue;
      [seen addObject:@(name)];
      [points appendBytes:&c.points[i] length:sizeof(simd_float3)], [names appendBytes:&name length:8];
    }
  return [[ARReferenceObject alloc] initApxCenter:(low + high) / 2 extent:high - low scale:_scale points:[[ARPointCloud alloc] initApxPoints:points identifiers:names] name:_name];
}
@end
