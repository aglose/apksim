#!/usr/bin/env python3
"""The app map: a crawl's screens as one page for the browser (docs/app-map.md).

Usage: appmap.py CRAWL_DIR [--no-open]            writes CRAWL_DIR/report.html and opens it
       appmap.py CRAWL_DIR --site DIR             a folder to host: index.html, its pictures, and embed.js
       appmap.py CRAWL_DIR --file FILE.html       one file with everything in it, to send or attach
       options: --title TEXT, --link URL (the pull request or commit the map is about), --combos REGEX, --no-full,
                --no-open

(`apksim map` in the launcher.) CRAWL_DIR is what `crawl.py --out` wrote: crawl.json, screens/ and, for a comparison,
base-screens/ and diff/. crawl.py writes report.html itself at the end of a walk, through [write_report]. No walk is made
and nothing is sent anywhere: the page has no request of its own but for the pictures beside it.

The page is scripts/appmap.html with the map's data put in as JSON. [map_data] makes that data from crawl.json: one place
per screen (per pair, in a comparison), its place in the walk's tree, the transitions merged, and which changed screens
only repeat a change of the screen behind them ([echoes]). Standard library only.
"""
import argparse, base64, datetime, hashlib, json, os, pathlib, re, shutil, struct, subprocess, sys, tempfile, webbrowser

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PAGE = os.path.join(ROOT, "scripts", "appmap.html")
FONT = os.path.join(ROOT, "scripts", "appmap.woff2")  # Atkinson Hyperlegible Next's Latin part; its licence: appmap-font-OFL.txt
THUMB = (132, 0.72)   # width and JPEG quality of the picture every screen has in the page itself
MEDIUM = (480, 0.8)   # of the one shown when the map is close or a screen is open
INLINE_BUDGET = 14 << 20  # bytes of medium pictures report.html holds; past it they are read from the crawl's folder
PSEUDO = ("EXIT", "CRASH", "SKIPPED", "FAILED")
ECHO_SHARE = 0.85     # of a changed screen's differing area that has to be where the screen behind it differs
ECHO_EACH = 0.5       # of each one of its areas
ECHO_MARGIN = 12      # pixels around that area


# ------------------------------------------------------------------------------------------------------- the data

def action_of(path):
    """A path's last step as words: "tap-text Trips" is Trips, "tap 158 1110" is "tap 158 1110"."""
    steps = (path or {}).get("steps") or []
    if not steps:
        return ""
    last = steps[-1]
    return last[len("tap-text "):] if last.startswith("tap-text ") else last


def start_name(path):
    """A name for a screen the walk started on: what its deep link ends with, "Start" for the launcher."""
    uri = (path or {}).get("start")
    if not uri:
        return "Start"
    link = re.split("[?#]", uri)[0]     # what follows can hold a token, and a name is shown
    return link.split("://", 1)[-1].strip("/").split("/")[-1] or link


def png_size(path):
    try:
        with open(path, "rb") as f:
            head = f.read(24)
        if head[:8] == b"\x89PNG\r\n\x1a\n" and head[12:16] == b"IHDR":
            return struct.unpack(">II", head[16:24])
    except OSError:
        pass
    return None


def area(b):
    return max(0, b[2] - b[0]) * max(0, b[3] - b[1])


def covered(box, others, margin=ECHO_MARGIN):
    """The area of [box] that lies in the union of [others], each grown by [margin]."""
    clips = []
    for o in others:
        c = [max(box[0], o[0] - margin), max(box[1], o[1] - margin), min(box[2], o[2] + margin), min(box[3], o[3] + margin)]
        if area(c):
            clips.append(c)
    xs = sorted({x for c in clips for x in (c[0], c[2])})
    total = 0
    for x0, x1 in zip(xs, xs[1:]):
        spans = sorted((c[1], c[3]) for c in clips if c[0] <= x0 and c[2] >= x1)
        end = None
        for a, b in spans:
            if end is None or a > end:
                total += (b - a) * (x1 - x0)
                end = b
            elif b > end:
                total += (b - end) * (x1 - x0)
                end = b
    return total


def words_changed(ui):
    """Whether a pair's title, texts or controls differ (a [ui_diff] also carries sizes)."""
    return bool(ui) and any(ui.get(k) for k in ("title", "texts", "controls"))


def lies_over(n, under):
    """Whether screen [n] is a window that leaves some of [under] in sight: a dialog, a sheet or a menu. The walk reads the
    front window alone, so its size is that window's right and bottom edge, short of the display's; a popup that is read
    together with its screen has `over`."""
    a, b = n.get("size"), under.get("size")
    return bool(n.get("over") or a and b and (a[0] < b[0] and a[1] <= b[1] or a[1] < b[1] and a[0] <= b[0]))


def own_area(r, n, d):
    """Whether the differing area [r] of the window [n] is its own, and not one of the screen behind it, whose
    comparison in the same combination is [d]. A crawl lists its eight largest areas: one missing from a full list may be a
    smaller one it left out."""
    if covered(r, d["regions"]) >= ECHO_EACH * area(r):
        return False
    size = n.get("size")
    if size and not n.get("over") and (r[0] >= size[0] or r[1] >= size[1]):
        return False                    # past the window's edge
    return not (d.get("regions_more") and area(r) <= min(area(x) for x in d["regions"]))


def echoes(nodes):
    """Marks changed screens that only repeat what changed on a screen behind them: node["echo"] = that screen's index.
    A dialog over an edited screen shows it dimmed, so its picture differs too, and a reviewer would look at one change
    five times. An echo is a window over that screen ([lies_over]), has no changed words or controls of its own, and its
    differing areas are where those of the screen are, in every combination that differs: each area, as one button of its
    own recoloured beside a large change behind is a change of its own. Two full screens with the same
    recoloured bar are two changes. It stays `changed`: the crawl's verdict is not altered, only how the page groups it."""
    for i, n in enumerate(nodes):
        if n["st"] != "changed" or words_changed(n.get("ui")):
            continue
        mine = {c: d for c, d in (n.get("diff") or {}).items() if d.get("differs") and d.get("regions")}
        if not mine or any(d.get("sizeChanged") for d in mine.values()):
            continue
        p, seen = n["p"], {i}
        while p is not None and p >= 0 and p not in seen:
            seen.add(p)
            up = nodes[p]
            if up["st"] == "changed" and lies_over(n, up):
                # Each combination against its own: another display's areas are in other pixels.
                theirs = {c: d for c, d in (up.get("diff") or {}).items() if d.get("regions")}
                if all(c in theirs and sum(covered(r, theirs[c]["regions"]) for r in d["regions"]) >= ECHO_SHARE * sum(area(r) for r in d["regions"])
                       and not any(own_area(r, n, theirs[c]) for r in d["regions"]) for c, d in mine.items()):
                    n["echo"] = up.get("echo", p)
                    break
            if lies_over(n, up):
                break                   # this one is what stands behind it: nothing of the screens above it shows
            p = up["p"]


def followed(e):
    """Whether a walk knows where a transition leads: not one left out (--skip), past a limit, or whose replay failed."""
    return e.get("kind") != "skipped" and e.get("to") not in ("SKIPPED", "FAILED", None)


def untried(screens, edges):
    """{(screen id, label)} of the controls a walk saw and cannot say where they lead: past --max-actions, out of time, not
    followed (--max-screens, --max-repeat), or a replay that failed. Every control tried has a transition, if only to its
    own screen, so one with none was not tried: it says nothing about the build."""
    left = {}
    for s in screens:
        for a in s.get("actions") or []:
            left[s["id"], a.get("label")] = left.get((s["id"], a.get("label")), 0) + 1
    out = set()
    for e in edges:
        k = (e["from"], e["action"])
        if followed(e):
            left[k] = left.get(k, 0) - 1
        else:
            out.add(k)
    return out | {k for k, n in left.items() if n > 0}


def unread(screens, unexplored, partly):
    """Ids of screens whose controls a walk never read: found and not explored, or not reached again when it came to them."""
    return (set(unexplored or []) - set(partly or [])) | {s["id"] for s in screens if s.get("flaky") and not s.get("actions")}


def unlisted(screens):
    """Ids of screens whose `actions` are not all of their controls: a scroll to more of them failed (crawl.py). A control
    missing there may be further down. Not the same as a screen the time ran out on, whose controls were all seen: which
    of those were not tried, [untried] tells."""
    return {s["id"] for s in screens if s.get("unlisted")}


def not_listed(screens):
    """Whether the control [label] of screen [i] may be one that a walk did not list there: f(i, label)."""
    short, listed = unlisted(screens), {(s["id"], a.get("label")) for s in screens for a in s.get("actions") or []}
    return lambda i, label: i in short and (i, label) not in listed


def route_changes(new, base, pairs, new_unread, base_unread):
    """Transitions added, removed and retargeted between two graphs ({"screens", "edges"}), out of the screens [pairs] names
    ((id, base id), a base screen may be in two). Only what both walks know: a control one of them did not try, one missing
    where it did not list them all, or a screen whose controls it never read, is no difference."""
    names, ends = {}, {}
    for i, b in pairs:
        ends.setdefault(b, {b}).add(i)
        if i not in new_unread and b not in base_unread:
            names.setdefault(b, []).append(i)
    base_of = {i: b for b, ids in names.items() for i in ids}

    def table(edges, name):
        t, count = {}, {}
        for e in edges:
            for f in name(e["from"]):
                k = (f, e["action"])
                count[k] = count.get(k, 0) + 1
                t[k + (count[k],)] = e["to"] if followed(e) else None
        return t
    cur, old = table(new["edges"], lambda i: [i] if i in base_of else []), table(base["edges"], lambda b: names.get(b, []))
    new_open, base_open = untried(new["screens"], new["edges"]), untried(base["screens"], base["edges"])
    new_short, base_short = unlisted(new["screens"]), unlisted(base["screens"])
    res = {"added": [], "removed": [], "retargeted": []}
    for k, to in cur.items():
        if to is None:
            continue
        if k not in old:
            if (base_of[k[0]], k[1]) not in base_open and base_of[k[0]] not in base_short:
                res["added"].append({"from": k[0], "action": k[1], "to": to})
        elif old[k] is not None and to not in ends.get(old[k], {old[k]}):
            res["retargeted"].append({"from": k[0], "action": k[1], "to": to, "base_to": old[k]})
    for k, to in old.items():
        if to is not None and k not in cur and k[:2] not in new_open and k[0] not in new_short:
            res["removed"].append({"from": k[0], "action": k[1], "base_to": to})
    return res


def far_screens(doc, nodes, index, base_index):
    """Marks what a walk cannot vouch for, node["far"]: a new screen the base walk had no chance to see, as every way to one
    is a control it did not try or may not have listed, on a screen it did not explore, or on another such screen; and a gone
    screen a control that is still there may lead to, which this walk did not try or may not have listed (or it did not
    explore the screen the control is on)."""
    screens, edges = doc.get("screens") or [], doc.get("edges") or []
    bases = {s["id"]: s for s in [*screens, *(doc.get("base_screens") or [])]}.values()  # a seeded walk's hold only those walked again
    base_edges = doc.get("base_edges") or []
    blank, not_tried = unread(bases, doc.get("base_unexplored"), unlisted(bases)), untried(bases, base_edges)
    hidden = not_listed(bases)
    far = {i for i, n in enumerate(nodes) if n["st"] == "new"}
    ways = {i: [] for i in far}
    for e in edges:
        i, f = index.get(e.get("to")), index.get(e["from"])
        if i in far and f is not None and f != i:
            b = nodes[f].get("base")
            ways[i].append((f, b in blank or (b, e["action"]) in not_tried or hidden(b, e["action"])))
    while True:
        out = {i for i in far if nodes[i]["p"] == -1 or not ways[i] or any(not open_ and f not in far for f, open_ in ways[i])}
        if not out:
            break
        far -= out
    blank, not_tried = unread(screens, doc.get("unexplored"), doc.get("partly_explored")), untried(screens, edges)
    hidden = not_listed(screens)
    gone = {i for i, n in enumerate(nodes) if n["st"] == "gone"}
    hid, grew = set(), True
    while grew:
        grew = False
        for e in base_edges:
            i, f = base_index.get(e.get("to")), base_index.get(e["from"])
            if i in gone and i not in hid and f is not None and f != i:
                n = nodes[f]
                if f in hid or n["st"] != "gone" and (n["id"] in blank or (n["id"], e["action"]) in not_tried
                                                         or hidden(n["id"], e["action"])):
                    hid.add(i)
                    grew = True
    for i in far | hid:
        nodes[i]["far"] = True


def merged_links(edges, index):
    """[from, to, [action, ...]] per pair of screens, in walk order; edges to no screen are left out."""
    out, at = [], {}
    for e in edges:
        a, b = index.get(e.get("from")), index.get(e.get("to"))
        if a is None or b is None or e.get("kind") == "skipped":
            continue
        k = (a, b)
        if k not in at:
            at[k] = len(out)
            out.append([a, b, []])
        names = out[at[k]][2]
        if e["action"] not in names:
            names.append(e["action"])
    return out


def moves_of(doc, nodes, index, base_index):
    """The transitions that were added, removed, renamed or lead elsewhere: {"kind", "from", "action", "to", "was"} by index.
    A seeded walk lists them (`edge_changes`); for two full walks they are read from both graphs, for screens both
    explored ([route_changes])."""
    out = []
    ch = doc.get("edge_changes")
    if ch is None and doc.get("base_edges") is not None and doc.get("compare"):
        ch = route_changes(doc, {"screens": doc.get("base_screens") or [], "edges": doc["base_edges"]},
                           [(p["id"], p["base"]) for p in doc["compare"] if p.get("id") and p.get("base")],
                           unread(doc["screens"], doc.get("unexplored"), doc.get("partly_explored")),
                           unread(doc.get("base_screens") or [], doc.get("base_unexplored"), unlisted(doc.get("base_screens") or [])))

    def place(i, base=False):
        """An index, or the word for a transition that ends on no screen (EXIT, CRASH)."""
        if base and i in base_index:
            return base_index[i]
        return index.get(i, base_index.get(i, i))
    for kind, key in (("added", "added"), ("removed", "removed"), ("moved", "retargeted")):
        for e in (ch or {}).get(key) or []:
            f = index.get(e["from"], base_index.get(e["from"]))
            if f is None or any(k in e and e[k] is None for k in ("to", "base_to")):  # None: a control not followed
                continue
            m = {"kind": kind, "from": f, "action": e["action"]}
            if "to" in e:
                m["to"] = place(e["to"])
            if "base_to" in e:
                m["was"] = place(e["base_to"], True)
            out.append(m)
    # Every transition of a new screen is new, and a control that stays on its screen moves nobody.
    out = [m for m in out if "new" not in (nodes[m["from"]]["st"], nodes[m["from"]].get("was")) and any(k in m and m[k] != m["from"] for k in ("to", "was"))]
    # A control that kept its destination under another name is one change, not two.
    for m in [m for m in out if m["kind"] == "removed"]:
        same_way = [x for x in out if x["kind"] == "added" and x["from"] == m["from"] and x["to"] == m["was"]]
        if len(same_way) == 1 and sum(x["kind"] == "removed" and x["from"] == m["from"] and x["was"] == m["was"] for x in out) == 1:
            same_way[0].update(kind="renamed", old=m["action"])
            out.remove(m)
    return out, (ch or {}).get("note")


def map_data(doc, combos=None):
    """What the page draws, from a crawl.json document. Pictures are named by their path in the crawl's folder."""
    combos = combos or doc.get("combos") or []
    new = {s["id"]: s for s in doc.get("screens", [])}
    base = {s["id"]: s for s in doc.get("base_screens", [])}
    pairs = doc.get("compare")
    nodes, index, base_index = [], {}, {}

    def add(s, bs, pair):
        one = s or bs or {"id": (pair or {}).get("base"), "path": {}}
        i = len(nodes)
        n = {"id": one["id"], "a": one.get("activity") or "", "t": one.get("title") or "", "d": one.get("depth", 0), "p": -1,
             "st": (pair or {}).get("status"), "via": action_of(one.get("path")), "path": one.get("path") or {},
             "size": one.get("size"), "over": bool(one.get("overlay")), "count": one.get("nodes"), "x": one.get("texts") or [], "acts": [],
             "img": {c: s["captures"][c] for c in combos if s and c in (s.get("captures") or {})},
             "bimg": {c: bs["captures"][c] for c in combos if bs and c in (bs.get("captures") or {})}}
        if one.get("parent") is None:
            n["via"] = start_name(one.get("path"))
        for k, v in (("base", (pair or {}).get("base")), ("was", (pair or {}).get("was")), ("why", (pair or {}).get("why")),
                     ("in", (pair or {}).get("unstable_in")), ("anim", (pair or {}).get("unstable")), ("ui", (pair or {}).get("ui_diff")),
                     ("sz", None if n["img"] or n["bimg"] else one.get("size")), ("flaky", one.get("flaky")), ("unst", one.get("unstable")),
                     ("still", False if one.get("settled") is False else None),
                     ("carried", True if one.get("origin") == "carried" else None),
                     ("src", (one.get("deps") or {}).get("sources") or None)):
            if v is not None:
                n[k] = v
        nodes.append(n)
        if s and (pair is None or pair.get("id")):
            index[s["id"]] = i
        if pair and pair.get("base"):
            base_index[pair["base"]] = i
        return i

    if pairs:
        paired = set()
        order = {s["id"]: i for i, s in enumerate(doc.get("screens", []))}
        # In the order the walk found them, the gone ones after all others.
        for p in sorted(pairs, key=lambda p: order.get(p["id"], len(order))):
            gone = p["id"] is None
            s, bs = new.get(p["id"]), base.get(p["base"])
            if gone and bs is None:
                bs = new.get(p["base"])  # a carried screen nothing leads to any more: its record is the walk's
            add(s, bs, p)
            paired.add(p["id"] or p["base"])
        for s in doc.get("screens", []):
            if s["id"] not in paired:
                add(s, None, None)
    else:
        for s in doc.get("screens", []):
            add(s, None, None)

    # The tree: a screen's parent on its own side.
    for i, n in enumerate(nodes):
        s = new.get(n["id"]) if n["st"] != "gone" and not (n["st"] == "unstable" and n.get("was") == "gone") else None
        one = s or base.get(n.get("base")) or new.get(n["id"]) or {}
        par = one.get("parent")
        if par is not None:
            at = index.get(par) if s else base_index.get(par, index.get(par))
            if at is None:
                at = base_index.get(par)
            n["p"] = -2 if at is None or at == i else at  # -2: the walk names a screen that is not here
    for i in range(len(nodes)):  # a cycle (a damaged file) ends where it began
        seen, k = set(), i
        while k >= 0 and k not in seen:
            seen.add(k)
            k = nodes[k]["p"]
        if k >= 0:
            nodes[i]["p"] = -2

    # What each control leads to.
    ways = {}
    for side, edges, at in (("new", doc.get("edges") or [], index), ("base", doc.get("base_edges") or [], base_index)):
        for e in edges:
            i = at.get(e["from"])
            if i is None or (side == "base" and nodes[i]["st"] != "gone" and nodes[i].get("was") != "gone"):
                continue
            to = at.get(e.get("to"), index.get(e.get("to"), e.get("to")))
            ways.setdefault(i, {}).setdefault((e["action"], e.get("cmd")), []).append((to, e.get("note"), e.get("kind")))
    for i, n in enumerate(nodes):
        gone = n["st"] == "gone" or n.get("was") == "gone"
        one = (base.get(n.get("base")) if gone else new.get(n["id"])) or new.get(n["id"]) or {}
        used = set()
        for a in one.get("actions") or []:
            k = (a["label"], a.get("cmd"))
            got = ways.get(i, {}).get(k)
            c = {"l": a["label"], "b": a.get("box")}
            if a.get("scrolls"):
                c["s"] = a["scrolls"]
            if got:
                used.add(k)
                to, note, kind = got.pop(0) if len(got) > 1 else got[0]
                if kind != "skipped":
                    c["to"] = to
                if note:
                    c["n"] = note
            if a.get("skipped"):
                c["skip"] = a["skipped"]
            n["acts"].append(c)
        for (label, _), got in ways.get(i, {}).items():
            if (label, _) not in used:
                n["acts"].extend({"l": label, "to": to, **({"n": note} if note else {})} for to, note, kind in got if kind != "skipped")

    diffs = doc.get("diffs") or {}
    for n in nodes:
        d = diffs.get(n["id"])
        if d and n["st"] is not None:
            n["diff"] = {c: {k: v for k, v in x.items() if k != "maxDelta"} for c, x in d.items()}
    echoes(nodes)                       # judged on every combination, then only the ones shown are kept
    far_screens(doc, nodes, index, base_index)
    for n in nodes:
        del n["over"]
        if n["size"] is None:
            del n["size"]
        if n.get("diff"):
            n["diff"] = {c: x for c, x in n["diff"].items() if c in combos}

    def place_of(path, side):
        """The screen a finding's path ends on or goes on from: the longest path of a screen of its build that begins it."""
        best, at = -1, None
        if not isinstance(path, dict):
            return None
        for i, n in enumerate(nodes):
            p = (base.get(n.get("base")) or {}).get("path") if side == "base" else None if n["st"] == "gone" else n["path"]
            if not p:
                continue
            k = p.get("steps") or []
            if p.get("start") == path.get("start") and (path.get("steps") or [])[:len(k)] == k and len(k) > best:
                best, at = len(k), i
        return at
    findings, limits = [], []
    for f in doc.get("findings") or []:
        side = "base" if f.get("build") == "base" and pairs else "new"
        at = (base_index if side == "base" else index).get(f.get("screen"))
        if f.get("kind") == "note":     # "ID: 61 controls, the first 40 tried"
            m = re.search(r"(\d+) controls, the first (\d+) tried", f.get("detail") or "")
            if m:
                limits.append({"detail": f"{m[2]} of {m[1]} tried", "at": at if at is not None else place_of(f.get("path"), side), "build": side})
            continue
        out = {"kind": f["kind"], "detail": f.get("detail") or "", "at": at if at is not None else place_of(f.get("path"), side),
               "path": f.get("path")}
        for k in ("build", "rule", "perturbation", "allowed", "before", "after", "diff", "repro", "repro_cmds"):
            if f.get(k):
                out[k] = f[k]
        findings.append(out)

    moves, note = moves_of(doc, nodes, index, base_index)
    out = {"v": 1, "apk": doc.get("apk") or "app", "combos": combos, "nodes": nodes,
           "links": merged_links(doc.get("edges") or [], index), "findings": findings, "compare": bool(pairs), "moves": moves,
           "incomplete": doc.get("incomplete") or [], "seconds": doc.get("seconds") or {}}
    # Whether this walk itself stopped early: a line about the walk it is compared with casts no doubt on what is gone.
    if doc.get("unexplored") or doc.get("stopped") or any(not re.match("(base|seed): ", x) for x in out["incomplete"]):
        out["short"] = True
    if limits:
        out["limits"] = limits
    if note:
        out["movesNote"] = note
    for k in ("clock", "timezone", "stopped"):
        if doc.get(k):
            out[k] = doc[k]
    return out


# ------------------------------------------------------------------------------------------------------ pictures

def picture_paths(data):
    """Every picture the page names, the ones a reader looks at first in front: changed screens, then the first
    combination of each screen, then the rest."""
    first = data["combos"][:1]
    out = {}

    def take(rel, rank):
        if rel and rank < out.get(rel, 99):
            out[rel] = rank
    for n in data["nodes"]:
        changed = n["st"] not in (None, "same", "unknown")
        for c, rel in n["img"].items():
            take(rel, 0 if changed else 1 if c in first else 2)
        for c, rel in n["bimg"].items():
            take(rel, 0 if changed else 2)
        for d in (n.get("diff") or {}).values():
            if d.get("differs"):
                take(d.get("map"), 0)
    for f in data["findings"]:
        for k in ("before", "after", "diff"):
            take(f.get(k), 1)
    return [rel for rel, _ in sorted(out.items(), key=lambda kv: kv[1])]


def is_picture(root, rel):
    """Whether [rel] names a PNG inside the crawl's folder. A crawl.json may come from elsewhere (a CI artifact), and what it
    names is copied into a page others can read: never a file outside the folder, or one that is no picture."""
    if not isinstance(rel, str) or os.path.isabs(rel):
        return False
    home, path = os.path.realpath(root), os.path.realpath(os.path.join(root, rel))
    return path.startswith(home + os.sep) and png_size(path) is not None


def without_queries(data):
    """Cuts the query and fragment off every link in the page's data that is no text of the app, and the account's name off
    the paths of this computer in its findings: a link a walk starts on can hold a token, and a page made to be hosted is read by others (pr-evidence.py's strip_queries does the same)."""
    before = json.dumps(data)
    # A link the walk began on is known in full, in whatever form (myapp:login?token=...); others are told by their scheme.
    starts = {(x.get("path") or {}).get("start") for x in [*data["nodes"], *data["findings"]] if isinstance(x.get("path"), dict)}
    known = sorted((x for x in starts if isinstance(x, str) and re.search("[?#]", x)), key=len, reverse=True)

    def link(s, loose=True):
        """[loose]: a sentence, where myapp:x?y is a link too; in a step it may be a control's label."""
        if not isinstance(s, str):
            return s
        for x in known:
            s = s.replace(x, re.split("[?#]", x)[0])
        s = re.sub(r"(?<![\w/])/(?:Users|home)/[^/\s'\"]+", "~", s)
        return re.sub(r"([A-Za-z][A-Za-z0-9+.-]*:" + ("" if loose else "//") + r"[^\s?#]+)[?#][^\s`'\")]*", r"\1", s)

    def path(p):
        if not isinstance(p, dict):
            return p
        start = p.get("start")
        return {**p, "start": re.split(r"[?#]", start)[0] if isinstance(start, str) else start, "steps": [link(x, False) for x in p.get("steps") or []]}
    for n in data["nodes"]:
        n["path"] = path(n["path"])
        for k in ("why", "flaky", "unst"):
            if k in n:
                n[k] = link(n[k])
        for c in n["acts"]:
            if "n" in c:
                c["n"] = link(c["n"])
    pictures = {rel for rel in picture_paths(data) if not re.search(r"[?#\s]", rel)}
    for f in data["findings"]:
        f["path"], f["detail"] = path(f["path"]), link(f["detail"])
        for k in ("repro", "repro_cmds", "after"):  # after: a crash's last command, or a picture
            if k in f and (k != "after" or f[k] not in pictures):
                f[k] = [link(x, False) for x in f[k]] if isinstance(f[k], list) else link(f[k], False)
    data["incomplete"] = [link(x) for x in data["incomplete"]]
    if json.dumps(data) != before:
        data["cut"] = True


def small_pictures(root, rels, dest, launcher=None):
    """Makes DEST/t/N.jpg and DEST/m/N.jpg for the pictures [rels] of the crawl folder [root] with `apksim map-images`.
    Returns {rel: (N, width, height)} for those made; none when it cannot run (the page then uses the captures)."""
    launcher = launcher or os.path.join(ROOT, "apksim")
    jobs, sizes = [], {}
    for i, rel in enumerate(rels):
        src = os.path.join(root, rel)
        if os.path.isfile(src) and not re.search(r"[\t\r\n]", src + dest):
            jobs.append((rel, i, src))
    if not jobs:
        return {}
    text = "".join(f"{src}\t{os.path.join(dest, kind, f'{i}.jpg')}\t{w}\t{q}\n"
                   for _, i, src in jobs for kind, (w, q) in (("t", THUMB), ("m", MEDIUM)))
    try:
        p = subprocess.run([launcher, "map-images"], input=text, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=1800)
    except (OSError, subprocess.SubprocessError) as e:
        print(f"map: no small pictures ({e}): the page reads the captures themselves", file=sys.stderr)
        return {}
    for line in p.stdout.splitlines():
        f = line.split("\t")
        if f[0] == "ok" and len(f) == 4:
            sizes[f[1]] = (int(f[2]), int(f[3]))
    if p.returncode or not sizes:
        why = (p.stderr or p.stdout).strip().splitlines()
        print(f"map: no small pictures ({why[-1] if why else 'exit ' + str(p.returncode)}): the page reads the captures themselves", file=sys.stderr)
    out = {}
    for rel, i, _ in jobs:
        s = sizes.get(os.path.join(dest, "m", f"{i}.jpg"))
        if s and os.path.join(dest, "t", f"{i}.jpg") in sizes:
            out[rel] = (i, *s)
    return out


def data_uri(path, mime="image/jpeg"):
    with open(path, "rb") as f:
        return f"data:{mime};base64," + base64.b64encode(f.read()).decode()


def put(src, folder, ext):
    """Copies a picture into a site's folder, named by what is in it: a browser or CDN that kept an earlier map's
    pictures never shows one of them for another screen, and a picture two screens share is one file."""
    with open(src, "rb") as f:
        name = hashlib.sha256(f.read()).hexdigest()[:16] + ext
    os.makedirs(folder, exist_ok=True)
    if not os.path.isfile(os.path.join(folder, name)):
        shutil.copyfile(src, os.path.join(folder, name))
    return f"{os.path.basename(folder)}/{name}"


def write_page(path, data):
    with open(PAGE, encoding="utf-8") as f:
        page = f.read()
    # In a <script type="application/json">: nothing in it runs, and no text of the app can end the element.
    text = json.dumps(data, separators=(",", ":"), ensure_ascii=False).replace("<", "\\u003c").replace("\u2028", "\\u2028").replace("\u2029", "\\u2029")
    title = re.sub(r"[<>&]", " ", data["title"])
    font = data_uri(FONT, "font/woff2") if os.path.isfile(FONT) else "data:,"
    page = page.replace("__APPMAP_FONT__", font)
    # Only the page's own script and style run, whatever a screen's text or a crawl.json holds.
    digest = lambda tag: "'sha256-" + base64.b64encode(hashlib.sha256(
        re.search(rf"<{tag}>(.*?)</{tag}>", page, re.S).group(1).encode()).digest()).decode() + "'"
    csp = (f"default-src 'none'; script-src {digest('script')}; style-src {digest('style')}; font-src data:; "
           "img-src 'self' data: blob: file:; base-uri 'none'; form-action 'none'")
    for mark, value in (("__APPMAP_CSP__", csp), ("__APPMAP_TITLE__", title), ("__APPMAP_DATA__", text)):
        assert page.count(mark) == 1, f"appmap.html has {mark} {page.count(mark)} times"
        page = page.replace(mark, value)
    # Each writer needs its own sibling. Exclusive creation keeps the usual umask for pages served by another user.
    part = pathlib.Path(path).parent / f".appmap-{os.urandom(16).hex()}.part"
    f = open(part, "x", encoding="utf-8")
    try:
        with f:
            f.write(page)
        os.replace(part, path)
    except BaseException:
        part.unlink(missing_ok=True)
        raise


def build(root, doc, page, inline=None, assets=None, full=True, title=None, link=None, combos=None, launcher=None, shared=False):
    """Writes the page [page] for the crawl [doc] in the folder [root].
    [assets]: a folder beside the page that gets the pictures as files (a site). Else the medium pictures are put in the
    page, those a reader sees first, up to [inline] bytes (None: all of them), and the rest is read from [root], where
    the page must then stay. [full]: whether the page links the captures themselves, for a screen seen at full size.
    [shared]: the page is made to leave this machine ([without_queries])."""
    data = map_data(doc, combos)
    data["title"] = title or os.path.splitext(data["apk"])[0]
    data["made"] = datetime.date.today().isoformat()
    if link:
        data["link"] = link
    if shared:
        without_queries(data)
    named = [r for r in picture_paths(data) if not isinstance(r, str) or os.path.lexists(os.path.join(root, r))]
    rels = [r for r in named if is_picture(root, r)]
    if len(rels) < len(named):
        print(f"map: {len(named) - len(rels)} capture(s) left out: not a PNG inside {root}", file=sys.stderr)
    tmp = tempfile.mkdtemp(prefix="apksim-map-")
    try:
        got = small_pictures(root, rels, tmp, launcher)
        pics, spent = {}, 0
        here = os.path.dirname(os.path.abspath(page))
        for rel in rels:
            src = os.path.join(root, rel)
            p = {}
            small = got.get(rel)
            if small:
                i, w, h = small
                p.update(w=w, h=h, t=data_uri(os.path.join(tmp, "t", f"{i}.jpg")))
                medium = os.path.join(tmp, "m", f"{i}.jpg")
                size = os.path.getsize(medium)
                if assets:
                    p["m"] = put(medium, assets, ".jpg")
                elif inline is None or spent + size <= inline:
                    spent += size
                    p["m"] = data_uri(medium)
            else:
                s = png_size(src)
                if s:
                    p.update(w=s[0], h=s[1])
            if full:
                if assets:
                    p["f"] = put(src, assets, ".png")
                else:
                    p["f"] = os.path.relpath(src, here).replace(os.sep, "/")
            elif "m" not in p:
                p["m"] = put(src, assets, ".png") if assets else data_uri(src, "image/png")
            pics[rel] = p
        data["pics"] = pics
        write_page(page, data)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    return data


def write_report(out, doc, launcher=None):
    """crawl.py's report.html, beside the crawl.json and the captures it was made from."""
    return build(out, doc, os.path.join(out, "report.html"), inline=INLINE_BUDGET, launcher=launcher)


EMBED_HEAD = "/* <apksim-map "
EMBED = """/* <apksim-map src="https://example.com/map/"></apksim-map>: an app map (apksim, docs/app-map.md) in any page.
   Attributes: src (the map's folder or page; default: where this file is), view ("changes" or "all"), screen (an id),
   layout ("galaxy", "flow" or "sheet"), height (a CSS length, default 640px), theme ("light" or "dark"; default: the reader's). */
(() => {
  const home = new URL('.', document.currentScript.src).href;
  class ApksimMap extends HTMLElement {
    static observedAttributes = ['src', 'view', 'layout', 'screen', 'theme', 'height'];
    connectedCallback() { this.show(); }
    attributeChangedCallback(name) { if (this.isConnected) this.show(name !== 'height'); }
    show(asked) {
      const u = new URL(this.getAttribute('src') || home, document.baseURI);
      if (u.protocol === 'file:' && u.pathname.endsWith('/')) u.pathname += 'index.html';   // no server to find it
      const h = new URLSearchParams();
      for (const k of ['view', 'layout', 'screen', 'theme']) if (this.getAttribute(k)) h.set(k, this.getAttribute(k));
      h.set('embed', '1');
      u.hash = h;
      let f = this.firstElementChild;
      if (!f || f.tagName !== 'IFRAME') {
        f = document.createElement('iframe');
        f.title = 'App map';
        f.allow = 'fullscreen; clipboard-write';
        f.loading = 'lazy';
        this.replaceChildren(f);
      }
      this.style.display = 'block';
      f.style.cssText = 'display:block;width:100%;border:0;border-radius:inherit;height:' + (this.getAttribute('height') || '640px');
      if (asked || f.src !== u.href) f.src = u.href;   // asked again: the reader may have left that screen since
    }
  }
  if (!customElements.get('apksim-map')) customElements.define('apksim-map', ApksimMap);
})();
"""


def write_site(root, doc, site, **options):
    """A folder to put on any static host. Its pictures are written afresh; a folder that is not an earlier map's is refused."""
    mark = os.path.join(site, "embed.js")
    if os.path.isdir(site) and os.listdir(site):
        try:
            with open(mark, encoding="utf-8") as f:
                ours = f.read(len(EMBED_HEAD)) == EMBED_HEAD
        except (OSError, ValueError):
            ours = False
        if not ours:
            sys.exit(f"map: {site} is not empty and holds no map: name a new folder")
    pictures = os.path.join(site, "pictures")
    os.makedirs(site, exist_ok=True)
    with open(mark, "w") as f:      # first: a run cut short leaves a folder the next one knows
        f.write(EMBED)
    data = build(root, doc, os.path.join(site, "index.html"), assets=pictures, shared=True, **options)
    kept = {os.path.basename(p[k]) for p in data["pics"].values() for k in ("m", "f") if k in p}
    for name in os.listdir(pictures) if os.path.isdir(pictures) else []:
        if re.fullmatch(r"[0-9a-f]{16}\.(jpg|png)", name) and name not in kept:  # an earlier map's
            os.remove(os.path.join(pictures, name))
    # GitHub Pages runs Jekyll over a branch without this file.
    open(os.path.join(site, ".nojekyll"), "w").close()
    return data


# ---------------------------------------------------------------------------------------------------------- main

def summary(data):
    n = data["nodes"]
    if not data["compare"]:
        return f"{len(n)} screens"
    count = lambda st: sum(x["st"] == st for x in n)
    parts = [f"{count(st)} {st}" for st in ("changed", "new", "gone", "unstable") if count(st)]
    echo = sum("echo" in x for x in n)
    return f"{len(n)} screens: " + (", ".join(parts) or "no differences") + (f" ({echo} of the changed only repeat the screen behind them)" if echo else "")


def main():
    ap = argparse.ArgumentParser(prog="apksim map", description="A crawl's screens as one page for the browser (docs/app-map.md).")
    ap.add_argument("crawl", help="the folder crawl.py --out wrote (or its crawl.json)")
    where = ap.add_mutually_exclusive_group()
    where.add_argument("--site", metavar="DIR", help="write a folder to host: index.html, its pictures and embed.js")
    where.add_argument("--file", metavar="FILE.html", help="write one file with everything in it")
    ap.add_argument("--title", help="the page's name for the app (default: the APK's file name)")
    ap.add_argument("--link", metavar="URL", help="the pull request or commit the map is about")
    ap.add_argument("--combos", metavar="REGEX", help="only the captures whose combination matches (phone-light)")
    ap.add_argument("--no-full", action="store_true", help="leave the full-size captures out of --site")
    ap.add_argument("--no-open", action="store_true", help="do not open the page")
    a = ap.parse_args()
    path = os.path.join(a.crawl, "crawl.json") if os.path.isdir(a.crawl) else a.crawl
    try:
        with open(path) as f:
            doc = json.load(f)
    except (OSError, ValueError) as e:
        sys.exit(f"map: cannot read {path}: {e}")
    if not isinstance(doc, dict) or not isinstance(doc.get("screens"), list):
        sys.exit(f"map: {path} is not a crawl.json")
    if a.link and not re.match(r"https?://", a.link):
        sys.exit("map: --link takes an http or https address")
    combos = None
    if a.combos:
        try:
            combos = [c for c in doc.get("combos") or [] if re.search(a.combos, c)]
        except re.error as e:
            sys.exit(f"map: --combos: {e}")
        if not combos:
            sys.exit(f"map: no combination matches {a.combos!r}; the walk has: {', '.join(doc.get('combos') or []) or 'none'}")
    root = os.path.dirname(os.path.abspath(path))
    more = {"title": a.title, "link": a.link, "combos": combos}
    if a.site:
        page = os.path.join(a.site, "index.html")
        data = write_site(root, doc, a.site, full=not a.no_full, **more)
    elif a.file:
        page = a.file
        os.makedirs(os.path.dirname(os.path.abspath(page)), exist_ok=True)
        data = build(root, doc, page, full=False, shared=True, **more)
    else:
        page = os.path.join(root, "report.html")
        data = build(root, doc, page, inline=INLINE_BUDGET, **more)
    print(f"map: {summary(data)}\nmap: {os.path.abspath(page)}")
    if not a.no_open:
        webbrowser.open(pathlib.Path(os.path.abspath(page)).as_uri())


if __name__ == "__main__":
    main()
