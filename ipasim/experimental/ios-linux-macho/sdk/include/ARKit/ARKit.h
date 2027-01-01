// What Apple's documentation says of ARKit on the iPhone (https://developer.apple.com/documentation/arkit), without what needs
// RealityKit, matte textures and tracked objects (.referenceobject files). This runner is a device without support: no session runs, and so nobody makes a frame, or the
// anchors and geometry that only a session finds; those classes are here for the code that names them. UNDOCUMENTED: all numbers and the order of the
// names in an enumeration.
#ifndef APX_ARKIT_H
#define APX_ARKIT_H
#import <AVFoundation/AVFoundation.h>
#import <CoreLocation/CoreLocation.h>
#import <CoreVideo/CoreVideo.h>
#import <ImageIO/CGImageProperties.h>
#import <Metal/Metal.h>
#import <QuickLook/QuickLook.h>
#import <SceneKit/SceneKit.h>
#import <SpriteKit/SpriteKit.h>
#import <UIKit/UIKit.h>
#import <Vision/Vision.h>
#import <simd/simd.h>
@class ARFrame, ARSession, ARCamera, ARReferenceImage, ARReferenceObject, ARWorldMap, ARRaycastQuery, ARCollaborationData, ARGeoTrackingStatus, ARCoachingOverlayView, ARSkeletonDefinition, ARPointCloud;
NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSString *const ARErrorDomain;
typedef NS_ERROR_ENUM(ARErrorDomain, ARErrorCode) {
  ARErrorCodeRequestFailed = 1, ARErrorCodeCameraUnauthorized, ARErrorCodeFileIOFailed, ARErrorCodeInsufficientFeatures, ARErrorCodeInvalidCollaborationData, ARErrorCodeInvalidConfiguration,
  ARErrorCodeInvalidReferenceImage, ARErrorCodeInvalidReferenceObject, ARErrorCodeInvalidWorldMap, ARErrorCodeMicrophoneUnauthorized, ARErrorCodeObjectMergeFailed, ARErrorCodeSensorFailed,
  ARErrorCodeSensorUnavailable, ARErrorCodeUnsupportedConfiguration, ARErrorCodeWorldTrackingFailed, ARErrorCodeGeoTrackingFailed, ARErrorCodeGeoTrackingNotAvailableAtLocation,
  ARErrorCodeLocationUnauthorized, ARErrorCodeHighResolutionFrameCaptureFailed, ARErrorCodeHighResolutionFrameCaptureInProgress
} NS_SWIFT_NAME(ARError);

// ---- Configurations ----
typedef NS_OPTIONS(NSUInteger, ARFrameSemantics) {
  ARFrameSemanticNone = 0, ARFrameSemanticBodyDetection = 1 << 0, ARFrameSemanticPersonSegmentation = 1 << 1, ARFrameSemanticPersonSegmentationWithDepth = 1 << 2,
  ARFrameSemanticSceneDepth = 1 << 3, ARFrameSemanticSmoothedSceneDepth = 1 << 4
} NS_SWIFT_NAME(ARConfiguration.FrameSemantics);
typedef NS_ENUM(NSInteger, ARWorldAlignment) { ARWorldAlignmentGravity = 0, ARWorldAlignmentGravityAndHeading, ARWorldAlignmentCamera } NS_SWIFT_NAME(ARConfiguration.WorldAlignment);
typedef NS_OPTIONS(NSUInteger, ARSceneReconstruction) {
  ARSceneReconstructionNone = 0, ARSceneReconstructionMesh = 1 << 0, ARSceneReconstructionMeshWithClassification = 1 << 1
} NS_SWIFT_NAME(ARConfiguration.SceneReconstruction);
typedef NS_OPTIONS(NSUInteger, ARPlaneDetection) { ARPlaneDetectionNone = 0, ARPlaneDetectionHorizontal = 1 << 0, ARPlaneDetectionVertical = 1 << 1 } NS_SWIFT_NAME(ARWorldTrackingConfiguration.PlaneDetection);
typedef NS_ENUM(NSInteger, AREnvironmentTexturing) { AREnvironmentTexturingNone = 0, AREnvironmentTexturingAutomatic, AREnvironmentTexturingManual } NS_SWIFT_NAME(ARWorldTrackingConfiguration.EnvironmentTexturing);

@interface ARVideoFormat : NSObject <NSCopying>
@property (readonly, nonatomic) CGSize imageResolution;
@property (readonly, nonatomic) NSInteger framesPerSecond;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ARConfiguration : NSObject <NSCopying>
@property (class, readonly) BOOL isSupported;
@property (class, readonly) NSArray<ARVideoFormat *> *supportedVideoFormats;
@property (class, readonly, nullable) ARVideoFormat *recommendedVideoFormatFor4KResolution;
@property (class, readonly, nullable) ARVideoFormat *recommendedVideoFormatForHighResolutionFrameCapturing;
@property (strong) ARVideoFormat *videoFormat;  // UNDOCUMENTED: nil, as there is none
@property ARWorldAlignment worldAlignment;
@property (getter=isLightEstimationEnabled) BOOL lightEstimationEnabled;
@property BOOL providesAudioData;
@property ARFrameSemantics frameSemantics;
@property BOOL videoHDRAllowed;
+ (BOOL)supportsFrameSemantics:(ARFrameSemantics)frameSemantics;
@end
@interface ARWorldTrackingConfiguration : ARConfiguration
@property (getter=isAutoFocusEnabled) BOOL autoFocusEnabled;
@property AREnvironmentTexturing environmentTexturing;
@property BOOL wantsHDREnvironmentTextures;
@property ARPlaneDetection planeDetection;
@property (nullable, strong) ARWorldMap *initialWorldMap;
@property (copy, null_resettable) NSSet<ARReferenceImage *> *detectionImages;
@property BOOL automaticImageScaleEstimationEnabled;
@property NSInteger maximumNumberOfTrackedImages;
@property (copy) NSSet<ARReferenceObject *> *detectionObjects;
@property (getter=isCollaborationEnabled) BOOL collaborationEnabled;
@property (class, readonly) BOOL supportsUserFaceTracking;
@property (getter=userFaceTrackingEnabled) BOOL userFaceTrackingEnabled;
@property (class, readonly) BOOL supportsAppClipCodeTracking;
@property BOOL appClipCodeTrackingEnabled;
@property ARSceneReconstruction sceneReconstruction;
+ (BOOL)supportsSceneReconstruction:(ARSceneReconstruction)sceneReconstruction;
- (instancetype)init;
@end
@interface AROrientationTrackingConfiguration : ARConfiguration
@property (getter=isAutoFocusEnabled) BOOL autoFocusEnabled;
- (instancetype)init;
@end
@interface ARPositionalTrackingConfiguration : ARConfiguration
@property ARPlaneDetection planeDetection;
@property (nullable, strong) ARWorldMap *initialWorldMap;
- (instancetype)init;
@end
@interface ARFaceTrackingConfiguration : ARConfiguration
@property (class, readonly) NSInteger supportedNumberOfTrackedFaces;
@property NSInteger maximumNumberOfTrackedFaces;
@property (class, readonly) BOOL supportsWorldTracking;
@property (getter=isWorldTrackingEnabled) BOOL worldTrackingEnabled;
- (instancetype)init;
@end
@interface ARImageTrackingConfiguration : ARConfiguration
@property (getter=isAutoFocusEnabled) BOOL autoFocusEnabled;
@property (copy) NSSet<ARReferenceImage *> *trackingImages;
@property NSInteger maximumNumberOfTrackedImages;
- (instancetype)init;
@end
@interface ARObjectScanningConfiguration : ARConfiguration
@property (getter=isAutoFocusEnabled) BOOL autoFocusEnabled;
@property ARPlaneDetection planeDetection;
- (instancetype)init;
@end
@interface ARBodyTrackingConfiguration : ARConfiguration
@property (getter=isAutoFocusEnabled) BOOL autoFocusEnabled;
@property (nullable, strong) ARWorldMap *initialWorldMap;
@property AREnvironmentTexturing environmentTexturing;
@property BOOL wantsHDREnvironmentTextures;
@property ARPlaneDetection planeDetection;
@property (copy) NSSet<ARReferenceImage *> *detectionImages;
@property BOOL automaticImageScaleEstimationEnabled;
@property BOOL automaticSkeletonScaleEstimationEnabled;
@property NSInteger maximumNumberOfTrackedImages;
@property (class, readonly) BOOL supportsAppClipCodeTracking;
@property BOOL appClipCodeTrackingEnabled;
- (instancetype)init;
@end
@interface ARGeoTrackingConfiguration : ARConfiguration
@property AREnvironmentTexturing environmentTexturing;
@property BOOL wantsHDREnvironmentTextures;
@property ARPlaneDetection planeDetection;
@property (copy, null_resettable) NSSet<ARReferenceImage *> *detectionImages;
@property BOOL automaticImageScaleEstimationEnabled;
@property NSInteger maximumNumberOfTrackedImages;
@property (copy) NSSet<ARReferenceObject *> *detectionObjects;
@property (class, readonly) BOOL supportsAppClipCodeTracking;
@property BOOL appClipCodeTrackingEnabled;
+ (void)checkAvailabilityWithCompletionHandler:(void (^)(BOOL isAvailable, NSError *_Nullable error))completionHandler;
+ (void)checkAvailabilityAtCoordinate:(CLLocationCoordinate2D)coordinate completionHandler:(void (^)(BOOL isAvailable, NSError *_Nullable error))completionHandler NS_SWIFT_NAME(checkAvailability(at:completionHandler:));
- (instancetype)init;
@end

// ---- What to look for ----
@interface ARReferenceImage : NSObject <NSCopying>
@property (nullable, copy, nonatomic) NSString *name;
@property (readonly, nonatomic) CGSize physicalSize;
@property (readonly, nullable, nonatomic) NSString *resourceGroupName;
+ (nullable NSSet<ARReferenceImage *> *)referenceImagesInGroupNamed:(NSString *)name bundle:(nullable NSBundle *)bundle NS_SWIFT_NAME(referenceImages(inGroupNamed:bundle:));
- (instancetype)initWithCGImage:(CGImageRef)image orientation:(CGImagePropertyOrientation)orientation physicalWidth:(CGFloat)physicalWidth NS_SWIFT_NAME(init(_:orientation:physicalWidth:));
- (instancetype)initWithPixelBuffer:(CVPixelBufferRef)pixelBuffer orientation:(CGImagePropertyOrientation)orientation physicalWidth:(CGFloat)physicalWidth NS_SWIFT_NAME(init(_:orientation:physicalWidth:));
- (void)validateWithCompletionHandler:(void (^)(NSError *_Nullable error))completionHandler;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
FOUNDATION_EXPORT NSString *const ARReferenceObjectArchiveExtension;
@interface ARReferenceObject : NSObject <NSSecureCoding>
@property (nullable, copy, nonatomic) NSString *name;
@property (readonly, nullable, strong, nonatomic) NSString *resourceGroupName;
@property (readonly, nonatomic) simd_float3 center, extent, scale;
@property (readonly, strong, nonatomic) ARPointCloud *rawFeaturePoints;
@property (readonly, nullable, strong, nonatomic) NSURL *usdzFile;
+ (nullable NSSet<ARReferenceObject *> *)referenceObjectsInGroupNamed:(NSString *)name bundle:(nullable NSBundle *)bundle NS_SWIFT_NAME(referenceObjects(inGroupNamed:bundle:));
- (nullable instancetype)initWithArchiveURL:(NSURL *)url error:(NSError **)error;
- (ARReferenceObject *)referenceObjectByApplyingTransform:(simd_float4x4)transform NS_SWIFT_NAME(applyingTransform(_:));
- (nullable ARReferenceObject *)referenceObjectByMergingObject:(ARReferenceObject *)object error:(NSError **)error NS_SWIFT_NAME(merging(_:));
- (BOOL)exportObjectToURL:(NSURL *)url previewImage:(nullable UIImage *)previewImage error:(NSError **)error NS_SWIFT_NAME(export(to:previewImage:));
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end

// ---- Anchors ----
@class ARAnchor;
@protocol ARAnchorCopying <NSCopying>
- (instancetype)initWithAnchor:(ARAnchor *)anchor;
@end
@protocol ARTrackable <NSObject>
@property (readonly) BOOL isTracked;
@end
@interface ARAnchor : NSObject <ARAnchorCopying, NSSecureCoding>
@property (readonly, nonatomic) NSUUID *identifier;
@property (readonly, nullable, nonatomic) NSString *name;
@property (readonly, nullable, nonatomic) NSUUID *sessionIdentifier;
@property (readonly, nonatomic) simd_float4x4 transform;
- (instancetype)initWithTransform:(simd_float4x4)transform;
- (instancetype)initWithName:(NSString *)name transform:(simd_float4x4)transform;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface AREnvironmentProbeAnchor : ARAnchor
@property (readonly, nullable) id<MTLTexture> environmentTexture;
@property (readonly) simd_float3 extent;
- (instancetype)initWithTransform:(simd_float4x4)transform extent:(simd_float3)extent;
- (instancetype)initWithName:(NSString *)name transform:(simd_float4x4)transform extent:(simd_float3)extent;
@end
typedef NS_ENUM(NSInteger, ARAltitudeSource) { ARAltitudeSourceUnknown = 0, ARAltitudeSourceCoarse, ARAltitudeSourcePrecise, ARAltitudeSourceUserDefined } NS_SWIFT_NAME(ARGeoAnchor.AltitudeSource);
@interface ARGeoAnchor : ARAnchor <ARTrackable>
@property (readonly, nonatomic) CLLocationCoordinate2D coordinate;
@property (readonly, nonatomic, nullable) NSNumber *altitude NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic) ARAltitudeSource altitudeSource;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate;
- (instancetype)initWithCoordinate:(CLLocationCoordinate2D)coordinate altitude:(CLLocationDistance)altitude;
- (instancetype)initWithName:(NSString *)name coordinate:(CLLocationCoordinate2D)coordinate;
- (instancetype)initWithName:(NSString *)name coordinate:(CLLocationCoordinate2D)coordinate altitude:(CLLocationDistance)altitude;
@end

// ---- Anchors that only a session finds ----
@interface ARImageAnchor : ARAnchor <ARTrackable>
@property (strong, readonly, nonatomic) ARReferenceImage *referenceImage;
@property (readonly) CGFloat estimatedScaleFactor;
@end
@interface ARObjectAnchor : ARAnchor
@property (strong, readonly, nonatomic) ARReferenceObject *referenceObject;
@end
@interface ARParticipantAnchor : ARAnchor
@end
typedef NS_ENUM(NSInteger, ARAppClipCodeURLDecodingState) {
  ARAppClipCodeURLDecodingStateDecoding = 0, ARAppClipCodeURLDecodingStateDecoded, ARAppClipCodeURLDecodingStateFailed
} NS_SWIFT_NAME(ARAppClipCodeAnchor.URLDecodingState);
@interface ARAppClipCodeAnchor : ARAnchor <ARTrackable>
@property (readonly, copy, nullable) NSURL *url;
@property (readonly) ARAppClipCodeURLDecodingState urlDecodingState;
@property (readonly) float radius;
@end
typedef NS_ENUM(NSInteger, ARPlaneAnchorAlignment) { ARPlaneAnchorAlignmentHorizontal = 0, ARPlaneAnchorAlignmentVertical } NS_SWIFT_NAME(ARPlaneAnchor.Alignment);
typedef NS_ENUM(NSInteger, ARPlaneClassificationStatus) {
  ARPlaneClassificationStatusNotAvailable = 0, ARPlaneClassificationStatusUndetermined, ARPlaneClassificationStatusUnknown, ARPlaneClassificationStatusKnown
} NS_REFINED_FOR_SWIFT;
typedef NS_ENUM(NSInteger, ARPlaneClassification) {
  ARPlaneClassificationNone = 0, ARPlaneClassificationWall, ARPlaneClassificationFloor, ARPlaneClassificationCeiling, ARPlaneClassificationTable, ARPlaneClassificationSeat, ARPlaneClassificationWindow,
  ARPlaneClassificationDoor
} NS_REFINED_FOR_SWIFT;
@interface ARPlaneExtent : NSObject
@property (readonly) float rotationOnYAxis, width, height;
@end
@interface ARPlaneGeometry : NSObject <NSSecureCoding>
@property (readonly, nonatomic) NSUInteger vertexCount, textureCoordinateCount, triangleCount, boundaryVertexCount;
@property (readonly, nonatomic) const simd_float3 *vertices NS_REFINED_FOR_SWIFT, *boundaryVertices NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic) const simd_float2 *textureCoordinates NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic) const int16_t *triangleIndices NS_REFINED_FOR_SWIFT;
@end
@interface ARPlaneAnchor : ARAnchor
@property (class, readonly, getter=isClassificationSupported) BOOL classificationSupported;
@property (readonly) ARPlaneAnchorAlignment alignment;
@property (readonly) simd_float3 center, extent;
@property (strong, readonly) ARPlaneExtent *planeExtent;
@property (strong, readonly) ARPlaneGeometry *geometry;
@property (readonly) ARPlaneClassification classification NS_REFINED_FOR_SWIFT;
@property (readonly) ARPlaneClassificationStatus classificationStatus NS_REFINED_FOR_SWIFT;
@end
typedef NS_ENUM(NSInteger, ARGeometryPrimitiveType) { ARGeometryPrimitiveTypeLine = 0, ARGeometryPrimitiveTypeTriangle };
typedef NS_ENUM(NSInteger, ARMeshClassification) {
  ARMeshClassificationNone = 0, ARMeshClassificationWall, ARMeshClassificationFloor, ARMeshClassificationCeiling, ARMeshClassificationTable, ARMeshClassificationSeat, ARMeshClassificationWindow, ARMeshClassificationDoor
};
@interface ARGeometrySource : NSObject
@property (readonly) id<MTLBuffer> buffer;
@property (readonly) NSInteger count, componentsPerVector, offset, stride;
@property (readonly) MTLVertexFormat format;
@end
@interface ARGeometryElement : NSObject
@property (readonly) id<MTLBuffer> buffer;
@property (readonly) NSInteger count, bytesPerIndex, indexCountPerPrimitive;
@property (readonly) ARGeometryPrimitiveType primitiveType;
@end
@interface ARMeshGeometry : NSObject
@property (strong, readonly) ARGeometrySource *vertices, *normals;
@property (strong, readonly) ARGeometryElement *faces;
@property (strong, readonly, nullable) ARGeometrySource *classification;
@end
@interface ARMeshAnchor : ARAnchor
@property (strong, readonly) ARMeshGeometry *geometry;
@end
typedef NSString *ARBlendShapeLocation NS_TYPED_ENUM NS_SWIFT_NAME(ARFaceAnchor.BlendShapeLocation);
FOUNDATION_EXPORT ARBlendShapeLocation const
    ARBlendShapeLocationEyeBlinkLeft, ARBlendShapeLocationEyeLookDownLeft, ARBlendShapeLocationEyeLookInLeft, ARBlendShapeLocationEyeLookOutLeft,
    ARBlendShapeLocationEyeLookUpLeft, ARBlendShapeLocationEyeSquintLeft, ARBlendShapeLocationEyeWideLeft, ARBlendShapeLocationEyeBlinkRight,
    ARBlendShapeLocationEyeLookDownRight, ARBlendShapeLocationEyeLookInRight, ARBlendShapeLocationEyeLookOutRight, ARBlendShapeLocationEyeLookUpRight,
    ARBlendShapeLocationEyeSquintRight, ARBlendShapeLocationEyeWideRight, ARBlendShapeLocationJawForward, ARBlendShapeLocationJawLeft,
    ARBlendShapeLocationJawRight, ARBlendShapeLocationJawOpen, ARBlendShapeLocationMouthClose, ARBlendShapeLocationMouthFunnel,
    ARBlendShapeLocationMouthPucker, ARBlendShapeLocationMouthLeft, ARBlendShapeLocationMouthRight, ARBlendShapeLocationMouthSmileLeft,
    ARBlendShapeLocationMouthSmileRight, ARBlendShapeLocationMouthFrownLeft, ARBlendShapeLocationMouthFrownRight, ARBlendShapeLocationMouthDimpleLeft,
    ARBlendShapeLocationMouthDimpleRight, ARBlendShapeLocationMouthStretchLeft, ARBlendShapeLocationMouthStretchRight, ARBlendShapeLocationMouthRollLower,
    ARBlendShapeLocationMouthRollUpper, ARBlendShapeLocationMouthShrugLower, ARBlendShapeLocationMouthShrugUpper, ARBlendShapeLocationMouthPressLeft,
    ARBlendShapeLocationMouthPressRight, ARBlendShapeLocationMouthLowerDownLeft, ARBlendShapeLocationMouthLowerDownRight, ARBlendShapeLocationMouthUpperUpLeft,
    ARBlendShapeLocationMouthUpperUpRight, ARBlendShapeLocationBrowDownLeft, ARBlendShapeLocationBrowDownRight, ARBlendShapeLocationBrowInnerUp,
    ARBlendShapeLocationBrowOuterUpLeft, ARBlendShapeLocationBrowOuterUpRight, ARBlendShapeLocationCheekPuff, ARBlendShapeLocationCheekSquintLeft,
    ARBlendShapeLocationCheekSquintRight, ARBlendShapeLocationNoseSneerLeft, ARBlendShapeLocationNoseSneerRight, ARBlendShapeLocationTongueOut;
@interface ARFaceGeometry : NSObject
@property (readonly, nonatomic) NSUInteger vertexCount, textureCoordinateCount, triangleCount;
@property (readonly, nonatomic) const simd_float3 *vertices NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic) const simd_float2 *textureCoordinates NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic) const int16_t *triangleIndices NS_REFINED_FOR_SWIFT;
- (nullable instancetype)initWithBlendShapes:(NSDictionary<ARBlendShapeLocation, NSNumber *> *)blendShapes;  // "nil if ARKit face tracking is not supported"
@end
@interface ARFaceAnchor : ARAnchor <ARTrackable>
@property (strong, readonly) ARFaceGeometry *geometry;
@property (readonly) simd_float4x4 leftEyeTransform, rightEyeTransform;
@property (readonly) simd_float3 lookAtPoint;
@property (strong, readonly) NSDictionary<ARBlendShapeLocation, NSNumber *> *blendShapes;
@end
typedef NSString *ARSkeletonJointName NS_TYPED_ENUM NS_SWIFT_NAME(ARSkeleton.JointName);
FOUNDATION_EXPORT ARSkeletonJointName const
    ARSkeletonJointNameRoot, ARSkeletonJointNameHead, ARSkeletonJointNameLeftFoot, ARSkeletonJointNameLeftHand,
    ARSkeletonJointNameLeftShoulder, ARSkeletonJointNameRightFoot, ARSkeletonJointNameRightHand, ARSkeletonJointNameRightShoulder;
FOUNDATION_EXPORT ARSkeletonJointName _Nullable ARSkeletonJointNameForRecognizedPointKey(VNRecognizedPointKey recognizedPointKey) NS_SWIFT_NAME(ARSkeletonJointName.init(_:));
@class ARSkeleton3D;
@interface ARSkeletonDefinition : NSObject
@property (class, nonatomic, readonly) ARSkeletonDefinition *defaultBody3DSkeletonDefinition NS_SWIFT_NAME(defaultBody3D);
@property (class, nonatomic, readonly) ARSkeletonDefinition *defaultBody2DSkeletonDefinition NS_SWIFT_NAME(defaultBody2D);
@property (nonatomic, readonly) NSUInteger jointCount;
@property (nonatomic, readonly) NSArray<NSString *> *jointNames;
@property (nonatomic, readonly) NSArray<NSNumber *> *parentIndices NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly, nullable) ARSkeleton3D *neutralBodySkeleton3D;
- (NSUInteger)indexForJointName:(ARSkeletonJointName)jointName NS_REFINED_FOR_SWIFT;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ARSkeleton : NSObject
@property (nonatomic, readonly) ARSkeletonDefinition *definition;
@property (nonatomic, readonly) NSUInteger jointCount;
- (BOOL)isJointTracked:(NSInteger)jointIndex;
@end
@interface ARSkeleton2D : ARSkeleton
@property (nonatomic, readonly) const simd_float2 *jointLandmarks NS_REFINED_FOR_SWIFT;
- (simd_float2)landmarkForJointNamed:(ARSkeletonJointName)jointName NS_REFINED_FOR_SWIFT;
@end
@interface ARSkeleton3D : ARSkeleton
@property (nonatomic, readonly) const simd_float4x4 *jointModelTransforms NS_REFINED_FOR_SWIFT;
@property (nonatomic, readonly) const simd_float4x4 *jointLocalTransforms NS_REFINED_FOR_SWIFT;
- (simd_float4x4)modelTransformForJointName:(ARSkeletonJointName)jointName NS_REFINED_FOR_SWIFT;
- (simd_float4x4)localTransformForJointName:(ARSkeletonJointName)jointName NS_REFINED_FOR_SWIFT;
@end
@interface ARBody2D : NSObject
@property (strong, readonly) ARSkeleton2D *skeleton;
@end
@interface ARBodyAnchor : ARAnchor <ARTrackable>
@property (strong, readonly) ARSkeleton3D *skeleton;
@property (readonly) CGFloat estimatedScaleFactor;
@end

// ---- Rays ----
typedef NS_ENUM(NSInteger, ARRaycastTarget) { ARRaycastTargetExistingPlaneGeometry = 0, ARRaycastTargetExistingPlaneInfinite, ARRaycastTargetEstimatedPlane } NS_SWIFT_NAME(ARRaycastQuery.Target);
typedef NS_ENUM(NSInteger, ARRaycastTargetAlignment) { ARRaycastTargetAlignmentHorizontal = 0, ARRaycastTargetAlignmentVertical, ARRaycastTargetAlignmentAny } NS_SWIFT_NAME(ARRaycastQuery.TargetAlignment);
@interface ARRaycastQuery : NSObject
@property (readonly, nonatomic) simd_float3 origin, direction;
@property (readonly, nonatomic) ARRaycastTarget target;
@property (readonly, nonatomic) ARRaycastTargetAlignment targetAlignment;
- (instancetype)initWithOrigin:(simd_float3)origin direction:(simd_float3)direction allowingTarget:(ARRaycastTarget)target alignment:(ARRaycastTargetAlignment)alignment;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ARRaycastResult : NSObject
@property (readonly, nonatomic) simd_float4x4 worldTransform;
@property (readonly, nonatomic) ARRaycastTarget target;
@property (readonly, nonatomic) ARRaycastTargetAlignment targetAlignment;
@property (strong, readonly, nullable, nonatomic) ARAnchor *anchor;
@end
@interface ARTrackedRaycast : NSObject
- (void)stopTracking;
@end
typedef NS_OPTIONS(NSUInteger, ARHitTestResultType) {
  ARHitTestResultTypeFeaturePoint = 1 << 0, ARHitTestResultTypeEstimatedHorizontalPlane = 1 << 1, ARHitTestResultTypeEstimatedVerticalPlane = 1 << 2, ARHitTestResultTypeExistingPlane = 1 << 3,
  ARHitTestResultTypeExistingPlaneUsingExtent = 1 << 4, ARHitTestResultTypeExistingPlaneUsingGeometry = 1 << 5
} NS_SWIFT_NAME(ARHitTestResult.ResultType);
@interface ARHitTestResult : NSObject
@property (readonly) ARHitTestResultType type;
@property (readonly) CGFloat distance;
@property (readonly) simd_float4x4 localTransform, worldTransform;
@property (strong, readonly, nullable) ARAnchor *anchor;
@end

// ---- Frames ----
typedef NS_ENUM(NSInteger, ARTrackingState) { ARTrackingStateNotAvailable = 0, ARTrackingStateLimited, ARTrackingStateNormal } NS_REFINED_FOR_SWIFT;
typedef NS_ENUM(NSInteger, ARTrackingStateReason) {
  ARTrackingStateReasonNone = 0, ARTrackingStateReasonInitializing, ARTrackingStateReasonRelocalizing, ARTrackingStateReasonExcessiveMotion, ARTrackingStateReasonInsufficientFeatures
} NS_REFINED_FOR_SWIFT;
@interface ARCamera : NSObject <NSCopying>
@property (readonly, nonatomic) simd_float4x4 transform;
@property (readonly, nonatomic) simd_float3 eulerAngles;
@property (readonly, nonatomic) ARTrackingState trackingState NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic) ARTrackingStateReason trackingStateReason NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic) simd_float3x3 intrinsics;
@property (readonly, nonatomic) CGSize imageResolution;
@property (readonly, nonatomic) simd_float4x4 projectionMatrix;
- (simd_float4x4)projectionMatrixForOrientation:(UIInterfaceOrientation)orientation viewportSize:(CGSize)viewportSize zNear:(CGFloat)zNear zFar:(CGFloat)zFar;
- (CGPoint)projectPoint:(simd_float3)point orientation:(UIInterfaceOrientation)orientation viewportSize:(CGSize)viewportSize;
- (simd_float3)unprojectPoint:(CGPoint)point ontoPlaneWithTransform:(simd_float4x4)planeTransform orientation:(UIInterfaceOrientation)orientation viewportSize:(CGSize)viewportSize NS_REFINED_FOR_SWIFT;
- (simd_float4x4)viewMatrixForOrientation:(UIInterfaceOrientation)orientation;
+ (instancetype)new NS_UNAVAILABLE;
- (instancetype)init NS_UNAVAILABLE;
@end
@interface ARLightEstimate : NSObject
@property (readonly, nonatomic) CGFloat ambientIntensity, ambientColorTemperature;
@end
@interface ARDirectionalLightEstimate : ARLightEstimate
@property (strong, readonly) NSData *sphericalHarmonicsCoefficients;
@property (readonly) simd_float3 primaryLightDirection;
@property (readonly) CGFloat primaryLightIntensity;
@end
typedef NS_ENUM(NSInteger, ARConfidenceLevel) { ARConfidenceLevelLow = 0, ARConfidenceLevelMedium, ARConfidenceLevelHigh };
@interface ARDepthData : NSObject
@property (readonly) CVPixelBufferRef depthMap;
@property (readonly, nullable) CVPixelBufferRef confidenceMap;
@end
@interface ARPointCloud : NSObject <NSSecureCoding>
@property (readonly, nonatomic) NSUInteger count;
@property (readonly, nonatomic) const simd_float3 *points NS_REFINED_FOR_SWIFT;
@property (readonly, nonatomic) const uint64_t *identifiers NS_REFINED_FOR_SWIFT;
@end
typedef NS_ENUM(NSInteger, ARWorldMappingStatus) {
  ARWorldMappingStatusNotAvailable = 0, ARWorldMappingStatusLimited, ARWorldMappingStatusExtending, ARWorldMappingStatusMapped
} NS_SWIFT_NAME(ARFrame.WorldMappingStatus);
@interface ARFrame : NSObject
@property (readonly) NSTimeInterval timestamp;
@property (readonly) CVPixelBufferRef capturedImage;
@property (copy, readonly) ARCamera *camera;
@property (copy, readonly) NSArray<__kindof ARAnchor *> *anchors;
@property (strong, readonly, nullable) ARLightEstimate *lightEstimate;
@property (strong, readonly, nullable) ARPointCloud *rawFeaturePoints;
@property (readonly) ARWorldMappingStatus worldMappingStatus;
@property (strong, readonly, nullable) ARBody2D *detectedBody;
@property (strong, readonly, nullable) ARDepthData *sceneDepth, *smoothedSceneDepth;
@end
@interface ARWorldMap : NSObject <NSCopying, NSSecureCoding>
@property (readonly, nonatomic) simd_float3 center, extent;
@property (copy, nonatomic) NSArray<__kindof ARAnchor *> *anchors;
@property (strong, readonly, nonatomic) ARPointCloud *rawFeaturePoints;
@end
typedef NS_ENUM(NSInteger, ARGeoTrackingState) {
  ARGeoTrackingStateNotAvailable = 0, ARGeoTrackingStateInitializing, ARGeoTrackingStateLocalizing, ARGeoTrackingStateLocalized
} NS_SWIFT_NAME(ARGeoTrackingStatus.State);
typedef NS_ENUM(NSInteger, ARGeoTrackingAccuracy) {
  ARGeoTrackingAccuracyUndetermined = 0, ARGeoTrackingAccuracyLow, ARGeoTrackingAccuracyMedium, ARGeoTrackingAccuracyHigh
} NS_SWIFT_NAME(ARGeoTrackingStatus.Accuracy);
typedef NS_ENUM(NSInteger, ARGeoTrackingStateReason) {
  ARGeoTrackingStateReasonNone = 0, ARGeoTrackingStateReasonNotAvailableAtLocation, ARGeoTrackingStateReasonNeedLocationPermissions, ARGeoTrackingStateReasonDevicePointedTooLow,
  ARGeoTrackingStateReasonWorldTrackingUnstable, ARGeoTrackingStateReasonWaitingForLocation, ARGeoTrackingStateReasonWaitingForAvailabilityCheck, ARGeoTrackingStateReasonGeoDataNotLoaded,
  ARGeoTrackingStateReasonVisualLocalizationFailed
} NS_SWIFT_NAME(ARGeoTrackingStatus.StateReason);
@interface ARGeoTrackingStatus : NSObject
@property (readonly) ARGeoTrackingState state;
@property (readonly) ARGeoTrackingAccuracy accuracy;
@property (readonly) ARGeoTrackingStateReason stateReason;
@end
@interface ARCollaborationData : NSObject
@end

// ---- Sessions ----
@protocol ARSessionObserver <NSObject>
@optional
- (void)session:(ARSession *)session didFailWithError:(NSError *)error;
- (void)session:(ARSession *)session cameraDidChangeTrackingState:(ARCamera *)camera;
- (void)sessionWasInterrupted:(ARSession *)session;
- (void)sessionInterruptionEnded:(ARSession *)session;
- (BOOL)sessionShouldAttemptRelocalization:(ARSession *)session;
- (void)session:(ARSession *)session didOutputAudioSampleBuffer:(CMSampleBufferRef)audioSampleBuffer;
- (void)session:(ARSession *)session didOutputCollaborationData:(ARCollaborationData *)data;
- (void)session:(ARSession *)session didChangeGeoTrackingStatus:(ARGeoTrackingStatus *)geoTrackingStatus;
@end
@protocol ARSessionDelegate <ARSessionObserver>
@optional
- (void)session:(ARSession *)session didUpdateFrame:(ARFrame *)frame;
- (void)session:(ARSession *)session didAddAnchors:(NSArray<__kindof ARAnchor *> *)anchors;
- (void)session:(ARSession *)session didUpdateAnchors:(NSArray<__kindof ARAnchor *> *)anchors;
- (void)session:(ARSession *)session didRemoveAnchors:(NSArray<__kindof ARAnchor *> *)anchors;
@end
@protocol ARSessionProviding <NSObject>
@property (readonly) ARSession *session;
@end
typedef NS_OPTIONS(NSUInteger, ARSessionRunOptions) {
  ARSessionRunOptionResetTracking = 1 << 0, ARSessionRunOptionRemoveExistingAnchors = 1 << 1, ARSessionRunOptionStopTrackedRaycasts = 1 << 2, ARSessionRunOptionResetSceneReconstruction = 1 << 3
} NS_SWIFT_NAME(ARSession.RunOptions);
@interface ARSession : NSObject
@property (readonly) NSUUID *identifier;
@property (weak, nullable) id<ARSessionDelegate> delegate;
@property (strong, nullable) dispatch_queue_t delegateQueue;
@property (copy, readonly, nullable) ARFrame *currentFrame;
@property (copy, readonly, nullable) ARConfiguration *configuration;
- (void)runWithConfiguration:(ARConfiguration *)configuration NS_SWIFT_UNAVAILABLE("Use run(_:options:)");
- (void)runWithConfiguration:(ARConfiguration *)configuration options:(ARSessionRunOptions)options NS_SWIFT_NAME(run(_:options:));
- (void)pause;
- (void)addAnchor:(ARAnchor *)anchor NS_SWIFT_NAME(add(anchor:));
- (void)removeAnchor:(ARAnchor *)anchor NS_SWIFT_NAME(remove(anchor:));
- (void)setWorldOrigin:(simd_float4x4)relativeTransform NS_SWIFT_NAME(setWorldOrigin(relativeTransform:));
- (void)getCurrentWorldMapWithCompletionHandler:(void (^)(ARWorldMap *_Nullable worldMap, NSError *_Nullable error))completionHandler;
- (void)createReferenceObjectWithTransform:(simd_float4x4)transform center:(simd_float3)center extent:(simd_float3)extent
                         completionHandler:(void (^)(ARReferenceObject *_Nullable referenceObject, NSError *_Nullable error))completionHandler;
- (NSArray<ARRaycastResult *> *)raycast:(ARRaycastQuery *)query;
- (nullable ARTrackedRaycast *)trackedRaycast:(ARRaycastQuery *)query updateHandler:(void (^)(NSArray<ARRaycastResult *> *results))updateHandler;
- (void)updateWithCollaborationData:(ARCollaborationData *)collaborationData;
- (void)getGeoLocationForPoint:(simd_float3)position completionHandler:(void (^)(CLLocationCoordinate2D coordinate, CLLocationDistance altitude, NSError *_Nullable error))completionHandler;
- (void)captureHighResolutionFrameWithCompletion:(void (^)(ARFrame *_Nullable frame, NSError *_Nullable error))completion;
@end

// ---- Views ----
typedef NS_ENUM(NSInteger, ARCoachingGoal) {
  ARCoachingGoalTracking = 0, ARCoachingGoalHorizontalPlane, ARCoachingGoalVerticalPlane, ARCoachingGoalAnyPlane, ARCoachingGoalGeoTracking
} NS_SWIFT_NAME(ARCoachingOverlayView.Goal);
@protocol ARCoachingOverlayViewDelegate <NSObject>
@optional
- (void)coachingOverlayViewWillActivate:(ARCoachingOverlayView *)coachingOverlayView;
- (void)coachingOverlayViewDidDeactivate:(ARCoachingOverlayView *)coachingOverlayView;
- (void)coachingOverlayViewDidRequestSessionReset:(ARCoachingOverlayView *)coachingOverlayView;
@end
@interface ARCoachingOverlayView : UIView
@property (weak, nonatomic, nullable) IBOutlet id<ARCoachingOverlayViewDelegate> delegate;
@property (weak, nonatomic, nullable) IBOutlet NSObject<ARSessionProviding> *sessionProvider;
@property (strong, nonatomic, nullable) ARSession *session;
@property (nonatomic) ARCoachingGoal goal;
@property (nonatomic) BOOL activatesAutomatically;
@property (readonly, nonatomic) BOOL isActive;
- (void)setActive:(BOOL)active animated:(BOOL)animated;
@end

// ---- Scenes ----
typedef SCNDebugOptions ARSCNDebugOptions;
FOUNDATION_EXPORT const SCNDebugOptions ARSCNDebugOptionShowWorldOrigin NS_SWIFT_NAME(ARSCNDebugOptions.showWorldOrigin);
FOUNDATION_EXPORT const SCNDebugOptions ARSCNDebugOptionShowFeaturePoints NS_SWIFT_NAME(ARSCNDebugOptions.showFeaturePoints);
@protocol ARSCNViewDelegate <SCNSceneRendererDelegate, ARSessionObserver>
@optional
- (nullable SCNNode *)renderer:(id<SCNSceneRenderer>)renderer nodeForAnchor:(ARAnchor *)anchor;
- (void)renderer:(id<SCNSceneRenderer>)renderer didAddNode:(SCNNode *)node forAnchor:(ARAnchor *)anchor;
- (void)renderer:(id<SCNSceneRenderer>)renderer willUpdateNode:(SCNNode *)node forAnchor:(ARAnchor *)anchor;
- (void)renderer:(id<SCNSceneRenderer>)renderer didUpdateNode:(SCNNode *)node forAnchor:(ARAnchor *)anchor;
- (void)renderer:(id<SCNSceneRenderer>)renderer didRemoveNode:(SCNNode *)node forAnchor:(ARAnchor *)anchor;
@end
@interface ARSCNView : SCNView <ARSessionProviding>
@property (nonatomic, weak, nullable) IBOutlet id<ARSCNViewDelegate> delegate;
@property (nonatomic, strong) ARSession *session;
@property (nonatomic, strong) SCNScene *scene;
@property (nonatomic) BOOL automaticallyUpdatesLighting, rendersCameraGrain, rendersMotionBlur;
- (nullable ARAnchor *)anchorForNode:(SCNNode *)node;
- (nullable SCNNode *)nodeForAnchor:(ARAnchor *)anchor;
- (NSArray<ARHitTestResult *> *)hitTest:(CGPoint)point types:(ARHitTestResultType)types;
- (nullable ARRaycastQuery *)raycastQueryFromPoint:(CGPoint)point allowingTarget:(ARRaycastTarget)target alignment:(ARRaycastTargetAlignment)alignment NS_SWIFT_NAME(raycastQuery(from:allowing:alignment:));
- (simd_float3)unprojectPoint:(CGPoint)point ontoPlaneWithTransform:(simd_float4x4)planeTransform NS_REFINED_FOR_SWIFT;
@end
@class ARSKView;
@protocol ARSKViewDelegate <SKViewDelegate, ARSessionObserver>
@optional
- (nullable SKNode *)view:(ARSKView *)view nodeForAnchor:(ARAnchor *)anchor;
- (void)view:(ARSKView *)view didAddNode:(SKNode *)node forAnchor:(ARAnchor *)anchor;
- (void)view:(ARSKView *)view willUpdateNode:(SKNode *)node forAnchor:(ARAnchor *)anchor;
- (void)view:(ARSKView *)view didUpdateNode:(SKNode *)node forAnchor:(ARAnchor *)anchor;
- (void)view:(ARSKView *)view didRemoveNode:(SKNode *)node forAnchor:(ARAnchor *)anchor;
@end
@interface ARSKView : SKView <ARSessionProviding>
@property (nonatomic, weak, nullable) IBOutlet NSObject<ARSKViewDelegate> *delegate;
@property (nonatomic, strong) ARSession *session;
- (nullable ARAnchor *)anchorForNode:(SKNode *)node;
- (nullable SKNode *)nodeForAnchor:(ARAnchor *)anchor;
- (NSArray<ARHitTestResult *> *)hitTest:(CGPoint)point types:(ARHitTestResultType)types;
@end
@interface ARSCNPlaneGeometry : SCNGeometry
+ (nullable instancetype)planeGeometryWithDevice:(id<MTLDevice>)device;
- (void)updateFromPlaneGeometry:(ARPlaneGeometry *)planeGeometry NS_SWIFT_NAME(update(from:));
@end
@interface ARSCNFaceGeometry : SCNGeometry
+ (nullable instancetype)faceGeometryWithDevice:(id<MTLDevice>)device;  // "nil if ... face tracking is not supported"
+ (nullable instancetype)faceGeometryWithDevice:(id<MTLDevice>)device fillMesh:(BOOL)fillMesh;
- (void)updateFromFaceGeometry:(ARFaceGeometry *)faceGeometry NS_SWIFT_NAME(update(from:));
@end
@interface ARQuickLookPreviewItem : NSObject <QLPreviewItem>
@property (strong, nonatomic, nullable) NSURL *canonicalWebPageURL;
@property (nonatomic) BOOL allowsContentScaling;
- (instancetype)initWithFileAtURL:(NSURL *)url NS_SWIFT_NAME(init(fileAt:));
@end
NS_ASSUME_NONNULL_END
#endif
