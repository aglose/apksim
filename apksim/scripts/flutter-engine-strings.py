#!/usr/bin/env python3
"""Whether Flutter's debug engines still have what the native loader changes in them (native/elfloader.c,
dart_write_protect): "--no_write_protect_code" and "--background_compilation", each once and whole, and reads of the
cache type register, which macOS traps. Run it on a new Flutter version before its first users do.

Usage: flutter-engine-strings.py [VERSION | libflutter.so]... [--dir DIR]
  VERSION  a Flutter release (3.50.4): its arm64 debug engine is downloaded, 12 to 190 MB, checked against the MD5 the
           server gives and kept in DIR (default work/engines)
  file     a libflutter.so taken from an APK or an engine archive
Prints one line per engine. Exit 0 when each debug engine has both strings and no other engine has the first, else 1."""
import argparse, base64, hashlib, re, subprocess, sys, zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STORAGE = "https://storage.googleapis.com/flutter_infra_release/flutter"
ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
ap.add_argument("engines", nargs="+", metavar="VERSION|FILE")
ap.add_argument("--dir", default=str(ROOT / "work/engines"))
args = ap.parse_args()


def curl(url, *options):
    return subprocess.run(["curl", "-fsSL", *options, url], check=True, stdout=subprocess.PIPE).stdout.decode()


def engine(version):
    """The release's debug libflutter.so, and the engine revision."""
    here = Path(args.dir) / version
    so = here / "lib/arm64-v8a/libflutter.so"
    revision = here / "rev"
    if not so.exists():
        here.mkdir(parents=True, exist_ok=True)
        rev = curl(f"https://raw.githubusercontent.com/flutter/flutter/{version}/bin/internal/engine.version").strip()
        archive, url = here / "artifacts.zip", f"{STORAGE}/{rev}/android-arm64/artifacts.zip"
        headers = curl(url, "-o", str(archive), "-D", "-")
        want = re.findall(r"(?im)^x-goog-hash:.*md5=([^,\s]+)", headers)[-1]
        with open(archive, "rb") as f:
            got = base64.b64encode(hashlib.file_digest(f, "md5").digest()).decode()
        if got != want:
            sys.exit(f"{url}: MD5 {got}, the server says {want}")
        with zipfile.ZipFile(archive) as z, z.open("flutter.jar") as jar, zipfile.ZipFile(jar) as j:
            j.extract("lib/arm64-v8a/libflutter.so", here)
        archive.unlink()
        revision.write_text(rev + "\n")
    return so, revision.read_text().strip()[:12]


bad = 0
for name in args.engines:
    file, revision = (Path(name), "-") if Path(name).is_file() else engine(name)
    b = file.read_bytes()
    no, background, service = (b.count(b"\0" + s + b"\0") for s in (b"--no_write_protect_code", b"--background_compilation", b"kernel-service"))
    at = b.find(b' on "android_')
    dart = b[b.rfind(b"\0", 0, at) + 1:at].decode() if at > 0 else "?"
    reads = sum(m.start() % 4 == 0 for m in re.finditer(rb"[\x20-\x3f]\x00\x3b\xd5", b))  # mrs xN, ctr_el0
    ok = (no, background) == (1, 1) if service else no == 0
    bad += not ok
    print(f"{'ok  ' if ok else 'FAIL'}  {name}  {'debug' if service else 'no JIT'}  engine {revision}  Dart {dart.split(' (')[0]}  "
          f"--no_write_protect_code x{no}  --background_compilation x{background}  ctr_el0 reads {reads}  "
          f"sha256 {hashlib.sha256(b).hexdigest()[:16]}")
sys.exit(bool(bad))
