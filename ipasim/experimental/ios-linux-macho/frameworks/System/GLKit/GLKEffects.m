// GLKit's effects. prepareToDraw writes the shader that the effect's properties ask for, in GLSL ES 1.00, which contexts of versions 2 and 3
// both take, keeps it with the context and gives it the numbers. Light, fog and textures are computed as the specification of OpenGL ES 1.1
// says (2.12, 3.7 and 3.8), the reflection as OpenGL 2.1 does (2.11.4).
#import <GLKit/GLKEffects.h>
#import <OpenGLES/EAGL.h>
#import <objc/runtime.h>
#include "apx.h"
#include <math.h>

@interface GLKEffectPropertyLight ()
@property(nonatomic, weak) GLKEffectPropertyTransform *_apxScene;  // of the effect
- (GLKVector4)_apxPlace;
- (GLKVector3)_apxDirection;
@end

@implementation GLKEffectProperty
@end

@implementation GLKEffectPropertyTransform
- (instancetype)init {
  if ((self = [super init])) _modelviewMatrix = _projectionMatrix = GLKMatrix4Identity;
  return self;
}
- (GLKMatrix3)normalMatrix { return GLKMatrix3InvertAndTranspose(GLKMatrix4GetMatrix3(_modelviewMatrix), NULL); }
@end

// UNDOCUMENTED: colours. An enabled light is white; the specification has that for the first light only, the others black.
@implementation GLKEffectPropertyLight { GLKVector4 _place; GLKVector3 _way; }  // position and spotDirection as the scene's matrix moved them
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _transform = [GLKEffectPropertyTransform new];
  _position = _place = GLKVector4Make(0, 0, 1, 0);
  _spotDirection = _way = GLKVector3Make(0, 0, -1);
  _ambientColor = GLKVector4Make(0, 0, 0, 1);
  _diffuseColor = _specularColor = GLKVector4Make(1, 1, 1, 1);
  _spotCutoff = 180;
  _constantAttenuation = 1;
  return self;
}
// The scene's matrix counts as it is when these are set, the light's own as it is when something is drawn. An app that gives the light the
// effect's transform means it once.
- (void)setPosition:(GLKVector4)position {
  _position = position;
  _place = self._apxScene ? GLKMatrix4MultiplyVector4(self._apxScene.modelviewMatrix, position) : position;
}
- (void)setSpotDirection:(GLKVector3)way {
  _spotDirection = way;
  _way = self._apxScene ? GLKMatrix4MultiplyVector3(self._apxScene.modelviewMatrix, way) : way;
}
- (GLKVector4)_apxPlace { return _transform && _transform != self._apxScene ? GLKMatrix4MultiplyVector4(_transform.modelviewMatrix, _place) : _place; }
- (GLKVector3)_apxDirection { return _transform && _transform != self._apxScene ? GLKMatrix4MultiplyVector3(_transform.modelviewMatrix, _way) : _way; }
@end

@implementation GLKEffectPropertyMaterial
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _ambientColor = GLKVector4Make(.2f, .2f, .2f, 1);  // the specification's
  _diffuseColor = GLKVector4Make(.8f, .8f, .8f, 1);
  _specularColor = _emissiveColor = GLKVector4Make(0, 0, 0, 1);
  return self;
}
@end

@implementation GLKEffectPropertyTexture
- (instancetype)init {
  if ((self = [super init])) _enabled = GL_TRUE, _target = GLKTextureTarget2D, _envMode = GLKTextureEnvModeModulate;
  return self;
}
@end

// The page says that fog is on to begin with, which would hide what every app draws that does not know of it: here it is off.
@implementation GLKEffectPropertyFog
- (instancetype)init {
  if ((self = [super init])) _mode = GLKFogModeExp, _density = 1, _end = 1;
  return self;
}
@end

#define NAMES(X) X(modelview) X(projection) X(normals) X(reflects) X(constant) X(sceneAmbient) X(ambient) X(diffuse) X(specular) X(emission) X(shininess) \
  X(place) X(way) X(edge) X(focus) X(fall) X(lightAmbient) X(lightDiffuse) X(lightSpecular) X(fogColour) X(fog) X(picture0) X(picture1) X(picture2) X(middle) X(size)
#define X(n) U_##n,
enum { NAMES(X) UNIFORMS };
#undef X
#define X(n) #n,
static const char *const UNIFORM[] = {NAMES(X)};
#undef X

@interface ApxGLKProgram : NSObject { @public GLuint name; GLint at[UNIFORMS]; } @end
@implementation ApxGLKProgram @end

static GLuint compiled(GLenum kind, NSString *text) {
  GLuint shader = glCreateShader(kind);
  const char *c = text.UTF8String;
  GLint ok = 0;
  glShaderSource(shader, 1, &c, NULL);
  glCompileShader(shader);
  glGetShaderiv(shader, GL_COMPILE_STATUS, &ok);
  if (ok) return shader;
  char log[800] = "";
  glGetShaderInfoLog(shader, sizeof log, NULL, log);
  NSLog(@"GLKit: an effect's shader was not accepted: %s", log);
  glDeleteShader(shader);
  return 0;
}

// Programs stay with the context they were made in: it is what is sure to live as long as they do. Effects of the same kind share one,
// so each gives it all its numbers when it is prepared.
static ApxGLKProgram *program(NSString *key, void (^write)(NSMutableString *vertex, NSMutableString *fragment)) {
  static NSMapTable<EAGLContext *, NSMutableDictionary *> *all;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ all = [NSMapTable weakToStrongObjectsMapTable]; });
  EAGLContext *context = EAGLContext.currentContext;
  if (!context) return nil;
  NSMutableDictionary *mine;
  @synchronized(all) {
    if (!(mine = [all objectForKey:context])) [all setObject:mine = [NSMutableDictionary new] forKey:context];
    if (mine[key]) return mine[key] == NSNull.null ? nil : mine[key];
  }
  NSMutableString *vertex = [NSMutableString new], *fragment = [NSMutableString new];
  write(vertex, fragment);
  GLuint a = compiled(GL_VERTEX_SHADER, vertex), b = a ? compiled(GL_FRAGMENT_SHADER, fragment) : 0;
  ApxGLKProgram *made = nil;
  if (a && b) {
    static const char *const ATTRIBUTE[] = {"position", "normal", "color", "coordinate0", "coordinate1"};
    GLint ok = 0;
    made = [ApxGLKProgram new];
    made->name = glCreateProgram();
    glAttachShader(made->name, a);
    glAttachShader(made->name, b);
    for (GLuint i = 0; i < 5; i++) glBindAttribLocation(made->name, i, ATTRIBUTE[i]);
    glLinkProgram(made->name);
    glGetProgramiv(made->name, GL_LINK_STATUS, &ok);
    if (ok) for (int i = 0; i < UNIFORMS; i++) made->at[i] = glGetUniformLocation(made->name, UNIFORM[i]);
    else glDeleteProgram(made->name), made = nil;
  }
  if (a) glDeleteShader(a);
  if (b) glDeleteShader(b);
  if (!made) apx_gap("GLKit: the shader of an effect was not accepted");
  @synchronized(all) { mine[key] = made ?: (id)NSNull.null; }
  return made;
}

static void bind(GLuint unit, GLKEffectPropertyTexture *texture) {
  GLint active = GL_TEXTURE0;
  glGetIntegerv(GL_ACTIVE_TEXTURE, &active);
  glActiveTexture(GL_TEXTURE0 + unit);
  glBindTexture(texture.target == GLKTextureTargetCubeMap ? GL_TEXTURE_CUBE_MAP : GL_TEXTURE_2D, texture.name);
  glActiveTexture((GLenum)active);
}
static NSString *named(id effect, NSString *label) { return [NSString stringWithFormat:@"<%@: %p; label = %@>", [effect class], effect, label ?: @"(none)"]; }

static NSString *const PRECISION = @"#ifdef GL_FRAGMENT_PRECISION_HIGH\nprecision highp float;\n#else\nprecision mediump float;\n#endif\n";
// 0 to the power of 0 is 1 in the specification of the light and undefined in the language.
static NSString *const HELPERS = @"vec3 unit(vec3 v) { float l = length(v); return l > 0.0 ? v / l : v; }\n"
                                  "float power(float x, float y) { return y == 0.0 ? 1.0 : x > 0.0 ? pow(x, y) : 0.0; }\n";

@interface GLKBaseEffect ()
- (NSArray<GLKEffectPropertyTexture *> *)_apxTextures;  // of the effect, by the number of the unit
- (GLKMatrix3)_apxReflects;
@end

// UNDOCUMENTED: constantColor is white, and so are vertices without a colour: OpenGL ES 1.1's current colour, where version 2 has black.
// A context gets that white once, when an effect first draws in it with colours for the vertices; a colour that the app sets later stays, black too.
@implementation GLKBaseEffect { NSArray<GLKEffectPropertyLight *> *_lights; }
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _transform = [GLKEffectPropertyTransform new];
  _light0 = [GLKEffectPropertyLight new], _light1 = [GLKEffectPropertyLight new], _light2 = [GLKEffectPropertyLight new];
  _lights = @[_light0, _light1, _light2];
  for (GLKEffectPropertyLight *light in _lights) light._apxScene = _transform;
  _material = [GLKEffectPropertyMaterial new];
  _texture2d0 = [GLKEffectPropertyTexture new], _texture2d1 = [GLKEffectPropertyTexture new];
  _fog = [GLKEffectPropertyFog new];
  _lightModelAmbientColor = GLKVector4Make(.2f, .2f, .2f, 1);
  _constantColor = GLKVector4Make(1, 1, 1, 1);
  return self;
}
- (NSString *)description { return named(self, _label); }
- (NSArray<GLKEffectPropertyTexture *> *)_apxTextures { return @[_texture2d0, _texture2d1]; }
- (GLKMatrix3)_apxReflects { return GLKMatrix3Identity; }
- (NSArray<GLKEffectPropertyTexture *> *)textureOrder {
  if (_textureOrder) return _textureOrder;
  NSMutableArray *all = [NSMutableArray new];
  for (GLKEffectPropertyTexture *texture in self._apxTextures) if (texture.enabled) [all addObject:texture];
  return all;
}

- (void)prepareToDraw {
  if (!EAGLContext.currentContext) return;
  NSArray<GLKEffectPropertyTexture *> *textures = self._apxTextures;
  int kind[3], lights = 0, stages[3], units[3], steps = 0;  // kind: 0 off, 1 from a direction, 2 from a point, 3 a spot
  for (int i = 0; i < 3; i++) {
    GLKEffectPropertyLight *light = _lights[(NSUInteger)i];
    kind[i] = !light.enabled ? 0 : light._apxPlace.w == 0 ? 1 : light.spotCutoff >= 180 ? 2 : 3;
    lights += kind[i] != 0;
  }
  // A texture without a name is left out: it is on to begin with, and there is nothing in it.
  for (GLKEffectPropertyTexture *texture in self.textureOrder) {
    NSUInteger unit = [textures indexOfObjectIdenticalTo:texture];
    if (unit == NSNotFound || !texture.enabled || !texture.name || steps == 3) continue;
    BOOL again = NO;
    for (int i = 0; i < steps; i++) again |= units[i] == (int)unit;
    if (again) continue;
    units[steps] = (int)unit;
    stages[steps++] = (texture.target == GLKTextureTargetCubeMap ? 4 : 0) | (texture.envMode & 3);
  }
  BOOL perPixel = lights && _lightingType == GLKLightingTypePerPixel, both = lights && _lightModelTwoSided, reflects = NO, coloured = !lights || _colorMaterialEnabled;
  int fog = _fog.enabled ? _fog.mode == GLKFogModeLinear ? 3 : _fog.mode == GLKFogModeExp2 ? 2 : 1 : 0;
  NSMutableString *key = [NSMutableString stringWithFormat:@"%d%d%d %d%d%d%d %d", kind[0], kind[1], kind[2], perPixel, both, coloured, _useConstantColor != 0, fog];
  for (int i = 0; i < steps; i++) { [key appendFormat:@" %d:%d", units[i], stages[i]]; reflects |= units[i] == 2; }

  const int *kinds = kind, *unit = units, *stage = stages;
  ApxGLKProgram *p = program(key, ^(NSMutableString *vertex, NSMutableString *fragment) {
    NSMutableString *light = [NSMutableString new];
    if (lights) {
      [light appendString:HELPERS];
      [light appendString:@"uniform vec4 sceneAmbient, ambient, diffuse, specular, emission, place[3], lightAmbient[3], lightDiffuse[3], lightSpecular[3];\n"
                           "uniform vec3 way[3], fall[3];\nuniform float shininess, edge[3], focus[3];\n"
                           "vec4 lit(vec3 at, vec3 n, vec4 paint) {\n"];
      [light appendString:coloured ? @"  vec4 dark = paint, bright = paint;\n" : @"  vec4 dark = ambient, bright = diffuse;\n"];
      [light appendString:@"  vec3 sum = emission.rgb + dark.rgb * sceneAmbient.rgb, l;\n  float k, d;\n"];
      for (int i = 0; i < 3; i++) {
        if (!kinds[i]) continue;
        if (kinds[i] == 1) [light appendFormat:@"  l = unit(place[%d].xyz); k = 1.0;\n", i];
        else [light appendFormat:@"  l = place[%d].xyz / place[%d].w - at; d = length(l); l = unit(l);\n"
                                  "  k = 1.0 / max(fall[%d].x + fall[%d].y * d + fall[%d].z * d * d, 1.0e-6);\n", i, i, i, i, i];
        if (kinds[i] == 3) [light appendFormat:@"  d = dot(-l, unit(way[%d])); k *= d < edge[%d] ? 0.0 : power(max(d, 0.0), focus[%d]);\n", i, i, i];
        [light appendFormat:@"  d = max(dot(n, l), 0.0);\n  sum += k * (dark.rgb * lightAmbient[%d].rgb + d * bright.rgb * lightDiffuse[%d].rgb);\n"
                             "  if (d > 0.0) sum += k * power(max(dot(n, unit(l + vec3(0.0, 0.0, 1.0))), 0.0), shininess) * specular.rgb * lightSpecular[%d].rgb;\n", i, i, i];
      }
      [light appendString:@"  return vec4(clamp(sum, 0.0, 1.0), clamp(bright.a, 0.0, 1.0));\n}\n"];
    }
    NSMutableString *between = [NSMutableString stringWithString:@"varying vec4 colour;\n"];
    if (perPixel) [between appendString:@"varying vec3 at, facing;\n"];
    else if (both) [between appendString:@"varying vec4 behind;\n"];
    if (fog) [between appendString:@"varying float away;\n"];
    if (reflects) [between appendString:@"varying vec3 mirrored;\n"];
    for (int i = 0; i < steps; i++) if (unit[i] < 2) [between appendFormat:@"varying vec4 coordinates%d;\n", unit[i]];

    [vertex appendString:@"attribute vec4 position, color, coordinate0, coordinate1;\nattribute vec3 normal;\nuniform mat4 modelview, projection;\nuniform mat3 normals, reflects;\nuniform vec4 constant;\n"];
    [vertex appendString:between];
    if (lights && !perPixel) [vertex appendString:light];
    else if (reflects || perPixel) [vertex appendString:HELPERS];
    [vertex appendFormat:@"void main() {\n  vec4 eye = modelview * position;\n  gl_Position = projection * eye;\n  vec4 paint = %@;\n", _useConstantColor ? @"constant" : @"color"];
    if (lights || reflects) [vertex appendString:@"  vec3 place3 = eye.xyz / (eye.w == 0.0 ? 1.0 : eye.w), n = unit(normals * normal);\n"];
    if (perPixel) [vertex appendString:@"  at = place3; facing = n; colour = paint;\n"];
    else if (lights) [vertex appendFormat:@"  colour = lit(place3, n, paint);\n%@", both ? @"  behind = lit(place3, -n, paint);\n" : @""];
    else [vertex appendString:@"  colour = clamp(paint, 0.0, 1.0);\n"];
    if (fog) [vertex appendString:@"  away = abs(eye.z);\n"];
    if (reflects) [vertex appendString:@"  mirrored = reflect(unit(place3), unit(reflects * n));\n"];
    for (int i = 0; i < steps; i++) if (unit[i] < 2) [vertex appendFormat:@"  coordinates%d = coordinate%d;\n", unit[i], unit[i]];
    [vertex appendString:@"}\n"];

    [fragment appendString:PRECISION];
    [fragment appendString:between];
    if (perPixel) [fragment appendString:light];
    if (fog) [fragment appendString:@"uniform vec4 fogColour;\nuniform vec3 fog;\n"];
    for (int i = 0; i < steps; i++) [fragment appendFormat:@"uniform sampler%@ picture%d;\n", stage[i] & 4 ? @"Cube" : @"2D", unit[i]];
    [fragment appendString:@"void main() {\n"];
    if (perPixel) [fragment appendFormat:@"  vec4 c = lit(at, unit(%@), colour), t;\n", both ? @"gl_FrontFacing ? facing : -facing" : @"facing"];
    else [fragment appendFormat:@"  vec4 c = %@, t;\n", both ? @"gl_FrontFacing ? colour : behind" : @"colour"];
    for (int i = 0; i < steps; i++) {
      NSString *where = unit[i] == 2 ? stage[i] & 4 ? @"mirrored" : @"mirrored.xy" : [NSString stringWithFormat:@"coordinates%d.%@", unit[i], stage[i] & 4 ? @"xyz" : @"xy"];
      [fragment appendFormat:@"  t = texture%@(picture%d, %@);\n", stage[i] & 4 ? @"Cube" : @"2D", unit[i], where];
      switch (stage[i] & 3) {
        case GLKTextureEnvModeReplace: [fragment appendString:@"  c = t;\n"]; break;
        case GLKTextureEnvModeDecal: [fragment appendString:@"  c.rgb = mix(c.rgb, t.rgb, t.a);\n"]; break;
        default: [fragment appendString:@"  c *= t;\n"];
      }
    }
    if (fog) [fragment appendFormat:@"  c.rgb = mix(fogColour.rgb, c.rgb, clamp(%@, 0.0, 1.0));\n",
              fog == 3 ? @"(fog.z - away) / (fog.z == fog.y ? 1.0e-6 : fog.z - fog.y)" : fog == 2 ? @"exp(-(fog.x * away) * (fog.x * away))" : @"exp(-fog.x * away)"];
    [fragment appendString:@"  gl_FragColor = c;\n}\n"];
  });
  if (!p) return;
  const GLint *at = p->at;
  glUseProgram(p->name);
  GLKMatrix4 modelview = _transform.modelviewMatrix, projection = _transform.projectionMatrix;
  GLKMatrix3 normals = _transform.normalMatrix, mirror = self._apxReflects;
  glUniformMatrix4fv(at[U_modelview], 1, GL_FALSE, modelview.m);
  glUniformMatrix4fv(at[U_projection], 1, GL_FALSE, projection.m);
  glUniformMatrix3fv(at[U_normals], 1, GL_FALSE, normals.m);
  glUniformMatrix3fv(at[U_reflects], 1, GL_FALSE, mirror.m);
  glUniform4fv(at[U_constant], 1, _constantColor.v);
  if (!_useConstantColor && coloured) {
    static char whitened;
    EAGLContext *context = EAGLContext.currentContext;
    GLfloat now[4] = {0};
    if (context && !objc_getAssociatedObject(context, &whitened)) {
      objc_setAssociatedObject(context, &whitened, @YES, OBJC_ASSOCIATION_RETAIN);
      glGetVertexAttribfv(GLKVertexAttribColor, GL_CURRENT_VERTEX_ATTRIB, now);
      if (now[0] == 0 && now[1] == 0 && now[2] == 0 && now[3] == 1) glVertexAttrib4f(GLKVertexAttribColor, 1, 1, 1, 1);
    }
  }
  if (lights) {
    GLKVector4 place[3], dark[3], bright[3], shine[3];
    GLKVector3 way[3], fall[3];
    GLfloat edge[3], focus[3];
    for (int i = 0; i < 3; i++) {
      GLKEffectPropertyLight *l = _lights[(NSUInteger)i];
      place[i] = l._apxPlace, way[i] = l._apxDirection, dark[i] = l.ambientColor, bright[i] = l.diffuseColor, shine[i] = l.specularColor;
      fall[i] = GLKVector3Make(l.constantAttenuation, l.linearAttenuation, l.quadraticAttenuation);
      edge[i] = cosf(GLKMathDegreesToRadians(l.spotCutoff)), focus[i] = l.spotExponent;
    }
    glUniform4fv(at[U_place], 3, place[0].v);
    glUniform3fv(at[U_way], 3, way[0].v);
    glUniform3fv(at[U_fall], 3, fall[0].v);
    glUniform1fv(at[U_edge], 3, edge);
    glUniform1fv(at[U_focus], 3, focus);
    glUniform4fv(at[U_lightAmbient], 3, dark[0].v);
    glUniform4fv(at[U_lightDiffuse], 3, bright[0].v);
    glUniform4fv(at[U_lightSpecular], 3, shine[0].v);
    GLKVector4 a = _material.ambientColor, d = _material.diffuseColor, s = _material.specularColor, e = _material.emissiveColor;
    glUniform4fv(at[U_ambient], 1, a.v);
    glUniform4fv(at[U_diffuse], 1, d.v);
    glUniform4fv(at[U_specular], 1, s.v);
    glUniform4fv(at[U_emission], 1, e.v);
    glUniform1f(at[U_shininess], _material.shininess);
    glUniform4fv(at[U_sceneAmbient], 1, _lightModelAmbientColor.v);
  }
  if (fog) {
    GLKVector4 colour = _fog.color;
    glUniform4fv(at[U_fogColour], 1, colour.v);
    glUniform3f(at[U_fog], _fog.density, _fog.start, _fog.end);
  }
  for (int i = 0; i < steps; i++) {
    bind((GLuint)units[i], textures[(NSUInteger)units[i]]);
    glUniform1i(at[U_picture0 + units[i]], units[i]);
  }
}
@end

@implementation GLKReflectionMapEffect
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _textureCubeMap = [GLKEffectPropertyTexture new];
  _textureCubeMap.target = GLKTextureTargetCubeMap;
  _matrix = GLKMatrix3Identity;
  return self;
}
- (NSArray<GLKEffectPropertyTexture *> *)_apxTextures { return @[self.texture2d0, self.texture2d1, _textureCubeMap]; }
- (GLKMatrix3)_apxReflects { return _matrix; }
- (void)prepareToDraw { [super prepareToDraw]; }
@end

// UNDOCUMENTED: a box begins with sides of 1. A face shows its picture whole, whatever the sides are, and a direction from the middle is the
// one that the cube map has there: +x is its first picture. Seen from within, the triangles are front faces.
@implementation GLKSkyboxEffect
- (instancetype)init {
  if (!(self = [super init])) return nil;
  _xSize = _ySize = _zSize = 1;
  _transform = [GLKEffectPropertyTransform new];
  _textureCubeMap = [GLKEffectPropertyTexture new];
  _textureCubeMap.target = GLKTextureTargetCubeMap;
  return self;
}
- (NSString *)description { return named(self, _label); }
- (void)prepareToDraw {
  if (!EAGLContext.currentContext) return;
  ApxGLKProgram *p = program(@"sky", ^(NSMutableString *vertex, NSMutableString *fragment) {
    [vertex appendString:@"attribute vec3 position;\nuniform mat4 modelview, projection;\nuniform vec3 middle, size;\nvarying vec3 at;\n"
                          "void main() { at = position; gl_Position = projection * (modelview * vec4(middle + position * size, 1.0)); }\n"];
    [fragment appendString:PRECISION];
    [fragment appendString:@"uniform samplerCube picture0;\nvarying vec3 at;\nvoid main() { gl_FragColor = textureCube(picture0, at); }\n"];
  });
  if (!p) return;
  glUseProgram(p->name);
  GLKMatrix4 modelview = _transform.modelviewMatrix, projection = _transform.projectionMatrix;
  glUniformMatrix4fv(p->at[U_modelview], 1, GL_FALSE, modelview.m);
  glUniformMatrix4fv(p->at[U_projection], 1, GL_FALSE, projection.m);
  glUniform3fv(p->at[U_middle], 1, _center.v);
  glUniform3f(p->at[U_size], _xSize, _ySize, _zSize);
  glUniform1i(p->at[U_picture0], 0);
  bind(0, _textureCubeMap);
}
- (void)draw {
  if (!EAGLContext.currentContext || !_textureCubeMap.enabled || !_textureCubeMap.name) return;
  static const GLfloat a = .5f, BOX[14][3] = {{a, a, a}, {a, -a, a}, {-a, a, a}, {-a, -a, a}, {-a, -a, -a}, {a, -a, a}, {a, -a, -a},
                                              {a, a, a}, {a, a, -a}, {-a, a, a}, {-a, a, -a}, {-a, -a, -a}, {a, a, -a}, {a, -a, -a}};  // one strip
  GLint buffer = 0;
  glGetIntegerv(GL_ARRAY_BUFFER_BINDING, &buffer);
  glBindVertexArray(0);  // the page names this and the attribute among what changes
  glBindBuffer(GL_ARRAY_BUFFER, 0);
  glVertexAttribPointer(GLKVertexAttribPosition, 3, GL_FLOAT, GL_FALSE, 0, BOX);
  glEnableVertexAttribArray(GLKVertexAttribPosition);
  glDrawArrays(GL_TRIANGLE_STRIP, 0, 14);
  glDisableVertexAttribArray(GLKVertexAttribPosition);  // what it points to is no data of the app's
  glBindBuffer(GL_ARRAY_BUFFER, (GLuint)buffer);
}
@end
