# apksim on Windows (Docker Desktop / WSL2)

There is no native Windows build. `apksim.ps1` runs the Linux image (docs/linux-docker.md) in Docker Desktop and
translates Windows paths. It runs an APK headless, takes screenshots, opens the control channel, runs instrumented
tests, and `apksim serve` gives an interactive session in your browser. There is no native window.

## Requirements

- Windows 10/11 with Docker Desktop (WSL2 backend), running. The image has `linux/amd64` and `linux/arm64` builds;
  Docker pulls the one for your CPU.
- Windows PowerShell 5.1 or PowerShell 7. If scripts are blocked:
  `powershell -ExecutionPolicy Bypass -File .\apksim.ps1 ...`

## Use

```powershell
.\apksim.ps1 pull                                            # once: ghcr.io/aglose/apksim:latest (about 1.2 GB)
.\apksim.ps1 --headless --exit-after-first-frame --shot out\app.png app-debug.apk
.\apksim.ps1 serve -Apps C:\builds                           # browser UI at http://127.0.0.1:8080 (opens itself)
.\apksim.ps1 control app-debug.apk -Port 7400                # control channel on 127.0.0.1:7400, drive with scripts\drive.py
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
- `APKSIM_IMAGE` pins an image, e.g. `ghcr.io/aglose/apksim:0.109.0`. Pin one in CI: a release can change how apps
  translate. `APKSIM_DOCKER` names another client than `docker`.

## What was run

On Windows x64, Docker Desktop 27.5.1 (WSL2), Windows PowerShell 5.1: a headless run with `--shot`, `serve` (including
`--port` and a read-only `/work`) with a catalog folder and an uploaded APK, and `control` (a write to `apksim.ps1`
from inside the container fails, a write elsewhere in `/work` works). The arguments the script gave for
`--bundles-redact tablet` and `--bundles-redact 'id=\d+'` (with a folder named `tablet` here) were run through
`instrument.py`'s redaction in the image: both patterns redacted their text. `scripts/windows-check.ps1` checks the arguments
the script gives docker, against a stand-in for docker, from `-File` and from `-Command` on Windows PowerShell 5.1 and
PowerShell 7 in CI (`.github/workflows/windows-wrapper.yml`). `instrument` and `pull` have not been run against a real
Docker engine. Windows on ARM and Podman are not tried.

## Limits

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

A native Windows port (Win32 window, D3D/Vulkan graphics in place of Metal, Media Foundation in place of
VideoToolbox, and a Windows version of the ELF loader and bionic shim) is a separate, much larger project.
