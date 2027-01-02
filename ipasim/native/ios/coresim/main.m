// apksim-ios-coresim: Diet Headless CoreSimulator runner for iOS simulator builds
// (.app, .app.zip, simulator .ipa). Maintains a warm headless simulator pool under
// <STATE>/ios/pool (never opens Simulator.app), trims heavy background daemons in
// diet mode, streams frames over the exact FrameStream wire protocol, and exposes
// the full --control command surface.
#import "ios_archive.h"
#import "ios_protocol.h"
#import "sim_a11y.h"
#import "sim_capture.h"
#import "sim_controls.h"
#import "sim_diet.h"
#import "sim_input.h"
#include "sim_limits.h"
#import "sim_pool.h"

#import <Foundation/Foundation.h>
#import <dispatch/dispatch.h>

#include <errno.h>
#include <limits.h>
#include <pthread.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

typedef struct {
  const char *target_path;
  const char *state_dir;
  int control_port;
  bool control_announce;
  const char *control_bind;
  const char *control_token_file;
  bool headless;
  bool fresh;
  const char *device_name;
  const char *ios_device;
  const char *ios_udid;
  const char *ios_device_set;
  const char *ios_profile;  // "diet" (default) or "full"
  bool ios_profile_set;
  const char *ios_keep;     // groups of services that stay on in the diet
  const char *net_proxy;
  const char *ca_cert_path;
  const char *appearance;
  const char *locale;
  const char *timezone_name;
  const char *location;
  const char *permissions;
  const char *biometrics;
  const char *shot_path;
  int max_fps;
  int timeout_sec;
  bool exit_after_first_frame;
  bool no_network;
} RunnerOptions;

static void print_usage(void) {
  fprintf(stderr,
          "Usage: apksim-ios-coresim [options] <app.app|app.app.zip|app.ipa>\n"
          "Options:\n"
          "  --state DIR                State directory (default: $APKSIM_STATE or /tmp/apksim-state)\n"
          "  --control PORT|auto        Loopback control TCP port (default: auto)\n"
          "  --control-bind ADDR        Control bind address (default: 127.0.0.1)\n"
          "  --control-token-file PATH  Require auth TOKEN on control connections\n"
          "  --ios-profile diet|full    Background services the app does not need are off, or all on (default: diet)\n"
          "  --ios-keep LIST            Services that stay on in the diet, such as photos,contacts\n"
          "  --ios-device NAME          Simulator device model (e.g. 'iPhone 16 Pro')\n"
          "  --ios-udid UDID            Reuse an existing simulator by UDID (preserves its daemon config unless --ios-profile/--ios-keep is set)\n"
          "  --ios-device-set DIR       CoreSimulator device set directory (default: <STATE>/ios/pool, or ~/Library/Developer/CoreSimulator/Devices with --ios-udid)\n"
          "  --ios-net-proxy HOST:PORT  Loopback HTTP/CONNECT proxy endpoint\n"
          "  --ios-ca-cert PATH         PEM root CA cert to trust in simulator keychain\n"
          "  --fresh                    Reset app data slot before launching\n"
          "  --headless                 Run headlessly (default)\n"
          "  --max-fps N                Capture rate cap 1..120 (default: 60)\n"
          "  --appearance dark|light    Initial interface style\n"
          "  --locale LOCALE            Initial locale (e.g. fr-FR)\n"
          "  --timezone ZONE            Initial IANA timezone\n"
          "  --location LAT,LNG         Initial simulated GPS location\n"
          "  --shot FILE.png            Capture initial screenshot\n"
          "  --exit-after-first-frame   Exit after first frame (and --shot if given)\n"
          "  --timeout SEC              End the run with status 124 after SEC seconds\n");
}

static bool match_opt_val(int argc, char **argv, int *idx, const char *flag, const char **out_val) {
  const char *arg = argv[*idx];
  size_t flen = strlen(flag);
  if (strcmp(arg, flag) == 0) {
    if (*idx + 1 < argc) {
      *out_val = argv[++(*idx)];
      return true;
    }
    return false;
  }
  if (strncmp(arg, flag, flen) == 0 && arg[flen] == '=') {
    *out_val = arg + flen + 1;
    return true;
  }
  return false;
}

static bool parse_args(int argc, char **argv, RunnerOptions *opt) {
  memset(opt, 0, sizeof(*opt));
  opt->state_dir = getenv("APKSIM_STATE");
  if (!opt->state_dir || !opt->state_dir[0]) opt->state_dir = "/tmp/apksim-state";
  opt->control_port = 0;
  opt->control_announce = true;
  opt->headless = true;
  opt->ios_profile = "diet";
  opt->max_fps = 60;

  for (int i = 1; i < argc; i++) {
    const char *arg = argv[i];
    const char *val = NULL;

    if (strcmp(arg, "-h") == 0 || strcmp(arg, "--help") == 0) {
      print_usage();
      return false;
    }
    if (strcmp(arg, "--headless") == 0) { opt->headless = true; continue; }
    if (strcmp(arg, "--fresh") == 0) { opt->fresh = true; continue; }
    if (strcmp(arg, "--no-network") == 0) { opt->no_network = true; continue; }
    if (strcmp(arg, "--exit-after-first-frame") == 0) { opt->exit_after_first_frame = true; continue; }

    if (match_opt_val(argc, argv, &i, "--state", &val)) { opt->state_dir = val; continue; }
    if (match_opt_val(argc, argv, &i, "--control", &val)) {
      if (strcmp(val, "auto") == 0 || strcmp(val, "0") == 0) {
        opt->control_port = 0;
        opt->control_announce = true;
      } else {
        opt->control_port = atoi(val);
        opt->control_announce = true;
      }
      continue;
    }
    if (match_opt_val(argc, argv, &i, "--control-bind", &val)) { opt->control_bind = val; continue; }
    if (match_opt_val(argc, argv, &i, "--control-token-file", &val)) { opt->control_token_file = val; continue; }
    if (match_opt_val(argc, argv, &i, "--window", &val)) { continue; }
    if (match_opt_val(argc, argv, &i, "--data-slots", &val)) { continue; }
    if (match_opt_val(argc, argv, &i, "--device", &val)) { opt->device_name = val; continue; }
    if (match_opt_val(argc, argv, &i, "--ios-device", &val)) { opt->ios_device = val; continue; }
    if (match_opt_val(argc, argv, &i, "--ios-udid", &val)) { opt->ios_udid = val; continue; }
    if (match_opt_val(argc, argv, &i, "--ios-device-set", &val)) { opt->ios_device_set = val; continue; }
    if (match_opt_val(argc, argv, &i, "--ios-backend", &val)) { continue; }
    if (match_opt_val(argc, argv, &i, "--ios-profile", &val)) { opt->ios_profile = val; opt->ios_profile_set = true; continue; }
    if (match_opt_val(argc, argv, &i, "--ios-keep", &val)) { opt->ios_keep = val; continue; }
    if (match_opt_val(argc, argv, &i, "--ios-net-proxy", &val)) { opt->net_proxy = val; continue; }
    if (match_opt_val(argc, argv, &i, "--ios-ca-cert", &val)) { opt->ca_cert_path = val; continue; }
    if (match_opt_val(argc, argv, &i, "--appearance", &val)) { opt->appearance = val; continue; }
    if (match_opt_val(argc, argv, &i, "--locale", &val)) { opt->locale = val; continue; }
    if (match_opt_val(argc, argv, &i, "--timezone", &val)) { opt->timezone_name = val; continue; }
    if (match_opt_val(argc, argv, &i, "--location", &val)) { opt->location = val; continue; }
    if (match_opt_val(argc, argv, &i, "--permissions", &val)) { opt->permissions = val; continue; }
    if (match_opt_val(argc, argv, &i, "--biometrics", &val)) { opt->biometrics = val; continue; }
    if (match_opt_val(argc, argv, &i, "--shot", &val)) { opt->shot_path = val; continue; }
    if (match_opt_val(argc, argv, &i, "--max-fps", &val)) { opt->max_fps = atoi(val); continue; }
    if (match_opt_val(argc, argv, &i, "--timeout", &val)) { opt->timeout_sec = atoi(val); continue; }

    if (arg[0] == '-') {
      // Ignore unknown single-value flags gracefully for forward compatibility with launcher.
      continue;
    }
    opt->target_path = arg;
  }

  if (!opt->target_path || !opt->target_path[0]) {
    fprintf(stderr, "[apksim] error: missing iOS bundle path (.app, .app.zip, or simulator .ipa)\n");
    print_usage();
    return false;
  }
  return true;
}

// What the app says it uses, with a text for the user to read, or links a system screen of stays on by itself.
static unsigned needed_services(const char *app_bundle_path, const char *executable) {
  @autoreleasepool {
    NSString *app = [NSString stringWithUTF8String:app_bundle_path], *frameworks = [app stringByAppendingPathComponent:@"Frameworks"];
    unsigned needed = executable ? sim_diet_needed_by_binary(executable) : 0;
    for (NSString *key in [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Info.plist"]]) {
      needed |= sim_diet_needed_by([key UTF8String]);
    }
    // A debug build of Xcode 16 has the app's code in NAME.debug.dylib beside the executable.
    for (NSString *dir in @[app, frameworks]) {
      for (NSString *name in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]) {
        NSString *path = [dir stringByAppendingPathComponent:name];
        if ([[name pathExtension] isEqualToString:@"framework"]) path = [path stringByAppendingPathComponent:[name stringByDeletingPathExtension]];
        else if (![[name pathExtension] isEqualToString:@"dylib"]) continue;
        needed |= sim_diet_needed_by_binary([path fileSystemRepresentation]);
      }
    }
    return needed;
  }
}

// What a signal or --timeout needs at any point of the run, from the first boot to the cleanup.
static pthread_mutex_t g_end_lock = PTHREAD_MUTEX_INITIALIZER;
static ApksimServer *g_server;  // while it can be stopped
static bool g_cleaning_up;
static int g_end_status;  // 124 for --timeout, 128 + the signal, 0 when neither ended the run
static char g_work_dir[64];

// The first launch on a simulator takes minutes, and which part of it did is not to be seen from outside.
static int64_t tell_stage(const char *what, int64_t since) {
  int64_t now = apksim_mono_nanos();
  fprintf(stderr, "[apksim] coresim: %s in %.1f s\n", what, (double)(now - since) / 1e9);
  fflush(stderr);
  return now;
}

// Ends the run early: through the server when it is up, so that main cleans up. Before that main is
// inside a boot, install or launch that can take minutes, and only the unpacked bundle needs removing.
static void end_run(int status, const char *why) {
  pthread_mutex_lock(&g_end_lock);
  if (!g_cleaning_up && g_end_status == 0) g_end_status = status;
  if (g_server) {
    apksim_server_stop(g_server);
  } else if (!g_cleaning_up) {
    fprintf(stderr, "[apksim] exit %d: %s\n", status, why);
    fflush(stderr);
    apksim_remove_tree(g_work_dir);
    _exit(status);
  }
  pthread_mutex_unlock(&g_end_lock);
}

static void *timeout_thread_fn(void *arg) {
  int seconds = (int)(intptr_t)arg;
  sleep((unsigned)seconds);
  char why[64];
  snprintf(why, sizeof(why), "--timeout %d reached", seconds);
  end_run(124, why);
  // The cleanup waits for running commands and simctl: the limit has to hold when one hangs.
  sleep(20);
  fprintf(stderr, "[apksim] exit 124: %s\n", why);
  fflush(stderr);
  apksim_remove_tree(g_work_dir);
  _exit(124);
}

static dispatch_source_t watch_signal(int sig) {
  signal(sig, SIG_IGN);
  dispatch_source_t src = dispatch_source_create(DISPATCH_SOURCE_TYPE_SIGNAL, (uintptr_t)sig, 0,
                                                 dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0));
  dispatch_source_set_event_handler(src, ^{
    end_run(128 + sig, "signal");
  });
  dispatch_resume(src);
  return src;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    signal(SIGPIPE, SIG_IGN);

    RunnerOptions opt;
    if (!parse_args(argc, argv, &opt)) {
      return 2;
    }
    unsigned keep = 0;
    char keep_err[512];
    if (!sim_diet_parse_keep(opt.ios_keep, &keep, keep_err, sizeof(keep_err))) {
      fprintf(stderr, "[apksim] error: %s\n", keep_err);
      return 2;
    }

    // 1. Unpack & inspect the iOS bundle (.app, .app.zip, or simulator .ipa).
    char work_tmpl[] = "/tmp/apksim-coresim-XXXXXX";
    char *work_dir = mkdtemp(work_tmpl);
    if (!work_dir) {
      fprintf(stderr, "[apksim] error: failed creating temp workspace: %s\n", strerror(errno));
      return 1;
    }
    snprintf(g_work_dir, sizeof(g_work_dir), "%s", work_dir);

    dispatch_source_t sigint_src = watch_signal(SIGINT);
    dispatch_source_t sigterm_src = watch_signal(SIGTERM);
    dispatch_source_t sighup_src = NULL;
    struct sigaction hup;
    if (sigaction(SIGHUP, NULL, &hup) == 0 && hup.sa_handler != SIG_IGN) {  // not under nohup
      sighup_src = watch_signal(SIGHUP);
    }
    if (opt.timeout_sec > 0) {
      pthread_t to_tid;
      if (pthread_create(&to_tid, NULL, timeout_thread_fn, (void *)(intptr_t)opt.timeout_sec) == 0) {
        pthread_detach(to_tid);
      }
    }

    ApksimIosAppInfo app_info;
    if (!apksim_unpack_ios_bundle(opt.target_path, work_dir, &app_info)) {
      fprintf(stderr, "[apksim] error: %s\n", app_info.error[0] ? app_info.error : "failed inspecting iOS bundle");
      apksim_remove_tree(work_dir);
      return 2;
    }

    if (app_info.macho.is_encrypted) {
      fprintf(stderr,
              "[apksim] error: '%s' is FairPlay-encrypted (LC_ENCRYPTION_INFO cryptid != 0).\n"
              "  App Store IPAs cannot run in CoreSimulator or UIKitForMac.\n"
              "  Build for the iOS Simulator (-sdk iphonesimulator) or export an unencrypted arm64 build.\n",
              opt.target_path);
      apksim_remove_tree(work_dir);
      return 2;
    }

    if (!app_info.macho.has_simulator_slice) {
      if (app_info.macho.has_device_slice && app_info.macho.has_arm64) {
        fprintf(stderr,
                "[apksim] error: '%s' is an iOS device binary (PLATFORM_IOS), not an iOS Simulator build (PLATFORM_IOSSIMULATOR).\n"
                "  On Apple Silicon Macs, run it with `--ios-backend uikitmac` (or `--ios-backend auto`),\n"
                "  or rebuild with `xcodebuild -sdk iphonesimulator` for CoreSimulator.\n",
                opt.target_path);
      } else {
        fprintf(stderr,
                "[apksim] error: '%s' has no iOS Simulator (PLATFORM_IOSSIMULATOR) slice (%s).\n",
                opt.target_path,
                app_info.unsupported_reason[0] ? app_info.unsupported_reason : "incompatible binary");
      }
      apksim_remove_tree(work_dir);
      return 2;
    }

    if (!app_info.has_launch_screen) {
      fprintf(stderr, "[apksim] warning: the app names no launch screen (UILaunchScreen in its Info.plist): iOS may show it scaled up "
                      "from 320x480, and then taps at the places that `nodes` gives miss\n");
      fflush(stderr);
    }

    // 2. Acquire & boot a headless warm pooled simulator (or an existing --ios-udid simulator).
    ApksimSimPoolConfig pool_cfg;
    memset(&pool_cfg, 0, sizeof(pool_cfg));
    pool_cfg.state_dir = opt.state_dir;
    pool_cfg.device_set = opt.ios_device_set;
    pool_cfg.udid = opt.ios_udid;
    pool_cfg.device_name = (opt.ios_device && opt.ios_device[0]) ? opt.ios_device : opt.device_name;
    pool_cfg.fresh = opt.fresh;
    pool_cfg.net_proxy = opt.net_proxy;
    pool_cfg.ca_cert_path = opt.ca_cert_path;
    pool_cfg.no_network = opt.no_network;
    pool_cfg.full_profile = opt.ios_profile && strcmp(opt.ios_profile, "full") == 0;
    pool_cfg.preserve_profile = (opt.ios_udid && opt.ios_udid[0] &&
                                 !opt.ios_profile_set &&
                                 !(opt.ios_keep && opt.ios_keep[0]));
    pool_cfg.keep = keep | needed_services(app_info.app_bundle_path, app_info.executable_path);

    char err[1536] = {0};  // simctl's own words can be long
    int64_t stage = apksim_mono_nanos();
    ApksimSimPool *pool = sim_pool_acquire(&pool_cfg, err, sizeof(err));
    if (!pool) {
      fprintf(stderr, "[apksim] error: %s\n", err[0] ? err : "failed acquiring CoreSimulator device");
      apksim_remove_tree(work_dir);
      return 1;
    }

    stage = tell_stage("simulator ready", stage);

    // 3. In the diet profile, once per boot: what does launchd say is off, and stop what should be.
    if (!pool_cfg.full_profile && !pool_cfg.preserve_profile && !sim_pool_state(pool, APKSIM_SIM_DIET_DONE)) {
      if (sim_diet_apply(pool, sim_pool_kept(pool))) sim_pool_set_state(pool, APKSIM_SIM_DIET_DONE, true);
    }

    stage = apksim_mono_nanos();
    // 4. Install the app on the pooled simulator, apply initial permissions/location/biometrics/
    //    appearance/locale/timezone BEFORE launching so the app observes them on its very first frame.
    if (!sim_pool_install_app(pool, app_info.app_bundle_path, app_info.bundle_id, opt.fresh, err, sizeof(err))) {
      fprintf(stderr, "[apksim] error: %s\n", err);
      sim_pool_release(pool, false);
      apksim_remove_tree(work_dir);
      return 1;
    }

    stage = tell_stage("app installed", stage);

    // 5. Initialize capture, input, accessibility, and control dispatcher.
    ApksimSimCapture *cap = sim_capture_create(pool, NULL, opt.max_fps);
    ApksimSimInput *input = sim_input_create(pool, cap);
    ApksimSimA11y *a11y = sim_a11y_create(pool, cap);

    ApksimSimControlsConfig ctrl_cfg;
    memset(&ctrl_cfg, 0, sizeof(ctrl_cfg));
    ctrl_cfg.pool = pool;
    ctrl_cfg.capture = cap;
    ctrl_cfg.input = input;
    ctrl_cfg.a11y = a11y;
    ctrl_cfg.app_info = &app_info;
    ctrl_cfg.state_dir = opt.state_dir;
    ctrl_cfg.net_proxy = opt.net_proxy;

    ApksimSimControls *ctrl = sim_controls_create(&ctrl_cfg);
    sim_controls_apply_initial(ctrl, opt.appearance, opt.locale, opt.timezone_name,
                               opt.location, opt.permissions, opt.biometrics);

    // 6. Launch the app now that initial permissions, location, and biometrics are configured.
    if (!sim_pool_launch_app(pool, app_info.bundle_id, NULL, err, sizeof(err))) {
      fprintf(stderr, "[apksim] error: %s\n", err);
      sim_controls_destroy(ctrl);
      sim_a11y_destroy(a11y);
      sim_input_destroy(input);
      sim_capture_destroy(cap);
      sim_pool_release(pool, false);
      apksim_remove_tree(work_dir);
      return 1;
    }

    stage = tell_stage("app launched", stage);
    // The control port says that the app can be asked: before its first window `nodes` is empty and `activity` is "none".
    if (sim_controls_wait_window(pool, SIM_APP_WINDOW_MS)) (void)tell_stage("app has a window", stage);

    char container_dir[PATH_MAX] = {0};
    if (sim_pool_app_container(pool, app_info.bundle_id, container_dir, sizeof(container_dir))) {
      fprintf(stderr, "[apksim] data slot %s pid %ld\n", container_dir, (long)getpid());
      fflush(stderr);
    }

    // 6. Start loopback --control + binary FrameStream TCP server.
    ApksimControlConfig srv_cfg;
    memset(&srv_cfg, 0, sizeof(srv_cfg));
    srv_cfg.port = opt.control_port;
    srv_cfg.bind_addr = opt.control_bind;
    srv_cfg.token_file = opt.control_token_file;
    srv_cfg.announce_port = opt.control_announce;
    srv_cfg.state_dir = opt.state_dir;
    srv_cfg.app_path = opt.target_path;
    srv_cfg.device_name = sim_pool_device_name(pool);
    srv_cfg.backend_name = "coresim";
    srv_cfg.bundle_id = app_info.bundle_id;

    ApksimBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.ctx = ctrl;
    backend.handle_command = sim_controls_handle_command;
    backend.request_redraw = sim_controls_request_redraw;
    backend.on_stream_active = sim_controls_on_stream_active;

    ApksimServer *srv = apksim_server_start(&srv_cfg, &backend);
    if (!srv) {
      fprintf(stderr, "[apksim] error: failed starting control server\n");
      sim_controls_destroy(ctrl);
      sim_a11y_destroy(a11y);
      sim_input_destroy(input);
      sim_capture_destroy(cap);
      (void)sim_pool_terminate_app(pool, app_info.bundle_id);
      sim_pool_release(pool, false);
      apksim_remove_tree(work_dir);
      return 1;
    }
    pthread_mutex_lock(&g_end_lock);
    g_server = srv;
    pthread_mutex_unlock(&g_end_lock);

    sim_capture_set_server(cap, srv);
    sim_controls_set_server(ctrl, srv);
    (void)sim_capture_start(cap);

    // 7. Handle --shot and --exit-after-first-frame.
    bool have_shot = opt.shot_path && opt.shot_path[0];
    bool got_frame = false;
    if (have_shot || opt.exit_after_first_frame) {
      char probe[PATH_MAX];
      snprintf(probe, sizeof(probe), "%s/first-frame.png", work_dir);
      const char *shot = have_shot ? opt.shot_path : probe;
      (void)sim_capture_wait_settle(cap, 3000, 200);
      got_frame = sim_capture_shot(cap, shot);
      if (!got_frame) fprintf(stderr, "[apksim] warning: capturing the first frame to %s failed\n", shot);
    }
    if (opt.exit_after_first_frame) apksim_server_stop(srv);

    // 8. Wait until `quit`, a signal, or --timeout stops the server.
    apksim_server_wait(srv);

    dispatch_source_cancel(sigint_src);
    dispatch_source_cancel(sigterm_src);
    if (sighup_src) dispatch_source_cancel(sighup_src);
    pthread_mutex_lock(&g_end_lock);
    g_server = NULL;
    g_cleaning_up = true;
    int end_status = g_end_status;
    pthread_mutex_unlock(&g_end_lock);

    int status = 0;
    char reason[256];
    if (end_status == 124) {
      status = 124;
      snprintf(reason, sizeof(reason), "--timeout %d reached", opt.timeout_sec);
    } else if (end_status != 0) {
      snprintf(reason, sizeof(reason), "signal");
    } else if (opt.exit_after_first_frame) {
      status = got_frame ? 0 : 1;
      snprintf(reason, sizeof(reason), "%s", got_frame ? "first frame" : "no first frame");
    } else {
      snprintf(reason, sizeof(reason), "%s", sim_controls_exit_reason(ctrl));
    }

    // Stop capture thread first (no more push_frame calls), then destroy server
    // (which may invoke on_stream_active(false) on cap), then free cap.
    sim_capture_stop(cap);
    if (!apksim_server_destroy(srv)) {
      // A command is still running, on ctrl, cap and pool: leave them to it.
      sim_controls_stop_logcat(ctrl);
      (void)sim_pool_terminate_app(pool, app_info.bundle_id);
      apksim_remove_tree(work_dir);
      fprintf(stderr, "[apksim] exit %d: %s\n", status, reason);
      fflush(stderr);
      _exit(status);
    }
    sim_capture_destroy(cap);
    sim_controls_destroy(ctrl);
    sim_a11y_destroy(a11y);
    sim_input_destroy(input);
    // Keep the pooled simulator warm and booted for sub-second next launches; only terminate the app.
    (void)sim_pool_terminate_app(pool, app_info.bundle_id);
    sim_pool_release(pool, false);
    apksim_remove_tree(work_dir);

    fprintf(stderr, "[apksim] exit %d: %s\n", status, reason);
    fflush(stderr);
    return status;
  }
}
