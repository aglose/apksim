#!/usr/bin/env python3
"""Checks the app map (scripts/appmap.py, scripts/appmap.html, docs/app-map.md) on made-up crawls: no app, no instance.

  - the data: one place per pair, the tree, changed screens that only repeat the one behind them, routes added, gone,
    moved and renamed, findings placed;
  - the page: its policy lets only its own script and style run, whatever the app's texts say; a page is written without
    a runtime too, and for a walk that saw nothing; a site's folder is not written over someone's files;
  - in headless Chrome, when there is one (APKSIM_CHROME names another): no error, all three layouts of small, deep, wide
    and 600-screen trees put no screen over another, Flow lines avoid screens, cluster navigation, a review by keyboard, addresses, search, the
    phone size, <apksim-map> in another page, and what a frame of 600 screens costs.
"""
import importlib.util, json, os, random, shutil, struct, subprocess, sys, tempfile, time, urllib.request, zlib
from pathlib import Path
from unittest.mock import patch

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
import appmap  # noqa: E402

OK = True
C1 = "phone-light-en-US-1"
HOSTILE = "</script><img src=x onerror=\"window.pwned=1\"><!--<script>\u2028\u202e'\"&amp;"


def check(c, what):
    global OK
    print(("ok   " if c else "FAIL ") + what, flush=True)
    OK = OK and bool(c)


def png(path, rgb, w=82, h=178):
    row = b"\0" + bytes(rgb) * w
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d))
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(row * h)) + chunk(b"IEND", b""))


def edge(f, a, t, **k):
    return {"from": f, "action": a, "cmd": f"tap-text {a}", "to": t, **k}


def screen(i, parent=None, via=None, title=None, acts=(), **k):
    steps = [f"tap-text {via}"] if via else []
    return {"id": i, "activity": "com.example.MainActivity", "title": title or i, "texts": [title or i], "depth": len(steps),
            "parent": parent, "path": {"start": None, "steps": steps}, "nodes": 9, "size": [82, 178], "captures": {"phone-light-en-US-1": f"screens/{i}.png"},
            "actions": [{"label": a, "cmd": f"tap-text {a}", "box": [4, 20 * n + 4, 60, 20 * n + 20]} for n, a in enumerate(acts)], **k}


def review():
    """Home changed (its text), Menu over it repeats that; Settings lost Trip for Profile, renamed Help to Support."""
    C = "phone-light-en-US-1"
    diff = lambda *r: {C: {"differs": True, "pixels": 50, "total": 14596, "regions": [list(x) for x in r], "map": "diff/x.png"}}
    new = [screen("home", title=HOSTILE, acts=["Menu", "Settings", "List", HOSTILE]), screen("menu", "home", "Menu", size=[70, 90]),
           screen("settings", "home", "Settings", acts=["Profile", "Support", "List"]), screen("profile", "settings", "Profile", acts=["Name"]),
           screen("name", "profile", "Name"), screen("support", "settings", "Support"), screen("list", "home", "List")]
    base = [screen("home0", acts=["Menu", "Settings", "List"]), screen("menu", "home0", "Menu", size=[70, 90]),
            screen("settings0", "home0", "Settings", acts=["Trip", "Help", "List"]), screen("trip", "settings0", "Trip"),
            screen("support", "settings0", "Help"), screen("list", "home0", "List")]
    pair = lambda i, b, st, **k: {"id": i, "base": b, "status": st, **k}
    return {"apk": "app.apk", "combos": [C], "screens": new, "base_screens": base,
            "edges": [edge("home", "Menu", "menu"), edge("home", "Settings", "settings"), edge("home", "List", "list"), edge("home", "Stay", "home"),
                      edge("settings", "Profile", "profile"), edge("settings", "Support", "support"), edge("settings", "List", "home"),
                      edge("profile", "Name", "name"), edge("list", "Boom", "CRASH"), edge("list", "Never", "SKIPPED", kind="skipped")],
            "base_edges": [edge("home0", "Menu", "menu"), edge("home0", "Settings", "settings0"), edge("home0", "List", "list"), edge("home0", "Stay", "home0"),
                           edge("settings0", "Trip", "trip"), edge("settings0", "Help", "support"), edge("settings0", "List", "list"), edge("list", "Boom", "CRASH")],
            "compare": [pair("home", "home0", "changed", ui_diff={"texts": {"replaced": [["Hi", HOSTILE]], "bounds": {"replaced": [[[4, 4, 60, 20], [4, 4, 60, 20]]]}}}),
                        pair("menu", "menu", "changed"), pair("settings", "settings0", "changed"), pair("profile", None, "new"), pair("name", None, "new"),
                        pair("support", "support", "same"), pair("list", "list", "same"), pair(None, "trip", "gone")],
            "diffs": {"home": diff((4, 4, 60, 40)), "menu": diff((6, 6, 58, 38)), "settings": diff((0, 100, 80, 140))},
            "findings": [{"kind": "crash", "detail": HOSTILE, "path": {"start": None, "steps": ["tap-text List", "tap-text Boom"]}}, {"kind": "note", "detail": "x"}],
            "incomplete": [], "seconds": {"explore": 1}}


def write_crawl(folder, doc):
    shades = random.Random(3)
    for side, name in (("screens", "screens"), ("base_screens", "base-screens")):
        for s in doc.get(side, []):
            s["captures"] = {c: f"{name}/{s['id']}.png" for c in s["captures"]}
            png(os.path.join(folder, name, s["id"] + ".png"), [shades.randrange(60, 250) for _ in range(3)])
    if doc.get("compare"):
        png(os.path.join(folder, "diff", "x.png"), (250, 200, 0))
    with open(os.path.join(folder, "crawl.json"), "w") as f:
        json.dump(doc, f)


def data_checks():
    d = appmap.map_data(review())
    at = {n["id"]: i for i, n in enumerate(d["nodes"])}
    n = lambda i: d["nodes"][at[i]]
    check(len(d["nodes"]) == 8 and sorted(at) == sorted(["home", "menu", "settings", "profile", "name", "support", "list", "trip"]), "one place per pair, a gone screen among them")
    check(n("trip")["st"] == "gone" and n("trip")["p"] == at["settings"], "a gone screen stands under the current screen that led to it")
    check(n("menu").get("echo") == at["home"] and "echo" not in n("settings") and "echo" not in n("home"), "a change seen only behind a dialog is marked as a repeat, another area is not")
    kinds = {(m["kind"], m["action"]): m for m in d["moves"]}
    check(set(kinds) == {("removed", "Trip"), ("added", "Profile"), ("renamed", "Support"), ("moved", "List")}, f"routes: {sorted(kinds)}")
    check(kinds[("renamed", "Support")]["old"] == "Help" and kinds[("moved", "List")]["to"] == at["home"] and kinds[("moved", "List")]["was"] == at["list"], "a renamed control is one change; a moved one says from where to where")
    check(len(d["findings"]) == 1 and d["findings"][0]["at"] == at["list"], "a crash is placed on the screen it began on")
    bar = review()
    bar["compare"][5]["status"] = "changed"
    bar["diffs"]["support"] = {bar["combos"][0]: {"differs": True, "pixels": 9, "total": 14596, "regions": [[4, 4, 60, 30]]}}
    check(not any(x["id"] == "support" and "echo" in x for x in appmap.map_data(bar)["nodes"]), "two full screens with the same recoloured bar are two changes")
    unread = review()
    unread["edge_changes"] = {"added": [{"from": "home", "action": "Far", "to": None}, {"from": "name", "action": "Go", "to": "home"}], "removed": [],
                              "retargeted": [{"from": "home", "action": "List", "to": "list", "base_to": None}]}
    unread["compare"][4].update(status="unstable", was="new")
    check(appmap.map_data(unread)["moves"] == [], "a control one walk did not follow is no route, nor are those of a new screen that is unstable")
    shy = review()
    shy["base_unexplored"] = ["settings0"]
    check([x["id"] for x in appmap.map_data(shy)["nodes"] if x.get("far")] == ["profile", "name"], "new screens the base walk had no way to are told apart")
    fixed = review()
    fixed["findings"] = [{"kind": "crash", "build": "base", "detail": "x", "path": {"start": None, "steps": ["tap-text Trip", "tap-text Boom"]}}]
    m = appmap.map_data(fixed)
    check(m["nodes"][m["findings"][0]["at"]]["id"] == "trip", "a crash of the base build is placed by the base build's paths")
    words = review()
    words["compare"][1]["ui_diff"] = {"texts": {"added": ["Now"]}}
    e = appmap.map_data(words)
    check(not any("echo" in x for x in e["nodes"]), "a screen whose own words changed is no repeat")
    cut = review()
    cut["unexplored"], cut["base_unexplored"] = ["settings"], ["home0"]
    check(appmap.map_data(cut)["moves"] == [], "no route is said to change on a screen one of the walks did not explore")
    own = review()
    own["diffs"]["menu"][C1]["regions"].append([40, 60, 50, 75])
    check(not any("echo" in x for x in appmap.map_data(own)["nodes"]), "a small change of a dialog's own beside a large one behind it is a change")
    own["diffs"]["home"][C1].update(regions=[[4, 4, 60, 40], [70, 100, 81, 170]], regions_more=2)
    check(any("echo" in x for x in appmap.map_data(own)["nodes"]), "but not one the screen behind may have had no room to list")
    own["diffs"]["home"][C1]["regions"].append([70, 80, 75, 85])
    check(not any("echo" in x for x in appmap.map_data(own)["nodes"]), "nor is one larger than the smallest it lists")
    two = review()
    big = "tablet"
    two["combos"].append(big)
    two["diffs"]["home"] = {big: dict(two["diffs"]["home"][C1], regions=[[0, 0, 800, 400]])}
    check(not any("echo" in x for x in appmap.map_data(two)["nodes"]), "a change on a phone is no repeat of one on a tablet")
    told = appmap.map_data(review())
    told["findings"] = [{"kind": "crash", "detail": "cannot open /Users/someone/app/x.json", "at": 0, "path": {"start": "app://login?token=s3cret", "steps": []},
                         "after": "restart app://login?token=s3cret"},
                        {"kind": "crash", "detail": "", "at": 0, "path": None, "after": "open other://x?token=s3cret"}, {"kind": "sweep", "detail": "", "at": 0, "path": None, "after": "sweep/a.png"}]
    appmap.without_queries(told)
    check("s3cret" not in json.dumps(told) and "someone" not in json.dumps(told) and told["findings"][2]["after"] == "sweep/a.png",
          "a shared page has no link's query, a crash's last command included, and no account name")
    # What a walk did not try is no difference: past --max-actions, past --max-screens, a replay that failed.
    many = review()
    many["screens"][2]["actions"] += screen("x", acts=["Trip"])["actions"]
    many["findings"].append({"kind": "note", "detail": "settings: 41 controls, the first 40 tried", "path": many["screens"][2]["path"]})
    d = appmap.map_data(many)
    check("removed" not in [m["kind"] for m in d["moves"]] and [x["id"] for x in d["nodes"] if x.get("far")] == ["trip"], "a control that is there and was not tried is no lost route, and its screen may still be there")
    check([(d["nodes"][x["at"]]["id"], x["detail"]) for x in d["limits"]] == [("settings", "40 of 41 tried")], "a screen with more controls than the walk tries is named")
    few = review()
    few["base_edges"].append(edge("settings0", "Profile", None, note="not followed: --max-screens"))
    d = appmap.map_data(few)
    check("added" not in [m["kind"] for m in d["moves"]] and [x["id"] for x in d["nodes"] if x.get("far")] == ["profile", "name"], "a screen the base walk had no room for is not said to be new, nor its route")
    lost = review()
    lost["edges"][6]["to"] = "FAILED"
    check("List" not in [m["action"] for m in appmap.map_data(lost)["moves"]], "a control whose replay failed is no route that changed")
    said = [review(), review(), review()]
    said[1]["incomplete"], said[2]["incomplete"] = ["base: --max-depth 2: x not explored"], ["--max-screens 3"]
    check([bool(appmap.map_data(x).get("short")) for x in said] == [False, False, True], "only this walk's own limits cast doubt on what is gone")
    check(appmap.start_name({"start": "https://a.example/callback#access_token=T"}) == "callback" and "T" not in appmap.start_name({"start": "myapp://?token=T"}), "a screen is not named after a link's token")
    loop = {"screens": [screen("a", "b"), screen("b", "a"), screen("c", "nowhere")], "combos": []}
    check([x["p"] for x in appmap.map_data(loop)["nodes"]].count(-2) >= 2, "a damaged tree (a ring, a missing parent) still ends")
    check(appmap.covered([0, 0, 10, 10], [[0, 0, 5, 10], [3, 0, 8, 10]], 0) == 80, "overlapping areas are counted once")


def publication_checks():
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        page, part = root / "report.html", root / "report.html.part"
        part.write_bytes(b"mine")
        mode = part.stat().st_mode
        appmap.write_page(str(page), {"title": "Café"})
        expected = page.read_bytes()
        check(part.is_file() and part.read_bytes() == b"mine", "an existing report.html.part stays untouched")
        check(b"<title>Caf\xc3\xa9: app map</title>" in expected and expected.rstrip().endswith(b"</html>") and
              page.stat().st_mode == mode, "a complete UTF-8 page has the permissions of an ordinary new file")

        target = root / "notes"
        target.write_bytes(b"private")
        link = root / "index.html.part"
        link.symlink_to(target)
        index = root / "index.html"
        appmap.write_page(str(index), {"title": "Café"})
        check(link.is_symlink() and target.read_bytes() == b"private" and not index.is_symlink() and index.read_bytes() == expected,
              "a linked index.html.part and its target stay untouched")

        # Even a collision on the randomly chosen name gives this writer no right to remove it.
        busy = root / (".appmap-" + "00" * 16 + ".part")
        busy.write_bytes(b"busy")
        try:
            with patch.object(os, "urandom", return_value=bytes(16)):
                appmap.write_page(str(page), {"title": "New"})
        except FileExistsError:
            check(busy.read_bytes() == b"busy" and page.read_bytes() == expected, "a name collision preserves both files")
        else:
            check(False, "a name collision is refused")

    # A lone surrogate fails on the UTF-8 write, before the replacement can run.
    for failure, title, error in (("write", "\ud800", UnicodeEncodeError), ("replace", "New", PermissionError)):
        with tempfile.TemporaryDirectory() as folder:
            page = Path(folder) / "map.html"
            page.write_bytes(b"previous")
            try:
                with patch.object(os, "replace", side_effect=PermissionError):
                    appmap.write_page(str(page), {"title": title})
            except error:
                check(list(page.parent.iterdir()) == [page] and page.read_bytes() == b"previous",
                      f"a failed {failure} leaves just the previous page")
            else:
                check(False, f"a failed {failure} reaches the caller")

    # Finish another writer between the first one's close and rename, without relying on thread timing.
    with tempfile.TemporaryDirectory() as folder:
        page = Path(folder) / "map.html"
        replace = os.replace

        def overlap(src, dst):
            with patch.object(os, "replace", replace):
                appmap.write_page(dst, {"title": "Second"})
            check(b"<title>Second: app map</title>" in page.read_bytes(), "the second writer can publish first")
            replace(src, dst)

        with patch.object(os, "replace", overlap):
            appmap.write_page(str(page), {"title": "Café"})
        check(page.read_bytes() == expected and list(page.parent.iterdir()) == [page], "the last writer publishes its own complete page")


def page_checks(tmp):
    crawl = os.path.join(tmp, "a walk's <folder>")
    write_crawl(crawl, review())
    with open(os.path.join(crawl, "crawl.json")) as f:
        doc = json.load(f)
    appmap.write_report(crawl, doc, launcher=os.path.join(tmp, "no-such-launcher"))
    with open(os.path.join(crawl, "report.html"), encoding="utf-8") as f:
        page = f.read()
    check("__APPMAP" not in page and page.count("</script>") == 2 and "onerror=\"window" not in page.replace("\\u003c", "<")[:page.index('id="data"')], "without a runtime a page is written all the same, and no text of the app ends its script")
    csp = page[page.index("Content-Security-Policy"):][:600]
    check("default-src 'none'" in csp and "unsafe" not in csp and csp.count("sha256-") == 2, "the page's policy: its own script and style, nothing else")
    foreign = os.path.join(tmp, "mine")
    os.makedirs(foreign)
    open(os.path.join(foreign, "thesis.txt"), "w").close()
    try:
        appmap.write_site(crawl, doc, foreign)
        check(False, "a folder with other files is refused")
    except SystemExit:
        check(os.listdir(foreign) == ["thesis.txt"], "a folder with other files is refused")
    theirs = os.path.join(tmp, "theirs")
    os.makedirs(theirs)
    with open(os.path.join(theirs, "embed.js"), "w") as f:
        f.write("// mine")
    try:
        appmap.write_site(crawl, doc, theirs)
        check(False, "a folder with an embed.js of its owner's is refused")
    except SystemExit:
        check(os.listdir(theirs) == ["embed.js"], "a folder with an embed.js of its owner's is refused")
    # A crawl.json from elsewhere, and a start link with a token.
    with open(os.path.join(tmp, "secret.txt"), "w") as f:
        f.write("TOP-SECRET")
    png(os.path.join(tmp, "outside.png"), (1, 2, 3))
    bad = json.loads(json.dumps(doc))
    for i, path in enumerate(("../secret.txt", os.path.join(tmp, "outside.png"), "../outside.png", "link.png")):
        bad["screens"][i]["captures"] = {C1: path}
    os.symlink(os.path.join(tmp, "outside.png"), os.path.join(crawl, "link.png"))
    bad["screens"][0]["path"]["start"] = "myapp://login?token=TOK-1"
    bad["findings"][0].update(repro=["open myapp://login?token=TOK-2#x"], path={"start": "myapp:login?token=TOK-3", "steps": []})
    bad["screens"][1]["path"]["start"], bad["screens"][1]["parent"] = "https://a.example/callback#access_token=TOK-4", None
    bad["findings"][0]["repro_cmds"] = ["restart myapp:login?token=TOK-3"]
    bad["incomplete"] = ["--max-screens 3: start myapp:other?token=TOK-5 not added"]
    site = os.path.join(tmp, "bad site")
    out = appmap.write_site(crawl, bad, site, launcher=os.path.join(tmp, "no-such-launcher"))
    everything = b"".join(open(os.path.join(at, n), "rb").read() for at, _, names in os.walk(site) for n in names)
    outside = open(os.path.join(tmp, "outside.png"), "rb").read()
    check(b"TOP-SECRET" not in everything and outside not in everything and not any(".." in r or os.path.isabs(r) for r in out["pics"]), "nothing outside the crawl's folder gets into a page")
    check(b"TOK-" not in everything and b"myapp://login" in everything, "a page made to be hosted has its links without their queries")
    os.remove(os.path.join(crawl, "link.png"))
    odd, opened, was = os.path.join(tmp, "pr #12 100%"), [], (sys.argv, appmap.webbrowser.open)
    shutil.copytree(crawl, odd)
    sys.argv, appmap.webbrowser.open = ["appmap.py", odd], opened.append
    try:
        appmap.main()
    finally:
        sys.argv, appmap.webbrowser.open = was
    check(opened and urllib.request.url2pathname(opened[0][len("file://"):]) == os.path.join(odd, "report.html") and "#" not in opened[0], "a folder with a # in its name opens: " + opened[0][-28:])
    empty = {"apk": "none.apk", "combos": [], "screens": [], "edges": [], "findings": [], "incomplete": ["stopped after 2 s"]}
    os.makedirs(os.path.join(tmp, "empty"))
    appmap.write_report(os.path.join(tmp, "empty"), empty)
    return crawl, doc


def tree(kind, n, seed):
    """A walk's screens in one shape: "deep" chains, one "wide" level, "mixed" as real apps are, several "starts"."""
    r, out = random.Random(seed), [screen("s0")]
    for i in range(1, n):
        p = {"deep": i - 1 if i % 9 else 0, "wide": 0, "mixed": r.choice([0, r.randrange(i), max(0, i - r.randrange(1, 12))]), "starts": None if i % 7 == 0 else r.randrange(i // 7 * 7, i)}[kind]
        s = screen(f"s{i}", None if p is None else f"s{p}", f"Item {i}", f"Screen number {i}")
        if r.random() < .1:
            s["size"] = r.choice([[178, 82], [178, 142]])
        s["captures"] = {}
        out.append(s)
    return {"apk": f"{kind}.apk", "combos": [], "screens": out, "findings": [], "incomplete": [],
            "edges": [edge(s["parent"], s["path"]["steps"][0][9:], s["id"]) for s in out if s["parent"] is not None]}


# All three arrangements: every screen has a place, no two wells meet, no line crosses a well that is not at one of its ends.
SOUND = """(() => { const bad = [], N = appmap.nodes, over = (a, b) => a[0] < b[2] - .01 && b[0] < a[2] - .01 && a[1] < b[3] - .01 && b[1] < a[3] - .01;
  for (const kind of ['flow', 'sheet', 'galaxy']) { appmap.setLayout(kind); const L = appmap.layout(), well = N.map(n => { const [x, y] = L.pos[n.i] || [NaN, NaN]; return [x, y + 48, x + n.w, y + 248]; });
    if (well.some(b => b.some(v => !isFinite(v)))) { bad.push(kind + ': a screen without a place'); continue; }
    const order = [...well.keys()].sort((a, b) => well[a][0] - well[b][0]);
    order.forEach((i, k) => { for (let j = k + 1; j < order.length && well[order[j]][0] < well[i][2]; j++) if (over(well[i], well[order[j]])) bad.push(kind + ': ' + i + ' over ' + order[j]); if (well[i][0] < -.01 || well[i][2] > L.w + .01 || well[i][3] > L.h + .01) bad.push(kind + ': ' + i + ' outside'); });
    if (kind === 'flow') N.forEach(n => { const w = L.way[n.i]; if (n.p < 0) { if (w) bad.push('a line to a start'); return; } if (!w) { bad.push('no line to ' + n.i); return; }
      for (let k = 1; k < w.length; k++) { const s = [Math.min(w[k - 1][0], w[k][0]), Math.min(w[k - 1][1], w[k][1]), Math.max(w[k - 1][0], w[k][0]), Math.max(w[k - 1][1], w[k][1])]; if (w[k - 1][0] !== w[k][0] && w[k - 1][1] !== w[k][1]) bad.push('a slanted line'); well.forEach((b, i) => { if (over(s, b)) bad.push('line to ' + n.i + ' through ' + i); }); } }); }
  return JSON.stringify(bad.slice(0, 5)); })()"""


def chrome():
    names = [os.environ.get("APKSIM_CHROME"), "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
             *(shutil.which(n) for n in ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser"))]
    return next((n for n in names if n and os.path.exists(n)), None)


class Browser:
    def __init__(self, binary, tmp):
        spec = importlib.util.spec_from_file_location("bp", os.path.join(ROOT, "scripts", "beam-parity.py"))
        bp = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(bp)
        port = bp.free_port()
        self.p = subprocess.Popen([binary, f"--remote-debugging-port={port}", f"--user-data-dir={os.path.join(tmp, 'chrome')}", "--no-first-run",
                                   "--no-default-browser-check", "--headless=new", *(["--no-sandbox"] if sys.platform == "linux" else []), "about:blank"],
                                  stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        for _ in range(300):
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{port}/json/version", timeout=2).close()
                break
            except OSError:
                time.sleep(0.1)
        self.c = bp.Cdp(port)
        target = self.c.call("Target.createTarget", {"url": "about:blank"})["targetId"]
        self.s = self.c.call("Target.attachToTarget", {"targetId": target, "flatten": True})["sessionId"]
        for d in ("Page.enable", "Runtime.enable"):
            self.c.call(d, session=self.s)
        self.c.call("Page.addScriptToEvaluateOnNewDocument", {"source": """window.errs = []; addEventListener('error', e => errs.push(e.message || 'did not load: ' + String(e.target.src || e.target.href).slice(-60)), true);
          addEventListener('unhandledrejection', e => errs.push(String(e.reason))); addEventListener('securitypolicyviolation', e => errs.push('policy: ' + e.violatedDirective));"""}, self.s)

    def ev(self, js):
        return self.c.ev(self.s, js)

    def size(self, w, h):
        self.c.call("Emulation.setDeviceMetricsOverride", {"width": w, "height": h, "deviceScaleFactor": 1, "mobile": False}, self.s)

    def wait(self, js, seconds=15):
        end = time.time() + seconds
        while time.time() < end:
            if self.ev(js):
                return True
            time.sleep(0.03)
        return False

    def settle(self):
        time.sleep(0.05)
        return self.wait("appmap.settled()")

    def open(self, path, hash=""):
        self.c.call("Page.navigate", {"url": "about:blank"}, self.s)
        self.c.call("Page.navigate", {"url": "file://" + urllib.request.pathname2url(path) + hash}, self.s)
        return self.wait("location.href !== 'about:blank' && document.readyState === 'complete' && !!window.appmap") and self.settle()

    def key(self, *keys):
        for k in keys:
            for t in ("keyDown", "keyUp"):
                self.c.call("Input.dispatchKeyEvent", {"type": t, "key": k, **({"text": k} if len(k) == 1 and t == "keyDown" else {})}, self.s)
            self.settle()

    def mouse(self, kind, x, y, button="none", buttons=0, **k):
        self.c.call("Input.dispatchMouseEvent", {"type": kind, "x": x, "y": y, "button": button, "buttons": buttons, "clickCount": 1, **k}, self.s)

    def click(self, x, y):
        self.mouse("mousePressed", x, y, "left", 1)
        self.mouse("mouseReleased", x, y, "left")
        self.settle()

    def touch(self, *moves):
        """Fingers put down at the first of [moves] (each a list of points), moved along the others, and lifted."""
        for i, points in enumerate(moves):
            self.c.call("Input.dispatchTouchEvent", {"type": "touchMove" if i else "touchStart", "touchPoints": [{"x": x, "y": y, "id": k} for k, (x, y) in enumerate(points)]}, self.s)
            time.sleep(0.02)
        self.c.call("Input.dispatchTouchEvent", {"type": "touchEnd", "touchPoints": []}, self.s)
        time.sleep(0.05)

    def at(self, js):
        """The middle of an element, in the window."""
        return json.loads(self.ev("(() => { const r = (" + js + ").getBoundingClientRect(); return JSON.stringify([r.left + r.width / 2, r.top + r.height / 2]); })()"))

    def close(self):
        self.p.terminate()
        self.p.wait(10)


def hands_checks(b, report, name):
    """What a reader does with a mouse, the keyboard and the Back button, in the orders that went wrong once."""
    b.open(report)
    entries = b.ev("history.length")
    b.key("j")
    b.key("o")
    check(b.ev("(() => { const r = outline.getBoundingClientRect(); return outline.contains(document.elementFromPoint(r.left + 60, r.top + 60)) && outline.contains(document.activeElement); })()"), "the outline opens over an open screen")
    b.key("Escape")
    check(b.ev("document.activeElement.id") == "bOutline" and b.ev(name) != "", "Escape closes the outline alone, and the focus goes back to its button")
    b.ev("document.querySelector('.pbar .seg button:nth-child(2)').focus()")
    b.ev("document.activeElement.click()")
    b.settle()
    check(b.ev("document.activeElement.textContent") == "Wipe", "a button keeps the focus when its bar is drawn again: " + b.ev("document.activeElement.tagName"))
    said = b.ev("document.querySelector('.side').textContent")
    b.c.call("Input.dispatchKeyEvent", {"type": "keyDown", "key": "b", "text": "b"}, b.s)
    held = b.ev("document.querySelector('.side').textContent + document.querySelectorAll('.shot .shot').length")
    b.c.call("Input.dispatchKeyEvent", {"type": "keyUp", "key": "b"}, b.s)
    check(held == "Base1" and b.ev("document.querySelector('.side').textContent") == said and b.ev("document.querySelectorAll('.shot .shot').length") == 0, "B lays the base over the picture while it is held")
    b.key("Escape")
    b.wait("!location.hash.includes('screen=')")
    for _ in range(3):
        b.key("j", "Escape")
        b.wait("!location.hash.includes('screen=')")
    check(b.ev("history.length") <= entries + 1 and b.ev(name) == "", f"opening and closing screens leaves one entry in the history: {b.ev('history.length') - entries}")
    b.ev("[...document.querySelectorAll('.view button')].pop().click()")
    b.ev("document.querySelector('.key').click()")
    check("view=all" not in b.ev("location.hash") and b.ev("document.activeElement !== null && appmap.state.view") == "changes", "a filter's address says what is shown")
    b.open(report)
    x, y = json.loads(b.ev("(() => { const n = appmap.nodes.find(n => n.id === 'settings'), m = document.getElementById('map').getBoundingClientRect(); return JSON.stringify([m.left + n.box[0] + n.box[2] / 2, m.top + n.box[1] + n.box[3] / 2]); })()"))
    b.mouse("mousePressed", x, y, "right", 2)
    b.mouse("mouseReleased", x, y, "right")
    before = b.ev("JSON.stringify(appmap.camera())")
    b.mouse("mousePressed", x, y, "left", 1)   # its release goes to a menu of the browser's
    b.mouse("mouseMoved", x + 90, y + 60)
    b.settle()
    check(b.ev(name) == "" and b.ev("JSON.stringify(appmap.camera())") == before, "a right click opens nothing, and a lost release does not leave the map in the hand")
    b.click(x, y)
    check(b.ev(name) == "settings", "a click opens the screen under it")
    b.size(700, 450)
    b.wait("document.getElementById('app').classList.contains('compact')")
    time.sleep(0.2)
    b.key("Escape")
    b.wait("(() => { const c = appmap.camera(), l = appmap.layout(); return c.z * l.w <= innerWidth + 1; })()", 3)
    check(b.ev("(() => { const c = appmap.camera(), l = appmap.layout(); return c.z * l.w <= innerWidth + 1 && c.z * l.h <= innerHeight; })()"), "a window made smaller while a screen was open still shows the whole map after it")
    b.size(390, 844)
    b.wait("document.getElementById('app').classList.contains('phone')")
    b.settle()
    b.ev("bSearch.click()")
    b.c.call("Input.insertText", {"text": "zzzz"}, b.s)
    b.settle()
    b.click(200, 500)
    check(b.ev("!document.getElementById('search').classList.contains('open') && !appmap.state.find") and b.ev("(() => { const r = bMore.getBoundingClientRect(); return bMore.contains(document.elementFromPoint(r.left + 8, r.top + 8)); })()"), "on a phone a tap beside the search closes it")
    b.size(1280, 800)
    b.open(report)
    b.key("/")
    b.c.call("Input.insertText", {"text": "s"}, b.s)
    b.settle()
    b.key("ArrowDown")
    check(b.ev("(() => { const o = document.getElementById(q.getAttribute('aria-activedescendant')); return o && o.getAttribute('aria-selected') === 'true' && o.classList.contains('at') && document.querySelectorAll('#results [aria-selected=true]').length; })()") == 1, "a screen reader hears which match is chosen")
    check(b.ev("JSON.stringify(errs)") == "[]", "no error in any of it: " + b.ev("JSON.stringify(errs)"))


def narrow_checks(b, tmp, report, name):
    """Between a phone and a desktop, fingers, and the ways out by keyboard."""
    covered = """JSON.stringify([...document.querySelectorAll('.pbar button, .pbar select, .foot button')].filter(e => e.offsetParent).filter(e => {
      const r = e.getBoundingClientRect(), at = x => { const t = document.elementFromPoint(x, r.top + r.height / 2); return t && (t === e || e.contains(t)); };
      return !(at(r.left + 4) && at(r.right - 4)); }).map(e => e.textContent || e.id))"""
    for w, h in ((390, 844), (560, 900), (700, 450), (700, 900), (768, 1024), (960, 700), (1024, 768), (1280, 800)):
        b.size(w, h)
        b.open(report, "#screen=home")
        check(b.ev(covered) == "[]", f"every control of an open screen can be reached at {w}x{h}: {b.ev(covered)}")
    b.size(390, 844)
    b.open(report)
    b.ev("document.querySelector('#foot-spot').replaceChildren(Object.assign(document.createElement('button'), {className: 'btn', textContent: '6 under Notification and privacy preferences for this account'}))")
    check(b.ev(covered) == "[]", "a long name in a phone's footer leaves room for what stands beside it")
    b.c.call("Emulation.setTouchEmulationEnabled", {"enabled": True, "maxTouchPoints": 5}, b.s)
    b.open(report)
    b.ev("document.getElementById('bReview').click()")
    b.settle()
    b.key("j")                          # the second, with one before it and one after it
    first, y = b.ev(name), 300
    b.touch(*[[(90 + d, y), (300 - d, y)] for d in range(0, 75, 10)])
    b.settle()
    check(first and b.ev(name) == first, "a pinch does not turn to the next screen")
    b.touch(*[[(300 - d, y)] for d in range(0, 160, 20)])
    b.settle()
    check(b.ev(name) not in ("", first), "a swipe does")
    b.c.call("Emulation.setTouchEmulationEnabled", {"enabled": False}, b.s)
    b.size(1280, 800)
    b.open(report)
    b.key("j")
    dark = b.ev("document.documentElement.dataset.theme") == "dark"
    b.ev("bMore.click(), [...document.querySelectorAll('#menu .row')].find(r => /page$/.test(r.textContent)).click()")
    b.ev("history.back()")
    b.wait("appmap.state.open < 0", 3)
    b.settle()
    check(b.ev(name) == "" and (b.ev("document.documentElement.dataset.theme") == "dark") != dark and "theme=" in b.ev("location.hash"), "the browser's Back closes a screen and keeps the theme chosen on it")
    b.key("j")
    b.ev("document.querySelector('.mini').focus()")
    b.key("Enter")
    check(b.ev(name) == "", "the small map is a button for the keyboard too")
    b.key("/")
    b.c.call("Input.insertText", {"text": "profile"}, b.s)
    b.settle()
    b.ev("document.querySelector('#results button').focus()")
    b.key("Escape")
    check(b.ev("document.getElementById('results').hidden"), "Escape leaves the search from its results")


def displays_check(b, tmp, name):
    """A walk captured on three displays, with controls only on the one the walk read them on."""
    a, c = "phone-light-en-US-1", "tablet-light-en-US-1"
    fold = "pixel-10-pro-fold-light-en-US-1"
    folder = os.path.join(tmp, "displays")
    one = [screen("home", acts=["Next"]), screen("next", "home", "Next", acts=["Up"])]
    for s in one:
        s["captures"] = {a: f"screens/{s['id']}.png", c: f"screens/{s['id']}-tablet.png"}
        png(os.path.join(folder, "screens", s["id"] + ".png"), (90, 160, 200))
        png(os.path.join(folder, "screens", s["id"] + "-tablet.png"), (90, 160, 200), 256, 160)
        s["captures"][fold] = f"screens/{s['id']}-fold.png"
        png(os.path.join(folder, s["captures"][fold]), (40, 80, 160), 206, 214)
    appmap.write_report(folder, {"apk": "a.apk", "combos": [a, c, fold], "screens": one, "edges": [edge("home", "Next", "next")], "findings": [], "incomplete": []}, launcher=os.path.join(tmp, "no-such-launcher"))
    page = os.path.join(folder, "report.html")
    b.open(page, "#screen=home")
    boxes = b.ev("document.querySelectorAll('#stage .hot').length")
    b.open(page, "#combo=" + c)
    wide = b.ev("appmap.nodes.every(n => Math.abs(n.box[2] / n.box[3] - 1.6) < .02)")
    b.key("j")
    check(boxes == 1 and wide and b.ev("document.querySelectorAll('#stage .hot').length") == 0, "pictures of another display have their own shape, and no controls are drawn on them")
    b.ev("history.replaceState(history.state, '', '#screen=home&combo=" + a + "'); dispatchEvent(new PopStateEvent('popstate'))")
    b.settle()
    check(b.ev("document.querySelector('.pbar select').value") == a and b.ev("document.querySelectorAll('#stage .hot').length") == 1, "an address with another capture changes the open screen's picture")
    b.ev("document.getElementById('compareDevices').click()")
    check(b.wait("""document.querySelector('dialog[open]') && document.querySelectorAll('.lineup img').length === 3 &&
          [...document.querySelectorAll('.lineup img')].every(i => i.naturalWidth &&
            Math.abs(i.clientWidth / i.clientHeight - i.naturalWidth / i.naturalHeight) < .025)"""),
          "the display comparison preserves the phone, unfolded and tablet aspect ratios")
    b.ev("document.querySelectorAll('.lineup button')[2].click()")
    check(b.settle() and b.ev("""!document.querySelector('dialog[open]') &&
          document.querySelector('#devices button[aria-pressed=true]').title === 'Pixel 10 Pro Fold' &&
          location.hash.includes('combo=pixel-10-pro-fold-light-en-US-1') && !document.querySelector('#stage .hot')"""),
          "choosing a foldable keeps the inspected screen and parses its full device name")
    b.key("Escape")
    b.ev("bMore.click()")
    b.settle()
    on = b.ev("document.activeElement.tagName")
    b.key("Escape")
    check(on == "SELECT" and b.ev("menu.hidden"), "Escape closes the menu from its list of captures")

    # A change confined to one display. Keep the real capture keys (and
    # missing images) on each side when flipping the full lineup.
    old = {**one[0], "captures": {a: one[0]["captures"][a], fold: "screens/old-fold.png"}}
    png(os.path.join(folder, old["captures"][fold]), (180, 90, 40), 206, 214)
    appmap.write_report(folder, {"apk": "a.apk", "combos": [a, c, fold], "screens": one[:1], "base_screens": [old],
                        "compare": [{"id": "home", "base": "home", "status": "changed"}],
                        "diffs": {"home": {a: {"differs": False}, fold: {"differs": True, "pixels": 5}}}},
                        launcher=os.path.join(tmp, "no-such-launcher"))
    b.open(page, "#screen=home")
    b.ev("compareDevices.click()")
    check(b.ev("""document.querySelector('.showcase .seg [aria-pressed=true]').textContent==='Current' &&
          document.querySelectorAll('.lineup img').length===3 &&
          document.querySelectorAll('.lineup [aria-label$=", changed"]').length===1"""),
          "a change specific to the unfolded display is marked just once")
    b.ev("document.querySelector('.showcase .seg button').click()")
    check(b.wait("""document.querySelectorAll('.lineup img').length===2 &&
          document.querySelectorAll('.lineup button')[1].disabled &&
          document.querySelectorAll('.lineup img')[1].src.endsWith('old-fold.png') && !errs.length""", 2),
          "switching the whole lineup to Base uses base captures and shows the missing tablet")
    b.key("Escape")


def sparse_check(b, tmp):
    """A single change on the outskirts of a large app must be visible on arrival."""
    doc = tree("wide", 3200, 42)
    doc["base_screens"] = doc["screens"]
    doc["compare"] = [{"id": s["id"], "base": s["id"], "status": "changed" if i == 147 else "same"}
                      for i, s in enumerate(doc["screens"])]
    folder = os.path.join(tmp, "sparse")
    os.makedirs(folder)
    appmap.write_report(folder, doc)
    check(b.open(os.path.join(folder, "report.html")) and b.ev("""(() => {
          const l=appmap.layout(), ids=l.groups.flatMap(g=>g.ids);
          return ids.length===3200 && new Set(ids).size===3200 && l.owner[147].root!==147;
        })()"""), "3,200 mapped states have one place each")
    b.ev("""window.target=appmap.layout().owner[147]""")
    x, y = b.ev("""(() => { const c=appmap.camera(), m=document.getElementById('map').getBoundingClientRect();
          return [(target.x-c.x)*c.z+m.width/2,(target.y-c.y)*c.z+m.top+m.height/2]; })()""")
    b.click(x,y)
    check(b.ev("""(() => { const [x,y,w,h]=appmap.nodes[147].box, m=document.getElementById('map');
            return appmap.state.cluster===target.root && appmap.state.at===147 && appmap.state.open<0 &&
              x>=0 && y>=0 && x+w<=m.clientWidth && y+h<=m.clientHeight && !errs.length; })()"""),
          "a wide cluster lands on the change and keeps the graph open")

    # A small hub can fit inside the old 14-pixel hit target of its own badge.
    doc = tree("wide", 982, 7)
    doc["base_screens"] = doc["screens"]
    doc["compare"] = [{"id": s["id"], "base": s["id"], "status": "changed"} for s in doc["screens"]]
    appmap.write_report(folder, doc)
    b.size(390, 700)
    b.open(os.path.join(folder, "report.html"))
    x, y, radius = b.ev("""(() => {
        const N=appmap.nodes, groups=appmap.layout().groups, r=document.getElementById('map').getBoundingClientRect();
        const radius=g=>Math.hypot(...N[g.root].box.slice(2))/2;
        window.target=groups.slice().sort((a,b)=>radius(a)-radius(b))[0];
        const [x,y,w,h]=N[target.root].box;
        return [x+w/2, r.top+y+h/2, radius(target)];
    })()""")
    b.click(x, y)
    check(radius < 14 and b.ev("appmap.state.cluster===target.root && appmap.state.open<0 && !errs.length"),
          "a tiny cluster still zooms when its centre is clicked beside a change marker")
    b.size(1280, 800)


def feed_check(b, tmp):
    """A feed may expose the age of its first item as both the row label and the next screen's title."""
    doc = tree("wide", 5, 1)
    home, article, feed, photo, reminder = doc["screens"]
    home["texts"] = ["in 11 months"]
    home["actions"] = [{"label": "in 11 months Image Read article", "cmd": "tap 20 30", "box": [0, 10, 60, 50]}]
    article.update(title="Mountain trails", path={"steps": ["tap 20 30"]})
    doc["edges"][0] = edge("s0", "in 11 months Image Read article", "s1", cmd="tap 20 30")
    feed.update(title="3 minutes ago", activity="com.example.ProjectFeedActivity", path={"steps": ["tap 20 90"]})
    photo.update(title="Cover photo", path={"steps": ["tap-text Image"]})
    reminder["path"]["steps"] = ["tap-text Remind me in 3 days"]
    data = appmap.map_data(doc)
    data.update(title="Feed", pics={})
    filename = os.path.join(tmp, "feed.html")
    appmap.write_page(filename, data)
    check(b.open(filename, "#layout=galaxy") and b.ev("""(() => {
      const [,a,f,p,r] = appmap.nodes;
      return a.entry.title === 'Mountain trails' && a.entry.tap.join() === '20,30' &&
        a.entry.detail === 'Image Read article' && f.entry.title === 'Project Feed' &&
        p.entry.title === 'Cover photo' && r.entry.title === 'Remind me in 3 days' && !errs.length;
    })()"""), "feed captions skip relative times and generic images, keeping the row detail and original tap")


def cluster_check(b, tmp):
    """Screens sharing one title, reached from controls in different rows."""
    folder = os.path.join(tmp, "gallery")
    doc = tree("wide", 8, 8)
    doc["combos"] = [C1]
    start = doc["screens"][0]
    doc["edges"] = []
    for k, n in enumerate(doc["screens"]):
        n.update(captures={C1: f"screens/{k}.png"}, size=[82, 178], title="Collection")
        png(os.path.join(folder, "screens", f"{k}.png"), (255, 255, 255) if k == 6 else (k, 0, 0))
        if k == 0:
            continue
        y = k * 20
        cmd = f"tap 62 {y}"
        group = f"Album {k}"
        n["path"]["steps"] = [cmd]
        start["texts"].append(group)
        start["actions"].extend([{"label": group + " Play", "box": [0, y-10, 82, y+10]},
                                 {"label": "Play", "cmd": cmd, "box": [50, y-8, 76, y+8]}])
        doc["edges"].append(edge("s0", "Play", n["id"], cmd=cmd))
    start["actions"][-1]["scrolls"] = 1
    data = appmap.map_data(doc)
    data.update(title="Gallery", pics={n["captures"][C1]: {"w": 82, "h": 178,
                "t": appmap.data_uri(os.path.join(folder, n["captures"][C1]), "image/png")} for n in doc["screens"]})
    filename = os.path.join(folder, "index.html")
    appmap.write_page(filename, data)
    check(b.open(filename, "#layout=galaxy&cluster=s0") and b.ev("!compass.hidden && appmap.state.order[1] === 6 && new Set(appmap.state.order).size === 8"),
          "distinct first surfaces the different picture without dropping any screen")
    check(b.ev("appmap.nodes[1].entry.title === 'Play' && appmap.nodes[1].entry.row === 'Album 1'"),
          "a coordinate tap on a repeated action is named with its row")
    b.key("/")
    b.c.call("Input.insertText", {"text": "Play Album 1"}, b.s)
    check(b.wait("appmap.state.find?.size === 1 && appmap.state.find.has(1) && document.getElementById('pick0').textContent.includes('Play · Album 1')"),
          "search finds a repeated action by its row and shows both names")
    b.key("Escape", "o")
    check(b.ev("document.querySelectorAll('#outline .nm')[1].textContent === 'Play · Album 1'"), "the outline distinguishes screens with the same title")
    b.key("Escape")
    b.ev("const sortOrder = document.querySelector('#compass .sort'); sortOrder.value='walk'; sortOrder.dispatchEvent(new Event('change'))")
    b.settle()
    check(b.ev("appmap.state.order.join() === '0,1,2,3,4,5,6,7' && location.hash.includes('order=walk')"), "walk order can be restored and linked")
    def point(i):
        return json.loads(b.ev(f"""(() => {{const [x,y,w,h]=appmap.nodes[{i}].box;
                      return JSON.stringify([x+w/2,y+h/2+document.getElementById('map').getBoundingClientRect().top])}})()"""))

    b.mouse("mouseMoved", *point(1))
    b.key("t")
    check(b.ev("""(() => { const [,y,,h]=appmap.nodes[0].box, pt=appmap.state.tapPoint;
                     return !!pt && Math.abs((pt[1]-y)/h - 20/178)<.001; })()"""),
          "Show tap marks the position on the parent in the graph")
    b.mouse("mouseMoved", *point(7))
    check(b.settle() and b.ev("appmap.state.over===7 && !appmap.state.tapPoint"), "a tap after scrolling is not marked on the unscrolled parent")
    b.click(*point(6))
    check(b.ev("appmap.state.open === 6 && location.hash.includes('cluster=s0')"), "the selected device opens in its cluster")
    b.ev("history.back()")
    check(b.wait("appmap.state.open < 0 && !compass.hidden && appmap.state.at === 6"), "Back returns to the selected screen on the graph")
    b.key("Escape")
    check(b.ev("compass.hidden && !location.hash.includes('cluster=') && !errs.length"), "Escape zooms back to the whole map")


def browser_checks(tmp, crawl, doc):
    binary = chrome()
    if not binary:
        print("skip the page itself: no Chrome here")
        return
    b = Browser(binary, tmp)
    name = "appmap.state.open < 0 ? '' : appmap.nodes[appmap.state.open].id"
    try:
        b.size(1280, 800)
        report = os.path.join(crawl, "report.html")
        check(b.open(report), "the page opens from its folder")
        check(b.ev("window.pwned === undefined && document.querySelectorAll('#data ~ img').length === 0"), "text of the app that looks like a page stays text")
        check(b.ev("appmap.state.view") == "changes" and "5 of 8 screens differ" in b.ev("document.querySelector('.say').textContent"), "it opens on the changes: " + b.ev("document.querySelector('.say').textContent"))
        seen = []
        b.key("j")
        for _ in range(9):
            i = b.ev(name)
            if not i:
                break
            seen.append(i)
            b.key("j")
        check(len(seen) == 5 and "menu" not in seen and len(set(seen)) == 5, f"J walks through the changes and not the repeats, then goes back to the map: {seen}")
        b.key("j")
        check(b.ev("!!document.querySelector('.insp') && location.hash") and b.ev("window.pwned === undefined"), "an opened screen has an address")
        b.key("Escape")
        check(b.ev(name) == "" and "screen=" not in b.ev("location.hash"), "Escape goes back to the map, and the address with it")
        check(b.open(report, "#screen=trip") and b.ev(name) == "trip", "an address opens its screen, a gone one too")
        check(b.open(report, "#view=all&theme=dark&layout=sheet") and b.ev("[appmap.state.view, appmap.state.layout, document.documentElement.dataset.theme].join()") == "all,sheet,dark", "an address sets the view, the arrangement and the theme")
        b.key("/")
        b.c.call("Input.insertText", {"text": "profile"}, b.s)
        check(b.settle() and b.ev("appmap.state.find && [...appmap.state.find].map(i => appmap.nodes[i].id).sort().join()") == "profile,settings", "a search finds names, texts and controls")
        b.key("Enter")
        check(b.ev(name) == "profile", "Enter opens the first match")
        b.size(390, 844)
        b.settle()
        check(b.ev("document.documentElement.scrollWidth <= 390 && document.querySelector('.insp').getBoundingClientRect().height < 80"), "on a phone the details are folded under the picture")
        check(b.ev("JSON.stringify(errs)") == "[]", "no error and nothing refused by the policy: " + b.ev("JSON.stringify(errs)"))
        b.size(1280, 800)
        hands_checks(b, report, name)
        narrow_checks(b, tmp, report, name)
        displays_check(b, tmp, name)
        check(b.open(os.path.join(tmp, "empty", "report.html")) and b.ev("!document.getElementById('empty').hidden && errs.length === 0"), "a walk that saw nothing says so")

        for kind, n in (("mixed", 2), ("mixed", 41), ("deep", 60), ("wide", 80), ("starts", 90), ("mixed", 600)):
            folder = os.path.join(tmp, f"{kind}{n}")
            os.makedirs(folder)
            appmap.write_report(folder, tree(kind, n, n))
            b.open(os.path.join(folder, "report.html"))
            if n == 600:
                check(b.ev("appmap.state.layout === 'galaxy' && appmap.state.far"), "a large walk opens on clusters")
            bad = b.ev(SOUND)
            check(bad == "[]" and b.ev("errs.length") == 0, f"{n} screens, {kind}: no screen over another, no line through one {bad if bad != '[]' else ''}")
        b.settle()
        check(b.ev("""(() => {
            const l = appmap.layout(), ids = l.groups.flatMap(g => g.ids);
            return l.groups.length > 1 && ids.length === 600 && new Set(ids).size === 600 &&
              l.groups.every(g => g.ids.every(i => l.owner[i] === g) && (!g.parent || l.owner[appmap.nodes[g.root].p] === g.parent));
        })()"""), "every screen belongs to one cluster and each link between clusters comes from the walk")
        point = """(() => { const g = appmap.layout().groups[0], c = appmap.camera(), m = document.getElementById('map').getBoundingClientRect();
                    return JSON.stringify([(g.x-c.x)*c.z+m.width/2, (g.y-c.y)*c.z+m.top+m.height/2]); })()"""
        x, y = json.loads(b.ev(point))
        b.mouse("mouseMoved", x, y)
        check(b.wait("!document.getElementById('peek').hidden"), "hovering a cluster previews its screens")
        b.ev("""window.zoomFrames=[]; window.record=()=>{
          const c=appmap.camera(), l=appmap.layout(), i=l.groups[0].root, box=appmap.nodes[i].box;
          zoomFrames.push([c.z,box?.[3],document.getElementById('map').inert]);
          if(!appmap.settled()) requestAnimationFrame(record);
        }""")
        b.mouse("mousePressed", x, y, "left", 1)
        b.mouse("mouseReleased", x, y, "left")
        b.ev("requestAnimationFrame(record)")
        check(b.settle() and b.ev("!appmap.state.far && appmap.state.open < 0 && appmap.state.at === appmap.layout().groups[0].root"), "clicking a cluster zooms to its screenshots")
        check(b.ev("""zoomFrames.length && zoomFrames.every(([z,h,inert],j)=>!inert && h>0 && (!j || z>=zoomFrames[j-1][0]-.001 && h>=zoomFrames[j-1][1]-.01))
                  && appmap.layout().groups[0].ids.every(i=>appmap.nodes[i].box) && !compass.hidden"""),
              "during zoom the graph stays interactive, the hub grows continuously and every screen keeps a position")
        x, y = json.loads(b.ev(point))
        saved = b.ev("JSON.stringify(appmap.camera())")
        b.click(x,y)
        check(b.ev("appmap.state.open === appmap.layout().groups[0].root"), "the hub opens its screen")
        b.key("Escape")
        check(b.ev("JSON.stringify(appmap.camera())") == saved, "the inspector returns to the same camera")
        b.mouse("mouseWheel", x+20, y, deltaX=0, deltaY=-80, modifiers=2)
        check(b.settle() and b.ev("appmap.camera().z") > json.loads(saved)["z"] and
              abs(json.loads(b.ev(point))[0] - (x+20 - 20*b.ev("appmap.camera().z")/json.loads(saved)["z"])) < 1,
              "zoom keeps the world point under the pointer")
        b.key("Escape", "f", "ArrowRight", "Enter")
        check(b.ev("!appmap.state.far && appmap.state.open < 0 && appmap.state.at >= 0"), "keyboard navigation enters a cluster")
        b.key("f")
        b.size(390, 844)
        b.wait("appmap.state.far && appmap.camera().z * appmap.layout().w < 390")
        b.touch([json.loads(b.ev(point))])
        check(b.settle() and b.ev("!appmap.state.far && appmap.state.open < 0 && errs.length === 0"), "a tap zooms into a cluster on a phone")
        b.size(1280, 800)
        b.key("f")
        # The middle one, not the mean: a call now and then takes far longer, probably waiting for the browser to draw.
        overview, longest = b.ev("(() => { const t = []; for (let i = 0; i < 20; i++) { const s = performance.now(); appmap.draw(); t.push(performance.now() - s); } t.sort((x, y) => x - y); return [t[10], t[19]]; })()")
        check(overview < 12 and b.ev("appmap.state.far"), f"600 screens as clusters take {overview:.1f} ms of script per frame, the longest {longest:.1f}")
        cost = b.ev("(() => { const t = []; for (let i = 0; i < 40; i++) { appmap.camera({z: .1 + i * .02}); const s = performance.now(); appmap.draw(); t.push(performance.now() - s); } return t.sort((x, y) => x - y)[20]; })()")
        check(cost < 12, f"a frame of 600 screens takes {cost:.1f} ms of script (at most 12)")

        sparse_check(b, tmp)
        feed_check(b, tmp)
        cluster_check(b, tmp)
        check(b.open(report, "#layout=galaxy") and b.ev("appmap.state.far && appmap.layout().groups.some(g => g.label?.count > 0)"), "a link can open Galaxy on a small comparison")
        change = """(() => { const [x,y,w,h] = appmap.nodes.find(n=>n.id==='settings').box;
                      return JSON.stringify([x+w,y+document.getElementById('map').getBoundingClientRect().top]); })()"""
        x, y = json.loads(b.ev(change))
        b.mouse("mouseMoved", x, y)
        check(b.wait("appmap.nodes[appmap.state.over]?.id==='settings'"), "a change marker previews its own screen")
        b.click(x, y)
        check(b.ev(name) == "settings" and b.ev("appmap.state.reviewing"), "clicking a marker goes straight to the comparison")
        b.key("Escape")
        b.ev("document.querySelector('.key').click()")
        check(b.settle() and b.ev("appmap.state.off.has('changed') && appmap.layout().groups.some(g => g.label) && appmap.layout().groups.every(g => !g.label || g.label.count === g.ids.filter(i => { const n = appmap.nodes[i]; return n.differs && !appmap.state.off.has(n.show) || n.st === 'unstable'; }).length)"),
              "each cluster counts the changes left by the filter")
        site = os.path.join(tmp, "site")
        appmap.write_site(crawl, doc, site, launcher=os.path.join(tmp, "no-such-launcher"))
        appmap.write_site(crawl, doc, site, launcher=os.path.join(tmp, "no-such-launcher"))
        check(sorted(os.listdir(site)) == [".nojekyll", "embed.js", "index.html", "pictures"], "a site can be written over an earlier one")
        with open(os.path.join(tmp, "host.html"), "w") as f:
            f.write("<!doctype html><input autofocus><script src='site/embed.js'></script><script>window.said = []; addEventListener('message', e => said.push(e.data.screen))</script><apksim-map layout='galaxy' screen='settings' height='500px'></apksim-map>")
        b.c.call("Page.navigate", {"url": "file://" + urllib.request.pathname2url(os.path.join(tmp, "host.html"))}, b.s)
        got = b.wait("(() => { const f = document.querySelector('apksim-map iframe'); return f && f.src.includes('/site/') && f.src.includes('layout=galaxy') && f.src.includes('screen=settings') && f.clientHeight === 500; })()")
        check(got and b.wait("said.at(-1) === 'settings'"), "<apksim-map> shows the map in another page, on the screen asked for")
        b.ev("document.body.style.height = '4000px'")
        time.sleep(0.5)
        b.mouse("mouseWheel", 300, 200, deltaX=0, deltaY=200)
        check(b.wait("scrollY > 100", 3), "a page scrolls under an open screen of a map nobody has clicked")
        check(b.ev("document.activeElement.tagName") == "INPUT", "a map that opens on a screen leaves the page's focus where it is")
        b.c.call("Emulation.setTouchEmulationEnabled", {"enabled": True, "maxTouchPoints": 5}, b.s)
        b.ev("scrollTo(0, 0)")
        time.sleep(0.3)
        b.touch(*[[(200, 350 - d)] for d in range(0, 240, 20)])
        check(b.wait("scrollY > 60", 3), f"and scrolls under a finger on it: {b.ev('scrollY')}")
        b.c.call("Emulation.setTouchEmulationEnabled", {"enabled": False}, b.s)
        # The same screen asked for again, after the reader closed it. (A file's frame is another origin: it is asked by its messages.)
        b.ev("scrollTo(0, 0); document.querySelector('apksim-map').setAttribute('screen', 'list')")
        b.wait("said.includes('list')", 5)
        x, y = b.at("document.querySelector('apksim-map')")
        b.mouse("mousePressed", x, y, "left", 1)
        b.mouse("mouseReleased", x, y, "left")
        time.sleep(0.2)
        b.c.call("Input.dispatchKeyEvent", {"type": "keyDown", "key": "Escape"}, b.s)
        left = b.wait("said.at(-1) === null", 5)
        b.ev("document.querySelector('apksim-map').setAttribute('screen', 'list')")
        check(left and b.wait("said.at(-1) === 'list'", 5), f"a screen asked for again opens again: {b.ev('JSON.stringify(said)')}")
    finally:
        b.close()


def main():
    tmp = tempfile.mkdtemp(prefix="appmap-check-")
    try:
        data_checks()
        publication_checks()
        browser_checks(tmp, *page_checks(tmp))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)
    print("ok" if OK else "FAILED")
    return 0 if OK else 1


if __name__ == "__main__":
    sys.exit(main())
