// Scenes from files: Collada (.dae, 1.4 and 1.5), Wavefront (.obj with .mtl), OpenUSD (SCNStage.m), and the archives that this framework writes itself (.scn). The compressed
// scenes of Xcode and archives of other makers have no public description: they end in an error, as do .abc files.
#import "Files_Private.h"
enum { MOST_NUMBERS = 1 << 26 };

NSError *ApxSCNFailure(NSInteger code, NSString *what, NSString *element, NSString *identifier, NSInteger line) {
  NSMutableDictionary *info = [@{NSLocalizedDescriptionKey : what} mutableCopy];
  if (element) {
    NSMutableDictionary *d = [@{SCNConsistencyElementTypeErrorKey : element} mutableCopy];
    if (identifier) d[SCNConsistencyElementIDErrorKey] = identifier;
    if (line > 0) d[SCNConsistencyLineNumberErrorKey] = @(line);
    info[SCNDetailedErrorsKey] = @[d];
  }
  return [NSError errorWithDomain:SCNErrorDomain code:code userInfo:info];
}

// ---- What a file has ----
@implementation ApxSCNFile
- (instancetype)init {
  if ((self = [super init])) _entries = [NSMutableArray new], _moves = [NSMutableArray new], _about = [NSMutableDictionary new];
  return self;
}
- (BOOL)read:(NSData *)data { return NO; }
- (void)enter:(id)object as:(NSString *)identifier { if (object && identifier.length) [_entries addObject:@[identifier, object]]; }
- (void)turned {
  M4 whole = matrix_identity_float4x4;
  BOOL changes = NO;
  NSString *up = _about[SCNSceneSourceAssetUpAxisKey];
  if ([_options[SCNSceneSourceConvertToYUpKey] boolValue] && ![up hasPrefix:@"0.0 1"])
    whole = simd_matrix4x4([up hasPrefix:@"1"] ? simd_quaternion((float)M_PI_2, (V3){0, 0, 1}) : simd_quaternion((float)-M_PI_2, (V3){1, 0, 0})), changes = YES;
  NSNumber *meters = _options[SCNSceneSourceConvertUnitsToMetersKey];
  if ([meters isKindOfClass:NSNumber.class] && meters.doubleValue > 0) {
    float k = [_about[SCNSceneSourceAssetUnitKey][SCNSceneSourceAssetUnitMeterKey] floatValue] / meters.floatValue;
    if (k > 0 && k != 1) { for (int i = 0; i < 3; i++) whole.columns[i] *= k; changes = YES; }
  }
  if (changes) {
    SCNNode *n = [SCNNode node];
    n.transform = M4To(whole);
    for (SCNNode *c in _scene.rootNode.childNodes) [n addChildNode:c];
    [_scene.rootNode addChildNode:n];
  }
}
- (NSURL *)place:(NSString *)path {  // of a file that the scene names: only files, and in a safe mode only those beside it or in the given folders
  path = [path stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if (!path.length) return nil;
  NSURL *u = [path containsString:@"://"] ? [NSURL URLWithString:path] : nil;
  if (u && !u.isFileURL) { apx_gap("SceneKit: pictures of a scene file are not loaded from the network"); return nil; }
  if (u) path = u.path;
  if ([path hasPrefix:@"file:"]) path = [path substringFromIndex:5];
  path = [path.stringByRemovingPercentEncoding ?: path stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
  NSMutableArray<NSURL *> *folders = [NSMutableArray new];
  if (_url && ![_options[SCNSceneSourceOverrideAssetURLsKey] boolValue]) [folders addObject:_url.URLByDeletingLastPathComponent];
  for (NSURL *d in [_options[SCNSceneSourceAssetDirectoryURLsKey] isKindOfClass:NSArray.class] ? _options[SCNSceneSourceAssetDirectoryURLsKey] : @[]) if ([d isKindOfClass:NSURL.class]) [folders addObject:d];
  BOOL safe = [_options[SCNSceneSourceUseSafeModeKey] boolValue];
  if (path.absolutePath && !safe && [NSFileManager.defaultManager fileExistsAtPath:path]) return [NSURL fileURLWithPath:path];
  for (NSString *p in path.absolutePath ? @[path.lastPathComponent] : @[path, path.lastPathComponent]) {
    if (safe && [p.pathComponents containsObject:@".."]) continue;
    for (NSURL *d in folders) {
      NSString *full = [d.path stringByAppendingPathComponent:p];
      if ([NSFileManager.defaultManager fileExistsAtPath:full]) return [NSURL fileURLWithPath:full];
    }
  }
  return nil;
}
@end

// ---- Points that are given by several indexes ----
@implementation ApxSCNCorners
- (instancetype)initWithParts:(int)n { if ((self = [super init])) _parts = n; return self; }
- (void)dealloc { free(_table), free(_keys); }
- (int)add:(const int *)key {
  if (_count * 2 >= _slots) {
    int slots = _slots ? _slots * 2 : 1024, *t = _slots < 1 << 28 ? malloc(slots * sizeof *t) : NULL;
    if (!t) return -1;
    memset(t, 0xff, slots * sizeof *t), free(_table), _table = t, _slots = slots;
    for (int i = 0; i < _count; i++) { int at = [self slot:_keys + (size_t)i * _parts]; _table[at] = i; }
  }
  int at = [self slot:key];
  if (_table[at] >= 0) return _table[at];
  if (_count == _room) {
    int room = _room ? _room * 2 : 512, *k = realloc(_keys, (size_t)room * _parts * sizeof *k);
    if (!k) return -1;
    _keys = k, _room = room;
  }
  memcpy(_keys + (size_t)_count * _parts, key, _parts * sizeof *key);
  return _table[at] = _count++;
}
- (int)slot:(const int *)key {
  uint32_t h = 2166136261u;
  for (int i = 0; i < _parts; i++) h = (h ^ (uint32_t)key[i]) * 16777619u, h ^= h >> 15;
  int at = h & (_slots - 1);
  while (_table[at] >= 0 && memcmp(_keys + (size_t)_table[at] * _parts, key, _parts * sizeof *key)) at = (at + 1) & (_slots - 1);
  return at;
}
@end
// A source of the points: for each corner the vector that its index `part` names.
SCNGeometrySource *ApxSCNGathered(ApxSCNCorners *c, int part, const float *from, size_t vectors, int stride, int offset, int components, NSString *semantic) {
  NSMutableData *d = [NSMutableData dataWithLength:(size_t)c->_count * components * 4];
  float *to = d.mutableBytes;
  for (int i = 0; i < c->_count; i++) {
    int k = c->_keys[(size_t)i * c->_parts + part];
    if (k >= 0 && (size_t)k < vectors) memcpy(to + (size_t)i * components, from + (size_t)k * stride + offset, components * 4);
    if ([semantic isEqual:SCNGeometrySourceSemanticTexcoord]) to[(size_t)i * components + 1] = 1 - to[(size_t)i * components + 1];  // these files count from the bottom of a picture
  }
  return [SCNGeometrySource geometrySourceWithData:d semantic:semantic vectorCount:c->_count floatComponents:YES componentsPerVector:components bytesPerComponent:4 dataOffset:0 dataStride:components * 4];
}
SCNGeometrySource *ApxSCNSmoothed(NSData *points, ApxSCNCorners *c, int part, NSArray<NSData *> *triangles) {  // normals, shared by corners at the same point
  size_t count = points.length / 12;
  V3 *sum = calloc(count + 1, sizeof *sum);
  const float *p = points.bytes;
  if (!sum) return nil;
  for (NSData *d in triangles) {
    const uint32_t *t = d.bytes;
    for (size_t i = 0; i + 2 < d.length / 4; i += 3) {
      size_t k[3];
      V3 v[3];
      BOOL good = YES;
      for (int j = 0; j < 3; j++) {
        k[j] = c->_keys[(size_t)t[i + j] * c->_parts + part];
        if (k[j] >= count) good = NO;
        else v[j] = (V3){p[k[j] * 3], p[k[j] * 3 + 1], p[k[j] * 3 + 2]};
      }
      if (!good) continue;
      V3 n = simd_cross(v[1] - v[0], v[2] - v[0]);
      for (int j = 0; j < 3; j++) sum[k[j]] += n;
    }
  }
  float *flat = malloc((count + 1) * 12);
  for (size_t i = 0; flat && i < count; i++) { V3 n = apx_unit(sum[i], (V3){0, 1, 0}); flat[i * 3] = n.x, flat[i * 3 + 1] = n.y, flat[i * 3 + 2] = n.z; }
  SCNGeometrySource *s = flat ? ApxSCNGathered(c, part, flat, count, 3, 0, 3, SCNGeometrySourceSemanticNormal) : nil;
  free(sum), free(flat);
  return s;
}
SCNGeometryElement *ApxSCNElementOf(NSData *index, SCNGeometryPrimitiveType type) {
  int each = type == SCNGeometryPrimitiveTypeTriangles ? 3 : type == SCNGeometryPrimitiveTypeLine ? 2 : 1;
  return [SCNGeometryElement geometryElementWithData:index primitiveType:type primitiveCount:index.length / 4 / each bytesPerIndex:4];
}

// ---- Wavefront ----
@interface ApxSCNWavefront : ApxSCNFile
@end
@implementation ApxSCNWavefront
static BOOL blank(char c) { return c == ' ' || c == '\t' || c == '\r'; }
// The lines of a text, each with a word and what follows it. A backslash at the end of a line joins the next one.
static void lines(NSData *data, void (^each)(NSString *word, const char *rest)) {
  NSMutableData *line = [NSMutableData new];
  const char *p = data.bytes, *end = p + data.length;
  while (p < end) {
    const char *stop = memchr(p, '\n', end - p) ?: end, *last = stop;
    while (last > p && blank(last[-1])) last--;
    BOOL joins = last > p && last[-1] == '\\';
    [line appendBytes:p length:last - p - joins];
    p = stop + 1;
    if (joins && p < end) { [line appendBytes:" " length:1]; continue; }
    [line appendBytes:"" length:1];
    const char *s = line.bytes, *word;
    while (blank(*s)) s++;
    for (word = s; *s && !blank(*s);) s++;
    if (s > word && *word != '#') {
      NSString *w = [[NSString alloc] initWithBytes:word length:s - word encoding:NSUTF8StringEncoding];
      while (blank(*s)) s++;
      if (w) @autoreleasepool { each(w, s); }
    }
    line.length = 0;
  }
}
static int floats(const char *s, float *f, int most) {
  int n = 0;
  for (char *e; n < most; n++, s = e) { f[n] = strtof(s, &e); if (e == s) break; if (!isfinite(f[n])) f[n] = 0; }
  return n;
}
static NSString *text(const char *s) { return [NSString stringWithUTF8String:s] ?: [NSString stringWithCString:s encoding:NSISOLatin1StringEncoding]; }
- (void)picture:(const char *)rest into:(SCNMaterialProperty *)p {  // options come first, the file name is last and may have spaces
  while (*rest == '-') {
    int values = 1;
    const char *s = rest + 1;
    BOOL three = (*s == 'o' || *s == 's' || *s == 't') && blank(s[1]);
    float v[3] = {*s == 's', *s == 's', *s == 's'};
    char kind = *s;
    if (!strncmp(s, "mm", 2)) values = 2;
    while (*s && !blank(*s)) s++;
    while (blank(*s)) s++;
    if (three) {
      int n = floats(s, v, 3);
      if (n == 1) v[1] = v[2] = v[0];
      values = MAX(1, n);
      if (kind == 's') p.contentsTransform = SCNMatrix4Scale(p.contentsTransform, v[0], v[1], v[2]);
      else if (kind == 'o') { SCNMatrix4 m = p.contentsTransform; m.m41 += v[0], m.m42 += v[1], p.contentsTransform = m; }
    }
    while (values-- > 0) { while (*s && !blank(*s)) s++; while (blank(*s)) s++; }
    rest = s;
  }
  NSString *name = text(rest);
  NSURL *u = [self place:name];
  if (u) p.contents = u, p.wrapS = p.wrapT = SCNWrapModeRepeat;
  else NSLog(@"SCNSceneSource: the picture %@ was not found", name);
}
- (void)materials:(NSString *)file into:(NSMutableDictionary<NSString *, SCNMaterial *> *)all {
  NSURL *u = [self place:file];
  NSData *d = u ? [NSData dataWithContentsOfURL:u] : nil;
  if (!d) { NSLog(@"SCNSceneSource: the materials %@ were not found", file); return; }
  __block SCNMaterial *m = nil;
  UIColor *(^color)(const char *) = ^UIColor *(const char *s) {
    float f[3] = {0, 0, 0};
    if (floats(s, f, 3) == 1) f[1] = f[2] = f[0];
    return [UIColor colorWithRed:f[0] green:f[1] blue:f[2] alpha:1];
  };
  lines(d, ^(NSString *w, const char *s) {
    if ([w isEqual:@"newmtl"]) {
      m = [SCNMaterial material];
      m.name = text(s), m.lightingModelName = SCNLightingModelPhong, all[m.name] = m, [self enter:m as:m.name];
      return;
    }
    if (!m) return;
    float f[1] = {0};
    if ([w isEqual:@"Ka"]) m.ambient.contents = color(s), m.locksAmbientWithDiffuse = NO;
    else if ([w isEqual:@"Kd"]) { if (!m.diffuse->_apxSet || ![m.diffuse.contents isKindOfClass:NSURL.class]) m.diffuse.contents = color(s); }
    else if ([w isEqual:@"Ks"]) m.specular.contents = color(s);
    else if ([w isEqual:@"Ke"]) m.emission.contents = color(s);
    else if ([w isEqual:@"Ns"] && floats(s, f, 1)) m.shininess = MAX(0, MIN(1000, f[0]));
    else if ([w isEqual:@"d"] && floats(s, f, 1)) m.transparency = MAX(0, MIN(1, f[0]));
    else if ([w isEqual:@"Tr"] && floats(s, f, 1)) m.transparency = 1 - MAX(0, MIN(1, f[0]));
    else if ([w isEqual:@"illum"]) { int k = atoi(s); m.lightingModelName = k == 0 ? SCNLightingModelConstant : k == 1 ? SCNLightingModelLambert : SCNLightingModelPhong; }
    else if ([w isEqual:@"map_Kd"]) [self picture:s into:m.diffuse];
    else if ([w isEqual:@"map_Ks"]) [self picture:s into:m.specular];
    else if ([w isEqual:@"map_Ke"]) [self picture:s into:m.emission];
    else if ([w isEqual:@"map_d"]) [self picture:s into:m.transparent];
    else if ([w isEqual:@"map_Bump"] || [w isEqual:@"map_bump"] || [w isEqual:@"bump"] || [w isEqual:@"norm"]) [self picture:s into:m.normal];
  });
}
- (BOOL)read:(NSData *)data {
  _scene = [SCNScene scene];
  NSMutableData *v = [NSMutableData new], *vt = [NSMutableData new], *vn = [NSMutableData new];
  NSMutableDictionary<NSString *, SCNMaterial *> *materials = [NSMutableDictionary new];
  __block NSMutableArray<NSString *> *names = [NSMutableArray new];           // of the materials of the object
  __block NSMutableArray<NSMutableData *> *groups = [NSMutableArray new];     // their triangles, lines and points
  __block ApxSCNCorners *corners = [[ApxSCNCorners alloc] initWithParts:3];
  __block NSString *object = nil, *material = @"";
  __block BOOL bad = NO, hasUV = NO, hasNormal = NO;
  BOOL makes = [_options[SCNSceneSourceCreateNormalsIfAbsentKey] boolValue];
  void (^finish)(void) = ^{
    if (!corners->_count) return;
    NSMutableArray *sources = [NSMutableArray new], *elements = [NSMutableArray new], *used = [NSMutableArray new], *triangles = [NSMutableArray new];
    [sources addObject:ApxSCNGathered(corners, 0, v.bytes, v.length / 12, 3, 0, 3, SCNGeometrySourceSemanticVertex)];
    if (hasNormal) [sources addObject:ApxSCNGathered(corners, 2, vn.bytes, vn.length / 12, 3, 0, 3, SCNGeometrySourceSemanticNormal)];
    if (hasUV) [sources addObject:ApxSCNGathered(corners, 1, vt.bytes, vt.length / 8, 2, 0, 2, SCNGeometrySourceSemanticTexcoord)];
    for (NSUInteger i = 0; i < names.count; i++) {
      if (!groups[i].length) continue;
      NSString *n = [names[i] substringFromIndex:1];
      unichar kind = [names[i] characterAtIndex:0];
      [elements addObject:ApxSCNElementOf(groups[i], kind == 'f' ? SCNGeometryPrimitiveTypeTriangles : kind == 'l' ? SCNGeometryPrimitiveTypeLine : SCNGeometryPrimitiveTypePoint)];
      if (kind == 'f') [triangles addObject:groups[i]];
      SCNMaterial *m = materials[n];
      if (!m) m = [SCNMaterial material], m.name = n.length ? n : nil;
      [used addObject:m];
    }
    if (!hasNormal && makes) { SCNGeometrySource *s = ApxSCNSmoothed(v, corners, 0, triangles); if (s) [sources addObject:s]; }
    SCNGeometry *g = [SCNGeometry geometryWithSources:sources elements:elements];
    g.materials = used, g.name = object;
    SCNNode *node = [SCNNode nodeWithGeometry:g];
    node.name = object;
    [self->_scene.rootNode addChildNode:node], [self enter:g as:object ?: @"geometry"], [self enter:node as:object ?: @"node"];
    corners = [[ApxSCNCorners alloc] initWithParts:3], names = [NSMutableArray new], groups = [NSMutableArray new], hasUV = hasNormal = NO;
  };
  lines(data, ^(NSString *w, const char *s) {
    float f[4] = {0, 0, 0, 0};
    unichar c = [w characterAtIndex:0];
    if ([w isEqual:@"v"]) { if (floats(s, f, 3) < 3) bad = YES; [v appendBytes:f length:12]; }
    else if ([w isEqual:@"vt"]) floats(s, f, 2), [vt appendBytes:f length:8];
    else if ([w isEqual:@"vn"]) floats(s, f, 3), [vn appendBytes:f length:12];
    else if (w.length == 1 && (c == 'f' || c == 'l' || c == 'p')) {
      NSString *key = [NSString stringWithFormat:@"%C%@", c, material];
      NSUInteger at = [names indexOfObject:key];
      if (at == NSNotFound) at = names.count, [names addObject:key], [groups addObject:[NSMutableData new]];
      int first = -1, last = -1;
      size_t counts[3] = {v.length / 12, vt.length / 8, vn.length / 12};
      for (int n = 0; *s && n < 65536; n++) {
        int key[3] = {-1, -1, -1};
        for (int i = 0; i < 3; i++) {
          char *e;
          long k = strtol(s, &e, 10);
          if (e != s) key[i] = (int)(k < 0 ? (long)counts[i] + k : k - 1);
          if (e != s && (key[i] < 0 || (size_t)key[i] >= counts[i])) { bad = bad || i == 0; key[i] = -1; }
          s = e;
          if (*s != '/') break;
          s++;
        }
        if (*s && !blank(*s)) { bad = YES; return; }
        while (blank(*s)) s++;
        if (key[0] < 0) { bad = YES; return; }
        hasUV |= key[1] >= 0, hasNormal |= key[2] >= 0;
        uint32_t i = [corners add:key];
        if ((int)i < 0) { bad = YES; return; }
        if (c == 'p') [groups[at] appendBytes:&i length:4];
        else if (c == 'l' && n) [groups[at] appendBytes:(uint32_t[]){last, i} length:8];
        else if (c == 'f' && n > 1) [groups[at] appendBytes:(uint32_t[]){first, last, i} length:12];  // a face of many corners: a fan, which is right for a convex one
        if (!n) first = i;
        last = i;
      }
    } else if ([w isEqual:@"usemtl"]) material = text(s);
    else if ([w isEqual:@"mtllib"]) [self materials:text(s) into:materials];
    else if ([w isEqual:@"o"]) finish(), object = text(s);
    else if ([w isEqual:@"g"] && !object && *s && strcmp(s, "default")) object = text(s);
  });
  finish();
  if (bad || !v.length) return _error = ApxSCNFailure(SCNConsistencyInvalidArgumentError, bad ? @"A face of the file has a corner that is not there." : @"The file has no points.", nil, nil, 0), NO;
  return YES;
}
@end

// ---- Collada ----
@interface ApxSCNTag : NSObject {
 @public
  NSString *_name;
  NSDictionary<NSString *, NSString *> *_has;
  NSMutableArray<ApxSCNTag *> *_in;
  NSMutableString *_text;
  __weak ApxSCNTag *_above;
  NSInteger _line;
}
@end
@implementation ApxSCNTag
- (NSString *)name { return _name; }  // these can be asked of nil: a file may lack any element
- (NSString *)has:(NSString *)key { return _has[key]; }
- (ApxSCNTag *)first { return _in.firstObject; }
- (BOOL)is:(NSString *)name { return [_name isEqual:name]; }
- (ApxSCNTag *)one:(NSString *)name { for (ApxSCNTag *t in _in) if ([t->_name isEqual:name]) return t; return nil; }
- (ApxSCNTag *)path:(NSString *)path { ApxSCNTag *t = self; for (NSString *n in [path componentsSeparatedByString:@"/"]) t = [t one:n]; return t; }
- (NSArray<ApxSCNTag *> *)all:(NSString *)name { NSMutableArray *a = [NSMutableArray new]; for (ApxSCNTag *t in _in) if ([t->_name isEqual:name]) [a addObject:t]; return a; }
- (ApxSCNTag *)find:(NSString *)name { ApxSCNTag *t = [self one:name]; for (ApxSCNTag *c in t ? @[] : _in) if ((t = [c find:name])) break; return t; }  // no deeper than the reader lets it be
- (ApxSCNTag *)sid:(NSString *)sid { for (ApxSCNTag *c in _in) { if ([c->_has[@"sid"] isEqual:sid]) return c; ApxSCNTag *t = [c sid:sid]; if (t) return t; } return nil; }
- (NSString *)words { return [_text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }
- (NSString *)link:(NSString *)key { NSString *s = _has[key]; return [s hasPrefix:@"#"] ? [s substringFromIndex:1] : s; }
- (NSData *)floats {
  NSMutableData *d = [NSMutableData new];
  const char *s = _text.UTF8String;
  for (char *e; s && *s && d.length < MOST_NUMBERS; s = e) {
    float f = strtof(s, &e);
    if (e == s) break;
    if (!isfinite(f)) f = 0;
    [d appendBytes:&f length:4];
  }
  return d;
}
- (NSData *)integers {
  NSMutableData *d = [NSMutableData new];
  const char *s = _text.UTF8String;
  for (char *e; s && *s && d.length < MOST_NUMBERS; s = e) {
    long k = strtol(s, &e, 10);
    if (e == s) break;
    int i = (int)MAX(-1, MIN(INT_MAX, k));
    [d appendBytes:&i length:4];
  }
  return d;
}
- (NSArray<NSString *> *)list {
  NSMutableArray *a = [NSMutableArray new];
  for (NSString *w in [_text componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]) if (w.length) [a addObject:w];
  return a;
}
@end

typedef struct { const float *f; size_t count; int stride, offset, parts; } Values;
@interface ApxSCNCollada : ApxSCNFile <NSXMLParserDelegate>
@end
@implementation ApxSCNCollada {
  ApxSCNTag *_root, *_now;
  int _depth;
  NSMutableDictionary<NSString *, ApxSCNTag *> *_ids;
  NSMutableDictionary<NSString *, id> *_made;               // what was made of an element, by its identifier
  NSMutableDictionary<NSString *, NSData *> *_numbers;
  NSMutableDictionary<NSString *, SCNNode *> *_nodesByID, *_nodesBySID;
  NSMapTable<SCNGeometry *, ApxSCNCorners *> *_corners;
  NSMapTable<SCNGeometry *, NSArray<NSString *> *> *_symbols;  // of the materials of its elements
  NSMutableDictionary<NSString *, NSMutableArray *> *_uses;  // the materials of an effect, the lights and cameras of an element, the nodes of a list of weights
  NSMutableArray<void (^)(void)> *_after;                   // what waits for all nodes
}
- (void)parser:(NSXMLParser *)p didStartElement:(NSString *)name namespaceURI:(NSString *)space qualifiedName:(NSString *)q attributes:(NSDictionary<NSString *, NSString *> *)has {
  if (++_depth > MOST_DEPTH) { [p abortParsing]; return; }
  ApxSCNTag *t = [ApxSCNTag new];
  NSRange colon = [name rangeOfString:@":"];
  t->_name = colon.location == NSNotFound ? name : [name substringFromIndex:colon.location + 1], t->_has = has, t->_in = [NSMutableArray new], t->_text = [NSMutableString new], t->_above = _now, t->_line = p.lineNumber;
  if (_now) [_now->_in addObject:t];
  else if (!_root) _root = t;
  if (has[@"id"]) _ids[has[@"id"]] = t;
  _now = t;
}
- (void)parser:(NSXMLParser *)p didEndElement:(NSString *)name namespaceURI:(NSString *)space qualifiedName:(NSString *)q { _depth--, _now = _now ? _now->_above : nil; }
- (void)parser:(NSXMLParser *)p foundCharacters:(NSString *)s { if (_now) [_now->_text appendString:s]; }
- (id)wrong:(NSInteger)code with:(ApxSCNTag *)t says:(NSString *)what {
  if (!_error) _error = ApxSCNFailure(code, what, t.name, [t has:@"id"] ?: [t->_above has:@"id"], t->_line);
  return nil;
}
- (ApxSCNTag *)linked:(ApxSCNTag *)t by:(NSString *)key as:(NSString *)name {
  ApxSCNTag *to = [t link:key] ? _ids[[t link:key]] : nil;
  return [to is:name] ? to : nil;
}

- (void)use:(id)made of:(NSString *)identifier {
  if (!made || !identifier) return;
  if (!_uses) _uses = [NSMutableDictionary new];
  if (!_uses[identifier]) _uses[identifier] = [NSMutableArray new];
  [_uses[identifier] addObject:made];
}
// The numbers of a <source>.
- (Values)values:(ApxSCNTag *)source {
  ApxSCNTag *reads = [source path:@"technique_common/accessor"], *array = [source one:@"float_array"];
  NSString *key = [NSString stringWithFormat:@"%p", source];
  NSData *d = _numbers[key];
  if (!reads) return (Values){0};
  if ([self linked:reads by:@"source" as:@"float_array"]) array = [self linked:reads by:@"source" as:@"float_array"];
  if (!d && array) d = _numbers[key] = [array floats];
  Values v = {.f = d.bytes, .stride = reads->_has[@"stride"].intValue, .offset = reads->_has[@"offset"].intValue};
  v.parts = (int)[reads all:@"param"].count;
  if ([[[reads one:@"param"] has:@"type"] isEqual:@"float4x4"]) v.parts = 16;
  if (v.stride <= 0) v.stride = MAX(1, v.parts);
  if (v.offset < 0) v.offset = 0;
  v.parts = MIN(v.parts, v.stride);
  size_t have = d.length / 4, needs = v.offset + v.parts;
  v.count = v.parts > 0 && have >= needs ? (have - needs) / v.stride + 1 : 0;
  size_t says = reads->_has[@"count"] ? (size_t)MAX(0, reads->_has[@"count"].longLongValue) : v.count;
  v.count = MIN(v.count, says);
  return v;
}

// ---- Pictures and materials ----
- (id)image:(NSString *)identifier {
  ApxSCNTag *t = identifier ? _ids[identifier] : nil, *from = [t find:@"init_from"];
  if (![t is:@"image"] || !from) return nil;
  NSString *path = ([from one:@"ref"] ?: from).words;
  NSURL *u = [self place:path];
  if (!u) NSLog(@"SCNSceneSource: the picture %@ was not found", path);
  return u;
}
- (void)fill:(SCNMaterialProperty *)p from:(ApxSCNTag *)t effect:(ApxSCNTag *)profile binds:(ApxSCNTag *)instance {
  ApxSCNTag *color = [t one:@"color"], *texture = [t one:@"texture"];
  if (color) {
    NSData *d = [color floats];
    const float *f = d.bytes;
    if (d.length >= 12) p.contents = [UIColor colorWithRed:f[0] green:f[1] blue:f[2] alpha:d.length >= 16 ? f[3] : 1];
  }
  if (!texture) return;
  NSString *sampler = texture->_has[@"texture"];  // a sampler, which names a surface, which names a picture; or the picture itself
  ApxSCNTag *s = [[profile sid:sampler] one:@"sampler2D"], *surface = nil;
  id picture = nil;
  if (s) {
    ApxSCNTag *link = [s one:@"instance_image"];
    if (link) picture = [self image:[link link:@"url"]];
    else surface = [[profile sid:[s one:@"source"].words] one:@"surface"], picture = [self image:[surface one:@"init_from"].words];
  } else picture = [self image:sampler];
  if (picture) p.contents = picture;
  SCNWrapMode (^wrap)(NSString *) = ^SCNWrapMode(NSString *n) { NSString *w = [s one:n].words; return [w isEqual:@"CLAMP"] ? SCNWrapModeClamp : [w isEqual:@"MIRROR"] ? SCNWrapModeMirror : [w isEqual:@"BORDER"] ? SCNWrapModeClampToBorder : SCNWrapModeRepeat; };
  p.wrapS = wrap(@"wrap_s"), p.wrapT = wrap(@"wrap_t");
  if ([[s one:@"magfilter"].words isEqual:@"NEAREST"]) p.magnificationFilter = SCNFilterModeNearest;
  for (ApxSCNTag *b in [instance all:@"bind_vertex_input"]) if ([b->_has[@"semantic"] isEqual:texture->_has[@"texcoord"]]) p.mappingChannel = MIN(1, MAX(0, b->_has[@"input_set"].integerValue));
}
static float opaque(NSString *mode, const float *f, size_t n, float clear) {
  float a = n >= 4 ? f[3] : 1, l = 0.212671f * f[0] + 0.715160f * f[1] + 0.072169f * f[2];
  float o = [mode isEqual:@"RGB_ZERO"] ? 1 - l * clear : [mode isEqual:@"RGB_ONE"] ? l * clear : [mode isEqual:@"A_ZERO"] ? 1 - a * clear : a * clear;
  return MAX(0, MIN(1, o));
}
- (SCNMaterial *)material:(NSString *)identifier binds:(ApxSCNTag *)instance {
  ApxSCNTag *t = identifier ? _ids[identifier] : nil;
  if (![t is:@"material"]) return nil;
  NSString *key = [@"material/" stringByAppendingString:identifier];
  if (_made[key]) return _made[key];
  SCNMaterial *m = [SCNMaterial material];
  m.name = t->_has[@"name"] ?: identifier, _made[key] = m, [self enter:m as:identifier];
  ApxSCNTag *effect = [self linked:[t one:@"instance_effect"] by:@"url" as:@"effect"], *profile = [effect one:@"profile_COMMON"], *technique = [profile one:@"technique"], *kind = nil;
  for (NSString *n in @[@"phong", @"blinn", @"lambert", @"constant"]) if ((kind = [technique one:n])) { m.lightingModelName = @{@"phong" : SCNLightingModelPhong, @"blinn" : SCNLightingModelBlinn, @"lambert" : SCNLightingModelLambert, @"constant" : SCNLightingModelConstant}[n]; break; }
  if (!kind) return m;
  [self use:m of:effect->_has[@"id"]];
  ApxSCNTag *(^one)(NSString *) = ^ApxSCNTag *(NSString *n) { return [kind one:n]; };
  if (one(@"diffuse")) [self fill:m.diffuse from:one(@"diffuse") effect:profile binds:instance];
  if (one(@"ambient")) [self fill:m.ambient from:one(@"ambient") effect:profile binds:instance], m.locksAmbientWithDiffuse = NO;
  if (one(@"specular")) [self fill:m.specular from:one(@"specular") effect:profile binds:instance];
  if (one(@"emission")) [self fill:m.emission from:one(@"emission") effect:profile binds:instance];
  if (one(@"reflective")) [self fill:m.reflective from:one(@"reflective") effect:profile binds:instance];
  ApxSCNTag *bump = [profile find:@"bump"] ?: [technique find:@"bump"];
  if (bump) [self fill:m.normal from:bump effect:profile binds:instance];
  float (^number)(NSString *, float) = ^float(NSString *n, float otherwise) {
    ApxSCNTag *f = [one(n) one:@"float"];
    return f ? f.words.floatValue : otherwise;
  };
  float shine = number(@"shininess", -1), clear = number(@"transparency", 1);
  if (shine >= 0) m.shininess = MIN(1000, shine);
  ApxSCNTag *through = one(@"transparent");
  if (through) {  // how the specification says it: by the alpha, or by the light that passes
    NSString *mode = through->_has[@"opaque"] ?: @"A_ONE";
    NSData *d = [[through one:@"color"] floats];
    const float *f = d.bytes;
    if ([through one:@"texture"]) [self fill:m.transparent from:through effect:profile binds:instance], m.transparency = clear;
    else if (d.length >= 12) {
      m.transparency = opaque(mode, f, d.length / 4, clear);
    }
    m.transparencyMode = [mode hasPrefix:@"RGB"] ? SCNTransparencyModeRGBZero : SCNTransparencyModeAOne;
  } else m.transparency = MAX(0, MIN(1, clear));
  if ([[effect find:@"double_sided"].words isEqual:@"1"]) m.doubleSided = YES;
  return m;
}

// ---- Geometry ----
static NSString *const ANY_MATERIAL = @"\1any";  // of a spline: lines name no material
// The curves between control points, as the specification writes them; the lines that stand for each have LINEAR_STEPS steps, or 16.
- (SCNGeometry *)spline:(ApxSCNTag *)t {
  Values at = {0}, in = {0}, out = {0}, steps = {0};
  NSArray<NSString *> *how = nil;
  for (ApxSCNTag *i in [[t one:@"control_vertices"] all:@"input"]) {
    ApxSCNTag *source = [self linked:i by:@"source" as:@"source"];
    NSString *k = i->_has[@"semantic"];
    if (!source) return [self wrong:SCNConsistencyInvalidURIError with:i says:@"An input names a source that is not there."];
    if ([k isEqual:@"POSITION"]) at = [self values:source];
    else if ([k isEqual:@"IN_TANGENT"]) in = [self values:source];
    else if ([k isEqual:@"OUT_TANGENT"]) out = [self values:source];
    else if ([k isEqual:@"LINEAR_STEPS"]) steps = [self values:source];
    else if ([k isEqual:@"INTERPOLATION"]) how = [source one:@"Name_array"].list;
  }
  if (at.parts < 2 || at.count < 2) return [self wrong:SCNConsistencyMissingElementError with:t says:@"A spline has fewer than two points."];
  BOOL closed = [@[@"true", @"1"] containsObject:t->_has[@"closed"] ?: @""];
  int n = (int)MIN(at.count, 1 << 20);
  V3 (^point)(Values, int) = ^V3(Values v, int i) {
    const float *f = v.f + (size_t)i * v.stride + v.offset;
    return (V3){f[0], f[1], v.parts > 2 ? f[2] : 0};
  };
  V3 (^around)(int) = ^V3(int i) { return point(at, closed ? (i + n) % n : MAX(0, MIN(n - 1, i))); };
  NSMutableData *points = [NSMutableData new], *lines = [NSMutableData new];
  void (^add)(V3) = ^(V3 p) { float f[3] = {p.x, p.y, p.z}; [points appendBytes:f length:12]; };
  int last = closed ? n : n - 1;
  for (int i = 0; i < last && points.length < 48 << 20; i++) {
    NSString *kind = i < (int)how.count ? how[i] : @"LINEAR";
    int next = (i + 1) % n, many = steps.count > (size_t)i ? MAX(1, MIN(256, (int)MIN(256, MAX(1, *(steps.f + (size_t)i * steps.stride + steps.offset))))) : 16;
    V3 p0 = point(at, i), p3 = point(at, next), a = p0, b = p3;  // a, b: the two points between of a Bezier curve
    BOOL tangents = (size_t)i < out.count && (size_t)next < in.count && out.parts >= at.parts && in.parts >= at.parts;
    if ([kind isEqual:@"BEZIER"] && tangents) a = point(out, i), b = point(in, next);
    else if ([kind isEqual:@"HERMITE"] && tangents) a = p0 + point(out, i) / 3, b = p3 - point(in, next) / 3;
    else if ([kind isEqual:@"CARDINAL"]) a = p0 + (p3 - around(i - 1)) / 6, b = p3 - (around(i + 2) - p0) / 6;
    else if ([kind isEqual:@"BSPLINE"]) {
      V3 before = around(i - 1), after = around(i + 2);
      a = (2 * p0 + p3) / 3, b = (p0 + 2 * p3) / 3;
      V3 from = (before + 4 * p0 + p3) / 6, to = (p0 + 4 * p3 + after) / 6;
      p0 = from, p3 = to;
    } else many = 1;
    if (!i) add(p0);
    for (int k = 1; k <= many; k++) {
      float u = (float)k / many, v = 1 - u;
      add(k == many ? p3 : v * v * v * p0 + 3 * v * v * u * a + 3 * v * u * u * b + u * u * u * p3);
    }
  }
  uint32_t count = (uint32_t)(points.length / 12);
  for (uint32_t i = 0; i + 1 < count; i++) [lines appendBytes:(uint32_t[]){i, i + 1} length:8];
  SCNGeometrySource *source = [SCNGeometrySource geometrySourceWithData:points semantic:SCNGeometrySourceSemanticVertex vectorCount:count floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:0 dataStride:12];
  return [SCNGeometry geometryWithSources:@[source] elements:@[ApxSCNElementOf(lines, SCNGeometryPrimitiveTypeLine)]];
}
- (SCNGeometry *)geometry:(NSString *)identifier {
  ApxSCNTag *t = identifier ? _ids[identifier] : nil, *mesh = [t one:@"mesh"] ?: [t one:@"convex_mesh"];
  if (![t is:@"geometry"]) return nil;
  NSString *key = [@"geometry/" stringByAppendingString:identifier];
  if (_made[key]) return _made[key];
  if (!mesh && [t one:@"spline"]) {
    SCNGeometry *g = [self spline:[t one:@"spline"]];
    if (!g) return nil;
    g.name = t->_has[@"name"] ?: identifier, _made[key] = g;
    [_symbols setObject:@[ANY_MATERIAL] forKey:g], [self enter:g as:identifier];
    return g;
  }
  if (!mesh) { apx_gap("SceneKit: surfaces that a Collada file describes by formulas (brep) are not read"); return nil; }
  // the inputs of all lists: the first list says which there are
  ApxSCNTag *vertices = [mesh one:@"vertices"];
  enum { POSITION, NORMAL, COLOR, UV0, UV1, KINDS };
  Values from[KINDS] = {0};
  ApxSCNCorners *corners = [[ApxSCNCorners alloc] initWithParts:KINDS];
  NSMutableArray<NSData *> *lists = [NSMutableArray new], *triangles = [NSMutableArray new];
  NSMutableArray<NSNumber *> *types = [NSMutableArray new];
  NSMutableArray<NSString *> *symbols = [NSMutableArray new];
  NSDictionary *kinds = @{@"POSITION" : @(POSITION), @"NORMAL" : @(NORMAL), @"COLOR" : @(COLOR), @"TEXCOORD" : @(UV0)};
  for (ApxSCNTag *list in mesh->_in) {
    NSUInteger what = [@[@"triangles", @"polylist", @"polygons", @"tristrips", @"trifans", @"lines", @"linestrips"] indexOfObject:list->_name];
    if (what == NSNotFound) continue;
    int offset[KINDS] = {-1, -1, -1, -1, -1}, step = 1, uvs = 0;
    for (ApxSCNTag *in in [list all:@"input"]) {
      int at = in->_has[@"offset"].intValue;
      if (at < 0 || at > 64) return [self wrong:SCNConsistencyInvalidArgumentError with:in says:@"An input has an offset that cannot be."];
      step = MAX(step, at + 1);
      NSArray<ApxSCNTag *> *inputs = [in->_has[@"semantic"] isEqual:@"VERTEX"] ? [vertices all:@"input"] : @[in];
      for (ApxSCNTag *i in inputs) {
        NSNumber *k = kinds[i->_has[@"semantic"] ?: @""];
        ApxSCNTag *source = [self linked:i by:@"source" as:@"source"];
        if (!k) continue;
        if (!source) return [self wrong:SCNConsistencyInvalidURIError with:i says:@"An input names a source that is not there."];
        int kind = k.intValue;
        if (kind == UV0) { if (uvs > 1) continue; kind += uvs++; }
        offset[kind] = at;
        if (!from[kind].f) from[kind] = [self values:source];
      }
    }
    if (offset[POSITION] < 0 || from[POSITION].parts < 3 || !from[POSITION].count) return [self wrong:SCNConsistencyMissingElementError with:list says:@"A list has no positions."];
    NSMutableData *out = [NSMutableData new];
    __block BOOL bad = NO;
    const int *offsets = offset;
    const Values *values = from;
    uint32_t (^corner)(const int *) = ^uint32_t(const int *p) {
      int key[KINDS];
      for (int k = 0; k < KINDS; k++) key[k] = offsets[k] < 0 ? -1 : p[offsets[k]];
      if (key[0] < 0 || (size_t)key[0] >= values[POSITION].count) { bad = YES; return 0; }
      int i = [corners add:key];
      if (i < 0) bad = YES;
      return MAX(0, i);
    };
    void (^fan)(const int *, size_t) = ^(const int *p, size_t n) {
      uint32_t t[3];
      for (size_t i = 0; i < n && !bad; i++) { t[2] = corner(p + i * step); if (i > 1) [out appendBytes:t length:12]; if (!i) t[0] = t[2]; t[1] = t[2]; }
    };
    NSArray<ApxSCNTag *> *ps = [list all:@"p"];
    if (what == 2) { NSMutableArray *more = [ps mutableCopy]; for (ApxSCNTag *h in [list all:@"ph"]) if ([h one:@"p"]) [more addObject:[h one:@"p"]]; ps = more; }  // holes are left filled
    NSData *sides = what == 1 ? [[list one:@"vcount"] integers] : nil;
    for (ApxSCNTag *pt in ps) {
      NSData *d = [pt integers];
      const int *p = d.bytes;
      size_t n = d.length / 4 / step;
      if (what == 0) for (size_t i = 0; i + 2 < n && !bad; i += 3) fan(p + i * step, 3);
      else if (what == 1) {
        size_t at = 0;
        for (size_t i = 0; i < sides.length / 4 && !bad; i++) {
          int c = ((const int *)sides.bytes)[i];
          if (c < 0 || at + c > n) { bad = YES; break; }
          fan(p + at * step, c), at += c;
        }
      } else if (what == 2 || what == 4) fan(p, n);
      else if (what == 3) for (size_t i = 0; i + 2 < n && !bad; i++) { uint32_t t[3] = {corner(p + (i + i % 2) * step), corner(p + (i + 1 - i % 2) * step), corner(p + (i + 2) * step)}; [out appendBytes:t length:12]; }
      else for (size_t i = 0; i + 1 < n && !bad; i += what == 5 ? 2 : 1) { uint32_t t[2] = {corner(p + i * step), corner(p + (i + 1) * step)}; [out appendBytes:t length:8]; }
    }
    if (bad) return [self wrong:SCNConsistencyInvalidArgumentError with:list says:@"A list has a corner that is not there."];
    if (!out.length) continue;
    [lists addObject:out], [types addObject:@(what < 5 ? SCNGeometryPrimitiveTypeTriangles : SCNGeometryPrimitiveTypeLine)], [symbols addObject:list->_has[@"material"] ?: @""];
    if (what < 5) [triangles addObject:out];
  }
  if (!lists.count) return nil;
  NSMutableArray *sources = [NSMutableArray new], *elements = [NSMutableArray new];
  NSString *const semantics[KINDS] = {SCNGeometrySourceSemanticVertex, SCNGeometrySourceSemanticNormal, SCNGeometrySourceSemanticColor, SCNGeometrySourceSemanticTexcoord, SCNGeometrySourceSemanticTexcoord};
  const int most[KINDS] = {3, 3, 4, 2, 2}, least[KINDS] = {3, 3, 3, 2, 2};
  for (int k = 0; k < KINDS; k++)
    if (from[k].f && from[k].parts >= least[k]) [sources addObject:ApxSCNGathered(corners, k, from[k].f, from[k].count, from[k].stride, from[k].offset, MIN(most[k], from[k].parts), semantics[k])];
  if (!from[NORMAL].f && [_options[SCNSceneSourceCreateNormalsIfAbsentKey] boolValue]) {
    NSMutableData *points = [NSMutableData dataWithLength:from[POSITION].count * 12];
    for (size_t i = 0; i < from[POSITION].count; i++) memcpy((float *)points.mutableBytes + i * 3, from[POSITION].f + i * from[POSITION].stride + from[POSITION].offset, 12);
    SCNGeometrySource *s = ApxSCNSmoothed(points, corners, POSITION, triangles);
    if (s) [sources addObject:s];
  }
  for (NSUInteger i = 0; i < lists.count; i++) [elements addObject:ApxSCNElementOf(lists[i], types[i].integerValue)];
  SCNGeometry *g = [SCNGeometry geometryWithSources:sources elements:elements];
  g.name = t->_has[@"name"] ?: identifier;
  [_corners setObject:corners forKey:g], [_symbols setObject:symbols forKey:g];
  _made[key] = g, [self enter:g as:identifier];
  return g;
}
- (SCNGeometry *)geometry:(SCNGeometry *)g with:(ApxSCNTag *)instance {  // with the materials that this use of it binds
  NSArray<NSString *> *symbols = [_symbols objectForKey:g];
  NSMutableArray *materials = [NSMutableArray new];
  ApxSCNTag *binds = [instance path:@"bind_material/technique_common"];
  for (NSString *s in symbols) {
    SCNMaterial *m = nil;
    for (ApxSCNTag *b in [binds all:@"instance_material"]) if ([b->_has[@"symbol"] isEqual:s] || (s == ANY_MATERIAL && !m)) m = [self material:[b link:@"target"] binds:b];
    [materials addObject:m ?: [self material:s binds:nil] ?: [SCNMaterial material]];
  }
  BOOL first = !g.materials.count || !_made[[NSString stringWithFormat:@"used/%p", g]];
  SCNGeometry *use = first ? g : [g copy];
  _made[[NSString stringWithFormat:@"used/%p", g]] = @YES;
  if (materials.count) use.materials = materials;
  if (use != g) [_corners setObject:[_corners objectForKey:g] forKey:use];
  return use;
}
// A skin or a morph, around a geometry or one another.
- (void)control:(ApxSCNTag *)controller node:(SCNNode *)node instance:(ApxSCNTag *)instance depth:(int)depth {
  ApxSCNTag *skin = [controller one:@"skin"], *morph = [controller one:@"morph"], *what = skin ?: morph;
  NSString *of = [what link:@"source"];
  if (!what || !of || depth > 4) return;
  if ([_ids[of] is:@"controller"]) [self control:_ids[of] node:node instance:instance depth:depth + 1];
  else { SCNGeometry *g = [self geometry:of]; if (g) node.geometry = [self geometry:g with:instance]; }
  SCNGeometry *g = node.geometry;
  ApxSCNCorners *corners = g ? [_corners objectForKey:g] : nil;
  if (!corners) return;
  if (morph) {
    NSMutableArray *targets = [NSMutableArray new];
    Values weights = {0};
    for (ApxSCNTag *i in [[morph one:@"targets"] all:@"input"]) {
      ApxSCNTag *s = [self linked:i by:@"source" as:@"source"];
      if ([i->_has[@"semantic"] isEqual:@"MORPH_WEIGHT"]) weights = [self values:s], [self use:node of:[s has:@"id"]], [self use:node of:[[s one:@"float_array"] has:@"id"]];
      else if ([i->_has[@"semantic"] isEqual:@"MORPH_TARGET"])
        for (NSString *n in ([s one:@"IDREF_array"] ?: [s one:@"Name_array"]).list) {
          SCNGeometry *t = [self geometry:n];
          ApxSCNCorners *own = t ? [_corners objectForKey:t] : nil;
          if (own && own->_count == corners->_count) [targets addObject:t];
          else NSLog(@"SCNSceneSource: the shape %@ does not fit what it changes", n);
        }
    }
    SCNMorpher *m = [SCNMorpher new];
    m.targets = targets, m.calculationMode = [morph->_has[@"method"] isEqual:@"RELATIVE"] ? SCNMorpherCalculationModeAdditive : SCNMorpherCalculationModeNormalized;
    for (NSUInteger i = 0; i < targets.count && i < weights.count; i++) [m setWeight:weights.f[i * weights.stride + weights.offset] forTargetAtIndex:i];
    node.morpher = m, [self enter:m as:controller->_has[@"id"]];
    return;
  }
  NSArray<NSString *> *joints = nil;
  Values inverse = {0}, weights = {0};
  BOOL names = YES;
  for (ApxSCNTag *i in [[skin one:@"joints"] all:@"input"]) {
    ApxSCNTag *s = [self linked:i by:@"source" as:@"source"];
    if ([i->_has[@"semantic"] isEqual:@"JOINT"]) names = [s one:@"Name_array"] != nil, joints = ([s one:@"Name_array"] ?: [s one:@"IDREF_array"]).list;
    else if ([i->_has[@"semantic"] isEqual:@"INV_BIND_MATRIX"]) inverse = [self values:s];
  }
  ApxSCNTag *table = [skin one:@"vertex_weights"];
  int joint = -1, weight = -1, step = 1;
  for (ApxSCNTag *i in [table all:@"input"]) {
    int at = MIN(64, MAX(0, i->_has[@"offset"].intValue));
    step = MAX(step, at + 1);
    if ([i->_has[@"semantic"] isEqual:@"JOINT"]) joint = at;
    else if ([i->_has[@"semantic"] isEqual:@"WEIGHT"]) weight = at, weights = [self values:[self linked:i by:@"source" as:@"source"]];
  }
  NSData *counts = [[table one:@"vcount"] integers], *v = [[table one:@"v"] integers];
  size_t points = counts.length / 4, at = 0, all = v.length / 4 / step;
  if (!joints.count || joint < 0 || weight < 0 || !points) return;
  // the four strongest of each point
  NSMutableData *strong = [NSMutableData dataWithLength:points * 16], *which = [NSMutableData dataWithLength:points * 16];
  for (size_t p = 0; p < points; p++) {
    float *w = (float *)strong.mutableBytes + p * 4, *k = (float *)which.mutableBytes + p * 4, sum = 0;
    int n = ((const int *)counts.bytes)[p];
    for (int i = 0; i < n && at < all; i++, at++) {
      const int *pair = (const int *)v.bytes + at * step;
      if (pair[joint] < 0 || (NSUInteger)pair[joint] >= joints.count || pair[weight] < 0 || (size_t)pair[weight] >= weights.count) continue;
      float s = weights.f[(size_t)pair[weight] * weights.stride + weights.offset];
      int low = 0;
      for (int j = 1; j < 4; j++) if (w[j] < w[low]) low = j;
      if (s > w[low]) w[low] = s, k[low] = pair[joint];
    }
    for (int j = 0; j < 4; j++) sum += w[j];
    for (int j = 0; j < 4 && sum > 0; j++) w[j] /= sum;
  }
  NSMutableArray<NSValue *> *back = [NSMutableArray new];
  for (NSUInteger i = 0; i < joints.count; i++) [back addObject:[NSValue valueWithSCNMatrix4:i < inverse.count && inverse.parts == 16 ? [self matrix:inverse.f + i * inverse.stride + inverse.offset] : SCNMatrix4Identity]];
  SCNGeometrySource *ws = ApxSCNGathered(corners, 0, strong.bytes, points, 4, 0, 4, SCNGeometrySourceSemanticBoneWeights), *ks = ApxSCNGathered(corners, 0, which.bytes, points, 4, 0, 4, SCNGeometrySourceSemanticBoneIndices);
  NSData *bind = [[skin one:@"bind_shape_matrix"] floats];
  NSString *top = [[instance one:@"skeleton"].words stringByReplacingOccurrencesOfString:@"#" withString:@""];
  NSString *identifier = controller->_has[@"id"];
  __weak SCNNode *weak = node;
  [_after addObject:^{
    NSMutableArray<SCNNode *> *bones = [NSMutableArray new];
    SCNNode *skeleton = top.length ? self->_nodesByID[top] : nil;
    for (NSString *n in joints) {
      SCNNode *b = names ? nil : self->_nodesByID[n];
      if (!b && skeleton) for (SCNNode *s in [@[skeleton] arrayByAddingObjectsFromArray:[skeleton childNodesPassingTest:^BOOL(SCNNode *c, BOOL *stop) { return YES; }]]) if (self->_nodesBySID[[NSString stringWithFormat:@"%p/%@", s, n]]) { b = s; break; }
      b = b ?: self->_nodesBySID[n] ?: self->_nodesByID[n];
      if (!b) { NSLog(@"SCNSceneSource: the bone %@ was not found", n); return; }
      [bones addObject:b];
    }
    SCNNode *n = weak;
    SCNSkinner *s = [SCNSkinner skinnerWithBaseGeometry:n.geometry bones:bones boneInverseBindTransforms:back boneWeights:ws boneIndices:ks];
    if (bind.length >= 64) s.baseGeometryBindTransform = [self matrix:bind.bytes];
    s.skeleton = skeleton ?: bones[0], n.skinner = s, [self enter:s as:identifier];
  }];
}

// ---- Nodes ----
- (SCNMatrix4)matrix:(const float *)f { return (SCNMatrix4){f[0], f[4], f[8], f[12], f[1], f[5], f[9], f[13], f[2], f[6], f[10], f[14], f[3], f[7], f[11], f[15]}; }  // rows in the file, columns here
- (M4)step:(NSString *)kind of:(const float *)f count:(size_t)n {
  M4 m = matrix_identity_float4x4;
  if ([kind isEqual:@"matrix"] && n >= 16) return M4From([self matrix:f]);
  if ([kind isEqual:@"translate"] && n >= 3) m.columns[3] = (V4){f[0], f[1], f[2], 1};
  else if ([kind isEqual:@"scale"] && n >= 3) for (int i = 0; i < 3; i++) m.columns[i][i] = f[i];
  else if ([kind isEqual:@"rotate"] && n >= 4) m = simd_matrix4x4(simd_quaternion((float)(f[3] * M_PI / 180), apx_unit((V3){f[0], f[1], f[2]}, (V3){0, 1, 0})));
  else if ([kind isEqual:@"lookat"] && n >= 9) {
    V3 eye = {f[0], f[1], f[2]}, z = apx_unit(eye - (V3){f[3], f[4], f[5]}, (V3){0, 0, 1}), x = apx_unit(simd_cross((V3){f[6], f[7], f[8]}, z), (V3){1, 0, 0}), y = simd_cross(z, x);
    m = (M4){{simd_make_float4(x, 0), simd_make_float4(y, 0), simd_make_float4(z, 0), simd_make_float4(eye, 1)}};
  } else if ([kind isEqual:@"skew"]) apx_gap("SceneKit: the skew of a Collada node is not applied");
  return m;
}
- (M4)placeOf:(ApxSCNTag *)t with:(NSData *(^)(ApxSCNTag *))values {
  M4 m = matrix_identity_float4x4;
  for (ApxSCNTag *c in t->_in) {
    if (![@[@"matrix", @"translate", @"rotate", @"scale", @"lookat", @"skew"] containsObject:c->_name]) continue;
    NSData *d = (values ? values(c) : nil) ?: [c floats];
    m = simd_mul(m, [self step:c->_name of:d.bytes count:d.length / 4]);
  }
  return m;
}
- (SCNNode *)node:(ApxSCNTag *)t depth:(int)depth {
  if (depth > MOST_DEPTH || ++_nodes > MOST_NODES) return [self wrong:SCNConsistencyInvalidCountError with:t says:@"The file has too many nodes."];
  SCNNode *n = [SCNNode node];
  NSString *identifier = t->_has[@"id"];
  n.name = t->_has[@"name"] ?: identifier, n.transform = M4To([self placeOf:t with:nil]);
  if (identifier && !_nodesByID[identifier]) _nodesByID[identifier] = n, [self enter:n as:identifier];
  if (t->_has[@"sid"]) { NSString *s = t->_has[@"sid"]; if (!_nodesBySID[s]) _nodesBySID[s] = n; _nodesBySID[[NSString stringWithFormat:@"%p/%@", n, s]] = n; }
  __block BOOL used = NO;
  SCNNode *(^holder)(void) = ^SCNNode * {  // a node has one geometry: the next one gets a node below
    if (!used) { used = YES; return n; }
    SCNNode *c = [SCNNode node];
    [n addChildNode:c];
    return c;
  };
  for (ApxSCNTag *c in t->_in) {
    if ([c->_name isEqual:@"node"]) { SCNNode *b = [self node:c depth:depth + 1]; if (b) [n addChildNode:b]; }
    else if ([c->_name isEqual:@"instance_node"]) {
      ApxSCNTag *to = [self linked:c by:@"url" as:@"node"];
      SCNNode *b = to ? [self node:to depth:depth + 1] : nil;
      if (b) [n addChildNode:b];
    } else if ([c->_name isEqual:@"instance_geometry"]) { SCNGeometry *g = [self geometry:[c link:@"url"]]; if (g) holder().geometry = [self geometry:g with:c]; }
    else if ([c->_name isEqual:@"instance_controller"]) { ApxSCNTag *to = [self linked:c by:@"url" as:@"controller"]; if (to) [self control:to node:holder() instance:c depth:0]; }
    else if ([c->_name isEqual:@"instance_light"]) n.light = [self light:[self linked:c by:@"url" as:@"light"]];
    else if ([c->_name isEqual:@"instance_camera"]) n.camera = [self camera:[self linked:c by:@"url" as:@"camera"]];
    if (_error) return nil;
  }
  return n;
}
- (SCNLight *)light:(ApxSCNTag *)t {
  ApxSCNTag *kind = [t one:@"technique_common"].first;
  if (!kind) return nil;
  SCNLight *l = [SCNLight light];
  float (^number)(NSString *, float) = ^float(NSString *n, float o) { ApxSCNTag *f = [kind one:n]; return f ? f.words.floatValue : o; };
  l.name = t->_has[@"name"] ?: t->_has[@"id"], l.type = @{@"directional" : SCNLightTypeDirectional, @"spot" : SCNLightTypeSpot, @"ambient" : SCNLightTypeAmbient}[kind->_name] ?: SCNLightTypeOmni;
  NSData *d = [[kind one:@"color"] floats];
  const float *f = d.bytes;
  if (d.length >= 12) {  // a light can be brighter than white
    float most = MAX(1, MAX(f[0], MAX(f[1], f[2])));
    l.color = [UIColor colorWithRed:f[0] / most green:f[1] / most blue:f[2] / most alpha:1], l.intensity = 1000 * most;
  }
  if ([kind->_name isEqual:@"spot"]) l.spotOuterAngle = number(@"falloff_angle", 180), l.spotInnerAngle = 0;
  [self enter:l as:t->_has[@"id"]], [self use:l of:t->_has[@"id"]];
  return l;
}
- (SCNCamera *)camera:(ApxSCNTag *)t {
  ApxSCNTag *kind = [t path:@"optics/technique_common"].first;
  if (!kind) return nil;
  SCNCamera *c = [SCNCamera camera];
  float (^number)(NSString *) = ^float(NSString *n) { ApxSCNTag *f = [kind one:n]; return f ? f.words.floatValue : 0; };
  c.name = t->_has[@"name"] ?: t->_has[@"id"];
  if ([kind->_name isEqual:@"orthographic"]) { c.usesOrthographicProjection = YES; if (number(@"ymag") > 0) c.orthographicScale = number(@"ymag"); else if (number(@"xmag") > 0) c.orthographicScale = number(@"xmag") / MAX(1e-3, number(@"aspect_ratio") ?: 1); }
  else if (number(@"yfov") > 0) c.fieldOfView = number(@"yfov");
  else if (number(@"xfov") > 0) c.fieldOfView = number(@"xfov"), c.projectionDirection = SCNCameraProjectionDirectionHorizontal;
  if (number(@"znear") > 0) c.zNear = number(@"znear");
  if (number(@"zfar") > 0) c.zFar = number(@"zfar");
  [self enter:c as:t->_has[@"id"]], [self use:c of:t->_has[@"id"]];
  return c;
}

// ---- Animations ----
// The values of a sampler at a time; with a step or Bezier curves as the specification has them.
static void sampled(Values in, Values out, Values inT, Values outT, const uint8_t *how, float t, float *to) {
  size_t n = MIN(in.count, out.count), i = 0;
  const float *(^at)(Values, size_t) = ^const float *(Values v, size_t k) { return v.f + k * v.stride + v.offset; };
  while (i + 1 < n && *at(in, i + 1) <= t) i++;
  if (i + 1 >= n || t <= *at(in, 0)) { memcpy(to, at(out, t <= *at(in, 0) ? 0 : n - 1), out.parts * 4); return; }
  float t0 = *at(in, i), t1 = *at(in, i + 1), s = t1 > t0 ? (t - t0) / (t1 - t0) : 1;
  const float *a = at(out, i), *b = at(out, i + 1);
  if (how && how[i] == 'S') { memcpy(to, a, out.parts * 4); return; }
  if (how && how[i] == 'B' && inT.count > i + 1 && outT.count > i && inT.parts >= 2 * out.parts && outT.parts >= 2 * out.parts) {
    for (int k = 0; k < out.parts; k++) {
      float x1 = at(outT, i)[k * 2], y1 = at(outT, i)[k * 2 + 1], x2 = at(inT, i + 1)[k * 2], y2 = at(inT, i + 1)[k * 2 + 1], low = 0, high = 1, u = .5f;
      for (int j = 0; j < 20; j++) { u = (low + high) / 2; float x = (1 - u) * (1 - u) * (1 - u) * t0 + 3 * (1 - u) * (1 - u) * u * x1 + 3 * (1 - u) * u * u * x2 + u * u * u * t1; if (x < t) low = u; else high = u; }
      to[k] = (1 - u) * (1 - u) * (1 - u) * a[k] + 3 * (1 - u) * (1 - u) * u * y1 + 3 * (1 - u) * u * u * y2 + u * u * u * b[k];
    }
    return;
  }
  for (int k = 0; k < out.parts; k++) to[k] = a[k] + (b[k] - a[k]) * s;
}
typedef struct { Values in, out, inT, outT; NSData *__unsafe_unretained how; ApxSCNTag *__unsafe_unretained element; int part; } Channel;
- (void)channels:(ApxSCNTag *)t into:(NSMutableDictionary<NSString *, NSMutableArray<NSArray *> *> *)byName {
  for (ApxSCNTag *c in [t all:@"animation"]) [self channels:c into:byName];
  for (ApxSCNTag *c in [t all:@"channel"]) {
    ApxSCNTag *s = [self linked:c by:@"source" as:@"sampler"];
    NSString *target = c->_has[@"target"];
    NSRange end = [target rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/("]];
    if (!s || !target || end.location == NSNotFound) continue;
    NSString *name = [target substringToIndex:end.location];
    if (!byName[name]) byName[name] = [NSMutableArray new];
    [byName[name] addObject:@[s, [target substringFromIndex:end.location + ([target characterAtIndex:end.location] == '/')]]];
  }
}
// One channel: what moves is the element that a path of scoped names leads to, and the part of it that comes last.
- (BOOL)channel:(Channel *)ch of:(ApxSCNTag *)sampler path:(NSString *)path in:(ApxSCNTag *)element keep:(NSMutableArray *)keep {
  *ch = (Channel){.part = -1};
  NSUInteger from = [path rangeOfString:@"/" options:NSBackwardsSearch].location;
  if (from == NSNotFound) from = 0;
  NSRange end = [path rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@".("] options:0 range:NSMakeRange(from, path.length - from)];
  NSString *names = end.location == NSNotFound ? path : [path substringToIndex:end.location], *rest = [path substringFromIndex:names.length];
  ApxSCNTag *to = element;
  for (NSString *sid in names.length ? [names componentsSeparatedByString:@"/"] : @[]) {
    ApxSCNTag *next = nil;
    for (ApxSCNTag *c in to->_in) if ([c->_has[@"sid"] isEqual:sid] || (!c->_has[@"sid"] && [c->_name isEqual:sid])) next = c;
    if (!next && ![element is:@"node"]) next = [to sid:sid] ?: [to find:sid];
    if (!next) return NO;
    to = next;
  }
  if (![to is:@"node"]) to = [to one:@"color"] ?: [to one:@"float"] ?: to;  // the property was named, not its value
  ch->element = to;
  for (ApxSCNTag *i in [sampler all:@"input"]) {
    ApxSCNTag *s = [self linked:i by:@"source" as:@"source"];
    NSString *k = i->_has[@"semantic"];
    if ([k isEqual:@"INPUT"]) ch->in = [self values:s];
    else if ([k isEqual:@"OUTPUT"]) ch->out = [self values:s];
    else if ([k isEqual:@"IN_TANGENT"]) ch->inT = [self values:s];
    else if ([k isEqual:@"OUT_TANGENT"]) ch->outT = [self values:s];
    else if ([k isEqual:@"INTERPOLATION"]) {
      NSMutableData *how = [NSMutableData new];
      for (NSString *w in [s one:@"Name_array"].list) { char c = [w characterAtIndex:0]; [how appendBytes:&c length:1]; }
      [keep addObject:how], ch->how = how;
    }
  }
  if (ch->how.length < ch->in.count) ch->how = nil;
  if (!ch->in.count || !ch->out.count || ch->out.parts > 16) return NO;
  NSUInteger member = [@[@".X", @".Y", @".Z", @".ANGLE", @".R", @".G", @".B", @".A"] indexOfObject:rest];
  if (member != NSNotFound) ch->part = member % 4;
  if ([rest hasPrefix:@"("]) {
    int a = 0, b = -1;
    sscanf(rest.UTF8String, "(%d)(%d)", &a, &b);
    if (a < 0 || a > 1 << 20 || b > 3) return NO;
    ch->part = b >= 0 ? b * 4 + a : a;  // a matrix: column, then row; the numbers of a row are written next to each other
  }
  return YES;
}
// The times that keys are needed at, from 0 on; with `dense` also places in between.
static NSData *moments(const Channel *ch, size_t n, BOOL dense) {
  NSMutableData *times = [NSMutableData new], *all = [NSMutableData new];
  for (size_t k = 0; k < n; k++) for (size_t i = 0; i < ch[k].in.count && i < 20000; i++) [times appendBytes:ch[k].in.f + i * ch[k].in.stride + ch[k].in.offset length:4];
  size_t count = times.length / 4;
  float *at = times.mutableBytes, last = -1;
  __block size_t made = 0;
  if (!count) return all;
  qsort_b(at, count, 4, ^int(const void *a, const void *b) { float x = *(const float *)a, y = *(const float *)b; return x < y ? -1 : x > y; });
  void (^key)(float) = ^(float time) { if (made++ < 20000) [all appendBytes:&time length:4]; };
  if (at[0] > 0) key(0), last = 0;
  for (size_t i = 0; i < count && made < 20000; i++) {
    if (at[i] <= last && i) continue;
    if (dense && i) for (float step = 1 / 30.f, x = last + step; x < at[i] - step / 2 && made < 20000; x += step) key(x);
    key(at[i]), last = at[i];
  }
  return all;
}
// The numbers of an element at a time, or nil if no channel moves it.
static NSData *moved(const Channel *ch, size_t n, ApxSCNTag *c, float time) {
  NSMutableData *d = nil;
  for (size_t i = 0; i < n; i++) {
    if (ch[i].element != c) continue;
    float v[16];
    sampled(ch[i].in, ch[i].out, ch[i].inT, ch[i].outT, ch[i].how.bytes, time, v);
    if (!d) d = [[c floats] mutableCopy];
    float *to = d.mutableBytes;
    size_t room = d.length / 4;
    if (ch[i].part < 0) memcpy(to, v, MIN(room, (size_t)ch[i].out.parts) * 4);
    else if ((size_t)ch[i].part < room) to[ch[i].part] = v[0];
  }
  return d;
}
- (void)animate:(ApxSCNTag *)t {
  NSMutableDictionary<NSString *, NSMutableArray<NSArray *> *> *byName = [NSMutableDictionary new];
  [self channels:t into:byName];
  for (NSString *name in byName) {
    ApxSCNTag *element = _ids[name];
    NSArray *owners = _nodesByID[name] ? @[_nodesByID[name]] : _uses[name];
    if (!element || !owners.count) { if (element && ![element is:@"node"]) apx_gap("SceneKit: of a Collada file only nodes, materials, lights, cameras and the weights of morphs move"); continue; }
    NSMutableData *channels = [NSMutableData new];
    NSMutableArray *keep = [NSMutableArray new];
    BOOL turns = NO;
    for (NSArray *pair in byName[name]) {
      Channel ch;
      if (![self channel:&ch of:pair[0] path:pair[1] in:element keep:keep]) continue;
      if ([ch.element is:@"rotate"] || (ch.how && memchr(ch.how.bytes, 'B', ch.how.length))) turns = YES;  // turns and curves need places in between
      [channels appendBytes:&ch length:sizeof ch];
    }
    const Channel *ch = channels.bytes;
    size_t n = channels.length / sizeof(Channel);
    NSData *times = moments(ch, n, turns);
    size_t count = times.length / 4;
    const float *at = times.bytes;
    if (!count || !n) continue;
    float end = MAX(1e-3f, at[count - 1]);
    NSMutableArray<NSNumber *> *keys = [NSMutableArray new];
    for (size_t i = 0; i < count; i++) [keys addObject:@(MAX(0, at[i]) / end)];
    __block int made = 0;
    void (^add)(NSString *, id (^)(float)) = ^(NSString *path, id (^value)(float)) {
      NSMutableArray *values = [NSMutableArray new];
      for (size_t i = 0; i < count; i++) @autoreleasepool { [values addObject:value(at[i])]; }
      CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:path];
      a.values = values, a.keyTimes = keys, a.duration = end, a.removedOnCompletion = NO;
      NSString *identifier = byName.count > 1 ? [NSString stringWithFormat:@"%@-%@", t->_has[@"id"] ?: @"animation", name] : t->_has[@"id"] ?: [name stringByAppendingString:@"-animation"];
      if (made++) identifier = [NSString stringWithFormat:@"%@-%@", identifier, path];
      [self enter:a as:identifier];
      for (id owner in owners) [self->_moves addObject:@[owner, a, identifier]];
    };
    if ([element is:@"node"]) add(@"transform", ^id(float time) { return [NSValue valueWithSCNMatrix4:M4To([self placeOf:element with:^NSData *(ApxSCNTag *c) { return moved(ch, n, c, time); }])]; });
    else if ([element is:@"effect"]) [self effect:element channels:ch count:n add:add];
    else if ([element is:@"light"] || [element is:@"camera"]) [self device:element channels:ch count:n add:add];
    else
      for (size_t i = 0; i < n; i++) {  // weights
        const Channel *one = ch + i;
        SCNMorpher *m = ((SCNNode *)owners[0]).morpher;
        if (one->element != element && ![one->element is:@"float_array"]) continue;
        if (one->part >= 0 && (NSUInteger)one->part < m.targets.count) add([NSString stringWithFormat:@"morpher.weights[%d]", one->part], ^id(float time) { float v[16]; sampled(one->in, one->out, one->inT, one->outT, one->how.bytes, time, v); return @(v[0]); });
      }
  }
}
- (void)effect:(ApxSCNTag *)effect channels:(const Channel *)ch count:(size_t)n add:(void (^)(NSString *, id (^)(float)))add {
  ApxSCNTag *technique = [effect path:@"profile_COMMON/technique"], *kind = [technique one:@"phong"] ?: [technique one:@"blinn"] ?: [technique one:@"lambert"] ?: [technique one:@"constant"];
  BOOL (^moves)(ApxSCNTag *) = ^BOOL(ApxSCNTag *c) { for (size_t i = 0; i < n && c; i++) if (ch[i].element == c) return YES; return NO; };
  for (NSString *name in @[@"diffuse", @"ambient", @"specular", @"emission", @"reflective"]) {
    ApxSCNTag *c = [[kind one:name] one:@"color"];
    if (moves(c) && [c floats].length >= 12) add([name stringByAppendingString:@".contents"], ^id(float time) { NSData *d = moved(ch, n, c, time); const float *f = d.bytes; return [UIColor colorWithRed:f[0] green:f[1] blue:f[2] alpha:d.length >= 16 ? f[3] : 1]; });
  }
  ApxSCNTag *shine = [[kind one:@"shininess"] one:@"float"], *clear = [[kind one:@"transparency"] one:@"float"], *through = [kind one:@"transparent"], *color = [through one:@"color"];
  if (moves(shine) && [shine floats].length) add(@"shininess", ^id(float time) { return @(MIN(1000, *(const float *)moved(ch, n, shine, time).bytes)); });
  if ((moves(clear) && [clear floats].length) || (moves(color) && [color floats].length >= 12))
    add(@"transparency", ^id(float time) {
      NSData *a = moved(ch, n, clear, time) ?: [clear floats], *d = moved(ch, n, color, time) ?: [color floats];
      float much = a.length ? *(const float *)a.bytes : 1;
      return @(d.length >= 12 ? opaque(through->_has[@"opaque"] ?: @"A_ONE", d.bytes, d.length / 4, much) : MAX(0, MIN(1, much)));
    });
}
- (void)device:(ApxSCNTag *)element channels:(const Channel *)ch count:(size_t)n add:(void (^)(NSString *, id (^)(float)))add {
  static NSDictionary<NSString *, NSString *> *paths;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ paths = @{@"falloff_angle" : @"spotOuterAngle", @"xfov" : @"fieldOfView", @"yfov" : @"fieldOfView", @"ymag" : @"orthographicScale", @"znear" : @"zNear", @"zfar" : @"zFar"}; });
  NSMutableSet *done = [NSMutableSet new];
  for (size_t i = 0; i < n; i++) {
    ApxSCNTag *c = ch[i].element;
    size_t numbers = [c floats].length / 4;
    if (!numbers || [done containsObject:c]) continue;
    [done addObject:c];
    if ([c is:@"color"] && numbers >= 3) {  // a light can be brighter than white
      add(@"color", ^id(float time) { const float *f = moved(ch, n, c, time).bytes; float most = MAX(1, MAX(f[0], MAX(f[1], f[2]))); return [UIColor colorWithRed:f[0] / most green:f[1] / most blue:f[2] / most alpha:1]; });
      add(@"intensity", ^id(float time) { const float *f = moved(ch, n, c, time).bytes; return @(1000 * MAX(1, MAX(f[0], MAX(f[1], f[2])))); });
    } else if (paths[c->_name]) add(paths[c->_name], ^id(float time) { return @(*(const float *)moved(ch, n, c, time).bytes); });
  }
}

- (void)describe {
  ApxSCNTag *asset = [_root one:@"asset"], *who = [asset one:@"contributor"], *unit = [asset one:@"unit"];
  if (who) {
    if ([who one:@"author"]) _about[SCNSceneSourceAssetAuthorKey] = [who one:@"author"].words;
    if ([who one:@"authoring_tool"]) _about[SCNSceneSourceAssetAuthoringToolKey] = [who one:@"authoring_tool"].words;
    NSMutableArray *all = [NSMutableArray new];
    for (ApxSCNTag *c in [asset all:@"contributor"]) {
      NSMutableDictionary *d = [NSMutableDictionary new];
      if ([c one:@"author"]) d[SCNSceneSourceAssetAuthorKey] = [c one:@"author"].words;
      if ([c one:@"authoring_tool"]) d[SCNSceneSourceAssetAuthoringToolKey] = [c one:@"authoring_tool"].words;
      [all addObject:d];
    }
    _about[SCNSceneSourceAssetContributorsKey] = all;
  }
  NSISO8601DateFormatter *f = [NSISO8601DateFormatter new];
  for (NSString *k in @[@"created", @"modified"]) {
    NSString *s = [asset one:k].words;
    if (!s.length) continue;
    if (![s hasSuffix:@"Z"] && s.length == 19) s = [s stringByAppendingString:@"Z"];
    NSDate *d = [f dateFromString:s];
    if (d) _about[[k isEqual:@"created"] ? SCNSceneSourceAssetCreatedDateKey : SCNSceneSourceAssetModifiedDateKey] = d;
  }
  float meter = [unit has:@"meter"] ? [unit has:@"meter"].floatValue : 1;
  _about[SCNSceneSourceAssetUnitKey] = @{SCNSceneSourceAssetUnitNameKey : [unit has:@"name"] ?: @"meter", SCNSceneSourceAssetUnitMeterKey : @(meter > 0 ? meter : 1)};
  NSString *up = [asset one:@"up_axis"].words;
  _about[SCNSceneSourceAssetUpAxisKey] = [up isEqual:@"Z_UP"] ? @"0.0 0.0 1.0" : [up isEqual:@"X_UP"] ? @"1.0 0.0 0.0" : @"0.0 1.0 0.0";
}
- (BOOL)read:(NSData *)data {
  _ids = [NSMutableDictionary new], _made = [NSMutableDictionary new], _numbers = [NSMutableDictionary new], _nodesByID = [NSMutableDictionary new], _nodesBySID = [NSMutableDictionary new];
  _corners = [NSMapTable strongToStrongObjectsMapTable], _symbols = [NSMapTable strongToStrongObjectsMapTable], _after = [NSMutableArray new];
  NSXMLParser *p = [[NSXMLParser alloc] initWithData:data];
  p.delegate = self;
  if (![p parse] || ![_root is:@"COLLADA"]) {
    _error = ApxSCNFailure(SCNConsistencyXMLSchemaValidationError, p.parserError.localizedDescription ?: @"The file is not a Collada document.", _root.name ?: @"COLLADA", nil, p.lineNumber);
    return NO;
  }
  [self describe];
  ApxSCNTag *shown = [self linked:[[_root one:@"scene"] one:@"instance_visual_scene"] by:@"url" as:@"visual_scene"] ?: [[_root one:@"library_visual_scenes"] one:@"visual_scene"];
  _scene = [SCNScene scene];
  for (ApxSCNTag *t in [shown all:@"node"]) {
    SCNNode *n = [self node:t depth:0];
    if (_error) return _after = nil, NO;  // its blocks hold this object
    if (n) [_scene.rootNode addChildNode:n];
  }
  for (void (^one)(void) in _after) one();
  _after = nil;
  for (ApxSCNTag *library in [_root all:@"library_animations"]) for (ApxSCNTag *t in [library all:@"animation"]) [self animate:t];
  // what the scene does not use can be asked for as well
  for (ApxSCNTag *library in [_root all:@"library_geometries"]) for (ApxSCNTag *t in [library all:@"geometry"]) if (t->_has[@"id"]) [self geometry:t->_has[@"id"]];
  for (ApxSCNTag *library in [_root all:@"library_materials"]) for (ApxSCNTag *t in [library all:@"material"]) if (t->_has[@"id"]) [self material:t->_has[@"id"] binds:nil];
  if (_error) return NO;
  [self turned];
  _root = nil, _ids = nil, _made = nil, _numbers = nil, _corners = nil, _symbols = nil;
  return YES;
}
@end

// ---- Archives of this framework ----
@interface ApxSCNArchive : ApxSCNFile
@end
@implementation ApxSCNArchive
- (BOOL)read:(NSData *)data {
  @try {
    NSError *error = nil;
    NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:&error];
    u.requiresSecureCoding = YES;
    _scene = [u decodeObjectOfClasses:[ApxSCNClasses() setByAddingObject:SCNScene.class] forKey:NSKeyedArchiveRootObjectKey];
    if (![_scene isKindOfClass:SCNScene.class]) _scene = nil;
  } @catch (NSException *e) { _scene = nil; }
  if (!_scene) return apx_gap("SceneKit: scenes that were compressed or archived by other tools are not read"), _error = ApxSCNFailure(SCNConsistencyInvalidArgumentError, @"The archive was not made by this framework.", nil, nil, 0), NO;
  _error = nil;
  [_scene.rootNode enumerateChildNodesUsingBlock:^(SCNNode *n, BOOL *stop) {
    if (n.name) [self enter:n as:n.name];
    if (n.geometry.name) [self enter:n.geometry as:n.geometry.name];
    for (SCNMaterial *m in n.geometry.materials) if (m.name) [self enter:m as:m.name];
    if (n.light.name) [self enter:n.light as:n.light.name];
    if (n.camera.name) [self enter:n.camera as:n.camera.name];
  }];
  return YES;
}
@end

@implementation SCNSceneSource {
  NSDictionary *_options;
  ApxSCNFile *_file;
}
+ (instancetype)sceneSourceWithURL:(NSURL *)url options:(NSDictionary *)options { return [[self alloc] initWithURL:url options:options]; }
+ (instancetype)sceneSourceWithData:(NSData *)data options:(NSDictionary *)options { return [[self alloc] initWithData:data options:options]; }
- (instancetype)initWithURL:(NSURL *)url options:(NSDictionary *)options {
  NSData *d = url.isFileURL ? [NSData dataWithContentsOfURL:url] : nil;
  if ((self = [self initWithData:d options:options])) _url = url;
  return self;
}
- (instancetype)initWithData:(NSData *)data options:(NSDictionary *)options {
  if (!data || !(self = [super init])) return nil;
  _data = [data copy], _options = [options copy] ?: @{};
  return self;
}
- (ApxSCNFile *)_apxFileWith:(NSDictionary *)options {
  if (_file && (!options || [options isEqual:_file->_options])) return _file;
  const uint8_t *b = _data.bytes;
  NSUInteger n = _data.length, i = 0;
  if (n > 2 && b[0] == 0xef && b[1] == 0xbb) i = 3;
  while (i < n && i < 4096 && isspace(b[i])) i++;
  NSString *end = _url.pathExtension.lowercaseString;
  Class c = nil;
  if (i < n && b[i] == '<') c = ApxSCNCollada.class;
  else if (n > 8 && !memcmp(b, "bplist00", 8)) c = ApxSCNArchive.class;
  else if ([ApxSCNLayers reads:_data]) c = ApxSCNLayers.class;
  else if ([end isEqual:@"obj"] || (!end.length && i < n && strchr("#vomgfu", b[i]))) c = ApxSCNWavefront.class;
  ApxSCNFile *f = [c ?: ApxSCNFile.class new];
  NSMutableDictionary *all = [_options mutableCopy];
  [all addEntriesFromDictionary:options ?: @{}];
  f->_url = _url, f->_options = all;
  if (!c) {
    apx_gap("SceneKit: scenes are read from .dae, .obj, .usd, .usda, .usdc, .usdz and its own .scn files");
    f->_error = ApxSCNFailure(SCNConsistencyInvalidArgumentError, [NSString stringWithFormat:@"A scene cannot be read from a file of this kind%@.", end.length ? [@": ." stringByAppendingString:end] : @""], nil, nil, 0);
  } else if (![f read:_data]) f->_scene = nil, [f->_entries removeAllObjects], [f->_moves removeAllObjects];
  return _file = f;
}
- (SCNScene *)sceneWithOptions:(NSDictionary *)options error:(NSError **)error {
  _file = nil;  // each scene is a new one
  ApxSCNFile *f = [self _apxFileWith:options];
  if (!f->_scene) { if (error) *error = f->_error; return nil; }
  NSString *policy = f->_options[SCNSceneSourceAnimationImportPolicyKey] ?: SCNSceneSourceAnimationImportPolicyPlayRepeatedly;
  for (NSArray *m in [policy isEqual:SCNSceneSourceAnimationImportPolicyDoNotPlay] ? @[] : f->_moves) {
    CAKeyframeAnimation *a = [m[1] copy];
    if ([policy isEqual:SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase]) a.usesSceneTimeBase = YES;
    else if ([policy isEqual:SCNSceneSourceAnimationImportPolicyPlay]) a.repeatCount = 1;
    else a.repeatCount = INFINITY;
    [m[0] addAnimation:a forKey:m[2]];
  }
  if (f->_moves.count) {
    double end = 0;
    for (NSArray *m in f->_moves) end = MAX(end, ((CAAnimation *)m[1]).duration);
    [f->_scene setAttribute:@0 forKey:SCNSceneStartTimeAttributeKey], [f->_scene setAttribute:@(end) forKey:SCNSceneEndTimeAttributeKey];
  }
  NSString *up = f->_about[SCNSceneSourceAssetUpAxisKey];
  float v[3] = {0, 1, 0};
  if (up && ![f->_options[SCNSceneSourceConvertToYUpKey] boolValue]) sscanf(up.UTF8String, "%f %f %f", v, v + 1, v + 2);
  [f->_scene setAttribute:[NSValue valueWithSCNVector3:SCNVector3Make(v[0], v[1], v[2])] forKey:SCNSceneUpAxisAttributeKey];
  if ([f->_options[SCNSceneSourceFlattenSceneKey] boolValue]) {
    SCNNode *flat = [f->_scene.rootNode flattenedClone];
    for (SCNNode *n in f->_scene.rootNode.childNodes) if (!n.camera && !n.light) [n removeFromParentNode];
    [f->_scene.rootNode addChildNode:flat];
  }
  return f->_scene;
}
- (SCNScene *)sceneWithOptions:(NSDictionary *)options statusHandler:(SCNSceneSourceStatusHandler)handler {
  BOOL stop = NO;
  NSError *error = nil;
  if (handler) handler(0, SCNSceneSourceStatusParsing, nil, &stop);
  if (stop) return nil;
  SCNScene *s = [self sceneWithOptions:options error:&error];
  if (handler) handler(1, s ? SCNSceneSourceStatusComplete : SCNSceneSourceStatusError, error, &stop);
  return s;
}
- (NSArray<NSString *> *)identifiersOfEntriesWithClass:(Class)c {
  NSMutableArray *a = [NSMutableArray new];
  for (NSArray *e in [self _apxFileWith:nil]->_entries) if ([e[1] isKindOfClass:c]) [a addObject:e[0]];
  return a;
}
- (id)entryWithIdentifier:(NSString *)uid withClass:(Class)c {
  for (NSArray *e in [self _apxFileWith:nil]->_entries) if ([e[0] isEqual:uid] && [e[1] isKindOfClass:c]) return e[1];
  return nil;
}
- (NSArray *)entriesPassingTest:(BOOL (^)(id, NSString *, BOOL *))test {
  NSMutableArray *a = [NSMutableArray new];
  BOOL stop = NO;
  for (NSArray *e in [self _apxFileWith:nil]->_entries) {
    if (test && test(e[1], e[0], &stop)) [a addObject:e[1]];
    if (stop) break;
  }
  return a;
}
- (id)propertyForKey:(NSString *)key { return key ? [self _apxFileWith:nil]->_about[key] : nil; }
@end
