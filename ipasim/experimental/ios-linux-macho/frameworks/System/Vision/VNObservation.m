// What requests find. Only rectangles and barcodes are ever found; the other observations are there for the apps that name them, and
// answer with what they were made with.
#import <objc/runtime.h>
#import "VNObservation_Private.h"

@implementation VNObservation
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  self = [super init];
  _uuid = [NSUUID UUID], _confidence = 1, _timeRange = kCMTimeRangeZero;
  return self;
}
- (id)copyWithZone:(NSZone *)zone { return self; }
- (instancetype)initWithCoder:(NSCoder *)d {
  self = [super init];
  _uuid = [d decodeObjectOfClass:[NSUUID class] forKey:@"uuid"] ?: [NSUUID UUID];
  _confidence = [d decodeFloatForKey:@"confidence"], _requestRevision = (NSUInteger)[d decodeIntegerForKey:@"revision"];
  _timeRange = kCMTimeRangeZero;
  return self;
}
- (void)encodeWithCoder:(NSCoder *)e {
  [e encodeObject:_uuid forKey:@"uuid"];
  [e encodeFloat:_confidence forKey:@"confidence"], [e encodeInteger:(NSInteger)_requestRevision forKey:@"revision"];
}
- (BOOL)isEqual:(VNObservation *)o { return o == self || ([o isKindOfClass:[VNObservation class]] && [o->_uuid isEqual:_uuid]); }
- (NSUInteger)hash { return _uuid.hash; }
- (NSString *)description { return [NSString stringWithFormat:@"<%@: %p> %@ confidence=%f", self.class, self, _uuid.UUIDString, _confidence]; }
@end

@implementation VNDetectedObjectObservation
+ (instancetype)observationWithBoundingBox:(CGRect)box { return [self observationWithRequestRevision:0 boundingBox:box]; }
+ (instancetype)observationWithRequestRevision:(NSUInteger)revision boundingBox:(CGRect)box {
  VNDetectedObjectObservation *o = [self new];
  o->_requestRevision = revision, o->_boundingBox = box;
  return o;
}
- (VNPixelBufferObservation *)globalSegmentationMask { return nil; }
- (instancetype)initWithCoder:(NSCoder *)d {
  self = [super initWithCoder:d];
  _boundingBox = CGRectFromString([d decodeObjectOfClass:[NSString class] forKey:@"box"]);
  return self;
}
- (void)encodeWithCoder:(NSCoder *)e {
  [super encodeWithCoder:e];
  [e encodeObject:NSStringFromCGRect(_boundingBox) forKey:@"box"];
}
- (NSString *)description { return [super.description stringByAppendingFormat:@" boundingBox=%@", NSStringFromCGRect(_boundingBox)]; }
@end

@implementation VNRectangleObservation
+ (instancetype)rectangleObservationWithRequestRevision:(NSUInteger)revision topLeft:(CGPoint)tl bottomLeft:(CGPoint)bl bottomRight:(CGPoint)br topRight:(CGPoint)tr {
  return [self rectangleObservationWithRequestRevision:revision topLeft:tl topRight:tr bottomRight:br bottomLeft:bl];
}
+ (instancetype)rectangleObservationWithRequestRevision:(NSUInteger)revision topLeft:(CGPoint)tl topRight:(CGPoint)tr bottomRight:(CGPoint)br bottomLeft:(CGPoint)bl {
  CGFloat x = MIN(MIN(tl.x, tr.x), MIN(bl.x, br.x)), y = MIN(MIN(tl.y, tr.y), MIN(bl.y, br.y));
  CGRect box = CGRectMake(x, y, MAX(MAX(tl.x, tr.x), MAX(bl.x, br.x)) - x, MAX(MAX(tl.y, tr.y), MAX(bl.y, br.y)) - y);
  VNRectangleObservation *o = [self observationWithRequestRevision:revision boundingBox:box];
  o->_topLeft = tl, o->_topRight = tr, o->_bottomRight = br, o->_bottomLeft = bl;
  return o;
}
#define EACH(X) X(topLeft) X(topRight) X(bottomRight) X(bottomLeft)
- (instancetype)initWithCoder:(NSCoder *)d {
  self = [super initWithCoder:d];
#define READ(n) _##n = CGPointFromString([d decodeObjectOfClass:[NSString class] forKey:@ #n]);
  EACH(READ)
  return self;
}
- (void)encodeWithCoder:(NSCoder *)e {
  [super encodeWithCoder:e];
#define KEEP(n) [e encodeObject:NSStringFromCGPoint(_##n) forKey:@ #n];
  EACH(KEEP)
}
@end

@implementation VNBarcodeObservation
- (NSString *)supplementalPayloadString { return nil; }
- (NSData *)supplementalPayloadData { return nil; }
- (VNBarcodeCompositeType)supplementalCompositeType { return VNBarcodeCompositeTypeNone; }
- (instancetype)initWithCoder:(NSCoder *)d {
  self = [super initWithCoder:d];
  _symbology = [d decodeObjectOfClass:[NSString class] forKey:@"symbology"], _payloadStringValue = [d decodeObjectOfClass:[NSString class] forKey:@"text"];
  _payloadData = [d decodeObjectOfClass:[NSData class] forKey:@"data"], _barcodeDescriptor = [d decodeObjectOfClass:[CIBarcodeDescriptor class] forKey:@"code"];
  _isGS1DataCarrier = [d decodeBoolForKey:@"gs1"], _isColorInverted = [d decodeBoolForKey:@"inverted"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)e {
  [super encodeWithCoder:e];
  [e encodeObject:_symbology forKey:@"symbology"], [e encodeObject:_payloadStringValue forKey:@"text"];
  [e encodeObject:_payloadData forKey:@"data"], [e encodeObject:_barcodeDescriptor forKey:@"code"];
  [e encodeBool:_isGS1DataCarrier forKey:@"gs1"], [e encodeBool:_isColorInverted forKey:@"inverted"];
}
- (NSString *)description { return [super.description stringByAppendingFormat:@" symbology=%@ payload=%@", _symbology, _payloadStringValue]; }
@end

@implementation VNFaceObservation
+ (instancetype)faceObservationWithRequestRevision:(NSUInteger)revision boundingBox:(CGRect)box roll:(NSNumber *)roll yaw:(NSNumber *)yaw {
  return [self faceObservationWithRequestRevision:revision boundingBox:box roll:roll yaw:yaw pitch:nil];
}
+ (instancetype)faceObservationWithRequestRevision:(NSUInteger)revision boundingBox:(CGRect)box roll:(NSNumber *)roll yaw:(NSNumber *)yaw pitch:(NSNumber *)pitch {
  VNFaceObservation *o = [self observationWithRequestRevision:revision boundingBox:box];
  o->_roll = roll, o->_yaw = yaw, o->_pitch = pitch;
  return o;
}
@end

#define EMPTY(name) @implementation name @end
EMPTY(VNPixelBufferObservation) EMPTY(VNSaliencyImageObservation) EMPTY(VNTextObservation) EMPTY(VNRecognizedObjectObservation) EMPTY(VNHumanObservation)
EMPTY(VNImageAlignmentObservation) EMPTY(VNImageTranslationAlignmentObservation) EMPTY(VNImageHomographicAlignmentObservation) EMPTY(VNImageAestheticsScoresObservation)
EMPTY(VNTrajectoryObservation) EMPTY(VNFaceLandmarkRegion) EMPTY(VNFaceLandmarks) EMPTY(VNFaceLandmarks2D)

#define NONE(what) do { NSError *e_ = apx_vision_missing(what); if (error) *error = e_; } while (0)
@implementation VNClassificationObservation
- (BOOL)hasMinimumPrecision:(float)precision forRecall:(float)recall { return NO; }
- (BOOL)hasMinimumRecall:(float)recall forPrecision:(float)precision { return NO; }
@end
@implementation VNFeaturePrintObservation
- (BOOL)computeDistance:(float *)distance toFeaturePrintObservation:(VNFeaturePrintObservation *)other error:(NSError **)error { NONE(@"VNFeaturePrintObservation"); return NO; }
@end
@implementation VNHorizonObservation
- (CGAffineTransform)transformForImageWidth:(size_t)w height:(size_t)h {  // around the middle of the picture
  CGAffineTransform t = CGAffineTransformMakeTranslation(w / 2.0, h / 2.0);
  return CGAffineTransformTranslate(CGAffineTransformRotate(t, _angle), -(w / 2.0), -(h / 2.0));
}
@end
@implementation VNInstanceMaskObservation
- (CVPixelBufferRef)generateMaskForInstances:(NSIndexSet *)i error:(NSError **)error { NONE(@"VNInstanceMaskObservation"); return NULL; }
- (CVPixelBufferRef)generateMaskedImageOfInstances:(NSIndexSet *)i fromRequestHandler:(VNImageRequestHandler *)h croppedToInstancesExtent:(BOOL)c error:(NSError **)error {
  NONE(@"VNInstanceMaskObservation");
  return NULL;
}
- (CVPixelBufferRef)generateScaledMaskForImageForInstances:(NSIndexSet *)i fromRequestHandler:(VNImageRequestHandler *)h error:(NSError **)error {
  NONE(@"VNInstanceMaskObservation");
  return NULL;
}
@end
@implementation VNRecognizedPointsObservation
- (VNRecognizedPoint *)recognizedPointForKey:(NSString *)key error:(NSError **)error { NONE(NSStringFromClass(self.class)); return nil; }
- (NSDictionary *)recognizedPointsForGroupKey:(NSString *)key error:(NSError **)error { NONE(NSStringFromClass(self.class)); return nil; }
@end
#define POSE(name) \
  @implementation name \
  -(VNRecognizedPoint *)recognizedPointForJointName : (NSString *)n error : (NSError **)error { return [self recognizedPointForKey:n error:error]; } \
  -(NSDictionary *)recognizedPointsForJointsGroupName : (NSString *)n error : (NSError **)error { return [self recognizedPointsForGroupKey:n error:error]; } \
  @end
POSE(VNAnimalBodyPoseObservation)
POSE(VNHumanBodyPoseObservation)
POSE(VNHumanHandPoseObservation)
@implementation VNRecognizedPoints3DObservation
- (VNRecognizedPoint3D *)recognizedPointForKey:(NSString *)key error:(NSError **)error { NONE(NSStringFromClass(self.class)); return nil; }
- (NSDictionary *)recognizedPointsForGroupKey:(NSString *)key error:(NSError **)error { NONE(NSStringFromClass(self.class)); return nil; }
@end
@implementation VNHumanBodyPose3DObservation
- (VNHumanBodyRecognizedPoint3D *)recognizedPointForJointName:(NSString *)n error:(NSError **)error { NONE(@"VNHumanBodyPose3DObservation"); return nil; }
- (NSDictionary *)recognizedPointsForJointsGroupName:(NSString *)n error:(NSError **)error { NONE(@"VNHumanBodyPose3DObservation"); return nil; }
- (VNPoint *)pointInImageForJointName:(NSString *)n error:(NSError **)error { NONE(@"VNHumanBodyPose3DObservation"); return nil; }
- (NSString *)parentJointNameForJointName:(NSString *)n { return nil; }
@end
@implementation VNCoreMLFeatureValueObservation @end
@implementation VNRecognizedText
+ (BOOL)supportsSecureCoding { return YES; }
- (id)copyWithZone:(NSZone *)zone { return self; }
- (instancetype)initWithCoder:(NSCoder *)d {
  self = [super init];
  _string = [d decodeObjectOfClass:[NSString class] forKey:@"string"] ?: @"", _confidence = [d decodeFloatForKey:@"confidence"];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)e { [e encodeObject:_string forKey:@"string"], [e encodeFloat:_confidence forKey:@"confidence"]; }
- (VNRectangleObservation *)boundingBoxForRange:(NSRange)range error:(NSError **)error { NONE(@"VNRecognizedText"); return nil; }
@end
@implementation VNRecognizedTextObservation
- (NSArray<VNRecognizedText *> *)topCandidates:(NSUInteger)most { return @[]; }
@end
@implementation VNContour
- (VNContour *)childContourAtIndex:(NSUInteger)i error:(NSError **)error { NONE(@"VNContour"); return nil; }
- (VNContour *)polygonApproximationWithEpsilon:(float)epsilon error:(NSError **)error { NONE(@"VNContour"); return nil; }
@end
@implementation VNContoursObservation
- (VNContour *)contourAtIndex:(NSInteger)i error:(NSError **)error { NONE(@"VNContoursObservation"); return nil; }
- (VNContour *)contourAtIndexPath:(NSIndexPath *)path error:(NSError **)error { NONE(@"VNContoursObservation"); return nil; }
@end
@implementation VNFaceLandmarkRegion2D
- (const CGPoint *)normalizedPoints { return NULL; }
- (const CGPoint *)pointsInImageOfSize:(CGSize)size { return NULL; }
@end
