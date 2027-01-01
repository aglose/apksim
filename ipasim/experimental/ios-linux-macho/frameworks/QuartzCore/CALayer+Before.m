// What layers were at the last commit. A CATransition fades from that picture, whichever line of a turn comes first:
// from its first change in a turn until the commit a layer on the screen keeps a record of how it was, and for the
// picture all records change places with the layers for a moment.
#import "QuartzCore_Private.h"
#import <objc/runtime.h>

BOOL ApxDrawingBefore;

@interface ApxLayerBefore : NSObject {
 @package
  ApxLayerValues _v;
  id _contents;
  CGColorRef _backgroundColor, _borderColor, _shadowColor;
  CGPathRef _shadowPath;
  cairo_surface_t *_backing;
  NSString *_contentsGravity, *_magnificationFilter;
  CALayer *_mask, *_superlayer;
  __unsafe_unretained CALayer *_nowSuperlayer;  // while the places are changed
  BOOL _committed, _isMask;
  // Only once they change:
  BOOL _hasTree, _hasExtra;
  NSMutableArray<CALayer *> *_sublayers;
  NSMutableDictionary *_extra;
  CALayer *_kind;  // with what Apple's subclass adds: the path of a shape, the text of a text layer
}
@end
@implementation ApxLayerBefore
- (void)dealloc {
  CGColorRelease(_backgroundColor);
  CGColorRelease(_borderColor);
  CGColorRelease(_shadowColor);
  CGPathRelease(_shadowPath);
  if (_backing) cairo_surface_destroy(_backing);
}
@end

static NSMutableArray<CALayer *> *gChanged;  // those with a record; only the main thread's changes are committed

static ApxLayerBefore *record(CALayer *l) {
  if (l->_before) return l->_before;
  if (l->_model || ApxDrawingBefore || !apx_is_main_thread() || !ApxLayerIsShown(l)) return nil;
  ApxLayerBefore *b = [ApxLayerBefore new];
  b->_v = l->_v;
  b->_contents = l->_contents;
  b->_backgroundColor = CGColorRetain(l->_backgroundColor);
  b->_borderColor = CGColorRetain(l->_borderColor);
  b->_shadowColor = CGColorRetain(l->_shadowColor);
  b->_shadowPath = CGPathRetain(l->_shadowPath);
  if (l->_backing) b->_backing = cairo_surface_reference(l->_backing);
  b->_contentsGravity = l->_contentsGravity;
  b->_magnificationFilter = l->_magnificationFilter;
  b->_mask = l->_mask;
  b->_superlayer = l->_superlayer;
  b->_committed = l->_committed;
  b->_isMask = l->_isMask;
  l->_before = b;
  if (!gChanged) gChanged = [NSMutableArray array];
  [gChanged addObject:l];
  return b;
}
void ApxLayerRemember(CALayer *l) { record(l); }
void ApxLayerRememberTree(CALayer *l) {
  ApxLayerBefore *b = record(l);
  if (!b || b->_hasTree) return;
  b->_hasTree = YES;
  b->_sublayers = [l->_sublayers mutableCopy];
}
void ApxLayerRememberExtra(CALayer *l) {
  ApxLayerBefore *b = record(l);
  if (!b || b->_hasExtra) return;
  b->_hasExtra = YES;
  b->_extra = [l->_extra mutableCopy];
}
// Apple's class right below CALayer that the layer's class is or comes from.
static Class kindOf(CALayer *l) {
  Class c = object_getClass(l), base = [CALayer class];
  while (class_getSuperclass(c) != base) c = class_getSuperclass(c);
  return c;
}
void ApxLayerRememberKind(CALayer *l) {
  if ([l isKindOfClass:[CAEmitterLayer class]]) return;  // its particles are not in a copy, and go on as they were
  ApxLayerBefore *b = record(l);
  if (b && !b->_kind) b->_kind = [[kindOf(l) alloc] initWithLayer:l];
}
void ApxLayersForget(void) {
  NSArray<CALayer *> *changed = gChanged;
  gChanged = nil;
  for (CALayer *l in changed) l->_before = nil;
}

static void swapBytes(CALayer *a, CALayer *b, ptrdiff_t from, size_t to) {
  char *p = (char *)(__bridge void *)a, *q = (char *)(__bridge void *)b;
  for (size_t i = from; i < to; i++) {
    char c = p[i];
    p[i] = q[i];
    q[i] = c;
  }
}
#define SWAP(field)                    \
  do {                                 \
    __typeof__(l->field) t = l->field; \
    l->field = b->field;               \
    b->field = t;                      \
  } while (0)
static void changePlaces(BOOL back) {
  for (CALayer *l in gChanged) {
    ApxLayerBefore *b = l->_before;
    SWAP(_v);
    SWAP(_contents);
    SWAP(_backgroundColor);
    SWAP(_borderColor);
    SWAP(_shadowColor);
    SWAP(_shadowPath);
    SWAP(_backing);
    SWAP(_contentsGravity);
    SWAP(_magnificationFilter);
    SWAP(_mask);
    SWAP(_committed);
    BOOL isMask = l->_isMask;
    l->_isMask = b->_isMask;
    b->_isMask = isMask;
    if (!back) b->_nowSuperlayer = l->_superlayer;
    l->_superlayer = back ? b->_nowSuperlayer : b->_superlayer;
    if (b->_hasTree) SWAP(_sublayers);
    if (b->_hasExtra) SWAP(_extra);
    if (!b->_kind) continue;
    // Everything the class declares, from its first variable on.
    unsigned n = 0;
    Class kind = object_getClass(b->_kind);
    Ivar *ivars = class_copyIvarList(kind, &n);
    if (n) swapBytes(l, b->_kind, ivar_getOffset(ivars[0]), class_getInstanceSize(kind));
    free(ivars);
  }
}
CGImageRef ApxLayerPictureBefore(CALayer *l) {
  if (!apx_is_main_thread()) return ApxLayerIsShown(l) ? ApxCAStateOf(l) : NULL;
  changePlaces(NO);
  ApxDrawingBefore = YES;
  CGImageRef image = ApxLayerIsShown(l) ? ApxCAStateOf(l) : NULL;
  ApxDrawingBefore = NO;
  changePlaces(YES);
  return image;
}
