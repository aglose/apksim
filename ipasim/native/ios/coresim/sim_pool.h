// Headless warm CoreSimulator pool manager under <STATE>/ios/pool.
// Never opens Simulator.app; uses explicit posix_spawn argv arrays (zero shell).
#ifndef APKSIM_SIM_POOL_H
#define APKSIM_SIM_POOL_H

#include <stdbool.h>
#include <stddef.h>
#include <sys/types.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct ApksimSimPool ApksimSimPool;

typedef struct {
  const char *state_dir;     // Base apksim state directory (pool lives at <state_dir>/ios/pool)
  const char *device_set;    // Optional custom CoreSimulator device set directory (NULL -> pool or default set)
  const char *udid;          // Optional existing simulator UDID (e.g. a simslim-tuned simulator)
  const char *device_name;   // Requested device name (e.g. "iPhone 16 Pro", "phone", "tablet", NULL)
  bool fresh;                // If true, uninstalls previous app data slot before install
  const char *net_proxy;     // Optional HOST:PORT passed to app env + simulator proxy
  const char *ca_cert_path;  // Optional PEM root CA installed via simctl keychain
  bool no_network;           // Start the app with its URL loading offline
  bool full_profile;         // Needs every service: reboots a simulator that an earlier run put on a diet
  bool preserve_profile;     // External UDID without explicit profile/keep: leave its daemon overrides untouched
  unsigned keep;             // Without full_profile: the groups of services that stay on (sim_diet.h)
} ApksimSimPoolConfig;

// What a run leaves behind in the warm simulator. Kept in the simulator's lock file, so the next run
// (also after a crash) knows what to undo.
enum {
  APKSIM_SIM_READY = 1u << 0,  // bootstatus finished since the last boot
  APKSIM_SIM_DIET = 1u << 1,  // services are off, by overrides that stay over a boot; the kept groups are in the bits below
  APKSIM_SIM_PROXY = 1u << 2,
  APKSIM_SIM_APPEARANCE = 1u << 3,
  APKSIM_SIM_LOCALE = 1u << 4,
  APKSIM_SIM_LOCATION = 1u << 6,
  APKSIM_SIM_BIOMETRICS = 1u << 7,
  APKSIM_SIM_DIET_DONE = 1u << 8,  // launchd was asked since the last boot what is off
  APKSIM_SIM_FULL_BOOT = 1u << 31,  // it hung in a boot without the services: they start with it, and are stopped then
};
#define SIM_KEPT_SHIFT 9
#define SIM_KEPT_BITS 22
// The groups of services the diet left on in this simulator: those asked for, and those an earlier run asked for.
unsigned sim_pool_kept(const ApksimSimPool *pool);
bool sim_pool_state(const ApksimSimPool *pool, unsigned flag);
void sim_pool_set_state(ApksimSimPool *pool, unsigned flag, bool on);

// Opens or creates a headless pooled simulator matching cfg->device_name and boots it. The simulator
// is locked for this process until sim_pool_release: a concurrent run gets another one.
// Returns NULL on failure (writes diagnostic into err_buf).
ApksimSimPool *sim_pool_acquire(const ApksimSimPoolConfig *cfg, char *err_buf, size_t err_cap);

// Installs app_bundle_path onto the pooled simulator (uninstalling first if fresh=true).
bool sim_pool_install_app(ApksimSimPool *pool,
                          const char *app_bundle_path,
                          const char *bundle_id,
                          bool fresh,
                          char *err_buf,
                          size_t err_cap);

// The IANA zone the app starts in from its next launch on. A simulator has no time zone of its own: an app takes the
// Mac's, unless TZ is in its environment.
void sim_pool_set_timezone(ApksimSimPool *pool, const char *zone);

// Launches bundle_id on the pooled simulator (with proxy env vars if configured).
// Stores launched app PID internally (0 if unavailable).
bool sim_pool_launch_app(ApksimSimPool *pool,
                         const char *bundle_id,
                         const char *initial_url,
                         char *err_buf,
                         size_t err_cap);

// Terminates bundle_id on the pooled simulator (non-fatal if already stopped).
bool sim_pool_terminate_app(ApksimSimPool *pool, const char *bundle_id);

// Runs `xcrun simctl --set <pool_dir> <args...>` safely via posix_spawn.
// args must be NULL-terminated (do NOT include "xcrun", "simctl", "--set", pool_dir).
int sim_pool_simctl(const ApksimSimPool *pool,
                    const char *const *args,
                    int timeout_ms,
                    char **out_text);

// As sim_pool_simctl. When the result is not 0, why says how simctl ended (status, signal or our time limit) and what
// it said until then.
int sim_pool_simctl_why(const ApksimSimPool *pool,
                        const char *const *args,
                        int timeout_ms,
                        char **out_text,
                        char *why,
                        size_t why_cap);

// Gives all simctl calls of this thread together ms from now, whatever their own limits; 0 ends that.
void sim_pool_limit_calls(int ms);
// What is left of that time, at least 1 and at most limit_ms.
int sim_pool_time_left(int limit_ms);
// How the last simctl call of this thread that failed ended, for callers of functions that only say that it did.
const char *sim_pool_last_why(void);

// Resolves the app's data container directory via `simctl get_app_container <udid> <bundleId> data`.
// Asks once: the app has one bundle id and stays installed.
bool sim_pool_app_container(ApksimSimPool *pool,
                            const char *bundle_id,
                            char *out_path,
                            size_t out_cap);

// Configures CA cert and HTTP proxy on the booted simulator (NULL leaves that part as it is; an empty
// net_proxy turns the proxy off). The app sees a changed proxy from its next launch.
bool sim_pool_configure_network(ApksimSimPool *pool,
                                const char *net_proxy,
                                const char *ca_cert_path,
                                char *err_buf,
                                size_t err_cap);

// Last certificate confirmed by simctl and passed to the next app launch, or an empty string.
const char *sim_pool_ca_cert_path(const ApksimSimPool *pool);

// Whether launches from now on start the app offline.
void sim_pool_set_offline(ApksimSimPool *pool, bool offline);
bool sim_pool_offline(const ApksimSimPool *pool);
bool sim_pool_preserve_profile(const ApksimSimPool *pool);

// Accessors
const char *sim_pool_dir(const ApksimSimPool *pool);
const char *sim_pool_udid(const ApksimSimPool *pool);
const char *sim_pool_device_name(const ApksimSimPool *pool);
/// The name the simulator was asked for, such as "iphone-se"; empty when none was, or no device type has it.
const char *sim_pool_requested_name(const ApksimSimPool *pool);
const char *sim_pool_runtime_name(const ApksimSimPool *pool);
/// The folder of the runtime's own files on the Mac; empty when simctl does not say.
const char *sim_pool_runtime_root(const ApksimSimPool *pool);
pid_t sim_pool_app_pid(const ApksimSimPool *pool);
void sim_pool_set_app_pid(ApksimSimPool *pool, pid_t pid);
int sim_pool_shim_port(const ApksimSimPool *pool);
// Whether the last launch loaded the shim into the app: it may not have written its port yet.
bool sim_pool_has_shim(const ApksimSimPool *pool);

// Returns a dynamically loaded CoreSimulator `SimDevice` (as opaque void*, owned by pool),
// or NULL if CoreSimulator.framework could not be loaded on this host.
void *sim_pool_sim_device(ApksimSimPool *pool);

// Releases pool handles (leaves the warm pooled simulator booted for fast next launch
// unless shutdown_sim is true).
void sim_pool_release(ApksimSimPool *pool, bool shutdown_sim);

#ifdef __cplusplus
}
#endif

#endif  // APKSIM_SIM_POOL_H
