#import <GameplayKit/GameplayKit.h>
#include "apx.h"
@interface GKObstacle ()
// The way out of it for a round thing at p: how far its edge is, less than nothing inside; `away` points out of it.
- (double)_apxGapFrom:(vector_float2)p away:(vector_float2 *)away;
- (double)_apxGapFrom:(vector_float3)p flat:(BOOL)flat away:(vector_float3 *)away;  // the same in space: what is flat reaches up and down for ever
@end
@interface GKGraph () {
 @package
  NSMutableOrderedSet<GKGraphNode *> *_all;
}
- (void)_apxConnect:(GKGraphNode *)a to:(GKGraphNode *)b both:(BOOL)both;
@end
// Whether one can go straight from a to b, `buffer` away from the obstacle (GKGraph.m). Along its edge is allowed.
BOOL ApxPasses(vector_float2 a, vector_float2 b, GKPolygonObstacle *o, double buffer);
@interface GKRandomSource ()
- (uint32_t)_apxNext;  // 32 bits; a subclass says how
@end
