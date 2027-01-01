// A JVM agent for window-input-check.py: sends NSEvents to its own process's simulator window, at a mouse's rate and
// through the window's own handlers, so the Mac's pointer and focus stay as they are.
// Loaded with -agentpath:LIB=PORT. A connection sends one line, KIND X Y1 Y2 HZ MS HOLD_MS RELEASE_Y (window points
// from the top left), and reads "stop" once the last move is sent and "up" once the button is up:
//   drag   the button goes down at Y1, moves to Y2 in MS, is held for HOLD_MS and let go at RELEASE_Y
//   pinch  the same with Option held: two fingers around the screen's centre
//   pan    the same with Option and Shift held: two fingers side by side
//   wheel  MS of wheel events of (Y2 - Y1) in all, at X Y1
#import <Cocoa/Cocoa.h>
#include <arpa/inet.h>
#include <jni.h>
#include <pthread.h>
#include <sys/socket.h>

// Spun, not slept: a sleep in a background process is up to 100 ms late, and a flick's moves then come in bunches.
static void waitUntil(uint64_t nanos) {
  while (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < nanos) {
  }
}

static NSWindow *simulatorWindow(void) {
  NSWindow *found = nil;
  for (NSWindow *w in NSApp.windows) {
    if (w.isVisible && w.contentView.frame.size.height > MAX(400, found.contentView.frame.size.height)) found = w;
  }
  return found;
}

static void sendButton(NSEventType type, double x, double y, NSEventModifierFlags flags) {
  dispatch_async(dispatch_get_main_queue(), ^{
    NSWindow *w = simulatorWindow();
    [w sendEvent:[NSEvent mouseEventWithType:type
                                    location:NSMakePoint(x, w.contentView.frame.size.height - y)
                               modifierFlags:flags
                                   timestamp:NSProcessInfo.processInfo.systemUptime
                                windowNumber:w.windowNumber
                                     context:nil
                                 eventNumber:0
                                  clickCount:1
                                    pressure:1]];
  });
}

// A wheel event has no public constructor with a window: without one, its locationInWindow is its point on the screen.
static void sendWheel(double x, double y, int32_t pixels) {
  dispatch_async(dispatch_get_main_queue(), ^{
    NSView *content = simulatorWindow().contentView;
    NSPoint at = NSMakePoint(x, content.frame.size.height - y);
    CGEventRef e = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 1, pixels);
    CGEventSetLocation(e, CGPointMake(at.x, NSMaxY(NSScreen.screens[0].frame) - at.y));
    [[content hitTest:[content.superview convertPoint:at fromView:nil]] scrollWheel:[NSEvent eventWithCGEvent:e]];
    CFRelease(e);
  });
}

static void gesture(int client, const char *line) {
  char kind[8];
  double x, y1, y2, hz, ms, hold, release;
  if (sscanf(line, "%7s %lf %lf %lf %lf %lf %lf %lf", kind, &x, &y1, &y2, &hz, &ms, &hold, &release) != 8) return;
  BOOL wheel = strcmp(kind, "wheel") == 0;
  NSEventModifierFlags flags = strcmp(kind, "pinch") == 0 ? NSEventModifierFlagOption
      : strcmp(kind, "pan") == 0 ? NSEventModifierFlagOption | NSEventModifierFlagShift : 0;
  int count = (int)(ms * hz / 1000);
  uint64_t start = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
  if (!wheel) sendButton(NSEventTypeLeftMouseDown, x, y1, flags);
  for (int i = 1; i <= count; i++) {
    waitUntil(start + (uint64_t)(i * 1e9 / hz));
    if (wheel) sendWheel(x, y1, (int32_t)((y2 - y1) / count));
    else sendButton(NSEventTypeLeftMouseDragged, x, y1 + (y2 - y1) * i / count, flags);
  }
  dprintf(client, "stop\n");
  waitUntil(start + (uint64_t)((ms + hold) * 1e6));
  if (!wheel) sendButton(NSEventTypeLeftMouseUp, x, release, flags);
  dprintf(client, "up\n");
}

static void *serve(void *port) {
  int server = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in at = {.sin_family = AF_INET, .sin_port = htons((uint16_t)(intptr_t)port),
                           .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
  if (bind(server, (struct sockaddr *)&at, sizeof at) != 0 || listen(server, 1) != 0) {
    perror("window-input-check agent");
    return NULL;
  }
  for (int client; (client = accept(server, NULL, NULL)) >= 0; close(client)) {
    char line[200];
    ssize_t n = read(client, line, sizeof line - 1);
    if (n <= 0) continue;
    line[n] = 0;
    gesture(client, line);
  }
  return NULL;
}

JNIEXPORT jint JNICALL Agent_OnLoad(JavaVM *vm, char *options, void *reserved) {
  pthread_t thread;
  return pthread_create(&thread, NULL, serve, (void *)(intptr_t)atoi(options ? options : "0"));
}
