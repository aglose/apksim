// A scene: its tree of nodes and what surrounds it.
#import "SceneKit_Private.h"

@implementation SCNScene {
  NSMutableDictionary<NSString *, id> *_attributes;
  NSMutableArray<SCNNode *> *_loose;  // one for each particle system without a node of the app
}
+ (instancetype)scene { return [self new]; }
- (instancetype)init {
  if ((self = [super init])) {
    _rootNode = [SCNNode node], _rootNode->_apxScene = self;
    _background = [SCNMaterialProperty new], _lightingEnvironment = [SCNMaterialProperty new];
    _physicsWorld = [[SCNPhysicsWorld alloc] _apxInitWithScene:self];
    _fogColor = UIColor.whiteColor, _attributes = [NSMutableDictionary new], _loose = [NSMutableArray new];
    _screenSpaceReflectionSampleCount = 64, _screenSpaceReflectionMaximumDistance = 1000, _screenSpaceReflectionStride = 8;
  }
  return self;
}
+ (instancetype)sceneNamed:(NSString *)name { return [self sceneNamed:name inDirectory:nil options:nil]; }
+ (instancetype)sceneNamed:(NSString *)name inDirectory:(NSString *)directory options:(NSDictionary *)options {
  if (!name.length) return nil;
  NSString *place = directory.length ? [directory stringByAppendingPathComponent:name] : name;
  NSBundle *b = NSBundle.mainBundle;
  for (NSString *end in place.pathExtension.length ? @[@""] : @[@"scn", @"dae", @"obj", @"usdz"]) {
    NSString *path = [b.resourcePath stringByAppendingPathComponent:end.length ? [place stringByAppendingPathExtension:end] : place];
    if (![NSFileManager.defaultManager fileExistsAtPath:path]) continue;
    NSError *error = nil;
    SCNScene *s = [self sceneWithURL:[NSURL fileURLWithPath:path] options:options error:&error];
    if (!s) NSLog(@"SCNScene: %@ was not read: %@", name, error.localizedDescription);
    return s;
  }
  return nil;
}
+ (instancetype)sceneWithURL:(NSURL *)url options:(NSDictionary *)options error:(NSError **)error {
  SCNSceneSource *source = [SCNSceneSource sceneSourceWithURL:url options:options];
  if (source) return [source sceneWithOptions:options error:error];
  if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadNoSuchFileError userInfo:url ? @{NSURLErrorKey : url} : nil];
  return nil;
}
- (void)setPaused:(BOOL)on { ApxSCNChanged(), _paused = on; }
- (void)setFogColor:(id)v { ApxSCNChanged(), _fogColor = v; }
APX_SHOWN(CGFloat, fogStartDistance, setFogStartDistance) APX_SHOWN(CGFloat, fogEndDistance, setFogEndDistance) APX_SHOWN(CGFloat, fogDensityExponent, setFogDensityExponent)
APX_SHOWN(BOOL, wantsScreenSpaceReflection, setWantsScreenSpaceReflection) APX_SHOWN(NSInteger, screenSpaceReflectionSampleCount, setScreenSpaceReflectionSampleCount)
APX_SHOWN(CGFloat, screenSpaceReflectionMaximumDistance, setScreenSpaceReflectionMaximumDistance) APX_SHOWN(CGFloat, screenSpaceReflectionStride, setScreenSpaceReflectionStride)
- (id)attributeForKey:(NSString *)key { return key ? _attributes[key] : nil; }
- (void)setAttribute:(id)v forKey:(NSString *)key { if (key) _attributes[key] = v; }

// ---- Particles ----
- (void)addParticleSystem:(SCNParticleSystem *)system withTransform:(SCNMatrix4)transform {
  if (!system) return;
  SCNNode *n = [SCNNode node];
  n.transform = transform, n.name = @"particles";
  [n addParticleSystem:system], [_loose addObject:n];
}
- (NSArray<SCNParticleSystem *> *)particleSystems {
  NSMutableArray *a = [NSMutableArray new];
  for (SCNNode *n in _loose) [a addObjectsFromArray:n.particleSystems];
  return a.count ? a : nil;
}
- (void)removeParticleSystem:(SCNParticleSystem *)system {
  for (SCNNode *n in [_loose copy]) if ([n.particleSystems containsObject:system]) [_loose removeObjectIdenticalTo:n];
  ApxSCNChanged();
}
- (void)removeAllParticleSystems { [_loose removeAllObjects], ApxSCNChanged(); }
- (void)_apxAddParticlesTo:(NSMutableArray *)list { [list addObjectsFromArray:_loose]; }

// ---- Archives ----
+ (BOOL)supportsSecureCoding { return YES; }
static NSArray *coded(void) { return @[@"paused", @"fogStartDistance", @"fogEndDistance", @"fogDensityExponent", @"fogColor"]; }
- (instancetype)initWithCoder:(NSCoder *)c {
  if ((self = [self init])) {
    SCNNode *root = [c decodeObjectOfClass:SCNNode.class forKey:@"rootNode"];
    if (!root) return nil;
    _rootNode->_apxScene = nil, _rootNode = root, root->_apxScene = self;
    for (NSString *k in coded()) {
      id v = [c containsValueForKey:k] ? [c decodeObjectOfClasses:ApxSCNClasses() forKey:k] : nil;
      if (v) @try { [self setValue:v forKey:k]; } @catch (NSException *e) {}
    }
    _background = [c decodeObjectOfClass:SCNMaterialProperty.class forKey:@"background"] ?: _background;
    _lightingEnvironment = [c decodeObjectOfClass:SCNMaterialProperty.class forKey:@"lightingEnvironment"] ?: _lightingEnvironment;
    if ([c containsValueForKey:@"gravity"]) {
      NSData *g = [c decodeObjectOfClass:NSData.class forKey:@"gravity"];
      if (g.length == sizeof(SCNVector3)) _physicsWorld.gravity = *(const SCNVector3 *)g.bytes;
      _physicsWorld.speed = [c decodeDoubleForKey:@"speed"];
    }
  }
  return self;
}
- (void)encodeWithCoder:(NSCoder *)c {
  [c encodeObject:_rootNode forKey:@"rootNode"];
  for (NSString *k in coded()) [c encodeObject:[self valueForKey:k] forKey:k];
  if (_background->_apxSet) [c encodeObject:_background forKey:@"background"];
  if (_lightingEnvironment->_apxSet) [c encodeObject:_lightingEnvironment forKey:@"lightingEnvironment"];
  SCNVector3 g = _physicsWorld.gravity;
  [c encodeObject:[NSData dataWithBytes:&g length:sizeof g] forKey:@"gravity"], [c encodeDouble:_physicsWorld.speed forKey:@"speed"];
}
// The file is an archive of the scene that this framework can read again. Pictures are in it, and need no files beside it.
- (BOOL)writeToURL:(NSURL *)url options:(NSDictionary *)options delegate:(id<SCNSceneExportDelegate>)delegate progressHandler:(SCNSceneExportProgressHandler)progress {
  NSError *error = nil;
  BOOL done = NO, stop = NO;
  if (![url.pathExtension.lowercaseString isEqual:@"scn"]) error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnsupportedSchemeError userInfo:@{NSLocalizedDescriptionKey : @"A scene can only be written as .scn."}];
  else {
    NSData *d = nil;
    @try { d = [NSKeyedArchiver archivedDataWithRootObject:self requiringSecureCoding:NO error:&error]; }
    @catch (NSException *e) { error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteUnknownError userInfo:@{NSLocalizedDescriptionKey : e.reason ?: @""}]; }
    if (d) done = [d writeToURL:url options:NSDataWritingAtomic error:&error];
  }
  if (progress) progress(1, error, &stop);
  return done;
}
@end
