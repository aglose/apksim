// 3D scenes: a tree of nodes with geometry, lights and cameras that SCNView draws. Drawn by apksim's own software renderer; the physics are its own too.
// The values of enumerations that the documentation does not give are apksim's own, in the order of the names (UNDOCUMENTED).
// Not here: SCNLayer and OpenGL (not iOS), Model I/O.
// Accepted, but without effect: GLSL functions of SCNProgram and SCNTechnique. Scenes are read from .dae, .obj, .usd, .usda, .usdc and .usdz, and .scn files that this framework wrote; not .scn files of Xcode, nor .abc.
#ifndef APX_SCENEKIT_H
#define APX_SCENEKIT_H
#import <AVFoundation/AVFoundation.h>
#import <CoreImage/CoreImage.h>
#import <GLKit/GLKMath.h>
#import <Metal/Metal.h>
#import <UIKit/UIKit.h>
#import <simd/simd.h>
#define SCN_EXPORT FOUNDATION_EXTERN __attribute__((visibility("default")))
#define SCN_EXTERN SCN_EXPORT
#define SCN_ENABLE_METAL 1
#define SCN_ENABLE_OPENGL 0
#define SCNColor UIColor
@class EAGLContext, GKEntity, JSContext, SKScene, SKTransition;

typedef struct SCNVector3 { float x, y, z; } SCNVector3;
typedef struct SCNVector4 { float x, y, z, w; } SCNVector4;
typedef SCNVector4 SCNQuaternion;
typedef struct SCNMatrix4 { float m11, m12, m13, m14, m21, m22, m23, m24, m31, m32, m33, m34, m41, m42, m43, m44; } SCNMatrix4;

NS_ASSUME_NONNULL_BEGIN
SCN_EXTERN const SCNVector3 SCNVector3Zero;
SCN_EXTERN const SCNVector4 SCNVector4Zero;
SCN_EXTERN const SCNMatrix4 SCNMatrix4Identity;
SCN_EXTERN bool SCNVector3EqualToVector3(SCNVector3 a, SCNVector3 b);
SCN_EXTERN bool SCNVector4EqualToVector4(SCNVector4 a, SCNVector4 b);
SCN_EXTERN bool SCNMatrix4EqualToMatrix4(SCNMatrix4 a, SCNMatrix4 b);
SCN_EXTERN bool SCNMatrix4IsIdentity(SCNMatrix4 m);
SCN_EXTERN SCNMatrix4 SCNMatrix4MakeRotation(float angle, float x, float y, float z);
SCN_EXTERN SCNMatrix4 SCNMatrix4Scale(SCNMatrix4 m, float sx, float sy, float sz);
SCN_EXTERN SCNMatrix4 SCNMatrix4Rotate(SCNMatrix4 m, float angle, float x, float y, float z);
SCN_EXTERN SCNMatrix4 SCNMatrix4Invert(SCNMatrix4 m);
SCN_EXTERN SCNMatrix4 SCNMatrix4Mult(SCNMatrix4 a, SCNMatrix4 b);
SCN_EXTERN void SCNExportJavaScriptModule(JSContext *context);
NS_INLINE SCNVector3 SCNVector3Make(float x, float y, float z) { return (SCNVector3){x, y, z}; }
NS_INLINE SCNVector4 SCNVector4Make(float x, float y, float z, float w) { return (SCNVector4){x, y, z, w}; }
NS_INLINE SCNMatrix4 SCNMatrix4MakeTranslation(float tx, float ty, float tz) { return (SCNMatrix4){1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, tx, ty, tz, 1}; }
NS_INLINE SCNMatrix4 SCNMatrix4MakeScale(float sx, float sy, float sz) { return (SCNMatrix4){sx, 0, 0, 0, 0, sy, 0, 0, 0, 0, sz, 0, 0, 0, 0, 1}; }
NS_INLINE SCNMatrix4 SCNMatrix4Translate(SCNMatrix4 m, float tx, float ty, float tz) {
  m.m41 += tx; m.m42 += ty; m.m43 += tz;
  return m;
}
NS_INLINE SCNVector3 SCNVector3FromFloat3(simd_float3 v) { return (SCNVector3){v.x, v.y, v.z}; }
NS_INLINE simd_float3 SCNVector3ToFloat3(SCNVector3 v) { return simd_make_float3(v.x, v.y, v.z); }
NS_INLINE SCNVector4 SCNVector4FromFloat4(simd_float4 v) { return (SCNVector4){v.x, v.y, v.z, v.w}; }
NS_INLINE simd_float4 SCNVector4ToFloat4(SCNVector4 v) { return simd_make_float4(v.x, v.y, v.z, v.w); }
NS_INLINE simd_float4x4 SCNMatrix4ToMat4(SCNMatrix4 m) {
  return (simd_float4x4){{{m.m11, m.m12, m.m13, m.m14}, {m.m21, m.m22, m.m23, m.m24}, {m.m31, m.m32, m.m33, m.m34}, {m.m41, m.m42, m.m43, m.m44}}};
}
NS_INLINE SCNVector3 SCNVector3FromGLKVector3(GLKVector3 vector) { return (SCNVector3){vector.v[0], vector.v[1], vector.v[2]}; }
NS_INLINE GLKVector3 SCNVector3ToGLKVector3(SCNVector3 vector) { return GLKVector3Make(vector.x, vector.y, vector.z); }
NS_INLINE SCNVector4 SCNVector4FromGLKVector4(GLKVector4 vector) { return (SCNVector4){vector.v[0], vector.v[1], vector.v[2], vector.v[3]}; }
NS_INLINE GLKVector4 SCNVector4ToGLKVector4(SCNVector4 vector) { return GLKVector4Make(vector.x, vector.y, vector.z, vector.w); }
NS_INLINE GLKMatrix4 SCNMatrix4ToGLKMatrix4(SCNMatrix4 mat) {
  return GLKMatrix4Make(mat.m11, mat.m12, mat.m13, mat.m14, mat.m21, mat.m22, mat.m23, mat.m24, mat.m31, mat.m32, mat.m33, mat.m34, mat.m41, mat.m42, mat.m43, mat.m44);
}
NS_INLINE SCNMatrix4 SCNMatrix4FromGLKMatrix4(GLKMatrix4 mat) {
  const float *m = mat.m;
  return (SCNMatrix4){m[0], m[1], m[2], m[3], m[4], m[5], m[6], m[7], m[8], m[9], m[10], m[11], m[12], m[13], m[14], m[15]};
}
NS_INLINE SCNMatrix4 SCNMatrix4FromMat4(simd_float4x4 m) {
  return (SCNMatrix4){m.columns[0].x, m.columns[0].y, m.columns[0].z, m.columns[0].w, m.columns[1].x, m.columns[1].y, m.columns[1].z, m.columns[1].w,
                      m.columns[2].x, m.columns[2].y, m.columns[2].z, m.columns[2].w, m.columns[3].x, m.columns[3].y, m.columns[3].z, m.columns[3].w};
}

@class SCNAccelerationConstraint, SCNAction, SCNAnimation, SCNAnimationEvent, SCNAnimationPlayer, SCNAudioPlayer, SCNAudioSource, SCNAvoidOccluderConstraint, SCNBillboardConstraint, SCNBox, SCNCamera, SCNCameraController, SCNCapsule, SCNCone, SCNConstraint, SCNCylinder, SCNDistanceConstraint, SCNFloor, SCNGeometry, SCNGeometryElement, SCNGeometrySource, SCNGeometryTessellator, SCNHitTestResult, SCNIKConstraint, SCNLevelOfDetail, SCNLight, SCNLookAtConstraint, SCNMaterial, SCNMaterialProperty, SCNMorpher, SCNNode, SCNParticlePropertyController, SCNParticleSystem, SCNPhysicsBallSocketJoint, SCNPhysicsBehavior, SCNPhysicsBody, SCNPhysicsConeTwistJoint, SCNPhysicsContact, SCNPhysicsField, SCNPhysicsHingeJoint, SCNPhysicsShape, SCNPhysicsSliderJoint, SCNPhysicsVehicle, SCNPhysicsVehicleWheel, SCNPhysicsWorld, SCNPlane, SCNProgram, SCNPyramid, SCNReferenceNode, SCNRenderer, SCNReplicatorConstraint, SCNScene, SCNSceneSource, SCNShape, SCNSkinner, SCNSliderConstraint, SCNSphere, SCNTechnique, SCNText, SCNTimingFunction, SCNTorus, SCNTransaction, SCNTransformConstraint, SCNTube, SCNView;
@protocol SCNActionable, SCNAnimatable, SCNAnimation, SCNAvoidOccluderConstraintDelegate, SCNBoundingVolume, SCNBufferStream, SCNCameraControlConfiguration, SCNCameraControllerDelegate, SCNNodeRendererDelegate, SCNPhysicsContactDelegate, SCNProgramDelegate, SCNSceneExportDelegate, SCNSceneRenderer, SCNSceneRendererDelegate, SCNShadable, SCNTechniqueSupport;

typedef NS_ENUM(NSInteger, SCNActionTimingMode) { SCNActionTimingModeLinear, SCNActionTimingModeEaseIn, SCNActionTimingModeEaseOut, SCNActionTimingModeEaseInEaseOut };
typedef NS_ENUM(NSUInteger, SCNAntialiasingMode) { SCNAntialiasingModeNone, SCNAntialiasingModeMultisampling2X, SCNAntialiasingModeMultisampling4X, SCNAntialiasingModeMultisampling8X, SCNAntialiasingModeMultisampling16X };
typedef NS_OPTIONS(NSUInteger, SCNBillboardAxis) { SCNBillboardAxisX = 1 << 0, SCNBillboardAxisY = 1 << 1, SCNBillboardAxisZ = 1 << 2, SCNBillboardAxisAll = SCNBillboardAxisX | SCNBillboardAxisY | SCNBillboardAxisZ };
typedef NS_ENUM(NSInteger, SCNBlendMode) { SCNBlendModeAlpha, SCNBlendModeAdd, SCNBlendModeSubtract, SCNBlendModeMultiply, SCNBlendModeScreen, SCNBlendModeReplace, SCNBlendModeMax };
typedef NS_ENUM(NSInteger, SCNBufferFrequency) { SCNBufferFrequencyPerFrame, SCNBufferFrequencyPerNode, SCNBufferFrequencyPerShadable };
typedef NS_ENUM(NSInteger, SCNCameraProjectionDirection) { SCNCameraProjectionDirectionVertical, SCNCameraProjectionDirectionHorizontal };
typedef NS_ENUM(NSInteger, SCNChamferMode) { SCNChamferModeBoth, SCNChamferModeFront, SCNChamferModeBack };
typedef NS_OPTIONS(NSInteger, SCNColorMask) { SCNColorMaskNone = 0, SCNColorMaskRed = 1 << 3, SCNColorMaskGreen = 1 << 2, SCNColorMaskBlue = 1 << 1, SCNColorMaskAlpha = 1 << 0, SCNColorMaskAll = 15 };
typedef NS_ENUM(NSInteger, SCNCullMode) { SCNCullModeBack, SCNCullModeFront, SCNCullBack = SCNCullModeBack, SCNCullFront = SCNCullModeFront };
typedef NS_OPTIONS(NSUInteger, SCNDebugOptions) { SCNDebugOptionNone = 0, SCNDebugOptionShowBoundingBoxes = 1 << 0, SCNDebugOptionShowWireframe = 1 << 1, SCNDebugOptionRenderAsWireframe = 1 << 2, SCNDebugOptionShowSkeletons = 1 << 3, SCNDebugOptionShowCreases = 1 << 4, SCNDebugOptionShowConstraints = 1 << 5, SCNDebugOptionShowCameras = 1 << 6, SCNDebugOptionShowLightInfluences = 1 << 7, SCNDebugOptionShowLightExtents = 1 << 8, SCNDebugOptionShowPhysicsShapes = 1 << 9, SCNDebugOptionShowPhysicsFields = 1 << 10 };
typedef NS_ENUM(NSUInteger, SCNFillMode) { SCNFillModeFill, SCNFillModeLines };
typedef NS_ENUM(NSInteger, SCNFilterMode) { SCNFilterModeNone, SCNFilterModeNearest, SCNFilterModeLinear };
typedef NS_ENUM(NSInteger, SCNGeometryPrimitiveType) { SCNGeometryPrimitiveTypeTriangles, SCNGeometryPrimitiveTypeTriangleStrip, SCNGeometryPrimitiveTypeLine, SCNGeometryPrimitiveTypePoint, SCNGeometryPrimitiveTypePolygon };
typedef NS_ENUM(NSInteger, SCNHitTestSearchMode) { SCNHitTestSearchModeAll, SCNHitTestSearchModeAny, SCNHitTestSearchModeClosest };
typedef NS_ENUM(NSInteger, SCNInteractionMode) { SCNInteractionModeFly, SCNInteractionModeOrbitAngleMapping, SCNInteractionModeOrbitArcball, SCNInteractionModeOrbitCenteredArcball, SCNInteractionModeOrbitTurntable, SCNInteractionModePan, SCNInteractionModeTruck };
typedef NS_ENUM(NSInteger, SCNLightAreaType) { SCNLightAreaTypePolygon, SCNLightAreaTypeRectangle };
typedef NS_ENUM(NSInteger, SCNLightProbeType) { SCNLightProbeTypeIrradiance, SCNLightProbeTypeRadiance };
typedef NS_ENUM(NSInteger, SCNLightProbeUpdateType) { SCNLightProbeUpdateTypeNever, SCNLightProbeUpdateTypeRealtime };
typedef NS_ENUM(NSInteger, SCNMorpherCalculationMode) { SCNMorpherCalculationModeNormalized, SCNMorpherCalculationModeAdditive };
typedef NS_ENUM(NSInteger, SCNMovabilityHint) { SCNMovabilityHintFixed, SCNMovabilityHintMovable };
typedef NS_ENUM(NSInteger, SCNNodeFocusBehavior) { SCNNodeFocusBehaviorNone, SCNNodeFocusBehaviorOccluding, SCNNodeFocusBehaviorFocusable };
typedef NS_ENUM(NSInteger, SCNParticleBirthDirection) { SCNParticleBirthDirectionConstant, SCNParticleBirthDirectionSurfaceNormal, SCNParticleBirthDirectionRandom };
typedef NS_ENUM(NSInteger, SCNParticleBirthLocation) { SCNParticleBirthLocationSurface, SCNParticleBirthLocationVolume, SCNParticleBirthLocationVertex };
typedef NS_ENUM(NSInteger, SCNParticleBlendMode) { SCNParticleBlendModeAdditive, SCNParticleBlendModeSubtract, SCNParticleBlendModeMultiply, SCNParticleBlendModeScreen, SCNParticleBlendModeAlpha, SCNParticleBlendModeReplace };
typedef NS_ENUM(NSInteger, SCNParticleEvent) { SCNParticleEventBirth, SCNParticleEventDeath, SCNParticleEventCollision };
typedef NS_ENUM(NSInteger, SCNParticleImageSequenceAnimationMode) { SCNParticleImageSequenceAnimationModeRepeat, SCNParticleImageSequenceAnimationModeClamp, SCNParticleImageSequenceAnimationModeAutoReverse };
typedef NS_ENUM(NSInteger, SCNParticleInputMode) { SCNParticleInputModeOverLife, SCNParticleInputModeOverDistance, SCNParticleInputModeOverOtherProperty };
typedef NS_ENUM(NSInteger, SCNParticleModifierStage) { SCNParticleModifierStagePreDynamics, SCNParticleModifierStagePostDynamics, SCNParticleModifierStagePreCollision, SCNParticleModifierStagePostCollision };
typedef NS_ENUM(NSInteger, SCNParticleOrientationMode) { SCNParticleOrientationModeBillboardScreenAligned, SCNParticleOrientationModeBillboardViewAligned, SCNParticleOrientationModeFree, SCNParticleOrientationModeBillboardYAligned };
typedef NS_ENUM(NSInteger, SCNParticleSortingMode) { SCNParticleSortingModeNone, SCNParticleSortingModeProjectedDepth, SCNParticleSortingModeDistance, SCNParticleSortingModeOldestFirst, SCNParticleSortingModeYoungestFirst };
typedef NS_ENUM(NSInteger, SCNPhysicsBodyType) { SCNPhysicsBodyTypeStatic, SCNPhysicsBodyTypeDynamic, SCNPhysicsBodyTypeKinematic };
typedef NS_OPTIONS(NSUInteger, SCNPhysicsCollisionCategory) { SCNPhysicsCollisionCategoryDefault = 1 << 0, SCNPhysicsCollisionCategoryStatic = 1 << 1, SCNPhysicsCollisionCategoryAll = ~0UL };
typedef NS_ENUM(NSInteger, SCNPhysicsFieldScope) { SCNPhysicsFieldScopeInsideExtent, SCNPhysicsFieldScopeOutsideExtent };
typedef NS_ENUM(NSInteger, SCNReferenceLoadingPolicy) { SCNReferenceLoadingPolicyImmediate, SCNReferenceLoadingPolicyOnDemand };
typedef NS_ENUM(NSUInteger, SCNRenderingAPI) { SCNRenderingAPIMetal, SCNRenderingAPIOpenGLES2, SCNRenderingAPIOpenGLLegacy, SCNRenderingAPIOpenGLCore32, SCNRenderingAPIOpenGLCore41 };
typedef NS_ENUM(NSInteger, SCNSceneSourceStatus) { SCNSceneSourceStatusError, SCNSceneSourceStatusParsing, SCNSceneSourceStatusValidating, SCNSceneSourceStatusProcessing, SCNSceneSourceStatusComplete };
typedef NS_ENUM(NSInteger, SCNShadowMode) { SCNShadowModeForward, SCNShadowModeDeferred, SCNShadowModeModulated };
typedef NS_ENUM(NSInteger, SCNTessellationSmoothingMode) { SCNTessellationSmoothingModeNone, SCNTessellationSmoothingModePhong, SCNTessellationSmoothingModePNTriangles };
typedef NS_ENUM(NSInteger, SCNTransparencyMode) { SCNTransparencyModeAOne, SCNTransparencyModeRGBZero, SCNTransparencyModeDualLayer, SCNTransparencyModeSingleLayer, SCNTransparencyModeDefault };
typedef NS_ENUM(NSInteger, SCNWrapMode) { SCNWrapModeClamp, SCNWrapModeRepeat, SCNWrapModeClampToBorder, SCNWrapModeMirror };

enum { SCNProgramCompilationError = 1 };
enum { SCNConsistencyInvalidArgumentError = 1000, SCNConsistencyInvalidCountError, SCNConsistencyInvalidURIError, SCNConsistencyMissingAttributeError, SCNConsistencyMissingElementError, SCNConsistencyXMLSchemaValidationError };

typedef NSString *SCNGeometrySourceSemantic NS_TYPED_ENUM NS_SWIFT_NAME(SCNGeometrySource.Semantic);
typedef NSString *SCNHitTestOption NS_TYPED_ENUM;
typedef NSString *SCNLightType NS_TYPED_ENUM NS_SWIFT_NAME(SCNLight.LightType);
typedef NSString *SCNLightingModel NS_TYPED_ENUM NS_SWIFT_NAME(SCNMaterial.LightingModel);
typedef NSString *SCNParticleProperty NS_TYPED_ENUM NS_SWIFT_NAME(SCNParticleSystem.ParticleProperty);
typedef NSString *SCNPhysicsShapeOption NS_TYPED_ENUM NS_SWIFT_NAME(SCNPhysicsShape.Option);
typedef NSString *SCNPhysicsShapeType NS_TYPED_ENUM NS_SWIFT_NAME(SCNPhysicsShape.ShapeType);
typedef NSString *SCNPhysicsTestOption NS_TYPED_ENUM NS_SWIFT_NAME(SCNPhysicsWorld.TestOption);
typedef NSString *SCNPhysicsTestSearchMode NS_TYPED_ENUM NS_SWIFT_NAME(SCNPhysicsWorld.TestSearchMode);
typedef NSString *SCNSceneAttribute NS_TYPED_ENUM NS_SWIFT_NAME(SCNScene.Attribute);
typedef NSString *SCNSceneSourceAnimationImportPolicy NS_TYPED_ENUM NS_SWIFT_NAME(SCNSceneSource.AnimationImportPolicy);
typedef NSString *SCNSceneSourceLoadingOption NS_TYPED_ENUM NS_SWIFT_NAME(SCNSceneSource.LoadingOption);
typedef NSString *SCNShaderModifierEntryPoint NS_TYPED_ENUM;
typedef NSString *SCNViewOption NS_TYPED_ENUM NS_SWIFT_NAME(SCNView.Option);

SCN_EXTERN NSString *const SCNConsistencyElementIDErrorKey;
SCN_EXTERN NSString *const SCNConsistencyElementTypeErrorKey;
SCN_EXTERN NSString *const SCNConsistencyLineNumberErrorKey;
SCN_EXTERN NSString *const SCNDetailedErrorsKey;
SCN_EXTERN NSString *const SCNErrorDomain;
SCN_EXTERN SCNGeometrySourceSemantic const SCNGeometrySourceSemanticBoneIndices NS_SWIFT_NAME(boneIndices);
SCN_EXTERN SCNGeometrySourceSemantic const SCNGeometrySourceSemanticBoneWeights NS_SWIFT_NAME(boneWeights);
SCN_EXTERN SCNGeometrySourceSemantic const SCNGeometrySourceSemanticColor NS_SWIFT_NAME(color);
SCN_EXTERN SCNGeometrySourceSemantic const SCNGeometrySourceSemanticEdgeCrease NS_SWIFT_NAME(edgeCrease);
SCN_EXTERN SCNGeometrySourceSemantic const SCNGeometrySourceSemanticNormal NS_SWIFT_NAME(normal);
SCN_EXTERN SCNGeometrySourceSemantic const SCNGeometrySourceSemanticTangent NS_SWIFT_NAME(tangent);
SCN_EXTERN SCNGeometrySourceSemantic const SCNGeometrySourceSemanticTexcoord NS_SWIFT_NAME(texcoord);
SCN_EXTERN SCNGeometrySourceSemantic const SCNGeometrySourceSemanticVertex NS_SWIFT_NAME(vertex);
SCN_EXTERN SCNGeometrySourceSemantic const SCNGeometrySourceSemanticVertexCrease NS_SWIFT_NAME(vertexCrease);
SCN_EXTERN SCNHitTestOption const SCNHitTestBackFaceCullingKey NS_SWIFT_NAME(backFaceCulling);
SCN_EXTERN SCNHitTestOption const SCNHitTestBoundingBoxOnlyKey NS_SWIFT_NAME(boundingBoxOnly);
SCN_EXTERN SCNHitTestOption const SCNHitTestOptionCategoryBitMask NS_SWIFT_NAME(categoryBitMask);
SCN_EXTERN SCNHitTestOption const SCNHitTestClipToZRangeKey NS_SWIFT_NAME(clipToZRange);
SCN_EXTERN SCNHitTestOption const SCNHitTestFirstFoundOnlyKey NS_SWIFT_NAME(firstFoundOnly);
SCN_EXTERN SCNHitTestOption const SCNHitTestIgnoreChildNodesKey NS_SWIFT_NAME(ignoreChildNodes);
SCN_EXTERN SCNHitTestOption const SCNHitTestIgnoreHiddenNodesKey NS_SWIFT_NAME(ignoreHiddenNodes);
SCN_EXTERN SCNHitTestOption const SCNHitTestOptionIgnoreLightArea NS_SWIFT_NAME(ignoreLightArea);
SCN_EXTERN SCNHitTestOption const SCNHitTestRootNodeKey NS_SWIFT_NAME(rootNode);
SCN_EXTERN SCNHitTestOption const SCNHitTestOptionSearchMode NS_SWIFT_NAME(searchMode);
SCN_EXTERN SCNHitTestOption const SCNHitTestSortResultsKey NS_SWIFT_NAME(sortResults);
SCN_EXTERN SCNLightType const SCNLightTypeAmbient NS_SWIFT_NAME(ambient);
SCN_EXTERN SCNLightType const SCNLightTypeArea NS_SWIFT_NAME(area);
SCN_EXTERN SCNLightType const SCNLightTypeDirectional NS_SWIFT_NAME(directional);
SCN_EXTERN SCNLightType const SCNLightTypeIES NS_SWIFT_NAME(IES);
SCN_EXTERN SCNLightType const SCNLightTypeOmni NS_SWIFT_NAME(omni);
SCN_EXTERN SCNLightType const SCNLightTypeProbe NS_SWIFT_NAME(probe);
SCN_EXTERN SCNLightType const SCNLightTypeSpot NS_SWIFT_NAME(spot);
SCN_EXTERN NSString *const SCNLightAttenuationEndKey;
SCN_EXTERN NSString *const SCNLightAttenuationFalloffExponentKey;
SCN_EXTERN NSString *const SCNLightAttenuationStartKey;
SCN_EXTERN NSString *const SCNLightShadowFarClippingKey;
SCN_EXTERN NSString *const SCNLightShadowNearClippingKey;
SCN_EXTERN NSString *const SCNLightSpotInnerAngleKey;
SCN_EXTERN NSString *const SCNLightSpotOuterAngleKey;
SCN_EXTERN SCNLightingModel const SCNLightingModelBlinn NS_SWIFT_NAME(blinn);
SCN_EXTERN SCNLightingModel const SCNLightingModelConstant NS_SWIFT_NAME(constant);
SCN_EXTERN SCNLightingModel const SCNLightingModelLambert NS_SWIFT_NAME(lambert);
SCN_EXTERN SCNLightingModel const SCNLightingModelPhong NS_SWIFT_NAME(phong);
SCN_EXTERN SCNLightingModel const SCNLightingModelPhysicallyBased NS_SWIFT_NAME(physicallyBased);
SCN_EXTERN SCNLightingModel const SCNLightingModelShadowOnly NS_SWIFT_NAME(shadowOnly);
SCN_EXTERN NSString *const SCNModelTransform;
SCN_EXTERN NSString *const SCNModelViewProjectionTransform;
SCN_EXTERN NSString *const SCNModelViewTransform;
SCN_EXTERN NSString *const SCNNormalTransform;
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyAngle NS_SWIFT_NAME(angle);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyAngularVelocity NS_SWIFT_NAME(angularVelocity);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyBounce NS_SWIFT_NAME(bounce);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyCharge NS_SWIFT_NAME(charge);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyColor NS_SWIFT_NAME(color);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyContactNormal NS_SWIFT_NAME(contactNormal);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyContactPoint NS_SWIFT_NAME(contactPoint);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyFrame NS_SWIFT_NAME(frame);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyFrameRate NS_SWIFT_NAME(frameRate);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyFriction NS_SWIFT_NAME(friction);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyLife NS_SWIFT_NAME(life);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyOpacity NS_SWIFT_NAME(opacity);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyPosition NS_SWIFT_NAME(position);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyRotationAxis NS_SWIFT_NAME(rotationAxis);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertySize NS_SWIFT_NAME(size);
SCN_EXTERN SCNParticleProperty const SCNParticlePropertyVelocity NS_SWIFT_NAME(velocity);
SCN_EXTERN SCNPhysicsShapeOption const SCNPhysicsShapeOptionCollisionMargin NS_SWIFT_NAME(collisionMargin);
SCN_EXTERN SCNPhysicsShapeOption const SCNPhysicsShapeKeepAsCompoundKey NS_SWIFT_NAME(keepAsCompound);
SCN_EXTERN SCNPhysicsShapeOption const SCNPhysicsShapeScaleKey NS_SWIFT_NAME(scale);
SCN_EXTERN SCNPhysicsShapeOption const SCNPhysicsShapeTypeKey NS_SWIFT_NAME(type);
SCN_EXTERN SCNPhysicsShapeType const SCNPhysicsShapeTypeBoundingBox NS_SWIFT_NAME(boundingBox);
SCN_EXTERN SCNPhysicsShapeType const SCNPhysicsShapeTypeConcavePolyhedron NS_SWIFT_NAME(concavePolyhedron);
SCN_EXTERN SCNPhysicsShapeType const SCNPhysicsShapeTypeConvexHull NS_SWIFT_NAME(convexHull);
SCN_EXTERN SCNPhysicsTestOption const SCNPhysicsTestBackfaceCullingKey NS_SWIFT_NAME(backfaceCulling);
SCN_EXTERN SCNPhysicsTestOption const SCNPhysicsTestCollisionBitMaskKey NS_SWIFT_NAME(collisionBitMask);
SCN_EXTERN SCNPhysicsTestOption const SCNPhysicsTestSearchModeKey NS_SWIFT_NAME(searchMode);
SCN_EXTERN SCNPhysicsTestSearchMode const SCNPhysicsTestSearchModeAll NS_SWIFT_NAME(all);
SCN_EXTERN SCNPhysicsTestSearchMode const SCNPhysicsTestSearchModeAny NS_SWIFT_NAME(any);
SCN_EXTERN SCNPhysicsTestSearchMode const SCNPhysicsTestSearchModeClosest NS_SWIFT_NAME(closest);
SCN_EXTERN NSString *const SCNProgramMappingChannelKey;
SCN_EXTERN NSString *const SCNProjectionTransform;
SCN_EXTERN SCNSceneAttribute const SCNSceneEndTimeAttributeKey NS_SWIFT_NAME(endTime);
SCN_EXTERN SCNSceneAttribute const SCNSceneFrameRateAttributeKey NS_SWIFT_NAME(frameRate);
SCN_EXTERN SCNSceneAttribute const SCNSceneStartTimeAttributeKey NS_SWIFT_NAME(startTime);
SCN_EXTERN SCNSceneAttribute const SCNSceneUpAxisAttributeKey NS_SWIFT_NAME(upAxis);
SCN_EXTERN NSString *const SCNSceneExportDestinationURL;
SCN_EXTERN SCNSceneSourceAnimationImportPolicy const SCNSceneSourceAnimationImportPolicyDoNotPlay NS_SWIFT_NAME(doNotPlay);
SCN_EXTERN SCNSceneSourceAnimationImportPolicy const SCNSceneSourceAnimationImportPolicyPlay NS_SWIFT_NAME(play);
SCN_EXTERN SCNSceneSourceAnimationImportPolicy const SCNSceneSourceAnimationImportPolicyPlayRepeatedly NS_SWIFT_NAME(playRepeatedly);
SCN_EXTERN SCNSceneSourceAnimationImportPolicy const SCNSceneSourceAnimationImportPolicyPlayUsingSceneTimeBase NS_SWIFT_NAME(playUsingSceneTimeBase);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceAnimationImportPolicyKey NS_SWIFT_NAME(animationImportPolicy);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceAssetDirectoryURLsKey NS_SWIFT_NAME(assetDirectoryURLs);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceCheckConsistencyKey NS_SWIFT_NAME(checkConsistency);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceConvertToYUpKey NS_SWIFT_NAME(convertToYUp);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceConvertUnitsToMetersKey NS_SWIFT_NAME(convertUnitsToMeters);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceCreateNormalsIfAbsentKey NS_SWIFT_NAME(createNormalsIfAbsent);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceFlattenSceneKey NS_SWIFT_NAME(flattenScene);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceOverrideAssetURLsKey NS_SWIFT_NAME(overrideAssetURLs);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceLoadingOptionPreserveOriginalTopology NS_SWIFT_NAME(preserveOriginalTopology);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceStrictConformanceKey NS_SWIFT_NAME(strictConformance);
SCN_EXTERN SCNSceneSourceLoadingOption const SCNSceneSourceUseSafeModeKey NS_SWIFT_NAME(useSafeMode);
SCN_EXTERN NSString *const SCNSceneSourceAssetAuthoringToolKey;
SCN_EXTERN NSString *const SCNSceneSourceAssetAuthorKey;
SCN_EXTERN NSString *const SCNSceneSourceAssetContributorsKey;
SCN_EXTERN NSString *const SCNSceneSourceAssetCreatedDateKey;
SCN_EXTERN NSString *const SCNSceneSourceAssetModifiedDateKey;
SCN_EXTERN NSString *const SCNSceneSourceAssetUnitKey;
SCN_EXTERN NSString *const SCNSceneSourceAssetUnitMeterKey;
SCN_EXTERN NSString *const SCNSceneSourceAssetUnitNameKey;
SCN_EXTERN NSString *const SCNSceneSourceAssetUpAxisKey;
SCN_EXTERN SCNShaderModifierEntryPoint const SCNShaderModifierEntryPointFragment NS_SWIFT_NAME(fragment);
SCN_EXTERN SCNShaderModifierEntryPoint const SCNShaderModifierEntryPointGeometry NS_SWIFT_NAME(geometry);
SCN_EXTERN SCNShaderModifierEntryPoint const SCNShaderModifierEntryPointLightingModel NS_SWIFT_NAME(lightingModel);
SCN_EXTERN SCNShaderModifierEntryPoint const SCNShaderModifierEntryPointSurface NS_SWIFT_NAME(surface);
SCN_EXTERN SCNViewOption const SCNPreferLowPowerDeviceKey NS_SWIFT_NAME(preferLowPowerDevice);
SCN_EXTERN SCNViewOption const SCNPreferredDeviceKey NS_SWIFT_NAME(preferredDevice);
SCN_EXTERN SCNViewOption const SCNPreferredRenderingAPIKey NS_SWIFT_NAME(preferredRenderingAPI);
SCN_EXTERN NSString *const SCNViewTransform;

typedef float (^SCNActionTimingFunction)(float time);
typedef void (^SCNAnimationDidStartBlock)(SCNAnimation *animation, id<SCNAnimatable> receiver);
typedef void (^SCNAnimationDidStopBlock)(SCNAnimation *animation, id<SCNAnimatable> receiver, BOOL completed);
typedef void (^SCNAnimationEventBlock)(id<SCNAnimation> animation, id animatedObject, BOOL playingBackward);
typedef void (^SCNBindingBlock)(unsigned int programID, unsigned int location, SCNNode *_Nullable renderedNode, SCNRenderer *renderer);
typedef void (^SCNBufferBindingBlock)(id<SCNBufferStream> buffer, SCNNode *node, id<SCNShadable> shadable, SCNRenderer *renderer);
typedef SCNVector3 (^SCNFieldForceEvaluator)(SCNVector3 position, SCNVector3 velocity, float mass, float charge, NSTimeInterval time);
typedef void (^SCNParticleEventBlock)(void *_Nonnull *_Nonnull data, size_t *dataStride, uint32_t *_Nullable indices, NSInteger count);
typedef void (^SCNParticleModifierBlock)(void *_Nonnull *_Nonnull data, size_t *dataStride, NSInteger start, NSInteger end, float deltaTime);
typedef void (^SCNSceneExportProgressHandler)(float totalProgress, NSError *_Nullable error, BOOL *stop);
typedef void (^SCNSceneSourceStatusHandler)(float totalProgress, SCNSceneSourceStatus status, NSError *_Nullable error, BOOL *stop);

@protocol SCNActionable <NSObject>
- (void)runAction:(SCNAction *)action NS_SWIFT_NAME(runAction(_:));
- (void)runAction:(SCNAction *)action completionHandler:(nullable void (^)(void))block NS_SWIFT_NAME(runAction(_:completionHandler:));
- (void)runAction:(SCNAction *)action forKey:(nullable NSString *)key NS_SWIFT_NAME(runAction(_:forKey:));
- (void)runAction:(SCNAction *)action forKey:(nullable NSString *)key completionHandler:(nullable void (^)(void))block NS_SWIFT_NAME(runAction(_:forKey:completionHandler:));
- (nullable SCNAction *)actionForKey:(NSString *)key NS_SWIFT_NAME(action(forKey:));
@property(nonatomic, readonly) BOOL hasActions;
@property(nonatomic, readonly) NSArray<NSString *> *actionKeys;
- (void)removeActionForKey:(NSString *)key NS_SWIFT_NAME(removeAction(forKey:));
- (void)removeAllActions;
@end

@protocol SCNAnimatable <NSObject>
- (void)addAnimation:(id<SCNAnimation>)animation forKey:(nullable NSString *)key NS_SWIFT_NAME(addAnimation(_:forKey:));
- (nullable CAAnimation *)animationForKey:(NSString *)key NS_SWIFT_NAME(animation(forKey:));
@property(readonly) NSArray<NSString *> *animationKeys;
- (void)removeAllAnimations;
- (void)removeAnimationForKey:(NSString *)key NS_SWIFT_NAME(removeAnimation(forKey:));
- (void)removeAnimationForKey:(NSString *)key fadeOutDuration:(CGFloat)duration NS_SWIFT_NAME(removeAnimation(forKey:fadeOutDuration:));
- (void)pauseAnimationForKey:(NSString *)key NS_SWIFT_NAME(pauseAnimation(forKey:));
- (void)resumeAnimationForKey:(NSString *)key NS_SWIFT_NAME(resumeAnimation(forKey:));
- (BOOL)isAnimationForKeyPaused:(NSString *)key NS_SWIFT_NAME(isAnimationPaused(forKey:));
- (void)addAnimationPlayer:(SCNAnimationPlayer *)player forKey:(nullable NSString *)key NS_SWIFT_NAME(addAnimationPlayer(_:forKey:));
- (nullable SCNAnimationPlayer *)animationPlayerForKey:(NSString *)key NS_SWIFT_NAME(animationPlayer(forKey:));
- (void)removeAllAnimationsWithBlendOutDuration:(CGFloat)duration NS_SWIFT_NAME(removeAllAnimations(withBlendOutDuration:));
- (void)removeAnimationForKey:(NSString *)key blendOutDuration:(CGFloat)duration NS_SWIFT_NAME(removeAnimation(forKey:blendOutDuration:));
- (void)setSpeed:(CGFloat)speed forAnimationKey:(NSString *)key NS_SWIFT_NAME(setAnimationSpeed(_:forKey:));
@end

@protocol SCNAnimation <NSObject>
@end

@protocol SCNAvoidOccluderConstraintDelegate <NSObject>
@optional
- (void)avoidOccluderConstraint:(SCNAvoidOccluderConstraint *)constraint didAvoidOccluder:(SCNNode *)occluder forNode:(SCNNode *)node NS_SWIFT_NAME(avoidOccluderConstraint(_:didAvoidOccluder:for:));
- (BOOL)avoidOccluderConstraint:(SCNAvoidOccluderConstraint *)constraint shouldAvoidOccluder:(SCNNode *)occluder forNode:(SCNNode *)node NS_SWIFT_NAME(avoidOccluderConstraint(_:shouldAvoidOccluder:for:));
@end

@protocol SCNBoundingVolume <NSObject>
- (BOOL)getBoundingBoxMin:(nullable SCNVector3 *)min max:(nullable SCNVector3 *)max NS_REFINED_FOR_SWIFT;
- (BOOL)getBoundingSphereCenter:(nullable SCNVector3 *)center radius:(nullable CGFloat *)radius NS_REFINED_FOR_SWIFT;
- (void)setBoundingBoxMin:(nullable SCNVector3 *)min max:(nullable SCNVector3 *)max NS_REFINED_FOR_SWIFT;
@end

@protocol SCNBufferStream <NSObject>
- (void)writeBytes:(const void *)bytes length:(NSUInteger)length NS_SWIFT_NAME(writeBytes(_:count:));
@end

@protocol SCNCameraControlConfiguration <NSObject>
@required
@property(nonatomic) BOOL allowsTranslation;
@property(nonatomic) BOOL autoSwitchToFreeCamera;
@property(nonatomic) CGFloat flyModeVelocity;
@property(nonatomic) CGFloat panSensitivity;
@property(nonatomic) CGFloat rotationSensitivity;
@property(nonatomic) CGFloat truckSensitivity;
@end

@protocol SCNCameraControllerDelegate <NSObject>
@optional
- (void)cameraInertiaDidEndForController:(SCNCameraController *)cameraController NS_SWIFT_NAME(cameraInertiaDidEnd(for:));
- (void)cameraInertiaWillStartForController:(SCNCameraController *)cameraController NS_SWIFT_NAME(cameraInertiaWillStart(for:));
@end

@protocol SCNNodeRendererDelegate <NSObject>
@optional
- (void)renderNode:(SCNNode *)node renderer:(SCNRenderer *)renderer arguments:(NSDictionary<NSString *, id> *)arguments NS_SWIFT_NAME(renderNode(_:renderer:arguments:));
@end

@protocol SCNPhysicsContactDelegate <NSObject>
@optional
- (void)physicsWorld:(SCNPhysicsWorld *)world didBeginContact:(SCNPhysicsContact *)contact NS_SWIFT_NAME(physicsWorld(_:didBegin:));
- (void)physicsWorld:(SCNPhysicsWorld *)world didUpdateContact:(SCNPhysicsContact *)contact NS_SWIFT_NAME(physicsWorld(_:didUpdate:));
- (void)physicsWorld:(SCNPhysicsWorld *)world didEndContact:(SCNPhysicsContact *)contact NS_SWIFT_NAME(physicsWorld(_:didEnd:));
@end

@protocol SCNProgramDelegate <NSObject>
@optional
- (void)program:(SCNProgram *)program handleError:(NSError *)error NS_SWIFT_NAME(program(_:handleError:));
- (BOOL)programIsOpaque:(SCNProgram *)program NS_SWIFT_NAME(programIsOpaque(_:));
- (BOOL)program:(SCNProgram *)program bindValueForSymbol:(NSString *)symbol atLocation:(unsigned int)location programID:(unsigned int)programID renderer:(SCNRenderer *)renderer NS_SWIFT_NAME(program(_:bindValueForSymbol:atLocation:programID:renderer:));
- (void)program:(SCNProgram *)program unbindValueForSymbol:(NSString *)symbol atLocation:(unsigned int)location programID:(unsigned int)programID renderer:(SCNRenderer *)renderer NS_SWIFT_NAME(program(_:unbindValueForSymbol:atLocation:programID:renderer:));
@end

@protocol SCNSceneExportDelegate <NSObject>
@optional
- (nullable NSURL *)writeImage:(UIImage *)image withSceneDocumentURL:(NSURL *)documentURL originalImageURL:(nullable NSURL *)originalImageURL NS_SWIFT_NAME(write(_:withSceneDocumentURL:originalImageURL:));
@end

@protocol SCNSceneRenderer <NSObject>
@property(nonatomic, retain, nullable) SCNScene *scene;
- (void)presentScene:(SCNScene *)scene withTransition:(SKTransition *)transition incomingPointOfView:(nullable SCNNode *)pointOfView completionHandler:(nullable void (^)(void))completionHandler NS_SWIFT_NAME(present(_:with:incomingPointOfView:completionHandler:));
@property(nonatomic, retain, nullable) SCNNode *pointOfView;
@property(nonatomic) BOOL autoenablesDefaultLighting;
@property(nonatomic, getter=isJitteringEnabled) BOOL jitteringEnabled;
@property(nonatomic) BOOL showsStatistics;
@property(nonatomic) SCNDebugOptions debugOptions;
@property(nonatomic, readonly) SCNRenderingAPI renderingAPI;
@property(nonatomic) NSTimeInterval sceneTime;
@property(getter=isPlaying) BOOL playing;
@property(nonatomic) BOOL loops;
- (BOOL)prepareObject:(id)object shouldAbortBlock:(nullable BOOL (^)(void))block NS_SWIFT_NAME(prepare(_:shouldAbortBlock:));
- (void)prepareObjects:(NSArray *)objects withCompletionHandler:(nullable void (^)(BOOL success))completionHandler NS_SWIFT_NAME(prepare(_:completionHandler:));
- (NSArray<SCNHitTestResult *> *)hitTest:(CGPoint)point options:(nullable NSDictionary<SCNHitTestOption, id> *)options NS_SWIFT_NAME(hitTest(_:options:));
- (BOOL)isNodeInsideFrustum:(SCNNode *)node withPointOfView:(SCNNode *)pointOfView NS_SWIFT_NAME(isNode(_:insideFrustumOf:));
- (NSArray<SCNNode *> *)nodesInsideFrustumWithPointOfView:(SCNNode *)pointOfView NS_SWIFT_NAME(nodesInsideFrustum(of:));
- (SCNVector3)projectPoint:(SCNVector3)point NS_SWIFT_NAME(projectPoint(_:));
- (SCNVector3)unprojectPoint:(SCNVector3)point NS_SWIFT_NAME(unprojectPoint(_:));
@property(nonatomic, weak, nullable) id<SCNSceneRendererDelegate> delegate;
@property(nonatomic, readonly, nullable) id<MTLRenderCommandEncoder> currentRenderCommandEncoder;
@property(nonatomic, readonly, nullable) id<MTLDevice> device;
@property(nonatomic, readonly) MTLPixelFormat colorPixelFormat;
@property(nonatomic, readonly) MTLPixelFormat depthPixelFormat;
@property(nonatomic, readonly) MTLPixelFormat stencilPixelFormat;
@property(nonatomic, readonly, nullable) id<MTLCommandQueue> commandQueue;
@property(nonatomic, readonly, nullable) void *context;
@property(nonatomic, retain, nullable) SKScene *overlaySKScene;
@property(nonatomic, retain, nullable) SCNNode *audioListener;
@property(nonatomic, readonly) AVAudioEnvironmentNode *audioEnvironmentNode;
@property(nonatomic, readonly) AVAudioEngine *audioEngine;
@property(nonatomic, readonly) MTLRenderPassDescriptor *currentRenderPassDescriptor;
@property(nonatomic) NSTimeInterval currentTime;
@property(nonatomic, readonly) CGRect currentViewport;
@property(nonatomic, getter=isTemporalAntialiasingEnabled) BOOL temporalAntialiasingEnabled;
@property(nonatomic) BOOL usesReverseZ;
@property(nonatomic, readonly) CGColorSpaceRef workingColorSpace;
@end

@protocol SCNSceneRendererDelegate <NSObject>
@optional
- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time NS_SWIFT_NAME(renderer(_:updateAtTime:));
- (void)renderer:(id<SCNSceneRenderer>)renderer didApplyAnimationsAtTime:(NSTimeInterval)time NS_SWIFT_NAME(renderer(_:didApplyAnimationsAtTime:));
- (void)renderer:(id<SCNSceneRenderer>)renderer didSimulatePhysicsAtTime:(NSTimeInterval)time NS_SWIFT_NAME(renderer(_:didSimulatePhysicsAtTime:));
- (void)renderer:(id<SCNSceneRenderer>)renderer willRenderScene:(SCNScene *)scene atTime:(NSTimeInterval)time NS_SWIFT_NAME(renderer(_:willRenderScene:atTime:));
- (void)renderer:(id<SCNSceneRenderer>)renderer didRenderScene:(SCNScene *)scene atTime:(NSTimeInterval)time NS_SWIFT_NAME(renderer(_:didRenderScene:atTime:));
- (void)renderer:(id<SCNSceneRenderer>)renderer didApplyConstraintsAtTime:(NSTimeInterval)time NS_SWIFT_NAME(renderer(_:didApplyConstraintsAtTime:));
@end

@protocol SCNShadable <NSObject>
@property(nonatomic, retain, nullable) SCNProgram *program;
@property(nonatomic, copy, nullable) NSDictionary<SCNShaderModifierEntryPoint, NSString *> *shaderModifiers;
- (void)handleBindingOfSymbol:(NSString *)symbol usingBlock:(SCNBindingBlock)block NS_SWIFT_NAME(handleBinding(ofSymbol:handler:));
- (void)handleUnbindingOfSymbol:(NSString *)symbol usingBlock:(SCNBindingBlock)block NS_SWIFT_NAME(handleUnbinding(ofSymbol:handler:));
@property(nonatomic, retain, nullable) NSNumber *minimumLanguageVersion;
@end

@protocol SCNTechniqueSupport <NSObject>
@property(nonatomic, copy, nullable) SCNTechnique *technique;
@end

@interface SCNConstraint : NSObject <SCNAnimatable, NSCopying, NSSecureCoding>
@property(nonatomic) CGFloat influenceFactor;
@property(nonatomic, getter=isEnabled) BOOL enabled;
@property(nonatomic, getter=isIncremental) BOOL incremental;
@end

@interface SCNAccelerationConstraint : SCNConstraint
@property(nonatomic) CGFloat damping;
@property(nonatomic) CGFloat decelerationDistance;
@property(nonatomic) CGFloat maximumLinearAcceleration;
@property(nonatomic) CGFloat maximumLinearVelocity;
+ (instancetype)accelerationConstraint;
@end

@interface SCNAction : NSObject <NSCopying, NSSecureCoding>
+ (SCNAction *)moveByX:(CGFloat)deltaX y:(CGFloat)deltaY z:(CGFloat)deltaZ duration:(NSTimeInterval)duration NS_SWIFT_NAME(moveBy(x:y:z:duration:));
+ (SCNAction *)moveBy:(SCNVector3)delta duration:(NSTimeInterval)duration NS_SWIFT_NAME(move(by:duration:));
+ (SCNAction *)moveTo:(SCNVector3)location duration:(NSTimeInterval)duration NS_SWIFT_NAME(move(to:duration:));
+ (SCNAction *)rotateByX:(CGFloat)xAngle y:(CGFloat)yAngle z:(CGFloat)zAngle duration:(NSTimeInterval)duration NS_SWIFT_NAME(rotateBy(x:y:z:duration:));
+ (SCNAction *)rotateToX:(CGFloat)xAngle y:(CGFloat)yAngle z:(CGFloat)zAngle duration:(NSTimeInterval)duration NS_SWIFT_NAME(rotateTo(x:y:z:duration:));
+ (SCNAction *)rotateToX:(CGFloat)xAngle y:(CGFloat)yAngle z:(CGFloat)zAngle duration:(NSTimeInterval)duration shortestUnitArc:(BOOL)shortestUnitArc NS_SWIFT_NAME(rotateTo(x:y:z:duration:usesShortestUnitArc:));
+ (SCNAction *)rotateByAngle:(CGFloat)angle aroundAxis:(SCNVector3)axis duration:(NSTimeInterval)duration NS_SWIFT_NAME(rotate(by:around:duration:));
+ (SCNAction *)rotateToAxisAngle:(SCNVector4)axisAngle duration:(NSTimeInterval)duration NS_SWIFT_NAME(rotate(toAxisAngle:duration:));
+ (SCNAction *)scaleBy:(CGFloat)scale duration:(NSTimeInterval)sec NS_SWIFT_NAME(scale(by:duration:));
+ (SCNAction *)scaleTo:(CGFloat)scale duration:(NSTimeInterval)sec NS_SWIFT_NAME(scale(to:duration:));
+ (SCNAction *)fadeInWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(fadeIn(duration:));
+ (SCNAction *)fadeOutWithDuration:(NSTimeInterval)sec NS_SWIFT_NAME(fadeOut(duration:));
+ (SCNAction *)fadeOpacityBy:(CGFloat)factor duration:(NSTimeInterval)sec NS_SWIFT_NAME(fadeOpacity(by:duration:));
+ (SCNAction *)fadeOpacityTo:(CGFloat)opacity duration:(NSTimeInterval)sec NS_SWIFT_NAME(fadeOpacity(to:duration:));
+ (SCNAction *)hide;
+ (SCNAction *)unhide;
+ (SCNAction *)removeFromParentNode;
+ (SCNAction *)playAudioSource:(SCNAudioSource *)source waitForCompletion:(BOOL)wait NS_SWIFT_NAME(playAudio(_:waitForCompletion:));
+ (SCNAction *)group:(NSArray<SCNAction *> *)actions NS_SWIFT_NAME(group(_:));
+ (SCNAction *)sequence:(NSArray<SCNAction *> *)actions NS_SWIFT_NAME(sequence(_:));
+ (SCNAction *)repeatAction:(SCNAction *)action count:(NSUInteger)count NS_SWIFT_NAME(repeat(_:count:));
+ (SCNAction *)repeatActionForever:(SCNAction *)action NS_SWIFT_NAME(repeatForever(_:));
+ (SCNAction *)waitForDuration:(NSTimeInterval)sec NS_SWIFT_NAME(wait(duration:));
+ (SCNAction *)waitForDuration:(NSTimeInterval)sec withRange:(NSTimeInterval)durationRange NS_SWIFT_NAME(wait(duration:withRange:));
+ (SCNAction *)runBlock:(void (^)(SCNNode *node))block NS_SWIFT_NAME(run(_:));
+ (SCNAction *)runBlock:(void (^)(SCNNode *node))block queue:(dispatch_queue_t)queue NS_SWIFT_NAME(run(_:queue:));
+ (SCNAction *)customActionWithDuration:(NSTimeInterval)seconds actionBlock:(void (^)(SCNNode *node, CGFloat elapsedTime))block NS_SWIFT_NAME(customAction(duration:action:));
+ (SCNAction *)javaScriptActionWithScript:(NSString *)script duration:(NSTimeInterval)seconds NS_SWIFT_NAME(javaScriptAction(withScript:duration:));
- (SCNAction *)reversedAction NS_SWIFT_NAME(reversed());
@property(nonatomic) NSTimeInterval duration;
@property(nonatomic) CGFloat speed;
@property(nonatomic) SCNActionTimingMode timingMode;
@property(nonatomic, copy, nullable) SCNActionTimingFunction timingFunction;
@end

@interface SCNAnimation : NSObject <NSCopying, NSSecureCoding, SCNAnimation>
+ (SCNAnimation *)animationWithCAAnimation:(CAAnimation *)caAnimation NS_SWIFT_NAME(init(caAnimation:));
+ (SCNAnimation *)animationWithContentsOfURL:(NSURL *)animationUrl NS_SWIFT_NAME(init(contentsOf:));
+ (SCNAnimation *)animationNamed:(NSString *)animationName NS_SWIFT_NAME(init(named:));
@property(nonatomic, copy, nullable) SCNAnimationDidStartBlock animationDidStart;
@property(nonatomic, copy, nullable) SCNAnimationDidStopBlock animationDidStop;
@property(nonatomic, copy, nullable) NSArray<SCNAnimationEvent *> *animationEvents;
@property(nonatomic) BOOL autoreverses;
@property(nonatomic) NSTimeInterval blendInDuration;
@property(nonatomic) NSTimeInterval blendOutDuration;
@property(nonatomic) NSTimeInterval duration;
@property(nonatomic) BOOL fillsBackward;
@property(nonatomic) BOOL fillsForward;
@property(nonatomic, getter=isAdditive) BOOL additive;
@property(nonatomic, getter=isAppliedOnCompletion) BOOL appliedOnCompletion;
@property(nonatomic, getter=isCumulative) BOOL cumulative;
@property(nonatomic, getter=isRemovedOnCompletion) BOOL removedOnCompletion;
@property(nonatomic, copy, nullable) NSString *keyPath;
@property(nonatomic) CGFloat repeatCount;
@property(nonatomic) NSTimeInterval startDelay;
@property(nonatomic) NSTimeInterval timeOffset;
@property(nonatomic, retain, null_resettable) SCNTimingFunction *timingFunction;
@property(nonatomic) BOOL usesSceneTimeBase;
@end

@interface SCNAnimationEvent : NSObject
+ (instancetype)animationEventWithKeyTime:(CGFloat)time block:(SCNAnimationEventBlock)eventBlock NS_SWIFT_NAME(init(keyTime:block:));
@end

@interface SCNAnimationPlayer : NSObject <SCNAnimatable, NSCopying, NSSecureCoding>
+ (SCNAnimationPlayer *)animationPlayerWithAnimation:(SCNAnimation *)animation NS_SWIFT_NAME(init(animation:));
@property(nonatomic, readonly) SCNAnimation *animation;
@property(nonatomic) CGFloat blendFactor;
@property(nonatomic) BOOL paused;
@property(nonatomic) CGFloat speed;
- (void)play;
- (void)stop;
- (void)stopWithBlendOutDuration:(NSTimeInterval)duration NS_SWIFT_NAME(stop(withBlendOutDuration:));
@end

@interface SCNAudioPlayer : NSObject
- (instancetype)initWithSource:(SCNAudioSource *)source NS_SWIFT_NAME(init(source:));
- (instancetype)initWithAVAudioNode:(AVAudioNode *)audioNode NS_SWIFT_NAME(init(avAudioNode:));
@property(nonatomic, readonly, nullable) SCNAudioSource *audioSource;
@property(nonatomic, readonly, nullable) AVAudioNode *audioNode;
@property(nonatomic, copy, nullable) void (^willStartPlayback)(void);
@property(nonatomic, copy, nullable) void (^didFinishPlayback)(void);
+ (instancetype)audioPlayerWithAVAudioNode:(AVAudioNode *)audioNode;
+ (instancetype)audioPlayerWithSource:(SCNAudioSource *)source;
@end

@interface SCNAudioSource : NSObject <NSCopying, NSSecureCoding>
+ (nullable instancetype)audioSourceNamed:(NSString *)fileName NS_SWIFT_NAME(init(named:));
- (nullable instancetype)initWithFileNamed:(NSString *)name NS_SWIFT_NAME(init(fileNamed:));
- (nullable instancetype)initWithURL:(NSURL *)url NS_SWIFT_NAME(init(url:));
@property(nonatomic, getter=isPositional) BOOL positional;
- (void)load;
@property(nonatomic) float volume;
@property(nonatomic) float rate;
@property(nonatomic) float reverbBlend;
@property(nonatomic) BOOL loops;
@property(nonatomic) BOOL shouldStream;
@end

@interface SCNAvoidOccluderConstraint : SCNConstraint
+ (instancetype)avoidOccluderConstraintWithTarget:(nullable SCNNode *)target NS_SWIFT_NAME(init(target:));
@property(nonatomic) CGFloat bias;
@property(nonatomic) NSUInteger occluderCategoryBitMask;
@property(nonatomic, retain, nullable) SCNNode *target;
@property(nonatomic, assign, nullable) id<SCNAvoidOccluderConstraintDelegate> delegate;
@end

@interface SCNBillboardConstraint : SCNConstraint
@property(nonatomic) SCNBillboardAxis freeAxes;
+ (instancetype)billboardConstraint;
@end

@interface SCNGeometry : NSObject <SCNAnimatable, SCNBoundingVolume, SCNShadable, NSCopying, NSSecureCoding>
+ (instancetype)geometryWithSources:(NSArray<SCNGeometrySource *> *)sources elements:(nullable NSArray<SCNGeometryElement *> *)elements NS_SWIFT_NAME(init(sources:elements:));
@property(nonatomic, copy, nullable) NSString *name;
@property(nonatomic, copy) NSArray<SCNMaterial *> *materials;
@property(nonatomic, retain, nullable) SCNMaterial *firstMaterial;
- (nullable SCNMaterial *)materialWithName:(NSString *)name NS_SWIFT_NAME(material(named:));
- (void)insertMaterial:(SCNMaterial *)material atIndex:(NSUInteger)index NS_SWIFT_NAME(insertMaterial(_:at:));
- (void)removeMaterialAtIndex:(NSUInteger)index NS_SWIFT_NAME(removeMaterial(at:));
- (void)replaceMaterialAtIndex:(NSUInteger)index withMaterial:(SCNMaterial *)material NS_SWIFT_NAME(replaceMaterial(at:with:));
@property(nonatomic, readonly) NSArray<SCNGeometryElement *> *geometryElements NS_SWIFT_NAME(elements);
@property(nonatomic, readonly) NSArray<SCNGeometrySource *> *geometrySources NS_SWIFT_NAME(sources);
@property(nonatomic, readonly) NSInteger geometryElementCount NS_SWIFT_NAME(elementCount);
- (SCNGeometryElement *)geometryElementAtIndex:(NSInteger)elementIndex NS_SWIFT_NAME(element(at:));
- (NSArray<SCNGeometrySource *> *)geometrySourcesForSemantic:(SCNGeometrySourceSemantic)semantic NS_SWIFT_NAME(sources(for:));
@property(nonatomic, copy, nullable) NSArray<SCNLevelOfDetail *> *levelsOfDetail;
@property(nonatomic) NSUInteger subdivisionLevel;
@property(nonatomic, retain, nullable) SCNGeometryElement *edgeCreasesElement;
@property(nonatomic, retain, nullable) SCNGeometrySource *edgeCreasesSource;
@property(nonatomic) BOOL wantsAdaptiveSubdivision;
@property(nonatomic, retain, nullable) SCNGeometryTessellator *tessellator;
+ (instancetype)geometryWithSources:(NSArray<SCNGeometrySource *> *)sources elements:(nullable NSArray<SCNGeometryElement *> *)elements sourceChannels:(nullable NSArray<NSNumber *> *)sourceChannels NS_SWIFT_NAME(init(sources:elements:sourceChannels:));
@property(nonatomic, readonly, nullable) NSArray<NSNumber *> *geometrySourceChannels;
+ (instancetype)geometry;
@end

@interface SCNBox : SCNGeometry
+ (instancetype)boxWithWidth:(CGFloat)width height:(CGFloat)height length:(CGFloat)length chamferRadius:(CGFloat)chamferRadius NS_SWIFT_NAME(init(width:height:length:chamferRadius:));
@property(nonatomic) CGFloat width;
@property(nonatomic) CGFloat height;
@property(nonatomic) CGFloat length;
@property(nonatomic) NSInteger widthSegmentCount;
@property(nonatomic) NSInteger heightSegmentCount;
@property(nonatomic) NSInteger lengthSegmentCount;
@property(nonatomic) CGFloat chamferRadius;
@property(nonatomic) NSInteger chamferSegmentCount;
@end

@interface SCNCamera : NSObject <SCNAnimatable, SCNTechniqueSupport, NSCopying, NSSecureCoding>
@property(nonatomic, copy, nullable) NSString *name;
@property(nonatomic) double zNear;
@property(nonatomic) double zFar;
@property(nonatomic) BOOL automaticallyAdjustsZRange;
@property(nonatomic) CGFloat fieldOfView;
@property(nonatomic) CGFloat focalLength;
@property(nonatomic) CGFloat sensorHeight;
@property(nonatomic) SCNCameraProjectionDirection projectionDirection;
@property(nonatomic) SCNMatrix4 projectionTransform;
@property(nonatomic) BOOL usesOrthographicProjection;
@property(nonatomic) double orthographicScale;
@property(nonatomic) NSUInteger categoryBitMask;
@property(nonatomic) BOOL wantsDepthOfField;
@property(nonatomic) CGFloat focusDistance;
@property(nonatomic) CGFloat fStop;
@property(nonatomic) NSInteger apertureBladeCount;
@property(nonatomic) NSInteger focalBlurSampleCount;
@property(nonatomic) CGFloat motionBlurIntensity;
@property(nonatomic) BOOL wantsHDR;
@property(nonatomic) CGFloat exposureOffset;
@property(nonatomic) CGFloat averageGray;
@property(nonatomic) CGFloat whitePoint;
@property(nonatomic) CGFloat minimumExposure;
@property(nonatomic) CGFloat maximumExposure;
@property(nonatomic) BOOL wantsExposureAdaptation;
@property(nonatomic) CGFloat exposureAdaptationBrighteningSpeedFactor;
@property(nonatomic) CGFloat exposureAdaptationDarkeningSpeedFactor;
@property(nonatomic) CGFloat contrast;
@property(nonatomic) CGFloat saturation;
@property(nonatomic, readonly) SCNMaterialProperty *colorGrading;
@property(nonatomic) CGFloat bloomIntensity;
@property(nonatomic) CGFloat bloomThreshold;
@property(nonatomic) CGFloat bloomBlurRadius;
@property(nonatomic) CGFloat colorFringeIntensity;
@property(nonatomic) CGFloat colorFringeStrength;
@property(nonatomic) CGFloat vignettingIntensity;
@property(nonatomic) CGFloat vignettingPower;
@property(nonatomic) CGFloat screenSpaceAmbientOcclusionIntensity;
@property(nonatomic) CGFloat screenSpaceAmbientOcclusionRadius;
@property(nonatomic) CGFloat screenSpaceAmbientOcclusionBias;
@property(nonatomic) CGFloat screenSpaceAmbientOcclusionDepthThreshold;
@property(nonatomic) CGFloat screenSpaceAmbientOcclusionNormalThreshold;
@property(nonatomic) double yFov;
@property(nonatomic) double xFov;
@property(nonatomic) CGFloat focalDistance;
@property(nonatomic) CGFloat focalSize;
@property(nonatomic) CGFloat focalBlurRadius;
@property(nonatomic) CGFloat aperture;
@property(nonatomic) NSInteger bloomIterationCount;
@property(nonatomic) CGFloat bloomIterationSpread;
@property(nonatomic) CGFloat grainIntensity;
@property(nonatomic) BOOL grainIsColored;
@property(nonatomic) CGFloat grainScale;
@property(nonatomic) CGFloat whiteBalanceTemperature;
@property(nonatomic) CGFloat whiteBalanceTint;
- (SCNMatrix4)projectionTransformWithViewportSize:(CGSize)viewportSize NS_SWIFT_NAME(projectionTransform(withViewportSize:));
+ (instancetype)camera;
@end

@interface SCNCameraController : NSObject
@property(nonatomic, assign, nullable) id<SCNCameraControllerDelegate> delegate;
@property(nonatomic) BOOL automaticTarget;
@property(nonatomic) BOOL inertiaEnabled;
@property(nonatomic) float inertiaFriction;
@property(nonatomic) SCNInteractionMode interactionMode;
@property(nonatomic, readonly, getter=isInertiaRunning) BOOL inertiaRunning;
@property(nonatomic) float maximumHorizontalAngle;
@property(nonatomic) float maximumVerticalAngle;
@property(nonatomic) float minimumHorizontalAngle;
@property(nonatomic) float minimumVerticalAngle;
@property(nonatomic, retain, nullable) SCNNode *pointOfView;
@property(nonatomic) SCNVector3 target;
@property(nonatomic) SCNVector3 worldUp;
- (void)beginInteraction:(CGPoint)location withViewport:(CGSize)viewport NS_SWIFT_NAME(beginInteraction(_:withViewport:));
- (void)clearRoll;
- (void)continueInteraction:(CGPoint)location withViewport:(CGSize)viewport sensitivity:(CGFloat)sensitivity NS_SWIFT_NAME(continueInteraction(_:withViewport:sensitivity:));
- (void)dollyBy:(float)delta onScreenPoint:(CGPoint)point viewport:(CGSize)viewport NS_SWIFT_NAME(dolly(by:onScreenPoint:viewport:));
- (void)dollyToTarget:(float)delta NS_SWIFT_NAME(dolly(toTarget:));
- (void)endInteraction:(CGPoint)location withViewport:(CGSize)viewport velocity:(CGPoint)velocity NS_SWIFT_NAME(endInteraction(_:withViewport:velocity:));
- (void)frameNodes:(NSArray<SCNNode *> *)nodes NS_SWIFT_NAME(frameNodes(_:));
- (void)rollBy:(float)delta aroundScreenPoint:(CGPoint)point viewport:(CGSize)viewport NS_SWIFT_NAME(roll(by:aroundScreenPoint:viewport:));
- (void)rollAroundTarget:(float)delta NS_SWIFT_NAME(rollAroundTarget(_:));
- (void)rotateByX:(float)deltaX Y:(float)deltaY NS_SWIFT_NAME(rotateBy(x:y:));
- (void)stopInertia;
- (void)translateInCameraSpaceByX:(float)deltaX Y:(float)deltaY Z:(float)deltaZ NS_SWIFT_NAME(translateInCameraSpaceBy(x:y:z:));
@end

@interface SCNCapsule : SCNGeometry
+ (instancetype)capsuleWithCapRadius:(CGFloat)capRadius height:(CGFloat)height NS_SWIFT_NAME(init(capRadius:height:));
@property(nonatomic) CGFloat capRadius;
@property(nonatomic) CGFloat height;
@property(nonatomic) NSInteger radialSegmentCount;
@property(nonatomic) NSInteger capSegmentCount;
@property(nonatomic) NSInteger heightSegmentCount;
@end

@interface SCNCone : SCNGeometry
+ (instancetype)coneWithTopRadius:(CGFloat)topRadius bottomRadius:(CGFloat)bottomRadius height:(CGFloat)height NS_SWIFT_NAME(init(topRadius:bottomRadius:height:));
@property(nonatomic) CGFloat topRadius;
@property(nonatomic) CGFloat bottomRadius;
@property(nonatomic) CGFloat height;
@property(nonatomic) NSInteger radialSegmentCount;
@property(nonatomic) NSInteger heightSegmentCount;
@end

@interface SCNCylinder : SCNGeometry
+ (instancetype)cylinderWithRadius:(CGFloat)radius height:(CGFloat)height NS_SWIFT_NAME(init(radius:height:));
@property(nonatomic) CGFloat radius;
@property(nonatomic) CGFloat height;
@property(nonatomic) NSInteger radialSegmentCount;
@property(nonatomic) NSInteger heightSegmentCount;
@end

@interface SCNDistanceConstraint : SCNConstraint
+ (instancetype)distanceConstraintWithTarget:(nullable SCNNode *)target NS_SWIFT_NAME(init(target:));
@property(nonatomic) CGFloat maximumDistance;
@property(nonatomic) CGFloat minimumDistance;
@property(nonatomic, retain, nullable) SCNNode *target;
@end

@interface SCNFloor : SCNGeometry
@property(nonatomic) CGFloat reflectivity;
@property(nonatomic) CGFloat reflectionFalloffEnd;
@property(nonatomic) CGFloat reflectionFalloffStart;
@property(nonatomic) CGFloat reflectionResolutionScaleFactor;
@property(nonatomic) NSUInteger reflectionCategoryBitMask;
@property(nonatomic) CGFloat width;
@property(nonatomic) CGFloat length;
+ (instancetype)floor;
@end

@interface SCNGeometryElement : NSObject <NSSecureCoding>
+ (instancetype)geometryElementWithData:(nullable NSData *)data primitiveType:(SCNGeometryPrimitiveType)primitiveType primitiveCount:(NSInteger)primitiveCount bytesPerIndex:(NSInteger)bytesPerIndex NS_SWIFT_NAME(init(data:primitiveType:primitiveCount:bytesPerIndex:));
@property(nonatomic, readonly) NSData *data;
@property(nonatomic, readonly) NSInteger bytesPerIndex;
@property(nonatomic, readonly) SCNGeometryPrimitiveType primitiveType;
@property(nonatomic, readonly) NSInteger primitiveCount;
@property(nonatomic) NSRange primitiveRange;
@property(nonatomic) CGFloat pointSize;
@property(nonatomic) CGFloat minimumPointScreenSpaceRadius;
@property(nonatomic) CGFloat maximumPointScreenSpaceRadius;
+ (instancetype)geometryElementWithBuffer:(id<MTLBuffer>)buffer primitiveType:(SCNGeometryPrimitiveType)primitiveType primitiveCount:(NSInteger)primitiveCount bytesPerIndex:(NSInteger)bytesPerIndex NS_SWIFT_NAME(init(buffer:primitiveType:primitiveCount:bytesPerIndex:));
+ (instancetype)geometryElementWithBuffer:(id<MTLBuffer>)buffer primitiveType:(SCNGeometryPrimitiveType)primitiveType primitiveCount:(NSInteger)primitiveCount indicesChannelCount:(NSInteger)indicesChannelCount interleavedIndicesChannels:(BOOL)interleavedIndicesChannels bytesPerIndex:(NSInteger)bytesPerIndex NS_SWIFT_NAME(init(buffer:primitiveType:primitiveCount:indicesChannelCount:interleavedIndicesChannels:bytesPerIndex:));
+ (instancetype)geometryElementWithData:(nullable NSData *)data primitiveType:(SCNGeometryPrimitiveType)primitiveType primitiveCount:(NSInteger)primitiveCount indicesChannelCount:(NSInteger)indicesChannelCount interleavedIndicesChannels:(BOOL)interleavedIndicesChannels bytesPerIndex:(NSInteger)bytesPerIndex NS_SWIFT_NAME(init(data:primitiveType:primitiveCount:indicesChannelCount:interleavedIndicesChannels:bytesPerIndex:));
@property(nonatomic, readonly, getter=hasInterleavedIndicesChannels) BOOL interleavedIndicesChannels;
@property(nonatomic, readonly) NSInteger indicesChannelCount;
@end

@interface SCNGeometrySource : NSObject <NSSecureCoding>
+ (instancetype)geometrySourceWithData:(NSData *)data semantic:(SCNGeometrySourceSemantic)semantic vectorCount:(NSInteger)vectorCount floatComponents:(BOOL)floatComponents componentsPerVector:(NSInteger)componentsPerVector bytesPerComponent:(NSInteger)bytesPerComponent dataOffset:(NSInteger)offset dataStride:(NSInteger)stride NS_SWIFT_NAME(init(data:semantic:vectorCount:usesFloatComponents:componentsPerVector:bytesPerComponent:dataOffset:dataStride:));
@property(nonatomic, readonly) NSData *data;
@property(nonatomic, readonly) SCNGeometrySourceSemantic semantic;
@property(nonatomic, readonly) NSInteger vectorCount;
@property(nonatomic, readonly) BOOL floatComponents NS_SWIFT_NAME(usesFloatComponents);
@property(nonatomic, readonly) NSInteger componentsPerVector;
@property(nonatomic, readonly) NSInteger bytesPerComponent;
@property(nonatomic, readonly) NSInteger dataOffset;
@property(nonatomic, readonly) NSInteger dataStride;
+ (instancetype)geometrySourceWithBuffer:(id<MTLBuffer>)buffer vertexFormat:(MTLVertexFormat)vertexFormat semantic:(SCNGeometrySourceSemantic)semantic vertexCount:(NSInteger)vertexCount dataOffset:(NSInteger)offset dataStride:(NSInteger)stride NS_SWIFT_NAME(init(buffer:vertexFormat:semantic:vertexCount:dataOffset:dataStride:));
+ (instancetype)geometrySourceWithNormals:(const SCNVector3 *)normals count:(NSInteger)count NS_REFINED_FOR_SWIFT;
+ (instancetype)geometrySourceWithTextureCoordinates:(const CGPoint *)texcoord count:(NSInteger)count NS_REFINED_FOR_SWIFT;
+ (instancetype)geometrySourceWithVertices:(const SCNVector3 *)vertices count:(NSInteger)count NS_REFINED_FOR_SWIFT;
@end

@interface SCNGeometryTessellator : NSObject <NSCopying, NSSecureCoding>
@property(nonatomic) SCNTessellationSmoothingMode smoothingMode;
@property(nonatomic) CGFloat edgeTessellationFactor;
@property(nonatomic) CGFloat insideTessellationFactor;
@property(nonatomic, getter=isAdaptive) BOOL adaptive;
@property(nonatomic, getter=isScreenSpace) BOOL screenSpace;
@property(nonatomic) CGFloat maximumEdgeLength;
@property(nonatomic) CGFloat tessellationFactorScale;
@property(nonatomic) MTLTessellationPartitionMode tessellationPartitionMode;
@end

@interface SCNHitTestResult : NSObject
@property(nonatomic, readonly) SCNNode *node;
@property(nonatomic, readonly) NSInteger geometryIndex;
@property(nonatomic, readonly) NSInteger faceIndex;
@property(nonatomic, readonly) SCNVector3 localCoordinates;
@property(nonatomic, readonly) SCNVector3 worldCoordinates;
@property(nonatomic, readonly) SCNVector3 localNormal;
@property(nonatomic, readonly) SCNVector3 worldNormal;
@property(nonatomic, readonly) SCNMatrix4 modelTransform;
- (CGPoint)textureCoordinatesWithMappingChannel:(NSInteger)channel NS_SWIFT_NAME(textureCoordinates(withMappingChannel:));
@property(nonatomic, readonly, nullable) SCNNode *boneNode;
@property(nonatomic, readonly) simd_float4x4 simdModelTransform;
@property(nonatomic, readonly) simd_float3 simdWorldCoordinates;
@property(nonatomic, readonly) simd_float3 simdWorldNormal;
@end

@interface SCNIKConstraint : SCNConstraint
- (instancetype)initWithChainRootNode:(SCNNode *)chainRootNode NS_SWIFT_NAME(init(chainRootNode:));
+ (instancetype)inverseKinematicsConstraintWithChainRootNode:(SCNNode *)chainRootNode NS_SWIFT_NAME(inverseKinematicsConstraint(chainRootNode:));
@property(nonatomic, readonly) SCNNode *chainRootNode;
- (CGFloat)maxAllowedRotationAngleForJoint:(SCNNode *)node NS_SWIFT_NAME(maxAllowedRotationAngle(forJoint:));
- (void)setMaxAllowedRotationAngle:(CGFloat)angle forJoint:(SCNNode *)node NS_SWIFT_NAME(setMaxAllowedRotationAngle(_:forJoint:));
@property(nonatomic) SCNVector3 targetPosition;
@end

@interface SCNLevelOfDetail : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)levelOfDetailWithGeometry:(nullable SCNGeometry *)geometry screenSpaceRadius:(CGFloat)radius NS_SWIFT_NAME(init(geometry:screenSpaceRadius:));
+ (instancetype)levelOfDetailWithGeometry:(nullable SCNGeometry *)geometry worldSpaceDistance:(CGFloat)distance NS_SWIFT_NAME(init(geometry:worldSpaceDistance:));
@property(readonly, nullable) SCNGeometry *geometry;
@property(readonly) CGFloat screenSpaceRadius;
@property(readonly) CGFloat worldSpaceDistance;
@end

@interface SCNLight : NSObject <SCNAnimatable, SCNTechniqueSupport, NSCopying, NSSecureCoding>
@property(nonatomic, copy) SCNLightType type;
@property(nonatomic, retain) id color;
@property(nonatomic) CGFloat temperature;
@property(nonatomic) CGFloat intensity;
@property(nonatomic, copy, readonly) NSData *sphericalHarmonicsCoefficients;
@property(nonatomic, copy, nullable) NSString *name;
- (nullable id)attributeForKey:(NSString *)key NS_SWIFT_NAME(attribute(forKey:));
- (void)setAttribute:(nullable id)attribute forKey:(NSString *)key NS_SWIFT_NAME(setAttribute(_:forKey:));
@property(nonatomic) CGFloat attenuationStartDistance;
@property(nonatomic) CGFloat attenuationEndDistance;
@property(nonatomic) CGFloat attenuationFalloffExponent;
@property(nonatomic) CGFloat spotInnerAngle;
@property(nonatomic) CGFloat spotOuterAngle;
@property(nonatomic, readonly, nullable) SCNMaterialProperty *gobo;
@property(nonatomic) BOOL castsShadow;
@property(nonatomic) CGFloat shadowRadius;
@property(nonatomic, retain) id shadowColor;
@property(nonatomic) CGSize shadowMapSize;
@property(nonatomic) NSUInteger shadowSampleCount;
@property(nonatomic) SCNShadowMode shadowMode;
@property(nonatomic) CGFloat shadowBias;
@property(nonatomic) CGFloat orthographicScale;
@property(nonatomic) CGFloat zFar;
@property(nonatomic) CGFloat zNear;
@property(nonatomic) NSUInteger categoryBitMask;
@property(nonatomic, retain, nullable) NSURL *IESProfileURL NS_SWIFT_NAME(iesProfileURL);
@property(nonatomic) simd_float3 areaExtents;
@property(nonatomic, copy, nullable) NSArray<NSValue *> *areaPolygonVertices;
@property(nonatomic) SCNLightAreaType areaType;
@property(nonatomic) BOOL automaticallyAdjustsShadowProjection;
@property(nonatomic) BOOL doubleSided;
@property(nonatomic) BOOL drawsArea;
@property(nonatomic) BOOL forcesBackFaceCasters;
@property(nonatomic) CGFloat maximumShadowDistance;
@property(nonatomic) simd_float3 parallaxCenterOffset;
@property(nonatomic) BOOL parallaxCorrectionEnabled;
@property(nonatomic) simd_float3 parallaxExtentsFactor;
@property(nonatomic, readonly, nullable) SCNMaterialProperty *probeEnvironment;
@property(nonatomic) simd_float3 probeExtents;
@property(nonatomic) simd_float3 probeOffset;
@property(nonatomic) SCNLightProbeType probeType;
@property(nonatomic) SCNLightProbeUpdateType probeUpdateType;
@property(nonatomic) BOOL sampleDistributedShadowMaps;
@property(nonatomic) NSUInteger shadowCascadeCount;
@property(nonatomic) CGFloat shadowCascadeSplittingFactor;
+ (instancetype)light;
@end

@interface SCNLookAtConstraint : SCNConstraint
+ (instancetype)lookAtConstraintWithTarget:(nullable SCNNode *)target NS_SWIFT_NAME(init(target:));
@property(nonatomic) BOOL gimbalLockEnabled NS_SWIFT_NAME(isGimbalLockEnabled);
@property(nonatomic, retain, nullable) SCNNode *target;
@property(nonatomic) SCNVector3 localFront;
@property(nonatomic) SCNVector3 targetOffset;
@property(nonatomic) SCNVector3 worldUp;
@end

@interface SCNMaterial : NSObject <SCNAnimatable, SCNShadable, NSCopying, NSSecureCoding>
@property(nonatomic, copy, nullable) NSString *name;
@property(nonatomic, copy) SCNLightingModel lightingModelName NS_SWIFT_NAME(lightingModel);
@property(nonatomic, readonly) SCNMaterialProperty *diffuse;
@property(nonatomic, readonly) SCNMaterialProperty *metalness;
@property(nonatomic, readonly) SCNMaterialProperty *roughness;
@property(nonatomic, readonly) SCNMaterialProperty *normal;
@property(nonatomic, readonly) SCNMaterialProperty *displacement;
@property(nonatomic, readonly) SCNMaterialProperty *emission;
@property(nonatomic, readonly) SCNMaterialProperty *selfIllumination;
@property(nonatomic, readonly) SCNMaterialProperty *ambientOcclusion;
@property(nonatomic, readonly) SCNMaterialProperty *ambient;
@property(nonatomic, readonly) SCNMaterialProperty *specular;
@property(nonatomic, readonly) SCNMaterialProperty *reflective;
@property(nonatomic, readonly) SCNMaterialProperty *multiply;
@property(nonatomic, readonly) SCNMaterialProperty *transparent;
@property(nonatomic) CGFloat shininess;
@property(nonatomic) CGFloat fresnelExponent;
@property(nonatomic) BOOL locksAmbientWithDiffuse;
@property(nonatomic) CGFloat transparency;
@property(nonatomic) SCNTransparencyMode transparencyMode;
@property(nonatomic) SCNBlendMode blendMode;
@property(nonatomic, getter=isLitPerPixel) BOOL litPerPixel;
@property(nonatomic, getter=isDoubleSided) BOOL doubleSided;
@property(nonatomic) SCNCullMode cullMode;
@property(nonatomic) SCNFillMode fillMode;
@property(nonatomic) BOOL writesToDepthBuffer;
@property(nonatomic) BOOL readsFromDepthBuffer;
@property(nonatomic) SCNColorMask colorBufferWriteMask;
@property(nonatomic, readonly) SCNMaterialProperty *clearCoat;
@property(nonatomic, readonly) SCNMaterialProperty *clearCoatNormal;
@property(nonatomic, readonly) SCNMaterialProperty *clearCoatRoughness;
+ (instancetype)material;
@end

@interface SCNMaterialProperty : NSObject <SCNAnimatable, NSSecureCoding>
+ (instancetype)materialPropertyWithContents:(id)contents NS_SWIFT_NAME(init(contents:));
@property(nonatomic, retain, nullable) id contents;
@property(nonatomic) CGFloat intensity;
@property(nonatomic) SCNMatrix4 contentsTransform;
@property(nonatomic) SCNWrapMode wrapS;
@property(nonatomic) SCNWrapMode wrapT;
@property(nonatomic) SCNFilterMode minificationFilter;
@property(nonatomic) SCNFilterMode magnificationFilter;
@property(nonatomic) SCNFilterMode mipFilter;
@property(nonatomic) CGFloat maxAnisotropy;
@property(nonatomic) NSInteger mappingChannel;
@property(nonatomic, retain, nullable) id borderColor;
@property(nonatomic) SCNColorMask textureComponents;
+ (nullable id)precomputedLightingEnvironmentContentsWithData:(NSData *)data error:(NSError *_Nullable *_Nullable)error NS_SWIFT_NAME(precomputedLightingEnvironmentContents(with:));
+ (nullable id)precomputedLightingEnvironmentContentsWithURL:(NSURL *)url error:(NSError *_Nullable *_Nullable)error NS_SWIFT_NAME(precomputedLightingEnvironmentContents(with:));
+ (nullable NSData *)precomputedLightingEnvironmentDataForContents:(id)contents device:(nullable id<MTLDevice>)device error:(NSError *_Nullable *_Nullable)error NS_SWIFT_NAME(precomputedLightingEnvironmentData(forContents:device:));
@end

@interface SCNMorpher : NSObject <SCNAnimatable, NSSecureCoding>
@property(nonatomic, copy) NSArray<SCNGeometry *> *targets;
- (CGFloat)weightForTargetAtIndex:(NSUInteger)targetIndex NS_SWIFT_NAME(weight(forTargetAt:));
- (void)setWeight:(CGFloat)weight forTargetAtIndex:(NSUInteger)targetIndex NS_SWIFT_NAME(setWeight(_:forTargetAt:));
@property(nonatomic) SCNMorpherCalculationMode calculationMode;
@property BOOL unifiesNormals;
@property(nonatomic, retain) NSArray<NSNumber *> *weights;
- (void)setWeight:(CGFloat)weight forTargetNamed:(NSString *)targetName NS_SWIFT_NAME(setWeight(_:forTargetNamed:));
- (CGFloat)weightForTargetNamed:(NSString *)targetName NS_SWIFT_NAME(weight(forTargetNamed:));
@end

@interface SCNNode : NSObject <SCNAnimatable, SCNActionable, SCNBoundingVolume, NSCopying, NSSecureCoding>
+ (SCNNode *)nodeWithGeometry:(nullable SCNGeometry *)geometry NS_SWIFT_NAME(init(geometry:));
@property(nonatomic) simd_float4x4 simdTransform;
@property(nonatomic) simd_float3 simdPosition;
@property(nonatomic) simd_float4 simdRotation;
@property(nonatomic) simd_float3 simdEulerAngles;
@property(nonatomic) simd_quatf simdOrientation;
@property(nonatomic) simd_float3 simdScale;
@property(nonatomic) simd_float4x4 simdPivot;
@property(nonatomic, copy, nullable) NSString *name;
@property(nonatomic, retain, nullable) SCNLight *light;
@property(nonatomic, retain, nullable) SCNCamera *camera;
@property(nonatomic, retain, nullable) SCNGeometry *geometry;
@property(nonatomic, retain, nullable) SCNMorpher *morpher;
@property(nonatomic, retain, nullable) SCNSkinner *skinner;
@property(nonatomic) NSUInteger categoryBitMask;
@property(copy, nullable) NSArray<SCNConstraint *> *constraints;
@property(nonatomic, readonly) SCNNode *presentationNode NS_SWIFT_NAME(presentation);
@property(nonatomic, getter=isPaused) BOOL paused;
@property(nonatomic, getter=isHidden) BOOL hidden;
@property(nonatomic) CGFloat opacity;
@property(nonatomic) NSInteger renderingOrder;
@property(nonatomic) BOOL castsShadow;
@property(nonatomic) SCNMovabilityHint movabilityHint;
@property(nonatomic, readonly, nullable) SCNNode *parentNode NS_SWIFT_NAME(parent);
@property(nonatomic, readonly) NSArray<SCNNode *> *childNodes;
- (void)addChildNode:(SCNNode *)child NS_SWIFT_NAME(addChildNode(_:));
- (void)insertChildNode:(SCNNode *)child atIndex:(NSUInteger)index NS_SWIFT_NAME(insertChildNode(_:at:));
- (void)removeFromParentNode;
- (void)replaceChildNode:(SCNNode *)oldChild with:(SCNNode *)newChild NS_SWIFT_NAME(replaceChildNode(_:with:));
- (NSArray<SCNNode *> *)childNodesPassingTest:(BOOL (^)(SCNNode *child, BOOL *stop))predicate NS_SWIFT_NAME(childNodes(passingTest:));
- (nullable SCNNode *)childNodeWithName:(NSString *)name recursively:(BOOL)recursively NS_SWIFT_NAME(childNode(withName:recursively:));
- (void)enumerateChildNodesUsingBlock:(void (^)(SCNNode *child, BOOL *stop))block NS_SWIFT_NAME(enumerateChildNodes(_:));
- (void)enumerateHierarchyUsingBlock:(void (^)(SCNNode *node, BOOL *stop))block NS_SWIFT_NAME(enumerateHierarchy(_:));
@property(nonatomic, copy, nullable) NSArray<CIFilter *> *filters;
@property(nonatomic, assign, nullable) id<SCNNodeRendererDelegate> rendererDelegate;
@property(nonatomic, retain, nullable) SCNPhysicsBody *physicsBody;
@property(nonatomic, retain, nullable) SCNPhysicsField *physicsField;
- (void)addParticleSystem:(SCNParticleSystem *)system NS_SWIFT_NAME(addParticleSystem(_:));
@property(readonly, nullable) NSArray<SCNParticleSystem *> *particleSystems;
- (void)removeParticleSystem:(SCNParticleSystem *)system NS_SWIFT_NAME(removeParticleSystem(_:));
- (void)removeAllParticleSystems;
- (void)addAudioPlayer:(SCNAudioPlayer *)player NS_SWIFT_NAME(addAudioPlayer(_:));
@property(nonatomic, readonly) NSArray<SCNAudioPlayer *> *audioPlayers;
- (void)removeAudioPlayer:(SCNAudioPlayer *)player NS_SWIFT_NAME(removeAudioPlayer(_:));
- (void)removeAllAudioPlayers;
- (instancetype)clone;
- (instancetype)flattenedClone;
- (NSArray<SCNHitTestResult *> *)hitTestWithSegmentFromPoint:(SCNVector3)pointA toPoint:(SCNVector3)pointB options:(nullable NSDictionary<NSString *, id> *)options NS_SWIFT_NAME(hitTestWithSegment(from:to:options:));
- (void)simdRotateBy:(simd_quatf)worldRotation aroundTarget:(simd_float3)worldTarget NS_SWIFT_NAME(simdRotate(by:aroundTarget:));
@property(nonatomic, readonly) simd_float3 simdWorldRight;
@property(nonatomic, readonly) simd_float3 simdWorldUp;
@property(nonatomic, readonly) simd_float3 simdWorldFront;
@property(nonatomic) simd_float4x4 simdWorldTransform;
@property(nonatomic) simd_quatf simdWorldOrientation;
@property(nonatomic) simd_float3 simdWorldPosition;
- (simd_float3)simdConvertPosition:(simd_float3)position fromNode:(nullable SCNNode *)node NS_SWIFT_NAME(simdConvertPosition(_:from:));
- (simd_float3)simdConvertPosition:(simd_float3)position toNode:(nullable SCNNode *)node NS_SWIFT_NAME(simdConvertPosition(_:to:));
- (simd_float4x4)simdConvertTransform:(simd_float4x4)transform fromNode:(nullable SCNNode *)node NS_SWIFT_NAME(simdConvertTransform(_:from:));
- (simd_float4x4)simdConvertTransform:(simd_float4x4)transform toNode:(nullable SCNNode *)node NS_SWIFT_NAME(simdConvertTransform(_:to:));
- (simd_float3)simdConvertVector:(simd_float3)vector fromNode:(nullable SCNNode *)node NS_SWIFT_NAME(simdConvertVector(_:from:));
- (simd_float3)simdConvertVector:(simd_float3)vector toNode:(nullable SCNNode *)node NS_SWIFT_NAME(simdConvertVector(_:to:));
@property(nonatomic) SCNNodeFocusBehavior focusBehavior;
@property(nonatomic, weak, nullable) GKEntity *entity;
@property(nonatomic) SCNMatrix4 transform;
@property(nonatomic) SCNVector3 position;
@property(nonatomic) SCNVector4 rotation;
@property(nonatomic) SCNVector3 eulerAngles;
@property(nonatomic) SCNQuaternion orientation;
@property(nonatomic) SCNVector3 scale;
@property(nonatomic) SCNMatrix4 pivot;
- (void)rotateBy:(SCNQuaternion)worldRotation aroundTarget:(SCNVector3)worldTarget NS_SWIFT_NAME(rotate(by:aroundTarget:));
- (void)localTranslateBy:(SCNVector3)translation NS_SWIFT_NAME(localTranslate(by:));
- (void)localRotateBy:(SCNQuaternion)rotation NS_SWIFT_NAME(localRotate(by:));
- (void)lookAt:(SCNVector3)worldTarget NS_SWIFT_NAME(look(at:));
- (void)lookAt:(SCNVector3)worldTarget up:(SCNVector3)worldUp localFront:(SCNVector3)localFront NS_SWIFT_NAME(look(at:up:localFront:));
@property(nonatomic, class, readonly) SCNVector3 localRight;
@property(nonatomic, class, readonly) SCNVector3 localUp;
@property(nonatomic, class, readonly) SCNVector3 localFront;
@property(nonatomic, readonly) SCNVector3 worldRight;
@property(nonatomic, readonly) SCNVector3 worldUp;
@property(nonatomic, readonly) SCNVector3 worldFront;
@property(nonatomic, readonly) SCNMatrix4 worldTransform;
- (void)setWorldTransform:(SCNMatrix4)worldTransform NS_SWIFT_NAME(setWorldTransform(_:));
@property(nonatomic) SCNQuaternion worldOrientation;
@property(nonatomic) SCNVector3 worldPosition;
- (SCNVector3)convertPosition:(SCNVector3)position fromNode:(nullable SCNNode *)node NS_SWIFT_NAME(convertPosition(_:from:));
- (SCNVector3)convertPosition:(SCNVector3)position toNode:(nullable SCNNode *)node NS_SWIFT_NAME(convertPosition(_:to:));
- (SCNMatrix4)convertTransform:(SCNMatrix4)transform fromNode:(nullable SCNNode *)node NS_SWIFT_NAME(convertTransform(_:from:));
- (SCNMatrix4)convertTransform:(SCNMatrix4)transform toNode:(nullable SCNNode *)node NS_SWIFT_NAME(convertTransform(_:to:));
- (SCNVector3)convertVector:(SCNVector3)vector fromNode:(nullable SCNNode *)node NS_SWIFT_NAME(convertVector(_:from:));
- (SCNVector3)convertVector:(SCNVector3)vector toNode:(nullable SCNNode *)node NS_SWIFT_NAME(convertVector(_:to:));
+ (instancetype)node;
@end

@interface SCNParticlePropertyController : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)controllerWithAnimation:(CAAnimation *)animation NS_SWIFT_NAME(init(animation:));
@property(nonatomic, retain) CAAnimation *animation;
@property(nonatomic) SCNParticleInputMode inputMode;
@property(nonatomic) CGFloat inputBias;
@property(nonatomic) CGFloat inputScale;
@property(nonatomic, weak, nullable) SCNNode *inputOrigin;
@property(nonatomic, copy, nullable) SCNParticleProperty inputProperty;
@end

@interface SCNParticleSystem : NSObject <SCNAnimatable, NSCopying, NSSecureCoding>
+ (nullable instancetype)particleSystemNamed:(NSString *)name inDirectory:(nullable NSString *)directory NS_SWIFT_NAME(init(named:inDirectory:));
@property(nonatomic) CGFloat emissionDuration;
@property(nonatomic) CGFloat emissionDurationVariation;
@property(nonatomic) CGFloat idleDuration;
@property(nonatomic) CGFloat idleDurationVariation;
@property(nonatomic) BOOL loops;
@property(nonatomic) CGFloat warmupDuration;
@property(nonatomic) CGFloat birthRate;
@property(nonatomic) CGFloat birthRateVariation;
@property(nonatomic, retain, nullable) SCNGeometry *emitterShape;
@property(nonatomic) SCNParticleBirthLocation birthLocation;
@property(nonatomic) SCNParticleBirthDirection birthDirection;
@property(nonatomic) SCNVector3 emittingDirection;
@property(nonatomic) CGFloat spreadingAngle;
@property(nonatomic) CGFloat particleAngle;
@property(nonatomic) CGFloat particleAngleVariation;
@property(nonatomic) CGFloat particleVelocity;
@property(nonatomic) CGFloat particleVelocityVariation;
@property(nonatomic) CGFloat particleAngularVelocity;
@property(nonatomic) CGFloat particleAngularVelocityVariation;
@property(nonatomic) CGFloat particleLifeSpan;
@property(nonatomic) CGFloat particleLifeSpanVariation;
@property(nonatomic) CGFloat particleSize;
@property(nonatomic) CGFloat particleSizeVariation;
@property(nonatomic, retain) UIColor *particleColor;
@property(nonatomic) SCNVector4 particleColorVariation;
@property(nonatomic, retain, nullable) id particleImage;
@property(nonatomic) CGFloat fresnelExponent;
@property(nonatomic) CGFloat stretchFactor;
@property(nonatomic) NSUInteger imageSequenceRowCount;
@property(nonatomic) NSUInteger imageSequenceColumnCount;
@property(nonatomic) CGFloat imageSequenceInitialFrame;
@property(nonatomic) CGFloat imageSequenceInitialFrameVariation;
@property(nonatomic) CGFloat imageSequenceFrameRate;
@property(nonatomic) CGFloat imageSequenceFrameRateVariation;
@property(nonatomic) SCNParticleImageSequenceAnimationMode imageSequenceAnimationMode;
@property(nonatomic) BOOL affectedByGravity NS_SWIFT_NAME(isAffectedByGravity);
@property(nonatomic) BOOL affectedByPhysicsFields NS_SWIFT_NAME(isAffectedByPhysicsFields);
@property(nonatomic, copy, nullable) NSArray<SCNNode *> *colliderNodes;
@property(nonatomic) BOOL particleDiesOnCollision;
@property(nonatomic) SCNVector3 acceleration;
@property(nonatomic) CGFloat dampingFactor;
@property(nonatomic) CGFloat particleMass;
@property(nonatomic) CGFloat particleMassVariation;
@property(nonatomic) CGFloat particleCharge;
@property(nonatomic) CGFloat particleChargeVariation;
@property(nonatomic) CGFloat particleBounce;
@property(nonatomic) CGFloat particleBounceVariation;
@property(nonatomic) CGFloat particleFriction;
@property(nonatomic) CGFloat particleFrictionVariation;
@property(nonatomic, retain, nullable) SCNParticleSystem *systemSpawnedOnCollision;
@property(nonatomic, retain, nullable) SCNParticleSystem *systemSpawnedOnDying;
@property(nonatomic, retain, nullable) SCNParticleSystem *systemSpawnedOnLiving;
@property(nonatomic) SCNParticleBlendMode blendMode;
@property(nonatomic) SCNParticleOrientationMode orientationMode;
@property(nonatomic) SCNParticleSortingMode sortingMode;
@property(nonatomic, getter=isLightingEnabled) BOOL lightingEnabled;
@property(nonatomic, getter=isBlackPassEnabled) BOOL blackPassEnabled;
@property(nonatomic, getter=isLocal) BOOL local;
- (void)reset;
@property(nonatomic) CGFloat speedFactor;
- (void)handleEvent:(SCNParticleEvent)event forProperties:(NSArray<SCNParticleProperty> *)properties withBlock:(SCNParticleEventBlock)block NS_SWIFT_NAME(handle(_:forProperties:handler:));
@property(nonatomic, copy, nullable) NSDictionary<SCNParticleProperty, SCNParticlePropertyController *> *propertyControllers;
- (void)addModifierForProperties:(NSArray<SCNParticleProperty> *)properties atStage:(SCNParticleModifierStage)stage withBlock:(SCNParticleModifierBlock)block NS_SWIFT_NAME(addModifier(forProperties:at:modifier:));
- (void)removeModifiersOfStage:(SCNParticleModifierStage)stage NS_SWIFT_NAME(removeModifiers(at:));
- (void)removeAllModifiers;
@property(nonatomic) SCNVector3 orientationDirection;
@property(nonatomic) CGFloat particleIntensity;
@property(nonatomic) CGFloat particleIntensityVariation;
@property(nonatomic) BOOL writesToDepthBuffer;
+ (instancetype)particleSystem;
@end

@interface SCNPhysicsBehavior : NSObject <NSSecureCoding>
@end

@interface SCNPhysicsBallSocketJoint : SCNPhysicsBehavior
+ (instancetype)jointWithBodyA:(SCNPhysicsBody *)bodyA anchorA:(SCNVector3)anchorA bodyB:(SCNPhysicsBody *)bodyB anchorB:(SCNVector3)anchorB NS_SWIFT_NAME(init(bodyA:anchorA:bodyB:anchorB:));
+ (instancetype)jointWithBody:(SCNPhysicsBody *)body anchor:(SCNVector3)anchor NS_SWIFT_NAME(init(body:anchor:));
@property(nonatomic, readonly) SCNPhysicsBody *bodyA;
@property(nonatomic) SCNVector3 anchorA;
@property(nonatomic, readonly, nullable) SCNPhysicsBody *bodyB;
@property(nonatomic) SCNVector3 anchorB;
@end

@interface SCNPhysicsBody : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)bodyWithType:(SCNPhysicsBodyType)type shape:(nullable SCNPhysicsShape *)shape NS_SWIFT_NAME(init(type:shape:));
+ (instancetype)staticBody NS_SWIFT_NAME(static());
+ (instancetype)dynamicBody NS_SWIFT_NAME(dynamic());
+ (instancetype)kinematicBody NS_SWIFT_NAME(kinematic());
@property(nonatomic, retain, nullable) SCNPhysicsShape *physicsShape;
@property(nonatomic) SCNPhysicsBodyType type;
@property(nonatomic) SCNVector3 velocityFactor;
@property(nonatomic) SCNVector3 angularVelocityFactor;
@property(nonatomic, getter=isAffectedByGravity) BOOL affectedByGravity;
@property(nonatomic) CGFloat mass;
@property(nonatomic) CGFloat charge;
@property(nonatomic) CGFloat friction;
@property(nonatomic) CGFloat rollingFriction;
@property(nonatomic) CGFloat restitution;
@property(nonatomic) CGFloat damping;
@property(nonatomic) CGFloat angularDamping;
@property(nonatomic) SCNVector3 momentOfInertia;
@property(nonatomic) BOOL usesDefaultMomentOfInertia;
@property(nonatomic) SCNVector3 centerOfMassOffset;
@property(nonatomic) NSUInteger categoryBitMask;
@property(nonatomic) NSUInteger contactTestBitMask;
@property(nonatomic) NSUInteger collisionBitMask;
@property(nonatomic) CGFloat continuousCollisionDetectionThreshold;
- (void)applyForce:(SCNVector3)direction impulse:(BOOL)impulse NS_SWIFT_NAME(applyForce(_:asImpulse:));
- (void)applyForce:(SCNVector3)direction atPosition:(SCNVector3)position impulse:(BOOL)impulse NS_SWIFT_NAME(applyForce(_:at:asImpulse:));
- (void)applyTorque:(SCNVector4)torque impulse:(BOOL)impulse NS_SWIFT_NAME(applyTorque(_:asImpulse:));
- (void)clearAllForces;
@property(nonatomic) SCNVector3 velocity;
@property(nonatomic) SCNVector4 angularVelocity;
@property(nonatomic, readonly) BOOL isResting;
@property(nonatomic) BOOL allowsResting;
- (void)setResting:(BOOL)resting NS_SWIFT_NAME(setResting(_:));
- (void)resetTransform;
@property(nonatomic) CGFloat angularRestingThreshold;
@property(nonatomic) CGFloat linearRestingThreshold;
@end

@interface SCNPhysicsConeTwistJoint : SCNPhysicsBehavior
+ (instancetype)jointWithBody:(SCNPhysicsBody *)body frame:(SCNMatrix4)frame NS_SWIFT_NAME(init(body:frame:));
+ (instancetype)jointWithBodyA:(SCNPhysicsBody *)bodyA frameA:(SCNMatrix4)frameA bodyB:(SCNPhysicsBody *)bodyB frameB:(SCNMatrix4)frameB NS_SWIFT_NAME(init(bodyA:frameA:bodyB:frameB:));
@property(nonatomic, readonly) SCNPhysicsBody *bodyA;
@property(nonatomic, readonly, nullable) SCNPhysicsBody *bodyB;
@property(nonatomic) SCNMatrix4 frameA;
@property(nonatomic) SCNMatrix4 frameB;
@property(nonatomic) CGFloat maximumAngularLimit1;
@property(nonatomic) CGFloat maximumAngularLimit2;
@property(nonatomic) CGFloat maximumTwistAngle;
@end

@interface SCNPhysicsContact : NSObject
@property(nonatomic, readonly) SCNNode *nodeA;
@property(nonatomic, readonly) SCNNode *nodeB;
@property(nonatomic, readonly) SCNVector3 contactPoint;
@property(nonatomic, readonly) SCNVector3 contactNormal;
@property(nonatomic, readonly) CGFloat collisionImpulse;
@property(nonatomic, readonly) CGFloat penetrationDistance;
@property(nonatomic, readonly) CGFloat sweepTestFraction;
@end

@interface SCNPhysicsField : NSObject <NSCopying, NSSecureCoding>
+ (SCNPhysicsField *)dragField NS_SWIFT_NAME(drag());
+ (SCNPhysicsField *)vortexField NS_SWIFT_NAME(vortex());
+ (SCNPhysicsField *)radialGravityField NS_SWIFT_NAME(radialGravity());
+ (SCNPhysicsField *)linearGravityField NS_SWIFT_NAME(linearGravity());
+ (SCNPhysicsField *)noiseFieldWithSmoothness:(CGFloat)smoothness animationSpeed:(CGFloat)speed NS_SWIFT_NAME(noiseField(smoothness:animationSpeed:));
+ (SCNPhysicsField *)turbulenceFieldWithSmoothness:(CGFloat)smoothness animationSpeed:(CGFloat)speed NS_SWIFT_NAME(turbulenceField(smoothness:animationSpeed:));
+ (SCNPhysicsField *)springField NS_SWIFT_NAME(spring());
+ (SCNPhysicsField *)electricField NS_SWIFT_NAME(electric());
+ (SCNPhysicsField *)magneticField NS_SWIFT_NAME(magnetic());
+ (SCNPhysicsField *)customFieldWithEvaluationBlock:(SCNFieldForceEvaluator)block NS_SWIFT_NAME(customField(evaluationBlock:));
@property(nonatomic) SCNVector3 halfExtent;
@property(nonatomic) SCNPhysicsFieldScope scope;
@property(nonatomic) BOOL usesEllipsoidalExtent;
@property(nonatomic) SCNVector3 offset;
@property(nonatomic) SCNVector3 direction;
@property(nonatomic) CGFloat strength;
@property(nonatomic) CGFloat falloffExponent;
@property(nonatomic) CGFloat minimumDistance;
@property(nonatomic, getter=isActive) BOOL active;
@property(nonatomic, getter=isExclusive) BOOL exclusive;
@property(nonatomic) NSUInteger categoryBitMask;
@end

@interface SCNPhysicsHingeJoint : SCNPhysicsBehavior
+ (instancetype)jointWithBodyA:(SCNPhysicsBody *)bodyA axisA:(SCNVector3)axisA anchorA:(SCNVector3)anchorA bodyB:(SCNPhysicsBody *)bodyB axisB:(SCNVector3)axisB anchorB:(SCNVector3)anchorB NS_SWIFT_NAME(init(bodyA:axisA:anchorA:bodyB:axisB:anchorB:));
+ (instancetype)jointWithBody:(SCNPhysicsBody *)body axis:(SCNVector3)axis anchor:(SCNVector3)anchor NS_SWIFT_NAME(init(body:axis:anchor:));
@property(nonatomic, readonly) SCNPhysicsBody *bodyA;
@property(nonatomic) SCNVector3 axisA;
@property(nonatomic) SCNVector3 anchorA;
@property(nonatomic, readonly, nullable) SCNPhysicsBody *bodyB;
@property(nonatomic) SCNVector3 axisB;
@property(nonatomic) SCNVector3 anchorB;
@end

@interface SCNPhysicsShape : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)shapeWithGeometry:(SCNGeometry *)geometry options:(nullable NSDictionary<SCNPhysicsShapeOption, id> *)options NS_SWIFT_NAME(init(geometry:options:));
+ (instancetype)shapeWithNode:(SCNNode *)node options:(nullable NSDictionary<SCNPhysicsShapeOption, id> *)options NS_SWIFT_NAME(init(node:options:));
+ (instancetype)shapeWithShapes:(NSArray<SCNPhysicsShape *> *)shapes transforms:(nullable NSArray<NSValue *> *)transforms NS_SWIFT_NAME(init(shapes:transforms:));
@property(nonatomic, readonly) id sourceObject;
@property(nonatomic, readonly, nullable) NSDictionary<SCNPhysicsShapeOption, id> *options;
@property(nonatomic, readonly, nullable) NSArray<NSValue *> *transforms;
@end

@interface SCNPhysicsSliderJoint : SCNPhysicsBehavior
+ (instancetype)jointWithBodyA:(SCNPhysicsBody *)bodyA axisA:(SCNVector3)axisA anchorA:(SCNVector3)anchorA bodyB:(SCNPhysicsBody *)bodyB axisB:(SCNVector3)axisB anchorB:(SCNVector3)anchorB NS_SWIFT_NAME(init(bodyA:axisA:anchorA:bodyB:axisB:anchorB:));
+ (instancetype)jointWithBody:(SCNPhysicsBody *)body axis:(SCNVector3)axis anchor:(SCNVector3)anchor NS_SWIFT_NAME(init(body:axis:anchor:));
@property(nonatomic, readonly) SCNPhysicsBody *bodyA;
@property(nonatomic) SCNVector3 axisA;
@property(nonatomic) SCNVector3 anchorA;
@property(nonatomic, readonly, nullable) SCNPhysicsBody *bodyB;
@property(nonatomic) SCNVector3 axisB;
@property(nonatomic) SCNVector3 anchorB;
@property(nonatomic) CGFloat minimumLinearLimit;
@property(nonatomic) CGFloat maximumLinearLimit;
@property(nonatomic) CGFloat minimumAngularLimit;
@property(nonatomic) CGFloat maximumAngularLimit;
@property(nonatomic) CGFloat motorTargetLinearVelocity;
@property(nonatomic) CGFloat motorMaximumForce;
@property(nonatomic) CGFloat motorTargetAngularVelocity;
@property(nonatomic) CGFloat motorMaximumTorque;
@end

@interface SCNPhysicsVehicle : SCNPhysicsBehavior
+ (instancetype)vehicleWithChassisBody:(SCNPhysicsBody *)chassisBody wheels:(NSArray<SCNPhysicsVehicleWheel *> *)wheels NS_SWIFT_NAME(init(chassisBody:wheels:));
@property(nonatomic, readonly) SCNPhysicsBody *chassisBody;
@property(nonatomic, readonly) NSArray<SCNPhysicsVehicleWheel *> *wheels;
- (void)applyEngineForce:(CGFloat)value forWheelAtIndex:(NSInteger)index NS_SWIFT_NAME(applyEngineForce(_:forWheelAt:));
- (void)applyBrakingForce:(CGFloat)value forWheelAtIndex:(NSInteger)index NS_SWIFT_NAME(applyBrakingForce(_:forWheelAt:));
- (void)setSteeringAngle:(CGFloat)value forWheelAtIndex:(NSInteger)index NS_SWIFT_NAME(setSteeringAngle(_:forWheelAt:));
@property(nonatomic, readonly) CGFloat speedInKilometersPerHour;
@end

@interface SCNPhysicsVehicleWheel : NSObject <NSCopying, NSSecureCoding>
+ (instancetype)wheelWithNode:(SCNNode *)node NS_SWIFT_NAME(init(node:));
@property SCNVector3 connectionPosition;
@property SCNVector3 axle;
@property SCNVector3 steeringAxis;
@property CGFloat radius;
@property CGFloat frictionSlip;
@property CGFloat suspensionStiffness;
@property CGFloat suspensionCompression;
@property CGFloat suspensionDamping;
@property CGFloat maximumSuspensionTravel;
@property CGFloat maximumSuspensionForce;
@property CGFloat suspensionRestLength;
@property(readonly) SCNNode *node;
@end

@interface SCNPhysicsWorld : NSObject <NSSecureCoding>
@property(nonatomic) SCNVector3 gravity;
@property(nonatomic) CGFloat speed;
@property(nonatomic) NSTimeInterval timeStep;
- (void)updateCollisionPairs;
- (void)addBehavior:(SCNPhysicsBehavior *)behavior NS_SWIFT_NAME(addBehavior(_:));
- (void)removeBehavior:(SCNPhysicsBehavior *)behavior NS_SWIFT_NAME(removeBehavior(_:));
@property(nonatomic, readonly) NSArray<SCNPhysicsBehavior *> *allBehaviors;
- (void)removeAllBehaviors;
@property(atomic, weak, nullable) id<SCNPhysicsContactDelegate> contactDelegate;
- (NSArray<SCNPhysicsContact *> *)contactTestBetweenBody:(SCNPhysicsBody *)bodyA andBody:(SCNPhysicsBody *)bodyB options:(nullable NSDictionary<SCNPhysicsTestOption, id> *)options NS_SWIFT_NAME(contactTestBetween(_:_:options:));
- (NSArray<SCNPhysicsContact *> *)contactTestWithBody:(SCNPhysicsBody *)body options:(nullable NSDictionary<SCNPhysicsTestOption, id> *)options NS_SWIFT_NAME(contactTest(with:options:));
- (NSArray<SCNHitTestResult *> *)rayTestWithSegmentFromPoint:(SCNVector3)origin toPoint:(SCNVector3)dest options:(nullable NSDictionary<SCNPhysicsTestOption, id> *)options NS_SWIFT_NAME(rayTestWithSegment(from:to:options:));
- (NSArray<SCNPhysicsContact *> *)convexSweepTestWithShape:(SCNPhysicsShape *)shape fromTransform:(SCNMatrix4)from toTransform:(SCNMatrix4)to options:(nullable NSDictionary<SCNPhysicsTestOption, id> *)options NS_SWIFT_NAME(convexSweepTest(with:from:to:options:));
@end

@interface SCNPlane : SCNGeometry
+ (instancetype)planeWithWidth:(CGFloat)width height:(CGFloat)height NS_SWIFT_NAME(init(width:height:));
@property(nonatomic) CGFloat width;
@property(nonatomic) CGFloat height;
@property(nonatomic) NSInteger widthSegmentCount;
@property(nonatomic) NSInteger heightSegmentCount;
@property(nonatomic) CGFloat cornerRadius;
@property(nonatomic) NSInteger cornerSegmentCount;
@end

@interface SCNProgram : NSObject <NSCopying, NSSecureCoding>
@property(nonatomic, copy, nullable) NSString *vertexShader;
@property(nonatomic, copy, nullable) NSString *fragmentShader;
@property(nonatomic, copy, nullable) NSString *geometryShader;
@property(nonatomic, copy, nullable) NSString *tessellationControlShader;
@property(nonatomic, copy, nullable) NSString *tessellationEvaluationShader;
- (void)setSemantic:(nullable NSString *)semantic forSymbol:(NSString *)symbol options:(nullable NSDictionary<NSString *, id> *)options NS_SWIFT_NAME(setSemantic(_:forSymbol:options:));
- (nullable NSString *)semanticForSymbol:(NSString *)symbol NS_SWIFT_NAME(semantic(forSymbol:));
@property(nonatomic, assign, nullable) id<SCNProgramDelegate> delegate;
@property(nonatomic, getter=isOpaque) BOOL opaque;
- (void)handleBindingOfBufferNamed:(NSString *)name frequency:(SCNBufferFrequency)frequency usingBlock:(SCNBufferBindingBlock)block NS_SWIFT_NAME(handleBinding(ofBufferNamed:frequency:handler:));
@property(nonatomic, copy, nullable) NSString *vertexFunctionName;
@property(nonatomic, copy, nullable) NSString *fragmentFunctionName;
@property(nonatomic, retain, nullable) id<MTLLibrary> library;
+ (instancetype)program;
@end

@interface SCNPyramid : SCNGeometry
+ (instancetype)pyramidWithWidth:(CGFloat)width height:(CGFloat)height length:(CGFloat)length NS_SWIFT_NAME(init(width:height:length:));
@property(nonatomic) CGFloat width;
@property(nonatomic) CGFloat height;
@property(nonatomic) CGFloat length;
@property(nonatomic) NSInteger widthSegmentCount;
@property(nonatomic) NSInteger heightSegmentCount;
@property(nonatomic) NSInteger lengthSegmentCount;
@end

@interface SCNReferenceNode : SCNNode
- (nullable instancetype)initWithURL:(NSURL *)referenceURL NS_SWIFT_NAME(init(url:));
@property(nonatomic, copy) NSURL *referenceURL;
@property(nonatomic) SCNReferenceLoadingPolicy loadingPolicy;
- (void)load;
@property(readonly, getter=isLoaded) BOOL loaded;
- (void)unload;
+ (nullable instancetype)referenceNodeWithURL:(NSURL *)referenceURL;
@end

@interface SCNRenderer : NSObject <SCNTechniqueSupport, SCNSceneRenderer>
+ (instancetype)rendererWithDevice:(nullable id<MTLDevice>)device options:(nullable NSDictionary *)options NS_SWIFT_NAME(init(device:options:));
+ (instancetype)rendererWithContext:(nullable EAGLContext *)context options:(nullable NSDictionary *)options NS_SWIFT_NAME(init(context:options:));
@property(nonatomic, retain, nullable) SCNScene *scene;
@property(nonatomic, readonly) CFTimeInterval nextFrameTime;
- (void)renderAtTime:(CFTimeInterval)time viewport:(CGRect)viewport commandBuffer:(id<MTLCommandBuffer>)commandBuffer passDescriptor:(MTLRenderPassDescriptor *)renderPassDescriptor NS_SWIFT_NAME(render(atTime:viewport:commandBuffer:passDescriptor:));
- (void)render;
- (void)renderAtTime:(CFTimeInterval)time NS_SWIFT_NAME(render(atTime:));
- (UIImage *)snapshotAtTime:(CFTimeInterval)time withSize:(CGSize)size antialiasingMode:(SCNAntialiasingMode)antialiasingMode NS_SWIFT_NAME(snapshot(atTime:with:antialiasingMode:));
- (void)renderWithViewport:(CGRect)viewport commandBuffer:(id<MTLCommandBuffer>)commandBuffer passDescriptor:(MTLRenderPassDescriptor *)renderPassDescriptor NS_SWIFT_NAME(render(withViewport:commandBuffer:passDescriptor:));
- (void)updateAtTime:(CFTimeInterval)time NS_SWIFT_NAME(update(atTime:));
- (void)updateProbes:(NSArray<SCNNode *> *)lightProbes atTime:(CFTimeInterval)time NS_SWIFT_NAME(updateProbes(_:atTime:));
@end

@interface SCNReplicatorConstraint : SCNConstraint
+ (instancetype)replicatorConstraintWithTarget:(nullable SCNNode *)target NS_SWIFT_NAME(init(target:));
@property(nonatomic) SCNQuaternion orientationOffset;
@property(nonatomic) SCNVector3 positionOffset;
@property(nonatomic) BOOL replicatesOrientation;
@property(nonatomic) BOOL replicatesPosition;
@property(nonatomic) BOOL replicatesScale;
@property(nonatomic) SCNVector3 scaleOffset;
@property(nonatomic, retain, nullable) SCNNode *target;
@end

@interface SCNScene : NSObject <NSSecureCoding>
+ (nullable instancetype)sceneNamed:(NSString *)name NS_SWIFT_NAME(init(named:));
+ (nullable instancetype)sceneNamed:(NSString *)name inDirectory:(nullable NSString *)directory options:(nullable NSDictionary<SCNSceneSourceLoadingOption, id> *)options NS_SWIFT_NAME(init(named:inDirectory:options:));
+ (nullable instancetype)sceneWithURL:(NSURL *)url options:(nullable NSDictionary<SCNSceneSourceLoadingOption, id> *)options error:(NSError *_Nullable *_Nullable)error NS_SWIFT_NAME(init(url:options:));
@property(nonatomic, getter=isPaused) BOOL paused;
@property(nonatomic, readonly) SCNNode *rootNode;
@property(nonatomic, readonly) SCNMaterialProperty *background;
@property(nonatomic, readonly) SCNMaterialProperty *lightingEnvironment;
- (nullable id)attributeForKey:(NSString *)key NS_SWIFT_NAME(attribute(forKey:));
- (void)setAttribute:(nullable id)attribute forKey:(NSString *)key NS_SWIFT_NAME(setAttribute(_:forKey:));
- (BOOL)writeToURL:(NSURL *)url options:(nullable NSDictionary<NSString *, id> *)options delegate:(nullable id<SCNSceneExportDelegate>)delegate progressHandler:(nullable SCNSceneExportProgressHandler)progressHandler NS_SWIFT_NAME(write(to:options:delegate:progressHandler:));
@property(nonatomic) CGFloat fogStartDistance;
@property(nonatomic) CGFloat fogEndDistance;
@property(nonatomic) CGFloat fogDensityExponent;
@property(nonatomic, retain) id fogColor;
@property(nonatomic, readonly) SCNPhysicsWorld *physicsWorld;
- (void)addParticleSystem:(SCNParticleSystem *)system withTransform:(SCNMatrix4)transform NS_SWIFT_NAME(addParticleSystem(_:transform:));
@property(readonly, nullable) NSArray<SCNParticleSystem *> *particleSystems;
- (void)removeParticleSystem:(SCNParticleSystem *)system NS_SWIFT_NAME(removeParticleSystem(_:));
- (void)removeAllParticleSystems;
@property(nonatomic) CGFloat screenSpaceReflectionMaximumDistance;
@property(nonatomic) NSInteger screenSpaceReflectionSampleCount;
@property(nonatomic) CGFloat screenSpaceReflectionStride;
@property(nonatomic) BOOL wantsScreenSpaceReflection;
+ (instancetype)scene;
@end

@interface SCNSceneSource : NSObject
- (nullable instancetype)initWithURL:(NSURL *)url options:(nullable NSDictionary<SCNSceneSourceLoadingOption, id> *)options NS_SWIFT_NAME(init(url:options:));
- (nullable instancetype)initWithData:(NSData *)data options:(nullable NSDictionary<SCNSceneSourceLoadingOption, id> *)options NS_SWIFT_NAME(init(data:options:));
- (nullable SCNScene *)sceneWithOptions:(nullable NSDictionary<SCNSceneSourceLoadingOption, id> *)options statusHandler:(nullable SCNSceneSourceStatusHandler)statusHandler NS_SWIFT_NAME(scene(options:statusHandler:));
- (nullable SCNScene *)sceneWithOptions:(nullable NSDictionary<SCNSceneSourceLoadingOption, id> *)options error:(NSError *_Nullable *_Nullable)error NS_SWIFT_NAME(scene(options:));
- (NSArray<NSString *> *)identifiersOfEntriesWithClass:(Class)entryClass NS_SWIFT_NAME(identifiersOfEntries(withClass:));
- (NSArray<id> *)entriesPassingTest:(BOOL (^)(id entry, NSString *identifier, BOOL *stop))predicate NS_SWIFT_NAME(entries(passingTest:));
@property(readonly, nullable) NSURL *url;
@property(readonly, nullable) NSData *data;
- (nullable id)propertyForKey:(NSString *)key NS_SWIFT_NAME(property(forKey:));
- (nullable id)entryWithIdentifier:(NSString *)uid withClass:(Class)entryClass NS_REFINED_FOR_SWIFT;
+ (nullable instancetype)sceneSourceWithData:(NSData *)data options:(nullable NSDictionary<SCNSceneSourceLoadingOption, id> *)options;
+ (nullable instancetype)sceneSourceWithURL:(NSURL *)url options:(nullable NSDictionary<SCNSceneSourceLoadingOption, id> *)options;
@end

@interface SCNShape : SCNGeometry
+ (instancetype)shapeWithPath:(nullable UIBezierPath *)path extrusionDepth:(CGFloat)extrusionDepth NS_SWIFT_NAME(init(path:extrusionDepth:));
@property(nonatomic) CGFloat extrusionDepth;
@property(nonatomic, copy, nullable) UIBezierPath *path;
@property(nonatomic) SCNChamferMode chamferMode;
@property(nonatomic, copy, nullable) UIBezierPath *chamferProfile;
@property(nonatomic) CGFloat chamferRadius;
@end

@interface SCNSkinner : NSObject <NSSecureCoding>
+ (instancetype)skinnerWithBaseGeometry:(nullable SCNGeometry *)baseGeometry bones:(NSArray<SCNNode *> *)bones boneInverseBindTransforms:(nullable NSArray<NSValue *> *)boneInverseBindTransforms boneWeights:(SCNGeometrySource *)boneWeights boneIndices:(SCNGeometrySource *)boneIndices NS_SWIFT_NAME(init(baseGeometry:bones:boneInverseBindTransforms:boneWeights:boneIndices:));
@property(nonatomic, retain, nullable) SCNGeometry *baseGeometry;
@property(nonatomic) SCNMatrix4 baseGeometryBindTransform;
@property(nonatomic, weak, nullable) SCNNode *skeleton;
@property(nonatomic, readonly) NSArray<SCNNode *> *bones;
@property(nonatomic, readonly, nullable) NSArray<NSValue *> *boneInverseBindTransforms;
@property(nonatomic, readonly) SCNGeometrySource *boneWeights;
@property(nonatomic, readonly) SCNGeometrySource *boneIndices;
@end

@interface SCNSliderConstraint : SCNConstraint
@property(nonatomic) NSUInteger collisionCategoryBitMask;
@property(nonatomic) SCNVector3 offset;
@property(nonatomic) CGFloat radius;
+ (instancetype)sliderConstraint;
@end

@interface SCNSphere : SCNGeometry
+ (instancetype)sphereWithRadius:(CGFloat)radius NS_SWIFT_NAME(init(radius:));
@property(nonatomic) CGFloat radius;
@property(nonatomic, getter=isGeodesic) BOOL geodesic;
@property(nonatomic) NSInteger segmentCount;
@end

@interface SCNTechnique : NSObject <SCNAnimatable, NSCopying, NSSecureCoding>
+ (nullable SCNTechnique *)techniqueWithDictionary:(NSDictionary<NSString *, id> *)dictionary NS_SWIFT_NAME(init(dictionary:));
+ (nullable SCNTechnique *)techniqueBySequencingTechniques:(NSArray<SCNTechnique *> *)techniques NS_SWIFT_NAME(init(bySequencingTechniques:));
@property(readonly) NSDictionary<NSString *, id> *dictionaryRepresentation;
- (void)handleBindingOfSymbol:(NSString *)symbol usingBlock:(SCNBindingBlock)block NS_SWIFT_NAME(handleBinding(ofSymbol:using:));
- (void)setObject:(nullable id)obj forKeyedSubscript:(id<NSCopying>)key NS_SWIFT_NAME(setObject(_:forKeyedSubscript:));
- (nullable id)objectForKeyedSubscript:(id)key NS_SWIFT_NAME(subscript(_:));
@property(nonatomic, strong, nullable) id<MTLLibrary> library;
@end

@interface SCNText : SCNGeometry
+ (instancetype)textWithString:(nullable id)string extrusionDepth:(CGFloat)extrusionDepth NS_SWIFT_NAME(init(string:extrusionDepth:));
@property(nonatomic, copy, nullable) id string;
@property(nonatomic, retain, null_resettable) UIFont *font;
@property(nonatomic) CGRect containerFrame;
@property(nonatomic, getter=isWrapped) BOOL wrapped;
@property(nonatomic, copy) NSString *alignmentMode;
@property(nonatomic, copy) NSString *truncationMode;
@property(nonatomic, readonly) CGSize textSize;
@property(nonatomic) CGFloat flatness;
@property(nonatomic) CGFloat extrusionDepth;
@property(nonatomic) CGFloat chamferRadius;
@property(nonatomic, copy, nullable) UIBezierPath *chamferProfile;
@property(nonatomic) NSInteger chamferSegmentCount;
@end

@interface SCNTimingFunction : NSObject <NSSecureCoding>
+ (SCNTimingFunction *)functionWithCAMediaTimingFunction:(CAMediaTimingFunction *)caTimingFunction NS_SWIFT_NAME(init(caMediaTimingFunction:));
+ (SCNTimingFunction *)functionWithTimingMode:(SCNActionTimingMode)timingMode NS_SWIFT_NAME(init(timingMode:));
@end

@interface SCNTorus : SCNGeometry
+ (instancetype)torusWithRingRadius:(CGFloat)ringRadius pipeRadius:(CGFloat)pipeRadius NS_SWIFT_NAME(init(ringRadius:pipeRadius:));
@property(nonatomic) CGFloat ringRadius;
@property(nonatomic) CGFloat pipeRadius;
@property(nonatomic) NSInteger ringSegmentCount;
@property(nonatomic) NSInteger pipeSegmentCount;
@end

@interface SCNTransaction : NSObject
+ (void)begin;
+ (void)commit;
+ (void)flush;
@property(nonatomic, class) CFTimeInterval animationDuration;
@property(nonatomic, class, copy, nullable) CAMediaTimingFunction *animationTimingFunction;
@property(nonatomic, class) BOOL disableActions;
@property(nonatomic, class, copy, nullable) void (^completionBlock)(void);
+ (void)lock;
+ (void)unlock;
+ (void)setValue:(nullable id)value forKey:(NSString *)key NS_SWIFT_NAME(setValue(_:forKey:));
+ (nullable id)valueForKey:(NSString *)key NS_SWIFT_NAME(value(forKey:));
@end

@interface SCNTransformConstraint : SCNConstraint
+ (instancetype)transformConstraintInWorldSpace:(BOOL)world withBlock:(SCNMatrix4 (^)(SCNNode *node, SCNMatrix4 transform))block NS_SWIFT_NAME(init(inWorldSpace:with:));
+ (instancetype)orientationConstraintInWorldSpace:(BOOL)world withBlock:(SCNQuaternion (^)(SCNNode *node, SCNQuaternion quaternion))block NS_SWIFT_NAME(orientationConstraint(inWorldSpace:with:));
+ (instancetype)positionConstraintInWorldSpace:(BOOL)world withBlock:(SCNVector3 (^)(SCNNode *node, SCNVector3 position))block NS_SWIFT_NAME(positionConstraint(inWorldSpace:with:));
@end

@interface SCNTube : SCNGeometry
+ (instancetype)tubeWithInnerRadius:(CGFloat)innerRadius outerRadius:(CGFloat)outerRadius height:(CGFloat)height NS_SWIFT_NAME(init(innerRadius:outerRadius:height:));
@property(nonatomic) CGFloat outerRadius;
@property(nonatomic) CGFloat innerRadius;
@property(nonatomic) CGFloat height;
@property(nonatomic) NSInteger radialSegmentCount;
@property(nonatomic) NSInteger heightSegmentCount;
@end

@interface SCNView : UIView <SCNTechniqueSupport, SCNSceneRenderer>
- (instancetype)initWithFrame:(CGRect)frame options:(nullable NSDictionary<NSString *, id> *)options NS_SWIFT_NAME(init(frame:options:));
@property(nonatomic, retain, nullable) SCNScene *scene;
@property(nonatomic, copy) UIColor *backgroundColor;
@property(nonatomic) NSInteger preferredFramesPerSecond;
@property(nonatomic) BOOL rendersContinuously;
@property(nonatomic) SCNAntialiasingMode antialiasingMode;
@property(nonatomic) BOOL allowsCameraControl;
@property(nonatomic, readonly) id<SCNCameraControlConfiguration> cameraControlConfiguration;
@property(nonatomic, readonly, nonnull) SCNCameraController *defaultCameraController;
- (void)pause:(nullable id)sender NS_SWIFT_NAME(pause(_:));
- (void)play:(nullable id)sender NS_SWIFT_NAME(play(_:));
- (void)stop:(nullable id)sender NS_SWIFT_NAME(stop(_:));
- (UIImage *)snapshot;
@property(nonatomic, retain, nullable) EAGLContext *eaglContext;
@property BOOL drawableResizesAsynchronously;
@end

#define SCNHitTestOptionBackFaceCulling SCNHitTestBackFaceCullingKey
#define SCNHitTestOptionBoundingBoxOnly SCNHitTestBoundingBoxOnlyKey
#define SCNHitTestOptionClipToZRange SCNHitTestClipToZRangeKey
#define SCNHitTestOptionFirstFoundOnly SCNHitTestFirstFoundOnlyKey
#define SCNHitTestOptionIgnoreChildNodes SCNHitTestIgnoreChildNodesKey
#define SCNHitTestOptionIgnoreHiddenNodes SCNHitTestIgnoreHiddenNodesKey
#define SCNHitTestOptionRootNode SCNHitTestRootNodeKey
#define SCNHitTestOptionSortResults SCNHitTestSortResultsKey
#define SCNPhysicsShapeOptionKeepAsCompound SCNPhysicsShapeKeepAsCompoundKey
#define SCNPhysicsShapeOptionScale SCNPhysicsShapeScaleKey
#define SCNPhysicsShapeOptionType SCNPhysicsShapeTypeKey
#define SCNPhysicsTestOptionBackfaceCulling SCNPhysicsTestBackfaceCullingKey
#define SCNPhysicsTestOptionCollisionBitMask SCNPhysicsTestCollisionBitMaskKey
#define SCNPhysicsTestOptionSearchMode SCNPhysicsTestSearchModeKey
#define SCNSceneAttributeEndTime SCNSceneEndTimeAttributeKey
#define SCNSceneAttributeFrameRate SCNSceneFrameRateAttributeKey
#define SCNSceneAttributeStartTime SCNSceneStartTimeAttributeKey
#define SCNSceneAttributeUpAxis SCNSceneUpAxisAttributeKey
#define SCNSceneSourceLoadingOptionAnimationImportPolicy SCNSceneSourceAnimationImportPolicyKey
#define SCNSceneSourceLoadingOptionAssetDirectoryURLs SCNSceneSourceAssetDirectoryURLsKey
#define SCNSceneSourceLoadingOptionCheckConsistency SCNSceneSourceCheckConsistencyKey
#define SCNSceneSourceLoadingOptionConvertToYUp SCNSceneSourceConvertToYUpKey
#define SCNSceneSourceLoadingOptionConvertUnitsToMeters SCNSceneSourceConvertUnitsToMetersKey
#define SCNSceneSourceLoadingOptionCreateNormalsIfAbsent SCNSceneSourceCreateNormalsIfAbsentKey
#define SCNSceneSourceLoadingOptionFlattenScene SCNSceneSourceFlattenSceneKey
#define SCNSceneSourceLoadingOptionOverrideAssetURLs SCNSceneSourceOverrideAssetURLsKey
#define SCNSceneSourceLoadingOptionStrictConformance SCNSceneSourceStrictConformanceKey
#define SCNSceneSourceLoadingOptionUseSafeMode SCNSceneSourceUseSafeModeKey
#define SCNViewOptionPreferLowPowerDevice SCNPreferLowPowerDeviceKey
#define SCNViewOptionPreferredDevice SCNPreferredDeviceKey
#define SCNViewOptionPreferredRenderingAPI SCNPreferredRenderingAPIKey

@interface NSValue (SceneKitAdditions)
+ (NSValue *)valueWithSCNVector3:(SCNVector3)v;
+ (NSValue *)valueWithSCNVector4:(SCNVector4)v;
+ (NSValue *)valueWithSCNMatrix4:(SCNMatrix4)v;
@property(nonatomic, readonly) SCNVector3 SCNVector3Value;
@property(nonatomic, readonly) SCNVector4 SCNVector4Value;
@property(nonatomic, readonly) SCNMatrix4 SCNMatrix4Value;
@end

@interface CAAnimation (SceneKitAdditions) <SCNAnimation>
+ (CAAnimation *)animationWithSCNAnimation:(SCNAnimation *)animation;
@property(nonatomic) BOOL usesSceneTimeBase;
@property(nonatomic) CGFloat fadeInDuration;
@property(nonatomic) CGFloat fadeOutDuration;
@property(nonatomic, copy, nullable) NSArray<SCNAnimationEvent *> *animationEvents;
@end
NS_ASSUME_NONNULL_END
#endif
