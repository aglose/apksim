// GLKView and GLKViewController over EAGLContext.
#import <GLKit/GLKit.h>
#import "../../OpenGLES/EAGL_Private.h"
#include "apx.h"

@implementation GLKView {
  GLuint _frame, _color, _depth, _samples, _sampled;  // _samples: the framebuffer that is drawn to with multisampling, _sampled its colours
  GLint _wide, _high;
}
+ (Class)layerClass { return CAEAGLLayer.class; }
- (void)apxStart {
  _enableSetNeedsDisplay = YES;
  self.opaque = YES;
  self.contentScaleFactor = UIScreen.mainScreen.scale;
}
- (instancetype)initWithFrame:(CGRect)frame {
  if ((self = [super initWithFrame:frame])) [self apxStart];
  return self;
}
- (instancetype)initWithFrame:(CGRect)frame context:(EAGLContext *)context {
  if ((self = [self initWithFrame:frame])) _context = context;
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self apxStart];
  return self;
}
- (void)dealloc { [self deleteDrawable]; }

- (void)setContext:(EAGLContext *)context {
  if (context == _context) return;
  [self deleteDrawable];
  _context = context;
}
#define FORMAT(Name, name) \
  - (void)setDrawable##Name:(GLKViewDrawable##Name)name { if (name != _drawable##Name) { _drawable##Name = name; [self deleteDrawable]; } }
FORMAT(ColorFormat, format) FORMAT(DepthFormat, format) FORMAT(StencilFormat, format) FORMAT(Multisample, multisample)
#undef FORMAT
- (CGSize)apxPixels {
  CGSize s = self.bounds.size;
  return CGSizeMake(round(s.width * self.contentScaleFactor), round(s.height * self.contentScaleFactor));
}
- (NSInteger)drawableWidth { return (NSInteger)self.apxPixels.width; }
- (NSInteger)drawableHeight { return (NSInteger)self.apxPixels.height; }

- (void)deleteDrawable {
  if (!_frame) return;
  EAGLContext *before = EAGLContext.currentContext;
  if ([EAGLContext setCurrentContext:_context]) {
    glBindRenderbuffer(GL_RENDERBUFFER, _color);
    [_context renderbufferStorage:GL_RENDERBUFFER fromDrawable:nil];
    glDeleteFramebuffers(1, &_frame);
    glDeleteRenderbuffers(1, &_color);
    if (_depth) glDeleteRenderbuffers(1, &_depth);
    if (_samples) { glDeleteFramebuffers(1, &_samples); glDeleteRenderbuffers(1, &_sampled); }
  }
  [EAGLContext setCurrentContext:before];
  _frame = _color = _depth = _samples = _sampled = 0;
}
- (void)bindDrawable {
  CGSize pixels = self.apxPixels;
  if (!_context || pixels.width < 1 || pixels.height < 1) return;
  if (_frame && (_wide != (GLint)pixels.width || _high != (GLint)pixels.height)) [self deleteDrawable];
  [EAGLContext setCurrentContext:_context];
  if (!_frame) {
    CAEAGLLayer *layer = (CAEAGLLayer *)self.layer;
    BOOL small = _drawableColorFormat == GLKViewDrawableColorFormatRGB565, linear = _drawableColorFormat == GLKViewDrawableColorFormatSRGBA8888;
    layer.drawableProperties = @{kEAGLDrawablePropertyRetainedBacking : @NO,
                                 kEAGLDrawablePropertyColorFormat : small ? kEAGLColorFormatRGB565 : linear ? kEAGLColorFormatSRGBA8 : kEAGLColorFormatRGBA8};
    glGenFramebuffers(1, &_frame);
    glGenRenderbuffers(1, &_color);
    glBindFramebuffer(GL_FRAMEBUFFER, _frame);
    glBindRenderbuffer(GL_RENDERBUFFER, _color);
    [_context renderbufferStorage:GL_RENDERBUFFER fromDrawable:layer];
    glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, _color);
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_WIDTH, &_wide);
    glGetRenderbufferParameteriv(GL_RENDERBUFFER, GL_RENDERBUFFER_HEIGHT, &_high);
    GLsizei samples = _drawableMultisample == GLKViewDrawableMultisample4X ? 4 : 0;
    if (samples) {
      glGenFramebuffers(1, &_samples);
      glGenRenderbuffers(1, &_sampled);
      glBindFramebuffer(GL_FRAMEBUFFER, _samples);
      glBindRenderbuffer(GL_RENDERBUFFER, _sampled);
      glRenderbufferStorageMultisample(GL_RENDERBUFFER, samples, small ? GL_RGB565 : linear ? GL_SRGB8_ALPHA8 : GL_RGBA8, _wide, _high);
      glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_COLOR_ATTACHMENT0, GL_RENDERBUFFER, _sampled);
    }
    BOOL stencil = _drawableStencilFormat == GLKViewDrawableStencilFormat8;
    if (_drawableDepthFormat || stencil) {
      glGenRenderbuffers(1, &_depth);
      glBindRenderbuffer(GL_RENDERBUFFER, _depth);
      GLenum format = stencil ? _drawableDepthFormat ? GL_DEPTH24_STENCIL8 : GL_STENCIL_INDEX8 : _drawableDepthFormat == GLKViewDrawableDepthFormat16 ? GL_DEPTH_COMPONENT16 : GL_DEPTH_COMPONENT24;
      glRenderbufferStorageMultisample(GL_RENDERBUFFER, samples, format, _wide, _high);
      if (_drawableDepthFormat) glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_DEPTH_ATTACHMENT, GL_RENDERBUFFER, _depth);
      if (stencil) glFramebufferRenderbuffer(GL_FRAMEBUFFER, GL_STENCIL_ATTACHMENT, GL_RENDERBUFFER, _depth);
    }
  }
  glBindRenderbuffer(GL_RENDERBUFFER, _color);
  glBindFramebuffer(GL_FRAMEBUFFER, _samples ?: _frame);
  glViewport(0, 0, _wide, _high);
}

- (BOOL)apxDraw {
  [self bindDrawable];
  if (!_frame) return NO;
  if (_delegate) [_delegate glkView:self drawInRect:self.bounds];
  else [self drawRect:self.bounds];
  [EAGLContext setCurrentContext:_context];
  if (_samples) {
    GLboolean cuts = glIsEnabled(GL_SCISSOR_TEST);
    if (cuts) glDisable(GL_SCISSOR_TEST);
    glBindFramebuffer(GL_READ_FRAMEBUFFER, _samples);
    glBindFramebuffer(GL_DRAW_FRAMEBUFFER, _frame);
    glBlitFramebuffer(0, 0, _wide, _high, 0, 0, _wide, _high, GL_COLOR_BUFFER_BIT, GL_NEAREST);
    if (cuts) glEnable(GL_SCISSOR_TEST);
    glBindFramebuffer(GL_FRAMEBUFFER, _samples);
  }
  glBindRenderbuffer(GL_RENDERBUFFER, _color);
  return YES;
}
- (void)display {
  if ([self apxDraw]) [_context presentRenderbuffer:GL_RENDERBUFFER];
}
- (void)drawRect:(CGRect)rect { (void)rect; }
- (void)displayLayer:(CALayer *)layer { (void)layer; if (_enableSetNeedsDisplay) [self display]; }
- (void)setNeedsDisplay { if (_enableSetNeedsDisplay) [super setNeedsDisplay]; }
- (void)setNeedsDisplayInRect:(CGRect)rect { if (_enableSetNeedsDisplay) [super setNeedsDisplayInRect:rect]; }
- (void)layoutSubviews {
  [super layoutSubviews];
  if (_wide != self.drawableWidth || _high != self.drawableHeight) [self setNeedsDisplay];  // also when there was no room to draw in until now
}
- (UIImage *)snapshot {
  CGImageRef image = [self apxDraw] ? [_context apxCopyRenderbuffer:_color opaque:self.opaque] : NULL;
  if (!image) return [UIImage new];
  UIImage *picture = [UIImage imageWithCGImage:image scale:self.contentScaleFactor orientation:UIImageOrientationUp];
  CGImageRelease(image);
  return picture;
}
@end

@implementation GLKViewController {
  CADisplayLink *_link;
  NSTimeInterval _first, _resumed, _updated, _drawn;
  BOOL _visible, _heldBack;  // _heldBack: paused by the app going to the background
}
- (void)apxStart {
  _preferredFramesPerSecond = 30;
  _pauseOnWillResignActive = _resumeOnDidBecomeActive = YES;
  NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
  [center addObserver:self selector:@selector(apxResign) name:UIApplicationWillResignActiveNotification object:nil];
  [center addObserver:self selector:@selector(apxActive) name:UIApplicationDidBecomeActiveNotification object:nil];
}
- (instancetype)initWithNibName:(NSString *)nib bundle:(NSBundle *)bundle {
  if ((self = [super initWithNibName:nib bundle:bundle])) [self apxStart];
  return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
  if ((self = [super initWithCoder:coder])) [self apxStart];
  return self;
}
- (void)loadView {
  [super loadView];
  if (self.nibName || [self.view isKindOfClass:GLKView.class]) return;
  self.view = [[GLKView alloc] initWithFrame:UIScreen.mainScreen.bounds];
}
- (void)viewDidLoad {
  [super viewDidLoad];
  if (![self.view isKindOfClass:GLKView.class]) return;
  GLKView *view = (GLKView *)self.view;
  view.enableSetNeedsDisplay = NO;
  if (!view.delegate) view.delegate = self;
}
- (void)glkView:(GLKView *)view drawInRect:(CGRect)rect { (void)view; (void)rect; }
- (NSInteger)framesPerSecond { return _preferredFramesPerSecond > 0 ? 60 / MAX(1, 60 / MIN(60, _preferredFramesPerSecond)) : 60; }
- (void)setPreferredFramesPerSecond:(NSInteger)n {
  _preferredFramesPerSecond = n;
  _link.preferredFramesPerSecond = self.framesPerSecond;
}
- (void)setPaused:(BOOL)paused {
  if (paused == _paused) return;
  if ([_delegate respondsToSelector:@selector(glkViewController:willPause:)]) [_delegate glkViewController:self willPause:paused];
  _paused = paused;
  [self apxRun];
}
- (void)apxResign { if (_pauseOnWillResignActive && !_paused) { self.paused = YES; _heldBack = YES; } }
- (void)apxActive { if (_resumeOnDidBecomeActive && _heldBack) self.paused = NO; _heldBack = NO; }
- (void)viewWillAppear:(BOOL)animated { [super viewWillAppear:animated]; _visible = YES; [self apxRun]; }
- (void)viewDidDisappear:(BOOL)animated { [super viewDidDisappear:animated]; _visible = NO; [self apxRun]; }
- (void)apxRun {
  BOOL run = _visible && !_paused;
  if (run == (_link != nil)) return;
  if (!run) { [_link invalidate]; _link = nil; return; }
  _resumed = apx_now();
  if (!_first) _first = _resumed;
  _updated = _drawn = _resumed;
  _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(apxFrame)];
  _link.preferredFramesPerSecond = self.framesPerSecond;
  [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)apxFrame {
  if (_delegate) [_delegate glkViewControllerUpdate:self];
  else if ([self respondsToSelector:@selector(update)]) ((void (*)(id, SEL))[self methodForSelector:@selector(update)])(self, @selector(update));
  _updated = apx_now();
  if (![self.view isKindOfClass:GLKView.class]) return;
  [(GLKView *)self.view display];
  _drawn = apx_now();
  _framesDisplayed++;
}
- (NSTimeInterval)timeSinceFirstResume { return _first ? apx_now() - _first : 0; }
- (NSTimeInterval)timeSinceLastResume { return _resumed ? apx_now() - _resumed : 0; }
- (NSTimeInterval)timeSinceLastUpdate { return _updated ? apx_now() - _updated : 0; }
- (NSTimeInterval)timeSinceLastDraw { return _drawn ? apx_now() - _drawn : 0; }
@end
