#!/usr/bin/env python3
"""apksim mcp: a Model Context Protocol server (stdio, newline-delimited JSON-RPC 2.0) that launches and drives apksim
instances through their --control channel. Stdlib only. docs/mcp.md is the spec.

  apksim mcp [--engine art] --apps DIR [--apps DIR]... [--out DIR] [--max N] [--window]

Protocol: revision 2026-07-28 (per-request _meta, server/discover, no handshake) and the handshake revisions
2025-11-25 and 2025-06-18 (initialize), told apart by the first request, as the specification's compatibility rules say.
Nothing but JSON-RPC goes to stdout.
"""
import argparse, atexit, stat, tempfile, base64, collections, hashlib, io, json, os, re, shutil, signal, socket, subprocess, sys, threading, time, zipfile, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))


def installed_state():
    """An installed release's state folder, as the launcher chooses it: ~/Library/Application Support/apksim on a Mac,
    $XDG_STATE_HOME/apksim (else ~/.local/state/apksim) elsewhere."""
    if sys.platform == "darwin":
        return os.path.join(os.path.expanduser("~"), "Library", "Application Support", "apksim")
    return os.path.join(os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state"), "apksim")


STATE = os.environ.get("APKSIM_HOME") or (
    installed_state() if os.path.exists(os.path.join(ROOT, "work", "release")) else os.path.join(ROOT, "work"))
MODERN, LEGACY = "2026-07-28", ["2025-11-25", "2025-06-18"]
SERVER_INFO = {"name": "apksim", "title": "apksim", "version": "1"}

# Launch options an agent may pass (nothing that names files, ports or the JVM), and flags. Not the same list as serve's
# Catalog.LAUNCH_OPTIONS: scripts/launch-options.tsv says what each surface takes and why, checked by
# scripts/check-launch-options.py. --sdcard-file and --data-file take inline contents only.
LAUNCH_OPTIONS = {"--activity", "--build", "--setting", "--prop", "--feature", "--timezone", "--clock", "--anim-scale", "--serial",
                  "--bluetooth", "--status-bar", "--nav-bar", "--max-fps", "--video", "--audio", "--biometrics", "--camera",
                  "--network-profile", "--wifi", "--cellular", "--wifi-signal", "--device", "--sdcard-file", "--data-file", "--appearance", "--locale", "--font-scale",
                  "--permissions", "--ui-inspect"}
LAUNCH_FLAGS = {"--soft-keyboard", "--no-relaunch-on-exit"}
# Standalone iOS launcher options (ipasim/ipasim). Kept separate from Android's LAUNCH_OPTIONS so
# scripts/check-launch-options.py validates the Android launcher and table independently.
IOS_LAUNCH_OPTIONS = {"--ios-backend", "--ios-profile", "--ios-keep", "--ios-device", "--ios-udid",
                      "--appearance", "--locale", "--timezone", "--location", "--max-fps",
                      "--permissions", "--biometrics"}
# Device controls: setting -> allowed first words/values. Values are checked against SAFE (no spaces, no paths).
DEVICE = {"appearance": r"dark|light|toggle", "locale": r"[A-Za-z]{2,3}([-_][A-Za-z0-9]{2,8})*",
          "fontscale": r"[0-9.]+|\+|-", "rotate": r"left|right|portrait|landscape",
          "location": r"none|run|bike|drive|-?[0-9]+(?:[.][0-9]+)?[ ,]-?[0-9]+(?:[.][0-9]+)?",
          "network": r"online|offline|3g|lossy|wifi (on|off|toggle|signal -[0-9]{1,3}|signal level [0-4])|cellular (on|off|toggle)", "permission": r"(allow|deny|reset)|(grant|revoke) [A-Za-z0-9_.]+",
          "timezone": r"[A-Za-z0-9_/+:-]+", "animscale": r"[0-9.]+|toggle", "bluetooth": r"on|off|toggle",
          "biometrics": r"enroll|unenroll|match|nomatch|cancel",
          "device": r"phone|foldable|tablet|desktop|tv|xr|glasses|watch|watch-small|watch-large|pixel-10-pro-fold|galaxy-s25|galaxy-s25-plus|galaxy-s25-ultra|galaxy-a56|galaxy-z-fold7|galaxy-z-flip7|galaxy-z-trifold|iphone|iphone-16|iphone-16-pro|iphone-se|ipad|ipad-air|ipad-pro|[0-9]+x[0-9]+(@[0-9]+(\.[0-9]+)?)?", "lock": r"", "unlock": r"",
          "home": r"", "resume": r"", "recreate": r"", "process-death": r""}
KEYS = re.compile(r"^[A-Za-z0-9_]{1,24}$")
MAX_CHECKPOINTS = 8
CHECKPOINT_BYTES = 64 << 20
ANSWER_LINES = 30  # most changed nodes an action's answer lists before pointing at `nodes`


def log(*a):
    print("[apksim-mcp]", *a, file=sys.stderr, flush=True)


# The moment the running tool call must have answered by (None outside one). Every wait for an instance is cut to it,
# so no call blocks for ever: a hung app, a launch that never gets a frame, a dead control connection.
DEADLINE = [None]
LIMITS = {"call": 60, "launch": 150}


def left():
    return None if DEADLINE[0] is None else DEADLINE[0] - time.time()


class Fail(Exception):
    """A tool error the agent can act on (isError result)."""


# ---------------------------------------------------------------- node tree

ENTRY = re.compile(r"\s*;\s*(?=\[-?\d+,-?\d+,-?\d+,-?\d+\] |\s*$)")
HEAD = re.compile(r"\[(-?\d+),(-?\d+),(-?\d+),(-?\d+)\] ?((?:(?:password-field|field|clickable|offscreen|checked|unchecked|selected|focused|disabled)(?: |$))*)(.*)", re.S)
ATTR = re.compile(r'(text|hint|desc|id|role|state|actions)="(.*?)"(?= (?:text|hint|desc|id|role|state|actions)="|\s*$)', re.S)


UNESC = re.compile(r"\\(.)")


def unquote(v):
    """Undo Nodes.quote: backslash, quote, \\n and \\r escapes."""
    return UNESC.sub(lambda m: {"n": "\n", "r": "\r"}.get(m.group(1), m.group(1)), v)


def parse_nodes(raw):
    """The ART engine's flat `nodes` output. A clickable box with no text that holds exactly one text node is folded into it
    (a nav item or list row is one entry, tapped at the box's centre)."""
    out = []
    for ent in ENTRY.split(raw.replace("\n", " ")):
        m = HEAD.match(ent)
        if not m:
            continue
        flags = m.group(5).split()
        if "offscreen" in flags:  # in the tree but not on screen: not something to tap
            continue
        attrs = {k: unquote(v) for k, v in ATTR.findall(m.group(6).strip())}
        acts = [a for a in attrs.get("actions", "").split(",") if a]
        if not acts and "clickable" in flags:
            acts = ["click"]
        out.append({"b": tuple(map(int, m.group(1, 2, 3, 4))), "field": "field" in flags or "password-field" in flags,
                    "click": "clickable" in flags, "text": attrs.get("text", ""), "hint": attrs.get("hint", ""),
                    "desc": attrs.get("desc", ""), "pw": "password-field" in flags,
                    "disabled": "disabled" in flags,
                    "id": attrs.get("id", ""), "role": attrs.get("role", ""), "actions": acts})
    labelled = [n for n in out if n["text"] or n["desc"] or n["hint"]]
    drop = set()
    for i, n in enumerate(out):
        if (n["click"] or n["field"]) and not (n["text"] or n["desc"] or n["hint"]):
            l, t, r, b = n["b"]
            inside = [c for c in labelled if c["b"][0] >= l and c["b"][1] >= t and c["b"][2] <= r and c["b"][3] <= b]
            if len(inside) == 1 and not inside[0]["click"]:
                inside[0]["click"], inside[0]["tap"], inside[0]["box"] = True, ((l + r) // 2, (t + b) // 2), n["b"]
                inside[0]["field"] = inside[0]["field"] or n["field"]
                inside[0]["pw"] = inside[0]["pw"] or n["pw"]
                inside[0]["box_id"] = n["id"]
                drop.add(i)
        elif n["click"]:  # a UIButton and the label it draws: one thing to tap
            l, t, r, b = n["b"]
            drop.update(j for j, c in enumerate(out) if j != i and not (c["click"] or c["field"]) and label(c) == label(n) and (
                c["b"][0] >= l and c["b"][1] >= t and c["b"][2] <= r and c["b"][3] <= b))
    return [n for i, n in enumerate(out) if i not in drop]


def match_flat_selector(nodes, sel):
    """Filter flat `nodes` entries (iOS / fallback) with the same KEY=VALUE selector syntax as Android's `ui find`."""
    preds = []
    valid_keys = ("resId", "text", "textContains", "desc", "role", "clickable", "field", "enabled")
    for word in sel.split():
        k, sep, v = word.partition("=")
        if not sep:
            if not preds:
                raise Fail("selector: expected KEY=VALUE words, such as resId=fab or text=Submit")
            pk, pv = preds[-1]
            preds[-1] = (pk, pv + " " + word)
            continue
        k = "resId" if k == "testTag" else k
        if k not in valid_keys or not v:
            raise Fail("selector: unknown or empty key %r (expected %s)" % (k, ", ".join(valid_keys)))
        if k in ("clickable", "field", "enabled") and v not in ("true", "false"):
            raise Fail("selector: %s takes true or false" % k)
        preds.append((k, v))
    if not preds:
        raise Fail("selector: expected KEY=VALUE words")
    out = []
    for n in nodes:
        ok = True
        for k, v in preds:
            if k == "resId":
                nid = n.get("id") or n.get("box_id") or ""
                ok = nid == v or nid.endswith(":id/" + v)
            elif k == "text":
                ok = n.get("text") == v or label(n) == v
            elif k == "textContains":
                ok = v.lower() in (n.get("text") or "").lower() or v.lower() in label(n).lower()
            elif k == "desc":
                ok = n.get("desc") == v
            elif k == "role":
                ok = (n.get("role") or "").lower() == v.lower()
            elif k == "clickable":
                ok = bool(n.get("click")) == (v == "true")
            elif k == "field":
                ok = bool(n.get("field")) == (v == "true")
            elif k == "enabled":
                ok = (not n.get("disabled")) == (v == "true")
            else:
                ok = False
            if not ok:
                break
        if ok:
            out.append(n)
    return out


def is_ios_target(path):
    return path.rstrip(os.sep).lower().endswith((".ipa", ".app", ".app.zip"))


def find_ios_launcher(root):
    override = os.environ.get("APKSIM_IOS_LAUNCHER")
    if override:
        return override
    candidate = os.path.join(root, "ipasim", "ipasim")
    if os.path.isfile(candidate) and os.access(candidate, os.X_OK):
        return candidate
    return None


def parse_tree(records, size, matches=None):
    """A depth-first ui-tree mcp reply. Keep the inherited viewport and nearest control on a depth stack.
    Each label belongs to at most one control. Never infer ownership from coincident rectangles."""
    out, stack = [], []
    for depth, role, rid, flags, bounds, text, desc, hint, uid, *match in records:
        while stack and stack[-1][0] >= depth:
            stack.pop()
        _, clip, owner, parent = stack[-1] if stack else (-1, (0, 0, *size), None, None)
        l, t, r, b = (op(x, y) for op, x, y in zip((max, max, min, min), bounds, clip))
        box = l, t, r, b
        if "s" in flags:
            clip = box
        if "v" not in flags or r - l <= 4 or b - t <= 4:
            stack.append((depth, clip, owner, None))
            continue
        field = "e" in flags or role == "EditText"
        # Compose also publishes empty, passive role nodes under the real checkable control.
        form = field or "k" in flags or (role in ("CheckBox", "Switch", "RadioButton") and "f" in flags)
        click = form or "c" in flags or "l" in flags
        n = dict(b=box, field=field, click=click, pw="p" in flags, id=rid, role=role, uid=uid,
                 text=text, desc=desc, hint=hint, focused="F" in flags, selected="S" in flags)
        if matches is not None and match:
            matches.append(dict(match[0], b=box, focused=n["focused"], uid=uid))
        if parent:
            # Keep the full identity for drift checks even when the label is redundant in the answer.
            n["duplicate"] = bool(label(n) and label(n) in (parent["text"], parent["desc"], parent["hint"]))
        if click or "f" in flags:
            if owner:
                owner["nested"] = True
                if contains(n, center(owner)):
                    owner["covered"] = True
            owner = n
            if not label(n) or field:
                n["labels"] = []
                n["form"] = form
        elif label(n) and owner and "labels" in owner and not n.get("duplicate"):
            owner["labels"].append(n)
        stack.append((depth, clip, owner, n))
        if click or (label(n) and not n.get("duplicate")) or "labels" in n:
            out.append(n)

    for n in out:
        labels = n.pop("labels", [])
        if not labels or n.get("covered"):
            continue
        # A floating field label can sit across the editor's top edge when focused.
        if not n["field"] and not all(contains(n, center(c)) for c in labels):
            continue
        if n.get("form"):
            # The field/switch itself must survive, with its own id, focus, role and password state.
            if len(labels) != 1 or n.get("nested") or n["hint"]:
                continue
            n["hint"] = label(labels[0])
            if labels[0]["id"]:
                n["box_id"] = labels[0]["id"]
        elif len(labels) == 1 and not n.get("nested"):
            child = labels[0]
            child.update(click=True, box=n["b"], box_id=n["id"], tap=center(n), box_uid=n["uid"])
            n["folded"] = True
            continue
        elif (n["click"] and 2 <= len(labels) <= 4 and n["b"][3] - n["b"][1] <= size[1] // 4
              and all(c["role"] == "TextView" and not c["id"] and len(label(c)) <= 60 for c in labels)):
            # Short, passive captions of one list row. Nested controls own their own labels. Keep
            # every exact text alias so "Item 1" still wins over a substring of "Item 10".
            n["captions"] = tuple(label(c) for c in labels)
            n["text"] = " · ".join(n["captions"])
        else:
            continue
        n["label_uids"] = [c["uid"] for c in labels]
        for c in labels:
            c["folded"] = True
    return [n for n in out if not n.get("folded") and (n["click"] or label(n))]


def label(n):
    return n["text"] or n["desc"] or n["hint"]


def listed(n):
    return bool(label(n) or n["click"] or n["field"])


def line(n, limit=None):
    def quoted(text):
        if limit and len(text) > limit:
            text = text[:limit] + "…"
        return json.dumps(text, ensure_ascii=False)

    kind = ("pw-field" if n["pw"] else "field") if n["field"] else ("click" if n["click"] else "")
    s = n["ref"] + (" " + quoted(label(n)) if label(n) and not n.get("duplicate") else "")
    if (not label(n) or n.get("duplicate")) and n["id"]:
        tag = n["id"].rsplit("/", 1)[-1]
        s += " #" + (tag if re.fullmatch(r"[\w.-]+", tag) else quoted(tag))
    if n["field"] and n["hint"] and n["text"]:
        s += " hint=" + quoted(n["hint"])
    return s + (" " + kind if kind else "")


def inspect_line(n, depth, counts):
    """One `ui tree` node as a line: id, what it is, its resource id or test tag, text, box, state, source."""
    sem = n.get("semantics", {})
    what = n.get("name") or n.get("class", "").rsplit(".", 1)[-1] or ("node" if n["type"] == "compose" else n["type"])
    out = "%s%s %s" % ("  " * depth, n["id"], what)
    tag = n.get("resId", "").rsplit("/", 1)[-1] or sem.get("testTag")
    if tag:
        out += " #" + tag
    text = n.get("text") or sem.get("text") or n.get("desc") or sem.get("desc") or n.get("title")
    if text:
        out += " " + json.dumps(str(text)[:60], ensure_ascii=False)
    out += " [%d,%d,%d,%d]" % tuple(n["bounds"])
    flags = [k for k in ("clickable", "focused", "selected", "interop") if n.get(k) or sem.get(k)]
    if n.get("visibility"):
        flags.append(n["visibility"])
    if n.get("enabled") is False or sem.get("enabled") is False:
        flags.append("disabled")
    if n.get("placed") is False:
        flags.append("unplaced")
    if flags:
        out += " " + ",".join(flags)
    src = n.get("src") or n.get("layout")
    if src:
        out += " (" + src + ")"
    c = counts.get(n.get("call")) if counts else None
    if c:
        out += " recomposed %d, skipped %d" % (c[0], c[1])
    return out


def found_line(n):
    """One `ui find` match: its ref (or box when `nodes` folds it away), label, tag, role and actions."""
    lab = n.get("text") or n.get("desc") or n.get("hint")
    tag = (n.get("testTag") or n.get("resId") or n.get("id") or n.get("box_id") or "").rsplit("/", 1)[-1]
    return " ".join(x for x in (n["ref"] or "@%d,%d,%d,%d" % n["b"], json.dumps(lab, ensure_ascii=False) if lab else "",
                                "#" + tag if tag else "", n.get("role", ""), ",".join(n.get("actions", ()))) if x)


def center(n):
    return n.get("tap") or ((n["b"][0] + n["b"][2]) // 2, (n["b"][1] + n["b"][3]) // 2)


def identity(n):
    """Include the tapping box's id: repeated icons may differ only in their parents' test tags."""
    # Two editors can have the same value, which hides their hints in label(). A ref must never
    # follow that value to a replacement field, even across a refresh at the same position.
    editor = (n["uid"], n["hint"], n["desc"]) if n["field"] and "uid" in n else None
    return n["id"], n.get("box_id"), n["role"], n["click"], n["field"], n["pw"], editor


def contains(n, point):
    x, y = point
    l, t, r, b = n.get("box", n["b"])
    return l <= x < r and t <= y < b


def valid_tap_target(target):
    if not isinstance(target, dict):
        return False
    if target.keys() == {"ref"}:
        return isinstance(target["ref"], str) and re.fullmatch(r"e[1-9][0-9]*", target["ref"]) is not None
    if target.keys() == {"text"}:
        return isinstance(target["text"], str) and bool(target["text"].strip())
    return target.keys() == {"x", "y"} and all(type(v) is int for v in target.values())


class Tree:
    """The last nodes an instance answered with, and the references handed out: e1, e2... never reused, so a reference
    stays the same node while it is on screen. A node keeps its reference when its text is unchanged (it may move: a
    scroll), or when it stays in the same place with other text (a counter)."""

    def __init__(self):
        self.nodes, self.seq = [], 0

    def update(self, new):
        old = self.nodes
        for o in old:
            o.pop("_from", None)  # keep only the previous tree, not a chain of every earlier one
        free = dict(enumerate(old))
        for n in new:
            n["ref"] = None
        # A refresh between actions must not reassign a vanished row's ref to the first remaining
        # sibling. Match repeated labels only at unchanged, unambiguous points, even in the fallback.
        def key(n):
            return identity(n), label(n)

        def positions(group):
            points = collections.defaultdict(list)
            for n in group:
                points[key(n)].append(center(n))
            return points

        before, after = positions(old), positions(new)
        repeated = {k for group in (before, after) for k, pts in group.items() if len(pts) > 1}
        ambiguous = {k for k in repeated if len(before[k]) != len(after[k]) or set(before[k]) != set(after[k])
                     or len(set(before[k])) != len(before[k])}

        def match(index):
            # Keep the old traversal order when several labels start at the same point.
            candidates = collections.defaultdict(collections.deque)
            for i, o in free.items():
                k = index(o, True)
                if k is not None:
                    candidates[k].append(i)
            for n in new:
                if not n["ref"] and (hits := candidates.get(index(n, False))):
                    o = free.pop(hits.popleft())
                    n["ref"], n["_from"] = o["ref"], o

        # 1. A unique label can move. Repeated labels must keep their whole group of centres.
        def by_label(n, previous):
            k = key(n)
            if label(n) and k not in ambiguous:
                return k, center(n) if k in repeated else None

        # 2. Other text in the same place and kind (a counter). Never fall back for a repeated label.
        def by_position(n, previous):
            if key(n) not in repeated and (not previous or label(n)):
                return identity(n), n["b"][:2]

        # 3. An unlabelled control only keeps its ref at the same box.
        def by_box(n, previous):
            if not label(n) and key(n) not in ambiguous:
                return identity(n), n["b"]

        match(by_label)
        match(by_position)
        match(by_box)
        for n in new:
            if not n["ref"]:
                self.seq += 1
                n["ref"] = "e%d" % self.seq
        removed = list(free.values())
        added = [n for n in new if "_from" not in n]
        changed = [n for n in new if "_from" in n and (label(n["_from"]) != label(n) or n["_from"]["click"] != n["click"])]
        self.nodes = new
        return added, removed, changed


def describe_change(added, removed, changed):
    lines = []
    for n in changed:
        o = n["_from"]
        lines.append("~ %s %s -> %s" % (n["ref"], json.dumps(label(o)), json.dumps(label(n))) if label(o) != label(n)
                     else "~ " + line(n))
    # What is new before what went: when a whole screen changes, the answer's line limit cuts the end, and the screen
    # the action led to is what the next step needs.
    lines += ["+ " + line(n) for n in added if label(n) or n["click"]]
    lines += ["- " + line(n) for n in removed if label(n) or n["click"]]
    if len(lines) > ANSWER_LINES:
        extra = len(lines) - ANSWER_LINES
        lines = lines[:ANSWER_LINES] + ["... %d more changes: call nodes" % extra]
    return lines


# ---------------------------------------------------------------- PNG scaling (stdlib fallback; macOS has sips)

def png_scale(data, maxdim):
    """Box-average a PNG down so its long side is at most maxdim. 8-bit RGB/RGBA, non-interlaced (what `shot` writes)."""
    pos, idat, w = 8, b"", None
    while pos < len(data):
        n = int.from_bytes(data[pos:pos + 4], "big")
        kind = data[pos + 4:pos + 8]
        body = data[pos + 8:pos + 8 + n]
        if kind == b"IHDR":
            w, h, depth, ctype, _, _, inter = int.from_bytes(body[:4], "big"), int.from_bytes(body[4:8], "big"), body[8], body[9], 0, 0, body[12]
        elif kind == b"IDAT":
            idat += body
        pos += 12 + n
    if w is None or depth != 8 or ctype not in (2, 6) or inter:
        return data
    f = -(-max(w, h) // maxdim)
    if f <= 1:
        return data
    bpp = 3 if ctype == 2 else 4
    raw, stride = zlib.decompress(idat), w * bpp
    rows, prev = [], bytearray(stride)
    for y in range(h):
        ft, cur = raw[y * (stride + 1)], bytearray(raw[y * (stride + 1) + 1:(y + 1) * (stride + 1)])
        if ft == 1:
            for i in range(bpp, stride): cur[i] = (cur[i] + cur[i - bpp]) & 255
        elif ft == 2:
            for i in range(stride): cur[i] = (cur[i] + prev[i]) & 255
        elif ft == 3:
            for i in range(stride): cur[i] = (cur[i] + ((cur[i - bpp] if i >= bpp else 0) + prev[i]) // 2) & 255
        elif ft == 4:
            for i in range(stride):
                a, b, c = (cur[i - bpp] if i >= bpp else 0), prev[i], (prev[i - bpp] if i >= bpp else 0)
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                cur[i] = (cur[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        rows.append(cur)
        prev = cur
    nw, nh, out = -(-w // f), -(-h // f), bytearray()  # at least one pixel; edge blocks average what is there
    for y in range(nh):
        out.append(0)
        block = rows[y * f:(y + 1) * f]
        for x in range(nw):
            cnt = len(block) * (min((x + 1) * f, w) - x * f)
            for c in range(bpp):
                s = 0
                for r in block:
                    s += sum(r[(x * f) * bpp + c:min((x + 1) * f, w) * bpp:bpp])
                out.append(s // cnt)
    def chunk(k, d): return len(d).to_bytes(4, "big") + k + d + (zlib.crc32(k + d) & 0xffffffff).to_bytes(4, "big")
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", nw.to_bytes(4, "big") + nh.to_bytes(4, "big") + bytes([8, ctype, 0, 0, 0]))
            + chunk(b"IDAT", zlib.compress(bytes(out), 6)) + chunk(b"IEND", b""))


# ---------------------------------------------------------------- instances

class Instance:
    def __init__(self, iid, proc, apk, engine="apksim"):
        self.engine = engine
        self.id, self.proc, self.apk = iid, proc, os.path.basename(apk.rstrip(os.sep))
        self.apk_path = apk
        self.ios = is_ios_target(apk)
        self.flat_nodes = self.ios or engine == "art"
        self.port = None
        self.sock = self.rf = None
        self.stderr = collections.deque(maxlen=4000)
        self.slock = threading.Lock()
        self.tree = Tree()
        self.last_activity = None
        self.cv = threading.Condition()
        self.size = (822, 1782)
        self.rec_files = []
        self.lease = None
        self.cursor = None
        self.started = time.time()
        self.drainer = threading.Thread(target=self._drain, daemon=True)
        self.drainer.start()

    def _drain(self):
        for ln in self.proc.stderr:
            ln = ln.rstrip("\n")
            m = re.search(r"control port (\d+)", ln)
            if m and self.port is None:
                with self.cv:
                    self.port = int(m.group(1))
                    self.cv.notify_all()
            with self.slock:
                self.stderr.append(ln)
        with self.cv:
            self.cv.notify_all()

    def connect(self):
        with self.cv:
            while self.port is None and self.proc.poll() is None and (left() or 1) > 0:
                self.cv.wait(0.5)
        if self.port is None:
            tail = "\n".join(self.tail(8))
            raise Fail("launch failed (%s):\n%s" % ("exit %s" % self.proc.poll() if self.proc.poll() is not None
                                                  else "no control port in time", tail))
        self.reconnect()

    def reconnect(self):
        self.drop()
        # An app that restarted its own process is launched again on the same port (docs/restart.md): a few seconds
        # for it to come back.
        until = time.time() + 8
        while True:
            try:
                self.sock = socket.create_connection(("127.0.0.1", self.port), timeout=5)
                break
            except OSError as e:
                if not self.alive() or time.time() > until:
                    raise Fail("instance %s: cannot reach its control port: %s" % (self.id, e))
                time.sleep(0.2)
        self.rf = self.sock.makefile("r")
        if self.engine == "art" or self.ios:  # no write leases, cursor or event history
            return
        lost = self.lease and self.cmd("claim use " + self.lease) != "ok"
        if lost:
            self.lease = None
        # A new JVM has neither the history nor the cursor preference. Restore both before reporting a
        # lost lease, without taking over from another writer or replaying the command that disconnected.
        if self.cmd("claim status") != "busy":
            reply = self.cmd("events on")
            if reply.startswith("error:"):
                raise Fail(reply)
            if self.cursor:
                self.cmd("mode cursor " + self.cursor)
        if lost:
            raise Fail("write lease lost: claim again before driving this instance")

    def drop(self):
        """Forget the connection: a late answer on it would be read as the next command's."""
        for c in (self.rf, self.sock):
            try:
                c and c.close()
            except OSError:
                pass
        self.sock = self.rf = None

    def tail(self, n):
        with self.slock:
            return list(self.stderr)[-n:]

    def alive(self):
        return self.proc.poll() is None

    def cmd(self, text, expect_exit=False):
        if not self.alive():
            self.release()
            raise Fail("instance %s has exited (%s): %s" % (self.id, self.proc.poll(), "; ".join(self.tail(3))))
        if "\n" in text or "\r" in text:
            raise Fail("line breaks are not allowed")
        rem = left()
        if rem is not None and rem <= 0:
            raise Fail("timed out: instance %s did not finish in time (the app may be busy or hung): call nodes or quit" % self.id)
        if self.sock is None:
            self.reconnect()
        try:
            # Give a 60 s condition wait room to reply when the overall call budget allows.
            limit = 65 if text.startswith("wait until ") else 60
            self.sock.settimeout(limit if rem is None else min(limit, rem))
            self.sock.sendall((text + "\n").encode())
            r = self.rf.readline()
        except OSError as e:
            self.drop()
            raise Fail("instance %s did not answer %r (%s): the app may be hung; try nodes, or quit and launch again"
                       % (self.id, text.split()[0], "timed out" if isinstance(e, socket.timeout) else e))
        if not r:
            self.drop()  # the next command connects again: the app may have restarted its process
            if expect_exit:
                return None
            raise Fail("instance %s closed its control channel (if the app restarted its process, it is being launched again: call nodes)" % self.id)
        if r.startswith("error: write lease") and not text.startswith("settle "):
            raise Fail(r.strip().replace("claim --force", "claim with action force"))
        return r.rstrip("\n")

    def close(self, explicit=False):
        saved, DEADLINE[0] = DEADLINE[0], time.time() + 5
        try:
            if self.alive():
                self.cmd("quit")
        except Fail as e:
            if explicit and "write lease" in str(e):
                raise
        except Exception:
            pass
        finally:
            DEADLINE[0] = saved
        try:
            self.proc.wait(8)
        except Exception:
            for sig in (signal.SIGTERM, signal.SIGKILL):
                try:
                    os.killpg(self.proc.pid, sig)
                    self.proc.wait(3)
                    break
                except Exception:
                    pass
        self.release()

    def release(self):
        """Close the control connection and the stderr pipe of a process that has ended."""
        self.drop()
        if self.proc.poll() is not None:
            self.drainer.join(2)
            if not self.drainer.is_alive():
                try:
                    self.proc.stderr.close()
                except OSError:
                    pass


class Dir:
    """A folder held open by descriptor. The app may write the folders it shares with the server and swap a name for a
    symlink at any time, so every access is relative to the descriptor opened at start with O_NOFOLLOW, never to a path
    that is resolved again: a file is opened with O_NOFOLLOW and must be a regular file, and a write goes to a new
    name that is renamed over the target, which replaces a link instead of writing through it."""

    def __init__(self, path):
        os.makedirs(path, exist_ok=True)
        self.path = path
        self.fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)

    def read(self, name, limit=None):
        fd = os.open(name, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK, dir_fd=self.fd)
        with os.fdopen(fd, "rb") as f:
            if not stat.S_ISREG(os.fstat(f.fileno()).st_mode):
                raise Fail("%s is not a regular file" % name)
            if limit is None:
                return f.read()
            data = f.read(limit + 1)
            if len(data) > limit:
                raise Fail("checkpoint exceeds 64 MiB")
            return data

    def write(self, name, data):
        tmp = "%s.tmp-%d" % (name, os.getpid())
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW, 0o644, dir_fd=self.fd)
        try:
            with os.fdopen(fd, "wb") as w:
                w.write(data)
            os.replace(tmp, name, src_dir_fd=self.fd, dst_dir_fd=self.fd)
        except BaseException:
            self.unlink(tmp)
            raise

    def unlink(self, name):
        try:
            os.unlink(name, dir_fd=self.fd)
        except OSError:
            pass

    def size(self, name):
        try:
            st = os.stat(name, dir_fd=self.fd, follow_symlinks=False)
        except OSError:
            return 0
        return st.st_size if stat.S_ISREG(st.st_mode) else 0


def apk_digest(apk):
    sha = hashlib.sha256()
    with open(apk, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            remaining = left()
            if remaining is not None and remaining <= 0:
                raise Fail("timed out checking the APK")
            sha.update(chunk)
    return sha.hexdigest()


def checkpoint_bundle(data, number, engine="apksim"):
    """Copy only the requested activity state and data. The recorder writes in app-accessible
    scratch space. Never give the launcher an arbitrary archive, APK path, HAR or input journal."""
    buf = io.BytesIO()
    try:
        with zipfile.ZipFile(io.BytesIO(data)) as z, zipfile.ZipFile(buf, "w") as out:
            if z.getinfo("manifest.json").file_size > 4 << 20:
                raise Fail("checkpoint manifest too large")
            m = json.loads(z.read("manifest.json"))
            cp = m["checkpoint"]
            if cp["id"] != number or m["format"] != "apksim-flight-recording/1":
                raise Fail("unexpected checkpoint in recorder output")
            if not re.fullmatch(r"[a-f0-9]{64}", m.get("apkSha256") or ""):
                raise Fail("checkpoint lacks its APK digest")
            if engine == "art":
                if cp.get("artStateVersion") != 1:
                    raise Fail("checkpoint lacks versioned ART saved state")
                info = z.getinfo("checkpoint/art-state.bin")
                room = CHECKPOINT_BYTES - buf.tell()
                if info.file_size > room:
                    raise Fail("checkpoint exceeds 64 MiB")
                with z.open(info) as src:
                    raw_state = src.read(room + 1)
                if len(raw_state) > room:
                    raise Fail("checkpoint exceeds 64 MiB")
                if len(raw_state) < 8 or raw_state[:4] != b"ARTC" or int.from_bytes(raw_state[4:8], "big") != 1:
                    raise Fail("unsupported ART saved-state format")
                manifest = {k: m[k] for k in ("format", "package", "apkSha256", "checkpoint")}
                out.writestr("manifest.json", json.dumps(manifest, allow_nan=False))
                out.writestr("checkpoint/art-state.bin", raw_state)
            else:
                # ReplayPlan turns these two free-form device fields into launcher arguments.
                device = cp["device"]
                for value in [device.get("timezone", "")] + device.get("features", []):
                    if not isinstance(value, str) or value.startswith("--") or any(ord(c) < 32 for c in value):
                        raise Fail("bad checkpoint device option")
                device.pop("launcher", None)
                manifest = {k: m[k] for k in ("format", "package", "apkSha256", "checkpoint")}
                out.writestr("manifest.json", json.dumps(manifest, allow_nan=False))
                # Replay without a HAR would send requests live. Do not reuse any recorded responses.
                out.writestr("network.har", b'{"log":{"version":"1.2","entries":[]}}')
                for entry in ("checkpoint/state.bin", "checkpoint/data.zip"):
                    if z.getinfo(entry).file_size + buf.tell() > CHECKPOINT_BYTES:
                        raise Fail("checkpoint exceeds 64 MiB")
                    out.writestr(entry, z.read(entry))
    except (zipfile.BadZipFile, TypeError, KeyError, ValueError, AttributeError, RuntimeError, zlib.error) as e:
        raise Fail("invalid checkpoint recording: %s" % e)
    if buf.tell() > CHECKPOINT_BYTES:  # include the zip directory
        raise Fail("checkpoint exceeds 64 MiB")
    return m["apkSha256"], buf.getvalue()


class Server:
    def __init__(self, args):
        self.apps = [os.path.realpath(os.path.expanduser(a)) for a in args.apps]
        self.out = os.path.realpath(os.path.expanduser(args.out or os.path.join(STATE, "mcp-out")))
        self.outdir = Dir(self.out)
        # The app is sandboxed: it writes a picture into a scratch folder that its sandbox allows (ART's: mcp-tmp), and
        # the server copies what is to be kept. The default engine's `shot` splits words, and an installed Mac's state
        # folder has a space in it, so there the scratch folder is a temporary one.
        self.engine = getattr(args, "engine", "apksim")
        self.scratch = os.path.join(STATE, "mcp-tmp", str(os.getpid()))
        if not self.shot_path(self.scratch):
            self.scratch = os.path.realpath(tempfile.mkdtemp(prefix="apksim-mcp-", dir=None if self.shot_path(tempfile.gettempdir()) else "/tmp"))
        os.makedirs(self.scratch, mode=0o700, exist_ok=True)
        self.scratchdir = Dir(self.scratch)
        self.shotdir = None  # where the flight recorder saves by default, opened when first needed
        self.max, self.window = args.max, args.window
        self.apksim = args.apksim or os.path.join(ROOT, "apksim")
        self.ipasim = getattr(args, "ipasim", None) or find_ios_launcher(ROOT)
        self.inst = {}
        self.checkpoints = {}
        self.next_checkpoint = 1
        self.n = 0
        self.tools = art_tools() if self.engine == "art" else TOOLS

    # --- helpers
    def get(self, a):
        iid = a.get("instance")
        live = {k: v for k, v in self.inst.items() if v.alive()}
        if iid is None:
            if len(live) == 1:
                return next(iter(live.values()))
            raise Fail("no instance running: call launch" if not live else "several instances: pass instance (%s)" % ", ".join(live))
        if iid not in self.inst:
            raise Fail("unknown instance " + str(iid))
        return self.inst[iid]

    def nodes(self, i, selector=None):
        if i.flat_nodes:
            i.last_activity = self.activity(i)
            parsed = parse_nodes(self.act(i, "nodes"))
            return match_flat_selector(parsed, selector) if selector else parsed
        # Always take a fresh tree: a cached settle can predate a change of focus or an overlay.
        raw = i.cmd("ui-tree mcp" + (" visible=true " + selector if selector else ""))
        if raw.startswith("unknown command:"):
            i.flat_nodes = True
            self._read_size(i)
            i.last_activity = self.activity(i)
            parsed = parse_nodes(self.act(i, "nodes"))
            return match_flat_selector(parsed, selector) if selector else parsed
        if raw.startswith("error"):
            raise Fail("ui-tree: " + raw)
        if not raw.startswith("["):
            raise Fail("ui-tree: unexpected reply")
        act, w, h, records = json.loads(raw)
        i.last_activity, i.size = act.rsplit(".", 1)[-1], (w, h)
        matches = [] if selector else None
        nodes = parse_tree(records, i.size, matches)
        return matches if selector else nodes

    def _read_size(self, i):
        m = re.search(r"mBounds=Rect\(0, 0 - (\d+), (\d+)\)", i.cmd("config"))
        if not m:
            m = re.search(r"(\d+)x(\d+)", i.cmd("display"))
        if m:
            i.size = (int(m.group(1)), int(m.group(2)))

    def settle(self, i):
        r = i.cmd("settle 2500 150")
        bg = " (app in background: call resume)" if "app in background" in r else ""
        return (bg if r.startswith("settled") else " (not settled: animating)" + bg)

    def drawn(self, i):
        """Wait until the last tap has been handled and drawn: `tap` answers once its events are queued, so a lookup right
        after it reads the old screen. Bounded, and `tree` ends it early on a screen that never stops animating (a video
        under its controls). Whatever it answers, the lookup that follows reads the screen as it is."""
        rem = left()
        return i.cmd("settle %d 32 50 tree 100" % (500 if rem is None else max(0, min(500, int(rem * 1000) - 100))))

    def activity(self, i):
        a = i.cmd("activity")
        if a.startswith("unknown command:"):
            return i.apk
        return a.rsplit(".", 1)[-1]

    def finish_action(self, i, head, before_act, a):
        """The action has already run. Never retry it if its wait or read fails."""
        started = time.monotonic()
        try:
            if "until" in a:
                remaining = left()
                ms = a.get("timeout_ms", 5000)
                if remaining is not None:
                    ms = min(ms, max(0, int(remaining * 1000) - min(1000, int(remaining * 200))))
                mode = "" if i.flat_nodes else "--mcp "
                self.act(i, "wait until %svisible=true %s timeout=%d" % (mode, a["until"], ms))
                note = ""
            else:
                note = self.settle(i)
            elapsed = int((time.monotonic() - started) * 1000)
            if "until" in a or "_step" in a:
                note += " (waited %d ms)" % elapsed
            result = self.answer(i, head, before_act, note)
            if "read" in a:
                found, total = self.select(i, a["read"])
                result += "\nread: %d visible%s" % (len(found), " (first 50 matches)" if total > 50 else "")
                result += "".join("\n" + found_line(n) for n in found)
            return result
        except (Fail, ValueError, KeyError, TypeError, IndexError) as e:
            error = "%s ran, do not repeat (after %d ms): %s" % (head, (time.monotonic() - started) * 1000, e)
            if "until" in a and (left() is None or left() > 0.1):
                try:
                    i.tree.update(self.nodes(i))
                    error += "\nscreen: " + "; ".join(line(n) for n in i.tree.nodes[:12])
                except (Fail, ValueError, KeyError, TypeError, IndexError):
                    pass
            raise Fail(error)

    def answer(self, i, head, before_act, note=None):
        """Settle, read the tree and answer with what changed since the last answer."""
        if note is None:
            note = self.settle(i)
        added, removed, changed = i.tree.update(self.nodes(i))
        act = i.last_activity
        lines = describe_change(added, removed, changed)
        if not lines:
            lines = ["no change"]
        h = "%s%s | %s" % (head, note, act)
        if act != before_act:
            h += " (was %s)" % before_act
        return h + "\n" + "\n".join(lines)

    # --- tools
    def allowed_apk(self, path):
        apk = os.path.realpath(os.path.expanduser(path))
        is_bundle = apk.lower().endswith(".app") and os.path.isdir(apk)
        if not any(apk == d or apk.startswith(d + os.sep) for d in self.apps) or not (os.path.isfile(apk) or is_bundle):
            raise Fail("apk must be a file (or .app bundle) under the allowed folders: " + ", ".join(self.apps))
        return apk

    def check_capacity(self):
        if sum(1 for v in self.inst.values() if v.alive()) >= self.max:
            raise Fail("at most %d instances: quit one" % self.max)

    def _launch_ios(self, apk, opts, a):
        if self.engine == "art":
            raise Fail("ART only runs Android APKs")
        if a.get("record"):
            raise Fail("iOS does not support flight recording")
        if not self.ipasim or not (os.path.isfile(self.ipasim) and os.access(self.ipasim, os.X_OK)):
            raise Fail("iOS launcher not found (expected ipasim/ipasim)")
        cmd = [self.ipasim, "--control", "auto"]
        if a.get("window") and self.window:
            cmd += ["--window", "front"]
        else:
            cmd.append("--headless")
        # Never wipe existing app data on an external --ios-udid simulator unless `fresh: true` was explicitly asked for.
        default_fresh = "--ios-udid" not in opts
        if a.get("fresh", default_fresh):
            cmd.append("--fresh")
        k = 0
        while k < len(opts):
            o = opts[k]
            if o not in IOS_LAUNCH_OPTIONS:
                raise Fail("iOS launch option %s is not allowed (allowed: %s)" % (
                    o, " ".join(sorted(IOS_LAUNCH_OPTIONS))))
            if k + 1 >= len(opts):
                raise Fail("%s needs a value" % o)
            v = opts[k + 1]
            if v.startswith("--") or any(ord(c) < 32 for c in v):
                raise Fail("bad value for " + o)
            if o == "--ios-backend" and v not in ("auto", "coresim", "uikitmac"):
                raise Fail("--ios-backend: auto, coresim, or uikitmac")
            if o == "--ios-profile" and v not in ("diet", "full"):
                raise Fail("--ios-profile: diet or full")
            if o == "--ios-keep" and not re.fullmatch(r"[a-z]+(,[a-z]+)*", v):
                raise Fail("--ios-keep: names of services, such as photos,contacts")
            if o == "--ios-udid" and not re.fullmatch(r"[0-9A-Fa-f-]+", v):
                raise Fail("--ios-udid: simulator UDID (hex and hyphens)")
            if v.startswith("-"):
                cmd.append("%s=%s" % (o, v))
            else:
                cmd += [o, v]
            k += 2
        cmd.append(apk)
        # Keep MCP's iOS state separate from manual `ipasim/work/state` so `--fresh` cannot wipe manual runs.
        ios_state = os.path.join(STATE, "mcp-ios")
        return self.start(cmd, apk, None, (), window=a.get("window") and self.window,
                          env_extra={"APKSIM_HOME": ios_state})

    def t_launch(self, a):
        apk = self.allowed_apk(a.get("apk", ""))
        self.check_capacity()
        opts = a.get("options", [])
        if not isinstance(opts, list) or not all(isinstance(o, str) for o in opts):
            raise Fail("options is a list of strings")
        if is_ios_target(apk):
            return self._launch_ios(apk, opts, a)
        cmd = [self.apksim, "--control", "auto", "--no-autofill", "--data-slots", "mcp"]
        if self.engine == "art":
            if a.get("record"):
                raise Fail("ART does not support flight recording")
            cmd += ["--engine", "art", "--no-network"]
        if not (a.get("window") and self.window):
            cmd.append("--headless")
        if a.get("fresh", True):
            cmd.append("--fresh")
        if a.get("record"):
            cmd += ["--rec", "input,logcat,screen"]
        # Reapply only launch settings absent from ReplayPlan. Never reseed files or override
        # the recorded activity, device configuration, clock or Settings with launch-time values.
        replay_options = []
        k = 0
        while k < len(opts):
            o = opts[k]
            if self.engine == "art" and o not in ART_OPTIONS:
                raise Fail("launch option %s is not allowed on ART" % o)
            if o in LAUNCH_FLAGS:
                cmd.append(o)
                replay_options.append(o)
            elif o in LAUNCH_OPTIONS:
                if k + 1 >= len(opts):
                    raise Fail("%s needs a value" % o)
                v = opts[k + 1]
                # The launcher's first pass reads configuration flags anywhere in the argument list.
                if v.startswith("--"):
                    raise Fail("bad value for " + o)
                if o == "--camera" and v not in ("off", "fake"):
                    raise Fail("--camera: off or fake")
                if any(ord(c) < 32 for c in v) or (o == "--sdcard-file" and not re.match(r"^/sdcard/[^=]*=(text:|[A-Za-z0-9+/=]+$)", v)) or (
                        o == "--data-file" and not re.match(r"^(files|cache|shared_prefs|databases)/[^=]+=(text:|[A-Za-z0-9+/=]+$)", v)):
                    raise Fail("bad value for " + o)
                cmd += [o, v]
                if o in {"--build", "--prop", "--serial", "--bluetooth", "--status-bar", "--nav-bar",
                         "--max-fps", "--video", "--audio", "--biometrics", "--camera", "--network-profile",
                         "--wifi", "--cellular", "--wifi-signal", "--permissions", "--ui-inspect"}:
                    replay_options += [o, v]
                k += 1
            else:
                raise Fail("launch option %s is not allowed (allowed: %s %s)" % (
                    o, " ".join(sorted(LAUNCH_OPTIONS)), " ".join(sorted(LAUNCH_FLAGS))))
            k += 1
        cmd.append(apk)
        digest = apk_digest(apk)
        return self.start(cmd, apk, digest, tuple(replay_options), window=a.get("window") and self.window)

    def start(self, cmd, apk, digest, options, window=False, restored=None, env_extra=None):
        env = dict(os.environ, APKSIM_LOGCAT="1", APKSIM_NO_DEFAULTS="1")
        if env_extra:
            env.update(env_extra)
        self.n += 1
        p = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True,
                             env=env, start_new_session=True)
        i = Instance("a%d" % self.n, p, apk, self.engine)
        i.apk_digest, i.replay_options = digest, options
        self.inst[i.id] = i
        try:
            if window:
                i.cursor = "on"
            i.connect()
            if restored and i.engine != "art":
                while True:
                    status = self.act(i, "replay")
                    if status.startswith("replay: matched;"):
                        break
                    if not status.startswith(("replay: starting;", "replay: running;")):
                        raise Fail("restore failed: " + status)
                    time.sleep(0.05)
            r = i.cmd("settle 20000 300")
            if i.engine == "art" or i.ios:
                self._read_size(i)
            i.tree.update(self.nodes(i))
            shown = [line(n) for n in i.tree.nodes if label(n) or n["click"]]
            act = i.last_activity
        except Exception:
            i.close()
            raise
        return "launched %s (%s, %.1fs)%s | %s\n%s" % (i.id, i.apk, time.time() - i.started,
                                                     (" restored from " + restored if restored else "")
                                                     + ("" if r.startswith("settled") else " (not settled)")
                                                     + (" (app in background: call resume)" if "app in background" in r else ""), act,
                                                     "\n".join(shown[:ANSWER_LINES]))

    def t_instances(self, a):
        rows = ["%s %s %s %s" % (v.id, v.apk, "up" if v.alive() else "exited %s" % v.proc.poll(),
                                 self.activity(v) if v.alive() else "") for v in self.inst.values()]
        return "\n".join(rows) or "none"

    def t_quit(self, a):
        i = self.get(a)
        i.close(explicit=True)
        return "quit " + i.id

    def act(self, i, text):
        """Send an action; the instance answers `error: ...` for what it could not do, which is the tool's error."""
        r = i.cmd(text)
        if r.startswith("error"):
            raise Fail("%s: %s" % (text.split()[0], r))
        if r.startswith("unknown command:"):  # the iOS runners implement part of Android's commands
            raise Fail("%s is not supported by instance %s (%s)" % (text.split()[0], i.id, i.apk))
        return r

    def resolve(self, i, ref):
        """The node a reference named, found again in the screen as it is now (it may have moved or gone)."""
        old = next((n for n in i.tree.nodes if n["ref"] == ref), None)
        if not old:
            raise Fail("%s is not on screen: call nodes" % ref)
        fresh = self.nodes(i)

        def matches(n):
            return identity(n) == identity(old) and label(n) == label(old)

        def hint(n):
            if n["field"]:
                return "field"
            return json.dumps(label(n)[:60], ensure_ascii=False) if label(n) else "button"

        # Never chase the nearest of several identical labels after the list moves or one row disappears.
        same = [n for n in fresh if matches(n)]
        if same:
            previous = [n for n in i.tree.nodes if matches(n)]
            if len(previous) > 1 or len(same) > 1:
                here = [n for n in same if center(n) == center(old)]
                if len(here) != 1 or sorted(map(center, previous)) != sorted(map(center, same)):
                    raise Fail("%s is ambiguous after the screen changed: call nodes or use a unique selector" % ref)
                same = here
            if not label(old) and old["b"] != same[0]["b"]:
                same = []

        # A dialog can leave the original node in the dump. Refuse a new control at the tap point,
        # even when the old node still matches. A clickable row around a label can already be there.
        target = same[0] if same else None
        underneath = collections.Counter((identity(n), label(n)) for n in i.tree.nodes
                                          if n is not old and contains(n, center(old)))
        point = center(target or old)
        blockers = []
        for n in fresh:
            if n is target or not (n["click"] or n["field"]) or not contains(n, point):
                continue
            key = identity(n), label(n)
            if underneath[key] <= 0:
                blockers.append(hint(n))
            underneath[key] -= 1
        if blockers:
            raise Fail("%s: %d,%d is now occupied by %s: call nodes" % (ref, *point, ", ".join(blockers[:3])))
        if target:
            return target
        known = {label(n) for n in i.tree.nodes}
        new = [hint(n) for n in fresh if label(n) and label(n) not in known and not n["field"]]
        raise Fail("%s is no longer on screen%s: call nodes" % (ref, " (new: " + ", ".join(new[:3]) + ")" if new else ""))

    def select(self, i, sel):
        """The on-screen nodes a selector names (the instance's `ui find`), each with its ref where the last answer has one."""
        if not isinstance(sel, str) or not sel.strip() or any(ord(c) < 32 for c in sel):
            raise Fail("selector: KEY=VALUE words, such as resId=fab or desc=Rename role=Button")
        if i.ios:
            found = self.nodes(i, sel)
            known = {n["b"]: n["ref"] for n in i.tree.nodes}
            for n in i.tree.nodes:
                if "box" in n:
                    known.setdefault(n["box"], n["ref"])
            for n in found[:50]:
                n["ref"] = known.get(n["b"])
            return found[:50], len(found)
        if i.flat_nodes:
            r = json.loads(self.act(i, "ui find visible=true %s limit=50" % sel))
            found = [n for n in r["nodes"] if not n.get("offscreen")]
            known = {n["b"]: n["ref"] for n in i.tree.nodes}
            for n in i.tree.nodes:
                if "box" in n:
                    known.setdefault(n["box"], n["ref"])
            for n in found:
                n["b"] = tuple(n["bounds"])
                n["ref"] = known.get(n["b"])
            return found, r["count"]
        found = self.nodes(i, sel)
        known = {n[k]: n["ref"] for n in i.tree.nodes for k in ("uid", "box_uid") if k in n}
        for n in i.tree.nodes:
            for uid in n.get("label_uids", ()):
                known[uid] = n["ref"]
        for n in found[:50]:
            n["ref"] = known.get(n["uid"])
        return found[:50], len(found)

    def find(self, i, a):
        """The node a ref, selector or text names, from the screen as it is now; selector and text must name one."""
        if a.get("ref"):
            return self.resolve(i, a["ref"])
        if a.get("selector"):
            ex, total = self.select(i, a["selector"])
            if total > 50:
                raise Fail("%d nodes match: narrow the selector" % total)
            if len(ex) != 1:
                raise Fail("no node matches %s: call nodes" % a["selector"] if not ex else "%d nodes match: narrow the selector or use a ref (%s)" % (
                    len(ex), "; ".join(found_line(n) for n in ex[:6])))
            return ex[0]
        want = a["text"].lower()
        cands = [n for n in self.nodes(i) if label(n)]
        ex = [n for n in cands if label(n).lower() == want or (n["field"] and n["hint"].lower() == want)
              or any(part.lower() == want for part in n.get("captions", ()))]
        if not ex:
            ex = [n for n in cands if want in label(n).lower()]
        if not ex:
            raise Fail("no node with text %r: call nodes" % a["text"])
        if len(ex) > 1:
            known = {tuple(n["b"]): n["ref"] for n in i.tree.nodes}
            raise Fail("%d nodes match: use ref (%s)" % (len(ex), ", ".join(
                "%s %s" % (known.get(tuple(n["b"]), "?"), json.dumps(label(n))) for n in ex[:6])))
        return ex[0]

    def tap_point(self, i, a):
        if a.get("ref") or a.get("text") or a.get("selector"):
            return center(self.find(i, a))
        if "x" in a and "y" in a:
            return int(a["x"]), int(a["y"])
        raise Fail("give ref, text, selector, or x and y")

    def action(self, name, a):
        if "until" in a and self.get(a).ios:
            raise Fail("until is not supported on iOS")
        for key in ("until", "read"):
            if key in a:
                v = a[key]
                if not isinstance(v, str) or not v.strip() or any(ord(c) < 32 for c in v):
                    raise Fail(key + ": expected a selector without control characters")
                # Reject invalid selectors before dispatching an irreversible input.
                seen = set()
                for word in v.split():
                    k, sep, value = word.partition("=")
                    if not sep or not re.fullmatch("[A-Za-z]+", k):
                        if not seen:
                            raise Fail(key + ": expected KEY=VALUE")
                        continue
                    k = "resId" if k == "testTag" else k
                    if k not in ("text", "textContains", "resId", "desc", "role", "clickable", "enabled", "field"):
                        raise Fail(key + ": unknown selector key " + k)
                    if k in seen or not value or (k in ("clickable", "enabled", "field") and value not in ("true", "false")):
                        raise Fail(key + ": invalid or repeated selector key " + k)
                    seen.add(k)
        if "timeout_ms" in a and "until" not in a:
            raise Fail("timeout_ms requires until")
        ms = a.get("timeout_ms", 5000)
        if type(ms) is not int or not 0 <= ms <= 60000:
            raise Fail("timeout_ms: expected 0 to 60000")
        return getattr(self, "t_" + name)(a)

    def t_steps(self, a):
        steps = a.get("steps")
        if not isinstance(steps, list) or not 1 <= len(steps) <= 50:
            raise Fail("steps: expected 1 to 50 actions")
        i = self.get(a)
        trace = []
        for index, step in enumerate(steps, 1):
            name = step.get("action") if isinstance(step, dict) else None
            prefix = "%d. %s " % (index, name)
            try:
                if name not in ACTIONS or "instance" in step:
                    raise Fail("expected tap, type, key, swipe or back on the same instance")
                result = self.action(name, dict(step, instance=i.id, _step=True))
            except (Fail, ValueError, TypeError, KeyError) as e:
                raise Fail("\n".join(trace + [prefix + "failed: " + str(e)]))
            trace.append("%d. %s" % (index, result))
        return "\n".join(trace)

    def t_tap(self, a):
        i = self.get(a)
        count, delay = a.get("count", 1), a.get("delay_ms", 100)
        if type(count) is not int or not 1 <= count <= 10:
            raise Fail("count: expected 1 to 10")
        if type(delay) is not int or not 0 <= delay <= 1000:
            raise Fail("delay_ms: expected 0 to 1000")
        sequence = a.get("sequence")
        point = {k: a[k] for k in TAP_TARGET if k in a}
        if "sequence" in a:
            if not isinstance(sequence, list) or not 1 <= len(sequence) <= 50:
                raise Fail("sequence: expected 1 to 50 targets")
            if count != 1 or "selector" in a or point:
                raise Fail("give sequence without count or a separate target")
            # Validate the whole list first. A later target may only appear after the preceding tap.
            for n, target in enumerate(sequence, 1):
                if not valid_tap_target(target):
                    raise Fail("sequence target %d: give ref, text, or integer x and y" % n)
            count = len(sequence)
        elif count > 1:
            if "selector" in a and point:
                raise Fail("give a selector without a separate target")
            if "selector" not in a and not valid_tap_target(point):
                raise Fail("count needs one ref, text, selector, or integer x and y")

        before = i.last_activity
        shifts = []
        for k in range(count):
            try:
                pause = delay / 1000 if k else 0
                remaining = left()
                if remaining is not None and remaining <= pause:
                    raise Fail("timed out before the next tap")
                if pause:
                    time.sleep(pause)
                # Double taps stay at the same point. Resolve a sequence against the live screen.
                if sequence or not k:
                    if k and "x" not in sequence[k]:
                        self.drawn(i)
                    target = sequence[k] if sequence else a
                    x, y = self.tap_point(i, target)
                    if target.get("ref"):
                        old = next(n for n in i.tree.nodes if n["ref"] == target["ref"])
                        if center(old) != (x, y):
                            shifts.append("%s shifted from %d,%d to %d,%d" % (old["ref"], *center(old), x, y))
                r = self.act(i, "tap %d %d" % (x, y))
            except Fail as e:
                if count == 1:
                    raise
                raise Fail("tap %d of %d failed (%d confirmed, do not repeat): %s" % (k + 1, count, k, e))
        head = "tap %d,%d %s" % (x, y, r) if count == 1 else "tap x%d %s" % (count, r)
        if shifts:
            head += " (" + ", ".join(shifts) + ")"
        return self.finish_action(i, head, before, a)

    def t_type(self, a):
        i = self.get(a)
        t = a.get("text")
        clear = a.get("clear", False)
        if type(clear) is not bool or ("clear" in a and i.engine == "art"):
            raise Fail("clear: expected a boolean on the default runtime")
        if clear and (i.ios or i.flat_nodes):
            raise Fail("clear requires a runtime with editor replacement support")
        if clear:
            targets = [a[k] for k in ("ref", "tap_text", "selector") if k in a]
            if len(targets) > 1 or any(not isinstance(v, str) or not v.strip() for v in targets):
                raise Fail("clear: give one target or omit it to clear the focused field")
        if not isinstance(t, str) or (not t and not clear) or any(ord(c) < 32 and c != "\n" for c in t):
            raise Fail("text: expected text without control characters except newline (empty requires clear)")
        try:
            data = t.encode()
        except UnicodeEncodeError:
            raise Fail("text: expected valid Unicode") from None
        before = i.last_activity
        editor = None
        if a.get("ref") or a.get("tap_text") or a.get("selector"):
            editor = self.find(i, {"ref": a.get("ref"), "text": a.get("tap_text"), "selector": a.get("selector")})
            if clear and (i.ios or i.flat_nodes):
                raise Fail("clear requires a runtime with editor replacement support")
            if clear and not editor["field"]:
                raise Fail("clear: target must be an editable field")
            if not (editor.get("field") and editor.get("focused")):
                self.act(i, "tap %d %d" % center(editor))
                self.settle(i)
        if clear:
            if i.ios or i.flat_nodes:
                raise Fail("clear is not supported by instance %s (%s)" % (i.id, i.apk))
            target = " " + editor["uid"] if editor else ""
            if not data:
                self.act(i, "clear-text" + target)
            else:
                # One command pins even an untargeted replacement to the editor it clears. Do not
                # echo the reply: an older or third-party instance could include the whole payload.
                reply = i.cmd("replace64 " + base64.b64encode(data).decode() + target)
                if reply == "error: editor changed during replacement":
                    raise Fail("type: editor changed during replacement, check the field before retrying")
                if reply != "ok":
                    raise Fail("type: instance rejected replacement")
        else:
            def type_plain(text_str):
                # Classic `type` + `key SPACE` + `key ENTER` path for iOS runners and older runtimes without `type64`.
                for li, line_part in enumerate(text_str.split("\n")):
                    if li:
                        self.act(i, "key ENTER")
                    for wi, word in enumerate(line_part.split(" ")):
                        if wi:
                            self.act(i, "key SPACE")
                        if word:
                            self.act(i, "type " + word)

            if i.ios:
                type_plain(t)
            else:
                # type64 keeps spaces and Unicode together. Never echo its payload, even in a failed reply.
                for index, part in enumerate(data.split(b"\n")):
                    if index:
                        self.act(i, "key ENTER")
                    if not part:
                        continue
                    reply = i.cmd("type64 " + base64.b64encode(part).decode())
                    if reply.startswith("unknown command:") and index == 0:
                        type_plain(t)
                        break
                    if reply != "ok":
                        raise Fail("type: instance rejected line %d" % (index + 1))
        return self.finish_action(i, "typed %d chars ok" % len(t), before, a)

    def t_key(self, a):
        i = self.get(a)
        k = a.get("key", "")
        if not KEYS.match(k):
            raise Fail("key: a name such as ENTER, DEL, TAB, A")
        mods = [m for m in a.get("modifiers", []) if m in ("ctrl", "shift", "alt", "meta")]
        before = i.last_activity
        r = self.act(i, "key %s %d %s" % (k, max(1, min(int(a.get("count", 1)), 50)), " ".join(mods)))
        return self.finish_action(i, "key " + k + ("" if r == "ok" else " " + r), before, a)

    def t_swipe(self, a):
        i = self.get(a)
        before = i.last_activity
        self._read_size(i)
        w, h = i.size
        d = a.get("direction")
        if d:
            # the finger moves the way named: "up" scrolls a list to its later items
            cx, cy = (w // 2, h // 2) if not (a.get("ref") or a.get("text")) else center(self.find(i, a))
            vx, vy = {"up": (0, -h // 3), "down": (0, h // 3), "left": (-w // 2, 0), "right": (w // 2, 0)}.get(d, (None, None))
            if vx is None:
                raise Fail("direction: up, down, left or right")
            x1, y1, x2, y2 = [max(8, min(v, lim - 8)) for v, lim in zip(
                (cx - vx // 2, cy - vy // 2, cx + vx // 2, cy + vy // 2), (w, h, w, h))]
        else:
            try:
                x1, y1, x2, y2 = (int(a[k]) for k in ("x1", "y1", "x2", "y2"))
            except (KeyError, ValueError):
                raise Fail("give direction, or x1 y1 x2 y2")
        # `drag`: no fling, so the scroll is the distance asked for.
        r = self.act(i, "drag %d %d %d %d %d" % (x1, y1, x2, y2, max(50, min(int(a.get("ms", 300)), 3000))))
        return self.finish_action(i, "swipe %d,%d>%d,%d %s" % (x1, y1, x2, y2, r), before, a)

    def t_back(self, a):
        i = self.get(a)
        before = i.last_activity
        return self.finish_action(i, "back " + self.act(i, "back"), before, a)

    def t_open_url(self, a):
        i = self.get(a)
        u = a.get("url", "")
        if not re.match(r"^[A-Za-z][A-Za-z0-9+.-]*://\S{0,500}$", u):
            raise Fail("url: scheme://... without spaces")
        if re.match(r"(?i)(file|content|intent|android-app)://", u):
            raise Fail("url: file, content and intent links are not opened (they name host files or other apps)")
        before = i.last_activity
        return self.answer(i, "open " + self.act(i, "open " + u), before)

    def t_device(self, a):
        i = self.get(a)
        s, v = a.get("setting", ""), str(a.get("value", ""))
        if self.engine == "art" and s not in ART_SETTINGS:
            raise Fail("unsupported ART device setting")
        if s not in DEVICE or not re.fullmatch(DEVICE[s], v):
            raise Fail("setting/value: " + "; ".join("%s %s" % (k, p) for k, p in DEVICE.items()))
        before = i.last_activity
        if s == "process-death":
            # EOF alone could also mean an app crash. Only the replacement JVM can confirm this task.
            task = os.urandom(16).hex()
            reply = i.cmd("kill-restore " + task, expect_exit=True)
            if reply is not None:
                raise Fail("process-death: " + reply)
            lease = i.lease
            i.lease = None
            if i.cmd("kill-restore status") != task:
                raise Fail("process-death: the new process did not confirm restoring this task")
            note = " (write lease ended, claim again)" if lease else ""
            return self.answer(i, "process-death: restored in a new JVM" + note, before)
        return self.answer(i, ("%s %s: " % (s, v)).strip() + self.act(i, (s + " " + v).strip()), before)

    def t_nodes(self, a):
        i = self.get(a)
        self.settle(i)
        added, removed, changed = i.tree.update(self.nodes(i))
        if a.get("selector"):
            found, total = self.select(i, a["selector"])
            more = " (the first 50 of %d matches)" % total if total > 50 else ""
            return "%s | %d nodes%s\n%s" % (i.last_activity, len(found), more, "\n".join(
                found_line(n) + (" @%d,%d,%d,%d" % n["b"] if a.get("bounds") and n["ref"] else "") for n in found))
        q = (a.get("text") or "").lower()
        rows = [n for n in i.tree.nodes if listed(n) and (not q or q in label(n).lower())]
        bounds = a.get("bounds")
        out = [line(n) + (" @%d,%d,%d,%d" % n["b"] if bounds else "") for n in rows]
        return "%s | %d nodes\n%s" % (i.last_activity, len(rows), "\n".join(out))

    def t_state(self, a):
        """One bounded wait and one pass over the instance, with revisions around the reads."""
        if a.keys() - {"instance", "bounds", "screenshot", "since"}:
            raise Fail("state accepts instance, bounds, screenshot and since")
        if "instance" in a and not isinstance(a["instance"], str):
            raise Fail("instance must be a string")
        if any(type(a[k]) is not bool for k in ("bounds", "screenshot") if k in a):
            raise Fail("bounds and screenshot must be booleans")
        since = self.event_since(a)
        i = self.get(a)
        wait = self.drawn(i)
        if wait.startswith("error: write lease"):
            wait = "settle skipped (another writer holds the lease)"
        elif wait.startswith("error: not settled"):
            wait = wait[len("error: "):]
        elif wait.startswith("error:"):
            raise Fail(wait)

        def revision():
            if i.ios:
                return None
            raw_rev = i.cmd("ui rev")
            if raw_rev.startswith("unknown command:") or raw_rev.startswith("error: unknown ui"):
                return None
            if raw_rev.startswith("error"):
                raise Fail("ui: " + raw_rev)
            try:
                rev = json.loads(raw_rev)["rev"]
                if type(rev) is int:
                    return rev
            except (ValueError, KeyError, TypeError):
                pass
            raise Fail("ui rev: expected an integer revision")

        before = revision()
        nodes = self.nodes(i)  # with the activity, in one command
        png = self.capture_png(i) if a.get("screenshot") else None
        after = revision()
        if before is None:
            status = "iOS" if i.ios else "no UI rev"
        else:
            status = "UI rev %d" % before
            if after != before:
                status += " -> %d (changed during capture, recheck before acting)" % after

        events = ""
        if "since" in a:
            raw = i.cmd("events %d" % since)
            if raw.startswith("unknown command:"):
                events = "event feed unavailable"
            elif raw.startswith("error: event feed off"):
                events = "event feed off"
            elif raw.startswith("error:"):
                raise Fail(raw)
            else:
                try:
                    feed = json.loads(raw)
                    if not isinstance(feed["events"], list):
                        raise ValueError()
                except (ValueError, KeyError, TypeError):
                    raise Fail("events: expected a list of events")
                if len(feed["events"]) > 5:
                    feed["omitted"] = len(feed["events"]) - 5
                    feed["events"] = feed["events"][-5:]
                events = "events " + json.dumps(feed, ensure_ascii=False, separators=(",", ":"))

        image = self.image(png, 640)[0] if png is not None else None
        i.tree.update(nodes)
        shown = [n for n in nodes if listed(n)]
        count = "1 node" if len(shown) == 1 else "%d nodes" % len(shown)
        rows = [" | ".join((i.id, i.last_activity, wait, status, count))]
        for n in shown[:ANSWER_LINES]:
            rows.append(line(n, 160) + (" @%d,%d,%d,%d" % n["b"] if a.get("bounds") else ""))
        if len(shown) > ANSWER_LINES:
            rows.append("... %d more: call nodes" % (len(shown) - ANSWER_LINES))
        if events:
            rows.append(events)
        content = [{"type": "text", "text": "\n".join(rows)}]
        if image:
            content.append(image)
        return content

    def t_inspect(self, a):
        """The `ui` commands (docs/ui-inspection.md) as an outline an agent can read: the JSON tree is 100+ KB a screen."""
        i = self.get(a)
        act = a.get("action", "tree")
        if act in ("names", "recompositions") and self.engine == "art":
            raise Fail("Compose internals unavailable on ART")
        if act in ("names", "recompositions"):
            v = a.get("value", "on")
            if v not in (("on", "off") if act == "names" else ("on", "off", "reset")):
                raise Fail("value: on, off" + ("" if act == "names" else ", reset"))
            r = json.loads(self.act(i, "ui %s %s" % (act, v)))
            if v == "on" and r.get(act) == "on":
                # Names reach only what is composed after the switch: compose the screen again.
                self.act(i, "recreate")
                self.settle(i)
                i.tree.update(self.nodes(i))
            return "%s %s%s" % (act, r.get(act), ": " + r["note"] if r.get(act) == "unavailable" and r.get("note") else "")
        if act == "at":
            if a.get("x") is None or a.get("y") is None:
                raise Fail("at needs x and y (screen pixels)")
            r = json.loads(self.act(i, "ui at %d %d" % (int(a["x"]), int(a["y"]))))
            if not r.get("id"):
                return "nothing at %d,%d" % (int(a["x"]), int(a["y"]))
            return "%s\npath: %s%s" % (inspect_line(r["node"], 0, None), " > ".join(r["path"]),
                                       "\nalso there: " + ", ".join(o["id"] for o in r["others"]) if r.get("others") else "")
        if act == "node":
            if not re.fullmatch(r"[vcw][0-9]+(?::-?[0-9]+)?", str(a.get("id", ""))):
                raise Fail("node needs id (v12 or c345, from the tree)")
            r = self.act(i, "ui node " + a["id"])
            return json.dumps(json.loads(r), indent=1, ensure_ascii=False)[:16000]
        if act != "tree":
            raise Fail("action: tree, node, at, names, recompositions")
        self.settle(i)
        r = self.act(i, "ui tree")
        t = json.loads(r)
        under, depth, q = a.get("under"), a.get("depth"), (a.get("text") or "").lower()
        limit = max(1, min(int(a.get("max_lines", 150)), 600))
        lines, total = [], [0]

        def walk(n, d, counts, on):
            if "compose" in n:
                counts = n["compose"].get("counts", {})
            on = on or under is None or n["id"] == under
            if on:
                row = inspect_line(n, d, counts)
                if not q or q in row.lower():
                    total[0] += 1
                    if len(lines) < limit:
                        lines.append(row)
                if depth is not None and d >= int(depth):
                    return
            for k in n.get("children", []):
                walk(k, d + 1 if on else 0, counts, on)

        for w in t["windows"]:
            walk(w, 0, {}, False)
        if under is not None and not lines:
            raise Fail("no node %s in the tree" % under)
        head = "%s | %d nodes | names %s, recompositions %s" % (t.get("activity", "no activity").rsplit(".", 1)[-1], t["nodes"], t["compose"]["names"], t["compose"]["recompositions"])
        for u in t.get("unavailable", []):
            head += "\nunavailable: " + u
        if total[0] > len(lines):
            head += "\n%d of %d lines: narrow with under=ID, depth or text" % (len(lines), total[0])
        return head + "\n" + "\n".join(lines)

    def shot_path(self, path):
        # ART takes the rest of the control line as the path. The default engine splits words.
        return self.engine == "art" or not re.search(r"\s", path)

    def capture_png(self, i):
        name = "shot-%s-%d.png" % (i.id, time.time_ns())
        try:
            r = i.cmd("shot " + os.path.join(self.scratch, name))
            if not r.startswith("ok") or not self.scratchdir.size(name):
                raise Fail("shot: " + r)
            return self.scratchdir.read(name)  # the bytes of a regular file, never a link the app swapped in
        finally:
            self.scratchdir.unlink(name)

    @staticmethod
    def image(png, maxdim):
        # in memory only: a converter that opens files by path would need a folder the app cannot reach, and the
        # app shares the user and the temp folder with the server
        data = png_scale(png, maxdim) if maxdim > 0 else png
        return {"type": "image", "data": base64.b64encode(data).decode(), "mimeType": "image/png"}, len(data)

    def t_screenshot(self, a):
        i = self.get(a)
        self.settle(i)
        png = self.capture_png(i)
        image, size = self.image(png, int(a.get("max_size", 640)))
        if a.get("save"):
            name = "shot-%s-%d.png" % (i.id, int(time.time() * 1000))
            self.outdir.write(name, png)
            saved = "saved " + os.path.join(self.out, name)
        else:
            saved = "%d bytes" % size
        return [image, {"type": "text", "text": saved}]

    def t_logcat(self, a):
        i = self.get(a)
        pat = re.compile(re.escape(a["filter"]), re.I) if a.get("filter") else None
        with i.slock:
            snap = list(i.stderr)
        lines = [l for l in snap if not l.startswith("[apksim]") and (not pat or pat.search(l))]
        n = max(1, min(int(a.get("lines", 30)), 300))
        return "\n".join(lines[-n:])[-12000:] or "(no app log lines)"

    @staticmethod
    def event_since(a):
        since = a.get("since", 0)
        if type(since) is not int or not 0 <= since < 2**63:
            raise Fail("since must be a non-negative sequence number")
        return since

    def t_events(self, a):
        i = self.get(a)
        since = self.event_since(a)
        if i.proc.poll() == 10:
            # Fatal exceptions close the channel and the in-memory ring with it.
            return json.dumps({"exit": 10, "next": since, "missed": 0,
                               "events": [{"kind": "exception", "detail": "uncaught exception"}]})
        return self.act(i, "events %d" % since)

    def t_cursor(self, a):
        value = a.get("value")
        if value not in ("on", "off", None):
            raise Fail("value must be on or off")
        i = self.get(a)
        result = self.act(i, "mode cursor" + (" " + value if value else ""))
        if value:
            i.cursor = value
        return result

    def t_claim(self, a):
        i = self.get(a)
        action = a.get("action", "acquire")
        if action not in ("acquire", "release", "force", "status"):
            raise Fail("action must be acquire, release, force or status")
        if action in ("acquire", "force"):
            answer = self.act(i, "claim --force" if action == "force" else "claim")
            if not answer.startswith("ok "):
                raise Fail(answer)
            i.lease = answer[3:]
            return "owned"
        answer = self.act(i, "claim " + action)
        if action == "release":
            i.lease = None
        return answer

    def t_activity(self, a):
        i = self.get(a)
        r = i.cmd("activity")
        return i.apk if r.startswith("unknown command:") else r

    def t_checkpoint(self, a):
        if set(a) - {"instance"}:
            raise Fail("pass only instance")
        i = self.get(a)
        if i.ios:
            raise Fail("checkpoint is not supported on iOS")
        if len(self.checkpoints) >= MAX_CHECKPOINTS:
            raise Fail("at most %d checkpoints: use drop_checkpoint first" % MAX_CHECKPOINTS)
        self.drawn(i)
        answer = self.act(i, "rec checkpoint now")
        match = re.match(r"checkpoint #(\d+) ", answer)
        if not match:
            raise Fail("checkpoint failed: " + answer)
        number = match[1]
        name = "cp-%s-%d.apkrec" % (i.id, time.time_ns())
        path = os.path.abspath(os.path.join(self.scratch, name))
        try:
            saving = self.act(i, "rec save 0 " + path)
            if not saving.startswith("saving " + path + " (") or not saving.endswith(", from checkpoint #" + number + ")"):
                raise Fail("recorder did not select the requested checkpoint")
            while True:
                rec = self.act(i, "rec")
                if i.engine == "art":
                    status = rec.partition(", last save: ")[2]
                    if status.endswith(")"):
                        status = status[:-1]
                    if re.fullmatch(re.escape(path) + r" \(\d+ KB in \d+ ms\)", status):
                        break
                    if status != "writing " + path:
                        raise Fail("checkpoint save failed or was superseded")
                else:
                    status = rec.partition(" | last save: ")[2]
                    if re.fullmatch(re.escape(path) + r": \d+ KB in \d+ ms", status):
                        break
                    if status != path + ": writing":
                        raise Fail("checkpoint save failed or was superseded")
                time.sleep(0.05)
            data = self.scratchdir.read(name, CHECKPOINT_BYTES)
        finally:
            self.scratchdir.unlink(name)
        digest, bundle = checkpoint_bundle(data, int(number), engine=i.engine)
        if digest != i.apk_digest:
            raise Fail("the APK has changed since launch: launch it again before taking a checkpoint")
        cid = "c%d" % self.next_checkpoint
        self.next_checkpoint += 1
        self.checkpoints[cid] = (i.id, i.apk_path, digest, bundle, i.replay_options)
        return "checkpoint %s from %s (%s, %d KB), %s" % (cid, i.id, i.apk, len(bundle) // 1024, answer)

    def t_checkpoints(self, a):
        if a:
            raise Fail("checkpoints takes no arguments")
        return "\n".join("%s from %s (%s)" % (cid, src, os.path.basename(apk))
                         for cid, (src, apk, _, _, _) in self.checkpoints.items()) or "none"

    def checkpoint_id(self, a):
        cid = a.get("checkpoint")
        if not isinstance(cid, str) or cid not in self.checkpoints:
            raise Fail("unknown checkpoint: call checkpoints to list saved IDs")
        if set(a) != {"checkpoint"}:
            raise Fail("pass only checkpoint")
        return cid

    def t_drop_checkpoint(self, a):
        cid = self.checkpoint_id(a)
        del self.checkpoints[cid]
        return "dropped " + cid

    def t_restore(self, a):
        cid = self.checkpoint_id(a)
        self.check_capacity()
        _, path, digest, bundle, options = self.checkpoints[cid]
        apk = self.allowed_apk(path)
        if apk != path or apk_digest(apk) != digest:
            raise Fail("restore needs the original, unchanged APK")
        # The guest can write STATE and the system temp folder on a Mac. Hand the launcher a fresh
        # copy in the server owner's home, outside the guest's writable directories.
        private = os.path.expanduser("~") if sys.platform == "darwin" else None
        if self.engine == "art":
            with tempfile.TemporaryDirectory(dir=private, prefix=".mcp-") as folder:
                recording = os.path.join(folder, "checkpoint.apkrec")
                with open(recording, "xb") as f:
                    f.write(bundle)
                cmd = [self.apksim, "--engine", "art", "--no-network", "--headless", "--no-autofill",
                       "--control", "auto", "--restore-checkpoint", recording, *options, apk]
                return self.start(cmd, apk, digest, options, restored=cid)
        with tempfile.TemporaryDirectory(dir=private, prefix=".mcp-") as folder, \
                tempfile.TemporaryDirectory(dir=self.scratch, prefix="report-") as report:
            recording = os.path.join(folder, "checkpoint.apkrec")
            with open(recording, "xb") as f:
                f.write(bundle)
            cmd = [self.apksim, "replay", "--input", "none", "--compare", "none", "--secrets", "off",
                   "--headless", "--no-network", "--control", "auto", "--out", report, "--apk", apk,
                   *options, recording]
            return self.start(cmd, apk, digest, options, restored=cid)

    def t_record(self, a):
        i = self.get(a)
        act = a.get("action", "status")
        if act == "start":
            return self.act(i, "rec on input logcat screen") + "; checkpoint " + self.act(i, "rec checkpoint now")
        if act == "stop":
            return self.act(i, "rec off")
        if act == "status":
            return self.act(i, "rec")
        if act == "save":
            name = a.get("name")
            if name is not None and not re.fullmatch(r"[A-Za-z0-9._-]{1,80}", name):
                raise Fail("name: letters, digits, . _ -")
            r = self.act(i, "rec save")
            m = re.search(r"saving (.+?\.apkrec)(?: \(|$)", r)
            if not m:
                raise Fail(r)
            src = m.group(1)
            if self.shotdir is None or os.path.dirname(src) != self.shotdir.path:
                try:
                    self.shotdir = Dir(os.path.dirname(src))
                except OSError as e:
                    raise Fail("recording folder: %s" % e)
            sname = os.path.basename(src)
            for _ in range(100):
                st = i.cmd("rec")
                if "last save: " + src + ":" in st and " KB in " in st and self.shotdir.size(sname) > 0:
                    break
                time.sleep(0.1)
            else:
                raise Fail("save did not finish: " + st)
            name = name or sname
            if not name.endswith(".apkrec"):
                name += ".apkrec"
            dst = os.path.join(self.out, name)
            if os.path.realpath(os.path.dirname(src)) == os.path.realpath(self.out) and name == sname:
                return "saved %s (%d KB)" % (dst, self.outdir.size(name) // 1024)  # it is already there
            self.outdir.write(name, self.shotdir.read(sname))
            self.shotdir.unlink(sname)
            return "saved %s (%d KB)" % (dst, self.outdir.size(name) // 1024)
        raise Fail("action: start, stop, save, status")

    def shutdown(self):
        for v in self.inst.values():
            v.close()
        shutil.rmtree(self.scratch, ignore_errors=True)


def S(props=None, req=()):
    p = {"instance": {"type": "string", "description": "id, if several run"}}
    p.update(props or {})
    return {"type": "object", "properties": p, "required": list(req), "additionalProperties": False}


STR, INT = {"type": "string"}, {"type": "integer"}
TAP_TARGET = {"ref": STR, "text": STR, "x": INT, "y": INT}
SEL = {"type": "string", "description": "KEY=VALUE words, all must hold: text, textContains, desc, resId (testTag), role, "
                                        "clickable, enabled, field (true|false). E.g. resId=fab, desc=Rename role=Button"}
TOOLS = [
    ("launch", "Start an Android (.apk) or iOS (.ipa/.app/.app.zip on macOS from a source checkout) app (headless by default). Answers with the screen's nodes.", {
        "type": "object", "required": ["apk"], "additionalProperties": False, "properties": {
            "apk": STR, "options": {"type": "array", "items": STR, "description": "launch options, e.g. [\"--device\",\"tablet\"] or [\"--ios-backend\",\"coresim\"]"},
            "window": {"type": "boolean", "description": "With server --window, enable the Mac window (menu bar canvas by default)"},
            "fresh": {"type": "boolean", "description": "empty app data first (default true; false when --ios-udid is set)"},
            "record": {"type": "boolean", "description": "flight recorder on from the start"}}}),
    ("instances", "List instances.", S()),
    ("state", "Read activity, settle result and up to 30 visible node refs. Flags UI changes during capture. "
              "Optionally include bounds, a 640 px screenshot or the last five events after since.", S({
        "bounds": {"type": "boolean"}, "screenshot": {"type": "boolean"},
        "since": {"type": "integer", "minimum": 0}})),
    ("events", "Recent activity, dialog, toast, IME, permission, network failure and exception events. Pass next as since.",
     S({"since": {"type": "integer", "minimum": 0}})),
    ("cursor", "Show scripted touches in the Mac window. Omit value for status.", S({"value": {"enum": ["on", "off"]}})),
    ("claim", "Reserve control writes for this connection for 10 idle minutes. Force takes over another writer.",
     S({"action": {"enum": ["acquire", "release", "force", "status"]}})),
    ("quit", "Stop an instance.", S()),
    ("tap", "Tap by ref (e3), text, selector or x,y. Repeat at one point with count, or pass a sequence of ref, text "
            "or x,y targets. Wait and report changes once at the end.", S(dict(TAP_TARGET, selector=SEL,
        count={"type": "integer", "minimum": 1, "maximum": 10, "default": 1},
        delay_ms={"type": "integer", "minimum": 0, "maximum": 1000, "default": 100},
        sequence={"type": "array", "minItems": 1, "maxItems": 50,
                  "items": {"type": "object", "properties": TAP_TARGET, "additionalProperties": False,
                            "oneOf": [{"required": ["ref"], "maxProperties": 1}, {"required": ["text"], "maxProperties": 1},
                                      {"required": ["x", "y"], "maxProperties": 2}]}}))),
    ("type", "Type text, pressing Enter for each newline (focus ref/tap_text/selector first if needed).", S(
        {"text": STR, "ref": STR, "tap_text": STR, "selector": SEL, "clear": {"type": "boolean"}}, ["text"])),
    ("key", "Press a key (ENTER, DEL, TAB, ...).", S({"key": STR, "count": INT, "modifiers": {"type": "array", "items": STR}}, ["key"])),
    ("swipe", "Swipe by direction (up scrolls to later content; from the centre or a ref/text) or x1,y1,x2,y2.", S(
        {"direction": {"type": "string", "enum": ["up", "down", "left", "right"]}, "ref": STR, "text": STR,
         "x1": INT, "y1": INT, "x2": INT, "y2": INT, "ms": INT})),
    ("back", "Press Back.", S()),
    ("open_url", "Open a deep link in the app.", S({"url": STR}, ["url"])),
    ("device", "Change the device: appearance dark|light, locale fr-FR, fontscale 1.3, rotate left|right|portrait|landscape, "
              "network online|offline|3g|lossy, permission allow|deny|grant NAME|revoke NAME|reset, timezone, animscale, "
              "bluetooth, biometrics enroll|unenroll|match|nomatch|cancel, device phone|tablet|iphone-16|..., lock, unlock, home, resume, recreate, process-death (background, replace JVM and restore saved task).", S(
        {"setting": {"type": "string", "enum": sorted(DEVICE)}, "value": STR}, ["setting"])),
    ("nodes", "The screen as compact lines: ref \"label\" click|field. text filters by substring; selector lists its "
              "matches with #tag, role and actions.", S({"text": STR, "selector": SEL, "bounds": {"type": "boolean"}})),
    ("screenshot", "An image of the screen (downscaled to max_size px, 0 for full size).", S(
        {"max_size": INT, "save": {"type": "boolean", "description": "also keep the PNG in the output folder"}})),
    ("inspect", "The UI hierarchy for layout debugging, views and Compose layout nodes together (nodes is the short list "
                "for acting). tree: an outline, one line a node (under=ID for one subtree, depth, text to filter); "
                "node: everything about one id (layout params, modifiers with values, semantics, a composable's "
                "parameters); at: the node at x,y; names on|off: composables' names and file:line (composes the screen "
                "again); recompositions on|off|reset: counts per composable, shown in tree.", S(
        {"action": {"type": "string", "enum": ["tree", "node", "at", "names", "recompositions"]}, "id": STR, "under": STR,
         "depth": INT, "text": STR, "max_lines": INT, "x": INT, "y": INT, "value": {"type": "string", "enum": ["on", "off", "reset"]}})),
    ("logcat", "Tail of the app's log.", S({"lines": INT, "filter": STR})),
    ("activity", "The top activity.", S()),
    ("checkpoint", "Save activity state and app data for branching. Runs lifecycle callbacks. No heap snapshot.", S()),
    ("checkpoints", "List saved checkpoint IDs for this server session.",
     {"type": "object", "properties": {}, "additionalProperties": False}),
    ("restore", "Launch a new headless instance from a checkpoint with empty HTTP replay. Repeat to branch independently.",
     {"type": "object", "properties": {"checkpoint": STR}, "required": ["checkpoint"], "additionalProperties": False}),
    ("drop_checkpoint", "Discard a checkpoint. Running instances are unaffected.",
     {"type": "object", "properties": {"checkpoint": STR}, "required": ["checkpoint"], "additionalProperties": False}),
    ("record", "Flight recorder: start, stop, status, or save a .apkrec bundle to the output folder (for replay).", S(
        {"action": {"type": "string", "enum": ["start", "stop", "save", "status"]}, "name": STR}, ["action"])),
]
ACTIONS = ("tap", "type", "key", "swipe", "back")
step_schemas = []
for name, _, schema in TOOLS:
    if name in ACTIONS:
        props = schema["properties"]
        props.update(until=dict(SEL, description="Wait for a selector, optionally followed by present or absent, instead of idle"),
                     timeout_ms={"type": "integer", "minimum": 0, "maximum": 60000, "default": 5000},
                     read=dict(SEL, description="Return matching nodes after the wait"))
        fields = {k: v for k, v in props.items() if k != "instance"}
        fields["action"] = {"const": name}
        step_schemas.append(dict(schema, properties=fields, required=["action"] + schema["required"]))
TOOLS.append(("steps", "Run actions in order on one instance. Stops on failure and returns the trace.",
              S({"steps": {"type": "array", "minItems": 1, "maxItems": 50, "items": {"oneOf": step_schemas}}}, ["steps"])))

# Tools that only read: hints for clients that ask before acting.
READ_ONLY = {"checkpoints", "events", "instances", "state", "nodes", "screenshot", "logcat", "activity"}  # not inspect: names on composes the screen again


ART_OPTIONS = {"--appearance", "--font-scale", "--soft-keyboard", "--device", "--activity", "--locale", "--permissions", "--data-file", "--sdcard-file"}
ART_SETTINGS = ("location", "device", "rotate", "locale", "fontscale", "appearance", "permission", "home", "resume", "recreate")


def art_tools():
    """The server owner selects the runtime. A client never chooses a backend or loads a plugin."""
    import copy
    tools = []
    for name, desc, schema in copy.deepcopy(TOOLS):
        if name in ("cursor", "claim", "events", "record", "state"):
            continue
        props = schema["properties"]
        if name == "launch":
            desc = "Start a trusted APK offline on ART. Use a preset device or a custom size."
            del props["record"]
            props["options"]["description"] = "Options: " + ", ".join(sorted(ART_OPTIONS))
        elif name == "restore":
            desc = "Launch a new offline headless ART instance from a checkpoint with isolated data. Repeat to branch independently."
        elif name == "type":
            props.pop("clear", None)
        elif name == "steps":
            for step in props["steps"]["items"]["oneOf"]:
                step["properties"].pop("clear", None)
        elif name == "inspect":
            desc = "Inspect the accessible view hierarchy, a node or a screen point."
            props["action"]["enum"] = ["tree", "at", "node"]
            del props["value"]
        elif name == "device":
            desc = "Change the simulated display, language, permissions or activity state."
            props["setting"]["enum"] = list(ART_SETTINGS)
        tools.append((name, desc, schema))
    return tools


def tool_list(tools=TOOLS):
    return [{"name": n, "description": d, "inputSchema": s,
             "annotations": {"readOnlyHint": n in READ_ONLY, "openWorldHint": False}} for n, d, s in tools]


# ---------------------------------------------------------------- JSON-RPC

def main():
    ap = argparse.ArgumentParser(prog="apksim mcp")
    ap.add_argument("--engine", choices=("apksim", "art"), default="apksim", help="ART accepts trusted APKs only and runs offline")
    ap.add_argument("--apps", action="append", default=[], help="folder APKs may be launched from (repeatable)")
    ap.add_argument("--out", help="output folder for recordings and saved screenshots (default STATE/mcp-out)")
    ap.add_argument("--max", type=int, default=2, help="instances at once")
    ap.add_argument("--call-timeout", type=int, default=60, help="seconds a tool call may take before it answers with an error")
    ap.add_argument("--launch-timeout", type=int, default=150, help="the same for launch")
    ap.add_argument("--window", action="store_true", help="let launch enable a Mac window on request (menu bar canvas by default)")
    ap.add_argument("--apksim", help=argparse.SUPPRESS)
    ap.add_argument("--ipasim", help=argparse.SUPPRESS)
    args = ap.parse_args()
    if not args.apps:
        sys.exit("apksim mcp: give at least one --apps FOLDER (APKs are launched only from there)")
    LIMITS.update(call=args.call_timeout, launch=args.launch_timeout)
    srv = Server(args)
    atexit.register(srv.shutdown)
    for s in (signal.SIGTERM, signal.SIGHUP):
        signal.signal(s, lambda *_: sys.exit(0))

    def send(o):
        sys.stdout.write(json.dumps(o, separators=(",", ":"), ensure_ascii=False) + "\n")
        sys.stdout.flush()

    def err(rid, code, msg, data=None):
        e = {"code": code, "message": msg}
        if data is not None:
            e["data"] = data
        send({"jsonrpc": "2.0", "id": rid, "error": e})

    for raw in sys.stdin:
        raw = raw.strip()
        if not raw:
            continue
        try:
            m = json.loads(raw)
        except ValueError:
            err(None, -32700, "parse error")
            continue
        if not isinstance(m, dict):
            err(None, -32600, "invalid request")
            continue
        rid, method, p = m.get("id"), m.get("method"), m.get("params") or {}
        if "method" not in m or rid is None:
            continue  # a notification (initialized, cancelled) or a response: nothing to answer
        DEADLINE[0] = None
        if not isinstance(p, dict) or not isinstance(p.get("_meta") or {}, dict) or not isinstance(
                p.get("arguments") or {}, dict):
            err(rid, -32602, "params, _meta and arguments must be objects")
            continue
        meta = p.get("_meta") or {}
        ver = meta.get("io.modelcontextprotocol/protocolVersion")
        if ver and ver != MODERN and method != "initialize":
            err(rid, -32022, "Unsupported protocol version", {"supported": [MODERN] + LEGACY, "requested": ver})
            continue
        try:
            if method == "initialize":
                want = p.get("protocolVersion")
                send({"jsonrpc": "2.0", "id": rid, "result": {
                    "protocolVersion": want if want in LEGACY else (LEGACY[0] if want != MODERN else MODERN),
                    "capabilities": {"tools": {"listChanged": False}}, "serverInfo": SERVER_INFO,
                    "instructions": INSTRUCTIONS}})
            elif method == "server/discover":
                send({"jsonrpc": "2.0", "id": rid, "result": {
                    "resultType": "complete", "supportedVersions": [MODERN] + LEGACY, "capabilities": {"tools": {}},
                    "instructions": INSTRUCTIONS, "ttlMs": 3600000, "cacheScope": "public",
                    "_meta": {"io.modelcontextprotocol/serverInfo": SERVER_INFO}}})
            elif method == "ping":
                send({"jsonrpc": "2.0", "id": rid, "result": {}})
            elif method == "tools/list":
                send({"jsonrpc": "2.0", "id": rid, "result": {"resultType": "complete", "tools": tool_list(srv.tools),
                                                              "ttlMs": 3600000, "cacheScope": "public"}})
            elif method == "tools/call":
                name, a = p.get("name"), p.get("arguments") or {}
                fn = getattr(srv, "t_" + str(name), None) if name in {t[0] for t in srv.tools} else None
                if not fn:
                    err(rid, -32602, "unknown tool " + str(name))
                    continue
                DEADLINE[0] = time.time() + LIMITS["launch" if name in ("launch", "restore") else "call"]
                try:
                    r = srv.action(name, a) if name in ACTIONS else fn(a)
                    content = r if isinstance(r, list) else [{"type": "text", "text": r}]
                    send({"jsonrpc": "2.0", "id": rid, "result": {"resultType": "complete", "content": content}})
                except Fail as e:
                    send({"jsonrpc": "2.0", "id": rid, "result": {"resultType": "complete", "isError": True,
                                                                  "content": [{"type": "text", "text": str(e)}]}})
                except Exception as e:  # a bug here must not end the server
                    log("tool %s failed: %r" % (name, e))
                    send({"jsonrpc": "2.0", "id": rid, "result": {"resultType": "complete", "isError": True,
                                                                  "content": [{"type": "text", "text": "internal error: %r" % e}]}})
            else:
                err(rid, -32601, "method not found: %s" % method)
        except Exception as e:
            log("request failed: %r" % e)
            err(rid, -32603, "internal error")


INSTRUCTIONS = ("Drives Android (.apk) and iOS (.ipa/.app/.app.zip on macOS from a source checkout) apps. launch an app, then tap/type/key/swipe: each action answers with the "
                "nodes that changed (+ added, - removed, ~ changed; e3 refs stay the same while a node is on screen), so "
                "call state (nodes and screenshot on ART/iOS) only when you need the whole screen, nodes for the full list. record save keeps a .apkrec for replay. "
                "Use until to wait for a selector, read for matching nodes, and steps for a sequence of inputs. "
                "Sign-ins are the owner's: never ask for or type passwords.")

if __name__ == "__main__":
    main()
