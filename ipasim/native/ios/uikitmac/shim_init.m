// Constructor entry point for libapksim_ios_shim.dylib (injected via DYLD_INSERT_LIBRARIES
// into an Apple Silicon iOS-on-Mac app process launched by apksim-ios-uikitmac).
// Activates ONLY when APKSIM_IOS_SHIM=1 is set in the environment.
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

#import "shim_capture.h"
#import "shim_controls.h"
#import "shim_net.h"
#import "shim_tree.h"

#include "../common/ios_protocol.h"

#include <dlfcn.h>
#include <errno.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

static ApksimServer *gShimServer = NULL;
static _Atomic int gShimCleanedUp = 0;
static _Atomic int gShimServerStarted = 0;
static ApksimShimConfig *gShimConfig = nil;
static id<NSObject> gActivityToken = nil;

static NSString *env_string(const char *name) {
  const char *v = getenv(name);
  if (!v || !*v) return nil;
  return [NSString stringWithUTF8String:v];
}

static BOOL env_bool(const char *name) {
  const char *v = getenv(name);
  if (!v) return NO;
  return strcmp(v, "1") == 0 || strcasecmp(v, "true") == 0 || strcasecmp(v, "yes") == 0;
}

static int env_int(const char *name, int fallback) {
  const char *v = getenv(name);
  if (!v || !*v) return fallback;
  return atoi(v);
}

// Returns NO when another thread has begun: that one also decides how the process ends.
static BOOL shim_cleanup_once(void) {
  int expected = 0;
  if (!atomic_compare_exchange_strong(&gShimCleanedUp, &expected, 1)) {
    return NO;
  }
  apksim_shim_capture_shutdown();
  if (gShimServer) {
    ApksimServer *srv = gShimServer;
    gShimServer = NULL;
    (void)apksim_server_destroy(srv);  // false: a command still runs, and the process ends under it
  }
  apksim_shim_controls_shutdown();
  return YES;
}

static void cleanup_at_exit(void) {
  (void)shim_cleanup_once();
}

// Ends the process with `status`, unless something else is ending it already.
static void end_app(int status, const char *reason) {
  if (!shim_cleanup_once()) return;
  fprintf(stderr, "[apksim] exit %d: %s\n", status, reason);
  fflush(stderr);
  _exit(status);
}

// With the launcher gone (killed, not asked to stop) nobody is left who could end an app without a window. Asks the
// pid it had, as a debugger that attaches becomes the parent.
static void *launcher_watcher_thread(void *arg) {
  pid_t launcher = (pid_t)(intptr_t)arg;
  while (kill(launcher, 0) == 0 || errno != ESRCH) sleep(1);
  end_app(130, "the launcher is gone");
  return NULL;
}

static void on_request_redraw(void *ctx) {
  (void)ctx;
  apksim_shim_capture_request_redraw();
}

static void on_stream_active(void *ctx, bool active) {
  (void)ctx;
  apksim_shim_capture_set_streaming(active ? YES : NO);
}

static void *shutdown_watcher_thread(void *arg) {
  ApksimServer *srv = (ApksimServer *)arg;
  apksim_server_wait(srv);

  char reason[256] = "quit command";
  apksim_shim_controls_copy_quit_reason(reason, sizeof(reason));
  end_app(0, reason);  // not when --timeout or the app's own exit() stopped the server
  return NULL;
}

static void schedule_first_frame_actions(NSString *shotPath, BOOL exitAfterFirst) {
  if (shotPath.length == 0 && !exitAfterFirst) return;

  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    // Wait up to 15s for the app to create and render a non-empty visible UIWindow.
    __block BOOL ready = NO;
    for (int attempt = 0; attempt < 300; attempt++) {
      dispatch_sync(dispatch_get_main_queue(), ^{
        apksim_shim_controls_apply_initial_window_state();
        NSArray<UIWindow *> *wins = apksim_shim_all_windows(YES);
        for (UIWindow *w in wins) {
          if (w.bounds.size.width >= 2.0 && w.bounds.size.height >= 2.0) {
            ready = YES;
            break;
          }
        }
      });
      if (ready) break;
      usleep(50000);  // 50ms
    }
    // Give CoreAnimation one brief tick to commit the first frame.
    usleep(100000);

    BOOL shotFailed = NO;
    if (shotPath.length > 0) {
      NSError *err = nil;
      if (!apksim_shim_capture_shot(shotPath, &err)) {
        shotFailed = YES;
        fprintf(stderr, "[apksim] initial shot failed: %s\n",
                err.localizedDescription ? err.localizedDescription.UTF8String : "unknown error");
        fflush(stderr);
      }
    }

    if (exitAfterFirst) {
      if (!ready) end_app(1, "no first frame");
      else if (shotFailed) end_app(1, "the first frame could not be saved");
      else end_app(0, "first frame");
    }
  });
}

static void start_shim_server_once(void) {
  int expected = 0;
  if (!atomic_compare_exchange_strong(&gShimServerStarted, &expected, 1)) {
    return;
  }

  @autoreleasepool {
    ApksimShimConfig *cfg = gShimConfig;
    if (!cfg) return;

    // Prevent AppNap / RunningBoard from suspending the process or defuncting sockets
    // while running headlessly or without user interaction.
    if (!gActivityToken) {
      NSActivityOptions opts = NSActivityUserInitiatedAllowingIdleSystemSleep |
                               NSActivityLatencyCritical;
      gActivityToken = [[NSProcessInfo processInfo] beginActivityWithOptions:opts
                                                                      reason:@"apksim control server"];
    }

    // Start the loopback control + binary FrameStream server after RunningBoard's
    // pre-launch socket teardown has completed and UIKit has initialized the app.
    NSString *controlSpec = env_string("APKSIM_IOS_CONTROL");
    int reqPort = 0;
    if (controlSpec.length > 0 && ![controlSpec isEqualToString:@"auto"]) {
      reqPort = atoi(controlSpec.UTF8String);
      if (reqPort < 0 || reqPort > 65535) reqPort = 0;
    }

    NSString *bindAddr = env_string("APKSIM_IOS_CONTROL_BIND");
    NSString *stateDir = env_string("APKSIM_IOS_STATE_DIR") ?: env_string("APKSIM_STATE");

    ApksimControlConfig ctrlCfg;
    memset(&ctrlCfg, 0, sizeof(ctrlCfg));
    ctrlCfg.port = reqPort;
    ctrlCfg.bind_addr = bindAddr.length > 0 ? bindAddr.UTF8String : "127.0.0.1";
    ctrlCfg.token_file = getenv("APKSIM_IOS_CONTROL_TOKEN_FILE");  // an empty path is refused
    ctrlCfg.announce_port = true;
    ctrlCfg.state_dir = stateDir.length > 0 ? stateDir.UTF8String : NULL;
    ctrlCfg.app_path = cfg.appPath.length > 0 ? cfg.appPath.UTF8String : NULL;
    ctrlCfg.device_name = cfg.deviceName.length > 0 ? cfg.deviceName.UTF8String : "iPhone";
    ctrlCfg.owner_name = "uikitmac";
    ctrlCfg.backend_name = "uikitmac";
    ctrlCfg.bundle_id = cfg.bundleId.length > 0 ? cfg.bundleId.UTF8String : NULL;

    ApksimBackend backend;
    memset(&backend, 0, sizeof(backend));
    backend.ctx = NULL;
    backend.handle_command = apksim_shim_controls_handle;
    backend.request_redraw = on_request_redraw;
    backend.on_stream_active = on_stream_active;

    gShimServer = apksim_server_start(&ctrlCfg, &backend);
    if (!gShimServer) {
      // Nobody could drive, see or stop the app.
      fprintf(stderr, "[apksim] exit 2: cannot start the control server (port %s)\n",
              controlSpec.length > 0 ? controlSpec.UTF8String : "auto");
      fflush(stderr);
      _exit(2);
    }

    if (cfg.dataDir.length > 0) {
      fprintf(stderr, "[apksim] data slot %s pid %d\n", cfg.dataDir.UTF8String, (int)getpid());
      fflush(stderr);
    }

    apksim_shim_capture_init(gShimServer, cfg.maxFps);

    // Install stderr tee after initial control port announcement so `[apksim]` lines
    // always pass through while app NSLog output can be toggled with `logcat on|off`.
    apksim_shim_controls_install_logcat();

    atexit(cleanup_at_exit);

    pthread_t watcher;
    if (pthread_create(&watcher, NULL, shutdown_watcher_thread, gShimServer) == 0) {
      pthread_detach(watcher);
    }

    // Handle --shot / --exit-after-first-frame if requested.
    schedule_first_frame_actions(cfg.initialShotPath, cfg.exitAfterFirstFrame);

    // Optional watchdog timeout (--timeout SECONDS).
    int timeoutSec = env_int("APKSIM_IOS_TIMEOUT", 0);
    if (timeoutSec > 0) {
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)timeoutSec * NSEC_PER_SEC),
                     dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
                       char reason[64];
                       snprintf(reason, sizeof(reason), "--timeout %d reached", timeoutSec);
                       end_app(124, reason);
                     });
    }
  }
}

static _Atomic int gShimServerSchedule = 0;

static void schedule_shim_server_after_geometry_settle(void) {
  int expected = 0;
  if (!atomic_compare_exchange_strong(&gShimServerSchedule, &expected, 1)) {
    return;
  }
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    // Apply initial window state and give macOS Catalyst up to ~200ms to commit
    // requestGeometryUpdateWithPreferences: so the very first `display` call sees
    // the phone preset instead of the default macOS scene size.
    for (int i = 0; i < 10; i++) {
      __block BOOL settled = NO;
      dispatch_sync(dispatch_get_main_queue(), ^{
        apksim_shim_controls_apply_initial_window_state();
        NSArray<UIWindow *> *wins = apksim_shim_all_windows(NO);
        UIWindow *primary = apksim_shim_key_window() ?: wins.firstObject;
        if (primary && primary.bounds.size.width >= 160.0 && primary.bounds.size.width <= 1200.0 &&
            primary.bounds.size.height >= 160.0) {
          settled = YES;
        }
      });
      if (settled) break;
      usleep(20000);  // 20ms
    }
    dispatch_async(dispatch_get_main_queue(), ^{
      start_shim_server_once();
    });
  });
}

// Registers a posix_spawn'd UIKitForMac process with LaunchServices before main() runs
// so launchservicesd immediately grants a RunningBoard RoleUserInteractiveNonFocal
// assertion. Without this, any app that touches RunningBoard-backed frameworks (such as
// BGTaskScheduler in SwiftUI App.init()) before UIApplicationMain() gets suspended
// indefinitely by runningboardd ("Suspending task.") mid-handshake.
static void register_with_launchservices_early(BOOL headless) {
#if defined(__APPLE__)
  void *appSvc = dlopen("/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices",
                        RTLD_LAZY | RTLD_LOCAL);
  if (!appSvc) return;
  typedef struct { uint32_t highLongOfPSN; uint32_t lowLongOfPSN; } ApksimPSN;
  typedef int32_t (*TransformProcessTypeFn)(const ApksimPSN *psn, uint32_t transformState);
  TransformProcessTypeFn transformFn = (TransformProcessTypeFn)dlsym(appSvc, "TransformProcessType");
  if (transformFn) {
    ApksimPSN psn = {0u, 2u};  // kCurrentProcess = 2
    // kProcessTransformToUIElementApplication (4) for headless/accessory,
    // kProcessTransformToForegroundApplication (1) for visible window mode.
    uint32_t mode = headless ? 4u : 1u;
    (void)transformFn(&psn, mode);
  }
#else
  (void)headless;
#endif
}

__attribute__((constructor))
static void apksim_ios_shim_init(void) {
  const char *gate = getenv("APKSIM_IOS_SHIM");
  if (!gate || strcmp(gate, "1") != 0) {
    return;
  }
  // Clear gate immediately so child processes spawned by the app never start a second server.
  unsetenv("APKSIM_IOS_SHIM");
  // Nor may the tools that this process starts (ditto, unzip) load it: with SIP off, as on hosted CI machines, dyld tries
  // and ends them.
  unsetenv("DYLD_INSERT_LIBRARIES");

  pid_t launcher = getppid();
  pthread_t watcher;
  if (launcher > 1 && pthread_create(&watcher, NULL, launcher_watcher_thread, (void *)(intptr_t)launcher) == 0) {
    pthread_detach(watcher);
  }

  @autoreleasepool {
    ApksimShimConfig *cfg = [[ApksimShimConfig alloc] init];
    cfg.dataDir = env_string("APKSIM_IOS_DATA_DIR");
    cfg.bundleId = env_string("APKSIM_IOS_BUNDLE_ID") ?: [[NSBundle mainBundle] bundleIdentifier];
    cfg.appPath = env_string("APKSIM_IOS_APP_PATH") ?: [[NSBundle mainBundle] bundlePath];
    cfg.deviceName = env_string("APKSIM_IOS_DEVICE") ?: @"iPhone";
    cfg.appearance = env_string("APKSIM_IOS_APPEARANCE");
    cfg.locale = env_string("APKSIM_IOS_LOCALE");
    cfg.timezone = env_string("APKSIM_IOS_TIMEZONE");
    cfg.windowMode = env_string("APKSIM_IOS_WINDOW");
    cfg.initialShotPath = env_string("APKSIM_IOS_SHOT");
    cfg.location = env_string("APKSIM_IOS_LOCATION");
    cfg.permissions = env_string("APKSIM_IOS_PERMISSIONS");
    cfg.biometrics = env_string("APKSIM_IOS_BIOMETRICS");
    cfg.headless = env_bool("APKSIM_IOS_HEADLESS");
    cfg.exitAfterFirstFrame = env_bool("APKSIM_IOS_EXIT_AFTER_FIRST_FRAME");
    cfg.maxFps = env_int("APKSIM_IOS_MAX_FPS", 60);
    gShimConfig = cfg;

    // 0. Check in with LaunchServices before main() so runningboardd never suspends
    //    the process if App.init() touches BGTaskScheduler / RunningBoardServices early.
    register_with_launchservices_early(cfg.headless ||
                                       [cfg.windowMode isEqualToString:@"hide"] ||
                                       [cfg.windowMode isEqualToString:@"hidden"] ||
                                       [cfg.windowMode isEqualToString:@"background"]);

    // 1. Install network proxy/CA and Metal capture hooks BEFORE main() runs.
    NSString *proxy = env_string("APKSIM_IOS_NET_PROXY");
    NSString *caCert = env_string("APKSIM_IOS_CA_CERT");
    BOOL noNetwork = env_bool("APKSIM_IOS_NO_NETWORK");
    apksim_shim_net_install(proxy, caCert, noNetwork);
    apksim_shim_capture_install_hooks();

    // 2. Apply initial timezone & locale before the app reads them.
    if (cfg.timezone.length > 0) {
      NSTimeZone *tz = [NSTimeZone timeZoneWithName:cfg.timezone];
      if (tz) [NSTimeZone setDefaultTimeZone:tz];
    }
    apksim_shim_controls_apply_launch_locale(cfg.locale);

    apksim_shim_controls_init(cfg);
    apksim_shim_controls_install_service_hooks();

    // 3. Observe app/scene lifecycle to apply initial appearance/size/window policy
    //    and bind the control server AFTER RunningBoard's launch-time socket reset
    //    and initial Catalyst geometry resize.
    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UISceneWillConnectNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
                  (void)note;
                  apksim_shim_controls_install_service_hooks();
                  apksim_shim_controls_apply_initial_window_state();
                }];
    [nc addObserverForName:UIApplicationDidFinishLaunchingNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
                  (void)note;
                  dispatch_async(dispatch_get_main_queue(), ^{
                    apksim_shim_controls_install_service_hooks();
                    apksim_shim_controls_apply_initial_window_state();
                    schedule_shim_server_after_geometry_settle();
                  });
                }];
    [nc addObserverForName:UISceneDidActivateNotification
                    object:nil
                     queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification * _Nonnull note) {
                  (void)note;
                  apksim_shim_controls_apply_initial_window_state();
                  schedule_shim_server_after_geometry_settle();
                }];

    // Fallback in case UIKit activates the scene before observers attach or never posts them.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1500 * NSEC_PER_MSEC)),
                   dispatch_get_main_queue(), ^{
                     apksim_shim_controls_apply_initial_window_state();
                     schedule_shim_server_after_geometry_settle();
                   });
  }
}
