// CVOpenGLESTextureCache: a texture with a copy of the pixel buffer's plane, made when it is asked for. On a device both are one piece of
// memory. Here what is drawn into the texture is brought to the buffer by glFlush and glFinish, one of which an app has to call before it
// looks at the buffer there too. What is written to the buffer later does not reach the texture.
#import <CoreVideo/CVOpenGLESTextureCache.h>
#import "EAGL_Private.h"
#include "apx.h"
#include <pthread.h>
#import <OpenGLES/ES2/glext.h>

const CFStringRef kCVOpenGLESTextureCacheMaximumTextureAgeKey = CFSTR("MaximumTextureAge");  // GUESS: the text

@interface ApxGLTextureCache : NSObject { @package EAGLContext *_context; }
@end
@implementation ApxGLTextureCache
- (CFTypeID)_cfTypeID { return (CFTypeID)(__bridge void *)self.class; }
@end
@interface ApxGLTexture : NSObject {
 @package
  EAGLContext *_context;
  CVPixelBufferRef _buffer;
  GLenum _target, _format, _type;
  GLuint _name;
  GLsizei _wide, _high;
  size_t _plane, _one;  // _one: bytes of a pixel
}
@end
// A texture that is the picture of a framebuffer. Framebuffers belong to one context, textures to all that share.
@interface ApxDrawnInto : NSObject { @package __weak EAGLContext *_context; __weak ApxGLTexture *_texture; unsigned _frame, _at; BOOL _drawn; }
@end
@implementation ApxDrawnInto
@end
static NSHashTable<ApxGLTexture *> *textures;
static NSMutableArray<ApxDrawnInto *> *frames;
static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;  // of both
@implementation ApxGLTexture
- (CFTypeID)_cfTypeID { return (CFTypeID)(__bridge void *)self.class; }
- (void)dealloc {
  if (_name) [_context.sharegroup _apxDelete:_name];
  CVPixelBufferRelease(_buffer);
}
- (void)bringBack {
  if (CVPixelBufferLockBaseAddress(_buffer, 0)) return;
  BOOL planar = CVPixelBufferIsPlanar(_buffer);
  size_t row = planar ? CVPixelBufferGetBytesPerRowOfPlane(_buffer, _plane) : CVPixelBufferGetBytesPerRow(_buffer);
  void *to = planar ? CVPixelBufferGetBaseAddressOfPlane(_buffer, _plane) : CVPixelBufferGetBaseAddress(_buffer);
  if (to) [EAGLContext.currentContext _apxRead:_target name:_name width:_wide height:_high format:_format type:_type row:(GLint)(row / _one) to:to];
  CVPixelBufferUnlockBaseAddress(_buffer, 0);
}
@end

static void watch(int what, unsigned frame, unsigned at, unsigned name) {
  EAGLContext *now = EAGLContext.currentContext;
  NSMutableArray<ApxGLTexture *> *drawn = nil;
  pthread_mutex_lock(&lock);
  for (NSInteger i = (NSInteger)frames.count - 1; i >= 0; i--) {
    ApxDrawnInto *d = frames[(NSUInteger)i];
    ApxGLTexture *t = d->_texture;
    EAGLContext *context = d->_context;
    if (!t || !context || (what == APX_GL_ATTACHED && context == now && d->_frame == frame && d->_at == at)) {
      [frames removeObjectAtIndex:(NSUInteger)i];
      continue;
    }
    if (context != now) continue;
    if (what == APX_GL_BOUND) d->_drawn |= d->_frame == frame;
    if (what != APX_GL_FLUSHED || !d->_drawn) continue;
    d->_drawn = d->_frame == frame;  // the drawing may go on
    if (!drawn) drawn = [NSMutableArray array];
    if (![drawn containsObject:t]) [drawn addObject:t];
  }
  if (what == APX_GL_ATTACHED && name)
    for (ApxGLTexture *t in textures) {
      if (t->_name != name || t->_context.sharegroup != now.sharegroup) continue;
      ApxDrawnInto *d = [ApxDrawnInto new];
      d->_context = now, d->_texture = t, d->_frame = frame, d->_at = at, d->_drawn = YES;
      [frames addObject:d];
      break;
    }
  pthread_mutex_unlock(&lock);
  for (ApxGLTexture *t in drawn) [t bringBack];
}

CVReturn CVOpenGLESTextureCacheCreate(CFAllocatorRef a, CFDictionaryRef c, EAGLContext *context, CFDictionaryRef t, CVOpenGLESTextureCacheRef *out) {
  (void)a, (void)c, (void)t;
  if (!context || !out) return kCVReturnInvalidArgument;
  ApxGLTextureCache *cache = [ApxGLTextureCache new];
  cache->_context = context;
  *out = (CVOpenGLESTextureCacheRef)CFBridgingRetain(cache);
  return kCVReturnSuccess;
}
static size_t bytes_of(GLenum format, GLenum type) {
  if (type == GL_UNSIGNED_SHORT_5_6_5 || type == GL_UNSIGNED_SHORT_4_4_4_4 || type == GL_UNSIGNED_SHORT_5_5_5_1) return 2;
  size_t one = type == GL_UNSIGNED_BYTE ? 1 : type == GL_HALF_FLOAT || type == GL_HALF_FLOAT_OES || type == GL_UNSIGNED_SHORT ? 2 : type == GL_FLOAT ? 4 : 0;
  switch (format) {
    case GL_RED: case GL_LUMINANCE: case GL_ALPHA: case GL_RED_INTEGER: return one;
    case GL_RG: case GL_LUMINANCE_ALPHA: case GL_RG_INTEGER: return one * 2;
    case GL_RGB: return one * 3;
    case GL_RGBA: case GL_BGRA: return one * 4;
  }
  return 0;
}
CVReturn CVOpenGLESTextureCacheCreateTextureFromImage(CFAllocatorRef a, CVOpenGLESTextureCacheRef cache, CVImageBufferRef image, CFDictionaryRef attributes, GLenum target,
                                                      GLint internal, GLsizei w, GLsizei h, GLenum format, GLenum type, size_t plane, CVOpenGLESTextureRef *out) {
  (void)a, (void)attributes;
  if (!cache || !image || !out) return kCVReturnInvalidArgument;
  *out = NULL;
  size_t one = bytes_of(format, type);
  BOOL planar = CVPixelBufferIsPlanar(image);
  if (!one || target != GL_TEXTURE_2D || (planar && plane >= CVPixelBufferGetPlaneCount(image))) return kCVReturnInvalidArgument;
  size_t row = planar ? CVPixelBufferGetBytesPerRowOfPlane(image, plane) : CVPixelBufferGetBytesPerRow(image);
  size_t high = planar ? CVPixelBufferGetHeightOfPlane(image, plane) : CVPixelBufferGetHeight(image);
  if (w <= 0 || h <= 0 || (size_t)w * one > row || (size_t)h > high || row % one) return kCVReturnInvalidSize;
  // With the context of the caller's when it shares: the cache's own may be drawing on another thread.
  EAGLContext *own = ((__bridge ApxGLTextureCache *)cache)->_context, *before = EAGLContext.currentContext, *context = before.sharegroup == own.sharegroup ? before : own;
  if (![EAGLContext setCurrentContext:context]) return kCVReturnError;
  [context.sharegroup _apxSweep];
  GLint bound = 0, unpack = 0, state[4];
  static const GLenum STATE[4] = {GL_UNPACK_ALIGNMENT, GL_UNPACK_ROW_LENGTH, GL_UNPACK_SKIP_ROWS, GL_UNPACK_SKIP_PIXELS};
  glGetIntegerv(GL_TEXTURE_BINDING_2D, &bound);
  glGetIntegerv(GL_PIXEL_UNPACK_BUFFER_BINDING, &unpack);
  for (int i = 0; i < 4; i++) { glGetIntegerv(STATE[i], &state[i]); glPixelStorei(STATE[i], i == 0 ? 1 : i == 1 ? (GLint)(row / one) : 0); }
  if (unpack) glBindBuffer(GL_PIXEL_UNPACK_BUFFER, 0);
  ApxGLTexture *texture = [ApxGLTexture new];
  texture->_context = own;
  texture->_buffer = CVPixelBufferRetain(image);
  texture->_target = target, texture->_format = format, texture->_type = type;
  texture->_wide = w, texture->_high = h, texture->_plane = plane, texture->_one = one;
  glGenTextures(1, &texture->_name);
  glBindTexture(target, texture->_name);
  CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
  while (glGetError()) {}
  glTexImage2D(target, 0, internal, w, h, 0, format, type, planar ? CVPixelBufferGetBaseAddressOfPlane(image, plane) : CVPixelBufferGetBaseAddress(image));
  GLenum error = glGetError();
  CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
  glBindTexture(target, (GLuint)bound);
  if (unpack) glBindBuffer(GL_PIXEL_UNPACK_BUFFER, (GLuint)unpack);
  for (int i = 0; i < 4; i++) glPixelStorei(STATE[i], state[i]);
  [EAGLContext setCurrentContext:before];
  if (error) return kCVReturnError;
  pthread_mutex_lock(&lock);
  if (!textures) textures = [NSHashTable weakObjectsHashTable], frames = [NSMutableArray array], apx_gl_set_watch(watch);
  [textures addObject:texture];
  pthread_mutex_unlock(&lock);
  *out = (CVOpenGLESTextureRef)CFBridgingRetain(texture);
  return kCVReturnSuccess;
}
void CVOpenGLESTextureCacheFlush(CVOpenGLESTextureCacheRef cache, uint64_t options) {
  (void)options;
  if (cache) [((__bridge ApxGLTextureCache *)cache)->_context.sharegroup _apxSweep];  // it keeps nothing else
}
CFTypeID CVOpenGLESTextureCacheGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxGLTextureCache.class; }
CFTypeID CVOpenGLESTextureGetTypeID(void) { return (CFTypeID)(__bridge void *)ApxGLTexture.class; }
GLenum CVOpenGLESTextureGetTarget(CVOpenGLESTextureRef t) { return ((__bridge ApxGLTexture *)t)->_target; }
GLuint CVOpenGLESTextureGetName(CVOpenGLESTextureRef t) { return ((__bridge ApxGLTexture *)t)->_name; }
Boolean CVOpenGLESTextureIsFlipped(CVOpenGLESTextureRef t) { (void)t; return true; }  // the buffer's first row is the texture's
