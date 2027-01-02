// An app whose screen is drawn by an engine of its own, as Flutter's is: the ways in which such an engine uses the system, after what Flutter's
// public iOS embedder does. A thread draws at each vsync into IOSurfaces by Metal, a layer that only says that it is a CAMetalLayer
// shows them, a hidden view takes the text, and objects that are no views say what is on the screen while VoiceOver runs.
#import <CoreVideo/CoreVideo.h>
#import <IOSurface/IOSurfaceObjC.h>
#import <Metal/Metal.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#define CHECK(x) do { if (!(x)) { NSLog(@"FAIL %s:%d %s", __func__, __LINE__, #x); exit(1); } } while (0)

// ---- The layer ----
@interface Picture : NSObject { @package IOSurface *surface; id<MTLTexture> texture; double shown; _Atomic BOOL waiting; }
@end
@implementation Picture
@end
@interface EngineLayer : CALayer
@property(nonatomic) CGSize drawableSize;
- (Picture *)next;
- (void)present:(Picture *)p after:(id<MTLCommandBuffer>)b;
@end
@implementation EngineLayer {
  id<MTLDevice> _device;
  NSMutableArray<Picture *> *_free;
  Picture *_front;
  int _made;
}
- (instancetype)init { if ((self = [super init])) _device = MTLCreateSystemDefaultDevice(), _free = [NSMutableArray new]; return self; }
- (BOOL)isKindOfClass:(Class)c { return c == CAMetalLayer.class || [super isKindOfClass:c]; }
- (void)setDrawableSize:(CGSize)s { @synchronized (self) { [_free removeAllObjects]; _front = nil; _made = 0; _drawableSize = s; } }
- (Picture *)next {
  for (double end = CACurrentMediaTime() + 1; CACurrentMediaTime() < end; usleep(200)) @synchronized (self) {
    if (_front && _front->waiting) continue;
    if (_made < 3) {
      _made++;
      NSUInteger w = (NSUInteger)_drawableSize.width, h = (NSUInteger)_drawableSize.height;
      Picture *p = [Picture new];
      p->surface = CFBridgingRelease(IOSurfaceCreate((__bridge CFDictionaryRef)@{
        (__bridge id)kIOSurfaceWidth: @(w), (__bridge id)kIOSurfaceHeight: @(h), (__bridge id)kIOSurfacePixelFormat: @(kCVPixelFormatType_32BGRA), (__bridge id)kIOSurfaceBytesPerElement: @4,
        (__bridge id)kIOSurfaceBytesPerRow: @(IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, w * 4)),
        (__bridge id)kIOSurfaceAllocSize: @(IOSurfaceAlignProperty(kIOSurfaceAllocSize, h * IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, w * 4)))}));
      MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:w height:h mipmapped:NO];
      d.usage = MTLTextureUsageRenderTarget;
      p->texture = [_device newTextureWithDescriptor:d iosurface:(__bridge IOSurfaceRef)p->surface plane:0];
      return p;
    }
    Picture *best = nil;  // one that nobody shows, and of those the oldest
    for (Picture *p in _free) if (!best || (best->surface.isInUse && !p->surface.isInUse) || (best->surface.isInUse == p->surface.isInUse && p->shown < best->shown)) best = p;
    if (best) { [_free removeObjectIdenticalTo:best]; return best; }
  }
  return nil;
}
- (void)present:(Picture *)p after:(id<MTLCommandBuffer>)b {
  p->waiting = YES;
  [b addCompletedHandler:^(id<MTLCommandBuffer> x) { p->waiting = NO; }];
  [b commit];
  [b waitUntilScheduled];
  @synchronized (self) {
    if (p->texture.width != (NSUInteger)_drawableSize.width) return;
    if (_front) [_free addObject:_front];
    _front = p, p->shown = CACurrentMediaTime();
  }
  dispatch_async(dispatch_get_main_queue(), ^{
    [self setNeedsDisplay];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.contents = p->surface;
    [CATransaction commit];
  });
}
@end

// ---- The engine ----
@interface Engine : NSObject { @package EngineLayer *layer; CGPoint at; NSString *text; _Atomic int frames; _Atomic BOOL dirty; }
- (void)run;
- (void)change:(void (^)(void))what;  // on the engine's thread, and then a frame
@end
@implementation Engine {
  id<MTLCommandQueue> _queue;
  id<MTLRenderPipelineState> _box;
  NSThread *_thread;
  CADisplayLink *_vsync;
  double _last;
}
- (void)run {
  id<MTLDevice> d = MTLCreateSystemDefaultDevice();
  _queue = [d newCommandQueue];
  id<MTLLibrary> l = [d newLibraryWithSource:@"using namespace metal;\nvertex float4 v(uint i [[vertex_id]], constant float4 &box [[buffer(0)]]) { return float4(i & 1 ? box.z : box.x, i & 2 ? box.w : box.y, 0, 1); }\n"
                                              "fragment float4 f(constant float4 &color [[buffer(0)]]) { return color; }" options:nil error:NULL];
  MTLRenderPipelineDescriptor *p = [MTLRenderPipelineDescriptor new];
  p.vertexFunction = [l newFunctionWithName:@"v"], p.fragmentFunction = [l newFunctionWithName:@"f"], p.colorAttachments[0].pixelFormat = MTLPixelFormatBGRA8Unorm;
  _box = [d newRenderPipelineStateWithDescriptor:p error:NULL];
  CHECK(_box);
  _thread = [[NSThread alloc] initWithBlock:^{
    self->_vsync = [CADisplayLink displayLinkWithTarget:self selector:@selector(vsync:)];
    self->_vsync.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    [self->_vsync addToRunLoop:NSRunLoop.currentRunLoop forMode:NSRunLoopCommonModes];
    while (true) @autoreleasepool { [NSRunLoop.currentRunLoop runMode:NSDefaultRunLoopMode beforeDate:NSDate.distantFuture]; }
  }];
  [_thread start];
}
- (void)change:(void (^)(void))what { [self performSelector:@selector(_change:) onThread:_thread withObject:[what copy] waitUntilDone:NO]; }
- (void)_change:(void (^)(void))what { what(); dirty = YES; _vsync.paused = NO; }
- (void)vsync:(CADisplayLink *)link {
  CHECK(NSThread.currentThread == _thread && link.targetTimestamp > link.timestamp && link.timestamp >= _last && fabs(link.timestamp - CACurrentMediaTime()) < 5);
  _last = link.timestamp;
  // A renderer with a focused editor may keep presenting the same pixels.
  if (!dirty && ![text hasSuffix:@"repeat"]) { link.paused = YES; return; }
  Picture *p = [layer next];
  if (!p) return;
  dirty = NO;
  MTLRenderPassDescriptor *d = [MTLRenderPassDescriptor renderPassDescriptor];
  d.colorAttachments[0].texture = p->texture;
  d.colorAttachments[0].loadAction = MTLLoadActionClear;
  d.colorAttachments[0].clearColor = MTLClearColorMake(1, 1, 1, 1);
  id<MTLCommandBuffer> b = [_queue commandBuffer];
  id<MTLRenderCommandEncoder> e = [b renderCommandEncoderWithDescriptor:d];
  [e setRenderPipelineState:_box];
  float w = p->texture.width, h = p->texture.height;
  for (int i = 0; i < 2; i++) {  // a square where it was touched, and a bar as long as the text
    float x = i ? 0 : (float)at.x - 40, y = i ? 0 : (float)at.y - 40, right = i ? text.length * 40.f : x + 80, below = i ? 40 : y + 80;
    float box[4] = {x / w * 2 - 1, 1 - y / h * 2, right / w * 2 - 1, 1 - below / h * 2}, color[4] = {i ? 0 : 1, 0, i ? 1 : 0, 1};
    if (i ? !text.length : !at.x) continue;
    [e setVertexBytes:box length:16 atIndex:0];
    [e setFragmentBytes:color length:16 atIndex:0];
    [e drawPrimitives:MTLPrimitiveTypeTriangleStrip vertexStart:0 vertexCount:4];
  }
  [e endEncoding];
  [layer present:p after:b];
  frames++;
}
@end

// ---- What takes the text ----
@interface Place : UITextPosition { @package NSUInteger i; }
@end
@implementation Place
@end
@interface Stretch : UITextRange { @package NSRange r; }
@end
static Place *place(NSUInteger i) { Place *p = [Place new]; p->i = i; return p; }
static Stretch *stretch(NSUInteger from, NSUInteger to) { Stretch *s = [Stretch new]; s->r = NSMakeRange(from, to - from); return s; }
@implementation Stretch
- (UITextPosition *)start { return place(r.location); }
- (UITextPosition *)end { return place(NSMaxRange(r)); }
- (BOOL)isEmpty { return !r.length; }
@end
@interface Input : UIView <UITextInput, UIScribbleInteractionDelegate, UITextInteractionDelegate> { @package Engine *engine; NSMutableString *text; NSRange selected; NSRange marked; UILabel *selLabel; int began, ended; }
@property(nonatomic) UIKeyboardType keyboardType;
@property(nonatomic) UITextAutocorrectionType autocorrectionType;
@end
@implementation Input {
  UITextInteraction *_interaction;
}
@synthesize inputDelegate, markedTextStyle, tokenizer;
- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  text = [NSMutableString new], marked = NSMakeRange(NSNotFound, 0);
  tokenizer = [[UITextInputStringTokenizer alloc] initWithTextInput:self];
  _interaction = [UITextInteraction textInteractionForMode:UITextInteractionModeEditable];
  _interaction.textInput = self;
  UIScribbleInteraction *s = [[UIScribbleInteraction alloc] initWithDelegate:self];
  [self addInteraction:s];
  CHECK(s.view == self && s.delegate == self && !s.isHandlingWriting && !UIScribbleInteraction.isPencilInputExpected);
  CHECK(_interaction.textInteractionMode == UITextInteractionModeEditable && _interaction.textInput == self && !_interaction.view);
  UITextChecker *c = [UITextChecker new];
  [c ignoreWord:@"klit"], [UITextChecker learnWord:@"klit"];
  CHECK([c.ignoredWords isEqual:@[@"klit"]] && [UITextChecker hasLearnedWord:@"klit"] && !UITextChecker.availableLanguages.count);
  [UITextChecker unlearnWord:@"klit"];
  CHECK(![UITextChecker hasLearnedWord:@"klit"]);
  return self;
}
- (BOOL)canBecomeFirstResponder { return YES; }
- (void)changed {
  NSString *now = [text copy];
  Engine *e = engine;
  [e change:^{ e->text = now; }];
  // The same repeating picture must still wait for a one-shot inside settle's horizon.
  if ([now hasSuffix:@"repeat"]) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 60LL * NSEC_PER_SEC), dispatch_get_main_queue(), ^{});
}
- (BOOL)hasText { return text.length > 0; }
- (void)replace:(NSRange)r with:(NSString *)s { [text replaceCharactersInRange:r withString:s]; selected = NSMakeRange(r.location + s.length, 0); marked = NSMakeRange(NSNotFound, 0); [self changed]; }
- (void)insertText:(NSString *)s { [self replace:marked.location != NSNotFound ? marked : selected with:s]; }
- (void)deleteBackward {
  if (!selected.length && selected.location) selected = [text rangeOfComposedCharacterSequenceAtIndex:selected.location - 1];
  [self replace:selected with:@""];
}
// Asked before the keyboard changes something: return is an action here and no text, and the first letter stays.
- (BOOL)shouldChangeTextInRange:(UITextRange *)range replacementText:(NSString *)s {
  NSRange r = ((Stretch *)range)->r;
  if (!s.length) NSLog(@"asked to delete %@", NSStringFromRange(r));
  if ([s isEqual:@"\n"]) { [self replace:NSMakeRange(0, text.length) with:@"ok"]; return NO; }
  return s.length || r.location || r.length != 1;
}
- (NSString *)textInRange:(UITextRange *)r { return [text substringWithRange:((Stretch *)r)->r]; }
- (void)replaceRange:(UITextRange *)r withText:(NSString *)s { [self replace:((Stretch *)r)->r with:s]; }
- (UITextRange *)selectedTextRange { return stretch(selected.location, NSMaxRange(selected)); }
- (void)setSelectedTextRange:(UITextRange *)r {
  selected = ((Stretch *)r)->r;
  if (selLabel) selLabel.text = [NSString stringWithFormat:@"sel:%lu,%lu", (unsigned long)selected.location, (unsigned long)selected.length];
}
- (void)interactionWillBegin:(UITextInteraction *)interaction { began++; }
- (void)interactionDidEnd:(UITextInteraction *)interaction { ended++; }
- (UITextRange *)markedTextRange { return marked.location == NSNotFound ? nil : stretch(marked.location, NSMaxRange(marked)); }
- (void)setMarkedText:(NSString *)s selectedRange:(NSRange)r {
  NSRange over = marked.location != NSNotFound ? marked : selected;
  [self replace:over with:s ?: @""];
  marked = NSMakeRange(over.location, s.length);
}
- (void)unmarkText { marked = NSMakeRange(NSNotFound, 0); }
- (UITextPosition *)beginningOfDocument { return place(0); }
- (UITextPosition *)endOfDocument { return place(text.length); }
- (UITextRange *)textRangeFromPosition:(UITextPosition *)a toPosition:(UITextPosition *)b { NSUInteger p = ((Place *)a)->i, q = ((Place *)b)->i; return stretch(MIN(p, q), MAX(p, q)); }
- (UITextPosition *)positionFromPosition:(UITextPosition *)p offset:(NSInteger)n { NSInteger i = (NSInteger)((Place *)p)->i + n; return i < 0 || i > (NSInteger)text.length ? nil : place((NSUInteger)i); }
- (UITextPosition *)positionFromPosition:(UITextPosition *)p inDirection:(UITextLayoutDirection)d offset:(NSInteger)n { return [self positionFromPosition:p offset:d == UITextLayoutDirectionLeft ? -n : n]; }
- (NSComparisonResult)comparePosition:(UITextPosition *)a toPosition:(UITextPosition *)b { return [@(((Place *)a)->i) compare:@(((Place *)b)->i)]; }
- (NSInteger)offsetFromPosition:(UITextPosition *)a toPosition:(UITextPosition *)b { return (NSInteger)((Place *)b)->i - (NSInteger)((Place *)a)->i; }
- (UITextPosition *)positionWithinRange:(UITextRange *)r farthestInDirection:(UITextLayoutDirection)d { return d == UITextLayoutDirectionLeft ? r.start : r.end; }
- (UITextRange *)characterRangeByExtendingPosition:(UITextPosition *)p inDirection:(UITextLayoutDirection)d { return nil; }
- (NSWritingDirection)baseWritingDirectionForPosition:(UITextPosition *)p inDirection:(UITextStorageDirection)d { return NSWritingDirectionNatural; }
- (void)setBaseWritingDirection:(NSWritingDirection)w forRange:(UITextRange *)r {}
- (CGRect)firstRectForRange:(UITextRange *)r { return CGRectZero; }
- (CGRect)caretRectForPosition:(UITextPosition *)p { return CGRectZero; }
- (NSArray *)selectionRectsForRange:(UITextRange *)r { return @[]; }
- (UITextPosition *)closestPositionToPoint:(CGPoint)p {
  NSInteger i = (NSInteger)(p.x / 10.0);
  if (i < 0) i = 0;
  if (i > (NSInteger)text.length) i = (NSInteger)text.length;
  return place((NSUInteger)i);
}
- (UITextPosition *)closestPositionToPoint:(CGPoint)p withinRange:(UITextRange *)r { return r.start; }
- (UITextRange *)characterRangeAtPoint:(CGPoint)p { return nil; }
@end

// ---- What is said of the screen ----
// A container makes its children when it is asked, and tells whose it is only then.
@interface Word : UIAccessibilityElement { @package Engine *engine; UIView *view; int uid; }
@end
@implementation Word
- (BOOL)isAccessibilityElement { return YES; }
- (NSString *)accessibilityLabel { return uid ? @"Send the letter" : @"Drawn by an engine"; }
- (UIAccessibilityTraits)accessibilityTraits { return uid ? UIAccessibilityTraitButton : UIAccessibilityTraitStaticText; }
- (CGRect)accessibilityFrame { return UIAccessibilityConvertFrameToScreenCoordinates(CGRectMake(50, uid ? 300 : 200, 200, 40), view); }
@end
@interface Words : UIAccessibilityElement { @package Engine *engine; UIView *view; }
@end
@implementation Words {
  NSMutableDictionary<NSNumber *, Word *> *_all;
}
- (BOOL)isAccessibilityElement { return NO; }
- (NSInteger)accessibilityElementCount { return 2; }
- (id)accessibilityElementAtIndex:(NSInteger)i {
  if (!_all) _all = [NSMutableDictionary new];
  if (!_all[@(i)]) { Word *w = [[Word alloc] initWithAccessibilityContainer:self]; w->engine = engine, w->view = view, w->uid = (int)i; _all[@(i)] = w; }
  return _all[@(i)];
}
- (NSInteger)indexOfAccessibilityElement:(Word *)e { return e->uid; }
- (id)accessibilityContainer { return view; }
@end

// ---- The view ----
@interface EngineView : UIView { @package Engine *engine; Input *input; UILabel *told; int snapshots; }
@end
@implementation EngineView
+ (Class)layerClass { return EngineLayer.class; }
- (instancetype)initWithFrame:(CGRect)frame {
  if (!(self = [super initWithFrame:frame])) return nil;
  self.multipleTouchEnabled = YES;
  EngineLayer *l = (EngineLayer *)self.layer;
  l.contentsScale = UIScreen.mainScreen.scale;
  engine = [Engine new];
  engine->layer = l;
  // Hidden from the eye, and not from the keyboard.
  UIView *hider = [[UIView alloc] initWithFrame:CGRectZero];
  hider.clipsToBounds = YES;
  input = [[Input alloc] initWithFrame:CGRectMake(0, 0, 1, 1)];
  input->engine = engine;
  [hider addSubview:input];
  [self addSubview:hider];
  [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(listened) name:UIAccessibilityVoiceOverStatusDidChangeNotification object:nil];
  return self;
}
- (void)listened {
  if (!UIAccessibilityIsVoiceOverRunning()) { self.accessibilityElements = nil; return; }
  Words *all = [[Words alloc] initWithAccessibilityContainer:self];
  all->engine = engine, all->view = self;
  self.accessibilityElements = @[all];
  UIAccessibilityPostNotification(UIAccessibilityScreenChangedNotification, all);
}
- (void)layoutSubviews {
  CGSize s = self.bounds.size;
  EngineLayer *l = (EngineLayer *)self.layer;
  CGSize to = CGSizeMake(s.width * l.contentsScale, s.height * l.contentsScale);
  if (CGSizeEqualToSize(to, l.drawableSize)) return;
  l.drawableSize = to;
  [engine change:^{}];
}
- (void)drawLayer:(CALayer *)layer inContext:(CGContextRef)c { snapshots++; }  // for pictures of the view: never for what is on the screen
- (void)send:(NSSet<UITouch *> *)touches event:(UIEvent *)event {
  for (UITouch *t in touches) {
    CHECK(t.type == UITouchTypeDirect && t.majorRadius >= t.majorRadiusTolerance && t.maximumPossibleForce >= t.force && isfinite(t.altitudeAngle) && isfinite([t azimuthAngleInView:nil]) && t.timestamp > 0);
    CHECK([event coalescedTouchesForTouch:t].count >= 1);
    CGPoint p = [t locationInView:self];
    p.x *= self.layer.contentsScale, p.y *= self.layer.contentsScale;
    Engine *e = engine;
    [e change:^{ e->at = p; }];
  }
}
- (void)touchesBegan:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self send:t event:e]; [input becomeFirstResponder]; }
- (void)touchesMoved:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self send:t event:e]; }
- (void)touchesEnded:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e {
  [self send:t event:e];
  told.text = [NSString stringWithFormat:@"%d snapshots", snapshots];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property(strong, nonatomic) UIWindow *window;
@end
@implementation AppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
  self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
  self.window.rootViewController = [UIViewController new];
  UIView *root = self.window.rootViewController.view;
  root.backgroundColor = UIColor.whiteColor;
  UILabel *l = [[UILabel alloc] initWithFrame:CGRectMake(20, 60, 200, 24)];
  l.text = @"Ready";
  [root addSubview:l];
  EngineView *v = [[EngineView alloc] initWithFrame:CGRectMake(0, 100, root.bounds.size.width, 500)];
  v->told = l;
  [v->engine run];
  [root addSubview:v];
  // Custom UITextInput view with UITextInteraction attached for touch selection checks
  Input *selView = [[Input alloc] initWithFrame:CGRectMake(0, 620, root.bounds.size.width, 60)];
  [selView->text setString:@"hello world"];
  UILabel *selLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 690, 200, 24)];
  selLabel.text = @"sel:0,0";
  selView->selLabel = selLabel;
  UITextInteraction *ti = [UITextInteraction textInteractionForMode:UITextInteractionModeNonEditable];
  ti.textInput = selView;
  ti.delegate = selView;
  [selView addInteraction:ti];
  CHECK(ti.view == selView && ti.gesturesForFailureRequirements.count == 4);
  [root addSubview:selView];
  [root addSubview:selLabel];
  [self.window makeKeyAndVisible];
  return YES;
}
@end
int main(int argc, char **argv) { @autoreleasepool { return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class)); } }
