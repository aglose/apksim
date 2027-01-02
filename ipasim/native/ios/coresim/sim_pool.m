// Headless warm CoreSimulator pool manager under <STATE>/ios/pool.
// Uses explicit posix_spawn argv arrays (zero shell) and dynamically loads
// CoreSimulator.framework via dlopen when available.
#import "sim_pool.h"
#import "sim_diet.h"
#import "sim_install.h"
#import "ios_archive.h"
#import "ios_protocol.h"

#import <Foundation/Foundation.h>

#include <crt_externs.h>
#include <ctype.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <limits.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

// How long a run waits for a locked simulator before it creates another: a run that is just quitting
// frees its warm one within this, and a new one costs a cold boot.
#define APKSIM_POOL_WAIT_MS 5000

// Minimal ObjC protocol mirrors for private CoreSimulator classes loaded via dlopen.
@protocol ApksimSimServiceContextProto <NSObject>
@optional
+ (id)sharedServiceContextForDeveloperDir:(NSString *)dir error:(NSError **)error;
- (id)deviceSetWithPath:(NSString *)path error:(NSError **)error;
@end

@protocol ApksimSimDeviceSetProto <NSObject>
@optional
- (NSDictionary *)devicesByUDID;
@end

struct ApksimSimPool {
  char pool_dir[PATH_MAX];   // CoreSimulator device set directory passed to `simctl --set`
  char lock_dir[PATH_MAX];   // persistent device state and shim port files
  char shared_dir[PATH_MAX]; // per-user exclusion across checkouts
  char udid[128];
  char device_name[128];
  char requested_name[128];  // the name asked for, such as "iphone-se", when a device type has it
  char device_type_id[256];
  char runtime_id[256];
  char runtime_name[128];
  char runtime_root[PATH_MAX];
  char net_proxy[256];
  char ca_cert_path[PATH_MAX];
  char timezone[64];
  char shim_port_file[PATH_MAX];
  char container[PATH_MAX];  // of the installed app, once simctl has said it
  _Atomic int app_pid;
  bool offline;
  bool preserve_profile;     // external UDID without explicit profile/keep: do not touch daemon overrides
  bool created;    // by this run, so no app of an earlier run is in it
  int shared_fd;   // held too when the state file is in a checkout-specific directory
  int lock_fd;     // flock held on run-<udid>.lock for as long as this run uses the simulator
  unsigned state;  // APKSIM_SIM_* bits, mirrored in the lock file

  void *cs_dl;
  CFTypeRef sim_device_cf;  // Retained SimDevice reference (if CoreSimulator loaded)
};

static void pool_err(char *buf, size_t cap, const char *fmt, ...) __attribute__((format(printf, 3, 4)));
static void pool_err(char *buf, size_t cap, const char *fmt, ...) {
  if (!buf || cap == 0) return;
  va_list ap;
  va_start(ap, fmt);
  vsnprintf(buf, cap, fmt, ap);
  va_end(ap);
}

static int mkdir_p_pool(const char *path, mode_t mode) {
  char tmp[PATH_MAX];
  size_t len = strlen(path);
  if (len == 0 || len >= sizeof(tmp)) return -1;
  memcpy(tmp, path, len + 1);
  for (char *p = tmp + 1; *p; p++) {
    if (*p == '/') {
      *p = '\0';
      if (mkdir(tmp, mode) != 0 && errno != EEXIST) return -1;
      *p = '/';
    }
  }
  if (mkdir(tmp, mode) != 0 && errno != EEXIST) return -1;
  return 0;
}

// A control command's time, and how the last simctl call failed: of the thread that runs the command. The capture thread
// makes simctl calls at the same time.
static _Thread_local int64_t t_deadline_ms;
static _Thread_local char t_last_why[512];

void sim_pool_limit_calls(int ms) { t_deadline_ms = ms > 0 ? apksim_mono_nanos() / 1000000LL + ms : 0; }

int sim_pool_time_left(int limit_ms) {
  if (t_deadline_ms == 0) return limit_ms;
  int64_t left = t_deadline_ms - apksim_mono_nanos() / 1000000LL;
  if (left < 1) left = 1;  // 0 would be no limit
  return left < limit_ms ? (int)left : limit_ms;
}

const char *sim_pool_last_why(void) { return t_last_why; }

// As sim_pool_simctl. When the result is not 0, why says how simctl ended and what it said, also before a timeout.
static int simctl_why(const ApksimSimPool *pool, const char *const *args, int timeout_ms, char **out_text,
                      ApksimSpawnEnd *end, char *why, size_t why_cap) {
  memset(end, 0, sizeof(*end));
  end->spawn_errno = ENOMEM;
  size_t extra = 0;
  while (args[extra] != NULL) extra++;

  const char **argv = (const char **)calloc(extra + 5, sizeof(char *));
  if (!argv) return -1;
  argv[0] = "/usr/bin/xcrun";
  argv[1] = "simctl";
  argv[2] = "--set";
  argv[3] = pool->pool_dir;
  for (size_t i = 0; i < extra; i++) argv[4 + i] = args[i];
  argv[4 + extra] = NULL;

  char *out = NULL;
  int rc = apksim_spawn_run(argv, NULL, NULL, sim_pool_time_left(timeout_ms), true, &out, NULL, end);
  free(argv);
  if (rc != 0) apksim_spawn_describe(end, out, t_last_why, sizeof(t_last_why));
  else snprintf(t_last_why, sizeof(t_last_why), "simctl reported success");
  if (rc != 0 && why) apksim_spawn_describe(end, out, why, why_cap);
  if (out_text) {
    *out_text = out;
  } else {
    free(out);
  }
  return rc;
}

int sim_pool_simctl(const ApksimSimPool *pool,
                    const char *const *args,
                    int timeout_ms,
                    char **out_text) {
  if (out_text) *out_text = NULL;
  if (!pool || !args) return -1;
  ApksimSpawnEnd end;
  int rc = simctl_why(pool, args, timeout_ms, out_text, &end, NULL, 0);
  if (end.timeout_ms > 0 && out_text) {  // callers take what there is for a whole answer
    free(*out_text);
    *out_text = NULL;
  }
  return rc;
}

int sim_pool_simctl_why(const ApksimSimPool *pool,
                        const char *const *args,
                        int timeout_ms,
                        char **out_text,
                        char *why,
                        size_t why_cap) {
  ApksimSpawnEnd end;
  return simctl_why(pool, args, timeout_ms, out_text, &end, why, why_cap);
}

// What sim_install.c needs from outside.
static SimAnswer install_simctl(void *ctx, const char *const *args, int timeout_ms, char *why, size_t why_cap) {
  ApksimSpawnEnd end;
  int rc = simctl_why((const ApksimSimPool *)ctx, args, timeout_ms, NULL, &end, why, why_cap);
  if (rc == 0) return SIM_ANSWER_OK;
  return (end.timeout_ms > 0 || end.signal != 0) ? SIM_ANSWER_NONE : SIM_ANSWER_REFUSED;
}
static void install_pause_ms(void *ctx, int ms) {
  (void)ctx;
  usleep((useconds_t)ms * 1000u);
}
static int64_t install_now_ms(void *ctx) {
  (void)ctx;
  return apksim_mono_nanos() / 1000000LL;
}
static void install_log(void *ctx, const char *line) {
  (void)ctx;
  fprintf(stderr, "[apksim] coresim: %s\n", line);
  fflush(stderr);
}
static SimInstallHost install_host(ApksimSimPool *pool) {
  SimInstallHost host = {install_simctl, install_pause_ms, install_now_ms, install_log, pool};
  return host;
}

// The last non-blank line of a simctl reply, trimmed in place: stderr is merged into the output, so
// a warning can come before the answer.
static char *last_line(char *text) {
  size_t l = strlen(text);
  while (l > 0 && isspace((unsigned char)text[l - 1])) text[--l] = '\0';
  char *nl = strrchr(text, '\n');
  char *p = nl ? nl + 1 : text;
  while (*p && isspace((unsigned char)*p)) p++;
  return p;
}

static NSDictionary *parse_json_dict(const char *text) {
  if (!text || !text[0]) return nil;
  // Find first '{' in case xcrun printed a warning preamble.
  const char *brace = strchr(text, '{');
  const char *end = strrchr(text, '}');
  if (!brace || !end || end < brace) return nil;
  NSData *data = [NSData dataWithBytes:brace length:(size_t)(end - brace) + 1];
  id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
  return [obj isKindOfClass:[NSDictionary class]] ? (NSDictionary *)obj : nil;
}

static NSString *canonical_device_query(const char *requested) {
  if (!requested || !requested[0]) return @"iPhone";
  NSString *s = [[NSString stringWithUTF8String:requested]
      stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
  NSString *low = [s lowercaseString];
  if ([low isEqualToString:@"phone"] || [low isEqualToString:@"iphone"]) return @"iPhone";
  if ([low isEqualToString:@"tablet"] || [low isEqualToString:@"ipad"]) return @"iPad";
  return s;
}

static int device_model_rank(NSString *low) {
  if ([low hasPrefix:@"iphone "]) {
    const char *p = [low UTF8String] + 7;
    if (isdigit((unsigned char)*p)) {
      int gen = (int)strtol(p, NULL, 10);
      int bonus = 2;
      if ([low containsString:@"pro max"] || [low containsString:@"plus"] || [low containsString:@"mini"]) {
        bonus = 1;
      } else if ([low containsString:@"pro"]) {
        bonus = 3;
      } else if (![[low substringFromIndex:7] containsString:@"e"]) {
        bonus = 4;  // Prefer standard non-Max iPhone model of the latest generation.
      }
      return gen * 10 + bonus;
    }
    return [low containsString:@"se"] ? 1 : 5;
  }
  if ([low hasPrefix:@"ipad"]) {
    // Prefer newer Apple Silicon M-series or higher generation iPads.
    const char *s = [low UTF8String];
    const char *m = strstr(s, "(m");
    if (m && isdigit((unsigned char)m[2])) {
      return 1000 + (int)strtol(m + 2, NULL, 10) * 10;
    }
    const char *a = strstr(s, "(a");
    if (a && isdigit((unsigned char)a[2])) {
      return 500 + (int)strtol(a + 2, NULL, 10) * 10;
    }
    // Extract "(Nth generation)"
    for (const char *q = s; *q; q++) {
      if (*q == '(' && isdigit((unsigned char)q[1])) {
        int gen = (int)strtol(q + 1, NULL, 10);
        if (strstr(q, "generation")) return 100 + gen * 10;
      }
    }
    return 10;
  }
  return 0;
}

static NSArray<NSString *> *words_of(NSString *low) {
  NSCharacterSet *between = [[NSCharacterSet alphanumericCharacterSet] invertedSet];
  NSMutableArray<NSString *> *words = [NSMutableArray array];
  for (NSString *word in [low componentsSeparatedByCharactersInSet:between]) {
    if (word.length > 0) [words addObject:word];
  }
  return words;
}

// Whether the device type's name has every word of the query: "iphone-pro" is an "iPhone 17 Pro".
static bool name_has_words(NSString *low, NSString *query_low) {
  NSArray<NSString *> *have = words_of(low);
  NSArray<NSString *> *want = words_of(query_low);
  for (NSString *word in want) {
    if (![have containsObject:word]) return false;
  }
  return want.count > 0;
}

static bool pick_runtime_and_devicetype(ApksimSimPool *pool, const char *requested_device,
                                        char *err_buf, size_t err_cap) {
  @autoreleasepool {
    // 1. Query available iOS runtimes.
    const char *rt_args[] = {"list", "-j", "runtimes", NULL};
    char *rt_out = NULL;
    ApksimSpawnEnd end;
    char why[384] = "its answer has no list";
    int rc = simctl_why(pool, rt_args, SIM_LIST_MS, &rt_out, &end, why, sizeof(why));
    NSDictionary *rt_json = (rc == 0) ? parse_json_dict(rt_out) : nil;
    free(rt_out);
    if (!rt_json) {
      pool_err(err_buf, err_cap, "xcrun simctl list runtimes failed (is Xcode installed?): %s", why);
      return false;
    }

    NSArray *runtimes = rt_json[@"runtimes"];
    NSDictionary *best_rt = nil;
    NSString *best_ver = @"";
    if ([runtimes isKindOfClass:[NSArray class]]) {
      for (id item in runtimes) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *rt = (NSDictionary *)item;
        NSNumber *avail = rt[@"isAvailable"];
        if (avail && ![avail boolValue]) continue;
        NSString *ident = rt[@"identifier"];
        if (![ident isKindOfClass:[NSString class]]) continue;
        if (![ident containsString:@"SimRuntime.iOS-"]) continue;
        NSString *ver = [rt[@"version"] isKindOfClass:[NSString class]] ? rt[@"version"] : @"0";
        if (!best_rt || [ver compare:best_ver options:NSNumericSearch] == NSOrderedDescending) {
          best_rt = rt;
          best_ver = ver;
        }
      }
    }
    if (!best_rt) {
      pool_err(err_buf, err_cap, "no available iOS Simulator runtime found (install via Xcode > Settings > Components)");
      return false;
    }

    NSString *rt_id = best_rt[@"identifier"];
    NSString *rt_name = [best_rt[@"name"] isKindOfClass:[NSString class]] ? best_rt[@"name"] : rt_id;
    snprintf(pool->runtime_id, sizeof(pool->runtime_id), "%s", [rt_id UTF8String]);
    snprintf(pool->runtime_name, sizeof(pool->runtime_name), "%s", [rt_name UTF8String]);
    NSString *rt_root = [best_rt[@"runtimeRoot"] isKindOfClass:[NSString class]] ? best_rt[@"runtimeRoot"] : @"";
    snprintf(pool->runtime_root, sizeof(pool->runtime_root), "%s", [rt_root UTF8String]);

    // 2. Prefer device types explicitly supported by the selected runtime.
    //    Fall back to `simctl list devicetypes` only if the runtime omits supportedDeviceTypes.
    NSArray *dts = [best_rt[@"supportedDeviceTypes"] isKindOfClass:[NSArray class]]
                       ? (NSArray *)best_rt[@"supportedDeviceTypes"]
                       : nil;
    if (!dts || [dts count] == 0) {
      const char *dt_args[] = {"list", "-j", "devicetypes", NULL};
      char *dt_out = NULL;
      snprintf(why, sizeof(why), "its answer has no list");
      rc = simctl_why(pool, dt_args, SIM_LIST_MS, &dt_out, &end, why, sizeof(why));
      NSDictionary *dt_json = (rc == 0) ? parse_json_dict(dt_out) : nil;
      free(dt_out);
      if (!dt_json) {
        pool_err(err_buf, err_cap, "xcrun simctl list devicetypes failed: %s", why);
        return false;
      }
      dts = dt_json[@"devicetypes"];
    }

    NSString *query = canonical_device_query(requested_device);
    NSString *query_low = [query lowercaseString];
    NSString *query_spaced = [query_low stringByReplacingOccurrencesOfString:@"-" withString:@" "];
    bool want_ipad = [query_low containsString:@"ipad"];

    NSDictionary *exact = nil;
    NSDictionary *matched = nil;
    int matched_rank = -1;
    NSDictionary *fallback = nil;
    int fallback_rank = -1;
    if ([dts isKindOfClass:[NSArray class]]) {
      for (id item in dts) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *dt = (NSDictionary *)item;
        NSString *name = dt[@"name"];
        NSString *ident = dt[@"identifier"];
        if (![name isKindOfClass:[NSString class]] || ![ident isKindOfClass:[NSString class]]) continue;
        NSString *low = [name lowercaseString];
        int rank = device_model_rank(low);

        if ([low isEqualToString:query_low] || [low isEqualToString:query_spaced] ||
            [[ident lowercaseString] isEqualToString:query_low]) {
          exact = dt;
          break;
        }
        if (name_has_words(low, query_low) && rank > matched_rank) {
          matched = dt;
          matched_rank = rank;
        }
        if (want_ipad && [low hasPrefix:@"ipad"] && rank > fallback_rank) {
          fallback = dt;
          fallback_rank = rank;
        } else if (!want_ipad && [low hasPrefix:@"iphone"] && ![low containsString:@"se"] && rank > fallback_rank) {
          fallback = dt;
          fallback_rank = rank;
        }
      }
    }
    NSDictionary *chosen = exact ? exact : (matched ? matched : fallback);
    if (!chosen) {
      pool_err(err_buf, err_cap, "no matching CoreSimulator device type for '%s'",
               requested_device ? requested_device : "iPhone");
      return false;
    }

    snprintf(pool->device_type_id, sizeof(pool->device_type_id), "%s",
             [(NSString *)chosen[@"identifier"] UTF8String]);
    snprintf(pool->device_name, sizeof(pool->device_name), "%s",
             [(NSString *)chosen[@"name"] UTF8String]);
    // The names of Android devices come here too, so a name no device type has is a warning.
    if (exact || matched) {
      snprintf(pool->requested_name, sizeof(pool->requested_name), "%s", requested_device ? requested_device : "");
    } else {
      fprintf(stderr, "[apksim] warning: no simulator device type is called '%s': using %s\n",
              requested_device ? requested_device : "iPhone", pool->device_name);
      fflush(stderr);
    }
    return true;
  }
}

bool sim_pool_state(const ApksimSimPool *pool, unsigned flag) {
  return pool && (pool->state & flag) != 0;
}

void sim_pool_set_state(ApksimSimPool *pool, unsigned flag, bool on) {
  if (!pool || pool->lock_fd < 0) return;
  unsigned next = on ? (pool->state | flag) : (pool->state & ~flag);
  if (next == pool->state) return;
  pool->state = next;
  char buf[16];
  int n = snprintf(buf, sizeof(buf), "%u\n", next);
  // All checkouts consult the per-user lock first. Mirror changes locally too
  // for older runners and when macOS cleans its temporary directory.
  int files[] = {pool->shared_fd, pool->lock_fd};
  for (int i = 0; i < 2; ++i) {
    int fd = files[i];
    if (fd < 0 || (ftruncate(fd, 0) == 0 && pwrite(fd, buf, (size_t)n, 0) == n)) continue;
    fprintf(stderr, "[apksim] coresim: cannot record simulator state: %s\n", strerror(errno));
    fflush(stderr);
  }
}

// Claims a simulator for this process without waiting. The kernel drops the lock with the process, so
// a crashed run leaves nothing to clean up; close-on-exec keeps simctl children from holding it.
// False with *busy when another run has it, false without when the lock file cannot be used at all.
static int claim_lock(const char *dir, const char *udid, bool *busy, char *err_buf, size_t err_cap) {
  *busy = false;
  char path[PATH_MAX];
  int n = snprintf(path, sizeof(path), "%s/run-%s.lock", dir, udid);
  int fd = (n > 0 && (size_t)n < sizeof(path)) ? open(path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0600) : -1;
  if (fd < 0 || flock(fd, LOCK_EX | LOCK_NB) != 0) {
    *busy = (fd >= 0 && errno == EWOULDBLOCK);
    if (!*busy) pool_err(err_buf, err_cap, "cannot lock simulator %s in %s: %s", udid, dir, strerror(errno));
    if (fd >= 0) close(fd);
    return -1;
  }
  return fd;
}

static bool lock_device(ApksimSimPool *pool, const char *udid, bool *busy, char *err_buf, size_t err_cap) {
  int fd = claim_lock(pool->lock_dir, udid, busy, err_buf, err_cap);
  if (fd < 0) return false;
  // An explicit device set can name a different checkout's pool.
  if (strcmp(pool->lock_dir, pool->shared_dir)) {
    pool->shared_fd = claim_lock(pool->shared_dir, udid, busy, err_buf, err_cap);
    if (pool->shared_fd < 0) {
      close(fd);
      return false;
    }
  }
  char buf[16] = {0};
  // A pre-existing checkout may only have the local state. Seed the shared
  // file even when this launch makes no changes (including an all-zero state).
  bool seed = pool->shared_fd >= 0 && pread(pool->shared_fd, buf, sizeof(buf) - 1, 0) == 0;
  if (pool->shared_fd < 0 || seed) (void)pread(fd, buf, sizeof(buf) - 1, 0);
  pool->state = (unsigned)strtoul(buf, NULL, 10);
  if (seed && buf[0] && pwrite(pool->shared_fd, buf, strlen(buf), 0) != (ssize_t)strlen(buf)) {
    fprintf(stderr, "[apksim] coresim: cannot share simulator state: %s\n", strerror(errno));
  }
  pool->lock_fd = fd;
  snprintf(pool->udid, sizeof(pool->udid), "%s", udid);
  return true;
}

unsigned sim_pool_kept(const ApksimSimPool *pool) { return pool ? pool->state >> SIM_KEPT_SHIFT & ((1u << SIM_KEPT_BITS) - 1) : 0; }

static void shut_down(const ApksimSimPool *pool) {
  const char *args[] = {"shutdown", pool->udid, NULL};
  char *out = NULL;
  (void)sim_pool_simctl(pool, args, SIM_SHUTDOWN_MS, &out);
  free(out);
}

static bool start_boot(ApksimSimPool *pool, bool write_overrides, bool diet, unsigned kept, char *err_buf, size_t err_cap) {
  if (write_overrides && !sim_diet_write_overrides(pool->udid, diet, kept)) {
    fprintf(stderr, "[apksim] warning: coresim: cannot write the simulator's list of disabled services: %s\n", strerror(errno));
    fflush(stderr);
  }
  // Boot headlessly (never launches Simulator.app). A killed run can leave the simulator still on
  // its way up or down, and `boot` refuses both.
  for (int tries = 0;; tries++) {
    const char *boot_args[] = {"boot", pool->udid, NULL};
    char *boot_out = NULL;
    ApksimSpawnEnd end;
    char why[384] = "";
    int rc = simctl_why(pool, boot_args, SIM_BOOT_MS, &boot_out, &end, why, sizeof(why));
    const char *state = boot_out ? strstr(boot_out, "current state: ") : NULL;
    state = state ? state + strlen("current state: ") : "";
    if (rc == 0 || strncmp(state, "Boot", 4) == 0) {  // Booted, Booting
      free(boot_out);
      break;
    }
    bool going_down = strncmp(state, "Shutting Down", 13) == 0;
    if (!going_down || tries >= 30) {
      pool_err(err_buf, err_cap, "simctl boot %s failed: %s", pool->udid, why);
      free(boot_out);
      return false;
    }
    free(boot_out);
    sleep(1);
  }
  return true;
}

// Waits for simulator services to finish booting: the first boot of a new simulator takes minutes on a slow machine.
static bool wait_booted(const ApksimSimPool *pool, int limit_ms, char *why, size_t why_cap) {
  const char *args[] = {"bootstatus", pool->udid, "-b", NULL};
  ApksimSpawnEnd end;
  return simctl_why(pool, args, limit_ms, NULL, &end, why, why_cap) == 0;
}

static bool boot_device(ApksimSimPool *pool, bool booted, bool full_profile, unsigned keep, char *err_buf, size_t err_cap) {
  // A service that is off comes back with a boot. What an earlier run kept stays: two apps in turn would cost a boot each.
  bool was_slim = sim_pool_state(pool, APKSIM_SIM_DIET);
  unsigned kept = was_slim ? sim_pool_kept(pool) : 0;
  if (booted && was_slim && (full_profile || (keep & ~kept))) {
    char names[320];
    fprintf(stderr, "[apksim] coresim: restarting the simulator: %s%s off since an earlier run\n",
            full_profile ? "background services are" : sim_diet_names(keep & ~kept, names, sizeof(names)), full_profile ? "" : " was");
    fflush(stderr);
    shut_down(pool);
    booted = false;
  }
  if (!booted) sim_pool_set_state(pool, APKSIM_SIM_READY | APKSIM_SIM_DIET_DONE, false);
  if (!full_profile) sim_pool_set_state(pool, APKSIM_SIM_DIET | (keep | kept) << SIM_KEPT_SHIFT, true);
  if (booted && sim_pool_state(pool, APKSIM_SIM_READY)) return true;

  bool slim_boot = !full_profile && !sim_pool_state(pool, APKSIM_SIM_FULL_BOOT);
  if (!booted) {
    if (!start_boot(pool, true, slim_boot, keep | kept, err_buf, err_cap)) return false;
  }
  char why[384] = "";
  bool up = wait_booted(pool, slim_boot ? SIM_SLIM_BOOTSTATUS_MS : SIM_BOOTSTATUS_MS, why, sizeof(why));
  if (!up && slim_boot) {
    // A runtime in which one of the services is needed to boot hangs for ever. Its simulators start all of them from now on.
    fprintf(stderr, "[apksim] warning: coresim: the simulator did not boot without its background services (%s): "
                    "booting it again with them, to stop them afterwards\n", why);
    fflush(stderr);
    sim_pool_set_state(pool, APKSIM_SIM_FULL_BOOT, true);
    shut_down(pool);
    if (!start_boot(pool, true, false, 0, err_buf, err_cap)) return false;
    up = wait_booted(pool, SIM_BOOTSTATUS_MS, why, sizeof(why));
  }
  if (!up) {
    pool_err(err_buf, err_cap, "simulator %s failed to reach booted state: %s", pool->udid, why);
    return false;
  }
  SimInstallHost host = install_host(pool);
  if (!sim_install_wait_ready(&host, pool->udid)) return true;  // the install tells; the next run asks again
  if (full_profile && was_slim) {
    int off = sim_diet_still_disabled(pool);
    if (off == 0) {
      sim_pool_set_state(pool, APKSIM_SIM_DIET | ((1u << SIM_KEPT_BITS) - 1) << SIM_KEPT_SHIFT, false);
    } else {  // the next full run tries again
      fprintf(stderr, off > 0 ? "[apksim] warning: coresim: %d background services are still off after the restart\n"
                              : "[apksim] warning: coresim: the simulator does not say whether its background services are back\n", off);
      fflush(stderr);
    }
  }
  sim_pool_set_state(pool, APKSIM_SIM_READY, true);
  return true;
}

// Locks the first matching simulator no other run holds, booted ones first. True with lock_fd still
// -1 when there is none; *any_busy then says that some exist but are in use.
static bool lock_pooled_device(ApksimSimPool *pool, bool *booted, bool *any_busy, char *err_buf, size_t err_cap) {
  @autoreleasepool {
    *any_busy = false;
    const char *list_args[] = {"list", "-j", "devices", NULL};
    char *out = NULL;
    ApksimSpawnEnd end;
    char why[384] = "its answer has no list";
    int rc = simctl_why(pool, list_args, SIM_LIST_MS, &out, &end, why, sizeof(why));
    NSDictionary *json = (rc == 0) ? parse_json_dict(out) : nil;
    free(out);
    if (![json[@"devices"] isKindOfClass:[NSDictionary class]]) {
      pool_err(err_buf, err_cap, "xcrun simctl list devices failed: %s", why);
      return false;
    }

    NSString *want_rt = [NSString stringWithUTF8String:pool->runtime_id];
    NSString *want_dt = [NSString stringWithUTF8String:pool->device_type_id];
    NSString *want_name = [NSString stringWithFormat:@"apksim-%s", pool->device_name];
    NSArray *devs = json[@"devices"][want_rt];
    if (![devs isKindOfClass:[NSArray class]]) return true;

    for (int pass = 0; pass < 2; pass++) {
      for (id item in devs) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = (NSDictionary *)item;
        NSNumber *avail = d[@"isAvailable"];
        if (avail && ![avail boolValue]) continue;
        NSString *dt = d[@"deviceTypeIdentifier"];
        NSString *name = d[@"name"];
        NSString *udid = d[@"udid"];
        NSString *state = d[@"state"];
        if (![udid isKindOfClass:[NSString class]]) continue;
        bool matches = ([dt isKindOfClass:[NSString class]] && [dt isEqualToString:want_dt]) ||
                       ([name isKindOfClass:[NSString class]] && [name isEqualToString:want_name]);
        if (!matches) continue;
        bool is_booted = [state isKindOfClass:[NSString class]] && [state isEqualToString:@"Booted"];
        if (is_booted != (pass == 0)) continue;
        bool busy = false;
        if (lock_device(pool, [udid UTF8String], &busy, err_buf, err_cap)) {
          *booted = is_booted;
          return true;
        }
        if (!busy) return false;
        *any_busy = true;
      }
    }
    return true;
  }
}

static bool find_or_create_pooled_device(ApksimSimPool *pool, bool full_profile, unsigned keep, char *err_buf, size_t err_cap) {
  @autoreleasepool {
    bool booted = false;
    int64_t give_up = apksim_mono_nanos() + APKSIM_POOL_WAIT_MS * 1000000LL;
    while (pool->lock_fd < 0) {
      bool any_busy = false;
      if (!lock_pooled_device(pool, &booted, &any_busy, err_buf, err_cap)) return false;
      if (pool->lock_fd >= 0) break;
      if (any_busy && apksim_mono_nanos() < give_up) {
        usleep(250000);
        continue;
      }

      NSString *name = [NSString stringWithFormat:@"apksim-%s", pool->device_name];
      const char *create_args[] = {
          "create", [name UTF8String], pool->device_type_id, pool->runtime_id, NULL};
      char *create_out = NULL;
      ApksimSpawnEnd end;
      char why[384] = "its answer has no device id";
      int rc = simctl_why(pool, create_args, SIM_CREATE_MS, &create_out, &end, why, sizeof(why));
      char *udid = create_out ? last_line(create_out) : NULL;
      if (rc != 0 || !udid || ![[NSUUID alloc] initWithUUIDString:[NSString stringWithUTF8String:udid] ?: @""]) {
        pool_err(err_buf, err_cap, "simctl create failed: %s", why);
        free(create_out);
        return false;
      }
      // Another run can list and lock the new one first: then look again.
      bool busy = false;
      bool locked = lock_device(pool, udid, &busy, err_buf, err_cap);
      free(create_out);
      if (!locked && !busy) return false;
      pool->created = locked;
    }
    return boot_device(pool, booted, full_profile, keep, err_buf, err_cap);
  }
}

static void attach_coresim_device(ApksimSimPool *pool) {
  @autoreleasepool {
    const char *paths[] = {
        "/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator",
        "/Applications/Xcode.app/Contents/Developer/Library/PrivateFrameworks/CoreSimulator.framework/CoreSimulator",
        NULL};
    for (int i = 0; paths[i]; i++) {
      pool->cs_dl = dlopen(paths[i], RTLD_LAZY | RTLD_GLOBAL);
      if (pool->cs_dl) break;
    }
    if (!pool->cs_dl) return;

    Class ctx_cls = NSClassFromString(@"SimServiceContext");
    if (!ctx_cls || ![ctx_cls respondsToSelector:@selector(sharedServiceContextForDeveloperDir:error:)]) {
      return;
    }

    // Resolve active developer directory via xcode-select -p (no shell).
    const char *xs_argv[] = {"/usr/bin/xcode-select", "-p", NULL};
    char *dev_dir_raw = NULL;
    NSString *dev_dir = @"/Applications/Xcode.app/Contents/Developer";
    if (apksim_spawn_exec(xs_argv, NULL, NULL, SIM_XCODE_MS, false, &dev_dir_raw, NULL) == 0 && dev_dir_raw) {
      char *p = dev_dir_raw;
      while (*p && isspace((unsigned char)*p)) p++;
      size_t l = strlen(p);
      while (l > 0 && isspace((unsigned char)p[l - 1])) p[--l] = '\0';
      if (l > 0) dev_dir = [NSString stringWithUTF8String:p];
    }
    free(dev_dir_raw);

    NSError *err = nil;
    id<ApksimSimServiceContextProto> ctx = [(id)ctx_cls sharedServiceContextForDeveloperDir:dev_dir error:&err];
    if (!ctx || ![ctx respondsToSelector:@selector(deviceSetWithPath:error:)]) return;

    NSString *set_path = [NSString stringWithUTF8String:pool->pool_dir];
    id<ApksimSimDeviceSetProto> dev_set = [ctx deviceSetWithPath:set_path error:&err];
    if (!dev_set || ![dev_set respondsToSelector:@selector(devicesByUDID)]) return;

    NSDictionary *by_udid = [dev_set devicesByUDID];
    NSUUID *uuid = [[NSUUID alloc] initWithUUIDString:[NSString stringWithUTF8String:pool->udid]];
    id dev = uuid ? by_udid[uuid] : nil;
    if (!dev) dev = by_udid[[NSString stringWithUTF8String:pool->udid]];
    if (dev) {
      pool->sim_device_cf = CFBridgingRetain(dev);
    }
  }
}

static bool acquire_existing_device(ApksimSimPool *pool,
                                    const char *want_udid,
                                    bool full_profile,
                                    unsigned keep,
                                    bool preserve_profile,
                                    char *err_buf,
                                    size_t err_cap) {
  @autoreleasepool {
    const char *list_args[] = {"list", "-j", "devices", NULL};
    char *out = NULL;
    ApksimSpawnEnd end;
    char why[384] = "its answer has no list";
    int rc = simctl_why(pool, list_args, SIM_LIST_MS, &out, &end, why, sizeof(why));
    NSDictionary *json = (rc == 0) ? parse_json_dict(out) : nil;
    free(out);
    NSDictionary *by_rt = [json[@"devices"] isKindOfClass:[NSDictionary class]] ? json[@"devices"] : nil;
    if (!by_rt) {
      pool_err(err_buf, err_cap, "xcrun simctl list devices failed for %s: %s", pool->pool_dir, why);
      return false;
    }

    NSString *target = [NSString stringWithUTF8String:want_udid];
    NSString *found_udid = nil;
    NSString *found_rt = nil;
    NSString *found_name = nil;
    NSString *found_dt = nil;
    bool booted = false;

    for (NSString *rt_key in by_rt) {
      NSArray *devs = by_rt[rt_key];
      if (![devs isKindOfClass:[NSArray class]]) continue;
      for (id item in devs) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *d = (NSDictionary *)item;
        NSString *u = d[@"udid"];
        if (![u isKindOfClass:[NSString class]]) continue;
        if ([u caseInsensitiveCompare:target] != NSOrderedSame) continue;
        NSNumber *avail = d[@"isAvailable"];
        if (avail && ![avail boolValue]) {
          pool_err(err_buf, err_cap, "simulator %s in %s is unavailable (%s)",
                   want_udid, pool->pool_dir,
                   [d[@"availabilityError"] isKindOfClass:[NSString class]]
                       ? [(NSString *)d[@"availabilityError"] UTF8String] : "unavailable");
          return false;
        }
        found_udid = u;
        found_rt = rt_key;
        found_name = [d[@"name"] isKindOfClass:[NSString class]] ? d[@"name"] : @"iPhone";
        found_dt = [d[@"deviceTypeIdentifier"] isKindOfClass:[NSString class]] ? d[@"deviceTypeIdentifier"] : @"";
        NSString *st = d[@"state"];
        booted = [st isKindOfClass:[NSString class]] && [st isEqualToString:@"Booted"];
        break;
      }
      if (found_udid) break;
    }

    if (!found_udid) {
      pool_err(err_buf, err_cap, "simulator UDID %s not found in device set %s", want_udid, pool->pool_dir);
      return false;
    }

    snprintf(pool->device_name, sizeof(pool->device_name), "%s", [found_name UTF8String]);
    snprintf(pool->device_type_id, sizeof(pool->device_type_id), "%s", [found_dt UTF8String]);
    snprintf(pool->runtime_id, sizeof(pool->runtime_id), "%s", [found_rt UTF8String]);
    snprintf(pool->runtime_name, sizeof(pool->runtime_name), "%s", [found_rt UTF8String]);

    // Resolve runtime display name and runtimeRoot if available.
    const char *rt_args[] = {"list", "-j", "runtimes", NULL};
    char *rt_out = NULL;
    if (sim_pool_simctl(pool, rt_args, SIM_LIST_MS, &rt_out) == 0 && rt_out) {
      NSDictionary *rt_json = parse_json_dict(rt_out);
      NSArray *rts = [rt_json[@"runtimes"] isKindOfClass:[NSArray class]] ? rt_json[@"runtimes"] : nil;
      for (id item in rts) {
        if (![item isKindOfClass:[NSDictionary class]]) continue;
        NSDictionary *r = (NSDictionary *)item;
        if ([r[@"identifier"] isKindOfClass:[NSString class]] && [(NSString *)r[@"identifier"] isEqualToString:found_rt]) {
          if ([r[@"name"] isKindOfClass:[NSString class]]) {
            snprintf(pool->runtime_name, sizeof(pool->runtime_name), "%s", [(NSString *)r[@"name"] UTF8String]);
          }
          if ([r[@"runtimeRoot"] isKindOfClass:[NSString class]]) {
            snprintf(pool->runtime_root, sizeof(pool->runtime_root), "%s", [(NSString *)r[@"runtimeRoot"] UTF8String]);
          }
          break;
        }
      }
    }
    free(rt_out);

    int64_t give_up = apksim_mono_nanos() + APKSIM_POOL_WAIT_MS * 1000000LL;
    while (pool->lock_fd < 0) {
      bool busy = false;
      if (lock_device(pool, [found_udid UTF8String], &busy, err_buf, err_cap)) break;
      if (!busy) return false;
      if (apksim_mono_nanos() >= give_up) {
        pool_err(err_buf, err_cap, "simulator %s is already in use by another apksim instance", [found_udid UTF8String]);
        return false;
      }
      usleep(250000);
    }

    if (!preserve_profile) {
      return boot_device(pool, booted, full_profile, keep, err_buf, err_cap);
    }

    // Preserve the simulator's existing daemon overrides (e.g. a simslim-tuned simulator):
    // boot it as configured without writing disabled.plist or stopping daemons.
    if (!booted) {
      sim_pool_set_state(pool, APKSIM_SIM_READY | APKSIM_SIM_DIET_DONE, false);
      if (sim_pool_state(pool, APKSIM_SIM_FULL_BOOT)) {
        fprintf(stderr, "[apksim] coresim: preserving service overrides after an earlier slim boot failed; "
                        "use --ios-profile full if the simulator cannot boot\n");
      }
      if (!start_boot(pool, false, false, 0, err_buf, err_cap)) return false;
    }
    if (!booted || !sim_pool_state(pool, APKSIM_SIM_READY)) {
      char boot_why[384] = "";
      if (!wait_booted(pool, SIM_BOOTSTATUS_MS, boot_why, sizeof(boot_why))) {
        pool_err(err_buf, err_cap, "simulator %s failed to reach booted state: %s", pool->udid, boot_why);
        return false;
      }
      SimInstallHost host = install_host(pool);
      if (sim_install_wait_ready(&host, pool->udid)) {
        sim_pool_set_state(pool, APKSIM_SIM_READY, true);
      }
    }
    return true;
  }
}

ApksimSimPool *sim_pool_acquire(const ApksimSimPoolConfig *cfg, char *err_buf, size_t err_cap) {
  if (!cfg) return NULL;
  ApksimSimPool *pool = (ApksimSimPool *)calloc(1, sizeof(ApksimSimPool));
  if (!pool) {
    pool_err(err_buf, err_cap, "out of memory");
    return NULL;
  }
  pool->shared_fd = pool->lock_fd = -1;
  pool->offline = cfg->no_network;
  pool->preserve_profile = cfg->preserve_profile;

  const char *state = (cfg->state_dir && cfg->state_dir[0]) ? cfg->state_dir : "/tmp/apksim-state";
  bool has_udid = cfg->udid && cfg->udid[0];
  bool has_set = cfg->device_set && cfg->device_set[0];
  // External UDIDs can be targeted from checkouts with different STATE dirs: share one per-user lock dir
  // so two runs never collide on the same external simulator.
  snprintf(pool->lock_dir, sizeof(pool->lock_dir), "%s/ios/pool", state);
  struct stat local, selected;
  bool own_set = has_set && !stat(pool->lock_dir, &local) && !stat(cfg->device_set, &selected) &&
                 local.st_dev == selected.st_dev && local.st_ino == selected.st_ino;
  char temp[PATH_MAX];
  size_t temp_len = confstr(_CS_DARWIN_USER_TEMP_DIR, temp, sizeof(temp));
  if (!temp_len || temp_len > sizeof(temp) ||
      snprintf(pool->shared_dir, sizeof(pool->shared_dir), "%s/apksim-ios-ext-locks", temp) >= (int)sizeof(pool->shared_dir) ||
      mkdir_p_pool(pool->shared_dir, 0700) != 0) {
    pool_err(err_buf, err_cap, "cannot create per-user simulator locks");
    free(pool);
    return NULL;
  }
  if (has_udid && !own_set) snprintf(pool->lock_dir, sizeof(pool->lock_dir), "%s", pool->shared_dir);
  if (mkdir_p_pool(pool->lock_dir, 0700) != 0) {
    pool_err(err_buf, err_cap, "cannot create CoreSimulator lock dir %s: %s", pool->lock_dir, strerror(errno));
    free(pool);
    return NULL;
  }

  if (has_set) {
    snprintf(pool->pool_dir, sizeof(pool->pool_dir), "%s", cfg->device_set);
    if (!has_udid && mkdir_p_pool(pool->pool_dir, 0700) != 0) {
      pool_err(err_buf, err_cap, "cannot create CoreSimulator device set %s: %s", pool->pool_dir, strerror(errno));
      free(pool);
      return NULL;
    }
  } else if (has_udid) {
    const char *home = getenv("HOME");
    if (!home || !home[0]) {
      pool_err(err_buf, err_cap, "HOME is unset: pass --ios-device-set with --ios-udid");
      free(pool);
      return NULL;
    }
    snprintf(pool->pool_dir, sizeof(pool->pool_dir), "%s/Library/Developer/CoreSimulator/Devices", home);
  } else {
    snprintf(pool->pool_dir, sizeof(pool->pool_dir), "%s", pool->lock_dir);
  }

  bool ok = false;
  if (has_udid) {
    ok = acquire_existing_device(pool, cfg->udid, cfg->full_profile, cfg->keep, cfg->preserve_profile, err_buf, err_cap);
  } else {
    ok = pick_runtime_and_devicetype(pool, cfg->device_name, err_buf, err_cap) &&
         find_or_create_pooled_device(pool, cfg->full_profile, cfg->keep, err_buf, err_cap);
  }
  if (!ok) {
    sim_pool_release(pool, false);
    return NULL;
  }

  attach_coresim_device(pool);

  // An empty proxy also clears the one an earlier run left in the simulator's preferences.
  char net_err[256] = {0};
  if (!sim_pool_configure_network(pool, cfg->net_proxy ? cfg->net_proxy : "", cfg->ca_cert_path,
                                  net_err, sizeof(net_err))) {
    fprintf(stderr, "[apksim] coresim network setup warning: %s\n", net_err);
    fflush(stderr);
  }

  return pool;
}

bool sim_pool_configure_network(ApksimSimPool *pool,
                                const char *net_proxy,
                                const char *ca_cert_path,
                                char *err_buf,
                                size_t err_cap) {
  if (!pool) return false;
  if (net_proxy) {
    snprintf(pool->net_proxy, sizeof(pool->net_proxy), "%s", net_proxy);
  }
  if (ca_cert_path && ca_cert_path[0]) {
    const char *kc_args[] = {"keychain", pool->udid, "add-root-cert", ca_cert_path, NULL};
    ApksimSpawnEnd end;
    char why[384] = "";
    if (simctl_why(pool, kc_args, SIM_KEYCHAIN_MS, NULL, &end, why, sizeof(why)) != 0) {
      pool_err(err_buf, err_cap, "simctl keychain add-root-cert failed: %s", why);
      return false;
    }
    // Only a confirmed certificate goes into the environment of subsequent launches.
    snprintf(pool->ca_cert_path, sizeof(pool->ca_cert_path), "%s", ca_cert_path);
  }

  if (net_proxy && !net_proxy[0] && sim_pool_state(pool, APKSIM_SIM_PROXY)) {
    const char *const keys[] = {"CFNetworkHTTPProxy", "CFNetworkHTTPProxyPort"};
    for (int i = 0; i < 2; i++) {
      const char *d_args[] = {"spawn", pool->udid, "defaults", "delete", "-g", keys[i], NULL};
      char *out = NULL;
      (void)sim_pool_simctl(pool, d_args, SIM_PROXY_MS, &out);
      free(out);
    }
    sim_pool_set_state(pool, APKSIM_SIM_PROXY, false);
  }

  if (net_proxy && net_proxy[0]) {
    // Parse HOST:PORT and write proxy keys into simulator's CFNetwork / GlobalPreferences
    // so both NSURLSession and CFNetwork clients route through StandaloneProxy.
    char host[256] = {0};
    int port = 0;
    const char *colon = strrchr(pool->net_proxy, ':');
    if (colon && colon > pool->net_proxy) {
      size_t hlen = (size_t)(colon - pool->net_proxy);
      if (hlen >= sizeof(host)) hlen = sizeof(host) - 1;
      memcpy(host, pool->net_proxy, hlen);
      host[hlen] = '\0';
      port = atoi(colon + 1);
    }
    if (!host[0] || port <= 0 || port > 65535) {
      pool_err(err_buf, err_cap, "expected HOST:PORT, got %s", net_proxy);
      pool->net_proxy[0] = '\0';
      return false;
    }
    char port_str[16];
    snprintf(port_str, sizeof(port_str), "%d", port);
    sim_pool_set_state(pool, APKSIM_SIM_PROXY, true);
    const char *p_args[] = {
        "spawn", pool->udid, "defaults", "write", "-g", "CFNetworkHTTPProxy", host, NULL};
    char *out = NULL;
    (void)sim_pool_simctl(pool, p_args, SIM_PROXY_MS, &out);
    free(out);
    const char *p2_args[] = {
        "spawn", pool->udid, "defaults", "write", "-g", "CFNetworkHTTPProxyPort", "-int", port_str, NULL};
    out = NULL;
    (void)sim_pool_simctl(pool, p2_args, SIM_PROXY_MS, &out);
    free(out);
  }
  return true;
}

// listapps writes a property list keyed by bundle id. Only a complete, readable list can confirm absence:
// get_app_container fails both for a missing app and for a simulator that is not answering.
static const char *app_list_error(const char *text, const char *bundle_id) {
  @autoreleasepool {
    // Foundation also accepts a comment alone as an empty strings file.
    if (!text || text[strspn(text, " \r\n\t")] != '{') return "expected a listapps dictionary";
    NSData *data = [NSData dataWithBytes:text length:strlen(text)];
    NSDictionary *apps = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable
                                                                    format:NULL error:NULL];
    NSString *target = [NSString stringWithUTF8String:bundle_id];
    if (!target || ![apps isKindOfClass:[NSDictionary class]]) return "unreadable list";
    for (NSString *key in apps) {
      if (![apps[key] isKindOfClass:[NSDictionary class]]) return "unreadable list";
      if ([key caseInsensitiveCompare:target] == NSOrderedSame) return "app still installed";
    }
    return NULL;
  }
}

bool sim_pool_install_app(ApksimSimPool *pool,
                          const char *app_bundle_path,
                          const char *bundle_id,
                          bool fresh,
                          char *err_buf,
                          size_t err_cap) {
  if (!pool || !app_bundle_path || !bundle_id) return false;
  if (fresh && !pool->created) {
    (void)sim_pool_terminate_app(pool, bundle_id);
    const char *un_args[] = {"uninstall", pool->udid, bundle_id, NULL};
    ApksimSpawnEnd end;
    char why[384] = "";
    int un_rc = simctl_why(pool, un_args, SIM_UNINSTALL_MS, NULL, &end, why, sizeof(why));
    if (un_rc != 0) {
      const char *list_args[] = {"listapps", pool->udid, NULL};
      char *list = NULL, list_why[384] = "";
      int rc = simctl_why(pool, list_args, SIM_READY_CALL_MS, &list, &end, list_why, sizeof(list_why));
      const char *problem = rc ? list_why : app_list_error(list, bundle_id);
      free(list);
      if (problem) {
        pool_err(err_buf, err_cap, "--fresh could not confirm app removal: uninstall: %s; listapps: %s", why, problem);
        return false;
      }
    }
  }

  pool->container[0] = '\0';
  SimInstallHost host = install_host(pool);
  return sim_install_bundle(&host, pool->udid, app_bundle_path, err_buf, err_cap);
}

void sim_pool_set_timezone(ApksimSimPool *pool, const char *zone) {
  if (pool) snprintf(pool->timezone, sizeof(pool->timezone), "%s", zone);
}

// The simulator starts apps one at a time, and SpringBoard starts Spotlight by itself after a boot. launchd starts that one at
// background priority: on a busy Mac with few cores it waited more than four minutes for a CPU while it was still launchd's
// proxy, and every later app start waited behind it. Ends such a proxy, so that the next start goes on. Only Spotlight, only of
// this simulator, and only before it has become the app.
static void end_stuck_spotlight(const char *udid) {
  const char *argv[] = {"/bin/ps", "-Axww", "-o", "pid=,ppid=,command=", NULL};
  char *out = NULL;
  ApksimSpawnEnd end;
  if (apksim_spawn_run(argv, NULL, NULL, SIM_STUCK_PS_MS, false, &out, NULL, &end) == 0 && out) {
    int launchd = 0, pid = 0, parent = 0, at = 0;
    for (int pass = 0; pass < 2; pass++) {
      for (const char *line = out; line && *line; line = strchr(line, '\n') ? strchr(line, '\n') + 1 : NULL) {
        if (sscanf(line, "%d %d %n", &pid, &parent, &at) != 2) continue;
        const char *command = line + at;
        size_t len = strcspn(command, "\n");
        if (pass == 0) {
          if (memmem(command, len, "launchd_sim", 11) && memmem(command, len, udid, strlen(udid))) launchd = pid;
        } else if (launchd > 1 && parent == launchd && strncmp(command, "xpcproxy_sim UIKitApplication:com.apple.Spotlight[", 50) == 0 &&
                   kill(pid, SIGKILL) == 0) {
          fprintf(stderr, "[apksim] coresim: warning: the launch has no answer yet, and the simulator's own start of Spotlight, which "
                          "app starts wait for, is still launchd's proxy: ended it (pid %d)\n", pid);
          fflush(stderr);
        }
      }
    }
  }
  free(out);
}

// arg: the udid, and a pipe that gets a byte when the launch has ended.
static void *watch_app_starts(void *arg) {
  void **watched = (void **)arg;
  struct pollfd done = {.fd = *(int *)watched[1], .events = POLLIN};
  for (int n; (n = poll(&done, 1, SIM_STUCK_MS)) == 0 || (n < 0 && errno == EINTR);) {
    if (n == 0) end_stuck_spotlight((const char *)watched[0]);
  }
  return NULL;
}

bool sim_pool_launch_app(ApksimSimPool *pool,
                         const char *bundle_id,
                         const char *initial_url,
                         char *err_buf,
                         size_t err_cap) {
  if (!pool || !bundle_id) return false;

  // Build child environment passing SIMCTL_CHILD_* proxy vars and simulator helper dylib.
  char **env_list = NULL;
  size_t env_count = 0;
  char **orig_env = *_NSGetEnviron();
  while (orig_env && orig_env[env_count]) env_count++;
  env_list = (char **)calloc(env_count + 16, sizeof(char *));
  if (!env_list) {
    pool_err(err_buf, err_cap, "out of memory");
    return false;
  }
  size_t idx = 0;
  for (size_t i = 0; i < env_count; i++) {
    env_list[idx++] = strdup(orig_env[i]);
  }
  if (pool->net_proxy[0]) {
    char tmp[320];
    snprintf(tmp, sizeof(tmp), "SIMCTL_CHILD_http_proxy=http://%s", pool->net_proxy);
    env_list[idx++] = strdup(tmp);
    snprintf(tmp, sizeof(tmp), "SIMCTL_CHILD_https_proxy=http://%s", pool->net_proxy);
    env_list[idx++] = strdup(tmp);
    snprintf(tmp, sizeof(tmp), "SIMCTL_CHILD_HTTP_PROXY=http://%s", pool->net_proxy);
    env_list[idx++] = strdup(tmp);
    snprintf(tmp, sizeof(tmp), "SIMCTL_CHILD_HTTPS_PROXY=http://%s", pool->net_proxy);
    env_list[idx++] = strdup(tmp);
    snprintf(tmp, sizeof(tmp), "SIMCTL_CHILD_APKSIM_IOS_NET_PROXY=%s", pool->net_proxy);
    env_list[idx++] = strdup(tmp);
  }
  if (pool->ca_cert_path[0]) {
    char tmp[PATH_MAX + 64];
    snprintf(tmp, sizeof(tmp), "SIMCTL_CHILD_APKSIM_IOS_CA_CERT=%s", pool->ca_cert_path);
    env_list[idx++] = strdup(tmp);
  }
  if (pool->timezone[0]) {
    char tmp[96];
    snprintf(tmp, sizeof(tmp), "SIMCTL_CHILD_TZ=%s", pool->timezone);
    env_list[idx++] = strdup(tmp);
  }
  if (pool->offline) env_list[idx++] = strdup("SIMCTL_CHILD_APKSIM_IOS_NO_NETWORK=1");

  // Locate libapksim_ios_sim_shim.dylib beside apksim-ios-coresim for in-process UIKit/SwiftUI
  // accessibility tree inspection and loopback --ios-net-proxy interception.
  char exe_path[PATH_MAX] = {0};
  uint32_t exe_sz = (uint32_t)sizeof(exe_path);
  pool->shim_port_file[0] = '\0';
  if (_NSGetExecutablePath(exe_path, &exe_sz) == 0) {
    char *slash = strrchr(exe_path, '/');
    if (slash) {
      *slash = '\0';
      char shim_path[PATH_MAX];
      snprintf(shim_path, sizeof(shim_path), "%s/libapksim_ios_sim_shim.dylib", exe_path);
      if (access(shim_path, R_OK) == 0) {
        snprintf(pool->shim_port_file, sizeof(pool->shim_port_file), "%s/shim-%s.port",
                 pool->lock_dir, pool->udid);
        (void)unlink(pool->shim_port_file);
        char env_dyld[PATH_MAX + 64];
        snprintf(env_dyld, sizeof(env_dyld), "SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=%s", shim_path);
        env_list[idx++] = strdup(env_dyld);
        env_list[idx++] = strdup("SIMCTL_CHILD_APKSIM_SIM_SHIM=1");
        char env_pf[PATH_MAX + 64];
        snprintf(env_pf, sizeof(env_pf), "SIMCTL_CHILD_APKSIM_SIM_PORT_FILE=%s", pool->shim_port_file);
        env_list[idx++] = strdup(env_pf);
      }
    }
  }
  env_list[idx] = NULL;

  const char *argv[] = {"/usr/bin/xcrun", "simctl", "--set", pool->pool_dir,
                        "launch", "--terminate-running-process", pool->udid, bundle_id, NULL};
  char *out = NULL;
  int rc = -1;
  char why[384] = "";
  int done[2] = {-1, -1};
  void *watched[] = {pool->udid, done};
  pthread_t watcher;
  bool watching = pipe(done) == 0 && pthread_create(&watcher, NULL, watch_app_starts, watched) == 0;
  // A launch without a verdict is made again: --terminate-running-process ends what the first may have started.
  for (int attempt = 1; attempt <= SIM_LAUNCH_ATTEMPTS; attempt++) {
    ApksimSpawnEnd end;
    free(out);
    out = NULL;
    rc = apksim_spawn_run(argv, (const char *const *)env_list, NULL, sim_pool_time_left(SIM_LAUNCH_LIMIT_MS), true, &out, NULL, &end);
    if (rc == 0) break;
    apksim_spawn_describe(&end, out, why, sizeof(why));
    if (end.timeout_ms == 0 && end.signal == 0) break;
    fprintf(stderr, "[apksim] coresim: warning: launch attempt %d of %d got no verdict: %s; the app %s\n", attempt,
            SIM_LAUNCH_ATTEMPTS, why, sim_pool_shim_port(pool) > 0 ? "had started" : "had not started");
    fflush(stderr);
    if (sim_pool_time_left(SIM_LAUNCH_LIMIT_MS) <= 1) break;  // of a control command
    // The port file stays. The next app replaces it, and until then the port of a killed one refuses. Were the first app only
    // brought to the front, a file removed here would never come back.
  }
  if (watching && write(done[1], "", 1) == 1) pthread_join(watcher, NULL);  // it uses the pool
  if (done[0] >= 0) close(done[0]);
  if (done[1] >= 0) close(done[1]);
  for (size_t i = 0; i < idx; i++) free(env_list[i]);
  free(env_list);

  if (rc != 0) {
    pool_err(err_buf, err_cap, "simctl launch %s failed: %s", bundle_id, why);
    free(out);
    return false;
  }

  // Output format: "<bundle_id>: <pid>\n"
  atomic_store(&pool->app_pid, 0);
  if (out) {
    const char *colon = strrchr(last_line(out), ':');
    if (colon) {
      long pid_val = strtol(colon + 1, NULL, 10);
      if (pid_val > 0) atomic_store(&pool->app_pid, (int)pid_val);
    }
    free(out);
  }

  if (initial_url && initial_url[0]) {
    const char *url_args[] = {"openurl", pool->udid, initial_url, NULL};
    if (sim_pool_simctl(pool, url_args, SIM_CONTROL_MS, NULL) != 0) {
      pool_err(err_buf, err_cap, "the app was launched, but simctl openurl failed: %s", sim_pool_last_why());
      return false;
    }
  }
  return true;
}

bool sim_pool_terminate_app(ApksimSimPool *pool, const char *bundle_id) {
  if (!pool || !bundle_id) return false;
  const char *args[] = {"terminate", pool->udid, bundle_id, NULL};
  char *out = NULL;
  int rc = sim_pool_simctl(pool, args, SIM_TERMINATE_MS, &out);
  free(out);
  atomic_store(&pool->app_pid, 0);
  return rc == 0;
}

bool sim_pool_app_container(ApksimSimPool *pool,
                            const char *bundle_id,
                            char *out_path,
                            size_t out_cap) {
  if (!pool || !bundle_id || !out_path || out_cap == 0) return false;
  out_path[0] = '\0';
  // It stays where it is until the next install: a busy simulator need not be asked for each export.
  if (pool->container[0] && strlen(pool->container) < out_cap && access(pool->container, R_OK) == 0) {
    snprintf(out_path, out_cap, "%s", pool->container);
    return true;
  }
  const char *args[] = {"get_app_container", pool->udid, bundle_id, "data", NULL};
  char *out = NULL;
  int rc = sim_pool_simctl(pool, args, SIM_CONTAINER_MS, &out);
  if (rc != 0 || !out) {
    free(out);
    return false;
  }
  const char *p = last_line(out);
  if (p[0] == '/' && strlen(p) < out_cap) snprintf(out_path, out_cap, "%s", p);
  snprintf(pool->container, sizeof(pool->container), "%s", out_path);
  free(out);
  return out_path[0] != '\0';
}

void sim_pool_set_offline(ApksimSimPool *pool, bool offline) {
  if (pool) pool->offline = offline;
}

bool sim_pool_offline(const ApksimSimPool *pool) { return pool && pool->offline; }
bool sim_pool_preserve_profile(const ApksimSimPool *pool) { return pool && pool->preserve_profile; }

const char *sim_pool_ca_cert_path(const ApksimSimPool *pool) { return pool ? pool->ca_cert_path : ""; }
const char *sim_pool_dir(const ApksimSimPool *pool) { return pool ? pool->pool_dir : ""; }
const char *sim_pool_udid(const ApksimSimPool *pool) { return pool ? pool->udid : ""; }
const char *sim_pool_device_name(const ApksimSimPool *pool) { return pool ? pool->device_name : "iPhone"; }
const char *sim_pool_requested_name(const ApksimSimPool *pool) { return pool ? pool->requested_name : ""; }
const char *sim_pool_runtime_root(const ApksimSimPool *pool) { return pool ? pool->runtime_root : ""; }
const char *sim_pool_runtime_name(const ApksimSimPool *pool) { return pool ? pool->runtime_name : ""; }
pid_t sim_pool_app_pid(const ApksimSimPool *pool) { return pool ? (pid_t)atomic_load(&pool->app_pid) : 0; }
void sim_pool_set_app_pid(ApksimSimPool *pool, pid_t pid) {
  if (pool) atomic_store(&pool->app_pid, (int)pid);
}
bool sim_pool_has_shim(const ApksimSimPool *pool) { return pool && pool->shim_port_file[0]; }
int sim_pool_shim_port(const ApksimSimPool *pool) {
  if (!pool || !pool->shim_port_file[0]) return 0;
  FILE *f = fopen(pool->shim_port_file, "r");
  if (!f) return 0;
  int port = 0;
  if (fscanf(f, "%d", &port) != 1) port = 0;
  fclose(f);
  return (port > 0 && port <= 65535) ? port : 0;
}
void *sim_pool_sim_device(ApksimSimPool *pool) { return pool ? (void *)pool->sim_device_cf : NULL; }

void sim_pool_release(ApksimSimPool *pool, bool shutdown_sim) {
  if (!pool) return;
  if (shutdown_sim && pool->udid[0]) {
    const char *args[] = {"shutdown", pool->udid, NULL};
    char *out = NULL;
    (void)sim_pool_simctl(pool, args, SIM_SHUTDOWN_MS, &out);
    free(out);
  }
  if (pool->sim_device_cf) {
    CFRelease(pool->sim_device_cf);
    pool->sim_device_cf = NULL;
  }
  if (pool->cs_dl) {
    dlclose(pool->cs_dl);
    pool->cs_dl = NULL;
  }
  if (pool->lock_fd >= 0) close(pool->lock_fd);
  if (pool->shared_fd >= 0) close(pool->shared_fd);
  free(pool);
}
