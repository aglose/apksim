// CGColorSpace, CGColor, CGPattern, CGFunction, CGGradient, CGShading. APX_NO_ARC
#import "CGInternal.h"
#include <math.h>
#include <stdlib.h>
#include <string.h>

// ---- Colour spaces ----

@implementation ApxCGColorSpace
- (void)dealloc {
  [name release];
  [base release];
  free(table);
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGColorSpaceGetTypeID(); }
- (BOOL)isEqual:(id)other {
  if (other == self) return YES;
  if (![other isKindOfClass:[ApxCGColorSpace class]]) return NO;
  ApxCGColorSpace *o = other;
  return o->model == model && o->gamut == gamut && (o->name == name || [o->name isEqualToString:name]) &&
         (o->base == base || [o->base isEqual:base]) && o->last == last && !o->table == !table &&
         (!table || !memcmp(o->table, table, (last + 1) * (size_t)base->components));
}
- (NSUInteger)hash { return model * 31 + gamut; }
- (NSString *)description {
  return [NSString stringWithFormat:@"<CGColorSpace %p> (%@)", (void *)self, name ? name : @"device"];
}
@end

const CFStringRef kCGColorSpaceSRGB = CFSTR("kCGColorSpaceSRGB");
const CFStringRef kCGColorSpaceDisplayP3 = CFSTR("kCGColorSpaceDisplayP3");
const CFStringRef kCGColorSpaceGenericGray = CFSTR("kCGColorSpaceGenericGray");
const CFStringRef kCGColorSpaceGenericRGB = CFSTR("kCGColorSpaceGenericRGB");
const CFStringRef kCGColorSpaceGenericCMYK = CFSTR("kCGColorSpaceGenericCMYK");
const CFStringRef kCGColorSpaceGenericRGBLinear = CFSTR("kCGColorSpaceGenericRGBLinear");
const CFStringRef kCGColorSpaceGenericGrayGamma2_2 = CFSTR("kCGColorSpaceGenericGrayGamma2_2");
const CFStringRef kCGColorSpaceExtendedSRGB = CFSTR("kCGColorSpaceExtendedSRGB");
const CFStringRef kCGColorSpaceLinearSRGB = CFSTR("kCGColorSpaceLinearSRGB");
const CFStringRef kCGColorSpaceExtendedLinearSRGB = CFSTR("kCGColorSpaceExtendedLinearSRGB");
const CFStringRef kCGColorSpaceExtendedGray = CFSTR("kCGColorSpaceExtendedGray");
const CFStringRef kCGColorSpaceLinearGray = CFSTR("kCGColorSpaceLinearGray");
const CFStringRef kCGColorSpaceAdobeRGB1998 = CFSTR("kCGColorSpaceAdobeRGB1998");

CFTypeID CGColorSpaceGetTypeID(void) { return (CFTypeID)[ApxCGColorSpace class]; }

static ApxCGColorSpace *make_space(CGColorSpaceModel model, int n, NSString *name, int gamut) {
  ApxCGColorSpace *s = [[ApxCGColorSpace alloc] init];
  s->model = model;
  s->components = n;
  s->name = [name copy];
  s->gamut = gamut;
  return s;
}

CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void) {
  static ApxCGColorSpace *s;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ s = make_space(kCGColorSpaceModelRGB, 3, nil, 0); });
  return (CGColorSpaceRef)[s retain];
}
CGColorSpaceRef CGColorSpaceCreateDeviceGray(void) {
  static ApxCGColorSpace *s;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ s = make_space(kCGColorSpaceModelMonochrome, 1, nil, 0); });
  return (CGColorSpaceRef)[s retain];
}
CGColorSpaceRef CGColorSpaceCreateDeviceCMYK(void) {
  static ApxCGColorSpace *s;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ s = make_space(kCGColorSpaceModelCMYK, 4, nil, 0); });
  return (CGColorSpaceRef)[s retain];
}
CGColorSpaceRef CGColorSpaceCreateWithName(CFStringRef cfname) {
  static NSMutableDictionary *spaces;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ spaces = [[NSMutableDictionary alloc] init]; });
  NSString *name = (NSString *)cfname;
  if (![name hasPrefix:@"kCGColorSpace"]) return NULL;
  @synchronized(spaces) {
    ApxCGColorSpace *s = [spaces objectForKey:name];
    if (!s) {
      bool gray = [name rangeOfString:@"Gray"].length > 0, cmyk = [name rangeOfString:@"CMYK"].length > 0;
      int gamut = [name rangeOfString:@"P3"].length ? 1 : [name rangeOfString:@"Linear"].length ? 2 : 0;
      s = make_space(gray   ? kCGColorSpaceModelMonochrome
                     : cmyk ? kCGColorSpaceModelCMYK
                            : kCGColorSpaceModelRGB,
                     gray   ? 1
                     : cmyk ? 4
                            : 3,
                     name, gamut);
      [spaces setObject:s forKey:name];
      [s release];
    }
    return (CGColorSpaceRef)[s retain];
  }
}
CGColorSpaceRef CGColorSpaceCreatePattern(CGColorSpaceRef base) {
  ApxCGColorSpace *s = make_space(kCGColorSpaceModelPattern, base ? ((ApxCGColorSpace *)base)->components : 0, nil, 0);
  s->base = [(ApxCGColorSpace *)base retain];
  return (CGColorSpaceRef)s;
}
CGColorSpaceRef CGColorSpaceCreateIndexed(CGColorSpaceRef base, size_t last, const unsigned char *table) {
  CGColorSpaceModel model = CGColorSpaceGetModel(base);
  if (!base || !table || last > 255 || model < kCGColorSpaceModelMonochrome || model > kCGColorSpaceModelCMYK) return NULL;
  ApxCGColorSpace *s = make_space(kCGColorSpaceModelIndexed, 1, nil, 0);
  s->base = [(ApxCGColorSpace *)base retain];
  s->last = last;
  s->table = malloc((last + 1) * (size_t)s->base->components);
  if (!s->table) abort();
  memcpy(s->table, table, (last + 1) * (size_t)s->base->components);
  return (CGColorSpaceRef)s;
}
CGColorSpaceRef CGColorSpaceRetain(CGColorSpaceRef s) { return (CGColorSpaceRef)[(id)s retain]; }
void CGColorSpaceRelease(CGColorSpaceRef s) { [(id)s release]; }
CFStringRef CGColorSpaceGetName(CGColorSpaceRef s) { return s ? (CFStringRef)((ApxCGColorSpace *)s)->name : NULL; }
CFStringRef CGColorSpaceCopyName(CGColorSpaceRef s) {
  return s ? (CFStringRef)[((ApxCGColorSpace *)s)->name copy] : NULL;
}
size_t CGColorSpaceGetNumberOfComponents(CGColorSpaceRef s) { return s ? ((ApxCGColorSpace *)s)->components : 0; }
CGColorSpaceModel CGColorSpaceGetModel(CGColorSpaceRef s) {
  return s ? ((ApxCGColorSpace *)s)->model : kCGColorSpaceModelUnknown;
}
CGColorSpaceRef CGColorSpaceGetBaseColorSpace(CGColorSpaceRef s) {
  return s ? (CGColorSpaceRef)((ApxCGColorSpace *)s)->base : NULL;
}
size_t CGColorSpaceGetColorTableCount(CGColorSpaceRef s) { return s && ((ApxCGColorSpace *)s)->table ? ((ApxCGColorSpace *)s)->last + 1 : 0; }
void CGColorSpaceGetColorTable(CGColorSpaceRef s, uint8_t *table) {
  size_t n = CGColorSpaceGetColorTableCount(s);
  if (n && table) memcpy(table, ((ApxCGColorSpace *)s)->table, n * (size_t)((ApxCGColorSpace *)s)->base->components);
}
bool CGColorSpaceIsWideGamutRGB(CGColorSpaceRef s) { return s && ((ApxCGColorSpace *)s)->gamut == 1; }
bool CGColorSpaceUsesITUR_2100TF(CGColorSpaceRef s) { return false; }
bool CGColorSpaceIsHDR(CGColorSpaceRef s) { return false; }
bool CGColorSpaceUsesExtendedRange(CGColorSpaceRef s) { return s && [((ApxCGColorSpace *)s)->name rangeOfString:@"Extended"].length > 0; }
bool CGColorSpaceSupportsOutput(CGColorSpaceRef s) { return CGColorSpaceGetModel(s) <= kCGColorSpaceModelCMYK; }

static CGFloat clamp(CGFloat v) { return v < 0 || isnan(v) ? 0 : v > 1 ? 1 : v; }
static CGFloat linear(CGFloat v) { return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4); }
static CGFloat gamma_(CGFloat v) { return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055; }

// Components (alpha last) to sRGB. The runner's screen is sRGB: wider colours are clipped to it.
static void to_srgb(ApxCGColorSpace *s, const CGFloat *c, CGFloat out[4]) {
  CGColorSpaceModel model = s ? s->model : kCGColorSpaceModelRGB;
  if (model == kCGColorSpaceModelMonochrome) {
    CGFloat v = s->gamut == 2 ? gamma_(clamp(c[0])) : clamp(c[0]);
    out[0] = out[1] = out[2] = v;
    out[3] = clamp(c[1]);
  } else if (model == kCGColorSpaceModelCMYK) {
    for (int i = 0; i < 3; i++) out[i] = (1 - clamp(c[i])) * (1 - clamp(c[3]));
    out[3] = clamp(c[4]);
  } else if (model == kCGColorSpaceModelRGB) {
    CGFloat r = c[0], g = c[1], b = c[2];
    if (s && s->gamut == 1) {
      r = linear(clamp(r)), g = linear(clamp(g)), b = linear(clamp(b));
      CGFloat x = 1.2249401762805598 * r - 0.2249401762805598 * g;
      CGFloat y = -0.0420569547096881 * r + 1.0420569547096881 * g;
      CGFloat z = -0.0196375545903344 * r - 0.0786360455506319 * g + 1.0982736001409663 * b;
      r = gamma_(clamp(x)), g = gamma_(clamp(y)), b = gamma_(clamp(z));
    } else if (s && s->gamut == 2) {
      r = gamma_(clamp(r)), g = gamma_(clamp(g)), b = gamma_(clamp(b));
    }
    out[0] = clamp(r), out[1] = clamp(g), out[2] = clamp(b), out[3] = clamp(c[3]);
  } else if (model == kCGColorSpaceModelIndexed && s->table) {
    size_t n = (size_t)s->base->components, i = (size_t)fmin(fmax(c[0], 0) + 0.5, s->last);
    CGFloat own[5] = {0};
    for (size_t k = 0; k < n; k++) own[k] = s->table[i * n + k] / 255.0;
    own[n] = c[1];
    to_srgb(s->base, own, out);
  } else {
    out[0] = out[1] = out[2] = 0.5;
    out[3] = 1;
  }
}

// ---- Colours ----

@implementation ApxCGColor
- (void)dealloc {
  [space release];
  [pattern release];
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGColorGetTypeID(); }
- (BOOL)isEqual:(id)other {
  return other == self ||
         ([other isKindOfClass:[ApxCGColor class]] && CGColorEqualToColor((CGColorRef)self, (CGColorRef)other));
}
- (NSUInteger)hash {
  NSUInteger h = 0;
  for (int i = 0; i < 5; i++) h = h * 31 + (NSUInteger)(c[i] * 255);
  return h;
}
- (NSString *)description {
  NSMutableString *s = [NSMutableString stringWithFormat:@"<CGColor %p> [%@] (", (void *)self, space];
  for (size_t i = 0; i < CGColorGetNumberOfComponents((CGColorRef)self); i++) [s appendFormat:@" %g", c[i]];
  [s appendString:@" )"];
  return s;
}
@end

CFTypeID CGColorGetTypeID(void) { return (CFTypeID)[ApxCGColor class]; }

CGColorRef CGColorCreate(CGColorSpaceRef space, const CGFloat *components) {
  if (!space || !components) return NULL;
  ApxCGColor *c = [[ApxCGColor alloc] init];
  c->space = [(ApxCGColorSpace *)space retain];
  int n = c->space->model == kCGColorSpaceModelPattern ? 1 : c->space->components + 1;
  memcpy(c->c, components, (n > 5 ? 5 : n) * sizeof(CGFloat));
  return (CGColorRef)c;
}
static CGColorRef named(CFStringRef name, const CGFloat *components) {
  CGColorSpaceRef s = CGColorSpaceCreateWithName(name);
  CGColorRef c = CGColorCreate(s, components);
  CGColorSpaceRelease(s);
  return c;
}
CGColorRef CGColorCreateGenericGray(CGFloat gray, CGFloat alpha) {
  return named(kCGColorSpaceGenericGray, (CGFloat[]){gray, alpha});
}
CGColorRef CGColorCreateGenericGrayGamma2_2(CGFloat gray, CGFloat alpha) {
  return named(kCGColorSpaceGenericGrayGamma2_2, (CGFloat[]){gray, alpha});
}
CGColorRef CGColorCreateGenericRGB(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
  return named(kCGColorSpaceGenericRGB, (CGFloat[]){r, g, b, a});
}
CGColorRef CGColorCreateSRGB(CGFloat r, CGFloat g, CGFloat b, CGFloat a) {
  return named(kCGColorSpaceSRGB, (CGFloat[]){r, g, b, a});
}
CGColorRef CGColorCreateGenericCMYK(CGFloat c, CGFloat m, CGFloat y, CGFloat k, CGFloat a) {
  return named(kCGColorSpaceGenericCMYK, (CGFloat[]){c, m, y, k, a});
}
CGColorRef CGColorCreateWithPattern(CGColorSpaceRef space, CGPatternRef pattern, const CGFloat *components) {
  if (!space || !pattern || !components) return NULL;
  ApxCGColor *c = [[ApxCGColor alloc] init];
  c->space = [(ApxCGColorSpace *)space retain];
  c->pattern = [(ApxCGPattern *)pattern retain];
  int n = c->pattern->colored ? 1 : c->space->components + 1;
  memcpy(c->c, components, (n > 5 ? 5 : n) * sizeof(CGFloat));
  return (CGColorRef)c;
}
CGColorRef CGColorRetain(CGColorRef c) { return (CGColorRef)[(id)c retain]; }
void CGColorRelease(CGColorRef c) { [(id)c release]; }
CGColorRef CGColorCreateCopy(CGColorRef c) { return CGColorRetain(c); }

size_t CGColorGetNumberOfComponents(CGColorRef color) {
  ApxCGColor *c = (ApxCGColor *)color;
  if (!c) return 0;
  return c->pattern && c->pattern->colored ? 1 : c->space->components + 1;
}
const CGFloat *CGColorGetComponents(CGColorRef c) { return c ? ((ApxCGColor *)c)->c : NULL; }
CGFloat CGColorGetAlpha(CGColorRef c) { return c ? ((ApxCGColor *)c)->c[CGColorGetNumberOfComponents(c) - 1] : 0; }
CGColorSpaceRef CGColorGetColorSpace(CGColorRef c) { return c ? (CGColorSpaceRef)((ApxCGColor *)c)->space : NULL; }
CGPatternRef CGColorGetPattern(CGColorRef c) { return c ? (CGPatternRef)((ApxCGColor *)c)->pattern : NULL; }

CGColorRef CGColorCreateCopyWithAlpha(CGColorRef color, CGFloat alpha) {
  if (!color) return NULL;
  ApxCGColor *from = (ApxCGColor *)color, *c = [[ApxCGColor alloc] init];
  c->space = [from->space retain];
  c->pattern = [from->pattern retain];
  memcpy(c->c, from->c, sizeof c->c);
  c->c[CGColorGetNumberOfComponents(color) - 1] = alpha;
  return (CGColorRef)c;
}

bool CGColorEqualToColor(CGColorRef a, CGColorRef b) {
  if (a == b) return true;
  if (!a || !b) return false;
  ApxCGColor *x = (ApxCGColor *)a, *y = (ApxCGColor *)b;
  if (x->pattern != y->pattern || ![x->space isEqual:y->space]) return false;
  size_t n = CGColorGetNumberOfComponents(a);
  if (n != CGColorGetNumberOfComponents(b)) return false;
  for (size_t i = 0; i < n; i++)
    if (x->c[i] != y->c[i]) return false;
  return true;
}

bool ApxCGColorGetRGBA(CGColorRef color, CGFloat rgba[4]) {
  ApxCGColor *c = (ApxCGColor *)color;
  if (!c) {
    rgba[0] = rgba[1] = rgba[2] = rgba[3] = 0;
    return true;
  }
  if (c->pattern && c->pattern->colored) {
    rgba[0] = rgba[1] = rgba[2] = 0.5;
    rgba[3] = c->c[0];
    return false;
  }
  to_srgb(c->pattern ? c->space->base : c->space, c->c, rgba);
  return !c->pattern;
}

void ApxCGColorSpaceToSRGB(ApxCGColorSpace *s, const CGFloat *c, CGFloat out[4]) { to_srgb(s, c, out); }
void ApxColorToSRGB(CGColorSpaceRef s, const CGFloat *c, CGFloat rgba[4]) { to_srgb((ApxCGColorSpace *)s, c, rgba); }
bool ApxColorFromSRGB(CGColorSpaceRef s, const CGFloat rgba[4], CGFloat c[5]) { return ApxCGColorSpaceFromSRGB((ApxCGColorSpace *)s, rgba, c); }
bool ApxCGColorSpaceFromSRGB(ApxCGColorSpace *s, const CGFloat rgba[4], CGFloat c[5]) {
  memcpy(c, rgba, 4 * sizeof *c);
  switch (s->model) {
    case kCGColorSpaceModelMonochrome:
      c[0] = 0.30 * c[0] + 0.59 * c[1] + 0.11 * c[2];
      c[1] = c[3];
      break;
    case kCGColorSpaceModelCMYK: {
      CGFloat k = 1 - fmax(c[0], fmax(c[1], c[2]));
      c[4] = c[3];
      for (int i = 0; i < 3; i++) c[i] = k >= 1 ? 0 : (1 - c[i] - k) / (1 - k);
      c[3] = k;
      break;
    }
    case kCGColorSpaceModelRGB:
      if (s->gamut == 1) {
        CGFloat r = linear(c[0]), g = linear(c[1]), b = linear(c[2]);
        c[0] = gamma_(0.8224619687143623 * r + 0.1775380312856377 * g);
        c[1] = gamma_(0.0331941988509616 * r + 0.9668058011490384 * g);
        c[2] = gamma_(0.0170826307211200 * r + 0.0723974407397101 * g + 0.9105199285391699 * b);
      } else if (s->gamut == 2) {
        for (int i = 0; i < 3; i++) c[i] = linear(c[i]);
      }
      break;
    default: return false;
  }
  return true;
}

CGColorRef CGColorCreateCopyByMatchingToColorSpace(CGColorSpaceRef space, CGColorRenderingIntent intent,
                                                   CGColorRef color, CFDictionaryRef options) {
  if (!space || !color || ((ApxCGColor *)color)->pattern) return NULL;
  if ([(id)space isEqual:((ApxCGColor *)color)->space]) return CGColorRetain(color);
  CGFloat rgba[4], c[5];
  ApxCGColorGetRGBA(color, rgba);
  if (!ApxCGColorSpaceFromSRGB((ApxCGColorSpace *)space, rgba, c)) return NULL;
  return CGColorCreate(space, c);
}

// ---- Patterns ----

@implementation ApxCGPattern
- (void)dealloc {
  if (callbacks.releaseInfo) callbacks.releaseInfo(info);
  CGImageRelease(image);
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGPatternGetTypeID(); }
@end

CFTypeID CGPatternGetTypeID(void) { return (CFTypeID)[ApxCGPattern class]; }
CGPatternRef CGPatternCreate(void *info, CGRect bounds, CGAffineTransform matrix, CGFloat xStep, CGFloat yStep,
                             CGPatternTiling tiling, bool isColored, const CGPatternCallbacks *callbacks) {
  if (!callbacks || !callbacks->drawPattern) return NULL;
  ApxCGPattern *p = [[ApxCGPattern alloc] init];
  p->info = info;
  p->bounds = CGRectStandardize(bounds);
  p->matrix = matrix;
  p->xStep = xStep == 0 ? bounds.size.width : fabs(xStep);
  p->yStep = yStep == 0 ? bounds.size.height : fabs(yStep);
  p->colored = isColored;
  p->callbacks = *callbacks;
  return (CGPatternRef)p;
}
CGPatternRef CGPatternRetain(CGPatternRef p) { return (CGPatternRef)[(id)p retain]; }
void CGPatternRelease(CGPatternRef p) { [(id)p release]; }

CGColorRef ApxCGColorCreateWithPatternImage(CGImageRef image, CGFloat scale) {
  if (!image) return NULL;
  ApxCGPattern *p = [[ApxCGPattern alloc] init];
  p->image = CGImageRetain(image);
  p->scale = scale > 0 ? scale : 1;
  p->colored = true;
  p->matrix = CGAffineTransformIdentity;
  p->bounds = CGRectMake(0, 0, CGImageGetWidth(image) / p->scale, CGImageGetHeight(image) / p->scale);
  p->xStep = p->bounds.size.width;
  p->yStep = p->bounds.size.height;
  CGColorSpaceRef space = CGColorSpaceCreatePattern(NULL);
  CGColorRef color = CGColorCreateWithPattern(space, (CGPatternRef)p, (CGFloat[]){1});
  CGColorSpaceRelease(space);
  [p release];
  return color;
}

// ---- Functions ----

@implementation ApxCGFunction
- (void)dealloc {
  if (callbacks.releaseInfo) callbacks.releaseInfo(info);
  free(range);
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGFunctionGetTypeID(); }
@end

CFTypeID CGFunctionGetTypeID(void) { return (CFTypeID)[ApxCGFunction class]; }
CGFunctionRef CGFunctionCreate(void *info, size_t inputs, const CGFloat *domain, size_t outputs, const CGFloat *range,
                               const CGFunctionCallbacks *callbacks) {
  if (!callbacks || !callbacks->evaluate) return NULL;
  ApxCGFunction *f = [[ApxCGFunction alloc] init];
  f->info = info;
  f->inputs = inputs;
  f->outputs = outputs;
  f->domain[0] = domain ? domain[0] : 0;
  f->domain[1] = domain ? domain[1] : 1;
  if (range) {
    f->range = malloc(outputs * 2 * sizeof(CGFloat));
    memcpy(f->range, range, outputs * 2 * sizeof(CGFloat));
  }
  f->callbacks = *callbacks;
  return (CGFunctionRef)f;
}
CGFunctionRef CGFunctionRetain(CGFunctionRef f) { return (CGFunctionRef)[(id)f retain]; }
void CGFunctionRelease(CGFunctionRef f) { [(id)f release]; }

// ---- Gradients and shadings ----

@implementation ApxCGGradient
- (void)dealloc {
  free(stops);
  [super dealloc];
}
- (CFTypeID)_cfTypeID { return CGGradientGetTypeID(); }
@end
@implementation ApxCGShading
- (CFTypeID)_cfTypeID { return CGShadingGetTypeID(); }
@end

CFTypeID CGGradientGetTypeID(void) { return (CFTypeID)[ApxCGGradient class]; }

static void sort_stops(ApxCGGradient *g) {  // stable: equal locations are a hard edge
  for (size_t i = 1; i < g->count; i++) {
    ApxStop s = g->stops[i];
    size_t k = i;
    for (; k && g->stops[k - 1].at > s.at; k--) g->stops[k] = g->stops[k - 1];
    g->stops[k] = s;
  }
}

CGGradientRef CGGradientCreateWithColorComponents(CGColorSpaceRef space, const CGFloat *components,
                                                  const CGFloat *locations, size_t count) {
  if (!space || !components || !count) return NULL;
  ApxCGGradient *g = [[ApxCGGradient alloc] init];
  size_t n = CGColorSpaceGetNumberOfComponents(space) + 1;
  g->count = count;
  g->stops = calloc(count, sizeof(ApxStop));
  for (size_t i = 0; i < count; i++) {
    g->stops[i].at = locations ? clamp(locations[i]) : count > 1 ? (CGFloat)i / (count - 1) : 0;
    to_srgb((ApxCGColorSpace *)space, components + i * n, g->stops[i].rgba);
  }
  sort_stops(g);
  return (CGGradientRef)g;
}

CGGradientRef CGGradientCreateWithColors(CGColorSpaceRef space, CFArrayRef colors, const CGFloat *locations) {
  NSArray *list = (NSArray *)colors;
  size_t count = [list count];
  if (!count) return NULL;
  ApxCGGradient *g = [[ApxCGGradient alloc] init];
  g->count = count;
  g->stops = calloc(count, sizeof(ApxStop));
  for (size_t i = 0; i < count; i++) {
    g->stops[i].at = locations ? clamp(locations[i]) : count > 1 ? (CGFloat)i / (count - 1) : 0;
    id c = [list objectAtIndex:i];
    if ([c isKindOfClass:[ApxCGColor class]]) ApxCGColorGetRGBA((CGColorRef)c, g->stops[i].rgba);
  }
  sort_stops(g);
  return (CGGradientRef)g;
}
CGGradientRef CGGradientRetain(CGGradientRef g) { return (CGGradientRef)[(id)g retain]; }
void CGGradientRelease(CGGradientRef g) { [(id)g release]; }

CFTypeID CGShadingGetTypeID(void) { return (CFTypeID)[ApxCGShading class]; }

static CGShadingRef make_shading(CGColorSpaceRef space, CGFunctionRef function, bool extendStart, bool extendEnd) {
  ApxCGFunction *f = (ApxCGFunction *)function;
  size_t n = CGColorSpaceGetNumberOfComponents(space) + 1;
  if (!space || !f || f->inputs != 1 || f->outputs != n || n > 5) return NULL;
  ApxCGShading *s = [[ApxCGShading alloc] init];
  s->shading = true;
  s->extendStart = extendStart;
  s->extendEnd = extendEnd;
  s->count = 129;
  s->stops = calloc(s->count, sizeof(ApxStop));
  for (size_t i = 0; i < s->count; i++) {
    CGFloat at = (CGFloat)i / (s->count - 1), in = f->domain[0] + (f->domain[1] - f->domain[0]) * at, out[5] = {0};
    f->callbacks.evaluate(f->info, &in, out);
    for (size_t k = 0; f->range && k < n; k++) out[k] = fmin(fmax(out[k], f->range[2 * k]), f->range[2 * k + 1]);
    s->stops[i].at = at;
    to_srgb((ApxCGColorSpace *)space, out, s->stops[i].rgba);
  }
  return (CGShadingRef)s;
}
CGShadingRef CGShadingCreateAxial(CGColorSpaceRef space, CGPoint start, CGPoint end, CGFunctionRef function,
                                  bool extendStart, bool extendEnd) {
  CGShadingRef ref = make_shading(space, function, extendStart, extendEnd);
  ApxCGShading *s = (ApxCGShading *)ref;
  if (s) s->start = start, s->end = end;
  return ref;
}
CGShadingRef CGShadingCreateRadial(CGColorSpaceRef space, CGPoint start, CGFloat r0, CGPoint end, CGFloat r1,
                                   CGFunctionRef function, bool extendStart, bool extendEnd) {
  CGShadingRef ref = make_shading(space, function, extendStart, extendEnd);
  ApxCGShading *s = (ApxCGShading *)ref;
  if (s) s->radial = true, s->start = start, s->end = end, s->startRadius = r0, s->endRadius = r1;
  return ref;
}
CGShadingRef CGShadingRetain(CGShadingRef s) { return (CGShadingRef)[(id)s retain]; }
void CGShadingRelease(CGShadingRef s) { [(id)s release]; }
