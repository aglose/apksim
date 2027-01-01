// A digital negative as an image: the reader's values, the white balance and the colours of the camera, then the light and its curve.
#import "CoreImage_Private.h"
#import <CoreImage/CIRAWFilter.h>
#include "Raw.h"
#include <math.h>

CIRAWDecoderVersion const CIRAWDecoderVersionNone = @"None", CIRAWDecoderVersion6 = @"6", CIRAWDecoderVersion6DNG = @"6.DNG", CIRAWDecoderVersion7 = @"7", CIRAWDecoderVersion7DNG = @"7.DNG",
                          CIRAWDecoderVersion8 = @"8", CIRAWDecoderVersion8DNG = @"8.DNG", CIRAWDecoderVersion9 = @"9", CIRAWDecoderVersion9DNG = @"9.DNG";

typedef struct { double m[9]; } M3;
static const M3 to_srgb = {{3.2404542, -1.5371385, -0.4985314, -0.9692660, 1.8760108, 0.0415560, 0.0556434, -0.2040259, 1.0572252}};  // from XYZ, D65
static const double d65[3] = {0.95047, 1, 1.08883};
static M3 times(M3 a, M3 b) {
  M3 r;
  for (int i = 0; i < 3; i++)
    for (int j = 0; j < 3; j++) r.m[i * 3 + j] = a.m[i * 3] * b.m[j] + a.m[i * 3 + 1] * b.m[j + 3] + a.m[i * 3 + 2] * b.m[j + 6];
  return r;
}
static void apply(M3 a, const double v[3], double out[3]) {
  double r[3];
  for (int i = 0; i < 3; i++) r[i] = a.m[i * 3] * v[0] + a.m[i * 3 + 1] * v[1] + a.m[i * 3 + 2] * v[2];
  memcpy(out, r, sizeof r);
}
static BOOL inverse(M3 a, M3 *out) {
  const double *m = a.m;
  double c[9] = {m[4] * m[8] - m[5] * m[7], m[2] * m[7] - m[1] * m[8], m[1] * m[5] - m[2] * m[4], m[5] * m[6] - m[3] * m[8], m[0] * m[8] - m[2] * m[6],
                 m[2] * m[3] - m[0] * m[5], m[3] * m[7] - m[4] * m[6], m[1] * m[6] - m[0] * m[7], m[0] * m[4] - m[1] * m[3]};
  double d = m[0] * c[0] + m[1] * c[3] + m[2] * c[6];
  if (!isfinite(d) || fabs(d) < 1e-9) return NO;
  for (int i = 0; i < 9; i++) out->m[i] = c[i] / d;
  return YES;
}
static M3 adapted(const double from[3], const double to[3]) {  // Bradford's: what looks the same under another light
  static const M3 cone = {{0.8951, 0.2664, -0.1614, -0.7502, 1.7135, 0.0367, 0.0389, -0.0685, 1.0296}};
  double a[3], b[3];
  M3 back, scale = {{0}};
  apply(cone, from, a), apply(cone, to, b), inverse(cone, &back);
  for (int i = 0; i < 3; i++) scale.m[i * 4] = fabs(a[i]) > 1e-6 ? b[i] / a[i] : 1;
  return times(back, times(scale, cone));
}
// The white of a temperature: x and y from Kim's formula for a black body, and the tint across the line of them, in the plane of 1960
// (u, v). UNDOCUMENTED: the unit of the tint; here 3000 make one of v, as Adobe's DNG specification does it.
static CGPoint white_of(double kelvin, double tint) {
  double t = 1000 / fmin(25000, fmax(1667, kelvin)), t2 = t * t, t3 = t2 * t;
  double x = kelvin < 4000 ? -0.2661239 * t3 - 0.2343589 * t2 + 0.8776956 * t + 0.179910 : -3.0258469 * t3 + 2.1070379 * t2 + 0.2226347 * t + 0.240390, x2 = x * x, x3 = x2 * x;
  double y = kelvin < 2222 ? -1.1063814 * x3 - 1.34811020 * x2 + 2.18555832 * x - 0.20219683
             : kelvin < 4000 ? -0.9549476 * x3 - 1.37418593 * x2 + 2.09137015 * x - 0.16748867 : 3.0817580 * x3 - 5.87338670 * x2 + 3.75112997 * x - 0.37001483;
  double d = -2 * x + 12 * y + 3, u = 4 * x / d, v = 6 * y / d - tint / 3000;
  d = 2 * u - 8 * v + 4;
  return CGPointMake(3 * u / d, 2 * v / d);
}
static void temperature_of(CGPoint white, float *kelvin, float *tint) {  // the nearest one of the line
  double d = -2 * white.x + 12 * white.y + 3, u = 4 * white.x / d, v = 6 * white.y / d, best = 1e9;
  *kelvin = 6500, *tint = 0;
  if (!isfinite(u) || !isfinite(v)) return;
  for (double mired = 40; mired <= 599; mired += 0.5) {
    CGPoint w = white_of(1e6 / mired, 0);
    double e = -2 * w.x + 12 * w.y + 3, pu = 4 * w.x / e, pv = 6 * w.y / e, far = fabs(pu - u);
    if (far < best) best = far, *kelvin = 1e6 / mired, *tint = fmin(150, fmax(-150, (pv - v) * 3000));
  }
}

@interface ApxRawFile : NSObject {
 @public
  ApxRaw raw;
  NSData *data;
}
@end
@implementation ApxRawFile
- (void)dealloc { free(raw.samples); }
@end

@implementation CIRAWFilter {
  ApxRawFile *_file;
  CGPoint _white;  // its x and y
  M3 _toCamera;    // from XYZ
}
@synthesize neutralLocation = _neutralLocation, scaleFactor = _scaleFactor;
+ (NSArray<NSString *> *)supportedCameraModels { return @[]; }
+ (NSArray<NSString *> *)supportedCameraModelsWithVersion:(CIRAWDecoderVersion)version { return @[]; }
+ (instancetype)filterWithImageURL:(NSURL *)url {
  NSData *data = [NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];
  return data ? [self filterWithImageData:data identifierHint:nil] : nil;
}
+ (instancetype)filterWithImageData:(NSData *)data identifierHint:(NSString *)hint {
  ApxRawFile *file = [ApxRawFile new];
  file->data = [data copy];
  ApxRawResult r = apx_raw_read(file->data.bytes, file->data.length, &file->raw, true);
  if (r != APX_RAW_OK) {
    if (r == APX_RAW_OTHER) apx_gap("CIRAWFilter: a raw file of this sort (DNG without compression or with lossless JPEG is read)");
    return nil;
  }
  CIRAWFilter *f = [self new];
  f->_file = file;
  [f setDefaults];
  return f;
}
+ (instancetype)filterWithCVPixelBuffer:(CVPixelBufferRef)buffer properties:(NSDictionary *)properties {
  apx_gap("CIRAWFilter: raw pixel buffers (there is no camera that gives them)");
  return nil;
}
- (instancetype)init {
  if ((self = [super init])) self.name = @"CIRAWFilter", _scaleFactor = 1, _boostAmount = 1, _boostShadowAmount = 1, _gamutMappingEnabled = YES, _decoderVersion = CIRAWDecoderVersion8DNG, _orientation = 1;
  return self;
}
- (void)setDefaults {
  if (!_file) return;
  ApxRaw *r = &_file->raw;
  _scaleFactor = 1, _exposure = 0, _shadowBias = 0, _boostAmount = 1, _boostShadowAmount = 1, _gamutMappingEnabled = YES, _draftModeEnabled = NO;
  _baselineExposure = r->baseline, _orientation = r->turn, _linearSpaceFilter = nil, _extendedDynamicRangeAmount = 0;
  M3 back;
  for (int i = 0; i < 9; i++) _toCamera.m[i] = r->has_matrix ? r->matrix[i] : to_srgb.m[i];  // UNDOCUMENTED: without a matrix the camera is taken for one that sees sRGB
  if (!inverse(_toCamera, &back)) _toCamera = to_srgb;
  _white = [self _apxWhiteOf:r->neutral];
}
- (id)copyWithZone:(NSZone *)zone {
  CIRAWFilter *f = [[self class] new];
  f->_file = _file, f->_white = _white, f->_toCamera = _toCamera, f->_neutralLocation = _neutralLocation;
  f->_decoderVersion = _decoderVersion, f->_orientation = _orientation, f->_draftModeEnabled = _draftModeEnabled, f->_scaleFactor = _scaleFactor;
  f->_exposure = _exposure, f->_baselineExposure = _baselineExposure, f->_shadowBias = _shadowBias, f->_boostAmount = _boostAmount, f->_boostShadowAmount = _boostShadowAmount;
  f->_gamutMappingEnabled = _gamutMappingEnabled, f->_extendedDynamicRangeAmount = _extendedDynamicRangeAmount, f->_linearSpaceFilter = [_linearSpaceFilter copy];
  return f;
}
- (instancetype)initWithCoder:(NSCoder *)c { return nil; }
- (void)encodeWithCoder:(NSCoder *)c { [NSException raise:NSInvalidArchiveOperationException format:@"A CIRAWFilter is not archived: archive the data of its image."]; }

- (CGPoint)_apxWhiteOf:(const float *)camera {  // x and y of what the camera sees so
  M3 back;
  double v[3] = {camera[0], camera[1], camera[2]};
  if (!inverse(_toCamera, &back)) return CGPointMake(0.3127, 0.3290);
  apply(back, v, v);
  double sum = v[0] + v[1] + v[2];
  return sum > 1e-6 && v[0] > 0 && v[1] > 0 ? CGPointMake(v[0] / sum, v[1] / sum) : CGPointMake(0.3127, 0.3290);
}
- (CGPoint)neutralChromaticity { return _white; }
- (void)setNeutralChromaticity:(CGPoint)p { if (p.x > 0.01 && p.y > 0.01 && p.x + p.y < 1) _white = p; }
- (float)neutralTemperature { float k, t; return temperature_of(_white, &k, &t), k; }
- (float)neutralTint { float k, t; return temperature_of(_white, &k, &t), t; }
- (void)setNeutralTemperature:(float)kelvin { if (isfinite(kelvin)) self.neutralChromaticity = white_of(fmin(25000, fmax(1667, kelvin)), self.neutralTint); }
- (void)setNeutralTint:(float)tint { if (isfinite(tint)) self.neutralChromaticity = white_of(self.neutralTemperature, fmin(150, fmax(-150, tint))); }
- (CGPoint)neutralLocation { return _neutralLocation; }
- (void)setNeutralLocation:(CGPoint)p {  // what is at this place of the image becomes grey
  _neutralLocation = p;
  if (!_file || !isfinite(p.x) || !isfinite(p.y)) return;
  CIImage *turned = [[CIImage _apxWithExtent:[self _apxNative] fill:^(F4 *o, Tile t) {}] imageByApplyingOrientation:_orientation];
  double scale = [self _apxScale];
  CGAffineTransform back = CGAffineTransformInvert([[CIImage _apxWithExtent:[self _apxNative] fill:^(F4 *o, Tile t) {}] imageTransformForOrientation:_orientation]);
  CGPoint at = CGPointApplyAffineTransform(CGPointMake(turned.extent.origin.x + p.x / scale, turned.extent.origin.y + p.y / scale), back);
  if (!CGRectContainsPoint([self _apxNative], at)) return;
  float sum[3] = {0}, one[3];
  long x = (long)at.x, y = (long)_file->raw.crop[3] - 1 - (long)at.y;
  for (long j = -2; j <= 2; j++)
    for (long i = -2; i <= 2; i++) {
      apx_raw_at(&_file->raw, x + i, y + j, one);
      for (int c = 0; c < 3; c++) sum[c] += one[c];
    }
  if (sum[0] > 0 && sum[1] > 0 && sum[2] > 0) _white = [self _apxWhiteOf:sum];
}
- (NSArray<CIRAWDecoderVersion> *)supportedDecoderVersions { return @[ CIRAWDecoderVersion8DNG ]; }
- (float)scaleFactor { return _scaleFactor; }
- (void)setScaleFactor:(float)s { _scaleFactor = isfinite(s) ? fminf(1, fmaxf(0, s)) : 1; }
- (double)_apxScale { return fmax(_scaleFactor, 1.0 / MAX(1, MAX(_file->raw.crop[2], _file->raw.crop[3]))); }
- (CGRect)_apxNative { return CGRectMake(0, 0, _file->raw.crop[2], _file->raw.crop[3]); }
// UNDOCUMENTED: that it does not know of the orientation
- (CGSize)nativeSize { return _file ? [self _apxNative].size : CGSizeZero; }
- (NSDictionary *)properties {
  if (!_file) return @{};
  ApxRaw *r = &_file->raw;
  NSMutableDictionary *tiff = [NSMutableDictionary dictionaryWithObject:@(r->turn) forKey:(id)kCGImagePropertyTIFFOrientation];
  if (r->make[0]) tiff[(id)kCGImagePropertyTIFFMake] = [NSString stringWithUTF8String:r->make];
  if (r->model[0]) tiff[(id)kCGImagePropertyTIFFModel] = [NSString stringWithUTF8String:r->model];
  return @{(id)kCGImagePropertyPixelWidth:@(r->crop[2]), (id)kCGImagePropertyPixelHeight:@(r->crop[3]), (id)kCGImagePropertyOrientation:@(r->turn), (id)kCGImagePropertyTIFFDictionary:tiff};
}
- (CIImage *)previewImage {
  if (!_file || !_file->raw.preview_size) return nil;
  return [CIImage imageWithData:[_file->data subdataWithRange:NSMakeRange(_file->raw.preview, _file->raw.preview_size)]];
}

- (NSArray<NSString *> *)inputKeys { return @[]; }
- (CIImage *)outputImage {
  if (!_file || ![self.supportedDecoderVersions containsObject:_decoderVersion]) return nil;
  ApxRawFile *file = _file;
  M3 back;
  if (!inverse(_toCamera, &back)) return nil;
  double white[3] = {_white.x / _white.y, 1, (1 - _white.x - _white.y) / _white.y}, camera[3];
  apply(_toCamera, white, camera);  // what the camera sees of it
  double most = fmax(camera[0], fmax(camera[1], camera[2]));
  if (camera[0] <= 0 || camera[1] <= 0 || camera[2] <= 0) camera[0] = camera[1] = camera[2] = most = 1;
  M3 all = times(to_srgb, times(adapted(white, d65), back));
  struct { float m[9], clip[3]; } k;
  float light = exp2f(fminf(20, fmaxf(-20, _exposure + _baselineExposure))), bias = _shadowBias;
  // The white of the light, as bright as the sensor can tell without one of the colours ending, becomes 1: what is over that is cut, so that it stays white.
  for (int c = 0; c < 3; c++) k.clip[c] = camera[c] / most;
  double unit[3] = {k.clip[0], k.clip[1], k.clip[2]};
  apply(all, unit, unit);
  double grey = unit[1] > 1e-6 ? 1 / unit[1] : 1;
  for (int i = 0; i < 9; i++) k.m[i] = all.m[i] * grey;
  long step = 1, h = file->raw.crop[3];
  double scale = [self _apxScale];
  while (scale * (step + 1) <= 1) step++;  // so many of the sensor's for one, and the rest by the transform
  CGRect small = CGRectMake(0, 0, ceil(file->raw.crop[2] / (double)step), ceil(h / (double)step));
  CIImage *image = [CIImage _apxWithExtent:small fill:^(F4 *out, Tile t) {
    for (long y = t.y; y < t.y + t.h; y++)
      for (long x = t.x; x < t.x + t.w; x++) {
        float sum[3] = {0}, one[3];
        long many = step > 4 ? 4 : step, skip = step / many;  // of a large step only some
        for (long j = 0; j < many; j++)
          for (long i = 0; i < many; i++) {
            apx_raw_at(&file->raw, x * step + i * skip, h - 1 - (y * step + j * skip), one);
            for (int c = 0; c < 3; c++) sum[c] += one[c];
          }
        for (int c = 0; c < 3; c++) sum[c] = fminf(k.clip[c], sum[c] / (many * many));
        F4 v = {0, 0, 0, 1};
        for (int c = 0; c < 3; c++) v[c] = (k.m[c * 3] * sum[0] + k.m[c * 3 + 1] * sum[1] + k.m[c * 3 + 2] * sum[2]) * light - bias;
        *out++ = v;
      }
  }];
  if (_linearSpaceFilter) {
    [_linearSpaceFilter setValue:image forKey:kCIInputImageKey];
    image = _linearSpaceFilter.outputImage ?: image;
  }
  // UNDOCUMENTED: the curve. Here it is one that leaves 0 and 1 and makes the middle brighter and steeper; the shadows' amount moves only what is dark.
  float boost = fminf(1, fmaxf(0, _boostAmount)), shadows = fminf(2, fmaxf(0, _boostShadowAmount));
  BOOL gamut = _gamutMappingEnabled;
  image = apx_ci_map(image, ^F4(F4 c) {
    for (int i = 0; i < 3; i++) {
      float v = c[i];
      if (gamut && v < 0) v = 0;
      if (v > 0 && v < 1) {
        float s = powf(v, 1 / 1.25f), curve = s * s * (3 - 2 * s) * 0.4f + s * 0.6f, dark = (1 - v) * (1 - v) * (1 - v) * (1 - v);
        curve += (shadows - 1) * dark * v * 0.5f;
        v += boost * (curve - v);
      } else if (gamut && v > 1) v = 1;
      c[i] = v;
    }
    return c;
  });
  image = [image imageByApplyingOrientation:_orientation];
  double left = scale * step;
  if (left < 0.9999) image = [image imageByApplyingTransform:CGAffineTransformMakeScale(left, left)];
  return CGPointEqualToPoint(image.extent.origin, CGPointZero) ? image : [image imageByApplyingTransform:CGAffineTransformMakeTranslation(-image.extent.origin.x, -image.extent.origin.y)];
}
// Nothing here does these, so none is supported and what is set is only kept.
- (BOOL)isHighlightRecoverySupported { return NO; }
- (BOOL)isLensCorrectionSupported { return NO; }
- (BOOL)isLuminanceNoiseReductionSupported { return NO; }
- (BOOL)isColorNoiseReductionSupported { return NO; }
- (BOOL)isSharpnessSupported { return NO; }
- (BOOL)isContrastSupported { return NO; }
- (BOOL)isDetailSupported { return NO; }
- (BOOL)isMoireReductionSupported { return NO; }
- (BOOL)isLocalToneMapSupported { return NO; }
- (BOOL)isDespeckleSupported { return NO; }
- (CIImage *)portraitEffectsMatte { return nil; }
- (CIImage *)semanticSegmentationSkinMatte { return nil; }
- (CIImage *)semanticSegmentationHairMatte { return nil; }
- (CIImage *)semanticSegmentationGlassesMatte { return nil; }
- (CIImage *)semanticSegmentationSkyMatte { return nil; }
- (CIImage *)semanticSegmentationTeethMatte { return nil; }
@end

@implementation CIFilter (CIRAWFilter)
+ (CIFilter *)filterWithImageURL:(NSURL *)url options:(NSDictionary<NSString *, id> *)options { return [CIRAWFilter filterWithImageURL:url]; }
+ (CIFilter *)filterWithImageData:(NSData *)data options:(NSDictionary<NSString *, id> *)options { return [CIRAWFilter filterWithImageData:data identifierHint:nil]; }
+ (NSArray<NSString *> *)supportedRawCameraModels { return CIRAWFilter.supportedCameraModels; }
@end
