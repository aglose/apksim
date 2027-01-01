// The rectangle that a pointer draws from an empty place. There is no pointer here: `band X1 Y1 X2 Y2 [shift] [command]
// [option] [control]` of the control server draws one, and a finger never does, as on a device.
#import "UIKitCore_Private.h"
#import "ApxSystem_Private.h"
#import <UIKit/UIBandSelectionInteraction.h>
#include "apx.h"

@interface UIBandSelectionInteraction ()
- (BOOL)_apxFrom:(CGPoint)from to:(CGPoint)to with:(UIKeyModifierFlags)flags;
@end
@implementation UIBandSelectionInteraction {
  void (^_handler)(UIBandSelectionInteraction *);
  UIView *_band;
}
@synthesize view = _view;
- (instancetype)initWithSelectionHandler:(void (^)(UIBandSelectionInteraction *))handler {
  if ((self = [super init])) {
    _handler = [handler copy];
    _enabled = YES;
    _selectionRect = CGRectNull;
  }
  return self;
}
- (void)willMoveToView:(UIView *)view {}
- (void)didMoveToView:(UIView *)view { _view = view; }
- (void)_apxBe:(UIBandSelectionInteractionState)state {
  _state = state;
  if (_handler) _handler(self);
}
- (BOOL)_apxFrom:(CGPoint)from to:(CGPoint)to with:(UIKeyModifierFlags)flags {
  UIView *v = _view;
  if (!_enabled || _state != UIBandSelectionInteractionStatePossible) return NO;
  if (_shouldBeginHandler && !_shouldBeginHandler(self, from)) return NO;
  _initialModifierFlags = flags;
  _band = [UIView new];
  _band.userInteractionEnabled = NO;
  _band.backgroundColor = [UIColor.systemGrayColor colorWithAlphaComponent:0.25];
  _band.layer.borderWidth = 1;
  _band.layer.borderColor = [UIColor.systemGrayColor colorWithAlphaComponent:0.6].CGColor;
  [v addSubview:_band];
  const int steps = 10;
  for (int i = 0; i <= steps; i++) {
    double k = (double)i / steps;
    _selectionRect = CGRectStandardize(CGRectMake(from.x, from.y, (to.x - from.x) * k, (to.y - from.y) * k));
    _band.frame = _selectionRect;
    [self _apxBe:i ? UIBandSelectionInteractionStateSelecting : UIBandSelectionInteractionStateBegan];
    apx_run_loop(apx_now() + 0.02, 0);
    if (!_enabled || _view != v || !v.window) break;  // the app has had enough
  }
  [self _apxBe:UIBandSelectionInteractionStateEnded];
  [_band removeFromSuperview];
  _band = nil;
  _selectionRect = CGRectNull;
  _state = UIBandSelectionInteractionStatePossible;
  return YES;
}
@end

char *ApxBandCommand(int argc, char **argv) {
  const char *usage = "error: band X1 Y1 X2 Y2 [shift] [command] [option] [control]";
  double n[4];
  if (argc < 5) return strdup(usage);
  for (int i = 0; i < 4; i++)
    if (!ApxNumber([NSString stringWithUTF8String:argv[i + 1]], &n[i]) || fabs(n[i]) > 1e6) return strdup(usage);
  int w, h;
  double scale;
  ApxScreenSize(&w, &h, &scale);
  CGPoint from = CGPointMake(n[0] / scale, n[1] / scale), to = CGPointMake(n[2] / scale, n[3] / scale);
  UIKeyModifierFlags flags = 0;
  for (int i = 5; i < argc; i++) {
    UIKeyModifierFlags f = !strcmp(argv[i], "shift") ? UIKeyModifierShift : !strcmp(argv[i], "command") ? UIKeyModifierCommand
                           : !strcmp(argv[i], "option") ? UIKeyModifierAlternate : !strcmp(argv[i], "control") ? UIKeyModifierControl : 0;
    if (!f) return strdup(usage);
    flags |= f;
  }
  UIWindow *window = ApxMainWindow();
  for (UIView *v = [window hitTest:from withEvent:nil]; v; v = v.superview)
    for (id<UIInteraction> i in [v.interactions copy])
      if ([(id)i isKindOfClass:UIBandSelectionInteraction.class] &&
          [(UIBandSelectionInteraction *)i _apxFrom:[v convertPoint:from fromView:nil] to:[v convertPoint:to fromView:nil] with:flags])
        return strdup("ok");
  return strdup("error: nothing there is selected by a band");
}
