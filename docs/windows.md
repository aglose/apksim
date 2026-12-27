# apksim on Windows

From the extracted x64 zip, choose a PowerShell command. Docker is optional. These routes use different operating systems and keep separate app data. The launcher never retries a failed sandboxed run on the host.

| Command | Where the APK runs | Use for |
| --- | --- | --- |
| `native` | Windows JVM under your account | Trusted Java, Kotlin, Compose and supported x86_64 APKs including Flutter and React Native |
| `sandbox` | Windows JVM inside Windows Sandbox | Offline desktop run with disposable state |
| `wsl` | Linux apksim inside WSL 2 | x86_64 Flutter and React Native, browser sessions, control and instrumentation |
| `wsl sandbox` | Isolated Linux processes in WSL 2 | Offline screenshots and scripted interaction |
| `sdk` | Android SDK emulator | Android APIs, GPU, audio and native libraries supported by the chosen system image |
| No prefix | Docker Desktop | Existing Linux container commands |

**Flutter and React Native** use the same `native` command. Use the full archive with `work/runtime/libelfloader.dll`, the ANGLE DLLs in `work/runtime/gles` and an APK containing `lib/x86_64/`. The Windows JVM loads the Android engine and app libraries in its own process. This route requires no WSL, Docker, Android SDK or emulator. ARM-only APKs cannot run this way.

```powershell
.\apksim.ps1 native --gles on C:\apps\LocalSend.apk
.\apksim.ps1 native --gles on C:\apps\Bluesky.apk
```

On Windows 10 x64 with Temurin 24.0.2+12, LocalSend 1.19.1 opened Receive and Settings with Flutter Impeller. An HTTPS loopback test verified 1,048,613 bytes received and 8,388,645 bytes sent through the file picker. Both payloads matched the originals byte for byte. The native route uses your account's network permissions. LocalSend can start a listener.

Two separate Linux VMs running the Windows build under Wine discovered each other and exchanged files over virtual Ethernet. Under Wine, Bluesky 1.139.1 rendered the welcome screen and opened the sign-in form with React Native and Hermes. Transfers to a physical phone and authenticated sessions still need verification.

To repeat the screen checks on Windows, use Python 3.9+ and trusted English-language APKs. Each run uses temporary app state, taps a visible control and saves two screenshots and a log in `work/windows/screens`. The checks never enter credentials or select files.

```powershell
python scripts\windows-engine-check.py localsend C:\apps\LocalSend.apk
python scripts\windows-engine-check.py bluesky C:\apps\Bluesky.apk
```

### Verify a LocalSend transfer

Use a trusted network or an isolated machine and close other LocalSend instances first. The test grants the app local network and notification permissions in a disposable profile. The app can listen on all interfaces on port 53317. The test sender connects only to 127.0.0.1 and uses OpenSSL (included in Git for Windows) to make a temporary client certificate.

```powershell
python scripts\windows-engine-check.py localsend C:\apps\LocalSend.apk --transfer
```

The sender offers a random file over LocalSend v2 HTTPS. The check taps Accept for its own sender name, uses the returned upload token, waits for Finished and compares the downloaded bytes. It prints the SHA-256 digest and saves the request and completion screenshots in `work/windows/screens`. The file and test app data are temporary.

### Check discovery and transfers between two machines

Use two machines on the same **isolated, trusted LAN** with multicast enabled. Both need this Windows build, Python 3.9+, Git for Windows, the Windows x64 JDK 24 and the English LocalSend 1.19.1 x86_64 APK. Close any other LocalSend instances. LocalSend uses UDP multicast on 224.0.0.167 and HTTPS on TCP, both on port 53317. The test grants local network and notification permissions and accepts an incoming offer by its discovered alias. An alias can be spoofed. Keep untrusted devices off this test LAN.

Start both commands within two minutes of each other. On each machine enter the other machine's IPv4 address at the prompt.

```powershell
# On the first machine
python scripts\windows-engine-check.py localsend C:\apps\LocalSend.apk --lan-peer (Read-Host "Second machine IPv4 address") --send-first

# On the second machine
python scripts\windows-engine-check.py localsend C:\apps\LocalSend.apk --lan-peer (Read-Host "First machine IPv4 address")
```

Each test looks for the IP in LocalSend's discovery log, then selects the alias under Nearby devices. The APK picks and sends a generated file, accepts the other device's offer and saves its file. The two directions use different data and lengths (131,101 and 1,048,613 bytes). Both commands must succeed. Each checks the received bytes, prints SHA-256 hashes and saves screenshots and a log under `work/windows/screens`. The temporary profiles and files are removed on exit.

## Windows desktop

**Run only trusted APKs and test code.** They run with your Windows account's file and network access. There is no sandbox. The launcher refuses `--no-network` because Windows cannot enforce it here. Use an isolated host for other APKs.

1. Install Git for Windows with `git.exe` on PATH and a Windows **x64 JDK 24** (tested with Temurin 24.0.2+12). Set `JAVA_HOME` to its installation folder. Use an x64 Windows 10 or 11 host. No Android SDK is needed.
2. Extract `apksim-windows-x64.zip` to a short writable path such as `C:\apksim`. Open PowerShell there. Keep the runtime path free of spaces for Robolectric. APK and screenshot paths may contain spaces.
3. **From source only**, run `.\apksim.ps1 setup` in the checkout. This downloads the project's Gradle dependencies, compiles the simulator and extracts the two Android runtime DLLs. Repeat after updating the checkout. The zip already contains the built runtime.

```powershell
.\apksim.ps1 native 'C:\My builds\app-debug.apk'
.\apksim.ps1 native --window background --control 7400 --adb 5555 app-debug.apk
.\apksim.ps1 native --headless --exit-after-first-frame --shot app.png app-debug.apk
.\apksim.ps1 native --headless --instrument app-debug-androidTest.apk app-debug.apk
```

In the second example, use another terminal for `adb connect localhost:5555` or `python scripts\drive.py 7400 nodes 'rotate right' quit` (Python 3.9+). The desktop accepts clicks, dragging, scrolling, keyboard input and Ctrl+V. Escape or right click goes back. Use the menus to rotate, change the device, switch theme or simulate network changes. The window scales the Android framebuffer to fit. Add `--window background` instead of `--headless` to watch an instrumentation run. In Git Bash, `./apksim app.apk` uses the same Windows JVM. Use PowerShell for apps that restart themselves. It waits for the first process to release its data slot and ports before launching the replacement.

Data and translated classes persist in `work`. Set `APKSIM_HOME` to a different writable folder to separate state. This alone provides no security boundary. The Mac menu bar, Metal, WebView integration, Unix socket handoff, Beam host and warm standby are unavailable on the Windows JVM.

The full preview zip includes these optional Windows components.

- **OpenGL ES** uses ANGLE (Direct3D on Windows) for Java and native EGL and GLES calls. The driver determines acceleration. Use `--gles off` to disable it or set `APKSIM_GLES_DIR` to a trusted x64 ANGLE folder. The Android UI framebuffer still uses CPU rendering.
- **Media** uses FFmpeg for H.264, HEVC, VP9, AAC and MP3 decoding and AAC encoding, plus Opus. Java Sound plays PCM when a mixer is available. With no mixer the playback clock continues silently. Use `--audio mute` to retain timing or `--audio off` to disable audio.
- **Android native libraries** must be x86_64 ELF and use the supported Android C library calls and JNI signatures. Unknown required imports fail to load. Some POSIX calls, including fork, signals and inotify, return an unsupported-operation error. Android hardware buffers, external textures and full POSIX filesystem semantics are unavailable. Other APK versions and native plugins may need additional imports.

## Windows Sandbox

Enable Windows Sandbox on a supported Windows 10 or 11 edition with virtualization enabled. Use a clean zip, Git for Windows and a dedicated JDK 24 installation. The command copies Git, the JDK, runtime files and one APK to a temporary directory. Everything in the copied installations is visible to the guest. Keep personal files and credentials out of those installations.

```powershell
.\apksim.ps1 sandbox app.apk
```

Windows maps the staged directory read-only. The configuration disables networking, clipboard, printer, microphone, camera and virtual GPU. State lives in the VM and disappears on closing it. The host cleans up staging when Windows Sandbox exits. To inspect or launch the configuration yourself, use `sandbox --prepare app.apk`. This leaves the printed temporary folder with its APK and runtime copies on disk. Delete that folder when done. Neither command gives the guest access to the APK's parent folder.

## Linux apksim in WSL 2

Use an x64 WSL 2 distribution such as Ubuntu 24.04 with a **Linux** JDK 24. In the distribution, install the compiler, Mesa and libraries. The last line adds optional video, audio and browser streaming support.

```bash
sudo apt-get update
sudo apt-get install gcc libc6-dev unzip python3 pkg-config libexpat1-dev libopus-dev libegl1 libgles2 libegl-mesa0 libgl1-mesa-dri bubblewrap
sudo apt-get install libavcodec-dev libavutil-dev libswscale-dev libvpx-dev libopenh264-dev
```

In PowerShell, run setup once and again after updating apksim. Omit the JDK path if the default WSL distribution already has JDK 24's `javac` on PATH. Use the actual Linux path when it differs.

```powershell
.\apksim.ps1 wsl setup /opt/jdk-24
.\apksim.ps1 wsl serve --apps C:\builds
.\apksim.ps1 wsl --headless --gles on --control 7400 --adb 5555 'C:\My builds\app.apk'
.\apksim.ps1 wsl sandbox app.apk 'wait 7000' nodes
```

Use `http://127.0.0.1:8080` for the browser session. The control and adb example runs until stopped. WSL uses the default distribution, builds in `~/.local/share/apksim-wsl` and accepts drive or relative paths. A normal WSL process can reach mounted Windows files, the network and WSL integration services. Use only trusted apps there.

The separate `wsl sandbox` command needs Bubblewrap with user namespaces enabled. It accepts one APK and optional apksim control commands. It starts with fresh temporary state, waits five seconds after the first frame, runs the commands, captures the screen and quits. See `screen.png` and `run.log` in the new `apksim-result.*` folder. The run has private loopback, software GL, no external network and no writable host directory mounted. It shares the WSL kernel and has a two-minute limit. Hosts that prohibit user namespaces refuse this mode.

## Android SDK emulator

Install Android Studio's Emulator, Platform-Tools and Build-Tools, set `ANDROID_HOME` if the SDK is outside `%LOCALAPPDATA%\Android\Sdk`, and create an AVD in Device Manager. Enable hardware virtualization and Windows Hypervisor Platform for acceleration. Substitute your AVD name or the serial of a running emulator.

```powershell
.\apksim.ps1 sdk --avd Pixel_API_35 --gpu host app.apk
.\apksim.ps1 sdk --avd Pixel_API_35 --instrument test.apk app.apk
.\apksim.ps1 sdk --serial emulator-5554 --replace base.apk split_config.x86_64.apk
```

`--avd` starts a read-only AVD without snapshots, waits for boot and leaves it open. Close the emulator to discard changes. `--gpu` accepts `auto` (default), `host` or `software` on supported emulator versions. `--serial` installs on an existing emulator and changes its state. Replacing an installed package requires `--replace`. This route uses Android's app sandbox, network and device settings. Use SDK adb for device control. The apksim control protocol and app state do not carry over.

## Building optional DLLs

The source command `setup` builds the managed runtime. For the full preview, the Windows CI workflow builds extra DLLs on a Linux x64 build host with MinGW-w64 POSIX, NASM, make, Python 3, curl, unzip and Windows JDK 24 headers. Run these from the same prepared checkout with the full Gradle jars.

```bash
scripts/prepare-windows.sh
WINDOWS_JDK=/path/to/windows-jdk-24 scripts/windows-codecs.sh
scripts/windows-angle.sh
python3 scripts/package-windows.py
```

For only the ELF loader, use `WINDOWS_JDK=/path/to/windows-jdk-24 scripts/build-native.sh`. The archive includes the source for rebuilding the WSL engine. It does not include a JDK, Git, WSL distribution, Android SDK or sample APKs.

## Docker Desktop requirements

- Windows 10/11 with Docker Desktop (WSL2 backend), running. The image has `linux/amd64` and `linux/arm64` builds;
  Docker pulls the one for your CPU.
- Windows PowerShell 5.1 or PowerShell 7. If scripts are blocked:
  `powershell -ExecutionPolicy Bypass -File .\apksim.ps1 ...`

## Docker commands

```powershell
.\apksim.ps1 pull                                            # once: ghcr.io/aglose/apksim:latest (about 1.2 GB)
.\apksim.ps1 --headless --exit-after-first-frame --shot out\app.png app-debug.apk
.\apksim.ps1 serve -Apps C:\builds                           # browser UI at http://127.0.0.1:8080 (opens itself)
.\apksim.ps1 control app-debug.apk -Port 7400                # control channel on 127.0.0.1:7400, drive with scripts\drive.py
.\apksim.ps1 instrument app-debug.apk app-debug-androidTest.apk -e class a.B#m --xml out\junit.xml
.\apksim.ps1 shell
```

- **Arguments.** The script handles catalog and port options. Other arguments, including `-e`, `-v` and `--`, go to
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
- For adb, use `.\apksim.ps1 control --adb 5555 app.apk` and `adb connect localhost:5555`. Use a fixed port distinct from the control port. Both are published on loopback.
- For MCP over standard input and output, run `.\apksim.ps1 mcp -Apps C:\builds`. Docker mounts the current folder read-only and keeps stdin open. Saved files in the container's temporary filesystem disappear on exit.
- **Outputs.** The values of `--shot` and `--xml` must be under the current folder; their parent folder is created.
  Run from the folder the output should go to. `--shot=PATH` is passed on as `--shot PATH`: the launcher takes an
  option's value as a separate argument only.
- **Order.** Put apksim's options before the APK (`.\apksim.ps1 --headless app.apk`): the launcher rejects an APK that
  is followed by options.
- `serve` binds to loopback only and requires a token. The script creates it once in
  `%LOCALAPPDATA%\apksim\serve-token` and opens the page with it. Treat it as a password.
- Translated classes and app data persist in the Docker volume `apksim-cache`
  (`APKSIM_CACHE_VOLUME` to change, `docker volume rm apksim-cache` to reset).
- `APKSIM_IMAGE` pins an image, e.g. `ghcr.io/aglose/apksim:0.108.0`. Pin one in CI: a release can change how apps
  translate. `APKSIM_DOCKER` names another client than `docker`.

## Docker verification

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
- APK native libraries must match the container's CPU: `x86_64` on an x64 PC, `arm64-v8a` on Windows on ARM. Most APKs
  ship both.
- The macOS-only commands in the README (menu bar, `--window`, `apksim os`, Beam) are not available.
- Files on `C:` are read through Docker Desktop's file sharing: put large APK sets in the WSL2 filesystem if I/O is slow.
- PowerShell 5.1 passes arguments with embedded double quotes to a program badly; avoid them.
- The operand of an option that is not in `$LiteralOptions` (`apksim.ps1`) is read as a path when it names a file or
  folder in the current folder, or contains a backslash, and is then rewritten for the container. For such an option,
  do not run in a folder that has an entry named like the operand, and give a pattern without backslashes.
