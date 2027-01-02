#!/usr/bin/env python3
"""Explores an APK's screens breadth-first over the control channel and maps them (docs/crawl.md).

Usage: crawl.py APK --out DIR [--base APK2] [--start URL]... [--max-screens N] [--max-seconds S] [--max-depth N]
                [--skip-text REGEX]... [--tap-unlabeled] [--fill TEXT] [--autofill] [--matrix AXIS=V,V]... [--matrix-file SPEC.json]
                [-j N] [--setting NS:KEY=VALUE]... [--sdcard-file PATH=text:TEXT]... [--standby] [--keep-data] [--keep-app-state] [--data-ignore PATTERN]...
                [--base-option "APKSIM OPTIONS"] [--sweep LIST ...] [--seed RUN (--only ID,... | --only-file PATH)]
                [--events] [--screen-titles] [--freeze-network] [--deterministic] [-- APKSIM_OPTION...]

Starts N headless instances (`apksim --headless --snapshot`, as scripts/snapshot.py does) and walks the app level by
level: each screen reached is replayed from a fresh start, every control on it is tried in turn, and where it leads
is a screen (activity + structural hash of `nodes tree`, see docs/crawl.md for what that does and does not tell
apart) or a crash or the end of the app. Then every screen is captured in every combination of the matrix
(device, appearance, locale, fontscale: snapshot.py's axes). With --base the other build is walked the same way and
the two are compared: screens new, gone and changed, with a difference image.

Writes OUT/report.html (the app map: every screen and what leads to it, docs/app-map.md), OUT/crawl.json (graph, paths, captures, findings),
OUT/screens/ (captures) and OUT/logs/. Exit status: 0 when the walk finished, 1 when it found crashes (or, with --base,
differences), 2 for bad arguments or an instance that never started, 143 when stopped (SIGTERM or SIGINT: the walk so
far is written, `"stopped": true`, its instances killed). crawl.json's `unexplored` lists the screens found and not
explored (or explored in part) and `cut_by` what cut the walk short (max-seconds, max-screens, max-depth, stopped):
`--seed OUT --only-file IDS` with those ids goes on from there.

--seed RUN with --only ID,... starts from an earlier walk's crawl.json and walks only the named screens again (and any
new screen they lead to); the rest is carried over with its captures (docs/crawl.md "Seeded walks"). --events adds a
line of JSON per finished screen and level on stdout.
"""
import xml.etree.ElementTree as ET
import argparse, collections, concurrent.futures, difflib, hashlib, itertools, json, os, re, shlex, shutil, signal, subprocess, sys
import fnmatch, sqlite3, stat, struct, tempfile, threading, time, urllib.parse

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import appmap  # noqa: E402  (scripts/appmap.py: report.html)
import snapshot  # noqa: E402  (scripts/snapshot.py: instances, matrix axes, captures)

ROOT = snapshot.ROOT
AXES = snapshot.AXES
DEFAULT_COMBO = dict(snapshot.DEFAULTS)
CLOCK = "2026-01-01T09:41:00Z"
# Labels the crawler will not tap (case-insensitive, searched in the control's own text/description and in the
# text inside it): a walk must not delete, buy, send or sign out of anything.
DEFAULT_SKIP = (r"\b(delete|remove|erase|clear( all| data| history)?|reset|sign[ -]?out|log[ -]?out|logout|"
                r"purchase|buy|pay|checkout|order|subscribe|unsubscribe|send|submit|post|publish|share|"
                r"uninstall|deactivate|close account|cancel (subscription|order)|confirm|transfer|withdraw|donate)\b")
SETTLE = "settle 1500 100"
# --autofill: how long a launch may take to fill the saved sign-in and press its button once its form shows (Autofill
# waits for the form to sit still 1.5 s, checks the values stuck, then presses).
AUTOFILL_WAIT_S = 20
# --autofill: how long after a launch (after a restart) a password form may take to show before the sign-in is disarmed,
# how long the screen after it must show no password field to count as signed in, and how long one that never settles.
AUTOFILL_FORM_S = 3.0
AUTOFILL_FORM_RESTART_S = 0.5
AUTOFILL_CLEAR_S = 1.0
AUTOFILL_UNSETTLED_S = 5.0
SETTLE_FAST = "settle 1500 80 1000 tree 80"
# A replay step or screen that is not there yet (data from the network, a list that fills in late): wait this long, then
# settle for longer, before trying again (Instance.wait_longer).
SETTLE_LONG = "settle 6000 300"
SETTLE_LONG_FAST = "settle 6000 180 1000 tree 180"
PATIENCE_S = 1.5
# Activity restarts reuse the app process. Bound accumulated state in long isolated walks.
MAX_WARM_RESTARTS = 64
WAYPOINT_SETTLE = "settle 800 60"
WAYPOINT_SETTLE_FAST = "settle 800 40 1000 tree 50"
# A real-time `drag` (when `fast-drag` is not used: --base, --sweep, or an older host) sends one move per loop turn
# (~60 turns for a 300 ms drag plus its zero-fling hold), which can exceed 1.5 s on a busy software-rendered runner.
# Give it SETTLE_LONG's budget; a drag slower than that is waited for all the same (Instance.settle_drag).
SCROLL_SETTLE = "settle 6000 100 1000 tree 100"
SCROLL_SETTLE_FAST = "settle 6000 40 1000 tree 40"
DRAG_MAX_S = 60  # a drag still under way after this long is given up
FAST_SETTLES = {
    SETTLE: SETTLE_FAST,
    SETTLE_LONG: SETTLE_LONG_FAST,
    WAYPOINT_SETTLE: WAYPOINT_SETTLE_FAST,
    SCROLL_SETTLE: SCROLL_SETTLE_FAST,
}
DISMISS_LABELS = frozenset({"back", "navigate up", "close", "cancel", "not now", "dismiss"})
LAUNCH_CONFIG_FLAGS = frozenset({"--device", "--dark", "--appearance", "--locale", "--font-scale", "--activity"})
TIME_RE = re.compile(r"\b\d{1,2}:\d{2}\b")
PSEUDO = ("EXIT", "CRASH", "SKIPPED", "FAILED")  # where an edge leads when it does not lead to a screen
# A structure the walk has not seen is read again this much later before it becomes a screen (Explorer.hold): a row can
# become a control, or a placeholder a list, after two reads --stable-ms apart agree.
HOLD_S = 0.4
ARRIVE_MISSES = 3  # replays in a row that miss a screen before its other controls are given up (each is a launch)


def fail(msg, code=2):
    print(f"crawl: {msg}", file=sys.stderr)
    sys.exit(code)


def log(msg):
    print(msg, flush=True)


# ----------------------------------------------------------------------------------------------------------- tree

class Rec:
    __slots__ = ("depth", "cls", "rid", "flags", "box", "text", "desc", "hint")

    def __init__(self, depth, cls, rid, flags, box, text, desc, hint):
        self.depth, self.cls, self.rid, self.flags, self.box = depth, cls, rid, flags, box
        self.text, self.desc, self.hint = text, desc, hint

    @property
    def label(self):
        return self.text or self.desc

    def centre(self):
        l, t, r, b = self.box
        return (l + r) // 2, (t + b) // 2


def parse_tree(reply):
    """The records of `nodes tree` (Nodes.tree): depth, class, id, flags, bounds, text, description, hint."""
    recs = []
    for part in reply.split("\x1e"):
        f = part.strip("\n").split("\t")
        if len(f) < 5 or not f[0].strip().isdigit():
            continue
        f += [""] * (8 - len(f))
        try:
            box = tuple(int(x) for x in f[4].split(","))
        except ValueError:
            continue
        if len(box) == 4:
            # Focus and selection are transient. Keep them out of screen_sig's warm-return comparison.
            flags = f[3].replace("F", "").replace("S", "")
            recs.append(Rec(int(f[0]), f[1], f[2], flags, box, f[5], f[6], f[7]))
    return recs


STRUCT_FLAGS = "clekps"


def build(recs):
    """Children by index: kids[i] are the visible records directly under record i; kids[-1] the roots."""
    kids = {-1: []}
    stack = []
    hidden = None  # depth of an invisible record whose subtree is skipped
    for i, r in enumerate(recs):
        if hidden is not None:
            if r.depth > hidden:
                continue
            hidden = None
        if "v" not in r.flags:
            hidden = r.depth
            continue
        while stack and recs[stack[-1]].depth >= r.depth:
            stack.pop()
        kids.setdefault(i, [])
        kids[stack[-1] if stack else -1].append(i)
        stack.append(i)
    return kids


def screen_size(recs):
    w = max([r.box[2] for r in recs if r.depth == 0] or [1])
    h = max([r.box[3] for r in recs if r.depth == 0] or [1])
    return max(w, 1), max(h, 1)


# How a screen's id is made (canon), written to crawl.json as "screen_ids". 1: every record placed by its own centre.
# 2: a text with nothing under it, not a control, is placed where its parent is, so a label whose text is longer ("Massachusetts,
# United States" against "Florida, United States") does not move into the next third and make another screen.
# 3: windows over the screen that hold no control and take no input from it (own_windows) are left out: a tab's name in a
# popup that fades after a second made two screens of one.
# A seeded walk makes ids the way its seed did (load_seed), so it is compared with the seed's screens.
SCREEN_IDS = 3


def own_windows(recs, always=False):
    """[recs] without the passive windows over the screen: `nodes tree` lists a window's records bottom to top and leaves
    out what a modal one covers, so a window above another that is still listed took nothing from it, and one without a
    control offers nothing either (a tooltip, a label that fades). The bottom window always stays. With older screen ids
    nothing is left out, unless [always]."""
    if SCREEN_IDS < 3 and not always:
        return recs
    roots = [i for i, r in enumerate(recs) if r.depth == 0]
    if len(roots) < 2:
        return recs
    out = list(recs[:roots[1]])
    for a, b in zip(roots[1:], roots[2:] + [len(recs)]):
        if any("v" in r.flags and any(c in r.flags for c in STRUCT_FLAGS) for r in recs[a:b]):
            out += recs[a:b]
    return out


def popup_texts(recs):
    """What the passive windows over the screen (own_windows) say: one that a tap brought up shows that it was taken."""
    own = {id(r) for r in own_windows(recs)}
    return {r.text or r.desc for r in recs if id(r) not in own and (r.text or r.desc)}


def canon(recs, kids, i, w, h, scrolling, at=None):
    """A record's structure as a string: class, id, the flags that say what it is for (not its state), where it sits
    coarsely (a third of the width; top, middle or bottom of the height, not inside a scroller, whose content moves),
    and its children, with runs of identical consecutive siblings (the rows of a list) written once. [at] is the
    parent's place, which a text with no children that is not a control takes (SCREEN_IDS 2): its box follows its
    text's length, where a control's place is part of the layout."""
    r = recs[i]
    if SCREEN_IDS >= 2 and at is not None and r.text and not kids.get(i) and not any(c in r.flags for c in "cle"):
        col, cy = at
    else:
        cx, cy = r.centre()
        col = min(2, max(0, cx * 3 // w))
    row = "-" if scrolling else ("T" if cy < h * 0.15 else "B" if cy > h * 0.85 else "M")
    flags = "".join(c for c in STRUCT_FLAGS if c in r.flags)
    inner = scrolling or "s" in r.flags
    parts = []
    for k in kids.get(i, []):
        s = canon(recs, kids, k, w, h, inner, (col, cy))
        if parts and parts[-1][0] == s:
            parts[-1][1] += 1
        else:
            parts.append([s, 1])
    body = ",".join(s + ("*" if n > 1 else "") for s, n in parts)
    return f"{r.cls.rsplit('.', 1)[-1]}:{r.rid}:{flags}:{col}{row}({body})"


# --screen-titles: the screen's title (title_of) is part of its identity, so screens built from one layout but named
# differently (a detail screen per item) are told apart. Off by default: text is not structure (docs/crawl.md).
TITLES_ARE_IDENTITY = False


def structure(activity, recs):
    recs = own_windows(recs)
    kids = build(recs)
    w, h = screen_size(recs)
    c = "|".join(canon(recs, kids, i, w, h, False) for i in kids[-1])
    if TITLES_ARE_IDENTITY:
        c += "#title=" + title_of(recs)
    digest = hashlib.sha1((activity + "#" + c).encode()).hexdigest()[:8]
    return f"{activity.rsplit('.', 1)[-1]}-{digest}", len(recs)


def screen_sig(recs):
    """Visible text and interactive-control state of a screen, used to confirm an in-place return or warm restart left
    the UI unchanged. Clock/timer strings (HH:MM) are stripped so live timers do not force cold relaunches."""
    recs = own_windows(recs)
    texts = tuple(TIME_RE.sub("", r.text) for r in recs if "v" in r.flags and r.text)
    controls = tuple((r.cls, r.rid, r.flags, r.box, TIME_RE.sub("", r.text), TIME_RE.sub("", r.desc)) for r in recs
                     if "v" in r.flags and any(c in r.flags for c in "ckedK"))
    return (texts, controls)


def dismiss_cmd(recs, skip_re):
    """A single visible Back/Close/Cancel/Not-now control on [recs] that can return to the previous screen, or None."""
    acts = candidates(recs, skip_re, False)
    for a in acts:
        if a["kind"] == "control" and not a["skipped"] and a["label"].strip().lower() in DISMISS_LABELS:
            return a["cmd"]
    return None


# --------------------------------------------------------------------------------------------------- instances

class ReplayFailed(Exception):
    pass


# Files in a data slot that no screen shows, left out of Instance.data_state (paths relative to the slot).
BOOKKEEPING = re.compile(r"(^|/)(cache|code_cache)/|^files/profileInstalled$|^no_backup/androidx\.work\.workdb|-shm$|"
                         r"(^|/)\.lock$")

# Tables a SQLite database keeps for its framework, not for a screen (Room's bookkeeping, SQLite's own).
SQLITE_BOOKKEEPING = {"room_master_table", "android_metadata", "sqlite_sequence", "room_table_modification_log"}


_MISSING = object()
_CONFLICT = object()


def shared_prefs(path):
    """A SharedPreferences file's values, {name: (type, value)}, or None when it is not one (or cannot be read)."""
    try:
        root = ET.parse(path).getroot()
    except (ET.ParseError, OSError):
        return None
    if root.tag != "map":
        return None
    out = {}
    for e in root:
        v = e.get("value")
        if v is None:
            v = tuple(sorted(c.text or "" for c in e)) if e.tag == "set" else (e.text or "")
        out[e.get("name")] = (e.tag, v)
    return out


_SQLITE_CACHE = {}
_SQLITE_BASE_CACHE = {}
_SQLITE_LOCK = threading.Lock()
_NOT_SQLITE = object()


def _stat_key(path):
    try:
        st = os.stat(path)
        return (st.st_dev, st.st_ino, st.st_size, st.st_mtime_ns, st.st_ctime_ns)
    except FileNotFoundError:
        return None


def _sqlite_generation(path):
    """A stable path key, or None on stat errors or signs of a pending rollback transaction."""
    try:
        main = _stat_key(path)
        if main is None:
            return None
        wal = _stat_key(path + "-wal")
        journal = _stat_key(path + "-journal")
        if journal is not None:
            if wal is not None:
                return None
            # TRUNCATE leaves an empty file. PERSIST zeroes the whole 28-byte header. A writer can
            # leave the first 12 bytes zero while filling in the rest, so checking magic alone is unsafe.
            size = journal[2]
            if size:
                with open(path + "-journal", "rb") as f:
                    if size < 512 or f.read(28) != bytes(28):
                        return None
        return main, wal, journal
    except OSError:
        pass
    return None


def _sqlite_wal_pages(wal_path, page_size):
    """Set of modified DB page numbers present in active frames of [wal_path], or None if unreadable/incompatible.
    Seeks directly to each 16-byte frame header so multi-MB WALs (e.g. cached blobs) are inspected with ~KB of I/O."""
    try:
        with open(wal_path, "rb") as f:
            hdr = f.read(32)
            if not hdr:
                return set()
            if len(hdr) < 32:
                return None
            magic, _fmt, ps, _chk, salt1, salt2 = struct.unpack(">6I", hdr[:24])
            if magic not in (0x377F0682, 0x377F0683) or ps != page_size:
                return None
            f.seek(0, os.SEEK_END)
            end = f.tell()
            stride = 24 + ps
            pages = set()
            off = 32
            while off + stride <= end:
                f.seek(off)
                fh = f.read(16)
                if len(fh) < 16:
                    return None
                pgno, _db_sz, fs1, fs2 = struct.unpack(">4I", fh)
                if fs1 != salt1 or fs2 != salt2:
                    break
                pages.add(pgno)
                off += stride
            return pages
    except OSError:
        return None


def _sqlite_btree_pages(buf, ps, root):
    """All B-tree pages (interior + leaf) belonging to the table rooted at [root] in main DB [buf], or None."""
    pages = set()
    stack = [root]
    buf_len = len(buf)
    while stack:
        p = stack.pop()
        if p in pages or p < 1:
            continue
        off = (p - 1) * ps
        if off + ps > buf_len:
            return None
        pages.add(p)
        hdr_off = off + (100 if p == 1 else 0)
        ptype = buf[hdr_off]
        if ptype == 0x05 or ptype == 0x02:
            ncells = struct.unpack(">H", buf[hdr_off + 3:hdr_off + 5])[0]
            right = struct.unpack(">I", buf[hdr_off + 8:hdr_off + 12])[0]
            stack.append(right)
            ptrs_off = hdr_off + 12
            if ptrs_off + 2 * ncells > off + ps:
                return None
            for i in range(ncells):
                cell_off = off + struct.unpack(">H", buf[ptrs_off + 2 * i:ptrs_off + 2 * i + 2])[0]
                if cell_off + 4 > off + ps:
                    return None
                stack.append(struct.unpack(">I", buf[cell_off:cell_off + 4])[0])
        elif ptype != 0x0D and ptype != 0x0A:
            return None
    return pages


def _sqlite_hash_table(con, t):
    """Order-independent hash of all rows in table [t]."""
    s1 = s2 = cnt = 0
    for row in con.execute('select * from "%s"' % t.replace('"', '""')):
        h = hash(row)
        s1 = (s1 + h) & 0xFFFFFFFFFFFFFFFF
        s2 ^= h
        cnt += 1
    return (cnt, s1, s2)


def _sqlite_dirty_tables(page_to_table, wal_pages):
    """None means an unknown owner, for example a write to a BLOB overflow page alone."""
    if not wal_pages <= page_to_table.keys():
        return None
    return {page_to_table[p] for p in wal_pages} - {None}


def _sqlite_build_base(path, ps, wal_pages, roots, out):
    """Map main DB B-tree pages to tables. Hashes read through the WAL need rechecking even after it disappears."""
    try:
        with open(path, "rb") as f:
            buf = f.read()
    except OSError:
        return None
    page_to_table = {}
    always_scan = set()
    for kind, name, owner, rp in roots:
        # An index write invalidates its table too. Keep known bookkeeping pages (sqlite_sequence,
        # Room, etc.) distinct from pages we could not place, including overflow pages.
        table = name if kind == "table" else owner
        if table not in out and table not in SQLITE_BOOKKEEPING and not table.startswith("sqlite_"):
            return None
        pgs = _sqlite_btree_pages(buf, ps, rp) if rp and rp > 0 else None
        if pgs is None:
            if table in out:
                always_scan.add(table)
            continue
        for p in pgs:
            if p in page_to_table:
                return None  # conflicting trees
            page_to_table[p] = table if table in out else None
    dirty = _sqlite_dirty_tables(page_to_table, wal_pages)
    if dirty is None:
        return None
    return (dict(out), page_to_table, frozenset(always_scan | dirty))


def _sqlite_main(path):
    """A checkpoint or another worker's copy can differ only on the last page. Identify the whole file."""
    with open(path, "rb") as f:
        hdr = f.read(100)
        if len(hdr) < 100 or hdr[:16] != b"SQLite format 3\0":
            return None
        ps = struct.unpack(">H", hdr[16:18])[0]
        digest = hashlib.sha256(hdr)
        for chunk in iter(lambda: f.read(256 * 1024), b""):
            digest.update(chunk)
        return (65536 if ps == 1 else ps, digest.digest())


def _sqlite_cache_path(path, key, out, main):
    """Called under _SQLITE_LOCK."""
    if len(_SQLITE_CACHE) > 256:
        _SQLITE_CACHE.clear()
    _SQLITE_CACHE[path] = (key, out, main)


def sqlite_tables(path):
    """Reuse a stable path's hashes, or re-scan just the tables touched by a WAL on a known main file."""
    key = _sqlite_generation(path)
    if key is None:
        out = sqlite_tables_read(path)
        return None if out is _NOT_SQLITE else out
    main_st, wal_st, journal_st = key
    with _SQLITE_LOCK:
        hit = _SQLITE_CACHE.get(path)
    if hit and hit[0] == key:
        return hit[1]
    if journal_st is not None:
        # A leftover journal permits path reuse only. Never read or publish a shared base here.
        out = sqlite_tables_read(path)
        if out is None or out is _NOT_SQLITE:
            return None
        if _sqlite_generation(path) == key:
            with _SQLITE_LOCK:
                _sqlite_cache_path(path, key, out, None)
            return out
        out = sqlite_tables_read(path)
        return None if out is _NOT_SQLITE else out
    # Keep the digest across WAL-only changes at this path.
    try:
        main = hit[2] if hit and hit[2] and hit[0][0] == main_st else _sqlite_main(path)
    except OSError:
        return None
    if main is None:
        if _sqlite_generation(path) == key:
            with _SQLITE_LOCK:
                _SQLITE_CACHE[path] = (key, None, None)
        return None

    ps, base_key = main
    wal_pages = _sqlite_wal_pages(path + "-wal", ps) if wal_st is not None else set()
    base = out = new_base = None
    if ps >= 512 and wal_pages is not None and 1 not in wal_pages:
        with _SQLITE_LOCK:
            base = _SQLITE_BASE_CACHE.get(base_key)
        if base is not None:
            base_hashes, page_to_table, always_scan = base
            dirty = _sqlite_dirty_tables(page_to_table, wal_pages)
            if dirty is not None:
                dirty.update(always_scan)
                out = dict(base_hashes)
                if dirty:
                    try:
                        con = sqlite3.connect("file:" + urllib.parse.quote(path) + "?mode=ro", uri=True, timeout=2)
                        try:
                            con.text_factory = bytes
                            for t in sorted(dirty):
                                out[t] = _sqlite_hash_table(con, t)
                        finally:
                            con.close()
                    except sqlite3.Error:
                        out = None
    else:
        wal_pages = None
    if out is None:
        out, roots = sqlite_tables_read(path, with_roots=True)
        if out is None or out is _NOT_SQLITE:
            return None
        if base is None and wal_pages is not None:
            new_base = _sqlite_build_base(path, ps, wal_pages, roots, out)
    # The digest, SQL reads and page map must all describe the same files. Never publish a mixed
    # result, even under a key for a different clone. Let SQLite read the current state instead.
    if _sqlite_generation(path) != key:
        out = sqlite_tables_read(path)
        return None if out is _NOT_SQLITE else out
    with _SQLITE_LOCK:
        if new_base is not None:
            if len(_SQLITE_BASE_CACHE) > 64:
                _SQLITE_BASE_CACHE.clear()
            _SQLITE_BASE_CACHE[base_key] = new_base
        _sqlite_cache_path(path, key, out, main)
    return out


def sqlite_tables_read(path, with_roots=False):
    """A SQLite database's content, {table: hash of its rows}, read through a read-only connection (which reads the -wal
    beside it too), _NOT_SQLITE when it is not a database, or None when a database cannot be opened (then
    Instance.data_state uses size and date and keeps its -wal/-journal). A write-ahead log changes with any write, a
    checkpoint or Room's invalidation tracker included; only the rows say whether a screen would show something else."""
    try:
        with open(path, "rb") as f:
            if f.read(16) != b"SQLite format 3\0":
                return (_NOT_SQLITE, None) if with_roots else _NOT_SQLITE
    except OSError:
        return (None, None) if with_roots else None
    try:
        con = sqlite3.connect("file:" + urllib.parse.quote(path) + "?mode=ro", uri=True, timeout=2)
    except sqlite3.Error:
        return (None, None) if with_roots else None
    try:
        out = {}
        roots = con.execute("select type, name, tbl_name, rootpage from sqlite_master "
                            "where type in ('table', 'index') order by name").fetchall()
        # SQLite does not enforce UTF-8 in TEXT columns; reading them as bytes avoids OperationalError on raw bytes.
        con.text_factory = bytes
        for kind, t, _owner, _rp in roots:
            if kind != "table" or t in SQLITE_BOOKKEEPING or t.startswith("sqlite_"):
                continue
            out[t] = _sqlite_hash_table(con, t)
        return (out, roots) if with_roots else out
    except sqlite3.Error:
        return (None, None) if with_roots else None
    finally:
        con.close()


def data_ignored(patterns, rel, key=None):
    """Whether --data-ignore PATTERN names the file `rel` (fnmatch) as a whole, or with a key `rel#key` (a
    SharedPreferences key or a database table)."""
    for pat in patterns:
        f, _, k = pat.partition("#")
        if not fnmatch.fnmatchcase(rel, f):
            continue
        if not k if key is None else (not k or fnmatch.fnmatchcase(key, k)):
            return True
    return False


EVENT_LOCK = threading.Lock()


class Gone(Exception):
    """The instance ended: [crash] says how."""

    def __init__(self, crash):
        super().__init__(crash.get("detail", "the instance ended"))
        self.crash = crash


class Instance(snapshot.Worker):
    """A headless instance and what a walk does with it: replaying paths, reading the screen, capturing."""
    fresh_at_root = False
    last_settled = True
    parked = None
    warm_restarts = 0
    moving = True           # the last wait did not see the screen come to rest: a tap may have been lost on it
    layered = False         # it came from another screen of its activity, which may still be fading out over it
    force_fresh = False     # the next replay starts from launch data, whatever changed_files says
    signin_checked = False  # --autofill: this start's sign-in has been seen through
    no_signin = False       # --autofill: this start must not sign in (the sweep's offline case)

    def __init__(self, i, ctx):
        super().__init__(i, [dict(DEFAULT_COMBO)], ctx)
        self.stage = os.path.join(ctx["stage"], str(i))
        os.makedirs(self.stage, exist_ok=True)
        self.generation = 0
        self.slot_gen = None
        self.applied = {a: None for a in AXES}  # unknown: a launch option may have set any of them
        self.fresh_at_root = False
        self.last_settled = True
        self.crashes = ctx["crashes"]
        self.slot = None      # the data slot's folders (the slot and its .device), read from the launch's log
        self.baseline = None  # what they held once this launch's app had started (see reach)

    def launch(self):
        if STOPPING.is_set():  # the walk is being stopped: no instance is started again, no copy made again
            raise Gone({"detail": "the walk was stopped"})
        next_gen = self.generation + 1
        if self.ctx.get("restore"):
            # --keep-data: this instance's copy of the prepared slot, made again from it (the data the app had at launch).
            if self.proc is not None and self.proc.poll() is None:
                self.quit()
            try:
                self.own_options = self.ctx["restore"](self.i, next_gen)
            except TypeError:
                self.own_options = self.ctx["restore"](self.i)
            self.slot_gen = next_gen
        if NET is not None:
            # --freeze-network: answered from the walk's recording (as it is now), what it lacks fetched and kept. The
            # last launch must have ended (and written what it fetched) before that is merged.
            if self.proc is not None and self.proc.poll() is None:
                self.quit()
            kept = list(self.own_options) if self.ctx.get("restore") else []
            self.own_options = kept + NET.options(f"{self.ctx['name']}-{self.i}")
        self.generation = next_gen
        self.warm_restarts = 0
        self.slot = self.baseline = None
        self.log = os.path.join(self.ctx["out"], "logs", f"{self.ctx['name']}-instance-{self.i}.{self.generation}.log")
        self.proc = self.file = self.sock = None
        has_override = any(o in LAUNCH_CONFIG_FLAGS for o in self.ctx["apksim"])
        self.applied = {a: None for a in AXES} if has_override else dict(DEFAULT_COMBO)
        self.fresh_at_root = not has_override
        self.last_settled = True
        self.parked = None
        self.signin_checked = False
        self.start()

    def ensure(self):
        if self.file is None or self.proc is None or self.proc.poll() is not None:
            self.close()
            self.launch()

    def say(self, cmd):
        """Sends a command; an instance that ends meanwhile raises Gone with what the log says."""
        if not cmd.startswith(("ui-", "activity", "nodes", "permission", "pick ", "shot ", "stats", "ping", "deps", "autofill",
                               "network failures")):
            self._cached_data_state = None
        try:
            return self.send(cmd)
        except (snapshot.Closed, OSError, ValueError):
            raise Gone(self.ended(cmd))

    def ended(self, cmd):
        try:
            self.proc.wait(timeout=15)
        except subprocess.TimeoutExpired:
            self.proc.kill()
        self.close()
        try:
            with open(self.log, errors="replace") as f:
                text = f.read()
        except OSError:
            text = ""
        code = self.proc.returncode
        m = re.findall(r"\[apksim\] exit (\d+): ([^\n]*)", text)
        crash = {"exit": code, "after": cmd}
        if "FATAL EXCEPTION" in text:
            i = text.index("FATAL EXCEPTION")
            lines = text[max(0, text.rfind("\n", 0, i)):].splitlines()
            crash.update(kind="crash", detail="FATAL EXCEPTION " + "\n".join(lines[1:12]).strip()[:1500])
        elif m:
            crash.update(kind="exit", detail=m[-1][1])
        else:
            crash.update(kind="died", detail=f"the instance ended with status {code}")
        crash["log"] = os.path.relpath(self.log, self.ctx["out"])
        return crash

    def expect_ok(self, cmd):
        if self.ctx.get("explore_fast") and cmd.startswith("drag ") and getattr(self, "_has_fast_drag", True):
            reply = self.say("fast-" + cmd)
            if reply.startswith("unknown"):
                self._has_fast_drag = False
                reply = self.say(cmd)
        else:
            reply = self.say(cmd)
        if reply.startswith("error: app crashed"):  # the command ran app code that threw: the process is ending
            raise Gone(self.ended(cmd))
        if reply.startswith(snapshot.FAILED_REPLIES):
            raise ReplayFailed(f"{cmd!r}: {reply}")
        return reply

    def settle(self, cmd=SETTLE, full=False):
        """Waits for the screen to be still; a screen that animates for ever is read as it is. [full]: until nothing is
        drawn any more, where a fast walk is content with a tree that stopped changing."""
        if self.ctx.get("explore_fast") and not full:
            cmd = FAST_SETTLES.get(cmd, cmd)
        reply = self.settle_reply = self.say(cmd)
        ok = not reply.startswith("error")
        self.last_settled = ok
        self.moving = not ok
        if full:
            self.layered = False
        return ok

    def settle_drag(self):
        """Waits for a real-time `drag` to end and the screen to be still. A settle that gives up while the finger is still
        down ("input queued") says nothing about where the list stops, and what shows then is a structure of its own
        (rows cut elsewhere). Taken for this screen scrolled, the place where every later replay of the same drag ends
        is a structure nobody knows: a new screen in one walk and none in the other (#1593)."""
        deadline = time.monotonic() + DRAG_MAX_S
        while not self.settle(SCROLL_SETTLE) and "input queued" in self.settle_reply:
            if time.monotonic() >= deadline:
                raise ReplayFailed(f"a drag had not ended after {DRAG_MAX_S} s")
        return self.last_settled

    def settle_step(self, step, explore_fast):
        """The wait after a scroll or a fill on the way to a control. `fast-drag` is answered once it is done."""
        if not step.startswith("drag "):
            self.settle(SETTLE)
        elif not (explore_fast and getattr(self, "_has_fast_drag", True)):
            self.settle_drag()

    def uncover(self):
        """Waits until nothing is drawn any more when the screen was reached from another of its activity (layered): the tab
        or sheet it came from can still be fading out over it, gone from the tree and taking the taps and drags."""
        if self.layered:
            self.settle(SETTLE, full=True)

    @staticmethod
    def same_view(a, b):
        """Whether two observations show the same screen in the same state."""
        return a is not None and b is not None and a["activity"] == b["activity"] and a["id"] == b["id"] and \
            screen_sig(a["recs"]) == screen_sig(b["recs"])

    def look(self):
        """The screen in one read, as observe gives it."""
        act, recs = self.read_ui()
        if act == "none":
            return {"id": "EXIT", "activity": "none", "nodes": 0, "recs": []}
        sid, n = structure(act, recs)
        return {"id": sid, "activity": act, "nodes": n, "recs": recs}

    def ignored(self, cmd, before, after):
        """Whether the tap [cmd] was lost: sent while the screen may still have been moving, and nothing has changed. A
        list drops clicks on rows it is still animating in, though they are all there to read."""
        return cmd.startswith("tap") and self.same_view(before, after) and \
            not popup_texts(after["recs"]) - popup_texts(before["recs"])

    def tap_again(self, step, before, other=None):
        """The tap [step] once more, if nothing has changed since [before] now that the screen is at rest: an answer that
        came meanwhile must not get the tap meant for the screen before it. Whether it was sent."""
        self.settle(SETTLE, full=True)
        if not self.ignored(step, before, self.look()):
            return False
        self.step(step, other, settle_cmd=None)
        with self.ctx["lock"]:
            self.ctx["taps_repeated"] = self.ctx.get("taps_repeated", 0) + 1
        return True

    def wait_longer(self):
        """More time for what a replay expects and does not find yet: a label that comes with the network's answer, a
        screen still loading. A real wait first, as `settle` does not wait for a request or a coroutine's delay()."""
        patience = self.ctx.get("patience_s", PATIENCE_S)
        if self.ctx.get("explore_fast"):
            time.sleep(min(patience, 0.4))
            self.settle(SETTLE_LONG)
        else:
            time.sleep(patience)
            self.say(SETTLE_LONG)

    def step(self, cmd, alt=None, settle_cmd=SETTLE):
        """One replay step, tried again after wait_longer when it fails (a reply that failed did nothing), then as [alt]
        (the same tap by its coordinates, for a label that live data changed) when given."""
        try:
            self.expect_ok(cmd)
        except ReplayFailed:
            self.wait_longer()
            try:
                self.expect_ok(cmd)
            except ReplayFailed:
                if not alt or alt == cmd:
                    raise
                self.tap_checked(alt)
        if settle_cmd:
            self.settle(settle_cmd)

    def tap_checked(self, cmd):
        """A tap by coordinates standing in for a label that is gone: only on a control there now that the skip list
        allows (a layout that moved must not put a Delete or Sign out under the old point)."""
        m = re.fullmatch(r"tap (-?\d+) (-?\d+)", cmd)
        if m:
            x, y = int(m[1]), int(m[2])
            here = [a for a in candidates(parse_tree(self.say("nodes tree")), self.ctx["skip_re"], True)
                    if a["kind"] == "control" and a["box"][0] <= x < a["box"][2] and a["box"][1] <= y < a["box"][3]]
            if not here:
                raise ReplayFailed(f"{cmd!r}: no control there now")
            inner = min(here, key=lambda a: (a["box"][2] - a["box"][0]) * (a["box"][3] - a["box"][1]))
            if inner["skipped"]:
                raise ReplayFailed(f"{cmd!r}: the control there now is {inner['label']!r} ({inner['skipped']})")
        return self.expect_ok(cmd)

    # --- reading
    def net_failures(self):
        """The app's failed requests since its launch (`network failures`: connects, lookups, replay misses, a tapped
        5xx): (count, the last few as one line), or None on an apksim without the command."""
        if not getattr(self, "_has_net_failures", True):
            return None
        reply = self.say("network failures")
        m = re.fullmatch(r"(\d+) failed(?:: (.*))?", reply, re.S)
        if not m:
            self._has_net_failures = False
            return None
        return int(m[1]), (m[2] or "")

    def read_ui(self):
        """Reads (activity, recs) in one round-trip via `ui-tree`, falling back to `activity` + `nodes tree`."""
        if getattr(self, "_has_ui_tree", True):
            reply = self.say("ui-tree fast" if self.ctx.get("explore_fast") else "ui-tree")
            if reply == "none":
                return "none", []
            if "\x1d" in reply:
                act, tree = reply.split("\x1d", 1)
                return act, parse_tree(tree)
            if reply.startswith("unknown"):
                self._has_ui_tree = False
        act = self.say("activity")
        if act == "none":
            return "none", []
        return act, parse_tree(self.say("nodes tree"))

    def observe(self, expected_id=None):
        """The screen as it is: read until two reads in a row agree (a list still composing, a transition ending).
        When [expected_id] is given (confirming arrival at a known screen), a matching first read returns immediately."""
        # A quiet tree during an animation can still be the empty shell of a list.
        # Confirm the controls too before saving a new destination and its tap coordinates.
        discovering = expected_id is None and self.ctx.get("explore_fast")
        prev = None
        for attempt in range(4):
            act, recs = self.read_ui()
            if act == "none":
                return {"id": "EXIT", "activity": "none", "nodes": 0, "recs": []}
            sid, n = structure(act, recs)
            if expected_id is not None and sid == expected_id:
                break
            sample = (sid, screen_sig(recs)) if discovering else sid
            if sample == prev and not (discovering and any("v" in r.flags and r.cls.endswith("ProgressBar") for r in recs)):
                break
            prev = sample
            if attempt < 3:
                # `settle` does not wait for a coroutine's delay() or a posted Runnable: a screen that fills in a
                # moment after it is still is read again until two reads --stable-ms apart agree.
                time.sleep(self.ctx.get("stable_ms", 200) / 1000)
        return {"id": sid, "activity": act, "nodes": n, "recs": recs}

    def wait_waypoint(self, want_id, prev_id=None, timeout=1.5, exact=False):
        """Waits for [want_id] or a stabilized screen change using Host's in-process `wait-tree` (1 round-trip),
        falling back to `ui-tree` polling on older hosts. With [exact], only returns early when [want_id] arrives
        (used when waiting through async startup/splash/biometric transitions to reach the root screen)."""
        self.moving = True
        if getattr(self, "_has_wait_tree", True):
            deadline = time.monotonic() + timeout
            last = None
            for _ in range(10 if exact else 3):
                rem_ms = max(50, int((deadline - time.monotonic()) * 1000))
                reply = self.say(f"wait-tree {rem_ms}")
                if reply.startswith("unknown"):
                    self._has_wait_tree = False
                    break
                if reply == "none":
                    return {"id": "EXIT", "activity": "none", "nodes": 0, "recs": []}
                if "\x1d" in reply:
                    act, body = reply.split("\x1d", 1)
                    recs = parse_tree(body)
                    sid, n = structure(act, recs)
                    last = {"id": sid, "activity": act, "nodes": n, "recs": recs}
                    if sid == want_id or (not exact and sid != prev_id) or time.monotonic() >= deadline:
                        return last
                    continue
                break
            if getattr(self, "_has_wait_tree", True) and last is not None:
                return last
        delays = (0.02, 0.025, 0.035, 0.05, 0.08, 0.12, 0.18, 0.25)
        deadline = time.monotonic() + timeout
        last = None
        seen_other = None
        for d in delays:
            rem = deadline - time.monotonic()
            if rem <= 0:
                break
            time.sleep(min(d, rem))
            act, recs = self.read_ui()
            if act == "none":
                return {"id": "EXIT", "activity": "none", "nodes": 0, "recs": []}
            sid, n = structure(act, recs)
            last = {"id": sid, "activity": act, "nodes": n, "recs": recs}
            if sid == want_id:
                return last
            if not exact and sid != prev_id:
                if sid == seen_other:
                    return last
                seen_other = sid
        return last or self.observe(expected_id=want_id)

    # --- moving
    def configure(self, combo):
        for axis in AXES:
            if fmt(self.applied[axis]) != fmt(combo[axis]):
                self.expect_ok(f"{axis} {fmt(combo[axis])}")
                self.applied[axis] = combo[axis]

    # --- the app's data between replays
    def slot_dirs(self):
        """The data slot this launch took and its device folder (/sdcard, Settings), from the log's `data slot` line."""
        if self.slot is None:
            try:
                with open(self.log, errors="replace") as f:
                    m = re.search(r"^\[apksim\] data slot (.+) pid \d+$", f.read(), re.M)
            except OSError:
                m = None
            if not m:
                if not getattr(self, "warned_slot", False):
                    self.warned_slot = True
                    log(f"instance {self.i}: no `data slot` line in {self.log}: its replays are not checked for data "
                        "the app wrote (as with --keep-app-state)")
                self.slot = []
                return []
            self.slot = [m[1], m[1] + ".device"]
        return self.slot

    def data_state(self, use_cache=False):
        """What the slot holds, {file: state}: a SharedPreferences file as its values ({key: value}), any other as
        (size, mtime), so a write anywhere changes it; a SQLite database as its tables' content ({table: hash}, see
        sqlite_tables: its -wal and -journal are left out, unless it cannot be read: then they are compared like any file). Left out: what no screen reads (BOOKKEEPING): an app's caches,
        AndroidX's profile installer (which writes once some seconds after every start, so each new launch would want
        another), WorkManager's own database, SQLite's shared memory index (-shm, which readers write too), the slot's
        lock."""
        if use_cache:
            cached = getattr(self, "_cached_data_state", None)
            if cached is not None:
                return cached
        out = {}
        ignore = self.ctx.get("data_ignore") or ()
        read_dbs = set()
        for root in self.slot_dirs():
            for d, dirs, files in os.walk(root):
                dirs.sort()
                for n in sorted(files):
                    p = os.path.join(d, n)
                    rel = os.path.relpath(p, root)
                    if BOOKKEEPING.search(rel) or data_ignored(ignore, rel):
                        continue
                    base = rel[:-4] if rel.endswith("-wal") else rel[:-8] if rel.endswith("-journal") else None
                    if base is not None and ((root, base) in read_dbs or data_ignored(ignore, base)):
                        continue    # a database read by its content or ignored: its log says nothing more
                    if rel.startswith("shared_prefs/"):
                        prefs = shared_prefs(p) if n.endswith(".xml") else None
                    else:
                        prefs = sqlite_tables(p)
                        if prefs is not None:
                            read_dbs.add((root, rel))
                    if prefs is not None:
                        if ignore:
                            prefs = {k: v for k, v in prefs.items() if not data_ignored(ignore, rel, k)}
                        out[rel] = prefs
                        continue
                    try:
                        st = os.stat(p)
                    except OSError:
                        continue
                    out[rel] = (st.st_size, st.st_mtime_ns)
        # Kept by the instance, not the slot: runtime grants made since the launch, which outlive `restart`, and a
        # permission request no one answered (the walk never answers one), which `restart` drops.
        if not data_ignored(ignore, "<permission>"):
            out["<permission>"] = self.say("permission")
        self._cached_data_state = out
        return out

    def changed_files(self):
        """What was written since the baseline (see reach): files added, removed or written, and for preferences the
        keys whose value changed (`file#key`). A preference key that appears is a change unless it appeared with that
        value while a path was replayed (learn_defaults): opening a settings screen writes its defaults (a fresh slot
        has none), which every replay through it repeats, while a control tried on a screen (a toggle) is not on a path."""
        if self.baseline is None:
            return []
        before, now = self.baseline, self.data_state(use_cache=True)
        out = []
        with self.ctx["lock"]:
            first_vals = dict(self.ctx.get("first_values") or ())
            nav_vals = dict(self.ctx.get("nav_values") or ())
            startup_writes = {k: len(v) for k, v in (self.ctx.get("startup_writes") or {}).items()}
        for f in sorted(before.keys() | now.keys()):
            a, b = before.get(f), now.get(f)
            if a == b:
                continue
            if isinstance(b, dict) and (a is None or isinstance(a, dict)):
                for k in sorted((a or {}).keys() | b.keys()):
                    if (a or {}).get(k) == b.get(k):
                        continue
                    if k not in (a or {}) and k in b:
                        if first_vals.get((f, k), _MISSING) == b[k]:
                            continue
                    elif k in b:
                        nv = nav_vals.get((f, k))
                        if nv is not None and nv is not _CONFLICT and nv[1] >= 2 and nv[0] == b[k]:
                            continue
                        if startup_writes.get((f, k), 0) >= 3:
                            continue
                    out.append(f"{f}#{k}")
                continue
            out.append(f)
        return out

    def retire(self):
        """Non-blocking discard of a dirty instance onto a background reaper thread so the worker can immediately
        clone a fresh generation slot and grab the next warm standby without waiting ~440 ms for OS VM teardown."""
        proc, gen = self.proc, self.slot_gen
        if self.file is not None and proc is not None and proc.poll() is None:
            try:
                self.file.write("quit fast\n")
                self.file.flush()
            except OSError:
                pass
        self.close()
        self.proc = None
        self.slot_gen = None
        if proc is None:
            return
        cleanup = self.ctx.get("remove_slot")
        i = self.i

        def reap():
            for stop, wait_s in ((None, 2), (proc.terminate, 2), (proc.kill, 5)):
                if stop:
                    try:
                        stop()
                    except OSError:
                        pass
                try:
                    proc.wait(timeout=wait_s)
                    break
                except subprocess.TimeoutExpired:
                    pass
            if cleanup and gen is not None:
                cleanup(i, gen)

        t = threading.Thread(target=reap, daemon=True)
        t.start()
        reapers = self.ctx.get("reapers")
        if reapers is not None:
            with self.ctx["lock"]:
                reapers.append(t)

    def recycle_due(self):
        """Only replace the process between paths when a clean copy can reproduce the launch."""
        return (self.warm_restarts >= MAX_WARM_RESTARTS and self.ctx.get("explore_fast") and
                self.from_launch_data() and NET is None and not self.ctx.get("record_deps") and
                not self.ctx.get("autofill"))

    def fresh_start(self):
        """A running instance whose app has not written to its data since its launch's first replay: this one, or a
        new launch on an emptied slot. A case that sets state on the instance before replaying (`network offline`)
        calls this first and replays with relaunch=False, so the replay cannot replace the instance it set up."""
        self.ensure()
        try:
            changed = self.changed_files() if self.from_launch_data() else []
        except Gone:
            self.close()
            self.launch()
            return
        force, self.force_fresh = self.force_fresh and self.from_launch_data() and not self.fresh_at_root, False
        recycle = self.recycle_due() or force
        if not recycle and changed == ["<permission>"] and self.baseline.get("<permission>") == "waiting: none; granted: none":
            try:
                if self.say("permission reset") == "ok":
                    return
            except Gone:
                self.close()
                self.launch()
                return
        if recycle or changed:
            if NET is None and self.generation > 1 and self.ctx.get("restore") and self.ctx.get("remove_slot"):
                self.retire()
            else:
                try:
                    self.quit(fast=self.generation > 1 and NET is None)
                except TypeError:
                    self.quit()
            self.launch()
            with self.ctx["lock"]:
                self.ctx["relaunches"][0] += 1
                if force:
                    self.ctx["clean_retries"] = self.ctx.get("clean_retries", 0) + 1
                elif recycle:
                    self.ctx["recycles"] = self.ctx.get("recycles", 0) + 1
                for f in changed:
                    self.ctx["relaunch_files"][f] = self.ctx["relaunch_files"].get(f, 0) + 1

    def from_launch_data(self):
        """Whether replays start from the data the app had at its launch: an emptied slot (--fresh) or, with --keep-data,
        a new copy of the prepared one. Not with --keep-app-state."""
        return bool(self.ctx.get("fresh") or self.ctx.get("restore")) and not self.ctx.get("keep_state")

    def pristine(self, state):
        """Whether [state] (data_state) is the data the app had at launch, but for defaults its screens write when first
        opened. Stricter than changed_files, which lets pass what navigation writes each time (a visit counter): good
        enough to replay a path on, not to tell what a control leads to."""
        if state is None or self.baseline is None or not self.from_launch_data():
            return True
        with self.ctx["lock"]:
            first = dict(self.ctx.get("first_values") or ())
        for f in self.baseline.keys() | state.keys():
            a, b = self.baseline.get(f), state.get(f)
            if a == b:
                continue
            if not isinstance(b, dict) or not (a is None or isinstance(a, dict)):
                return False
            for k in (a or {}).keys() | b.keys():
                if (a or {}).get(k) != b.get(k) and (k in (a or {}) or first.get((f, k), _MISSING) != b.get(k)):
                    return False
        return True

    def learn_defaults(self, nav_depth=0):
        """After a clean path's steps (navigation, before any control is tried):
        1. Absent preference keys that appeared since baseline are recorded in first_values.
        2. Existing SQLite tables/keys updated during shallow navigation (nav_depth <= 3) with one consistent value
           across >=2 navigations are recorded in nav_values (any conflicting value marks the key mutable permanently)."""
        if self.baseline is None:
            return
        now = self.data_state(use_cache=True)
        with self.ctx["lock"]:
            nav_values = self.ctx.setdefault("nav_values", {})
            startup_writes = self.ctx.setdefault("startup_writes", {})
            launch_id = (self.i, self.generation)
            for f, b in now.items():
                a = self.baseline.get(f)
                if isinstance(b, dict) and (a is None or isinstance(a, dict)):
                    for k, v in b.items():
                        if k not in (a or {}):
                            self.ctx["first_values"].setdefault((f, k), v)
                        elif nav_depth <= 3 and (a or {}).get(k) != v:
                            if nav_depth <= 2:
                                startup_writes.setdefault((f, k), set()).add(launch_id)
                            prev = nav_values.get((f, k))
                            if prev is None:
                                nav_values[(f, k)] = (v, 1)
                            elif prev is not _CONFLICT:
                                if prev[0] == v:
                                    nav_values[(f, k)] = (v, prev[1] + 1)
                                else:
                                    nav_values[(f, k)] = _CONFLICT

    def reach(self, path, extra=(), relaunch=True, patient=False, alt=None, waypoints=None, explore_fast=False, need_deps=False,
              count_failures=False):
        """Back to a screen: the default configuration, a fresh start (at the path's deep link), the path's steps.
        From the data the app had at its start: a launch whose app has written to its data since is replaced by a
        new one on an emptied slot (--fresh) first, or with --keep-data on a new copy of the prepared slot.
        [patient] gives startup and fast intermediate transitions more time; [alt] is the path's steps with text taps as coordinates,
        each tried when its step fails twice (Explorer.alt_paths). [count_failures]: the app's failed requests are read
        first (failures_base: 0 for a launch made here), so the caller can tell those that failed while it reached."""
        self.parked = None
        gen = getattr(self, "generation", 0)
        self.fresh_start() if relaunch else self.ensure()
        self.failures_base = None
        if count_failures:
            # Every failure since the launch is this reach's when the launch was made for it, or when the instance is
            # still on the screen its launch opened and this reach reads that screen without a `restart` (below): the
            # app's start and the screen's own load came before anything could be read.
            no_restart = self.fresh_at_root and not path.get("start") and not (self.ctx.get("record_deps") and need_deps)
            launched = getattr(self, "generation", 0) != gen or no_restart
            got = None if launched else self.net_failures()
            self.failures_base = 0 if launched else (got[0] if got is not None else None)
        self.configure(DEFAULT_COMBO)
        if self.fresh_at_root and not path.get("start") and not (self.ctx.get("record_deps") and need_deps):
            self.fresh_at_root = False
            self.await_signin(path.get("start"), launched=True)
            if explore_fast and path["steps"] and self.ctx.get("root_id") and not need_deps:
                act, recs = self.read_ui()
                if act == "none" or structure(act, recs)[0] != self.ctx["root_id"]:
                    self.wait_waypoint(self.ctx["root_id"], timeout=4.0, exact=True)
            else:
                self.settle(WAYPOINT_SETTLE if (explore_fast and path["steps"]) else SETTLE)
                if path["steps"] and self.ctx.get("root_id"):
                    act, recs = self.read_ui()
                    if act == "none" or structure(act, recs)[0] != self.ctx["root_id"]:
                        self.wait_waypoint(self.ctx["root_id"], timeout=4.0, exact=True)
        else:
            self.fresh_at_root = False
            self.say(f"clock {CLOCK}")
            self.expect_ok("restart" + (f" {path['start']}" if path.get("start") else ""))
            self.warm_restarts += 1
            self.signin_checked = False
            if self.ctx.get("autofill") and not self.no_signin:
                self.say("autofill on")  # an app that signs in per start shows its form again
            self.await_signin(path.get("start"))
            if explore_fast and path["steps"] and not path.get("start") and self.ctx.get("root_id") and not need_deps:
                act, recs = self.read_ui()
                if act == "none" or structure(act, recs)[0] != self.ctx["root_id"]:
                    self.wait_waypoint(self.ctx["root_id"], timeout=4.0, exact=True)
            else:
                self.settle(WAYPOINT_SETTLE if (explore_fast and path["steps"]) else SETTLE)
                if path["steps"] and not path.get("start") and self.ctx.get("root_id"):
                    act, recs = self.read_ui()
                    if act == "none" or structure(act, recs)[0] != self.ctx["root_id"]:
                        self.wait_waypoint(self.ctx["root_id"], timeout=4.0, exact=True)
        if patient:
            self.wait_longer()
        if self.baseline is None and self.from_launch_data():
            # Once the app's start has written what it writes at every start (taken after a restart and a settle).
            self.baseline = self.data_state()
        steps = list(path["steps"])
        alt = list(alt) if alt and len(alt) == len(steps) else [None] * len(steps)
        last_obs = None
        prev_wp = self.ctx.get("root_id") if not path.get("start") else None
        unsettled = self.ctx["unsettled"]
        for idx, (step, other) in enumerate(zip(steps, alt)):
            want = waypoints[idx] if (waypoints and idx < len(waypoints)) else None
            is_last = (idx == len(steps) - 1) and not extra
            before = self.look() if explore_fast and want is not None and want != prev_wp and step.startswith("tap") else None
            self.step(step, other, settle_cmd=None)
            last_obs = None
            if explore_fast and want is not None and not is_last:
                # The first change can be a loading screen. Wait for the recorded
                # waypoint before sending the next input, even if settle would
                # report the intermediate layout as quiet.
                last_obs = self.wait_waypoint(want, prev_id=prev_wp, exact=True)
                if last_obs["id"] != want and self.ignored(step, before, last_obs):
                    self.tap_again(step, before, other)
                    last_obs = self.wait_waypoint(want, prev_id=prev_wp, exact=True)
                self.last_settled = False
                if patient:
                    # A matching tree can precede the end of a transition that still consumes input.
                    self.settle(SETTLE, full=True)
            elif want is not None and want in unsettled:
                last_obs = self.wait_waypoint(want, prev_id=prev_wp)
                self.last_settled = False
            elif step.startswith("drag "):
                self.settle_step(step, explore_fast)
            elif want is not None and not is_last:
                ok = self.settle(WAYPOINT_SETTLE)
                if not ok:
                    last_obs = self.wait_waypoint(want, prev_id=prev_wp, timeout=0.4)
                    if last_obs["id"] == want:
                        with self.ctx["lock"]:
                            unsettled.add(want)
            else:
                ok = self.settle(SETTLE)
                if before is not None and self.ignored(step, before, self.look()):
                    last_obs = self.wait_waypoint(want, prev_id=prev_wp, exact=True)  # an answer may still be on its way
                    if last_obs["id"] != want and self.ignored(step, before, last_obs):
                        self.tap_again(step, before, other)
                        last_obs = None
                        ok = self.settle(SETTLE)
                if not ok and want is not None:
                    with self.ctx["lock"]:
                        unsettled.add(want)
            prev_wp = want
        if self.from_launch_data() and relaunch:
            self.learn_defaults(nav_depth=len(steps))
        self.layered = False
        if explore_fast and steps:
            came = waypoints[-2] if waypoints and len(waypoints) > 1 else self.ctx.get("root_id") if not path.get("start") else None
            self.layered = not (waypoints and came and came.rsplit("-", 1)[0] != waypoints[-1].rsplit("-", 1)[0])
        if extra:
            self.uncover()
        for step in extra:
            self.step(step, settle_cmd=None)
            self.settle_step(step, explore_fast)
            last_obs = None
        self.say("pick cancel")
        return last_obs

    def await_signin(self, start=None, launched=False):
        """--autofill: sees this start's sign-in through before the walk reads or captures anything. A password form on
        screen is waited for until the saved sign-in has filled it and pressed its button; then the walk goes on only once
        a screen without a password field is up, and otherwise stops (signin_failed): a refused password would be sent
        again at every start, and the filled form explored. With nothing typed, the sign-in is disarmed (`autofill off`),
        so it cannot fill a form the walk reaches later. A start whose form it left unfilled once is not waited for again
        (ctx autofill_stuck): it would cost every replay."""
        if not self.ctx.get("autofill") or self.signin_checked:
            return
        self.signin_checked = True
        skip = self.no_signin or start in self.ctx["autofill_stuck"]
        state = self.say("autofill off" if skip else "autofill")
        if state.startswith(("unknown", "error")):
            self.signin_failed("this apksim has no `autofill` command, so the sign-in cannot be followed", state)
        if state.startswith(("none", "off")):
            self.ctx["autofill"] = False  # nothing saved for the app: nothing to wait for (signin_warning says so)
            self.ctx["autofill_states"].setdefault(state, 1)
            return
        form_seen = False
        if state == "waiting":
            state = self.await_form(AUTOFILL_FORM_S if launched else AUTOFILL_FORM_RESTART_S)
            form_seen = state == "waiting"
        deadline = time.time() + AUTOFILL_WAIT_S
        while state in ("waiting", "filling") and time.time() < deadline:
            time.sleep(0.25)
            state = self.say("autofill")
        if state == "waiting":
            state = self.say("autofill off")
        if state in ("waiting", "filling"):
            self.signin_failed("the form was filled and the sign-in never finished", state)
        if state.startswith(("disarmed", "idle")):  # nothing was typed
            if form_seen:
                # The form sat on screen and was never filled (its labels do not match the saved names, most likely).
                self.ctx["autofill_stuck"].add(start)
                self.note_signin("not filled: the password form was on screen and the saved sign-in did not fill it (do "
                                 "the form's labels match the saved names?); the walk no longer waits for it")
            return
        self.note_signin(state)  # something was typed: `done: ...` or `gave up: ...`
        self.await_signed_in(state)

    def password_shown(self):
        """A password field in any shown window, those under a dialog too (`nodes tree all`): a refused sign-in's dialog
        covers its form, which accessibility then does not report."""
        return any("p" in r.flags for r in parse_tree(self.say("nodes tree all")))

    def await_form(self, seconds):
        """The sign-in's state once a password field is on screen (`waiting`) or it has moved on by itself; with neither
        within [seconds], what `autofill off` answers."""
        self.settle(SETTLE)
        deadline = time.time() + seconds
        while True:
            if self.password_shown():
                return "waiting"
            state = self.say("autofill")
            if state != "waiting":
                return state
            if time.time() >= deadline:
                return self.say("autofill off")
            time.sleep(0.25)

    def await_signed_in(self, state):
        """After the saved sign-in typed into a form: until a screen with no password field has been up for
        AUTOFILL_CLEAR_S and is still (AUTOFILL_UNSETTLED_S if it never is). Else the walk stops."""
        deadline = time.time() + AUTOFILL_WAIT_S
        clear_since = None
        while True:
            settled = self.settle(SETTLE)
            act, _recs = self.read_ui()
            now = time.time()
            if act != "none" and not self.password_shown():
                clear_since = clear_since or now
                if now - clear_since >= (AUTOFILL_CLEAR_S if settled else AUTOFILL_UNSETTLED_S):
                    return
            else:
                clear_since = None
            if now >= deadline:
                self.signin_failed(f"no screen without a password field within {AUTOFILL_WAIT_S} s: a wrong password, a "
                                   "second step or a server error?", state)
            time.sleep(0.25)

    def signin_failed(self, why, state):
        """Stops the walk: nothing of this screen is read into the result or captured, and no further start signs in."""
        end_walk(f"--autofill: the sign-in did not succeed ({why}; the sign-in said {state!r}). The walk is stopped, so "
                 "the saved sign-in is not submitted again; check it by hand before walking with --autofill", 2)

    def note_signin(self, state):
        with self.ctx["lock"]:
            states = self.ctx["autofill_states"]
            first = state not in states
            states[state] = states.get(state, 0) + 1
        if first:
            log(f"--autofill: {state}")

    def read_deps(self):
        """--record-deps: the classes whose code ran and the resources resolved since the last `restart` (each opens a
        span: dex.Probes, ResourceHits), as {classes, resources}, classes as the probes name them (`a.B$c`)."""
        return {"classes": deps_list(self.say("deps read")), "resources": deps_list(self.say("deps resources"))}

    def read_start_deps(self):
        """--record-deps: the app-start span (launch to the first activity), kept by the instance once per process."""
        deadline = time.time() + 30
        while True:
            reply = self.say("deps start")
            if not reply.startswith("error") or time.time() > deadline:
                break
            time.sleep(0.2)
        return {"classes": deps_list(reply), "resources": deps_list(self.say("deps start resources")),
                "packages": self.say("deps")}

    def reach_screen(self, screen, extra=(), patient=False, alt=None, lenient=False, waypoints=None, explore_fast=False, relaunch=True,
                     need_deps=False, count_failures=False):
        """Replays the screen's path and checks where it ended; [extra] steps (scrolls, a fill) follow the check.
        A screen of another structure is read again after wait_longer. [lenient]: one of another structure in the
        same activity will do (a screen whose content changes between launches), returned with "drift" set."""
        last_obs = self.reach(screen["path"], relaunch=relaunch, patient=patient, alt=alt,
                              waypoints=waypoints, explore_fast=explore_fast, need_deps=need_deps, count_failures=count_failures)
        got = last_obs if (last_obs is not None and last_obs["id"] == screen["id"]) else self.observe(expected_id=screen["id"])
        got["at"] = time.monotonic()
        if got["id"] != screen["id"] and not lenient and relaunch:
            self.wait_longer()
            got = self.observe(expected_id=screen["id"])
            got["at"] = time.monotonic()
        if got["id"] != screen["id"]:
            if not (lenient and got["activity"] == screen["activity"]):
                raise ReplayFailed(f"replay reached {got['id']}, not {screen['id']}")
            got["drift"] = True
        if extra:
            self.uncover()
        for step in extra:
            self.step(step, settle_cmd=None)
            self.settle_step(step, explore_fast)
        return got


def fmt(v):
    return snapshot.fmt(v)


class DepsOff(RuntimeError):
    """An instance answered `deps` with an error (the probes are off): the walk cannot record what it was asked to."""


def deps_list(reply):
    """`deps N: a,b` / `deps resources N: a,b` -> [a, b]; an error answer stops the walk (the probes are off)."""
    if reply.startswith("error") or ":" not in reply:
        raise DepsOff(f"--record-deps: the instance answered {reply!r}")
    body = reply.split(":", 1)[1].strip()
    return sorted(x for x in body.split(",") if x)


class DepsMap:
    """--record-deps: probed class -> source files, from the APK's DEX (scripts/affected.py's map: the DEX source file
    name, its package, and Kotlin's SMAP for inlined code), and whether that map can be trusted."""

    def __init__(self, apk, packages):
        import affected  # scripts/affected.py
        self.packages = packages
        self.map = {sys.intern(k): tuple(sys.intern(s) for s in v) for k, v in affected.source_map([apk], packages).items()}
        # A class counts as sourceless when the map gives it no file even through its outer class (D8's synthetic
        # lambdas name none of their own, and the map takes their outer class's).
        total = len(self.map)
        nosource = sum(1 for keys in self.map.values() if not keys)
        renamed = sum(1 for c in self.map if re.fullmatch(r"[a-z]{1,2}", c.rsplit("/", 1)[-1].split("$")[0]))
        why = []
        if total == 0:
            why.append(f"the APK has no classes in the probed packages {','.join(packages)}")
        else:
            if nosource > total * 0.1:
                why.append(f"{nosource} of {total} classes in {','.join(packages)} name no source file (R8 without "
                           "-keepattributes SourceFile?): their files cannot be told")
            if renamed > total * 0.3:
                why.append(f"{renamed} of {total} classes in {','.join(packages)} have one- or two-letter names (R8 "
                           "renaming, no mapping file): classes are merged and inlined, so files may be missing")
        self.unreliable = "; ".join(why) or None

    def sources(self, classes):
        out = set()
        for c in classes:
            out.update(self.map.get(c.replace(".", "/"), ()))
        return sorted(out)

    def shape(self, raw):
        cls = [sys.intern(c) for c in raw["classes"]]
        res = [sys.intern(r) for r in raw["resources"]]
        return {"classes": cls, "sources": self.sources(cls), "resources": res}


# ----------------------------------------------------------------------------------------------- the explorer

class Budget:
    def __init__(self, opts):
        self.deadline = time.time() + opts.max_seconds if opts.max_seconds else None
        self.max_screens = opts.max_screens
        self.max_depth = opts.max_depth

    def out_of_time(self):
        return self.deadline is not None and time.time() > self.deadline


def candidates(recs, skip_re, tap_unlabeled, scrolls=0):
    """The controls on the screen as actions: clickable, visible, enabled records, with the label they show."""
    out = []
    labels = {}
    for r in recs:
        for t in (r.text, r.desc):
            if t:
                labels[t.strip().lower()] = labels.get(t.strip().lower(), 0) + 1
    kids = build(recs)
    for i, r in enumerate(recs):
        if "v" not in r.flags or "d" in r.flags:
            continue
        editable = "e" in r.flags
        if not ("c" in r.flags or "k" in r.flags or editable):
            continue
        inside, inside_skip = [], []
        stack = [i]
        while stack:
            j = stack.pop()
            for k in reversed(kids.get(j, [])):
                stack.append(k)
                if recs[k].label:
                    inside.append(recs[k].label)
                inside_skip += [recs[k].text, recs[k].desc]  # both, whichever the label prefers
        own = r.label
        label = own or (inside[0] if len(inside) == 1 else " ".join(inside))
        x, y = r.centre()
        cmd = f"tap {x} {y}"
        if own and not scrolls and labels.get(own.strip().lower(), 0) == 1 and len(own) <= 40 and "\n" not in own:
            cmd = f"tap-text {own}"
        elif len(inside) == 1 and not scrolls and labels.get(inside[0].strip().lower(), 0) == 1 and len(inside[0]) <= 40:
            cmd = f"tap-text {inside[0]}"
        text_for_skip = " ".join([r.text, r.desc] + inside_skip)
        why = None
        if editable:
            kind = "field"
        else:
            kind = "control"
            if skip_re.search(text_for_skip):
                why = "skip list: " + skip_re.search(text_for_skip).group(0)
            elif not label and not tap_unlabeled:
                why = "unlabeled control (--tap-unlabeled taps these)"
        out.append({"label": label or f"<{r.cls.rsplit('.', 1)[-1]} at {x},{y}>", "cmd": cmd, "kind": kind,
                    "box": list(r.box), "scrolls": scrolls, "skipped": why, "x": x, "y": y})
    return out


def scroll_cmd(recs):
    """A swipe up across the biggest scrollable record, or None."""
    best = None
    for r in recs:
        if "s" in r.flags and "v" in r.flags:
            area = (r.box[2] - r.box[0]) * (r.box[3] - r.box[1])
            if best is None or area > best[0]:
                best = (area, r)
    if not best:
        return None
    l, t, rr, b = best[1].box
    x = (l + rr) // 2
    return f"drag {x} {t + (b - t) * 3 // 4} {x} {t + (b - t) // 4} 300"  # no fling: the same scroll every run


def apk_package(apk):
    """The package an APK's binary manifest names (scripts/subsystem-audit.py's reader)."""
    import importlib.util, zipfile
    spec = importlib.util.spec_from_file_location("subsystem_audit", os.path.join(os.path.dirname(os.path.abspath(__file__)), "subsystem-audit.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    with zipfile.ZipFile(apk) as z:
        return mod.manifest_info(z.read("AndroidManifest.xml"))["package"]


def slot_serial(slot):
    """The serial apksim gives a slot with no --serial (DeviceIdentity.defaultSerial)."""
    h = hashlib.sha256(f"apksim-serial:{slot}".encode()).digest()
    digits = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ"
    out = [digits[b % 36] for b in h[:16]]
    out[0], out[1] = chr(ord("A") + h[16] % 26), chr(ord("0") + h[17] % 10)
    return "".join(out)


def slot_android_id(slot):
    """The ANDROID_ID apksim gives a slot whose settings have none (InstallState.slotAndroidId)."""
    return hashlib.sha256(f"apksim-android-id:{slot}".encode()).digest()[:8].hex()


def directory_id(path):
    """A directory we created must still be the same directory, never a link or a new use of its name."""
    st = os.lstat(path)
    if not stat.S_ISDIR(st.st_mode):
        raise NotADirectoryError(path)
    return f"{st.st_dev}-{st.st_ino}"


def marker_prefix(folder):
    return f".apksim-crawl-{os.path.basename(folder)}-{directory_id(folder)}-"


def cleanup_marker(folder, companion):
    # Bind the marker to both directories. A copy of the marker cannot claim another slot or capture tree.
    return os.path.join(folder, marker_prefix(folder) + directory_id(companion))


def slot_marker(dst):
    device = dst + ".device"
    if os.path.lexists(device):
        marker = cleanup_marker(dst, device)
        twin = os.path.join(device, os.path.basename(marker))
        if not stat.S_ISREG(os.lstat(twin).st_mode):
            return None
    else:
        # A stop after removing the device may leave only the lock and marker. In this state
        # cleanup must never delete any payload, even if a companion is created later.
        prefix = marker_prefix(dst)
        names = set(os.listdir(dst)) - {".lock"}
        if len(names) != 1:
            return None
        name = names.pop()
        if not re.fullmatch(re.escape(prefix) + r"\d+-\d+", name):
            return None
        marker = os.path.join(dst, name)
    return marker if stat.S_ISREG(os.lstat(marker).st_mode) else None


def clear_copy(folder, keep):
    """Remove payload first so a failed unlink or interrupted rmtree leaves the proof needed for a retry."""
    with os.scandir(folder) as entries:
        for entry in entries:
            if entry.name not in keep:
                if entry.is_dir(follow_symlinks=False):
                    shutil.rmtree(entry.path)
                else:
                    os.unlink(entry.path)


class KeptSlot:
    """--keep-data: the prepared data slot (the one the caller's own launch takes: `--data-slots NAME` gives NAME-0, else
    `default`), never written by the walk. Each instance runs on a copy of its own (an APFS clone, or a reflink where the
    file system has them), made again from the prepared slot at each of its launches, so every replay starts from the
    data the app had at launch, as on an emptied slot without --keep-data; and any number of instances (-j) start
    signed in. The copies are slots `kTOKENI-0` in the app's data folder, removed at the end. Each copy keeps the
    prepared slot's device identity: its ANDROID_ID is in its settings (or is seeded as the prepared slot's), its serial
    is passed as --serial (both come from a slot's name otherwise)."""

    def __init__(self, apk, options):
        opts, name, i = [], None, 0
        while i < len(options):
            if options[i] == "--data-slots" and i + 1 < len(options):
                name = options[i + 1]
                i += 2
                continue
            opts.append(options[i])
            i += 1
        self.source_name = f"{name}-0" if name else "default"
        try:
            pkg = apk_package(apk)
        except Exception as e:  # noqa: BLE001
            fail(f"--keep-data: could not read the APK's package: {e}")
        state = snapshot.state_dir()
        self.data = os.path.join(state, "cache", "data", pkg)
        self.source = os.path.join(self.data, self.source_name)
        if not os.path.isdir(self.source):
            fail(f"--keep-data: no prepared data slot at {self.source} (prepare it with a launch of the same "
                 f"--data-slots{' ' + name if name else ''} first)")
        self.check_unheld()
        self.sweep_stale()
        self.token = os.urandom(4).hex()
        if "--serial" not in opts:
            opts += ["--serial", slot_serial(self.source_name)]
        if not any(o.startswith("secure:android_id=") for o in opts) and not self.has_android_id():
            opts += ["--setting", f"secure:android_id={slot_android_id(self.source_name)}"]
        self.options = opts
        self.made = {}
        self.lock = threading.RLock()  # stop can interrupt the main thread even while it snapshots made

    def check_unheld(self):
        """The prepared slot must not be in use (an instance holding it may be writing while it is copied)."""
        import fcntl
        lock = os.path.join(self.source, ".lock")
        try:
            fd = os.open(lock, os.O_RDWR | os.O_CREAT, 0o644)
        except OSError:
            return
        try:
            fcntl.lockf(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            fcntl.lockf(fd, fcntl.LOCK_UN)
        except OSError:
            fail(f"--keep-data: the data slot {self.source} is in use by a running apksim: quit it first")
        finally:
            os.close(fd)

    def sweep_stale(self):
        """Only marked copies left by a killed walk. A user can give a prepared slot the very same name."""
        try:
            names = os.listdir(self.data)
        except OSError:
            return
        for n in names:
            if re.fullmatch(r"k[0-9a-f]{8}\d+(?:g\d+)?-0", n) and n != self.source_name:
                self.remove_copy(os.path.join(self.data, n))

    def remove_copy(self, dst, owned=None, deadline=0):
        """Keep the lock and proof until all payload is gone. Only our own workers get a grace period."""
        import fcntl
        device = dst + ".device"
        lock = os.path.join(dst, ".lock")
        try:
            marker = slot_marker(dst)
            if not marker or (owned is not None and marker != owned):
                return False
            if os.path.samefile(dst, self.source):
                return False
            paired = os.path.lexists(device)
            source_device = self.source + ".device"
            if paired and os.path.isdir(source_device) and os.path.samefile(device, source_device):
                return False
            fd = os.open(lock, os.O_RDWR | os.O_NOFOLLOW)
            try:
                while True:
                    try:
                        fcntl.lockf(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                        break
                    except (BlockingIOError, PermissionError):  # lockf contention is EAGAIN or EACCES
                        if time.monotonic() >= deadline:
                            return False
                        time.sleep(0.02)
                if not os.path.samestat(os.fstat(fd), os.lstat(lock)) or slot_marker(dst) != marker:
                    return False
                if paired != os.path.lexists(device):
                    return False
                if owned is None:
                    used = max(os.fstat(fd).st_mtime, os.lstat(marker).st_mtime, os.lstat(dst).st_mtime,
                               os.lstat(device).st_mtime if paired else 0)
                    if time.time() - used < 6 * 3600:
                        return False
                keep = {".lock", os.path.basename(marker)}
                if paired:
                    clear_copy(dst, keep)
                    if slot_marker(dst) != marker:
                        return False
                    clear_copy(device, {os.path.basename(marker)})
                    if slot_marker(dst) != marker or set(os.listdir(device)) != {os.path.basename(marker)}:
                        return False
                    os.unlink(os.path.join(device, os.path.basename(marker)))
                    os.rmdir(device)
                if slot_marker(dst) != marker or set(os.listdir(dst)) != keep:
                    return False
                os.unlink(marker)
                os.unlink(lock)
                os.rmdir(dst)
            finally:
                os.close(fd)
        except OSError:
            return False  # keep the entry so final cleanup can retry
        if owned is None:
            log(f"--keep-data: removed {os.path.basename(dst)}, a copy an earlier crawl left")
        return True

    def has_android_id(self):
        try:
            with open(self.source + ".device/settings.properties", errors="replace") as f:
                return any(ln.startswith("secure/android_id=") for ln in f)
        except OSError:
            return False

    def slot_name(self, i, gen=0):
        return f"k{self.token}{i}g{gen}" if gen else f"k{self.token}{i}"

    def slot(self, i, gen=0):
        return os.path.join(self.data, f"{self.slot_name(i, gen)}-0")

    def restore(self, i, gen=0):
        """Instance i's copy, made afresh from the prepared slot; the options that make its launch take it."""
        import fcntl
        name = self.slot_name(i, gen)
        dst = self.slot(i, gen)
        device = dst + ".device"
        created = {}
        gate = threading.Lock()  # POSIX record locks exclude other processes, not our own cleanup threads
        try:
            with gate:
                for d in (dst, device):
                    os.mkdir(d)
                    created[d] = directory_id(d)
                marker = cleanup_marker(dst, device)
                with open(os.path.join(dst, ".lock"), "xb") as lock:
                    fcntl.lockf(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    for folder in (dst, device):
                        with open(os.path.join(folder, os.path.basename(marker)), "x"):
                            pass
                    with self.lock:
                        self.made[i, gen] = marker, gate
                    # From the first byte, both stop and the next walk can identify this copy.
                    for src, dest in ((self.source, dst), (self.source + ".device", device)):
                        if STOPPING.is_set():
                            raise InterruptedError("the walk was stopped")
                        if slot_marker(dst) != marker:
                            raise OSError(f"--keep-data: copy destination changed: {dst}")
                        if dest == dst or os.path.isdir(src):
                            copy_tree(src, dest)
                    if slot_marker(dst) != marker:
                        raise OSError(f"--keep-data: copy destination changed: {dst}")
        except BaseException:
            with self.lock:
                entry = self.made.get((i, gen))
            if entry and entry[1] is gate:
                self.remove_one(i, gen)
            else:
                # A collision or an error before registration. There is no prepared content here yet.
                for d, original in created.items():
                    try:
                        if directory_id(d) == original:
                            os.rmdir(d)
                    except OSError:
                        pass
            raise
        return ["--data-slots", name]

    def remove_one(self, i, gen=0, deadline=None):
        with self.lock:
            entry = self.made.get((i, gen))
        if entry is None:
            return
        marker, gate = entry
        if deadline is None:
            deadline = time.monotonic() + 0.5
        if not gate.acquire(timeout=max(0, deadline - time.monotonic())):
            return
        try:
            if self.remove_copy(self.slot(i, gen), marker, deadline):
                with self.lock:
                    if self.made.get((i, gen)) == entry:
                        del self.made[i, gen]
        finally:
            gate.release()

    def remove(self):
        with self.lock:
            made = list(self.made)
        deadline = time.monotonic() + 0.5
        for i, gen in made:
            self.remove_one(i, gen, deadline)


class NetFreeze:
    """--freeze-network: every launch of the walk answered from one recording, OUT/network.har, so a screen whose content
    comes from a server shows the same data at each replay. A launch replays the recording as it is when it starts
    (copied, so a merge cannot change it under the launch) and fetches what it lacks from the server
    (`--network-unmatched fetch:FILE`); what it fetched is merged into the recording when it ends, the first answer to a
    request kept (method, URL, body: the engine's default match). A seeded walk starts from its seed's recording.

    Beside the recording, network.har.secrets (mode 600) holds the values of the answers' redacted headers (a sign-in's
    Set-Cookie), which apksim writes beside what a launch fetched: merged and copied with the recording, so a launch
    whose sign-in is replayed gets the server's cookie and its fetches are signed in. The recording itself never holds
    them. A 401/403 a launch fetched and left out because its sign-in was replayed without that cookie (or the server
    refused the replayed one) is counted here (not_kept) for crawl.json."""

    def __init__(self, out, seed_dir=None):
        # Keep per-launch fetch files under apksim's STATE/tmp so --freeze-network stays warm with --standby
        # (a standby's sandbox allows writes under STATE, whereas OUT may be outside STATE).
        state = snapshot.state_dir()
        net_tmp = os.path.join(state, "tmp", f"crawl-net-{os.getpid()}-{id(self):x}")
        try:
            os.makedirs(net_tmp, exist_ok=True)
            self.dir = net_tmp
            self._in_state_tmp = True
        except OSError:
            self.dir = os.path.join(out, "network")
            os.makedirs(self.dir, exist_ok=True)
            self._in_state_tmp = False
        self.master = os.path.join(out, "network.har")
        self.lock = threading.Lock()
        src = os.path.join(seed_dir, "network.har") if seed_dir else None
        if src and os.path.abspath(src) != os.path.abspath(self.master) and os.path.isfile(src):
            shutil.copyfile(src, self.master)
            self.copy_secrets(src, self.master)
        if not os.path.isfile(self.master):
            self.write(self.empty())
        self.fetched = 0  # entries merged in by this walk
        self.not_kept = 0  # 401/403 answers launches fetched and left out (a sign-in replayed without its cookie)
        self.not_kept_requests = []  # the first few, for crawl.json
        self.not_kept_seen = set()
        self.not_kept_by_launch = {}  # tag: what its running launch's file said so far (the file's count only grows)

    SECRETS = ".secrets"

    @staticmethod
    def secret_key(method, url, started):
        return (method, url, started)

    @classmethod
    def read_secrets(cls, har_path):
        """{(method, url, startedDateTime): item} of HAR's .secrets file; empty when there is none or it is cut short."""
        try:
            with open(har_path + cls.SECRETS) as f:
                doc = json.load(f)
            return {cls.secret_key(i.get("method"), i.get("url"), i.get("startedDateTime")): i for i in doc["entries"]}
        except (OSError, ValueError, KeyError, TypeError, AttributeError):
            return {}

    @classmethod
    def write_secrets(cls, har_path, items):
        path = har_path + cls.SECRETS
        tmp = path + ".tmp"
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w") as f:
            json.dump({"comment": "apksim: the values of the headers redacted in " + os.path.basename(har_path)
                       + ", so a replay can sign the app in again. Private: do not share or commit this file.",
                       "entries": list(items)}, f)
        os.chmod(tmp, 0o600)
        os.replace(tmp, path)

    @classmethod
    def copy_secrets(cls, src_har, dst_har):
        """dst's .secrets made a private copy of src's, or removed when src has none."""
        items = cls.read_secrets(src_har)
        if items:
            cls.write_secrets(dst_har, items.values())
        else:
            try:
                os.remove(dst_har + cls.SECRETS)
            except OSError:
                pass

    @staticmethod
    def empty():
        return {"log": {"version": "1.2", "creator": {"name": "apksim crawl.py", "version": "1"}, "entries": []}}

    @staticmethod
    def key(e):
        req = e.get("request") or {}
        return (req.get("method"), req.get("url"), ((req.get("postData") or {}).get("text") or ""))

    @staticmethod
    def read(path):
        try:
            with open(path) as f:
                doc = json.load(f)
            return doc if isinstance(doc.get("log", {}).get("entries"), list) else None
        except (OSError, ValueError, AttributeError):
            return None

    def write(self, doc):
        tmp = self.master + ".tmp"
        with open(tmp, "w") as f:
            json.dump(doc, f)
        os.replace(tmp, self.master)

    def options(self, tag):
        """The launch options of instance [tag]'s next launch; what its last launch fetched is merged first."""
        self.merge(tag)
        self.not_kept_by_launch.pop(tag, None)  # that launch has ended: the next one counts from 0
        replay = os.path.join(self.dir, f"replay-{tag}.har")
        with self.lock:
            shutil.copyfile(self.master, replay)
            self.copy_secrets(self.master, replay)
        return ["--network", "replay", replay, "--network-unmatched", "fetch:" + os.path.join(self.dir, f"fetched-{tag}.har")]

    def merge(self, tag):
        path = os.path.join(self.dir, f"fetched-{tag}.har")
        got = self.read(path)
        if got is None:
            return
        secrets = self.read_secrets(path)
        with self.lock:
            doc = self.read(self.master) or self.empty()
            have = {self.key(e) for e in doc["log"]["entries"]}
            added = 0
            new_secrets = []
            for e in got["log"]["entries"]:
                k = self.key(e)
                if k not in have:
                    have.add(k)
                    doc["log"]["entries"].append(e)
                    added += 1
                    req = e.get("request") or {}
                    item = secrets.get(self.secret_key(req.get("method"), req.get("url"), e.get("startedDateTime")))
                    if item:
                        new_secrets.append(item)
            if added:
                if new_secrets:  # before the recording: a launch that copies the entry finds its secrets
                    kept = self.read_secrets(self.master)
                    self.write_secrets(self.master, list(kept.values()) + new_secrets)
                self.write(doc)
                self.fetched += added
            left_out = got["log"].get("_apksimNotKept")
            if isinstance(left_out, dict):
                # A launch still running writes its file again, with its whole count: only the increase is new.
                count = int(left_out.get("count") or 0)
                self.not_kept += max(0, count - self.not_kept_by_launch.get(tag, 0))
                self.not_kept_by_launch[tag] = max(count, self.not_kept_by_launch.get(tag, 0))
                for r in left_out.get("requests") or []:
                    k = (r.get("method"), r.get("url"), r.get("status"))
                    if k not in self.not_kept_seen and len(self.not_kept_requests) < 20:
                        self.not_kept_seen.add(k)
                        self.not_kept_requests.append(r)
        for p in (path, path + self.SECRETS):
            try:
                os.remove(p)
            except OSError:
                pass

    def merge_all(self):
        for n in sorted(os.listdir(self.dir)):
            m = re.fullmatch(r"fetched-(.+)\.har", n)
            if m:
                self.merge(m.group(1))

    def finish(self):
        """At the end of the walk: everything fetched merged, and the launches' copies of the recording gone."""
        self.merge_all()
        for n in os.listdir(self.dir):
            if n.startswith("replay-"):
                try:
                    os.remove(os.path.join(self.dir, n))
                except OSError:
                    pass


NET = None  # --freeze-network: the walk's NetFreeze (main)


def copy_tree(src, dst):
    """Stage under the marked directory. Even an orphaned cp cannot replace the live lock or marker."""
    src = os.path.abspath(src)
    identity = directory_id(dst)
    cp = ["/bin/cp", "-cR", src + "/", "."] if sys.platform == "darwin" else ["cp", "-a", "--reflink=auto", src + "/.", "."]
    # A relative target pins cp to its working directory even if the crawler exits during the copy.
    # A failed cp may have copied some files. Give the Python fallback its own empty directory.
    for clone in (True, False):
        if clone and not shutil.which(cp[0]):
            continue
        if STOPPING.is_set():
            raise InterruptedError("the walk was stopped")
        with tempfile.TemporaryDirectory(dir=dst) as tmp:
            if clone:
                with subprocess.Popen(cp, cwd=tmp, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE) as proc:
                    while True:
                        try:
                            proc.communicate(timeout=0.1)
                            break
                        except subprocess.TimeoutExpired:
                            if STOPPING.is_set():
                                proc.kill()
                                raise InterruptedError("the walk was stopped")
                    if proc.returncode:
                        continue
            else:
                shutil.copytree(src, tmp, symlinks=True, dirs_exist_ok=True)
            if directory_id(dst) != identity:
                raise OSError(f"--keep-data: copy destination changed: {dst}")
            for n in os.listdir(tmp):
                if n != ".lock":
                    target = os.path.join(dst, n)
                    if os.path.lexists(target):
                        raise FileExistsError(target)
                    os.rename(os.path.join(tmp, n), target)
            return


class Explorer:
    """One walk of one APK: the graph, the findings and the captures."""

    def __init__(self, name, apk, args, out, extra_options, shots="screens", combos=(), snapshot_override=None):
        self.name, self.apk, self.args, self.out, self.shots = name, apk, args, out, shots
        self.capture_combos = list(combos)
        self.default_combo_name = snapshot.combo_name(DEFAULT_COMBO)
        self.inline_capture = (any(snapshot.combo_name(c) == self.default_combo_name for c in self.capture_combos)
                               and not args.keep_app_state)
        self.explore_fast = not (args.base or args.base_option or args.sweep)
        self.is_seeded = bool(args.seed)
        if getattr(args, "no_dedup_variants", False):
            self.dedup_variants = False
        elif hasattr(args, "_seed_dedup_variants") and args._seed_dedup_variants is not None:
            self.dedup_variants = bool(args._seed_dedup_variants)
        else:
            self.dedup_variants = self.explore_fast and not self.is_seeded
        self.variant_sigs = {}     # sid -> (activity, norm_title, text_set, ctrl_set, short_ctrl_set, parent_id)
        self.variant_aliases = {}  # raw_sid -> canonical_sid
        self.diff_controls = getattr(args, "diff_controls", "all") or ("changed" if getattr(args, "diff_seed", False) else "all")
        self.seed_actions = {}
        self.seed_edges_by_from = {}
        self.options = list(args.apksim) + list(extra_options)
        # Never the owner's saved sign-ins unless asked (--autofill), and a slot namespace of the crawler's own: --fresh would
        # empty an ordinary launch's `default` slot (--keep-data walks copies of a prepared slot: KeptSlot; an option of the
        # caller's own wins).
        if not getattr(args, "autofill", False):
            self.options += ["--no-autofill"]
        # Headless walks have no speakers and need not render continuously animating screens at 120 fps (Host gives
        # post-input reaction frames a 120 Hz burst automatically, then drops back to this cap for idle animations).
        if "--max-fps" not in self.options:
            self.options += ["--max-fps", "30"]
        if "--audio" not in self.options:
            self.options += ["--audio", "off"]
        # A walk is batch work: its instances stay at the default priority, as test runs do (ThreadQos), rather than
        # run ahead of everything else on the Mac as an app a person watches does.
        if not any("apksim.noBoost" in o for o in self.options):
            self.options += ["--jvm", "-Dapksim.noBoost=true"]
        if self.explore_fast and not any("apksim.fastTransitions" in o for o in self.options):
            self.options += ["--jvm", "-Dapksim.fastTransitions=true"]
        if self.explore_fast and not any("apksim.lazyRaster" in o for o in self.options):
            self.options += ["--jvm", "-Dapksim.lazyRaster=true"]
        # One device identity for every instance (the serial and ANDROID_ID come from the slot's name otherwise, and a
        # screen that shows one would differ between instances, and between builds walked on other slots).
        # Not with --keep-data: the prepared slot's own identity is what its sign-in was made under (KeptSlot passes it on).
        if not args.keep_data and "--serial" not in self.options:
            self.options += ["--serial", "CRAWL0000000000"]
        if not args.keep_data and not any(o.startswith("secure:android_id=") for o in self.options):
            self.options += ["--setting", "secure:android_id=00c0ffee00c0ffee"]
        if not args.keep_data and "--data-slots" not in self.options:
            self.options += ["--data-slots", "crawl"]
        if args.keep_data and "--biometrics" not in self.options:
            self.options += ["--biometrics", "auto"]
        self.kept = KeptSlot(apk, self.options) if args.keep_data else None
        if self.kept:
            self.options = self.kept.options
        self.screens = {}      # id -> screen
        self.waypoints = {}    # id -> list of screen ids (or None) reached after each step of path["steps"]
        self.order = []        # ids in discovery order
        self.edges = []        # {from, action, to, ...}
        self.findings = []     # crashes and the like
        self.lock = threading.Lock()
        self.incomplete = []
        self.skip_re = re.compile("|".join(f"(?:{p})" for p in (args.skip_text or [DEFAULT_SKIP])), re.I)
        self.budget = Budget(args)
        self.t_explore = self.t_capture = 0.0
        self.explored = set()   # ids whose controls were tried in this run
        self.partial = set()    # ids whose controls were tried only in part (the time ran out on them, or a scroll failed)
        self.seed_unexplored = set()  # a seeded walk: the seed's own unexplored screens (carried as they were)
        self.cut_by = set()     # what left screens unexplored: max-seconds, max-screens, max-depth, stopped
        self.captured_now = set()  # a seeded walk: carried screens captured in this run (the seed, stopped, had none)
        self.announced = set()  # ids --events has told
        self.on_captured = None  # --diff-seed: called with (screen id, instance) once a screen's captures are all taken
        self.cap_left = {}
        self.first_recs = {}    # id -> the records the screen showed when it was found (a flaky screen's controls)
        self.proved = set()     # ids of structures reached from launch data (or shown by it again): see explore_level
        self.early = {}         # a structure read too soon -> the one it became (hold)
        self.alt_paths = {}     # id -> its path's steps with every tap as coordinates (Instance.reach's alt)
        self.signin_warnings = []  # start screens with a password field (signin_warning)
        os.makedirs(os.path.join(out, "logs"), exist_ok=True)
        self.stage = tempfile.mkdtemp(prefix="apksim-crawl-")
        if re.search(r"\s", self.stage):
            fail(f"the temporary folder {self.stage!r} has whitespace in its path: set TMPDIR")
        # Pixel-exact CPU rendering (--snapshot) is needed for cross-build / sweep diffs; plain walks use GPU rendering.
        use_snapshot = bool(args.base or args.base_option or args.sweep) if snapshot_override is None else bool(snapshot_override)
        self.use_snapshot = use_snapshot
        self.ctx = {"spec": {"timezone": "UTC", "clock": CLOCK}, "apk": apk, "apksim": self.options, "out": out,
                    "stage": self.stage, "snapshot": use_snapshot, "explore_fast": self.explore_fast,
                    "standby": bool((getattr(args, "diff_seed", False) or getattr(args, "standby", False)) and not use_snapshot),
                    "standby_opt_in": bool(getattr(args, "standby", False) and not use_snapshot),
                    "fresh": not args.keep_data, "screens": [],
                    "record": lambda r: None, "crashes": self.findings, "stable_ms": args.stable_ms, "name": name,
                    "keep_state": args.keep_app_state, "restore": self.kept.restore if self.kept else None,
                    "remove_slot": self.kept.remove_one if self.kept else None, "reapers": [],
                    "data_ignore": list(args.data_ignore or []),
                    "relaunches": [0], "relaunch_files": {}, "first_values": {}, "nav_values": {}, "startup_writes": {}, "unsettled": set(),
                    "record_deps": bool(args.record_deps), "lock": threading.Lock(),
                    "autofill": bool(getattr(args, "autofill", False)) and "--no-autofill" not in self.options,
                    "autofill_states": {}, "autofill_stuck": set(),
                    "spawn": (SPAWN, STOPPING), "skip_re": self.skip_re}
        self.inline_shots = {}   # newly discovered sid -> (rel_path, settled) captured inline on first observation
        self.instances = []
        self.deps_map = None     # --record-deps: DepsMap, once the probed packages are known
        self.start_deps = None   # --record-deps: the app-start span, read from the first instance
        if args.record_deps:
            self.options += ["--jvm", "-Dapksim.deps=true"]
            if args.deps_packages:
                self.options += ["--jvm", f"-Dapksim.deps.packages={args.deps_packages}"]

    def timezone(self):
        zone = self.ctx["spec"].get("timezone", "UTC")
        opts = list(self.options)
        for i, o in enumerate(opts[:-1]):
            if o == "--timezone":
                zone = opts[i + 1]
        return zone

    def record_start_deps(self):
        """--record-deps: the app-start span, once per walk, and the class -> source map for the probed packages."""
        raw = self.instances[0].read_start_deps()
        m = re.search(r"packages (\S+?),? epoch", raw.pop("packages"))
        packages = [p for p in (m[1] if m else "").split(",") if p]
        self.deps_map = DepsMap(self.apk, packages)
        self.start_deps = self.deps_map.shape(raw)

    # --- instances
    def pool(self, n):
        self.instances = [Instance(i, self.ctx) for i in range(n)]
        errors = []

        def up(inst):
            try:
                inst.launch()
            except Exception as e:  # noqa: BLE001  (any launch failure ends the run with the reason)
                errors.append(str(e))

        def up_disarmed(inst):
            up(inst)
            if self.ctx.get("autofill") and not errors:
                try:
                    inst.say("autofill off")  # armed again by its first restart: no form is filled unwatched
                except Exception as e:  # noqa: BLE001
                    errors.append(str(e))

        rest = self.instances
        if self.ctx.get("autofill"):
            # One instance signs in first: a sign-in that is refused stops the walk after one try, not one per instance.
            up(self.instances[0])
            if not errors:
                try:
                    self.instances[0].await_signin(launched=True)
                except Exception as e:  # noqa: BLE001
                    errors.append(str(e))
            rest = [] if errors else self.instances[1:]
        threads = [threading.Thread(target=up_disarmed, args=(inst,)) for inst in rest]
        for t in threads:
            t.start()
        for t in threads:
            t.join()
        if errors:
            self.close()
            fail("; ".join(errors))
        if self.args.record_deps:
            try:
                self.record_start_deps()
            except Gone as e:
                self.close()
                fail(f"--record-deps: the first instance ended before its start was read: {e.crash.get('detail')}")

    def close(self):
        def stop(inst):
            try:
                inst.quit(fast=True)
            except TypeError:
                inst.quit()

        if len(self.instances) > 1:
            threads = [threading.Thread(target=stop, args=(inst,)) for inst in self.instances]
            for t in threads:
                t.start()
            for t in threads:
                t.join()
        else:
            for inst in self.instances:
                stop(inst)
        for t in list(self.ctx.get("reapers") or ()):
            t.join(timeout=10)
        if self.kept:
            self.kept.remove()
        if NET is not None:
            NET.finish()
        shutil.rmtree(self.stage, ignore_errors=True)
        # Clean up per-worker standby JVMs spawned during this walk so idle JVMs do not linger in RAM.
        if self.ctx.get("standby") and self.instances:
            launcher = os.path.join(ROOT, "apksim")
            if os.path.exists(launcher):
                try:
                    subprocess.run([launcher, "--stop-standbys"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
                except Exception:  # noqa: BLE001
                    pass

    def run_on_pool(self, tasks, fn):
        """fn(instance, task) for every task, on the pool's instances; results in the tasks' order."""
        if not tasks:
            return []
        q = list(enumerate(tasks))
        results = [None] * len(tasks)
        lock = threading.Lock()

        def worker(inst):
            while True:
                with lock:
                    if not q:
                        return
                    i, t = q.pop(0)
                results[i] = fn(inst, t)

        with concurrent.futures.ThreadPoolExecutor(len(self.instances)) as ex:
            list(ex.map(worker, self.instances))
        return results

    # --- the walk
    def finding(self, kind, detail, path, **more):
        f = {"kind": kind, "detail": detail, "path": path, "build": self.name}
        f.update(more)
        with self.lock:
            self.findings.append(f)
        return f

    def full_path(self, screen, extra=()):
        return {"start": screen["path"].get("start"), "steps": list(screen["path"]["steps"]) + list(extra)}

    def event(self, kind, **fields):
        """--events: one line of JSON on stdout, beside the human lines (which stay as they are)."""
        if self.args.events:
            line = json.dumps(dict({"event": kind, "build": self.name}, **fields)) + "\n"
            with EVENT_LOCK:  # capture threads finish screens at once: one write per line
                sys.stdout.write(line)
                sys.stdout.flush()

    def screen_event(self, screen, explored=True):
        if screen["id"] in self.announced:
            return
        self.announced.add(screen["id"])
        ev = {"id": screen["id"], "origin": screen.get("origin", "walked"), "depth": screen["depth"],
              "title": screen.get("title", "")}
        if screen.get("replaces"):
            ev["replaces"] = screen["replaces"]
        if screen.get("unstable") and screen.get("origin", "walked") == "walked":
            ev["unstable"] = screen["unstable"]
        if not explored:
            ev["explored"] = False
        self.event("screen", **ev)

    def explore(self):
        t0 = time.time()
        args = self.args
        starts = args.start or [None]
        # Level 0: the roots.
        roots = self.run_on_pool(starts, self.observe_root)
        level = []
        for start, obs in zip(starts, roots):
            if obs is None:
                continue
            if obs["id"] not in self.screens:
                if self.budget.max_screens is not None and len(self.screens) >= self.budget.max_screens:
                    self.incomplete.append(f"--max-screens {self.budget.max_screens}: start {start or 'the launcher activity'} not added")
                    self.cut_by.add("max-screens")
                    continue
                level.append(self.add_screen(obs, {"start": start, "steps": []}, None, 0))
        for start, obs in zip(starts, roots):
            if obs is not None and any("p" in r.flags for r in obs["recs"]):
                self.signin_warning(start)
        if len(starts) == 1 and starts[0] is None and level:
            self.ctx["root_id"] = level[0]["id"]
        self.walk(level)
        self.t_explore = time.time() - t0

    def signin_warning(self, start):
        """A start screen with a password field: the walk sees what a signed-out user sees (docs/crawl.md "Signed-in
        walks")."""
        where = start or "the launcher activity"
        states = self.ctx["autofill_states"]
        if not getattr(self.args, "autofill", False):
            how = ("--autofill signs each launch in with the sign-in saved for the app (STATE/autofill/PACKAGE.properties), "
                   "or start from a signed-in slot with --keep-data")
        elif any(s.startswith("none") for s in states):
            how = "--autofill found no sign-in saved for this app (STATE/autofill/PACKAGE.properties)"
        elif not self.ctx.get("autofill"):
            how = "--autofill could not be followed (see above)"
        elif not states:
            how = "--autofill: no password form showed in time for the sign-in to fill"
        else:
            how = "--autofill did not sign in: " + "; ".join(states)
        line = f"warning: the start screen ({where}) has a password field: the walk stays signed out. {how}"
        log(line)
        self.signin_warnings.append(line)

    def walk(self, level):
        """Explores level after level from [level]: each screen's controls tried, new screens one level deeper."""
        args = self.args
        cut = False  # the time ran out inside a level: some screens or controls were left
        while level and not self.budget.out_of_time():
            depth = min(s["depth"] for s in level)
            log(f"[{self.name}] depth {depth}: {len(level)} screen(s) to explore, {len(self.screens)} known")
            self.event("level", depth=depth, screens=len(level), known=len(self.screens))
            if self.budget.max_depth is not None:
                deep = [s for s in level if s["depth"] >= self.budget.max_depth]
                if deep:
                    self.incomplete.append(f"--max-depth {self.budget.max_depth}: {', '.join(s['id'] for s in deep)} not explored")
                    self.cut_by.add("max-depth")
                    level = [s for s in level if s["depth"] < self.budget.max_depth]
                    if not level:
                        break
            level.sort(key=lambda s: s["id"])
            results = self.explore_level(level)
            nxt = []
            # Merged in screen order, then action order: the same graph whatever the instances' timing.
            for screen, res in zip(level, results):
                if res is None or res.get("truncated"):
                    cut = True
                if res is None:
                    continue
                screen["actions"] = res["actions"]
                screen["flaky"] = res.get("flaky")
                screen.pop("unlisted", None)
                if res.get("unlisted"):
                    screen["unlisted"] = True  # [actions] is not all of its controls: appmap.unlisted
                if res.get("unstable"):
                    screen["unstable"] = res["unstable"]
                else:
                    screen.pop("unstable", None)
                if res.get("deps") is not None:
                    screen["deps"] = self.deps_map.shape(res["deps"])
                for e in res["edges"]:
                    to = e["to"]
                    edge = {"from": screen["id"], "action": e["label"], "cmd": e["cmd"], "kind": e["kind"], "to": to["id"],
                            "steps": list(e.get("steps") or [])}  # fills and scrolls before the tap, and the tap
                    if e.get("note"):
                        edge["note"] = e["note"]
                    if to["id"] is not None and to["id"] not in PSEUDO and to["id"] not in self.screens:
                        steps = self.full_path(screen, e["steps"])["steps"]
                        dup_id = self.find_variant_match(screen["id"], to, edge_cmd=e.get("cmd"))
                        if dup_id is not None:
                            with self.lock:
                                self.variant_aliases[to["id"]] = dup_id
                            shot_info = self.inline_shots.pop(to["id"], None)
                            if shot_info is not None:
                                try:
                                    shutil.rmtree(os.path.join(self.out, self.shots, to["id"]), ignore_errors=True)
                                except OSError:
                                    pass
                            edge["to"] = dup_id
                            edge["note"] = f"variant of {dup_id}"
                        elif repeated(steps, args.max_repeat):
                            edge["note"] = f"not followed: the same step {args.max_repeat} times in a row"
                            edge["to"] = None
                        elif self.budget.max_screens is not None and len(self.screens) >= self.budget.max_screens:
                            self.incomplete.append(f"--max-screens {self.budget.max_screens}")
                            self.cut_by.add("max-screens")
                            edge["note"] = "not followed: --max-screens"
                            edge["to"] = None
                        else:
                            new = self.add_screen(to, self.full_path(screen, e["steps"]), screen["id"], screen["depth"] + 1,
                                                  step_count=len(e["steps"]))
                            shot_info = self.inline_shots.pop(new["id"], None)
                            if shot_info is not None:
                                rel, settled = shot_info
                                new["captures"][self.default_combo_name] = rel
                                new["settled"] = settled if "settled" not in new else settled and new["settled"]
                                if not settled:
                                    new.setdefault("unsettled", []).append(self.default_combo_name)
                            if e.get("alt"):
                                self.alt_paths[new["id"]] = list(self.alt_paths.get(screen["id"]) or screen["path"]["steps"]) \
                                    + list(e["steps"][:-1]) + [e["alt"]]
                            nxt.append(new)
                    self.edges.append(edge)
                for f in res["findings"]:
                    self.findings.append(f)
                # Explored only now: a stop that comes in the middle of this merge lists the screen as unexplored, and a
                # continuation walks it again (its edges merged so far are dropped then, as for any --only screen).
                self.explored.add(screen["id"])
                if res.get("truncated") or res.get("unlisted"):
                    self.partial.add(screen["id"])
                if res.get("unlisted"):
                    self.incomplete.append(f"{screen['id']}: controls below the fold were not all listed, so screens behind "
                                           "them may be missing from this walk")
                self.screen_event(screen)
            level = nxt
        for sid, info in list(self.inline_shots.items()):
            if info is not None and sid not in self.screens:
                shutil.rmtree(os.path.join(self.out, self.shots, sid), ignore_errors=True)
        self.inline_shots.clear()
        if (level or cut) and self.budget.out_of_time():
            self.cut_by.add("max-seconds")
            self.incomplete.append(f"--max-seconds {self.args.max_seconds}: {len(level)} screen(s) not explored"
                                   + (", and some controls of the last level not tried" if cut else ""))
        for sid in self.order:  # found and never explored (a budget): said too, so a reader has every screen
            if self.screens[sid].get("origin") == "walked":
                self.screen_event(self.screens[sid], explored=False)

    # --- a seeded walk: an earlier walk's graph, with only the named screens walked again
    def explore_seeded(self, seed, only):
        t0 = time.time()
        self.dropped = {}  # an --only id no longer there -> the screen its path arrives at
        self.kept_lost = {}  # an --only id not reached again that a carried screen still leads to -> that screen
        self.unread_seed = {}  # walked id -> why its view is still the seed's
        self.unread_controls = set()  # an arrival can supply text even when control discovery fails
        for s in seed["screens"]:
            c = dict(s)
            c["origin"] = "carried"
            c.pop("replaces", None)
            c.pop("cut_off", None)  # reattach says again what still is
            self.screens[c["id"]] = c
            self.order.append(c["id"])
            if self.dedup_variants:
                norm = lambda x: re.sub(r"\s+", " ", re.sub(r"\b\d+(?:[.,:/-]\d+)*\b", "#", x or "")).strip().lower()
                nt = norm(c.get("title") or "")
                ts = frozenset(norm(t) for t in (c.get("texts") or []) if t and len(t.strip()) > 1)
                cs = frozenset(norm(a.get("label") or "") for a in (c.get("actions") or []) if a.get("label"))
                scs = frozenset(x for x in cs if 2 <= len(x) <= 28 and not x.startswith("<view"))
                self.variant_sigs[c["id"]] = (c.get("activity", ""), bool(c.get("overlay")), nt, ts, cs, scs, c.get("parent"))
            if c.get("settled") is False:
                self.ctx["unsettled"].add(c["id"])
        if self.dedup_variants and isinstance(seed.get("variant_aliases"), dict):
            self.variant_aliases.update(seed["variant_aliases"])
        for sid in self.order:
            self.seed_waypoints(sid)
        self.seed_actions = {s["id"]: list(s.get("actions") or []) for s in seed["screens"] if s.get("actions") is not None}
        self.seed_edges_by_from = {}
        for e in seed["edges"]:
            self.seed_edges_by_from.setdefault(e["from"], []).append(dict(e))
        self.edges = [dict(e) for e in seed["edges"] if e["from"] not in only]
        targets = [self.screens[o] for o in only]

        def under(path, s):
            p = s["path"]
            return isinstance(path, dict) and path.get("start") == p.get("start") and \
                list(path.get("steps") or [])[:len(p["steps"])] == list(p["steps"])
        # The seed's findings on screens carried over stand; those on or past a screen walked again are found again.
        self.findings.extend(f for f in seed.get("findings", []) if f.get("kind") not in ("sweep", "compare", "cut-off")
                             and not any(under(f.get("path"), t) for t in targets))
        # A stop of the seed is not carried: this walk goes on from it, and says itself whether it is cut short.
        self.incomplete += [f"seed: {x}" for x in seed.get("incomplete", []) if not x.startswith("stopped (")]
        # Carried screens still to do: the seed's unexplored ones, and the --only ones until they are walked again (their
        # edges are dropped above, so a stop before then must name them).
        self.seed_unexplored = set(seed.get("unexplored", [])) | set(only)
        for sid in self.order:
            if sid not in only:
                self.screen_event(self.screens[sid])
        # First the --only screens: each reached by its stored path and observed again.
        results = self.run_on_pool(targets, self.observe_at)
        seeds, kept = {s["id"]: s for s in seed["screens"]}, set()
        # Another selected path may be the only one that reaches a seed screen. Save those views first
        # so the screen's own read below wins regardless of --only order or where the workers end up parked.
        indirect = set()
        if getattr(self.args, "diff_seed", False):
            for target, result in zip(targets, results):
                obs = result.get("obs")
                if obs and obs["id"] != target["id"] and obs["id"] in seeds and obs["id"] not in indirect:
                    update_view(self.screens[obs["id"]], obs)
                    indirect.add(obs["id"])
        now = {t["id"]: t["id"] for t in targets}  # an --only id -> the screen at its position now
        level = []
        # A path that stops partway (its control is gone) ends on a screen above its own: that screen's own path says which
        # one it is, so those come first. (A Settings screen without its "Choose trip" row was paired with the chooser.)
        for screen, r in sorted(zip(targets, results), key=lambda t: bool(t[1].get("note"))):
            old = screen["id"]
            screen["origin"] = "walked"
            for k in ("captures", "settled", "unsettled", "flaky", "actions", "unlisted", "deps", "unstable"):
                screen.pop(k, None)
            screen["captures"], screen["actions"] = {}, []
            if r.get("crash"):
                self.findings.append(self.crash_finding(r["crash"], screen["path"]))
                screen["flaky"] = "ended on arrival"
                self.unread_seed[old] = "the app crashed" if r["crash"]["kind"] == "crash" else "the app ended on arrival"
                self.explored.add(old)
                self.screen_event(screen)
                continue
            obs = r["obs"]
            stopped_on = self.screens.get(obs["id"])
            # The path stopped partway, on a screen the seed has explored, in the same build: that one is no stand-in for the
            # screen, and walking it again would drop its transitions, with whatever only they lead to.
            keep = bool(r.get("note")) and not getattr(self.args, "diff_seed", False) and stopped_on is not None \
                and stopped_on.get("origin") == "carried" and obs["id"] not in self.seed_unexplored
            if r.get("note"):
                self.finding("replay", f"{old}: the stored path no longer replays ({r['note']}): "
                             + ("kept as the seed had it" if keep else "what it reaches stands for it"), screen["path"])
            if obs["id"] in PSEUDO:
                screen["flaky"] = "the stored path ends the app"
                self.unread_seed[old] = screen["flaky"]
                self.explored.add(old)
                self.screen_event(screen)
                continue
            if obs["id"] == old:
                update_view(screen, obs)
                if screen not in level:
                    level.append(screen)
                continue
            new_id = obs["id"]
            if keep:
                self.screens[old] = {**{k: v for k, v in seeds[old].items() if k not in ("replaces", "cut_off")}, "origin": "carried"}
                self.edges += [dict(e) for e in self.seed_edges_by_from.get(old, [])]
                kept.add(old)
                self.incomplete.append(f"{old} not walked again: its stored path no longer replays ({r['note']})")
                self.screen_event(self.screens[old], explored=False)
                continue
            # The path now arrives at another structure: that is the screen at this position.
            if new_id in self.screens:
                ns = self.screens[new_id]
                if ns.get("origin") == "carried":
                    self.edges = [e for e in self.edges if e["from"] != new_id]
                    for k in ("captures", "settled", "unsettled", "flaky", "unlisted", "deps", "unstable"):
                        ns.pop(k, None)
                    ns["captures"], ns["actions"], ns["origin"] = {}, [], "walked"
                self.order.remove(old)
            else:
                ns = {"id": new_id, "activity": obs["activity"], "nodes": obs["nodes"], "path": screen["path"],
                      "parent": screen["parent"], "depth": screen["depth"], "actions": [], "captures": {},
                      "title": title_of(obs["recs"]), **view_of(obs["recs"]), "origin": "walked"}
                self.screens[new_id] = ns
                self.order[self.order.index(old)] = new_id
            ns.setdefault("replaces", old)
            self.dropped[old] = new_id
            now[old] = new_id
            del self.screens[old]
            if self.dedup_variants:
                self.variant_sigs.pop(old, None)
                if obs.get("recs"):
                    self.variant_sigs[new_id] = self._variant_sig(obs["activity"], obs["recs"], ns.get("parent"))
            # A path that failed on the way (its control is gone) says nothing about other ways to the screen: a carried
            # screen's transition to it stands.
            for e in self.edges:
                if e["to"] == old and not r.get("note"):
                    e["to"] = new_id
            for s in self.screens.values():
                if s.get("parent") == old:
                    s["parent"] = new_id
            if screen["parent"] is None:  # a start now opens on it, whatever led to it before
                ns.update(parent=None, path=screen["path"], depth=screen["depth"])
            level = [x for x in level if x["id"] != old]
            if ns not in level:
                level.append(ns)
            log(f"[{self.name}] {old} is now {new_id}: its path arrives at another structure")
        # A failed path counts as explored for continuation, even if the budget stops us before discovery.
        for sid in self.unread_seed.keys() & indirect:
            del self.unread_seed[sid]
            self.unread_controls.add(sid)
        self.walk(level)
        self.keep_lost(seed)
        if not getattr(self.args, "diff_seed", False):
            self.reattach()
        left = [now[o] for o in only if now[o] in self.screens and now[o] not in self.explored and o not in kept]
        if left:
            self.incomplete.append(f"--max-seconds {self.args.max_seconds}: --only screen(s) not explored: {', '.join(left)}")
            self.cut_by.add("max-seconds")
        self.t_explore = time.time() - t0

    def cut_off(self):
        """The screens no transition leads to from a start, nearest first."""
        seen = {sid for sid, s in self.screens.items() if s.get("parent") is None}
        out, todo = {}, list(seen)
        for e in self.edges:
            out.setdefault(e["from"], []).append(e["to"])
        while todo:
            for t in out.get(todo.pop(), ()):
                if t in self.screens and t not in seen:
                    seen.add(t)
                    todo.append(t)
        return sorted((sid for sid in self.screens if sid not in seen), key=lambda i: (self.screens[i]["depth"], i))

    def reattach(self):
        """A seeded walk replaces the transitions of the screens it walks again, and a carried screen may have hung on one
        of them only. Each such screen's stored path is replayed from launch data: one that still leads there is its way in
        again; else the screen is said to be cut off, not left on the map as if a tap led to it."""
        for sid in self.cut_off():
            if sid not in self.cut_off():
                continue  # it hung on one put back just now
            screen = self.screens[sid]
            if self.budget.out_of_time():
                self.incomplete.append(f"{sid}: no transition leads to it any more, and no time was left to replay its path")
                continue

            def replay(inst, s):
                inst.force_fresh = True
                return self.observe_at(inst, s)
            r = self.run_on_pool([screen], replay)[0]
            steps = screen["path"]["steps"]
            if r.get("crash"):
                self.findings.append(self.crash_finding(r["crash"], screen["path"]))
                why = "it ends the app"
            elif r.get("note"):
                why = r["note"]
            elif r["obs"]["id"] != sid:
                why = f"it leads to {r['obs']['id']}"
            else:
                lost = set(self.cut_off())
                # From the screen furthest along the path that a transition does lead to.
                by = max((s for i, s in self.screens.items() if i not in lost and s["path"].get("start") == screen["path"].get("start")
                          and len(s["path"]["steps"]) < len(steps) and s["path"]["steps"] == steps[:len(s["path"]["steps"])]),
                         key=lambda s: len(s["path"]["steps"]), default=None)
                if by is not None:
                    rest = steps[len(by["path"]["steps"]):]
                    taps = [x.removeprefix("tap-text ") for x in rest if not x.startswith(("drag ", "type "))]
                    # Several taps when a screen between them is gone from the graph: said as such, not as one control's.
                    self.edges.append({"from": by["id"], "action": " > ".join(taps) or rest[-1], "cmd": " > ".join(rest) if len(taps) > 1 else rest[-1],
                                       "kind": "control", "to": sid, "steps": rest, "note": "its stored path still leads here"})
                    screen["parent"] = by["id"]
                    continue
                why = "no screen on it is left"
            screen["cut_off"] = why
            self.finding("cut-off", f"{sid}: no transition leads to it any more, and its stored path does not bring it back ({why})",
                         screen["path"])

    def keep_lost(self, seed):
        """An --only screen whose path failed on the way, and that this walk did not come by otherwise, is still in the app
        where a carried screen leads to it: carried as the seed has it, and not explored, so that it is neither called gone
        nor the same."""
        seeds = {s["id"]: s for s in seed["screens"]}
        for old, new_id in self.dropped.items():
            by = next((e["from"] for e in self.edges if e["to"] == old and e["from"] in self.screens), None)
            if old in self.screens or by is None:
                continue
            self.screens[old] = {**{k: v for k, v in seeds[old].items() if k != "replaces"}, "origin": "carried"}
            self.order.insert(self.order.index(new_id) + 1 if new_id in self.order else len(self.order), old)
            self.edges += [dict(e) for e in self.seed_edges_by_from.get(old, [])]
            for i, s in seeds.items():  # what hung below it hangs there again
                if s.get("parent") == old and self.screens.get(i, {}).get("origin") == "carried":
                    self.screens[i]["parent"] = old
            self.kept_lost[old] = by
            self.incomplete.append(f"{old} not walked again: its stored path no longer replays, and {by}, which was not walked "
                                   "again, still leads to it")

    def observe_at(self, inst, screen):
        """An --only screen's stored path replayed: what it reaches now ({obs}, a {note} when a step failed) or a {crash}.
        Leaves [inst] parked on the reached screen so discover_screen reuses it without a redundant replay or relaunch."""
        note = None
        wp = self.waypoints.get(screen["id"])
        for attempt in range(2):
            try:
                last_obs = inst.reach(screen["path"], waypoints=wp, explore_fast=self.explore_fast,
                                      count_failures=not self.args.no_stability_check)
                obs = last_obs if (last_obs is not None and last_obs["id"] == screen["id"]) else inst.observe(expected_id=screen["id"])
                obs["at"] = time.monotonic()
                s_state = inst.data_state() if inst.from_launch_data() else None
                inst.parked = (obs["id"], obs, s_state)
                return {"obs": obs}
            except ReplayFailed as e:
                note = str(e)
                if attempt:
                    try:
                        obs = inst.observe(expected_id=screen["id"])
                        obs["at"] = time.monotonic()
                        s_state = inst.data_state() if inst.from_launch_data() else None
                        inst.parked = (obs["id"], obs, s_state)
                        return {"obs": obs, "note": note}
                    except Gone as g:
                        return {"crash": g.crash}
            except Gone as e:
                if attempt:
                    return {"crash": e.crash}
        return {"crash": {"kind": "died", "detail": note or "unreachable"}}

    def carry_captures(self, src):
        """The carried screens' captures, linked (else copied) from the seed into OUT."""
        for sid in self.order:
            s = self.screens[sid]
            if s.get("origin") != "carried" or sid in self.captured_now:
                continue
            caps = {}
            for name, rel in (s.get("captures") or {}).items():
                dst = os.path.join(self.out, self.shots, sid, name + ".png")
                os.makedirs(os.path.dirname(dst), exist_ok=True)
                try:
                    try:
                        os.link(src(rel), dst)
                    except OSError:
                        shutil.copyfile(src(rel), dst)
                    caps[name] = f"{self.shots}/{sid}/{name}.png"
                except OSError as e:
                    self.finding("capture", f"{sid} {name}: the seed's capture could not be carried: {e}", s["path"])
            s["captures"] = caps

    def observe_root(self, inst, start):
        for attempt in range(2):
            try:
                inst.reach({"start": start, "steps": []})
                return inst.observe()
            except ReplayFailed as e:
                self.finding("replay", f"start {start}: {e}", {"start": start, "steps": []})
            except Gone as e:
                self.findings.append(self.crash_finding(e.crash, {"start": start, "steps": []}))
        return None

    def seed_waypoints(self, sid):
        """Reconstructs step-by-step waypoint screen ids for a carried screen from its parent chain."""
        if sid in self.waypoints:
            return self.waypoints[sid]
        s = self.screens.get(sid)
        if not s:
            return None
        steps = s["path"]["steps"]
        parent = s.get("parent")
        if not steps or not parent or parent not in self.screens:
            wp = [] if not steps else [None] * (len(steps) - 1) + [sid]
            self.waypoints[sid] = wp
            return wp
        p_steps = self.screens[parent]["path"]["steps"]
        p_wp = self.seed_waypoints(parent)
        if p_wp is not None and len(steps) > len(p_steps) and steps[:len(p_steps)] == p_steps:
            wp = list(p_wp) + [None] * (len(steps) - len(p_steps) - 1) + [sid]
        else:
            wp = [None] * (len(steps) - 1) + [sid]
        self.waypoints[sid] = wp
        return wp

    def _variant_sig(self, act, recs, parent=None):
        norm = lambda s: re.sub(r"\s+", " ", re.sub(r"\b\d+(?:[.,:/-]\d+)*\b", "#", s or "")).strip().lower()
        has_overlay = sum(1 for r in own_windows(recs) if r.depth == 0) > 1
        nt = norm(title_of(recs))
        ts = frozenset(norm(r.text) for r in recs if "v" in r.flags and r.text and len(r.text.strip()) > 1)
        cs = frozenset(norm(a["label"]) for a in candidates(recs, self.skip_re, False)
                       if a["kind"] == "control" and a.get("label"))
        short_cs = frozenset(c for c in cs if 2 <= len(c) <= 28 and not c.startswith("<view"))
        return (act, has_overlay, nt, ts, cs, short_cs, parent)

    def find_variant_match(self, parent_id, obs, edge_cmd=None):
        """Returns an already-known canonical screen id if [obs] is an in-place state mutation (expanded accordion,
        selected day/chip, toggled unit, scrolled viewport) or parameterized list-item template duplicate of it.
        During --diff-seed, never collapses a changed carried destination into its old seed screen."""
        if not self.dedup_variants:
            return None
        sid = obs.get("id")
        if not sid or sid in PSEUDO or sid in self.screens:
            return None
        # In --diff-seed, if the same (parent, cmd) edge previously led to a real canonical carried screen
        # (not a variant edge) and now arrives at a different structure, keep it uncollapsed so the PR diff sees it.
        diff_protected = None
        if getattr(self.args, "diff_seed", False) and parent_id is not None and edge_cmd is not None:
            for se in self.seed_edges_by_from.get(parent_id, ()):
                if se.get("cmd") == edge_cmd and not (se.get("note") or "").startswith("variant of "):
                    sto = se.get("to")
                    if sto and sto != sid and sto in self.screens and self.screens[sto].get("origin") == "carried":
                        diff_protected = sto
                        break
        with self.lock:
            aliased = self.variant_aliases.get(sid)
            if aliased and aliased in self.screens and aliased != diff_protected:
                return aliased
            recs = obs.get("recs")
            if not recs:
                return None
            act, ov, nt, ts, cs, scs, _ = self._variant_sig(obs["activity"], recs, parent_id)
            if len(ts) < 6 and len(cs) < 5:
                return None  # never collapse tiny dialogs/sheets
            def jacc(a, b):
                return (len(a & b) / len(a | b)) if (a and b) else 0.0
            # Rule 1: global same-activity equivalence (in-place mutations, repeated forms/details, scrolled accordions)
            for uid in self.order:
                if uid == diff_protected:
                    continue
                usig = self.variant_sigs.get(uid)
                if not usig or usig[0] != act or usig[1] != ov:
                    continue
                _, _, unt, uts, ucs, uscs, _ = usig
                jt = jacc(ts, uts) if (len(ts) >= 6 and len(uts) >= 6) else 0.0
                jc = jacc(cs, ucs) if (len(cs) >= 5 and len(ucs) >= 5) else 0.0
                jsc = jacc(scs, uscs) if (len(scs) >= 5 and len(uscs) >= 5) else 0.0
                if jt >= 0.65 or jc >= 0.72 or jsc >= 0.78 or (nt and nt == unt and jt >= 0.45):
                    return uid
            # Rule 2: sibling parameterized-list fan-out cap under the same parent
            if parent_id is not None:
                for uid in self.order:
                    if uid == diff_protected:
                        continue
                    usig = self.variant_sigs.get(uid)
                    if not usig or usig[0] != act or usig[1] != ov or usig[6] != parent_id:
                        continue
                    _, _, _, uts, ucs, uscs, _ = usig
                    jt = jacc(ts, uts) if (len(ts) >= 6 and len(uts) >= 6) else 0.0
                    jc = jacc(cs, ucs) if (len(cs) >= 5 and len(ucs) >= 5) else 0.0
                    jsc = jacc(scs, uscs) if (len(scs) >= 5 and len(uscs) >= 5) else 0.0
                    shared_short = sum(1 for c in (scs & uscs) if any(ch.isalpha() for ch in c))
                    if jc >= 0.55 or jt >= 0.50 or jsc >= 0.68 or shared_short >= 6:
                        return uid
            return None

    def add_screen(self, obs, path, parent, depth, step_count=0):
        s = {"id": obs["id"], "activity": obs["activity"], "nodes": obs["nodes"], "path": path, "parent": parent,
             "depth": depth, "actions": [], "captures": {}, "title": title_of(obs["recs"]),
             **view_of(obs["recs"]), "origin": "walked"}
        if sum(1 for r in own_windows(obs["recs"]) if r.depth == 0) > 1:
            s["overlay"] = True
        self.screens[s["id"]] = s
        self.order.append(s["id"])
        self.first_recs[s["id"]] = obs.get("recs")
        if self.dedup_variants and obs.get("recs"):
            with self.lock:
                self.variant_sigs[s["id"]] = self._variant_sig(obs["activity"], obs["recs"], parent)
        steps = path["steps"]
        if not steps or parent is None:
            self.waypoints[s["id"]] = []
        else:
            p_wp = self.waypoints.get(parent)
            if p_wp is not None and step_count > 0 and len(p_wp) + step_count == len(steps):
                self.waypoints[s["id"]] = list(p_wp) + [None] * (step_count - 1) + [s["id"]]
            else:
                self.waypoints[s["id"]] = [None] * (len(steps) - 1) + [s["id"]]
        return s

    def arrive(self, inst, screen, extra=(), lenient=False, waypoints=None, explore_fast=False, relaunch=True, need_deps=False):
        """At the screen, [extra] steps done. [lenient]: a flaky screen, which may now show another structure of the
        same activity, or be behind a label that live data changed (its path's taps tried by their coordinates)."""
        if not lenient:
            return inst.reach_screen(screen, extra, waypoints=waypoints, explore_fast=explore_fast, relaunch=relaunch, need_deps=need_deps)
        got = inst.reach_screen(screen, extra, patient=explore_fast, alt=self.alt_paths.get(screen["id"]), lenient=True,
                                waypoints=waypoints, explore_fast=explore_fast, relaunch=relaunch, need_deps=need_deps)
        if got.get("drift"):
            # Any screen of the activity would pass (one activity holds every screen of a Compose app): not another
            # screen the walk knows, and one with some of the controls the screen had when it was found.
            if got["id"] in self.screens:
                raise ReplayFailed(f"replay reached {got['id']}, another screen, not {screen['id']}")
            if not self.alike(self.first_recs.get(screen["id"]) or [], got["recs"]):
                raise ReplayFailed(f"replay reached {got['id']}, which has too few of {screen['id']}'s controls")
        return got

    def alike(self, first, now):
        """Whether [now] has at least half of the named controls [first] had. An unlabeled control says nothing: its label
        is its class and place ("<Button at 118,1646>"), the same on every screen with a bottom bar."""
        def named(recs):
            return {c for c in self.control_set(recs) if not c.startswith("<")}
        mine, theirs = named(first), named(now)
        if not mine:
            mine, theirs = self.control_set(first), self.control_set(now)
        return not mine or 2 * len(mine & theirs) >= len(mine)

    def hold(self, inst, obs):
        """[obs], a structure the walk has not seen, once it has lasted HOLD_S; else what it became, remembered (early),
        so that the next time it is read too soon it is waited out."""
        seen = {obs["id"]}
        for _ in range(3):
            if obs["id"] in PSEUDO:
                break
            time.sleep(HOLD_S)
            later = inst.observe()
            if later["id"] == obs["id"]:
                return later
            if later["id"] in seen:  # it goes back and forth: the first is as good as any
                break
            if later["id"] not in PSEUDO:
                with self.lock:
                    self.early[obs["id"]] = later["id"]
            seen.add(later["id"])
            obs = later
        return obs

    def capture_inline(self, inst, screen):
        """Takes the default combination's capture while the instance is already cleanly on [screen] during explore."""
        if not self.inline_capture or (screen["depth"] < 1 and not self.is_seeded):
            return
        name = self.default_combo_name
        if name in screen.get("captures", {}):
            return
        base_dir = os.path.join(self.out, self.shots, screen["id"])
        os.makedirs(base_dir, exist_ok=True)
        staged = os.path.join(inst.stage, "capture.png")
        try:
            settled = inst.last_settled and (screen["id"] not in self.ctx["unsettled"])
            inst.expect_ok(f"shot {staged}")
            shutil.move(staged, os.path.join(base_dir, name + ".png"))
            screen["captures"][name] = f"{self.shots}/{screen['id']}/{name}.png"
            screen["settled"] = settled if "settled" not in screen else settled and screen["settled"]
            if not settled:
                screen.setdefault("unsettled", []).append(name)
        except ReplayFailed:
            pass

    def discover_screen(self, inst, entry):
        """Reaches [entry]'s screen, captures the default combo inline when enabled, reads deps, fills fields and scrolls
        to list its controls. Returns (ok, still_at_screen, state_at_screen)."""
        screen = entry["screen"]
        args = self.args
        wp = self.waypoints.get(screen["id"])
        here = None
        parked_state = None
        lenient = False  # the screen's path does not replay to it: its controls are tried where the path leads now
        flaky = None
        aliases = set()  # structures that are this screen: scrolled, or a flaky screen's other arrivals
        parked = getattr(inst, "parked", None)
        inst.parked = None
        if parked is not None and parked[0] == screen["id"]:
            here, parked_state = parked[1], parked[2]
        else:
            for attempt in range(3):
                try:
                    here = inst.reach_screen(screen, patient=attempt == 2, waypoints=wp, explore_fast=self.explore_fast,
                                             need_deps=bool(args.record_deps), count_failures=not args.no_stability_check)
                    break
                except ReplayFailed as e:
                    flaky = str(e)
                    inst.force_fresh = True  # not again on data another replay wrote to
                except Gone as e:
                    entry["findings"].append(self.crash_finding(e.crash, screen["path"]))
                    entry["flaky"] = "ended on arrival"
                    entry["failed"] = True
                    return False, False, None, ()
        if here is None and args.deterministic:
            # --deterministic: a route that does not replay to the same screen is not walked past.
            entry["findings"].append({"kind": "flaky", "detail": f"{screen['id']}: {flaky}; not walked (--deterministic)",
                                      "path": screen["path"], "build": self.name})
            entry["flaky"] = f"{flaky}; not walked (--deterministic)"
            entry["failed"] = True
            return False, False, None, ()
        if here is None:
            # Not a dead end: the walk reached this screen once, so its controls (as it showed them then) are tried on
            # what its path reaches now in the same activity, and what they lead to is followed. Still flaky.
            entry["findings"].append({"kind": "flaky", "detail": f"{screen['id']}: {flaky}", "path": screen["path"], "build": self.name})
            lenient = True
            try:
                here = self.arrive(inst, screen, lenient=True, waypoints=wp, explore_fast=self.explore_fast, need_deps=bool(args.record_deps))
            except ReplayFailed as e:
                entry["flaky"] = f"{flaky}; then {e}"
                entry["failed"] = True
                return False, False, None, ()
            except Gone as e:
                entry["findings"].append(self.crash_finding(e.crash, screen["path"]))
                entry["flaky"] = flaky
                entry["failed"] = True
                return False, False, None, ()
            flaky += "; its controls were tried where its path leads now"
            if here.get("drift"):
                aliases.add(here["id"])
            if self.first_recs.get(screen["id"]):
                here = dict(here, recs=self.first_recs[screen["id"]])
        entry["here"] = here
        entry["lenient"] = lenient
        if lenient:
            entry["flaky"] = flaky
            entry["relaunch_needed"] = True
        try:
            self.capture_inline(inst, screen)
        except Gone as e:
            entry["findings"].append(self.crash_finding(e.crash, screen["path"]))
            entry["flaky"] = flaky or "ended on arrival"
            entry["failed"] = True
            return False, False, None, ()
        if args.record_deps:
            # The span from the `restart` that began this replay to the screen read as settled (docs/crawl.md).
            try:
                entry["deps"] = inst.read_deps()
            except Gone as e:
                entry["findings"].append(self.crash_finding(e.crash, screen["path"]))
                entry["flaky"] = "ended on arrival"
                entry["failed"] = True
                return False, False, None, ()
        if not lenient and not args.no_stability_check:
            try:
                entry["unstable"] = self.instability(inst, here)
            except Gone as e:
                entry["findings"].append(self.crash_finding(e.crash, screen["path"]))
                entry["flaky"] = "ended on arrival"
                entry["failed"] = True
                return False, False, None, ()
        prep = []
        filled = None
        if args.fill is not None:
            for a in candidates(here["recs"], self.skip_re, args.tap_unlabeled):
                if a["kind"] == "field":
                    prep += [f"tap {a['x']} {a['y']}", f"type {args.fill}"]
            try:
                if prep:
                    inst.uncover()
                for step in prep:
                    inst.expect_ok(step)
                inst.settle(SETTLE)
                _, filled = inst.read_ui()
            except ReplayFailed:
                prep = []
            except Gone as e:
                entry["findings"].append(self.crash_finding(e.crash, self.full_path(screen, prep)))
                entry["flaky"] = "ended while filling fields"
                entry["failed"] = True
                return False, False, None, ()
        entry["prep"] = prep
        recs = filled if prep and filled is not None else here["recs"]
        entry["sig"] = screen_sig(recs)
        entry["sig_by_prefix"] = {(): entry["sig"]}
        acts = [a for a in candidates(recs, self.skip_re, args.tap_unlabeled) if a["kind"] == "control"]
        # Controls below the fold: scroll and read again, until nothing new shows.
        reuse_seed_controls = (self.diff_controls in ("none", "changed") and not screen.get("replaces")
                               and screen["id"] in self.seed_actions)
        scrolls = []
        seen = {a["label"] for a in acts}
        max_scrolls = 0 if (reuse_seed_controls and self.diff_controls == "none") else args.max_scrolls
        left = False
        for k in range(1, max_scrolls + 1):
            sc = scroll_cmd(recs)
            if not sc:
                break
            try:
                inst.uncover()
                inst.expect_ok(sc)
                inst.settle_step(sc, self.explore_fast)
                _, scrolled = inst.read_ui()
            except ReplayFailed as e:
                # The list may still be moving under the finger: what shows is no place to try a control or to read an id.
                left = entry["unlisted"] = True
                entry["findings"].append({"kind": "flaky", "path": screen["path"], "build": self.name,
                                          "detail": f"{screen['id']}: controls below the fold were not all listed ({e})"})
                break
            except Gone as e:
                entry["findings"].append(self.crash_finding(e.crash, self.full_path(screen, prep + scrolls + [sc])))
                entry["flaky"] = "ended while scrolling"
                entry["failed"] = True
                return False, False, None, ()
            if sum(r.depth == 0 for r in own_windows(scrolled, True)) < sum(r.depth == 0 for r in own_windows(recs, True)):
                # The drag closed a window (a dropdown, a menu): what shows now is the screen under it, not this one scrolled.
                left = True
                break
            scrolls.append(sc)
            recs = scrolled
            sid = structure(here["activity"], recs)[0]
            aliases.add(sid)
            if sid != screen["id"]:
                entry["scrolled"].add(sid)
            entry["sig_by_prefix"][tuple(scrolls)] = screen_sig(recs)
            fresh = [a for a in candidates(recs, self.skip_re, args.tap_unlabeled, scrolls=k) if a["kind"] == "control"
                     and a["label"] not in seen]
            if not fresh:
                break
            for a in fresh:
                seen.add(a["label"])
                a["prefix"] = list(scrolls)
            acts += fresh
        for a in acts:
            a.setdefault("prefix", [])
        entry["acts"] = acts
        entry["aliases"] = aliases
        if len(acts) > args.max_actions:
            entry["findings"].append({"kind": "note", "detail": f"{screen['id']}: {len(acts)} controls, the first {args.max_actions} tried",
                                      "path": screen["path"], "build": self.name})
        def norm_label(lbl):
            return re.sub(r"\d+", "#", lbl)

        prev_labels = ({norm_label(a["label"]) for a in self.seed_actions[screen["id"]] if a.get("kind") == "control"}
                       if reuse_seed_controls else set())
        carried_by_action = ({e["action"]: e for e in self.seed_edges_by_from.get(screen["id"], []) if e.get("kind") == "control"}
                             if reuse_seed_controls else {})
        carried_by_norm = ({norm_label(e["action"]): e for e in self.seed_edges_by_from.get(screen["id"], []) if e.get("kind") == "control"}
                           if reuse_seed_controls else {})
        for idx, a in enumerate(acts[:args.max_actions]):
            if a["skipped"]:
                entry["edges_by_idx"][idx] = {"label": a["label"], "cmd": a["cmd"], "kind": "skipped", "to": {"id": "SKIPPED"},
                                              "steps": [], "note": a["skipped"]}
            elif reuse_seed_controls and (self.diff_controls == "none" or norm_label(a["label"]) in prev_labels):
                ce = carried_by_action.get(a["label"]) or carried_by_norm.get(norm_label(a["label"]))
                target_id = ce.get("to") if ce else None
                if ce and (target_id is None or target_id in self.screens or target_id in PSEUDO):
                    edge = {"label": a["label"], "cmd": ce.get("cmd", a["cmd"]), "kind": "control",
                            "to": {"id": target_id}, "steps": list(ce.get("steps") or [])}
                    if ce.get("note"):
                        edge["note"] = ce["note"]
                    entry["edges_by_idx"][idx] = edge
                elif self.diff_controls == "none":
                    entry["edges_by_idx"][idx] = {"label": a["label"], "cmd": a["cmd"], "kind": "skipped",
                                                  "to": {"id": "SKIPPED"}, "steps": [], "note": "not tapped (--diff-controls none)"}
                else:
                    entry["todo"].append((idx, a))
            else:
                entry["todo"].append((idx, a))
        at_ok = not lenient and not left
        at_prefix = tuple(scrolls)
        if parked_state is not None and not scrolls and not prep:
            s_state = parked_state
        else:
            try:
                s_state = inst.data_state(use_cache=not scrolls and not prep) if inst.from_launch_data() else None
            except Gone:
                at_ok, s_state = False, None
        return True, at_ok, s_state, at_prefix

    def instability(self, inst, here):
        """Why [here], the screen as discover_screen read it on arrival, is no baseline to compare a later walk with, or
        None: its content changed when read again --stable-ms later (texts, controls' states: a counter, data arriving
        after `settle`), or requests of the app failed while its path was replayed (a screen reached then may show an
        error state, or a part left empty, that the next walk does not: docs/crawl.md "Unstable screens")."""
        why = []
        wait = self.args.stable_ms / 1000 - (time.monotonic() - here.get("at", 0))
        if wait > 0:
            time.sleep(wait)
        act, recs = inst.read_ui()
        if act != here["activity"] or structure(act, recs)[0] != here["id"]:
            why.append(f"read again {self.args.stable_ms} ms later it was another screen ({structure(act, recs)[0] if act != 'none' else 'the app had ended'})")
        elif screen_sig(recs) != screen_sig(here["recs"]):
            old, new = texts_list(here["recs"]), texts_list(recs)
            lost = [t for t in old if t not in new][:3]
            gained = [t for t in new if t not in old][:3]
            what = "; ".join([f"'{t[:40]}' gone" for t in lost] + [f"'{t[:40]}' appeared" for t in gained]) or "a control's state changed"
            why.append(f"its content changed when read again {self.args.stable_ms} ms later: {what}")
        base = getattr(inst, "failures_base", None)
        got = inst.net_failures() if base is not None else None
        if got is not None and got[0] > base:
            n = got[0] - base
            last = " | ".join(got[1].split(" | ")[-n:])[-300:] if got[1] else ""  # those of this reach (5 at most)
            why.append(f"{n} request{'s' if n != 1 else ''} of the app failed while it was reached" + (f" (last: {last})" if last else ""))
        return "; ".join(why) or None

    def control_set(self, recs):
        """A screen's controls by label, numbers left out (a temperature, a count): what stays of it as its data changes."""
        return frozenset(re.sub(r"\d+", "#", a["label"]) for a in candidates(recs, self.skip_re, True)
                         if a["kind"] == "control")

    def explore_level(self, level):
        """Explores every screen in [level] across the instance pool with action-level work stealing, in-place reuse,
        and self-verifying warm restarts (avoiding JVM relaunches when only navigation writes are present)."""
        if not level:
            return []
        entries = [{"screen": s, "discovered": False, "here": None, "sig": None, "sig_by_prefix": {}, "prep": [], "acts": [],
                    "aliases": set(), "scrolled": set(), "deps": None, "flaky": None, "unstable": None, "lenient": False, "failed": False,
                    "todo": [], "next_pos": 0, "edges_by_idx": {}, "findings": [], "truncated": False,
                    "back_failed": False, "failed_returns": set(), "relaunch_needed": False, "restart_misses": 0, "arrive_misses": 0,
                    "clean_missed": False, "unlisted": False} for s in level]
        cond = threading.Condition()
        undiscovered = list(entries)
        discovered = []
        in_discovery = [0]

        def pop_todo(entry, pref=None):
            """Pops the next action from [entry]['todo']. When parked at scroll prefix [pref], prefers an action at
            [pref] (exact in-place) or extending [pref] (scroll-forward in-place) to avoid re-replaying from root."""
            todo = entry["todo"]
            pos = entry["next_pos"]
            if pos >= len(todo):
                return None
            if pref is not None:
                pick = None
                for k in range(pos, len(todo)):
                    ap = tuple(todo[k][1]["prefix"])
                    if ap == pref:
                        pick = k
                        break
                    if pick is None and len(ap) > len(pref) and ap[:len(pref)] == pref:
                        pick = k
                if pick is not None and pick != pos:
                    todo[pos], todo[pick] = todo[pick], todo[pos]
            item = todo[pos]
            entry["next_pos"] = pos + 1
            return item

        def unseen(to, screen, a):
            """Whether [to] would become a new screen on this one reading."""
            return (to["id"] not in PSEUDO and to["id"] not in self.screens and to["id"] not in self.proved
                    and self.find_variant_match(screen["id"], to, edge_cmd=a["cmd"]) is None)

        def tap(inst, a, alt, state):
            """Tries the control [a] of the screen [inst] is on, the app's data being [state]: (whether the app came to
            rest, the screen after it)."""
            def send():
                try:
                    inst.expect_ok(a["cmd"])
                except ReplayFailed as e:
                    # tap-text compares the label as the app has it; `nodes tree` flattens tabs and line breaks
                    if not a["cmd"].startswith("tap-text") or "not found" not in str(e):
                        raise
                    inst.wait_longer()  # a label that comes with data still loading
                    try:
                        inst.expect_ok(a["cmd"])
                    except ReplayFailed:
                        if self.args.deterministic:
                            raise  # the label is there or not from one launch to the next: its old place is a guess
                        a["cmd"] = alt
                        inst.tap_checked(a["cmd"])
                settled = inst.settle(SETTLE)
                inst.say("pick cancel")
                return settled, inst.observe()

            inst.uncover()  # else this control would be recorded as leading where one of the old screen's does
            before = inst.look() if self.explore_fast else None
            moving = inst.moving
            settled, to = send()
            if moving and inst.ignored(a["cmd"], before, to) and (state is None or inst.data_state() == state):
                # Nothing changed, on the screen or in the app's data: a control that does nothing here, or a tap lost while
                # the screen was still moving. Once more at rest, unless an answer has come meanwhile.
                settled = inst.settle(SETTLE, full=True)
                now = inst.observe()
                if not inst.ignored(a["cmd"], before, now):
                    return settled, now
                a["sent"] = 2
                settled, to = send()
            return settled, to

        def worker(inst):
            cur = None
            at_screen = False
            at_prefix = ()
            try_restart = False
            state_at_s = None
            while not STOPPING.is_set():
                if self.budget.out_of_time():
                    return
                mode = None
                entry = None
                act_idx = act = None
                with cond:
                    while True:
                        if STOPPING.is_set() or self.budget.out_of_time():
                            return
                        if cur is not None and (at_screen or try_restart) and cur["next_pos"] < len(cur["todo"]):
                            act_idx, act = pop_todo(cur, at_prefix if at_screen else None)
                            mode, entry = "action", cur
                            break
                        if undiscovered:
                            p = getattr(inst, "parked", None)
                            pick = next((i for i, e in enumerate(undiscovered) if p is not None and e["screen"]["id"] == p[0]), 0)
                            entry = undiscovered.pop(pick)
                            in_discovery[0] += 1
                            mode = "discover"
                            break
                        if cur is not None and cur["next_pos"] < len(cur["todo"]):
                            act_idx, act = pop_todo(cur, at_prefix if at_screen else None)
                            mode, entry = "action", cur
                            break
                        best = None
                        best_rem = 0
                        for e in discovered:
                            rem = len(e["todo"]) - e["next_pos"]
                            if rem > best_rem:
                                best, best_rem = e, rem
                        if best is not None:
                            act_idx, act = pop_todo(best)
                            cur = best
                            at_screen = False
                            at_prefix = ()
                            try_restart = False
                            state_at_s = None
                            mode, entry = "action", best
                            break
                        if in_discovery[0] > 0:
                            cond.wait(timeout=0.05)
                            continue
                        return
                if mode == "discover":
                    ok, at_ok, s_state, disc_prefix = self.discover_screen(inst, entry)
                    with cond:
                        entry["discovered"] = True
                        in_discovery[0] -= 1
                        if ok:
                            discovered.append(entry)
                        cond.notify_all()
                    if ok:
                        cur, at_screen, at_prefix, try_restart, state_at_s = (
                            entry, at_ok, disc_prefix if at_ok else (),
                            (not at_ok and s_state is not None and not entry["lenient"]), s_state)
                    else:
                        cur, at_screen, at_prefix, try_restart, state_at_s = None, False, (), False, None
                    continue
                # mode == "action"
                screen = entry["screen"]
                prep = entry["prep"]
                a = act
                want_prefix = tuple(a["prefix"])
                steps = prep + a["prefix"] + [a["cmd"]]
                alt = f"tap {a['x']} {a['y']}"
                note = None
                lenient = entry["lenient"]
                wp = self.waypoints.get(screen["id"])
                arrived = astray = False
                try:
                    if at_screen and len(want_prefix) >= len(at_prefix) and want_prefix[:len(at_prefix)] == at_prefix:
                        # Already on [screen] at [at_prefix]: apply any remaining scroll steps in place.
                        for step in want_prefix[len(at_prefix):]:
                            inst.expect_ok(step)
                            inst.settle_step(step, self.explore_fast)
                    else:
                        reused = False
                        if (try_restart and not lenient and state_at_s is not None and inst.from_launch_data()
                                and not inst.recycle_due()):
                            try:
                                got = inst.reach_screen(screen, waypoints=wp, explore_fast=self.explore_fast, relaunch=False)
                                if screen_sig(got["recs"]) == entry["sig"]:
                                    if prep or a["prefix"]:
                                        inst.uncover()
                                    for step in prep + a["prefix"]:
                                        inst.expect_ok(step)
                                        inst.settle_step(step, self.explore_fast)
                                    state_at_s = inst.data_state(use_cache=not prep and not a["prefix"])
                                    reused = True
                                else:
                                    with cond:
                                        entry["restart_misses"] += 1
                                        if entry["restart_misses"] >= 3:
                                            entry["relaunch_needed"] = True
                            except ReplayFailed:
                                with cond:
                                    entry["restart_misses"] += 1
                                    if entry["restart_misses"] >= 3:
                                        entry["relaunch_needed"] = True
                        if not reused:
                            try:
                                got = self.arrive(inst, screen, prep + a["prefix"], lenient, waypoints=wp, explore_fast=self.explore_fast)
                            except ReplayFailed:
                                if lenient or self.args.deterministic:
                                    raise
                                # It replayed for the screen and not now: once more, from launch data and in no hurry
                                # (not for each control of a screen that such a replay has missed).
                                try:
                                    if entry["clean_missed"]:
                                        raise ReplayFailed("missed from launch data before")
                                    inst.force_fresh = True
                                    got = inst.reach_screen(screen, prep + a["prefix"], patient=True, waypoints=wp,
                                                            explore_fast=self.explore_fast)
                                except ReplayFailed:
                                    entry["clean_missed"] = True
                                    # Then this control where the path leads now.
                                    got = self.arrive(inst, screen, prep + a["prefix"], True, waypoints=wp, explore_fast=self.explore_fast)
                            if got.get("drift"):
                                with cond:
                                    entry["aliases"].add(got["id"])
                                note = "tried on another structure of this screen (its replay is flaky)"
                            state_at_s = inst.data_state(use_cache=not prep and not a["prefix"]) if inst.from_launch_data() else None
                    arrived = True
                    with cond:
                        entry["arrive_misses"] = 0
                    at_screen = False
                    at_prefix = ()
                    try_restart = False
                    settled, to = tap(inst, a, alt, state_at_s)
                    steps = prep + a["prefix"] + [a["cmd"]]
                    with self.lock:
                        grown = self.early.get(to["id"])
                    if grown is not None and to["id"] not in self.screens:
                        later = inst.wait_waypoint(grown, exact=True)
                        to = later if later["id"] == grown else to
                    if self.explore_fast and unseen(to, screen, a):
                        to = self.hold(inst, to)
                    if self.explore_fast and not lenient and not inst.pristine(state_at_s) and unseen(to, screen, a):
                        # Reached after other replays had written to the app's data (a visit counted, a setting changed):
                        # its own path starts from launch data and may lead elsewhere. That is what the control leads to.
                        inst.force_fresh = True
                        first = to
                        try:
                            inst.reach_screen(screen, prep + a["prefix"], patient=True, waypoints=wp, explore_fast=self.explore_fast)
                            state_at_s = inst.data_state(use_cache=not prep and not a["prefix"])
                            inst.settle(SETTLE, full=True)
                            before = inst.look()
                            settled, to = tap(inst, a, alt, state_at_s)
                            if inst.ignored(a["cmd"], before, to) and (state_at_s is None or inst.data_state() == state_at_s):
                                # It led somewhere and now does nothing at all: a lost tap looks the same, so once more.
                                inst.settle(SETTLE, full=True)
                                a["sent"] = 2
                                settled, to = tap(inst, a, alt, state_at_s)
                            if unseen(to, screen, a):
                                to = self.hold(inst, to)
                            if to["id"] != first["id"]:
                                note = f"on data other replays had written it led to {first['id']}"
                        except ReplayFailed as e:
                            # The control did lead there: kept, and said not to be proved. The instance is elsewhere now.
                            to, astray = first, True
                            note = f"seen on data other replays had written, and not from launch data ({e})"
                    if to["id"] not in PSEUDO and not astray:
                        with self.lock:
                            self.proved.add(to["id"])
                    if not settled and to["id"] not in PSEUDO:
                        with self.ctx["lock"]:
                            self.ctx["unsettled"].add(to["id"])
                    # Inline capture for newly discovered screens (depth >= 1) while the instance is already cleanly on [to].
                    if (self.inline_capture and not astray and to["id"] not in PSEUDO and to["id"] not in self.screens
                            and self.find_variant_match(screen["id"], to, edge_cmd=a["cmd"]) is None):
                        take_shot = False
                        with self.lock:
                            if to["id"] not in self.inline_shots:
                                self.inline_shots[to["id"]] = None  # reserve so only one worker captures it
                                take_shot = True
                        if take_shot:
                            base_dir = os.path.join(self.out, self.shots, to["id"])
                            os.makedirs(base_dir, exist_ok=True)
                            staged = os.path.join(inst.stage, "capture.png")
                            try:
                                inst.expect_ok(f"shot {staged}")
                                dst_rel = f"{self.shots}/{to['id']}/{self.default_combo_name}.png"
                                shutil.move(staged, os.path.join(self.out, dst_rel))
                                with self.lock:
                                    self.inline_shots[to["id"]] = (dst_rel, bool(settled))
                            except ReplayFailed:
                                with self.lock:
                                    self.inline_shots.pop(to["id"], None)
                    if to["id"] == "EXIT":
                        edge = {"label": a["label"], "cmd": a["cmd"], "kind": "control", "to": {"id": "EXIT"}, "steps": steps,
                                "note": "the app has no activity left"}
                    else:
                        edge = {"label": a["label"], "cmd": a["cmd"], "kind": "control", "to": to, "steps": steps, "alt": alt}
                        if note:
                            edge["note"] = note
                    with cond:
                        entry["edges_by_idx"][act_idx] = edge
                        more_here = entry["next_pos"] < len(entry["todo"]) and not astray
                except ReplayFailed as e:
                    with cond:
                        entry["edges_by_idx"][act_idx] = {"label": a["label"], "cmd": a["cmd"], "kind": "control",
                                                          "to": {"id": "FAILED"}, "steps": steps, "note": str(e)}
                        if not arrived:
                            # The screen's path, not this control, failed. A flaky screen's replay that lands elsewhere
                            # tends to land there every time: after a few in a row, its other controls are not given a
                            # launch each to find that out again (they are FAILED edges with the same note).
                            entry["arrive_misses"] += 1
                            if entry["arrive_misses"] >= ARRIVE_MISSES:
                                note = f"not tried: {entry['arrive_misses']} replays in a row missed the screen ({e})"
                                while entry["next_pos"] < len(entry["todo"]):
                                    i, rest = entry["todo"][entry["next_pos"]]
                                    entry["next_pos"] += 1
                                    entry["edges_by_idx"][i] = {"label": rest["label"], "cmd": rest["cmd"], "kind": "control",
                                                                "to": {"id": "FAILED"}, "steps": prep + rest["prefix"] + [rest["cmd"]],
                                                                "note": note}
                                entry["flaky"] = entry["flaky"] or note
                                if not any(f.get("detail", "").startswith(f"{screen['id']}: controls not tried") for f in entry["findings"]):
                                    entry["findings"].append({"kind": "flaky", "path": screen["path"], "build": self.name,
                                                              "detail": f"{screen['id']}: controls not tried after {ARRIVE_MISSES} replays in a row missed it ({e})"})
                    at_screen = False
                    at_prefix = ()
                    try_restart = False
                    continue
                except Gone as e:
                    steps = prep + a["prefix"] + [a["cmd"]]  # by its coordinates, when its label was not there
                    f = self.crash_finding(e.crash, self.full_path(screen, steps + [a["cmd"]] * (a.get("sent", 1) - 1)))
                    with cond:
                        entry["findings"].append(f)
                        entry["edges_by_idx"][act_idx] = {"label": a["label"], "cmd": a["cmd"], "kind": "control",
                                                          "to": {"id": "CRASH" if f["kind"] == "crash" else "EXIT"}, "steps": steps,
                                                          "note": f["detail"].splitlines()[0][:200]}
                    at_screen = False
                    at_prefix = ()
                    try_restart = False
                    state_at_s = None
                    continue
                # Speculative in-place return or warm restart when exploring [screen].
                if more_here and not prep and not lenient and to["id"] not in PSEUDO:
                    ret_cmd = None
                    want_sig = entry["sig_by_prefix"].get(want_prefix, entry["sig"])
                    same_ids = {screen["id"]} | entry["aliases"]
                    try:
                        clean_disk = (not inst.from_launch_data()) or (state_at_s is not None and inst.data_state() == state_at_s)
                        if clean_disk:
                            if to["id"] in same_ids and screen_sig(to["recs"]) == want_sig:
                                at_screen = True
                                at_prefix = want_prefix
                            elif to["id"] not in same_ids:
                                dc = dismiss_cmd(to["recs"], self.skip_re)
                                if dc and (to["id"], dc) in entry["failed_returns"]:
                                    dc = None
                                back_ok = (not entry["back_failed"]) and ((to["id"], "back") not in entry["failed_returns"])
                                if to["activity"] != screen["activity"]:
                                    ret_cmd = "back" if back_ok else dc
                                else:
                                    ret_cmd = dc or ("back" if back_ok else None)
                                if ret_cmd:
                                    inst.expect_ok(ret_cmd)
                                    obs = inst.wait_waypoint(screen["id"], prev_id=to["id"], timeout=0.18)
                                    if self.explore_fast and to["activity"] == screen["activity"] and obs["id"] in same_ids:
                                        # As in uncover: what was left may still be fading out over this screen.
                                        inst.settle(SETTLE, full=True)
                                        obs = inst.look()
                                    if obs["id"] == "EXIT":
                                        entry["failed_returns"].add((to["id"], ret_cmd))
                                        if ret_cmd == "back":
                                            entry["back_failed"] = True
                                        inst.quit()
                                        state_at_s = None
                                    elif obs["id"] in same_ids and screen_sig(obs["recs"]) == want_sig:
                                        if (not inst.from_launch_data()) or inst.data_state() == state_at_s:
                                            at_screen = True
                                            at_prefix = want_prefix
                                    elif obs["id"] == screen["id"] and screen_sig(obs["recs"]) == entry["sig"]:
                                        if (not inst.from_launch_data()) or inst.data_state() == state_at_s:
                                            at_screen = True
                                            at_prefix = ()
                                    else:
                                        entry["failed_returns"].add((to["id"], ret_cmd))
                                        # Only disable hardware `back` globally for this screen after repeated misses
                                        # (a single filter-chip or modal miss should not disable `back` for sub-screens).
                                        if ret_cmd == "back" and sum(1 for _, rc in entry["failed_returns"] if rc == "back") >= 3:
                                            entry["back_failed"] = True
                        if not at_screen and state_at_s is not None and (clean_disk or (self.explore_fast and not entry["relaunch_needed"])):
                            # Next action on this screen can try self-verifying warm `restart` (which verifies exact
                            # id + screen_sig and falls back to a clean JVM relaunch if disk state affected the screen).
                            if inst.proc is not None and inst.proc.poll() is None:
                                try_restart = True
                    except ReplayFailed:
                        if ret_cmd:
                            entry["failed_returns"].add((to["id"], ret_cmd))
                    except Gone as e:
                        # The forward edge is already recorded. Closing the last activity on Back
                        # is normal, but a crash or watchdog exit during return needs its own repro.
                        if e.crash.get("kind") == "crash" or e.crash.get("exit"):
                            path = self.full_path(screen, steps + ([ret_cmd] if ret_cmd else []))
                            with cond:
                                entry["findings"].append(self.crash_finding(e.crash, path))
                        if ret_cmd == "back":
                            entry["back_failed"] = True
                        inst.close()
                        state_at_s = None

        with concurrent.futures.ThreadPoolExecutor(len(self.instances)) as ex:
            list(ex.map(worker, self.instances))

        results = []
        for entry in entries:
            if not entry["discovered"]:
                results.append(None)
                continue
            screen = entry["screen"]
            if getattr(self.args, "diff_seed", False):
                # Discovery can end after reading the text but before returning any controls.
                here = entry["here"]
                matched = here is not None and here["id"] == screen["id"]
                if matched and screen["id"] in self.unread_controls:  # its own path failed on the first attempt
                    update_view(screen, here)
                if entry["failed"] or not matched:
                    self.unread_controls.add(screen["id"])
                else:
                    self.unread_controls.discard(screen["id"])
            acts = entry["acts"]
            aliases = entry["aliases"]
            edges = [entry["edges_by_idx"][i] for i in sorted(entry["edges_by_idx"])]
            # A flaky screen's control that leads to the same controls and title in the same activity (a refresh) is
            # this screen with other data, not a new screen: followed, each would be a new flaky screen, level after level.
            mine = self.control_set(entry["here"]["recs"]) if entry["lenient"] and entry["here"] else None
            for e in edges:
                to = e["to"]
                if to["id"] in entry["scrolled"] and to["id"] in self.screens and len(e["steps"]) == len(entry["prep"]) + 1:
                    continue  # tried unscrolled, and it leads to a screen of its own that looks like this one scrolled
                if to["id"] in aliases:
                    e["to"] = {"id": screen["id"]}
                elif mine and to.get("recs") is not None and to.get("activity") == screen["activity"] \
                        and self.control_set(to["recs"]) == mine \
                        and re.sub(r"\d+", "#", title_of(to["recs"])) == re.sub(r"\d+", "#", title_of(entry["here"]["recs"])):
                    e["to"] = {"id": screen["id"]}
                    e["note"] = "the same controls with other data (this screen is flaky)"
            expected = len(acts[:self.args.max_actions])
            truncated = (not entry["failed"]) and (len(edges) < expected)
            results.append({"actions": [{k: a[k] for k in ("label", "cmd", "kind", "box", "skipped", "scrolls")} for a in acts],
                            "edges": edges, "findings": entry["findings"], "truncated": truncated, "unlisted": entry["unlisted"],
                            "flaky": entry["flaky"], "deps": entry["deps"], "unstable": entry["unstable"]})
        return results

    def crash_finding(self, crash, path):
        kind = "crash" if crash["kind"] == "crash" else crash["kind"]
        return {"kind": kind, "detail": crash["detail"], "path": path, "build": self.name, "exit": crash.get("exit"),
                "log": crash.get("log"), "after": crash.get("after")}

    # --- captures
    def capture(self, combos, ids=None):
        t0 = time.time()
        ids = sorted(self.screens if ids is None else ids)
        pending = []
        for sid in ids:
            screen = self.screens[sid]
            caps = screen.get("captures") or {}
            need = [c for c in combos
                    if not (snapshot.combo_name(c) in caps and os.path.isfile(os.path.join(self.out, caps[snapshot.combo_name(c)])))]
            if need:
                pending.append((screen, need))
        if not pending:
            self.t_capture = time.time() - t0
            return
        jobs = len(self.instances)
        chunks = max(1, min(max(len(n) for _, n in pending), -(-jobs // max(1, len(pending)))))
        tasks = []
        for screen, need in pending:
            for c in range(chunks):
                part = need[c::chunks]
                if part:
                    tasks.append((screen, part))
        self.cap_left = {}
        for screen, _ in tasks:
            self.cap_left[screen["id"]] = self.cap_left.get(screen["id"], 0) + 1
        self.run_on_pool(tasks, self.capture_task)
        self.t_capture = time.time() - t0

    def capture_task(self, inst, task):
        try:
            self.capture_task_inner(inst, task)
        finally:
            screen = task[0]
            with self.lock:
                # A task not counted by capture() (called on its own) is its screen's only one.
                left = self.cap_left.get(screen["id"], 1) - 1
                done = left <= 0
                if done:
                    self.cap_left.pop(screen["id"], None)
                else:
                    self.cap_left[screen["id"]] = left
            if done and self.on_captured:
                # Every combination of this screen is captured (or failed): --diff-seed compares it now.
                try:
                    self.on_captured(screen["id"], inst)
                except Gone as e:
                    with self.lock:
                        self.findings.append(self.crash_finding(e.crash, screen["path"]))

    def capture_task_inner(self, inst, task):
        screen, combos = task
        base_dir = os.path.join(self.out, self.shots, screen["id"])
        os.makedirs(base_dir, exist_ok=True)
        wp = self.waypoints.get(screen["id"])
        for combo in combos:
            name = snapshot.combo_name(combo)
            staged = os.path.join(inst.stage, "capture.png")
            try:
                # Replayed for every combination: the one before may have closed a dialog or moved a scroll position.
                try:
                    inst.reach_screen(screen, waypoints=wp, explore_fast=self.explore_fast)
                except ReplayFailed:
                    # A flaky screen (or one below it) is captured where its path leads now, as it was explored.
                    self.arrive(inst, screen, lenient=bool(screen.get("flaky")), waypoints=wp, explore_fast=self.explore_fast)
                inst.configure(combo)
                settled = inst.settle()
                screen["settled"] = settled if "settled" not in screen else settled and screen["settled"]
                if not settled:
                    screen.setdefault("unsettled", []).append(name)
                inst.expect_ok(f"shot {staged}")
                shutil.move(staged, os.path.join(base_dir, name + ".png"))
                screen["captures"][name] = f"{self.shots}/{screen['id']}/{name}.png"
            except Gone as e:
                with self.lock:
                    self.findings.append(self.crash_finding(e.crash, screen["path"]))
            except ReplayFailed as e:
                self.finding("capture", f"{screen['id']} {name}: {e}", screen["path"])

    def unexplored(self):
        out = []
        for sid in self.order:
            s = self.screens.get(sid) or {}
            if s.get("origin") == "carried":
                if sid in self.seed_unexplored:
                    out.append(sid)
            elif sid not in self.explored or sid in self.partial:
                out.append(sid)
        return out

    def doc(self):
        d = {"build": self.name, "apk": os.path.basename(self.apk), "screens": [self.screens[i] for i in self.order],
             "edges": self.edges, "findings": self.findings, "incomplete": self.incomplete,
             "seconds": {"explore": round(self.t_explore, 1), "capture": round(self.t_capture, 1)}}
        # Screens found and never explored (or explored in part: self.partial), in discovery order, and what
        # cut the walk short: `--seed RUN --only-file` with these ids goes on from where it stopped.
        d["unexplored"] = self.unexplored()
        if self.partial:
            d["partly_explored"] = [i for i in self.order if i in self.partial]
        d["cut_by"] = sorted(self.cut_by)
        # Launches that replaced an instance whose app had written to its data (Instance.reach).
        d["relaunches"] = self.ctx["relaunches"][0]
        for k in ("recycles", "clean_retries", "taps_repeated"):
            if self.ctx.get(k):
                d[k] = self.ctx[k]
        # The zone every instance ran in (snapshot.Worker passes --timezone UTC; one after `--` wins), so walks made on
        # different machines, or a plain launch in the Mac's own zone, are not compared unawares.
        d["timezone"] = self.timezone()
        # Signing in: whether launches used the saved sign-in (--autofill) and how each sign-in ended, and start screens
        # that showed a password field.
        d["signin"] = {"autofill": bool(getattr(self.args, "autofill", False)), "states": dict(self.ctx["autofill_states"]),
                       "warnings": list(self.signin_warnings)}
        if self.ctx["relaunch_files"]:
            d["relaunch_files"] = dict(sorted(self.ctx["relaunch_files"].items(), key=lambda kv: -kv[1]))
        if self.start_deps is not None:
            d["start_deps"] = self.start_deps
            d["deps_packages"] = self.deps_map.packages
            if self.deps_map.unreliable:
                d["deps_unreliable"] = self.deps_map.unreliable
        return d


def repeated(steps, n):
    """The path ends in the same step n times (a counter, a stack of dialogs: a chain that never ends)."""
    return len(steps) >= n and len(set(steps[-n:])) == 1


def texts_list(recs):
    return [r.text[:80] for r in recs if r.text and "v" in r.flags][:40]


def text_boxes(recs):
    """The bounds [l, t, r, b] of each entry of texts_list(recs), in the same order (issue 630)."""
    return [list(r.box) for r in recs if r.text and "v" in r.flags][:40]


def update_view(screen, obs):
    screen.update(activity=obs["activity"], nodes=obs["nodes"], title=title_of(obs["recs"]), **view_of(obs["recs"]))


def view_of(recs):
    """A screen's texts with their bounds and the display's size in pixels (what a capture's pixels are)."""
    w, h = screen_size(recs)
    return {"texts": texts_list(recs), "text_boxes": text_boxes(recs), "size": [w, h]}


def title_of(recs):
    """A name for the screen's card: its first text that is not a number."""
    for r in own_windows(recs):
        if r.text and "v" in r.flags and not r.text.strip().isdigit():
            return r.text[:40]
    return ""


# -------------------------------------------------------------------------------------------- resilience sweep

PERTURBATIONS = ("process-death", "recreate", "rotate", "offline", "permission-deny", "fontscale", "rtl", "dark")


def parse_sweep(spec):
    """'recreate,fontscale=1.5,rtl' (or 'all') -> [(name, parameter)]; a perturbation named twice keeps its last entry."""
    chosen = {}
    for item in [x for x in (spec or "").split(",") if x]:
        if item == "all":
            for n in PERTURBATIONS:
                chosen.setdefault(n, None)
            continue
        name, _, param = item.partition("=")
        if name not in PERTURBATIONS:
            fail(f"--sweep: unknown perturbation {name!r} (known: {', '.join(PERTURBATIONS)}, all)")
        if name == "fontscale" and param:
            try:
                if float(param) <= 0:
                    raise ValueError
            except ValueError:
                fail(f"--sweep fontscale expects a number above 0, not {param!r}")
        chosen[name] = param or None
    return list(chosen.items())


def read_allow(path):
    """Accepted findings: lines of 'RULE SCREEN [DETAIL TEXT]' (RULE and SCREEN are shell patterns, `*` for any; the detail
    is text the finding must contain; # starts a comment)."""
    rules = []
    if not path:
        return rules
    try:
        with open(path) as f:
            for n, line in enumerate(f, 1):
                line = line.split("#", 1)[0].strip()
                if not line:
                    continue
                parts = line.split(None, 2)
                if len(parts) < 2:
                    fail(f"{path}:{n}: expected 'RULE SCREEN [DETAIL]'")
                rules.append({"rule": parts[0], "screen": parts[1], "detail": parts[2] if len(parts) > 2 else "", "used": 0})
    except OSError as e:
        fail(f"cannot read {path}: {e}")
    return rules


def allowed_by(finding, rules):
    import fnmatch
    for r in rules:
        if fnmatch.fnmatchcase(finding["rule"], r["rule"]) and fnmatch.fnmatchcase(finding["screen"], r["screen"]) \
                and r["detail"] in finding["detail"]:
            r["used"] += 1
            return r
    return None


def texts_of(recs):
    return [r.text for r in recs if "v" in r.flags and r.text and not TIME_RE.search(r.text)]


def cut_of(recs):
    return sorted({r.text for r in recs if "t" in r.flags and "v" in r.flags and r.text})


def row_order(recs):
    """Pairs of texts side by side on one row (centres within 24 px, no overlap, each under 60% of the width) -> whether
    the first is left of the second: what a mirrored layout flips."""
    w, _ = screen_size(recs)
    items = [r for r in recs if "v" in r.flags and r.text and r.box[2] - r.box[0] < w * 0.6 and r.box[2] > r.box[0]]
    order = {}
    for i, a in enumerate(items):
        for b in items[i + 1:]:
            if abs(a.centre()[1] - b.centre()[1]) <= 24 and (a.box[2] <= b.box[0] or b.box[2] <= a.box[0]) and a.text != b.text:
                order[(a.text, b.text)] = a.box[0] < b.box[0]
    return order


def offscreen(recs):
    w, h = screen_size(recs)
    return sorted({r.text for r in recs if "v" in r.flags and r.text and (r.box[0] < -2 or r.box[2] > w + 2)})


class Sweep:
    """The perturbations, run on each screen of an Explorer's graph."""

    def __init__(self, ex, plan, args, allow):
        self.ex, self.plan, self.args, self.allow = ex, plan, args, allow
        self.dir = os.path.join(ex.out, "sweep")
        self.checked = []   # {"perturbation", "screen", "case"}
        self.omitted = []   # cases the deadline kept from running
        self.skipped = []   # cases left out on purpose
        self.found = []
        self.lock = threading.Lock()

    def run(self):
        shutil.rmtree(self.dir, ignore_errors=True)
        ids = sorted(self.ex.screens)
        t0 = time.time()
        self.ex.run_on_pool([self.ex.screens[i] for i in ids], self.screen)
        self.seconds = time.time() - t0

    def states_of(self, screen):
        """The screen as reached, then with each of its first controls that stay on it tapped once (a counter, a toggle):
        state worth keeping across a perturbation."""
        scrolled = {a["label"] for a in screen["actions"] if a.get("scrolls")}
        out = [[]]
        for e in self.ex.edges:
            if e["from"] == screen["id"] and e["to"] == screen["id"] and e["kind"] == "control" and e["action"] not in scrolled:
                steps = list(e.get("steps") or [e["cmd"]])  # with a --fill, the fills come first
                if len(out) <= self.args.sweep_actions and steps not in out:
                    out.append(steps)
        return out

    def screen(self, inst, screen):
        for kind, param in self.plan:
            if self.ex.budget.out_of_time():
                # The time is up: what is left is said, not dropped (a sweep that ran nothing must not look green).
                self.omit(kind, screen)
                continue
            fn = getattr(self, "sw_" + kind.replace("-", "_"))
            inst.cmds = []
            inst.net_changed = False
            try:
                fn(inst, screen, param)
            except ReplayFailed as e:
                self.note(kind, screen, "replay", f"could not set up the case: {e}", [])
            except Gone as e:
                c = e.crash
                cmds = list(getattr(inst, "cmds", []))
                before = [x for x in cmds if x == "network offline"]  # set before the screen is opened, as the case does
                self.note(kind, screen, "crash" if c["kind"] == "crash" else "exit", c["detail"], getattr(inst, "case", []),
                          log=c.get("log"), pre=before, repro_cmds=[x for x in cmds if x not in before])
            except Exception as e:  # noqa: BLE001  (a bug of the sweep's own is a finding, not a dead worker)
                self.note(kind, screen, "sweep-error", f"{type(e).__name__}: {e}", [])
            finally:
                if kind == "offline" and getattr(inst, "net_changed", False):  # only a case that went offline: back to the launch's profile
                    opts = self.ex.options
                    profile = opts[opts.index("--network-profile") + 1] if "--network-profile" in opts else "online"
                    try:
                        inst.send(f"network {profile}")
                    except (snapshot.Closed, OSError, ValueError, AttributeError):
                        pass

    def omit(self, kind, screen):
        with self.lock:
            self.omitted.append({"perturbation": kind, "screen": screen["id"]})

    # --- records
    def case(self, kind, screen, label):
        with self.lock:
            self.checked.append({"perturbation": kind, "screen": screen["id"], "case": label})

    def note(self, kind, screen, rule, detail, steps, pre=(), **more):
        path = {"start": screen["path"].get("start"), "steps": list(screen["path"]["steps"]) + list(steps)}
        f = {"kind": "sweep", "perturbation": kind, "rule": rule, "screen": screen["id"], "detail": detail, "path": path,
             "repro": list(pre) + ["restart" + (f" {path['start']}" if path["start"] else "")] + path["steps"],
             "build": self.ex.name}
        f.update(more)
        with self.lock:
            self.found.append(f)

    def read(self, inst, screen, tag):
        settled = inst.settle()
        obs = inst.observe()
        path = os.path.join(self.dir, screen["id"], tag + ".png")
        os.makedirs(os.path.dirname(path), exist_ok=True)
        staged = os.path.join(inst.stage, "sweep.png")
        inst.expect_ok(f"shot {staged}")
        shutil.move(staged, path)
        return {"id": obs["id"], "screen": screen["id"], "recs": obs["recs"], "texts": texts_of(obs["recs"]), "settled": settled,
                "checks": ["K" in r.flags for r in obs["recs"] if "k" in r.flags and "v" in r.flags],
                "shot": os.path.relpath(path, self.ex.out)}

    def differ(self, inst, a, b, tag):
        """Why two reads of a screen are not the same state, or None."""
        if a["id"] != b["id"]:
            return f"the screen is {b['id']}, not {a['id']}", None
        if a["texts"] != b["texts"]:
            lost = [t for t in a["texts"] if t not in b["texts"]]
            gained = [t for t in b["texts"] if t not in a["texts"]]
            return "text changed: " + "; ".join([f"'{t}' gone" for t in lost[:4]] + [f"'{t}' appeared" for t in gained[:4]]), None
        if a["checks"] != b["checks"]:  # before the image comparison, which a screen that never settles skips
            return "a switch or checkbox is not in the state it was", None
        if a["settled"] and b["settled"]:
            d = diff_images(inst, os.path.join(self.ex.out, a["shot"]), os.path.join(self.ex.out, b["shot"]), tag,
                            os.path.join(self.dir, a["screen"], "diff"), self.args.diff_delta, self.args.sweep_pixels,
                            self.ex.out)
            if d.get("error"):
                return f"the image comparison failed: {d['error']}", None
            if d.get("differs"):
                return f"it looks different: {d['pixels']} pixels differ", d.get("map")
        return None, None

    # --- state kept across a configuration change, a rebuild or a rotation
    def roundtrip(self, inst, screen, kind, forward, back):
        for steps in self.states_of(screen):
            if self.ex.budget.out_of_time():
                self.omit(kind, screen)
                break
            label = (" + ".join(steps) or "as reached")
            inst.case = steps
            inst.cmds = []  # this state's commands only, for a crash's reproduction
            inst.reach_screen(screen, steps)
            tag = f"{kind}-{len(self.checked)}"
            before = self.read(inst, screen, tag + "-before")
            for c in forward + back:
                inst.cmds.append(c)
                inst.expect_ok(c)
                inst.settle()
            after = self.read(inst, screen, tag + "-after")
            self.case(kind, screen, label)
            why, dmap = self.differ(inst, before, after, tag)
            if why:
                self.note(kind, screen, "state-lost", f"after {' and '.join(forward + back)}: {why}", steps,
                          repro_cmds=forward + back, before=before["shot"], after=after["shot"], diff=dmap)

    def sw_process_death(self, inst, screen, param):
        self.roundtrip(inst, screen, "process-death", ["process-death"], [])

    def sw_recreate(self, inst, screen, param):
        self.roundtrip(inst, screen, "recreate", ["recreate"], [])

    def sw_rotate(self, inst, screen, param):
        self.roundtrip(inst, screen, "rotate", ["rotate landscape"], ["rotate portrait"])

    # --- offline: no crash, no wait for ever
    def spinner(self, inst):
        deadline = time.time() + self.args.spinner_seconds
        while True:
            inst.settle()
            recs = inst.observe()["recs"]
            if not any("v" in r.flags and r.cls.endswith("ProgressBar") for r in recs):
                return False
            if time.time() > deadline:
                return True
            if self.ex.budget.out_of_time():
                return None  # the time is up: not an answer
            time.sleep(0.5)

    def sw_offline(self, inst, screen, param):
        opts = self.ex.options
        if any(o in opts for o in ("--network", "--no-network", "--network-profile")):
            with self.lock:  # the caller's network rules (replay, a profile, no network) must not be overridden
                self.skipped.append({"perturbation": "offline", "screen": screen["id"],
                                     "why": "the launch options restrict the network"})
            return
        inst.case = []
        self.case("offline", screen, "as reached")
        inst.fresh_start()  # an earlier case may have ended the app, or left data written: a relaunch now, not below
        inst.net_changed = True
        inst.say("network offline")
        inst.cmds.append("network offline")
        inst.no_signin = True  # --autofill: a sign-in sent offline would only fail
        try:
            inst.reach(screen["path"], relaunch=False)  # the path with no network, from a fresh start
        finally:
            inst.no_signin = False
        up = self.spinner(inst)
        if up is None:
            self.omit("offline", screen)
            return
        if up:
            inst.say("network online")
            inst.reach(screen["path"])
            online = self.spinner(inst)
            if online is None:  # the time ran out before the online comparison: the case is not done
                self.omit("offline", screen)
                return
            if online is False:  # a spinner that only offline leaves up
                self.note("offline", screen, "endless-spinner",
                          f"still a progress indicator {self.args.spinner_seconds:g} s after the screen opened with no network "
                          "(online it goes)", [], pre=["network offline"])

    # --- permissions denied
    def sw_permission_deny(self, inst, screen, param):
        """`permission deny` answers the requests pending when it runs, so it follows each state: the controls
        tapped there (a camera button) ask, and are told no. Requests a replay raises before that are not answered."""
        for steps in self.states_of(screen):
            if self.ex.budget.out_of_time():
                self.omit("permission-deny", screen)
                break
            inst.case = steps
            inst.cmds = []
            inst.reach_screen(screen, steps)
            inst.cmds.append("permission deny")
            reply = inst.say("permission deny")
            if reply.startswith("error: app crashed"):
                raise Gone(inst.ended("permission deny"))
            if reply.startswith("error"):  # the app's onRequestPermissionsResult threw: not a pass
                self.note("permission-deny", screen, "callback-failed", f"denying the permission request failed: {reply}", steps,
                          repro_cmds=list(inst.cmds))
            inst.settle()
            inst.observe()
            self.case("permission-deny", screen, " + ".join(steps) or "as reached")

    # --- large text
    def sw_fontscale(self, inst, screen, param):
        scale = float(param or 2.0)
        inst.case = []
        inst.reach_screen(screen)
        inst.settle()
        before = cut_of(inst.observe()["recs"])
        inst.cmds.append(f"fontscale {fmt(scale)}")
        inst.configure(dict(DEFAULT_COMBO, fontscale=scale))
        inst.settle()
        after = inst.observe()
        self.case("fontscale", screen, f"font scale {fmt(scale)}")
        for t in cut_of(after["recs"]):
            if t not in before:
                tag = f"fontscale-{len(self.checked)}"
                shot = self.read(inst, screen, tag)["shot"]
                self.note("fontscale", screen, "text-cut-off", f"'{t}' is cut off at font scale {fmt(scale)}", [],
                          repro_cmds=[f"fontscale {fmt(scale)}"], after=shot)

    # --- right to left
    def sw_rtl(self, inst, screen, param):
        locale = param or "ar-EG"
        inst.case = []
        inst.reach_screen(screen)
        inst.settle()
        ltr = inst.observe()["recs"]
        inst.cmds.append(f"locale {locale}")
        inst.configure(dict(DEFAULT_COMBO, locale=locale))
        inst.settle()
        rtl = inst.observe()
        self.case("rtl", screen, locale)
        shot = None

        def report(rule, detail):
            nonlocal shot
            if shot is None:
                shot = self.read(inst, screen, f"rtl-{len(self.checked)}")["shot"]
            self.note("rtl", screen, rule, detail, [], repro_cmds=[f"locale {locale}"], after=shot)

        before_cut = cut_of(ltr)
        for t in cut_of(rtl["recs"]):
            if t not in before_cut:
                report("text-cut-off", f"'{t}' is cut off with locale {locale}")
        were = offscreen(ltr)
        for t in offscreen(rtl["recs"]):
            if t not in were:
                report("offscreen", f"'{t}' extends past the screen edge with locale {locale}")
        a, b = row_order(ltr), row_order(rtl["recs"])
        same = [k for k in a if k in b and a[k] == b[k]]
        for left, right in same[:3]:
            report("rtl-not-mirrored", f"'{left}' and '{right}' keep their order with locale {locale}: a mirrored layout swaps them")

    # --- dark appearance and the accessibility audit
    def sw_dark(self, inst, screen, param):
        inst.case = []
        inst.reach_screen(screen)
        inst.cmds.append("appearance dark")
        inst.configure(dict(DEFAULT_COMBO, appearance="dark"))
        inst.settle()
        self.case("dark", screen, "dark appearance, a11y audit")
        reply = inst.say("a11y")
        m = re.match(r"\d+ issue\(s\) in \d+ nodes: (.*)", reply)
        if not m:
            if not reply.startswith("no issues in"):  # the audit did not run: not a pass
                self.note("dark", screen, "audit-failed", f"the accessibility audit gave: {reply[:200]}", [],
                          repro_cmds=["appearance dark", "a11y"])
            return
        shot = None
        for issue in m[1].split(" ; "):
            rule = ("a11y-unlabeled" if "no label" in issue else "a11y-target-size" if "touch target" in issue
                    else "text-cut-off" if "text cut off" in issue else "a11y-image" if "image" in issue else "a11y")
            if shot is None:
                shot = self.read(inst, screen, f"dark-{len(self.checked)}")["shot"]
            self.note("dark", screen, rule, issue.strip(), [], repro_cmds=["appearance dark", "a11y"], after=shot)

    # --- the outcome
    def finish(self):
        if self.omitted:
            by = sorted({o["perturbation"] for o in self.omitted})
            self.note("sweep", {"id": "*", "path": {"start": None, "steps": []}}, "sweep-incomplete",
                      f"the time ran out: {len(self.omitted)} case(s) not run ({', '.join(by)}); raise --max-seconds", [])
        for f in self.found:
            r = allowed_by(f, self.allow)
            f["allowed"] = r is not None
            if r is not None:
                f["allowed_by"] = f"{r['rule']} {r['screen']} {r['detail']}".strip()
        self.found.sort(key=lambda f: (f["allowed"], f["rule"], f["screen"], f["perturbation"], f["detail"]))
        # The same finding found in two states of a screen is one.
        seen, unique = set(), []
        for f in self.found:
            k = (f["rule"], f["screen"], f["perturbation"], f["detail"])
            if k not in seen:
                seen.add(k)
                unique.append(f)
        self.found = unique


def junit(path, sweep):
    """One test case per perturbation and screen checked, passing; one failing case per finding (skipped when allowed)."""
    from xml.sax.saxutils import escape, quoteattr
    cases, failures, skipped = [], 0, 0
    found_keys = {(f["perturbation"], f["screen"]) for f in sweep.found}
    done = set()
    for c in sorted(sweep.checked, key=lambda c: (c["perturbation"], c["screen"], c["case"])):
        key = (c["perturbation"], c["screen"])
        if key in done or key in found_keys:
            continue
        done.add(key)
        cases.append(f'<testcase classname={quoteattr("crawl." + c["perturbation"])} name={quoteattr(c["screen"])}/>')
    for o in sweep.skipped:
        cases.append(f'<testcase classname={quoteattr("crawl." + o["perturbation"])} name={quoteattr(o["screen"])}>'
                     f'<skipped message={quoteattr("not run: " + o["why"])}/></testcase>')
    for o in sweep.omitted:
        cases.append(f'<testcase classname={quoteattr("crawl." + o["perturbation"])} name={quoteattr(o["screen"])}>'
                     f'<skipped message="not run: the time ran out"/></testcase>')
    for f in sweep.found:
        name = f'{f["screen"]}: {f["rule"]}: {f["detail"]}'[:300]
        body = "path to reproduce (drive.py commands):\n" + "\n".join(f["repro"] + f.get("repro_cmds", [])) + \
            f"\n\nfound on {f['build']} build, perturbation {f['perturbation']}"
        if f["allowed"]:
            skipped += 1
            cases.append(f'<testcase classname={quoteattr("crawl." + f["perturbation"])} name={quoteattr(name)}>'
                         f'<skipped message={quoteattr("allowed by: " + f.get("allowed_by", ""))}/></testcase>')
        else:
            failures += 1
            cases.append(f'<testcase classname={quoteattr("crawl." + f["perturbation"])} name={quoteattr(name)}>'
                         f'<failure message={quoteattr(f["detail"][:500])} type={quoteattr(f["rule"])}>{escape(body)}</failure></testcase>')
    xml = (f'<?xml version="1.0" encoding="UTF-8"?>\n<testsuite name="crawl-sweep" tests="{len(cases)}" failures="{failures}" '
           f'skipped="{skipped + len(sweep.omitted) + len(sweep.skipped)}" time="{sweep.seconds:.1f}">\n' + "\n".join(cases) + "\n</testsuite>\n")
    with open(path, "w") as fh:
        fh.write(xml)


# ------------------------------------------------------------------------------------------ comparing builds

def pair_builds(new, base, args):
    """Matches the new build's screens with the base's: by id, else by replaying the new path on the base. Returns
    [{"id", "status": same|changed|new|gone, "base": id|None, "why"}]."""
    pairs = {}
    used = set()
    for sid in new.order:
        if sid in base.screens:
            pairs[sid] = base_id = sid
            used.add(base_id)
    rest = [sid for sid in new.order if sid not in pairs]

    def replay(inst, sid):
        try:
            inst.reach(new.screens[sid]["path"])
            return inst.observe()["id"]
        except ReplayFailed:
            return None
        except Gone as e:
            with base.lock:
                base.findings.append(base.crash_finding(e.crash, new.screens[sid]["path"]))
            return None

    # The new build's paths, replayed on the base build's instances.
    results = base.run_on_pool(rest, replay)
    for sid, got in zip(rest, results):
        if got is not None and got in base.screens and got not in used:
            pairs[sid] = got
            used.add(got)
        else:
            pairs[sid] = None
    out = []
    for sid in new.order:
        b = pairs[sid]
        out.append({"id": sid, "base": b, "status": "new" if b is None else ("same" if b == sid else "changed"),
                    "why": None if b == sid or b is None else f"structure differs: {b} in the base build"})
    for sid in base.order:
        if sid not in used:
            out.append({"id": None, "base": sid, "status": "gone", "why": "no screen of the new build reaches it"})
    return out


def diff_seq(old, new, old_boxes=None, new_boxes=None):
    """Sequence diff of two string lists -> {'replaced': [[a, b], ...], 'added': [...], 'removed': [...]}.
    With the lists' bounds (one box per entry), also 'bounds' (issue 630): the same shape holding each entry's box in
    the build it exists in (a replaced pair has both: [old box, new box]); None where a box is not known."""
    sm = difflib.SequenceMatcher(None, old, new)
    replaced, added, removed = [], [], []
    rb, ab, vb = [], [], []

    def box(boxes, i):
        return boxes[i] if boxes is not None and i < len(boxes) else None

    for tag, i1, i2, j1, j2 in sm.get_opcodes():
        if tag == "equal":
            continue
        if tag == "replace":
            n = min(i2 - i1, j2 - j1)
            for k in range(n):
                replaced.append([old[i1 + k], new[j1 + k]])
                rb.append([box(old_boxes, i1 + k), box(new_boxes, j1 + k)])
            removed.extend(old[i1 + n:i2])
            vb.extend(box(old_boxes, i) for i in range(i1 + n, i2))
            added.extend(new[j1 + n:j2])
            ab.extend(box(new_boxes, j) for j in range(j1 + n, j2))
        elif tag == "delete":
            removed.extend(old[i1:i2])
            vb.extend(box(old_boxes, i) for i in range(i1, i2))
        elif tag == "insert":
            added.extend(new[j1:j2])
            ab.extend(box(new_boxes, j) for j in range(j1, j2))
    out = {}
    if replaced:
        out["replaced"] = replaced
    if added:
        out["added"] = added
    if removed:
        out["removed"] = removed
    if out and (old_boxes is not None or new_boxes is not None):
        bounds = {}
        for k, v in (("replaced", rb), ("added", ab), ("removed", vb)):
            if v and any(b is not None and b != [None, None] for b in v):
                bounds[k] = v
        if bounds:
            out["bounds"] = bounds
    return out


def ui_diff(base_s, new_s, above_fold_only=False, controls=True):
    """Semantic diff of two screens' title, visible texts (excluding clock ticks) and controls ([controls] False where a
    walk never explored the screen on one side: it has no controls there because none were read). Where a walk could not
    scroll to a screen's end (`unlisted`), a control only the other side has is no difference: it may be further down."""
    out = {}
    bt, nt = base_s.get("title") or "", new_s.get("title") or ""
    if bt != nt and not (TIME_RE.search(bt) and TIME_RE.search(nt)):
        out["title"] = {"from": bt, "to": nt}
    def keep_texts(sc):
        texts, boxes = sc.get("texts") or [], sc.get("text_boxes")
        idx = [i for i, t in enumerate(texts) if not TIME_RE.search(t)]
        return [texts[i] for i in idx], ([boxes[i] if i < len(boxes) else None for i in idx] if boxes is not None else None)

    b_texts, b_tb = keep_texts(base_s)
    n_texts, n_tb = keep_texts(new_s)
    td = diff_seq(b_texts, n_texts, b_tb, n_tb)
    if td:
        out["texts"] = td

    def keep_acts(sc):
        acts = [a for a in (sc.get("actions") or [])
                if a.get("kind") == "control" and (not above_fold_only or a.get("scrolls", 0) == 0)
                and not TIME_RE.search(a.get("label", ""))]
        return [(a["label"], a.get("box")) for a in acts]

    def known(acts, other):
        """[acts] without those that [other], a list cut short, does not have (the second of a name against its second)."""
        left = collections.Counter(label for label, _ in other)
        out = []
        for a in acts:
            if left[a[0]] > 0:
                left[a[0]] -= 1
                out.append(a)
        return out

    b_keep, n_keep = keep_acts(base_s), keep_acts(new_s)
    if not above_fold_only:  # the first screenful was read whatever the scrolls did
        b_keep, n_keep = (known(b_keep, n_keep) if new_s.get("unlisted") else b_keep,
                          known(n_keep, b_keep) if base_s.get("unlisted") else n_keep)
    (b_acts, b_ab), (n_acts, n_ab) = [([x for x, _ in k], [box for _, box in k]) for k in (b_keep, n_keep)]
    ad = diff_seq(b_acts, n_acts, b_ab, n_ab) if controls else None
    if ad:
        out["controls"] = ad
    size = new_s.get("size") or base_s.get("size")
    if out and size:
        out["size"] = list(size)
    return out


def format_ui_diff(ud):
    """Short human-readable summary of a ui_diff dict."""
    parts = []
    if ud.get("title"):
        parts.append(f"title {ud['title']['from']!r} -> {ud['title']['to']!r}")
    for key, label in (("texts", "text"), ("controls", "control")):
        d = ud.get(key) or {}
        for a, b in (d.get("replaced") or [])[:3]:
            parts.append(f"{label} {a!r} -> {b!r}")
        if d.get("added"):
            parts.append(f"+{label} " + ", ".join(repr(x) for x in d["added"][:3]))
        if d.get("removed"):
            parts.append(f"-{label} " + ", ".join(repr(x) for x in d["removed"][:3]))
    return "; ".join(parts)


class SeedCompare:
    """Compares a --seed walk's walked/new screens against the seed's crawl.json and captures without re-walking base.
    The pairs are made once the walk is done; each walked pair is compared by [compare] as soon as its screen has been
    captured (Explorer.on_captured), which also prints its `compare` event, and [finish] compares what is left."""

    def __init__(self, new, seed, src_dir, doc, args, out):
        self.new, self.seed, self.src_dir, self.doc, self.args, self.out = new, seed, src_dir, doc, args, out
        self.lock = threading.Lock()
        seed_by_id = self.seed_by_id = {s["id"]: s for s in seed.get("screens", [])}
        pairs = self.pairs = []
        matched_base = set()
        for sid in new.order:
            ns = new.screens[sid]
            if ns.get("origin") == "carried":
                pairs.append({"id": sid, "base": sid, "status": "same", "why": None})
                matched_base.add(sid)
                continue
            old_id = ns.get("replaces")
            if old_id and old_id in seed_by_id and sid not in seed_by_id:
                pairs.append({"id": sid, "base": old_id, "status": "changed",
                              "why": f"structure differs: {old_id} in the base build"})
                matched_base.add(old_id)
            elif sid in seed_by_id:
                pairs.append({"id": sid, "base": sid, "status": "same", "why": None})
                matched_base.add(sid)
            else:
                pairs.append({"id": sid, "base": None, "status": "new", "why": "new screen"})
        for bs in seed.get("screens", []):
            if bs["id"] not in matched_base:
                pairs.append({"id": None, "base": bs["id"], "status": "gone",
                              "why": "no screen of the new build reaches it"})
        lost = lost_carried(new, seed)
        for p in pairs:
            if p["status"] == "same" and p["id"] in lost and new.screens[p["id"]].get("origin") == "carried":
                if lost[p["id"]] == "gone":
                    p.update(id=None, status="gone", why="no transition of the new graph leads to it any more: every screen "
                             "that led to it was walked again or is itself gone")
                else:
                    p.update(status="unknown", why="no transition of the new graph leads to it, but a screen that led to it "
                             "was not walked again (or the seed never explored it), so it may still exist")
        for p in pairs:
            by = getattr(new, "kept_lost", {}).get(p["id"])
            if by and p["status"] == "same":
                p.update(status="unknown", why=f"its stored path no longer replays, but {by}, which was not walked again, still "
                         "leads to it: it was not compared")
        self.diffs = {}
        self.base_screens = []
        self.base_by_pair = {}
        self.todo = {}  # screen id -> its pair, until compared
        for p in pairs:
            if p["status"] == "gone" and p["base"] in seed_by_id:
                bs = self.stage_base_captures(seed_by_id[p["base"]])
                if not any(b is bs for b in self.base_screens):
                    self.base_screens.append(bs)
                continue
            if not (p["id"] and p["base"]):
                continue
            if new.screens[p["id"]].get("origin") != "walked":
                continue
            bs = self.stage_base_captures(seed_by_id[p["base"]])
            if not any(b is bs for b in self.base_screens):
                self.base_screens.append(bs)
            self.base_by_pair[p["id"]] = bs
            self.todo[p["id"]] = p

    def stage_base_captures(self, bs):
        # Two pairs can name one base screen (a kept id and a screen that replaces it): stage it once.
        staged = self.__dict__.setdefault("_staged_base", {})
        if bs["id"] in staged:
            return staged[bs["id"]]
        bc = dict(bs)
        caps = {}
        for name, rel in (bs.get("captures") or {}).items():
            src = seed_capture(self.src_dir, rel)
            if not os.path.isfile(src):
                continue
            dst = os.path.join(self.out, "base-screens", bs["id"], name + ".png")
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            if not os.path.exists(dst):
                try:
                    os.link(src, dst)
                except OSError:
                    try:
                        shutil.copyfile(src, dst)
                    except shutil.SameFileError:
                        pass
            caps[name] = f"base-screens/{bs['id']}/{name}.png"
        bc["captures"] = caps
        staged[bs["id"]] = bc
        return bc

    def read_controls(self, base_id, sid):
        """Whether both walks read the screen's controls (each explored it), if only in part: ui_diff knows an `unlisted` one."""
        explored = getattr(self.new, "explored", None)
        return (base_id not in self.seed.get("unexplored", []) or bool(self.seed_by_id[base_id].get("unlisted"))) \
            and (explored is None or sid in explored)

    def compare(self, sid, inst):
        """Compares one walked screen with its base and prints its `compare` event. Once only."""
        with self.lock:
            p = self.todo.pop(sid, None)
        if p is None:
            return
        doc, args, out = self.doc, self.args, self.out
        ns, bs = self.new.screens[sid], self.base_by_pair[sid]
        unread = getattr(self.new, "unread_seed", {}).get(sid)
        missing_controls = sid in getattr(self.new, "unread_controls", ())
        cut_short = bool(ns.get("unlisted"))
        ud = None if unread else ui_diff(bs, ns, above_fold_only=(getattr(args, "diff_controls", "all") == "none"),
                                         controls=not missing_controls and self.read_controls(bs["id"], sid))
        if ud:
            p["ui_diff"] = ud
            summary = format_ui_diff(ud)
            if p["status"] == "same":
                p["status"] = "changed"
                p["why"] = summary
            else:
                p["why"] = (p["why"] + "; " + summary) if p.get("why") else summary
        d = {}
        unstable = set(ns.get("unsettled", [])) | set(bs.get("unsettled", []))
        if unstable:
            p["unstable"] = sorted(unstable)
        for c in doc["combos"]:
            a_, b_ = ns["captures"].get(c), bs["captures"].get(c)
            if c in unstable:
                continue
            if not (a_ and b_):
                doc["findings"].append({"kind": "compare", "build": "new", "path": ns["path"],
                                        "detail": f"{p['id']} {c}: no capture in {'the new' if not a_ else 'the base'} build to compare"})
                continue
            if inst is not None:
                try:
                    d[c] = diff_images(inst, os.path.join(out, b_), os.path.join(out, a_), c,
                                       os.path.join(out, "diff", p["id"]), args.diff_delta, args.diff_pixels, out)
                except Gone as e:
                    # An instance that ends in a comparison must not leave the pair half-compared as "same".
                    d[c] = {"error": f"the instance ended during the comparison: {e}"}
                if d[c].get("error"):
                    doc["findings"].append({"kind": "compare", "build": "new", "path": ns["path"],
                                            "detail": f"{p['id']} {c}: the image comparison failed: {d[c]['error']}"})
        if d:
            with self.lock:
                self.diffs[p["id"]] = d
        if unstable and p["status"] == "same":
            p["why"] = "animates for ever in " + ", ".join(sorted(unstable)) + ": those captures are not compared"
        if any(x.get("differs") for x in d.values()):
            look = "looks different: " + ", ".join(c for c, x in d.items() if x.get("differs"))
            if p["status"] == "same":
                p["status"] = "changed"
                p["why"] = look
            elif look not in (p.get("why") or ""):
                p["why"] = (p["why"] + "; " + look) if p.get("why") else look
        if (unread or missing_controls or cut_short) and p["status"] == "same":
            why = (f"{unread} before the screen could be read. Its text is from the seed." if unread
                   else "the screen was read, but its controls could not be checked." if missing_controls
                   else "the screen was read, but its controls below the fold were not all listed.")
            p.update(status="unknown", why=why + (" " + p["why"] if p.get("why") else ""))
        unstable_pair(p, ns, bs, "seed")
        ev = {k: p[k] for k in ("id", "base", "status", "was", "unstable_in", "why", "ui_diff", "unstable")
              if p.get(k) is not None or k in ("why",)}
        if d:
            ev["diffs"] = d
        self.new.event("compare", **ev)

    def finish(self, inst):
        """Compares what no capture callback reached (screens already captured, or no combinations), then fills the doc."""
        for sid in list(self.todo):
            self.compare(sid, inst)
        for p in self.pairs:
            unstable_pair(p, self.new.screens.get(p["id"]) if p["id"] else None, self.seed_by_id.get(p["base"]), "seed")
            if p["status"] == "new" or p.get("was") == "new":
                self.new.event("compare", id=p["id"], base=None, status=p["status"], why=p["why"],
                               **({"was": p["was"], "unstable_in": p["unstable_in"]} if p.get("was") else {}))
        doc = self.doc
        doc["compare"] = self.pairs
        doc["unstable"] = unstable_list(self.pairs)
        doc["diffs"] = self.diffs
        doc["base_screens"] = self.base_screens
        doc["base_edges"] = self.seed.get("edges", [])
        doc["base_unexplored"] = self.seed.get("unexplored", [])
        doc["edge_changes"] = compare_edges(self.new, self.seed)


def unstable_pair(p, ns, bs, base_label):
    """A pair that would be changed, new or gone where its screen is `unstable` in either walk (Explorer.instability:
    content that changed between two reads, requests that failed while it was reached) becomes `unstable`: a difference
    there says nothing about the change, so it is listed apart (crawl.json `unstable`) and does not fail the exit status.
    The status it would have had is kept in `was`. A carried screen's own `unstable` is the seed's, already counted."""
    if p["status"] not in ("changed", "new", "gone"):
        return False
    why, sides = [], []
    if bs and bs.get("unstable"):
        why.append(f"in the {base_label}: {bs['unstable']}")
        sides.append("base")
    if ns and ns.get("origin", "walked") == "walked" and ns.get("unstable"):
        why.append(f"in this walk: {ns['unstable']}")
        sides.append("walk")
    if not why:
        return False
    p["was"], p["status"], p["unstable_in"] = p["status"], "unstable", sides
    p["why"] = "unstable " + "; ".join(why) + f" (otherwise {p['was']}" + (f": {p['why']})" if p.get("why") else ")")
    return True


def unstable_list(pairs):
    """crawl.json's `unstable`: the pairs left out of the comparison, with the status each would have had."""
    return [{"id": p["id"], "base": p["base"], "was": p["was"], "in": p["unstable_in"], "why": p["why"]}
            for p in pairs if p["status"] == "unstable"]


def lost_carried(new, seed):
    """Carried screens that no transition of the new graph leads to from a start: {id: "gone" | "unknown"}.
    Gone when every screen that led to it (in the seed) was walked again or is itself gone; unknown when one that led
    to it was neither (the seed never explored it), when the control that did is still there and was not tried
    (--max-actions), or it had no recorded way in."""
    ids = set(new.screens)
    seen = {sid for sid in ids if new.screens[sid].get("parent") is None}
    todo = list(seen)
    out_edges = {}
    for e in new.edges:
        out_edges.setdefault(e["from"], []).append(e["to"])
    while todo:
        for t in out_edges.get(todo.pop(), []):
            if t in ids and t not in seen:
                seen.add(t)
                todo.append(t)
    lost = [sid for sid in ids if sid not in seen and new.screens[sid].get("origin") == "carried"]
    if not lost:
        return {}
    walked_old = set()  # seed ids of screens walked again whose controls were all tried
    explored, partial = getattr(new, "explored", None), getattr(new, "partial", set())
    # --diff-controls none reads only the first screenful and taps nothing: a control out of sight is not a control gone.
    all_tried = getattr(new, "diff_controls", "all") != "none"
    unfollowed = {e["from"] for e in new.edges if e.get("to") is None}  # a budget kept a transition from being followed
    for sid in ids:
        ns = new.screens[sid]
        if all_tried and ns.get("origin") == "walked" and not ns.get("flaky") and sid not in partial \
                and sid not in unfollowed and (explored is None or sid in explored):
            walked_old.add(sid)
            if ns.get("replaces"):
                walked_old.add(ns["replaces"])
    walked_old.update(old for old, sid in getattr(new, "dropped", {}).items() if sid in walked_old)
    lost_set = set(lost)
    now = {**{ns["replaces"]: sid for sid, ns in new.screens.items() if ns.get("replaces")}, **getattr(new, "dropped", {})}
    not_tried = appmap.untried([{**ns, "id": sid} for sid, ns in new.screens.items() if ns.get("origin") == "walked"], new.edges)
    inbound, still = {}, set()
    for e in seed.get("edges", []):
        if e.get("to") in lost_set:
            inbound.setdefault(e["to"], set()).add(e["from"])
            if {(e["from"], e["action"]), (now.get(e["from"]), e["action"])} & not_tried:
                still.add(e["to"])
    unexplored = set(seed.get("unexplored", []))
    status = {}
    for sid in lost:
        srcs = inbound.get(sid, set())
        bad = not srcs or sid in still or any(f in unexplored and f not in walked_old for f in srcs) \
            or any(f not in walked_old and f not in lost_set for f in srcs)
        status[sid] = "unknown" if bad else "gone"
    changed = True
    while changed:  # a screen that only the unknown ones led to may still exist
        changed = False
        for sid in lost:
            if status[sid] == "gone" and any(status.get(f) == "unknown" for f in inbound.get(sid, ())):
                status[sid] = "unknown"
                changed = True
    return status


def compare_edges(new, seed):
    """Transitions out of screens walked again, new graph against the seed: added, removed, retargeted
    (appmap.route_changes, which the page uses for two full walks)."""
    screens, seeds = [s if "id" in s else {**s, "id": i} for i, s in new.screens.items()], seed.get("screens", [])
    seed_ids = {s["id"] for s in seeds}
    walked = [s for s in screens if s.get("origin") == "walked"]
    # A screen another one replaces may still be reached: its transitions in the seed are then both screens' to compare.
    pairs = [(s["id"], s["id"]) for s in walked if s["id"] in seed_ids] + \
            [(s["id"], s["replaces"]) for s in walked if s.get("replaces") and s["id"] not in seed_ids]
    explored = getattr(new, "explored", None)
    late = [s["id"] for s in walked if explored is not None and s["id"] not in explored]
    res = appmap.route_changes({"screens": screens, "edges": new.edges}, {"screens": seeds, "edges": seed.get("edges", [])}, pairs,
                               appmap.unread(walked, late, None),
                               appmap.unread(seeds, seed.get("unexplored"), seed.get("partly_explored")))
    if getattr(new, "diff_controls", "all") == "none":
        res["removed"] = []
        res["note"] = "--diff-controls none: controls were not all read, so removed transitions are not listed"
    return res


def read_png_rgba(path):
    """(width, height, rows) of an 8-bit RGB or RGBA PNG, each row as RGBA bytes; stdlib only (the crawler needs no
    imaging library). None for any other PNG."""
    import struct, zlib
    with open(path, "rb") as f:
        data = f.read()
    if data[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    pos, idat, hdr = 8, [], None
    while pos + 8 <= len(data):
        n, kind = struct.unpack(">I4s", data[pos:pos + 8])
        body = data[pos + 8:pos + 8 + n]
        pos += 12 + n
        if kind == b"IHDR":
            hdr = struct.unpack(">IIBBBBB", body)
        elif kind == b"IDAT":
            idat.append(body)
        elif kind == b"IEND":
            break
    if not hdr or hdr[2] != 8 or hdr[3] not in (2, 6) or hdr[6] != 0:
        return None
    w, h, ch = hdr[0], hdr[1], 4 if hdr[3] == 6 else 3
    raw = zlib.decompress(b"".join(idat))
    stride = w * ch
    rows, prev = [], bytearray(stride)
    for y in range(h):
        base = y * (stride + 1)
        ft = raw[base]
        cur = bytearray(raw[base + 1:base + 1 + stride])
        if ft == 1:
            for i in range(ch, stride):
                cur[i] = (cur[i] + cur[i - ch]) & 255
        elif ft == 2:
            for i in range(stride):
                cur[i] = (cur[i] + prev[i]) & 255
        elif ft == 3:
            for i in range(stride):
                cur[i] = (cur[i] + (((cur[i - ch] if i >= ch else 0) + prev[i]) >> 1)) & 255
        elif ft == 4:
            for i in range(stride):
                a = cur[i - ch] if i >= ch else 0
                b = prev[i]
                c = prev[i - ch] if i >= ch else 0
                pa, pb, pc = abs(b - c), abs(a - c), abs(a + b - 2 * c)
                cur[i] = (cur[i] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
        elif ft != 0:
            return None
        prev = cur
        if ch == 3:
            rgba = bytearray(w * 4)
            rgba[0::4], rgba[1::4], rgba[2::4], rgba[3::4] = cur[0::3], cur[1::3], cur[2::3], b"\xff" * w
            rows.append(bytes(rgba))
        else:
            rows.append(bytes(cur))
    return w, h, rows


REGION_CELL = 8      # pixels: differing pixels are grouped on a grid of this size before areas are merged
REGION_GAP = 2       # cells: areas closer than this (16 px) are one region
REGION_MAX = 8       # regions kept per capture, largest first; the rest are counted


def diff_regions(map_path):
    """Bounding boxes of the connected areas of a `diff` map's red pixels (differences over the delta): merged when
    close, at most REGION_MAX, largest first, as {"size": [w, h], "regions": [[l, t, r, b], ...], "more": N}. The
    boxes are in the capture's pixels (r and b exclusive)."""
    png = read_png_rgba(map_path)
    if not png:
        return None
    w, h, rows = png
    red = b"\xff\x00\x00\xff"
    cells = {}  # (cx, cy) -> [minx, miny, maxx, maxy] of the red pixels in the cell
    for y, row in enumerate(rows):
        i = row.find(red)
        while i >= 0:
            if i & 3:
                i = row.find(red, i + 1)
                continue
            x = i >> 2
            c = cells.setdefault((x // REGION_CELL, y // REGION_CELL), [x, y, x, y])
            if x < c[0]: c[0] = x
            if x > c[2]: c[2] = x
            if y < c[1]: c[1] = y
            if y > c[3]: c[3] = y
            i = row.find(red, i + 4)
    if not cells:
        return None
    parent = {k: k for k in cells}

    def find(k):
        while parent[k] != k:
            parent[k] = parent[parent[k]]
            k = parent[k]
        return k

    for (cx, cy) in cells:
        for dx in range(-REGION_GAP, REGION_GAP + 1):
            for dy in range(0, REGION_GAP + 1):
                n = (cx + dx, cy + dy)
                if n != (cx, cy) and n in cells:
                    parent[find(n)] = find((cx, cy))
    boxes = {}
    for k, c in cells.items():
        r = find(k)
        b = boxes.setdefault(r, [c[0], c[1], c[2], c[3]])
        b[0], b[1], b[2], b[3] = min(b[0], c[0]), min(b[1], c[1]), max(b[2], c[2]), max(b[3], c[3])
    out = sorted(([b[0], b[1], b[2] + 1, b[3] + 1] for b in boxes.values()),
                 key=lambda b: (-(b[2] - b[0]) * (b[3] - b[1]), b[1], b[0]))
    return {"size": [w, h], "regions": out[:REGION_MAX], "more": max(0, len(out) - REGION_MAX)}


def diff_images(inst, a_path, b_path, name, outdir, delta, pixels, root):
    """The control channel's `diff` of two PNGs: (differing pixels, total, map file or None, size changed)."""
    inst.ensure()  # a Gone earlier may have ended this instance
    sa = os.path.join(inst.stage, "a.png")
    sb = os.path.join(inst.stage, "b.png")
    sm = os.path.join(inst.stage, "diff.png")
    shutil.copyfile(a_path, sa)
    shutil.copyfile(b_path, sb)
    if os.path.exists(sm):
        os.remove(sm)
    reply = inst.say(f"diff {sa} {sb} {sm} {delta}")
    m = re.search(r"size (\d+x\d+)(?: (\d+x\d+))? pixels=(\d+) total=(\d+) maxDelta=(\d+)", reply)
    if not m:
        return {"error": reply}
    res = {"pixels": int(m[3]), "total": int(m[4]), "maxDelta": int(m[5]), "sizeChanged": bool(m[2])}
    res["differs"] = bool(m[2]) or res["pixels"] > (pixels * res["total"] if pixels < 1 else pixels)
    if os.path.exists(sm) and res["pixels"]:
        try:
            found = diff_regions(sm) if res["differs"] else None  # noise under the threshold has no regions
        except Exception:  # a map that cannot be read gives no regions, never a failed comparison
            found = None
        if found:
            res["size"], res["regions"] = found["size"], found["regions"]
            if found["more"]:
                res["regions_more"] = found["more"]
        os.makedirs(outdir, exist_ok=True)
        shutil.move(sm, os.path.join(outdir, name + ".png"))
        res["map"] = os.path.relpath(os.path.join(outdir, name + ".png"), root)
    return res


# --------------------------------------------------------------------------------------------------- report

def write_report(out, doc):
    """OUT/report.html: the app map, one page (scripts/appmap.py, docs/app-map.md). A page that cannot be made does not
    fail the walk: crawl.json is written before it, and `apksim map OUT` makes the page from that."""
    try:
        appmap.write_report(out, doc)
        return True
    except Exception as e:  # noqa: BLE001
        log(f"report.html not written ({type(e).__name__}: {e}); `apksim map {out}` tries again")
        return False


# ------------------------------------------------------------------------------------------------------ main

def recording_option(opts):
    """The apksim option among [opts] that writes the app's requests, bodies included, to a file; else None."""
    for i, o in enumerate(opts):
        v = opts[i + 1] if i + 1 < len(opts) else ""
        if o == "--network" and v == "record":
            return "--network record"
        if o == "--network-unmatched" and v.startswith("fetch:"):
            return "--network-unmatched fetch:"
        if o == "--rec" and {"net", "all"} & set(re.split(r"[,\s]+", v)):
            return f"--rec {v}"
        if o == "--jvm" and v.startswith(("-Dapksim.network=record", "-Dapksim.networkUnmatched=fetch", "-Dapksim.rec=")):
            return f"--jvm {v.split('=')[0]}"
    return None


# A recording keeps request bodies as they were sent (only headers are redacted), a sign-in's password among them.
AUTOFILL_NO_RECORDING = ("--autofill cannot be used with {}: a network recording keeps request bodies, so the saved "
                         "password would be written in the clear into the walk's files")


def parse(argv):
    if "--" in argv:
        i = argv.index("--")
        argv, tail = argv[:i], argv[i + 1:]
    else:
        tail = []
    p = argparse.ArgumentParser(prog="crawl.py", description=__doc__.split("\n\n")[0], add_help=True)
    p.add_argument("apk")
    p.add_argument("--out", required=True)
    p.add_argument("--base", help="another build of the app, walked the same way and compared")
    p.add_argument("--base-option", default="", help="apksim options for the base build's launches only (with no --base: the same APK)")
    p.add_argument("--start", action="append", help="a deep link to start a walk from (repeatable); default the launcher activity")
    p.add_argument("--max-screens", type=int)
    p.add_argument("--max-seconds", type=float)
    p.add_argument("--max-depth", type=int)
    p.add_argument("--fail-on-unstable", action="store_true",
                   help="with --diff-seed or --base: a pair left out as unstable only because of this walk (its screen "
                        "was stable in the seed or base build) fails the exit status, as a change would")
    p.add_argument("--no-stability-check", action="store_true",
                   help="do not read each screen again --stable-ms after arriving, nor count the app's failed requests: no "
                        "screen is `unstable` (docs/crawl.md \"Unstable screens\")")
    p.add_argument("--stable-ms", type=int, default=200, help="a screen is read until two reads this far apart agree (loads that settle does not wait for)")
    p.add_argument("--screen-titles", action="store_true",
                   help="tell screens with the same layout apart by their title (the first text that is not a number): a "
                        "walk of an app whose screens share templates otherwise records them as one screen")
    p.add_argument("--max-actions", type=int, default=40, help="controls tried on one screen")
    p.add_argument("--max-repeat", type=int, default=4, help="a screen reached by this many identical steps in a row is not followed")
    p.add_argument("--max-scrolls", type=int, default=4, help="scroll-downs looking for more controls on one screen")
    p.add_argument("--skip-text", action="append", help="regex of labels never tapped (replaces the default list; repeatable)")
    p.add_argument("--tap-unlabeled", action="store_true", help="also tap controls with no text or description")
    p.add_argument("--autofill", action="store_true",
                   help="sign each launch in with the sign-in saved for the app (STATE/autofill/PACKAGE.properties, as a "
                        "plain launch does), waiting for it before a screen is read; otherwise launches never use it")
    p.add_argument("--fill", help="type this text into the text fields of each screen (otherwise they are left alone)")
    p.add_argument("--matrix", action="append", default=[], metavar="AXIS=V,V", help="captures: device, appearance, locale, fontscale")
    p.add_argument("--matrix-file", help="a snapshot spec: its matrix and exclude")
    p.add_argument("--no-captures", action="store_true")
    p.add_argument("--setting", action="append", default=[])
    p.add_argument("--sdcard-file", action="append", default=[])
    p.add_argument("--standby", action="store_true",
                   help="hand each launch and relaunch to apksim's warm standby JVM when one is up (GPU-rendered walks only; "
                        "--diff-seed implies it; a --base, --base-option or --sweep walk renders with --snapshot and stays cold). "
                        "apksim keeps one standby per folder, so with -j N the relaunches share it and one that finds it "
                        "booting or taken launches cold; APKSIM_STANDBY=0 forces cold")
    p.add_argument("--freeze-network", action="store_true",
                   help="answer every launch from one recording, OUT/network.har (what it lacks is fetched once and kept), "
                        "with the clock at the time the recording began, so screens with server data replay the same")
    p.add_argument("--deterministic", action="store_true",
                   help="walk only routes that replay to the same screen: a screen whose path leads elsewhere, or a control "
                        "whose label is gone, is a flaky finding and is not walked past (no tries on what the path leads "
                        "to now, no taps at a label's old place)")
    p.add_argument("--no-dedup-variants", action="store_true",
                   help="disable collapsing in-place state variations (expanded accordions, filter chips, selected tabs) "
                        "and parameterized sibling-list duplicates into their canonical screen during plain walks")
    p.add_argument("--keep-data", action="store_true", help="start from a prepared data slot (the one this run's --data-slots names, else default): each instance runs on a copy of it, made again at each relaunch, and the slot itself is not written")
    p.add_argument("--data-ignore", action="append", default=[], metavar="PATTERN",
                   help="what the app writes at every action that no screen reads, left out of the data a replay is checked "
                        "against: a file of the data slot (fnmatch), or FILE#TABLE / FILE#KEY for a database table or a "
                        "SharedPreferences key (repeatable; `relaunch_files` names what to put here)")
    p.add_argument("--keep-app-state", action="store_true",
                   help="replay on an instance whose app has written to its data since its launch (faster; walks can "
                        "then differ: by default such an instance is launched again on an emptied slot first)")
    p.add_argument("-j", "--jobs", type=int, default=3)
    p.add_argument("--diff-delta", type=int, default=8)
    p.add_argument("--diff-pixels", type=float, default=0, help="share (or count, from 1) of differing pixels allowed")
    p.add_argument("--sweep", help=f"resilience sweep after the walk: {','.join(PERTURBATIONS)} or all (fontscale=1.5, rtl=he-IL take a value)")
    p.add_argument("--allow", help="file of accepted sweep findings: lines of 'RULE SCREEN [DETAIL TEXT]', * for any")
    p.add_argument("--junit", help="JUnit XML of the sweep (default OUT/junit.xml): a failing case per finding")
    p.add_argument("--sweep-actions", type=int, default=3, help="how many controls that stay on the screen the state perturbations tap, one at a time, besides the screen as reached (default 3: as reached and up to three taps; 0: as reached only)")
    p.add_argument("--sweep-pixels", type=float, default=0.002, help="share of pixels that may differ between a screen before and after a perturbation")
    p.add_argument("--seed", metavar="RUN", help="an earlier walk's OUT folder: start from its graph and walk again only the --only screens")
    p.add_argument("--only", help="with --seed: the screen ids to walk again, comma-separated")
    p.add_argument("--only-file", help="with --seed: a file of screen ids to walk again, one per line")
    p.add_argument("--diff-seed", action="store_true",
                   help="with --seed: compare walked/new screens against the seed's graph and captures (text/control + pixel diffs) without re-walking the base build")
    p.add_argument("--diff-controls", choices=("changed", "none", "all"),
                   help="with --diff-seed: which controls on an --only screen to tap: changed (default: only new/renamed controls), none (screen UI+pixel diff only), or all (full re-exploration)")
    p.add_argument("--events", action="store_true", help="also print a line of JSON per finished screen and per level")
    p.add_argument("--record-deps", action="store_true", help="per screen, the app classes that ran, their source files and the resources resolved (crawl.json deps, start_deps; docs/crawl.md)")
    p.add_argument("--deps-packages", help="with --record-deps: packages to probe, comma-separated (default the app package's first two parts)")
    p.add_argument("--spinner-seconds", type=float, default=6, help="how long a progress indicator may stay up offline")
    args = p.parse_args(argv)
    args.apksim = list(tail)
    for s in args.setting:
        args.apksim += ["--setting", s]
    for s in args.sdcard_file:
        args.apksim += ["--sdcard-file", s]
    if args.autofill:
        try:
            base_opts = shlex.split(args.base_option)
        except ValueError as e:
            fail(f"--base-option: {e}")
        recording = "--freeze-network" if args.freeze_network else recording_option(args.apksim) or recording_option(base_opts)
        if recording:
            fail(AUTOFILL_NO_RECORDING.format(recording))
    if args.keep_data:
        if args.base or args.base_option:
            fail("--keep-data cannot be used with --base: two walks cannot start from one prepared data slot")
    if args.jobs < 1:
        fail("-j takes 1 or more")
    only = [x.strip() for x in (args.only or "").split(",") if x.strip()]
    if args.only_file:
        try:
            with open(args.only_file) as f:
                only += [x for x in (ln.split("#", 1)[0].strip() for ln in f) if x]
        except OSError as e:
            fail(f"cannot read {args.only_file}: {e}")
    args.only_ids = list(dict.fromkeys(only))
    if args.deps_packages and not args.record_deps:
        fail("--deps-packages goes with --record-deps")
    if args.diff_seed and not args.seed:
        fail("--diff-seed goes with --seed")
    if args.diff_controls and not args.diff_seed:
        fail("--diff-controls goes with --diff-seed")
    if args.diff_controls is None:
        args.diff_controls = "changed" if args.diff_seed else "all"
    if args.seed:
        # An --only-file with no ids is allowed: a walk stopped during its captures has every screen explored, and its
        # continuation only takes the captures it lacks.
        if not args.only_ids and not args.only_file:
            fail("--seed needs --only or --only-file: a seeded walk walks only the screens named, and with none it would "
                 "walk nothing (to walk everything again, leave out --seed)")
        if args.base or args.base_option:
            fail("--seed cannot be used with --base or --base-option: a comparison walks both builds in full")
        if args.sweep:
            fail("--seed cannot be used with --sweep: the sweep runs on every screen, carried ones too")
    elif args.only or args.only_file:
        fail("--only and --only-file name screens of a --seed walk: give --seed RUN")
    return args


def walk_settings():
    """What crawl.json records of how the walk read its screens, so a seeded walk reads them the same way."""
    d = {"clock": CLOCK}
    if NET is not None:
        NET.merge_all()  # what launches fetched so far (a running one writes its file again when it ends: merged at close)
        doc = NetFreeze.read(NET.master)
        d["network"] = {"recording": "network.har", "entries": len(doc["log"]["entries"]) if doc else 0,
                        "fetched": NET.fetched, "not_kept": NET.not_kept}
        if NET.not_kept:
            d["network"]["not_kept_requests"] = list(NET.not_kept_requests)
    return d


def staged_marker(stage):
    try:
        marker = cleanup_marker(stage, os.path.join(stage, "screens"))
        if stat.S_ISREG(os.lstat(marker).st_mode):
            return marker
    except OSError:
        pass
    return None


def seed_capture(src_dir, rel):
    """A separate seed may itself be interrupted. Read its stranded captures without changing the input."""
    path = os.path.join(src_dir, rel)
    if not os.path.exists(path) and rel.startswith("screens/"):
        stage = os.path.join(src_dir, ".seed")
        if staged_marker(stage):
            return os.path.join(stage, rel)
    return path


def stage_seed(out):
    """Move OUT's captures aside, recovering an interrupted in-place walk before staging the next one."""
    stage = os.path.join(out, ".seed")
    here = os.path.join(out, "screens")
    stranded = os.path.join(stage, "screens")
    if os.path.islink(here):
        fail(f"--seed: cannot stage a linked capture folder: {here}")
    if os.path.lexists(stage):
        previous = staged_marker(stage)
        if previous is None:
            fail(f"--seed: cannot verify the previous staging folder {stage}: move it aside first")
        if not os.path.exists(here):
            return previous  # no newer captures, so the interrupted walk's staging is ready to use
        # A stop during capture left newer screens in OUT. Keep those and recover the others.
        for name in os.listdir(stranded):
            if not os.path.lexists(os.path.join(here, name)):
                os.rename(os.path.join(stranded, name), os.path.join(here, name))
        shutil.rmtree(stranded)
        os.unlink(previous)
    else:
        os.mkdir(stage)
    os.makedirs(here, exist_ok=True)
    marker = cleanup_marker(stage, here)
    with open(marker, "x"):
        pass
    os.rename(here, stranded)
    return marker


def finish_seed(marker):
    """Only the staged screens belong to this walk. Leave unrelated files beside them alone."""
    stage = os.path.dirname(marker)
    screens = os.path.join(stage, "screens")
    try:
        if staged_marker(stage) == marker:
            shutil.rmtree(screens)
            os.unlink(marker)
            os.rmdir(stage)
    except OSError:
        pass


def load_seed(args, out, combos):
    """The seed's crawl.json, checked against this run, and where its captures are read from."""
    seed_dir = os.path.abspath(args.seed)
    try:
        with open(os.path.join(seed_dir, "crawl.json")) as f:
            seed = json.load(f)
    except (OSError, ValueError) as e:
        fail(f"--seed: cannot read {os.path.join(seed_dir, 'crawl.json')}: {e}")
    if getattr(args, "autofill", False) and (seed.get("network") or os.path.exists(os.path.join(seed_dir, "network.har"))):
        fail(AUTOFILL_NO_RECORDING.format("--seed of a --freeze-network walk"))
    known = {s["id"] for s in seed.get("screens", [])}
    unknown = [o for o in args.only_ids if o not in known]
    if unknown:
        fail(f"--only: the seed has no screen {', '.join(unknown)}")
    names = [snapshot.combo_name(c) for c in combos]
    if list(seed.get("combos", [])) != names:
        fail(f"--seed: the seed was captured in {seed.get('combos', [])} and this walk captures {names}: give the seed's "
             "matrix, or walk in full (carried screens keep the seed's captures)")
    global SCREEN_IDS
    SCREEN_IDS = int(seed.get("screen_ids", 1))  # the seed's screens keep their ids, and walked ones are compared with them
    if bool(seed.get("screen_titles", False)) != bool(args.screen_titles):
        fail("--seed: the seed and this walk differ in --screen-titles, so their screen ids do not match: give both the "
             "same setting")
    return seed, seed_dir


def matrix_of(args):
    matrix, exclude = {}, []
    if args.matrix_file:
        try:
            with open(args.matrix_file) as f:
                spec = json.load(f)
        except (OSError, ValueError) as e:
            fail(f"cannot read {args.matrix_file}: {e}")
        matrix, exclude = dict(spec.get("matrix", {})), spec.get("exclude", [])
    for m in args.matrix:
        k, _, v = m.partition("=")
        if k not in AXES or not v:
            fail(f"--matrix takes AXIS=V,V with an axis of {', '.join(AXES)}")
        matrix[k] = v.split(",")
    return snapshot.expand_matrix(matrix, exclude)


STOP = {"walk": None, "out": None, "t0": None, "combos": [], "base": None}  # base: the base build's walk, once started
STOPPING = threading.Event()  # set by on_stop: Instance.launch refuses from then on
SPAWN = threading.RLock()      # held around an instance's Popen (snapshot.Worker.start) and on_stop's kills


def clean_up(walks):
    """Removes the walks' copies of a prepared data slot and their stage folders; again is harmless."""
    for w in walks:
        if w.kept:
            w.kept.remove()
        shutil.rmtree(w.stage, ignore_errors=True)


def kill_instances(walks):
    killed = []
    with SPAWN:
        for w in walks:
            for inst in w.instances:
                try:
                    proc = inst.proc
                    if proc is not None and proc.poll() is None:
                        proc.kill()
                        if w.kept:
                            killed.append(proc)
                except Exception:  # noqa: BLE001
                    pass
    # A kill returns before the process has released its slot. Share one short wait across the pool.
    deadline = time.monotonic() + 0.25
    for proc in killed:
        try:
            proc.wait(timeout=max(0, deadline - time.monotonic()))
        except (OSError, subprocess.TimeoutExpired):
            pass


def write_finished(out, doc):
    """crawl.json of a walk that ran to its end, written whole. A stop from here on ends the process (143) and must not
    write the walk again as one cut short (on_stop): only the page, which takes a while for a large app, is left out."""
    stopped = []
    for s in (signal.SIGTERM, signal.SIGINT):
        signal.signal(s, lambda *_: stopped.append(1))
    path = os.path.join(out, "crawl.json")
    with open(path + ".part", "w") as f:
        json.dump(doc, f, indent=1)
    os.replace(path + ".part", path)
    for s in (signal.SIGTERM, signal.SIGINT):
        signal.signal(s, lambda *_: sys.exit(143))
    if stopped:
        sys.exit(143)


END_ONCE = threading.Lock()


def on_stop(signum, frame):
    """SIGTERM or SIGINT (Greenroom's Stop): the walk so far is written as a walk cut short, the instances end, exit 143.
    Fast, as a caller gives a few seconds before it kills the process tree: what is known is written as it is (the
    screens found, the transitions merged, the captures taken), with no replay or capture of more. No instance starts
    once it has begun (STOPPING), the document is read before the instances are killed (so their deaths are not
    findings), and the kill is made again last, for one a pool thread had in Popen meanwhile."""
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
    signal.signal(signal.SIGINT, signal.SIG_IGN)
    sig = "SIGTERM" if signum == signal.SIGTERM else "SIGINT"
    end_walk(f"stopped ({sig})", 143)


def end_walk(why, code):
    """The walk cut short, for [why], from the signal handler or from any thread: written as far as it is known, the
    instances killed, the process ended with [code]. Returns only to a signal that arrives while this is under way."""
    if not END_ONCE.acquire(blocking=False):
        if code == 143 and threading.current_thread() is threading.main_thread():
            return
        while True:  # another thread is ending the walk: this one does nothing more
            time.sleep(60)
    STOPPING.set()
    if code != 143:
        log(why)
    walk = STOP["walk"]
    if walk is None:
        os._exit(code)
    walks = [walk] + ([STOP["base"]] if STOP["base"] else [])
    try:
        if walk.t_explore == 0:
            walk.t_explore = time.time() - STOP["t0"]
        walk.cut_by.add("stopped")
        if code != 143:
            walk.signin_warnings.append(why)
        doc = None
        for _ in range(5):  # the pool's threads may still be appending
            try:
                doc = json.loads(json.dumps(walk.doc()))
                break
            except RuntimeError:
                time.sleep(0.05)
        kill_instances(walks)
        if doc is None:
            log("stopped: the walk could not be read while its threads ran: crawl.json not written")
        else:
            doc["incomplete"].append((why if code == 143 else "stopped (the sign-in failed)")
                                     + f" after {time.time() - STOP['t0']:.0f} s"
                                     + (" during the base build's walk (this is the new build's)" if STOP["base"] else "")
                                     + f": {len(doc['unexplored'])} screen(s) not explored")
            doc["stopped"] = True
            doc["combos"] = [snapshot.combo_name(c) for c in STOP["combos"]]
            doc["screen_titles"] = TITLES_ARE_IDENTITY
            doc["screen_ids"] = SCREEN_IDS  # a resume (--seed on this walk) makes its ids the same way
            doc["dedup_variants"] = bool(walk.dedup_variants)
            if walk.variant_aliases:
                doc["variant_aliases"] = dict(walk.variant_aliases)
            if NET is not None:
                NET.merge_all()
            doc.update(walk_settings())
            doc["seconds"]["total"] = round(time.time() - STOP["t0"], 1)
            with open(os.path.join(STOP["out"], "crawl.json.part"), "w") as f:
                json.dump(doc, f, indent=1)
            os.replace(os.path.join(STOP["out"], "crawl.json.part"), os.path.join(STOP["out"], "crawl.json"))
            # Before the page, whose small pictures take a while: a caller may kill what is left a few seconds after a stop.
            clean_up(walks)
            write_report(STOP["out"], doc)
            log(f"stopped: {len(doc['screens'])} screens, {len(doc['unexplored'])} not explored, written to "
                f"{os.path.join(STOP['out'], 'crawl.json')}")
    finally:
        try:
            kill_instances(walks)
            clean_up(walks)
        finally:
            try:
                sys.stdout.flush()
            finally:
                os._exit(code)


def main():
    args = parse(sys.argv[1:])
    global TITLES_ARE_IDENTITY
    TITLES_ARE_IDENTITY = args.screen_titles
    apk = os.path.abspath(args.apk)
    if not os.path.isfile(apk):
        fail(f"no APK {apk}")
    base_apk = os.path.abspath(args.base) if args.base else (apk if args.base_option else None)
    if base_apk and not os.path.isfile(base_apk):
        fail(f"no APK {base_apk}")
    combos = [] if args.no_captures else matrix_of(args)
    out = os.path.abspath(args.out)
    seed = src_dir = seed_marker = None
    cleared = [os.path.join(out, d) for d in ("screens", "base-screens", "diff")]
    if args.seed:
        seed, src_dir = load_seed(args, out, combos)
        if os.path.exists(out) and os.path.samefile(src_dir, out):
            seed_marker = stage_seed(out)
            src_dir = os.path.dirname(seed_marker)
        else:
            # Compare directory identities as well as resolving links. On a case-insensitive volume the
            # same ancestor can have different spellings in the two arguments.
            ancestor = os.path.realpath(src_dir)
            existing = [folder for folder in cleared if os.path.isdir(folder)]
            while existing:
                for folder in existing:
                    if os.path.samefile(ancestor, folder):
                        fail(f"--seed: {src_dir} is inside an output folder this walk clears: {folder}")
                parent = os.path.dirname(ancestor)
                if parent == ancestor:
                    break
                ancestor = parent
        if "start_deps" in seed and not args.record_deps:
            log("note: the seed recorded deps and this walk does not: screens walked again will have none (add --record-deps)")
    for folder in cleared:
        shutil.rmtree(folder, ignore_errors=True)
    os.makedirs(out, exist_ok=True)
    global NET, CLOCK
    if seed is not None and seed.get("clock"):
        CLOCK = seed["clock"]  # the seed's screens were read at this time: the ones walked again are too
    elif args.freeze_network:
        CLOCK = time.strftime("%Y-%m-%dT%H:%M:00Z", time.gmtime())  # the recording's data is from now
    if args.freeze_network:
        if seed is None:
            shutil.rmtree(os.path.join(out, "network"), ignore_errors=True)
            for n in ("network.har", "network.har" + NetFreeze.SECRETS):
                if os.path.exists(os.path.join(out, n)):
                    os.remove(os.path.join(out, n))
        NET = NetFreeze(out, src_dir if seed is not None else None)
    t0 = time.time()
    snap_override = seed.get("snapshot") if (seed is not None and args.diff_seed and "snapshot" in seed) else None
    args._seed_dedup_variants = seed.get("dedup_variants") if (seed is not None and "dedup_variants" in seed) else None
    new = Explorer("new", apk, args, out, [], combos=combos, snapshot_override=snap_override)
    base = None
    STOP.update(walk=new, out=out, t0=t0, combos=combos)
    signal.signal(signal.SIGTERM, on_stop)
    signal.signal(signal.SIGINT, on_stop)
    try:
        n_jobs = args.jobs
        if seed is not None and args.only_ids and not seed.get("stopped"):
            n_jobs = min(args.jobs, len(args.only_ids))
        new.pool(n_jobs)
        if seed is not None:
            new.explore_seeded(seed, args.only_ids)
        else:
            new.explore()
        log(f"[new] {len(new.screens)} screens, {len(new.edges)} transitions in {new.t_explore:.1f} s")
        sc = None
        if seed is not None and args.diff_seed:
            doc_combos = [snapshot.combo_name(c) for c in combos]
            sc = SeedCompare(new, seed, src_dir, {"combos": doc_combos, "findings": new.findings}, args, out)
        if combos:
            ids = None
            if seed is not None:
                # The --only screens, and carried ones the seed has no captures for (a walk stopped before its captures).
                missing = [i for i in new.order if seed.get("stopped") and new.screens[i]["origin"] == "carried"
                           and any(snapshot.combo_name(c) not in (new.screens[i].get("captures") or {}) for c in combos)]
                new.captured_now = set(missing)
                ids = [i for i in new.order if new.screens[i]["origin"] == "walked"] + missing
            new.on_captured = sc.compare if sc is not None else None
            new.capture(combos, ids)
            log(f"[new] {len(combos)} combination(s) captured in {new.t_capture:.1f} s")
        if seed is not None:
            new.carry_captures(lambda rel: seed_capture(src_dir, rel))
        doc = new.doc()
        doc["combos"] = [snapshot.combo_name(c) for c in combos]
        doc["screen_titles"] = bool(args.screen_titles)
        doc["screen_ids"] = SCREEN_IDS
        doc.update(walk_settings())
        doc["snapshot"] = bool(new.use_snapshot)
        doc["dedup_variants"] = bool(new.dedup_variants)
        if new.variant_aliases:
            doc["variant_aliases"] = dict(new.variant_aliases)
        if sc is not None:
            sc.doc = doc
            sc.finish(new.instances[0] if new.instances else None)
        sweep = None
        if args.sweep:
            sweep = Sweep(new, parse_sweep(args.sweep), args, read_allow(args.allow))
            sweep.run()
            sweep.finish()
            doc["sweep"] = {"plan": [n if not v else f"{n}={v}" for n, v in sweep.plan], "checked": len(sweep.checked),
                            "seconds": round(sweep.seconds, 1), "allow": args.allow,
                            "stale": [f"{r['rule']} {r['screen']} {r['detail']}".strip() for r in sweep.allow if not r["used"]]}
            doc["findings"] += sweep.found
            log(f"[sweep] {len(sweep.checked)} cases in {sweep.seconds:.1f} s: {len(sweep.found)} finding(s), "
                f"{sum(1 for f in sweep.found if f['allowed'])} allowed")
            for f in sweep.found:
                log(f"{'allowed' if f['allowed'] else 'FINDING':>8}  {f['perturbation']:<15} {f['rule']:<18} {f['screen']}  {f['detail']}")
        if base_apk:
            # The new build's instances end first: they hold data slots, and a base instance would take the next
            # ones (another device identity), and twice the JVMs would be alive.
            new.close()
            base = Explorer("base", base_apk, args, out, shlex.split(args.base_option), shots="base-screens", combos=combos)
            STOP.update(base=base)
            base.pool(args.jobs)
            base.explore()
            log(f"[base] {len(base.screens)} screens in {base.t_explore:.1f} s")
            if combos:
                base.capture(combos)
            pairs = pair_builds(new, base, args)
            diffs = {}
            inst = base.instances[0]
            for p in pairs:
                if not (p["id"] and p["base"]):
                    continue
                d = {}
                ns, bs = new.screens[p["id"]], base.screens[p["base"]]
                ud = ui_diff(bs, ns, controls=p["base"] in base.explored and p["id"] in new.explored)
                if ud:
                    p["ui_diff"] = ud
                unstable = set(ns.get("unsettled", [])) | set(bs.get("unsettled", []))
                if unstable:
                    p["unstable"] = sorted(unstable)  # it animates for ever there: its captures differ from run to run, so they are not compared
                for c in doc["combos"]:
                    a_, b_ = ns["captures"].get(c), bs["captures"].get(c)
                    if c in unstable:
                        continue
                    if not (a_ and b_):
                        doc["findings"].append({"kind": "compare", "build": "new", "path": ns["path"],
                                                "detail": f"{p['id']} {c}: no capture in {'the new' if not a_ else 'the base'} build to compare"})
                        continue
                    if a_ and b_:
                        d[c] = diff_images(inst, os.path.join(out, b_), os.path.join(out, a_), c,
                                           os.path.join(out, "diff", p["id"]), args.diff_delta, args.diff_pixels, out)
                        if d[c].get("error"):
                            doc["findings"].append({"kind": "compare", "build": "new", "path": ns["path"],
                                                    "detail": f"{p['id']} {c}: the image comparison failed: {d[c]['error']}"})
                if d:
                    diffs[p["id"]] = d
                if unstable and p["status"] == "same":
                    p["why"] = "animates for ever in " + ", ".join(sorted(unstable)) + ": those captures are not compared"
                if p["status"] == "same" and any(x.get("differs") for x in d.values()):
                    p["status"] = "changed"
                    p["why"] = "looks different: " + ", ".join(c for c, x in d.items() if x.get("differs"))
            for p in pairs:
                unstable_pair(p, new.screens.get(p["id"]) if p["id"] else None, base.screens.get(p["base"]) if p["base"] else None, "base build")
            doc["compare"] = pairs
            doc["unstable"] = unstable_list(pairs)
            doc["diffs"] = diffs
            doc["base_screens"] = base.doc()["screens"]
            doc["base_edges"] = base.edges
            doc["base_unexplored"] = base.unexplored()
            doc["findings"] += [f for f in base.findings if f["kind"] != "note"]
            doc["incomplete"] += [f"base: {x}" for x in base.incomplete]
        doc["seconds"]["total"] = round(time.time() - t0, 1)
    except DepsOff as e:
        fail(str(e))  # the finally below still closes the instances
    finally:
        new.close()
        if base:
            base.close()
    if NET is not None:
        doc["network"] = walk_settings()["network"]  # with what the last launches fetched, written as they ended
        if NET.not_kept:
            first = NET.not_kept_requests[0] if NET.not_kept_requests else {}
            log(f"network: {NET.not_kept} fetched 401/403 answer(s) were not kept in network.har: the app's sign-in was "
                f"answered from the recording and the server refused what followed (first: {first.get('status')} "
                f"{first.get('method')} {first.get('url')}: {first.get('reason')}). Screens walked then may show a "
                "signed-out or error state; see crawl.json network.not_kept_requests")
    write_finished(out, doc)
    if seed_marker is not None:
        finish_seed(seed_marker)
    if write_report(out, doc):
        log(f"report: {os.path.join(out, 'report.html')}")
    if args.sweep:
        junit(args.junit or os.path.join(out, "junit.xml"), sweep)
    crashes = [f for f in doc["findings"] if f["kind"] in ("crash", "compare") or (f["kind"] == "sweep" and not f["allowed"])]
    differs = [p for p in doc.get("compare", []) if p["status"] not in ("same", "unknown", "unstable")]
    shaky = [p for p in doc.get("compare", []) if p["status"] == "unstable"]
    for p in differs + shaky:
        log(f"{p['status']:>8}  {p['id'] or p['base']}  {p.get('why') or ''}")
    walk_only = [p for p in shaky if p.get("unstable_in") == ["walk"]]
    if walk_only:
        # Stable in the seed, unstable now: the change under test may be what makes its requests fail.
        log(f"{len(walk_only)} pair(s) left out as unstable only because of this walk, stable in the "
            f"{'seed' if getattr(args, 'diff_seed', False) else 'base build'}: the change may be what broke them "
            + ("(counted as differences: --fail-on-unstable)" if args.fail_on_unstable else "(--fail-on-unstable fails the run on them)")
            + ": " + ", ".join(p["id"] or p["base"] for p in walk_only))
        if args.fail_on_unstable:
            differs += walk_only
    walked = [s for s in doc["screens"] if s.get("origin", "walked") == "walked"]
    unstable = [s["id"] for s in walked if s.get("unstable")]
    if unstable:
        log(f"{len(unstable)} of {len(walked)} screen(s) walked are unstable (content that changed between two reads, "
            "or requests that failed while reached): no baseline for a later --diff-seed; see `unstable` in crawl.json"
            + (". More than half: does the app reach its servers from here?" if len(unstable) * 2 > len(walked) else ""))
    code = 1 if crashes or differs else 0
    if args.events:
        print(json.dumps({"event": "done", "exit": code, "screens": len(doc["screens"]), "edges": len(doc["edges"]),
                          "incomplete": doc["incomplete"], "seconds": doc["seconds"]}), flush=True)
    sys.exit(code)


if __name__ == "__main__":
    main()
