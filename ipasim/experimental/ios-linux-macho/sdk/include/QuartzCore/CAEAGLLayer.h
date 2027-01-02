// Not part of <QuartzCore/QuartzCore.h> here, so that nothing else reads OpenGL ES's names: <GLKit/GLKit.h> and an app's own import do.
#import <OpenGLES/EAGL.h>
#import <QuartzCore/CALayer.h>

NS_ASSUME_NONNULL_BEGIN
@interface CAEAGLLayer : CALayer <EAGLDrawable>
@property BOOL presentsWithTransaction;
@end
NS_ASSUME_NONNULL_END
