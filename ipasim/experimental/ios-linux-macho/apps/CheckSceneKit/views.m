// The view, what it tells its delegate, and pictures into textures.
#import "Check.h"
#import <Metal/Metal.h>

@interface Teller : NSObject <SCNSceneRendererDelegate>
@property(nonatomic, strong) NSMutableArray<NSString *> *said;
@end
@implementation Teller
- (instancetype)init { if ((self = [super init])) _said = [NSMutableArray new]; return self; }
- (void)renderer:(id<SCNSceneRenderer>)r updateAtTime:(NSTimeInterval)t { [_said addObject:@"update"]; }
- (void)renderer:(id<SCNSceneRenderer>)r didApplyAnimationsAtTime:(NSTimeInterval)t { [_said addObject:@"animations"]; }
- (void)renderer:(id<SCNSceneRenderer>)r didSimulatePhysicsAtTime:(NSTimeInterval)t { [_said addObject:@"physics"]; }
- (void)renderer:(id<SCNSceneRenderer>)r didApplyConstraintsAtTime:(NSTimeInterval)t { [_said addObject:@"constraints"]; }
- (void)renderer:(id<SCNSceneRenderer>)r willRenderScene:(SCNScene *)s atTime:(NSTimeInterval)t { [_said addObject:@"will"]; }
- (void)renderer:(id<SCNSceneRenderer>)r didRenderScene:(SCNScene *)s atTime:(NSTimeInterval)t { [_said addObject:@"did"]; }
@end
static void view(void) {
  SCNNode *eye;
  SCNScene *s = flat(&eye);
  SCNNode *n = plain([SCNBox boxWithWidth:4 height:4 length:4 chamferRadius:0], UIColor.redColor);
  n.position = SCNVector3Make(1, 0, 0);
  [s.rootNode addChildNode:n];
  Teller *d = [Teller new];
  stage.backgroundColor = UIColor.blackColor, stage.delegate = d, stage.scene = s, stage.antialiasingMode = SCNAntialiasingModeMultisampling4X;
  CHECK(waits(^BOOL { return d.said.count >= 6; }));
  if (d.said.count >= 6) SAME([d.said subarrayWithRange:NSMakeRange(0, 6)], (@[@"update", @"animations", @"physics", @"constraints", @"will", @"did"]));
  UIImage *p = stage.snapshot;
  saved(p, @"view");
  DOT(p, 120, 100, UIColor.redColor), DOT(p, 40, 100, UIColor.blackColor);
  SAME(stage.pointOfView, eye);
  AT([stage projectPoint:SCNVector3Make(1, 2, 0)], 120, 60, v_.z, .01);
  SCNVector3 at = [stage projectPoint:SCNVector3Make(1, 2, 0)];
  CHECK(at.z > 0 && at.z < 1);
  AT([stage unprojectPoint:at], 1, 2, 0, .01);
  NSArray<SCNHitTestResult *> *hits = [stage hitTest:CGPointMake(120, 100) options:nil];
  NEED(hits.count == 1);
  SAME(hits[0].node, n);
  AT(hits[0].worldCoordinates, 1, 0, 2, .01);
  CHECK([stage hitTest:CGPointMake(20, 20) options:nil].count == 0);
  CHECK([stage isNodeInsideFrustum:n withPointOfView:eye]);
  n.position = SCNVector3Make(50, 0, 0);
  CHECK(![stage isNodeInsideFrustum:n withPointOfView:eye]);
  n.position = SCNVector3Zero;
  // it stands still when nothing moves, and draws again after a change
  waits(^BOOL { return !stage.isPlaying; });
  __block NSUInteger count = 0;
  for (int i = 0; i < 20; i++) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
  count = d.said.count;
  for (int i = 0; i < 20; i++) [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:[NSDate dateWithTimeIntervalSinceNow:.01]];
  CHECK(d.said.count <= count + 6);
  count = d.said.count;
  n.scale = SCNVector3Make(.5, .5, .5);
  CHECK(waits(^BOOL { return d.said.count > count; }));
  DOT(stage.snapshot, 135, 100, UIColor.blackColor);
  // 2D over 3D
  SKScene *over = [SKScene sceneWithSize:CGSizeMake(200, 200)];
  SKSpriteNode *badge = [SKSpriteNode spriteNodeWithColor:UIColor.greenColor size:CGSizeMake(40, 40)];
  badge.position = CGPointMake(20, 180);
  [over addChild:badge];
  over.backgroundColor = UIColor.clearColor;
  stage.overlaySKScene = over;
  p = stage.snapshot;
  DOT(p, 20, 20, UIColor.greenColor), DOT(p, 100, 100, UIColor.redColor);
  stage.overlaySKScene = nil;
  // a scene of sprites on a box
  over.backgroundColor = UIColor.blueColor;
  n.geometry.firstMaterial.diffuse.contents = over, n.scale = SCNVector3Make(1, 1, 1);
  p = taken(s, 0);
  saved(p, @"sprites");
  DOT(p, 120, 120, UIColor.blueColor), DOT(p, 64, 64, UIColor.greenColor);
  stage.allowsCameraControl = YES;
  CHECK(stage.defaultCameraController != nil && stage.gestureRecognizers.count > 0);
  [stage.defaultCameraController rotateByX:30 Y:0];
  stage.allowsCameraControl = NO;
  stage.scene = nil, stage.delegate = nil;
}
static void texture(void) {
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  NEED(device != nil);
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:100 height:50 mipmapped:NO];
  d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
  id<MTLTexture> t = [device newTextureWithDescriptor:d];
  id<MTLCommandBuffer> b = [[device newCommandQueue] commandBuffer];
  MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
  pass.colorAttachments[0].texture = t, pass.colorAttachments[0].loadAction = MTLLoadActionClear, pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1), pass.colorAttachments[0].storeAction = MTLStoreActionStore;
  SCNScene *s = flat(NULL);
  [s.rootNode addChildNode:plain([SCNBox boxWithWidth:4 height:4 length:4 chamferRadius:0], UIColor.redColor)];
  SCNRenderer *r = [SCNRenderer rendererWithDevice:device options:nil];
  r.scene = s;
  [r renderAtTime:0 viewport:CGRectMake(0, 0, 100, 50) commandBuffer:b passDescriptor:pass];
  [b commit], [b waitUntilCompleted];
  uint8_t p[4] = {0}, q[4] = {0};
  [t getBytes:p bytesPerRow:4 fromRegion:MTLRegionMake2D(50, 25, 1, 1) mipmapLevel:0];
  [t getBytes:q bytesPerRow:4 fromRegion:MTLRegionMake2D(5, 25, 1, 1) mipmapLevel:0];
  CHECK(p[0] < 5 && p[1] < 5 && p[2] > 250 && q[0] > 250 && q[2] < 5);
}
// A view asks for its scene as soon as it has a frame or a color, which is before its own beginning is over.
@interface Early : SCNView
@end
@implementation Early
- (void)setBackgroundColor:(UIColor *)c { [super setBackgroundColor:c], self.autoenablesDefaultLighting = self.scene == nil; }
- (void)setTag:(NSInteger)tag { [super setTag:tag], self.playing = self.pointOfView != nil; }
@end
static void early(void) {
  Early *v = [[Early alloc] initWithFrame:CGRectMake(0, 0, 40, 40)];
  v.backgroundColor = UIColor.greenColor, v.tag = 5;
  NSError *e = nil;
  NSData *d = [NSKeyedArchiver archivedDataWithRootObject:v requiringSecureCoding:NO error:&e];
  NSKeyedUnarchiver *u = [[NSKeyedUnarchiver alloc] initForReadingFromData:d error:&e];
  u.requiresSecureCoding = NO;
  Early *again = [u decodeObjectForKey:NSKeyedArchiveRootObjectKey];
  NEED([again isKindOfClass:Early.class]);
  CHECK(again.tag == 5 && again.preferredFramesPerSecond == 60);
  DOT(again.snapshot, 20, 20, UIColor.greenColor);
}
void views(void) { view(), texture(), early(); }
