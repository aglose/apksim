// MetalPerformanceShaders: images whose results can be worked out by hand.
#import <MetalPerformanceShaders/MetalPerformanceShaders.h>
#import "Check.h"

static id<MTLTexture> of(NSUInteger w, NSUInteger h, float (^at)(int x, int y)) {  // R32Float
  id<MTLTexture> t = texture(MTLPixelFormatR32Float, w, h);
  float *f = malloc(w * h * 4);
  for (int k = 0; k < (int)(w * h); k++) f[k] = at(k % (int)w, k / (int)w);
  [t replaceRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0 withBytes:f bytesPerRow:w * 4];
  free(f);
  return t;
}
static float value(id<MTLTexture> t, NSUInteger x, NSUInteger y) {
  float f[4];
  [t getBytes:f bytesPerRow:16 fromRegion:MTLRegionMake2D(x, y, 1, 1) mipmapLevel:0];
  return f[0];
}
static id<MTLTexture> run(MPSUnaryImageKernel *k, id<MTLTexture> from, NSUInteger w, NSUInteger h) {
  id<MTLTexture> to = texture(from.pixelFormat, w, h);
  id<MTLCommandBuffer> b = [queue commandBuffer];
  [k encodeToCommandBuffer:b sourceTexture:from destinationTexture:to];
  finish(b);
  return to;
}
static id<MTLTexture> same(MPSUnaryImageKernel *k, id<MTLTexture> from) { return run(k, from, from.width, from.height); }

static void sizes(void) {
  id<MTLTexture> slope = of(8, 8, ^(int x, int y) { return (float)(x + 10 * y); });
  for (Class c in @[MPSImageBilinearScale.class, MPSImageLanczosScale.class]) {
    MPSImageScale *k = [(MPSImageScale *)[c alloc] initWithDevice:device];
    CHECK(!k.scaleTransform);
    id<MTLTexture> t = same(k, slope);  // as large as it was: nothing changes
    NEAR(value(t, 3, 4), 43, 1e-3);
    NEAR(value(t, 7, 0), 7, 1e-3);
    t = run(k, slope, 16, 16);  // the middle of pixel 7 lies at 3.25
    NEAR(value(t, 7, 7), 3.25 + 32.5, c == MPSImageLanczosScale.class ? .3 : 1e-3);  // three lobes bend a slope a little
    t = run(k, slope, 4, 4);  // and here between two
    NEAR(value(t, 1, 2), 2.5 + 45, 0.3);
    MPSScaleTransform shift = {1, 1, 2, 1};
    k.scaleTransform = &shift;
    CHECK(k.scaleTransform->translateX == 2);
    t = same([k copy], slope);
    NEAR(value(t, 5, 5), 43, 1e-3);  // from 3, 4
  }
  // An even gray stays what it is, also when it becomes much smaller.
  id<MTLTexture> flat = of(100, 60, ^(int x, int y) { return .5f; });
  id<MTLTexture> t = run([[MPSImageLanczosScale alloc] initWithDevice:device], flat, 7, 3);
  for (int k = 0; k < 21; k++) NEAR(value(t, (NSUInteger)k % 7, (NSUInteger)k / 7), .5, 1e-5);
  t = same([[MPSImageTranspose alloc] initWithDevice:device], slope);
  NEAR(value(t, 2, 5), 25, 0);
  // What is read for a picture of 4 x 8 lies on its side; and a sum over a part reads that part.
  MPSImageTranspose *side = [[MPSImageTranspose alloc] initWithDevice:device];
  side.offset = (MPSOffset){1, 2, 0};
  MPSRegion r = [side sourceRegionForDestinationSize:MTLSizeMake(4, 8, 1)];
  CHECK(r.origin.x == 1 && r.origin.y == 2 && r.size.width == 8 && r.size.height == 4 && r.size.depth == 1);
  MPSImageReduceRowSum *sum = [[MPSImageReduceRowSum alloc] initWithDevice:device];
  sum.clipRectSource = MTLRegionMake2D(2, 3, 4, 5);
  r = [sum sourceRegionForDestinationSize:MTLSizeMake(1, 5, 1)];
  CHECK(r.origin.x == 2 && r.origin.y == 3 && r.size.width == 4 && r.size.height == 5);
  // Every other pixel of each filtered level; a slope stays one away from the edges.
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR32Float width:16 height:16 mipmapped:YES];
  d.usage = MTLTextureUsageShaderRead | MTLTextureUsageShaderWrite;
  t = [device newTextureWithDescriptor:d];
  float all[256];
  for (int k = 0; k < 256; k++) all[k] = (float)(k % 16);
  [t replaceRegion:MTLRegionMake2D(0, 0, 16, 16) mipmapLevel:0 withBytes:all bytesPerRow:64];
  id<MTLCommandBuffer> b = [queue commandBuffer];
  id<MTLTexture> kept = t;
  CHECK([[[MPSImageGaussianPyramid alloc] initWithDevice:device] encodeToCommandBuffer:b inPlaceTexture:&t fallbackCopyAllocator:nil] && t == kept);
  finish(b);
  [t getBytes:all bytesPerRow:32 fromRegion:MTLRegionMake2D(0, 0, 8, 8) mipmapLevel:1];
  NEAR(all[3 * 8 + 3], 6, 1e-5);
}

static void neighbours(void) {
  id<MTLTexture> dot = of(9, 9, ^(int x, int y) { return x == 4 && y == 4 ? 1.f : 0.f; });
  // The dot becomes the filter, turned by half: each pixel looks at its neighbours in the order of the weights.
  float weights[9] = {1, 2, 3, 4, 5, 6, 7, 8, 9};
  MPSImageConvolution *c = [[MPSImageConvolution alloc] initWithDevice:device kernelWidth:3 kernelHeight:3 weights:weights];
  c.bias = .5f;
  CHECK(c.kernelWidth == 3 && c.bias == .5f && ((MPSImageConvolution *)[c copy]).bias == .5f);
  id<MTLTexture> t = same(c, dot);
  NEAR(value(t, 3, 3), 9.5, 0);
  NEAR(value(t, 5, 4), 4.5, 0);
  NEAR(value(t, 0, 0), .5, 0);
  t = same([[MPSImageLaplacian alloc] initWithDevice:device], dot);
  NEAR(value(t, 4, 4), -4, 0);
  NEAR(value(t, 4, 5), 1, 0);
  t = same([[MPSImageBox alloc] initWithDevice:device kernelWidth:3 kernelHeight:5], dot);
  NEAR(value(t, 3, 2), 1 / 15., 1e-6);
  NEAR(value(t, 2, 4), 0, 0);
  t = same([[MPSImageTent alloc] initWithDevice:device kernelWidth:3 kernelHeight:3], dot);
  NEAR(value(t, 4, 4), 4 / 16., 1e-6);
  NEAR(value(t, 3, 4), 2 / 16., 1e-6);
  MPSImageGaussianBlur *g = [[MPSImageGaussianBlur alloc] initWithDevice:device sigma:1];
  t = same(g, dot);
  NEAR(value(t, 4, 4), .1592, .002);  // 1 / 2 pi
  NEAR(value(t, 5, 4) / value(t, 4, 4), exp(-.5), 1e-4);
  MPSRegion r = [g sourceRegionForDestinationSize:MTLSizeMake(9, 9, 1)];
  CHECK(r.origin.x <= -2 && r.size.width >= 13 && r.origin.x + r.size.width / 2 == 4.5);
  // At the edge zeros come in, or the edge goes on.
  id<MTLTexture> ones = of(9, 70, ^(int x, int y) { return 1.f; });
  NEAR(value(same(g, ones), 0, 35), .7, .02);
  g.edgeMode = MPSImageEdgeModeClamp;
  t = same(g, ones);
  for (NSUInteger y = 0; y < 70; y++) NEAR(value(t, 0, y), 1, 1e-5);  // over all bands
  // Sobel: a step from 0 to 1 is 4 wide on both sides of it.
  id<MTLTexture> step = of(9, 9, ^(int x, int y) { return x >= 4 ? 1.f : 0.f; });
  t = same([[MPSImageSobel alloc] initWithDevice:device], step);
  NEAR(value(t, 3, 4), 4, 1e-6);
  NEAR(value(t, 4, 4), 4, 1e-6);
  NEAR(value(t, 6, 4), 0, 1e-6);
  // The most, the least, and with a filter that is lower at its ends.
  t = same([[MPSImageAreaMax alloc] initWithDevice:device kernelWidth:3 kernelHeight:5], dot);
  CHECK(value(t, 3, 2) == 1 && value(t, 2, 4) == 0 && value(t, 4, 7) == 0);
  t = same([[MPSImageAreaMin alloc] initWithDevice:device kernelWidth:3 kernelHeight:3], step);
  CHECK(value(t, 4, 0) == 0 && value(t, 5, 0) == 1 && value(t, 8, 8) == 1);
  float probe[9] = {.5f, .25f, .5f, .25f, 0, .25f, .5f, .25f, .5f};
  t = same([[MPSImageDilate alloc] initWithDevice:device kernelWidth:3 kernelHeight:3 values:probe], dot);
  CHECK(value(t, 4, 4) == 1 && value(t, 3, 4) == .75f && value(t, 3, 3) == .5f && value(t, 0, 0) == 0);
  t = same([[MPSImageErode alloc] initWithDevice:device kernelWidth:3 kernelHeight:3 values:probe], step);
  CHECK(value(t, 4, 4) == .25f && value(t, 5, 4) == 1);
  // Salt and pepper go, a step stays.
  id<MTLTexture> bytes = texture(MTLPixelFormatR8Unorm, 9, 9);
  uint8_t p[81];
  for (int k = 0; k < 81; k++) p[k] = k == 30 ? 255 : k == 41 ? 0 : k % 9 >= 6 ? 200 : 100;
  [bytes replaceRegion:MTLRegionMake2D(0, 0, 9, 9) mipmapLevel:0 withBytes:p bytesPerRow:9];
  t = same([[MPSImageMedian alloc] initWithDevice:device kernelDiameter:3], bytes);
  [t getBytes:p bytesPerRow:9 fromRegion:MTLRegionMake2D(0, 0, 9, 9) mipmapLevel:0];
  CHECK(p[30] == 100 && p[41] == 100 && p[4 * 9 + 7] == 200 && p[4 * 9 + 4] == 100);
  // A part of the destination, from another place of the source, in the same texture.
  id<MTLTexture> slope = of(8, 8, ^(int x, int y) { return (float)(x + 10 * y); });
  MPSImageBox *one = [[MPSImageBox alloc] initWithDevice:device kernelWidth:1 kernelHeight:1];
  one.clipRect = MTLRegionMake2D(2, 3, 2, 2);
  one.offset = (MPSOffset){6, 0, 0};
  id<MTLCommandBuffer> b = [queue commandBuffer];
  CHECK([one encodeToCommandBuffer:b inPlaceTexture:&slope fallbackCopyAllocator:nil]);
  finish(b);
  CHECK(value(slope, 2, 3) == 6 && value(slope, 3, 4) == 17 && value(slope, 4, 3) == 34 && value(slope, 6, 0) == 6);
}

static void points(void) {
  id<MTLTexture> line = of(4, 1, ^(int x, int y) { return x * .25f; });
  const float want[5][4] = {{0, 0, 0, 9}, {9, 9, 9, 0}, {0, .25f, .5f, .5f}, {0, 0, 0, .75f}, {0, .25f, .5f, 0}};
  NSArray<MPSUnaryImageKernel *> *all = @[
    [[MPSImageThresholdBinary alloc] initWithDevice:device thresholdValue:.5f maximumValue:9 linearGrayColorTransform:NULL],
    [[MPSImageThresholdBinaryInverse alloc] initWithDevice:device thresholdValue:.5f maximumValue:9 linearGrayColorTransform:NULL],
    [[MPSImageThresholdTruncate alloc] initWithDevice:device thresholdValue:.5f linearGrayColorTransform:NULL],
    [[MPSImageThresholdToZero alloc] initWithDevice:device thresholdValue:.5f linearGrayColorTransform:NULL],
    [[MPSImageThresholdToZeroInverse alloc] initWithDevice:device thresholdValue:.5f linearGrayColorTransform:NULL]];
  for (NSUInteger k = 0; k < 5; k++) {
    id<MTLTexture> t = same(all[k], line);
    for (NSUInteger x = 0; x < 4; x++) NEAR(value(t, x, 0), want[k][x], 0);
  }
  // Of a colour the gray counts.
  id<MTLTexture> colour = texture(MTLPixelFormatRGBA8Unorm, 2, 1), gray = texture(MTLPixelFormatR8Unorm, 2, 1);
  const uint8_t two[8] = {0, 255, 0, 255, 0, 0, 255, 255};  // green is .587, blue .114
  [colour replaceRegion:MTLRegionMake2D(0, 0, 2, 1) mipmapLevel:0 withBytes:two bytesPerRow:8];
  id<MTLCommandBuffer> b = [queue commandBuffer];
  [all[2] encodeToCommandBuffer:b sourceTexture:colour destinationTexture:gray];
  finish(b);
  uint8_t p[8];
  [gray getBytes:p bytesPerRow:2 fromRegion:MTLRegionMake2D(0, 0, 2, 1) mipmapLevel:0];
  CHECK(p[0] == 128 && p[1] == 29);
  // Half a red over white, and without its alpha.
  const uint8_t half[8] = {128, 0, 0, 128, 0, 0, 0, 0};
  [colour replaceRegion:MTLRegionMake2D(0, 0, 2, 1) mipmapLevel:0 withBytes:half bytesPerRow:8];
  CGFloat white[3] = {1, 1, 1};
  id<MTLTexture> t = same([[MPSImageConversion alloc] initWithDevice:device srcAlpha:MPSAlphaTypePremultiplied destAlpha:MPSAlphaTypeAlphaIsOne backgroundColor:white conversionInfo:nil], colour);
  [t getBytes:p bytesPerRow:8 fromRegion:MTLRegionMake2D(0, 0, 2, 1) mipmapLevel:0];
  CHECK(p[0] == 255 && p[1] == 127 && p[3] == 255 && p[4] == 255 && p[7] == 255);
  t = same([[MPSImageConversion alloc] initWithDevice:device srcAlpha:MPSAlphaTypePremultiplied destAlpha:MPSAlphaTypeNonPremultiplied backgroundColor:NULL conversionInfo:nil], colour);
  [t getBytes:p bytesPerRow:8 fromRegion:MTLRegionMake2D(0, 0, 2, 1) mipmapLevel:0];
  CHECK(p[0] == 255 && p[3] == 128 && p[7] == 0);

  id<MTLTexture> a = of(4, 4, ^(int x, int y) { return x + 1.f; }), c = of(4, 4, ^(int x, int y) { return y + 1.f; }), to = texture(MTLPixelFormatR32Float, 4, 4);
  const float results[4] = {2 * 3 + 2 + .5f, 2 * 3 - 2 + .5f, 2 * 3 * 2 + .5f, 2 * 3 / 2.f + .5f};
  int n = 0;
  for (Class kind in @[MPSImageAdd.class, MPSImageSubtract.class, MPSImageMultiply.class, MPSImageDivide.class]) {
    MPSImageArithmetic *k = [(MPSImageArithmetic *)[kind alloc] initWithDevice:device];
    CHECK(k.primaryScale == 1 && k.secondaryScale == 1 && k.bias == 0);
    k.primaryScale = 2, k.bias = .5f;
    b = [queue commandBuffer];
    [k encodeToCommandBuffer:b primaryTexture:a secondaryTexture:c destinationTexture:to];
    finish(b);
    NEAR(value(to, 2, 1), results[n++], 1e-6);
    k.maximumValue = 3;
    k.secondaryStrideInPixels = MTLSizeMake(0, 0, 0);
    b = [queue commandBuffer];
    [k encodeToCommandBuffer:b primaryTexture:a secondaryTexture:c destinationTexture:to];
    finish(b);
    CHECK(value(to, 3, 3) == 3);
  }
}

static void sums(void) {
  id<MTLTexture> slope = of(4, 3, ^(int x, int y) { return (float)(x + 10 * y); });
  id<MTLTexture> t = run([[MPSImageIntegral alloc] initWithDevice:device], slope, 5, 4);
  CHECK(value(t, 0, 0) == 0 && value(t, 1, 1) == 0 && value(t, 2, 2) == 0 + 1 + 10 + 11 && value(t, 4, 3) == 6 + 46 + 86);
  t = run([[MPSImageIntegralOfSquares alloc] initWithDevice:device], slope, 5, 4);
  CHECK(value(t, 3, 1) == 0 + 1 + 4);
  t = run([[MPSImageStatisticsMinAndMax alloc] initWithDevice:device], slope, 2, 1);
  CHECK(value(t, 0, 0) == 0 && value(t, 1, 0) == 23);
  MPSImageStatisticsMeanAndVariance *mv = [[MPSImageStatisticsMeanAndVariance alloc] initWithDevice:device];
  mv.clipRectSource = MTLRegionMake2D(0, 1, 4, 1);
  t = run(mv, slope, 2, 1);
  NEAR(value(t, 0, 0), 11.5, 1e-5);
  NEAR(value(t, 1, 0), 1.25, 1e-5);
  NEAR(value(run([[MPSImageStatisticsMean alloc] initWithDevice:device], slope, 1, 1), 0, 0), 11.5, 1e-5);
  CHECK(value(run([[MPSImageReduceRowMax alloc] initWithDevice:device], slope, 1, 3), 0, 2) == 23);
  CHECK(value(run([[MPSImageReduceColumnSum alloc] initWithDevice:device], slope, 4, 1), 3, 0) == 39);

  id<MTLTexture> dark = texture(MTLPixelFormatRGBA8Unorm, 16, 100);
  uint32_t *p = malloc(1600 * 4);
  for (uint32_t k = 0; k < 1600; k++) p[k] = 0xff000000u | (k % 16) << 16 | 7 << 8 | (k < 400 ? 10 : 20);  // red 10 or 20, green 7, blue 0...15
  [dark replaceRegion:MTLRegionMake2D(0, 0, 16, 100) mipmapLevel:0 withBytes:p bytesPerRow:64];
  MPSImageHistogramInfo info = {256, NO, {0, 0, 0, 0}, {1, 1, 1, 1}};
  MPSImageHistogram *h = [[MPSImageHistogram alloc] initWithDevice:device histogramInfo:&info];
  CHECK([h histogramSizeForSourceFormat:MTLPixelFormatRGBA8Unorm] == 3 * 1024 && [h histogramSizeForSourceFormat:MTLPixelFormatR8Unorm] == 1024 && h.zeroHistogram);
  id<MTLBuffer> counts = [device newBufferWithLength:4096 options:0];
  id<MTLCommandBuffer> b = [queue commandBuffer];
  [h encodeToCommandBuffer:b sourceTexture:dark histogram:counts histogramOffset:256];
  h.zeroHistogram = NO;
  h.clipRectSource = MTLRegionMake2D(0, 0, 16, 1);
  [h encodeToCommandBuffer:b sourceTexture:dark histogram:counts histogramOffset:256];
  MPSImageHistogramEqualization *e = [[MPSImageHistogramEqualization alloc] initWithDevice:device histogramInfo:&info];
  [e encodeTransformToCommandBuffer:b sourceTexture:dark histogram:counts histogramOffset:256];
  id<MTLTexture> even = texture(MTLPixelFormatRGBA8Unorm, 16, 100);
  [e encodeToCommandBuffer:b sourceTexture:dark destinationTexture:even];
  MPSImageHistogramSpecification *s = [[MPSImageHistogramSpecification alloc] initWithDevice:device histogramInfo:&info];
  [s encodeTransformToCommandBuffer:b sourceTexture:dark sourceHistogram:counts sourceHistogramOffset:256 desiredHistogram:counts desiredHistogramOffset:256];
  id<MTLTexture> as_was = texture(MTLPixelFormatRGBA8Unorm, 16, 100);
  [s encodeToCommandBuffer:b sourceTexture:dark destinationTexture:as_was];
  // Copies that are made before the curves are known have them too.
  id<MTLTexture> even2 = texture(MTLPixelFormatRGBA8Unorm, 16, 100), as_was2 = texture(MTLPixelFormatRGBA8Unorm, 16, 100);
  [[e copy] encodeToCommandBuffer:b sourceTexture:dark destinationTexture:even2];
  [[s copy] encodeToCommandBuffer:b sourceTexture:dark destinationTexture:as_was2];
  finish(b);
  const uint32_t *n = (const uint32_t *)counts.contents + 64;
  CHECK(n[10] == 416 && n[20] == 1200 && n[256 + 7] == 1616 && n[512] == 101 && n[512 + 15] == 101 && !n[512 + 16]);
  uint32_t q[1600];
  [even getBytes:q bytesPerRow:64 fromRegion:MTLRegionMake2D(0, 0, 16, 100) mipmapLevel:0];
  CHECK(labs((long)(q[0] & 255) - 66) <= 1 && (q[1599] & 255) == 255 && labs((long)(q[7] >> 16 & 255) - 128) <= 1 && q[0] >> 24 == 255);  // 416 of 1616; 8 of 16
  [as_was getBytes:q bytesPerRow:64 fromRegion:MTLRegionMake2D(0, 0, 16, 100) mipmapLevel:0];
  CHECK(!memcmp(p, q, 6400));  // the histogram that it has already
  [as_was2 getBytes:q bytesPerRow:64 fromRegion:MTLRegionMake2D(0, 0, 16, 100) mipmapLevel:0];
  CHECK(!memcmp(p, q, 6400));
  [even2 getBytes:q bytesPerRow:64 fromRegion:MTLRegionMake2D(0, 0, 16, 100) mipmapLevel:0];
  CHECK(labs((long)(q[0] & 255) - 66) <= 1 && (q[1599] & 255) == 255);
  free(p);
}

// A window of more pixels than 16 bits can count: an even image stays as it is.
static void crowded(void) {
  id<MTLTexture> flat = texture(MTLPixelFormatR8Unorm, 5, 5);
  uint8_t p[25];
  memset(p, 100, sizeof p);
  [flat replaceRegion:MTLRegionMake2D(0, 0, 5, 5) mipmapLevel:0 withBytes:p bytesPerRow:5];
  MPSImageMedian *m = [[MPSImageMedian alloc] initWithDevice:device kernelDiameter:257];
  m.edgeMode = MPSImageEdgeModeClamp;
  id<MTLTexture> t = same(m, flat);
  memset(p, 0, sizeof p);
  [t getBytes:p bytesPerRow:5 fromRegion:MTLRegionMake2D(0, 0, 5, 5) mipmapLevel:0];
  for (int k = 0; k < 25; k++) CHECK(p[k] == 100);
}

static void matrices(void) {
  size_t row = [MPSMatrixDescriptor rowBytesForColumns:3 dataType:MPSDataTypeFloat32];
  CHECK(row >= 12 && row % 4 == 0);
  MPSMatrixDescriptor *d = [MPSMatrixDescriptor matrixDescriptorWithRows:2 columns:3 rowBytes:row dataType:MPSDataTypeFloat32];
  MPSMatrix *a = [[MPSMatrix alloc] initWithDevice:device descriptor:d], *b = [[MPSMatrix alloc] initWithDevice:device descriptor:d];
  MPSMatrix *c = [[MPSMatrix alloc] initWithDevice:device descriptor:[MPSMatrixDescriptor matrixDescriptorWithRows:2 columns:2 rowBytes:row dataType:MPSDataTypeFloat32]];
  for (int k = 0; k < 6; k++) ((float *)a.data.contents)[(size_t)(k / 3) * row / 4 + (size_t)k % 3] = k + 1, ((float *)b.data.contents)[(size_t)(k / 3) * row / 4 + (size_t)k % 3] = k % 3 == k / 3;
  float *f = c.data.contents;
  f[0] = 100;
  // {1 2 3, 4 5 6} times {1 0 0, 0 1 0} on its side is {1 2, 4 5}: twice that, and half of what was there.
  MPSMatrixMultiplication *m = [[MPSMatrixMultiplication alloc] initWithDevice:device transposeLeft:NO transposeRight:YES resultRows:2 resultColumns:2 interiorColumns:3 alpha:2 beta:.5];
  id<MTLCommandBuffer> work = [queue commandBuffer];
  [m encodeToCommandBuffer:work leftMatrix:a rightMatrix:b resultMatrix:c];
  finish(work);
  CHECK(f[0] == 52 && f[1] == 4 && f[row / 4] == 8 && f[row / 4 + 1] == 10);
}

void filters(void) {
  CHECK(MPSSupportsMTLDevice(device) && !MPSSupportsMTLDevice(nil));
  sizes();
  neighbours();
  points();
  sums();
  crowded();
  matrices();
}
