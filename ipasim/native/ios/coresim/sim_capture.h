// Fast headless CoreSimulator framebuffer capture (IOSurface via dlopen +
// automatic fallback to `xcrun simctl io <udid> screenshot`).
#ifndef APKSIM_SIM_CAPTURE_H
#define APKSIM_SIM_CAPTURE_H

#include "ios_protocol.h"
#include "sim_pool.h"
#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ApksimSimCapture ApksimSimCapture;

// Creates and attaches framebuffer capture for pool, feeding frames into server (may be NULL initially).
// max_fps is clamped to 1..120 (default 60 if <= 0).
ApksimSimCapture *sim_capture_create(ApksimSimPool *pool, ApksimServer *server, int max_fps);

// Binds the running ApksimServer before calling sim_capture_start().
void sim_capture_set_server(ApksimSimCapture *cap, ApksimServer *server);

// Starts the background capture loop thread.
bool sim_capture_start(ApksimSimCapture *cap);

// Stops and joins the background capture thread without freeing cap.
void sim_capture_stop(ApksimSimCapture *cap);

// Notifies capture loop when stream subscribers attach/detach (pauses polling when idle).
void sim_capture_set_streaming(ApksimSimCapture *cap, bool active);

// Requests an immediate frame capture and push to stream subscribers.
void sim_capture_request_redraw(ApksimSimCapture *cap);

// Updates frame rate cap dynamically (1..120).
void sim_capture_set_max_fps(ApksimSimCapture *cap, int max_fps);
int sim_capture_max_fps(const ApksimSimCapture *cap);

// Captures the current screen as a PNG file at out_png_path (atomic write).
bool sim_capture_shot(ApksimSimCapture *cap, const char *out_png_path);

// Waits until framebuffer has been visually quiet for quiet_ms (up to max_ms).
// Returns true if settled, false if timed out.
bool sim_capture_wait_settle(ApksimSimCapture *cap, int max_ms, int quiet_ms);

// Current screen metrics and counters.
int sim_capture_width(const ApksimSimCapture *cap);
int sim_capture_height(const ApksimSimCapture *cap);
double sim_capture_scale(const ApksimSimCapture *cap);
uint64_t sim_capture_frame_count(const ApksimSimCapture *cap);
bool sim_capture_using_iosurface(const ApksimSimCapture *cap);

void sim_capture_destroy(ApksimSimCapture *cap);

#ifdef __cplusplus
}
#endif

#endif  // APKSIM_SIM_CAPTURE_H
