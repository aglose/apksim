#import "UIKitCore_Private.h"

@interface UIHinge () {
 @package
  CGFloat _angle;
  UIHingeStatus _status;
}
@end
@implementation UIHinge
@synthesize angle = _angle, status = _status;
- (id)copyWithZone:(NSZone *)zone {
  return self;  // the state at one moment
}
@end
@interface UIHingeInteractionUpdate () {
 @package
  UIHinge *_hinge;
}
@end
@implementation UIHingeInteractionUpdate
@synthesize hinge = _hinge;
@end

static UIHinge *gHinge;
static NSHashTable<UIHingeInteraction *> *gWatch;  // those on a view
@implementation UIHingeInteraction {
  void (^_handler)(UIHingeInteraction *, UIHingeInteractionUpdate *);
  __weak UIView *_view;
}
@synthesize enabled = _enabled;
- (instancetype)initWithUpdateHandler:(void (^)(UIHingeInteraction *, UIHingeInteractionUpdate *))handler {
  if ((self = [super init])) {
    _handler = [handler copy];
    _enabled = YES;
  }
  return self;
}
- (UIView *)view { return _view; }
- (void)willMoveToView:(UIView *)view {}
// UNDOCUMENTED: an interaction without a hinge is told so when it comes to a view, so that no app waits for the first word.
- (void)didMoveToView:(UIView *)view {
  _view = view;
  if (!gWatch) gWatch = [NSHashTable weakObjectsHashTable];
  if (view) [gWatch addObject:self];
  else [gWatch removeObject:self];
  __weak UIHingeInteraction *weak = self;
  dispatch_async(dispatch_get_main_queue(), ^{ [weak _apxTell]; });
}
- (void)_apxTell {
  if (!_enabled) return;
  UIHingeInteractionUpdate *u = [(id)[UIHingeInteractionUpdate alloc] init];
  u->_hinge = _view ? gHinge : nil;
  _handler(self, u);
}
@end

UIHingeStatus ApxHingeStatus(void) { return gHinge ? gHinge.status : UIHingeStatusUnknown; }
// UNDOCUMENTED: from which angle on it is closed, or wide open.
char *ApxHingeCommand(int argc, char **argv) {
  static const char *usage = "error: hinge DEGREES|off (180 is flat)";
  if (argc != 2) return strdup(usage);
  UIHinge *h = nil;
  if (strcmp(argv[1], "off")) {
    char *end;
    double degrees = strtod(argv[1], &end);
    if (end == argv[1] || *end || !(degrees >= 0 && degrees <= 360)) return strdup(usage);
    h = [(id)[UIHinge alloc] init];
    h->_angle = degrees * M_PI / 180;
    h->_status = degrees < 1 ? UIHingeStatusClosed : degrees < 179 ? UIHingeStatusPartiallyOpen : UIHingeStatusFullyOpen;
  }
  gHinge = h;
  for (UIHingeInteraction *i in gWatch.allObjects) [i _apxTell];
  ApxHingeMoved();
  return strdup("ok");
}
