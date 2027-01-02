// GLKit: the view and its controller; the mathematics, the effects and the texture loader have headers of their own.
#ifndef APX_GLKIT_H
#define APX_GLKIT_H
#import <GLKit/GLKEffects.h>
#import <GLKit/GLKMath.h>
#import <GLKit/GLKTextureLoader.h>
#import <OpenGLES/EAGL.h>
#import <OpenGLES/ES3/gl.h>
#import <OpenGLES/ES3/glext.h>
#import <QuartzCore/CAEAGLLayer.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(GLint, GLKViewDrawableColorFormat) {
  GLKViewDrawableColorFormatRGBA8888 = 0,
  GLKViewDrawableColorFormatRGB565,
  GLKViewDrawableColorFormatSRGBA8888,
};
typedef NS_ENUM(GLint, GLKViewDrawableDepthFormat) { GLKViewDrawableDepthFormatNone = 0, GLKViewDrawableDepthFormat16, GLKViewDrawableDepthFormat24 };
typedef NS_ENUM(GLint, GLKViewDrawableStencilFormat) { GLKViewDrawableStencilFormatNone = 0, GLKViewDrawableStencilFormat8 };
typedef NS_ENUM(GLint, GLKViewDrawableMultisample) { GLKViewDrawableMultisampleNone = 0, GLKViewDrawableMultisample4X };

@class GLKView, GLKViewController;
@protocol GLKViewDelegate <NSObject>
- (void)glkView:(GLKView *)view drawInRect:(CGRect)rect;
@end

@interface GLKView : UIView <NSCoding>
- (instancetype)initWithFrame:(CGRect)frame context:(EAGLContext *)context;
@property(nullable, nonatomic, weak) IBOutlet id<GLKViewDelegate> delegate;
@property(nonatomic, retain) EAGLContext *context;
@property(nonatomic, readonly) NSInteger drawableWidth;
@property(nonatomic, readonly) NSInteger drawableHeight;
@property(nonatomic) GLKViewDrawableColorFormat drawableColorFormat;
@property(nonatomic) GLKViewDrawableDepthFormat drawableDepthFormat;
@property(nonatomic) GLKViewDrawableStencilFormat drawableStencilFormat;
@property(nonatomic) GLKViewDrawableMultisample drawableMultisample;
@property(nonatomic) BOOL enableSetNeedsDisplay;
- (void)bindDrawable;
- (void)deleteDrawable;
- (void)display;
@property(readonly, strong) UIImage *snapshot;
@end

@protocol GLKViewControllerDelegate <NSObject>
- (void)glkViewControllerUpdate:(GLKViewController *)controller;
@optional
- (void)glkViewController:(GLKViewController *)controller willPause:(BOOL)pause;
@end

@interface GLKViewController : UIViewController <NSCoding, GLKViewDelegate>
@property(nullable, nonatomic, weak) IBOutlet id<GLKViewControllerDelegate> delegate;
@property(nonatomic) NSInteger preferredFramesPerSecond;
@property(nonatomic, readonly) NSInteger framesPerSecond;
@property(nonatomic, getter=isPaused) BOOL paused;
@property(nonatomic, readonly) NSInteger framesDisplayed;
@property(nonatomic, readonly) NSTimeInterval timeSinceFirstResume;
@property(nonatomic, readonly) NSTimeInterval timeSinceLastResume;
@property(nonatomic, readonly) NSTimeInterval timeSinceLastUpdate;
@property(nonatomic, readonly) NSTimeInterval timeSinceLastDraw;
@property(nonatomic) BOOL pauseOnWillResignActive;
@property(nonatomic) BOOL resumeOnDidBecomeActive;
@end

NS_ASSUME_NONNULL_END
#endif
