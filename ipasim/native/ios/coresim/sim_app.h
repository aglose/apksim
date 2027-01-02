// Questions to the shim (sim_shim.m) inside the running app, over the loopback port that it writes into a file. Plain C on
// top of sim_pool_shim_port() and its like: sim_app_test.c runs it without a simulator.
#ifndef APKSIM_SIM_APP_H
#define APKSIM_SIM_APP_H

#include "sim_pool.h"
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// Sends one command line. Returns the malloc'd reply, or NULL when there is none. *silent (may be NULL) then says why: true
// when the shim took the question and did not answer in SIM_APP_REPLY_MS, because the app's main thread is busy or stopped.
// It may still carry the command out later. False when there is no shim to ask, or the app ended.
char *sim_app_ask(const ApksimSimPool *pool, const char *cmd, bool *silent);

// Waits until the app that was just launched has a window, for `activity`, `nodes` and `viewtree` to speak of. False, with
// what it said last in why, when it has none after limit_ms. True at once when no shim was loaded into it to ask.
bool sim_app_wait_window(const ApksimSimPool *pool, int limit_ms, char *why, size_t why_cap);

#ifdef __cplusplus
}
#endif

#endif  // APKSIM_SIM_APP_H
