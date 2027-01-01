// 2D games: a tree of nodes that SKView draws at every beat of the display. Drawn by Core Graphics; the physics are apksim's own.
// Not here: files made by Xcode's editor (.sks: their format is not documented). Shaders are GLSL and run on the processor.
#ifndef APX_SPRITEKIT_H
#define APX_SPRITEKIT_H
#import <GLKit/GLKMath.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <UIKit/UIKit.h>
#import <simd/simd.h>
NS_ASSUME_NONNULL_BEGIN
#define SKColor UIColor

typedef NS_ENUM(NSInteger, SKSceneScaleMode) { SKSceneScaleModeFill, SKSceneScaleModeAspectFill, SKSceneScaleModeAspectFit, SKSceneScaleModeResizeFill };
typedef NS_ENUM(NSInteger, SKBlendMode) {
  SKBlendModeAlpha, SKBlendModeAdd, SKBlendModeSubtract, SKBlendModeMultiply, SKBlendModeMultiplyX2, SKBlendModeScreen, SKBlendModeReplace, SKBlendModeMultiplyAlpha
};
typedef NS_ENUM(NSUInteger, SKParticleRenderOrder) { SKParticleRenderOrderOldestLast, SKParticleRenderOrderOldestFirst, SKParticleRenderOrderDontCare };
typedef NS_ENUM(NSInteger, SKLabelVerticalAlignmentMode) {
  SKLabelVerticalAlignmentModeBaseline, SKLabelVerticalAlignmentModeCenter, SKLabelVerticalAlignmentModeTop, SKLabelVerticalAlignmentModeBottom
};
typedef NS_ENUM(NSInteger, SKLabelHorizontalAlignmentMode) {
  SKLabelHorizontalAlignmentModeCenter, SKLabelHorizontalAlignmentModeLeft, SKLabelHorizontalAlignmentModeRight
};
typedef NS_ENUM(NSInteger, SKTransitionDirection) { SKTransitionDirectionUp, SKTransitionDirectionDown, SKTransitionDirectionRight, SKTransitionDirectionLeft };
typedef NS_ENUM(NSInteger, SKTextureFilteringMode) { SKTextureFilteringNearest, SKTextureFilteringLinear };
typedef NS_ENUM(NSInteger, SKActionTimingMode) { SKActionTimingLinear, SKActionTimingEaseIn, SKActionTimingEaseOut, SKActionTimingEaseInEaseOut };
typedef NS_ENUM(NSInteger, SKInterpolationMode) { SKInterpolationModeLinear, SKInterpolationModeSpline, SKInterpolationModeStep };
typedef NS_ENUM(NSInteger, SKRepeatMode) { SKRepeatModeClamp, SKRepeatModeLoop };
typedef NS_ENUM(NSInteger, SKNodeFocusBehavior) { SKNodeFocusBehaviorNone, SKNodeFocusBehaviorOccluding, SKNodeFocusBehaviorFocusable };
typedef NS_ENUM(NSUInteger, SKTileDefinitionRotation) { SKTileDefinitionRotation0, SKTileDefinitionRotation90, SKTileDefinitionRotation180, SKTileDefinitionRotation270 };
typedef NS_ENUM(NSUInteger, SKTileSetType) { SKTileSetTypeGrid, SKTileSetTypeIsometric, SKTileSetTypeHexagonalFlat, SKTileSetTypeHexagonalPointy };
// UNDOCUMENTED: the bits, one for each neighbour, from the one above clockwise.
typedef NS_OPTIONS(NSUInteger, SKTileAdjacencyMask) {
  SKTileAdjacencyUp = 1 << 0, SKTileAdjacencyUpperRight = 1 << 1, SKTileAdjacencyRight = 1 << 2, SKTileAdjacencyLowerRight = 1 << 3,
  SKTileAdjacencyDown = 1 << 4, SKTileAdjacencyLowerLeft = 1 << 5, SKTileAdjacencyLeft = 1 << 6, SKTileAdjacencyUpperLeft = 1 << 7,
  SKTileAdjacencyAll = 0xff,
  SKTileHexFlatAdjacencyUp = 1 << 0, SKTileHexFlatAdjacencyUpperRight = 1 << 1, SKTileHexFlatAdjacencyLowerRight = 1 << 2,
  SKTileHexFlatAdjacencyDown = 1 << 3, SKTileHexFlatAdjacencyLowerLeft = 1 << 4, SKTileHexFlatAdjacencyUpperLeft = 1 << 5, SKTileHexFlatAdjacencyAll = 0x3f,
  SKTileHexPointyAdjacencyUpperLeft = 1 << 0, SKTileHexPointyAdjacencyUpperRight = 1 << 1, SKTileHexPointyAdjacencyRight = 1 << 2,
  SKTileHexPointyAdjacencyLowerRight = 1 << 3, SKTileHexPointyAdjacencyLowerLeft = 1 << 4, SKTileHexPointyAdjacencyLeft = 1 << 5, SKTileHexPointyAdjacencyAdd = 0x3f,
  // The tiles at the edge of an area have no neighbours on that side; those in a corner have none on two.
  SKTileAdjacencyUpEdge = SKTileAdjacencyRight | SKTileAdjacencyLowerRight | SKTileAdjacencyDown | SKTileAdjacencyLowerLeft | SKTileAdjacencyLeft,
  SKTileAdjacencyRightEdge = SKTileAdjacencyDown | SKTileAdjacencyLowerLeft | SKTileAdjacencyLeft | SKTileAdjacencyUpperLeft | SKTileAdjacencyUp,
  SKTileAdjacencyDownEdge = SKTileAdjacencyLeft | SKTileAdjacencyUpperLeft | SKTileAdjacencyUp | SKTileAdjacencyUpperRight | SKTileAdjacencyRight,
  SKTileAdjacencyLeftEdge = SKTileAdjacencyUp | SKTileAdjacencyUpperRight | SKTileAdjacencyRight | SKTileAdjacencyLowerRight | SKTileAdjacencyDown,
  SKTileAdjacencyUpperRightEdge = SKTileAdjacencyDown | SKTileAdjacencyLowerLeft | SKTileAdjacencyLeft,
  SKTileAdjacencyLowerRightEdge = SKTileAdjacencyLeft | SKTileAdjacencyUpperLeft | SKTileAdjacencyUp,
  SKTileAdjacencyLowerLeftEdge = SKTileAdjacencyUp | SKTileAdjacencyUpperRight | SKTileAdjacencyRight,
  SKTileAdjacencyUpperLeftEdge = SKTileAdjacencyRight | SKTileAdjacencyLowerRight | SKTileAdjacencyDown,
  // Only the neighbour at that corner is missing.
  SKTileAdjacencyUpperRightCorner = SKTileAdjacencyAll & ~SKTileAdjacencyUpperRight, SKTileAdjacencyLowerRightCorner = SKTileAdjacencyAll & ~SKTileAdjacencyLowerRight,
  SKTileAdjacencyLowerLeftCorner = SKTileAdjacencyAll & ~SKTileAdjacencyLowerLeft, SKTileAdjacencyUpperLeftCorner = SKTileAdjacencyAll & ~SKTileAdjacencyUpperLeft
};
typedef NS_ENUM(NSInteger, SKAttributeType) {
  SKAttributeTypeNone, SKAttributeTypeFloat, SKAttributeTypeVectorFloat2, SKAttributeTypeVectorFloat3, SKAttributeTypeVectorFloat4,
  SKAttributeTypeHalfFloat, SKAttributeTypeVectorHalfFloat2, SKAttributeTypeVectorHalfFloat3, SKAttributeTypeVectorHalfFloat4
};
typedef NS_ENUM(NSInteger, SKUniformType) {
  SKUniformTypeNone, SKUniformTypeFloat, SKUniformTypeFloatVector2, SKUniformTypeFloatVector3, SKUniformTypeFloatVector4,
  SKUniformTypeFloatMatrix2, SKUniformTypeFloatMatrix3, SKUniformTypeFloatMatrix4, SKUniformTypeTexture
};
typedef float (^SKActionTimingFunction)(float time);
typedef vector_float3 (^SKFieldForceEvaluator)(vector_float3 position, vector_float3 velocity, float mass, float charge, NSTimeInterval deltaTime);

@class GKEntity, SKScene, SKNode, SKCameraNode, SKReferenceNode, SKSpriteNode, SKShapeNode, SKEmitterNode, SKLabelNode, SKVideoNode, SKTileMapNode, SKAudioNode, SKLightNode, SKFieldNode, SKEffectNode, SKCropNode, SKView, SKTransition, SKTexture, SKTextureAtlas, SKMutableTexture, SKAction, SKConstraint, SKReachConstraints, SKKeyframeSequence, SKRange, SKRegion, SKPhysicsWorld, SKPhysicsBody, SKPhysicsContact, SKPhysicsJoint, SKPhysicsJointFixed, SKPhysicsJointLimit, SKPhysicsJointPin, SKPhysicsJointSliding, SKPhysicsJointSpring, SKTileDefinition, SKTileGroup, SKTileGroupRule, SKTileSet, SKShader, SKAttribute, SKAttributeValue, SKUniform;

@protocol SKSceneDelegate, SKViewDelegate, SKPhysicsContactDelegate;
@protocol SKSceneDelegate <NSObject>
@optional
- (void)update:(NSTimeInterval)currentTime forScene:(SKScene *)scene NS_SWIFT_NAME(update(_:for:));
- (void)didEvaluateActionsForScene:(SKScene *)scene NS_SWIFT_NAME(didEvaluateActions(for:));
- (void)didSimulatePhysicsForScene:(SKScene *)scene NS_SWIFT_NAME(didSimulatePhysics(for:));
- (void)didApplyConstraintsForScene:(SKScene *)scene NS_SWIFT_NAME(didApplyConstraints(for:));
- (void)didFinishUpdateForScene:(SKScene *)scene NS_SWIFT_NAME(didFinishUpdate(for:));
@end
@protocol SKViewDelegate <NSObject>
@optional
- (BOOL)view:(SKView *)view shouldRenderAtTime:(NSTimeInterval)time NS_SWIFT_NAME(view(_:shouldRenderAtTime:));
@end
@protocol SKPhysicsContactDelegate <NSObject>
@optional
- (void)didBeginContact:(SKPhysicsContact *)contact NS_SWIFT_NAME(didBegin(_:));
- (void)didEndContact:(SKPhysicsContact *)contact NS_SWIFT_NAME(didEnd(_:));
@end

@interface SKNode : UIResponder <NSCopying, NSSecureCoding>
+ (instancetype)node;
+ (nullable instancetype)nodeWithFileNamed:(NSString *)filename NS_SWIFT_NAME(init(fileNamed:));
@property(nonatomic) CGPoint position;
@property(nonatomic, readonly) CGRect frame;
- (CGRect)calculateAccumulatedFrame;
@property(nonatomic) CGFloat zPosition;
@property(nonatomic) CGFloat zRotation;
- (void)setScale:(CGFloat)scale NS_SWIFT_NAME(setScale(_:));
@property(nonatomic) CGFloat xScale;
@property(nonatomic) CGFloat yScale;
@property(nonatomic, readonly, nullable) SKScene *scene;
@property(nonatomic, readonly, nullable) SKNode *parent;
@property(nonatomic, readonly) NSArray<SKNode *> *children;
- (void)addChild:(SKNode *)node NS_SWIFT_NAME(addChild(_:));
- (void)insertChild:(SKNode *)node atIndex:(NSInteger)index NS_SWIFT_NAME(insertChild(_:at:));
- (BOOL)isEqualToNode:(SKNode *)node NS_SWIFT_NAME(isEqual(to:));
- (void)moveToParent:(SKNode *)parent NS_SWIFT_NAME(move(toParent:));
- (void)removeFromParent;
- (void)removeAllChildren;
- (void)removeChildrenInArray:(NSArray<SKNode *> *)nodes NS_SWIFT_NAME(removeChildren(in:));
- (BOOL)inParentHierarchy:(SKNode *)parent NS_SWIFT_NAME(inParentHierarchy(_:));
@property(nonatomic, copy, nullable) NSString *name;
- (nullable SKNode *)childNodeWithName:(NSString *)name NS_SWIFT_NAME(childNode(withName:));
- (void)enumerateChildNodesWithName:(NSString *)name usingBlock:(void (^)(SKNode *node, BOOL *stop))block NS_SWIFT_NAME(enumerateChildNodes(withName:using:));
- (NSArray<SKNode *> *)objectForKeyedSubscript:(NSString *)name;
@property(nonatomic) CGFloat alpha;
@property(nonatomic, getter=isHidden) BOOL hidden;
- (void)runAction:(SKAction *)action NS_SWIFT_NAME(run(_:));
- (void)runAction:(SKAction *)action completion:(void (^)(void))block NS_SWIFT_NAME(run(_:completion:));
- (void)runAction:(SKAction *)action withKey:(NSString *)key NS_SWIFT_NAME(run(_:withKey:));
@property(nonatomic) CGFloat speed;
@property(nonatomic, getter=isPaused) BOOL paused;
- (nullable SKAction *)actionForKey:(NSString *)key NS_SWIFT_NAME(action(forKey:));
- (BOOL)hasActions;
- (void)removeAllActions;
- (void)removeActionForKey:(NSString *)key NS_SWIFT_NAME(removeAction(forKey:));
@property(nonatomic, strong, nullable) SKPhysicsBody *physicsBody;
@property(nonatomic, copy, nullable) NSArray<SKConstraint *> *constraints;
@property(nonatomic, copy, nullable) SKReachConstraints *reachConstraints;
- (BOOL)intersectsNode:(SKNode *)node NS_SWIFT_NAME(intersects(_:));
@property(nonatomic, weak, nullable) GKEntity *entity;
@property(nonatomic, getter=isUserInteractionEnabled) BOOL userInteractionEnabled;
@property(nonatomic) SKNodeFocusBehavior focusBehavior;
- (BOOL)containsPoint:(CGPoint)p NS_SWIFT_NAME(contains(_:));
- (SKNode *)nodeAtPoint:(CGPoint)p NS_SWIFT_NAME(atPoint(_:));
- (NSArray<SKNode *> *)nodesAtPoint:(CGPoint)p NS_SWIFT_NAME(nodes(at:));
- (CGPoint)convertPoint:(CGPoint)point fromNode:(SKNode *)node NS_SWIFT_NAME(convert(_:from:));
- (CGPoint)convertPoint:(CGPoint)point toNode:(SKNode *)node NS_SWIFT_NAME(convert(_:to:));
@property(nonatomic, strong, nullable) NSMutableDictionary *userData;
@end

@class SKWarpGeometry;
@protocol SKWarpable <NSObject>
@property(nonatomic, nullable) SKWarpGeometry *warpGeometry;
@property(nonatomic) NSInteger subdivisionLevels;
@end
@interface SKWarpGeometry : NSObject <NSCopying, NSSecureCoding>
@end
@interface SKWarpGeometryGrid : SKWarpGeometry
+ (instancetype)grid;
+ (instancetype)gridWithColumns:(NSInteger)cols rows:(NSInteger)rows;
+ (instancetype)gridWithColumns:(NSInteger)cols rows:(NSInteger)rows sourcePositions:(nullable const vector_float2 *)sourcePositions destPositions:(nullable const vector_float2 *)destPositions;
- (instancetype)initWithColumns:(NSInteger)cols rows:(NSInteger)rows sourcePositions:(nullable const vector_float2 *)sourcePositions destPositions:(nullable const vector_float2 *)destPositions NS_REFINED_FOR_SWIFT;
@property(nonatomic, readonly) NSInteger numberOfColumns;
@property(nonatomic, readonly) NSInteger numberOfRows;
@property(nonatomic, readonly) NSInteger vertexCount;
- (vector_float2)sourcePositionAtIndex:(NSInteger)index NS_SWIFT_NAME(sourcePosition(at:));
- (vector_float2)destPositionAtIndex:(NSInteger)index NS_SWIFT_NAME(destPosition(at:));
- (instancetype)gridByReplacingSourcePositions:(const vector_float2 *)sourcePositions NS_REFINED_FOR_SWIFT;
- (instancetype)gridByReplacingDestPositions:(const vector_float2 *)destPositions NS_REFINED_FOR_SWIFT;
@end

// Turns what is below it in space. Seen without perspective.
@interface SKTransformNode : SKNode
@property(nonatomic) CGFloat xRotation;
@property(nonatomic) CGFloat yRotation;
- (vector_float3)eulerAngles;
- (simd_quatf)quaternion;
- (matrix_float3x3)rotationMatrix;
- (void)setEulerAngles:(vector_float3)euler;
- (void)setQuaternion:(simd_quatf)quaternion;
- (void)setRotationMatrix:(matrix_float3x3)rotationMatrix;
@end

@interface SK3DNode : SKNode
+ (instancetype)nodeWithViewportSize:(CGSize)viewportSize;
- (instancetype)initWithViewportSize:(CGSize)viewportSize NS_SWIFT_NAME(init(viewportSize:));
@property(nonatomic) CGSize viewportSize;
@property(nonatomic, strong, nullable) SCNScene *scnScene;
@property(nonatomic) NSTimeInterval sceneTime;
@property(nonatomic, getter=isPlaying) BOOL playing;
@property(nonatomic) BOOL loops;
@property(nonatomic, strong, nullable) SCNNode *pointOfView;
@property(nonatomic) BOOL autoenablesDefaultLighting;
- (NSArray<SCNHitTestResult *> *)hitTest:(CGPoint)point options:(nullable NSDictionary<NSString *, id> *)options NS_SWIFT_NAME(hitTest(_:options:));
- (vector_float3)projectPoint:(vector_float3)point NS_SWIFT_NAME(projectPoint(_:));
- (vector_float3)unprojectPoint:(vector_float3)point NS_SWIFT_NAME(unprojectPoint(_:));
@end

// A scene without a view, for apps that draw with Metal themselves.
@interface SKRenderer : NSObject
+ (SKRenderer *)rendererWithDevice:(id<MTLDevice>)device NS_SWIFT_NAME(init(device:));
- (void)renderWithViewport:(CGRect)viewport commandBuffer:(id<MTLCommandBuffer>)commandBuffer renderPassDescriptor:(MTLRenderPassDescriptor *)renderPassDescriptor NS_SWIFT_NAME(render(withViewport:commandBuffer:renderPassDescriptor:));
- (void)renderWithViewport:(CGRect)viewport renderCommandEncoder:(id<MTLRenderCommandEncoder>)renderCommandEncoder renderPassDescriptor:(MTLRenderPassDescriptor *)renderPassDescriptor commandQueue:(id<MTLCommandQueue>)commandQueue NS_SWIFT_NAME(render(withViewport:renderCommandEncoder:renderPassDescriptor:commandQueue:));
- (void)updateAtTime:(NSTimeInterval)currentTime NS_SWIFT_NAME(update(atTime:));
@property(nonatomic, nullable) SKScene *scene;
@property(nonatomic) BOOL ignoresSiblingOrder;
@property(nonatomic) BOOL shouldCullNonVisibleNodes;
@property(nonatomic) BOOL showsDrawCount;
@property(nonatomic) BOOL showsNodeCount;
@property(nonatomic) BOOL showsQuadCount;
@property(nonatomic) BOOL showsPhysics;
@property(nonatomic) BOOL showsFields;
@end

@interface SKEffectNode : SKNode <SKWarpable>
@property(nonatomic, strong, nullable) CIFilter *filter;
@property(nonatomic) BOOL shouldEnableEffects;
@property(nonatomic) BOOL shouldCenterFilter;
@property(nonatomic, strong, nullable) SKShader *shader;
@property(nonatomic, copy) NSDictionary<NSString *,SKAttributeValue *> *attributeValues;
- (void)setValue:(SKAttributeValue *)value forAttributeNamed:(NSString *)key NS_SWIFT_NAME(setValue(_:forAttribute:));
- (nullable SKAttributeValue *)valueForAttributeNamed:(NSString *)key NS_SWIFT_NAME(value(forAttributeNamed:));
@property(nonatomic) BOOL shouldRasterize;
@property(nonatomic) SKBlendMode blendMode;
@end

@interface SKScene : SKEffectNode
+ (instancetype)sceneWithSize:(CGSize)size;
- (instancetype)initWithSize:(CGSize)size NS_SWIFT_NAME(init(size:));
@property(nonatomic) CGSize size;
@property(nonatomic) SKSceneScaleMode scaleMode;
@property(nonatomic, weak, nullable) SKCameraNode *camera;
@property(nonatomic) CGPoint anchorPoint;
- (void)sceneDidLoad;
- (void)didChangeSize:(CGSize)oldSize NS_SWIFT_NAME(didChangeSize(_:));
- (void)willMoveFromView:(SKView *)view NS_SWIFT_NAME(willMove(from:));
- (void)didMoveToView:(SKView *)view NS_SWIFT_NAME(didMove(to:));
- (void)update:(NSTimeInterval)currentTime NS_SWIFT_NAME(update(_:));
- (void)didEvaluateActions;
- (void)didSimulatePhysics;
- (void)didApplyConstraints;
- (void)didFinishUpdate;
@property(nonatomic, weak, nullable) id<SKSceneDelegate> delegate;
@property(nonatomic, weak, readonly, nullable) SKView *view;
@property(nonatomic, strong) UIColor *backgroundColor;
@property(nonatomic, readonly) SKPhysicsWorld *physicsWorld;
@property(nonatomic, weak, nullable) SKNode *listener;
@property(nonatomic, strong, readonly) AVAudioEngine *audioEngine;
- (CGPoint)convertPointFromView:(CGPoint)point NS_SWIFT_NAME(convertPoint(fromView:));
- (CGPoint)convertPointToView:(CGPoint)point NS_SWIFT_NAME(convertPoint(toView:));
@end

@interface SKCameraNode : SKNode
- (NSSet<SKNode *> *)containedNodeSet;
- (BOOL)containsNode:(SKNode *)node NS_SWIFT_NAME(contains(_:));
@end

@interface SKReferenceNode : SKNode
+ (instancetype)referenceNodeWithURL:(NSURL *)referenceURL NS_SWIFT_NAME(init(url:));
- (instancetype)initWithURL:(nullable NSURL *)url NS_SWIFT_NAME(init(url:));
+ (instancetype)referenceNodeWithFileNamed:(NSString *)fileName NS_SWIFT_NAME(init(fileNamed:));
- (instancetype)initWithFileNamed:(nullable NSString *)fileName NS_SWIFT_NAME(init(fileNamed:));
- (void)resolveReferenceNode;
- (void)didLoadReferenceNode:(nullable SKNode *)node NS_SWIFT_NAME(didLoad(_:));
@end

@interface SKSpriteNode : SKNode <SKWarpable>
- (instancetype)initWithImageNamed:(NSString *)name NS_SWIFT_NAME(init(imageNamed:));
+ (instancetype)spriteNodeWithTexture:(nullable SKTexture *)texture normalMap:(nullable SKTexture *)normalMap NS_SWIFT_NAME(init(texture:normalMap:));
+ (instancetype)spriteNodeWithImageNamed:(NSString *)name normalMapped:(BOOL)generateNormalMap NS_SWIFT_NAME(init(imageNamed:normalMapped:));
- (instancetype)initWithTexture:(nullable SKTexture *)texture NS_SWIFT_NAME(init(texture:));
- (instancetype)initWithTexture:(nullable SKTexture *)texture color:(UIColor *)color size:(CGSize)size NS_SWIFT_NAME(init(texture:color:size:));
+ (instancetype)spriteNodeWithColor:(UIColor *)color size:(CGSize)size;
+ (instancetype)spriteNodeWithImageNamed:(NSString *)name;
+ (instancetype)spriteNodeWithTexture:(SKTexture *)texture;
+ (instancetype)spriteNodeWithTexture:(nullable SKTexture *)texture size:(CGSize)size NS_SWIFT_NAME(init(texture:size:));
@property(nonatomic, strong, nullable) SKTexture *texture;
- (instancetype)initWithColor:(UIColor *)color size:(CGSize)size NS_SWIFT_NAME(init(color:size:));
@property(nonatomic) CGSize size;
- (void)scaleToSize:(CGSize)size NS_SWIFT_NAME(scale(to:));
@property(nonatomic) CGPoint anchorPoint;
@property(nonatomic) CGRect centerRect;
@property(nonatomic, strong) UIColor *color;
@property(nonatomic) CGFloat colorBlendFactor;
@property(nonatomic) SKBlendMode blendMode;
@property(nonatomic) uint32_t lightingBitMask;
@property(nonatomic) uint32_t shadowedBitMask;
@property(nonatomic) uint32_t shadowCastBitMask;
@property(nonatomic, strong, nullable) SKTexture *normalTexture;
@property(nonatomic, strong, nullable) SKShader *shader;
@property(nonatomic, copy) NSDictionary<NSString *,SKAttributeValue *> *attributeValues;
- (void)setValue:(SKAttributeValue *)value forAttributeNamed:(NSString *)key NS_SWIFT_NAME(setValue(_:forAttribute:));
- (nullable SKAttributeValue *)valueForAttributeNamed:(NSString *)key NS_SWIFT_NAME(value(forAttributeNamed:));
@end

@interface SKShapeNode : SKNode
+ (instancetype)shapeNodeWithPath:(CGPathRef)path NS_SWIFT_NAME(init(path:));
+ (instancetype)shapeNodeWithPath:(CGPathRef)path centered:(BOOL)centered NS_SWIFT_NAME(init(path:centered:));
@property(nonatomic, nullable) CGPathRef path;
+ (instancetype)shapeNodeWithRect:(CGRect)rect NS_SWIFT_NAME(init(rect:));
+ (instancetype)shapeNodeWithRectOfSize:(CGSize)size NS_SWIFT_NAME(init(rectOf:));
+ (instancetype)shapeNodeWithRect:(CGRect)rect cornerRadius:(CGFloat)cornerRadius NS_SWIFT_NAME(init(rect:cornerRadius:));
+ (instancetype)shapeNodeWithRectOfSize:(CGSize)size cornerRadius:(CGFloat)cornerRadius NS_SWIFT_NAME(init(rectOf:cornerRadius:));
+ (instancetype)shapeNodeWithCircleOfRadius:(CGFloat)radius NS_SWIFT_NAME(init(circleOfRadius:));
+ (instancetype)shapeNodeWithEllipseOfSize:(CGSize)size NS_SWIFT_NAME(init(ellipseOf:));
+ (instancetype)shapeNodeWithEllipseInRect:(CGRect)rect NS_SWIFT_NAME(init(ellipseIn:));
+ (instancetype)shapeNodeWithPoints:(CGPoint *)points count:(size_t)numPoints NS_SWIFT_NAME(init(points:count:));
+ (instancetype)shapeNodeWithSplinePoints:(CGPoint *)points count:(size_t)numPoints NS_SWIFT_NAME(init(splinePoints:count:));
@property(nonatomic, strong) UIColor *fillColor;
@property(nonatomic, strong, nullable) SKTexture *fillTexture;
@property(nonatomic) CGFloat lineWidth;
@property(nonatomic, strong) UIColor *strokeColor;
@property(nonatomic, strong, nullable) SKTexture *strokeTexture;
@property(nonatomic) CGFloat glowWidth;
@property(nonatomic) CGLineCap lineCap;
@property(nonatomic) CGLineJoin lineJoin;
@property(nonatomic) CGFloat miterLimit;
@property(nonatomic, getter=isAntialiased) BOOL antialiased;
@property(nonatomic) SKBlendMode blendMode;
@property(nonatomic, readonly) CGFloat lineLength;
@property(nonatomic, strong, nullable) SKShader *strokeShader;
@property(nonatomic, strong, nullable) SKShader *fillShader;
@property(nonatomic, copy) NSDictionary<NSString *,SKAttributeValue *> *attributeValues;
- (void)setValue:(SKAttributeValue *)value forAttributeNamed:(NSString *)key NS_SWIFT_NAME(setValue(_:forAttribute:));
- (nullable SKAttributeValue *)valueForAttributeNamed:(NSString *)key NS_SWIFT_NAME(value(forAttributeNamed:));
@end

@interface SKEmitterNode : SKNode
@property(nonatomic, weak, nullable) SKNode *targetNode;
- (void)advanceSimulationTime:(NSTimeInterval)sec NS_SWIFT_NAME(advanceSimulationTime(_:));
- (void)resetSimulation;
@property(nonatomic) CGFloat particleBirthRate;
@property(nonatomic) NSUInteger numParticlesToEmit;
@property(nonatomic) SKParticleRenderOrder particleRenderOrder;
@property(nonatomic) CGFloat particleLifetime;
@property(nonatomic) CGFloat particleLifetimeRange;
@property(nonatomic) CGPoint particlePosition;
@property(nonatomic) CGVector particlePositionRange;
@property(nonatomic) CGFloat particleZPosition;
@property(nonatomic) CGFloat particleSpeed;
@property(nonatomic) CGFloat particleSpeedRange;
@property(nonatomic) CGFloat emissionAngle;
@property(nonatomic) CGFloat emissionAngleRange;
@property(nonatomic) CGFloat xAcceleration;
@property(nonatomic) CGFloat yAcceleration;
@property(nonatomic) CGFloat particleRotation;
@property(nonatomic) CGFloat particleRotationRange;
@property(nonatomic) CGFloat particleRotationSpeed;
@property(nonatomic) CGFloat particleScale;
@property(nonatomic) CGFloat particleScaleRange;
@property(nonatomic) CGFloat particleScaleSpeed;
@property(nonatomic, strong, nullable) SKKeyframeSequence *particleScaleSequence;
@property(nonatomic, strong, nullable) SKTexture *particleTexture;
@property(nonatomic) CGSize particleSize;
@property(nonatomic, strong, nullable) SKKeyframeSequence *particleColorSequence;
@property(nonatomic, strong) UIColor *particleColor;
@property(nonatomic) CGFloat particleColorAlphaRange;
@property(nonatomic) CGFloat particleColorBlueRange;
@property(nonatomic) CGFloat particleColorGreenRange;
@property(nonatomic) CGFloat particleColorRedRange;
@property(nonatomic) CGFloat particleColorAlphaSpeed;
@property(nonatomic) CGFloat particleColorBlueSpeed;
@property(nonatomic) CGFloat particleColorGreenSpeed;
@property(nonatomic) CGFloat particleColorRedSpeed;
@property(nonatomic, strong, nullable) SKKeyframeSequence *particleColorBlendFactorSequence;
@property(nonatomic) CGFloat particleColorBlendFactor;
@property(nonatomic) CGFloat particleColorBlendFactorRange;
@property(nonatomic) CGFloat particleColorBlendFactorSpeed;
@property(nonatomic) SKBlendMode particleBlendMode;
@property(nonatomic, strong, nullable) SKKeyframeSequence *particleAlphaSequence;
@property(nonatomic) CGFloat particleAlpha;
@property(nonatomic) CGFloat particleAlphaRange;
@property(nonatomic) CGFloat particleAlphaSpeed;
@property(nonatomic, copy, nullable) SKAction *particleAction;
@property(nonatomic, assign) uint32_t fieldBitMask;
@property(nonatomic, strong, nullable) SKShader *shader;
@property(nonatomic, copy) NSDictionary<NSString *,SKAttributeValue *> *attributeValues;
- (void)setValue:(SKAttributeValue *)value forAttributeNamed:(NSString *)key NS_SWIFT_NAME(setValue(_:forAttribute:));
- (nullable SKAttributeValue *)valueForAttributeNamed:(NSString *)key NS_SWIFT_NAME(value(forAttributeNamed:));
@end

@interface SKLabelNode : SKNode
- (instancetype)initWithFontNamed:(nullable NSString *)fontName NS_SWIFT_NAME(init(fontNamed:));
+ (instancetype)labelNodeWithFontNamed:(NSString *)fontName;
+ (instancetype)labelNodeWithText:(nullable NSString *)text NS_SWIFT_NAME(init(text:));
+ (instancetype)labelNodeWithAttributedText:(nullable NSAttributedString *)attributedText NS_SWIFT_NAME(init(attributedText:));
@property(nonatomic, copy, nullable) NSString *text;
@property(nonatomic, copy, nullable) NSAttributedString *attributedText;
@property(nonatomic, strong, nullable) UIColor *fontColor;
@property(nonatomic, copy, nullable) NSString *fontName;
@property(nonatomic) CGFloat fontSize;
@property(nonatomic) SKLabelVerticalAlignmentMode verticalAlignmentMode;
@property(nonatomic) SKLabelHorizontalAlignmentMode horizontalAlignmentMode;
@property(nonatomic) CGFloat preferredMaxLayoutWidth;
@property(nonatomic) NSLineBreakMode lineBreakMode;
@property(nonatomic) NSInteger numberOfLines;
@property(nonatomic, strong, nullable) UIColor *color;
@property(nonatomic) CGFloat colorBlendFactor;
@property(nonatomic) SKBlendMode blendMode;
@end

@interface SKVideoNode : SKNode
+ (SKVideoNode *)videoNodeWithFileNamed:(NSString *)videoFile;
+ (SKVideoNode *)videoNodeWithAVPlayer:(AVPlayer *)player;
+ (SKVideoNode *)videoNodeWithURL:(NSURL *)videoURL;
- (instancetype)initWithAVPlayer:(AVPlayer *)player NS_SWIFT_NAME(init(avPlayer:));
- (instancetype)initWithFileNamed:(NSString *)videoFile NS_SWIFT_NAME(init(fileNamed:));
- (instancetype)initWithURL:(NSURL *)url NS_SWIFT_NAME(init(url:));
- (instancetype)initWithVideoFileNamed:(NSString *)videoFile NS_SWIFT_NAME(init(videoFileNamed:));
- (instancetype)initWithVideoURL:(NSURL *)url NS_SWIFT_NAME(init(videoURL:));
@property(nonatomic) CGPoint anchorPoint;
@property(nonatomic) CGSize size;
- (void)play;
- (void)pause;
+ (SKVideoNode *)videoNodeWithVideoFileNamed:(NSString *)videoFile;
+ (SKVideoNode *)videoNodeWithVideoURL:(NSURL *)videoURL;
@end

@interface SKTileMapNode : SKNode
- (instancetype)initWithTileSet:(SKTileSet *)tileSet columns:(NSUInteger)columns rows:(NSUInteger)rows tileSize:(CGSize)tileSize NS_SWIFT_NAME(init(tileSet:columns:rows:tileSize:));
- (instancetype)initWithTileSet:(SKTileSet *)tileSet columns:(NSUInteger)columns rows:(NSUInteger)rows tileSize:(CGSize)tileSize fillWithTileGroup:(SKTileGroup *)tileGroup NS_SWIFT_NAME(init(tileSet:columns:rows:tileSize:fillWith:));
- (instancetype)initWithTileSet:(SKTileSet *)tileSet columns:(NSUInteger)columns rows:(NSUInteger)rows tileSize:(CGSize)tileSize tileGroupLayout:(NSArray<SKTileGroup *> *)tileGroupLayout NS_SWIFT_NAME(init(tileSet:columns:rows:tileSize:tileGroupLayout:));
+ (instancetype)tileMapNodeWithTileSet:(SKTileSet *)tileSet columns:(NSUInteger)columns rows:(NSUInteger)rows tileSize:(CGSize)tileSize;
+ (instancetype)tileMapNodeWithTileSet:(SKTileSet *)tileSet columns:(NSUInteger)columns rows:(NSUInteger)rows tileSize:(CGSize)tileSize fillWithTileGroup:(SKTileGroup *)tileGroup;
+ (instancetype)tileMapNodeWithTileSet:(SKTileSet *)tileSet columns:(NSUInteger)columns rows:(NSUInteger)rows tileSize:(CGSize)tileSize tileGroupLayout:(NSArray<SKTileGroup *> *)tileGroupLayout;
@property(nonatomic) BOOL enableAutomapping;
- (void)fillWithTileGroup:(nullable SKTileGroup *)tileGroup NS_SWIFT_NAME(fill(with:));
- (void)setTileGroup:(SKTileGroup *)tileGroup andTileDefinition:(SKTileDefinition *)tileDefinition forColumn:(NSUInteger)column row:(NSUInteger)row NS_SWIFT_NAME(setTileGroup(_:andTileDefinition:forColumn:row:));
- (void)setTileGroup:(nullable SKTileGroup *)tileGroup forColumn:(NSUInteger)column row:(NSUInteger)row NS_SWIFT_NAME(setTileGroup(_:forColumn:row:));
@property(nonatomic) CGPoint anchorPoint;
@property(nonatomic) CGSize tileSize;
@property(nonatomic, strong) SKTileSet *tileSet;
@property(nonatomic) NSUInteger numberOfColumns;
@property(nonatomic) NSUInteger numberOfRows;
- (CGPoint)centerOfTileAtColumn:(NSUInteger)column row:(NSUInteger)row NS_SWIFT_NAME(centerOfTile(atColumn:row:));
- (NSUInteger)tileColumnIndexFromPosition:(CGPoint)position NS_SWIFT_NAME(tileColumnIndex(fromPosition:));
- (nullable SKTileDefinition *)tileDefinitionAtColumn:(NSUInteger)column row:(NSUInteger)row NS_SWIFT_NAME(tileDefinition(atColumn:row:));
- (nullable SKTileGroup *)tileGroupAtColumn:(NSUInteger)column row:(NSUInteger)row NS_SWIFT_NAME(tileGroup(atColumn:row:));
- (NSUInteger)tileRowIndexFromPosition:(CGPoint)position NS_SWIFT_NAME(tileRowIndex(fromPosition:));
@property(nonatomic, readonly) CGSize mapSize;
@property(nonatomic, strong) UIColor *color;
@property(nonatomic) CGFloat colorBlendFactor;
@property(nonatomic) uint32_t lightingBitMask;
@property(nonatomic) SKBlendMode blendMode;
@property(nonatomic, strong, nullable) SKShader *shader;
@property(nonatomic, copy) NSDictionary<NSString *,SKAttributeValue *> *attributeValues;
- (void)setValue:(SKAttributeValue *)value forAttributeNamed:(NSString *)key NS_SWIFT_NAME(setValue(_:forAttribute:));
- (nullable SKAttributeValue *)valueForAttributeNamed:(NSString *)key NS_SWIFT_NAME(value(forAttributeNamed:));
@end

@interface SKAudioNode : SKNode
- (instancetype)initWithAVAudioNode:(nullable AVAudioNode *)node NS_SWIFT_NAME(init(avAudioNode:));
- (instancetype)initWithFileNamed:(NSString *)name NS_SWIFT_NAME(init(fileNamed:));
- (instancetype)initWithURL:(NSURL *)url NS_SWIFT_NAME(init(url:));
@property(nonatomic, strong, nullable) AVAudioNode *avAudioNode;
@property(nonatomic, assign, getter=isPositional) BOOL positional;
@property(nonatomic, assign) BOOL autoplayLooped;
@end

@interface SKLightNode : SKNode
@property(nonatomic, getter=isEnabled) BOOL enabled;
@property(nonatomic) uint32_t categoryBitMask;
@property(nonatomic, strong) UIColor *ambientColor;
@property(nonatomic, strong) UIColor *lightColor;
@property(nonatomic, strong) UIColor *shadowColor;
@property(nonatomic) CGFloat falloff;
@end

@interface SKFieldNode : SKNode
+ (SKFieldNode *)dragField;
+ (SKFieldNode *)electricField;
+ (SKFieldNode *)linearGravityFieldWithVector:(vector_float3)direction NS_SWIFT_NAME(linearGravityField(withVector:));
+ (SKFieldNode *)magneticField;
+ (SKFieldNode *)noiseFieldWithSmoothness:(CGFloat)smoothness animationSpeed:(CGFloat)speed NS_SWIFT_NAME(noiseField(withSmoothness:animationSpeed:));
+ (SKFieldNode *)radialGravityField;
+ (SKFieldNode *)springField;
+ (SKFieldNode *)turbulenceFieldWithSmoothness:(CGFloat)smoothness animationSpeed:(CGFloat)speed NS_SWIFT_NAME(turbulenceField(withSmoothness:animationSpeed:));
+ (SKFieldNode *)velocityFieldWithTexture:(SKTexture *)velocityTexture NS_SWIFT_NAME(velocityField(with:));
+ (SKFieldNode *)velocityFieldWithVector:(vector_float3)direction NS_SWIFT_NAME(velocityField(withVector:));
+ (SKFieldNode *)vortexField;
+ (SKFieldNode *)customFieldWithEvaluationBlock:(SKFieldForceEvaluator)block NS_SWIFT_NAME(customField(evaluationBlock:));
@property(nonatomic, getter=isEnabled) BOOL enabled;
@property(nonatomic, getter=isExclusive) BOOL exclusive;
@property(nonatomic, strong, nullable) SKRegion *region;
@property(nonatomic) float minimumRadius;
@property(nonatomic) uint32_t categoryBitMask;
@property(nonatomic) float strength;
@property(nonatomic) float falloff;
@property(nonatomic) float animationSpeed;
@property(nonatomic) float smoothness;
@property(nonatomic) vector_float3 direction;
@property(nonatomic, strong, nullable) SKTexture *texture;
@end

@interface SKCropNode : SKNode
@property(nonatomic, strong, nullable) SKNode *maskNode;
@end

@interface SKView : UIView
@property(nonatomic, readonly, nullable) SKScene *scene;
- (void)presentScene:(nullable SKScene *)scene NS_SWIFT_NAME(presentScene(_:));
- (void)presentScene:(SKScene *)scene transition:(SKTransition *)transition NS_SWIFT_NAME(presentScene(_:transition:));
@property(nonatomic, getter=isPaused) BOOL paused;
@property(nonatomic) NSInteger preferredFramesPerSecond;
@property(nonatomic, weak, nullable) NSObject<SKViewDelegate> *delegate;
@property(nonatomic) NSInteger frameInterval;
@property(nonatomic) float preferredFrameRate;
@property(nonatomic) BOOL ignoresSiblingOrder;
@property(nonatomic) BOOL shouldCullNonVisibleNodes;
@property(nonatomic) BOOL allowsTransparency;
@property(nonatomic, getter=isAsynchronous) BOOL asynchronous;
@property(nonatomic) BOOL showsFPS;
@property(nonatomic) BOOL showsNodeCount;
@property(nonatomic) BOOL showsDrawCount;
@property(nonatomic) BOOL showsQuadCount;
@property(nonatomic) BOOL showsPhysics;
@property(nonatomic) BOOL showsFields;
- (CGPoint)convertPoint:(CGPoint)point fromScene:(SKScene *)scene NS_SWIFT_NAME(convert(_:from:));
- (CGPoint)convertPoint:(CGPoint)point toScene:(SKScene *)scene NS_SWIFT_NAME(convert(_:to:));
- (nullable SKTexture *)textureFromNode:(SKNode *)node crop:(CGRect)crop NS_SWIFT_NAME(texture(from:crop:));
- (nullable SKTexture *)textureFromNode:(SKNode *)node NS_SWIFT_NAME(texture(from:));
@property(nonatomic) BOOL disableDepthStencilBuffer;
@end

@interface SKTransition : NSObject <NSCopying>
+ (SKTransition *)crossFadeWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(crossFade(withDuration:));
+ (SKTransition *)doorsCloseHorizontalWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(doorsCloseHorizontal(withDuration:));
+ (SKTransition *)doorsCloseVerticalWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(doorsCloseVertical(withDuration:));
+ (SKTransition *)doorsOpenHorizontalWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(doorsOpenHorizontal(withDuration:));
+ (SKTransition *)doorsOpenVerticalWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(doorsOpenVertical(withDuration:));
+ (SKTransition *)doorwayWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(doorway(withDuration:));
+ (SKTransition *)fadeWithColor:(UIColor *)color duration:(NSTimeInterval)sec NS_SWIFT_NAME(fade(with:duration:));
+ (SKTransition *)fadeWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(fade(withDuration:));
+ (SKTransition *)flipHorizontalWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(flipHorizontal(withDuration:));
+ (SKTransition *)flipVerticalWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(flipVertical(withDuration:));
+ (SKTransition *)moveInWithDirection:(SKTransitionDirection)direction duration:(NSTimeInterval)sec NS_SWIFT_NAME(moveIn(with:duration:));
+ (SKTransition *)pushWithDirection:(SKTransitionDirection)direction duration:(NSTimeInterval)sec NS_SWIFT_NAME(push(with:duration:));
+ (SKTransition *)revealWithDirection:(SKTransitionDirection)direction duration:(NSTimeInterval)sec NS_SWIFT_NAME(reveal(with:duration:));
+ (SKTransition *)transitionWithCIFilter:(CIFilter *)filter duration:(NSTimeInterval)sec NS_SWIFT_NAME(init(ciFilter:duration:));
@property(nonatomic) BOOL pausesIncomingScene;
@property(nonatomic) BOOL pausesOutgoingScene;
@end

@interface SKTexture : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)textureWithImageNamed:(NSString *)name NS_SWIFT_NAME(init(imageNamed:));
+ (instancetype)textureWithRect:(CGRect)rect inTexture:(SKTexture *)texture NS_SWIFT_NAME(init(rect:in:));
+ (instancetype)textureWithImage:(UIImage *)image NS_SWIFT_NAME(init(image:));
+ (instancetype)textureWithCGImage:(CGImageRef)image NS_SWIFT_NAME(init(cgImage:));
- (instancetype)textureByApplyingCIFilter:(CIFilter *)filter NS_SWIFT_NAME(applying(_:));
+ (instancetype)textureWithData:(NSData *)pixelData size:(CGSize)size NS_SWIFT_NAME(init(data:size:));
+ (instancetype)textureWithData:(NSData *)pixelData size:(CGSize)size rowLength:(unsigned int)rowLength alignment:(unsigned int)alignment NS_SWIFT_NAME(init(data:size:rowLength:alignment:));
+ (instancetype)textureWithData:(NSData *)pixelData size:(CGSize)size flipped:(BOOL)flipped NS_SWIFT_NAME(init(data:size:flipped:));
- (instancetype)textureByGeneratingNormalMap;
- (instancetype)textureByGeneratingNormalMapWithSmoothness:(CGFloat)smoothness contrast:(CGFloat)contrast NS_SWIFT_NAME(generatingNormalMap(withSmoothness:contrast:));
+ (instancetype)textureVectorNoiseWithSmoothness:(CGFloat)smoothness size:(CGSize)size NS_SWIFT_NAME(init(vectorNoiseWithSmoothness:size:));
+ (instancetype)textureNoiseWithSmoothness:(CGFloat)smoothness size:(CGSize)size grayscale:(BOOL)grayscale NS_SWIFT_NAME(init(noiseWithSmoothness:size:grayscale:));
- (CGSize)size;
- (CGRect)textureRect;
@property(nonatomic) SKTextureFilteringMode filteringMode;
@property(nonatomic) BOOL usesMipmaps;
- (CGImageRef)CGImage;
- (void)preloadWithCompletionHandler:(void (^)(void))completionHandler NS_SWIFT_NAME(preload(completionHandler:));
+ (void)preloadTextures:(NSArray<SKTexture *> *)textures withCompletionHandler:(void (^)(void))completionHandler NS_SWIFT_NAME(preload(_:withCompletionHandler:));
@end

@interface SKTextureAtlas : NSObject <NSSecureCoding>
- (SKTexture *)textureNamed:(NSString *)name NS_SWIFT_NAME(textureNamed(_:));
+ (instancetype)atlasNamed:(NSString *)name NS_SWIFT_NAME(init(named:));
+ (instancetype)atlasWithDictionary:(NSDictionary<NSString *,id> *)properties NS_SWIFT_NAME(init(dictionary:));
- (void)preloadWithCompletionHandler:(void (^)(void))completionHandler NS_SWIFT_NAME(preload(completionHandler:));
+ (void)preloadTextureAtlases:(NSArray<SKTextureAtlas *> *)textureAtlases withCompletionHandler:(void (^)(void))completionHandler NS_SWIFT_NAME(preloadTextureAtlases(_:withCompletionHandler:));
+ (void)preloadTextureAtlasesNamed:(NSArray<NSString *> *)atlasNames withCompletionHandler:(void (^)(NSError *error, NSArray<SKTextureAtlas *> *foundAtlases))completionHandler NS_SWIFT_NAME(preloadTextureAtlasesNamed(_:withCompletionHandler:));
@property(nonatomic, readonly) NSArray<NSString *> *textureNames;
@end

@interface SKMutableTexture : SKTexture
+ (instancetype)mutableTextureWithSize:(CGSize)size;
- (instancetype)initWithSize:(CGSize)size pixelFormat:(int)format NS_SWIFT_NAME(init(size:pixelFormat:));
- (instancetype)initWithSize:(CGSize)size NS_SWIFT_NAME(init(size:));
- (void)modifyPixelDataWithBlock:(void (^)(void *pixelData, size_t lengthInBytes))block NS_SWIFT_NAME(modifyPixelData(_:));
@end

@interface SKAction : NSObject <NSCopying, NSSecureCoding>
+ (SKAction *)moveByX:(CGFloat)deltaX y:(CGFloat)deltaY duration:(NSTimeInterval)duration NS_SWIFT_NAME(moveBy(x:y:duration:));
+ (SKAction *)moveBy:(CGVector)delta duration:(NSTimeInterval)duration NS_SWIFT_NAME(move(by:duration:));
+ (SKAction *)moveTo:(CGPoint)location duration:(NSTimeInterval)duration NS_SWIFT_NAME(move(to:duration:));
+ (SKAction *)moveToX:(CGFloat)x duration:(NSTimeInterval)duration NS_SWIFT_NAME(moveTo(x:duration:));
+ (SKAction *)moveToY:(CGFloat)y duration:(NSTimeInterval)duration NS_SWIFT_NAME(moveTo(y:duration:));
+ (SKAction *)followPath:(CGPathRef)path duration:(NSTimeInterval)duration NS_SWIFT_NAME(follow(_:duration:));
+ (SKAction *)followPath:(CGPathRef)path speed:(CGFloat)speed NS_SWIFT_NAME(follow(_:speed:));
+ (SKAction *)followPath:(CGPathRef)path asOffset:(BOOL)offset orientToPath:(BOOL)orient duration:(NSTimeInterval)duration NS_SWIFT_NAME(follow(_:asOffset:orientToPath:duration:));
+ (SKAction *)followPath:(CGPathRef)path asOffset:(BOOL)offset orientToPath:(BOOL)orient speed:(CGFloat)speed NS_SWIFT_NAME(follow(_:asOffset:orientToPath:speed:));
+ (SKAction *)rotateByAngle:(CGFloat)radians duration:(NSTimeInterval)duration NS_SWIFT_NAME(rotate(byAngle:duration:));
+ (SKAction *)rotateToAngle:(CGFloat)radians duration:(NSTimeInterval)duration NS_SWIFT_NAME(rotate(toAngle:duration:));
+ (SKAction *)rotateToAngle:(CGFloat)radians duration:(NSTimeInterval)duration shortestUnitArc:(BOOL)shortestUnitArc NS_SWIFT_NAME(rotate(toAngle:duration:shortestUnitArc:));
+ (SKAction *)speedBy:(CGFloat)speed duration:(NSTimeInterval)duration NS_SWIFT_NAME(speed(by:duration:));
+ (SKAction *)speedTo:(CGFloat)speed duration:(NSTimeInterval)duration NS_SWIFT_NAME(speed(to:duration:));
+ (SKAction *)scaleBy:(CGFloat)scale duration:(NSTimeInterval)duration NS_SWIFT_NAME(scale(by:duration:));
+ (SKAction *)scaleToSize:(CGSize)size duration:(NSTimeInterval)duration NS_SWIFT_NAME(scale(to:duration:));
+ (SKAction *)scaleTo:(CGFloat)scale duration:(NSTimeInterval)duration NS_SWIFT_NAME(scale(to:duration:));
+ (SKAction *)scaleXBy:(CGFloat)xScale y:(CGFloat)yScale duration:(NSTimeInterval)duration NS_SWIFT_NAME(scaleX(by:y:duration:));
+ (SKAction *)scaleXTo:(CGFloat)xScale y:(CGFloat)yScale duration:(NSTimeInterval)duration NS_SWIFT_NAME(scaleX(to:y:duration:));
+ (SKAction *)scaleXTo:(CGFloat)scale duration:(NSTimeInterval)duration NS_SWIFT_NAME(scaleX(to:duration:));
+ (SKAction *)scaleYTo:(CGFloat)scale duration:(NSTimeInterval)duration NS_SWIFT_NAME(scaleY(to:duration:));
+ (SKAction *)fadeInWithDuration:(NSTimeInterval)duration NS_SWIFT_NAME(fadeIn(withDuration:));
+ (SKAction *)fadeOutWithDuration:(NSTimeInterval)duration NS_SWIFT_NAME(fadeOut(withDuration:));
+ (SKAction *)fadeAlphaBy:(CGFloat)factor duration:(NSTimeInterval)duration NS_SWIFT_NAME(fadeAlpha(by:duration:));
+ (SKAction *)fadeAlphaTo:(CGFloat)alpha duration:(NSTimeInterval)duration NS_SWIFT_NAME(fadeAlpha(to:duration:));
+ (SKAction *)resizeByWidth:(CGFloat)width height:(CGFloat)height duration:(NSTimeInterval)duration NS_SWIFT_NAME(resize(byWidth:height:duration:));
+ (SKAction *)resizeToHeight:(CGFloat)height duration:(NSTimeInterval)duration NS_SWIFT_NAME(resize(toHeight:duration:));
+ (SKAction *)resizeToWidth:(CGFloat)width duration:(NSTimeInterval)duration NS_SWIFT_NAME(resize(toWidth:duration:));
+ (SKAction *)resizeToWidth:(CGFloat)width height:(CGFloat)height duration:(NSTimeInterval)duration NS_SWIFT_NAME(resize(toWidth:height:duration:));
+ (SKAction *)setTexture:(SKTexture *)texture NS_SWIFT_NAME(setTexture(_:));
+ (SKAction *)setTexture:(SKTexture *)texture resize:(BOOL)resize NS_SWIFT_NAME(setTexture(_:resize:));
+ (SKAction *)animateWithTextures:(NSArray<SKTexture *> *)textures timePerFrame:(NSTimeInterval)sec NS_SWIFT_NAME(animate(with:timePerFrame:));
+ (SKAction *)animateWithTextures:(NSArray<SKTexture *> *)textures timePerFrame:(NSTimeInterval)sec resize:(BOOL)resize restore:(BOOL)restore NS_SWIFT_NAME(animate(with:timePerFrame:resize:restore:));
+ (nullable SKAction *)warpTo:(SKWarpGeometry *)warp duration:(NSTimeInterval)duration NS_SWIFT_NAME(warp(to:duration:));
+ (nullable SKAction *)animateWithWarps:(NSArray<SKWarpGeometry *> *)warps times:(NSArray<NSNumber *> *)times NS_SWIFT_NAME(animate(withWarps:times:));
+ (nullable SKAction *)animateWithWarps:(NSArray<SKWarpGeometry *> *)warps times:(NSArray<NSNumber *> *)times restore:(BOOL)restore NS_SWIFT_NAME(animate(withWarps:times:restore:));
+ (SKAction *)setNormalTexture:(SKTexture *)texture NS_SWIFT_NAME(setNormalTexture(_:));
+ (SKAction *)setNormalTexture:(SKTexture *)texture resize:(BOOL)resize NS_SWIFT_NAME(setNormalTexture(_:resize:));
+ (SKAction *)animateWithNormalTextures:(NSArray<SKTexture *> *)textures timePerFrame:(NSTimeInterval)sec NS_SWIFT_NAME(animate(withNormalTextures:timePerFrame:));
+ (SKAction *)animateWithNormalTextures:(NSArray<SKTexture *> *)textures timePerFrame:(NSTimeInterval)sec resize:(BOOL)resize restore:(BOOL)restore NS_SWIFT_NAME(animate(withNormalTextures:timePerFrame:resize:restore:));
+ (SKAction *)colorizeWithColor:(UIColor *)color colorBlendFactor:(CGFloat)colorBlendFactor duration:(NSTimeInterval)duration NS_SWIFT_NAME(colorize(with:colorBlendFactor:duration:));
+ (SKAction *)colorizeWithColorBlendFactor:(CGFloat)colorBlendFactor duration:(NSTimeInterval)sec NS_SWIFT_NAME(colorize(withColorBlendFactor:duration:));
+ (SKAction *)applyForce:(CGVector)force duration:(NSTimeInterval)duration NS_SWIFT_NAME(applyForce(_:duration:));
+ (SKAction *)applyTorque:(CGFloat)torque duration:(NSTimeInterval)duration NS_SWIFT_NAME(applyTorque(_:duration:));
+ (SKAction *)applyForce:(CGVector)force atPoint:(CGPoint)point duration:(NSTimeInterval)duration NS_SWIFT_NAME(applyForce(_:at:duration:));
+ (SKAction *)applyImpulse:(CGVector)impulse duration:(NSTimeInterval)duration NS_SWIFT_NAME(applyImpulse(_:duration:));
+ (SKAction *)applyAngularImpulse:(CGFloat)impulse duration:(NSTimeInterval)duration NS_SWIFT_NAME(applyAngularImpulse(_:duration:));
+ (SKAction *)applyImpulse:(CGVector)impulse atPoint:(CGPoint)point duration:(NSTimeInterval)duration NS_SWIFT_NAME(applyImpulse(_:at:duration:));
+ (SKAction *)changeChargeTo:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeCharge(to:duration:));
+ (SKAction *)changeChargeBy:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeCharge(by:duration:));
+ (SKAction *)changeMassTo:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeMass(to:duration:));
+ (SKAction *)changeMassBy:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeMass(by:duration:));
+ (SKAction *)strengthTo:(float)strength duration:(NSTimeInterval)duration NS_SWIFT_NAME(strength(to:duration:));
+ (SKAction *)strengthBy:(float)strength duration:(NSTimeInterval)duration NS_SWIFT_NAME(strength(by:duration:));
+ (SKAction *)falloffTo:(float)falloff duration:(NSTimeInterval)duration NS_SWIFT_NAME(falloff(to:duration:));
+ (SKAction *)falloffBy:(float)falloff duration:(NSTimeInterval)duration NS_SWIFT_NAME(falloff(by:duration:));
- (SKAction *)reversedAction;
+ (SKAction *)playSoundFileNamed:(NSString *)soundFile waitForCompletion:(BOOL)wait NS_SWIFT_NAME(playSoundFileNamed(_:waitForCompletion:));
+ (SKAction *)play;
+ (SKAction *)pause;
+ (SKAction *)stop;
+ (SKAction *)changePlaybackRateTo:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changePlaybackRate(to:duration:));
+ (SKAction *)changePlaybackRateBy:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changePlaybackRate(by:duration:));
+ (SKAction *)changeVolumeTo:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeVolume(to:duration:));
+ (SKAction *)changeVolumeBy:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeVolume(by:duration:));
+ (SKAction *)changeObstructionTo:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeObstruction(to:duration:));
+ (SKAction *)changeObstructionBy:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeObstruction(by:duration:));
+ (SKAction *)changeOcclusionTo:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeOcclusion(to:duration:));
+ (SKAction *)changeOcclusionBy:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeOcclusion(by:duration:));
+ (SKAction *)changeReverbTo:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeReverb(to:duration:));
+ (SKAction *)changeReverbBy:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(changeReverb(by:duration:));
+ (SKAction *)stereoPanTo:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(stereoPan(to:duration:));
+ (SKAction *)stereoPanBy:(float)v duration:(NSTimeInterval)duration NS_SWIFT_NAME(stereoPan(by:duration:));
+ (SKAction *)removeFromParent;
+ (SKAction *)runAction:(SKAction *)action onChildWithName:(NSString *)name NS_SWIFT_NAME(run(_:onChildWithName:));
+ (SKAction *)group:(NSArray<SKAction *> *)actions NS_SWIFT_NAME(group(_:));
+ (SKAction *)sequence:(NSArray<SKAction *> *)actions NS_SWIFT_NAME(sequence(_:));
+ (SKAction *)repeatAction:(SKAction *)action count:(NSUInteger)count NS_SWIFT_NAME(repeat(_:count:));
+ (SKAction *)repeatActionForever:(SKAction *)action NS_SWIFT_NAME(repeatForever(_:));
+ (SKAction *)waitForDuration:(NSTimeInterval)duration NS_SWIFT_NAME(wait(forDuration:));
+ (SKAction *)waitForDuration:(NSTimeInterval)duration withRange:(NSTimeInterval)durationRange NS_SWIFT_NAME(wait(forDuration:withRange:));
+ (SKAction *)reachTo:(CGPoint)position rootNode:(SKNode *)root duration:(NSTimeInterval)duration NS_SWIFT_NAME(reach(to:rootNode:duration:));
+ (SKAction *)reachTo:(CGPoint)position rootNode:(SKNode *)root velocity:(CGFloat)velocity NS_SWIFT_NAME(reach(to:rootNode:velocity:));
+ (SKAction *)reachToNode:(SKNode *)node rootNode:(SKNode *)root duration:(NSTimeInterval)sec NS_SWIFT_NAME(reach(to:rootNode:duration:));
+ (SKAction *)reachToNode:(SKNode *)node rootNode:(SKNode *)root velocity:(CGFloat)velocity NS_SWIFT_NAME(reach(to:rootNode:velocity:));
+ (nullable SKAction *)actionNamed:(NSString *)name NS_SWIFT_NAME(init(named:));
+ (nullable SKAction *)actionNamed:(NSString *)name duration:(NSTimeInterval)duration NS_SWIFT_NAME(init(named:duration:));
+ (SKAction *)customActionWithDuration:(NSTimeInterval)duration actionBlock:(void (^)(SKNode *node, CGFloat elapsedTime))block NS_SWIFT_NAME(customAction(withDuration:actionBlock:));
+ (SKAction *)performSelector:(SEL)selector onTarget:(id)target NS_SWIFT_NAME(perform(_:onTarget:));
+ (SKAction *)runBlock:(dispatch_block_t)block NS_SWIFT_NAME(run(_:));
+ (SKAction *)runBlock:(dispatch_block_t)block queue:(dispatch_queue_t)queue NS_SWIFT_NAME(run(_:queue:));
+ (SKAction *)unhide;
+ (SKAction *)hide;
@property(nonatomic) NSTimeInterval duration;
@property(nonatomic) SKActionTimingMode timingMode;
@property(nonatomic, copy, null_resettable) SKActionTimingFunction timingFunction;
@property(nonatomic) CGFloat speed;
+ (nullable SKAction *)actionNamed:(NSString *)name fromURL:(NSURL *)url NS_SWIFT_NAME(init(named:from:));
+ (nullable SKAction *)actionNamed:(NSString *)name fromURL:(NSURL *)url duration:(NSTimeInterval)duration NS_SWIFT_NAME(init(named:from:duration:));
@end

@interface SKConstraint : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)positionX:(SKRange *)xRange Y:(SKRange *)yRange NS_SWIFT_NAME(positionX(_:y:));
+ (instancetype)positionX:(SKRange *)range NS_SWIFT_NAME(positionX(_:));
+ (instancetype)positionY:(SKRange *)range NS_SWIFT_NAME(positionY(_:));
+ (instancetype)orientToNode:(SKNode *)node offset:(SKRange *)radians NS_SWIFT_NAME(orient(to:offset:));
+ (instancetype)orientToPoint:(CGPoint)point offset:(SKRange *)radians NS_SWIFT_NAME(orient(to:offset:));
+ (instancetype)orientToPoint:(CGPoint)point inNode:(SKNode *)node offset:(SKRange *)radians NS_SWIFT_NAME(orient(to:in:offset:));
+ (instancetype)zRotation:(SKRange *)zRange NS_SWIFT_NAME(zRotation(_:));
+ (instancetype)distance:(SKRange *)range toNode:(SKNode *)node NS_SWIFT_NAME(distance(_:to:));
+ (instancetype)distance:(SKRange *)range toPoint:(CGPoint)point NS_SWIFT_NAME(distance(_:to:));
+ (instancetype)distance:(SKRange *)range toPoint:(CGPoint)point inNode:(SKNode *)node NS_SWIFT_NAME(distance(_:to:in:));
@property(nonatomic, strong, nullable) SKNode *referenceNode;
@property(nonatomic) BOOL enabled;
@end

@interface SKReachConstraints : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithLowerAngleLimit:(CGFloat)lowerAngleLimit upperAngleLimit:(CGFloat)upperAngleLimit NS_SWIFT_NAME(init(lowerAngleLimit:upperAngleLimit:));
@property(nonatomic, assign) CGFloat lowerAngleLimit;
@property(nonatomic, assign) CGFloat upperAngleLimit;
@end

@interface SKKeyframeSequence : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithKeyframeValues:(NSArray *)values times:(NSArray<NSNumber *> *)times NS_SWIFT_NAME(init(keyframeValues:times:));
- (instancetype)initWithCapacity:(NSUInteger)numItems NS_SWIFT_NAME(init(capacity:));
- (void)addKeyframeValue:(id)value time:(CGFloat)time NS_SWIFT_NAME(addKeyframeValue(_:time:));
- (void)removeKeyframeAtIndex:(NSUInteger)index NS_SWIFT_NAME(removeKeyframe(at:));
- (void)removeLastKeyframe;
- (void)setKeyframeTime:(CGFloat)time forIndex:(NSUInteger)index NS_SWIFT_NAME(setKeyframeTime(_:for:));
- (void)setKeyframeValue:(id)value forIndex:(NSUInteger)index NS_SWIFT_NAME(setKeyframeValue(_:for:));
- (void)setKeyframeValue:(id)value time:(CGFloat)time forIndex:(NSUInteger)index NS_SWIFT_NAME(setKeyframeValue(_:time:for:));
- (nullable id)sampleAtTime:(CGFloat)time NS_SWIFT_NAME(sample(atTime:));
- (NSUInteger)count;
- (CGFloat)getKeyframeTimeForIndex:(NSUInteger)index NS_SWIFT_NAME(getKeyframeTime(for:));
- (id)getKeyframeValueForIndex:(NSUInteger)index NS_SWIFT_NAME(getKeyframeValue(for:));
@property(nonatomic) SKInterpolationMode interpolationMode;
@property(nonatomic) SKRepeatMode repeatMode;
@end

@interface SKRange : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)rangeWithLowerLimit:(CGFloat)lower upperLimit:(CGFloat)upper;
+ (instancetype)rangeWithValue:(CGFloat)value variance:(CGFloat)variance NS_SWIFT_NAME(init(value:variance:));
+ (instancetype)rangeWithNoLimits;
+ (instancetype)rangeWithLowerLimit:(CGFloat)lower NS_SWIFT_NAME(init(lowerLimit:));
+ (instancetype)rangeWithUpperLimit:(CGFloat)upper NS_SWIFT_NAME(init(upperLimit:));
+ (instancetype)rangeWithConstantValue:(CGFloat)value NS_SWIFT_NAME(init(constantValue:));
- (instancetype)initWithLowerLimit:(CGFloat)lower upperLimit:(CGFloat)upper NS_SWIFT_NAME(init(lowerLimit:upperLimit:));
@property(nonatomic) CGFloat lowerLimit;
@property(nonatomic) CGFloat upperLimit;
@end

@interface SKRegion : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)infiniteRegion;
- (instancetype)initWithSize:(CGSize)size NS_SWIFT_NAME(init(size:));
- (instancetype)initWithRadius:(float)radius NS_SWIFT_NAME(init(radius:));
- (instancetype)initWithPath:(CGPathRef)path NS_SWIFT_NAME(init(path:));
- (instancetype)inverseRegion;
- (instancetype)regionByDifferenceFromRegion:(SKRegion *)region NS_SWIFT_NAME(byDifference(from:));
- (instancetype)regionByIntersectionWithRegion:(SKRegion *)region NS_SWIFT_NAME(byIntersection(with:));
- (instancetype)regionByUnionWithRegion:(SKRegion *)region NS_SWIFT_NAME(byUnion(with:));
@property(nonatomic, readonly, nullable) CGPathRef path;
- (BOOL)containsPoint:(CGPoint)point NS_SWIFT_NAME(contains(_:));
@end

@interface SKPhysicsWorld : NSObject <NSSecureCoding>
@property(nonatomic) CGVector gravity;
@property(nonatomic) CGFloat speed;
- (void)addJoint:(SKPhysicsJoint *)joint NS_SWIFT_NAME(add(_:));
- (void)removeAllJoints;
- (void)removeJoint:(SKPhysicsJoint *)joint NS_SWIFT_NAME(remove(_:));
@property(nonatomic, assign, nullable) id<SKPhysicsContactDelegate> contactDelegate;
- (nullable SKPhysicsBody *)bodyAlongRayStart:(CGPoint)start end:(CGPoint)end NS_SWIFT_NAME(body(alongRayStart:end:));
- (nullable SKPhysicsBody *)bodyAtPoint:(CGPoint)point NS_SWIFT_NAME(body(at:));
- (nullable SKPhysicsBody *)bodyInRect:(CGRect)rect NS_SWIFT_NAME(body(in:));
- (void)enumerateBodiesAlongRayStart:(CGPoint)start end:(CGPoint)end usingBlock:(void (^)(SKPhysicsBody *body, CGPoint point, CGVector normal, BOOL *stop))block NS_SWIFT_NAME(enumerateBodies(alongRayStart:end:using:));
- (void)enumerateBodiesAtPoint:(CGPoint)point usingBlock:(void (^)(SKPhysicsBody *body, BOOL *stop))block NS_SWIFT_NAME(enumerateBodies(at:using:));
- (void)enumerateBodiesInRect:(CGRect)rect usingBlock:(void (^)(SKPhysicsBody *body, BOOL *stop))block NS_SWIFT_NAME(enumerateBodies(in:using:));
- (vector_float3)sampleFieldsAt:(vector_float3)position NS_SWIFT_NAME(sampleFields(at:));
@end

@interface SKPhysicsBody : NSObject <NSCopying, NSSecureCoding>
+ (SKPhysicsBody *)bodyWithCircleOfRadius:(CGFloat)r NS_SWIFT_NAME(init(circleOfRadius:));
+ (SKPhysicsBody *)bodyWithCircleOfRadius:(CGFloat)r center:(CGPoint)center NS_SWIFT_NAME(init(circleOfRadius:center:));
+ (SKPhysicsBody *)bodyWithRectangleOfSize:(CGSize)s NS_SWIFT_NAME(init(rectangleOf:));
+ (SKPhysicsBody *)bodyWithRectangleOfSize:(CGSize)s center:(CGPoint)center NS_SWIFT_NAME(init(rectangleOf:center:));
+ (SKPhysicsBody *)bodyWithPolygonFromPath:(CGPathRef)path NS_SWIFT_NAME(init(polygonFrom:));
+ (SKPhysicsBody *)bodyWithTexture:(SKTexture *)texture size:(CGSize)size NS_SWIFT_NAME(init(texture:size:));
+ (SKPhysicsBody *)bodyWithTexture:(SKTexture *)texture alphaThreshold:(float)alphaThreshold size:(CGSize)size NS_SWIFT_NAME(init(texture:alphaThreshold:size:));
+ (SKPhysicsBody *)bodyWithBodies:(NSArray<SKPhysicsBody *> *)bodies NS_SWIFT_NAME(init(bodies:));
+ (SKPhysicsBody *)bodyWithEdgeLoopFromRect:(CGRect)rect NS_SWIFT_NAME(init(edgeLoopFrom:));
+ (SKPhysicsBody *)bodyWithEdgeFromPoint:(CGPoint)p1 toPoint:(CGPoint)p2 NS_SWIFT_NAME(init(edgeFrom:to:));
+ (SKPhysicsBody *)bodyWithEdgeLoopFromPath:(CGPathRef)path NS_SWIFT_NAME(init(edgeLoopFrom:));
+ (SKPhysicsBody *)bodyWithEdgeChainFromPath:(CGPathRef)path NS_SWIFT_NAME(init(edgeChainFrom:));
@property(nonatomic, assign) BOOL affectedByGravity;
@property(nonatomic) BOOL allowsRotation;
@property(nonatomic, getter=isDynamic) BOOL dynamic;
@property(nonatomic) CGFloat mass;
@property(nonatomic) CGFloat density;
@property(nonatomic, readonly) CGFloat area;
@property(nonatomic) CGFloat friction;
@property(nonatomic) CGFloat restitution;
@property(nonatomic, assign) CGFloat linearDamping;
@property(nonatomic, assign) CGFloat angularDamping;
@property(nonatomic, assign) uint32_t categoryBitMask;
@property(nonatomic, assign) uint32_t collisionBitMask;
@property(nonatomic) BOOL usesPreciseCollisionDetection;
@property(nonatomic, assign) uint32_t contactTestBitMask;
- (NSArray<SKPhysicsBody *> *)allContactedBodies;
- (void)applyForce:(CGVector)force NS_SWIFT_NAME(applyForce(_:));
- (void)applyTorque:(CGFloat)torque NS_SWIFT_NAME(applyTorque(_:));
- (void)applyForce:(CGVector)force atPoint:(CGPoint)point NS_SWIFT_NAME(applyForce(_:at:));
- (void)applyImpulse:(CGVector)impulse NS_SWIFT_NAME(applyImpulse(_:));
- (void)applyAngularImpulse:(CGFloat)impulse NS_SWIFT_NAME(applyAngularImpulse(_:));
- (void)applyImpulse:(CGVector)impulse atPoint:(CGPoint)point NS_SWIFT_NAME(applyImpulse(_:at:));
@property(nonatomic) CGVector velocity;
@property(nonatomic) CGFloat angularVelocity;
@property(nonatomic, getter=isResting) BOOL resting;
@property(nonatomic, weak, readonly, nullable) SKNode *node;
@property(nonatomic, readonly) NSArray<SKPhysicsJoint *> *joints;
@property(nonatomic, assign) uint32_t fieldBitMask;
@property(nonatomic) CGFloat charge;
@property(nonatomic) BOOL pinned;
@end

@interface SKPhysicsContact : NSObject
@property(nonatomic, readonly) SKPhysicsBody *bodyA;
@property(nonatomic, readonly) SKPhysicsBody *bodyB;
@property(nonatomic, readonly) CGPoint contactPoint;
@property(nonatomic, readonly) CGFloat collisionImpulse;
@property(nonatomic, readonly) CGVector contactNormal;
@end

@interface SKPhysicsJoint : NSObject <NSSecureCoding>
@property(nonatomic, strong) SKPhysicsBody *bodyA;
@property(nonatomic, strong) SKPhysicsBody *bodyB;
@property(nonatomic, readonly) CGVector reactionForce;
@property(nonatomic, readonly) CGFloat reactionTorque;
@end

@interface SKPhysicsJointFixed : SKPhysicsJoint
+ (SKPhysicsJointFixed *)jointWithBodyA:(SKPhysicsBody *)bodyA bodyB:(SKPhysicsBody *)bodyB anchor:(CGPoint)anchor NS_SWIFT_NAME(joint(withBodyA:bodyB:anchor:));
@end

@interface SKPhysicsJointLimit : SKPhysicsJoint
+ (SKPhysicsJointLimit *)jointWithBodyA:(SKPhysicsBody *)bodyA bodyB:(SKPhysicsBody *)bodyB anchorA:(CGPoint)anchorA anchorB:(CGPoint)anchorB NS_SWIFT_NAME(joint(withBodyA:bodyB:anchorA:anchorB:));
@property(nonatomic) CGFloat maxLength;
@end

@interface SKPhysicsJointPin : SKPhysicsJoint
+ (SKPhysicsJointPin *)jointWithBodyA:(SKPhysicsBody *)bodyA bodyB:(SKPhysicsBody *)bodyB anchor:(CGPoint)anchor NS_SWIFT_NAME(joint(withBodyA:bodyB:anchor:));
@property(nonatomic) CGFloat rotationSpeed;
@property(nonatomic) BOOL shouldEnableLimits;
@property(nonatomic) CGFloat lowerAngleLimit;
@property(nonatomic) CGFloat upperAngleLimit;
@property(nonatomic) CGFloat frictionTorque;
@end

@interface SKPhysicsJointSliding : SKPhysicsJoint
+ (SKPhysicsJointSliding *)jointWithBodyA:(SKPhysicsBody *)bodyA bodyB:(SKPhysicsBody *)bodyB anchor:(CGPoint)anchor axis:(CGVector)axis NS_SWIFT_NAME(joint(withBodyA:bodyB:anchor:axis:));
@property(nonatomic) BOOL shouldEnableLimits;
@property(nonatomic) CGFloat lowerDistanceLimit;
@property(nonatomic) CGFloat upperDistanceLimit;
@end

@interface SKPhysicsJointSpring : SKPhysicsJoint
+ (SKPhysicsJointSpring *)jointWithBodyA:(SKPhysicsBody *)bodyA bodyB:(SKPhysicsBody *)bodyB anchorA:(CGPoint)anchorA anchorB:(CGPoint)anchorB NS_SWIFT_NAME(joint(withBodyA:bodyB:anchorA:anchorB:));
@property(nonatomic) CGFloat damping;
@property(nonatomic) CGFloat frequency;
@end

@interface SKTileDefinition : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithTexture:(SKTexture *)texture NS_SWIFT_NAME(init(texture:));
+ (instancetype)tileDefinitionWithTexture:(SKTexture *)texture;
- (instancetype)initWithTexture:(SKTexture *)texture normalTexture:(SKTexture *)normalTexture size:(CGSize)size NS_SWIFT_NAME(init(texture:normalTexture:size:));
+ (instancetype)tileDefinitionWithTexture:(SKTexture *)texture normalTexture:(SKTexture *)normalTexture size:(CGSize)size;
- (instancetype)initWithTexture:(SKTexture *)texture size:(CGSize)size NS_SWIFT_NAME(init(texture:size:));
+ (instancetype)tileDefinitionWithTexture:(SKTexture *)texture size:(CGSize)size;
- (instancetype)initWithTextures:(NSArray<SKTexture *> *)textures normalTextures:(NSArray<SKTexture *> *)normalTextures size:(CGSize)size timePerFrame:(CGFloat)timePerFrame NS_SWIFT_NAME(init(textures:normalTextures:size:timePerFrame:));
+ (instancetype)tileDefinitionWithTextures:(NSArray<SKTexture *> *)textures normalTextures:(NSArray<SKTexture *> *)normalTextures size:(CGSize)size timePerFrame:(CGFloat)timePerFrame;
- (instancetype)initWithTextures:(NSArray<SKTexture *> *)textures size:(CGSize)size timePerFrame:(CGFloat)timePerFrame NS_SWIFT_NAME(init(textures:size:timePerFrame:));
+ (instancetype)tileDefinitionWithTextures:(NSArray<SKTexture *> *)textures size:(CGSize)size timePerFrame:(CGFloat)timePerFrame;
@property(nonatomic) BOOL flipHorizontally;
@property(nonatomic) BOOL flipVertically;
@property(nonatomic) SKTileDefinitionRotation rotation;
@property(nonatomic, copy) NSArray<SKTexture *> *textures;
@property(nonatomic, copy) NSArray<SKTexture *> *normalTextures;
@property(nonatomic) CGFloat timePerFrame;
@property(nonatomic, strong, nullable) NSMutableDictionary *userData;
@property(nonatomic, copy, nullable) NSString *name;
@property(nonatomic) NSUInteger placementWeight;
@property(nonatomic) CGSize size;
@end

@interface SKTileGroup : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithTileDefinition:(SKTileDefinition *)tileDefinition NS_SWIFT_NAME(init(tileDefinition:));
+ (instancetype)tileGroupWithTileDefinition:(SKTileDefinition *)tileDefinition;
- (instancetype)initWithRules:(NSArray<SKTileGroupRule *> *)rules NS_SWIFT_NAME(init(rules:));
+ (instancetype)tileGroupWithRules:(NSArray<SKTileGroupRule *> *)rules;
@property(nonatomic, copy, nullable) NSString *name;
@property(nonatomic, copy) NSArray<SKTileGroupRule *> *rules;
+ (instancetype)emptyTileGroup;
@end

@interface SKTileGroupRule : NSObject <NSCopying, NSSecureCoding>
- (instancetype)initWithAdjacency:(SKTileAdjacencyMask)adjacency tileDefinitions:(NSArray<SKTileDefinition *> *)tileDefinitions NS_SWIFT_NAME(init(adjacency:tileDefinitions:));
+ (instancetype)tileGroupRuleWithAdjacency:(SKTileAdjacencyMask)adjacency tileDefinitions:(NSArray<SKTileDefinition *> *)tileDefinitions;
@property(nonatomic) SKTileAdjacencyMask adjacency;
@property(nonatomic, copy, nullable) NSString *name;
@property(nonatomic, copy) NSArray<SKTileDefinition *> *tileDefinitions;
@end

@interface SKTileSet : NSObject <NSCopying, NSSecureCoding>
+ (nullable instancetype)tileSetNamed:(NSString *)name NS_SWIFT_NAME(init(named:));
+ (nullable instancetype)tileSetFromURL:(NSURL *)url NS_SWIFT_NAME(init(from:));
- (instancetype)initWithTileGroups:(NSArray<SKTileGroup *> *)tileGroups NS_SWIFT_NAME(init(tileGroups:));
+ (instancetype)tileSetWithTileGroups:(NSArray<SKTileGroup *> *)tileGroups;
- (instancetype)initWithTileGroups:(NSArray<SKTileGroup *> *)tileGroups tileSetType:(SKTileSetType)tileSetType NS_SWIFT_NAME(init(tileGroups:tileSetType:));
+ (instancetype)tileSetWithTileGroups:(NSArray<SKTileGroup *> *)tileGroups tileSetType:(SKTileSetType)tileSetType;
@property(nonatomic, strong, nullable) SKTileGroup *defaultTileGroup;
@property(nonatomic) CGSize defaultTileSize;
@property(nonatomic, copy, nullable) NSString *name;
@property(nonatomic, copy) NSArray<SKTileGroup *> *tileGroups;
@property(nonatomic) SKTileSetType type;
@end

@interface SKShader : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)shaderWithFileNamed:(NSString *)name NS_SWIFT_NAME(init(fileNamed:));
+ (instancetype)shaderWithSource:(NSString *)source uniforms:(NSArray<SKUniform *> *)uniforms;
+ (instancetype)shaderWithSource:(NSString *)source;
+ (instancetype)shader;
- (instancetype)initWithSource:(NSString *)source uniforms:(NSArray<SKUniform *> *)uniforms NS_SWIFT_NAME(init(source:uniforms:));
- (instancetype)initWithSource:(NSString *)source NS_SWIFT_NAME(init(source:));
- (void)addUniform:(SKUniform *)uniform NS_SWIFT_NAME(addUniform(_:));
- (void)removeUniformNamed:(NSString *)name NS_SWIFT_NAME(removeUniformNamed(_:));
@property(copy) NSArray<SKUniform *> *uniforms;
- (nullable SKUniform *)uniformNamed:(NSString *)name NS_SWIFT_NAME(uniformNamed(_:));
@property(nonatomic, copy) NSArray<SKAttribute *> *attributes;
@property(copy, nullable) NSString *source;
@end

@interface SKAttribute : NSObject <NSSecureCoding>
- (instancetype)initWithName:(NSString *)name type:(SKAttributeType)type NS_SWIFT_NAME(init(name:type:));
@property(nonatomic, readonly) NSString *name;
@property(nonatomic, readonly) SKAttributeType type;
+ (instancetype)attributeWithName:(NSString *)name type:(SKAttributeType)type;
@end

@interface SKAttributeValue : NSObject <NSSecureCoding>
+ (instancetype)valueWithFloat:(float)value NS_SWIFT_NAME(init(float:));
+ (instancetype)valueWithVectorFloat2:(vector_float2)value NS_SWIFT_NAME(init(vectorFloat2:));
+ (instancetype)valueWithVectorFloat3:(vector_float3)value NS_SWIFT_NAME(init(vectorFloat3:));
+ (instancetype)valueWithVectorFloat4:(vector_float4)value NS_SWIFT_NAME(init(vectorFloat4:));
@property(nonatomic) float floatValue;
@property(nonatomic) vector_float2 vectorFloat2Value;
@property(nonatomic) vector_float3 vectorFloat3Value;
@property(nonatomic) vector_float4 vectorFloat4Value;
@end

@interface SKUniform : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)uniformWithName:(NSString *)name;
+ (instancetype)uniformWithName:(NSString *)name float:(float)value;
+ (instancetype)uniformWithName:(NSString *)name texture:(SKTexture *)texture;
- (instancetype)initWithName:(NSString *)name NS_SWIFT_NAME(init(name:));
- (instancetype)initWithName:(NSString *)name float:(float)value;
- (instancetype)initWithName:(NSString *)name texture:(nullable SKTexture *)texture NS_SWIFT_NAME(init(name:texture:));
@property(nonatomic, readonly) NSString *name;
@property(nonatomic, readonly) SKUniformType uniformType;
@property(nonatomic) float floatValue;
@property(nonatomic, strong, nullable) SKTexture *textureValue;
- (instancetype)initWithName:(NSString *)name vectorFloat2:(vector_float2)value NS_SWIFT_NAME(init(name:vectorFloat2:));
- (instancetype)initWithName:(NSString *)name vectorFloat3:(vector_float3)value NS_SWIFT_NAME(init(name:vectorFloat3:));
- (instancetype)initWithName:(NSString *)name vectorFloat4:(vector_float4)value NS_SWIFT_NAME(init(name:vectorFloat4:));
@property(nonatomic) vector_float2 vectorFloat2Value;
@property(nonatomic) vector_float3 vectorFloat3Value;
@property(nonatomic) vector_float4 vectorFloat4Value;
+ (instancetype)uniformWithName:(NSString *)name vectorFloat2:(vector_float2)value;
+ (instancetype)uniformWithName:(NSString *)name vectorFloat3:(vector_float3)value;
+ (instancetype)uniformWithName:(NSString *)name vectorFloat4:(vector_float4)value;
- (instancetype)initWithName:(NSString *)name matrixFloat2x2:(matrix_float2x2)value NS_SWIFT_NAME(init(name:matrixFloat2x2:));
+ (instancetype)uniformWithName:(NSString *)name matrixFloat2x2:(matrix_float2x2)value;
@property(nonatomic) matrix_float2x2 matrixFloat2x2Value;
- (instancetype)initWithName:(NSString *)name matrixFloat3x3:(matrix_float3x3)value NS_SWIFT_NAME(init(name:matrixFloat3x3:));
+ (instancetype)uniformWithName:(NSString *)name matrixFloat3x3:(matrix_float3x3)value;
@property(nonatomic) matrix_float3x3 matrixFloat3x3Value;
- (instancetype)initWithName:(NSString *)name matrixFloat4x4:(matrix_float4x4)value NS_SWIFT_NAME(init(name:matrixFloat4x4:));
+ (instancetype)uniformWithName:(NSString *)name matrixFloat4x4:(matrix_float4x4)value;
@property(nonatomic) matrix_float4x4 matrixFloat4x4Value;
// As those above, in the types of GLKit.
- (instancetype)initWithName:(NSString *)name floatVector2:(GLKVector2)value NS_SWIFT_NAME(init(name:floatVector2:));
+ (instancetype)uniformWithName:(NSString *)name floatVector2:(GLKVector2)value;
@property(nonatomic) GLKVector2 floatVector2Value;
- (instancetype)initWithName:(NSString *)name floatVector3:(GLKVector3)value NS_SWIFT_NAME(init(name:floatVector3:));
+ (instancetype)uniformWithName:(NSString *)name floatVector3:(GLKVector3)value;
@property(nonatomic) GLKVector3 floatVector3Value;
- (instancetype)initWithName:(NSString *)name floatVector4:(GLKVector4)value NS_SWIFT_NAME(init(name:floatVector4:));
+ (instancetype)uniformWithName:(NSString *)name floatVector4:(GLKVector4)value;
@property(nonatomic) GLKVector4 floatVector4Value;
- (instancetype)initWithName:(NSString *)name floatMatrix2:(GLKMatrix2)value NS_SWIFT_NAME(init(name:floatMatrix2:));
+ (instancetype)uniformWithName:(NSString *)name floatMatrix2:(GLKMatrix2)value;
@property(nonatomic) GLKMatrix2 floatMatrix2Value;
- (instancetype)initWithName:(NSString *)name floatMatrix3:(GLKMatrix3)value NS_SWIFT_NAME(init(name:floatMatrix3:));
+ (instancetype)uniformWithName:(NSString *)name floatMatrix3:(GLKMatrix3)value;
@property(nonatomic) GLKMatrix3 floatMatrix3Value;
- (instancetype)initWithName:(NSString *)name floatMatrix4:(GLKMatrix4)value NS_SWIFT_NAME(init(name:floatMatrix4:));
+ (instancetype)uniformWithName:(NSString *)name floatMatrix4:(GLKMatrix4)value;
@property(nonatomic) GLKMatrix4 floatMatrix4Value;
@end

// For GameplayKit
@class GKPolygonObstacle, GKNoiseMap;
@interface SKNode (GKObstacles)
+ (NSArray<GKPolygonObstacle *> *)obstaclesFromNodeBounds:(NSArray<SKNode *> *)nodes NS_SWIFT_NAME(obstacles(fromNodeBounds:));
+ (NSArray<GKPolygonObstacle *> *)obstaclesFromNodePhysicsBodies:(NSArray<SKNode *> *)nodes NS_SWIFT_NAME(obstacles(fromNodePhysicsBodies:));
+ (NSArray<GKPolygonObstacle *> *)obstaclesFromSpriteTextures:(NSArray<SKNode *> *)sprites accuracy:(float)accuracy NS_SWIFT_NAME(obstacles(fromSpriteTextures:accuracy:));
@end
@interface SKTexture (GKNoise)
+ (instancetype)textureWithNoiseMap:(GKNoiseMap *)noiseMap NS_SWIFT_NAME(init(noiseMap:));
@end

@interface UITouch (SKNodeTouches)
- (CGPoint)locationInNode:(SKNode *)node NS_SWIFT_NAME(location(in:));
- (CGPoint)previousLocationInNode:(SKNode *)node NS_SWIFT_NAME(previousLocation(in:));
@end
NS_ASSUME_NONNULL_END
#endif
