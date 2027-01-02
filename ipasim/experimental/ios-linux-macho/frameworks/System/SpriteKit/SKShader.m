// Shaders and what is handed to them. Their language is that of a graphics processor; here CoreImage/KernelLanguage.c runs them, pixel by pixel.
#import "SpriteKit_Private.h"
#include "KernelLanguage.h"

@interface SKAttributeValue ()
- (const float *)_apxFloats;
@end
@interface SKUniform ()
- (const float *)_apxFloats;
@end
@interface SKNode (ApxAttributes)
- (SKAttributeValue *)valueForAttributeNamed:(NSString *)key;
@end
@interface SKShader () {
 @public
  ApxKernels *_program;
  NSString *_made;  // of which names
  BOOL _broken, _moves;  // moves: it asks for the time
}
@end

@implementation SKShader
APX_VALUE(@"source", @"uniforms", @"attributes")
@synthesize source = _source, uniforms = _uniforms;
- (NSString *)source { return _source; }
- (NSArray<SKUniform *> *)uniforms { return _uniforms; }
- (void)dealloc { apx_kernels_free(_program); }
- (void)_apxForget {
  apx_kernels_free(_program);
  _program = NULL, _made = nil, _broken = NO;
  CHANGED();
}
- (void)setSource:(NSString *)source { _source = [source copy], [self _apxForget]; }
- (void)setUniforms:(NSArray<SKUniform *> *)u { _uniforms = [u copy] ?: @[], CHANGED(); }
- (void)setAttributes:(NSArray<SKAttribute *> *)a { _attributes = [a copy] ?: @[], CHANGED(); }
- (void)_apxBreak:(const char *)why {
  _broken = YES;
  NSLog(@"SKShader: Error: the fragment shader cannot be used: %s", why);
  apx_gap("SpriteKit: a shader that cannot be read or takes too long is not run");
}
// Reads the source when it was not read with these names yet.
- (BOOL)_apxRead:(const ApxShaderName *)names count:(int)count {
  NSMutableString *key = [NSMutableString new];
  for (int i = 0; i < count; i++) [key appendFormat:@"%s %d,", names[i].name, names[i].type];
  if (!_made || ![_made isEqual:key]) {
    [self _apxForget];
    _made = key;
    static const char *const macros[] = {"GL_ES 1", "__VERSION__ 100", "SKDefaultShading() (apx_default)", NULL};
    char why[200] = "it has no source";
    NSData *text = [_source dataUsingEncoding:NSUTF8StringEncoding];
    size_t length = 0;
    char *plain = text.length ? apx_shader_text(text.bytes, text.length, macros, &length, why) : NULL;
    if (plain) _program = apx_shader_read(plain, length, names, count, why), _moves = strstr(plain, "u_time") != NULL;
    free(plain);
    if (!_program) [self _apxBreak:why];
  }
  return _program && !_broken;
}
- (instancetype)initWithSource:(NSString *)source uniforms:(NSArray<SKUniform *> *)uniforms {
  if ((self = [super init])) _source = [source copy], _uniforms = [uniforms copy] ?: @[], _attributes = @[];
  return self;
}
- (instancetype)init { return [self initWithSource:nil uniforms:nil]; }
- (instancetype)initWithSource:(NSString *)source { return [self initWithSource:source uniforms:nil]; }
+ (instancetype)shader { return [self new]; }
+ (instancetype)shaderWithSource:(NSString *)source { return [[self alloc] initWithSource:source]; }
+ (instancetype)shaderWithSource:(NSString *)source uniforms:(NSArray *)uniforms { return [[self alloc] initWithSource:source uniforms:uniforms]; }
+ (instancetype)shaderWithFileNamed:(NSString *)name {
  NSString *path = [NSBundle.mainBundle pathForResource:name.stringByDeletingPathExtension ofType:name.pathExtension.length ? name.pathExtension : @"fsh"];
  return [self shaderWithSource:path ? [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:NULL] : nil];
}
- (void)addUniform:(SKUniform *)u { self.uniforms = [_uniforms arrayByAddingObject:u]; }
- (SKUniform *)uniformNamed:(NSString *)name {
  for (SKUniform *u in _uniforms) if ([u.name isEqual:name]) return u;
  return nil;
}
- (void)removeUniformNamed:(NSString *)name { self.uniforms = [_uniforms filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"name != %@", name]]; }
@end

@implementation SKAttribute
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithName:(NSString *)name type:(SKAttributeType)type {
  if ((self = [super init])) _name = [name copy], _type = type;
  return self;
}
+ (instancetype)attributeWithName:(NSString *)name type:(SKAttributeType)type { return [[self alloc] initWithName:name type:type]; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [self initWithName:[coder decodeObjectOfClass:NSString.class forKey:@"name"] ?: @"" type:[coder decodeIntegerForKey:@"type"]]; }
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_name forKey:@"name"], [coder encodeInteger:_type forKey:@"type"]; }
@end

@implementation SKAttributeValue {
  float _v[4];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super init])) for (int i = 0; i < 4; i++) _v[i] = [coder decodeFloatForKey:[NSString stringWithFormat:@"%d", i]];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { for (int i = 0; i < 4; i++) [coder encodeFloat:_v[i] forKey:[NSString stringWithFormat:@"%d", i]]; }
- (const float *)_apxFloats { return _v; }
#define FLOATS(is) \
  - (float)floatValue { return _v[0]; } \
  - (void)setFloatValue:(float)v { _v[0] = v; is(SKUniformTypeFloat); } \
  - (vector_float2)vectorFloat2Value { return (vector_float2){_v[0], _v[1]}; } \
  - (void)setVectorFloat2Value:(vector_float2)v { _v[0] = v.x, _v[1] = v.y; is(SKUniformTypeFloatVector2); } \
  - (vector_float3)vectorFloat3Value { return (vector_float3){_v[0], _v[1], _v[2]}; } \
  - (void)setVectorFloat3Value:(vector_float3)v { _v[0] = v.x, _v[1] = v.y, _v[2] = v.z; is(SKUniformTypeFloatVector3); } \
  - (vector_float4)vectorFloat4Value { return (vector_float4){_v[0], _v[1], _v[2], _v[3]}; } \
  - (void)setVectorFloat4Value:(vector_float4)v { _v[0] = v.x, _v[1] = v.y, _v[2] = v.z, _v[3] = v.w; is(SKUniformTypeFloatVector4); }
#define CHANGES(type) CHANGED()
FLOATS(CHANGES)
#define VALUE(name, type, key) + (instancetype)name:(type)v { SKAttributeValue *a = [self new]; a.key = v; return a; }
VALUE(valueWithFloat, float, floatValue)
VALUE(valueWithVectorFloat2, vector_float2, vectorFloat2Value)
VALUE(valueWithVectorFloat3, vector_float3, vectorFloat3Value)
VALUE(valueWithVectorFloat4, vector_float4, vectorFloat4Value)
@end

@implementation SKUniform {
  float _v[16];  // of a matrix: four for each column
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)_apxInit:(NSString *)name type:(SKUniformType)type __attribute__((objc_method_family(init))) {
  if ((self = [super init])) _name = [name copy], _uniformType = type;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self _apxInit:[coder decodeObjectOfClass:NSString.class forKey:@"name"] ?: @"" type:[coder decodeIntegerForKey:@"type"]])) {
    for (int i = 0; i < 16; i++) _v[i] = [coder decodeFloatForKey:[NSString stringWithFormat:@"%d", i]];
    _textureValue = [coder decodeObjectOfClass:SKTexture.class forKey:@"texture"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [coder encodeObject:_name forKey:@"name"], [coder encodeInteger:_uniformType forKey:@"type"], [coder encodeObject:_textureValue forKey:@"texture"];
  for (int i = 0; i < 16; i++) [coder encodeFloat:_v[i] forKey:[NSString stringWithFormat:@"%d", i]];
}
- (id)copyWithZone:(NSZone *)zone {
  SKUniform *u = [[SKUniform alloc] _apxInit:_name type:_uniformType];
  memcpy(u->_v, _v, sizeof _v);
  u.textureValue = _textureValue;
  return u;
}
// One without a type gets it with its first value.
#define BECOMES(type) if (!_uniformType) _uniformType = type; CHANGED()
FLOATS(BECOMES)
- (void)setTextureValue:(SKTexture *)t { _textureValue = t; BECOMES(SKUniformTypeTexture); }
#define MATRIX(n) \
  - (matrix_float##n##x##n)matrixFloat##n##x##n##Value { \
    matrix_float##n##x##n m; \
    for (int i = 0; i < n; i++) for (int k = 0; k < n; k++) m.columns[i][k] = _v[i * 4 + k]; \
    return m; \
  } \
  - (void)setMatrixFloat##n##x##n##Value:(matrix_float##n##x##n)m { \
    for (int i = 0; i < n; i++) for (int k = 0; k < n; k++) _v[i * 4 + k] = m.columns[i][k]; \
    BECOMES(SKUniformTypeFloatMatrix##n); \
  }
MATRIX(2)
MATRIX(3)
MATRIX(4)
- (const float *)_apxFloats { return _v; }
- (instancetype)initWithName:(NSString *)name { return [self _apxInit:name type:SKUniformTypeNone]; }
#define MADE(word, kindOf, key, kind) \
  - (instancetype)initWithName:(NSString *)name word:(kindOf)v { if ((self = [self _apxInit:name type:kind])) self.key = v; return self; } \
  + (instancetype)uniformWithName:(NSString *)name word:(kindOf)v { return [[self alloc] initWithName:name word:v]; }
MADE(float, float, floatValue, SKUniformTypeFloat)
MADE(texture, SKTexture *, textureValue, SKUniformTypeTexture)
MADE(vectorFloat2, vector_float2, vectorFloat2Value, SKUniformTypeFloatVector2)
MADE(vectorFloat3, vector_float3, vectorFloat3Value, SKUniformTypeFloatVector3)
MADE(vectorFloat4, vector_float4, vectorFloat4Value, SKUniformTypeFloatVector4)
MADE(matrixFloat2x2, matrix_float2x2, matrixFloat2x2Value, SKUniformTypeFloatMatrix2)
MADE(matrixFloat3x3, matrix_float3x3, matrixFloat3x3Value, SKUniformTypeFloatMatrix3)
MADE(matrixFloat4x4, matrix_float4x4, matrixFloat4x4Value, SKUniformTypeFloatMatrix4)
#define OF_GLKIT(kind, part, n, word, vector) \
  - (GLK##kind##n)word##Value { GLK##kind##n v; for (int i = 0; i < (vector ? n : n * n); i++) v.part[i] = _v[vector ? i : i / n * 4 + i % n]; return v; } \
  - (void)setFloat##kind##n##Value:(GLK##kind##n)v { for (int i = 0; i < (vector ? n : n * n); i++) _v[vector ? i : i / n * 4 + i % n] = v.part[i]; BECOMES(vector ? SKUniformTypeFloatVector2 + n - 2 : SKUniformTypeFloatMatrix2 + n - 2); } \
  MADE(word, GLK##kind##n, word##Value, vector ? SKUniformTypeFloatVector2 + n - 2 : SKUniformTypeFloatMatrix2 + n - 2)
OF_GLKIT(Vector, v, 2, floatVector2, 1)
OF_GLKIT(Vector, v, 3, floatVector3, 1)
OF_GLKIT(Vector, v, 4, floatVector4, 1)
OF_GLKIT(Matrix, m, 2, floatMatrix2, 0)
OF_GLKIT(Matrix, m, 3, floatMatrix3, 0)
OF_GLKIT(Matrix, m, 4, floatMatrix4, 0)
+ (instancetype)uniformWithName:(NSString *)name { return [[self alloc] initWithName:name]; }
@end

// ---- Running ----
enum { kNames = 64, kTextures = 16, kPixels = 512 * 512 };
static const long kSteps = 400000000;  // for one picture; more, and the shader is given up
typedef struct { __unsafe_unretained ApxSKPixels *of[kTextures]; bool near; } Textures;
static F4 texel(const ApxSKPixels *t, int x, int y) {
  const uint8_t *p = t->_p + (size_t)(y < 0 ? 0 : y >= t->_h ? t->_h - 1 : y) * t->_row + (size_t)(x < 0 ? 0 : x >= t->_w ? t->_w - 1 : x) * 4;
  return (F4){p[0], p[1], p[2], p[3]} / 255.f;
}
static F4 sampled(const ApxSKPixels *t, float u, float v, bool near) {  // v goes up
  if (!t) return (F4)1;
  if (!(u > 0)) u = 0;
  if (!(v > 0)) v = 0;
  float x = fminf(u, 1) * t->_w, y = (1 - fminf(v, 1)) * t->_h;
  if (near) return texel(t, (int)x, (int)y);
  x -= .5f, y -= .5f;
  int ix = (int)floorf(x), iy = (int)floorf(y);
  float fx = x - ix, fy = y - iy;
  return (texel(t, ix, iy) * (1 - fx) + texel(t, ix + 1, iy) * fx) * (1 - fy) + (texel(t, ix, iy + 1) * (1 - fx) + texel(t, ix + 1, iy + 1) * fx) * fy;
}
static F4 sample(void *context, int which, float x, float y) {
  const Textures *t = context;
  return which >= 0 && which < kTextures ? sampled(t->of[which], x, y, t->near && !which) : (F4)0;
}
// For each pixel how far along the path the nearest point of it is.
static float *along(CGPathRef path, CGRect area, int w, int h, double width, double *length) {
  float *all = calloc((size_t)w * h, sizeof *all), *off = malloc((size_t)w * h * sizeof *off);
  if (!all || !off) { free(all), free(off); return NULL; }
  for (long i = 0; i < (long)w * h; i++) off[i] = HUGE_VALF;
  __block CGPoint last = CGPointZero, first = CGPointZero;
  __block double gone = 0;
  __block int pieces = 0;
  double sx = w / area.size.width, sy = h / area.size.height, reach = width / 2 + 2 / MIN(sx, sy);
  void (^line)(CGPoint) = ^(CGPoint to) {
    double dx = to.x - last.x, dy = to.y - last.y, l = hypot(dx, dy);
    if (l > 0 && isfinite(l) && pieces++ < 20000) {
      int x0 = MAX(0, (MIN(last.x, to.x) - reach - area.origin.x) * sx), x1 = MIN(w - 1, (MAX(last.x, to.x) + reach - area.origin.x) * sx);
      int y0 = MAX(0, (CGRectGetMaxY(area) - MAX(last.y, to.y) - reach) * sy), y1 = MIN(h - 1, (CGRectGetMaxY(area) - MIN(last.y, to.y) + reach) * sy);
      for (int y = y0; y <= y1; y++)
        for (int x = x0; x <= x1; x++) {
          double px = area.origin.x + (x + .5) / sx - last.x, py = CGRectGetMaxY(area) - (y + .5) / sy - last.y;
          double t = MAX(0, MIN(1, (px * dx + py * dy) / (l * l))), d = hypot(px - t * dx, py - t * dy);
          long i = (long)y * w + x;
          if (d < off[i] - 1e-4) off[i] = d, all[i] = gone + t * l;
        }
    }
    if (isfinite(l)) gone += l;
    last = to;
  };
  CGPathApplyWithBlock(path, ^(const CGPathElement *e) {
    const CGPoint *p = e->points, a = last;
    switch (e->type) {
      case kCGPathElementMoveToPoint: last = first = p[0]; break;
      case kCGPathElementAddLineToPoint: line(p[0]); break;
      case kCGPathElementAddQuadCurveToPoint:
        for (int i = 1; i <= 16; i++) {
          double t = i / 16., s = 1 - t;
          line(CGPointMake(s * s * a.x + 2 * s * t * p[0].x + t * t * p[1].x, s * s * a.y + 2 * s * t * p[0].y + t * t * p[1].y));
        }
        break;
      case kCGPathElementAddCurveToPoint:
        for (int i = 1; i <= 24; i++) {
          double t = i / 24., s = 1 - t, k[4] = {s * s * s, 3 * s * s * t, 3 * s * t * t, t * t * t};
          line(CGPointMake(k[0] * a.x + k[1] * p[0].x + k[2] * p[1].x + k[3] * p[2].x, k[0] * a.y + k[1] * p[0].y + k[2] * p[1].y + k[3] * p[2].y));
        }
        break;
      case kCGPathElementCloseSubpath: line(first); break;
    }
  });
  free(off);
  *length = gone;
  return all;
}
static ApxKernelType typeOf(SKUniformType t) {
  static const ApxKernelType all[] = {K_VOID, K_FLOAT, K_VEC2, K_VEC3, K_VEC4, K_MAT2, K_MAT3, K_MAT4, K_SAMPLER};
  return t >= 0 && t <= SKUniformTypeTexture ? all[t] : K_VOID;
}
// UNDOCUMENTED: a node without a texture has a white one; v_color_mix is the colour that the texture is multiplied by, with the node's alpha;
// gl_FragCoord counts the pixels of the node's own picture. No more than 512 x 512 pixels are computed: a larger picture is drawn larger.
BOOL ApxSKShade(CGContextRef c, SKShader *shader, SKNode *node, const ApxSKPaint *paint) {
  enum { FRAGMENT, PLACE, MAIN, TIME, AT, MIX, LENGTH, DISTANCE, PLAIN, STANDARD };
  ApxShaderName names[kNames] = {{"gl_FragColor", K_VEC4, true}, {"gl_FragCoord", K_VEC4}, {"u_texture", K_SAMPLER}, {"u_time", K_FLOAT}, {"v_tex_coord", K_VEC2},
                                 {"v_color_mix", K_VEC4}, {"u_path_length", K_FLOAT}, {"v_path_distance", K_FLOAT}, {"apx_default", K_VEC4}};
  F4 start[kNames * 4] = {0};
  Textures textures = {.near = paint->near};
  textures.of[0] = paint->texture;
  int count = STANDARD, slot = STANDARD, pictures = 1;
  if (CGRectIsNull(paint->area) || CGRectIsEmpty(paint->area)) return NO;
  NSMutableArray *kept = [NSMutableArray new];  // the names' and the pictures' memory
  for (SKUniform *u in shader.uniforms) {
    ApxKernelType type = typeOf(u.uniformType);
    if (type == K_VOID || !u.name.length || count == kNames) continue;
    int n = apx_shader_slots(type);
    if (type == K_SAMPLER) {
      ApxSKPixels *p = u.textureValue._apxTexels;
      if (pictures == kTextures) continue;
      if (p) [kept addObject:p];
      start[slot] = (F4)(float)pictures, textures.of[pictures++] = p;
    } else {
      const float *v = [u _apxFloats];
      for (int i = 0; i < n; i++) start[slot + i] = type == K_FLOAT ? (F4)v[0] : (F4){v[i * 4], v[i * 4 + 1], v[i * 4 + 2], v[i * 4 + 3]};
    }
    NSString *name = u.name;
    [kept addObject:name];
    names[count++] = (ApxShaderName){name.UTF8String, type}, slot += n;
  }
  for (SKAttribute *a in shader.attributes) {
    static const ApxKernelType types[] = {K_VOID, K_FLOAT, K_VEC2, K_VEC3, K_VEC4, K_FLOAT, K_VEC2, K_VEC3, K_VEC4};
    ApxKernelType type = a.type >= 0 && a.type <= SKAttributeTypeVectorHalfFloat4 ? types[a.type] : K_VOID;
    if (type == K_VOID || !a.name.length || count == kNames) continue;
    const float *v = [[node valueForAttributeNamed:a.name] _apxFloats];
    if (v) start[slot] = type == K_FLOAT ? (F4)v[0] : (F4){v[0], v[1], v[2], v[3]};
    NSString *name = a.name;
    [kept addObject:name];
    names[count++] = (ApxShaderName){name.UTF8String, type}, slot++;
  }
  if (![shader _apxRead:names count:count]) return NO;
  const ApxKernels *program = shader->_program;
  if (shader->_moves) CHANGED();  // so that the next frame is drawn, too

  CGRect area = paint->area;
  CGFloat scale = ApxSKScale(c);
  double pixels = area.size.width * area.size.height * scale * scale, most = paint->most ?: kPixels;
  if (pixels > most) scale *= sqrt(most / pixels);
  float mix[4];
  for (int i = 0; i < 4; i++) mix[i] = i < 3 ? paint->mix[i] * paint->mix[3] * paint->alpha : paint->mix[3] * paint->alpha;
  start[TIME] = (F4)(float)fmod(node.scene._apxClock, 1 << 20);
  start[MIX] = (F4){mix[0], mix[1], mix[2], mix[3]};
  __block BOOL done = NO;
  const Textures *from = &textures;
  const F4 *begin = start;
  CGImageRef picture = ApxSKPicture(area, &scale, ^(CGContextRef d) {
    uint8_t *out = CGBitmapContextGetData(d);
    int w = (int)CGBitmapContextGetWidth(d), h = (int)CGBitmapContextGetHeight(d), slots = apx_shader_start(program, NULL);
    size_t row = CGBitmapContextGetBytesPerRow(d);
    double length = 0;
    float *distance = out && paint->path ? along(paint->path, area, w, h, paint->width, &length) : NULL;
    __block long steps = 0;
    __block bool late = false;
    if (out) dispatch_apply((size_t)(h + 7) / 8, dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^(size_t part) {
      F4 shared[slots + 1];
      ApxKernelWorld world = {(void *)from, sample, NULL, NULL};
      long mine = 0;
      for (int y = (int)part * 8; y < h && y < (int)part * 8 + 8; y++)
        for (int x = 0; x < w; x++) {
          if (__atomic_load_n(&late, __ATOMIC_RELAXED)) return;
          float u = (x + .5f) / w, v = 1 - (y + .5f) / h;
          memcpy(shared, begin, sizeof(F4) * (size_t)(slots < slot ? slots : slot));
          apx_shader_start(program, shared);
          shared[AT] = (F4){u, v, 0, 0};
          shared[PLACE] = (F4){x + .5f, h - y - .5f, 0, 1};
          shared[LENGTH] = (F4)(float)length, shared[DISTANCE] = (F4)(distance ? distance[(size_t)y * w + x] : 0);
          shared[PLAIN] = paint->shown ? sampled(paint->shown, u, v, true) * (float)paint->alpha : sampled(from->of[0], u, v, from->near) * begin[MIX];
          long before = mine;
          ApxShaderEnd end = apx_shader_run(program, shared, &world, &mine);
          if (end == APX_SHADER_LONG || __atomic_add_fetch(&steps, mine - before, __ATOMIC_RELAXED) > kSteps) { __atomic_store_n(&late, true, __ATOMIC_RELAXED); return; }
          uint8_t *p = out + (size_t)y * row + (size_t)x * 4;
          for (int i = 0; i < 4; i++) p[i] = end == APX_SHADER_GONE || !(shared[FRAGMENT][i] > 0) ? 0 : shared[FRAGMENT][i] >= 1 ? 255 : (uint8_t)(shared[FRAGMENT][i] * 255 + .5f);
        }
    });
    free(distance);
    if (late) [shader _apxBreak:"it takes too long"];
    done = out && !late;
  });
  if (picture && done) {
    CGContextSaveGState(c);
    CGContextSetAlpha(c, 1);  // the shader has seen to it
    CGContextDrawImage(c, area, picture);
    CGContextRestoreGState(c);
  }
  CGImageRelease(picture);
  [kept removeAllObjects];
  return picture && done;
}
