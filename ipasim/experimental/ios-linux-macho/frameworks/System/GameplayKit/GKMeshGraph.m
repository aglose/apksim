// A net over the open space of an area. UNDOCUMENTED: how the space is parted. Here a grid is laid over the area, each square cut into two triangles,
// and those are taken that lie clear of every obstacle and its buffer; what is narrower than a square may so stay without a node.
#import "GameplayKit_Private.h"

typedef vector_float2 P;
enum { kLeast = 32, kMost = 64 };  // squares along the longer side

@implementation GKMeshGraph {
  P _min, _max;
  Class _kind;
  NSMutableArray<GKPolygonObstacle *> *_obstacles;
  NSArray<GKGraphNode2D *> *_mesh;  // those of the graph's nodes that belong to the net
  NSData *_triangles;               // GKTriangle
}
- (instancetype)initWithBufferRadius:(float)r minCoordinate:(P)min maxCoordinate:(P)max nodeClass:(Class)kind {
  if ((self = [super initWithNodes:@[]])) {
    _bufferRadius = MAX(0, r), _min = min, _max = max, _kind = kind ?: GKGraphNode2D.class;
    _obstacles = [NSMutableArray new], _mesh = @[], _triangles = NSData.data;
    _triangulationMode = GKMeshGraphTriangulationModeVertices;  // UNDOCUMENTED: what it is at first
  }
  return self;
}
- (instancetype)initWithBufferRadius:(float)r minCoordinate:(P)a maxCoordinate:(P)b { return [self initWithBufferRadius:r minCoordinate:a maxCoordinate:b nodeClass:GKGraphNode2D.class]; }
+ (instancetype)graphWithBufferRadius:(float)r minCoordinate:(P)a maxCoordinate:(P)b { return [[self alloc] initWithBufferRadius:r minCoordinate:a maxCoordinate:b]; }
+ (instancetype)graphWithBufferRadius:(float)r minCoordinate:(P)a maxCoordinate:(P)b nodeClass:(Class)c { return [[self alloc] initWithBufferRadius:r minCoordinate:a maxCoordinate:b nodeClass:c]; }
- (instancetype)initWithNodes:(NSArray<GKGraphNode *> *)nodes {  // an area of nothing, with these nodes
  if ((self = [self initWithBufferRadius:0 minCoordinate:(P){0, 0} maxCoordinate:(P){0, 0}])) [self addNodes:nodes];
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [super encodeWithCoder:coder];
  NSMutableArray *numbers = [NSMutableArray new];
  for (GKGraphNode2D *n in _mesh) {
    NSUInteger i = [_all indexOfObject:n];
    if (i != NSNotFound) [numbers addObject:@(i)];  // the app may have removed it
  }
  float area[] = {_min.x, _min.y, _max.x, _max.y, _bufferRadius};
  [coder encodeObject:[NSData dataWithBytes:area length:sizeof area] forKey:@"area"], [coder encodeObject:_obstacles forKey:@"obstacles"];
  [coder encodeObject:numbers forKey:@"mesh"], [coder encodeInteger:(NSInteger)_triangulationMode forKey:@"mode"], [coder encodeObject:_triangles forKey:@"triangles"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [super initWithCoder:coder])) return nil;
  NSData *area = [coder decodeObjectOfClass:NSData.class forKey:@"area"], *triangles = [coder decodeObjectOfClass:NSData.class forKey:@"triangles"];
  if (area.length == 5 * sizeof(float)) {
    const float *f = area.bytes;
    _min = (P){f[0], f[1]}, _max = (P){f[2], f[3]}, _bufferRadius = f[4];
  }
  _triangulationMode = (GKMeshGraphTriangulationMode)[coder decodeIntegerForKey:@"mode"];
  if (triangles) _triangles = triangles;
  NSMutableArray *mesh = [NSMutableArray new];
  for (id o in [coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, GKPolygonObstacle.class, nil] forKey:@"obstacles"]) if ([o isKindOfClass:GKPolygonObstacle.class]) [_obstacles addObject:o];
  for (NSNumber *k in [coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, NSNumber.class, nil] forKey:@"mesh"])
    if ([k isKindOfClass:NSNumber.class] && k.unsignedIntegerValue < _all.count && [_all[k.unsignedIntegerValue] isKindOfClass:GKGraphNode2D.class]) [mesh addObject:_all[k.unsignedIntegerValue]];
  _mesh = mesh;
  return self;
}
- (Class)classForGenericArgumentAtIndex:(NSUInteger)i { return _kind; }
- (NSArray *)obstacles { return [_obstacles copy]; }
- (void)addObstacles:(NSArray<GKPolygonObstacle *> *)obstacles {
  for (GKPolygonObstacle *o in obstacles) if ([_obstacles indexOfObjectIdenticalTo:o] == NSNotFound) [_obstacles addObject:o];
}
- (void)removeObstacles:(NSArray<GKPolygonObstacle *> *)obstacles { for (GKPolygonObstacle *o in [obstacles copy]) [_obstacles removeObjectIdenticalTo:o]; }
- (NSUInteger)triangleCount { return _triangles.length / sizeof(GKTriangle); }
- (GKTriangle)triangleAtIndex:(NSUInteger)i {
  if (i >= self.triangleCount) [NSException raise:NSRangeException format:@"The mesh has %lu triangles", (unsigned long)self.triangleCount];
  return ((const GKTriangle *)_triangles.bytes)[i];
}

static BOOL within(const P t[3], P p) {
  int sides = 0;
  for (int i = 0; i < 3; i++) {
    P a = t[i], b = t[(i + 1) % 3];
    sides += ((double)b.x - a.x) * ((double)p.y - a.y) - ((double)b.y - a.y) * ((double)p.x - a.x) >= 0 ? 1 : -1;
  }
  return sides == 3 || sides == -3;
}
- (BOOL)_apxClear:(const P *)t of:(NSArray<GKPolygonObstacle *> *)near {
  for (GKPolygonObstacle *o in near) {
    for (int i = 0; i < 3; i++) if (!ApxPasses(t[i], t[(i + 1) % 3], o, _bufferRadius)) return NO;
    if (o.vertexCount && within(t, [o vertexAtIndex:0])) return NO;  // no edge met it, so it lies outside as a whole or inside
  }
  return YES;
}
// The three places of the grid's corners, and of what is between them, are numbers here: that of a corner is 3 (y (n + 1) + x), of the middle of the
// edge from it to the right, upwards or across likewise in tables of their own.
- (void)triangulate {
  double w = (double)_max.x - _min.x, h = (double)_max.y - _min.y, longer = MAX(w, h);
  [self removeNodes:_mesh];
  _mesh = @[], _triangles = NSData.data;
  if (!(w > 0 && h > 0) || !isfinite(longer)) return;
  double side = longer / kLeast;
  if (_obstacles.count && _bufferRadius > 0) side = MAX(longer / kMost, MIN(side, _bufferRadius));
  int across = MAX(1, (int)ceil(w / side - 1e-6)), up = MAX(1, (int)ceil(h / side - 1e-6)), row = across + 1;
  P (^corner)(int, int) = ^P(int x, int y) { return (P){self->_min.x + w * x / across, self->_min.y + h * y / up}; };
  // Obstacles are looked at only by the squares that they may touch.
  size_t n = _obstacles.count;
  float *box = calloc(n * 4 + 1, sizeof *box);
  NSMutableData *triangles = [NSMutableData new];
  NSMutableDictionary<NSNumber *, GKGraphNode2D *> *nodes = [NSMutableDictionary new];
  NSMapTable<GKGraphNode2D *, NSMutableOrderedSet *> *ways = [NSMapTable strongToStrongObjectsMapTable];
  NSMutableArray<GKGraphNode2D *> *mesh = [NSMutableArray new];
  NSMutableDictionary<NSNumber *, GKGraphNode2D *> *centers = [NSMutableDictionary new];  // by an edge that no other triangle has met yet
  if (!box) return;
  for (size_t i = 0; i < n; i++) {
    float *b = box + 4 * i;
    b[0] = b[1] = INFINITY, b[2] = b[3] = -INFINITY;
    for (NSUInteger k = 0; k < _obstacles[i].vertexCount; k++) {
      P p = [_obstacles[i] vertexAtIndex:k];
      b[0] = MIN(b[0], p.x - _bufferRadius), b[1] = MIN(b[1], p.y - _bufferRadius), b[2] = MAX(b[2], p.x + _bufferRadius), b[3] = MAX(b[3], p.y + _bufferRadius);
    }
  }
  GKGraphNode2D * (^node)(int64_t, P) = ^GKGraphNode2D *(int64_t key, P at) {
    GKGraphNode2D *one = key < 0 ? nil : nodes[@(key)];
    if (one) return one;
    one = [(GKGraphNode2D *)[self->_kind alloc] initWithPoint:at];
    if (key >= 0) nodes[@(key)] = one;
    [ways setObject:[NSMutableOrderedSet new] forKey:one];
    [mesh addObject:one];
    return one;
  };
  void (^join)(GKGraphNode2D *, GKGraphNode2D *) = ^(GKGraphNode2D *a, GKGraphNode2D *b) { [[ways objectForKey:a] addObject:b], [[ways objectForKey:b] addObject:a]; };
  GKMeshGraphTriangulationMode mode = _triangulationMode;
  for (int y = 0; y < up; y++) for (int x = 0; x < across; x++) @autoreleasepool {
    P low = corner(x, y), high = corner(x + 1, y + 1);
    NSMutableArray *near = [NSMutableArray new];
    for (size_t i = 0; i < n; i++) if (box[4 * i] <= high.x && box[4 * i + 2] >= low.x && box[4 * i + 1] <= high.y && box[4 * i + 3] >= low.y) [near addObject:_obstacles[i]];
    for (int upper = 0; upper < 2; upper++) {
      int cx[] = {x, x + 1, upper ? x : x + 1}, cy[] = {y, upper ? y + 1 : y, y + 1};
      P t[3];
      int64_t number[3];
      for (int i = 0; i < 3; i++) t[i] = corner(cx[i], cy[i]), number[i] = (int64_t)cy[i] * row + cx[i];
      if (![self _apxClear:t of:near]) continue;
      GKTriangle one = {{{t[0].x, t[0].y, 0}, {t[1].x, t[1].y, 0}, {t[2].x, t[2].y, 0}}};
      [triangles appendBytes:&one length:sizeof one];
      int64_t most = (int64_t)row * (up + 1);
      NSMutableArray<GKGraphNode2D *> *here = [NSMutableArray new];
      if (mode & GKMeshGraphTriangulationModeVertices) for (int i = 0; i < 3; i++) [here addObject:node(number[i], t[i])];
      if (mode & GKMeshGraphTriangulationModeEdgeMidpoints)
        for (int i = 0; i < 3; i++) {
          int64_t a = MIN(number[i], number[(i + 1) % 3]), b = MAX(number[i], number[(i + 1) % 3]);
          [here addObject:node(most * (a + 1) + b, (t[i] + t[(i + 1) % 3]) * 0.5f)];
        }
      if (mode & GKMeshGraphTriangulationModeCenters) {
        GKGraphNode2D *center = node(-1, (t[0] + t[1] + t[2]) * (1 / 3.0f));
        [here addObject:center];
        for (int i = 0; i < 3; i++) {
          NSNumber *edge = @(most * (MIN(number[i], number[(i + 1) % 3]) + 1) + MAX(number[i], number[(i + 1) % 3]));
          if (centers[edge]) join(centers[edge], center);
          else centers[edge] = center;
        }
      }
      for (NSUInteger i = 0; i < here.count; i++) for (NSUInteger k = i + 1; k < here.count; k++) join(here[i], here[k]);
    }
  }
  free(box);
  _triangles = triangles, _mesh = mesh;
  NSArray *others = _all.array;  // those of the app
  [self addNodes:mesh];
  for (GKGraphNode2D *a in mesh) @autoreleasepool { [a addConnectionsToNodes:[[ways objectForKey:a] array] bidirectional:NO]; }
  for (GKGraphNode2D *a in others) if ([a isKindOfClass:GKGraphNode2D.class]) [self connectNodeUsingObstacles:a];
}
// UNDOCUMENTED: how many neighbours are the nearest. Here the net's nodes in sight within a square and a half of the nearest one in sight, 8 at most.
- (void)connectNodeUsingObstacles:(GKGraphNode2D *)node {
  @autoreleasepool {
    P at = node.position;
    double (^away)(GKGraphNode2D *) = ^double(GKGraphNode2D *n) { return hypot((double)n.position.x - at.x, (double)n.position.y - at.y); };
    NSArray<GKGraphNode2D *> *sorted = [_mesh sortedArrayUsingComparator:^NSComparisonResult(GKGraphNode2D *a, GKGraphNode2D *b) {
      double d = away(a) - away(b);
      return d < 0 ? NSOrderedAscending : d > 0 ? NSOrderedDescending : NSOrderedSame;
    }];
    NSMutableArray *seen = [NSMutableArray new];
    double reach = INFINITY, square = MAX((double)_max.x - _min.x, (double)_max.y - _min.y) / kLeast;
    for (GKGraphNode2D *n in sorted) {
      if (seen.count == 8 || away(n) > reach) break;
      if (n == node || ![_all containsObject:n]) continue;
      BOOL free = YES;
      for (GKPolygonObstacle *o in _obstacles) if (!ApxPasses(at, n.position, o, _bufferRadius)) { free = NO; break; }
      if (!free) continue;
      if (!seen.count) reach = away(n) + 1.5 * square;
      [seen addObject:n];
    }
    [node addConnectionsToNodes:seen bidirectional:YES];
  }
  [_all addObject:node];
}
@end
