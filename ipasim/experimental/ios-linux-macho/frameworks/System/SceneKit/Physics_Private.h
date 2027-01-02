// What the files of the physics share: the solids of a body, and the rows that a step solves.
#import "SceneKit_Private.h"
#include "Bodies.h"

@interface ApxSCNSolids : NSObject {  // in the coordinates of the node, with the scale in them
 @public
  ApxSolid *_all;
  int _count;
  NSMutableArray *_keep;
  D3 _low, _high;
}
+ (ApxSCNSolids *)of:(SCNGeometry *)geometry scale:(V3)scale type:(NSString *)type;
- (void)add:(ApxSCNSolids *)other at:(M4)place;
- (void)add:(ApxSolid)solid;
- (ApxSCNSolids *)_apxWithin:(double)margin;  // the same, with others kept that far from it
@end
@interface SCNPhysicsShape ()
- (ApxSCNSolids *)_apxSolids;
- (void)_apxAt:(SCNNode *)node;  // the node of its body: one that the shape was made of is not held by it any more
@end

typedef struct { D3 v, w, pv, pw, push; D33 turn; } ApxMass;  // push: how much an impulse along each axis of the scene moves it; pv, pw: only to part what overlaps
typedef struct {
  int a, b, on;            // the bodies (0: the scene), and for friction the row that limits it, or -1
  BOOL one, two;           // if the impulse moves a and b
  D3 n, ra, rb;            // along what, and what it turns
  double mass, target, part, low, high, much, sum, apart;
  double *back;            // where the sum is kept for the next step
} ApxRow;
@class ApxSCNStep;
@interface SCNPhysicsBody () {
 @public
  __weak SCNNode *_apxNode;
  ApxSCNSolids *_apxSolid;
  D3 _at, _v, _w, _push, _twist, _still;  // the center of mass, velocities, forces for a step, 1 / inertia in its own axes
  D33 _turn;
  M4 _set;                 // the transform of the node that the body was placed by
  __weak SCNNode *_above;
  V3 _scale;
  double _quiet;           // for how long it has hardly moved
  BOOL _placed, _made, _resting, _reset, _weighed;
  BOOL _altered;           // since the last step: nothing that is known of its contacts counts
  BOOL _ahead;             // a kinematic body that a question put where its node is, before a step brings it there from `_wasAt`
  D3 _wasAt;
  D33 _wasTurn;
  unsigned _serial;
  int _index;              // in the step that is computed
  D3 _low, _high;          // in the scene
  M4 _goal;                // of a kinematic body
}
- (void)_apxPlace;                          // where its node is
- (BOOL)_apxSolidsMade;
- (void)_apxWeigh;
- (void)_apxBounds;
- (ApxPose)_apxPose;                        // of the node, without its scale
- (void)_apxWake;
- (void)_apxPush:(D3)impulse at:(D3)place;  // in the scene, at once
@end
@interface ApxSCNStep : NSObject {
 @public
  ApxMass *_mass;
  ApxRow *_rows;
  int _count, _room;
  double _h;
  __unsafe_unretained SCNPhysicsWorld *_world;
}
- (ApxRow *)row;
@end
// Along `n` through two arms, or around `n` with none. Returns the row to set its target and limits; without limits it holds.
ApxRow *ApxSCNHold(ApxSCNStep *s, SCNPhysicsBody *a, SCNPhysicsBody *b, D3 n, D3 armA, D3 armB, BOOL turns, double error);
@interface SCNPhysicsBehavior ()
- (void)_apxRows:(ApxSCNStep *)step;
- (void)_apxDone;                           // after a frame
- (BOOL)_apxWorks;                          // moves its bodies by itself
- (BOOL)_apxKeeps:(SCNPhysicsBody *)a with:(SCNPhysicsBody *)b;  // the two do not collide
- (NSArray<SCNPhysicsBody *> *)_apxBodies;
@end
@interface SCNPhysicsWorld ()
- (SCNPhysicsBody *)_apxRay:(D3)from way:(D3)way but:(SCNPhysicsBody *)not hit:(double *)t normal:(D3 *)normal;
@end
static inline D3 d3(SCNVector3 v) { return (D3){v.x, v.y, v.z}; }
static inline SCNVector3 v3(D3 v) { return SCNVector3Make(v.x, v.y, v.z); }
static inline D3 d3f(V3 v) { return (D3){v.x, v.y, v.z}; }
static inline D33 d33(M3 m) { return (D33){{d3f(m.columns[0]), d3f(m.columns[1]), d3f(m.columns[2])}}; }
static inline D3 d3_unit(D3 v, D3 o) { double l = simd_length(v); return l > 1e-12 ? v / l : o; }
static inline D3 d3_across(D3 v) { return d3_unit(simd_cross(v, fabs(v.x) < 0.7 ? (D3){1, 0, 0} : (D3){0, 1, 0}), (D3){1, 0, 0}); }
D33 ApxSCNTurned(D33 m, D3 by);  // by a vector: its axis, and its length as the angle
D33 ApxSCNTurnOf(M4 m);          // the turn alone, without the scale
