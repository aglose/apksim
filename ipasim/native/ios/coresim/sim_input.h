// Headless CoreSimulator HID input injection (touch, swipe, drag, pinch,
// keyboard, home, lock) via dynamically-loaded SimulatorKit IndigoHID /
// SimDeviceLegacyHIDClient.
#ifndef APKSIM_SIM_INPUT_H
#define APKSIM_SIM_INPUT_H

#include "sim_capture.h"
#include "sim_pool.h"
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ApksimSimInput ApksimSimInput;

typedef enum {
  APKSIM_TOUCH_DOWN = 0,
  APKSIM_TOUCH_MOVE = 1,
  APKSIM_TOUCH_UP = 2,
  APKSIM_TOUCH_CANCEL = 3
} ApksimTouchPhase;

ApksimSimInput *sim_input_create(ApksimSimPool *pool, ApksimSimCapture *capture);
bool sim_input_available(const ApksimSimInput *in);

// All coordinates are in full device pixels (origin top-left).
bool sim_input_tap(ApksimSimInput *in, double x, double y, char *err_buf, size_t err_cap);
bool sim_input_touch(ApksimSimInput *in, ApksimTouchPhase phase, double x, double y,
                     char *err_buf, size_t err_cap);
bool sim_input_swipe(ApksimSimInput *in, double x1, double y1, double x2, double y2,
                     int duration_ms, bool hold_before_lift, char *err_buf, size_t err_cap);
bool sim_input_pinch(ApksimSimInput *in, double cx, double cy, double from_dist, double to_dist,
                     int duration_ms, char *err_buf, size_t err_cap);
bool sim_input_wheel(ApksimSimInput *in, double x, double y, double amount,
                     char *err_buf, size_t err_cap);

bool sim_input_type(ApksimSimInput *in, const char *utf8_text, char *err_buf, size_t err_cap);
bool sim_input_key(ApksimSimInput *in, const char *key_name, int count,
                   bool ctrl, bool shift, bool alt, bool meta,
                   char *err_buf, size_t err_cap);
bool sim_input_home(ApksimSimInput *in, char *err_buf, size_t err_cap);
bool sim_input_lock(ApksimSimInput *in, char *err_buf, size_t err_cap);
bool sim_input_back_swipe(ApksimSimInput *in, char *err_buf, size_t err_cap);

// Writes UTF-8 text to simulator pasteboard via `simctl pbcopy` (stdin pipe, no shell).
bool sim_input_pbcopy(const ApksimSimPool *pool, const char *utf8_text, char *why, size_t why_cap);

void sim_input_destroy(ApksimSimInput *in);

#ifdef __cplusplus
}
#endif

#endif  // APKSIM_SIM_INPUT_H
