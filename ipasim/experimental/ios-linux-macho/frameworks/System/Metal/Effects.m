// SwiftUI's shaders: colorEffect, distortionEffect, layerEffect, and a shader as a style. SwiftUI has no link to Metal: it finds the class by its
// name when a view has a shader (swift/SwiftUI/Draw/Shader.swift), and describes the effect in a dictionary:
//   library: the path of a compiled library, or its bytes; name: of the function; kind: 0 a style, 1 colours, 2 a distortion, 3 a layer;
//   reach: {width, height} of maxSampleOffset;
//   dithers: whether noise hides the steps of 1/255 between colours;
//   arguments: an array each for numbers; "box"; {data, count} for a pointer and its count; a CGImage for a texture.
// What the functions take in front of those is in the documentation of these methods; that a function sees a layer as its texture and five float2 is
// learnt from what Xcode compiles (gpu_air.c).
#import "Metal_Private.h"
#import <UIKit/UIKit.h>
#include <math.h>
#include "../../QuartzCore/QuartzCore_Private.h"

enum { STYLE, COLOR, DISTORTION, LAYER };
@interface ApxShaderEffect : NSObject <ApxPictureFilter>
@end
typedef struct { enum { NUMBER, WIDE, X, Y, RED, GREEN, BLUE, ALPHA } what; float number; uint64_t wide; } Given;
@implementation ApxShaderEffect {
  ApxFunction *_function;
  int _kind;
  CGSize _reach;
  NSArray *_arguments;
  BOOL _dithers;
}
static ApxFunction *function_of(id library, NSString *name) {
  static NSMutableDictionary<id, id> *libraries, *functions;  // NSNull: it cannot be had, which was said
  static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
  if (!library || !name) return nil;
  os_unfair_lock_lock(&lock);
  if (!libraries) libraries = [NSMutableDictionary new], functions = [NSMutableDictionary new];
  id l = libraries[library], key = @[library, name], f = functions[key];
  os_unfair_lock_unlock(&lock);
  if (!f) {
    if (!l) {
      NSData *bytes = [library isKindOfClass:NSString.class] ? [NSData dataWithContentsOfFile:library] : library;
      if (!bytes) apx_gap([NSString stringWithFormat:@"SwiftUI: there is no library of shaders at %@", library].UTF8String);
      else if (bytes.length > 4 && !memcmp(bytes.bytes, "MTLB", 4)) l = [[ApxLibrary alloc] initWithCompiled:bytes name:@"of a view" error:NULL];
      else l = [[ApxLibrary alloc] initWithSource:[[NSString alloc] initWithData:bytes encoding:NSUTF8StringEncoding] options:nil error:NULL];
    }
    NSError *error;
    f = l && l != NSNull.null ? [(ApxLibrary *)l _apxFunction:name values:nil error:&error] : nil;
    if (f && ((ApxFunction *)f)->_info->stage != AIR_VISIBLE) f = nil, apx_gap([NSString stringWithFormat:@"SwiftUI: the shader %@ is not [[stitchable]]", name].UTF8String);
    if (error.code == MTLLibraryErrorFunctionNotFound) apx_gap([NSString stringWithFormat:@"SwiftUI: there is no shader %@ in the library", name].UTF8String);
    os_unfair_lock_lock(&lock);
    libraries[library] = l ?: NSNull.null, functions[key] = f ?: NSNull.null;
    os_unfair_lock_unlock(&lock);
  }
  return f == NSNull.null ? nil : f;
}
static BOOL is_image(id a) { return CFGetTypeID((__bridge CFTypeRef)a) == CGImageGetTypeID(); }
+ (instancetype)effectWithDescription:(NSDictionary *)d {  // nil: it cannot be run, which was said
  ApxShaderEffect *e = [self new];
  e->_kind = [d[@"kind"] intValue];
  e->_reach = CGSizeMake([d[@"reach"][0] doubleValue], [d[@"reach"][1] doubleValue]);
  e->_arguments = d[@"arguments"];
  e->_dithers = [d[@"dithers"] boolValue] && e->_kind != DISTORTION;
  e->_function = function_of(d[@"library"], d[@"name"]);
  if (!e->_function) return nil;
  int have = e->_kind == COLOR ? 6 : e->_kind == LAYER ? 13 : 2, results = 0;
  for (id a in e->_arguments) have += is_image(a) ? 1 : [a isKindOfClass:NSString.class] ? 4 : [[a firstObject] isKindOfClass:NSData.class] ? 2 : (int)[a count];
  const GxProgram *p = e->_function->_program;
  for (int k = 0; k < p->nbindings; k++) results += p->bindings[k].role == GX_OUT_RESULT && p->bindings[k].cls == GX_FLOAT;
  if (have != e->_function->_info->numbers || results != (e->_kind == DISTORTION ? 2 : 4)) {
    apx_gap([NSString stringWithFormat:@"SwiftUI: the arguments of the shader %@ are not those that it takes", d[@"name"]].UTF8String);
    return nil;
  }
  return e;
}
- (CGSize)_apxReach { return _reach; }
- (BOOL)isEqual:(id)o {
  if (![o isKindOfClass:ApxShaderEffect.class]) return NO;
  ApxShaderEffect *e = o;
  return e->_function == _function && e->_kind == _kind && e->_dithers == _dithers && CGSizeEqualToSize(e->_reach, _reach) && [e->_arguments isEqual:_arguments];
}
- (NSUInteger)hash { return _function.hash; }

typedef struct {
  const Given *given; int ngiven;
  int kind, width, height, x0, columns;    // of the picture, and of the part that is worked on
  size_t row;
  const uint32_t *from; size_t from_row;   // with an empty pixel on each side
  uint32_t *to;
  CGAffineTransform back, there;
  const GxTexture *source;
  bool dithers;
  int y;                                   // the first row of this piece
  float out[4][256];
  uint32_t shown;                          // how many of the four are there
} Piece;
static void fill(void *context, int n, GxClass cls, uint32_t *column, uint64_t *wide, int from, int count) {
  Piece *p = context;
  Given g = n < p->ngiven ? p->given[n] : (Given){NUMBER, 0, 0};
  for (int k = 0; k < count; k++) {
    int at = from + k, x = p->x0 + at % p->columns, y = p->y + at / p->columns;
    if (wide) { wide[k] = g.what == WIDE ? g.wide : 0; continue; }
    float v = g.number;
    if (g.what == X) v = (float)(p->back.a * (x + 0.5) + p->back.c * (y + 0.5) + p->back.tx);
    else if (g.what == Y) v = (float)(p->back.b * (x + 0.5) + p->back.d * (y + 0.5) + p->back.ty);
    else if (g.what >= RED) v = (float)(p->from[(size_t)(y + 1) * p->from_row + (size_t)x + 1] >> (g.what == ALPHA ? 24 : 16 - 8 * (g.what - RED)) & 255) / 255;
    if (cls == GX_FLOAT) memcpy(&column[k], &v, 4); else column[k] = (uint32_t)(int32_t)lrintf(v);
  }
}
static uint32_t byte(float v, float most) { return v > 0 ? (uint32_t)lrintf((v < most ? v : most) * 255) : 0; }
// Rounded up at as many of the places around as the value is above a step: an ordered 8 by 8 dither. The four colours of a pixel have the same
// threshold, so that none gets above its alpha.
static uint32_t dithered(float v, float most, int x, int y) {
  int at = 0;
  for (int k = 0, a = x ^ y; k < 3; k++) at = at << 2 | (a >> k & 1) << 1 | (y >> k & 1);
  float w = (v < most ? v : most) * 255;
  return v > 0 ? (uint32_t)fminf(255, floorf(w + ((float)at + 0.5f) / 64)) : 0;
}
static void take(void *context, int n, GxClass cls, uint32_t *column, uint64_t *wide, int from, int count) {
  Piece *p = context;
  int last = p->kind == DISTORTION ? 1 : 3;
  if (wide || cls != GX_FLOAT || n > last) return;
  memcpy(p->out[n], column, (size_t)count * 4);
  p->shown |= 1u << n;
  if (p->shown != (1u << (last + 1)) - 1) return;
  p->shown = 0;
  for (int k = 0; k < count; k++) {
    int at = from + k;
    uint32_t *to = (uint32_t *)(void *)((char *)p->to + (size_t)(p->y + at / p->columns) * p->row) + p->x0 + at % p->columns;
    GxColor c = {.f = {p->out[0][k], p->out[1][k], p->out[2][k], p->out[3][k]}};
    if (p->kind == DISTORTION) {
      static const GxSampler linear = {.min = 1, .mag = 1};
      float u = c.f[0], v = c.f[1];
      const float where[3] = {(float)((p->there.a * u + p->there.c * v + p->there.tx + 1) / (p->width + 2)), (float)((p->there.b * u + p->there.d * v + p->there.ty + 1) / (p->height + 2)), 0};
      apxg_sample(p->source, &linear, where, 0, 0, NULL, &c);
    }
    // More colour than there is alpha, which adds light on a device, is not kept by a picture of these pixels.
    float a = c.f[3] > 0 ? c.f[3] < 1 ? c.f[3] : 1 : 0;
    if (p->dithers) {
      int x = p->x0 + at % p->columns, y = p->y + at / p->columns;
      *to = dithered(a, 1, x, y) << 24 | dithered(c.f[0], a, x, y) << 16 | dithered(c.f[1], a, x, y) << 8 | dithered(c.f[2], a, x, y);
    } else *to = byte(a, 1) << 24 | byte(c.f[0], a) << 16 | byte(c.f[1], a) << 8 | byte(c.f[2], a);
  }
}
- (void)_apxFilter:(uint32_t *)pixels width:(int)w height:(int)h row:(size_t)row matrix:(CGAffineTransform)m bounds:(CGRect)bounds {
  if (w < 1 || h < 1 || fabs(m.a * m.d - m.b * m.c) < 1e-9) return;
  // The part that there is something to do for: the view, and what was drawn out of it, and as far around as the effect reaches.
  CGRect place = CGRectApplyAffineTransform(bounds, m);
  int x0 = w, y0 = h, x1 = 0, y1 = 0;
  size_t fw = (size_t)w + 2;
  uint32_t *copy = _kind == STYLE ? NULL : calloc(fw * ((size_t)h + 2), 4);
  for (int y = 0; copy && y < h; y++) {
    const uint32_t *line = (const uint32_t *)(void *)((char *)pixels + (size_t)y * row);
    int first = 0, last = w;
    while (first < w && !line[first]) first++;
    if (first == w) continue;
    while (!line[last - 1]) last--;
    memcpy(copy + ((size_t)y + 1) * fw + 1 + first, line + first, (size_t)(last - first) * 4);
    x0 = MIN(x0, first), x1 = MAX(x1, last), y0 = MIN(y0, y), y1 = y + 1;
  }
  if (!CGRectIsEmpty(place)) {
    x0 = (int)MAX(0, MIN(x0, floor(place.origin.x))), y0 = (int)MAX(0, MIN(y0, floor(place.origin.y)));
    x1 = (int)MIN(w, MAX(x1, ceil(CGRectGetMaxX(place)))), y1 = (int)MIN(h, MAX(y1, ceil(CGRectGetMaxY(place))));
  }
  int rx = (int)ceil(fabs(m.a) * _reach.width + fabs(m.c) * _reach.height), ry = (int)ceil(fabs(m.b) * _reach.width + fabs(m.d) * _reach.height);
  x0 = MAX(0, x0 - rx), y0 = MAX(0, y0 - ry), x1 = MIN(w, x1 + rx), y1 = MIN(h, y1 + ry);
  if (x0 >= x1 || y0 >= y1) { free(copy); return; }

  GxTexture source = {.format = apxg_format(80), .type = GX_2D, .levels = 1, .samples = 1, .width = (uint32_t)w + 2, .height = (uint32_t)h + 2, .depth = 1, .slices = 1, .swizzle = {2, 3, 4, 5}};
  source.level[0].data = (uint8_t *)copy, source.level[0].row = fw * 4, source.level[0].image = fw * ((size_t)h + 2) * 4;
  uint64_t handle = copy ? apxg_handle(&source) : 0;
  Given given[256] = {{X, 0, 0}, {Y, 0, 0}};
  int n = 2;
  Given *g = given;
#define PUT(...) do { if (n < 256) g[n++] = (Given){__VA_ARGS__}; } while (0)
  if (_kind == COLOR) for (int k = 0; k < 4; k++) PUT(RED + k, 0, 0);
  if (_kind == LAYER) {
    double sw = w + 2, sh = h + 2;
    const double info[10] = {m.a / sw, m.b / sh, m.c / sw, m.d / sh, (m.tx + 1) / sw, (m.ty + 1) / sh, 0.5 / sw, 0.5 / sh, 1 - 0.5 / sw, 1 - 0.5 / sh};
    PUT(WIDE, 0, handle);
    for (int k = 0; k < 10; k++) PUT(NUMBER, (float)info[k], 0);
  }
  NSMutableArray<NSMutableData *> *memory = [NSMutableArray new], *pictures = [NSMutableArray new];
  GxTexture images[8];
  uint64_t handles[8];
  int nimages = 0;
  for (id a in _arguments) {
    if ([a isKindOfClass:NSString.class]) { const double b[4] = {bounds.origin.x, bounds.origin.y, bounds.size.width, bounds.size.height}; for (int k = 0; k < 4; k++) PUT(NUMBER, (float)b[k], 0); }
    else if (is_image(a) && nimages < 8) {
      CGImageRef i = (__bridge CGImageRef)a;
      size_t iw = CGImageGetWidth(i), ih = CGImageGetHeight(i);
      NSMutableData *own = [NSMutableData dataWithLength:iw * ih * 4];
      CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
      CGContextRef c = CGBitmapContextCreate(own.mutableBytes, iw, ih, 8, iw * 4, space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
      CGContextDrawImage(c, CGRectMake(0, 0, iw, ih), i);
      CGContextRelease(c);
      CGColorSpaceRelease(space);
      [pictures addObject:own];
      images[nimages] = (GxTexture){.format = apxg_format(80), .type = GX_2D, .levels = 1, .samples = 1, .width = (uint32_t)iw, .height = (uint32_t)ih, .depth = 1, .slices = 1, .swizzle = {2, 3, 4, 5}};
      images[nimages].level[0].data = own.mutableBytes, images[nimages].level[0].row = iw * 4, images[nimages].level[0].image = iw * ih * 4;
      handles[nimages] = apxg_handle(&images[nimages]);
      PUT(WIDE, 0, handles[nimages]);
      nimages++;
    } else if ([[a firstObject] isKindOfClass:NSData.class]) {
      NSMutableData *own = [[a firstObject] mutableCopy];
      if (!own.length) own.length = 16;
      [memory addObject:own];
      apxg_memory_add(own.bytes, own.length);
      PUT(WIDE, 0, (uint64_t)(uintptr_t)own.bytes);
      PUT(NUMBER, [a[1] floatValue], 0);
    } else for (NSNumber *v in a) PUT(NUMBER, v.floatValue, 0);
  }
  int ngiven = n, kind = _kind, pieces = (y1 - y0 + 15) / 16;
  CGAffineTransform back = CGAffineTransformInvert(m);
  const GxProgram *program = _function->_program;
  const GxTexture *texture = &source;
  bool dithers = _dithers;
  __block const char *failed = NULL;
  dispatch_apply((size_t)pieces, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t k) {
    int y = y0 + (int)k * 16, rows = MIN(16, y1 - y);
    Piece *p = malloc(sizeof *p);
    *p = (Piece){.given = g, .ngiven = ngiven, .kind = kind, .width = w, .height = h, .x0 = x0, .columns = x1 - x0, .row = row, .from = copy, .from_row = fw, .to = pixels, .back = back, .there = m, .source = texture, .dithers = dithers, .y = y};
    const char *why = apxa_call(program, (x1 - x0) * rows, fill, take, p);
    if (why) failed = why;
    free(p);
  });
  if (failed) apx_gap([NSString stringWithFormat:@"SwiftUI: the shader %@ was stopped: %s", _function.name, failed].UTF8String);
  if (handle) apxg_handle_free(handle);
  while (nimages--) apxg_handle_free(handles[nimages]);
  pictures = nil;
  for (NSData *d in memory) apxg_memory_remove(d.bytes, d.length);
  free(copy);
}
// As a style: the colours of `box` over what the context lets be drawn.
- (void)paintIn:(CGContextRef)c box:(NSValue *)value {
  CGRect box = value.CGRectValue;
  CGRect r = CGRectIntersection(box, CGContextGetClipBoundingBox(c));
  if (CGRectIsEmpty(r)) return;
  CGAffineTransform t = CGContextGetCTM(c);
  double sx = MIN(8, hypot(t.a, t.b)), sy = MIN(8, hypot(t.c, t.d));
  int w = (int)ceil(r.size.width * sx), h = (int)ceil(r.size.height * sy);
  if (w < 1 || h < 1 || w > 8192 || h > 8192) return;
  sx = w / r.size.width, sy = h / r.size.height;
  NSMutableData *pixels = [NSMutableData dataWithLength:(size_t)w * (size_t)h * 4];
  // Images stand with their first row at the largest y.
  CGAffineTransform m = {sx, 0, 0, -sy, -r.origin.x * sx, CGRectGetMaxY(r) * sy};
  [self _apxFilter:pixels.mutableBytes width:w height:h row:(size_t)w * 4 matrix:m bounds:box];
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef own = CGBitmapContextCreate(pixels.mutableBytes, (size_t)w, (size_t)h, 8, (size_t)w * 4, space, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGImageRef image = CGBitmapContextCreateImage(own);
  CGContextDrawImage(c, r, image);
  CGImageRelease(image);
  CGContextRelease(own);
  CGColorSpaceRelease(space);
}
@end
