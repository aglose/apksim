// The system shell (`apksim os A.apk B.apk ...`, docs/multi-app.md phase 2): one window that shows several apps, each
// running in an apksim instance of its own (a JVM, as an Android app has a process of its own), with a home screen,
// an all-apps drawer, recents and gesture navigation drawn here, as Android's launcher and SystemUI draw them.
//
// With --shared-jvm one trusted desktop is one ShellApp. Its plugin owns the activity windows,
// including keyboard focus. Only that desktop has a process, display feed, Home icon and Recents card.
//
// Each app runs headless (`apksim --headless --control auto APK`); its screen reaches this process as shared
// IOSurfaces (`surfacewatch`, native/surfaceclient.m, docs/shared-surfaces.md) shown as a plain CALayer's contents, so
// compositing costs no copy and no GPU work of its own. Input goes to the front app as `touch` control commands. A
// backgrounded app gets `home` (onPause, onStop, onTrimMemory(UI_HIDDEN)) and stays alive with its state; switching back
// resumes its task. A process started for background IPC has no layer or feed until its first activity. Apps start
// from the folder's standby pool (APKSIM_STANDBYS) unless APKSIM_STANDBY=0.
//
// Nothing here is Google's: the look follows a Pixel's launcher and system UI (the date line and the weather, a
// four-column grid whose icons move, an unlabelled dock above a search pill, the swipe-up drawer, Android's status
// icons, the gesture handle or three buttons, the predictive back preview, recents cards with their icon above and
// actions below, the notification shade with quick settings, heads-up notifications, surfaces tinted from the
// wallpaper), drawn with the apps' own icons, Roboto from the runtime's fonts, shapes drawn here and a wallpaper drawn
// here (or the user's own). docs/multi-app.md says what each does.
//
//   apksim-shell --root APKSIM_FOLDER --cache DIR [--control PORT] [--size WxH] [--theme light|dark]
//                [--window front|background] [--wallpaper IMAGE] [--nav gestures|buttons] [--weather off|LAT,LON]
//                (APK... | --shared-jvm TRUSTED_DIR)
//
// --control PORT answers one-line commands (scripts/multiapp-check.sh): state, open NAME|N, home, recents, drawer,
// back, close NAME, tap X Y, swipe X1 Y1 X2 Y2 [MS] [HOLD_MS], drag X1 Y1 X2 Y2 [PRESS_MS] [MS], wheel X Y DELTA,
// type TEXT, key NAME, nav gestures|buttons, shade [open|close|toggle], qs [TILE on|off|toggle], notes, slots,
// tasks, recents-cards, open-task TASK_ID, close-task TASK_ID, weather [set CELSIUS SYMBOL], fps NAME, shown NAME,
// presentation NAME|N, snapshot NAME|N, shot FILE.png, film DIR MS, quit.
// Coordinates are the device's pixels, as an instance's own commands take them.
#import <Accelerate/Accelerate.h>
#import <Cocoa/Cocoa.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include "surfaceclient.h"
#include <arpa/inet.h>
#include <dlfcn.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <os/lock.h>
#include <signal.h>
#include <spawn.h>
#include <stdatomic.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

static NSString *root, *cacheDir, *logDir, *wallpaperPath;
static NSString *weatherOption;  // --weather: nil (the time zone's city), "off", or "LAT,LON"
static int devW = 822, devH = 1782;  // device pixels; the window shows them at half size (density 2's points)
static const CGFloat barPt = 24;     // the status bar, as an instance's (SystemBars: 24 dp)
// The navigation bar: 24 dp with gesture navigation, 48 dp with three buttons (--nav buttons), as SystemBars has them.
static BOOL navButtonsMode;
static BOOL backgroundWindow, artEngine;
static NSArray<NSString *> *sharedPeers;
static NSString *sharedDesktop;  // explicit local workspace directory, never inferred from ordinary APKs
static CGFloat navPt = 24;

static int64_t nowMs(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

// A control connection to an instance, its answers waited for at most timeoutMs each; -1 when it cannot connect.
static int ctlOpen(int port, int timeoutMs) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return -1;
  struct timeval tv = {timeoutMs / 1000, (timeoutMs % 1000) * 1000};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
  int one = 1;
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(port)};
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (connect(fd, (struct sockaddr *)&a, sizeof a) != 0) {
    close(fd);
    return -1;
  }
  return fd;
}

// One command on an open control connection: its one-line answer, or nil.
static NSString *ctlLine(int fd, NSString *cmd) {
  if (fd < 0 || dprintf(fd, "%s\n", cmd.UTF8String) < 0) return nil;
  NSMutableData *line = [NSMutableData data];
  char c;
  ssize_t n;
  while ((n = read(fd, &c, 1)) == 1 && c != '\n') [line appendBytes:&c length:1];
  if (n != 1) return nil;
  return [[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding];
}

// One control command on a connection of its own; returns the one-line answer, or nil.
static NSString *ctl(int port, NSString *cmd, int timeoutMs) {
  int fd = ctlOpen(port, timeoutMs);
  if (fd < 0) return nil;
  NSString *r = ctlLine(fd, cmd);
  close(fd);
  return r;
}

// posix_spawn with only the descriptors the file actions name: without it each app's launcher inherited the shell's
// control socket, the other apps' control connections and their log pipes, so a shell that died left its port held.
// Every signal is back at its default in the child: the shell ignores SIGTERM, SIGINT and SIGHUP for its dispatch
// sources, an ignored signal stays ignored across exec, and the SIGTERM that ends an app's client did nothing then.
static int spawnClean(pid_t *pid, const char **argv, posix_spawn_file_actions_t *fa) {
  posix_spawn_file_actions_t none;
  if (!fa) {
    posix_spawn_file_actions_init(&none);
    posix_spawn_file_actions_addopen(&none, 0, "/dev/null", O_RDONLY, 0);
    posix_spawn_file_actions_addinherit_np(&none, 1);
    posix_spawn_file_actions_addinherit_np(&none, 2);
    fa = &none;
  }
  posix_spawnattr_t at;
  posix_spawnattr_init(&at);
  sigset_t all;
  sigfillset(&all);
  posix_spawnattr_setsigdefault(&at, &all);
  posix_spawnattr_setflags(&at, POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF);
  int err = posix_spawn(pid, argv[0], fa, &at, (char *const *)argv, environ);
  posix_spawnattr_destroy(&at);
  if (fa == &none) posix_spawn_file_actions_destroy(&none);
  return err;
}

#pragma mark - An app

typedef NS_ENUM(int, AppState) { AppStopped, AppStarting, AppRunning };

// The Recents card is already smaller than the screen. Keep its pixels ready to show, and only
// expand the original on a Screenshot tap. Both are private to this shell and never written to a cache.
@interface CardSnapshot : NSObject
@property IOSurfaceRef preview;
@property(strong) NSData *original;
@property size_t width, height, row;
@end

@implementation CardSnapshot
- (void)dealloc {
  if (_preview) CFRelease(_preview);
}

+ (instancetype)fromSurface:(IOSurfaceRef)source scale:(double)scale {
  size_t w = IOSurfaceGetWidth(source), h = IOSurfaceGetHeight(source), row = IOSurfaceGetBytesPerRow(source);
  size_t pw = MAX(1, lround(w * scale)), ph = MAX(1, lround(h * scale));
  CardSnapshot *card = [CardSnapshot new];
  card.width = w;
  card.height = h;
  card.row = row;
  if (IOSurfaceLock(source, kIOSurfaceLockReadOnly, NULL) != kIOReturnSuccess) return nil;
  @try {
    void *pixels = IOSurfaceGetBaseAddress(source);
    NSData *raw = [NSData dataWithBytesNoCopy:pixels length:row * h freeWhenDone:NO];
    NSData *packed = [raw compressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZ4 error:nil];
    // A busy photo may compress poorly. Require at least 15% savings, including row and page rounding.
    size_t budget = IOSurfaceGetAllocSize(source) * 85 / 100;
    if (!packed || packed.length + pw * ph * 4 > budget) return nil;
    NSDictionary *props = @{(id)kIOSurfaceWidth:@(pw), (id)kIOSurfaceHeight:@(ph),
                             (id)kIOSurfaceBytesPerElement:@4, (id)kIOSurfacePixelFormat:@((uint32_t)'BGRA')};
    IOSurfaceRef small = IOSurfaceCreate((__bridge CFDictionaryRef)props);
    if (!small) return nil;
    card.preview = small;
    if (packed.length + IOSurfaceGetAllocSize(small) > budget || IOSurfaceLock(small, 0, NULL) != kIOReturnSuccess)
      return nil;
    vImage_Buffer src = {pixels, h, w, row};
    vImage_Buffer dst = {IOSurfaceGetBaseAddress(small), ph, pw, IOSurfaceGetBytesPerRow(small)};
    vImage_Error err = vImageScale_ARGB8888(&src, &dst, NULL, kvImageDoNotTile);
    IOSurfaceUnlock(small, 0, NULL);
    if (err) return nil;
    card.original = packed;
    return card;
  } @finally {
    IOSurfaceUnlock(source, kIOSurfaceLockReadOnly, NULL);
  }
}
@end

@interface ShellApp : NSObject
@property(copy) NSString *apk, *name, *label, *key;
@property(copy) NSString *cacheKey;  // the icon cache's file name: the APK's name and a hash of its path
@property(strong) NSImage *icon;
@property AppState state;
@property int port;
@property pid_t clientPid;
@property(strong) CALayer *layer;      // the app's screen, in the window
@property(strong) CALayer *splash;     // the icon on a plain screen until the first frame
@property BOOL deferred;                // started with --no-activity: an icon tap can start its launcher in place
@property BOOL background;             // sent `home`: frames are not shown, the last one stays for recents
@property BOOL darkStatus, darkNav;
// What the app's last frame shows under each bar (bandLuma): YES when it is light, so the bar's icons must be dark.
// sampled says whether any of its frames was read yet (until then its bars follow what it asks for).
@property BOOL lightUnderStatus, lightUnderNav, sampled;
@property double sampledAt;
@property int64_t lastUsed;
@property int ctlFd;                   // a control connection kept open for input
@property IOSurfaceRef last;           // the surface on screen (retained), also the recents card's
@property(strong) CardSnapshot *snapshot;  // only while last holds the reduced frame
@property(strong) NSThread *feed;
@property int fps;                     // frames received in the last whole second
@property int64_t shown;               // frames of this instance put in the window (`shown NAME`)
// Across apps (docs/multi-app.md phase 3): the app whose intent opened this one, which Back and a result return to;
// and intents for this app waiting for its instance to be up.
@property(weak) ShellApp *caller;
@property(strong) NSMutableArray<NSString *> *waiting;
// Its notifications, as the instance describes them (`notifications shell`): dictionaries, newest first, with "image"
// added (the small icon, an NSImage).
@property(strong) NSArray<NSDictionary *> *notes;
// Where it sits on home: "dock:I" (0-3), "grid:C,R" (column 0-3, row 1-4 counted up from the dock), or "" (only in the
// drawer). Kept in STATE/cache/shell/home.plist under homeId (its icon cache key, and which copy of that APK it is).
@property(copy) NSString *slot, *homeId;
// When `resume` was last sent (CACurrentMediaTime): a bars poll on a connection of its own can be answered before the
// instance has run it, and its "hidden=home" then means the app is still coming back, not that it left.
@property double resumedAt;
// Changes when an instance starts or its task comes forward. Stopping a hidden task's feed must
// invalidate frames, but not an in-flight check for the last activity finishing in that same task.
@property NSUInteger activation;
@end

@interface ShellApp () {
 @public
  atomic_int frames;     // frames received in the current second (the feed's thread counts, the main thread reads)
  // The frame `last` holds (its seq), which the feed must not give back to the instance: a surface given back is drawn
  // into again, and a backgrounded app's recents card showed whatever the instance drew next (an empty screen).
  // Both under pinLock: the feed decides what to give back and the main thread what to pin as one step each, or a
  // frame pinned just after the feed read the old pin would be given back anyway.
  os_unfair_lock pinLock;
  ApksimSurfaceClient *watch;  // under pinLock so the main thread can interrupt a read without racing close
  int64_t pinned;
  int64_t released;  // the newest frame the feed gave back: one shown after it may already be drawn over
  // A new watch starts counting at 1 even in the same process. Drop frames still on their way to the
  // main thread from an earlier watch and reset its pin counters together with this generation.
  atomic_int gen;
  int noteFetches;  // `notifications shell` fetches started (fetchNotes): only the newest is applied
}
@end

@implementation ShellApp
- (void)dealloc {
  if (_last) CFRelease(_last);
}
@end

// One Android task inside the single --shared-jvm Workspace, synced from `[apksim] system: tasks ...`.
@interface SharedTask : NSObject
@property int taskId;
@property(copy) NSString *pkg, *label;
@property BOOL dynamic, excluded;
@property CGRect bounds;  // device pixels (top-down)
@end

@implementation SharedTask
@end

static NSString *decodeTaskLabel(NSString *b64, NSString *fallback) {
  if (!b64.length || [b64 isEqualToString:@"-"]) return fallback ?: @"";
  NSData *data = [[NSData alloc] initWithBase64EncodedString:b64 options:NSDataBase64DecodingIgnoreUnknownCharacters];
  if (!data) {
    NSMutableString *norm = [[b64 stringByReplacingOccurrencesOfString:@"-" withString:@"+"] mutableCopy];
    [norm replaceOccurrencesOfString:@"_" withString:@"/" options:0 range:NSMakeRange(0, norm.length)];
    while (norm.length % 4) [norm appendString:@"="];
    data = [[NSData alloc] initWithBase64EncodedString:norm options:NSDataBase64DecodingIgnoreUnknownCharacters];
  }
  NSString *decoded = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
  return decoded.length ? decoded : (fallback ?: @"");
}

static int taskIdFromCardName(NSString *name) {
  if (![name hasPrefix:@"task:"]) return 0;
  NSString *rest = [name substringFromIndex:5];
  if (!rest.length || [rest rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound)
    return 0;
  return rest.intValue;
}

static NSString *oneLine(NSString *s) {
  if (!s.length) return @"";
  return [[s stringByReplacingOccurrencesOfString:@"\r" withString:@" "] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
}

#pragma mark - The shell

typedef NS_ENUM(int, Mode) { ModeHome, ModeApp, ModeRecents, ModeDrawer };

@interface ShellView : NSView
@end

@interface Shell : NSObject <NSApplicationDelegate, NSWindowDelegate>
@property(strong) NSWindow *window;
@property(strong) ShellView *view;
@property(strong) NSMutableArray<ShellApp *> *apps;
@property(strong) ShellApp *front;
@property Mode mode;
@property(strong) CALayer *rootLayer, *homeLayer, *wallLayer, *homeItems, *drawerLayer, *recentsLayer, *statusLayer, *navLayer;
@property(strong) CALayer *dimLayer, *scrimLayer, *handleLayer, *backLayer, *toastLayer;
@property(strong) CATextLayer *clockLayer, *searchText, *drawerSearchText;
@property(strong) CAShapeLayer *wifiLayer, *signalLayer, *batteryLayer, *backArrow;
@property(strong) NSArray<CAShapeLayer *> *navButtons;  // Back, Home, Recents (three-button navigation)
@property int64_t lastRecentsTap;                        // for a double tap on Recents: the previous app
// The wallpaper (a CGImage), a blurred copy for behind recents, and whether it is light under each bar.
@property(strong) id wallpaper, wallpaperBlurred;
@property BOOL wallLightTop, wallLightBottom;
// The drawer: how far its grid is scrolled and may scroll, and how far the sheet is pulled down by a finger.
@property CGFloat drawerScroll, drawerMax, sheetPull;
// Recents: the card a finger is lifting (its app's key) and how far, and the timer that settles the row on a card.
@property(copy) NSString *cardDragKey;
@property CGFloat cardDragDy;
@property(strong) NSTimer *recentsSettle, *holdTimer;
@property BOOL barsOverDim;   // a dragged window has left the bars over recents' backdrop
@property BOOL barsOverHome;  // a back-to-home preview shows the wallpaper around the shrunk window
// The notification shade: whether it is open (or being pulled), how far (0 to 1), its layers, and what is where on it.
@property BOOL shadeShown;
@property CGFloat shadeAmount;
@property(strong) CALayer *shadeLayer, *shadeScrim, *shadePanel, *statusNotes, *headsUpLayer, *statusExtras;
@property(strong) NSMutableArray<NSDictionary *> *shadeHits;
@property(strong) NSDictionary *headsUpNote;
@property(weak) ShellApp *headsUpApp;
@property int headsUpGen;
// Moving an icon on home: the app, its lifted icon, where it came from, the popup a long press shows, the "Remove"
// target shown while it moves, and the timer that picks an icon up when a finger rests on it.
@property(weak) ShellApp *dragApp;
@property(strong) CALayer *dragIcon, *popupLayer, *removeTarget;
@property(strong) NSTimer *pressTimer;
@property BOOL dragFromDrawer;
@property(strong) NSDictionary *weather;  // the weather line's: temp (Celsius), symbol (MET Norway's), lat, lon, fetched
// Quick settings, as the shell keeps them for every app: Wi-Fi, mobile data, Bluetooth, airplane mode, dark theme,
// Do Not Disturb (and the radios as they were before airplane mode).
@property BOOL qsWifi, qsData, qsBluetooth, qsAirplane, qsDnd, qsWasWifi, qsWasData, qsWasBluetooth;
@property int dimGen;  // counts each showing and hiding of recents' backdrop, so a finished fade hides only its own
@property(strong) NSMutableDictionary<NSString *, NSValue *> *iconFrames;  // where each app's icon is, home or drawer
@property(copy) NSString *query;
@property CGFloat recentsOffset;
// Where the gesture's card was when the finger left it (in the window), for home or recents to go on from there.
@property BOOL released;
@property CGRect releasedFrame;
@property CGFloat releasedRadius;
@property int controlPort;
@property BOOL manageStandbys;
@property NSUInteger standbyGeneration;
// Requests for a result handed to another app: token -> {requester, its request id}.
@property(strong) NSMutableDictionary<NSNumber *, NSArray *> *requests;
// Bindings to another app's service: token -> {client, its binding id, the service's app}.
@property(strong) NSMutableDictionary<NSNumber *, NSArray *> *binds;
@property int lastToken;
// Live Android tasks reported by the --shared-jvm Workspace, in bottom-to-top z-order (focused task last).
@property(strong) NSMutableArray<SharedTask *> *sharedTasks;
@property int openingTaskId;  // set briefly while openSharedTask: morphs from a specific Recents task card
@end

static Shell *shell;

static NSColor *colorFor(NSString *s) {
  // A stable color per app for an icon that has not been read yet: its first letter on a circle of this color.
  NSUInteger h = s.hash;
  return [NSColor colorWithCalibratedHue:(h % 360) / 360.0 saturation:0.45 brightness:0.75 alpha:1];
}

// The mean luma (0 dark, 1 light) of a band of a frame, from a sparse grid of its pixels, or -1 when it cannot be read.
// The band is in fractions of the frame: x0 to x1 across, y0 to y1 down (an instance's surfaces are BGRA, row 0 at the
// top). 128 pixels: a few microseconds, read only from a frame the shell holds (`last`), which the instance is not
// drawing into.
static double bandLuma(IOSurfaceRef s, double x0, double x1, double y0, double y1) {
  if (!s || IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL) != kIOReturnSuccess) return -1;
  size_t w = IOSurfaceGetWidth(s), h = IOSurfaceGetHeight(s), row = IOSurfaceGetBytesPerRow(s);
  const uint8_t *p = IOSurfaceGetBaseAddress(s);
  double sum = 0;
  int n = 0;
  for (int j = 0; j < 4; j++) {
    size_t y = (size_t)((y0 + (y1 - y0) * (j + 0.5) / 4) * h);
    for (int i = 0; i < 32; i++) {
      size_t x = (size_t)((x0 + (x1 - x0) * (i + 0.5) / 32) * w);
      if (x >= w || y >= h) continue;
      const uint8_t *px = p + y * row + x * 4;
      sum += 0.0722 * px[0] + 0.7152 * px[1] + 0.2126 * px[2];
      n++;
    }
  }
  IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
  return n ? sum / n / 255 : -1;
}

#pragma mark - Look: fonts, colors, shapes, the wallpaper

// Roboto, Android's own typeface, from the runtime's fonts (beside this executable); the Mac's font where it is missing.
static NSFont *uiFont(CGFloat size, BOOL medium) {
  static BOOL registered;
  if (!registered) {
    registered = YES;
    NSString *dir = [NSBundle.mainBundle.executablePath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"fonts"];
    for (NSString *f in @[ @"Roboto-Regular.ttf", @"Roboto-Medium.ttf" ])
      CTFontManagerRegisterFontsForURL((__bridge CFURLRef)[NSURL fileURLWithPath:[dir stringByAppendingPathComponent:f]],
                                       kCTFontManagerScopeProcess, NULL);
  }
  NSFont *f = [NSFont fontWithName:medium ? @"Roboto-Medium" : @"Roboto-Regular" size:size];
  return f ?: [NSFont systemFontOfSize:size weight:medium ? NSFontWeightMedium : NSFontWeightRegular];
}

static CATextLayer *textLayer(NSString *s, CGFloat size, NSColor *color, BOOL medium) {
  CATextLayer *t = [CATextLayer layer];
  t.string = s ?: @"";
  t.font = (__bridge CFTypeRef)uiFont(size, medium);
  t.fontSize = size;
  t.foregroundColor = color.CGColor;
  t.contentsScale = 2;
  t.alignmentMode = kCAAlignmentCenter;
  t.truncationMode = kCATruncationEnd;
  return t;
}

static CGFloat textWidth(NSString *s, CGFloat size, BOOL medium) {
  return ceil([s sizeWithAttributes:@{NSFontAttributeName : uiFont(size, medium)}].width);
}

// A color from hue (degrees), saturation and lightness, in sRGB.
static NSColor *hsl(double h, double s, double l, double alpha) {
  double c = (1 - fabs(2 * l - 1)) * s, hp = fmod(fmod(h, 360) + 360, 360) / 60, x = c * (1 - fabs(fmod(hp, 2) - 1));
  double r = 0, g = 0, b = 0;
  switch ((int)hp) {
    case 0: r = c, g = x; break;
    case 1: r = x, g = c; break;
    case 2: g = c, b = x; break;
    case 3: g = x, b = c; break;
    case 4: r = x, b = c; break;
    default: r = c, b = x; break;
  }
  double m = l - c / 2;
  return [NSColor colorWithSRGBRed:r + m green:g + m blue:b + m alpha:alpha];
}

// The shell's own surfaces and text, tinted from the wallpaper's hue as Material You tints a Pixel's launcher: low
// chroma surfaces (the drawer, the search pill, recents' buttons), stronger for the one accent.
typedef struct {
  BOOL dark;
  double hue;
} ThemeSpec;
static ThemeSpec themeSpec = {YES, 265};
static int themeChoice;  // 0: as the Mac (light or dark), 1: light, 2: dark

static NSColor *tSurface(void) { return themeSpec.dark ? hsl(themeSpec.hue, 0.16, 0.085, 1) : hsl(themeSpec.hue, 0.55, 0.975, 1); }
static NSColor *tContainer(void) { return themeSpec.dark ? hsl(themeSpec.hue, 0.14, 0.15, 1) : hsl(themeSpec.hue, 0.42, 0.935, 1); }
static NSColor *tContainerHigh(void) { return themeSpec.dark ? hsl(themeSpec.hue, 0.13, 0.20, 1) : hsl(themeSpec.hue, 0.36, 0.90, 1); }
static NSColor *tOnSurface(void) { return themeSpec.dark ? hsl(themeSpec.hue, 0.18, 0.91, 1) : hsl(themeSpec.hue, 0.20, 0.12, 1); }
static NSColor *tOnVariant(void) { return themeSpec.dark ? hsl(themeSpec.hue, 0.12, 0.76, 1) : hsl(themeSpec.hue, 0.10, 0.31, 1); }
static NSColor *tPrimary(void) { return themeSpec.dark ? hsl(themeSpec.hue, 0.80, 0.82, 1) : hsl(themeSpec.hue, 0.42, 0.42, 1); }
static NSColor *tOnPrimary(void) { return themeSpec.dark ? hsl(themeSpec.hue, 0.45, 0.20, 1) : NSColor.whiteColor; }

// The wallpaper when the user gave none: large overlapping discs, each with a gradient of its own and a soft shadow
// on what it covers, over a dusk gradient. W x H pixels, y up.
static void disc(CGContextRef c, CGColorSpaceRef rgb, CGFloat cx, CGFloat cy, CGFloat r, uint32_t from, uint32_t to, CGFloat angle) {
  CGFloat comps[8] = {((from >> 16) & 255) / 255.0, ((from >> 8) & 255) / 255.0, (from & 255) / 255.0, 1,
                      ((to >> 16) & 255) / 255.0,   ((to >> 8) & 255) / 255.0,   (to & 255) / 255.0,   1};
  CGGradientRef g = CGGradientCreateWithColorComponents(rgb, comps, NULL, 2);
  CGContextSaveGState(c);
  CGContextSetShadowWithColor(c, CGSizeMake(0, -r * 0.03), r * 0.16, [NSColor colorWithWhite:0 alpha:0.38].CGColor);
  CGContextBeginTransparencyLayer(c, NULL);
  CGContextAddEllipseInRect(c, CGRectMake(cx - r, cy - r, 2 * r, 2 * r));
  CGContextClip(c);
  CGFloat dx = cos(angle) * r, dy = sin(angle) * r;
  CGContextDrawLinearGradient(c, g, CGPointMake(cx - dx, cy - dy), CGPointMake(cx + dx, cy + dy),
                              kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
  CGContextEndTransparencyLayer(c);
  CGContextRestoreGState(c);
  CGGradientRelease(g);
}

static CGImageRef drawnWallpaper(int w, int h) {
  CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef c = CGBitmapContextCreate(NULL, w, h, 8, 0, rgb, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGFloat base[12] = {0.13, 0.11, 0.33, 1, 0.20, 0.15, 0.42, 1, 0.09, 0.08, 0.22, 1};
  CGGradientRef g = CGGradientCreateWithColorComponents(rgb, base, NULL, 3);
  CGContextDrawLinearGradient(c, g, CGPointMake(0, h), CGPointMake(w * 0.3, 0), 0);
  CGGradientRelease(g);
  CGFloat u = w;
  disc(c, rgb, u * 1.02, h * 0.80, u * 0.62, 0x4F5BD5, 0x2B2A7C, -M_PI * 0.30);
  disc(c, rgb, u * -0.08, h * 0.56, u * 0.66, 0x9A6BE0, 0x56308F, -M_PI * 0.42);
  disc(c, rgb, u * 0.92, h * 0.30, u * 0.58, 0xE07AAE, 0x8F3F8C, -M_PI * 0.55);
  disc(c, rgb, u * 0.30, h * -0.02, u * 0.74, 0xFFB38A, 0xE8667A, M_PI * 0.62);
  CGImageRef img = CGBitmapContextCreateImage(c);
  CGContextRelease(c);
  CGColorSpaceRelease(rgb);
  return img;
}

// What a wallpaper's colors say: its hue (the mean of its pixels' hues, each weighed by how colorful it is), and how
// light it is under the status bar and under the gesture handle (for dark or light icons over it).
static float wallLuma[32][32];  // the wallpaper's lightness, 32 x 32 cells, row 0 at its top

static void readWallpaper(CGImageRef img, double *hue, double *topLuma, double *bottomLuma) {
  enum { N = 32 };
  uint8_t px[N * N * 4];
  CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef c = CGBitmapContextCreate(px, N, N, 8, N * 4, rgb, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
  CGContextDrawImage(c, CGRectMake(0, 0, N, N), img);
  CGContextRelease(c);
  CGColorSpaceRelease(rgb);
  double x = 0, y = 0, top = 0, bottom = 0;
  for (int j = 0; j < N; j++) {
    for (int i = 0; i < N; i++) {
      const uint8_t *p = px + (j * N + i) * 4;
      double r = p[0] / 255.0, g = p[1] / 255.0, b = p[2] / 255.0;
      double mx = MAX(r, MAX(g, b)), mn = MIN(r, MIN(g, b)), d = mx - mn;
      if (d > 0.02) {
        double hh = mx == r ? fmod((g - b) / d, 6) : mx == g ? (b - r) / d + 2 : (r - g) / d + 4;
        x += cos(hh * M_PI / 3) * d;
        y += sin(hh * M_PI / 3) * d;
      }
      double luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
      wallLuma[j][i] = (float)luma;
      if (j == 0) top += luma / N;  // the bitmap's first row is the picture's top
      if (j == N - 1) bottom += luma / N;
    }
  }
  if (hypot(x, y) > 1) *hue = fmod(atan2(y, x) * 180 / M_PI + 360, 360);
  *topLuma = top;
  *bottomLuma = bottom;
}

// Android's status icons and the shell's other glyphs, as paths in a box of the given size (y up).
static CGPathRef wifiPath(CGFloat w, CGFloat h) {
  // A fan: its point at the bottom, an arc across the top.
  CGMutablePathRef p = CGPathCreateMutable();
  CGFloat r = h * 1.08, cx = w / 2, half = asin(MIN(1, (w / 2) / r));
  CGPathMoveToPoint(p, NULL, cx, 0);
  CGPathAddArc(p, NULL, cx, 0, r, M_PI / 2 + half, M_PI / 2 - half, true);
  CGPathCloseSubpath(p);
  return p;
}

static CGPathRef signalPath(CGFloat w, CGFloat h) {
  // A right triangle, its right angle at the bottom right.
  CGMutablePathRef p = CGPathCreateMutable();
  CGPathMoveToPoint(p, NULL, 0.6, 0);
  CGPathAddLineToPoint(p, NULL, w, 0);
  CGPathAddLineToPoint(p, NULL, w, h - 0.6);
  CGPathCloseSubpath(p);
  return p;
}

static CGPathRef batteryPath(CGFloat w, CGFloat h) {
  // Upright, with its cap on top.
  CGMutablePathRef p = CGPathCreateMutable();
  CGFloat cap = h * 0.11;
  CGPathAddRoundedRect(p, NULL, CGRectMake(0, 0, w, h - cap), 1.6, 1.6);
  CGPathAddRoundedRect(p, NULL, CGRectMake(w * 0.28, h - cap - 0.4, w * 0.44, cap + 0.4), 0.6, 0.6);
  return p;
}

static CAShapeLayer *glyph(CGPathRef path, NSColor *fill, NSColor *stroke, CGFloat line) {
  CAShapeLayer *l = [CAShapeLayer layer];
  l.path = path;
  CGPathRelease(path);
  l.fillColor = fill.CGColor;
  l.strokeColor = stroke.CGColor;
  l.lineWidth = line;
  l.lineCap = kCALineCapRound;
  l.lineJoin = kCALineJoinRound;
  l.contentsScale = 2;
  return l;
}

// A magnifying glass, a camera's frame (the screenshot action) and a back chevron, stroked.
static CGPathRef searchPath(CGFloat s) {
  CGMutablePathRef p = CGPathCreateMutable();
  CGFloat r = s * 0.34, cx = s * 0.42, cy = s * 0.58;
  CGPathAddEllipseInRect(p, NULL, CGRectMake(cx - r, cy - r, 2 * r, 2 * r));
  CGPathMoveToPoint(p, NULL, cx + r * 0.72, cy - r * 0.72);
  CGPathAddLineToPoint(p, NULL, s * 0.94, s * 0.06);
  return p;
}

static CGPathRef shotPath(CGFloat s) {
  // Four corners of a frame.
  CGMutablePathRef p = CGPathCreateMutable();
  CGFloat a = s * 0.12, b = s * 0.88, k = s * 0.26;
  CGFloat pts[4][6] = {{a, a + k, a, a, a + k, a}, {b - k, a, b, a, b, a + k}, {b, b - k, b, b, b - k, b}, {a + k, b, a, b, a, b - k}};
  for (int i = 0; i < 4; i++) {
    CGPathMoveToPoint(p, NULL, pts[i][0], pts[i][1]);
    CGPathAddLineToPoint(p, NULL, pts[i][2], pts[i][3]);
    CGPathAddLineToPoint(p, NULL, pts[i][4], pts[i][5]);
  }
  return p;
}

// Three-button navigation's buttons in a box of S points (y up): Back's left-pointing triangle, Home's circle, Recents'
// rounded square, as SystemUI draws them.
static CGPathRef navButtonPath(int i, CGFloat s) {
  CGMutablePathRef p = CGPathCreateMutable();
  CGFloat c = s / 2;
  if (i == 0) {
    CGPathMoveToPoint(p, NULL, c - s * 0.24, c);
    CGPathAddLineToPoint(p, NULL, c + s * 0.18, c + s * 0.25);
    CGPathAddLineToPoint(p, NULL, c + s * 0.18, c - s * 0.25);
    CGPathCloseSubpath(p);
  } else if (i == 1) {
    CGPathAddEllipseInRect(p, NULL, CGRectMake(c - s * 0.25, c - s * 0.25, s * 0.5, s * 0.5));
  } else {
    CGPathAddRoundedRect(p, NULL, CGRectMake(c - s * 0.21, c - s * 0.21, s * 0.42, s * 0.42), s * 0.05, s * 0.05);
  }
  return p;
}

static CGPathRef chevronPath(CGFloat s, BOOL pointsLeft) {
  CGMutablePathRef p = CGPathCreateMutable();
  CGFloat x0 = pointsLeft ? s * 0.58 : s * 0.42, x1 = pointsLeft ? s * 0.38 : s * 0.62;
  CGPathMoveToPoint(p, NULL, x0, s * 0.74);
  CGPathAddLineToPoint(p, NULL, x1, s * 0.5);
  CGPathAddLineToPoint(p, NULL, x0, s * 0.26);
  return p;
}

@implementation Shell

- (CGFloat)W {
  return self.rootLayer.bounds.size.width;
}
- (CGFloat)H {
  return self.rootLayer.bounds.size.height;
}
// Device pixels per point of the window.
- (CGFloat)scale {
  return devW / self.W;
}

#pragma mark Starting and stopping apps

// Only stopped apps can take a standby. Keep enough for an app and its first IPC peer, and let
// the launcher's shared pool arbitrate the slots. Never retire another session's waiting JVM.
- (void)warmStandbys:(int)retries {
  if (!strcmp(getenv("APKSIM_STANDBY") ?: "1", "0")) return;
  const char *pool = getenv("APKSIM_STANDBYS") ?: "2";
  if (self.manageStandbys) {
    int stopped = 0;
    for (ShellApp *app in self.apps)
      if (app.state == AppStopped) stopped++;
    if (!stopped) return;
    int pressure = 0;
    size_t size = sizeof pressure;
    if (!sysctlbyname("kern.memorystatus_vm_pressure_level", &pressure, &size, NULL, 0) && pressure > 1) return;
    pool = stopped == 1 ? "1" : "2";
  }
  NSString *launcher = [root stringByAppendingPathComponent:@"apksim"];
  const char *argv[] = {launcher.UTF8String, "--spawn-standby", "", pool, self.manageStandbys ? "--reserve" : NULL, NULL};
  pid_t pid;
  if (spawnClean(&pid, argv, NULL)) return;
  NSUInteger generation = self.standbyGeneration;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    int st;
    while (waitpid(pid, &st, 0) < 0) {
      if (errno != EINTR) return;
    }
    if (retries && WIFEXITED(st) && WEXITSTATUS(st) == 75) {
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        if (generation == self.standbyGeneration) [self warmStandbys:retries - 1];
      });
    }
  });
}

// Coalesce a burst of launches or closes. Starting another app cancels a pending refill, including
// when its launcher has yet to announce a port. A restart or a task switch consumes no slot.
- (void)refillStandbys {
  if (!self.manageStandbys) return;
  NSUInteger generation = ++self.standbyGeneration;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (generation == self.standbyGeneration) [self warmStandbys:12];
  });
}

- (void)launch:(ShellApp *)a deferred:(BOOL)deferred {
  if (a.state != AppStopped) return;
  ++self.standbyGeneration;
  a.state = AppStarting;
  a.deferred = deferred;
  a.background = !a.layer;
  int out[2];
  if (pipe(out) != 0) {
    [self ended:a];
    return;
  }
  NSString *launcher = [root stringByAppendingPathComponent:@"apksim"];
  NSMutableArray<NSString *> *args = [NSMutableArray arrayWithObjects:launcher, @"--headless", @"--control", @"auto", @"--nav-bar",
                                                                      navButtonsMode ? @"buttons" : @"gesture",
                                                                      // Also when `--processes declared` is saved: not made for several apps (app-processes.md).
                                                                      @"--processes", @"one", nil];
  if (artEngine) [args addObjectsFromArray:@[@"--engine", @"art", @"--no-defaults", @"--no-relaunch-on-exit",
                                            @"--device", [NSString stringWithFormat:@"%dx%dpx@320dpi", devW, devH]]];
  [args addObjectsFromArray:[self launchOptions]];
  if (sharedDesktop) {
    [args addObjectsFromArray:@[@"--no-defaults", @"--no-network", @"--no-autofill", @"--data-slots", @"sharedjvm",
                                @"--locale", @"en-US",
                                @"--device", @"1233x820@1", @"--device-kind", @"desktop",
                                @"--plugin", [sharedDesktop stringByAppendingPathComponent:@"desktop.jar"]]];
    for (NSString *peer in sharedPeers)
      [args addObjectsFromArray:@[@"--peer", [sharedDesktop stringByAppendingPathComponent:peer]]];
  }
  if (deferred) [args addObject:@"--no-activity"];
  // The other apps, known to this one from its first line: `system peer` (below, once it runs) reaches it only after
  // its Application.onCreate and its first activity's, where an app that binds a companion's service found none.
  for (ShellApp *o in self.apps)
    if (o != a) [args addObjectsFromArray:@[@"--peer", o.apk]];
  [args addObject:a.apk];
  const char *argv[args.count + 1];
  for (NSUInteger i = 0; i < args.count; i++) argv[i] = args[i].UTF8String;
  argv[args.count] = NULL;
  posix_spawn_file_actions_t fa;
  posix_spawn_file_actions_init(&fa);
  posix_spawn_file_actions_addopen(&fa, 0, "/dev/null", O_RDONLY, 0);
  posix_spawn_file_actions_adddup2(&fa, out[1], 1);
  posix_spawn_file_actions_adddup2(&fa, out[1], 2);
  posix_spawn_file_actions_addclose(&fa, out[0]);
  posix_spawn_file_actions_addclose(&fa, out[1]);
  pid_t pid = 0;
  int err = spawnClean(&pid, argv, &fa);
  posix_spawn_file_actions_destroy(&fa);
  close(out[1]);
  if (err != 0) {
    close(out[0]);
    [self ended:a];
    NSLog(@"apksim-shell: cannot start %@: %s", a.apk, strerror(err));
    return;
  }
  a.clientPid = pid;
  NSString *logPath = [logDir stringByAppendingPathComponent:[a.key stringByAppendingString:@".log"]];
  int rd = out[0];
  // The instance's output: to its log, and read for its control port and its end.
  [NSThread detachNewThreadWithBlock:^{
    FILE *in = fdopen(rd, "r");
    FILE *log = fopen(logPath.UTF8String, "w");
    // Whole lines however long: an intent handed to another app is one line of base64.
    char *line = NULL;
    size_t cap = 0;
    while (getline(&line, &cap, in) > 0) {
      if (log) {
        fputs(line, log);
        fflush(log);
      }
      char *sys = strstr(line, "[apksim] system: ");
      if (sys == line) {
        NSString *rest = [[NSString stringWithUTF8String:line + strlen("[apksim] system: ")]
            stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
        if (rest) dispatch_async(dispatch_get_main_queue(), ^{
            [self system:a line:rest];
          });
        continue;
      }
      int port = 0;
      char *p = strstr(line, "[apksim] control port ");
      if (p && sscanf(p, "[apksim] control port %d", &port) == 1) {
        dispatch_async(dispatch_get_main_queue(), ^{
          [self attach:a port:port];
        });
      }
    }
    free(line);
    fclose(in);
    if (log) fclose(log);
    int status;
    waitpid(pid, &status, 0);
    dispatch_async(dispatch_get_main_queue(), ^{
      [self ended:a];
    });
  }];
}

- (void)attach:(ShellApp *)a port:(int)port {
  // A second control announcement for the same app is a new instance (the app restarted its process): the old one's
  // connection and feed go, and its frame counters start again.
  if (a.ctlFd >= 0) close(a.ctlFd);
  a.ctlFd = -1;
  a.shown = 0;
  ++a.activation;
  [self stopFeed:a];
  BOOL restarted = a.port != 0;
  if (restarted) {
    [self dropRoutesOf:a];
    if (sharedDesktop && a == [self sharedWorkspaceApp]) {
      [self.sharedTasks removeAllObjects];
      if (self.mode == ModeRecents) [self layoutRecents:NO];
    }
  }
  a.port = port;
  a.state = AppRunning;
  if (!restarted) [self refillStandbys];
  // Input goes down one connection kept open; its answers are read and dropped on a thread of its own.
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in sa = {.sin_family = AF_INET, .sin_port = htons(port)};
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  int one = 1;
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &one, sizeof one);
  if (connect(fd, (struct sockaddr *)&sa, sizeof sa) == 0) {
    a.ctlFd = fd;
    [NSThread detachNewThreadWithBlock:^{
      char buf[512];
      while (read(fd, buf, sizeof buf) > 0) {
      }
    }];
  } else {
    close(fd);
    [self closeApp:a];
    return;
  }
  if (a.layer) [self attachDisplay:a];
  // The other apps, for its PackageManager and its intents (SystemLink), then what was waiting for it.
  if (!artEngine) for (ShellApp *o in self.apps)
    if (o != a) [self send:a command:[@"system peer " stringByAppendingString:o.apk]];
  [self send:a command:navButtonsMode ? @"bars nav buttons" : @"bars nav gesture"];  // (changed while it started)
  if (!artEngine) [self send:a command:@"notifications watch"];  // the shell draws its notifications (status bar, heads-up, shade)
  for (NSString *c in a.waiting) [self send:a command:c];
  [a.waiting removeAllObjects];
  if (a.background && a.layer) [self backgroundTask:a sendHome:YES];  // left before it was up: `home` was not sent then
  else if (a == self.front && self.mode == ModeApp)
    [self send:a command:restarted && a.deferred ? @"system activate" : @"resume"];
}

// Invalidate queued frames before releasing the layer. Wake the reader even on a still screen so an
// immediate reopen can take the single watcher slot. Only the reader closes the client and frees its ring.
- (void)stopFeed:(ShellApp *)a {
  os_unfair_lock_lock(&a->pinLock);
  ++a->gen;
  if (a->watch) apksim_surface_interrupt(a->watch);
  a->watch = NULL;
  a->pinned = a->released = 0;
  atomic_store(&a->frames, 0);
  os_unfair_lock_unlock(&a->pinLock);
  a.fps = 0;
  a.feed = nil;
}

- (void)discardDisplay:(ShellApp *)a {
  [self stopFeed:a];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [a.layer removeAllAnimations];
  [a.layer removeFromSuperlayer];
  a.layer.contents = nil;
  [CATransaction commit];
  a.layer = nil;
  a.splash = nil;
  if (a.last) CFRelease(a.last);
  a.last = NULL;
  a.snapshot = nil;
  a.sampled = NO;
}

// A stopped watch never reuses the pinned frame. Size the preview for the card on this display,
// between half resolution (also used during the return animation) and the card's 70% scale.
- (void)reduceSnapshot:(ShellApp *)a {
  if (a.snapshot || !a.last) return;
  static dispatch_queue_t queue;
  if (!queue) queue = dispatch_queue_create("apksim recents", dispatch_queue_attr_make_with_qos_class(
      DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
  double scale = self.cardSize.width * self.window.backingScaleFactor / IOSurfaceGetWidth(a.last);
  NSUInteger activation = a.activation;
  id frame = (__bridge id)a.last;  // strong capture until the worker and the main thread are done
  dispatch_async(queue, ^{
    @autoreleasepool {
      CardSnapshot *card = [CardSnapshot fromSurface:(__bridge IOSurfaceRef)frame scale:MAX(0.5, MIN(0.7, scale))];
      if (!card) return;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (a.activation != activation || !a.background || !a.lastUsed || a.feed || (__bridge id)a.last != frame) return;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        a.snapshot = card;
        CFRelease(a.last);
        a.last = (IOSurfaceRef)CFRetain(card.preview);
        a.layer.contents = (__bridge id)a.last;
        // Recents may already be open, even mid-drag. Replace only the contents of this card.
        for (CALayer *layer in self.recentsLayer.sublayers)
          if (layer.contents == frame) layer.contents = a.layer.contents;
        [CATransaction commit];
      });
    }
  });
}

// Keep the watch through quick switches. Do the one-off reduction only after the watch ends.
- (void)releaseBackgroundFeedLater:(ShellApp *)a {
  if (!a.feed || !a.lastUsed || !a.last) return;
  NSUInteger activation = a.activation;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (a.activation != activation || !a.background || !a.lastUsed || !a.feed) return;
    [self stopFeed:a];
    [self reduceSnapshot:a];
  });
}

- (void)backgroundTask:(ShellApp *)a sendHome:(BOOL)sendHome {
  a.background = YES;
  if (sendHome) [self send:a command:@"home"];
  [self releaseBackgroundFeedLater:a];
}

// Reattach behind the retained frame. The new watch requests a redraw even for a still screen.
- (void)attachDisplay:(ShellApp *)a {
  if (a.state != AppRunning || (a.feed && !a.feed.isFinished)) return;
  if (a.feed) [self stopFeed:a];  // a broken connection: its replacement also counts from 1
  int port = a.port, gen = a->gen;
  // The screen: frames on a thread of the feed's own. Two are held at a time (the one shown and the next), so the
  // instance always has two of its ring's four surfaces free.
  ShellApp *__weak weak = a;
  NSThread *t = [[NSThread alloc] initWithBlock:^{
    char err[256] = "stopped";
    ApksimSurfaceClient *c = NULL;
    for (int i = 0; i < 50 && !c && a->gen == gen; i++) {
      c = apksim_surface_attach(port, NULL, err, sizeof err);
      if (!c) usleep(100000);
    }
    if (!c) {
      if (a->gen == gen) NSLog(@"apksim-shell: %@: no screen feed: %s", a.name, err);
      return;
    }
    os_unfair_lock_lock(&a->pinLock);
    if (a->gen == gen) a->watch = c;
    os_unfair_lock_unlock(&a->pinLock);
    int64_t shown = 0, previous = 0, held = 0;
    ApksimSurfaceFrame f;
    while (a->gen == gen) {
      int r = apksim_surface_next(c, &f, 250);
      if (r < 0) break;
      if (r == 0) continue;
      // The frame the shell shows last stays out of the ring until a newer one is shown (pinned): a held one that is
      // no longer pinned goes back first, then the one before this, unless it is the pinned one.
      int64_t give[2] = {0, 0};
      os_unfair_lock_lock(&a->pinLock);
      if (a->gen != gen) {
        os_unfair_lock_unlock(&a->pinLock);
        break;
      }
      atomic_fetch_add(&a->frames, 1);
      if (held && held != a->pinned) give[0] = held, held = 0;
      if (previous) {
        if (previous == a->pinned) held = previous;
        else give[1] = previous;
      }
      for (int i = 0; i < 2; i++)
        if (give[i] > a->released) a->released = give[i];
      os_unfair_lock_unlock(&a->pinLock);
      for (int i = 0; i < 2; i++)
        if (give[i]) apksim_surface_release(c, give[i]);
      previous = shown;
      shown = f.seq;
      IOSurfaceRef s = (IOSurfaceRef)CFRetain(f.surface);
      int w = f.width, h = f.height;
      int64_t seq = f.seq;
      dispatch_async(dispatch_get_main_queue(), ^{
        ShellApp *app = weak;
        if (app) [self show:app surface:s seq:seq gen:gen width:w height:h];
        CFRelease(s);
      });
    }
    os_unfair_lock_lock(&a->pinLock);
    if (a->watch == c) a->watch = NULL;
    os_unfair_lock_unlock(&a->pinLock);
    apksim_surface_close(c);
  }];
  t.name = [NSString stringWithFormat:@"feed %@", a.name];
  t.qualityOfService = NSQualityOfServiceUserInteractive;
  a.feed = t;
  [t start];
  if (!sharedDesktop && !artEngine && [self iconStale:a]) [self readIcon:a];
}

- (void)show:(ShellApp *)a surface:(IOSurfaceRef)s seq:(int64_t)seq gen:(int)gen width:(int)w height:(int)h {
  // A backgrounded app's frames are not shown: its last one stays, for its card and for when it comes back. One sent
  // to the background before its first frame (opened, then left at once) keeps that first frame, or its card would
  // stay blank until it is opened again.
  if (a.state != AppRunning || (a.background && a.last)) return;
  // The feed gave this frame back before the main thread got to it (a busy main thread): the instance may be drawing
  // into it now. A newer frame follows.
  os_unfair_lock_lock(&a->pinLock);
  BOOL gone = gen != a->gen || seq <= a->released;
  if (!gone) a->pinned = seq;
  os_unfair_lock_unlock(&a->pinLock);
  if (gone) return;
  a.shown++;
  if (w != devW || h != devH) {
    devW = w;
    devH = h;
    [self layout];
  }
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  a.layer.contents = (__bridge id)s;
  CALayer *cover = nil;
  if (a.splash) {
    // The splash leaves as Android's does, fading off the app's first frame rather than cut away. A copy above the
    // window fades, not the splash itself: a sublayer fading inside the window's masked layer drew the window
    // translucent.
    if (self.front == a && self.mode == ModeApp && !a.layer.hidden) {
      cover = [CALayer layer];
      cover.frame = a.layer.frame;
      cover.zPosition = 11;
      cover.backgroundColor = a.layer.backgroundColor;
      CALayer *mark = [self iconLayer:a size:a.splash.bounds.size.width];
      mark.position = CGPointMake(cover.bounds.size.width / 2, cover.bounds.size.height / 2);
      [cover addSublayer:mark];
      [self.rootLayer insertSublayer:cover below:self.statusLayer];
    }
    [a.splash removeFromSuperlayer];
    a.splash = nil;
  }
  [CATransaction commit];
  if (cover) {
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
      [cover removeFromSuperlayer];
    }];
    fade(cover, 1, 0, 0, 0.2);
    [CATransaction commit];
  }
  BOOL first = a.last == NULL;
  if (a.last) CFRelease(a.last);
  a.last = (IOSurfaceRef)CFRetain(s);
  a.snapshot = nil;
  if (self.front == a && self.mode == ModeApp) [self sampleBars:a force:NO];
  if (first && a.background) {
    if (self.mode == ModeRecents) [self layoutRecents:NO];  // its card had only its icon
    [self releaseBackgroundFeedLater:a];  // left during startup, before a frame was available to keep
  }
}

- (void)dropRoutesOf:(ShellApp *)a {
  ++a->noteFetches;
  a.caller = nil;
  // Requests it made go with it; ones handed to it that it will not answer now are cancelled for their requesters.
  for (NSNumber *t in self.requests.allKeys) {
    NSArray *r = self.requests[t];
    if (r[0] == a) [self.requests removeObjectForKey:t];
    else if (r[2] == a) [self answer:t.intValue code:0 data:@"-"];  // waiting, or delivered and not answered
  }
  [a.waiting removeAllObjects];
  [self dropBindsOf:a];
  a.notes = nil;  // its notifications go with its process, as a device's do when an app is force-stopped
  if (self.headsUpApp == a) [self hideHeadsUp:NO];
  [self notesChanged];
  for (ShellApp *o in self.apps)
    if (o.caller == a) o.caller = nil;
}

- (void)ended:(ShellApp *)a {
  [self discardDisplay:a];
  ShellApp *caller = a.caller;
  [self dropRoutesOf:a];
  if (sharedDesktop && a == [self sharedWorkspaceApp]) [self.sharedTasks removeAllObjects];
  a.lastUsed = a.shown = 0;
  if (a.ctlFd >= 0) close(a.ctlFd);
  a.ctlFd = -1;
  a.state = AppStopped;
  [self refillStandbys];
  a.port = 0;
  a.clientPid = 0;
  if (self.front == a) {
    self.front = nil;
    if (self.mode == ModeApp) {
      // Cancellation was sent above. A stopped caller receives it only when its task resumes.
      if (caller.state == AppRunning && caller.lastUsed) [self open:caller activate:NO];
      else [self goHome:NO];
    }
  }
  if (self.mode == ModeRecents) [self layoutRecents:NO];
}

- (void)closeApp:(ShellApp *)a {
  if (a.state == AppStopped) return;
  pid_t pid = a.clientPid;
  if (a.port) ctl(a.port, @"quit", 2000);
  // The launcher's client stands in for the instance: ending it ends the instance (Standby.java).
  if (pid) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
      if (a.clientPid == pid) kill(pid, SIGTERM);
    });
}

- (void)send:(ShellApp *)a command:(NSString *)cmd {
  if (a.ctlFd < 0 || a.state != AppRunning) return;
  if ([cmd isEqualToString:@"resume"] || [cmd isEqualToString:@"system activate"] || [cmd hasPrefix:@"system deliver "])
    a.resumedAt = CACurrentMediaTime();
  NSString *line = [cmd stringByAppendingString:@"\n"];
  const char *b = line.UTF8String;
  size_t n = strlen(b), done = 0;
  while (done < n) {
    ssize_t w = write(a.ctlFd, b + done, n - done);
    if (w <= 0) break;
    done += (size_t)w;
  }
}

#pragma mark Icons

- (NSString *)iconPath:(ShellApp *)a {
  return [cacheDir stringByAppendingPathComponent:[a.cacheKey stringByAppendingString:@".png"]];
}

- (void)loadCachedIcon:(ShellApp *)a {
  NSString *png = [self iconPath:a];
  NSImage *img = [[NSImage alloc] initWithContentsOfFile:png];
  if (img) a.icon = img;
  NSString *label = [NSString stringWithContentsOfFile:[cacheDir stringByAppendingPathComponent:[a.cacheKey stringByAppendingString:@".label"]]
                                              encoding:NSUTF8StringEncoding
                                                 error:nil];
  if (label.length) a.label = [label stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

// Whether the cached icon is missing or older than the APK. Asking a running instance for it costs a decode and an
// encode on the app's main thread while it starts, so it is asked only then.
- (BOOL)iconStale:(ShellApp *)a {
  NSFileManager *fm = NSFileManager.defaultManager;
  NSDate *icon = [fm attributesOfItemAtPath:[self iconPath:a] error:nil].fileModificationDate;
  NSDate *apk = [fm attributesOfItemAtPath:a.apk error:nil].fileModificationDate;
  NSString *label = [cacheDir stringByAppendingPathComponent:[a.cacheKey stringByAppendingString:@".label"]];
  // A newer apksim may draw icons differently (until it read the app's own resources, every app got the default one).
  NSDate *jar = [fm attributesOfItemAtPath:[root stringByAppendingPathComponent:@"work/apksim.jar"] error:nil].fileModificationDate;
  return !icon || !apk || [icon compare:apk] == NSOrderedAscending || (jar && [icon compare:jar] == NSOrderedAscending)
      || ![fm fileExistsAtPath:label];
}

// The app's own launcher icon and label, which only a running instance can draw (adaptive icons, resources), kept for
// the next start of the shell.
- (void)readIcon:(ShellApp *)a {
  int port = a.port;
  NSString *png = [self iconPath:a];
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSString *r = ctl(port, [NSString stringWithFormat:@"appicon %@ 192", png], 5000);
    if (![r hasPrefix:@"ok"]) return;
    NSString *label = r.length > 3 ? [r substringFromIndex:3] : nil;
    if (label.length)
      [label writeToFile:[cacheDir stringByAppendingPathComponent:[a.cacheKey stringByAppendingString:@".label"]] atomically:YES
                encoding:NSUTF8StringEncoding
                   error:nil];
    NSImage *img = [[NSImage alloc] initWithContentsOfFile:png];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (img) a.icon = img;
      if (label.length) a.label = label;
      [self layoutHome];
      if (self.mode == ModeDrawer) [self layoutDrawer];
    });
  });
}

- (CALayer *)iconLayer:(ShellApp *)a size:(CGFloat)size {
  CALayer *l = [CALayer layer];
  l.bounds = CGRectMake(0, 0, size, size);
  l.cornerRadius = size / 2;
  l.masksToBounds = YES;
  l.contentsScale = 2;
  if (sharedDesktop) {
    l.backgroundColor = [NSColor colorWithSRGBRed:0.08 green:0.17 blue:0.21 alpha:1].CGColor;
    for (int i = 0; i < 3; i++) {
      CALayer *pane = [CALayer layer];
      pane.frame = CGRectMake(size * (0.17 + i * 0.23), size * 0.26, size * 0.19, size * 0.48);
      pane.cornerRadius = size * 0.04;
      pane.backgroundColor = (i == 1 ? NSColor.whiteColor : [NSColor colorWithSRGBRed:0.58 green:0.91 blue:0.8 alpha:1]).CGColor;
      [l addSublayer:pane];
    }
  } else if (a.icon) {
    l.contents = a.icon;
    l.contentsGravity = kCAGravityResizeAspectFill;
  } else {
    l.backgroundColor = colorFor(a.name).CGColor;
    CGFloat fs = size * 0.45;
    CATextLayer *t = textLayer([[a.label substringToIndex:MIN(1, a.label.length)] uppercaseString], fs, NSColor.whiteColor, YES);
    t.frame = CGRectMake(0, (size - fs * 1.25) / 2, size, fs * 1.25);
    [l addSublayer:t];
  }
  return l;
}

#pragma mark Layout

// The grid the home screen and the drawer share: four columns, as a Pixel's default, with 60 dp icons.
static const CGFloat kIcon = 60, kSide = 14, kLabel = 13, kCardRadius = 24;

- (CGFloat)cellW {
  return (self.W - 2 * kSide) / 4;
}

- (void)loadWallpaper:(NSString *)path {
  CGImageRef img = NULL;
  if (path.length) {
    NSImage *ns = [[NSImage alloc] initWithContentsOfFile:path];
    NSRect r = NSMakeRect(0, 0, ns.size.width, ns.size.height);
    img = ns ? CGImageRetain([ns CGImageForProposedRect:&r context:nil hints:nil]) : NULL;
    if (!img) fprintf(stderr, "apksim-shell: cannot read the wallpaper %s: using the built-in one\n", path.UTF8String);
  }
  if (!img) img = drawnWallpaper(devW, devH);
  double hue = themeSpec.hue, top = 0, bottom = 0;
  readWallpaper(img, &hue, &top, &bottom);
  themeSpec.hue = hue;
  self.wallLightTop = top > 0.62;
  self.wallLightBottom = bottom > 0.62;
  self.wallpaper = (__bridge_transfer id)img;
  // Only Recents uses the blur. It spans 1/14 of the width, so a small backdrop suffices.
  // Render it once on the CPU to avoid keeping GPU resources for an idle shell.
  CIImage *ci = [CIImage imageWithCGImage:img];
  CGFloat scale = MIN(1.0, 320.0 / MAX(ci.extent.size.width, ci.extent.size.height));
  if (scale < 1) {
    CGFloat sx = MAX(1, round(ci.extent.size.width * scale)) / ci.extent.size.width;
    CGFloat sy = MAX(1, round(ci.extent.size.height * scale)) / ci.extent.size.height;
    ci = [ci imageByApplyingTransform:CGAffineTransformMakeScale(sx, sy) highQualityDownsample:YES];
  }
  CIFilter *blur = [CIFilter filterWithName:@"CIGaussianBlur"];
  [blur setValue:[ci imageByClampingToExtent] forKey:kCIInputImageKey];
  [blur setValue:@(ci.extent.size.width / 14.0) forKey:kCIInputRadiusKey];
  CIContext *context = [CIContext contextWithOptions:@{kCIContextUseSoftwareRenderer:@YES}];
  CGImageRef soft = [context createCGImage:blur.outputImage fromRect:ci.extent];
  self.wallpaperBlurred = soft ? (__bridge_transfer id)soft : self.wallpaper;
}

- (void)buildLayers {
  CALayer *r = self.rootLayer;
  r.backgroundColor = NSColor.blackColor.CGColor;
  r.masksToBounds = YES;
  r.cornerRadius = 0;

  // Home: the wallpaper, and over it what fades away under the drawer and recents (the date, the icons, the pill).
  self.homeLayer = [CALayer layer];
  self.wallLayer = [CALayer layer];
  self.wallLayer.contentsGravity = kCAGravityResizeAspectFill;
  self.wallLayer.masksToBounds = YES;
  self.homeItems = [CALayer layer];
  [self.homeLayer addSublayer:self.wallLayer];
  [self.homeLayer addSublayer:self.homeItems];
  [r addSublayer:self.homeLayer];
  self.recentsLayer = [CALayer layer];
  self.recentsLayer.hidden = YES;
  self.drawerLayer = [CALayer layer];
  self.drawerLayer.hidden = YES;
  // Behind recents: the wallpaper blurred, under a scrim of the theme's surface.
  self.dimLayer = [CALayer layer];
  self.dimLayer.contentsGravity = kCAGravityResizeAspectFill;
  self.dimLayer.masksToBounds = YES;
  self.dimLayer.hidden = YES;
  self.scrimLayer = [CALayer layer];
  [self.dimLayer addSublayer:self.scrimLayer];
  [r addSublayer:self.dimLayer];
  [r addSublayer:self.recentsLayer];
  [r addSublayer:self.drawerLayer];

  self.statusLayer = [CALayer layer];
  self.statusLayer.zPosition = 100;
  self.clockLayer = textLayer(@"", 14, NSColor.whiteColor, YES);
  self.clockLayer.alignmentMode = kCAAlignmentLeft;
  self.wifiLayer = glyph(wifiPath(16, 12), NSColor.whiteColor, nil, 0);
  self.signalLayer = glyph(signalPath(12, 12), NSColor.whiteColor, nil, 0);
  self.batteryLayer = glyph(batteryPath(8, 14), NSColor.whiteColor, nil, 0);
  for (CALayer *l in @[ self.clockLayer, self.wifiLayer, self.signalLayer, self.batteryLayer ]) [self.statusLayer addSublayer:l];
  [r addSublayer:self.statusLayer];

  self.navLayer = [CALayer layer];
  self.navLayer.zPosition = 100;
  self.handleLayer = [CALayer layer];
  self.handleLayer.cornerRadius = 2;
  [self.navLayer addSublayer:self.handleLayer];
  NSMutableArray *buttons = [NSMutableArray array];
  for (int i = 0; i < 3; i++) {
    CAShapeLayer *k = glyph(navButtonPath(i, 24), nil, NSColor.whiteColor, 1.8);
    [self.navLayer addSublayer:k];
    [buttons addObject:k];
  }
  self.navButtons = buttons;
  [r addSublayer:self.navLayer];

  // The back gesture's arrow: a disc that comes out of the edge under the finger.
  self.backLayer = [CALayer layer];
  self.backLayer.bounds = CGRectMake(0, 0, 38, 38);
  self.backLayer.cornerRadius = 19;
  self.backLayer.zPosition = 200;
  self.backLayer.hidden = YES;
  self.backLayer.shadowOpacity = 0.3;
  self.backLayer.shadowRadius = 4;
  self.backLayer.shadowOffset = CGSizeMake(0, -1);
  self.backArrow = glyph(chevronPath(38, YES), nil, NSColor.whiteColor, 2.4);
  self.backArrow.frame = self.backLayer.bounds;
  [self.backLayer addSublayer:self.backArrow];
  [r addSublayer:self.backLayer];
}

- (void)layout {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CGRect b = self.rootLayer.bounds;
  self.homeLayer.frame = b;
  self.wallLayer.frame = b;
  self.wallLayer.contents = self.wallpaper;
  self.homeItems.frame = b;
  self.dimLayer.frame = b;
  self.dimLayer.contents = self.wallpaperBlurred;
  self.scrimLayer.frame = b;
  self.recentsLayer.frame = b;
  if (self.mode == ModeDrawer || self.drawerLayer.hidden) self.drawerLayer.frame = b;
  for (ShellApp *a in self.apps)
    if (a.layer && !(a.background && self.mode != ModeApp)) a.layer.frame = b;
  self.statusLayer.frame = CGRectMake(0, b.size.height - barPt, b.size.width, barPt);
  self.clockLayer.frame = CGRectMake(22, 3, 90, 18);
  CGFloat x = b.size.width - 20;
  self.batteryLayer.frame = CGRectMake(x - 8, 5, 8, 14);
  self.signalLayer.frame = CGRectMake(x - 8 - 5 - 12, 6, 12, 12);
  self.wifiLayer.frame = CGRectMake(x - 8 - 5 - 12 - 4 - 16, 6, 16, 12);
  self.navLayer.frame = CGRectMake(0, 0, b.size.width, navPt);
  self.handleLayer.frame = CGRectMake(b.size.width / 2 - 54, navPt / 2 - 2, 108, 4);
  self.handleLayer.hidden = navButtonsMode;
  for (NSUInteger i = 0; i < self.navButtons.count; i++) {
    CAShapeLayer *k = self.navButtons[i];
    k.hidden = !navButtonsMode;
    k.frame = CGRectMake(b.size.width * (0.3 + 0.2 * i) - 12, navPt / 2 - 12, 24, 24);
  }
  [self updateBars];
  [self layoutHome];
  if (self.mode == ModeDrawer) [self layoutDrawer];
  if (self.mode == ModeRecents) [self layoutRecents:NO];
  if (self.shadeShown) {
    self.shadeLayer.frame = b;
    self.shadeScrim.frame = b;
    self.shadePanel.frame = b;
    [self layoutShade];
  }
  [CATransaction commit];
}

// The Mac went light or dark (or the shell was started): the shell's own surfaces follow, unless --theme chose.
- (void)applyTheme {
  if (themeChoice) themeSpec.dark = themeChoice == 2;
  else {
    NSAppearanceName n = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:@[ NSAppearanceNameAqua, NSAppearanceNameDarkAqua ]];
    themeSpec.dark = [n isEqualToString:NSAppearanceNameDarkAqua];
  }
  if (!self.rootLayer) return;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.scrimLayer.backgroundColor = [tSurface() colorWithAlphaComponent:themeSpec.dark ? 0.62 : 0.78].CGColor;
  for (ShellApp *a in self.apps)
    if (a.layer) a.layer.backgroundColor = tSurface().CGColor;
  [CATransaction commit];
  [self layout];
}

// What the front app shows under its bars, four times a second at most: a light screen gets dark status icons and a
// dark gesture handle. The handle follows what is under it, as a Pixel's does (SystemUI samples the region behind
// it). The status icons follow the app's light-bars request (APPEARANCE_LIGHT_STATUS_BARS, windowLightStatusBar) and
// turn dark over a light screen that asked for none, which a device would show white on white: apps that target 35
// and later are drawn behind the bars, and a light screen that sets no appearance lost its status bar here (the test
// app's crossapp screen).
- (void)sampleBars:(ShellApp *)a force:(BOOL)force {
  double now = CACurrentMediaTime();
  if (!a.last || (!force && a.sampled && now - a.sampledAt < 0.25)) return;
  a.sampledAt = now;
  double top = bandLuma(a.last, 0.04, 0.96, 0, barPt / self.H), bottom = bandLuma(a.last, 0.3, 0.7, 1 - navPt / self.H, 1);
  if (top < 0 || bottom < 0) return;
  // Hysteresis, so a screen near the middle does not flicker its icons as it scrolls.
  BOOL st = a.sampled && a.lightUnderStatus ? top > 0.45 : top > 0.6;
  BOOL nv = a.sampled && a.lightUnderNav ? bottom > 0.45 : bottom > 0.6;
  BOOL changed = !a.sampled || st != a.lightUnderStatus || nv != a.lightUnderNav;
  a.lightUnderStatus = st;
  a.lightUnderNav = nv;
  a.sampled = YES;
  if (changed) [self updateBars];
}

// The clock as Android's status bar shows it: the Mac's 12 or 24 hours, without AM or PM.
static NSString *clockText(void) {
  static NSDateFormatter *df;
  if (!df) {
    df = [NSDateFormatter new];
    [df setLocalizedDateFormatFromTemplate:@"jmm"];
  }
  NSString *t = [df stringFromDate:[NSDate date]];
  for (NSString *m in @[ df.AMSymbol ?: @"AM", df.PMSymbol ?: @"PM" ]) t = [t stringByReplacingOccurrencesOfString:m withString:@""];
  return [t stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
}

- (void)updateBars {
  ShellApp *f = self.front;
  BOOL dark, darkNav;
  if (self.mode == ModeApp && f && !self.barsOverDim && !self.barsOverHome) {
    dark = f.sampled ? f.lightUnderStatus : f.darkStatus;
    darkNav = f.sampled ? f.lightUnderNav : f.darkNav;
  } else if (self.shadeShown) {  // over the shade: the theme's surface
    dark = !themeSpec.dark;
    darkNav = f && self.mode == ModeApp ? (f.sampled ? f.lightUnderNav : f.darkNav) : !themeSpec.dark;
  } else if (self.mode == ModeHome || self.barsOverHome) {  // over the wallpaper
    dark = self.wallLightTop;
    darkNav = self.wallLightBottom;
  } else {  // over the drawer's sheet or recents' scrim: the theme's surface
    dark = darkNav = !themeSpec.dark;
  }
  NSColor *c = dark ? [NSColor colorWithWhite:0.1 alpha:1] : NSColor.whiteColor;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.clockLayer.string = clockText();
  self.clockLayer.foregroundColor = c.CGColor;
  for (CAShapeLayer *l in @[ self.wifiLayer, self.signalLayer, self.batteryLayer ]) l.fillColor = c.CGColor;
  // Wi-Fi shows while it is on, the signal unless airplane mode is; their places close up from the right.
  CGFloat x = self.W - 20 - 8;
  self.batteryLayer.frame = CGRectMake(x, 5, 8, 14);
  self.signalLayer.hidden = self.qsAirplane;
  if (!self.qsAirplane) self.signalLayer.frame = CGRectMake(x -= 5 + 12, 6, 12, 12);
  self.wifiLayer.hidden = !self.qsWifi;
  if (self.qsWifi) self.wifiLayer.frame = CGRectMake(x -= 4 + 16, 6, 16, 12);
  // Airplane mode and Do Not Disturb have icons of their own, left of those.
  [self.statusExtras removeFromSuperlayer];
  self.statusExtras = [CALayer layer];
  self.statusExtras.frame = self.statusLayer.bounds;
  for (NSString *t in @[ @"airplane", @"dnd" ]) {
    if (![self tileOn:t]) continue;
    CALayer *g = tileGlyph(t, 13, c);
    g.position = CGPointMake(x - 6 - 7, 12);
    x -= 6 + 13;
    [self.statusExtras addSublayer:g];
  }
  [self.statusLayer addSublayer:self.statusExtras];
  // The notifications' small icons after the clock, one per app and newest first, four at most and a dot for more.
  [self.statusNotes removeFromSuperlayer];
  self.statusNotes = [CALayer layer];
  self.statusNotes.frame = self.statusLayer.bounds;
  if (!self.shadeShown) {
    CGFloat nx = 22 + textWidth(self.clockLayer.string, 14, YES) + 8;
    NSMutableSet *apps = [NSMutableSet set];
    int n = 0;
    for (NSArray *pair in [self allNotes]) {
      if ([apps containsObject:[pair[1] key]]) continue;
      [apps addObject:[pair[1] key]];
      if (n == 4) {
        CALayer *more = [CALayer layer];
        more.frame = CGRectMake(nx + 2, 10, 4, 4);
        more.cornerRadius = 2;
        more.backgroundColor = c.CGColor;
        [self.statusNotes addSublayer:more];
        break;
      }
      if (pair[0][@"image"]) {
        [self.statusNotes addSublayer:tinted(pair[0][@"image"], CGRectMake(nx, 5, 14, 14), c)];
        nx += 19;
        n++;
      }
    }
  }
  [self.statusLayer addSublayer:self.statusNotes];
  self.handleLayer.backgroundColor = (darkNav ? [NSColor colorWithWhite:0.1 alpha:0.9] : [NSColor colorWithWhite:1 alpha:0.9]).CGColor;
  for (CAShapeLayer *k in self.navButtons)
    k.strokeColor = (darkNav ? [NSColor colorWithWhite:0.1 alpha:0.85] : [NSColor colorWithWhite:1 alpha:0.9]).CGColor;
  [CATransaction commit];
}

// Where the icons of home sit, in the window's points (y up): the dock's row above the search pill, and the
// workspace's five rows over it, the first of them the date's.
- (CGFloat)pillY {
  return navPt + 22;
}
- (CGFloat)dockCenterY {
  return self.pillY + 50 + 22 + kIcon / 2;
}
- (CGFloat)rowCenterY:(NSInteger)row {
  CGFloat top = self.H - barPt - 16, bottom = self.dockCenterY + kIcon / 2 + 26;
  return top - (top - bottom) / 5 * (row + 0.5);
}

// Home, laid out as a Pixel's: the date at the top left, the first four apps in the dock (no labels there), the rest
// on the workspace from its bottom row up, the search pill under the dock.
- (void)layoutHome {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CALayer *h = self.homeItems;
  h.sublayers = nil;
  for (NSString *k in self.iconFrames.allKeys)
    if (![k hasPrefix:@"drawer#"]) [self.iconFrames removeObjectForKey:k];
  CGFloat W = self.W, H = self.H, cell = self.cellW;

  NSDateFormatter *f = [NSDateFormatter new];
  [f setLocalizedDateFormatFromTemplate:@"EEEMMMd"];
  // Text over the wallpaper is white with a shadow, and dark over a light wallpaper, as a launcher's is.
  NSColor *ink = [NSColor colorWithWhite:0.1 alpha:1];
  BOOL lightDate = [self wallLightAt:CGPointMake(70, H - barPt - 62)];
  CATextLayer *date = textLayer([f stringFromDate:[NSDate date]], 22, lightDate ? ink : NSColor.whiteColor, NO);
  date.alignmentMode = kCAAlignmentLeft;
  date.frame = CGRectMake(kSide + (cell - kIcon) / 2, H - barPt - 76, W - 60, 30);
  if (!lightDate) {
    date.shadowOpacity = 0.35;
    date.shadowRadius = 3;
    date.shadowOffset = CGSizeMake(0, -1);
  }
  [h addSublayer:date];
  // The weather under it: an icon and the temperature.
  if (self.weather[@"temp"]) {
    NSColor *wc = lightDate ? ink : NSColor.whiteColor;
    CALayer *row = [CALayer layer];
    NSString *t = temperatureText([self.weather[@"temp"] doubleValue]);
    CGFloat tw = textWidth(t, 18, NO);
    row.frame = CGRectMake(date.frame.origin.x, date.frame.origin.y - 32, 30 + tw, 26);
    CALayer *g = weatherGlyph(self.weather[@"symbol"], 22, wc);
    g.position = CGPointMake(11, 13);
    [row addSublayer:g];
    CATextLayer *tl = textLayer(t, 18, wc, NO);
    tl.alignmentMode = kCAAlignmentLeft;
    tl.frame = CGRectMake(30, 1, tw + 4, 24);
    [row addSublayer:tl];
    if (!lightDate) {
      row.shadowOpacity = 0.35;
      row.shadowRadius = 3;
      row.shadowOffset = CGSizeMake(0, -1);
    }
    row.name = @"weather";
    [h addSublayer:row];
  }

  for (ShellApp *a in self.apps) {
    if (!a.slot.length || a == self.dragApp) continue;  // only in the drawer, or being moved (its icon is lifted)
    BOOL dock = [a.slot hasPrefix:@"dock:"];
    CGPoint c = [self slotCenter:a.slot];
    BOOL light = [self wallLightAt:CGPointMake(c.x, c.y - kIcon / 2 - 15)];
    [self place:a in:h center:c label:dock ? nil : light ? ink : NSColor.whiteColor key:@"home"];
  }
  // The search pill: it searches the installed apps (the drawer), not the web.
  CGFloat inset = kSide + (cell - kIcon) / 2 - 4;
  CALayer *pill = [CALayer layer];
  pill.frame = CGRectMake(inset, self.pillY, W - 2 * inset, 50);
  pill.cornerRadius = 25;
  pill.backgroundColor = tContainer().CGColor;
  CAShapeLayer *glass = glyph(searchPath(18), nil, tOnVariant(), 2);
  glass.frame = CGRectMake(18, 16, 18, 18);
  [pill addSublayer:glass];
  self.searchText = textLayer(@"Search apps", 16, tOnVariant(), NO);
  self.searchText.alignmentMode = kCAAlignmentLeft;
  self.searchText.frame = CGRectMake(50, 14, W - 140, 21);
  [pill addSublayer:self.searchText];
  [h addSublayer:pill];
  self.iconFrames[@"search"] = [NSValue valueWithRect:NSRectFromCGRect(pill.frame)];
  if (self.mode == ModeRecents || self.mode == ModeDrawer) h.opacity = 0;
  [CATransaction commit];
}

#pragma mark Home's layout

// A slot's icon centre, in the window's points.
// Whether the wallpaper is light around a point of the window (a label over it is then dark, as a launcher's is).
- (BOOL)wallLightAt:(CGPoint)p {
  int i = (int)MAX(0, MIN(31, p.x / self.W * 32)), j = (int)MAX(0, MIN(31, (1 - p.y / self.H) * 32));
  float sum = 0;
  int n = 0;
  for (int dj = -1; dj <= 1; dj++)
    for (int di = -2; di <= 2; di++) {
      int y = j + dj, x = i + di;
      if (x < 0 || x > 31 || y < 0 || y > 31) continue;
      sum += wallLuma[y][x];
      n++;
    }
  return n && sum / n > 0.62;
}

- (CGPoint)slotCenter:(NSString *)slot {
  CGFloat cell = self.cellW;
  if ([slot hasPrefix:@"dock:"]) return CGPointMake(kSide + cell * ([slot substringFromIndex:5].integerValue + 0.5), self.dockCenterY);
  NSArray *cr = [[slot substringFromIndex:5] componentsSeparatedByString:@","];
  return CGPointMake(kSide + cell * ([cr[0] integerValue] + 0.5), [self rowCenterY:[cr[1] integerValue]] + 11);
}

// Every slot, the dock's first, then the workspace's from its bottom row up.
- (NSArray<NSString *> *)allSlots {
  NSMutableArray *all = [NSMutableArray array];
  for (int i = 0; i < 4; i++) [all addObject:[NSString stringWithFormat:@"dock:%d", i]];
  for (int r = 4; r >= 1; r--)
    for (int c = 0; c < 4; c++) [all addObject:[NSString stringWithFormat:@"grid:%d,%d", c, r]];
  return all;
}

- (ShellApp *)appInSlot:(NSString *)slot {
  for (ShellApp *a in self.apps)
    if ([a.slot isEqualToString:slot]) return a;
  return nil;
}

// The slot nearest a point (the icon's centre as a finger drags it), or nil above the workspace.
- (NSString *)slotAt:(CGPoint)p {
  NSString *best = nil;
  CGFloat bestD = CGFLOAT_MAX;
  for (NSString *s in [self allSlots]) {
    CGPoint c = [self slotCenter:s];
    CGFloat d = hypot(c.x - p.x, (c.y - p.y) * 0.8);
    if (d < bestD) bestD = d, best = s;
  }
  return bestD < self.cellW ? best : nil;
}

- (NSString *)homePlist {
  return [cacheDir stringByAppendingPathComponent:@"home.plist"];
}

// Where each app was left, from home.plist; an app never placed takes the first free slot (as a Pixel adds a newly
// installed app to home), and with no slot free it is in the drawer only.
- (void)loadHome {
  NSDictionary *saved = [NSDictionary dictionaryWithContentsOfFile:[self homePlist]] ?: @{};
  NSMutableDictionary<NSString *, NSNumber *> *copies = [NSMutableDictionary dictionary];
  for (ShellApp *a in self.apps) {
    int n = copies[a.cacheKey].intValue;
    copies[a.cacheKey] = @(n + 1);
    a.homeId = n ? [NSString stringWithFormat:@"%@#%d", a.cacheKey, n + 1] : a.cacheKey;
    NSString *slot = [saved[a.homeId] isKindOfClass:NSString.class] ? saved[a.homeId] : nil;
    a.slot = slot && (!slot.length || ([[self allSlots] containsObject:slot] && ![self appInSlot:slot])) ? slot : nil;
  }
  for (ShellApp *a in self.apps) {
    if (a.slot) continue;
    a.slot = @"";
    for (NSString *s in [self allSlots])
      if (![self appInSlot:s]) {
        a.slot = s;
        break;
      }
  }
  [self saveHome];
}

// home.plist keeps every app's place, those of apps not given this time too (they come back to them).
- (void)saveHome {
  NSMutableDictionary *all = [[NSDictionary dictionaryWithContentsOfFile:[self homePlist]] ?: @{} mutableCopy];
  for (ShellApp *a in self.apps)
    if (a.homeId) all[a.homeId] = a.slot ?: @"";
  [all writeToFile:[self homePlist] atomically:YES];
}

// An icon a finger rests on (half a second, without moving): it lifts to follow the finger. From the drawer, the drawer
// goes and the icon is carried over home.
- (void)pickUp:(ShellApp *)a at:(CGPoint)p fromDrawer:(BOOL)fromDrawer {
  [self closePopup];
  iconMoved = NO;
  self.dragApp = a;
  self.dragFromDrawer = fromDrawer;
  gesture = GIcon;
  if (fromDrawer) {
    self.mode = ModeHome;
    [self hideDrawer:YES];
    [self updateBars];
  }
  [self layoutHome];  // without it: it is the lifted one now
  CALayer *icon = [self iconLayer:a size:kIcon];
  icon.zPosition = 120;
  icon.shadowOpacity = 0.35;
  icon.shadowRadius = 8;
  icon.shadowOffset = CGSizeMake(0, -4);
  icon.masksToBounds = NO;
  for (CALayer *l in icon.sublayers) l.cornerRadius = kIcon / 2;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  icon.position = p;
  [self.rootLayer addSublayer:icon];
  [CATransaction commit];
  CABasicAnimation *lift = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
  lift.fromValue = @1;
  lift.toValue = @1.12;
  lift.duration = 0.15;
  lift.fillMode = kCAFillModeForwards;
  lift.removedOnCompletion = NO;
  [icon addAnimation:lift forKey:@"lift"];
  self.dragIcon = icon;
  // While it moves: "Remove" at the top for an icon that is on home, as the launcher's drop target.
  if (!fromDrawer) {
    CALayer *t = [self pill:@"Remove" glyph:NULL name:@"#remove" center:CGPointMake(self.W / 2, self.H - barPt - 36)];
    t.zPosition = 110;
    [self.rootLayer addSublayer:t];
    fade(t, 0, 1, 0, 0.15);
    self.removeTarget = t;
  }
}

// A finger down on an icon: if it rests there half a second, the icon is picked up (a long press).
- (void)armPress:(CGPoint)p prefix:(NSString *)prefix {
  CGRect f;
  ShellApp *a = [self iconAt:p prefix:prefix frame:&f];
  if (!a) return;
  BOOL drawer = [prefix isEqualToString:@"drawer"];
  // In the drawer an icon's frame is in the grid's clipped layer, which starts at the window's bottom: the same points.
  self.pressTimer = [NSTimer timerWithTimeInterval:0.45 repeats:NO block:^(NSTimer *t) {
    if ((gesture != GHome && gesture != GDrawer) || hypot(lastAt.x - downAt.x, lastAt.y - downAt.y) > 8) return;
    pressFrame = f;
    [self pickUp:a at:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f)) fromDrawer:drawer];
  }];
  [NSRunLoop.mainRunLoop addTimer:self.pressTimer forMode:NSRunLoopCommonModes];
}

- (void)dragIconTo:(CGPoint)p {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.dragIcon.position = p;
  BOOL overRemove = self.removeTarget && p.y > self.H - barPt - 80;
  self.removeTarget.backgroundColor = (overRemove ? tPrimary() : tContainerHigh()).CGColor;
  [CATransaction commit];
}

// The icon let go: into the slot under it (an icon already there trades places with it, or from the drawer the
// nearest free slot is taken), onto "Remove" (off home, still in the drawer), or back where it was.
- (void)dropIconAt:(CGPoint)p {
  ShellApp *a = self.dragApp;
  CALayer *icon = self.dragIcon;
  NSString *slot = [self slotAt:p];
  if (self.removeTarget && p.y > self.H - barPt - 80) {
    a.slot = @"";
  } else if (slot && ![slot isEqualToString:a.slot]) {
    ShellApp *there = [self appInSlot:slot];
    if (there && (self.dragFromDrawer || !a.slot.length)) {
      // From the drawer: the free slot nearest the one under the finger, if there is one.
      NSString *near = nil;
      CGFloat bestD = CGFLOAT_MAX;
      CGPoint at = [self slotCenter:slot];
      for (NSString *s in [self allSlots]) {
        if ([self appInSlot:s]) continue;
        CGPoint c = [self slotCenter:s];
        CGFloat d = hypot(c.x - at.x, c.y - at.y);
        if (d < bestD) bestD = d, near = s;
      }
      if (near) a.slot = near;
    } else {
      there.slot = a.slot;
      a.slot = slot;
    }
  }
  [self saveHome];
  self.dragApp = nil;
  [self layoutHome];
  // The lifted icon settles into its place (or fades if it left home).
  CGPoint to = a.slot.length ? [self slotCenter:a.slot] : p;
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    [icon removeFromSuperlayer];
  }];
  CABasicAnimation *m = [CABasicAnimation animationWithKeyPath:@"position"];
  m.fromValue = [NSValue valueWithPoint:NSPointFromCGPoint(icon.position)];
  m.toValue = [NSValue valueWithPoint:NSPointFromCGPoint(to)];
  m.duration = 0.2;
  m.timingFunction = standard();
  icon.position = to;
  [icon addAnimation:m forKey:@"settle"];
  if (!a.slot.length) fade(icon, 1, 0, 0, 0.2);
  [CATransaction commit];
  // Hidden under the moving copy until it lands, so the icon does not show twice.
  for (CALayer *l in self.homeItems.sublayers)
    if (a.slot.length && CGPointEqualToPoint(l.position, to)) fade(l, 0, 1, 0.18, 0.05);
  CALayer *t = self.removeTarget;
  self.removeTarget = nil;
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    [t removeFromSuperlayer];
  }];
  fade(t, 1, 0, 0, 0.15);
  [CATransaction commit];
}

// A long press let go without moving: the icon's menu, above it (below it near the top), as the launcher's.
- (void)showPopupFor:(ShellApp *)a at:(CGRect)iconFrame fromDrawer:(BOOL)fromDrawer {
  [self closePopup];
  NSMutableArray *items = [NSMutableArray array];
  if (fromDrawer && !a.slot.length) [items addObject:@[ @"Add to Home screen", @"add" ]];
  if (!fromDrawer) [items addObject:@[ @"Remove", @"remove" ]];
  if (a.state != AppStopped) [items addObject:@[ @"Close app", @"close" ]];
  [items addObject:@[ @"Open", @"open" ]];
  CGFloat w = 0;
  for (NSArray *it in items) w = MAX(w, textWidth(it[0], 15, NO) + 48);
  CGFloat rowH = 48, h = rowH * items.count + 8;
  CGFloat x = MAX(12, MIN(self.W - w - 12, CGRectGetMidX(iconFrame) - w / 2));
  CGFloat y = CGRectGetMaxY(iconFrame) + 8;
  if (y + h > self.H - barPt - 8) y = CGRectGetMinY(iconFrame) - 8 - h;
  CALayer *menu = [CALayer layer];
  menu.frame = CGRectMake(x, y, w, h);
  menu.cornerRadius = 20;
  menu.backgroundColor = tContainerHigh().CGColor;
  menu.shadowOpacity = 0.3;
  menu.shadowRadius = 10;
  menu.zPosition = 130;
  for (NSUInteger i = 0; i < items.count; i++) {
    CALayer *row = [CALayer layer];
    row.frame = CGRectMake(0, h - 4 - rowH * (i + 1), w, rowH);
    row.name = [NSString stringWithFormat:@"%@|%@", items[i][1], a.key];
    CATextLayer *t = textLayer(items[i][0], 15, tOnSurface(), NO);
    t.alignmentMode = kCAAlignmentLeft;
    t.frame = CGRectMake(24, 14, w - 32, 20);
    [row addSublayer:t];
    [menu addSublayer:row];
  }
  [self.rootLayer addSublayer:menu];
  fade(menu, 0, 1, 0, 0.12);
  self.popupLayer = menu;
}

- (void)closePopup {
  [self.popupLayer removeFromSuperlayer];
  self.popupLayer = nil;
}

// A touch that went down while the popup was open: one of its items, or anywhere else to close it.
- (void)popupTap:(CGPoint)p {
  CALayer *menu = self.popupLayer;
  [self closePopup];
  if (!CGRectContainsPoint(menu.frame, p)) return;
  CGPoint in = [menu convertPoint:p fromLayer:self.rootLayer];
  for (CALayer *row in menu.sublayers) {
    if (!CGRectContainsPoint(row.frame, in)) continue;
    NSArray *w = [row.name componentsSeparatedByString:@"|"];
    ShellApp *a = [self appNamed:w[1]];
    if (!a) return;
    if ([w[0] isEqualToString:@"remove"]) a.slot = @"";
    else if ([w[0] isEqualToString:@"add"]) {
      for (NSString *s in [self allSlots])
        if (![self appInSlot:s]) {
          a.slot = s;
          break;
        }
    } else if ([w[0] isEqualToString:@"close"]) [self closeApp:a];
    else if ([w[0] isEqualToString:@"open"]) [self open:a];
    [self saveHome];
    [self layoutHome];
    if (self.mode == ModeDrawer) [self layoutDrawer];
    return;
  }
}

// The app whose icon is under a point on home or in the drawer (PREFIX "home" or "drawer"), and that icon's frame.
- (ShellApp *)iconAt:(CGPoint)p prefix:(NSString *)prefix frame:(CGRect *)frame {
  for (NSString *k in self.iconFrames) {
    if (![k hasPrefix:[prefix stringByAppendingString:@"#"]]) continue;
    NSRect r = self.iconFrames[k].rectValue;
    if (NSPointInRect(NSPointFromCGPoint(p), NSInsetRect(r, -14, -14))) {
      if (frame) *frame = NSRectToCGRect(r);
      return self.apps[[k substringFromIndex:prefix.length + 1].integerValue];
    }
  }
  return nil;
}

// Recents shows the wallpaper behind its cards and nothing else of home, as Pixel's overview does: the dock and the
// search pill sat right under the cards, and the date above them.
- (void)homeContentShown:(BOOL)shown {
  [self homeContent:shown ? 1 : 0 secs:0.18];
}

// One app's icon at a place, with its name under it when a color for it is given (the dock has none, as a Pixel's).
- (void)place:(ShellApp *)a in:(CALayer *)parent center:(CGPoint)c label:(NSColor *)label key:(NSString *)key {
  CALayer *l = [self iconLayer:a size:kIcon];
  l.position = c;
  [parent addSublayer:l];
  if (label) {
    CATextLayer *t = textLayer(a.label, kLabel, label, NO);
    CGFloat w = self.cellW - 6;
    t.frame = CGRectMake(c.x - w / 2, c.y - kIcon / 2 - 7 - 17, w, 17);
    if (parent == self.homeItems && label == NSColor.whiteColor) {  // over a dark wallpaper
      t.shadowOpacity = 0.5;
      t.shadowRadius = 2;
      t.shadowOffset = CGSizeMake(0, -1);
    }
    [parent addSublayer:t];
  }
  NSString *k = [NSString stringWithFormat:@"%@#%lu", key, [self.apps indexOfObject:a]];
  self.iconFrames[k] = [NSValue valueWithRect:NSMakeRect(c.x - kIcon / 2, c.y - kIcon / 2, kIcon, kIcon)];
}

- (NSArray<ShellApp *> *)drawerApps {
  NSMutableArray *list = [NSMutableArray array];
  for (ShellApp *a in self.apps) {
    if (self.query.length && [a.label rangeOfString:self.query options:NSCaseInsensitiveSearch].location == NSNotFound &&
        [a.name rangeOfString:self.query options:NSCaseInsensitiveSearch].location == NSNotFound)
      continue;
    [list addObject:a];
  }
  [list sortUsingComparator:^NSComparisonResult(ShellApp *x, ShellApp *y) {
    return [x.label localizedCaseInsensitiveCompare:y.label];
  }];
  return list;
}

// The all-apps drawer: a sheet of the theme's surface, the search field on top (type to filter), every app in
// alphabetical order below on home's grid, scrolled when there are more than fit.
- (void)layoutDrawer {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CALayer *d = self.drawerLayer;
  d.sublayers = nil;
  for (NSString *k in self.iconFrames.allKeys)
    if ([k hasPrefix:@"drawer#"]) [self.iconFrames removeObjectForKey:k];
  CGFloat W = self.W, H = self.H, cell = self.cellW;
  d.backgroundColor = tSurface().CGColor;
  // A sheet's rounded top while it moves (showDrawer, drawerDrag; the layer's y goes up: its top corners are the MaxY
  // ones), square once it fills the screen.
  d.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
  CALayer *pill = [CALayer layer];
  pill.frame = CGRectMake(16, H - barPt - 14 - 52, W - 32, 52);
  pill.cornerRadius = 26;
  pill.backgroundColor = tContainerHigh().CGColor;
  CAShapeLayer *glass = glyph(searchPath(18), nil, tOnVariant(), 2);
  glass.frame = CGRectMake(20, 17, 18, 18);
  [pill addSublayer:glass];
  self.drawerSearchText = textLayer(self.query.length ? [self.query stringByAppendingString:@"|"] : @"Search apps", 16,
                                    self.query.length ? tOnSurface() : tOnVariant(), NO);
  self.drawerSearchText.alignmentMode = kCAAlignmentLeft;
  self.drawerSearchText.frame = CGRectMake(52, 15, W - 140, 21);
  [pill addSublayer:self.drawerSearchText];
  [d addSublayer:pill];
  // The grid, cut off under the search field as it scrolls.
  CALayer *clip = [CALayer layer];
  clip.frame = CGRectMake(0, 0, W, CGRectGetMinY(pill.frame) - 10);
  clip.masksToBounds = YES;
  [d addSublayer:clip];
  NSArray<ShellApp *> *list = [self drawerApps];
  CGFloat pitch = kIcon + 48, first = clip.bounds.size.height - 14 - kIcon / 2;
  NSUInteger rows = (list.count + 3) / 4;
  self.drawerMax = MAX(0, rows * pitch + 14 + navPt - clip.bounds.size.height);
  self.drawerScroll = MAX(0, MIN(self.drawerMax, self.drawerScroll));
  for (NSUInteger i = 0; i < list.count; i++) {
    CGPoint c = CGPointMake(kSide + cell * (i % 4 + 0.5), first - (i / 4) * pitch + self.drawerScroll);
    if (c.y - kIcon > clip.bounds.size.height || c.y + kIcon < 0) continue;
    [self place:list[i] in:clip center:c label:tOnSurface() key:@"drawer"];
  }
  if (!list.count) {
    CATextLayer *none = textLayer(@"No apps match", 14, tOnVariant(), NO);
    none.frame = CGRectMake(0, clip.bounds.size.height - 70, W, 20);
    [clip addSublayer:none];
  }
  [CATransaction commit];
}

// A short message at the bottom of the screen, as an Android toast.
- (void)toast:(NSString *)text {
  [self.toastLayer removeFromSuperlayer];
  CGFloat w = textWidth(text, 14, NO) + 40;
  CALayer *t = [CALayer layer];
  t.frame = CGRectMake((self.W - w) / 2, navPt + 124, w, 40);  // (clear of recents' buttons)
  t.cornerRadius = 20;
  t.backgroundColor = tContainerHigh().CGColor;
  t.zPosition = 150;
  t.shadowOpacity = 0.25;
  t.shadowRadius = 6;
  CATextLayer *s = textLayer(text, 14, tOnSurface(), NO);
  s.frame = CGRectMake(0, 10, w, 19);
  [t addSublayer:s];
  [self.rootLayer addSublayer:t];
  self.toastLayer = t;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (self.toastLayer == t) {
      [t removeFromSuperlayer];
      self.toastLayer = nil;
    }
  });
}

#pragma mark Motion

// Pixel's curves: emphasized decelerate for what opens (an app out of its icon or card), the standard curve for what
// settles from where a finger left it (home, recents, the drawer).
static CAMediaTimingFunction *emphasized(void) {
  return [CAMediaTimingFunction functionWithControlPoints:0.05 :0.7 :0.1 :1];
}
static CAMediaTimingFunction *standard(void) {
  return [CAMediaTimingFunction functionWithControlPoints:0.2 :0 :0 :1];
}

// Moves a layer from one frame and corner radius to another, the model set to the end at once. The start is given,
// not left to Core Animation: an implicit animation starts from what the render server last drew, so an opening that
// set its start frame (the icon's) and then its end frame in one run-loop turn went from full screen to full screen,
// i.e. the app popped up, and a gesture's card released at its finger's place jumped back to full size first.
static void morph(CALayer *l, CGRect from, CGFloat fromRadius, CGRect to, CGFloat toRadius, double secs,
                  CAMediaTimingFunction *curve) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  l.frame = to;
  l.cornerRadius = toRadius;
  [CATransaction commit];
  CABasicAnimation *b = [CABasicAnimation animationWithKeyPath:@"bounds"];
  b.fromValue = [NSValue valueWithRect:NSMakeRect(0, 0, from.size.width, from.size.height)];
  b.toValue = [NSValue valueWithRect:NSMakeRect(0, 0, to.size.width, to.size.height)];
  CABasicAnimation *p = [CABasicAnimation animationWithKeyPath:@"position"];
  p.fromValue = [NSValue valueWithPoint:NSMakePoint(CGRectGetMidX(from), CGRectGetMidY(from))];
  p.toValue = [NSValue valueWithPoint:NSMakePoint(CGRectGetMidX(to), CGRectGetMidY(to))];
  CABasicAnimation *r = [CABasicAnimation animationWithKeyPath:@"cornerRadius"];
  r.fromValue = @(fromRadius);
  r.toValue = @(toRadius);
  CAAnimationGroup *g = [CAAnimationGroup animation];
  g.animations = @[ b, p, r ];
  g.duration = secs;
  g.timingFunction = curve;
  [l addAnimation:g forKey:@"morph"];
}

// A fade of a layer's opacity to its model value, starting `delay` s from now (the model is left as it is).
static void fade(CALayer *l, float from, float to, double delay, double secs) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  l.opacity = to;
  [CATransaction commit];
  CABasicAnimation *o = [CABasicAnimation animationWithKeyPath:@"opacity"];
  o.fromValue = @(from);
  o.toValue = @(to);
  o.beginTime = CACurrentMediaTime() + delay;
  o.duration = secs;
  o.fillMode = kCAFillModeBackwards;
  [l addAnimation:o forKey:@"fade"];
}

#pragma mark Across apps

// A line an instance printed for the system (SystemLink): `start ID INTENT APK`, an intent for another app (ID 0: not
// for a result); `result TOKEN CODE DATA`, the answer to an intent this shell handed it.
//
// `broadcast INTENT APK` (RemoteBroadcasts): a broadcast for the other apps. With APK "-" it goes to every other app
// that is running, as an implicit broadcast reaches only receivers registered in running processes (a manifest receiver
// gets none from Android 8 on); with an APK, an explicit broadcast for that app, which is started in the background for
// it if it is not running, as a device starts a receiver's process.
- (void)system:(ShellApp *)a line:(NSString *)line {
  NSArray<NSString *> *w = [line componentsSeparatedByString:@" "];
  if ([w[0] isEqualToString:@"tasks"]) {
    if (sharedDesktop && a == [self sharedWorkspaceApp]) {
      NSString *rest = line.length > 5
          ? [[line substringFromIndex:5] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
          : @"";
      [self.sharedTasks removeAllObjects];
      if (rest.length && ![rest isEqualToString:@"none"]) {
        for (NSString *rec in [rest componentsSeparatedByString:@";"]) {
          if (!rec.length) continue;
          NSArray<NSString *> *f = [rec componentsSeparatedByString:@"|"];
          if (f.count < 6) continue;
          int tid = f[0].intValue;
          if (tid <= 0) continue;
          SharedTask *t = [SharedTask new];
          t.taskId = tid;
          t.pkg = f[1];
          t.dynamic = f[2].intValue != 0 || [f[2] isEqualToString:@"true"];
          t.excluded = f[3].intValue != 0 || [f[3] isEqualToString:@"true"];
          NSArray<NSString *> *b = [f[4] componentsSeparatedByString:@","];
          if (b.count == 4) t.bounds = CGRectMake(b[0].doubleValue, b[1].doubleValue, b[2].doubleValue, b[3].doubleValue);
          else t.bounds = CGRectMake(0, 0, devW, devH);
          t.label = decodeTaskLabel(f[5], t.pkg);
          [self.sharedTasks addObject:t];
        }
      }
      if (self.mode == ModeRecents) {
        self.recentsOffset = MAX(0, MIN([self recentsMaxOffset], self.recentsOffset));
        [self layoutRecents:NO];
      }
    }
    return;
  }
  if ([w[0] isEqualToString:@"notifications"]) {
    [self fetchNotes:a];
    return;
  }
  if ([line isEqualToString:@"foreground"] && a.state == AppRunning) {
    [self open:a activate:NO];
    return;
  }
  if ([line isEqualToString:@"empty"] && a.deferred && a.lastUsed) {
    // The last activity finished but the process stays for its services. A new open may already be
    // in flight: confirm the stack off the UI thread and discard stale answers.
    int port = a.port;
    NSUInteger activation = a.activation;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      if (![ctl(port, @"activity", 1500) isEqualToString:@"none"]) return;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (a.activation != activation || !a.port) return;
        a.lastUsed = 0;
        ShellApp *caller = a.caller;
        a.caller = nil;
        if (self.front == a && self.mode == ModeApp) {
          if (caller.state == AppRunning) [self cross:caller from:a back:YES];
          else [self goHome:YES];
        } else if (self.mode == ModeRecents) [self layoutRecents:NO];
        // The outgoing layer is still visible during the 300 ms return animation. A new task during
        // that transition can reuse the feed. Never let this cleanup take a later task's display.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
          if (a.activation == activation && a.port && !a.lastUsed) [self discardDisplay:a];
        });
      });
    });
    return;
  }
  if ([self binding:a words:w]) return;
  if ([w[0] isEqualToString:@"broadcast"] && w.count >= 3) {
    NSString *apk = [[w subarrayWithRange:NSMakeRange(2, w.count - 2)] componentsJoinedByString:@" "];
    NSString *cmd = [NSString stringWithFormat:@"system broadcast %@", w[1]];
    if ([apk isEqualToString:@"-"]) {
      for (ShellApp *o in self.apps)
        if (o != a && o.state == AppRunning) [self send:o command:cmd];
      return;
    }
    ShellApp *to = nil;
    for (ShellApp *o in self.apps)
      if (o != a && [o.apk isEqualToString:apk] && (!to || (to.state == AppStopped && o.state != AppStopped))) to = o;
    if (!to) return;
    if (to.state == AppRunning) {
      [self send:to command:cmd];
    } else {
      if (!to.waiting) to.waiting = [NSMutableArray array];
      [to.waiting addObject:cmd];
      if (to.state == AppStopped) [self launch:to deferred:YES];
    }
    return;
  }
  if ([w[0] isEqualToString:@"start"] && w.count >= 4) {
    NSString *apk = [[w subarrayWithRange:NSMakeRange(3, w.count - 3)] componentsJoinedByString:@" "];
    ShellApp *to = nil;
    for (ShellApp *o in self.apps)
      if (o != a && [o.apk isEqualToString:apk] && (!to || (to.state == AppStopped && o.state != AppStopped))) to = o;
    if (!to) {
      if (![w[1] isEqualToString:@"0"]) [self send:a command:[NSString stringWithFormat:@"system result %@ 0 -", w[1]]];
      return;
    }
    // A request remembers who made it and who it went to: only that app may answer it, and if it ends first the
    // requester gets RESULT_CANCELED.
    int token = 0;
    if (![w[1] isEqualToString:@"0"]) {
      token = ++self.lastToken;
      self.requests[@(token)] = @[ a, w[1], to ];
    }
    NSString *cmd = [NSString stringWithFormat:@"system deliver %d %@", token, w[2]];
    if (to.state == AppRunning) [self send:to command:cmd];
    else {
      if (!to.waiting) to.waiting = [NSMutableArray array];
      [to.waiting addObject:cmd];
    }
    to.caller = a;
    if (self.front == a && self.mode == ModeApp) [self cross:to from:a back:NO];
    else [self open:to activate:NO];
  } else if ([w[0] isEqualToString:@"result"] && w.count == 4) {
    NSArray *r = self.requests[@(w[1].intValue)];
    if (!r || r[2] != a) return;  // not a request this app was given
    [self answer:w[1].intValue code:w[2].intValue data:w[3]];
    // The activity that answered finished: as in its caller's task on a device, the caller comes back.
    ShellApp *caller = r[0];
    if (caller && caller.state == AppRunning && self.front == a && self.mode == ModeApp) {
      a.caller = nil;
      [self cross:caller from:a back:YES];
    }
  }
}

// Lines about bindings to another app's service (RemoteServices): `bind ID INTENT APK` from a client, `unbind ID`
// when it unbinds; `bound TOKEN ENDPOINT HANDLE` from the service's app once its service is bound (ENDPOINT is its binder
// endpoint, port and key: the two apps then call each other directly, not through the shell), `unbound TOKEN` when it went. The
// service's app is started if it is not running, in the background: binding to a service shows nothing.
//
// `provider ID INTENT APK` is the same for another app's content provider (RemoteProviders): the client's thread, maybe
// its main thread, waits for the answer, so `system bound` and `system unbound` for it go on a connection of their own.
// On the one this shell sends input on, an earlier command waiting for that main thread would hold them up.
- (BOOL)binding:(ShellApp *)a words:(NSArray<NSString *> *)w {
  NSString *verb = w[0];
  BOOL provider = [verb isEqualToString:@"provider"];
  if (([verb isEqualToString:@"bind"] || provider) && w.count >= 4) {
    NSString *apk = [[w subarrayWithRange:NSMakeRange(3, w.count - 3)] componentsJoinedByString:@" "];
    ShellApp *to = nil;
    for (ShellApp *o in self.apps)
      if (o != a && [o.apk isEqualToString:apk] && (!to || (to.state == AppStopped && o.state != AppStopped))) to = o;
    if (!to) {
      [self tell:a command:[NSString stringWithFormat:@"system unbound %@", w[1]] aside:provider];
      return YES;
    }
    int token = ++self.lastToken;
    self.binds[@(token)] = @[ a, w[1], to, @(provider) ];
    NSString *cmd = [NSString stringWithFormat:@"system bind %d %@", token, w[2]];
    if (to.state == AppRunning) {
      [self send:to command:cmd];
    } else {
      if (!to.waiting) to.waiting = [NSMutableArray array];
      [to.waiting addObject:cmd];
      if (to.state == AppStopped) [self launch:to deferred:YES];
    }
    return YES;
  }
  if ([verb isEqualToString:@"unbind"] && w.count == 2) {
    for (NSNumber *t in self.binds.allKeys) {
      NSArray *b = self.binds[t];
      if (b[0] == a && [b[1] isEqualToString:w[1]]) [self unbindToken:t];
    }
    return YES;
  }
  if (([verb isEqualToString:@"bound"] && w.count == 4) || ([verb isEqualToString:@"unbound"] && w.count == 2)) {
    NSNumber *t = @(w[1].intValue);
    NSArray *b = self.binds[t];
    if (!b || b[2] != a) return YES;  // not a binding this app was asked for
    if ([verb isEqualToString:@"bound"]) {
      [self tell:b[0] command:[NSString stringWithFormat:@"system bound %@ %@ %@", b[1], w[2], w[3]] aside:[b[3] boolValue]];
    } else {
      [self tell:b[0] command:[NSString stringWithFormat:@"system unbound %@", b[1]] aside:[b[3] boolValue]];
      [self.binds removeObjectForKey:t];
    }
    return YES;
  }
  return NO;
}

// A command for an app: on its input connection, or ASIDE on a connection of its own, off the main thread.
- (void)tell:(ShellApp *)a command:(NSString *)cmd aside:(BOOL)aside {
  if (!aside) {
    [self send:a command:cmd];
    return;
  }
  if (a.state != AppRunning) return;
  int port = a.port;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    ctl(port, cmd, 5000);
  });
}

// Ends the binding under TOKEN in the service's app: `system unbind` if it is up, or else the `system bind` still
// waiting for it to start is dropped (sent later, it would bind a service nobody holds for as long as that app runs).
- (void)unbindToken:(NSNumber *)t {
  NSArray *b = self.binds[t];
  if (!b) return;
  ShellApp *to = b[2];
  if (to.state == AppRunning) {
    [self send:to command:[NSString stringWithFormat:@"system unbind %@", t]];
  } else {
    NSString *queued = [NSString stringWithFormat:@"system bind %@ ", t];
    [to.waiting filterUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *c, NSDictionary *unused) {
      return ![c hasPrefix:queued];
    }]];
  }
  [self.binds removeObjectForKey:t];
}

// An app's process went (ended, or restarted): the services it bound are unbound in their apps, and its own
// services' clients are told they went.
- (void)dropBindsOf:(ShellApp *)a {
  for (NSNumber *t in self.binds.allKeys) {
    NSArray *b = self.binds[t];
    if (b[0] == a) {
      [self unbindToken:t];
    } else if (b[2] == a) {
      [self tell:b[0] command:[NSString stringWithFormat:@"system unbound %@", b[1]] aside:[b[3] boolValue]];
      [self.binds removeObjectForKey:t];
    }
  }
}

// A result for the request handed out under TOKEN, to the app that made it (RESULT_CANCELED is 0).
- (void)answer:(int)token code:(int)code data:(NSString *)data {
  NSArray *r = self.requests[@(token)];
  if (!r) return;
  [self.requests removeObjectForKey:@(token)];
  [self send:r[0] command:[NSString stringWithFormat:@"system result %@ %d %@", r[1], code, data]];
}

- (void)prepareTask:(ShellApp *)a {
  self.front = a;
  if (!a.lastUsed && a.last) {
    // Its task finished but the service process survived. Never show the old task on a fresh open.
    CFRelease(a.last);
    a.last = NULL;
    a.snapshot = nil;
    a.layer.contents = nil;
  }
  a.lastUsed = nowMs();
  self.mode = ModeApp;
  if (!a.layer) {
    a.layer = [CALayer layer];
    a.layer.contentsGravity = kCAGravityResizeAspectFill;
    a.layer.backgroundColor = tSurface().CGColor;
    a.layer.masksToBounds = YES;
  }
  if (!a.last && !a.splash) {
    a.splash = [self iconLayer:a size:96];
    [a.layer addSublayer:a.splash];
  }
}

// One app's activity over another's, as an activity started in the same task: the new one slides in from the right
// edge and fades in over the old one, which drifts a little left under it; going back (BACK) reverses it. Android's
// own activity transition, not the launcher's open from an icon.
- (void)cross:(ShellApp *)to from:(ShellApp *)from back:(BOOL)back {
  if (!to || to == from) return;
  [self hideRecents];
  [self hideDrawer:NO];
  [self prepareTask:to];
  CGRect full = self.rootLayer.bounds;
  CGFloat W = full.size.width;
  CALayer *newL = to.layer, *oldL = from.layer;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (newL.superlayer != self.rootLayer) [self.rootLayer insertSublayer:newL below:self.statusLayer];
  for (ShellApp *o in self.apps)
    if (o != to && o != from && o.layer) o.layer.hidden = YES;
  for (CALayer *l in @[ newL, oldL ?: newL ]) {
    [l removeAllAnimations];
    l.frame = full;
    l.cornerRadius = 0;
    l.opacity = 1;
    l.transform = CATransform3DIdentity;
    l.hidden = NO;
  }
  // The one moving over the other is on top: the new one going forward, the old one going back.
  newL.zPosition = back ? 9 : 10;
  if (oldL) oldL.zPosition = back ? 10 : 9;
  if (to.splash) to.splash.position = CGPointMake(W / 2, full.size.height / 2);
  [CATransaction commit];
  double secs = back ? 0.3 : 0.36;
  CAMediaTimingFunction *curve = back ? standard() : emphasized();
  CALayer *top = back ? oldL : newL, *under = back ? newL : oldL;
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    if (oldL && self.front != from) oldL.hidden = YES;
    oldL.zPosition = 10;
    newL.zPosition = 10;
  }];
  if (top) {
    CABasicAnimation *x = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
    x.fromValue = @(back ? 0 : W * 0.12);
    x.toValue = @(back ? W * 0.12 : 0);
    x.duration = secs;
    x.timingFunction = curve;
    x.fillMode = kCAFillModeForwards;
    x.removedOnCompletion = NO;
    [top addAnimation:x forKey:@"cross"];
    if (back) fade(top, 1, 0, secs * 0.2, secs * 0.8);
    else fade(top, 0, 1, 0, secs * 0.55);
  }
  if (under) {
    CABasicAnimation *x = [CABasicAnimation animationWithKeyPath:@"transform.translation.x"];
    x.fromValue = @(back ? -W * 0.05 : 0);
    x.toValue = @(back ? 0 : -W * 0.05);
    x.duration = secs;
    x.timingFunction = curve;
    [under addAnimation:x forKey:@"cross"];
  }
  [CATransaction commit];
  if (back && oldL) {
    // The one that went: back to its model state once hidden, for when it is opened again.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((secs + 0.05) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      if (self.front == from) return;
      [CATransaction begin];
      [CATransaction setDisableActions:YES];
      [oldL removeAllAnimations];
      oldL.opacity = 1;
      [CATransaction commit];
    });
  } else if (top) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((secs + 0.05) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      [top removeAnimationForKey:@"cross"];
    });
  }
  if (from && !from.background) [self backgroundTask:from sendHome:YES];
  [self present:to activate:NO];
  [self sampleBars:to force:YES];
  [self updateBars];
  [self pollBars];
}

#pragma mark Modes

- (ShellApp *)appNamed:(NSString *)n {
  if (n.length && [n rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location == NSNotFound) {
    NSInteger i = n.integerValue;
    return i >= 0 && i < (NSInteger)self.apps.count ? self.apps[i] : nil;
  }
  for (ShellApp *a in self.apps)
    if ([a.name isEqualToString:n] || [a.label isEqualToString:n] || [a.key isEqualToString:n]) return a;
  return nil;
}

- (CGRect)iconFrameFor:(ShellApp *)a {
  NSUInteger i = [self.apps indexOfObject:a];
  NSString *k = [NSString stringWithFormat:@"%@#%lu", self.mode == ModeDrawer ? @"drawer" : @"home", i];
  NSValue *v = self.iconFrames[k] ?: self.iconFrames[[NSString stringWithFormat:@"home#%lu", i]];
  if (v) return NSRectToCGRect(v.rectValue);
  return CGRectMake(self.W / 2 - kIcon / 2, self.H / 2 - kIcon / 2, kIcon, kIcon);
}

// Only an icon or a task switch asks for the launcher. An intent or notification supplies its own activity.
// If a bind won the race to start the process, queue the tap on the same connection after the binding.
- (void)present:(ShellApp *)a activate:(BOOL)activate {
  if (a.state == AppStopped) {
    [self launch:a deferred:!activate];
    return;
  }
  ++a.activation;
  BOOL hidden = a.background;
  a.background = NO;
  [self attachDisplay:a];
  if (activate && a.deferred) {
    if (a.state == AppRunning) [self send:a command:@"system activate"];
    else {
      if (!a.waiting) a.waiting = [NSMutableArray array];
      if (![a.waiting.lastObject isEqualToString:@"system activate"]) [a.waiting addObject:@"system activate"];
    }
  } else if (hidden) [self send:a command:@"resume"];
}

// Brings an app to the front: started if it is not running (a warm launch from the standby pool), shown again if it
// is (`resume`, its last frame already on its layer). The layer grows out of the icon, as a launcher's opening does.
- (void)open:(ShellApp *)a {
  [self open:a activate:YES];
}

- (void)open:(ShellApp *)a activate:(BOOL)activate {
  if (!a) return;
  ShellApp *old = self.front;
  if (old && old != a && self.mode == ModeApp) [self background:old animated:NO];
  BOOL fromCard = self.mode == ModeRecents;
  CGRect from = fromCard ? [self recentsCardFrame:a] : [self iconFrameFor:a];
  CGFloat fromRadius = fromCard ? kCardRadius : from.size.width / 2;
  if (fromCard) {
    // The other cards, labels and the dim fade out under the growing card, rather than vanish as it starts.
    CALayer *r = self.recentsLayer, *dim = self.dimLayer;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
      if (self.mode != ModeRecents) {
        [self hideRecents];
        r.opacity = 1;
      }
    }];
    fade(r, 1, 0, 0, 0.15);
    fade(dim, 1, 0, 0, 0.22);
    [CATransaction commit];
  } else {
    [self hideRecents];
  }
  [self hideDrawer:NO];
  [self prepareTask:a];
  a.layer.zPosition = 10;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (a.layer.superlayer != self.rootLayer) [self.rootLayer insertSublayer:a.layer below:self.statusLayer];
  for (ShellApp *o in self.apps)
    if (o != a && o.layer) o.layer.hidden = YES;
  [a.layer removeAllAnimations];
  a.layer.hidden = NO;
  a.layer.opacity = 1;
  a.layer.transform = CATransform3DIdentity;
  [CATransaction commit];
  CGRect full = self.rootLayer.bounds;
  double secs = 0.32;
  morph(a.layer, from, fromRadius, full, 0, secs, emphasized());
  // What grows: from an icon, the icon itself over the app's last frame, fading as the window opens, so the app comes
  // out of the icon that was tapped; from a card, the card's own picture. The icon is a layer of its own above the
  // window, not a sublayer: a sublayer fading inside the window's rounded, masked layer drew the whole window (its
  // IOSurface too) translucent for as long as the fade ran, home showing through the app.
  CALayer *icon = nil;
  if (!fromCard && a.last) {
    icon = [self iconLayer:a size:from.size.width];
    icon.zPosition = 11;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    icon.position = CGPointMake(CGRectGetMidX(full), CGRectGetMidY(full));
    [self.rootLayer insertSublayer:icon below:self.statusLayer];
    [CATransaction commit];
    CABasicAnimation *m = [CABasicAnimation animationWithKeyPath:@"position"];
    m.fromValue = [NSValue valueWithPoint:NSMakePoint(CGRectGetMidX(from), CGRectGetMidY(from))];
    m.toValue = [NSValue valueWithPoint:NSMakePoint(CGRectGetMidX(full), CGRectGetMidY(full))];
    m.duration = secs;
    m.timingFunction = emphasized();
    [icon addAnimation:m forKey:@"follow"];
    fade(icon, 1, 0, 0.04, 0.12);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(secs * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      [icon removeFromSuperlayer];
    });
  }
  // A first launch's splash (the icon on a plain screen) stays centred in the growing window.
  if (a.splash) {
    CGPoint c0 = CGPointMake(from.size.width / 2, from.size.height / 2), c1 = CGPointMake(full.size.width / 2, full.size.height / 2);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    a.splash.position = c1;
    [CATransaction commit];
    CABasicAnimation *m = [CABasicAnimation animationWithKeyPath:@"position"];
    m.fromValue = [NSValue valueWithPoint:NSPointFromCGPoint(c0)];
    m.toValue = [NSValue valueWithPoint:NSPointFromCGPoint(c1)];
    m.duration = secs;
    m.timingFunction = emphasized();
    [a.splash addAnimation:m forKey:@"follow"];
  }
  [self present:a activate:activate];
  [self sampleBars:a force:YES];
  [self updateBars];  // the bars as the app last had them, until the poll below says otherwise
  [self pollBars];
}

// The app goes to the background: `home` (onPause, onStop, onTrimMemory(UI_HIDDEN)); its process stays.
- (void)background:(ShellApp *)a animated:(BOOL)animated {
  if (!a) return;
  if (!a.background) [self backgroundTask:a sendHome:YES];
  CALayer *l = a.layer;
  BOOL fromFinger = self.released;
  CGRect from = fromFinger ? self.releasedFrame : self.rootLayer.bounds;
  CGFloat fromRadius = fromFinger ? self.releasedRadius : 0;
  self.released = NO;
  if (!l) return;
  if (!animated) {
    // At once: with implicit actions the old window showed through the next one's opening every other frame.
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [l removeAllAnimations];
    l.hidden = YES;
    [CATransaction commit];
    return;
  }
  // Into its icon: the window shrinks onto it and fades over the last third, as the launcher's closing does.
  CGRect to = [self iconFrameFor:a];
  double secs = 0.3;
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    if (a.background || self.front != a) l.hidden = YES;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [l removeAllAnimations];
    l.frame = self.rootLayer.bounds;
    l.cornerRadius = 0;
    l.opacity = 1;
    [CATransaction commit];
  }];
  // A card the finger let go of is already moving: the standard curve goes on at its pace. A full window (Back, the
  // home command) starts from rest: with that curve it lost 40% of its size in the first 30 ms, a visible jump.
  morph(l, from, fromRadius, to, to.size.width / 2, secs,
        fromFinger ? standard() : [CAMediaTimingFunction functionWithControlPoints:0.4 :0 :0.2 :1]);
  fade(l, 1, 0, secs * 0.6, secs * 0.4);
  [CATransaction commit];
}

- (void)goHome:(BOOL)animated {
  [self shadeTo:0 animated:animated];
  ShellApp *a = self.mode == ModeApp ? self.front : nil;
  BOOL covered = self.mode == ModeDrawer || self.mode == ModeRecents;
  [self hideRecents];
  [self hideDrawer:animated];
  self.mode = ModeHome;
  [self layoutHome];
  // Home's content was hidden under the drawer or recents: it fades in rather than appear at once.
  if (covered && animated) fade(self.homeItems, 0, 1, 0, 0.2);
  if (a) [self background:a animated:animated];
  [self updateBars];
}

- (void)showDrawer {
  [self shadeTo:0 animated:YES];
  if (self.mode == ModeApp && self.front) [self background:self.front animated:NO];
  [self hideRecents];
  // Up from where the finger left it (a swipe up on home moves it along: drawerDrag), else from below the screen.
  BOOL dragged = (self.mode == ModeHome || self.mode == ModeDrawer) && !self.drawerLayer.hidden;
  CGFloat fromY = dragged ? self.drawerLayer.position.y : self.H / 2 - self.H;
  if (self.mode != ModeDrawer) {
    self.query = @"";
    self.drawerScroll = 0;
  }
  self.mode = ModeDrawer;
  self.sheetPull = 0;
  if (!dragged) [self layoutDrawer];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.drawerLayer.hidden = NO;
  self.drawerLayer.bounds = self.rootLayer.bounds;
  self.drawerLayer.position = CGPointMake(self.W / 2, self.H / 2);
  self.drawerLayer.cornerRadius = 0;
  [CATransaction commit];
  double secs = 0.28 * MAX(0.4, (self.H / 2 - fromY) / self.H);  // what is left of the way, at the same speed
  CABasicAnimation *m = [CABasicAnimation animationWithKeyPath:@"position.y"];
  m.fromValue = @(fromY);
  m.toValue = @(self.H / 2);
  m.duration = secs;
  m.timingFunction = emphasized();
  [self.drawerLayer addAnimation:m forKey:@"slide"];
  CABasicAnimation *c = [CABasicAnimation animationWithKeyPath:@"cornerRadius"];
  c.fromValue = @28;
  c.toValue = @0;
  c.duration = secs;
  [self.drawerLayer addAnimation:c forKey:@"corners"];
  [self homeContent:0 secs:secs];
  [self updateBars];
}

// Home's content behind the drawer, faded by how far up the drawer is (0 hidden, 1 shown): under the sheet's rounded
// top the date and the dock showed at its corners.
- (void)homeContent:(float)shown secs:(double)secs {
  CALayer *h = self.homeItems;
  if (secs > 0) fade(h, h.presentationLayer ? h.presentationLayer.opacity : h.opacity, shown, 0, secs);
  else {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [h removeAnimationForKey:@"fade"];
    h.opacity = shown;
    [CATransaction commit];
  }
}

// A swipe up on home brings the drawer up with the finger (DY: how far up, in points).
- (void)drawerDrag:(CGFloat)dy {
  CGFloat up = MAX(0, MIN(self.H, dy));
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (self.drawerLayer.hidden) {
    self.query = @"";
    self.drawerScroll = 0;
    [self layoutDrawer];
    self.drawerLayer.hidden = NO;
  }
  [self.drawerLayer removeAnimationForKey:@"slide"];
  self.drawerLayer.cornerRadius = 28;
  self.drawerLayer.position = CGPointMake(self.W / 2, self.H / 2 - self.H + up);
  [CATransaction commit];
  [self homeContent:(float)MAX(0, 1 - 1.6 * up / self.H) secs:0];
}

- (void)hideDrawer:(BOOL)animated {
  self.sheetPull = 0;
  if (self.drawerLayer.hidden) return;
  CALayer *d = self.drawerLayer;
  if (!animated) {
    d.hidden = YES;
    [self homeContent:1 secs:0];
    return;
  }
  CGFloat fromY = d.presentationLayer ? d.presentationLayer.position.y : d.position.y, toY = self.H / 2 - self.H;
  double secs = 0.22 * MAX(0.4, (fromY - toY) / self.H);
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    if (self.mode != ModeDrawer) d.hidden = YES;
  }];
  [CATransaction setDisableActions:YES];
  d.cornerRadius = 28;
  d.position = CGPointMake(self.W / 2, toY);
  CABasicAnimation *m = [CABasicAnimation animationWithKeyPath:@"position.y"];
  m.fromValue = @(fromY);
  m.toValue = @(toY);
  m.duration = secs;
  m.timingFunction = standard();
  [d addAnimation:m forKey:@"slide"];
  [CATransaction commit];
  [self homeContent:1 secs:secs];
}

#pragma mark Recents

- (ShellApp *)sharedWorkspaceApp {
  return sharedDesktop && self.apps.count ? self.apps[0] : nil;
}

- (NSArray<SharedTask *> *)visibleSharedTasks {
  NSMutableArray<SharedTask *> *list = [NSMutableArray array];
  for (SharedTask *t in self.sharedTasks)
    if (!t.excluded) [list addObject:t];
  return list;
}

- (BOOL)useSharedTaskRecents {
  ShellApp *ws = [self sharedWorkspaceApp];
  return ws && ws.state != AppStopped && ws.lastUsed && [self visibleSharedTasks].count > 0;
}

- (SharedTask *)sharedTaskWithId:(int)taskId {
  for (SharedTask *t in self.sharedTasks)
    if (t.taskId == taskId) return t;
  return nil;
}

- (NSString *)displayLabelForTask:(SharedTask *)t counts:(NSDictionary<NSString *, NSNumber *> *)pkgCounts {
  NSString *base = t.label.length ? t.label : (t.pkg.length ? t.pkg : [NSString stringWithFormat:@"Task %d", t.taskId]);
  if (pkgCounts[t.pkg].intValue > 1) {
    NSString *suffix = [NSString stringWithFormat:@"#%d", t.taskId];
    if (![base containsString:suffix]) return [NSString stringWithFormat:@"%@ · #%d", base, t.taskId];
  }
  return base;
}

- (BOOL)openSharedTask:(int)taskId {
  ShellApp *ws = [self sharedWorkspaceApp];
  if (!ws || ws.state != AppRunning) return NO;
  [self send:ws command:[NSString stringWithFormat:@"task focus %d", taskId]];
  self.openingTaskId = taskId;
  [self open:ws];
  self.openingTaskId = 0;
  return YES;
}

- (BOOL)closeSharedTask:(int)taskId {
  ShellApp *ws = [self sharedWorkspaceApp];
  if (!ws || ws.state != AppRunning) return NO;
  [self send:ws command:[NSString stringWithFormat:@"task close %d", taskId]];
  NSUInteger idx = [self.sharedTasks indexOfObjectPassingTest:^BOOL(SharedTask *t, NSUInteger i, BOOL *stop) {
    return t.taskId == taskId;
  }];
  if (idx != NSNotFound) [self.sharedTasks removeObjectAtIndex:idx];
  if (self.mode == ModeRecents) {
    NSUInteger remaining = [self visibleSharedTasks].count;
    if (!remaining) {
      [self goHome:YES];
    } else {
      CGFloat cardMax = (CGFloat)(remaining - 1) * [self cardPitch];
      if (self.recentsOffset > cardMax) self.recentsOffset = cardMax;
      [self settleRecents:0];
    }
  }
  return YES;
}

- (NSArray<ShellApp *> *)recentApps {
  NSMutableArray *list = [NSMutableArray array];
  for (ShellApp *a in self.apps)
    if (a.state != AppStopped && a.lastUsed) [list addObject:a];  // (one only started for a bound service: never shown)
  [list sortUsingComparator:^NSComparisonResult(ShellApp *x, ShellApp *y) {
    return x.lastUsed < y.lastUsed ? NSOrderedAscending : x.lastUsed > y.lastUsed ? NSOrderedDescending : NSOrderedSame;
  }];
  return list;  // oldest first: the most recent is the rightmost card
}

// A card is the screen at 0.7 of its size, as a Pixel's overview shows a task; its app's icon sits above it.
- (CGSize)cardSize {
  return CGSizeMake(self.W * 0.7, self.H * 0.7);
}

// From one card to the next along the row.
- (CGFloat)cardPitch {
  return [self cardSize].width + 16;
}

- (CGRect)recentsFrameAtIndex:(NSUInteger)i count:(NSUInteger)count {
  CGSize s = [self cardSize];
  CGFloat y = (self.H - s.height) / 2 + 6;
  if (i == NSNotFound || !count) return CGRectMake((self.W - s.width) / 2, y, s.width, s.height);
  CGFloat x = self.W / 2 - s.width / 2 + ((CGFloat)i - (CGFloat)(count - 1)) * [self cardPitch] + self.recentsOffset;
  return CGRectMake(x, y, s.width, s.height);
}

- (CGRect)recentsCardFrame:(ShellApp *)a {
  if ([self useSharedTaskRecents] && a == [self sharedWorkspaceApp]) {
    NSArray<SharedTask *> *tasks = [self visibleSharedTasks];
    NSUInteger idx = tasks.count - 1;
    if (self.openingTaskId > 0) {
      for (NSUInteger i = 0; i < tasks.count; i++) {
        if (tasks[i].taskId == self.openingTaskId) {
          idx = i;
          break;
        }
      }
    }
    return [self recentsFrameAtIndex:idx count:tasks.count];
  }
  NSArray *list = [self recentApps];
  NSUInteger i = [list indexOfObject:a];
  return [self recentsFrameAtIndex:i count:list.count];
}

// The app whose card is nearest the middle: the one the actions under the cards are for.
- (ShellApp *)centeredRecent {
  NSArray<ShellApp *> *list = [self recentApps];
  if (!list.count) return nil;
  NSInteger i = (NSInteger)list.count - 1 - (NSInteger)lround(self.recentsOffset / [self cardPitch]);
  return list[MAX(0, MIN((NSInteger)list.count - 1, i))];
}

- (SharedTask *)centeredSharedTask {
  NSArray<SharedTask *> *tasks = [self visibleSharedTasks];
  if (!tasks.count) return nil;
  NSInteger i = (NSInteger)tasks.count - 1 - (NSInteger)lround(self.recentsOffset / [self cardPitch]);
  return tasks[MAX(0, MIN((NSInteger)tasks.count - 1, i))];
}

- (NSUInteger)recentsCount {
  return [self useSharedTaskRecents] ? [self visibleSharedTasks].count : [self recentApps].count;
}

- (void)showRecents {
  [self shadeTo:0 animated:YES];
  ShellApp *a = self.mode == ModeApp ? self.front : nil;
  CGRect from = self.released ? self.releasedFrame : self.rootLayer.bounds;
  CGFloat fromRadius = self.released ? self.releasedRadius : 0;
  self.released = NO;
  if (a && !a.background) [self backgroundTask:a sendHome:YES];
  [self hideDrawer:NO];
  [self.recentsSettle invalidate];
  self.mode = ModeRecents;
  self.cardDragKey = nil;
  // The row opens on the app that was in front (after a quick switch that is not the most recent one), else on the
  // most recent.
  NSArray *list = [self recentApps];
  NSUInteger at = a ? [list indexOfObject:a] : NSNotFound;
  self.recentsOffset = at == NSNotFound ? 0 : (CGFloat)(list.count - 1 - at) * [self cardPitch];
  // The backdrop goes on from where a drag from the gesture bar brought it.
  float dimFrom = self.dimLayer.hidden ? 0 : self.dimLayer.opacity;
  self.dimGen++;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [self.dimLayer removeAllAnimations];
  self.dimLayer.hidden = NO;
  self.dimLayer.opacity = 1;
  self.recentsLayer.hidden = NO;
  self.recentsLayer.opacity = 1;
  for (ShellApp *o in self.apps)
    if (o != a && o.layer) {  // the neighbors a gesture showed beside the window: their cards take over
      [o.layer removeAllAnimations];
      o.layer.hidden = YES;
      o.layer.transform = CATransform3DIdentity;
      o.layer.frame = self.rootLayer.bounds;
      o.layer.cornerRadius = 0;
    }
  [CATransaction commit];
  [self homeContentShown:NO];
  // From an app, its window becomes its card: it moves from where it is (the finger's place after a gesture) to the
  // card's, above the cards, which fade in around it; from home, the cards come in from a little larger.
  [self layoutRecents:a == nil];
  if (a) fade(self.dimLayer, dimFrom, 1, 0, 0.2);
  if (a.layer && !a.layer.hidden) {
    CALayer *l = a.layer;
    double secs = 0.3;
    // The app's own card waits under the moving window until it arrives: fading in at its place meanwhile, it showed
    // as a second card beside the moving one.
    NSString *hideKey = a.key;
    if ([self useSharedTaskRecents] && a == [self sharedWorkspaceApp]) {
      SharedTask *focused = [self visibleSharedTasks].lastObject;
      if (focused) hideKey = [NSString stringWithFormat:@"task:%d", focused.taskId];
    }
    CALayer *card = nil;
    for (CALayer *c in self.recentsLayer.sublayers)
      if ([c.name isEqualToString:hideKey]) card = c;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    card.hidden = YES;
    [CATransaction commit];
    fade(self.recentsLayer, 0, 1, 0, secs * 0.7);
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
      [CATransaction begin];
      [CATransaction setDisableActions:YES];
      card.hidden = NO;
      [CATransaction commit];
      if (self.front != a || a.background) l.hidden = YES;
      [CATransaction begin];
      [CATransaction setDisableActions:YES];
      [l removeAllAnimations];
      l.frame = self.rootLayer.bounds;
      l.cornerRadius = 0;
      [CATransaction commit];
    }];
    morph(l, from, fromRadius, [self recentsCardFrame:a], kCardRadius, secs, standard());
    [CATransaction commit];
  }
  [self updateBars];
}

// Recents' backdrop (the blurred wallpaper under a scrim) fades away; a drag from the gesture bar shows it too.
- (void)hideDim {
  CALayer *dim = self.dimLayer;
  if (dim.hidden) return;
  int gen = ++self.dimGen;
  float from = dim.presentationLayer ? dim.presentationLayer.opacity : dim.opacity;
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    if (self.dimGen != gen) return;  // shown again meanwhile
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [dim removeAllAnimations];
    dim.hidden = YES;
    dim.opacity = 1;
    [CATransaction commit];
  }];
  fade(dim, from, 0, 0, 0.18);
  [CATransaction commit];
}

- (void)hideRecents {
  [self.recentsSettle invalidate];
  self.recentsSettle = nil;
  self.cardDragKey = nil;
  [self homeContentShown:YES];
  [self hideDim];
  self.recentsLayer.hidden = YES;
  self.recentsLayer.sublayers = nil;
}

// A rounded button of the theme's raised surface with its text, as recents' "Screenshot" and "Clear all".
- (CALayer *)pill:(NSString *)text glyph:(CGPathRef)path name:(NSString *)name center:(CGPoint)c {
  CGFloat tw = textWidth(text, 14, YES), w = tw + (path ? 62 : 40);
  CALayer *b = [CALayer layer];
  b.frame = CGRectMake(c.x - w / 2, c.y - 20, w, 40);
  b.cornerRadius = 20;
  b.backgroundColor = tContainerHigh().CGColor;
  b.name = name;
  if (path) {
    CAShapeLayer *g = glyph(path, nil, tOnSurface(), 1.8);
    g.frame = CGRectMake(18, 12, 16, 16);
    [b addSublayer:g];
  }
  CATextLayer *t = textLayer(text, 14, tOnSurface(), YES);
  t.alignmentMode = kCAAlignmentLeft;
  t.frame = CGRectMake(path ? 42 : 20, 11, tw + 4, 19);
  [b addSublayer:t];
  return b;
}

// Each running app's card shows its last frame: the surface on its layer, no copy and no new frame from the app.
- (void)layoutRecents:(BOOL)animated {
  CALayer *r = self.recentsLayer;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  r.sublayers = nil;
  if ([self useSharedTaskRecents]) {
    ShellApp *ws = [self sharedWorkspaceApp];
    NSArray<SharedTask *> *tasks = [self visibleSharedTasks];
    NSMutableDictionary<NSString *, NSNumber *> *pkgCounts = [NSMutableDictionary dictionary];
    for (SharedTask *t in tasks) pkgCounts[t.pkg] = @(pkgCounts[t.pkg].intValue + 1);
    for (NSUInteger i = 0; i < tasks.count; i++) {
      SharedTask *t = tasks[i];
      NSString *cardKey = [NSString stringWithFormat:@"task:%d", t.taskId];
      CGRect f = [self recentsFrameAtIndex:i count:tasks.count];
      CGFloat lift = [cardKey isEqualToString:self.cardDragKey] ? self.cardDragDy : 0;
      float alpha = (float)MAX(0.25, 1 - MAX(0, lift) / (self.H * 0.6));
      f.origin.y += lift;
      CALayer *card = [CALayer layer];
      card.frame = f;
      card.cornerRadius = kCardRadius;
      card.masksToBounds = YES;
      card.backgroundColor = tSurface().CGColor;
      card.opacity = alpha;
      if (ws.last) {
        card.contents = (__bridge id)ws.last;
        card.contentsGravity = kCAGravityResizeAspect;
        CGFloat rx = MAX(0, MIN((CGFloat)devW, t.bounds.origin.x));
        CGFloat ry = MAX(0, MIN((CGFloat)devH, t.bounds.origin.y));
        CGFloat rw = MAX(0, MIN((CGFloat)devW - rx, t.bounds.size.width));
        CGFloat rh = MAX(0, MIN((CGFloat)devH - ry, t.bounds.size.height));
        if (rw > 0 && rh > 0 && devW > 0 && devH > 0) {
          CGFloat u = rx / (CGFloat)devW;
          CGFloat v = card.contentsAreFlipped ? (ry / (CGFloat)devH) : (((CGFloat)devH - (ry + rh)) / (CGFloat)devH);
          card.contentsRect = CGRectMake(u, v, rw / (CGFloat)devW, rh / (CGFloat)devH);
        }
      } else {
        CALayer *mark = [self iconLayer:ws size:kIcon];
        mark.position = CGPointMake(f.size.width / 2, f.size.height / 2);
        [card addSublayer:mark];
      }
      card.name = cardKey;
      [r addSublayer:card];

      // Above each card: colored package badge + task label (disambiguated when >1 task shares the package).
      CGFloat badgeSize = 32;
      NSString *badgeSrc = t.label.length ? t.label : (t.pkg ?: @"");
      NSString *initial = badgeSrc.length ? [[badgeSrc substringToIndex:1] uppercaseString] : @"?";
      CALayer *badge = [CALayer layer];
      badge.bounds = CGRectMake(0, 0, badgeSize, badgeSize);
      badge.cornerRadius = badgeSize / 2;
      badge.masksToBounds = YES;
      badge.contentsScale = 2;
      badge.backgroundColor = colorFor(t.pkg ?: @"").CGColor;
      CGFloat bfs = badgeSize * 0.48;
      CATextLayer *bt = textLayer(initial, bfs, NSColor.whiteColor, YES);
      bt.frame = CGRectMake(0, (badgeSize - bfs * 1.25) / 2, badgeSize, bfs * 1.25);
      [badge addSublayer:bt];

      NSString *title = [self displayLabelForTask:t counts:pkgCounts];
      CGFloat maxLabelW = MAX(40, f.size.width - badgeSize - 24);
      CGFloat labelW = MIN(maxLabelW, textWidth(title, 14, YES) + 4);
      CGFloat gap = 8;
      CGFloat totalW = badgeSize + gap + labelW;
      CGFloat startX = CGRectGetMidX(f) - totalW / 2;
      CGFloat headerMidY = CGRectGetMaxY(f) + 12 + badgeSize / 2;
      badge.position = CGPointMake(startX + badgeSize / 2, headerMidY);
      badge.opacity = alpha;
      [r addSublayer:badge];
      CATextLayer *lbl = textLayer(title, 14, tOnSurface(), YES);
      lbl.alignmentMode = kCAAlignmentLeft;
      lbl.frame = CGRectMake(startX + badgeSize + gap, headerMidY - 9.5, labelW, 19);
      lbl.opacity = alpha;
      [r addSublayer:lbl];
    }
    CGRect first = [self recentsFrameAtIndex:0 count:tasks.count];
    [r addSublayer:[self pill:@"Screenshot" glyph:shotPath(16) name:@"#screenshot"
                       center:CGPointMake(self.W / 2, CGRectGetMinY(first) - 16 - 20)]];
    CGFloat w = textWidth(@"Clear all", 14, YES) + 40;
    [r addSublayer:[self pill:@"Clear all" glyph:NULL name:@"#clear"
                       center:CGPointMake(first.origin.x - 24 - w / 2, self.H / 2)]];
  } else {
    NSArray<ShellApp *> *list = [self recentApps];
    if (!list.count) {
      CATextLayer *none = textLayer(@"No recent items", 16, tOnSurface(), NO);
      none.frame = CGRectMake(0, self.H / 2 - 11, self.W, 22);
      [r addSublayer:none];
    }
    for (ShellApp *a in list) {
      CGRect f = [self recentsCardFrame:a];
      // A card a finger is lifting goes up with it and fades as it leaves.
      CGFloat lift = [a.key isEqualToString:self.cardDragKey] ? self.cardDragDy : 0;
      float alpha = (float)MAX(0.25, 1 - MAX(0, lift) / (self.H * 0.6));
      f.origin.y += lift;
      CALayer *card = [CALayer layer];
      card.frame = f;
      card.cornerRadius = kCardRadius;
      card.masksToBounds = YES;
      card.backgroundColor = tSurface().CGColor;
      card.contentsGravity = kCAGravityResizeAspectFill;
      card.opacity = alpha;
      if (a.last) {
        card.contents = (__bridge id)a.last;
      } else {  // no picture yet (still starting): its icon, as its splash shows it
        CALayer *mark = [self iconLayer:a size:kIcon];
        mark.position = CGPointMake(f.size.width / 2, f.size.height / 2);
        [card addSublayer:mark];
      }
      card.name = a.key;
      [r addSublayer:card];
      CALayer *icon = [self iconLayer:a size:40];
      icon.position = CGPointMake(CGRectGetMidX(f), CGRectGetMaxY(f) + 12 + 20);
      icon.opacity = alpha;
      [r addSublayer:icon];
    }
    if (list.count) {
      [r addSublayer:[self pill:@"Screenshot" glyph:shotPath(16) name:@"#screenshot"
                         center:CGPointMake(self.W / 2, CGRectGetMinY([self recentsCardFrame:list[0]]) - 16 - 20)]];
      CGRect first = [self recentsCardFrame:list[0]];
      CGFloat w = textWidth(@"Clear all", 14, YES) + 40;
      [r addSublayer:[self pill:@"Clear all" glyph:NULL name:@"#clear" center:CGPointMake(first.origin.x - 24 - w / 2, self.H / 2)]];
    }
  }
  [CATransaction commit];
  if (animated) {
    CABasicAnimation *in = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    in.fromValue = @1.12;
    in.toValue = @1;
    in.duration = 0.25;
    in.timingFunction = [CAMediaTimingFunction functionWithControlPoints:0.2 :0 :0 :1];
    [r addAnimation:in forKey:@"in"];
    fade(r, 0, 1, 0, 0.18);
    fade(self.dimLayer, 0, 1, 0, 0.18);
  }
}

// How far the row may be scrolled: from the most recent card in the middle to "Clear all" past the oldest.
- (CGFloat)recentsMaxOffset {
  NSUInteger n = [self recentsCount];
  return n ? (CGFloat)(n - 1) * [self cardPitch] + 96 : 0;
}

// The row comes to rest with a card in the middle (or on "Clear all" at its end), eased over a fifth of a second.
- (void)settleRecents:(CGFloat)velocity {
  CGFloat pitch = [self cardPitch], max = [self recentsMaxOffset];
  CGFloat aim = self.recentsOffset + velocity * 140;  // where a flick would carry it
  NSUInteger n = [self recentsCount];
  CGFloat to = aim > max - 60 && n ? max : MAX(0, MIN((CGFloat)(n ? n - 1 : 0), round(aim / pitch))) * pitch;
  CGFloat from = self.recentsOffset;
  [self.recentsSettle invalidate];
  if (fabs(to - from) < 0.5) {
    self.recentsOffset = to;
    [self layoutRecents:NO];
    return;
  }
  double t0 = CACurrentMediaTime(), secs = 0.22;
  self.recentsSettle = [NSTimer timerWithTimeInterval:1.0 / 120 repeats:YES block:^(NSTimer *t) {
    double k = MIN(1, (CACurrentMediaTime() - t0) / secs), e = 1 - pow(1 - k, 3);
    self.recentsOffset = from + (to - from) * e;
    if (self.mode == ModeRecents) [self layoutRecents:NO];
    if (k >= 1 || self.mode != ModeRecents) [t invalidate];
  }];
  [NSRunLoop.mainRunLoop addTimer:self.recentsSettle forMode:NSRunLoopCommonModes];
}

// Recents' "Screenshot": the app's last frame as a PNG in the folder instances save theirs to.
- (void)screenshot:(ShellApp *)a {
  [self screenshot:a crop:CGRectNull];
}

// crop: the part to save, in the device's pixels (one shared-JVM task's window), or CGRectNull for the whole screen.
- (void)screenshot:(ShellApp *)a crop:(CGRect)crop {
  IOSurfaceRef surf = a.last;
  if (!surf) return;
  CardSnapshot *card = a.snapshot;
  size_t w = card ? card.width : IOSurfaceGetWidth(surf);
  size_t h = card ? card.height : IOSurfaceGetHeight(surf);
  size_t row = card ? card.row : IOSurfaceGetBytesPerRow(surf);
  NSData *pixels;
  if (card) {
    pixels = [card.original decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmLZ4 error:nil];
    if (pixels.length != row * h) {
      [self toast:@"Couldn't restore the screenshot"];
      return;
    }
  } else {
    if (IOSurfaceLock(surf, kIOSurfaceLockReadOnly, NULL) != kIOReturnSuccess) return;
    pixels = [NSData dataWithBytesNoCopy:IOSurfaceGetBaseAddress(surf) length:row * h freeWhenDone:NO];
  }
  CGDataProviderRef data = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
  CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGImageRef img = data ? CGImageCreate(w, h, 8, 32, row, rgb, kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst,
                                        data, NULL, false, kCGRenderingIntentDefault) : NULL;
  CGColorSpaceRelease(rgb);
  if (data) CGDataProviderRelease(data);
  if (img && !CGRectIsNull(crop) && devW > 0 && devH > 0) {
    CGFloat sx = w / (CGFloat)devW, sy = h / (CGFloat)devH;
    CGImageRef part = CGImageCreateWithImageInRect(img, CGRectMake(crop.origin.x * sx, crop.origin.y * sy,
                                                                   crop.size.width * sx, crop.size.height * sy));
    CGImageRelease(img);
    img = part;
  }
  if (!img) {
    if (!card) IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL);
    return;
  }
  // STATE/screenshots, beside STATE/cache/shell.
  NSString *dir = [cacheDir.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"screenshots"];
  [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
  NSDateFormatter *df = [NSDateFormatter new];
  df.dateFormat = @"yyyy-MM-dd-HHmmss";
  NSString *path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"apksim-%@.png", [df stringFromDate:[NSDate date]]]];
  CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],
                                                            (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
  BOOL ok = NO;
  if (d) {
    CGImageDestinationAddImage(d, img, NULL);
    ok = CGImageDestinationFinalize(d);
    CFRelease(d);
  }
  CGImageRelease(img);
  if (!card) IOSurfaceUnlock(surf, kIOSurfaceLockReadOnly, NULL);
  fprintf(stderr, "[apksim] shell screenshot %s\n", ok ? path.UTF8String : "failed");
  [self toast:ok ? @"Screenshot saved" : @"Couldn't save the screenshot"];
}

#pragma mark Bars

// The front app's bars: whether its status icons and the gesture handle are dark (a light app bar), and whether it
// went to the background itself (Back on its root activity moves its task back, as Android 12 and later do).
- (void)pollBars {
  ShellApp *a = self.front;
  if (!a || a.state != AppRunning || self.mode != ModeApp) return;
  int port = a.port, gen = a->gen;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSString *r = ctl(port, @"sysbars", 1000);
    if (!r) return;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (a->gen != gen || !a.port) return;
      // A backgrounded instance has no bars to report (both answer light): the app keeps the ones it last had, so
      // reopening it does not show white icons over a light app until the next poll.
      if ([r containsString:@"hidden=none"]) {
        a.darkStatus = [r containsString:@"darkStatus=1"];
        a.darkNav = [r containsString:@"darkNav=1"];
      }
      // An answer within a second of a `resume` may have been read before it (another connection): later polls tell.
      if ([r containsString:@"hidden=home"] && self.front == a && self.mode == ModeApp && !a.background &&
          CACurrentMediaTime() - a.resumedAt > 1.0) {
        [self backgroundTask:a sendHome:NO];  // it went itself: no `home` to send
        ShellApp *caller = a.caller;
        a.caller = nil;
        // Opened by another app's intent: Back out of it returns to that app, as in one task on a device.
        if (caller && caller.state == AppRunning) [self cross:caller from:a back:YES];
        else [self goHome:YES];
      }
      [self updateBars];
    });
  });
}

- (void)tick {
  for (ShellApp *a in self.apps) a.fps = atomic_exchange(&a->frames, 0);
  [self updateBars];
  [self pollBars];
}

#pragma mark Input

// Device pixels of a point in the window (y down, as Android's).
- (CGPoint)device:(CGPoint)p {
  CGFloat s = self.scale;
  return CGPointMake(p.x * s, (self.H - p.y) * s);
}

// Gesture navigation, as a Pixel's: a touch that goes down on the gesture bar is the system's (up: home; up and
// hold: recents; along the bar: the app before or after this one); one that goes down at a side edge goes to the app
// too until it moves inward, when it becomes Back and the app's touch is cancelled (as SystemUI's edge monitor
// takes a touch over), or moves up or down, when it stays the app's.
typedef NS_ENUM(int, Gesture) { GNone, GApp, GNav, GEdge, GBack, GHome, GDrawer, GRecents, GButton, GShadePull, GShade, GHeadsUp, GIcon };
static Gesture gesture;
static CGPoint downAt, lastAt, holdAnchor;
static int64_t downMs, lastMoveMs;
static BOOL edgeRight, edgeInApp;  // the edge a possible Back went down at, and whether the app has that touch
static BOOL listAtTop;             // the drawer's list was at its top when the touch went down: it may pull the sheet
static int shadeAxis;              // a drag on the open shade: 0 not decided, 1 a card sideways, 2 the shade up
static NSDictionary *shadeCard;    // the notification card a sideways drag moves
static CGRect pressFrame;          // the icon a long press picked up, where it was
static BOOL iconMoved;             // the picked-up icon has been dragged (else, let go, it shows its menu)
static int recentsAxis;            // a drag in recents: 0 not decided yet, 1 along the row, 2 a card lifted
static __weak ShellApp *navOlder, *navNewer;  // the apps shown beside the window a finger drags from the bar
static const CGFloat kEdge = 20, kBackTrigger = 44;
// The back gesture's conversation with the app (`backgesture`, one connection per gesture, on a queue of its own so the
// commands keep their order and the main thread never waits) and what the app said Back would do: "home", "activity",
// "app", or nil until it answers. The app it went to, and the window shown behind its preview (the caller's, or none).
static dispatch_queue_t backQ;
static int backFd = -1, backGen;
static NSString *backTarget;
static __weak ShellApp *backApp;
static int64_t backSentMs;
// The last places of the pointer, for its speed when it lifts.
static struct {
  CGPoint p;
  int64_t t;
} trail[8];
static int trailN;

static void track(CGPoint p) {
  trail[trailN++ % 8].p = p;
  trail[(trailN - 1) % 8].t = nowMs();
}

// The pointer's speed over its last 100 ms, in points per ms (zero when it rested before lifting).
static CGPoint speed(void) {
  int64_t now = nowMs();
  int n = MIN(trailN, 8), oldest = -1, newest = (trailN - 1) % 8;
  for (int i = 0; i < n; i++) {
    int k = ((trailN - 1 - i) % 8 + 8) % 8;
    if (now - trail[k].t <= 100) oldest = k;
  }
  if (oldest < 0 || oldest == newest || trail[newest].t - trail[oldest].t < 8) return CGPointZero;
  double dt = (double)(trail[newest].t - trail[oldest].t);
  return CGPointMake((trail[newest].p.x - trail[oldest].p.x) / dt, (trail[newest].p.y - trail[oldest].p.y) / dt);
}

- (void)pointerDown:(CGPoint)p {
  downAt = lastAt = holdAnchor = p;
  downMs = lastMoveMs = nowMs();
  trailN = 0;
  track(p);
  gesture = GNone;
  recentsAxis = 0;
  listAtTop = self.drawerScroll <= 0;
  BOOL bar = !navButtonsMode && p.y < navPt + 4, edge = !navButtonsMode && (p.x < kEdge || p.x > self.W - kEdge);
  if (navButtonsMode && p.y < navPt) {  // the bar's buttons take the touch (navButtonAt), whatever is behind them
    gesture = GButton;
    return;
  }
  // The shade, when it is down, takes every touch; a heads-up notification its own; the status bar is the system's
  // (a pull down from it brings the shade), as SystemUI's windows take them on a device.
  shadeCard = nil;
  shadeAxis = 0;
  [self.pressTimer invalidate];
  if (self.popupLayer) {  // the icon menu takes this touch: an item, or anywhere else closes it
    [self popupTap:p];
    return;
  }
  if (self.shadeShown) {
    gesture = GShade;
    return;
  }
  if (self.headsUpLayer && CGRectContainsPoint(self.headsUpLayer.frame, p)) {
    gesture = GHeadsUp;
    return;
  }
  if (p.y > self.H - barPt - 4) {
    gesture = GShadePull;
    return;
  }
  edgeRight = p.x > self.W / 2;
  switch (self.mode) {
    case ModeApp: {
      if (bar) {
        gesture = GNav;
        [self beginNavDrag];
        break;
      }
      gesture = edge ? GEdge : GApp;
      edgeInApp = YES;
      self.front.lastUsed = nowMs();  // used: it is the most recent app now, whatever a quick switch left
      CGPoint d = [self device:p];
      [self send:self.front command:[NSString stringWithFormat:@"touch down %.1f %.1f", d.x, d.y]];
      break;
    }
    case ModeHome:
      gesture = GHome;
      [self armPress:p prefix:@"home"];
      break;
    case ModeDrawer:
      gesture = edge ? GEdge : GDrawer;
      edgeInApp = NO;
      if (!edge) [self armPress:p prefix:@"drawer"];
      break;
    case ModeRecents:
      [self.recentsSettle invalidate];
      gesture = bar ? GNav : GRecents;
      break;
  }
}

// A layer a gesture moved with a transform, as a plain frame where it is seen: what follows starts there.
- (CGRect)flatten:(CALayer *)l {
  CGFloat scale = l.transform.m11;
  CGRect seen = l.frame;  // the transformed layer's frame is the box it covers on screen
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  l.transform = CATransform3DIdentity;
  l.frame = seen;
  l.cornerRadius = l.cornerRadius * scale;
  [CATransaction commit];
  return seen;
}

// A finger went down on the gesture bar over an app: the apps before and after it in recents wait beside its
// window, as the tasks beside the one a Pixel's gesture drags, and a rest on the way up opens recents.
- (void)beginNavDrag {
  NSArray<ShellApp *> *list = [self recentApps];
  NSUInteger i = self.front ? [list indexOfObject:self.front] : NSNotFound;
  navOlder = i != NSNotFound && i > 0 ? list[i - 1] : nil;
  navNewer = i != NSNotFound && i + 1 < list.count ? list[i + 1] : nil;
  // Behind the window as it shrinks: recents' backdrop coming in, not home's icons (they return when home does).
  self.dimGen++;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [self.dimLayer removeAllAnimations];
  self.dimLayer.hidden = NO;
  self.dimLayer.opacity = 0;
  [CATransaction commit];
  [self homeContent:0 secs:0];
  [self.holdTimer invalidate];
  self.holdTimer = [NSTimer timerWithTimeInterval:0.04 repeats:YES block:^(NSTimer *t) {
    if (gesture != GNav || self.mode != ModeApp) {
      [t invalidate];
      return;
    }
    if (lastAt.y - downAt.y > 70 && nowMs() - lastMoveMs > 160) {
      [t invalidate];
      [self releaseNavDrag];
      [self showRecents];
      gesture = GNone;  // the rest of this touch does nothing
    }
  }];
  [NSRunLoop.mainRunLoop addTimer:self.holdTimer forMode:NSRunLoopCommonModes];
}

// The window follows the finger and shrinks to about a recents card, staying whole on screen (it rises by a third
// of the finger's way), with its neighbors a card's gap to its sides.
- (void)navDragTo:(CGPoint)p {
  CALayer *l = self.front.layer;
  if (!l) return;
  CGFloat dx = p.x - downAt.x, dy = MAX(0, p.y - downAt.y), W = self.W;
  CGFloat t = MIN(1, dy / (self.H * 0.3)), more = MAX(0, MIN(1, (dy - self.H * 0.3) / (self.H * 0.5)));
  CGFloat scale = 1 - 0.3 * (1 - (1 - t) * (1 - t)) - 0.12 * more;
  CATransform3D m = CATransform3DScale(CATransform3DMakeTranslation(dx, dy * 0.35, 0), scale, scale, 1);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  l.transform = m;
  l.cornerRadius = kCardRadius * MIN(1, t * 3) / scale;
  self.dimLayer.opacity = (float)MIN(1, t * 1.5);
  if (self.barsOverDim != (t > 0.3)) {
    self.barsOverDim = t > 0.3;
    [self updateBars];
  }
  for (int side = -1; side <= 1; side += 2) {
    ShellApp *o = side < 0 ? navOlder : navNewer;
    if (!o.layer || o == self.front) continue;
    CALayer *n = o.layer;
    if (n.superlayer != self.rootLayer) [self.rootLayer insertSublayer:n below:self.statusLayer];
    [n removeAllAnimations];
    n.transform = CATransform3DIdentity;  // (a frame set under a transform would change the layer's size)
    n.frame = self.rootLayer.bounds;
    n.zPosition = 9;
    n.opacity = 1;
    n.hidden = NO;
    n.cornerRadius = kCardRadius / scale;
    n.transform = CATransform3DScale(CATransform3DMakeTranslation(dx + side * (W * scale + 16), dy * 0.35, 0), scale, scale, 1);
  }
  [CATransaction commit];
}

// The finger left the window it dragged: its place and its neighbors' become plain frames.
- (void)releaseNavDrag {
  [self.holdTimer invalidate];
  self.holdTimer = nil;
  self.barsOverDim = NO;
  CALayer *l = self.mode == ModeApp ? self.front.layer : nil;
  if (!l) return;
  self.releasedFrame = [self flatten:l];
  self.releasedRadius = l.cornerRadius;
  self.released = YES;
  for (ShellApp *o in @[ navOlder ?: self.front, navNewer ?: self.front ])
    if (o != self.front && o.layer && !o.layer.hidden) [self flatten:o.layer];
}

// The neighbors of a dragged window leave to their sides (all but the one a quick switch brings in).
- (void)putAwayNeighbors:(ShellApp *)except {
  CGRect full = self.rootLayer.bounds;
  for (int side = -1; side <= 1; side += 2) {
    ShellApp *o = side < 0 ? navOlder : navNewer;
    CALayer *l = o.layer;
    if (!o || o == except || o == self.front || !l || l.hidden) continue;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
      if (self.front == o && self.mode == ModeApp) return;  // opened meanwhile
      [CATransaction begin];
      [CATransaction setDisableActions:YES];
      [l removeAllAnimations];
      l.hidden = YES;
      l.frame = self.rootLayer.bounds;
      l.cornerRadius = 0;
      [CATransaction commit];
    }];
    morph(l, l.frame, l.cornerRadius, CGRectOffset(full, side * (full.size.width + 16), 0), 0, 0.25, standard());
    [CATransaction commit];
  }
  navOlder = navNewer = nil;
}

// A swipe along the gesture bar: the app before (or after) this one in recents slides in as this one slides out.
// Recents keeps its order until the new app is touched or has stayed a while, so a swipe the other way comes back.
- (void)quickSwitchTo:(ShellApp *)to older:(BOOL)older {
  ShellApp *from = self.front;
  CALayer *in = to.layer, *out = from.layer;
  if (!in || !out || to == from) {
    [self open:to];
    return;
  }
  CGRect full = self.rootLayer.bounds;
  CGFloat away = (older ? 1 : -1) * (full.size.width + 16);
  CGRect outFrom = self.released ? self.releasedFrame : full;
  CGFloat outRadius = self.released ? self.releasedRadius : 0;
  self.released = NO;
  CGRect inFrom = in.hidden ? CGRectOffset(full, -away, 0) : in.frame;
  CGFloat inRadius = in.hidden ? 0 : in.cornerRadius;
  [self putAwayNeighbors:to];
  if (!from.background) [self backgroundTask:from sendHome:YES];
  self.front = to;
  self.mode = ModeApp;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (in.superlayer != self.rootLayer) [self.rootLayer insertSublayer:in below:self.statusLayer];
  [in removeAllAnimations];
  in.hidden = NO;
  in.opacity = 1;
  in.transform = CATransform3DIdentity;
  in.zPosition = 10;
  out.zPosition = 9;
  [CATransaction commit];
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    if (self.front == from && self.mode == ModeApp) return;  // switched back meanwhile
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [out removeAllAnimations];
    out.hidden = YES;
    out.frame = self.rootLayer.bounds;
    out.cornerRadius = 0;
    out.zPosition = 10;
    [CATransaction commit];
  }];
  morph(in, inFrom, inRadius, full, 0, 0.3, standard());
  morph(out, outFrom, outRadius, CGRectOffset(full, away, 0), 0, 0.3, standard());
  [CATransaction commit];
  [self present:to activate:YES];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (self.front == to && self.mode == ModeApp) to.lastUsed = nowMs();
  });
  [self sampleBars:to force:YES];
  [self updateBars];
  [self pollBars];
}

// The back gesture's arrow under the finger: out of the edge as the finger goes in, in the accent color once
// letting go would go back.
- (void)backArrowAt:(CGPoint)p inward:(CGFloat)inward {
  CGFloat k = MAX(0, MIN(1, inward / kBackTrigger));
  BOOL armed = inward >= kBackTrigger;
  CGFloat out = 4 + 24 * k + MIN(16, MAX(0, inward - kBackTrigger) * 0.12);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CALayer *b = self.backLayer;
  [b removeAllAnimations];
  if (b.hidden) {
    CGPathRef path = chevronPath(38, !edgeRight);
    self.backArrow.path = path;
    CGPathRelease(path);
    b.hidden = NO;
  }
  b.position = CGPointMake(edgeRight ? self.W - out : out, MAX(70, MIN(self.H - 70, p.y)));
  b.opacity = (float)MIN(1, 0.25 + k);
  b.transform = CATransform3DMakeScale(0.72 + 0.28 * k, 0.72 + 0.28 * k, 1);
  b.backgroundColor = (armed ? tPrimary() : tContainerHigh()).CGColor;
  self.backArrow.strokeColor = (armed ? tOnPrimary() : tOnSurface()).CGColor;
  [CATransaction commit];
}

#pragma mark Predictive back

// A back swipe over an app: the app is told (`backgesture start`, Host.backGesture) and answers where Back goes. Its own
// predictive animations get the swipe's progress; for Back that leaves the app, the shell shows Android's
// back-to-home preview: the window shrinks under the finger with home (or the app that opened this one) behind it.
- (void)backGestureStart:(CGPoint)p {
  ShellApp *a = self.front;
  if (!a || a.state != AppRunning || a.background) return;
  int gen = ++backGen;
  backTarget = nil;
  backApp = a;
  backSentMs = 0;
  int port = a.port;
  CGPoint d = [self device:p];
  NSString *cmd = [NSString stringWithFormat:@"backgesture start %.0f %.0f %@", d.x, d.y, edgeRight ? @"right" : @"left"];
  if (!backQ) backQ = dispatch_queue_create("apksim back gesture", DISPATCH_QUEUE_SERIAL);
  dispatch_async(backQ, ^{
    if (backFd >= 0) close(backFd);
    backFd = ctlOpen(port, 1000);
    NSString *r = ctlLine(backFd, cmd);
    NSString *target = [r containsString:@"target=home"] ? @"home" : [r containsString:@"target=activity"] ? @"activity" : @"app";
    dispatch_async(dispatch_get_main_queue(), ^{
      if (gen == backGen && gesture == GBack) {
        backTarget = target;
        [self backGestureAt:lastAt inward:edgeRight ? downAt.x - lastAt.x : lastAt.x - downAt.x];
      }
    });
  });
}

// A line for the gesture's connection, in order after the ones before it; its answer is read and dropped.
static void backSend(NSString *cmd) {
  if (!backQ) return;
  dispatch_async(backQ, ^{
    if (backFd >= 0) ctlLine(backFd, cmd);
  });
}

// How far the swipe has gone, 0 to 1, as the system's back gesture counts it: linear over a third of the screen.
- (CGFloat)backProgress:(CGFloat)inward {
  return MAX(0, MIN(1, inward / (self.W * 0.35)));
}

- (void)backGestureAt:(CGPoint)p inward:(CGFloat)inward {
  ShellApp *a = backApp;
  if (!a || a != self.front) return;
  CGFloat k = [self backProgress:inward];
  int64_t now = nowMs();
  if (now - backSentMs >= 8) {  // the app's frames come at 120 Hz at most
    backSentMs = now;
    CGPoint d = [self device:p];
    backSend([NSString stringWithFormat:@"backgesture progress %.0f %.0f %.3f", d.x, d.y, k]);
  }
  if (![backTarget isEqualToString:@"home"] || !a.layer) return;
  // Back to home (or to the app that opened this one): the window shrinks to 0.88 of its size and drifts towards the
  // finger's side and with its height, its corners rounding, home or that app showing around it.
  ShellApp *caller = a.caller.state == AppRunning ? a.caller : nil;
  CALayer *behind = caller.layer;
  CGFloat scale = 1 - 0.12 * k, W = self.W;
  CGFloat tx = (edgeRight ? -1 : 1) * (W * 0.04 * k), ty = MAX(-40, MIN(40, (p.y - downAt.y) * 0.12));
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  [a.layer removeAllAnimations];
  a.layer.transform = CATransform3DScale(CATransform3DMakeTranslation(tx, ty, 0), scale, scale, 1);
  a.layer.cornerRadius = 32 * MIN(1, k * 4) / scale;
  if (behind) {
    if (behind.superlayer != self.rootLayer) [self.rootLayer insertSublayer:behind below:self.statusLayer];
    [behind removeAllAnimations];
    behind.transform = CATransform3DIdentity;
    behind.frame = self.rootLayer.bounds;
    behind.cornerRadius = 0;
    behind.opacity = 1;
    behind.zPosition = 9;
    behind.hidden = NO;
  } else if (self.homeItems.opacity < 1) {
    [self.homeItems removeAnimationForKey:@"fade"];
    self.homeItems.opacity = 1;
  }
  [CATransaction commit];
  if (!caller && self.barsOverHome != (k > 0.1)) {
    self.barsOverHome = k > 0.1;
    [self updateBars];
  }
}

// The finger lifted: Back (`backgesture commit`) or not (`cancel`). Back that leaves the app goes on from the preview:
// the window shrinks into its icon, or slides off over the app that opened it; the app itself moves its task back.
- (void)backGestureEnd:(BOOL)go {
  ShellApp *a = backApp;
  backApp = nil;
  backGen++;
  NSString *target = backTarget;
  backTarget = nil;
  if (self.barsOverHome) {
    self.barsOverHome = NO;
    [self updateBars];
  }
  backSend(go ? @"backgesture commit" : @"backgesture cancel");
  dispatch_async(backQ, ^{
    if (backFd >= 0) close(backFd);
    backFd = -1;
  });
  if (!a || a != self.front || self.mode != ModeApp) return;
  ShellApp *caller = a.caller.state == AppRunning ? a.caller : nil;
  CALayer *l = a.layer;
  BOOL previewed = [target isEqualToString:@"home"] && l && !CATransform3DIsIdentity(l.transform);
  if (!go) {
    if (previewed) {  // back to full screen; the window behind goes once it is covered
      CGRect seen = [self flatten:l];
      [CATransaction begin];
      [CATransaction setCompletionBlock:^{
        if (caller.layer && self.front != caller) caller.layer.hidden = YES;
      }];
      morph(l, seen, l.cornerRadius, self.rootLayer.bounds, 0, 0.25, standard());
      [CATransaction commit];
    }
    return;
  }
  if (![target isEqualToString:@"home"]) {
    // The app handles Back (or shows an activity under this one): a later poll sees it if its task moved back anyway.
    for (int ms = 40; ms <= 640; ms *= 2)
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self pollBars];
      });
    return;
  }
  // The app moves its task back itself (Activity.onBackPressed on its last activity): no `home` to send. The window goes
  // at once; if the app's task has not moved back within a second (it handled Back after all), it comes back.
  [self backgroundTask:a sendHome:NO];
  a.caller = nil;
  int port = a.port;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSString *r = nil;
    for (int i = 0; i < 8 && ![r containsString:@"hidden=home"]; i++) {
      if (i) usleep(100000);
      r = ctl(port, @"sysbars", 1000);
    }
    if (!r || [r containsString:@"hidden=home"]) return;
    dispatch_async(dispatch_get_main_queue(), ^{
      if (a.port != port || !a.lastUsed || !a.background || (self.mode == ModeApp && self.front != a && self.front != caller)) return;
      if (self.mode != ModeHome && !(self.mode == ModeApp && self.front == caller)) return;
      a.background = NO;  // never left: shown again without a `resume`, which it does not need
      [self open:a];
    });
  });
  if (l) {
    self.releasedFrame = [self flatten:l];
    self.releasedRadius = l.cornerRadius;
    self.released = YES;
  }
  if (caller) {
    self.front = caller;
    caller.lastUsed = nowMs();
    caller.layer.zPosition = 10;
    CGRect from = self.releasedFrame, to = CGRectInset(CGRectOffset(from, (edgeRight ? -1 : 1) * self.W * 0.25, 0),
                                                        from.size.width * 0.1, from.size.height * 0.1);
    self.released = NO;
    l.zPosition = 11;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
      if (self.front == a) return;
      [CATransaction begin];
      [CATransaction setDisableActions:YES];
      [l removeAllAnimations];
      l.hidden = YES;
      l.frame = self.rootLayer.bounds;
      l.cornerRadius = 0;
      l.opacity = 1;
      l.zPosition = 10;
      [CATransaction commit];
    }];
    morph(l, from, self.releasedRadius, to, 40, 0.22, standard());
    fade(l, 1, 0, 0, 0.2);
    [CATransaction commit];
    [self present:caller activate:NO];
    [self sampleBars:caller force:YES];
    [self updateBars];
    [self pollBars];
  } else {
    [self goHome:YES];
  }
}

- (void)hideBackArrow {
  CALayer *b = self.backLayer;
  if (b.hidden) return;
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    if (gesture != GBack) b.hidden = YES;
  }];
  fade(b, b.opacity, 0, 0, 0.12);
  [CATransaction commit];
}

- (void)pointerMove:(CGPoint)p {
  if (hypot(p.x - holdAnchor.x, p.y - holdAnchor.y) > 6) {  // (a slow drag is not a rest)
    lastMoveMs = nowMs();
    holdAnchor = p;
  }
  CGFloat stepX = p.x - lastAt.x, stepY = p.y - lastAt.y;
  lastAt = p;
  track(p);
  CGFloat dx = p.x - downAt.x, dy = p.y - downAt.y;
  CGFloat inward = edgeRight ? -dx : dx;
  if (gesture == GEdge) {
    if (inward > 10 && inward > fabs(dy)) {
      gesture = GBack;
      if (edgeInApp) {
        CGPoint d = [self device:p];
        [self send:self.front command:[NSString stringWithFormat:@"touch cancel %.1f %.1f", d.x, d.y]];
        [self backGestureStart:p];
      }
    } else if (fabs(dy) > 10) {
      gesture = edgeInApp ? GApp : GDrawer;  // up or down along the edge: a scroll
    }
  }
  if (gesture == GHome && dy < -12 && fabs(dy) > fabs(dx)) gesture = GShadePull;  // down on home: the shade
  switch (gesture) {
    case GIcon:
      if (!iconMoved && hypot(dx, dy) < 10) break;
      iconMoved = YES;
      [self dragIconTo:CGPointMake(CGRectGetMidX(pressFrame) + dx, CGRectGetMidY(pressFrame) + dy)];
      break;
    case GShadePull:
      [self shadeTo:MAX(0, MIN(1, -dy / (self.H * 0.45))) animated:NO];
      break;
    case GShade:
      [self shadeDrag:p dx:dx dy:dy];
      break;
    case GHeadsUp:
      if (dy > 0) [self headsUpOffset:dy];
      break;
    case GApp:
    case GEdge:
      if (edgeInApp) {
        CGPoint d = [self device:p];
        [self send:self.front command:[NSString stringWithFormat:@"touch move %.1f %.1f", d.x, d.y]];
      }
      break;
    case GBack:
      [self backArrowAt:p inward:inward];
      [self backGestureAt:p inward:inward];
      break;
    case GNav:
      if (self.mode == ModeApp) [self navDragTo:p];
      break;
    case GHome:
      if (dy > 8) [self drawerDrag:dy - 8];
      break;
    case GDrawer:
      if (hypot(dx, dy) < 8 && self.sheetPull <= 0) break;
      // Down from the top of the list pulls the sheet down with the finger; anything else scrolls the list.
      if (self.sheetPull > 0 || (listAtTop && self.drawerScroll <= 0 && stepY < 0)) {
        self.sheetPull = MAX(0, self.sheetPull - stepY);
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [self.drawerLayer removeAnimationForKey:@"slide"];
        self.drawerLayer.cornerRadius = 28;
        self.drawerLayer.position = CGPointMake(self.W / 2, self.H / 2 - self.sheetPull);
        [CATransaction commit];
        [self homeContent:(float)MAX(0, 1 - 1.6 * (self.H - self.sheetPull) / self.H) secs:0];
      } else if (self.drawerMax > 0) {
        self.drawerScroll = MAX(0, self.drawerScroll + stepY);
        [self layoutDrawer];
      }
      break;
    case GRecents:
      if (!recentsAxis && hypot(dx, dy) > 8) {
        recentsAxis = fabs(dx) >= fabs(dy) ? 1 : 2;
        if (recentsAxis == 2) {
          for (CALayer *l in self.recentsLayer.sublayers)
            if (CGRectContainsPoint(l.frame, downAt) && ([l.name hasPrefix:@"task:"] || [self appNamed:l.name]))
              self.cardDragKey = l.name;
        }
      }
      if (recentsAxis == 1) {
        self.recentsOffset = MAX(-60, MIN([self recentsMaxOffset] + 60, self.recentsOffset + stepX));
        [self layoutRecents:NO];
      } else if (recentsAxis == 2 && self.cardDragKey) {
        self.cardDragDy = MAX(-20, dy);  // up with the finger; down only a little
        [self layoutRecents:NO];
      }
      break;
    case GButton:
    case GNone: break;
  }
}

- (void)pointerUp:(CGPoint)p {
  CGFloat dx = p.x - downAt.x, dy = p.y - downAt.y;
  BOOL tap = hypot(dx, dy) < 8;
  int64_t held = nowMs() - lastMoveMs;
  CGPoint v = speed();
  Gesture g = gesture;
  gesture = GNone;
  [self.pressTimer invalidate];
  switch (g) {
    case GIcon:
      if (iconMoved) {
        [self dropIconAt:CGPointMake(CGRectGetMidX(pressFrame) + dx, CGRectGetMidY(pressFrame) + dy)];
      } else {  // a long press let go where it was: the icon goes back and its menu shows
        ShellApp *a = self.dragApp;
        BOOL drawer = self.dragFromDrawer;
        [self dropIconAt:CGPointMake(CGRectGetMidX(pressFrame), CGRectGetMidY(pressFrame))];
        if (drawer) [self showDrawer];
        [self showPopupFor:a at:pressFrame fromDrawer:drawer];
      }
      break;
    case GShadePull:
      if (tap) break;
      [self shadeTo:(self.shadeAmount > 0.33 && v.y < 0.4) || v.y < -0.5 ? 1 : 0 animated:YES];
      break;
    case GShade:
      [self shadeUp:p dx:dx dy:dy tap:tap speed:v];
      break;
    case GHeadsUp:
      if (tap) [self openNote:self.headsUpNote of:self.headsUpApp];
      else if (dy > 24 || v.y > 0.4) [self hideHeadsUp:YES];
      else if (dy < -24) {
        [self hideHeadsUp:NO];
        [self shadeTo:1 animated:YES];
      } else [self headsUpOffset:0];
      break;
    case GApp:
    case GEdge:
      if (edgeInApp) {
        CGPoint d = [self device:p];
        [self send:self.front command:[NSString stringWithFormat:@"touch up %.1f %.1f", d.x, d.y]];
      } else if (tap) {
        [self tapIcon:downAt prefix:@"drawer"];
      }
      break;
    case GBack: {
      [self hideBackArrow];
      // Back when the arrow was armed, or flung inward; a finger that came back towards the edge cancels.
      CGFloat in = edgeRight ? -dx : dx, vin = edgeRight ? -v.x : v.x;
      BOOL go = (in >= kBackTrigger && vin > -0.3) || (in > 16 && vin > 0.6);
      if (backApp) [self backGestureEnd:go];
      else if (go) [self back];
      break;
    }
    case GNav: {
      if (self.mode == ModeRecents) {
        if (dy > 40) [self goHome:YES];
        break;
      }
      if (self.mode != ModeApp) {  // the app went meanwhile (it ended, its task moved back, a command): tidy up
        [self.holdTimer invalidate];
        self.barsOverDim = NO;
        [self putAwayNeighbors:nil];
        if (self.mode != ModeRecents) [self hideDim];
        break;
      }
      CALayer *l = self.front.layer;
      [self releaseNavDrag];
      // Along the bar (or a flick that way): the app on that side; up and a rest: recents; up: home.
      BOOL sideways = (fabs(dx) > 50 && dy < 70) || (fabs(v.x) > 0.4 && fabs(v.x) > fabs(v.y) * 1.5 && fabs(dx) > 24 && dy < 140);
      ShellApp *to = dx > 0 ? navOlder : navNewer;
      if (sideways && to) {
        [self quickSwitchTo:to older:dx > 0];
        [self hideDim];
      } else if (!sideways && dy > 60 && held > 250) {
        [self showRecents];
      } else if (!sideways && (dy > 60 || (dy > 16 && v.y > 0.5))) {
        [self putAwayNeighbors:nil];
        [self goHome:YES];
      } else {  // not far enough: the window settles back
        [self putAwayNeighbors:nil];
        [self hideDim];
        [self updateBars];
        if (self.released && l) morph(l, self.releasedFrame, self.releasedRadius, self.rootLayer.bounds, 0, 0.25, standard());
      }
      self.released = NO;
      break;
    }
    case GHome:
      if (dy > 70 || (dy > 16 && v.y > 0.5)) [self showDrawer];
      else if (!self.drawerLayer.hidden) [self hideDrawer:YES];  // not far enough: it goes back down
      else if (tap) [self tapIcon:downAt prefix:@"home"];
      break;
    case GDrawer:
      if (tap) [self tapIcon:downAt prefix:@"drawer"];
      else if (self.sheetPull > 90 || (self.sheetPull > 10 && v.y < -0.5)) [self goHome:YES];
      else if (self.sheetPull > 0) [self showDrawer];  // not far enough: it goes back up
      break;
    case GRecents:
      [self recentsUp:p dy:dy tap:tap speed:v];
      break;
    case GButton:
      if (p.y < navPt * 2) [self navButton:[self navButtonAt:downAt] up:[self navButtonAt:p]];
      break;
    case GNone: break;
  }
}

// Which of the three buttons a point is on: 0 Back, 1 Home, 2 Recents, -1 none (each 0.2 of the width, centred at
// 0.3, 0.5 and 0.7 of it, as SystemUI lays them out).
- (int)navButtonAt:(CGPoint)p {
  CGFloat f = p.x / self.W;
  return f < 0.2 || f > 0.8 ? -1 : f < 0.4 ? 0 : f < 0.6 ? 1 : 2;
}

// A press of a navigation button (it went down on DOWN and lifted on UP: only a press that stays on it counts).
- (void)navButton:(int)down up:(int)up {
  if (down < 0 || down != up) return;
  CAShapeLayer *k = self.navButtons[down];
  // The press's ripple: a disc that grows and fades behind the button.
  CALayer *ripple = [CALayer layer];
  ripple.bounds = CGRectMake(0, 0, 40, 40);
  ripple.cornerRadius = 20;
  ripple.position = k.position;
  ripple.backgroundColor = [k.strokeColor ? [NSColor colorWithCGColor:k.strokeColor] : NSColor.whiteColor colorWithAlphaComponent:0.25].CGColor;
  [self.navLayer insertSublayer:ripple atIndex:0];
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    [ripple removeFromSuperlayer];
  }];
  CABasicAnimation *g = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
  g.fromValue = @0.5;
  g.toValue = @1.1;
  g.duration = 0.3;
  [ripple addAnimation:g forKey:@"grow"];
  fade(ripple, 1, 0, 0.05, 0.25);
  [CATransaction commit];
  if (down == 0) {
    [self back];
  } else if (down == 1) {
    [self goHome:YES];
  } else {
    // Recents; a second press within a third of a second switches to the previous app, as a Pixel's does. In recents,
    // it opens the app in the middle.
    int64_t now = nowMs();
    BOOL twice = now - self.lastRecentsTap < 330;
    self.lastRecentsTap = now;
    if (self.mode == ModeRecents) {
      if ([self useSharedTaskRecents]) {
        NSArray<SharedTask *> *tasks = [self visibleSharedTasks];
        SharedTask *t = [self centeredSharedTask];
        if (twice && tasks.count > 1) t = tasks[tasks.count - 2];
        if (t) [self openSharedTask:t.taskId];
      } else {
        ShellApp *a = [self centeredRecent];
        if (twice) {
          NSArray<ShellApp *> *list = [self recentApps];
          if (list.count > 1) a = list[list.count - 2];
        }
        if (a) [self open:a];
      }
    } else {
      [self showRecents];
    }
  }
}

// Gestures or three buttons, for the shell and every app it runs (`bars nav`), as Settings > System navigation does.
- (void)useNavButtons:(BOOL)buttons {
  if (buttons == navButtonsMode) return;
  navButtonsMode = buttons;
  navPt = buttons ? 48 : 24;
  for (ShellApp *a in self.apps)
    if (a.state == AppRunning) [self send:a command:buttons ? @"bars nav buttons" : @"bars nav gesture"];
  [self layout];
}

- (void)tapIcon:(CGPoint)p prefix:(NSString *)prefix {
  NSValue *search = self.iconFrames[@"search"];
  if ([prefix isEqualToString:@"home"] && search && NSPointInRect(NSPointFromCGPoint(p), search.rectValue)) {
    [self showDrawer];
    return;
  }
  for (NSString *k in self.iconFrames) {
    if (![k hasPrefix:[prefix stringByAppendingString:@"#"]]) continue;
    NSRect r = NSInsetRect(self.iconFrames[k].rectValue, -14, -14);
    if (NSPointInRect(NSPointFromCGPoint(p), r)) {
      [self open:self.apps[[k substringFromIndex:prefix.length + 1].integerValue]];
      return;
    }
  }
}

- (void)recentsUp:(CGPoint)p dy:(CGFloat)dy tap:(BOOL)tap speed:(CGPoint)v {
  if (recentsAxis == 2) {
    NSString *dragKey = self.cardDragKey;
    self.cardDragKey = nil;
    self.cardDragDy = 0;
    int taskId = taskIdFromCardName(dragKey);
    if (taskId > 0) {
      if (dy > 90 || (dy > 24 && v.y > 0.5)) {
        [self closeSharedTask:taskId];
      } else if (dy < -60) {
        [self openSharedTask:taskId];
      } else {
        [self layoutRecents:NO];
      }
      return;
    }
    ShellApp *a = dragKey ? [self appNamed:dragKey] : nil;
    if (a && (dy > 90 || (dy > 24 && v.y > 0.5))) {
      // A card swiped up: the app's process ends, as a device's recents does. Its card goes at once.
      a.lastUsed = 0;
      [self closeApp:a];
      if (![self recentApps].count) [self goHome:YES];
      else [self settleRecents:0];
    } else if (a && dy < -60) {
      [self open:a];  // pulled down: opened
    } else {
      [self layoutRecents:NO];
    }
    return;
  }
  if (!tap) {
    [self settleRecents:v.x];
    return;
  }
  for (CALayer *l in self.recentsLayer.sublayers) {
    if (!l.name || !CGRectContainsPoint(l.frame, downAt)) continue;
    if ([l.name isEqualToString:@"#clear"]) {
      for (ShellApp *a in [self recentApps]) {
        a.lastUsed = 0;
        [self closeApp:a];
      }
      [self goHome:YES];
    } else if ([l.name isEqualToString:@"#screenshot"]) {
      SharedTask *task = [self useSharedTaskRecents] ? [self centeredSharedTask] : nil;
      [self screenshot:[self centeredRecent] crop:task ? task.bounds : CGRectNull];
    } else {
      int taskId = taskIdFromCardName(l.name);
      if (taskId > 0) {
        [self openSharedTask:taskId];
        return;
      }
      ShellApp *a = [self appNamed:l.name];
      if (!a) continue;
      [self open:a];
    }
    return;
  }
  [self goHome:YES];  // outside the cards
}

// A trackpad's scroll or a mouse's wheel outside an app: up on home opens the drawer, the drawer's list scrolls and
// closes from its top, recents' row moves. DX and DY are points as NSEvent's scrollingDelta has them (DY below zero:
// further down the content). FRESH says a new scroll began (a trackpad's fingers went down), MOMENTUM that this is
// the coasting after they lifted.
//
// Only a scroll that began with the list at its top closes the drawer, and only one of its own: a scroll that brought
// the list back to the top went on into closing it, and so did a trackpad's momentum, or a scroll over the window
// meant for another one (the drawer was seen to close under a scroll in the list). Momentum never opens or closes.
- (void)scrollDx:(CGFloat)dx dy:(CGFloat)dy fresh:(BOOL)fresh momentum:(BOOL)momentum {
  static CGFloat acc;
  static BOOL atTopAtStart, used;
  static int64_t last;
  int64_t now = nowMs();
  // A mouse wheel has no phases: a pause of a third of a second starts a new scroll.
  if (fresh || (!momentum && now - last > 330)) {
    acc = 0;
    used = NO;
    atTopAtStart = self.drawerScroll <= 0;
  }
  last = now;
  switch (self.mode) {
    case ModeHome:
      if (momentum || used) break;
      acc -= dy;
      if (acc > 40) {
        used = YES;  // the rest of this scroll lands in the drawer's list, not in closing it
        atTopAtStart = NO;
        [self showDrawer];
      }
      break;
    case ModeDrawer:
      if (self.drawerScroll > 0 || (dy < 0 && self.drawerMax > 0)) {
        self.drawerScroll = MAX(0, self.drawerScroll - dy);
        acc = 0;
        atTopAtStart = NO;  // the list moved: the rest of this scroll does not close the drawer
        [self layoutDrawer];
      } else if (!momentum && !used && atTopAtStart && dy > 0) {
        acc += dy;
        if (acc > 60) {
          used = YES;
          [self goHome:YES];
        }
      }
      break;
    case ModeRecents:
      [self.recentsSettle invalidate];
      self.recentsOffset = MAX(-60, MIN([self recentsMaxOffset] + 60, self.recentsOffset + (dx ?: dy)));
      [self layoutRecents:NO];
      [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(settleRecentsAtRest) object:nil];
      [self performSelector:@selector(settleRecentsAtRest) withObject:nil afterDelay:0.12 inModes:@[ NSRunLoopCommonModes ]];
      break;
    case ModeApp: break;
  }
}

- (void)settleRecentsAtRest {
  if (self.mode == ModeRecents && gesture != GRecents) [self settleRecents:0];
}

- (void)back {
  if (self.shadeShown) {
    [self shadeTo:0 animated:YES];
    return;
  }
  if (self.mode == ModeApp && self.front) {
    [self send:self.front command:@"back"];
    // Back on its root activity sends its task back: a poll sees it and shows home. The app takes its back a few ms
    // to tens of ms: polls soon after it, not one 350 ms later, which the home animation then waited for.
    for (int ms = 40; ms <= 640; ms *= 2)
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        [self pollBars];
      });
  } else if (self.mode == ModeDrawer || self.mode == ModeRecents) {
    [self goHome:YES];
  }
}

- (void)typeText:(NSString *)s {
  if (self.mode == ModeDrawer) {
    self.query = [self.query stringByAppendingString:s];
    [self layoutDrawer];
    return;
  }
  if (self.mode != ModeApp || !self.front) return;
  NSString *b64 = [[s dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
  [self send:self.front command:[@"type64 " stringByAppendingString:b64]];
}

- (void)key:(NSString *)name {
  if (self.mode == ModeDrawer && [name isEqualToString:@"DEL"]) {
    if (self.query.length) self.query = [self.query substringToIndex:self.query.length - 1];
    [self layoutDrawer];
    return;
  }
  if (self.mode == ModeDrawer && [name isEqualToString:@"ENTER"]) {
    NSArray *list = [self drawerApps];
    if (list.count) [self open:list[0]];
    return;
  }
  if (self.mode == ModeApp && self.front) [self send:self.front command:[@"key " stringByAppendingString:name]];
}

#pragma mark Notifications

// A notification's key for a control line: base64 (a key holds its tag, which may have spaces).
static NSString *noteKey(NSDictionary *n) {
  return [@"b64:" stringByAppendingString:[[n[@"key"] dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0]];
}

// An app said its notifications changed (`[apksim] system: notifications`, after `notifications watch`): read them.
- (void)fetchNotes:(ShellApp *)a {
  int port = a.port;
  if (!port) return;
  // Fetches run side by side: only the newest one's answer is applied (an older one finishing late would bring back
  // a notification that has gone).
  int fetch = ++a->noteFetches;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSString *r = ctl(port, @"notifications shell", 3000);
    NSData *json = r.length ? [[NSData alloc] initWithBase64EncodedString:r options:0] : nil;
    NSArray *list = json ? [NSJSONSerialization JSONObjectWithData:json options:0 error:nil] : nil;
    if (![list isKindOfClass:NSArray.class]) return;
    NSMutableArray *notes = [NSMutableArray array];
    for (NSDictionary *n in list) {
      if (![n isKindOfClass:NSDictionary.class]) continue;
      NSMutableDictionary *m = [n mutableCopy];
      NSData *png = [n[@"icon"] isKindOfClass:NSString.class] ? [[NSData alloc] initWithBase64EncodedString:n[@"icon"] options:0] : nil;
      NSImage *img = png ? [[NSImage alloc] initWithData:png] : nil;
      if (img) m[@"image"] = img;
      [m removeObjectForKey:@"icon"];
      [notes addObject:m];
    }
    [notes sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) {
      return [y[@"when"] compare:x[@"when"]];
    }];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (a.port != port || a->noteFetches != fetch) return;
      NSMutableSet *old = [NSMutableSet set];
      for (NSDictionary *n in a.notes) [old addObject:[NSString stringWithFormat:@"%@@%@", n[@"key"], n[@"when"]]];
      a.notes = notes;
      // A new one that asks for attention pops up over the screen, unless Do Not Disturb is on or the shade is down.
      for (NSDictionary *n in notes) {  // newest first: the newest new one that asks for it
        if ([old containsObject:[NSString stringWithFormat:@"%@@%@", n[@"key"], n[@"when"]]]) continue;
        if ([n[@"headsUp"] boolValue] && !self.qsDnd && !self.shadeShown) {
          [self showHeadsUp:n of:a];
          break;
        }
      }
      if (self.headsUpNote && self.headsUpApp == a) {  // gone (opened, cancelled by the app): its banner goes too
        BOOL still = NO;
        for (NSDictionary *n in notes) still |= [n[@"key"] isEqual:self.headsUpNote[@"key"]];
        if (!still) [self hideHeadsUp:NO];
      }
      [self notesChanged];
    });
  });
}

// Every app's notifications, newest first, each with its app: {note, app}.
- (NSArray<NSArray *> *)allNotes {
  NSMutableArray *all = [NSMutableArray array];
  for (ShellApp *a in self.apps)
    if (a.state == AppRunning)
      for (NSDictionary *n in a.notes) [all addObject:@[ n, a ]];
  [all sortUsingComparator:^NSComparisonResult(NSArray *x, NSArray *y) {
    return [y[0][@"when"] compare:x[0][@"when"]];
  }];
  return all;
}

- (void)notesChanged {
  [self updateBars];
  if (self.shadeShown) [self layoutShade];
}

// "now", "5m", "2h", or the date, as a notification's header shows its time.
static NSString *noteAge(NSNumber *when) {
  double secs = [NSDate date].timeIntervalSince1970 - when.doubleValue / 1000;
  if (secs < 60) return @"now";
  if (secs < 3600) return [NSString stringWithFormat:@"%dm", (int)(secs / 60)];
  if (secs < 86400) return [NSString stringWithFormat:@"%dh", (int)(secs / 3600)];
  NSDateFormatter *f = [NSDateFormatter new];
  [f setLocalizedDateFormatFromTemplate:@"MMMd"];
  return [f stringFromDate:[NSDate dateWithTimeIntervalSince1970:when.doubleValue / 1000]];
}

// An image used as a mask over a color: a status bar icon (white on transparent) in any color.
static CALayer *tinted(NSImage *img, CGRect frame, NSColor *color) {
  CALayer *l = [CALayer layer];
  l.frame = frame;
  l.backgroundColor = color.CGColor;
  CALayer *mask = [CALayer layer];
  mask.frame = l.bounds;
  mask.contents = img;
  mask.contentsGravity = kCAGravityResizeAspect;
  l.mask = mask;
  return l;
}

// A notification as a card of the given width: the small icon in a disc of its color, the app's name and its age, the
// title, the text (two lines at most), a progress bar, its actions. Its height is the layer's.
- (CALayer *)noteCard:(NSDictionary *)n of:(ShellApp *)a width:(CGFloat)w {
  CGFloat pad = 16, left = 64, textW = w - left - pad;
  NSString *text = [n[@"text"] length] ? n[@"text"] : n[@"bigText"] ?: @"";
  NSFont *f14 = uiFont(14, NO);
  CGFloat textH = MIN(2 * 19, ceil([text boundingRectWithSize:NSMakeSize(textW, 1000) options:NSStringDrawingUsesLineFragmentOrigin
                                                   attributes:@{NSFontAttributeName : f14}].size.height));
  if (!text.length) textH = 0;
  BOOL progress = n[@"progress"] != nil;
  NSArray *actions = [n[@"actions"] isKindOfClass:NSArray.class] ? n[@"actions"] : @[];
  CGFloat h = pad + 18 + 4 + 20 + (textH ? textH + 2 : 0) + (progress ? 14 : 0) + (actions.count ? 40 : 0) + pad;
  CALayer *c = [CALayer layer];
  c.bounds = CGRectMake(0, 0, w, h);
  c.cornerRadius = 22;
  c.backgroundColor = tContainer().CGColor;
  CGFloat y = h - pad;  // top down
  // The icon: the app's color or the theme's accent, the small icon in white on it.
  NSInteger argb = [n[@"color"] integerValue];
  NSColor *disc = argb && ((argb >> 24) & 255)
      ? [NSColor colorWithSRGBRed:((argb >> 16) & 255) / 255.0 green:((argb >> 8) & 255) / 255.0 blue:(argb & 255) / 255.0 alpha:1]
      : tPrimary();
  CALayer *dot = [CALayer layer];
  dot.frame = CGRectMake(pad, y - 36, 36, 36);
  dot.cornerRadius = 18;
  dot.backgroundColor = disc.CGColor;
  [c addSublayer:dot];
  if (n[@"image"]) [dot addSublayer:tinted(n[@"image"], CGRectMake(9, 9, 18, 18), argb ? NSColor.whiteColor : tOnPrimary())];
  NSString *head = [NSString stringWithFormat:@"%@ · %@", a.label ?: a.name, noteAge(n[@"when"])];
  if ([n[@"subText"] length]) head = [NSString stringWithFormat:@"%@ · %@ · %@", a.label ?: a.name, n[@"subText"], noteAge(n[@"when"])];
  CATextLayer *hl = textLayer(head, 12, tOnVariant(), NO);
  hl.alignmentMode = kCAAlignmentLeft;
  hl.frame = CGRectMake(left, y - 16, textW, 16);
  [c addSublayer:hl];
  y -= 22;
  CATextLayer *tl = textLayer(n[@"title"], 15, tOnSurface(), YES);
  tl.alignmentMode = kCAAlignmentLeft;
  tl.frame = CGRectMake(left, y - 20, textW, 20);
  [c addSublayer:tl];
  y -= 20;
  if (textH) {
    CATextLayer *bl = textLayer(text, 14, tOnVariant(), NO);
    bl.alignmentMode = kCAAlignmentLeft;
    bl.wrapped = YES;
    bl.frame = CGRectMake(left, y - textH - 2, textW, textH + 2);
    [c addSublayer:bl];
    y -= textH + 2;
  }
  if (progress) {
    double k = [n[@"progress"] doubleValue];
    CALayer *track = [CALayer layer];
    track.frame = CGRectMake(left, y - 10, textW, 4);
    track.cornerRadius = 2;
    track.backgroundColor = tContainerHigh().CGColor;
    CALayer *fill = [CALayer layer];
    fill.frame = CGRectMake(0, 0, k < 0 ? textW * 0.3 : textW * MAX(0, MIN(1, k)), 4);
    fill.cornerRadius = 2;
    fill.backgroundColor = tPrimary().CGColor;
    [track addSublayer:fill];
    [c addSublayer:track];
    y -= 14;
  }
  CGFloat x = left;
  for (NSUInteger i = 0; i < actions.count; i++) {
    NSString *t = [actions[i] description];
    CGFloat tw = textWidth(t, 14, YES);
    CATextLayer *al = textLayer(t, 14, tPrimary(), YES);
    al.frame = CGRectMake(x, y - 30, tw + 4, 19);
    al.name = [NSString stringWithFormat:@"action %lu", (unsigned long)i + 1];
    [c addSublayer:al];
    x += tw + 24;
  }
  return c;
}

// A notification opened (tapped in the shade or as a heads-up): its app comes to the front and gets the tap.
- (void)openNote:(NSDictionary *)n of:(ShellApp *)a {
  if (!n || !a) return;
  [self hideHeadsUp:NO];
  [self shadeTo:0 animated:YES];
  if (a.state != AppRunning) return;
  // Only a local activity asks to come forward. A broadcast tap must not create a launcher task.
  [self send:a command:[@"notifications open " stringByAppendingString:noteKey(n)]];
}

#pragma mark Heads-up

- (void)showHeadsUp:(NSDictionary *)n of:(ShellApp *)a {
  [self hideHeadsUp:NO];
  CGFloat w = self.W - 16;
  CALayer *card = [self noteCard:n of:a width:w];
  card.cornerRadius = 24;
  card.backgroundColor = tContainerHigh().CGColor;
  card.shadowOpacity = 0.3;
  card.shadowRadius = 10;
  card.shadowOffset = CGSizeMake(0, -3);
  card.zPosition = 160;
  CGFloat h = card.bounds.size.height;
  card.frame = CGRectMake(8, self.H - barPt - 6 - h, w, h);
  [self.rootLayer addSublayer:card];
  self.headsUpLayer = card;
  self.headsUpNote = n;
  self.headsUpApp = a;
  CABasicAnimation *in = [CABasicAnimation animationWithKeyPath:@"position.y"];
  in.fromValue = @(card.position.y + h + barPt + 20);
  in.toValue = @(card.position.y);
  in.duration = 0.35;
  in.timingFunction = emphasized();
  [card addAnimation:in forKey:@"in"];
  [self armHeadsUpHide];
}

// The banner goes after five seconds, or five seconds after a finger that held it lets go.
- (void)armHeadsUpHide {
  int gen = ++self.headsUpGen;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
    if (self.headsUpGen != gen) return;
    if (gesture == GHeadsUp) [self armHeadsUpHide];
    else [self hideHeadsUp:YES];
  });
}

// The banner follows a finger pushing it up (DY in points, up positive); 0 puts it back.
- (void)headsUpOffset:(CGFloat)dy {
  CALayer *l = self.headsUpLayer;
  if (!l) return;
  [CATransaction begin];
  [CATransaction setDisableActions:dy > 0];
  l.transform = CATransform3DMakeTranslation(0, MAX(0, dy), 0);
  [CATransaction commit];
}

- (void)hideHeadsUp:(BOOL)animated {
  CALayer *l = self.headsUpLayer;
  self.headsUpLayer = nil;
  self.headsUpNote = nil;
  self.headsUpGen++;
  if (!l) return;
  if (!animated) {
    [l removeFromSuperlayer];
    return;
  }
  [CATransaction begin];
  [CATransaction setCompletionBlock:^{
    [l removeFromSuperlayer];
  }];
  CABasicAnimation *out = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
  out.fromValue = @(l.transform.m42);
  out.toValue = @(l.bounds.size.height + barPt + 20);
  out.duration = 0.25;
  out.timingFunction = standard();
  out.fillMode = kCAFillModeForwards;
  out.removedOnCompletion = NO;
  [l addAnimation:out forKey:@"out"];
  [CATransaction commit];
}

#pragma mark The shade and quick settings

// Quick settings' tiles: their names, labels and whether each is on.
- (NSArray<NSString *> *)tiles {
  return @[ @"wifi", @"bluetooth", @"data", @"airplane", @"dark", @"dnd" ];
}
- (NSString *)tileLabel:(NSString *)t {
  return @{@"wifi" : @"Internet", @"bluetooth" : @"Bluetooth", @"data" : @"Mobile data", @"airplane" : @"Airplane mode",
           @"dark" : @"Dark theme", @"dnd" : @"Do Not Disturb"}[t];
}
- (BOOL)tileOn:(NSString *)t {
  if ([t isEqualToString:@"wifi"]) return self.qsWifi;
  if ([t isEqualToString:@"bluetooth"]) return self.qsBluetooth;
  if ([t isEqualToString:@"data"]) return self.qsData;
  if ([t isEqualToString:@"airplane"]) return self.qsAirplane;
  if ([t isEqualToString:@"dark"]) return themeSpec.dark;
  return self.qsDnd;
}

// A tile's glyph, S points square (y up).
static CALayer *tileGlyph(NSString *t, CGFloat s, NSColor *c) {
  CALayer *g = [CALayer layer];
  g.bounds = CGRectMake(0, 0, s, s);
  if ([t isEqualToString:@"wifi"]) {
    CAShapeLayer *l = glyph(wifiPath(s, s * 0.78), c, nil, 0);
    l.frame = CGRectMake(0, s * 0.08, s, s * 0.78);
    [g addSublayer:l];
  } else if ([t isEqualToString:@"data"]) {
    CAShapeLayer *l = glyph(signalPath(s * 0.8, s * 0.8), c, nil, 0);
    l.frame = CGRectMake(s * 0.1, s * 0.1, s * 0.8, s * 0.8);
    [g addSublayer:l];
  } else if ([t isEqualToString:@"bluetooth"]) {
    CGMutablePathRef p = CGPathCreateMutable();
    CGFloat pts[6][2] = {{0.28, 0.3}, {0.7, 0.68}, {0.5, 0.88}, {0.5, 0.12}, {0.7, 0.32}, {0.28, 0.7}};
    CGPathMoveToPoint(p, NULL, pts[0][0] * s, pts[0][1] * s);
    for (int i = 1; i < 6; i++) CGPathAddLineToPoint(p, NULL, pts[i][0] * s, pts[i][1] * s);
    CAShapeLayer *l = glyph(p, nil, c, s * 0.09);
    l.frame = g.bounds;
    [g addSublayer:l];
  } else if ([t isEqualToString:@"airplane"]) {
    CGMutablePathRef p = CGPathCreateMutable();
    CGFloat pts[][2] = {{0.5, 0.95}, {0.57, 0.62}, {0.93, 0.42}, {0.93, 0.33}, {0.57, 0.45}, {0.57, 0.2}, {0.68, 0.1},
                        {0.68, 0.04}, {0.5, 0.09}, {0.32, 0.04}, {0.32, 0.1}, {0.43, 0.2}, {0.43, 0.45}, {0.07, 0.33},
                        {0.07, 0.42}, {0.43, 0.62}};
    CGPathMoveToPoint(p, NULL, pts[0][0] * s, pts[0][1] * s);
    for (int i = 1; i < 16; i++) CGPathAddLineToPoint(p, NULL, pts[i][0] * s, pts[i][1] * s);
    CGPathCloseSubpath(p);
    CAShapeLayer *l = glyph(p, c, nil, 0);
    l.frame = g.bounds;
    [g addSublayer:l];
  } else if ([t isEqualToString:@"dark"]) {
    CGMutablePathRef ring = CGPathCreateMutable();
    CGPathAddEllipseInRect(ring, NULL, CGRectMake(s * 0.14, s * 0.14, s * 0.72, s * 0.72));
    CAShapeLayer *l = glyph(ring, nil, c, s * 0.08);
    l.frame = g.bounds;
    [g addSublayer:l];
    CGMutablePathRef half = CGPathCreateMutable();
    CGPathMoveToPoint(half, NULL, s * 0.5, s * 0.14);
    CGPathAddArc(half, NULL, s * 0.5, s * 0.5, s * 0.36, -M_PI / 2, M_PI / 2, false);
    CGPathCloseSubpath(half);
    CAShapeLayer *f = glyph(half, c, nil, 0);
    f.frame = g.bounds;
    [g addSublayer:f];
  } else {  // Do Not Disturb: a disc with a bar through it
    CGMutablePathRef p = CGPathCreateMutable();
    CGPathAddEllipseInRect(p, NULL, CGRectMake(s * 0.1, s * 0.1, s * 0.8, s * 0.8));
    CGPathAddRect(p, NULL, CGRectMake(s * 0.27, s * 0.44, s * 0.46, s * 0.12));
    CAShapeLayer *l = glyph(p, c, nil, 0);
    l.fillRule = kCAFillRuleEvenOdd;
    l.frame = g.bounds;
    [g addSublayer:l];
  }
  return g;
}

// The shade down by AMOUNT (0 up, 1 down), at once or settling there.
- (void)shadeTo:(CGFloat)amount animated:(BOOL)animated {
  if (amount > 0 && !self.shadeLayer) {
    [self hideHeadsUp:NO];
    CALayer *l = [CALayer layer];
    l.frame = self.rootLayer.bounds;
    l.zPosition = 90;  // over the apps, home and recents; under the status bar
    self.shadeScrim = [CALayer layer];
    self.shadeScrim.frame = l.bounds;
    [l addSublayer:self.shadeScrim];
    self.shadePanel = [CALayer layer];
    self.shadePanel.frame = l.bounds;
    [l addSublayer:self.shadePanel];
    [self.rootLayer addSublayer:l];
    self.shadeLayer = l;
    self.shadeShown = YES;
    [self layoutShade];
    [self updateBars];
  }
  CALayer *l = self.shadeLayer;
  if (!l) return;
  CGFloat from = self.shadeAmount;
  self.shadeAmount = amount;
  CGFloat H = self.H;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CALayer *panel = self.shadePanel, *scrim = self.shadeScrim;
  [panel removeAllAnimations];
  [scrim removeAllAnimations];
  panel.transform = CATransform3DMakeTranslation(0, (1 - amount) * H * 0.6, 0);
  panel.opacity = (float)MIN(1, amount * 1.6);
  scrim.opacity = (float)amount;
  [CATransaction commit];
  if (animated) {
    double secs = 0.3 * MAX(0.35, fabs(amount - from));
    CABasicAnimation *m = [CABasicAnimation animationWithKeyPath:@"transform.translation.y"];
    m.fromValue = @((1 - from) * H * 0.6);
    m.toValue = @((1 - amount) * H * 0.6);
    m.duration = secs;
    m.timingFunction = amount > from ? emphasized() : standard();
    [panel addAnimation:m forKey:@"slide"];
    fade(panel, (float)MIN(1, from * 1.6), (float)MIN(1, amount * 1.6), 0, secs);
    fade(scrim, (float)from, (float)amount, 0, secs);
  }
  if (amount <= 0) {
    self.shadeShown = NO;
    self.shadeLayer = nil;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
      [l removeFromSuperlayer];
    }];
    if (!animated) [l removeFromSuperlayer];
    else fade(l, 1, 1, 0, 0.3 * MAX(0.35, from));  // (kept until the panel has gone)
    [CATransaction commit];
    [self updateBars];
  }
}

// The shade's content, top down under the status bar: the time and date, quick settings' tiles, the notifications
// and "Clear all". What is where goes into shadeHits for touches.
- (void)layoutShade {
  CALayer *panel = self.shadePanel;
  if (!panel) return;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.shadeScrim.backgroundColor = tSurface().CGColor;
  panel.sublayers = nil;
  self.shadeHits = [NSMutableArray array];
  CGFloat W = self.W, H = self.H, y = H - barPt - 12;
  CATextLayer *clock = textLayer(clockText(), 40, tOnSurface(), NO);
  clock.alignmentMode = kCAAlignmentLeft;
  clock.frame = CGRectMake(24, y - 48, 200, 50);
  [panel addSublayer:clock];
  NSDateFormatter *df = [NSDateFormatter new];
  [df setLocalizedDateFormatFromTemplate:@"EEEMMMd"];
  CATextLayer *date = textLayer([df stringFromDate:[NSDate date]], 14, tOnVariant(), NO);
  date.alignmentMode = kCAAlignmentLeft;
  date.frame = CGRectMake(26, y - 70, 200, 18);
  [panel addSublayer:date];
  y -= 88;
  // Tiles: two columns of pills, the glyph in a circle and the label and state beside it.
  CGFloat tw = (W - 32 - 8) / 2, th = 64;
  NSArray *tiles = [self tiles];
  for (NSUInteger i = 0; i < tiles.count; i++) {
    NSString *t = tiles[i];
    BOOL on = [self tileOn:t];
    CGRect f = CGRectMake(16 + (i % 2) * (tw + 8), y - th - (i / 2) * (th + 8), tw, th);
    CALayer *tile = [CALayer layer];
    tile.frame = f;
    tile.cornerRadius = th / 2;
    tile.backgroundColor = (on ? tPrimary() : tContainerHigh()).CGColor;
    NSColor *fg = on ? tOnPrimary() : tOnSurface();
    CALayer *g = tileGlyph(t, 22, fg);
    g.position = CGPointMake(32, th / 2);
    [tile addSublayer:g];
    CATextLayer *name = textLayer([self tileLabel:t], 14, fg, YES);
    name.alignmentMode = kCAAlignmentLeft;
    name.frame = CGRectMake(56, th / 2 + 1, tw - 64, 19);
    [tile addSublayer:name];
    CATextLayer *state = textLayer(on ? @"On" : @"Off", 12, [fg colorWithAlphaComponent:0.8], NO);
    state.alignmentMode = kCAAlignmentLeft;
    state.frame = CGRectMake(56, th / 2 - 17, tw - 64, 16);
    [tile addSublayer:state];
    [panel addSublayer:tile];
    [self.shadeHits addObject:@{@"rect" : [NSValue valueWithRect:NSRectFromCGRect(f)], @"tile" : t}];
  }
  y -= ((tiles.count + 1) / 2) * (th + 8) + 16;
  // Notifications, newest first, as many as fit above the gesture bar; then "Clear all".
  NSArray<NSArray *> *all = [self allNotes];
  CGFloat bottom = navPt + 64;
  NSUInteger shown = 0;
  BOOL clearable = NO;
  for (NSArray *pair in all) {
    CALayer *card = [self noteCard:pair[0] of:pair[1] width:W - 32];
    CGFloat h = card.bounds.size.height;
    if (y - h < bottom) break;
    card.frame = CGRectMake(16, y - h, W - 32, h);
    card.name = pair[0][@"key"];
    [panel addSublayer:card];
    [self.shadeHits addObject:@{@"rect" : [NSValue valueWithRect:NSRectFromCGRect(card.frame)], @"note" : pair[0], @"app" : pair[1],
                                @"layer" : card}];
    y -= h + 6;
    shown++;
    clearable |= ![pair[0][@"ongoing"] boolValue];
  }
  for (NSArray *pair in all) clearable |= ![pair[0][@"ongoing"] boolValue];
  if (!all.count) {
    CATextLayer *none = textLayer(@"No notifications", 15, tOnVariant(), NO);
    none.frame = CGRectMake(0, y - 40, W, 20);
    [panel addSublayer:none];
  } else {
    if (shown < all.count) {
      CATextLayer *more = textLayer([NSString stringWithFormat:@"%lu more", (unsigned long)(all.count - shown)], 13, tOnVariant(), NO);
      more.alignmentMode = kCAAlignmentLeft;
      more.frame = CGRectMake(28, y - 34, 120, 18);
      [panel addSublayer:more];
    }
    if (clearable) {
      CALayer *clear = [self pill:@"Clear all" glyph:NULL name:@"#clearnotes" center:CGPointMake(W - 16 - (textWidth(@"Clear all", 14, YES) + 40) / 2, y - 26)];
      [panel addSublayer:clear];
      [self.shadeHits addObject:@{@"rect" : [NSValue valueWithRect:NSRectFromCGRect(clear.frame)], @"clear" : @YES}];
    }
  }
  [CATransaction commit];
}

- (NSDictionary *)shadeHitAt:(CGPoint)p {
  for (NSDictionary *h in self.shadeHits)
    if (NSPointInRect(NSPointFromCGPoint(p), [h[@"rect"] rectValue])) return h;
  return nil;
}

// A finger on the open shade: up closes it with the finger; sideways on a notification moves the card.
- (void)shadeDrag:(CGPoint)p dx:(CGFloat)dx dy:(CGFloat)dy {
  if (!shadeAxis && hypot(dx, dy) > 8) {
    NSDictionary *h = [self shadeHitAt:downAt];
    if (fabs(dx) > fabs(dy) && h[@"note"]) {
      shadeAxis = 1;
      shadeCard = h;
    } else {
      shadeAxis = 2;
    }
  }
  if (shadeAxis == 1) {
    CALayer *card = shadeCard[@"layer"];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    card.transform = CATransform3DMakeTranslation(dx, 0, 0);
    card.opacity = (float)MAX(0.2, 1 - fabs(dx) / self.W);
    [CATransaction commit];
  } else if (shadeAxis == 2) {
    [self shadeTo:MAX(0.02, MIN(1, 1 - dy / (self.H * 0.45))) animated:NO];
  }
}

- (void)shadeUp:(CGPoint)p dx:(CGFloat)dx dy:(CGFloat)dy tap:(BOOL)tap speed:(CGPoint)v {
  if (shadeAxis == 1) {
    NSDictionary *h = shadeCard;
    CALayer *card = h[@"layer"];
    BOOL away = (fabs(dx) > self.W * 0.35 || fabs(v.x) > 0.6) && ![h[@"note"][@"ongoing"] boolValue];
    if (away) {
      [CATransaction begin];
      [CATransaction setAnimationDuration:0.18];
      card.transform = CATransform3DMakeTranslation(dx > 0 ? self.W : -self.W, 0, 0);
      card.opacity = 0;
      [CATransaction commit];
      [self dismissNote:h[@"note"] of:h[@"app"]];
    } else {
      [CATransaction begin];
      [CATransaction setAnimationDuration:0.2];
      card.transform = CATransform3DIdentity;
      card.opacity = 1;
      [CATransaction commit];
    }
    shadeCard = nil;
    return;
  }
  if (shadeAxis == 2) {
    [self shadeTo:dy > self.H * 0.12 || v.y > 0.5 ? 0 : 1 animated:YES];
    return;
  }
  if (!tap) return;
  NSDictionary *h = [self shadeHitAt:p];
  if (h[@"tile"]) {
    [self toggleTile:h[@"tile"]];
  } else if (h[@"note"]) {
    CALayer *card = h[@"layer"];
    CGPoint in = [card convertPoint:p fromLayer:self.shadePanel];
    for (CALayer *s in card.sublayers)
      if ([s.name hasPrefix:@"action "] && CGRectContainsPoint(CGRectInset(s.frame, -8, -10), in)) {
        ShellApp *a = h[@"app"];
        NSString *cmd = [NSString stringWithFormat:@"notifications action %@ %@", noteKey(h[@"note"]), [s.name substringFromIndex:7]];
        int port = a.port;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
          ctl(port, cmd, 3000);
        });
        return;
      }
    [self openNote:h[@"note"] of:h[@"app"]];
  } else if (h[@"clear"]) {
    for (NSArray *pair in [self allNotes])
      if (![pair[0][@"ongoing"] boolValue]) [self dismissNote:pair[0] of:pair[1]];
    [self shadeTo:0 animated:YES];
  } else if (p.y < self.H * 0.5) {
    [self shadeTo:0 animated:YES];  // a tap below the content closes it
  }
}

- (void)dismissNote:(NSDictionary *)n of:(ShellApp *)a {
  NSString *cmd = [@"notifications dismiss " stringByAppendingString:noteKey(n)];
  int port = a.port;
  NSMutableArray *left = [a.notes mutableCopy];
  [left removeObject:n];
  a.notes = left;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    ctl(port, cmd, 3000);
  });
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    [self notesChanged];
  });
}

// Every running app gets the device's state from the tiles (as each new one does at launch: launchOptions).
- (void)tellApps:(NSString *)cmd {
  for (ShellApp *a in self.apps)
    if (a.state == AppRunning) [self send:a command:cmd];
}

- (void)toggleTile:(NSString *)t {
  [self setTile:t on:![self tileOn:t]];
}

- (void)setTile:(NSString *)t on:(BOOL)on {
  if ([t isEqualToString:@"wifi"]) {
    self.qsWifi = on;
    if (on) self.qsAirplane = NO;
    [self tellApps:on ? @"network wifi on" : @"network wifi off"];
  } else if ([t isEqualToString:@"data"]) {
    self.qsData = on;
    if (on) self.qsAirplane = NO;
    [self tellApps:on ? @"network cellular on" : @"network cellular off"];
  } else if ([t isEqualToString:@"bluetooth"]) {
    self.qsBluetooth = on;
    [self tellApps:on ? @"bluetooth on" : @"bluetooth off"];
  } else if ([t isEqualToString:@"airplane"]) {
    if (on == self.qsAirplane) return;
    if (on) {  // every radio off, as they were kept for when it ends
      self.qsWasWifi = self.qsWifi, self.qsWasData = self.qsData, self.qsWasBluetooth = self.qsBluetooth;
      [self setTile:@"wifi" on:NO];
      [self setTile:@"data" on:NO];
      [self setTile:@"bluetooth" on:NO];
      self.qsAirplane = YES;
    } else {
      self.qsAirplane = NO;
      [self setTile:@"wifi" on:self.qsWasWifi];
      [self setTile:@"data" on:self.qsWasData];
      [self setTile:@"bluetooth" on:self.qsWasBluetooth];
    }
  } else if ([t isEqualToString:@"dark"]) {
    themeChoice = on ? 2 : 1;
    [self tellApps:on ? @"appearance dark" : @"appearance light"];
    [self applyTheme];
  } else if ([t isEqualToString:@"dnd"]) {
    self.qsDnd = on;
    if (on) [self hideHeadsUp:YES];
  }
  [self updateBars];
  if (self.shadeShown) [self layoutShade];
}

// What a new instance starts with, so it matches the tiles (and the theme) from its first frame.
- (NSArray<NSString *> *)launchOptions {
  return @[ @"--appearance", themeSpec.dark ? @"dark" : @"light", @"--wifi", self.qsWifi ? @"on" : @"off", @"--cellular",
            self.qsData ? @"on" : @"off", @"--bluetooth", self.qsBluetooth ? @"on" : @"off" ];
}

#pragma mark Weather

// The weather line under home's date, as a Pixel's At a Glance shows it: an icon and the temperature, in the Mac's
// unit. From MET Norway's free forecast (api.met.no, which asks only that clients name themselves), for the place
// --weather LAT,LON names, else the principal city of the Mac's time zone (/usr/share/zoneinfo/zone.tab): nothing
// about the Mac or its apps is sent. Read at most every 30 minutes and cached in STATE/cache/shell/weather.plist, so
// a restart does not ask again; `--weather off` turns it off. No line while there is no answer (offline).
- (BOOL)weatherPlace:(double *)lat lon:(double *)lon {
  if ([weatherOption isEqualToString:@"off"]) return NO;
  if (weatherOption.length) {
    NSArray *p = [weatherOption componentsSeparatedByString:@","];
    if (p.count != 2) return NO;
    *lat = [p[0] doubleValue], *lon = [p[1] doubleValue];
    return YES;
  }
  NSString *zone = NSTimeZone.localTimeZone.name;
  NSString *tab = [NSString stringWithContentsOfFile:@"/usr/share/zoneinfo/zone.tab" encoding:NSUTF8StringEncoding error:nil];
  for (NSString *line in [tab componentsSeparatedByString:@"\n"]) {
    NSArray *f = [line componentsSeparatedByString:@"\t"];
    if (f.count < 3 || ![f[2] isEqualToString:zone]) continue;
    // ISO 6709: +DDMM[SS]+DDDMM[SS]
    NSString *c = f[1];
    NSUInteger split = [c rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"+-"] options:0
                                            range:NSMakeRange(1, c.length - 1)].location;
    if (split == NSNotFound) return NO;
    double (^dms)(NSString *, int) = ^double(NSString *s, int degDigits) {
      double sign = [s hasPrefix:@"-"] ? -1 : 1;
      NSString *d = [s substringFromIndex:1];
      double deg = [[d substringToIndex:degDigits] doubleValue], min = [[d substringWithRange:NSMakeRange(degDigits, 2)] doubleValue];
      double sec = d.length >= (NSUInteger)degDigits + 4 ? [[d substringWithRange:NSMakeRange(degDigits + 2, 2)] doubleValue] : 0;
      return sign * (deg + min / 60 + sec / 3600);
    };
    *lat = dms([c substringToIndex:split], 2);
    *lon = dms([c substringFromIndex:split], 3);
    return YES;
  }
  return NO;
}

- (NSString *)weatherPlist {
  return [cacheDir stringByAppendingPathComponent:@"weather.plist"];
}

- (void)startWeather {
  double lat, lon;
  if (![self weatherPlace:&lat lon:&lon]) return;
  NSDictionary *cached = [NSDictionary dictionaryWithContentsOfFile:[self weatherPlist]];
  BOOL here = fabs([cached[@"lat"] doubleValue] - lat) < 0.01 && fabs([cached[@"lon"] doubleValue] - lon) < 0.01;
  if (here && cached[@"temp"]) self.weather = cached;
  NSTimeInterval age = [NSDate date].timeIntervalSince1970 - [cached[@"fetched"] doubleValue];
  if (!here || age > 1800) [self fetchWeather];
  [NSTimer scheduledTimerWithTimeInterval:1800 repeats:YES block:^(NSTimer *t) {
    [self fetchWeather];
  }];
}

- (void)fetchWeather {
  double lat, lon;
  if (![self weatherPlace:&lat lon:&lon]) return;
  NSString *url = [NSString stringWithFormat:@"https://api.met.no/weatherapi/locationforecast/2.0/compact?lat=%.3f&lon=%.3f", lat, lon];
  NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
  [req setValue:@"apksim https://github.com/aglose/apksim" forHTTPHeaderField:@"User-Agent"];
  req.timeoutInterval = 15;
  [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *data, NSURLResponse *r, NSError *e) {
    NSDictionary *json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    NSArray *series = [json isKindOfClass:NSDictionary.class] ? json[@"properties"][@"timeseries"] : nil;
    if (![series isKindOfClass:NSArray.class]) return;
    // The forecast for the hour that has started (the first that is not over).
    NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
    NSDictionary *now = nil;
    for (NSDictionary *t in series) {
      NSDate *d = [iso dateFromString:t[@"time"]];
      if (d && d.timeIntervalSinceNow > -3600) {
        now = t;
        break;
      }
    }
    NSNumber *temp = now[@"data"][@"instant"][@"details"][@"air_temperature"];
    NSString *symbol = now[@"data"][@"next_1_hours"][@"summary"][@"symbol_code"] ?: now[@"data"][@"next_6_hours"][@"summary"][@"symbol_code"];
    if (![temp isKindOfClass:NSNumber.class]) return;
    NSDictionary *w = @{@"lat" : @(lat), @"lon" : @(lon), @"temp" : temp, @"symbol" : symbol ?: @"cloudy",
                        @"fetched" : @([NSDate date].timeIntervalSince1970)};
    [w writeToFile:[self weatherPlist] atomically:YES];
    dispatch_async(dispatch_get_main_queue(), ^{
      self.weather = w;
      [self layoutHome];
    });
  }] resume];
}

// The temperature as the Mac shows one: its unit (°C or °F), no decimals.
static NSString *temperatureText(double celsius) {
  NSMeasurementFormatter *f = [NSMeasurementFormatter new];
  f.numberFormatter.maximumFractionDigits = 0;
  f.unitStyle = NSFormattingUnitStyleMedium;  // "56°F", "13°C"
  NSString *s = [f stringFromMeasurement:[[NSMeasurement alloc] initWithDoubleValue:celsius unit:NSUnitTemperature.celsius]];
  return [s stringByReplacingOccurrencesOfString:@" " withString:@""];
}

// MET Norway's symbol (clearsky_day, partlycloudy_night, rain, heavysnowshowers_day, fog, rainandthunder...) as an
// icon S points square: the sun (or moon at night), a cloud, rain, snow, fog or a bolt, drawn in COLOR.
static CALayer *weatherGlyph(NSString *symbol, CGFloat s, NSColor *c) {
  CALayer *g = [CALayer layer];
  g.bounds = CGRectMake(0, 0, s, s);
  BOOL night = [symbol hasSuffix:@"_night"] || [symbol hasSuffix:@"_polartwilight"];
  BOOL clear = [symbol hasPrefix:@"clearsky"] || [symbol hasPrefix:@"fair"];
  BOOL partly = [symbol hasPrefix:@"partlycloudy"] || [symbol hasPrefix:@"fair"];
  BOOL thunder = [symbol containsString:@"thunder"], snow = [symbol containsString:@"snow"] || [symbol containsString:@"sleet"];
  BOOL rain = [symbol containsString:@"rain"] || [symbol containsString:@"sleet"], fog = [symbol hasPrefix:@"fog"];
  if (clear || partly) {  // the sun, or the moon
    CGFloat r = s * (clear && !partly ? 0.22 : 0.17), cx = clear && !partly ? s / 2 : s * 0.36, cy = clear && !partly ? s / 2 : s * 0.62;
    CGMutablePathRef p = CGPathCreateMutable();
    if (night) {
      CGPathAddArc(p, NULL, cx, cy, r * 1.25, M_PI * 0.35, M_PI * 1.65, false);
      CGPathAddArc(p, NULL, cx + r * 0.7, cy, r * 1.0, M_PI * 1.4, M_PI * 0.6, true);
      CGPathCloseSubpath(p);
    } else {
      CGPathAddEllipseInRect(p, NULL, CGRectMake(cx - r, cy - r, 2 * r, 2 * r));
      for (int i = 0; i < 8; i++) {
        double a = i * M_PI / 4;
        CGPathMoveToPoint(p, NULL, cx + cos(a) * r * 1.5, cy + sin(a) * r * 1.5);
        CGPathAddLineToPoint(p, NULL, cx + cos(a) * r * 2.0, cy + sin(a) * r * 2.0);
      }
    }
    CAShapeLayer *l = glyph(p, c, c, s * 0.07);
    l.frame = g.bounds;
    [g addSublayer:l];
    if (clear && !partly) return g;
  }
  if (fog) {
    CGMutablePathRef p = CGPathCreateMutable();
    for (int i = 0; i < 3; i++) {
      CGPathMoveToPoint(p, NULL, s * (0.15 + 0.05 * (i % 2)), s * (0.3 + 0.2 * i));
      CGPathAddLineToPoint(p, NULL, s * (0.85 - 0.05 * (i % 2)), s * (0.3 + 0.2 * i));
    }
    CAShapeLayer *l = glyph(p, nil, c, s * 0.08);
    l.frame = g.bounds;
    [g addSublayer:l];
    return g;
  }
  // A cloud: three discs on a flat base, lower when rain, snow or a bolt hangs from it.
  BOOL hangs = rain || snow || thunder;
  CGFloat base = hangs ? s * 0.42 : s * 0.22, left = partly ? s * 0.28 : s * 0.12, right = s * 0.9;
  CGFloat w = right - left;
  CGMutablePathRef cloud = CGPathCreateMutable();
  CGPathAddRoundedRect(cloud, NULL, CGRectMake(left, base, w, w * 0.32), w * 0.16, w * 0.16);
  CGPathAddEllipseInRect(cloud, NULL, CGRectMake(left + w * 0.12, base + w * 0.08, w * 0.4, w * 0.4));
  CGPathAddEllipseInRect(cloud, NULL, CGRectMake(left + w * 0.36, base + w * 0.12, w * 0.5, w * 0.5));
  CAShapeLayer *cl = glyph(cloud, c, nil, 0);
  cl.frame = g.bounds;
  if (partly) {  // the cloud in front of the sun, with a gap around it
    cl.strokeColor = NSColor.clearColor.CGColor;
  }
  [g addSublayer:cl];
  CGMutablePathRef under = CGPathCreateMutable();
  if (thunder) {
    CGPathMoveToPoint(under, NULL, s * 0.55, base - s * 0.04);
    CGPathAddLineToPoint(under, NULL, s * 0.42, s * 0.2);
    CGPathAddLineToPoint(under, NULL, s * 0.54, s * 0.2);
    CGPathAddLineToPoint(under, NULL, s * 0.44, s * 0.02);
  } else if (snow) {
    for (int i = 0; i < 3; i++) CGPathAddEllipseInRect(under, NULL, CGRectMake(s * (0.27 + 0.2 * i), s * (0.14 + 0.08 * (i % 2)), s * 0.08, s * 0.08));
  } else if (rain) {
    for (int i = 0; i < 3; i++) {
      CGPathMoveToPoint(under, NULL, s * (0.33 + 0.2 * i), base - s * 0.08);
      CGPathAddLineToPoint(under, NULL, s * (0.27 + 0.2 * i), base - s * 0.3);
    }
  }
  CAShapeLayer *ul = glyph(under, snow ? c : nil, c, s * 0.08);
  ul.frame = g.bounds;
  [g addSublayer:ul];
  return g;
}

#pragma mark Control port

- (NSString *)state {
  NSMutableArray *parts = [NSMutableArray array];
  for (ShellApp *a in self.apps) {
    NSString *st = a.state == AppStopped ? @"stopped" : a.state == AppStarting ? @"starting" : a.background ? @"background" : @"running";
    [parts addObject:[NSString stringWithFormat:@"%@:%@:%d:%d", a.key, st, a.port, a.fps]];
  }
  NSArray *modes = @[ @"home", @"app", @"recents", @"drawer" ];
  return [NSString stringWithFormat:@"mode=%@ front=%@ apps=%@ shade=%@", modes[self.mode], self.mode == ModeApp ? self.front.key : @"-",
                                    [parts componentsJoinedByString:@","], self.shadeShown ? @"open" : @"closed"];
}

- (CGPoint)fromDevice:(CGFloat)x y:(CGFloat)y {
  CGFloat s = self.scale;
  return CGPointMake(x / s, self.H - y / s);
}

- (NSString *)shot:(NSString *)path {
  typedef CGImageRef (*CaptureFn)(CGRect, uint32_t, uint32_t, uint32_t);
  CaptureFn capture = (CaptureFn)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
  // Own windows need no screen-recording permission.
  CGImageRef img = capture ? capture(CGRectNull, 1 << 3, (uint32_t)self.window.windowNumber, 1 << 0) : NULL;
  if (!img) return @"error: could not capture the window";
  CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],
                                                            (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
  if (!d) {
    CGImageRelease(img);
    return @"error: cannot write the file";
  }
  CGImageDestinationAddImage(d, img, NULL);
  BOOL ok = CGImageDestinationFinalize(d);
  CFRelease(d);
  CGImageRelease(img);
  return ok ? @"ok" : @"error: cannot write the file";
}

// film DIR MS: the window as the screen shows it, as often as it can be read (about every 8 ms) for MS ms, into
// DIR/NNNN-TTTT.png (TTTT: ms since the start), to step through a transition frame by frame. It answers at once and
// films on a thread of its own, so the transition can be started on another connection meanwhile; DIR/done appears at
// the end. Its own window needs no screen-recording permission, and a frame is taken from the composited window, so
// animations in flight are caught as they are seen.
- (NSString *)film:(NSString *)dir ms:(int)ms {
  typedef CGImageRef (*CaptureFn)(CGRect, uint32_t, uint32_t, uint32_t);
  CaptureFn capture = (CaptureFn)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
  if (!capture) return @"error: could not capture the window";
  if (![NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil])
    return @"error: cannot make the folder";
  uint32_t win = (uint32_t)self.window.windowNumber;
  dispatch_queue_t writer = dispatch_queue_create("film writer", DISPATCH_QUEUE_SERIAL);
  [NSThread detachNewThreadWithBlock:^{
    double t0 = CACurrentMediaTime();
    for (int n = 0;; n++) {
      double t = CACurrentMediaTime() - t0;
      if (t * 1000 > ms) break;
      CGImageRef img = capture(CGRectNull, 1 << 3, win, 1 << 0);
      if (img) {
        NSString *path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%04d-%04d.png", n, (int)(t * 1000)]];
        dispatch_async(writer, ^{
          CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],
                                                                    (__bridge CFStringRef)UTTypePNG.identifier, 1, NULL);
          if (d) {
            CGImageDestinationAddImage(d, img, NULL);
            CGImageDestinationFinalize(d);
            CFRelease(d);
          }
          CGImageRelease(img);
        });
      }
      double next = t0 + (n + 1) * 0.008;
      double wait = next - CACurrentMediaTime();
      if (wait > 0) usleep((useconds_t)(wait * 1e6));
    }
    dispatch_async(writer, ^{
      [NSData.data writeToFile:[dir stringByAppendingPathComponent:@"done"] atomically:NO];
    });
  }];
  return @"ok";
}

- (NSString *)command:(NSString *)line {
  NSArray<NSString *> *a = [line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  a = [a filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
  if (!a.count) return @"";
  NSString *c = a[0];
  if ([c isEqualToString:@"ping"]) return @"pong";
  if ([c isEqualToString:@"state"]) return [self state];
  if ([c isEqualToString:@"home"]) return [self goHome:YES], @"ok";
  if ([c isEqualToString:@"recents"]) return [self showRecents], @"ok";
  if ([c isEqualToString:@"drawer"]) return [self showDrawer], @"ok";
  if ([c isEqualToString:@"back"]) return [self back], @"ok";
  if ([c isEqualToString:@"shade"]) {
    NSString *op = a.count > 1 ? a[1] : @"toggle";
    BOOL open = [op isEqualToString:@"toggle"] ? !self.shadeShown : [op isEqualToString:@"open"];
    [self shadeTo:open ? 1 : 0 animated:YES];
    return @"ok";
  }
  if ([c isEqualToString:@"qs"]) {
    // qs: the tiles and their states; qs TILE on|off|toggle.
    if (a.count >= 2) {
      if (![[self tiles] containsObject:a[1]]) return @"error: qs wifi|bluetooth|data|airplane|dark|dnd [on|off|toggle]";
      NSString *op = a.count > 2 ? a[2] : @"toggle";
      [self setTile:a[1] on:[op isEqualToString:@"toggle"] ? ![self tileOn:a[1]] : [op isEqualToString:@"on"]];
    }
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *t in [self tiles]) [out addObject:[NSString stringWithFormat:@"%@=%@", t, [self tileOn:t] ? @"on" : @"off"]];
    return [out componentsJoinedByString:@" "];
  }
  if ([c isEqualToString:@"weather"]) {
    // weather: what the line under home's date shows; weather set CELSIUS SYMBOL shows that instead (checks).
    if (a.count >= 4 && [a[1] isEqualToString:@"set"]) {
      self.weather = @{@"temp" : @(a[2].doubleValue), @"symbol" : a[3]};
      [self layoutHome];
    }
    if (!self.weather[@"temp"]) return @"none";
    return [NSString stringWithFormat:@"%@ %@", temperatureText([self.weather[@"temp"] doubleValue]), self.weather[@"symbol"]];
  }
  if ([c isEqualToString:@"slots"]) {
    // slots: where each app sits on home (dock:I, grid:C,R, or - for the drawer only).
    NSMutableArray *out = [NSMutableArray array];
    for (ShellApp *x in self.apps) [out addObject:[NSString stringWithFormat:@"%@=%@", x.key, x.slot.length ? x.slot : @"-"]];
    return [out componentsJoinedByString:@" "];
  }
  if ([c isEqualToString:@"tasks"]) {
    if (!self.sharedTasks.count) return @"none";
    NSMutableArray *out = [NSMutableArray array];
    for (SharedTask *t in self.sharedTasks) {
      [out addObject:[NSString stringWithFormat:@"%d:%@:%d:%d:%d,%d,%d,%d:%@", t.taskId, t.pkg ?: @"", t.dynamic ? 1 : 0,
                                                t.excluded ? 1 : 0, (int)lround(t.bounds.origin.x), (int)lround(t.bounds.origin.y),
                                                (int)lround(t.bounds.size.width), (int)lround(t.bounds.size.height), oneLine(t.label)]];
    }
    return [out componentsJoinedByString:@"; "];
  }
  if ([c isEqualToString:@"recents-cards"]) {
    if (self.mode != ModeRecents) return @"none";
    NSMutableArray *out = [NSMutableArray array];
    if ([self useSharedTaskRecents]) {
      NSArray<SharedTask *> *tasks = [self visibleSharedTasks];
      NSMutableDictionary<NSString *, NSNumber *> *pkgCounts = [NSMutableDictionary dictionary];
      for (SharedTask *t in tasks) pkgCounts[t.pkg] = @(pkgCounts[t.pkg].intValue + 1);
      for (NSUInteger i = 0; i < tasks.count; i++) {
        SharedTask *t = tasks[i];
        CGRect f = [self recentsFrameAtIndex:i count:tasks.count];
        CGPoint d = [self device:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f))];
        NSString *title = oneLine([self displayLabelForTask:t counts:pkgCounts]);
        [out addObject:[NSString stringWithFormat:@"%@:%d:%d,%d:%@", t.pkg ?: @"", t.taskId, (int)lround(d.x), (int)lround(d.y), title]];
      }
    } else {
      NSArray<ShellApp *> *list = [self recentApps];
      for (NSUInteger i = 0; i < list.count; i++) {
        ShellApp *app = list[i];
        CGRect f = [self recentsFrameAtIndex:i count:list.count];
        CGPoint d = [self device:CGPointMake(CGRectGetMidX(f), CGRectGetMidY(f))];
        [out addObject:[NSString stringWithFormat:@"%@:0:%d,%d:%@", app.key, (int)lround(d.x), (int)lround(d.y), oneLine(app.label)]];
      }
    }
    return out.count ? [out componentsJoinedByString:@"; "] : @"none";
  }
  if ([c isEqualToString:@"open-task"] || [c isEqualToString:@"close-task"]) {
    if (a.count < 2 || [a[1] rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound)
      return [NSString stringWithFormat:@"error: %@ TASK_ID", c];
    int tid = a[1].intValue;
    if (tid <= 0) return [NSString stringWithFormat:@"error: %@ TASK_ID", c];
    ShellApp *ws = [self sharedWorkspaceApp];
    if (!ws || ws.state != AppRunning) return @"error: workspace not running";
    if (![self sharedTaskWithId:tid]) return [NSString stringWithFormat:@"error: no task %d", tid];
    BOOL ok = [c isEqualToString:@"open-task"] ? [self openSharedTask:tid] : [self closeSharedTask:tid];
    return ok ? @"ok" : @"error: workspace not running";
  }
  if ([c isEqualToString:@"notes"]) {
    // notes: the notifications the shell shows, newest first: APP:TITLE, joined by " ; ".
    NSMutableArray *out = [NSMutableArray array];
    for (NSArray *pair in [self allNotes]) [out addObject:[NSString stringWithFormat:@"%@:%@", [pair[1] key], pair[0][@"title"]]];
    return out.count ? [out componentsJoinedByString:@" ; "] : @"none";
  }
  if ([c isEqualToString:@"nav"]) {
    if (a.count >= 2 && ([a[1] isEqualToString:@"buttons"] || [a[1] isEqualToString:@"gestures"])) [self useNavButtons:[a[1] isEqualToString:@"buttons"]];
    else if (a.count >= 2) return @"error: nav gestures|buttons";
    return navButtonsMode ? @"buttons" : @"gestures";
  }
  if ([c isEqualToString:@"open"] || [c isEqualToString:@"close"] || [c isEqualToString:@"fps"] || [c isEqualToString:@"shown"] ||
      [c isEqualToString:@"presentation"] || [c isEqualToString:@"snapshot"]) {
    // The name is the rest of the line: an app's name can have spaces.
    NSString *name = a.count > 1 ? [[a subarrayWithRange:NSMakeRange(1, a.count - 1)] componentsJoinedByString:@" "] : @"";
    ShellApp *app = name.length ? [self appNamed:name] : nil;
    if (!app) return [NSString stringWithFormat:@"error: no app %@", name];
    if ([c isEqualToString:@"open"]) return [self open:app], @"ok";
    if ([c isEqualToString:@"close"]) return [self closeApp:app], @"ok";
    if ([c isEqualToString:@"snapshot"]) {
      IOSurfaceRef s = app.last;
      if (!s) return @"none";
      return [NSString stringWithFormat:@"width=%zu height=%zu surfaceBytes=%zu compressedBytes=%zu",
                       IOSurfaceGetWidth(s), IOSurfaceGetHeight(s), IOSurfaceGetAllocSize(s), app.snapshot.original.length];
    }
    if ([c isEqualToString:@"presentation"])
      return [NSString stringWithFormat:@"feed=%d recent=%d visible=%d active=%d frame=%d", app.feed.isExecuting,
                       [[self recentApps] containsObject:app], self.window.isVisible, NSApp.isActive,
                       app.last && app.layer.contents == (__bridge id)app.last];
    if ([c isEqualToString:@"shown"]) return [NSString stringWithFormat:@"%lld", (long long)app.shown];
    return [NSString stringWithFormat:@"%d", app.fps];
  }
  if ([c isEqualToString:@"tap"] && a.count >= 3) {
    CGPoint p = [self fromDevice:a[1].doubleValue y:a[2].doubleValue];
    [self pointerDown:p];
    [self pointerUp:p];
    return @"ok";
  }
  if ([c isEqualToString:@"wheel"] && a.count >= 4) {
    // wheel X Y DELTA, as an instance's: DELTA above zero scrolls further down. Over an app it is the app's.
    if (self.mode == ModeApp && self.front) [self send:self.front command:line];
    else [self scrollDx:0 dy:-a[3].doubleValue * 10 fresh:NO momentum:NO];
    return @"ok";
  }
  if ([c isEqualToString:@"type"] && a.count >= 2) {
    [self typeText:[line substringFromIndex:[line rangeOfString:@"type"].location + 5]];
    return @"ok";
  }
  if ([c isEqualToString:@"key"] && a.count >= 2) return [self key:a[1]], @"ok";
  if ([c isEqualToString:@"shot"] && a.count >= 2) return [self shot:a[1]];
  if ([c isEqualToString:@"film"] && a.count >= 3) return [self film:a[1] ms:a[2].intValue];
  if ([c isEqualToString:@"quit"]) {
    dispatch_async(dispatch_get_main_queue(), ^{
      [NSApp terminate:nil];
    });
    return @"ok";
  }
  return [@"unknown command: " stringByAppendingString:c];
}

// swipe X1 Y1 X2 Y2 [MS] [HOLD_MS]: a pointer drag in device pixels, moves every 8 ms, held still at the end for
// HOLD_MS before it lifts (a gesture's "up and hold"). Runs on the caller's thread, each step on the main thread.
// drag X1 Y1 X2 Y2 [PRESS_MS] [MS]: the pointer held still where it went down for PRESS_MS (default 700: a long press)
// before it moves, as a finger picking up an icon does.
static NSString *swipe(NSArray<NSString *> *a) {
  BOOL drag = [a[0] isEqualToString:@"drag"];
  if (a.count < 5) return drag ? @"error: drag X1 Y1 X2 Y2 [PRESS_MS] [MS]" : @"error: swipe X1 Y1 X2 Y2 [MS] [HOLD_MS]";
  double x1 = a[1].doubleValue, y1 = a[2].doubleValue, x2 = a[3].doubleValue, y2 = a[4].doubleValue;
  int ms = a.count > 5 ? a[5].intValue : 300, hold = a.count > 6 ? a[6].intValue : 0, press = 0;
  if (drag) press = a.count > 5 ? a[5].intValue : 700, ms = a.count > 6 ? a[6].intValue : 300, hold = 0;
  int steps = MAX(2, ms / 8);
  for (int i = 0; i <= steps; i++) {
    if (i == 1 && press > 0) usleep((useconds_t)press * 1000);
    double t = (double)i / steps;
    dispatch_sync(dispatch_get_main_queue(), ^{
      CGPoint p = [shell fromDevice:x1 + (x2 - x1) * t y:y1 + (y2 - y1) * t];
      if (i == 0) [shell pointerDown:p];
      else [shell pointerMove:p];
    });
    usleep(8000);
  }
  if (hold > 0) usleep((useconds_t)hold * 1000);
  dispatch_sync(dispatch_get_main_queue(), ^{
    [shell pointerUp:[shell fromDevice:x2 y:y2]];
  });
  return @"ok";
}

// Whether a connection's first line is an HTTP request line (`METHOD TARGET HTTP/N`), as Control.looksLikeHttp has
// it for an instance: a page in the user's browser can POST to a loopback port, and the lines of its body would run
// as commands (`shot` and `film` write files). Such a connection is closed unanswered.
static BOOL looksLikeHttp(NSString *line) {
  NSArray<NSString *> *words = [[line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet]
      filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
  if (words.count < 3 || words[2].length < 6 || ![words[2] hasPrefix:@"HTTP/"]) return NO;
  unichar digit = [words[2] characterAtIndex:5];
  return digit >= '0' && digit <= '9';
}

- (void)serve:(int)port {
  int s = socket(AF_INET, SOCK_STREAM, 0);
  int one = 1;
  setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(port)};
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (bind(s, (struct sockaddr *)&a, sizeof a) != 0 || listen(s, 8) != 0) {
    fprintf(stderr, "apksim-shell: cannot listen on control port %d\n", port);
    exit(1);
  }
  socklen_t len = sizeof a;
  getsockname(s, (struct sockaddr *)&a, &len);
  fprintf(stderr, "[apksim] shell control port %d\n", ntohs(a.sin_port));
  [NSThread detachNewThreadWithBlock:^{
    for (;;) {
      int c = accept(s, NULL, NULL);
      if (c < 0) continue;
      [NSThread detachNewThreadWithBlock:^{
        // Separate streams for reading and writing: one "r+" stream drops what it has buffered of the next commands
        // when it switches to writing, so two commands sent in one write lost the second.
        FILE *in = fdopen(c, "r"), *out = fdopen(dup(c), "w");
        if (!in || !out) {
          if (in) fclose(in);
          else close(c);
          if (out) fclose(out);
          return;
        }
        char buf[4096];
        BOOL first = YES;
        while (fgets(buf, sizeof buf, in)) {
          NSString *line = [[NSString stringWithUTF8String:buf] stringByTrimmingCharactersInSet:NSCharacterSet.newlineCharacterSet];
          if (first && line && looksLikeHttp(line)) break;
          first = NO;
          __block NSString *answer;
          if ([line hasPrefix:@"swipe"] || [line hasPrefix:@"drag "]) {
            answer = swipe([[line componentsSeparatedByString:@" "] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]]);
          } else {
            dispatch_sync(dispatch_get_main_queue(), ^{
              answer = [self command:line];
            });
          }
          fprintf(out, "%s\n", answer.UTF8String);
          fflush(out);
        }
        fclose(out);
        fclose(in);
      }];
    }
  }];
}

#pragma mark App lifecycle

- (void)applicationDidFinishLaunching:(NSNotification *)n {
  CGFloat zoom = 0.5;
  if (sharedDesktop) {
    NSSize available = NSScreen.mainScreen.visibleFrame.size;
    zoom = MIN(1, 0.9 * MIN(available.width / devW, available.height / devH));
  }
  NSRect frame = NSMakeRect(0, 0, devW * zoom, devH * zoom);
  self.window = [[NSWindow alloc] initWithContentRect:frame
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                                                      NSWindowStyleMaskResizable
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
  self.window.title = sharedDesktop ? @"apksim · Shared JVM" : @"apksim";
  self.window.contentAspectRatio = frame.size;
  self.window.delegate = self;
  self.view = [[ShellView alloc] initWithFrame:frame];
  self.view.wantsLayer = YES;
  self.window.contentView = self.view;
  self.rootLayer = self.view.layer;
  self.iconFrames = [NSMutableDictionary dictionary];
  [self buildLayers];
  [self loadWallpaper:wallpaperPath];
  [self applyTheme];
  [self startWeather];
  [self.window center];
  if (backgroundWindow) [self.window orderBack:nil];
  else [self.window makeKeyAndOrderFront:nil];
  [self.window makeFirstResponder:self.view];
  if (!backgroundWindow) [NSApp activateIgnoringOtherApps:YES];
  [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
    [self tick];
  }];
  [self warmStandbys:self.manageStandbys ? 12 : 0];
  if (self.controlPort >= 0) [self serve:self.controlPort];
  // A shell ended by a signal ends its apps too, as a quit does: nothing else watches it, and its apps' instances
  // kept running, holding their ports and data slots.
  static dispatch_source_t sources[3];
  int sigs[3] = {SIGTERM, SIGINT, SIGHUP};
  for (int i = 0; i < 3; i++) {
    signal(sigs[i], SIG_IGN);
    sources[i] = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, sigs[i], 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(sources[i], ^{
      [NSApp terminate:nil];
    });
    dispatch_resume(sources[i]);
  }
}

- (void)windowDidResize:(NSNotification *)n {
  [self layout];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
  return YES;
}

- (void)applicationWillTerminate:(NSNotification *)n {
  ++self.standbyGeneration;
  // Every app's instance ends with the shell: `quit`, then its client (and so the instance) if it is still there.
  for (ShellApp *a in self.apps)
    if (a.port) ctl(a.port, @"quit", 1500);
  usleep(300000);
  for (ShellApp *a in self.apps)
    if (a.clientPid) kill(a.clientPid, SIGTERM);
}

@end

#pragma mark - The view: mouse and keyboard

@implementation ShellView
- (BOOL)acceptsFirstResponder {
  return YES;
}
- (BOOL)acceptsFirstMouse:(NSEvent *)e {
  return YES;
}
- (CGPoint)at:(NSEvent *)e {
  NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
  return CGPointMake(p.x, p.y);
}
- (void)mouseDown:(NSEvent *)e {
  [shell pointerDown:[self at:e]];
}
- (void)mouseDragged:(NSEvent *)e {
  [shell pointerMove:[self at:e]];
}
- (void)mouseUp:(NSEvent *)e {
  [shell pointerUp:[self at:e]];
}
- (void)scrollWheel:(NSEvent *)e {
  if (shell.mode == ModeApp && shell.front) {
    CGPoint d = [shell device:[self at:e]];
    [shell send:shell.front command:[NSString stringWithFormat:@"wheel %.1f %.1f %.2f", d.x, d.y, -e.scrollingDeltaY / 10]];
  } else {
    CGFloat k = e.hasPreciseScrollingDeltas ? 1 : 10;  // a mouse wheel's lines
    [shell scrollDx:e.scrollingDeltaX * k dy:e.scrollingDeltaY * k fresh:e.phase == NSEventPhaseBegan
           momentum:e.momentumPhase != NSEventPhaseNone];
  }
}
- (void)viewDidChangeEffectiveAppearance {
  [shell applyTheme];
}
- (void)keyDown:(NSEvent *)e {
  NSString *name = nil;
  switch (e.keyCode) {
    case 53: [shell back]; return;  // Escape: Back
    case 36: case 76: name = @"ENTER"; break;
    case 51: name = @"DEL"; break;
    case 117: name = @"FORWARD_DEL"; break;
    case 48: name = @"TAB"; break;
    case 123: name = @"DPAD_LEFT"; break;
    case 124: name = @"DPAD_RIGHT"; break;
    case 125: name = @"DPAD_DOWN"; break;
    case 126: name = @"DPAD_UP"; break;
  }
  if (name) [shell key:name];
  else if (e.characters.length && !(e.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl)))
    [shell typeText:e.characters];
}
@end

#pragma mark - Menus and main

@interface MenuTarget : NSObject
@end
@implementation MenuTarget
- (void)home:(id)s {
  [shell goHome:YES];
}
- (void)recents:(id)s {
  [shell showRecents];
}
- (void)back:(id)s {
  [shell back];
}
- (void)drawer:(id)s {
  [shell showDrawer];
}
- (void)gestures:(id)s {
  [shell useNavButtons:NO];
}
- (void)buttons:(id)s {
  [shell useNavButtons:YES];
}
- (BOOL)validateMenuItem:(NSMenuItem *)m {
  if (m.action == @selector(gestures:)) m.state = navButtonsMode ? NSControlStateValueOff : NSControlStateValueOn;
  if (m.action == @selector(buttons:)) m.state = navButtonsMode ? NSControlStateValueOn : NSControlStateValueOff;
  return YES;
}
@end

static MenuTarget *menuTarget;

static NSMenuItem *item(NSString *title, SEL action, NSString *key, NSEventModifierFlags mods) {
  NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:action keyEquivalent:key];
  i.keyEquivalentModifierMask = mods;
  i.target = menuTarget;
  return i;
}

static void buildMenus(void) {
  menuTarget = [MenuTarget new];
  NSMenu *bar = [NSMenu new];
  NSMenuItem *appItem = [NSMenuItem new];
  NSMenu *appMenu = [NSMenu new];
  NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit apksim" action:@selector(terminate:) keyEquivalent:@"q"];
  [appMenu addItem:quit];
  appItem.submenu = appMenu;
  [bar addItem:appItem];
  NSMenuItem *devItem = [NSMenuItem new];
  NSMenu *dev = [[NSMenu alloc] initWithTitle:@"Device"];
  NSEventModifierFlags cs = NSEventModifierFlagCommand | NSEventModifierFlagShift;
  [dev addItem:item(@"Home", @selector(home:), @"h", cs)];
  [dev addItem:item(@"Recents", @selector(recents:), @"r", cs)];
  [dev addItem:item(@"All Apps", @selector(drawer:), @"a", cs)];
  [dev addItem:item(@"Back", @selector(back:), @"[", NSEventModifierFlagCommand)];
  [dev addItem:NSMenuItem.separatorItem];
  [dev addItem:item(@"Gesture Navigation", @selector(gestures:), @"", 0)];
  [dev addItem:item(@"3-Button Navigation", @selector(buttons:), @"", 0)];
  devItem.submenu = dev;
  [bar addItem:devItem];
  NSApp.mainMenu = bar;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    signal(SIGPIPE, SIG_IGN);
    shell = [Shell new];
    shell.apps = [NSMutableArray array];
    shell.controlPort = -1;
    shell.query = @"";
    shell.requests = [NSMutableDictionary dictionary];
    shell.binds = [NSMutableDictionary dictionary];
    shell.sharedTasks = [NSMutableArray array];
    shell.qsWifi = shell.qsBluetooth = YES;  // as an instance starts: Wi-Fi and Bluetooth on, mobile data off
    BOOL explicitSize = NO;
    NSMutableArray<NSString *> *apks = [NSMutableArray array];
    for (int i = 1; i < argc; i++) {
      NSString *a = [NSString stringWithUTF8String:argv[i]];
      if ([a isEqualToString:@"--root"] && i + 1 < argc) root = [NSString stringWithUTF8String:argv[++i]];
      else if ([a isEqualToString:@"--cache"] && i + 1 < argc) cacheDir = [NSString stringWithUTF8String:argv[++i]];
      else if ([a isEqualToString:@"--engine"] && i + 1 < argc && !strcmp(argv[i + 1], "art")) {
        artEngine = YES;
        i++;
      } else if ([a isEqualToString:@"--control"] && i + 1 < argc) {
        NSString *p = [NSString stringWithUTF8String:argv[++i]];
        int port = p.intValue;
        if ([p isEqualToString:@"auto"]) port = 0;
        else if (port < 1 || port > 65535 || ![p isEqualToString:[NSString stringWithFormat:@"%d", port]]) {
          fprintf(stderr, "apksim-shell: --control takes a port (1-65535) or auto, not %s\n", p.UTF8String);
          return 2;
        }
        shell.controlPort = port;
      } else if ([a isEqualToString:@"--window"] && i + 1 < argc) {
        NSString *mode = [NSString stringWithUTF8String:argv[++i]];
        if (![mode isEqualToString:@"background"] && ![mode isEqualToString:@"front"]) {
          fprintf(stderr, "apksim-shell: --window takes front or background\n");
          return 2;
        }
        backgroundWindow = [mode isEqualToString:@"background"];
      } else if ([a isEqualToString:@"--shared-jvm"] && !sharedDesktop && i + 1 < argc) {
        NSString *path = [NSString stringWithUTF8String:argv[++i]];
        if (!path.length || [path hasPrefix:@"--"]) {
          fprintf(stderr, "apksim-shell: --shared-jvm requires a trusted directory\n");
          return 2;
        }
        sharedDesktop = [NSURL fileURLWithPath:path isDirectory:YES].standardizedURL.path;
      } else if ([a isEqualToString:@"--size"] && i + 1 < argc) {
        explicitSize = YES;
        if (sscanf(argv[++i], "%dx%d", &devW, &devH) != 2 || devW < 100 || devH < 100) {
          fprintf(stderr, "apksim-shell: --size takes WIDTHxHEIGHT in device pixels\n");
          return 2;
        }
      } else if ([a isEqualToString:@"--theme"] && i + 1 < argc) {
        NSString *t = [NSString stringWithUTF8String:argv[++i]];
        if ([t isEqualToString:@"light"]) themeChoice = 1;
        else if ([t isEqualToString:@"dark"]) themeChoice = 2;
        else if (![t isEqualToString:@"auto"]) {
          fprintf(stderr, "apksim-shell: --theme takes light, dark or auto\n");
          return 2;
        }
      } else if ([a isEqualToString:@"--weather"] && i + 1 < argc) {
        weatherOption = [NSString stringWithUTF8String:argv[++i]];
        NSArray *p = [weatherOption componentsSeparatedByString:@","];
        if (![weatherOption isEqualToString:@"off"] && (p.count != 2 || fabs([p[0] doubleValue]) > 90 || fabs([p[1] doubleValue]) > 180)) {
          fprintf(stderr, "apksim-shell: --weather takes off or LAT,LON\n");
          return 2;
        }
      } else if ([a isEqualToString:@"--nav"] && i + 1 < argc) {
        NSString *t = [NSString stringWithUTF8String:argv[++i]];
        if (![t isEqualToString:@"buttons"] && ![t isEqualToString:@"gestures"]) {
          fprintf(stderr, "apksim-shell: --nav takes gestures or buttons\n");
          return 2;
        }
        navButtonsMode = [t isEqualToString:@"buttons"];
        navPt = navButtonsMode ? 48 : 24;
      } else if ([a isEqualToString:@"--wallpaper"] && i + 1 < argc) {
        wallpaperPath = [NSString stringWithUTF8String:argv[++i]];
      } else if ([a hasPrefix:@"--"]) {
        fprintf(stderr, "apksim-shell: unknown option %s\n", a.UTF8String);
        return 2;
      } else [apks addObject:a];
    }
    if (artEngine) {
      if (sharedDesktop) {
        fprintf(stderr, "apksim-shell: --shared-jvm requires the apksim engine\n");
        return 2;
      }
      setenv("APKSIM_STANDBY", "0", 1);  // no default JVM pool, each child needs its own peer file list
    }
    if (sharedDesktop) {
      if (apks.count || explicitSize) {
        fprintf(stderr, "apksim-shell: --shared-jvm takes a prepared directory alone, without other APKs or --size\n");
        return 2;
      }
      // Only the count comes from disk. Use fixed relative names and reject incomplete groups before launch.
      NSString *marker = [sharedDesktop stringByAppendingPathComponent:@"app-count"];
      sharedPeers = @[@"clock.apk", @"notes.apk"];  // original three-app demo
      NSFileManager *fm = NSFileManager.defaultManager;
      NSDictionary *attrs = [fm attributesOfItemAtPath:marker error:nil];
      if (attrs) {
        NSData *count = [attrs.fileType isEqualToString:NSFileTypeRegular] && attrs.fileSize == 1
            ? [NSData dataWithContentsOfFile:marker] : nil;
        int n = count.length == 1 ? *(const unsigned char *)count.bytes - '0' : 0;
        if (n < 2 || n > 6) {
          fprintf(stderr, "apksim-shell: invalid shared JVM app-count (expected 2 through 6)\n");
          return 2;
        }
        NSMutableArray *names = [NSMutableArray array];
        for (int i = 1; i < n; i++) [names addObject:[NSString stringWithFormat:@"guest-%d.apk", i]];
        sharedPeers = names;
      }
      for (NSString *name in [@[@"Workspace.apk", @"desktop.jar"] arrayByAddingObjectsFromArray:sharedPeers]) {
        NSString *path = [sharedDesktop stringByAppendingPathComponent:name];
        NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
        if (![attrs.fileType isEqualToString:NSFileTypeRegular] || !attrs.fileSize || ![fm isReadableFileAtPath:path]) {
          fprintf(stderr, "apksim-shell: cannot read %s (prepare with scripts/shared_jvm.py)\n", path.UTF8String);
          return 2;
        }
      }
      fprintf(stderr, "[apksim] shared JVM: trusted plugin and APKs only, one sandbox and crash boundary\n");
      [apks addObject:[sharedDesktop stringByAppendingPathComponent:@"Workspace.apk"]];
      devW = 1233;
      devH = 820;
      setenv("APKSIM_STANDBY", "0", 1);
      if (!weatherOption) weatherOption = @"off";
    }
    if (!root || !cacheDir || !apks.count) {
      fprintf(stderr, "usage: apksim-shell --root APKSIM_FOLDER --cache DIR [--control PORT|auto] [--size WxH] [--theme light|dark|auto] "
                      "[--window front|background] [--wallpaper IMAGE] [--nav gestures|buttons] [--weather off|LAT,LON] (APK... | --shared-jvm TRUSTED_DIR)\n");
      return 2;
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:cacheDir withIntermediateDirectories:YES attributes:nil error:nil];
    logDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"apksim-shell-%d", getpid()]];
    [[NSFileManager defaultManager] createDirectoryAtPath:logDir withIntermediateDirectories:YES attributes:nil error:nil];
    fprintf(stderr, "[apksim] shell logs in %s\n", logDir.UTF8String);
    NSMutableDictionary<NSString *, NSNumber *> *seen = [NSMutableDictionary dictionary];
    for (NSString *apk in apks) {
      ShellApp *a = [ShellApp new];
      a.ctlFd = -1;
      a.name = apk.lastPathComponent.stringByDeletingPathExtension;
      // The same APK twice runs twice (each instance takes its own data slot): its second gets a key of its own.
      int n = seen[a.name].intValue;
      seen[a.name] = @(n + 1);
      a.key = n ? [NSString stringWithFormat:@"%@-%d", a.name, n + 1] : a.name;
      a.label = a.name;
      // The icon cache goes by the APK's path, not its name: every debug build is app-debug.apk. The name is kept free
      // of spaces, since control commands are split on them.
      NSString *abs = [apk hasPrefix:@"/"] ? apk : [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:apk];
      a.apk = abs.stringByStandardizingPath;
      uint32_t h = 2166136261u;
      for (const char *c = abs.stringByStandardizingPath.UTF8String; *c; c++) h = (h ^ (uint8_t)*c) * 16777619u;
      NSString *safe = [[a.name componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] componentsJoinedByString:@"_"];
      a.cacheKey = [NSString stringWithFormat:@"%@-%08x", safe, h];
      if (!sharedDesktop) [shell loadCachedIcon:a];
      [shell.apps addObject:a];
    }
    [shell loadHome];
    // Explicit pool settings retain the launcher's usual refill policy.
    shell.manageStandbys = !getenv("APKSIM_STANDBYS") && !getenv("APKSIM_STANDBY_REFILL");
    if (shell.manageStandbys) {
      setenv("APKSIM_STANDBY_REFILL", "0", 1);
    } else if (!getenv("APKSIM_STANDBYS")) {
      char n[8];
      snprintf(n, sizeof n, "%d", (int)MAX(2, MIN(4, apks.count)));
      setenv("APKSIM_STANDBYS", n, 1);
    }
    NSApplication *app = [NSApplication sharedApplication];
    app.activationPolicy = backgroundWindow ? NSApplicationActivationPolicyAccessory : NSApplicationActivationPolicyRegular;
    app.delegate = shell;
    buildMenus();
    [app run];
  }
  return 0;
}
