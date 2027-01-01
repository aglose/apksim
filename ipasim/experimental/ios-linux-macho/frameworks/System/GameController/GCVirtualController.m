// A controller drawn on the screen above the app. UNDOCUMENTED: where its elements are and what they look like.
#import "GC_Private.h"

@implementation GCVirtualControllerConfiguration
- (instancetype)init {
  if ((self = [super init])) _elements = [NSSet set];
  return self;
}
@end
@implementation GCVirtualControllerElementConfiguration
@end

// One element. A button is down while a finger is on it, a stick is where the finger is.
@interface ApxGCKnob : UIView
@end
@implementation ApxGCKnob {
  GCControllerElement *_of;
  UIView *_stick;
}
- (instancetype)initApxElement:(GCControllerElement *)e configuration:(GCVirtualControllerElementConfiguration *)configuration {
  _of = e;
  BOOL pad = [e isKindOfClass:[GCControllerDirectionPad class]];
  CGFloat size = pad ? 120 : 48;
  if (!(self = [super initWithFrame:CGRectMake(0, 0, size, size)])) return nil;
  self.isAccessibilityElement = YES;
  self.accessibilityLabel = e->_name;
  self.hidden = configuration.hidden;
  if (configuration.path) {
    CAShapeLayer *shape = [CAShapeLayer layer];
    shape.path = configuration.path.CGPath;
    shape.fillColor = [UIColor colorWithWhite:0.5 alpha:0.5].CGColor;
    [self.layer addSublayer:shape];
    return self;
  }
  self.backgroundColor = [UIColor colorWithWhite:0.5 alpha:0.35];
  self.layer.cornerRadius = size / 2;
  if (pad) {
    _stick = [[UIView alloc] initWithFrame:CGRectMake(size / 2 - 24, size / 2 - 24, 48, 48)];
    _stick.backgroundColor = [UIColor colorWithWhite:1 alpha:0.6];
    _stick.layer.cornerRadius = [e->_name isEqual:GCInputDirectionPad] ? 8 : 24;
    [self addSubview:_stick];
  } else {
    UILabel *label = [[UILabel alloc] initWithFrame:self.bounds];
    label.textAlignment = NSTextAlignmentCenter;
    label.adjustsFontSizeToFitWidth = YES;
    label.textColor = UIColor.whiteColor;
    NSArray *words = [e->_name componentsSeparatedByString:@" "];  // "A" of "Button A", "LT" of "Left Trigger"
    label.text = [words[0] isEqual:@"Button"] ? words.lastObject : [NSString stringWithFormat:@"%@%@", [words[0] substringToIndex:1], [words.lastObject substringToIndex:1]];
    [self addSubview:label];
  }
  return self;
}
- (void)_apxAt:(UITouch *)touch {
  if (![_of isKindOfClass:[GCControllerDirectionPad class]]) return ApxGCChange(_of, @[ @(touch != nil) ]);
  CGFloat half = self.bounds.size.width / 2, x = 0, y = 0;
  if (touch) {
    CGPoint p = [touch locationInView:self];
    x = (p.x - half) / half;
    y = (half - p.y) / half;
    CGFloat far = hypot(x, y);
    if (far > 1) x /= far, y /= far;
    if (!_of.analog) x = fabs(x) > 0.3 ? x : 0, y = fabs(y) > 0.3 ? y : 0;
  }
  _stick.center = CGPointMake(half + x * half / 2, half - y * half / 2);
  ApxGCChange(_of, @[ @(x), @(y) ]);
}
- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxAt:touches.anyObject]; }
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxAt:touches.anyObject]; }
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxAt:nil]; }
- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event { [self _apxAt:nil]; }
@end
@interface ApxGCPanel : UIView
@property (nonatomic, copy) NSDictionary<NSString *, ApxGCKnob *> *knobs;
@end
@implementation ApxGCPanel
- (void)layoutSubviews {
  [super layoutSubviews];
  UIEdgeInsets in = self.safeAreaInsets;
  CGFloat left = in.left + 80, right = self.bounds.size.width - in.right - 80, base = self.bounds.size.height - in.bottom - 80;
  BOOL letters = _knobs[GCInputButtonA] || _knobs[GCInputButtonB] || _knobs[GCInputButtonX] || _knobs[GCInputButtonY];
  CGFloat above = 140, dpad = _knobs[GCInputLeftThumbstick] ? above : 0, group = _knobs[GCInputRightThumbstick] ? above : 0;
  CGFloat topLeft = (_knobs[GCInputLeftThumbstick] || _knobs[GCInputDirectionPad] ? 90 : 0) + (_knobs[GCInputDirectionPad] ? dpad : 0);
  CGFloat topRight = (_knobs[GCInputRightThumbstick] || letters ? 90 : 0) + (letters ? group : 0);
  CGPoint (^at)(CGFloat, CGFloat) = ^(CGFloat x, CGFloat y) { return CGPointMake(x, MAX(base - y, in.top + 30)); };
  _knobs[GCInputLeftThumbstick].center = at(left, 0);
  _knobs[GCInputDirectionPad].center = at(left, dpad);
  _knobs[GCInputRightThumbstick].center = at(right, 0);
  _knobs[GCInputButtonA].center = at(right, group - 46);
  _knobs[GCInputButtonB].center = at(right + 46, group);
  _knobs[GCInputButtonX].center = at(right - 46, group);
  _knobs[GCInputButtonY].center = at(right, group + 46);
  _knobs[GCInputLeftShoulder].center = at(left - 28, topLeft + 16);
  _knobs[GCInputLeftTrigger].center = at(left + 28, topLeft + 16);
  _knobs[GCInputRightShoulder].center = at(right + 28, topRight + 16);
  _knobs[GCInputRightTrigger].center = at(right - 28, topRight + 16);
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {  // the app gets what is between the elements
  UIView *hit = [super hitTest:point withEvent:event];
  return hit == self ? nil : hit;
}
@end
@interface ApxGCWindow : UIWindow
@end
@implementation ApxGCWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
  UIView *hit = [super hitTest:point withEvent:event];
  return hit == self ? nil : hit;
}
@end

@implementation GCVirtualController {
  GCVirtualControllerConfiguration *_configuration;
  NSMutableDictionary<NSString *, GCVirtualControllerElementConfiguration *> *_each;
  GCController *_connected;
  UIWindow *_window;
}
+ (GCVirtualController *)virtualControllerWithConfiguration:(GCVirtualControllerConfiguration *)configuration {
  return [[self alloc] initWithConfiguration:configuration];
}
- (instancetype)initWithConfiguration:(GCVirtualControllerConfiguration *)configuration {
  if ((self = [super init])) {
    _configuration = configuration;
    _each = [NSMutableDictionary dictionary];
  }
  return self;
}
- (void)dealloc {
  GCController *c = _connected;
  UIWindow *w = _window;
  if (c) ApxOnMain(^{
    w.hidden = YES;
    ApxGCConnect(c, NO);
  });
}
- (GCController *)controller { return _connected; }
- (void)_apxDraw {
  ApxGCPanel *panel = (id)_window.rootViewController.view;
  for (UIView *old in panel.subviews) [old removeFromSuperview];
  NSMutableDictionary *knobs = [NSMutableDictionary dictionary];
  for (NSString *name in _configuration.elements) {
    GCControllerElement *e = _connected.physicalInputProfile[name];
    if (!e) {
      apx_log([NSString stringWithFormat:@"GCVirtualController: there is no element %@", name].UTF8String);
      continue;
    }
    ApxGCKnob *k = knobs[name] = [[ApxGCKnob alloc] initApxElement:e configuration:_each[name]];
    [panel addSubview:k];
  }
  panel.knobs = knobs;
  [panel setNeedsLayout];
}
- (void)connectWithReplyHandler:(void (^)(NSError *))reply {
  ApxOnMain(^{
    if (!self->_connected) {
      self->_connected = [[GCController alloc] initApxProfile:[GCExtendedGamepad _apxOf:nil full:NO] category:GCProductCategoryMFi vendor:@"Virtual Controller"];
      if (!self->_configuration.hidden) {
        UIWindow *app = UIApplication.sharedApplication.keyWindow;
        self->_window = [[ApxGCWindow alloc] initWithFrame:app ? app.bounds : UIScreen.mainScreen.bounds];
        self->_window.windowScene = app.windowScene;
        self->_window.windowLevel = UIWindowLevelNormal + 1;
        self->_window.backgroundColor = nil;
        UIViewController *root = [UIViewController new];
        ApxGCPanel *panel = [[ApxGCPanel alloc] initWithFrame:self->_window.bounds];
        panel.multipleTouchEnabled = YES;
        root.view = panel;
        self->_window.rootViewController = root;
        self->_window.hidden = NO;
        [self _apxDraw];
      }
      ApxGCConnect(self->_connected, YES);
    }
    if (reply) reply(nil);
  });
}
- (void)disconnect {
  ApxOnMain(^{
    GCController *c = self->_connected;
    self->_connected = nil;
    self->_window.hidden = YES;
    self->_window = nil;
    if (c) ApxGCConnect(c, NO);
  });
}
- (void)updateConfigurationForElement:(NSString *)element
                        configuration:(GCVirtualControllerElementConfiguration * (^)(GCVirtualControllerElementConfiguration *))config {
  _each[element] = config(_each[element] ?: [GCVirtualControllerElementConfiguration new]);
  if (_window) [self _apxDraw];
}
- (void)setPosition:(CGPoint)p forDirectionPadElement:(NSString *)element {
  GCControllerElement *e = _connected.physicalInputProfile[element];
  if ([e isKindOfClass:[GCControllerDirectionPad class]]) ApxGCChange(e, @[ @(p.x), @(p.y) ]);
}
- (void)setValue:(CGFloat)value forButtonElement:(NSString *)element {
  GCControllerElement *e = _connected.physicalInputProfile[element];
  if ([e isKindOfClass:[GCControllerButtonInput class]]) ApxGCChange(e, @[ @(value) ]);
}
@end
