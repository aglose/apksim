// Full --control command handler surface for apksim-ios-coresim.
// Zero shell interpolation: every external command uses posix_spawn with explicit argv.
#import "sim_controls.h"

#import <Foundation/Foundation.h>

#include "sim_app.h"
#include "sim_diet.h"
#include "sim_limits.h"

#include <crt_externs.h>
#include <ctype.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <sys/wait.h>
#include <unistd.h>

struct ApksimSimControls {
  ApksimSimPool *pool;
  ApksimSimCapture *capture;
  ApksimSimInput *input;
  ApksimSimA11y *a11y;
  ApksimServer *server;
  ApksimIosAppInfo app_info;

  char state_dir[PATH_MAX];
  char data_dir[PATH_MAX];
  char launch_proxy[256];
  char net_proxy[256];
  char appearance[32];
  char locale[64];
  char timezone_name[64];
  char network_mode[64];
  char exit_reason[256];
  bool locked;

  // Serializes command execution & mutable control metadata across concurrent connections.
  pthread_mutex_t cmd_lock;

  // Background `logcat` (`simctl spawn log stream`) subprocess state
  pthread_mutex_t logcat_lock;
  pid_t logcat_pid;
  int logcat_fd;
  pthread_t logcat_thread;
  bool logcat_running;
};

static const char *rest_after_verb(const char *raw_line, const char *verb) {
  size_t vl = strlen(verb);
  const char *p = raw_line;
  while (*p && isspace((unsigned char)*p)) p++;
  if (strncmp(p, verb, vl) == 0) p += vl;
  while (*p && isspace((unsigned char)*p)) p++;
  return p;
}

static const char *rest_after_two(const char *raw_line, const char *w1, const char *w2) {
  const char *p = rest_after_verb(raw_line, w1);
  size_t l2 = strlen(w2);
  if (strncmp(p, w2, l2) == 0) p += l2;
  while (*p && isspace((unsigned char)*p)) p++;
  return p;
}

// The path a command names: the rest of its line, as the state folder of an installed release has a space in it
// (~/Library/Application Support/apksim). `shot` can have an option before it.
static const char *path_arg(const char *raw_line) {
  const char *p = raw_line + strcspn(raw_line, " \t");
  p += strspn(p, " \t");
  size_t word = strcspn(p, " \t");
  if ((word == 9 && strncmp(p, "--display", 9) == 0) || (word == 6 && strncmp(p, "--skin", 6) == 0)) {
    p += word;
    p += strspn(p, " \t");
  }
  return p;
}

// The lines of a `viewtree` as one, with "; " between them, in place of [lines]. The control server joins a reply's lines
// too, but drops the spaces after each line break, and those say which view a view is in.
static char *join_lines(char *lines) {
  size_t len = strlen(lines), breaks = 0;
  while (len > 0 && lines[len - 1] == '\n') len--;
  for (size_t i = 0; i < len; i++) {
    if (lines[i] == '\n') breaks++;
  }
  char *joined = (char *)malloc(len + breaks + 1);
  if (!joined) return lines;
  char *out = joined;
  for (size_t i = 0; i < len; i++) {
    if (lines[i] == '\n') {
      *out++ = ';';
      *out++ = ' ';
    } else {
      *out++ = lines[i];
    }
  }
  *out = '\0';
  free(lines);
  return joined;
}

// ---- Simulator & App Footprint Measurement ----

static long pid_footprint_bytes(pid_t pid) {
  if (pid <= 0) return -1;
  struct rusage_info_v4 ri;
  memset(&ri, 0, sizeof(ri));
  if (proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&ri) == 0) {
    return (long)ri.ri_phys_footprint;
  }
  return -1;
}

static bool pid_belongs_to_udid(pid_t pid, const char *udid) {
  if (pid <= 0 || !udid || !udid[0]) return false;
  // Inspect process arguments via KERN_PROCARGS2 to see if it runs inside this simulator's UDID.
  int mib[3] = {CTL_KERN, KERN_PROCARGS2, pid};
  size_t sz = 0;
  if (sysctl(mib, 3, NULL, &sz, NULL, 0) != 0 || sz == 0 || sz > 65536) return false;
  char *buf = (char *)malloc(sz);
  if (!buf) return false;
  bool match = false;
  if (sysctl(mib, 3, buf, &sz, NULL, 0) == 0 && sz > sizeof(int)) {
    size_t ulen = strlen(udid);
    for (size_t i = sizeof(int); i + ulen <= sz; i++) {
      if (buf[i] == udid[0] && memcmp(buf + i, udid, ulen) == 0) {
        match = true;
        break;
      }
    }
  }
  free(buf);
  return match;
}

static void measure_memory_mb(const ApksimSimControls *c, long *out_app_mb, long *out_total_mb) {
  pid_t self = getpid();
  long self_bytes = pid_footprint_bytes(self);
  if (self_bytes < 0) self_bytes = 0;

  pid_t app_pid = sim_pool_app_pid(c->pool);
  long app_bytes = (app_pid > 0) ? pid_footprint_bytes(app_pid) : -1;
  long total_bytes = self_bytes;
  const char *udid = sim_pool_udid(c->pool);

  // proc_listallpids takes a size in bytes but returns a number of pids.
  int count = proc_listallpids(NULL, 0);
  if (count > 0 && udid && udid[0]) {
    count += 64;
    pid_t *pids = (pid_t *)calloc((size_t)count, sizeof(pid_t));
    if (pids) {
      int npids = proc_listallpids(pids, count * (int)sizeof(pid_t));

      // First find launchd_sim for this UDID (if present) so we can also sum its children.
      pid_t launchd_sim_pid = -1;
      for (int i = 0; i < npids; i++) {
        pid_t p = pids[i];
        if (p <= 0 || p == self) continue;
        char path[PROC_PIDPATHINFO_MAXSIZE];
        if (proc_pidpath(p, path, sizeof(path)) > 0 && strstr(path, "launchd_sim") != NULL) {
          if (pid_belongs_to_udid(p, udid)) {
            launchd_sim_pid = p;
            break;
          }
        }
      }

      for (int i = 0; i < npids; i++) {
        pid_t p = pids[i];
        if (p <= 0 || p == self) continue;
        bool include = (p == app_pid || p == launchd_sim_pid);
        if (!include && launchd_sim_pid > 0) {
          struct proc_bsdinfo bi;
          if (proc_pidinfo(p, PROC_PIDTBSDINFO, 0, &bi, (int)sizeof(bi)) == (int)sizeof(bi)) {
            if ((pid_t)bi.pbi_ppid == launchd_sim_pid) include = true;
          }
        }
        if (include) {
          long b = pid_footprint_bytes(p);
          if (b > 0) total_bytes += b;
        }
      }
      free(pids);
    }
  } else if (app_bytes > 0) {
    total_bytes += app_bytes;
  }

  *out_app_mb = (app_bytes >= 0) ? (app_bytes >> 20) : (self_bytes >> 20);
  *out_total_mb = total_bytes >> 20;
}

static long long self_cpu_ms(void) {
  struct rusage ru;
  if (getrusage(RUSAGE_SELF, &ru) != 0) return 0;
  long long user_ms = (long long)ru.ru_utime.tv_sec * 1000LL + (long long)(ru.ru_utime.tv_usec / 1000);
  long long sys_ms = (long long)ru.ru_stime.tv_sec * 1000LL + (long long)(ru.ru_stime.tv_usec / 1000);
  return user_ms + sys_ms;
}

// ---- Logcat (`simctl spawn log stream`) ----

static void *logcat_reader_thread(void *arg) {
  ApksimSimControls *c = (ApksimSimControls *)arg;
  int fd = c->logcat_fd;
  char buf[4096];
  for (;;) {
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    if (n <= 0) {
      if (n < 0 && errno == EINTR) continue;
      break;
    }
    buf[n] = '\0';
    (void)fwrite(buf, 1, (size_t)n, stderr);
    fflush(stderr);
  }
  return NULL;
}

static void logcat_stop(ApksimSimControls *c) {
  pthread_mutex_lock(&c->logcat_lock);
  if (!c->logcat_running) {
    pthread_mutex_unlock(&c->logcat_lock);
    return;
  }
  pid_t pid = c->logcat_pid;
  int fd = c->logcat_fd;
  pthread_t tid = c->logcat_thread;
  c->logcat_running = false;
  c->logcat_pid = -1;
  c->logcat_fd = -1;
  pthread_mutex_unlock(&c->logcat_lock);

  if (pid > 0) {
    kill(pid, SIGTERM);
    int st = 0;
    for (int i = 0; i < 20; i++) {
      if (waitpid(pid, &st, WNOHANG) == pid) break;
      usleep(25000);
    }
    if (waitpid(pid, &st, WNOHANG) == 0) {
      kill(pid, SIGKILL);
      while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    }
  }
  if (fd >= 0) close(fd);
  pthread_join(tid, NULL);
}

static bool logcat_start(ApksimSimControls *c) {
  pthread_mutex_lock(&c->logcat_lock);
  if (c->logcat_running) {
    int st = 0;
    if (waitpid(c->logcat_pid, &st, WNOHANG) == 0) {
      pthread_mutex_unlock(&c->logcat_lock);
      return true;
    }
    // The stream ended by itself: start another.
    close(c->logcat_fd);
    pthread_join(c->logcat_thread, NULL);
    c->logcat_pid = -1;
    c->logcat_fd = -1;
    c->logcat_running = false;
  }

  int pipefd[2];
  if (pipe(pipefd) != 0) {
    pthread_mutex_unlock(&c->logcat_lock);
    return false;
  }
  fcntl(pipefd[0], F_SETFD, FD_CLOEXEC);
  fcntl(pipefd[1], F_SETFD, FD_CLOEXEC);

  posix_spawn_file_actions_t actions;
  posix_spawn_file_actions_init(&actions);
  posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
  posix_spawn_file_actions_addclose(&actions, pipefd[0]);
  posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDOUT_FILENO);
  posix_spawn_file_actions_adddup2(&actions, pipefd[1], STDERR_FILENO);
  posix_spawn_file_actions_addclose(&actions, pipefd[1]);

  char pred[512];
  snprintf(pred, sizeof(pred), "processImagePath ENDSWITH \"/%s\"", c->app_info.executable_name);

  const char *argv[] = {
      "/usr/bin/xcrun", "simctl", "--set", sim_pool_dir(c->pool),
      "spawn", sim_pool_udid(c->pool),
      "log", "stream", "--style", "compact", "--predicate", pred, NULL};
  // This process ignores these signals and a child would inherit that: SIGTERM could not stop it.
  posix_spawnattr_t attr;
  posix_spawnattr_init(&attr);
  sigset_t defaults;
  sigemptyset(&defaults);
  sigaddset(&defaults, SIGTERM);
  sigaddset(&defaults, SIGINT);
  sigaddset(&defaults, SIGPIPE);
  posix_spawnattr_setsigdefault(&attr, &defaults);
  posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSIGDEF);
  pid_t pid = -1;
  int rc = posix_spawnp(&pid, argv[0], &actions, &attr, (char *const *)argv, *_NSGetEnviron());
  posix_spawnattr_destroy(&attr);
  posix_spawn_file_actions_destroy(&actions);
  close(pipefd[1]);

  if (rc != 0 || pid <= 0) {
    close(pipefd[0]);
    pthread_mutex_unlock(&c->logcat_lock);
    return false;
  }

  c->logcat_pid = pid;
  c->logcat_fd = pipefd[0];
  c->logcat_running = true;
  if (pthread_create(&c->logcat_thread, NULL, logcat_reader_thread, c) != 0) {
    kill(pid, SIGTERM);
    int st = 0;
    while (waitpid(pid, &st, 0) < 0 && errno == EINTR) {}
    close(pipefd[0]);
    c->logcat_pid = -1;
    c->logcat_fd = -1;
    c->logcat_running = false;
    pthread_mutex_unlock(&c->logcat_lock);
    return false;
  }
  pthread_mutex_unlock(&c->logcat_lock);
  return true;
}

// ---- Privacy / Permission Mapping ----

static const char *map_privacy_service(const char *name) {
  if (!name || !name[0]) return "all";
  if (strcasecmp(name, "all") == 0) return "all";
  if (strcasecmp(name, "camera") == 0) return "camera";
  if (strcasecmp(name, "photos") == 0 || strcasecmp(name, "photos-add") == 0) return "photos";
  if (strcasecmp(name, "location") == 0) return "location";
  if (strcasecmp(name, "location-always") == 0) return "location-always";
  if (strcasecmp(name, "contacts") == 0) return "contacts";
  if (strcasecmp(name, "calendar") == 0) return "calendar";
  if (strcasecmp(name, "reminders") == 0) return "reminders";
  if (strcasecmp(name, "microphone") == 0 || strcasecmp(name, "audio") == 0) return "microphone";
  if (strcasecmp(name, "motion") == 0) return "motion";
  if (strcasecmp(name, "media-library") == 0) return "media-library";
  if (strcasecmp(name, "siri") == 0) return "siri";
  return name;
}

// ---- Lifecycle ----

// The pool keeps what the next launch will use. Until then the running app can have different settings.
static void network_at_launch(ApksimSimControls *c) {
  bool offline = sim_pool_has_shim(c->pool) && sim_pool_offline(c->pool);
  snprintf(c->network_mode, sizeof(c->network_mode), "%s", offline ? "offline" : "online");
  snprintf(c->net_proxy, sizeof(c->net_proxy), "%s", c->launch_proxy);
}

ApksimSimControls *sim_controls_create(const ApksimSimControlsConfig *cfg) {
  if (!cfg || !cfg->pool || !cfg->app_info) return NULL;
  ApksimSimControls *c = (ApksimSimControls *)calloc(1, sizeof(ApksimSimControls));
  if (!c) return NULL;
  c->pool = cfg->pool;
  c->capture = cfg->capture;
  c->input = cfg->input;
  c->a11y = cfg->a11y;
  c->app_info = *cfg->app_info;
  if (cfg->state_dir) snprintf(c->state_dir, sizeof(c->state_dir), "%s", cfg->state_dir);
  if (cfg->net_proxy) snprintf(c->launch_proxy, sizeof(c->launch_proxy), "%s", cfg->net_proxy);

  if (!sim_pool_app_container(c->pool, c->app_info.bundle_id, c->data_dir, sizeof(c->data_dir))) {
    snprintf(c->data_dir, sizeof(c->data_dir), "%s", sim_pool_dir(c->pool));
  }

  snprintf(c->appearance, sizeof(c->appearance), "light");
  snprintf(c->locale, sizeof(c->locale), "en_US");
  snprintf(c->timezone_name, sizeof(c->timezone_name), "%s", [NSTimeZone systemTimeZone].name.UTF8String ?: "UTC");
  snprintf(c->exit_reason, sizeof(c->exit_reason), "quit command");

  pthread_mutex_init(&c->cmd_lock, NULL);
  pthread_mutex_init(&c->logcat_lock, NULL);
  c->logcat_pid = -1;
  c->logcat_fd = -1;
  return c;
}

void sim_controls_set_server(ApksimSimControls *ctrl, ApksimServer *server) {
  if (ctrl) ctrl->server = server;
}

// Runs a simctl call of a control. A failure is the reply: `error: simctl <what> failed: no answer in 50 s, ...`. None is
// made again: one that hung may have arrived, and a second Face ID match would answer the next prompt.
static bool simctl_ok(const ApksimSimControls *c, const char *const *args, const char *what, char *reply_buf, size_t reply_cap) {
  if (sim_pool_simctl(c->pool, args, SIM_CONTROL_MS, NULL) == 0) return true;
  snprintf(reply_buf, reply_cap, "error: simctl %s failed: %s", what, sim_pool_last_why());
  return false;
}

static void apply_one(ApksimSimControls *c, const char *verb, const char *a1, const char *a2) {
  char line[256];
  snprintf(line, sizeof(line), "%s %s%s%s", verb, a1, a2 ? " " : "", a2 ? a2 : "");
  char *av[] = {(char *)verb, (char *)a1, (char *)a2};
  char reply[768] = {0};
  char *heap = NULL;
  (void)sim_controls_handle_command(c, line, a2 ? 3 : 2, av, reply, sizeof(reply), &heap);
  free(heap);
  if (strncmp(reply, "error", 5) == 0) {
    fprintf(stderr, "[apksim] warning: not applied: %s: %s\n", line, reply);
    fflush(stderr);
  }
}

void sim_controls_apply_initial(ApksimSimControls *ctrl,
                                const char *appearance,
                                const char *locale,
                                const char *timezone_name,
                                const char *location,
                                const char *permissions,
                                const char *biometrics) {
  if (!ctrl) return;
  // The warm simulator keeps what an earlier run set in it: undo what this run does not set itself.
  if (appearance && appearance[0]) {
    apply_one(ctrl, "appearance", appearance, NULL);
  } else if (sim_pool_state(ctrl->pool, APKSIM_SIM_APPEARANCE)) {
    apply_one(ctrl, "appearance", "light", NULL);
  }
  if (locale && locale[0]) {
    apply_one(ctrl, "locale", locale, NULL);
  } else if (sim_pool_state(ctrl->pool, APKSIM_SIM_LOCALE)) {
    apply_one(ctrl, "locale", "en-US", NULL);
  }
  if (timezone_name && timezone_name[0]) {
    apply_one(ctrl, "timezone", timezone_name, NULL);
  }
  if (location && location[0]) {
    const char *comma = strchr(location, ',');
    char lat[64] = {0};
    if (comma && (size_t)(comma - location) < sizeof(lat)) {
      memcpy(lat, location, (size_t)(comma - location));
      apply_one(ctrl, "location", lat, comma + 1);
    } else {
      apply_one(ctrl, "location", location, NULL);
    }
  } else if (sim_pool_state(ctrl->pool, APKSIM_SIM_LOCATION)) {
    apply_one(ctrl, "location", "none", NULL);
  }
  if (permissions && permissions[0]) apply_one(ctrl, "permission", permissions, NULL);
  if (biometrics && biometrics[0]) {
    apply_one(ctrl, "biometrics", biometrics, NULL);
  } else if (sim_pool_state(ctrl->pool, APKSIM_SIM_BIOMETRICS)) {
    apply_one(ctrl, "biometrics", "unenroll", NULL);
  }
}

void sim_controls_request_redraw(void *ctx) {
  ApksimSimControls *c = (ApksimSimControls *)ctx;
  if (!c) return;
  sim_capture_request_redraw(c->capture);
}

void sim_controls_on_stream_active(void *ctx, bool active) {
  ApksimSimControls *c = (ApksimSimControls *)ctx;
  if (!c) return;
  sim_capture_set_streaming(c->capture, active);
}

// ---- Main Command Dispatch ----

// Undoes `lock`. A simulator has no passcode: one press of Home wakes it to its lock screen and the next dismisses
// that. SpringBoard publishes whether it did.
static bool unlock_device(ApksimSimControls *c, char *err, size_t err_cap) {
  if (!c->locked) return true;
  for (int press = 0; press < 2; press++) {
    if (!sim_input_home(c->input, err, err_cap)) return false;
    sleep(1);
  }
  const char *args[] = {"spawn", sim_pool_udid(c->pool), "notifyutil", "-g", "com.apple.springboard.lockstate", NULL};
  char *out = NULL;
  int rc = sim_pool_simctl(c->pool, args, SIM_LOCKSTATE_MS, &out);
  const char *state = (rc == 0 && out) ? strstr(out, "lockstate ") : NULL;
  c->locked = !state || atoi(state + strlen("lockstate ")) != 0;
  free(out);
  if (rc != 0) snprintf(err, err_cap, "the simulator does not say whether it is unlocked: %s", sim_pool_last_why());
  else if (c->locked) snprintf(err, err_cap, "the simulator is still at its lock screen");
  return !c->locked;
}

bool sim_controls_wait_window(const ApksimSimPool *pool, int limit_ms) {
  char why[64] = "";
  if (sim_app_wait_window(pool, limit_ms, why, sizeof(why))) return true;
  fprintf(stderr, "[apksim] warning: the app shows no window (waited up to %d s): %s\n", limit_ms / 1000, why);
  fflush(stderr);
  return false;
}

// For an app that has ended or was stopped.
static bool launch_app(ApksimSimControls *c, const char *url, char *err, size_t err_cap) {
  sim_pool_limit_calls(SIM_RELAUNCH_MS);
  if (!sim_pool_launch_app(c->pool, c->app_info.bundle_id, url, err, err_cap)) {
    // A launch can fail after the new app started (for instance, opening its URL failed).
    snprintf(c->network_mode, sizeof(c->network_mode), "unknown");
    snprintf(c->net_proxy, sizeof(c->net_proxy), "unknown");
    return false;
  }
  (void)sim_controls_wait_window(c->pool, SIM_APP_REPLY_MS);
  network_at_launch(c);
  sim_capture_request_redraw(c->capture);
  return true;
}

static bool is_timezone(const char *zone) {
  @autoreleasepool {
    NSString *name = [NSString stringWithUTF8String:zone];
    return name && [NSTimeZone timeZoneWithName:name] != nil;
  }
}

static bool app_running(const ApksimSimControls *c) {
  pid_t pid = sim_pool_app_pid(c->pool);
  return pid > 0 && kill(pid, 0) == 0;
}

// The shim serves commands in order. A lost reply can mean a change is still queued, so even undoing
// it needs an acknowledgement. A missing shim or an explicit refusal leaves the old value intact.
static void network_live(ApksimSimControls *c, const char *line, const char *value, char *current, size_t current_cap,
                         char *reply_buf, size_t reply_cap) {
  if (!sim_pool_has_shim(c->pool)) {
    snprintf(reply_buf, reply_cap, "error: the running app has no network hooks: the simulator shim is unavailable");
    return;
  }
  bool silent = false;
  char *live = sim_app_ask(c->pool, line, &silent);
  if (live && strcmp(live, "ok") == 0) {
    snprintf(current, current_cap, "%s", value);
    snprintf(reply_buf, reply_cap, "ok");
  } else if (live && strcmp(live, "error: no network hooks") == 0) {
    snprintf(reply_buf, reply_cap, "error: the running app has no network hooks: `restart` applies it");
  } else if (live && strncmp(live, "error:", 6) == 0) {
    snprintf(reply_buf, reply_cap, "%s", live);
  } else {
    snprintf(current, current_cap, "unknown");
    snprintf(reply_buf, reply_cap, "%s", silent ? SIM_A11Y_SILENT : "error: the app did not confirm the network change");
  }
  free(live);
}

static int network_command(ApksimSimControls *c, const char *raw_line, int argc, char **argv,
                           char *reply_buf, size_t reply_cap) {
  // Controls are created before the first launch, when we don't yet know whether it has a shim.
  if (!c->network_mode[0]) network_at_launch(c);
  if (argc < 2 || strcmp(argv[1], "status") == 0) {
    const char *ca = sim_pool_ca_cert_path(c->pool);
    snprintf(reply_buf, reply_cap, "mode=%s proxy=%s ca=%s",
             c->network_mode,
             c->net_proxy[0] ? c->net_proxy : "none",
             ca[0] ? ca : "none");
    return 0;
  }
  char err[640] = {0};
  if (strcmp(argv[1], "proxy") == 0 && argc >= 3) {
    bool off = strcmp(argv[2], "off") == 0 || strcmp(argv[2], "none") == 0;
    const char *proxy = off ? "" : argv[2];
    if (!sim_pool_configure_network(c->pool, proxy, NULL, err, sizeof(err))) {
      c->launch_proxy[0] = '\0';  // the pool clears an invalid proxy
      snprintf(reply_buf, reply_cap, "error: %s", err);
      return 0;
    }
    snprintf(c->launch_proxy, sizeof(c->launch_proxy), "%s", proxy);
    if (off && !c->net_proxy[0]) {
      snprintf(reply_buf, reply_cap, "ok");
      return 0;
    }
    char line[320];
    snprintf(line, sizeof(line), "network proxy %s", argv[2]);
    network_live(c, line, proxy, c->net_proxy, sizeof(c->net_proxy), reply_buf, reply_cap);
    return 0;
  }
  if (strcmp(argv[1], "ca") == 0 && argc >= 3) {
    const char *path = rest_after_two(raw_line, "network", "ca");
    if (!sim_pool_configure_network(c->pool, NULL, path, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }
  bool offline = strcmp(argv[1], "offline") == 0;
  if (!offline && strcmp(argv[1], "online") != 0) {
    snprintf(reply_buf, reply_cap, "error: network %s needs apksim's proxy: `apksim serve` applies it", argv[1]);
    return 0;
  }
  sim_pool_set_offline(c->pool, offline);
  if (!offline && strcmp(c->network_mode, "online") == 0) {
    snprintf(reply_buf, reply_cap, "ok");
  } else {
    network_live(c, offline ? "network offline" : "network online", argv[1], c->network_mode,
                 sizeof(c->network_mode), reply_buf, reply_cap);
  }
  return 0;
}

static int handle_command_locked(ApksimSimControls *c,
                                 const char *raw_line,
                                 int argc,
                                 char **argv,
                                 char *reply_buf,
                                 size_t reply_cap,
                                 char **heap_reply) {
  const char *cmd = argv[0];
  const char *udid = sim_pool_udid(c->pool);

  // ---- Lifecycle & status ----
  if (strcmp(cmd, "stats") == 0) {
    long app_mb = 0, total_mb = 0;
    measure_memory_mb(c, &app_mb, &total_mb);
    int w = sim_capture_width(c->capture);
    int h = sim_capture_height(c->capture);
    snprintf(reply_buf, reply_cap,
             "frames=%llu heapUsedMb=%ld footprintMb=%ld cpuMs=%lld pid=%d data=%s "
             "width=%d height=%d platform=ios backend=coresim bundleId=%s",
             (unsigned long long)sim_capture_frame_count(c->capture),
             app_mb, total_mb, self_cpu_ms(), (int)getpid(),
             c->data_dir[0] ? c->data_dir : sim_pool_dir(c->pool),
             w, h, c->app_info.bundle_id);
    return 0;
  }

  if (strcmp(cmd, "display") == 0) {
    int w = sim_capture_width(c->capture);
    int h = sim_capture_height(c->capture);
    double sc = sim_capture_scale(c->capture);
    snprintf(reply_buf, reply_cap, "%dx%d @%.0fx", w, h, sc);
    return 0;
  }

  if (strcmp(cmd, "redraw") == 0) {
    sim_capture_request_redraw(c->capture);
    if (c->server) apksim_server_force_redraw(c->server);
    snprintf(reply_buf, reply_cap, "ok");
    return 0;
  }

  if (strcmp(cmd, "settle") == 0) {
    int max_ms = (argc > 1) ? atoi(argv[1]) : 5000;
    int quiet_ms = (argc > 2) ? atoi(argv[2]) : 250;
    if (sim_capture_wait_settle(c->capture, max_ms, quiet_ms)) {
      snprintf(reply_buf, reply_cap, "settled");
    } else {
      snprintf(reply_buf, reply_cap, "error: not settled within %d ms: the screen still changes or cannot be read",
               max_ms);
    }
    return 0;
  }

  if (strcmp(cmd, "restart") == 0) {
    const char *url = (argc > 1) ? argv[1] : NULL;
    char err[640] = {0};
    (void)sim_pool_terminate_app(c->pool, c->app_info.bundle_id);
    if (!launch_app(c, url, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "quit") == 0) {
    const char *why = rest_after_verb(raw_line, "quit");
    if (why && why[0]) {
      snprintf(c->exit_reason, sizeof(c->exit_reason), "%s", why);
    } else {
      snprintf(c->exit_reason, sizeof(c->exit_reason), "quit command");
    }
    snprintf(reply_buf, reply_cap, "ok");
    return 1;
  }

  // ---- Input synthesis ----
  if (strcmp(cmd, "tap") == 0) {
    if (argc < 3) {
      snprintf(reply_buf, reply_cap, "error: usage: tap X Y");
      return 0;
    }
    char err[640] = {0};
    if (!sim_input_tap(c->input, atof(argv[1]), atof(argv[2]), err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "touch") == 0) {
    if (argc < 4) {
      snprintf(reply_buf, reply_cap, "error: usage: touch down|move|up|cancel X Y");
      return 0;
    }
    ApksimTouchPhase phase = APKSIM_TOUCH_UP;
    if (strcmp(argv[1], "down") == 0) phase = APKSIM_TOUCH_DOWN;
    else if (strcmp(argv[1], "move") == 0) phase = APKSIM_TOUCH_MOVE;
    else if (strcmp(argv[1], "up") == 0) phase = APKSIM_TOUCH_UP;
    else if (strcmp(argv[1], "cancel") == 0) phase = APKSIM_TOUCH_CANCEL;
    else {
      snprintf(reply_buf, reply_cap, "ok");
      return 0;
    }
    char err[640] = {0};
    if (!sim_input_touch(c->input, phase, atof(argv[2]), atof(argv[3]), err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "swipe") == 0 || strcmp(cmd, "drag") == 0) {
    if (argc < 5) {
      snprintf(reply_buf, reply_cap, "error: usage: %s X1 Y1 X2 Y2 [MS]", cmd);
      return 0;
    }
    int ms = (argc > 5) ? atoi(argv[5]) : 300;
    bool hold = (strcmp(cmd, "drag") == 0);
    char err[640] = {0};
    if (!sim_input_swipe(c->input, atof(argv[1]), atof(argv[2]), atof(argv[3]), atof(argv[4]),
                         ms, hold, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "pinch") == 0) {
    if (argc < 5) {
      snprintf(reply_buf, reply_cap, "error: usage: pinch CX CY FROM TO [MS]");
      return 0;
    }
    int ms = (argc > 5) ? atoi(argv[5]) : 300;
    char err[640] = {0};
    if (!sim_input_pinch(c->input, atof(argv[1]), atof(argv[2]), atof(argv[3]), atof(argv[4]),
                         ms, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "wheel") == 0) {
    if (argc < 4) {
      snprintf(reply_buf, reply_cap, "error: usage: wheel X Y AMOUNT");
      return 0;
    }
    char err[640] = {0};
    if (!sim_input_wheel(c->input, atof(argv[1]), atof(argv[2]), atof(argv[3]), err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "type") == 0) {
    const char *text = rest_after_verb(raw_line, "type");
    if (!text || !text[0]) {
      snprintf(reply_buf, reply_cap, "ok");
      return 0;
    }
    char err[640] = {0};
    if (!sim_input_type(c->input, text, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "key") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "error: usage: key NAME [COUNT] [ctrl|shift|alt|meta]");
      return 0;
    }
    int count = 1;
    bool ctrl = false, shift = false, alt = false, meta = false;
    for (int i = 2; i < argc; i++) {
      if (isdigit((unsigned char)argv[i][0])) count = atoi(argv[i]);
      else if (strcasecmp(argv[i], "ctrl") == 0) ctrl = true;
      else if (strcasecmp(argv[i], "shift") == 0) shift = true;
      else if (strcasecmp(argv[i], "alt") == 0) alt = true;
      else if (strcasecmp(argv[i], "meta") == 0 || strcasecmp(argv[i], "cmd") == 0) meta = true;
    }
    char err[640] = {0};
    if (!sim_input_key(c->input, argv[1], count, ctrl, shift, alt, meta, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "home") == 0) {
    char err[640] = {0};
    if (!unlock_device(c, err, sizeof(err)) || !sim_input_home(c->input, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "lock") == 0) {
    char err[640] = {0};
    if (!c->locked && !sim_input_lock(c->input, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      c->locked = true;
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "back") == 0) {
    char err[640] = {0};
    if (!sim_input_back_swipe(c->input, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err[0] ? err : "back swipe failed");
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "resume") == 0 || strcmp(cmd, "unlock") == 0) {
    // Unlocking can end on the home screen, so the app is brought to the front after it too.
    if (!c->locked && strcmp(cmd, "unlock") == 0) {
      snprintf(reply_buf, reply_cap, "ok");
      return 0;
    }
    char unlock_err[640] = {0};
    if (!unlock_device(c, unlock_err, sizeof(unlock_err))) {
      snprintf(reply_buf, reply_cap, "error: %s", unlock_err);
      return 0;
    }
    // An app that ended, or that a failed `restart` left stopped, has to start with the environment (shim, proxy) of a launch.
    if (!app_running(c)) {
      char err[640] = {0};
      if (launch_app(c, NULL, err, sizeof(err))) {
        snprintf(reply_buf, reply_cap, "ok");
      } else {
        snprintf(reply_buf, reply_cap, "error: %s", err);
      }
      return 0;
    }
    const char *args[] = {"launch", udid, c->app_info.bundle_id, NULL};
    if (simctl_ok(c, args, "launch", reply_buf, reply_cap)) snprintf(reply_buf, reply_cap, "ok");
    return 0;
  }

  // ---- Screenshots & UI hierarchy ----
  if (strcmp(cmd, "shot") == 0) {
    const char *path = path_arg(raw_line);
    if (!path[0]) {
      snprintf(reply_buf, reply_cap, "error: usage: shot [--display] FILE.png");
      return 0;
    }
    if (sim_capture_shot(c->capture, path)) {
      snprintf(reply_buf, reply_cap, "ok");
    } else {
      snprintf(reply_buf, reply_cap, "error: screenshot capture failed: %s", sim_pool_last_why());
    }
    return 0;
  }

  if (strcmp(cmd, "nodes") == 0) {
    bool tree = (argc > 1 && strcmp(argv[1], "tree") == 0);
    bool all = false, ids = false;
    for (int i = tree ? 2 : 1; i < argc; i++) {
      if (strcmp(argv[i], "all") == 0) all = true;
      else if (tree && strcmp(argv[i], "ids") == 0) ids = true;
    }
    *heap_reply = sim_a11y_nodes(c->a11y, tree, all, ids);
    if (!*heap_reply) snprintf(reply_buf, reply_cap, "%s", "");
    return 0;
  }

  if (strcmp(cmd, "activity") == 0) {
    bool silent = false;
    *heap_reply = sim_app_ask(c->pool, "activity", &silent);
    if (!*heap_reply) {
      bool ended = !app_running(c);
      // Without the shim there is no such command, and crawl.py has a name for screens that lack one.
      snprintf(reply_buf, reply_cap, "%s", ended ? "none" : silent ? SIM_A11Y_SILENT : "unknown command: activity");
    }
    return 0;
  }

  if (strcmp(cmd, "viewtree") == 0) {
    char *tree = sim_a11y_viewtree(c->a11y);
    if (!tree) {
      snprintf(reply_buf, reply_cap, "(no windows)");
      return 0;
    }
    if (argc >= 2 && strncmp(tree, "error:", 6) != 0) {
      const char *path = path_arg(raw_line);
      FILE *f = fopen(path, "wb");
      if (!f) {
        free(tree);
        snprintf(reply_buf, reply_cap, "error: cannot write %s: %s", path, strerror(errno));
        return 0;
      }
      size_t len = strlen(tree);
      (void)fwrite(tree, 1, len, f);
      fclose(f);
      size_t lines = 0;
      for (size_t i = 0; i < len; i++) {
        if (tree[i] == '\n') lines++;
      }
      free(tree);
      snprintf(reply_buf, reply_cap, "ok, %zu lines in %s", lines, path);
      return 0;
    }
    *heap_reply = join_lines(tree);
    return 0;
  }

  if (strcmp(cmd, "tap-text") == 0) {
    const char *text = rest_after_verb(raw_line, "tap-text");
    if (!text || !text[0]) {
      snprintf(reply_buf, reply_cap, "error: usage: tap-text TEXT");
      return 0;
    }
    int tx = 0, ty = 0;
    int hit = sim_a11y_tap_text(c->a11y, text, &tx, &ty);
    if (hit < 0) {
      snprintf(reply_buf, reply_cap, "%s; it may still make this tap", SIM_A11Y_SILENT);
      return 0;
    }
    if (hit == 0) {
      snprintf(reply_buf, reply_cap, "not found: %s", text);
      return 0;
    }
    if (hit == 2) {
      snprintf(reply_buf, reply_cap, "tapped %d,%d", tx, ty);
      return 0;
    }
    char err[640] = {0};
    if (!sim_input_tap(c->input, (double)tx, (double)ty, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "tapped %d,%d", tx, ty);
    }
    return 0;
  }

  if (strcmp(cmd, "tap-id") == 0) {
    const char *res_id = rest_after_verb(raw_line, "tap-id");
    if (!res_id || !res_id[0]) {
      snprintf(reply_buf, reply_cap, "error: usage: tap-id ID");
      return 0;
    }
    int tx = 0, ty = 0;
    int hit = sim_a11y_tap_id(c->a11y, res_id, &tx, &ty);
    if (hit < 0) {
      snprintf(reply_buf, reply_cap, "%s; it may still make this tap", SIM_A11Y_SILENT);
      return 0;
    }
    if (hit == 0) {
      snprintf(reply_buf, reply_cap, "not found: %s", res_id);
      return 0;
    }
    if (hit == 2) {
      snprintf(reply_buf, reply_cap, "tapped %d,%d", tx, ty);
      return 0;
    }
    char err[640] = {0};
    if (!sim_input_tap(c->input, (double)tx, (double)ty, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "tapped %d,%d", tx, ty);
    }
    return 0;
  }

  if (strcmp(cmd, "sensor") == 0) {
    if (argc >= 2 && strcmp(argv[1], "shake") == 0) {
      bool silent = false;
      char *resp = sim_app_ask(c->pool, "shake", &silent);
      if (resp) {
        free(resp);
        snprintf(reply_buf, reply_cap, "ok");
        return 0;
      }
      if (silent) {
        snprintf(reply_buf, reply_cap, "%s", SIM_A11Y_SILENT);
        return 0;
      }
      // Fallback when the in-process shim is absent: post UIKit's simulator shake Darwin notification.
      const char *notify_args[] = {"spawn", sim_pool_udid(c->pool), "notifyutil", "-p",
                                   "com.apple.UIKit.SimulatorShake", NULL};
      char why[384] = "";
      if (sim_pool_simctl_why(c->pool, notify_args, SIM_CONTROL_MS, NULL, why, sizeof(why)) != 0) {
        snprintf(reply_buf, reply_cap, "error: shake failed: %s", why);
      } else {
        snprintf(reply_buf, reply_cap, "ok");
      }
      return 0;
    }
    snprintf(reply_buf, reply_cap, "error: usage: sensor shake");
    return 0;
  }

  // ---- Device, simulator & network controls ----
  if (strcmp(cmd, "appearance") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "%s", c->appearance);
      return 0;
    }
    const char *mode = argv[1];
    if (strcmp(mode, "toggle") == 0) {
      mode = (strcmp(c->appearance, "dark") == 0) ? "light" : "dark";
    }
    if (strcmp(mode, "dark") != 0 && strcmp(mode, "light") != 0) {
      snprintf(reply_buf, reply_cap, "error: appearance dark|light|toggle");
      return 0;
    }
    const char *args[] = {"ui", udid, "appearance", mode, NULL};
    bool dark = strcmp(mode, "dark") == 0;
    if (dark) sim_pool_set_state(c->pool, APKSIM_SIM_APPEARANCE, true);
    if (simctl_ok(c, args, "ui appearance", reply_buf, reply_cap)) {
      if (!dark) sim_pool_set_state(c->pool, APKSIM_SIM_APPEARANCE, false);
      snprintf(c->appearance, sizeof(c->appearance), "%s", mode);
      sim_capture_request_redraw(c->capture);
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "locale") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "%s", c->locale);
      return 0;
    }
    // Convert BCP-47 hyphen (fr-FR) to AppleLocale underscore (fr_FR).
    char apple_loc[64];
    snprintf(apple_loc, sizeof(apple_loc), "%s", argv[1]);
    for (char *p = apple_loc; *p; p++) {
      if (*p == '-') *p = '_';
    }
    const char *a1[] = {"spawn", udid, "defaults", "write", "-g", "AppleLocale", apple_loc, NULL};
    const char *a2[] = {"spawn", udid, "defaults", "write", "-g", "AppleLanguages", "-array", argv[1], NULL};
    bool is_default = strcmp(apple_loc, "en_US") == 0;
    if (!is_default) sim_pool_set_state(c->pool, APKSIM_SIM_LOCALE, true);
    if (simctl_ok(c, a1, "spawn defaults", reply_buf, reply_cap) && simctl_ok(c, a2, "spawn defaults", reply_buf, reply_cap)) {
      if (is_default) sim_pool_set_state(c->pool, APKSIM_SIM_LOCALE, false);
      snprintf(c->locale, sizeof(c->locale), "%s", argv[1]);
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "timezone") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "%s", c->timezone_name);
      return 0;
    }
    if (!is_timezone(argv[1])) {
      snprintf(reply_buf, reply_cap, "error: unknown time zone: %s", argv[1]);
      return 0;
    }
    snprintf(c->timezone_name, sizeof(c->timezone_name), "%s", argv[1]);
    sim_pool_set_timezone(c->pool, c->timezone_name);
    snprintf(reply_buf, reply_cap, "%s",
             app_running(c) ? "error: the running app keeps its time zone: `restart` applies it" : "ok");
    return 0;
  }

  if (strcmp(cmd, "location") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "error: usage: location LAT LNG | none");
      return 0;
    }
    if (strcmp(argv[1], "none") == 0 || strcmp(argv[1], "clear") == 0) {
      const char *args[] = {"location", udid, "clear", NULL};
      if (!simctl_ok(c, args, "location clear", reply_buf, reply_cap)) return 0;
      sim_pool_set_state(c->pool, APKSIM_SIM_LOCATION, false);
      snprintf(reply_buf, reply_cap, "ok");
      return 0;
    }
    if (argc < 3) {
      snprintf(reply_buf, reply_cap, "error: usage: location LAT LNG | none");
      return 0;
    }
    char coord[128];
    snprintf(coord, sizeof(coord), "%s,%s", argv[1], argv[2]);
    const char *args[] = {"location", udid, "set", coord, NULL};
    sim_pool_set_state(c->pool, APKSIM_SIM_LOCATION, true);
    if (simctl_ok(c, args, "location set", reply_buf, reply_cap)) snprintf(reply_buf, reply_cap, "ok");
    return 0;
  }

  if (strcmp(cmd, "open") == 0) {
    const char *url = rest_after_verb(raw_line, "open");
    if (!url || !url[0]) {
      snprintf(reply_buf, reply_cap, "error: usage: open URL");
      return 0;
    }
    const char *args[] = {"openurl", udid, url, NULL};
    if (simctl_ok(c, args, "openurl", reply_buf, reply_cap)) {
      sim_capture_request_redraw(c->capture);
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "permission") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "error: usage: permission allow|deny|grant NAME|revoke NAME|reset");
      return 0;
    }
    const char *action = "grant";
    const char *service = "all";
    if (strcmp(argv[1], "allow") == 0) {
      action = "grant";
      service = "all";
    } else if (strcmp(argv[1], "deny") == 0) {
      action = "revoke";
      service = "all";
    } else if (strcmp(argv[1], "reset") == 0) {
      action = "reset";
      service = (argc > 2) ? map_privacy_service(argv[2]) : "all";
    } else if (strcmp(argv[1], "grant") == 0) {
      action = "grant";
      service = (argc > 2) ? map_privacy_service(argv[2]) : "all";
    } else if (strcmp(argv[1], "revoke") == 0) {
      action = "revoke";
      service = (argc > 2) ? map_privacy_service(argv[2]) : "all";
    } else {
      snprintf(reply_buf, reply_cap, "error: permission allow|deny|grant NAME|revoke NAME|reset");
      return 0;
    }
    const char *args[] = {"privacy", udid, action, service, c->app_info.bundle_id, NULL};
    bool ok = simctl_ok(c, args, "privacy", reply_buf, reply_cap);
    // In Apple's simctl, `privacy grant all` omits `location` / `location-always`, so grant
    // both explicitly when granting/revoking `all`.
    if (ok && strcmp(service, "all") == 0 && (strcmp(action, "grant") == 0 || strcmp(action, "revoke") == 0)) {
      const char *loc_args[] = {"privacy", udid, action, "location", c->app_info.bundle_id, NULL};
      const char *loca_args[] = {"privacy", udid, action, "location-always", c->app_info.bundle_id, NULL};
      ok = simctl_ok(c, loc_args, "privacy location", reply_buf, reply_cap) && simctl_ok(c, loca_args, "privacy location-always", reply_buf, reply_cap);
    }
    // The permission itself is granted without the service behind it, but then the app gets no data, or waits for it.
    unsigned off = strcmp(action, "grant") == 0 && sim_pool_state(c->pool, APKSIM_SIM_DIET)
                       ? sim_diet_for_permission(service) & ~sim_pool_kept(c->pool) : 0;
    char names[320];
    if (ok && off) {
      snprintf(reply_buf, reply_cap, "ok, but the simulator's %s service is off: launch with --ios-keep %s", service,
               sim_diet_names(off, names, sizeof(names)));
    } else if (ok) {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "biometrics") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "error: usage: biometrics enroll|unenroll|match|nomatch|cancel");
      return 0;
    }
    const char *op = argv[1];
    if (strcmp(op, "enroll") == 0 || strcmp(op, "enrolled") == 0 ||
        strcmp(op, "auto") == 0 || strcmp(op, "unenroll") == 0) {
      bool enroll = strcmp(op, "unenroll") != 0;
      const char *val = enroll ? "1" : "0";
      // notifyutil does its commands in their order: one process sets the state and then says that it changed.
      const char *key = "com.apple.BiometricKit.enrollmentChanged";
      const char *args[] = {"spawn", udid, "notifyutil", "-s", key, val, "-p", key, NULL};
      if (enroll) sim_pool_set_state(c->pool, APKSIM_SIM_BIOMETRICS, true);
      if (!simctl_ok(c, args, "spawn notifyutil", reply_buf, reply_cap)) return 0;
      if (!enroll) sim_pool_set_state(c->pool, APKSIM_SIM_BIOMETRICS, false);
      snprintf(reply_buf, reply_cap, "ok");
      return 0;
    }
    if (strcmp(op, "match") == 0 || strcmp(op, "nomatch") == 0) {
      bool match = (strcmp(op, "match") == 0);
      // Post both Touch ID (fingerTouch) and Face ID (pearl) simulator Darwin notifications.
      const char *n_touch = match ? "com.apple.BiometricKit_Sim.fingerTouch.match"
                                  : "com.apple.BiometricKit_Sim.fingerTouch.nomatch";
      const char *n_face = match ? "com.apple.BiometricKit_Sim.pearl.match"
                                 : "com.apple.BiometricKit_Sim.pearl.nomatch";
      const char *args[] = {"spawn", udid, "notifyutil", "-p", n_touch, "-p", n_face, NULL};
      if (simctl_ok(c, args, "spawn notifyutil", reply_buf, reply_cap)) snprintf(reply_buf, reply_cap, "ok");
      return 0;
    }
    if (strcmp(op, "cancel") == 0) {
      // A simulator can be sent a match and a non-match only, and a non-match leaves the prompt up.
      snprintf(reply_buf, reply_cap,
               "error: biometrics cancel: coresim cannot cancel the prompt, tap its Cancel button");
      return 0;
    }
    snprintf(reply_buf, reply_cap, "error: biometrics enroll|unenroll|match|nomatch|cancel");
    return 0;
  }

  if (strcmp(cmd, "clipboard") == 0) {
    if (argc >= 2 && strcmp(argv[1], "set") == 0) {
      const char *text = rest_after_two(raw_line, "clipboard", "set");
      char why[512] = "";
      if (sim_input_pbcopy(c->pool, text ? text : "", why, sizeof(why))) {
        snprintf(reply_buf, reply_cap, "ok");
      } else {
        snprintf(reply_buf, reply_cap, "error: simctl pbcopy failed: %s", why);
      }
      return 0;
    }
    const char *args[] = {"pbpaste", udid, NULL};
    char *out = NULL;
    if (sim_pool_simctl(c->pool, args, SIM_CONTROL_MS, &out) != 0) {
      free(out);
      snprintf(reply_buf, reply_cap, "error: simctl pbpaste failed: %s", sim_pool_last_why());
      return 0;
    }
    *heap_reply = out ? out : strdup("");
    return 0;
  }

  if (strcmp(cmd, "rotate") == 0) {
    const char *dir = (argc > 1) ? argv[1] : "right";
    if (strcmp(dir, "portrait") == 0) {
      snprintf(reply_buf, reply_cap, "ok");
    } else if (strcmp(dir, "landscape") == 0 || strcmp(dir, "left") == 0 || strcmp(dir, "right") == 0) {
      snprintf(reply_buf, reply_cap, "error: rotate: coresim cannot rotate the simulator, it stays in portrait");
    } else {
      snprintf(reply_buf, reply_cap, "error: rotate left|right|portrait|landscape");
    }
    return 0;
  }

  if (strcmp(cmd, "device") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "%s", sim_pool_device_name(c->pool));
    } else if (strcasecmp(rest_after_verb(raw_line, "device"), sim_pool_device_name(c->pool)) == 0 ||
               strcasecmp(rest_after_verb(raw_line, "device"), sim_pool_requested_name(c->pool)) == 0) {
      snprintf(reply_buf, reply_cap, "ok");
    } else {
      snprintf(reply_buf, reply_cap, "error: this simulator is an %s: relaunch with --ios-device to use another",
               sim_pool_device_name(c->pool));
    }
    return 0;
  }

  if (strcmp(cmd, "size") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "%dx%d", sim_capture_width(c->capture), sim_capture_height(c->capture));
    } else {
      snprintf(reply_buf, reply_cap, "error: a simulator's size is fixed: relaunch with --ios-device");
    }
    return 0;
  }

  if (strcmp(cmd, "window") == 0) {
    if (argc >= 2 && (strcmp(argv[1], "front") == 0 || strcmp(argv[1], "show") == 0)) {
      snprintf(reply_buf, reply_cap, "error: headless CoreSimulator runner has no local window");
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "maxfps") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "%d", sim_capture_max_fps(c->capture));
    } else {
      sim_capture_set_max_fps(c->capture, atoi(argv[1]));
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  if (strcmp(cmd, "vsync") == 0) {
    snprintf(reply_buf, reply_cap, "ok");
    return 0;
  }

  if (strcmp(cmd, "animscale") == 0) {
    char *end = NULL;
    double scale = (argc > 1) ? strtod(argv[1], &end) : 0;
    if (argc < 2 || end == argv[1] || *end) {
      snprintf(reply_buf, reply_cap, "error: usage: animscale N");
      return 0;
    }
    char line[64];
    snprintf(line, sizeof(line), "animscale %g", scale);
    char *live = sim_app_ask(c->pool, line, NULL);
    bool ok = live && strcmp(live, "ok") == 0;
    free(live);
    snprintf(reply_buf, reply_cap, "%s",
             ok ? "ok" : "error: animscale needs the library in the app, which does not answer");
    return 0;
  }

  if (strcmp(cmd, "logcat") == 0) {
    bool off = (argc > 1 && strcmp(argv[1], "off") == 0);
    if (off) {
      logcat_stop(c);
      snprintf(reply_buf, reply_cap, "ok");
    } else if (logcat_start(c)) {
      snprintf(reply_buf, reply_cap, "ok");
    } else {
      snprintf(reply_buf, reply_cap, "error: failed starting simulator log stream");
    }
    return 0;
  }

  if (strcmp(cmd, "network") == 0) return network_command(c, raw_line, argc, argv, reply_buf, reply_cap);

  // ---- Beam Container Data Handoff ----
  if (strcmp(cmd, "export-data") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "error: usage: export-data PATH");
      return 0;
    }
    char container[PATH_MAX] = {0};
    if (!sim_pool_app_container(c->pool, c->app_info.bundle_id, container, sizeof(container))) {
      snprintf(reply_buf, reply_cap, "error: cannot resolve app data container for %s: %s", c->app_info.bundle_id,
               sim_pool_last_why());
      return 0;
    }
    uint64_t bytes = 0;
    char err[640] = {0};
    if (!apksim_pack_container(container, path_arg(raw_line), &bytes, err, sizeof(err))) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else {
      snprintf(reply_buf, reply_cap, "ok %llu", (unsigned long long)bytes);
    }
    return 0;
  }

  if (strcmp(cmd, "import-data") == 0) {
    if (argc < 2) {
      snprintf(reply_buf, reply_cap, "error: usage: import-data PATH");
      return 0;
    }
    char container[PATH_MAX] = {0};
    if (!sim_pool_app_container(c->pool, c->app_info.bundle_id, container, sizeof(container))) {
      snprintf(reply_buf, reply_cap, "error: cannot resolve app data container for %s: %s", c->app_info.bundle_id,
               sim_pool_last_why());
      return 0;
    }
    (void)sim_pool_terminate_app(c->pool, c->app_info.bundle_id);
    char err[640] = {0};
    bool unpacked = apksim_unpack_container(path_arg(raw_line), container, err, sizeof(err));
    char launch_err[640] = {0};
    bool launched = launch_app(c, NULL, launch_err, sizeof(launch_err));
    if (!unpacked) {
      snprintf(reply_buf, reply_cap, "error: %s", err);
    } else if (!launched) {
      snprintf(reply_buf, reply_cap, "error: imported data but relaunch failed: %s", launch_err);
    } else {
      snprintf(reply_buf, reply_cap, "ok");
    }
    return 0;
  }

  snprintf(reply_buf, reply_cap, "unknown command: %s", cmd);
  return 0;
}

int sim_controls_handle_command(void *ctx,
                                const char *raw_line,
                                int argc,
                                char **argv,
                                char *reply_buf,
                                size_t reply_cap,
                                char **heap_reply) {
  ApksimSimControls *c = (ApksimSimControls *)ctx;
  if (!c || argc < 1 || !argv || !argv[0]) {
    snprintf(reply_buf, reply_cap, "error: empty command");
    return 0;
  }
  if (strcmp(argv[0], "ping") == 0) {
    snprintf(reply_buf, reply_cap, "pong");
    return 0;
  }
  // The client's wait began when its command arrived, so the wait for an earlier one is part of the command's time.
  int64_t arrived = apksim_mono_nanos() / 1000000LL;
  while (pthread_mutex_trylock(&c->cmd_lock) != 0) {
    if (apksim_mono_nanos() / 1000000LL - arrived >= SIM_QUEUE_MS) {
      if (strcmp(argv[0], "quit") == 0) return handle_command_locked(c, raw_line, argc, argv, reply_buf, reply_cap, heap_reply);
      snprintf(reply_buf, reply_cap, "error: busy: an earlier control command is still running");
      return 0;
    }
    usleep(2000);
  }
  sim_pool_limit_calls(SIM_CONTROL_MS - (int)(apksim_mono_nanos() / 1000000LL - arrived));
  int rc = handle_command_locked(c, raw_line, argc, argv, reply_buf, reply_cap, heap_reply);
  sim_pool_limit_calls(0);
  pthread_mutex_unlock(&c->cmd_lock);
  return rc;
}

const char *sim_controls_exit_reason(const ApksimSimControls *ctrl) {
  return ctrl ? ctrl->exit_reason : "quit command";
}

void sim_controls_stop_logcat(ApksimSimControls *ctrl) {
  if (ctrl) logcat_stop(ctrl);
}

void sim_controls_destroy(ApksimSimControls *ctrl) {
  if (!ctrl) return;
  logcat_stop(ctrl);
  char err[640] = {0};
  (void)unlock_device(ctrl, err, sizeof(err));  // the next run gets this simulator
  pthread_mutex_destroy(&ctrl->logcat_lock);
  pthread_mutex_destroy(&ctrl->cmd_lock);
  free(ctrl);
}
