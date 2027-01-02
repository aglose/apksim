// Headless CoreSimulator HID input injection via dynamically-loaded
// SimulatorKit (`SimDeviceLegacyHIDClient` + IndigoHID message structs).
// Compiles cleanly against standard macOS SDKs with zero private headers.
#import "sim_input.h"
#import "ios_archive.h"
#include "sim_limits.h"

#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>

#include <crt_externs.h>
#include <ctype.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <math.h>
#include <signal.h>
#include <spawn.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

// ---- Standard IndigoHID Wire Structures (CoreSimulator / SimulatorKit ABI) ----

#pragma pack(push, 4)
typedef struct {
  uint32_t field1;
  uint32_t field2;
  uint32_t field3;
  double xRatio;
  double yRatio;
  double field6;
  double field7;
  double field8;
  uint32_t field9;
  uint32_t field10;
  uint32_t field11;
  uint32_t field12;
  uint32_t field13;
  double field14;
  double field15;
  double field16;
  double field17;
  double field18;
} ApksimIndigoTouch;

typedef struct {
  uint32_t eventSource;  // 0=keyboard, 1=home, 2=lock/power, ...
  uint32_t eventType;    // 0=down, 1=up
  uint32_t eventTarget;  // 0x32=phone/pad
  uint32_t keyCode;      // USB HID usage code
  uint32_t field5;
} ApksimIndigoButton;

typedef union {
  ApksimIndigoTouch touch;
  ApksimIndigoButton button;
  uint8_t raw[144];
} ApksimIndigoEvent;

typedef struct {
  uint32_t field1;
  uint64_t timestamp;
  uint32_t field3;
  ApksimIndigoEvent event;
} ApksimIndigoPayload;

typedef struct {
  uint32_t mach_header[6];   // 24-byte mach_msg_header_t (filled by SimDeviceLegacyHIDClient)
  uint32_t innerSize;        // sizeof(ApksimIndigoPayload) == 0xa0 (160)
  uint8_t eventType;         // payload count: 1=button/keyboard, 2=single-finger touch (parent+child)
  uint8_t reserved[3];
  ApksimIndigoPayload payload;
} ApksimIndigoMessage;

typedef struct {
  uint32_t mach_header[6];
  uint32_t innerSize;
  uint8_t eventType;
  uint8_t reserved[3];
  ApksimIndigoPayload payloads[2];
} ApksimIndigoTouchMessage;
#pragma pack(pop)

_Static_assert(sizeof(ApksimIndigoPayload) == 0xa0, "IndigoPayload ABI size must be 0xa0");
_Static_assert(sizeof(ApksimIndigoMessage) == 0xc0, "IndigoMessage ABI size must be 0xc0");
_Static_assert(sizeof(ApksimIndigoTouchMessage) == 0x160, "IndigoTouchMessage ABI size must be 0x160");

// Optional SimulatorKit helper C entrypoints resolved via dlsym.
typedef struct { double x; double y; } ApksimIndigoPoint;
typedef void *(*IndigoButtonFn)(int source, int op, int target);
typedef void *(*IndigoKeyboardFn)(uint32_t keyCode, int op);
typedef uint32_t (*IndigoTargetForScreenFn)(uint32_t screen);
typedef void *(*IndigoMouseFn)(const ApksimIndigoPoint *p0,
                               const ApksimIndigoPoint *p1,
                               uint32_t target,
                               uint32_t nsEventType,
                               uint32_t edge,
                               double width,
                               double height);

// Minimal @protocol mirror for SimulatorKit's SimDeviceLegacyHIDClient.
@protocol ApksimSimLegacyHIDClientProto <NSObject>
@optional
- (instancetype)initWithDevice:(id)device error:(NSError **)error;
- (void)sendWithMessage:(void *)message
           freeWhenDone:(BOOL)freeWhenDone
        completionQueue:(dispatch_queue_t)queue
             completion:(void (^)(NSError *error))completion;
@end

struct ApksimSimInput {
  ApksimSimPool *pool;
  ApksimSimCapture *capture;
  void *simkit_dl;
  CFTypeRef hid_client_cf;  // Retained SimDeviceLegacyHIDClient
  IndigoButtonFn fn_button;
  IndigoKeyboardFn fn_keyboard;
  IndigoMouseFn fn_mouse;
  IndigoTargetForScreenFn fn_target_screen;
  CFTypeRef send_queue_cf;  // Retained dispatch_queue_t (CFTypeRef for ARC struct safety)
  uint32_t seq;
};

static void inp_err(char *buf, size_t cap, const char *fmt, ...) __attribute__((format(printf, 3, 4)));
static void inp_err(char *buf, size_t cap, const char *fmt, ...) {
  if (!buf || cap == 0) return;
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, cap, fmt, ap);
  va_end(ap);
}

ApksimSimInput *sim_input_create(ApksimSimPool *pool, ApksimSimCapture *capture) {
  if (!pool) return NULL;
  ApksimSimInput *in = (ApksimSimInput *)calloc(1, sizeof(ApksimSimInput));
  if (!in) return NULL;
  in->pool = pool;
  in->capture = capture;
  dispatch_queue_t q = dispatch_queue_create("dev.apksim.coresim.hid", DISPATCH_QUEUE_SERIAL);
  in->send_queue_cf = CFBridgingRetain(q);

  @autoreleasepool {
    const char *simkit_paths[] = {
        "/Library/Developer/PrivateFrameworks/SimulatorKit.framework/SimulatorKit",
        "/Applications/Xcode.app/Contents/Developer/Library/PrivateFrameworks/SimulatorKit.framework/SimulatorKit",
        NULL};
    for (int i = 0; simkit_paths[i]; i++) {
      in->simkit_dl = dlopen(simkit_paths[i], RTLD_LAZY | RTLD_GLOBAL);
      if (in->simkit_dl) break;
    }

    if (in->simkit_dl) {
      in->fn_button = (IndigoButtonFn)dlsym(in->simkit_dl, "IndigoHIDMessageForButton");
      in->fn_keyboard = (IndigoKeyboardFn)dlsym(in->simkit_dl, "IndigoHIDMessageForKeyboardArbitrary");
      in->fn_mouse = (IndigoMouseFn)dlsym(in->simkit_dl, "IndigoHIDMessageForMouseNSEvent");
      in->fn_target_screen = (IndigoTargetForScreenFn)dlsym(in->simkit_dl, "IndigoHIDTargetForScreen");
    }

    void *dev_ptr = sim_pool_sim_device(pool);
    Class hid_cls = NSClassFromString(@"SimDeviceLegacyHIDClient");
    if (!hid_cls) hid_cls = NSClassFromString(@"SimulatorKit.SimDeviceLegacyHIDClient");
    if (dev_ptr && hid_cls && [hid_cls instancesRespondToSelector:@selector(initWithDevice:error:)]) {
      id dev = (__bridge id)dev_ptr;
      NSError *err = nil;
      id client = [(id<ApksimSimLegacyHIDClientProto>)[hid_cls alloc] initWithDevice:dev error:&err];
      if (client) {
        in->hid_client_cf = CFBridgingRetain(client);
      }
    }
  }
  return in;
}

bool sim_input_available(const ApksimSimInput *in) {
  return in && in->hid_client_cf != NULL;
}

static bool send_indigo_message(ApksimSimInput *in, void *msg, char *err_buf, size_t err_cap) {
  if (!in || !in->hid_client_cf) {
    free(msg);
    inp_err(err_buf, err_cap, "CoreSimulator HID client unavailable on this Xcode version");
    return false;
  }
  if (!msg) {
    inp_err(err_buf, err_cap, "failed constructing IndigoHID message");
    return false;
  }

  @autoreleasepool {
    id<ApksimSimLegacyHIDClientProto> client =
        (__bridge id<ApksimSimLegacyHIDClientProto>)in->hid_client_cf;
    if (![client respondsToSelector:@selector(sendWithMessage:freeWhenDone:completionQueue:completion:)]) {
      free(msg);
      inp_err(err_buf, err_cap, "SimDeviceLegacyHIDClient send selector unavailable");
      return false;
    }

    dispatch_queue_t q = (__bridge dispatch_queue_t)in->send_queue_cf;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSError *send_err = nil;
    [client sendWithMessage:msg
               freeWhenDone:YES
            completionQueue:q
                 completion:^(NSError *error) {
                   send_err = error;
                   dispatch_semaphore_signal(sem);
                 }];

    long wait_rc = dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 3LL * NSEC_PER_SEC));
    if (wait_rc != 0) {
      inp_err(err_buf, err_cap, "CoreSimulator HID send timed out");
      return false;
    }
    if (send_err) {
      inp_err(err_buf, err_cap, "CoreSimulator HID error: %s", [[send_err localizedDescription] UTF8String]);
      return false;
    }
    return true;
  }
}

static void normalize_coords(const ApksimSimInput *in, double x, double y, double *rx, double *ry) {
  int w = sim_capture_width(in->capture);
  int h = sim_capture_height(in->capture);
  if (w <= 0) w = 1179;
  if (h <= 0) h = 2556;
  double nx = x / (double)w;
  double ny = y / (double)h;
  if (!(nx >= 0.0)) nx = 0.0;  // also NaN
  if (nx > 1.0) nx = 1.0;
  if (!(ny >= 0.0)) ny = 0.0;
  if (ny > 1.0) ny = 1.0;
  *rx = nx;
  *ry = ny;
}

static void *build_touch_msg(ApksimSimInput *in,
                             double rx,
                             double ry,
                             uint32_t finger,
                             ApksimTouchPhase phase) {
  (void)in;
  ApksimIndigoTouchMessage *m = (ApksimIndigoTouchMessage *)calloc(1, sizeof(ApksimIndigoTouchMessage));
  if (!m) return NULL;
  uint64_t ts = mach_absolute_time();
  uint32_t touching = (phase == APKSIM_TOUCH_UP) ? 0u : 1u;
  uint32_t op = (phase == APKSIM_TOUCH_DOWN) ? 1u : ((phase == APKSIM_TOUCH_MOVE) ? 2u : 0u);

  m->innerSize = (uint32_t)sizeof(ApksimIndigoPayload);
  m->eventType = 2;  // parent digitizer payload + child finger payload

  // Parent digitizer payload
  m->payloads[0].field1 = 0x0000000b;
  m->payloads[0].timestamp = ts;
  m->payloads[0].field3 = 0;
  ApksimIndigoTouch *p = &m->payloads[0].event.touch;
  p->field1 = 0x00400002;
  p->field2 = 1;
  p->field3 = 2;
  p->xRatio = rx;
  p->yRatio = ry;
  p->field9 = op;
  p->field10 = touching;
  p->field11 = 0x32;  // IndigoTargetDigitizer
  p->field12 = 1;
  p->field13 = 2;

  // Child finger payload
  m->payloads[1].field1 = 0x0000000b;
  m->payloads[1].timestamp = ts;
  m->payloads[1].field3 = 0;
  ApksimIndigoTouch *c = &m->payloads[1].event.touch;
  c->field1 = 0x00400004;
  c->field2 = finger;
  c->field3 = 2;
  c->xRatio = rx;
  c->yRatio = ry;
  c->field9 = op;
  c->field10 = touching;
  c->field11 = 0x32;
  c->field12 = 1;
  c->field13 = 2;
  return m;
}

bool sim_input_touch(ApksimSimInput *in, ApksimTouchPhase phase, double x, double y,
                     char *err_buf, size_t err_cap) {
  if (!in) return false;
  if (in->fn_mouse) {
    int w = sim_capture_width(in->capture);
    int h = sim_capture_height(in->capture);
    if (w <= 0) w = 1179;
    if (h <= 0) h = 2556;
    if (!(x >= 0.0)) x = 0.0;  // also NaN
    if (x > (double)w) x = (double)w;
    if (!(y >= 0.0)) y = 0.0;
    if (y > (double)h) y = (double)h;
    // NSEventType: 1=LeftMouseDown, 6=LeftMouseDragged, 2=LeftMouseUp.
    // SimDeviceLegacyHIDClient expects IndigoTargetDigitizer (0x32) for main screen touch.
    uint32_t evType = (phase == APKSIM_TOUCH_DOWN) ? 1u : ((phase == APKSIM_TOUCH_MOVE) ? 6u : 2u);
    uint32_t target = 0x32u;
    ApksimIndigoPoint pt = {x, y};
    void *m = in->fn_mouse(&pt, NULL, target, evType, 0u, (double)w, (double)h);
    if (!m) {
      // SimulatorKit throttles move events faster than ~16ms by returning NULL.
      if (phase == APKSIM_TOUCH_MOVE) return true;
      inp_err(err_buf, err_cap, "SimulatorKit made no touch message");
      return false;
    }
    return send_indigo_message(in, m, err_buf, err_cap);
  }
  double rx = 0.0, ry = 0.0;
  normalize_coords(in, x, y, &rx, &ry);
  void *m = build_touch_msg(in, rx, ry, 1, phase);
  return send_indigo_message(in, m, err_buf, err_cap);
}

bool sim_input_tap(ApksimSimInput *in, double x, double y, char *err_buf, size_t err_cap) {
  if (!sim_input_touch(in, APKSIM_TOUCH_DOWN, x, y, err_buf, err_cap)) return false;
  usleep(25000);
  return sim_input_touch(in, APKSIM_TOUCH_UP, x, y, err_buf, err_cap);
}

bool sim_input_swipe(ApksimSimInput *in, double x1, double y1, double x2, double y2,
                     int duration_ms, bool hold_before_lift, char *err_buf, size_t err_cap) {
  if (!in) return false;
  if (duration_ms <= 0) duration_ms = 300;
  if (duration_ms > 10000) duration_ms = 10000;

  if (!sim_input_touch(in, APKSIM_TOUCH_DOWN, x1, y1, err_buf, err_cap)) return false;

  int steps = duration_ms / 16;
  if (steps < 2) steps = 2;
  if (steps > 300) steps = 300;
  useconds_t step_us = (useconds_t)((duration_ms * 1000) / steps);

  for (int i = 1; i <= steps; i++) {
    usleep(step_us);
    double t = (double)i / (double)steps;
    double cx = x1 + (x2 - x1) * t;
    double cy = y1 + (y2 - y1) * t;
    if (!sim_input_touch(in, APKSIM_TOUCH_MOVE, cx, cy, err_buf, err_cap)) return false;
  }

  if (hold_before_lift) {
    // Hold stationary briefly so iOS VelocityTracker reports zero fling velocity.
    usleep(120000);
    (void)sim_input_touch(in, APKSIM_TOUCH_MOVE, x2, y2, err_buf, err_cap);
  }
  return sim_input_touch(in, APKSIM_TOUCH_UP, x2, y2, err_buf, err_cap);
}

bool sim_input_pinch(ApksimSimInput *in, double cx, double cy, double from_dist, double to_dist,
                     int duration_ms, char *err_buf, size_t err_cap) {
  if (!in) return false;
  if (duration_ms <= 0) duration_ms = 300;
  if (duration_ms > 10000) duration_ms = 10000;
  int steps = duration_ms / 16;
  if (steps < 4) steps = 4;
  if (steps > 200) steps = 200;
  useconds_t step_us = (useconds_t)((duration_ms * 1000) / steps);

  double r0 = from_dist * 0.5;
  double rx1 = 0, ry1 = 0, rx2 = 0, ry2 = 0;
  normalize_coords(in, cx - r0, cy, &rx1, &ry1);
  normalize_coords(in, cx + r0, cy, &rx2, &ry2);
  if (!send_indigo_message(in, build_touch_msg(in, rx1, ry1, 1, APKSIM_TOUCH_DOWN), err_buf, err_cap)) return false;
  if (!send_indigo_message(in, build_touch_msg(in, rx2, ry2, 2, APKSIM_TOUCH_DOWN), err_buf, err_cap)) return false;

  for (int i = 1; i <= steps; i++) {
    usleep(step_us);
    double t = (double)i / (double)steps;
    double r = (from_dist + (to_dist - from_dist) * t) * 0.5;
    normalize_coords(in, cx - r, cy, &rx1, &ry1);
    normalize_coords(in, cx + r, cy, &rx2, &ry2);
    if (!send_indigo_message(in, build_touch_msg(in, rx1, ry1, 1, APKSIM_TOUCH_MOVE), err_buf, err_cap)) return false;
    if (!send_indigo_message(in, build_touch_msg(in, rx2, ry2, 2, APKSIM_TOUCH_MOVE), err_buf, err_cap)) return false;
  }

  double r1 = to_dist * 0.5;
  normalize_coords(in, cx - r1, cy, &rx1, &ry1);
  normalize_coords(in, cx + r1, cy, &rx2, &ry2);
  (void)send_indigo_message(in, build_touch_msg(in, rx1, ry1, 1, APKSIM_TOUCH_UP), err_buf, err_cap);
  return send_indigo_message(in, build_touch_msg(in, rx2, ry2, 2, APKSIM_TOUCH_UP), err_buf, err_cap);
}

bool sim_input_wheel(ApksimSimInput *in, double x, double y, double amount,
                     char *err_buf, size_t err_cap) {
  // Translate wheel delta into a smooth non-fling vertical drag at (x, y).
  double dy = amount * 60.0;
  if (dy > 600.0) dy = 600.0;
  if (dy < -600.0) dy = -600.0;
  return sim_input_swipe(in, x, y, x, y + dy, 120, true, err_buf, err_cap);
}

static bool send_hw_button(ApksimSimInput *in, int source, char *err_buf, size_t err_cap) {
  for (int op = 0; op <= 1; op++) {
    void *msg = NULL;
    if (in->fn_button) {
      msg = in->fn_button(source, op, 0x32);
    } else {
      ApksimIndigoMessage *m = (ApksimIndigoMessage *)calloc(1, sizeof(ApksimIndigoMessage));
      if (m) {
        m->innerSize = (uint32_t)sizeof(ApksimIndigoPayload);
        m->eventType = 1;  // IndigoEventTypeButton
        m->payload.field1 = 2;
        m->payload.timestamp = mach_absolute_time();
        m->payload.event.button.eventSource = (uint32_t)source;
        m->payload.event.button.eventType = (uint32_t)op;
        m->payload.event.button.eventTarget = 0x32;
        msg = m;
      }
    }
    if (!send_indigo_message(in, msg, err_buf, err_cap)) return false;
    if (op == 0) usleep(40000);
  }
  return true;
}

bool sim_input_home(ApksimSimInput *in, char *err_buf, size_t err_cap) {
  if (!in) return false;
  return send_hw_button(in, 1 /* IndigoButtonEventSourceHomeButton */, err_buf, err_cap);
}

bool sim_input_lock(ApksimSimInput *in, char *err_buf, size_t err_cap) {
  if (!in) return false;
  return send_hw_button(in, 2 /* IndigoButtonEventSourceLock */, err_buf, err_cap);
}

bool sim_input_back_swipe(ApksimSimInput *in, char *err_buf, size_t err_cap) {
  if (!in) return false;
  int w = sim_capture_width(in->capture);
  int h = sim_capture_height(in->capture);
  if (w <= 0) w = 1179;
  if (h <= 0) h = 2556;
  return sim_input_swipe(in, 8.0, (double)h * 0.5, (double)w * 0.65, (double)h * 0.5,
                         220, false, err_buf, err_cap);
}

static bool send_hid_key_event(ApksimSimInput *in, uint32_t hid_code, bool down,
                               char *err_buf, size_t err_cap) {
  int op = down ? 0 : 1;
  void *msg = NULL;
  if (in->fn_keyboard) {
    msg = in->fn_keyboard(hid_code, op);
  } else {
    ApksimIndigoMessage *m = (ApksimIndigoMessage *)calloc(1, sizeof(ApksimIndigoMessage));
    if (m) {
      m->innerSize = (uint32_t)sizeof(ApksimIndigoPayload);
      m->eventType = 1;
      m->payload.field1 = 2;
      m->payload.timestamp = mach_absolute_time();
      m->payload.event.button.eventSource = 0;  // keyboard
      m->payload.event.button.eventType = (uint32_t)op;
      m->payload.event.button.eventTarget = 0x32;
      m->payload.event.button.keyCode = hid_code;
      msg = m;
    }
  }
  return send_indigo_message(in, msg, err_buf, err_cap);
}

static bool send_hid_chord(ApksimSimInput *in, uint32_t hid_code,
                           bool ctrl, bool shift, bool alt, bool meta,
                           char *err_buf, size_t err_cap) {
  if (ctrl && !send_hid_key_event(in, 0xE0, true, err_buf, err_cap)) return false;
  if (shift && !send_hid_key_event(in, 0xE1, true, err_buf, err_cap)) return false;
  if (alt && !send_hid_key_event(in, 0xE2, true, err_buf, err_cap)) return false;
  if (meta && !send_hid_key_event(in, 0xE3, true, err_buf, err_cap)) return false;

  bool ok = send_hid_key_event(in, hid_code, true, err_buf, err_cap);
  usleep(12000);
  if (ok) ok = send_hid_key_event(in, hid_code, false, err_buf, err_cap);

  if (meta) (void)send_hid_key_event(in, 0xE3, false, err_buf, err_cap);
  if (alt) (void)send_hid_key_event(in, 0xE2, false, err_buf, err_cap);
  if (shift) (void)send_hid_key_event(in, 0xE1, false, err_buf, err_cap);
  if (ctrl) (void)send_hid_key_event(in, 0xE0, false, err_buf, err_cap);
  return ok;
}

static bool ascii_to_hid(unsigned char c, uint32_t *code, bool *shift) {
  *shift = false;
  if (c >= 'a' && c <= 'z') { *code = 0x04u + (uint32_t)(c - 'a'); return true; }
  if (c >= 'A' && c <= 'Z') { *code = 0x04u + (uint32_t)(c - 'A'); *shift = true; return true; }
  if (c >= '1' && c <= '9') { *code = 0x1Eu + (uint32_t)(c - '1'); return true; }
  if (c == '0') { *code = 0x27u; return true; }
  switch (c) {
    case '\n': case '\r': *code = 0x28u; return true;
    case '\t': *code = 0x2Bu; return true;
    case ' ':  *code = 0x2Cu; return true;
    case '-':  *code = 0x2Du; return true;
    case '_':  *code = 0x2Du; *shift = true; return true;
    case '=':  *code = 0x2Eu; return true;
    case '+':  *code = 0x2Eu; *shift = true; return true;
    case '[':  *code = 0x2Fu; return true;
    case '{':  *code = 0x2Fu; *shift = true; return true;
    case ']':  *code = 0x30u; return true;
    case '}':  *code = 0x30u; *shift = true; return true;
    case '\\': *code = 0x31u; return true;
    case '|':  *code = 0x31u; *shift = true; return true;
    case ';':  *code = 0x33u; return true;
    case ':':  *code = 0x33u; *shift = true; return true;
    case '\'': *code = 0x34u; return true;
    case '"':  *code = 0x34u; *shift = true; return true;
    case '`':  *code = 0x35u; return true;
    case '~':  *code = 0x35u; *shift = true; return true;
    case ',':  *code = 0x36u; return true;
    case '<':  *code = 0x36u; *shift = true; return true;
    case '.':  *code = 0x37u; return true;
    case '>':  *code = 0x37u; *shift = true; return true;
    case '/':  *code = 0x38u; return true;
    case '?':  *code = 0x38u; *shift = true; return true;
    case '!':  *code = 0x1Eu; *shift = true; return true;
    case '@':  *code = 0x1Fu; *shift = true; return true;
    case '#':  *code = 0x20u; *shift = true; return true;
    case '$':  *code = 0x21u; *shift = true; return true;
    case '%':  *code = 0x22u; *shift = true; return true;
    case '^':  *code = 0x23u; *shift = true; return true;
    case '&':  *code = 0x24u; *shift = true; return true;
    case '*':  *code = 0x25u; *shift = true; return true;
    case '(':  *code = 0x26u; *shift = true; return true;
    case ')':  *code = 0x27u; *shift = true; return true;
    default: return false;
  }
}

bool sim_input_pbcopy(const ApksimSimPool *pool, const char *utf8_text, char *why, size_t why_cap) {
  snprintf(why, why_cap, "cannot write the text to a file");
  if (!pool || !utf8_text) return false;
  // Through an unlinked file, not a pipe: a pbcopy that hangs cannot block the write.
  FILE *f = tmpfile();
  if (!f) return false;
  size_t len = strlen(utf8_text);
  if (fwrite(utf8_text, 1, len, f) != len || fflush(f) != 0 || lseek(fileno(f), 0, SEEK_SET) != 0) {
    fclose(f);
    return false;
  }
  fcntl(fileno(f), F_SETFD, FD_CLOEXEC);

  posix_spawn_file_actions_t actions;
  posix_spawn_file_actions_init(&actions);
  posix_spawn_file_actions_adddup2(&actions, fileno(f), STDIN_FILENO);

  const char *argv[] = {"/usr/bin/xcrun", "simctl", "--set", sim_pool_dir(pool),
                        "pbcopy", sim_pool_udid(pool), NULL};
  pid_t pid = -1;
  int rc = posix_spawnp(&pid, argv[0], &actions, NULL, (char *const *)argv, *_NSGetEnviron());
  posix_spawn_file_actions_destroy(&actions);
  fclose(f);
  // Its own words go to the runner's stderr.
  ApksimSpawnEnd end = {.spawn_errno = rc != 0 ? rc : pid <= 0 ? ECHILD : 0};
  int limit = sim_pool_time_left(SIM_CONTROL_MS), status = 0;
  int64_t deadline = apksim_mono_nanos() + (int64_t)limit * 1000000LL;
  while (end.spawn_errno == 0) {
    pid_t w = waitpid(pid, &status, WNOHANG);
    if (w == pid) break;
    if (w < 0 && errno != EINTR) {
      end.spawn_errno = errno;
    } else if (apksim_mono_nanos() >= deadline) {
      kill(pid, SIGKILL);
      while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
      end.timeout_ms = limit;
      break;
    } else {
      usleep(10000);
    }
  }
  if (end.spawn_errno == 0 && end.timeout_ms == 0) {
    if (WIFSIGNALED(status)) end.signal = WTERMSIG(status);
    else end.status = WEXITSTATUS(status);
    if (end.signal == 0 && end.status == 0) return true;
  }
  apksim_spawn_describe(&end, NULL, why, why_cap);
  return false;
}

bool sim_input_type(ApksimSimInput *in, const char *utf8_text, char *err_buf, size_t err_cap) {
  if (!in || !utf8_text) return false;

  // Check whether all characters map cleanly to ASCII USB HID keycodes.
  bool all_ascii = true;
  for (const unsigned char *p = (const unsigned char *)utf8_text; *p; p++) {
    uint32_t code = 0;
    bool sh = false;
    if (!ascii_to_hid(*p, &code, &sh)) {
      all_ascii = false;
      break;
    }
  }

  if (!all_ascii) {
    char why[256] = "";
    if (!sim_input_pbcopy(in->pool, utf8_text, why, sizeof(why))) {
      inp_err(err_buf, err_cap, "simctl pbcopy of the text failed: %s", why);
      return false;
    }
    return send_hid_chord(in, 0x19u /* 'v' */, false, false, false, true, err_buf, err_cap);
  }

  for (const unsigned char *p = (const unsigned char *)utf8_text; *p; p++) {
    uint32_t code = 0;
    bool sh = false;
    ascii_to_hid(*p, &code, &sh);
    if (!send_hid_chord(in, code, false, sh, false, false, err_buf, err_cap)) return false;
    usleep(8000);
  }
  return true;
}

static bool key_name_to_hid(const char *name, uint32_t *code) {
  if (!name || !name[0]) return false;
  char up[64];
  size_t n = strlen(name);
  if (n >= sizeof(up)) n = sizeof(up) - 1;
  for (size_t i = 0; i < n; i++) up[i] = (char)toupper((unsigned char)name[i]);
  up[n] = '\0';

  if (n == 1) {
    if (up[0] >= 'A' && up[0] <= 'Z') { *code = 0x04u + (uint32_t)(up[0] - 'A'); return true; }
    if (up[0] >= '1' && up[0] <= '9') { *code = 0x1Eu + (uint32_t)(up[0] - '1'); return true; }
    if (up[0] == '0') { *code = 0x27u; return true; }
  }
  if (strcmp(up, "ENTER") == 0 || strcmp(up, "RETURN") == 0) { *code = 0x28u; return true; }
  if (strcmp(up, "ESCAPE") == 0 || strcmp(up, "ESC") == 0) { *code = 0x29u; return true; }
  if (strcmp(up, "DEL") == 0 || strcmp(up, "BACKSPACE") == 0) { *code = 0x2Au; return true; }
  if (strcmp(up, "FORWARD_DEL") == 0 || strcmp(up, "DELETE") == 0) { *code = 0x4Cu; return true; }
  if (strcmp(up, "TAB") == 0) { *code = 0x2Bu; return true; }
  if (strcmp(up, "SPACE") == 0) { *code = 0x2Cu; return true; }
  if (strcmp(up, "DPAD_RIGHT") == 0 || strcmp(up, "RIGHT") == 0) { *code = 0x4Fu; return true; }
  if (strcmp(up, "DPAD_LEFT") == 0 || strcmp(up, "LEFT") == 0) { *code = 0x50u; return true; }
  if (strcmp(up, "DPAD_DOWN") == 0 || strcmp(up, "DOWN") == 0) { *code = 0x51u; return true; }
  if (strcmp(up, "DPAD_UP") == 0 || strcmp(up, "UP") == 0) { *code = 0x52u; return true; }
  return false;
}

bool sim_input_key(ApksimSimInput *in, const char *key_name, int count,
                   bool ctrl, bool shift, bool alt, bool meta,
                   char *err_buf, size_t err_cap) {
  if (!in || !key_name) return false;
  if (strcasecmp(key_name, "HOME") == 0) return sim_input_home(in, err_buf, err_cap);
  uint32_t code = 0;
  if (!key_name_to_hid(key_name, &code)) {
    inp_err(err_buf, err_cap, "unknown key name: %s", key_name);
    return false;
  }
  if (count < 1) count = 1;
  if (count > 100) count = 100;
  for (int i = 0; i < count; i++) {
    if (!send_hid_chord(in, code, ctrl, shift, alt, meta, err_buf, err_cap)) return false;
    if (i + 1 < count) usleep(15000);
  }
  return true;
}

void sim_input_destroy(ApksimSimInput *in) {
  if (!in) return;
  if (in->hid_client_cf) CFRelease(in->hid_client_cf);
  if (in->send_queue_cf) CFRelease(in->send_queue_cf);
  if (in->simkit_dl) dlclose(in->simkit_dl);
  free(in);
}
