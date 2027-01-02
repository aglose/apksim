#!/usr/bin/env python3
"""App corpus, the offline half: what apksim's translator and native loader would trip on in real APKs, found without
running them. docs/corpus.md.

  scripts/corpus.py [--list scripts/corpus.json] [--cache work/corpus] [--only NAME[,NAME]] [--json OUT]
                    [--imports-only [--os darwin|linux]] [--fail-on-new BASELINE] [--update-baseline BASELINE] [--report REPORT.json]
                    [--selftest]

For each APK of the list (fetched into CACHE/NAME/SHA256.apk, checked against the list's hash, never run or installed):
  1. every class is translated as apksim does (`scripts/link-check.java`, the same ClassTranslator calls as
     translate-all.java): classes the translator throws on are `translate failures`;
  2. every invoke instruction of the translated output is resolved as HotSpot would at its first run, against the
     app's own hierarchy and the platform's (apksim.jar, the android-all jar, the runtime's other jars, the JDK, all
     ahead of the APK's own classes, as on apksim's class path): `link errors`
     (IncompatibleClassChangeError, NoSuchMethodError, IllegalAccessError, AbstractMethodError: the shapes of issues 275,
     299, 522);
  3. the arm64 libraries' imports that no library of the APK, no table of the shim (native/*.c) and no host-same row of
     the census (scripts/native-census.tsv) provides (`scripts/so-imports.py`'s reader): `missing imports`, which the loader
     binds to a stub that logs when called (bionic_common.c `missing_stub`).
--imports-only does 3 alone, which needs no build, for the Mac or Linux whichever it runs on (--os darwin|linux). Output: a table, the missing imports ranked by how many apps want
them, and with --json a file. Exit 0 whatever was found, 1 on a tool error (no build, a fetch or hash failure, the Java
tool failing), 3 when --fail-on-new finds something the baseline (scripts/corpus-baseline.json, or an earlier --json
file of the same OS) lacks; what the baseline has and the run no longer finds is listed as FIXED. --update-baseline
writes this run's findings into the baseline, for the apps and checks that ran; --report takes a finished run's --json
file (CI's artifact) instead of running. --selftest runs the link check on testapks/translator-fixture, which must pass
as built and fail with the translator's hierarchy knowledge taken away, and checks the baseline comparison and the
shim's table (the check's own proof; no download).
"""
import argparse, hashlib, importlib.util, json, os, re, shutil, subprocess, sys, tempfile, time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
UA = "apk-corpus/1.0"
MAX_APK = 300 << 20  # bytes: the largest of the list is ~125 MB


def java_bin():
    # The JDK build.sh used first (apksim.jar is Java 22+ and JAVA_HOME may be an older one), then JAVA_HOME.
    for home in (open(os.path.join(ROOT, "work/jdk.path")).read().strip() if os.path.exists(os.path.join(ROOT, "work/jdk.path")) else None, os.environ.get("JAVA_HOME")):
        if home and not os.path.isabs(home):
            home = os.path.join(ROOT, home)
        if home and os.path.exists(os.path.join(home, "bin/java")):
            return os.path.join(home, "bin/java")
    return shutil.which("java") or sys.exit("corpus: no java (run scripts/build.sh, or set JAVA_HOME)")


def lib_dir():
    """The runtime's class path (scripts/build.sh: work/lib with the runtime's own libraries relocated)."""
    return os.path.join(ROOT, "work/runtime/lib")


def classpaths():
    """(tool classpath, platform jars): ASM and apksim.jar run the tool. The platform is what the app's code resolves
    against, in the launcher's order: apksim.jar, the framework, then every other jar of the runtime's class path. The
    APK's classes come after all of them, so a class the APK shares with one (Guava, before it was relocated) is the
    platform's: checking against apksim.jar and android-all alone once missed a Media3 player's crash."""
    jar = os.path.join(ROOT, "work/apksim.jar")
    if not os.path.exists(jar):
        sys.exit("corpus: work/apksim.jar is missing (scripts/build.sh)")
    libs = sorted(f for f in os.listdir(lib_dir()) if f.endswith(".jar")) if os.path.isdir(lib_dir()) else []
    asm = [os.path.join(lib_dir(), f) for f in libs if f.startswith("asm")]
    android = [os.path.join(lib_dir(), f) for f in libs if f.startswith("android-all")]
    if not asm or not android:
        sys.exit("corpus: work/runtime/lib lacks the asm or android-all jars (scripts/build.sh)")
    rest = [os.path.join(lib_dir(), f) for f in libs if not f.startswith(("android-all", "nativeruntime-dist"))]
    return os.pathsep.join([jar] + asm), os.pathsep.join([jar] + android[:1] + rest)


def sha256(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for b in iter(lambda: f.read(1 << 20), b""):
            h.update(b)
    return h.hexdigest()


def fetch(app, cache):
    """CACHE/NAME/SHA256.apk, downloaded with curl (macOS's Python has no CA bundle) and verified; None and a message on failure."""
    want = app["sha256"].lower()
    d = os.path.join(cache, app["name"])
    path = os.path.join(d, want + ".apk")
    if os.path.exists(path) and sha256(path) == want:
        return path, None
    os.makedirs(d, exist_ok=True)
    tmp = path + ".part"
    errs = []
    # F-Droid moves a superseded build from /repo to /archive: each app lists every URL that has held it, tried in order.
    for url in app.get("urls") or [app["url"]]:
        r = subprocess.run(["curl", "-fsSL", "--proto", "=https", "--proto-redir", "=https", "--max-filesize", str(MAX_APK),
                            "--retry", "2", "--retry-max-time", "30", "-A", UA, "-m", "900", "-o", tmp, url],
                           capture_output=True, text=True)
        if r.returncode != 0:
            errs.append("%s: %s" % (url, (r.stderr.strip().splitlines() or ["curl " + str(r.returncode)])[-1]))
            if os.path.exists(tmp):
                os.unlink(tmp)
            continue
        got = sha256(tmp)
        if got != want:
            os.unlink(tmp)
            errs.append("%s: sha256 mismatch: got %s, list says %s" % (url, got, want))
            continue
        os.replace(tmp, path)
        return path, None
    return None, "download failed: " + "; ".join(errs)


# ---- native imports

def so_imports():
    spec = importlib.util.spec_from_file_location("so_imports", os.path.join(ROOT, "scripts/so-imports.py"))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def missing_imports(apk, so, names):
    """{lib: [symbol]}: undefined, non-weak imports of the APK's arm64 libraries that nothing provides."""
    import zipfile
    libs, errors = {}, []
    with zipfile.ZipFile(apk) as z:
        for e in z.namelist():
            if e.startswith("lib/arm64-v8a/") and e.endswith(".so"):
                try:
                    libs[e.split("/")[-1]] = so.parse(z.read(e))
                except Exception as ex:  # an unreadable library is a finding of its own
                    errors.append("%s: unreadable (%s)" % (e.split("/")[-1], type(ex).__name__))
    return len(libs), so.missing(libs, names), errors


# ---- running

def link_check(apk, out_json, cp, platform, timeout):
    try:
        r = subprocess.run([java_bin(), "-Xmx6g", "-cp", cp, os.path.join(ROOT, "scripts/link-check.java"), apk, out_json, platform],
                           capture_output=True, text=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        return None, "link-check failed: timed out after %d s" % timeout
    if r.returncode != 0 or not os.path.exists(out_json):
        return None, "link-check failed (%d): %s" % (r.returncode, (r.stderr or r.stdout).strip()[-600:])
    return json.load(open(out_json)), None


def run_app(app, path, cp, platform, so, names, tmp):
    row = {"name": app["name"], "stack": app.get("stack", ""), "sha256": app["sha256"], "size": os.path.getsize(path)}
    t0 = time.time()
    rep, err = link_check(path, os.path.join(tmp, app["name"] + ".json"), cp, platform, 3600)
    if err:
        row["error"] = err
        return row
    row.update(dexFiles=rep["dexFiles"], classes=rep["classes"], translateMs=rep["translateMs"], shadowedByPlatform=rep.get("shadowedByPlatform", 0),
               hiddenByRuntime=hidden(rep.get("shadowedBy", {})),
               translateFailures=rep["translateFailures"], invokes=rep["invokes"], unresolvedCalls=rep["unresolvedCalls"],
               linkKinds=rep["linkKinds"], linkErrors=rep["linkErrors"], unresolvedOwners=rep["unresolvedOwners"])
    nlibs, miss, errs = missing_imports(path, so, names)
    row["linkErrorsTruncated"] = len(rep["linkErrors"]) < sum(rep["linkKinds"].values())
    row.update(nativeLibs=nlibs, missingImports=miss, nativeErrors=errs, seconds=round(time.time() - t0, 1))
    return row


def count_missing(row):
    return sum(len(v) for v in row.get("missingImports", {}).values())


def hidden(by_jar):
    """APK classes a runtime library answers for instead (per jar): the framework's (stubs D8 and R8 copy into apps)
    and the JDK's are expected; another jar's mean the app's own copy of a library never runs."""
    return {j: n for j, n in sorted(by_jar.items()) if not j.startswith("android-all") and j not in ("apksim.jar", "JDK")}


def table(rows):
    head = ("APK", "classes", "translate failures", "link errors", "missing imports", "unreadable libs", "hidden by runtime")
    body = []
    for r in rows:
        if "error" in r:
            body.append((r["name"], "-", "-", "-", "ERROR", "-", "-"))
        else:
            kinds = ", ".join("%s %d" % kv for kv in sorted(r.get("linkKinds", {}).items()))
            code = (str(r["classes"]), str(len(r["translateFailures"])), str(sum(r["linkKinds"].values())) + (" (%s)" % kinds if kinds else "")) \
                if "classes" in r else ("-",) * 3  # --imports-only
            body.append((r["name"],) + code + (
                         "%d in %d libs" % (count_missing(r), len(r["missingImports"])) if r["nativeLibs"] else "no arm64 libs",
                         str(len(r["nativeErrors"])), str(sum(r["hiddenByRuntime"].values())) if "hiddenByRuntime" in r else "-"))
    w = [max(len(x[i]) for x in [head] + body) for i in range(len(head))]
    lines = ["  ".join(c.ljust(w[i]) for i, c in enumerate(x)).rstrip() for x in [head] + body]
    lines.insert(1, "  ".join("-" * x for x in w))
    return "\n".join(lines)


def ranking(rows):
    """[(symbol, [apps])]: the missing imports, those most apps want first."""
    apps = {}
    for r in rows:
        for syms in r.get("missingImports", {}).values():
            for x in syms:
                apps.setdefault(x, set()).add(r["name"])
    return sorted(((x, sorted(a)) for x, a in apps.items()), key=lambda e: (-len(e[1]), e[0]))


# ---- the baseline: what is known of each app. Code findings are the same on every OS; imports depend on its shim and libc.

def known(row):
    """What the baseline keeps of a row: {"code": [...], "unreadable": [...], "imports": {lib: [symbol]}}; no "code"
    from an --imports-only run."""
    out = {"unreadable": sorted(row.get("nativeErrors", [])), "imports": {l: sorted(x) for l, x in sorted(row.get("missingImports", {}).items())}}
    if "linkErrors" in row:
        k = {"translate %s" % f["class"] for f in row["translateFailures"]}
        k.update("link %s %s.%s %s" % (f["kind"], f["class"], f["method"], f["insn"]) for f in row["linkErrors"])
        k.update("hidden by %s" % j for j in row.get("hiddenByRuntime", {}))
        if row.get("linkErrorsTruncated"):
            k.add("link-errors-truncated")
        out["code"] = sorted(k)
    return out


def findings(k):
    """known()'s, as one set of strings."""
    return set(k.get("code", [])) | {"unreadable %s" % e for e in k["unreadable"]} \
        | {"import %s %s" % (lib, x) for lib, syms in k["imports"].items() for x in syms}


def baseline(path, host):
    """{app: known()'s shape} of a baseline file for HOST (linux, darwin), or of an earlier --json report."""
    base = json.load(open(path))
    if isinstance(base["apps"], list):
        return {r["name"]: known(r) for r in base["apps"] if "error" not in r}
    return {n: {"code": a.get("code", []), "unreadable": a.get("unreadable", []), "imports": a.get("imports", {}).get(host, {})}
            for n, a in base["apps"].items()}


def compare(rows, base):
    """(new, fixed): {app: [finding]} of the rows against baseline()'s; an app that failed to run says nothing."""
    new, fixed = {}, {}
    for r in rows:
        if "error" in r:
            continue
        k = known(r)
        old = dict(base.get(r["name"], {"code": [], "unreadable": [], "imports": {}}))
        if "code" not in k:
            old.pop("code", None)
        a, b = findings(k), findings(old)
        if a - b:
            new[r["name"]] = sorted(a - b)
        if b - a:
            fixed[r["name"]] = sorted(b - a)
    return new, fixed


def update_baseline(path, rows, host, listed=None):
    """Rows' findings into the baseline at PATH; apps that did not run stay as they were, those no longer listed go."""
    base = json.load(open(path)) if os.path.exists(path) else {"apps": {}}
    if listed is not None:
        base["apps"] = {n: x for n, x in base["apps"].items() if n in listed}
    for r in rows:
        if "error" in r:
            continue
        k, a = known(r), base["apps"].setdefault(r["name"], {})
        a["sha256"] = r["sha256"]
        if "code" in k:
            a["code"] = k["code"]
        a["unreadable"] = k["unreadable"]
        a.setdefault("imports", {})[host] = k["imports"]
    base["about"] = "Findings of scripts/corpus.py that are known (docs/corpus.md). Written by --update-baseline."
    text = json.dumps(base, indent=1, sort_keys=True)
    # One line for each library's symbols, so that a diff shows which library changed and the file stays short.
    text = re.sub(r'\[\s*((?:"[^"\s]*",?\s*)+)\]', lambda m: "[" + " ".join(m[1].split()) + "]", text)
    with open(path, "w") as f:
        f.write(text + "\n")


def act_on(rows, path, host):
    """Prints what is new and fixed against the baseline at PATH; the number of new findings."""
    new, fixed = compare(rows, baseline(path, host))
    for name, k in sorted(fixed.items()):
        print("  FIXED %s: %d known findings gone: %s%s" % (name, len(k), "; ".join(k[:5]), " ..." if len(k) > 5 else ""))
    if fixed:
        print("  the baseline can be tightened: scripts/corpus.py --report REPORT.json --update-baseline %s" % os.path.relpath(path, ROOT))
    for name, k in sorted(new.items()):
        for x in k[:50]:
            print("  NEW %s: %s" % (name, x))
        if len(k) > 50:
            print("  NEW %s: ... and %d more" % (name, len(k) - 50))
    n = sum(len(k) for k in new.values())
    print("new findings: %d, fixed: %d" % (n, sum(len(k) for k in fixed.values())))
    return n


def selftest_baseline(stale_ok=False):
    """A known finding passes, a new one of each kind is new, one that went away is fixed, and OSes keep apart."""
    row = {"name": "a", "sha256": "0", "translateFailures": [], "hiddenByRuntime": {}, "nativeErrors": [],
           "linkErrors": [{"kind": "icce", "class": "C", "method": "m", "insn": "i"}], "missingImports": {"x.so": ["p", "q"]}}
    with tempfile.TemporaryDirectory() as tmp:
        f = os.path.join(tmp, "b.json")
        update_baseline(f, [row], "linux")
        same = compare([row], baseline(f, "linux"))
        more = dict(row, missingImports={"x.so": ["p", "z"]}, nativeErrors=["y.so: unreadable (E)"], translateFailures=[{"class": "D"}])
        changed = compare([more], baseline(f, "linux"))
        other_os = compare([row], baseline(f, "darwin"))
        imports = {k: row[k] for k in ("name", "sha256", "missingImports", "nativeErrors")}
        only = compare([imports], baseline(f, "linux"))
        update_baseline(f, [dict(imports, missingImports={})], "darwin")  # an --imports-only run keeps the code findings
        kept = compare([row], baseline(f, "linux"))
        failed = compare([{"name": "a", "sha256": "0", "error": "download"}], baseline(f, "linux"))
    ok = same == only == kept == failed == ({}, {}) \
        and changed == ({"a": ["import x.so z", "translate D", "unreadable y.so: unreadable (E)"]}, {"a": ["import x.so q"]}) \
        and other_os == ({"a": ["import x.so p", "import x.so q"]}, {})
    print("selftest baseline (known, new, fixed, per OS, imports only): %s" % ("ok" if ok else "WRONG"))
    # The committed baseline knows every listed APK, by the hash it was made for: adding or updating one needs both.
    apps = {x["name"]: x["sha256"] for x in json.load(open(os.path.join(ROOT, "scripts/corpus.json")))["apps"]}
    committed = {n: x["sha256"] for n, x in json.load(open(os.path.join(ROOT, "scripts/corpus-baseline.json")))["apps"].items()}
    stale = sorted(n for n in apps.keys() | committed.keys() if apps.get(n) != committed.get(n))
    print("selftest scripts/corpus-baseline.json against corpus.json: %s" % ("stale for %s (docs/corpus.md \"The baseline\")" % ", ".join(stale) if stale else "ok"))
    ok &= not stale or stale_ok
    so = so_imports()
    for mac in (True, False):
        # One name of each lookup bionic_lookup asks, one the census takes from the host, and GL: only what a table serves.
        got = so.answered(mac)
        want = {"__errno", "glGetString", "AndroidBitmap_lockPixels", "AAssetManager_open", "ALooper_pollOnce", "ANativeWindow_fromSurface"}
        want |= {"epoll_wait", "__system_property_get", "getaddrinfo"} if mac else set()
        # Native EGL has the GL names its library has (native/nativegl.c): ANGLE knows OpenGL ES 1, Mesa's libGLESv2 does not.
        miss = so.missing({"x.so": ([], ["glGetString", "glDrawArrays", "glMatrixMode", "glStartTilingQCOM", "malloc"], [], set())}, got)
        good = want <= got and miss == {"x.so": ["glStartTilingQCOM"] if mac else ["glMatrixMode", "glStartTilingQCOM"]}
        print("selftest loader names %-5s %d names: %s" % ("mac" if mac else "linux", len(got), "ok" if good else "WRONG %s %s" % (want - got, miss)))
        ok &= good
    return not ok


def selftest(cp, platform):
    """The fixtures pass as built; with the hierarchy taken away (issues 275, 299, 522 again) the check must fail."""
    fx = os.path.join(ROOT, "testapks/translator-fixture")
    cases = [("elided-init.dex", None, 0), ("enum-name.dex", None, 0), ("enum-name-r8.dex", None, 0),
             ("fixture.dex", None, 0), ("fixture-d8-debug.dex", None, 0), ("multidex", None, 0),
             ("fixture.dex", "none", 1), ("fixture-d8-debug.dex", "none", 1), ("multidex", "single", 1), ("multidex", "none", 1)]
    bad = 0
    with tempfile.TemporaryDirectory() as tmp:
        for name, mode, want_errors in cases:
            out = os.path.join(tmp, "o.json")
            cmd = [java_bin()] + (["-Dlinkcheck.hierarchy=" + mode] if mode else []) + ["-Xmx2g", "-cp", cp, os.path.join(ROOT, "scripts/link-check.java"), os.path.join(fx, name), out, platform]
            r = subprocess.run(cmd, capture_output=True, text=True)
            if r.returncode != 0:
                print("selftest: tool error on %s: %s" % (name, r.stderr.strip()[-300:]))
                return 1
            errs = json.load(open(out))["linkErrors"]
            n = len(errs)
            # The broken-hierarchy cases must show the very shape of issues 275, 299 and 522, not just any error.
            ok = (n == 0) if want_errors == 0 else any(e["kind"] == "icce-indirect-super" for e in errs)
            print("selftest %-22s hierarchy=%-6s link errors %d: %s" % (name, mode or "all", n, "ok" if ok else "WRONG"))
            bad += not ok
    return 1 if bad else 0


def imports_row(app, path, so, names):
    nlibs, miss, errs = missing_imports(path, so, names)
    return {"name": app["name"], "stack": app.get("stack", ""), "sha256": app["sha256"], "nativeLibs": nlibs, "missingImports": miss, "nativeErrors": errs}


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--list", default=os.path.join(ROOT, "scripts/corpus.json"))
    ap.add_argument("--cache", default=os.path.join(ROOT, "work/corpus"))
    ap.add_argument("--only", help="comma-separated app names")
    ap.add_argument("--json", help="write the full report here")
    ap.add_argument("--imports-only", action="store_true", help="only the native imports, with no runtime built")
    ap.add_argument("--os", choices=("darwin", "linux"), default=sys.platform, help="with --imports-only: whose shim and census (default: this machine's)")
    ap.add_argument("--fail-on-new", metavar="BASELINE", help="exit 3 when a finding is not in this baseline (or earlier --json file)")
    ap.add_argument("--update-baseline", metavar="BASELINE", help="write what this run found into the baseline")
    ap.add_argument("--report", metavar="REPORT", help="take an earlier run's --json file instead of running")
    ap.add_argument("--selftest", action="store_true", help="check the link check on the translator fixtures and exit")
    ap.add_argument("--stale-ok", action="store_true", help="for a --selftest: a baseline behind corpus.json is said, not failed (corpus.yml, whose report updates it)")
    a = ap.parse_args()
    if a.os != sys.platform and not a.imports_only:
        ap.error("--os is for --imports-only")
    if a.report:
        rep = json.load(open(a.report))
        rows, host = rep["apps"], rep.get("os") or sys.exit("corpus: %s does not say which OS it ran on (\"os\")" % a.report)
        if a.only:
            rows = [r for r in rows if r["name"] in a.only.split(",")]
        return finish(a, rows, host, any("error" in r for r in rows))
    if a.selftest and selftest_baseline(a.stale_ok):
        return 1
    cp, platform = (None, None) if a.imports_only else classpaths()
    if a.selftest:
        return selftest(cp, platform)
    apps = json.load(open(a.list))["apps"]
    if a.only:
        want = set(a.only.split(","))
        apps = [x for x in apps if x["name"] in want]
        if not apps:
            sys.exit("corpus: --only matches nothing in " + a.list)
    so = so_imports()
    names = so.answered(a.os == "darwin")
    rows, tool_error = [], False
    with tempfile.TemporaryDirectory() as tmp:
        for app in apps:
            print("== %s" % app["name"], flush=True)
            path, err = fetch(app, a.cache)
            if err:
                print("   " + err, flush=True)
                rows.append({"name": app["name"], "sha256": app["sha256"], "error": err})
                tool_error = True
                continue
            row = imports_row(app, path, so, names) if a.imports_only else run_app(app, path, cp, platform, so, names, tmp)
            if "error" in row:
                print("   " + row["error"], flush=True)
                tool_error = True
            rows.append(row)
    sha = subprocess.run(["git", "-C", ROOT, "rev-parse", "--short", "HEAD"], capture_output=True, text=True).stdout.strip()
    if a.json:
        with open(a.json, "w") as f:
            json.dump({"apksim": sha, "os": a.os, "generated": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "apps": rows}, f, indent=1)
    return finish(a, rows, a.os, tool_error)


def finish(a, rows, host, tool_error):
    """Prints the findings and acts on them (--update-baseline, --fail-on-new); the exit code."""
    print()
    print(table(rows))
    for r in rows:
        for f in r.get("translateFailures", [])[:5]:
            print("  translate failure %s: %s: %s" % (r["name"], f["class"], f["error"][:160]))
        for f in r.get("linkErrors", [])[:10]:
            print("  link error %s: %s %s.%s: %s" % (r["name"], f["kind"], f["class"], f["method"], f["insn"]))
        for j, n in r.get("hiddenByRuntime", {}).items():
            print("  hidden by runtime %s: %d classes of the APK are %s's" % (r["name"], n, j))
    rank = ranking(rows)
    if rank:
        gl = [e for e in rank if re.match(r"(?:gl|egl)[A-Z]", e[0])]  # one subject, hundreds of names
        rest = [e for e in rank if e not in gl]
        print("  missing imports by number of apps (%d names):" % len(rank))
        if gl:
            print("    %2d  %-40s %s" % (len(gl[0][1]), "gl*, egl* (%d names)" % len(gl), ", ".join(gl[0][1])))
        for x, apps in rest[:60]:
            print("    %2d  %-40s %s" % (len(apps), x, ", ".join(apps)))
        if len(rest) > 60:
            print("    ... and %d more, in the JSON" % (len(rest) - 60))
    code = 1 if tool_error else 0
    if a.fail_on_new and act_on(rows, a.fail_on_new, host) and not tool_error:
        code = 3
    if a.update_baseline:
        update_baseline(a.update_baseline, rows, host, {x["name"] for x in json.load(open(a.list))["apps"]})
        print("baseline written: %s (%s)" % (a.update_baseline, host))
    return code


if __name__ == "__main__":
    sys.exit(main())
