// Maps of tiles: a grid of cells, each with a group of tiles and the one of it that fits there.
#import "SpriteKit_Private.h"

@implementation SKTileDefinition
APX_VALUE(@"textures", @"normalTextures", @"timePerFrame", @"name", @"placementWeight", @"size", @"flipHorizontally", @"flipVertically", @"rotation", @"userData")
- (instancetype)initWithTextures:(NSArray<SKTexture *> *)textures normalTextures:(NSArray<SKTexture *> *)normal size:(CGSize)size timePerFrame:(CGFloat)time {
  if ((self = [super init])) {
    _textures = [textures copy] ?: @[], _normalTextures = [normal copy] ?: @[];
    _size = size, _timePerFrame = time, _placementWeight = 1;
  }
  return self;
}
- (instancetype)init { return [self initWithTextures:@[] normalTextures:@[] size:CGSizeZero timePerFrame:0]; }
- (instancetype)initWithTextures:(NSArray<SKTexture *> *)t size:(CGSize)s timePerFrame:(CGFloat)time { return [self initWithTextures:t normalTextures:@[] size:s timePerFrame:time]; }
- (instancetype)initWithTexture:(SKTexture *)t size:(CGSize)s { return [self initWithTextures:@[t] normalTextures:@[] size:s timePerFrame:0]; }
- (instancetype)initWithTexture:(SKTexture *)t normalTexture:(SKTexture *)n size:(CGSize)s { return [self initWithTextures:@[t] normalTextures:@[n] size:s timePerFrame:0]; }
- (instancetype)initWithTexture:(SKTexture *)t { return [self initWithTexture:t size:t.size]; }
+ (instancetype)tileDefinitionWithTexture:(SKTexture *)t { return [[self alloc] initWithTexture:t]; }
+ (instancetype)tileDefinitionWithTexture:(SKTexture *)t size:(CGSize)s { return [[self alloc] initWithTexture:t size:s]; }
+ (instancetype)tileDefinitionWithTexture:(SKTexture *)t normalTexture:(SKTexture *)n size:(CGSize)s { return [[self alloc] initWithTexture:t normalTexture:n size:s]; }
+ (instancetype)tileDefinitionWithTextures:(NSArray *)t normalTextures:(NSArray *)n size:(CGSize)s timePerFrame:(CGFloat)time { return [[self alloc] initWithTextures:t normalTextures:n size:s timePerFrame:time]; }
+ (instancetype)tileDefinitionWithTextures:(NSArray *)t size:(CGSize)s timePerFrame:(CGFloat)time { return [[self alloc] initWithTextures:t size:s timePerFrame:time]; }
@end

@implementation SKTileGroupRule
APX_VALUE(@"adjacency", @"name", @"tileDefinitions")
- (instancetype)initWithAdjacency:(SKTileAdjacencyMask)a tileDefinitions:(NSArray<SKTileDefinition *> *)d {
  if ((self = [super init])) _adjacency = a, _tileDefinitions = [d copy] ?: @[];
  return self;
}
- (instancetype)init { return [self initWithAdjacency:SKTileAdjacencyAll tileDefinitions:@[]]; }
+ (instancetype)tileGroupRuleWithAdjacency:(SKTileAdjacencyMask)a tileDefinitions:(NSArray *)d { return [[self alloc] initWithAdjacency:a tileDefinitions:d]; }
@end

@implementation SKTileGroup
APX_VALUE(@"name", @"rules")
- (instancetype)initWithRules:(NSArray<SKTileGroupRule *> *)rules {
  if ((self = [super init])) _rules = [rules copy] ?: @[];
  return self;
}
- (instancetype)init { return [self initWithRules:@[]]; }
- (instancetype)initWithTileDefinition:(SKTileDefinition *)d { return [self initWithRules:@[[SKTileGroupRule tileGroupRuleWithAdjacency:SKTileAdjacencyAll tileDefinitions:@[d]]]]; }
+ (instancetype)tileGroupWithTileDefinition:(SKTileDefinition *)d { return [[self alloc] initWithTileDefinition:d]; }
+ (instancetype)tileGroupWithRules:(NSArray *)rules { return [[self alloc] initWithRules:rules]; }
+ (instancetype)emptyTileGroup { return [self new]; }
@end

@implementation SKTileSet
APX_VALUE(@"tileGroups", @"type", @"name", @"defaultTileSize", @"defaultTileGroup")
- (instancetype)initWithTileGroups:(NSArray<SKTileGroup *> *)groups tileSetType:(SKTileSetType)type {
  if ((self = [super init])) {
    _tileGroups = [groups copy] ?: @[], _type = type;
    _defaultTileSize = groups.firstObject.rules.firstObject.tileDefinitions.firstObject.size;
  }
  return self;
}
- (instancetype)init { return [self initWithTileGroups:@[]]; }
- (instancetype)initWithTileGroups:(NSArray *)groups { return [self initWithTileGroups:groups tileSetType:SKTileSetTypeGrid]; }
+ (instancetype)tileSetWithTileGroups:(NSArray *)groups { return [[self alloc] initWithTileGroups:groups]; }
+ (instancetype)tileSetWithTileGroups:(NSArray *)groups tileSetType:(SKTileSetType)type { return [[self alloc] initWithTileGroups:groups tileSetType:type]; }
+ (instancetype)tileSetNamed:(NSString *)name {
  apx_gap("SpriteKit: tile sets of Xcode's scene editor are not read");
  return nil;
}
+ (instancetype)tileSetFromURL:(NSURL *)url { return [self tileSetNamed:url.lastPathComponent]; }
@end

enum { kMostCells = 1 << 20 };
@implementation SKTileMapNode {
  NSMutableArray *_groups, *_tiles;  // a cell each, row by row from the lowest; NSNull: nothing
  double _time;
  BOOL _animated;
}
+ (NSArray *)_apxKeys {  // the size of the map before what is in it
  return [@[@"tileSet", @"tileSize", @"numberOfColumns", @"numberOfRows", @"enableAutomapping", @"anchorPoint", @"color", @"colorBlendFactor", @"blendMode"] arrayByAddingObjectsFromArray:[super _apxKeys]];
}
- (instancetype)initWithTileSet:(SKTileSet *)set columns:(NSUInteger)columns rows:(NSUInteger)rows tileSize:(CGSize)size {
  if ((self = [super init])) {
    _tileSet = set, _tileSize = size;
    _anchorPoint = CGPointMake(0.5, 0.5);
    _color = UIColor.whiteColor;
    _groups = [NSMutableArray new], _tiles = [NSMutableArray new];
    [self _apxColumns:columns rows:rows];
  }
  return self;
}
- (instancetype)init { return [self initWithTileSet:[SKTileSet new] columns:0 rows:0 tileSize:CGSizeZero]; }
- (instancetype)initWithTileSet:(SKTileSet *)set columns:(NSUInteger)columns rows:(NSUInteger)rows tileSize:(CGSize)size fillWithTileGroup:(SKTileGroup *)group {
  if ((self = [self initWithTileSet:set columns:columns rows:rows tileSize:size])) [self fillWithTileGroup:group];
  return self;
}
- (instancetype)initWithTileSet:(SKTileSet *)set columns:(NSUInteger)columns rows:(NSUInteger)rows tileSize:(CGSize)size tileGroupLayout:(NSArray<SKTileGroup *> *)layout {
  if ((self = [self initWithTileSet:set columns:columns rows:rows tileSize:size]))
    for (NSUInteger i = 0; i < MIN(layout.count, _groups.count); i++) [self setTileGroup:layout[i] forColumn:i % _numberOfColumns row:i / _numberOfColumns];
  return self;
}
+ (instancetype)tileMapNodeWithTileSet:(SKTileSet *)set columns:(NSUInteger)c rows:(NSUInteger)r tileSize:(CGSize)size { return [[self alloc] initWithTileSet:set columns:c rows:r tileSize:size]; }
+ (instancetype)tileMapNodeWithTileSet:(SKTileSet *)set columns:(NSUInteger)c rows:(NSUInteger)r tileSize:(CGSize)size fillWithTileGroup:(SKTileGroup *)g {
  return [[self alloc] initWithTileSet:set columns:c rows:r tileSize:size fillWithTileGroup:g];
}
+ (instancetype)tileMapNodeWithTileSet:(SKTileSet *)set columns:(NSUInteger)c rows:(NSUInteger)r tileSize:(CGSize)size tileGroupLayout:(NSArray *)layout {
  return [[self alloc] initWithTileSet:set columns:c rows:r tileSize:size tileGroupLayout:layout];
}
- (id)copyWithZone:(NSZone *)zone {
  SKTileMapNode *m = [super copyWithZone:zone];
  m->_groups = [_groups mutableCopy], m->_tiles = [_tiles mutableCopy], m->_animated = _animated;
  return m;
}
- (void)encodeWithCoder:(NSCoder *)coder {  // the cells as numbers: which group of the set, which rule, which tile
  [super encodeWithCoder:coder];
  NSMutableData *cells = [NSMutableData dataWithLength:_groups.count * 3 * sizeof(int32_t)];
  int32_t *n = cells.mutableBytes;
  for (NSUInteger i = 0; i < _groups.count; i++, n += 3) {
    NSUInteger g = [_tileSet.tileGroups indexOfObjectIdenticalTo:_groups[i]];
    n[0] = -1;
    if (g == NSNotFound) continue;
    n[0] = (int)g;
    NSArray<SKTileGroupRule *> *rules = _tileSet.tileGroups[g].rules;
    for (NSUInteger r = 0; r < rules.count; r++) {
      NSUInteger t = [rules[r].tileDefinitions indexOfObjectIdenticalTo:_tiles[i]];
      if (t != NSNotFound) n[1] = (int)r, n[2] = (int)t;
    }
  }
  [coder encodeObject:cells forKey:@"cells"];
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if (!(self = [super initWithCoder:coder])) return nil;
  NSData *cells = [coder decodeObjectOfClass:NSData.class forKey:@"cells"];
  const int32_t *n = cells.bytes;
  for (NSUInteger i = 0; i < MIN(_groups.count, cells.length / 12); i++, n += 3) {
    if (n[0] < 0 || n[0] >= (int)_tileSet.tileGroups.count) continue;
    SKTileGroup *g = _groups[i] = _tileSet.tileGroups[n[0]];
    if (n[1] >= 0 && n[1] < (int)g.rules.count && n[2] >= 0 && n[2] < (int)g.rules[n[1]].tileDefinitions.count) _tiles[i] = g.rules[n[1]].tileDefinitions[n[2]];
  }
  return self;
}
- (void)_apxColumns:(NSUInteger)columns rows:(NSUInteger)rows {
  if (columns > kMostCells || rows > kMostCells || columns * rows > kMostCells) [NSException raise:NSInvalidArgumentException format:@"A map of %lu by %lu tiles is too large", (unsigned long)columns, (unsigned long)rows];
  NSMutableArray *groups = [NSMutableArray new], *tiles = [NSMutableArray new];
  for (NSUInteger r = 0; r < rows; r++)
    for (NSUInteger c = 0; c < columns; c++) {
      BOOL had = r < _numberOfRows && c < _numberOfColumns;
      [groups addObject:had ? _groups[r * _numberOfColumns + c] : NSNull.null];
      [tiles addObject:had ? _tiles[r * _numberOfColumns + c] : NSNull.null];
    }
  _groups = groups, _tiles = tiles, _numberOfColumns = columns, _numberOfRows = rows;
  CHANGED();
}
- (void)setNumberOfColumns:(NSUInteger)n { [self _apxColumns:n rows:_numberOfRows]; }
- (void)setNumberOfRows:(NSUInteger)n { [self _apxColumns:_numberOfColumns rows:n]; }
- (void)setTileSize:(CGSize)s { _tileSize = s, CHANGED(); }
- (void)setAnchorPoint:(CGPoint)p { _anchorPoint = p, CHANGED(); }
- (void)setColor:(UIColor *)c { _color = c, CHANGED(); }
- (void)setColorBlendFactor:(CGFloat)f { _colorBlendFactor = f, CHANGED(); }
- (void)setBlendMode:(SKBlendMode)m { _blendMode = m, CHANGED(); }
- (void)setShader:(SKShader *)shader {
  _shader = shader, CHANGED();
}

// ---- What is in the cells ----
- (id)_apxIn:(NSArray *)cells at:(NSInteger)c row:(NSInteger)r {
  if (c < 0 || r < 0 || c >= (NSInteger)_numberOfColumns || r >= (NSInteger)_numberOfRows) return nil;
  id v = cells[r * _numberOfColumns + c];
  return v == NSNull.null ? nil : v;
}
- (SKTileGroup *)tileGroupAtColumn:(NSUInteger)c row:(NSUInteger)r { return [self _apxIn:_groups at:c row:r]; }
- (SKTileDefinition *)tileDefinitionAtColumn:(NSUInteger)c row:(NSUInteger)r { return [self _apxIn:_tiles at:c row:r]; }
- (int)_apxNeighbours:(NSInteger)c row:(NSInteger)r into:(int (*)[2])at {  // in the order of the bits of the adjacency mask
  static const int grid[8][2] = {{0, 1}, {1, 1}, {1, 0}, {1, -1}, {0, -1}, {-1, -1}, {-1, 0}, {-1, 1}};
  if (_tileSet.type == SKTileSetTypeHexagonalFlat) {  // every second column is half a tile lower
    int low = c & 1;
    int flat[6][2] = {{0, 1}, {1, 1 - low}, {1, -low}, {0, -1}, {-1, -low}, {-1, 1 - low}};
    memcpy(at, flat, sizeof flat);
    return 6;
  }
  if (_tileSet.type == SKTileSetTypeHexagonalPointy) {  // every second row is half a tile further
    int far = r & 1;
    int pointy[6][2] = {{far - 1, 1}, {far, 1}, {1, 0}, {far, -1}, {far - 1, -1}, {-1, 0}};
    memcpy(at, pointy, sizeof pointy);
    return 6;
  }
  memcpy(at, grid, sizeof grid);
  return 8;
}
// The rule that asks for just the neighbours that are there; else the one that asks for the most of them, and for no others.
- (void)_apxChoose:(NSInteger)c row:(NSInteger)r {
  SKTileGroup *g = [self _apxIn:_groups at:c row:r];
  if (!g) return;
  int at[8][2], n = [self _apxNeighbours:c row:r into:at];
  NSUInteger near = 0, most = 0;
  for (int i = 0; i < n; i++) if ([self _apxIn:_groups at:c + at[i][0] row:r + at[i][1]] == g) near |= 1u << i;
  SKTileGroupRule *best = nil;
  for (SKTileGroupRule *rule in g.rules) {
    if (!rule.tileDefinitions.count) continue;
    if (rule.adjacency == near) { best = rule; break; }
    NSUInteger bits = __builtin_popcountl(rule.adjacency & near) + 1;
    if (!(rule.adjacency & ~near) && bits > most) best = rule, most = bits;
  }
  if (!best) for (SKTileGroupRule *rule in g.rules) if (rule.tileDefinitions.count) best = rule;
  _tiles[r * _numberOfColumns + c] = [self _apxPick:best.tileDefinitions] ?: (id)NSNull.null;
}
- (SKTileDefinition *)_apxPick:(NSArray<SKTileDefinition *> *)all {  // by chance, as their weights say
  NSUInteger sum = 0;
  for (SKTileDefinition *d in all) sum += MIN(d.placementWeight, 1000000), _animated |= d.textures.count > 1;
  if (!sum) return all.firstObject;
  NSUInteger at = arc4random_uniform((uint32_t)MIN(sum, UINT32_MAX));
  for (SKTileDefinition *d in all) {
    NSUInteger w = MIN(d.placementWeight, 1000000);
    if (at < w) return d;
    at -= w;
  }
  return all.lastObject;
}
- (void)setTileGroup:(SKTileGroup *)g forColumn:(NSUInteger)c row:(NSUInteger)r {
  if (c >= _numberOfColumns || r >= _numberOfRows) return;
  NSUInteger i = r * _numberOfColumns + c;
  _groups[i] = g ?: (id)NSNull.null, _tiles[i] = NSNull.null;
  CHANGED();
  if (!_enableAutomapping) {  // the tile of a middle
    SKTileGroupRule *rule = g.rules.firstObject;
    for (SKTileGroupRule *k in g.rules) if (k.adjacency == SKTileAdjacencyAll) rule = k;
    _tiles[i] = [self _apxPick:rule.tileDefinitions] ?: (id)NSNull.null;
    return;
  }
  [self _apxChoose:c row:r];
  int at[8][2], n = [self _apxNeighbours:c row:r into:at];
  for (int k = 0; k < n; k++) [self _apxChoose:(NSInteger)c + at[k][0] row:(NSInteger)r + at[k][1]];
}
- (void)setTileGroup:(SKTileGroup *)g andTileDefinition:(SKTileDefinition *)d forColumn:(NSUInteger)c row:(NSUInteger)r {
  if (c >= _numberOfColumns || r >= _numberOfRows) return;
  _groups[r * _numberOfColumns + c] = g ?: (id)NSNull.null, _tiles[r * _numberOfColumns + c] = d ?: (id)NSNull.null;
  _animated |= d.textures.count > 1;
  CHANGED();
}
- (void)fillWithTileGroup:(SKTileGroup *)g {
  for (NSUInteger i = 0; i < _groups.count; i++) _groups[i] = g ?: (id)NSNull.null, _tiles[i] = NSNull.null;
  BOOL map = _enableAutomapping;
  for (NSUInteger r = 0; g && r < _numberOfRows; r++)
    for (NSUInteger c = 0; c < _numberOfColumns; c++) map ? [self _apxChoose:c row:r] : [self setTileGroup:g forColumn:c row:r];
  CHANGED();
}

// ---- Where the cells are ----
- (CGPoint)_apxPlace:(NSInteger)c row:(NSInteger)r {  // from the map's lower left corner
  double w = _tileSize.width, h = _tileSize.height;
  switch (_tileSet.type) {
    case SKTileSetTypeIsometric: return CGPointMake((c + (_numberOfRows - 1.0 - r)) * w / 2 + w / 2, (_numberOfColumns - 1.0 - c + _numberOfRows - 1.0 - r) * h / 2 + h / 2);
    case SKTileSetTypeHexagonalFlat: return CGPointMake(c * w * 0.75 + w / 2, r * h + (c & 1 ? 0 : h / 2) + h / 2);
    case SKTileSetTypeHexagonalPointy: return CGPointMake(c * w + (r & 1 ? w / 2 : 0) + w / 2, r * h * 0.75 + h / 2);
    default: return CGPointMake((c + 0.5) * w, (r + 0.5) * h);
  }
}
- (CGSize)mapSize {
  double w = _tileSize.width, h = _tileSize.height, c = _numberOfColumns, r = _numberOfRows;
  if (!c || !r) return CGSizeZero;
  switch (_tileSet.type) {
    case SKTileSetTypeIsometric: return CGSizeMake((c + r) * w / 2, (c + r) * h / 2);
    case SKTileSetTypeHexagonalFlat: return CGSizeMake((c - 1) * w * 0.75 + w, r * h + (c > 1 ? h / 2 : 0));
    case SKTileSetTypeHexagonalPointy: return CGSizeMake(c * w + (r > 1 ? w / 2 : 0), (r - 1) * h * 0.75 + h);
    default: return CGSizeMake(c * w, r * h);
  }
}
- (CGPoint)centerOfTileAtColumn:(NSUInteger)c row:(NSUInteger)r {
  CGPoint p = [self _apxPlace:c row:r];
  CGSize s = self.mapSize;
  return CGPointMake(p.x - s.width * _anchorPoint.x, p.y - s.height * _anchorPoint.y);
}
- (void)_apxCell:(CGPoint)p column:(NSInteger *)column row:(NSInteger *)row {
  CGSize s = self.mapSize;
  double x = p.x + s.width * _anchorPoint.x, y = p.y + s.height * _anchorPoint.y, w = _tileSize.width, h = _tileSize.height, nearest = HUGE_VAL;
  *column = *row = -1;
  if (!w || !h) return;
  if (_tileSet.type == SKTileSetTypeGrid) { *column = floor(x / w), *row = floor(y / h); return; }
  if (_tileSet.type == SKTileSetTypeIsometric) {
    double a = (x - w / 2) / (w / 2), b = (y - h / 2) / (h / 2);  // c + R - r and C - c + R - r
    double r = _numberOfRows - 1.0 - (a + b - (_numberOfColumns - 1.0)) / 2, c = a - (_numberOfRows - 1.0 - r);
    *column = lround(c), *row = lround(r);
    return;
  }
  NSInteger c0 = floor(x / w), r0 = floor(y / h);
  if (_tileSet.type == SKTileSetTypeHexagonalFlat) c0 = floor(x / (w * 0.75));
  else r0 = floor(y / (h * 0.75));
  for (NSInteger c = c0 - 1; c <= c0 + 1; c++)
    for (NSInteger r = r0 - 1; r <= r0 + 1; r++) {
      CGPoint q = [self _apxPlace:c row:r];
      double d = hypot((q.x - x) / w, (q.y - y) / h);
      if (d < nearest) nearest = d, *column = c, *row = r;
    }
}
- (NSUInteger)tileColumnIndexFromPosition:(CGPoint)p {
  NSInteger c, r;
  [self _apxCell:p column:&c row:&r];
  return c;
}
- (NSUInteger)tileRowIndexFromPosition:(CGPoint)p {
  NSInteger c, r;
  [self _apxCell:p column:&c row:&r];
  return r;
}

// ---- Drawing ----
- (void)_apxTick:(double)dt { if (_animated) _time += dt, CHANGED(); }
- (CGRect)_apxBounds {
  CGSize s = self.mapSize;
  return s.width && s.height ? CGRectMake(-s.width * _anchorPoint.x, -s.height * _anchorPoint.y, s.width, s.height) : CGRectNull;
}
- (SKBlendMode)_apxBlend { return _blendMode; }
- (void)setLightingBitMask:(uint32_t)mask { _lightingBitMask = mask, CHANGED(); }
- (void)_apxDraw:(CGContextRef)c {
  if (!_lightingBitMask || !ApxSKLitBy(_lightingBitMask)) return [self _apxTiles:c normal:NO];
  CGRect area = CGRectIntersection([self _apxBounds], CGContextGetClipBoundingBox(c));
  CGFloat scale = ApxSKScale(c);
  CGImageRef picture = ApxSKPicture(area, &scale, ^(CGContextRef d) {
    ApxSKAlpha = 1;
    [self _apxTiles:d normal:NO];
    ApxSKLight(d, area, self, self->_lightingBitMask, 0, ^(CGContextRef e) { [self _apxTiles:e normal:YES]; });
  });
  if (picture) CGContextDrawImage(c, area, picture);
  CGImageRelease(picture);
}
- (void)_apxTiles:(CGContextRef)c normal:(BOOL)normal {
  CGRect clip = CGContextGetClipBoundingBox(c);
  double above = ApxSKAlpha;
  for (NSInteger row = _numberOfRows - 1; row >= 0; row--)
    for (NSUInteger column = 0; column < _numberOfColumns; column++) {
      SKTileDefinition *d = [self tileDefinitionAtColumn:column row:row];
      if (!d.textures.count) continue;
      CGPoint p = [self centerOfTileAtColumn:column row:row];
      CGSize s = d.size.width ? d.size : _tileSize;
      CGRect r = CGRectMake(p.x - s.width / 2, p.y - s.height / 2, s.width, s.height);
      if (!CGRectIntersectsRect(r, clip)) continue;
      NSArray<SKTexture *> *pictures = normal ? d.normalTextures : d.textures;
      if (!pictures.count) continue;
      SKTexture *t = pictures[d.timePerFrame > 0 ? (NSUInteger)(_time / d.timePerFrame) % pictures.count : 0];
      CGImageRef image = normal ? t.CGImage : [t _apxTinted:_color by:_colorBlendFactor];
      BOOL (^shaded)(CGRect) = ^BOOL(CGRect area) {
        if (normal || !self->_shader) return NO;
        ApxSKPaint paint = {.area = area, .texture = t._apxTexels, .mix = {1, 1, 1, 1}, .alpha = above, .most = 65536};
        [self->_color getRed:paint.mix green:paint.mix + 1 blue:paint.mix + 2 alpha:NULL];
        for (int i = 0; i < 3; i++) paint.mix[i] = 1 + (paint.mix[i] - 1) * MAX(0, MIN(1, self->_colorBlendFactor));
        return ApxSKShade(c, self->_shader, self, &paint);
      };
      if (!d.rotation && !d.flipHorizontally && !d.flipVertically) {
        if (!shaded(r)) CGContextDrawImage(c, r, image);
        continue;
      }
      CGContextSaveGState(c);
      CGContextTranslateCTM(c, p.x, p.y);
      CGContextRotateCTM(c, d.rotation * M_PI_2);
      CGContextScaleCTM(c, d.flipHorizontally ? -1 : 1, d.flipVertically ? -1 : 1);
      CGRect middle = CGRectMake(-s.width / 2, -s.height / 2, s.width, s.height);
      if (!shaded(middle)) CGContextDrawImage(c, middle, image);
      CGContextRestoreGState(c);
    }
}
@end
