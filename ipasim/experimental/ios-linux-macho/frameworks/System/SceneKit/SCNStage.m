// Scenes from OpenUSD: .usda, .usdc, .usd, and the packages .usdz. Stage.c reads each layer; here the layers become one scene. By the public specifications of OpenUSD
// (openusd.org and aousd.org): the core for how layers refer to one another, UsdGeom, UsdShade with UsdPreviewSurface, UsdSkel and UsdLux for what the parts mean.
// Not read, and said so once: patches, tetrahedra and volumes, splines as animations, MaterialX.
#import "Files_Private.h"
#import "Stage.h"
#include "Curves.h"
enum { MOST_SITES = 500000, MOST_ARCS = 24, MOST_CORNERS = 30000000, MOST_UNDER = 1000, MOST_KEYS = 3000000, MOST_BONED = 30000000 };

static NSString *text(const char *s) { return [NSString stringWithUTF8String:s ?: ""] ?: [NSString stringWithCString:s encoding:NSISOLatin1StringEncoding] ?: @""; }
static NSString *straight(NSString *path) {  // without . and ..
  NSMutableArray<NSString *> *to = [NSMutableArray new];
  for (NSString *p in [path componentsSeparatedByString:@"/"]) {
    if (!p.length || [p isEqual:@"."]) continue;
    if ([p isEqual:@".."] && to.count && ![to.lastObject isEqual:@".."]) [to removeLastObject];
    else [to addObject:p];
  }
  return [[path hasPrefix:@"/"] ? @"/" : @"" stringByAppendingString:[to componentsJoinedByString:@"/"]];
}

// ---- Layers ----
@interface ApxSCNSheet : NSObject {  // a layer, with the ones that lie under it
 @public
  ApxLayer *_layer;
  NSData *_data;
  NSString *_folder;               // of the file, from that of the scene on; or within the package
  NSDictionary<NSString *, NSData *> *_package;  // the files of the package that it is in
  NSMutableArray<NSArray *> *_under;  // of a sheet, an offset and a scale; the strongest first
}
@end
@implementation ApxSCNSheet
- (void)dealloc { apx_layer_free(_layer); }
@end
@interface ApxSCNRoad : NSObject {  // from the names of a layer that another one refers to, to the names of that one
 @public
  __unsafe_unretained ApxSCNSheet *_sheet;  // the one referred to
  NSString *_from, *_to;
  BOOL _inside;  // both are the same layer: other names stay
  ApxSCNRoad *_next;
}
@end
@implementation ApxSCNRoad
@end
@interface ApxSCNSite : NSObject {  // one part of one layer that says something about a prim
 @public
  ApxSCNSheet *_sheet, *_stack;  // the layer, and the one on top of it
  const ApxSpec *_spec;
  ApxSCNRoad *_road;
  double _offset, _scale;  // of times
}
@end
@implementation ApxSCNSite
- (const ApxDatum *)field:(const char *)name { return apx_field(_sheet->_layer, _spec, name); }
- (NSString *)path {  // in its layer
  NSString *s = @"";
  for (const ApxSpec *p = _spec; p && p->parent; p = p->parent) if (p->kind == APX_PRIM) s = [NSString stringWithFormat:@"/%@%@", text(p->name), s];
  return s;
}
- (NSString *)outward:(NSString *)path {  // the name that a path of this layer has in the scene; nil if it has none there
  if (![path hasPrefix:@"/"]) path = straight([[self path] stringByAppendingFormat:@"/%@", path]);
  for (ApxSCNRoad *r = _road; r; r = r->_next) {
    if ([path isEqual:r->_from]) path = r->_to;
    else if ([path hasPrefix:r->_from] && path.length > r->_from.length && ([path characterAtIndex:r->_from.length] == '/' || [path characterAtIndex:r->_from.length] == '.')) path = [r->_to stringByAppendingString:[path substringFromIndex:r->_from.length]];
    else if (!r->_inside) return nil;
  }
  return path;
}
@end
@interface ApxSCNPrim : NSObject {
 @public
  NSString *_name, *_path;
  NSArray<ApxSCNSite *> *_sites;  // the strongest first
  NSMutableDictionary<NSString *, ApxSCNPrim *> *_known;
  __unsafe_unretained ApxSCNPrim *_above;
}
@end
@implementation ApxSCNPrim
- (const ApxDatum *)field:(const char *)name {
  for (ApxSCNSite *s in _sites) { const ApxDatum *d = [s field:name]; if (d) return d->kind == APX_BLOCK ? NULL : d; }
  return NULL;
}
- (NSString *)word:(const char *)name { const ApxDatum *d = [self field:name]; return d && d->kind == APX_WORDS && d->count ? text(d->words[0]) : nil; }
- (NSString *)type { return [self word:"typeName"] ?: @""; }
- (const ApxDatum *)note:(const char *)what of:(NSString *)property {  // what is said about a property
  for (ApxSCNSite *s in _sites) {
    const ApxDatum *d = apx_field(s->_sheet->_layer, apx_child(s->_sheet->_layer, s->_spec, APX_PROPERTY, property.UTF8String), what);
    if (d) return d;
  }
  return NULL;
}
- (NSArray<NSString *> *)paths:(const char *)field of:(NSString *)property {  // what a relationship or a connection names, in the scene
  for (ApxSCNSite *s in _sites) {
    const ApxDatum *d = apx_field(s->_sheet->_layer, apx_child(s->_sheet->_layer, s->_spec, APX_PROPERTY, property.UTF8String), field);
    if (!d) continue;
    NSMutableArray *a = [NSMutableArray new];
    for (uint32_t i = 0; d->kind == APX_WORDS && i < d->count; i++) { NSString *p = [s outward:text(d->words[i])]; if (p) [a addObject:p]; }
    return a;
  }
  return @[];
}
- (NSArray<NSString *> *)propertiesFrom:(const char *)prefix {
  NSMutableOrderedSet *all = [NSMutableOrderedSet new];
  for (ApxSCNSite *s in _sites) for (const ApxSpec *c = s->_spec->first; c; c = c->next) if (c->kind == APX_PROPERTY && !strncmp(c->name, prefix, strlen(prefix))) [all addObject:text(c->name)];
  return all.array;
}
- (NSArray<NSString *> *)targets:(NSString *)property { return [self paths:"targetPaths" of:property]; }
// The strongest that says something about a property: its samples, or what it is at all times.
- (ApxSCNSite *)says:(NSString *)property samples:(const ApxDatum **)samples plain:(const ApxDatum **)plain {
  const char *name = property.UTF8String;
  *samples = *plain = NULL;
  for (ApxSCNSite *s in _sites) {
    const ApxSpec *p = apx_child(s->_sheet->_layer, s->_spec, APX_PROPERTY, name);
    if (!p) continue;
    const ApxDatum *t = apx_field(s->_sheet->_layer, p, "timeSamples"), *d = apx_field(s->_sheet->_layer, p, "default");
    if (t && t->kind == APX_SAMPLES && t->count) *samples = t;
    if (*samples) return *plain = d, s;
    if (d && d->kind == APX_BLOCK) return nil;
    *plain = d;
    if (d) return s;
    for (const ApxField *f = p->fields; f; f = f->next) if (!strcmp(f->name, "spline")) apx_gap("SceneKit: splines of OpenUSD files do not animate");
  }
  return nil;
}
@end
typedef struct { const double *n; const char *const *words; uint32_t count, sides; } Said;  // numbers or words: count of them, with `sides` numbers each

@implementation ApxSCNLayers {
  NSMutableDictionary<NSString *, ApxSCNSheet *> *_sheets;
  NSMutableDictionary<NSString *, NSDictionary<NSString *, NSData *> *> *_packages;
  NSMutableDictionary<NSString *, id> *_made;       // geometries, materials and pictures
  NSMutableDictionary<NSString *, SCNNode *> *_placed;
  NSMutableArray<NSArray *> *_skins;                // of a prim, its node and its corners, until there are bones
  NSMutableArray<NSMutableData *> *_numbers;        // that were made between two samples
  ApxSCNSheet *_top;
  ApxSCNPrim *_root;
  int _count, _arcs, _logged;
  long _keys, _boned;  // samples that were looked at and keys that were made; points that were given bones
  double _start, _rate, _now, _end;
  NSMutableArray<SCNNode *> *_free;                 // that leave the place of their parents
  int _within;                                      // prototypes of an instancer
}
+ (BOOL)reads:(NSData *)data {
  const uint8_t *b = data.bytes, *file;
  size_t n = data.length, at = 0, length, count;
  const char *name;
  if ((n > 8 && !memcmp(b, "PXR-USDC", 8)) || (n > 5 && !memcmp(b, "#usda", 5))) return YES;
  return apx_package_next(b, n, &at, &name, &length, &file, &count) && ((count > 8 && !memcmp(file, "PXR-USDC", 8)) || (count > 5 && !memcmp(file, "#usda", 5)));
}

- (void)dealloc { [self close]; }
- (void)close {  // layers that lie under each other would hold each other
  for (ApxSCNSheet *s in _sheets.allValues) if ([s isKindOfClass:ApxSCNSheet.class]) [s->_under removeAllObjects];
  _sheets = nil, _packages = nil, _made = nil, _placed = nil, _skins = nil, _free = nil, _numbers = nil, _top = nil, _root = nil;
}
- (void)log:(NSString *)what { if (_logged++ < 100) NSLog(@"SCNSceneSource: %@", what); }  // a file can be wrong a million times
- (ApxSCNSheet *)known:(NSString *)key { id s = _sheets[key]; return [s isKindOfClass:ApxSCNSheet.class] ? s : nil; }

// ---- Files ----
- (NSDictionary<NSString *, NSData *> *)unpacked:(NSData *)data first:(NSString **)first {
  NSMutableDictionary *files = [NSMutableDictionary new];
  const char *name;
  const uint8_t *bytes;
  size_t at = 0, length, count;
  while (apx_package_next(data.bytes, data.length, &at, &name, &length, &bytes, &count) && files.count < MOST_NODES) {
    NSString *n = [[NSString alloc] initWithBytes:name length:length encoding:NSUTF8StringEncoding];
    if (!n || [n hasSuffix:@"/"]) continue;
    n = straight(n);
    if (first && !*first) *first = n;
    if (!files[n]) files[n] = [[NSData alloc] initWithBytesNoCopy:(void *)bytes length:count deallocator:^(void *b, NSUInteger l) { (void)data; }];
  }
  return files;
}
// The file that a layer names: its bytes and, if it is in a package, that; or its place on the disk.
- (id)named:(NSString *)name from:(ApxSCNSheet *)sheet package:(NSDictionary **)package folder:(NSString **)folder {
  NSString *inner = nil;
  NSUInteger open = [name rangeOfString:@"["].location;
  if (open != NSNotFound && [name hasSuffix:@"]"]) inner = [name substringWithRange:NSMakeRange(open + 1, name.length - open - 2)], name = [name substringToIndex:open];
  NSString *place = straight([name hasPrefix:@"/"] || !sheet->_folder.length ? name : [sheet->_folder stringByAppendingFormat:@"/%@", name]);
  id found = nil;
  NSDictionary *in = nil;
  if (sheet->_package) { in = sheet->_package; if (!(found = in[place])) found = in[place = straight(name)]; }
  else found = [self place:place];
  if (!found) return nil;
  if (inner) {
    NSData *d = [found isKindOfClass:NSURL.class] ? [NSData dataWithContentsOfURL:found options:NSDataReadingMappedIfSafe error:NULL] : found;
    NSString *key = [NSString stringWithFormat:@"%p/%@", in, place];
    in = _packages[key] ?: (d ? [self unpacked:d first:NULL] : nil);
    if (in) _packages[key] = in;
    found = in[place = straight(inner)];
  }
  if (package) *package = in;
  if (folder) *folder = place.stringByDeletingLastPathComponent;
  return found;
}
- (ApxSCNSheet *)sheet:(NSData *)data folder:(NSString *)folder package:(NSDictionary *)package key:(NSString *)key depth:(int)depth {
  if (_sheets[key]) return [self known:key];  // or one that could not be read
  char why[160] = "there is nothing in it";
  ApxLayer *l = data.length ? apx_layer_new(data.bytes, data.length, why) : NULL;
  if (!l) {
    [self log:[NSString stringWithFormat:@"the layer %@ cannot be read: %s", _top ? key : @"of the scene", why]];
    _sheets[key] = (id)NSNull.null;
    if (!_top) _error = ApxSCNFailure(SCNConsistencyInvalidArgumentError, [NSString stringWithFormat:@"The file cannot be read: %s.", why], nil, nil, 0);
    return nil;
  }
  ApxSCNSheet *s = [ApxSCNSheet new];
  s->_layer = l, s->_data = data, s->_folder = folder, s->_package = package, s->_under = [NSMutableArray new], _sheets[key] = s;
  if (!_top) _top = s;
  const ApxSpec *root = apx_layer_root(l);
  const ApxDatum *under = apx_field(l, root, "subLayers"), *times = apx_field(l, root, "subLayerOffsets");
  BOOL arcs = under && under->kind == APX_ARCS;
  for (uint32_t i = 0; under && (arcs || under->kind == APX_WORDS) && i < under->count && depth < 8 && s->_under.count < MOST_UNDER; i++) {
    ApxSCNSheet *u = [self open:text(arcs ? under->arcs[i].file : under->words[i]) from:s depth:depth + 1];
    double offset = arcs ? under->arcs[i].offset : 0, scale = arcs ? under->arcs[i].scale : 1;
    if (times && times->kind == APX_NUMBERS && times->sides == 2 && i < times->count) offset = times->numbers[i * 2], scale = times->numbers[i * 2 + 1];
    if (u) [s->_under addObject:@[u, @(offset), @(scale)]];
  }
  return s;
}
- (ApxSCNSheet *)open:(NSString *)name from:(ApxSCNSheet *)sheet depth:(int)depth {
  NSDictionary *package = nil;
  NSString *folder = nil;
  id found = [self named:name from:sheet package:&package folder:&folder];
  if (!found) { [self log:[NSString stringWithFormat:@"the layer %@ was not found", name]]; return nil; }
  NSString *key = package ? [NSString stringWithFormat:@"%p/%@/%@", package, folder, name.lastPathComponent] : [found path];
  if (_sheets[key]) return [self known:key];
  NSData *d = [found isKindOfClass:NSURL.class] ? [NSData dataWithContentsOfURL:found options:NSDataReadingMappedIfSafe error:NULL] : found;
  if (d.length > 4 && !memcmp(d.bytes, "PK\3\4", 4)) {  // a whole package: its first file
    NSString *first = nil;
    package = [self unpacked:d first:&first];
    if (!first) return _sheets[key] = (id)NSNull.null, nil;
    d = package[first], folder = first.stringByDeletingLastPathComponent, _packages[key] = package;
  }
  return [self sheet:d folder:folder package:package key:key depth:depth];
}

// ---- How layers make one scene ----
// What says something about a prim, the strongest first: the layer itself, what it inherits, its variants, what it refers to, its payload, and what it is a kind of.
- (void)add:(ApxSCNSite *)s to:(NSMutableArray<ApxSCNSite *> *)all chosen:(NSMutableDictionary<NSString *, NSString *> *)chosen {
  if (++_count > MOST_SITES) return;
  [all addObject:s];
  ApxLayer *l = s->_sheet->_layer;
  const ApxDatum *choices = [s field:"variantSelection"] ?: [s field:"variants"];
  if (choices && choices->kind == APX_FIELDS)
    for (const ApxField *f = choices->fields; f; f = f->next) {
      const ApxDatum *d = apx_said(l, f);
      if (d && d->kind == APX_WORDS && d->count && !chosen[text(f->name)]) chosen[text(f->name)] = text(d->words[0]);
    }
  [self arcs:[s field:"inheritPaths"] ?: [s field:"inherits"] of:s to:all chosen:chosen];
  for (const ApxSpec *set = s->_spec->first; set; set = set->next) {
    NSString *choice = set->kind == APX_CHOICES ? chosen[text(set->name)] : nil;
    const ApxSpec *is = choice ? apx_child(l, set, APX_CHOICE, choice.UTF8String) : NULL;
    if (!is) continue;
    ApxSCNSite *v = [ApxSCNSite new];
    v->_sheet = s->_sheet, v->_stack = s->_stack, v->_spec = is, v->_road = s->_road, v->_offset = s->_offset, v->_scale = s->_scale;
    [self add:v to:all chosen:chosen];
  }
  [self arcs:[s field:"references"] of:s to:all chosen:chosen];
  [self arcs:[s field:"payload"] of:s to:all chosen:chosen];
  [self arcs:[s field:"specializes"] of:s to:all chosen:chosen];
}
- (void)arcs:(const ApxDatum *)d of:(ApxSCNSite *)s to:(NSMutableArray<ApxSCNSite *> *)all chosen:(NSMutableDictionary<NSString *, NSString *> *)chosen {
  if (!d || (d->kind != APX_ARCS && d->kind != APX_WORDS) || _arcs >= MOST_ARCS) return;
  for (uint32_t i = 0; i < d->count && ++_count <= MOST_SITES; i++) {
    ApxArc a = d->kind == APX_ARCS ? d->arcs[i] : (ApxArc){"", d->words[i], 0, 1};
    BOOL inside = !a.file[0];
    ApxSCNSheet *to = inside ? s->_stack : [self open:text(a.file) from:s->_sheet depth:0];
    if (!to) continue;
    NSString *path = text(a.path);
    if (!path.length || [path isEqual:@"/"]) {
      const ApxDatum *first = apx_field(to->_layer, apx_layer_root(to->_layer), "defaultPrim");
      path = first && first->kind == APX_WORDS && first->count ? text(first->words[0]) : nil;
      if (!path.length) { [self log:[NSString stringWithFormat:@"%s does not say which of its prims is meant", a.file]]; continue; }
      if (![path hasPrefix:@"/"]) path = [@"/" stringByAppendingString:path];
    } else if (![path hasPrefix:@"/"]) path = straight([[s path] stringByAppendingFormat:@"/%@", path]);
    // What refers to itself, or to what it is in, would never end.
    BOOL again = NO;
    for (ApxSCNRoad *r = s->_road; r && !again; r = r->_next) again = r->_sheet == to && [r->_from isEqual:path];
    if (again || (inside && [[[s path] stringByAppendingString:@"/"] hasPrefix:[path stringByAppendingString:@"/"]])) { [self log:[NSString stringWithFormat:@"%@ refers to itself", [s path]]]; continue; }
    ApxSCNRoad *road = [ApxSCNRoad new];
    road->_sheet = to, road->_from = path, road->_to = [s path], road->_inside = inside, road->_next = s->_road;
    _arcs++;
    NSArray<ApxSCNSite *> *sites = [self topOf:to road:road offset:s->_offset + s->_scale * a.offset scale:s->_scale * a.scale];
    NSArray<NSString *> *names = [[path substringFromIndex:1] componentsSeparatedByString:@"/"];
    for (NSUInteger k = 0; k < names.count && k < MOST_DEPTH; k++) sites = [self child:names[k] of:sites chosen:k + 1 == names.count ? chosen : nil];
    [all addObjectsFromArray:sites];
    _arcs--;
  }
}
- (NSArray<ApxSCNSite *> *)topOf:(ApxSCNSheet *)sheet road:(ApxSCNRoad *)road offset:(double)offset scale:(double)scale {
  NSMutableArray *all = [NSMutableArray new];
  [self stack:sheet on:sheet road:road offset:offset scale:scale to:all depth:0];
  return all;
}
- (void)stack:(ApxSCNSheet *)sheet on:(ApxSCNSheet *)top road:(ApxSCNRoad *)road offset:(double)offset scale:(double)scale to:(NSMutableArray *)all depth:(int)depth {
  if (depth > 8 || all.count > MOST_UNDER) return;
  ApxSCNSite *s = [ApxSCNSite new];
  s->_sheet = sheet, s->_stack = top, s->_spec = apx_layer_root(sheet->_layer), s->_road = road, s->_offset = offset, s->_scale = scale;
  [all addObject:s];
  for (NSArray *u in sheet->_under) [self stack:u[0] on:top road:road offset:offset + scale * [u[1] doubleValue] scale:scale * [u[2] doubleValue] to:all depth:depth + 1];
}
- (NSArray<ApxSCNSite *> *)child:(NSString *)name of:(NSArray<ApxSCNSite *> *)sites chosen:(NSMutableDictionary *)chosen {
  NSMutableArray *all = [NSMutableArray new];
  if (!chosen) chosen = [NSMutableDictionary new];
  for (ApxSCNSite *s in sites) {
    const ApxSpec *is = apx_child(s->_sheet->_layer, s->_spec, APX_PRIM, name.UTF8String);
    if (!is) continue;
    ApxSCNSite *c = [ApxSCNSite new];
    c->_sheet = s->_sheet, c->_stack = s->_stack, c->_spec = is, c->_road = s->_road, c->_offset = s->_offset, c->_scale = s->_scale;
    [self add:c to:all chosen:chosen];
  }
  return all;
}
- (ApxSCNPrim *)child:(NSString *)name in:(ApxSCNPrim *)p {
  if (!p) return nil;
  ApxSCNPrim *c = p->_known[name];
  if (c) return c;
  NSArray *sites = [self child:name of:p->_sites chosen:nil];
  if (!sites.count) return nil;
  c = [ApxSCNPrim new], c->_name = name, c->_path = [p->_path stringByAppendingFormat:@"/%@", name], c->_sites = sites, c->_known = [NSMutableDictionary new], c->_above = p;
  return p->_known[name] = c;
}
- (NSArray<NSString *> *)namesIn:(ApxSCNPrim *)p {  // of its children: in the order of the weakest layer, then what the others add
  NSMutableOrderedSet<NSString *> *all = [NSMutableOrderedSet new];
  for (ApxSCNSite *s in p->_sites.reverseObjectEnumerator) {
    const ApxDatum *order = [s field:"primChildren"];  // a binary file keeps it by itself
    for (uint32_t i = 0; order && order->kind == APX_WORDS && i < order->count; i++) if (apx_child(s->_sheet->_layer, s->_spec, APX_PRIM, order->words[i])) [all addObject:text(order->words[i])];
    for (const ApxSpec *c = s->_spec->first; c; c = c->next) if (c->kind == APX_PRIM) [all addObject:text(c->name)];
  }
  return all.array;
}
- (ApxSCNPrim *)at:(NSString *)path {  // of the scene; the name of a property is left out
  NSUInteger dot = [path rangeOfString:@"."].location;
  if (dot != NSNotFound) path = [path substringToIndex:dot];
  ApxSCNPrim *p = _root;
  int depth = 0;
  for (NSString *n in [path componentsSeparatedByString:@"/"]) if (n.length && !(p = ++depth > 200 ? nil : [self child:n in:p])) return nil;
  return p;
}
- (BOOL)defines:(ApxSCNPrim *)p {  // not only something about it, nor a class for others
  const ApxDatum *active = [p field:"active"];
  if (active && active->kind == APX_NUMBERS && active->count && !active->numbers[0]) return NO;
  for (ApxSCNSite *s in p->_sites) {
    const ApxDatum *d = [s field:"specifier"];
    if (d && d->kind == APX_NUMBERS && d->count && d->numbers[0] != 1) return d->numbers[0] == 0;
  }
  return NO;
}

// ---- Values ----
- (Said)what:(NSString *)name of:(ApxSCNPrim *)p at:(double)time {  // time: in seconds from the start of the scene
  const ApxDatum *samples, *d;
  ApxSCNSite *s = [p says:name samples:&samples plain:&d];
  if (!s) return (Said){0};
  ApxLayer *l = s->_sheet->_layer;
  if (samples) {
    double at = (_start + time * _rate - s->_offset) / (s->_scale ?: 1);
    const double *t = samples->samples.times;
    uint32_t i = 0;
    for (uint32_t low = 0, high = samples->count; low < high;) { uint32_t m = (low + high) / 2; if (t[m] <= at) i = m, low = m + 1; else high = m; }
    const ApxDatum *a = apx_sample(l, samples, i), *b = i + 1 < samples->count && t[i] < at ? apx_sample(l, samples, i + 1) : NULL;
    if (a && b && a->kind == APX_NUMBERS && b->kind == APX_NUMBERS && a->count == b->count && a->sides == b->sides) {  // in between: all but words change evenly
      size_t n = (size_t)a->count * a->sides;
      double k = (at - t[i]) / (t[i + 1] - t[i]);
      NSMutableData *mixed = [NSMutableData dataWithLength:n * sizeof(double) + 1];
      double *to = mixed.mutableBytes;
      const ApxDatum *type = a->sides == 4 ? [p note:"typeName" of:name] : NULL;
      BOOL turns = type && type->kind == APX_WORDS && type->count && !strncmp(type->words[0], "quat", 4);
      for (size_t j = 0; j < n; j += a->sides) {
        double sign = 1;
        if (turns) sign = a->numbers[j] * b->numbers[j] + a->numbers[j + 1] * b->numbers[j + 1] + a->numbers[j + 2] * b->numbers[j + 2] + a->numbers[j + 3] * b->numbers[j + 3] < 0 ? -1 : 1;
        for (int e = 0; e < a->sides; e++) to[j + e] = a->numbers[j + e] * (1 - k) + b->numbers[j + e] * k * sign;
      }
      if (_numbers.count > 64) [_numbers removeObjectAtIndex:0];
      [_numbers addObject:mixed];
      return (Said){to, NULL, a->count, a->sides};
    }
    d = a;
  }
  if (!d || (d->kind != APX_NUMBERS && d->kind != APX_WORDS)) return (Said){0};
  return d->kind == APX_NUMBERS ? (Said){d->numbers, NULL, d->count, d->sides} : (Said){NULL, d->words, d->count, 1};
}
- (Said)what:(NSString *)name of:(ApxSCNPrim *)p { return [self what:name of:p at:_now]; }
- (double)number:(NSString *)name of:(ApxSCNPrim *)p or:(double)otherwise {
  Said s = [self what:name of:p];
  return s.n && s.count && isfinite(s.n[0]) ? s.n[0] : otherwise;
}
- (NSString *)word:(NSString *)name of:(ApxSCNPrim *)p { Said s = [self what:name of:p]; return s.words && s.count ? text(s.words[0]) : nil; }
- (NSData *)floats:(Said)s sides:(int)sides {  // at least so many numbers each
  if (!s.n || (int)s.sides < sides) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:(size_t)s.count * sides * 4];
  float *to = d.mutableBytes;
  for (uint32_t i = 0; i < s.count; i++) for (int k = 0; k < sides; k++) *to++ = (float)s.n[(size_t)i * s.sides + k];
  return d;
}
- (void)times:(NSString *)name of:(ApxSCNPrim *)p to:(NSMutableIndexSet *)all {  // of its samples, as milliseconds from the start
  const ApxDatum *samples, *d;
  ApxSCNSite *s = [p says:name samples:&samples plain:&d];
  for (uint32_t i = 0; s && samples && samples->count > 1 && i < samples->count && all.count < 20000 && ++_keys < MOST_KEYS; i++) {
    double t = (samples->samples.times[i] * s->_scale + s->_offset - _start) / _rate * 1000;
    if (t >= 0 && t < 1e9) [all addIndex:(NSUInteger)lround(t)];
  }
}

// ---- Places ----
static NSString *const RESET = @"!resetXformStack!";
- (M4)place:(ApxSCNPrim *)p at:(double)time turns:(BOOL *)turns {
  M4 m = matrix_identity_float4x4;
  Said order = [self what:@"xformOpOrder" of:p at:time];
  for (uint32_t i = 0; order.words && i < order.count && i < 256; i++) {
    NSString *op = text(order.words[i]);
    if ([op isEqual:RESET]) { m = matrix_identity_float4x4; continue; }  // see _free
    BOOL back = [op hasPrefix:@"!invert!"];
    if (back) op = [op substringFromIndex:8];
    NSArray<NSString *> *parts = [op componentsSeparatedByString:@":"];
    NSString *kind = parts.count > 1 ? parts[1] : @"";
    Said v = [self what:op of:p at:time];
    if (!v.n || !v.count) continue;
    M4 s = matrix_identity_float4x4;
    if ([kind isEqual:@"transform"] && v.sides == 16) for (int c = 0; c < 4; c++) s.columns[c] = (V4){v.n[c * 4], v.n[c * 4 + 1], v.n[c * 4 + 2], v.n[c * 4 + 3]};  // a point is a row there, so its rows are the columns here
    else if ([kind isEqual:@"translate"] && v.sides == 3) s.columns[3] = (V4){v.n[0], v.n[1], v.n[2], 1};
    else if ([kind isEqual:@"scale"] && v.sides == 3) for (int c = 0; c < 3; c++) s.columns[c][c] = v.n[c];
    else if ([kind isEqual:@"orient"] && v.sides == 4) { simd_quatf q = simd_quaternion((float)v.n[0], (float)v.n[1], (float)v.n[2], (float)v.n[3]); if (simd_length(q.vector) > 1e-6f) s = simd_matrix4x4(simd_normalize(q)); if (turns) *turns = YES; }
    else if ([kind hasPrefix:@"rotate"] && kind.length <= 9) {  // the first of its letters turns first
      NSString *axes = [kind substringFromIndex:6];
      for (NSUInteger k = 0; k < axes.length && k < v.sides; k++) {
        int axis = [axes characterAtIndex:k] - 'X';
        if (axis < 0 || axis > 2) continue;
        V3 a = {axis == 0, axis == 1, axis == 2};
        s = simd_mul(simd_matrix4x4(simd_quaternion((float)(v.n[axes.length == 1 ? 0 : axis] * M_PI / 180), a)), s);
      }
      if (turns) *turns = YES;
    }
    m = simd_mul(m, back ? simd_inverse(s) : s);
  }
  return m;
}
- (void)move:(SCNNode *)node as:(NSString *)name times:(NSMutableIndexSet *)times turns:(BOOL)turns with:(M4 (^)(double))place {
  [self move:node key:@"transform" as:name times:times turns:turns with:^id(double t) { return [NSValue valueWithSCNMatrix4:M4To(place(t))]; }];
}
- (void)move:(SCNNode *)node key:(NSString *)path as:(NSString *)name times:(NSMutableIndexSet *)times turns:(BOOL)turns with:(id (^)(double))value {  // turns: places in between are needed
  if (_keys + (long)MAX(2, times.count) * 4 > MOST_KEYS) { apx_gap("SceneKit: a file of OpenUSD moves too much: some of it stands still"); return; }
  if (times.count < 2) return;
  NSMutableArray<NSNumber *> *keys = [NSMutableArray new];
  NSMutableArray *values = [NSMutableArray new];
  double end = MAX(_end, times.lastIndex / 1000.0), last = -1;
  [times addIndex:0];
  for (NSUInteger i = times.firstIndex; i != NSNotFound && values.count < 20000; i = [times indexGreaterThanIndex:i]) {
    double t = i / 1000.0;
    if (turns && last >= 0) for (double x = last + 1 / 30.0; x < t - 1 / 60.0 && values.count < 20000 && _keys + (long)values.count * 4 < MOST_KEYS; x += 1 / 30.0) [keys addObject:@(x / end)], [values addObject:value(x)];
    [keys addObject:@(t / end)], [values addObject:value(t)], last = t;
  }
  _keys += (long)values.count * 4;
  CAKeyframeAnimation *a = [CAKeyframeAnimation animationWithKeyPath:path];
  a.values = values, a.keyTimes = keys, a.duration = end, a.removedOnCompletion = NO;
  [self enter:a as:name], [_moves addObject:@[node, a, name]];
}

// ---- Materials ----
// What an input is: a number of its own, or what it is connected to in the end, a shader or an input of the material.
- (ApxSCNPrim *)source:(NSString *)input of:(ApxSCNPrim *)p output:(NSString **)output {
  NSString *name = input;
  for (int hops = 0; p && hops < 16; hops++) {
    NSString *path = [p paths:"connectionPaths" of:name].firstObject;
    if (!path) { *output = name; return p; }
    NSUInteger dot = [path rangeOfString:@"."].location;
    if (dot == NSNotFound) return nil;
    name = [path substringFromIndex:dot + 1], p = [self at:path];
    if ([p.type isEqual:@"Shader"] && [name hasPrefix:@"outputs:"]) { *output = name; return p; }
  }
  return nil;
}
- (UIImage *)picture:(id)from channel:(int)channel scale:(float)scale bias:(float)bias least:(float)least {  // whose alpha is one of its colors
  NSString *key = [NSString stringWithFormat:@"part %d %g %g %g of %@", channel, scale, bias, least, [from isKindOfClass:NSURL.class] ? [from path] : [NSString stringWithFormat:@"%p", from]];
  if (_made[key]) return _made[key];
  UIImage *i = [from isKindOfClass:NSURL.class] ? [UIImage imageWithContentsOfFile:[from path]] : from;
  CGImageRef c = i.CGImage;
  size_t w = CGImageGetWidth(c), h = CGImageGetHeight(c);
  if (!w || !h || w > 16384 || h > 16384) return nil;
  NSMutableData *d = [NSMutableData dataWithLength:w * h * 4];
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef g = CGBitmapContextCreate(d.mutableBytes, w, h, 8, w * 4, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
  if (g) {
    CGContextDrawImage(g, CGRectMake(0, 0, w, h), c);
    uint8_t *p = d.mutableBytes;
    for (size_t k = 0; k < w * h; k++, p += 4) {
      float v = channel == 3 ? p[3] : p[3] ? p[channel] * 255.f / p[3] : 0;
      v = v / 255 * scale + bias;
      if (least > 0) v = v >= least;
      p[0] = p[1] = p[2] = p[3] = (uint8_t)lrintf(MAX(0, MIN(1, v)) * 255);
    }
    c = CGBitmapContextCreateImage(g), i = c ? [UIImage imageWithCGImage:c] : nil;
    CGImageRelease(c), CGContextRelease(g);
  }
  CGColorSpaceRelease(space);
  if (i) _made[key] = i;
  return i;
}
// The pictures 1001, 1002 and so on, ten in a row and each row above the one before, as one picture of the rows and columns there are. At most 8192 points a side: more are drawn smaller.
- (UIImage *)tiles:(NSString *)file from:(ApxSCNSheet *)sheet across:(int *)across up:(int *)up {
  NSString *key = [NSString stringWithFormat:@"tiles %p %@", sheet, file];
  NSArray *known = _made[key];
  if ([known isKindOfClass:NSArray.class]) return *across = [known[1] intValue], *up = [known[2] intValue], known[0];
  if (known) return nil;
  _made[key] = NSNull.null;
  UIImage *all[100] = {nil};
  size_t w = 0, h = 0;
  for (int i = 0; i < 100; i++) {
    id found = [self named:[file stringByReplacingOccurrencesOfString:@"<UDIM>" withString:[NSString stringWithFormat:@"%d", 1001 + i]] from:sheet package:NULL folder:NULL];
    if (!found) continue;
    all[i] = [found isKindOfClass:NSData.class] ? [UIImage imageWithData:found] : [UIImage imageWithContentsOfFile:[found path]];
    if (all[i].CGImage) *across = MAX(*across, i % 10 + 1), *up = MAX(*up, i / 10 + 1), w = MAX(w, CGImageGetWidth(all[i].CGImage)), h = MAX(h, CGImageGetHeight(all[i].CGImage));
  }
  if (!w || !h) return nil;
  w = MIN(w, 8192 / (size_t)*across), h = MIN(h, 8192 / (size_t)*up);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef g = CGBitmapContextCreate(NULL, w * *across, h * *up, 8, 0, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
  CGColorSpaceRelease(space);
  if (!g) return nil;
  for (int i = 0; i < 100; i++) if (all[i].CGImage) CGContextDrawImage(g, CGRectMake(i % 10 * w, i / 10 * h, w, h), all[i].CGImage);  // it counts from the bottom, as they do
  CGImageRef c = CGBitmapContextCreateImage(g);
  UIImage *whole = c ? [UIImage imageWithCGImage:c] : nil;
  CGImageRelease(c), CGContextRelease(g);
  if (whole) _made[key] = @[whole, @(*across), @(*up)];
  return whole;
}
// Fills a property from an input; NO if the input says nothing. `alone`: the property is a number, not a color.
- (BOOL)fill:(SCNMaterialProperty *)to from:(NSString *)input of:(ApxSCNPrim *)shader alone:(BOOL)alone sets:(NSMutableArray<NSString *> *)sets picture:(NSString **)which {
  NSString *output = nil;
  ApxSCNPrim *p = [self source:input of:shader output:&output];
  if (!p) return NO;
  if (![output hasPrefix:@"outputs:"]) {
    Said v = [self what:output of:p];
    if (!v.n || !v.count) return NO;
    if (alone || v.sides < 3) to.contents = @(v.n[0]);
    else {
      CGFloat most = MAX(1, MAX(v.n[0], MAX(v.n[1], v.n[2])));  // colors are linear there, and a light can be brighter than white
      CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
      CGColorRef c = CGColorCreate(space, (CGFloat[]){v.n[0] / most, v.n[1] / most, v.n[2] / most, 1});
      to.contents = c ? [UIColor colorWithCGColor:c] : nil, to.intensity = most;
      CGColorRelease(c), CGColorSpaceRelease(space);
    }
    return YES;
  }
  NSString *kind = [self word:@"info:id" of:p];
  if (![kind isEqual:@"UsdUVTexture"]) { if (![kind hasPrefix:@"UsdPrimvarReader"]) apx_gap("SceneKit: of the shaders of OpenUSD, UsdPreviewSurface and those that read pictures for it are known"); return NO; }
  // the file, from the layer that names it
  const ApxDatum *samples = NULL, *plain = NULL;
  NSString *file = nil, *from = nil;
  ApxSCNPrim *holder = [self source:@"inputs:file" of:p output:&from];
  ApxSCNSite *site = [holder says:from ?: @"" samples:&samples plain:&plain];
  if (!site) return NO;
  if (samples) plain = apx_sample(site->_sheet->_layer, samples, 0);
  if (plain && plain->kind == APX_WORDS && plain->count) file = text(plain->words[0]);
  if (!file.length) return NO;
  NSDictionary *package = nil;
  NSString *folder = nil;
  int across = 1, up = 1;  // tiles
  id found = [file containsString:@"<UDIM>"] ? [self tiles:file from:site->_sheet across:&across up:&up] : [self named:file from:site->_sheet package:&package folder:&folder];
  if ([found isKindOfClass:NSData.class]) {
    NSString *key = [NSString stringWithFormat:@"picture %p %@/%@", package, folder, file.lastPathComponent];
    id i = _made[key];
    if (!i) i = _made[key] = [UIImage imageWithData:found] ?: (id)NSNull.null;
    found = [i isKindOfClass:UIImage.class] ? i : nil;
  }
  if (!found) {
    [self log:[NSString stringWithFormat:@"the picture %@ was not found", file]];
    Said other = [self what:@"inputs:fallback" of:p];
    if (other.n && other.sides >= 3) to.contents = alone ? @(other.n[0]) : [UIColor colorWithRed:other.n[0] green:other.n[1] blue:other.n[2] alpha:1];
    return other.n != NULL;
  }
  to.contents = found;
  if (which) *which = file;
  static NSString *const names[] = {@"outputs:r", @"outputs:g", @"outputs:b", @"outputs:a"};
  static const SCNColorMask masks[] = {SCNColorMaskRed, SCNColorMaskGreen, SCNColorMaskBlue, SCNColorMaskAlpha};
  for (int i = 0; i < 4; i++) if ([output isEqual:names[i]]) to.textureComponents = masks[i];
  SCNWrapMode (^wrap)(NSString *) = ^SCNWrapMode(NSString *n) { NSString *w = [self word:n of:p]; return [w isEqual:@"clamp"] ? SCNWrapModeClamp : [w isEqual:@"mirror"] ? SCNWrapModeMirror : [w isEqual:@"repeat"] ? SCNWrapModeRepeat : SCNWrapModeClampToBorder; };
  to.wrapS = wrap(@"inputs:wrapS"), to.wrapT = wrap(@"inputs:wrapT");
  // its size: only one that is the same for all colors can be shown
  Said scale = [self what:@"inputs:scale" of:p], bias = [self what:@"inputs:bias" of:p];
  int one = to.textureComponents == SCNColorMaskGreen ? 1 : to.textureComponents == SCNColorMaskBlue ? 2 : 0;
  if (![input isEqual:@"inputs:normal"]) {
    if (scale.n && scale.sides >= 3) to.intensity = MAX(0, scale.n[one]);
    if ((scale.n && scale.sides >= 3 && !alone && (scale.n[0] != scale.n[1] || scale.n[1] != scale.n[2])) || (bias.n && bias.sides >= 3 && (bias.n[0] || bias.n[1] || bias.n[2]))) apx_gap("SceneKit: the pictures of OpenUSD materials are not shifted, nor scaled in one color only");
  }
  // where on the picture: a set of coordinates, moved or not
  NSString *at = nil;
  ApxSCNPrim *reader = [self source:@"inputs:st" of:p output:&at];
  M4 m = matrix_identity_float4x4, over = matrix_identity_float4x4;
  BOOL moves = [[self word:@"info:id" of:reader] isEqual:@"UsdTransform2d"];
  if (moves) {
    Said r = [self what:@"inputs:rotation" of:reader], s = [self what:@"inputs:scale" of:reader], t = [self what:@"inputs:translation" of:reader];
    double angle = r.n && r.count ? r.n[0] * M_PI / 180 : 0, sx = s.n && s.sides == 2 ? s.n[0] : 1, sy = s.n && s.sides == 2 ? s.n[1] : 1, tx = t.n && t.sides == 2 ? t.n[0] : 0, ty = t.n && t.sides == 2 ? t.n[1] : 0;
    // scaled, turned, moved; and as the coordinates of this framework count from the top: turned over before and after it
    m.columns[0] = (V4){sx * cos(angle), sx * sin(angle), 0, 0}, m.columns[1] = (V4){-sy * sin(angle), sy * cos(angle), 0, 0}, m.columns[3] = (V4){tx, ty, 0, 1};
    reader = [self source:@"inputs:in" of:reader output:&at];
  }
  if (across > 1 || up > 1) {  // all tiles are one picture
    M4 tile = matrix_identity_float4x4;
    tile.columns[0].x = 1.f / across, tile.columns[1].y = 1.f / up, m = simd_mul(tile, m), moves = YES;
  }
  over.columns[1].y = -1, over.columns[3].y = 1;
  if (moves) to.contentsTransform = M4To(simd_mul(over, simd_mul(m, over)));
  NSString *set = nil, *var = nil;
  if ([[self word:@"info:id" of:reader] hasPrefix:@"UsdPrimvarReader"]) { ApxSCNPrim *h = [self source:@"inputs:varname" of:reader output:&var]; set = [self word:var ?: @"" of:h]; }
  set = set.length ? set : @"st";
  NSUInteger channel = [sets indexOfObject:set];
  if (channel == NSNotFound) { if (sets.count < 2) channel = sets.count, [sets addObject:set]; else channel = 0, apx_gap("SceneKit: a material has two sets of coordinates at most"); }
  to.mappingChannel = channel;
  return YES;
}
// A material that says what it mirrors, as one that says how much of it is metal: of all colors that would give both, the one that fits best. Where the pictures
// have different places on the surface, that of the color counts.
static float lightOf(uint8_t v) { float f = v / 255.f; return f <= 0.04045f ? f / 12.92f : powf((f + 0.055f) / 1.055f, 2.4f); }
static uint8_t shownOf(float f) { f = MAX(0, MIN(1, f)); return (uint8_t)lrintf(255 * (f <= 0.0031308f ? f * 12.92f : 1.055f * powf(f, 1 / 2.4f) - 0.055f)); }
static float metalOf(V3 diffuse, V3 mirrored, V3 *color) {
  const float LEAST = 0.04f;  // what is no metal mirrors so much
  float d = simd_reduce_max(diffuse), s = simd_reduce_max(mirrored), metal = 0;
  // d = c (1 - m), s = LEAST (1 - m) + c m; without c this is LEAST m2 + (d + s - 2 LEAST) m + LEAST - s = 0
  if (s > LEAST) { float b = d + s - 2 * LEAST; metal = MAX(0, MIN(1, (sqrtf(MAX(0, b * b + 4 * LEAST * (s - LEAST))) - b) / (2 * LEAST))); }
  V3 fromDiffuse = diffuse / MAX(1e-3f, 1 - metal), fromMirrored = (mirrored - LEAST * (1 - metal)) / MAX(1e-3f, metal);
  *color = simd_clamp(fromDiffuse + (fromMirrored - fromDiffuse) * metal * metal, 0.f, 1.f);
  return metal;
}
- (void)metal:(SCNMaterial *)m from:(SCNMaterialProperty *)mirrored {
  SCNMaterialProperty *all[2] = {m.diffuse, mirrored};
  CGImageRef pictures[2] = {NULL, NULL};
  __attribute__((objc_precise_lifetime)) UIImage *kept[2] = {nil, nil};
  size_t w = 1, h = 1;
  for (int i = 0; i < 2; i++) {
    id from = all[i].contents;
    UIImage *p = [from isKindOfClass:NSURL.class] ? [UIImage imageWithContentsOfFile:[from path]] : [from isKindOfClass:UIImage.class] ? from : nil;
    kept[i] = p, pictures[i] = p.CGImage, w = MAX(w, CGImageGetWidth(pictures[i])), h = MAX(h, CGImageGetHeight(pictures[i]));
  }
  w = MIN(w, 4096), h = MIN(h, 4096);
  NSMutableData *bytes[2] = {[NSMutableData dataWithLength:w * h * 4], [NSMutableData dataWithLength:w * h * 4]};
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef g[2];
  for (int i = 0; i < 2; i++) {
    g[i] = CGBitmapContextCreate(bytes[i].mutableBytes, w, h, 8, w * 4, space, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    if (!g[i]) continue;
    if (pictures[i]) CGContextDrawImage(g[i], CGRectMake(0, 0, w, h), pictures[i]);
    else if ([all[i].contents isKindOfClass:UIColor.class]) CGContextSetFillColorWithColor(g[i], [all[i].contents CGColor]), CGContextFillRect(g[i], CGRectMake(0, 0, w, h));
  }
  uint8_t *a = bytes[0].mutableBytes, *b = bytes[1].mutableBytes;
  float strong = all[1].intensity;
  for (size_t i = 0; i < w * h; i++, a += 4, b += 4) {
    V3 d, s, c;
    for (int k = 0; k < 3; k++) d[k] = a[3] ? lightOf((uint8_t)MIN(255, a[k] * 255 / a[3])) : 0, s[k] = b[3] ? lightOf((uint8_t)MIN(255, b[k] * 255 / b[3])) * strong : 0;
    float metal = metalOf(d, s, &c);
    for (int k = 0; k < 3; k++) a[k] = (uint8_t)(shownOf(c[k]) * a[3] / 255);
    b[0] = b[1] = b[2] = (uint8_t)lrintf(metal * 255), b[3] = 255;
  }
  if (!pictures[0] && !pictures[1]) {
    a = bytes[0].mutableBytes, b = bytes[1].mutableBytes;
    m.diffuse.contents = [UIColor colorWithRed:a[0] / 255. green:a[1] / 255. blue:a[2] / 255. alpha:1], m.metalness.contents = @(b[0] / 255.);
  } else {
    SCNMaterialProperty *place = pictures[0] ? all[0] : all[1];
    for (int i = 0; i < 2; i++) {
      CGImageRef c = g[i] ? CGBitmapContextCreateImage(g[i]) : NULL;
      SCNMaterialProperty *to = i ? m.metalness : m.diffuse;
      if (c) to.contents = [UIImage imageWithCGImage:c];
      CGImageRelease(c);
      to.wrapS = place.wrapS, to.wrapT = place.wrapT, to.contentsTransform = place.contentsTransform, to.mappingChannel = place.mappingChannel;
      if (i) to.textureComponents = SCNColorMaskRed;
    }
  }
  CGContextRelease(g[0]), CGContextRelease(g[1]), CGColorSpaceRelease(space);
}
- (SCNMaterial *)material:(NSString *)path sets:(NSArray<NSString *> **)sets {  // sets: the coordinates that its two channels are
  NSArray *known = path ? _made[[@"material " stringByAppendingString:path]] : nil;
  if (known) { *sets = known[1]; return known[0]; }
  ApxSCNPrim *p = path ? [self at:path] : nil;
  if (!p) return nil;
  SCNMaterial *m = [SCNMaterial material];
  NSMutableArray<NSString *> *used = [NSMutableArray new];
  m.name = p->_name, m.lightingModelName = SCNLightingModelPhysicallyBased;
  m.diffuse.contents = [UIColor colorWithWhite:0.46 alpha:1], m.roughness.contents = @0.5, m.metalness.contents = @0;  // 0.18, as light
  NSString *output = nil;
  ApxSCNPrim *s = [self source:@"outputs:surface" of:p output:&output];
  if (![s.type isEqual:@"Shader"]) {
    s = nil;
    for (NSString *n in [self namesIn:p]) { ApxSCNPrim *c = [self child:n in:p]; if ([[self word:@"info:id" of:c] isEqual:@"UsdPreviewSurface"]) { s = c; break; } }
  }
  if (![[self word:@"info:id" of:s] isEqual:@"UsdPreviewSurface"]) apx_gap("SceneKit: of the shaders of OpenUSD, UsdPreviewSurface and those that read pictures for it are known");
  else {
    NSString *painted = nil, *clear = nil;
    [self fill:m.diffuse from:@"inputs:diffuseColor" of:s alone:NO sets:used picture:&painted];
    [self fill:m.emission from:@"inputs:emissiveColor" of:s alone:NO sets:used picture:NULL];
    [self fill:m.metalness from:@"inputs:metallic" of:s alone:YES sets:used picture:NULL];
    [self fill:m.roughness from:@"inputs:roughness" of:s alone:YES sets:used picture:NULL];
    [self fill:m.ambientOcclusion from:@"inputs:occlusion" of:s alone:YES sets:used picture:NULL];
    NSString *from = nil;
    ApxSCNPrim *normal = [self source:@"inputs:normal" of:s output:&from];
    if ([from hasPrefix:@"outputs:"] && normal) [self fill:m.normal from:@"inputs:normal" of:s alone:NO sets:used picture:NULL];
    if ([self number:@"inputs:useSpecularWorkflow" of:s or:0] == 1) {
      SCNMaterialProperty *mirrored = [SCNMaterialProperty new];
      mirrored.contents = UIColor.blackColor;
      [self fill:mirrored from:@"inputs:specularColor" of:s alone:NO sets:used picture:NULL];
      [self metal:m from:mirrored];
    }
    SCNMaterialProperty *coat = [SCNMaterialProperty new];
    if ([self fill:coat from:@"inputs:clearcoat" of:s alone:YES sets:used picture:NULL] && !([coat.contents isKindOfClass:NSNumber.class] && ![coat.contents doubleValue])) {
      m.clearCoatRoughness.contents = @0.01;
      [self fill:m.clearCoat from:@"inputs:clearcoat" of:s alone:YES sets:used picture:NULL], [self fill:m.clearCoatRoughness from:@"inputs:clearcoatRoughness" of:s alone:YES sets:used picture:NULL];
    }
    SCNMaterialProperty *lift = [SCNMaterialProperty new];
    if ([self fill:lift from:@"inputs:displacement" of:s alone:YES sets:used picture:NULL] && !([lift.contents isKindOfClass:NSNumber.class] && ![lift.contents doubleValue])) [self fill:m.displacement from:@"inputs:displacement" of:s alone:YES sets:used picture:NULL];
    // how much of what is behind it one sees
    SCNMaterialProperty *seen = [SCNMaterialProperty new];
    double least = [self number:@"inputs:opacityThreshold" of:s or:0];
    if ([self fill:seen from:@"inputs:opacity" of:s alone:YES sets:used picture:&clear]) {
      if ([seen.contents isKindOfClass:NSNumber.class]) {
        double v = [seen.contents doubleValue];
        m.transparency = least > 0 ? v >= least : MAX(0, MIN(1, v));
      } else if (![clear isEqual:painted] || seen.textureComponents != SCNColorMaskAlpha || least > 0) {  // else the alpha of the picture that is its color does it
        NSString *t = nil;
        Said scale = [self what:@"inputs:scale" of:[self source:@"inputs:opacity" of:s output:&t]], bias = [self what:@"inputs:bias" of:[self source:@"inputs:opacity" of:s output:&t]];
        int c = seen.textureComponents == SCNColorMaskGreen ? 1 : seen.textureComponents == SCNColorMaskBlue ? 2 : seen.textureComponents == SCNColorMaskAlpha ? 3 : 0;
        m.transparent.contents = [self picture:seen.contents channel:c scale:scale.n && scale.sides == 4 ? scale.n[c] : 1 bias:bias.n && bias.sides == 4 ? bias.n[c] : 0 least:least];
        m.transparent.wrapS = seen.wrapS, m.transparent.wrapT = seen.wrapT, m.transparent.mappingChannel = seen.mappingChannel, m.transparent.contentsTransform = seen.contentsTransform;
      }
    }
    if ([[self word:@"inputs:opacityMode" of:s] isEqual:@"presence"]) m.transparencyMode = SCNTransparencyModeAOne;
  }
  _made[[@"material " stringByAppendingString:path]] = @[m, used], *sets = used;
  [self enter:m as:path];
  return m;
}
- (NSString *)boundTo:(ApxSCNPrim *)p {  // the material of a prim, or of the nearest one that it is in; one further out can insist on its own
  NSString *found = nil;
  for (; p; p = p->_above)
    for (NSString *n in @[@"material:binding", @"material:binding:preview", @"material:binding:full"]) {
      NSString *t = [p targets:n].firstObject;
      if (!t) continue;
      const ApxDatum *d = [p note:"bindMaterialAs" of:n];
      if (!found || (d && d->kind == APX_WORDS && d->count && !strcmp(d->words[0], "strongerThanDescendants"))) found = t;
      break;
    }
  return found;
}

// ---- Geometry ----
typedef struct { NSData *__unsafe_unretained data; const float *n; uint32_t count; const double *index; uint32_t indexes; int sides; char how; } Carried;  // how: 1 for all, f of each face, p of each point, c of each corner
- (Carried)carried:(NSString *)name of:(ApxSCNPrim *)p sides:(int)sides points:(size_t)points faces:(size_t)faces corners:(size_t)corners keep:(NSMutableArray *)keep {
  Carried c = {0};
  Said v = [self what:name of:p], index = [self what:[name stringByAppendingString:@":indices"] of:p];
  NSData *d = [self floats:v sides:MIN(sides, (int)v.sides)];
  if (!d.length || (int)v.sides < MIN(sides, 3)) return c;
  [keep addObject:d];
  c.data = d, c.n = d.bytes, c.count = v.count, c.sides = MIN(sides, (int)v.sides);
  if (index.n) { NSData *copy = [NSData dataWithBytes:index.n length:index.count * sizeof(double)]; [keep addObject:copy], c.index = copy.bytes, c.indexes = index.count; }
  size_t given = c.index ? c.indexes : c.count;
  const ApxDatum *how = [p note:"interpolation" of:name];
  NSString *h = how && how->kind == APX_WORDS && how->count ? text(how->words[0]) : @"";
  c.how = [h isEqual:@"constant"] ? '1' : [h isEqual:@"uniform"] ? 'f' : [h isEqual:@"faceVarying"] ? 'c' : h.length ? 'p' : 0;
  size_t wanted = c.how == '1' ? 1 : c.how == 'f' ? faces : c.how == 'c' ? corners : points;
  if (!c.how || given < wanted) c.how = given == corners && corners != points ? 'c' : given == points ? 'p' : given == faces ? 'f' : given == 1 ? '1' : 0;  // it does not say, or not what is so
  if (!c.how) c.n = NULL;
  return c;
}
static int which(const Carried *c, size_t point, size_t face, size_t corner) {
  if (!c->n) return -1;
  size_t i = c->how == '1' ? 0 : c->how == 'f' ? face : c->how == 'c' ? corner : point;
  if (c->index) { if (i >= c->indexes || !(c->index[i] >= 0 && c->index[i] < c->count)) return -1; i = (size_t)c->index[i]; }
  return i < c->count ? (int)i : -1;
}
- (SCNGeometry *)mesh:(ApxSCNPrim *)p corners:(ApxSCNCorners **)made {
  NSArray<NSString *> *sets = nil;
  NSString *bound = [self boundTo:p];
  NSMutableString *key = [NSMutableString stringWithFormat:@"mesh %@", bound];  // the same layers say the same: a prim that is there many times has one geometry
  for (ApxSCNSite *s in p->_sites) [key appendFormat:@" %p", s->_spec];
  id known = _made[key];
  if (known) return [known isKindOfClass:NSArray.class] ? *made = known[1], known[0] : nil;
  _made[key] = NSNull.null;  // if it is damaged, it is so at each place
  NSData *points = [self floats:[self what:@"points" of:p] sides:3];
  Said sides = [self what:@"faceVertexCounts" of:p], at = [self what:@"faceVertexIndices" of:p];
  size_t pointCount = points.length / 12, faces = sides.count, all = 0;
  if (!pointCount || !sides.n || !at.n) return nil;
  for (size_t f = 0; f < faces; f++) {
    if (!(sides.n[f] >= 0 && sides.n[f] <= at.count - all)) { [self log:[NSString stringWithFormat:@"the faces of %@ have corners that are not there", p->_path]]; return nil; }
    all += (size_t)sides.n[f];
  }
  if (all > MOST_CORNERS) return nil;
  // the values may move in the store that holds samples: the lists are kept here
  NSMutableArray *keep = [NSMutableArray new];
  NSData *sidesKept = [NSData dataWithBytes:sides.n length:faces * 8], *atKept = [NSData dataWithBytes:at.n length:all * 8];
  const double *side = sidesKept.bytes, *corner = atKept.bytes;
  for (size_t i = 0; i < all; i++) if (!(corner[i] >= 0 && corner[i] < pointCount)) { [self log:[NSString stringWithFormat:@"a face of %@ has a point that is not there", p->_path]]; return nil; }
  NSString *mainPath = bound;
  SCNMaterial *material = [self material:mainPath sets:&sets];
  // which material each face has
  NSMutableArray<SCNMaterial *> *materials = [NSMutableArray new];
  NSMutableData *owner = [NSMutableData dataWithLength:faces * 4 + 4];
  uint32_t *own = owner.mutableBytes;
  [materials addObject:material ?: (id)NSNull.null];
  for (NSString *n in [self namesIn:p]) {
    ApxSCNPrim *c = [self child:n in:p];
    NSString *family = [self word:@"familyName" of:c], *path = [self boundTo:c];
    if (![c.type isEqual:@"GeomSubset"] || (family && ![family isEqual:@"materialBind"]) || [([self word:@"elementType" of:c] ?: @"face") isEqual:@"point"]) continue;
    NSArray<NSString *> *more = nil;
    SCNMaterial *m = [self material:path sets:&more];
    if (sets.count < 2 && more.count) { NSMutableOrderedSet *both = [NSMutableOrderedSet orderedSetWithArray:sets ?: @[]]; [both addObjectsFromArray:more]; sets = both.array; }
    Said which = [self what:@"indices" of:c];
    [materials addObject:m ?: (id)NSNull.null];
    for (uint32_t i = 0; which.n && i < which.count; i++) if (which.n[i] >= 0 && which.n[i] < faces) own[(size_t)which.n[i]] = (uint32_t)materials.count - 1;
  }
  // coordinates: those that the materials ask for, or the usual ones
  if (!sets.count) sets = @[@"st"];
  enum { POSITION, NORMAL, COLOR, UV0, UV1, KINDS };
  Carried from[KINDS] = {0};
  from[NORMAL] = [self carried:@"primvars:normals" of:p sides:3 points:pointCount faces:faces corners:all keep:keep];
  if (!from[NORMAL].n) from[NORMAL] = [self carried:@"normals" of:p sides:3 points:pointCount faces:faces corners:all keep:keep];
  if (!material) from[COLOR] = [self carried:@"primvars:displayColor" of:p sides:3 points:pointCount faces:faces corners:all keep:keep];
  for (int k = 0; k < 2 && k < (int)sets.count; k++) from[UV0 + k] = [self carried:[@"primvars:" stringByAppendingString:sets[k]] of:p sides:2 points:pointCount faces:faces corners:all keep:keep];
  if (!from[UV0].n) from[UV0] = [self carried:@"primvars:UVMap" of:p sides:2 points:pointCount faces:faces corners:all keep:keep];
  if (from[UV1].n && !from[UV0].n) from[UV0] = from[UV1];  // the second is only there beside a first
  NSString *scheme = [self word:@"subdivisionScheme" of:p] ?: @"catmullClark";
  BOOL flat = !from[NORMAL].n && [scheme isEqual:@"none"], turned = [[self word:@"orientation" of:p] isEqual:@"leftHanded"];
  NSMutableData *planes = flat ? [NSMutableData dataWithLength:faces * 12 + 1] : nil;
  ApxSCNCorners *corners = [[ApxSCNCorners alloc] initWithParts:KINDS];
  NSMutableArray<NSMutableData *> *counts = [NSMutableArray new], *lists = [NSMutableArray new], *triangles = [NSMutableArray new];
  for (NSUInteger i = 0; i < materials.count; i++) [counts addObject:[NSMutableData new]], [lists addObject:[NSMutableData new]], [triangles addObject:[NSMutableData new]];
  const float *xyz = points.bytes;
  size_t first = 0;
  for (size_t f = 0; f < faces; f++) {
    uint32_t n = (uint32_t)side[f], t[3] = {0};
    size_t begin = first;
    first += n;
    if (n < 3) continue;
    V3 way = {0, 0, 0}, last[2] = {{0, 0, 0}, {0, 0, 0}};
    [counts[own[f]] appendBytes:&n length:4];
    for (uint32_t j = 0; j < n; j++) {
      size_t c = begin + (turned && j ? n - j : j), v = (size_t)corner[c];
      int to[KINDS] = {(int)v, flat ? (int)f : which(from + NORMAL, v, f, c), which(from + COLOR, v, f, c), which(from + UV0, v, f, c), which(from + UV1, v, f, c)};
      uint32_t i = [corners add:to];
      if ((int)i < 0) return nil;
      [lists[own[f]] appendBytes:&i length:4];
      t[2] = i;
      if (j > 1) [triangles[own[f]] appendBytes:t length:12];
      if (!j) t[0] = i;
      t[1] = i;
      if (flat) {
        V3 q = {xyz[v * 3], xyz[v * 3 + 1], xyz[v * 3 + 2]};
        if (j > 1) way += simd_cross(last[1] - last[0], q - last[0]);
        last[j ? 1 : 0] = q;
      }
    }
    if (flat) { way = apx_unit(way, (V3){0, 1, 0}); memcpy((float *)planes.mutableBytes + f * 3, (float[]){way.x, way.y, way.z}, 12); }
  }
  if (!corners->_count) return nil;
  NSMutableArray *sources = [NSMutableArray arrayWithObject:ApxSCNGathered(corners, POSITION, points.bytes, pointCount, 3, 0, 3, SCNGeometrySourceSemanticVertex)];
  SCNGeometrySource *normals = flat ? ApxSCNGathered(corners, NORMAL, planes.bytes, faces, 3, 0, 3, SCNGeometrySourceSemanticNormal)
                               : from[NORMAL].n ? ApxSCNGathered(corners, NORMAL, from[NORMAL].n, from[NORMAL].count, 3, 0, 3, SCNGeometrySourceSemanticNormal) : ApxSCNSmoothed(points, corners, POSITION, triangles);
  if (normals) [sources addObject:normals];
  if (from[COLOR].n && from[COLOR].how != '1') [sources addObject:ApxSCNGathered(corners, COLOR, from[COLOR].n, from[COLOR].count, 3, 0, 3, SCNGeometrySourceSemanticColor)];
  for (int k = UV0; k <= UV1; k++) if (from[k].n) [sources addObject:ApxSCNGathered(corners, k, from[k].n, from[k].count, 2, 0, 2, SCNGeometrySourceSemanticTexcoord)];
  BOOL both = [self number:@"doubleSided" of:p or:0] != 0;
  NSMutableArray *elements = [NSMutableArray new], *used = [NSMutableArray new];
  for (NSUInteger i = 0; i < lists.count; i++) {
    if (!lists[i].length) continue;
    if (triangles[i].length == lists[i].length) [elements addObject:ApxSCNElementOf(triangles[i], SCNGeometryPrimitiveTypeTriangles)];
    else {  // polygons stay what they are, for who wants to subdivide them
      NSUInteger n = counts[i].length / 4;
      [counts[i] appendData:lists[i]];
      [elements addObject:[SCNGeometryElement geometryElementWithData:counts[i] primitiveType:SCNGeometryPrimitiveTypePolygon primitiveCount:n bytesPerIndex:4]];
    }
    SCNMaterial *m = [materials[i] isKindOfClass:SCNMaterial.class] ? materials[i] : nil;
    if (!m) {
      m = [SCNMaterial material], m.lightingModelName = SCNLightingModelPhysicallyBased, m.roughness.contents = @0.5;
      if (from[COLOR].how == '1') m.diffuse.contents = [self color:from[COLOR].n];
    } else if (both != m.doubleSided) {
      NSString *k = [NSString stringWithFormat:@"sides %p %d", m, both];
      m = _made[k] ?: (_made[k] = [m copy]);
    }
    m.doubleSided = both;
    [used addObject:m];
  }
  if (!elements.count) return nil;
  SCNGeometry *g = [SCNGeometry geometryWithSources:sources elements:elements];
  g.materials = used, g.name = p->_name;
  _made[key] = @[g, corners], *made = corners;
  [self enter:g as:p->_path];
  return g;
}
- (UIColor *)color:(const float *)f {  // linear there
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
  CGColorRef c = CGColorCreate(space, (CGFloat[]){f[0], f[1], f[2], 1});
  UIColor *u = c ? [UIColor colorWithCGColor:c] : UIColor.whiteColor;
  return CGColorRelease(c), CGColorSpaceRelease(space), u;
}
- (SCNGeometry *)shape:(ApxSCNPrim *)p axis:(NSString **)axis {  // the bodies that need only a size
  NSString *type = p.type;
  double r = [self number:@"radius" of:p or:[type isEqual:@"Capsule"] ? 0.5 : 1], h = [self number:@"height" of:p or:[type isEqual:@"Capsule"] ? 1 : 2], size = [self number:@"size" of:p or:2];
  SCNGeometry *g = nil;
  *axis = [self word:@"axis" of:p] ?: @"Z";
  if ([type isEqual:@"Cube"]) g = [SCNBox boxWithWidth:size height:size length:size chamferRadius:0], *axis = @"Y";
  else if ([type isEqual:@"Sphere"]) g = [SCNSphere sphereWithRadius:r], *axis = @"Y";
  else if ([type isEqual:@"Cylinder"]) g = [SCNCylinder cylinderWithRadius:r height:h];
  else if ([type isEqual:@"Cone"]) g = [SCNCone coneWithTopRadius:0 bottomRadius:r height:h];
  else if ([type isEqual:@"Capsule"]) g = [SCNCapsule capsuleWithCapRadius:r height:h + 2 * r];
  else if ([type isEqual:@"Plane"]) { SCNPlane *s = [SCNPlane planeWithWidth:[self number:@"width" of:p or:2] height:[self number:@"length" of:p or:2]]; g = s, *axis = [*axis isEqual:@"Z"] ? @"Y" : [*axis isEqual:@"Y"] ? @"Z" : @"X"; }
  if (!g) return nil;
  NSArray *sets = nil;
  SCNMaterial *m = [self material:[self boundTo:p] sets:&sets];
  Said color = [self what:@"primvars:displayColor" of:p];
  if (!m) {
    m = [SCNMaterial material], m.lightingModelName = SCNLightingModelPhysicallyBased, m.roughness.contents = @0.5;
    NSData *d = [self floats:color sides:3];
    if (d.length >= 12) m.diffuse.contents = [self color:d.bytes];
  }
  if ([type isEqual:@"Plane"] && [self number:@"doubleSided" of:p or:0]) m = [m copy], m.doubleSided = YES;
  g.materials = @[m], g.name = p->_name;
  [self enter:g as:p->_path];
  return g;
}

// Lines and dots. With widths a curve is a tube, else a line of one pixel; a dot is as large as its width, or one pixel.
- (SCNMaterial *)paint:(ApxSCNPrim *)p color:(const Carried *)color {
  NSArray *sets = nil;
  SCNMaterial *m = [self material:[self boundTo:p] sets:&sets];
  if (m) return m;
  m = [SCNMaterial material], m.lightingModelName = SCNLightingModelPhysicallyBased, m.roughness.contents = @0.5;
  if (color->n && color->how == '1') m.diffuse.contents = [self color:color->n];
  return m;
}
- (SCNGeometry *)dots:(ApxSCNPrim *)p {
  NSMutableArray *keep = [NSMutableArray new];
  NSData *points = [self floats:[self what:@"points" of:p] sides:3];
  size_t n = points.length / 12;
  if (!n || n > MOST_CORNERS) return nil;
  Carried width = [self carried:@"widths" of:p sides:1 points:n faces:0 corners:0 keep:keep], color = [self carried:@"primvars:displayColor" of:p sides:3 points:n faces:0 corners:0 keep:keep];
  if (!width.n) width = [self carried:@"primvars:widths" of:p sides:1 points:n faces:0 corners:0 keep:keep];
  // an element has one size: those that differ by less than a tenth share one
  NSMutableDictionary<NSNumber *, NSMutableData *> *lists = [NSMutableDictionary new];
  NSMutableDictionary<NSNumber *, NSNumber *> *sizes = [NSMutableDictionary new];
  NSMutableData *colors = color.n && color.how != '1' ? [NSMutableData dataWithLength:n * 12] : nil;
  for (size_t i = 0; i < n; i++) {
    int w = which(&width, i, 0, 0), c = which(&color, i, 0, 0);
    float size = w < 0 ? 0 : width.n[w * width.sides];
    NSNumber *key = size > 0 && size < 1e9f ? @(lrintf(log2f(size) * 7)) : @(INT_MIN);
    if (!lists[key]) { if (lists.count > 64) continue; lists[key] = [NSMutableData new], sizes[key] = @(size); }
    uint32_t k = (uint32_t)i;
    [lists[key] appendBytes:&k length:4];
    if (colors && c >= 0) memcpy((float *)colors.mutableBytes + i * 3, color.n + c * 3, 12);
  }
  NSMutableArray *elements = [NSMutableArray new];
  for (NSNumber *key in [lists.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
    SCNGeometryElement *e = ApxSCNElementOf(lists[key], SCNGeometryPrimitiveTypePoint);
    if (sizes[key].floatValue > 0) e.pointSize = sizes[key].floatValue, e.minimumPointScreenSpaceRadius = 0.5, e.maximumPointScreenSpaceRadius = 4096;
    [elements addObject:e];
  }
  return [self made:p points:points normals:nil colors:colors elements:elements material:[self paint:p color:&color]];
}
- (SCNGeometry *)made:(ApxSCNPrim *)p points:(NSData *)points normals:(NSData *)normals colors:(NSData *)colors elements:(NSArray *)elements material:(SCNMaterial *)m {
  SCNGeometrySource *(^of)(NSData *, NSString *) = ^(NSData *d, NSString *what) { return [SCNGeometrySource geometrySourceWithData:d semantic:what vectorCount:(NSInteger)(d.length / 12) floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:0 dataStride:12]; };
  NSMutableArray *sources = [NSMutableArray arrayWithObject:of(points, SCNGeometrySourceSemanticVertex)];
  if (normals) [sources addObject:of(normals, SCNGeometrySourceSemanticNormal)];
  if (colors) [sources addObject:of(colors, SCNGeometrySourceSemanticColor)];
  SCNGeometry *g = [SCNGeometry geometryWithSources:sources elements:elements];
  g.materials = @[m], g.name = p->_name;
  [self enter:g as:p->_path];
  return g;
}
- (SCNGeometry *)curves:(ApxSCNPrim *)p {
  NSMutableArray *keep = [NSMutableArray new];
  NSData *points = [self floats:[self what:@"points" of:p] sides:3], *counts = [self floats:[self what:@"curveVertexCounts" of:p] sides:1];
  size_t n = points.length / 12, curves = counts.length / 4, used = 0, knotsUsed = 0, varying = 0, total = 0;
  if (!n || !curves || n > MOST_CORNERS) return nil;
  NSString *type = p.type, *basis = [self word:@"basis" of:p] ?: @"bezier", *wrap = [self word:@"wrap" of:p];
  ApxCurve all = {.kind = [type isEqual:@"NurbsCurves"] ? APX_CURVE_NURBS : [type isEqual:@"HermiteCurves"] ? APX_CURVE_HERMITE : [[self word:@"type" of:p] isEqual:@"linear"] ? APX_CURVE_LINEAR
                                                   : [basis isEqual:@"bspline"] ? APX_CURVE_BSPLINE : [basis isEqual:@"catmullRom"] ? APX_CURVE_CATMULL : APX_CURVE_BEZIER,
                  .wrap = [wrap isEqual:@"periodic"] ? APX_CURVE_PERIODIC : [wrap isEqual:@"pinned"] ? APX_CURVE_PINNED : APX_CURVE_OPEN};
  NSData *tangents = all.kind == APX_CURVE_HERMITE ? [self floats:[self what:@"tangents" of:p] sides:3] : nil, *orders = nil, *weights = nil, *knots = nil;
  if (all.kind == APX_CURVE_NURBS) {
    orders = [self floats:[self what:@"order" of:p] sides:1], weights = [self floats:[self what:@"pointWeights" of:p] sides:1];
    Said k = [self what:@"knots" of:p];
    if (k.n && k.sides == 1) knots = [NSData dataWithBytes:k.n length:k.count * sizeof(double)];
    if (weights.length / 4 < n) weights = nil;
  }
  if (all.kind == APX_CURVE_HERMITE && tangents.length < points.length) { [self log:[NSString stringWithFormat:@"the curves of %@ lack tangents", p->_path]]; return nil; }
  // each curve, and how many points stand for it
  NSMutableData *each = [NSMutableData dataWithLength:curves * sizeof(ApxCurve)];
  ApxCurve *c = each.mutableBytes;
  for (size_t i = 0; i < curves; i++) {
    float count = ((const float *)counts.bytes)[i];
    c[i] = all;
    if (!(count >= 0 && count <= n - used)) { [self log:[NSString stringWithFormat:@"the curves of %@ have points that are not there", p->_path]]; return nil; }
    c[i].count = (uint32_t)count, c[i].points = (const float *)points.bytes + used * 3, c[i].tangents = tangents ? (const float *)tangents.bytes + used * 3 : NULL;
    if (knots) {
      float order = orders.length / 4 > i ? ((const float *)orders.bytes)[i] : 0;
      if (!(order >= 2 && order <= 16) || knots.length / sizeof(double) - knotsUsed < (size_t)count + (size_t)order) { [self log:[NSString stringWithFormat:@"the curves of %@ lack knots", p->_path]]; return nil; }
      c[i].order = (int)order, c[i].knots = (const double *)knots.bytes + knotsUsed, c[i].weights = weights ? (const float *)weights.bytes + used : NULL, knotsUsed += (size_t)count + (size_t)order;
    }
    used += (size_t)count, total += apx_curve_points(c + i, NULL, 0), varying += apx_curve_segments(c + i) + (all.wrap != APX_CURVE_PERIODIC);
  }
  if (!total || total > MOST_CORNERS / 10) return nil;
  Carried width = [self carried:@"widths" of:p sides:1 points:n faces:curves corners:varying keep:keep], color = [self carried:@"primvars:displayColor" of:p sides:3 points:n faces:curves corners:varying keep:keep];
  if (!width.n) width = [self carried:@"primvars:widths" of:p sides:1 points:n faces:curves corners:varying keep:keep];
  BOOL tubes = NO;
  for (uint32_t i = 0; width.n && i < width.count; i++) tubes |= width.n[i * width.sides] > 0;
  enum { SIDES = 8 };
  int sides = tubes ? SIDES : 1;
  size_t corners = 0;
  for (size_t i = 0; i < curves; i++) { uint32_t k = apx_curve_points(c + i, NULL, 0); if (k) corners += tubes ? 6 * SIDES * (size_t)(k - 1) + 6 * (SIDES - 2) : 2 * (size_t)(k - 1); }
  NSMutableData *made = [NSMutableData dataWithLength:total * sizeof(ApxCurvePoint)], *radius = [NSMutableData dataWithLength:total * 4], *at = [NSMutableData dataWithLength:total * sides * 12], *normals = tubes ? [NSMutableData dataWithLength:total * sides * 12] : nil;
  NSMutableData *colors = color.n && color.how != '1' ? [NSMutableData dataWithLength:total * sides * 12] : nil, *index = [NSMutableData dataWithLength:corners * 4];
  if (!made || !radius || !at || !index) return nil;
  ApxCurvePoint *samples = made.mutableBytes;
  float *r = radius.mutableBytes, *xyz = at.mutableBytes;
  uint32_t first = 0, *to = index.mutableBytes;
  size_t point = 0, vary = 0;
  for (size_t i = 0; i < curves; i++) {
    uint32_t segments = apx_curve_segments(c + i), k = apx_curve_points(c + i, samples + first, (uint32_t)(total - first)), ends = segments + (all.wrap != APX_CURVE_PERIODIC);
    // a value at a point of the curve: mixed as its place is, or evenly along each segment
    float (^value)(const Carried *, const ApxCurvePoint *, int) = ^float(const Carried *v, const ApxCurvePoint *q, int e) {
      float sum = 0;
      if (v->how == 'p') { for (int j = 0; j < 4; j++) { int x = q->w[j] ? which(v, point + q->k[j], 0, 0) : -1; if (x >= 0) sum += q->w[j] * v->n[x * v->sides + e]; } return sum; }
      uint32_t s = (uint32_t)MIN(segments - 1, (uint32_t)q->along);
      int a = which(v, 0, i, vary + s), b = which(v, 0, i, vary + (s + 1) % ends);
      if (a < 0 || b < 0) return 0;
      return v->n[a * v->sides + e] + (v->n[b * v->sides + e] - v->n[a * v->sides + e]) * (q->along - s);
    };
    for (uint32_t j = 0; j < k; j++) {
      const ApxCurvePoint *q = samples + first + j;
      if (tubes) r[first + j] = MAX(0, value(&width, q, 0)) / 2;
      if (colors) for (int e = 0; e < 3; e++) { float f = MAX(0, value(&color, q, e)); for (int x = 0; x < sides; x++) ((float *)colors.mutableBytes)[((size_t)(first + j) * sides + x) * 3 + e] = f; }
      if (!tubes) { memcpy(xyz + (size_t)(first + j) * 3, &q->at, 12); if (j) *to++ = first + j - 1, *to++ = first + j; }
    }
    if (tubes && k > 1) apx_curve_tube(samples + first, r + first, k, SIDES, first * SIDES, xyz + (size_t)first * SIDES * 3, (float *)normals.mutableBytes + (size_t)first * SIDES * 3, to), to += 6 * SIDES * (size_t)(k - 1) + 6 * (SIDES - 2);
    first += k, point += c[i].count, vary += segments ? ends : 0;
  }
  return [self made:p points:at normals:normals colors:colors elements:@[ApxSCNElementOf(index, tubes ? SCNGeometryPrimitiveTypeTriangles : SCNGeometryPrimitiveTypeLine)] material:[self paint:p color:&color]];
}

// ---- Shapes that a mesh changes to ----
// Each is a list of offsets, and may have others for weights in between: every one of them becomes a target, whose weight follows from the one that the file has.
- (void)shapes:(ApxSCNPrim *)p node:(SCNNode *)n corners:(ApxSCNCorners *)corners {
  NSArray<NSString *> *targets = [p targets:@"skel:blendShapeTargets"], *names = [self words:@"skel:blendShapes" of:p];
  NSString *bones = [self inherited:@"skel:skeleton" of:p], *moves = (bones ? [self inherited:@"skel:animationSource" of:[self at:bones]] : nil) ?: [self inherited:@"skel:animationSource" of:p];
  ApxSCNPrim *animation = moves ? [self at:moves] : nil;
  NSArray<NSString *> *moved = [self words:@"blendShapes" of:animation];
  size_t points = 0;
  for (int i = 0; i < corners->_count; i++) points = MAX(points, (size_t)corners->_keys[(size_t)i * corners->_parts] + 1);
  NSMutableArray<SCNGeometry *> *made = [NSMutableArray new];
  NSMutableArray<double (^)(double)> *weights = [NSMutableArray new];
  NSMutableIndexSet *bent = [NSMutableIndexSet new];
  for (NSUInteger k = 0; k < targets.count; k++) {
    ApxSCNPrim *b = [self at:targets[k]];
    if (![b.type isEqual:@"BlendShape"]) continue;
    NSData *which = [self floats:[self what:@"pointIndices" of:b] sides:1];
    NSString *name = k < names.count ? names[k] : b->_name;
    NSUInteger channel = [moved indexOfObject:name];
    // the weights that it has offsets for, in order; at 0 there are none
    NSMutableArray<NSArray *> *steps = [NSMutableArray arrayWithObject:@[@0.0, @"", @""]];
    [steps addObject:@[@1.0, @"offsets", @"normalOffsets"]];
    for (NSString *one in [b propertiesFrom:"inbetweens:"]) {
      const ApxDatum *w = [b note:"weight" of:one];
      if ([one hasSuffix:@":normalOffsets"] || steps.count > 32 || !w || w->kind != APX_NUMBERS || !w->count || !isfinite(w->numbers[0]) || w->numbers[0] == 0 || w->numbers[0] == 1) continue;
      [steps addObject:@[@(w->numbers[0]), one, [one stringByAppendingString:@":normalOffsets"]]];
    }
    [steps sortUsingComparator:^NSComparisonResult(NSArray *x, NSArray *y) { return [x[0] compare:y[0]]; }];
    NSMutableArray<NSNumber *> *at = [NSMutableArray new];
    for (NSArray *s in steps) [at addObject:s[0]];
    for (NSUInteger s = 0; s < steps.count; s++) {
      if (![steps[s][1] length]) continue;
      if ((_boned += (long)corners->_count) > MOST_BONED) { apx_gap("SceneKit: a file of OpenUSD has too many points with bones"); return; }
      NSMutableData *all[2] = {nil, nil};
      for (int e = 0; e < 2; e++) {
        NSData *offsets = [self floats:[self what:steps[s][e + 1] of:b] sides:3];
        size_t count = offsets.length / 12;
        if (!count && e) continue;
        all[e] = [NSMutableData dataWithLength:points * 12];
        for (size_t i = 0; i < count; i++) {
          float to = which ? (i < which.length / 4 ? ((const float *)which.bytes)[i] : -1) : i;
          if (to >= 0 && to < points) memcpy((float *)all[e].mutableBytes + (size_t)to * 3, (const float *)offsets.bytes + i * 3, 12);
        }
      }
      NSMutableArray *sources = [NSMutableArray arrayWithObject:ApxSCNGathered(corners, 0, all[0].bytes, points, 3, 0, 3, SCNGeometrySourceSemanticVertex)];
      if (all[1]) [sources addObject:ApxSCNGathered(corners, 0, all[1].bytes, points, 3, 0, 3, SCNGeometrySourceSemanticNormal)];
      SCNGeometry *g = [SCNGeometry geometryWithSources:sources elements:nil];
      g.name = [steps[s][0] isEqual:@1.0] ? name : [NSString stringWithFormat:@"%@ %@", name, steps[s][0]];
      if (steps.count > 2) [bent addIndex:made.count];
      [made addObject:g];
      [weights addObject:^double(double time) {
        Said v = channel == NSNotFound ? (Said){0} : [self what:@"blendShapeWeights" of:animation at:time];
        double w = v.n && v.sides == 1 && channel < v.count && isfinite(v.n[channel]) ? v.n[channel] : 0;
        NSUInteger i = 1;
        while (i + 1 < at.count && at[i].doubleValue < w) i++;  // between i - 1 and i, or beyond the ends as from there on
        double low = at[i - 1].doubleValue, high = at[i].doubleValue, part = high > low ? (w - low) / (high - low) : 1;
        return s == i ? part : s + 1 == i ? 1 - part : 0;
      }];
    }
  }
  if (!made.count) return;
  SCNMorpher *m = [SCNMorpher new];
  m.targets = made, m.calculationMode = SCNMorpherCalculationModeAdditive;
  for (NSUInteger i = 0; i < made.count; i++) [m setWeight:weights[i](_now) forTargetAtIndex:i];
  n.morpher = m;
  [self enter:m as:[p->_path stringByAppendingString:@"-morpher"]];
  NSMutableIndexSet *times = [NSMutableIndexSet new];
  if (animation) [self times:@"blendShapeWeights" of:animation to:times];
  for (NSUInteger i = 0; i < made.count; i++) {
    double (^weight)(double) = weights[i];
    [self move:n key:[NSString stringWithFormat:@"morpher.weights[%lu]", (unsigned long)i] as:[NSString stringWithFormat:@"%@-morpher-%lu", p->_path, (unsigned long)i] times:[times mutableCopy] turns:[bent containsIndex:i] with:^id(double t) { return @(weight(t)); }];
  }
}

// ---- Lights and cameras ----
- (SCNLight *)light:(ApxSCNPrim *)p {
  NSString *type = p.type;
  double (^number)(NSString *, double) = ^double(NSString *n, double o) { return [self number:[@"inputs:" stringByAppendingString:n] of:p or:[self number:n of:p or:o]]; };  // old files have them without "inputs:"
  NSData *color = [self floats:[self what:@"inputs:color" of:p] sides:3] ?: [self floats:[self what:@"color" of:p] sides:3];
  if ([type isEqual:@"DomeLight"]) {  // what is all around
    SCNMaterialProperty *to = _scene.lightingEnvironment;
    NSString *file = [self word:@"inputs:texture:file" of:p] ?: [self word:@"texture:file" of:p];
    const ApxDatum *samples, *plain;
    ApxSCNSite *s = [p says:@"inputs:texture:file" samples:&samples plain:&plain] ?: [p says:@"texture:file" samples:&samples plain:&plain];
    id found = file.length && s ? [self named:file from:s->_sheet package:NULL folder:NULL] : nil;
    if ([found isKindOfClass:NSData.class]) found = [UIImage imageWithData:found];
    to.contents = found ?: color.length >= 12 ? [self color:color.bytes] : UIColor.whiteColor;
    to.intensity = number(@"intensity", 1) * exp2(number(@"exposure", 0));
    return nil;
  }
  BOOL far = [type isEqual:@"DistantLight"], plate = [type isEqual:@"RectLight"] || [type isEqual:@"DiskLight"];
  if (!far && !plate && ![type isEqual:@"SphereLight"] && ![type isEqual:@"CylinderLight"]) return nil;
  SCNLight *l = [SCNLight light];
  double cone = number(@"shaping:cone:angle", 90);
  l.name = p->_name, l.type = far ? SCNLightTypeDirectional : plate ? SCNLightTypeArea : cone < 90 ? SCNLightTypeSpot : SCNLightTypeOmni;
  if (color.length >= 12) l.color = [self color:color.bytes];
  // UNDOCUMENTED: brightness has no unit in common. The usual sun of OpenUSD, 50000, is the usual light here, 1000; what others say is taken as lumens.
  Said own = [self what:@"inputs:intensity" of:p];
  double bright = (own.n ? number(@"intensity", 1) : number(@"intensity", far ? 50000 : 1000)) * exp2(number(@"exposure", 0));
  l.intensity = MAX(0, MIN(1e9, far ? bright / 50 : bright));
  if (!far && cone < 90) l.spotOuterAngle = 2 * cone, l.spotInnerAngle = 2 * cone * (1 - MAX(0, MIN(1, number(@"shaping:cone:softness", 0))));
  if (number(@"enableColorTemperature", 0)) l.temperature = number(@"colorTemperature", 6500);
  if (plate) {
    double r = number(@"radius", 0.5);
    l.areaType = SCNLightAreaTypeRectangle, l.areaExtents = [type isEqual:@"DiskLight"] ? (V3){2 * r, 2 * r, 0} : (V3){number(@"width", 1), number(@"height", 1), 0};
  }
  if (number(@"shadow:enable", 0)) l.castsShadow = YES;
  [self enter:l as:p->_path];
  return l;
}
- (SCNCamera *)camera:(ApxSCNPrim *)p {
  SCNCamera *c = [SCNCamera camera];
  double high = [self number:@"verticalAperture" of:p or:15.2908], focal = [self number:@"focalLength" of:p or:50];
  c.name = p->_name;
  if ([[self word:@"projection" of:p] isEqual:@"orthographic"]) c.usesOrthographicProjection = YES, c.orthographicScale = high / 20;  // apertures are tenths of a unit
  else if (high > 0 && focal > 0) c.sensorHeight = high, c.focalLength = focal;
  Said range = [self what:@"clippingRange" of:p];
  if (range.n && range.count && range.sides == 2 && range.n[0] > 0 && range.n[1] > range.n[0]) c.zNear = range.n[0], c.zFar = range.n[1];
  else c.zNear = 1, c.zFar = 1000000;
  double open = [self number:@"fStop" of:p or:0], sharp = [self number:@"focusDistance" of:p or:0];
  if (open > 0 && sharp > 0) c.wantsDepthOfField = YES, c.fStop = open, c.focusDistance = sharp;
  [self enter:c as:p->_path];
  return c;
}

// ---- Nodes ----
- (BOOL)hides:(ApxSCNPrim *)p {  // helpers of the tools, and rough stand-ins for what is there as well
  NSString *purpose = [self word:@"purpose" of:p];
  return [purpose isEqual:@"guide"] || [purpose isEqual:@"proxy"];
}
- (SCNNode *)node:(ApxSCNPrim *)p depth:(int)depth {
  static NSSet *silent, *unread;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    silent = [NSSet setWithObjects:@"Material", @"Shader", @"NodeGraph", @"GeomSubset", @"SkelAnimation", @"BlendShape", @"Preliminary_Trigger", @"Preliminary_Action", @"Preliminary_Behavior", nil];
    unread = [NSSet setWithObjects:@"NurbsPatch", @"TetMesh", @"Volume", nil];
  });
  NSString *type = p.type;  // p: nil if its name is no text
  if (depth > MOST_DEPTH || _count > MOST_SITES || ++_nodes > MOST_NODES) { _error = _error ?: ApxSCNFailure(SCNConsistencyInvalidCountError, @"The file has too many nodes.", type, p ? p->_path : nil, 0); return nil; }
  if (!p || ![self defines:p] || [silent containsObject:type] || [self hides:p]) return nil;
  SCNNode *n = [SCNNode node];
  BOOL turns = NO;
  n.name = p->_name, n.transform = M4To([self place:p at:_now turns:&turns]);
  if ([[self word:@"visibility" of:p] isEqual:@"invisible"]) n.hidden = YES;
  _placed[p->_path] = n;
  [self enter:n as:p->_path];
  NSMutableIndexSet *times = [NSMutableIndexSet new];
  Said order = [self what:@"xformOpOrder" of:p];
  for (uint32_t i = 0; order.words && i < order.count && i < 256; i++) { NSString *op = text(order.words[i]); [self times:[op hasPrefix:@"!invert!"] ? [op substringFromIndex:8] : op of:p to:times]; }
  BOOL leaves = NO;
  for (uint32_t i = 0; order.words && i < order.count && i < 256 && !leaves; i++) leaves = !strcmp(order.words[i], "!resetXformStack!");
  if (leaves && !_within) {  // it is hidden with what it is in, but its place is that of the scene
    for (ApxSCNPrim *a = p->_above; a && !n.hidden; a = a->_above) n.hidden = [[self word:@"visibility" of:a] isEqual:@"invisible"];
    [_free addObject:n];
  }
  [self move:n as:[p->_path stringByAppendingString:@"-animation"] times:times turns:turns with:^M4(double t) { return [self place:p at:t turns:NULL]; }];
  if ([type isEqual:@"Mesh"]) {
    ApxSCNCorners *corners = nil;
    n.geometry = [self mesh:p corners:&corners];
    if (corners && [self what:@"primvars:skel:jointIndices" of:p].n) [_skins addObject:@[p, n, corners]];
    if (corners && [p targets:@"skel:blendShapeTargets"].count) [self shapes:p node:n corners:corners];
  } else if ([type isEqual:@"Camera"]) n.camera = [self camera:p];
  else if ([type hasSuffix:@"Light"]) n.light = [self light:p];
  else if ([type isEqual:@"Skeleton"]) [self bones:p in:n];
  else if ([type isEqual:@"PointInstancer"]) { [self many:p in:n depth:depth]; return _error ? nil : n; }
  else if ([unread containsObject:type]) apx_gap("SceneKit: patches, tetrahedra and volumes of OpenUSD files are not read");
  else if ([type isEqual:@"Points"]) n.geometry = [self dots:p];
  else if ([type hasSuffix:@"Curves"]) n.geometry = [self curves:p];
  else {
    NSString *axis = nil;
    SCNGeometry *g = [self shape:p axis:&axis];
    if (g && [axis isEqual:@"Y"]) n.geometry = g;
    else if (g) {  // it points along another axis than here
      SCNNode *in = [SCNNode nodeWithGeometry:g];
      in.eulerAngles = [type isEqual:@"Plane"] ? [axis isEqual:@"X"] ? SCNVector3Make(0, M_PI_2, 0) : SCNVector3Make(-M_PI_2, 0, 0) : [axis isEqual:@"X"] ? SCNVector3Make(0, 0, -M_PI_2) : SCNVector3Make(M_PI_2, 0, 0);
      [n addChildNode:in];
    }
  }
  for (NSString *name in [self namesIn:p]) {
    SCNNode *c = [self node:[self child:name in:p] depth:depth + 1];
    if (_error) return nil;
    if (c) [n addChildNode:c];
  }
  return n;
}
- (void)many:(ApxSCNPrim *)p in:(SCNNode *)n depth:(int)depth {  // copies of some prims at many places
  NSMutableArray *kinds = [NSMutableArray new];
  for (NSString *path in [p targets:@"prototypes"]) {
    ApxSCNPrim *k = [self at:path];
    _within++;
    SCNNode *c = k ? [self node:k depth:depth + 1] : nil;
    _within--;
    [kinds addObject:c ?: (id)NSNull.null];
  }
  Said which = [self what:@"protoIndices" of:p];
  NSData *index = [self floats:which sides:1], *at = [self floats:[self what:@"positions" of:p] sides:3], *turn = [self floats:[self what:@"orientations" of:p] sides:4], *size = [self floats:[self what:@"scales" of:p] sides:3];
  const float *i = index.bytes, *a = at.bytes, *t = turn.bytes, *s = size.bytes;
  size_t count = MIN(index.length / 4, at.length / 12);
  for (size_t k = 0; k < count && !_error; k++) {
    if (!(i[k] >= 0 && i[k] < kinds.count) || ![kinds[(NSUInteger)i[k]] isKindOfClass:SCNNode.class]) continue;
    SCNNode *c = [kinds[(NSUInteger)i[k]] clone], *place = [SCNNode node];
    __block int parts = 1;
    [c enumerateChildNodesUsingBlock:^(SCNNode *x, BOOL *stop) { parts++; }];
    if ((_nodes += parts + 1) > MOST_NODES) { _error = ApxSCNFailure(SCNConsistencyInvalidCountError, @"The file has too many nodes.", p.type, p->_path, 0); return; }
    simd_quatf q = turn.length / 16 > k ? simd_quaternion(t[k * 4], t[k * 4 + 1], t[k * 4 + 2], t[k * 4 + 3]) : simd_quaternion(0.f, 0.f, 0.f, 1.f);
    if (simd_length(q.vector) < 1e-6f) q = simd_quaternion(0.f, 0.f, 0.f, 1.f);
    place.simdTransform = ApxSCNCompose((V3){a[k * 3], a[k * 3 + 1], a[k * 3 + 2]}, simd_normalize(q), size.length / 12 > k ? (V3){s[k * 3], s[k * 3 + 1], s[k * 3 + 2]} : (V3){1, 1, 1});
    [place addChildNode:c], [n addChildNode:place];
  }
}

// ---- Skeletons ----
- (NSArray<NSString *> *)words:(NSString *)name of:(ApxSCNPrim *)p {
  Said s = [self what:name of:p];
  NSMutableArray *a = [NSMutableArray new];
  for (uint32_t i = 0; s.words && i < s.count && i < 10000; i++) [a addObject:text(s.words[i])];
  return a;
}
static M4 matrix(const double *n) {
  M4 m;
  for (int c = 0; c < 4; c++) m.columns[c] = (V4){n[c * 4], n[c * 4 + 1], n[c * 4 + 2], n[c * 4 + 3]};
  return m;
}
- (void)bones:(ApxSCNPrim *)p in:(SCNNode *)n {  // a node for each joint, named by its path in the skeleton
  NSArray<NSString *> *joints = [self words:@"joints" of:p];
  Said rest = [self what:@"restTransforms" of:p];
  for (NSUInteger i = 0; i < joints.count && ++_nodes < MOST_NODES; i++) {
    SCNNode *b = [SCNNode node], *in = nil;
    b.name = joints[i].lastPathComponent;
    if (rest.n && rest.sides == 16 && i < rest.count) b.simdTransform = matrix(rest.n + i * 16);
    int steps = 0;
    for (NSString *up = joints[i].stringByDeletingLastPathComponent; up.length && ![up isEqual:@"/"] && !in && ++steps < 200; up = up.stringByDeletingLastPathComponent) in = _placed[[NSString stringWithFormat:@"%@|%@", p->_path, up]];
    [in ?: n addChildNode:b], _placed[[NSString stringWithFormat:@"%@|%@", p->_path, joints[i]]] = b;
  }
}
- (NSString *)inherited:(NSString *)relation of:(ApxSCNPrim *)p {
  for (; p; p = p->_above) { NSString *t = [p targets:relation].firstObject; if (t) return t; }
  return nil;
}
- (void)dance:(ApxSCNPrim *)skeleton as:(ApxSCNPrim *)moves {  // the bones as an animation has them
  NSArray<NSString *> *joints = [self words:@"joints" of:moves];
  NSMutableIndexSet *times = [NSMutableIndexSet new];
  for (NSString *k in @[@"translations", @"rotations", @"scales"]) [self times:k of:moves to:times];
  // all bones of a time at once: the lists are long
  NSUInteger count = joints.count;
  if (count * (times.count + 1) > 2000000) apx_gap("SceneKit: a file of OpenUSD moves too much: some of it stands still"), [times removeAllIndexes];
  NSMutableDictionary<NSNumber *, NSData *> *known = [NSMutableDictionary new];
  NSData *(^all)(double) = ^NSData *(double t) {
    NSNumber *key = @(lround(t * 1000));
    if (known[key]) return known[key];
    NSMutableData *d = [NSMutableData dataWithLength:count * sizeof(M4)];
    NSData *at = [self floats:[self what:@"translations" of:moves at:t] sides:3], *turn = [self floats:[self what:@"rotations" of:moves at:t] sides:4], *size = [self floats:[self what:@"scales" of:moves at:t] sides:3];
    const float *a = at.bytes, *q = turn.bytes, *s = size.bytes;
    for (NSUInteger i = 0; i < count; i++) {
      simd_quatf r = turn.length / 16 > i ? simd_quaternion(q[i * 4], q[i * 4 + 1], q[i * 4 + 2], q[i * 4 + 3]) : simd_quaternion(0.f, 0.f, 0.f, 1.f);
      if (simd_length(r.vector) < 1e-6f) r = simd_quaternion(0.f, 0.f, 0.f, 1.f);
      M4 m = ApxSCNCompose(at.length / 12 > i ? (V3){a[i * 3], a[i * 3 + 1], a[i * 3 + 2]} : (V3){0, 0, 0}, simd_normalize(r), size.length / 12 > i ? (V3){s[i * 3], s[i * 3 + 1], s[i * 3 + 2]} : (V3){1, 1, 1});
      memcpy((uint8_t *)d.mutableBytes + i * sizeof m, &m, sizeof m);
    }
    return known[key] = d;
  };
  for (NSUInteger i = 0; i < count; i++) {
    SCNNode *b = _placed[[NSString stringWithFormat:@"%@|%@", skeleton->_path, joints[i]]];
    if (!b) continue;
    M4 (^place)(double) = ^M4(double t) { M4 m; memcpy(&m, (const uint8_t *)all(t).bytes + i * sizeof m, sizeof m); return m; };
    b.simdTransform = place(_now);
    [self move:b as:[NSString stringWithFormat:@"%@/%@-animation", skeleton->_path, joints[i]] times:[times mutableCopy] turns:NO with:place];
  }
}
- (void)dress {  // the meshes with the bones that move them
  NSMutableSet *danced = [NSMutableSet new];
  for (NSArray *one in _skins) {
    ApxSCNPrim *p = one[0];
    SCNNode *n = one[1];
    ApxSCNCorners *corners = one[2];
    NSString *where = [self inherited:@"skel:skeleton" of:p];
    ApxSCNPrim *skeleton = where ? [self at:where] : nil;
    if (![skeleton.type isEqual:@"Skeleton"]) continue;
    NSArray<NSString *> *all = [self words:@"joints" of:skeleton], *own = [self words:@"skel:joints" of:p];
    Said bind = [self what:@"bindTransforms" of:skeleton];
    if (!own.count) own = all;
    NSMutableArray<SCNNode *> *bones = [NSMutableArray new];
    NSMutableArray<NSValue *> *back = [NSMutableArray new];
    for (NSString *j in own) {
      SCNNode *b = _placed[[NSString stringWithFormat:@"%@|%@", skeleton->_path, j]];
      NSUInteger i = [all indexOfObject:j];
      if (!b || i == NSNotFound) break;
      [bones addObject:b], [back addObject:[NSValue valueWithSCNMatrix4:M4To(bind.n && bind.sides == 16 && i < bind.count ? simd_inverse(matrix(bind.n + i * 16)) : matrix_identity_float4x4)]];
    }
    if (!bones.count || bones.count != own.count) { [self log:[NSString stringWithFormat:@"a bone of %@ was not found", p->_path]]; continue; }
    NSData *joint = [self floats:[self what:@"primvars:skel:jointIndices" of:p] sides:1], *weight = [self floats:[self what:@"primvars:skel:jointWeights" of:p] sides:1];
    const ApxDatum *each = [p note:"elementSize" of:@"primvars:skel:jointIndices"], *how = [p note:"interpolation" of:@"primvars:skel:jointIndices"];
    size_t per = each && each->kind == APX_NUMBERS && each->count && each->numbers[0] >= 1 && each->numbers[0] < 1000 ? (size_t)each->numbers[0] : 1;
    BOOL same = how && how->kind == APX_WORDS && how->count && !strcmp(how->words[0], "constant");
    size_t points = 0, given = MIN(joint.length, weight.length) / 4 / per;
    for (int i = 0; i < corners->_count; i++) points = MAX(points, (size_t)corners->_keys[(size_t)i * corners->_parts] + 1);
    if (!given || (!same && given < points)) { [self log:[NSString stringWithFormat:@"the weights of %@ do not fit its points", p->_path]]; continue; }
    if ((_boned += points) > MOST_BONED) { apx_gap("SceneKit: a file of OpenUSD has too many points with bones"); break; }
    // the four strongest of each point
    NSMutableData *strong = [NSMutableData dataWithLength:points * 16], *which = [NSMutableData dataWithLength:points * 16];
    for (size_t q = 0; q < points; q++) {
      float *w = (float *)strong.mutableBytes + q * 4, *k = (float *)which.mutableBytes + q * 4, sum = 0;
      const float *js = (const float *)joint.bytes + (same ? 0 : q * per), *ws = (const float *)weight.bytes + (same ? 0 : q * per);
      for (size_t i = 0; i < per; i++) {
        if (!(js[i] >= 0 && js[i] < bones.count) || !(ws[i] > 0)) continue;
        int low = 0;
        for (int j = 1; j < 4; j++) if (w[j] < w[low]) low = j;
        if (ws[i] > w[low]) w[low] = ws[i], k[low] = js[i];
      }
      for (int j = 0; j < 4; j++) sum += w[j];
      for (int j = 0; j < 4 && sum > 0; j++) w[j] /= sum;
    }
    SCNSkinner *s = [SCNSkinner skinnerWithBaseGeometry:n.geometry bones:bones boneInverseBindTransforms:back
                                            boneWeights:ApxSCNGathered(corners, 0, strong.bytes, points, 4, 0, 4, SCNGeometrySourceSemanticBoneWeights)
                                            boneIndices:ApxSCNGathered(corners, 0, which.bytes, points, 4, 0, 4, SCNGeometrySourceSemanticBoneIndices)];
    Said shape = [self what:@"primvars:skel:geomBindTransform" of:p];
    if (shape.n && shape.sides == 16 && shape.count) s.baseGeometryBindTransform = M4To(matrix(shape.n));
    n.skinner = s;
    [self enter:s as:p->_path];
    NSString *moves = [self inherited:@"skel:animationSource" of:skeleton] ?: [self inherited:@"skel:animationSource" of:p];
    ApxSCNPrim *m = moves ? [self at:moves] : nil;
    if (m && ![danced containsObject:skeleton->_path]) [danced addObject:skeleton->_path], [self dance:skeleton as:m];
  }
}

- (void)describe {
  double unit = 0.01;
  const ApxDatum *d = [_root field:"metersPerUnit"];
  if (d && d->kind == APX_NUMBERS && d->count && d->numbers[0] > 0 && isfinite(d->numbers[0])) unit = d->numbers[0];
  _about[SCNSceneSourceAssetUnitKey] = @{SCNSceneSourceAssetUnitNameKey : unit == 1 ? @"meter" : unit == 0.01 ? @"centimeter" : @"unit", SCNSceneSourceAssetUnitMeterKey : @(unit)};
  _about[SCNSceneSourceAssetUpAxisKey] = [[_root word:"upAxis"] isEqual:@"Z"] ? @"0.0 0.0 1.0" : @"0.0 1.0 0.0";
  double (^number)(const char *, double) = ^double(const char *n, double o) { const ApxDatum *x = [self->_root field:n]; return x && x->kind == APX_NUMBERS && x->count && isfinite(x->numbers[0]) ? x->numbers[0] : o; };
  _rate = number("timeCodesPerSecond", number("framesPerSecond", 24)), _start = number("startTimeCode", 0);
  if (!(_rate > 0)) _rate = 24;
  _end = MAX(0, MIN(1e6, (number("endTimeCode", _start) - _start) / _rate));
  if (_end <= 0) _end = 0;
}
- (BOOL)read:(NSData *)data {
  _sheets = [NSMutableDictionary new], _packages = [NSMutableDictionary new], _made = [NSMutableDictionary new], _placed = [NSMutableDictionary new];
  _free = [NSMutableArray new], _skins = [NSMutableArray new], _numbers = [NSMutableArray new];
  NSString *first = nil;
  NSDictionary *package = data.length > 4 && !memcmp(data.bytes, "PK\3\4", 4) ? [self unpacked:data first:&first] : nil;
  ApxSCNSheet *top = [self sheet:package ? package[first] : data folder:package ? first.stringByDeletingLastPathComponent : @"" package:package key:@"/" depth:0];
  if (!top) return NO;
  _root = [ApxSCNPrim new], _root->_path = @"", _root->_known = [NSMutableDictionary new], _root->_sites = [self topOf:top road:nil offset:0 scale:1];
  [self describe];
  _scene = [SCNScene scene];
  for (NSString *name in [self namesIn:_root]) {
    SCNNode *n = [self node:[self child:name in:_root] depth:0];
    if (_error) return NO;
    if (n) [_scene.rootNode addChildNode:n];
  }
  for (SCNNode *n in _free) [n removeFromParentNode], [_scene.rootNode addChildNode:n];
  [self dress];
  [self turned];
  [self close];
  return YES;
}
@end
