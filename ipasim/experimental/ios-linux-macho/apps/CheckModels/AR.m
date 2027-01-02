// ARKit on a device without support: what an app can ask, make and keep without a session, and how a session says no.
#import <ARKit/ARKit.h>
#import "Check.h"

@interface ARCamera ()
- (instancetype)initApxTransform:(simd_float4x4)t intrinsics:(simd_float3x3)k resolution:(CGSize)size;  // no session makes a camera here
@end
@interface Session : NSObject <ARSessionDelegate>
@property NSError *error;
@end
@implementation Session
- (void)session:(ARSession *)s didFailWithError:(NSError *)e { self.error = e; }
@end

void checkAR(void) {
  CHECK(!ARWorldTrackingConfiguration.isSupported && !ARFaceTrackingConfiguration.isSupported && !ARImageTrackingConfiguration.isSupported && !ARBodyTrackingConfiguration.isSupported);
  ARWorldTrackingConfiguration *c = [ARWorldTrackingConfiguration new];
  c.planeDetection = ARPlaneDetectionHorizontal;
  c.worldAlignment = ARWorldAlignmentGravityAndHeading;
  ARWorldTrackingConfiguration *same = [c copy];
  CHECK(same != c && same.planeDetection == ARPlaneDetectionHorizontal && same.worldAlignment == ARWorldAlignmentGravityAndHeading && c.lightEstimationEnabled);
  ARSession *s = [ARSession new];
  Session *d = [Session new];
  s.delegate = d;
  [s runWithConfiguration:c options:ARSessionRunOptionResetTracking];
  CHECK(!d.error && !s.currentFrame);
  CHECK(waits(^{ return (BOOL)(d.error != nil); }));
  SAME(d.error.domain, ARErrorDomain);
  CHECK(d.error.code == ARErrorCodeUnsupportedConfiguration && s.configuration);
  __block NSError *none;
  [s getCurrentWorldMapWithCompletionHandler:^(ARWorldMap *m, NSError *e) { none = m ? nil : e; }];
  CHECK(waits(^{ return (BOOL)(none != nil); }));

  simd_float4x4 at = matrix_identity_float4x4;
  at.columns[3] = (simd_float4){1, 2, 3, 1};
  ARAnchor *a = [[ARAnchor alloc] initWithName:@"here" transform:at];
  CHECK(a.identifier && a.transform.columns[3].y == 2);
  ARAnchor *none_ = nil;
  CHECK(![[ARAnchor alloc] initWithAnchor:none_]);
  NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:a requiringSecureCoding:YES error:NULL];
  ARAnchor *back = [NSKeyedUnarchiver unarchivedObjectOfClass:ARAnchor.class fromData:kept error:NULL];
  CHECK([back.identifier isEqual:a.identifier] && [back.name isEqual:@"here"] && back.transform.columns[3].z == 3);

  UIImage *flat = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(300, 200)] imageWithActions:^(UIGraphicsImageRendererContext *g) { UIRectFill(CGRectMake(0, 0, 300, 200)); }];
  ARReferenceImage *i = [[ARReferenceImage alloc] initWithCGImage:flat.CGImage orientation:kCGImagePropertyOrientationUp physicalWidth:.3];
  NEAR(i.physicalSize.height, .2, 1e-6);
  __block NSError *plain;
  [i validateWithCompletionHandler:^(NSError *e) { plain = e; }];
  CHECK(waits(^{ return (BOOL)(plain.code == ARErrorCodeInvalidReferenceImage); }));

  ARRaycastQuery *q = [[ARRaycastQuery alloc] initWithOrigin:(simd_float3){0, 1, 0} direction:(simd_float3){0, -1, 0} allowingTarget:ARRaycastTargetEstimatedPlane alignment:ARRaycastTargetAlignmentHorizontal];
  CHECK(q.direction.y == -1 && q.targetAlignment == ARRaycastTargetAlignmentHorizontal && [s raycast:q].count == 0);

  // A camera at (0, 0, 2) that looks down -z: what is before it is in the middle of the view, what is right of it right, and back again.
  simd_float3x3 k = {{{1000, 0, 0}, {0, 1000, 0}, {959.5, 539.5, 1}}};
  simd_float4x4 eye = matrix_identity_float4x4;
  eye.columns[3].z = 2;
  ARCamera *camera = [[ARCamera alloc] initApxTransform:eye intrinsics:k resolution:CGSizeMake(1920, 1080)];
  CGSize view = {1920, 1080};
  CGPoint p = [camera projectPoint:(simd_float3){0, 0, 0} orientation:UIInterfaceOrientationLandscapeRight viewportSize:view];
  NEAR(p.x, 960, .1), NEAR(p.y, 540, .1);
  p = [camera projectPoint:(simd_float3){.2, .1, 0} orientation:UIInterfaceOrientationLandscapeRight viewportSize:view];
  NEAR(p.x, 1060, .1), NEAR(p.y, 490, .1);  // 1000 · 0.2 / 2 to the right, 50 up
  p = [camera projectPoint:(simd_float3){.2, 0, 0} orientation:UIInterfaceOrientationPortrait viewportSize:CGSizeMake(1080, 1920)];
  NEAR(p.x, 540, .1), NEAR(p.y, 1060, .1);  // held upright, the sensor's right is down
  simd_float4x4 wall = matrix_identity_float4x4;  // a plane is spanned by its x and z
  wall.columns[1] = (simd_float4){0, 0, 1, 0}, wall.columns[2] = (simd_float4){0, -1, 0, 0};
  simd_float3 there = [camera unprojectPoint:CGPointMake(1060, 490) ontoPlaneWithTransform:wall orientation:UIInterfaceOrientationLandscapeRight viewportSize:view];
  NEAR(there.x, .2, 1e-3), NEAR(there.y, .1, 1e-3), NEAR(there.z, 0, 1e-3);
  NEAR(camera.eulerAngles.x, 0, 1e-6);

  // The skeleton of a body: parents before children, everything from the root, feet and head 1.66 m apart with what is over the last joint.
  ARSkeletonDefinition *body = ARSkeletonDefinition.defaultBody3DSkeletonDefinition, *flatBody = ARSkeletonDefinition.defaultBody2DSkeletonDefinition;
  ARSkeleton3D *neutral = body.neutralBodySkeleton3D;
  CHECK(body.jointCount == 91 && [NSSet setWithArray:body.jointNames].count == 91 && neutral.jointCount == 91 && neutral.definition == body && !flatBody.neutralBodySkeleton3D);
  for (NSUInteger j = 0; j < body.jointCount; j++) CHECK(body.parentIndices[j].integerValue < (NSInteger)j && (j == 0) == (body.parentIndices[j].integerValue == -1));
  NSString *(^parentOf)(NSString *) = ^(NSString *name) { return body.jointNames[body.parentIndices[[body indexForJointName:name]].unsignedIntegerValue]; };
  SAME(parentOf(@"right_handThumb_1_joint"), @"right_handThumbStart_joint"), SAME(parentOf(@"left_shoulder_1_joint"), @"spine_7_joint"), SAME(parentOf(@"left_handMidStart_joint"), @"left_hand_joint");
  CHECK([body indexForJointName:ARSkeletonJointNameLeftHand] == [body indexForJointName:@"left_hand_joint"] && [body indexForJointName:@"tail"] == NSNotFound && isnan([neutral modelTransformForJointName:@"tail"].columns[3].x));
  simd_float4 hand = [neutral modelTransformForJointName:ARSkeletonJointNameLeftHand].columns[3], shoulder = [neutral modelTransformForJointName:ARSkeletonJointNameLeftShoulder].columns[3];
  CHECK(hand.x > .6 && hand.y == shoulder.y && [neutral modelTransformForJointName:ARSkeletonJointNameRightHand].columns[3].x == -hand.x);  // a T, and its left is +x
  double feet = [neutral modelTransformForJointName:ARSkeletonJointNameLeftFoot].columns[3].y, head = [neutral modelTransformForJointName:ARSkeletonJointNameHead].columns[3].y;
  CHECK(feet < -.7 && feet > -1 && head > .5 && head < .8 && [neutral modelTransformForJointName:ARSkeletonJointNameRightFoot].columns[3].y == feet);
  NEAR(neutral.jointLocalTransforms[[body indexForJointName:ARSkeletonJointNameLeftHand]].columns[3].x, .25, 1e-6);
  CHECK([flatBody indexForJointName:ARSkeletonJointNameRightFoot] < flatBody.jointCount && ![neutral isJointTracked:0]);
  SAME(ARSkeletonJointNameForRecognizedPointKey(VNBodyLandmarkKeyLeftWrist), ARSkeletonJointNameLeftHand);
  CHECK(!ARSkeletonJointNameForRecognizedPointKey(VNBodyLandmarkKeyNeck));

  ARCoachingOverlayView *coach = [[ARCoachingOverlayView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)];
  CHECK(!coach.isActive);
  [coach setActive:YES animated:NO];
  CHECK(coach.isActive);
  coach = [ARCoachingOverlayView new];  // no size yet
  [coach setActive:YES animated:NO];
  coach.frame = CGRectMake(0, 0, 200, 200);
  [coach layoutIfNeeded];
  NEED(coach.subviews.count);
  CGRect f = coach.subviews[0].frame;
  CHECK(f.size.width > 0 && f.size.height > 0 && CGRectContainsRect(coach.bounds, f));
}
