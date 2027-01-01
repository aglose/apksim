#!/usr/bin/env python3
"""Writes runtime/src/main/resources/dev/apksim/compat-table.tsv from a device's `dumpsys platform_compat` and/or
the framework jar's `*_compat_config.xml` files.

One line per compat change: ID, NAME, SINCE, FLAGS, tab separated, sorted by ID so a regeneration diffs cleanly.
SINCE is enableSinceTargetSdk (enableAfterTargetSdk + 1; 0 when the change has none: enabled for every app unless
FLAGS says otherwise); FLAGS is `disabled` (off unless an override turns it on: off here), `logging` (loggingOnly:
on) or `-`. Per-package overrides are ignored.

  scripts/gen-compat-table.py [-s SERIAL] [--from FILE] [--jar FRAMEWORK.jar] [-o OUT]
  scripts/gen-compat-table.py --merge-jar FRAMEWORK.jar [-o OUT]
"""
import argparse, re, subprocess, sys, pathlib, zipfile, xml.etree.ElementTree as ET

ROOT = pathlib.Path(__file__).resolve().parent.parent
LINE = re.compile(r"ChangeId\((\d+); name=([^;)]+)((?:; [^;]*?)*)\)$")

def parse_dumpsys(text):
    rows = {}
    for raw in text.splitlines():
        raw = raw.strip()
        if not raw.startswith("ChangeId("):
            continue
        # Drop the override maps first: package names there may contain ';'-free text but are long.
        flat = re.sub(r"; (?:packageOverrides|rawOverrides)=\{[^}]*\}", "", raw)
        m = LINE.match(flat)
        if not m:
            raise SystemExit("cannot parse: " + raw[:200])
        cid, name, rest = int(m.group(1)), m.group(2), m.group(3)
        since, flag = 0, "-"
        for part in [p.strip() for p in rest.split(";") if p.strip()]:
            if part.startswith("enableSinceTargetSdk="):
                since = int(part.split("=")[1])
            elif part == "disabled":
                flag = "disabled"
            elif part == "loggingOnly":
                flag = "logging"
            elif part == "overridable":
                pass
            else:
                raise SystemExit("unknown attribute %r in: %s" % (part, flat))
        rows[cid] = (name, since, flag)
    return rows

def parse_tsv(path):
    rows = {}
    for line in path.read_text().splitlines():
        if not line or line.startswith("#"):
            continue
        cid, name, since, flag = line.split("\t")
        rows[int(cid)] = (name, int(since), flag)
    return rows

def parse_jar(jar_path):
    rows = {}
    with zipfile.ZipFile(jar_path) as z:
        for entry in sorted(z.namelist()):
            if not entry.endswith("compat_config.xml"):
                continue
            root = ET.fromstring(z.read(entry))
            for el in root.findall(".//compat-change"):
                cid = int(el.attrib["id"])
                name = el.attrib["name"]
                if "enableSinceTargetSdk" in el.attrib:
                    since = int(el.attrib["enableSinceTargetSdk"])
                elif "enableAfterTargetSdk" in el.attrib:
                    since = int(el.attrib["enableAfterTargetSdk"]) + 1
                else:
                    since = 0
                if el.attrib.get("disabled") == "true":
                    flag = "disabled"
                elif el.attrib.get("loggingOnly") == "true":
                    flag = "logging"
                else:
                    flag = "-"
                if cid in rows and rows[cid] != (name, since, flag):
                    raise SystemExit("conflicting XML entries for %d: %r vs %r (%s)" % (cid, rows[cid], (name, since, flag), entry))
                rows[cid] = (name, since, flag)
    if len(rows) < 100:
        raise SystemExit("only %d XML changes in %s: not a framework jar?" % (len(rows), jar_path))
    return rows

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("-s", "--serial")
    ap.add_argument("--from", dest="src", help="read a saved dumpsys instead of asking adb")
    ap.add_argument("--jar", help="overlay *_compat_config.xml from a framework jar onto the dumpsys table")
    ap.add_argument("--merge-jar", help="overlay *_compat_config.xml from a framework jar onto the existing -o table")
    ap.add_argument("-o", "--out", default=str(ROOT / "runtime/src/main/resources/dev/apksim/compat-table.tsv"))
    a = ap.parse_args()
    out = pathlib.Path(a.out)
    jar_rows = {}
    if a.merge_jar:
        rows = parse_tsv(out)
        jar_rows = parse_jar(a.merge_jar)
        rows.update(jar_rows)
        source_note = "%d framework ids from %s *_compat_config.xml + %d extra ids from API 36 device dumpsys" % (
            len(jar_rows), pathlib.Path(a.merge_jar).name, len(rows) - len(jar_rows))
    else:
        if a.src:
            text = pathlib.Path(a.src).read_text()
        else:
            cmd = ["adb"] + (["-s", a.serial] if a.serial else []) + ["shell", "dumpsys", "platform_compat"]
            text = subprocess.run(cmd, check=True, capture_output=True, text=True).stdout
        rows = parse_dumpsys(text)
        if len(rows) < 100:
            raise SystemExit("only %d changes: not a platform_compat dump?" % len(rows))
        if a.jar:
            jar_rows = parse_jar(a.jar)
            rows.update(jar_rows)
            source_note = "%d framework ids from %s *_compat_config.xml + %d extra ids from dumpsys" % (
                len(jar_rows), pathlib.Path(a.jar).name, len(rows) - len(jar_rows))
        else:
            source_note = "from dumpsys platform_compat"
    out.parent.mkdir(parents=True, exist_ok=True)
    with out.open("w") as f:
        f.write("# id\tname\tenableSinceTargetSdk\tflags. Generated by scripts/gen-compat-table.py (%s); do not edit.\n" % source_note)
        for cid in sorted(rows):
            n, s, fl = rows[cid]
            f.write("%d\t%s\t%d\t%s\n" % (cid, n, s, fl))
    print("%s: %d changes (%s)" % (out, len(rows), source_note))

main()
