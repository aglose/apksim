// States of which one is current; entities made of components.
#import "GameplayKit_Private.h"

@interface GKState ()
@property (nonatomic, weak, readwrite) GKStateMachine *stateMachine;
@end
@implementation GKState
+ (instancetype)state { return [self new]; }
- (BOOL)isValidNextState:(Class)c { return YES; }
- (void)didEnterWithPreviousState:(GKState *)s {}
- (void)updateWithDeltaTime:(NSTimeInterval)t {}
- (void)willExitWithNextState:(GKState *)s {}
@end
@implementation GKStateMachine {
  NSArray<GKState *> *_states;
}
- (instancetype)initWithStates:(NSArray<GKState *> *)states {
  if ((self = [super init])) {
    _states = [states copy];
    for (GKState *s in states) s.stateMachine = self;
  }
  return self;
}
+ (instancetype)stateMachineWithStates:(NSArray<GKState *> *)states { return [[self alloc] initWithStates:states]; }
- (GKState *)stateForClass:(Class)c {
  for (GKState *s in _states) if (s.class == c) return s;
  return nil;
}
- (BOOL)canEnterState:(Class)c { return [self stateForClass:c] && (!_currentState || [_currentState isValidNextState:c]); }
- (BOOL)enterState:(Class)c {
  if (![self canEnterState:c]) return NO;
  GKState *old = _currentState, *next = [self stateForClass:c];
  [old willExitWithNextState:next];
  _currentState = next;
  [next didEnterWithPreviousState:old];
  return YES;
}
- (void)updateWithDeltaTime:(NSTimeInterval)t { [_currentState updateWithDeltaTime:t]; }
@end

@interface GKComponent ()
@property (nonatomic, weak, readwrite) GKEntity *entity;
@end
@implementation GKComponent
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)initWithCoder:(NSCoder *)coder { return [super init]; }
- (void)encodeWithCoder:(NSCoder *)coder {}
- (id)copyWithZone:(NSZone *)zone { return [self.class new]; }
- (void)updateWithDeltaTime:(NSTimeInterval)t {}
- (void)didAddToEntity {}
- (void)willRemoveFromEntity {}
@end
@implementation GKEntity {
  NSMutableArray<GKComponent *> *_components;
}
+ (BOOL)supportsSecureCoding { return YES; }
+ (instancetype)entity { return [self new]; }
- (instancetype)init {
  if ((self = [super init])) _components = [NSMutableArray new];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    NSArray *all = [coder decodeObjectOfClasses:[NSSet setWithObjects:NSArray.class, GKComponent.class, nil] forKey:@"components"];
    for (GKComponent *c in [all isKindOfClass:NSArray.class] ? all : @[]) if ([c isKindOfClass:GKComponent.class]) [self addComponent:c];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_components forKey:@"components"]; }
- (id)copyWithZone:(NSZone *)zone {
  GKEntity *e = [self.class new];
  for (GKComponent *c in _components) [e addComponent:[c copy]];
  return e;
}
- (NSArray *)components { return [_components copy]; }
- (GKComponent *)componentForClass:(Class)c {
  for (GKComponent *k in _components) if (k.class == c) return k;
  for (GKComponent *k in _components) if ([k isKindOfClass:c]) return k;  // UNDOCUMENTED: one of a subclass will do
  return nil;
}
- (void)addComponent:(GKComponent *)c {
  if (!c || c.entity == self) return;
  for (GKComponent *k in self.components) if (k.class == c.class) [self _apxDrop:k];
  if (c.entity) [c.entity _apxDrop:c];
  [_components addObject:c];
  c.entity = self;
  [c didAddToEntity];
}
- (void)_apxDrop:(GKComponent *)c {
  [c willRemoveFromEntity];
  [_components removeObjectIdenticalTo:c];
  c.entity = nil;
}
- (void)removeComponentForClass:(Class)c { for (GKComponent *k in self.components) if (k.class == c) [self _apxDrop:k]; }
- (void)updateWithDeltaTime:(NSTimeInterval)t { for (GKComponent *c in self.components) [c updateWithDeltaTime:t]; }
@end
@implementation GKComponentSystem {
  NSMutableArray<GKComponent *> *_all;
}
- (instancetype)initWithComponentClass:(Class)c {
  if ((self = [super init])) _componentClass = c, _all = [NSMutableArray new];
  return self;
}
- (instancetype)init { return [self initWithComponentClass:GKComponent.class]; }
- (NSArray *)components { return [_all copy]; }
- (void)addComponent:(GKComponent *)c {
  if (![c isKindOfClass:_componentClass]) [NSException raise:NSInvalidArgumentException format:@"%@ is no %@", c, _componentClass];
  if ([_all indexOfObjectIdenticalTo:c] == NSNotFound) [_all addObject:c];
}
- (void)removeComponent:(GKComponent *)c { [_all removeObjectIdenticalTo:c]; }
- (void)addComponentWithEntity:(GKEntity *)e { for (GKComponent *c in e.components) if ([c isKindOfClass:_componentClass]) [self addComponent:c]; }
- (void)removeComponentWithEntity:(GKEntity *)e { for (GKComponent *c in e.components) if ([c isKindOfClass:_componentClass]) [self removeComponent:c]; }
- (void)updateWithDeltaTime:(NSTimeInterval)t { for (GKComponent *c in self.components) [c updateWithDeltaTime:t]; }
- (id)objectAtIndexedSubscript:(NSUInteger)i { return _all[i]; }
- (NSUInteger)countByEnumeratingWithState:(NSFastEnumerationState *)s objects:(__unsafe_unretained id *)o count:(NSUInteger)n { return [_all countByEnumeratingWithState:s objects:o count:n]; }
- (Class)classForGenericArgumentAtIndex:(NSUInteger)i { return _componentClass; }
@end

// Nodes of SpriteKit and SceneKit are of frameworks that this one is not linked with: only what is used of them.
@protocol ApxSprite
@property(nonatomic) CGPoint position;
@property(nonatomic) CGFloat zRotation;
@end
@protocol ApxModel
@property(nonatomic) vector_float3 simdPosition;
@property(nonatomic) simd_quatf simdOrientation;
@end
@implementation GKSKNodeComponent
- (instancetype)initWithNode:(SKNode *)node {
  if ((self = [super init])) self.node = node;
  return self;
}
+ (instancetype)componentWithNode:(SKNode *)node { return [[self alloc] initWithNode:node]; }
- (void)_apxTell:(id)entity { [(id)_node setValue:entity forKey:@"entity"]; }  // the node's side of it
- (void)setNode:(SKNode *)node {
  [self _apxTell:nil];
  _node = node;
  [self _apxTell:self.entity];
}
- (void)didAddToEntity { [self _apxTell:self.entity]; }
- (void)willRemoveFromEntity { [self _apxTell:nil]; }
// As its delegate it keeps an agent and the sprite together. UNDOCUMENTED: that what the app does to the sprite moves the agent as well.
- (void)agentWillUpdate:(GKAgent2D *)a {
  if (!_node || ![a isKindOfClass:GKAgent2D.class]) return;
  CGPoint p = ((id<ApxSprite>)_node).position;
  a.position = (vector_float2){p.x, p.y}, a.rotation = ((id<ApxSprite>)_node).zRotation;
}
- (void)agentDidUpdate:(GKAgent2D *)a {
  if (!_node || ![a isKindOfClass:GKAgent2D.class]) return;
  ((id<ApxSprite>)_node).position = CGPointMake(a.position.x, a.position.y), ((id<ApxSprite>)_node).zRotation = a.rotation;
}
@end
@implementation GKSCNNodeComponent
- (instancetype)initWithNode:(SCNNode *)node {
  if ((self = [super init])) _node = node;
  return self;
}
+ (instancetype)componentWithNode:(SCNNode *)node { return [[self alloc] initWithNode:node]; }
- (void)didAddToEntity { [(id)_node setValue:self.entity forKey:@"entity"]; }
- (void)willRemoveFromEntity { [(id)_node setValue:nil forKey:@"entity"]; }
- (void)agentWillUpdate:(GKAgent3D *)a {
  if (!_node || ![a isKindOfClass:GKAgent3D.class]) return;
  a.position = ((id<ApxModel>)_node).simdPosition, a.rotation = simd_matrix3x3(((id<ApxModel>)_node).simdOrientation);
}
- (void)agentDidUpdate:(GKAgent3D *)a {
  if (!_node || ![a isKindOfClass:GKAgent3D.class]) return;
  ((id<ApxModel>)_node).simdPosition = a.position, ((id<ApxModel>)_node).simdOrientation = simd_quaternion(a.rotation);
}
@end

// What a file of the scene editor would hold. Such files are not read; an app may fill one itself.
@implementation GKScene {
  NSMutableArray<GKEntity *> *_entities;
  NSMutableDictionary<NSString *, GKGraph *> *_graphs;
}
+ (BOOL)supportsSecureCoding { return YES; }
- (instancetype)init {
  if ((self = [super init])) _entities = [NSMutableArray new], _graphs = [NSMutableDictionary new];
  return self;
}
+ (instancetype)sceneWithFileNamed:(NSString *)name {
  apx_gap("GameplayKit: files of Xcode's scene editor (.sks) are not read");
  return nil;
}
+ (instancetype)sceneWithFileNamed:(NSString *)name rootNode:(id<GKSceneRootNodeType>)node { return [self sceneWithFileNamed:name]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [self init])) {
    NSSet *kinds = [NSSet setWithObjects:NSArray.class, NSDictionary.class, NSString.class, GKEntity.class, GKGraph.class, nil];
    for (GKEntity *e in [coder decodeObjectOfClasses:kinds forKey:@"entities"]) [self addEntity:e];
    [_graphs addEntriesFromDictionary:[coder decodeObjectOfClasses:kinds forKey:@"graphs"] ?: @{}];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder { [coder encodeObject:_entities forKey:@"entities"], [coder encodeObject:_graphs forKey:@"graphs"]; }
- (id)copyWithZone:(NSZone *)zone {
  GKScene *s = [self.class new];
  for (GKEntity *e in _entities) [s addEntity:[e copy]];
  [s->_graphs addEntriesFromDictionary:_graphs];
  s.rootNode = _rootNode;
  return s;
}
- (NSArray *)entities { return [_entities copy]; }
- (NSDictionary *)graphs { return [_graphs copy]; }
- (void)addEntity:(GKEntity *)e { [_entities addObject:e]; }
- (void)removeEntity:(GKEntity *)e { [_entities removeObjectIdenticalTo:e]; }
- (void)addGraph:(GKGraph *)g name:(NSString *)name { _graphs[name] = g; }
- (void)removeGraph:(NSString *)name { [_graphs removeObjectForKey:name]; }
@end
