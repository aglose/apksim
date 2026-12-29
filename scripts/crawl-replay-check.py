#!/usr/bin/env python3
"""Checks how scripts/crawl.py walks screens whose replay is not exact, against a stand-in app (no apksim, a second).

The stand-in plays a live-data app: its Home has an "Alerts" button that does nothing until its data has loaded (a
tap-text step that fails once), a "Weather" screen whose structure changes at every visit (a replay never reaches the
structure first seen), a "Refresh" there that shows Weather again with other data, and a "Today 7°" button whose label
changes once it has been used (a stored tap-text step that never matches again). "News 5" changes its label once used
and moves down a row, a "Sign out" taking its old place; "Feed" leads to Feed once and to Alerts after. "Shop" leads to
Shop twice (found, then listed) and to Alerts after, with eight controls. The walk must:

- reach Alerts and its detail: a failed step is tried again after a longer wait;
- mark Weather flaky and still try its controls, finding Forecast and its day, and Resorts and its resort; Refresh
  leads back to Weather, not to a new screen;
- mark Today flaky and reach it by the button's coordinates, finding Hourly;
- never tap Sign out at News' old coordinates (News is flaky and explored no further);
- not take Alerts for Feed (Feed is flaky and has no transitions);
- stop replaying Shop's path once it has missed crawl.ARRIVE_MISSES times in a row: its other controls are FAILED edges
  marked not tried, not a launch each;
- capture the flaky Weather where its path leads now.

`slow_drags` compares two walks of a scrolled list (`--base`) whose real-time drags take longer than a settle: the same
screens on both sides, and a screen only one build has still told (#1593).

Exit status 1 on any failed expectation.
"""
import os, sys, tempfile, threading

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import appmap, crawl  # noqa: E402

# The stand-in transitions synchronously on each command, so polling sleeps in wait_waypoint/read_stable add
# ~60 s of pure wall time without changing which code paths run.
crawl.time.sleep = lambda _s: None

failures = []


def check(ok, what, detail=""):
    print(("ok   " if ok else "FAIL ") + what + (f": {detail}" if detail and not ok else ""), flush=True)
    if not ok:
        failures.append(what)


class StandIn(crawl.Instance):
    """crawl.Instance with the control channel answered by a model of an app, one activity."""

    def __init__(self, ctx):
        self.i, self.ctx, self.crashes = 0, ctx, ctx["crashes"]
        self.screen = "Home"
        self.settles = 0          # settles since the last restart: Alerts loads after two
        self.weather_visits = 0
        self.today_used = False   # Home's "Today 7°" reads "Today 9°" once Today has been shown
        self.news_used = False    # Home's "News 5" reads "News 6" a row lower once News has been shown, Sign out above
        self.feed_used = False    # Home's "Feed" leads to Alerts once Feed has been shown
        self.shop_visits = 0      # Home's "Shop" leads to Alerts once Shop has been shown twice
        self.shop_misses = 0      # taps on Shop that led to Alerts
        self.signed_out = 0
        self.pending_shop = False
        self.stage = tempfile.mkdtemp(prefix="crawl-replay-check-stage-")
        self.log = os.devnull
        self.baseline = self.slot = self.proc = self.file = self.sock = None

    # nothing to launch, configure or relaunch
    def ensure(self):
        pass

    def fresh_start(self):
        pass

    def configure(self, combo):
        pass

    def from_launch_data(self):
        return False

    def quit(self):
        pass

    def buttons(self):
        """(label, target, works) of the current screen, top to bottom."""
        s = self.screen
        if s == "Home":
            news = [("Sign out", "SignedOut", True), ("News 6", "News", True)] if self.news_used else [("News 5", "News", True)]
            return [("Weather", "Weather", True), ("Alerts", "Alerts", self.settles >= 2),
                    ("Today 9°" if self.today_used else "Today 7°", "Today", True),
                    ("Feed", "Alerts" if self.feed_used else "Feed", True),
                    ("Shop", "Shop" if self.shop_visits < 2 else "Alerts", True)] + news
        if s == "Weather":
            return [("Forecast", "Forecast", True), (f"Ski {self.weather_visits}°", "Resorts", True), ("Refresh", "Weather", True)]
        return {"Alerts": [("Alert 1", "AlertDetail", True)], "Forecast": [("Day 1", "Day", True)],
                "Resorts": [("Resort A", "Resort", True)], "Today": [("Hourly", "Hourly", True)],
                "News": [("Story", "Story", True)], "Feed": [("Article", "Article", True)],
                "Shop": [(f"Item {k}", "Item", True) for k in range(1, 9)]}.get(s, [])

    def go(self, target):
        if self.screen == "Home" and target == "Alerts" and self.shop_visits >= 2 and self.pending_shop:
            self.shop_misses += 1
        self.screen = target
        self.shop_visits += target == "Shop"
        if target == "Weather":
            self.weather_visits += 1
        self.today_used |= target == "Today"
        self.news_used |= target == "News"
        self.feed_used |= target == "Feed"
        self.signed_out += target == "SignedOut"

    def tree(self):
        recs = ["0\tFrameLayout\t\tv\t0,0,800,1600\t\t\t", f"1\tTextView\t{self.screen}\tv\t0,0,800,100\t{self.screen}\t\t"]  # the id: a structure per screen
        if self.screen == "Weather":  # live data: another structure at every visit
            recs += [f"1\tRow{self.weather_visits}\t\tv\t0,100,800,190\t\t\t"]
        for k, (label, _, _) in enumerate(self.buttons()):
            top = 200 + 200 * k
            recs.append(f"1\tButton\t\tvc\t0,{top},800,{top + 150}\t{label}\t\t")
        return "\x1e".join(recs)

    def say(self, cmd):
        if cmd.startswith("settle"):
            self.settles += 1
            return "settled"
        if cmd == "activity":
            return "dev.example.Main"
        if cmd == "nodes tree":
            return self.tree()
        if cmd.startswith("restart"):
            self.screen, self.settles = "Home", 0
            return "ok"
        if cmd.startswith("tap-text "):
            for label, target, works in self.buttons():
                if label == cmd[len("tap-text "):] and works:
                    self.pending_shop = label == "Shop"
                    self.go(target)
                    return "ok"
            return f"not found: {cmd[len('tap-text '):]}"
        if cmd.startswith("tap "):
            x, y = (int(v) for v in cmd.split()[1:3])
            for k, (label, target, works) in enumerate(self.buttons()):
                if 200 + 200 * k <= y < 350 + 200 * k and works:
                    self.pending_shop = label == "Shop"
                    self.go(target)
            return "ok"
        if cmd.startswith("shot "):
            with open(cmd.split()[1], "wb") as f:
                f.write(self.screen.encode())
            return "ok"
        return "ok"  # clock, pick cancel


def loading():
    """A quiet frame can be a placeholder. A tap there goes to the wrong detail."""
    class Feed(StandIn):
        reads = wrong = 0
        ready_after = 2
        transitioning = False

        def tree(self):
            if self.screen == "Loading":
                self.reads += 1
                if self.reads <= self.ready_after:
                    return "0\tProgressBar\t\tv\t0,0,800,1600\t\t\t"
                self.screen = "Ready"
            if self.screen == "Updating":
                self.reads += 1
                return f"0\tButton\t\tvc\t0,0,800,200\tRow {min(self.reads, 3)}\t\t"
            return super().tree()

        def say(self, cmd):
            if cmd == "tap-text Feed":
                self.screen, self.reads = "Loading", 0
                return "ok"
            if cmd == "tap 400 275":
                self.wrong += self.screen != "Ready" or self.transitioning
                self.screen = "Detail" if self.screen == "Ready" else "Other"
                return "ok"
            if cmd.startswith("settle") and self.screen == "Ready":
                self.transitioning = False
            if cmd.startswith("settle") and self.screen == "Loading":
                return "error: not settled (tree stable): a frame is wanted"
            if cmd.startswith(("ui-tree", "wait-tree")):
                return "dev.example.Main\x1d" + self.tree()
            return super().say(cmd)

    inst = Feed({"explore_fast": True, "crashes": [], "stable_ms": 0, "unsettled": set(), "lock": threading.Lock()})
    try:
        inst.screen = "Ready"
        ready = inst.observe()["id"]
        inst.screen = "Detail"
        detail = inst.observe()["id"]
        inst.step("tap-text Feed")
        check(inst.observe()["id"] == ready, "two quiet reads of a loading indicator do not become a saved destination")
        path = {"start": None, "steps": ["tap-text Feed", "tap 400 275"]}
        for busy, native in ((False, True), (True, True), (False, False)):
            inst._has_wait_tree = native
            inst.ctx["unsettled"] = {ready} if busy else set()
            inst.reach(path, waypoints=[ready, detail], explore_fast=True)
            check(not inst.wrong and inst.observe()["id"] == detail,
                  f"a coordinate waits for the saved waypoint (unsettled={busy}, wait-tree={native})")
        inst.transitioning = True
        inst.reach(path, waypoints=[ready, detail], explore_fast=True, patient=True)
        check(not inst.wrong, "a patient replay lets the intermediate transition finish before tapping")
        inst.screen, inst.reads = "Updating", 0
        check(inst.observe()["recs"][0].text == "Row 3", "a list's changing controls matter even with the same structure")
        inst.ready_after = 8
        inst.step("tap-text Feed")
        check(inst.observe()["id"] != ready and inst.reads == 4, "a permanent progress bar does not stall the walk")
    finally:
        os.rmdir(inst.stage)


def recycling():
    """An isolated worker is replaced between paths, without treating the limit as an app write."""
    class Worker(StandIn):
        fresh_start = crawl.Instance.fresh_start
        from_launch_data = crawl.Instance.from_launch_data
        generation = 1
        retired = False

        def changed_files(self):
            return []

        def quit(self, fast=False):
            self.retired = True

        def launch(self):
            assert self.retired
            self.generation += 1
            self.warm_restarts = 0

    ctx = {"crashes": [], "fresh": True, "explore_fast": True, "lock": threading.Lock(),
           "relaunches": [0], "relaunch_files": {}}
    inst = Worker(ctx)
    try:
        inst.warm_restarts = crawl.MAX_WARM_RESTARTS - 1
        inst.fresh_start()
        check(not inst.retired, "an isolated process below the restart limit is reused")
        inst.warm_restarts += 1
        for key, off in (("keep_state", True), ("explore_fast", False), ("record_deps", True), ("autofill", True)):
            ctx[key] = off
            inst.fresh_start()
            check(not inst.retired, f"no forced replacement with {key}={off}")
            ctx[key] = not off
        inst.fresh_start()
        inst.fresh_start()
        check(inst.generation == 2 and ctx["recycles"] == 1 and ctx["relaunches"] == [1] and not ctx["relaunch_files"],
              "a long isolated walk starts a new process once and records no spurious data change")
    finally:
        os.rmdir(inst.stage)


def return_crash():
    """An app can crash on Back after the forward action has already reached its destination."""
    class ReturnCrash(StandIn):
        def say(self, cmd):
            if cmd == "back" and self.screen == "Weather":
                raise crawl.Gone({"kind": "crash", "detail": "detached fragment", "exit": 10, "after": cmd})
            return super().say(cmd)

    with tempfile.TemporaryDirectory(prefix="crawl-return-") as out:
        args = crawl.parse(["stand-in.apk", "--out", out, "-j", "1", "--max-depth", "1", "--stable-ms", "0"])
        ex = crawl.Explorer("new", "stand-in.apk", args, out, [])
        ex.instances = [ReturnCrash(ex.ctx)]
        try:
            ex.explore()
            crashes = [f for f in ex.findings if f["kind"] == "crash"]
            check(len(crashes) == 1 and crashes[0]["path"]["steps"] == ["tap-text Weather", "back"],
                  "a crash while returning has its own path", str(crashes)[:200])
            check(any(e["action"] == "Weather" and e["to"] in ex.screens for e in ex.edges),
                  "a crash on Back preserves the observed forward edge")
        finally:
            ex.close()


def walked(app, **ctx):
    """[app], a class of stand-in, walked: (the explorer, its screens by title, the instance)."""
    out = tempfile.mkdtemp(prefix="crawl-replay-check-")
    args = crawl.parse(["stand-in.apk", "--out", out, "-j", "1", "--max-depth", "6", "--stable-ms", "0"])
    ex = crawl.Explorer("new", "stand-in.apk", args, out, [])
    ex.ctx.update(patience_s=0, stable_ms=0, **ctx)
    inst = app(ex.ctx)
    ex.instances = [inst]
    try:
        ex.explore()
    finally:
        ex.close()
    titles = {}
    for sid in ex.order:
        titles.setdefault(ex.screens[sid]["title"], []).append(ex.screens[sid])
    return ex, titles, inst


class Small(StandIn):
    """A stand-in of a few buttons: {screen: [(label, screen it leads to)]}."""
    app = {}

    def buttons(self):
        return [(label, target, True) for label, target in self.app.get(self.screen, [])]

    def say(self, cmd):
        if cmd.startswith(("ui-tree", "wait-tree")):
            return "dev.example.Main\x1d" + self.tree()
        return super().say(cmd)


def lost_taps():
    """A list drops taps until it has stopped moving, which its tree does not show."""
    class List(Small):
        app = {"Home": [("Files", "Files")], "Files": [("Readme", "Readme"), ("Nothing", "Files")], "Readme": [("Raw", "Raw")]}
        still, dropped, sent = True, 0, 0

        def say(self, cmd):
            if cmd.startswith("settle"):
                if "tree" in cmd and not self.still:
                    return "error: not settled after 90 ms (tree stable): a frame is wanted"
                self.still = True
            if cmd.startswith("restart"):
                self.still = True
            if cmd.startswith("tap"):
                self.sent += "Nothing" in cmd
                if not self.still:
                    self.dropped += 1
                    return "ok"
                reply = super().say(cmd)
                self.still = self.screen != "Files"
                return reply
            return super().say(cmd)

    ex, titles, inst = walked(List)
    failed = [e for e in ex.edges if e["to"] == "FAILED"]
    check(inst.dropped and "Readme" in titles and "Raw" in titles, "a tap lost on a moving list is sent again: what is behind it is found",
          f"{inst.dropped} dropped, {list(titles)}")
    check(not failed and not any(s.get("flaky") for s in ex.screens.values()), "and its path replays", str(failed)[:300])
    check(ex.doc().get("taps_repeated", 0) > 0, "a replay's repeated taps are counted in crawl.json")
    check(inst.sent <= 2, "a control that does nothing is tapped twice at most", str(inst.sent))


def fading():
    """Back from a tab: the tree is Home's at once, and the tab, still fading out over it, takes the taps."""
    class Tabs(Small):
        app = {"Home": [("Tab", "Tab"), ("Avatar", "Profile")], "Tab": [("Sort", "Sorted"), ("Row", "Repo")], "Profile": [("Bio", "Bio")]}
        over, stolen = None, 0

        def say(self, cmd):
            if cmd.startswith("restart") or cmd.startswith("settle") and "tree" not in cmd:
                self.over = None
            if cmd == "back" and self.screen == "Tab":
                self.over, self.screen = "Tab", "Home"
                return "ok"
            if cmd.startswith("tap-text ") and self.over:
                k = [label for label, _, _ in self.buttons()].index(cmd[len("tap-text "):])
                self.stolen += 1
                self.go(self.app[self.over][k][1])
                self.over = None
                return "ok"
            return super().say(cmd)

    ex, titles, inst = walked(Tabs)
    avatar = [e["to"] for e in ex.edges if e["action"] == "Avatar"]
    check(not inst.stolen and "Profile" in titles and avatar == [titles["Profile"][0]["id"]] and "Bio" in titles,
          "after Back the next control is tapped once the screen that was left is gone", f"{inst.stolen} stolen, {list(titles)}, {avatar}")
    check(not any(s.get("flaky") for s in ex.screens.values()), "and no screen is left with a path of another")


def covered():
    """The same on the way in: the tab is read as shown while the screen it was opened from still takes the taps."""
    class Tabs(Small):
        app = {"Home": [("Tab", "Tab"), ("Avatar", "Profile")], "Tab": [("Sort", "Sorted"), ("Row", "Repo")], "Profile": [("Bio", "Bio")]}
        over = None

        def say(self, cmd):
            if cmd.startswith("restart") or cmd.startswith("settle") and "tree" not in cmd:
                self.over = None
            if cmd.startswith("tap-text ") and self.over:
                k = [label for label, _, _ in self.buttons()].index(cmd[len("tap-text "):])
                target, self.over = self.app[self.over][k][1], None
                self.go(target)
                return "ok"
            before = self.screen
            reply = super().say(cmd)
            if before == "Home" and self.screen == "Tab":
                self.over = "Home"
            return reply

    ex, titles, _ = walked(Tabs)
    ids = {s["id"]: t for t, group in titles.items() for s in group}
    led = {e["action"]: ids.get(e["to"]) for e in ex.edges if ids.get(e["from"]) == "Tab"}
    check(led == {"Sort": "Sorted", "Row": "Repo"}, "a tab's controls are tapped once the screen before it is gone", str(led))


def lost_proof():
    """The replay that is to prove where a control leads loses its tap: that is not "it does nothing"."""
    class Loses(Small):
        app = {"Home": [("List", "List")], "List": [("Item", "Item")], "Item": [("More", "More")]}
        generation, warm_restarts, fresh_at_root = 1, 0, False
        fresh_start = crawl.Instance.fresh_start
        writes, lose, lost = 0, False, 0

        def from_launch_data(self):
            return True

        def data_state(self, use_cache=False):
            return {"db": {"writes": self.writes}}

        def changed_files(self):
            return []

        def launch(self):
            self.writes, self.screen, self.lose = 0, "Home", True

        def quit(self, fast=False):
            pass

        def go(self, target):
            if target == "Item" and self.lose:
                self.lose, self.lost = False, self.lost + 1
                return
            self.writes += target == "List"
            super().go(target)

    ex, titles, inst = walked(Loses)
    item = [e["to"] for e in ex.edges if e["action"] == "Item"]
    check(inst.lost and "More" in titles and item == [titles["Item"][0]["id"]],
          "a control that led somewhere and then does nothing is tried once more before that is believed", f"{inst.lost} lost, {item}, {list(titles)}")


def closed_by_scroll():
    """A dropdown over a list: the drag that would scroll it closes it. An entry of it leads back to the list."""
    class Drop(Small):
        app = {"Form": [("Owner", "Owner open"), ("Help", "Help")], "Home": [("Form", "Form")]}

        def buttons(self):
            if self.screen == "Owner open":
                return super().buttons() + [("River", "Form", True)]
            return super().buttons()

        def tree(self):
            form = self.screen in ("Form", "Owner open")
            shown, self.screen = self.screen, "Form" if form else self.screen
            recs = super().tree().split("\x1e")
            self.screen = shown
            if form:  # a list that can scroll
                recs.append("1\tScrollView\t\tsv\t0,100,800,1600\t\t\t")
            if shown == "Owner open":
                recs += ["0\tFrameLayout\t\tv\t0,1200,800,1400\t\t\t", "1\tTextView\t\tvc\t0,1200,800,1350\tRiver\t\t"]
            return "\x1e".join(recs)

        def say(self, cmd):
            if cmd.startswith(("drag ", "fast-drag ")) and self.screen == "Owner open":
                self.screen = "Form"
                return "ok"
            return super().say(cmd)

    ex, _, _ = walked(Drop)
    owner = {e["from"]: e["to"] for e in ex.edges if e["action"] == "Owner"}
    river = [(e["from"], e["to"]) for e in ex.edges if e["action"] == "River"]
    check(len(river) == 1 and river[0][0] != river[0][1] and owner.get(river[0][1]) == river[0][0],
          "a dropdown that a drag closes is not the screen under it: its entry leads back there", f"{river} {owner}")


def late_answers():
    """A tap whose answer comes while the walk waits for rest is not sent again on the screen it led to; nor is one that
    brought up a label, or wrote something."""
    class Late(Small):
        app = {"Home": [("Open", "Detail"), ("Tip", "Home"), ("Save", "Home")], "Detail": [("Danger", "Wrong")]}
        waiting, tip, saves, tips = False, False, 0, 0
        generation, warm_restarts, fresh_at_root = 1, 0, False

        def from_launch_data(self):
            return True

        def data_state(self, use_cache=False):
            return {"saves": self.saves}

        def changed_files(self):
            return []

        def tree(self):
            return super().tree() + ("\x1e0\tFrameLayout\t\tv\t300,1500,500,1580\t\t\t\x1e1\tTextView\t\tv\t310,1510,490,1570\tA tip\t\t" if self.tip else "")

        def say(self, cmd):
            if cmd.startswith("restart"):
                self.waiting = self.tip = False
            if cmd.startswith("settle") and "tree" in cmd:
                return "error: not settled after 90 ms (tree stable): a frame is wanted"
            if cmd.startswith("settle") and self.waiting:
                self.waiting, self.screen = False, "Detail"
            if cmd.startswith("wait-tree") and self.waiting:
                return "dev.example.Main\x1d" + self.tree()
            if cmd == "tap-text Open" and self.screen == "Home":
                self.waiting = True
                return "ok"
            if cmd == "tap-text Tip" and self.screen == "Home":
                self.tip, self.tips = True, self.tips + 1
                return "ok"
            if cmd == "tap-text Save" and self.screen == "Home":
                self.saves += 1
                return "ok"
            return super().say(cmd)

    ex, titles, inst = walked(Late)
    opened = [e["to"] for e in ex.edges if e["action"] == "Open"]
    check("Detail" in titles and opened == [titles["Detail"][0]["id"]], "an answer that comes late is where the control leads", str(opened))
    check(inst.tips == 1, "a tap that brought up a label is not sent again", str(inst.tips))
    check(inst.saves == 1, "nor one that wrote to the app's data", str(inst.saves))


def written_data():
    """What a control leads to is told from launch data: History shows a visit only after another replay made one."""
    class Visits(Small):
        app = {"Home": [("Repo", "Repo"), ("History", "History")]}
        visits = launches = 0
        generation, warm_restarts, fresh_at_root = 1, 0, False
        fresh_start = crawl.Instance.fresh_start

        def from_launch_data(self):
            return True

        def data_state(self, use_cache=False):
            return {"db": {"visits": self.visits}}

        def changed_files(self):  # navigation writes it each time, so replays go on with it (learn_defaults)
            return []

        def launch(self):
            self.visits, self.screen, self.settles = 0, "Home", 0
            self.launches += 1

        def quit(self, fast=False):
            pass

        def buttons(self):
            if self.screen == "History" and self.visits:
                return [("Visited repo", "Repo", True)]
            return super().buttons()

        def go(self, target):
            self.visits += target == "Repo"
            super().go(target)

    ex, titles, inst = walked(Visits)
    history = titles.get("History") or []
    check(len(history) == 1 and not history[0]["actions"] and not history[0].get("flaky"),
          "a screen first seen with another replay's data is read again from launch data", str(history)[:300])
    check(not [e for e in ex.edges if e["to"] == "FAILED"] and inst.launches, "no control is tried on data its path does not make")


def unproved():
    """Launch data cannot be replayed to the source again: the control did lead somewhere, and is no failure."""
    class Fails(Small):
        app = {"Home": [("List", "List")], "List": [("Item", "Item")], "Item": []}
        generation, warm_restarts, fresh_at_root = 1, 0, False
        fresh_start = crawl.Instance.fresh_start
        writes, forced = 0, False

        def from_launch_data(self):
            return True

        def data_state(self, use_cache=False):
            return {"db": {"writes": self.writes}}

        def changed_files(self):
            return []

        def launch(self):
            self.writes, self.screen, self.forced = 0, "Home", True

        def quit(self, fast=False):
            pass

        def go(self, target):
            if self.forced and target == "List":  # from launch data the list is not there any more
                target = "Empty"
            self.writes += target == "List"
            super().go(target)

    ex, titles, inst = walked(Fails)
    item = [e for e in ex.edges if e["action"] == "Item"]
    check("Item" in titles and item and item[0]["to"] == titles["Item"][0]["id"] and "not from launch data" in item[0].get("note", ""),
          "a control seen to lead to a screen is not FAILED because the replay that should prove it is", str(item)[:300])


def grows():
    """A row that becomes a control a moment after two equal reads: one screen, not two."""
    class Late(Small):
        app = {"Home": [("People", "People")], "People": [("Ann", "Ann")]}
        reads = 0

        def tree(self):
            if self.screen != "People":
                self.reads = 0
                return super().tree()
            self.reads += 1
            return super().tree() if self.reads > 3 else super().tree().replace("\tvc\t", "\tv\t")

    ex, titles, _ = walked(Late)
    check(len(titles.get("People") or []) == 1 and "Ann" in titles, "a screen that is still filling in is not kept as one of its own",
          str({k: len(v) for k, v in titles.items()}))


def not_alike():
    """Two screens with a bottom bar of unlabeled buttons share no control by that."""
    ex = object.__new__(crawl.Explorer)
    ex.skip_re = crawl.re.compile(crawl.DEFAULT_SKIP, crawl.re.I)

    def screen(*labels):
        bar = [f"1\tButton\t\tvc\t{100 * k},1500,{100 * k + 80},1580\t\t\t" for k in range(5)]
        return crawl.parse_tree("\x1e".join(["0\tFrameLayout\t\tv\t0,0,800,1600\t\t\t"] + bar + [
            f"1\tButton\t\tvc\t0,{100 * k},800,{100 * k + 90}\t{t}\t\t" for k, t in enumerate(labels)]))
    check(not ex.alike(screen("Issue 1", "Issue 2"), screen("Edit", "Close")), "a shared bar does not make another screen pass for a flaky one")
    check(not ex.alike(screen("A", "B", "C", "D"), screen("A", "X", "Y")), "nor one control in four")
    check(ex.alike(screen("Ski 3°", "Forecast"), screen("Ski 4°", "Forecast", "Alert")), "the same controls with other numbers do")


def main():
    lost_taps()
    fading()
    covered()
    lost_proof()
    closed_by_scroll()
    late_answers()
    written_data()
    unproved()
    grows()
    not_alike()
    loading()
    return_crash()
    recycling()
    out = tempfile.mkdtemp(prefix="crawl-replay-check-")
    args = crawl.parse(["stand-in.apk", "--out", out, "-j", "1", "--max-depth", "6", "--stable-ms", "0"])
    ex = crawl.Explorer("new", "stand-in.apk", args, out, [])
    ex.ctx.update(patience_s=0, stable_ms=0)
    ex.instances = [StandIn(ex.ctx)]
    try:
        ex.explore()
        weather = [ex.screens[i] for i in ex.order if ex.screens[i]["title"] == "Weather"]
        if weather:
            ex.capture_task(ex.instances[0], (weather[0], [dict(crawl.DEFAULT_COMBO)]))
    finally:
        ex.close()
    titles = {}
    for sid in ex.order:
        titles.setdefault(ex.screens[sid]["title"], []).append(ex.screens[sid])
    print("screens: " + ", ".join(f"{sid} ({ex.screens[sid]['title']}{', flaky' if ex.screens[sid].get('flaky') else ''})"
                                  for sid in ex.order))

    def one(title):
        return (titles.get(title) or [None])[0]

    alerts = one("Alerts")
    check(alerts is not None and not alerts.get("flaky"), "a step that fails until data loads is tried again: Alerts is reached, not flaky")
    check(one("AlertDetail") is not None, "Alerts' detail is found")
    weather = titles.get("Weather") or []
    check(len(weather) == 1, "Weather is one screen, whatever its data (Refresh leads back to it)", str([s["id"] for s in weather]))
    w = weather[0] if weather else {}
    check(bool(w.get("flaky")), "Weather, whose replay never reaches its first structure, is marked flaky", str(w.get("flaky")))
    check({"Forecast", "Refresh"} <= {a["label"] for a in w.get("actions", [])}, "Weather's controls are still listed",
          str(w.get("actions")))
    for t in ("Forecast", "Day", "Resorts", "Resort"):
        check(one(t) is not None, f"{t}, under the flaky Weather, is found")
    flaky = [f for f in ex.findings if f["kind"] == "flaky"]
    check(any(w.get("id", "?") in f["detail"] for f in flaky), "a flaky finding names Weather", str(flaky)[:400])
    today = one("Today")
    check(today is not None and bool(today.get("flaky")), "Today, whose label changed, is marked flaky",
          str(today and today.get("flaky")))
    check(one("Hourly") is not None, "Hourly, behind Today, is found by the tap's coordinates")
    refresh = [e for e in ex.edges if e["action"] == "Refresh"]
    check(bool(refresh) and all(e["to"] == w.get("id") for e in refresh), "Refresh is an edge back to Weather",
          str(refresh))
    check(ex.instances[0].signed_out == 0, "Sign out, now at News' old place, is never tapped",
          f"tapped {ex.instances[0].signed_out} times")
    news = one("News")
    check(news is not None and bool(news.get("flaky")) and one("Story") is None,
          "News, whose label and place changed, is flaky and not explored on another control", str(news))
    feed = one("Feed")
    feed_edges = [e for e in ex.edges if feed and e["from"] == feed["id"]]
    check(feed is not None and bool(feed.get("flaky")) and not feed_edges,
          "Feed, whose path now leads to Alerts, is flaky and Alerts' controls are not taken for its", str(feed_edges))
    shop = one("Shop")
    shop_edges = [e for e in ex.edges if shop and e["from"] == shop["id"]]
    not_tried = [e for e in shop_edges if "not tried" in (e.get("note") or "")]
    misses = ex.instances[0].shop_misses
    # the first control is tried in place after Shop is listed, the next ARRIVE_MISSES miss, the rest are not tried
    check(shop is not None and len(shop_edges) == 8 and len(not_tried) == 8 - 1 - crawl.ARRIVE_MISSES,
          "Shop, found and then missed by its path, lists its eight controls, the rest marked not tried",
          f"{len(shop_edges)} edges, {len(not_tried)} not tried: {[e.get('note') for e in shop_edges][:3]}")
    # a miss replays the path up to three times (exact, then where it leads now), and the screen's first once more from
    # launch data; without the stop, 19 here
    check(misses <= 3 * crawl.ARRIVE_MISSES + 2, "Shop's path is not replayed for each of its controls once it misses",
          f"{misses} replays landed on Alerts instead")
    check(any(shop and f["detail"].startswith(f"{shop['id']}: controls not tried") for f in ex.findings),
          "a flaky finding says Shop's controls were not tried")
    caps = w.get("captures") or {}
    check(len(caps) == 1 and os.path.exists(os.path.join(out, next(iter(caps.values())))),
          "the flaky Weather is captured where its path leads now", str(caps))
    deterministic()
    slow_drags()
    unlisted()
    if failures:
        print(f"{len(failures)} check(s) failed")
        sys.exit(1)
    print("all checks passed")


class SlowDrag(Small):
    """A list longer than its screen, on a machine so slow that a real-time drag outlives the walk's settles: [late]
    is how many of them give up while the finger is down, per drag (the last value for the ones after). A row cut at an
    edge has fewer controls, so the list seen half way is another structure than where the drag ends."""
    late = (0,)
    more = ()       # rows of this build that lead to a screen of their own
    renamed = ()    # rows whose Open is called View in this build
    ROWS = 18
    DRAG, HALF, END = 700, 230, 1400  # what a drag scrolls, how far it is while under way, and the end of the list

    def __init__(self, ctx):
        super().__init__(ctx)
        self.at, self.to, self.down, self.drags, self.left, self.midway = 0, 0, False, 0, 0, 0

    def rows(self):
        """(top, bottom, label, target) of what shows of each row, and of the two controls in it."""
        for k in range(self.ROWS):
            top = 200 + 150 * k - self.at
            if top + 150 <= 200 or top >= 1500:
                continue
            yield max(200, top), min(1500, top + 150), f"Row {k}", "Home"
            for y, name in ((top + 10, "Save"), (top + 90, "Open")):
                if y >= 200 and y + 50 <= 1500:
                    if name == "Open" and k in self.renamed:
                        yield y, y + 50, f"View {k}", "Detail"
                        continue
                    target = "Home" if name == "Save" else f"Extra{k}" if k in self.more else "Detail"
                    yield y, y + 50, f"{name} {k}", target

    def tree(self):
        if self.screen != "Home":
            return super().tree()
        out = ["0\tFrameLayout\t\tv\t0,0,800,1600\t\t\t", "1\tScrollView\tlist\tvs\t0,200,800,1500\t\t\t"]
        for top, bottom, label, _ in self.rows():
            row = label.startswith("Row")
            out.append(f"{2 if row else 3}\t{'View' if row else 'Button'}\t\tvc\t{0 if row else 600},{top},800,{bottom}\t{label}\t\t")
        return "\x1e".join(out)

    def say(self, cmd):
        if self.down:
            if cmd.startswith("settle") and self.left:
                self.left -= 1
                return "error: not settled after 6000 ms: input queued"
            if cmd.startswith(("ui-tree", "nodes")):
                self.midway += 1
            else:  # this settle saw the finger lift; other input waits for it
                self.down, self.at = False, self.to
        if cmd.startswith("drag "):
            self.left = self.late[min(self.drags, len(self.late) - 1)]
            self.drags += 1
            self.down, self.to = True, min(self.at + self.DRAG, self.END)
            self.at = min(self.at + self.HALF, self.END)
            return "ok"
        if cmd.startswith("restart"):
            self.at = 0
        elif cmd.startswith("tap") and self.screen == "Home":
            hit = [t for t in self.rows() if t[2] == cmd[len("tap-text "):]] if cmd.startswith("tap-text ") else \
                [t for t in self.rows() if t[0] <= int(cmd.split()[2]) < t[1] and (int(cmd.split()[1]) >= 600 or t[2][0] == "R")]
            if hit:
                self.go(min(hit, key=lambda t: t[1] - t[0])[3])
            return "ok"
        return super().say(cmd)


def walk_two(new, base):
    """The walks of two builds as `--base` does them; [new] and [base] are what each stand-in sets of SlowDrag."""
    with tempfile.TemporaryDirectory(prefix="crawl-replay-check-base-") as out:
        args = crawl.parse(["stand-in.apk", "--out", out, "--base-option=--dark", "-j", "2", "--max-depth", "1", "--stable-ms", "0"])
        walks = []
        for name, sets in (("new", new), ("base", base)):
            ex = crawl.Explorer(name, "stand-in.apk", args, out, [])
            ex.ctx.update(patience_s=0, stable_ms=0)
            app = type("App", (SlowDrag,), sets)
            ex.instances = [app(ex.ctx), app(ex.ctx)]
            ex.explore()
            walks.append(ex)
        pairs = crawl.pair_builds(*walks, args)
        for ex in walks:
            ex.close()
            for inst in ex.instances:
                os.rmdir(inst.stage)
        return walks, pairs


def slow_drags():
    """Two builds walked as `--base` does (real-time drags), the machine slow at different moments: #1593."""
    def compare(late_new, late_base, more_new=(), more_base=()):
        walks, pairs = walk_two({"late": late_new, "more": more_new}, {"late": late_base, "more": more_base})
        return walks, [(p["status"], (walks[0].screens.get(p["id"]) or walks[1].screens.get(p["base"]))["title"])
                       for p in pairs if p["status"] != "same"]

    def scrolled(ex):
        return sorted((e["action"], ex.screens[e["to"]]["title"] if e["to"] in ex.screens else e["to"])
                      for e in ex.edges if any(s.startswith("drag") for s in e["steps"]))

    (quick, _), differ = compare((0,), (0,))
    want = scrolled(quick)
    check(not differ and ("Open 12", "Detail") in want and len(quick.screens) == 2,
          "a scrolled list compared with itself: the same two screens, controls below the fold tried", f"{differ} {want}")
    for late_new, late_base, when in (((1, 0), (0,), "of the new build"), ((0,), (3, 0), "of the base"),
                                      ((2,), (1, 0, 4, 0), "of both, and of replays")):
        walks, differ = compare(late_new, late_base)
        check(not differ and all(len(ex.screens) == 2 for ex in walks),
              f"drags that outlive their settle in the walk {when} make no new or gone screen", str(differ))
        check(all(scrolled(ex) == want for ex in walks), "and the same controls below the fold are tried, leading where they did",
              str([scrolled(ex) for ex in walks])[:400])
        check(not any(i.midway for ex in walks for i in ex.instances), "and nothing is read with the finger down")
    _, differ = compare((1, 0), (0,), more_new=(12,))
    check(differ == [("new", "Extra12")], "a screen only the new build has, behind a row below the fold, is new", str(differ))
    _, differ = compare((0,), (1, 0), more_base=(12,))
    check(differ == [("gone", "Extra12")], "one only the base has is gone", str(differ))

    keep, crawl.DRAG_MAX_S = crawl.DRAG_MAX_S, 0
    try:
        (stuck, _), _ = compare((99,), (0,))
    finally:
        crawl.DRAG_MAX_S = keep
    check(len(stuck.screens) == 2 and not scrolled(stuck)
          and any("below the fold were not all listed" in f["detail"] for f in stuck.findings),
          "a drag that never ends is given up with a finding, and no structure is taken from it",
          f"{list(stuck.screens)} {stuck.findings}"[:400])
    home = stuck.order[0]
    unlisted = [[x for x in ex.incomplete if "below the fold" in x] for ex in (stuck, quick)]
    check(stuck.partial == {home} and len(unlisted[0]) == 1 and home in unlisted[0][0] and not quick.partial
          and not unlisted[1], "and that walk says it is incomplete there, where one with every drag done does not",
          f"{stuck.partial} {stuck.incomplete} {quick.partial} {quick.incomplete}")


def unlisted():
    """What is said to differ on a list that one walk could not scroll to its end: what that walk did not read is unknown, what
    both read, and all of a list both read to its end, is compared. `--base` (its page too) and `--diff-seed`."""
    full, stuck = {"late": (0,)}, {"late": (99,)}

    def seen(new, base):
        """{mode: (controls +, controls -, routes +, routes -, routes moved)} of the list, and what else the modes say."""
        (n, b), pairs = walk_two(new, base)
        home = n.order[0]
        nd, bd = n.doc(), b.doc()
        ui = crawl.ui_diff(b.screens[home], n.screens[home], controls=home in b.explored and home in n.explored)
        page = {"screens": nd["screens"], "edges": nd["edges"], "unexplored": nd["unexplored"], "compare": pairs, "combos": [],
                "partly_explored": nd.get("partly_explored"), "base_screens": bd["screens"], "base_edges": bd["edges"],
                "base_unexplored": bd["unexplored"], "findings": []}
        data = appmap.map_data(page)
        ids = [x["id"] for x in data["nodes"]]

        def labels(d):
            c = (d or {}).get("controls") or {}
            return ({y for _, y in c.get("replaced", [])} | set(c.get("added", [])),
                    {x for x, _ in c.get("replaced", [])} | set(c.get("removed", [])))

        def routes(r):
            return tuple({e["action"] for e in r[k] if e["from"] == home} for k in ("added", "removed", "retargeted"))
        moves = [m for m in data["moves"] if ids[m["from"]] == home]
        moved = ({m["action"] for m in moves if m["kind"] in ("added", "renamed")},
                 {m.get("old", m["action"]) for m in moves if m["kind"] in ("removed", "renamed")},
                 {m["action"] for m in moves if m["kind"] == "moved"})
        with tempfile.TemporaryDirectory(prefix="crawl-replay-check-seed-") as out:
            doc = {"combos": [], "findings": []}
            sc = crawl.SeedCompare(n, bd, out, doc, n.args, out)
            sc.finish(None)
        pair = next(p for p in doc["compare"] if p["id"] == home)
        far = {data["nodes"][i]["t"] for i in range(len(ids)) if data["nodes"][i].get("far")}
        return {"base": (*labels(ui), *moved), "seed": (*labels(pair.get("ui_diff")), *routes(doc["edge_changes"])),
                "pair": pair, "far": far, "screens": {s["title"]: s for s in nd["screens"]}, "base_screen": b.screens[home],
                "apart": {p["status"] for p in pairs} - {"same"}}
    none = (set(), set(), set(), set(), set())
    both = ("base", "seed")
    keep, crawl.DRAG_MAX_S = crawl.DRAG_MAX_S, 0
    try:
        got = seen(full, full)
        check(all(got[m] == none for m in both) and got["pair"]["status"] == "same", "a list read to its end twice: no control or route differs",
              str({m: got[m] for m in both}))
        for new, base, which in ((stuck, full, "new"), (full, stuck, "base"), (stuck, stuck, "new and the base")):
            got = seen(new, base)
            check(all(got[m] == none for m in both), f"the same list cut short in the {which} walk: no control or route is said to differ",
                  str({m: got[m] for m in both})[:600])
            check(got["pair"]["status"] == ("same" if new is full else "unknown"),
                  "and --diff-seed says so when it is its own walk that could not read it", str(got["pair"])[:300])
        # Row 2 is on the first screenful, row 12 below the fold.
        differ = {"renamed": (2, 12), "more": (3, 11)}
        got = seen({**full, **differ}, full)
        want = ({"View 2", "View 12"}, {"Open 2", "Open 12"}, {"View 2", "View 12"}, {"Open 2", "Open 12"}, {"Open 3", "Open 11"})
        check(all(got[m] == want for m in both) and got["pair"]["status"] == "changed", "every real difference of a list both read to its end is told",
              str({m: got[m] for m in both})[:600])
        got = seen({**stuck, **differ}, full)
        want = ({"View 2"}, set(), {"View 2"}, set(), {"Open 3"})
        check(all(got[m] == want for m in both) and got["pair"]["status"] == "changed",
              "in a list the new walk cut short, a control only it has and a route that moved are told, one it lacks is not",
              str({m: got[m] for m in both})[:600])
        got = seen(full, {**stuck, **differ})
        want = (set(), {"View 2"}, set(), {"View 2"}, {"Open 3"})
        check(all(got[m] == want for m in both) and got["pair"]["status"] == "changed", "in one the base walk cut short, the reverse",
              str({m: got[m] for m in both})[:600])
        got = seen(stuck, {**full, "more": (12,)})
        check("gone" in got["apart"] and got["far"] == {"Extra12"}, "a screen gone behind a part that was not read is marked as one that may still be there",
              str((got["apart"], got["far"])))
        got = seen(stuck, {**full, "more": (3,)})
        check("gone" in got["apart"] and not got["far"], "one gone behind a control that was read and tried is not", str((got["apart"], got["far"])))
        got = seen({**full, "more": (12,)}, stuck)
        check("new" in got["apart"] and got["far"] == {"Extra12"}, "a new screen behind a part the base did not read may not be new", str((got["apart"], got["far"])))
        got = seen({**full, "more": (3,)}, stuck)
        check("new" in got["apart"] and not got["far"], "one behind a control the base read and tried is new", str((got["apart"], got["far"])))
    finally:
        crawl.DRAG_MAX_S = keep


def deterministic():
    """The same app walked with --deterministic: only routes that replay to the same screen are walked."""
    out = tempfile.mkdtemp(prefix="crawl-replay-check-det-")
    args = crawl.parse(["stand-in.apk", "--out", out, "-j", "1", "--max-depth", "6", "--stable-ms", "0", "--deterministic"])
    ex = crawl.Explorer("new", "stand-in.apk", args, out, [])
    ex.ctx.update(patience_s=0, stable_ms=0)
    ex.instances = [StandIn(ex.ctx)]
    try:
        ex.explore()
    finally:
        ex.close()
    titles = {}
    for sid in ex.order:
        titles.setdefault(ex.screens[sid]["title"], []).append(ex.screens[sid])
    print("--deterministic screens: " + ", ".join(f"{sid} ({ex.screens[sid]['title']}{', flaky' if ex.screens[sid].get('flaky') else ''})"
                                                  for sid in ex.order))

    def one(title):
        return (titles.get(title) or [None])[0]

    check(one("Alerts") is not None and one("AlertDetail") is not None,
          "--deterministic: a step that fails until data loads is still waited for (Alerts and its detail)")
    w = one("Weather")
    check(w is not None and bool(w.get("flaky")) and "--deterministic" in (w.get("flaky") or ""),
          "--deterministic: Weather, whose replay never reaches it, is flaky and says it was not walked", str(w and w.get("flaky")))
    for t in ("Forecast", "Resorts", "Hourly"):
        check(one(t) is None, f"--deterministic: {t}, behind a route that does not replay, is not walked")
    w_edges = [e for e in ex.edges if w and e["from"] == w["id"]]
    check(not w_edges, "--deterministic: no control of Weather is tried where its path leads now", str(w_edges)[:300])
    check(ex.instances[0].signed_out == 0, "--deterministic: Sign out is never tapped")
    check(any(w and f["kind"] == "flaky" and f["detail"].startswith(w["id"]) for f in ex.findings),
          "--deterministic: a flaky finding names Weather")


if __name__ == "__main__":
    main()
