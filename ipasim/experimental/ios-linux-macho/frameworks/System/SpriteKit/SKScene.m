// The top of a tree of nodes, and what happens in it in each frame.
#import "SpriteKit_Private.h"

@implementation SKScene {
  __weak SKView *_view;
  SKPhysicsWorld *_physicsWorld;
  AVAudioEngine *_audioEngine;
  AVAudioEnvironmentNode *_room;
  NSHashTable<SKAudioNode *> *_sounds;
  double _clock;
}
@synthesize view = _view, physicsWorld = _physicsWorld;
+ (NSArray *)_apxKeys { return [@[@"size", @"scaleMode", @"anchorPoint", @"backgroundColor"] arrayByAddingObjectsFromArray:[super _apxKeys]]; }
+ (instancetype)sceneWithSize:(CGSize)size { return [[self alloc] initWithSize:size]; }
- (void)_apxBegin {
  _backgroundColor = [UIColor colorWithRed:0.15 green:0.15 blue:0.15 alpha:1];
  _physicsWorld = [SKPhysicsWorld new];
  _physicsWorld.scene = self;
  self.userInteractionEnabled = YES;
}
- (instancetype)initWithSize:(CGSize)size {
  if ((self = [super init])) {
    [self _apxBegin];
    _size = size;
    [self sceneDidLoad];
  }
  return self;
}
- (instancetype)init { return [self initWithSize:CGSizeMake(1, 1)]; }
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) {
    SKPhysicsWorld *world = [coder decodeObjectOfClass:SKPhysicsWorld.class forKey:@"physicsWorld"];
    if (world) _physicsWorld = world, world.scene = self;
    [self sceneDidLoad];
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)coder {
  [super encodeWithCoder:coder];
  [coder encodeObject:_physicsWorld forKey:@"physicsWorld"];
}
- (UIResponder *)nextResponder { return _view.nextResponder; }  // the view hands the touches to the scene
- (void)_apxView:(SKView *)view { _view = view; }
- (AVAudioEngine *)audioEngine { return _audioEngine ?: (_audioEngine = [AVAudioEngine new]); }
- (AVAudioEnvironmentNode *)_apxRoom {
  if (_room) return _room;
  _room = [AVAudioEnvironmentNode new], _room.reverbParameters.enable = YES;
  [self.audioEngine attachNode:_room];
  [_audioEngine connect:_room to:_audioEngine.mainMixerNode format:nil];
  return _room;
}
- (NSHashTable *)_apxSounds { return _sounds ?: (_sounds = [NSHashTable weakObjectsHashTable]); }
- (void)setBackgroundColor:(UIColor *)c { _backgroundColor = c, CHANGED(); }
- (void)setAnchorPoint:(CGPoint)p { _anchorPoint = p, CHANGED(); }
- (void)setScaleMode:(SKSceneScaleMode)m {
  _scaleMode = m;
  CHANGED();
  if (m == SKSceneScaleModeResizeFill && _view && !CGSizeEqualToSize(_view.bounds.size, CGSizeZero)) self.size = _view.bounds.size;
}
- (void)setCamera:(SKCameraNode *)c { _camera = c, CHANGED(); }
- (void)setSize:(CGSize)size {
  if (CGSizeEqualToSize(size, _size)) return;
  CGSize old = _size;
  _size = size;
  CHANGED();
  [self didChangeSize:old];
}
- (CGRect)frame { return CGRectMake(-_size.width * _anchorPoint.x, -_size.height * _anchorPoint.y, _size.width, _size.height); }

// What an app says in a class of its own.
- (void)sceneDidLoad {}
- (void)didChangeSize:(CGSize)old {}
- (void)willMoveFromView:(SKView *)view {}
- (void)didMoveToView:(SKView *)view {}
- (void)update:(NSTimeInterval)now {}
- (void)didEvaluateActions {}
- (void)didSimulatePhysics {}
- (void)didApplyConstraints {}
- (void)didFinishUpdate {}

// ---- Scene and view ----
- (CGRect)_apxPart:(CGSize)view {
  if (_scaleMode != SKSceneScaleModeAspectFit || !(_size.width > 0) || !(_size.height > 0)) return (CGRect){CGPointZero, view};
  double k = MIN(view.width / _size.width, view.height / _size.height), w = _size.width * k, h = _size.height * k;
  return CGRectMake((view.width - w) / 2, (view.height - h) / 2, w, h);
}
- (CGT)_apxToView:(CGSize)view {
  if (!(_size.width > 0) || !(_size.height > 0)) return CGAffineTransformIdentity;
  double sx = view.width / _size.width, sy = view.height / _size.height;
  if (_scaleMode == SKSceneScaleModeAspectFill) sx = sy = MAX(sx, sy);
  else if (_scaleMode == SKSceneScaleModeAspectFit) sx = sy = MIN(sx, sy);
  // The camera's place comes to the middle, whatever the anchor says.
  CGT t = CGAffineTransformMakeTranslation((_anchorPoint.x - 0.5) * _size.width, (_anchorPoint.y - 0.5) * _size.height);
  SKCameraNode *camera = _camera;
  if (camera && camera.scene == self) {
    CGT c = ApxSKToScene(camera);
    if (c.a * c.d - c.b * c.c) t = CGAffineTransformInvert(c);
  }
  return CGAffineTransformConcat(t, CGAffineTransformMake(sx, 0, 0, -sy, view.width / 2, view.height / 2));
}
- (CGPoint)convertPointFromView:(CGPoint)p {
  CGT t = _view ? [self _apxToView:_view.bounds.size] : CGAffineTransformIdentity;
  return t.a * t.d - t.b * t.c ? CGPointApplyAffineTransform(p, CGAffineTransformInvert(t)) : p;
}
- (CGPoint)convertPointToView:(CGPoint)p { return _view ? CGPointApplyAffineTransform(p, [self _apxToView:_view.bounds.size]) : p; }

// ---- One frame, in the documented order ----
static void limit(SKNode *n) {
  if (n.constraints.count) for (SKConstraint *c in n.constraints) [c _apxApplyTo:n];
  for (SKNode *k in n.children) limit(k);
}
#define TELL(method, delegated) \
  if ([d respondsToSelector:@selector(delegated:)]) [d delegated:self]; \
  else [self method]
- (double)_apxClock { return _clock; }
- (void)_apxStep:(double)dt at:(double)now {
  if (self.paused) return;
  _clock += dt;
  id<SKSceneDelegate> d = _delegate;
  if ([d respondsToSelector:@selector(update:forScene:)]) [d update:now forScene:self];
  else [self update:now];
  [self _apxAct:dt];
  TELL(didEvaluateActions, didEvaluateActionsForScene);
  if (!self.paused) [_physicsWorld _apxSimulate:dt * self.speed];
  TELL(didSimulatePhysics, didSimulatePhysicsForScene);
  limit(self);
  TELL(didApplyConstraints, didApplyConstraintsForScene);
  [self _apxFrame:dt];
  if (_sounds.count) for (SKAudioNode *n in _sounds.allObjects) if (n.scene != self) [_sounds removeObject:n], [n _apxLeave:_audioEngine];
  TELL(didFinishUpdate, didFinishUpdateForScene);
}
@end
