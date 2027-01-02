#!/usr/bin/env python3
"""How a uikitmac app's process ends, on Linux: status and exit line of --timeout, quit and the app's own exit().

Stopping the control server wakes the thread that waits for `quit`, so the thread that ends the process and that one
race. This cuts the functions that decide it out of native/ios/uikitmac/shim_init.m, builds them with the real
ios_protocol.c and stand-ins for the UIKit side, and ends a process in each way. The same with shim_controls.m's
stderr, which a thread of the process writes on: what an app prints before it aborts, traps or quits has to come out.
Needs clang.
"""
import re
import shutil
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SHIM = ROOT / "native/ios/uikitmac/shim_init.m"
CONTROLS = ROOT / "native/ios/uikitmac/shim_controls.m"

HARNESS = r"""
#include "ios_protocol.h"
#include <arpa/inet.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>
typedef signed char BOOL;
#define YES 1
#define NO 0
static ApksimServer *gShimServer;
static _Atomic int gShimCleanedUp;
static void apksim_shim_capture_shutdown(void) {}
static void apksim_shim_controls_shutdown(void) {}
static void apksim_shim_controls_copy_quit_reason(char *b, size_t n) { snprintf(b, n, "quit command"); }
@CUT@
static _Atomic int in_command;
static int command(void *ctx, const char *line, int argc, char **argv, char *r, size_t n, char **heap) {
  (void)ctx; (void)line; (void)argc; (void)argv; (void)r; (void)n; (void)heap;
  atomic_store(&in_command, 1);
  for (;;) pause();
}
int main(int argc, char **argv) {
  (void)argc;
  ApksimControlConfig cfg = {.bind_addr = "127.0.0.1"};
  ApksimBackend backend = {.handle_command = command};
  if (!(gShimServer = apksim_server_start(&cfg, &backend))) return 99;
  int port = apksim_server_port(gShimServer);
  atexit(cleanup_at_exit);
  pthread_t t;
  pthread_create(&t, NULL, shutdown_watcher_thread, gShimServer);
  if (!strcmp(argv[1], "quit")) { apksim_server_stop(gShimServer); for (;;) pause(); }
  if (!strcmp(argv[1], "hung")) {
    struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons((uint16_t)port)};
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (connect(fd, (struct sockaddr *)&a, sizeof(a)) != 0 || write(fd, "tap 1 1\n", 8) != 8) return 98;
    while (!atomic_load(&in_command)) usleep(1000);
  }
  if (!strcmp(argv[1], "exit")) exit(7);
  end_app(124, "--timeout 1 reached");
  for (;;) pause();
}
"""


# The app side of the stderr check: many lines at once, the last without a newline, and then the end.
STDERR_HARNESS = r"""
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
typedef signed char BOOL;
static _Atomic int gLogcatEnabled = 1;
static _Atomic int gLogcatInstalled = 0;
static int gOrigStderrFd = -1;
static int gLogPipeReadFd = -1;
static pthread_t gLogThread;
static _Atomic int gLogDrained = 0;
@CUT@
static void own_handler(int sig) { (void)sig; _exit(42); }
int main(int argc, char **argv) {
  (void)argc;
  if (!strcmp(argv[1], "handler")) signal(SIGABRT, own_handler);
  apksim_shim_controls_install_logcat();
  for (int i = 0; i < 200; i++) fprintf(stderr, "line %d\n", i);
  fprintf(stderr, "why it ends");
  fflush(stderr);
  if (!strcmp(argv[1], "trap")) raise(SIGTRAP);
  if (!strcmp(argv[1], "quit")) { apksim_shim_controls_shutdown(); _exit(0); }
  abort();
}
"""


def cut(source: Path, names: "tuple[str, ...]") -> str:
    text, out = source.read_text(encoding="utf-8"), []
    for name in names:
        m = re.search(rf"^(?:static|void) [^\n;]*\b{name}\([^\n]*\{{\n.*?^\}}\n", text, re.M | re.S)
        if not m:
            raise SystemExit(f"ios-shim-exit-check: {name} is not in {source.name}")
        out.append(m.group(0))
    return "\n".join(out)


def check_stderr(td: str) -> int:
    failed = 0
    src, exe = Path(td, "stderr.c"), Path(td, "stderr")
    functions = ("write_all_fd", "logcat_tee_thread", "drain_logcat", "on_abort_signal", "install_abort_handlers",
                 "apksim_shim_controls_install_logcat", "apksim_shim_controls_shutdown")
    src.write_text(STDERR_HARNESS.replace("@CUT@", cut(CONTROLS, functions)), encoding="utf-8")
    subprocess.run(["clang", "-O1", "-g", "-D_GNU_SOURCE", "-pthread", str(src), "-o", str(exe)], check=True)
    for how, status, complete in (("abort", -signal.SIGABRT, True), ("trap", -signal.SIGTRAP, True), ("quit", 0, True),
                                  ("handler", 42, False)):  # a handler the app has stays, whatever it loses
        bad = []
        for _ in range(20):
            r = subprocess.run([str(exe), how], capture_output=True, text=True, timeout=20, stdin=subprocess.DEVNULL)
            lines = r.stderr.split("\n")
            if r.returncode != status or complete and (len(lines) != 201 or lines[-1] != "why it ends"):
                bad.append(f"status {r.returncode}, {len(lines)} lines, the last {lines[-1]!r}")
        print(f"{'FAIL' if bad else 'ok  '} stderr, {how}: {20 - len(bad)}/20 end with {status}"
              + (" and every line" if complete else "") + (f" ({bad[0]})" if bad else ""))
        failed += bool(bad)
    return failed


def main() -> int:
    if not shutil.which("clang"):
        print("ios-shim-exit-check: clang is not installed", file=sys.stderr)
        return 2
    failed = 0
    with tempfile.TemporaryDirectory(prefix="apksim-ios-shim-exit-") as td:
        src, exe = Path(td, "t.c"), Path(td, "t")
        functions = ("shim_cleanup_once", "cleanup_at_exit", "end_app", "shutdown_watcher_thread")
        src.write_text(HARNESS.replace("@CUT@", cut(SHIM, functions)), encoding="utf-8")
        common = ROOT / "native/ios/common"
        # No frame is pushed, so the encoder only has to be there.
        encoder = Path(td, "encoder.c")
        names = re.findall(r"\b(apksim_\w+)\(", (common / "ios_encoder.h").read_text(encoding="utf-8"))
        encoder.write_text("".join(f"int {n}(void) {{ return 0; }}\n" for n in sorted(set(names))))
        subprocess.run(["clang", "-O1", "-g", "-D_GNU_SOURCE", "-pthread", "-I", str(common), str(src),
                        str(common / "ios_protocol.c"), str(encoder), "-lm", "-o", str(exe)], check=True)
        for how, rounds, status, line in (("timeout", 20, 124, "exit 124: --timeout 1 reached"), ("quit", 20, 0, "exit 0: quit command"),
                                          ("exit", 20, 7, None), ("hung", 1, 124, "exit 124: --timeout 1 reached")):
            bad = []
            for _ in range(rounds):
                r = subprocess.run([str(exe), how], capture_output=True, text=True, timeout=20, stdin=subprocess.DEVNULL)
                lines = re.findall(r"^\[apksim\] (exit \d+: .*)$", r.stderr, re.M)
                if r.returncode != status or lines != ([line] if line else []):
                    bad.append(f"status {r.returncode}, {lines}")
            print(f"{'FAIL' if bad else 'ok  '} {how}: {rounds - len(bad)}/{rounds} end with {status}" + (f" ({bad[0]})" if bad else ""))
            failed += bool(bad)
        failed += check_stderr(td)
    print(f"ios-shim-exit-check: {'FAILED' if failed else 'PASS'}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
