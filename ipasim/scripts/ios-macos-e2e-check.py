#!/usr/bin/env python3
"""Real Apple Silicon macOS E2E verification for apksim iOS backends.

Builds minimal native UIKit apps for both iphonesimulator (SimSmoke.app.zip)
and iphoneos (DeviceSmoke.ipa), compiles the native iOS runners + Mac Catalyst
shim via Xcode CLT clang, runs ios_protocol_test.c, verifies `ipasim compat`,
and drives real CoreSimulator (diet mode) and UIKitForMac end-to-end.

Intended to run on Apple Silicon macOS (locally or on a macos-15 runner).
"""

import argparse
import json
import os
import plistlib
import re
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import traceback
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "scripts"))
import ios_limits  # noqa: E402

# Both E2E scripts create a new simulator pool. Boot, install and launch all happen before the control port appears. The
# script waits longer than the runner can take with every call at its limit: whatever hangs, the runner gives up first, and
# its message says what it was. Passing hosted Macs took 173 to 286 s for a first launch, and 11 to 85 s for one after it.
CORESIM_COLD_START_SECONDS = ios_limits.cold_start_seconds()
CORESIM_WARM_START_SECONDS = ios_limits.warm_start_seconds()
CORESIM_STREAM_SECONDS = ios_limits.stream_seconds()
CORESIM_SHUTDOWN_SECONDS = ios_limits.shutdown_seconds()
CORESIM_QUEUED_REPLY_SECONDS = ios_limits.queued_reply_seconds()

UIKIT_APP_SOURCE = r'''
#import <UIKit/UIKit.h>

@interface SmokeViewController : UIViewController
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UIButton *incButton;
@property (nonatomic, assign) NSInteger count;
@end

@implementation SmokeViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor colorWithRed:0.15 green:0.45 blue:0.85 alpha:1.0];

    self.titleLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 120, 320, 48)];
#if TARGET_OS_SIMULATOR
    // The injected tree can already see the window while SpringBoard still owns input.
    self.titleLabel.text = @"Inactive";
#else
    self.titleLabel.text = @"Count: 0";
#endif
    self.titleLabel.textColor = [UIColor whiteColor];
    self.titleLabel.font = [UIFont boldSystemFontOfSize:28];
    self.titleLabel.accessibilityIdentifier = @"smoke_count_label";
    [self.view addSubview:self.titleLabel];

    self.incButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.incButton.frame = CGRectMake(20, 200, 220, 56);
    self.incButton.backgroundColor = [UIColor whiteColor];
    [self.incButton setTitle:@"Increment" forState:UIControlStateNormal];
    [self.incButton setTitleColor:[UIColor blackColor] forState:UIControlStateNormal];
    self.incButton.accessibilityIdentifier = @"smoke_inc_button";
    [self.incButton addTarget:self action:@selector(onIncrement) forControlEvents:UIControlEventTouchUpInside];
    [self.view addSubview:self.incButton];

    // Write a marker file inside Documents so export-data / import-data has real content.
    NSArray<NSString *> *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES);
    if (docs.count > 0) {
        NSString *marker = [docs[0] stringByAppendingPathComponent:@"smoke_marker.txt"];
        [@"apksim-ios-e2e-ok\n" writeToFile:marker atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
}

- (void)onIncrement {
    self.count += 1;
    self.titleLabel.text = [NSString stringWithFormat:@"Count: %ld", (long)self.count];
    self.view.backgroundColor = [UIColor colorWithRed:0.12 green:0.65 blue:0.35 alpha:1.0];
}
@end

@interface SmokeAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation SmokeAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    (void)application; (void)launchOptions;
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController = [SmokeViewController new];
    [self.window makeKeyAndVisible];
    NSLog(@"[SmokeApp] launched");
    return YES;
}
#if TARGET_OS_SIMULATOR
- (void)applicationDidBecomeActive:(UIApplication *)application {
    SmokeViewController *vc = (SmokeViewController *)self.window.rootViewController;
    vc.titleLabel.text = [NSString stringWithFormat:@"Count: %ld", (long)vc.count];
}
- (void)applicationWillResignActive:(UIApplication *)application {
    SmokeViewController *vc = (SmokeViewController *)self.window.rootViewController;
    vc.titleLabel.text = @"Inactive";
}
#endif
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([SmokeAppDelegate class]));
    }
}
'''


def run(cmd, *, cwd=ROOT, env=None, check=True, timeout=180):
    print(f"+ {' '.join(str(c) for c in cmd)}", flush=True)
    res = subprocess.run(
        [str(c) for c in cmd],
        cwd=str(cwd),
        env=env,
        capture_output=True,
        text=True,
        timeout=timeout,
    )
    if res.stdout.strip():
        print(res.stdout.rstrip(), flush=True)
    if res.stderr.strip():
        print(res.stderr.rstrip(), file=sys.stderr, flush=True)
    if check and res.returncode != 0:
        raise RuntimeError(f"command failed ({res.returncode}): {' '.join(str(c) for c in cmd)}")
    return res


def build_native_ios_targets():
    print("\n=== 1. Compiling native iOS targets with Xcode CLT clang ===", flush=True)
    out_dir = ROOT / "work" / "runtime"
    out_dir.mkdir(parents=True, exist_ok=True)
    common = ROOT / "native" / "ios" / "common"
    coresim = ROOT / "native" / "ios" / "coresim"
    uikitmac = ROOT / "native" / "ios" / "uikitmac"

    run([
        "clang", "-O2", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
        f"-I{common}",
        "-framework", "Foundation", "-framework", "CoreFoundation",
        "-framework", "CoreGraphics", "-framework", "ImageIO",
        "-framework", "IOSurface", "-framework", "VideoToolbox",
        "-framework", "CoreMedia", "-framework", "CoreVideo",
        "-o", out_dir / "apksim-ios-coresim",
        coresim / "main.m", coresim / "sim_pool.m", coresim / "sim_install.c", coresim / "sim_app.c", coresim / "sim_diet.c",
        coresim / "sim_capture.m", coresim / "sim_input.m", coresim / "sim_a11y.m",
        coresim / "sim_controls.m",
        common / "ios_protocol.c", common / "ios_encoder.m", common / "ios_archive.m",
    ])

    run([
        "clang", "-O2", "-fobjc-arc", "-Wall", "-Wextra", "-Werror",
        f"-I{common}",
        "-framework", "Foundation", "-framework", "CoreFoundation", "-framework", "Security",
        "-o", out_dir / "apksim-ios-uikitmac",
        uikitmac / "launcher.m", uikitmac / "wrapper.m", uikitmac / "codesign.m",
        common / "ios_archive.m",
    ])

    mac_sdk = run(["xcrun", "--show-sdk-path"]).stdout.strip()
    run([
        "clang", "-O2", "-fobjc-arc", "-dynamiclib", "-Wall", "-Wextra", "-Werror",
        "-target", "arm64-apple-ios15.0-macabi",
        "-isysroot", mac_sdk,
        "-iframework", f"{mac_sdk}/System/iOSSupport/System/Library/Frameworks",
        "-L", f"{mac_sdk}/System/iOSSupport/usr/lib",
        "-install_name", "@rpath/libapksim_ios_shim.dylib",
        f"-I{common}",
        "-framework", "Foundation", "-framework", "UIKit", "-framework", "QuartzCore",
        "-framework", "CoreGraphics", "-framework", "CoreFoundation",
        "-framework", "Security", "-framework", "ImageIO",
        "-framework", "VideoToolbox", "-framework", "CoreMedia", "-framework", "CoreVideo",
        "-o", out_dir / "libapksim_ios_shim.dylib",
        uikitmac / "shim_init.m", uikitmac / "shim_capture.m", uikitmac / "shim_input.m",
        uikitmac / "shim_tree.m", uikitmac / "shim_net.m", uikitmac / "shim_controls.m",
        common / "ios_protocol.c", common / "ios_encoder.m", common / "ios_archive.m",
    ])

    sim_sdk = run(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"]).stdout.strip()
    run([
        "clang", "-O2", "-fobjc-arc", "-dynamiclib", "-Wall", "-Wextra", "-Werror",
        "-target", "arm64-apple-ios15.0-simulator",
        "-isysroot", sim_sdk,
        "-DAPKSIM_SIM_SHIM_ONLY=1",
        "-install_name", "@rpath/libapksim_ios_sim_shim.dylib",
        f"-I{common}",
        "-framework", "Foundation", "-framework", "UIKit", "-framework", "CoreGraphics",
        "-framework", "CoreFoundation", "-framework", "Security",
        "-o", out_dir / "libapksim_ios_sim_shim.dylib",
        coresim / "sim_shim.m", uikitmac / "shim_tree.m", uikitmac / "shim_net.m",
    ])
    run(["codesign", "--force", "--sign", "-", out_dir / "libapksim_ios_sim_shim.dylib"])

    run(["file", out_dir / "apksim-ios-coresim", out_dir / "apksim-ios-uikitmac",
         out_dir / "libapksim_ios_shim.dylib", out_dir / "libapksim_ios_sim_shim.dylib"])

    with tempfile.TemporaryDirectory(prefix="ios-proto-test-") as td:
        bin_path = Path(td) / "ios_protocol_test"
        run([
            "clang", "-O2", "-Wall", "-Wextra", "-Werror", "-pthread",
            f"-I{common}",
            common / "ios_protocol.c", common / "ios_protocol_test.c",
            "-lm", "-o", bin_path,
        ])
        run([bin_path])


def build_smoke_apps(tmp: Path):
    print("\n=== 2. Building real native UIKit SimSmoke.app.zip and DeviceSmoke.ipa ===", flush=True)
    src = tmp / "main.m"
    src.write_text(UIKIT_APP_SOURCE)

    # Simulator .app.zip (PLATFORM_IOSSIMULATOR arm64)
    sim_sdk = run(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"]).stdout.strip()
    sim_app = tmp / "SimSmoke.app"
    sim_app.mkdir()
    run([
        "xcrun", "--sdk", "iphonesimulator", "clang",
        "-arch", "arm64", "-mios-simulator-version-min=15.0",
        "-isysroot", sim_sdk, "-fobjc-arc", "-fmodules",
        "-framework", "UIKit", "-framework", "Foundation",
        "-o", sim_app / "SimSmoke", src,
    ])
    sim_plist = {
        "CFBundleIdentifier": "dev.apksim.simsmoke",
        "CFBundleName": "SimSmoke",
        "CFBundleDisplayName": "SimSmoke",
        "CFBundleExecutable": "SimSmoke",
        "CFBundleVersion": "1",
        "CFBundleShortVersionString": "1.0",
        "CFBundlePackageType": "APPL",
        "MinimumOSVersion": "15.0",
        "DTPlatformName": "iphonesimulator",
        "UIDeviceFamily": [1, 2],
        "UILaunchScreen": {},  # as apps have: without it iOS scales the app up from 320x480
        "LSRequiresIPhoneOS": True,
    }
    with (sim_app / "Info.plist").open("wb") as f:
        plistlib.dump(sim_plist, f, fmt=plistlib.FMT_BINARY)
    run(["codesign", "--force", "--sign", "-", sim_app])

    sim_zip = tmp / "SimSmoke.app.zip"
    with zipfile.ZipFile(sim_zip, "w", zipfile.ZIP_DEFLATED) as zf:
        for p in sorted(sim_app.rglob("*")):
            if p.is_file():
                zf.write(p, p.relative_to(tmp))

    # Device .ipa (PLATFORM_IOS arm64 unencrypted)
    ios_sdk = run(["xcrun", "--sdk", "iphoneos", "--show-sdk-path"]).stdout.strip()
    dev_payload = tmp / "Payload" / "DeviceSmoke.app"
    dev_payload.mkdir(parents=True)
    run([
        "xcrun", "--sdk", "iphoneos", "clang",
        "-arch", "arm64", "-miphoneos-version-min=15.0",
        "-isysroot", ios_sdk, "-fobjc-arc", "-fmodules",
        "-framework", "UIKit", "-framework", "Foundation",
        "-o", dev_payload / "DeviceSmoke", src,
    ])
    dev_plist = dict(sim_plist)
    dev_plist.update({
        "CFBundleIdentifier": "dev.apksim.devicesmoke",
        "CFBundleName": "DeviceSmoke",
        "CFBundleDisplayName": "DeviceSmoke",
        "CFBundleExecutable": "DeviceSmoke",
        "DTPlatformName": "iphoneos",
    })
    with (dev_payload / "Info.plist").open("wb") as f:
        plistlib.dump(dev_plist, f, fmt=plistlib.FMT_BINARY)
    run(["codesign", "--force", "--sign", "-", dev_payload])

    dev_ipa = tmp / "DeviceSmoke.ipa"
    with zipfile.ZipFile(dev_ipa, "w", zipfile.ZIP_DEFLATED) as zf:
        for p in sorted((tmp / "Payload").rglob("*")):
            if p.is_file():
                zf.write(p, p.relative_to(tmp))

    return sim_zip, dev_ipa


def check_compat(sim_zip: Path, dev_ipa: Path):
    print("\n=== 3. Testing ipasim compat on real compiled Xcode binaries ===", flush=True)
    sim_out = json.loads(run([ROOT / "ipasim", "compat", "--json", sim_zip]).stdout)
    assert sim_out["platform"] == "ios", sim_out
    assert sim_out["iosTarget"] == "simulator", sim_out
    assert sim_out["recommendedBackend"] == "coresim", sim_out
    assert sim_out["encrypted"] is False, sim_out
    assert sim_out["bundleId"] == "dev.apksim.simsmoke", sim_out

    dev_out = json.loads(run([ROOT / "ipasim", "compat", "--json", dev_ipa]).stdout)
    assert dev_out["platform"] == "ios", dev_out
    assert dev_out["iosTarget"] == "device", dev_out
    assert dev_out["recommendedBackend"] == "uikitmac", dev_out
    assert dev_out["encrypted"] is False, dev_out
    assert dev_out["bundleId"] == "dev.apksim.devicesmoke", dev_out
    print("compat checks passed for real SimSmoke.app.zip and DeviceSmoke.ipa!", flush=True)


def ctl_send(port: int, cmd: str, timeout: float = 15.0) -> str:
    with socket.create_connection(("127.0.0.1", port), timeout=timeout) as s:
        s.settimeout(timeout)
        s.sendall((cmd + "\n").encode("utf-8"))
        buf = bytearray()
        while True:
            ch = s.recv(4096)
            if not ch:
                break
            buf.extend(ch)
            if b"\n" in buf:
                break
    assert buf, f"control channel closed without answering {cmd!r}"
    return buf.decode("utf-8", errors="replace").splitlines()[0]


def ctl_ok(port: int, cmd: str) -> str:
    """Sends a command that must succeed: neither unknown, nor an `error: ...` or `not found: ...` reply."""
    # import-data also waits for unzip (up to 120 s) before the relaunch.
    timeout = 280 if cmd.startswith("import-data") else 160 if cmd.startswith("restart") else 60
    ans = ctl_send(port, cmd, timeout=timeout)
    print(f"  {cmd} -> {ans[:200]}", flush=True)
    assert not ans.startswith(("unknown command:", "error", "not found:")), f"{cmd}: {ans}"
    return ans


def wait_for_reply(port: int, cmd: str, wanted, what: str, timeout: float = 45.0) -> str:
    """Asks [cmd], which changes nothing, until [wanted] accepts the reply; gives up with the last one after [timeout]. The
    runner itself answers with an error when a busy app has not answered in 10 s."""
    deadline = time.monotonic() + timeout
    asked = 0
    while True:
        reply = ctl_send(port, cmd, timeout=30.0)
        asked += 1
        if wanted(reply):
            print(f"  {cmd} -> {reply[:200]}" + (f" (asked {asked} times)" if asked > 1 else ""), flush=True)
            return reply
        assert time.monotonic() < deadline, f"{cmd}: no {what} within {timeout:.0f}s, asked {asked} times; last answer: {reply[:1200]}"
        time.sleep(0.25)


def wait_for_node(port: int, text: str) -> tuple:
    """Waits until `nodes` holds a node with exactly [text]; returns its [left, top, right, bottom]."""
    node = re.compile(r'\[(-?\d+),(-?\d+),(-?\d+),(-?\d+)\] [^;]*?(?:text|desc)="' + re.escape(text) + '"')
    return tuple(int(x) for x in node.search(wait_for_reply(port, "nodes", node.search, f"node {text!r}")).groups())


def check_viewtree(port: int, path: Path):
    """The indentation, which says which view a view is in, is in the one-line reply as well as in the lines of a file."""
    wait_for_reply(port, "viewtree", lambda reply: "Increment" in reply and ";   " in reply, "indented view 'Increment'")
    wait_for_reply(port, f"viewtree {path}", lambda reply: reply.startswith("ok, "), "file")
    assert "\n  " in path.read_text(encoding="utf-8"), path


def check_silent_app(port: int, state_dir: Path):
    """An app that is stopped gets an error in the runner's own time: not the empty tree of the Mac's accessibility bridge."""
    lines = subprocess.run(["ps", "-axo", "pid=,command="], capture_output=True, text=True, check=True).stdout.splitlines()
    pids = [int(line.split()[0]) for line in lines if state_dir.parent.name in line and line.rstrip().endswith("/SimSmoke.app/SimSmoke")]
    assert len(pids) == 1, f"the app's process: {pids}"
    os.kill(pids[0], signal.SIGSTOP)
    try:
        for cmd in ("viewtree", "nodes", "tap-text Increment"):
            reply = ctl_send(port, cmd, timeout=60.0)
            print(f"  {cmd} of a stopped app -> {reply}", flush=True)
            assert reply.startswith("error: the app did not answer"), reply
            assert ("may still make this tap" in reply) == cmd.startswith("tap-text"), reply
    finally:
        os.kill(pids[0], signal.SIGCONT)
    wait_for_node(port, "Increment")


def check_buttons(port: int):
    """The app reacts: taps by text, pixel and accessibility identifier each count once."""
    l, t, r, b = wait_for_node(port, "Increment")
    wait_for_node(port, "Count: 0")
    assert ctl_ok(port, "tap-text Increment").startswith("tapped ")
    wait_for_node(port, "Count: 1")
    ctl_ok(port, f"tap {(l + r) // 2} {(t + b) // 2}")
    wait_for_node(port, "Count: 2")
    assert ctl_ok(port, "tap-id smoke_inc_button").startswith("tapped ")
    wait_for_node(port, "Count: 3")


def check_data_round_trip(port: int, export_zip: Path):
    assert ctl_ok(port, f"export-data {export_zip}").startswith("ok ") and export_zip.exists()
    with zipfile.ZipFile(export_zip, "r") as zf:
        names = zf.namelist()
        print(f"  exported container entries ({len(names)}): {names[:8]}", flush=True)
        assert any("smoke_marker.txt" in n for n in names), f"smoke_marker.txt missing from {names}"
    ctl_ok(port, f"import-data {export_zip}")


def read_exact(sock: socket.socket, n: int) -> bytes:
    buf = bytearray()
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise EOFError(f"short read: got {len(buf)} of {n}")
        buf.extend(chunk)
    return bytes(buf)


def verify_stream(runner: "Runner", cmd: str, expect_handshake: str, expect_codec: str):
    with socket.create_connection(("127.0.0.1", runner.port), timeout=20.0) as s:
        s.sendall((cmd + "\n").encode("utf-8"))
        line = bytearray()
        while not line.endswith(b"\n"):
            b = s.recv(1)
            if not b:
                raise EOFError("stream closed before handshake")
            line.extend(b)
        hs = line.decode("utf-8").strip()
        assert hs == expect_handshake, f"expected {expect_handshake!r}, got {hs!r}"
        # The handshake only subscribes. A redraw may need a full simctl screenshot before the first frame.
        ctl_send(runner.port, "redraw", timeout=runner.queued_reply_timeout)
        s.settimeout(CORESIM_STREAM_SECONDS if runner.coresim else 20.0)
        while True:
            hdr_len = struct.unpack(">I", read_exact(s, 4))[0]
            assert 20 < hdr_len < 64 << 20, f"bad frame length {hdr_len}"
            body = read_exact(s, hdr_len)
            w, h, _pts, enc_us = struct.unpack(">IIQI", body[:20])
            payload = body[20:]
            assert (w & 0xFFFF) > 0 and (h & 0xFFFF) > 0, (w, h)
            if expect_codec == "jpeg" or payload[0] != 2:  # a settled still may come before the first video frame
                break
        if expect_codec == "jpeg":
            assert payload[:2] == b"\xff\xd8", f"not JPEG: {payload[:8]!r}"
            print(f"  stream jpeg ok: {w & 0xFFFF}x{h & 0xFFFF}, {len(payload)} B, enc={enc_us}us", flush=True)
        else:
            flag = payload[0]
            nal = payload[1:]
            assert flag == 1, f"the first video frame is not a keyframe: flag {flag}"
            assert nal[:4] == b"\x00\x00\x00\x01", f"H.264 keyframe missing Annex B start code: {nal[:16]!r}"
            print(f"  stream h264 ok: {w & 0xFFFF}x{h & 0xFFFF}, flag={flag}, {len(nal)} B, enc={enc_us}us", flush=True)


class NoControlPort(Exception):
    """The runner exited, or said nothing, before its control port was up."""


class Runner:
    """A launched runner. Its output is read for as long as it runs: a full pipe would block the app in a log call."""

    def __init__(self, *args, state_dir: Path, backend: str):
        self.coresim = backend == "coresim"
        self.queued_reply_timeout = CORESIM_QUEUED_REPLY_SECONDS if self.coresim else 15.0
        self.lines = []
        self.port = None
        self.clean = False  # quit() worked: nothing to explain
        self.up = threading.Event()  # the port is known, or the output ended
        self.started = time.monotonic()
        self.proc = subprocess.Popen(
            [str(ROOT / "ipasim"), "--headless", "--control", "auto", "--ios-backend", backend, *(str(a) for a in args)],
            cwd=str(ROOT), env=dict(os.environ, APKSIM_HOME=str(state_dir)),
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace",
        )
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self):
        for line in self.proc.stdout:
            self.lines.append(line)
            if self.port is None:
                print(f"  [runner] {line.rstrip()}", flush=True)
            m = re.search(r"\[apksim\] control port (\d+)", line)
            if m and self.port is None:
                self.port = int(m.group(1))
                self.up.set()
        self.up.set()

    def wait_port(self, timeout: float) -> int:
        self.up.wait(timeout)
        if self.port is None:
            why = "no control port in time" if self.proc.poll() is None else f"exited early ({self.proc.returncode})"
            raise NoControlPort(f"{why}:\n" + "".join(self.lines[-60:]))
        print(f"  ready on port {self.port} in {time.monotonic() - self.started:.2f}s", flush=True)
        return self.port

    def quit(self):
        assert ctl_send(self.port, "quit", timeout=self.queued_reply_timeout) == "ok"
        rc = self.proc.wait(timeout=CORESIM_SHUTDOWN_SECONDS if self.coresim else 20.0)
        assert rc == 0, f"exit {rc} after quit"
        self.clean = True

    def close(self):
        """Ends the runner if it still runs, and shows what it logged unless it quit as asked."""
        if self.proc.poll() is None:
            self.proc.terminate()
            try:
                # Once the server is up, SIGTERM goes through the same cleanup as quit.
                self.proc.wait(timeout=CORESIM_SHUTDOWN_SECONDS if self.coresim and self.port else 10)
            except subprocess.TimeoutExpired:
                self.proc.kill()
                self.proc.wait()
        if not self.clean:
            print("  [runner output]\n" + "".join(self.lines[-80:]).rstrip(), flush=True)


def delete_sim_pool(state_dir: Path):
    """Shuts down and deletes the pooled simulator of a temporary state folder, whose daemons write there until then."""
    pool_dir = state_dir / "ios" / "pool"
    if not pool_dir.exists():
        return
    for verb in ("shutdown", "delete"):
        try:
            subprocess.run(["xcrun", "simctl", "--set", str(pool_dir), verb, "all"], capture_output=True, timeout=60)
        except subprocess.TimeoutExpired:
            print(f"  simctl {verb} all: no answer in 60 s", flush=True)


def build_refused_app(tmp: Path, sim_zip: Path) -> Path:
    """The smoke app, made to need an iOS that does not exist: the runner takes it and simctl refuses to install it."""
    app = tmp / "refused" / "SimSmoke.app"
    with zipfile.ZipFile(sim_zip) as zf:
        zf.extractall(app.parent)
    (app / "SimSmoke").chmod(0o755)
    plist = plistlib.loads((app / "Info.plist").read_bytes())
    plist.update({"CFBundleIdentifier": "dev.apksim.refused", "MinimumOSVersion": "99.0"})
    (app / "Info.plist").write_bytes(plistlib.dumps(plist, fmt=plistlib.FMT_BINARY))
    run(["codesign", "--force", "--sign", "-", app])
    return app


def check_refused_install(app: Path, launch: tuple, state_dir: Path):
    """A bundle that simctl refuses fails with simctl's own words and status, and the refusal is not tried again."""
    refused = Runner(*launch, app, state_dir=state_dir, backend="coresim")
    try:
        try:
            refused.wait_port(timeout=CORESIM_WARM_START_SECONDS)
        except NoControlPort as exc:
            said = str(exc)
        else:
            raise AssertionError("an app for iOS 99 was installed and launched")
        assert refused.proc.wait(timeout=20.0) == 1, said
        assert re.search(r"error: simctl install failed: exit status \d+: \S", said), said
        # On a slow Mac an attempt may get no verdict before simctl refuses. A refusal may not be followed by another.
        assert not re.search(r"install attempt \d+ of \d+ .*exit status", said), said
        refused.clean = True
        print("  a refused bundle fails at once, with simctl's reason", flush=True)
    finally:
        refused.close()


def test_coresim_e2e(sim_zip: Path, tmp: Path):
    print("\n=== 4. Real Apple Silicon CoreSimulator (diet mode) E2E ===", flush=True)
    runtimes_raw = run(["xcrun", "simctl", "list", "runtimes", "-j"]).stdout
    runtimes = json.loads(runtimes_raw).get("runtimes", [])
    ios_runtimes = [r for r in runtimes if r.get("isAvailable") and "iOS" in r.get("name", "")]
    if not ios_runtimes:
        raise RuntimeError(f"No available iOS Simulator runtime found: {runtimes}")
    print(f"Available iOS runtimes: {[r['name'] for r in ios_runtimes]}", flush=True)

    state_dir = tmp / "state-coresim"
    options = ("--ios-profile", "diet")
    launch = (*options, sim_zip)
    try:
        runner = Runner("--fresh", *launch, state_dir=state_dir, backend="coresim")
        try:
            port = runner.wait_port(timeout=CORESIM_COLD_START_SECONDS)
            assert ctl_send(port, "ping") == "pong"
            ctl_ok(port, "display")
            ctl_ok(port, "stats")

            # Give UIKit a moment to draw first frame
            time.sleep(1.0)
            shot_light = tmp / "coresim_light.png"
            ctl_ok(port, f"shot {shot_light}")
            assert shot_light.stat().st_size > 1000
            assert shot_light.read_bytes()[:8] == b"\x89PNG\r\n\x1a\n"

            # Binary frame streams (JPEG + VideoToolbox H.264)
            verify_stream(runner, "stream 80", "ok stream", "jpeg")
            verify_stream(runner, "stream 80 h264 3000 still", "ok stream h264", "h264")

            # Exercise input while the app is active, before changing system UI and biometric state.
            check_viewtree(port, tmp / "coresim_views.txt")
            check_buttons(port)

            check_silent_app(port, state_dir)
            log = "".join(runner.lines)
            assert "app has a window in" in log or "the app shows no window" in log, "the runner did not wait for the app's window"

            check_data_round_trip(port, tmp / "coresim_export.zip")
            # A device-wide change can leave SpringBoard on screen while the shim still
            # returns the app's old tree. Finish the checks that need foreground input first.
            ctl_ok(port, "appearance dark")
            assert ctl_ok(port, "appearance") == "dark"
            ctl_ok(port, "biometrics enroll")
            ctl_ok(port, "biometrics match")
            ctl_ok(port, "location 37.7749 -122.4194")
            ctl_ok(port, "clipboard set apksim-e2e")
            assert ctl_ok(port, "clipboard").strip() == "apksim-e2e"
            runner.quit()
        finally:
            runner.close()

        # Warm second launch on the pooled diet simulator
        warm = Runner(*launch, state_dir=state_dir, backend="coresim")
        try:
            assert ctl_send(warm.wait_port(timeout=CORESIM_WARM_START_SECONDS), "ping") == "pong"
            warm.quit()
        finally:
            warm.close()

        check_refused_install(build_refused_app(tmp, sim_zip), options, state_dir)
    finally:
        delete_sim_pool(state_dir)
    print("CoreSimulator E2E PASSED!", flush=True)


def test_uikitmac_e2e(dev_ipa: Path, tmp: Path, strict: bool) -> bool:
    """Returns False when this host could not start the app at all; whatever fails after that is a failure."""
    print("\n=== 5. Apple Silicon UIKitForMac single-process .ipa E2E ===", flush=True)
    runner = Runner("--fresh", dev_ipa, state_dir=tmp / "state-uikitmac", backend="uikitmac")
    try:
        try:
            port = runner.wait_port(timeout=60.0)
        except NoControlPort as exc:
            try:
                rc = runner.proc.wait(timeout=5)
            except subprocess.TimeoutExpired:
                rc = None  # it runs and says nothing
            # 137: macOS killed the app, whose ad-hoc signature this host does not accept. Any other status is an error of
            # the launcher (2: unpacking, the Mach-O rewrite, signing, the shim) or a crash, and those are ours.
            if strict or rc not in (None, 137):
                raise
            print(f"UIKitForMac did not start on this host, NOT CHECKED (--strict-uikitmac fails here): {exc}", flush=True)
            return False
        assert ctl_send(port, "ping") == "pong"
        ctl_ok(port, "display")
        ctl_ok(port, "stats")

        time.sleep(0.5)
        shot_path = tmp / "uikitmac.png"
        ctl_ok(port, f"shot {shot_path}")
        assert shot_path.stat().st_size > 200
        assert shot_path.read_bytes()[:8] == b"\x89PNG\r\n\x1a\n"

        check_viewtree(port, tmp / "uikitmac_views.txt")
        check_buttons(port)
        verify_stream(runner, "stream 80", "ok stream", "jpeg")
        verify_stream(runner, "stream 80 h264 3000 still", "ok stream h264", "h264")
        check_data_round_trip(port, tmp / "uikitmac_export.zip")
        runner.quit()
    finally:
        runner.close()
    print("UIKitForMac E2E PASSED!", flush=True)
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--strict-uikitmac", action="store_true", help="fail if UIKitForMac cannot launch (for physical MacBook runs)")
    ap.add_argument("--skip-build", action="store_true", help="skip compiling native iOS binaries")
    args = ap.parse_args()

    if sys.platform != "darwin":
        raise SystemExit("ios-macos-e2e-check.py requires Apple Silicon macOS")

    if not args.skip_build:
        build_native_ios_targets()

    with tempfile.TemporaryDirectory(prefix="apksim-macos-e2e-") as td:
        tmp = Path(td)
        sim_zip, dev_ipa = build_smoke_apps(tmp)
        check_compat(sim_zip, dev_ipa)
        # The other backend is checked too when this one fails: a run on a Mac should tell as much as it can.
        failed = None
        try:
            test_coresim_e2e(sim_zip, tmp)
        except Exception as exc:
            failed = exc
            traceback.print_exc()
        uikitmac = test_uikitmac_e2e(dev_ipa, tmp, strict=args.strict_uikitmac)

    if failed:
        raise SystemExit(f"\ncoresim FAILED (above); uikitmac {'passed' if uikitmac else 'NOT CHECKED'}")
    if uikitmac:
        print("\nALL MACOS iOS E2E CHECKS PASSED!", flush=True)
    else:
        if os.environ.get("GITHUB_ACTIONS"):
            print("::warning title=ios-macos-e2e::uikitmac was not checked: the app did not start on this runner", flush=True)
        print("\nmacOS iOS E2E: coresim passed, uikitmac NOT CHECKED (it did not start on this host)", flush=True)


if __name__ == "__main__":
    main()
