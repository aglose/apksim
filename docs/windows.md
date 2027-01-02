# apksim on Windows

By default `apksim.ps1` runs the Linux image (docs/linux-docker.md) in Docker Desktop and
translates Windows paths. It runs an APK headless, takes screenshots, opens the control channel, runs instrumented
tests, and `apksim serve` gives an interactive session in your browser. To try a local window, use the optional
interpreter below.

To measure time through the first successful tap, run the [first-use benchmark](https://github.com/aglose/apksim/blob/main/website/docs/installation.md#measure-time-to-the-first-successful-tap)
twice on Windows. Use `--route windows-art` for the local build and `--route docker` for a Linux
container on Docker Desktop. Each route starts with fresh app data.

## Optional local interpreter

The experimental [`--engine art` interpreter](art.md) runs DEX directly in a Windows Java process.
It has a limited Android API and runs without Docker, WSL, the Android CLI or Robolectric.
Use trusted APKs only. The process has your Windows account's access to files and the network.

Use one HotSpot JDK 17 or newer to compile, package and launch ART so Java can reuse the class
archive. The PowerShell scripts check `$env:APKSIM_JDK` first, then `$env:JAVA_HOME`, then `PATH`.
If you have several JDKs on `PATH`, set `$env:JAVA_HOME` to the chosen JDK directory for this session
and make sure `$env:APKSIM_JDK` is unset or points to the same directory. This avoids mixing tools
such as a newer compiler and an older `jar.exe`. From the repository root, change to the Android project before running these examples.

```powershell
Set-Location .\apksim
.\scripts\build-art.ps1
..\apksim.ps1 --engine art .\testapks\keyboard-fixture\keyboard-fixture.apk
..\apksim.ps1 --engine art --headless --exit-after-first-frame --shot screen.png .\testapks\keyboard-fixture\keyboard-fixture.apk
..\apksim.ps1 --engine art --headless --control 7400 .\testapks\focus-fixture\focus-fixture.apk
```

For the Compose sample's home screen, build and run with JDK 22+ so the
[SQLite adapter](art.md) can use Windows' system SQLite library. The core interpreter needs JDK 17+.

For the sample tests, set `JAVA_HOME` and `APKSIM_JDK` to the same Temurin 25 directory before building.
On Windows 10 x64 with Windows PowerShell 5.1 the keystore tests passed with Temurin 25.
Oracle JDK 22.0.2 ran the interpreter but rejected the test app's unsigned cipher provider.

With a window open, `--audio on` sends the mixed sound to the default Windows output through Java Sound.
Headless runs and `--audio mute` stay silent. If no device accepts 48 kHz stereo PCM, the app keeps playing silently.

For video playback and thumbnails, set `$env:APKSIM_ART_FFMPEG` to the full path of a trusted,
current FFmpeg executable before launch. The H.264 checks need raw H.264 input and rawvideo output.
Some builds omit these formats. Mono and stereo Opus require FFmpeg with the libopus decoder
and a successful startup probe. For H.264 encoding, choose a build with libx264, IVF input and FLV
output. For AAC-LC and HE-AAC playback and AAC-LC recording, the helper needs FLV input, the AAC
codecs, WAV and ADTS output and the asetrate filter. Each codec is advertised only after its probe
succeeds. MP3 decoding and the WebKit provider remain unavailable on Windows.

On 64-bit Windows, build and run with JDK 22 or newer to use `PdfRenderer` and `PdfRendererPreV`.
They use Windows.Data.Pdf, including for password-protected files. A document can be up to 64 MiB.
Up to 256 documents can be open at once, with 256 MiB of input in total. Large zooms can lose
detail. Each render rasterizes the whole page even for a small clip, so tiling can be slow.
Windows chooses which annotations to show, reports no form type here and uses the default
print scaling. Empty crop boxes and rotations other than quarter turns can differ from Android.

PowerShell passes local paths directly to the ART launcher. Use an APK filename the system code page
can represent. On Windows with code page 1252, JDKs 17 and 22 replaced Japanese characters in
an APK argument with question marks. Test APKs, local service plugins
and the loopback adb device work without starting a container. Use trusted code only.

```powershell
..\apksim.ps1 --engine art --no-network --headless --timeout 90 --instrument TEST.apk APP.apk
..\apksim.ps1 --engine art --no-network --headless --plugin SERVICE.jar --adb auto APP.apk
```

These are separate launches. See the
[interpreter limits](art.md) before relying on an Android test API or a plugin.

For a local suite, Python starts Java directly. Give the app first, then its test APK.
Run the checked-in fixture, or compare [parallel schedules](parallel.md#measuring-a-machine) with your own pair.

```powershell
$app = 'testapks/manifest-fixture/manifest-fixture.apk'
$test = 'testapks/manifest-fixture/manifest-fixture-test.apk'
python scripts/instrument.py $app $test --engine art -e fixture given --workers 2 --xml results.xml '--' --headless --no-network
python scripts/throughput.py $app $test --arms 'one shards-2 workers-2' '--' --engine art -e fixture given '--' --headless --no-network
```

Windows supports one suite at a time with workers, shards or `--isolate -j N`. Use `--xml` for results.
Use dedicated local folders for `--bundles`, `--record-dir` and `--coverage`. Keep the XML report,
bundles and recordings on one drive so the report can link to them. Coverage needs its own folder.
The shared `APKSIM_JOBS` budget and `--suites` still require Unix.

`throughput.py` measures elapsed time and compares test outcomes. When Windows lets it create
a job for the runner and its children, it also reports CPU time and peak private committed memory.
These counters include short-lived Java processes. Working-set totals and system load are unavailable.

Run `python scripts/art-check.py` for the headless checks. On Windows it uses Windows PowerShell by default.
Pass `--windows pwsh` to check the PowerShell 7 launcher instead.

Rebuild after changing the interpreter. Use Windows paths, quoting spaces as usual. The first launch opens
a Swing window on a desktop. Click to tap, type in the focused field and press Esc for Back. For the last command,
run `python scripts\drive.py 7400 nodes stats quit` in another terminal. The `footprintMb` value is the Java
process's working set in MiB. On 64-bit Windows with a JDK 22+ build and runtime, the first
`stats` query loads the Windows memory API. Older JDKs and failed queries use `tasklist`, then PowerShell.
The value is `-1` if all methods fail. Windows PowerShell 5.1 and PowerShell 7 can both launch the engine.
Use `--control PORT` directly. The wrapper's `control`, `instrument` and `serve` subcommands belong to Docker.
A local engine error ends the launch without falling back to the image.

An APK's ARM64 libraries run in the local interpreter.

```powershell
.\scripts\build-art.ps1
..\apksim.ps1 --engine art --headless --control 7400 app.apk
```

The [ARM64 interpreter](art-jni.md) reads Android ELF libraries directly from the APK. It supports a
subset of ARM64, Android native APIs and JNI, and gives them no access to the computer. `--no-native` keeps them out. With
`--allow-native` a matching Windows DLL takes priority, unless you add `--translate-arm64`.

For a trusted app with a Windows JNI build, [`--allow-native`](art-jni.md) enables native methods from
the DLL in the APK. The DLL runs with full host access. Windows keeps loaded DLLs locked, so the
PowerShell launcher gives this run a private temporary folder and removes it after Java exits.

For a batch of parallel runs, launching `powershell -File` once per APK leaves a separate shell waiting for
each process. The shell's memory is outside the interpreter's `stats`. A runner can start Java directly in the
checkout with the same JVM settings and arguments, using a different control port for each process.

```powershell
java "@art\jvm.options" -jar work\art.jar --engine art --headless --control 7400 app.apk
```

Use `frames` twice during an animation to measure [guest frame timing](art.md#frames-per-second).
On Windows with JDK 17–23 the interpreter uses short, finer-grained waits so the default
120 Hz pace can fit between Windows timer ticks. Headless figures exclude window painting.

Measure cold starts and the working set five seconds after the first frame with the same direct Java launch.

```powershell
python scripts\bench.py 5 --engine art --cold --headless --mem .\testapks\focus-fixture\focus-fixture.apk
```

## Docker requirements

- Windows 10/11 with Docker Desktop (WSL2 backend), running. The image has `linux/amd64` and `linux/arm64` builds;
  Docker pulls the one for your CPU.
- Windows PowerShell 5.1 or PowerShell 7. If scripts are blocked:
  `powershell -ExecutionPolicy Bypass -File .\apksim.ps1 ...`

## Docker use

```powershell
.\apksim.ps1 pull                                            # once: ghcr.io/aglose/apksim:latest (about 1.2 GB)
.\apksim.ps1 --headless --exit-after-first-frame --shot out\app.png app-debug.apk
.\apksim.ps1 serve -Apps C:\builds                           # browser UI at http://127.0.0.1:8080 (opens itself)
.\apksim.ps1 control app-debug.apk -Port 7400                # control channel on 127.0.0.1:7400, drive with apksim\scripts\drive.py
.\apksim.ps1 instrument app-debug.apk app-debug-androidTest.apk -e class a.B#m --xml out\junit.xml
.\apksim.ps1 shell
```

- **Arguments.** Only `-Port` and `-Apps` are read by the script. Everything else, including `-e`, `-v` and `--`, goes to
  apksim unchanged. Both operands of `-e` stay as typed, also when one names a file or folder in the current folder.
  So does the operand of an option that takes a word, a number or a pattern (`--device tablet`, `--bundles-redact 'id=\d+'`,
  `--isolate-classes`, `--network-redact` and the like, listed as `$LiteralOptions` in `apksim.ps1`), also after `--`: a
  folder named `tablet` is not mounted, and a backslash in a regex is not read as a path separator.
- **At a PowerShell prompt, quote what PowerShell reads itself.** Unquoted, `a.B,c.D` is a list (Docker gets
  `a.B c.D`) and a bare `--` is dropped:

  ```powershell
  .\apksim.ps1 instrument app.apk test.apk -e class 'a.B,c.D' '--' --device tablet
  ```

  `powershell -File .\apksim.ps1 ...`, a call from `cmd`, and CI need no quoting.
- **Files.** The current folder is mounted at `/work`, so the app can write anywhere in it: run in a dedicated folder
  that holds only files you mean to share. `serve` mounts it read-only. When `apksim.ps1` is inside the current folder
  it is mounted read-only over itself, so the app cannot change the script. An existing file or folder outside the
  current folder has its folder mounted read-only at `/mnt/N`. Paths in the current folder are translated whether or
  not they exist yet (`out\app.png` becomes `/work/out/app.png`).
- **One port.** `-Port N`, `serve --port N` and `control --control N` are the same setting: the port the container uses
  and the one published on `127.0.0.1`. Two different ports are refused (`-Port` twice, or `-Port` with `--port`).
  `serve --bind` and `--token`, and `control --control-bind`, are set by the script and refused. `-Apps` is given once:
  add more catalogs with `--apps`.
- **Outputs.** The values of `--shot` and `--xml` must be under the current folder; their parent folder is created.
  Run from the folder the output should go to. `--shot=PATH` is passed on as `--shot PATH`: the launcher takes an
  option's value as a separate argument only.
- **Order.** Put apksim's options before the APK (`.\apksim.ps1 --headless app.apk`): the launcher rejects an APK that
  is followed by options.
- `serve` binds to loopback only and requires a token. The script creates it once in
  `%LOCALAPPDATA%\apksim\serve-token` and opens the page with it. Treat it as a password.
- Translated classes and app data persist in the Docker volume `apksim-cache`
  (`APKSIM_CACHE_VOLUME` to change, `docker volume rm apksim-cache` to reset).
- `APKSIM_IMAGE` pins an image, e.g. `ghcr.io/aglose/apksim:0.112.0`. Pin one in CI: a release can change how apps
  translate. `APKSIM_DOCKER` names another client than `docker`.

## Docker checks

On Windows x64, Docker Desktop 27.5.1 (WSL2), Windows PowerShell 5.1: a headless run with `--shot`, `serve` (including
`--port` and a read-only `/work`) with a catalog folder and an uploaded APK, and `control` (a write to `apksim.ps1`
from inside the container fails, a write elsewhere in `/work` works). The arguments the script gave for
`--bundles-redact tablet` and `--bundles-redact 'id=\d+'` (with a folder named `tablet` here) were run through
`instrument.py`'s redaction in the image: both patterns redacted their text. `scripts/windows-check.ps1` checks the arguments
the script gives docker, against a stand-in for docker, from `-File` and from `-Command` on Windows PowerShell 5.1 and
PowerShell 7 in CI (`.github/workflows/windows-wrapper.yml`). `instrument` and `pull` have not been run against a real
Docker engine. Windows on ARM and Podman are not tried.

## Docker limits

- No native window, Metal or VideoToolbox: rendering is Mesa on the CPU, as in docs/linux-docker.md "What differs from
  the Mac".
- `apksim mcp` is not supported: the container is started without `-i`, so it has no stdin. The `--adb` port is not
  published, so adb on the host cannot reach the container.
- APK native libraries must match the container's CPU: `x86_64` on an x64 PC, `arm64-v8a` on Windows on ARM. Most APKs
  ship both.
- The macOS-only commands in the README (menu bar, `--window`, `apksim os`, Beam) are not available.
- Files on `C:` are read through Docker Desktop's file sharing: put large APK sets in the WSL2 filesystem if I/O is slow.
- PowerShell 5.1 passes arguments with embedded double quotes to a program badly; avoid them.
- The operand of an option that is not in `$LiteralOptions` (`apksim.ps1`) is read as a path when it names a file or
  folder in the current folder, or contains a backslash, and is then rewritten for the container. For such an option,
  do not run in a folder that has an entry named like the operand, and give a pattern without backslashes.

The local interpreter has a Swing window and a software renderer. It lacks native media playback. Its ARM64 support is independent of the container's ELF loader.
