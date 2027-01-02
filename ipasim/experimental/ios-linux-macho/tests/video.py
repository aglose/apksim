#!/usr/bin/env python3
"""The plugin "video" by itself: fuzzed with sanitizers on this machine, and what the arm64 library makes of whole films compared with that.

  python3 tests/video.py [HOW OFTEN]     each clip of apps/CheckVideo is damaged that many times, by default 60

It builds FFmpeg once more with AddressSanitizer (plugins/video/build.py --native; some minutes the first time), with HEVC and VP9 in it. The arm64
library is that of build/plugins/video, if it is there, and runs in this machine's emulator when it has to.
"""
import os
import pathlib
import platform
import subprocess
import sys

HERE = pathlib.Path(__file__).resolve().parent
RUNNER = HERE.parent
MORE = HERE / "films"  # of kinds that a phone does not play
CLIPS = RUNNER / "apps" / "CheckVideo" / "Resources"
OUT = RUNNER / "build" / "video-check"
MOST = 1200  # MB of memory with the sanitizer's own


def run(*command, env=None):
    r = subprocess.run([str(c) for c in command], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", env={**os.environ, **(env or {})})
    if r.returncode or "Sanitizer" in r.stdout:
        sys.exit(f"{' '.join(map(str, command[:4]))}: exit {r.returncode}\n{r.stdout[-6000:]}")
    return r.stdout


def build(exe, cc, *more):
    source = [HERE / "video_fuzz.c", *(RUNNER / "frameworks" / "System" / "AVFoundation" / f for f in ("MediaFile.c", "MediaSamples.c"))]
    run(*cc, "-O1", "-g", "-std=gnu11", "-Wall", "-Wextra", "-Wno-multichar", "-Wno-four-char-constants", *more, *source, "-o", exe, "-ldl", "-lm")


def main():
    count = int(sys.argv[1]) if len(sys.argv) > 1 else 60
    OUT.mkdir(parents=True, exist_ok=True)
    make = [sys.executable, RUNNER / "plugins" / "video" / "build.py"]
    run(*make, "--native", OUT, env={"VIDEO_DECODERS": "h264,hevc,vp9"})
    native, lib = OUT / "native", OUT / "libapxvideo.so"
    build(native, ["clang"], "-fsanitize=address,undefined", "-fno-sanitize-recover=undefined", "-Wl,-export-dynamic")
    clips = sorted([*CLIPS.iterdir(), *MORE.iterdir(), *(RUNNER / "apps" / "CheckPlayer" / "Resources").glob("unknown.mp4")])
    films = [c for c in clips if c.suffix in (".mp4", ".mov", ".m4a") and c.name != "slow.mov"]  # which is not coded
    print(run(native, lib, "about", "-").strip())
    whole = {c.name: run(native, lib, "play", c) for c in films}
    for name, text in whole.items():
        if "not converted" in text or not text:
            sys.exit(f"{name}: {text[:500]}")
    if ": 144x96," not in whole["crop.mp4"]:
        sys.exit(f"what the stream cuts off is there: {whole['crop.mp4'][:200]}")
    for c in films:
        if c.suffix != ".m4a" and c.name not in ("unknown.mp4", "mp3.mp4") and (text := run(native, lib, "range", c)):
            sys.exit(f"{c.name}: {text}") if "wrong" in text else None
    for c in (c for c in films if c.suffix != ".m4a" and c.name != "mp3.mp4"):  # odd sizes, with two kinds of rubbish in new memory
        one, two = (run(native, lib, "odd", c, env={"ASAN_OPTIONS": f"max_malloc_fill_size=100000000:malloc_fill_byte={n}"}) for n in (17, 200))
        if one != two or "wrong" in one or "not converted" in one:
            sys.exit(f"{c.name}, at an odd size: {one[:500]}\n{two[:500]}")
    print("whole films:", ", ".join(f"{n} {t.count(chr(10))}" for n, t in whole.items()))

    plugin = RUNNER / "build" / "plugins" / "video" / "lib" / "libapxvideo.so"
    if plugin.exists():
        root = os.environ.get("APKSIM_ARM64_SYSROOT")
        arm = platform.machine() in ("aarch64", "arm64")
        if not arm and not root:
            sys.exit("set APKSIM_ARM64_SYSROOT, or remove build/plugins/video")
        build(OUT / "arm64", ["cc"] if arm else ["clang", "--target=aarch64-linux-gnu", f"--sysroot={root}", "-fuse-ld=lld", f"-B{root}/usr/lib/aarch64-linux-gnu"])
        its = run(OUT / "arm64", plugin, "about", "-").strip()
        print("arm64:", its)
        has = its.split("; ")[1]
        same = 0
        for c in films:
            codec = 2 if c.name in ("unknown.mp4", "vp9.mp4") else 4 if c.name == "mp3.mp4" else 1 if "hevc" in c.name else 3 if c.suffix == ".m4a" else 0
            if has[codec] == "0":
                continue
            got = run(OUT / "arm64", plugin, "play", c)
            # Decoding is exact by the standard; the scaler's fast loops may round otherwise, so the last sum may be another.
            strip = lambda t: [line.rsplit(",", 1)[0] for line in t.splitlines()]
            if strip(got) != strip(whole[c.name]):
                sys.exit(f"{c.name} is decoded otherwise on arm64:\n{got[:1500]}\n{whole[c.name][:1500]}")
            same += got == whole[c.name]
        print(f"arm64: the same pictures, {same} films also when scaled")
        guarded = OUT / "guarded" / "libapxvideo.so"
        names = ("h264", "hevc", "vp9"), ("aac", "mp3float")
        some = [",".join(n for n, there in zip(part, flags) if there == "1") for part, flags in zip(names, (has[:3], has[3:]))]
        run(*make, "--guarded", guarded.parent, env=dict(zip(("VIDEO_DECODERS", "AUDIO_DECODERS"), some)))
        for c in films:  # whole ones as well: they have more pictures
            run(OUT / "arm64", guarded, "play", c)
        print(f"arm64: damaged films, {run(OUT / 'arm64', guarded, 'fuzz', 2, max(1, count // 4), *films).strip()} MB at most")
    kb = int(run(native, lib, "fuzz", 1, count, *films))
    print(f"{len(films) * count} damaged films, {kb} MB at most")
    if kb > MOST:
        sys.exit(f"more than {MOST} MB")


main()
