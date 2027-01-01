// What is computed for each pixel: shaders, lights and shadows, warps, turns in space, a scene of SceneKit, a scene in a Metal texture.
#import "Check.h"
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>

static const CGRect all = {{0, 0}, {100, 100}};  // y goes up in it, and down in the picture
static SKSpriteNode *block(UIColor *c, double x, double y, double w, double h) {
  SKSpriteNode *n = [SKSpriteNode spriteNodeWithColor:c size:CGSizeMake(w, h)];
  n.position = CGPointMake(x, y);
  return n;
}
static UIImage *shot(SKNode *n, const char *name) {
  static int count;
  SKTexture *t = [stage textureFromNode:n crop:all];
  UIImage *i = [UIImage imageWithCGImage:t.CGImage scale:CGImageGetWidth(t.CGImage) / 100. orientation:UIImageOrientationUp];
  const char *to = getenv("CHECK_PICTURES");
  if (to) [UIImagePNGRepresentation(i) writeToFile:[NSString stringWithFormat:@"%s/s%02d-%s.png", to, count++, name] atomically:YES];
  return i;
}
static UIColor *rgb(double r, double g, double b) { return [UIColor colorWithRed:r green:g blue:b alpha:1]; }
static CGFloat part(UIColor *c, int i) {
  CGFloat v[4] = {0};
  [c getRed:v green:v + 1 blue:v + 2 alpha:v + 3];
  return v[i];
}
static SKTexture *quarters(void) {  // red, green above; blue, white below
  UIGraphicsImageRendererFormat *f = [UIGraphicsImageRendererFormat new];
  f.scale = 1;
  return [SKTexture textureWithImage:[[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(40, 40) format:f] imageWithActions:^(UIGraphicsImageRendererContext *c) {
    NSArray<UIColor *> *four = @[UIColor.redColor, UIColor.greenColor, UIColor.blueColor, UIColor.whiteColor];
    for (int i = 0; i < 4; i++) [four[i] setFill], [c fillRect:CGRectMake(i % 2 * 20, i / 2 * 20, 20, 20)];
  }]];
}

static void shaders(void) {
  SKNode *root = [SKNode node];
  SKSpriteNode *s = [SKSpriteNode spriteNodeWithTexture:quarters() size:CGSizeMake(80, 80)];
  s.position = CGPointMake(50, 50);
  [root addChild:s];
  // As documented
  s.shader = [SKShader shaderWithSource:@"void main()\n{\n   gl_FragColor = SKDefaultShading();\n}"];
  UIImage *i = shot(root, "default");
  CHECK(alike(dot(i, 30, 30), UIColor.redColor) && alike(dot(i, 70, 30), UIColor.greenColor) && alike(dot(i, 30, 70), UIColor.blueColor) && alike(dot(i, 5, 50), UIColor.clearColor));
  s.shader = [SKShader shaderWithSource:@"void main() {     gl_FragColor = vec4(1.0 - SKDefaultShading().rgb, SKDefaultShading().a); }"];
  CHECK(alike(dot(shot(root, "negative"), 30, 30), UIColor.cyanColor));
  s.shader = [SKShader shaderWithSource:@"void main() { gl_FragColor = vec4(v_tex_coord, 0.0, 1.0); }"];
  i = shot(root, "places");
  CHECK(alike(dot(i, 30, 30), rgb(.25, .75, 0)) && alike(dot(i, 80, 80), rgb(.88, .12, 0)));
  // A colour, and an alpha: the default does both, a shader of its own none
  s.color = UIColor.redColor, s.colorBlendFactor = 1, s.alpha = .5;
  s.shader = [SKShader shaderWithSource:@"void main() { gl_FragColor = texture2D(u_texture, v_tex_coord) * v_color_mix; }"];
  CHECK(alike(dot(shot(root, "mixed"), 70, 70), [UIColor colorWithRed:1 green:0 blue:0 alpha:.5]));
  s.shader = [SKShader shaderWithSource:@"void main() { gl_FragColor = texture2D(u_texture, v_tex_coord); }"];
  CHECK(alike(dot(shot(root, "own"), 70, 70), UIColor.whiteColor));
  s.colorBlendFactor = 0, s.alpha = 1;

  // Uniforms of all kinds, and attributes
  SKShader *shader = [SKShader shaderWithSource:@"uniform float u_k;\nvec2 turned(vec2 p) { return u_turn * (p - 0.5) + 0.5; }\n"
      "void main() {\n  vec4 a = texture2D(u_other, turned(v_tex_coord));\n  gl_FragColor = vec4(a.rgb * u_k + u_more.rgb * a_part, 1.0);\n}"
                                       uniforms:@[[SKUniform uniformWithName:@"u_k" float:.5], [SKUniform uniformWithName:@"u_other" texture:quarters()],
                                                  [SKUniform uniformWithName:@"u_more" vectorFloat4:(vector_float4){0, 0, 1, 1}],
                                                  [SKUniform uniformWithName:@"u_turn" matrixFloat2x2:(matrix_float2x2){{{0, 1}, {-1, 0}}}]]];
  shader.attributes = @[[SKAttribute attributeWithName:@"a_part" type:SKAttributeTypeFloat]];
  s.shader = shader;
  [s setValue:[SKAttributeValue valueWithFloat:.25] forAttributeNamed:@"a_part"];
  i = shot(root, "uniforms");  // turned to the left: what is above on the right came from below on the right... its place asks for the one above on the left
  CHECK(alike(dot(i, 70, 30), rgb(.5, 0, .25)) && alike(dot(i, 30, 30), rgb(0, 0, .75)));
  [shader uniformNamed:@"u_k"].floatValue = 1;
  CHECK(alike(dot(shot(root, "more"), 70, 30), rgb(1, 0, .25)));
  SKUniform *late = [SKUniform uniformWithName:@"u"];
  CHECK(late.uniformType == SKUniformTypeNone);
  late.matrixFloat3x3Value = matrix_identity_float3x3;
  CHECK(late.uniformType == SKUniformTypeFloatMatrix3 && late.matrixFloat3x3Value.columns[1].y == 1);
  // What the language has: macros, loops, arrays, matrices, whole numbers, discard
  s.shader = [SKShader shaderWithSource:@"#ifdef GL_ES\nprecision mediump float;\n#endif\n#define STEPS 4\n#define HALF(x) ((x) * 0.5)\nconst vec3 weight = vec3(0.25, 0.5, 0.25);\n"
      "uniform sampler2D all[2];\nvoid main() { gl_FragColor = vec4(1.0); }"];
  CHECK(alike(dot(shot(root, "refused"), 30, 30), UIColor.redColor));  // there are no arrays of pictures: drawn as if there were no shader
  s.shader = [SKShader shaderWithSource:@"#ifdef GL_ES\nprecision mediump float;\n#endif\n#define STEPS 4\n#define HALF(x) ((x) * 0.5)\nconst vec3 weight = vec3(0.25, 0.5, 0.25);\n"
      "void grow(inout float x) { x += 0.25; }\nvoid main() {\n  float a[STEPS], s = 0.0;\n  for (int i = 0; i < STEPS; i++) a[i] = float(i);\n  for (int i = 0; i < STEPS; i++) { if (i % 2 == 0) continue; s += a[i]; }\n"
      "  mat3 m = mat3(2.0);\n  m[1] = vec3(0.0, 1.0, 0.0);\n  vec3 c = m * weight;\n  float g = 0.0;\n  grow(g);\n  if (distance(v_tex_coord, vec2(0.5)) > 0.25) discard;\n  gl_FragColor = vec4(HALF(c.x), c.y * s / 4.0, g, 1.0);\n}"];
  i = shot(root, "language");
  CHECK(alike(dot(i, 50, 50), rgb(.25, .5, .25)) && alike(dot(i, 15, 15), UIColor.clearColor));
  // The documented sprites without a picture, and one that would not end
  SKSpriteNode *plain = block(UIColor.redColor, 50, 50, 40, 40);
  plain.shader = [SKShader shaderWithSource:@"void main() { gl_FragColor = v_color_mix.gbra * texture2D(u_texture, v_tex_coord); }"];
  [root removeAllChildren], [root addChild:plain];
  CHECK(alike(dot(shot(root, "plain"), 50, 50), UIColor.blueColor));
  plain.shader = [SKShader shaderWithSource:@"void main() { for (;;) {} }"];
  CHECK(alike(dot(shot(root, "endless"), 50, 50), UIColor.redColor));
  [root removeAllChildren];

  // Shapes, as documented: a gradient and dashes along the line, a board of 20 pixels as the filling
  SKShapeNode *shape = [SKShapeNode shapeNodeWithRect:CGRectMake(10, 10, 80, 80)];
  shape.fillColor = UIColor.clearColor, shape.lineWidth = 10;
  shape.strokeShader = [SKShader shaderWithSource:@"void main() {float normalisedPosition = v_path_distance / u_path_length;gl_FragColor = vec4(normalisedPosition, normalisedPosition, 0.0, 1.0);}"];
  [root addChild:shape];
  i = shot(root, "gradient");
  UIColor *low = dot(i, 50, 90), *high = dot(i, 50, 10);  // the way round begins at the lower left
  NEAR(part(low, 0), .125, .03), NEAR(part(high, 0), .625, .03);
  CHECK(alike(dot(i, 50, 50), UIColor.clearColor) && alike(dot(i, 2, 2), UIColor.clearColor));
  shape.strokeShader = [SKShader shaderWithSource:@"void main() {int stripe = int(u_path_length) / 16;int h = int(v_path_distance) / stripe % 2;gl_FragColor = float4(h);}"];
  i = shot(root, "dashes");
  CHECK(alike(dot(i, 20, 90), UIColor.clearColor) && alike(dot(i, 40, 90), UIColor.whiteColor));
  shape.strokeShader = nil, shape.lineWidth = 0;
  shape.fillShader = [SKShader shaderWithSource:@"void main() {int size = 20;int h = int(v_tex_coord.x * u_texture_size.x) / size % 2;int v = int(v_tex_coord.y * u_texture_size.y) / size % 2;"
      "gl_FragColor = float4(v ^ h, v ^ h, v ^ h, 1.0);}" uniforms:@[[SKUniform uniformWithName:@"u_texture_size" vectorFloat2:(vector_float2){80, 80}]]];
  i = shot(root, "board");
  CHECK(alike(dot(i, 20, 80), UIColor.blackColor) && alike(dot(i, 40, 80), UIColor.whiteColor) && alike(dot(i, 40, 60), UIColor.blackColor));
  [root removeAllChildren];

  // Particles, as documented: a white spot in each; the same on what is below an effect node, and on tiles
  NSString *spot = @"void main() {    vec2 coord = (v_tex_coord - 0.5) * 2.0;    gl_FragColor = vec4(1.0 - length(coord));}";
  SKEmitterNode *e = [SKEmitterNode node];
  e.particleBirthRate = 1, e.particleLifetime = 10, e.particleSize = CGSizeMake(80, 80), e.position = CGPointMake(50, 50), e.numParticlesToEmit = 1;
  e.shader = [SKShader shaderWithSource:spot];
  [root addChild:e];
  [e advanceSimulationTime:2];
  i = shot(root, "particle");
  CHECK(part(dot(i, 50, 50), 3) > .9 && fabs(part(dot(i, 70, 50), 3) - .5) < .08 && part(dot(i, 12, 12), 3) == 0);
  [root removeAllChildren];
  SKEffectNode *effect = [SKEffectNode node];
  effect.shader = [SKShader shaderWithSource:spot];
  [effect addChild:block(UIColor.redColor, 50, 50, 80, 80)];
  [root addChild:effect];
  CHECK(fabs(part(dot(shot(root, "group"), 70, 50), 3) - .5) < .05);
  [root removeAllChildren];
  SKTileDefinition *stone = [SKTileDefinition tileDefinitionWithTexture:quarters() size:CGSizeMake(50, 50)];
  SKTileMapNode *map = [SKTileMapNode tileMapNodeWithTileSet:[SKTileSet tileSetWithTileGroups:@[[SKTileGroup tileGroupWithTileDefinition:stone]]] columns:2 rows:2 tileSize:CGSizeMake(50, 50)];
  map.position = CGPointMake(50, 50);
  [map fillWithTileGroup:map.tileSet.tileGroups[0]];
  map.shader = [SKShader shaderWithSource:@"void main() { gl_FragColor = vec4(v_tex_coord.x, 0.0, 0.0, 1.0); }"];
  [root addChild:map];
  i = shot(root, "tiles");
  NEAR(part(dot(i, 25, 25), 0), .5, .03), NEAR(part(dot(i, 75, 75), 0), .5, .03), NEAR(part(dot(i, 90, 75), 0), .8, .03);

  // The time of the scene
  SKScene *scene = [SKScene sceneWithSize:CGSizeMake(200, 200)];
  SKSpriteNode *clock = block(UIColor.whiteColor, 100, 100, 100, 100);
  clock.shader = [SKShader shaderWithSource:@"void main() { gl_FragColor = u_time > 0.2 ? vec4(0.0, 1.0, 0.0, 1.0) : vec4(1.0, 0.0, 0.0, 1.0); }"];
  [scene addChild:clock];
  [stage presentScene:scene];
  CHECK(waits(^{ return alike(dot(seen(stage), 100, 100), UIColor.redColor); }) && waits(^{ return alike(dot(seen(stage), 100, 100), UIColor.greenColor); }));
  [stage presentScene:nil];
}

static void lights(void) {
  SKScene *scene = [SKScene sceneWithSize:CGSizeMake(100, 100)];
  scene.backgroundColor = UIColor.clearColor;
  SKSpriteNode *floor = block(UIColor.whiteColor, 50, 50, 100, 100);
  [scene addChild:floor];
  SKLightNode *light = [SKLightNode node];
  light.position = CGPointMake(20, 50);
  [scene addChild:light];
  CHECK(alike(dot(shot(scene, "unlit"), 90, 50), UIColor.whiteColor));
  floor.lightingBitMask = 1;
  UIImage *i = shot(scene, "lit");
  double near = part(dot(i, 20, 50), 0), middle = part(dot(i, 50, 50), 0), far = part(dot(i, 90, 50), 0);
  CHECK(near > .95 && near > middle && middle > far && far > 0 && far < .4);
  light.falloff = .1;
  CHECK(part(dot(shot(scene, "falloff"), 90, 50), 0) > far);
  light.falloff = 1, light.lightColor = UIColor.redColor, light.ambientColor = rgb(0, 0, .5);
  i = shot(scene, "coloured");
  CHECK(alike(dot(i, 20, 50), rgb(1, 0, .5)) && fabs(part(dot(i, 90, 50), 2) - .5) < .02);
  light.enabled = NO;
  CHECK(alike(dot(shot(scene, "off"), 90, 50), UIColor.whiteColor));
  light.enabled = YES, light.categoryBitMask = 2;
  CHECK(alike(dot(shot(scene, "another"), 90, 50), UIColor.whiteColor));
  light.categoryBitMask = 1, light.lightColor = UIColor.whiteColor, light.ambientColor = UIColor.blackColor;

  // A normal map: a ball's left side faces a light on the left
  SKMutableTexture *ball = [SKMutableTexture mutableTextureWithSize:CGSizeMake(64, 64)];
  [ball modifyPixelDataWithBlock:^(void *data, size_t length) {
    for (int y = 0; y < 64; y++) for (int x = 0; x < 64; x++) {
      double a = (x - 31.5) / 32, b = (y - 31.5) / 32, c = sqrt(MAX(0, 1 - a * a - b * b));
      uint8_t *p = (uint8_t *)data + (y * 64 + x) * 4;
      p[0] = 127.5 + 127.5 * a, p[1] = 127.5 + 127.5 * b, p[2] = 127.5 + 127.5 * c, p[3] = 255;
    }
  }];
  [CATransaction flush];
  floor.normalTexture = ball;
  light.position = CGPointMake(0, 50);
  i = shot(scene, "ball");
  CHECK(part(dot(i, 20, 50), 0) > part(dot(i, 80, 50), 0) + .3);
  NEAR(part(dot(i, 50, 20), 0), part(dot(i, 50, 80), 0), .03);
  floor.zRotation = M_PI;  // the sprite's turn turns the directions, too: it looks the same
  i = shot(scene, "turned");
  CHECK(part(dot(i, 20, 50), 0) > part(dot(i, 80, 50), 0) + .3);
  floor.zRotation = 0, floor.normalTexture = nil;
  SKSpriteNode *mapped = [SKSpriteNode spriteNodeWithTexture:quarters() normalMap:[quarters() textureByGeneratingNormalMap]];
  CHECK(mapped.normalTexture.size.width == 40);
  [mapped runAction:[SKAction setNormalTexture:ball resize:YES]];

  // Shadows: of a rectangle, of a picture's opaque part, of a body
  floor.lightingBitMask = 0;
  SKSpriteNode *wall = block(UIColor.blueColor, 40, 50, 10, 20);
  wall.shadowCastBitMask = 1, light.position = CGPointMake(10, 50);
  [scene addChild:wall];
  i = shot(scene, "shadow");
  CHECK(alike(dot(i, 80, 50), rgb(.5, .5, .5)) && alike(dot(i, 40, 50), UIColor.blueColor) && alike(dot(i, 20, 50), UIColor.whiteColor) && alike(dot(i, 80, 5), UIColor.whiteColor));
  light.shadowColor = rgb(1, 0, 0);
  CHECK(alike(dot(shot(scene, "red"), 80, 50), UIColor.redColor));
  wall.physicsBody = [SKPhysicsBody bodyWithRectangleOfSize:CGSizeMake(10, 4)];
  CHECK(alike(dot(shot(scene, "body"), 80, 30), UIColor.whiteColor) && alike(dot(shot(scene, "body2"), 80, 50), UIColor.redColor));
  wall.physicsBody = nil, light.shadowColor = [UIColor.blackColor colorWithAlphaComponent:.8];
  // What lies above the wall is not painted over; it hears of the shadow only when it asks
  SKSpriteNode *lid = block(UIColor.whiteColor, 80, 50, 20, 20);
  lid.lightingBitMask = 1, light.zPosition = 5;
  [scene addChild:lid];
  double open = part(dot(shot(scene, "lid"), 80, 50), 0);
  lid.shadowedBitMask = 1;
  NEAR(part(dot(shot(scene, "shadowed"), 80, 50), 0), open * .2, .03);
}

static void warps(void) {
  SKWarpGeometryGrid *flat = [SKWarpGeometryGrid gridWithColumns:2 rows:2];
  CHECK(flat.vertexCount == 9 && flat.numberOfColumns == 2 && simd_equal([flat sourcePositionAtIndex:5], (vector_float2){1, .5}) && simd_equal([flat destPositionAtIndex:6], (vector_float2){0, 1}));
  CHECK([SKWarpGeometryGrid grid].numberOfRows == 0);
  vector_float2 to[9] = {{.25, 0}, {.5, 0}, {.75, 0}, {0, .5}, {.5, .5}, {1, .5}, {.25, 1}, {.5, 1}, {.75, 1}};  // narrow above and below
  SKWarpGeometryGrid *narrow = [flat gridByReplacingDestPositions:to];
  CHECK([narrow destPositionAtIndex:0].x == .25f && [narrow sourcePositionAtIndex:0].x == 0);
  NSData *kept = [NSKeyedArchiver archivedDataWithRootObject:narrow requiringSecureCoding:YES error:NULL];
  SAME([NSKeyedUnarchiver unarchivedObjectOfClass:SKWarpGeometryGrid.class fromData:kept error:NULL], narrow);
  SKNode *root = [SKNode node];
  SKSpriteNode *s = [SKSpriteNode spriteNodeWithTexture:quarters() size:CGSizeMake(80, 80)];
  s.position = CGPointMake(50, 50);
  [root addChild:s];
  s.warpGeometry = flat;
  UIImage *i = shot(root, "flat");
  CHECK(alike(dot(i, 14, 14), UIColor.redColor) && alike(dot(i, 86, 86), UIColor.whiteColor) && alike(dot(i, 5, 50), UIColor.clearColor));
  s.warpGeometry = narrow;
  i = shot(root, "narrow");
  CHECK(alike(dot(i, 14, 14), UIColor.clearColor) && alike(dot(i, 14, 46), UIColor.redColor) && alike(dot(i, 45, 14), UIColor.redColor) && alike(dot(i, 60, 80), UIColor.whiteColor));
  vector_float2 wide[4] = {{-.1, -.1}, {1.1, -.1}, {-.1, 1.1}, {1.1, 1.1}};
  s.warpGeometry = [SKWarpGeometryGrid gridWithColumns:1 rows:1 sourcePositions:NULL destPositions:wide];
  CHECK(alike(dot(shot(root, "wide"), 5, 5), UIColor.redColor));
  [s removeFromParent];
  SKEffectNode *effect = [SKEffectNode node];
  [effect addChild:s];
  s.warpGeometry = nil, effect.warpGeometry = narrow;
  [root addChild:effect];
  CHECK(alike(dot(shot(root, "group"), 14, 14), UIColor.clearColor));
  // Over time
  SKScene *scene = [SKScene sceneWithSize:CGSizeMake(200, 200)];
  SKSpriteNode *moving = block(UIColor.redColor, 100, 100, 100, 100);
  moving.warpGeometry = flat;
  [scene addChild:moving];
  [stage presentScene:scene];
  __block float between = 0;
  __block BOOL done = NO;
  [moving runAction:[SKAction warpTo:narrow duration:.4] completion:^{ done = YES; }];
  CHECK(waits(^{
    float x = [(SKWarpGeometryGrid *)moving.warpGeometry destPositionAtIndex:0].x;
    if (x > 0 && x < .25f) between = x;
    return done;
  }));
  CHECK(between > 0 && moving.warpGeometry == narrow);
  done = NO;
  [moving runAction:[SKAction animateWithWarps:@[flat, narrow, flat] times:@[@.05, @.1, @.15] restore:YES] completion:^{ done = YES; }];
  CHECK(waits(^{ return done; }) && moving.warpGeometry == narrow);
  CHECK(![SKAction animateWithWarps:@[flat] times:@[]] && ![SKAction animateWithWarps:@[flat, [SKWarpGeometryGrid gridWithColumns:1 rows:1]] times:@[@1, @2]]);
  [stage presentScene:nil];
}

static void space(void) {
  SKNode *root = [SKNode node];
  SKTransformNode *turn = [SKTransformNode node];
  turn.position = CGPointMake(50, 50);
  [turn addChild:block(UIColor.redColor, 0, 0, 80, 80)];
  [root addChild:turn];
  turn.yRotation = M_PI / 3;  // half as wide
  UIImage *i = shot(root, "space");
  CHECK(alike(dot(i, 34, 50), UIColor.redColor) && alike(dot(i, 26, 50), UIColor.clearColor) && alike(dot(i, 50, 14), UIColor.redColor));
  NEAR(turn.calculateAccumulatedFrame.size.width, 40, .01);
  [turn setEulerAngles:(vector_float3){.3, -.4, .5}];
  matrix_float3x3 m = turn.rotationMatrix;
  simd_quatf q = turn.quaternion;
  CHECK(fabs(turn.zRotation - .5) < 1e-6);
  turn.eulerAngles = (vector_float3){0, 0, 0};
  turn.rotationMatrix = m;
  CHECK(simd_distance(turn.eulerAngles, (vector_float3){.3, -.4, .5}) < 1e-4);
  turn.eulerAngles = (vector_float3){0, 0, 0};
  turn.quaternion = q;
  CHECK(simd_distance(turn.eulerAngles, (vector_float3){.3, -.4, .5}) < 1e-4);
  [root removeAllChildren];

  SK3DNode *box = [SK3DNode nodeWithViewportSize:CGSizeMake(80, 80)];
  CHECK(box.loops && !box.playing && box.autoenablesDefaultLighting && box.viewportSize.width == 80);
  SCNScene *scene = [SCNScene scene];
  SCNNode *cube = [SCNNode nodeWithGeometry:[SCNBox boxWithWidth:1 height:1 length:1 chamferRadius:0]], *eye = [SCNNode node];
  cube.geometry.firstMaterial.diffuse.contents = UIColor.greenColor, cube.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
  eye.camera = [SCNCamera camera], eye.position = SCNVector3Make(0, 0, 3);
  [scene.rootNode addChildNode:cube], [scene.rootNode addChildNode:eye];
  box.scnScene = scene, box.pointOfView = eye, box.position = CGPointMake(50, 50);
  [root addChild:block(UIColor.blueColor, 50, 50, 100, 100)], [root addChild:box];
  i = shot(root, "cube");
  CHECK(alike(dot(i, 50, 50), UIColor.greenColor) && alike(dot(i, 16, 16), UIColor.blueColor));  // the scene has no background: what is behind is seen
  CHECK([box hitTest:CGPointZero options:nil].firstObject.node == cube && ![box hitTest:CGPointMake(-38, 38) options:nil].count);
  vector_float3 p = [box projectPoint:(vector_float3){0, .5, .5}], back = [box unprojectPoint:p];
  CHECK(fabsf(p.x) < .01 && p.y > 5 && p.z > 0 && p.z < 1 && simd_distance(back, (vector_float3){0, .5, .5}) < .01);
}

// Over what an app draws with Metal itself
static void metal(void) {
  id<MTLDevice> device = MTLCreateSystemDefaultDevice();
  if (!device) return;
  SKRenderer *renderer = [SKRenderer rendererWithDevice:device];
  SKScene *scene = [SKScene sceneWithSize:CGSizeMake(64, 64)];
  scene.backgroundColor = UIColor.clearColor;
  SKSpriteNode *s = block(UIColor.redColor, 16, 48, 32, 32);  // above on the left
  [scene addChild:s];
  renderer.scene = scene;
  CHECK(renderer.shouldCullNonVisibleNodes);
  [s runAction:[SKAction moveByX:0 y:-32 duration:.1]];
  id<MTLCommandQueue> queue = [device newCommandQueue];
  MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:64 height:64 mipmapped:NO];
  d.usage = MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead, d.storageMode = MTLStorageModeShared;
  id<MTLTexture> target = [device newTextureWithDescriptor:d];
  uint8_t (*p)[64][4] = malloc(64 * 64 * 4);
  for (int turn = 0; turn < 2; turn++) {
    [renderer updateAtTime:10 + turn * .05], [renderer updateAtTime:10 + turn * .1];
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target, pass.colorAttachments[0].loadAction = MTLLoadActionClear, pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 1, 1);
    id<MTLCommandBuffer> buffer = [queue commandBuffer];
    if (turn) {
      id<MTLRenderCommandEncoder> e = [buffer renderCommandEncoderWithDescriptor:pass];
      [renderer renderWithViewport:CGRectMake(0, 0, 64, 64) renderCommandEncoder:e renderPassDescriptor:pass commandQueue:queue];
      [e endEncoding];
    } else [renderer renderWithViewport:CGRectMake(0, 0, 64, 64) commandBuffer:buffer renderPassDescriptor:pass];
    [buffer commit], [buffer waitUntilCompleted];
    [target getBytes:p bytesPerRow:256 fromRegion:MTLRegionMake2D(0, 0, 64, 64) mipmapLevel:0];
    int row = turn ? 48 : 16;  // it moved down
    CHECK(p[row][16][2] > 250 && p[row][16][0] < 5 && p[64 - row][16][0] > 250 && p[row][48][0] > 250 && p[row][48][2] < 5);
  }
  // what it shows for those who write an app
  int (^red)(void) = ^int {
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = target, pass.colorAttachments[0].loadAction = MTLLoadActionClear, pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    id<MTLCommandBuffer> buffer = [queue commandBuffer];
    [renderer renderWithViewport:CGRectMake(0, 0, 64, 64) commandBuffer:buffer renderPassDescriptor:pass];
    [buffer commit], [buffer waitUntilCompleted];
    [target getBytes:p bytesPerRow:256 fromRegion:MTLRegionMake2D(0, 0, 64, 64) mipmapLevel:0];
    int n = 0;
    for (int y = 0; y < 64; y++) for (int x = 0; x < 64; x++) n += p[y][x][2] > 60;
    return n;
  };
  [scene removeAllChildren];
  CHECK(!red());
  renderer.showsNodeCount = YES;
  CHECK(red() > 10);
  for (int y = 0; y < 40; y++) for (int x = 0; x < 64; x++) if (p[y][x][2] > 60) { CHECK(!"the numbers are below"); y = 40, x = 64; }
  renderer.showsNodeCount = NO;
  [scene addChild:[SKFieldNode linearGravityFieldWithVector:(vector_float3){9, 0, 0}]];
  CHECK(!red());
  renderer.showsFields = YES;
  CHECK(red() > 10);
  free(p);
}

// What once went wrong: sizes that are no whole points, names that are told again, and shaders that become right later.
static void odd(void) {
  // a normal map on a picture whose sides are rounded differently: it faces away from the light
  SKScene *scene = [SKScene sceneWithSize:CGSizeMake(100, 100)];
  SKSpriteNode *floor = block(UIColor.whiteColor, 50, 50, 25.1, 50);
  SKLightNode *light = [SKLightNode node];
  scene.backgroundColor = UIColor.clearColor, light.position = CGPointMake(20, 50);
  floor.lightingBitMask = 1;
  [scene addChild:floor], [scene addChild:light];
  UIImage *i = shot(scene, "even");
  double before = part(dot(i, 50, 50), 0);
  SKMutableTexture *away = [SKMutableTexture mutableTextureWithSize:CGSizeMake(4, 4)];
  [away modifyPixelDataWithBlock:^(void *data, size_t length) { for (size_t k = 0; k + 3 < length; k += 4) memcpy((char *)data + k, (uint8_t[]){255, 128, 128, 255}, 4); }];
  floor.normalTexture = away;
  i = shot(scene, "turned away");
  CHECK(before > .2 && part(dot(i, 50, 50), 0) < before / 4);
  // a shader whose uniform comes later, and lists of names of which some are the app's
  SKNode *root = [SKNode node];
  SKSpriteNode *s = block(UIColor.whiteColor, 50, 50, 80, 80);
  [root addChild:s];
  SKShader *late = [SKShader shaderWithSource:@"void main() { gl_FragColor = vec4(u_late, 0.0, 0.0, 1.0); }"];
  s.shader = late;
  shot(root, "too early");
  [late addUniform:[SKUniform uniformWithName:@"u_late" float:1]];
  CHECK(alike(dot(shot(root, "late"), 50, 50), UIColor.redColor));
  s.shader = [SKShader shaderWithSource:@"/*/ gl_FragColor = nothing; */ uniform float u_a, u_b; float own, u_c;\nvoid main() { own = 1.0; gl_FragColor = vec4(u_a, u_b, u_c, own); }"
                               uniforms:@[[SKUniform uniformWithName:@"u_a" float:1], [SKUniform uniformWithName:@"u_b" float:.5], [SKUniform uniformWithName:@"u_c" float:.25]]];
  CHECK(alike(dot(shot(root, "lists"), 50, 50), rgb(1, .5, .25)));
  s.shader = [SKShader shaderWithSource:@"void main() { gl_FragColor = vec4(samplerSize(u_texture), 0.0, 1.0); }"];  // of another language: an error, no crash
  shot(root, "foreign");
  // two times nothing for a pixel is not a shader that takes too long
  s.shader = [SKShader shaderWithSource:@"void none() { if (v_tex_coord.x < 0.5) discard; }\nvoid main() { none(); gl_FragColor = vec4(0.0, 1.0, 0.0, 1.0); if (v_tex_coord.x > 0.5) { } else { discard; } }"];
  for (int k = 0; k < 3; k++) i = shot(root, "nothing twice");
  CHECK(alike(dot(i, 70, 50), UIColor.greenColor) && alike(dot(i, 30, 50), UIColor.clearColor));
  // archives of nodes with a warp and with a scene
  s.shader = nil, s.warpGeometry = [SKWarpGeometryGrid gridWithColumns:1 rows:1];
  SK3DNode *space = [SK3DNode nodeWithViewportSize:CGSizeMake(20, 20)];
  space.scnScene = [SCNScene scene];
  NSError *e = nil;
  for (SKNode *n in @[s, space]) {
    SKNode *kept = [NSKeyedUnarchiver unarchivedObjectOfClass:n.class fromData:[NSKeyedArchiver archivedDataWithRootObject:n requiringSecureCoding:YES error:&e] error:&e];
    if (!kept) NSLog(@"%@", e);
    CHECK(n == s ? ((SKSpriteNode *)kept).warpGeometry != nil : ((SK3DNode *)kept).scnScene != nil);
  }
}
void shading(void) {
  shaders();
  lights();
  warps();
  space();
  metal();
  odd();
}
