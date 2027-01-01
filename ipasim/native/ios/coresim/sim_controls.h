// Full --control command handler surface for apksim-ios-coresim.
// Implements every command in docs/internals/ios-protocol.md section 4.
#ifndef APKSIM_SIM_CONTROLS_H
#define APKSIM_SIM_CONTROLS_H

#include "ios_archive.h"
#include "ios_protocol.h"
#include "sim_a11y.h"
#include "sim_capture.h"
#include "sim_input.h"
#include "sim_pool.h"
#include <stdbool.h>
#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ApksimSimControls ApksimSimControls;

typedef struct {
  ApksimSimPool *pool;
  ApksimSimCapture *capture;
  ApksimSimInput *input;
  ApksimSimA11y *a11y;
  const ApksimIosAppInfo *app_info;
  const char *state_dir;
  const char *net_proxy;
} ApksimSimControlsConfig;

ApksimSimControls *sim_controls_create(const ApksimSimControlsConfig *cfg);

// Associates the running ApksimServer so `redraw` and streaming callbacks work.
void sim_controls_set_server(ApksimSimControls *ctrl, ApksimServer *server);

// Applies initial launch options (--appearance, --locale, --timezone, --location, --permissions, --biometrics).
void sim_controls_apply_initial(ApksimSimControls *ctrl,
                                const char *appearance,
                                const char *locale,
                                const char *timezone_name,
                                const char *location,
                                const char *permissions,
                                const char *biometrics);

// Waits after a launch until the app has a window, and says in the log when it has none after limit_ms.
bool sim_controls_wait_window(const ApksimSimPool *pool, int limit_ms);

// ApksimBackend.handle_command implementation. `network status` reports a mode or proxy as unknown
// after a lost reply until the app confirms that setting or a new launch replaces it.
int sim_controls_handle_command(void *ctx,
                                const char *raw_line,
                                int argc,
                                char **argv,
                                char *reply_buf,
                                size_t reply_cap,
                                char **heap_reply);

// ApksimBackend.request_redraw implementation.
void sim_controls_request_redraw(void *ctx);

// ApksimBackend.on_stream_active implementation.
void sim_controls_on_stream_active(void *ctx, bool active);

// Returns the exit reason string from `quit [WHY...]` (or "quit command").
const char *sim_controls_exit_reason(const ApksimSimControls *ctrl);

// Stops the `logcat` subprocess, also while a command is running.
void sim_controls_stop_logcat(ApksimSimControls *ctrl);

void sim_controls_destroy(ApksimSimControls *ctrl);

#ifdef __cplusplus
}
#endif

#endif  // APKSIM_SIM_CONTROLS_H
