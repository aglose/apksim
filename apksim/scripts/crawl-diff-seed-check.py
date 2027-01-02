#!/usr/bin/env python3
"""Checks --diff-seed's gone screens, `edges` section and unstable screens on a synthetic graph (no app, no instance)."""
import importlib.util
import json
import os
import subprocess
import sys
import types

spec = importlib.util.spec_from_file_location("crawl", os.path.join(os.path.dirname(os.path.abspath(__file__)), "crawl.py"))
crawl = importlib.util.module_from_spec(spec)
spec.loader.exec_module(crawl)


def scr(i, origin, parent=None, **kw):
    return dict(id=i, origin=origin, parent=parent, **kw)


def edge(f, a, t):
    return {"from": f, "action": a, "to": t}


# Seed: A (start) -> B -> D, A -> C, A -> E (unexplored by the seed), E -> F.  B and A are walked again.
seed = {"screens": [{"id": x} for x in "ABCDEF"], "unexplored": ["E"],
        "edges": [edge("A", "b", "B"), edge("A", "c", "C"), edge("A", "e", "E"), edge("B", "d", "D"), edge("E", "f", "F")]}
# New: B lost its control to D; A lost "c" and gained "g" to a new screen G; B's "x" now goes to C.
new = types.SimpleNamespace(
    explored=None, partial=set(),
    screens={"A": scr("A", "walked"), "B": scr("B", "walked", "A"), "C": scr("C", "carried", "A"),
             "D": scr("D", "carried", "B"), "E": scr("E", "carried", "A"), "F": scr("F", "carried", "E"),
             "G": scr("G", "walked", "A")},
    edges=[edge("A", "b", "B"), edge("A", "e", "E"), edge("A", "g", "G"), edge("B", "x", "C"), edge("E", "f", "F")])
lost = crawl.lost_carried(new, seed)
assert lost == {"D": "gone"}, lost
# C is reached through B's new "x" edge, F through E.
ed = crawl.compare_edges(new, seed)
assert [e["action"] for e in ed["added"]] == ["g", "x"], ed
assert [(e["action"], e["base_to"]) for e in ed["removed"]] == [("c", "C"), ("d", "D")], ed
assert ed["retargeted"] == [], ed
# E's only way in was A, walked again, which no longer leads to it: gone. F's was E, which the seed never explored.
new.edges = [e for e in new.edges if e["to"] != "E"] + [edge("A", "b2", "B")]
lost = crawl.lost_carried(new, seed)
assert lost.get("E") == "gone" and lost.get("F") == "unknown", lost  # the seed never explored E: its way on to F is unknown
seed["unexplored"] = []
lost = crawl.lost_carried(new, seed)
assert lost.get("E") == "gone" and lost.get("F") == "gone" and lost.get("D") == "gone", lost
# A retarget.
new.edges.append(edge("B", "y", "G")); seed["edges"].append(edge("B", "y", "C"))
assert crawl.compare_edges(new, seed)["retargeted"] == [{"from": "B", "action": "y", "to": "G", "base_to": "C"}]
# A walked screen whose walk was cut short says nothing about what it led to.
new.explored = {"A", "G"}  # B was not explored
assert crawl.lost_carried(new, seed).get("D") == "unknown"
new.explored = {"A", "B", "G"}; new.partial = {"B"}
assert crawl.lost_carried(new, seed).get("D") == "unknown"
# --diff-controls none never reads every control: nothing is gone for sure, and removed edges are not listed.
new.partial = set(); new.diff_controls = "none"
assert set(crawl.lost_carried(new, seed).values()) == {"unknown"}
ed = crawl.compare_edges(new, seed)
assert ed["removed"] == [] and ed.get("note"), ed
# A transition a budget kept from being followed: what that screen led to is unknown.
new.diff_controls = "changed"; new.edges.append(edge("B", "z", None))
assert crawl.lost_carried(new, seed).get("D") == "unknown"

# What a screen the seed never explored leads to is news to the seed, not to the app: no transition of it is "added", and
# its controls, read for the first time, are not compared.
seed3 = {"screens": [{"id": "A"}, {"id": "U"}, {"id": "V"}], "unexplored": ["U"], "edges": [edge("A", "u", "U")]}
new3 = types.SimpleNamespace(explored={"A", "U"}, partial=set(), dropped={},
                             screens={"A": scr("A", "walked"), "U": scr("U", "walked", "A"), "V": scr("V", "walked", "U")},
                             edges=[edge("A", "u", "U"), edge("U", "v", "V")])
ed = crawl.compare_edges(new3, seed3)
assert ed["added"] == [] and ed["removed"] == [], ed
old_ui = {"title": "T", "texts": ["a"], "actions": []}
new_ui = {"title": "T", "texts": ["a"], "actions": [{"label": "Go", "cmd": "tap-text Go", "kind": "control"}]}
assert (crawl.ui_diff(old_ui, new_ui) or {}).get("controls"), "a control added is a change"
assert not (crawl.ui_diff(old_ui, new_ui, controls=False) or {}).get("controls"), "controls one side never read were compared"

# --diff-seed variant protection: a PR change on a carried child screen must NOT be silently collapsed
# into the old carried screen, while a known seed variant alias or non-protected variant still collapses.
import re, threading
ex = object.__new__(crawl.Explorer)
ex.dedup_variants = True
ex.args = types.SimpleNamespace(diff_seed=True)
ex.lock = threading.Lock()
ex.skip_re = re.compile(crawl.DEFAULT_SKIP, re.I)
ex.screens = {"P": scr("P", "walked"), "C": scr("C", "carried", "P")}
ex.order = ["P", "C"]
ex.variant_aliases = {"V_OLD": "C"}
ex.seed_edges_by_from = {"P": [{"from": "P", "cmd": "tap-text Child", "to": "C", "note": ""},
                               {"from": "P", "cmd": "tap-text Row2", "to": "C", "note": "variant of C"}]}
def fake_recs(labels):
    return [crawl.Rec(0, "android.view.View", "", "v", (0, 0, 800, 1600), "", "", "")] + [
        crawl.Rec(1, "android.widget.TextView", "", "vc", (0, i * 40, 400, i * 40 + 30), t, "", "")
        for i, t in enumerate(labels)
    ]
base_labels = [f"Setting option {w}" for w in ("Alpha", "Beta", "Gamma", "Delta", "Epsilon", "Zeta", "Eta", "Theta", "Iota", "Kappa", "Lambda", "Mu")]
ex.variant_sigs = {"C": ex._variant_sig("MainActivity", fake_recs(base_labels), "P")}
# PR adds one new label on C -> new id C_CHANGED reached via the canonical edge "tap-text Child" -> MUST NOT collapse!
changed_obs = {"id": "C_CHANGED", "activity": "MainActivity", "recs": fake_recs(base_labels + ["New PR toggle"])}
assert ex.find_variant_match("P", changed_obs, edge_cmd="tap-text Child") is None, "PR change on carried child was hidden!"
# Same obs reached via a known variant edge ("tap-text Row2") -> still collapses to C!
assert ex.find_variant_match("P", changed_obs, edge_cmd="tap-text Row2") == "C"
# Known seed variant alias V_OLD via variant edge -> collapses to C!
assert ex.find_variant_match("P", {"id": "V_OLD", "activity": "MainActivity", "recs": []}, edge_cmd="tap-text Row2") == "C"

# Unstable screens (docs/crawl.md "Unstable screens"): a pair whose screen is unstable in the seed or in this walk is
# left out of changed/new/gone, listed in crawl.json's `unstable`, and does not fail the exit status.
import tempfile
out_dir = tempfile.mkdtemp(prefix="crawl-diff-seed-check-")
seed2 = {"screens": [
    {"id": "H", "title": "Home", "texts": ["Home"], "actions": [], "parent": None},
    {"id": "L", "title": "List", "texts": ["Item 1"], "actions": [], "parent": "H"},  # walked again, unstable in the seed
    {"id": "E", "title": "Error", "texts": ["Could not load"], "actions": [], "parent": "H",
     "unstable": "1 request of the app failed while it was reached"},  # the seed's error state, gone now
    {"id": "T", "title": "Tick", "texts": ["tick 1"], "actions": [], "parent": "H"},  # walked again, unstable now
    {"id": "S", "title": "Same", "texts": ["Same"], "actions": [], "parent": "H"},
], "edges": [edge("H", "l", "L"), edge("H", "e", "E"), edge("H", "t", "T"), edge("H", "s", "S")], "unexplored": []}
seed2["screens"][1]["unstable"] = "its content changed when read again 200 ms later: 'Item 1' gone"
events2 = []
new2 = types.SimpleNamespace(
    order=["H", "L", "E", "T", "S", "N"], explored={"H", "L", "T", "N"}, partial=set(), instances=[],
    screens={"H": dict(seed2["screens"][0], origin="walked", captures={}),
             "L": dict(seed2["screens"][1], texts=["Item 1", "Item 2"], origin="walked", captures={}, unstable=None),
             "E": dict(seed2["screens"][2], origin="carried", captures={}),
             "T": dict(seed2["screens"][3], texts=["tick 2"], origin="walked", captures={}, flaky="later replay failed",
                       unstable="its content changed when read again 200 ms later: 'tick 2' gone; 'tick 3' appeared"),
             "S": dict(seed2["screens"][4], origin="carried", captures={}),
             "N": {"id": "N", "title": "Oops", "texts": ["Oops"], "actions": [], "parent": "H", "origin": "walked",
                   "captures": {}, "unstable": "2 requests of the app failed while it was reached"}},
    edges=[edge("H", "l", "L"), edge("H", "t", "T"), edge("H", "s", "S"), edge("H", "n", "N")],
    event=lambda kind, **f: events2.append((kind, f)))
args2 = crawl.parse(["app.apk", "--out", out_dir, "--seed", out_dir, "--only", "H,L,T", "--diff-seed"])
doc2 = {"combos": [], "findings": []}
sc2 = crawl.SeedCompare(new2, seed2, out_dir, doc2, args2, out_dir)
sc2.finish(None)
st = {p["id"] or p["base"]: p for p in doc2["compare"]}
assert st["L"]["status"] == "unstable" and st["L"]["was"] == "changed" and "in the seed" in st["L"]["why"], st["L"]
assert st["T"]["status"] == "unstable" and st["T"]["was"] == "changed" and "in this walk" in st["T"]["why"], st["T"]
assert st["L"]["unstable_in"] == ["base"] and st["T"]["unstable_in"] == ["walk"] and st["N"]["unstable_in"] == ["walk"], st
assert st["E"]["status"] == "unstable" and st["E"]["was"] == "gone" and st["E"]["id"] is None, st["E"]
assert st["N"]["status"] == "unstable" and st["N"]["was"] == "new", st["N"]
assert st["S"]["status"] == "same" and st["H"]["status"] == "same", (st["S"], st["H"])
assert not [p for p in doc2["compare"] if p["status"] in ("changed", "gone", "new")], doc2["compare"]
assert sorted(u["base"] or u["id"] for u in doc2["unstable"]) == ["E", "L", "N", "T"], doc2["unstable"]
ev2 = {f["id"]: f for k, f in events2 if k == "compare"}
assert ev2["L"]["status"] == "unstable" and ev2["N"]["status"] == "unstable" and ev2["N"]["was"] == "new", ev2
# Without `unstable` anywhere, the same walk reports them as before.
for x in seed2["screens"]:
    x.pop("unstable", None)
for x in new2.screens.values():
    x.pop("unstable", None)
doc3 = {"combos": [], "findings": []}
crawl.SeedCompare(new2, seed2, out_dir, doc3, args2, out_dir).finish(None)
st3 = {p["id"] or p["base"]: p["status"] for p in doc3["compare"]}
assert st3 == {"H": "same", "L": "changed", "E": "gone", "T": "changed", "S": "same", "N": "new"}, st3
assert doc3["unstable"] == []


# The path of a screen that is gone ends on another one: the screens it passed keep their own pairs, it is gone, and a
# screen the seed knows is never paired with the lost one it now stands for.
seed4 = {"screens": [{"id": "H", "texts": ["Home"], "actions": [], "parent": None}, {"id": "S", "texts": ["Settings"], "actions": [], "parent": "H"},
                     {"id": "T", "texts": ["Trip"], "actions": [], "parent": "S"}],
         "edges": [edge("H", "s", "S"), edge("S", "t", "T")], "unexplored": []}
new4 = types.SimpleNamespace(order=["H", "S2"], explored={"H", "S2"}, partial=set(), instances=[], dropped={"T": "S2", "S": "S2"},
    screens={"H": dict(seed4["screens"][0], origin="walked", captures={}, replaces="T"),
             "S2": dict(seed4["screens"][1], id="S2", texts=["Settings", "Profile"], origin="walked", captures={}, replaces="S")},
    edges=[edge("H", "s", "S2")], event=lambda kind, **f: None)
doc4 = {"combos": [], "findings": []}
crawl.SeedCompare(new4, seed4, out_dir, doc4, crawl.parse(["app.apk", "--out", out_dir, "--seed", out_dir, "--only", "H,S,T", "--diff-seed"]), out_dir).finish(None)
st4 = {(p["id"], p["base"]): p["status"] for p in doc4["compare"]}
assert st4 == {("H", "H"): "same", ("S2", "S"): "changed", (None, "T"): "gone"}, st4

# compare_edges when a replaced screen is still reached: its transitions are both screens' to compare, and one a walk did
# not follow (no destination: its limits) is neither added, removed nor retargeted.
seed5 = {"screens": [{"id": i} for i in "HST"], "unexplored": [],
         "edges": [edge("H", "s", "S"), edge("S", "t", "T"), edge("S", "u", None), edge("S", "gone", "H")]}
new5 = types.SimpleNamespace(
    screens={"H": {"origin": "walked"}, "S": {"origin": "walked"}, "S2": {"origin": "walked", "replaces": "S"}, "T": {"origin": "seed"}},
    edges=[edge("H", "s", "S2"), edge("S", "t", "T"), edge("S", "u", "T"), edge("S", "gone", "H"),
           edge("S2", "t", None), edge("S2", "u", None), edge("S2", "v", None), edge("S2", "w", "T")])
got = crawl.compare_edges(new5, seed5)
assert got == {"added": [{"from": "S2", "action": "w", "to": "T"}], "retargeted": [],
               "removed": [{"from": "S2", "action": "gone", "base_to": "H"}]}, got

# The real Explorer.explore_seeded, its instance stood in for: [reached] is what each --only screen's path arrives at,
# [walked] what the walk then finds on a screen ({id: (controls, transitions, whether the time ran out on it, or "unlisted" where a scroll failed)}).
def seeded(seed, only, reached, walked, diff=True, *, pixels=None, parked=None, late_crash=False):
    folder = tempfile.mkdtemp(dir=out_dir)
    x = object.__new__(crawl.Explorer)
    x.name, x.args = "new", crawl.parse(["app.apk", "--out", folder, "--seed", folder, "--only", ",".join(only)] + ["--diff-seed"] * diff)
    x.screens, x.order, x.edges, x.findings, x.incomplete, x.explored, x.partial, x.cut_by = {}, [], [], [], [], set(), set(), set()
    x.dedup_variants, x.ctx, x.waypoints, x.announced, x.lock = False, {"unsettled": set()}, {}, set(), threading.RLock()
    def arrival(t):
        result = reached[t["id"]]
        if isinstance(result, dict):
            return result
        sid, failed = result
        return {"obs": {"id": sid, "activity": "A", "nodes": 3, "recs": fake_recs([sid])},
                **({"note": "a control is not there"} if failed else {})}
    x.run_on_pool = lambda screens, _: [arrival(t) for t in screens]
    x.events = []
    x.event = lambda kind, **fields: x.events.append((kind, fields))

    def walk(level):
        for s in level:
            if s["id"] in walked:
                controls, ways, late = walked[s["id"]]
                s["actions"] = [{"label": c, "kind": "control"} for c in controls]
                x.edges += [edge(s["id"], a, t) for a, t in ways]
                x.explored.add(s["id"])
                x.partial |= {s["id"]} if late else set()
                if late == "unlisted":
                    s["unlisted"] = True
    x.instances, x.budget = [], crawl.Budget(x.args)
    if parked:  # discover the reached screen with its worker still parked there
        def crash(*args, **kw):
            raise crawl.Gone({"kind": "crash", "detail": "boom"})
        x.instances = [types.SimpleNamespace(parked=(parked["id"], parked, {}), reach_screen=crash, read_ui=crash)]
        x.explore_fast = True
        x.inline_shots, x.inline_capture, x.diff_controls = {}, False, "none"
        x.skip_re, x.args.no_stability_check = re.compile(crawl.DEFAULT_SKIP, re.I), not late_crash
    else:
        x.walk = walk
    x.explore_seeded(seed, only)
    if not diff:
        return x
    doc = x.comparison = {"combos": seed.get("combos", []), "findings": x.findings}
    if doc["combos"]:
        open(os.path.join(folder, "old.png"), "wb").close()
    sc = crawl.SeedCompare(x, seed, folder, doc, x.args, folder)
    if pixels is not None:
        x.screens["Home"]["captures"]["light"] = "new.png"
        open(os.path.join(folder, "new.png"), "wb").close()
        inst = types.SimpleNamespace(stage=folder, ensure=lambda: None,
                                     say=lambda cmd: f"size 10x10 pixels={pixels} total=100 maxDelta={pixels}")
        sc.compare("Home", inst)
    sc.finish(None)
    return x, {p["base"] or p["id"]: p["status"] for p in doc["compare"]}, doc["edge_changes"]


def seed_of(screens, edges, **k):
    """{id: (parent, controls)}"""
    return {"screens": [{"id": i, "activity": "A", "title": i, "texts": [i], "nodes": 3, "depth": 0, "parent": p, "path": {"start": None, "steps": [i]},
                         "captures": {}, "actions": [{"label": c, "kind": "control"} for c in controls]} for i, (p, controls) in screens.items()],
            "edges": [edge(*e) for e in edges], "unexplored": [], **k}


# The path ends before Home is read. Its copied text and cleared controls say nothing about a change.
empty = object.__new__(crawl.Instance)
empty.ctx, empty.say = {"explore_fast": True}, lambda cmd: "none"
ended = {"obs": empty.observe(expected_id="Home")}
assert ended["obs"]["id"] == "EXIT"
crashed = {"crash": {"kind": "crash", "detail": "boom"}}
for arrival, controls, combos, pixels, findings, status in [
        (ended, [], [], None, [], "unknown"),
        (ended, ["Open"], [], None, [], "unknown"),
        (crashed, ["Open"], [], None, ["crash"], "unknown"),
        (ended, [], ["light"], None, ["compare"], "unknown"),
        (ended, [], ["light"], 0, [], "unknown"),
        (ended, [], ["light"], 100, [], "changed")]:
    base = seed_of({"Home": (None, controls)}, [], combos=combos)
    if combos:
        base["screens"][0]["captures"] = {"light": "old.png"}
    x, st, ed = seeded(base, ["Home"], {"Home": arrival}, {}, pixels=pixels)
    p, = x.comparison["compare"]
    ev, = [f for k, f in x.events if k == "compare"]
    assert p["id"] == p["base"] == "Home" and x.screens["Home"]["flaky"]
    assert p["status"] == status and "ui_diff" not in p, p
    assert ("from the seed" if status == "unknown" else "looks different") in p["why"], p
    assert {k: v for k, v in ev.items() if k != "diffs"} == p, ev
    assert [f["kind"] for f in x.findings] == findings, x.findings
    if pixels is not None:
        assert ev["diffs"]["light"]["differs"] == bool(pixels), ev

base = seed_of({"Home": (None, [])}, [], combos=["light"])
base["screens"][0].update(unsettled=["light"], captures={"light": "old.png"})
x, st, _ = seeded(base, ["Home"], {"Home": ended}, {})
p, = x.comparison["compare"]
assert st["Home"] == "unknown" and "from the seed" in p["why"] and "animates for ever in light" in p["why"], p
assert [e["why"] for k, e in x.events if k == "compare"] == [p["why"]]

# Another selected path can still bring the worker to Home for a full read.
another = seed_of({"Home": (None, []), "Other": (None, [])}, [])
home = {"id": "Home", "activity": "A", "nodes": 2, "recs": fake_recs(["Updated"])}
home["recs"][1].flags = "v"  # a label with no tap
x, st, _ = seeded(another, ["Home", "Other"], {"Home": ended, "Other": {"obs": home}}, {}, parked=home)
assert st["Home"] == "changed" and x.comparison["compare"][0]["ui_diff"]["texts"]["replaced"] == [["Home", "Updated"]]

# Other now stops on Home. A carried path keeps Other in the graph. The arrival on Home is evidence even if
# its controls are never discovered, the worker parked elsewhere, or the app crashes on the stability read.
routes = seed_of({"Home": (None, ["Open"]), "Other": (None, []), "More": (None, ["Other"])}, [("More", "Other", "Other")])
for only in (["Other"], ["Home", "Other"], ["Other", "Home"]):
    arrivals = {"Home": ended, "Other": {"obs": home, "note": "stopped"}}
    for parked, late in ((None, False), (ended["obs"], False), (home, True), (home, False)):
        x, st, ed = seeded(routes, only, arrivals, {}, parked=parked, late_crash=late)
        assert st == {"Home": "changed", "Other": "unknown", "More": "same"}, st
        assert x.screens["Home"]["title"] == "Updated" and x.screens["Home"]["texts"] == ["Updated"]
        p = next(p for p in x.comparison["compare"] if p["id"] == "Home")
        assert p["ui_diff"]["texts"]["replaced"] == [["Home", "Updated"]], p
        assert ("controls" in p["ui_diff"]) == (parked is home and not late), p
        assert [e for k, e in x.events if k == "compare"] == [p]
        assert [f["kind"] for f in x.findings] == (["replay", "crash"] if late or parked is ended["obs"] else ["replay"])
    if "Home" in only:
        # With no step failure the merge runs in --only order. A late crash cannot erase the second read.
        x, st, _ = seeded(routes, only, {"Home": ended, "Other": ("Home", False)}, {}, parked=home, late_crash=True)
        assert st["Home"] == "changed" and x.screens["Home"]["texts"] == ["Updated"], st
        assert "controls" not in x.comparison["compare"][0]["ui_diff"] and x.findings[0]["kind"] == "crash"
        # A successful direct read wins, even when another path or a parked worker saw other text.
        x, st, _ = seeded(another, only, {"Home": ("Home", False), "Other": {"obs": home}}, {}, parked=home)
        assert st["Home"] == "same" and x.screens["Home"]["texts"] == ["Home"], st

x, st, _ = seeded(routes, ["Home"], {"Home": ("Home", False)}, {}, parked=ended["obs"])
assert st["Home"] == "unknown" and "controls" in x.comparison["compare"][0]["why"], st
assert [f["kind"] for f in x.findings] == ["crash"]
x = seeded(another, ["Other"], {"Other": {"obs": home}}, {"Home": ([], [], False)}, diff=False)
assert x.screens["Home"]["texts"] == ["Home"]  # plain --seed keeps its continuation behavior

# Home lost its Filter button, and More, which was not walked again, still has one: the screen is not gone, and More's
# button does not lead to Home.
two = seed_of({"Home": (None, ["Filter", "More"]), "Filter": ("Home", ["Up"]), "More": ("Home", ["Filter"]), "Up": ("Filter", [])},
              [("Home", "Filter", "Filter"), ("Home", "More", "More"), ("More", "Filter", "Filter"), ("Filter", "Up", "Up")])
x, st, ed = seeded(two, ["Home", "Filter"], {"Home": ("Home", False), "Filter": ("Home", True)}, {"Home": (["More"], [("More", "More")], False)})
assert st == {"Home": "changed", "Filter": "unknown", "More": "same", "Up": "same"}, st
assert ("More", "Filter", "Filter") in [(e["from"], e["action"], e["to"]) for e in x.edges], x.edges
assert x.screens["Up"]["parent"] == "Filter" and "Filter" in x.unexplored() and any(t.startswith("Filter not walked again") for t in x.incomplete), x.incomplete
assert ed == {"added": [], "removed": [{"from": "Home", "action": "Filter", "base_to": "Filter"}], "retargeted": []}, ed
# Nothing else leads to it: gone, as before.
one = seed_of({"Home": (None, ["Filter"]), "Filter": ("Home", [])}, [("Home", "Filter", "Filter")])
x, st, ed = seeded(one, ["Home", "Filter"], {"Home": ("Home", False), "Filter": ("Home", True)}, {"Home": ([], [], False)})
assert st["Filter"] == "gone" and "Filter" not in x.screens, st
# A control a walk saw and did not try is no transition that changed, in either walk; what it led to may still be there.
ab = seed_of({"Home": (None, ["Alpha", "Beta"]), "A": ("Home", []), "B": ("Home", [])}, [("Home", "Alpha", "A"), ("Home", "Beta", "B")])
same = {"added": [], "removed": [], "retargeted": []}
for late in (True, False):  # out of time, or past --max-actions
    _, st, ed = seeded(ab, ["Home"], {"Home": ("Home", False)}, {"Home": (["Alpha", "Beta"], [("Alpha", "A")], late)})
    assert ed == same and st == {"Home": "same", "A": "same", "B": "unknown"}, (late, st, ed)
_, st, ed = seeded(ab, ["Home"], {"Home": ("Home", False)}, {})
assert ed == same and "gone" not in st.values(), (st, ed)
_, st, ed = seeded(ab, ["Home"], {"Home": ("Home", False)}, {"Home": (["Alpha"], [("Alpha", "A")], False)})
assert [e["action"] for e in ed["removed"]] == ["Beta"] and st["B"] == "gone", (st, ed)
cut = seed_of({"Home": (None, ["Alpha", "Beta"]), "A": ("Home", [])}, [("Home", "Alpha", "A")], unexplored=["Home"], partly_explored=["Home"])
_, st, ed = seeded(cut, ["Home"], {"Home": ("Home", False)}, {"Home": (["Alpha", "Beta"], [("Alpha", "A"), ("Beta", "A")], False)})
assert ed == same, ed
# A walk that could not scroll Home to its end does not know whether Beta is gone. One whose time ran out after it had listed
# every control does (it is what Beta led to that may have another way in), and so does one that says nothing of either.
for late, want, home, b in (("unlisted", same, "unknown", "unknown"), (True, None, "changed", "unknown"), (False, None, "changed", "gone")):
    x, st, ed = seeded(ab, ["Home"], {"Home": ("Home", False)}, {"Home": (["Alpha"], [("Alpha", "A")], late)})
    p = next(p for p in x.comparison["compare"] if p["base"] == "Home")
    assert ed == (want or {**same, "removed": [{"from": "Home", "action": "Beta", "base_to": "B"}]}), (late, ed)
    assert (st["Home"], st["B"]) == (home, b) and p.get("ui_diff", {}).get("controls", {}).get("removed", []) == ([] if want else ["Beta"]), (late, st, p)
    assert ("below the fold" in p["why"]) == (late == "unlisted"), p
# What such a walk did read is compared: a control only it has, one that leads elsewhere, and the text.
x, st, ed = seeded(ab, ["Home"], {"Home": {"obs": {"id": "Home", "activity": "A", "nodes": 3, "recs": fake_recs(["Hello"])}}},
                   {"Home": (["Gamma", "Alpha"], [("Gamma", "A"), ("Alpha", "Home")], "unlisted")})
ud = x.comparison["compare"][0]["ui_diff"]
assert st["Home"] == "changed" and ud["texts"]["replaced"] == [["Home", "Hello"]] and ud["controls"].get("added") == ["Gamma"] and "removed" not in ud["controls"], ud
assert ed == {"added": [{"from": "Home", "action": "Gamma", "to": "A"}], "removed": [],
              "retargeted": [{"from": "Home", "action": "Alpha", "to": "Home", "base_to": "A"}]}, ed
# A seed that was cut short there does not know what is new. Walked again to its end, the screen has no such mark; carried, it keeps it.
short = seed_of({"Home": (None, ["Alpha"]), "A": ("Home", [])}, [("Home", "Alpha", "A")], unexplored=["Home"], partly_explored=["Home"])
short["screens"][0]["unlisted"] = True
x, st, ed = seeded(short, ["Home"], {"Home": ("Home", False)}, {"Home": (["Alpha", "Beta"], [("Alpha", "A"), ("Beta", "A")], False)})
assert ed == same and st["Home"] == "same" and "unlisted" not in x.screens["Home"], (st, ed)
# It does know what it had: a control that is gone, and one that leads elsewhere.
two = seed_of({"Home": (None, ["Alpha", "Beta"]), "A": ("Home", [])}, [("Home", "Alpha", "A"), ("Home", "Beta", "A")], unexplored=["Home"], partly_explored=["Home"])
two["screens"][0]["unlisted"] = True
x, st, ed = seeded(two, ["Home"], {"Home": ("Home", False)}, {"Home": (["Beta", "Gamma"], [("Beta", "Home"), ("Gamma", "A")], False)})
ud = x.comparison["compare"][0]["ui_diff"]["controls"]
assert st["Home"] == "changed" and ud["removed"] == ["Alpha"] and "added" not in ud, ud
assert ed == {"added": [], "removed": [{"from": "Home", "action": "Alpha", "base_to": "A"}],
              "retargeted": [{"from": "Home", "action": "Beta", "to": "Home", "base_to": "A"}]}, ed
x, st, ed = seeded(short, ["A"], {"A": ("A", False)}, {"A": ([], [], False)})
assert x.screens["Home"]["unlisted"] and x.unexplored() == ["Home"], x.screens["Home"]
# The second of two controls with one name is not vouched for by the first.
row = lambda n, **k: {"title": "L", "texts": [], "actions": [{"label": "Open", "kind": "control", "box": [0, i, 9, i + 9]} for i in range(n)], **k}
assert not crawl.ui_diff(row(3), row(1, unlisted=True)) and not crawl.ui_diff(row(1, unlisted=True), row(3))
assert crawl.ui_diff(row(3), row(1))["controls"]["removed"] == ["Open", "Open"] and crawl.ui_diff(row(1), row(3, unlisted=True))["controls"]["added"] == ["Open", "Open"]

# The same build walked on (--seed without --diff-seed): a stored path that stops partway lands on List, which the seed has
# explored. List keeps its transitions, and so Sheet its way in; Editor stays as the seed had it.
deep = seed_of({"Home": (None, ["List"]), "List": ("Home", ["Sheet"]), "Sheet": ("List", ["Editor"]), "Editor": ("Sheet", [])},
               [("Home", "List", "List"), ("List", "Sheet", "Sheet"), ("Sheet", "Editor", "Editor")], unexplored=["Editor"])
for k, s in enumerate(deep["screens"]):
    s.update(depth=k, path={"start": None, "steps": ["List", "Sheet", "Editor"][:k]})
x = seeded(deep, ["Editor"], {"Editor": ("List", True)}, {"List": ([], [], False)}, diff=False)
assert set(x.screens) == {"Home", "List", "Sheet", "Editor"} and not x.cut_off(), (list(x.screens), x.edges)
assert x.unexplored() == ["Editor"] and x.screens["List"]["origin"] == "carried" and not x.cut_by, (x.unexplored(), x.incomplete)
# List was walked again and no longer leads to Sheet: its stored path is replayed, and is a way in again, or it is said so.
for back in (True, False):
    x = seeded(deep, ["List"], {"List": ("List", False), "Sheet": ("Sheet" if back else "Home", False), "Editor": ("Home", False)}, {"List": ([], [], False)}, diff=False)
    if back:
        assert not x.cut_off() and [e["to"] for e in x.edges if e["from"] == "List"] == ["Sheet"], x.edges
    else:
        assert x.cut_off() == ["Sheet", "Editor"] and "Home" in x.screens["Sheet"]["cut_off"], x.screens
        assert [f["kind"] for f in x.findings] == ["cut-off"] * 2, x.findings
        # Walked on once more: said once, not twice; and not at all once a screen leads there again.
        again = {"screens": [x.screens[i] for i in x.order], "edges": x.edges, "findings": x.findings, "unexplored": [], "combos": []}
        gone = {"Sheet": ("Home", False), "Editor": ("Home", False)}
        y = seeded(again, ["Home"], {"Home": ("Home", False), **gone}, {"Home": (["List"], [("List", "List")], False)}, diff=False)
        assert [f["kind"] for f in y.findings] == ["cut-off"] * 2, y.findings
        y = seeded(again, ["Home"], {"Home": ("Home", False), **gone}, {"Home": (["List", "S"], [("List", "List"), ("S", "Sheet")], False)}, diff=False)
        assert not y.findings and not any("cut_off" in s for s in y.screens.values()), y.findings
# Sheet, on the way to Editor, is gone from the graph: Editor hangs on List by both taps, not by a control List lacks.
short = {**deep, "screens": [s for s in deep["screens"] if s["id"] != "Sheet"], "edges": [e for e in deep["edges"] if "Sheet" not in (e["from"], e["to"])]}
x = seeded(short, ["List"], {"List": ("List", False), "Editor": ("Editor", False)}, {"List": ([], [], False)}, diff=False)
assert [(e["from"], e["action"], e["steps"]) for e in x.edges if e["to"] == "Editor"] == [("List", "Sheet > Editor", ["Sheet", "Editor"])], x.edges
# The start opens on a screen it used to lead to (an intro shown once): that screen is the start, and nothing is cut off.
x = seeded(deep, ["Home"], {"Home": ("List", False)}, {"List": (["Sheet"], [("Sheet", "Sheet")], False)}, diff=False)
assert x.screens["List"]["parent"] is None and not x.cut_off() and not x.findings, (x.screens["List"], x.findings)

# A stop while the page of a finished walk is being made: 143, and crawl.json is the finished walk, not one cut short.
late = os.path.join(out_dir, "late")
os.makedirs(late)
code = ("import json, os, signal, sys, time; sys.path.insert(0, sys.argv[1]); import crawl\n"
        "crawl.end_walk = lambda why, code: os._exit(9)\n"  # writes the walk so far over crawl.json
        "signal.signal(signal.SIGTERM, crawl.on_stop)\n"
        "crawl.write_finished(sys.argv[2], {'screens': [], 'compare': [1]})\n"
        "os.kill(os.getpid(), signal.SIGTERM); time.sleep(5); print('still running')")
done = subprocess.run([sys.executable, "-B", "-c", code, os.path.dirname(os.path.abspath(crawl.__file__)), late], capture_output=True, text=True)
assert done.returncode == 143 and "still running" not in done.stdout, done
assert json.load(open(os.path.join(late, "crawl.json"))) == {"screens": [], "compare": [1]} and os.listdir(late) == ["crawl.json"], os.listdir(late)


# Explorer.instability on a stand-in instance: a second read that differs, and failed requests during the reach.
class Inst:
    def __init__(self, reads, failures):
        self.reads, self.failures, self.failures_base = list(reads), failures, 3
    def read_ui(self):
        return "dev.App", self.reads.pop(0)
    def net_failures(self):
        return self.failures
recs_a = fake_recs(["Hello", "tick 1"])
sid = crawl.structure("dev.App", recs_a)[0]
here = {"id": sid, "activity": "dev.App", "recs": recs_a, "at": 0}
ex.args = types.SimpleNamespace(stable_ms=0)
assert ex.instability(Inst([fake_recs(["Hello", "tick 1"])], (3, "")), here) is None
why = ex.instability(Inst([fake_recs(["Hello", "tick 2"])], (3, "")), here)
assert why and "'tick 1' gone" in why and "'tick 2' appeared" in why, why
why = ex.instability(Inst([fake_recs(["Hello", "tick 1"])], (5, "x.invalid:443 connect failed")), here)
assert why and why.startswith("2 requests of the app failed") and "x.invalid" in why, why
# A clock string is not content that changed (screen_sig strips HH:MM).
here_c = dict(here, recs=fake_recs(["Hello", "9:41"]))
assert ex.instability(Inst([fake_recs(["Hello", "9:42"])], None), here_c) is None
print("ok")
