// Single-process Apple Silicon iOS-on-Mac (UIKitForMac) launcher: `apksim-ios-uikitmac`.
// Verifies arm64 macOS host, wraps and ad-hoc signs an unencrypted arm64 PLATFORM_IOS .ipa,
// and launches its executable directly as one macOS process with DYLD_INSERT_LIBRARIES
// pointing at libapksim_ios_shim.dylib (zero launchd_sim / SpringBoard overhead).
#import <Foundation/Foundation.h>

#import "codesign.h"
#import "wrapper.h"
#include "../common/ios_archive.h"

#include <crt_externs.h>
#include <errno.h>
#include <limits.h>
#include <mach-o/dyld.h>
#include <signal.h>
#include <spawn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <unistd.h>

static volatile sig_atomic_t gStopSignal = 0;
static volatile sig_atomic_t gTimedOut = 0;
static char gTimeoutLine[64];

static void on_termination_signal(int sig) {
  gStopSignal = sig;
}

static void on_timeout(int sig) {
  (void)sig;
  gTimedOut = 1;
}

// Before there is an app to stop.
static void on_timeout_while_preparing(int sig) {
  (void)sig;
  (void)!write(STDERR_FILENO, gTimeoutLine, strlen(gTimeoutLine));
  _exit(124);
}

static void on_child_change(int sig) {
  (void)sig;  // only ends sigsuspend()
}

static void set_handler(int sig, void (*handler)(int)) {
  struct sigaction sa;
  memset(&sa, 0, sizeof(sa));
  sa.sa_handler = handler;
  sigemptyset(&sa.sa_mask);
  sigaction(sig, &sa, NULL);
}

// Verifies this host is Apple Silicon (arm64) macOS capable of native PLATFORM_IOS execution.
static BOOL verify_apple_silicon_host(NSString **reasonOut) {
  struct utsname u;
  if (uname(&u) != 0 || strcmp(u.sysname, "Darwin") != 0) {
    if (reasonOut) *reasonOut = @"uikitmac backend requires macOS on Apple Silicon (arm64)";
    return NO;
  }

  int hasArm64 = 0;
  size_t len = sizeof(hasArm64);
  if (sysctlbyname("hw.optional.arm64", &hasArm64, &len, NULL, 0) != 0) {
    hasArm64 = (strcmp(u.machine, "arm64") == 0) ? 1 : 0;
  }
  if (!hasArm64) {
    if (reasonOut) {
      *reasonOut = [NSString stringWithFormat:
          @"uikitmac backend requires an Apple Silicon (arm64) Mac (detected %s). "
           "Use `--ios-backend coresim` for iOS Simulator builds.",
          u.machine];
    }
    return NO;
  }
  return YES;
}

// Locates libapksim_ios_shim.dylib via APKSIM_IOS_SHIM_PATH, sibling to this binary, or APKSIM_ROOT.
static NSString *locate_shim_dylib(void) {
  NSFileManager *fm = [NSFileManager defaultManager];

  const char *override = getenv("APKSIM_IOS_SHIM_PATH");
  if (override && *override) {
    NSString *p = [NSString stringWithUTF8String:override];
    if ([fm isReadableFileAtPath:p]) return p;
  }

  uint32_t sz = 0;
  (void)_NSGetExecutablePath(NULL, &sz);
  if (sz > 0) {
    char *raw = malloc(sz + 1);
    if (raw) {
      if (_NSGetExecutablePath(raw, &sz) == 0) {
        char real[PATH_MAX];
        if (realpath(raw, real)) {
          NSString *execPath = [fm stringWithFileSystemRepresentation:real length:strlen(real)];
          NSString *dir = [execPath stringByDeletingLastPathComponent];
          NSString *candidate = [dir stringByAppendingPathComponent:@"libapksim_ios_shim.dylib"];
          if ([fm isReadableFileAtPath:candidate]) {
            free(raw);
            return candidate;
          }
        }
      }
      free(raw);
    }
  }

  const char *root = getenv("APKSIM_ROOT");
  if (root && *root) {
    NSString *p = [[NSString stringWithUTF8String:root]
        stringByAppendingPathComponent:@"work/runtime/libapksim_ios_shim.dylib"];
    if ([fm isReadableFileAtPath:p]) return p;
  }
  return nil;
}

// Builds a child envp array inheriting the current process environment plus `overrides`.
// Caller must free each string and the returned array.
static char **build_child_envp(NSDictionary<NSString *, NSString *> *overrides) {
  NSMutableDictionary<NSString *, NSString *> *merged = [NSMutableDictionary dictionary];
  char **curEnv = *_NSGetEnviron();
  if (curEnv) {
    for (char **p = curEnv; *p != NULL; p++) {
      const char *eq = strchr(*p, '=');
      if (!eq) continue;
      NSString *k = [[NSString alloc] initWithBytes:*p
                                             length:(NSUInteger)(eq - *p)
                                           encoding:NSUTF8StringEncoding];
      NSString *v = [NSString stringWithUTF8String:eq + 1];
      if (!k || !v) continue;
      // Do not leak stale injection/apksim shim settings into the wrapped process.
      if ([k isEqualToString:@"DYLD_INSERT_LIBRARIES"] || [k hasPrefix:@"APKSIM_IOS_"]) {
        continue;
      }
      merged[k] = v;
    }
  }
  for (NSString *k in overrides) {
    merged[k] = overrides[k];
  }

  NSUInteger count = merged.count;
  char **envp = calloc(count + 1, sizeof(char *));
  if (!envp) return NULL;

  NSUInteger idx = 0;
  for (NSString *k in merged) {
    NSString *entry = [NSString stringWithFormat:@"%@=%@", k, merged[k]];
    envp[idx] = strdup(entry.UTF8String);
    if (!envp[idx]) {
      for (NSUInteger j = 0; j < idx; j++) free(envp[j]);
      free(envp);
      return NULL;
    }
    idx++;
  }
  envp[idx] = NULL;
  return envp;
}

static void free_str_array(char **arr) {
  if (!arr) return;
  for (size_t i = 0; arr[i] != NULL; i++) free(arr[i]);
  free(arr);
}

static void print_usage(void) {
  fprintf(stderr,
          "Usage: apksim-ios-uikitmac [options] <app.ipa|app.app.zip|app.app>\n"
          "Options:\n"
          "  --state DIR                   State/cache directory (or APKSIM_STATE)\n"
          "  --control PORT|auto           Loopback TCP control port (default: auto)\n"
          "  --control-bind ADDR           Bind address (default: 127.0.0.1)\n"
          "  --control-token-file PATH     Control auth token file\n"
          "  --headless                    Hide window / keep non-activating\n"
          "  --window MODE                 front|background|hide|minimize\n"
          "  --fresh                       Rebuild wrapped bundle and clear app data slot\n"
          "  --data-slots NAME|DIR/        Named data slot (STATE/cache/data/<id>/NAME-N), or a data directory root\n"
          "  --ios-device NAME / --device  Initial window size preset (e.g. 'iPhone 16 Pro', WxH)\n"
          "  --ios-net-proxy HOST:PORT     Loopback HTTP/HTTPS proxy endpoint\n"
          "  --ios-ca-cert PATH            PEM root CA cert for HTTPS interception\n"
          "  --appearance dark|light       Initial user interface style\n"
          "  --locale TAG                  Initial locale (e.g. fr-FR)\n"
          "  --timezone ZONE               Initial IANA timezone\n"
          "  --max-fps N                   Capture frame rate cap (1..120)\n"
          "  --no-network                  Start with app HTTP/HTTPS blocked\n"
          "  --shot PATH                   Capture first-frame screenshot to PATH\n"
          "  --exit-after-first-frame      Exit after first visible frame\n"
          "  --timeout SECONDS             Exit with 124 after SECONDS, whatever the app is doing\n");
}

int main(int argc, char **argv) {
  @autoreleasepool {
    NSString *hostErr = nil;
    if (!verify_apple_silicon_host(&hostErr)) {
      fprintf(stderr, "[apksim] error: %s\n", hostErr.UTF8String);
      return 2;
    }

    NSString *stateDir = nil;
    NSString *controlSpec = @"auto";
    NSString *controlBind = nil;
    NSString *controlTokenFile = nil;
    NSString *dataSlotsDir = nil;
    NSString *deviceName = nil;
    NSString *netProxy = nil;
    NSString *caCert = nil;
    NSString *appearance = nil;
    NSString *locale = nil;
    NSString *timezone = nil;
    NSString *location = nil;
    NSString *permissions = nil;
    NSString *biometrics = nil;
    NSString *windowMode = nil;
    NSString *shotPath = nil;
    NSString *maxFps = nil;
    NSString *timeoutSec = nil;
    BOOL headless = NO;
    BOOL fresh = NO;
    BOOL noNetwork = NO;
    BOOL exitAfterFirst = NO;
    NSString *targetPath = nil;

    const char *envState = getenv("APKSIM_STATE");
    if (envState && *envState) {
      stateDir = [NSString stringWithUTF8String:envState];
    }

    for (int i = 1; i < argc; i++) {
      const char *a = argv[i];
      if (strcmp(a, "--help") == 0 || strcmp(a, "-h") == 0) {
        print_usage();
        return 0;
      } else if (strcmp(a, "--state") == 0 && i + 1 < argc) {
        stateDir = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--control") == 0 && i + 1 < argc) {
        controlSpec = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--control-bind") == 0 && i + 1 < argc) {
        controlBind = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--control-token-file") == 0 && i + 1 < argc) {
        controlTokenFile = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--headless") == 0) {
        headless = YES;
      } else if (strcmp(a, "--window") == 0 && i + 1 < argc) {
        windowMode = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--fresh") == 0) {
        fresh = YES;
      } else if (strcmp(a, "--data-slots") == 0 && i + 1 < argc) {
        dataSlotsDir = [NSString stringWithUTF8String:argv[++i]];
      } else if ((strcmp(a, "--ios-device") == 0 || strcmp(a, "--device") == 0) && i + 1 < argc) {
        deviceName = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--ios-backend") == 0 && i + 1 < argc) {
        i++;  // Already dispatched to uikitmac.
      } else if ((strcmp(a, "--ios-profile") == 0 || strcmp(a, "--ios-keep") == 0) && i + 1 < argc) {
        i++;  // Diet/full profile applies to CoreSimulator only; accepted as no-op.
      } else if (strcmp(a, "--ios-net-proxy") == 0 && i + 1 < argc) {
        netProxy = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--ios-ca-cert") == 0 && i + 1 < argc) {
        caCert = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--appearance") == 0 && i + 1 < argc) {
        appearance = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--locale") == 0 && i + 1 < argc) {
        locale = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--timezone") == 0 && i + 1 < argc) {
        timezone = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--location") == 0 && i + 1 < argc) {
        location = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--permissions") == 0 && i + 1 < argc) {
        permissions = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--biometrics") == 0 && i + 1 < argc) {
        biometrics = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--max-fps") == 0 && i + 1 < argc) {
        maxFps = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--no-network") == 0) {
        noNetwork = YES;
      } else if (strcmp(a, "--timeout") == 0 && i + 1 < argc) {
        timeoutSec = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--shot") == 0 && i + 1 < argc) {
        shotPath = [NSString stringWithUTF8String:argv[++i]];
      } else if (strcmp(a, "--exit-after-first-frame") == 0) {
        exitAfterFirst = YES;
      } else if (a[0] == '-') {
        fprintf(stderr, "[apksim] uikitmac: ignoring unknown option: %s\n", a);
      } else {
        targetPath = [NSString stringWithUTF8String:a];
      }
    }

    if (targetPath.length == 0) {
      print_usage();
      return 2;
    }

    int timeoutSeconds = timeoutSec.intValue;
    if (timeoutSeconds > 0) {
      snprintf(gTimeoutLine, sizeof(gTimeoutLine), "[apksim] exit 124: --timeout %d reached\n", timeoutSeconds);
      set_handler(SIGALRM, on_timeout_while_preparing);
      alarm((unsigned)timeoutSeconds);
    }

    if (stateDir.length == 0) {
      stateDir = [NSHomeDirectory() stringByAppendingPathComponent:@".local/state/apksim"];
    }
    // They become the app's HOME, which must not depend on the folder it is in.
    stateDir = [NSURL fileURLWithPath:stateDir].path;
    if ([dataSlotsDir containsString:@"/"]) dataSlotsDir = [NSURL fileURLWithPath:dataSlotsDir].path;

    NSString *shimPath = locate_shim_dylib();
    if (shimPath.length == 0) {
      fprintf(stderr,
              "[apksim] error: libapksim_ios_shim.dylib not found. Run `scripts/build-native.sh` to build it.\n");
      return 2;
    }

    NSError *err = nil;
    if (!apksim_codesign_ensure_dylib_signed(shimPath, &err)) {
      fprintf(stderr, "[apksim] error: %s\n", err.localizedDescription.UTF8String);
      return 2;
    }

    ApksimWrappedBundle *wrapped = apksim_wrapper_prepare(targetPath, stateDir, dataSlotsDir, fresh, &err);
    if (!wrapped) {
      fprintf(stderr, "[apksim] error: %s\n",
              err.localizedDescription ? err.localizedDescription.UTF8String : "failed to prepare iOS app bundle");
      return 2;
    }

    char realTargetBuf[PATH_MAX];
    NSString *resolvedTargetPath = targetPath;
    if (realpath(targetPath.fileSystemRepresentation, realTargetBuf)) {
      resolvedTargetPath = [[NSFileManager defaultManager]
          stringWithFileSystemRepresentation:realTargetBuf length:strlen(realTargetBuf)];
    }

    // Build APKSIM_IOS_* environment variables per docs/internals/ios-protocol.md Section 5.
    NSMutableDictionary<NSString *, NSString *> *envOverrides = [NSMutableDictionary dictionary];
    envOverrides[@"DYLD_INSERT_LIBRARIES"] = shimPath;
    envOverrides[@"APKSIM_IOS_SHIM"] = @"1";
    envOverrides[@"APKSIM_IOS_CONTROL"] = controlSpec ?: @"auto";
    envOverrides[@"APKSIM_IOS_STATE_DIR"] = stateDir;
    envOverrides[@"APKSIM_IOS_DATA_DIR"] = wrapped.dataDir;
    envOverrides[@"APKSIM_IOS_BUNDLE_ID"] = wrapped.bundleId;
    envOverrides[@"APKSIM_IOS_APP_PATH"] = resolvedTargetPath;
    envOverrides[@"APKSIM_IOS_HEADLESS"] = headless ? @"1" : @"0";
    envOverrides[@"APKSIM_IOS_NO_NETWORK"] = noNetwork ? @"1" : @"0";
    envOverrides[@"APKSIM_IOS_EXIT_AFTER_FIRST_FRAME"] = exitAfterFirst ? @"1" : @"0";

    // Redirect container home/tmp into the app's apksim data slot so --fresh, export-data,
    // and import-data isolate app storage completely from the host user's $HOME.
    envOverrides[@"HOME"] = wrapped.dataDir;
    envOverrides[@"CFFIXED_USER_HOME"] = wrapped.dataDir;
    envOverrides[@"TMPDIR"] = [wrapped.dataDir stringByAppendingPathComponent:@"tmp"];

    if (controlBind.length > 0) envOverrides[@"APKSIM_IOS_CONTROL_BIND"] = controlBind;
    if (controlTokenFile) envOverrides[@"APKSIM_IOS_CONTROL_TOKEN_FILE"] = controlTokenFile;
    if (deviceName.length > 0) envOverrides[@"APKSIM_IOS_DEVICE"] = deviceName;
    if (netProxy.length > 0) envOverrides[@"APKSIM_IOS_NET_PROXY"] = netProxy;
    if (caCert.length > 0) envOverrides[@"APKSIM_IOS_CA_CERT"] = caCert;
    if (appearance.length > 0) envOverrides[@"APKSIM_IOS_APPEARANCE"] = appearance;
    if (locale.length > 0) envOverrides[@"APKSIM_IOS_LOCALE"] = locale;
    if (timezone.length > 0) envOverrides[@"APKSIM_IOS_TIMEZONE"] = timezone;
    if (location.length > 0) envOverrides[@"APKSIM_IOS_LOCATION"] = location;
    if (permissions.length > 0) envOverrides[@"APKSIM_IOS_PERMISSIONS"] = permissions;
    if (biometrics.length > 0) envOverrides[@"APKSIM_IOS_BIOMETRICS"] = biometrics;
    if (windowMode.length > 0) envOverrides[@"APKSIM_IOS_WINDOW"] = windowMode;
    if (shotPath.length > 0) envOverrides[@"APKSIM_IOS_SHOT"] = shotPath;
    if (maxFps.length > 0) envOverrides[@"APKSIM_IOS_MAX_FPS"] = maxFps;
    if (timeoutSec.length > 0) envOverrides[@"APKSIM_IOS_TIMEOUT"] = timeoutSec;

    char **childEnvp = build_child_envp(envOverrides);
    if (!childEnvp) {
      fprintf(stderr, "[apksim] error: out of memory building child environment\n");
      return 1;
    }

    const char *execFs = wrapped.executablePath.fileSystemRepresentation;
    char *childArgv[2] = {(char *)execFs, NULL};

    // Blocked except inside sigsuspend() below, so that one which arrives around the spawn is not missed.
    sigset_t handled, inherited, waiting;
    sigemptyset(&handled);
    int sigs[] = {SIGINT, SIGTERM, SIGHUP, SIGALRM, SIGCHLD};
    for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++) sigaddset(&handled, sigs[i]);
    sigprocmask(SIG_BLOCK, &handled, &inherited);
    waiting = inherited;
    for (size_t i = 0; i < sizeof(sigs) / sizeof(sigs[0]); i++) sigdelset(&waiting, sigs[i]);
    set_handler(SIGINT, on_termination_signal);
    set_handler(SIGTERM, on_termination_signal);
    struct sigaction hup;
    if (sigaction(SIGHUP, NULL, &hup) == 0 && hup.sa_handler != SIG_IGN) {  // not under nohup
      set_handler(SIGHUP, on_termination_signal);
    }
    set_handler(SIGCHLD, on_child_change);
    if (timeoutSeconds > 0) set_handler(SIGALRM, on_timeout);

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETSIGMASK);
    posix_spawnattr_setsigmask(&attr, &inherited);

    // Spawn the wrapped iOS executable directly as one single macOS process, inheriting
    // stdin/stdout/stderr so `[apksim] control port N` reaches Serve/Beam/CLI immediately.
    pid_t pid = 0;
    int rc = posix_spawn(&pid, execFs, NULL, &attr, childArgv, childEnvp);
    posix_spawnattr_destroy(&attr);
    free_str_array(childEnvp);

    if (rc != 0) {
      fprintf(stderr, "[apksim] error: failed to launch %s: %s\n", execFs, strerror(rc));
      return 1;
    }

    int status = 0;
    BOOL timedOut = NO;
    for (;;) {
      pid_t w = waitpid(pid, &status, WNOHANG);
      if (w == pid || (w < 0 && errno != EINTR)) break;
      if (gStopSignal == 0 && !gTimedOut) {
        sigsuspend(&waiting);
        continue;
      }
      timedOut = gStopSignal == 0;
      // Graceful shutdown window (up to 2s) before escalating to SIGKILL.
      kill(pid, SIGTERM);
      BOOL exited = NO;
      for (int tries = 0; tries < 80; tries++) {
        usleep(25000);
        pid_t poll = waitpid(pid, &status, WNOHANG);
        if (poll == pid) {
          exited = YES;
          break;
        }
      }
      if (!exited) {
        kill(pid, SIGKILL);
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {}
      }
      break;
    }

    // Clean up discovery directory <stateDir>/tmp/<childPid> if the child crashed before atexit ran.
    NSString *discDir = [[stateDir stringByAppendingPathComponent:@"tmp"]
        stringByAppendingPathComponent:[NSString stringWithFormat:@"%d", (int)pid]];
    if ([[NSFileManager defaultManager] fileExistsAtPath:discDir]) {
      (void)apksim_remove_tree(discDir.fileSystemRepresentation);
    }

    if (timedOut) {
      fprintf(stderr, "%s", gTimeoutLine);
      fflush(stderr);
      return 124;
    }
    if (gStopSignal != 0) {
      fprintf(stderr, "[apksim] exit 0: interrupted (signal %d)\n", (int)gStopSignal);
      fflush(stderr);
      return 0;
    }
    if (WIFEXITED(status)) {
      return WEXITSTATUS(status);
    }
    if (WIFSIGNALED(status)) {
      int sig = WTERMSIG(status);
      fprintf(stderr, "[apksim] exit %d: terminated by signal %d\n", 128 + sig, sig);
      fflush(stderr);
      return 128 + sig;
    }
    return 1;
  }
}
