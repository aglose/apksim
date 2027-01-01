// Cameras and lights.
#import "SceneKit_Private.h"

@implementation SCNCamera {
  SCNMatrix4 _projectionTransform;
  BOOL _own;  // the app gave a projection
}
APX_ANIMATABLE
@synthesize technique = _technique;
+ (instancetype)camera { return [self new]; }
- (instancetype)init {
  if ((self = [super init])) {
    _zNear = 1, _zFar = 100, _fieldOfView = 60, _focalLength = 50, _sensorHeight = 24, _orthographicScale = 1, _categoryBitMask = ~(NSUInteger)0;
    _focusDistance = 2.5, _fStop = 5.6, _apertureBladeCount = 6, _focalBlurSampleCount = 25, _averageGray = 0.18, _whitePoint = 1, _minimumExposure = -15, _maximumExposure = 15, _wantsExposureAdaptation = YES;
    _exposureAdaptationBrighteningSpeedFactor = 0.4, _exposureAdaptationDarkeningSpeedFactor = 0.6, _saturation = 1, _bloomThreshold = 0.5, _bloomBlurRadius = 4, _bloomIterationCount = 1, _bloomIterationSpread = 1;
    _screenSpaceAmbientOcclusionRadius = 5, _screenSpaceAmbientOcclusionBias = 0.03, _screenSpaceAmbientOcclusionDepthThreshold = 0.2, _screenSpaceAmbientOcclusionNormalThreshold = 0.3;
    _focalDistance = 10, _aperture = 1 / 8.0, _grainScale = 1, _colorGrading = [SCNMaterialProperty new];
  }
  return self;
}
- (void)setZNear:(double)v { ApxSCNWillChange(self, @"zNear"), _zNear = v, _automaticallyAdjustsZRange = NO; }
- (void)setZFar:(double)v { ApxSCNWillChange(self, @"zFar"), _zFar = v, _automaticallyAdjustsZRange = NO; }
APX_SHOWN(BOOL, automaticallyAdjustsZRange, setAutomaticallyAdjustsZRange) APX_SHOWN(BOOL, usesOrthographicProjection, setUsesOrthographicProjection)
APX_SHOWN(SCNCameraProjectionDirection, projectionDirection, setProjectionDirection) APX_SHOWN(NSUInteger, categoryBitMask, setCategoryBitMask)
APX_ANIMATED(double, orthographicScale, setOrthographicScale)
- (void)setFieldOfView:(CGFloat)v { ApxSCNWillChange(self, @"fieldOfView"), _fieldOfView = v, _focalLength = _sensorHeight / 2 / tan(MAX(0.01, MIN(179, v)) * M_PI / 360); }
- (void)_apxOptics { _fieldOfView = 2 * atan2(_sensorHeight / 2, MAX(1e-6, _focalLength)) * 180 / M_PI; }
- (void)setFocalLength:(CGFloat)v { ApxSCNWillChange(self, @"focalLength"), _focalLength = v, [self _apxOptics]; }
- (void)setSensorHeight:(CGFloat)v { ApxSCNWillChange(self, @"sensorHeight"), _sensorHeight = v, [self _apxOptics]; }
APX_ANIMATED(double, xFov, setXFov) APX_ANIMATED(double, yFov, setYFov)
APX_SHOWN(BOOL, wantsHDR, setWantsHDR) APX_ANIMATED(CGFloat, exposureOffset, setExposureOffset) APX_ANIMATED(CGFloat, whitePoint, setWhitePoint) APX_ANIMATED(CGFloat, averageGray, setAverageGray)
APX_ANIMATED(CGFloat, minimumExposure, setMinimumExposure) APX_ANIMATED(CGFloat, maximumExposure, setMaximumExposure)
APX_ANIMATED(CGFloat, contrast, setContrast) APX_ANIMATED(CGFloat, saturation, setSaturation) APX_ANIMATED(CGFloat, bloomIntensity, setBloomIntensity) APX_ANIMATED(CGFloat, bloomThreshold, setBloomThreshold)
APX_ANIMATED(CGFloat, bloomBlurRadius, setBloomBlurRadius) APX_ANIMATED(CGFloat, vignettingIntensity, setVignettingIntensity) APX_ANIMATED(CGFloat, vignettingPower, setVignettingPower)
APX_SHOWN(BOOL, wantsDepthOfField, setWantsDepthOfField) APX_ANIMATED(CGFloat, focusDistance, setFocusDistance) APX_ANIMATED(CGFloat, fStop, setFStop) APX_SHOWN(NSInteger, apertureBladeCount, setApertureBladeCount)
APX_SHOWN(NSInteger, focalBlurSampleCount, setFocalBlurSampleCount) APX_ANIMATED(CGFloat, focalBlurRadius, setFocalBlurRadius) APX_ANIMATED(CGFloat, focalDistance, setFocalDistance) APX_ANIMATED(CGFloat, focalSize, setFocalSize)
APX_ANIMATED(CGFloat, aperture, setAperture) APX_ANIMATED(CGFloat, motionBlurIntensity, setMotionBlurIntensity) APX_SHOWN(BOOL, wantsExposureAdaptation, setWantsExposureAdaptation)
APX_ANIMATED(CGFloat, screenSpaceAmbientOcclusionIntensity, setScreenSpaceAmbientOcclusionIntensity) APX_ANIMATED(CGFloat, screenSpaceAmbientOcclusionRadius, setScreenSpaceAmbientOcclusionRadius)
APX_ANIMATED(CGFloat, screenSpaceAmbientOcclusionBias, setScreenSpaceAmbientOcclusionBias) APX_ANIMATED(CGFloat, screenSpaceAmbientOcclusionDepthThreshold, setScreenSpaceAmbientOcclusionDepthThreshold)
APX_ANIMATED(CGFloat, screenSpaceAmbientOcclusionNormalThreshold, setScreenSpaceAmbientOcclusionNormalThreshold) APX_ANIMATED(CGFloat, colorFringeIntensity, setColorFringeIntensity)
APX_ANIMATED(CGFloat, colorFringeStrength, setColorFringeStrength) APX_ANIMATED(CGFloat, grainIntensity, setGrainIntensity) APX_ANIMATED(CGFloat, grainScale, setGrainScale) APX_SHOWN(BOOL, grainIsColored, setGrainIsColored)
APX_ANIMATED(CGFloat, whiteBalanceTemperature, setWhiteBalanceTemperature) APX_ANIMATED(CGFloat, whiteBalanceTint, setWhiteBalanceTint)
- (void)setTechnique:(SCNTechnique *)t { ApxSCNChanged(), _technique = [t copy]; }
- (SCNMatrix4)projectionTransform { return _own ? _projectionTransform : [self projectionTransformWithViewportSize:CGSizeMake(1, 1)]; }
- (void)setProjectionTransform:(SCNMatrix4)m { ApxSCNWillChange(self, @"projectionTransform"), _projectionTransform = m, _own = YES; }
- (SCNMatrix4)projectionTransformWithViewportSize:(CGSize)size { return M4To([self _apxProjection:size]); }
// UNDOCUMENTED: the distances between near and far become -1 to 1.
- (M4)_apxProjection:(CGSize)size {
  if (_own) return M4From(_projectionTransform);
  double aspect = size.width > 0 && size.height > 0 ? size.width / size.height : 1, n = _zNear, f = _zFar;
  if (f == n) f = n + 1;
  M4 m = {{{0, 0, 0, 0}, {0, 0, 0, 0}, {0, 0, 0, 0}, {0, 0, 0, 0}}};
  if (_usesOrthographicProjection) {  // UNDOCUMENTED: the scale is half of the height that is seen
    double h = _orthographicScale > 0 ? _orthographicScale : 1, w = h * aspect;
    if (_projectionDirection == SCNCameraProjectionDirectionHorizontal) w = _orthographicScale > 0 ? _orthographicScale : 1, h = w / aspect;
    m.columns[0].x = 1 / w, m.columns[1].y = 1 / h, m.columns[2].z = -2 / (f - n), m.columns[3] = (V4){0, 0, -(f + n) / (f - n), 1};
    return m;
  }
  double (^half)(double) = ^double(double degrees) { return tan(MAX(0.01, MIN(179, degrees)) * M_PI / 360); };
  double x, y;
  if (_xFov > 0 && _yFov > 0) x = half(_xFov), y = half(_yFov);
  else if (_yFov > 0) y = half(_yFov), x = y * aspect;
  else if (_xFov > 0) x = half(_xFov), y = x / aspect;
  else if (_projectionDirection == SCNCameraProjectionDirectionHorizontal) x = half(_fieldOfView), y = x / aspect;
  else y = half(_fieldOfView), x = y * aspect;
  if (!(n > 0)) n = MIN(1e-3, f / 2);
  m.columns[0].x = 1 / x, m.columns[1].y = 1 / y, m.columns[2] = (V4){0, 0, -(f + n) / (f - n), -1}, m.columns[3].z = -2 * f * n / (f - n);
  return m;
}
+ (NSArray *)_apxKeys {
  return @[@"name", @"zNear", @"zFar", @"automaticallyAdjustsZRange", @"fieldOfView", @"projectionDirection", @"usesOrthographicProjection", @"orthographicScale", @"categoryBitMask", @"xFov", @"yFov", @"wantsHDR",
           @"exposureOffset", @"whitePoint", @"averageGray", @"minimumExposure", @"maximumExposure", @"contrast", @"saturation", @"bloomIntensity", @"bloomThreshold", @"bloomBlurRadius", @"vignettingIntensity", @"vignettingPower",
           @"wantsDepthOfField", @"focusDistance", @"fStop", @"apertureBladeCount", @"focalBlurSampleCount", @"focalBlurRadius", @"focalDistance", @"focalSize", @"aperture", @"motionBlurIntensity", @"wantsExposureAdaptation",
           @"exposureAdaptationBrighteningSpeedFactor", @"exposureAdaptationDarkeningSpeedFactor", @"screenSpaceAmbientOcclusionIntensity", @"screenSpaceAmbientOcclusionRadius", @"screenSpaceAmbientOcclusionBias",
           @"screenSpaceAmbientOcclusionDepthThreshold", @"screenSpaceAmbientOcclusionNormalThreshold", @"colorFringeIntensity", @"colorFringeStrength", @"grainIntensity", @"grainScale", @"grainIsColored",
           @"whiteBalanceTemperature", @"whiteBalanceTint"];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone {
  SCNCamera *c = [self.class new];
  ApxSCNCopy(self, c);
  if (_colorGrading->_apxSet) ApxSCNCopy(_colorGrading, c->_colorGrading), c->_colorGrading->_apxSet = YES;
  c->_technique = _technique;
  c->_own = _own, c->_projectionTransform = _projectionTransform, c->_focalLength = _focalLength, c->_sensorHeight = _sensorHeight;
  return c;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) ApxSCNDecode(self, coder);
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { ApxSCNEncode(self, coder); }
@end

@implementation SCNLight
APX_ANIMATABLE
@synthesize technique = _technique;
+ (instancetype)light { return [self new]; }
- (instancetype)init {
  if ((self = [super init])) {
    _type = SCNLightTypeOmni, _color = UIColor.whiteColor, _intensity = 1000, _temperature = 6500, _attenuationFalloffExponent = 2, _spotOuterAngle = 45, _shadowRadius = 3, _shadowColor = [UIColor colorWithWhite:0 alpha:0.5];
    _shadowBias = 1, _orthographicScale = 1, _zNear = 1, _zFar = 100, _categoryBitMask = ~(NSUInteger)0, _shadowMapSize = CGSizeZero, _areaExtents = (V3){1, 1, 1}, _automaticallyAdjustsShadowProjection = YES;
    _maximumShadowDistance = 100, _shadowCascadeCount = 1, _shadowCascadeSplittingFactor = 0.15, _drawsArea = YES, _probeExtents = _parallaxExtentsFactor = (V3){1, 1, 1};
    _gobo = [SCNMaterialProperty new];
  }
  return self;
}
- (void)setType:(SCNLightType)type {
  _type = [type copy], ApxSCNChanged();
  if ([type isEqual:SCNLightTypeProbe] && !_probeEnvironment) _probeEnvironment = [SCNMaterialProperty new];
}
APX_ANIMATED(id, color, setColor) APX_ANIMATED(CGFloat, intensity, setIntensity) APX_ANIMATED(CGFloat, temperature, setTemperature) APX_ANIMATED(CGFloat, attenuationStartDistance, setAttenuationStartDistance)
APX_ANIMATED(CGFloat, attenuationEndDistance, setAttenuationEndDistance) APX_ANIMATED(CGFloat, attenuationFalloffExponent, setAttenuationFalloffExponent) APX_ANIMATED(CGFloat, spotInnerAngle, setSpotInnerAngle)
APX_ANIMATED(CGFloat, spotOuterAngle, setSpotOuterAngle) APX_ANIMATED(CGFloat, shadowRadius, setShadowRadius) APX_ANIMATED(id, shadowColor, setShadowColor) APX_ANIMATED(CGFloat, shadowBias, setShadowBias)
APX_ANIMATED(CGFloat, orthographicScale, setOrthographicScale) APX_ANIMATED(CGFloat, zNear, setZNear) APX_ANIMATED(CGFloat, zFar, setZFar) APX_SHOWN(BOOL, castsShadow, setCastsShadow)
APX_SHOWN(CGSize, shadowMapSize, setShadowMapSize) APX_SHOWN(NSUInteger, shadowSampleCount, setShadowSampleCount) APX_SHOWN(NSUInteger, categoryBitMask, setCategoryBitMask)
APX_SHOWN(BOOL, automaticallyAdjustsShadowProjection, setAutomaticallyAdjustsShadowProjection) APX_SHOWN(simd_float3, areaExtents, setAreaExtents)
- (void)setTechnique:(SCNTechnique *)t { _technique = [t copy]; }
APX_SHOWN(NSURL *, IESProfileURL, setIESProfileURL)
- (void)setParallaxCorrectionEnabled:(BOOL)on { _parallaxCorrectionEnabled = on; if (on) apx_gap("SceneKit: what a probe sees is mirrored as if it were far away"); }
- (NSData *)sphericalHarmonicsCoefficients {  // nine for red, then for green, then for blue; zeros for a probe that saw nothing yet
  NSMutableData *d = [NSMutableData dataWithLength:27 * 4];
  float *f = d.mutableBytes;
  for (int i = 0; _apxSeen && i < 27; i++) f[i] = _apxSeen->light[i % 9][i / 9];
  return d;
}
- (void)_apxSees:(ApxSCNGlow *)seen around:(NSArray *)six { ApxSCNChanged(), _apxSeen = seen; if (six) _probeEnvironment.contents = six; }
static NSDictionary *names(void) {
  return @{SCNLightAttenuationStartKey : @"attenuationStartDistance", SCNLightAttenuationEndKey : @"attenuationEndDistance", SCNLightAttenuationFalloffExponentKey : @"attenuationFalloffExponent",
           SCNLightSpotInnerAngleKey : @"spotInnerAngle", SCNLightSpotOuterAngleKey : @"spotOuterAngle", SCNLightShadowNearClippingKey : @"zNear", SCNLightShadowFarClippingKey : @"zFar"};
}
- (id)attributeForKey:(NSString *)key { return names()[key] ? [self valueForKey:names()[key]] : nil; }
- (void)setAttribute:(id)v forKey:(NSString *)key { if (names()[key] && v) [self setValue:v forKey:names()[key]]; }
- (V3)_apxLinear {
  V3 c = ApxSCNColor(_color).xyz * (float)(_intensity / 1000);
  if (_temperature == 6500 || !(_temperature > 0)) return c;
  // UNDOCUMENTED: the color of a glowing body, along the curve of daylight and of candles, white at 6500 K
  V3 (^at)(double) = ^V3(double kelvin) {
    double t = MAX(1000, MIN(40000, kelvin)) / 100, r, g, b;
    r = t <= 66 ? 1 : 1.2929 * pow(t - 60, -0.1332);
    g = t <= 66 ? 0.3901 * log(t) - 0.6318 : 1.1299 * pow(t - 60, -0.0755);
    b = t >= 66 ? 1 : t <= 19 ? 0 : 0.5432 * log(t - 10) - 1.1963;
    return (V3){apx_linear(MIN(1, MAX(0, r))), apx_linear(MIN(1, MAX(0, g))), apx_linear(MIN(1, MAX(0, b)))};
  };
  return c * at(_temperature) / at(6500);
}
APX_VALUE(@"type", @"color", @"temperature", @"intensity", @"name", @"attenuationStartDistance", @"attenuationEndDistance", @"attenuationFalloffExponent", @"spotInnerAngle", @"spotOuterAngle", @"castsShadow",
          @"shadowRadius", @"shadowColor", @"shadowMapSize", @"shadowSampleCount", @"shadowMode", @"shadowBias", @"orthographicScale", @"zFar", @"zNear", @"categoryBitMask", @"automaticallyAdjustsShadowProjection")
@end
