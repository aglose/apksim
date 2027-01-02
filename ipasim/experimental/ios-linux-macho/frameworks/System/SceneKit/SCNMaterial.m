// Materials, and the pictures on them.
#import "SceneKit_Private.h"
#import <objc/runtime.h>

// ---- Pictures ----
@implementation ApxSCNPicture {
  id _held;  // what it was made of, so that its address stays taken
}
- (void)dealloc { apx_image_free(&image); }
+ (ApxSCNPicture *)ofImage:(CGImageRef)from {
  static NSCache *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ cache = [NSCache new], cache.totalCostLimit = 192 << 20; });
  if (!from) return nil;
  NSValue *key = [NSValue valueWithPointer:from];
  ApxSCNPicture *p = [cache objectForKey:key];
  if (p) return p;
  size_t w = CGImageGetWidth(from), h = CGImageGetHeight(from);
  if (!w || !h) return nil;
  while (w > 4096 || h > 4096) w = MAX(1, w / 2), h = MAX(1, h / 2);
  uint8_t *rgba = calloc(w * h, 4);
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = rgba ? CGBitmapContextCreate(rgba, w, h, 8, w * 4, rgb, kCGImageAlphaPremultipliedLast) : NULL;
  CGColorSpaceRelease(rgb);
  if (!c) return free(rgba), nil;
  CGContextDrawImage(c, CGRectMake(0, 0, w, h), from);
  CGContextRelease(c);
  for (size_t i = 0; i < w * h; i++) {  // the color without the alpha
    uint8_t *q = rgba + 4 * i, a = q[3];
    if (a && a < 255) for (int k = 0; k < 3; k++) q[k] = MIN(255, (q[k] * 255 + a / 2) / a);
  }
  p = [self new];
  if (!apx_image_make(&p->image, (int)w, (int)h, rgba)) return nil;
  p->_held = (__bridge id)from;
  [cache setObject:p forKey:key cost:w * h * 5];
  return p;
}
static CGImageRef ofLayer(CALayer *layer) CF_RETURNS_RETAINED {
  CGSize size = layer.bounds.size;
  double scale = MAX(1, layer.contentsScale);
  size_t w = MIN(2048, ceil(size.width * scale)), h = MIN(2048, ceil(size.height * scale));
  if (!w || !h) return NULL;
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, rgb, kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(rgb);
  if (!c) return NULL;
  CGContextTranslateCTM(c, 0, h), CGContextScaleCTM(c, w / size.width, -(double)h / size.height);
  [layer renderInContext:c];
  CGImageRef image = CGBitmapContextCreateImage(c);
  CGContextRelease(c);
  return image;
}
static ApxSCNPicture *ofTexture(id<MTLTexture> t) {
  BOOL bgra = t.pixelFormat == MTLPixelFormatBGRA8Unorm || t.pixelFormat == MTLPixelFormatBGRA8Unorm_sRGB;
  if (!bgra && t.pixelFormat != MTLPixelFormatRGBA8Unorm && t.pixelFormat != MTLPixelFormatRGBA8Unorm_sRGB) return apx_gap("SceneKit: a Metal texture of this pixel format is not shown"), nil;
  NSUInteger w = t.width, h = t.height;
  if (!w || !h || w > 8192 || h > 8192) return nil;
  uint8_t *rgba = calloc(w * h, 4);
  if (!rgba) return nil;
  [t getBytes:rgba bytesPerRow:w * 4 fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:0];
  for (size_t i = 0; bgra && i < w * h; i++) { uint8_t b = rgba[4 * i]; rgba[4 * i] = rgba[4 * i + 2], rgba[4 * i + 2] = b; }
  static char pictures;  // the last one stays while the texture shows the same: its sizes, and the light around that is made of it, take long
  ApxSCNPicture *p = objc_getAssociatedObject(t, &pictures);
  if (p && p->image.width == (int)w && p->image.height == (int)h && !memcmp(p->image.level[0], rgba, w * h * 4)) return free(rgba), p;
  p = [ApxSCNPicture new];
  if (!apx_image_make(&p->image, (int)w, (int)h, rgba)) return nil;
  objc_setAssociatedObject(t, &pictures, p, OBJC_ASSOCIATION_RETAIN);
  return p;
}
BOOL ApxSCNVideoRuns;
static ApxSCNPicture *ofVideo(AVPlayer *player) {  // what it shows now
  static char outputs, pictures;
  static dispatch_once_t once;
  dispatch_once(&once, ^{  // one that stood still starts: the views that rest have to look again
    [NSNotificationCenter.defaultCenter addObserverForName:AVPlayerRateDidChangeNotification object:nil queue:nil usingBlock:^(NSNotification *n) {
      AVPlayerItem *i = [n.object isKindOfClass:AVPlayer.class] ? [n.object currentItem] : nil;
      if (i && objc_getAssociatedObject(i, &outputs)) ApxSCNChanged();
    }];
  });
  AVPlayerItem *item = player.currentItem;
  if (!item) return nil;
  // only something that has pictures, or may turn out to have some, is worth waiting for
  BOOL gives = item.status == AVPlayerItemStatusUnknown || (item.status == AVPlayerItemStatusReadyToPlay && item.presentationSize.width > 0);
  if (player.rate != 0 && gives) ApxSCNVideoRuns = YES;
  AVPlayerItemVideoOutput *out = objc_getAssociatedObject(item, &outputs);
  if (!out) {
    out = [[AVPlayerItemVideoOutput alloc] initWithPixelBufferAttributes:@{(id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA)}];
    [item addOutput:out];
    objc_setAssociatedObject(item, &outputs, out, OBJC_ASSOCIATION_RETAIN);
  }
  ApxSCNPicture *last = objc_getAssociatedObject(item, &pictures);
  CMTime now = item.currentTime;
  if (last && ![out hasNewPixelBufferForItemTime:now]) return last;
  CVPixelBufferRef pixels = [out copyPixelBufferForItemTime:now itemTimeForDisplay:NULL];
  if (!pixels) { if (!last && gives) ApxSCNVideoRuns = YES; return last; }  // the first one may still come
  size_t w = CVPixelBufferGetWidth(pixels), h = CVPixelBufferGetHeight(pixels);
  CVPixelBufferLockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
  const uint8_t *from = CVPixelBufferGetBaseAddress(pixels);
  size_t row = CVPixelBufferGetBytesPerRow(pixels);
  uint8_t *rgba = from && w && h && w <= 8192 && h <= 8192 && row >= w * 4 && CVPixelBufferGetPixelFormatType(pixels) == kCVPixelFormatType_32BGRA ? malloc(w * h * 4) : NULL;
  for (size_t y = 0; rgba && y < h; y++)
    for (size_t x = 0; x < w; x++) {
      const uint8_t *p = from + y * row + 4 * x;
      uint8_t *q = rgba + 4 * (y * w + x);
      q[0] = p[2], q[1] = p[1], q[2] = p[0], q[3] = 255;
    }
  CVPixelBufferUnlockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
  CVPixelBufferRelease(pixels);
  ApxSCNPicture *p = [ApxSCNPicture new];
  if (!rgba || !apx_image_make(&p->image, (int)w, (int)h, rgba)) return last;
  objc_setAssociatedObject(item, &pictures, p, OBJC_ASSOCIATION_RETAIN);
  return p;
}
static CGImageRef imageOf(id v) {  // of contents that do not change; not retained
  if ([v isKindOfClass:UIImage.class]) return [v CGImage];
  Class texture = NSClassFromString(@"SKTexture");
  if (texture && [v isKindOfClass:texture]) return ((CGImageRef (*)(id, SEL))[v methodForSelector:@selector(CGImage)])(v, @selector(CGImage));
  texture = NSClassFromString(@"MDLTexture");
  if (texture && [v isKindOfClass:texture]) return ((CGImageRef (*)(id, SEL))[v methodForSelector:@selector(imageFromTexture)])(v, @selector(imageFromTexture));
  if ([v isKindOfClass:NSString.class] || [v isKindOfClass:NSURL.class]) {
    static NSCache *files;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ files = [NSCache new], files.countLimit = 64; });
    NSString *path = [v isKindOfClass:NSURL.class] ? [v isFileURL] ? [v path] : nil : v;
    if (!path.length) return NULL;
    UIImage *i = [files objectForKey:path];
    if (!i) i = path.absolutePath ? [UIImage imageWithContentsOfFile:path] : [UIImage imageNamed:path] ?: [UIImage imageWithContentsOfFile:[NSBundle.mainBundle.resourcePath stringByAppendingPathComponent:path]];
    if (i) [files setObject:i forKey:path];
    return i.CGImage;
  }
  if (![v isKindOfClass:UIColor.class] && ![v isKindOfClass:NSNumber.class] && ![v isKindOfClass:NSArray.class] && ![v isKindOfClass:CALayer.class] && CFGetTypeID((__bridge CFTypeRef)v) == CGImageGetTypeID()) return (__bridge CGImageRef)v;
  return NULL;
}
+ (ApxSCNPicture *)of:(id)v {
  if (!v || [v isKindOfClass:UIColor.class] || [v isKindOfClass:NSNumber.class]) return nil;
  if ([v isKindOfClass:CALayer.class]) {
    CGImageRef i = ofLayer(v);
    ApxSCNPicture *p = [self ofImage:i];
    CGImageRelease(i);
    return p;
  }
  if ([v conformsToProtocol:@protocol(MTLTexture)]) return ofTexture(v);
  Class scene = NSClassFromString(@"SKScene"), view = NSClassFromString(@"SKView");
  if (scene && [v isKindOfClass:scene]) {  // drawn anew for every picture
    static UIView *hidden;
    if (!hidden) hidden = [view.alloc initWithFrame:CGRectMake(0, 0, 1, 1)];
    id texture = [hidden performSelector:NSSelectorFromString(@"_apxPictureOfScene:") withObject:v];
    return [self of:texture];
  }
  if ([v isKindOfClass:AVPlayer.class]) return ofVideo(v);
  if ([v isKindOfClass:AVCaptureDevice.class]) return nil;  // there is no camera here
  return [self ofImage:imageOf(v)];
}
@end

@implementation ApxSCNAround {
  NSArray<ApxSCNPicture *> *_from, *_faces;
}
+ (ApxSCNAround *)of:(SCNMaterialProperty *)property {
  id v = property.contents;
  if (!v || ([v isKindOfClass:NSArray.class] && [v count] != 6)) return nil;
  static char tie;
  NSMutableArray<ApxSCNPicture *> *from = [NSMutableArray new];
  for (id one in [v isKindOfClass:NSArray.class] ? v : @[v]) {
    ApxSCNPicture *p = [ApxSCNPicture of:one];
    if (!p) return nil;
    [from addObject:p];
  }
  ApxSCNAround *a = objc_getAssociatedObject(v, &tie);
  BOOL same = a && a->_from.count == from.count;
  for (NSUInteger i = 0; same && i < from.count; i++) same = a->_from[i] == from[i];  // a film or a scene gives another picture when it goes on
  if (!same) {
    a = [self new], a->_from = from;
    ApxImage *first = &from[0]->image;
    int w = first->width, h = first->height;
    if (from.count == 6) for (int f = 0; f < 6; f++) a->s.face[f] = &from[f]->image;
    else if (h == 6 * w || w == 6 * h) {  // the six in one picture, beside or below each other
      int n = MIN(w, h);
      NSMutableArray *faces = [NSMutableArray new];
      for (int f = 0; f < 6; f++) {
        uint8_t *rgba = malloc((size_t)n * n * 4);
        for (int y = 0; rgba && y < n; y++) memcpy(rgba + (size_t)y * n * 4, first->level[0] + 4 * ((size_t)(h > w ? y + f * n : y) * w + (h > w ? 0 : f * n)), n * 4);
        ApxSCNPicture *one = [ApxSCNPicture new];
        if (!apx_image_make(&one->image, n, n, rgba)) return nil;
        a->s.face[f] = &one->image, [faces addObject:one];
      }
      a->_faces = faces;
    } else a->s.sphere = first;
    a->s.intensity = 1;
    apx_surroundings_light(&a->s);
    objc_setAssociatedObject(v, &tie, a, OBJC_ASSOCIATION_RETAIN);
  }
  a->s.intensity = property.intensity;
  return a;
}
@end

// ---- Properties ----
@implementation SCNMaterialProperty {
  id _contents;
}
APX_ANIMATABLE
+ (instancetype)materialPropertyWithContents:(id)contents {
  SCNMaterialProperty *p = [self new];
  p.contents = contents;
  return p;
}
- (instancetype)init {
  if ((self = [super init]))
    _intensity = 1, _contentsTransform = SCNMatrix4Identity, _minificationFilter = _magnificationFilter = SCNFilterModeLinear, _mipFilter = SCNFilterModeNearest, _maxAnisotropy = MAXFLOAT, _textureComponents = SCNColorMaskAll;
  return self;
}
- (id)contents { return _apxSet ? _contents : _apxFallback; }
- (void)setContents:(id)v {
  ApxSCNWillChange(self, @"contents");
  _contents = [v isKindOfClass:NSArray.class] ? [v copy] : v, _apxSet = YES;
  Class texture = NSClassFromString(@"SKTexture");
  if (texture && [v isKindOfClass:texture]) _magnificationFilter = _minificationFilter = [[v valueForKey:@"filteringMode"] integerValue] ? SCNFilterModeLinear : SCNFilterModeNearest;
}
APX_ANIMATED(CGFloat, intensity, setIntensity) APX_ANIMATED(SCNMatrix4, contentsTransform, setContentsTransform)
APX_SHOWN(SCNWrapMode, wrapS, setWrapS) APX_SHOWN(SCNWrapMode, wrapT, setWrapT) APX_SHOWN(SCNFilterMode, minificationFilter, setMinificationFilter)
APX_SHOWN(SCNFilterMode, magnificationFilter, setMagnificationFilter) APX_SHOWN(SCNFilterMode, mipFilter, setMipFilter) APX_SHOWN(CGFloat, maxAnisotropy, setMaxAnisotropy)
APX_SHOWN(NSInteger, mappingChannel, setMappingChannel) APX_SHOWN(id, borderColor, setBorderColor) APX_SHOWN(SCNColorMask, textureComponents, setTextureComponents)
- (ApxMap)_apxMapRaw:(BOOL)raw keep:(NSMutableArray *)keep {
  static const uint8_t wraps[] = {APX_CLAMP, APX_REPEAT, APX_BORDER, APX_MIRROR}, filters[] = {0, APX_NEAREST, APX_LINEAR};
  SCNMatrix4 t = _contentsTransform;
  ApxMap m = {.intensity = _intensity, .u = {t.m11, t.m21, t.m41}, .v = {t.m12, t.m22, t.m42}, .wrap_s = wraps[_wrapS & 3], .wrap_t = wraps[_wrapT & 3], .raw = raw,
              .magnify = filters[MIN(2, MAX(0, _magnificationFilter))], .minify = filters[MIN(2, MAX(0, _minificationFilter))], .mip = filters[MIN(2, MAX(0, _mipFilter))], .channel = _mappingChannel == 1};
  if (_textureComponents == SCNColorMaskRed) m.component = 1;
  else if (_textureComponents == SCNColorMaskGreen) m.component = 2;
  else if (_textureComponents == SCNColorMaskBlue) m.component = 3;
  else if (_textureComponents == SCNColorMaskAlpha) m.component = 4;
  id v = self.contents;
  ApxSCNPicture *p = [v isKindOfClass:NSArray.class] ? nil : [ApxSCNPicture of:v];
  if (p) [keep addObject:p], m.image = &p->image;
  V4 (^color)(id) = ^V4(id c) {
    V4 x = ApxSCNColor(c);
    if (raw && [c isKindOfClass:UIColor.class]) x = (V4){apx_srgb(x.x), apx_srgb(x.y), apx_srgb(x.z), x.w};
    return simd_make_float4(x.xyz * x.w, x.w);
  };
  if (!p) m.color = v && ![v isKindOfClass:NSArray.class] ? color(v) : (V4){0, 0, 0, v ? 1 : 0};
  if (_borderColor) m.border = color(_borderColor);
  return m;
}
- (BOOL)_apxIsAround {
  id v = self.contents;
  if ([v isKindOfClass:NSArray.class]) return [v count] == 6;
  CGImageRef i = v ? imageOf(v) : NULL;
  if (!i) return NO;
  size_t w = CGImageGetWidth(i), h = CGImageGetHeight(i);
  return w == 6 * h || h == 6 * w;
}
+ (id)precomputedLightingEnvironmentContentsWithData:(NSData *)data error:(NSError **)error { return [self _apxNoPrecomputed:error]; }
+ (id)precomputedLightingEnvironmentContentsWithURL:(NSURL *)url error:(NSError **)error { return [self _apxNoPrecomputed:error]; }
+ (NSData *)precomputedLightingEnvironmentDataForContents:(id)contents device:(id<MTLDevice>)device error:(NSError **)error { return [self _apxNoPrecomputed:error]; }
+ (id)_apxNoPrecomputed:(NSError **)error {
  if (error) *error = [NSError errorWithDomain:SCNErrorDomain code:0 userInfo:@{NSLocalizedDescriptionKey : @"Precomputed lighting environments are not supported."}];
  return nil;
}
APX_CODED(@"contents", @"intensity", @"contentsTransform", @"wrapS", @"wrapT", @"minificationFilter", @"magnificationFilter", @"mipFilter", @"mappingChannel", @"borderColor", @"textureComponents")
- (void)_apxTake:(SCNMaterialProperty *)p { ApxSCNCopy(p, self), _apxSet = p->_apxSet; }
@end

// ---- Materials ----
@implementation SCNMaterial {
  NSMutableDictionary *_apxValues;
}
APX_ANIMATABLE
@synthesize program = _program, shaderModifiers = _shaderModifiers, minimumLanguageVersion = _minimumLanguageVersion;
+ (instancetype)material { return [self new]; }
static SCNMaterialProperty *plain(id contents) {
  SCNMaterialProperty *p = [SCNMaterialProperty new];
  p->_apxFallback = contents;
  return p;
}
- (instancetype)init {
  if ((self = [super init])) {
    UIColor *white = UIColor.whiteColor, *black = UIColor.blackColor;
    _diffuse = plain(white), _ambient = plain([UIColor colorWithWhite:0.2 alpha:1]), _specular = plain(black), _emission = plain(black), _transparent = plain(black), _multiply = plain(white), _reflective = plain(white);
    _normal = plain(white), _metalness = plain(@0), _roughness = plain(@0.5), _ambientOcclusion = plain(white), _selfIllumination = plain(black), _displacement = plain(black);  // UNDOCUMENTED: 0 and 0.5
    _clearCoat = plain(@0), _clearCoatRoughness = plain(@0), _clearCoatNormal = plain(white);
    _lightingModelName = SCNLightingModelBlinn, _shininess = 20, _locksAmbientWithDiffuse = YES, _transparency = 1, _litPerPixel = YES, _writesToDepthBuffer = _readsFromDepthBuffer = YES, _colorBufferWriteMask = SCNColorMaskAll;
  }
  return self;
}
APX_SHOWN(SCNLightingModel, lightingModelName, setLightingModelName) APX_ANIMATED(CGFloat, shininess, setShininess) APX_ANIMATED(CGFloat, fresnelExponent, setFresnelExponent)
APX_ANIMATED(CGFloat, transparency, setTransparency) APX_SHOWN(BOOL, locksAmbientWithDiffuse, setLocksAmbientWithDiffuse) APX_SHOWN(SCNTransparencyMode, transparencyMode, setTransparencyMode)
APX_SHOWN(SCNBlendMode, blendMode, setBlendMode) APX_SHOWN(BOOL, doubleSided, setDoubleSided) APX_SHOWN(SCNCullMode, cullMode, setCullMode) APX_SHOWN(SCNFillMode, fillMode, setFillMode)
APX_SHOWN(BOOL, writesToDepthBuffer, setWritesToDepthBuffer) APX_SHOWN(BOOL, readsFromDepthBuffer, setReadsFromDepthBuffer) APX_SHOWN(SCNColorMask, colorBufferWriteMask, setColorBufferWriteMask)
APX_SHADABLE
- (void)_apxFill:(ApxMaterial *)m keep:(NSMutableArray *)keep {
  NSString *model = _lightingModelName;
  *m = (ApxMaterial){
    .diffuse = [_diffuse _apxMapRaw:NO keep:keep], .ambient = [_ambient _apxMapRaw:NO keep:keep], .specular = [_specular _apxMapRaw:NO keep:keep], .emission = [_emission _apxMapRaw:NO keep:keep],
    .transparent = [_transparent _apxMapRaw:NO keep:keep], .multiply = [_multiply _apxMapRaw:NO keep:keep], .normal = [_normal _apxMapRaw:YES keep:keep], .metalness = [_metalness _apxMapRaw:YES keep:keep],
    .roughness = [_roughness _apxMapRaw:YES keep:keep], .occlusion = [_ambientOcclusion _apxMapRaw:YES keep:keep], .self = [_selfIllumination _apxMapRaw:NO keep:keep], .coat = [_clearCoat _apxMapRaw:YES keep:keep],
    .coat_roughness = [_clearCoatRoughness _apxMapRaw:YES keep:keep], .shininess = _shininess, .fresnel = _fresnelExponent, .transparency = _transparency, .blend = _blendMode, .ambient_is_diffuse = _locksAmbientWithDiffuse,
    .rgb_zero = _transparencyMode == SCNTransparencyModeRGBZero, .reads_depth = _readsFromDepthBuffer, .writes_depth = _writesToDepthBuffer, .mask = _colorBufferWriteMask,
    .has_self = _selfIllumination->_apxSet && _selfIllumination.contents, .has_coat = _clearCoat->_apxSet};
  m->model = [model isEqual:SCNLightingModelConstant] ? APX_CONSTANT : [model isEqual:SCNLightingModelLambert] ? APX_LAMBERT : [model isEqual:SCNLightingModelPhong] ? APX_PHONG :
             [model isEqual:SCNLightingModelPhysicallyBased] ? APX_PHYSICAL : [model isEqual:SCNLightingModelShadowOnly] ? APX_SHADOW_ONLY : APX_BLINN;
  m->has_normal = m->normal.image != NULL;
  if (_reflective->_apxSet && _reflective.contents) {
    m->has_reflective = 1;
    if (_reflective._apxIsAround) {
      ApxSCNAround *a = [ApxSCNAround of:_reflective];
      if (a) [keep addObject:a], m->reflected = &a->s;
      else m->has_reflective = 0;
    } else m->reflective = [_reflective _apxMapRaw:NO keep:keep];
  }
  if (_clearCoatNormal->_apxSet && m->has_coat) m->coat_normal = [_clearCoatNormal _apxMapRaw:YES keep:keep], m->has_coat_normal = m->coat_normal.image != NULL;
}
- (BOOL)_apxLetsThrough:(const ApxMaterial *)m {
  if (m->blend != APX_ALPHA || m->transparency < 1 || !m->reads_depth || !m->writes_depth || m->mask != 15 || m->model == APX_SHADOW_ONLY) return m->blend != APX_REPLACE || m->mask != 15 || !m->reads_depth || !m->writes_depth;
  if (m->diffuse.image ? !m->diffuse.image->opaque : m->diffuse.color.w < 1) return YES;
  if (m->rgb_zero) return m->transparent.image || simd_reduce_add(m->transparent.color.xyz) > 0;
  return m->transparent.image ? !m->transparent.image->opaque : m->transparent.color.w < 1;
}
static NSArray<NSString *> *slots(void) {
  return @[@"diffuse", @"ambient", @"specular", @"emission", @"transparent", @"multiply", @"reflective", @"normal", @"metalness", @"roughness", @"ambientOcclusion", @"selfIllumination", @"displacement", @"clearCoat",
           @"clearCoatRoughness", @"clearCoatNormal"];
}
+ (NSArray *)_apxKeys {
  return @[@"name", @"lightingModelName", @"shininess", @"fresnelExponent", @"locksAmbientWithDiffuse", @"transparency", @"transparencyMode", @"blendMode", @"litPerPixel", @"doubleSided", @"cullMode", @"fillMode",
           @"writesToDepthBuffer", @"readsFromDepthBuffer", @"colorBufferWriteMask", @"shaderModifiers"];
}
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone {
  SCNMaterial *m = [self.class new];
  ApxSCNCopy(self, m);
  for (NSString *k in slots()) [[m valueForKey:k] _apxTake:[self valueForKey:k]];
  m->_program = _program;
  @synchronized(self) { m->_apxValues = [_apxValues mutableCopy]; }
  return m;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    ApxSCNDecode(self, coder);
    for (NSString *k in slots()) {
      SCNMaterialProperty *p = [coder decodeObjectOfClass:SCNMaterialProperty.class forKey:k];
      if (p) [[self valueForKey:k] _apxTake:p];
    }
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  ApxSCNEncode(self, coder);
  for (NSString *k in slots()) {
    SCNMaterialProperty *p = [self valueForKey:k];
    if (p->_apxSet) [coder encodeObject:p forKey:k];
  }
}
@end
