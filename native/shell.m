// The system shell (`apksim os A.apk B.apk ...`, docs/multi-app.md phase 2): one window that shows several apps, each
// running in an apksim instance of its own (a JVM, as an Android app has a process of its own), with a home screen,
// an all-apps drawer, recents and gesture navigation drawn here, as Android's launcher and SystemUI draw them.
//
// Each app runs headless (`apksim --headless --control auto APK`); its screen reaches this process as shared
// IOSurfaces (`surfacewatch`, native/surfaceclient.m, docs/shared-surfaces.md) shown as a plain CALayer's contents, so
// compositing costs no copy and no GPU work of its own. Input goes to the front app as `touch` control commands. A
// backgrounded app gets `home` (onPause, onStop, onTrimMemory(UI_HIDDEN)) and stays alive with its state; switching back
// is `resume` and a layer shown again, with no JVM work. Apps start from the folder's standby pool (APKSIM_STANDBYS,
// which this sets to fit the apps it was given), so opening one costs a warm launch.
//
// Nothing here is Google's: the home screen follows the Pixel launcher's layout (date line, icon grid, dock, search
// pill, swipe-up drawer, gesture pill, recents cards) with the apps' own icons and system fonts and symbols.
//
//   apksim-shell --root APKSIM_FOLDER --cache DIR [--control PORT] [--size WxH] APK...
//
// --control PORT answers one-line commands (scripts/multiapp-check.sh): state, open NAME|N, home, recents, drawer,
// back, close NAME, tap X Y, swipe X1 Y1 X2 Y2 [MS] [HOLD_MS], type TEXT, fps NAME, shown NAME,
// shot FILE.png, film DIR MS, quit.
// Coordinates are the device's pixels, as an instance's own commands take them.
#import <Cocoa/Cocoa.h>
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
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;

static NSString *root, *cacheDir, *logDir;
static int devW = 822, devH = 1782;  // device pixels; the window shows them at half size (density 2's points)
static const CGFloat barPt = 24;     // status and navigation bars, as an instance's (SystemBars: 24 dp each)

static int64_t nowMs(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

// One control command on a connection of its own; returns the one-line answer, or nil.
static NSString *ctl(int port, NSString *cmd, int timeoutMs) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return nil;
  struct timeval tv = {timeoutMs / 1000, (timeoutMs % 1000) * 1000};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof tv);
  struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons(port)};
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (connect(fd, (struct sockaddr *)&a, sizeof a) != 0) {
    close(fd);
    return nil;
  }
  dprintf(fd, "%s\n", cmd.UTF8String);
  NSMutableData *line = [NSMutableData data];
  char c;
  while (read(fd, &c, 1) == 1 && c != '\n') [line appendBytes:&c length:1];
  close(fd);
  return [[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding];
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

@interface ShellApp : NSObject
@property(copy) NSString *apk, *name, *label, *key;
@property(copy) NSString *cacheKey;  // the icon cache's file name: the APK's name and a hash of its path
@property(strong) NSImage *icon;
@property AppState state;
@property int port;
@property pid_t clientPid;
@property(strong) CALayer *layer;      // the app's screen, in the window
@property(strong) CALayer *splash;     // the icon on a plain screen until the first frame
@property BOOL background;             // sent `home`: frames are not shown, the last one stays for recents
@property BOOL darkStatus, darkNav;
// What the app's last frame shows under each bar (bandLuma): YES when it is light, so the bar's icons must be dark.
// sampled says whether any of its frames was read yet (until then its bars follow what it asks for).
@property BOOL lightUnderStatus, lightUnderNav, sampled;
@property double sampledAt;
@property int64_t lastUsed;
@property int ctlFd;                   // a control connection kept open for input
@property IOSurfaceRef last;           // the surface on screen (retained), also the recents card's
@property(strong) NSThread *feed;
@property int fps;                     // frames received in the last whole second
@property int64_t shown;               // frames of this instance put in the window (`shown NAME`)
// Across apps (docs/multi-app.md phase 3): the app whose intent opened this one, which Back and a result return to;
// and intents for this app waiting for its instance to be up.
@property(weak) ShellApp *caller;
@property(strong) NSMutableArray<NSString *> *waiting;
// When `resume` was last sent (CACurrentMediaTime): a bars poll on a connection of its own can be answered before the
// instance has run it, and its "hidden=home" then means the app is still coming back, not that it left.
@property double resumedAt;
@end

@interface ShellApp () {
 @public
  atomic_int frames;     // frames received in the current second (the feed's thread counts, the main thread reads)
  atomic_bool stopping;  // the feed's thread stops at its next turn
  // The frame `last` holds (its seq), which the feed must not give back to the instance: a surface given back is drawn
  // into again, and a backgrounded app's recents card showed whatever the instance drew next (an empty screen).
  // Both under pinLock: the feed decides what to give back and the main thread what to pin as one step each, or a
  // frame pinned just after the feed read the old pin would be given back anyway.
  os_unfair_lock pinLock;
  int64_t pinned;
  int64_t released;  // the newest frame the feed gave back: one shown after it may already be drawn over
  // Which instance the feed and the pin counters belong to. A new instance (reopened after a close, or restarted) counts
  // its frames from 1 again: with the old counters every frame up to the old instance's last was taken as given back
  // and thrown away. A frame of an older instance still on its way to the main thread is dropped by its generation.
  int gen;
}
@end

@implementation ShellApp
- (void)dealloc {
  if (_last) CFRelease(_last);
}
@end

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
@property(strong) CALayer *rootLayer, *homeLayer, *drawerLayer, *recentsLayer, *statusLayer, *navLayer, *dimLayer;
@property(strong) CATextLayer *clockLayer, *dateLayer, *searchText, *drawerSearchText;
@property(strong) CALayer *wifiLayer, *batteryLayer, *handleLayer;
@property(strong) NSMutableDictionary<NSString *, NSValue *> *iconFrames;  // where each app's icon is, home or drawer
@property(copy) NSString *query;
@property CGFloat recentsOffset;
// Where the gesture's card was when the finger left it (in the window), for home or recents to go on from there.
@property BOOL released;
@property CGRect releasedFrame;
@property CGFloat releasedRadius;
@property int controlPort;
// Requests for a result handed to another app: token -> {requester, its request id}.
@property(strong) NSMutableDictionary<NSNumber *, NSArray *> *requests;
// Bindings to another app's service: token -> {client, its binding id, the service's app}.
@property(strong) NSMutableDictionary<NSNumber *, NSArray *> *binds;
@property int lastToken;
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

static CGImageRef symbolImage(NSString *name, CGFloat pt, NSColor *color) {
  NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
  if (!img) return NULL;
  NSImageSymbolConfiguration *cfg = [[NSImageSymbolConfiguration configurationWithPointSize:pt weight:NSFontWeightRegular]
      configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithHierarchicalColor:color]];
  img = [img imageWithSymbolConfiguration:cfg];
  NSRect r = NSMakeRect(0, 0, img.size.width, img.size.height);
  return [img CGImageForProposedRect:&r context:nil hints:@{NSImageHintCTM : [NSAffineTransform transform]}];
}

static CATextLayer *textLayer(NSString *s, CGFloat size, NSColor *color, CGFloat weight) {
  CATextLayer *t = [CATextLayer layer];
  t.string = s ?: @"";
  t.font = (__bridge CFTypeRef)[NSFont systemFontOfSize:size weight:weight];
  t.fontSize = size;
  t.foregroundColor = color.CGColor;
  t.contentsScale = 2;
  t.alignmentMode = kCAAlignmentCenter;
  t.truncationMode = kCATruncationEnd;
  return t;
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

- (void)launch:(ShellApp *)a {
  if (a.state != AppStopped) return;
  a.state = AppStarting;
  a.background = NO;
  atomic_store(&a->stopping, NO);
  int out[2];
  if (pipe(out) != 0) {
    a.state = AppStopped;
    return;
  }
  NSString *launcher = [root stringByAppendingPathComponent:@"apksim"];
  const char *argv[] = {launcher.UTF8String, "--headless", "--control", "auto", a.apk.UTF8String, NULL};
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
    a.state = AppStopped;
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
  // A second control port for the same app is a new instance (the app restarted its process): the old one's
  // connection and feed go, and its frame counters start again.
  if (a.ctlFd >= 0) close(a.ctlFd);
  a.ctlFd = -1;
  a.shown = 0;
  os_unfair_lock_lock(&a->pinLock);
  int gen = ++a->gen;
  a->pinned = a->released = 0;
  os_unfair_lock_unlock(&a->pinLock);
  if (a.port && a.port != port) [self dropBindsOf:a];  // restarted: the old process's bindings went with it
  a.port = port;
  a.state = AppRunning;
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
    a.ctlFd = -1;
  }
  // The screen: frames on a thread of the feed's own. Two are held at a time (the one shown and the next), so the
  // instance always has two of its ring's four surfaces free.
  ShellApp *__weak weak = a;
  NSThread *t = [[NSThread alloc] initWithBlock:^{
    char err[256] = "stopped";
    ApksimSurfaceClient *c = NULL;
    for (int i = 0; i < 50 && !c && !atomic_load(&a->stopping); i++) {
      c = apksim_surface_attach(port, NULL, err, sizeof err);
      if (!c) usleep(100000);
    }
    if (!c) {
      NSLog(@"apksim-shell: %@: no screen feed: %s", a.name, err);
      return;
    }
    int64_t shown = 0, previous = 0, held = 0;
    ApksimSurfaceFrame f;
    while (!atomic_load(&a->stopping) && a->gen == gen) {
      int r = apksim_surface_next(c, &f, 250);
      if (r < 0) break;
      if (r == 0) continue;
      atomic_fetch_add(&a->frames, 1);
      // The frame the shell shows last stays out of the ring until a newer one is shown (pinned): a held one that is
      // no longer pinned goes back first, then the one before this, unless it is the pinned one.
      int64_t give[2] = {0, 0};
      os_unfair_lock_lock(&a->pinLock);
      if (a->gen != gen) {
        os_unfair_lock_unlock(&a->pinLock);
        break;
      }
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
    apksim_surface_close(c);
  }];
  t.name = [NSString stringWithFormat:@"feed %@", a.name];
  t.qualityOfService = NSQualityOfServiceUserInteractive;
  a.feed = t;
  [t start];
  if ([self iconStale:a]) [self readIcon:a];
  // The other apps, for its PackageManager and its intents (SystemLink), then what was waiting for it.
  for (ShellApp *o in self.apps)
    if (o != a) [self send:a command:[@"system peer " stringByAppendingString:o.apk]];
  for (NSString *c in a.waiting) [self send:a command:c];
  [a.waiting removeAllObjects];
  if (a.background) [self send:a command:@"home"];  // left before it was up: `home` was not sent then
  else if (a == self.front && self.mode == ModeApp) [self send:a command:@"resume"];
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
  if (self.front == a && self.mode == ModeApp) [self sampleBars:a force:NO];
  if (first && a.background && self.mode == ModeRecents) [self layoutRecents:NO];  // its card had only its icon
}

- (void)ended:(ShellApp *)a {
  atomic_store(&a->stopping, YES);
  // Requests it made go with it; ones handed to it that it will not answer now are cancelled for their requesters.
  for (NSNumber *t in self.requests.allKeys) {
    NSArray *r = self.requests[t];
    if (r[0] == a) [self.requests removeObjectForKey:t];
    else if (r[2] == a) [self answer:t.intValue code:0 data:@"-"];  // waiting, or delivered and not answered
  }
  [a.waiting removeAllObjects];
  [self dropBindsOf:a];
  for (ShellApp *o in self.apps)
    if (o.caller == a) o.caller = nil;
  if (a.ctlFd >= 0) close(a.ctlFd);
  a.ctlFd = -1;
  a.state = AppStopped;
  a.port = 0;
  a.clientPid = 0;
  [a.layer removeFromSuperlayer];
  a.layer = nil;
  if (a.last) CFRelease(a.last);
  a.last = NULL;
  if (self.front == a) {
    self.front = nil;
    if (self.mode == ModeApp) [self goHome:NO];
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
  if ([cmd isEqualToString:@"resume"]) a.resumedAt = CACurrentMediaTime();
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
  if (a.icon) {
    l.contents = a.icon;
    l.contentsGravity = kCAGravityResizeAspectFill;
  } else {
    l.backgroundColor = colorFor(a.name).CGColor;
    CATextLayer *t = textLayer([[a.label substringToIndex:MIN(1, a.label.length)] uppercaseString], size * 0.45,
                               NSColor.whiteColor, NSFontWeightMedium);
    t.frame = CGRectMake(0, size * 0.22, size, size * 0.56);
    [l addSublayer:t];
  }
  return l;
}

#pragma mark Layout

- (void)buildLayers {
  CALayer *r = self.rootLayer;
  r.backgroundColor = NSColor.blackColor.CGColor;
  r.masksToBounds = YES;
  r.cornerRadius = 0;

  // Home: the wallpaper (a plain gradient), the date line, the grid and the dock, the search pill.
  self.homeLayer = [CALayer layer];
  [r addSublayer:self.homeLayer];
  self.recentsLayer = [CALayer layer];
  self.recentsLayer.hidden = YES;
  self.drawerLayer = [CALayer layer];
  self.drawerLayer.hidden = YES;
  self.dimLayer = [CALayer layer];
  self.dimLayer.backgroundColor = [NSColor colorWithWhite:0 alpha:0.45].CGColor;
  self.dimLayer.hidden = YES;
  [r addSublayer:self.dimLayer];
  [r addSublayer:self.recentsLayer];
  [r addSublayer:self.drawerLayer];

  self.statusLayer = [CALayer layer];
  self.statusLayer.zPosition = 100;
  self.clockLayer = textLayer(@"", 13, NSColor.whiteColor, NSFontWeightMedium);
  self.clockLayer.alignmentMode = kCAAlignmentLeft;
  self.wifiLayer = [CALayer layer];
  self.batteryLayer = [CALayer layer];
  [self.statusLayer addSublayer:self.clockLayer];
  [self.statusLayer addSublayer:self.wifiLayer];
  [self.statusLayer addSublayer:self.batteryLayer];
  [r addSublayer:self.statusLayer];

  self.navLayer = [CALayer layer];
  self.navLayer.zPosition = 100;
  self.handleLayer = [CALayer layer];
  self.handleLayer.cornerRadius = 2;
  [self.navLayer addSublayer:self.handleLayer];
  [r addSublayer:self.navLayer];
}

- (void)layout {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CGRect b = self.rootLayer.bounds;
  self.homeLayer.frame = b;
  self.dimLayer.frame = b;
  self.recentsLayer.frame = b;
  self.drawerLayer.frame = b;
  for (ShellApp *a in self.apps)
    if (a.layer && !(a.background && self.mode != ModeApp)) a.layer.frame = b;
  self.statusLayer.frame = CGRectMake(0, b.size.height - barPt, b.size.width, barPt);
  self.clockLayer.frame = CGRectMake(20, 4, 80, 17);
  self.navLayer.frame = CGRectMake(0, 0, b.size.width, barPt);
  self.handleLayer.frame = CGRectMake(b.size.width / 2 - 54, barPt / 2 - 2, 108, 4);
  [self updateBars];
  [self layoutHome];
  if (self.mode == ModeDrawer) [self layoutDrawer];
  if (self.mode == ModeRecents) [self layoutRecents:NO];
  [CATransaction commit];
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
  double bar = barPt / self.H;
  double top = bandLuma(a.last, 0.04, 0.96, 0, bar), bottom = bandLuma(a.last, 0.3, 0.7, 1 - bar, 1);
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

- (void)updateBars {
  ShellApp *f = self.front;
  BOOL app = self.mode == ModeApp && f;
  BOOL dark = app && (f.sampled ? f.lightUnderStatus : f.darkStatus);
  BOOL darkNav = app && (f.sampled ? f.lightUnderNav : f.darkNav);
  NSColor *c = dark ? [NSColor colorWithWhite:0.1 alpha:1] : NSColor.whiteColor;
  NSDateFormatter *df = [NSDateFormatter new];
  df.dateFormat = @"H:mm";
  self.clockLayer.string = [df stringFromDate:[NSDate date]];
  self.clockLayer.foregroundColor = c.CGColor;
  CGFloat W = self.W;
  CGImageRef wifi = symbolImage(@"wifi", 11, c), battery = symbolImage(@"battery.100percent", 12, c);
  self.wifiLayer.contents = (__bridge id)wifi;
  self.batteryLayer.contents = (__bridge id)battery;
  self.wifiLayer.frame = CGRectMake(W - 58, 5, 16, 13);
  self.batteryLayer.frame = CGRectMake(W - 38, 6, 24, 11);
  self.handleLayer.backgroundColor = (darkNav ? [NSColor colorWithWhite:0.1 alpha:0.85] : [NSColor colorWithWhite:1 alpha:0.85]).CGColor;
  self.navLayer.hidden = self.mode == ModeDrawer;
}

// Home's layout, in the window's points: the date at the top, the apps past the dock's four in a grid of four
// columns, the dock above the search pill, the pill above the gesture bar.
- (void)layoutHome {
  CALayer *h = self.homeLayer;
  h.sublayers = nil;
  [self.iconFrames removeAllObjects];
  CGFloat W = self.W, H = self.H;
  CAGradientLayer *wall = [CAGradientLayer layer];
  wall.frame = h.bounds;
  wall.colors = @[
    (id)[NSColor colorWithCalibratedRed:0.07 green:0.16 blue:0.27 alpha:1].CGColor,
    (id)[NSColor colorWithCalibratedRed:0.16 green:0.30 blue:0.38 alpha:1].CGColor,
    (id)[NSColor colorWithCalibratedRed:0.42 green:0.47 blue:0.52 alpha:1].CGColor
  ];
  wall.startPoint = CGPointMake(0.2, 0);
  wall.endPoint = CGPointMake(0.8, 1);
  [h addSublayer:wall];

  NSDateFormatter *f = [NSDateFormatter new];
  f.dateFormat = @"EEEE, MMM d";
  CATextLayer *date = textLayer([f stringFromDate:[NSDate date]], 17, NSColor.whiteColor, NSFontWeightRegular);
  date.alignmentMode = kCAAlignmentLeft;
  date.frame = CGRectMake(24, H - barPt - 58, W - 48, 24);
  [h addSublayer:date];

  NSArray<ShellApp *> *dock = [self.apps subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)4, self.apps.count))];
  NSArray<ShellApp *> *grid = self.apps.count > 4 ? [self.apps subarrayWithRange:NSMakeRange(4, self.apps.count - 4)] : @[];
  CGFloat icon = 56, cell = (W - 16) / 4;
  // The dock icons' bottom edge, with room for their labels under them.
  CGFloat pillH = 48, pillY = barPt + 14, dockY = pillY + pillH + 40;
  for (NSUInteger i = 0; i < grid.count; i++) {
    CGFloat cx = 8 + cell * (i % 4) + cell / 2;
    CGFloat top = H - barPt - 120 - (i / 4) * (icon + 40);
    [self place:grid[i] in:h center:CGPointMake(cx, top - icon / 2) size:icon label:YES];
  }
  // The dock is centred, so two or three apps do not crowd its left side, and labelled: Pixel's has no labels, but
  // apps never opened yet show only their initial until their icon is read.
  for (NSUInteger i = 0; i < dock.count; i++) {
    CGFloat cx = W / 2 + cell * ((CGFloat)i - ((CGFloat)dock.count - 1) / 2);
    [self place:dock[i] in:h center:CGPointMake(cx, dockY + icon / 2) size:icon label:YES];
  }
  // The search pill: it searches the installed apps (the drawer), not the web.
  CALayer *pill = [CALayer layer];
  pill.frame = CGRectMake(16, pillY, W - 32, pillH);
  pill.cornerRadius = pillH / 2;
  pill.backgroundColor = [NSColor colorWithWhite:1 alpha:0.88].CGColor;
  CALayer *glass = [CALayer layer];
  glass.contents = (__bridge id)symbolImage(@"magnifyingglass", 15, [NSColor colorWithWhite:0.3 alpha:1]);
  glass.frame = CGRectMake(18, 15, 18, 18);
  [pill addSublayer:glass];
  self.searchText = textLayer(@"Search apps", 15, [NSColor colorWithWhite:0.35 alpha:1], NSFontWeightRegular);
  self.searchText.alignmentMode = kCAAlignmentLeft;
  self.searchText.frame = CGRectMake(46, 14, W - 120, 20);
  [pill addSublayer:self.searchText];
  [h addSublayer:pill];
  self.iconFrames[@"search"] = [NSValue valueWithRect:NSRectFromCGRect(pill.frame)];
  if (self.mode == ModeRecents || self.mode == ModeDrawer) [self homeContent:0 secs:0];
}

// Recents shows the wallpaper behind its cards and nothing else of home, as Pixel's overview does: the dock and the
// search pill sat right under the cards, and the date above them.
- (void)homeContentShown:(BOOL)shown {
  [self homeContent:shown ? 1 : 0 secs:0.18];
}

- (void)place:(ShellApp *)a in:(CALayer *)parent center:(CGPoint)c size:(CGFloat)size label:(BOOL)label {
  CALayer *l = [self iconLayer:a size:size];
  l.position = c;
  [parent addSublayer:l];
  if (label) {
    CATextLayer *t = textLayer(a.label, 12, NSColor.whiteColor, NSFontWeightRegular);
    t.frame = CGRectMake(c.x - 40, c.y - size / 2 - 20, 80, 16);
    t.shadowOpacity = 0.4;
    t.shadowRadius = 2;
    t.shadowOffset = CGSizeMake(0, -1);
    [parent addSublayer:t];
  }
  // Running apps get a dot under the icon, as a taskbar would; Pixel shows none, but here it says which have a JVM.
  if (a.state != AppStopped) {
    CALayer *dot = [CALayer layer];
    dot.frame = CGRectMake(c.x - 2, c.y - size / 2 - (label ? 24 : 7), 4, 4);
    dot.cornerRadius = 2;
    dot.backgroundColor = [NSColor colorWithWhite:1 alpha:0.8].CGColor;
    [parent addSublayer:dot];
  }
  NSString *k = [NSString stringWithFormat:@"%@#%lu", parent == self.drawerLayer ? @"drawer" : @"home", [self.apps indexOfObject:a]];
  self.iconFrames[k] = [NSValue valueWithRect:NSRectFromCGRect(CGRectMake(c.x - size / 2, c.y - size / 2, size, size))];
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

// The all-apps drawer: the search field on top (type to filter), every app in alphabetical order below.
- (void)layoutDrawer {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  CALayer *d = self.drawerLayer;
  d.sublayers = nil;
  for (NSString *k in self.iconFrames.allKeys)
    if ([k hasPrefix:@"drawer#"]) [self.iconFrames removeObjectForKey:k];
  CGFloat W = self.W, H = self.H;
  d.backgroundColor = [NSColor colorWithCalibratedRed:0.09 green:0.10 blue:0.12 alpha:0.97].CGColor;
  // A sheet's rounded top, as the all-apps sheet comes up (the layer's y goes up: its top corners are the MaxY ones).
  d.cornerRadius = 28;
  d.maskedCorners = kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
  CALayer *pill = [CALayer layer];
  pill.frame = CGRectMake(16, H - barPt - 64, W - 32, 48);
  pill.cornerRadius = 24;
  pill.backgroundColor = [NSColor colorWithWhite:1 alpha:0.12].CGColor;
  CALayer *glass = [CALayer layer];
  glass.contents = (__bridge id)symbolImage(@"magnifyingglass", 15, [NSColor colorWithWhite:0.85 alpha:1]);
  glass.frame = CGRectMake(18, 15, 18, 18);
  [pill addSublayer:glass];
  self.drawerSearchText = textLayer(self.query.length ? [self.query stringByAppendingString:@"|"] : @"Search apps", 15,
                                    [NSColor colorWithWhite:self.query.length ? 1 : 0.65 alpha:1], NSFontWeightRegular);
  self.drawerSearchText.alignmentMode = kCAAlignmentLeft;
  self.drawerSearchText.frame = CGRectMake(46, 14, W - 120, 20);
  [pill addSublayer:self.drawerSearchText];
  [d addSublayer:pill];
  NSArray<ShellApp *> *list = [self drawerApps];
  CGFloat icon = 52, cell = (W - 16) / 4;
  for (NSUInteger i = 0; i < list.count; i++) {
    CGFloat cx = 8 + cell * (i % 4) + cell / 2;
    CGFloat top = H - barPt - 100 - (i / 4) * (icon + 42);
    [self place:list[i] in:d center:CGPointMake(cx, top - icon / 2) size:icon label:YES];
  }
  if (!list.count) {
    CATextLayer *none = textLayer(@"No apps match", 14, [NSColor colorWithWhite:0.7 alpha:1], NSFontWeightRegular);
    none.frame = CGRectMake(0, H - barPt - 140, W, 20);
    [d addSublayer:none];
  }
  [CATransaction commit];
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
      if (to.state == AppStopped) {
        [self launch:to];
        to.background = YES;
      }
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
    else [self open:to];
  } else if ([w[0] isEqualToString:@"result"] && w.count == 4) {
    NSArray *r = self.requests[@(w[1].intValue)];
    if (!r || r[2] != a) return;  // not a request this app was given
    [self answer:w[1].intValue code:w[2].intValue data:w[3]];
    // The activity that answered finished: as in its caller's task on a device, the caller comes back.
    ShellApp *caller = a.caller;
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
      if (to.state == AppStopped) {
        [self launch:to];
        to.background = YES;  // sent `home` once it is up (attach)
      }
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

// One app's activity over another's, as an activity started in the same task: the new one slides in from the right
// edge and fades in over the old one, which drifts a little left under it; going back (BACK) reverses it. Android's
// own activity transition, not the launcher's open from an icon.
- (void)cross:(ShellApp *)to from:(ShellApp *)from back:(BOOL)back {
  if (!to || to == from) return;
  [self hideRecents];
  [self hideDrawer:NO];
  self.front = to;
  to.lastUsed = nowMs();
  self.mode = ModeApp;
  if (!to.layer) {
    to.layer = [CALayer layer];
    to.layer.contentsGravity = kCAGravityResizeAspectFill;
    to.layer.backgroundColor = [NSColor colorWithCalibratedRed:0.11 green:0.13 blue:0.15 alpha:1].CGColor;
    to.layer.masksToBounds = YES;
  }
  if (!to.last && !to.splash) {
    to.splash = [self iconLayer:to size:96];
    [to.layer addSublayer:to.splash];
  }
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
  if (from && !from.background) {
    from.background = YES;
    [self send:from command:@"home"];
  }
  if (to.state == AppStopped) {
    [self launch:to];
  } else if (to.background) {
    to.background = NO;
    [self send:to command:@"resume"];
  }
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
  return CGRectMake(self.W / 2 - 28, self.H / 2 - 28, 56, 56);
}

// Brings an app to the front: started if it is not running (a warm launch from the standby pool), shown again if it
// is (`resume`, its last frame already on its layer). The layer grows out of the icon, as a launcher's opening does.
- (void)open:(ShellApp *)a {
  if (!a) return;
  ShellApp *old = self.front;
  if (old && old != a && self.mode == ModeApp) [self background:old animated:NO];
  BOOL fromCard = self.mode == ModeRecents;
  CGRect from = fromCard ? [self recentsCardFrame:a] : [self iconFrameFor:a];
  CGFloat fromRadius = fromCard ? 18 : from.size.width / 2;
  if (fromCard) {
    // The other cards, labels and the dim fade out under the growing card, rather than vanish as it starts.
    CALayer *r = self.recentsLayer, *dim = self.dimLayer;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
      if (self.mode != ModeRecents) {
        [self hideRecents];
        r.opacity = 1;
        dim.opacity = 1;
      }
    }];
    fade(r, 1, 0, 0, 0.15);
    fade(dim, 1, 0, 0, 0.22);
    [CATransaction commit];
  } else {
    [self hideRecents];
  }
  [self hideDrawer:NO];
  self.front = a;
  a.lastUsed = nowMs();
  self.mode = ModeApp;
  BOOL fresh = a.layer == nil;
  if (fresh) {
    a.layer = [CALayer layer];
    a.layer.contentsGravity = kCAGravityResizeAspectFill;
    a.layer.backgroundColor = [NSColor colorWithCalibratedRed:0.11 green:0.13 blue:0.15 alpha:1].CGColor;
    a.layer.masksToBounds = YES;
  }
  if (!a.last && !a.splash) {
    a.splash = [self iconLayer:a size:96];
    [a.layer addSublayer:a.splash];
  }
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
  if (a.state == AppStopped) {
    [self launch:a];
  } else if (a.background) {
    a.background = NO;
    [self send:a command:@"resume"];
  }
  [self sampleBars:a force:YES];
  [self updateBars];  // the bars as the app last had them, until the poll below says otherwise
  [self pollBars];
}

// The app goes to the background: `home` (onPause, onStop, onTrimMemory(UI_HIDDEN)); its process stays.
- (void)background:(ShellApp *)a animated:(BOOL)animated {
  if (!a) return;
  if (!a.background) {
    a.background = YES;
    [self send:a command:@"home"];
  }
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
  ShellApp *a = self.mode == ModeApp ? self.front : nil;
  BOOL covered = self.mode == ModeDrawer || self.mode == ModeRecents;
  [self hideRecents];
  [self hideDrawer:animated];
  self.mode = ModeHome;
  [self layoutHome];
  // Home's content was hidden under the drawer or recents: the new layers fade in rather than appear at once.
  if (covered && animated) {
    NSArray<CALayer *> *ls = self.homeLayer.sublayers;
    for (NSUInteger i = 1; i < ls.count; i++) fade(ls[i], 0, 1, 0, 0.2);
  }
  if (a) [self background:a animated:animated];
  [self updateBars];
}

- (void)showDrawer {
  if (self.mode == ModeApp && self.front) [self background:self.front animated:NO];
  [self hideRecents];
  // Up from where the finger left it (a swipe up on home moves it along: drawerDrag), else from below the screen.
  BOOL dragged = self.mode == ModeHome && !self.drawerLayer.hidden;
  CGFloat fromY = dragged ? self.drawerLayer.position.y : self.H / 2 - self.H;
  self.mode = ModeDrawer;
  self.query = @"";
  if (!dragged) [self layoutDrawer];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  self.drawerLayer.hidden = NO;
  self.drawerLayer.position = CGPointMake(self.W / 2, self.H / 2);
  [CATransaction commit];
  double secs = 0.25 * MAX(0.4, (self.H / 2 - fromY) / self.H);  // what is left of the way, at the same speed
  CABasicAnimation *m = [CABasicAnimation animationWithKeyPath:@"position.y"];
  m.fromValue = @(fromY);
  m.toValue = @(self.H / 2);
  m.duration = secs;
  m.timingFunction = standard();
  [self.drawerLayer addAnimation:m forKey:@"slide"];
  [self homeContent:0 secs:secs];
  [self updateBars];
}

// Home's content behind the drawer, faded by how far up the drawer is (0 hidden, 1 shown): at 0.97 opacity the
// drawer still showed the date through its search field and the dock under its last row.
- (void)homeContent:(float)shown secs:(double)secs {
  NSArray<CALayer *> *ls = self.homeLayer.sublayers;
  for (NSUInteger i = 1; i < ls.count; i++) {
    if (secs > 0) fade(ls[i], ls[i].presentationLayer ? ls[i].presentationLayer.opacity : ls[i].opacity, shown, 0, secs);
    else {
      [CATransaction begin];
      [CATransaction setDisableActions:YES];
      ls[i].opacity = shown;
      [CATransaction commit];
    }
  }
}

// A swipe up on home brings the drawer up with the finger (DY: how far up, in points).
- (void)drawerDrag:(CGFloat)dy {
  CGFloat up = MAX(0, MIN(self.H, dy));
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  if (self.drawerLayer.hidden) {
    self.query = @"";
    [self layoutDrawer];
    self.drawerLayer.hidden = NO;
  }
  self.drawerLayer.position = CGPointMake(self.W / 2, self.H / 2 - self.H + up);
  [CATransaction commit];
  [self homeContent:(float)MAX(0, 1 - 1.6 * up / self.H) secs:0];
}

- (void)hideDrawer:(BOOL)animated {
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

- (NSArray<ShellApp *> *)recentApps {
  NSMutableArray *list = [NSMutableArray array];
  for (ShellApp *a in self.apps)
    if (a.state != AppStopped && a.lastUsed) [list addObject:a];  // (one only started for a bound service: never shown)
  [list sortUsingComparator:^NSComparisonResult(ShellApp *x, ShellApp *y) {
    return x.lastUsed < y.lastUsed ? NSOrderedAscending : x.lastUsed > y.lastUsed ? NSOrderedDescending : NSOrderedSame;
  }];
  return list;  // oldest first: the most recent is the rightmost card, the one centered when recents opens
}

- (CGSize)cardSize {
  return CGSizeMake(self.W * 0.64, self.H * 0.64);
}

- (CGRect)recentsCardFrame:(ShellApp *)a {
  NSArray *list = [self recentApps];
  NSUInteger i = [list indexOfObject:a];
  CGSize s = [self cardSize];
  if (i == NSNotFound) return CGRectMake((self.W - s.width) / 2, (self.H - s.height) / 2, s.width, s.height);
  CGFloat gap = 18, x = self.W / 2 - s.width / 2 + ((CGFloat)i - (CGFloat)(list.count - 1)) * (s.width + gap) + self.recentsOffset;
  return CGRectMake(x, (self.H - s.height) / 2 + 10, s.width, s.height);
}

- (void)showRecents {
  ShellApp *a = self.mode == ModeApp ? self.front : nil;
  CGRect from = self.released ? self.releasedFrame : self.rootLayer.bounds;
  CGFloat fromRadius = self.released ? self.releasedRadius : 0;
  self.released = NO;
  if (a && !a.background) {
    a.background = YES;
    [self send:a command:@"home"];
  }
  [self hideDrawer:NO];
  self.mode = ModeRecents;
  self.recentsOffset = 0;
  self.dimLayer.hidden = NO;
  self.recentsLayer.hidden = NO;
  [self homeContentShown:NO];
  // From an app, its window becomes its card: it moves from where it is (the finger's place after a gesture) to the
  // card's, above the cards, which fade in around it; from home, the cards come in from a little larger.
  [self layoutRecents:a == nil];
  if (a.layer && !a.layer.hidden) {
    CALayer *l = a.layer;
    double secs = 0.28;
    // The app's own card waits under the moving window until it arrives: fading in at its place meanwhile, it showed
    // as a second card beside the moving one.
    CALayer *card = nil;
    for (CALayer *c in self.recentsLayer.sublayers)
      if ([c.name isEqualToString:a.key]) card = c;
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
    morph(l, from, fromRadius, [self recentsCardFrame:a], 18, secs, standard());
    [CATransaction commit];
  }
  [self updateBars];
}

- (void)hideRecents {
  [self homeContentShown:YES];
  self.dimLayer.hidden = YES;
  self.recentsLayer.hidden = YES;
  self.recentsLayer.sublayers = nil;
}

// Each running app's card shows its last frame: the surface on its layer, no copy and no new frame from the app.
- (void)layoutRecents:(BOOL)animated {
  CALayer *r = self.recentsLayer;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  r.sublayers = nil;
  NSArray<ShellApp *> *list = [self recentApps];
  if (!list.count) {
    CATextLayer *none = textLayer(@"No recent items", 15, [NSColor colorWithWhite:0.85 alpha:1], NSFontWeightRegular);
    none.frame = CGRectMake(0, self.H / 2 - 10, self.W, 20);
    [r addSublayer:none];
  }
  for (ShellApp *a in list) {
    CGRect f = [self recentsCardFrame:a];
    CALayer *card = [CALayer layer];
    card.frame = f;
    card.cornerRadius = 18;
    card.masksToBounds = YES;
    card.backgroundColor = [NSColor colorWithCalibratedRed:0.11 green:0.13 blue:0.15 alpha:1].CGColor;
    card.contentsGravity = kCAGravityResizeAspectFill;
    if (a.last) {
      card.contents = (__bridge id)a.last;
    } else {  // no picture yet (still starting): its icon, as its splash shows it
      CALayer *mark = [self iconLayer:a size:56];
      mark.position = CGPointMake(f.size.width / 2, f.size.height / 2);
      [card addSublayer:mark];
    }
    card.name = a.key;
    [r addSublayer:card];
    CALayer *icon = [self iconLayer:a size:26];
    icon.position = CGPointMake(CGRectGetMidX(f) - 30, CGRectGetMaxY(f) + 22);
    [r addSublayer:icon];
    CATextLayer *t = textLayer(a.label, 13, NSColor.whiteColor, NSFontWeightMedium);
    t.alignmentMode = kCAAlignmentLeft;
    t.frame = CGRectMake(CGRectGetMidX(f) - 12, CGRectGetMaxY(f) + 14, 120, 18);
    [r addSublayer:t];
  }
  if (list.count) {
    CGRect first = [self recentsCardFrame:list[0]];
    CATextLayer *clear = textLayer(@"Clear all", 14, NSColor.whiteColor, NSFontWeightMedium);
    clear.frame = CGRectMake(first.origin.x - 110, self.H / 2 - 9, 90, 20);
    clear.name = @"clear";
    [r addSublayer:clear];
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
  }
}

#pragma mark Bars

// The front app's bars: whether its status icons and the gesture handle are dark (a light app bar), and whether it
// went to the background itself (Back on its root activity moves its task back, as Android 12 and later do).
- (void)pollBars {
  ShellApp *a = self.front;
  if (!a || a.state != AppRunning || self.mode != ModeApp) return;
  int port = a.port;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSString *r = ctl(port, @"sysbars", 1000);
    if (!r) return;
    dispatch_async(dispatch_get_main_queue(), ^{
      // A backgrounded instance has no bars to report (both answer light): the app keeps the ones it last had, so
      // reopening it does not show white icons over a light app until the next poll.
      if ([r containsString:@"hidden=none"]) {
        a.darkStatus = [r containsString:@"darkStatus=1"];
        a.darkNav = [r containsString:@"darkNav=1"];
      }
      // An answer within a second of a `resume` may have been read before it (another connection): later polls tell.
      if ([r containsString:@"hidden=home"] && self.front == a && self.mode == ModeApp && !a.background &&
          CACurrentMediaTime() - a.resumedAt > 1.0) {
        a.background = YES;  // it went itself: no `home` to send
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

typedef NS_ENUM(int, Gesture) { GNone, GApp, GNav, GEdgeBack, GHome, GDrawer, GRecents };
static Gesture gesture;
static CGPoint downAt, lastAt;
static int64_t downMs, lastMoveMs;

- (void)pointerDown:(CGPoint)p {
  downAt = lastAt = p;
  downMs = lastMoveMs = nowMs();
  gesture = GNone;
  switch (self.mode) {
    case ModeApp:
      if (p.y < barPt) gesture = GNav;
      else if (p.x < 12 || p.x > self.W - 12) gesture = GEdgeBack;
      else {
        gesture = GApp;
        CGPoint d = [self device:p];
        [self send:self.front command:[NSString stringWithFormat:@"touch down %.1f %.1f", d.x, d.y]];
      }
      break;
    case ModeHome: gesture = p.y < barPt ? GNav : GHome; break;
    case ModeDrawer: gesture = GDrawer; break;
    case ModeRecents: gesture = p.y < barPt ? GNav : GRecents; break;
  }
}

- (void)pointerMove:(CGPoint)p {
  if (hypot(p.x - lastAt.x, p.y - lastAt.y) > 2) lastMoveMs = nowMs();
  CGFloat stepX = p.x - lastAt.x;
  lastAt = p;
  CGFloat dy = p.y - downAt.y;
  if (gesture == GApp) {
    CGPoint d = [self device:p];
    [self send:self.front command:[NSString stringWithFormat:@"touch move %.1f %.1f", d.x, d.y]];
  } else if (gesture == GNav && self.mode == ModeApp && self.front.layer) {
    // The app's screen follows the finger and shrinks, as the gesture's preview does: to about a recents card's size
    // by the time the finger has gone a third of the way up, staying whole on screen (rising by 0.6 of the finger's
    // way, a held card had its top cut off by the window's edge).
    CGFloat t = MAX(0, MIN(1, dy / (self.H * 0.6)));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CATransform3D m = CATransform3DMakeTranslation(p.x - downAt.x, dy * 0.3, 0);
    self.front.layer.transform = CATransform3DScale(m, 1 - 0.55 * t, 1 - 0.55 * t, 1);
    self.front.layer.cornerRadius = 24 * t * 2;
    [CATransaction commit];
  } else if (gesture == GHome && dy > 8) {
    [self drawerDrag:dy - 8];
  } else if (gesture == GRecents && fabs(p.x - downAt.x) > fabs(p.y - downAt.y)) {
    self.recentsOffset += stepX;  // cards follow a sideways drag
    [self layoutRecents:NO];
  }
}

- (void)pointerUp:(CGPoint)p {
  CGFloat dx = p.x - downAt.x, dy = p.y - downAt.y;
  BOOL tap = hypot(dx, dy) < 8;
  int64_t held = nowMs() - lastMoveMs;
  switch (gesture) {
    case GApp: {
      CGPoint d = [self device:p];
      [self send:self.front command:[NSString stringWithFormat:@"touch up %.1f %.1f", d.x, d.y]];
      break;
    }
    case GNav: {
      // The card the finger dragged, as it is on screen, as a plain frame: what follows starts there.
      CALayer *l = self.mode == ModeApp ? self.front.layer : nil;
      if (l) {
        CGFloat scale = l.transform.m11;
        CGRect seen = l.frame;  // the transformed layer's frame is the box it covers on screen
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        l.transform = CATransform3DIdentity;
        l.frame = seen;
        l.cornerRadius = l.cornerRadius * scale;
        [CATransaction commit];
        self.released = YES;
        self.releasedFrame = seen;
        self.releasedRadius = l.cornerRadius;
      }
      if (dy > 60 && held > 250) [self showRecents];  // up and hold: recents
      else if (dy > 60) [self goHome:YES];             // up: home
      else if (fabs(dx) > 60) [self switchToPrevious];  // along the bar: the previous app
      if (self.released && l && self.mode == ModeApp) {  // not far enough: the window settles back
        morph(l, self.releasedFrame, self.releasedRadius, self.rootLayer.bounds, 0, 0.25, standard());
      }
      self.released = NO;
      break;
    }
    case GEdgeBack:
      if (fabs(dx) > 30) [self back];
      else if (tap && self.front) {
        CGPoint d = [self device:p];
        [self send:self.front command:[NSString stringWithFormat:@"tap %.1f %.1f", d.x, d.y]];
      }
      break;
    case GHome:
      if (dy > 60) [self showDrawer];
      else if (!self.drawerLayer.hidden) [self hideDrawer:YES];  // not far enough: it goes back down
      else if (tap) [self tapIcon:downAt prefix:@"home"];
      break;
    case GDrawer:
      if (dy < -60) [self goHome:YES];
      else if (tap) [self tapIcon:downAt prefix:@"drawer"];
      break;
    case GRecents:
      [self recentsUp:p dx:dx dy:dy tap:tap];
      break;
    case GNone: break;
  }
  gesture = GNone;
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

- (void)recentsUp:(CGPoint)p dx:(CGFloat)dx dy:(CGFloat)dy tap:(BOOL)tap {
  for (CALayer *l in self.recentsLayer.sublayers) {
    if (!CGRectContainsPoint(l.frame, downAt)) continue;
    if ([l.name isEqualToString:@"clear"]) {
      if (tap) {
        for (ShellApp *a in [self recentApps]) [self closeApp:a];
        [self goHome:NO];
      }
      return;
    }
    ShellApp *a = [self appNamed:l.name];
    if (!a) continue;
    if (dy > 80) {  // a card swiped up: the app's process ends, as a device's recents does
      [CATransaction begin];
      [CATransaction setAnimationDuration:0.2];
      l.position = CGPointMake(l.position.x, l.position.y + self.H);
      [CATransaction commit];
      [self closeApp:a];
      return;
    }
    if (tap) [self open:a];
    else [self layoutRecents:NO];
    return;
  }
  if (tap) [self goHome:YES];  // outside the cards
  else [self layoutRecents:NO];
}

- (void)switchToPrevious {
  NSArray<ShellApp *> *list = [self recentApps];
  if (list.count < 2 && !(list.count == 1 && list[0] != self.front)) return;
  for (NSInteger i = (NSInteger)list.count - 1; i >= 0; i--) {
    if (list[i] != self.front) {
      [self open:list[i]];
      return;
    }
  }
}

- (void)back {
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

#pragma mark Control port

- (NSString *)state {
  NSMutableArray *parts = [NSMutableArray array];
  for (ShellApp *a in self.apps) {
    NSString *st = a.state == AppStopped ? @"stopped" : a.state == AppStarting ? @"starting" : a.background ? @"background" : @"running";
    [parts addObject:[NSString stringWithFormat:@"%@:%@:%d:%d", a.key, st, a.port, a.fps]];
  }
  NSArray *modes = @[ @"home", @"app", @"recents", @"drawer" ];
  return [NSString stringWithFormat:@"mode=%@ front=%@ apps=%@", modes[self.mode], self.mode == ModeApp ? self.front.key : @"-",
                                    [parts componentsJoinedByString:@","]];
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
  if ([c isEqualToString:@"open"] || [c isEqualToString:@"close"] || [c isEqualToString:@"fps"] || [c isEqualToString:@"shown"]) {
    // The name is the rest of the line: an app's name can have spaces.
    NSString *name = a.count > 1 ? [[a subarrayWithRange:NSMakeRange(1, a.count - 1)] componentsJoinedByString:@" "] : @"";
    ShellApp *app = name.length ? [self appNamed:name] : nil;
    if (!app) return [NSString stringWithFormat:@"error: no app %@", name];
    if ([c isEqualToString:@"open"]) return [self open:app], @"ok";
    if ([c isEqualToString:@"close"]) return [self closeApp:app], @"ok";
    if ([c isEqualToString:@"shown"]) return [NSString stringWithFormat:@"%lld", (long long)app.shown];
    return [NSString stringWithFormat:@"%d", app.fps];
  }
  if ([c isEqualToString:@"tap"] && a.count >= 3) {
    CGPoint p = [self fromDevice:a[1].doubleValue y:a[2].doubleValue];
    [self pointerDown:p];
    [self pointerUp:p];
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
static NSString *swipe(NSArray<NSString *> *a) {
  if (a.count < 5) return @"error: swipe X1 Y1 X2 Y2 [MS] [HOLD_MS]";
  double x1 = a[1].doubleValue, y1 = a[2].doubleValue, x2 = a[3].doubleValue, y2 = a[4].doubleValue;
  int ms = a.count > 5 ? a[5].intValue : 300, hold = a.count > 6 ? a[6].intValue : 0;
  int steps = MAX(2, ms / 8);
  for (int i = 0; i <= steps; i++) {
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
          if ([line hasPrefix:@"swipe"]) {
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
  NSRect frame = NSMakeRect(0, 0, devW / 2.0, devH / 2.0);
  self.window = [[NSWindow alloc] initWithContentRect:frame
                                            styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                                                      NSWindowStyleMaskResizable
                                              backing:NSBackingStoreBuffered
                                                defer:NO];
  self.window.title = @"apksim";
  self.window.contentAspectRatio = frame.size;
  self.window.delegate = self;
  self.view = [[ShellView alloc] initWithFrame:frame];
  self.view.wantsLayer = YES;
  self.window.contentView = self.view;
  self.rootLayer = self.view.layer;
  self.iconFrames = [NSMutableDictionary dictionary];
  [self buildLayers];
  [self layout];
  [self.window center];
  [self.window makeKeyAndOrderFront:nil];
  [self.window makeFirstResponder:self.view];
  [NSApp activateIgnoringOtherApps:YES];
  [NSTimer scheduledTimerWithTimeInterval:1.0 repeats:YES block:^(NSTimer *t) {
    [self tick];
  }];
  // The pool's first standby boots now, while the home screen is up, so the first app opened launches warm.
  NSString *launcher = [root stringByAppendingPathComponent:@"apksim"];
  const char *pool = getenv("APKSIM_STANDBYS") ?: "2";
  const char *argv[] = {launcher.UTF8String, "--spawn-standby", "", pool, NULL};
  pid_t pid;
  if (spawnClean(&pid, argv, NULL) == 0) {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
      int st;
      waitpid(pid, &st, 0);
    });
  }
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
  } else if (shell.mode == ModeRecents) {
    shell.recentsOffset += e.scrollingDeltaX ?: e.scrollingDeltaY;
    [shell layoutRecents:NO];
  }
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
    NSMutableArray<NSString *> *apks = [NSMutableArray array];
    for (int i = 1; i < argc; i++) {
      NSString *a = [NSString stringWithUTF8String:argv[i]];
      if ([a isEqualToString:@"--root"] && i + 1 < argc) root = [NSString stringWithUTF8String:argv[++i]];
      else if ([a isEqualToString:@"--cache"] && i + 1 < argc) cacheDir = [NSString stringWithUTF8String:argv[++i]];
      else if ([a isEqualToString:@"--control"] && i + 1 < argc) {
        NSString *p = [NSString stringWithUTF8String:argv[++i]];
        int port = p.intValue;
        if ([p isEqualToString:@"auto"]) port = 0;
        else if (port < 1 || port > 65535 || ![p isEqualToString:[NSString stringWithFormat:@"%d", port]]) {
          fprintf(stderr, "apksim-shell: --control takes a port (1-65535) or auto, not %s\n", p.UTF8String);
          return 2;
        }
        shell.controlPort = port;
      } else if ([a isEqualToString:@"--size"] && i + 1 < argc) {
        if (sscanf(argv[++i], "%dx%d", &devW, &devH) != 2 || devW < 100 || devH < 100) {
          fprintf(stderr, "apksim-shell: --size takes WIDTHxHEIGHT in device pixels\n");
          return 2;
        }
      } else if ([a hasPrefix:@"--"]) {
        fprintf(stderr, "apksim-shell: unknown option %s\n", a.UTF8String);
        return 2;
      } else [apks addObject:a];
    }
    if (!root || !cacheDir || !apks.count) {
      fprintf(stderr, "usage: apksim-shell --root APKSIM_FOLDER --cache DIR [--control PORT|auto] [--size WxH] APK...\n");
      return 2;
    }
    [[NSFileManager defaultManager] createDirectoryAtPath:cacheDir withIntermediateDirectories:YES attributes:nil error:nil];
    logDir = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"apksim-shell-%d", getpid()]];
    [[NSFileManager defaultManager] createDirectoryAtPath:logDir withIntermediateDirectories:YES attributes:nil error:nil];
    fprintf(stderr, "[apksim] shell logs in %s\n", logDir.UTF8String);
    NSMutableDictionary<NSString *, NSNumber *> *seen = [NSMutableDictionary dictionary];
    for (NSString *apk in apks) {
      ShellApp *a = [ShellApp new];
      a.apk = apk;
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
      uint32_t h = 2166136261u;
      for (const char *c = abs.stringByStandardizingPath.UTF8String; *c; c++) h = (h ^ (uint8_t)*c) * 16777619u;
      NSString *safe = [[a.name componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet] componentsJoinedByString:@"_"];
      a.cacheKey = [NSString stringWithFormat:@"%@-%08x", safe, h];
      [shell loadCachedIcon:a];
      [shell.apps addObject:a];
    }
    // Opened apps start from the standby pool: one per app, two at least and four at most, unless asked otherwise.
    if (!getenv("APKSIM_STANDBYS")) {
      char n[8];
      snprintf(n, sizeof n, "%d", (int)MAX(2, MIN(4, apks.count)));
      setenv("APKSIM_STANDBYS", n, 1);
    }
    NSApplication *app = [NSApplication sharedApplication];
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    app.delegate = shell;
    buildMenus();
    [app run];
  }
  return 0;
}
