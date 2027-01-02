// Shaders of the app: SCNProgram, whose Metal functions draw a geometry instead of Raster.c, and shader modifiers, which become kernels that Raster.c calls while it shades.
#import "SceneKit_Private.h"
#import "Shader_Private.h"
#include <dlfcn.h>
#include <math.h>

#define METAL(name) NSClassFromString(@#name)
typedef struct { void *bytes; size_t length; } ApxMetalMemory;
typedef const char *(*ApxRunner)(id<MTLComputePipelineState>, const ApxMetalMemory *, int, const uint64_t *, int, const uint64_t *, int, uint32_t);
static ApxRunner runner(void) {
  static ApxRunner run;
  if (!run) run = (ApxRunner)dlsym(RTLD_DEFAULT, "ApxMetalRun");
  return run;
}

// ---- Values of the scene ----
void ApxSCNFillFrame(ApxShaderFrame *s, const ApxFrame *f, double time, float random) {
  M4 projection = f->projection, back = simd_inverse(f->view);
  for (int c = 0; c < 4; c++) projection.columns[c].z = (projection.columns[c].z + projection.columns[c].w) / 2;  // Metal's depths go from 0 to 1
  *s = (ApxShaderFrame){.viewTransform = f->view, .inverseViewTransform = back, .projectionTransform = projection, .viewProjectionTransform = simd_mul(projection, f->view), .viewToCubeTransform = back,
                        .ambientLightingColor = simd_make_float4(f->ambient, 1), .fogColor = simd_make_float4(f->fog, 1), .fogParameters = {0, 1, 1}, .time = time, .sinTime = sin(time), .cosTime = cos(time), .random01 = random};
  s->viewToCubeTransform.columns[3] = (V4){0, 0, 0, 1};
  if (f->fog_end > f->fog_start && f->fog_end > 0) { float over = 1 / (f->fog_end - f->fog_start); s->fogParameters = (V3){-over, 1 + f->fog_start * over, f->fog_exponent}; }
}
void ApxSCNFillNode(ApxShaderNode *n, const ApxShaderFrame *s, M4 model, ApxBox box) {
  M4 seen = simd_mul(s->viewTransform, model), clip = simd_mul(s->projectionTransform, seen);
  *n = (ApxShaderNode){.modelTransform = model, .inverseModelTransform = simd_inverse(model), .modelViewTransform = seen, .inverseModelViewTransform = simd_inverse(seen), .modelViewProjectionTransform = clip,
                       .inverseModelViewProjectionTransform = simd_inverse(clip), .inverseProjectionTransform = simd_inverse(s->projectionTransform)};
  n->normalTransform = simd_transpose(n->inverseModelViewTransform);
  if (!apx_has_box(box)) box = (ApxBox){{0, 0, 0}, {0, 0, 0}};
  ApxBox world = ApxSCNMoved(box, model);
  n->boundingBox = (simd_float2x3){{box.low, box.high}}, n->worldBoundingBox = (simd_float2x3){{world.low, world.high}};
}
typedef struct { const char *name; uint16_t offset, size; BOOL node; } Known;
#define FRAME(name) {#name, offsetof(ApxShaderFrame, name), sizeof(((ApxShaderFrame *)0)->name), NO}
#define NODE(name) {#name, offsetof(ApxShaderNode, name), sizeof(((ApxShaderNode *)0)->name), YES}
static const Known known[] = {FRAME(viewTransform), FRAME(inverseViewTransform), FRAME(projectionTransform), FRAME(viewProjectionTransform), FRAME(viewToCubeTransform), FRAME(ambientLightingColor), FRAME(fogColor),
  FRAME(fogParameters), FRAME(time), FRAME(sinTime), FRAME(cosTime), FRAME(random01), NODE(modelTransform), NODE(inverseModelTransform), NODE(modelViewTransform), NODE(inverseModelViewTransform), NODE(normalTransform),
  NODE(modelViewProjectionTransform), NODE(inverseModelViewProjectionTransform), NODE(boundingBox), NODE(worldBoundingBox), NODE(inverseProjectionTransform)};
static BOOL fill(MTLStructType *t, uint8_t *to, size_t size, const ApxShaderFrame *f, const ApxShaderNode *n) {  // the members that have the names above
  BOOL any = NO;
  for (MTLStructMember *m in t.members)
    for (int i = 0; i < (int)(sizeof known / sizeof *known); i++) {
      if (![m.name isEqualToString:@(known[i].name)]) continue;
      const uint8_t *from = known[i].node ? (const uint8_t *)n + known[i].offset : (const uint8_t *)f + known[i].offset;
      size_t bytes = m.dataType == MTLDataTypeFloat3x3 ? 48 : known[i].size, room = m.offset < size ? size - m.offset : 0;
      memcpy(to + m.offset, from, MIN(bytes, room)), any = YES;
    }
  return any;
}

// ---- Values of the app ----
static int numbers(id v, double out[16]) {  // how many numbers there are in it
  if ([v isKindOfClass:NSNumber.class]) return out[0] = [v doubleValue], 1;
  if ([v isKindOfClass:UIColor.class]) { V4 c = ApxSCNColor(v); for (int i = 0; i < 4; i++) out[i] = c[i]; return 4; }
  if (![v isKindOfClass:NSValue.class]) return 0;
  const char *t = [v objCType];
  NSUInteger size = 0, align = 0;
  NSGetSizeAndAlignment(t, &size, &align);
  uint8_t bytes[256];
  if (!size || size > sizeof bytes) return 0;
  [v getValue:bytes size:size];
  int n = 0;
  size_t at = 0;
  for (const char *c = t; *c && n < 16; c++) {
    if (*c == '{') { const char *e = strpbrk(c, "=}"); if (!e || *e == '}') return 0; c = e; continue; }  // the name of a structure
    if (*c == '"') { if (!(c = strchr(c + 1, '"'))) return n; continue; }
    size_t s = 0;
    switch (*c) {
#define ONE(code, type) case code: s = sizeof(type); if ((at = (at + s - 1) & ~(s - 1)) + s <= size) out[n++] = *(type *)(bytes + at); break;
      ONE('f', float) ONE('d', double) ONE('i', int) ONE('I', unsigned) ONE('q', long long) ONE('Q', unsigned long long) ONE('s', short) ONE('S', unsigned short) ONE('c', signed char) ONE('C', uint8_t) ONE('B', bool)
#undef ONE
      case '}': break;
      default: return 0;
    }
    at += s;
  }
  return n;
}
int ApxSCNShape(MTLDataType t, int *columns, int *kind) {  // the numbers in a column, or 0; kind: 0 float, 1 half, 2 int, 3 unsigned, 4 bool
  *columns = 1, *kind = 0;
  if (t >= MTLDataTypeFloat && t <= MTLDataTypeFloat4) return (int)(t - MTLDataTypeFloat) + 1;
  if (t >= MTLDataTypeHalf && t <= MTLDataTypeHalf4) return *kind = 1, (int)(t - MTLDataTypeHalf) + 1;
  if (t >= MTLDataTypeInt && t <= MTLDataTypeInt4) return *kind = 2, (int)(t - MTLDataTypeInt) + 1;
  if (t >= MTLDataTypeUInt && t <= MTLDataTypeUInt4) return *kind = 3, (int)(t - MTLDataTypeUInt) + 1;
  if (t >= MTLDataTypeBool && t <= MTLDataTypeBool4) return *kind = 4, (int)(t - MTLDataTypeBool) + 1;
  switch (t) {
    case MTLDataTypeFloat2x2: return *columns = 2, 2;
    case MTLDataTypeFloat2x3: return *columns = 2, 3;
    case MTLDataTypeFloat2x4: return *columns = 2, 4;
    case MTLDataTypeFloat3x2: return *columns = 3, 2;
    case MTLDataTypeFloat3x3: return *columns = 3, 3;
    case MTLDataTypeFloat3x4: return *columns = 3, 4;
    case MTLDataTypeFloat4x2: return *columns = 4, 2;
    case MTLDataTypeFloat4x3: return *columns = 4, 3;
    case MTLDataTypeFloat4x4: return *columns = 4, 4;
    default: return 0;
  }
}
BOOL ApxSCNPut(id v, MTLDataType type, uint8_t *to, size_t room) {
  if ([v isKindOfClass:NSData.class]) return memcpy(to, [v bytes], MIN(room, [v length])), YES;
  int columns, kind, rows = ApxSCNShape(type, &columns, &kind);
  static const uint8_t sizes[] = {4, 2, 4, 4, 1};
  double n[16] = {0};
  int given = v ? numbers(v, n) : 0;
  if (!rows || !given || (size_t)(columns * (rows == 3 ? 4 : rows) * sizes[kind]) > room + (rows == 3 ? sizes[kind] : 0)) return NO;
  if (given == 1 && columns == 1) for (int i = 1; i < rows; i++) n[i] = n[0];
  int source = given == 16 && columns > 1 ? 4 : rows;  // a smaller matrix is a corner of the 4 x 4 one
  for (int c = 0; c < columns; c++)
    for (int r = 0; r < rows; r++) {
      double x = c * source + r < 16 ? n[c * source + r] : 0;
      uint8_t *p = to + (c * (rows == 3 ? 4 : rows) + r) * sizes[kind];
      if (kind == 0) *(float *)p = x;
      else if (kind == 1) *(__fp16 *)p = x;
      else if (kind == 2) *(int32_t *)p = isfinite(x) ? MIN(INT32_MAX, MAX(INT32_MIN, x)) : 0;
      else if (kind == 3) *(uint32_t *)p = isfinite(x) ? MIN(UINT32_MAX, MAX(0, x)) : 0;
      else *p = x != 0;
    }
  return YES;
}
static MTLTextureDescriptor *shape(MTLPixelFormat format, NSUInteger w, NSUInteger h, BOOL mips) {
  return [METAL(MTLTextureDescriptor) texture2DDescriptorWithPixelFormat:format width:w height:h mipmapped:mips];
}
static id<MTLTexture> textureOf(ApxSCNPicture *p, BOOL raw, id<MTLDevice> device) {
  id<MTLTexture> t = p->_textures[raw];
  if (t) return t;
  const ApxImage *i = &p->image;
  t = [device newTextureWithDescriptor:shape(raw ? MTLPixelFormatRGBA8Unorm : MTLPixelFormatRGBA8Unorm_sRGB, i->width, i->height, YES)];
  for (int l = 0; l < i->levels && l < (int)t.mipmapLevelCount; l++) {
    int w = MAX(1, i->width >> l), h = MAX(1, i->height >> l);
    [t replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:l withBytes:i->level[l] bytesPerRow:(size_t)w * 4];
  }
  return p->_textures[raw] = t;
}
id<MTLTexture> ApxSCNTexture(id v, MTLTextureType kind, id<MTLDevice> device) {
  SCNMaterialProperty *of = [v isKindOfClass:SCNMaterialProperty.class] ? v : nil;
  if (of) v = of.contents;
  if (!v || !device) return nil;
  if ([v conformsToProtocol:@protocol(MTLTexture)]) return v;
  if (kind == MTLTextureTypeCube) {
    ApxSCNAround *a = [ApxSCNAround of:of ?: [SCNMaterialProperty materialPropertyWithContents:v]];
    if (!a || !a->s.face[0]) return nil;
    if (a->_texture) return a->_texture;
    int n = a->s.face[0]->width;
    id<MTLTexture> t = [device newTextureWithDescriptor:[METAL(MTLTextureDescriptor) textureCubeDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB size:n mipmapped:YES]];
    for (int f = 0; f < 6; f++)
      for (int l = 0; l < a->s.face[f]->levels && l < (int)t.mipmapLevelCount && a->s.face[f]->width == n && a->s.face[f]->height == n; l++) {
        int s = MAX(1, n >> l);
        [t replaceRegion:MTLRegionMake2D(0, 0, s, s) mipmapLevel:l slice:f withBytes:a->s.face[f]->level[l] bytesPerRow:(size_t)s * 4 bytesPerImage:0];
      }
    return a->_texture = t;
  }
  ApxSCNPicture *p = [ApxSCNPicture of:v];
  if (p) return textureOf(p, NO, device);
  if (![v isKindOfClass:UIColor.class] && ![v isKindOfClass:NSNumber.class]) return nil;
  V4 c = ApxSCNColor(v);
  uint8_t dot[4] = {apx_srgb(MIN(1, MAX(0, c.x))) * 255 + .5f, apx_srgb(MIN(1, MAX(0, c.y))) * 255 + .5f, apx_srgb(MIN(1, MAX(0, c.z))) * 255 + .5f, MIN(1, MAX(0, c.w)) * 255 + .5f};
  id<MTLTexture> t = [device newTextureWithDescriptor:shape(MTLPixelFormatRGBA8Unorm_sRGB, 1, 1, NO)];
  [t replaceRegion:MTLRegionMake2D(0, 0, 1, 1) mipmapLevel:0 withBytes:dot bytesPerRow:4];
  return t;
}
id<MTLSamplerState> ApxSCNSampler(SCNMaterialProperty *p, id<MTLDevice> device) {
  static const uint8_t address[] = {MTLSamplerAddressModeClampToEdge, MTLSamplerAddressModeRepeat, MTLSamplerAddressModeClampToZero, MTLSamplerAddressModeMirrorRepeat};
  p = [p isKindOfClass:SCNMaterialProperty.class] ? p : nil;
  static NSMutableDictionary *made;
  int s = p ? p.wrapS & 3 : 0, t = p ? p.wrapT & 3 : 0, small = p ? p.minificationFilter != SCNFilterModeNearest : 1, large = p ? p.magnificationFilter != SCNFilterModeNearest : 1, mip = p ? MIN(2, MAX(0, (int)p.mipFilter)) : SCNFilterModeNearest;
  NSNumber *key = @(s | t << 2 | small << 4 | large << 5 | mip << 6);
  @synchronized(METAL(MTLSamplerDescriptor)) {
    id<MTLSamplerState> old = made[key];
    if (old) return old;
    MTLSamplerDescriptor *d = [METAL(MTLSamplerDescriptor) new];
    d.sAddressMode = address[s], d.tAddressMode = d.rAddressMode = address[t], d.minFilter = small ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest, d.magFilter = large ? MTLSamplerMinMagFilterLinear : MTLSamplerMinMagFilterNearest;
    d.mipFilter = mip == SCNFilterModeNone ? MTLSamplerMipFilterNotMipmapped : mip == SCNFilterModeLinear ? MTLSamplerMipFilterLinear : MTLSamplerMipFilterNearest;
    old = [device newSamplerStateWithDescriptor:d];
    if (!made) made = [NSMutableDictionary new];
    if (old) made[key] = old;
    return old;
  }
}

// ---- What Metal draws into ----
@implementation ApxSCNMetal {
  id<MTLCommandQueue> _queue;
  id<MTLBuffer> _memory;
  id<MTLTexture> _picture, _distance;
  id<MTLCommandBuffer> _commands;
  id<MTLRenderCommandEncoder> _encoder;
  MTLRenderPassDescriptor *_pass;
  float *_far;
}
+ (ApxSCNMetal *)of:(id<MTLCommandQueue>)queue width:(int)w height:(int)h {
  if (w < 1 || h < 1 || w > 16384 || h > 16384) return nil;
  ApxSCNMetal *m = [self new];
  m->width = w, m->height = h, m->_queue = queue;
  size_t n = (size_t)w * h;
  if (queue) m->_memory = [queue.device newBufferWithLength:n * sizeof(V4) options:MTLResourceStorageModeShared], m->color = m->_memory.contents;
  else if (!posix_memalign((void **)&m->color, 16, n * sizeof(V4))) m->_owns = YES;
  m->depth = malloc(n * sizeof *m->depth);
  if (!m->color || !m->depth) return nil;
  memset(m->color, 0, n * sizeof(V4));
  for (size_t i = 0; i < n; i++) m->depth[i] = -FLT_MAX;
  return m;
}
- (void)dealloc { if (_owns) free(color); free(depth), free(_far); }
- (id<MTLTexture>)picture {
  if (_picture || !_memory) return _picture;
  MTLTextureDescriptor *d = shape(MTLPixelFormatRGBA32Float, width, height, NO);
  d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
  return _picture = [_memory newTextureWithDescriptor:d offset:0 bytesPerRow:(size_t)width * 16];
}
// Raster.c keeps 1 / w, or -z without perspective; Metal the depth from 0 to 1.
- (float)to:(float)z { return z == -FLT_MAX ? 1 : projection.columns[3].w == 0 ? MIN(1, MAX(0, (-projection.columns[2].z + projection.columns[3].z * z + 1) / 2)) : (1 - z) / 2; }
- (float)from:(float)d { return d >= 1 ? -FLT_MAX : projection.columns[3].w == 0 ? (2 * d - 1 + projection.columns[2].z) / projection.columns[3].z : 1 - 2 * d; }
- (id<MTLTexture>)distance {
  if (!_distance && _memory) {
    MTLTextureDescriptor *d = shape(MTLPixelFormatDepth32Float, width, height, NO);
    d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, d.storageMode = MTLStorageModeShared;
    _distance = [_queue.device newTextureWithDescriptor:d], _far = malloc((size_t)width * height * 4);
  }
  if (!_distance || !_far) return nil;
  for (size_t i = 0, n = (size_t)width * height; i < n; i++) _far[i] = [self to:depth[i]];
  [_distance replaceRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0 withBytes:_far bytesPerRow:(size_t)width * 4];
  return _distance;
}
- (MTLRenderPassDescriptor *)pass {
  if (_pass) return _pass;
  MTLRenderPassDescriptor *p = [METAL(MTLRenderPassDescriptor) renderPassDescriptor];
  p.colorAttachments[0].texture = self.picture, p.colorAttachments[0].loadAction = MTLLoadActionLoad, p.colorAttachments[0].storeAction = MTLStoreActionStore;
  p.depthAttachment.texture = _distance ?: self.distance, p.depthAttachment.loadAction = MTLLoadActionLoad, p.depthAttachment.storeAction = MTLStoreActionStore;
  return _pass = p;
}
- (id<MTLRenderCommandEncoder>)encoder {
  if (_encoder || !_memory) return _encoder;
  MTLRenderPassDescriptor *p = self.pass;
  [self distance];
  _commands = [_queue commandBuffer];
  return _encoder = [_commands renderCommandEncoderWithDescriptor:p];
}
- (void)takeDepths:(id<MTLTexture>)from {
  size_t n = (size_t)width * height;
  if (!_far || from.width != (NSUInteger)width || from.height != (NSUInteger)height) return;
  float *now = malloc(n * 4);
  if (!now) return;
  [from getBytes:now bytesPerRow:(size_t)width * 4 fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
  for (size_t i = 0; i < n; i++) if (now[i] != _far[i]) depth[i] = [self from:now[i]];  // the others stay as exact as they are
  free(now);
}
- (void)close {
  if (!_encoder) return;
  [_encoder endEncoding], [_commands commit], [_commands waitUntilCompleted];
  _encoder = nil, _commands = nil, used = YES;
  [self takeDepths:_distance];
}
@end

// ---- A pair of functions ----
@implementation ApxSCNPipe
static id<MTLLibrary> usual(id<MTLDevice> device) {
  static id<MTLLibrary> own;
  static BOOL looked;
  @synchronized(ApxSCNPipe.class) { if (!looked) looked = YES, own = [device newDefaultLibrary]; }
  return own;
}
static int meaning(NSString *name, NSUInteger number) {  // of a vertex attribute, by its name, else by its number: 0 to 9 in the order of the documentation
  static NSDictionary *names;
  if (!names) names = @{@"position" : @0, @"normal" : @1, @"tangent" : @2, @"color" : @3, @"texcoord" : @6, @"texcoord0" : @6, @"texcoord1" : @7, @"texcoord2" : @8, @"texcoord3" : @9, @"texturecoordinate" : @6, @"texturecoordinates" : @6,
                         @"texcoords" : @6, @"uv" : @6, @"uv0" : @6, @"uv1" : @7};
  NSNumber *n = names[[name.lowercaseString stringByReplacingOccurrencesOfString:@"_" withString:@""]];
  return n ? n.intValue : number < 10 ? (int)number : -1;
}
+ (ApxSCNPipe *)vertex:(NSString *)v fragment:(NSString *)f library:(id<MTLLibrary>)l device:(id<MTLDevice>)device key:(NSString *)key states:(void (^)(MTLRenderPipelineDescriptor *))states error:(NSError **)error {
  static NSMutableDictionary *made;
  l = l ?: usual(device);
  NSString *whole = [NSString stringWithFormat:@"%p/%@/%@/%@", l, v, f, key];
  @synchronized(self) {
    ApxSCNPipe *old = made[whole];
    if (old) return old;
  }
  NSError *(^wrong)(NSString *) = ^NSError *(NSString *text) { return [NSError errorWithDomain:SCNErrorDomain code:SCNProgramCompilationError userInfo:@{NSLocalizedDescriptionKey : text}]; };
  id<MTLFunction> vf = v ? [l newFunctionWithName:v] : nil, ff = f ? [l newFunctionWithName:f] : nil;
  if (vf.functionType != MTLFunctionTypeVertex || (f && ff.functionType != MTLFunctionTypeFragment)) {
    if (error) *error = wrong([NSString stringWithFormat:!l ? @"There is no Metal library with the functions %@ and %@." : @"The Metal library has no vertex function %@ and fragment function %@.", v, f]);
    return nil;
  }
  ApxSCNPipe *p = [self new];
  MTLRenderPipelineDescriptor *d = [METAL(MTLRenderPipelineDescriptor) new];
  d.vertexFunction = vf, d.fragmentFunction = ff, d.colorAttachments[0].pixelFormat = MTLPixelFormatRGBA32Float, d.depthAttachmentPixelFormat = MTLPixelFormatDepth32Float;
  MTLVertexDescriptor *inputs = [METAL(MTLVertexDescriptor) vertexDescriptor];
  NSArray<MTLVertexAttribute *> *all = vf.vertexAttributes;
  int buffer = 30;
  for (MTLVertexAttribute *a in all) {
    int columns, kind, rows = ApxSCNShape(a.attributeType, &columns, &kind), what = meaning(a.name, a.attributeIndex);
    if (!rows || a.attributeIndex > 30 || p->attributes >= 16) continue;
    int source = what == 0 || what == 1 ? 3 : what >= 6 ? 2 : 4;
    BOOL whole_ = kind >= 2;
    MTLVertexFormat format = whole_ ? MTLVertexFormatUInt + rows - 1 : MTLVertexFormatFloat + MIN(rows, source) - 1;
    if (kind == 2) format = MTLVertexFormatInt + rows - 1;
    inputs.attributes[a.attributeIndex].format = format, inputs.attributes[a.attributeIndex].bufferIndex = buffer;
    inputs.layouts[buffer].stride = source == 2 ? 8 : 16;
    p->attribute[p->attributes] = what, p->buffer[p->attributes++] = buffer--;
  }
  if (p->attributes) d.vertexDescriptor = inputs;
  if (states) states(d);
  MTLRenderPipelineReflection *r = nil;
  NSError *e = nil;
  p->state = [device newRenderPipelineStateWithDescriptor:d options:MTLPipelineOptionArgumentInfo | MTLPipelineOptionBufferTypeInfo reflection:&r error:&e];
  if (!p->state) {
    if (error) *error = wrong(e.localizedDescription ?: @"The functions do not fit together.");
    return nil;
  }
  p->arguments = @[r.vertexArguments ?: @[], r.fragmentArguments ?: @[]];
  @synchronized(self) {
    if (!made || made.count > 256) made = [NSMutableDictionary new];
    made[whole] = p;
  }
  return p;
}
@end

@interface ApxSCNStream : NSObject <SCNBufferStream> {
 @public
  NSMutableData *_all;
}
@end
@implementation ApxSCNStream
- (void)writeBytes:(const void *)bytes length:(NSUInteger)n {
  if (!_all) _all = [NSMutableData new];
  if (bytes && n && n < 1 << 28) [_all appendBytes:bytes length:n];
}
@end

// ---- One thing that is drawn with such a pair ----
static void tangents(const ApxMesh *m, V4 **out) {  // along u of the first picture, with the side of the bitangent in w
  V4 *t = NULL;
  V3 *side = calloc(m->count + 1, sizeof *side);
  if (!side || posix_memalign((void **)&t, 16, (m->count + 1) * sizeof *t)) { free(side), *out = NULL; return; }
  memset(t, 0, m->count * sizeof *t);
  for (int k = 0; k < m->parts && m->uv[0]; k++)
    for (uint32_t i = 0; m->part[k].kind == APX_TRIANGLES && i + 2 < m->part[k].count; i += 3) {
      const uint32_t *c = m->part[k].index + i;
      if (c[0] >= m->count || c[1] >= m->count || c[2] >= m->count) continue;
      V3 a = m->position[c[1]] - m->position[c[0]], b = m->position[c[2]] - m->position[c[0]];
      V2 u = m->uv[0][c[1]] - m->uv[0][c[0]], v = m->uv[0][c[2]] - m->uv[0][c[0]];
      float d = u.x * v.y - v.x * u.y;
      if (!(fabsf(d) > 1e-12f)) continue;
      V3 along = (a * v.y - b * u.y) / d, up = (a * v.x - b * u.x) / d;  // up in the picture
      for (int j = 0; j < 3; j++) t[c[j]].xyz += along, side[c[j]] += up;
    }
  for (uint32_t i = 0; i < m->count; i++) {
    V3 n = m->normal ? m->normal[i] : (V3){0, 0, 1}, x = t[i].xyz - n * simd_dot(n, t[i].xyz);
    x = apx_unit(x, apx_unit(simd_cross(fabsf(n.y) < .9f ? (V3){0, 1, 0} : (V3){1, 0, 0}, n), (V3){1, 0, 0}));
    t[i] = simd_make_float4(x, simd_dot(simd_cross(x, n), side[i]) < 0 ? -1 : 1);  // the documentation: the bitangent is tangent x normal, times w
  }
  free(side), *out = t;
}
@implementation ApxSCNDraw {
  ApxSCNPipe *_pipe;
  NSMutableArray *_buffers[2], *_textures[2], *_samplers[2];  // of the vertex and the fragment function: [number, object]
  NSMutableArray *_inputs;
  id<MTLBuffer> _index;
  NSUInteger _count;
  MTLPrimitiveType _kind;
  id<MTLDepthStencilState> _depth;
}
- (instancetype)init {
  if ((self = [super init])) {
    for (int i = 0; i < 2; i++) _buffers[i] = [NSMutableArray new], _textures[i] = [NSMutableArray new], _samplers[i] = [NSMutableArray new];
    _inputs = [NSMutableArray new], cull = MTLCullModeNone, winding = MTLWindingCounterClockwise;
  }
  return self;
}
- (void)depth:(MTLCompareFunction)compare write:(BOOL)write stencil:(void (^)(MTLDepthStencilDescriptor *))stencil device:(id<MTLDevice>)device {
  MTLDepthStencilDescriptor *d = [METAL(MTLDepthStencilDescriptor) new];
  d.depthCompareFunction = compare, d.depthWriteEnabled = write;
  if (stencil) stencil(d);
  _depth = [device newDepthStencilStateWithDescriptor:d];
}
- (void)mesh:(const ApxMesh *)m item:(const ApxItem *)item device:(id<MTLDevice>)device pipe:(ApxSCNPipe *)pipe {
  _pipe = pipe;
  V4 *tangent = NULL;
  for (int i = 0; i < pipe->attributes; i++) {
    int what = pipe->attribute[i];
    size_t n = m->count, size = what >= 6 ? 8 : 16;
    const void *from = what == 0 ? (const void *)m->position : what == 1 ? m->normal : what == 3 ? (const void *)m->color : what == 6 ? (const void *)m->uv[0] : what == 7 ? m->uv[1] ?: m->uv[0] : NULL;
    if (what == 2) { if (!tangent) tangents(m, &tangent); from = tangent; }
    id<MTLBuffer> b = from ? [device newBufferWithBytes:from length:n * size options:0] : [device newBufferWithLength:MAX(16, n * size) options:0];
    if (what == 3 && !from) for (size_t k = 0; k < n; k++) ((V4 *)b.contents)[k] = (V4){1, 1, 1, 1};
    if (b) [_inputs addObject:@[@(pipe->buffer[i]), b]];
  }
  free(tangent);
  static const uint8_t kinds[] = {MTLPrimitiveTypeTriangle, MTLPrimitiveTypeLine, MTLPrimitiveTypePoint};
  // an index that is not there would read other memory
  uint32_t *index = item->indices ? malloc(item->indices * 4) : NULL;
  for (uint32_t i = 0; index && i < item->indices; i++) index[i] = item->index[i] < m->count ? item->index[i] : 0;
  if (index) _index = [device newBufferWithBytes:index length:item->indices * 4 options:0], _count = item->indices;
  free(index);
  _kind = kinds[item->kind];
}
- (void)quadWith:(ApxSCNPipe *)pipe device:(id<MTLDevice>)device {
  static const float corner[4][4] = {{-1, -1, 0, 1}, {1, -1, 0, 1}, {-1, 1, 0, 1}, {1, 1, 0, 1}}, uv[4][2] = {{0, 1}, {1, 1}, {0, 0}, {1, 0}}, front[4][4] = {{0, 0, 1, 0}, {0, 0, 1, 0}, {0, 0, 1, 0}, {0, 0, 1, 0}};
  _pipe = pipe, _kind = MTLPrimitiveTypeTriangleStrip, _count = 4;
  for (int i = 0; i < pipe->attributes; i++) {
    int what = pipe->attribute[i];
    id<MTLBuffer> b = what >= 6 ? [device newBufferWithBytes:uv length:sizeof uv options:0] : [device newBufferWithBytes:what == 0 ? corner : front length:sizeof corner options:0];
    if (b) [_inputs addObject:@[@(pipe->buffer[i]), b]];
  }
}
// bytes: what a handler of the app wrote for a buffer of this name, or nil; value: a value for a name; texture: one with its settings, for a name.
- (void)bind:(const ApxShaderFrame *)f node:(const ApxShaderNode *)n device:(id<MTLDevice>)device bytes:(NSData *(^)(NSString *, NSUInteger))bytes value:(id (^)(NSString *))value texture:(id (^)(NSString *, SCNMaterialProperty **))texture {
  for (int stage = 0; stage < 2; stage++) {
    NSMutableDictionary<NSNumber *, SCNMaterialProperty *> *settings = [NSMutableDictionary new];
    for (MTLArgument *a in _pipe->arguments[stage]) {
      if (a.type != MTLArgumentTypeTexture) continue;
      SCNMaterialProperty *p = nil;
      id v = texture(a.name, &p);
      id<MTLTexture> t = ApxSCNTexture(v ?: p, a.textureType, device);
      if (p) settings[@(a.index)] = p;
      if (t) [_textures[stage] addObject:@[@(a.index), t]];
    }
    for (MTLArgument *a in _pipe->arguments[stage]) {
      if (a.type == MTLArgumentTypeSampler) {
        SCNMaterialProperty *p = nil;
        texture(a.name, &p);
        id<MTLSamplerState> s = ApxSCNSampler(p ?: settings[@(a.index)], device);
        if (s) [_samplers[stage] addObject:@[@(a.index), s]];
        continue;
      }
      if (a.type != MTLArgumentTypeBuffer) continue;
      BOOL own = NO;
      if (stage == 0) for (int i = 0; i < _pipe->attributes; i++) own |= _pipe->buffer[i] == (int)a.index;
      if (own || a.bufferDataSize > 1 << 24) continue;  // the vertices of [[stage_in]]
      NSUInteger size = MAX(a.bufferDataSize, 16);
      NSData *given = bytes(a.name, size);
      NSMutableData *d = [NSMutableData dataWithLength:MAX(size, given.length)];
      MTLStructType *t = a.bufferStructType;
      BOOL scenes = [a.name isEqualToString:@"scn_frame"] || [a.name isEqualToString:@"scn_node"];
      if (given) memcpy(d.mutableBytes, given.bytes, given.length);
      else if (t && (a.index < 2 || scenes)) fill(t, d.mutableBytes, d.length, f, n);
      if (!given && !scenes) {  // what the app says wins over what the scene knows by the same name
        id v = value(a.name);
        if ([v isKindOfClass:NSData.class] && [v length] > d.length) d.length = [v length];
        if (!v || !ApxSCNPut(v, a.bufferDataType, d.mutableBytes, d.length))
          for (MTLStructMember *m in t.members) {
            id one = value([NSString stringWithFormat:@"%@.%@", a.name, m.name]) ?: value(m.name);
            if (one && m.offset < d.length) ApxSCNPut(one, m.dataType, (uint8_t *)d.mutableBytes + m.offset, d.length - m.offset);
          }
      }
      id<MTLBuffer> b = [device newBufferWithBytes:d.bytes length:d.length options:0];
      if (b) [_buffers[stage] addObject:@[@(a.index), b]];
    }
  }
}
- (void)drawIn:(id<MTLRenderCommandEncoder>)e {
  if (!e || !_pipe || !_count) return;
  [e pushDebugGroup:@"SceneKit"];
  [e setRenderPipelineState:_pipe->state], [e setCullMode:cull], [e setFrontFacingWinding:winding];
  if (_depth) [e setDepthStencilState:_depth], [e setStencilReferenceValue:reference];
  for (NSArray *i in _inputs) [e setVertexBuffer:i[1] offset:0 atIndex:[i[0] unsignedIntegerValue]];
  for (NSArray *i in _buffers[0]) [e setVertexBuffer:i[1] offset:0 atIndex:[i[0] unsignedIntegerValue]];
  for (NSArray *i in _textures[0]) [e setVertexTexture:i[1] atIndex:[i[0] unsignedIntegerValue]];
  for (NSArray *i in _samplers[0]) [e setVertexSamplerState:i[1] atIndex:[i[0] unsignedIntegerValue]];
  for (NSArray *i in _buffers[1]) [e setFragmentBuffer:i[1] offset:0 atIndex:[i[0] unsignedIntegerValue]];
  for (NSArray *i in _textures[1]) [e setFragmentTexture:i[1] atIndex:[i[0] unsignedIntegerValue]];
  for (NSArray *i in _samplers[1]) [e setFragmentSamplerState:i[1] atIndex:[i[0] unsignedIntegerValue]];
  if (_index) [e drawIndexedPrimitives:_kind indexCount:_count indexType:MTLIndexTypeUInt32 indexBuffer:_index indexBufferOffset:0];
  else [e drawPrimitives:_kind vertexStart:0 vertexCount:_count];
  [e popDebugGroup];
}
@end

// ---- SCNProgram ----
@implementation SCNProgram {
  NSMutableDictionary<NSString *, NSString *> *_semantics;
  NSMutableDictionary<NSString *, NSArray *> *_handlers;  // [frequency, block]
  NSString *_told;  // what was wrong last, said once
}
+ (instancetype)program { return [self new]; }
- (instancetype)init {
  if ((self = [super init])) _opaque = YES, _semantics = [NSMutableDictionary new], _handlers = [NSMutableDictionary new];
  return self;
}
APX_SHOWN(BOOL, opaque, setOpaque) APX_SHOWN(id<MTLLibrary>, library, setLibrary)
- (void)setVertexFunctionName:(NSString *)v { ApxSCNChanged(), _vertexFunctionName = [v copy]; }
- (void)setFragmentFunctionName:(NSString *)v { ApxSCNChanged(), _fragmentFunctionName = [v copy]; }
- (void)setSemantic:(NSString *)semantic forSymbol:(NSString *)symbol options:(NSDictionary *)options { if (symbol) _semantics[symbol] = semantic; }
- (NSString *)semanticForSymbol:(NSString *)symbol { return symbol ? _semantics[symbol] : nil; }
- (void)handleBindingOfBufferNamed:(NSString *)name frequency:(SCNBufferFrequency)frequency usingBlock:(SCNBufferBindingBlock)block {
  if (name) @synchronized(self) { _handlers[name] = block ? @[@(frequency), [block copy]] : nil; }
}
- (NSArray *)_apxHandler:(NSString *)name { @synchronized(self) { return _handlers[name]; } }
- (BOOL)_apxOpaque {
  id<SCNProgramDelegate> d = _delegate;
  return [d respondsToSelector:@selector(programIsOpaque:)] ? [d programIsOpaque:self] : _opaque;
}
- (void)_apxWrong:(NSError *)e {
  NSString *text = e.localizedDescription ?: @"";
  if ([text isEqual:_told]) return;
  _told = text;
  NSLog(@"SCNProgram: %@", text);
  id<SCNProgramDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(program:handleError:)]) [d program:self handleError:e];
}
+ (NSArray *)_apxKeys { return @[@"vertexShader", @"fragmentShader", @"geometryShader", @"vertexFunctionName", @"fragmentFunctionName", @"opaque"]; }
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { if ((self = [self init])) ApxSCNDecode(self, coder); return self; }
- (void)encodeWithCoder:(NSCoder *)coder { ApxSCNEncode(self, coder); }
- (id)copyWithZone:(NSZone *)zone {
  SCNProgram *p = [self.class new];
  ApxSCNCopy(self, p);
  p->_library = _library, p->_delegate = _delegate, p->_tessellationControlShader = _tessellationControlShader, p->_tessellationEvaluationShader = _tessellationEvaluationShader;
  [p->_semantics addEntriesFromDictionary:_semantics];
  @synchronized(self) { [p->_handlers addEntriesFromDictionary:_handlers]; }
  return p;
}
@end
ApxSCNDraw *ApxSCNProgramDraw(SCNProgram *p, id<SCNShadable> shadable, SCNNode *node, const ApxMesh *m, const ApxItem *item, const ApxShaderFrame *f, id<SCNSceneRenderer> renderer, NSMutableDictionary *written) {
  if (!p.vertexFunctionName && !p.fragmentFunctionName) {
    if (p.vertexShader || p.fragmentShader) {
      apx_gap("SceneKit: programs in GLSL are not run; Metal functions are");
      [p _apxWrong:[NSError errorWithDomain:SCNErrorDomain code:SCNProgramCompilationError userInfo:@{NSLocalizedDescriptionKey : @"Programs in GLSL are not supported by a renderer that uses Metal."}]];
    }
    return nil;
  }
  id<MTLDevice> device = renderer.device;
  if (!device) return nil;
  NSError *e = nil;
  BOOL opaque = !item->transparent;
  ApxSCNPipe *pipe = [ApxSCNPipe vertex:p.vertexFunctionName fragment:p.fragmentFunctionName library:p.library device:device key:opaque ? @"opaque" : @"over" states:^(MTLRenderPipelineDescriptor *d) {
    if (opaque) return;  // UNDOCUMENTED: the color is multiplied by its alpha, as everything that is drawn here
    MTLRenderPipelineColorAttachmentDescriptor *c = d.colorAttachments[0];
    c.blendingEnabled = YES, c.sourceRGBBlendFactor = c.sourceAlphaBlendFactor = MTLBlendFactorOne, c.destinationRGBBlendFactor = c.destinationAlphaBlendFactor = MTLBlendFactorOneMinusSourceAlpha;
  } error:&e];
  if (!pipe) return [p _apxWrong:e], nil;
  ApxSCNDraw *d = [ApxSCNDraw new];
  const ApxMaterial *material = item->material;
  ApxShaderNode n;
  ApxSCNFillNode(&n, f, item->model, m->box);
  [d mesh:m item:item device:device pipe:pipe];
  [d depth:!material || material->reads_depth ? MTLCompareFunctionLessEqual : MTLCompareFunctionAlways write:!material || material->writes_depth stencil:nil device:device];
  M3 turn = {{item->model.columns[0].xyz, item->model.columns[1].xyz, item->model.columns[2].xyz}};
  int faces = item->faces & 3;
  d->cull = faces == 1 ? MTLCullModeBack : faces == 2 ? MTLCullModeFront : MTLCullModeNone, d->winding = simd_determinant(turn) < 0 ? MTLWindingClockwise : MTLWindingCounterClockwise;
  [d bind:f node:&n device:device bytes:^NSData *(NSString *name, NSUInteger size) {
    NSArray *h = [p _apxHandler:name];
    if (!h) return nil;
    SCNBufferFrequency often = [h[0] integerValue];
    NSString *key = [NSString stringWithFormat:@"%p/%@/%p/%p", p, name, often == SCNBufferFrequencyPerFrame ? nil : node, often == SCNBufferFrequencyPerShadable ? shadable : nil];
    NSData *old = written[key];
    if (old) return old;
    ApxSCNStream *s = [ApxSCNStream new];
    ((SCNBufferBindingBlock)h[1])(s, node, shadable, (SCNRenderer *)renderer);
    return written[key] = s->_all ?: [NSData data];
  } value:^id(NSString *name) { return ApxSCNValue(shadable, name); } texture:^id(NSString *name, SCNMaterialProperty **property) {
    id v = ApxSCNValue(shadable, name);
    if ([v isKindOfClass:SCNMaterialProperty.class]) { *property = v; return nil; }
    return [v isKindOfClass:NSNumber.class] || [v isKindOfClass:NSValue.class] ? nil : v;
  }];
  return d;
}
id ApxSCNValue(id object, NSString *name) {  // nil if nobody gave one
  @try { return [object valueForKey:name]; } @catch (NSException *e) { return nil; }
}

// ---- Shader modifiers ----
typedef struct { __unsafe_unretained NSString *name, *metal; MTLDataType type; uint8_t size, align; } Kind;
static const Kind kinds[] = {{@"float", @"float", MTLDataTypeFloat, 4, 4}, {@"vec2", @"float2", MTLDataTypeFloat2, 8, 8}, {@"vec3", @"float3", MTLDataTypeFloat3, 16, 16}, {@"vec4", @"float4", MTLDataTypeFloat4, 16, 16},
  {@"int", @"int", MTLDataTypeInt, 4, 4}, {@"ivec2", @"int2", MTLDataTypeInt2, 8, 8}, {@"ivec3", @"int3", MTLDataTypeInt3, 16, 16}, {@"ivec4", @"int4", MTLDataTypeInt4, 16, 16}, {@"uint", @"uint", MTLDataTypeUInt, 4, 4},
  {@"half", @"half", MTLDataTypeHalf, 2, 2}, {@"half2", @"half2", MTLDataTypeHalf2, 4, 4}, {@"half3", @"half3", MTLDataTypeHalf3, 8, 8}, {@"half4", @"half4", MTLDataTypeHalf4, 8, 8}, {@"bool", @"bool", MTLDataTypeBool, 1, 1},
  {@"mat2", @"float2x2", MTLDataTypeFloat2x2, 16, 8}, {@"mat3", @"float3x3", MTLDataTypeFloat3x3, 48, 16}, {@"mat4", @"float4x4", MTLDataTypeFloat4x4, 64, 16}, {@"mat4x4", @"float4x4", MTLDataTypeFloat4x4, 64, 16}};
static const Kind *kindOf(NSString *name) {
  for (int i = 0; i < (int)(sizeof kinds / sizeof *kinds); i++) if ([name isEqual:kinds[i].name] || [name isEqual:kinds[i].metal]) return kinds + i;
  return NULL;
}
@interface ApxSCNArgument : NSObject {
 @public
  NSString *_name;
  const Kind *_kind;  // NULL: a texture
  BOOL _cube;
  size_t _offset;
  id _usual;
}
@end
@implementation ApxSCNArgument
@end
@interface ApxSCNSnippet : NSObject {  // one entry of the dictionary, read and compiled
 @public
  NSMutableArray<ApxSCNArgument *> *_arguments;
  BOOL _transparent, _opaque, _discards, _quads;  // _quads: it asks for the change from pixel to pixel
  id<MTLComputePipelineState> _state;
  size_t _size;
  int _stage;  // 0: geometry
}
@end
static NSRegularExpression *pattern(NSString *text) { return [NSRegularExpression regularExpressionWithPattern:text options:0 error:NULL]; }
static id usualValue(const Kind *k, NSString *text) {  // of "1.5", "vec3(1.0, 0.5, 0.0)" or "vec3(1.0)"
  double n[16] = {0};
  int count = 0;
  NSRange open = [text rangeOfString:@"("];
  NSScanner *s = [NSScanner scannerWithString:open.length ? [text substringFromIndex:NSMaxRange(open)] : text];
  s.charactersToBeSkipped = [NSCharacterSet characterSetWithCharactersInString:@" \t\r\n,f"];
  for (double d; count < 16 && [s scanDouble:&d];) n[count++] = d;
  if ([text hasPrefix:@"true"]) n[0] = 1, count = 1;
  int columns, kind, rows = ApxSCNShape(k->type, &columns, &kind);
  if (!count) return nil;
  if (count == 1 && columns == 1) for (int i = 1; i < 4; i++) n[i] = n[0];
  if (columns == 1 && rows == 1) return @(n[0]);
  if (columns == 1 && rows == 2) return [NSValue valueWithCGPoint:CGPointMake(n[0], n[1])];
  if (columns == 1 && rows == 3) return [NSValue valueWithSCNVector3:SCNVector3Make(n[0], n[1], n[2])];
  if (columns == 1) return [NSValue valueWithSCNVector4:SCNVector4Make(n[0], n[1], n[2], n[3])];
  if (rows != 4) return nil;
  SCNMatrix4 m;
  for (int i = 0; i < 16; i++) ((float *)&m)[i] = count == 1 ? (i % 5 ? 0 : n[0]) : n[i];
  return [NSValue valueWithSCNMatrix4:m];
}
@implementation ApxSCNSnippet
static NSString *withoutComments(NSString *s) {
  NSMutableString *out = [NSMutableString new];
  for (NSUInteger i = 0, n = s.length; i < n;) {
    unichar c = [s characterAtIndex:i], next = i + 1 < n ? [s characterAtIndex:i + 1] : 0;
    if (c == '/' && (next == '/' || next == '*')) {
      NSRange end = [s rangeOfString:next == '/' ? @"\n" : @"*/" options:0 range:NSMakeRange(i + 2, n - i - 2)];
      [out appendString:@" "], i = !end.length ? n : next == '/' ? end.location : NSMaxRange(end);
    } else [out appendFormat:@"%C", c], i++;
  }
  return out;
}
- (BOOL)add:(NSString *)type name:(NSString *)name usual:(NSString *)usual {
  for (ApxSCNArgument *a in _arguments) if ([a->_name isEqual:name]) return YES;
  ApxSCNArgument *a = [ApxSCNArgument new];
  type = [type stringByReplacingOccurrencesOfString:@" " withString:@""];
  a->_name = name, a->_kind = kindOf(type), a->_cube = [type isEqual:@"samplerCube"] || [type hasPrefix:@"texturecube<"];
  if (!a->_kind && !a->_cube && ![type isEqual:@"sampler2D"] && ![type hasPrefix:@"texture2d<"]) return NO;
  if (a->_kind) _size = (_size + a->_kind->align - 1) & ~(size_t)(a->_kind->align - 1), a->_offset = _size, _size += a->_kind->size, a->_usual = usual ? usualValue(a->_kind, usual) : nil;
  [_arguments addObject:a];
  return YES;
}
static NSString *const words =
  @"#include <metal_stdlib>\n#include <SceneKit/scn_metal>\nusing namespace metal;\n"
  "#define vec2 float2\n#define vec3 float3\n#define vec4 float4\n#define ivec2 int2\n#define ivec3 int3\n#define ivec4 int4\n#define bvec2 bool2\n#define bvec3 bool3\n#define bvec4 bool4\n"
  "#define mat2 float2x2\n#define mat3 float3x3\n#define mat4 float4x4\n#define mat4x4 float4x4\n#define lowp\n#define mediump\n#define highp\n#define inversesqrt rsqrt\n"
  // the remainder of GLSL has the sign of the divisor
  "float apx_mod(float x, float y) { return x - y * floor(x / y); }\nfloat2 apx_mod(float2 x, float2 y) { return x - y * floor(x / y); }\nfloat3 apx_mod(float3 x, float3 y) { return x - y * floor(x / y); }\n"
  "float4 apx_mod(float4 x, float4 y) { return x - y * floor(x / y); }\nfloat2 apx_mod(float2 x, float y) { return x - y * floor(x / y); }\nfloat3 apx_mod(float3 x, float y) { return x - y * floor(x / y); }\n"
  "float4 apx_mod(float4 x, float y) { return x - y * floor(x / y); }\n#define mod apx_mod\n"
  "float apx_atan(float x) { return atan(x); }\nfloat2 apx_atan(float2 x) { return atan(x); }\nfloat3 apx_atan(float3 x) { return atan(x); }\nfloat apx_atan(float y, float x) { return atan2(y, x); }\n"
  "float2 apx_atan(float2 y, float2 x) { return atan2(y, x); }\nfloat3 apx_atan(float3 y, float3 x) { return atan2(y, x); }\n#define atan apx_atan\n"
  "#define sampler2D texture2d<float>\n#define samplerCube texturecube<float>\n"
  "#define texture2D(t, uv) (t).sample(apx_sampler, uv)\n#define textureCube(t, d) (t).sample(apx_sampler, d)\n#define texture2DLod(t, uv, l) (t).sample(apx_sampler, uv, level(l))\n"
  "#define u_time scn_frame.time\n#define u_boundingBox scn_node.boundingBox\n#define u_modelTransform scn_node.modelTransform\n#define u_viewTransform scn_frame.viewTransform\n"
  "#define u_projectionTransform scn_frame.projectionTransform\n#define u_normalTransform scn_node.normalTransform\n#define u_modelViewTransform scn_node.modelViewTransform\n"
  "#define u_modelViewProjectionTransform scn_node.modelViewProjectionTransform\n#define u_inverseModelTransform scn_node.inverseModelTransform\n#define u_inverseViewTransform scn_frame.inverseViewTransform\n"
  "#define u_inverseProjectionTransform scn_node.inverseProjectionTransform\n#define u_inverseModelViewTransform scn_node.inverseModelViewTransform\n"
  "#define u_inverseModelViewProjectionTransform scn_node.inverseModelViewProjectionTransform\n#define kSCNTexcoordCount 2\n"
  "struct ApxNode { float4x4 modelTransform, inverseModelTransform, modelViewTransform, inverseModelViewTransform, normalTransform, modelViewProjectionTransform, inverseModelViewProjectionTransform;"
  " float2x3 boundingBox, worldBoundingBox; float4x4 inverseProjectionTransform; };\n"
  "struct SCNShaderGeometry { float3 position; float3 normal; float4 tangent; float2 texcoords[2]; };\n"
  "struct SCNShaderSurface { float3 view, position, normal, tangent, bitangent; float4 ambient; float2 ambientTexcoord; float4 diffuse; float2 diffuseTexcoord; float4 specular; float2 specularTexcoord;"
  " float4 emission; float2 emissionTexcoord; float4 multiply; float2 multiplyTexcoord; float4 transparent; float2 transparentTexcoord; float4 reflective, selfIllumination;"
  " float shininess, fresnel, metalness, roughness, ambientOcclusion; };\n"
  "struct SCNShaderLightingContribution { float3 ambient, diffuse, specular; };\nstruct SCNShaderLight { float4 intensity; float3 direction; };\nstruct SCNShaderOutput { float4 color; };\n";
static BOOL has(NSString *s, NSString *word) { return [pattern([NSString stringWithFormat:@"\\b%@\\b", word]) firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil; }
static NSArray<NSString *> *builtin(void) { return @[@"diffuse", @"ambient", @"specular", @"normal", @"reflective", @"emission", @"transparent", @"multiply"]; }
- (NSString *)read:(NSString *)source {  // what is compiled, or nil with a declaration that is not understood
  _arguments = [NSMutableArray new];
  NSMutableString *s = [withoutComments(source) mutableCopy];
  // uniforms of GLSL, wherever they stand
  NSRegularExpression *uniform = pattern(@"\\buniform\\s+(?:(?:lowp|mediump|highp)\\s+)?(\\w+)\\s+(\\w+)\\s*(?:=\\s*([^;]+))?;");
  for (NSTextCheckingResult *r; (r = [uniform firstMatchInString:s options:0 range:NSMakeRange(0, s.length)]);) {
    if (![self add:[s substringWithRange:[r rangeAtIndex:1]] name:[s substringWithRange:[r rangeAtIndex:2]] usual:[r rangeAtIndex:3].length ? [s substringWithRange:[r rangeAtIndex:3]] : nil]) return nil;
    [s replaceCharactersInRange:r.range withString:@""];
  }
  BOOL body = [pattern(@"(?m)^\\s*#\\s*pragma\\s+body\\b") firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil;
  NSTextCheckingResult *start = [pattern(@"(?m)^\\s*#\\s*pragma\\s+arguments\\b") firstMatchInString:s options:0 range:NSMakeRange(0, s.length)];
  if (start) {
    NSUInteger from = start.range.location, at = NSMaxRange(start.range);
    NSRegularExpression *one = pattern(@"\\G\\s*([A-Za-z_]\\w*(?:\\s*<[^>;]*>)?)\\s+(\\w+)\\s*(?:=\\s*([^;]+))?;");
    for (NSTextCheckingResult *r; (r = [one firstMatchInString:s options:NSMatchingAnchored range:NSMakeRange(at, s.length - at)]);) {
      NSString *type = [s substringWithRange:[r rangeAtIndex:1]];
      BOOL value = [r rangeAtIndex:3].length > 0;
      if (!body && (value || [type isEqual:@"return"])) break;  // the body has begun
      if (![self add:type name:[s substringWithRange:[r rangeAtIndex:2]] usual:value ? [s substringWithRange:[r rangeAtIndex:3]] : nil]) return nil;
      at = NSMaxRange(r.range);
    }
    [s replaceCharactersInRange:NSMakeRange(from, at - from) withString:@"\n"];
  }
  _transparent = [pattern(@"#\\s*pragma\\s+transparent\\b") firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil;
  _opaque = [pattern(@"#\\s*pragma\\s+opaque\\b") firstMatchInString:s options:0 range:NSMakeRange(0, s.length)] != nil;
  NSString *functions = @"", *rest = s;
  if (body) {
    NSRange r = [pattern(@"#\\s*pragma\\s+body\\b") firstMatchInString:s options:0 range:NSMakeRange(0, s.length)].range;
    functions = [s substringToIndex:r.location], rest = [s substringFromIndex:NSMaxRange(r)];
  }
  NSRegularExpression *pragma = pattern(@"(?m)^\\s*#\\s*pragma.*$");
  functions = [pragma stringByReplacingMatchesInString:functions options:0 range:NSMakeRange(0, functions.length) withTemplate:@""];
  rest = [pragma stringByReplacingMatchesInString:rest options:0 range:NSMakeRange(0, rest.length) withTemplate:@""];
  for (NSString *name in builtin()) {
    NSString *u = [NSString stringWithFormat:@"u_%@Texture", name];
    if (has(s, u)) [self add:@"sampler2D" name:u usual:nil];
  }
  _discards = _stage && (has(rest, @"discard_fragment") || has(rest, @"discard"));
  NSMutableString *out = [words mutableCopy];
  for (NSString *name in @[@"dfdx", @"dfdy", @"fwidth", @"dFdx", @"dFdy"]) _quads |= _stage && has(s, name);
  // a point of a geometry has no neighbors on the screen; in GLSL y goes up there
  [out appendString:_stage ? @"#define dFdx(x) dfdx(x)\n#define dFdy(x) (-dfdy(x))\n" : @"#define dfdx(x) ((x) * 0.0)\n#define dfdy(x) ((x) * 0.0)\n#define dFdx(x) ((x) * 0.0)\n#define dFdy(x) ((x) * 0.0)\n#define fwidth(x) ((x) * 0.0)\n"];
  [out appendString:@"#define discard_fragment() apx_gone = true\n#define discard apx_gone = true\n"];
  [out appendString:@"struct ApxArguments { float4 apx_first;"];
  NSMutableString *locals = [NSMutableString new], *formal = [NSMutableString new], *actual = [NSMutableString new], *outside = [NSMutableString new];
  int texture = 0;
  for (ApxSCNArgument *a in _arguments) {
    if (a->_kind) [out appendFormat:@" %@ %@;", a->_kind->metal, a->_name], [locals appendFormat:@"%@ %@ = apx_a.%@; ", a->_kind->metal, a->_name, a->_name], a->_offset += 16;
    else {
      NSString *type = a->_cube ? @"texturecube<float>" : @"texture2d<float>";
      [formal appendFormat:@", %@ %@", type, a->_name], [actual appendFormat:@", %@", a->_name], [outside appendFormat:@", %@ %@ [[texture(%d)]]", type, a->_name, texture++];
    }
  }
  _size += 16;
  [out appendString:@" };\n"], [out appendString:functions];
  static NSString *const states[] = {@"thread SCNShaderGeometry &_geometry", @"thread SCNShaderSurface &_surface", @"thread SCNShaderSurface &_surface, thread SCNShaderLightingContribution &_lightingContribution, thread SCNShaderLight &_light",
                                     @"thread SCNShaderSurface &_surface, thread SCNShaderLightingContribution &_lightingContribution, thread SCNShaderOutput &_output"};
  int which = _stage == 0 ? 0 : _stage == APX_STAGE_SURFACE ? 1 : _stage == APX_STAGE_LIGHTING ? 2 : 3;
  [out appendFormat:@"\nvoid apx_body(%@, thread bool &apx_gone, constant SCNSceneBuffer &scn_frame, constant ApxNode &scn_node, constant ApxArguments &apx_a, sampler apx_sampler%@) { %@\n%@\n}\n", states[which], formal, locals, rest];
  [out appendFormat:@"kernel void apx_run(%@, constant SCNSceneBuffer &scn_frame [[buffer(1)]], constant ApxNode &scn_node [[buffer(2)]], constant ApxArguments &apx_a [[buffer(3)]], device uint *apx_out [[buffer(4)]], "
   "device SCNShaderLightingContribution *apx_c [[buffer(5)]], constant SCNShaderLight *apx_l [[buffer(6)]], device float4 *apx_o [[buffer(7)]], constant uint &apx_n [[buffer(8)]], sampler apx_sampler [[sampler(0)]]%@, "
   "uint apx_i [[thread_position_in_grid]]) { bool apx_gone = false; ", which ? @"device SCNShaderSurface *apx_s [[buffer(0)]]" : @"device SCNShaderGeometry *apx_g [[buffer(0)]]", outside];
  NSString *more = [NSString stringWithFormat:@"apx_gone, scn_frame, scn_node, apx_a, apx_sampler%@", actual];
  if (which == 0) [out appendFormat:@"SCNShaderGeometry g = apx_g[apx_i]; apx_body(g, %@); apx_g[apx_i] = g; }\n", more];
  else if (which == 1) [out appendFormat:@"SCNShaderSurface s = apx_s[apx_i]; apx_body(s, %@); apx_s[apx_i] = s; if (apx_gone) apx_out[apx_i] = 1; }\n", more];
  else if (which == 2) [out appendFormat:@"SCNShaderSurface s = apx_s[apx_i]; SCNShaderLightingContribution c = apx_c[apx_i]; for (uint k = 0; k < apx_n; k++) { SCNShaderLight l = apx_l[apx_i * apx_n + k]; apx_body(s, c, l, %@); }"
                        " apx_c[apx_i] = c; if (apx_gone) apx_out[apx_i] = 1; }\n", more];
  else [out appendFormat:@"SCNShaderSurface s = apx_s[apx_i]; SCNShaderLightingContribution c = apx_c[apx_i]; SCNShaderOutput o; o.color = apx_o[apx_i]; apx_body(s, c, o, %@); apx_o[apx_i] = o.color; if (apx_gone) apx_out[apx_i] = 1; }\n", more];
  return out;
}
+ (ApxSCNSnippet *)of:(NSString *)source stage:(int)stage {  // the same text is compiled once; nil: it cannot be
  static NSMutableDictionary *made;
  if (![source isKindOfClass:NSString.class] || !source.length || source.length > 1 << 20) return nil;
  NSString *key = [NSString stringWithFormat:@"%d%@", stage, source];
  @synchronized(self) {
    ApxSCNSnippet *s = made[key];
    if (s) return s->_arguments ? s : nil;
    s = [self new], s->_stage = stage;
    NSString *text = [s read:source], *why = @"a declaration of an argument has a type that is not known";
    if (text && ApxSceneDevice() && runner()) {
      NSError *e = nil;
      id<MTLFunction> f = [[ApxSceneDevice() newLibraryWithSource:text options:nil error:&e] newFunctionWithName:@"apx_run"];
      if (f) s->_state = [ApxSceneDevice() newComputePipelineStateWithFunction:f error:&e];
      why = e.localizedDescription;
    } else if (text) why = @"there is no Metal device";
    if (!s->_state) NSLog(@"SceneKit: a shader modifier is not run: %@", why), apx_gap("SceneKit: a shader modifier could not be compiled; the log says why"), s->_arguments = nil;
    if (!made || made.count > 256) made = [NSMutableDictionary new];
    made[key] = s;
    return s->_arguments ? s : nil;
  }
}
@end
static int stageOf(NSString *entry) {
  return [entry isEqual:SCNShaderModifierEntryPointGeometry] ? 0 : [entry isEqual:SCNShaderModifierEntryPointSurface] ? APX_STAGE_SURFACE : [entry isEqual:SCNShaderModifierEntryPointLightingModel] ? APX_STAGE_LIGHTING :
         [entry isEqual:SCNShaderModifierEntryPointFragment] ? APX_STAGE_FRAGMENT : -1;
}
id ApxSCNUsual(NSDictionary *modifiers, NSString *key) {  // the value that the text of a modifier gives an argument
  for (NSString *entry in modifiers) {
    int stage = stageOf(entry);
    ApxSCNSnippet *s = stage < 0 ? nil : [ApxSCNSnippet of:modifiers[entry] stage:stage];
    if (!s) continue;  // it does not compile
    for (ApxSCNArgument *a in s->_arguments) if ([a->_name isEqual:key]) return a->_usual;
  }
  return nil;
}

typedef struct { __unsafe_unretained ApxSCNSnippet *snippet; uint8_t *bytes; uint64_t textures[16], sampler; int count; } Run;
@implementation ApxSCNModified {
  Run _runs[8];
  int _count;
  NSMutableArray *_keep;
  double _time;
  float _random;
  ApxBox _box;
}
+ (ApxSCNModified *)geometry:(SCNGeometry *)g material:(SCNMaterial *)m time:(double)time random:(float)random box:(ApxBox)box {
  if (!g.shaderModifiers.count && !m.shaderModifiers.count) return nil;
  ApxSCNModified *all = [self new];
  all->_keep = [NSMutableArray new], all->_time = time, all->_random = random, all->_box = box;
  static const int order[] = {0, APX_STAGE_SURFACE, APX_STAGE_LIGHTING, APX_STAGE_FRAGMENT};
  for (int k = 0; k < 4; k++)
    for (int from = 0; from < 2; from++) {  // UNDOCUMENTED: those of the geometry come first
      id<SCNShadable> owner = from ? (id)m : g;
      for (NSString *entry in owner.shaderModifiers) {
        if (stageOf(entry) != order[k]) continue;
        ApxSCNSnippet *s = [ApxSCNSnippet of:owner.shaderModifiers[entry] stage:order[k]];
        if (!s || all->_count >= 8) continue;
        Run *r = all->_runs + all->_count++;
        NSMutableData *bytes = [NSMutableData dataWithLength:s->_size + 16];
        [all->_keep addObject:s], [all->_keep addObject:bytes];
        r->snippet = s, r->bytes = (uint8_t *)bytes.mutableBytes;
        all->stages |= order[k], all->bends |= !order[k], all->quads |= s->_quads;
        all->transparent |= s->_transparent || s->_discards, all->opaque |= s->_opaque && !s->_discards;
        SCNMaterialProperty *settings = nil;
        for (ApxSCNArgument *a in s->_arguments) {
          if (a->_kind) {
            id v = ApxSCNValue(owner, a->_name) ?: a->_usual;
            if (v && !ApxSCNPut(v, a->_kind->type, r->bytes + a->_offset, a->_kind->size)) NSLog(@"SceneKit: the value of %@ does not fit its type in the shader modifier", a->_name);
            continue;
          }
          id v = ApxSCNValue(owner, a->_name);
          if (!v && [a->_name hasPrefix:@"u_"] && [a->_name hasSuffix:@"Texture"]) v = [m valueForKey:[a->_name substringWithRange:NSMakeRange(2, a->_name.length - 9)]];
          if (r->count >= 16) continue;
          if (!settings && [v isKindOfClass:SCNMaterialProperty.class]) settings = v;
          ApxSCNPicture *numbers = [a->_name isEqual:@"u_normalTexture"] ? [ApxSCNPicture of:[v contents]] : nil;
          id<MTLTexture> t = numbers ? textureOf(numbers, YES, ApxSceneDevice()) : ApxSCNTexture(v, a->_cube ? MTLTextureTypeCube : MTLTextureType2D, ApxSceneDevice());
          if (t) [all->_keep addObject:t];
          r->textures[r->count++] = t.gpuResourceID._impl;
        }
        id<MTLSamplerState> sampler = ApxSCNSampler(settings, ApxSceneDevice());  // UNDOCUMENTED: texture2D() samples as the first property that is bound
        if (sampler) [all->_keep addObject:sampler], r->sampler = sampler.gpuResourceID._impl;
      }
    }
  return all->_count ? all : nil;
}
- (void)run:(int)stage first:(void *)first bytes:(size_t)size batch:(ApxBatch *)b frame:(const ApxFrame *)frame model:(M4)model count:(uint32_t)count {
  ApxShaderFrame f;
  ApxShaderNode n;
  ApxSCNFillFrame(&f, frame, _time, _random), ApxSCNFillNode(&n, &f, model, _box);
  uint32_t none = 0;
  for (int i = 0; i < _count; i++) {
    Run *r = _runs + i;
    if (r->snippet->_stage != stage) continue;
    ApxMetalMemory m[9] = {{first, size}, {&f, sizeof f}, {&n, sizeof n}, {r->bytes, r->snippet->_size + 16}};
    if (b) m[4] = (ApxMetalMemory){b->gone, count * 4ul}, m[5] = (ApxMetalMemory){b->light, count * sizeof *b->light}, m[6] = (ApxMetalMemory){(void *)b->lights, b->lights ? (size_t)count * b->light_count * sizeof *b->lights : 0},
           m[7] = (ApxMetalMemory){b->color, count * sizeof *b->color}, m[8] = (ApxMetalMemory){&b->light_count, 4};
    else m[8] = (ApxMetalMemory){&none, 4};
    const char *why = runner()(r->snippet->_state, m, 9, r->textures, r->count, &r->sampler, 1, count);
    if (why) apx_gap([NSString stringWithFormat:@"SceneKit: a shader modifier failed: %s", why].UTF8String);
  }
}
void ApxSCNModify(void *context, int stage, ApxBatch *b) {
  [(__bridge ApxSCNModified *)context run:stage first:b->surface bytes:b->count * sizeof *b->surface batch:b frame:b->frame model:b->item->model count:b->count];
}
typedef struct { V3 position, normal; V4 tangent; V2 uv[2]; } Point;
- (ApxSCNMesh *)bend:(ApxSCNMesh *)mesh frame:(const ApxFrame *)frame model:(M4)model {
  const ApxMesh *m = &mesh->m;
  Point *p = NULL;
  V4 *tangent = NULL;
  ApxSCNMesh *to = ApxSCNLike(mesh);
  if (!to || !m->count || posix_memalign((void **)&p, 16, m->count * sizeof *p)) return mesh;
  tangents(m, &tangent);
  for (uint32_t i = 0; i < m->count; i++)
    p[i] = (Point){m->position[i], m->normal ? m->normal[i] : (V3){0, 0, 1}, tangent ? tangent[i] : (V4){1, 0, 0, 1}, {m->uv[0] ? m->uv[0][i] : (V2){0, 0}, m->uv[1] ? m->uv[1][i] : m->uv[0] ? m->uv[0][i] : (V2){0, 0}}};
  [self run:0 first:p bytes:m->count * sizeof *p batch:NULL frame:frame model:model count:m->count];
  for (uint32_t i = 0; i < m->count; i++) {
    to->m.position[i] = p[i].position;
    if (to->m.normal) to->m.normal[i] = p[i].normal;
    for (int k = 0; k < 2; k++) if (to->m.uv[k]) to->m.uv[k][i] = p[i].uv[k];
  }
  free(p), free(tangent);
  [to measure];
  return to;
}
@end
