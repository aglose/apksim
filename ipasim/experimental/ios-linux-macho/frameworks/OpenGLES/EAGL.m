// EAGLContext and CAEAGLLayer over runtime/gles.c. A renderbuffer whose storage is a layer's gets its size, and presenting it reads
// the pixels back into a picture that becomes the layer's contents.
#import <OpenGLES/ES2/glext.h>
#import <QuartzCore/CAEAGLLayer.h>
#import "EAGL_Private.h"
#import "QuartzCore_Private.h"
#include "apx.h"
#include <pthread.h>
#include <stdatomic.h>

// GUESS: the text of these, which an app has no reason to look at.
NSString *const kEAGLColorFormatRGBA8 = @"EAGLColorFormatRGBA8", *const kEAGLColorFormatRGB565 = @"EAGLColorFormat565",
         *const kEAGLColorFormatSRGBA8 = @"EAGLColorFormatSRGBA8", *const kEAGLDrawablePropertyColorFormat = @"EAGLDrawablePropertyColorFormat",
         *const kEAGLDrawablePropertyRetainedBacking = @"EAGLDrawablePropertyRetainedBacking";

@implementation CAEAGLLayer
@synthesize drawableProperties = _drawableProperties, presentsWithTransaction = _presentsWithTransaction;
@end

@implementation EAGLSharegroup {
 @package
  NSMapTable<NSNumber *, CALayer *> *_layers;  // of the renderbuffers that have their storage from one
  NSHashTable<EAGLContext *> *_members;        // the ones alive: Mesa shares with a context, and those that share keep each other's objects
  NSMutableIndexSet *_gone;                    // textures to be deleted
  atomic_bool _some;
}
- (instancetype)init {
  if ((self = [super init])) _layers = [NSMapTable strongToWeakObjectsMapTable], _members = [NSHashTable weakObjectsHashTable], _gone = [NSMutableIndexSet indexSet];
  return self;
}
- (void)_apxDelete:(GLuint)texture {
  if (EAGLContext.currentContext.sharegroup == self) {
    glDeleteTextures(1, &texture);
    return;
  }
  @synchronized(self) { [_gone addIndex:texture], _some = true; }
}
- (void)_apxSweep {
  if (!_some || EAGLContext.currentContext.sharegroup != self) return;
  NSIndexSet *all;
  @synchronized(self) { all = [_gone copy], [_gone removeAllIndexes], _some = false; }
  [all enumerateIndexesUsingBlock:^(NSUInteger i, BOOL *stop) { glDeleteTextures(1, (GLuint[]){(GLuint)i}); }];
}
- (EAGLContext *)_apxAnother {
  EAGLContext *one;
  @synchronized(self) { one = _members.allObjects.firstObject; }
  return one ? [[EAGLContext alloc] initWithAPI:one.API sharegroup:self] : nil;
}
@end

static pthread_key_t current;  // retains the context; a thread that ends lets go of it
static void let_go(void *context) {
  apx_gl_make_current(NULL);
  CFRelease(context);
}

@implementation EAGLContext {
  void *_gl;
  GLuint _reader;  // the framebuffer that presenting reads through
}
@synthesize API = _API, sharegroup = _sharegroup, debugLabel = _debugLabel, multiThreaded = _multiThreaded;
+ (void)initialize {
  if (self == EAGLContext.class) pthread_key_create(&current, let_go);
}
- (instancetype)initWithAPI:(EAGLRenderingAPI)api sharegroup:(EAGLSharegroup *)group {
  if (!(self = [super init])) return nil;
  if (!group) group = [EAGLSharegroup new];
  @synchronized(group) {
    EAGLContext *other = group->_members.allObjects.firstObject;
    if (other && other->_API != api) return nil;
    if (!(_gl = apx_gl_create((int)api, other ? other->_gl : NULL))) return nil;
    if (!other) [group->_layers removeAllObjects], [group->_gone removeAllIndexes];  // what those names meant went with the last context
    [group->_members addObject:self];
  }
  _API = api;
  _sharegroup = group;
  return self;
}
- (instancetype)initWithAPI:(EAGLRenderingAPI)api {
  EAGLSharegroup *none = nil;
  return [self initWithAPI:api sharegroup:none];
}
- (void)dealloc { apx_gl_destroy(_gl); }
+ (EAGLContext *)currentContext { return (__bridge EAGLContext *)pthread_getspecific(current); }
+ (BOOL)setCurrentContext:(EAGLContext *)context {
  void *before = pthread_getspecific(current);
  if (before == (__bridge void *)context) return YES;
  if (!apx_gl_make_current(context ? context->_gl : NULL)) return NO;
  pthread_setspecific(current, context ? CFBridgingRetain(context) : NULL);
  if (before) CFRelease(before);
  if (context) [context->_sharegroup _apxSweep];
  return YES;
}

- (BOOL)renderbufferStorage:(NSUInteger)target fromDrawable:(id<EAGLDrawable>)drawable {
  GLint name = 0;
  if (target != GL_RENDERBUFFER || EAGLContext.currentContext != self) return NO;
  glGetIntegerv(GL_RENDERBUFFER_BINDING, &name);
  if (!name) return NO;
  if (!drawable) {
    @synchronized (_sharegroup) { [_sharegroup->_layers removeObjectForKey:@(name)]; }
    glRenderbufferStorage(GL_RENDERBUFFER, GL_RGBA8, 0, 0);
    return YES;
  }
  if (![(id)drawable isKindOfClass:CAEAGLLayer.class]) return NO;
  CAEAGLLayer *layer = (CAEAGLLayer *)drawable;
  GLsizei w = (GLsizei)lround(layer.bounds.size.width * layer.contentsScale), h = (GLsizei)lround(layer.bounds.size.height * layer.contentsScale);
  if (w <= 0 || h <= 0) return NO;
  NSString *format = layer.drawableProperties[kEAGLDrawablePropertyColorFormat];
  while (glGetError()) {}
  glRenderbufferStorage(GL_RENDERBUFFER, [format isEqual:kEAGLColorFormatRGB565] ? GL_RGB565 : [format isEqual:kEAGLColorFormatSRGBA8] ? GL_SRGB8_ALPHA8 : GL_RGBA8, w, h);
  if (glGetError()) return NO;
  @synchronized (_sharegroup) { [_sharegroup->_layers setObject:layer forKey:@(name)]; }
  return YES;
}

static void free_pixels(void *info, const void *data, size_t size) { (void)info; (void)size; free((void *)data); }
- (void)_apxRead:(GLenum)kind name:(GLuint)name width:(GLint)w height:(GLint)h format:(GLenum)format type:(GLenum)type row:(GLint)row to:(void *)pixels {
  GLint reads = 0, pack = 0, state[4], buffer = 0;
  static const GLenum STATE[4] = {GL_PACK_ALIGNMENT, GL_PACK_ROW_LENGTH, GL_PACK_SKIP_ROWS, GL_PACK_SKIP_PIXELS};
  glGetIntegerv(GL_READ_FRAMEBUFFER_BINDING, &reads);
  glGetIntegerv(GL_PIXEL_PACK_BUFFER_BINDING, &pack);
  for (int i = 0; i < 4; i++) { glGetIntegerv(STATE[i], &state[i]); glPixelStorei(STATE[i], i == 0 ? 1 : i == 1 ? row : 0); }
  if (pack) glBindBuffer(GL_PIXEL_PACK_BUFFER, 0);
  if (!_reader) glGenFramebuffers(1, &_reader);
  glBindFramebuffer(GL_READ_FRAMEBUFFER, _reader);
  if (kind == GL_RENDERBUFFER) glFramebufferRenderbuffer(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, name);
  else glFramebufferTexture2D(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, kind, name, 0);
  glGetIntegerv(GL_READ_BUFFER, &buffer);
  if (buffer != GL_COLOR_ATTACHMENT0) glReadBuffer(GL_COLOR_ATTACHMENT0);
  glReadPixels(0, 0, w, h, format, type, pixels);
  glFramebufferRenderbuffer(GL_READ_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, 0);
  glBindFramebuffer(GL_READ_FRAMEBUFFER, (GLuint)reads);
  if (pack) glBindBuffer(GL_PIXEL_PACK_BUFFER, (GLuint)pack);
  for (int i = 0; i < 4; i++) glPixelStorei(STATE[i], state[i]);
}
// The renderbuffer that is bound, from the top down.
- (CGImageRef)apxCopyRenderbuffer:(GLuint)name opaque:(BOOL)opaque CF_RETURNS_RETAINED {
  GLint w = 0, h = 0;
  glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &w);
  glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT, &h);
  uint8_t *pixels = w > 0 && h > 0 ? malloc((size_t)w * (size_t)h * 4) : NULL;
  if (!pixels) return NULL;
  [self _apxRead:GL_RENDERBUFFER name:name width:w height:h format:GL_BGRA_EXT type:GL_UNSIGNED_BYTE row:0 to:pixels];
  size_t row = (size_t)w * 4;
  uint8_t *line = malloc(row);
  for (GLint y = 0; y < h / 2; y++) {
    uint8_t *a = pixels + row * (size_t)y, *b = pixels + row * (size_t)(h - 1 - y);
    memcpy(line, a, row); memcpy(a, b, row); memcpy(b, line, row);
  }
  free(line);
  CGDataProviderRef data = CGDataProviderCreateWithData(NULL, pixels, row * (size_t)h, free_pixels);
  CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
  CGImageRef image = CGImageCreate((size_t)w, (size_t)h, 8, 32, row, rgb, kCGBitmapByteOrder32Little | (opaque ? kCGImageAlphaNoneSkipFirst : kCGImageAlphaPremultipliedFirst), data, NULL, false, kCGRenderingIntentDefault);
  CGColorSpaceRelease(rgb);
  CGDataProviderRelease(data);
  return image;
}
- (BOOL)presentRenderbuffer:(NSUInteger)target {
  GLint name = 0;
  if (target != GL_RENDERBUFFER || EAGLContext.currentContext != self) return NO;
  glGetIntegerv(GL_RENDERBUFFER_BINDING, &name);
  CAEAGLLayer *layer = nil;
  if (name) @synchronized (_sharegroup) { layer = (CAEAGLLayer *)[_sharegroup->_layers objectForKey:@(name)]; }
  if (!layer) return NO;
  [_sharegroup _apxSweep];
  CGImageRef image = [self apxCopyRenderbuffer:(GLuint)name opaque:layer.opaque];
  if (!image) return NO;
  id picture = CFBridgingRelease(image);
  void (^show)(void) = ^{
    [CATransaction begin];
    CATransaction.disableActions = YES;
    layer.contents = picture;
    [CATransaction commit];
  };
  if (apx_is_main_thread()) show(); else dispatch_async(dispatch_get_main_queue(), show);
  return YES;
}
- (BOOL)presentRenderbuffer:(NSUInteger)target atTime:(CFTimeInterval)time { (void)time; return [self presentRenderbuffer:target]; }
- (BOOL)presentRenderbuffer:(NSUInteger)target afterMinimumDuration:(CFTimeInterval)duration { (void)duration; return [self presentRenderbuffer:target]; }
@end
