// The part of SCNSceneRenderer that SCNView and SCNRenderer have in common: both have an ApxSCNRender `_r` and tell the size of their picture.
@interface NSObject (ApxSKOverlay)
- (void)_apxStep:(double)dt at:(double)now;
@end
id<MTLDevice> ApxSceneDevice(void);
#define APX_SCENE_RENDERER \
  @synthesize technique = _technique; \
  @synthesize jitteringEnabled = _jitteringEnabled, showsStatistics = _showsStatistics, temporalAntialiasingEnabled = _temporalAntialiasingEnabled, usesReverseZ = _usesReverseZ; \
  - (SCNScene *)scene { return _r->_scene; } \
  - (void)setScene:(SCNScene *)s { if (s != _r->_scene) _r->_scene = s, _r->_ownCamera = nil, _r->_sceneTime = 0, _r->_exposure = NAN; ApxSCNChanged(); } \
  - (void)presentScene:(SCNScene *)s withTransition:(SKTransition *)t incomingPointOfView:(SCNNode *)n completionHandler:(void (^)(void))done { \
    [_r present:s with:(ApxSKPassage *)t eye:n done:done]; \
  } \
  - (SCNNode *)pointOfView { return _r->_pointOfView ?: _r->_scene ? _r.eye : nil; } \
  - (void)setPointOfView:(SCNNode *)n { ApxSCNChanged(), _r->_pointOfView = n; } \
  - (BOOL)autoenablesDefaultLighting { return _r->_defaultLight; } \
  - (void)setAutoenablesDefaultLighting:(BOOL)on { ApxSCNChanged(), _r->_defaultLight = on; } \
  - (SCNDebugOptions)debugOptions { return _r->_debug; } \
  - (void)setDebugOptions:(SCNDebugOptions)o { \
    ApxSCNChanged(), _r->_debug = o; \
  } \
  - (SCNRenderingAPI)renderingAPI { return SCNRenderingAPIMetal; } \
  - (NSTimeInterval)sceneTime { return _r->_sceneTime; } \
  - (void)setSceneTime:(NSTimeInterval)t { ApxSCNChanged(), _r->_sceneTime = t; } \
  - (BOOL)isPlaying { return _r->_playing; } \
  - (void)setPlaying:(BOOL)on { ApxSCNChanged(), _r->_playing = on; } \
  - (BOOL)loops { return _r->_loops; } \
  - (void)setLoops:(BOOL)on { _r->_loops = on; } \
  - (BOOL)prepareObject:(id)object shouldAbortBlock:(BOOL (^)(void))block { if (block && block()) return NO; [_r prepare:object]; return YES; } \
  - (void)prepareObjects:(NSArray *)objects withCompletionHandler:(void (^)(BOOL))done { for (id o in objects) [_r prepare:o]; if (done) done(YES); } \
  - (NSArray<SCNHitTestResult *> *)hitTest:(CGPoint)p options:(NSDictionary<SCNHitTestOption, id> *)options { return [_r hit:p size:self._apxSize options:options]; } \
  - (BOOL)isNodeInsideFrustum:(SCNNode *)n withPointOfView:(SCNNode *)eye { return n && eye && [_r sees:n from:eye size:self._apxSize]; } \
  - (NSArray<SCNNode *> *)nodesInsideFrustumWithPointOfView:(SCNNode *)eye { \
    CGSize size = self._apxSize; \
    if (!eye) return @[]; \
    return [_r->_scene.rootNode childNodesPassingTest:^BOOL(SCNNode *n, BOOL *stop) { return n.geometry && [_r sees:n from:eye size:size]; }]; \
  } \
  - (SCNVector3)projectPoint:(SCNVector3)p { return V3To([_r project:V3From(p) size:self._apxSize]); } \
  - (SCNVector3)unprojectPoint:(SCNVector3)p { return V3To([_r unproject:V3From(p) size:self._apxSize]); } \
  - (id<SCNSceneRendererDelegate>)delegate { return _r->_delegate; } \
  - (void)setDelegate:(id<SCNSceneRendererDelegate>)d { _r->_delegate = d; } \
  - (void)setTechnique:(SCNTechnique *)t { ApxSCNChanged(), _technique = [t copy]; } \
  - (id<MTLRenderCommandEncoder>)currentRenderCommandEncoder { return [_r encoder]; } \
  - (MTLPixelFormat)colorPixelFormat { return MTLPixelFormatRGBA32Float; } /* linear, of the texture that the encoder draws into */ \
  - (MTLPixelFormat)depthPixelFormat { return MTLPixelFormatDepth32Float; } \
  - (MTLPixelFormat)stencilPixelFormat { return MTLPixelFormatInvalid; } \
  - (id<MTLDevice>)device { if (!_device) _device = ApxSceneDevice(); return _device; } \
  - (id<MTLCommandQueue>)commandQueue { if (!_queue) _queue = [self.device newCommandQueue]; return _queue; } \
  - (void *)context { return NULL; } \
  - (SKScene *)overlaySKScene { return _r->_overlay; } \
  - (void)setOverlaySKScene:(SKScene *)s { ApxSCNChanged(), _r->_overlay = s; } \
  - (SCNNode *)audioListener { return _r->_ear; } \
  - (void)setAudioListener:(SCNNode *)n { _r->_ear = n; } \
  - (AVAudioEngine *)audioEngine { static AVAudioEngine *e; if (!e) e = [NSClassFromString(@"AVAudioEngine") new]; return e; } \
  - (AVAudioEnvironmentNode *)audioEnvironmentNode { static AVAudioEnvironmentNode *n; if (!n) n = [NSClassFromString(@"AVAudioEnvironmentNode") new]; return n; } \
  - (MTLRenderPassDescriptor *)currentRenderPassDescriptor { return [_r pass] ?: _pass ?: [NSClassFromString(@"MTLRenderPassDescriptor") renderPassDescriptor]; } \
  - (CGRect)currentViewport { return (CGRect){CGPointZero, self._apxSize}; } \
  - (CGColorSpaceRef)workingColorSpace { static CGColorSpaceRef linear; if (!linear) linear = CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB) ?: CGColorSpaceCreateDeviceRGB(); return linear; }
