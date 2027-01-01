// What the files of Model I/O share. Matrices have their axes in columns, as simd's.
#import <ModelIO/ModelIO.h>
#include "apx.h"

typedef vector_float2 V2;
typedef vector_float3 V3;
typedef vector_float4 V4;
typedef matrix_float4x4 M4;
static const MDLAxisAlignedBoundingBox ApxNoBounds = {{-INFINITY, -INFINITY, -INFINITY}, {INFINITY, INFINITY, INFINITY}};
static inline V3 apx_point(M4 m, V3 p) { return simd_mul(m, simd_make_float4(p, 1)).xyz; }
static inline V3 apx_direction(M4 m, V3 v) { return simd_mul(m, simd_make_float4(v, 0)).xyz; }
static inline V3 apx_unit(V3 v, V3 otherwise) { float l = simd_length(v); return l > 1e-12f && isfinite(l) ? v / l : otherwise; }
static inline V3 apx_across(V3 n) { return apx_unit(simd_cross(fabsf(n.x) < .9f ? (V3){1, 0, 0} : (V3){0, 1, 0}, n), (V3){1, 0, 0}); }  // any direction at right angles
void ApxMDLJoin(MDLAxisAlignedBoundingBox *box, V3 p);
MDLAxisAlignedBoundingBox ApxMDLMoved(MDLAxisAlignedBoundingBox box, M4 m);
enum { ApxMostDepth = 200, ApxMostObjects = 200000 };  // of a tree that a file or an app made
void *ApxMDLRoom(size_t count, size_t size);  // cleared; NULL without memory, or when there would be more than 2 GB

// ---- Formats ----
int ApxMDLParts(MDLVertexFormat f);     // how many components
size_t ApxMDLSize(MDLVertexFormat f);   // in bytes; 0 for one that is not known
void ApxMDLRead(MDLVertexFormat f, const void *from, float to[4]);  // sets only the components it has
void ApxMDLWrite(MDLVertexFormat f, const float from[4], void *to);

// ---- Values ----
@interface MDLAnimatedValue () {
 @public
  int _parts, _wide;           // the numbers of one element, and how many it takes in simd's memory
  NSUInteger _elements;
  BOOL _turns;                 // quaternions
  NSMutableArray<NSNumber *> *_times;
  NSMutableArray<NSData *> *_samples;  // doubles
  NSMutableData *_plain;       // without time
}
- (instancetype)_initApxParts:(int)parts wide:(int)wide count:(NSUInteger)count;
- (void)_apxSet:(const void *)from doubles:(BOOL)doubles count:(NSUInteger)count at:(double)time;
- (NSUInteger)_apxGet:(void *)to doubles:(BOOL)doubles most:(NSUInteger)most at:(double)time;
@end

// ---- Submeshes ----
@interface MDLSubmesh ()
- (NSData *)_apxIndexes;                    // uint32_t each, at most what the buffer has
- (NSData *)_apxTriangles:(NSMutableData *)faces points:(NSUInteger)points;  // three uint32_t for each, without those that name no point; faces: of which face each is
- (NSData *)_apxFaces:(NSData **)counts;    // the indexes of polygons, and how many each has (uint32_t both)
@end
MDLSubmesh *ApxMDLSubmesh(NSString *name, NSData *indexes, NSUInteger points, MDLGeometryType type, MDLMaterial *material, NSData *counts, id<MDLMeshBufferAllocator> allocator);  // of uint32_t

typedef struct { uint64_t *key; uint32_t *value, room, used; } ApxPairs;  // a table of pairs of points; free both when done
uint32_t *ApxPairsAt(ApxPairs *t, uint64_t key);  // a new one is UINT32_MAX; NULL without memory
static inline uint64_t apx_pair(uint32_t a, uint32_t b) { return a < b ? (uint64_t)a << 32 | b : (uint64_t)b << 32 | a; }
uint32_t *ApxMDLPlaces(const V4 *p, NSUInteger n, uint32_t *count);  // one number for all points at one place; to be freed

@interface MDLObject ()
- (void)_apxBounds:(MDLAxisAlignedBoundingBox *)r at:(M4)m time:(NSTimeInterval)time depth:(int)depth left:(int *)left;  // joins what it and what is below it take up
@end

// ---- Meshes ----
@interface MDLVertexDescriptor ()
- (NSUInteger)_apxEnd:(NSUInteger)buffer;  // how far the attributes of a buffer reach
@end
@interface MDLMesh ()
- (NSMutableData *)_apxValues:(NSString *)name;  // a V4 for each point, 0 0 0 1 where the format has no component; nil if there are none
- (void)_apxSet:(NSString *)name values:(const V4 *)v format:(MDLVertexFormat)otherwise;  // in the format it has already, or else in this one
- (BOOL)_apxRepeat:(const uint32_t *)from count:(NSUInteger)count;  // point i becomes what point from[i] was
- (NSArray<NSData *> *)_apxTriangles;            // of every submesh
@end
@interface ApxMDLMaker : NSObject {  // collects points and faces; polygons of any size
 @public
  NSMutableData *_position, *_normal, *_uv, *_color;  // V4 each; those that are empty are left out
  NSMutableData *_index, *_counts;                    // uint32_t
}
- (uint32_t)point:(V3)p normal:(V3)n uv:(V2)uv;
- (void)face:(const uint32_t *)i count:(int)n;
- (void)into:(MDLMesh *)mesh type:(MDLGeometryType)type name:(NSString *)name material:(MDLMaterial *)material;
@end

// ---- Colors ----
V4 ApxMDLColor(CGColorRef c);      // red, green, blue, alpha as they are written
CGColorRef ApxMDLMakeColor(V3 rgb) CF_RETURNS_RETAINED;
V3 ApxMDLGlow(float kelvin);       // linear, the brightest component is 1
void ApxMDLHarmonics(V3 direction, int level, float *to);  // the (level + 1) squared functions
V3 ApxMDLCubeDirection(int face, float x, float y);  // x and y from -1 to 1, y down; the faces are +X -X +Y -Y +Z -Z
@interface MDLTexture () {
 @public
  vector_int2 _size;
  NSInteger _stride;
  NSUInteger _channels;
  MDLTextureChannelEncoding _encoding;
  NSMutableArray<NSData *> *_top;     // by level, the first row above
  BOOL _tried;
}
- (void)_apxMake;                       // of a class that makes its own
- (void)_apxForget;
- (BOOL)_apxReady;
- (BOOL)_apxTake:(CGImageRef)image;
- (const float *)_apxFloats;            // four for each texel, linear or not as they are; kept
- (void)_apxFill:(void (^)(int x, int y, float *rgba))texel;
- (V3)_apxAlong:(V3)direction;          // of a cube
@end

@interface MDLScatteringFunction ()
- (NSArray<MDLMaterialProperty *> *)_apxAll;
@end

@interface MDLLight ()
- (V3)_apxAt:(V3)place;  // the light that comes to a place of the world, whatever way the surface looks
@end

// ---- Files ----
@interface MDLAsset ()
- (void)_apxEach:(void (^)(MDLObject *object, M4 world))block;
@end
@interface MDLAsset (ApxScene)
- (BOOL)_apxUsd:(NSURL *)url error:(NSString **)why;
@end
@interface MDLPhotometricLight () { @public NSURL *_profile; }
@end
@interface MDLAsset (ApxFiles)
- (BOOL)_apxObj:(NSData *)data whole:(BOOL)whole error:(NSString **)why;
- (BOOL)_apxStl:(NSData *)data error:(NSString **)why;
- (BOOL)_apxPly:(NSData *)data whole:(BOOL)whole error:(NSString **)why;
- (BOOL)_apxWrite:(NSString *)kind to:(NSURL *)url error:(NSError **)error;
@end
