// The pencil is the control server's: `pencil tap [X Y]`, `pencil squeeze [X Y]` (or one phase of it: `squeeze began X Y`),
// and what the user has set for it: `pencil prefers tap|squeeze ACTION`, `pencil only on|off`, `pencil hover on|off`.
#import "UIKitCore_Private.h"
#import "ApxSystem_Private.h"
#import <UIKit/UIPencilInteraction.h>
#include <math.h>
#include "apx.h"

static NSHashTable<UIPencilInteraction *> *gAll;
// UNDOCUMENTED: the settings of a new device. A tap changes to the eraser and a squeeze shows the palette.
static UIPencilPreferredAction gTap = UIPencilPreferredActionSwitchEraser, gSqueeze = UIPencilPreferredActionShowContextualPalette;
static BOOL gOnly, gHover = YES;

@implementation UIPencilHoverPose
static UIPencilHoverPose *pose(UIView *view, const CGPoint *at) {  // held a little above the screen, leaning to the right
  if (!at || !view.window) return nil;
  UIPencilHoverPose *p = [UIPencilHoverPose new];
  p->_location = [view convertPoint:*at fromView:nil];
  p->_zOffset = 0.5;
  p->_altitudeAngle = M_PI / 4;
  p->_azimuthUnitVector = CGVectorMake(1, 0);
  return p;
}
@end
@implementation UIPencilInteractionTap {
 @package
  NSTimeInterval _timestamp;
  UIPencilHoverPose *_hoverPose;
}
@end
@implementation UIPencilInteractionSqueeze {
 @package
  NSTimeInterval _timestamp;
  UIPencilInteractionPhase _phase;
  UIPencilHoverPose *_hoverPose;
}
@end

@implementation UIPencilInteraction
@synthesize view = _view;
+ (UIPencilPreferredAction)preferredTapAction { return gTap; }
+ (UIPencilPreferredAction)preferredSqueezeAction { return gSqueeze; }
+ (BOOL)prefersPencilOnlyDrawing { return gOnly; }
+ (BOOL)prefersHoverToolPreview { return gHover; }
- (instancetype)init {
  if ((self = [super init])) {
    _enabled = YES;
    if (!gAll) gAll = [NSHashTable weakObjectsHashTable];
    [gAll addObject:self];
  }
  return self;
}
- (instancetype)initWithDelegate:(id<UIPencilInteractionDelegate>)delegate {
  if ((self = [self init])) _delegate = delegate;
  return self;
}
- (void)willMoveToView:(UIView *)view {}
- (void)didMoveToView:(UIView *)view { _view = view; }
@end

static int tell(BOOL squeeze, UIPencilInteractionPhase phase, const CGPoint *at) {
  int heard = 0;
  for (UIPencilInteraction *i in gAll.allObjects) {
    id<UIPencilInteractionDelegate> d = i.delegate;
    if (!i.enabled || !i.view.window || !d) continue;
    UIPencilHoverPose *over = pose(i.view, at);
    heard++;
    if (squeeze) {
      UIPencilInteractionSqueeze *s = [UIPencilInteractionSqueeze new];
      s->_timestamp = apx_now(), s->_phase = phase, s->_hoverPose = over;
      if ([d respondsToSelector:@selector(pencilInteraction:didReceiveSqueeze:)]) [d pencilInteraction:i didReceiveSqueeze:s];
      continue;
    }
    UIPencilInteractionTap *t = [UIPencilInteractionTap new];
    t->_timestamp = apx_now(), t->_hoverPose = over;
    if ([d respondsToSelector:@selector(pencilInteraction:didReceiveTap:)]) [d pencilInteraction:i didReceiveTap:t];
    else if ([d respondsToSelector:@selector(pencilInteractionDidTap:)]) [d pencilInteractionDidTap:i];
  }
  return heard;
}
static int named(const char *name, const char *const *names, int n) {
  for (int i = 0; i < n; i++) if (!strcmp(name, names[i])) return i;
  return -1;
}
char *ApxPencilCommand(int argc, char **argv) {
  static const char *const phases[] = {"began", "changed", "ended", "cancelled"};
  static const char *const actions[] = {"ignore", "eraser", "previous", "palette", "ink", "contextual", "shortcut"};
  const char *what = argc > 1 ? argv[1] : "";
  char *usage = "error: pencil tap [X Y] | squeeze [began|changed|ended|cancelled] [X Y] | prefers tap|squeeze ACTION | only on|off | hover on|off";
  if (!strcmp(what, "prefers") && argc == 4) {
    int a = named(argv[3], actions, 7);
    if (a < 0) return strdup("error: ignore, eraser, previous, palette, ink, contextual or shortcut");
    if (!strcmp(argv[2], "tap")) gTap = a;
    else if (!strcmp(argv[2], "squeeze")) gSqueeze = a;
    else return strdup(usage);
    return strdup("ok");
  }
  if ((!strcmp(what, "only") || !strcmp(what, "hover")) && argc == 3) {
    if (strcmp(argv[2], "on") && strcmp(argv[2], "off")) return strdup(usage);
    *(*what == 'o' ? &gOnly : &gHover) = !strcmp(argv[2], "on");
    return strdup("ok");
  }
  BOOL squeeze = !strcmp(what, "squeeze");
  if (!squeeze && strcmp(what, "tap")) return strdup(usage);
  int next = 2, phase = squeeze && argc > 2 ? named(argv[2], phases, 4) : -1;
  if (phase >= 0) next++;
  double x = 0, y = 0;
  BOOL there = argc == next + 2;
  if (argc != next && !there) return strdup(usage);
  if (there && !(ApxNumber([NSString stringWithUTF8String:argv[next]], &x) && ApxNumber([NSString stringWithUTF8String:argv[next + 1]], &y) &&
                 fabs(x) <= 1e6 && fabs(y) <= 1e6)) return strdup(usage);
  int w, h;
  double scale;
  ApxScreenSize(&w, &h, &scale);
  CGPoint at = CGPointMake(x / scale, y / scale);
  const CGPoint *given = there ? &at : NULL;
  int heard = tell(squeeze, phase < 0 ? UIPencilInteractionPhaseBegan : phase, given);
  if (squeeze && phase < 0) tell(YES, UIPencilInteractionPhaseEnded, given);
  return strdup(heard ? "ok" : "error: nothing on the screen listens to a pencil");
}
