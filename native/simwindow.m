// Native host window: a plain Cocoa window whose layer shows IOSurface frames, so a frame reaches the
// compositor with one memcpy and no toolkit in between. Input goes into a queue the Java side polls.
#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <IOSurface/IOSurface.h>
#import <Metal/Metal.h>
#import <AVFoundation/AVFoundation.h>
#import <CoreVideo/CoreVideo.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <AuthenticationServices/AuthenticationServices.h>
#include <dlfcn.h>
#include <jni.h>
#include <pthread.h>
#include <stdatomic.h>
#import "canvas.h"

enum { EV_DOWN = 0, EV_UP = 1, EV_MOVE = 2, EV_WHEEL = 3, EV_BACK = 4, EV_CLOSE = 5, EV_CHAR = 6, EV_KEY = 7, EV_COMMAND = 8,
       EV_TOUCH2_CENTRE = 9, EV_TOUCH2_DOWN = 10, EV_TOUCH2_MOVE = 11, EV_TOUCH2_UP = 12, EV_RESIZE = 13 };
typedef struct { int type; float x, y, v; uint64_t nanos; } Event;  // nanos: when it came, on CLOCK_UPTIME_RAW

#define QUEUE_SIZE 4096
static Event queue[QUEUE_SIZE];
static int qHead, qTail;
static int mouseDown, pairDown;  // releases owed, including presses already polled
static pthread_mutex_t qLock = PTHREAD_MUTEX_INITIALIZER;
// Counts events posted, so a Java thread can sleep until the next one (nativeWaitInput) and wake Host's idle loop.
static pthread_cond_t qPosted = PTHREAD_COND_INITIALIZER;
static long qSeq;

static void post(int type, float x, float y, float v) {
  pthread_mutex_lock(&qLock);
  // Only the newest size matters to a resize: one still waiting takes it (a drag posts one per pixel moved, and each
  // is a reconfiguration of the app: replayed one by one they ran for half a minute after a 2 s drag, each snapping
  // the window back to its stale size). It keeps its place among the input around it, and a drag's end stays an end.
  if (type == EV_RESIZE) {
    for (int i = qHead; i != qTail; i = (i + 1) % QUEUE_SIZE) {
      if (queue[i].type != EV_RESIZE) continue;
      queue[i].x = x;
      queue[i].y = y;
      if (v != 0) queue[i].v = v;
      qSeq++;
      pthread_cond_broadcast(&qPosted);
      pthread_mutex_unlock(&qLock);
      return;
    }
  }
  // Host polls one event per input turn. Keep a drag current when rendering falls behind,
  // and leave room for the release. Never coalesce across a key, a new contact or a lift.
  // A matching scroll burst leaves three slots for CENTRE, DOWN and UP. Even a key
  // or a direction change cannot spend a slot reserved for an accepted press.
  int room = QUEUE_SIZE - 1 - (qTail + QUEUE_SIZE - qHead) % QUEUE_SIZE;
  int owed = mouseDown + pairDown;
  int press = type == EV_DOWN || type == EV_TOUCH2_DOWN;
  int release = (type == EV_UP && mouseDown) || (type == EV_TOUCH2_UP && pairDown);
  int crowded = room <= owed;
  int prev = (qTail + QUEUE_SIZE - 1) % QUEUE_SIZE;
  int next = (qTail + 1) % QUEUE_SIZE;
  if (crowded && (type == EV_MOVE || type == EV_TOUCH2_MOVE) && qHead != qTail && queue[prev].type == type) {
    queue[prev] = (Event){type, x, y, v, clock_gettime_nsec_np(CLOCK_UPTIME_RAW)};
  } else if (room <= 3 && type == EV_WHEEL && qHead != qTail && queue[prev].type == EV_WHEEL &&
             queue[prev].x == x && queue[prev].y == y && (queue[prev].v > 0) == (v > 0)) {
    // A trackpad can outrun Host and leave the next press behind a whole scroll. Wheel
    // events carry deltas. Sum only queued ticks at the same point in the same direction.
    queue[prev].v += v;
  } else if (release || room > owed + press) {
    if (type == EV_DOWN || type == EV_UP) mouseDown = type == EV_DOWN;
    if (type == EV_TOUCH2_DOWN || type == EV_TOUCH2_UP) pairDown = type == EV_TOUCH2_DOWN;
    queue[qTail] = (Event){type, x, y, v, clock_gettime_nsec_np(CLOCK_UPTIME_RAW)};
    qTail = next;
  }
  qSeq++;
  pthread_cond_broadcast(&qPosted);
  pthread_mutex_unlock(&qLock);
}

// Waits up to timeoutMs for an event posted after `seen` (a value it returned before); returns the current count.
JNIEXPORT jlong JNICALL Java_dev_apksim_SimWindow_nativeWaitInput(JNIEnv *env, jclass c, jlong seen, jint timeoutMs) {
  pthread_mutex_lock(&qLock);
  if (qSeq == seen) {
    struct timespec rel = {timeoutMs / 1000, (long)(timeoutMs % 1000) * 1000000L};
    pthread_cond_timedwait_relative_np(&qPosted, &qLock, &rel);
  }
  long now = qSeq;
  pthread_mutex_unlock(&qLock);
  return now;
}

#define SURFACES 3
static IOSurfaceRef surfaces[SURFACES];
static int nextSurface;
static int devW, devH;
static float deviceScale;
static CALayer *frameLayer;
static long commits;
// A skin (Skinning.java): the frame drawn around the screen. Sizes in device pixels; the screen is devW x devH at
// skinScreen in a frame of skinOuterW x skinOuterH. The window's content is then the frame, the screen view inside it.
static BOOL skinOn;
static int skinOuterW, skinOuterH, skinScreenX, skinScreenY, skinRadius, skinHole[4];
static CGImageRef skinFrame, skinMask;
static NSView *skinView;
static CALayer *skinFrameLayer, *skinMaskLayer, *skinHoleLayer, *skinHoleMaskLayer;
static NSView *simView;
static int outerW(void) { return skinOn ? skinOuterW : devW; }
static int outerH(void) { return skinOn ? skinOuterH : devH; }
// The display's vsync, from a CADisplayLink on the window's view. Host starts each frame just after one, as Android's
// Choreographer does, and it counts what reached the screen: a vsync without a new frame while frames are flowing is
// a frame the screen showed twice, and two frames before one vsync means the first was never seen.
static CADisplayLink *vsyncLink;
static double vsyncTarget, vsyncPeriod, vsyncSeen, lastFrameVsync;  // seconds, CACurrentMediaTime's clock
static long vsyncCommits;
static long vsShown, vsRepeated, vsReplaced, vsPendingRepeats;
static volatile int closeHides;  // SimWindow.closeHides: the close button hides the window (a viewer is attached)
static AVAssetWriter *recWriter;  // screen recording, below
static void recordFrame(IOSurfaceRef s);

static int pasteClipboard(void) {
  NSString *text = [[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString];
  int n = 0;
  for (NSUInteger i = 0; i < text.length; i++) {
    unichar ch = [text characterAtIndex:i];
    if (ch == '\n' || ch == '\r') continue;  // A copied password often carries a trailing newline.
    post(EV_CHAR, 0, 1, (float)ch);  // y 1: pasted (SimWindow.PASTED), which the flight recorder leaves out
    n++;
  }
  return n;
}

// ---------------------------------------------------------------- menu bar

// Menu items post EV_COMMAND with their tag; the Java side (DeviceControls.menuCommand) maps tags to control
// commands. Tags must match that table. Text an item asked for (Open URL) waits in pendingText.
enum {
  TAG_SCREENSHOT = 1, TAG_RECORD, TAG_SCREENSHOTS_FOLDER, TAG_HOME, TAG_LOCK, TAG_ROTATE_LEFT, TAG_ROTATE_RIGHT,
  TAG_APPEARANCE, TAG_TEXT_LARGER, TAG_TEXT_SMALLER, TAG_TEXT_DEFAULT, TAG_SLOW_ANIMATIONS, TAG_MEMORY, TAG_OPEN_URL,
  TAG_VOLUME_UP, TAG_VOLUME_DOWN, TAG_BACK, TAG_LOCALE, TAG_NOTIFICATION, TAG_LOCATION_CUSTOM, TAG_LOCATION_RUN,
  TAG_LOCATION_BIKE, TAG_LOCATION_DRIVE, TAG_LOCATION_NONE, TAG_BIOMETRICS_ENROLLED, TAG_BIOMETRICS_MATCH,
  TAG_BIOMETRICS_NOMATCH, TAG_LAYOUT_BOUNDS, TAG_A11Y_AUDIT, TAG_SOFT_KEYBOARD, TAG_DEVICE_PHONE, TAG_DEVICE_FOLDABLE,
  TAG_DEVICE_TABLET, TAG_DEVICE_DESKTOP, TAG_DEVICE_TV, TAG_NETWORK_ONLINE, TAG_NETWORK_OFFLINE, TAG_NETWORK_3G,
  TAG_NETWORK_LOSSY, TAG_STATUS_BAR, TAG_NAV_BAR, TAG_SAVE_REPLAY, TAG_CAMERA_OFF, TAG_CAMERA_PATTERN, TAG_CAMERA_IMAGE,
  TAG_SCREENSHOT_SKIN, TAG_DEVICE_PIXEL_FOLD, TAG_FOLD, TAG_WIFI, TAG_CELLULAR, TAG_DEVICE_GALAXY_S25,
  TAG_DEVICE_GALAXY_S25_PLUS, TAG_DEVICE_GALAXY_S25_ULTRA, TAG_DEVICE_GALAXY_A56, TAG_DEVICE_GALAXY_Z_FOLD7,
  TAG_DEVICE_GALAXY_Z_FLIP7, TAG_DEVICE_GALAXY_Z_TRIFOLD, TAG_SHOW_TAPS,
  // Device > Skin: None, then one item per stored skin (SimWindow.TAG_SKIN_FIRST).
  TAG_SKIN_FIRST = 200,
};
static NSMenu *skinMenu;
static BOOL keyboardHit(NSPoint p);  // the software keyboard, below
static void buildKeyboard(void);
static int keyboardPx;
static CALayer *bannerLayer;  // heads-up notification, below
static NSString *pendingText;
static NSMutableDictionary<NSNumber *, NSMenuItem *> *menuItems;
static BOOL pinnedForResize;  // the frame layer shows the last size's frame, unscaled, until the next present
static BOOL scriptedLive;  // a scripted drag (`window WxH MS`) is under way: treated as the user's live resize
static BOOL selfResizing;  // a resize this file asked for (zoom, nativeResize), not the user's
static float openScale;  // device pixels per point at actual size: the display's density
static NSWindow *simWindow;
static NSWindow *foldWindow;  // the fold animation's overlay while one runs (below)
static float foldScale;        // while a fold switches displays: the other display's zoom (device px per point; 0: none)
static int launchMode;  // --window, applied once NSApp has finished launching
static NSRunningApplication *launchedOver;  // the app that was frontmost when this one started

// How the window shows itself (--window, `window` command). FRONT is a normal app: shown, focused. The others never
// take focus from the app the user is in: NOFOCUS shows the window on top, BACKGROUND behind every other window,
// MINIMIZED in the Dock, HIDDEN not at all. The app runs the same in all of them (frames go to the window's layer;
// with no vsync from a hidden window Host paces on its 120 Hz grid). A click on the Dock icon shows it, focused.
enum { WIN_FRONT = 0, WIN_NOFOCUS, WIN_BACKGROUND, WIN_MINIMIZED, WIN_HIDDEN, WIN_CANVAS };
static CanvasLaunch *canvasLaunch;
static BOOL restoreCanvasWindow, canvasPreview, shareCanvasPreview;
static void presentCanvasSheets(void);
static BOOL hideWhenDeminiaturized, minimizeWhenUnhidden;
static void applyWindowMode(int mode) {
  hideWhenDeminiaturized = minimizeWhenUnhidden = NO;
  NSWindow *w = simWindow;
  if (!w) return;
  // A parked instance has no Dock tile and never becomes a regular app at launch. Bring the
  // native menus back with the selected window, and retire its Dock tile when it is put away.
  if (launchMode == WIN_CANVAS && mode == WIN_FRONT)
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
  // After Hide (Cmd+H) the whole app is hidden, its minimized windows' Dock tiles too. Unhiding finishes
  // asynchronously, and a window minimized meanwhile comes back visible: minimize it once the app is back
  // (applicationDidUnhide).
  if (mode != WIN_HIDDEN && NSApp.hidden) {
    [NSApp unhideWithoutActivation];
    if (mode == WIN_MINIMIZED) {
      minimizeWhenUnhidden = YES;
      return;
    }
  }
  if (mode != WIN_HIDDEN && mode != WIN_MINIMIZED && w.miniaturized) [w deminiaturize:nil];
  switch (mode) {
    case WIN_FRONT:
      [w makeKeyAndOrderFront:nil];
      // Activation is a request that macOS 14+ may refuse while another app is active (Android Studio's Start of an AVD):
      // the window then comes up in front at least, not behind that app's.
      [w orderFrontRegardless];
      [NSApp activateIgnoringOtherApps:YES];
      break;
    case WIN_NOFOCUS: [w orderFrontRegardless]; break;
    case WIN_BACKGROUND: [w orderBack:nil]; break;
    case WIN_MINIMIZED:
      if (!w.visible && !w.miniaturized) [w orderBack:nil];  // a window must be on screen to go to the Dock
      [w miniaturize:nil];
      break;
    case WIN_HIDDEN:
      // orderOut leaves a minimized window's Dock tile: bring it back first, and hide it once it is back
      // (windowDidDeminiaturize; deminiaturizing finishes asynchronously).
      if (w.miniaturized) {
        hideWhenDeminiaturized = YES;
        [w deminiaturize:nil];
      } else {
        [w orderOut:nil];
        if (launchMode == WIN_CANVAS) [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
      }
      break;
  }
  if (launchMode == WIN_CANVAS) {
    if (mode != WIN_HIDDEN && mode != WIN_MINIMIZED) presentCanvasSheets();
    canvasChanged();
  }
}

// Window > Float on Top (--float-on-top, `window float`): above other apps' windows, on every Space and beside
// full-screen apps (issue 701). Its sheets move with it, and menus, alerts and popovers have levels above a floating
// window's. A window on every Space cannot be a full-screen one itself, so one that is full-screen floats once it leaves
// (windowDidExitFullScreen). Setting a level shows no hidden window.
static BOOL floatOnTop;
// A test run's viewer (nativeOpenFixed): its edges do not drag, so no resize ever reaches the thread that presents.
static BOOL openFixed;
static NSMenuItem *floatItem;
static void applyFloat(void) {
  floatItem.state = floatOnTop ? NSControlStateValueOn : NSControlStateValueOff;
  NSWindow *w = simWindow;
  if (!w || (w.styleMask & NSWindowStyleMaskFullScreen)) return;
  NSWindowCollectionBehavior b = NSWindowCollectionBehaviorDefault;
  if (floatOnTop) {
    b = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    if (@available(macOS 13.0, *)) b |= NSWindowCollectionBehaviorCanJoinAllApplications;  // Stage Manager too
  }
  w.collectionBehavior = b;
  w.level = floatOnTop ? NSFloatingWindowLevel : NSNormalWindowLevel;
}

// The menu and its title are Cocoa's. A handoff bypasses the ordinary event queue:
// long runs of scripted input would otherwise keep a takeover behind the last key.
static NSMenuItem *inputOwnerItem, *inputActionItem;
static atomic_int inputRequest;
JNIEXPORT jint JNICALL Java_dev_apksim_SimWindow_nativeInputControl(JNIEnv *env, jclass c, jint owner) {
  static int shown = -1; // Host thread only
  int request = atomic_exchange(&inputRequest, 0);
  if (owner != shown) {
    shown = owner;
    dispatch_async(dispatch_get_main_queue(), ^{
      inputOwnerItem.title = owner == 3 ? @"Control: This Mac" : owner == 2 ? @"Control: Remote User" :
                             owner == 1 ? @"Control: Automation" : @"Control: Shared";
      inputActionItem.title = owner == 3 ? @"Return to Shared Control" : @"Take Control";
      inputActionItem.tag = owner == 3 ? 2 : 1;
      inputActionItem.enabled = YES;
      inputOwnerItem.hidden = inputActionItem.hidden = NO;
    });
  }
  return request;
}

@interface MenuTarget : NSObject <NSApplicationDelegate>
@end
static void setZoom(int how);
@implementation MenuTarget
- (void)inputControl:(NSMenuItem *)sender {
  sender.enabled = NO;
  atomic_store(&inputRequest, (int)sender.tag);
  pthread_mutex_lock(&qLock);
  qSeq++;
  pthread_cond_broadcast(&qPosted);
  pthread_mutex_unlock(&qLock);
}
- (void)fire:(NSMenuItem *)item { post(EV_COMMAND, (float)item.tag, 0, 0); }
- (void)zoom:(NSMenuItem *)item { setZoom((int)item.tag); }
- (void)toggleFloat:(NSMenuItem *)item {
  floatOnTop = !floatOnTop;
  applyFloat();
}
// Quit as closing the window does, so the app's main thread exits on its own path (it saves caches first).
- (void)quit:(id)sender { post(EV_CLOSE, 0, 0, 0); }
// The window server activates a newly launched regular app (one with a Dock icon) just after it finishes launching,
// whether or not it asks. So in a mode that must not take focus the app starts as an accessory app, which is not
// activated, and becomes a regular one here; should it be active anyway, it hands activation back.
- (void)applicationDidFinishLaunching:(NSNotification *)n {
  if (launchMode == WIN_CANVAS) {
    canvasJoin(canvasLaunch, simWindow, shareCanvasPreview, ^(BOOL show) {
      if (show || simWindow.visible || simWindow.miniaturized || NSApp.hidden) applyWindowMode(show ? WIN_FRONT : WIN_HIDDEN);
    }, openFixed ? NULL : ^{ [self quit:nil]; }, canvasPreview ? ^IOSurfaceRef(long *serial) {
      *serial = commits;
      return (__bridge IOSurfaceRef)frameLayer.contents;
    } : NULL);
    // Preserve a selected window across a process restart, without asking for activation on the user's behalf.
    if (restoreCanvasWindow) applyWindowMode(WIN_BACKGROUND);
    return;
  }
  if (launchMode != WIN_FRONT) [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
  applyWindowMode(launchMode);
  if (launchMode != WIN_FRONT && NSApp.active && launchedOver && !launchedOver.terminated) {
    if (@available(macOS 14.0, *)) [NSApp yieldActivationToApplication:launchedOver];
    [launchedOver activateWithOptions:0];
  }
}
- (void)applicationDidHide:(NSNotification *)n { canvasChanged(); }
- (void)applicationDidUnhide:(NSNotification *)n {
  if (minimizeWhenUnhidden) applyWindowMode(WIN_MINIMIZED);
  else if (launchMode == WIN_CANVAS) presentCanvasSheets();
  canvasChanged();
}
// A click on the Dock icon brings back a window that was hidden or minimized (--window hidden|minimized).
- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)visible {
  if (!simWindow.visible || simWindow.miniaturized) applyWindowMode(WIN_FRONT);
  return NO;
}
- (void)ask:(NSMenuItem *)item {
  NSAlert *a = [NSAlert new];
  BOOL url = item.tag == TAG_OPEN_URL, loc = item.tag == TAG_LOCATION_CUSTOM;
  a.messageText = url ? @"Open URL" : loc ? @"Custom Location" : @"Language and Region";
  a.informativeText = url ? @"Delivered to the app as a link tapped elsewhere would be."
                    : loc ? @"Latitude and longitude, in degrees." : @"A BCP 47 tag, such as fr-FR, ja or ar-EG.";
  NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 320, 24)];
  f.placeholderString = url ? @"https://example.com/path  or  myapp://screen" : loc ? @"37.3349, -122.0090" : @"en-US";
  a.accessoryView = f;
  [a addButtonWithTitle:url ? @"Open" : loc ? @"Set" : @"Change"];
  [a addButtonWithTitle:@"Cancel"];
  a.window.initialFirstResponder = f;
  if ([a runModal] == NSAlertFirstButtonReturn && f.stringValue.length) {
    @synchronized([MenuTarget class]) { pendingText = [f.stringValue copy]; }
    post(EV_COMMAND, (float)item.tag, 0, 0);
  }
}
@end
static MenuTarget *menuTarget;

static NSMenuItem *addItem(NSMenu *m, NSString *title, int tag, NSString *key, NSEventModifierFlags mods) {
  BOOL asks = tag == TAG_OPEN_URL || tag == TAG_LOCALE || tag == TAG_LOCATION_CUSTOM;
  NSMenuItem *i = [[NSMenuItem alloc] initWithTitle:title action:asks ? @selector(ask:) : @selector(fire:) keyEquivalent:key ?: @""];
  i.keyEquivalentModifierMask = mods;
  i.target = menuTarget;
  i.tag = tag;
  [m addItem:i];
  menuItems[@(tag)] = i;
  return i;
}

static NSMenu *submenu(NSMenu *bar, NSString *title) {
  NSMenuItem *top = [[NSMenuItem alloc] init];
  NSMenu *m = [[NSMenu alloc] initWithTitle:title];
  m.autoenablesItems = NO;
  top.submenu = m;
  [bar addItem:top];
  return m;
}

// The iOS Simulator's menus and shortcuts, where Android has the same thing.
static void buildMenus(NSMenu *bar) {
  menuTarget = [MenuTarget new];
  menuItems = [NSMutableDictionary dictionary];
  NSEventModifierFlags cmd = NSEventModifierFlagCommand, shift = NSEventModifierFlagShift, opt = NSEventModifierFlagOption;
  NSString *left = [NSString stringWithFormat:@"%C", (unichar)NSLeftArrowFunctionKey];
  NSString *right = [NSString stringWithFormat:@"%C", (unichar)NSRightArrowFunctionKey];
  NSMenu *file = submenu(bar, @"File");
  addItem(file, @"Save Screen", TAG_SCREENSHOT, @"s", cmd);
  addItem(file, @"Save Screen with Skin", TAG_SCREENSHOT_SKIN, @"s", cmd | opt);
  addItem(file, @"Record Screen", TAG_RECORD, @"r", cmd);
  addItem(file, @"Save Replay", TAG_SAVE_REPLAY, @"s", cmd | shift);
  addItem(file, @"Show Screenshots and Recordings", TAG_SCREENSHOTS_FOLDER, nil, 0);
  NSMenu *device = submenu(bar, @"Device");
  inputOwnerItem = [device addItemWithTitle:@"Control: Shared" action:nil keyEquivalent:@""];
  inputActionItem = [device addItemWithTitle:@"Take Control" action:@selector(inputControl:) keyEquivalent:@""];
  inputActionItem.target = menuTarget;
  inputOwnerItem.enabled = NO;
  inputOwnerItem.hidden = inputActionItem.hidden = YES; // visible only for a window with --control

  // The display's shape, as Android Studio's device picker; dragging the window's edges resizes it freely.
  NSMenuItem *typeItem = [[NSMenuItem alloc] initWithTitle:@"Device Type" action:nil keyEquivalent:@""];
  NSMenu *type = [[NSMenu alloc] initWithTitle:@"Device Type"];
  type.autoenablesItems = NO;
  addItem(type, @"Phone", TAG_DEVICE_PHONE, @"1", cmd | shift);
  addItem(type, @"Foldable", TAG_DEVICE_FOLDABLE, @"2", cmd | shift);
  addItem(type, @"Tablet", TAG_DEVICE_TABLET, @"3", cmd | shift);
  addItem(type, @"Desktop", TAG_DEVICE_DESKTOP, @"4", cmd | shift);
  addItem(type, @"TV", TAG_DEVICE_TV, @"5", cmd | shift);
  addItem(type, @"Pixel 10 Pro Fold", TAG_DEVICE_PIXEL_FOLD, @"6", cmd | shift);
  // Samsung's phones and its three ways of folding (a book, a clamshell, a tri-fold).
  [type addItem:[NSMenuItem separatorItem]];
  addItem(type, @"Galaxy S25", TAG_DEVICE_GALAXY_S25, nil, 0);
  addItem(type, @"Galaxy S25+", TAG_DEVICE_GALAXY_S25_PLUS, nil, 0);
  addItem(type, @"Galaxy S25 Ultra", TAG_DEVICE_GALAXY_S25_ULTRA, nil, 0);
  addItem(type, @"Galaxy A56", TAG_DEVICE_GALAXY_A56, nil, 0);
  addItem(type, @"Galaxy Z Fold7", TAG_DEVICE_GALAXY_Z_FOLD7, @"7", cmd | shift);
  addItem(type, @"Galaxy Z Flip7", TAG_DEVICE_GALAXY_Z_FLIP7, @"8", cmd | shift);
  addItem(type, @"Galaxy Z TriFold", TAG_DEVICE_GALAXY_Z_TRIFOLD, @"9", cmd | shift);
  typeItem.submenu = type;
  [device addItem:typeItem];
  // Stored skins (apksim skin list), filled in by the Java side (nativeSetSkinMenu).
  NSMenuItem *skinItem = [[NSMenuItem alloc] initWithTitle:@"Skin" action:nil keyEquivalent:@""];
  skinMenu = [[NSMenu alloc] initWithTitle:@"Skin"];
  skinMenu.autoenablesItems = NO;
  addItem(skinMenu, @"None", TAG_SKIN_FIRST, nil, 0);
  skinItem.submenu = skinMenu;
  [device addItem:skinItem];
  [device addItem:[NSMenuItem separatorItem]];
  addItem(device, @"Fold / Unfold", TAG_FOLD, @"f", cmd | shift);  // a folding device: cover display or inner display
  addItem(device, @"Rotate Left", TAG_ROTATE_LEFT, left, cmd);
  addItem(device, @"Rotate Right", TAG_ROTATE_RIGHT, right, cmd);
  [device addItem:[NSMenuItem separatorItem]];
  addItem(device, @"Back", TAG_BACK, nil, 0);
  addItem(device, @"Home", TAG_HOME, @"h", cmd | shift);
  addItem(device, @"Lock", TAG_LOCK, @"l", cmd);
  addItem(device, @"Volume Up", TAG_VOLUME_UP, @"=", cmd | opt);
  addItem(device, @"Volume Down", TAG_VOLUME_DOWN, @"-", cmd | opt);
  [device addItem:[NSMenuItem separatorItem]];
  addItem(device, @"Software Keyboard", TAG_SOFT_KEYBOARD, @"k", cmd);
  addItem(device, @"Status Bar", TAG_STATUS_BAR, nil, 0);
  addItem(device, @"Navigation Bar", TAG_NAV_BAR, nil, 0);
  NSMenu *features = submenu(bar, @"Features");
  addItem(features, @"Dark Appearance", TAG_APPEARANCE, @"a", cmd | shift);
  addItem(features, @"Larger Text", TAG_TEXT_LARGER, @"=", cmd | shift);
  addItem(features, @"Smaller Text", TAG_TEXT_SMALLER, @"-", cmd | shift);
  addItem(features, @"Default Text Size", TAG_TEXT_DEFAULT, @"0", cmd | shift);
  addItem(features, @"Language and Region…", TAG_LOCALE, nil, 0);
  NSMenuItem *locationItem = [[NSMenuItem alloc] initWithTitle:@"Location" action:nil keyEquivalent:@""];
  NSMenu *location = [[NSMenu alloc] initWithTitle:@"Location"];
  location.autoenablesItems = NO;
  addItem(location, @"None", TAG_LOCATION_NONE, nil, 0);
  addItem(location, @"Custom Location…", TAG_LOCATION_CUSTOM, nil, 0);
  addItem(location, @"City Run", TAG_LOCATION_RUN, nil, 0);
  addItem(location, @"City Bicycle Ride", TAG_LOCATION_BIKE, nil, 0);
  addItem(location, @"Freeway Drive", TAG_LOCATION_DRIVE, nil, 0);
  locationItem.submenu = location;
  [features addItem:locationItem];
  NSMenuItem *bioItem = [[NSMenuItem alloc] initWithTitle:@"Fingerprint" action:nil keyEquivalent:@""];
  NSMenu *bio = [[NSMenu alloc] initWithTitle:@"Fingerprint"];
  bio.autoenablesItems = NO;
  addItem(bio, @"Enrolled", TAG_BIOMETRICS_ENROLLED, nil, 0);
  addItem(bio, @"Matching Finger", TAG_BIOMETRICS_MATCH, @"m", cmd | opt);
  addItem(bio, @"Non-matching Finger", TAG_BIOMETRICS_NOMATCH, @"n", cmd | opt);
  bioItem.submenu = bio;
  [features addItem:bioItem];
  NSMenuItem *netItem = [[NSMenuItem alloc] initWithTitle:@"Network" action:nil keyEquivalent:@""];
  NSMenu *net = [[NSMenu alloc] initWithTitle:@"Network"];
  net.autoenablesItems = NO;
  addItem(net, @"Online", TAG_NETWORK_ONLINE, nil, 0);
  addItem(net, @"Offline", TAG_NETWORK_OFFLINE, nil, 0);
  addItem(net, @"3G", TAG_NETWORK_3G, nil, 0);
  addItem(net, @"Lossy", TAG_NETWORK_LOSSY, nil, 0);
  // The radios (Radios.java): checked while on; Java sets the check marks (DeviceControls.showRadios).
  [net addItem:[NSMenuItem separatorItem]];
  addItem(net, @"Wi-Fi", TAG_WIFI, nil, 0);
  addItem(net, @"Mobile Data", TAG_CELLULAR, nil, 0);
  netItem.submenu = net;
  [features addItem:netItem];
  // The fake camera's source (--camera fake; Cameras.java). Image File... opens the file panel from the Java side.
  NSMenuItem *camItem = [[NSMenuItem alloc] initWithTitle:@"Camera" action:nil keyEquivalent:@""];
  NSMenu *cam = [[NSMenu alloc] initWithTitle:@"Camera"];
  cam.autoenablesItems = NO;
  addItem(cam, @"Off", TAG_CAMERA_OFF, nil, 0);
  addItem(cam, @"Test Pattern", TAG_CAMERA_PATTERN, nil, 0);
  addItem(cam, @"Image File…", TAG_CAMERA_IMAGE, nil, 0);
  camItem.submenu = cam;
  [features addItem:camItem];
  [features addItem:[NSMenuItem separatorItem]];
  addItem(features, @"Open URL…", TAG_OPEN_URL, @"o", cmd | shift);
  NSMenu *window = submenu(bar, @"Window");
  if (launchMode == WIN_CANVAS) {
    NSMenuItem *park = [window addItemWithTitle:@"Return to Canvas" action:@selector(performClose:) keyEquivalent:@"w"];
    park.keyEquivalentModifierMask = cmd;
  }
  NSMenuItem *mini = [[NSMenuItem alloc] initWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
  mini.keyEquivalentModifierMask = cmd;
  [window addItem:mini];
  [window addItem:[NSMenuItem separatorItem]];
  NSString *zooms[] = {@"Actual Size", @"Fit Screen", @"Zoom In", @"Zoom Out"};
  NSString *keys[] = {@"1", @"3", @"=", @"-"};
  for (int i = 0; i < 4; i++) {
    NSMenuItem *z = [[NSMenuItem alloc] initWithTitle:zooms[i] action:@selector(zoom:) keyEquivalent:keys[i]];
    z.keyEquivalentModifierMask = cmd;
    z.target = menuTarget;
    z.tag = i;
    [window addItem:z];
  }
  [window addItem:[NSMenuItem separatorItem]];
  floatItem = [[NSMenuItem alloc] initWithTitle:@"Float on Top" action:@selector(toggleFloat:) keyEquivalent:@"t"];
  floatItem.keyEquivalentModifierMask = cmd | opt;
  floatItem.target = menuTarget;
  [window addItem:floatItem];
  NSMenu *debug = submenu(bar, @"Debug");
  addItem(debug, @"Slow Animations", TAG_SLOW_ANIMATIONS, @"t", cmd);
  addItem(debug, @"Simulate Memory Warning", TAG_MEMORY, @"m", cmd | shift);
  [debug addItem:[NSMenuItem separatorItem]];
  addItem(debug, @"Show Layout Bounds", TAG_LAYOUT_BOUNDS, nil, 0);
  addItem(debug, @"Show Taps", TAG_SHOW_TAPS, nil, 0);
  addItem(debug, @"Accessibility Audit", TAG_A11Y_AUDIT, nil, 0);
}

@interface SimView : NSView <NSWindowDelegate>
@end

@implementation SimView
- (void)vsync:(CADisplayLink *)link {
  long n = commits - vsyncCommits;
  vsyncCommits = commits;
  @synchronized([SimView class]) {
    vsyncSeen = link.timestamp;
    vsyncTarget = link.targetTimestamp;
    vsyncPeriod = link.targetTimestamp - link.timestamp;
    if (n > 0) {
      vsShown++;
      vsReplaced += n - 1;
      vsRepeated += vsPendingRepeats;  // the gap was inside an animation, not the end of one
      vsPendingRepeats = 0;
      lastFrameVsync = link.timestamp;
    } else if (link.timestamp - lastFrameVsync < 0.05) {
      vsPendingRepeats++;
    } else {
      vsPendingRepeats = 0;
    }
  }
}
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)e { return YES; }
- (BOOL)isFlipped { return YES; }
- (void)touch:(int)type event:(NSEvent *)e {
  NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
  post(type, p.x * deviceScale, p.y * deviceScale, 0);
}
// Two fingers, as in the iOS Simulator: Option-drag pinches and rotates around the screen's centre (the second finger
// mirrors the pointer), Option-Shift-drag moves both fingers together. Grey dots show where the fingers are.
static BOOL twoFingers;
static CALayer *fingerLayers[2];
static NSPoint fingerCentre;
static NSPoint fingerOffset;
static BOOL fingersParallel;

- (void)showFingers:(NSPoint)p {
  if (!fingerLayers[0]) {
    for (int i = 0; i < 2; i++) {
      fingerLayers[i] = [CALayer layer];
      fingerLayers[i].bounds = CGRectMake(0, 0, 22, 22);
      fingerLayers[i].cornerRadius = 11;
      fingerLayers[i].backgroundColor = [NSColor colorWithWhite:0.5 alpha:0.55].CGColor;
      fingerLayers[i].borderColor = [NSColor colorWithWhite:1 alpha:0.8].CGColor;
      fingerLayers[i].borderWidth = 1;
      fingerLayers[i].zPosition = 20;
      [frameLayer addSublayer:fingerLayers[i]];
    }
  }
  NSPoint q = fingersParallel ? NSMakePoint(p.x + fingerOffset.x, p.y + fingerOffset.y)
                              : NSMakePoint(2 * fingerCentre.x - p.x, 2 * fingerCentre.y - p.y);
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  fingerLayers[0].position = p;
  fingerLayers[1].position = q;
  fingerLayers[0].hidden = fingerLayers[1].hidden = NO;
  [CATransaction commit];
}
- (void)hideFingers {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  fingerLayers[0].hidden = fingerLayers[1].hidden = YES;
  [CATransaction commit];
}
// The button went down on something of the window's own (a key, a banner): the app gets none of that click.
static BOOL pressKept;
- (void)mouseDown:(NSEvent *)e {
  NSPoint at = [self convertPoint:e.locationInWindow fromView:nil];
  pressKept = YES;
  if (keyboardHit(at)) return;  // a key on the software keyboard: typed, not touched
  if (bannerLayer && !bannerLayer.hidden && CGRectContainsPoint(bannerLayer.frame, at)) {
    bannerLayer.hidden = YES;
    post(EV_COMMAND, TAG_NOTIFICATION, 0, 0);  // opens it, as tapping a notification does
    return;
  }
  pressKept = NO;
  twoFingers = (e.modifierFlags & NSEventModifierFlagOption) != 0;
  if (!twoFingers) {
    [self touch:EV_DOWN event:e];
    return;
  }
  NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
  fingersParallel = (e.modifierFlags & NSEventModifierFlagShift) != 0;
  fingerCentre = NSMakePoint(NSMidX(self.bounds), NSMidY(self.bounds));
  fingerOffset = NSMakePoint(2 * (fingerCentre.x - p.x), 2 * (fingerCentre.y - p.y));
  post(EV_TOUCH2_CENTRE, fingerCentre.x * deviceScale, fingerCentre.y * deviceScale, 0);
  post(EV_TOUCH2_DOWN, p.x * deviceScale, p.y * deviceScale, fingersParallel ? 1 : 0);
  [self showFingers:p];
}
- (void)mouseDragged:(NSEvent *)e {
  if (pressKept) return;
  if (!twoFingers) {
    [self touch:EV_MOVE event:e];
    return;
  }
  NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
  post(EV_TOUCH2_MOVE, p.x * deviceScale, p.y * deviceScale, 0);
  [self showFingers:p];
}
- (void)mouseUp:(NSEvent *)e {
  if (pressKept) return;
  if (!twoFingers) {
    [self touch:EV_UP event:e];
    return;
  }
  NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
  post(EV_TOUCH2_UP, p.x * deviceScale, p.y * deviceScale, 0);
  [self hideFingers];
  twoFingers = NO;
}

// Trackpad pinch and rotate become two fingers around the pointer: 160 pt apart to start, then apart by the
// gesture's magnification and turned by its rotation.
static CGFloat gestureDistance, gestureAngle;
static BOOL gestureActive;
- (void)trackpadGesture:(NSEvent *)e magnify:(CGFloat)m rotate:(CGFloat)degrees {
  NSPoint c = gestureActive ? fingerCentre : [self convertPoint:e.locationInWindow fromView:nil];
  if (e.phase == NSEventPhaseBegan || !gestureActive) {
    gestureActive = YES;
    fingersParallel = NO;
    fingerCentre = c;
    gestureDistance = 160;
    gestureAngle = 0;
    post(EV_TOUCH2_CENTRE, c.x * deviceScale, c.y * deviceScale, 0);
    post(EV_TOUCH2_DOWN, (c.x - gestureDistance / 2) * deviceScale, c.y * deviceScale, 0);
  }
  gestureDistance = MAX(20, gestureDistance * (1 + m));
  gestureAngle -= degrees * M_PI / 180;  // the view is flipped: clockwise on the trackpad is clockwise on screen
  NSPoint p = NSMakePoint(c.x - cos(gestureAngle) * gestureDistance / 2, c.y - sin(gestureAngle) * gestureDistance / 2);
  BOOL end = e.phase == NSEventPhaseEnded || e.phase == NSEventPhaseCancelled;
  post(end ? EV_TOUCH2_UP : EV_TOUCH2_MOVE, p.x * deviceScale, p.y * deviceScale, 0);
  if (end) {
    gestureActive = NO;
    [self hideFingers];
  } else {
    [self showFingers:p];
  }
}
- (void)magnifyWithEvent:(NSEvent *)e { [self trackpadGesture:e magnify:e.magnification rotate:0]; }
- (void)rotateWithEvent:(NSEvent *)e { [self trackpadGesture:e magnify:0 rotate:e.rotation]; }
- (void)scrollWheel:(NSEvent *)e {
  NSPoint p = [self convertPoint:e.locationInWindow fromView:nil];
  float dy = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 24.0f : e.scrollingDeltaY;
  if (dy != 0) post(EV_WHEEL, p.x * deviceScale, p.y * deviceScale, dy);
}
// Cmd+V types the clipboard's text into the app, as if typed: Android apps here have no clipboard of
// their own to paste from. Other Cmd shortcuts belong to the Mac, not the app.
- (BOOL)performKeyEquivalent:(NSEvent *)e {
  if (!(e.modifierFlags & NSEventModifierFlagCommand)) return [super performKeyEquivalent:e];
  if ([e.charactersIgnoringModifiers isEqualToString:@"v"]) {
    pasteClipboard();
    return YES;
  }
  return [super performKeyEquivalent:e];
}
// A Mac keyboard as an Android hardware keyboard. Keys go as key events with their modifiers (EV_KEY's x is the
// Android meta state): Control shortcuts (Ctrl+A, Ctrl+Z), Shift-selection, and Option+arrow, which moves by word on
// a Mac and is Ctrl+arrow on Android. Typing goes as characters. Command belongs to the Mac's menus.
static int androidMeta(NSEventModifierFlags f) {
  int m = 0;
  if (f & NSEventModifierFlagShift) m |= 0x1;      // META_SHIFT_ON
  if (f & NSEventModifierFlagOption) m |= 0x2;     // META_ALT_ON
  if (f & NSEventModifierFlagControl) m |= 0x1000; // META_CTRL_ON
  return m;
}
- (void)keyDown:(NSEvent *)e {
  if (e.modifierFlags & NSEventModifierFlagCommand) return;
  int meta = androidMeta(e.modifierFlags);
  int code = 0;
  switch (e.keyCode) {
    case 53: post(EV_BACK, 0, 0, 0); return;  // Escape acts as Back.
    case 51: code = 67; break;                // Delete -> KEYCODE_DEL
    case 117: code = 112; break;              // Forward delete -> KEYCODE_FORWARD_DEL
    case 36: case 76: code = 66; break;       // Return, keypad Enter -> KEYCODE_ENTER
    case 48: code = 61; break;                // Tab
    case 115: code = 122; break;              // Home -> KEYCODE_MOVE_HOME
    case 119: code = 123; break;              // End -> KEYCODE_MOVE_END
    case 116: code = 92; break;               // Page Up
    case 121: code = 93; break;               // Page Down
    case 123: code = 21; break;               // Arrows -> DPAD
    case 124: code = 22; break;
    case 125: code = 20; break;
    case 126: code = 19; break;
  }
  if (code >= 19 && code <= 22 && (meta & 0x2)) meta = (meta & ~0x2) | 0x1000;  // Option+arrow: by word
  if (!code && (meta & 0x1000)) {
    // Control with a letter or digit: a shortcut, not a control character.
    NSString *k = e.charactersIgnoringModifiers.lowercaseString;
    unichar ch = k.length ? [k characterAtIndex:0] : 0;
    if (ch >= 'a' && ch <= 'z') code = 29 + (ch - 'a');  // KEYCODE_A..Z
    if (ch >= '0' && ch <= '9') code = 7 + (ch - '0');   // KEYCODE_0..9
  }
  if (code) {
    post(EV_KEY, (float)meta, 0, (float)code);
    return;
  }
  NSString *s = e.characters;
  for (NSUInteger i = 0; i < s.length; i++) post(EV_CHAR, 0, 0, (float)[s characterAtIndex:i]);
}
// While a viewer elsewhere is attached (a browser tab streaming this instance: apksim beam's "Show in Simulator"), the
// close button hides the window and the app runs on in the tab. Likewise for a canvas window. Cmd+Q still ends it.
- (BOOL)windowShouldClose:(NSWindow *)w {
  if (closeHides || launchMode == WIN_CANVAS) {
    applyWindowMode(WIN_HIDDEN);
    return NO;
  }
  return YES;
}
- (void)windowWillClose:(NSNotification *)n { post(EV_CLOSE, 0, 0, 0); }
- (void)windowDidMiniaturize:(NSNotification *)n { canvasChanged(); }
- (void)windowDidDeminiaturize:(NSNotification *)n {
  if (hideWhenDeminiaturized) applyWindowMode(WIN_HIDDEN);
  else if (launchMode == WIN_CANVAS) presentCanvasSheets();
  canvasChanged();
  hideWhenDeminiaturized = NO;
}
// Dragging the window's edges (or full screen) resizes the device's display, as a resizable emulator does: the new
// size goes to the Java side in device pixels, which reconfigures the app and calls nativeResize. While dragging,
// the last frame stays pinned top left at its own scale rather than stretching.
- (void)postResize:(BOOL)done {
  if (selfResizing || skinOn) return;  // a skinned window is not resizable: its size is the frame's
  NSSize s = self.window.contentView.bounds.size;
  post(EV_RESIZE, (float)(s.width * deviceScale), (float)(s.height * deviceScale), done ? 1 : 0);
}
- (void)windowWillStartLiveResize:(NSNotification *)n {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  frameLayer.contentsScale = deviceScale;
  // Gravity is in the layer's own coordinates, and this one is top-down (the view is flipped): visually top left.
  frameLayer.contentsGravity = frameLayer.contentsAreFlipped ? kCAGravityBottomLeft : kCAGravityTopLeft;
  [CATransaction commit];
}
- (void)windowDidResize:(NSNotification *)n { [self postResize:!(self.window.inLiveResize || scriptedLive)]; }
- (void)windowDidEndLiveResize:(NSNotification *)n { [self postResize:YES]; }
- (void)windowDidExitFullScreen:(NSNotification *)n { applyFloat(); }
@end

// Not the GCD main queue: [NSApp run] never returns, and that queue is serial, so anything queued
// behind it would wait forever. Blocks on the run loop run from inside NSApp's own event loop.
static void onMain(dispatch_block_t block) {
  CFRunLoopRef main = CFRunLoopGetMain();
  CFRunLoopPerformBlock(main, kCFRunLoopCommonModes, block);
  CFRunLoopWakeUp(main);
}

// A scripted finger lives above the screen, never in the IOSurface. Fade on release even if the app draws no more.
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeCursor(JNIEnv *env, jclass c, jfloat x, jfloat y,
                                                              jboolean pressed, jboolean hide) {
  onMain(^{
    static CALayer *dot;
    if (!frameLayer || (!dot && hide)) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!dot) {
      dot = [CALayer layer];
      dot.borderColor = NSColor.whiteColor.CGColor;
      dot.borderWidth = 2;
      dot.backgroundColor = [NSColor colorWithRed:0.14 green:0.42 blue:0.96 alpha:0.75].CGColor;
      dot.shadowOpacity = 0.6;
      dot.shadowRadius = 2;
      dot.shadowOffset = CGSizeZero;
      dot.zPosition = 30;
      [frameLayer addSublayer:dot];
    }
    [dot removeAllAnimations];
    dot.hidden = hide;
    if (!hide) {
      CGFloat radius = pressed ? 10 : 14;
      dot.bounds = CGRectMake(0, 0, radius * 2, radius * 2);
      dot.cornerRadius = radius;
      dot.position = CGPointMake(x / deviceScale, y / deviceScale);
      dot.opacity = pressed ? 1 : 0;
      if (!pressed) {
        CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
        fade.fromValue = @1;
        fade.toValue = @0;
        fade.duration = 0.5;
        [dot addAnimation:fade forKey:@"release"];
      }
    }
    [CATransaction commit];
  });
}

// Show taps (TapSpots): one spot per finger (TapSpots.FINGERS), above the screen like the cursor and never in the IOSurface, so screenshots
// and recordings keep only the app's pixels. Phase 0 puts finger `pointer`'s spot at x, y (device pixels) while it
// touches, 1 fades it out on release (at x, y unless NaN), 2 hides them all at once (the option turned off).
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeTapSpot(JNIEnv *env, jclass c, jint pointer, jfloat x, jfloat y,
                                                               jint phase, jfloat radius) {
  onMain(^{
    enum { FINGERS = 10 };
    static CALayer *spots[FINGERS];
    if (!frameLayer || pointer < 0 || pointer >= FINGERS) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (phase == 2) {
      for (int i = 0; i < FINGERS; i++) {
        [spots[i] removeAllAnimations];
        spots[i].hidden = YES;
      }
      [CATransaction commit];
      return;
    }
    CALayer *spot = spots[pointer];
    if (!spot) {
      // A translucent white disc with a grey rim, as a device draws it: visible on light and dark screens alike.
      spot = spots[pointer] = [CALayer layer];
      spot.backgroundColor = [NSColor colorWithWhite:1 alpha:0.5].CGColor;
      spot.borderColor = [NSColor colorWithWhite:0.25 alpha:0.55].CGColor;
      spot.borderWidth = 1.5;
      spot.zPosition = 31;  // over the cursor's 30
      spot.hidden = YES;
      [frameLayer addSublayer:spot];
    }
    if (phase == 1 && spot.hidden) {
      [CATransaction commit];
      return;
    }
    [spot removeAllAnimations];
    CGFloat r = radius / deviceScale;
    spot.bounds = CGRectMake(0, 0, r * 2, r * 2);
    spot.cornerRadius = r;
    if (!isnan(x) && !isnan(y)) spot.position = CGPointMake(x / deviceScale, y / deviceScale);
    spot.hidden = NO;
    spot.opacity = phase == 0 ? 1 : 0;
    if (phase == 1) {
      CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
      fade.fromValue = @1;
      fade.toValue = @0;
      fade.duration = 0.15;
      [spot addAnimation:fade forKey:@"release"];
    }
    [CATransaction commit];
  });
}

// Where the window's content opens (screen points, from the bottom left), when a launch says: a restarted app's.
static BOOL haveOpenOrigin;
static NSPoint openOrigin;

static void openWindow(int w, int h, float scale, NSString *title, int xOffset, int mode) {
  [NSApplication sharedApplication];
  launchMode = mode;
  launchedOver = NSWorkspace.sharedWorkspace.frontmostApplication;
  [NSApp setActivationPolicy:mode == WIN_FRONT ? NSApplicationActivationPolicyRegular : NSApplicationActivationPolicyAccessory];
  // No App Nap: macOS throttles the timers of an app whose windows are hidden or covered, and the app's frame loop
  // and background work run on timers. Idle system sleep is still allowed.
  static id activity;
  activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiatedAllowingIdleSystemSleep
                                                          reason:@"Android app running"];
  NSMenu *menu = [[NSMenu alloc] init];
  NSMenuItem *appItem = [[NSMenuItem alloc] init];
  [menu addItem:appItem];
  NSMenu *appMenu = [[NSMenu alloc] init];
  [appMenu addItemWithTitle:@"Hide apksim" action:@selector(hide:) keyEquivalent:@"h"];
  NSMenuItem *others = [appMenu addItemWithTitle:@"Hide Others" action:@selector(hideOtherApplications:) keyEquivalent:@"h"];
  others.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
  [appMenu addItemWithTitle:@"Show All" action:@selector(unhideAllApplications:) keyEquivalent:@""];
  [appMenu addItem:[NSMenuItem separatorItem]];
  NSMenuItem *quit = [appMenu addItemWithTitle:@"Quit" action:@selector(quit:) keyEquivalent:@"q"];
  appItem.submenu = appMenu;
  buildMenus(menu);
  quit.target = menuTarget;
  NSApp.mainMenu = menu;
  NSApp.delegate = menuTarget;

  NSRect frame = NSMakeRect(80 + xOffset, 80, w / scale, h / scale);
  // An app that restarted its process comes back where its window was (nativeSetOpenOrigin; issue 658).
  if (haveOpenOrigin) frame.origin = openOrigin;
  NSWindow *window = [[NSWindow alloc] initWithContentRect:frame
                                                 styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                                                           (openFixed ? 0 : NSWindowStyleMaskResizable)
                                                   backing:NSBackingStoreBuffered
                                                     defer:NO];
  window.title = title;
  if (canvasLaunch) window.subtitle = canvasLaunch.owner;
  window.releasedWhenClosed = NO;
  window.contentMinSize = NSMakeSize(160, 160);
  // A display bigger than the Mac's screen (desktop, TV) opens zoomed out to fit, as Fit Screen would.
  NSRect visible = (window.screen ?: NSScreen.mainScreen).visibleFrame;
  CGFloat titleBar = window.frame.size.height - frame.size.height;
  float fit = MAX(h / (visible.size.height - titleBar), w / visible.size.width);
  if (visible.size.width > 0 && fit > scale) {
    deviceScale = scale = fit;
    selfResizing = YES;
    [window setContentSize:NSMakeSize(w / scale, h / scale)];
    selfResizing = NO;
    frame.size = NSMakeSize(w / scale, h / scale);
  }
  SimView *view = [[SimView alloc] initWithFrame:NSMakeRect(0, 0, w / scale, h / scale)];
  view.wantsLayer = YES;
  frameLayer = [CALayer layer];
  frameLayer.frame = view.bounds;
  frameLayer.contentsGravity = kCAGravityResize;
  frameLayer.backgroundColor = CGColorGetConstantColor(kCGColorBlack);
  frameLayer.opaque = YES;
  frameLayer.geometryFlipped = NO;
  view.layer = frameLayer;
  window.contentView = view;
  window.delegate = view;
  simView = view;
  vsyncLink = [view displayLinkWithTarget:view selector:@selector(vsync:)];
  [vsyncLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
  [window makeFirstResponder:view];
  simWindow = window;
  applyFloat();
  // Shown now in front mode, as before; the others wait for applicationDidFinishLaunching (above).
  if (mode == WIN_FRONT) applyWindowMode(mode);
}

static NSString *stringAt(JNIEnv *env, jobjectArray from, jsize i) {
  jstring s = (*env)->GetObjectArrayElement(env, from, i);
  const jchar *u = (*env)->GetStringChars(env, s, NULL);
  NSString *copy = [NSString stringWithCharacters:u length:(NSUInteger)(*env)->GetStringLength(env, s)];
  (*env)->ReleaseStringChars(env, s, u);
  (*env)->DeleteLocalRef(env, s);
  return copy;
}

// launch: the owner label, harness, agent, session ID and session folder (SimWindow.openWindow).
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeCanvas(JNIEnv *env, jclass c, jobjectArray launch, jboolean shown,
                                                                     jboolean preview, jboolean share) {
  canvasLaunch = [CanvasLaunch new];
  canvasLaunch.owner = stringAt(env, launch, 0);
  canvasLaunch.harness = stringAt(env, launch, 1);
  canvasLaunch.agent = stringAt(env, launch, 2);
  canvasLaunch.session = stringAt(env, launch, 3);
  canvasLaunch.home = stringAt(env, launch, 4);
  restoreCanvasWindow = shown;
  canvasPreview = preview;
  shareCanvasPreview = share;
}

// Before nativeOpen: the window opens floating (--float-on-top).
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeOpenFloating(JNIEnv *env, jclass c) { floatOnTop = YES; }

// Before nativeOpen: a window whose edges do not resize it (a test run's viewer, issue 881: a resize there would have
// the test's thread reallocate surfaces and wait on this one).
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeOpenFixed(JNIEnv *env, jclass c) { openFixed = YES; }

// Whether Float on Top is on, for the launch a restarting app comes back in.
JNIEXPORT jboolean JNICALL Java_dev_apksim_SimWindow_nativeFloating(JNIEnv *env, jclass c) { return floatOnTop; }

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeSetOpenOrigin(JNIEnv *env, jclass c, jint x, jint y) {
  openOrigin = NSMakePoint(x, y);
  haveOpenOrigin = YES;
}

// Restarts.java: a parked, hidden or minimized window must never pop back up after an app restart.
JNIEXPORT jstring JNICALL Java_dev_apksim_SimWindow_nativeRestartPlacement(JNIEnv *env, jclass c) {
  __block NSString *at = nil;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    NSWindow *w = simWindow;
    if (w) {
      NSRect r = [w contentRectForFrameRect:w.frame];
      BOOL shown = launchMode == WIN_CANVAS && w.visible && !w.miniaturized && !NSApp.hidden;
      at = [NSString stringWithFormat:@"at=%d:%d;%@", (int) lround(r.origin.x), (int) lround(r.origin.y),
                                      shown ? @"shown=1;" : @""];
    }
    dispatch_semaphore_signal(done);
  });
  if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2))) return NULL;
  return at ? (*env)->NewStringUTF(env, at.UTF8String) : NULL;
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeOpen(JNIEnv *env, jclass c, jint w, jint h, jfloat scale, jstring title, jint xOffset, jint mode) {
  devW = w;
  devH = h;
  deviceScale = openScale = scale;
  for (int i = 0; i < SURFACES; i++) {
    NSDictionary *props = @{
      (id)kIOSurfaceWidth : @(w),
      (id)kIOSurfaceHeight : @(h),
      (id)kIOSurfaceBytesPerElement : @4,
      (id)kIOSurfacePixelFormat : @((uint32_t)'BGRA'),
    };
    surfaces[i] = IOSurfaceCreate((__bridge CFDictionaryRef)props);
  }
  const char *t = (*env)->GetStringUTFChars(env, title, NULL);
  NSString *ns = [NSString stringWithUTF8String:t];
  (*env)->ReleaseStringUTFChars(env, title, t);
  onMain(^{
    openWindow(w, h, scale, ns, xOffset, mode);
    [NSApp run];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativePresent(JNIEnv *env, jclass c, jobject buffer) {
  uint8_t *src = (*env)->GetDirectBufferAddress(env, buffer);
  // A stale or undersized frame must never be read past its direct buffer.
  if (!src || (*env)->GetDirectBufferCapacity(env, buffer) < (jlong)devW * devH * 4) return;
  IOSurfaceRef s = surfaces[nextSurface];
  nextSurface = (nextSurface + 1) % SURFACES;
  IOSurfaceLock(s, 0, NULL);
  // Android bitmaps here are already BGRA: Skia's native 32-bit format on this platform.
  uint8_t *dst = IOSurfaceGetBaseAddress(s);
  size_t stride = IOSurfaceGetBytesPerRow(s);
  size_t row = devW * 4;
  if (stride == row) {
    memcpy(dst, src, row * devH);
  } else {
    for (int y = 0; y < devH; y++) memcpy(dst + y * stride, src + y * row, row);
  }
  IOSurfaceUnlock(s, 0, NULL);
  if (recWriter) recordFrame(s);
  onMain(^{
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    frameLayer.contents = (__bridge id)s;
    // The new size's first frame fills the layer again, once the layer is that frame's size: not while a drag moves
    // the window on, nor between a drag's end and the resize that follows it (a frame of the last size applied would
    // be stretched over the size the window was let go at).
    if (pinnedForResize && !(simWindow.inLiveResize || scriptedLive)) {
      CGSize b = frameLayer.bounds.size;
      if (skinOn || (fabs(b.width * deviceScale - devW) <= 2 && fabs(b.height * deviceScale - devH) <= 2)) {
        frameLayer.contentsGravity = kCAGravityResize;
        pinnedForResize = NO;
      }
    }
    [CATransaction commit];
    [CATransaction flush];
    commits++;
  });
}

// ---------------------------------------------------------------- screen recording

// Frames are copied out of the IOSurface (it is reused three frames later) into the writer's pool and stamped with
// the time they were shown, so the movie keeps real timing even though frames arrive only when something changes.
static AVAssetWriterInputPixelBufferAdaptor *recAdaptor;
static CMTime recLast;
static CVPixelBufferRef recLastBuf;  // the last frame written, held until the movie ends
static uint64_t recStartNanos, recLastNanos;
static pthread_mutex_t recLock = PTHREAD_MUTEX_INITIALIZER;

static void recordFrame(IOSurfaceRef s) {
  pthread_mutex_lock(&recLock);
  if (recWriter && recAdaptor.assetWriterInput.readyForMoreMediaData) {
    uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    if (!recStartNanos) recStartNanos = now;
    if (now - recLastNanos >= 16000000ULL) {  // at most 60 fps: enough to watch, and cheap
      CVPixelBufferRef pb = NULL;
      if (CVPixelBufferPoolCreatePixelBuffer(NULL, recAdaptor.pixelBufferPool, &pb) == kCVReturnSuccess) {
        CVPixelBufferLockBaseAddress(pb, 0);
        IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
        uint8_t *dst = CVPixelBufferGetBaseAddress(pb);
        const uint8_t *src = IOSurfaceGetBaseAddress(s);
        size_t ds = CVPixelBufferGetBytesPerRow(pb), ss = IOSurfaceGetBytesPerRow(s);
        for (int y = 0; y < devH; y++) memcpy(dst + y * ds, src + y * ss, (size_t)devW * 4);
        IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
        CVPixelBufferUnlockBaseAddress(pb, 0);
        recLast = CMTimeMake((int64_t)(now - recStartNanos), 1000000000);
        [recAdaptor appendPixelBuffer:pb withPresentationTime:recLast];
        if (recLastBuf) CVPixelBufferRelease(recLastBuf);
        recLastBuf = pb;  // kept (not released) for the closing frame in nativeRecordStop
        recLastNanos = now;
      }
    }
  }
  pthread_mutex_unlock(&recLock);
}

// Returns NULL when recording started, or why it did not.
JNIEXPORT jstring JNICALL Java_dev_apksim_SimWindow_nativeRecordStart(JNIEnv *env, jclass c, jstring jpath) {
  const char *p = (*env)->GetStringUTFChars(env, jpath, NULL);
  NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:p]];
  (*env)->ReleaseStringUTFChars(env, jpath, p);
  pthread_mutex_lock(&recLock);
  NSString *err = nil;
  if (recWriter) {
    err = @"already recording";
  } else {
    NSError *e = nil;
    [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
    AVAssetWriter *w = [AVAssetWriter assetWriterWithURL:url fileType:([url.pathExtension.lowercaseString isEqualToString:@"mp4"] ? AVFileTypeMPEG4 : AVFileTypeQuickTimeMovie) error:&e];
    NSDictionary *settings = @{AVVideoCodecKey : AVVideoCodecTypeH264, AVVideoWidthKey : @(devW), AVVideoHeightKey : @(devH)};
    AVAssetWriterInput *in = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
    in.expectsMediaDataInRealTime = YES;
    NSDictionary *attrs = @{(id)kCVPixelBufferPixelFormatTypeKey : @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey : @(devW),
                            (id)kCVPixelBufferHeightKey : @(devH)};
    AVAssetWriterInputPixelBufferAdaptor *ad = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:in
                                                                                                         sourcePixelBufferAttributes:attrs];
    if (!w || ![w canAddInput:in]) {
      err = e.localizedDescription ?: @"cannot create the movie";
    } else {
      [w addInput:in];
      [w startWriting];
      [w startSessionAtSourceTime:kCMTimeZero];
      recWriter = w;
      recAdaptor = ad;
      recStartNanos = recLastNanos = 0;
      if (recLastBuf) { CVPixelBufferRelease(recLastBuf); recLastBuf = NULL; }
      recLast = kCMTimeZero;
    }
  }
  pthread_mutex_unlock(&recLock);
  // The first frame: what is on screen now, so a still screen still records.
  IOSurfaceRef shown = surfaces[(nextSurface + SURFACES - 1) % SURFACES];
  if (!err && shown) recordFrame(shown);
  return err ? (*env)->NewStringUTF(env, err.UTF8String) : NULL;
}

// Finishes the movie; returns its duration in milliseconds, or -1 if nothing was recording.
JNIEXPORT jlong JNICALL Java_dev_apksim_SimWindow_nativeRecordStop(JNIEnv *env, jclass c) {
  // What is on screen now is the movie's last picture: recordFrame drops presents under 16 ms after the last one it
  // wrote, so the last frame written may be an earlier state. Ask for one past that limit.
  IOSurfaceRef shown = surfaces[(nextSurface + SURFACES - 1) % SURFACES];
  pthread_mutex_lock(&recLock);
  recLastNanos = 0;
  pthread_mutex_unlock(&recLock);
  if (shown) recordFrame(shown);
  pthread_mutex_lock(&recLock);
  AVAssetWriter *w = recWriter;
  recWriter = nil;
  uint64_t start = recStartNanos;
  AVAssetWriterInputPixelBufferAdaptor *ad = recAdaptor;
  CVPixelBufferRef held = recLastBuf;
  CMTime lastT = recLast;
  recLastBuf = NULL;
  pthread_mutex_unlock(&recLock);
  if (!w) return -1;
  uint64_t now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  CMTime end = CMTimeMake((int64_t)(now - (start ? start : now)), 1000000000);
  // A frame is written only when the screen changes, and a track ends where its last frame's duration does: repeat the
  // last picture just before the end so a still stretch at the end plays for its real length.
  if (held) {
    CMTime t = CMTimeSubtract(end, CMTimeMake(1000000, 1000000000));
    if (CMTimeCompare(t, lastT) > 0 && ad.assetWriterInput.readyForMoreMediaData)
      [ad appendPixelBuffer:held withPresentationTime:t];
    CVPixelBufferRelease(held);
  }
  [w.inputs.firstObject markAsFinished];
  [w endSessionAtSourceTime:end];
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  [w finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  return (jlong)(CMTimeGetSeconds(end) * 1000);
}

// ---------------------------------------------------------------- system bars

// Drawn over the app as on a phone: clock, Wi-Fi and battery in the status bar, and the gesture handle. The app
// already gets their insets; these layers sit above its pixels (window captures show them, `shot` does not). Each bar
// is drawn only while the device has it and the app has not hidden it (SystemBars.java).
static CALayer *barsLayer, *statusLayer, *wifiLayer, *batteryLayer, *handleLayer;
// Three-button navigation (--nav-bar buttons: a 48 dp bar): Back, Home and Recents in place of the handle.
static CAShapeLayer *navButtons[3];

// The buttons' shapes in a box of S points (y down, as this window's layers): a left-pointing triangle, a circle and a
// square with rounded corners, as SystemUI's.
static CGPathRef navButtonPath(int i, CGFloat s) {
  CGMutablePathRef p = CGPathCreateMutable();
  CGFloat c = s / 2;
  if (i == 0) {
    CGPathMoveToPoint(p, NULL, c - s * 0.24, c);
    CGPathAddLineToPoint(p, NULL, c + s * 0.18, c - s * 0.25);
    CGPathAddLineToPoint(p, NULL, c + s * 0.18, c + s * 0.25);
    CGPathCloseSubpath(p);
  } else if (i == 1) {
    CGPathAddEllipseInRect(p, NULL, CGRectMake(c - s * 0.25, c - s * 0.25, s * 0.5, s * 0.5));
  } else {
    CGPathAddRoundedRect(p, NULL, CGRectMake(c - s * 0.21, c - s * 0.21, s * 0.42, s * 0.42), s * 0.05, s * 0.05);
  }
  return p;
}
static CATextLayer *clockLayer;
static NSTimer *clockTimer;
static int darkStatusIcons = -1, darkHandle = -1, barsButtons = -1;
static CGFloat barsW, barsH, barsStatus = -1, barsNav = -1;

static CGImageRef symbol(NSString *name, NSColor *color, CGFloat points) {
  NSImage *img = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
  NSImageSymbolConfiguration *cfg = [[NSImageSymbolConfiguration configurationWithPointSize:points weight:NSFontWeightSemibold]
      configurationByApplyingConfiguration:[NSImageSymbolConfiguration configurationWithPaletteColors:@[ color ]]];
  img = [img imageWithSymbolConfiguration:cfg];
  NSRect r = NSMakeRect(0, 0, img.size.width, img.size.height);
  return [img CGImageForProposedRect:&r context:nil hints:@{NSImageHintCTM : [NSAffineTransform transform]}];
}

static NSTimeZone *clockZone;  // the device's (--timezone, `timezone`); nil: the Mac's

static void updateClock(void) {
  NSDateFormatter *f = [NSDateFormatter new];
  f.dateFormat = @"H:mm";
  if (clockZone) f.timeZone = clockZone;
  clockLayer.string = [f stringFromDate:[NSDate date]];
}

static void styleNavigation(void) {
  // While the IME is up the bar is over the dark keyboard, whatever the app's own background was.
  BOOL dark = darkHandle && !keyboardPx;
  handleLayer.backgroundColor = (dark ? [NSColor colorWithWhite:0 alpha:0.75] : [NSColor colorWithWhite:1 alpha:0.85]).CGColor;
  for (int i = 0; i < 3; i++)
    navButtons[i].strokeColor = (dark ? [NSColor colorWithWhite:0.1 alpha:0.85] : [NSColor colorWithWhite:1 alpha:0.9]).CGColor;
}

static void styleBars(void) {
  NSColor *fg = darkStatusIcons ? [NSColor colorWithWhite:0.1 alpha:1] : [NSColor whiteColor];
  clockLayer.foregroundColor = fg.CGColor;
  wifiLayer.contents = (__bridge id)symbol(@"wifi", fg, 10);
  batteryLayer.contents = (__bridge id)symbol(@"battery.100percent", fg, 11);
  styleNavigation();
}

// statusPx/navPx: the bars' heights in device pixels (0 = not drawn). Icons dark when the app asked for light bars.
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeSetSystemBars(JNIEnv *env, jclass c, jint statusPx, jint navPx, jboolean darkStatus, jboolean darkNav,
                                                                      jboolean navButtonsMode, jint cutoutLeftPx, jint cutoutRightPx) {
  onMain(^{
    if (!frameLayer) return;
    CGFloat sh = statusPx / deviceScale, nh = navPx / deviceScale, W = devW / deviceScale, H = devH / deviceScale;
    if (!barsLayer && sh == 0 && nh == 0) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!barsLayer) {
      barsLayer = [CALayer layer];
      barsLayer.geometryFlipped = NO;  // the parent layer is already top-down
      barsLayer.zPosition = 10;
      [frameLayer addSublayer:barsLayer];
      barsStatus = barsNav = barsButtons = -1;  // new layers (first call, or after a zoom rebuilt them): lay them out below
      CGFloat scale = simWindow.backingScaleFactor ?: 2;
      statusLayer = [CALayer layer];
      [barsLayer addSublayer:statusLayer];
      clockLayer = [CATextLayer layer];
      clockLayer.font = (__bridge CFTypeRef)[NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightMedium];
      clockLayer.fontSize = 12;
      clockLayer.contentsScale = scale;
      [statusLayer addSublayer:clockLayer];
      batteryLayer = [CALayer layer];
      batteryLayer.contentsGravity = kCAGravityResizeAspect;
      batteryLayer.contentsScale = scale;
      [statusLayer addSublayer:batteryLayer];
      wifiLayer = [CALayer layer];
      wifiLayer.contentsGravity = kCAGravityResizeAspect;
      wifiLayer.contentsScale = scale;
      [statusLayer addSublayer:wifiLayer];
      updateClock();
      clockTimer = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *t) { updateClock(); }];
      handleLayer = [CALayer layer];
      handleLayer.cornerRadius = 2;
      [barsLayer addSublayer:handleLayer];
      for (int i = 0; i < 3; i++) {
        navButtons[i] = [CAShapeLayer layer];
        navButtons[i].fillColor = NULL;
        navButtons[i].lineWidth = 1.8;
        navButtons[i].lineJoin = kCALineJoinRound;
        navButtons[i].contentsScale = scale;
        [barsLayer addSublayer:navButtons[i]];
      }
      darkHandle = -1;  // the buttons get their color below
    }
    // The clock occupies 16..56 window points; Wi-Fi and battery occupy W-60..W-16. Zoom changes how many device pixels they cover.
    CGFloat cutoutLeft = cutoutLeftPx / deviceScale, cutoutRight = cutoutRightPx / deviceScale;
    CGFloat clockLeft = cutoutRightPx > cutoutLeftPx && cutoutLeft < 56 ? MAX((CGFloat)16, cutoutRight + 8) : 16;
    CGFloat iconsRight = W - 16;
    if (cutoutRightPx > cutoutLeftPx && cutoutLeft < iconsRight && cutoutRight > W - 60) {
      iconsRight = MIN(iconsRight, MAX(clockLeft + 40 + 44, cutoutLeft - 8));
    }
    CGFloat batteryLeft = iconsRight - 24;
    // Laid out again when a bar comes or goes or the display changes size (rotation, another device, resizing).
    if (sh != barsStatus || nh != barsNav || W != barsW || H != barsH || navButtonsMode != barsButtons
        || clockLayer.frame.origin.x != clockLeft || batteryLayer.frame.origin.x != batteryLeft) {
      barsButtons = navButtonsMode;
      barsStatus = sh;
      BOOL resizeKeyboard = keyboardPx && barsNav != nh;
      barsNav = nh;
      if (resizeKeyboard) buildKeyboard();
      barsW = W;
      barsH = H;
      barsLayer.frame = frameLayer.bounds;
      statusLayer.hidden = sh == 0;
      statusLayer.frame = CGRectMake(0, 0, W, sh);
      clockLayer.frame = CGRectMake(clockLeft, (sh - 15) / 2, 60, 16);
      batteryLayer.frame = CGRectMake(batteryLeft, (sh - 12) / 2, 24, 12);
      wifiLayer.frame = CGRectMake(batteryLeft - 20, (sh - 11) / 2, 15, 11);
      BOOL buttons = navButtonsMode;  // (the bar's height in points changes with the window's zoom: not a sign of it)
      handleLayer.hidden = nh == 0 || buttons;
      handleLayer.frame = CGRectMake((W - 108) / 2, H - nh / 2 - 2, 108, 4);
      for (int i = 0; i < 3; i++) {
        navButtons[i].hidden = nh == 0 || !buttons;
        CGFloat s = 24;
        navButtons[i].frame = CGRectMake(W * (0.3 + 0.2 * i) - s / 2, H - nh / 2 - s / 2, s, s);
        CGPathRef path = navButtonPath(i, s);
        navButtons[i].path = path;
        CGPathRelease(path);
      }
    }
    if (darkStatus != darkStatusIcons || darkNav != darkHandle) {
      darkStatusIcons = darkStatus;
      darkHandle = darkNav;
      styleBars();
    }
    [CATransaction commit];
  });
}

// ---------------------------------------------------------------- zoom

// Window size only: the app keeps its pixels, the layer scales them, and input divides by the same factor.
// 0 = actual size (as opened), 1 = fit the screen's height, 2 = zoom in, 3 = zoom out.
static void layoutAfterZoom(void);
static void setZoom(int how) {
  NSWindow *win = simWindow;
  if (!win) return;
  float s = deviceScale;
  NSRect visible = win.screen.visibleFrame;
  CGFloat titleBar = win.frame.size.height - [win contentRectForFrameRect:win.frame].size.height;
  switch (how) {
    case 0: s = openScale; break;
    case 1: s = MAX(outerH() / (visible.size.height - titleBar), outerW() / visible.size.width); break;
    case 2: s = deviceScale / 1.25f; break;
    case 3: s = deviceScale * 1.25f; break;
  }
  s = MIN(MAX(s, openScale / 2.5f), openScale * 4);
  deviceScale = s;
  NSRect content = [win contentRectForFrameRect:win.frame];
  NSSize size = NSMakeSize(outerW() / s, outerH() / s);
  content.origin.y += content.size.height - size.height;
  content.size = size;
  NSRect frame = [win frameRectForContentRect:content];
  // Keep it on screen.
  if (NSMinY(frame) < NSMinY(visible)) frame.origin.y = NSMinY(visible);
  if (NSMaxY(frame) > NSMaxY(visible)) frame.origin.y = NSMaxY(visible) - frame.size.height;
  selfResizing = YES;
  [win setFrame:frame display:YES animate:NO];
  selfResizing = NO;
  layoutAfterZoom();
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeZoom(JNIEnv *env, jclass c, jint how) {
  onMain(^{ setZoom(how); });
}

// The window's content to the display's size (or the skin's frame) at the current zoom, its top left corner kept and
// on the Mac's screen; actualSize goes back to actual size first, zoomed out only as far as the screen needs.
static void sizeWindow(BOOL actualSize) {
  NSWindow *win = simWindow;
  // While the user drags an edge the window is already the size asked for (to a pixel): leave it to them.
  if (win.inLiveResize || scriptedLive || (win.styleMask & NSWindowStyleMaskFullScreen)) return;
  int w = outerW(), h = outerH();
  NSRect visible = win.screen.visibleFrame;
  NSRect frame = win.frame;
  CGFloat titleBar = frame.size.height - [win contentRectForFrameRect:frame].size.height;
  // Another device opens at actual size, and a display too big for the Mac's screen (a TV, say) zoomed out to fit. A
  // fold's other display keeps the device's size on the Mac's screen: the zoom times its panel's density against the
  // other's (the Galaxy Z TriFold's cover panel has 1.57 times the pixels per inch of its inner one).
  if (actualSize) deviceScale = foldScale > 0 ? foldScale : openScale;
  float fit = MAX(h / (visible.size.height - titleBar), w / visible.size.width);
  if (visible.size.width > 0 && fit > deviceScale) deviceScale = fit;
  NSSize size = NSMakeSize(w / deviceScale, h / deviceScale);
  NSRect content = [win contentRectForFrameRect:frame];
  // Keep the window's top left corner where it was, and on screen.
  if (foldWindow) {
    // A fold: the device stays where it is, so about the content's centre.
    content.origin.x += (content.size.width - size.width) / 2;
    content.origin.y += (content.size.height - size.height) / 2;
  } else {
    content.origin.y += content.size.height - size.height;
  }
  content.size = size;
  frame = [win frameRectForContentRect:content];
  if (foldWindow && NSMaxY(frame) > NSMaxY(visible)) frame.origin.y = NSMaxY(visible) - frame.size.height;
  if (NSMinY(frame) < NSMinY(visible)) frame.origin.y = NSMinY(visible);
  if (NSMaxX(frame) > NSMaxX(visible)) frame.origin.x = MAX(NSMinX(visible), NSMaxX(visible) - frame.size.width);
  if (foldWindow && NSMinX(frame) < NSMinX(visible)) frame.origin.x = NSMinX(visible);
  selfResizing = YES;
  [win setFrame:frame display:YES animate:NO];
  selfResizing = NO;
  frameLayer.contentsGravity = kCAGravityResize;
}

// ---------------------------------------------------------------- rotation

// New display size: new IOSurfaces (the old ones are released once Core Animation lets go of them), a window of
// the new shape, and overlays laid out again (the Java side re-sends the system bars).
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeResize(JNIEnv *env, jclass c, jint w, jint h, jboolean actualSize) {
  IOSurfaceRef old[SURFACES];
  for (int i = 0; i < SURFACES; i++) {
    old[i] = surfaces[i];
    NSDictionary *props = @{
      (id)kIOSurfaceWidth : @(w),
      (id)kIOSurfaceHeight : @(h),
      (id)kIOSurfaceBytesPerElement : @4,
      (id)kIOSurfacePixelFormat : @((uint32_t)'BGRA'),
    };
    surfaces[i] = IOSurfaceCreate((__bridge CFDictionaryRef)props);
  }
  nextSurface = 0;
  devW = w;
  devH = h;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    sizeWindow(actualSize);
    frameLayer.contentsScale = deviceScale;
    // The last frame stays up, pinned top left at its own size, until the first frame of the new size is presented
    // (nativePresent): cleared here, the window was black from each resize to that frame, ten times a second
    // through a drag of its edge.
    frameLayer.contentsGravity = frameLayer.contentsAreFlipped ? kCAGravityBottomLeft : kCAGravityTopLeft;
    pinnedForResize = YES;
    layoutAfterZoom();
    [CATransaction commit];
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  // The layer no longer shows them; Core Animation keeps its own reference to any it still holds.
  for (int i = 0; i < SURFACES; i++) {
    if (old[i]) CFRelease(old[i]);
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeSetTitle(JNIEnv *env, jclass c, jstring title) {
  const char *t = (*env)->GetStringUTFChars(env, title, NULL);
  NSString *ns = [NSString stringWithUTF8String:t];
  (*env)->ReleaseStringUTFChars(env, title, t);
  onMain(^{ simWindow.title = ns; canvasChanged(); });
}

// The status bar clock shows this zone (an IANA name), as the device's own clock would.
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeSetTimeZone(JNIEnv *env, jclass c, jstring zone) {
  const char *z = (*env)->GetStringUTFChars(env, zone, NULL);
  NSTimeZone *tz = [NSTimeZone timeZoneWithName:[NSString stringWithUTF8String:z]];
  (*env)->ReleaseStringUTFChars(env, zone, z);
  onMain(^{
    clockZone = tz;
    if (clockLayer) updateClock();
  });
}

// Sets the window's content size in points as a drag of its corner would end (the `window` control command), so
// scripts can check the path a user's resize takes.
// Returns 0, or 1 while a scripted drag is under way (its steps would undo this one), or 2 with a skin on (the window
// is the frame's size, and no resize would come of it).
JNIEXPORT jint JNICALL Java_dev_apksim_SimWindow_nativeDragResize(JNIEnv *env, jclass c, jint wPts, jint hPts, jint ms) {
  __block int refused = 0;
  dispatch_semaphore_t answered = dispatch_semaphore_create(0);
  onMain(^{
    refused = scriptedLive ? 1 : skinOn ? 2 : 0;
    dispatch_semaphore_signal(answered);
    if (refused) return;
    NSWindow *win = simWindow;
    NSRect from = [win contentRectForFrameRect:win.frame];
    void (^set)(CGFloat, CGFloat) = ^(CGFloat w, CGFloat h) {
      NSRect content = [win contentRectForFrameRect:win.frame];
      content.origin.y += content.size.height - h;
      content.size = NSMakeSize(w, h);
      [win setFrame:[win frameRectForContentRect:content] display:YES animate:NO];
    };
    if (ms <= 0) {
      set(wPts, hPts);
      return;
    }
    // Over ms of real time, 120 steps a second as a drag's mouse moves come, the run loop turning between them as it
    // does while AppKit tracks a live resize; then the drag's end.
    scriptedLive = YES;
    SimView *delegate = (SimView *)win.delegate;
    [delegate windowWillStartLiveResize:[NSNotification notificationWithName:NSWindowWillStartLiveResizeNotification object:win]];
    CFTimeInterval start = CACurrentMediaTime();
    NSTimer *timer = [NSTimer timerWithTimeInterval:1.0 / 120 repeats:YES block:^(NSTimer *t) {
      double f = MIN(1.0, (CACurrentMediaTime() - start) * 1000 / ms);
      set(round(from.size.width + (wPts - from.size.width) * f), round(from.size.height + (hPts - from.size.height) * f));
      if (f < 1.0) return;
      [t invalidate];
      scriptedLive = NO;
      [delegate windowDidEndLiveResize:[NSNotification notificationWithName:NSWindowDidEndLiveResizeNotification object:win]];
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
  });
  dispatch_semaphore_wait(answered, DISPATCH_TIME_FOREVER);
  return refused;
}

// The overlays are laid out in points: rebuild them for the new window size (the Java side re-sends the bars).
static void layoutSkin(void);
static void layoutAfterZoom(void) {
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  layoutSkin();  // the screen view into the frame, or back as the window's content
  if (!skinOn) frameLayer.frame = NSMakeRect(0, 0, devW / deviceScale, devH / deviceScale);
  [barsLayer removeFromSuperlayer];
  barsLayer = nil;
  darkStatusIcons = darkHandle = -1;
  [clockTimer invalidate];
  [bannerLayer removeFromSuperlayer];
  bannerLayer = nil;
  [CATransaction commit];
  buildKeyboard();  // laid out in points too
}

// ---------------------------------------------------------------- fold animation

// A folding device closing or opening (`fold`): the display changes size at once underneath, as on a device, and
// meanwhile the window is hidden and a transparent overlay plays the fold with the device as it is drawn (its skin's
// frame around the screen, or the bare screen without one): native/foldanim.m builds the layers, for a book, a
// clamshell or a tri-fold. nativeFoldBegin takes the device's pictures (lit, and with its screen off) before the
// switch; nativeFoldRun waits for the new display's first frames, takes its pictures and plays. The window is resized
// about its centre meanwhile (sizeWindow), at the other panel's pixel density (nativeFoldZoom), so the device folds in
// place at its own size. Nothing here runs without a visible window.
#include "foldanim.m"

static CGImageRef foldOldImage, foldOldDark;  // the device before the switch, lit and with its screen off
static NSRect foldOldRect;  // the old device on the Mac's screen, in the overlay's coordinates
static CGRect foldOldScreen;  // its screen in its picture, as fractions, top down
static long foldToken;      // a newer fold supersedes one still waiting or playing
static int foldHinge;       // Fold.Hinge's ordinal (FOLD_BOOK, FOLD_CLAMSHELL, FOLD_TRIFOLD)
static CGFloat foldThickness;
// The skin's fold look (Skinning.foldLook): its back picture, metal, body and keys; none without a skin.
static CGImageRef foldBack;
static int foldEdge = -1;
static CGRect foldBody;
static CGFloat foldBodyRadius, foldKeyAt[8];
static int foldKeyCount;
static FoldStage *foldStage;  // the running fold's scene, while its view draws it
static SCNView *foldView;

static CGImageRef surfaceImage(IOSurfaceRef s) {
  if (!s) return NULL;
  size_t w = IOSurfaceGetWidth(s), h = IOSurfaceGetHeight(s);
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(cs);
  if (!ctx) return NULL;
  IOSurfaceLock(s, kIOSurfaceLockReadOnly, NULL);
  uint8_t *src = IOSurfaceGetBaseAddress(s), *dst = CGBitmapContextGetData(ctx);
  size_t stride = IOSurfaceGetBytesPerRow(s), row = CGBitmapContextGetBytesPerRow(ctx);
  for (size_t y = 0; y < h; y++) memcpy(dst + y * row, src + y * stride, w * 4);
  IOSurfaceUnlock(s, kIOSurfaceLockReadOnly, NULL);
  CGImageRef img = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  return img;
}

static void addRoundedRect(CGContextRef ctx, CGRect r, CGFloat radius) {
  radius = MAX(0, MIN(radius, MIN(r.size.width, r.size.height) / 2));
  CGPathRef p = CGPathCreateWithRoundedRect(r, radius, radius, NULL);
  CGContextAddPath(ctx, p);
  CGPathRelease(p);
}

// A picture of devW x devH black glass: the screen switched off.
static CGImageRef blackImage(size_t w, size_t h) {
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, 0, cs, kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(cs);
  if (!ctx) return NULL;
  CGContextSetRGBFillColor(ctx, 0.01, 0.01, 0.015, 1);
  CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
  CGImageRef img = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  return img;
}

// The device as the window shows it now, in device pixels: the screen's picture (or, !lit, the screen off), inside the
// skin's frame when one is on (black glass behind it, the screen clipped to its corners), transparent outside the device.
static CGImageRef deviceImage(BOOL lit) {
  CGImageRef screen = lit ? surfaceImage((__bridge IOSurfaceRef)frameLayer.contents) : blackImage(devW, devH);
  if (!screen || !skinOn || !skinFrame) return screen;
  size_t W = skinOuterW, H = skinOuterH;
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(NULL, W, H, 8, 0, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(cs);
  if (!ctx) return screen;
  // The skin's rectangles are top down; the context is bottom up.
  addRoundedRect(ctx, CGRectMake(skinHole[0], (CGFloat)H - skinHole[1] - skinHole[3], skinHole[2], skinHole[3]), skinRadius);
  CGContextSetRGBFillColor(ctx, 0, 0, 0, 1);
  CGContextFillPath(ctx);
  CGContextSaveGState(ctx);
  CGRect sr = CGRectMake(skinScreenX, (CGFloat)H - skinScreenY - devH, devW, devH);
  addRoundedRect(ctx, sr, skinRadius);
  CGContextClip(ctx);
  CGContextDrawImage(ctx, sr, screen);
  // The status bar and gesture handle, which are layers over the screen (laid out top down, in points).
  if (barsLayer && lit) {
    CGContextTranslateCTM(ctx, sr.origin.x, sr.origin.y + sr.size.height);
    CGContextScaleCTM(ctx, deviceScale, -deviceScale);
    [barsLayer renderInContext:ctx];
  }
  CGContextRestoreGState(ctx);
  CGContextDrawImage(ctx, CGRectMake(0, 0, W, H), skinFrame);
  CGImageRelease(screen);
  CGImageRef img = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  return img;
}

// The device's rectangle (the window's content: the skin's frame, or the screen) in the overlay window, which covers
// the Mac screen the window is on.
static NSRect foldDeviceRect(void) {
  NSView *content = simWindow.contentView;
  NSRect r = [simWindow convertRectToScreen:[content convertRect:content.bounds toView:nil]];
  NSRect screen = foldWindow.frame;
  r.origin.x -= screen.origin.x;
  r.origin.y -= screen.origin.y;
  return r;
}

// Where the screen is in deviceImage's picture, as fractions of it, top down.
static CGRect deviceScreen(void) {
  if (!skinOn || !skinFrame || skinOuterW <= 0 || skinOuterH <= 0) return CGRectMake(0, 0, 1, 1);
  return CGRectMake((CGFloat)skinScreenX / skinOuterW, (CGFloat)skinScreenY / skinOuterH, (CGFloat)devW / skinOuterW, (CGFloat)devH / skinOuterH);
}

static void foldEnd(void) {
  if (foldWindow && getenv("APKSIM_FOLD_DEBUG")) NSLog(@"fold end: window shown again");
  if (foldWindow) {
    simWindow.alphaValue = 1;
    [foldWindow orderOut:nil];
    foldWindow = nil;
  }
  if (foldView) {
    foldView.playing = NO;
    foldView.delegate = nil;
    [foldView removeFromSuperview];
    foldView = nil;
  }
  foldStage = nil;
  if (foldOldImage) CGImageRelease(foldOldImage);
  if (foldOldDark) CGImageRelease(foldOldDark);
  foldOldImage = foldOldDark = NULL;
  if (foldBack) CGImageRelease(foldBack);
  foldBack = NULL;
}

// The fold played to its end: the window comes back under the overlay first, and once it is on the screen (two display
// frames) the overlay fades out over it. Removing both at once showed the desktop for a frame (the window was not yet
// composited), and the last frame of the 3D scene (lit, with reflections) jumped to the window's flat picture.
static void foldFinish(long token) {
  if (token != foldToken || !foldWindow) return;
  simWindow.alphaValue = 1;
  NSWindow *overlay = foldWindow;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.034 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (token != foldToken || foldWindow != overlay) return;
    [NSAnimationContext runAnimationGroup:^(NSAnimationContext *ctx) {
      ctx.duration = 0.2;
      ctx.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
      overlay.animator.alphaValue = 0;
    } completionHandler:^{
      if (token == foldToken && foldWindow == overlay) foldEnd();
    }];
  });
}

// Shader warm-up: the first fold of a process waited ~0.3 s while SceneKit built its pipelines. Once a folding device's
// window is up, a tiny fold plays in a tiny, nearly transparent window of its own for a moment: the same view, lighting,
// shadows, materials and antialiasing as a real fold, so a real one finds its pipelines built.
static BOOL foldWarmed;
static NSWindow *foldWarmWindow;
static FoldStage *foldWarmStage;

static CGImageRef foldWarmPicture(void) {
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(NULL, 64, 64, 8, 0, cs, kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(cs);
  CGContextSetRGBFillColor(ctx, 0.3, 0.4, 0.6, 1);
  CGContextFillRect(ctx, CGRectMake(4, 4, 56, 56));
  CGImageRef img = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  return img;
}

static void foldWarmUp(void) {
  if (foldWarmed || !simWindow || !simWindow.screen) return;
  foldWarmed = YES;
  CGImageRef pic = foldWarmPicture();
  FoldSpec f = {0};
  f.hinge = FOLD_BOOK;
  f.thickness = 0.04;
  f.openLit = f.openDark = f.closedLit = f.closedDark = f.back = pic;
  f.edge = 0x6e7075;
  f.body = CGRectMake(0.06, 0.06, 0.88, 0.88);
  f.bodyRadius = 0.08;
  f.keys = 1;
  f.key[0] = 0.3;
  f.key[1] = 0.4;
  f.openRect = CGRectMake(4, 4, 24, 24);
  f.closedRect = CGRectMake(10, 4, 12, 24);
  f.openScreen = CGRectMake(0.1, 0.1, 0.8, 0.8);
  f.closing = YES;
  f.seconds = 0.25;
  NSRect at = NSMakeRect(NSMinX(simWindow.screen.visibleFrame), NSMinY(simWindow.screen.visibleFrame), 32, 32);
  NSWindow *w = [[NSWindow alloc] initWithContentRect:at styleMask:NSWindowStyleMaskBorderless backing:NSBackingStoreBuffered defer:NO];
  w.releasedWhenClosed = NO;
  w.opaque = NO;
  w.backgroundColor = NSColor.clearColor;
  w.hasShadow = NO;
  w.ignoresMouseEvents = YES;
  w.alphaValue = 0.01;  // drawn (a window at 0 may be skipped), not seen
  FoldStage *stage = [[FoldStage alloc] initWithSpec:&f view:CGRectMake(0, 0, 32, 32)];
  CGImageRelease(pic);
  SCNView *view = [[SCNView alloc] initWithFrame:NSMakeRect(0, 0, 32, 32) options:@{SCNPreferredRenderingAPIKey : @(SCNRenderingAPIMetal)}];
  view.scene = stage.scene;
  view.pointOfView = stage.cameraNode;
  view.backgroundColor = NSColor.clearColor;
  view.antialiasingMode = SCNAntialiasingModeMultisampling4X;
  view.rendersContinuously = YES;
  view.delegate = stage;
  w.contentView = view;
  stage.finished = ^{
    view.playing = NO;
    view.delegate = nil;
    [foldWarmWindow orderOut:nil];
    foldWarmWindow = nil;
    foldWarmStage = nil;
    if (getenv("APKSIM_FOLD_DEBUG")) NSLog(@"fold warm-up: done");
  };
  foldWarmWindow = w;
  foldWarmStage = stage;
  [w orderFrontRegardless];
  view.playing = YES;
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeFoldWarm(JNIEnv *env, jclass c) {
  // A second after asking: not in the way of the app's first frames.
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ foldWarmUp(); });
}

static void foldPlay(BOOL closing, double seconds) {
  CGImageRef newImage = deviceImage(YES), newDark = deviceImage(NO);
  if (!newImage || !newDark || !foldOldImage || !foldOldDark || !foldWindow) {
    if (newImage) CGImageRelease(newImage);
    if (newDark) CGImageRelease(newDark);
    foldEnd();
    return;
  }
  NSRect newRect = foldDeviceRect();
  if (getenv("APKSIM_FOLD_DEBUG")) NSLog(@"fold play: %s, hinge %d, over %.2f s, new device %@, picture %zux%zu", closing ? "closing" : "opening", foldHinge, seconds, NSStringFromRect(newRect), CGImageGetWidth(newImage), CGImageGetHeight(newImage));
  FoldSpec f = {0};
  f.back = foldBack;
  f.edge = foldEdge;
  f.body = foldBody;
  f.bodyRadius = foldBodyRadius;
  f.keys = foldKeyCount;
  memcpy(f.key, foldKeyAt, sizeof foldKeyAt);
  f.hinge = foldHinge;
  f.thickness = foldThickness;
  f.openLit = closing ? foldOldImage : newImage;
  f.openDark = closing ? foldOldDark : newDark;
  f.closedLit = closing ? newImage : foldOldImage;
  f.closedDark = closing ? newDark : foldOldDark;
  f.openRect = closing ? foldOldRect : newRect;
  f.closedRect = closing ? newRect : foldOldRect;
  f.openScreen = closing ? foldOldScreen : deviceScreen();
  f.closing = closing;
  f.seconds = seconds;
  const char *dump = getenv("APKSIM_FOLD_FRAMES");
  if (dump) foldDump(&f, dump, 13);
  // The scene in 3D over the whole overlay (the Mac's screen), in its coordinates; the still picture of the device
  // stays under it until the scene's first frame is drawn.
  NSView *content = foldWindow.contentView;
  // Only where the device can be (open, closed, and as it nears the viewer), not the whole screen: the view's Metal
  // layer is opaque, with nothing drawn, until SceneKit's first frame, and a full-screen one flashed the whole screen.
  CGRect reach = CGRectIntersection(CGRectIntegral(CGRectInset(CGRectUnion(f.openRect, f.closedRect), -f.openRect.size.width * 0.45,
                                                               -f.openRect.size.height * 0.35)), content.bounds);
  FoldStage *stage = [[FoldStage alloc] initWithSpec:&f view:reach];  // in the overlay's coordinates, as the device's
  SCNView *view = [[SCNView alloc] initWithFrame:reach options:@{SCNPreferredRenderingAPIKey : @(SCNRenderingAPIMetal)}];
  view.scene = stage.scene;
  view.pointOfView = stage.cameraNode;
  view.backgroundColor = NSColor.clearColor;
  view.antialiasingMode = SCNAntialiasingModeMultisampling4X;
  view.preferredFramesPerSecond = 120;
  view.rendersContinuously = YES;
  view.delegate = stage;
  view.wantsLayer = YES;
  view.layer.opaque = NO;
  view.alphaValue = 0;  // shown once its first frame is drawn (the still is under it until then)
  long token = foldToken;
  CALayer *still = content.layer.sublayers.firstObject;
  // The landing: in the run's last ~13% the window's own picture of the new device (what it will show) fades in over
  // the 3D device, which by then lies under it to the pixel but for details (its keys, the rounding of a hinge's
  // corners); the overlay then ends on exactly the window's image, and the window takes over with nothing to change.
  NSView *landing = [[NSView alloc] initWithFrame:content.bounds];
  landing.wantsLayer = YES;
  CALayer *endPicture = [CALayer layer];
  endPicture.frame = newRect;
  endPicture.contents = (__bridge id)newImage;
  endPicture.contentsGravity = kCAGravityResize;
  endPicture.opacity = 0;
  [landing.layer addSublayer:endPicture];
  stage.firstFrame = ^{
    if (token == foldToken) {
      CABasicAnimation *in = [CABasicAnimation animationWithKeyPath:@"opacity"];
      in.fromValue = @0;
      in.toValue = @1;
      in.beginTime = CACurrentMediaTime() + seconds * 0.86;
      in.duration = seconds * 0.13;
      in.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
      in.fillMode = kCAFillModeForwards;
      in.removedOnCompletion = NO;
      [endPicture addAnimation:in forKey:@"land"];
    }
    if (getenv("APKSIM_FOLD_DEBUG")) NSLog(@"fold first frame drawn");
    if (token == foldToken) view.alphaValue = 1;
    // The 3D scene's first frame is the still picture to the pixel (its screens flat); the still goes once that frame
    // has surely reached the screen, a few display frames on, never before.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      if (token == foldToken) still.hidden = YES;
    });
  };
  stage.finished = ^{
    foldFinish(token);
  };
  foldStage = stage;
  foldView = view;
  [content addSubview:view];
  [content addSubview:landing positioned:NSWindowAbove relativeTo:view];
  view.playing = YES;
  CGImageRelease(newImage);
  CGImageRelease(newDark);
}

// Before the display changes: 1 when an animation will play (a visible window with a frame on it).
JNIEXPORT jboolean JNICALL Java_dev_apksim_SimWindow_nativeFoldBegin(JNIEnv *env, jclass c, jint hinge, jfloat thickness,
                                                                       jbyteArray backPng, jint edge, jfloatArray geom) {
  __block BOOL ok = NO;
  // The skin's back picture, decoded here (any thread), and its geometry: body x, y, w, h, radius, then key pairs.
  __block CGImageRef back = NULL;
  if (backPng) {
    jsize n = (*env)->GetArrayLength(env, backPng);
    jbyte *bytes = (*env)->GetByteArrayElements(env, backPng, NULL);
    CFDataRef data = CFDataCreate(NULL, (const UInt8 *)bytes, n);
    (*env)->ReleaseByteArrayElements(env, backPng, bytes, JNI_ABORT);
    CGDataProviderRef provider = CGDataProviderCreateWithCFData(data);
    back = CGImageCreateWithPNGDataProvider(provider, NULL, false, kCGRenderingIntentDefault);
    CGDataProviderRelease(provider);
    CFRelease(data);
  }
  struct { float v[13]; int n; } g = {{0}, 0};  // a struct: a block copies it, as it cannot a bare array
  if (geom) {
    g.n = MIN(13, (*env)->GetArrayLength(env, geom));
    (*env)->GetFloatArrayRegion(env, geom, 0, g.n, g.v);
  }
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    foldToken++;
    foldEnd();
    NSWindow *win = simWindow;
    if (win && win.visible && !win.miniaturized && !(win.styleMask & NSWindowStyleMaskFullScreen) && win.screen) {
      foldHinge = hinge;
      foldThickness = thickness;
      foldBack = back;
      back = NULL;
      foldEdge = edge;
      foldBody = g.n >= 5 ? CGRectMake(g.v[0], g.v[1], g.v[2], g.v[3]) : CGRectZero;
      foldBodyRadius = g.n >= 5 ? g.v[4] : 0;
      foldKeyCount = g.n > 5 ? MIN(4, (g.n - 5) / 2) : 0;
      for (int i = 0; i < 2 * foldKeyCount; i++) foldKeyAt[i] = g.v[5 + i];
      foldOldImage = deviceImage(YES);
      foldOldDark = deviceImage(NO);
      foldOldScreen = deviceScreen();
      if (foldOldImage && foldOldDark) {
        foldWindow = [[NSWindow alloc] initWithContentRect:win.screen.frame styleMask:NSWindowStyleMaskBorderless
                                                   backing:NSBackingStoreBuffered defer:NO];
        foldWindow.releasedWhenClosed = NO;
        foldWindow.opaque = NO;
        foldWindow.backgroundColor = NSColor.clearColor;
        foldWindow.hasShadow = NO;
        foldWindow.ignoresMouseEvents = YES;
        foldWindow.contentView.wantsLayer = YES;
        foldOldRect = foldDeviceRect();
        CALayer *old = [CALayer layer];
        old.frame = foldOldRect;
        old.contents = (__bridge id)foldOldImage;
        old.contentsGravity = kCAGravityResize;
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        [foldWindow.contentView.layer addSublayer:old];
        [CATransaction commit];
        // Above the window, but not its child: a child window moves with its parent, and the window is about to be
        // resized about its centre under an overlay whose rectangles must stay put.
        // Over the menu bar and the Dock: the device may swing past them for a moment (it nears the viewer as it turns).
        foldWindow.level = NSMainMenuWindowLevel + 1;
        foldWindow.collectionBehavior = win.collectionBehavior;  // a floating window may be on another app's full-screen Space
        [foldWindow orderWindow:NSWindowAbove relativeTo:win.windowNumber];
        [CATransaction flush];
        [foldWindow displayIfNeeded];
        ok = YES;
        // APKSIM_FOLD_DEBUG=1 logs the animation's steps (scripts cannot see the overlay).
        if (getenv("APKSIM_FOLD_DEBUG")) NSLog(@"fold begin: old device %@ on overlay %@, picture %zux%zu", NSStringFromRect(foldOldRect), NSStringFromRect(foldWindow.frame), CGImageGetWidth(foldOldImage), CGImageGetHeight(foldOldImage));
      }
    }
    if (!ok) {
      dispatch_semaphore_signal(done);
      return;
    }
    // The window goes (the device alone until the fold is over: no title bar, no window changing shape) only once the
    // overlay with the device's picture is on the screen, two display frames on: hidden at once, a frame could show
    // neither.
    long token = foldToken;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.034 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      if (token == foldToken && foldWindow) simWindow.alphaValue = 0;
      dispatch_semaphore_signal(done);
    });
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  if (back) CGImageRelease(back);  // no fold to draw it in
  return ok;
}

// A fold is switching displays: until it is done (ratio 0), the window's actual size is this zoom times ratio, the
// other panel's pixel density against this one's (DeviceControls' fold): the display's resize and the skin's frame
// for it both size the window.
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeFoldZoom(JNIEnv *env, jclass c, jfloat ratio) {
  onMain(^{ foldScale = ratio > 0 ? MIN(MAX(deviceScale * ratio, openScale / 2.5f), openScale * 4) : 0; });
}

// After the display changed: plays once the new display has drawn two frames (the first after a recreate may be
// partial), or after 0.6 s with whatever is there.
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeFoldRun(JNIEnv *env, jclass c, jboolean closing, jint ms) {
  onMain(^{
    if (!foldWindow) return;
    long token = foldToken, from = commits;
    __block int polls = 0;
    // The window is invisible until the fold ends: whatever keeps the animation from finishing (the app hidden, the
    // display asleep), it comes back.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((ms / 1000.0 + 2.5) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      if (token == foldToken && foldWindow) foldEnd();
    });
    NSTimer *wait = [NSTimer timerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *t) {
      if (token != foldToken) {
        [t invalidate];
        return;
      }
      polls++;
      if ((commits >= from + 2 && frameLayer.contents) || polls > 36) {
        [t invalidate];
        foldPlay(closing, ms / 1000.0);
      }
    }];
    [NSRunLoop.mainRunLoop addTimer:wait forMode:NSRunLoopCommonModes];
  });
}

// ---------------------------------------------------------------- skins

// The frame view: the window's content while a skin is on, with the screen view (SimView) inside it at the skin's
// screen rectangle. Clicks on the frame land here and go no further; the screen view takes its own as before, so the
// app's coordinates are unchanged. The frame image is a layer above the screen (its hole shows the screen through,
// and its anti-aliased edge falls over the screen's), clipped by nothing.
@interface SkinView : NSView
@end
@implementation SkinView
- (BOOL)isFlipped { return YES; }
- (void)mouseDown:(NSEvent *)e {}
- (void)mouseDragged:(NSEvent *)e {}
- (void)mouseUp:(NSEvent *)e {}
- (void)rightMouseDown:(NSEvent *)e {}
- (void)scrollWheel:(NSEvent *)e {}
@end

// An image turned by quarter turns counterclockwise (1: its top edge on the left), as Skinning.turnRect turns rects.
static CGImageRef turnImage(CGImageRef img, int q) {
  q &= 3;
  if (!img) return NULL;
  if (q == 0) return CGImageRetain(img);
  size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
  size_t W = q % 2 ? h : w, H = q % 2 ? w : h;
  CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGContextRef ctx = CGBitmapContextCreate(NULL, W, H, 8, 0, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  CGColorSpaceRelease(cs);
  // The context is y-up: a positive angle turns counterclockwise as seen.
  switch (q) {
    case 1: CGContextTranslateCTM(ctx, W, 0); CGContextRotateCTM(ctx, M_PI_2); break;
    case 2: CGContextTranslateCTM(ctx, W, H); CGContextRotateCTM(ctx, M_PI); break;
    case 3: CGContextTranslateCTM(ctx, 0, H); CGContextRotateCTM(ctx, -M_PI_2); break;
  }
  CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
  CGImageRef out = CGBitmapContextCreateImage(ctx);
  CGContextRelease(ctx);
  return out;
}

static CGImageRef decodeImage(JNIEnv *env, jbyteArray bytes) {
  if (!bytes) return NULL;
  jsize n = (*env)->GetArrayLength(env, bytes);
  NSMutableData *d = [NSMutableData dataWithLength:n];
  (*env)->GetByteArrayRegion(env, bytes, 0, n, d.mutableBytes);
  NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:d];
  return rep.CGImage ? CGImageRetain(rep.CGImage) : NULL;
}

// Lays the screen view out in the frame view (skin on), or makes it the window's content again (off).
static void layoutSkin(void) {
  NSWindow *win = simView.window ?: simWindow;
  if (!win || !simView) return;
  CGFloat s = deviceScale;
  if (!skinOn) {
    if (win.contentView != simView) {
      [simView removeFromSuperview];
      win.contentView = simView;
      [win makeFirstResponder:simView];
      simView.frame = NSMakeRect(0, 0, devW / s, devH / s);
    }
    frameLayer.cornerRadius = 0;
    frameLayer.masksToBounds = NO;
    frameLayer.mask = nil;
    // The layers let go of the skin's images, which nativeSetSkin has released: nothing holds them while it is off.
    skinFrameLayer.contents = nil;
    skinMaskLayer.contents = nil;
    skinHoleMaskLayer.contents = nil;
    skinHoleLayer.mask = nil;
    return;
  }
  if (!skinView) {
    skinView = [[SkinView alloc] initWithFrame:NSMakeRect(0, 0, skinOuterW / s, skinOuterH / s)];
    skinView.wantsLayer = YES;
    skinFrameLayer = [CALayer layer];
    skinFrameLayer.zPosition = 100;
    skinFrameLayer.contentsGravity = kCAGravityResize;
    skinMaskLayer = [CALayer layer];
    skinMaskLayer.contentsGravity = kCAGravityResize;
    // Black under the screen, in the hole's own shape: the frame's hole and the display agree only within 1%.
    skinHoleLayer = [CALayer layer];
    skinHoleLayer.zPosition = -10;
    skinHoleLayer.backgroundColor = CGColorGetConstantColor(kCGColorBlack);
    skinHoleMaskLayer = [CALayer layer];  // the mask again: a layer masks only one other
    skinHoleMaskLayer.contentsGravity = kCAGravityResize;
  }
  if (win.contentView != skinView) {
    [simView removeFromSuperview];
    win.contentView = skinView;
    [skinView addSubview:simView];
    [win makeFirstResponder:simView];
  }
  skinView.frame = NSMakeRect(0, 0, skinOuterW / s, skinOuterH / s);
  simView.frame = NSMakeRect(skinScreenX / s, skinScreenY / s, devW / s, devH / s);
  if (skinFrameLayer.superlayer != skinView.layer) [skinView.layer addSublayer:skinFrameLayer];
  if (skinHoleLayer.superlayer != skinView.layer) [skinView.layer addSublayer:skinHoleLayer];
  // The layer's coordinates are its view's (flipped, top down) as AppKit sets them up for a flipped layer-backed view.
  skinHoleLayer.frame = CGRectMake(skinHole[0] / s, skinView.layer.geometryFlipped ? skinHole[1] / s
                                   : (skinOuterH - skinHole[1] - skinHole[3]) / s, skinHole[2] / s, skinHole[3] / s);
  skinHoleLayer.cornerRadius = skinMask ? 0 : skinRadius / s;
  // With a mask the backing takes the screen's shape too: its corners outside a round watch face stay transparent.
  if (skinMask) {
    skinHoleMaskLayer.frame = skinHoleLayer.bounds;
    skinHoleMaskLayer.contents = (__bridge id)skinMask;
    skinHoleLayer.mask = skinHoleMaskLayer;
  } else {
    skinHoleLayer.mask = nil;
  }
  skinFrameLayer.frame = skinView.layer.bounds;
  skinFrameLayer.contents = (__bridge id)skinFrame;
  frameLayer.cornerRadius = skinMask ? 0 : skinRadius / s;
  frameLayer.masksToBounds = skinRadius > 0 && !skinMask;
  if (skinMask) {
    skinMaskLayer.frame = frameLayer.bounds;
    skinMaskLayer.contents = (__bridge id)skinMask;
    frameLayer.mask = skinMaskLayer;
  } else {
    frameLayer.mask = nil;
  }
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeSetSkin(JNIEnv *env, jclass c, jbyteArray jframe, jint frameTurns,
    jbyteArray jmask, jint maskTurns, jint ow, jint oh, jintArray jhole, jint sx, jint sy, jint radius) {
  jint hole[4] = {0, 0, 0, 0};
  if (jhole) (*env)->GetIntArrayRegion(env, jhole, 0, 4, hole);
  int h0 = hole[0], h1 = hole[1], h2 = hole[2], h3 = hole[3];
  CGImageRef frame = NULL, mask = NULL;
  if (jframe) {
    CGImageRef f = decodeImage(env, jframe);
    frame = turnImage(f, frameTurns);
    if (f) CGImageRelease(f);
    CGImageRef m = decodeImage(env, jmask);
    mask = turnImage(m, maskTurns);
    if (m) CGImageRelease(m);
  }
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    NSWindow *win = simWindow;
    if (!frame && !skinOn) {  // no skin before or after (a rotation without one): the window keeps its size and zoom
      dispatch_semaphore_signal(done);
      return;
    }
    if (skinFrame) CGImageRelease(skinFrame);
    if (skinMask) CGImageRelease(skinMask);
    skinFrame = frame;
    skinMask = mask;
    skinOn = frame != NULL;
    skinOuterW = ow;
    skinOuterH = oh;
    skinScreenX = sx;
    skinScreenY = sy;
    skinRadius = radius;
    skinHole[0] = h0;
    skinHole[1] = h1;
    skinHole[2] = h2;
    skinHole[3] = h3;
    // The frame has its own shape: the window is not resized by dragging while it is on (zoom still works).
    // None of this is the user resizing the display: a style change or a new content view resizes the window too.
    selfResizing = YES;
    if (skinOn) win.styleMask &= ~NSWindowStyleMaskResizable;
    else win.styleMask |= NSWindowStyleMaskResizable;
    selfResizing = NO;
    // Back to actual size without one (a frame may have needed the window zoomed out), and for a fold's other frame.
    sizeWindow(!skinOn || foldWindow != nil);
    selfResizing = YES;
    layoutAfterZoom();
    selfResizing = NO;
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeSetSkinMenu(JNIEnv *env, jclass c, jobjectArray jtitles) {
  NSMutableArray<NSString *> *titles = [NSMutableArray array];
  jsize n = (*env)->GetArrayLength(env, jtitles);
  for (jsize i = 0; i < n; i++) {
    // UTF-16, not JNI's modified UTF-8: a title with an emoji (a supplementary character) is not valid UTF-8 there,
    // and stringWithUTF8String: would give nil.
    jstring t = (*env)->GetObjectArrayElement(env, jtitles, i);
    const jchar *u = (*env)->GetStringChars(env, t, NULL);
    NSString *title = [NSString stringWithCharacters:u length:(NSUInteger)(*env)->GetStringLength(env, t)];
    (*env)->ReleaseStringChars(env, t, u);
    (*env)->DeleteLocalRef(env, t);
    [titles addObject:title ?: @"?"];
  }
  onMain(^{
    while (skinMenu.numberOfItems > 1) {
      NSMenuItem *old = [skinMenu itemAtIndex:skinMenu.numberOfItems - 1];
      [menuItems removeObjectForKey:@(old.tag)];
      [skinMenu removeItem:old];
    }
    if (titles.count) [skinMenu addItem:[NSMenuItem separatorItem]];
    for (NSUInteger i = 0; i < titles.count; i++) addItem(skinMenu, titles[i], TAG_SKIN_FIRST + 1 + (int)i, nil, 0);
  });
}

// A left click at a point of the window's content (points from its top left), sent through the window: the view
// under it takes it, as a real click (`window click X Y`).
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeClick(JNIEnv *env, jclass c, jfloat x, jfloat y) {
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    NSWindow *win = simWindow;
    NSView *content = win.contentView;
    NSPoint p = [content convertPoint:NSMakePoint(x, content.isFlipped ? y : content.bounds.size.height - y) toView:nil];
    NSTimeInterval now = [NSProcessInfo processInfo].systemUptime;
    for (int i = 0; i < 2; i++) {
      NSEvent *e = [NSEvent mouseEventWithType:i == 0 ? NSEventTypeLeftMouseDown : NSEventTypeLeftMouseUp location:p
                                 modifierFlags:0 timestamp:now + i * 0.05 windowNumber:win.windowNumber context:nil
                                   eventNumber:0 clickCount:1 pressure:i == 0 ? 1 : 0];
      [win sendEvent:e];
    }
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
}

// ---------------------------------------------------------------- software keyboard

// Drawn over the app like an IME window; the app already has the IME insets (SoftKeyboard.java). A click on a key
// posts the character (or Delete/Enter) as the hardware keyboard would.
static CALayer *keyboardLayer;
static BOOL keyboardShift, keyboardSymbols;
typedef struct { CGRect r; unichar ch; int code; } Key;  // code: 0 char, 1 shift, 2 delete, 3 enter, 4 symbols
static Key keys[64];
static int keyCount;

static void buildKeyboard(void) {
  [keyboardLayer removeFromSuperlayer];
  keyboardLayer = nil;
  keyCount = 0;
  if (!keyboardPx || !frameLayer) return;
  CGFloat W = devW / deviceScale, H = devH / deviceScale, kh = keyboardPx / deviceScale;
  CGFloat scale = simWindow.backingScaleFactor ?: 2;
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  keyboardLayer = [CALayer layer];
  keyboardLayer.frame = CGRectMake(0, H - kh, W, kh);
  keyboardLayer.backgroundColor = [NSColor colorWithWhite:0.17 alpha:1].CGColor;
  keyboardLayer.zPosition = 9;  // the system bars draw over it
  if (barsLayer) [frameLayer insertSublayer:keyboardLayer below:barsLayer];
  else [frameLayer addSublayer:keyboardLayer];
  NSArray<NSString *> *rows = keyboardSymbols ? @[ @"1234567890", @"@#$%&-+()/", @"*\"':;!?", @"" ]
                                              : @[ @"qwertyuiop", @"asdfghjkl", @"zxcvbnm", @"" ];
  CGFloat bottomInset = barsLayer ? MAX(0, barsNav) : 0;
  CGFloat rowH = (kh - bottomInset - 8) / 4, gap = 5, kw = (W - gap * 11) / 10;
  for (int r = 0; r < 4; r++) {
    NSString *row = rows[r];
    CGFloat y = 6 + r * rowH;
    NSMutableArray *rowKeys = [NSMutableArray array];
    if (r == 2) [rowKeys addObject:@[ keyboardSymbols ? @"" : (keyboardShift ? @"⇧" : @"⇧"), @1, @1.4 ]];
    for (NSUInteger i = 0; i < row.length; i++) {
      NSString *c = [row substringWithRange:NSMakeRange(i, 1)];
      [rowKeys addObject:@[ keyboardShift ? c.uppercaseString : c, @0, @1 ]];
    }
    if (r == 2) [rowKeys addObject:@[ @"⌫", @2, @1.4 ]];
    if (r == 3) {
      [rowKeys addObject:@[ keyboardSymbols ? @"ABC" : @"?123", @4, @1.6 ]];
      [rowKeys addObject:@[ @",", @0, @1 ]];
      [rowKeys addObject:@[ @" ", @0, @4.6 ]];
      [rowKeys addObject:@[ @".", @0, @1 ]];
      [rowKeys addObject:@[ @"⏎", @3, @1.6 ]];
    }
    CGFloat units = 0;
    for (NSArray *k in rowKeys) units += [k[2] doubleValue];
    CGFloat x = (W - (units * kw + (rowKeys.count - 1) * gap)) / 2;
    for (NSArray *k in rowKeys) {
      NSString *label = k[0];
      CGFloat width = [k[2] doubleValue] * kw;
      if (label.length && keyCount < 64) {
        CGRect kr = CGRectMake(x, y, width, rowH - gap);
        CALayer *key = [CALayer layer];
        key.frame = kr;
        key.cornerRadius = 6;
        key.backgroundColor = ([k[1] intValue] ? [NSColor colorWithWhite:0.32 alpha:1] : [NSColor colorWithWhite:0.42 alpha:1]).CGColor;
        CATextLayer *t = [CATextLayer layer];
        t.string = [label isEqualToString:@" "] ? @"space" : label;
        t.font = (__bridge CFTypeRef)[NSFont systemFontOfSize:15];
        t.fontSize = [label isEqualToString:@" "] ? 12 : 15;
        t.alignmentMode = kCAAlignmentCenter;
        t.foregroundColor = NSColor.whiteColor.CGColor;
        t.contentsScale = scale;
        t.frame = CGRectMake(0, (kr.size.height - 19) / 2, kr.size.width, 19);
        [key addSublayer:t];
        [keyboardLayer addSublayer:key];
        keys[keyCount++] = (Key){CGRectOffset(kr, 0, H - kh), [label characterAtIndex:0], [k[1] intValue]};
      }
      x += width + gap;
    }
  }
  [CATransaction commit];
}

// From mouseDown: true if the click was on the keyboard (a key typed, or the gap between keys).
static BOOL keyboardHit(NSPoint p) {
  if (!keyboardLayer || p.y < CGRectGetMinY(keyboardLayer.frame)
      || (barsLayer && barsButtons && p.y >= CGRectGetMaxY(keyboardLayer.frame) - barsNav)) return NO;
  for (int i = 0; i < keyCount; i++) {
    if (!CGRectContainsPoint(keys[i].r, p)) continue;
    switch (keys[i].code) {
      case 0:
        post(EV_CHAR, 0, 0, (float)keys[i].ch);
        if (keyboardShift) {
          keyboardShift = NO;
          buildKeyboard();
        }
        break;
      case 1: keyboardShift = !keyboardShift; buildKeyboard(); break;
      case 2: post(EV_KEY, 0, 0, 67); break;
      case 3: post(EV_KEY, 0, 0, 66); break;
      case 4: keyboardSymbols = !keyboardSymbols; buildKeyboard(); break;
    }
    break;
  }
  return YES;
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeShowKeyboard(JNIEnv *env, jclass c, jint px) {
  onMain(^{
    keyboardPx = px;
    keyboardShift = keyboardSymbols = NO;
    buildKeyboard();
    if (barsLayer) styleNavigation();
  });
}

// ---------------------------------------------------------------- heads-up notifications

static CATextLayer *bannerApp, *bannerTitle, *bannerText;
static NSTimer *bannerTimer;

static CATextLayer *bannerLine(CGFloat size, NSFontWeight weight, CGFloat y, CGFloat width, CGFloat scale) {
  CATextLayer *t = [CATextLayer layer];
  t.font = (__bridge CFTypeRef)[NSFont systemFontOfSize:size weight:weight];
  t.fontSize = size;
  t.contentsScale = scale;
  t.truncationMode = kCATruncationEnd;
  t.frame = CGRectMake(14, y, width - 28, size + 4);
  [bannerLayer addSublayer:t];
  return t;
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeShowBanner(JNIEnv *env, jclass c, jstring japp, jstring jtitle, jstring jtext) {
  NSString *strs[3];
  jstring js[3] = {japp, jtitle, jtext};
  for (int i = 0; i < 3; i++) {
    const char *u = (*env)->GetStringUTFChars(env, js[i], NULL);
    strs[i] = [NSString stringWithUTF8String:u];
    (*env)->ReleaseStringUTFChars(env, js[i], u);
  }
  NSString *app = strs[0], *title = strs[1], *text = strs[2];
  onMain(^{
    if (!frameLayer) return;
    CGFloat W = devW / deviceScale, top = 48 / deviceScale + 6;
    CGFloat scale = simWindow.backingScaleFactor ?: 2;
    if (!bannerLayer) {
      bannerLayer = [CALayer layer];
      bannerLayer.frame = CGRectMake(8, top, W - 16, 70);
      bannerLayer.cornerRadius = 18;
      bannerLayer.backgroundColor = [NSColor colorWithWhite:0.16 alpha:0.96].CGColor;
      bannerLayer.shadowOpacity = 0.35;
      bannerLayer.shadowRadius = 8;
      bannerLayer.shadowOffset = CGSizeMake(0, -2);
      bannerLayer.zPosition = 30;
      [frameLayer addSublayer:bannerLayer];
      bannerApp = bannerLine(11, NSFontWeightRegular, 10, W - 16, scale);
      bannerApp.foregroundColor = [NSColor colorWithWhite:0.75 alpha:1].CGColor;
      bannerTitle = bannerLine(13, NSFontWeightSemibold, 26, W - 16, scale);
      bannerTitle.foregroundColor = NSColor.whiteColor.CGColor;
      bannerText = bannerLine(13, NSFontWeightRegular, 44, W - 16, scale);
      bannerText.foregroundColor = [NSColor colorWithWhite:0.9 alpha:1].CGColor;
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    bannerApp.string = app;
    bannerTitle.string = title;
    bannerText.string = text;
    bannerLayer.hidden = NO;
    [CATransaction commit];
    [bannerTimer invalidate];
    bannerTimer = [NSTimer scheduledTimerWithTimeInterval:5 repeats:NO block:^(NSTimer *t) { bannerLayer.hidden = YES; }];
  });
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeHideBanner(JNIEnv *env, jclass c) {
  onMain(^{ bannerLayer.hidden = YES; });
}

// ---------------------------------------------------------------- questions (permission prompts)

// A sheet on the window, so neither thread blocks: the Java side polls for the answer.
static volatile int askAnswer = -1;
static NSAlert *askAlert;
static NSOpenPanel *pickPanel;
static dispatch_block_t queuedAsk, queuedPick;

// AppKit orders a hidden window in when attaching a sheet. Keep the request answerable through
// --control while parked, and attach only when the user actually brings the window up.
static void presentCanvasSheets(void) {
  if (launchMode == WIN_CANVAS) {
    canvasAttention(askAlert || pickPanel);
    if (!simWindow.visible || simWindow.miniaturized || NSApp.hidden) return;
  }
  dispatch_block_t ask = queuedAsk, pick = queuedPick;
  queuedAsk = queuedPick = nil;
  if (ask) ask();
  if (pick) pick();
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeAsk(JNIEnv *env, jclass c, jstring jtitle, jstring jmessage, jobjectArray jbuttons) {
  const char *t = (*env)->GetStringUTFChars(env, jtitle, NULL);
  const char *m = (*env)->GetStringUTFChars(env, jmessage, NULL);
  NSString *title = [NSString stringWithUTF8String:t], *message = [NSString stringWithUTF8String:m];
  (*env)->ReleaseStringUTFChars(env, jtitle, t);
  (*env)->ReleaseStringUTFChars(env, jmessage, m);
  NSMutableArray *buttons = [NSMutableArray array];
  for (jsize i = 0; i < (*env)->GetArrayLength(env, jbuttons); i++) {
    jstring b = (*env)->GetObjectArrayElement(env, jbuttons, i);
    const char *bc = (*env)->GetStringUTFChars(env, b, NULL);
    [buttons addObject:[NSString stringWithUTF8String:bc]];
    (*env)->ReleaseStringUTFChars(env, b, bc);
  }
  askAnswer = -1;
  onMain(^{
    NSAlert *a = [NSAlert new];
    a.messageText = title;
    a.informativeText = message;
    for (NSString *b in buttons) [a addButtonWithTitle:b];
    askAlert = a;
    if (launchMode != WIN_CANVAS && !simWindow.visible) [NSApp requestUserAttention:NSInformationalRequest];
    queuedAsk = ^{
      [a beginSheetModalForWindow:simWindow completionHandler:^(NSModalResponse r) {
        if (askAlert != a) return;
        askAnswer = (int)(r - NSAlertFirstButtonReturn);
        askAlert = nil;
        if (launchMode == WIN_CANVAS) canvasAttention(pickPanel != nil);
      }];
    };
    presentCanvasSheets();
  });
}

JNIEXPORT jint JNICALL Java_dev_apksim_SimWindow_nativeAskAnswer(JNIEnv *env, jclass c) { return askAnswer; }

// Answered elsewhere (the control channel): take the sheet down without an answer.
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeDismissAsk(JNIEnv *env, jclass c) {
  onMain(^{
    if (queuedAsk) {
      queuedAsk = nil;
      askAlert = nil;
      canvasAttention(pickPanel != nil);
    } else if (askAlert) [simWindow endSheet:askAlert.window returnCode:NSModalResponseAbort];
  });
}

// ---------------------------------------------------------------- file panel (document and photo pickers)

// A sheet, like the questions: the Java side polls. The result is the chosen paths, newline-separated, or "" when
// cancelled; nil while the panel is open.
static NSString *pickResult;

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativePickFiles(JNIEnv *env, jclass c, jstring jtypes, jboolean multiple) {
  const char *t = (*env)->GetStringUTFChars(env, jtypes, NULL);
  NSArray<NSString *> *mimes = [[NSString stringWithUTF8String:t] componentsSeparatedByString:@","];
  (*env)->ReleaseStringUTFChars(env, jtypes, t);
  @synchronized([MenuTarget class]) { pickResult = nil; }
  onMain(^{
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowsMultipleSelection = multiple;
    panel.canChooseDirectories = NO;
    panel.message = @"Choose a file for the app (the sandbox lets it read Downloads, not Documents or Desktop)";
    panel.directoryURL = [NSURL fileURLWithPath:[NSHomeDirectory() stringByAppendingPathComponent:@"Downloads"]];
    NSMutableArray<UTType *> *types = [NSMutableArray array];
    for (NSString *m in mimes) {
      if ([m isEqualToString:@"*/*"] || m.length == 0) { [types removeAllObjects]; break; }
      UTType *u = [m hasPrefix:@"image/"] && [m hasSuffix:@"*"] ? UTTypeImage
                : [m hasPrefix:@"video/"] && [m hasSuffix:@"*"] ? UTTypeMovie
                : [m hasPrefix:@"audio/"] && [m hasSuffix:@"*"] ? UTTypeAudio
                : [m hasPrefix:@"text/"] && [m hasSuffix:@"*"] ? UTTypeText
                : [UTType typeWithMIMEType:m];
      if (u) [types addObject:u];
    }
    if (types.count) panel.allowedContentTypes = types;
    pickPanel = panel;
    queuedPick = ^{
      [panel beginSheetModalForWindow:simWindow completionHandler:^(NSModalResponse r) {
        if (pickPanel != panel) return;
        NSMutableArray *paths = [NSMutableArray array];
        if (r == NSModalResponseOK) for (NSURL *u in panel.URLs) [paths addObject:u.path];
        @synchronized([MenuTarget class]) { pickResult = [paths componentsJoinedByString:@"\n"]; }
        pickPanel = nil;
        if (launchMode == WIN_CANVAS) canvasAttention(askAlert != nil);
      }];
    };
    presentCanvasSheets();
  });
}

JNIEXPORT jstring JNICALL Java_dev_apksim_SimWindow_nativePickResult(JNIEnv *env, jclass c) {
  NSString *r;
  @synchronized([MenuTarget class]) { r = pickResult; }
  return r ? (*env)->NewStringUTF(env, r.UTF8String) : NULL;
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeDismissPick(JNIEnv *env, jclass c) {
  onMain(^{
    if (queuedPick) {
      queuedPick = nil;
      pickPanel = nil;
      @synchronized([MenuTarget class]) { pickResult = @""; }
      canvasAttention(askAlert != nil);
    } else if (pickPanel) [simWindow endSheet:pickPanel returnCode:NSModalResponseCancel];
  });
}

// ---------------------------------------------------------------- share sheet

// Text the app shares (ACTION_SEND) goes to the Mac's share menu: Mail, Messages, Notes, AirDrop and the rest.
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeShare(JNIEnv *env, jclass c, jstring jtext, jstring jpath) {
  NSMutableArray *items = [NSMutableArray array];
  if (jtext) {
    const char *t = (*env)->GetStringUTFChars(env, jtext, NULL);
    [items addObject:[NSString stringWithUTF8String:t]];
    (*env)->ReleaseStringUTFChars(env, jtext, t);
  }
  if (jpath) {
    const char *p = (*env)->GetStringUTFChars(env, jpath, NULL);
    [items addObject:[NSURL fileURLWithPath:[NSString stringWithUTF8String:p]]];
    (*env)->ReleaseStringUTFChars(env, jpath, p);
  }
  onMain(^{
    NSView *view = simWindow.contentView;
    NSSharingServicePicker *picker = [[NSSharingServicePicker alloc] initWithItems:items];
    NSRect at = NSMakeRect(NSMidX(view.bounds) - 1, NSMidY(view.bounds) - 1, 2, 2);
    [picker showRelativeToRect:at ofView:view preferredEdge:NSRectEdgeMinY];
  });
}

// ---------------------------------------------------------------- browser sign-in

// A sign-in page the app opened in a browser (a Custom Tab, AppAuth, Auth0) runs in ASWebAuthenticationSession: the system
// browser, which Google and Apple accept, and which hands back the URL the provider redirects to (issue 336). The result
// is polled from Java: NULL while nothing is finished, "" once cancelled or failed, else the callback URL.
@interface WebAuthAnchor : NSObject <ASWebAuthenticationPresentationContextProviding>
@end
@implementation WebAuthAnchor
- (ASPresentationAnchor)presentationAnchorForWebAuthenticationSession:(ASWebAuthenticationSession *)session {
  return NSApp.keyWindow ?: NSApp.windows.firstObject;
}
@end

static ASWebAuthenticationSession *webAuthSession;
static WebAuthAnchor *webAuthAnchor;
static NSString *webAuthResult;
static long webAuthGen;

// Starts a session for url that ends at a redirect to `scheme://...` (host NULL), or to https://host/path (which fails without an Associated Domains entitlement for host, so Java never asks: issue 436).
// Returns false when this macOS cannot wait for that kind of redirect.
JNIEXPORT jboolean JNICALL Java_dev_apksim_SimWindow_nativeWebAuth(JNIEnv *env, jclass c, jstring jurl, jstring jscheme,
                                                                    jstring jhost, jstring jpath) {
  const char *u = (*env)->GetStringUTFChars(env, jurl, NULL);
  NSURL *url = [NSURL URLWithString:[NSString stringWithUTF8String:u]];
  (*env)->ReleaseStringUTFChars(env, jurl, u);
  NSString *scheme = nil, *host = nil, *path = nil;
  if (jscheme) {
    const char *t = (*env)->GetStringUTFChars(env, jscheme, NULL);
    scheme = [NSString stringWithUTF8String:t];
    (*env)->ReleaseStringUTFChars(env, jscheme, t);
  }
  if (jhost) {
    const char *t = (*env)->GetStringUTFChars(env, jhost, NULL);
    host = [NSString stringWithUTF8String:t];
    (*env)->ReleaseStringUTFChars(env, jhost, t);
  }
  if (jpath) {
    const char *t = (*env)->GetStringUTFChars(env, jpath, NULL);
    path = [NSString stringWithUTF8String:t];
    (*env)->ReleaseStringUTFChars(env, jpath, t);
  }
  if (!url) return JNI_FALSE;
  if (host && !(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion > 14 ||
                (NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 14 &&
                 NSProcessInfo.processInfo.operatingSystemVersion.minorVersion >= 4))) {
    return JNI_FALSE;
  }
  onMain(^{
    // One sign-in at a time: a newer one replaces this one, whose completion (its cancel, or a late end) then counts
    // for nothing. Sessions are told apart by a number, not by the object: the handler must not keep its session alive.
    ASWebAuthenticationSession *old;
    long gen;
    @synchronized([WebAuthAnchor class]) {
      gen = ++webAuthGen;
      old = webAuthSession;
      webAuthSession = nil;
      webAuthResult = nil;
    }
    [old cancel];
    void (^done)(NSURL *, NSError *) = ^(NSURL *callback, NSError *error) {
      if (error && !callback) NSLog(@"[apksim] sign-in session ended: %@ code=%ld: %@", error.domain, (long)error.code, error.localizedDescription);
      @synchronized([WebAuthAnchor class]) {
        if (gen != webAuthGen) return;
        webAuthResult = callback ? callback.absoluteString : @"";
        webAuthSession = nil;
      }
    };
    ASWebAuthenticationSession *session;
    if (host) {
      if (@available(macOS 14.4, *)) {
        session = [[ASWebAuthenticationSession alloc] initWithURL:url
                                                         callback:[ASWebAuthenticationSessionCallback callbackWithHTTPSHost:host path:(path.length ? path : @"/")]
                                                completionHandler:done];
      }
    } else {
      session = [[ASWebAuthenticationSession alloc] initWithURL:url callbackURLScheme:scheme completionHandler:done];
    }
    if (!session) {
      done(nil, nil);
      return;
    }
    if (!webAuthAnchor) webAuthAnchor = [WebAuthAnchor new];
    session.presentationContextProvider = webAuthAnchor;
    @synchronized([WebAuthAnchor class]) {
      webAuthSession = session;
    }
    if (![session start]) {
      NSLog(@"[apksim] the sign-in session did not start");
      done(nil, nil);
    }
  });
  return JNI_TRUE;
}

JNIEXPORT jstring JNICALL Java_dev_apksim_SimWindow_nativeWebAuthResult(JNIEnv *env, jclass c) {
  NSString *r;
  @synchronized([WebAuthAnchor class]) {
    r = webAuthResult;
    webAuthResult = nil;
  }
  return r ? (*env)->NewStringUTF(env, r.UTF8String) : NULL;
}

// ---------------------------------------------------------------- menu and clipboard plumbing

JNIEXPORT jstring JNICALL Java_dev_apksim_SimWindow_nativeTakeText(JNIEnv *env, jclass c) {
  NSString *t;
  @synchronized([MenuTarget class]) {
    t = pendingText;
    pendingText = nil;
  }
  return t ? (*env)->NewStringUTF(env, t.UTF8String) : NULL;
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeSetMenuState(JNIEnv *env, jclass c, jint tag, jboolean on) {
  onMain(^{
    menuItems[@(tag)].state = on ? NSControlStateValueOn : NSControlStateValueOff;
  });
}

JNIEXPORT jlong JNICALL Java_dev_apksim_SimWindow_nativeClipboardChangeCount(JNIEnv *env, jclass c) {
  return (jlong)[NSPasteboard generalPasteboard].changeCount;
}

// Puts the app's copied text on the Mac clipboard; returns the new change count, so the copy is not read back.
JNIEXPORT jlong JNICALL Java_dev_apksim_SimWindow_nativeSetClipboardText(JNIEnv *env, jclass c, jstring jtext) {
  const jchar *chars = (*env)->GetStringChars(env, jtext, NULL);
  NSString *text = [NSString stringWithCharacters:chars length:(NSUInteger)(*env)->GetStringLength(env, jtext)];
  (*env)->ReleaseStringChars(env, jtext, chars);
  __block long count = 0;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    NSPasteboard *pb = [NSPasteboard generalPasteboard];
    [pb clearContents];
    [pb setString:text forType:NSPasteboardTypeString];
    count = pb.changeCount;
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  return (jlong)count;
}

// Fills out[] with {type, x, y, v} and returns 1, or returns 0 if the queue is empty.
JNIEXPORT jint JNICALL Java_dev_apksim_SimWindow_nativePoll(JNIEnv *env, jclass c, jfloatArray out) {
  Event e;
  pthread_mutex_lock(&qLock);
  if (qHead == qTail) {
    pthread_mutex_unlock(&qLock);
    return 0;
  }
  e = queue[qHead];
  qHead = (qHead + 1) % QUEUE_SIZE;
  pthread_mutex_unlock(&qLock);
  // How long it waited, in ms: the Java side stamps a touch with the time it came, not the time it goes out.
  float waited = (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - e.nanos) / 1e6f;
  jfloat vals[5] = {(float)e.type, e.x, e.y, e.v, waited};
  (*env)->SetFloatArrayRegion(env, out, 0, 5, vals);
  return 1;
}

// Debug aid: captures this process's own window and writes it as a binary PPM, so the pixels the user
// actually sees can be checked without screen-recording permission (own windows are always allowed).
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeWindowSnapshot(JNIEnv *env, jclass c, jstring jpath) {
  const char *p = (*env)->GetStringUTFChars(env, jpath, NULL);
  NSString *path = [NSString stringWithUTF8String:p];
  (*env)->ReleaseStringUTFChars(env, jpath, p);
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    typedef CGImageRef (*CaptureFn)(CGRect, uint32_t, uint32_t, uint32_t);
    CaptureFn capture = (CaptureFn)dlsym(RTLD_DEFAULT, "CGWindowListCreateImage");
    NSWindow *win = simWindow;
    CGImageRef img = capture ? capture(CGRectNull, 1 << 3 /* IncludingWindow */, (uint32_t)win.windowNumber, 1 << 0 /* IgnoreFraming */) : NULL;
    // WindowServer has no image for a canvas window that has never been ordered in. Capture the
    // content (including bars and any skin) from its layers without showing it, even for one frame.
    if (!img && launchMode == WIN_CANVAS && !win.visible) {
      CALayer *layer = win.contentView.layer;
      CGFloat scale = win.backingScaleFactor;
      size_t width = lround(layer.bounds.size.width * scale), height = lround(layer.bounds.size.height * scale);
      CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
      CGContextRef ctx = CGBitmapContextCreate(NULL, width, height, 8, 0, cs, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
      if (ctx) {
        CGContextTranslateCTM(ctx, 0, height);
        CGContextScaleCTM(ctx, scale, -scale);
        [layer renderInContext:ctx];
        img = CGBitmapContextCreateImage(ctx);
        CGContextRelease(ctx);
      }
      CGColorSpaceRelease(cs);
    }
    if (!img) {
      NSLog(@"capture failed: fn=%p window=%ld", capture, (long)win.windowNumber);
    } else {
      size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
      NSMutableData *px = [NSMutableData dataWithLength:w * h * 4];
      CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
      CGContextRef ctx = CGBitmapContextCreate(px.mutableBytes, w, h, 8, w * 4, cs, kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
      CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
      FILE *f = fopen(path.UTF8String, "wb");
      if (f) {
        fprintf(f, "P6\n%zu %zu\n255\n", w, h);
        const uint8_t *b = px.bytes;
        for (size_t i = 0; i < w * h; i++) fwrite(b + i * 4, 1, 3, f);
        fclose(f);
      }
      CGContextRelease(ctx);
      CGColorSpaceRelease(cs);
      CGImageRelease(img);
    }
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
}

// The display as a device's screencap shows it: the app's frame with the system UI drawn over it (status and
// navigation bars, the software keyboard, a heads-up notification), without the window's chrome or the touch dots.
// Fills buffer (devW x devH, BGRA, premultiplied: Skia's order here) and returns 1, or 0 when the window is not that size.
JNIEXPORT jint JNICALL Java_dev_apksim_SimWindow_nativeDisplayImage(JNIEnv *env, jclass c, jobject buffer, jint w, jint h) {
  uint8_t *dst = (*env)->GetDirectBufferAddress(env, buffer);
  if (!dst || !frameLayer || w != devW || h != devH) return 0;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  __block int rendered = 0;  // 0 when no context could be made: the caller keeps its own image
  onMain(^{
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(dst, w, h, 8, (size_t)w * 4, cs,
                                             kCGImageAlphaPremultipliedFirst | kCGBitmapByteOrder32Little);
    if (ctx) {
      rendered = 1;
      BOOL fingerHidden[2];  // a finger dot still down (or hidden after its gesture) keeps its own visibility
      for (int i = 0; i < 2; i++) {
        fingerHidden[i] = fingerLayers[i].hidden;
        fingerLayers[i].hidden = YES;
      }
      // A bitmap context's origin is bottom-left, while the window's layers are laid out top-down: flip it, or the shot
      // comes out upside down (adb screencap, issue 237).
      CGContextTranslateCTM(ctx, 0, h);
      CGContextScaleCTM(ctx, 1, -1);
      CGContextScaleCTM(ctx, deviceScale, deviceScale);
      [frameLayer renderInContext:ctx];
      for (int i = 0; i < 2; i++) fingerLayers[i].hidden = fingerHidden[i];
      CGContextRelease(ctx);
    }
    CGColorSpaceRelease(cs);
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  return rendered;
}

// What the screen can do, and how many frames reached Core Animation, on the thread that shows them.
JNIEXPORT jstring JNICALL Java_dev_apksim_SimWindow_nativeDisplayInfo(JNIEnv *env, jclass c) {
  __block long maxFps = 0;
  __block long committed = 0;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    maxFps = simWindow.screen.maximumFramesPerSecond;
    committed = commits;
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  char out[128];
  snprintf(out, sizeof out, "screen maximumFramesPerSecond=%ld, frames committed to Core Animation=%ld", maxFps, committed);
  return (*env)->NewStringUTF(env, out);
}

// Nanoseconds until the display's next vsync, or -1 when the display link is not running (window hidden, minimised
// or fully covered: macOS then stops it), so the caller falls back to its own clock.
JNIEXPORT jlong JNICALL Java_dev_apksim_SimWindow_nativeUntilVsync(JNIEnv *env, jclass c) {
  double target, period, seen, now = CACurrentMediaTime();
  @synchronized([SimView class]) {
    target = vsyncTarget;
    period = vsyncPeriod;
    seen = vsyncSeen;
  }
  if (period <= 0 || now - seen > 4 * period + 0.004) return -1;
  while (target < now) target += period;
  return (jlong)((target - now) * 1e9);
}

// The display's refresh period in nanoseconds while its vsyncs arrive (as nativeUntilVsync), else -1.
JNIEXPORT jlong JNICALL Java_dev_apksim_SimWindow_nativeVsyncPeriod(JNIEnv *env, jclass c) {
  double period, seen, now = CACurrentMediaTime();
  @synchronized([SimView class]) {
    period = vsyncPeriod;
    seen = vsyncSeen;
  }
  if (period <= 0 || now - seen > 4 * period + 0.004) return -1;
  return (jlong)(period * 1e9);
}

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeSetCloseHides(JNIEnv *env, jclass c, jboolean on) { closeHides = on; }

// `window close`: what the window's close button does (performClose: asks windowShouldClose, as a click would).
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeClose(JNIEnv *env, jclass c) {
  dispatch_async(dispatch_get_main_queue(), ^{
    if (simWindow) [simWindow performClose:nil];
  });
}

// What reached the screen since the last call, counted per display vsync.
JNIEXPORT jstring JNICALL Java_dev_apksim_SimWindow_nativeVsyncStats(JNIEnv *env, jclass c) {
  char out[200];
  @synchronized([SimView class]) {
    long all = vsShown + vsRepeated;
    snprintf(out, sizeof out, "screen %.0f Hz: new frame on %ld%% of vsyncs while animating (shown=%ld repeated=%ld), replaced before shown=%ld",
        vsyncPeriod > 0 ? 1 / vsyncPeriod : 0, all ? vsShown * 100 / all : 0, vsShown, vsRepeated, vsReplaced);
    vsShown = vsRepeated = vsReplaced = 0;
  }
  return (*env)->NewStringUTF(env, out);
}

// For the control channel's `paste`: same path as Cmd+V. Returns how many characters were queued.
JNIEXPORT jstring JNICALL Java_dev_apksim_SimWindow_nativeClipboardText(JNIEnv *env, jclass c) {
  // On the main thread, like Cmd+V: read from another thread, NSPasteboard can hand back what it held before.
  __block NSString *text = nil;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    text = [[[NSPasteboard generalPasteboard] stringForType:NSPasteboardTypeString] copy];
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  if (!text) return NULL;
  NSUInteger n = text.length;
  unichar *buf = malloc(n * sizeof(unichar) + 1);
  [text getCharacters:buf range:NSMakeRange(0, n)];
  jstring r = (*env)->NewString(env, buf, (jsize)n);
  free(buf);
  return r;
}

JNIEXPORT jint JNICALL Java_dev_apksim_SimWindow_nativePaste(JNIEnv *env, jclass c) {
  __block int n = 0;
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    n = pasteClipboard();
    dispatch_semaphore_signal(done);
  });
  dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
  return n;
}

// ---------------------------------------------------------------- window mode (`window show|hide|...`)

JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeWindowMode(JNIEnv *env, jclass c, jint mode) {
  onMain(^{ applyWindowMode(mode); });
}

// `window float on|off|toggle`: 1, 0, or -1 to toggle.
JNIEXPORT void JNICALL Java_dev_apksim_SimWindow_nativeSetFloat(JNIEnv *env, jclass c, jint on) {
  onMain(^{
    floatOnTop = on < 0 ? !floatOnTop : on != 0;
    applyFloat();
  });
}

// What the window is doing: visible/minimized/hidden, and whether apksim is the active app.
JNIEXPORT jstring JNICALL Java_dev_apksim_SimWindow_nativeWindowState(JNIEnv *env, jclass c) {
  __block NSString *state = @"no window";
  dispatch_semaphore_t done = dispatch_semaphore_create(0);
  onMain(^{
    NSWindow *w = simWindow;
    if (w) {
      NSString *shown = NSApp.hidden ? @"hidden (app)" : w.miniaturized ? @"minimized" : w.visible ? @"visible" : @"hidden";
      // The content's size in points and the device pixels per point (the zoom), for `window click`.
      NSSize content = w.contentView.bounds.size;
      state = [NSString stringWithFormat:@"%@, %@%@%@, content %.0fx%.0f pt, %.3f px/pt", shown, NSApp.active ? @"active" : @"not active",
                                         w.visible && w.isKeyWindow && NSApp.active ? @", key" : @"",
                                         w.level == NSFloatingWindowLevel ? @", floating" : @"", content.width, content.height,
                                         deviceScale];
      state = [state stringByAppendingString:canvasState()];
    }
    dispatch_semaphore_signal(done);
  });
  if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC))) return (*env)->NewStringUTF(env, "main thread busy");
  return (*env)->NewStringUTF(env, state.UTF8String);
}
