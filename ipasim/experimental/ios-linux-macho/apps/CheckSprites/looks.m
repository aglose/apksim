// What nodes look like: the pixels of pictures of them.
#import "Check.h"

static SKSpriteNode *block(UIColor *c, double x, double y, double w, double h) {
  SKSpriteNode *n = [SKSpriteNode spriteNodeWithColor:c size:CGSizeMake(w, h)];
  n.position = CGPointMake(x, y);
  return n;
}
static UIImage *two(UIColor *above, UIColor *below) {  // 30 by 30: a border of 10 around a middle, whose lower half is of the other colour
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1;
  return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(30, 30) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    [above setFill], [c fillRect:CGRectMake(0, 0, 30, 30)];
    [below setFill], [c fillRect:CGRectMake(0, 15, 30, 15)];
  }];
}
static UIImage *shot(SKNode *n, CGRect r) {
  SKTexture *t = [stage textureFromNode:n crop:r];
  return [UIImage imageWithCGImage:t.CGImage scale:CGImageGetWidth(t.CGImage) / r.size.width orientation:UIImageOrientationUp];
}

void looks(void) {
  SKNode *root = [SKNode node];
  CGRect all = CGRectMake(0, 0, 100, 100);  // y goes up in it, and down in the picture
  SKSpriteNode *red = block(UIColor.redColor, 30, 70, 40, 40), *blue = block(UIColor.blueColor, 40, 60, 40, 40);
  [root addChild:red], [root addChild:blue];
  UIImage *i = shot(root, all);
  CHECK(alike(dot(i, 15, 15), UIColor.redColor) && alike(dot(i, 45, 45), UIColor.blueColor) && alike(dot(i, 90, 90), UIColor.clearColor));
  red.zPosition = 1;
  CHECK(alike(dot(shot(root, all), 45, 45), UIColor.redColor));
  red.hidden = YES, blue.alpha = .5;
  i = shot(root, all);
  CHECK(alike(dot(i, 15, 15), UIColor.clearColor) && alike(dot(i, 45, 45), [UIColor colorWithRed:0 green:0 blue:1 alpha:.5]));
  red.hidden = NO, red.zPosition = 0, blue.alpha = 1, blue.color = UIColor.greenColor, blue.blendMode = SKBlendModeAdd;
  CHECK(alike(dot(shot(root, all), 45, 45), UIColor.yellowColor));
  [root removeAllChildren];

  // Textures
  SKTexture *t = [SKTexture textureWithImage:two(UIColor.whiteColor, UIColor.grayColor)];
  CHECK(CGSizeEqualToSize(t.size, CGSizeMake(30, 30)));
  SKSpriteNode *s = [SKSpriteNode spriteNodeWithTexture:t];
  s.position = CGPointMake(50, 50);
  [root addChild:s];
  i = shot(root, all);
  CHECK(alike(dot(i, 50, 40), UIColor.whiteColor) && alike(dot(i, 50, 60), UIColor.grayColor) && alike(dot(i, 30, 50), UIColor.clearColor));
  s.color = UIColor.redColor, s.colorBlendFactor = 1;
  CHECK(alike(dot(shot(root, all), 50, 40), UIColor.redColor));
  s.colorBlendFactor = .5;
  CHECK(alike(dot(shot(root, all), 50, 40), [UIColor colorWithRed:1 green:.5 blue:.5 alpha:1]));
  s.colorBlendFactor = 0;
  SKTexture *lower = [SKTexture textureWithRect:CGRectMake(0, 0, 1, .5) inTexture:t];
  CHECK(CGSizeEqualToSize(lower.size, CGSizeMake(30, 15)) && CGRectEqualToRect(lower.textureRect, CGRectMake(0, 0, 1, .5)));
  s.texture = lower;
  CHECK(alike(dot(shot(root, all), 50, 40), UIColor.grayColor));
  s.texture = t, s.size = CGSizeMake(90, 90), s.centerRect = CGRectMake(1 / 3., 2 / 3., 1 / 3., 1 / 3.);
  i = shot(root, all);  // the upper ten points keep their height, as does what is below the middle
  CHECK(alike(dot(i, 50, 10), UIColor.whiteColor));
  NEAR([SKTexture textureWithImageNamed:@"no such picture"].size.width > 0, 1, 0);
  SKMutableTexture *m = [SKMutableTexture mutableTextureWithSize:CGSizeMake(4, 4)];
  [m modifyPixelDataWithBlock:^(void *p, size_t n) { for (size_t k = 0; k < n; k++) ((uint8_t *)p)[k] = k % 2 ? 255 : 0; }];
  s.centerRect = CGRectMake(0, 0, 1, 1), s.texture = m;
  CHECK(alike(dot(shot(root, all), 50, 50), UIColor.greenColor));
  SKTextureAtlas *atlas = [SKTextureAtlas atlasWithDictionary:@{@"b": two(UIColor.redColor, UIColor.redColor), @"a": two(UIColor.blueColor, UIColor.blueColor)}];
  CHECK([atlas.textureNames isEqual:(@[@"a", @"b"])] && [atlas textureNamed:@"b"].size.width == 30);
  s.texture = [t textureByApplyingCIFilter:[CIFilter filterWithName:@"CIColorInvert"]];
  CHECK(alike(dot(shot(root, all), 50, 20), UIColor.blackColor));
  [root removeAllChildren];

  // Shapes and texts
  SKShapeNode *shape = [SKShapeNode shapeNodeWithRect:CGRectMake(20, 20, 60, 60)];
  shape.fillColor = UIColor.orangeColor, shape.strokeColor = UIColor.blueColor, shape.lineWidth = 8;
  [root addChild:shape];
  i = shot(root, all);
  CHECK(alike(dot(i, 50, 50), UIColor.orangeColor) && alike(dot(i, 50, 20), UIColor.blueColor) && alike(dot(i, 50, 10), UIColor.clearColor));
  [root removeAllChildren];
  SKLabelNode *label = [SKLabelNode labelNodeWithText:@"\u2588\u2588"];
  label.fontColor = UIColor.redColor, label.verticalAlignmentMode = SKLabelVerticalAlignmentModeCenter, label.position = CGPointMake(50, 50);
  [root addChild:label];
  CHECK(alike(dot(shot(root, all), 50, 50), UIColor.redColor));
  label.text = @"L", label.fontSize = 80;  // the foot of the letter is below
  i = shot(root, all);
  int above = 0, below = 0;
  for (int x = 0; x < 100; x++) for (int y = 0; y < 100; y++) if (CGColorGetAlpha(dot(i, x, y).CGColor) > .5) y < 50 ? above++ : below++;
  CHECK(above > 50 && below > above + 30);
  [root removeAllChildren];

  // Groups
  SKCropNode *crop = [SKCropNode node];
  crop.maskNode = block(UIColor.whiteColor, 50, 50, 20, 20);
  [crop addChild:block(UIColor.redColor, 50, 50, 80, 80)];
  [root addChild:crop];
  i = shot(root, all);
  CHECK(alike(dot(i, 50, 50), UIColor.redColor) && alike(dot(i, 30, 50), UIColor.clearColor));
  [crop removeFromParent];
  SKEffectNode *effect = [SKEffectNode node];
  effect.filter = [CIFilter filterWithName:@"CIColorInvert"];
  [effect addChild:block(UIColor.redColor, 50, 50, 40, 40)];
  [root addChild:effect];
  CHECK(alike(dot(shot(root, all), 50, 50), UIColor.redColor));
  effect.shouldEnableEffects = YES;
  i = shot(root, all);
  CHECK(alike(dot(i, 50, 50), UIColor.cyanColor) && alike(dot(i, 20, 50), UIColor.clearColor));
  [root removeAllChildren];

  // Particles
  SKEmitterNode *e = [SKEmitterNode node];
  e.particleBirthRate = 100, e.particleLifetime = 1, e.particleSize = CGSizeMake(10, 10), e.particleColor = UIColor.redColor, e.particleSpeed = 50;
  e.position = CGPointMake(20, 50);
  [root addChild:e];
  [e advanceSimulationTime:2];
  i = shot(root, all);
  CHECK(alike(dot(i, 50, 50), UIColor.redColor) && alike(dot(i, 50, 20), UIColor.clearColor));
  NEAR(CGRectGetMaxX(e.frame), 75, 3);
  e.particleScaleSequence = [[SKKeyframeSequence alloc] initWithKeyframeValues:@[@1, @0] times:@[@0, @1]];
  e.numParticlesToEmit = 5;
  [e resetSimulation];
  [e advanceSimulationTime:3];
  CHECK(alike(dot(shot(root, all), 50, 50), UIColor.clearColor));
  [root removeAllChildren];

  SKTileDefinition *stone = [SKTileDefinition tileDefinitionWithTexture:[SKTexture textureWithImage:two(UIColor.blueColor, UIColor.greenColor)] size:CGSizeMake(20, 20)];
  SKTileMapNode *map = [SKTileMapNode tileMapNodeWithTileSet:[SKTileSet tileSetWithTileGroups:@[[SKTileGroup tileGroupWithTileDefinition:stone]]] columns:5 rows:5 tileSize:CGSizeMake(20, 20)];
  map.position = CGPointMake(50, 50);
  [map setTileGroup:map.tileSet.tileGroups[0] forColumn:0 row:4];
  [root addChild:map];
  i = shot(root, all);
  CHECK(alike(dot(i, 10, 4), UIColor.blueColor) && alike(dot(i, 10, 16), UIColor.greenColor) && alike(dot(i, 30, 10), UIColor.clearColor));

  SKShader *shader = [SKShader shaderWithSource:@"void main() {}" uniforms:@[[SKUniform uniformWithName:@"u_k" float:2]]];
  [shader addUniform:[SKUniform uniformWithName:@"u_v" vectorFloat3:(vector_float3){1, 2, 3}]];
  CHECK([shader uniformNamed:@"u_k"].floatValue == 2 && [shader uniformNamed:@"u_v"].vectorFloat3Value.z == 3 && shader.uniforms.count == 2);
  [shader removeUniformNamed:@"u_k"];
  CHECK(shader.uniforms.count == 1);
}
