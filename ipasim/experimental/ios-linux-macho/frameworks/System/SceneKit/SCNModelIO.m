// SceneKit's objects from Model I/O's. The work is done in Model I/O's library (MDLScene.m), which is loaded when it is asked for.
#import <SceneKit/ModelIO.h>
#include "apx.h"

static id made(id from, Class kind) {
  id (*make)(id) = from ? (id (*)(id))apx_kit_part_symbol("ModelIO", "_ApxSceneFromModel", 1) : NULL;
  id r = make ? make(from) : nil;
  return [r isKindOfClass:kind] ? r : [kind new];
}
@implementation SCNScene (ModelIO)
+ (instancetype)sceneWithMDLAsset:(MDLAsset *)asset { return made(asset, self); }
@end
@implementation SCNNode (ModelIO)
+ (instancetype)nodeWithMDLObject:(MDLObject *)object { return made(object, self); }
@end
@implementation SCNGeometry (ModelIO)
+ (instancetype)geometryWithMDLMesh:(MDLMesh *)mesh {
  id (*make)(id) = mesh ? (id (*)(id))apx_kit_part_symbol("ModelIO", "_ApxGeometryFromMesh", 1) : NULL;
  return (make ? make(mesh) : nil) ?: [self geometryWithSources:@[] elements:nil];
}
@end
@implementation SCNGeometryElement (ModelIO)
+ (instancetype)geometryElementWithMDLSubmesh:(MDLSubmesh *)submesh { return made(submesh, self); }
@end
@implementation SCNMaterial (ModelIO)
+ (instancetype)materialWithMDLMaterial:(MDLMaterial *)material { return made(material, self); }
@end
@implementation SCNLight (ModelIO)
+ (instancetype)lightWithMDLLight:(MDLLight *)light {
  id (*make)(id) = light ? (id (*)(id))apx_kit_part_symbol("ModelIO", "_ApxLightFromLight", 1) : NULL;
  return (make ? make(light) : nil) ?: [self light];
}
@end
@implementation SCNCamera (ModelIO)
+ (instancetype)cameraWithMDLCamera:(MDLCamera *)camera {
  id (*make)(id) = camera ? (id (*)(id))apx_kit_part_symbol("ModelIO", "_ApxCameraFromCamera", 1) : NULL;
  return (make ? make(camera) : nil) ?: [self camera];
}
@end
void ApxSceneKitHere(void) {}  // what Model I/O asks for to load this library
