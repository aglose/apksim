// CIFilter: a table of the filters that are there, each with its inputs, their defaults and a block that makes the output.
// Any other name gives nil, as it does for a name Core Image does not know, and a gap.
#import "CoreImage_Private.h"
#import <CoreImage/CIFilterBuiltins.h>
#import <CoreImage/CIFilterConstructor.h>
#include "Barcodes.h"
#include "QRCode.h"
#include <math.h>

#define NAME(name, value) NSString *const name = @value;
NAME(kCIOutputImageKey, "outputImage") NAME(kCIInputImageKey, "inputImage") NAME(kCIInputBackgroundImageKey, "inputBackgroundImage")
NAME(kCIInputMaskImageKey, "inputMaskImage") NAME(kCIInputTimeKey, "inputTime") NAME(kCIInputTransformKey, "inputTransform")
NAME(kCIInputScaleKey, "inputScale") NAME(kCIInputAspectRatioKey, "inputAspectRatio") NAME(kCIInputCenterKey, "inputCenter")
NAME(kCIInputRadiusKey, "inputRadius") NAME(kCIInputAngleKey, "inputAngle") NAME(kCIInputWidthKey, "inputWidth")
NAME(kCIInputSharpnessKey, "inputSharpness") NAME(kCIInputIntensityKey, "inputIntensity") NAME(kCIInputEVKey, "inputEV")
NAME(kCIInputSaturationKey, "inputSaturation") NAME(kCIInputColorKey, "inputColor") NAME(kCIInputBrightnessKey, "inputBrightness")
NAME(kCIInputContrastKey, "inputContrast") NAME(kCIInputExtentKey, "inputExtent") NAME(kCIInputTargetImageKey, "inputTargetImage")
NAME(kCIAttributeFilterName, "CIAttributeFilterName") NAME(kCIAttributeFilterDisplayName, "CIAttributeFilterDisplayName")
NAME(kCIAttributeFilterCategories, "CIAttributeFilterCategories") NAME(kCIAttributeClass, "CIAttributeClass") NAME(kCIAttributeType, "CIAttributeType")
NAME(kCIAttributeMin, "CIAttributeMin") NAME(kCIAttributeMax, "CIAttributeMax") NAME(kCIAttributeSliderMin, "CIAttributeSliderMin")
NAME(kCIAttributeSliderMax, "CIAttributeSliderMax") NAME(kCIAttributeDefault, "CIAttributeDefault") NAME(kCIAttributeIdentity, "CIAttributeIdentity")
NAME(kCIAttributeName, "CIAttributeName") NAME(kCIAttributeDisplayName, "CIAttributeDisplayName")
NAME(kCICategoryBlur, "CICategoryBlur") NAME(kCICategoryColorAdjustment, "CICategoryColorAdjustment") NAME(kCICategoryColorEffect, "CICategoryColorEffect")
NAME(kCICategoryCompositeOperation, "CICategoryCompositeOperation") NAME(kCICategoryGenerator, "CICategoryGenerator")
NAME(kCICategoryGeometryAdjustment, "CICategoryGeometryAdjustment") NAME(kCICategoryBuiltIn, "CICategoryBuiltIn")
NAME(kCICategoryStillImage, "CICategoryStillImage")

// The level of these is a number, and that of a QR code a letter: the same names, so they need a class of their own.
@interface ApxNumberedCodeFilter : CIFilter
@end
typedef CIImage *(^Make)(CIFilter *f, CIImage *image);
@interface ApxFilterKind : NSObject {
 @public
  NSString *category;
  NSArray<NSString *> *inputs;
  NSDictionary<NSString *, id> *defaults;
  Make make;
}
@end
@implementation ApxFilterKind
@end

static float number(CIFilter *f, NSString *key) { return [[f valueForKey:key] floatValue]; }
static F4 vector(CIFilter *f, NSString *key) {
  CIVector *v = [f valueForKey:key];
  return (F4){(float)v.X, (float)v.Y, (float)v.Z, (float)v.W};
}
static float light(F4 c) { return 0.2126f * c.x + 0.7152f * c.y + 0.0722f * c.z; }
static F4 mix3(F4 a, F4 b, float t) {
  F4 c = a + (b - a) * t;
  c.w = a.w;
  return c;
}
static F4 with_alpha(F4 c, float a) { c.w = a; return c; }

// ---- The hue, saturation, color and luminosity modes, as the PDF specification has them ----
static F4 with_light(F4 c, float want) {
  c += want - light(c);
  float l = light(c), low = fminf(c.x, fminf(c.y, c.z)), high = fmaxf(c.x, fmaxf(c.y, c.z));
  if (low < 0) c = l + (c - l) * (l / (l - low));
  if (high > 1) c = l + (c - l) * ((1 - l) / (high - l));
  return c;
}
static float spread(F4 c) { return fmaxf(c.x, fmaxf(c.y, c.z)) - fminf(c.x, fminf(c.y, c.z)); }
static F4 with_spread(F4 c, float want) {
  float low = fminf(c.x, fminf(c.y, c.z)), have = spread(c);
  return have > 0 ? (c - low) * (want / have) : (F4)0;
}

// One pixel for each module, `tall` of them for each row, and white around them all.
static CIImage *modules_of(NSData *dark, int w, int h, int tall, int quiet) {
  return [[CIImage _apxWithExtent:CGRectMake(0, 0, w + 2 * quiet, (CGFloat)h * tall + 2 * quiet) fill:^(F4 *out, Tile t) {
    const uint8_t *modules = dark.bytes;
    for (long i = 0; i < t.w * t.h; i++) {
      long x = t.x + i % t.w - quiet, y = (long)h * tall + quiet - 1 - (t.y + i / t.w);  // the first row is the uppermost
      bool on = x >= 0 && y >= 0 && x < w && y / tall < h && modules[y / tall * w + x];
      out[i] = on ? (F4){0, 0, 0, 1} : (F4){1, 1, 1, 1};
    }
  }] _apxSharp];
}
static CIImage *modules(NSData *dark, int side) { return modules_of(dark, side, side, 1, 1); }
static NSData *taken(uint8_t *dark, int count) { return [NSData dataWithBytesNoCopy:dark length:(NSUInteger)count freeWhenDone:YES]; }
static double told(CIFilter *f, NSString *key, double usual) {
  id v = [f valueForKey:key];
  double d = [v isKindOfClass:[NSNumber class]] ? [v doubleValue] : usual;
  return d > -1e6 && d < 1e6 ? d : usual;
}
static NSData *message_of(CIFilter *f) {
  id m = [f valueForKey:@"inputMessage"];
  return [m isKindOfClass:[NSData class]] ? m : nil;
}
// UNDOCUMENTED: that a message with other characters than those of ASCII gives no picture, and that the quiet space is above and below, too.
static CIImage *bars(CIFilter *f) {
  NSData *m = message_of(f);
  int width, quiet = (int)MAX(0, MIN(told(f, @"inputQuietSpace", 7), 100)), height = (int)MAX(1, MIN(told(f, @"inputBarcodeHeight", 32), 10000));
  uint8_t *dark = apx_code128_make(m.bytes, m.length, &width);
  return dark ? modules_of(taken(dark, width), width, 1, height, quiet) : nil;
}
static CIImage *aztec(CIFilter *f) {
  NSData *m = message_of(f);
  int side, compact = [f valueForKey:@"inputCompactStyle"] ? told(f, @"inputCompactStyle", 0) != 0 : -1;
  uint8_t *dark = apx_aztec_make(m.bytes, m.length, (int)told(f, @"inputCorrectionLevel", 23), (int)told(f, @"inputLayers", 0), compact, &side);
  return dark ? modules(taken(dark, side * side), side) : nil;
}
// UNDOCUMENTED: that a row is three modules high, which is the least that the standard advises, and the white of two modules around it. The modes
// are 1 for the shortest, 2 for digits, 3 for text and 4 for bytes.
enum { ROW = 3, AROUND = 2 };
static CIImage *stacked(CIFilter *f) {
  NSData *m = message_of(f);
  int (^whole)(NSString *) = ^(NSString *key) { return (int)MAX(0, told(f, key, 0)); };
  ApxStackedRules r = {.level = (int)told(f, @"inputCorrectionLevel", -1), .rows = whole(@"inputRows"), .columns = whole(@"inputDataColumns"),
                       .ratio = told(f, @"inputPreferredAspectRatio", 3), .least_width = whole(@"inputMinWidth"), .most_width = whole(@"inputMaxWidth"),
                       .least_height = whole(@"inputMinHeight"), .most_height = whole(@"inputMaxHeight"), .tall = ROW, .mode = MAX(0, whole(@"inputCompactionMode") - 1),
                       .compact = whole(@"inputCompactStyle") != 0, .tell = whole(@"inputAlwaysSpecifyCompaction") != 0};
  if (!(r.ratio > 0)) r.ratio = 3;
  if (r.rows > 90 || r.columns > 30 || r.mode > 3) return nil;
  int width, rows;
  uint8_t *dark = apx_stacked_make(m.bytes, m.length, &r, &width, &rows);
  return dark ? modules_of(taken(dark, width * rows), width, rows, ROW, AROUND) : nil;
}
static CIImage *qr_code(NSData *message, NSString *level) {
  NSUInteger which = [@"LMQH" rangeOfString:level ?: @"M"].location;
  if (![message isKindOfClass:[NSData class]] || which == NSNotFound) return nil;
  NSMutableData *dark = [NSMutableData dataWithLength:APX_QR_MOST * APX_QR_MOST];
  int side = apx_qr_code(message.bytes, message.length, (int)which, -1, dark.mutableBytes);
  if (!side) return nil;  // there is no code for so many
  return modules(dark, side);
}
static CIImage *code_of(CIBarcodeDescriptor *d) {
  if ([d isKindOfClass:[CIAztecCodeDescriptor class]]) {
    CIAztecCodeDescriptor *a = (CIAztecCodeDescriptor *)d;
    int side;
    uint8_t *dark = apx_aztec_words(a.errorCorrectedPayload.bytes, a.errorCorrectedPayload.length, (int)a.dataCodewordCount, (int)a.layerCount, a.isCompact, &side);
    return dark ? modules(taken(dark, side * side), side) : nil;
  }
  if ([d isKindOfClass:[CIPDF417CodeDescriptor class]]) {  // its words have two bytes each, and the first one says how many there are
    CIPDF417CodeDescriptor *p = (CIPDF417CodeDescriptor *)d;
    const uint8_t *b = p.errorCorrectedPayload.bytes;
    int words[928], count = (int)MIN(p.errorCorrectedPayload.length / 2, 928), width;
    for (int i = 0; i < count; i++) words[i] = b[2 * i] << 8 | b[2 * i + 1];
    if (!count || words[0] > count) return nil;
    uint8_t *dark = apx_stacked_words(words, words[0], (int)p.rowCount, (int)p.columnCount, p.isCompact, &width);
    return dark ? modules_of(taken(dark, width * (int)p.rowCount), width, (int)p.rowCount, ROW, AROUND) : nil;
  }
  if (![d isKindOfClass:[CIQRCodeDescriptor class]]) {
    if (d) apx_gap("CIBarcodeGenerator: Data Matrix codes");
    return nil;
  }
  CIQRCodeDescriptor *q = (CIQRCodeDescriptor *)d;
  NSMutableData *dark = [NSMutableData dataWithLength:APX_QR_MOST * APX_QR_MOST];
  static const char levels[] = "LMQH";
  const char *level = strchr(levels, (int)q.errorCorrectionLevel);
  int side = level ? apx_qr_words(q.errorCorrectedPayload.bytes, q.errorCorrectedPayload.length, (int)q.symbolVersion, (int)(level - levels), q.maskPattern, dark.mutableBytes) : 0;
  return side ? modules(dark, side) : nil;
}

static NSMutableDictionary<NSString *, ApxFilterKind *> *kinds;
static void add(NSString *category, NSString *name, NSArray *inputs, NSDictionary *defaults, Make make) {
  ApxFilterKind *k = [ApxFilterKind new];
  k->category = category;
  k->inputs = inputs;
  k->defaults = defaults;
  k->make = make;
  kinds[name] = k;
}
static void add_over(NSString *name, F4 (^f)(F4 front, F4 back)) {
  add(kCICategoryCompositeOperation, name, @[ kCIInputImageKey, kCIInputBackgroundImageKey ], @{},
      ^(CIFilter *o, CIImage *i) { return apx_ci_combine(i, [o valueForKey:kCIInputBackgroundImageKey], f); });
}
// f on colors that are not premultiplied; where only one image covers, it shows.
static void add_blend(NSString *name, F4 (^f)(F4 front, F4 back)) {
  add_over(name, ^F4(F4 s, F4 b) {
    if (s.w <= 0) return b;
    if (b.w <= 0) return s;
    F4 c = f(s / s.w, b / b.w) * (s.w * b.w) + s * (1 - b.w) + b * (1 - s.w);
    return with_alpha(c, s.w + b.w - s.w * b.w);
  });
}
static void add_each(NSString *name, float (*f)(float s, float b)) {
  add_blend(name, ^F4(F4 s, F4 b) { return (F4){f(s.x, b.x), f(s.y, b.y), f(s.z, b.z), 1}; });
}
static void add_color(NSString *category, NSString *name, NSArray *inputs, NSDictionary *defaults, F4 (^(^with)(CIFilter *))(F4)) {
  add(category, name, [@[ kCIInputImageKey ] arrayByAddingObjectsFromArray:inputs], defaults,
      ^(CIFilter *f, CIImage *i) { return apx_ci_map(i, with(f)); });
}
static float multiply(float s, float b) { return s * b; }
static float screen(float s, float b) { return s + b - s * b; }
static float hard_light(float s, float b) { return s <= 0.5f ? 2 * s * b : screen(2 * s - 1, b); }
static float overlay(float s, float b) { return hard_light(b, s); }
static float soft_light(float s, float b) {
  if (s <= 0.5f) return b - (1 - 2 * s) * b * (1 - b);
  float d = b <= 0.25f ? ((16 * b - 12) * b + 4) * b : sqrtf(b);
  return b + (2 * s - 1) * (d - b);
}
static float darken(float s, float b) { return fminf(s, b); }
static float lighten(float s, float b) { return fmaxf(s, b); }
static float dodge(float s, float b) { return b <= 0 ? 0 : s >= 1 ? 1 : fminf(1, b / (1 - s)); }
static float burn(float s, float b) { return b >= 1 ? 1 : s <= 0 ? 0 : 1 - fminf(1, (1 - b) / s); }
static float difference(float s, float b) { return fabsf(s - b); }
static float exclusion(float s, float b) { return s + b - 2 * s * b; }
static float linear_burn(float s, float b) { return fmaxf(s + b - 1, 0); }
static float linear_dodge(float s, float b) { return fminf(s + b, 1); }
static float linear_light(float s, float b) { return fminf(fmaxf(b + 2 * s - 1, 0), 1); }
static float pin_light(float s, float b) { return s <= 0.5f ? fminf(b, 2 * s) : fmaxf(b, 2 * s - 1); }
static float vivid_light(float s, float b) { return s <= 0.5f ? burn(2 * s, b) : dodge(2 * s - 1, b); }
static float hard_mix(float s, float b) { return s + b >= 1 ? 1 : 0; }
static float subtract(float s, float b) { return fmaxf(b - s, 0); }
static float divide(float s, float b) { return s <= 0 ? (b <= 0 ? 0 : 1) : fminf(b / s, 1); }

static CIImage *turned(CIImage *i, double angle) {
  // Turned about the middle, enlarged until the turned picture covers the old frame, and cut to it.
  CGRect r = i.extent;
  double c = fabs(cos(angle)), s = fabs(sin(angle)), w = r.size.width, h = r.size.height, k = MAX((w * c + h * s) / w, (w * s + h * c) / h);
  CGAffineTransform t = CGAffineTransformMakeTranslation(CGRectGetMidX(r), CGRectGetMidY(r));
  t = CGAffineTransformTranslate(CGAffineTransformScale(CGAffineTransformRotate(t, -angle), k, k), -CGRectGetMidX(r), -CGRectGetMidY(r));
  return [[i imageByApplyingTransform:t] imageByCroppingToRect:r];
}
static void add_all(void) {
  kinds = [NSMutableDictionary dictionary];
  // Compositing
  add_over(@"CISourceOverCompositing", ^F4(F4 s, F4 b) { return s + b * (1 - s.w); });
  add_over(@"CISourceInCompositing", ^F4(F4 s, F4 b) { return s * b.w; });
  add_over(@"CISourceOutCompositing", ^F4(F4 s, F4 b) { return s * (1 - b.w); });
  add_over(@"CISourceAtopCompositing", ^F4(F4 s, F4 b) { return s * b.w + b * (1 - s.w); });
  add_over(@"CIAdditionCompositing", ^F4(F4 s, F4 b) { F4 c = s + b; return with_alpha(c, fminf(c.w, 1)); });
  add_over(@"CIMultiplyCompositing", ^F4(F4 s, F4 b) { return s * b; });
  add_over(@"CIMaximumCompositing", ^F4(F4 s, F4 b) { return (F4){fmaxf(s.x, b.x), fmaxf(s.y, b.y), fmaxf(s.z, b.z), fmaxf(s.w, b.w)}; });
  add_over(@"CIMinimumCompositing", ^F4(F4 s, F4 b) { return (F4){fminf(s.x, b.x), fminf(s.y, b.y), fminf(s.z, b.z), fminf(s.w, b.w)}; });
  // From one image to another, as far as the time says; the documentation gives it the category "transition".
  add(@"CICategoryTransition", @"CIDissolveTransition", @[ kCIInputImageKey, kCIInputTargetImageKey, kCIInputTimeKey ], @{kCIInputTimeKey : @0}, ^(CIFilter *o, CIImage *i) {
    float t = fminf(1, fmaxf(0, [[o valueForKey:kCIInputTimeKey] floatValue]));
    return apx_ci_combine([o valueForKey:kCIInputTargetImageKey], i, ^F4(F4 to, F4 from) { return from * (1 - t) + to * t; });
  });
  add_each(@"CIMultiplyBlendMode", multiply);
  add_each(@"CIScreenBlendMode", screen);
  add_each(@"CIOverlayBlendMode", overlay);
  add_each(@"CIHardLightBlendMode", hard_light);
  add_each(@"CISoftLightBlendMode", soft_light);
  add_each(@"CIDarkenBlendMode", darken);
  add_each(@"CILightenBlendMode", lighten);
  add_each(@"CIColorDodgeBlendMode", dodge);
  add_each(@"CIColorBurnBlendMode", burn);
  add_each(@"CIDifferenceBlendMode", difference);
  add_each(@"CIExclusionBlendMode", exclusion);
  add_each(@"CILinearBurnBlendMode", linear_burn);
  add_each(@"CILinearDodgeBlendMode", linear_dodge);
  add_each(@"CILinearLightBlendMode", linear_light);
  add_each(@"CIPinLightBlendMode", pin_light);
  add_each(@"CIVividLightBlendMode", vivid_light);
  add_each(@"CIHardMixBlendMode", hard_mix);
  add_each(@"CISubtractBlendMode", subtract);
  add_each(@"CIDivideBlendMode", divide);
  add_blend(@"CIHueBlendMode", ^F4(F4 s, F4 b) { return with_light(with_spread(s, spread(b)), light(b)); });
  add_blend(@"CISaturationBlendMode", ^F4(F4 s, F4 b) { return with_light(with_spread(b, spread(s)), light(b)); });
  add_blend(@"CIColorBlendMode", ^F4(F4 s, F4 b) { return with_light(s, light(b)); });
  add_blend(@"CILuminosityBlendMode", ^F4(F4 s, F4 b) { return with_light(b, light(s)); });
  // Blur
  add(kCICategoryBlur, @"CIGaussianBlur", @[ kCIInputImageKey, kCIInputRadiusKey ], @{kCIInputRadiusKey : @10},
      ^(CIFilter *f, CIImage *i) { return apx_ci_blur(i, number(f, kCIInputRadiusKey), NO); });
  add(kCICategoryBlur, @"CIBoxBlur", @[ kCIInputImageKey, kCIInputRadiusKey ], @{kCIInputRadiusKey : @10},
      ^(CIFilter *f, CIImage *i) { return apx_ci_blur(i, number(f, kCIInputRadiusKey), YES); });
  // Color
  add_color(kCICategoryColorAdjustment, @"CIColorControls", @[ kCIInputSaturationKey, kCIInputBrightnessKey, kCIInputContrastKey ],
            @{kCIInputSaturationKey : @1, kCIInputBrightnessKey : @0, kCIInputContrastKey : @1}, ^(CIFilter *f) {
    float s = number(f, kCIInputSaturationKey), b = number(f, kCIInputBrightnessKey), k = number(f, kCIInputContrastKey);
    return ^F4(F4 c) { return with_alpha((mix3((F4)light(c), c, s) - 0.5f) * k + 0.5f + b, c.w); };
  });
  add_color(kCICategoryColorEffect, @"CIColorInvert", @[], @{}, ^(CIFilter *f) { return ^F4(F4 c) { return with_alpha(1 - c, c.w); }; });
  add_color(kCICategoryColorAdjustment, @"CIColorClamp", @[ @"inputMinComponents", @"inputMaxComponents" ],
            @{@"inputMinComponents" : [CIVector vectorWithX:0 Y:0 Z:0 W:0], @"inputMaxComponents" : [CIVector vectorWithX:1 Y:1 Z:1 W:1]}, ^(CIFilter *f) {
    F4 low = vector(f, @"inputMinComponents"), high = vector(f, @"inputMaxComponents");
    return ^F4(F4 c) {
      for (int k = 0; k < 4; k++) c[k] = fminf(fmaxf(c[k], low[k]), high[k]);
      return c;
    };
  });
  add_color(kCICategoryColorAdjustment, @"CIColorMatrix", @[ @"inputRVector", @"inputGVector", @"inputBVector", @"inputAVector", @"inputBiasVector" ],
            @{@"inputRVector" : [CIVector vectorWithX:1 Y:0 Z:0 W:0], @"inputGVector" : [CIVector vectorWithX:0 Y:1 Z:0 W:0],
              @"inputBVector" : [CIVector vectorWithX:0 Y:0 Z:1 W:0], @"inputAVector" : [CIVector vectorWithX:0 Y:0 Z:0 W:1],
              @"inputBiasVector" : [CIVector vectorWithX:0 Y:0 Z:0 W:0]}, ^(CIFilter *f) {
    F4 r = vector(f, @"inputRVector"), g = vector(f, @"inputGVector"), b = vector(f, @"inputBVector"), a = vector(f, @"inputAVector"),
       bias = vector(f, @"inputBiasVector");
    float (^dot)(F4, F4) = ^float(F4 x, F4 y) { F4 p = x * y; return p.x + p.y + p.z + p.w; };
    return ^F4(F4 c) { return (F4){dot(c, r), dot(c, g), dot(c, b), dot(c, a)} + bias; };
  });
  add_color(kCICategoryColorAdjustment, @"CIExposureAdjust", @[ kCIInputEVKey ], @{kCIInputEVKey : @0}, ^(CIFilter *f) {
    float k = exp2f(number(f, kCIInputEVKey));
    return ^F4(F4 c) { return with_alpha(c * k, c.w); };
  });
  add_color(kCICategoryColorAdjustment, @"CIGammaAdjust", @[ @"inputPower" ], @{@"inputPower" : @1}, ^(CIFilter *f) {
    float p = number(f, @"inputPower");
    return ^F4(F4 c) { return (F4){powf(fmaxf(c.x, 0), p), powf(fmaxf(c.y, 0), p), powf(fmaxf(c.z, 0), p), c.w}; };
  });
  add_color(kCICategoryColorEffect, @"CIColorMonochrome", @[ kCIInputColorKey, kCIInputIntensityKey ],
            @{kCIInputColorKey : [CIColor colorWithRed:0.6 green:0.45 blue:0.3], kCIInputIntensityKey : @1}, ^(CIFilter *f) {
    F4 tone = apx_ci_color([f valueForKey:kCIInputColorKey]);
    float k = number(f, kCIInputIntensityKey);
    return ^F4(F4 c) { return mix3(c, tone * light(c), k); };
  });
  add_color(kCICategoryColorEffect, @"CIFalseColor", @[ @"inputColor0", @"inputColor1" ],
            @{@"inputColor0" : [CIColor colorWithRed:0.3 green:0 blue:0], @"inputColor1" : [CIColor colorWithRed:1 green:0.9 blue:0.8]}, ^(CIFilter *f) {
    F4 dark = apx_ci_color([f valueForKey:@"inputColor0"]), bright = apx_ci_color([f valueForKey:@"inputColor1"]);
    return ^F4(F4 c) { F4 v = dark + (bright - dark) * light(c); return v.w > 0 ? with_alpha(v / v.w, v.w * c.w) : (F4)0; };
  });
  // Generators and geometry
  add(kCICategoryGenerator, @"CIConstantColorGenerator", @[ kCIInputColorKey ], @{kCIInputColorKey : [CIColor redColor]},
      ^(CIFilter *f, CIImage *i) { return [CIImage imageWithColor:[f valueForKey:kCIInputColorKey]]; });
  add(kCICategoryGenerator, @"CIQRCodeGenerator", @[ @"inputMessage", @"inputCorrectionLevel" ],
      @{@"inputCorrectionLevel" : @"M"}, ^(CIFilter *f, CIImage *i) {
    return qr_code([f valueForKey:@"inputMessage"], [f valueForKey:@"inputCorrectionLevel"]);
  });
  add(kCICategoryGenerator, @"CICode128BarcodeGenerator", @[ @"inputMessage", @"inputQuietSpace", @"inputBarcodeHeight" ],
      @{@"inputQuietSpace" : @7, @"inputBarcodeHeight" : @32}, ^(CIFilter *f, CIImage *i) { return bars(f); });
  add(kCICategoryGenerator, @"CIAztecCodeGenerator", @[ @"inputMessage", @"inputCorrectionLevel", @"inputLayers", @"inputCompactStyle" ],
      @{@"inputCorrectionLevel" : @23}, ^(CIFilter *f, CIImage *i) { return aztec(f); });
  add(kCICategoryGenerator, @"CIPDF417BarcodeGenerator",
      @[ @"inputMessage", @"inputMinWidth", @"inputMaxWidth", @"inputMinHeight", @"inputMaxHeight", @"inputDataColumns", @"inputRows", @"inputPreferredAspectRatio",
         @"inputCompactionMode", @"inputCompactStyle", @"inputCorrectionLevel", @"inputAlwaysSpecifyCompaction" ],
      @{}, ^(CIFilter *f, CIImage *i) { return stacked(f); });
  add(kCICategoryGenerator, @"CIBarcodeGenerator", @[ @"inputBarcodeDescriptor" ], @{},
      ^(CIFilter *f, CIImage *i) { return code_of([f valueForKey:@"inputBarcodeDescriptor"]); });
  add(kCICategoryGeometryAdjustment, @"CIAffineTransform", @[ kCIInputImageKey, kCIInputTransformKey ],
      @{kCIInputTransformKey : [NSValue valueWithBytes:&CGAffineTransformIdentity objCType:@encode(CGAffineTransform)]}, ^(CIFilter *f, CIImage *i) {
    CGAffineTransform t = CGAffineTransformIdentity;
    [(NSValue *)[f valueForKey:kCIInputTransformKey] getValue:&t];
    return [i imageByApplyingTransform:t];
  });
  add(kCICategoryGeometryAdjustment, @"CICrop", @[ kCIInputImageKey, @"inputRectangle" ], @{}, ^(CIFilter *f, CIImage *i) {
    CIVector *r = [f valueForKey:@"inputRectangle"];
    return r ? [i imageByCroppingToRect:r.CGRectValue] : i;
  });
  add(kCICategoryGeometryAdjustment, @"CILanczosScaleTransform", @[ kCIInputImageKey, kCIInputScaleKey, kCIInputAspectRatioKey ],
      @{kCIInputScaleKey : @1, kCIInputAspectRatioKey : @1}, ^(CIFilter *f, CIImage *i) {
    double k = [[f valueForKey:kCIInputScaleKey] doubleValue], aspect = [[f valueForKey:kCIInputAspectRatioKey] doubleValue];
    // Before it is made smaller, what a pixel will cover is averaged.
    CIImage *soft = k < 0.75 ? [apx_ci_blur([i imageByClampingToExtent], 0.35 / k, NO) imageByCroppingToRect:i.extent] : i;
    return [soft imageByApplyingTransform:CGAffineTransformMakeScale(k * aspect, k)];
  });
  add(kCICategoryGeometryAdjustment, @"CIStraightenFilter", @[ kCIInputImageKey, kCIInputAngleKey ], @{kCIInputAngleKey : @0},
      ^(CIFilter *f, CIImage *i) { return i ? turned(i, [[f valueForKey:kCIInputAngleKey] doubleValue]) : nil; });
}
static ApxFilterKind *kind(NSString *name) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{ add_all(); });
  return name ? kinds[name] : nil;
}

CIImage *apx_ci_blend(NSString *mode, CIImage *front, CIImage *back) {
  CIFilter *f = [CIFilter filterWithName:mode];
  [f setValue:front forKey:kCIInputImageKey];
  [f setValue:back forKey:kCIInputBackgroundImageKey];
  return f.outputImage;
}

@implementation CIFilter {
  NSMutableDictionary<NSString *, id> *_inputs;
  NSString *_kind;  // which filter it is; the app may give it another name
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) {
    _inputs = [NSMutableDictionary dictionary];
    _kind = _name = NSStringFromClass(self.class);  // an app's own subclass
    _enabled = YES;
  }
  return self;
}
static NSMutableDictionary<NSString *, NSArray *> *registered(void) {  // name: [constructor, attributes]; under its own lock
  static NSMutableDictionary *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [NSMutableDictionary dictionary]; });
  return all;
}
+ (void)registerFilterName:(NSString *)name constructor:(id<CIFilterConstructor>)constructor classAttributes:(NSDictionary<NSString *, id> *)attributes {
  @synchronized (registered()) { registered()[name] = @[ constructor, [attributes copy] ?: @{} ]; }
}
+ (CIFilter *)filterWithName:(NSString *)name {
  if (!kind(name)) {  // UNDOCUMENTED: that nobody can take the name of a filter that is here
    NSArray *own_kind;
    @synchronized (registered()) { own_kind = name ? registered()[name] : nil; }
    if (own_kind) return [own_kind[0] filterWithName:name];
    Class own = name ? NSClassFromString(name) : Nil;
    if ([own isSubclassOfClass:[CIFilter class]] && own != [CIFilter class]) return [own new];
    if (name) apx_gap([@"CIFilter " stringByAppendingString:name].UTF8String);
    return nil;
  }
  CIFilter *f = [[name isEqual:@"CIAztecCodeGenerator"] || [name isEqual:@"CIPDF417BarcodeGenerator"] ? ApxNumberedCodeFilter.class : CIFilter.class new];
  f->_kind = f->_name = [name copy];
  [f setDefaults];  // on iOS a filter has them from the start
  return f;
}
+ (CIFilter *)filterWithName:(NSString *)name withInputParameters:(NSDictionary *)parameters {
  CIFilter *f = [self filterWithName:name];
  [parameters enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) { [f setValue:value forKey:key]; }];
  return f;
}
+ (CIFilter *)filterWithName:(NSString *)name keysAndValues:key0, ... {
  CIFilter *f = [self filterWithName:name];
  va_list args;
  va_start(args, key0);
  for (NSString *key = key0; key; key = va_arg(args, id)) [f setValue:va_arg(args, id) forKey:key];
  va_end(args);
  return f;
}
+ (NSArray<NSString *> *)filterNamesInCategory:(NSString *)category { return [self filterNamesInCategories:category ? @[ category ] : nil]; }
+ (NSArray<NSString *> *)filterNamesInCategories:(NSArray<NSString *> *)categories {
  kind(@"");
  NSMutableArray *names = [NSMutableArray array];
  for (NSString *name in kinds) {
    BOOL in = YES;
    for (NSString *c in categories) in &= [c isEqual:kCICategoryBuiltIn] || [c isEqual:kCICategoryStillImage] || [c isEqual:kinds[name]->category];
    if (in) [names addObject:name];
  }
  @synchronized (registered()) {
    for (NSString *name in registered()) {
      id in = registered()[name][1][kCIAttributeFilterCategories];
      if (!categories.count || ([in isKindOfClass:[NSArray class]] && [[NSSet setWithArray:categories] isSubsetOfSet:[NSSet setWithArray:in]])) [names addObject:name];
    }
  }
  return [names sortedArrayUsingSelector:@selector(compare:)];
}
+ (NSString *)localizedNameForFilterName:(NSString *)name {
  if (!kind(name)) return nil;
  NSString *words = [name stringByReplacingOccurrencesOfString:@"([a-z])([A-Z])" withString:@"$1 $2" options:NSRegularExpressionSearch
                                                         range:NSMakeRange(0, name.length)];
  return [words substringFromIndex:2];
}
- (instancetype)initWithCoder:(NSCoder *)d {
  if (!(self = [self init])) return nil;
  _name = [d decodeObjectOfClass:[NSString class] forKey:@"name"], _kind = [d decodeObjectOfClass:[NSString class] forKey:@"kind"] ?: _name;
  NSSet *classes = [NSSet setWithObjects:[NSDictionary class], [NSString class], [NSNumber class], [NSValue class], [CIColor class], [CIVector class], nil];
  [_inputs setDictionary:[d decodeObjectOfClasses:classes forKey:@"inputs"] ?: @{}];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)e {
  NSMutableDictionary *kept = [_inputs mutableCopy];
  for (NSString *key in _inputs)
    if ([_inputs[key] isKindOfClass:[CIImage class]]) [kept removeObjectForKey:key];
  [e encodeObject:_name forKey:@"name"];
  [e encodeObject:_kind forKey:@"kind"];
  [e encodeObject:kept forKey:@"inputs"];
}
- (id)copyWithZone:(NSZone *)zone {
  CIFilter *f = [[self class] new];
  f->_name = _name, f->_kind = _kind, f->_enabled = _enabled;
  [f->_inputs setDictionary:_inputs];
  return f;
}
- (NSArray<NSString *> *)inputKeys { return kind(_kind) ? kind(_kind)->inputs : _inputs.allKeys; }
- (NSArray<NSString *> *)outputKeys { return @[ kCIOutputImageKey ]; }
- (void)setDefaults {
  if (kind(_kind)) [_inputs addEntriesFromDictionary:kind(_kind)->defaults];
}
- (NSDictionary<NSString *, id> *)attributes {
  ApxFilterKind *k = kind(_kind);
  NSMutableDictionary *d = [NSMutableDictionary dictionary];
  d[kCIAttributeFilterName] = _kind;
  d[kCIAttributeFilterDisplayName] = [CIFilter localizedNameForFilterName:_kind] ?: _kind;
  if (!k) return d;
  d[kCIAttributeFilterCategories] = @[ k->category, kCICategoryBuiltIn, kCICategoryStillImage ];
  for (NSString *key in k->inputs) {
    id v = k->defaults[key];
    NSString *class = [key hasSuffix:@"Image"] ? @"CIImage" : [key isEqual:@"inputMessage"] ? @"NSData" : [v isKindOfClass:[NSString class]] ? @"NSString" : [v isKindOfClass:[CIColor class]] ? @"CIColor" : [v isKindOfClass:[CIVector class]] || !v ? @"CIVector"
                      : [v isKindOfClass:[NSNumber class]] ? @"NSNumber" : @"NSValue";
    d[key] = v ? @{kCIAttributeClass : class, kCIAttributeName : key, kCIAttributeDefault : v} : @{kCIAttributeClass : class, kCIAttributeName : key};
  }
  return d;
}
- (CIImage *)outputImage {
  ApxFilterKind *k = kind(_kind);
  if (!k) return nil;
  CIImage *image = _inputs[kCIInputImageKey];
  return image || ![k->inputs containsObject:kCIInputImageKey] ? k->make(self, image) : nil;
}
- (id)valueForUndefinedKey:(NSString *)key {
  id v = _inputs[key];
  return v || (kind(_kind) && [kind(_kind)->inputs containsObject:key]) ? v : [super valueForUndefinedKey:key];
}
- (void)setValue:(id)value forUndefinedKey:(NSString *)key {
  if (kind(_kind) && ![kind(_kind)->inputs containsObject:key]) { [super setValue:value forUndefinedKey:key]; return; }
  _inputs[key] = value;
}
- (void)setNilValueForKey:(NSString *)key { [_inputs removeObjectForKey:key]; }
- (NSString *)description { return [NSString stringWithFormat:@"<CIFilter: %p %@ %@>", self, _kind, _inputs]; }
@end

@interface CIFilter (ApxBuiltins) <CIQRCodeGenerator, CIBarcodeGenerator, CICode128BarcodeGenerator>
@end
@implementation CIFilter (Builtins)
+ (CIFilter<CIQRCodeGenerator> *)QRCodeGenerator { return [self filterWithName:@"CIQRCodeGenerator"]; }
+ (CIFilter<CIBarcodeGenerator> *)barcodeGeneratorFilter { return [self filterWithName:@"CIBarcodeGenerator"]; }
+ (CIFilter<CICode128BarcodeGenerator> *)code128BarcodeGeneratorFilter { return [self filterWithName:@"CICode128BarcodeGenerator"]; }
+ (CIFilter<CIAztecCodeGenerator> *)aztecCodeGeneratorFilter { return (id)[self filterWithName:@"CIAztecCodeGenerator"]; }
+ (CIFilter<CIPDF417BarcodeGenerator> *)PDF417BarcodeGenerator { return (id)[self filterWithName:@"CIPDF417BarcodeGenerator"]; }
@end
@implementation CIFilter (ApxBuiltins)
#define INPUT(type, get, set, key) \
  -(type)get { return [self valueForKey:key]; } \
  -(void)set : (type)v { [self setValue:v forKey:key]; }
INPUT(NSData *, message, setMessage, @"inputMessage")
INPUT(NSString *, correctionLevel, setCorrectionLevel, @"inputCorrectionLevel")
INPUT(CIBarcodeDescriptor *, barcodeDescriptor, setBarcodeDescriptor, @"inputBarcodeDescriptor")
#define NUMBER(get, set, key) \
  -(float)get { return [[self valueForKey:key] floatValue]; } \
  -(void)set : (float)v { [self setValue:@(v) forKey:key]; }
NUMBER(quietSpace, setQuietSpace, @"inputQuietSpace")
NUMBER(barcodeHeight, setBarcodeHeight, @"inputBarcodeHeight")
@end
@implementation ApxNumberedCodeFilter
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wmismatched-return-types"
#pragma clang diagnostic ignored "-Wmismatched-parameter-types"
NUMBER(correctionLevel, setCorrectionLevel, @"inputCorrectionLevel")
#pragma clang diagnostic pop
NUMBER(layers, setLayers, @"inputLayers")
NUMBER(compactStyle, setCompactStyle, @"inputCompactStyle")
NUMBER(minWidth, setMinWidth, @"inputMinWidth")
NUMBER(maxWidth, setMaxWidth, @"inputMaxWidth")
NUMBER(minHeight, setMinHeight, @"inputMinHeight")
NUMBER(maxHeight, setMaxHeight, @"inputMaxHeight")
NUMBER(dataColumns, setDataColumns, @"inputDataColumns")
NUMBER(rows, setRows, @"inputRows")
NUMBER(preferredAspectRatio, setPreferredAspectRatio, @"inputPreferredAspectRatio")
NUMBER(compactionMode, setCompactionMode, @"inputCompactionMode")
NUMBER(alwaysSpecifyCompaction, setAlwaysSpecifyCompaction, @"inputAlwaysSpecifyCompaction")
@end
