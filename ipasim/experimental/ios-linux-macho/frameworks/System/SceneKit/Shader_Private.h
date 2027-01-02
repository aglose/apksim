// What shaders of the app need, between SCNShader.m, SCNTechnique.m and SCNRender.m.
#include <float.h>
typedef struct {  // SCNSceneBuffer of <SceneKit/scn_metal>
  M4 viewTransform, inverseViewTransform, projectionTransform, viewProjectionTransform, viewToCubeTransform;
  V4 ambientLightingColor, fogColor;
  V3 fogParameters;
  float time, sinTime, cosTime, random01;
} ApxShaderFrame;
typedef struct {
  M4 modelTransform, inverseModelTransform, modelViewTransform, inverseModelViewTransform, normalTransform, modelViewProjectionTransform, inverseModelViewProjectionTransform;
  simd_float2x3 boundingBox, worldBoundingBox;
  M4 inverseProjectionTransform;
} ApxShaderNode;
void ApxSCNFillFrame(ApxShaderFrame *s, const ApxFrame *f, double time, float random);
void ApxSCNFillNode(ApxShaderNode *n, const ApxShaderFrame *s, M4 model, ApxBox box);
id<MTLDevice> ApxSceneDevice(void);
int ApxSCNShape(MTLDataType t, int *columns, int *kind);
BOOL ApxSCNPut(id value, MTLDataType type, uint8_t *to, size_t room);  // NO: it does not fit
id<MTLTexture> ApxSCNTexture(id contents, MTLTextureType kind, id<MTLDevice> device);
id<MTLSamplerState> ApxSCNSampler(SCNMaterialProperty *settings, id<MTLDevice> device);
id ApxSCNValue(id object, NSString *name);

@interface ApxSCNList : NSObject {  // things of one size, one after another
 @public
  void *_all;
  uint32_t _count, _room;
}
@end
// A picture that Raster.c and Metal draw into by turns. Between `encoder` and `close` it is Metal's.
@interface ApxSCNMetal : NSObject {
 @public
  int width, height, samples_x, samples_y;  // width and height in samples
  V4 *color;
  float *depth;
  M4 projection;  // the depths are of
  BOOL used, _owns;
}
+ (ApxSCNMetal *)of:(id<MTLCommandQueue>)queue width:(int)w height:(int)h;  // transparent; without a queue only for Raster.c
- (id<MTLRenderCommandEncoder>)encoder;
- (MTLRenderPassDescriptor *)pass;
- (id<MTLTexture>)picture;
- (id<MTLTexture>)distance;  // with the depths of now
- (void)takeDepths:(id<MTLTexture>)from;  // of the same size
- (void)close;               // waits until all is drawn
@end
@interface ApxSCNPipe : NSObject {
 @public
  id<MTLRenderPipelineState> state;
  NSArray<NSArray<MTLArgument *> *> *arguments;  // of the vertex and of the fragment function
  int attributes, attribute[16], buffer[16];     // what each is (the numbers of <SceneKit/scn_metal>), and the buffer that it is read from
}
+ (ApxSCNPipe *)vertex:(NSString *)v fragment:(NSString *)f library:(id<MTLLibrary>)l device:(id<MTLDevice>)device key:(NSString *)key states:(void (^)(MTLRenderPipelineDescriptor *))states error:(NSError **)error;
@end
@interface ApxSCNDraw : NSObject {
 @public
  MTLCullMode cull;
  MTLWinding winding;
  uint32_t reference;
}
- (void)depth:(MTLCompareFunction)compare write:(BOOL)write stencil:(void (^)(MTLDepthStencilDescriptor *))stencil device:(id<MTLDevice>)device;
- (void)mesh:(const ApxMesh *)m item:(const ApxItem *)item device:(id<MTLDevice>)device pipe:(ApxSCNPipe *)pipe;
- (void)quadWith:(ApxSCNPipe *)pipe device:(id<MTLDevice>)device;
- (void)bind:(const ApxShaderFrame *)f node:(const ApxShaderNode *)n device:(id<MTLDevice>)device bytes:(NSData *(^)(NSString *, NSUInteger))bytes value:(id (^)(NSString *))value texture:(id (^)(NSString *, SCNMaterialProperty **))texture;
- (void)drawIn:(id<MTLRenderCommandEncoder>)e;
@end
@interface SCNProgram ()
- (NSArray *)_apxHandler:(NSString *)name;
- (BOOL)_apxOpaque;
- (void)_apxWrong:(NSError *)e;
@end
ApxSCNDraw *ApxSCNProgramDraw(SCNProgram *p, id<SCNShadable> shadable, SCNNode *node, const ApxMesh *m, const ApxItem *item, const ApxShaderFrame *f, id<SCNSceneRenderer> renderer, NSMutableDictionary *written);
// The shader modifiers of a geometry and one of its materials, with the values of a moment.
@interface ApxSCNModified : NSObject {
 @public
  int stages;
  BOOL bends, transparent, opaque, quads;  // bends: moves the points; quads: looks at the pixels beside
}
+ (ApxSCNModified *)geometry:(SCNGeometry *)g material:(SCNMaterial *)m time:(double)time random:(float)random box:(ApxBox)box;  // nil: there are none
- (ApxSCNMesh *)bend:(ApxSCNMesh *)mesh frame:(const ApxFrame *)frame model:(M4)model;
@end
void ApxSCNModify(void *modified, int stage, ApxBatch *batch);

// All that one picture shows, taken from the scene: nothing that the app does later changes it.
@interface ApxSCNShot : NSObject {
 @public
  ApxFrame f;
  ApxShaderFrame shader;
  ApxMap map;
  ApxSCNList *list, *materials, *lights;
  NSMutableArray *keep;
  float *mirror;
  BOOL mixed;  // something in it is not for Raster.c
  ApxEffects effects;
  V2 *motion;
  V4 *screen;
  float *occlusion;
}
- (ApxItem *)items:(uint32_t *)count;
- (BOOL)into:(ApxSCNMetal *)m owner:(ApxSCNRender *)owner;
- (BOOL)into:(ApxSCNMetal *)m owner:(ApxSCNRender *)owner onTop:(BOOL)onTop;  // onTop: over what is there, else over the background
- (void)drawIn:(id<MTLRenderCommandEncoder>)e;  // only what has functions of the app
- (BOOL)develop:(ApxSCNMetal *)m into:(uint8_t *)bgra row:(size_t)row;
- (ApxSCNMetal *)joined:(ApxSCNMetal *)m queue:(id<MTLCommandQueue>)queue;
@end
@interface ApxSCNRender (Parts)
// include, exclude: categories; under: only what is below this node; with: draws everything with functions of its own. To be called while ApxSCNStage applies.
- (ApxSCNShot *)shotFrom:(SCNNode *)eye size:(CGSize)size width:(int)w height:(int)h include:(NSUInteger)include exclude:(NSUInteger)exclude under:(SCNNode *)under with:(ApxSCNDraw *(^)(const ApxMesh *, const ApxItem *, SCNNode *, SCNMaterial *, const ApxShaderFrame *))with;
@end
@interface SCNTechnique ()
- (ApxSCNMetal *)_apxRun:(ApxSCNMetal *)picture shot:(ApxSCNShot *)shot render:(ApxSCNRender *)render eye:(SCNNode *)eye scale:(double)scale;  // the picture after it, or nil
@end
