#!/usr/bin/env python3
"""Visual, layout, accessibility, and interaction parity harness: runs the exact same
arm64 iOS Simulator .app binary on Apple CoreSimulator and on ipasim's Linux runner,
then compares screenshots, UI node geometry/labels, and post-interaction state.

Examples (run from ipasim/):
  # Built-in parity fixture (builds an arm64 Simulator .app via Xcode SDK, runs both):
  python3 scripts/ios-parity-check.py --build-fixture --out /tmp/parity-out

  # Any existing Simulator .app or .app.zip with an optional JSON flow:
  python3 scripts/ios-parity-check.py --app /path/to/MyApp.app --flow flow.json --out /tmp/parity-out

  # Gate CI on pixel diff and layout drift:
  python3 scripts/ios-parity-check.py --build-fixture --max-pixel-diff 15.0 --max-node-drift 8.0
"""
import argparse
import json
import math
import os
import plistlib
import re
import shutil
import socket
import statistics
import struct
import subprocess
import sys
import tempfile
import threading
import time
import ios_archive
import zlib
from collections import deque
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

# Built-in UIKit arm64 Simulator parity fixture covering typography, SF Symbols,
# interactive controls, scroll view, and translucent blur/glass materials.
PARITY_FIXTURE_SOURCE = r'''
#import <UIKit/UIKit.h>

@interface ParityViewController : UIViewController
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *actionButton;
@property (nonatomic, strong) UISwitch *toggleSwitch;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, assign) NSInteger count;
@end

@implementation ParityViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.view.bounds];
    scroll.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    scroll.accessibilityIdentifier = @"parity_scroll";
    [self.view addSubview:scroll];
    self.scrollView = scroll;

    CGFloat w = self.view.bounds.size.width;
    CGFloat pad = 16;
    CGFloat y = 16;

    // 1. Header typography (display + text cuts, weights)
    UILabel *heading = [[UILabel alloc] initWithFrame:CGRectZero];
    heading.text = @"Parity Showcase";
    heading.font = [UIFont systemFontOfSize:34 weight:UIFontWeightBold];
    heading.textColor = [UIColor labelColor];
    heading.accessibilityIdentifier = @"parity_heading";
    CGSize hs = [heading sizeThatFits:CGSizeMake(w - 2 * pad, 200)];
    heading.frame = CGRectMake(pad, y, ceil(hs.width), ceil(hs.height));
    [scroll addSubview:heading];
    y = CGRectGetMaxY(heading.frame) + 6;

    UILabel *subtitle = [[UILabel alloc] initWithFrame:CGRectZero];
    subtitle.text = @"Comparing CoreSimulator and Linux layout, font metrics, symbols, and materials.";
    subtitle.font = [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
    subtitle.textColor = [UIColor secondaryLabelColor];
    subtitle.numberOfLines = 0;
    subtitle.accessibilityIdentifier = @"parity_subtitle";
    CGSize ss = [subtitle sizeThatFits:CGSizeMake(w - 2 * pad, 200)];
    subtitle.frame = CGRectMake(pad, y, w - 2 * pad, ceil(ss.height));
    [scroll addSubview:subtitle];
    y = CGRectGetMaxY(subtitle.frame) + 16;

    // 2. Interactive card with status, button, and switch
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(pad, y, w - 2 * pad, 124)];
    card.backgroundColor = [UIColor secondarySystemBackgroundColor];
    card.layer.cornerRadius = 14;
    [scroll addSubview:card];

    self.statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(14, 14, card.bounds.size.width - 90, 26)];
    self.statusLabel.text = @"Taps: 0 (Off)";
    self.statusLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    self.statusLabel.textColor = [UIColor labelColor];
    self.statusLabel.accessibilityIdentifier = @"parity_status";
    [card addSubview:self.statusLabel];

    self.toggleSwitch = [[UISwitch alloc] initWithFrame:CGRectZero];
    self.toggleSwitch.center = CGPointMake(card.bounds.size.width - 42, 27);
    self.toggleSwitch.accessibilityIdentifier = @"parity_switch";
    [self.toggleSwitch addTarget:self action:@selector(onToggle:) forControlEvents:UIControlEventValueChanged];
    [card addSubview:self.toggleSwitch];

    self.actionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.actionButton.frame = CGRectMake(14, 58, card.bounds.size.width - 28, 48);
    self.actionButton.backgroundColor = [UIColor systemBlueColor];
    self.actionButton.layer.cornerRadius = 10;
    [self.actionButton setTitle:@"Increment Counter" forState:UIControlStateNormal];
    [self.actionButton setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
    self.actionButton.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    self.actionButton.accessibilityIdentifier = @"parity_increment";
    [self.actionButton addTarget:self action:@selector(onTap) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:self.actionButton];
    y = CGRectGetMaxY(card.frame) + 16;

    // 3. SF Symbols strip at natural measured sizes
    UIView *symRow = [[UIView alloc] initWithFrame:CGRectMake(pad, y, w - 2 * pad, 56)];
    symRow.backgroundColor = [UIColor secondarySystemBackgroundColor];
    symRow.layer.cornerRadius = 14;
    [scroll addSubview:symRow];

    NSArray<NSString *> *names = @[@"plus", @"heart.fill", @"star.fill", @"chevron.right", @"magnifyingglass", @"gear"];
    NSArray<UIColor *> *tints = @[
        [UIColor systemBlueColor], [UIColor systemRedColor], [UIColor systemYellowColor],
        [UIColor secondaryLabelColor], [UIColor systemIndigoColor], [UIColor systemGrayColor]
    ];
    CGFloat sx = 18;
    UIImageSymbolConfiguration *symCfg = [UIImageSymbolConfiguration configurationWithPointSize:20
                                                                                         weight:UIImageSymbolWeightMedium
                                                                                          scale:UIImageSymbolScaleMedium];
    for (NSUInteger i = 0; i < names.count; i++) {
        UIImage *img = [UIImage systemImageNamed:names[i] withConfiguration:symCfg];
        UIImageView *iv = [[UIImageView alloc] initWithImage:img];
        iv.tintColor = tints[i];
        [iv sizeToFit];
        iv.frame = CGRectMake(sx, round((56 - iv.bounds.size.height) / 2), iv.bounds.size.width, iv.bounds.size.height);
        iv.isAccessibilityElement = YES;
        iv.accessibilityIdentifier = [NSString stringWithFormat:@"sym_%@", names[i]];
        iv.accessibilityLabel = names[i];
        [symRow addSubview:iv];
        sx = CGRectGetMaxX(iv.frame) + 22;
    }
    y = CGRectGetMaxY(symRow.frame) + 16;

    // 4. Translucent material over colorful bands
    UIView *backdrop = [[UIView alloc] initWithFrame:CGRectMake(pad, y, w - 2 * pad, 120)];
    backdrop.layer.cornerRadius = 14;
    backdrop.clipsToBounds = YES;
    NSArray<UIColor *> *stripes = @[
        [UIColor systemRedColor], [UIColor systemOrangeColor], [UIColor systemGreenColor], [UIColor systemBlueColor]
    ];
    CGFloat sw = backdrop.bounds.size.width / stripes.count;
    for (NSUInteger i = 0; i < stripes.count; i++) {
        UIView *band = [[UIView alloc] initWithFrame:CGRectMake(i * sw, 0, ceil(sw), 120)];
        band.backgroundColor = stripes[i];
        [backdrop addSubview:band];
    }
    UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterial]];
    blur.frame = CGRectMake(18, 22, backdrop.bounds.size.width - 36, 76);
    blur.layer.cornerRadius = 12;
    blur.clipsToBounds = YES;
    UILabel *blurTitle = [[UILabel alloc] initWithFrame:CGRectInset(blur.bounds, 12, 10)];
    blurTitle.text = @"System Material Panel";
    blurTitle.textAlignment = NSTextAlignmentCenter;
    blurTitle.font = [UIFont systemFontOfSize:17 weight:UIFontWeightMedium];
    blurTitle.textColor = [UIColor labelColor];
    blurTitle.accessibilityIdentifier = @"parity_material_label";
    [blur.contentView addSubview:blurTitle];
    [backdrop addSubview:blur];
    [scroll addSubview:backdrop];
    y = CGRectGetMaxY(backdrop.frame) + 16;

    // 5. Scrollable rows (for scroll interaction parity)
    for (int i = 0; i < 30; i++) {
        UIView *row = [[UIView alloc] initWithFrame:CGRectMake(pad, y, w - 2 * pad, 44)];
        row.backgroundColor = [UIColor secondarySystemBackgroundColor];
        row.layer.cornerRadius = 10;
        UILabel *lbl = [[UILabel alloc] initWithFrame:CGRectMake(14, 10, w - 2 * pad - 28, 24)];
        lbl.text = [NSString stringWithFormat:@"List Row %02d — 123.45", i];
        lbl.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightRegular];
        lbl.textColor = [UIColor labelColor];
        lbl.accessibilityIdentifier = [NSString stringWithFormat:@"parity_row_%02d", i];
        [row addSubview:lbl];
        [scroll addSubview:row];
        y = CGRectGetMaxY(row.frame) + 8;
    }

    scroll.contentSize = CGSizeMake(w, y + 24);
}

- (void)updateStatus {
    self.statusLabel.text = [NSString stringWithFormat:@"Taps: %ld (%@)", (long)self.count, self.toggleSwitch.isOn ? @"On" : @"Off"];
}
- (void)onTap {
    self.count += 1;
    [self updateStatus];
}
- (void)onToggle:(UISwitch *)sender {
    (void)sender;
    [self updateStatus];
}
@end

@interface ParityAppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation ParityAppDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {
    (void)application; (void)launchOptions;
    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    self.window.rootViewController = [ParityViewController new];
    [self.window makeKeyAndVisible];
    return YES;
}
@end

int main(int argc, char *argv[]) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([ParityAppDelegate class]));
    }
}
'''

DEFAULT_FIXTURE_FLOW = {
    "steps": [
        {"name": "initial-light", "shot": True, "nodes": True},
        {"action": "tap-text", "arg": "Increment Counter"},
        {"name": "after-tap-light", "shot": True, "nodes": True, "expect_text": "Taps: 1 (Off)"},
        {"action": "appearance", "arg": "dark"},
        {"name": "after-tap-dark", "shot": True, "nodes": True, "expect_text": "Taps: 1 (Off)"},
    ]
}


# ---- Minimal stdlib PNG codec + Pillow fast path ----
try:
    from PIL import Image as PILImage  # type: ignore
except ImportError:
    PILImage = None


def decode_png_rgba(path: Path):
    """Returns (width, height, bytearray RGBA)."""
    if PILImage is not None:
        im = PILImage.open(path).convert("RGBA")
        return im.width, im.height, bytearray(im.tobytes())
    data = path.read_bytes()
    pos, idat = 8, bytearray()
    w = h = depth = color = 0
    while pos < len(data):
        n, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        if kind == b"IHDR":
            w, h, depth, color = struct.unpack(">IIBB", body[:10])
        elif kind == b"IDAT":
            idat.extend(body)
        pos += 12 + n
    if depth != 8 or color not in (2, 6):
        raise ValueError(f"unsupported PNG format depth={depth} color={color} in {path}")
    ch = 3 if color == 2 else 4
    raw = zlib.decompress(bytes(idat))
    size = w * ch
    low = int.from_bytes(b"\x7f" * size, "little")
    high = int.from_bytes(b"\x80" * size, "little")

    def add(a, b):
        return ((a & low) + (b & low)) ^ ((a ^ b) & high)

    rgba = bytearray(w * h * 4)
    prev = bytes(size)
    for y in range(h):
        base = y * (size + 1)
        f = raw[base]
        row = bytearray(raw[base + 1:base + 1 + size])
        if f == 1:
            x, shift = int.from_bytes(row, "little"), ch * 8
            while shift < size * 8:
                x = add(x, (x << shift) & (low | high))
                shift *= 2
            row = bytearray(x.to_bytes(size, "little"))
        elif f == 2:
            row = bytearray(add(int.from_bytes(row, "little"), int.from_bytes(prev, "little")).to_bytes(size, "little"))
        elif f == 3:
            for i in range(size):
                row[i] = (row[i] + ((row[i - ch] if i >= ch else 0) + prev[i]) // 2) & 255
        elif f == 4:
            for i in range(size):
                a = row[i - ch] if i >= ch else 0
                b = prev[i]
                c = prev[i - ch] if i >= ch else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                row[i] = (row[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        elif f != 0:
            raise ValueError(f"unsupported PNG filter {f} in {path}")
        dst = y * w * 4
        if ch == 4:
            rgba[dst:dst + w * 4] = row
        else:
            for x in range(w):
                s = x * 3
                d = dst + x * 4
                rgba[d] = row[s]
                rgba[d + 1] = row[s + 1]
                rgba[d + 2] = row[s + 2]
                rgba[d + 3] = 255
        prev = bytes(row)
    return w, h, rgba


def encode_png_rgba(path: Path, w: int, h: int, rgba: bytearray) -> None:
    if PILImage is not None:
        PILImage.frombytes("RGBA", (w, h), bytes(rgba)).save(path)
        return

    def chunk(tag: bytes, body: bytes) -> bytes:
        return struct.pack(">I", len(body)) + tag + body + struct.pack(">I", zlib.crc32(tag + body) & 0xFFFFFFFF)

    rows = bytearray()
    stride = w * 4
    for y in range(h):
        rows.append(0)
        rows.extend(rgba[y * stride:(y + 1) * stride])
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(rows), 6)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def resize_png_to(src: Path, dst_w: int, dst_h: int) -> tuple[int, int, bytearray]:
    if PILImage is not None:
        im = PILImage.open(src).convert("RGBA")
        if (im.width, im.height) != (dst_w, dst_h):
            im = im.resize((dst_w, dst_h), PILImage.Resampling.LANCZOS)
        return im.width, im.height, bytearray(im.tobytes())
    w, h, rgba = decode_png_rgba(src)
    if (w, h) == (dst_w, dst_h):
        return w, h, rgba
    if sys.platform == "darwin" and shutil.which("sips"):
        with tempfile.NamedTemporaryFile(suffix=".png", delete=False) as tf:
            tmp = Path(tf.name)
        try:
            subprocess.run(["sips", "-z", str(dst_h), str(dst_w), str(src), "--out", str(tmp)],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return decode_png_rgba(tmp)
        finally:
            tmp.unlink(missing_ok=True)
    # Nearest/bilinear fallback
    out = bytearray(dst_w * dst_h * 4)
    for y in range(dst_h):
        sy = min(h - 1, int((y + 0.5) * h / dst_h))
        for x in range(dst_w):
            sx = min(w - 1, int((x + 0.5) * w / dst_w))
            s = (sy * w + sx) * 4
            d = (y * dst_w + x) * 4
            out[d:d + 4] = rgba[s:s + 4]
    return dst_w, dst_h, out


def compare_images(ref_path: Path, test_path: Path, diff_path: Path, side_path: Path,
                   channel_delta: int, mask_top_px: int, mask_bottom_px: int) -> dict:
    rw, rh, rbuf = decode_png_rgba(ref_path)
    tw, th, tbuf = decode_png_rgba(test_path)
    # Compare at the smaller resolution when scales differ (e.g. 3x CoreSimulator vs 2x Linux)
    if (rw, rh) != (tw, th):
        if rw * rh >= tw * th:
            w, h, rbuf = resize_png_to(ref_path, tw, th)
        else:
            w, h, tbuf = resize_png_to(test_path, rw, rh)
    else:
        w, h = rw, rh

    y0 = max(0, min(h, mask_top_px))
    y1 = max(y0, min(h, h - mask_bottom_px))
    diff_buf = bytearray(w * h * 4)
    total_all = w * h
    if y0 == y1:
        raise ValueError("the masks cover the entire screenshot")
    total_masked = w * (y1 - y0)
    over_all = over_masked = exact_masked = 0
    abs_sum_masked = 0

    for y in range(h):
        in_mask = y0 <= y < y1
        row_off = y * w * 4
        for x in range(w):
            i = row_off + x * 4
            dr = abs(rbuf[i] - tbuf[i])
            dg = abs(rbuf[i + 1] - tbuf[i + 1])
            db = abs(rbuf[i + 2] - tbuf[i + 2])
            mx = dr if dr >= dg and dr >= db else (dg if dg >= db else db)
            if mx > channel_delta:
                over_all += 1
                if in_mask:
                    over_masked += 1
                diff_buf[i] = 235
                diff_buf[i + 1] = 48
                diff_buf[i + 2] = 48
                diff_buf[i + 3] = 255
            elif mx > 0:
                diff_buf[i] = 240
                diff_buf[i + 1] = 175
                diff_buf[i + 2] = 45
                diff_buf[i + 3] = 255
            else:
                # Dimmed reference pixel so layout context remains visible in the diff map.
                diff_buf[i] = rbuf[i] // 3
                diff_buf[i + 1] = rbuf[i + 1] // 3
                diff_buf[i + 2] = rbuf[i + 2] // 3
                diff_buf[i + 3] = 255
            if in_mask:
                abs_sum_masked += dr + dg + db
                if mx > 0:
                    exact_masked += 1

    encode_png_rgba(diff_path, w, h, diff_buf)

    # 3-up side-by-side: CoreSimulator | Linux | Diff
    gap = 8
    sw = w * 3 + gap * 2
    side = bytearray([32, 32, 36, 255] * (sw * h))
    for y in range(h):
        ro = y * w * 4
        so = y * sw * 4
        side[so:so + w * 4] = rbuf[ro:ro + w * 4]
        side[so + (w + gap) * 4:so + (2 * w + gap) * 4] = tbuf[ro:ro + w * 4]
        side[so + (2 * w + 2 * gap) * 4:so + (3 * w + 2 * gap) * 4] = diff_buf[ro:ro + w * 4]
    encode_png_rgba(side_path, sw, h, side)

    return {
        "compared_size": [w, h],
        "coresim_size": [rw, rh],
        "linux_size": [tw, th],
        "channel_delta": channel_delta,
        "masked_diff_pct": round(100.0 * over_masked / total_masked, 2),
        "full_diff_pct": round(100.0 * over_all / max(1, total_all), 2),
        "masked_any_diff_pct": round(100.0 * exact_masked / total_masked, 2),
        "masked_mean_rgb_diff": round(abs_sum_masked / (3.0 * total_masked), 2),
    }


def parse_nodes(raw: str, scale: float) -> list[dict]:
    out = []
    for line in re.findall(r'(?:[^";]|"(?:[^"\\]|\\.)*"|;(?! ))+', raw):
        m = re.search(r"\[(-?\d+),(-?\d+),(-?\d+),(-?\d+)\]", line)
        if not m:
            continue

        def field(k):
            v = re.search(k + r'="((?:[^"\\]|\\.)*)"', line)
            return v[1].replace('\\"', '"') if v else ""

        x0, y0, x1, y1 = (int(g) / scale for g in m.groups())
        out.append({
            "text": field("text"),
            "desc": field("desc"),
            "id": field(r"\bid"),
            "role": field("role"),
            "rect_pt": [round(x0, 1), round(y0, 1), round(x1 - x0, 1), round(y1 - y0, 1)],
        })
    return out


def compare_nodes(ref_nodes: list[dict], test_nodes: list[dict]) -> dict:
    def key_of(n):
        if n["id"]:
            return ("id", n["id"])
        label = n["text"] or n["desc"]
        return ("label", label) if label else None

    def index(nodes):
        # Keep repeated labels (such as rows with identical titles) in traversal order.
        result, counts = {}, {}
        for n in nodes:
            k = key_of(n)
            if k:
                counts[k] = counts.get(k, 0) + 1
                result[(k[0], k[1], counts[k])] = n
        return result

    def node_name(k):
        return f"{k[0]}={k[1]}" + (f"#{k[2]}" if k[2] > 1 else "")

    ref_by_key, test_by_key = index(ref_nodes), index(test_nodes)
    matched, missing, extra = [], [], []
    drifts = []
    for k, rn in ref_by_key.items():
        tn = test_by_key.get(k)
        if not tn:
            missing.append(node_name(k))
            continue
        rx, ry, rw, rh = rn["rect_pt"]
        tx, ty, tw, th = tn["rect_pt"]
        dx, dy, dw, dh = tx - rx, ty - ry, tw - rw, th - rh
        drift = max(abs(dx), abs(dy), abs(dw), abs(dh))
        drifts.append(drift)
        matched.append({
            "key": node_name(k),
            "coresim_pt": rn["rect_pt"],
            "linux_pt": tn["rect_pt"],
            "delta_pt": [round(dx, 1), round(dy, 1), round(dw, 1), round(dh, 1)],
            "max_delta_pt": round(drift, 1),
            "text_match": (rn["text"] or rn["desc"]) == (tn["text"] or tn["desc"]),
        })
    for k in test_by_key:
        if k not in ref_by_key:
            extra.append(node_name(k))

    return {
        "coresim_count": len(ref_by_key),
        "linux_count": len(test_by_key),
        "matched_count": len(matched),
        "missing_on_linux": missing,
        "extra_on_linux": extra,
        "median_drift_pt": round(statistics.median(drifts), 2) if drifts else 0.0,
        "max_drift_pt": round(max(drifts), 2) if drifts else 0.0,
        "matched": matched,
    }


def parse_display(reply):
    match = re.fullmatch(r"(\d+)x(\d+) @([0-9]+(?:\.[0-9]+)?)x", reply)
    if not match or min(map(float, match.groups())) <= 0:
        raise ValueError(f"invalid display reply: {reply!r}")
    return int(match[1]), int(match[2]), float(match[3])


def gate_failures(checkpoints, max_pixels, max_drift):
    failures = []
    if max_pixels is not None and not any("pixels" in c for c in checkpoints):
        failures.append("no screenshots to compare")
    if max_drift is not None and not any("nodes" in c for c in checkpoints):
        failures.append("no node checks to compare")
    for cp in checkpoints:
        name = cp["name"]
        if max_pixels is not None and "pixels" in cp:
            diff = cp["pixels"]["masked_diff_pct"]
            if diff > max_pixels:
                failures.append(f"{name}: pixel diff {diff:.2f}% > {max_pixels:.2f}%")
        if max_drift is not None and "nodes" in cp:
            nd = cp["nodes"]
            if not nd["matched_count"] or nd["missing_on_linux"] or nd["extra_on_linux"]:
                failures.append(f"{name}: incomplete node match ({nd['matched_count']} matched, "
                                f"{len(nd['missing_on_linux'])} missing, {len(nd['extra_on_linux'])} extra)")
            if any(not m["text_match"] for m in nd["matched"]):
                failures.append(f"{name}: different accessibility text")
            drift = nd["max_drift_pt"]
            if drift > max_drift:
                failures.append(f"{name}: node drift {drift:.2f} pt > {max_drift:.2f} pt")
    return failures


class ControlSession:
    def __init__(self, name: str, proc: subprocess.Popen, port: int, log_lines: deque):
        self.name = name
        self.proc = proc
        self.port = port
        self.log = log_lines
        self.sock = socket.create_connection(("127.0.0.1", port), timeout=90)
        self.file = self.sock.makefile("rw", encoding="utf-8", newline="\n")
        try:
            self.cmd("ping")
            self.cmd("settle 20000")
            self.width_px, self.height_px, self.scale = parse_display(self.cmd("display"))
        except Exception:
            self.file.close()
            self.sock.close()
            raise

    def raw(self, line: str) -> str:
        self.file.write(line + "\n")
        self.file.flush()
        reply = self.file.readline()
        if not reply:
            raise RuntimeError(f"{self.name} disconnected during `{line}`\n" + "\n".join(self.log))
        return reply.rstrip("\n")

    def cmd(self, line: str) -> str:
        r = self.raw(line)
        if r.startswith(("error", "unknown command", "not found:")):
            raise RuntimeError(f"{self.name} `{line}` -> {r}")
        return r

    def close(self):
        try:
            self.raw("quit parity-done")
        except Exception:
            pass
        try:
            self.file.close()
            self.sock.close()
        except Exception:
            pass
        try:
            self.proc.wait(timeout=15)
        except Exception:
            self.proc.kill()
            self.proc.wait()


def start_process(name: str, cmd: list[str], *, env=None, timeout: float = 180.0, port_override: int | None = None) -> ControlSession:
    proc = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", env=env)
    logs = deque(maxlen=40)
    port_box: list[int] = []
    ready = threading.Event()

    def reader():
        assert proc.stdout is not None
        for line in proc.stdout:
            logs.append(line.rstrip("\n"))
            m = re.match(r"\[apksim\] control port (\d+)", line)
            if m:
                port_box.append(port_override or int(m[1]))
                ready.set()
        ready.set()

    try:
        threading.Thread(target=reader, daemon=True).start()
        if not ready.wait(timeout) or not port_box:
            raise RuntimeError(f"{name} failed to emit control port within {timeout}s:\n" + "\n".join(logs))
        # Brief retry for Docker port-forward readiness
        deadline = time.monotonic() + 15
        while True:
            try:
                return ControlSession(name, proc, port_box[0], logs)
            except OSError:
                if time.monotonic() > deadline:
                    raise
                time.sleep(0.15)
    except BaseException:
        proc.kill()
        proc.wait()
        raise


def pick_free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def build_parity_fixture(work_dir: Path) -> Path:
    sdk = subprocess.check_output(["xcrun", "--sdk", "iphonesimulator", "--show-sdk-path"], text=True).strip()
    app = work_dir / "ParityFixture.app"
    app.mkdir(parents=True, exist_ok=True)
    src = work_dir / "main.m"
    src.write_text(PARITY_FIXTURE_SOURCE)
    exe = app / "ParityFixture"
    subprocess.run([
        "xcrun", "--sdk", "iphonesimulator", "clang", "-arch", "arm64",
        "-mios-simulator-version-min=17.0", "-isysroot", sdk, "-fobjc-arc", "-O2",
        str(src), "-framework", "UIKit", "-framework", "Foundation", "-framework", "CoreGraphics",
        "-framework", "QuartzCore", "-o", str(exe),
    ], check=True)
    plist = {
        "CFBundleExecutable": "ParityFixture",
        "CFBundleIdentifier": "dev.apksim.parity.fixture",
        "CFBundleName": "ParityFixture",
        "CFBundlePackageType": "APPL",
        "CFBundleShortVersionString": "1.0",
        "CFBundleVersion": "1",
        "LSRequiresIPhoneOS": True,
        "MinimumOSVersion": "17.0",
        "UIDeviceFamily": [1],
        "UILaunchScreen": {},
        "UISupportedInterfaceOrientations": ["UIInterfaceOrientationPortrait"],
    }
    with open(app / "Info.plist", "wb") as f:
        plistlib.dump(plist, f)
    return app


def find_docker_env() -> dict:
    env = dict(os.environ)
    if "DOCKER_HOST" not in env:
        colima = Path.home() / ".colima" / "default" / "docker.sock"
        if colima.exists():
            env["DOCKER_HOST"] = f"unix://{colima}"
    return env


def run_step_action(sess: ControlSession, step: dict) -> None:
    act = step["action"]
    arg = step.get("arg", "")
    if act in ("tap-text", "type", "key", "appearance", "open", "back"):
        line = f"{act} {arg}".strip()
        sess.cmd(line)
    elif act == "tap-pt":
        x, y = arg
        sess.cmd(f"tap {int(round(x * sess.scale))} {int(round(y * sess.scale))}")
    elif act in ("drag-pt", "swipe-pt"):
        x0, y0, x1, y1, ms = arg
        verb = "drag" if act == "drag-pt" else "swipe"
        sess.cmd(f"{verb} {int(round(x0 * sess.scale))} {int(round(y0 * sess.scale))} "
                 f"{int(round(x1 * sess.scale))} {int(round(y1 * sess.scale))} {int(ms)}")
    elif act == "wait":
        time.sleep(float(arg) / 1000.0)
    else:
        sess.cmd(f"{act} {arg}".strip())
    # CoreSimulator acknowledges appearance before the system crossfade finishes.
    # A paused intermediate frame can outlast the default 250 ms quiet period.
    sess.cmd("settle 15000 1500" if act == "appearance" and sess.name == "coresim" else "settle 15000")


def main() -> None:
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--app", type=Path, help="arm64 iOS Simulator .app or .app.zip")
    p.add_argument("--build-fixture", action="store_true", help="compile and run the built-in ParityFixture.app")
    p.add_argument("--flow", type=Path, help="JSON interaction flow file")
    p.add_argument("--device", default="iPhone 16 Pro", help="iOS device preset for both runners (default: iPhone 16 Pro)")
    p.add_argument("--out", type=Path, default=Path("/tmp/ipasim-parity"), help="output directory for shots, diffs, and report")
    p.add_argument("--linux-image", default=os.environ.get("APKSIM_IOS_IMAGE", "ipasim:test"),
                   help="Docker image for the Linux runner")
    p.add_argument("--linux-build", type=Path,
                   help="use a mounted development build instead of the image’s runner")
    p.add_argument("--ios-udid", help="optional existing CoreSimulator UDID to reuse")
    p.add_argument("--channel-delta", type=int, default=16, help="per-channel RGB threshold out of 255 (default: 16)")
    p.add_argument("--mask-top-pt", type=float, default=62.0, help="top status-bar/island mask in points (default: 62)")
    p.add_argument("--mask-bottom-pt", type=float, default=34.0, help="bottom home-indicator mask in points (default: 34)")
    p.add_argument("--max-pixel-diff", type=float, help="fail if any masked pixel diff exceeds this %%")
    p.add_argument("--max-node-drift", type=float, help="require matching nodes and labels and limit every geometry delta in points")
    args = p.parse_args()

    if not args.app and not args.build_fixture:
        p.error("specify --app PATH or --build-fixture")

    out_dir = args.out.resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    # Keep temporary app + shared screenshots under $HOME so Colima virtiofs mounts them seamlessly.
    work_root = ROOT / "work" / "parity-tmp"
    work_root.mkdir(parents=True, exist_ok=True)
    work_dir = Path(tempfile.mkdtemp(prefix="run-", dir=work_root))

    coresim = linux = container = None
    try:
        if args.build_fixture:
            app_path = build_parity_fixture(work_dir)
            flow = json.loads(args.flow.read_text()) if args.flow else DEFAULT_FIXTURE_FLOW
        else:
            app_path = args.app.resolve()
            if app_path.suffix == ".zip":
                bundle = ios_archive.inspect_archive(app_path)["bundleName"]
                ios_archive.safe_extract_zip(app_path, work_dir / "extracted")
                app_path = next(p for p in (work_dir / "extracted").rglob("*.app") if p.name == bundle and "__MACOSX" not in p.parts)
            flow = json.loads(args.flow.read_text()) if args.flow else {"steps": [{"name": "initial", "shot": True, "nodes": True}]}

        for step in flow["steps"]:
            if "name" in step and not re.fullmatch(r"[A-Za-z0-9_.-]+", step["name"]):
                p.error("checkpoint names must use letters, numbers, dots, hyphens or underscores")
            if "expect_text" in step and not step.get("nodes", True):
                p.error("expect_text requires nodes")

        # 1. Start CoreSimulator runner on macOS
        cs_state = work_dir / "coresim-state"
        cs_state.mkdir(parents=True, exist_ok=True)
        cs_env = dict(os.environ, APKSIM_HOME=str(cs_state))
        cs_cmd = [str(ROOT / "ipasim"), "--headless", "--control", "auto", "--ios-backend", "coresim",
                  "--locale", "en_US", "--timezone", "UTC", "--appearance", "light"]
        if args.ios_udid:
            cs_cmd += ["--ios-udid", args.ios_udid]
        else:
            cs_cmd += ["--ios-device", args.device, "--fresh"]
        cs_cmd.append(str(app_path))
        print(f"[parity] launching CoreSimulator ({args.device})...", flush=True)
        coresim = start_process("coresim", cs_cmd, env=cs_env, timeout=240.0)
        print(f"[parity] CoreSimulator ready: {coresim.width_px}x{coresim.height_px} @ {coresim.scale}x", flush=True)

        # 2. Start Linux runner in arm64 Docker container on the exact same .app binary
        linux_port = pick_free_port()
        mounts = []
        runner = "/usr/local/bin/apksim-ios-linux"
        if args.linux_build:
            mounts = ["-v", f"{args.linux_build.resolve()}:/build:ro"]
            runner = "/build/apksim-ios-linux"
        linux_state = work_dir / "linux-state"
        linux_data = work_dir / "linux-data"
        linux_shots = work_dir / "linux-shots"
        for d in (linux_state, linux_data, linux_shots):
            d.mkdir(parents=True, exist_ok=True)
        docker_env = find_docker_env()
        container = f"ipasim-parity-{work_dir.name}"
        linux_cmd = [
            "docker", "run", "--rm", "--init", "--name", container, "--platform", "linux/arm64",
            "-p", f"127.0.0.1:{linux_port}:{linux_port}",
            "-v", f"{app_path}:/input/Parity.app:ro",
            "-v", f"{linux_state}:/state", "-v", f"{linux_data}:/data",
            "-v", f"{linux_shots}:/shots", *mounts,
            "--entrypoint", runner, args.linux_image,
            "--control", str(linux_port), "--control-bind", "0.0.0.0",
            "--state", "/state", "--data", "/data",
            "--device", args.device, "--locale", "en_US", "--timezone", "UTC", "--appearance", "light",
            "/input/Parity.app",
        ]
        print(f"[parity] launching Linux runner ({args.device})...", flush=True)
        linux = start_process("linux", linux_cmd, env=docker_env, timeout=90.0, port_override=linux_port)
        print(f"[parity] Linux runner ready: {linux.width_px}x{linux.height_px} @ {linux.scale}x", flush=True)

        checkpoints = []
        behavior_failures = []
        for idx, step in enumerate(flow["steps"]):
            if "action" in step:
                run_step_action(coresim, step)
                run_step_action(linux, step)
                continue
            name = step.get("name", f"step-{idx}")
            cp = {"name": name}
            if step.get("shot", True):
                cs_png = out_dir / f"{name}-coresim.png"
                ln_tmp = linux_shots / f"{name}-linux.png"
                ln_png = out_dir / f"{name}-linux.png"
                coresim.cmd(f"shot {cs_png}")
                linux.cmd(f"shot /shots/{ln_tmp.name}")
                shutil.copy2(ln_tmp, ln_png)
                cmp_scale = min(coresim.scale, linux.scale)
                cp["pixels"] = compare_images(
                    cs_png, ln_png,
                    out_dir / f"{name}-diff.png",
                    out_dir / f"{name}-side-by-side.png",
                    channel_delta=args.channel_delta,
                    mask_top_px=int(round(args.mask_top_pt * cmp_scale)),
                    mask_bottom_px=int(round(args.mask_bottom_pt * cmp_scale)),
                )
            if step.get("nodes", True):
                cs_nodes = parse_nodes(coresim.cmd("nodes"), coresim.scale)
                ln_nodes = parse_nodes(linux.cmd("nodes"), linux.scale)
                cp["nodes"] = compare_nodes(cs_nodes, ln_nodes)
                (out_dir / f"{name}-nodes.json").write_text(json.dumps({"coresim": cs_nodes, "linux": ln_nodes}, indent=2))
                if "expect_text" in step:
                    want = step["expect_text"]
                    cs_has = any(want in (n["text"] or n["desc"]) for n in cs_nodes)
                    ln_has = any(want in (n["text"] or n["desc"]) for n in ln_nodes)
                    cp["expect_text"] = {"want": want, "coresim": cs_has, "linux": ln_has}
                    if not (cs_has and ln_has):
                        behavior_failures.append(f"{name}: expected {want!r} (coresim={cs_has}, linux={ln_has})")
            checkpoints.append(cp)

        pixel_diffs = [c["pixels"]["masked_diff_pct"] for c in checkpoints if "pixels" in c]
        node_drifts = [c["nodes"]["median_drift_pt"] for c in checkpoints if "nodes" in c]
        gates = gate_failures(checkpoints, args.max_pixel_diff, args.max_node_drift)
        summary = {
            "gate_failures": gates,
            "app": str(app_path),
            "device": args.device,
            "coresim_size": [coresim.width_px, coresim.height_px],
            "coresim_scale": coresim.scale,
            "linux_size": [linux.width_px, linux.height_px],
            "linux_scale": linux.scale,
            "median_pixel_diff_pct": round(statistics.median(pixel_diffs), 2) if pixel_diffs else 0.0,
            "worst_pixel_diff_pct": round(max(pixel_diffs), 2) if pixel_diffs else 0.0,
            "median_node_drift_pt": round(statistics.median(node_drifts), 2) if node_drifts else 0.0,
            "behavior_failures": behavior_failures,
            "checkpoints": checkpoints,
        }
        (out_dir / "report.json").write_text(json.dumps(summary, indent=2))

        md_lines = [
            f"# iOS Visual & Layout Parity Report ({args.device})",
            "",
            "| Checkpoint | Masked Pixel Diff (>%d/255) | Mean RGB Diff | Matched Nodes | Median Drift (pt) | Max Drift (pt) |" % args.channel_delta,
            "|---|---:|---:|---:|---:|---:|",
        ]
        for c in checkpoints:
            px = c.get("pixels", {})
            nd = c.get("nodes", {})
            md_lines.append(
                f"| `{c['name']}` | {px.get('masked_diff_pct', 0):.2f}% | {px.get('masked_mean_rgb_diff', 0):.2f} | "
                f"{nd.get('matched_count', 0)}/{nd.get('coresim_count', 0)} | {nd.get('median_drift_pt', 0):.2f} | {nd.get('max_drift_pt', 0):.2f} |"
            )
        md_lines.append("")
        md_lines.append(f"- **Median pixel diff:** {summary['median_pixel_diff_pct']:.2f}% (worst: {summary['worst_pixel_diff_pct']:.2f}%)")
        md_lines.append(f"- **Median node layout drift:** {summary['median_node_drift_pt']:.2f} pt")
        if behavior_failures:
            md_lines.append(f"- **Behavior mismatches:** {'; '.join(behavior_failures)}")
        report_md = "\n".join(md_lines) + "\n"
        (out_dir / "report.md").write_text(report_md)
        print("\n" + report_md, flush=True)

        for failure in gates:
            print(f"FAIL: {failure}", file=sys.stderr)
        if behavior_failures or gates:
            sys.exit(1)
    finally:
        if linux:
            linux.close()
        if container:
            # Killing a timed-out docker client leaves its container running.
            # --rm may already have removed it after a normal quit.
            try:
                removed = subprocess.run(["docker", "rm", "-f", container], env=docker_env, timeout=20,
                                         stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
                if removed.returncode and "No such container" not in removed.stderr:
                    print(f"Could not remove {container}: {removed.stderr.strip()}", file=sys.stderr)
            except (OSError, subprocess.TimeoutExpired) as exc:
                print(f"Could not remove {container}: {exc}", file=sys.stderr)
        if coresim:
            coresim.close()
        pool = work_dir / "coresim-state" / "ios" / "pool"
        if pool.is_dir() and not args.ios_udid:
            subprocess.run(["xcrun", "simctl", "--set", str(pool), "shutdown", "all"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            subprocess.run(["xcrun", "simctl", "--set", str(pool), "delete", "all"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        shutil.rmtree(work_dir, ignore_errors=True)


if __name__ == "__main__":
    main()
