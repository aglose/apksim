#!/usr/bin/env python3
"""The `ui` inspection commands answer what docs/ui-inspection.md says, on the test app's apksim://inspect screen.

Usage: ui-inspect-check.py PORT [--file REMOTE LOCAL] [--minified]

On a running test app (scripts/ci-smoke.sh starts one): the tree's shape (windows, views, Compose layout nodes, an
AndroidView's views back under their layout node), XML provenance through <include> and <merge>, ids that stay the same
across snapshots, `since` (unchanged, and no calls table twice), a tree fifty levels deep, the hit test over views and
Compose, `ui node` for both, the nodes a view publishes itself, `ui find` by test tag and by resource id, the join to `nodes tree ids`, composables' names and call sites after `ui names on` and `recreate`, recomposition
counts after taps, their reset, views' XML attributes, the launcher screen's lazy list after a fling, and what `tap-text` finds.
--file REMOTE LOCAL: the FILE form too, where REMOTE is the path as the instance sees it (in a container, /work/...)
and LOCAL the same file from here.
--minified: the instance runs the test app's R8 build (:app:assembleMinified), where Compose's classes have other
names: the tree must still come, with the Compose content read from accessibility and `unavailable` saying so, and
names and counts must answer that they are unavailable rather than fail.
"""
import argparse, json, re, socket, sys, tempfile, threading, time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ap = argparse.ArgumentParser()
ap.add_argument("port", type=int)
ap.add_argument("--file", nargs=2, metavar=("REMOTE", "LOCAL"))
ap.add_argument("--log", help="optional instance stderr log to assert free of Invalid ID / No package ID ff lines")
ap.add_argument("--minified", action="store_true")
ap.add_argument("--late", action="store_true", help="also what turns accessibility on for the rest of the process (--minified always does it: ci-smoke ends that instance)")
args = ap.parse_args()

sock = socket.create_connection(("127.0.0.1", args.port), timeout=120)
f = sock.makefile("rw", encoding="utf-8", newline="\n")
failures = []


def say(cmd):
    f.write(cmd + "\n")
    f.flush()
    return f.readline().rstrip("\n")


def ask(cmd):
    """A command whose answer is one JSON object."""
    reply = say(cmd)
    try:
        return json.loads(reply)
    except ValueError:
        print(f"ui-inspect-check: {cmd!r} did not answer JSON: {reply[:300]}", file=sys.stderr)
        sys.exit(1)


def check(ok, what):
    print(("ok   " if ok else "FAIL ") + what)
    if not ok:
        failures.append(what)


def walk(n, out=None, parent=None):
    out = [] if out is None else out
    n["_parent"] = parent
    out.append(n)
    for k in n.get("children", []):
        walk(k, out, n)
    return out


def tree(extra=""):
    t = ask("ui tree" + extra)
    nodes = []
    for w in t.get("windows", []):
        walk(w, nodes)
    return t, nodes


def by_res(nodes, name):
    return next((n for n in nodes if n.get("resId", "").endswith(":id/" + name)), None)


def by_tag(nodes, tag):
    return next((n for n in nodes if n.get("semantics", {}).get("testTag") == tag), None)


def by_text(nodes, prefix):
    return next((n for n in nodes if n["type"] == "compose" and str(n.get("semantics", {}).get("text", n.get("text", ""))).startswith(prefix)), None)


def center(n):
    l, t, r, b = n["bounds"]
    return (l + r) // 2, (t + b) // 2


def settle():
    say("settle 15000 100")


def named_tree():
    """The tree once every composable's name is read (a budgeted walk may take a few snapshots on a busy screen)."""
    for _ in range(50):
        t, nodes = tree()
        if not t["compose"].get("namesPending"):
            return t, nodes
        time.sleep(0.05)
    return t, nodes


def minified():
    t, nodes = tree()
    hosts = [n for n in nodes if "compose" in n]
    check(bool(hosts) and all(h["compose"]["source"] == "accessibility" for h in hosts),
          f"a minified build's Compose content is read from accessibility ({[h['compose']['source'] for h in hosts]})")
    check(any("Compose" in u for u in t.get("unavailable", [])), f"`unavailable` says what is missing ({t.get('unavailable')})")
    check(by_res(nodes, "inspect_title") is not None and by_res(nodes, "inspect_title").get("layout") == "inspect_header",
          "views and their layout resource are as in any build")
    count = by_text(nodes, "Count 0")
    check(count is not None and count["id"].startswith("c") and len(count["bounds"]) == 4, f"the counter is a Compose node from accessibility ({count and count['id']})")
    if count is None:
        return
    x, y = center(count)
    hit = ask(f"ui at {x} {y}")
    check(hit.get("id") == count["id"], f"the hit test finds it ({hit.get('id')})")
    names = ask("ui names on")
    check(names.get("names") == "unavailable" and "note" in names, f"`ui names on` answers unavailable, with why ({names})")
    counts = ask("ui recompositions on")
    check(counts.get("recompositions") == "unavailable", f"`ui recompositions on` answers unavailable ({counts})")
    detail = ask(f"ui node {count['id']}")
    check(detail.get("id") == count["id"] and "note" in detail, f"`ui node` of such a node says what it can ({str(detail)[:160]})")
    say(f"tap {x} {y}")
    settle()
    t2, nodes2 = tree()
    again = by_text(nodes2, "Count 1")
    check(again is not None and again["id"] == count["id"], "the app still runs and the node keeps its id after a tap")
    check(say("ping") == "pong", "the instance answers")


def lazy_list():
    """Layout nodes a lazy list keeps for reuse must not end the reading of layout nodes (their coordinates throw)."""
    say("restart")
    settle()
    say("swipe 411 1300 411 400 120")
    seen, bad = 0, []
    for _ in range(12):  # during the fling and after it
        t, nodes = tree()
        hosts = [n for n in nodes if "compose" in n]
        seen += len(hosts)
        bad += [n["compose"] for n in hosts if n["compose"]["source"] != "layout"] + [u for u in t.get("unavailable", []) if "failed" in u]
        time.sleep(0.1)
    settle()
    t, nodes = tree()
    bad += [n["compose"].get("note") for n in nodes if "compose" in n and n["compose"]["source"] != "layout"]
    check(seen > 0 and not bad, f"a flung lazy list is still read as layout nodes ({str(bad)[:200]})")


def own_nodes():
    """The nodes a view publishes itself, not Compose's: in the tree under `nodes tree ids`' ids, found by `ui at`."""
    say("open apksim://cyclic-nodes")
    settle()
    _, nodes = tree()
    own = [n for n in nodes if n["type"] == "virtual"]
    host = own[0]["id"].split(":")[0] if own else "none"
    check(sorted(n["semantics"].get("text") for n in own) == ["cyclic: node 1", "cyclic: node 2", "cyclic: node 3"]
          and sorted(n["id"] for n in own) == [f"{host}:{i}" for i in (1, 2, 3)] and any(n["id"] == host for n in nodes),
          f"a view's own nodes are in the tree, once each though listed often ({[n['id'] for n in own]})")
    check(own and all(n["id"] in say("nodes tree ids") for n in own), "under the ids `nodes tree ids` gives them")
    check(own and ask("ui node " + own[0]["id"]).get("semantics") == own[0]["semantics"], "`ui node` has what the tree has of one")
    # Ids from `nodes tree ids`, with no `ui tree` of this screen yet; one of the two numbers is negative.
    say("open apksim://own-nodes")
    settle()
    bars = {r[5]: r[8] for r in (r.split("\t") for r in say("nodes tree ids").split("\x1e")) if len(r) > 8 and r[5].startswith("bar ")}
    check(len(bars) == 2 and bars["bar 2"].endswith(":-2"), f"a chart's bars are in `nodes tree ids` ({bars})")
    said = {text: say("ui node " + key) for text, key in bars.items()}
    check(len(said) == 2 and all(s.startswith("{") and json.loads(s)["semantics"]["text"] == text for text, s in said.items()),
          f"`ui node` finds them with no `ui tree` before it ({said})")
    tree()
    say("back")
    settle()
    gone = say(f"ui node {bars.get('bar 1')}")
    check(gone.startswith("error: no node"), f"and says they are gone with their screen ({gone[:120]})")


def charts_without_bars():
    """A view with its own nodes that has none to give, or throws, holds up or breaks a query no more than it must."""
    say("open apksim://own-nodes?bars=none")
    settle()
    say("nodes")  # waits up to 3 s for its first
    say("recreate")
    settle()
    start = time.monotonic()
    say("nodes")
    took = time.monotonic() - start
    check(took < 2, f"an empty chart that was waited for once is not waited for again after `recreate` ({took:.1f} s)")
    say("back")
    say("open apksim://own-nodes?bars=broken")
    settle()
    reply = say("nodes")
    check(reply.startswith("error:") and "a chart with broken nodes" in reply, f"a view that throws as its nodes are read is an error line ({reply[:160]})")
    t = say("ui tree")
    check(t.startswith("{") and "a chart with broken nodes" in t, f"and a note in `ui tree` ({t[:160]})")
    check(say("ping") == "pong", "the app lives on")
    say("back")
    settle()


def empty_beside():
    """An empty chart that is made again before it could be waited for, or has one of its class with bars beside it: 3 s all the same."""
    for bars, what in (("churn", "made again every 200 ms"), ("mixed", "beside a full one of its class")):
        say("open apksim://own-nodes?bars=" + bars)
        time.sleep(1)  # on the screen; `settle` would wait for the charts being made
        other = socket.create_connection(("127.0.0.1", args.port), timeout=12)
        g = other.makefile("rw", encoding="utf-8", newline="\n")
        start = time.monotonic()
        g.write("nodes\n")
        g.flush()
        try:
            g.readline()
            took = f"{time.monotonic() - start:.1f} s"
        except OSError:
            took = None
        check(took is not None, f"an empty chart {what} does not hold a query for good ({took})")
        if took is None:
            sys.exit(1)  # nothing after it is answered either
        other.close()
        say("back")
        settle()


def renamed_bar():
    """A node renamed with an event and no frame, while `screenreader on` keeps accessibility on: neither tree is an old one."""
    say("screenreader on")
    say("open apksim://own-nodes?bars=renamed")
    settle()
    say("tap 400 900")
    time.sleep(0.2)  # the bar is renamed 2 s after the click
    before, fast = say("ui tree"), say("ui-tree fast")
    check("bar 1" in before and "bar 1" in fast, "a bar has its first name")
    time.sleep(2.5)
    after = say(f"ui tree since={json.loads(before)['rev']}")
    check("bar one" in after, f"`ui tree since` has the new one ({after[:80]})")
    check("bar one" in say("ui-tree fast"), "`ui-tree fast` too")
    say("back")
    say("screenreader off")
    settle()


def live_regions():
    """Live regions whose events have no text: a provider's node (as Compose's are), a view and a layout around one. Each
    is announced once for each change of what it says, and not behind a sheet that hides it from accessibility."""
    say("screenreader on")
    say("open apksim://own-nodes?bars=live")
    settle()
    say("screenreader log clear")

    def tap():
        say("tap 400 900")
        time.sleep(0.5)
        return say("screenreader log")

    said = ("bar one", "Saved", "Copied")
    log = tap()
    for text, what in zip(said, ("a node", "a TextView", "a layout")):
        check(log.count(f'live "{text}"') == 1, f"{what} that is a live region is announced, once ({log[:200]})")
    check("bar two" not in log, "a node that is none is not")
    check("Done behind" not in log, f"nor a region behind a sheet ({log[:200]})")
    log = tap()
    check(all(log.count(f'live "{t}"') == 1 for t in said), f"a change that leaves the text as it was is not announced ({log[:300]})")
    tap()
    log = tap()
    check(all(log.count(f'live "{t}"') == 2 for t in said) and log.count('live "Saving"') == 1,
          f"a text that changes away and back is announced both times ({log[:400]})")
    say("back")
    say("screenreader off")
    settle()


def reader():
    """`screenreader` on a Compose screen: a button is one stop with its text and role, headings are gone through by
    themselves, and a long click, an action the app named and a scroll go to the app as accessibility actions."""
    say("open apksim://reader")
    settle()
    say("screenreader on")
    stops = ask("screenreader traversal json")
    says = [s["says"] for s in stops["stops"]]
    check(stops["focus"] == -1 and says[:2] == ["Inbox, heading", "Refresh, button, double tap to activate"],
          f"a Compose button is one stop, read with its text and role ({says[:4]})")
    check(any(s.startswith("Saving, button") for s in says), f"a button with a progress bar in it is still a button ({says})")
    check(any(s.startswith("bob") and "User" in s and "Taken" in s for s in says), "a filled field is read with its label and supporting text")
    letter = next((i for i, s in enumerate(stops["stops"]) if s["label"] == "Letter"), None)
    check(letter is not None and stops["stops"][letter].get("actions") == ["Move  to archive "], "a stop lists the actions that the app named, and not what it calls a click")
    check(any(s.startswith("0x") and "Code" in s and "error: " in s for s in says), f"a field's error is read, with no supporting text for it ({says})")
    if letter is None:
        return
    check('"Inbox, heading"' in say("screenreader next heading") and '"Older, heading, ' in say("screenreader next heading"), "`next heading` goes from heading to heading, one in a clickable row too")
    check("no next heading" in say("screenreader next heading") and '"Inbox, heading"' in say("screenreader previous heading"), "it says when there is none, and `previous heading` goes back")
    for command, did in (("activate", "opened"), ("longclick", "selected"), ("action  move to archive", "archived")):
        say(f"screenreader focus {letter}")
        answer = say("screenreader " + command)
        settle()
        check(answer.startswith("ok") and ask(f"ui find text=Did: {did}")["count"] == 1, f"`screenreader {command}` reaches the app ({answer[:120]})")
    check("has no action Burn (it has Move  to archive )" in say("screenreader action Burn"), "an action that is not there is an error with those that are")
    check("Move  to archive  on Letter" in say("screenreader log"), "the log has which action it was")
    check("no element 999" in say("screenreader focus 999"), "so is a stop past the last")
    row = next(i for i, s in enumerate(stops["stops"]) if s["label"] == "Old 0")
    say(f"screenreader focus {row}")
    check("scroll further backward" in say("screenreader scroll backward"), "a list at its top does not scroll backward")
    check(say("screenreader scroll forward") == "ok", "and scrolls forward")
    settle()
    check(ask("ui find text=Old 0")["count"] == 0 and ask("ui find text=New 0")["count"] == 1, "the list that the focus is in, to its next page, and not the one before")
    card = next((i for i, s in enumerate(ask("screenreader traversal json")["stops"]) if s["label"].startswith("Card ")), None)
    check(card is not None, "the list has come to a row of cards")
    say(f"screenreader focus {card}")
    check(say("screenreader scroll backward") == "ok", "from a card of a row that is at its start, backward scrolls the list around it")
    settle()
    check(ask("ui find text=Old 0")["count"] == 1, "which is at its top again")
    say("screenreader off")
    say("back")
    settle()


def late_chart():
    """`wait until` for a node of a view that comes only after it is asked, and keeps its nodes to itself until accessibility is on."""
    say("open apksim://own-nodes?bars=late")
    answer = say("wait until text=bar 1 timeout=4000")
    check(answer.startswith("ok"), f"wait until sees a screen that builds its tree only once asked, shown after the wait began ({answer[:160]})")
    say("back")
    settle()


def taps_by_name():
    """tap-text: the whole text or description first, wherever it is, then a line of one, then a hint (apksim://labels)."""
    say("open apksim://labels")
    settle()
    for name, reached in (("Settings", "button Settings"), ("send", "tab Send"), ("Tab 1 of 3", "tab Receive"),
                          ("Search notes or merchants", "field Search")):
        answer = say("tap-text " + name)
        settle()
        said = re.findall(r'text="tapped: ([^"]*)"', say("nodes"))
        check(answer.startswith("tapped ") and said == [reached], f"tap-text {name} reaches the {reached} ({answer}; {said})")
    for part in ("Tab 1", "Search notes", "Sen"):
        check(say("tap-text " + part) == "not found: " + part, f"tap-text {part}: a part of a line or of a hint is not found")


def log_lines():
    if not args.log:
        return []
    with open(args.log, encoding="utf-8", errors="replace") as fh:
        return fh.read().splitlines()


def log_errors(lines):
    return [line.strip() for line in lines if "Invalid ID 0x" in line or "No package ID ff" in line]


def dynamic_spinner():
    """An indeterminate ProgressBar with a non-resource view id must not resolve its id as a resource during settle."""
    say("open apksim://inspect?cells=1&dynamicSpinner=1")
    check(say("wait until desc=Dynamic spinner timeout=10000").startswith("ok"), "the dynamic-id spinner appears")
    mark = len(log_lines())
    reply = say("settle 600 100")
    check("a spinning ProgressBar at " in reply, f"a spinner with a dynamic id reports no resource id name ({reply[:160]})")
    if args.log:
        added = log_errors(log_lines()[mark:])
        check(not added, f"settling a dynamic-id spinner logs no resource lookup errors ({added[:5]})")
    say("back")
    settle()


def file_exports(remote, local):
    # Both paths name the same mounted folder in CI. Keep the collision fixtures in a new directory.
    with tempfile.TemporaryDirectory(dir=Path(local).parent) as tmp:
        root = Path(tmp)
        out = Path(remote).parent / root.name
        part = root / "tree.part"
        part.write_bytes(b"unrelated")
        (root / "tree").write_bytes(b"old")
        reply = ask(f"ui tree {out}/tree")
        body = (root / "tree").read_bytes()
        check(reply["bytes"] == len(body) and json.loads(body)["rev"] == reply["rev"]
              and part.is_file() and part.read_bytes() == b"unrelated", "replacement preserves a .part sibling")

        blocked = root / "blocked"
        blocked.mkdir()
        (blocked / "keep").write_bytes(b"keep")
        link = root / "blocked.part"
        link.symlink_to("blocked/keep")
        before = set(root.iterdir())
        check(say(f"ui tree {out}/blocked").startswith("error:") and set(root.iterdir()) == before
              and link.is_symlink() and (blocked / "keep").read_bytes() == b"keep",
              "a failed replacement leaves the directory, linked sibling and its target alone, with no temporary file")

        # Each control connection can export the same snapshot at the same time.
        shared = root / "shared.part"
        shared.symlink_to("blocked/keep")
        before = set(root.iterdir())
        start = threading.Barrier(4, timeout=10)

        def export():
            with socket.create_connection(("127.0.0.1", args.port), timeout=15) as client, client.makefile("rb") as reader:
                start.wait()
                client.sendall(f"ui tree {out}/shared\n".encode())
                return reader.readline()

        with ThreadPoolExecutor(max_workers=4) as pool:
            replies = [pool.submit(export) for _ in range(4)]
            results = [job.result() for job in replies]
        body = (root / "shared").read_bytes()
        tree = json.loads(body)
        expected = {"rev": tree["rev"], "nodes": tree["nodes"], "bytes": len(body), "file": str(out / "shared")}
        check(all(r.startswith(b"{") for r in results) and expected in [json.loads(r) for r in results]
              and set(root.iterdir()) == before | {root / "shared"}
              and shared.is_symlink() and (blocked / "keep").read_bytes() == b"keep",
              "concurrent exports all succeed and leave one complete tree")


def clipped_scroll():
    """Clipped scrolled-away views inside a clipChildren=false parent: never inverted bounds, marked offscreen."""
    say("open apksim://inspect?scrollClip=1")
    settle()
    raw_nodes = say("nodes")
    inverted_nodes = [m.group(0) for m in re.finditer(r"\[(-?\d+),(-?\d+),(-?\d+),(-?\d+)\][^;]*;", raw_nodes)
                      if int(m.group(1)) > int(m.group(3)) or int(m.group(2)) > int(m.group(4))]
    check(not inverted_nodes, f"`nodes` never outputs inverted bounds ({inverted_nodes[:3]})")
    tree_rows = [r.split("\t") for r in say("nodes tree").split("\x1e") if r.strip()]
    inverted_tree = [r for r in tree_rows if len(r) >= 5 and (lambda b: b[0] > b[2] or b[1] > b[3])([int(x) for x in r[4].split(",")])]
    check(not inverted_tree, f"`nodes tree` never outputs inverted bounds ({inverted_tree[:3]})")

    for label in ("Top clipped row", "Bottom clipped row", "Left clipped col", "Right clipped col"):
        found = ask(f"ui find text={label}")
        vis = ask(f"ui find text={label} visible=true")
        row = [r for r in tree_rows if len(r) > 5 and r[5] == label]
        check(found["count"] == 1 and found["nodes"][0]["bounds"] == [0, 0, 0, 0] and found["nodes"][0].get("offscreen") is True
              and vis["count"] == 0 and len(row) == 1 and "v" not in row[0][3] and row[0][4] == "0,0,0,0",
              f"clipped view {label!r} collapses to [0,0,0,0] offscreen (found={found}, vis={vis}, row={row})")

    exact_edge = ask("ui find text=Exact edge clipped row")
    exact_edge_vis = ask("ui find text=Exact edge clipped row visible=true")
    edge_b = exact_edge["nodes"][0]["bounds"] if exact_edge["nodes"] else [0, 0, 0, 1]
    check(exact_edge["count"] == 1 and edge_b[0] <= edge_b[2] and edge_b[1] == edge_b[3]
          and exact_edge["nodes"][0].get("offscreen") is True and exact_edge_vis["count"] == 0,
          f"exact-edge clipped view keeps non-inverted empty bounds and is offscreen ({exact_edge}, {exact_edge_vis})")

    off_display = ask("ui find text=Off display node")
    off_display_vis = ask("ui find text=Off display node visible=true")
    check(off_display["count"] == 1 and off_display["nodes"][0].get("offscreen") is True and off_display_vis["count"] == 0,
          f"virtual node wholly outside the display is offscreen ({off_display}, {off_display_vis})")

    compose_off = ask("ui find text=Offscreen compose row")
    compose_vis = ask("ui find text=Offscreen compose row visible=true")
    check(compose_off["count"] == 1 and compose_off["nodes"][0].get("offscreen") is True and compose_vis["count"] == 0,
          f"virtual Compose node inside clipped-out host is offscreen ({compose_off}, {compose_vis})")

    overflow_vis = ask("ui find text=Overflowing compose row visible=true")
    overflow_b = overflow_vis["nodes"][0]["bounds"] if overflow_vis["nodes"] else [0, 0, 0, 0]
    check(overflow_vis["count"] == 1 and overflow_b[0] < overflow_b[2] and overflow_b[1] < overflow_b[3]
          and not overflow_vis["nodes"][0].get("offscreen"),
          f"Compose content drawn outside a clipChildren=false zero-height wrapper stays on screen ({overflow_vis})")

    for label in ("Visible row", "Visible col"):
        vis = ask(f"ui find text={label} visible=true")
        b = vis["nodes"][0]["bounds"] if vis["nodes"] else [0, 0, 0, 0]
        check(vis["count"] == 1 and b[0] < b[2] and b[1] < b[3] and not vis["nodes"][0].get("offscreen"),
              f"visible item {label!r} stays on screen with positive bounds ({vis})")

    audit = say("a11y")
    check("Top clipped row" not in audit and "Exact edge clipped row" not in audit
          and "Bottom clipped row" not in audit and "Left clipped col" not in audit
          and "Right clipped col" not in audit and "Off display node" not in audit
          and "x-" not in audit, f"`a11y` skips clipped-out views and reports no negative touch target ({audit})")
    check(say("tap-text Top clipped row").startswith("not found:"), "`tap-text` does not tap a clipped-out offscreen view")
    check(say("tap-text Exact edge clipped row").startswith("not found:"), "`tap-text` does not tap an exact-edge empty view")
    check(say("tap-text Offscreen compose row").startswith("not found:"), "`tap-text` does not tap an offscreen Compose node")
    check(say("tap-text Off display node").startswith("not found:"), "`tap-text` does not tap a node outside the display")
    check(say("tap-text Overflowing compose row").startswith("tapped "), "`tap-text` taps Compose content overflowing a clipChildren=false zero-height wrapper")

    for label in ("Scaled clip inside", "Rotated clip inside"):
        vis = ask(f"ui find text={label} visible=true")
        check(vis["count"] == 1 and not vis["nodes"][0].get("offscreen"),
              f"transformed explicit clipBounds keeps {label!r} on screen ({vis})")
    for label in ("Scaled clip outside", "Rotated clip outside"):
        found = ask(f"ui find text={label}")
        vis = ask(f"ui find text={label} visible=true")
        check(found["count"] == 1 and found["nodes"][0].get("offscreen") is True and vis["count"] == 0,
              f"transformed explicit clipBounds marks {label!r} offscreen ({found}, {vis})")

    # Autofill prefers on-screen matches (skipping clipped duplicates ahead of the visible form) and falls back to an
    # off-screen direct match when the only field or submit button is scrolled below the fold.
    def fill_login():
        state = say("autofill fill Username=tester&Password=apksim-test&submit=Sign+in")
        deadline = time.monotonic() + 12
        while state in ("waiting", "filling") and time.monotonic() < deadline:
            time.sleep(0.1)
            state = say("autofill")
        settle()
        return state, say("nodes")

    say("open apksim://login?clipped=1")
    settle()
    state, after_login = fill_login()
    check(state.startswith("done: filled Username, Password; pressed Sign in")
          and "Signed in as tester" in after_login and "Clicked clipped Sign in" not in after_login,
          f"`autofill fill` prefers on-screen matches over clipped duplicates ({state!r}, {after_login[:200]})")

    say("open apksim://login?belowFold=1")
    settle()
    fields_all = ask("ui find field=true")
    fields_vis = ask("ui find field=true visible=true")
    pw_node = next((n for n in fields_all["nodes"] if n.get("hint") == "Password"), None)
    btn_all = ask("ui find text=Sign in")
    btn_vis = ask("ui find text=Sign in visible=true")
    check(pw_node is not None and pw_node.get("offscreen") is True
          and all(n.get("hint") != "Password" for n in fields_vis["nodes"])
          and btn_all["count"] == 1 and btn_all["nodes"][0].get("offscreen") is True and btn_vis["count"] == 0,
          f"below-fold login controls start offscreen (fields={fields_all}/{fields_vis}, button={btn_all}/{btn_vis})")
    state, after_below = fill_login()
    check(state.startswith("done: filled Username, Password; pressed Sign in")
          and "Signed in as tester" in after_below,
          f"`autofill fill` falls back to off-screen direct matches below the fold ({state!r}, {after_below[:200]})")


def main():
    say("restart apksim://inspect?cells=8&depth=40")
    settle()
    status = ask("ui")
    check("rev" in status and "captures" in status, f"`ui` answers its state ({str(status)[:120]})")
    if args.minified:
        minified()
        late_chart()
        return
    check(status["names"] == "off" and status["recompositions"] == "off", "names and recomposition counts are off until asked for")

    inspect_mark = len(log_lines())
    t, nodes = tree()
    check(all(k in t for k in ("rev", "frame", "display", "activity", "nodes", "compose", "windows")), "the tree's top-level keys")
    check(t["activity"].endswith(".InspectActivity") and t["nodes"] == len(nodes), f"activity and node count ({t['activity']}, {t['nodes']} vs {len(nodes)})")
    ids = [n["id"] for n in nodes]
    check(len(set(ids)) == len(ids), "every id is given once")
    check(all(len(n["bounds"]) == 4 for n in nodes), "every node has screen bounds")
    top = t["windows"][-1]
    check(top["type"] == "window" and top.get("state") == "resumed" and top["children"][0]["id"] == "v" + top["id"][1:],
          "the top window is the resumed activity's, numbered as its root view")
    title, included, merged = by_res(nodes, "inspect_title"), by_res(nodes, "inspect_included_text"), by_res(nodes, "inspect_merged_text")
    check(title and title.get("layout") == "inspect_header" and title.get("text") == "Inspect header", "a view names the layout it was inflated from")
    check(included and included.get("layout") == "inspect_included", "a view from an <include> names the included layout")
    check(merged and merged.get("layout") == "inspect_merged", "a view from a <merge> names the merged layout")
    runtime_tag = next((n for n in nodes if n.get("text") == "Runtime tag"), None)
    generated = next((n for n in nodes if n.get("text") == "Generated id"), None)
    check(runtime_tag is not None and runtime_tag.get("resId") == "0x5b4"
          and generated is not None and str(generated.get("resId", "")).startswith("0x"),
          f"views with dynamic non-resource ids keep hex ids in `ui tree` ({runtime_tag and runtime_tag.get('resId')}, {generated and generated.get('resId')})")
    nodes_parts = [p.strip() for p in say("nodes").split(";")]
    title_node = next((p for p in nodes_parts if 'text="Inspect header"' in p), "")
    tag_node = next((p for p in nodes_parts if 'text="Runtime tag"' in p), "")
    gen_node = next((p for p in nodes_parts if 'text="Generated id"' in p), "")
    check('id="dev.apksim.composeapp:id/inspect_title"' in title_node
          and bool(tag_node) and 'id="' not in tag_node and bool(gen_node) and 'id="' not in gen_node,
          f"`nodes` keeps real resource ids and omits dynamic ones ({title_node[:80]} | {tag_node[:60]} | {gen_node[:60]})")
    vt = say("viewtree")
    check("#inspect_title" in vt and "#content" in vt and "#0x5b4" in vt,
          "`viewtree` keeps real resource names and prints dynamic ids in hex")
    if runtime_tag is not None:
        tag_detail = ask(f"ui node {runtime_tag['id']}")
        check(tag_detail.get("resId") == "0x5b4", f"`ui node` handles a view with a dynamic id ({tag_detail.get('resId')})")
    if args.log:
        added = log_errors(log_lines()[inspect_mark:])
        check(not added, f"`ui tree`, `nodes`, `viewtree` and `ui node` log no resource lookup errors ({added[:5]})")
    holder = next((n for n in nodes if n.get("interop")), None)
    check(holder is not None and holder["type"] == "view" and holder["_parent"]["type"] == "compose"
          and by_res(walk(holder, []), "inspect_title") is not None, "an AndroidView's views continue under their layout node")
    host = next((n for n in nodes if "compose" in n), None)
    check(host is not None and host["compose"]["source"] == "layout", "the Compose host says its content is the layout node tree")
    count = by_tag(nodes, "inspect_count")
    check(count is not None and count["semantics"].get("text") == "Count 0" and count["semantics"].get("clickable") is True
          and "ClickableElement" in count.get("modifiers", []), f"a layout node has its modifiers and semantics ({count and count.get('semantics')})")
    check("name" not in count and "calls" not in host["compose"], "no names or calls while names are off")
    deep, levels = by_tag(nodes, "inspect_deep"), 0
    while deep is not None:
        deep, levels = deep["_parent"], levels + 1
    check(levels > 48, f"a tree some fifty levels deep is still JSON, with its deepest node in place ({levels} levels)")

    # This screen has testTagsAsResourceId off: the tag comes as accessibility extra data, with no resource id.
    tagged = ask("ui find testTag=inspect_count clickable=true")["nodes"]
    check(len(tagged) == 1 and tagged[0]["id"] == count.get("a11y") and tagged[0].get("testTag") == "inspect_count"
          and "resId" not in tagged[0] and tagged[0]["actions"] == ["click"], f"ui find: a Compose node by its test tag ({tagged})")
    titled = ask("ui find resId=inspect_title text=inspect HEADER")["nodes"]
    check(len(titled) == 1 and titled[0]["id"] == title.get("a11y") and titled[0]["role"] == "TextView"
          and titled[0].get("text") == "Inspect header", f"ui find: a view by its resource id ({titled})")
    cells = ask("ui find text=c limit=2")
    check(cells["count"] == 8 and len(cells["nodes"]) == 2, f"ui find: count is every match, limit cuts the list ({cells['count']})")
    check(say("ui find colour=red").startswith("error: unknown key"), "ui find: an unknown key is an error")

    still = ask(f"ui tree since={t['rev']}")
    check(still == {"rev": t["rev"], "unchanged": True}, f"`since` on a still screen answers unchanged ({str(still)[:80]})")
    check(ask("ui rev") == {"rev": t["rev"]}, "`ui rev` is the tree's revision")

    x, y = center(count)
    hit = ask(f"ui at {x} {y}")
    check(hit.get("id") == count["id"] and hit["path"][0] == top["id"] and hit["path"][-1] == count["id"] and hit["node"]["id"] == count["id"],
          f"the hit test finds the Compose node and its path ({hit.get('id')})")
    hx, hy = center(included)
    check(ask(f"ui at {hx} {hy}").get("id") == included["id"], "the hit test finds a view inside an AndroidView")
    check(ask("ui at 5000 5000").get("id") is None, "a point off the screen hits nothing")

    joined = [r.split("\t") for r in say("nodes tree ids").split("\x1e")]
    check(any(len(r) > 8 and r[8] == count.get("a11y") and r[5] == "Count 0" for r in joined), f"`nodes tree ids` has the node's accessibility id ({count.get('a11y')})")
    check(any(len(r) > 8 and r[8] == included.get("a11y") for r in joined), "and a view's")

    say(f"tap {x} {y}")
    settle()
    t2, nodes2 = tree(f" since={t['rev']}")
    count2 = by_tag(nodes2, "inspect_count")
    check(t2["rev"] > t["rev"] and count2 is not None and count2["id"] == count["id"] and count2["semantics"]["text"] == "Count 1",
          "after a tap the revision moved and the node has the same id and its new text")
    check(by_res(nodes2, "inspect_title")["id"] == title["id"], "a view keeps its id too")

    d = ask(f"ui node {count['id']}")
    tag = next((m for m in d.get("modifiers", []) if m.get("inspectorName") == "testTag"), None)
    check(tag is not None and tag.get("values", {}).get("tag") == "inspect_count" and len(tag["bounds"]) == 4, "`ui node` gives a modifier's values and box")
    check("TestTag" in d.get("semanticsProperties", {}) and "callsNote" in d, "and every semantics property; calls say they are off")
    v = ask(f"ui node {title['id']}")
    check(v.get("layout", "").endswith(":layout/inspect_header") and v.get("text", {}).get("sizeSp") == 14
          and v.get("layoutParams", {}).get("margins") == [0, 0, 0, 4] and "padding" in v and "background" in v,
          f"`ui node` of a view: layout, text attributes, layout params ({str(v.get('layoutParams'))[:100]})")
    check(say("ui node c99999999").startswith("error:") and say("ui node x1").startswith("error:"), "an unknown id is an error line")

    if args.file:
        reply = ask("ui tree " + args.file[0])
        with open(args.file[1], encoding="utf-8") as fh:
            body = fh.read()
        check(reply.get("file") == args.file[0] and reply.get("bytes") == len(body.encode()) and json.loads(body)["rev"] == reply["rev"],
              "the FILE form writes the same tree and answers its size")
        file_exports(*args.file)

    # Names and call sites: on, then the screen composed again.
    on = ask("ui names on")
    check(on.get("names") == "on", f"`ui names on` ({on})")
    say("recreate")
    settle()
    t3, nodes3 = named_tree()
    host3 = next(n for n in nodes3 if "compose" in n)
    calls = host3["compose"].get("calls", {})
    count3 = by_tag(nodes3, "inspect_count")
    check(count3 is not None and count3.get("src", "").startswith("InspectActivity.kt:") and count3.get("call") in calls,
          f"a layout node has its composable's name and call site ({count3 and count3.get('name')} {count3 and count3.get('src')})")
    chain, c = [], count3 and count3.get("call")
    while c in calls and len(chain) < 200:
        chain.append(calls[c].get("name"))
        c = calls[c].get("parent")
    check("Counter" in chain and "InspectScreen" in chain, f"its calls lead up through Counter to InspectScreen ({[n for n in chain if n][:8]})")
    counter = next((k for k, v in calls.items() if v.get("name") == "Counter"), None)
    check(counter is not None and calls[counter].get("pkg") == "dev.apksim.composeapp" and calls[counter].get("file") == "InspectActivity.kt"
          and calls[counter].get("line", 0) > 0, f"a call has its file, line and package ({counter and calls[counter]})")
    named = [n for n in nodes3 if n["type"] == "compose"]
    check(sum(1 for n in named if "name" in n) >= len(named) - 1, "every layout node but the root is named")
    later = ask(f"ui tree since={t3['rev']}")
    check(later.get("unchanged") is True, "a still screen with names on is unchanged too")

    # Recomposition counts.
    check(ask("ui recompositions on").get("recompositions") == "on", "`ui recompositions on`")
    x, y = center(count3)
    for _ in range(2):
        say(f"tap {x} {y}")
        settle()
    t4, nodes4 = named_tree()
    host4 = next(n for n in nodes4 if "compose" in n)
    counts = host4["compose"].get("counts", {})
    check(counts.get(counter, [0, 0])[0] == 2, f"two taps are two compositions of Counter ({counts.get(counter)})")
    check(by_tag(nodes4, "inspect_count")["id"] == count3["id"], "and the node kept its id")
    cell = next((k for k, v in host4["compose"].get("calls", calls).items() if v.get("name") == "Cell"), None)
    check(cell is None or cell not in counts, "a composable that did not run again has no count")
    d = ask(f"ui node {count3['id']}")
    mine = next((c for c in d.get("calls", []) if c.get("name") == "Counter"), {})
    check(mine.get("compositions") == 2 and "skips" in mine, f"`ui node` has the counts on the calls around the node ({mine})")
    check(any(p.get("name") == "text" and p.get("value") == "Count 2" for p in d.get("parameters", [])),
          f"and the composable's parameters ({d.get('parametersOf')}: {[p.get('name') for p in d.get('parameters', [])][:4]})")
    check(ask("ui recompositions reset").get("recompositions") == "on", "`ui recompositions reset`")
    t5, nodes5 = tree()
    check(not next(n for n in nodes5 if "compose" in n)["compose"].get("counts"), "after a reset no call has a count")
    check(ask("ui recompositions off").get("recompositions") == "off", "`ui recompositions off`")

    # XML attributes: recorded for views inflated after the switch.
    check(ask("ui attributes on").get("attributes") == "on", "`ui attributes on`")
    say("recreate")
    settle()
    _, nodes6 = tree()
    v = ask(f"ui node {by_res(nodes6, 'inspect_title')['id']}")
    attrs = v.get("attributes", {})
    check(attrs.get("text") == "Inspect header" and attrs.get("layout_width") == "wrap_content" and attrs.get("id", "").endswith(":id/inspect_title"),
          f"a view has the attributes its XML set ({str(attrs)[:140]})")
    check(ask("ui attributes off").get("attributes") == "off" and ask("ui names off").get("names") == "off", "attributes and names off again")
    dynamic_spinner()
    lazy_list()
    own_nodes()
    charts_without_bars()
    taps_by_name()
    renamed_bar()
    live_regions()
    reader()
    empty_beside()
    clipped_scroll()
    check("accessibility=on" not in say("screenreader status"), "an app of views and Compose is not told that its tree is read")
    if args.late:
        late_chart()
    if args.log:
        bad = [line for line in log_errors(log_lines()) if line != "Invalid ID 0x00000000."]
        check(not bad, f"no non-resource view id lookup errors logged to stderr ({bad[:5]})")


try:
    main()
finally:
    say("restart")  # the launcher screen again, for the checks that follow on this instance
if failures:
    print(f"ui-inspect-check: {len(failures)} failed", file=sys.stderr)
    sys.exit(1)
print("ui-inspect-check: ok" + (" (minified)" if args.minified else ""))
