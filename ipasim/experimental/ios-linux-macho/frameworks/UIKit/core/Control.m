// The commands of the control channel that concern the app, and the kit's side of the host (ApxUI). A gesture is played
// by this thread in a nested run of the main loop: the app goes on drawing, and the reply comes when it is over.
#import "UIKitCore_Private.h"
#import "ApxSystem_Private.h"
#import "Biometrics_Private.h"
#import "ApxLoop.h"
#include <dlfcn.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>

#define STEP 0.016

static double gScale(void) {
  int w, h;
  double scale;
  ApxScreenSize(&w, &h, &scale);
  return scale;
}
static char *ok(void) { return strdup("ok"); }
static char *errorOf(NSString *text) { return strdup([@"error: " stringByAppendingString:text].UTF8String); }

// ---- Gestures ----
static BOOL gPlaying;
static double gDue;  // when the next step is to happen
static void send(int id, UITouchPhase phase, CGPoint px) {
  double k = gScale();
  ApxFinger f = {id, phase, CGPointMake(px.x / k, px.y / k)};
  ApxTouchesSend(&f, 1);
}
static void send2(UITouchPhase phase, CGPoint a, CGPoint b) {
  double k = gScale();
  ApxFinger f[2] = {{101, phase, CGPointMake(a.x / k, a.y / k)}, {102, phase, CGPointMake(b.x / k, b.y / k)}};
  ApxTouchesSend(f, 2);
}
static void start(void) {
  gPlaying = YES;
  gDue = apx_now();
  ApxTouchScript(0);
}
// Time passes: for the touches exactly this long, for everything else at least.
static void pass(double seconds) {
  gDue += seconds;
  double now = apx_now();
  if (gDue < now) gDue = now;
  apx_run_loop(gDue + 0.0005, 0);
  ApxTouchScript(seconds);
}
static void finish(void) {
  ApxTouchScript(-1);
  gPlaying = NO;
}
static void tapAt(CGPoint px, double hold) {
  start();
  send(100, UITouchPhaseBegan, px);
  for (double t = 0; t < hold; t += 0.1) pass(fmin(0.1, hold - t));
  send(100, UITouchPhaseEnded, px);
  finish();
}
static void slide(CGPoint a, CGPoint b, double seconds, double hold) {
  start();
  send(100, UITouchPhaseBegan, a);
  int n = (int)fmax(1, round(seconds / STEP));
  for (int i = 1; i <= n; i++) {
    pass(seconds / n);
    double u = (double)i / n;
    send(100, UITouchPhaseMoved, CGPointMake(a.x + (b.x - a.x) * u, a.y + (b.y - a.y) * u));
  }
  if (hold > 0) pass(hold);
  send(100, UITouchPhaseEnded, b);
  finish();
}
static void lift(CGPoint a, CGPoint b) {  // a finger that rests until something comes with it
  start();
  send(100, UITouchPhaseBegan, a);
  pass(0.8);
  for (int i = 1; i <= 20; i++) {
    send(100, UITouchPhaseMoved, CGPointMake(a.x + (b.x - a.x) * i / 20, a.y + (b.y - a.y) * i / 20));
    pass(0.02);
  }
  pass(0.2);
  send(100, UITouchPhaseEnded, b);
  finish();
}
static void pinch(CGPoint c, double from, double to, double seconds) {
  start();
  send2(UITouchPhaseBegan, CGPointMake(c.x - from / 2, c.y), CGPointMake(c.x + from / 2, c.y));
  int n = (int)fmax(1, round(seconds / STEP));
  double d = from;
  for (int i = 1; i <= n; i++) {
    pass(seconds / n);
    d = from + (to - from) * i / n;
    send2(UITouchPhaseMoved, CGPointMake(c.x - d / 2, c.y), CGPointMake(c.x + d / 2, c.y));
  }
  send2(UITouchPhaseEnded, CGPointMake(c.x - d / 2, c.y), CGPointMake(c.x + d / 2, c.y));
  finish();
}
// The gestures of UI tests (UITestTree.m), in points.
void ApxGestureTap(CGPoint at, int taps, int fingers, double hold) {
  start();
  for (int i = 0; i < taps; i++) {
    if (i) pass(0.1);
    for (int end = 0; end < 2; end++) {
      ApxFinger f[10];
      for (int n = 0; n < fingers; n++) f[n] = (ApxFinger){100 + n, end ? UITouchPhaseEnded : UITouchPhaseBegan, CGPointMake(at.x + (n - (fingers - 1) / 2.0) * 20, at.y)};
      ApxTouchesSend(f, fingers);
      for (double t = 0; !end && t < hold; t += 0.1) pass(fmin(0.1, hold - t));
    }
  }
  finish();
}
void ApxGestureDrag(CGPoint a, CGPoint b, double press, double seconds, double hold) {
  double k = gScale();
  start();
  send(100, UITouchPhaseBegan, CGPointMake(a.x * k, a.y * k));
  for (double t = 0; t < press; t += 0.1) pass(fmin(0.1, press - t));
  int n = (int)fmax(1, round(seconds / STEP));
  for (int i = 1; i <= n; i++) {
    pass(seconds / n);
    send(100, UITouchPhaseMoved, CGPointMake((a.x + (b.x - a.x) * i / n) * k, (a.y + (b.y - a.y) * i / n) * k));
  }
  for (double t = 0; t < hold; t += 0.1) pass(fmin(0.1, hold - t));
  send(100, UITouchPhaseEnded, CGPointMake(b.x * k, b.y * k));
  finish();
}
void ApxGestureTwist(CGPoint at, double radians, double seconds) {
  double k = gScale(), r = 60;
  start();
  int n = (int)fmax(1, round(seconds / STEP));
  for (int i = 0; i <= n + 1; i++) {
    double a = radians * fmin(i, n) / n;
    CGPoint d = CGPointMake(cos(a) * r, sin(a) * r);
    send2(i > n ? UITouchPhaseEnded : i ? UITouchPhaseMoved : UITouchPhaseBegan, CGPointMake((at.x - d.x) * k, (at.y - d.y) * k), CGPointMake((at.x + d.x) * k, (at.y + d.y) * k));
    if (i < n) pass(seconds / n);
  }
  finish();
}
static double seconds(int argc, char **argv, int at) {
  double ms = argc > at ? atof(argv[at]) : 0;
  return (ms < 16 ? 300 : fmin(ms, 10000)) / 1000;
}
static BOOL numbers(int argc, char **argv, int from, int n) {
  if (argc < from + n) return NO;
  for (int i = from; i < from + n; i++) {
    char *end;
    double v = strtod(argv[i], &end);
    if (end == argv[i] || *end || !isfinite(v)) return NO;
  }
  return YES;
}

// ---- Commands ----
static char *cmdTouch(int argc, char **argv) {
  if (argc < 4 || !numbers(argc, argv, 2, 2)) return errorOf(@"touch down|move|up|cancel X Y");
  CGPoint p = CGPointMake(atof(argv[2]), atof(argv[3]));
  int finger = argc > 4 ? atoi(argv[4]) : 0;
  if (!strcmp(argv[1], "down")) {
    send(finger, UITouchPhaseCancelled, p);  // one that was never lifted
    send(finger, UITouchPhaseBegan, p);
  } else if (!strcmp(argv[1], "move")) {
    send(finger, UITouchPhaseMoved, p);
  } else if (!strcmp(argv[1], "up")) {
    send(finger, UITouchPhaseEnded, p);
  } else if (!strcmp(argv[1], "cancel")) {
    send(finger, UITouchPhaseCancelled, p);
  } else {
    return errorOf(@"touch down|move|up|cancel X Y");
  }
  return ok();
}
static char *cmdWheel(int argc, char **argv) {
  if (!numbers(argc, argv, 1, 3)) return errorOf(@"wheel X Y AMOUNT");
  double k = gScale();
  CGPoint p = CGPointMake(atof(argv[1]) / k, atof(argv[2]) / k);
  double left = -atof(argv[3]) * 40;
  for (UIWindow *w in ApxWindows.reverseObjectEnumerator.allObjects) {
    UIView *hit = [w hitTest:ApxFromScreen(p, w) withEvent:nil];
    if (!hit) continue;
    UIScrollView *s = [hit isKindOfClass:[UIScrollView class]] ? (UIScrollView *)hit : ApxScrollViewAround(hit);
    for (; s; s = ApxScrollViewAround(s)) {
      double before = s.contentOffset.y;
      [s _apxWheel:CGPointMake(0, left)];
      if (s.contentOffset.y != before) break;
    }
    break;
  }
  return ok();
}
static char *type(NSString *text) {
  UIResponder *r = ApxFirstResponder();
  if (!r || !apx_type_text(r, text)) return errorOf(@"no focused text input");
  return ok();
}
static char *cmdKey(int argc, char **argv) {
  if (argc < 2) return errorOf(@"key NAME [COUNT] [ctrl|shift|alt|meta]");
  int count = 1, i = 2;
  if (argc > 2 && atoi(argv[2]) > 0) count = MIN(500, atoi(argv[i++]));
  UIKeyModifierFlags flags = 0;
  for (; i < argc; i++) {
    if (!strcasecmp(argv[i], "shift")) flags |= UIKeyModifierShift;
    if (!strcasecmp(argv[i], "ctrl")) flags |= UIKeyModifierControl;
    if (!strcasecmp(argv[i], "alt")) flags |= UIKeyModifierAlternate;
    if (!strcasecmp(argv[i], "meta") || !strcasecmp(argv[i], "cmd")) flags |= UIKeyModifierCommand;
  }
  if (!strcasecmp(argv[1], "HOME")) {
    ApxAppBackground();
    return ok();
  }
  for (int n = 0; n < count; n++) {
    int used = ApxKeyPress(argv[1], flags);
    if (used < 0) return errorOf([NSString stringWithFormat:@"no key %s", argv[1]]);
    if (!used) return errorOf(@"no focused text input");
  }
  return ok();
}
static char *cmdBack(void) {
  if (apx_vc_back(ApxMainWindow())) return ok();
  int w, h;
  double scale;
  ApxScreenSize(&w, &h, &scale);
  slide(CGPointMake(4, h / 2.0), CGPointMake(w * 0.65, h / 2.0), 0.22, 0);
  return ok();
}
static char *cmdViewTree(const char *file) {
  char *tree = ApxViewTree();
  size_t n = strlen(tree);
  if (file) {
    FILE *f = fopen(file, "w");
    BOOL written = f && fwrite(tree, 1, n, f) == n;
    if (f && fclose(f) != 0) written = NO;
    int lines = 0;
    for (char *c = tree; *c; c++) lines += *c == '\n';
    free(tree);
    char reply[600];
    if (written) snprintf(reply, sizeof reply, "ok, %d lines in %.500s", lines, file);
    else snprintf(reply, sizeof reply, "error: failed to write viewtree: %.500s", file);
    return strdup(reply);
  }
  while (n && tree[n - 1] == '\n') tree[--n] = 0;
  NSString *s = [[NSString stringWithUTF8String:tree] stringByReplacingOccurrencesOfString:@"\n" withString:@"; "];
  free(tree);
  return strdup(s.UTF8String);
}
static char *cmdRotate(const char *to) {
  UIInterfaceOrientation now = ApxDeviceTurned ?: ApxOrientation, next = now;
  // The four orientations in the order the device goes through when it is turned to the left.
  const UIInterfaceOrientation round[] = {UIInterfaceOrientationPortrait, UIInterfaceOrientationLandscapeRight,
                                          UIInterfaceOrientationPortraitUpsideDown,
                                          UIInterfaceOrientationLandscapeLeft};
  int at = 0;
  while (at < 3 && round[at] != now) at++;
  if (!strcmp(to, "portrait")) next = UIInterfaceOrientationPortrait;
  else if (!strcmp(to, "landscape"))
    next = UIInterfaceOrientationIsLandscape(now) ? now : UIInterfaceOrientationLandscapeRight;
  else if (!strcmp(to, "left") || !strcmp(to, "right")) next = round[(at + (to[0] == 'l' ? 1 : 3)) % 4];
  else return errorOf(@"rotate left|right|portrait|landscape");
  if (ApxOrientationAllowed(next)) {
    ApxScreenRotate(next);
    return ok();
  }
  apx_log("the app does not support this orientation: as on a device, it stays as it is");
  ApxDeviceHeld(next);  // which it hears of: some players then turn a view of their own
  [[NSNotificationCenter defaultCenter] postNotificationName:UIDeviceOrientationDidChangeNotification
                                                      object:[UIDevice currentDevice]];
  return ok();
}
static char *resize(NSString *spec) {
  return ApxScreenResize(spec.UTF8String) ? ok() : errorOf([NSString stringWithFormat:@"unrecognized device: %@", spec]);
}
static char *cmdAppearance(int argc, char **argv) {
  BOOL dark = ApxMainTraits().userInterfaceStyle == UIUserInterfaceStyleDark;
  if (argc < 2) return strdup(dark ? "dark" : "light");
  if (!strcmp(argv[1], "toggle")) dark = !dark;
  else if (!strcmp(argv[1], "dark")) dark = YES;
  else if (!strcmp(argv[1], "light")) dark = NO;
  else return errorOf(@"appearance [dark|light|toggle]");
  apx_set_param("appearance", dark ? "dark" : "light");
  ApxTraitsUpdate(^{});
  return ok();
}
static const char *rest(const char *raw, int words) {  // what follows the first words, spaces and all
  while (*raw == ' ') raw++;
  for (int i = 0; i < words; i++) {
    while (*raw && *raw != ' ') raw++;
    while (*raw == ' ' && i + 1 < words) raw++;
  }
  return *raw ? raw + 1 : raw;
}
static char *cmdClipboard(const char *raw, int argc, char **argv) {
  UIPasteboard *board = [UIPasteboard generalPasteboard];
  if (argc < 2) {
    NSString *s = [board.string ?: @"" stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
    return strdup([s stringByReplacingOccurrencesOfString:@"\r" withString:@" "].UTF8String);
  }
  if (strcmp(argv[1], "set")) return errorOf(@"clipboard [set TEXT]");
  board.string = [NSString stringWithUTF8String:rest(raw, 2)];
  return ok();
}
static char *setParameter(const char *key, const char *value) {
  apx_set_param(key, value);
  [[NSNotificationCenter defaultCenter] postNotificationName:@"ApxParameterDidChange"
                                                      object:[NSString stringWithUTF8String:key]];
  return ok();
}
static char *cmdNetwork(int argc, char **argv) {
  const char *off = apx_param("noNetwork"), *proxy = apx_param("proxy"), *what = argc > 1 ? argv[1] : "status";
  if (!strcmp(what, "status")) {
    if (off && *off == '1') return strdup("offline");
    return strdup([NSString stringWithFormat:proxy && *proxy ? @"online, proxy %s" : @"online", proxy].UTF8String);
  }
  if (!strcmp(what, "online")) return setParameter("noNetwork", NULL);
  if (!strcmp(what, "offline")) return setParameter("noNetwork", "1");
  if (!strcmp(what, "proxy") && argc > 2) return setParameter("proxy", strcmp(argv[2], "off") ? argv[2] : NULL);
  return errorOf(@"network [status|online|offline|proxy HOST:PORT|proxy off]");
}

char *ApxControlCommand(const char *raw, int argc, char **argv) {
  if (argc < 1) return NULL;
  const char *c = argv[0];
#define IS(name) (!strcmp(c, name))
  if (IS("will-terminate")) {
    ApxAppWillTerminate();
    return ok();
  }
  if (IS("nodes")) {
    int tree = 0, all = 0, ids = 0;
    for (int i = 1; i < argc; i++) {
      tree |= !strcmp(argv[i], "tree");
      all |= !strcmp(argv[i], "all");
      ids |= !strcmp(argv[i], "ids");
    }
    return ApxNodes(tree, all, ids);
  }
  if (IS("_silent")) return strdup(ApxSaysNothingYet() ? "yes" : "no");  // from the runner, before `nodes` and the like: words() in runtime/main.c
  if (IS("viewtree")) return cmdViewTree(argc > 1 ? rest(raw, 1) : NULL);
  if (IS("activity")) {
    UIViewController *top = apx_vc_top(ApxMainWindow());
    return strdup(top ? NSStringFromClass([top class]).UTF8String : "none");
  }
  if (IS("xcui")) return gPlaying ? errorOf(@"another gesture is running") : ApxXCUICommand(raw, argc, argv);
  BOOL gesture = IS("tap") || IS("swipe") || IS("drag") || IS("pinch") || IS("tap-text") || IS("back") || IS("touch");
  if (gesture && gPlaying) return errorOf(@"another gesture is running");
  if (IS("tap")) {
    if (!numbers(argc, argv, 1, 2)) return errorOf(@"tap X Y");
    if (!ApxWindows.count) return errorOf(@"tap failed (no window)");
    tapAt(CGPointMake(atof(argv[1]), atof(argv[2])), argc > 3 ? fmin(10, atof(argv[3]) / 1000) : 0.035);
    return ok();
  }
  if (IS("tap-text")) {
    NSString *text = [NSString stringWithUTF8String:rest(raw, 1)];
    CGPoint at;
    if (!ApxFindText(text, &at)) return strdup([@"not found: " stringByAppendingString:text].UTF8String);
    at = CGPointMake(round(at.x), round(at.y));
    tapAt(at, 0.035);
    return strdup([NSString stringWithFormat:@"tapped %d,%d", (int)at.x, (int)at.y].UTF8String);
  }
  if (IS("touch")) return cmdTouch(argc, argv);
  if (IS("swipe") || IS("drag")) {
    BOOL drag = c[0] == 'd';
    if (!numbers(argc, argv, 1, 4)) return errorOf([NSString stringWithFormat:@"%s X1 Y1 X2 Y2 [MS]", c]);
    slide(CGPointMake(atof(argv[1]), atof(argv[2])), CGPointMake(atof(argv[3]), atof(argv[4])), seconds(argc, argv, 5),
          drag ? 0.12 : 0);
    return ok();
  }
  if (IS("pinch")) {
    if (!numbers(argc, argv, 1, 4)) return errorOf(@"pinch CX CY FROM TO [MS]");
    pinch(CGPointMake(atof(argv[1]), atof(argv[2])), atof(argv[3]), atof(argv[4]), seconds(argc, argv, 5));
    return ok();
  }
  if (IS("wheel")) return cmdWheel(argc, argv);
  if (IS("type")) return type([NSString stringWithUTF8String:rest(raw, 1)] ?: @"");
  if (IS("paste")) return type([UIPasteboard generalPasteboard].string ?: @"");
  if (IS("key")) return cmdKey(argc, argv);
  if (IS("back")) return cmdBack();
  if (IS("home") || IS("lock")) {
    ApxAppBackground();
    return ok();
  }
  if (IS("resume") || IS("unlock")) {
    ApxAppForeground();
    return ok();
  }
  if (IS("appearance")) return cmdAppearance(argc, argv);
  if (IS("voiceover")) {  // apps such as Flutter's say what is on their screen only while someone listens
    if (argc < 2) return strdup(UIAccessibilityIsVoiceOverRunning() ? "on" : "off");
    if (!strcmp(argv[1], "on") || !strcmp(argv[1], "off")) {
      ApxVoiceOver(!strcmp(argv[1], "on"));
      return ok();
    }
    if ((!strcmp(argv[1], "activate") || !strcmp(argv[1], "drag")) && gPlaying) return errorOf(@"another gesture is running");
    CGPoint p = CGPointZero;
    if (!strcmp(argv[1], "drag")) {
      CGPoint to = CGPointZero;
      char *wrong = ApxVoiceOverDrag(argc > 2 ? [NSString stringWithUTF8String:rest(raw, 2)] : nil, &p, &to);
      if (wrong) return wrong;
      double k = gScale();
      lift(CGPointMake(round(p.x * k), round(p.y * k)), CGPointMake(round(to.x * k), round(to.y * k)));
      return ok();
    }
    char *answer = ApxVoiceOverCommand(argc, argv, argc > 2 ? [NSString stringWithUTF8String:rest(raw, 2)] : nil, &p);
    if (answer) return answer;
    tapAt(CGPointMake(round(p.x * gScale()), round(p.y * gScale())), 0.035);
    return ok();
  }
  if (IS("screenshot")) return ApxScreenshotCommand(argc > 1 ? [NSString stringWithUTF8String:rest(raw, 1)] : nil);
  if (IS("fontscale"))
    return numbers(argc, argv, 1, 1) && ApxSetFontScale(atof(argv[1])) ? ok() : errorOf(@"fontscale POSITIVE_NUMBER");
  if (IS("text-size"))
    return argc < 2 ? strdup(ApxTextSizeName())
           : ApxSetTextSize(argv[1]) ? ok()
                                     : errorOf(@"text-size [extra-small|...|large|...|accessibility-extra-extra-extra-large]");
  if (IS("rotate")) return cmdRotate(argc > 1 ? argv[1] : "");
  if (IS("device"))
    return argc > 1 ? resize([NSString stringWithUTF8String:rest(raw, 1)]) : strdup(ApxScreenDeviceName());
  if (IS("size")) {
    double w, h, k = gScale();
    if (argc < 2 || sscanf(argv[1], "%lfx%lf", &w, &h) != 2) return errorOf(@"size WxH");
    return resize([NSString stringWithFormat:@"%gx%g@%g", w * k, h * k, k]);
  }
  if (IS("open")) {
    NSURL *url = argc > 1 ? [NSURL URLWithString:[NSString stringWithUTF8String:rest(raw, 1)]] : nil;
    if (!url) return errorOf(@"open URL");
    if (!ApxAppOpenURL(url, NO)) apx_log("open: the app has no handler for this URL");
    return ok();
  }
  if (IS("clipboard")) return cmdClipboard(raw, argc, argv);
  if (IS("animscale")) {
    if (!numbers(argc, argv, 1, 1) || atof(argv[1]) < 0) return errorOf(@"animscale N");
    ApxAnimScale = atof(argv[1]);
    return ok();
  }
  if (IS("locale")) {
    if (argc < 2) return errorOf(@"locale LOCALE");
    ApxTraitsUpdate(^{ apx_set_param("locale", argv[1]); });
    [[NSNotificationCenter defaultCenter] postNotificationName:NSCurrentLocaleDidChangeNotification object:nil];
    return ok();
  }
  if (IS("timezone")) {
    if (argc < 2) return strdup([NSTimeZone localTimeZone].name.UTF8String);
    if (![NSTimeZone timeZoneWithName:[NSString stringWithUTF8String:argv[1]]]) return errorOf(@"unknown time zone");
    apx_set_param("timezone", argv[1]);
    [NSTimeZone resetSystemTimeZone];
    [[NSNotificationCenter defaultCenter] postNotificationName:NSSystemTimeZoneDidChangeNotification object:nil];
    APXTimeZoneChanged();
    return ok();
  }
  // Read by the frameworks that need them.
  if (IS("location")) return argc > 1 ? setParameter("location", rest(raw, 1)) : errorOf(@"location LAT LNG|none");
  if (IS("map")) return ApxMapCommand(rest(raw, 1));
  if (IS("motion")) return ApxMotionCommand(rest(raw, 1));
  if (IS("spotlight")) return ApxSpotlightCommand(rest(raw, 1));
  if (IS("media")) return ApxMediaCommand(argc, argv);
  if (IS("audio")) return ApxAudioCommand(argc, argv);
  if (IS("health")) {
    char *(*command)(const char *) = apx_kit_part_symbol("HealthKit", "_ApxHealthCommand", true);
    return command ? command(rest(raw, 1)) : errorOf(@"this runner has no HealthKit");
  }
  if (IS("permission")) {
    if (argc < 2) return errorOf(@"permission allow|deny");
    // Each command adds to those before it, and --permissions to what was saved, also if nobody has asked yet.
    ApxPermissionApply();
    // --health may grant or deny as well, and came first. An app without HealthKit has nothing to ask about.
    void (*begin)(void) = apx_kit_part_symbol("HealthKit", "_ApxHealthBegin", apx_param("health") != NULL);
    if (begin) begin();
    char *reply = setParameter("permissions", rest(raw, 1));
    ApxPermissionApply();
    return reply;
  }
  if (IS("biometrics")) {
    if (argc < 2) return errorOf(@"biometrics match");
    ApxBiometricsEnrolled();  // --biometrics comes first, also if nobody has asked yet
    return setParameter("biometrics", rest(raw, 1));
  }
  if (IS("pencil")) return ApxPencilCommand(argc, argv);
  if (IS("hinge")) return ApxHingeCommand(argc, argv);
  if (IS("dictate")) return ApxDictateCommand(rest(raw, 1));
  if (IS("suggest")) return ApxSuggestCommand(argc, argv, rest(raw, 2));
  if (IS("band")) return ApxBandCommand(argc, argv);
  if (IS("network")) return cmdNetwork(argc, argv);
  if (IS("nfc")) {
    char *(*command)(int, char **, const char *) = apx_kit_part_symbol("CoreNFC", "_ApxNFCCommand", true);
    return command ? command(argc, argv, argc > 2 ? rest(raw, 2) : "") : errorOf(@"this runner has no CoreNFC");
  }
  if (IS("gamepad")) {
    char *(*command)(int, char **, const char *) = apx_kit_part_symbol("GameController", "_ApxGamepadCommand", true);
    return command ? command(argc, argv, argc > 2 ? rest(raw, 2) : "") : errorOf(@"this runner has no GameController");
  }
  if (IS("gamecenter")) {
    char *(*command)(int, char **, const char *) = apx_kit_part_symbol("GameKit", "_ApxGameCenterCommand", true);
    return command ? command(argc, argv, argc > 2 ? rest(raw, 2) : "") : errorOf(@"this runner has no GameKit");
  }
  if (IS("bluetooth") || IS("ble")) {
    char *(*command)(int, char **, const char *) = apx_kit_part_symbol("CoreBluetooth", "_ApxBluetoothCommand", true);
    return command ? command(argc, argv, argc > 2 ? rest(raw, 2) : "") : errorOf(@"this runner has no CoreBluetooth");
  }
  if (IS("watch")) return ApxWatchCommand(argc, argv, argc > 2 ? rest(raw, 2) : "");
  if (IS("call")) return ApxCallCommand(argc, argv);
  if (IS("wallet")) return ApxWalletCommand(argc, argv);
  if (IS("push"))
    return argc >= 2 && !strcasecmp(argv[1], "voip") ? ApxVoIPPush(rest(raw, 2)) : errorOf(@"push voip JSON");
  if (IS("intent") || IS("control")) {  // in overlays/AppIntents and overlays/WidgetKit, which only apps that use them load
    char *(*run)(const char *) = (char *(*)(const char *))dlsym(RTLD_DEFAULT, IS("intent") ? "apx_command_intent" : "apx_command_control");
    return run ? run(rest(raw, 1)) : errorOf(IS("intent") ? @"the app has no App Intents" : @"the app has no WidgetKit");
  }
  if (IS("background")) {
    char *answer = ApxBackgroundCommand(argc, argv);
    if (answer) return answer;
    char *(*run)(const char *) = (char *(*)(const char *))dlsym(RTLD_DEFAULT, "apx_command_background");
    return run ? run(rest(raw, 1)) : errorOf(@"the app has no SwiftUI");
  }
  if (IS("window") || IS("vsync")) return ok();  // there is no window and no display to keep pace with
#undef IS
  return NULL;
}

// ---- The host's calls ----
static char *command(const char *raw, int argc, char **argv) {
  @autoreleasepool {
    return ApxControlCommand(raw, argc, argv);
  }
}
static void render(uint8_t *pixels, int width, int height, int stride) {
  @autoreleasepool {
    int w, h;
    double scale;
    ApxScreenSize(&w, &h, &scale);
    ApxCACommit();
    cairo_surface_t *s = cairo_image_surface_create_for_data(pixels, CAIRO_FORMAT_ARGB32, width, height, stride);
    cairo_t *cr = cairo_create(s);
    cairo_set_operator(cr, CAIRO_OPERATOR_SOURCE);
    cairo_set_source_rgba(cr, 0, 0, 0, 1);
    cairo_paint(cr);
    cairo_set_operator(cr, CAIRO_OPERATOR_OVER);
    ApxCARenderRoots(cr, scale);
    cairo_destroy(cr);
    cairo_surface_finish(s);
    cairo_surface_destroy(s);
    ApxCADidRender();
  }
}
static void commit(void) { @autoreleasepool { ApxCACommit(); } }
static int busy(void) { return ApxCABusy() || gPlaying || (!ApxTouchesDown() && ApxGesturesPending()); }
void ApxUIRegister(void) {
  static const ApxUI ui = {command, render, ApxCANeedsRenderFlag, busy, ApxScreenSize, commit, ApxCADidRender, ApxCALate};
  apx_ui_register(&ui);
}
