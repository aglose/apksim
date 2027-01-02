// OpenGL ES as apps use it: a view of its own over CAEAGLLayer with version 2, a GLKView with version 3, and drawing out of sight whose
// pixels are read back. Without the library the app says so and goes on, as one that asks for a version that a device lacks.
#import <CoreVideo/CVOpenGLESTextureCache.h>
#import <GLKit/GLKit.h>
#import <OpenGLES/ES2/glext.h>
#import <OpenGLES/ES3/gl.h>
#import <UIKit/UIKit.h>

static int failed;
int check_kit_alone(void), check_kit(int version);  // kit.m
#define CHECK(ok, ...) do { if (!(ok)) { failed++; NSLog(@"FAILED line %d: %s %@", __LINE__, #ok, [NSString stringWithFormat:@"" __VA_ARGS__]); } } while (0)
#define FINE() do { GLenum e = glGetError(); CHECK(!e, "%x", e); } while (0)

static GLuint shader(GLenum kind, const char *text) {
  GLuint s = glCreateShader(kind);
  const char *half = text + strlen(text) / 2;
  const char *parts[2] = {text, half};
  GLint lengths[2] = {(GLint)(half - text), -1}, ok = 0;  // in pieces, the first by its length
  glShaderSource(s, 2, parts, lengths);
  glCompileShader(s);
  glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
  char log[500] = "";
  if (!ok) glGetShaderInfoLog(s, sizeof log, NULL, log);
  CHECK(ok, "%s", log);
  return s;
}
static GLuint program(const char *vertex, const char *fragment) {
  GLuint p = glCreateProgram();
  GLint ok = 0;
  glAttachShader(p, shader(GL_VERTEX_SHADER, vertex));
  glAttachShader(p, shader(GL_FRAGMENT_SHADER, fragment));
  glBindAttribLocation(p, 0, "place");
  glLinkProgram(p);
  glGetProgramiv(p, GL_LINK_STATUS, &ok);
  CHECK(ok);
  return p;
}
static uint32_t pixel(int x, int y) {
  uint8_t c[4] = {0};
  glReadPixels(x, y, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, c);
  return (uint32_t)c[0] << 24 | (uint32_t)c[1] << 16 | (uint32_t)c[2] << 8 | c[3];
}
static GLuint target(int w, int h) {
  GLuint f, t;
  glGenFramebuffers(1, &f);
  glGenTextures(1, &t);
  glBindTexture(GL_TEXTURE_2D, t);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, w, h, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
  glBindFramebuffer(GL_FRAMEBUFFER, f);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, t, 0);
  CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
  glViewport(0, 0, w, h);
  return f;
}
static const GLfloat ALL[] = {-1, -1, 1, -1, -1, 1, 1, 1};

// ---- Version 2 over a layer of our own: a textured square before another, by depth ----
@interface Scene : UIView
@property EAGLContext *context;
- (void)render:(float)turn;
@end
@implementation Scene {
  GLuint _frame, _color, _depth, _program, _texture;
  GLint _wide, _high;
}
+ (Class)layerClass { return CAEAGLLayer.class; }
- (void)start {
  CAEAGLLayer *layer = (CAEAGLLayer *)self.layer;
  layer.opaque = YES;
  layer.contentsScale = UIScreen.mainScreen.scale;
  layer.drawableProperties = @{kEAGLDrawablePropertyRetainedBacking : @NO, kEAGLDrawablePropertyColorFormat : kEAGLColorFormatRGBA8};
  CHECK([EAGLContext setCurrentContext:_context] && EAGLContext.currentContext == _context);
  glGenFramebuffers(1, &_frame);
  glBindFramebuffer(GL_FRAMEBUFFER, _frame);
  glGenRenderbuffers(1, &_color);
  glBindRenderbuffer(GL_RENDERBUFFER, _color);
  CHECK([_context renderbufferStorage:GL_RENDERBUFFER fromDrawable:layer]);
  glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, _color);
  glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &_wide);
  glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT, &_high);
  CHECK(_wide == 600 && _high == 400, "%d %d", _wide, _high);
  glGenRenderbuffers(1, &_depth);
  glBindRenderbuffer(GL_RENDERBUFFER, _depth);
  glRenderbufferStorage(GL_RENDERBUFFER, GL_DEPTH_COMPONENT16, _wide, _high);
  glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, _depth);
  CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
  // No #version: GLSL ES 1.00, with its precisions.
  _program = program("// a comment first\nattribute highp vec2 place;\nuniform mediump float far, size;\nvarying mediump vec2 at;\n"
                     "void main() { at = place * 0.5 + 0.5; gl_Position = vec4(place * size, far, 1.0); }",
                     "precision mediump float;\nvarying vec2 at;\nuniform sampler2D picture;\nuniform vec4 tint;\n"
                     "void main() { gl_FragColor = texture2D(picture, at) * tint; }");
  glGenTextures(1, &_texture);
  glBindTexture(GL_TEXTURE_2D, _texture);
  // Red over green, in the camera's order of bytes: the first row is the lowest.
  static const uint8_t two[] = {0, 255, 0, 255, 0, 0, 255, 255};
  glPixelStorei(GL_UNPACK_ALIGNMENT, 1);
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 1, 2, 0, GL_BGRA, GL_UNSIGNED_BYTE, two);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MAG_FILTER, GL_NEAREST);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_S, GL_CLAMP_TO_EDGE);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_WRAP_T, GL_CLAMP_TO_EDGE);
  FINE();
}
- (void)render:(float)size {
  if (!_frame) [self start];
  [EAGLContext setCurrentContext:_context];
  glBindFramebuffer(GL_FRAMEBUFFER, _frame);
  glViewport(0, 0, _wide, _high);
  glClearColor(0, 0, 1, 1);
  glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT);
  glEnable(GL_DEPTH_TEST);
  glUseProgram(_program);
  glBindTexture(GL_TEXTURE_2D, _texture);
  glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, ALL);  // from the app's own memory
  glEnableVertexAttribArray(0);
  const struct { float far, size, tint[4]; } squares[] = {{-0.5f, size, {1, 1, 1, 1}}, {0.5f, 0.75f, {0, 0, 0, 1}}};  // the nearer one first
  for (int i = 0; i < 2; i++) {
    glUniform1f(glGetUniformLocation(_program, "far"), squares[i].far);
    glUniform1f(glGetUniformLocation(_program, "size"), squares[i].size);
    glUniform4fv(glGetUniformLocation(_program, "tint"), 1, squares[i].tint);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
  }
  const GLenum gone[] = {GL_DEPTH_ATTACHMENT};
  glDiscardFramebufferEXT(GL_FRAMEBUFFER, 1, gone);
  glBindRenderbuffer(GL_RENDERBUFFER, _color);
  FINE();
  CHECK([_context presentRenderbuffer:GL_RENDERBUFFER]);
}
@end

// ---- Version 3 in a GLKView: instances from buffers in a vertex array, colours from a uniform block, four samples ----
@interface Painter : NSObject <GLKViewDelegate>
@property int drawn;
@property BOOL other;
@end
@implementation Painter { GLuint _program, _array, _block; }
- (void)start {
  _program = program("#version 300 es\nin vec2 place;\nflat out int which;\n"
                     "void main() { which = gl_InstanceID; gl_Position = vec4(place * 0.4 + vec2(float(gl_InstanceID) - 0.5, 0.0), 0.0, 1.0); }",
                     "#version 300 es\nprecision highp float;\nflat in int which;\nlayout(std140) uniform Colours { vec4 of[2]; };\nout vec4 colour;\n"
                     "void main() { colour = of[which]; }");
  GLuint buffers[2];
  glGenVertexArrays(1, &_array);
  glBindVertexArray(_array);
  glGenBuffers(2, buffers);
  glBindBuffer(GL_ARRAY_BUFFER, buffers[0]);
  glBufferData(GL_ARRAY_BUFFER, sizeof ALL, ALL, GL_STATIC_DRAW);
  glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, NULL);
  glEnableVertexAttribArray(0);
  _block = buffers[1];
  glBindBufferBase(GL_UNIFORM_BUFFER, 0, _block);
  glBufferData(GL_UNIFORM_BUFFER, 32, NULL, GL_DYNAMIC_DRAW);
  glUniformBlockBinding(_program, glGetUniformBlockIndex(_program, "Colours"), 0);
  FINE();
}
- (void)glkView:(GLKView *)view drawInRect:(CGRect)rect {
  if (!_program) [self start];
  CHECK(EAGLContext.currentContext == view.context && rect.size.width == 300);
  float *to = glMapBufferRange(GL_UNIFORM_BUFFER, 0, 32, GL_MAP_WRITE_BIT | GL_MAP_INVALIDATE_BUFFER_BIT);
  CHECK(to);
  const float yellow[] = {1, 1, 0, 1}, violet[] = {0.5f, 0, 1, 1};
  if (to) { memcpy(to, _other ? violet : yellow, 16); memcpy(to + 4, _other ? yellow : violet, 16); }
  CHECK(glUnmapBuffer(GL_UNIFORM_BUFFER));
  glClearColor(1, 1, 1, 1);
  glClear(GL_COLOR_BUFFER_BIT | GL_DEPTH_BUFFER_BIT | GL_STENCIL_BUFFER_BIT);
  glUseProgram(_program);
  glDrawArraysInstanced(GL_TRIANGLE_STRIP, 0, 4, 2);
  FINE();
  _drawn++;
}
@end

// ---- Out of sight ----
static void check_values(EAGLContext *three) {
  [EAGLContext setCurrentContext:three];
  CHECK(!strncmp((const char *)glGetString(GL_VERSION), "OpenGL ES 3.0", 13), "%s", glGetString(GL_VERSION));
  CHECK(!strncmp((const char *)glGetString(GL_SHADING_LANGUAGE_VERSION), "OpenGL ES GLSL ES 3.00", 22));
  GLint n = 0, major = 0;
  glGetIntegerv(GL_NUM_EXTENSIONS, &n);
  glGetIntegerv(GL_MAJOR_VERSION, &major);
  CHECK(n > 5 && major == 3 && strstr((const char *)glGetString(GL_EXTENSIONS), (const char *)glGetStringi(GL_EXTENSIONS, (GLuint)n - 1)));
  FINE();

  // The functions with several arguments on the stack.
  GLuint near = target(8, 8);
  glEnable(GL_SCISSOR_TEST);
  for (int i = 0; i < 2; i++) { glScissor(i * 4, 0, 4, 8); glClearColor(i, 1 - i, 0, 1); glClear(GL_COLOR_BUFFER_BIT); }
  glDisable(GL_SCISSOR_TEST);
  GLuint big = target(32, 32);
  glBindFramebuffer(GL_READ_FRAMEBUFFER, near);
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER, big);
  glBlitFramebuffer(0, 0, 8, 8, 0, 0, 32, 32, GL_COLOR_BUFFER_BIT, GL_NEAREST);
  glBindFramebuffer(GL_FRAMEBUFFER, big);
  CHECK(pixel(3, 20) == 0x00ff00ff && pixel(28, 4) == 0xff0000ff, "%x %x", pixel(3, 20), pixel(28, 4));
  FINE();
  GLuint layers, half;
  glGenTextures(1, &layers);
  glBindTexture(GL_TEXTURE_2D_ARRAY, layers);
  glTexImage3D(GL_TEXTURE_2D_ARRAY, 0, GL_RGBA8, 2, 2, 3, 0, GL_RGBA, GL_UNSIGNED_BYTE, NULL);
  uint32_t blue[4] = {0xffff0000, 0xffff0000, 0xffff0000, 0xffff0000};
  glTexSubImage3D(GL_TEXTURE_2D_ARRAY, 0, 0, 0, 2, 2, 2, 1, GL_RGBA, GL_UNSIGNED_BYTE, blue);
  GLuint reads;
  glGenFramebuffers(1, &reads);
  glBindFramebuffer(GL_FRAMEBUFFER, reads);
  glFramebufferTextureLayer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, layers, 0, 2);
  CHECK(pixel(1, 1) == 0x0000ffff, "%x", pixel(1, 1));
  FINE();

  // Numbers beyond 1 in an unsized texture of halves stay what they are.
  glGenTextures(1, &half);
  glBindTexture(GL_TEXTURE_2D, half);
  const uint16_t four[] = {0x4400, 0x3800, 0, 0x3c00};  // 4, 0.5, 0, 1
  glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 1, 1, 0, GL_RGBA, GL_HALF_FLOAT_OES, four);
  glTexParameteri(GL_TEXTURE_2D, GL_TEXTURE_MIN_FILTER, GL_NEAREST);
  GLuint scale = program("attribute vec2 place; void main() { gl_Position = vec4(place, 0.0, 1.0); }",
                         "precision highp float; uniform sampler2D t; void main() { gl_FragColor = texture2D(t, vec2(0.5)) / 8.0; }");
  glBindFramebuffer(GL_FRAMEBUFFER, big);
  glUseProgram(scale);
  glVertexAttribPointer(0, 2, GL_FLOAT, GL_FALSE, 0, ALL);
  glEnableVertexAttribArray(0);
  glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
  uint32_t c = pixel(9, 9);
  CHECK((c >> 24) == 0x80 && (c >> 16 & 255) == 0x10, "%x", c);
  FINE();

  // Whether anything of a drawing could be seen, by the names that OpenGL ES 2 has for it.
  GLuint query = 0, some = 0;
  CHECK(strstr((const char *)glGetString(GL_EXTENSIONS), "GL_EXT_occlusion_query_boolean"));
  glGenQueriesEXT(1, &query);
  CHECK(query);
  for (int hidden = 0; hidden < 2 && query; hidden++) {
    GLint open = 0;
    if (hidden) glEnable(GL_SCISSOR_TEST), glScissor(0, 0, 0, 0);
    glBeginQueryEXT(GL_ANY_SAMPLES_PASSED_EXT, query);
    glGetQueryivEXT(GL_ANY_SAMPLES_PASSED_EXT, GL_CURRENT_QUERY_EXT, &open);
    glDrawArrays(GL_TRIANGLE_STRIP, 0, 4);
    glEndQueryEXT(GL_ANY_SAMPLES_PASSED_EXT);
    CHECK(open == (GLint)query && glIsQueryEXT(query));
    GLuint ready = 0;
    for (int i = 0; i < 1000000 && !ready; i++) glGetQueryObjectuivEXT(query, GL_QUERY_RESULT_AVAILABLE_EXT, &ready);
    glGetQueryObjectuivEXT(query, GL_QUERY_RESULT_EXT, &some);
    CHECK(ready && !some == hidden, "%u %u", ready, some);
  }
  glDisable(GL_SCISSOR_TEST);
  glDeleteQueriesEXT(1, &query);
  CHECK(!glIsQueryEXT(query));
  FINE();
  // Storage for a texture that is not bound.
  GLuint stored[2];
  glGenTextures(2, stored);
  glTextureStorage2DEXT(stored[0], GL_TEXTURE_2D, 1, GL_RGBA8, 2, 2);
  glTextureStorage3DEXT(stored[1], GL_TEXTURE_2D_ARRAY, 1, GL_RGBA8, 2, 2, 3);
  FINE();
  GLint bound = 0;
  glGetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
  CHECK((GLuint)bound == half);
  glBindFramebuffer(GL_FRAMEBUFFER, reads);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, stored[0], 0);
  CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
  glFramebufferTextureLayer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, stored[1], 0, 2);
  CHECK(glCheckFramebufferStatus(GL_FRAMEBUFFER) == GL_FRAMEBUFFER_COMPLETE);
  GLchar label[8] = "before";
  GLsizei length = 5;
  glGetObjectLabelEXT(GL_PROGRAM_OBJECT_EXT, scale, sizeof label, &length, label);
  CHECK(!length && !label[0]);
  FINE();

  // A plane of a camera's picture, whose rows are longer than they need to be.
  CVPixelBufferRef camera = NULL;
  CVOpenGLESTextureCacheRef cache = NULL;
  CVOpenGLESTextureRef plane = NULL;
  uint8_t rows[2][16] = {{1, 2, 3, 4}, {5, 6, 7, 8}};
  CVPixelBufferCreateWithBytes(NULL, 2, 2, kCVPixelFormatType_32BGRA, rows, 16, NULL, NULL, NULL, &camera);
  CHECK(!CVOpenGLESTextureCacheCreate(NULL, NULL, three, NULL, &cache) && cache);
  CHECK(!CVOpenGLESTextureCacheCreateTextureFromImage(NULL, cache, camera, NULL, GL_TEXTURE_2D, GL_RGBA, 2, 2, GL_BGRA, GL_UNSIGNED_BYTE, 0, &plane) && plane);
  CHECK(CVOpenGLESTextureGetTarget(plane) == GL_TEXTURE_2D);
  glBindFramebuffer(GL_FRAMEBUFFER, reads);
  glFramebufferTexture2D(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_TEXTURE_2D, CVOpenGLESTextureGetName(plane), 0);
  CHECK(pixel(0, 0) == 0x03020104 && pixel(0, 1) == 0x07060508, "%x %x", pixel(0, 0), pixel(0, 1));
  // What is drawn into the texture is in the picture's memory after glFinish, and only what belongs to it was written.
  glClearColor(1, 0.4f, 0.2f, 1);
  glClear(GL_COLOR_BUFFER_BIT);
  glFinish();
  const uint8_t want[8] = {51, 102, 255, 255, 51, 102, 255, 255};
  CHECK(!memcmp(rows[0], want, 8) && !memcmp(rows[1], want, 8) && !rows[0][8] && !rows[1][8], "%d %d %d %d, %d", rows[0][0], rows[0][1], rows[0][2], rows[0][3], rows[0][8]);
  GLint back = 0;
  glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &back);
  CHECK((GLuint)back == reads);
  glBindFramebuffer(GL_FRAMEBUFFER, big);  // drawn into something else, so what the app writes stays
  glFlush();
  memset(rows, 9, sizeof rows);
  glClear(GL_COLOR_BUFFER_BIT);
  glFlush();
  CHECK(rows[0][0] == 9);
  // Another thread lets go of a texture while this one draws. It is deleted here, later.
  CVOpenGLESTextureRef other = NULL;
  CHECK(!CVOpenGLESTextureCacheCreateTextureFromImage(NULL, cache, camera, NULL, GL_TEXTURE_2D, GL_RGBA, 2, 2, GL_BGRA, GL_UNSIGNED_BYTE, 0, &other) && other);
  GLuint name = CVOpenGLESTextureGetName(other);
  dispatch_group_t work = dispatch_group_create();
  dispatch_group_async(work, dispatch_get_global_queue(0, 0), ^{
    CFRelease(other);
    CHECK(!EAGLContext.currentContext);
  });
  dispatch_group_wait(work, DISPATCH_TIME_FOREVER);
  CHECK(glIsTexture(name));
  CVOpenGLESTextureCacheFlush(cache, 0);
  CHECK(!glIsTexture(name) && glIsTexture(CVOpenGLESTextureGetName(plane)));
  CFRelease(plane);
  FINE();
  CHECK(CVOpenGLESTextureCacheCreateTextureFromImage(NULL, cache, camera, NULL, GL_TEXTURE_2D, GL_RGBA, 9, 2, GL_BGRA, GL_UNSIGNED_BYTE, 0, &plane) != 0 && !plane);
  FINE();
  CFRelease(cache);
  CVPixelBufferRelease(camera);

  // An error is one, and is told once.
  glEnable(0x1234);
  CHECK(glGetError() == GL_INVALID_ENUM && glGetError() == GL_NO_ERROR);

  // A shader that is wrong says where.
  GLuint bad = glCreateShader(GL_FRAGMENT_SHADER);
  const char *text = "void main() {\n  nonsense;\n}";
  GLint ok = 1;
  char log[500] = "";
  glShaderSource(bad, 1, &text, NULL);
  glCompileShader(bad);
  glGetShaderiv(bad, GL_COMPILE_STATUS, &ok);
  glGetShaderInfoLog(bad, sizeof log, NULL, log);
  CHECK(!ok && strstr(log, "0:2("), "%s", log);
}
static void check_sharing(void) {
  EAGLContext *a = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2], *b = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2 sharegroup:a.sharegroup];
  CHECK(a && b && a.sharegroup == b.sharegroup && a.API == kEAGLRenderingAPIOpenGLES2);
  CHECK(![[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3 sharegroup:a.sharegroup]);
  __block GLuint made = 0;
  dispatch_group_t work = dispatch_group_create();
  dispatch_group_async(work, dispatch_get_global_queue(0, 0), ^{  // a loader on a queue of its own
    CHECK(!EAGLContext.currentContext && [EAGLContext setCurrentContext:b]);
    const uint32_t white = 0xffffffff;
    glGenTextures(1, &made);
    glBindTexture(GL_TEXTURE_2D, made);
    glTexImage2D(GL_TEXTURE_2D, 0, GL_RGBA, 1, 1, 0, GL_RGBA, GL_UNSIGNED_BYTE, &white);
    glFlush();
    FINE();
    [EAGLContext setCurrentContext:nil];
  });
  dispatch_group_wait(work, DISPATCH_TIME_FOREVER);
  [EAGLContext setCurrentContext:a];
  CHECK(made && glIsTexture(made) && !strncmp((const char *)glGetString(GL_VERSION), "OpenGL ES 2.0", 13));

  // The older extension for samples.
  GLuint f[2], r[2];
  glGenFramebuffers(2, f);
  glGenRenderbuffers(2, r);
  for (int i = 0; i < 2; i++) {
    glBindFramebuffer(GL_FRAMEBUFFER, f[i]);
    glBindRenderbuffer(GL_RENDERBUFFER, r[i]);
    if (i) glRenderbufferStorageMultisampleAPPLE(GL_RENDERBUFFER, 4, GL_RGBA8_OES, 4, 4);
    else glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8_OES, 4, 4);
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, r[i]);
  }
  glClearColor(1, 0, 1, 1);
  glClear(GL_COLOR_BUFFER_BIT);
  glBindFramebuffer(GL_READ_FRAMEBUFFER_APPLE, f[1]);
  glBindFramebuffer(GL_DRAW_FRAMEBUFFER_APPLE, f[0]);
  glResolveMultisampleFramebufferAPPLE();
  glBindFramebuffer(GL_FRAMEBUFFER, f[0]);
  CHECK(pixel(2, 2) == 0xff00ffff, "%x", pixel(2, 2));
  FINE();
  CHECK(![a renderbufferStorage:GL_RENDERBUFFER fromDrawable:(id)[CALayer layer]] && ![a presentRenderbuffer:GL_RENDERBUFFER]);
  [EAGLContext setCurrentContext:nil];
  CHECK(!EAGLContext.currentContext && ![a presentRenderbuffer:GL_RENDERBUFFER]);
}

// A group goes on when its first context is gone.
static void check_group(void) {
  EAGLContext *second;
  @autoreleasepool {
    EAGLContext *first = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    second = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2 sharegroup:first.sharegroup];
  }
  EAGLContext *third = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2 sharegroup:second.sharegroup];
  CHECK(third && ![[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3 sharegroup:second.sharegroup]);
  GLuint made = 0;
  [EAGLContext setCurrentContext:second];
  glGenTextures(1, &made);
  glBindTexture(GL_TEXTURE_2D, made);
  glFlush();
  [EAGLContext setCurrentContext:third];
  CHECK(made && glIsTexture(made));
  [EAGLContext setCurrentContext:nil];
}

// ---- A view that has no size at first ----
@interface Late : NSObject <GLKViewDelegate>
@end
@implementation Late
- (void)glkView:(GLKView *)view drawInRect:(CGRect)rect {
  glClearColor(0, 1, 0, 1);
  glClear(GL_COLOR_BUFFER_BIT);
}
@end

// ---- A controller that draws by itself ----
@interface Player : GLKViewController
@property int updates;
@end
@implementation Player
- (void)viewDidLoad {
  [super viewDidLoad];
  GLKView *view = (GLKView *)self.view;
  CHECK([view isKindOfClass:GLKView.class] && view.delegate == self);
  view.context = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
  self.preferredFramesPerSecond = 20;
  CHECK(self.framesPerSecond == 20);
  UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
  close.frame = CGRectMake(100, 100, 100, 44);
  [close setTitle:@"Close" forState:UIControlStateNormal];
  [close addTarget:self action:@selector(close) forControlEvents:UIControlEventTouchUpInside];
  [view addSubview:close];
}
- (void)update { _updates++; }
- (void)glkView:(GLKView *)view drawInRect:(CGRect)rect {
  float green = _updates >= 5;
  glClearColor(!green, green, 0, 1);
  glClear(GL_COLOR_BUFFER_BIT);
  FINE();
  if (_updates == 8) {
    CHECK(self.framesDisplayed == 7 && self.timeSinceFirstResume > 0);
    self.paused = YES;
    NSLog(@"paused");
  }
}
- (void)close { [self dismissViewControllerAnimated:NO completion:nil]; }
@end

@interface App : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation App {
  Scene *_scene;
  GLKView *_view;
  Painter *_painter;
  UILabel *_says;
  Late *_late;
}
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  _window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  UIViewController *root = [UIViewController new];
  root.view.backgroundColor = UIColor.grayColor;
  _window.rootViewController = root;
  [_window makeKeyAndVisible];
  UILabel *says = [[UILabel alloc] initWithFrame:CGRectMake(20, 700, 350, 30)];
  [root.view addSubview:says];
  glClear(GL_COLOR_BUFFER_BIT);  // without a context: nothing
  CHECK(!glGetError() && !EAGLContext.currentContext);
  failed += check_kit_alone();
  EAGLContext *two = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2], *three = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3];
  if (!two || !three) {
    CHECK(!two && !three && ![[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES1]);
    says.text = failed ? @"Failed" : @"No OpenGL ES";
    return YES;
  }
  _scene = [[Scene alloc] initWithFrame:CGRectMake(40, 80, 300, 200)];
  _scene.context = two;
  [root.view addSubview:_scene];
  _painter = [Painter new];
  _view = [[GLKView alloc] initWithFrame:CGRectMake(40, 320, 300, 200) context:three];
  _view.delegate = _painter;
  _view.drawableDepthFormat = GLKViewDrawableDepthFormat24;
  _view.drawableStencilFormat = GLKViewDrawableStencilFormat8;
  _view.enableSetNeedsDisplay = NO;  // until it is asked for, so that the app is up first
  _view.drawableMultisample = GLKViewDrawableMultisample4X;
  [root.view addSubview:_view];
  UIButton *turn = [UIButton buttonWithType:UIButtonTypeSystem];
  turn.frame = CGRectMake(20, 560, 200, 44);
  [turn setTitle:@"Change" forState:UIControlStateNormal];
  [turn addTarget:self action:@selector(change) forControlEvents:UIControlEventTouchUpInside];
  [root.view addSubview:turn];
  says.text = @"OpenGL ES";
  _says = says;
  UIButton *start = [UIButton buttonWithType:UIButtonTypeSystem];
  start.frame = CGRectMake(20, 620, 200, 44);
  [start setTitle:@"Start" forState:UIControlStateNormal];
  [start addTarget:self action:@selector(start) forControlEvents:UIControlEventTouchUpInside];
  [root.view addSubview:start];
  UIButton *play = [UIButton buttonWithType:UIButtonTypeSystem];
  play.frame = CGRectMake(220, 620, 150, 44);
  [play setTitle:@"Play" forState:UIControlStateNormal];
  [play addTarget:self action:@selector(play) forControlEvents:UIControlEventTouchUpInside];
  [root.view addSubview:play];
  return YES;
}
- (void)start {
  // One thing in a turn of the run loop: the library compiles for many seconds on an emulated processor.
  NSArray<void (^)(void)> *steps = @[
    ^{ [self->_scene render:0.25f]; },
    ^{ check_values([[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES3]); },
    ^{ check_sharing(); check_group(); },
    ^{ failed += check_kit(2); },
    ^{ failed += check_kit(3); },
    ^{
      GLKView *view = [[GLKView alloc] initWithFrame:CGRectZero context:[[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2]];
      view.delegate = self->_late = [Late new];
      [self->_window.rootViewController.view addSubview:view];
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{ view.frame = CGRectMake(350, 90, 30, 30); });
    },
    ^{
      CHECK(!self->_painter.drawn);
      UIImage *taken = self->_view.snapshot;
      CHECK(taken.size.width == 300 && CGImageGetHeight(taken.CGImage) == 400 && self->_view.drawableWidth == 600 && self->_painter.drawn == 1);
      self->_says.text = failed ? @"Failed" : @"OpenGL ES works";
      [self->_view display];
      NSLog(@"checked");
    },
  ];
  for (void (^step)(void) in steps) dispatch_async(dispatch_get_main_queue(), step);
}
- (void)play {
  Player *player = [Player new];
  player.modalPresentationStyle = UIModalPresentationFullScreen;
  [_window.rootViewController presentViewController:player animated:NO completion:nil];
}
- (void)change {
  [_scene render:0.6f];
  _painter.other = YES;
  _view.enableSetNeedsDisplay = YES;
  int before = _painter.drawn;
  [_view setNeedsDisplay];
  CHECK(_painter.drawn == before);
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, @"App"); } }
