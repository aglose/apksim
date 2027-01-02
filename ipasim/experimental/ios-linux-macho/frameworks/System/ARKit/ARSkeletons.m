// Skeletons: which joints there are and how they hang together. Nobody is tracked here, so the only one with places is the neutral one.
#import "ARKit_Private.h"

#define JOINTS_MAX 100
@interface ARSkeletonDefinition () {
@public
  NSMutableArray<NSString *> *_names;
  NSMutableArray<NSNumber *> *_parents;
  NSDictionary<ARSkeletonJointName, NSString *> *_known;  // what ARKit's own names stand for
  simd_float3 _at[JOINTS_MAX];                            // from the parent, in the neutral pose
}
@end
@interface ARSkeleton ()
- (instancetype)initApx:(ARSkeletonDefinition *)definition;
@end
@implementation ARSkeletonDefinition
- (instancetype)initApx {
  if ((self = [super init])) _names = [NSMutableArray array], _parents = [NSMutableArray array];
  return self;
}
- (void)_apxAdd:(NSString *)name to:(NSString *)parent x:(float)x y:(float)y z:(float)z {
  _at[_names.count] = (simd_float3){x, y, z};
  [_parents addObject:parent ? @([_names indexOfObject:parent]) : @-1], [_names addObject:name];
}
// The names and what hangs from what: https://developer.apple.com/documentation/arkit/validating-a-model-for-motion-capture. There y is up, z ahead and x to the
// person's left, who is 1.66 m tall and stands like a T.
// UNDOCUMENTED: the joints' order, which is that of the page, and their places, which are ours; none is turned.
+ (ARSkeletonDefinition *)defaultBody3DSkeletonDefinition {
  static ARSkeletonDefinition *d;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    ARSkeletonDefinition *n = [[self alloc] initApx];
    [n _apxAdd:@"root" to:nil x:0 y:0 z:0], [n _apxAdd:@"hips_joint" to:@"root" x:0 y:0 z:0];
    for (int i = 1; i <= 7; i++) [n _apxAdd:[NSString stringWithFormat:@"spine_%d_joint", i] to:i == 1 ? @"hips_joint" : n->_names.lastObject x:0 y:i == 1 ? 0 : .07f z:0];
    for (int i = 1; i <= 4; i++) [n _apxAdd:[NSString stringWithFormat:@"neck_%d_joint", i] to:n->_names.lastObject x:0 y:i == 1 ? .08f : .02f z:0];
    [n _apxAdd:@"head_joint" to:@"neck_4_joint" x:0 y:.03f z:0], [n _apxAdd:@"jaw_joint" to:@"head_joint" x:0 y:.02f z:.02f];
    [n _apxAdd:@"chin_joint" to:@"jaw_joint" x:0 y:-.04f z:.08f], [n _apxAdd:@"nose_joint" to:@"head_joint" x:0 y:.05f z:.1f];
    for (NSString *side in @[ @"right", @"left" ]) {
      float x = [side isEqual:@"left"] ? 1 : -1;
      NSString * (^of)(NSString *) = ^(NSString *s) { return [NSString stringWithFormat:@"%@_%@_joint", side, s]; };
      [n _apxAdd:of(@"eye") to:@"head_joint" x:.03f * x y:.08f z:.08f];
      [n _apxAdd:of(@"eyeUpperLid") to:of(@"eye") x:0 y:0 z:0], [n _apxAdd:of(@"eyeLowerLid") to:of(@"eye") x:0 y:0 z:0], [n _apxAdd:of(@"eyeball") to:of(@"eye") x:0 y:0 z:0];
      [n _apxAdd:of(@"shoulder_1") to:@"spine_7_joint" x:.04f * x y:.04f z:0], [n _apxAdd:of(@"arm") to:of(@"shoulder_1") x:.13f * x y:0 z:0];
      [n _apxAdd:of(@"forearm") to:of(@"arm") x:.27f * x y:0 z:0];
      [n _apxAdd:of(@"upLeg") to:@"hips_joint" x:.09f * x y:-.04f z:0], [n _apxAdd:of(@"leg") to:of(@"upLeg") x:0 y:-.42f z:0], [n _apxAdd:of(@"foot") to:of(@"leg") x:0 y:-.38f z:0];
      [n _apxAdd:of(@"toes") to:of(@"foot") x:0 y:-.06f z:.13f], [n _apxAdd:of(@"toesEnd") to:of(@"toes") x:0 y:0 z:.06f];
      [n _apxAdd:of(@"hand") to:of(@"forearm") x:.25f * x y:0 z:0];
      float across = -.03f;
      for (NSString *finger in @[ @"Pinky", @"Ring", @"Mid", @"Index" ]) {
        float far[] = {.03f, .06f, .035f, .025f, .02f};
        NSString *from = of(@"hand");
        int i = 0;
        for (NSString *part in @[ @"Start", @"_1", @"_2", @"_3", @"End" ]) {
          NSString *name = of([NSString stringWithFormat:@"hand%@%@", finger, part]);
          [n _apxAdd:name to:from x:far[i] * x y:0 z:i ? 0 : across], from = name, i++;
        }
        across += .02f;
      }
      [n _apxAdd:of(@"handThumbStart") to:of(@"hand") x:.02f * x y:0 z:.03f], [n _apxAdd:of(@"handThumb_1") to:of(@"handThumbStart") x:.03f * x y:0 z:.02f];
      [n _apxAdd:of(@"handThumb_2") to:of(@"handThumb_1") x:.03f * x y:0 z:0], [n _apxAdd:of(@"handThumbEnd") to:of(@"handThumb_2") x:.025f * x y:0 z:0];
    }
    n->_known = @{ARSkeletonJointNameRoot : @"root", ARSkeletonJointNameHead : @"head_joint", ARSkeletonJointNameLeftFoot : @"left_foot_joint", ARSkeletonJointNameRightFoot : @"right_foot_joint",
      ARSkeletonJointNameLeftHand : @"left_hand_joint", ARSkeletonJointNameRightHand : @"right_hand_joint", ARSkeletonJointNameLeftShoulder : @"left_shoulder_1_joint", ARSkeletonJointNameRightShoulder : @"right_shoulder_1_joint"};
    d = n;
  });
  return d;
}
// UNDOCUMENTED: more than the joints that have a constant, and what hangs from what.
+ (ARSkeletonDefinition *)defaultBody2DSkeletonDefinition {
  static ARSkeletonDefinition *d;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    ARSkeletonDefinition *n = [[self alloc] initApx];
    NSString *root = ARSkeletonJointNameRoot, *left = ARSkeletonJointNameLeftShoulder, *right = ARSkeletonJointNameRightShoulder;
    [n _apxAdd:root to:nil x:0 y:0 z:0];
    for (NSString *one in @[ ARSkeletonJointNameHead, left, right, ARSkeletonJointNameLeftFoot, ARSkeletonJointNameRightFoot ]) [n _apxAdd:one to:root x:0 y:0 z:0];
    [n _apxAdd:ARSkeletonJointNameLeftHand to:left x:0 y:0 z:0], [n _apxAdd:ARSkeletonJointNameRightHand to:right x:0 y:0 z:0];
    d = n;
  });
  return d;
}
- (NSArray<NSString *> *)jointNames { return [_names copy]; }
- (NSArray<NSNumber *> *)parentIndices { return [_parents copy]; }
- (NSUInteger)jointCount { return _names.count; }
- (NSUInteger)indexForJointName:(ARSkeletonJointName)name { return name ? [_names indexOfObject:_known[name] ?: name] : NSNotFound; }
- (ARSkeleton3D *)neutralBodySkeleton3D {
  if (!_known) return nil;  // a flat one has no such pose
  static ARSkeleton3D *s;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ s = [[ARSkeleton3D alloc] initApx:self]; });
  return s;
}
@end

@implementation ARSkeleton
- (instancetype)initApx:(ARSkeletonDefinition *)definition {
  if ((self = [super init])) _definition = definition;
  return self;
}
- (NSUInteger)jointCount { return _definition.jointCount; }
- (BOOL)isJointTracked:(NSInteger)i { return NO; }
@end
@implementation ARSkeleton2D
- (const simd_float2 *)jointLandmarks { return NULL; }
- (simd_float2)landmarkForJointNamed:(ARSkeletonJointName)name { return (simd_float2){NAN, NAN}; }
@end
@implementation ARSkeleton3D {
  simd_float4x4 _local[JOINTS_MAX], _model[JOINTS_MAX];
}
- (instancetype)initApx:(ARSkeletonDefinition *)d {
  if (!(self = [super initApx:d])) return nil;
  for (NSUInteger i = 0; i < d->_names.count; i++) {
    NSInteger parent = d->_parents[i].integerValue;  // always before its children
    _local[i] = matrix_identity_float4x4, _local[i].columns[3].xyz = d->_at[i];
    _model[i] = parent < 0 ? _local[i] : simd_mul(_model[parent], _local[i]);
  }
  return self;
}
- (const simd_float4x4 *)jointLocalTransforms { return _local; }
- (const simd_float4x4 *)jointModelTransforms { return _model; }
static simd_float4x4 one(ARSkeleton3D *s, const simd_float4x4 *all, NSString *name) {
  NSUInteger i = [s.definition indexForJointName:name];
  simd_float4 none = {NAN, NAN, NAN, NAN};
  return i == NSNotFound ? (simd_float4x4){{none, none, none, none}} : all[i];
}
- (simd_float4x4)localTransformForJointName:(ARSkeletonJointName)name { return one(self, _local, name); }
- (simd_float4x4)modelTransformForJointName:(ARSkeletonJointName)name { return one(self, _model, name); }
@end
// UNDOCUMENTED: which points of a body match; of those of the head it is the nose.
ARSkeletonJointName ARSkeletonJointNameForRecognizedPointKey(VNRecognizedPointKey key) {
  return @{VNBodyLandmarkKeyRoot : ARSkeletonJointNameRoot, VNBodyLandmarkKeyNose : ARSkeletonJointNameHead, VNBodyLandmarkKeyLeftAnkle : ARSkeletonJointNameLeftFoot, VNBodyLandmarkKeyRightAnkle : ARSkeletonJointNameRightFoot,
    VNBodyLandmarkKeyLeftWrist : ARSkeletonJointNameLeftHand, VNBodyLandmarkKeyRightWrist : ARSkeletonJointNameRightHand, VNBodyLandmarkKeyLeftShoulder : ARSkeletonJointNameLeftShoulder,
    VNBodyLandmarkKeyRightShoulder : ARSkeletonJointNameRightShoulder}[key ?: @""];
}
