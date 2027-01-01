// What the texture cache and GLKit need of a context.
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES3/gl.h>

@interface EAGLSharegroup (Apx)
// Deletes a texture of the group from any thread: at once where one of its contexts is current, otherwise when one becomes so or presents.
// A context that draws on another thread is left alone.
- (void)_apxDelete:(GLuint)texture;
- (void)_apxSweep;
// A new context of the group, of the version of those it has; nil if there is none.
- (EAGLContext *)_apxAnother;
@end
@interface EAGLContext (Apx)
// The pixels of a renderbuffer or a texture (`kind`), the first row first, `row` of them from one row to the next. The app's state is as it
// was afterwards.
- (void)_apxRead:(GLenum)kind name:(GLuint)name width:(GLint)w height:(GLint)h format:(GLenum)format type:(GLenum)type row:(GLint)row to:(void *)pixels;
- (CGImageRef)apxCopyRenderbuffer:(GLuint)name opaque:(BOOL)opaque CF_RETURNS_RETAINED;
@end
