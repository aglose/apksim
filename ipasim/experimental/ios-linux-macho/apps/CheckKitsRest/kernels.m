// Kernels in the Core Image Kernel Language, blend kernels, processors, destinations and accumulators.
#import "Check.h"
#import <CoreImage/CoreImage.h>
typedef struct { uint8_t r, g, b, a; } Pixel;
static Pixel at(CIImage *i, long x, long y) {
  Pixel p = {1, 2, 3, 4};
  [[CIContext context] render:i toBitmap:&p rowBytes:4 bounds:CGRectMake(x, y, 1, 1) format:kCIFormatRGBA8 colorSpace:NULL];
  return p;
}
#define IS(i, x, y, r_, g_, b_, a_) ({ Pixel p_ = at(i, x, y); check(abs(p_.r - (r_)) < 2 && abs(p_.g - (g_)) < 2 && abs(p_.b - (b_)) < 2 && abs(p_.a - (a_)) < 2, __FILE_NAME__, __LINE__, [NSString stringWithFormat:@"%d %d %d %d", p_.r, p_.g, p_.b, p_.a]); })
static CIImage *colored(double r, double g, double b) { return [[CIImage imageWithColor:[CIColor colorWithRed:r green:g blue:b]] imageByCroppingToRect:CGRectMake(0, 0, 20, 10)]; }
@interface Swaps : CIImageProcessorKernel
@end
@implementation Swaps
+ (CIFormat)formatForInputAtIndex:(int)i { return kCIFormatRGBA8; }
+ (CIFormat)outputFormat { return kCIFormatRGBA8; }
+ (BOOL)processWithInputs:(NSArray<id<CIImageProcessorInput>> *)in arguments:(NSDictionary *)a output:(id<CIImageProcessorOutput>)out error:(NSError **)e {
  for (long y = 0; y < out.region.size.height; y++) {
    const uint8_t *p = (const uint8_t *)in[0].baseAddress + (size_t)y * in[0].bytesPerRow;
    uint8_t *q = (uint8_t *)out.baseAddress + (size_t)y * out.bytesPerRow;
    for (long x = 0; x < out.region.size.width; x++, p += 4, q += 4) q[0] = p[2], q[1] = p[1], q[2] = p[0], q[3] = p[3];
  }
  return [a[@"go"] boolValue];
}
@end
void kernels(void) {
  CIImage *red = colored(1, 0, 0), *blue = colored(0, 0, 1);
  CIColorKernel *k = [CIColorKernel kernelWithString:@"// swaps\nkernel vec4 swap(__sample s, float k) { vec4 c = s.bgra; c.g += k * 0.5 * 2.0; return c; }"];
  SAME(k.name, @"swap");
  IS([k applyWithExtent:red.extent arguments:(@[red, @1])], 3, 3, 0, 255, 255, 255);
  CHECK(![k applyWithExtent:red.extent arguments:@[red]]);
  // A checker of helpers, a loop, a constant and conditions; the left half is not touched
  CIColorKernel *grid = [CIColorKernel kernelWithString:@"const float side = 2.0;\n"
                         "float odd(vec2 p) { vec2 c = floor(p / side); return mod(c.x + c.y, 2.0); }\n"
                         "kernel vec4 grid(__color a, __color b) {\n  float n = 0.0;\n  for (int i = 0; i < 4; i++) n += 0.25;\n"
                         "  vec2 d = destCoord();\n  if (d.x < 4.0) return vec4(0.0);\n  return mix(a, b, odd(d) * n);\n}"];
  CIImage *g = [grid applyWithExtent:CGRectMake(0, 0, 20, 10) arguments:@[CIColor.redColor, CIColor.blueColor]];
  IS(g, 0, 0, 0, 0, 0, 0);
  IS(g, 4, 0, 255, 0, 0, 255);
  IS(g, 6, 1, 0, 0, 255, 255);
  IS(g, 6, 2, 255, 0, 0, 255);
  // A sampler: the pixel to the left
  CIImage *both = [red imageByCompositingOverImage:[blue imageByApplyingTransform:CGAffineTransformMakeTranslation(20, 0)]];
  CIKernel *move = [CIKernel kernelWithString:@"kernel vec4 move(sampler s, vec2 by) { return sample(s, samplerTransform(s, destCoord() + by)); }"];
  __block int asked = 0;
  CIImage *m = [move applyWithExtent:CGRectMake(0, 0, 40, 10) roiCallback:^CGRect(int i, CGRect r) { asked++; return CGRectOffset(r, -5, 0); }
                           arguments:(@[both, [CIVector vectorWithX:-5 Y:0]])];
  IS(m, 2, 2, 0, 0, 0, 0);
  IS(m, 22, 2, 255, 0, 0, 255);
  IS(m, 26, 2, 0, 0, 255, 255);
  CHECK(asked == 3);
  CIWarpKernel *w = [CIWarpKernel kernelWithString:@"kernel vec2 mirror(float width) { vec2 d = destCoord(); return vec2(width - d.x, d.y); }"];
  m = [w applyWithExtent:both.extent roiCallback:^CGRect(int i, CGRect r) { return CGRectMake(40 - CGRectGetMaxX(r), r.origin.y, r.size.width, r.size.height); } inputImage:both arguments:@[@40]];
  IS(m, 5, 5, 0, 0, 255, 255);
  IS(m, 35, 5, 255, 0, 0, 255);
  CHECK(![CIKernel kernelWithString:@"kernel vec4 bad(__sample s) { return s.xyz; }"]);
  CHECK(![CIKernel kernelWithString:@"kernel vec4 bad(__sample s) { return vec4(undefined_thing); }"]);
  CHECK(![CIKernel kernelWithString:[@"" stringByPaddingToLength:5000 withString:@"(" startingAtIndex:0]]);
  CIColorKernel *endless = [CIColorKernel kernelWithString:@"kernel vec4 e(__sample s) { while (true) { s.r += 1.0; } return s; }"];
  CHECK(at([endless applyWithExtent:red.extent arguments:@[red]], 0, 0).a <= 255);
  NSError *e;
  CHECK(![CIKernel kernelsWithMetalString:@"" error:&e] && e);

  IS([CIBlendKernel.screen applyWithForeground:red background:blue], 1, 1, 255, 0, 255, 255);
  IS([CIBlendKernel.destinationOver applyWithForeground:red background:blue], 1, 1, 0, 0, 255, 255);
  IS([CIBlendKernel.lighterColor applyWithForeground:red background:blue], 1, 1, 255, 0, 0, 255);
  IS([[CIBlendKernel kernelWithString:@"kernel vec4 half(__sample f, __sample b) { return max(f, b); }"] applyWithForeground:red background:blue], 1, 1, 255, 0, 255, 255);
  IS([Swaps applyWithExtent:red.extent inputs:@[red] arguments:@{@"go" : @YES} error:&e], 1, 1, 0, 0, 255, 255);
  IS([Swaps applyWithExtent:red.extent inputs:@[red] arguments:@{} error:&e], 1, 1, 0, 0, 0, 0);

  uint8_t memory[4 * 4 * 4];
  memset(memory, 9, sizeof memory);
  CIRenderDestination *d = [[CIRenderDestination alloc] initWithBitmapData:memory width:4 height:4 bytesPerRow:16 format:kCIFormatRGBA8];
  CIContext *c = [CIContext context];
  CHECK([[c startTaskToClear:d error:&e] waitUntilCompletedAndReturnError:&e]);
  CHECK(memory[0] == 0 && memory[63] == 0);
  CIRenderInfo *info = [[c startTaskToRender:red fromRect:CGRectMake(0, 0, 2, 2) toDestination:d atPoint:CGPointMake(1, 0) error:&e] waitUntilCompletedAndReturnError:&e];
  CHECK(info.pixelsProcessed == 4);
  CHECK(memory[3 * 16 + 4] == 255 && memory[3 * 16] == 0 && memory[2 * 16 + 11] == 255 && memory[16 + 7] == 0);
  d.flipped = YES, d.blendKernel = CIBlendKernel.componentAdd;
  [c startTaskToRender:blue fromRect:CGRectMake(0, 0, 4, 3) toDestination:d atPoint:CGPointZero error:&e];
  CHECK(memory[0] == 0 && memory[2] == 255 && memory[2 * 16 + 4] == 255 && memory[2 * 16 + 6] == 255 && memory[3 * 16 + 6] == 0);

  CIImageAccumulator *a = [CIImageAccumulator imageAccumulatorWithExtent:CGRectMake(0, 0, 20, 10) format:kCIFormatRGBAf];
  [a setImage:red];
  CIImage *before = a.image;
  [a setImage:blue dirtyRect:CGRectMake(10, 0, 5, 10)];
  IS(a.image, 9, 1, 255, 0, 0, 255);
  IS(a.image, 10, 1, 0, 0, 255, 255);
  IS(before, 10, 1, 255, 0, 0, 255);
  uint8_t two[8] = {255, 0, 0, 255, 0, 255, 0, 255};
  CIImage *bitmap = [CIImage imageWithBitmapData:[NSData dataWithBytes:two length:8] bytesPerRow:4 size:CGSizeMake(1, 2) format:kCIFormatRGBA8 colorSpace:NULL];
  IS(bitmap, 0, 1, 255, 0, 0, 255);
  IS(bitmap, 0, 0, 0, 255, 0, 255);
}
