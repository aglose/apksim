// ARKit without a camera that sees anything: what apps make themselves is real (configurations, anchors, reference images, rays), and so is the
// arithmetic of a camera.
#import <ARKit/ARKit.h>
#import "ApxSystem_Private.h"
#import "ARKit_Private.h"
#import "apx.h"

NSString *const ARErrorDomain = @"ARErrorDomain";
NSError *ApxARError(ARErrorCode code) {
  NSString *say = code == ARErrorCodeUnsupportedConfiguration ? @"This device does not support the configuration." : code == ARErrorCodeInvalidReferenceImage ? @"The image has too little in it to be found."
                  : code == ARErrorCodeInvalidReferenceObject ? @"The object cannot be read." : code == ARErrorCodeFileIOFailed ? @"The file cannot be read or written."
                  : code == ARErrorCodeInvalidWorldMap ? @"The world map cannot be read." : code == ARErrorCodeObjectMergeFailed ? @"The objects have nothing in common." : @"The request failed.";
  return [NSError errorWithDomain:ARErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey : say}];
}

// ---- Configurations ----
@implementation ARVideoFormat
- (id)copyWithZone:(NSZone *)z { return self; }
@end
@implementation ARConfiguration
+ (BOOL)isSupported { return NO; }
+ (NSArray<ARVideoFormat *> *)supportedVideoFormats { return @[]; }
+ (ARVideoFormat *)recommendedVideoFormatFor4KResolution { return nil; }
+ (ARVideoFormat *)recommendedVideoFormatForHighResolutionFrameCapturing { return nil; }
+ (BOOL)supportsFrameSemantics:(ARFrameSemantics)semantics { return NO; }
+ (NSArray<NSString *> *)_apxKeys { return @[ @"videoFormat", @"worldAlignment", @"lightEstimationEnabled", @"providesAudioData", @"frameSemantics", @"videoHDRAllowed" ]; }  // what a copy has too
- (instancetype)init {
  if ((self = [super init])) _lightEstimationEnabled = YES;
  return self;
}
- (id)copyWithZone:(NSZone *)z {
  ARConfiguration *c = [[self.class allocWithZone:z] init];
  for (Class k = self.class; [k isSubclassOfClass:ARConfiguration.class]; k = k.superclass)
    for (NSString *key in [k _apxKeys]) [c setValue:[self valueForKey:key] forKey:key];
  return c;
}
@end
@implementation ARWorldTrackingConfiguration
+ (BOOL)supportsUserFaceTracking { return NO; }
+ (BOOL)supportsAppClipCodeTracking { return NO; }
+ (BOOL)supportsSceneReconstruction:(ARSceneReconstruction)r { return NO; }
+ (NSArray<NSString *> *)_apxKeys {
  return @[ @"autoFocusEnabled", @"environmentTexturing", @"wantsHDREnvironmentTextures", @"planeDetection", @"initialWorldMap", @"detectionImages", @"automaticImageScaleEstimationEnabled",
            @"maximumNumberOfTrackedImages", @"detectionObjects", @"collaborationEnabled", @"userFaceTrackingEnabled", @"appClipCodeTrackingEnabled", @"sceneReconstruction" ];
}
- (instancetype)init {
  if ((self = [super init])) _autoFocusEnabled = YES, _wantsHDREnvironmentTextures = YES, _detectionImages = NSSet.set, _detectionObjects = NSSet.set;  // UNDOCUMENTED: of textures in HDR
  return self;
}
@synthesize detectionImages = _detectionImages;
- (void)setDetectionImages:(NSSet *)images { @synchronized(self) { _detectionImages = [images copy] ?: NSSet.set; } }
- (NSSet *)detectionImages { @synchronized(self) { return _detectionImages; } }
@end
@implementation AROrientationTrackingConfiguration
+ (NSArray<NSString *> *)_apxKeys { return @[ @"autoFocusEnabled" ]; }
- (instancetype)init {
  if ((self = [super init])) _autoFocusEnabled = YES;
  return self;
}
@end
@implementation ARPositionalTrackingConfiguration
+ (NSArray<NSString *> *)_apxKeys { return @[ @"planeDetection", @"initialWorldMap" ]; }
- (instancetype)init { return [super init]; }
@end
@implementation ARFaceTrackingConfiguration
+ (NSInteger)supportedNumberOfTrackedFaces { return 0; }  // UNDOCUMENTED: of a device that tracks none
+ (BOOL)supportsWorldTracking { return NO; }
+ (NSArray<NSString *> *)_apxKeys { return @[ @"maximumNumberOfTrackedFaces", @"worldTrackingEnabled" ]; }
- (instancetype)init {
  if ((self = [super init])) _maximumNumberOfTrackedFaces = 1;
  return self;
}
@end
@implementation ARImageTrackingConfiguration
+ (NSArray<NSString *> *)_apxKeys { return @[ @"autoFocusEnabled", @"trackingImages", @"maximumNumberOfTrackedImages" ]; }
- (instancetype)init {
  if ((self = [super init])) _autoFocusEnabled = YES, _trackingImages = NSSet.set, _maximumNumberOfTrackedImages = 1;  // UNDOCUMENTED: 1
  return self;
}
@end
@implementation ARObjectScanningConfiguration
+ (NSArray<NSString *> *)_apxKeys { return @[ @"autoFocusEnabled", @"planeDetection" ]; }
- (instancetype)init {
  if ((self = [super init])) _autoFocusEnabled = YES;
  return self;
}
@end
@implementation ARBodyTrackingConfiguration
+ (BOOL)supportsAppClipCodeTracking { return NO; }
+ (NSArray<NSString *> *)_apxKeys {
  return @[ @"autoFocusEnabled", @"initialWorldMap", @"environmentTexturing", @"wantsHDREnvironmentTextures", @"planeDetection", @"detectionImages", @"automaticImageScaleEstimationEnabled",
            @"automaticSkeletonScaleEstimationEnabled", @"maximumNumberOfTrackedImages", @"appClipCodeTrackingEnabled" ];
}
- (instancetype)init {
  if ((self = [super init])) _autoFocusEnabled = YES, _wantsHDREnvironmentTextures = YES, _detectionImages = NSSet.set, self.frameSemantics = ARFrameSemanticBodyDetection;  // "By default … includes bodyDetection"
  return self;
}
@end
@implementation ARGeoTrackingConfiguration
+ (BOOL)supportsAppClipCodeTracking { return NO; }
+ (NSArray<NSString *> *)_apxKeys {
  return @[ @"environmentTexturing", @"wantsHDREnvironmentTextures", @"planeDetection", @"detectionImages", @"automaticImageScaleEstimationEnabled", @"maximumNumberOfTrackedImages", @"detectionObjects",
            @"appClipCodeTrackingEnabled" ];
}
+ (void)checkAvailabilityWithCompletionHandler:(void (^)(BOOL, NSError *))done {
  dispatch_async(dispatch_get_global_queue(0, 0), ^{ done(NO, ApxARError(ARErrorCodeUnsupportedConfiguration)); });  // "on an arbitrary serial queue"
}
+ (void)checkAvailabilityAtCoordinate:(CLLocationCoordinate2D)at completionHandler:(void (^)(BOOL, NSError *))done { [self checkAvailabilityWithCompletionHandler:done]; }
- (instancetype)init {
  if ((self = [super init])) self.worldAlignment = ARWorldAlignmentGravityAndHeading, _wantsHDREnvironmentTextures = YES, _detectionImages = NSSet.set, _detectionObjects = NSSet.set;
  return self;
}
@synthesize detectionImages = _detectionImages;
- (void)setDetectionImages:(NSSet *)images { @synchronized(self) { _detectionImages = [images copy] ?: NSSet.set; } }
- (NSSet *)detectionImages { @synchronized(self) { return _detectionImages; } }
@end

// ---- Reference images ----
@implementation ARReferenceImage {
  CGImageRef _image;
}
@synthesize physicalSize = _physicalSize;
+ (NSSet<ARReferenceImage *> *)referenceImagesInGroupNamed:(NSString *)name bundle:(NSBundle *)bundle {
  apx_gap("ARKit: AR resource groups of an asset catalog are not read");
  return nil;
}
- (instancetype)initWithCGImage:(CGImageRef)image orientation:(CGImagePropertyOrientation)o physicalWidth:(CGFloat)width {
  if ((self = [super init])) {
    _image = CGImageRetain(image);
    CGFloat w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    if (o >= kCGImagePropertyOrientationLeftMirrored) w = CGImageGetHeight(image), h = CGImageGetWidth(image);  // the four that lie on their side
    _physicalSize = CGSizeMake(width, w > 0 ? width * h / w : 0);
  }
  return self;
}
- (instancetype)initWithPixelBuffer:(CVPixelBufferRef)buffer orientation:(CGImagePropertyOrientation)o physicalWidth:(CGFloat)width {
  CIImage *ci = buffer ? [CIImage imageWithCVPixelBuffer:buffer] : nil;
  CGImageRef image = ci ? [[CIContext context] createCGImage:ci fromRect:ci.extent] : NULL;
  self = [self initWithCGImage:image orientation:o physicalWidth:width];
  CGImageRelease(image);
  return self;
}
- (void)dealloc { CGImageRelease(_image); }
- (id)copyWithZone:(NSZone *)z {
  ARReferenceImage *c = [[self.class allocWithZone:z] initWithCGImage:_image orientation:kCGImagePropertyOrientationUp physicalWidth:_physicalSize.width];
  c->_physicalSize = _physicalSize;
  c.name = _name;
  return c;
}
- (void)validateWithCompletionHandler:(void (^)(NSError *))done {
  // "For example, an image that's all white." UNDOCUMENTED: from when on there is enough to see; here when the greys of a small copy spread by 2%.
  enum { N = 64 };
  uint8_t grey[N * N] = {0};
  CGColorSpaceRef space = CGColorSpaceCreateDeviceGray();
  CGContextRef c = CGBitmapContextCreate(grey, N, N, 8, N, space, (CGBitmapInfo)kCGImageAlphaNone);
  if (c && _image) CGContextDrawImage(c, CGRectMake(0, 0, N, N), _image);
  CGContextRelease(c);
  CGColorSpaceRelease(space);
  double sum = 0, squares = 0;
  for (int i = 0; i < N * N; i++) sum += grey[i], squares += grey[i] * grey[i];
  double mean = sum / (N * N), spread = sqrt(MAX(squares / (N * N) - mean * mean, 0));
  NSError *error = spread < 255 * .02 || !(_physicalSize.width > 0) ? ApxARError(ARErrorCodeInvalidReferenceImage) : nil;
  ApxOnMain(^{ done(error); });
}
@end

// ---- Anchors ----
@implementation ARAnchor
@synthesize identifier = _identifier, name = _name, sessionIdentifier = _sessionIdentifier, transform = _transform;
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithTransform:(simd_float4x4)t {
  if ((self = [super init])) _identifier = NSUUID.UUID, _transform = t;
  return self;
}
- (instancetype)initWithName:(NSString *)name transform:(simd_float4x4)t {
  if ((self = [self initWithTransform:t])) _name = [name copy];
  return self;
}
- (instancetype)initWithAnchor:(ARAnchor *)a {
  if (!a) return nil;
  if ((self = [super init])) _identifier = a->_identifier, _name = a->_name, _transform = a->_transform, _sessionIdentifier = a->_sessionIdentifier;
  return self;
}
- (id)copyWithZone:(NSZone *)z { return [[self.class allocWithZone:z] initWithAnchor:self]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  NSUUID *identifier = [c decodeObjectOfClass:NSUUID.class forKey:@"identifier"];
  NSData *t = [c decodeObjectOfClass:NSData.class forKey:@"transform"];
  if (!identifier || t.length != sizeof _transform || !(self = [super init])) return nil;
  _identifier = identifier;
  _name = [c decodeObjectOfClass:NSString.class forKey:@"name"];
  _sessionIdentifier = [c decodeObjectOfClass:NSUUID.class forKey:@"session"];
  [t getBytes:&_transform length:sizeof _transform];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_identifier forKey:@"identifier"];
  [c encodeObject:_name forKey:@"name"];
  [c encodeObject:_sessionIdentifier forKey:@"session"];
  [c encodeObject:[NSData dataWithBytes:&_transform length:sizeof _transform] forKey:@"transform"];
}
@end
@implementation AREnvironmentProbeAnchor
- (instancetype)initWithTransform:(simd_float4x4)t extent:(simd_float3)extent {
  if ((self = [super initWithTransform:t])) _extent = extent;
  return self;
}
- (instancetype)initWithName:(NSString *)name transform:(simd_float4x4)t extent:(simd_float3)extent {
  if ((self = [super initWithName:name transform:t])) _extent = extent;
  return self;
}
- (instancetype)initWithAnchor:(ARAnchor *)a {
  if ((self = [super initWithAnchor:a]) && [a isKindOfClass:AREnvironmentProbeAnchor.class]) _extent = ((AREnvironmentProbeAnchor *)a).extent;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) _extent = (simd_float3){[c decodeFloatForKey:@"x"], [c decodeFloatForKey:@"y"], [c decodeFloatForKey:@"z"]};
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeFloat:_extent.x forKey:@"x"];
  [c encodeFloat:_extent.y forKey:@"y"];
  [c encodeFloat:_extent.z forKey:@"z"];
}
@end
@implementation ARGeoAnchor
@synthesize coordinate = _coordinate, altitude = _altitude, altitudeSource = _altitudeSource;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)at {
  if ((self = [super initWithTransform:matrix_identity_float4x4])) _coordinate = at;  // a session would place it
  return self;
}
- (instancetype)initWithName:(NSString *)name coordinate:(CLLocationCoordinate2D)at {
  if ((self = [super initWithName:name transform:matrix_identity_float4x4])) _coordinate = at;
  return self;
}
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)at altitude:(CLLocationDistance)altitude {
  if ((self = [self initWithCoordinate:at])) _altitude = @(altitude), _altitudeSource = ARAltitudeSourceUserDefined;
  return self;
}
- (instancetype)initWithName:(NSString *)name coordinate:(CLLocationCoordinate2D)at altitude:(CLLocationDistance)altitude {
  if ((self = [self initWithName:name coordinate:at])) _altitude = @(altitude), _altitudeSource = ARAltitudeSourceUserDefined;
  return self;
}
- (instancetype)initWithAnchor:(ARAnchor *)a {
  if ((self = [super initWithAnchor:a]) && [a isKindOfClass:ARGeoAnchor.class]) {
    ARGeoAnchor *g = (ARGeoAnchor *)a;
    _coordinate = g->_coordinate, _altitude = g->_altitude, _altitudeSource = g->_altitudeSource;
  }
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [super initWithCoder:c])) {
    _coordinate = CLLocationCoordinate2DMake([c decodeDoubleForKey:@"latitude"], [c decodeDoubleForKey:@"longitude"]);
    _altitude = [c decodeObjectOfClass:NSNumber.class forKey:@"altitude"];
    _altitudeSource = [c decodeIntegerForKey:@"altitudeSource"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [super encodeWithCoder:c];
  [c encodeDouble:_coordinate.latitude forKey:@"latitude"];
  [c encodeDouble:_coordinate.longitude forKey:@"longitude"];
  [c encodeObject:_altitude forKey:@"altitude"];
  [c encodeInteger:_altitudeSource forKey:@"altitudeSource"];
}
- (BOOL)isTracked { return NO; }
@end

@implementation ARRaycastQuery
@synthesize origin = _origin, direction = _direction, target = _target, targetAlignment = _targetAlignment;
- (instancetype)initWithOrigin:(simd_float3)origin direction:(simd_float3)direction allowingTarget:(ARRaycastTarget)target alignment:(ARRaycastTargetAlignment)alignment {
  if ((self = [super init])) _origin = origin, _direction = direction, _target = target, _targetAlignment = alignment;
  return self;
}
@end

// ---- The camera ----
// Camera space is that of the picture as the sensor takes it, which is upright when the home button is on the right: x to the right, y up, z to who looks.
@implementation ARCamera
@synthesize transform = _transform, intrinsics = _intrinsics, imageResolution = _imageResolution, trackingState = _trackingState, trackingStateReason = _trackingStateReason;
- (instancetype)initApxTransform:(simd_float4x4)t intrinsics:(simd_float3x3)k resolution:(CGSize)size {
  if ((self = [super init])) _transform = t, _intrinsics = k, _imageResolution = size;
  return self;
}
- (id)copyWithZone:(NSZone *)z { return self; }
- (simd_float3)eulerAngles {  // roll, then pitch, then yaw: Ry · Rx · Rz
  simd_float4 x = _transform.columns[0], y = _transform.columns[1], z = _transform.columns[2];
  return (simd_float3){asinf(fminf(fmaxf(-z.y, -1), 1)), atan2f(z.x, z.z), atan2f(x.y, y.y)};
}
static simd_float2x2 turn(UIInterfaceOrientation o) {  // from camera space to that of a view of this orientation
  switch (o) {
    case UIInterfaceOrientationPortrait: return (simd_float2x2){{{0, -1}, {1, 0}}};
    case UIInterfaceOrientationPortraitUpsideDown: return (simd_float2x2){{{0, 1}, {-1, 0}}};
    case UIInterfaceOrientationLandscapeLeft: return (simd_float2x2){{{-1, 0}, {0, -1}}};
    default: return (simd_float2x2){{{1, 0}, {0, 1}}};
  }
}
- (simd_float4x4)viewMatrixForOrientation:(UIInterfaceOrientation)o {
  simd_float2x2 r = turn(o);
  simd_float4x4 m = matrix_identity_float4x4;
  m.columns[0].xy = r.columns[0];
  m.columns[1].xy = r.columns[1];
  return simd_mul(m, simd_inverse(_transform));
}
- (simd_float4x4)projectionMatrixForOrientation:(UIInterfaceOrientation)o viewportSize:(CGSize)view zNear:(CGFloat)near zFar:(CGFloat)far {
  // UNDOCUMENTED: that the picture fills the view, and that depth goes from 0 to 1, as Metal has it.
  BOOL upright = UIInterfaceOrientationIsPortrait(o);
  float width = _imageResolution.width, height = _imageResolution.height, fx = _intrinsics.columns[0].x, fy = _intrinsics.columns[1].y;
  float across = upright ? height : width, down = upright ? width : height;
  float scale = fmaxf((float)view.width / across, (float)view.height / down);
  simd_float2x2 r = turn(o);
  simd_float2 off = {_intrinsics.columns[2].x - (width - 1) / 2, (height - 1) / 2 - _intrinsics.columns[2].y};  // from the middle to the principal point
  off = r.columns[0] * off.x + r.columns[1] * off.y;
  simd_float4x4 p = {0};
  p.columns[0].x = 2 * scale * (upright ? fy : fx) / view.width;
  p.columns[1].y = 2 * scale * (upright ? fx : fy) / view.height;
  p.columns[2] = (simd_float4){-2 * scale * off.x / view.width, -2 * scale * off.y / view.height, isfinite(far) ? far / (near - far) : -1, -1};
  p.columns[3].z = isfinite(far) ? near * far / (near - far) : -near;
  return p;
}
- (simd_float4x4)projectionMatrix { return [self projectionMatrixForOrientation:UIInterfaceOrientationLandscapeRight viewportSize:_imageResolution zNear:.001 zFar:INFINITY]; }
- (CGPoint)projectPoint:(simd_float3)at orientation:(UIInterfaceOrientation)o viewportSize:(CGSize)view {
  simd_float4x4 m = simd_mul([self projectionMatrixForOrientation:o viewportSize:view zNear:.001 zFar:1000], [self viewMatrixForOrientation:o]);
  simd_float4 c = simd_mul(m, simd_make_float4(at, 1));
  return CGPointMake((c.x / c.w + 1) / 2 * view.width, (1 - c.y / c.w) / 2 * view.height);
}
- (simd_float3)unprojectPoint:(CGPoint)at ontoPlaneWithTransform:(simd_float4x4)plane orientation:(UIInterfaceOrientation)o viewportSize:(CGSize)view {
  simd_float4x4 p = [self projectionMatrixForOrientation:o viewportSize:view zNear:.001 zFar:1000], toWorld = simd_inverse([self viewMatrixForOrientation:o]);
  float x = at.x / view.width * 2 - 1, y = 1 - at.y / view.height * 2;
  simd_float4 ray = simd_mul(toWorld, (simd_float4){(x + p.columns[2].x) / p.columns[0].x, (y + p.columns[2].y) / p.columns[1].y, -1, 0});
  simd_float3 from = _transform.columns[3].xyz, up = plane.columns[1].xyz;
  float along = simd_dot(ray.xyz, up), t = simd_dot(plane.columns[3].xyz - from, up) / along;
  if (fabsf(along) < 1e-7f || !(t >= 0)) return (simd_float3){NAN, NAN, NAN};  // UNDOCUMENTED: what stands for none outside of Swift
  return from + ray.xyz * t;
}
@end

// ---- What only a session makes ----
@implementation ARImageAnchor
- (BOOL)isTracked { return NO; }
@end
@implementation ARObjectAnchor
@end
@implementation ARParticipantAnchor
@end
@implementation ARAppClipCodeAnchor
- (BOOL)isTracked { return NO; }
@end
@implementation ARPlaneExtent
@end
@implementation ARPlaneAnchor
+ (BOOL)isClassificationSupported { return NO; }
@end
@implementation ARGeometrySource
@end
@implementation ARGeometryElement
@end
@implementation ARMeshGeometry
@end
@implementation ARMeshAnchor
@end
@implementation ARFaceGeometry
- (instancetype)initWithBlendShapes:(NSDictionary *)shapes { return nil; }
@end
@implementation ARFaceAnchor
- (BOOL)isTracked { return NO; }
@end
@implementation ARBody2D
@end
@implementation ARBodyAnchor
- (BOOL)isTracked { return NO; }
@end
@implementation ARRaycastResult
@end
@implementation ARTrackedRaycast
- (void)stopTracking {}
@end
@implementation ARHitTestResult
@end
@implementation ARLightEstimate
@end
@implementation ARDirectionalLightEstimate
@end
@implementation ARDepthData
@end
@implementation ARFrame
@end
@implementation ARGeoTrackingStatus
@end
@implementation ARCollaborationData
@end
