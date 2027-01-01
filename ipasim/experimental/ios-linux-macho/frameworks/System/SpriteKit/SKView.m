// The view that a scene is in: it asks for a frame whenever the display does, draws, and hands on the touches.
#import "SpriteKit_Private.h"

@interface SKTransition ()
@property (nonatomic, readonly) double _apxSeconds;
- (void)_apxDraw:(CGContextRef)c from:(CGImageRef)old to:(CGImageRef)new at:(double)t size:(CGSize)size;
@end
@interface ApxSKDriver : NSObject {  // a display link keeps its target
 @package
  __weak SKView *_view;
}
@end
@interface SKView ()
- (void)_apxFrame:(CADisplayLink *)link;
@end
@implementation ApxSKDriver
- (void)frame:(CADisplayLink *)link {
  SKView *v = _view;
  if (v) [v _apxFrame:link];
  else [link invalidate];
}
@end

@implementation SKView {
  SKScene *_scene, *_old;
  SKTransition *_transition;
  double _gone, _last, _second;  // of the transition; the frame before; when the count began
  CADisplayLink *_link;
  unsigned _drawn, _change;
  int _frames, _fps, _nodes;
  CGImageRef _pictures[2];  // of a scene that waits during a transition
  NSMapTable<UITouch *, SKNode *> *_touches;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self _apxBegin];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self _apxBegin];
  return self;
}
- (void)_apxBegin {
  _preferredFramesPerSecond = 60;
  _preferredFrameRate = 60;
  _frameInterval = 1;
  _asynchronous = _shouldCullNonVisibleNodes = YES;
  _touches = [NSMapTable strongToStrongObjectsMapTable];
  self.contentMode = UIViewContentModeRedraw;
  self.opaque = YES;
}
- (void)dealloc {
  [_link invalidate];
  CGImageRelease(_pictures[0]);
  CGImageRelease(_pictures[1]);
}
- (SKScene *)scene { return _scene; }
- (void)setAllowsTransparency:(BOOL)on { _allowsTransparency = on, self.opaque = !on, [self setNeedsDisplay]; }
- (void)setPreferredFramesPerSecond:(NSInteger)n { _preferredFramesPerSecond = n, _preferredFrameRate = n, _link.preferredFramesPerSecond = n; }
- (void)setPreferredFrameRate:(float)rate { self.preferredFramesPerSecond = lround(rate); }
- (void)setFrameInterval:(NSInteger)n { _frameInterval = MAX(1, n), self.preferredFramesPerSecond = 60 / _frameInterval; }
#define SHOWS(name, set) - (void)set:(BOOL)on { _##name = on, [self setNeedsDisplay]; }
SHOWS(showsFPS, setShowsFPS)
SHOWS(showsNodeCount, setShowsNodeCount)
SHOWS(showsDrawCount, setShowsDrawCount)
SHOWS(showsQuadCount, setShowsQuadCount)
SHOWS(showsPhysics, setShowsPhysics)
SHOWS(showsFields, setShowsFields)

// ---- Scenes ----
- (void)_apxTake:(SKScene *)scene {
  if (scene.view && scene.view != self) [scene.view presentScene:nil];
  _scene = scene;
  [scene _apxView:self];
  if (scene.scaleMode == SKSceneScaleModeResizeFill && !CGSizeEqualToSize(self.bounds.size, CGSizeZero)) scene.size = self.bounds.size;
  [scene didMoveToView:self];
  [_touches removeAllObjects];
  CHANGED();
  [self setNeedsDisplay];
  [self _apxRun];
}
- (void)_apxLeave:(SKScene *)scene {
  [scene willMoveFromView:self];
  if (scene.view == self) [scene _apxView:nil];
}
- (void)_apxEnd {  // of a transition
  SKScene *old = _old;
  _transition = nil, _old = nil;
  for (int i = 0; i < 2; i++) CGImageRelease(_pictures[i]), _pictures[i] = NULL;
  if (old) [self _apxLeave:old];
  [self setNeedsDisplay];
}
- (void)presentScene:(SKScene *)scene {
  if (_transition) [self _apxEnd];
  if (scene == _scene) return;
  if (_scene) [self _apxLeave:_scene];
  [self _apxTake:scene];
}
- (void)presentScene:(SKScene *)scene transition:(SKTransition *)transition {
  if (_transition) [self _apxEnd];
  if (scene == _scene) return;
  if (!_scene || !scene || !(transition._apxSeconds > 0) || !self.window) return [self presentScene:scene];
  _old = _scene;
  _transition = transition;
  _gone = 0;
  [self _apxTake:scene];
}
- (void)layoutSubviews {
  [super layoutSubviews];
  if (_scene.scaleMode == SKSceneScaleModeResizeFill && !CGSizeEqualToSize(self.bounds.size, CGSizeZero)) _scene.size = self.bounds.size;
}

// ---- Frames ----
- (void)didMoveToWindow {
  [super didMoveToWindow];
  [self _apxRun];
}
- (void)_apxRun {
  if (!self.window || !_scene) {
    [_link invalidate];
    _link = nil;
    return;
  }
  if (_link) return;
  ApxSKDriver *driver = [ApxSKDriver new];
  driver->_view = self;
  _link = [CADisplayLink displayLinkWithTarget:driver selector:@selector(frame:)];
  _link.preferredFramesPerSecond = _preferredFramesPerSecond;
  _last = 0;
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)_apxFrame:(CADisplayLink *)link {
  double now = link.timestamp, dt = _last ? MIN(0.1, MAX(0, now - _last)) : 0;  // after a long pause nothing jumps
  _last = now;
  if (_paused) return;
  id<SKViewDelegate> d = (id)_delegate;
  if ([d respondsToSelector:@selector(view:shouldRenderAtTime:)] && ![d view:self shouldRenderAtTime:now]) return;
  if (_transition) {
    _gone += dt;
    if (!_transition.pausesOutgoingScene) [_old _apxStep:dt at:now];
    if (_transition && !_transition.pausesIncomingScene) [_scene _apxStep:dt at:now];
    if (_transition && _gone >= _transition._apxSeconds) [self _apxEnd];
    [self setNeedsDisplay];
  } else [_scene _apxStep:dt at:now];
  _frames++;
  if (now - _second >= 1) {
    int fps = (int)lround(_frames / MAX(1e-3, now - _second));
    if (fps != _fps && _showsFPS) [self setNeedsDisplay];
    _fps = fps, _frames = 0, _second = now;
  }
  if (_change != ApxSKChanges) _change = ApxSKChanges, [self setNeedsDisplay];
}

// ---- Drawing ----
int ApxSKDrawScene(SKScene *scene, CGContextRef c, CGSize size, BOOL clear) {
  CGContextSaveGState(c);
  CGContextClipToRect(c, [scene _apxPart:size]);
  if (!clear) {
    CGContextSetFillColorWithColor(c, scene.backgroundColor.CGColor);
    CGContextFillRect(c, (CGRect){CGPointZero, size});
  }
  CGContextConcatCTM(c, [scene _apxToView:size]);
  __block int count = 1;
  ApxSKWithLights(scene, ^{
    if ([scene _apxIsGroup]) CGContextSetAlpha(c, ApxSKAlpha = scene.alpha), [scene _apxDraw:c];
    else count = ApxSKDrawChildren(scene, c, scene.alpha);
  });
  CGContextRestoreGState(c);
  return count;
}
void ApxSKDrawOver(SKScene *scene, CGContextRef c, CGSize size, BOOL physics, BOOL fields, NSArray<NSString *> *says) {
  if (physics || fields) {
    CGT to = [scene _apxToView:size];
    CGContextSaveGState(c);
    CGContextConcatCTM(c, to);
    if (fields && to.a * to.d - to.b * to.c) [scene.physicsWorld _apxShowFields:c in:CGRectApplyAffineTransform((CGRect){CGPointZero, size}, CGAffineTransformInvert(to))];
    if (physics) [scene.physicsWorld _apxOutline:c];
    CGContextRestoreGState(c);
  }
  if (!says.count) return;
  NSAttributedString *line = [[NSAttributedString alloc] initWithString:[says componentsJoinedByString:@"  "]
                                                             attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:12], NSForegroundColorAttributeName: UIColor.whiteColor}];
  CGSize s = line.size;
  UIGraphicsPushContext(c);
  [line drawAtPoint:CGPointMake(size.width - s.width - 4, size.height - s.height - 4)];
  UIGraphicsPopContext();
}
// For SceneKit: a scene as a material's picture, at its own size.
- (SKTexture *)_apxPictureOfScene:(SKScene *)scene {
  CGFloat scale = 1;
  CGSize size = {MIN(4096, MAX(1, scene.size.width)), MIN(4096, MAX(1, scene.size.height))};
  CGImageRef i = ApxSKPicture((CGRect){CGPointZero, size}, &scale, ^(CGContextRef c) {
    CGContextTranslateCTM(c, 0, size.height), CGContextScaleCTM(c, 1, -1);
    ApxSKDrawScene(scene, c, size, CGColorGetAlpha(scene.backgroundColor.CGColor) <= 0);
  });
  SKTexture *t = i ? [SKTexture textureWithCGImage:i] : nil;
  CGImageRelease(i);
  return t;
}
- (CGImageRef)_apxPicture:(SKScene *)scene CF_RETURNS_RETAINED {
  CGFloat scale = self.contentScaleFactor;
  CGSize size = self.bounds.size;
  return ApxSKPicture((CGRect){CGPointZero, size}, &scale, ^(CGContextRef c) {
    CGContextTranslateCTM(c, 0, size.height);
    CGContextScaleCTM(c, 1, -1);
    ApxSKDrawScene(scene, c, size, self->_allowsTransparency);
  });
}
- (void)drawRect:(CGRect)rect {
  CGContextRef c = UIGraphicsGetCurrentContext();
  CGSize size = self.bounds.size;
  if (!_allowsTransparency) {
    CGContextSetFillColorWithColor(c, UIColor.blackColor.CGColor);
    CGContextFillRect(c, self.bounds);
  }
  if (_transition) {
    SKScene *both[2] = {_old, _scene};
    BOOL waits[2] = {_transition.pausesOutgoingScene, _transition.pausesIncomingScene};
    for (int i = 0; i < 2; i++) {
      if (_pictures[i] && waits[i]) continue;
      CGImageRelease(_pictures[i]);
      _pictures[i] = [self _apxPicture:both[i]];
    }
    CGContextSaveGState(c);
    CGContextTranslateCTM(c, 0, size.height);
    CGContextScaleCTM(c, 1, -1);
    [_transition _apxDraw:c from:_pictures[0] to:_pictures[1] at:MIN(1, _gone / _transition._apxSeconds) size:size];
    CGContextRestoreGState(c);
    return;
  }
  if (!_scene) return;
  _nodes = ApxSKDrawScene(_scene, c, size, _allowsTransparency);
  NSMutableArray *says = [NSMutableArray new];
  if (_showsNodeCount) [says addObject:[NSString stringWithFormat:@"nodes:%d", _nodes]];
  if (_showsDrawCount) [says addObject:[NSString stringWithFormat:@"draws:%d", _nodes]];
  if (_showsQuadCount) [says addObject:[NSString stringWithFormat:@"quads:%d", _nodes]];
  if (_showsFPS) [says addObject:[NSString stringWithFormat:@"%d.0 fps", _fps]];
  ApxSKDrawOver(_scene, c, size, _showsPhysics, _showsFields, says);
}
- (SKTexture *)textureFromNode:(SKNode *)node {
  CGRect r = [node isKindOfClass:SKScene.class] ? node.frame : [node calculateAccumulatedFrame];
  CGT own = ApxSKLocal(node);
  if (!(own.a * own.d - own.b * own.c)) return nil;
  return [self textureFromNode:node crop:CGRectApplyAffineTransform(r, CGAffineTransformInvert(own))];
}
- (SKTexture *)textureFromNode:(SKNode *)node crop:(CGRect)crop {
  CGFloat scale = UIScreen.mainScreen.scale;
  CGRect r = CGRectStandardize(crop);
  CGT own = ApxSKLocal(node);
  if (!node || !(own.a * own.d - own.b * own.c)) return nil;
  CGImageRef image = ApxSKPicture(r, &scale, ^(CGContextRef c) {
    ApxSKWithLights(node, ^{
      if ([node isKindOfClass:SKScene.class]) {
        CGContextSetFillColorWithColor(c, ((SKScene *)node).backgroundColor.CGColor);
        CGContextFillRect(c, r);
        ApxSKDrawChildren(node, c, 1);
        return;
      }
      CGContextConcatCTM(c, CGAffineTransformInvert(own));
      ApxSKDrawNodes(@[node], c, 1);
    });
  });
  if (!image) return nil;
  SKTexture *t = [SKTexture textureWithImage:[UIImage imageWithCGImage:image scale:scale orientation:UIImageOrientationUp]];
  CGImageRelease(image);
  return t;
}
- (CGPoint)convertPoint:(CGPoint)p fromScene:(SKScene *)scene { return CGPointApplyAffineTransform(p, [scene _apxToView:self.bounds.size]); }
- (CGPoint)convertPoint:(CGPoint)p toScene:(SKScene *)scene {
  CGT t = [scene _apxToView:self.bounds.size];
  return t.a * t.d - t.b * t.c ? CGPointApplyAffineTransform(p, CGAffineTransformInvert(t)) : p;
}

// ---- Touches: a finger belongs to the node that it came down on ----
- (void)_apxTell:(NSSet<UITouch *> *)touches event:(UIEvent *)event phase:(int)phase {
  NSMapTable<SKNode *, NSMutableSet *> *of = [NSMapTable strongToStrongObjectsMapTable];
  for (UITouch *t in touches) {
    if (phase == 0 && _scene && !_transition) [_touches setObject:[_scene _apxTouched:[_scene convertPointFromView:[t locationInView:self]] in:_scene] forKey:t];
    SKNode *n = [_touches objectForKey:t];
    if (!n) continue;
    NSMutableSet *set = [of objectForKey:n];
    if (!set) [of setObject:set = [NSMutableSet new] forKey:n];
    [set addObject:t];
  }
  for (SKNode *n in of.keyEnumerator.allObjects) {
    NSSet *set = [of objectForKey:n];
    if (n == _scene && !_scene.userInteractionEnabled) continue;
    if (phase == 0) [n touchesBegan:set withEvent:event];
    else if (phase == 1) [n touchesMoved:set withEvent:event];
    else if (phase == 2) [n touchesEnded:set withEvent:event];
    else [n touchesCancelled:set withEvent:event];
  }
  if (phase > 1) for (UITouch *t in touches) [_touches removeObjectForKey:t];
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxTell:touches event:event phase:0]; }
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxTell:touches event:event phase:1]; }
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxTell:touches event:event phase:2]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxTell:touches event:event phase:3]; }
@end

// ---- From one scene to the next ----
typedef NS_ENUM(NSInteger, ApxPassing) { ApxCrossFade, ApxFade, ApxPush, ApxMoveIn, ApxReveal, ApxDoorsOpen, ApxDoorsClose, ApxDoorway, ApxFlip, ApxFiltered };
@implementation SKTransition {
  ApxPassing _kind;
  SKTransitionDirection _way;
  BOOL _upright;
  UIColor *_color;
  CIFilter *_filter;
}
- (instancetype)init {
  if ((self = [super init])) _pausesIncomingScene = _pausesOutgoingScene = YES;
  return self;
}
- (id)copyWithZone:(NSZone *)zone {
  SKTransition *t = [SKTransition new];
  t->_kind = _kind, t->_way = _way, t->_upright = _upright, t->_color = _color, t->_filter = [_filter copy], t->__apxSeconds = __apxSeconds;
  t.pausesIncomingScene = _pausesIncomingScene, t.pausesOutgoingScene = _pausesOutgoingScene;
  return t;
}
static SKTransition *pass(ApxPassing kind, double sec, SKTransitionDirection way, BOOL upright) {
  SKTransition *t = [SKTransition new];
  t->_kind = kind, t->_way = way, t->_upright = upright, t->__apxSeconds = isfinite(sec) ? sec : 0;
  return t;
}
+ (SKTransition *)crossFadeWithDuration:(NSTimeInterval)s { return pass(ApxCrossFade, s, 0, NO); }
+ (SKTransition *)fadeWithDuration:(NSTimeInterval)s { return [self fadeWithColor:UIColor.blackColor duration:s]; }
+ (SKTransition *)fadeWithColor:(UIColor *)color duration:(NSTimeInterval)s {
  SKTransition *t = pass(ApxFade, s, 0, NO);
  t->_color = color;
  return t;
}
+ (SKTransition *)pushWithDirection:(SKTransitionDirection)way duration:(NSTimeInterval)s { return pass(ApxPush, s, way, NO); }
+ (SKTransition *)moveInWithDirection:(SKTransitionDirection)way duration:(NSTimeInterval)s { return pass(ApxMoveIn, s, way, NO); }
+ (SKTransition *)revealWithDirection:(SKTransitionDirection)way duration:(NSTimeInterval)s { return pass(ApxReveal, s, way, NO); }
+ (SKTransition *)doorsOpenHorizontalWithDuration:(NSTimeInterval)s { return pass(ApxDoorsOpen, s, 0, NO); }
+ (SKTransition *)doorsOpenVerticalWithDuration:(NSTimeInterval)s { return pass(ApxDoorsOpen, s, 0, YES); }
+ (SKTransition *)doorsCloseHorizontalWithDuration:(NSTimeInterval)s { return pass(ApxDoorsClose, s, 0, NO); }
+ (SKTransition *)doorsCloseVerticalWithDuration:(NSTimeInterval)s { return pass(ApxDoorsClose, s, 0, YES); }
+ (SKTransition *)doorwayWithDuration:(NSTimeInterval)s { return pass(ApxDoorway, s, 0, NO); }
+ (SKTransition *)flipHorizontalWithDuration:(NSTimeInterval)s { return pass(ApxFlip, s, 0, NO); }
+ (SKTransition *)flipVerticalWithDuration:(NSTimeInterval)s { return pass(ApxFlip, s, 0, YES); }
+ (SKTransition *)transitionWithCIFilter:(CIFilter *)filter duration:(NSTimeInterval)s {
  SKTransition *t = pass(ApxFiltered, s, 0, NO);
  t->_filter = filter;
  return t;
}
static void half(CGContextRef c, CGImageRef image, CGRect part, CGRect whole, double dx, double dy) {  // a part of a picture, moved
  CGContextSaveGState(c);
  CGContextTranslateCTM(c, dx, dy);
  CGContextClipToRect(c, part);
  CGContextDrawImage(c, whole, image);
  CGContextRestoreGState(c);
}
- (void)_apxDraw:(CGContextRef)c from:(CGImageRef)old to:(CGImageRef)new at:(double)t size:(CGSize)size {  // y goes up
  CGRect r = {CGPointZero, size};
  double w = size.width, h = size.height, dx = _way == SKTransitionDirectionLeft ? -w : _way == SKTransitionDirectionRight ? w : 0,
         dy = _way == SKTransitionDirectionUp ? h : _way == SKTransitionDirectionDown ? -h : 0;
  switch (_kind) {
    case ApxCrossFade:
      CGContextDrawImage(c, r, old);
      CGContextSetAlpha(c, t);
      CGContextDrawImage(c, r, new);
      break;
    case ApxFade:
      CGContextDrawImage(c, r, t < 0.5 ? old : new);
      CGContextSetAlpha(c, 1 - fabs(2 * t - 1));
      CGContextSetFillColorWithColor(c, _color.CGColor);
      CGContextFillRect(c, r);
      break;
    case ApxPush: case ApxMoveIn:
      CGContextDrawImage(c, _kind == ApxPush ? CGRectOffset(r, dx * t, dy * t) : r, old);
      CGContextDrawImage(c, CGRectOffset(r, dx * (t - 1), dy * (t - 1)), new);
      break;
    case ApxReveal:
      CGContextDrawImage(c, r, new);
      CGContextDrawImage(c, CGRectOffset(r, dx * t, dy * t), old);
      break;
    case ApxDoorsOpen: case ApxDoorsClose: case ApxDoorway: {
      BOOL closes = _kind == ApxDoorsClose;
      CGImageRef doors = closes ? new : old, room = closes ? old : new;
      double k = (closes ? 1 - t : t) / 2, near = _kind == ApxDoorway ? 0.5 + t / 2 : 1;
      CGContextDrawImage(c, CGRectMake(w * (1 - near) / 2, h * (1 - near) / 2, w * near, h * near), room);
      half(c, doors, _upright ? CGRectMake(0, 0, w, h / 2) : CGRectMake(0, 0, w / 2, h), r, _upright ? 0 : -k * w, _upright ? -k * h : 0);
      half(c, doors, _upright ? CGRectMake(0, h / 2, w, h / 2) : CGRectMake(w / 2, 0, w / 2, h), r, _upright ? 0 : k * w, _upright ? k * h : 0);
      break;
    }
    case ApxFlip: {
      double k = fabs(cos(M_PI * t));
      CGContextDrawImage(c, _upright ? CGRectMake(0, h * (1 - k) / 2, w, h * k) : CGRectMake(w * (1 - k) / 2, 0, w * k, h), t < 0.5 ? old : new);
      break;
    }
    case ApxFiltered: {
      static CIContext *context;
      if (!context) context = [CIContext contextWithOptions:nil];
      CGRect all = CGRectMake(0, 0, CGImageGetWidth(new), CGImageGetHeight(new));
      if ([_filter.inputKeys containsObject:kCIInputExtentKey]) [_filter setValue:[CIVector vectorWithCGRect:all] forKey:kCIInputExtentKey];
      [_filter setValue:old ? [CIImage imageWithCGImage:old] : nil forKey:kCIInputImageKey];
      [_filter setValue:new ? [CIImage imageWithCGImage:new] : nil forKey:kCIInputTargetImageKey];
      [_filter setValue:@(t) forKey:kCIInputTimeKey];
      CGImageRef out = _filter.outputImage ? [context createCGImage:_filter.outputImage fromRect:all] : NULL;
      CGContextDrawImage(c, r, out ?: (t < 0.5 ? old : new));
      CGImageRelease(out);
      break;
    }
  }
}
@end
// For SceneKit: over its picture, without a background. y goes up in c.
@implementation SKScene (ApxOver)
- (void)_apxDraw:(CGContextRef)c over:(CGSize)size {
  CGContextSaveGState(c);
  CGContextTranslateCTM(c, 0, size.height), CGContextScaleCTM(c, 1, -1);
  ApxSKDrawScene(self, c, size, YES);
  CGContextRestoreGState(c);
}
@end
