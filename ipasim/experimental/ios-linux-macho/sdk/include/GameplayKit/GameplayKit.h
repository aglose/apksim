// The parts of a game that are not its pictures: chance, states, entities, ways through a graph, rules, noise, players that think.
// Not here: GKMeshGraph, agents and components in three dimensions, and files made by Xcode's editor.
#ifndef APX_GAMEPLAYKIT_H
#define APX_GAMEPLAYKIT_H
#import <UIKit/UIKit.h>
#import <simd/simd.h>
NS_ASSUME_NONNULL_BEGIN
typedef __attribute__((__ext_vector_type__(2))) float vector_float2;
typedef __attribute__((__ext_vector_type__(3))) float vector_float3;
typedef __attribute__((__ext_vector_type__(2))) int vector_int2;
typedef __attribute__((__ext_vector_type__(2))) double vector_double2;
typedef __attribute__((__ext_vector_type__(3))) double vector_double3;
typedef struct GKQuad { vector_float2 quadMin; vector_float2 quadMax; } GKQuad;
typedef struct GKBox { vector_float3 boxMin; vector_float3 boxMax; } GKBox;
typedef NS_ENUM(NSInteger, GKRTreeSplitStrategy) { GKRTreeSplitStrategyHalve, GKRTreeSplitStrategyLinear, GKRTreeSplitStrategyQuadratic, GKRTreeSplitStrategyReduceOverlap };
// UNDOCUMENTED: the numbers.
static const NSInteger GKGameModelMaxScore = 1 << 24;
static const NSInteger GKGameModelMinScore = -(1 << 24);
@class SKNode, SCNNode, GKARC4RandomSource, GKAgent, GKAgent2D, GKBehavior, GKBillowNoiseSource, GKCheckerboardNoiseSource, GKCircleObstacle, GKCoherentNoiseSource, GKComponent, GKComponentSystem, GKCompositeBehavior, GKConstantNoiseSource, GKCylindersNoiseSource, GKDecisionNode, GKDecisionTree, GKEntity, GKGaussianDistribution, GKGoal, GKGraph, GKGraphNode, GKGraphNode2D, GKGraphNode3D, GKGridGraph, GKGridGraphNode, GKLinearCongruentialRandomSource, GKMersenneTwisterRandomSource, GKMinmaxStrategist, GKMonteCarloStrategist, GKNSPredicateRule, GKNoise, GKNoiseMap, GKNoiseSource, GKObstacle, GKObstacleGraph, GKOctree, GKOctreeNode, GKPath, GKPerlinNoiseSource, GKPolygonObstacle, GKQuadtree, GKQuadtreeNode, GKRTree, GKRandomDistribution, GKRandomSource, GKRidgedNoiseSource, GKRule, GKRuleSystem, GKSKNodeComponent, GKScene, GKShuffledDistribution, GKSphereObstacle, GKSpheresNoiseSource, GKState, GKStateMachine, GKVoronoiNoiseSource;
@protocol GKGameModel, GKGameModelPlayer, GKGameModelUpdate, GKRandom;

@protocol GKStrategist <NSObject>
@property(nonatomic, strong, nullable) id<GKGameModel> gameModel;
@property(nonatomic, strong, nullable) id<GKRandom> randomSource;
- (nullable id<GKGameModelUpdate>)bestMoveForActivePlayer NS_SWIFT_NAME(bestMoveForActivePlayer());
@end

@protocol GKGameModel <NSObject, NSCopying>
@property(nonatomic, readonly, nullable) NSArray<id<GKGameModelPlayer>> *players;
@property(nonatomic, readonly, nullable) id<GKGameModelPlayer> activePlayer;
- (nullable NSArray<id<GKGameModelUpdate>> *)gameModelUpdatesForPlayer:(id<GKGameModelPlayer>)player NS_SWIFT_NAME(gameModelUpdates(for:));
- (void)applyGameModelUpdate:(id<GKGameModelUpdate>)gameModelUpdate NS_SWIFT_NAME(apply(_:));
- (void)setGameModel:(id<GKGameModel>)gameModel NS_SWIFT_NAME(setGameModel(_:));
@optional
- (NSInteger)scoreForPlayer:(id<GKGameModelPlayer>)player NS_SWIFT_NAME(score(for:));
- (BOOL)isLossForPlayer:(id<GKGameModelPlayer>)player NS_SWIFT_NAME(isLoss(for:));
- (BOOL)isWinForPlayer:(id<GKGameModelPlayer>)player NS_SWIFT_NAME(isWin(for:));
- (void)unapplyGameModelUpdate:(id<GKGameModelUpdate>)gameModelUpdate NS_SWIFT_NAME(unapplyGameModelUpdate(_:));
@end

@protocol GKGameModelPlayer <NSObject>
@property(nonatomic, readonly) NSInteger playerId;
@end

@protocol GKGameModelUpdate <NSObject>
@property(nonatomic, assign) NSInteger value;
@end

@protocol GKRandom
- (NSInteger)nextInt NS_SWIFT_NAME(nextInt());
- (NSUInteger)nextIntWithUpperBound:(NSUInteger)upperBound NS_SWIFT_NAME(nextInt(upperBound:));
- (float)nextUniform NS_SWIFT_NAME(nextUniform());
- (BOOL)nextBool NS_SWIFT_NAME(nextBool());
@end

@protocol GKAgentDelegate <NSObject>
@optional
- (void)agentWillUpdate:(GKAgent *)agent NS_SWIFT_NAME(agentWillUpdate(_:));
- (void)agentDidUpdate:(GKAgent *)agent NS_SWIFT_NAME(agentDidUpdate(_:));
@end

@protocol GKSceneRootNodeType <NSObject>

@end

@interface GKEntity : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)entity;
@property(nonatomic, strong, readonly) NSArray<GKComponent *> *components;
- (nullable GKComponent *)componentForClass:(Class)componentClass;
- (void)addComponent:(GKComponent *)component NS_SWIFT_NAME(addComponent(_:));
- (void)removeComponentForClass:(Class)componentClass;
- (void)updateWithDeltaTime:(NSTimeInterval)seconds NS_SWIFT_NAME(update(deltaTime:));
@end

@interface GKComponent : NSObject <NSCopying, NSSecureCoding>
- (void)updateWithDeltaTime:(NSTimeInterval)seconds NS_SWIFT_NAME(update(deltaTime:));
@property(nonatomic, weak, readonly, nullable) GKEntity *entity;
- (void)didAddToEntity NS_SWIFT_NAME(didAddToEntity());
- (void)willRemoveFromEntity NS_SWIFT_NAME(willRemoveFromEntity());
@end

@interface GKComponentSystem<__covariant ComponentType : GKComponent *> : NSObject <NSFastEnumeration>
- (instancetype)initWithComponentClass:(Class)cls NS_SWIFT_NAME(init(componentClass:));
@property(nonatomic, readonly) Class componentClass;
@property(nonatomic, strong, readonly) NSArray<ComponentType> *components;
- (void)addComponent:(ComponentType)component NS_SWIFT_NAME(addComponent(_:));
- (void)addComponentWithEntity:(GKEntity *)entity NS_SWIFT_NAME(addComponent(foundIn:));
- (void)removeComponent:(ComponentType)component NS_SWIFT_NAME(removeComponent(_:));
- (void)removeComponentWithEntity:(GKEntity *)entity NS_SWIFT_NAME(removeComponent(foundIn:));
- (void)updateWithDeltaTime:(NSTimeInterval)seconds NS_SWIFT_NAME(update(deltaTime:));
- (ComponentType)objectAtIndexedSubscript:(NSUInteger)idx NS_SWIFT_NAME(subscript(_:));
- (Class)classForGenericArgumentAtIndex:(NSUInteger)index NS_SWIFT_NAME(classForGenericArgument(at:));
@end

@interface GKState : NSObject
+ (instancetype)state;
@property(nonatomic, weak, readonly, nullable) GKStateMachine *stateMachine;
- (BOOL)isValidNextState:(Class)stateClass NS_SWIFT_NAME(isValidNextState(_:));
- (void)didEnterWithPreviousState:(nullable GKState *)previousState NS_SWIFT_NAME(didEnter(from:));
- (void)updateWithDeltaTime:(NSTimeInterval)seconds NS_SWIFT_NAME(update(deltaTime:));
- (void)willExitWithNextState:(GKState *)nextState NS_SWIFT_NAME(willExit(to:));
@end

@interface GKStateMachine : NSObject
- (instancetype)initWithStates:(NSArray<GKState *> *)states NS_SWIFT_NAME(init(states:));
+ (instancetype)stateMachineWithStates:(NSArray<GKState *> *)states;
@property(nonatomic, readonly, nullable) GKState *currentState;
- (BOOL)canEnterState:(Class)stateClass NS_SWIFT_NAME(canEnterState(_:));
- (BOOL)enterState:(Class)stateClass NS_SWIFT_NAME(enter(_:));
- (nullable __kindof GKState *)stateForClass:(Class)stateClass;
- (void)updateWithDeltaTime:(NSTimeInterval)sec NS_SWIFT_NAME(update(deltaTime:));
@end

@interface GKQuadtree<__covariant ElementType : NSObject *> : NSObject
- (instancetype)initWithBoundingQuad:(GKQuad)quad minimumCellSize:(float)minCellSize NS_SWIFT_NAME(init(boundingQuad:minimumCellSize:));
+ (instancetype)quadtreeWithBoundingQuad:(GKQuad)quad minimumCellSize:(float)minCellSize;
- (GKQuadtreeNode *)addElement:(ElementType)element withPoint:(vector_float2)point NS_SWIFT_NAME(add(_:at:));
- (GKQuadtreeNode *)addElement:(ElementType)element withQuad:(GKQuad)quad NS_SWIFT_NAME(add(_:in:));
- (BOOL)removeElement:(ElementType)data withNode:(GKQuadtreeNode *)node NS_SWIFT_NAME(remove(_:using:));
- (BOOL)removeElement:(ElementType)element NS_SWIFT_NAME(remove(_:));
- (NSArray<ElementType> *)elementsAtPoint:(vector_float2)point NS_SWIFT_NAME(elements(at:));
- (NSArray<ElementType> *)elementsInQuad:(GKQuad)quad NS_SWIFT_NAME(elements(in:));
@end

@interface GKQuadtreeNode : NSObject
@property(nonatomic, readonly) GKQuad quad;
@end

@interface GKOctree<__covariant ElementType : NSObject *> : NSObject
- (instancetype)initWithBoundingBox:(GKBox)box minimumCellSize:(float)minCellSize NS_SWIFT_NAME(init(boundingBox:minimumCellSize:));
+ (instancetype)octreeWithBoundingBox:(GKBox)box minimumCellSize:(float)minCellSize;
- (GKOctreeNode *)addElement:(ElementType)element withPoint:(vector_float3)point NS_SWIFT_NAME(add(_:at:));
- (GKOctreeNode *)addElement:(ElementType)element withBox:(GKBox)box NS_SWIFT_NAME(add(_:in:));
- (BOOL)removeElement:(ElementType)element withNode:(GKOctreeNode *)node NS_SWIFT_NAME(remove(_:using:));
- (BOOL)removeElement:(ElementType)element NS_SWIFT_NAME(remove(_:));
- (NSArray<ElementType> *)elementsAtPoint:(vector_float3)point NS_SWIFT_NAME(elements(at:));
- (NSArray<ElementType> *)elementsInBox:(GKBox)box NS_SWIFT_NAME(elements(in:));
@end

@interface GKOctreeNode : NSObject
@property(nonatomic, readonly) GKBox box;
@end

@interface GKRTree<__covariant ElementType : NSObject *> : NSObject
- (instancetype)initWithMaxNumberOfChildren:(NSUInteger)maxNumberOfChildren NS_SWIFT_NAME(init(maxNumberOfChildren:));
+ (instancetype)treeWithMaxNumberOfChildren:(NSUInteger)maxNumberOfChildren;
- (void)addElement:(ElementType)element boundingRectMin:(vector_float2)boundingRectMin boundingRectMax:(vector_float2)boundingRectMax splitStrategy:(GKRTreeSplitStrategy)splitStrategy NS_SWIFT_NAME(addElement(_:boundingRectMin:boundingRectMax:splitStrategy:));
- (void)removeElement:(ElementType)element boundingRectMin:(vector_float2)boundingRectMin boundingRectMax:(vector_float2)boundingRectMax NS_SWIFT_NAME(removeElement(_:boundingRectMin:boundingRectMax:));
- (NSArray<ElementType> *)elementsInBoundingRectMin:(vector_float2)rectMin rectMax:(vector_float2)rectMax NS_SWIFT_NAME(elements(inBoundingRectMin:rectMax:));
@property NSUInteger queryReserve;
@end

@interface GKMinmaxStrategist : NSObject <GKStrategist>
@property(nonatomic, assign) NSInteger maxLookAheadDepth;
- (nullable id<GKGameModelUpdate>)bestMoveForPlayer:(id<GKGameModelPlayer>)player NS_SWIFT_NAME(bestMove(for:));
- (nullable id<GKGameModelUpdate>)randomMoveForPlayer:(id<GKGameModelPlayer>)player fromNumberOfBestMoves:(NSInteger)numMovesToConsider NS_SWIFT_NAME(randomMove(for:fromNumberOfBestMoves:));
@end

@interface GKMonteCarloStrategist : NSObject <GKStrategist>
@property(nonatomic, assign) NSUInteger budget;
@property(nonatomic, assign) NSUInteger explorationParameter;
@end

@interface GKDecisionTree : NSObject <NSSecureCoding>
- (instancetype)initWithAttribute:(id<NSObject>)attribute NS_SWIFT_NAME(init(attribute:));
@property(nonatomic, readonly, nullable) GKDecisionNode *rootNode;
- (instancetype)initWithExamples:(NSArray<NSArray<id<NSObject>> *> *)examples actions:(NSArray<id<NSObject>> *)actions attributes:(NSArray<id<NSObject>> *)attributes NS_SWIFT_NAME(init(examples:actions:attributes:));
- (nullable id<NSObject>)findActionForAnswers:(NSDictionary<id<NSObject>,id<NSObject>> *)answers NS_SWIFT_NAME(findAction(forAnswers:));
@property(nonatomic, copy, nullable) GKRandomSource *randomSource;
- (instancetype)initWithURL:(NSURL *)url error:(NSError **)error NS_SWIFT_NAME(init(url:error:));
- (BOOL)exportToURL:(NSURL *)url error:(NSError **)error NS_SWIFT_NAME(export(to:error:));
@end

@interface GKDecisionNode : NSObject
- (instancetype)createBranchWithValue:(NSNumber *)value attribute:(id<NSObject>)attribute NS_SWIFT_NAME(createBranch(value:attribute:));
- (instancetype)createBranchWithPredicate:(NSPredicate *)predicate attribute:(id<NSObject>)attribute NS_SWIFT_NAME(createBranch(predicate:attribute:));
- (instancetype)createBranchWithWeight:(NSInteger)weight attribute:(id<NSObject>)attribute NS_SWIFT_NAME(createBranch(weight:attribute:));
@end

@interface GKGraph : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithNodes:(NSArray<GKGraphNode *> *)nodes NS_SWIFT_NAME(init(_:));
+ (instancetype)graphWithNodes:(NSArray<GKGraphNode *> *)nodes;
- (void)addNodes:(NSArray<GKGraphNode *> *)nodes NS_SWIFT_NAME(add(_:));
- (void)connectNodeToLowestCostNode:(GKGraphNode *)node bidirectional:(BOOL)bidirectional NS_SWIFT_NAME(connectToLowestCostNode(node:bidirectional:));
- (void)removeNodes:(NSArray<GKGraphNode *> *)nodes NS_SWIFT_NAME(remove(_:));
@property(nonatomic, readonly, nullable) NSArray<GKGraphNode *> *nodes;
- (NSArray<__kindof GKGraphNode *> *)findPathFromNode:(GKGraphNode *)startNode toNode:(GKGraphNode *)endNode NS_SWIFT_NAME(findPath(from:to:));
@end

@interface GKObstacleGraph<NodeType : GKGraphNode2D *> : GKGraph
- (instancetype)initWithObstacles:(NSArray<GKPolygonObstacle *> *)obstacles bufferRadius:(float)bufferRadius nodeClass:(Class)nodeClass NS_SWIFT_NAME(init(obstacles:bufferRadius:nodeClass:));
+ (instancetype)graphWithObstacles:(NSArray<GKPolygonObstacle *> *)obstacles bufferRadius:(float)bufferRadius nodeClass:(Class)nodeClass;
- (instancetype)initWithObstacles:(NSArray<GKPolygonObstacle *> *)obstacles bufferRadius:(float)bufferRadius NS_SWIFT_NAME(init(obstacles:bufferRadius:));
+ (instancetype)graphWithObstacles:(NSArray<GKPolygonObstacle *> *)obstacles bufferRadius:(float)bufferRadius;
@property(nonatomic, readonly, nonnull) NSArray<GKPolygonObstacle *> *obstacles;
- (void)addObstacles:(NSArray<GKPolygonObstacle *> *)obstacles NS_SWIFT_NAME(addObstacles(_:));
- (void)removeObstacles:(NSArray<GKPolygonObstacle *> *)obstacles NS_SWIFT_NAME(removeObstacles(_:));
- (void)removeAllObstacles NS_SWIFT_NAME(removeAllObstacles());
- (NSArray<GKGraphNode2D *> *)nodesForObstacle:(GKPolygonObstacle *)obstacle NS_SWIFT_NAME(nodes(for:));
- (void)connectNodeUsingObstacles:(NodeType)node NS_SWIFT_NAME(connectUsingObstacles(node:));
- (void)connectNodeUsingObstacles:(NodeType)node ignoringObstacles:(NSArray<GKPolygonObstacle *> *)obstaclesToIgnore NS_SWIFT_NAME(connectUsingObstacles(node:ignoring:));
- (void)connectNodeUsingObstacles:(NodeType)node ignoringBufferRadiusOfObstacles:(NSArray<GKPolygonObstacle *> *)obstaclesBufferRadiusToIgnore NS_SWIFT_NAME(connectUsingObstacles(node:ignoringBufferRadiusOf:));
@property(nonatomic, readonly) float bufferRadius;
- (void)lockConnectionFromNode:(NodeType)startNode toNode:(NodeType)endNode NS_SWIFT_NAME(lockConnection(from:to:));
- (void)unlockConnectionFromNode:(NodeType)startNode toNode:(NodeType)endNode NS_SWIFT_NAME(unlockConnection(from:to:));
- (BOOL)isConnectionLockedFromNode:(NodeType)startNode toNode:(NodeType)endNode NS_SWIFT_NAME(isConnectionLocked(from:to:));
- (Class)classForGenericArgumentAtIndex:(NSUInteger)index NS_SWIFT_NAME(classForGenericArgument(at:));
@end

typedef struct GKTriangle {
  vector_float3 points[3];
} GKTriangle;
typedef NS_OPTIONS(NSUInteger, GKMeshGraphTriangulationMode) {  // UNDOCUMENTED: the bits
  GKMeshGraphTriangulationModeVertices = 1 << 0,
  GKMeshGraphTriangulationModeCenters = 1 << 1,
  GKMeshGraphTriangulationModeEdgeMidpoints = 1 << 2,
};
@interface GKMeshGraph<NodeType : GKGraphNode2D *> : GKGraph
- (instancetype)initWithBufferRadius:(float)bufferRadius minCoordinate:(vector_float2)min maxCoordinate:(vector_float2)max nodeClass:(Class)nodeClass NS_SWIFT_NAME(init(bufferRadius:minCoordinate:maxCoordinate:nodeClass:));
+ (instancetype)graphWithBufferRadius:(float)bufferRadius minCoordinate:(vector_float2)min maxCoordinate:(vector_float2)max nodeClass:(Class)nodeClass;
- (instancetype)initWithBufferRadius:(float)bufferRadius minCoordinate:(vector_float2)min maxCoordinate:(vector_float2)max NS_SWIFT_NAME(init(bufferRadius:minCoordinate:maxCoordinate:));
+ (instancetype)graphWithBufferRadius:(float)bufferRadius minCoordinate:(vector_float2)min maxCoordinate:(vector_float2)max;
@property(nonatomic, readonly, nonnull) NSArray<GKPolygonObstacle *> *obstacles;
@property(nonatomic, readonly) float bufferRadius;
@property(nonatomic) GKMeshGraphTriangulationMode triangulationMode;
@property(nonatomic, readonly) NSUInteger triangleCount;
- (void)addObstacles:(NSArray<GKPolygonObstacle *> *)obstacles NS_SWIFT_NAME(addObstacles(_:));
- (void)removeObstacles:(NSArray<GKPolygonObstacle *> *)obstacles NS_SWIFT_NAME(removeObstacles(_:));
- (void)connectNodeUsingObstacles:(NodeType)node NS_SWIFT_NAME(connectUsingObstacles(node:));
- (void)triangulate NS_SWIFT_NAME(triangulate());
- (GKTriangle)triangleAtIndex:(NSUInteger)index NS_SWIFT_NAME(triangle(at:));
- (Class)classForGenericArgumentAtIndex:(NSUInteger)index NS_SWIFT_NAME(classForGenericArgument(at:));
@end

@interface GKGridGraph<NodeType : GKGridGraphNode *> : GKGraph
- (instancetype)initFromGridStartingAt:(vector_int2)position width:(int)width height:(int)height diagonalsAllowed:(BOOL)diagonalsAllowed nodeClass:(Class)nodeClass NS_SWIFT_NAME(init(fromGridStartingAt:width:height:diagonalsAllowed:nodeClass:));
+ (instancetype)graphFromGridStartingAt:(vector_int2)position width:(int)width height:(int)height diagonalsAllowed:(BOOL)diagonalsAllowed nodeClass:(Class)nodeClass;
- (instancetype)initFromGridStartingAt:(vector_int2)position width:(int)width height:(int)height diagonalsAllowed:(BOOL)diagonalsAllowed NS_SWIFT_NAME(init(fromGridStartingAt:width:height:diagonalsAllowed:));
+ (instancetype)graphFromGridStartingAt:(vector_int2)position width:(int)width height:(int)height diagonalsAllowed:(BOOL)diagonalsAllowed;
- (nullable NodeType)nodeAtGridPosition:(vector_int2)position NS_SWIFT_NAME(node(atGridPosition:));
- (void)connectNodeToAdjacentNodes:(GKGridGraphNode *)node NS_SWIFT_NAME(connectToAdjacentNodes(node:));
@property(nonatomic, readonly) BOOL diagonalsAllowed;
@property(nonatomic, readonly) vector_int2 gridOrigin;
@property(nonatomic, readonly) NSUInteger gridWidth;
@property(nonatomic, readonly) NSUInteger gridHeight;
- (Class)classForGenericArgumentAtIndex:(NSUInteger)index NS_SWIFT_NAME(classForGenericArgument(at:));
@end

@interface GKGraphNode : NSObject <NSSecureCoding>
@property(nonatomic, readonly) NSArray<GKGraphNode *> *connectedNodes;
- (void)addConnectionsToNodes:(NSArray<GKGraphNode *> *)nodes bidirectional:(BOOL)bidirectional NS_SWIFT_NAME(addConnections(to:bidirectional:));
- (void)removeConnectionsToNodes:(NSArray<GKGraphNode *> *)nodes bidirectional:(BOOL)bidirectional NS_SWIFT_NAME(removeConnections(to:bidirectional:));
- (float)costToNode:(GKGraphNode *)node NS_SWIFT_NAME(cost(to:));
- (float)estimatedCostToNode:(GKGraphNode *)node NS_SWIFT_NAME(estimatedCost(to:));
- (NSArray<__kindof GKGraphNode *> *)findPathToNode:(GKGraphNode *)goalNode NS_SWIFT_NAME(findPath(to:));
- (NSArray<__kindof GKGraphNode *> *)findPathFromNode:(GKGraphNode *)startNode NS_SWIFT_NAME(findPath(from:));
@end

@interface GKGraphNode2D : GKGraphNode
- (instancetype)initWithPoint:(vector_float2)point NS_SWIFT_NAME(init(point:));
+ (instancetype)nodeWithPoint:(vector_float2)point NS_SWIFT_NAME(node(withPoint:));
@property(nonatomic) vector_float2 position;
@end

@interface GKGraphNode3D : GKGraphNode
- (instancetype)initWithPoint:(vector_float3)point NS_SWIFT_NAME(init(point:));
+ (instancetype)nodeWithPoint:(vector_float3)point NS_SWIFT_NAME(node(withPoint:));
@property(nonatomic) vector_float3 position;
@end

@interface GKGridGraphNode : GKGraphNode
- (instancetype)initWithGridPosition:(vector_int2)gridPosition NS_SWIFT_NAME(init(gridPosition:));
+ (instancetype)nodeWithGridPosition:(vector_int2)gridPosition;
@property(nonatomic, readonly) vector_int2 gridPosition;
@end

@interface GKPath : NSObject
- (instancetype)initWithPoints:(vector_float2 *)points count:(size_t)count radius:(float)radius cyclical:(BOOL)cyclical;
+ (instancetype)pathWithPoints:(vector_float2 *)points count:(size_t)count radius:(float)radius cyclical:(BOOL)cyclical;
- (instancetype)initWithFloat3Points:(vector_float3 *)points count:(size_t)count radius:(float)radius cyclical:(BOOL)cyclical;
+ (instancetype)pathWithFloat3Points:(vector_float3 *)points count:(size_t)count radius:(float)radius cyclical:(BOOL)cyclical;
- (instancetype)initWithGraphNodes:(NSArray<GKGraphNode *> *)graphNodes radius:(float)radius NS_SWIFT_NAME(init(graphNodes:radius:));
+ (instancetype)pathWithGraphNodes:(NSArray<GKGraphNode *> *)graphNodes radius:(float)radius;
@property(nonatomic, assign) float radius;
@property(nonatomic, assign, getter=isCyclical) BOOL cyclical;
@property(readonly) NSUInteger numPoints;
- (vector_float2)float2AtIndex:(NSUInteger)index NS_SWIFT_NAME(float2(at:));
- (vector_float3)float3AtIndex:(NSUInteger)index NS_SWIFT_NAME(float3(at:));
- (vector_float2)pointAtIndex:(NSUInteger)index NS_SWIFT_NAME(point(at:));
@end

@interface GKObstacle : NSObject

@end

@interface GKCircleObstacle : GKObstacle
- (instancetype)initWithRadius:(float)radius NS_SWIFT_NAME(init(radius:));
+ (instancetype)obstacleWithRadius:(float)radius;
@property(nonatomic, assign) vector_float2 position;
@property(nonatomic, assign) float radius;
@end

@interface GKSphereObstacle : GKObstacle
- (instancetype)initWithRadius:(float)radius NS_SWIFT_NAME(init(radius:));
+ (instancetype)obstacleWithRadius:(float)radius;
@property(nonatomic, assign) vector_float3 position;
@property(nonatomic, assign) float radius;
@end

@interface GKPolygonObstacle : GKObstacle <NSSecureCoding>
- (instancetype)initWithPoints:(vector_float2 *)points count:(size_t)numPoints;
+ (instancetype)obstacleWithPoints:(vector_float2 *)points count:(size_t)numPoints;
@property(nonatomic, readonly) NSUInteger vertexCount;
- (vector_float2)vertexAtIndex:(NSUInteger)index NS_SWIFT_NAME(vertex(at:));
@end

@interface GKRandomSource : NSObject <GKRandom, NSSecureCoding, NSCopying>
- (NSArray *)arrayByShufflingObjectsInArray:(NSArray *)array NS_SWIFT_NAME(arrayByShufflingObjects(in:));
+ (GKRandomSource *)sharedRandom NS_SWIFT_NAME(sharedRandom());
@end

@interface GKARC4RandomSource : GKRandomSource
- (instancetype)initWithSeed:(NSData *)seed NS_SWIFT_NAME(init(seed:));
@property(nonatomic, copy) NSData *seed;
- (void)dropValuesWithCount:(NSUInteger)count NS_SWIFT_NAME(dropValues(_:));
@end

@interface GKLinearCongruentialRandomSource : GKRandomSource
- (instancetype)initWithSeed:(uint64_t)seed NS_SWIFT_NAME(init(seed:));
@property(nonatomic, assign) uint64_t seed;
@end

@interface GKMersenneTwisterRandomSource : GKRandomSource
- (instancetype)initWithSeed:(uint64_t)seed NS_SWIFT_NAME(init(seed:));
@property(nonatomic, assign) uint64_t seed;
@end

@interface GKRandomDistribution : NSObject <GKRandom>
- (instancetype)initWithRandomSource:(id<GKRandom>)source lowestValue:(NSInteger)lowestInclusive highestValue:(NSInteger)highestInclusive NS_SWIFT_NAME(init(randomSource:lowestValue:highestValue:));
+ (instancetype)distributionWithLowestValue:(NSInteger)lowestInclusive highestValue:(NSInteger)highestInclusive NS_SWIFT_NAME(init(lowestValue:highestValue:));
+ (instancetype)d6 NS_SWIFT_NAME(d6());
+ (instancetype)d20 NS_SWIFT_NAME(d20());
+ (instancetype)distributionForDieWithSideCount:(NSInteger)sideCount NS_SWIFT_NAME(init(forDieWithSideCount:));
- (NSInteger)nextInt NS_SWIFT_NAME(nextInt());
- (NSUInteger)nextIntWithUpperBound:(NSUInteger)upperBound NS_SWIFT_NAME(nextInt(upperBound:));
- (float)nextUniform NS_SWIFT_NAME(nextUniform());
- (BOOL)nextBool NS_SWIFT_NAME(nextBool());
@property(nonatomic, assign, readonly) NSInteger lowestValue;
@property(nonatomic, assign, readonly) NSInteger highestValue;
@property(nonatomic, assign, readonly) NSUInteger numberOfPossibleOutcomes;
@end

@interface GKGaussianDistribution : GKRandomDistribution
- (instancetype)initWithRandomSource:(id<GKRandom>)source lowestValue:(NSInteger)lowestInclusive highestValue:(NSInteger)highestInclusive NS_SWIFT_NAME(init(randomSource:lowestValue:highestValue:));
- (instancetype)initWithRandomSource:(id<GKRandom>)source mean:(float)mean deviation:(float)deviation NS_SWIFT_NAME(init(randomSource:mean:deviation:));
@property(nonatomic, assign, readonly) float mean;
@property(nonatomic, assign, readonly) float deviation;
@end

@interface GKShuffledDistribution : GKRandomDistribution

@end

@interface GKRule : NSObject
+ (instancetype)ruleWithPredicate:(NSPredicate *)predicate assertingFact:(id<NSObject>)fact grade:(float)grade NS_SWIFT_NAME(init(predicate:assertingFact:grade:));
+ (instancetype)ruleWithPredicate:(NSPredicate *)predicate retractingFact:(id<NSObject>)fact grade:(float)grade NS_SWIFT_NAME(init(predicate:retractingFact:grade:));
+ (instancetype)ruleWithBlockPredicate:(BOOL (^)(GKRuleSystem *))predicate action:(void (^)(GKRuleSystem *))action NS_SWIFT_NAME(init(blockPredicate:action:));
@property(nonatomic, assign) NSInteger salience;
- (BOOL)evaluatePredicateWithSystem:(GKRuleSystem *)system NS_SWIFT_NAME(evaluatePredicate(in:));
- (void)performActionWithSystem:(GKRuleSystem *)system NS_SWIFT_NAME(performAction(in:));
@end

@interface GKNSPredicateRule : GKRule
- (instancetype)initWithPredicate:(NSPredicate *)predicate NS_SWIFT_NAME(init(predicate:));
@property(nonatomic, strong, readonly) NSPredicate *predicate;
- (BOOL)evaluatePredicateWithSystem:(GKRuleSystem *)system NS_SWIFT_NAME(evaluatePredicate(in:));
@end

@interface GKRuleSystem : NSObject
@property(nonatomic, strong, readonly) NSMutableDictionary *state;
@property(nonatomic, strong, readonly) NSArray<GKRule *> *rules;
- (void)addRule:(GKRule *)rule NS_SWIFT_NAME(add(_:));
- (void)addRulesFromArray:(NSArray<GKRule *> *)rules NS_SWIFT_NAME(add(_:));
- (void)removeAllRules NS_SWIFT_NAME(removeAllRules());
- (void)evaluate NS_SWIFT_NAME(evaluate());
@property(nonatomic, strong, readonly) NSArray<GKRule *> *agenda;
@property(nonatomic, strong, readonly) NSArray<GKRule *> *executed;
- (void)reset NS_SWIFT_NAME(reset());
@property(nonatomic, strong, readonly) NSArray *facts;
- (void)assertFact:(id<NSObject>)fact NS_SWIFT_NAME(assertFact(_:));
- (void)assertFact:(id<NSObject>)fact grade:(float)grade NS_SWIFT_NAME(assertFact(_:grade:));
- (void)retractFact:(id<NSObject>)fact NS_SWIFT_NAME(retractFact(_:));
- (void)retractFact:(id<NSObject>)fact grade:(float)grade NS_SWIFT_NAME(retractFact(_:grade:));
- (float)gradeForFact:(id<NSObject>)fact NS_SWIFT_NAME(grade(forFact:));
- (float)minimumGradeForFacts:(NSArray *)facts NS_SWIFT_NAME(minimumGrade(forFacts:));
- (float)maximumGradeForFacts:(NSArray *)facts NS_SWIFT_NAME(maximumGrade(forFacts:));
@end

@interface GKAgent : GKComponent
@property(nonatomic, strong, nullable) GKBehavior *behavior;
@property(nonatomic) float mass;
@property(nonatomic) float maxAcceleration;
@property(nonatomic) float maxSpeed;
@property(nonatomic) float radius;
@property(nonatomic, weak, nullable) id<GKAgentDelegate> delegate;
@property(nonatomic) float speed;
@end

@interface GKAgent2D : GKAgent
@property(nonatomic, assign) vector_float2 position;
@property(nonatomic) float rotation;
- (void)updateWithDeltaTime:(NSTimeInterval)seconds NS_SWIFT_NAME(update(deltaTime:));
@property(nonatomic, readonly) vector_float2 velocity;
@end

@interface GKAgent3D : GKAgent
@property(nonatomic, assign) vector_float3 position;
@property(nonatomic, readonly) vector_float3 velocity;
@property(nonatomic) BOOL rightHanded;
@property(nonatomic, assign) matrix_float3x3 rotation;
- (void)updateWithDeltaTime:(NSTimeInterval)seconds NS_SWIFT_NAME(update(deltaTime:));
@end

@interface GKGoal : NSObject <NSCopying>
+ (instancetype)goalToSeekAgent:(GKAgent *)agent NS_SWIFT_NAME(init(toSeekAgent:));
+ (instancetype)goalToFleeAgent:(GKAgent *)agent NS_SWIFT_NAME(init(toFleeAgent:));
+ (instancetype)goalToReachTargetSpeed:(float)targetSpeed NS_SWIFT_NAME(init(toReachTargetSpeed:));
+ (instancetype)goalToWander:(float)speed NS_SWIFT_NAME(init(toWander:));
+ (instancetype)goalToAvoidAgents:(NSArray<GKAgent *> *)agents maxPredictionTime:(NSTimeInterval)maxPredictionTime NS_SWIFT_NAME(init(toAvoid:maxPredictionTime:));
+ (instancetype)goalToAvoidObstacles:(NSArray<GKObstacle *> *)obstacles maxPredictionTime:(NSTimeInterval)maxPredictionTime NS_SWIFT_NAME(init(toAvoid:maxPredictionTime:));
+ (instancetype)goalToInterceptAgent:(GKAgent *)target maxPredictionTime:(NSTimeInterval)maxPredictionTime NS_SWIFT_NAME(init(toInterceptAgent:maxPredictionTime:));
+ (instancetype)goalToSeparateFromAgents:(NSArray<GKAgent *> *)agents maxDistance:(float)maxDistance maxAngle:(float)maxAngle NS_SWIFT_NAME(init(toSeparateFrom:maxDistance:maxAngle:));
+ (instancetype)goalToAlignWithAgents:(NSArray<GKAgent *> *)agents maxDistance:(float)maxDistance maxAngle:(float)maxAngle NS_SWIFT_NAME(init(toAlignWith:maxDistance:maxAngle:));
+ (instancetype)goalToCohereWithAgents:(NSArray<GKAgent *> *)agents maxDistance:(float)maxDistance maxAngle:(float)maxAngle NS_SWIFT_NAME(init(toCohereWith:maxDistance:maxAngle:));
+ (instancetype)goalToStayOnPath:(GKPath *)path maxPredictionTime:(NSTimeInterval)maxPredictionTime NS_SWIFT_NAME(init(toStayOn:maxPredictionTime:));
+ (instancetype)goalToFollowPath:(GKPath *)path maxPredictionTime:(NSTimeInterval)maxPredictionTime forward:(BOOL)forward NS_SWIFT_NAME(init(toFollow:maxPredictionTime:forward:));
@end

@interface GKBehavior : NSObject <NSFastEnumeration, NSCopying>
+ (instancetype)behaviorWithGoal:(GKGoal *)goal weight:(float)weight NS_SWIFT_NAME(init(goal:weight:));
+ (instancetype)behaviorWithGoals:(NSArray<GKGoal *> *)goals NS_SWIFT_NAME(init(goals:));
+ (instancetype)behaviorWithGoals:(NSArray<GKGoal *> *)goals andWeights:(NSArray<NSNumber *> *)weights NS_SWIFT_NAME(init(goals:andWeights:));
+ (instancetype)behaviorWithWeightedGoals:(NSDictionary<GKGoal *,NSNumber *> *)weightedGoals NS_SWIFT_NAME(init(weightedGoals:));
- (void)setWeight:(float)weight forGoal:(GKGoal *)goal NS_SWIFT_NAME(setWeight(_:for:));
- (float)weightForGoal:(GKGoal *)goal NS_SWIFT_NAME(weight(for:));
- (void)removeGoal:(GKGoal *)goal NS_SWIFT_NAME(remove(_:));
- (void)removeAllGoals NS_SWIFT_NAME(removeAllGoals());
@property(readonly) NSInteger goalCount;
- (NSNumber *)objectForKeyedSubscript:(GKGoal *)goal NS_SWIFT_NAME(subscript(_:));
- (void)setObject:(NSNumber *)weight forKeyedSubscript:(GKGoal *)goal;
- (GKGoal *)objectAtIndexedSubscript:(NSUInteger)idx NS_SWIFT_NAME(subscript(_:));
@end

@interface GKCompositeBehavior : GKBehavior
+ (instancetype)behaviorWithBehaviors:(NSArray<GKBehavior *> *)behaviors NS_SWIFT_NAME(init(behaviors:));
+ (instancetype)behaviorWithBehaviors:(NSArray<GKBehavior *> *)behaviors andWeights:(NSArray<NSNumber *> *)weights NS_SWIFT_NAME(init(behaviors:andWeights:));
- (void)setWeight:(float)weight forBehavior:(GKBehavior *)behavior NS_SWIFT_NAME(setWeight(_:for:));
- (float)weightForBehavior:(GKBehavior *)behavior NS_SWIFT_NAME(weight(for:));
- (void)removeBehavior:(GKBehavior *)behavior NS_SWIFT_NAME(remove(_:));
- (void)removeAllBehaviors NS_SWIFT_NAME(removeAllBehaviors());
@property(readonly) NSInteger behaviorCount;
- (NSNumber *)objectForKeyedSubscript:(GKBehavior *)behavior NS_SWIFT_NAME(subscript(_:));
- (void)setObject:(NSNumber *)weight forKeyedSubscript:(GKBehavior *)behavior;
- (GKBehavior *)objectAtIndexedSubscript:(NSUInteger)idx NS_SWIFT_NAME(subscript(_:));
@end

@interface GKNoiseSource : NSObject

@end

@interface GKNoise : NSObject
- (instancetype)initWithNoiseSource:(GKNoiseSource *)noiseSource NS_SWIFT_NAME(init(_:));
- (instancetype)initWithNoiseSource:(GKNoiseSource *)noiseSource gradientColors:(NSDictionary<NSNumber *,UIColor *> *)gradientColors NS_SWIFT_NAME(init(_:gradientColors:));
+ (instancetype)noiseWithNoiseSource:(GKNoiseSource *)noiseSource;
+ (instancetype)noiseWithNoiseSource:(GKNoiseSource *)noiseSource gradientColors:(NSDictionary<NSNumber *,UIColor *> *)gradientColors;
+ (instancetype)noiseWithComponentNoises:(NSArray<GKNoise *> *)noises selectionNoise:(GKNoise *)selectionNoise NS_SWIFT_NAME(init(componentNoises:selectionNoise:));
+ (instancetype)noiseWithComponentNoises:(NSArray<GKNoise *> *)noises selectionNoise:(GKNoise *)selectionNoise componentBoundaries:(NSArray<NSNumber *> *)componentBoundaries boundaryBlendDistances:(NSArray<NSNumber *> *)blendDistances NS_SWIFT_NAME(init(componentNoises:selectionNoise:componentBoundaries:boundaryBlendDistances:));
@property(nonatomic, copy) NSDictionary<NSNumber *,UIColor *> *gradientColors;
- (void)applyAbsoluteValue NS_SWIFT_NAME(applyAbsoluteValue());
- (void)invert NS_SWIFT_NAME(invert());
- (void)raiseToPower:(double)power NS_SWIFT_NAME(raiseToPower(_:));
- (void)clampWithLowerBound:(double)lowerBound upperBound:(double)upperBound NS_SWIFT_NAME(clamp(lowerBound:upperBound:));
- (void)remapValuesToCurveWithControlPoints:(NSDictionary<NSNumber *,NSNumber *> *)controlPoints NS_SWIFT_NAME(remapValues(toCurveWithControlPoints:));
- (void)remapValuesToTerracesWithPeaks:(NSArray<NSNumber *> *)peakInputValues terracesInverted:(BOOL)inverted NS_SWIFT_NAME(remapValues(toTerracesWithPeaks:terracesInverted:));
- (void)addWithNoise:(GKNoise *)noise NS_SWIFT_NAME(add(_:));
- (void)multiplyWithNoise:(GKNoise *)noise NS_SWIFT_NAME(multiply(_:));
- (void)raiseToPowerWithNoise:(GKNoise *)noise NS_SWIFT_NAME(raiseToPower(_:));
- (void)maximumWithNoise:(GKNoise *)noise NS_SWIFT_NAME(maximum(_:));
- (void)minimumWithNoise:(GKNoise *)noise NS_SWIFT_NAME(minimum(_:));
- (void)displaceXWithNoise:(GKNoise *)xDisplacementNoise yWithNoise:(GKNoise *)yDisplacementNoise zWithNoise:(GKNoise *)zDisplacementNoise NS_SWIFT_NAME(displaceWithNoises(x:y:z:));
- (void)applyTurbulenceWithFrequency:(double)frequency power:(double)power roughness:(int)roughness seed:(int32_t)seed NS_SWIFT_NAME(applyTurbulence(frequency:power:roughness:seed:));
- (void)moveBy:(vector_double3)delta NS_SWIFT_NAME(move(by:));
- (void)rotateBy:(vector_double3)radians NS_SWIFT_NAME(rotate(by:));
- (void)scaleBy:(vector_double3)factor NS_SWIFT_NAME(scale(by:));
- (float)valueAtPosition:(vector_float2)position NS_SWIFT_NAME(value(atPosition:));
@end

@interface GKNoiseMap : NSObject
- (instancetype)initWithNoise:(GKNoise *)noise NS_SWIFT_NAME(init(_:));
- (instancetype)initWithNoise:(GKNoise *)noise size:(vector_double2)size origin:(vector_double2)origin sampleCount:(vector_int2)sampleCount seamless:(BOOL)seamless NS_SWIFT_NAME(init(_:size:origin:sampleCount:seamless:));
+ (instancetype)noiseMapWithNoise:(GKNoise *)noise;
+ (instancetype)noiseMapWithNoise:(GKNoise *)noise size:(vector_double2)size origin:(vector_double2)origin sampleCount:(vector_int2)sampleCount seamless:(BOOL)seamless;
- (float)valueAtPosition:(vector_int2)position NS_SWIFT_NAME(value(at:));
- (float)interpolatedValueAtPosition:(vector_float2)position NS_SWIFT_NAME(interpolatedValue(at:));
- (void)setValue:(float)value atPosition:(vector_int2)position NS_SWIFT_NAME(setValue(_:at:));
@property(nonatomic, readonly) vector_double2 size;
@property(nonatomic, readonly) vector_double2 origin;
@property(nonatomic, readonly) vector_int2 sampleCount;
@property(nonatomic, readonly, getter=isSeamless) BOOL seamless;
@end

@interface GKCoherentNoiseSource : GKNoiseSource
@property(nonatomic) double frequency;
@property(nonatomic) NSInteger octaveCount;
@property(nonatomic) double lacunarity;
@property(nonatomic) int32_t seed;
@end

@interface GKBillowNoiseSource : GKCoherentNoiseSource
+ (instancetype)billowNoiseSourceWithFrequency:(double)frequency octaveCount:(NSInteger)octaveCount persistence:(double)persistence lacunarity:(double)lacunarity seed:(int32_t)seed;
- (instancetype)initWithFrequency:(double)frequency octaveCount:(NSInteger)octaveCount persistence:(double)persistence lacunarity:(double)lacunarity seed:(int32_t)seed NS_SWIFT_NAME(init(frequency:octaveCount:persistence:lacunarity:seed:));
@property(nonatomic) double persistence;
@end

@interface GKPerlinNoiseSource : GKCoherentNoiseSource
- (instancetype)initWithFrequency:(double)frequency octaveCount:(NSInteger)octaveCount persistence:(double)persistence lacunarity:(double)lacunarity seed:(int32_t)seed NS_SWIFT_NAME(init(frequency:octaveCount:persistence:lacunarity:seed:));
+ (instancetype)perlinNoiseSourceWithFrequency:(double)frequency octaveCount:(NSInteger)octaveCount persistence:(double)persistence lacunarity:(double)lacunarity seed:(int32_t)seed;
@property(nonatomic) double persistence;
@end

@interface GKRidgedNoiseSource : GKCoherentNoiseSource
- (instancetype)initWithFrequency:(double)frequency octaveCount:(NSInteger)octaveCount lacunarity:(double)lacunarity seed:(int32_t)seed NS_SWIFT_NAME(init(frequency:octaveCount:lacunarity:seed:));
+ (instancetype)ridgedNoiseSourceWithFrequency:(double)frequency octaveCount:(NSInteger)octaveCount lacunarity:(double)lacunarity seed:(int32_t)seed;
@end

@interface GKVoronoiNoiseSource : GKNoiseSource
- (instancetype)initWithFrequency:(double)frequency displacement:(double)displacement distanceEnabled:(BOOL)distanceEnabled seed:(int32_t)seed NS_SWIFT_NAME(init(frequency:displacement:distanceEnabled:seed:));
+ (instancetype)voronoiNoiseWithFrequency:(double)frequency displacement:(double)displacement distanceEnabled:(BOOL)distanceEnabled seed:(int32_t)seed NS_SWIFT_NAME(voronoiNoise(withFrequency:displacement:distanceEnabled:seed:));
@property(nonatomic) double frequency;
@property(nonatomic) double displacement;
@property(nonatomic, getter=isDistanceEnabled) BOOL distanceEnabled;
@property(nonatomic) int32_t seed;
@end

@interface GKCylindersNoiseSource : GKNoiseSource
- (instancetype)initWithFrequency:(double)frequency NS_SWIFT_NAME(init(frequency:));
+ (instancetype)cylindersNoiseWithFrequency:(double)frequency NS_SWIFT_NAME(cylindersNoise(withFrequency:));
@property(nonatomic) double frequency;
@end

@interface GKSpheresNoiseSource : GKNoiseSource
- (instancetype)initWithFrequency:(double)frequency NS_SWIFT_NAME(init(frequency:));
+ (instancetype)spheresNoiseWithFrequency:(double)frequency NS_SWIFT_NAME(spheresNoise(withFrequency:));
@property(nonatomic) double frequency;
@end

@interface GKCheckerboardNoiseSource : GKNoiseSource
- (instancetype)initWithSquareSize:(double)squareSize NS_SWIFT_NAME(init(squareSize:));
+ (instancetype)checkerboardNoiseWithSquareSize:(double)squareSize NS_SWIFT_NAME(checkerboardNoise(withSquareSize:));
@property(nonatomic) double squareSize;
@end

@interface GKConstantNoiseSource : GKNoiseSource
- (instancetype)initWithValue:(double)value NS_SWIFT_NAME(init(value:));
+ (instancetype)constantNoiseWithValue:(double)value NS_SWIFT_NAME(constantNoise(withValue:));
@property(nonatomic) double value;
@end

@interface GKScene : NSObject <NSCopying, NSSecureCoding>
+ (nullable instancetype)sceneWithFileNamed:(NSString *)filename NS_SWIFT_NAME(init(fileNamed:));
@property(nonatomic, nullable) id<GKSceneRootNodeType> rootNode;
@property(nonatomic, readonly) NSArray<GKEntity *> *entities;
- (void)addEntity:(GKEntity *)entity NS_SWIFT_NAME(addEntity(_:));
- (void)removeEntity:(GKEntity *)entity NS_SWIFT_NAME(removeEntity(_:));
@property(nonatomic, readonly) NSDictionary<NSString *,GKGraph *> *graphs;
- (void)removeGraph:(NSString *)name NS_SWIFT_NAME(removeGraph(_:));
+ (nullable instancetype)sceneWithFileNamed:(NSString *)filename rootNode:(id<GKSceneRootNodeType>)rootNode NS_SWIFT_NAME(init(fileNamed:rootNode:));
- (void)addGraph:(GKGraph *)graph name:(NSString *)name NS_SWIFT_NAME(addGraph(_:name:));
@end

@interface GKSKNodeComponent : GKComponent <GKAgentDelegate>
+ (instancetype)componentWithNode:(SKNode *)node;
- (instancetype)initWithNode:(SKNode *)node NS_SWIFT_NAME(init(node:));
@property(nonatomic, strong) SKNode *node;
@end

@interface GKSCNNodeComponent : GKComponent <GKAgentDelegate>
+ (instancetype)componentWithNode:(SCNNode *)node;
- (instancetype)initWithNode:(SCNNode *)node NS_SWIFT_NAME(init(node:));
@property(nonatomic, readonly) SCNNode *node;
@end

NS_ASSUME_NONNULL_END
#endif
