// Not part of <CoreVideo/CoreVideo.h> here, so that nothing else reads OpenGL ES's names.
#import <CoreVideo/CoreVideo.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES3/gl.h>

typedef struct CF_BRIDGED_TYPE(id) __CVOpenGLESTextureCache *CVOpenGLESTextureCacheRef;
typedef CVImageBufferRef CVOpenGLESTextureRef;
typedef EAGLContext *CVEAGLContext;
extern const CFStringRef _Nonnull kCVOpenGLESTextureCacheMaximumTextureAgeKey;

CVReturn CVOpenGLESTextureCacheCreate(CFAllocatorRef _Nullable allocator, CFDictionaryRef _Nullable cacheAttributes, CVEAGLContext _Nonnull context,
                                      CFDictionaryRef _Nullable textureAttributes, CVOpenGLESTextureCacheRef _Nullable *_Nonnull cacheOut);
CVReturn CVOpenGLESTextureCacheCreateTextureFromImage(CFAllocatorRef _Nullable allocator, CVOpenGLESTextureCacheRef _Nonnull cache, CVImageBufferRef _Nonnull image,
                                                      CFDictionaryRef _Nullable textureAttributes, GLenum target, GLint internalFormat, GLsizei width, GLsizei height,
                                                      GLenum format, GLenum type, size_t plane, CVOpenGLESTextureRef _Nullable *_Nonnull textureOut);
void CVOpenGLESTextureCacheFlush(CVOpenGLESTextureCacheRef _Nonnull cache, uint64_t options);
CFTypeID CVOpenGLESTextureCacheGetTypeID(void);
GLenum CVOpenGLESTextureGetTarget(CVOpenGLESTextureRef _Nonnull image);
GLuint CVOpenGLESTextureGetName(CVOpenGLESTextureRef _Nonnull image);
Boolean CVOpenGLESTextureIsFlipped(CVOpenGLESTextureRef _Nonnull image);
CFTypeID CVOpenGLESTextureGetTypeID(void);
