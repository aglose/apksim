# apksim on Linux (Docker, CI)

apksim also runs on Linux, headless, in a ~680 MB image (`docker/Dockerfile`; ~565 MB with `--build-arg ENABLE_WEBVIEW=0`, 488 MB before Mesa), for x86_64
(linux/amd64) and arm64 (linux/arm64). Each runs natively on its own CPU: x86_64 CI runners, arm64 runners (GitHub's
`ubuntu-24.04-arm`, Graviton) and Apple Silicon Macs. The amd64 image also runs on Apple Silicon under Rosetta, at
about half the speed of the arm64 one there.

For a choice of native runners with both APK ABIs available, start with x86_64 at equal per-minute rates.
On four GitHub cores, six workers took 30 s on x86_64 and 33 s on arm64 for the same 972 tests.
For the test phase alone, arm64 would cost less below 30/33 of the x86_64 rate. Compare the whole job,
including image download and billing increments, before choosing. See [runner recipes](parallel.md#runner-recipes).

## Prebuilt image

Each release publishes the image as `ghcr.io/aglose/apksim:VERSION` (and `:latest`, moved when a release is
published), built and checked by `.github/workflows/release.yml`. The tag holds both architectures, so `docker pull`
gets the host's own; `VERSION-amd64` and `VERSION-arm64` name one (`main`'s newest build, which the next release is
made from, is in a package of its own, `ghcr.io/aglose/apksim-candidate`, for the release workflow alone; the
`candidate-amd64` and `candidate-arm64` tags here are from before that and no longer move). It holds the launcher, a trained startup cache,
Mesa for offscreen GLES, and `instrument.py`, `snapshot.py` and `drive.py` on the `PATH`, so another repository's CI needs nothing of
apksim but the image. Pin a version: a new release can change how apps translate.

```bash
# A whole androidTest suite in one container, JUnit XML beside the APKs (one process per test, 4 at a time)
docker run --rm -v "$PWD/out:/work" --entrypoint instrument.py ghcr.io/aglose/apksim:0.112.0 \
  app-debug.apk app-debug-androidTest.apk --isolate -j 4 --xml junit.xml
# A library's device-test APK (KMP androidDeviceTest) instruments itself: pass it as both
docker run --rm -v "$PWD/out:/work" ghcr.io/aglose/apksim:0.112.0 --instrument lib-androidTest.apk lib-androidTest.apk
```

A GitHub Actions job (on `ubuntu-24.04`, after the Gradle build of the APKs):

```yaml
      - name: Device tests on apksim
        run: |
          mkdir -p out && cp app/build/outputs/apk/debug/*.apk app/build/outputs/apk/androidTest/debug/*.apk out/
          docker run --rm -v "$PWD/out:/work" --entrypoint instrument.py ghcr.io/aglose/apksim:0.112.0 \
            app-debug.apk app-debug-androidTest.apk --xml junit.xml
      - uses: actions/upload-artifact@v4
        if: always()
        with: { name: apksim-tests, path: out/junit.xml }
```

`-e class|notClass|package|notPackage|annotation|notAnnotation` and `-- --device tablet` pass through as on the Mac (see `instrument.py
--help`). On a 4-CPU runner, run three suites at once (a container each) rather than one after another, split the
longest with `--shards 2`, and avoid `--isolate` where the suite allows: [parallel.md](parallel.md) has the
measurements (a large app's tests: 670 s one suite at a time, about 135 s that way). Tests run the Robolectric way on API 37 (AGENTS.md, "Instrumentation tests"), so keep an emulator for
anything that measures a real device, such as startup time.

## Build

Run these commands from `apksim/` in a source checkout:

```bash
scripts/build.sh                     # the image takes work/apksim.jar as it is
scripts/docker-build.sh              # apksim:latest; trains the AOT cache inside the image
scripts/docker-build.sh apksim:dev --build-arg TRAIN=0   # quicker, no AOT cache
scripts/docker-build.sh apksim:no-wv --build-arg ENABLE_WEBVIEW=0   # smaller image, WebView stays blank stand-in
scripts/docker-build.sh apksim:arm64 --platform linux/arm64   # the arm64 image (native on Apple Silicon)
```

On a Mac this needs a Docker engine: `brew install colima docker docker-buildx`, then
`colima start --vm-type vz --vz-rosetta --cpu 4 --memory 8` (Rosetta for the amd64 image; the arm64 one needs none). The build script runs Homebrew's buildx
directly, so `~/.docker/config.json` needs no plugin entry.

## Without Docker

For hosts that run no containers (a CI runner without Docker, or a tool that starts apksim itself), a release has the
same launcher, runtime and JRE as a tarball for each architecture: `apksim-VERSION-linux-x64.tar.gz` and
`apksim-VERSION-linux-arm64.tar.gz`, each with its hash in a `.sha256` file beside it. They appear some minutes after a
release is published. Releases made before the tarballs were added have only the image.

```bash
V=VERSION ARCH=x64   # a release's version; ARCH=arm64 on arm64
URL=https://github.com/aglose/apksim/releases/download/v$V
curl -fL --parallel --fail-early -O "$URL/apksim-$V-linux-$ARCH.tar.gz" -O "$URL/apksim-$V-linux-$ARCH.tar.gz.sha256" &&
sha256sum -c "apksim-$V-linux-$ARCH.tar.gz.sha256" &&
tar -xzf "apksim-$V-linux-$ARCH.tar.gz" -C /opt &&
"/opt/apksim-$V-linux-$ARCH/apksim" --headless --control 7400 app.apk
```

`scripts/package-linux.sh apksim:dev 0.0.0-dev dist` makes one from an image you built. It copies the files out and runs
nothing, so either architecture packages on any Linux host.

It is about 400 MB, and 650 MB unpacked. It needs glibc 2.38 or later (Ubuntu 24.04, Debian 13, Fedora 39), Bash, and
Python 3 for the scripts. It needs no JDK, and uses its own JRE whatever `JAVA_HOME` says (`APKSIM_JAVA` names
another). It never fetches anything to launch an APK.

- **State.** The install can be read-only. The startup cache, class caches and app data go to
  `${XDG_STATE_HOME:-~/.local/state}/apksim`, or to `APKSIM_HOME`.
- **Startup cache.** It holds the folder's path, so it is not in the tarball. Build it once where the tarball is unpacked:
  `apksim --train --headless app.apk` needs no network and works with any APK. To bake it into a machine image, set
  `APKSIM_HOME` to a folder of the image, train, and launch with the same `APKSIM_HOME`. Without it launches work and are
  slower.
- **System packages the image installs and a tarball cannot bring.** `libexpat1` (`android.util.Xml.parse` fails without it)
  and `tzdata`, with `tzdata-legacy` for old zone names such as `US/Pacific`: most hosts have the first two. Optional: Mesa for offscreen GLES (`libegl1
  libgles2 libegl-mesa0 libgl1-mesa-dri`), for `apksim serve` the encoders
  (`libopenh264-7 libvpx9 libopus0`), `iproute2` for an app's `VpnService` in a
  container (it also needs `--cap-add=NET_ADMIN --device /dev/net/tun`), and for WebView pages `libwebkit2gtk-4.1-0 xvfb libxtst6`. Without the last three a
  WebView stays blank, and the log says so. It never uses your own display.
- **Locale.** With none set, or `C`, the launcher uses `C.UTF-8`, so paths that are not ASCII work. A locale that the host
  does not have (`LANG=en_US.UTF-8` over ssh, say) leaves Java without UTF-8 names: use one it has, or none.
- **No sandbox**, as in the image, where the container is the boundary. Here the APK runs with your user's rights, and
  so do the web pages a WebView shows (WebKit's own sandbox is off): run only APKs you trust, or
  start apksim inside a sandbox of your own.

`scripts/package-linux-check.sh TARBALL APK OUT [IMAGE]` runs a tarball as a separate project would: from a folder
it must not write into, with no network and no JDK, driven by a client that shares no code with apksim. With IMAGE it runs the same
client on the image and fails unless both draw the same pixels.

## Run

```bash
# Screenshot after the first frame
docker run --rm -v "$PWD:/work" apksim:latest --exit-after-first-frame --shot out.png app.apk

# Script it over the control channel (bound to all interfaces inside the container, published on loopback only)
docker run -d --rm --name sim -p 127.0.0.1:7400:7400 -v "$PWD:/work" \
  apksim:latest --control 7400 --control-bind 0.0.0.0 app.apk
sleep 10   # docker's port proxy accepts before the app listens: wait for the app, then connect
python3 scripts/drive.py 7400 'tap 733 1533' 'shot /work/after.png' 'quit'

# The same, answering only clients that have the token (any process that can reach the published port otherwise can)
head -c 24 /dev/urandom | xxd -p > control-token
docker run -d --rm --name sim -p 127.0.0.1:7400:7400 -v "$PWD:/work" \
  apksim:latest --control 7400 --control-bind 0.0.0.0 --control-token-file /work/control-token app.apk
APKSIM_CONTROL_TOKEN_FILE=control-token python3 scripts/drive.py 7400 'tap 733 1533' 'quit'
```

Test runs work as on the Mac. `scripts/instrument.py --apksim` runs the image for each process, with the APKs in the
mounted folder (named relative to it) and the JUnit XML written on the host:

```bash
python3 scripts/instrument.py --apksim "docker run --rm -v $PWD/out:/work apksim:latest" \
  app.apk test.apk --xml out/junit.xml
```

A process that goes `--test-timeout` seconds (default 900) without a test starting or ending is killed, its container
with it: instrument.py adds `--cidfile` to `docker|podman run` and runs `docker rm -f` (killing the client alone leaves
the container running), reports that test timed out, and runs the rest in a new container. Each process gets a
cidfile of its own (docker refuses to run with one that exists, which would fail every shard but the first and any
relaunch), so a `--cidfile` given in `--apksim` is taken out of the command, and the ID of the last container to end
is written there.

Keep the cache between runs with a volume at `/opt/apksim/work/cache` (translated classes, the per-APK manifest and
native libraries, app data). Per-APK entries are keyed by the APK's contents and evicted past 2 GB or 14 days unused
(`-Dapksim.apkCacheMB`), never while a container on the volume uses one. The image's own cache holds one file, the
framework's inflated resource table (`cache/framework`, 17 MB, mapped by every launch); a volume mounted there hides
it, and the first run inflates it into the volume once. The volume must be writable (the launches' lock, the per-APK
entries and app data live in it; a launch on a read-only one stops with a line saying so). To share a pre-warmed cache
read-only, mount only its translated classes: `-v CACHE/classes:/opt/apksim/work/cache/classes:ro`, not
`CACHE:/opt/apksim/work/cache:ro`. Without one every `docker run` translates the app's classes again: for a large app's
journey run alone (one container per test, `instrument.py --isolate`) that was 15.6 s a test against 10.4-10.6 s with
the cache warm, under Rosetta.

```bash
python3 scripts/instrument.py --isolate -j 4 \
  --apksim "docker run --rm -v $PWD/out:/work -v $PWD/out/cache:/opt/apksim/work/cache apksim:latest" \
  app.apk test.apk --xml out/junit.xml
```

Containers started together can share it: files are written under a unique temporary name and renamed into place.
Not by PID: the image's JVM is PID 1 in every container, so four at once used to write the same temporary files. For no network, use `docker run --network none` (`--no-network` is
macOS-only).

A server in the image where people try an app in their browser (`apksim serve`, docs/serve.md) can offer the next step
to those on a Mac: with `--allow-beam --offer-install` the page shows a visitor without apksim how to install it and moves
their session, with its data, to their own Mac once its agent answers (docs/serve.md "Run on this Mac"). The image
itself needs nothing for it: the APK and the data go from the server to the visitor's agent.

## What differs from the Mac

| | Mac | Linux image |
|---|---|---|
| Window | Cocoa window | Headless only (`shot`, control channel) |
| WebView | WKWebView | WebKitGTK 4.1 on a private Xvfb (`libwebview.so`, lazy-loaded on first non-blank page; `--build-arg ENABLE_WEBVIEW=0` omits it for the blank stand-in). No H.264 `<video>` inside WebView in the published image |
| `PdfRenderer` | PDFKit | None: its constructor throws a NullPointerException |
| AGSL shaders | Metal | CPU (correct, slower) |
| H.264 (WebRTC) | VideoToolbox | libavcodec, software (see "Video" below) |
| `apksim serve`'s stream | VideoToolbox H.264 (High), JPEG | VP9 (`libvpx`, BSD, Profile 0, `VP9E_CONTENT_SCREEN`, ~2.5 ms a phone frame on arm64, +13-15 dB over OpenH264) when the browser decodes VP9, OpenH264 (Constrained Baseline) fallback (~2-3 ms), optional `libx264` High Profile (`--build-arg ENABLE_X264=1`, GPL, off in the published image; `APKSIM_H264_ENCODER=auto|x264|openh264`), JPEG. A video stream on either sends a settled screen once more as a lossless PNG to a page that asks (`still=1`, docs/serve.md "Stream"): 31-45 ms to encode on its own thread at nice 10 in the arm64 image, 91-128 KB for the test app's screens |
| MediaCodec video | VideoToolbox: H.264, HEVC | libavcodec, software, one thread per codec: H.264; HEVC only in an image built with it (see "Video" below) |
| MediaCodec audio (AAC, MP3, Opus, FLAC), AudioTrack | AudioToolbox, CoreAudio | Decoders: libavcodec's AAC (LC; HE-AAC untested) and MP3, and libopus, software; FLAC is apksim's own on both; libavcodec's AAC encoder (`libsimaudio.so`, see "Audio" below). AudioTrack: a virtual clock (`VirtualOut`) that times writes and feeds serve's sound tap, nothing played |
| GLES (test runs, offscreen) | ANGLE on Metal | Mesa llvmpipe (software), EGL's surfaceless platform (`EGL_PLATFORM=surfaceless`): pbuffers; a window surface is a pbuffer of its size, read back for its view, as on the Mac |
| Native code's own GLES (Flutter apps, games) | ANGLE on Metal, 4 samples where asked for | The same Mesa, on the CPU, one sample: curves have jagged edges. On by default, `--gles off` turns it off. Its compiled shaders are kept in `cache/shaders` of apksim's folder |
| App native code | `lib/arm64-v8a` | `lib/x86_64` on amd64, `lib/arm64-v8a` on arm64 (most APKs ship both); 4 KB-aligned libraries load too |
| Sandbox | `sandbox-exec` | The container |
| Warm launches (standby) | On by default | `apksim serve`: on by default (`--warm-standby 0` off). Other launches: opt-in, `APKSIM_STANDBY=1` (see "Warm launches" below) |
| JDK | 24 (`scripts/jdk.sh`: a JDK 24 found on the Mac, else Temurin 24 in `work/jdk-24`) | Temurin 24. JDK 25's AOT record mode verifies translated app classes and rejects them (missing stack maps), so training fails there |

Native libraries go through `native/elfloader.c` (shared with macOS, `#ifdef`s for x86_64 relocations and
TLS), `native/linux/bionic_linux.c` (bionic→glibc: only what differs, since both use the Linux kernel ABI and
the same calling convention), `native/bionic_common.c`, `native/bionic_signals.c`, `native/bionic_libc.c`, `native/bionic_fts.c` and `native/bionic_wchar.c` (shared with
macOS: `dlopen`, signals, stubs of missing imports, functions with other numbers or structs, `<fts.h>`, UTF-8 and locales) and `native/linux/jnibridge_linux.c` (no varargs translation needed). A function none of
them has is taken from glibc only if `scripts/native-census.tsv` says it behaves as Android's; any other is a missing
import (`docs/internals/native.md` "The native census"). On arm64, Android
code reads its stack-protector guard at `[TPIDR_EL0 + 0x28]`, which on Linux is glibc's thread pointer: the loader
rewrites each `mrs xN, tpidr_el0` into an `adrp` of a read-only page placed after the module, holding the guard
(on both Linux and macOS), and TLSDESC accesses resolve against that page. glibc's `pthread_mutex_t` and
`pthread_attr_t` are larger than bionic's on arm64 (48 and 64 bytes against 40 and 56), so the shim keeps a glibc
object beside each, as the Mac shim does. Both Linux shims map `setjmp`/`sigsetjmp` to glibc's `_setjmp`: glibc's
`setjmp` also saves the signal mask, past the end of bionic's smaller `jmp_buf`.

## Warm launches

A standby (AGENTS.md "Warm launches") is a JVM that has booted the framework and waits for the next launch, which
then skips the JVM's and the framework's start. On the Mac every launch uses one. In the image `apksim serve` keeps
one by default for its next session (`--warm-standby 0` or `APKSIM_STANDBY=0` turns it off; docs/serve.md), as a server
has a next launch; it starts none while its sessions are at `--max`. Any other launch uses one only when
`APKSIM_STANDBY=1` is set, since a container that runs one app or one suite has no next launch to keep it for. With
it, a launch's instance starts the next standby a second after its first frame (or on exit), and the next launch
hands over to it.

It pays off only in a container that outlives one launch, e.g. one kept running and launched into:

```bash
docker run -d --init --name sim -e APKSIM_STANDBY=1 -v "$PWD:/work" --entrypoint sleep apksim:latest infinity
docker exec sim apksim --headless --exit-after-first-frame app.apk   # cold; starts a standby on exit
docker exec sim apksim --headless app.apk                            # from the standby
```

Measured (arm64 image, 4 CPUs, the test app, its class cache warm; 7 interleaved pairs, 2026-12): first frame 516 ms
cold, 222 ms from a standby (amd64 image under Rosetta, 5 pairs: 1689 against 697 ms). An idle standby adds ~56 MB to
the container's (cgroup) memory on arm64 (~47 MB anonymous, ~138 MB resident with the shared AOT cache and libraries;
~105 MB on amd64) and uses 0.2-0.4% of a core;
it quits when the container's memory runs short (under a tenth of its cgroup limit and under 256 MB left, the
inactive file cache counted free; a heuristic, which may count a large active file cache as used), and the next launch is cold. The instance a standby becomes is not the launching
process's child, so the container's PID 1 must reap it when it exits: run long-lived containers with an init
(`docker run --init`), as `apksim serve` does itself (it runs under the image's tini when it is PID 1).

## Video

Apps' recorded H.264 video (MediaCodec: Media3/ExoPlayer, MediaPlayer-style players) decodes in the image:
`apksim.avc.decoder` is listed as on the Mac, and pictures draw into the player's TextureView or SurfaceView. The
published image has no HEVC decoder (`apksim.hevc.decoder` is not listed, as on a device without one, and one
`[apksim] MediaCodec video/hevc: no decoder in this image` line is logged): H.264 and HEVC are both patent-licensed
formats, and HEVC's licensing is the less settled, so the image apksim distributes leaves it out. An image you build
yourself gets it with `scripts/docker-build.sh TAG --build-arg VIDEO_DECODERS=h264,hevc`; MediaCodec lists whichever
decoders the library has. The decoder is FFmpeg's libavcodec (7.1.5, LGPL 2.1+, see THIRD-PARTY-NOTICES.md), built in the image's
build stage from the release tarball (checksum pinned in `docker/Dockerfile`) with only the decoders and parsers named
in `VIDEO_DECODERS` and libswscale, and linked statically into `libvtdecoder.so` with its symbols private, so an APK that brings
its own FFmpeg does not meet it. OpenH264, which the image has for `apksim serve`'s stream, was not used: no HEVC, no
interlaced or 10-bit, and a 1 MB limit on a compressed frame. Ubuntu's libavcodec package brings 34 dependencies.

Software decoding, one thread per codec. Measured on an Apple Silicon Mac (Colima, 4 CPUs), the test app's
`apksim://video` (a 1080p60 H.264 clip looping in a TextureView) over 20 s, twice each:

| Image | Pictures drawn | Dropped | Decode per picture | Slowest decode | CPU, whole process |
|---|---|---|---|---|---|
| arm64 (native) | 60.1-60.2 a second | 0 | 1.7-1.8 ms | 5 ms | ~0.5 core |
| amd64 (Rosetta) | 60.1 a second | 0 | 2.8 ms | 16 ms | ~0.85 core |

Not measured: a Linux host, 4K. The image is about 3 to 4 MB bigger for it (`libvtdecoder.so`: 2.8 MB arm64, 3.6 MB amd64).
`scripts/video-check.py` (run by `ci-smoke.sh` in both CI jobs) checks `selftest` on a small H.264 clip, that
`apksim://video` draws pictures without decode errors, and that no HEVC decoder is listed; with `--hevc`
(`VIDEO_CHECK_ARGS=--hevc` for `ci-smoke.sh`, for an image built with HEVC) it checks the HEVC clip too and that
ExoPlayer plays the Settings tab's HEVC clip to its end.

WebRTC: an app's libwebrtc (`org.webrtc`) is offered H.264 as on the Mac, decoded by the same libavcodec, so a live
camera stream from a WHEP server (go2rtc and the like) shows. `scripts/webrtc-check.py` (`ci-smoke.sh`) receives one
over a peer connection and checks the picture's colours and that it moves, and that libwebrtc's renderers show a frame's
rotation and mirroring (`SurfaceViewRenderer` too). Of a stream with B-frames libwebrtc drops
most pictures, as it wants them in capture order.

Limits: a stream whose decoder holds back more than five pictures loses the ones past that at its very end (the Mac
has the same limit); no local sound (no audio output; an AudioTrack's PCM still reaches a serve tab, AAC and MP3 are decoded: see "Audio"); MediaCodec's VP9 only in an image built with `VIDEO_DECODERS=h264,vp9` (the published one logs `no decoder here` at start), no AV1. `--video blank|off` work as on the Mac.

## Audio

MediaCodec lists `audio/mp4a-latm` (`apksim.aac.decoder`) and `audio/mpeg` (`apksim.mp3.decoder`) on Linux as on the Mac
(issue 548), so a player's audio renderer gets a decoder and writes the PCM to its AudioTrack, whose `VirtualOut` clock and
`AudioTap` already carry it to a serve tab. The decoders are FFmpeg's `aac` and `mp3float`, built in the image's build stage
from the same tarball as the video ones (`--build-arg AUDIO_DECODERS=aac,mp3float`, the default; empty leaves
the whole library out, and MediaCodec then lists no audio codec at all, neither the Opus decoder nor the AAC encoder below)
and linked statically into `libsimaudio.so` (`native/linux/avaudio_linux.c`: the Linux half of `dev.apksim.video.SimAudio`,
the decoders and the AAC encoder; the Mac's library also has the output) with its symbols private. Output is 16-bit interleaved PCM (libavcodec's float or planar frames converted in the library). The
decoder takes the stream's AudioSpecificConfig (csd-0), so an HE-AAC config's doubled rate and parametric stereo's two
channels are in the output format the app is told; HE-AAC signalled only in the frames (ADTS, MPEG-TS) is decoded with SBR by libavcodec, and the app is told the new rate and channels
when the first PCM with them arrives (`ShadowSimMediaCodec`, from the decoder's own report; `SimAudio.nativeSniffSbr` answers 0 here). HE-AAC is not
checked on Linux yet: the fixtures are AAC-LC and MP3.
The build stage decodes a 440 Hz tone per codec (`native/linux/avaudio_check.c`: access units, rate, channels, pitch, a reset, and
that an absent decoder does not open); the clips are `testapks/media-fixture/clip.aac` and `clip.mp3`.

`audio/opus` (`apksim.opus.decoder`) decodes with the distribution's `libopus0`, opened at run time (one or two channels).
The AAC encoder (`apksim.aac.encoder`, AAC-LC) is libavcodec's own, built with `--build-arg AUDIO_ENCODERS=aac` (the default;
empty leaves it out and MediaCodec lists none); the build stage encodes a tone and, when the AAC decoder is built too, decodes it back
(`avaudio_check --encode`, `--opus`). The H.264 encoder (`apksim.avc.encoder`) is the one serve's stream uses: OpenH264, so
baseline profile only, or x264's High in an image built with it. All three do what the Mac's do otherwise (docs/internals/media.md "Encoders").

The framework's MediaPlayer and SoundPool are heard the same way, Ogg Vorbis included (docs/internals/media.md "Sound of MediaPlayer and SoundPool");
`scripts/sound-check.py` listens to each format.

A serve tab whose browser decodes Opus gets the sound as Opus packets, about 140 kbit/s as sent for stereo where PCM is
1.9 Mbit/s (docs/serve.md "Sound"): the image encodes with libopus (BSD-3-Clause; Ubuntu's `libopus0`, opened at run
time by `libaudioenc.so`, `native/linux/opusenc_linux.c`, under 1% of a core per playing track). Without `libopus0` a
tab that asked gets PCM. The build stage encodes a tone and decodes it back (`native/linux/opusenc_check.c`: pitch,
level and SINAD per channel, each packet's TOC byte, the bit rate on noise, and that the check can fail).

## Measured (M4 Pro, Colima 4 vCPU)

The same source built as both images, run interleaved on a busy Mac (load average 6-7), 2026-11-05. Each `docker run`
is a fresh container, so no class cache: first frames include translating the app.

| | arm64 image (native) | amd64 image (Rosetta) |
|---|---|---|
| Test app, first frame | 3.4-3.6 s | 11.0-11.7 s |
| A large R8 app (loads `libsqliteJni.so` and WebRTC's `libjingle_peerconnection_so.so`), first frame | 3.1-3.3 s | 11.0-11.4 s |
| Test app's androidTest suite (104 tests, `instrument.py`, one container) | 15-16 s | 39-41 s |

On Apple Silicon the arm64 image is 2.5-3.5 times faster: Rosetta translates the JVM and every method it compiles.
Earlier, on a quieter machine, the amd64 image's first frame was ~7.0 s (Mac native: ~2.0 s). On CI runners each
image runs natively, so there the difference is the runners' own CPUs, not yet measured side by side.

Checked in the container: test app taps, navigation and SQLite (Trips list); the large app's sign-in screen and bottom
sheet with CPU-rendered AGSL backgrounds. The device controls work headless too (checked in the container): `--appearance dark`,
`rotate`, `locale`, `fontscale`, `open URL`, `permission allow`, `notifications`, `location`, `clipboard`.

## Memory

An idle instance of the test app, 40 s after its first frame, with a warm class cache (2026-11-15, the same Colima
VM; `/proc/PID/smaps`). RSS is what `stats` reports on Linux (`footprintMb`); the private anonymous part is what the
process alone holds, the rest file pages (the startup cache, DEX files, libraries) that processes of one image share
and the kernel can drop:

| RSS, MB (private anonymous) | Before | Now |
|---|---|---|
| arm64 image, idle | 413 (324) | 330 (203) |
| arm64, an animation running (the Shader tab) | 475 (385) | 412 (284) |
| arm64, idle again 30 s later | 476 (386) | 361 (233) |
| amd64 image under Rosetta, idle | 595 (501) | 492 (362) |
| amd64 under Rosetta, the animation running | 680 (572) | 572 (441) |
| Four arm64 instances in one container, in all (PSS) | | 957 (1,085 with the cache moved) |
| A large R8 app, arm64, idle at its first screen | 432 (352) | 351 (233) |
| CI's x86-64 runner, a serve session at the end of its check | 593-619 | 523-545 |

Rosetta's translator adds 160-180 MB to an instance; on a real x86-64 host (CI's runner) a session is near the arm64
figures. Three things changed (docs/perf-plan.md, "Memory in the Linux image", has the A/B runs and what each costs,
which is nothing measurable in frames or launch time):

- The Java heap's unused pages go back to the kernel 3 s after the screen goes still (`HeapTrim`, `madvise`;
  `--jvm -Dapksim.heapTrim=false` turns it off).
- The startup cache is mapped where it was built for (`-XX:ArchiveRelocationMode=0`; the JDK's default address is
  free on Linux), so ~38 MB of it stay file pages shared between instances instead of a private copy in each. It
  gives up the random placement of the JVM's class metadata: `-e APKSIM_AOT_RELOCATE=1` keeps the JDK's relocation,
  for a server whose sessions run APKs you do not trust.
- glibc's malloc is trimmed every 5 s (`-XX:TrimNativeHeapInterval=5000`; `--jvm -XX:TrimNativeHeapInterval=0` turns
  it off): it keeps what was freed in each thread's arena otherwise, about 35 MB after a launch and more after a busy
  screen.

Test processes (`--instrument`) get the last two; the heap trim is the running instance's.

On a machine with 128 GB of memory or more, the JVM's default heap (a quarter of it) would turn compressed pointers
off, and with them the startup cache; the launcher's `-XX:+UseCompressedOops` caps that default at ~30 GB instead.
An `--jvm -Xmx` of 32 GB or more still turns the cache off (31 GB keeps it).

## CI (GitHub Actions)

`.github/workflows/ci.yml` runs on pushes to `main` and on pull requests, on `ubuntu-latest` (a change to docs alone
skips the build and the tests, and a newer push to a pull request cancels its older run): it fetches the libraries (`gradle deps`),
compiles the runtime with JDK 24 (`scripts/build.sh` takes `JAVA_HOME` on Linux), builds the test app and the image
(`scripts/docker-build.sh`) in its `build` job, then runs `quick-checks` (`scripts/run-quick-checks.py`) and nine
`linux` legs side by side (`app`, `timing`, `serve`, `replay`, `crawl`, `sweep`, `suites`, `options`, `tools`), `linux-minified` for the R8 build, and `linux-flutter` for a Flutter app, when a change can reach one. `scripts/ci-leg.sh LEG` runs one: parts
of `scripts/ci-smoke.sh` (`SMOKE_PARTS`: `app`, `minified`, `timing`, `device`, `replay`, `bisect`, `crawl`, `sweep`, `evidence`, `serve`, `share`, `flutter`) and of
`scripts/ci-tests.sh` (the test app's androidTest suite). The smoke test checks the first
frame, then over the control channel switches to Trips, renames a trip (a SQLite write) and checks the list shows the
new name, and goes on from there. Screenshots and logs are uploaded as each leg's `smoke-LEG` artifact. `build-arm64`
and four `linux-arm64` legs (`app`, `serve-tests`, `device-replay`, `crawl`, rolled up as `linux-smoke-arm64`) run every
smoke part with the arm64 image on `ubuntu-24.04-arm` (`flutter` where a change can reach it), without the adb device check (adb is x86_64-only on Linux), plus the
test app's suite; its APKs come from `build`, since Google's Android build tools are x86_64-only on Linux too. Run the
same test locally (all parts unless `SMOKE_PARTS` names some, e.g. `SMOKE_PARTS="app serve"`). `flutter` is skipped until
`testapks/flutter-fixture/build.sh release` has built its APKs, which downloads the 1.5 GB Flutter SDK and needs an Android SDK with an NDK:

```bash
scripts/docker-build.sh apksim:ci
scripts/ci-smoke.sh apksim:ci testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk work/smoke
scripts/docker-build.sh apksim:ci-arm64 --platform linux/arm64   # the arm64 image; ci-smoke.sh runs its platform
```

Keep the output folder under your home folder: Colima shares only that with its VM. The jobs above cover the Linux
path only. A workflow of its own, `startup-gate.yml`, times launches on a Mac ([startup gate](startup-gate.md)); the Mac
window, Metal and VideoToolbox are not checked in CI.

## Maestro in Docker

`apksim maestro APP.apk FLOW.yaml` works in the image from 0.103.0 on; 0.102.0 and older images
do not have its script. The image leaves out what only this command needs, to stay small: grpcio, `adb` and the Maestro
CLI, about 270 MB unpacked. The command names whatever is missing. Build an image of your own that adds them, with the
version of apksim you pin for `VERSION`. The image already has the Java that Maestro runs on.

```dockerfile
FROM ghcr.io/aglose/apksim:VERSION
RUN apt-get update && apt-get install -y --no-install-recommends adb python3-grpcio curl unzip \
 && rm -rf /var/lib/apt/lists/* \
 && curl -fsSL https://github.com/mobile-dev-inc/Maestro/releases/download/cli-2.2.0/maestro.zip -o /tmp/maestro.zip \
 && unzip -q /tmp/maestro.zip -d /opt \
 && rm /tmp/maestro.zip
ENV PATH="/opt/maestro/bin:${PATH}" MAESTRO_CLI_NO_ANALYTICS=1
```

```bash
docker build -t apksim-maestro .
docker run --rm --network none -v "$PWD:/work" apksim-maestro maestro app.apk flow.yaml
```

The translated classes of each APK are kept under `cache/maestro-classes` in the container's state folder (`/opt/apksim/work`),
so they survive `--rm` only with the cache volume of the next section: `-v CACHE:/opt/apksim/work/cache`, which must be
writable. Without it, each run translates the app's classes again; a read-only cache volume does the same, with a line
saying so.

As another user than root, `adb` and Maestro need a home folder they can write:

```bash
docker run --rm --network none --user "$(id -u):$(id -g)" -e HOME=/tmp -v "$PWD:/work" apksim-maestro maestro app.apk flow.yaml
```

The rest of the command is on [the adb device page](https://apksim.dev/latest/adb-device/#maestro).

## Commands that are Mac only

`apksim use`, `gles`, `finder`, `avd`, `emulator`, `os`, `beam install` and `beam uninstall` refuse in the image, with exit code 2.
A beamed instance does not start there either, because its sandbox is macOS's.

## WebView display startup

With no `DISPLAY`, the first page starts a private Xvfb server. If startup fails, apksim logs the failed step
and any Xvfb error to standard error, then retries once if time remains in the three-second startup budget.
If you set `DISPLAY`, apksim uses only that display.
If GTK cannot open it, check that the server is reachable from the container or unset `DISPLAY` and restart.

## WebView sandboxing in the container

When an app uses `WebView` in the Linux image, WebKitGTK runs with `WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1` because
WebKit's inner bubblewrap sandbox requires user-namespace privileges that unprivileged containers do not grant. Web
content therefore runs unsandboxed inside the container; treat the container itself as the isolation boundary (and pass
`docker run --network none` when you want network isolation).

## VPN (`VpnService` on Linux TUN)

An app that opens a layer-3 VPN tunnel through `android.net.VpnService` (such as WireGuard or other Go/native TUN
engines, or a Java packet loop using `setBlocking(true)`) can run a real tunnel inside a Linux container with its own
network namespace when started with `--cap-add=NET_ADMIN --device /dev/net/tun` (`--privileged` is not needed):

```bash
docker run --rm -d --name vpn-sim \
  --cap-add=NET_ADMIN --device /dev/net/tun \
  -v "$PWD:/work" apksim:latest --control 7400 /work/app.apk
```

Use a Docker or Podman container with its own network namespace and its own writable `/etc/resolv.conf`.
Do not use `--network host` or bind-mount the host's resolver file. A separate network namespace alone can
still share the host's resolver file, so `-Dapksim.vpn=true` cannot enable TUN outside a container.
Run at most one VPN instance per network namespace. `establish()` refuses an existing TUN interface,
routes in table `200`, or policy rules at preferences `100`, `105`, `110`, `120`, or `200`.
apksim leaves `rp_filter` unchanged. Strict reverse-path filtering can drop replies to protected sockets.

TUN support requires the device and `CAP_NET_ADMIN`. Both `--beam-sandbox` and `--jvm -Dapksim.vpn=false` disable it.
With `--processes declared`, the VPN opt-out also applies to services running in other app processes.

- `VpnService.prepare()` returns `null` (pre-authorized, no system consent dialog).
- `VpnService.Builder.establish()` opens `/dev/net/tun` (`IFF_TUN | IFF_NO_PI`), brings up `tun0` with the requested
  addresses, MTU, routes (`table 200`), excluded routes (`throw`), and DNS servers (`/etc/resolv.conf`, restored on
  `VpnService.onDestroy()`, `quit`, restart, warm launcher disconnect, test reset and `SIGTERM`), and returns a real
  `ParcelFileDescriptor` whose `detachFd()` passes the kernel TUN descriptor to the app's VPN engine.
- `VpnService.protect(int|Socket|DatagramSocket)` sets `SO_MARK = 0x20000` on the socket so Linux policy routing sends
  protected tunnel sockets through the `main` table (`eth0`) without routing loops, while unmarked container traffic
  enters `tun0`. For TLS, protect the underlying socket before connecting. Layered JDK and Conscrypt TLS
  sockets are supported too. `protect` returns `false` for unknown TLS wrappers.
- `addDisallowedApplication` with the app's own package name (or `addAllowedApplication` omitting it) adds a
  `uidrange <uid>-<uid> lookup main` rule at preference `105` so the engine's own sockets bypass `tun0` instead of
  looping. This also bypasses the tunnel for other processes with the same Linux UID. If the app runs as root,
  use `docker exec --user 65534 vpn-sim ...` to test traffic through the tunnel. Other package names have no
  separate Linux UIDs in a single-app container.

Outside a container or without the TUN device, Robolectric handles `VpnService`. With the device but without
`CAP_NET_ADMIN`, `establish()` returns `null` and leaves networking alone. With Android's default
`setBlocking(false)` (`O_NONBLOCK`), native engines (`detachFd()`/`getFd()`)
work as on a device, whereas OpenJDK's `FileInputStream.read()` throws `IOException: Resource temporarily unavailable`
(`EAGAIN`) when no packet is waiting instead of returning `0` as Android's `IoBridge` does—Java packet loops should
call `VpnService.Builder.setBlocking(true)` (or catch `EAGAIN` / use `Os.read()`). macOS is unchanged.
