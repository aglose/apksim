// What Model I/O and SceneKit make of each other's objects, from Apple's documentation. Apps import this file by itself, as they do on iOS.
#ifndef SCENEKIT_MODELIO_H
#define SCENEKIT_MODELIO_H
#import <ModelIO/ModelIO.h>
#import <SceneKit/SceneKit.h>
NS_ASSUME_NONNULL_BEGIN
@interface MDLAsset (SceneKit)
+ (instancetype)assetWithSCNScene:(SCNScene *)scnScene;
+ (instancetype)assetWithSCNScene:(SCNScene *)scnScene bufferAllocator:(nullable id<MDLMeshBufferAllocator>)bufferAllocator;
@end
@interface MDLObject (SceneKit)
+ (instancetype)objectWithSCNNode:(SCNNode *)scnNode;
+ (instancetype)objectWithSCNNode:(SCNNode *)scnNode bufferAllocator:(nullable id<MDLMeshBufferAllocator>)bufferAllocator;
@end
@interface MDLMesh (SceneKit)
+ (instancetype)meshWithSCNGeometry:(SCNGeometry *)scnGeometry;
+ (instancetype)meshWithSCNGeometry:(SCNGeometry *)scnGeometry bufferAllocator:(nullable id<MDLMeshBufferAllocator>)bufferAllocator;
@end
@interface MDLSubmesh (SceneKit)
+ (instancetype)submeshWithSCNGeometryElement:(SCNGeometryElement *)scnGeometryElement;
+ (instancetype)submeshWithSCNGeometryElement:(SCNGeometryElement *)scnGeometryElement bufferAllocator:(nullable id<MDLMeshBufferAllocator>)bufferAllocator;
@end
@interface MDLMaterial (SceneKit)
+ (instancetype)materialWithSCNMaterial:(SCNMaterial *)scnMaterial;
@end
@interface MDLLight (SceneKit)
+ (instancetype)lightWithSCNLight:(SCNLight *)scnLight;
@end
@interface MDLCamera (SceneKit)
+ (instancetype)cameraWithSCNCamera:(SCNCamera *)scnCamera;
@end
@interface SCNScene (ModelIO)
+ (instancetype)sceneWithMDLAsset:(MDLAsset *)mdlAsset;
@end
@interface SCNNode (ModelIO)
+ (instancetype)nodeWithMDLObject:(MDLObject *)mdlObject;
@end
@interface SCNGeometry (ModelIO)
+ (instancetype)geometryWithMDLMesh:(MDLMesh *)mdlMesh;
@end
@interface SCNGeometryElement (ModelIO)
+ (instancetype)geometryElementWithMDLSubmesh:(MDLSubmesh *)mdlSubMesh;
@end
@interface SCNMaterial (ModelIO)
+ (instancetype)materialWithMDLMaterial:(MDLMaterial *)mdlMaterial;
@end
@interface SCNLight (ModelIO)
+ (instancetype)lightWithMDLLight:(MDLLight *)mdlLight;
@end
@interface SCNCamera (ModelIO)
+ (instancetype)cameraWithMDLCamera:(MDLCamera *)mdlCamera;
@end
NS_ASSUME_NONNULL_END
#endif
