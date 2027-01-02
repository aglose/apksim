// Ways: nodes and what leads from one to another; the cheapest way between two (A*); grids; ways around obstacles.
#import "GameplayKit_Private.h"

static float far2(vector_float2 a, vector_float2 b) { return hypotf(a.x - b.x, a.y - b.y); }

// ---- Who keeps the nodes ----
// A way holds the node that it leads to: an app may connect nodes without a graph, or keep one of them after the graph is gone, and still find
// ways from it. But two nodes with ways to each other would then stay for ever. So once a graph goes, its nodes are looked at: those that
// nothing holds but ways, and to which no way leads from a node that something else holds, lose their ways, and with them what held them.
// What is held then (by the app, by another graph, by an autorelease pool) stays whole, and is looked at again when a later graph comes or
// goes, one old graph at a time; so what makes many temporary arrays of nodes here has a pool
// of its own, and nothing that a graph keeps is autoreleased. A lock around all changes of ways keeps the counts true; it is recursive, as nodes are the app's classes.
@interface GKGraphNode () {
 @package
  NSMutableOrderedSet<GKGraphNode *> *_connected;
  NSUInteger _place, _led;  // while the nodes are looked at: its number, and what the ways to it hold
  BOOL _held;
  BOOL _queued;  // it is in one of gLeft, and in no other: many graphs of the same nodes do not make that longer
}
@end
static NSRecursiveLock *gWays;
static NSMutableArray<NSPointerArray *> *gLeft;  // weakly: the nodes of graphs that are gone
static NSUInteger gHolds;                        // how often a set of ways holds a node
static void ready(void) {
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    gWays = [NSRecursiveLock new], gLeft = [NSMutableArray new];
    NSObject *o = [NSObject new];
    CFIndex before = CFGetRetainCount((__bridge CFTypeRef)o);
    NSMutableOrderedSet *set = [NSMutableOrderedSet new];
    [set addObject:o];
    gHolds = (NSUInteger)(CFGetRetainCount((__bridge CFTypeRef)o) - before);
    [set removeAllObjects];
  });
}
typedef struct { GKGraphNode *__unsafe_unretained *at; NSUInteger count, room; } List;  // holds nothing, so that it changes no count
static void put(List *l, __unsafe_unretained GKGraphNode *n) {
  if (l->count == l->room) l->at = (GKGraphNode *__unsafe_unretained *)realloc((void *)l->at, (l->room = l->room * 2 + 64) * sizeof(void *));
  l->at[l->count++] = n;
}
// `web`: nodes, each once, that the caller holds by this array alone.
static void unravel(NSMutableArray<GKGraphNode *> *web) {
  NSMutableArray *gone = [NSMutableArray new];  // let go of without the lock: nodes of the app's classes go with it
  List all = {0}, held = {0};
  [gWays lock];
  for (__unsafe_unretained GKGraphNode *n in web) n->_place = all.count, n->_led = 0, put(&all, n);
  for (NSUInteger i = 0; i < all.count; i++)
    for (__unsafe_unretained GKGraphNode *n in all.at[i]->_connected) {
      if (n->_place >= all.count || all.at[n->_place] != n) n->_place = all.count, n->_led = 0, put(&all, n), [web addObject:n];
      n->_led += gHolds;
    }
  for (NSUInteger i = 0; i < all.count; i++)
    if ((all.at[i]->_held = (NSUInteger)CFGetRetainCount((__bridge CFTypeRef)all.at[i]) != 1 + all.at[i]->_led)) put(&held, all.at[i]);
  for (NSUInteger i = 0; i < held.count; i++)
    for (__unsafe_unretained GKGraphNode *n in held.at[i]->_connected) if (!n->_held) n->_held = YES, put(&held, n);
  for (NSUInteger i = 0; i < all.count; i++)
    if (!all.at[i]->_held && all.at[i]->_connected.count) [gone addObject:all.at[i]->_connected], all.at[i]->_connected = [NSMutableOrderedSet new];
  NSPointerArray *left = [NSPointerArray weakObjectsPointerArray];
  for (NSUInteger i = 0; i < held.count; i++) if (held.at[i]->_connected.count && !held.at[i]->_queued) held.at[i]->_queued = YES, [left addPointer:(__bridge void *)held.at[i]];
  if (left.count) [gLeft addObject:left];
  [gWays unlock];
  free((void *)all.at), free((void *)held.at);
}
static void lookAgain(void) {
  [gWays lock];
  NSPointerArray *old = gLeft.firstObject;
  if (old) [gLeft removeObjectAtIndex:0];
  [gWays unlock];
  if (!old) return;
  NSMutableArray *web = [NSMutableArray new];
  @autoreleasepool { [web addObjectsFromArray:old.allObjects]; }
  [gWays lock];
  for (__unsafe_unretained GKGraphNode *n in web) n->_queued = NO;
  [gWays unlock];
  unravel(web);
}

@implementation GKGraphNode
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  ready();
  if ((self = [super init])) _connected = [NSMutableOrderedSet new];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder { return [self init]; }  // the graph keeps the connections
- (void)encodeWithCoder:(NSCoder *)coder {}
- (NSArray *)connectedNodes {
  [gWays lock];
  NSArray *all = [_connected.array copy];
  [gWays unlock];
  return all;
}
- (void)addConnectionsToNodes:(NSArray<GKGraphNode *> *)nodes bidirectional:(BOOL)both {
  for (GKGraphNode *n in nodes) {
    if (n == self) continue;
    [gWays lock];
    [_connected addObject:n];
    if (both) [n->_connected addObject:self];
    [gWays unlock];
  }
}
- (void)removeConnectionsToNodes:(NSArray<GKGraphNode *> *)nodes bidirectional:(BOOL)both {
  for (GKGraphNode *n in nodes) {
    [gWays lock];
    [_connected removeObject:n];
    if (both) [n->_connected removeObject:self];
    [gWays unlock];
  }
}
- (float)costToNode:(GKGraphNode *)n { return 1; }
- (float)estimatedCostToNode:(GKGraphNode *)n { return 0; }

// ---- A*: the most promising node is looked at next; `open` is a heap ----
typedef struct { double guess; uint32_t order, node; } Open;
static BOOL before(Open a, Open b) { return a.guess < b.guess || (a.guess == b.guess && a.order > b.order); }  // the newest of equals
static void push(NSMutableData *heap, Open o) {
  [heap appendBytes:&o length:sizeof o];
  Open *h = heap.mutableBytes;
  NSUInteger i = heap.length / sizeof o - 1;
  for (; i && before(o, h[(i - 1) / 2]); i = (i - 1) / 2) h[i] = h[(i - 1) / 2];
  h[i] = o;
}
static Open pop(NSMutableData *heap) {
  Open *h = heap.mutableBytes, top = h[0], last;
  NSUInteger n = heap.length / sizeof top - 1, i = 0;
  last = h[n];
  for (NSUInteger c; (c = 2 * i + 1) < n; i = c) {
    if (c + 1 < n && before(h[c + 1], h[c])) c++;
    if (!before(h[c], last)) break;
    h[i] = h[c];
  }
  h[i] = last;
  heap.length = n * sizeof top;
  return top;
}
typedef struct { double cost; uint32_t from; BOOL done; } Seen;
- (NSArray *)findPathToNode:(GKGraphNode *)goal {
  if (!goal) return @[];
  if (goal == self) return @[self];
  NSMapTable<GKGraphNode *, NSNumber *> *numbers = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsStrongMemory | NSPointerFunctionsObjectPointerPersonality valueOptions:NSPointerFunctionsStrongMemory];
  NSMutableArray<GKGraphNode *> *nodes = [NSMutableArray arrayWithObject:self];
  NSMutableData *seen = [NSMutableData new], *open = [NSMutableData new];
  [numbers setObject:@0 forKey:self];
  [seen appendBytes:&(Seen){0, 0, NO} length:sizeof(Seen)];
  push(open, (Open){[self estimatedCostToNode:goal], 0, 0});
  uint32_t order = 0;
  while (open.length) @autoreleasepool {
    uint32_t at = pop(open).node;
    Seen *s = seen.mutableBytes;
    if (s[at].done) continue;
    s[at].done = YES;
    GKGraphNode *n = nodes[at];
    if (n == goal) {
      NSMutableArray *path = [NSMutableArray arrayWithObject:n];
      while (at) [path insertObject:nodes[at = s[at].from] atIndex:0];
      return path;
    }
    double sofar = s[at].cost;
    for (GKGraphNode *next in n.connectedNodes) {
      NSNumber *known = [numbers objectForKey:next];
      uint32_t i = known.unsignedIntValue;
      if (known && ((Seen *)seen.mutableBytes)[i].done) continue;
      double cost = sofar + MAX(0, [n costToNode:next]);
      if (!known) {
        i = (uint32_t)nodes.count;
        [numbers setObject:@(i) forKey:next];
        [nodes addObject:next];
        [seen appendBytes:&(Seen){cost, at, NO} length:sizeof(Seen)];
      } else {
        Seen *t = (Seen *)seen.mutableBytes + i;
        if (!(cost < t->cost)) continue;
        t->cost = cost, t->from = at;
      }
      push(open, (Open){cost + [next estimatedCostToNode:goal], ++order, i});
    }
  }
  return @[];
}
- (NSArray *)findPathFromNode:(GKGraphNode *)start { return start ? [start findPathToNode:self] : @[]; }
@end

@implementation GKGraphNode2D
- (instancetype)initWithPoint:(vector_float2)p {
  if ((self = [super init])) _position = p;
  return self;
}
+ (instancetype)nodeWithPoint:(vector_float2)p { return [[self alloc] initWithPoint:p]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithPoint:(vector_float2){[c decodeFloatForKey:@"x"], [c decodeFloatForKey:@"y"]}]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeFloat:_position.x forKey:@"x"], [c encodeFloat:_position.y forKey:@"y"]; }
- (float)costToNode:(GKGraphNode *)n { return [n isKindOfClass:GKGraphNode2D.class] ? far2(_position, ((GKGraphNode2D *)n).position) : 1; }
- (float)estimatedCostToNode:(GKGraphNode *)n { return [n isKindOfClass:GKGraphNode2D.class] ? far2(_position, ((GKGraphNode2D *)n).position) : 0; }
@end
@implementation GKGraphNode3D
- (instancetype)initWithPoint:(vector_float3)p {
  if ((self = [super init])) _position = p;
  return self;
}
+ (instancetype)nodeWithPoint:(vector_float3)p { return [[self alloc] initWithPoint:p]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithPoint:(vector_float3){[c decodeFloatForKey:@"x"], [c decodeFloatForKey:@"y"], [c decodeFloatForKey:@"z"]}]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeFloat:_position.x forKey:@"x"], [c encodeFloat:_position.y forKey:@"y"], [c encodeFloat:_position.z forKey:@"z"]; }
static float far3(GKGraphNode3D *a, GKGraphNode *b, float other) {
  if (![b isKindOfClass:GKGraphNode3D.class]) return other;
  vector_float3 d = a.position - ((GKGraphNode3D *)b).position;
  return sqrtf(d.x * d.x + d.y * d.y + d.z * d.z);
}
- (float)costToNode:(GKGraphNode *)n { return far3(self, n, 1); }
- (float)estimatedCostToNode:(GKGraphNode *)n { return far3(self, n, 0); }
@end
@implementation GKGridGraphNode
- (instancetype)initWithGridPosition:(vector_int2)p {
  if ((self = [super init])) _gridPosition = p;
  return self;
}
+ (instancetype)nodeWithGridPosition:(vector_int2)p { return [[self alloc] initWithGridPosition:p]; }
- (instancetype)initWithCoder:(NSCoder *)c { return [self initWithGridPosition:(vector_int2){[c decodeIntForKey:@"x"], [c decodeIntForKey:@"y"]}]; }
- (void)encodeWithCoder:(NSCoder *)c { [c encodeInt:_gridPosition.x forKey:@"x"], [c encodeInt:_gridPosition.y forKey:@"y"]; }
static float farGrid(GKGridGraphNode *a, GKGraphNode *b, float other) {
  if (![b isKindOfClass:GKGridGraphNode.class]) return other;
  vector_int2 p = a.gridPosition, q = ((GKGridGraphNode *)b).gridPosition;
  return hypotf((float)p.x - q.x, (float)p.y - q.y);
}
- (float)costToNode:(GKGraphNode *)n { return farGrid(self, n, 1); }
- (float)estimatedCostToNode:(GKGraphNode *)n { return farGrid(self, n, 0); }
@end

@implementation GKGraph
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithNodes:(NSArray<GKGraphNode *> *)nodes {
  ready();
  lookAgain();
  if ((self = [super init])) _all = [[NSMutableOrderedSet alloc] initWithArray:nodes ?: @[]];
  return self;
}
- (void)dealloc {  // a subclass lets go of its own hold on the nodes first
  NSMutableArray *web = [NSMutableArray new];
  @autoreleasepool {
    [web addObjectsFromArray:_all.array];
    _all = nil;
  }
  lookAgain();
  unravel(web);
}
- (instancetype)init { return [self initWithNodes:@[]]; }
+ (instancetype)graphWithNodes:(NSArray<GKGraphNode *> *)nodes { return [[self alloc] initWithNodes:nodes]; }
- (id)copyWithZone:(NSZone *)zone { return [[GKGraph alloc] initWithNodes:_all.array]; }  // of the same nodes
- (void)encodeWithCoder:(NSCoder *)coder {  // for each node how many ways it has, and to which others
  NSMutableArray *ways = [NSMutableArray new];
  for (GKGraphNode *n in _all) {
    NSMutableArray *to = [NSMutableArray new];
    for (GKGraphNode *m in n.connectedNodes) {
      NSUInteger i = [_all indexOfObject:m];
      if (i != NSNotFound) [to addObject:@(i)];
    }
    [ways addObject:to];
  }
  [coder encodeObject:_all.array forKey:@"nodes"], [coder encodeObject:ways forKey:@"ways"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSArray *nodes = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, GKGraphNode.class, nil] forKey:@"nodes"];
  NSArray *ways = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSNumber.class, nil] forKey:@"ways"];
  BOOL good = [nodes isKindOfClass:NSArray.class];
  for (id n in good ? nodes : @[]) good &= [n isKindOfClass:GKGraphNode.class];
  if ((self = [self initWithNodes:good ? nodes : @[]]) && good && [ways isKindOfClass:NSArray.class])
    for (NSUInteger i = 0; i < MIN(nodes.count, ways.count); i++)
      for (NSNumber *k in [ways[i] isKindOfClass:NSArray.class] ? ways[i] : @[])
        if ([k isKindOfClass:NSNumber.class] && k.unsignedIntegerValue < nodes.count) [nodes[i] addConnectionsToNodes:@[nodes[k.unsignedIntegerValue]] bidirectional:NO];
  return self;
}
- (NSArray *)nodes { return _all.array; }
- (void)addNodes:(NSArray<GKGraphNode *> *)nodes { [_all addObjectsFromArray:nodes]; }
- (void)removeNodes:(NSArray<GKGraphNode *> *)nodes {
  NSMutableSet *gone = [NSMutableSet setWithArray:nodes];
  [gone intersectSet:_all.set];
  [_all minusSet:gone];
  for (GKGraphNode *n in gone) [n removeConnectionsToNodes:n.connectedNodes bidirectional:YES];
  for (GKGraphNode *n in _all) [n removeConnectionsToNodes:gone.allObjects bidirectional:NO];
}
- (void)_apxConnect:(GKGraphNode *)a to:(GKGraphNode *)b both:(BOOL)both { [a addConnectionsToNodes:@[b] bidirectional:both]; }
- (void)connectNodeToLowestCostNode:(GKGraphNode *)node bidirectional:(BOOL)both {
  GKGraphNode *best = nil;
  float least = INFINITY;
  for (GKGraphNode *n in _all) {
    float cost = n == node ? INFINITY : [node costToNode:n];
    if (cost < least) least = cost, best = n;
  }
  [_all addObject:node];
  if (best) [node addConnectionsToNodes:@[best] bidirectional:both];
}
- (NSArray *)findPathFromNode:(GKGraphNode *)a toNode:(GKGraphNode *)b { return a && b ? [a findPathToNode:b] : @[]; }
@end

// ---- Grids ----
enum { kMostCells = 1 << 22 };
@implementation GKGridGraph {
  NSPointerArray *_cells;  // row by row; those that were removed are empty
  Class _kind;
}
- (instancetype)initFromGridStartingAt:(vector_int2)origin width:(int)w height:(int)h diagonalsAllowed:(BOOL)diagonals nodeClass:(Class)kind {
  if (w < 0 || h < 0 || (long)w * h > kMostCells) [NSException raise:NSInvalidArgumentException format:@"A grid cannot have %d by %d nodes", w, h];
  if (!(self = [super initWithNodes:@[]])) return nil;
  _gridOrigin = origin, _gridWidth = w, _gridHeight = h, _diagonalsAllowed = diagonals, _kind = kind;
  _cells = [[NSPointerArray alloc] initWithOptions:NSPointerFunctionsStrongMemory];
  for (int y = 0; y < h; y++) @autoreleasepool {
    for (int x = 0; x < w; x++) {
      GKGridGraphNode *n = [[kind alloc] initWithGridPosition:(vector_int2){origin.x + x, origin.y + y}];
      [_cells addPointer:(__bridge void *)n];
      [_all addObject:n];
      // To those that are there already: left, and the three below.
      [self _apxJoin:n x:x - 1 y:y], [self _apxJoin:n x:x y:y - 1];
      if (diagonals) [self _apxJoin:n x:x - 1 y:y - 1], [self _apxJoin:n x:x + 1 y:y - 1];
    }
  }
  return self;
}
- (instancetype)initFromGridStartingAt:(vector_int2)o width:(int)w height:(int)h diagonalsAllowed:(BOOL)d { return [self initFromGridStartingAt:o width:w height:h diagonalsAllowed:d nodeClass:GKGridGraphNode.class]; }
+ (instancetype)graphFromGridStartingAt:(vector_int2)o width:(int)w height:(int)h diagonalsAllowed:(BOOL)d nodeClass:(Class)c { return [[self alloc] initFromGridStartingAt:o width:w height:h diagonalsAllowed:d nodeClass:c]; }
+ (instancetype)graphFromGridStartingAt:(vector_int2)o width:(int)w height:(int)h diagonalsAllowed:(BOOL)d { return [[self alloc] initFromGridStartingAt:o width:w height:h diagonalsAllowed:d]; }
- (instancetype)initWithNodes:(NSArray *)nodes {
  if ((self = [super initWithNodes:nodes])) _cells = [[NSPointerArray alloc] initWithOptions:NSPointerFunctionsStrongMemory], _kind = GKGridGraphNode.class;
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [super encodeWithCoder:coder];
  int v[5] = {_gridOrigin.x, _gridOrigin.y, (int)_gridWidth, (int)_gridHeight, _diagonalsAllowed};
  [coder encodeObject:[NSData dataWithBytes:v length:sizeof v] forKey:@"grid"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [super initWithCoder:coder])) return nil;
  NSData *d = [coder decodeObjectOfClass:NSData.class forKey:@"grid"];
  int v[5] = {0};
  if (d.length == sizeof v) memcpy(v, d.bytes, sizeof v);
  if (v[2] < 0 || v[3] < 0 || (long)v[2] * v[3] > kMostCells) return self;
  _gridOrigin = (vector_int2){v[0], v[1]}, _gridWidth = v[2], _gridHeight = v[3], _diagonalsAllowed = v[4];
  _cells.count = _gridWidth * _gridHeight;
  for (GKGraphNode *n in _all) {
    if (![n isKindOfClass:GKGridGraphNode.class]) continue;
    NSUInteger i = [self _apxCell:((GKGridGraphNode *)n).gridPosition];
    if (i != NSNotFound && ![_cells pointerAtIndex:i]) [_cells replacePointerAtIndex:i withPointer:(__bridge void *)n];
  }
  return self;
}
- (void)dealloc { _cells = nil; }
- (NSUInteger)_apxCell:(vector_int2)p {
  long x = (long)p.x - _gridOrigin.x, y = (long)p.y - _gridOrigin.y;
  return x >= 0 && y >= 0 && x < (long)_gridWidth && y < (long)_gridHeight ? (NSUInteger)y * _gridWidth + x : NSNotFound;
}
- (void)_apxJoin:(GKGridGraphNode *)n x:(long)x y:(long)y {
  if (x < 0 || y < 0 || x >= (long)_gridWidth || y >= (long)_gridHeight || (NSUInteger)y * _gridWidth + x >= _cells.count) return;
  GKGraphNode *m = (__bridge GKGraphNode *)[_cells pointerAtIndex:y * _gridWidth + x];
  if (m && m != n) [n addConnectionsToNodes:@[m] bidirectional:YES];
}
- (GKGridGraphNode *)nodeAtGridPosition:(vector_int2)p {
  NSUInteger i = [self _apxCell:p];
  return i < _cells.count ? (__bridge GKGridGraphNode *)[_cells pointerAtIndex:i] : nil;
}
- (void)removeNodes:(NSArray<GKGraphNode *> *)nodes {
  for (GKGraphNode *n in nodes) {
    NSUInteger i = [n isKindOfClass:GKGridGraphNode.class] ? [self _apxCell:((GKGridGraphNode *)n).gridPosition] : NSNotFound;
    if (i < _cells.count && [_cells pointerAtIndex:i] == (__bridge void *)n) [_cells replacePointerAtIndex:i withPointer:NULL];
  }
  // In a grid only the neighbours know of a node, and those that were connected to it by hand know it both ways.
  for (GKGraphNode *n in nodes) if ([_all containsObject:n]) [n removeConnectionsToNodes:n.connectedNodes bidirectional:YES], [_all removeObject:n];
}
- (void)connectNodeToAdjacentNodes:(GKGridGraphNode *)n {
  long x = (long)n.gridPosition.x - _gridOrigin.x, y = (long)n.gridPosition.y - _gridOrigin.y;
  [_all addObject:n];
  NSUInteger i = [self _apxCell:n.gridPosition];  // UNDOCUMENTED: a place that has a node keeps it
  if (i < _cells.count && ![_cells pointerAtIndex:i]) [_cells replacePointerAtIndex:i withPointer:(__bridge void *)n];
  for (int dx = -1; dx <= 1; dx++) for (int dy = -1; dy <= 1; dy++) if ((dx || dy) && (_diagonalsAllowed || !dx || !dy)) [self _apxJoin:n x:x + dx y:y + dy];
}
- (Class)classForGenericArgumentAtIndex:(NSUInteger)i { return _kind; }
@end

// ---- Obstacles ----
@implementation GKObstacle
- (double)_apxGapFrom:(vector_float2)p away:(vector_float2 *)away { return INFINITY; }
- (double)_apxGapFrom:(vector_float3)p flat:(BOOL)flat away:(vector_float3 *)away {
  vector_float2 out = {0, 0};
  double gap = [self _apxGapFrom:(vector_float2){p.x, p.y} away:&out];
  *away = (vector_float3){out.x, out.y, 0};
  return gap;
}
@end
static double gapToPoint(vector_float2 p, vector_float2 c, vector_float2 *away) {
  double d = far2(p, c);
  *away = d > 0 ? (vector_float2){(p.x - c.x) / d, (p.y - c.y) / d} : (vector_float2){1, 0};
  return d;
}
@implementation GKCircleObstacle
- (instancetype)initWithRadius:(float)r {
  if ((self = [super init])) _radius = r;
  return self;
}
+ (instancetype)obstacleWithRadius:(float)r { return [[self alloc] initWithRadius:r]; }
- (double)_apxGapFrom:(vector_float2)p away:(vector_float2 *)away { return gapToPoint(p, _position, away) - _radius; }
@end
@implementation GKSphereObstacle
- (instancetype)initWithRadius:(float)r {
  if ((self = [super init])) _radius = r;
  return self;
}
+ (instancetype)obstacleWithRadius:(float)r { return [[self alloc] initWithRadius:r]; }
- (double)_apxGapFrom:(vector_float2)p away:(vector_float2 *)away { return gapToPoint(p, (vector_float2){_position.x, _position.y}, away) - _radius; }
- (double)_apxGapFrom:(vector_float3)p flat:(BOOL)flat away:(vector_float3 *)away {
  if (flat) return [super _apxGapFrom:p flat:flat away:away];
  vector_float3 d = p - _position;
  double l = sqrt((double)d.x * d.x + (double)d.y * d.y + (double)d.z * d.z);
  *away = l > 0 ? d * (float)(1 / l) : (vector_float3){1, 0, 0};
  return l - _radius;
}
@end
@implementation GKPolygonObstacle {
  NSData *_corners;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithPoints:(vector_float2 *)p count:(size_t)n {
  if ((self = [super init])) _corners = p && n ? [NSData dataWithBytes:p length:n * sizeof *p] : NSData.data;
  return self;
}
+ (instancetype)obstacleWithPoints:(vector_float2 *)p count:(size_t)n { return [[self alloc] initWithPoints:p count:n]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  NSData *d = [coder decodeObjectOfClass:NSData.class forKey:@"points"];
  return [self initWithPoints:(vector_float2 *)d.bytes count:d.length / sizeof(vector_float2)];
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_corners forKey:@"points"]; }
- (NSUInteger)vertexCount { return _corners.length / sizeof(vector_float2); }
- (vector_float2)vertexAtIndex:(NSUInteger)i {
  if (i >= self.vertexCount) [NSException raise:NSRangeException format:@"The obstacle has %lu corners, not %lu", (unsigned long)self.vertexCount, (unsigned long)i + 1];
  return ((const vector_float2 *)_corners.bytes)[i];
}
- (double)_apxGapFrom:(vector_float2)p away:(vector_float2 *)away {
  const vector_float2 *c = _corners.bytes;
  NSUInteger n = self.vertexCount;
  double least = INFINITY;
  BOOL inside = NO;
  for (NSUInteger i = 0; i < n; i++) {
    vector_float2 a = c[i], b = c[(i + 1) % n], e = b - a, out;
    double l = e.x * e.x + e.y * e.y, k = l > 0 ? MAX(0, MIN(1, ((p.x - a.x) * e.x + (p.y - a.y) * e.y) / l)) : 0;
    double d = gapToPoint(p, (vector_float2){a.x + k * e.x, a.y + k * e.y}, &out);
    if (d < least) least = d, *away = out;
    if ((a.y > p.y) != (b.y > p.y) && p.x < e.x * (p.y - a.y) / e.y + a.x) inside = !inside;
  }
  if (!inside) return least;
  *away = -*away;
  return -least;
}
@end

// ---- Ways around obstacles: from corner to corner, wherever nothing is between them ----
@implementation GKObstacleGraph {
  NSMutableArray<GKPolygonObstacle *> *_obstacles;
  NSMapTable<GKPolygonObstacle *, NSArray<GKGraphNode2D *> *> *_corners;
  NSMutableSet<NSArray *> *_locked;
  Class _kind;
}
- (instancetype)initWithObstacles:(NSArray<GKPolygonObstacle *> *)obstacles bufferRadius:(float)buffer nodeClass:(Class)kind {
  if ((self = [super initWithNodes:@[]])) {
    _bufferRadius = MAX(0, buffer), _kind = kind ?: GKGraphNode2D.class;
    _obstacles = [NSMutableArray new];
    _corners = [[NSMapTable alloc] initWithKeyOptions:NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsStrongMemory capacity:0];
    _locked = [NSMutableSet new];
    [self addObstacles:obstacles];
  }
  return self;
}
- (instancetype)initWithObstacles:(NSArray<GKPolygonObstacle *> *)o bufferRadius:(float)r { return [self initWithObstacles:o bufferRadius:r nodeClass:GKGraphNode2D.class]; }
- (instancetype)initWithNodes:(NSArray<GKGraphNode *> *)nodes {
  if ((self = [self initWithObstacles:@[] bufferRadius:0])) [self addNodes:nodes];
  return self;
}
+ (instancetype)graphWithObstacles:(NSArray *)o bufferRadius:(float)r nodeClass:(Class)c { return [[self alloc] initWithObstacles:o bufferRadius:r nodeClass:c]; }
+ (instancetype)graphWithObstacles:(NSArray *)o bufferRadius:(float)r { return [[self alloc] initWithObstacles:o bufferRadius:r]; }
- (void)dealloc { _corners = nil; }
- (void)encodeWithCoder:(NSCoder *)coder {
  [super encodeWithCoder:coder];
  NSMutableArray *corners = [NSMutableArray new];  // for each obstacle the numbers of its nodes among all
  for (GKPolygonObstacle *o in _obstacles) {
    NSMutableArray *numbers = [NSMutableArray new];
    for (GKGraphNode2D *n in [_corners objectForKey:o]) {
      NSUInteger i = [_all indexOfObject:n];
      if (i != NSNotFound) [numbers addObject:@(i)];  // the app may have removed it
    }
    [corners addObject:numbers];
  }
  [coder encodeObject:_obstacles forKey:@"obstacles"], [coder encodeObject:corners forKey:@"corners"], [coder encodeFloat:_bufferRadius forKey:@"bufferRadius"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [super initWithCoder:coder])) return nil;
  _bufferRadius = [coder decodeFloatForKey:@"bufferRadius"];
  NSArray *all = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, GKPolygonObstacle.class, nil] forKey:@"obstacles"];
  NSArray *corners = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSNumber.class, nil] forKey:@"corners"];
  if (![all isKindOfClass:NSArray.class] || ![corners isKindOfClass:NSArray.class]) return self;
  for (NSUInteger i = 0; i < all.count; i++) {
    if (![all[i] isKindOfClass:GKPolygonObstacle.class]) continue;
    NSMutableArray *nodes = [NSMutableArray new];
    for (NSNumber *k in i < corners.count && [corners[i] isKindOfClass:NSArray.class] ? corners[i] : @[])
      if ([k isKindOfClass:NSNumber.class] && k.unsignedIntegerValue < _all.count && [_all[k.unsignedIntegerValue] isKindOfClass:GKGraphNode2D.class])
        [nodes addObject:_all[k.unsignedIntegerValue]];
    [_obstacles addObject:all[i]];
    [_corners setObject:nodes forKey:all[i]];
  }
  return self;
}
- (NSArray *)obstacles { return [_obstacles copy]; }
- (NSArray *)nodesForObstacle:(GKPolygonObstacle *)o { return [_corners objectForKey:o] ?: @[]; }
- (Class)classForGenericArgumentAtIndex:(NSUInteger)i { return _kind; }

static double cross(vector_float2 a, vector_float2 b, vector_float2 c) { return ((double)b.x - a.x) * ((double)c.y - a.y) - ((double)b.y - a.y) * ((double)c.x - a.x); }
static double apart(vector_float2 a, vector_float2 b, vector_float2 c, vector_float2 d) {  // between two lines
  double p = cross(a, b, c), q = cross(a, b, d), r = cross(c, d, a), s = cross(c, d, b), least = INFINITY;
  if (((p > 0) != (q > 0)) && ((r > 0) != (s > 0)) && p != q) return 0;
  vector_float2 ends[4][3] = {{a, c, d}, {b, c, d}, {c, a, b}, {d, a, b}};
  for (int i = 0; i < 4; i++) {
    vector_float2 e = ends[i][2] - ends[i][1], v = ends[i][0] - ends[i][1];
    double l = e.x * e.x + e.y * e.y, k = l > 0 ? MAX(0, MIN(1, (v.x * e.x + v.y * e.y) / l)) : 0;
    least = MIN(least, hypot(v.x - k * e.x, v.y - k * e.y));
  }
  return least;
}
BOOL ApxPasses(vector_float2 a, vector_float2 b, GKPolygonObstacle *o, double buffer) {
  NSUInteger n = o.vertexCount;
  double slack = MAX(1e-3, buffer * 1e-3);
  if (buffer > 0) {
    for (NSUInteger i = 0; i < n; i++) if (apart(a, b, [o vertexAtIndex:i], [o vertexAtIndex:(i + 1) % n]) < buffer - slack) return NO;
    vector_float2 out;
    return n < 3 || [o _apxGapFrom:a away:&out] > 0;
  }
  // No buffer: it may touch corners and edges, but no part of it may lie inside. The parts are cut where it meets an edge.
  double cuts[2 + 64] = {0, 1};
  int count = 2;
  vector_float2 d = b - a;
  for (NSUInteger i = 0; i < n && count < 66; i++) {
    vector_float2 p = [o vertexAtIndex:i], q = [o vertexAtIndex:(i + 1) % n], e = q - p;
    double by = (double)d.x * e.y - (double)d.y * e.x;
    if (fabs(by) < 1e-9) continue;
    double k = (((double)p.x - a.x) * e.y - ((double)p.y - a.y) * e.x) / by;
    if (k > 0 && k < 1) cuts[count++] = k;
  }
  for (int i = 1; i < count; i++) for (int k = i; k && cuts[k] < cuts[k - 1]; k--) { double t = cuts[k]; cuts[k] = cuts[k - 1], cuts[k - 1] = t; }
  for (int i = 1; i < count; i++) {
    if (cuts[i] - cuts[i - 1] < 1e-6) continue;
    double k = (cuts[i] + cuts[i - 1]) / 2;
    vector_float2 out;
    if ([o _apxGapFrom:(vector_float2){a.x + k * d.x, a.y + k * d.y} away:&out] < -1e-3) return NO;
  }
  return YES;
}
- (BOOL)_apxFrom:(GKGraphNode2D *)a to:(GKGraphNode2D *)b ignoring:(NSArray *)ignored bare:(NSArray *)bare {
  for (GKPolygonObstacle *o in _obstacles)
    if ([ignored indexOfObjectIdenticalTo:o] == NSNotFound || !ignored)
      if (!ApxPasses(a.position, b.position, o, bare && [bare indexOfObjectIdenticalTo:o] != NSNotFound ? 0 : _bufferRadius)) return NO;
  return YES;
}
// The corners, moved out until both sides are `buffer` away; a sharp one gets two, so that they are not far away.
- (NSArray<GKGraphNode2D *> *)_apxCorners:(GKPolygonObstacle *)o {
  NSUInteger n = o.vertexCount;
  NSMutableArray *all = [NSMutableArray new];
  double area = 0, r = _bufferRadius * 1.001;
  for (NSUInteger i = 0; i < n; i++) {
    vector_float2 a = [o vertexAtIndex:i], b = [o vertexAtIndex:(i + 1) % n];
    area += (double)a.x * b.y - (double)a.y * b.x;
  }
  double side = area < 0 ? -1 : 1;
  for (NSUInteger i = 0; i < n; i++) {
    vector_float2 a = [o vertexAtIndex:(i + n - 1) % n], b = [o vertexAtIndex:i], c = [o vertexAtIndex:(i + 1) % n];
    if (n > 2 && cross(a, b, c) * side <= 0) continue;  // a corner that points inwards is on no short way
    double l = far2(a, b) ?: 1, m = far2(b, c) ?: 1;
    vector_float2 u = {(b.y - a.y) / l * side, (a.x - b.x) / l * side}, v = {(c.y - b.y) / m * side, (b.x - c.x) / m * side};  // out of the two sides
    double dot = u.x * v.x + u.y * v.y;
    if (r <= 0 || dot > -0.5) {
      double k = r / MAX(0.25, 1 + dot);
      [all addObject:[(GKGraphNode2D *)[_kind alloc] initWithPoint:(vector_float2){b.x + (u.x + v.x) * k, b.y + (u.y + v.y) * k}]];
    } else {
      vector_float2 mid = {u.x + v.x, u.y + v.y};
      double w = hypot(mid.x, mid.y);
      mid = w > 1e-3 ? (vector_float2){mid.x / w, mid.y / w} : (vector_float2){-u.y * side, u.x * side};
      for (int k = 0; k < 2; k++) {
        vector_float2 s = k ? v : u;
        double t = r / (1 + s.x * mid.x + s.y * mid.y);
        [all addObject:[(GKGraphNode2D *)[_kind alloc] initWithPoint:(vector_float2){b.x + (s.x + mid.x) * t, b.y + (s.y + mid.y) * t}]];
      }
    }
  }
  return all;
}
- (void)addObstacles:(NSArray<GKPolygonObstacle *> *)obstacles {
  NSMutableArray<GKGraphNode2D *> *fresh = [NSMutableArray new];
  for (GKPolygonObstacle *o in obstacles) @autoreleasepool {
    if ([_obstacles indexOfObjectIdenticalTo:o] != NSNotFound) continue;
    [_obstacles addObject:o];
    for (GKGraphNode2D *a in _all.array)  // what it stands in the way of
      for (GKGraphNode2D *b in a.connectedNodes)
        if ([b isKindOfClass:GKGraphNode2D.class] && ![_locked containsObject:@[@((uintptr_t)a), @((uintptr_t)b)]] && !ApxPasses(a.position, b.position, o, _bufferRadius))
          [a removeConnectionsToNodes:@[b] bidirectional:NO];
    NSArray *corners = [self _apxCorners:o];
    [_corners setObject:corners forKey:o];
    [fresh addObjectsFromArray:corners];
  }
  for (GKGraphNode2D *n in fresh) [self _apxJoin:n ignoring:nil bare:nil];
}
- (void)_apxJoin:(GKGraphNode2D *)node ignoring:(NSArray *)ignored bare:(NSArray *)bare {
  @autoreleasepool {
    for (GKGraphNode2D *n in _all.array) if (n != node && [n isKindOfClass:GKGraphNode2D.class] && [self _apxFrom:node to:n ignoring:ignored bare:bare]) [node addConnectionsToNodes:@[n] bidirectional:YES];
  }
  [_all addObject:node];
}
- (void)removeObstacles:(NSArray<GKPolygonObstacle *> *)obstacles {
  for (GKPolygonObstacle *o in [obstacles copy]) @autoreleasepool {
    [_obstacles removeObjectIdenticalTo:o];
    [self removeNodes:[self nodesForObstacle:o]];
    [_corners removeObjectForKey:o];
  }
  NSArray<GKGraphNode2D *> *all = (id)_all.array;  // ways that are free now
  for (NSUInteger i = 0; i < all.count; i++) @autoreleasepool {
    for (NSUInteger k = i + 1; k < all.count; k++) if ([self _apxFrom:all[i] to:all[k] ignoring:nil bare:nil]) [all[i] addConnectionsToNodes:@[all[k]] bidirectional:YES];
  }
}
- (void)removeAllObstacles { [self removeObstacles:_obstacles]; }
- (void)connectNodeUsingObstacles:(GKGraphNode2D *)n { [self _apxJoin:n ignoring:nil bare:nil]; }
- (void)connectNodeUsingObstacles:(GKGraphNode2D *)n ignoringObstacles:(NSArray *)o { [self _apxJoin:n ignoring:o bare:nil]; }
- (void)connectNodeUsingObstacles:(GKGraphNode2D *)n ignoringBufferRadiusOfObstacles:(NSArray *)o { [self _apxJoin:n ignoring:nil bare:o]; }
#define PAIR(a, b) @[@((uintptr_t)a), @((uintptr_t)b)]
- (void)lockConnectionFromNode:(GKGraphNode2D *)a toNode:(GKGraphNode2D *)b { [_locked addObject:PAIR(a, b)]; }
- (void)unlockConnectionFromNode:(GKGraphNode2D *)a toNode:(GKGraphNode2D *)b { [_locked removeObject:PAIR(a, b)]; }
- (BOOL)isConnectionLockedFromNode:(GKGraphNode2D *)a toNode:(GKGraphNode2D *)b { return [_locked containsObject:PAIR(a, b)]; }
@end
