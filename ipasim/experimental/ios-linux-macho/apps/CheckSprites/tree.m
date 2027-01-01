// Nodes and their names, places, copies and archives; actions; constraints; sequences.
#import "Check.h"

static SKNode *named(NSString *name) {
  SKNode *n = [SKNode node];
  n.name = name;
  return n;
}
static NSUInteger count(SKNode *n, NSString *pattern) { return n[pattern].count; }

void tree(void) {
  SKScene *scene = [SKScene sceneWithSize:CGSizeMake(200, 200)];
  SKNode *room = named(@"room"), *box = named(@"box"), *ball = named(@"ball1"), *other = named(@"ball2");
  [scene addChild:room], [room addChild:box], [box addChild:ball], [room addChild:other];
  SAME(ball.scene, scene);
  CHECK([ball inParentHierarchy:room] && ![room inParentHierarchy:ball]);
  SAME([room childNodeWithName:@"box"], box);
  SAME([room childNodeWithName:@"ball1"], nil);
  SAME([room childNodeWithName:@".//ball1"], ball);
  SAME([ball childNodeWithName:@"//room"], room);
  SAME([ball childNodeWithName:@".."], box);
  SAME([scene childNodeWithName:@"room/box/ball1"], ball);
  CHECK(count(scene, @"//ball*") == 2 && count(scene, @"//ball[0-1]") == 1 && count(scene, @"room/*") == 2 && count(scene, @"//SKNode") == 4);
  BOOL threw = NO;
  @try { [ball addChild:room]; } @catch (NSException *e) { threw = YES; }
  CHECK(threw);
  threw = NO;
  @try { [scene addChild:ball]; } @catch (NSException *e) { threw = YES; }
  CHECK(threw);

  room.position = CGPointMake(100, 50), room.zRotation = M_PI_2, box.position = CGPointMake(10, 0), box.xScale = box.yScale = 2, ball.position = CGPointMake(5, 0);
  CGPoint p = [scene convertPoint:CGPointZero fromNode:ball];
  NEAR(p.x, 100, 1e-6), NEAR(p.y, 70, 1e-6);
  p = [ball convertPoint:CGPointMake(100, 72) fromNode:scene];
  NEAR(p.x, 1, 1e-6), NEAR(p.y, 0, 1e-6);
  [ball moveToParent:scene];
  NEAR(ball.position.x, 100, 1e-6), NEAR(ball.position.y, 70, 1e-6), NEAR(ball.zRotation, M_PI_2, 1e-6), NEAR(ball.xScale, 2, 1e-6);

  SKSpriteNode *low = [SKSpriteNode spriteNodeWithColor:UIColor.redColor size:CGSizeMake(40, 20)], *high = [SKSpriteNode spriteNodeWithColor:UIColor.blueColor size:CGSizeMake(10, 10)];
  low.position = high.position = CGPointMake(50, 150);
  high.zPosition = 1;
  [scene addChild:high], [scene addChild:low];
  CHECK(CGRectEqualToRect(low.frame, CGRectMake(30, 140, 40, 20)));
  SAME([scene nodeAtPoint:CGPointMake(50, 150)], high);
  SAME([scene nodeAtPoint:CGPointMake(35, 150)], low);
  SAME([scene nodeAtPoint:CGPointMake(5, 5)], scene);
  CHECK([scene nodesAtPoint:CGPointMake(50, 150)].count == 2 && [low intersectsNode:high] && [low containsPoint:CGPointMake(31, 141)]);
  low.anchorPoint = CGPointZero;
  CHECK(CGRectEqualToRect(low.frame, CGRectMake(50, 150, 40, 20)));
  [low scaleToSize:CGSizeMake(80, 80)];
  NEAR(low.xScale, 2, 1e-6), NEAR(low.yScale, 4, 1e-6);

  SKLabelNode *label = [SKLabelNode labelNodeWithText:@"Points"];
  CHECK(label.fontSize == 32 && label.frame.size.width > 40 && label.frame.size.height > 20);
  NEAR(CGRectGetMidX(label.frame), 0, 1);
  CHECK(label.frame.origin.y < 0 && CGRectGetMaxY(label.frame) > 15);
  label.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft, label.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
  NEAR(label.frame.origin.x, 0, 1e-6), NEAR(CGRectGetMaxY(label.frame), 0, 1e-6);
  label.text = @"Points and many more points", label.preferredMaxLayoutWidth = 150, label.numberOfLines = 0;
  CHECK(label.frame.size.width <= 151 && label.frame.size.height > 70);
  SKShapeNode *ring = [SKShapeNode shapeNodeWithCircleOfRadius:10];
  ring.lineWidth = 2;
  NEAR(ring.frame.size.width, 22, 1e-3), NEAR(ring.lineLength, 2 * M_PI * 10, .1);

  // Copies and archives
  low.userData = [@{@"lives": @3} mutableCopy];
  low.physicsBody = [SKPhysicsBody bodyWithRectangleOfSize:CGSizeMake(150, 150)];
  low.physicsBody.categoryBitMask = 4;
  [low addChild:label];
  SKSpriteNode *twin = [low copy];
  CHECK(!twin.parent && twin != low && twin.xScale == 2 && CGSizeEqualToSize(twin.size, low.size) && alike(twin.color, UIColor.redColor));
  CHECK([twin.children.firstObject isKindOfClass:SKLabelNode.class] && twin.children.firstObject != label && [((SKLabelNode *)twin.children.firstObject).text isEqual:label.text]);
  CHECK(twin.physicsBody && twin.physicsBody != low.physicsBody && twin.physicsBody.categoryBitMask == 4 && [twin.userData[@"lives"] intValue] == 3);
  scene.backgroundColor = UIColor.greenColor;
  NSData *data = [NSKeyedArchiver archivedDataWithRootObject:scene requiringSecureCoding:YES error:NULL];
  SKScene *again = [NSKeyedUnarchiver unarchivedObjectOfClass:SKScene.class fromData:data error:NULL];
  CHECK([again isKindOfClass:SKScene.class] && again.children.count == scene.children.count && CGSizeEqualToSize(again.size, scene.size));
  SKNode *redone = [again childNodeWithName:@"//box"];
  CHECK(redone && redone.xScale == 2 && redone.scene == again);
  CHECK(alike(again.backgroundColor, UIColor.greenColor));
  SAME([SKScene nodeWithFileNamed:@"Nothing"], nil);

  // Constraints, by hand
  SKKeyframeSequence *s = [[SKKeyframeSequence alloc] initWithKeyframeValues:@[@0, @10, @0] times:@[@0, @1, @2]];
  NEAR([[s sampleAtTime:.5] doubleValue], 5, 1e-6), NEAR([[s sampleAtTime:1.75] doubleValue], 2.5, 1e-6), NEAR([[s sampleAtTime:9] doubleValue], 0, 1e-6);
  s.repeatMode = SKRepeatModeLoop;
  NEAR([[s sampleAtTime:2.5] doubleValue], 5, 1e-6);
  s.interpolationMode = SKInterpolationModeStep;
  NEAR([[s sampleAtTime:.9] doubleValue], 0, 1e-6);
  SKKeyframeSequence *colors = [[SKKeyframeSequence alloc] initWithKeyframeValues:@[UIColor.blackColor, UIColor.whiteColor] times:@[@0, @1]];
  CHECK(alike([colors sampleAtTime:.5], [UIColor colorWithRed:.5 green:.5 blue:.5 alpha:1]));
  SKRegion *ringed = [[[SKRegion alloc] initWithRadius:10] regionByDifferenceFromRegion:[[SKRegion alloc] initWithRadius:5]];
  CHECK([ringed containsPoint:CGPointMake(7, 0)] && ![ringed containsPoint:CGPointMake(3, 0)] && ![ringed containsPoint:CGPointMake(11, 0)]);

  // Tiles
  SKTileDefinition *middle = [SKTileDefinition new], *edge = [SKTileDefinition new];
  middle.name = @"middle", edge.name = @"edge";
  SKTileGroup *grass = [SKTileGroup tileGroupWithRules:@[[SKTileGroupRule tileGroupRuleWithAdjacency:SKTileAdjacencyAll tileDefinitions:@[middle]],
                                                         [SKTileGroupRule tileGroupRuleWithAdjacency:SKTileAdjacencyUpEdge tileDefinitions:@[edge]]]];
  SKTileMapNode *map = [SKTileMapNode tileMapNodeWithTileSet:[SKTileSet tileSetWithTileGroups:@[grass]] columns:4 rows:3 tileSize:CGSizeMake(10, 20)];
  CHECK(CGSizeEqualToSize(map.mapSize, CGSizeMake(40, 60)) && CGPointEqualToPoint([map centerOfTileAtColumn:0 row:0], CGPointMake(-15, -20)));
  CHECK([map tileColumnIndexFromPosition:CGPointMake(11, 11)] == 3 && [map tileRowIndexFromPosition:CGPointMake(11, 11)] == 2);
  map.enableAutomapping = YES;
  [map fillWithTileGroup:grass];
  SAME([map tileDefinitionAtColumn:1 row:1].name, @"middle");
  SAME([map tileDefinitionAtColumn:1 row:2].name, @"edge");
  [map setTileGroup:nil forColumn:1 row:2];
  SAME([map tileGroupAtColumn:1 row:2], nil);
  for (NSNumber *type in @[@(SKTileSetTypeIsometric), @(SKTileSetTypeHexagonalFlat), @(SKTileSetTypeHexagonalPointy)]) {
    SKTileMapNode *m = [SKTileMapNode tileMapNodeWithTileSet:[SKTileSet tileSetWithTileGroups:@[grass] tileSetType:type.integerValue] columns:5 rows:4 tileSize:CGSizeMake(20, 20)];
    BOOL ok = YES;
    for (int c = 0; c < 5; c++)
      for (int r = 0; r < 4; r++) {
        CGPoint at = [m centerOfTileAtColumn:c row:r];
        ok &= [m tileColumnIndexFromPosition:at] == c && [m tileRowIndexFromPosition:at] == r && CGRectContainsPoint(m.frame, at);
      }
    CHECK(ok);
  }
}

// ---- Actions ----
void actions(void) {
  SKScene *scene = [SKScene sceneWithSize:CGSizeMake(200, 200)];
  SKSpriteNode *n = [SKSpriteNode spriteNodeWithColor:UIColor.redColor size:CGSizeMake(10, 10)];
  [scene addChild:n];
  [stage presentScene:scene];
  __block BOOL done = NO;
  NSMutableArray *order = [NSMutableArray new];
  NSDate *began = [NSDate date];
  [n runAction:[SKAction sequence:@[
    [SKAction moveTo:CGPointMake(50, 60) duration:.2], [SKAction runBlock:^{ [order addObject:@"one"]; }],
    [SKAction group:@[[SKAction moveByX:10 y:0 duration:.1], [SKAction rotateByAngle:M_PI duration:.2], [SKAction fadeAlphaTo:.5 duration:.1]]],
    [SKAction runBlock:^{ [order addObject:@"two"]; }], [SKAction repeatAction:[SKAction moveByX:0 y:5 duration:.05] count:4],
    [SKAction scaleTo:3 duration:0], [SKAction resizeToWidth:20 height:30 duration:.05]]]
      completion:^{ done = YES; }];
  CHECK(n.hasActions);
  NEED(waits(^{ return done; }));
  double took = -began.timeIntervalSinceNow;
  CHECK(took > .55 && took < 2);
  NEAR(n.position.x, 60, 1e-3), NEAR(n.position.y, 80, 1e-3), NEAR(n.zRotation, M_PI, 1e-3), NEAR(n.alpha, .5, 1e-3), NEAR(n.xScale, 3, 1e-3), NEAR(n.size.height, 30, 1e-3);
  CHECK([order isEqual:(@[@"one", @"two"])] && !n.hasActions);

  n.position = CGPointZero, n.speed = 1;
  [n runAction:[SKAction repeatActionForever:[SKAction moveByX:1 y:0 duration:.01]] withKey:@"go"];
  CHECK([n actionForKey:@"go"] && ![n actionForKey:@"stop"]);
  NEED(waits(^{ return (BOOL)(n.position.x > 20); }));
  [n removeActionForKey:@"go"];
  CHECK(!n.hasActions);
  n.position = CGPointZero, n.paused = YES;
  [n runAction:[SKAction moveToX:10 duration:0]];
  __block double updates = 0;
  [scene runAction:[SKAction waitForDuration:.2] completion:^{ updates = 1; }];
  waits(^{ return (BOOL)(updates > 0); });
  NEAR(n.position.x, 0, 0);
  n.paused = NO;
  NEED(waits(^{ return (BOOL)(n.position.x == 10); }));

  SKAction *slow = [SKAction moveByX:10 y:0 duration:2];
  slow.timingMode = SKActionTimingEaseIn;
  CHECK(slow.duration == 2 && slow.reversedAction.duration == 2 && ((SKAction *)slow.copy).timingMode == SKActionTimingEaseIn);
  n.position = CGPointZero;
  UIBezierPath *path = [UIBezierPath bezierPathWithRect:CGRectMake(0, 0, 40, 20)];
  done = NO;
  [n runAction:[SKAction followPath:path.CGPath asOffset:YES orientToPath:NO speed:600] completion:^{ done = YES; }];
  NEED(waits(^{ return done; }));
  NEAR(n.position.x, 0, .5), NEAR(n.position.y, 0, .5);
  SKTexture *a = [SKTexture textureWithData:[NSMutableData dataWithLength:16] size:CGSizeMake(2, 2)], *b = [SKTexture textureWithData:[NSMutableData dataWithLength:64] size:CGSizeMake(4, 4)];
  [n runAction:[SKAction animateWithTextures:@[a, b] timePerFrame:.05 resize:YES restore:NO]];
  NEED(waits(^{ return (BOOL)(n.texture == b); }));
  NEAR(n.size.width, 4, 1e-3);
  done = NO;
  [n runAction:[SKAction sequence:@[[SKAction customActionWithDuration:.1 actionBlock:^(SKNode *m, CGFloat t) { m.zPosition = t; }], [SKAction removeFromParent]]] completion:^{ done = YES; }];
  NEED(waits(^{ return (BOOL)(!n.parent); }));
  NEAR(n.zPosition, .1, 1e-6);

  // Constraints are kept after the actions of each frame.
  SKNode *target = [SKNode node], *eye = [SKNode node], *held = [SKNode node];
  target.position = CGPointMake(100, 100);
  for (SKNode *k in @[target, eye, held]) [scene addChild:k];
  eye.constraints = @[[SKConstraint orientToNode:target offset:[SKRange rangeWithConstantValue:0]]];
  held.constraints = @[[SKConstraint distance:[SKRange rangeWithUpperLimit:10] toNode:target], [SKConstraint positionX:[SKRange rangeWithLowerLimit:0 upperLimit:95]]];
  NEED(waits(^{ return (BOOL)(eye.zRotation != 0); }));
  NEAR(eye.zRotation, M_PI_4, 1e-6), NEAR(hypot(held.position.x - 100, held.position.y - 100), 10, 1e-3);
}
