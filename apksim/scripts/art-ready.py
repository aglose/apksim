#!/usr/bin/env python3
"""Is `--engine art` ready? Runs real apps on it and judges each one: docs/art-ready.md.

  scripts/art-ready.py --set SET.json [--reference REF] [--out DIR] [--json FILE] [--only NAME[,NAME]]
  scripts/art-ready.py --set SET.json --record-reference REF [--default-checkout DIR]     (Mac: the default engine)

Each app is launched headless without a network, must draw its main content, react to a scripted interaction, survive
two activity recreations and stay quiet in the log. With --reference its screens are compared with a recording of the
default engine. Only the Python standard library, Java and work/art.jar are used, so the same command runs on Windows.
Exit status: 0 when enough apps are usable and the limits hold, 1 when not, 2 when the set or the setup is wrong.
"""
import argparse
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import runpy
import shutil
import socket
import stat
import statistics
import struct
import subprocess
import sys
import tempfile
import time
import unicodedata
import zipfile
import zlib

import art_jdk

ROOT = Path(__file__).resolve().parents[1]
SLOW = ("flutter", "rn")  # stacks that boot an engine of their own from native code
STACKS = ("view", "compose") + SLOW
FIRST_FRAME_MS = {"view": 3000, "compose": 3000, "flutter": 15000, "rn": 15000}
TAP_MS = 150
MIN_RECALL = 0.8      # of the reference's visible labels
MIN_PRECISION = 0.6   # of the labels shown, those the reference has: a second copy of a screen is not the same screen
MIN_INK = 0.003       # pixels unlike the background
MIN_DETAIL = 0.001    # pixels beside a clearly different one: a gradient alone has ink and no detail
MIN_DETAIL_OF_REFERENCE = 0.3
MIN_ALIKE = 0.75      # `alike` of two screens that hold no text at all
MIN_STROKES = 6       # vertical edges in a label's box that make it more than a line or a frame
MIN_STROKES_OF_REFERENCE = 0.3
REFERENCE = 2         # 2: with the box of each label
STAGES = ("first", "changed", "recreated", "idle")


class SetupError(Exception):
    """The set, the reference or this machine is wrong: no verdict about the engine."""


class Failure(Exception):
    """The app is not usable. `kind` is stable, for counting."""
    def __init__(self, kind, detail=""):
        super().__init__(f"{kind}: {detail}" if detail else kind)
        self.kind = kind


# ---- pictures: PNG in and out, and what tells an empty screen from a full one

def read_png(data):
    """(width, height, [row of RGB bytes]) of an 8-bit RGB or RGBA PNG that is not interlaced."""
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("not a PNG")
    at, packed, width = 8, [], 0
    while at + 8 <= len(data):
        size, kind = struct.unpack(">I4s", data[at:at + 8])
        body = data[at + 8:at + 8 + size]
        if kind == b"IHDR":
            width, height, depth, colour, _, _, interlace = struct.unpack(">IIBBBBB", body)
            if depth != 8 or colour not in (2, 6) or interlace:
                raise ValueError(f"unsupported PNG: depth {depth}, colour type {colour}, interlace {interlace}")
        elif kind == b"IDAT":
            packed.append(body)
        at += size + 12
    if not width:
        raise ValueError("PNG without a header")
    raw = zlib.decompress(b"".join(packed))
    bpp = 3 if colour == 2 else 4
    stride = width * bpp
    if len(raw) != height * (stride + 1):
        raise ValueError("truncated PNG")
    rows, prior = [], bytearray(stride)
    for y in range(height):
        start = y * (stride + 1)
        filtered, row = raw[start], bytearray(raw[start + 1:start + 1 + stride])
        if filtered == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 255
        elif filtered == 2:
            row = bytearray([(a + b) & 255 for a, b in zip(row, prior)])
        elif filtered == 3:
            for i in range(stride):
                row[i] = (row[i] + ((row[i - bpp] if i >= bpp else 0) + prior[i] >> 1)) & 255
        elif filtered == 4:
            for i in range(bpp):
                row[i] = (row[i] + prior[i]) & 255
            for i in range(bpp, stride):
                a, b, c = row[i - bpp], prior[i], prior[i - bpp]
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - c - c)
                row[i] = (row[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        elif filtered:
            raise ValueError(f"PNG filter {filtered}")
        prior = row
        if bpp == 4:
            rgb = bytearray(width * 3)
            for channel in range(3):
                rgb[channel::3] = row[channel::4]
            rows.append(rgb)
        else:
            rows.append(row)
    return width, height, rows


def write_png(path, width, rows):
    def chunk(kind, body):
        return struct.pack(">I", len(body)) + kind + body + struct.pack(">I", zlib.crc32(kind + body))
    raw = b"".join(b"\0" + bytes(r) for r in rows)
    Path(path).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, len(rows), 8, 2, 0, 0, 0))
                           + chunk(b"IDAT", zlib.compress(raw, 6)) + chunk(b"IEND", b""))


def half(picture):
    width, height, rows = picture
    small = []
    for row in rows[::2]:
        out = bytearray(len(range(0, width, 2)) * 3)
        for channel in range(3):
            out[channel::3] = row[channel::3][::2]
        small.append(out)
    return len(range(0, width, 2)), len(small), small


def side_by_side(left, right, path):
    """LEFT (the reference) and RIGHT at half size on one picture, with a red line between them."""
    (lw, lh, a), (rw, rh, b) = half(left), half(right)
    rows = []
    for y in range(max(lh, rh)):
        rows.append((a[y] if y < lh else bytearray(lw * 3)) + bytearray(b"\xff\0\0" * 4)
                    + (b[y] if y < rh else bytearray(rw * 3)))
    write_png(path, lw + rw + 4, rows)


def grey(picture, step=4):
    """Luminance of every STEPth pixel. The status bar is left out: its clock and icons say nothing about the app."""
    _, height, rows = picture
    return [[(3 * r + 6 * g + b) // 10 for r, g, b in zip(row[0::3 * step], row[1::3 * step], row[2::3 * step])]
            for row in rows[height * 3 // 100::step]]


def measure(picture):
    """{ink, detail, colours, background}: the share of pixels unlike the commonest colour, the share that differ clearly
    from the pixel to the right or below, how many colours there are (rounded, up to 1000), and the commonest."""
    _, height, rows = picture
    counts = {}
    for row in rows[height * 3 // 100::4]:
        for r, g, b in zip(row[0::12], row[1::12], row[2::12]):
            key = (r >> 3, g >> 3, b >> 3)
            counts[key] = counts.get(key, 0) + 1
    total = sum(counts.values())
    lum = grey(picture)
    edges = sum(abs(a - b) > 12 for row in lum for a, b in zip(row, row[1:]))
    edges += sum(abs(a - b) > 12 for row, below in zip(lum, lum[1:]) for a, b in zip(row, below))
    ground = max(counts, key=counts.get)
    return {"ink": round(1 - counts[ground] / total, 5), "detail": round(edges / total, 5),
            "colours": min(1000, len(counts)), "background": "#%02x%02x%02x" % tuple(c << 3 for c in ground)}


def empty(stats, reference=None):
    """Why a measured screen counts as empty, or None."""
    if stats["colours"] == 1:
        return "one colour"
    if stats["ink"] < MIN_INK:
        return f"almost empty, {stats['ink']:.2%} of it drawn"
    if stats["detail"] < MIN_DETAIL:
        return f"no detail ({stats['detail']:.2%})"
    if reference and stats["detail"] < reference["detail"] * MIN_DETAIL_OF_REFERENCE:
        return f"{stats['detail']:.2%} detail where the default engine has {reference['detail']:.2%}"
    return None


def alike(a, b, across=12, down=26):
    """0-1: how well the edges of two screens lie in the same places (a correlation, so flat screens score 0)."""
    def cells(picture):
        lum = grey(picture)
        height, width = len(lum), len(lum[0])
        grid = [0] * (across * down)
        for y, row in enumerate(lum):
            line = y * down // height * across
            for x in range(width - 1):
                if abs(row[x] - row[x + 1]) > 12:
                    grid[line + x * across // width] += 1
        return grid
    x, y = cells(a), cells(b)
    mx, my = sum(x) / len(x), sum(y) / len(y)
    top = sum((p - mx) * (q - my) for p, q in zip(x, y))
    low = (sum((p - mx) ** 2 for p in x) * sum((q - my) ** 2 for q in y)) ** 0.5
    return round(max(0.0, top / low), 3) if low else 0.0


def edges(picture, box):
    """For each row of BOX, the columns where one pixel differs clearly from the next. A field's underline or a flat
    ground has next to none, whatever its size, and any text or icon has."""
    width, height, rows = picture
    left, top, right, bottom = max(0, box[0]), max(0, box[1]), min(width, box[2]), min(height, box[3])
    found = []
    for row in rows[top:bottom]:
        line = [(3 * r + 6 * g + b) // 10 for r, g, b in zip(*(row[3 * left + c:3 * right:3] for c in range(3)))]
        found.append([x for x, (p, q) in enumerate(zip(line, line[1:])) if abs(p - q) > 12])
    return found


def inside(box):
    """BOX without its margin, where a round key, a filled button or an outlined field has its own edge and a field its
    floating hint. A circle's edge is at most 15% of the box away from the box."""
    edge = min(40, min(box[2] - box[0], box[3] - box[1]) // 5)
    return [box[0] + edge, box[1] + edge, box[2] - edge, box[3] - edge]


def lines(found):
    """(first, past the last) of the rows that hold one line of text or an icon each."""
    runs = []
    for y, row in enumerate(found):
        if row and runs and y - runs[-1][1] <= 2:
            runs[-1][1] = y + 1
        elif row:
            runs.append([y, y + 1])
    return runs


def strokes(found, height):
    """How many edges the rows FOUND of a line HEIGHT rows high have. A text cursor blinks and is not the text: it is
    thin and as high as the line, so two near columns have an edge in every row."""
    columns = {}
    for row in found:
        for x in row:
            columns[x] = columns.get(x, 0) + 1
    full = [x for x, n in columns.items() if height >= 16 and n >= height]
    cursor = {x for x in full if any(0 < abs(x - y) < 6 for y in full)}
    return sum(n for x, n in columns.items() if x not in cursor)


def painted(other, theirs, picture, box):
    """Whether what the reference OTHER shows in the box THEIRS is in BOX of PICTURE too, line by line: a hint that is
    still there does not stand in for the value under it. One engine may name an item and the other the text in it, so
    the reference's own place counts as well."""
    return drawn_in(other, theirs, picture, box) or box != theirs and drawn_in(other, theirs, picture, theirs)


def drawn_in(other, theirs, picture, box):
    a, b = inside(theirs), inside(box)
    want, have = edges(other, a), edges(picture, b)
    judged = False
    for top, bottom in lines(want):
        height = bottom - top
        count = strokes(want[top:bottom], height)
        cut = (top == 0 or bottom == len(want)) and height * 4 < len(want)  # the rest of a line at the margin
        if count < MIN_STROKES or cut:
            continue
        judged = True
        # The same place seen from the middle of the box, with room for another font's metrics and a picture's scale.
        shift = (len(have) - len(want)) // 2
        spare = max(8, height // 2, abs(len(have) - len(want)))
        near = have[max(0, top + shift - spare):max(0, bottom + shift + spare)]
        if strokes(near, height) < count * MIN_STROKES_OF_REFERENCE:
            return False
    if judged:
        return True
    count = sum(map(len, edges(other, theirs)))  # all it has is at the margin
    return count < MIN_STROKES or sum(map(len, edges(picture, box))) >= count * MIN_STROKES_OF_REFERENCE


def undrawn(theirs, other, mine, picture):
    """Labels that both engines list and only the reference's picture shows: a value that is set and never painted, or a
    button without its icon. THEIRS and MINE are [label, box] of the pictures OTHER and PICTURE."""
    lost, left = [], list(theirs)
    for label, box in mine:
        same = [x for x in left if x[0] == label]
        if not same:
            continue
        near = min(same, key=lambda x: sum(abs(p - q) for p, q in zip(x[1], box)))
        left.remove(near)
        if not painted(other, near[1], picture, box):
            lost.append(label)
    return lost


def moved(a, b):
    """The share of pixels that clearly differ between two screens."""
    x, y = grey(a), grey(b)
    pairs = [(p, q) for r, s in zip(x, y) for p, q in zip(r, s)]
    return sum(abs(p - q) > 12 for p, q in pairs) / max(1, len(pairs))


# ---- what a screen says: `nodes`, compared as normalized labels

NODE = re.compile(r'\[(-?\d+),(-?\d+),(-?\d+),(-?\d+)\] ((?:[a-z-]+(?:="(?:[^"\\]|\\.)*")? ?)*)')
ATTR = re.compile(r'([a-z-]+)(?:="((?:[^"\\]|\\.)*)")?')
ESCAPE = {"n": "\n", "r": "\r", "t": "\t"}
DATE = re.compile(r"\b(?:mon|tues?|wed(?:nes)?|thu(?:rs)?|fri|sat(?:ur)?|sun)(?:day)?\b"
                  r"|\b(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?"
                  r"|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b")


def parse_nodes(answer, width=822, height=1782):
    """[{labels, box, flags}] of the nodes whose middle is on the screen."""
    found = []
    for m in NODE.finditer(answer):
        left, top, right, bottom = map(int, m.groups()[:4])
        attrs = {k: re.sub(r"\\(.)", lambda e: ESCAPE.get(e[1], e[1]), v) for k, v in ATTR.findall(m[5])}
        x, y = (left + right) // 2, (top + bottom) // 2
        if "offscreen" in attrs or right <= left or bottom <= top or not (0 <= x < width and 0 <= y < height):
            continue
        labels = {normal(attrs.get(k, "")) for k in ("text", "desc", "hint")} - {""}
        exact = {" ".join(attrs.get(k, "").lower().split()) for k in ("text", "desc", "hint")} - {""}
        found.append({"labels": sorted(labels), "exact": sorted(exact), "at": [x, y], "box": [left, top, right, bottom],
                      "clickable": "clickable" in attrs, "field": "field" in attrs or "password-field" in attrs})
    return found


def normal(text):
    """A label without what differs between two honest runs: case, spacing, icon glyphs, numbers and dates."""
    text = unicodedata.normalize("NFKC", text)
    text = "".join(" " if unicodedata.category(c) in ("Cc", "Cf", "Co", "Cn", "Zs", "Zl", "Zp") else c for c in text)
    text = re.sub(r"\d+", "#", " ".join(text.split()).lower())
    if "#" in text:
        text = re.sub(r"\b([ap])\.?m\b\.?", "am", DATE.sub("@", text))
    return text


def labels(nodes, ignore=()):
    """Every visible label, once per node that has it."""
    out = [x for n in nodes for x in n["labels"] if any(c.isalnum() for c in x) or "#" in x]
    return [x for x in out if not any(re.search(p, x) for p in ignore)]


def says(label, shown):
    """Whether the screen says LABEL: as a label of its own, inside a longer one, or, for a sentence, nearly all its
    words. Compose merges a row's texts into one label and Views do not, so equality alone would tell engines apart."""
    if label in shown:
        return True
    text = " \n ".join(shown)
    if re.search(r"(?<!\w)" + re.escape(label) + r"(?!\w)", text):
        return True
    words = re.findall(r"\w+|#", label)
    have = set(re.findall(r"\w+|#", text))
    return len(words) > 3 and sum(w in have for w in words) >= 0.9 * len(words)


def compare(reference, shown):
    """{recall, precision, missing} of the labels on two screens."""
    want = sorted(set(reference))
    missing = [x for x in want if not says(x, shown)]
    spare = list(reference)
    known = 0
    for x in shown:
        if x in spare:
            spare.remove(x)
            known += 1
        elif x not in reference and says(x, reference):
            known += 1
    return {"recall": round(1 - len(missing) / len(want), 3) if want else 1.0,
            "precision": round(known / len(shown), 3) if shown else 0.0, "missing": missing}


# ---- the log

# Not at the start of the line only: an app that prints without a newline leaves its text in front.
OURS = re.compile(r"\[apksim\] art: (?!interpreting ARM64)(.*)")
LOGCAT = re.compile(r"^\d\d-\d\d \S+\s+\d+\s+\d+ [VDIWEF] .*?: ")  # the default engine's; the interpreter prints L/TAG: MESSAGE
BAD = re.compile(r"(\S*UnsupportedOperationException.*|(?:\S*\.)?UnsatisfiedLinkError.*|\S*unsupported import.*"
                 r"|not supported by the art engine.*|FATAL EXCEPTION.*|Exception in thread .*|\buncaught\b.*)", re.I)
TRACE = re.compile(r"(?:Caused by: )?((?:[a-z_]\w*\.)+[\w$]*(?:Exception|Error)\b.*)")


def same_trouble(a, b):
    """Whether two log findings are one: equal but for numbers, or both the missing network, which every host words
    in its own way."""
    network = r"(?:java|javax)\.net\.\S*(?:Exception|Error)"
    return normal(a) == normal(b) or bool(re.match(network, a) and re.match(network, b))


def scan(log, known=()):
    """Lines that say the engine lacks a call, and exceptions that reached the log. KNOWN are the same findings of the
    default engine's log: what the app does on both is the app's own business."""
    found = []
    for text in log.splitlines():
        text = LOGCAT.sub("", text)
        m = OURS.search(text) or BAD.search(text) or TRACE.match(text)
        item = m[1].strip()[:300] if m else None
        if item and item not in found and not any(same_trouble(item, k) for k in known):
            found.append(item)
    return found


# ---- the set

def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def script_id(app):
    return hashlib.sha256(json.dumps(app.get("steps", []), sort_keys=True).encode()).hexdigest()[:16]


ACTIONS = ("tap", "tapAt", "type", "back", "key", "drag", "wait")


def check_app(app):
    name = app.get("name", "")
    if name in (".", "..") or not re.fullmatch(r"[\w.-]+", name):
        raise SetupError(f"bad app name {name!r}")
    if app.get("excluded"):
        return
    if app.get("stack") not in STACKS:
        raise SetupError(f"{name}: stack must be one of {', '.join(STACKS)}")
    if bool(app.get("path")) == bool(app.get("pinned")):
        raise SetupError(f"{name}: give a path or a pinned name")
    steps = app.get("steps") or []
    for step in steps:
        if sum(k in step for k in ACTIONS) != 1:
            raise SetupError(f"{name}: a step does exactly one of {', '.join(ACTIONS)}: {step}")
        if "wait" in step and (step.get("shows") or step.get("gone") or step.get("moves")):
            raise SetupError(f"{name}: put change assertions on the action, not a wait")
    if app.get("noInteraction"):
        if steps:
            raise SetupError(f"{name}: noInteraction gives the reason why there are no steps")
    elif not any(s.get("shows") or s.get("gone") or s.get("moves") for s in steps):
        raise SetupError(f"{name}: no step says what must change (shows, gone or moves)")


def load_set(path, only=None):
    apps = json.loads(Path(path).read_text(encoding="utf-8"))["apps"]
    for app in apps:
        check_app(app)
    names = [a["name"] for a in apps]
    if len(set(names)) != len(names):
        raise SetupError("two apps share a name")
    if only:
        unknown = set(only) - set(names)
        if unknown:
            raise SetupError(f"not in the set: {', '.join(sorted(unknown))}")
        apps = [a for a in apps if a["name"] in only]
    return apps


def find_apk(app, cache, folder):
    """The app's file: its path ($VAR expanded), the same file name under --apks, or the pinned download."""
    if app.get("pinned"):
        listed = {a["name"]: a for a in json.loads((ROOT / "scripts/corpus.json").read_text(encoding="utf-8"))["apps"]}
        if app["pinned"] not in listed:
            raise SetupError(f"{app['name']}: scripts/corpus.json has no {app['pinned']}")
        path, error = runpy.run_path(str(ROOT / "scripts/corpus.py"))["fetch"](listed[app["pinned"]], str(cache))
        if error:
            raise SetupError(f"{app['name']}: {error}")
        return Path(path).resolve()
    path = Path(os.path.expandvars(app["path"]))
    if not path.is_file() and folder:
        name = re.split(r"[\\/]", app["path"])[-1]
        path = next(iter(sorted(Path(folder).rglob(app.get("file", name)))), path)
    if not path.is_file():
        raise SetupError(f"{app['name']}: no APK at {path}")
    if app.get("sha256") and digest(path) != app["sha256"]:
        raise SetupError(f"{app['name']}: {path} is another build than the set's")
    return path.resolve()


# ---- a running app

class Engine:
    """How to start an engine. COMMAND replaces the interpreter in this script's own tests."""
    def __init__(self, name="art", command=None, checkout=ROOT, home=None):
        self.name, self.command, self.checkout, self.home = name, command, Path(checkout), home

    @classmethod
    def installed(cls, directory, home):
        launcher = directory.resolve() / "apksim"
        # Without both the release marker and executable java, find_art_jdk can fall back to a host JDK.
        java = launcher.parent / "work/jre/bin/java"
        if not (launcher.parent / "work/release").is_file() or not all(
                path.is_file() and os.access(path, os.X_OK) for path in (launcher, java)):
            raise SetupError(f"expected a macOS installation in {directory}")
        return cls(command=[str(launcher), "--engine", "art", "--no-defaults"], home=home)

    def argv(self, app, apk, limit):
        options = ["--headless", "--no-network", "--control", "auto", "--timeout", str(limit)]
        if self.name == "default":
            return [str(self.checkout / "apksim"), *options, "--fresh", "--no-autofill",
                    *app.get("defaultFlags", []), str(apk)]
        with zipfile.ZipFile(apk) as z:
            native = any(n.startswith("lib/arm64-v8a/") and n.endswith(".so") for n in z.namelist())
        if native:
            options += ["--allow-native", "--translate-arm64"]
        # Source builds use Java directly with the same heap and compiler options as both launchers.
        command = self.command or art_jdk.windows_launcher(native=native, apk=apk)
        return [*command, *options, *app.get("flags", []), str(apk)]

    def env(self):
        if self.name == "art" and self.home:
            # Like art-release-check.py, keep host Java overrides, launcher settings and caches out.
            return dict(HOME=str(self.home), PATH="/usr/bin:/bin:/usr/sbin:/sbin", APKSIM_HOME=str(self.home),
                        APKSIM_STANDBY="0", APKSIM_NO_DEFAULTS="1", APKSIM_LOGCAT="1", APKSIM_NO_TRAIN="1")
        env = dict(os.environ, APKSIM_STANDBY="0", APKSIM_NO_DEFAULTS="1", APKSIM_DEVICE_PROFILE="", APKSIM_LOGCAT="1")
        if self.name == "art" and platform.system() == "Darwin":
            env.setdefault("MallocSpaceEfficient", "1")  # match the Bash launcher for JIT allocations
        if self.home:
            env["APKSIM_HOME"] = str(self.home)
        return env

    def prepare(self, apk):
        """The default engine's caches, so that its footprint is a usual launch's and not a first one's."""
        if self.name == "default":
            subprocess.run([str(self.checkout / "apksim"), "--prepare", str(apk)], env=self.env(), check=False,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=600)


class App:
    """One launch and its control connection."""
    def __init__(self, engine, app, apk, folder, limit=300):
        self.engine, self.folder = engine, folder
        # The two launcher sandboxes grant writes to different screenshot directories.
        shots = "screenshots" if engine.name == "art" else "shots"
        self.shots = Path(engine.home) / shots / app["name"] if engine.home else folder
        self.shots.mkdir(parents=True, exist_ok=True)
        self.log_path = folder / "log.txt"
        self.socket = self.stream = None
        self.started = time.monotonic()
        with self.log_path.open("wb") as out:
            self.process = subprocess.Popen(engine.argv(app, apk, limit), stdin=subprocess.DEVNULL, stdout=out,
                                            stderr=subprocess.STDOUT, env=engine.env())

    def log(self):
        return self.log_path.read_text(encoding="utf-8", errors="replace")

    def died(self):
        """The reason in the log of a process that ended by itself."""
        try:
            code = self.process.wait(20)
        except subprocess.TimeoutExpired:
            return Failure("not responding", "it closed the control connection and still runs")
        lines = self.log().splitlines()
        own = [i for i, s in enumerate(lines) if OURS.search(s)]
        detail = OURS.search(lines[own[-1]])[1] if own else next((s for s in reversed(lines) if s.strip()), "no output")
        kind = {2: "unsupported", 10: "guest exception", 124: "timeout"}.get(code, "ended")
        cause = [s.strip() for s in lines[own[-1] + 1:own[-1] + 4] if s.startswith("  ")] if own else []
        return Failure(kind, f"exit {code}, {' / '.join([detail, *cause])[:400]}")

    def wait_first_frame(self, limit):
        """Milliseconds from starting the process to its first frame, as seen from here."""
        while True:
            log = self.log()
            if re.search(r"^\[apksim\] first-frame\s+\d+ ms", log, re.M):
                ms = round((time.monotonic() - self.started) * 1000)
                if self.engine.name == "art" and not re.search(r"^\[apksim\] experimental art engine\b", log, re.M):
                    raise Failure("wrong engine", "first frame without the ART startup message")
                port = re.search(r"control port (\d+)", log)
                if port:
                    try:
                        self.socket = socket.create_connection(("127.0.0.1", int(port[1])), 10)
                    except OSError:  # it ended right after the frame
                        raise self.died() from None
                    self.stream = self.socket.makefile("rwb")
                    return ms
            if self.process.poll() is not None:
                raise self.died()
            if time.monotonic() - self.started > limit:
                raise Failure("no first frame", f"in {limit} s")
            time.sleep(0.02)

    def send(self, line, limit=60):
        self.socket.settimeout(limit)
        try:
            self.stream.write((line + "\n").encode())
            self.stream.flush()
            answer = self.stream.readline()
        except socket.timeout:
            raise Failure("not responding", f"{line.split()[0]} unanswered for {limit} s") from None
        except OSError:
            answer = b""
        if not answer:
            raise self.died()
        return answer.decode("utf-8", "replace").strip()

    def do(self, line):
        answer = self.send(line)
        if answer.startswith("error"):
            raise Failure("command refused", f"{line.split()[0]}: {answer}")
        return answer

    def nodes(self):
        return parse_nodes(self.do("nodes"))

    def shot(self, name):
        path = self.shots / (name + ".png")
        path.unlink(missing_ok=True)
        self.do(f"shot {path.resolve()}")
        kept = self.folder / (name + ".png")
        if kept != path:
            shutil.move(path, kept)
        return kept

    def drawn(self):
        """What identifies the pixels now on the screen, drawn afresh."""
        if self.engine.name == "art":
            return self.do("redraw")
        return hashlib.sha256(self.shot("frame").read_bytes()).hexdigest()

    def quit(self):
        try:
            self.stream.write(b"quit\n")
            self.stream.flush()
            self.stream.readline()
        except OSError:
            pass
        try:
            code = self.process.wait(20)
        except subprocess.TimeoutExpired:
            raise Failure("does not quit") from None
        if code:
            raise self.died()

    def close(self):
        if self.stream:
            for part in (self.stream, self.socket):
                try:
                    part.close()
                except OSError:
                    pass
        elif self.socket:
            self.socket.close()
        if self.process.poll() is None:
            self.process.terminate()
            try:
                self.process.wait(10)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        for scrap in ("frame.png", "before.png", "after.png", "noise.png"):
            (self.folder / scrap).unlink(missing_ok=True)


# ---- judging one app

def settled(app, limit, ready=lambda nodes: True):
    """The nodes once READY holds and two readings agree, or the last ones after LIMIT seconds."""
    end, before = time.monotonic() + limit, None
    while True:
        nodes = app.nodes()
        same = before is not None and labels(nodes) == labels(before)
        if (same and ready(nodes)) or time.monotonic() > end:
            return nodes
        before = nodes
        time.sleep(0.25)


def target(nodes, label, nth=0):
    """Where to tap for LABEL: the node that says exactly it, else the one that says least besides it."""
    want = normal(label)
    exact = [n for n in nodes if label.lower() in n["exact"]]
    near = [] if re.search(r"\d", label) else sorted((n for n in nodes if any(says(want, [x]) for x in n["labels"])), key=lambda n: len(max(n["labels"], key=len)))
    found = exact or near
    return found[nth]["at"] if len(found) > nth else None


def shows(nodes, label):
    if re.search(r"\d", label):  # a script means the very number, which the comparison of screens leaves out
        return any(label.lower() == x for n in nodes for x in n["exact"])
    return says(normal(label), labels(nodes))


def perform(app, step, index, result, reference, patience):
    """Does one step and waits for what it must change. Appends a tap's time to its first changed frame."""
    before = app.nodes()
    nameless = bool(reference) and not labels(before)  # judged by the picture at the end of the script
    for label in step.get("shows", []):
        if shows(before, label):
            raise Failure("dead interaction", f"step {index + 1} should bring up {label!r}, which was there before")
    for label in step.get("gone", []):
        if not shows(before, label) and not nameless:
            raise Failure("dead interaction", f"step {index + 1} should remove {label!r}, which was not there")
    want, gone = step.get("shows", []), step.get("gone", [])
    noise = 0
    if want or gone or step.get("moves"):
        still = read_png(app.shot("before").read_bytes())
    if step.get("moves"):
        time.sleep(0.5)
        noise = moved(still, read_png(app.shot("noise").read_bytes()))
    place = None
    if "tap" in step:
        place = target(before, step["tap"], step.get("nth", 0))
        if place is None and nameless:
            place = reference["taps"].get(str(index))  # tap where the reference did
        if place is None:
            raise Failure("tap target missing", f"{step['tap']!r} is not on the screen")
        result["taps"][str(index)] = place
    elif "tapAt" in step:
        place = step["tapAt"]
    if place:
        line = "tap {} {}".format(*place)
    elif "type" in step:
        line = "type " + step["type"]
    elif "key" in step:
        line = "key " + step["key"]
    elif "drag" in step:
        line = "drag " + " ".join(map(str, step["drag"]))
    elif "back" in step:
        line = "back"
    else:
        time.sleep(step["wait"] / 1000)
        return
    timed = place and app.engine.name == "art"
    old = app.drawn() if timed else None
    start = time.monotonic()
    app.do(line)
    if timed:
        while app.drawn() == old:
            if time.monotonic() - start > patience:
                raise Failure("dead interaction", f"step {index + 1} ({line}) changed no pixel in {patience} s")
        result["tapMs"].append(round((time.monotonic() - start) * 1000, 1))
    if want or gone:
        nodes = settled(app, patience, lambda n: all(shows(n, x) for x in want) and not any(shows(n, x) for x in gone))
        lost = [x for x in want if not shows(nodes, x)] + ["no " + x for x in gone if shows(nodes, x)]
        if lost and not (nameless and not labels(nodes)):
            raise Failure("dead interaction", f"step {index + 1} ({line}) did not lead to {', '.join(lost)}")
        # The names can change under a picture that does not: a splash that never goes away.
        end = time.monotonic() + patience
        while moved(still, read_png(app.shot("after").read_bytes())) < 0.0002:
            if time.monotonic() > end:
                raise Failure("dead interaction", f"step {index + 1} ({line}) changed the labels and not the picture")
            time.sleep(0.25)
    if step.get("moves"):
        end, held = time.monotonic() + patience, 0
        while True:
            share = moved(still, read_png(app.shot("after").read_bytes()))
            held = held + 1 if share > max(0.001, 3 * noise) else 0
            if held == 4:  # it lasts: the press highlight alone fades within a second
                break
            if time.monotonic() > end:
                raise Failure("dead interaction", f"step {index + 1} ({line}) changed {share:.2%} of the picture")
            time.sleep(0.25)


def look(app, stage, result, reference, ignore, patience, against=None):
    """Judges a stage, again and again until it holds up or PATIENCE seconds are over: content may arrive after a splash."""
    end = time.monotonic() + patience
    while True:
        try:
            return judge(app, stage, result, reference, ignore, max(1.0, end - time.monotonic()), against)
        except Failure as e:
            if refuse_prompt(app, result):
                continue
            if e.kind not in ("blank screen", "content differs", "not drawn") or time.monotonic() > end:
                raise
            time.sleep(0.5)


def prompted(nodes):
    return any(s.endswith("on this simulated device.") for n in nodes for s in n["exact"])


def refuse_prompt(app, result):
    """Closes the interpreter's own access prompt, as a person who declines. It lies over the app's screen. A runtime
    request in a headless run waits out of the picture on both engines. The row says how many there were."""
    if app.engine.name != "art":
        return False
    nodes = app.nodes()
    if not prompted(nodes):
        return False
    app.do("tap {} {}".format(*target(nodes, "Don\u2019t allow")))
    result["prompts"] = result.get("prompts", 0) + 1
    time.sleep(0.5)
    return True


def judge(app, stage, result, reference, ignore, patience, against):
    """Takes a stage's nodes and picture and compares them with the reference's stage, else with AGAINST, a stage of
    this run. The nodes and pixels must both hold up: labels without a picture are not a screen, nor the reverse."""
    theirs = reference["stages"][stage] if reference else None
    wanted = theirs or against
    ready = (lambda n: prompted(n) or compare(wanted["labels"], labels(n, ignore))["recall"] >= MIN_RECALL) if wanted else (lambda n: True)
    nodes = settled(app, patience, ready)
    if app.engine.name == "art" and prompted(nodes):
        raise Failure("content differs", f"{stage}: a permission request lies over the app")
    seen = labels(nodes, ignore)
    picture = read_png(app.shot(stage).read_bytes())
    row = result["stages"][stage] = {"labels": seen, "boxes": [[x, n["box"]] for n in nodes for x in labels([n], ignore)], **measure(picture)}
    if theirs:
        other = read_png((Path(reference["folder"]) / f"{stage}.png").read_bytes())
        row["alike"] = alike(other, picture)
        side_by_side(other, picture, app.folder / f"{stage}-compared.png")
    why = empty(row, theirs)
    if why:
        raise Failure("blank screen", f"{stage}: {why}")
    if not wanted:
        return
    row["by"] = "labels" if wanted["labels"] and seen else "picture"
    if row["by"] == "labels":
        row.update(compare(wanted["labels"], seen))
        if row["recall"] < MIN_RECALL:
            raise Failure("content differs", f"{stage}: {row['recall']:.0%} of the labels, without {', '.join(map(repr, row['missing'][:6]))}")
        if row["precision"] < MIN_PRECISION:
            extra = [x for x in seen if not says(x, wanted["labels"])]
            raise Failure("content differs", f"{stage}: only {row['precision']:.0%} of its labels belong there"
                          + (f", not {', '.join(map(repr, extra[:6]))}" if extra else ", some are shown twice"))
        lost = undrawn(theirs["boxes"], other, row["boxes"], picture) if theirs else []
        if lost:
            raise Failure("not drawn", f"{stage}: {', '.join(map(repr, lost[:6]))} in the nodes and not in the picture")
    elif theirs and row["alike"] < MIN_ALIKE:
        raise Failure("content differs", f"{stage}: no labels to compare and the picture is {row['alike']:.2f} alike")
    elif not theirs and wanted["labels"] and not seen:
        raise Failure("content differs", f"{stage}: every label is gone")


def fields(stats):
    return {k: int(v) for k, v in re.findall(r"(\w+)=(-?\d+)(?!\S*[./])", stats)}


def run(engine, app, apk, folder, reference=None, idle=8):
    """One app from launch to quit. The row says `usable` and, apart from that, which limits it kept."""
    if folder.exists():
        shutil.rmtree(folder)
    folder.mkdir(parents=True)
    slow = app["stack"] in SLOW
    patience = 20 if slow else 8
    row = {"name": app["name"], "stack": app["stack"], "usable": False, "failures": [], "stages": {}, "taps": {}, "tapMs": []}
    ignore = app.get("ignore", [])
    live = App(engine, app, apk, folder)
    try:
        row["firstFrameMs"] = live.wait_first_frame(90)
        if not reference:
            time.sleep(app.get("wait", 4 if slow else 2))  # nothing to wait for: a splash must not become the reference
        look(live, "first", row, reference, ignore, 40 if slow else 15)
        row["contentMs"] = round((time.monotonic() - live.started) * 1000)
        for index, step in enumerate(app.get("steps", [])):
            perform(live, step, index, row, reference, patience)
        look(live, "changed", row, reference, ignore, patience)
        for _ in range(2):
            live.do("recreate")
            time.sleep(0.5)
            look(live, "recreated", row, reference, ignore, patience,
                 against=None if engine.name == "default" else row["stages"]["changed"])
        time.sleep(idle)
        look(live, "idle", row, reference, ignore, patience, against=row["stages"]["recreated"])
        row["stats"] = live.do("stats")
        row["footprintMb"] = fields(row["stats"]).get("footprintMb", -1)
        live.quit()
    except Failure as e:
        row["failures"].append(str(e))
        row["kind"] = e.kind
    except (ValueError, OSError) as e:
        row["failures"].append(f"broken picture or connection: {type(e).__name__}: {e}")
        row["kind"] = "broken"
    finally:
        live.close()
    row["logged"] = scan((folder / "log.txt").read_text(encoding="utf-8", errors="replace"), (reference or {}).get("logged", ()))
    if row["logged"] and not row["failures"] and engine.name != "default":
        row["failures"].append("logged: " + row["logged"][0])
        row["kind"] = "logged"
    row["usable"] = not row["failures"]
    if row["tapMs"]:
        row["tapMedianMs"] = statistics.median(row["tapMs"])
    row["limits"] = limits(row, reference)
    row["looks"] = looks(row, reference)
    return row


def limits(row, reference):
    """The limits this app broke. They do not make it unusable: a busy machine must not look like a missing call."""
    broken = []
    if row.get("firstFrameMs", 0) > FIRST_FRAME_MS[row["stack"]]:
        broken.append(f"first frame {row['firstFrameMs']} ms, limit {FIRST_FRAME_MS[row['stack']]}")
    if row["stack"] not in SLOW and row.get("tapMedianMs", 0) > TAP_MS:
        broken.append(f"tap to drawn {row['tapMedianMs']:.0f} ms, limit {TAP_MS}")
    if reference is not None and row["usable"]:
        mine, theirs = row.get("footprintMb", -1), reference.get("footprintMb", -1)
        if mine <= 0 or theirs <= 0:
            broken.append(f"memory unavailable (measured {mine} MiB, default engine {theirs})")
        elif mine >= theirs:
            broken.append(f"footprint {mine} MiB, default engine {theirs}")
    return broken


def looks(row, reference):
    """Differences a person would see and the verdict does not count: the background is another colour."""
    notes = []
    for stage, mine in row["stages"].items():
        theirs = (reference or {"stages": {}})["stages"].get(stage)
        if theirs and "background" in theirs:
            a, b = (bytes.fromhex(x["background"][1:]) for x in (theirs, mine))
            if max(abs(p - q) for p, q in zip(a, b)) > 48:
                notes.append(f"{stage} is on {mine['background']}, the default engine's on {theirs['background']}")
    return notes


# ---- the reference

def load_reference(folder, app, apk):
    path = Path(folder) / app["name"] / "reference.json"
    if not path.is_file():
        raise SetupError(f"{app['name']}: no reference in {path.parent}")
    ref = json.loads(path.read_text(encoding="utf-8"))
    if ref.get("format") != REFERENCE:
        raise SetupError(f"{app['name']}: the reference was recorded by an older version of this script")
    if ref["script"] != script_id(app):
        raise SetupError(f"{app['name']}: its steps changed after the reference was recorded")
    if ref["sha256"] != digest(apk):
        raise SetupError(f"{app['name']}: the reference is of another build")
    ref["folder"] = str(path.parent)
    return ref


def record(engine, app, apk, folder, idle):
    engine.prepare(apk)
    row = run(engine, app, apk, folder, idle=idle)
    if row["usable"]:
        keep = {k: row[k] for k in ("name", "stack", "stages", "taps", "firstFrameMs", "contentMs", "footprintMb", "logged")}
        keep.update(format=REFERENCE, script=script_id(app), sha256=digest(apk), system=platform.platform())
        (folder / "reference.json").write_text(json.dumps(keep, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    return row


# ---- the report

def line(row, reference=None):
    if row.get("excluded"):
        return f"SKIP {row['name']}: {row['excluded']}"
    tap = f"{row['tapMedianMs']:.0f} ms" if "tapMedianMs" in row else "-"
    size = str(row.get("footprintMb", "-")) + (f"/{reference.get('footprintMb', '-')}" if reference else "")
    text = f"{'PASS' if row['usable'] else 'FAIL'} {row['name']} ({row['stack']}) first {row.get('firstFrameMs', '-')} ms, tap {tap}, {size} MiB"
    return "; ".join([text, *row["failures"], *("LIMIT " + x for x in row["limits"]), *("LOOKS " + x for x in row["looks"][:1])])


def summary(rows, need):
    counted = [r for r in rows if not r.get("excluded")]
    usable = [r for r in counted if r["usable"]]
    taps = [r["tapMedianMs"] for r in counted if "tapMedianMs" in r and r["stack"] not in SLOW]
    kinds = {}
    for r in counted:
        if not r["usable"]:
            kinds[r["kind"]] = kinds.get(r["kind"], 0) + 1
    share = 100 * len(usable) / len(counted) if counted else 0
    late = sum(any(x.startswith("first frame") for x in r["limits"]) for r in usable)
    large = sum(any(x.startswith("footprint") for x in r["limits"]) for r in usable)
    missing = sum(any(x.startswith("memory unavailable") for x in r["limits"]) for r in usable)
    tap = round(statistics.median(taps), 1) if taps else None
    return {"apps": len(counted), "usable": len(usable), "percent": round(share, 1), "needed": need, "failures": kinds,
            "lateFirstFrames": late, "tapMedianMs": tap, "largerThanDefault": large,
            "footprintUnavailable": missing, "excluded": len(rows) - len(counted),
            "ready": bool(counted) and share >= need and not late and not large and not missing and (tap is None or tap < TAP_MS)}


def parse_args(argv):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--set", required=True, type=Path)
    p.add_argument("--reference", type=Path, help="compare with this recording of the default engine")
    p.add_argument("--record-reference", type=Path, metavar="REF", help="record the default engine instead (Mac)")
    p.add_argument("--art-install", type=Path, metavar="DIR", help="test an installed macOS package through its ART launcher")
    p.add_argument("--default-checkout", type=Path, default=ROOT, help="the apksim folder that runs the default engine")
    p.add_argument("--engine", choices=("art", "default"), default="art",
                   help="default: judge the default engine by its own recording, which finds scripts that do not repeat")
    p.add_argument("--only", help="comma-separated app names")
    p.add_argument("--apks", type=Path, help="look here for a local app's file when its path is missing")
    p.add_argument("--cache", type=Path, default=ROOT / "work/corpus", help="downloads of pinned apps")
    p.add_argument("--out", type=Path, default=ROOT / "work/art-ready")
    p.add_argument("--json", type=Path)
    p.add_argument("--jobs", type=int, default=1, choices=(1, 2))
    p.add_argument("--idle", type=float, default=8, help="seconds of quiet before memory is read")
    p.add_argument("--need", type=float, default=90, help="percent of the apps that must be usable")
    p.add_argument("--totals-only", action="store_true", help="print no app names or reasons (a held-out set)")
    a = p.parse_args(argv)
    if a.record_reference and a.reference:
        p.error("--record-reference and --reference exclude each other")
    if a.art_install and (a.record_reference or a.engine != "art" or platform.system() != "Darwin"):
        p.error("--art-install requires the ART engine on macOS")
    return a


def main(argv=None, engine=None):
    a = parse_args(argv)
    if a.art_install:
        with tempfile.TemporaryDirectory(prefix="art-ready-") as home:
            try:
                engine = Engine.installed(a.art_install, home)
            except SetupError as e:
                print("art-ready:", e, file=sys.stderr)
                return 2
            return evaluate(a, engine)
    return evaluate(a, engine)


def protect_reference(reference, out, report, apps):
    """run() replaces entire app directories. Reject aliases before starting any worker."""
    def identity(path, directory=False):
        try:
            info = path.stat()
        except FileNotFoundError:
            return None
        except OSError as e:
            raise SetupError(f"cannot inspect {path}: {e}") from e
        # Windows can report a missing child when a parent is a regular file.
        # Check each existing component when walking up from a destination.
        if directory and not stat.S_ISDIR(info.st_mode):
            raise SetupError(f"expected a directory: {path}")
        return info.st_dev, info.st_ino

    def ancestors(path, directory=False):
        return {key for p in (path, *path.parents) if (key := identity(p, directory)) is not None}

    # Compare identities as well as resolving links, since a Mac volume may ignore case.
    root = reference.resolve()
    active = [app["name"] for app in apps if not app.get("excluded")]
    refs = [(root / name).resolve() for name in active]
    protected = {identity(path) for path in [root, *refs]} - {None}
    parents = ancestors(root)
    report_id = identity(report) if report else None
    for ref in refs:
        parents.update(ancestors(ref))
        # A linked screenshot can point back into this run even if the folders are separate.
        for file in (ref / "reference.json", *ref.glob("*.png")):
            if file.is_symlink():
                parents.update(ancestors(file.resolve()))
            if report_id is not None and report_id == identity(file):
                raise SetupError("--json must not replace a reference file")
    for name in active:
        dest = out / name
        if dest.is_symlink() or identity(dest) in parents or protected & ancestors(dest.resolve(), directory=True):
            raise SetupError("--out app directories must be separate from --reference")
    if report and protected & ancestors(report.resolve()):
        raise SetupError("--json must be outside --reference")


def evaluate(a, engine):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")  # a Windows console's code page lacks most labels
    recording = a.record_reference is not None
    out = (a.record_reference or a.out).resolve()
    try:
        apps = load_set(a.set, a.only.split(",") if a.only else None)
        if a.reference:
            protect_reference(a.reference, out, a.json, apps)
        if recording or a.engine == "default":
            if platform.system() != "Darwin" and not engine:
                raise SetupError("the default engine is recorded and checked on a Mac")
            # The source launcher protects work/art-* (runtime artifacts) from guest writes.
            home = ROOT / "work/ready-home"
            home.mkdir(parents=True, exist_ok=True)
            engine = engine or Engine("default", checkout=a.default_checkout.resolve(), home=home)
        elif not engine:
            if not (ROOT / "work/art.jar").exists():
                raise SetupError("build work/art.jar first (scripts/build-art.sh or build-art.ps1)")
            engine = Engine()
        jobs = []
        for app in apps:
            apk = None if app.get("excluded") else find_apk(app, a.cache, a.apks)
            jobs.append((app, apk, load_reference(a.reference, app, apk) if a.reference and apk else None))
    except (SetupError, KeyError, json.JSONDecodeError) as e:
        print("art-ready:", e, file=sys.stderr)
        return 2

    def one(job):
        app, apk, ref = job
        if app.get("excluded"):
            return {"name": app["name"], "excluded": app["excluded"]}
        if recording:
            return record(engine, app, apk, out / app["name"], a.idle)
        return run(engine, app, apk, out / app["name"], ref, a.idle)

    rows = []
    with ThreadPoolExecutor(a.jobs) as pool:
        for (_, _, ref), row in zip(jobs, pool.map(one, jobs)):
            rows.append(row)
            if not a.totals_only:
                print(line(row, ref), flush=True)
    total = summary(rows, a.need)
    report = {"engine": engine.name, "system": platform.platform(), "machine": platform.machine(), "set": a.set.name,
              "reference": str(a.reference) if a.reference else None, "summary": total, "apps": rows}
    if a.json:
        a.json.parent.mkdir(parents=True, exist_ok=True)
        a.json.write_text(json.dumps(report, indent=1, ensure_ascii=False) + "\n", encoding="utf-8")
    if recording:
        print(f"recorded {total['usable']} of {total['apps']} apps in {out}")
        return int(total["usable"] < total["apps"])
    print(f"{'READY' if total['ready'] else 'NOT READY'}: {total['usable']} of {total['apps']} usable ({total['percent']}%, needs {a.need:g}%), "
          f"{total['excluded']} excluded, {total['lateFirstFrames']} late first frames, "
          f"tap to drawn {total['tapMedianMs'] if total['tapMedianMs'] is not None else '-'} ms, "
          f"{total['largerThanDefault']} larger than the default engine, {total['footprintUnavailable']} without a memory reading")
    print("failures:", ", ".join(f"{k} {n}" for k, n in sorted(total["failures"].items(), key=lambda e: -e[1])) or "none")
    return int(not total["ready"])


if __name__ == "__main__":
    raise SystemExit(main())
