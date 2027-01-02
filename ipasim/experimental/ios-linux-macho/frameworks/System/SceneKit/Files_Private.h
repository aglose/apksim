// What the readers of scene files share.
#import "SceneKit_Private.h"
enum { MOST_NODES = 100000, MOST_DEPTH = 100 };
// ---- What a file has: made once for each source ----
@interface ApxSCNFile : NSObject {
 @public
  NSURL *_url;
  NSDictionary *_options;
  NSMutableArray<NSArray *> *_entries;  // of an identifier and an object
  NSMutableArray<NSArray *> *_moves;    // of a node, an animation and its identifier
  NSMutableDictionary *_about;
  SCNScene *_scene;
  NSError *_error;
  int _nodes;
}
- (BOOL)read:(NSData *)data;
- (void)enter:(id)object as:(NSString *)identifier;
- (NSURL *)place:(NSString *)path;  // of a file that the scene names, if it is there and may be read
- (void)turned;  // to the units and the axis that the options ask for
@end
// ---- Points that are given by several indexes become one list ----
@interface ApxSCNCorners : NSObject {
 @public
  int _parts, _count, _room, _slots, *_table, *_keys;  // _keys: `_parts` indexes for each new point
}
- (instancetype)initWithParts:(int)n;
- (int)add:(const int *)key;  // the number of the point, or -1
@end
// A source of the points: for each corner the vector that its index `part` names. Coordinates of pictures are turned over: these files count from the bottom.
SCNGeometrySource *ApxSCNGathered(ApxSCNCorners *c, int part, const float *from, size_t vectors, int stride, int offset, int components, NSString *semantic);
SCNGeometrySource *ApxSCNSmoothed(NSData *points, ApxSCNCorners *c, int part, NSArray<NSData *> *triangles);  // normals, shared by corners at the same point
SCNGeometryElement *ApxSCNElementOf(NSData *index, SCNGeometryPrimitiveType type);
NSError *ApxSCNFailure(NSInteger code, NSString *what, NSString *element, NSString *identifier, NSInteger line);

@interface ApxSCNLayers : ApxSCNFile  // layers of OpenUSD (SCNStage.m)
+ (BOOL)reads:(NSData *)data;
@end
