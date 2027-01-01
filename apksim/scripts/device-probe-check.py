#!/usr/bin/env python3
"""Runs the device-difference probe on apksim and compares it with a device's table (docs/conformance.md "Device-difference probe").

  scripts/device-probe-check.py APP.apk TEST.apk PROBE.apk [--apksim CMD] [--table FILE] [--known FILE] [--os mac|linux]
                                [--show-known] [--draft] [--save FILE] [--from FILE] [-- APKSIM_OPTION...]

Runs `CMD --instrument TEST.apk -e class dev.apksim.composeapp.DeviceProbeTest -e deviceProbe true APP.apk` (context `test`: a test run's
target context) and `CMD --headless --fresh --permissions grant PROBE.apk` (contexts `app` and `activity`: a running
instance's application context and an Activity; it ends by itself). CMD is ./apksim, or a `docker run ...` line for the
Linux image. Their `probe.CONTEXT.KEY=VALUE` lines are compared with testapks/composeapp/device-probe-api37.tsv (made
by scripts/gen-device-probe.py on an API 37 emulator). Prints every key whose value differs (device value, apksim's
value), worst first:
  1. null, an exception or no answer on apksim where the device has a value (or an exception where it has null): these crash apps;
  2. an empty default (0, negative, empty, false) where the device has something;
  3. the rest (apksim answers where a device throws or has nothing, another value).
Exits 1 for
  - a difference that device-probe-known.tsv (KEY, CONTEXTS, apksim's value, reason) does not list with that value,
  - a known difference that no longer differs (a fix landed: delete its line or context, so the list only shrinks),
  - a key missing from either side. The members of an object that is null or throws are not counted, and their known lines
    are not stale: the object's own key is the difference.
A reason starts with its class: `(a)` can crash or mislead an app, `(b)` cosmetic or by design. Before it, `linux:` makes the line one of the
Linux image only, `mac:` of the Mac only: on the other OS it is neither required to differ nor refused, and where both
a plain line and one for this OS name a key, this OS's counts (--os says which one this run is: linux when this script
runs on Linux or CMD is a container run, else mac).
A run with a TIMEOUT the known list does not have is made once more: a busy machine, or a getter that really hangs.
--draft prints a line for each new difference, its reason to be written (`?`, which the check refuses). --save FILE
keeps the run's lines, --from FILE reads such a file instead of running.
"""
import argparse, os, pathlib, re, shlex, subprocess, sys

import device_probe as dp

LIMIT_S = 240
NOTHING = ("null", "<missing>", "TIMEOUT")
DEFAULT = ("0", "empty", "false", "NaN", "unknown", "robolectric")
RANKS = {1: "null, exception or no answer on apksim where the device has a value",
         2: "an empty default on apksim where the device has something", 3: "other differences"}


def nothing(v):
    return v in NOTHING or v.startswith("EXCEPTION:")


def rank(device, sim):
    throws = sim == "TIMEOUT" or sim.startswith("EXCEPTION:")
    if (throws and not device.startswith("EXCEPTION:")) or (nothing(sim) and not nothing(device)):
        return 1
    if (sim in DEFAULT or sim.startswith("<")) and not nothing(device) and device not in ("0", "empty", "false"):
        return 2
    return 3


def follows(values, key, ctx):
    """The object that [key] is a member of, if this side does not have it (null, or its getter throws)."""
    while "." in key:
        key = key.rsplit(".", 1)[0]
        if (key, ctx) in values:
            return key if nothing(values[key, ctx]) else None
    return None


def differences(want, got):
    out = {}
    for k in set(want) | set(got):
        d, s = want.get(k, "<missing>"), got.get(k, "<missing>")
        if d != s and not (k not in want and follows(want, *k)) and not (k not in got and follows(got, *k)):
            out[k] = (d, s)
    return out


def read_known(path, host):
    """{(KEY, CONTEXT): (apksim's value, reason)} for this OS, and the pairs only the other OS's lines name."""
    plain, own, other = {}, {}, set()
    for n, (key, ctx, value, why) in dp.rows(path, 4):
        m = re.match(r"(linux:|mac:)? ?\((a|b)\) \S", why)
        if not m:
            raise SystemExit("%s:%d: the reason must start with (a) or (b), after linux: or mac: if it is one OS's" % (path, n))
        for c in dp.contexts(ctx, "%s:%d" % (path, n)):
            if m.group(1) and m.group(1) != host + ":":
                other.add((key, c))
                continue
            into = own if m.group(1) else plain
            if (key, c) in into:
                raise SystemExit("%s:%d: %s is listed twice for %s" % (path, n, key, c))
            into[key, c] = (value, why)
    return {**plain, **own}, other


def main():
    argv, opts = sys.argv[1:], []
    if "--" in argv:
        i = argv.index("--")
        argv, opts = argv[:i], argv[i + 1:]
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("apks", nargs="*", metavar="APP.apk TEST.apk PROBE.apk")
    ap.add_argument("--apksim", default=str(dp.ROOT / "apksim"))
    ap.add_argument("--table", default=str(dp.TABLE))
    ap.add_argument("--known", default=str(dp.KNOWN))
    ap.add_argument("--os", choices=["mac", "linux"])
    ap.add_argument("--show-known", action="store_true", help="also list the known differences")
    ap.add_argument("--draft", action="store_true", help="print known-list lines for the new differences")
    ap.add_argument("--save", help="keep the run's lines")
    ap.add_argument("--from", dest="src", help="read a saved run's lines")
    a = ap.parse_args(argv)
    words = shlex.split(a.apksim)
    host = a.os or ("linux" if sys.platform.startswith("linux") or any(os.path.basename(w) in ("docker", "podman") for w in words) else "mac")

    def run(what, args):
        # --timeout ends the run inside (a container too); the other limit is for a launcher that does not.
        try:
            r = subprocess.run(words + args, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=LIMIT_S + 60)
        except subprocess.TimeoutExpired as e:
            out = e.stdout.decode(errors="replace") if isinstance(e.stdout, bytes) else e.stdout or ""
            raise SystemExit("%s did not end in %d s; its last output:\n%s" % (what, LIMIT_S + 60, out[-3000:]))
        text = "\n".join(l for l in r.stdout.splitlines() if l.startswith("probe."))
        if not dp.parse(text):
            sys.stderr.write(r.stderr[-3000:] + "\n" + r.stdout[-3000:] + "\n")
            raise SystemExit("%s printed no values (exit %d)" % (what, r.returncode))
        return text + "\n"

    if a.src:
        text = pathlib.Path(a.src).read_text()
    else:
        if len(a.apks) != 3:
            ap.error("APP.apk, TEST.apk and PROBE.apk are required")
        app, test, probe = a.apks
        limit = ["--timeout", str(LIMIT_S)]
        listed = read_known(a.known, host)[0]

        def twice(what, args):
            """A getter that a busy machine held past its limit gets a second run; one that always hangs fails there too."""
            text = run(what, args)
            late = [k for k, v in dp.parse(text).items() if v == "TIMEOUT" and listed.get(k, ("",))[0] != v]
            if late:
                print("%s: no answer in time from %s; running it once more" % (what, ", ".join(sorted("%s (%s)" % k for k in late))))
                text = run(what, args)
            return text

        text = twice("the test run's probe", ["--instrument", test, "-e", "class", dp.TEST_CLASS, "-e", "deviceProbe", "true"] + limit + opts + [app])
        text += twice("the probe app", ["--headless", "--fresh", "--permissions", "grant"] + limit + opts + [probe])
    if a.save:
        pathlib.Path(a.save).write_text(text)
    got, want = dp.parse(text), dp.read_table(a.table)
    for c in dp.CONTEXTS:
        mine = [k for k in got if k[1] == c]
        if not mine:
            last = re.findall(r"^probe\.(.*)=", text, re.M)[-1]
            raise SystemExit("no values from the %s context: its process ended after %s (--save FILE keeps its lines)" % (c, last))
    known, other = read_known(a.known, host)
    diff = differences(want, got)

    print("%-9s %7s %7s %7s  %s" % ("context", "device", "apksim", "differ", "of them null/exception, default, other; in this context only"))
    for c in dp.CONTEXTS:
        mine = {k: v for k, v in diff.items() if k[1] == c}
        ranks = [sum(rank(*v) == r for v in mine.values()) for r in RANKS]
        only = sum(not any((k, o) in diff for o in dp.CONTEXTS if o != c) for k, _ in mine)
        print("%-9s %7d %7d %7d  %d, %d, %d; %d" % (c, sum(k[1] == c for k in want), sum(k[1] == c for k in got), len(mine), *ranks, only))
    print("%d keys differ in some context, %d of them null/exception" % (
        len({k for k, _ in diff}), len({k for (k, _), v in diff.items() if rank(*v) == 1})))

    # One line per key, values and state, its contexts together.
    shown, bad, draft = {}, [], {}
    for (k, c), (d, s) in diff.items():
        line = known.get((k, c))
        if line is None:
            state, why = "NEW", "known only for the other OS" if (k, c) in other else ""
            draft[k, c] = s
        elif line[0] != s:
            state, why = "MOVED", "known as %s: %s" % line
        else:
            state, why = "known", line[1]
        if state != "known" or a.show_known:
            shown.setdefault((rank(d, s), k, d, s, state, why), []).append(c)
        if state != "known":
            bad.append((rank(d, s), k, c))
    last = None
    for (r, k, d, s, state, why), cs in sorted(shown.items(), key=lambda e: e[0]):
        if r != last:
            print("\n%d. %s" % (r, RANKS[r]))
            last = r
        print("  %-5s %-13s %-58s device=%-14s apksim=%s%s" % (state, dp.context_field(cs), k, d, s, "   # " + why if why else ""))
    if a.draft:
        print()
        for k, cs, s in dp.merged(draft):
            print("\t".join([k, dp.context_field(cs), s, "?"]))
    stale, hidden = {}, {}
    for (k, c) in known:
        if (k, c) in diff:
            continue
        # A member of an object that a side does not have now says nothing: its line stays for when the object is back.
        gone = next((o for side in (got, want) if (k, c) not in side for o in [follows(side, k, c)] if o), None)
        if gone:
            hidden.setdefault((gone, c), []).append(k)
        else:
            stale.setdefault(k, []).append(c)
    for (o, c), ks in sorted(hidden.items()):
        print("  not compared: %d known lines of %s's members (%s), which is null or throws: keep them" % (len(ks), o, c))
    for k in sorted(stale):
        print("  STALE %-13s %s: no longer differs, delete its line or context from %s" % (dp.context_field(stale[k]), k, os.path.basename(a.known)))
    if bad or stale:
        print("\nFAIL: %d new or moved differences, %d stale lines" % (len(bad), len(stale)))
        sys.exit(1)
    print("ok: every difference is a known one")


if __name__ == "__main__":
    main()
