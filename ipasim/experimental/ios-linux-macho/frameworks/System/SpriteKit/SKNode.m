// The tree of nodes: where they are, who is whose parent, what they are called.
#import "SpriteKit_Private.h"
#include <objc/message.h>

unsigned ApxSKChanges;
enum { kDeepest = 500 };

double ApxSKRandom(void) { return arc4random() / (double)UINT32_MAX; }
CGT ApxSKLocal(SKNode *n) {
  if (!n || [n isKindOfClass:SKScene.class]) return CGAffineTransformIdentity;
  CGPoint p = n.position;
  if ([n isKindOfClass:SKTransformNode.class]) {
    matrix_float3x3 m = ((SKTransformNode *)n).rotationMatrix;
    double x = n.xScale, y = n.yScale;
    return CGAffineTransformMake(m.columns[0].x * x, m.columns[0].y * x, m.columns[1].x * y, m.columns[1].y * y, p.x, p.y);
  }
  return CGAffineTransformScale(CGAffineTransformRotate(CGAffineTransformMakeTranslation(p.x, p.y), n.zRotation), n.xScale, n.yScale);
}
CGT ApxSKToScene(SKNode *n) {
  CGT t = ApxSKLocal(n);
  for (SKNode *p = n.parent; p; p = p.parent) t = CGAffineTransformConcat(t, ApxSKLocal(p));
  return t;
}

// ---- Copies and archives ----
NSArray<NSString *> *ApxSKNames(id object) { return [[object class] performSelector:@selector(_apxKeys)]; }
void ApxSKCopy(id from, id to) { for (NSString *k in ApxSKNames(from)) [to setValue:[from valueForKey:k] forKey:k]; }
void ApxSKEncode(id object, NSCoder *coder) {
  for (NSString *k in ApxSKNames(object)) {
    id v = [object valueForKey:k];
    if (v) [coder encodeObject:v forKey:k];
  }
}
static NSSet *classes(void) {
  static NSSet *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSMutableSet *some = [NSMutableSet setWithObjects:NSNumber.class, NSValue.class, NSString.class, NSData.class, NSArray.class, NSDictionary.class, NSMutableDictionary.class, NSAttributedString.class,
           UIColor.class, UIBezierPath.class, SKNode.class, SKTexture.class, SKTextureAtlas.class, SKPhysicsBody.class, SKConstraint.class, SKReachConstraints.class, SKRange.class,
           SKRegion.class, SKKeyframeSequence.class, SKShader.class, SKUniform.class, SKAttribute.class, SKAttributeValue.class, SKTileSet.class, SKTileGroup.class,
           SKTileGroupRule.class, SKTileDefinition.class, SKWarpGeometry.class, nil];
    Class scene = NSClassFromString(@"SCNScene");  // of a library that may not be there
    if (scene) [some addObject:scene];
    all = some;
  });
  return all;
}
void ApxSKDecode(id object, NSCoder *coder) {
  for (NSString *k in ApxSKNames(object)) {
    if (![coder containsValueForKey:k]) continue;
    id v = coder.requiresSecureCoding ? [coder decodeObjectOfClasses:classes() forKey:k] : [coder decodeObjectForKey:k];
    @try {
      if (v) [object setValue:v forKey:k];
    } @catch (NSException *e) {}  // of another kind than the property
  }
}

#pragma clang diagnostic ignored "-Wincomplete-implementation"
@implementation SKNode {
  NSMutableArray<SKNode *> *_children;
  __weak SKNode *_parent;
  NSMutableArray<ApxRun *> *_runs;
  NSMutableDictionary *_attributes;
}
+ (NSArray *)_apxKeys {
  return @[@"position", @"zPosition", @"zRotation", @"xScale", @"yScale", @"alpha", @"hidden", @"speed", @"paused", @"name", @"userInteractionEnabled", @"focusBehavior",
           @"constraints", @"reachConstraints", @"attributeValues"];
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)node { return [self new]; }
- (instancetype)init {
  if ((self = [super init])) {
    _children = [NSMutableArray new];
    _xScale = _yScale = _alpha = _speed = 1;
  }
  return self;
}
// The files of Xcode's scene editor hold objects whose keys are not documented; an archive that this class wrote can be read.
+ (instancetype)nodeWithFileNamed:(NSString *)name {
  NSString *path = [NSBundle.mainBundle pathForResource:name.stringByDeletingPathExtension ofType:name.pathExtension.length ? name.pathExtension : @"sks"];
  NSData *data = path ? [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:NULL] : nil;
  if (!data) return nil;
  NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:data error:NULL];
  u.requiresSecureCoding = NO;
  if (![u containsValueForKey:@"apksim"]) {
    apx_gap("SpriteKit: files of Xcode's scene editor (.sks) are not read");
    return nil;
  }
  id node = [u decodeObjectForKey:NSKeyedArchiveRootObjectKey];
  return [node isKindOfClass:self] ? node : nil;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    ApxSKDecode(self, coder);
    NSSet *all = [NSSet setWithObjects:NSArray.class, SKNode.class, nil];
    NSArray *children = coder.requiresSecureCoding ? [coder decodeObjectOfClasses:all forKey:@"children"] : [coder decodeObjectForKey:@"children"];
    if ([children isKindOfClass:NSArray.class])
      for (SKNode *n in children) if ([n isKindOfClass:SKNode.class] && !n.parent && n != self) [self addChild:n];
    self.physicsBody = [coder decodeObjectOfClass:SKPhysicsBody.class forKey:@"physicsBody"];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  if ([coder isKindOfClass:NSKeyedArchiver.class] && !_parent) [coder encodeBool:YES forKey:@"apksim"];
  ApxSKEncode(self, coder);
  [coder encodeObject:_children forKey:@"children"];
  if (_physicsBody) [coder encodeObject:_physicsBody forKey:@"physicsBody"];
}
- (id)copyWithZone:(NSZone *)zone {
  SKNode *n = [self.class new];
  ApxSKCopy(self, n);
  n.userData = [_userData mutableCopy];
  n.physicsBody = [_physicsBody copy];
  for (SKNode *c in _children) [n addChild:[c copy]];
  return n;
}
- (BOOL)isEqualToNode:(SKNode *)node { return node == self; }

#define SET(type, name, set) - (void)set:(type)v { _##name = v; CHANGED(); }
SET(CGPoint, position, setPosition)
SET(CGFloat, zPosition, setZPosition)
SET(CGFloat, zRotation, setZRotation)
SET(CGFloat, xScale, setXScale)
SET(CGFloat, yScale, setYScale)
SET(BOOL, hidden, setHidden)
- (void)setAlpha:(CGFloat)v { _alpha = v < 0 ? 0 : v > 1 ? 1 : v, CHANGED(); }
- (void)setScale:(CGFloat)scale { self.xScale = self.yScale = scale; }
- (void)setPhysicsBody:(SKPhysicsBody *)body {
  if (body == _physicsBody) return;
  _physicsBody.node = nil;
  if (body.node) body.node.physicsBody = nil;
  _physicsBody = body;
  body.node = self;
}
- (NSMutableDictionary *)userData { return _userData; }
- (NSDictionary *)attributeValues { return [_attributes copy] ?: @{}; }
- (void)setAttributeValues:(NSDictionary *)values { _attributes = [values mutableCopy], CHANGED(); }
- (void)setValue:(SKAttributeValue *)value forAttributeNamed:(NSString *)key { (_attributes ?: (_attributes = [NSMutableDictionary new]))[key] = value, CHANGED(); }
- (SKAttributeValue *)valueForAttributeNamed:(NSString *)key { return _attributes[key]; }

// ---- Family ----
- (SKNode *)parent { return _parent; }
- (NSArray *)children { return [_children copy]; }
- (SKScene *)scene {
  SKNode *n = self;
  while (n && ![n isKindOfClass:SKScene.class]) n = n->_parent;
  return (SKScene *)n;
}
- (void)addChild:(SKNode *)node { [self insertChild:node atIndex:_children.count]; }
- (void)insertChild:(SKNode *)node atIndex:(NSInteger)index {
  if (!node) [NSException raise:NSInvalidArgumentException format:@"Attempted to add nil node to parent: %@", self];
  if (node->_parent) [NSException raise:NSInvalidArgumentException format:@"Attempted to add a SKNode which already has a parent: %@", node];
  int depth = 0;
  for (SKNode *n = self; n; n = n->_parent)
    if (n == node || ++depth > kDeepest) [NSException raise:NSInvalidArgumentException format:@"A node cannot be added to itself or to its descendants, or so deep: %@", node];
  [_children insertObject:node atIndex:MIN(MAX(index, 0), (NSInteger)_children.count)];
  node->_parent = self;
  CHANGED();
}
- (void)removeFromParent {
  SKNode *parent = _parent;
  if (!parent) return;
  _parent = nil;
  [parent->_children removeObjectIdenticalTo:self];
  CHANGED();
}
- (void)removeAllChildren { for (SKNode *n in self.children) [n removeFromParent]; }
- (void)removeChildrenInArray:(NSArray<SKNode *> *)nodes { for (SKNode *n in [nodes copy]) if (n->_parent == self) [n removeFromParent]; }
- (void)moveToParent:(SKNode *)parent {  // it stays where it is on the screen
  CGT now = ApxSKToScene(self), to = ApxSKToScene(parent);
  [self removeFromParent];
  [parent addChild:self];
  if (fabs(to.a * to.d - to.b * to.c) < 1e-12) return;
  CGT t = CGAffineTransformConcat(now, CGAffineTransformInvert(to));
  self.position = CGPointMake(t.tx, t.ty);
  self.zRotation = atan2(t.b, t.a);
  self.xScale = hypot(t.a, t.b);
  self.yScale = _xScale ? (t.a * t.d - t.b * t.c) / _xScale : hypot(t.c, t.d);
}
- (BOOL)inParentHierarchy:(SKNode *)parent {
  for (SKNode *n = _parent; n; n = n->_parent) if (n == parent) return YES;
  return NO;
}
- (UIResponder *)nextResponder { return _parent; }

// ---- Names ----
// A pattern is letters, `*` and `[a-c,x]`. It also finds a class by its name.
static BOOL fits(const char *p, const char *s) {
  const char *star = NULL, *back = NULL;
  while (*s) {
    if (*p == '*') { star = ++p, back = s; continue; }
    if (*p == '[') {
      BOOL in = NO;
      const char *q = p + 1;
      for (; *q && *q != ']'; q++) {
        if (q[1] == '-' && q[2] && q[2] != ']') in |= *s >= q[0] && *s <= q[2], q += 2;
        else in |= *q == *s && *q != ',';
      }
      if (in && *q) { p = q + 1, s++; continue; }
    } else if (*p == *s) { p++, s++; continue; }
    if (!star) return NO;
    p = star, s = ++back;
  }
  while (*p == '*') p++;
  return !*p;
}
static BOOL named(SKNode *n, const char *pattern) {
  if (n.name && fits(pattern, n.name.UTF8String)) return YES;
  if (!strcmp(pattern, "*")) return YES;
  const char *class = object_getClassName(n), *dot = strrchr(class, '.');
  return !strcmp(pattern, class) || (dot && !strcmp(pattern, dot + 1));
}
static BOOL below(SKNode *n, BOOL (^visit)(SKNode *)) {  // NO: enough
  for (SKNode *c in [n->_children copy]) if (!visit(c) || !below(c, visit)) return NO;
  return YES;
}
- (void)enumerateChildNodesWithName:(NSString *)name usingBlock:(void (^)(SKNode *, BOOL *))block {
  NSMutableOrderedSet<SKNode *> *at = [NSMutableOrderedSet orderedSetWithObject:self];
  NSString *rest = name ?: @"";
  if ([rest hasPrefix:@"/"]) {
    SKNode *top = self;
    while (top->_parent) top = top->_parent;
    at = [NSMutableOrderedSet orderedSetWithObject:top];
    rest = [rest substringFromIndex:1];
  }
  // What is left of "a//b/c" is "a", "", "b", "c": an empty part means at any depth.
  BOOL deep = NO;
  for (NSString *part in [rest componentsSeparatedByString:@"/"]) {
    if (!part.length) { deep = YES; continue; }
    NSMutableOrderedSet *next = [NSMutableOrderedSet new];
    const char *pattern = part.UTF8String;
    for (SKNode *n in at) {
      if ([part isEqual:@"."]) [next addObject:n];
      else if ([part isEqual:@".."]) { if (n->_parent) [next addObject:n->_parent]; }
      else if (deep) {
        if (n == at.firstObject && !n->_parent && [name hasPrefix:@"//"] && named(n, pattern)) [next addObject:n];
        below(n, ^(SKNode *c) { if (named(c, pattern)) [next addObject:c]; return YES; });
      } else for (SKNode *c in n->_children) if (named(c, pattern)) [next addObject:c];
    }
    deep = NO;
    at = next;
  }
  BOOL stop = NO;
  if (rest.length) for (SKNode *n in at.array) {
    block(n, &stop);
    if (stop) return;
  }
}
- (SKNode *)childNodeWithName:(NSString *)name {
  __block SKNode *found = nil;
  [self enumerateChildNodesWithName:name usingBlock:^(SKNode *n, BOOL *stop) { found = n, *stop = YES; }];
  return found;
}
- (NSArray *)objectForKeyedSubscript:(NSString *)name {
  NSMutableArray *all = [NSMutableArray new];
  [self enumerateChildNodesWithName:name usingBlock:^(SKNode *n, BOOL *stop) { [all addObject:n]; }];
  return all;
}

// ---- Where things are ----
- (CGRect)_apxBounds { return CGRectNull; }
- (CGRect)frame {
  CGRect r = [self _apxBounds];
  return CGRectApplyAffineTransform(CGRectIsNull(r) ? CGRectZero : r, ApxSKLocal(self));
}
- (CGRect)calculateAccumulatedFrame {
  CGRect all = [self _apxBounds];
  for (SKNode *n in _children) {
    CGRect r = [n calculateAccumulatedFrame];
    if (r.size.width || r.size.height) all = CGRectUnion(all, r);
  }
  return CGRectApplyAffineTransform(CGRectIsNull(all) ? CGRectZero : all, ApxSKLocal(self));
}
- (BOOL)intersectsNode:(SKNode *)node {
  CGRect a = CGRectApplyAffineTransform([self calculateAccumulatedFrame], ApxSKToScene(_parent));
  return CGRectIntersectsRect(a, CGRectApplyAffineTransform([node calculateAccumulatedFrame], ApxSKToScene(node.parent)));
}
static CGPoint moved(CGPoint p, SKNode *from, SKNode *to) {
  CGT t = ApxSKToScene(to);
  p = CGPointApplyAffineTransform(p, ApxSKToScene(from));
  return t.a * t.d - t.b * t.c ? CGPointApplyAffineTransform(p, CGAffineTransformInvert(t)) : CGPointZero;
}
- (CGPoint)convertPoint:(CGPoint)p fromNode:(SKNode *)node { return moved(p, node, self); }
- (CGPoint)convertPoint:(CGPoint)p toNode:(SKNode *)node { return moved(p, self, node); }
- (BOOL)containsPoint:(CGPoint)p { return CGRectContainsPoint([self calculateAccumulatedFrame], p); }
- (BOOL)_apxHolds:(CGPoint)p {  // a point in its own coordinates
  CGRect own = [self _apxBounds];
  if (!CGRectIsNull(own)) return CGRectContainsPoint(own, p);
  for (SKNode *n in _children) if (CGRectContainsPoint([n calculateAccumulatedFrame], p)) return YES;
  return NO;
}
// All below that are at the point, the one in front first.
- (NSArray<SKNode *> *)nodesAtPoint:(CGPoint)p {
  NSMutableArray *found = [NSMutableArray new], *heights = [NSMutableArray new];
  below(self, ^(SKNode *n) {
    if ([n _apxHolds:moved(p, self, n)]) {
      CGFloat z = 0;
      for (SKNode *m = n; m && m != self; m = m->_parent) z += m->_zPosition;
      NSUInteger i = 0;
      while (i < found.count && [heights[i] doubleValue] > z) i++;
      [found insertObject:n atIndex:i];
      [heights insertObject:@(z) atIndex:i];
    }
    return YES;
  });
  return found;
}
- (SKNode *)nodeAtPoint:(CGPoint)p {
  NSArray<SKNode *> *all = [self nodesAtPoint:p];
  for (SKNode *n in all) if (!CGRectIsNull([n _apxBounds])) return n;
  return all.firstObject ?: self;
}
- (BOOL)_apxShown {
  for (SKNode *n = self; n; n = n->_parent) if (n->_hidden || n->_alpha <= 0) return NO;
  return YES;
}
- (SKNode *)_apxTouched:(CGPoint)p in:(SKNode *)space {
  for (SKNode *n in [space nodesAtPoint:p]) if (n.userInteractionEnabled && n._apxShown) return n;
  return space;
}

// ---- Drawing ----
- (void)_apxDraw:(CGContextRef)c {}
- (CGRect)_apxReach { return [self _apxBounds]; }
- (BOOL)_apxIsGroup { return NO; }
- (SKBlendMode)_apxBlend { return SKBlendModeAlpha; }

// ---- Actions ----
- (void)_apxRun:(SKAction *)action withKey:(NSString *)key then:(void (^)(void))done {
  if (!action) return;
  if (key) [self removeActionForKey:key];
  ApxRun *r = [[ApxRun alloc] initWith:action];
  r->_key = [key copy], r->_done = [done copy];
  [(_runs ?: (_runs = [NSMutableArray new])) addObject:r];
}
- (void)runAction:(SKAction *)action { [self _apxRun:action withKey:nil then:nil]; }
- (void)runAction:(SKAction *)action completion:(void (^)(void))done { [self _apxRun:action withKey:nil then:done]; }
- (void)runAction:(SKAction *)action withKey:(NSString *)key { [self _apxRun:action withKey:key then:nil]; }
- (SKAction *)actionForKey:(NSString *)key {
  for (ApxRun *r in _runs) if (key && [r->_key isEqual:key]) return r.action;
  return nil;
}
- (BOOL)hasActions { return _runs.count > 0; }
- (void)_apxStop:(ApxRun *)r {
  r->_gone = YES;
  [_runs removeObjectIdenticalTo:r];
  [r stop:self];
}
- (void)removeAllActions { for (ApxRun *r in [_runs copy]) [self _apxStop:r]; }
- (void)removeActionForKey:(NSString *)key { for (ApxRun *r in [_runs copy]) if (key && [r->_key isEqual:key]) [self _apxStop:r]; }
- (void)_apxAct:(double)dt {
  if (_paused) return;
  dt *= _speed;
  if (_runs.count) for (ApxRun *r in [_runs copy]) {
    if (r->_gone) continue;
    if ([r go:dt on:self] < 0) continue;
    [_runs removeObjectIdenticalTo:r];
    if (r->_done && !r->_gone) r->_done();
  }
  if (_children.count) for (SKNode *n in [_children copy]) if (n->_parent == self) [n _apxAct:dt];
}
- (void)_apxTick:(double)dt {}
- (void)_apxFrame:(double)dt {
  if (_paused) return;
  [self _apxTick:dt];
  if (_children.count) for (SKNode *n in [_children copy]) [n _apxFrame:dt];
}
- (NSString *)description {
  return [NSString stringWithFormat:@"<%@> name:'%@' position:{%g, %g} scale:{%.2f, %.2f} rotation:%.2f", self.class, _name, _position.x, _position.y, _xScale, _yScale, _zRotation];
}
@end

@implementation UITouch (SKNodeTouches)
static CGPoint inNode(UITouch *touch, SKNode *node, BOOL before) {
  SKScene *scene = node.scene;
  SKView *view = scene.view;
  if (!view) return CGPointZero;
  CGPoint p = before ? [touch previousLocationInView:view] : [touch locationInView:view];
  return [node convertPoint:[scene convertPointFromView:p] fromNode:scene];
}
- (CGPoint)locationInNode:(SKNode *)node { return inNode(self, node, NO); }
- (CGPoint)previousLocationInNode:(SKNode *)node { return inNode(self, node, YES); }
@end
