// The mathematics of GLKit, uniforms in its types, and shaders with structures, arrays and whole numbers.
#import "Check.h"
#import <GLKit/GLKit.h>
#import <SceneKit/SceneKit.h>

#define V3(is, x_, y_, z_) ({ GLKVector3 v_ = (is); NEAR(v_.x, x_, 1e-4), NEAR(v_.y, y_, 1e-4), NEAR(v_.z, z_, 1e-4); })
static void maths(void) {
  float quarter = GLKMathDegreesToRadians(90);
  V3(GLKVector3CrossProduct(GLKVector3Make(1, 0, 0), GLKVector3Make(0, 1, 0)), 0, 0, 1);
  V3(GLKVector3Lerp(GLKVector3Make(0, 2, 4), GLKVector3Make(4, 2, 0), .25f), 1, 2, 3);
  V3(GLKVector3Project(GLKVector3Make(3, 4, 0), GLKVector3Make(2, 0, 0)), 3, 0, 0);
  NEAR(GLKVector2Length(GLKVector2Make(3, 4)), 5, 1e-6), NEAR(GLKVector4DotProduct(GLKVector4Make(1, 2, 3, 4), GLKVector4Make(4, 3, 2, 1)), 20, 1e-6);
  CHECK(GLKVector2AllGreaterThanOrEqualToScalar(GLKVector2Make(1, 2), 1) && !GLKVector2AllGreaterThanScalar(GLKVector2Make(1, 2), 1) && GLKVector3AllEqualToVector3(GLKVector3Make(1, 2, 3), GLKVector3Make(1, 2, 3)));
  // columns follow one another; what is given last comes first
  GLKMatrix4 m = GLKMatrix4RotateZ(GLKMatrix4MakeTranslation(5, 0, 0), quarter);
  NEAR(m.m30, 5, 0), NEAR(m.m01, 1, 1e-6), NEAR(m.m[4], -1, 1e-6);
  V3(GLKMatrix4MultiplyVector3WithTranslation(m, GLKVector3Make(1, 0, 0)), 5, 1, 0);
  V3(GLKMatrix4MultiplyVector3(m, GLKVector3Make(1, 0, 0)), 0, 1, 0);
  V3(GLKMatrix3MultiplyVector3(GLKMatrix3MakeRotation(quarter, 0, 3, 0), GLKVector3Make(0, 0, 1)), 1, 0, 0);
  NEAR(GLKMatrix4GetRow(m, 0).w, 5, 0), NEAR(GLKMatrix4GetColumn(m, 3).x, 5, 0), NEAR(GLKMatrix4SetRow(m, 2, GLKVector4Make(1, 2, 3, 4)).m32, 4, 0);
  bool can = false;
  GLKMatrix4 back = GLKMatrix4Multiply(GLKMatrix4Invert(GLKMatrix4Scale(m, 2, 3, 4), &can), GLKMatrix4Scale(m, 2, 3, 4));
  CHECK(can);
  for (int i = 0; i < 16; i++) NEAR(back.m[i], GLKMatrix4Identity.m[i], 1e-5);
  GLKMatrix3Invert(GLKMatrix3MakeScale(1, 0, 1), &can);
  CHECK(!can);
  V3(GLKMatrix4MultiplyVector3WithTranslation(GLKMatrix4MakeLookAt(0, 0, 5, 0, 0, 0, 0, 1, 0), GLKVector3Make(1, 2, 0)), 1, 2, -5);
  V3(GLKMatrix4MultiplyAndProjectVector3(GLKMatrix4MakePerspective(quarter, 2, 1, 10), GLKVector3Make(2, 1, -1)), 1, 1, -1);
  V3(GLKMatrix4MultiplyAndProjectVector3(GLKMatrix4MakePerspective(quarter, 2, 1, 10), GLKVector3Make(0, 0, -10)), 0, 0, 1);
  V3(GLKMatrix4MultiplyAndProjectVector3(GLKMatrix4MakeOrtho(0, 100, 0, 50, 1, 3), GLKVector3Make(100, 0, -2)), 1, -1, 0);
  V3(GLKMatrix4MultiplyAndProjectVector3(GLKMatrix4MakeFrustum(-2, 2, -1, 1, 1, 10), GLKVector3Make(2, 1, -1)), 1, 1, -1);
  int port[] = {10, 20, 100, 50};
  GLKVector3 at = GLKMathProject(GLKVector3Make(.5f, 0, -1), GLKMatrix4Identity, GLKMatrix4MakeOrtho(-1, 1, -1, 1, 0, 2), port);
  V3(at, 85, 45, .5);
  V3(GLKMathUnproject(at, GLKMatrix4Identity, GLKMatrix4MakeOrtho(-1, 1, -1, 1, 0, 2), port, &can), .5, 0, -1);
  CHECK(can);
  // quaternions
  GLKQuaternion q = GLKQuaternionMakeWithAngleAndAxis(quarter, 0, 0, 1), x = GLKQuaternionMakeWithAngleAndAxis(quarter, 1, 0, 0);
  V3(GLKQuaternionRotateVector3(q, GLKVector3Make(1, 0, 0)), 0, 1, 0);
  V3(GLKQuaternionRotateVector3(GLKQuaternionMultiply(x, q), GLKVector3Make(1, 0, 0)), 0, 0, 1);
  V3(GLKQuaternionAxis(q), 0, 0, 1), NEAR(GLKQuaternionAngle(GLKQuaternionSlerp(GLKQuaternionIdentity, q, .5f)), quarter / 2, 1e-5);
  for (int i = 0; i < 4; i++) {  // each of the four ways out of a matrix
    GLKQuaternion a = GLKQuaternionNormalize(GLKQuaternionMake(i == 0 ? 3 : .5f, i == 1 ? 3 : -.4f, i == 2 ? 3 : .3f, i == 3 ? 3 : .2f)), b = GLKQuaternionMakeWithMatrix4(GLKMatrix4MakeWithQuaternion(a));
    NEAR(fabsf(a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w), 1, 1e-5);
  }
  // the stack
  GLKMatrixStackRef s = GLKMatrixStackCreate(NULL);
  CHECK(CFGetTypeID(s) == GLKMatrixStackGetTypeID());
  GLKMatrixStackTranslate(s, 1, 2, 3), GLKMatrixStackPush(s), GLKMatrixStackScale(s, 2, 2, 2);
  NEAR(GLKMatrixStackSize(s), 2, 0), NEAR(GLKMatrixStackGetMatrix4(s).m00, 2, 0), NEAR(GLKMatrixStackGetMatrix3Inverse(s).m11, .5, 1e-6);
  GLKMatrixStackPop(s), GLKMatrixStackPop(s);
  NEAR(GLKMatrixStackSize(s), 1, 0), NEAR(GLKMatrixStackGetMatrix4(s).m31, 2, 0), NEAR(GLKMatrixStackGetMatrix2(s).m11, 1, 0);
  CFRelease(s);
  SAME(NSStringFromGLKVector3(GLKVector3Make(1, .5f, -2)), @"{1, 0.5, -2}"), SAME(NSStringFromGLKMatrix3(GLKMatrix3MakeWithRows(GLKVector3Make(1, 2, 3), GLKVector3Make(4, 5, 6), GLKVector3Make(7, 8, 9))), @"{{1, 2, 3}, {4, 5, 6}, {7, 8, 9}}");
  // to and from SceneKit
  SCNMatrix4 n = SCNMatrix4FromGLKMatrix4(m);
  CHECK(n.m41 == 5 && SCNMatrix4EqualToMatrix4(SCNMatrix4FromGLKMatrix4(SCNMatrix4ToGLKMatrix4(n)), n) && SCNVector3ToGLKVector3(SCNVector3FromGLKVector3(GLKVector3Make(1, 2, 3))).z == 3);
}
static UIColor *middle(NSString *source, NSArray<SKUniform *> *uniforms) {
  SKSpriteNode *n = [SKSpriteNode spriteNodeWithColor:UIColor.whiteColor size:CGSizeMake(20, 20)];
  n.shader = [SKShader shaderWithSource:source uniforms:uniforms];
  SKTexture *t = [stage textureFromNode:n];
  return dot([UIImage imageWithCGImage:t.CGImage], CGImageGetWidth(t.CGImage) / 2., CGImageGetHeight(t.CGImage) / 2.);
}
static void uniforms(void) {
  SKUniform *v = [SKUniform uniformWithName:@"u_v" floatVector3:GLKVector3Make(0, 1, 0)];
  CHECK(v.uniformType == SKUniformTypeFloatVector3 && v.vectorFloat3Value.y == 1 && v.floatVector3Value.y == 1);
  SKUniform *m = [SKUniform uniformWithName:@"u_m" floatMatrix2:(GLKMatrix2){{1, 2, 3, 4}}], *none = [SKUniform uniformWithName:@"u_none"];
  CHECK(m.uniformType == SKUniformTypeFloatMatrix2 && m.matrixFloat2x2Value.columns[1].x == 3 && m.floatMatrix2Value.m[3] == 4);
  none.floatMatrix4Value = GLKMatrix4MakeTranslation(1, 2, 3);
  CHECK(none.uniformType == SKUniformTypeFloatMatrix4 && none.matrixFloat4x4Value.columns[3].y == 2 && [[none copy] floatMatrix4Value].m32 == 3);
  none.floatMatrix3Value = GLKMatrix3Identity;
  CHECK(none.floatMatrix3Value.m22 == 1);
  CHECK(alike(middle(@"void main() { vec2 p = u_m * vec2(0.0, 0.25); gl_FragColor = vec4(u_v.xy * p.y, 0.0, 1.0); }", @[v, m]), UIColor.greenColor));
}
static void words(void) {  // of the shaders' language
  CHECK(alike(middle(@"struct Light { vec3 color; float power[2]; };\nstruct Room { Light all[2]; ivec2 size; };\n"
                      "vec3 lit(Room r, const in int which) { return r.all[which].color * r.all[which].power[r.size.x / 2]; }\n"
                      "void main() { Room r; r.size = ivec2(3, 7); r.size %= 4; r.all[1].color = vec3(0.5, 0.0, 0.0); r.all[1].power[1] = 2.0; gl_FragColor = vec4(lit(r, r.size.y - 2), 1.0); }", nil), UIColor.redColor));
  CHECK(alike(middle(@"float sum(float a[3]) { float s = 0.0; for (int i = 0; i < 3; i++) s += a[i]; a[0] = 9.0; return s; }\nvoid fill(inout float a[3], float by) { for (int i = 0; i < 3; i++) a[i] += by; }\n"
                      "void main() { float w[3]; w[0] = 0.1; w[1] = 0.1; w[2] = 0.2; fill(w, 0.2); gl_FragColor = vec4(0.0, 0.0, sum(w) * step(w[0], 0.5), 1.0); }", nil), UIColor.blueColor));
}
static void shown(void) {  // fields and numbers over a scene, and particles that a field moves
  SKScene *scene = [SKScene sceneWithSize:CGSizeMake(200, 200)];
  scene.backgroundColor = UIColor.blackColor;
  SKFieldNode *wind = [SKFieldNode linearGravityFieldWithVector:(vector_float3){9, 0, 0}];
  wind.categoryBitMask = 4;
  [scene addChild:wind];
  [stage presentScene:scene];
  int (^bright)(UIImage *, CGRect) = ^int(UIImage *i, CGRect r) {
    int n = 0;
    for (double y = r.origin.y; y < CGRectGetMaxY(r); y++) for (double x = r.origin.x; x < CGRectGetMaxX(r); x++) { CGFloat red = 0; [dot(i, x, y) getRed:&red green:NULL blue:NULL alpha:NULL]; n += red > .5; }
    return n;
  };
  CGRect above = CGRectMake(0, 0, 40, 40);
  CHECK(!bright(seen(stage), above));
  stage.showsFields = YES;
  CHECK(bright(seen(stage), above) > 20);
  stage.showsFields = NO;
  SKEmitterNode *dust = [SKEmitterNode node];
  dust.position = CGPointMake(100, 100), dust.zRotation = M_PI_2;  // its own directions are others than those of the scene
  dust.particleSize = CGSizeMake(4, 4), dust.particleBirthRate = 100, dust.numParticlesToEmit = 1, dust.particleLifetime = 10, dust.fieldBitMask = 2;
  [scene addChild:dust];
  [dust advanceSimulationTime:.5];
  CGRect r = [dust calculateAccumulatedFrame];
  NEAR(CGRectGetMidX(r), 100, .01);
  dust.fieldBitMask = 4, [dust advanceSimulationTime:.5];
  r = [dust calculateAccumulatedFrame];
  CHECK(CGRectGetMidX(r) > 200);
  NEAR(CGRectGetMidY(r), 100, .01);
  [stage presentScene:nil];
}
void numbers(void) { maths(), uniforms(), words(), shown(); }
