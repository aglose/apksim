// Lightweight iOS Simulator injected shim (libapksim_ios_sim_shim.dylib).
// Injected via SIMCTL_CHILD_DYLD_INSERT_LIBRARIES into user apps launched by apksim-ios-coresim.
// Provides:
//   1. In-process NSURLSessionConfiguration proxy/CA swizzling so --ios-net-proxy intercepts
//      100% of HTTP(S) traffic including 127.0.0.1 loopback URLs on iOS Simulator.
//   2. Live UIKit + SwiftUI + Compose accessibility tree inspection (nodes / viewtree / tap-text)
//      over an ephemeral loopback TCP port so headless coresim has full AXChildren parity with
//      uikitmac even when CoreSimulatorBridge runs without Simulator.app.
#import <Foundation/Foundation.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

#import "../uikitmac/shim_net.h"
#import "../uikitmac/shim_tree.h"

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static int gSimShimListenFd = -1;
static _Atomic int gSimShimStarted = 0;
static BOOL gNetHooked = NO;

static NSString *sim_env_str(const char *name) {
  const char *v = getenv(name);
  if (!v || !*v) return nil;
  return [NSString stringWithUTF8String:v];
}

static void sim_write_all(int fd, const char *buf, size_t len) {
  size_t off = 0;
  while (off < len) {
    ssize_t n = write(fd, buf + off, len - off);
    if (n > 0) {
      off += (size_t)n;
    } else if (n < 0 && errno == EINTR) {
      continue;
    } else {
      break;
    }
  }
}

// `activity`: the class of the view controller on top, as handle_activity() in uikitmac/shim_controls.m gives it.
static NSString *sim_handle_activity(void) {
  __block NSString *name = @"none";
  dispatch_sync(dispatch_get_main_queue(), ^{
    UIWindow *win = apksim_shim_key_window();
    if (!win) return;
    UIViewController *vc = win.rootViewController;
    for (UIViewController *next = vc; next != nil;) {
      vc = next;
      next = vc.presentedViewController;
      if (!next && [vc isKindOfClass:[UINavigationController class]]) {
        next = ((UINavigationController *)vc).topViewController;
      } else if (!next && [vc isKindOfClass:[UITabBarController class]]) {
        next = ((UITabBarController *)vc).selectedViewController;
      }
    }
    name = NSStringFromClass([(vc ?: (id)win) class]);
  });
  return name;
}

static NSString *sim_handle_line(NSString *raw) {
  NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet newlineCharacterSet]];
  if (line.length == 0) return @"error: empty";
  if ([line isEqualToString:@"ping"]) return @"pong";
  if ([line isEqualToString:@"viewtree"]) {
    // In lines, as `viewtree FILE` writes them: sim_controls.m joins those of a reply.
    return apksim_shim_tree_viewtree_lines() ?: @"";
  }
  if ([line isEqualToString:@"activity"]) return sim_handle_activity();
  if ([line isEqualToString:@"nodes"] || [line hasPrefix:@"nodes "]) {
    NSArray<NSString *> *parts = [line componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    BOOL treeMode = NO, includeAll = NO, includeIds = NO;
    for (NSUInteger i = 1; i < parts.count; i++) {
      NSString *tok = parts[i];
      if ([tok isEqualToString:@"tree"]) treeMode = YES;
      else if ([tok isEqualToString:@"all"]) includeAll = YES;
      else if ([tok isEqualToString:@"ids"]) includeIds = YES;
    }
    return apksim_shim_tree_nodes(treeMode, includeAll, includeIds) ?: @"";
  }
  if ([line hasPrefix:@"tap-text "]) {
    NSString *query = [line substringFromIndex:9];
    return apksim_shim_tree_tap_text(query) ?: @"not found";
  }
  if ([line hasPrefix:@"tap-id "]) {
    NSString *resId = [line substringFromIndex:7];
    return apksim_shim_tree_tap_id(resId) ?: @"not found";
  }
  if ([line isEqualToString:@"shake"]) {
    dispatch_sync(dispatch_get_main_queue(), ^{
      UIWindow *win = apksim_shim_key_window();
      if (!win) return;
      // Deliver once to the topmost presented view controller (or root VC, else window): UIKit's
      // responder chain forwards up to the window automatically, so calling both would fire twice.
      UIViewController *vc = win.rootViewController;
      while (vc.presentedViewController) vc = vc.presentedViewController;
      UIResponder *target = (UIResponder *)vc ?: (UIResponder *)win;
      [target motionEnded:UIEventSubtypeMotionShake withEvent:nil];
    });
    return @"ok";
  }
  if ([line hasPrefix:@"animscale "]) {
    double scale = [line substringFromIndex:10].doubleValue;
    float speed = (scale <= 0.0) ? 1000.0f : (float)(1.0 / scale);  // as in uikitmac/shim_controls.m
    dispatch_sync(dispatch_get_main_queue(), ^{
      for (UIWindow *w in apksim_shim_all_windows(NO)) w.layer.speed = speed;
    });
    return @"ok";
  }
  if ([line isEqualToString:@"network"] || [line hasPrefix:@"network "]) {
    NSArray<NSString *> *parts = [line componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    NSMutableArray<NSString *> *args = [NSMutableArray array];
    for (NSString *p in parts) {
      if (p.length > 0) [args addObject:p];
    }
    if (!gNetHooked && args.count > 1) return @"error: no network hooks";
    return apksim_shim_net_command(args) ?: @"ok";
  }
  return @"error: unknown";
}

static void *sim_shim_server_thread(void *arg) {
  (void)arg;
  int lfd = gSimShimListenFd;
  while (lfd >= 0) {
    struct sockaddr_in peer;
    socklen_t plen = sizeof(peer);
    int cfd = accept(lfd, (struct sockaddr *)&peer, &plen);
    if (cfd < 0) {
      if (errno == EINTR) continue;
      break;
    }
    @autoreleasepool {
      struct timeval tv;
      tv.tv_sec = 2;
      tv.tv_usec = 0;
#ifdef SO_NOSIGPIPE
      // The runner stops waiting for a slow reply: that must not kill the app.
      int one = 1;
      (void)setsockopt(cfd, SOL_SOCKET, SO_NOSIGPIPE, &one, sizeof(one));
#endif
      (void)setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
      (void)setsockopt(cfd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

      char buf[4096];
      size_t used = 0;
      while (used + 1 < sizeof(buf)) {
        ssize_t n = read(cfd, buf + used, sizeof(buf) - 1 - used);
        if (n <= 0) break;
        used += (size_t)n;
        if (memchr(buf, '\n', used) != NULL) break;
      }
      buf[used] = '\0';
      NSString *req = [NSString stringWithUTF8String:buf] ?: @"";
      NSString *resp = sim_handle_line(req);
      // Encode multiline responses onto one wire line using '\x1e' only when not already one-line,
      // or send raw UTF-8 terminated by EOF so viewtree keeps exact newlines.
      const char *utf8 = resp.UTF8String ?: "";
      sim_write_all(cfd, utf8, strlen(utf8));
    }
    close(cfd);
  }
  return NULL;
}

static void start_sim_shim_server(const char *portFile) {
  int expected = 0;
  if (!atomic_compare_exchange_strong(&gSimShimStarted, &expected, 1)) return;

  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return;
  int one = 1;
  (void)setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one));

  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  addr.sin_port = 0;
  if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0 || listen(fd, 8) != 0) {
    close(fd);
    return;
  }

  socklen_t alen = sizeof(addr);
  if (getsockname(fd, (struct sockaddr *)&addr, &alen) != 0) {
    close(fd);
    return;
  }
  int port = ntohs(addr.sin_port);
  gSimShimListenFd = fd;

  if (portFile && portFile[0]) {
    char tmpPath[1024];
    snprintf(tmpPath, sizeof(tmpPath), "%s.tmp.%d", portFile, (int)getpid());
    FILE *f = fopen(tmpPath, "w");
    if (f) {
      fprintf(f, "%d\n", port);
      fclose(f);
      (void)rename(tmpPath, portFile);
    }
  }

  pthread_t th;
  if (pthread_create(&th, NULL, sim_shim_server_thread, NULL) == 0) {
    pthread_detach(th);
  }
}

__attribute__((constructor))
static void apksim_ios_sim_shim_init(void) {
  const char *gate = getenv("APKSIM_SIM_SHIM");
  if (!gate || strcmp(gate, "1") != 0) return;
  unsetenv("APKSIM_SIM_SHIM");

  @autoreleasepool {
    NSString *proxy = sim_env_str("APKSIM_IOS_NET_PROXY");
    NSString *caCert = sim_env_str("APKSIM_IOS_CA_CERT");
    const char *noNetEnv = getenv("APKSIM_IOS_NO_NETWORK");
    BOOL noNet = (noNetEnv && (strcmp(noNetEnv, "1") == 0 || strcasecmp(noNetEnv, "true") == 0));
    if (proxy.length > 0 || caCert.length > 0 || noNet) {
      apksim_shim_net_install(proxy, caCert, noNet);
      gNetHooked = YES;
    }
    const char *portFile = getenv("APKSIM_SIM_PORT_FILE");
    start_sim_shim_server(portFile);
  }
}
