// What the files of SpriteKit share. y goes up in every scene and node; the bodies of dynamics/Physics.h have it going down.
#import <SpriteKit/SpriteKit.h>
#include "Physics.h"
#include "apx.h"

typedef CGAffineTransform CGT;
extern unsigned ApxSKChanges;  // goes up whenever a scene may look different, so that one at rest is not drawn again
#define CHANGED() ((void)ApxSKChanges++)

CGT ApxSKLocal(SKNode *node);    // from the node to its parent
CGT ApxSKToScene(SKNode *node);  // from the node to the scene, or to the top of its tree
double ApxSKRandom(void);        // from 0 to 1
UIColor *ApxSKMix(UIColor *a, UIColor *b, double t);
// A picture of `area`, y going up, `scale` pixels per unit. NULL for one without size; no side has more than 4096 pixels.
CGImageRef ApxSKPicture(CGRect area, CGFloat *scale, void (^draw)(CGContextRef c)) CF_RETURNS_RETAINED;
CGImageRef ApxSKPictureOf(CGRect area, size_t w, size_t h, void (^draw)(CGContextRef c)) CF_RETURNS_RETAINED;  // of so many pixels
// The children of a node, and what is below them, in the order of their z. `t`: from the node to the context. Returns how many were drawn.
int ApxSKDrawChildren(SKNode *node, CGContextRef c, CGFloat alpha);
int ApxSKDrawNodes(NSArray<SKNode *> *nodes, CGContextRef c, CGFloat alpha);
extern double ApxSKAlpha;  // of the node that is being drawn; the context has it already
void ApxSKBlend(CGContextRef c, SKBlendMode mode);
void ApxSKBlended(CGContextRef c, SKBlendMode mode, CGRect area, void (^draw)(CGContextRef d));  // draws within `area` in that mode; d has the same coordinates as c
CGFloat ApxSKScale(CGContextRef c);  // pixels per unit
int ApxSKDrawScene(SKScene *scene, CGContextRef c, CGSize size, BOOL clear);  // y goes down in c
// What a view or a renderer shows over its scene for those who write it: outlines of bodies, fields, and a line of numbers.
void ApxSKDrawOver(SKScene *scene, CGContextRef c, CGSize size, BOOL physics, BOOL fields, NSArray<NSString *> *says);
// The pixels of a picture: four bytes, premultiplied, the highest row first.
@interface ApxSKPixels : NSObject {
 @public
  int _w, _h;
  size_t _row;
  const uint8_t *_p;
  NSData *_data;
}
+ (ApxSKPixels *)of:(CGImageRef)image;
@end

// ---- Shaders ----
typedef struct {
  CGRect area;  // that is drawn, in the node's coordinates
  __unsafe_unretained ApxSKPixels *texture;  // u_texture; nil: white
  __unsafe_unretained ApxSKPixels *shown;  // what is there without the shader, for SKDefaultShading(); nil: the texture times the colour
  CGFloat mix[4];  // the colour, not premultiplied; without the node's alpha
  double alpha;
  BOOL near;       // the nearest pixel of the texture is taken
  CGPathRef path;  // of a line: its shader hears how far along it a pixel is
  double width;    // of that line
  int most;        // pixels
} ApxSKPaint;
// NO: it cannot be run, and all is drawn as if there were none. Draws with the alpha that the shader gives.
BOOL ApxSKShade(CGContextRef c, SKShader *shader, SKNode *node, const ApxSKPaint *paint);

// ---- Lights ----
// Finds the lights around the node for what `draw` draws.
void ApxSKWithLights(SKNode *node, void (^draw)(void));
BOOL ApxSKLitBy(uint32_t mask);  // is there a light for it?
// Lights the pixels of a picture of `area` that is being drawn; `normals` draws the directions in which it faces.
void ApxSKLight(CGContextRef c, CGRect area, SKNode *node, uint32_t lit, uint32_t shadowed, void (^normals)(CGContextRef c));
// Draws the shadows of convex shapes, ApxShape each, onto what is there already.
void ApxSKShadow(CGContextRef c, SKNode *node, uint32_t mask, NSData *shapes);

// ---- Warps ----
CGRect ApxSKWarpedArea(CGRect area, SKWarpGeometry *warp);
void ApxSKWarp(CGContextRef c, CGRect area, CGImageRef image, SKWarpGeometry *warp, NSInteger levels, BOOL near);
SKWarpGeometry *ApxSKWarpBetween(SKWarpGeometry *a, SKWarpGeometry *b, double t);  // nil when their grids are not alike

// ---- Copies and archives: the names of the properties that make up an object, as key-value coding knows them ----
NSArray<NSString *> *ApxSKNames(id object);
void ApxSKCopy(id from, id to);
void ApxSKEncode(id object, NSCoder *coder);
void ApxSKDecode(id object, NSCoder *coder);
#define APX_KEYS(...) + (NSArray *)_apxKeys { return [@[__VA_ARGS__] arrayByAddingObjectsFromArray:[super respondsToSelector:@selector(_apxKeys)] ? [super performSelector:@selector(_apxKeys)] : @[]]; }
// For the small classes below NSObject whose properties can all be set.
#define APX_VALUE(...) \
  + (NSArray *)_apxKeys { return @[__VA_ARGS__]; } \
  + (BOOL)supportsSecureCoding { return YES; } \
  - (id)copyWithZone:(NSZone *)zone { id o = [self.class new]; ApxSKCopy(self, o); return o; } \
  - (instancetype)initWithCoder:(NSCoder *)coder { if ((self = [self init])) ApxSKDecode(self, coder); return self; } \
  - (void)encodeWithCoder:(NSCoder *)coder { ApxSKEncode(self, coder); }

@interface SKNode ()
+ (NSArray<NSString *> *)_apxKeys;
- (CGRect)_apxBounds;              // of what it shows itself, in its own coordinates; CGRectNull: nothing
- (CGRect)_apxReach;               // the same with shadows and warps: beyond it nothing changes
- (void)_apxDraw:(CGContextRef)c;  // y goes up; alpha is set, and the blend mode
- (BOOL)_apxIsGroup;               // it draws what is below it
- (SKBlendMode)_apxBlend;
- (void)_apxAct:(double)dt;        // runs the actions of the node and of what is below it
- (void)_apxTick:(double)dt;       // of an emitter, say
- (void)_apxFrame:(double)dt;      // the same for all below
- (SKNode *)_apxTouched:(CGPoint)p in:(SKNode *)space;
- (BOOL)_apxHolds:(CGPoint)own;
@property (nonatomic, readonly) BOOL _apxShown;  // not hidden, here or above
@end
@interface SKScene ()
- (void)_apxView:(SKView *)view;
- (CGT)_apxToView:(CGSize)size;   // scene to view, whose y goes down
- (CGRect)_apxPart:(CGSize)size;  // the part of the view that the scene fills
- (void)_apxStep:(double)dt at:(double)now;
- (AVAudioEnvironmentNode *)_apxRoom;
- (NSHashTable<SKAudioNode *> *)_apxSounds;  // those that its engine has
@property (nonatomic, readonly) double _apxClock;  // how long it has run
@end
@interface SKAudioNode ()
@property(nonatomic) float _apxVolume, _apxRate, _apxPan, _apxObstruction, _apxOcclusion, _apxReverb;
- (void)_apxLeave;  // the scene's engine
- (void)_apxLeave:(AVAudioEngine *)engine;  // only if it is in that one: another scene can have it already
@end
@interface SKTexture ()
- (ApxSKPixels *)_apxTexels;
- (CGImageRef)_apxTinted:(UIColor *)color by:(CGFloat)factor;  // not retained; the texture keeps the last one
@end
@interface SKAction ()
- (BOOL)_apxRunsOn:(SKNode *)node;
@end
@interface ApxRun : NSObject {  // an action on its way
 @public
  NSString *_key;
  void (^_done)(void);
  BOOL _gone;
}
- (instancetype)initWith:(SKAction *)action;
- (SKAction *)action;
- (double)go:(double)dt on:(SKNode *)node;  // -1: not finished; else the time that was not needed
- (void)stop:(SKNode *)node;                // taken away before its end
@end
@interface SKConstraint ()
- (void)_apxApplyTo:(SKNode *)node;
@end
@interface SKRegion ()
- (BOOL)_apxInfinite;
@end
typedef struct {
  int n;  // two: an edge
  ApxV2 p[APX_SHAPE];
} ApxShape;
@interface SKPhysicsBody () {
 @public
  ApxBody _b;             // the whole: its centre of mass, its speed; y goes down in it
  NSMutableData *_shapes;  // ApxShape each, in the node's coordinates, y going up
  NSMutableData *_parts;   // ApxBody each: the same in the scene, for their corners only
  ApxV2 _centre;          // of mass, in the node's coordinates
  double _roundness;      // the moment of inertia of a body of one kilogram, in points
  double _surface;        // in points
  ApxV2 _force;
  double _torque, _quiet, _left, _right, _top, _bottom;
  CGT _last;              // where the node was put
  uint32_t _number;
}
- (void)_apxRead;
- (void)_apxPlace;
- (void)_apxWrite;
@property (nonatomic, weak, readwrite) SKNode *node;
@end
@interface SKPhysicsJoint () {
 @public
  ApxV2 _p, _q;  // the anchors, seen from the centres of the bodies, in their own directions; y down
  double _rest;  // the angle between the bodies when it was made
  int _from, _rows;
}
- (void)_apxTie:(SKPhysicsWorld *)world in:(double)h;
- (ApxV2)_apxGap;
- (void)_apxFelt:(const ApxRow *)r in:(double)h;
@end
@interface SKPhysicsWorld ()
@property (nonatomic, weak) SKScene *scene;
- (void)_apxSimulate:(double)dt;
- (NSArray<SKPhysicsJoint *> *)_apxJoints;
- (NSArray<SKPhysicsBody *> *)_apxTouching:(SKPhysicsBody *)body;
- (ApxRow *)_apxRoom:(int)rows;
- (void)_apxOutline:(CGContextRef)c;
- (void)_apxGather;
- (vector_float3)_apxForceAt:(CGPoint)p speed:(CGVector)speed mass:(double)mass charge:(double)charge mask:(uint32_t)mask dt:(double)dt;  // of the fields that were gathered
- (void)_apxShowFields:(CGContextRef)c in:(CGRect)seen;
@end
@interface SKFieldNode ()
- (vector_float3)_apxForceAt:(CGPoint)p speed:(CGVector)v mass:(float)mass charge:(float)charge dt:(double)dt space:(CGT)toScene;
@end
