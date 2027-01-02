// Where things are: trees that cut the plane or space into halves, and one that keeps near things together.
#import "GameplayKit_Private.h"

typedef struct { double low[3], high[3]; } Box;
static BOOL meet(const Box *a, const Box *b) {
  for (int i = 0; i < 3; i++) if (a->low[i] > b->high[i] || b->low[i] > a->high[i]) return NO;
  return YES;
}
static BOOL holds(const Box *a, const Box *b) {
  for (int i = 0; i < 3; i++) if (b->low[i] < a->low[i] || b->high[i] > a->high[i]) return NO;
  return YES;
}
@interface ApxPlaced : NSObject {
 @package
  id _what;
  Box _box;
}
@end
@implementation ApxPlaced
@end

// A thing is kept in the smallest cell that holds all of it. A cell is cut when it gets a second thing.
@interface ApxCell : NSObject {
 @package
  Box _box;
  int _axes;  // two or three that are cut
  double _least;
  NSMutableArray<ApxPlaced *> *_here;
  NSMutableArray<ApxCell *> *_parts;
  id _face;  // the node that the app sees
}
@end
@implementation ApxCell
static ApxCell *cell(Box box, int axes, double least) {
  ApxCell *c = [ApxCell new];
  c->_box = box, c->_axes = axes, c->_least = MAX(least, 1e-6), c->_here = [NSMutableArray new];
  return c;
}
- (ApxCell *)part:(const Box *)b {  // the part that holds all of it
  for (ApxCell *p in _parts) if (holds(&p->_box, b)) return p;
  return nil;
}
- (ApxCell *)add:(ApxPlaced *)t depth:(int)depth {
  if (!_parts && _here.count && depth < 32) {
    double size = INFINITY;
    for (int i = 0; i < _axes; i++) size = MIN(size, (_box.high[i] - _box.low[i]) / 2);
    if (size >= _least) {
      _parts = [NSMutableArray new];
      for (int k = 0; k < 1 << _axes; k++) {
        Box b = _box;
        for (int i = 0; i < _axes; i++) (k >> i & 1 ? b.low : b.high)[i] = (_box.low[i] + _box.high[i]) / 2;
        [_parts addObject:cell(b, _axes, _least)];
      }
      for (ApxPlaced *old in [_here copy]) {
        ApxCell *p = [self part:&old->_box];
        if (p) [_here removeObjectIdenticalTo:old], [p add:old depth:depth + 1];
      }
    }
  }
  ApxCell *p = [self part:&t->_box];
  if (p) return [p add:t depth:depth + 1];
  [_here addObject:t];
  return self;
}
- (BOOL)drop:(id)what {
  for (ApxPlaced *t in _here) if (t->_what == what || [t->_what isEqual:what]) return [_here removeObjectIdenticalTo:t], YES;
  for (ApxCell *p in _parts) if ([p drop:what]) return YES;
  return NO;
}
- (void)find:(const Box *)b into:(NSMutableArray *)all {
  for (ApxPlaced *t in _here) if (meet(&t->_box, b)) [all addObject:t->_what];
  for (ApxCell *p in _parts) if (meet(&p->_box, b)) [p find:b into:all];
}
@end
static Box flat(vector_float2 a, vector_float2 b) { return (Box){{MIN(a.x, b.x), MIN(a.y, b.y), 0}, {MAX(a.x, b.x), MAX(a.y, b.y), 0}}; }
static Box deep(vector_float3 a, vector_float3 b) { return (Box){{MIN(a.x, b.x), MIN(a.y, b.y), MIN(a.z, b.z)}, {MAX(a.x, b.x), MAX(a.y, b.y), MAX(a.z, b.z)}}; }
static ApxCell *place(ApxCell *root, id what, Box b) {
  ApxPlaced *t = [ApxPlaced new];
  t->_what = what, t->_box = b;
  return [root add:t depth:0];
}
static NSArray *found(ApxCell *root, Box b) {
  NSMutableArray *all = [NSMutableArray new];
  [root find:&b into:all];
  return all;
}

@interface GKQuadtreeNode () {
 @package
  __weak ApxCell *_cell;
}
@end
@implementation GKQuadtreeNode
- (GKQuad)quad {
  ApxCell *c = _cell;
  return c ? (GKQuad){{c->_box.low[0], c->_box.low[1]}, {c->_box.high[0], c->_box.high[1]}} : (GKQuad){0};
}
@end
@interface GKOctreeNode () {
 @package
  __weak ApxCell *_cell;
}
@end
@implementation GKOctreeNode
- (GKBox)box {
  ApxCell *c = _cell;
  return c ? (GKBox){{c->_box.low[0], c->_box.low[1], c->_box.low[2]}, {c->_box.high[0], c->_box.high[1], c->_box.high[2]}} : (GKBox){0};
}
@end

@implementation GKQuadtree {
  ApxCell *_root;
}
- (instancetype)initWithBoundingQuad:(GKQuad)q minimumCellSize:(float)least {
  if ((self = [super init])) _root = cell(flat(q.quadMin, q.quadMax), 2, least);
  return self;
}
+ (instancetype)quadtreeWithBoundingQuad:(GKQuad)q minimumCellSize:(float)least { return [[self alloc] initWithBoundingQuad:q minimumCellSize:least]; }
static id face(ApxCell *c, Class kind) {
  if (!c->_face) {
    c->_face = [kind new];
    if (kind == GKQuadtreeNode.class) ((GKQuadtreeNode *)c->_face)->_cell = c;
    else ((GKOctreeNode *)c->_face)->_cell = c;
  }
  return c->_face;
}
- (GKQuadtreeNode *)addElement:(id)e withPoint:(vector_float2)p { return face(place(_root, e, flat(p, p)), GKQuadtreeNode.class); }
- (GKQuadtreeNode *)addElement:(id)e withQuad:(GKQuad)q { return face(place(_root, e, flat(q.quadMin, q.quadMax)), GKQuadtreeNode.class); }
- (BOOL)removeElement:(id)e { return [_root drop:e]; }
- (BOOL)removeElement:(id)e withNode:(GKQuadtreeNode *)n { return n && [n->_cell drop:e]; }
- (NSArray *)elementsAtPoint:(vector_float2)p { return found(_root, flat(p, p)); }
- (NSArray *)elementsInQuad:(GKQuad)q { return found(_root, flat(q.quadMin, q.quadMax)); }
@end
@implementation GKOctree {
  ApxCell *_root;
}
- (instancetype)initWithBoundingBox:(GKBox)b minimumCellSize:(float)least {
  if ((self = [super init])) _root = cell(deep(b.boxMin, b.boxMax), 3, least);
  return self;
}
+ (instancetype)octreeWithBoundingBox:(GKBox)b minimumCellSize:(float)least { return [[self alloc] initWithBoundingBox:b minimumCellSize:least]; }
- (GKOctreeNode *)addElement:(id)e withPoint:(vector_float3)p { return face(place(_root, e, deep(p, p)), GKOctreeNode.class); }
- (GKOctreeNode *)addElement:(id)e withBox:(GKBox)b { return face(place(_root, e, deep(b.boxMin, b.boxMax)), GKOctreeNode.class); }
- (BOOL)removeElement:(id)e { return [_root drop:e]; }
- (BOOL)removeElement:(id)e withNode:(GKOctreeNode *)n { return n && [n->_cell drop:e]; }
- (NSArray *)elementsAtPoint:(vector_float3)p { return found(_root, deep(p, p)); }
- (NSArray *)elementsInBox:(GKBox)b { return found(_root, deep(b.boxMin, b.boxMax)); }
@end

// ---- The R-tree. A branch that is too full is halved along its longer side, whatever strategy is asked for: the answers are the same. ----
@interface ApxBranch : NSObject {
 @package
  Box _box;
  id _what;  // of a leaf
  NSMutableArray<ApxBranch *> *_below;
}
@end
@implementation ApxBranch
static double sizeWith(const Box *a, const Box *b) {  // half the way around both
  double all = 0;
  for (int i = 0; i < 2; i++) all += MAX(a->high[i], b->high[i]) - MIN(a->low[i], b->low[i]);
  return all;
}
- (void)fit {
  BOOL first = YES;
  for (ApxBranch *b in _below) {
    if (first) _box = b->_box, first = NO;
    for (int i = 0; i < 2; i++) _box.low[i] = MIN(_box.low[i], b->_box.low[i]), _box.high[i] = MAX(_box.high[i], b->_box.high[i]);
  }
}
- (ApxBranch *)add:(ApxBranch *)leaf most:(NSUInteger)most {  // the other half, if it had to be cut
  ApxBranch *best = nil, *more = leaf;
  if (_below.count && _below[0]->_below) {
    double least = INFINITY;
    for (ApxBranch *b in _below) {
      double grows = sizeWith(&b->_box, &leaf->_box) - sizeWith(&b->_box, &b->_box);
      if (!best || grows < least) least = grows, best = b;  // of endless boxes nobody can say how much they grow
    }
    more = [best add:leaf most:most];
  }
  if (more) [_below addObject:more];
  [self fit];
  if (_below.count <= most) return nil;
  int axis = _box.high[0] - _box.low[0] >= _box.high[1] - _box.low[1] ? 0 : 1;
  [_below sortUsingComparator:^(ApxBranch *a, ApxBranch *b) {
    double x = a->_box.low[axis] + a->_box.high[axis], y = b->_box.low[axis] + b->_box.high[axis];
    return x < y ? NSOrderedAscending : x > y ? NSOrderedDescending : NSOrderedSame;
  }];
  ApxBranch *half = [ApxBranch new];
  NSRange r = NSMakeRange(_below.count / 2, _below.count - _below.count / 2);
  half->_below = [[_below subarrayWithRange:r] mutableCopy];
  [_below removeObjectsInRange:r];
  [self fit], [half fit];
  return half;
}
- (BOOL)drop:(id)what in:(const Box *)box {
  for (ApxBranch *b in _below) {
    if (!meet(&b->_box, box)) continue;
    if (b->_below ? ![b drop:what in:box] : !(b->_what == what || [b->_what isEqual:what])) continue;
    if (!b->_below.count) [_below removeObjectIdenticalTo:b];
    [self fit];
    return YES;
  }
  return NO;
}
- (void)find:(const Box *)box into:(NSMutableArray *)all {
  for (ApxBranch *b in _below) if (meet(&b->_box, box)) b->_below ? [b find:box into:all] : [all addObject:b->_what];
}
@end
@implementation GKRTree {
  ApxBranch *_root;
  NSUInteger _most;
}
- (instancetype)initWithMaxNumberOfChildren:(NSUInteger)most {
  if ((self = [super init])) {
    _most = MAX(2, most);
    _root = [ApxBranch new];
    _root->_below = [NSMutableArray new];
  }
  return self;
}
+ (instancetype)treeWithMaxNumberOfChildren:(NSUInteger)most { return [[self alloc] initWithMaxNumberOfChildren:most]; }
- (void)addElement:(id)e boundingRectMin:(vector_float2)a boundingRectMax:(vector_float2)b splitStrategy:(GKRTreeSplitStrategy)s {
  ApxBranch *leaf = [ApxBranch new], *half;
  leaf->_what = e, leaf->_box = flat(a, b);
  if (!(half = [_root add:leaf most:_most])) return;
  ApxBranch *top = [ApxBranch new];
  top->_below = [NSMutableArray arrayWithObjects:_root, half, nil];
  [top fit];
  _root = top;
}
- (void)removeElement:(id)e boundingRectMin:(vector_float2)a boundingRectMax:(vector_float2)b {
  Box box = flat(a, b);
  [_root drop:e in:&box];
}
- (NSArray *)elementsInBoundingRectMin:(vector_float2)a rectMax:(vector_float2)b {
  NSMutableArray *all = [NSMutableArray arrayWithCapacity:MIN(_queryReserve, 4096)];
  Box box = flat(a, b);
  [_root find:&box into:all];
  return all;
}
@end
