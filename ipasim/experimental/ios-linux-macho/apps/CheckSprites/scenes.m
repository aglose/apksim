// Scenes in their view: the order of a frame, scale, camera, touches and what leads from one to the next.
#import "Check.h"

@interface Stagehand : SKScene
@property(strong) NSMutableArray<NSString *> *said;
@property BOOL quiet;
@property CGPoint touched;
@end
@implementation Stagehand
- (void)sceneDidLoad { self.said = [@[@"load"] mutableCopy]; }
- (void)say:(NSString *)s { if (!self.quiet) [self.said addObject:s]; }
- (void)didMoveToView:(SKView *)v { [self say:v ? @"to" : @"?"]; }
- (void)willMoveFromView:(SKView *)v { [self.said addObject:@"from"]; }
- (void)didChangeSize:(CGSize)s { [self.said addObject:@"size"]; }
- (void)update:(NSTimeInterval)t { [self say:@"update"]; }
- (void)didEvaluateActions { [self say:@"actions"]; }
- (void)didSimulatePhysics { [self say:@"physics"]; }
- (void)didApplyConstraints { [self say:@"constraints"]; }
- (void)didFinishUpdate { [self say:@"finish"], self.quiet = YES; }
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { self.touched = [touches.anyObject locationInNode:self], [self.said addObject:@"down"]; }
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self.said addObject:@"up"]; }
@end
@interface Button : SKSpriteNode
@property int taps;
@property CGPoint at;
@end
@implementation Button
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { self.at = [touches.anyObject locationInNode:self]; }
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { self.taps++; }
@end
@interface Helper : NSObject <SKSceneDelegate>
@property int updates;
@end
@implementation Helper
- (void)update:(NSTimeInterval)t forScene:(SKScene *)s { self.updates++; }
@end

static void please(CGPoint p) {
  CGPoint w = [stage convertPoint:p toView:nil];
  CGFloat k = UIScreen.mainScreen.scale;  // a tap is told in pixels
  NSLog(@"PLEASE tap %.0f %.0f", w.x * k, w.y * k);
}

void scenes(void) {
  Stagehand *s = [Stagehand sceneWithSize:CGSizeMake(100, 50)];
  s.backgroundColor = UIColor.blueColor;
  [stage presentScene:s];
  NEED(waits(^{ return s.quiet; }));
  CHECK([s.said isEqual:(@[@"load", @"to", @"update", @"actions", @"physics", @"constraints", @"finish"])]);
  CHECK(stage.scene == s && s.view == stage);

  // 100 by 50 in 200 by 200
  CGPoint p = [s convertPointToView:CGPointMake(100, 50)];
  NEAR(p.x, 200, 1e-6), NEAR(p.y, 0, 1e-6);
  s.scaleMode = SKSceneScaleModeAspectFit;
  p = [s convertPointToView:CGPointMake(100, 50)];
  NEAR(p.x, 200, 1e-6), NEAR(p.y, 50, 1e-6);
  p = [s convertPointFromView:CGPointMake(0, 150)];
  NEAR(p.x, 0, 1e-6), NEAR(p.y, 0, 1e-6);
  __block int turns = 0;
  waits(^{ return (BOOL)(++turns > 20); });
  UIImage *i = seen(stage);
  CHECK(alike(dot(i, 100, 20), UIColor.blackColor) && alike(dot(i, 100, 100), UIColor.blueColor));
  s.scaleMode = SKSceneScaleModeAspectFill;
  p = [s convertPointToView:CGPointMake(50, 50)];
  NEAR(p.x, 100, 1e-6), NEAR(p.y, 0, 1e-6);
  s.scaleMode = SKSceneScaleModeResizeFill;
  CHECK(CGSizeEqualToSize(s.size, CGSizeMake(200, 200)) && [s.said containsObject:@"size"]);
  s.anchorPoint = CGPointMake(.5, .5);
  p = [s convertPointToView:CGPointZero];
  NEAR(p.x, 100, 1e-6), NEAR(p.y, 100, 1e-6);
  s.anchorPoint = CGPointZero;

  // A camera that is half as near, with a sign on it
  SKCameraNode *camera = [SKCameraNode node];
  [s addChild:camera];
  camera.position = CGPointMake(300, 0), camera.xScale = camera.yScale = 2;
  s.camera = camera;
  p = [s convertPointToView:CGPointMake(300, 0)];
  NEAR(p.x, 100, 1e-6), NEAR(p.y, 100, 1e-6);
  p = [s convertPointToView:CGPointMake(400, 100)];
  NEAR(p.x, 150, 1e-6), NEAR(p.y, 50, 1e-6);
  SKSpriteNode *near = [SKSpriteNode spriteNodeWithColor:UIColor.redColor size:CGSizeMake(20, 20)], *away = [near copy];
  near.position = CGPointMake(300, 100), away.position = CGPointMake(0, 0);
  [s addChild:near], [s addChild:away];
  CHECK([camera containsNode:near] && ![camera containsNode:away] && camera.containedNodeSet.count == 1);
  NEED(waits(^{ return alike(dot(seen(stage), 100, 50), UIColor.redColor); }));
  s.camera = nil;

  // Fingers: on a button, on the scene beside it, on a node that takes none
  Button *button = [Button spriteNodeWithColor:UIColor.greenColor size:CGSizeMake(40, 40)];
  button.position = CGPointMake(50, 150), button.userInteractionEnabled = YES;
  [s addChild:button];
  please(CGPointMake(55, 45));
  NEED(waits(^{ return (BOOL)(button.taps == 1); }));
  NEAR(button.at.x, 5, 1), NEAR(button.at.y, 5, 1);
  CHECK(![s.said containsObject:@"down"]);
  please(CGPointMake(150, 40));
  NEED(waits(^{ return [s.said containsObject:@"up"]; }));
  NEAR(s.touched.x, 150, 1), NEAR(s.touched.y, 160, 1);
  Helper *helper = [Helper new];
  s.delegate = helper;
  NEED(waits(^{ return (BOOL)(helper.updates > 2); }));
  s.paused = YES;
  int had = helper.updates;
  turns = 0;
  waits(^{ return (BOOL)(++turns > 20); });
  CHECK(helper.updates == had);
  s.paused = NO;

  // From blue to red
  Stagehand *next = [Stagehand sceneWithSize:CGSizeMake(200, 200)];
  next.backgroundColor = UIColor.redColor;
  [s removeAllChildren];
  SKTransition *fade = [SKTransition crossFadeWithDuration:.6];
  CHECK(fade.pausesIncomingScene && fade.pausesOutgoingScene);
  [stage presentScene:next transition:fade];
  CHECK(stage.scene == next && ![s.said containsObject:@"from"] && [next.said containsObject:@"to"]);
  __block BOOL between = NO;
  NEED(waits(^{
    CGFloat c[4];
    [dot(seen(stage), 100, 100) getRed:c green:c + 1 blue:c + 2 alpha:c + 3];
    between |= c[0] > .2 && c[0] < .8 && fabs(c[0] + c[2] - 1) < .05;
    return [s.said containsObject:@"from"];
  }));
  CHECK(between && !s.view && next.view == stage);
  NEED(waits(^{ return next.quiet; }));
  NSArray<SKTransition *> *rest = @[[SKTransition pushWithDirection:SKTransitionDirectionLeft duration:.1], [SKTransition doorsOpenHorizontalWithDuration:.1], [SKTransition doorwayWithDuration:.1],
    [SKTransition flipVerticalWithDuration:.1], [SKTransition fadeWithColor:UIColor.whiteColor duration:.1], [SKTransition revealWithDirection:SKTransitionDirectionDown duration:.1],
    [SKTransition transitionWithCIFilter:[CIFilter filterWithName:@"CIDissolveTransition"] duration:.1]];
  for (SKTransition *t in rest) {
    SKScene *old = stage.scene, *new = [SKScene sceneWithSize:CGSizeMake(200, 200)];
    new.backgroundColor = UIColor.greenColor;
    [stage presentScene:new transition:t];
    NEED(waits(^{ return (BOOL)(old.view == nil); }));
  }
  NEED(waits(^{ return alike(dot(seen(stage), 100, 100), UIColor.greenColor); }));
  [stage presentScene:nil];
  SAME(stage.scene, nil);
}
