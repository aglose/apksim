// Files: Wavefront's .obj and .mtl, .stl and .ply (each as text and as bytes), read and written. A file may say anything; what it says is checked.
#import "ModelIO_Private.h"

typedef struct { const char *p, *end; } Text;
static BOOL blank(char c) { return c == ' ' || c == '\t' || c == '\r' || c == '\f' || c == '\v'; }
static int joins(const Text *t) {  // how long the end of the line here is, if the line goes on after it: a backslash and nothing more
  size_t n = t->end - t->p;
  return n > 1 && t->p[0] == '\\' && t->p[1] == '\n' ? 2 : n > 2 && t->p[0] == '\\' && t->p[1] == '\r' && t->p[2] == '\n' ? 3 : 0;
}
static void gap(Text *t) {  // up to the next word of the line
  for (int n; t->p < t->end; t->p += n) if (!(n = blank(*t->p) ? 1 : joins(t))) break;
}
static BOOL more(Text *t) { gap(t); return t->p < t->end && *t->p != '\n'; }
static void line(Text *t) { while (more(t)) t->p++; if (t->p < t->end) t->p++; }
static void next_line(Text *t) { const char *was = t->p; line(t); if (t->p == was && t->p < t->end) t->p++; }
static Text word(Text *t) { gap(t); Text w = {t->p, t->p}; while (t->p < t->end && !blank(*t->p) && *t->p != '\n' && !joins(t)) t->p++; w.end = t->p; return w; }
static Text any_word(Text *t) { while (t->p < t->end && (blank(*t->p) || *t->p == '\n')) t->p++; return word(t); }  // on any line
static BOOL is(Text w, const char *s) { size_t n = strlen(s); return (size_t)(w.end - w.p) == n && !strncasecmp(w.p, s, n); }
static NSString *text(Text w) {
  NSData *d = [NSData dataWithBytes:w.p length:MIN((size_t)(w.end - w.p), (size_t)4096)];
  return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: [[NSString alloc] initWithData:d encoding:NSISOLatin1StringEncoding] ?: @"";
}
static NSString *rest(Text *t) { gap(t); Text w = {t->p, t->p}; while (t->p < t->end && *t->p != '\n') t->p++; w.end = t->p; while (w.end > w.p && blank(w.end[-1])) w.end--; return text(w); }
static BOOL real(Text w, double *v) {
  char b[64], *e;
  size_t n = w.end - w.p;
  if (!n || n >= sizeof b) return NO;
  memcpy(b, w.p, n), b[n] = 0;
  *v = strtod(b, &e);
  if (e == b) return NO;
  if (!isfinite(*v) || fabs(*v) > FLT_MAX) *v = 0;
  return YES;
}
static int reals(Text *t, float *v, int most) { int n = 0; double d; while (n < most && more(t)) { if (!real(word(t), &d)) break; v[n++] = d; } return n; }

// ---- What faces become ----
// UNDOCUMENTED: faces with 3 or 4 sides each are triangles or quads; others, or both together, have a topology.
static MDLSubmesh *submesh(NSString *name, NSData *index, NSData *counts, NSUInteger points, BOOL whole, MDLMaterial *material, id<MDLMeshBufferAllocator> allocator) {
  const uint32_t *c = counts.bytes;
  NSUInteger n = counts.length / 4;
  if (!n) return nil;
  uint32_t least = UINT32_MAX, most = 0;
  for (NSUInteger i = 0; i < n; i++) least = MIN(least, c[i]), most = MAX(most, c[i]);
  MDLGeometryType type = least == 1 && most == 1 ? MDLGeometryTypePoints : least == 2 && most == 2 ? MDLGeometryTypeLines : !whole || (least == 3 && most == 3) ? MDLGeometryTypeTriangles : least == 4 && most == 4 ? MDLGeometryTypeQuads : MDLGeometryTypeVariableTopology;
  return ApxMDLSubmesh(name, index, points, type, material, counts, allocator) ?: ApxMDLSubmesh(name, index, points, MDLGeometryTypeTriangles, material, counts, allocator);
}
static MDLMesh *mesh_of(ApxMDLMaker *m, NSString *name, id<MDLMeshBufferAllocator> allocator) {
  MDLMesh *mesh = [[MDLMesh alloc] initWithBufferAllocator:allocator];
  m->_counts.length = 0;
  [m into:mesh type:MDLGeometryTypeTriangles name:@"" material:nil];
  mesh.name = name ?: @"";
  return mesh;
}

// ---- .mtl ----
// Documented: which attribute has which meaning, and that Ka is the emission. The short names of the common extension for physical materials follow them.
static const struct { const char *name; MDLMaterialSemantic is; BOOL physical; } Attributes[] = {
  {"Kd", MDLMaterialSemanticBaseColor}, {"Ks", MDLMaterialSemanticSpecular}, {"Ns", MDLMaterialSemanticSpecularExponent}, {"Ka", MDLMaterialSemanticEmission}, {"Ke", MDLMaterialSemanticEmission}, {"d", MDLMaterialSemanticOpacity},
  {"Tr", MDLMaterialSemanticOpacity}, {"Ni", MDLMaterialSemanticMaterialIndexOfRefraction}, {"bump", MDLMaterialSemanticBump}, {"ao", MDLMaterialSemanticAmbientOcclusion}, {"disp", MDLMaterialSemanticDisplacement},
  {"displacement", MDLMaterialSemanticDisplacement}, {"objectDisplacementScale", MDLMaterialSemanticDisplacementScale}, {"objectSpaceNormal", MDLMaterialSemanticObjectSpaceNormal},
  {"objectTangentSpaceNormal", MDLMaterialSemanticTangentSpaceNormal}, {"norm", MDLMaterialSemanticTangentSpaceNormal}, {"subsurface", MDLMaterialSemanticSubsurface, YES}, {"metallic", MDLMaterialSemanticMetallic, YES},
  {"Pm", MDLMaterialSemanticMetallic, YES}, {"specularTint", MDLMaterialSemanticSpecularTint, YES}, {"roughness", MDLMaterialSemanticRoughness, YES}, {"Pr", MDLMaterialSemanticRoughness, YES}, {"sheen", MDLMaterialSemanticSheen, YES},
  {"Ps", MDLMaterialSemanticSheen, YES}, {"sheenTint", MDLMaterialSemanticSheenTint, YES}, {"clearCoat", MDLMaterialSemanticClearcoat, YES}, {"Pc", MDLMaterialSemanticClearcoat, YES}, {"clearCoatGloss", MDLMaterialSemanticClearcoatGloss, YES},
  {"anisotropic", MDLMaterialSemanticAnisotropic, YES}, {"anisotropicRotation", MDLMaterialSemanticAnisotropicRotation, YES},
};
static NSString *picture(Text *t) {  // the options before the name are left out
  static const struct { const char *name; int least, most; } options[] = {{"-s", 1, 3}, {"-o", 1, 3}, {"-t", 1, 3}, {"-mm", 2, 2}, {"-bm", 1, 1}, {"-blendu", 1, 1}, {"-blendv", 1, 1}, {"-clamp", 1, 1}, {"-cc", 1, 1}, {"-boost", 1, 1}, {"-texres", 1, 1}, {"-imfchan", 1, 1}, {"-type", 1, 1}};
  while (more(t) && *t->p == '-') {
    Text was = *t, w = word(t);
    int k = 0;
    for (; k < 13; k++) if (is(w, options[k].name)) break;
    if (k == 13) { *t = was; break; }
    double d;
    for (int i = 0; i < options[k].most && more(t); i++) { Text here = *t; if (!real(word(t), &d) && i >= options[k].least) { *t = here; break; } }
  }
  return rest(t);
}
static NSDictionary<NSString *, MDLMaterial *> *materials(NSData *data, NSString *folder) {
  NSMutableDictionary<NSString *, MDLMaterial *> *all = [NSMutableDictionary new];
  NSMutableArray<MDLMaterialProperty *> *found = [NSMutableArray new];
  __block NSString *name = nil;
  __block BOOL physical = NO;
  void (^done)(void) = ^{
    if (!name) return;
    MDLMaterial *m = [[MDLMaterial alloc] initWithName:name scatteringFunction:physical ? [MDLPhysicallyPlausibleScatteringFunction new] : [MDLScatteringFunction new]];
    for (MDLMaterialProperty *p in found) [m setProperty:p];
    all[name] = m;
    [found removeAllObjects], physical = NO;
  };
  Text t = {data.bytes, (const char *)data.bytes + data.length};
  for (; t.p < t.end; next_line(&t)) {
    Text w = word(&t);
    if (is(w, "newmtl")) { done(), name = rest(&t); continue; }
    if (!name || w.p == w.end || *w.p == '#') continue;
    BOOL map = w.end - w.p > 4 && !strncasecmp(w.p, "map_", 4);
    Text key = {map ? w.p + 4 : w.p, w.end};
    size_t k = 0, n = sizeof Attributes / sizeof *Attributes;
    while (k < n && !is(key, Attributes[k].name)) k++;
    if (k == n) continue;
    MDLMaterialSemantic s = Attributes[k].is;
    if (s == MDLMaterialSemanticBump || is(key, "norm") || is(key, "disp")) map = YES;  // these are always pictures
    MDLMaterialProperty *p = [[MDLMaterialProperty alloc] initWithName:text(w) semantic:s];
    if (map) {
      NSString *file = picture(&t);
      if (!file.length) continue;
      p.stringValue = file;
      NSURL *url = [[[MDLPathAssetResolver alloc] initWithPath:folder] canResolveAssetNamed:file] ? [[[MDLPathAssetResolver alloc] initWithPath:folder] resolveAssetNamed:file] : nil;
      if (url) p.URLValue = url;
    } else {
      float v[3];
      if (is(key, "d")) { Text was = t; if (!is(word(&t), "-halo")) t = was; }
      int c = reals(&t, v, 3);
      if (!c) continue;
      if (is(key, "Tr")) v[0] = 1 - v[0];
      if (c >= 3) p.float3Value = (V3){v[0], v[1], v[2]}; else if (key.p[0] == 'K' || key.p[0] == 'k') p.float3Value = (V3){v[0], v[0], v[0]}; else p.floatValue = v[0];
    }
    physical |= Attributes[k].physical;
    // A picture is worth more than a number, and Ke more than Ka.
    BOOL worse = NO;
    for (NSUInteger i = found.count; i-- > 0;) {
      if (found[i].semantic != s) continue;
      BOOL drawn = found[i].type == MDLMaterialPropertyTypeURL || found[i].type == MDLMaterialPropertyTypeString, ambient = [found[i].name.lowercaseString hasSuffix:@"ka"], now = is(key, "Ka");
      if (now != ambient ? now : drawn && !map) worse = YES; else [found removeObjectAtIndex:i];
    }
    if (!worse) [found addObject:p];
  }
  done();
  return all;
}

// ---- .obj ----
typedef struct { __unsafe_unretained NSMutableData *index, *counts; } Faces;
@interface ApxObjPart : NSObject {
 @public
  NSString *_name, *_material;
  NSMutableData *_index, *_counts;
}
@end
@implementation ApxObjPart
- (instancetype)init { if ((self = [super init])) _index = [NSMutableData new], _counts = [NSMutableData new]; return self; }
@end
@implementation MDLAsset (ApxFiles)
// UNDOCUMENTED: each object (o) is a mesh, or each group (g) in a file without objects; the materials in it make its submeshes.
- (BOOL)_apxObj:(NSData *)data whole:(BOOL)whole error:(NSString **)why {
  NSMutableData *vs = [NSMutableData new], *ts = [NSMutableData new], *ns = [NSMutableData new], *cs = [NSMutableData new];  // V4 each
  NSMutableDictionary<NSString *, MDLMaterial *> *known = [NSMutableDictionary new];
  NSString *folder = self.URL.path.stringByDeletingLastPathComponent;
  BOOL objects = NO, colored = NO;
  for (Text t = {data.bytes, (const char *)data.bytes + data.length}; t.p < t.end && !objects; next_line(&t)) objects = is(word(&t), "o");
  __block ApxMDLMaker *m = [ApxMDLMaker new];
  __block ApxPairs two = {0}, three = {0};  // of a place and texture coordinates; of that and a normal
  __block uint32_t pairs = 0;
  __block BOOL uvs = NO, normals = NO, ok = YES;
  __block NSString *name = nil;
  NSMutableArray<ApxObjPart *> *parts = [NSMutableArray new];
  __block ApxObjPart *part = nil, *lines = nil, *dots = nil;
  __block NSString *material = nil;
  void (^done)(void) = ^{
    BOOL some = NO;
    for (ApxObjPart *p in parts) some |= p->_counts.length > 0;
    if (some) {
      if (!uvs) m->_uv.length = 0;
      if (!normals) m->_normal.length = 0;
      if (!colored) m->_color.length = 0;
      NSUInteger points = m->_position.length / 16;
      MDLMesh *mesh = mesh_of(m, name, self.bufferAllocator);
      for (ApxObjPart *p in parts) {
        MDLMaterial *k = p->_material ? known[p->_material] : nil;
        if (p->_material && !k) k = known[p->_material] = [[MDLMaterial alloc] initWithName:p->_material scatteringFunction:[MDLScatteringFunction new]];
        MDLSubmesh *s = submesh(p->_material ?: name ?: @"", p->_index, p->_counts, points, whole, k, self.bufferAllocator);
        if (s) [mesh.submeshes addObject:s];
      }
      [self addObject:mesh];
    }
    free(two.key), free(two.value), free(three.key), free(three.value);
    two = three = (ApxPairs){0}, pairs = 0, uvs = normals = NO, m = [ApxMDLMaker new], part = lines = dots = nil;
    [parts removeAllObjects];
  };
  NSMutableData *corner = [NSMutableData new];
  for (Text t = {data.bytes, (const char *)data.bytes + data.length}; t.p < t.end && ok; next_line(&t)) {
    Text w = word(&t);
    size_t n = w.end - w.p;
    if (!n || *w.p == '#') continue;
    float v[8];
    if (n == 1 && *w.p == 'v') {
      int c = reals(&t, v, 7);
      if (c < 3) memset(v + c, 0, (3 - c) * 4);
      V4 p = {v[0], v[1], v[2], 1}, color = {1, 1, 1, 1};
      if (c >= 6) color = (V4){v[c - 3], v[c - 2], v[c - 1], 1}, colored = YES;
      [vs appendBytes:&p length:16], [cs appendBytes:&color length:16];
    } else if (is(w, "vt")) {
      int c = reals(&t, v, 3);
      V4 p = {c > 0 ? v[0] : 0, c > 1 ? v[1] : 0, 0, 1};
      [ts appendBytes:&p length:16];
    } else if (is(w, "vn")) {
      int c = reals(&t, v, 3);
      V4 p = {c > 0 ? v[0] : 0, c > 1 ? v[1] : 0, c > 2 ? v[2] : 0, 0};
      [ns appendBytes:&p length:16];
    } else if (n == 1 && (*w.p == 'f' || *w.p == 'l' || *w.p == 'p')) {
      corner.length = 0;
      NSInteger all[3] = {(NSInteger)vs.length / 16, (NSInteger)ts.length / 16, (NSInteger)ns.length / 16};
      while (more(&t) && ok) {
        Text c = word(&t);
        NSInteger i[3] = {0, 0, 0};
        for (int k = 0; k < 3 && c.p < c.end; k++) {
          BOOL minus = c.p < c.end && *c.p == '-';
          if (minus) c.p++;
          while (c.p < c.end && *c.p >= '0' && *c.p <= '9') { if (i[k] < (NSInteger)1 << 40) i[k] = i[k] * 10 + *c.p - '0'; c.p++; }
          if (minus) i[k] = all[k] + 1 - i[k];
          if (i[k] < 1 || i[k] > all[k]) i[k] = 0;
          if (c.p < c.end && *c.p == '/') c.p++; else break;
        }
        if (!i[0]) continue;  // a point that is not there
        uint32_t *a = ApxPairsAt(&two, (uint64_t)i[0] << 32 | (uint64_t)i[1]), *b = NULL;
        if (a && *a == UINT32_MAX) *a = pairs++;
        if (a) b = ApxPairsAt(&three, (uint64_t)*a << 32 | (uint64_t)i[2]);
        if (!b) { ok = NO; break; }
        if (*b == UINT32_MAX) {
          V4 none = {0, 0, 0, 0}, uv = i[1] ? ((const V4 *)ts.bytes)[i[1] - 1] : none;
          uvs |= i[1] > 0, normals |= i[2] > 0;
          *b = [m point:((const V4 *)vs.bytes)[i[0] - 1].xyz normal:(i[2] ? ((const V4 *)ns.bytes)[i[2] - 1] : none).xyz uv:uv.xy];
          [m->_color appendBytes:(const V4 *)cs.bytes + i[0] - 1 length:16];
        }
        [corner appendBytes:b length:4];
      }
      const uint32_t *c = corner.bytes;
      uint32_t count = (uint32_t)(corner.length / 4);
      if (*w.p == 'f' && count >= 3) {
        if (!part || part->_material != material) {
          part = nil;
          for (ApxObjPart *o in parts) if (o != lines && o != dots && (o->_material == material || [o->_material isEqual:material])) part = o;
          if (!part) part = [ApxObjPart new], part->_material = material, [parts addObject:part];
        }
        [part->_index appendData:corner], [part->_counts appendBytes:&count length:4];
      } else if (*w.p != 'f') {
        ApxObjPart *o = *w.p == 'l' ? lines : dots;
        if (!o) { o = [ApxObjPart new], o->_material = material, [parts addObject:o]; if (*w.p == 'l') lines = o; else dots = o; }
        uint32_t size = *w.p == 'l' ? 2 : 1;
        for (uint32_t k = 0; k + size <= count; k++) [o->_index appendBytes:c + k length:size * 4], [o->_counts appendBytes:&size length:4];
      }
    } else if (objects ? is(w, "o") : is(w, "g")) done(), name = rest(&t);
    else if (is(w, "usemtl")) material = rest(&t);
    else if (is(w, "mtllib")) {
      NSString *file = rest(&t);
      MDLPathAssetResolver *r = [[MDLPathAssetResolver alloc] initWithPath:folder];
      NSData *d = [r canResolveAssetNamed:file] ? [NSData dataWithContentsOfURL:[r resolveAssetNamed:file]] : nil;
      if (d) [known addEntriesFromDictionary:materials(d, folder)]; else NSLog(@"MDLAsset: the materials in %@ are not there", file);
    }
  }
  done();
  if (!ok) *why = @"The file is too large.";
  else if (!self.count) *why = @"There is no face in the file.";
  return ok && self.count;
}

// ---- .stl ----
static void facet(ApxMDLMaker *m, const V3 p[3], V3 n) {
  V3 made = apx_unit(simd_cross(p[1] - p[0], p[2] - p[0]), (V3){0, 0, 1});
  n = apx_unit(n, made);  // many files have zeros there
  uint32_t i[3];
  for (int k = 0; k < 3; k++) i[k] = [m point:p[k] normal:n uv:(V2){0, 0}];
  [m face:i count:3];
}
- (void)_apxFacets:(ApxMDLMaker *)m name:(NSString *)name {
  if (!m->_counts.length) return;
  NSData *index = [m->_index copy], *counts = [m->_counts copy];
  NSUInteger points = m->_position.length / 16;
  m->_uv.length = 0;
  MDLMesh *mesh = mesh_of(m, name, self.bufferAllocator);
  MDLSubmesh *s = submesh(name, index, counts, points, NO, nil, self.bufferAllocator);
  if (s) [mesh.submeshes addObject:s];
  [self addObject:mesh];
}
- (BOOL)_apxStl:(NSData *)data error:(NSString **)why {
  const uint8_t *b = data.bytes;
  uint32_t n = 0;
  if (data.length >= 84) memcpy(&n, b + 80, 4);
  Text t = {data.bytes, (const char *)data.bytes + data.length};
  Text first = any_word(&t);
  BOOL exact = data.length >= 84 && data.length == 84 + (uint64_t)n * 50;
  ApxMDLMaker *m = [ApxMDLMaker new];
  if (exact || !is(first, "solid")) {
    if (data.length < 84) { *why = @"The file is too short."; return NO; }
    n = (uint32_t)MIN((uint64_t)n, (data.length - 84) / 50);
    if (n > 40000000) { *why = @"The file is too large."; return NO; }
    for (uint32_t i = 0; i < n; i++) {
      float v[12];
      memcpy(v, b + 84 + (size_t)i * 50, 48);
      for (int k = 0; k < 12; k++) if (!isfinite(v[k])) v[k] = 0;
      facet(m, (V3[]){{v[3], v[4], v[5]}, {v[6], v[7], v[8]}, {v[9], v[10], v[11]}}, (V3){v[0], v[1], v[2]});
    }
    [self _apxFacets:m name:self.URL.lastPathComponent.stringByDeletingPathExtension];
  } else {
    NSString *name = rest(&t);
    V3 p[3], normal = {0, 0, 0};
    int have = 0;
    while (t.p < t.end) {
      Text w = any_word(&t);
      float v[3] = {0, 0, 0};
      if (is(w, "normal")) reals(&t, v, 3), normal = (V3){v[0], v[1], v[2]}, have = 0;
      else if (is(w, "vertex")) {
        reals(&t, v, 3);
        if (have == 3) p[1] = p[2], have = 2;  // more than three make a fan
        p[have++] = (V3){v[0], v[1], v[2]};
        if (have == 3) facet(m, p, normal);
      } else if (is(w, "endfacet")) have = 0, normal = (V3){0, 0, 0};
      else if (is(w, "endsolid")) (void)rest(&t);
      else if (is(w, "solid")) [self _apxFacets:m name:name], m = [ApxMDLMaker new], name = rest(&t);
    }
    [self _apxFacets:m name:name];
  }
  if (!self.count) *why = @"There is no face in the file.";
  return self.count > 0;
}

// ---- .ply ----
enum { S8, U8, S16, U16, S32, U32, F32, F64, NoType };
typedef struct { const uint8_t *p, *end; int order; BOOL failed; } Bytes;  // 0 text, 1 the low byte first, 2 the high byte first
static int type_named(Text w) {
  static const char *names[] = {"char", "uchar", "short", "ushort", "int", "uint", "float", "double", "int8", "uint8", "int16", "uint16", "int32", "uint32", "float32", "float64"};
  for (int i = 0; i < 16; i++) if (is(w, names[i])) return i % 8;
  return NoType;
}
static double value(Bytes *b, int type) {
  if (!b->order) {
    Text t = {(const char *)b->p, (const char *)b->end}, w = any_word(&t);
    double d = 0;
    if (w.p == w.end) b->failed = YES; else real(w, &d);
    b->p = (const uint8_t *)t.p;
    return d;
  }
  static const uint8_t sizes[] = {1, 1, 2, 2, 4, 4, 4, 8};
  int n = sizes[type];
  if (b->end - b->p < n) { b->failed = YES; return 0; }
  uint8_t r[8];
  for (int i = 0; i < n; i++) r[i] = b->p[b->order == 1 ? i : n - 1 - i];
  b->p += n;
#define AS(T) ({ T v; memcpy(&v, r, sizeof v); (double)v; })
  double d = type == S8 ? AS(int8_t) : type == U8 ? AS(uint8_t) : type == S16 ? AS(int16_t) : type == U16 ? AS(uint16_t) : type == S32 ? AS(int32_t) : type == U32 ? AS(uint32_t) : type == F32 ? AS(float) : AS(double);
#undef AS
  return isfinite(d) && fabs(d) <= FLT_MAX ? d : 0;
}
- (BOOL)_apxPly:(NSData *)data whole:(BOOL)whole error:(NSString **)why {
  typedef struct { int type, count, what; } Property;  // count: the type of a list's length
  typedef struct { int kind, properties; uint64_t count; Property all[64]; } Element;  // 1 points, 2 faces, 3 strips, 4 edges
  static const char *names[] = {"x", "y", "z", "nx", "ny", "nz", "u", "v", "red", "green", "blue", "alpha", "s", "t", "texture_u", "texture_v", "r", "g", "b", "a", "diffuse_red", "diffuse_green", "diffuse_blue", "diffuse_alpha"};
  static const int8_t places[] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 6, 7, 6, 7, 8, 9, 10, 11, 8, 9, 10, 11};
  NSMutableData *room = [NSMutableData dataWithLength:sizeof(Element) * 16];
  Element *e = room.mutableBytes;
  int elements = 0, order = -1;
  Text t = {data.bytes, (const char *)data.bytes + data.length};
  if (!is(word(&t), "ply")) { *why = @"This is not a polygon file."; return NO; }
  BOOL ended = NO;
  for (next_line(&t); t.p < t.end && !ended; next_line(&t)) {
    Text w = word(&t);
    if (is(w, "format")) { w = word(&t), order = is(w, "ascii") ? 0 : is(w, "binary_little_endian") ? 1 : is(w, "binary_big_endian") ? 2 : -1; }
    else if (is(w, "element")) {
      if (elements == 16) break;
      Text name = word(&t);
      double n = 0;
      real(word(&t), &n);
      e[elements++] = (Element){.kind = is(name, "vertex") ? 1 : is(name, "face") ? 2 : is(name, "tristrips") ? 3 : is(name, "edge") ? 4 : 0, .count = n > 0 ? (uint64_t)MIN(n, 4e9) : 0};
    } else if (is(w, "property")) {
      Element *of = e + elements - 1;
      if (!elements || of->properties == 64) { *why = @"The header is damaged."; return NO; }
      Property p = {.count = NoType, .what = -1};
      w = word(&t);
      if (is(w, "list")) p.count = type_named(word(&t)), w = word(&t), p.type = p.count == NoType ? NoType : type_named(w); else p.type = type_named(w);
      if (p.type == NoType) { *why = @"The header has a type that is not known."; return NO; }
      Text name = word(&t);
      if (of->kind == 1) { for (int k = 0; k < 24; k++) if (is(name, names[k])) p.what = places[k]; }
      else if (of->kind == 4) p.what = is(name, "vertex1") ? 0 : is(name, "vertex2") ? 1 : -1;
      else if (is(name, "vertex_indices") || is(name, "vertex_index")) p.what = 0;
      of->all[of->properties++] = p;
    } else if (is(w, "end_header")) { ended = YES; while (t.p < t.end && *t.p != '\n') t.p++; if (t.p < t.end) t.p++; break; }
  }
  if (!ended || order < 0) { *why = @"The header is damaged."; return NO; }
  Bytes b = {(const uint8_t *)t.p, (const uint8_t *)t.end, order, NO};
  ApxMDLMaker *m = [ApxMDLMaker new];
  NSMutableData *index = [NSMutableData new], *counts = [NSMutableData new], *edges = [NSMutableData new], *twos = [NSMutableData new], *corner = [NSMutableData new];
  int have = 0;
  for (int k = 0; k < elements && !b.failed; k++) {
    if (!e[k].properties) continue;
    if (e[k].kind == 1) for (int i = 0; i < e[k].properties; i++) if (e[k].all[i].what >= 0) have |= 1 << e[k].all[i].what;
    for (uint64_t n = 0; n < e[k].count && !b.failed; n++) {
      double v[12] = {0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1};
      for (int i = 0; i < e[k].properties && !b.failed; i++) {
        Property p = e[k].all[i];
        if (p.count == NoType) {
          double d = value(&b, p.type);
          if (p.what >= 0) v[p.what] = p.what >= 8 && p.type < F32 ? d / (p.type == U8 ? 255 : p.type == S8 ? 127 : p.type == U16 ? 65535 : p.type == S16 ? 32767 : p.type == U32 ? 4294967295. : 2147483647.) : d;
          continue;
        }
        double length = value(&b, p.count);
        BOOL mine = p.what == 0 && (e[k].kind == 2 || e[k].kind == 3);
        corner.length = 0;
        for (double c = 0; c < length && !b.failed; c++) {
          double d = value(&b, p.type);
          uint32_t j = d >= 0 && d < 4294967295. ? (uint32_t)d : UINT32_MAX;
          if (mine && !b.failed) [corner appendBytes:&j length:4];
        }
        if (!mine || b.failed) continue;
        uint32_t *c = corner.mutableBytes, size = (uint32_t)(corner.length / 4), three = 3;
        if (e[k].kind == 2) { if (size > 2) [index appendData:corner], [counts appendBytes:&size length:4]; continue; }
        for (uint32_t s = 0, at = 0; s < size; s++) {  // strips, with -1 between them
          if (c[s] == UINT32_MAX) { at = s + 1; continue; }
          if (s < at + 2) continue;
          BOOL odd = (s - at) & 1;
          uint32_t f[3] = {c[odd ? s - 1 : s - 2], c[odd ? s - 2 : s - 1], c[s]};
          [index appendBytes:f length:12], [counts appendBytes:&three length:4];
        }
      }
      if (b.failed) break;
      if (e[k].kind == 1) {
        [m point:(V3){v[0], v[1], v[2]} normal:(V3){v[3], v[4], v[5]} uv:(V2){v[6], v[7]}];
        if (have >> 8) { V4 c = {v[8], v[9], v[10], v[11]}; [m->_color appendBytes:&c length:16]; }
      } else if (e[k].kind == 4) { uint32_t f[2] = {MAX(0, v[0]), MAX(0, v[1])}, two = 2; [edges appendBytes:f length:8], [twos appendBytes:&two length:4]; }
    }
  }
  if (!(have >> 3 & 7)) m->_normal.length = 0;
  if (!(have >> 6 & 3)) m->_uv.length = 0;
  NSUInteger points = m->_position.length / 16;
  if (!points) { *why = @"There is no point in the file."; return NO; }
  for (NSMutableData *d in @[index, edges]) for (NSUInteger i = 0; i < d.length / 4; i++) if (((uint32_t *)d.mutableBytes)[i] >= points) { *why = @"A face names a point that is not there."; return NO; }
  NSString *name = self.URL.lastPathComponent.stringByDeletingPathExtension;
  MDLMesh *mesh = mesh_of(m, name, self.bufferAllocator);
  MDLSubmesh *s = submesh(name, index, counts, points, whole, nil, self.bufferAllocator), *l = submesh(name, edges, twos, points, whole, nil, self.bufferAllocator);
  if (s) [mesh.submeshes addObject:s];
  if (l) [mesh.submeshes addObject:l];
  if (!s && !l) {  // a cloud of points
    NSMutableData *one = [NSMutableData dataWithLength:points * 4], *each = [NSMutableData dataWithLength:points * 4];
    for (uint32_t i = 0; i < points; i++) ((uint32_t *)one.mutableBytes)[i] = i, ((uint32_t *)each.mutableBytes)[i] = 1;
    [mesh.submeshes addObject:submesh(name, one, each, points, whole, nil, self.bufferAllocator)];
  }
  [self addObject:mesh];
  if (b.failed) NSLog(@"MDLAsset: %@ ends too early", self.URL.lastPathComponent);
  return YES;
}

// ---- Writing ----
static NSString *plain(NSString *s, NSString *otherwise) { s = [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet] componentsJoinedByString:@"_"]; return s.length ? s : otherwise; }
static void say(NSMutableData *d, const char *format, ...) __attribute__((format(printf, 2, 3)));
static void say(NSMutableData *d, const char *format, ...) {
  char b[512];
  va_list v;
  va_start(v, format);
  int n = vsnprintf(b, sizeof b, format, v);
  va_end(v);
  [d appendBytes:b length:MAX(0, MIN(n, (int)sizeof b - 1))];
}
static void say_text(NSMutableData *d, NSString *s) { [d appendData:[s dataUsingEncoding:NSUTF8StringEncoding]]; }
static NSData *written(MDLMaterial *m, NSString *name, NSURL *url) {
  NSMutableData *d = [NSMutableData new];
  say_text(d, [NSString stringWithFormat:@"newmtl %@\n", name]);
  MDLMaterialSemantic last = MDLMaterialSemanticNone;
  NSMutableIndexSet *told = [NSMutableIndexSet new];
  (void)last;
  for (MDLMaterialProperty *p in m) {
    const char *key = NULL;
    BOOL physical = NO;
    for (size_t k = 0; !key && k < sizeof Attributes / sizeof *Attributes; k++) if (Attributes[k].is == p.semantic) key = Attributes[k].name, physical = Attributes[k].physical;
    if (!key || [told containsIndex:p.semantic]) continue;
    // What a material is made with is no light it gives off: whoever reads the file would see it shine.
    if (p == m.scatteringFunction.emission && p.type == MDLMaterialPropertyTypeFloat3 && simd_all(p.float3Value == [MDLScatteringFunction new].emission.float3Value)) continue;
    if (p.semantic == MDLMaterialSemanticEmission && ![p.name.lowercaseString hasSuffix:@"ka"]) key = "Ke";
    NSString *file = nil;
    MDLTexture *t = p.type == MDLMaterialPropertyTypeTexture ? p.textureSamplerValue.texture : nil;
    if (p.type == MDLMaterialPropertyTypeURL) file = p.URLValue.lastPathComponent;
    else if (p.type == MDLMaterialPropertyTypeString) file = p.stringValue;
    else if ([t isKindOfClass:MDLURLTexture.class]) file = ((MDLURLTexture *)t).URL.lastPathComponent;
    else if (t) {
      file = [NSString stringWithFormat:@"%@_%@_%s.png", url.lastPathComponent.stringByDeletingPathExtension, [name stringByReplacingOccurrencesOfString:@"/" withString:@"_"], key];
      if (![t writeToURL:[url.URLByDeletingLastPathComponent URLByAppendingPathComponent:file]]) file = nil;
    }
    if (file.length) say_text(d, [NSString stringWithFormat:p.semantic == MDLMaterialSemanticBump ? @"%s %@\n" : @"map_%s %@\n", key, file]);
    else if (p.type == MDLMaterialPropertyTypeColor || p.type == MDLMaterialPropertyTypeFloat3 || p.type == MDLMaterialPropertyTypeFloat4 || (p.type == MDLMaterialPropertyTypeFloat && key[0] == 'K')) {
      V3 v = p.float3Value;
      if (key[0] == 'K') say(d, "%s %.6g %.6g %.6g\n", key, v.x, v.y, v.z); else continue;
    } else if (p.type == MDLMaterialPropertyTypeFloat) say(d, "%s %.6g\n", key, p.floatValue);
    else continue;
    [told addIndex:p.semantic];
  }
  return d;
}
- (BOOL)_apxWrite:(NSString *)kind to:(NSURL *)url error:(NSError **)error {
  NSMutableArray<NSArray *> *all = [NSMutableArray new];  // meshes with their places
  [self _apxEach:^(MDLObject *o, M4 m) { if ([o isKindOfClass:MDLMesh.class] && ((MDLMesh *)o).vertexCount) [all addObject:@[o, [NSData dataWithBytes:&m length:sizeof m]]]; }];
  NSMutableData *out = [NSMutableData new], *more = [NSMutableData new];
  BOOL obj = [kind isEqual:@"obj"], stl = [kind isEqual:@"stl"], hasNormals = all.count > 0, hasUVs = hasNormals, hasColors = hasNormals;
  if (obj) say_text(out, [NSString stringWithFormat:@"mtllib %@.mtl\n", url.lastPathComponent.stringByDeletingPathExtension]);
  if (stl) out.length = 84;
  for (NSArray *a in all) { MDLVertexDescriptor *d = ((MDLMesh *)a[0]).vertexDescriptor; hasNormals &= [d attributeNamed:MDLVertexAttributeNormal] != nil, hasUVs &= [d attributeNamed:MDLVertexAttributeTextureCoordinate] != nil, hasColors &= [d attributeNamed:MDLVertexAttributeColor] != nil; }
  NSUInteger first = 1, firstUV = 1, firstNormal = 1, number = 0;
  uint32_t triangles = 0;
  NSMapTable<MDLMaterial *, NSString *> *named = [NSMapTable strongToStrongObjectsMapTable];
  NSMutableSet *taken = [NSMutableSet new];
  NSMutableData *faces = [NSMutableData new];
  NSUInteger faceCount = 0;
  for (NSArray *a in all) {
    MDLMesh *mesh = a[0];
    M4 m = *(const M4 *)[a[1] bytes], turned = simd_transpose(simd_inverse(m));
    BOOL mirrored = simd_determinant(m) < 0;
    if (fabsf(simd_determinant(m)) < 1e-30f) turned = m;
    NSUInteger n = mesh.vertexCount;
    NSMutableData *ps = [mesh _apxValues:MDLVertexAttributePosition], *ns = [mesh _apxValues:MDLVertexAttributeNormal], *ts = [mesh _apxValues:MDLVertexAttributeTextureCoordinate], *cs = [mesh _apxValues:MDLVertexAttributeColor];
    if (!ps) continue;
    V4 *p = ps.mutableBytes, *v = ns.mutableBytes, *t = ts.mutableBytes, *c = cs.mutableBytes;
    for (NSUInteger i = 0; i < n; i++) { p[i].xyz = apx_point(m, p[i].xyz); if (v) v[i].xyz = apx_unit(apx_direction(turned, v[i].xyz), (V3){0, 1, 0}); }
    if (stl) {
      for (NSData *d in [mesh _apxTriangles]) for (NSUInteger k = 0; k < d.length / 12; k++, triangles++) {
        const uint32_t *i = (const uint32_t *)d.bytes + k * 3;
        V3 q[3] = {p[i[0]].xyz, p[i[mirrored ? 2 : 1]].xyz, p[i[mirrored ? 1 : 2]].xyz}, face = apx_unit(simd_cross(q[1] - q[0], q[2] - q[0]), (V3){0, 0, 0});
        float f[12] = {face.x, face.y, face.z, q[0].x, q[0].y, q[0].z, q[1].x, q[1].y, q[1].z, q[2].x, q[2].y, q[2].z};
        [out appendBytes:f length:48], [out increaseLengthBy:2];
      }
      continue;
    }
    if (obj) {
      say_text(out, [NSString stringWithFormat:@"o %@\n", plain(mesh.name, [NSString stringWithFormat:@"mesh_%lu", (unsigned long)++number])]);
      for (NSUInteger i = 0; i < n; i++) if (c) say(out, "v %.9g %.9g %.9g %.6g %.6g %.6g\n", p[i].x, p[i].y, p[i].z, c[i].x, c[i].y, c[i].z); else say(out, "v %.9g %.9g %.9g\n", p[i].x, p[i].y, p[i].z);
      for (NSUInteger i = 0; t && i < n; i++) say(out, "vt %.9g %.9g\n", t[i].x, t[i].y);
      for (NSUInteger i = 0; v && i < n; i++) say(out, "vn %.9g %.9g %.9g\n", v[i].x, v[i].y, v[i].z);
    } else for (NSUInteger i = 0; i < n; i++) {
      float f[8] = {p[i].x, p[i].y, p[i].z};
      int k = 3;
      // The layout can name what no buffer has.
      if (hasNormals) f[k++] = v ? v[i].x : 0, f[k++] = v ? v[i].y : 0, f[k++] = v ? v[i].z : 0;
      if (hasUVs) f[k++] = t ? t[i].x : 0, f[k++] = t ? t[i].y : 0;
      [more appendBytes:f length:k * 4];
      if (hasColors) { uint8_t q[4]; for (int j = 0; j < 4; j++) q[j] = rintf(MAX(0, MIN(1, c ? c[i][j] : 1)) * 255); [more appendBytes:q length:4]; }
    }
    for (MDLSubmesh *s in mesh.submeshes) {
      NSData *counts, *index = [s _apxFaces:&counts];
      const uint32_t *i = index.bytes, *k = counts.bytes;
      if (obj && s.material) {
        NSString *name = [named objectForKey:s.material];
        if (!name) {
          name = plain(s.material.name, @"material");
          for (int more = 2; [taken containsObject:name]; more++) name = [NSString stringWithFormat:@"%@_%d", plain(s.material.name, @"material"), more];
          [taken addObject:name], [named setObject:name forKey:s.material];
          [more appendData:written(s.material, name, url)];
        }
        say_text(out, [NSString stringWithFormat:@"usemtl %@\n", name]);
      }
      for (NSUInteger f = 0; f < counts.length / 4; i += k[f++]) {
        BOOL fine = YES;
        for (uint32_t j = 0; j < k[f]; j++) fine &= i[j] < n;
        if (!fine || (!obj && (k[f] < 3 || k[f] > 255))) continue;
        if (obj) say(out, k[f] == 1 ? "p" : k[f] == 2 ? "l" : "f"); else { uint8_t size = k[f]; [faces appendBytes:&size length:1], faceCount++; }
        for (uint32_t j = 0; j < k[f]; j++) {
          uint32_t at = i[mirrored ? k[f] - 1 - j : j];
          if (!obj) { uint32_t q = (uint32_t)(first - 1 + at); [faces appendBytes:&q length:4]; continue; }
          say(out, " %lu", (unsigned long)(first + at));
          if (k[f] < 3) continue;
          if (t) say(out, "/%lu", (unsigned long)(firstUV + at)); else if (v) say(out, "/");
          if (v) say(out, "/%lu", (unsigned long)(firstNormal + at));
        }
        if (obj) say(out, "\n");
      }
    }
    first += n, firstUV += t ? n : 0, firstNormal += v ? n : 0;
  }
  if (stl) memcpy(out.mutableBytes, "binary", 6), memcpy((char *)out.mutableBytes + 80, &triangles, 4);
  if ([kind isEqual:@"ply"]) {
    say(out, "ply\nformat binary_little_endian 1.0\nelement vertex %lu\nproperty float x\nproperty float y\nproperty float z\n", (unsigned long)(first - 1));
    if (hasNormals) say(out, "property float nx\nproperty float ny\nproperty float nz\n");
    if (hasUVs) say(out, "property float s\nproperty float t\n");
    if (hasColors) say(out, "property uchar red\nproperty uchar green\nproperty uchar blue\nproperty uchar alpha\n");
    say(out, "element face %lu\nproperty list uchar uint vertex_indices\nend_header\n", (unsigned long)faceCount);
    [out appendData:more], [out appendData:faces];
  }
  if (obj && ![more writeToURL:[url.URLByDeletingPathExtension URLByAppendingPathExtension:@"mtl"] options:NSDataWritingAtomic error:error]) return NO;
  return [out writeToURL:url options:NSDataWritingAtomic error:error];
}
@end
