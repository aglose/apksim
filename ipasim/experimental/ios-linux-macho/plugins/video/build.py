#!/usr/bin/env python3
"""Builds the plugin "video" (PLUGINS.md): decoders of FFmpeg behind runtime/media_decoder.h.

  plugins/video/build.py [DEST]      into DEST/video, by default build/plugins/video
  plugins/video/build.py --fetch     only gets the sources
  plugins/video/build.py --native F  the same library for this machine, with sanitizers, into the folder F for tests/video.py
  plugins/video/build.py --guarded F the library for arm64, whose scaler writes up to a page that is closed, for the same

VIDEO_DECODERS (default h264; hevc and vp9 can be added) and AUDIO_DECODERS (default aac,mp3float; empty for none) say what is in it, as for
the Android image (docker/Dockerfile, docs/linux-docker.md "Video"): the same release of FFmpeg, checked by SHA-256, and only its parts under
the LGPL 2.1 or later. H.264, HEVC and AAC are under patents in many countries, and no licence here is one for those: README.md beside this.

Needs make, xz, and a C compiler for arm64: clang with APKSIM_ARM64_SYSROOT, as `build.py host`, or without that cc on an arm64 machine.
$APKSIM_FFMPEG_TARBALL names a copy of the archive to use instead of ffmpeg.org's. What was configured alike is not compiled again.
"""
import hashlib
import os
import pathlib
import platform
import re
import shutil
import subprocess
import sys
import tarfile
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
RUNNER = HERE.parent.parent
OUT = pathlib.Path(os.environ.get("APKSIM_VIDEO_BUILD", RUNNER / "build" / "ffmpeg"))
VERSION = "7.1.5"  # docker/Dockerfile has the same
SHA256 = "de668509caf9e35e3cd162473441fdb29538c6d96ed080292b3cf9e6fc5d558f"
KNOWN = {"h264", "hevc", "vp9"}, {"aac", "mp3float"}
PARSERS = "aac,aac_latm,mpegaudio"


def stop(why):
    sys.exit(f"plugins/video/build.py: {why}")


def run(*command, log=None, **k):
    r = subprocess.run([str(c) for c in command], stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, **k)
    if log:
        log.write_text(r.stdout)
    if r.returncode:
        stop(f"{command[0]} failed\n{r.stdout[-3000:]}")
    return r.stdout


def decoders():
    wanted = []
    for name, known, usual in zip(("VIDEO_DECODERS", "AUDIO_DECODERS"), KNOWN, ("h264", "aac,mp3float")):
        some = [d.strip() for d in os.environ.get(name, usual).split(",") if d.strip()]
        if extra := set(some) - known:
            stop(f"{name}: {', '.join(sorted(extra))}: there are {', '.join(sorted(known))}")
        wanted += sorted(set(some))
    if not wanted:
        stop("no decoder was asked for")
    return wanted


def sources():
    src = OUT / f"ffmpeg-{VERSION}"
    if (src / "configure").exists():
        return src
    OUT.mkdir(parents=True, exist_ok=True)
    local, archive = os.environ.get("APKSIM_FFMPEG_TARBALL"), OUT / "ffmpeg.tar.xz"
    try:
        with (open(local, "rb") if local else urllib.request.urlopen(f"https://ffmpeg.org/releases/ffmpeg-{VERSION}.tar.xz", timeout=60)) as r:
            data = r.read()
    except OSError as e:
        stop(f"cannot get the sources: {e}")
    if (got := hashlib.sha256(data).hexdigest()) != SHA256:
        stop(f"the SHA-256 of the archive is {got}, not {SHA256}")
    archive.write_bytes(data)
    with tarfile.open(archive) as t:
        t.extractall(OUT / "new", filter="data")
    (OUT / "new" / src.name).rename(src)
    archive.unlink()
    return src


def compiler(native):
    """The command, what linking needs more, and what configure is told of it."""
    if native:
        return ["clang"], ["-fuse-ld=lld"], []
    if platform.machine() in ("aarch64", "arm64") and not os.environ.get("APKSIM_ARM64_SYSROOT"):
        return [os.environ.get("CC", "cc")], [], []
    root = pathlib.Path(os.environ.get("APKSIM_ARM64_SYSROOT") or RUNNER / "build" / "sysroot-arm64")
    if not (root / "usr" / "include").is_dir():
        stop("set APKSIM_ARM64_SYSROOT to a copy of the dev image's /usr (see Dockerfile)")
    clang = next((c for c in ("clang-18", "clang") if shutil.which(c)), None) or stop("needs clang")
    return ([clang, "--target=aarch64-linux-gnu", f"--sysroot={root}"], ["-fuse-ld=lld", f"-B{root}/usr/lib/aarch64-linux-gnu"],
            ["--enable-cross-compile", "--arch=aarch64", "--target-os=linux", "--ar=llvm-ar" if shutil.which("llvm-ar") else "--ar=llvm-ar-18",
             "--ranlib=llvm-ranlib" if shutil.which("llvm-ranlib") else "--ranlib=llvm-ranlib-18", "--nm=llvm-nm" if shutil.which("llvm-nm") else "--nm=llvm-nm-18", "--strip=true"])


def ffmpeg(wanted, native):
    src = sources()
    cc, ld, more = compiler(native)
    checks = ["-fsanitize=address,undefined", "-fno-sanitize-recover=undefined"] if native else []
    parsers = ",".join([d for d in wanted if d in KNOWN[0]] + [PARSERS])
    options = ["--disable-everything", "--disable-programs", "--disable-doc", "--disable-network", "--disable-autodetect", "--disable-debug", "--disable-avdevice",
               "--disable-avformat", "--disable-avfilter", "--disable-swresample", "--enable-pic", "--enable-static", "--disable-shared", "--enable-pthreads",
               f"--enable-decoder={','.join(wanted)}", f"--enable-parser={parsers}", "--enable-bsf=vp9_superframe_split", "--enable-swscale"]
    # In FFmpeg's own code only the memory is checked: shifts of negative numbers and the like are everywhere in it, and known.
    options += [f"--cc={' '.join(cc)}", f"--extra-ldflags={' '.join(ld + checks[:1])}", *more, *(["--disable-x86asm", "--extra-cflags=-fsanitize=address -O1"] if native else [])]
    key = hashlib.sha256(repr((VERSION, options)).encode()).hexdigest()[:12]
    at = OUT / f"{'native' if native else 'arm64'}-{key}"
    if not (at / "done").exists():
        shutil.rmtree(at, ignore_errors=True)
        at.mkdir(parents=True)
        run(src / "configure", *options, cwd=at, log=at / "configure.log")
        config = (at / "config.h").read_text()
        for name in "GPL", "GPLV3", "LGPLV3", "NONFREE", "VERSION3":
            if re.search(rf"#define CONFIG_{name} 1", config):
                stop(f"CONFIG_{name} is on: the plugin has only what is under the LGPL 2.1")
        if "LGPL version 2.1 or later" not in config:
            stop("config.h does not say LGPL version 2.1 or later")
        run("make", f"-j{os.environ.get('JOBS') or os.cpu_count()}", cwd=at, log=at / "make.log")
        (at / "done").write_text("")
    return src, at, cc, ld, options


def library(wanted, to, native=False, guarded=False):
    src, at, cc, ld, options = ffmpeg(wanted, native)
    checks = ["-fsanitize=address,undefined", "-fno-sanitize-recover=undefined", "-g"] if native else ["-DAPX_TEST_GUARD"] if guarded else []
    to.parent.mkdir(parents=True, exist_ok=True)
    text = run(*cc, *ld, "-O2", "-std=gnu11", "-Wall", "-Wextra", "-Werror", "-Wno-missing-field-initializers", "-Wno-deprecated-declarations", "-fPIC", "-fvisibility=hidden", "-shared", *checks,
               f'-DAPX_FFMPEG="{VERSION}"', f'-DAPX_DECODERS="{", ".join(wanted)}"', "-I", RUNNER / "runtime", "-I", at, "-I", src, "-o", to, HERE / "media_decoder.c",
               "-Wl,--exclude-libs,ALL", "-Wl,-Bsymbolic", "-Wl,--gc-sections", "-Wl,-z,noexecstack", *([] if native else ["-Wl,-z,defs", "-Wl,-s", "-Wl,-soname,libapxvideo.so"]),
               *(at / f"lib{n}/lib{n}.a" for n in ("avcodec", "swscale", "avutil")), "-lm", "-lpthread")
    if text.strip():
        print(text, file=sys.stderr)
    return src, at, options


def main():
    args = sys.argv[1:]
    if args == ["--fetch"]:
        sources()
        return
    wanted = decoders()
    if args[:1] == ["--native"]:
        library(wanted, pathlib.Path(args[1]) / "libapxvideo.so", native=True)
        return
    if args[:1] == ["--guarded"]:
        library(wanted, pathlib.Path(args[1]) / "libapxvideo.so", guarded=True)
        return
    plugin = pathlib.Path(args[0] if args else RUNNER / "build" / "plugins") / "video"
    fresh = plugin.with_name(".video.new")
    shutil.rmtree(fresh, ignore_errors=True)
    src, at, options = library(wanted, fresh / "lib" / "libapxvideo.so")
    nm = next(n for n in ("llvm-nm", "llvm-nm-18", "nm") if shutil.which(n))
    names = [line.split()[-1] for line in run(nm, "-D", "--defined-only", fresh / "lib" / "libapxvideo.so").splitlines()]
    if names != ["apx_media_decoder_table"]:
        stop(f"the library exports {names}")
    (fresh / "LICENSES").mkdir()
    shutil.copy(src / "COPYING.LGPLv2.1", fresh / "LICENSES" / "FFmpeg.LGPL-2.1.txt")
    shutil.copy(HERE.parents[3] / "LICENSE", fresh / "LICENSES" / "apksim.Apache-2.0.txt")
    own = [o for o in options if not o.startswith(("--cc=", "--extra-", "--ar=", "--ranlib=", "--nm=", "--strip="))]
    (fresh / "LICENSES" / "FFmpeg.txt").write_text(
        f"lib/libapxvideo.so holds parts of FFmpeg {VERSION} (libavcodec, libavutil and libswscale), unmodified, under the GNU Lesser General Public\n"
        "License 2.1 or later (FFmpeg.LGPL-2.1.txt).\n\n"
        f"Sources:    https://ffmpeg.org/releases/ffmpeg-{VERSION}.tar.xz\nSHA-256:    {SHA256}\nConfigured: {' '.join(own)}\n\n"
        "To put another version in its place, change plugins/video/build.py of apksim (experimental/ios-linux-macho) and run it: the rest of the\n"
        "library is its media_decoder.c, under the Apache License 2.0 (apksim.Apache-2.0.txt).\n\n"
        "These are licences of the code. They say nothing of patents on H.264, HEVC and AAC.\n")
    shutil.copy(HERE / "apksim-plugin.properties", fresh)
    shutil.rmtree(plugin, ignore_errors=True)
    fresh.rename(plugin)
    size = (plugin / "lib" / "libapxvideo.so").stat().st_size
    print(f"built {plugin}: {', '.join(wanted)}, {size / 1e6:.1f} MB")


main()
