// When the pooled simulator is ready for an install, and which failed installs are worth another attempt. Plain C that
// reaches simctl only through a callback: sim_install_test.c runs it without a simulator.
#ifndef APKSIM_SIM_INSTALL_H
#define APKSIM_SIM_INSTALL_H

#include "sim_limits.h"

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

typedef enum {
  SIM_ANSWER_OK,       // exit status 0
  SIM_ANSWER_REFUSED,  // simctl ended with another status: its verdict stands
  SIM_ANSWER_NONE,     // no verdict: it was killed at our time limit, or by a signal
} SimAnswer;

// Everything the logic needs from outside.
typedef struct {
  // Runs `simctl <args...>` and says in why how it ended (apksim_spawn_describe).
  SimAnswer (*simctl)(void *ctx, const char *const *args, int timeout_ms, char *why, size_t why_cap);
  void (*pause_ms)(void *ctx, int ms);
  int64_t (*now_ms)(void *ctx);
  void (*log)(void *ctx, const char *line);
  void *ctx;
} SimInstallHost;

// `bootstatus` can report a boot as finished minutes before the simulator answers. Waits until it lists its apps.
// False (after a line in the log) when it did not within the limit.
bool sim_install_wait_ready(const SimInstallHost *host, const char *udid);

// Installs the bundle. A refusal, such as of a bad bundle, is final and reported at once. Only an attempt without a
// verdict is made again, and each of those is in the log.
bool sim_install_bundle(const SimInstallHost *host, const char *udid, const char *bundle_path, char *err_buf, size_t err_cap);

#endif  // APKSIM_SIM_INSTALL_H
