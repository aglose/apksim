// See sim_install.h.
#include "sim_install.h"

#include <stdarg.h>
#include <stdio.h>

#define WHY_CAP 1024

static void say(const SimInstallHost *host, const char *fmt, ...) __attribute__((format(printf, 2, 3)));
static void say(const SimInstallHost *host, const char *fmt, ...) {
  char line[WHY_CAP + 256];
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(line, sizeof(line), fmt, ap);
  va_end(ap);
  host->log(host->ctx, line);
}

bool sim_install_wait_ready(const SimInstallHost *host, const char *udid) {
  const char *const args[] = {"listapps", udid, NULL};
  char why[WHY_CAP] = "";
  int64_t began = host->now_ms(host->ctx);
  for (int asked = 1;; asked++) {
    int64_t left = SIM_READY_LIMIT_MS - (host->now_ms(host->ctx) - began);
    if (left <= 0) {
      say(host, "warning: the simulator booted but did not list its apps in %d s, asked %d times; last: %s",
          SIM_READY_LIMIT_MS / 1000, asked - 1, why);
      return false;
    }
    int limit = left < SIM_READY_CALL_MS ? (int)left : SIM_READY_CALL_MS;
    if (host->simctl(host->ctx, args, limit, why, sizeof(why)) == SIM_ANSWER_OK) {
      say(host, "the simulator lists its apps, %.1f s after its boot (asked %d times)",
          (double)(host->now_ms(host->ctx) - began) / 1000.0, asked);
      return true;
    }
    host->pause_ms(host->ctx, 1000);
  }
}

bool sim_install_bundle(const SimInstallHost *host, const char *udid, const char *bundle_path, char *err_buf, size_t err_cap) {
  const char *const args[] = {"install", udid, bundle_path, NULL};
  char why[WHY_CAP] = "";
  for (int attempt = 1; attempt <= SIM_INSTALL_ATTEMPTS; attempt++) {
    int64_t began = host->now_ms(host->ctx);
    SimAnswer answer = host->simctl(host->ctx, args, SIM_INSTALL_LIMIT_MS, why, sizeof(why));
    if (answer == SIM_ANSWER_OK) {
      if (attempt > 1) say(host, "install attempt %d of %d worked", attempt, SIM_INSTALL_ATTEMPTS);
      return true;
    }
    if (answer == SIM_ANSWER_REFUSED) {
      snprintf(err_buf, err_cap, "simctl install failed: %s", why);
      return false;
    }
    say(host, "warning: install attempt %d of %d got no verdict after %.1f s: %s", attempt, SIM_INSTALL_ATTEMPTS,
        (double)(host->now_ms(host->ctx) - began) / 1000.0, why);
    if (attempt < SIM_INSTALL_ATTEMPTS) host->pause_ms(host->ctx, SIM_INSTALL_PAUSE_MS);
  }
  snprintf(err_buf, err_cap, "simctl install failed: no verdict in %d attempts; last: %s", SIM_INSTALL_ATTEMPTS, why);
  return false;
}
