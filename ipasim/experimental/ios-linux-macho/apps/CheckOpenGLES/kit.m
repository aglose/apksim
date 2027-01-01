// GLKit's effects against the formulas of OpenGL ES 1.1, computed here, and its texture loader with pictures and files made on the spot.
#import <GLKit/GLKit.h>
#import <ImageIO/ImageIO.h>
#import <OpenGLES/ES2/glext.h>
#import <UIKit/UIKit.h>

static int failed;
#define CHECK(ok, ...) do { if (!(ok)) { failed++; NSLog(@"FAILED kit.m line %d: %s %@", __LINE__, #ok, [NSString stringWithFormat:@"" __VA_ARGS__]); } } while (0)
#define FINE() do { GLenum e = glGetError(); CHECK(!e, "%x", e); } while (0)
enum { SIDE = 16 };

static GLKVector4 seen(int x, int y) {
  uint8_t c[4] = {0};
  glReadPixels(x, y, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, c);
  return GLKVector4Make(c[0] / 255.f, c[1] / 255.f, c[2] / 255.f, c[3] / 255.f);
}
static BOOL like(GLKVector4 a, float r, float g, float b, float alpha) {
  return fabsf(a.x - r) < .012f && fabsf(a.y - g) < .012f && fabsf(a.z - b) < .012f && fabsf(a.w - alpha) < .012f;
}
#define SEEN(x, y, ...) do { GLKVector4 c_ = seen(x, y); CHECK(like(c_, __VA_ARGS__), "%@ and not %s", NSStringFromGLKVector4(c_), #__VA_ARGS__); } while (0)
#define ALL_OVER(...) SEEN(SIDE / 2, SIDE / 2, __VA_ARGS__)

static void target(void) {
  GLuint f, t;
  glGenFramebuffers(1, &f);
  glGenTextures(1, &t);
  glBindTexture(GL_TEXTURE_2D, t);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, SIDE, SIDE, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
  glBindFramebuffer(GL_FRAMEBUFFER, f);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, t, 0);
  glBindTexture(GL_TEXTURE_2D, 0);
  CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
  glViewport(0, 0, SIDE, SIDE);
}
// A square that fills the target, seen by the effect.
static void square(id<GLKNamedEffect> effect, BOOL coloured) {
  static const GLfloat PLACE[] = {-1, -1, 1, -1, -1, 1, 1, 1}, NORMAL[] = {0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1}, AT[] = {0, 0, 1, 0, 0, 1, 1, 1};
  static const GLfloat COLOUR[] = {1, .5f, 0, .5f, 1, .5f, 0, .5f, 1, .5f, 0, .5f, 1, .5f, 0, .5f};
  glClearColor(0, 0, 0, 0);
  glClear(GL_COLOR_BUFFER_BIT);
  [effect prepareToDraw];
  glBindBuffer(GL_ARRAY_BUFFER, 0);
  glVertexAttribPointer(GLKVertexAttribPosition, 2, GL_FLOAT, GL_FALSE, 0, PLACE);
  glVertexAttribPointer(GLKVertexAttribNormal, 3, GL_FLOAT, GL_FALSE, 0, NORMAL);
  glVertexAttribPointer(GLKVertexAttribColor, 4, GL_FLOAT, GL_FALSE, 0, COLOUR);
  glVertexAttribPointer(GLKVertexAttribTexCoord0, 2, GL_FLOAT, GL_FALSE, 0, AT);
  glVertexAttribPointer(GLKVertexAttribTexCoord1, 2, GL_FLOAT, GL_FALSE, 0, AT);
  const GLuint used[] = {GLKVertexAttribPosition, GLKVertexAttribNormal, GLKVertexAttribTexCoord0, GLKVertexAttribTexCoord1};
  for (int i = 0; i < 4; i++) glEnableVertexAttribArray(used[i]);
  if (coloured) glEnableVertexAttribArray(GLKVertexAttribColor); else glDisableVertexAttribArray(GLKVertexAttribColor);
  glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
  FINE();
}
static CGImageRef made(size_t w, size_t h, CGImageAlphaInfo info, const uint8_t *pixels, BOOL gray) CF_RETURNS_RETAINED {
  size_t each = gray ? 1 : 4;
  CGDataProviderRef data = CGDataProviderCreateWithCFData((__bridge CFDataRef)[NSData dataWithBytes:pixels length:w * h * each]);
  CGColorSpaceRef space = gray ? CGColorSpaceCreateDeviceGray() : CGColorSpaceCreateDeviceRGB();
  CGImageRef image = CGImageCreate(w, h, 8, 8 * each, w * each, space, (CGBitmapInfo)info, data, NULL, false, kCGRenderingIntentDefault);
  CGColorSpaceRelease(space);
  CGDataProviderRelease(data);
  return image;
}
// The texel of a texture at a level, read through a framebuffer.
static GLKVector4 texel(GLKTextureInfo *info, GLenum side, int level, int x, int y) {
  GLint bound = 0;
  GLuint f;
  glGetIntegerv(GL_FRAMEBUFFER_BINDING, &bound);
  glGenFramebuffers(1, &f);
  glBindFramebuffer(GL_FRAMEBUFFER, f);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, side, info.name, level);
  GLKVector4 c = seen(x, y);
  glBindFramebuffer(GL_FRAMEBUFFER, (GLuint)bound);
  glDeleteFramebuffers(1, &f);
  return c;
}
#define TEXEL(info, side, level, x, y, ...) do { GLKVector4 c_ = texel(info, side, level, x, y); CHECK(like(c_, __VA_ARGS__), "%@ and not %s", NSStringFromGLKVector4(c_), #__VA_ARGS__); } while (0)

static void light(void) {
  GLKBaseEffect *effect = [GLKBaseEffect new];
  square(effect, NO);
  ALL_OVER(1, 1, 1, 1);
  square(effect, YES);
  ALL_OVER(1, .5f, 0, .5f);
  glVertexAttrib4f(GLKVertexAttribColor, 0, 0, 0, 1);  // black is the app's own wish now
  square(effect, NO);
  ALL_OVER(0, 0, 0, 1);
  glVertexAttrib4f(GLKVertexAttribColor, 1, 1, 1, 1);
  effect.useConstantColor = GL_TRUE;
  effect.constantColor = GLKVector4Make(0, 1, .5f, 1);
  square(effect, YES);
  ALL_OVER(0, 1, .5f, 1);
  effect.transform.projectionMatrix = GLKMatrix4MakeOrtho(0, 4, -2, 2, -1, 1);  // the square is now the left quarter's middle
  square(effect, NO);
  SEEN(1, SIDE / 2, 0, 1, .5f, 1);
  SEEN(SIDE - 2, SIDE / 2, 0, 0, 0, 0);
  effect.transform.projectionMatrix = GLKMatrix4Identity;
  effect.useConstantColor = GL_FALSE;

  // From a direction 60 degrees off the normal: half of the light.
  effect.light0.enabled = GL_TRUE;
  effect.light0.position = GLKVector4Make(0, 2 * sqrtf(.75f), 1, 0);
  effect.light0.diffuseColor = GLKVector4Make(1, .5f, 0, 1);
  effect.light0.ambientColor = GLKVector4Make(0, 0, 1, 1);
  effect.material.ambientColor = GLKVector4Make(.5f, .5f, .5f, 1);
  effect.material.diffuseColor = GLKVector4Make(.8f, .8f, .8f, .25f);
  effect.lightModelAmbientColor = GLKVector4Make(.2f, 0, 0, 1);
  effect.material.emissiveColor = GLKVector4Make(0, .1f, 0, 1);
  for (int pixel = 0; pixel < 2; pixel++) {
    effect.lightingType = pixel ? GLKLightingTypePerPixel : GLKLightingTypePerVertex;
    square(effect, NO);
    ALL_OVER(.5f * .2f + .4f, .1f + .2f, .5f, .25f);
    effect.colorMaterialEnabled = GL_TRUE;  // 1, .5, 0 in place of both
    square(effect, YES);
    ALL_OVER(.2f + .5f, .1f + .125f, 0, .5f);
    effect.colorMaterialEnabled = GL_FALSE;
    // The back is dark, and light with two sides.
    effect.transform.modelviewMatrix = GLKMatrix4MakeYRotation((float)M_PI);
    square(effect, NO);
    ALL_OVER(.1f, .1f, .5f, .25f);
    effect.lightModelTwoSided = GL_TRUE;
    square(effect, NO);
    ALL_OVER(.5f, .3f, .5f, .25f);
    effect.lightModelTwoSided = GL_FALSE;
    effect.transform.modelviewMatrix = GLKMatrix4Identity;
  }
  // The highlight: the vector between the light and the viewer, who is far away, is 30 degrees off the normal.
  effect.light0.diffuseColor = effect.light0.ambientColor = GLKVector4Make(0, 0, 0, 1);
  effect.material.specularColor = GLKVector4Make(1, .5f, 0, 1);
  effect.material.shininess = 4;
  square(effect, NO);
  ALL_OVER(.1f + .5625f, .1f + .28125f, 0, .25f);
  effect.material.specularColor = effect.material.emissiveColor = GLKVector4Make(0, 0, 0, 1);
  effect.lightModelAmbientColor = GLKVector4Make(0, 0, 0, 1);

  // A point three units before the middle; its power falls with the distance.
  effect.light0.enabled = GL_FALSE;
  GLKEffectPropertyLight *point = effect.light2;
  point.enabled = GL_TRUE;
  point.diffuseColor = GLKVector4Make(1, 1, 1, 1);
  point.position = GLKVector4Make(0, 0, 3, 1);
  point.constantAttenuation = .5f, point.linearAttenuation = .25f, point.quadraticAttenuation = .0833333f;
  effect.lightingType = GLKLightingTypePerPixel;
  square(effect, NO);
  ALL_OVER(.4f, .4f, .4f, .25f);
  // As a spot of 10 degrees it reaches half a unit: the middle but not the corners, and nothing from corner to corner.
  point.constantAttenuation = 1, point.linearAttenuation = point.quadraticAttenuation = 0;
  point.spotCutoff = 10;
  square(effect, NO);
  ALL_OVER(.8f, .8f, .8f, .25f);
  SEEN(1, 1, 0, 0, 0, .25f);
  effect.lightingType = GLKLightingTypePerVertex;
  square(effect, NO);
  ALL_OVER(0, 0, 0, .25f);
  effect.lightingType = GLKLightingTypePerPixel;
  // The scene's matrix moves a light that is set after it, not one set before; the light's own matrix moves both.
  effect.transform.modelviewMatrix = GLKMatrix4MakeTranslation(5, 0, 0);
  point.position = GLKVector4Make(0, 0, 3, 1);
  effect.transform.modelviewMatrix = GLKMatrix4Identity;
  square(effect, NO);
  ALL_OVER(0, 0, 0, .25f);
  point.transform.modelviewMatrix = GLKMatrix4MakeTranslation(-5, 0, 0);
  square(effect, NO);
  ALL_OVER(.8f, .8f, .8f, .25f);
  CHECK(point.position.x == 0);

  // Fog over the distance, which leaves alpha.
  GLKBaseEffect *foggy = [GLKBaseEffect new];
  foggy.useConstantColor = GL_TRUE;
  foggy.constantColor = GLKVector4Make(1, 0, 0, .5f);
  foggy.fog.enabled = GL_TRUE;
  foggy.fog.color = GLKVector4Make(0, 0, 1, 1);
  foggy.fog.mode = GLKFogModeLinear, foggy.fog.start = 1, foggy.fog.end = 5;
  foggy.transform.modelviewMatrix = GLKMatrix4MakeTranslation(0, 0, -2);
  foggy.transform.projectionMatrix = GLKMatrix4MakeOrtho(-1, 1, -1, 1, 0, 10);
  square(foggy, NO);
  ALL_OVER(.75f, 0, .25f, .5f);
  foggy.fog.mode = GLKFogModeExp, foggy.fog.density = .25f;
  square(foggy, NO);
  ALL_OVER(expf(-.5f), 0, 1 - expf(-.5f), .5f);
  foggy.fog.mode = GLKFogModeExp2;
  square(foggy, NO);
  ALL_OVER(expf(-.25f), 0, 1 - expf(-.25f), .5f);
  effect.label = @"lamp";
  CHECK([effect.description containsString:@"lamp"]);
}

static void pictures(int version) {
  NSError *error = nil;
  // Two rows, red and green, half of it clear, the colours as they are.
  static const uint8_t two[] = {200, 0, 0, 128, 0, 200, 0, 255};
  CGImageRef image = made(1, 2, kCGImageAlphaLast, two, NO);
  GLint filter = 0;
  GLKTextureInfo *plain = [GLKTextureLoader textureWithCGImage:image options:nil error:&error];
  CHECK(plain && !error && plain.name && plain.target == GL_TEXTURE_2D && plain.width == 1 && plain.height == 2 && !plain.containsMipmaps && plain.mimapLevelCount == 1, "%@", error);
  CHECK(plain.alphaState == GLKTextureInfoAlphaStateNonPremultiplied && plain.textureOrigin == GLKTextureInfoOriginTopLeft);
  TEXEL(plain, GL_TEXTURE_2D, 0, 0, 0, .784f, 0, 0, .502f);
  TEXEL(plain, GL_TEXTURE_2D, 0, 0, 1, 0, .784f, 0, 1);
  GLint bound = 1;
  glGetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
  CHECK(!bound);  // as it was
  glBindTexture(GL_TEXTURE_2D, plain.name);
  glGetTexParameteriv(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, &filter);
  CHECK(filter == GL_LINEAR);
  glGetTexParameteriv(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, &filter);
  CHECK(filter == GL_CLAMP_TO_EDGE);
  glBindTexture(GL_TEXTURE_2D, 0);
  GLKTextureInfo *turned = [GLKTextureLoader textureWithCGImage:image options:@{GLKTextureLoaderOriginBottomLeft : @YES, GLKTextureLoaderApplyPremultiplication : @YES} error:&error];
  CHECK(turned.alphaState == GLKTextureInfoAlphaStatePremultiplied && turned.textureOrigin == GLKTextureInfoOriginBottomLeft);
  TEXEL(turned, GL_TEXTURE_2D, 0, 0, 1, .392f, 0, 0, .502f);
  CGImageRelease(image);
  static const uint8_t gray[] = {51, 102, 153, 204};
  image = made(2, 2, kCGImageAlphaNone, gray, YES);
  GLKTextureInfo *light = [GLKTextureLoader textureWithCGImage:image options:nil error:&error], *mask = [GLKTextureLoader textureWithCGImage:image options:@{GLKTextureLoaderGrayscaleAsAlpha : @YES} error:&error];
  CHECK(light && mask && light.alphaState == GLKTextureInfoAlphaStateNone && mask.alphaState == GLKTextureInfoAlphaStatePremultiplied, "%@", error);
  CGImageRelease(image);

  // Effects with them. The first row is at coordinate 0, which the square has below.
  GLKBaseEffect *effect = [GLKBaseEffect new];
  effect.useConstantColor = GL_TRUE;
  effect.constantColor = GLKVector4Make(.5f, .5f, 1, .5f);
  effect.texture2d0.name = plain.name;
  square(effect, NO);
  SEEN(3, 1, .392f, 0, 0, .251f);
  SEEN(3, SIDE - 2, 0, .392f, 0, .5f);
  effect.texture2d0.envMode = GLKTextureEnvModeReplace;
  square(effect, NO);
  SEEN(3, 1, .784f, 0, 0, .502f);
  effect.texture2d0.envMode = GLKTextureEnvModeDecal;
  square(effect, NO);
  SEEN(3, 1, .5f * .498f + .784f * .502f, .249f, .498f, .5f);
  // The second texture replaces what the first made, unless it goes first.
  effect.texture2d0.envMode = GLKTextureEnvModeModulate;
  effect.texture2d1.name = light.name;
  effect.texture2d1.envMode = GLKTextureEnvModeReplace;
  square(effect, NO);
  SEEN(1, 1, .2f, .2f, .2f, 1);
  CHECK(effect.textureOrder.count == 2);
  effect.textureOrder = @[effect.texture2d1, effect.texture2d0];
  square(effect, NO);
  SEEN(1, 1, .2f * .784f, 0, 0, .502f);
  effect.textureOrder = nil;
  effect.texture2d0.enabled = GL_FALSE;
  CHECK(effect.textureOrder.count == 1 && effect.textureOrder[0] == effect.texture2d1);
  effect.texture2d1.name = mask.name, effect.texture2d1.envMode = GLKTextureEnvModeModulate;
  square(effect, NO);
  SEEN(1, 1, 0, 0, 0, .1f);

  // Smaller levels, and sRGB, whose numbers come back linear from the shader.
  uint8_t many[4 * 4 * 4];
  for (int i = 0; i < 16; i++) many[i * 4] = i % 2 ? 255 : 0, many[i * 4 + 1] = 188, many[i * 4 + 2] = 0, many[i * 4 + 3] = 255;
  image = made(4, 4, kCGImageAlphaNoneSkipLast, many, NO);
  GLKTextureInfo *levels = [GLKTextureLoader textureWithCGImage:image options:@{GLKTextureLoaderGenerateMipmaps : @YES} error:&error];
  CHECK(levels.containsMipmaps && levels.mimapLevelCount == 3 && levels.alphaState == GLKTextureInfoAlphaStateNone, "%@", error);
  TEXEL(levels, GL_TEXTURE_2D, 2, 0, 0, .5f, .737f, 0, 1);
  GLKTextureInfo *curved = [GLKTextureLoader textureWithCGImage:image options:@{GLKTextureLoaderSRGB : @YES} error:&error];
  CHECK(curved, "%@", error);
  effect.texture2d1.name = curved.name, effect.texture2d1.envMode = GLKTextureEnvModeReplace;
  square(effect, NO);
  SEEN(1, 1, 0, .503f, 0, 1);
  NSError *no = nil;
  GLKTextureInfo *both = [GLKTextureLoader textureWithCGImage:image options:@{GLKTextureLoaderSRGB : @YES, GLKTextureLoaderGenerateMipmaps : @YES} error:&no];
  CHECK(version == 3 ? both.mimapLevelCount == 3 : !both && no.code == GLKTextureLoaderErrorMipmapUnsupported, "%@", no);
  CGImageRelease(image);
  FINE();

  // From files, and what cannot be loaded.
  UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
  format.scale = 1;
  NSArray *six = @[UIColor.redColor, UIColor.greenColor, UIColor.blueColor, UIColor.yellowColor, UIColor.cyanColor, UIColor.magentaColor];
  NSMutableArray *files = [NSMutableArray new];
  NSData *(^squares)(NSArray *, BOOL) = ^(NSArray *colours, BOOL across) {
    CGSize size = across ? CGSizeMake(8 * colours.count, 8) : CGSizeMake(8, 8 * colours.count);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size format:format] PNGDataWithActions:^(UIGraphicsImageRendererContext *c) {
      for (NSUInteger i = 0; i < colours.count; i++) { [(UIColor *)colours[i] setFill]; [c fillRect:across ? CGRectMake(8 * i, 0, 8, 8) : CGRectMake(0, 8 * i, 8, 8)]; }
    }];
  };
  for (NSUInteger i = 0; i < 6; i++) {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"side%lu.png", (unsigned long)i]];
    [squares(@[six[i]], NO) writeToFile:path atomically:YES];
    [files addObject:i % 2 ? path : [NSURL fileURLWithPath:path]];
  }
  GLKTextureInfo *file = [GLKTextureLoader textureWithContentsOfFile:files[1] options:nil error:&error];
  CHECK(file.width == 8, "%@", error);
  TEXEL(file, GL_TEXTURE_2D, 0, 4, 4, 0, 1, 0, 1);
  NSString *column = [NSTemporaryDirectory() stringByAppendingPathComponent:@"column.png"], *line = [NSTemporaryDirectory() stringByAppendingPathComponent:@"line.png"];
  [squares(six, NO) writeToFile:column atomically:YES];
  [squares(six, YES) writeToFile:line atomically:YES];
  GLKTextureInfo *cubes[] = {[GLKTextureLoader cubeMapWithContentsOfFiles:files options:nil error:&error], [GLKTextureLoader cubeMapWithContentsOfFile:column options:nil error:&error],
                             [GLKTextureLoader cubeMapWithContentsOfURL:[NSURL fileURLWithPath:line] options:@{GLKTextureLoaderGenerateMipmaps : @YES} error:&error]};
  for (int i = 0; i < 3; i++) {
    CHECK(cubes[i].target == GL_TEXTURE_CUBE_MAP && cubes[i].width == 8 && cubes[i].height == 8, "%d %@", i, error);
    TEXEL(cubes[i], GL_TEXTURE_CUBE_MAP_POSITIVE_X, 0, 4, 4, 1, 0, 0, 1);
    TEXEL(cubes[i], GL_TEXTURE_CUBE_MAP_NEGATIVE_Y, 0, 1, 7, 1, 1, 0, 1);
    TEXEL(cubes[i], GL_TEXTURE_CUBE_MAP_NEGATIVE_Z, 0, 7, 1, 1, 0, 1, 1);
  }
  NSData *text = [@"no picture" dataUsingEncoding:NSUTF8StringEncoding];
#define REFUSED(Code, ...) do { NSError *e_ = nil; CHECK(![GLKTextureLoader __VA_ARGS__ options:nil error:&e_] && e_.code == GLKTextureLoaderError##Code && [e_.domain isEqual:GLKTextureLoaderErrorDomain] && e_.userInfo[GLKTextureLoaderErrorKey], "%@", e_); } while (0)
  REFUSED(FileOrURLNotFound, textureWithContentsOfFile:@"/nowhere.png");
  REFUSED(UnknownFileType, textureWithContentsOfData:text);
  REFUSED(InvalidNSData, textureWithContentsOfData:NSData.data);
  REFUSED(UnsupportedCubeMapDimensions, cubeMapWithContentsOfFile:files[1]);
  REFUSED(CubeMapInvalidNumFiles, cubeMapWithContentsOfFiles:@[files[0]]);
  NSArray *odd = @[@1, @2, @3, @4, @5, @6];
  REFUSED(UnknownPathType, cubeMapWithContentsOfFiles:odd);
  REFUSED(FileOrURLNotFound, textureWithName:@"nothing" scaleFactor:1 bundle:nil);
  FINE();

  // PVR files: version 3 with three levels of plain pixels, version 2 with PVRTC's blocks, damaged ones.
  uint32_t three[13] = {0x03525650, 2, 0x61626772, 0x08080808, 0, 0, 4, 4, 1, 1, 1, 3, 0};
  NSMutableData *pvr = [NSMutableData dataWithBytes:three length:sizeof three];
  for (int i = 0; i < 16 + 4 + 1; i++) [pvr appendBytes:i < 16 ? "\xff\0\0\xff" : i < 20 ? "\0\xff\0\xff" : "\0\0\xff\xff" length:4];
  GLKTextureInfo *own = [GLKTextureLoader textureWithContentsOfData:pvr options:nil error:&error];
  CHECK(own.mimapLevelCount == 3 && own.width == 4 && own.alphaState == GLKTextureInfoAlphaStatePremultiplied, "%@", error);
  TEXEL(own, GL_TEXTURE_2D, 0, 3, 3, 1, 0, 0, 1);
  TEXEL(own, GL_TEXTURE_2D, 1, 1, 1, 0, 1, 0, 1);
  TEXEL(own, GL_TEXTURE_2D, 2, 0, 0, 0, 0, 1, 1);
  REFUSED(DataPreprocessingFailure, textureWithContentsOfData:[pvr subdataWithRange:NSMakeRange(0, pvr.length - 1)]);
  NSString *stored = [NSTemporaryDirectory() stringByAppendingPathComponent:@"three.pvr"];
  [pvr writeToFile:stored atomically:YES];
  REFUSED(UnsupportedTextureTarget, cubeMapWithContentsOfFile:stored);
  for (int field = 1; field < 13; field++) {  // each of the header's numbers as large as it can be
    NSMutableData *bad = [pvr mutableCopy];
    memset((uint8_t *)bad.mutableBytes + field * 4, 0xff, 4);
    [GLKTextureLoader textureWithContentsOfData:bad options:nil error:nil];
    memset((uint8_t *)bad.mutableBytes + field * 4, 0, 4);
    [GLKTextureLoader textureWithContentsOfData:bad options:nil error:nil];
  }
  uint32_t older[13] = {52, 8, 8, 0, 0x8000 | 0x19, 32, 4, 0, 0, 0, 1, 0x21525650, 1};
  NSMutableData *blocks = [NSMutableData dataWithBytes:older length:sizeof older];
  // Four blocks of one colour each way: opaque, 5 bits of red and blue, the second colour the same.
  for (int i = 0; i < 4; i++) { uint8_t block[8] = {0, 0, 0, 0, 0, 0xfc, 0, 0xfc}; [blocks appendBytes:block length:8]; }
  GLKTextureInfo *packed = [GLKTextureLoader textureWithContentsOfData:blocks options:nil error:&error];
  CHECK(packed.width == 8 && packed.name, "%@", error);
  effect.texture2d1.name = packed.name;
  square(effect, NO);
  ALL_OVER(1, 0, 0, 1);
  FINE();

  // The box around the viewer, who looks along -z, and turned to the right along +x.
  GLKSkyboxEffect *sky = [GLKSkyboxEffect new];
  sky.textureCubeMap.name = cubes[0].name;
  sky.transform.projectionMatrix = GLKMatrix4MakePerspective((float)M_PI_2, 1, .1f, 100);
  sky.xSize = sky.ySize = sky.zSize = 20;
  sky.center = GLKVector3Make(0, 0, 1);
  glEnable(GL_CULL_FACE);
  [sky prepareToDraw];
  [sky draw];
  ALL_OVER(1, 0, 1, 1);
  sky.transform.modelviewMatrix = GLKMatrix4MakeYRotation((float)M_PI_2);
  [sky prepareToDraw];
  [sky draw];
  ALL_OVER(1, 0, 0, 1);
  sky.transform.modelviewMatrix = GLKMatrix4MakeXRotation((float)-M_PI_2);  // up
  [sky prepareToDraw];
  [sky draw];
  ALL_OVER(0, 0, 1, 1);
  glDisable(GL_CULL_FACE);
  FINE();

  // A mirror that faces the viewer shows what is behind them, and one at 45 degrees what is above.
  GLKReflectionMapEffect *mirror = [GLKReflectionMapEffect new];
  mirror.textureCubeMap.name = cubes[0].name;
  mirror.transform.projectionMatrix = GLKMatrix4MakePerspective(.2f, 1, .1f, 100);
  mirror.transform.modelviewMatrix = GLKMatrix4MakeTranslation(0, 0, -5);
  square(mirror, NO);
  ALL_OVER(0, 1, 1, 1);
  mirror.transform.modelviewMatrix = GLKMatrix4RotateX(mirror.transform.modelviewMatrix, (float)-M_PI_4);
  square(mirror, NO);
  ALL_OVER(0, 0, 1, 1);
  FINE();
}

// On a thread of its own with a context of the group: the texture is there in this one.
static void later(EAGLContext *context) {
  static const uint8_t one[] = {0, 0, 255, 255};
  CGImageRef image = made(1, 1, kCGImageAlphaLast, one, NO);
  GLKTextureLoader *loader = [[GLKTextureLoader alloc] initWithSharegroup:context.sharegroup];
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  dispatch_queue_t queue = dispatch_queue_create("answers", NULL);
  __block GLKTextureInfo *got = nil;
  __block NSError *wrong = nil;
  [loader textureWithCGImage:image options:nil queue:queue completionHandler:^(GLKTextureInfo *info, NSError *error) { got = info, wrong = error; dispatch_semaphore_signal(done); }];
  CGImageRelease(image);
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  CHECK(got && !wrong, "%@", wrong);
  TEXEL(got, GL_TEXTURE_2D, 0, 0, 0, 0, 0, 1, 1);
  [loader textureWithContentsOfFile:@"/nowhere" options:nil queue:queue completionHandler:^(GLKTextureInfo *info, NSError *error) { got = info, wrong = error; dispatch_semaphore_signal(done); }];
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  CHECK(!got && wrong.code == GLKTextureLoaderErrorFileOrURLNotFound, "%@", wrong);
  CHECK(EAGLContext.currentContext == context);
}

// What needs no OpenGL ES.
int check_kit_alone(void) {
  NSError *error = nil;
  CHECK(!EAGLContext.currentContext);
  CHECK(![GLKTextureLoader textureWithContentsOfData:NSData.data options:nil error:&error] && error.code == GLKTextureLoaderErrorInvalidEAGLContext, "%@", error);
  GLKBaseEffect *effect = [GLKBaseEffect new];
  [effect prepareToDraw];
  GLKSkyboxEffect *sky = [GLKSkyboxEffect new];
  [sky prepareToDraw];
  [sky draw];
  CHECK(effect.light1.spotCutoff == 180 && effect.light0.position.z == 1 && effect.light0.constantAttenuation == 1 && effect.light0.spotDirection.z == -1);
  CHECK(effect.texture2d0.enabled && effect.texture2d0.envMode == GLKTextureEnvModeModulate && effect.texture2d0.target == GLKTextureTarget2D && sky.textureCubeMap.target == GLKTextureTargetCubeMap);
  CHECK(!effect.useConstantColor && !effect.colorMaterialEnabled && !effect.lightModelTwoSided && effect.textureOrder.count == 2);
  effect.transform.modelviewMatrix = GLKMatrix4MakeScale(2, 4, 1);
  CHECK(fabsf(effect.transform.normalMatrix.m00 - .5f) < 1e-5f && fabsf(effect.transform.normalMatrix.m11 - .25f) < 1e-5f);
  return failed;
}
int check_kit(int version) {
  EAGLContext *context = [[EAGLContext alloc] initWithAPI:version == 3 ? kEAGLRenderingAPIOpenGLES3 : kEAGLRenderingAPIOpenGLES2];
  EAGLContext *before = EAGLContext.currentContext;
  [EAGLContext setCurrentContext:context];
  target();
  light();
  pictures(version);
  later(context);
  [EAGLContext setCurrentContext:before];
  return failed;
}
