// What the files of SceneKit share. Matrices have the axes in their columns here (as simd's do); SCNMatrix4 is the same memory, so SCNMatrix4ToMat4 only copies.
#import <SceneKit/SceneKit.h>
#include "Mesh.h"
#include "apx.h"

#define M4From SCNMatrix4ToMat4
#define M4To SCNMatrix4FromMat4
#define V3From SCNVector3ToFloat3
#define V3To SCNVector3FromFloat3
typedef struct { V3 position; simd_quatf turn; V3 scale; } ApxPlace;
M4 ApxSCNCompose(V3 position, simd_quatf turn, V3 scale);
ApxPlace ApxSCNParts(M4 m);
V3 ApxSCNEuler(simd_quatf q);
simd_quatf ApxSCNFromEuler(V3 angles);  // roll first, then yaw, then pitch
simd_quatf ApxSCNLook(V3 direction, V3 up, V3 front);  // the turn that makes `front` point along `direction`
static inline V3 apx_point(M4 m, V3 p) { return simd_mul(m, simd_make_float4(p, 1)).xyz; }
static inline V3 apx_direction(M4 m, V3 v) { return simd_mul(m, simd_make_float4(v, 0)).xyz; }
static inline V3 apx_unit(V3 v, V3 otherwise) { float l = simd_length(v); return l > 1e-12f ? v / l : otherwise; }
static const ApxBox ApxNoBox = {{INFINITY, INFINITY, INFINITY}, {-INFINITY, -INFINITY, -INFINITY}};
static inline V3 apx_min(V3 a, V3 b) { return (V3){fminf(a.x, b.x), fminf(a.y, b.y), fminf(a.z, b.z)}; }
static inline V3 apx_max(V3 a, V3 b) { return (V3){fmaxf(a.x, b.x), fmaxf(a.y, b.y), fmaxf(a.z, b.z)}; }
static inline ApxBox apx_join(ApxBox a, ApxBox b) { return (ApxBox){apx_min(a.low, b.low), apx_max(a.high, b.high)}; }
static inline BOOL apx_has_box(ApxBox b) { return b.low.x <= b.high.x; }
ApxBox ApxSCNMoved(ApxBox box, M4 m);
double ApxSCNRandom(void);  // from 0 to 1
V4 ApxSCNColor(id color);   // a UIColor, a CGColor or a number: linear, not multiplied by its alpha

// ---- Changes ----
// Called by every setter before it changes what can be seen: views at rest wake up. In a transaction with a duration, the change is animated from what is seen now.
void ApxSCNWillChange(id object, NSString *key);
void ApxSCNChanged(void);
void ApxSCNQuietly(void (^block)(void));  // what the block changes in this thread is only for the picture that is made, and wakes nobody
extern unsigned ApxSCNChanges;
#define APX_ANIMATED(type, name, set) - (void)set:(type)v { ApxSCNWillChange(self, @#name), _##name = v; }
#define APX_SHOWN(type, name, set) - (void)set:(type)v { ApxSCNChanged(), _##name = v; }

// ---- Copies and archives, by the names of the properties that make up an object ----
void ApxSCNCopy(id from, id to);
void ApxSCNEncode(id object, NSCoder *coder);
void ApxSCNDecode(id object, NSCoder *coder);
NSSet *ApxSCNClasses(void);
#define APX_CODED(...) \
  + (NSArray *)_apxKeys { return @[__VA_ARGS__]; } \
  + (BOOL)supportsSecureCoding { return YES; } \
  - (instancetype)initWithCoder:(NSCoder *)coder { if ((self = [self init])) ApxSCNDecode(self, coder); return self; } \
  - (void)encodeWithCoder:(NSCoder *)coder { ApxSCNEncode(self, coder); }
#define APX_VALUE(...) APX_CODED(__VA_ARGS__) \
  - (id)copyWithZone:(NSZone *)zone { id o = [self.class new]; ApxSCNCopy(self, o); return o; }

// ---- Shaders ----
// Materials and geometries: values for arguments of shaders have any name, also "structure.member".
id ApxSCNUsual(NSDictionary *modifiers, NSString *key);
#define APX_SHADABLE \
  - (void)setProgram:(SCNProgram *)p { ApxSCNChanged(), _program = p; } \
  - (void)setShaderModifiers:(NSDictionary *)m { ApxSCNChanged(), _shaderModifiers = [m copy]; } \
  - (void)handleBindingOfSymbol:(NSString *)symbol usingBlock:(SCNBindingBlock)block {} /* asked only by programs in GLSL */ \
  - (void)handleUnbindingOfSymbol:(NSString *)symbol usingBlock:(SCNBindingBlock)block {} \
  - (id)valueForUndefinedKey:(NSString *)key { id v; @synchronized(self) { v = _apxValues[key]; } return v ?: ApxSCNUsual(_shaderModifiers, key); } \
  - (void)setValue:(id)v forUndefinedKey:(NSString *)key { \
    ApxSCNWillChange(self, key); \
    @synchronized(self) { if (!_apxValues) _apxValues = [NSMutableDictionary new]; _apxValues[key] = v; } \
  } \
  - (BOOL)_apxIsOwn:(NSString *)path { /* a member of a structure, not of a property */ \
    NSUInteger dot = [path rangeOfString:@"."].location; \
    return dot != NSNotFound && ![self respondsToSelector:NSSelectorFromString([path substringToIndex:dot])]; \
  } \
  - (id)valueForKeyPath:(NSString *)path { return [self _apxIsOwn:path] ? [self valueForUndefinedKey:path] : [super valueForKeyPath:path]; } \
  - (void)setValue:(id)v forKeyPath:(NSString *)path { if ([self _apxIsOwn:path]) [self setValue:v forUndefinedKey:path]; else [super setValue:v forKeyPath:path]; }

// ---- Animations ----
@interface ApxSCNAnimations : NSObject  // those of one object
@property(nonatomic, readonly) BOOL active;
- (void)add:(id)animation forKey:(NSString *)key;
- (void)addPlayer:(SCNAnimationPlayer *)player forKey:(NSString *)key;
- (SCNAnimationPlayer *)playerForKey:(NSString *)key;
- (CAAnimation *)animationForKey:(NSString *)key;
- (NSArray<NSString *> *)keys;
- (void)removeKey:(NSString *)key over:(double)seconds;
- (void)removeAllOver:(double)seconds;
- (void)change:(NSString *)key from:(id)value;
@end
ApxSCNAnimations *ApxSCNAnimationsOf(id object, BOOL make);
#define APX_ANIMATABLE \
  - (void)addAnimation:(id<SCNAnimation>)animation forKey:(NSString *)key { [ApxSCNAnimationsOf(self, YES) add:animation forKey:key]; } \
  - (CAAnimation *)animationForKey:(NSString *)key { return [ApxSCNAnimationsOf(self, NO) animationForKey:key]; } \
  - (NSArray<NSString *> *)animationKeys { return ApxSCNAnimationsOf(self, NO).keys ?: @[]; } \
  - (void)removeAllAnimations { [ApxSCNAnimationsOf(self, NO) removeAllOver:0]; } \
  - (void)removeAnimationForKey:(NSString *)key { [ApxSCNAnimationsOf(self, NO) removeKey:key over:0]; } \
  - (void)removeAnimationForKey:(NSString *)key fadeOutDuration:(CGFloat)duration { [ApxSCNAnimationsOf(self, NO) removeKey:key over:duration]; } \
  - (void)removeAnimationForKey:(NSString *)key blendOutDuration:(CGFloat)duration { [ApxSCNAnimationsOf(self, NO) removeKey:key over:duration]; } \
  - (void)removeAllAnimationsWithBlendOutDuration:(CGFloat)duration { [ApxSCNAnimationsOf(self, NO) removeAllOver:duration]; } \
  - (void)pauseAnimationForKey:(NSString *)key { [ApxSCNAnimationsOf(self, NO) playerForKey:key].paused = YES; } \
  - (void)resumeAnimationForKey:(NSString *)key { [ApxSCNAnimationsOf(self, NO) playerForKey:key].paused = NO; } \
  - (BOOL)isAnimationForKeyPaused:(NSString *)key { return [ApxSCNAnimationsOf(self, NO) playerForKey:key].paused; } \
  - (void)setSpeed:(CGFloat)speed forAnimationKey:(NSString *)key { [ApxSCNAnimationsOf(self, NO) playerForKey:key].speed = speed; } \
  - (void)addAnimationPlayer:(SCNAnimationPlayer *)player forKey:(NSString *)key { [ApxSCNAnimationsOf(self, YES) addPlayer:player forKey:key]; } \
  - (SCNAnimationPlayer *)animationPlayerForKey:(NSString *)key { return [ApxSCNAnimationsOf(self, NO) playerForKey:key]; }
// What the animations make of the objects of a scene at a time. Values of nodes go into what they show; the others are set while `draw` runs, and put back after it.
@interface ApxSCNStage : NSObject
+ (BOOL)animate:(SCNScene *)scene at:(double)now sceneTime:(double)sceneTime;  // YES: something still moves
+ (void)apply:(void (^)(void))draw;
@end
id ApxSCNMix(id a, id b, double t, NSString *key);
id ApxSCNAnimated(CAAnimation *animation, double t, id base);

// ---- Nodes ----
// The tree, the actions and the animations of all nodes have one lock, as an app may change them in any thread. It is not held while blocks of the app run.
#define APX_LOCKED @synchronized(SCNNode.class)
@interface SCNNode () {
 @public
  __weak SCNNode *_apxAbove;
  __weak SCNScene *_apxScene;  // of a root
  NSMutableArray<SCNNode *> *_apxBelow;
  M4 _apxLocal, _apxShown;     // the transform, and the one that is seen while something moves it
  BOOL _apxMoved;              // if they differ
  double _apxOpacity;          // seen; negative: the same as the property
  int _apxHide;                // seen; -1: the same
  M4 _apxLast;                 // where constraints put it in the frame before
  BOOL _apxHasLast;
}
@property(nonatomic, readonly) M4 _apxLocalNow, _apxWorldNow, _apxWorld;  // Now: as seen
@property(nonatomic, readonly) double _apxOpacityNow;
@property(nonatomic, readonly) BOOL _apxHiddenNow;
- (NSArray<SCNNode *> *)_apxChildren;   // as they are at the moment; one that shows how another is seen has none
- (SCNNode *)_apxOver;                  // the parent; of one that shows how another is seen, that of the other
- (SCNNode *)_apxTop;
- (void)_apxShow:(M4)local;             // seen in this frame, the property stays
- (void)_apxShowWorld:(M4)world;
- (void)_apxSettle;                     // seen as the properties say
- (void)_apxAct:(double)dt;             // the actions of the node and of what is below it
- (BOOL)_apxActs;
- (ApxBox)_apxBoxOfContents;            // of its geometry alone
- (SCNGeometry *)_apxGeometryAt:(double)distance pixels:(double)radius;
@end
@interface SCNScene () {
 @public
  double _apxTime;
  unsigned long long _apxFrame;
}
- (void)_apxAddParticlesTo:(NSMutableArray *)list;
@end

// ---- Geometry ----
@interface ApxSCNMesh : NSObject {
 @public
  ApxMesh m;
}
- (void)measure;  // sets the box
@end
ApxSCNMesh *ApxSCNLike(ApxSCNMesh *mesh);  // a copy whose points can be changed
// The shapes. y goes up. Each returns a new mesh, or nil without memory.
ApxSCNMesh *ApxSCNBoxMesh(double w, double h, double l, int ws, int hs, int ls, double chamfer, int cs);
ApxSCNMesh *ApxSCNPlaneMesh(double w, double h, int ws, int hs, double corner, int cs);
ApxSCNMesh *ApxSCNSphereMesh(double r, int segments, BOOL geodesic);
ApxSCNMesh *ApxSCNColumnMesh(double top, double bottom, double inner, double h, int radial, int hs);
ApxSCNMesh *ApxSCNCapsuleMesh(double r, double h, int radial, int cap, int hs);
ApxSCNMesh *ApxSCNPyramidMesh(double w, double h, double l, int ws, int hs, int ls);
ApxSCNMesh *ApxSCNTorusMesh(double ring, double pipe, int rs, int ps);
ApxSCNMesh *ApxSCNExtruded(UIBezierPath *path, double flatness, double depth, double chamfer, SCNChamferMode mode, UIBezierPath *profile, int chamferSegments);
@interface SCNGeometry () {
 @public
  ApxSCNMesh *_apxMesh;
  NSArray<SCNGeometrySource *> *_apxSources;
  NSArray<SCNGeometryElement *> *_apxElements;
}
- (ApxSCNMesh *)_apxMade;      // of the parameters or the sources; kept until one changes
- (NSData *)_apxCreasesOf:(ApxSCNMesh *)mesh;  // ApxCrease
- (ApxSCNMesh *)_apxBuild;     // of a class of shapes
- (void)_apxRebuild;
- (ApxBox)_apxBox;
- (ApxSCNMesh *)_apxFine:(ApxSCNMesh *)mesh pixels:(double)unit keep:(NSMutableArray *)keep;  // subdivided, tessellated and displaced, or the same; unit: how many pixels a unit of it is
- (BOOL)_apxFines;
@end
#define APX_SIZE(type, name, set) - (void)set:(type)v { ApxSCNWillChange(self, @#name); if (_##name != v) _##name = v, [self _apxRebuild]; }

@interface ApxSCNPicture : NSObject {
 @public
  ApxImage image;
  id<MTLTexture> _textures[2];  // the same for shaders of the app, once one asked: of colors, of numbers
}
+ (ApxSCNPicture *)of:(id)contents;       // NULL for a color, or what cannot be shown; kept for contents that do not change
+ (ApxSCNPicture *)ofImage:(CGImageRef)image;
@end
extern BOOL ApxSCNVideoRuns;  // set when a picture of a video that plays is taken
@interface ApxSCNAround : NSObject {      // of six pictures, or one of the whole sphere
 @public
  ApxSurroundings s;
  id<MTLTexture> _texture;
}
+ (ApxSCNAround *)of:(SCNMaterialProperty *)property;
@end
@interface SCNMaterialProperty () {
 @public
  BOOL _apxSet;       // contents were given by the app
  id _apxFallback;    // what counts without contents
}
- (ApxMap)_apxMapRaw:(BOOL)raw keep:(NSMutableArray *)keep;
- (BOOL)_apxIsAround;
@end
@interface SCNMaterial ()
- (void)_apxFill:(ApxMaterial *)m keep:(NSMutableArray *)keep;
- (BOOL)_apxLetsThrough:(const ApxMaterial *)m;
@end
enum { ApxProfileHigh = 181, ApxProfileRound = 180 };
@interface ApxSCNProfile : NSObject {  // how bright a light is by direction, from 0 to 1
 @public
  float values[ApxProfileRound][ApxProfileHigh];
}
+ (ApxSCNProfile *)of:(NSURL *)url;
@end
@interface ApxSCNGlow : NSObject {  // the light that comes to a probe from everywhere, as nine spherical harmonics
 @public
  V3 light[9];
}
+ (M4)eye:(int)face at:(V3)at;
- (void)add:(const V4 *)pixels face:(int)face size:(int)n;
@end
UIImage *ApxSCNImage(const V4 *pixels, int n);
@interface SCNLight () {
 @public
  ApxSCNGlow *_apxSeen;
}
- (V3)_apxLinear;  // the color times the intensity
- (void)_apxSees:(ApxSCNGlow *)seen around:(NSArray *)six;
@end
@interface SCNCamera ()
- (M4)_apxProjection:(CGSize)size;
@end
@interface SCNCamera (ApxEffects)
- (BOOL)_apxEffects:(ApxEffects *)e height:(double)pixels time:(double)time keep:(NSMutableArray *)keep;  // NO: none
- (BOOL)_apxOcclusion:(ApxOcclusion *)o;
@end
@interface ApxSKPassage : NSObject  // what SKTransition has for this
- (double)_apxSeconds;
- (BOOL)pausesIncomingScene;
- (BOOL)pausesOutgoingScene;
- (void)_apxDraw:(CGContextRef)c from:(CGImageRef)old to:(CGImageRef)new at:(double)t size:(CGSize)size;
@end
extern M4 ApxSCNEyeNow;  // the place of the camera of the frame that is made
@interface SCNMorpher ()
- (ApxSCNMesh *)_apxMorph:(ApxSCNMesh *)mesh of:(SCNGeometry *)geometry;
@end
@interface SCNSkinner ()
- (ApxSCNMesh *)_apxBend:(ApxSCNMesh *)mesh world:(M4)world;
@end
// What SCNDebugOptions show of a node: pairs of points in the scene for each color.
void ApxSCNOutlines(SCNNode *node, SCNDebugOptions what, M4 world, SCNNode *eye, void (^draw)(NSData *points, UIColor *color));
@interface SCNConstraint ()
- (M4)_apxPlace:(SCNNode *)node from:(M4)world step:(double)dt;  // where it wants the node, in the scene
@end
@interface SCNParticleSystem ()
- (void)_apxStep:(double)dt node:(SCNNode *)node at:(M4)world world:(SCNPhysicsWorld *)physics;
- (void)_apxDraw:(ApxItem *)item camera:(M4)view keep:(NSMutableArray *)keep;
- (NSArray<SCNParticleSystem *> *)_apxAll;  // itself and those that its particles spawned
- (BOOL)_apxLives;
- (SCNParticleSystem *)_apxFor:(SCNNode *)node;  // itself, or a copy if it is at another node already
@end
@interface SCNPhysicsWorld ()
- (instancetype)_apxInitWithScene:(SCNScene *)scene __attribute__((objc_method_family(init)));
- (void)_apxStep:(double)dt time:(double)time;  // and shows the nodes where their bodies are
- (BOOL)_apxMoves;
- (double)_apxTime;  // of the frame of its scene
- (V3)_apxForceAt:(V3)p velocity:(V3)v mass:(double)mass charge:(double)charge mask:(NSUInteger)mask time:(double)time drag:(BOOL *)any;
@end
@interface SCNPhysicsBody ()
- (void)_apxNode:(SCNNode *)node;
@end
@interface SCNPhysicsField ()
// Of the node that has the field: copies of a node share it.
- (V3)_apxForceAt:(V3)p of:(SCNNode *)n velocity:(V3)v mass:(double)mass charge:(double)charge time:(double)time;
- (BOOL)_apxReaches:(V3)p of:(SCNNode *)n;
@end
@interface SCNAudioPlayer ()
- (void)_apxStart:(void (^)(void))done;
- (void)_apxStop;
- (void)_apxFrom:(M4)source to:(M4)ear;
@end

// ---- Drawing ----
@class ApxSCNMetal;
@interface ApxSCNRender : NSObject {  // what SCNView and SCNRenderer share
 @public
  __weak id<SCNSceneRenderer> _owner;
  __weak id<SCNSceneRendererDelegate> _delegate;
  SCNScene *_scene;
  SCNNode *_pointOfView, *_ownCamera;
  BOOL _defaultLight, _playing, _loops, _reverse, _moving;
  double _last, _sceneTime, _endOfScene;
  SKScene *_overlay;
  SCNNode *_ear;
  BOOL _clamps;  // a view: after a long pause nothing jumps
  SCNDebugOptions _debug;
  UIColor *_background;
  CGSize _size;  // of the last picture, in points
  int _items, _triangles;
  double _first;  // when the first picture was made: shaders count from there
  float _exposure;  // that follows what is seen, a power of two; NAN: nothing was seen yet
  int _adapting;
  BOOL _live;       // a video is in the last picture
  BOOL _smeared;    // the last picture is blurred by what moved
}
- (SCNNode *)eye;                                       // the point of view, the first camera of the scene, or one that sees everything
- (M4)view;                                             // from the scene to the camera
- (M4)projection:(CGSize)size;
- (BOOL)step:(double)time;                              // the parts of a frame before it is drawn; YES if something moves
- (CGImageRef)picture:(CGSize)size scale:(double)scale samples:(int)samples at:(double)time CF_RETURNS_RETAINED;
- (BOOL)draw:(CGSize)size scale:(double)scale samples:(int)samples into:(uint8_t *)bgra row:(size_t)row at:(double)time;  // tells the delegate before and after it
- (void)present:(SCNScene *)scene with:(ApxSKPassage *)passage eye:(SCNNode *)eye done:(void (^)(void))done;
- (void)using:(ApxSCNMetal *)target do:(void (^)(void))block;  // what the app draws meanwhile goes there
- (void)updateProbes:(NSArray<SCNNode *> *)nodes at:(double)time;
- (id<MTLRenderCommandEncoder>)encoder;                  // only while a picture is drawn; nil at other times
- (MTLRenderPassDescriptor *)pass;
- (NSArray<SCNHitTestResult *> *)hit:(CGPoint)point size:(CGSize)size options:(NSDictionary *)options;
- (V3)project:(V3)p size:(CGSize)size;
- (V3)unproject:(V3)p size:(CGSize)size;
- (BOOL)sees:(SCNNode *)node from:(SCNNode *)eye size:(CGSize)size;
- (void)prepare:(id)object;
- (void)look:(SCNNode *)eye at:(ApxBox)box;             // puts a camera where it sees all of the box
@end
int ApxSCNSamples(SCNAntialiasingMode mode);
ApxSCNMesh *ApxSCNSeen(SCNNode *node, SCNGeometry *geometry);  // in the form that its morpher and its skinner give it
ApxBox ApxSCNBoxOf(SCNNode *root);                             // of all below it that can be seen, in the scene

NSArray<SCNHitTestResult *> *ApxSCNHits(SCNNode *root, V3 from, V3 to, NSDictionary *options, BOOL screen, float nearest, float furthest);
@interface SCNHitTestResult ()
- (instancetype)_apxInitWithNode:(SCNNode *)node part:(int)part face:(int)face at:(V3)at normal:(V3)normal mesh:(ApxSCNMesh *)mesh corners:(const uint32_t *)corners weights:(V3)weights distance:(float)t __attribute__((objc_method_family(init)));
@property(nonatomic, readonly) float _apxDistance;
@end
// A ray against a mesh in its own coordinates; `t` goes from 0 to 1 along it.
typedef struct { float t; int part; uint32_t triangle; V3 weights; } ApxMeshHit;
int ApxSCNRay(const ApxMesh *m, V3 from, V3 step, int faces, BOOL all, ApxMeshHit *hits, int room);
