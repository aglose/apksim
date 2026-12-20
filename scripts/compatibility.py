"""Build /compatibility/ from public, bounded launch evidence. See docs/compatibility-plan.md."""
import argparse
import datetime as dt
import html
import io
import json
import re
import runpy
import shutil
import subprocess
import sys
import urllib.parse
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "website/compatibility"
REPO = "aglose/apksim"
GITHUB = "https://github.com/" + REPO
RESULTS = "https://apksim.dev/compatibility/results.json"
HOST = "linux-arm64"
LABELS = {"ok": "Launched", "frame+exit": "Exited after frame", "fail": "No frame", "mixed": "Mixed"}
KINDS = {"native", "vm", "framework", "other"}
LIMIT = 2_000_000
HISTORY = 8


def check(ok, reason):
    if not ok:
        raise ValueError(reason)


def timestamp(value):
    return dt.datetime.strptime(value, "%Y-%m-%dT%H:%M:%SZ")


def number(n):
    check(type(n) is int and 0 < n < 2**53, "invalid run number")
    return n


def manifest(commit):
    check(re.fullmatch("[0-9a-f]{40}", commit), "invalid commit")
    data = subprocess.check_output(["git", "show", commit + ":scripts/corpus.json"], cwd=ROOT)
    return json.loads(data)["apps"]


def normalize(report, commit, run, attempt, apps):
    """Used for both new artifacts and previously published snapshots. Never copy arbitrary report fields."""
    check(re.fullmatch("[0-9a-f]{40}", commit), "invalid revision")
    check(re.fullmatch("[0-9a-f]{7,40}", report["apksim"]) and commit.startswith(report["apksim"]),
          "report commit mismatch")
    check(report["host"] == HOST and report["seconds"] == 15, "wrong launch configuration")
    check(timestamp(report["generated"]).strftime("%Y-%m-%dT%H:%M:%SZ") == report["generated"], "invalid timestamp")
    rows = {r["name"]: r for r in report["apps"]}
    check(len(rows) == len(report["apps"]) == len(apps) > 0 and set(rows) == {a["name"] for a in apps},
          "incomplete or duplicate app list")
    public = []
    for app in apps:
        name = app["name"]
        row = rows[name]
        check(re.fullmatch("[a-z0-9_-]+", name) and re.fullmatch("[0-9a-f]{64}", app["sha256"])
              and row["sha256"] == app["sha256"], "unexpected build")
        result = row["result"]
        check(result in ("ok", "fail", "frame+exit"), "unmeasured launch")
        frame = row["firstFrameMs"]
        check(frame is None if result == "fail" else type(frame) is int and 0 <= frame <= 15000,
              "invalid frame time")
        entry = {k: app[k] for k in ("name", "sha256", "stack")}
        entry.update(result=result, firstFrameMs=frame)
        if "rerun" in row:
            check(row["rerun"] in ("ok", "fail", "frame+exit"), "incomplete retry")
            entry["rerun"] = row["rerun"]
        if result != "ok" and "kind" in row:
            check(row["kind"] in KINDS, "invalid failure kind")
            entry["kind"] = row["kind"]
        public.append(entry)
    return dict(run=number(run), attempt=number(attempt), apksim=commit, generated=report["generated"],
                host=HOST, seconds=15, apps=public)


def api(path):
    return subprocess.check_output(["gh", "api", "repos/" + REPO + "/actions/" + path], timeout=45)


def unpack(raw):
    check(len(raw) <= LIMIT, "oversized artifact")
    with zipfile.ZipFile(io.BytesIO(raw)) as archive:
        matches = [m for m in archive.infolist() if m.filename == "corpus-run.json"]
        check(len(matches) == 1 and matches[0].file_size <= LIMIT, "missing or invalid launch JSON")
        return json.loads(archive.read(matches[0]))


def eligible(run):
    return (run["event"] == "schedule" and run["path"] == ".github/workflows/corpus.yml"
            and run["head_branch"] == "main" and run["head_repository"]["full_name"] == REPO
            and run["repository"]["full_name"] == REPO and run["status"] == "completed"
            and run["conclusion"] in ("success", "failure"))


def download(run, artifact):
    # A completed regression publishes too. Tool failures before comparison must not replace a good run.
    check(eligible(run), "untrusted run")
    rid, attempt = number(run["id"]), number(run["run_attempt"])
    sha = run["head_sha"]
    check(artifact["workflow_run"]["id"] == rid and artifact["workflow_run"]["head_sha"] == sha
          and artifact["name"] == "corpus-run-report" and artifact["size_in_bytes"] <= LIMIT
          and artifact["created_at"] >= run["run_started_at"], "wrong artifact or attempt")
    jobs = json.loads(api(f"runs/{rid}/attempts/{attempt}/jobs"))["jobs"]
    launch = next(j for j in jobs if j["name"] == "launch")
    check(any(s["name"] == "Launch every app" and s["conclusion"] == "success" for s in launch["steps"]),
          "launch collection failed")
    if launch["conclusion"] != "success":
        check([s["name"] for s in launch["steps"] if s["conclusion"] == "failure"] == ["Apps that dropped"],
              "unexpected job failure")
    report = unpack(api(f'artifacts/{number(artifact["id"])}/zip'))
    check(run["run_started_at"] <= report["generated"] <= run["updated_at"], "unexpected report time")
    # Older launch runs have only a failure line. Use the runner's classification, never publish the line.
    classify = runpy.run_path(str(ROOT / "scripts/corpus-run.py"))["failure_kind"]
    for app in report["apps"]:
        if app["result"] in ("fail", "frame+exit") and "kind" not in app:
            app["kind"] = classify(app["detail"])
    return normalize(report, sha, rid, attempt, manifest(sha))


def previous():
    # A full Firebase deployment replaces the whole tree. Keep history beyond Actions' artifact expiry.
    response = subprocess.check_output(["curl", "-qsS", "--max-time", "25", "--retry", "2",
                                        "--max-filesize", str(LIMIT), "-w", "%{http_code}", RESULTS])
    raw, status = response[:-3], response[-3:]
    if status == b"404":  # first deployment
        return []
    check(status == b"200", "could not recover published history")
    check(len(raw) <= LIMIT, "oversized history")
    data = json.loads(raw)
    check(data["schemaVersion"] == 1 and 0 < len(data["runs"]) <= HISTORY, "invalid published history")
    return [normalize(r, r["apksim"], r["run"], r["attempt"], manifest(r["apksim"])) for r in data["runs"]]


def history(runs):
    # One entry per scheduled run, newest complete attempt wins.
    by_id = {}
    for r in sorted(runs, key=lambda x: x["attempt"]):
        by_id[r["run"]] = r
    return sorted(by_id.values(), key=lambda x: x["generated"], reverse=True)[:HISTORY]


def refresh(runs):
    known = {(r["run"], r["attempt"]) for r in runs}
    runs = list(runs)
    records = json.loads(api("artifacts?name=corpus-run-report&per_page=100"))["artifacts"]
    for a in records:
        origin = a["workflow_run"]
        if a["expired"] or not origin or origin["head_branch"] != "main":
            continue
        rid = number(origin["id"])
        run = json.loads(api(f"runs/{rid}"))
        if not eligible(run) or (rid, run["run_attempt"]) in known:
            continue
        try:
            runs.append(download(run, a))
        except (ValueError, TypeError, KeyError, StopIteration, zipfile.BadZipFile):
            print(f"::warning::Rejected incomplete or inconsistent launch report from run {rid}", file=sys.stderr)
    return history(runs)


def outcome(app):
    return "mixed" if app.get("rerun", app["result"]) != app["result"] else app["result"]


NAMES = {"markor": "Markor", "wikipedia": "Wikipedia", "homeassistant": "Home Assistant",
         "florisboard": "FlorisBoard", "localsend": "LocalSend", "jitsi": "Jitsi Meet",
         "gramophone": "Gramophone", "wireguard": "WireGuard", "mpv": "mpv",
         "fossify-gallery": "Fossify Gallery", "trudido": "Trudido", "tu-expense": "Tu Expense",
         "sossoldi": "Sossoldi", "demodulate": "Demodulate", "syncup": "SyncUp", "luanti": "Luanti"}
TASKS = {"markor": "Save a note, reopen it and check that the exact text survived.",
         "jitsi": "Open Settings offline, check a setting and return to the home screen.",
         "fossify-gallery": "Open a seeded image and verify its identity after media indexing."}
esc = html.escape


def row(app, run, before):
    name = app["name"]
    title = NAMES.get(name, name)
    state = outcome(app)
    frame = app["firstFrameMs"]
    elapsed = f"{frame / 1000:.2f} s" if frame is not None else "—"
    kind = app.get("kind", "")
    other = app.get("rerun")
    task = TASKS.get(name)
    evidence = "No journey tested."
    if other:
        evidence = f'Both attempts · {LABELS[app["result"]]} / {LABELS[other]}. Order unknown. Time is for the retained attempt.'
    if kind:
        evidence += " Suspected cause of the retained failure: " + kind + "."
    change = ""
    if before and before["sha256"] == app["sha256"] and outcome(before) != state:
        change = f'<small>Previously {LABELS[outcome(before)].lower()}</small>'
    query = urllib.parse.quote("is:issue " + name)
    template = "journey" if state == "ok" else "bug"
    label = "Propose a journey" if template == "journey" else "Report a difference"
    hint = task or ("Describe one task and how to tell whether it succeeded." if state == "ok"
                    else "Reproduce this launch and share the first difference from Android.")
    stack = esc(app["stack"])
    return f'''<details id="{name}" data-state="{state}" data-kind="{kind}" data-task="{int(bool(task))}">
<summary class="grid"><strong>{esc(title)}</strong><span class="stack">{stack}</span>
<span><span class="status {state}">{LABELS[state]}</span>{change}</span><span class="time">{elapsed}</span></summary>
<div class="more"><p>{evidence}</p>
<div class="hash">APK SHA-256 <code>{app["sha256"]}</code></div>
<p><b>{"Starter journey" if task else "How to help"}</b> · {hint}</p>
<nav><a href="#{name}">Link to app</a><a href="{GITHUB}/blob/{run["apksim"]}/scripts/corpus.json">APK sources</a>
<a href="{GITHUB}/issues?q={query}">Find issues</a>
<a href="{GITHUB}/issues/new?template={template}.yml">{label} ↗</a></nav></div></details>'''


def render(run, prior, runs, prefix):
    apps = sorted(run["apps"], key=lambda a: NAMES.get(a["name"], a["name"]).lower())
    old = {a["name"]: a for a in prior["apps"]} if prior else {}
    cards, bars = [], []
    for state, title in LABELS.items():
        count = sum(outcome(a) == state for a in apps)
        cards.append(f'<button value="{state}" aria-pressed="false" disabled><b>{count}</b>'
                     f'<span class="status {state}">{title}</span></button>')
        if count:
            bars.append(f'<i class="{state}" style="flex:{count}"></i>')
    links = []
    for i, r in enumerate(runs):
        address = prefix + (f'runs/{r["run"]}/' if i else '')
        current = ' aria-current="page"' if r == run else ''
        links.append(f'<a href="{address}index.html"{current}>{r["generated"][:10]}</a>')
    date = timestamp(run["generated"])
    canonical = RESULTS.removesuffix("results.json") + (f'runs/{run["run"]}/' if prefix != "./" else "")
    fields = dict(canonical=canonical, root=prefix, repo=GITHUB, run=str(run["run"]), attempt=str(run["attempt"]),
                  commit=run["apksim"], short=run["apksim"][:8], generated=date.strftime("%d %b %Y, %H:%M UTC"),
                  stale=(date + dt.timedelta(days=14)).strftime("%Y-%m-%dT%H:%M:%SZ"),
                  freshness="Archived run" if runs[0] != run else "Weekly run",
                  count=str(len(apps)), cards="".join(cards), bars="".join(bars),
                  rows="\n".join(row(a, run, old.get(a["name"])) for a in apps),
                  dates="".join(links), robots="index" if runs[0] == run else "noindex")
    page = (SOURCE / "index.html").read_text(encoding="utf-8")
    return re.sub(r"@@(\w+)@@", lambda m: fields[m[1]], page)


def build(out, runs):
    out.mkdir(parents=True, exist_ok=True)
    for file in ("style.css", "filters.js"):
        shutil.copyfile(SOURCE / file, out / file)
    shutil.copyfile(ROOT / "website/assets/logo.svg", out / "logo.svg")
    for i, run in enumerate(runs):
        prior = runs[i + 1] if i + 1 < len(runs) else None
        dest = out / "runs" / str(run["run"]) if i else out
        dest.mkdir(parents=True, exist_ok=True)
        (dest / "index.html").write_text(render(run, prior, runs, "../../" if i else "./"), encoding="utf-8")
    (out / "results.json").write_text(json.dumps({"schemaVersion": 1, "runs": runs}, indent=2) + "\n")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=ROOT / "work/compatibility")
    parser.add_argument("--refresh", action="store_true", help="merge published history and scheduled Actions reports")
    parser.add_argument("--rebuild-history", action="store_true",
                        help="recover from invalid published history using only the seed and available reports")
    args = parser.parse_args()
    if args.rebuild_history and not args.refresh:
        parser.error("--rebuild-history requires --refresh")
    seed = json.loads((SOURCE / "seed.json").read_text())
    runs = [normalize(seed, seed["apksim"], seed["run"], seed["attempt"], seed["apps"])]
    if args.refresh:
        published = [] if args.rebuild_history else previous()
        runs = history(runs + published)
        try:
            runs = refresh(runs)
        except (subprocess.SubprocessError, OSError) as e:
            if args.rebuild_history:
                raise  # Do not discard history when the requested recovery could not run.
            fallback = "last published dashboard" if published else "verified seed"
            print(f"::warning::Using the {fallback} ({type(e).__name__} reading Actions)")
    build(args.out, runs)
    print(f'compatibility: {len(runs)} runs, latest {runs[0]["generated"]}, {len(runs[0]["apps"])} apps')


if __name__ == "__main__":
    main()
