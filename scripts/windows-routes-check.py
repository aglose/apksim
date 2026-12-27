#!/usr/bin/env python3
"""Check PowerShell routing on Linux with stand-ins for wsl.exe, SDK tools and Git."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]


def check(tmp):
    def put(name, content="", executable=False):
        path = tmp / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(content)
        if executable:
            path.chmod(0o700)
        return path

    def stub(name, body):
        put(name, '#!/bin/bash\nset -eu\n' + body + '\n', True)

    for name in ("apksim.ps1", "scripts/windows-sdk.ps1", "scripts/windows-sandbox.ps1", "scripts/wsl.sh"):
        shutil.copyfile(ROOT / name, put(name))
    stub("wsl.exe", 'if [[ "$2" == wslpath ]]; then echo "$4"; else printf "%s\\n" "$@"; fi')
    stub("git/cmd/git.exe", "exit 1")
    stub("sdk/build-tools/35/aapt.exe", """if [[ "$3" == *test.apk ]]; then pkg=dev.test; else pkg=dev.app; fi
echo "package: name='$pkg'" """)
    stub("sdk/emulator/emulator.exe", """if [[ "$1" == -list-avds ]]; then echo Pixel; else echo "$@" >> "$LOG"; fi""")
    stub("sdk/platform-tools/adb.exe", """echo "$@" >> "$LOG"
case "$*" in
  *sys.boot_completed) echo 1;;
  *'avd name') echo Pixel; echo OK;;
  *'pm list instrumentation'*) echo 'instrumentation:dev.test/dev.Runner (target=dev.app)';;
  *'am instrument'*) echo 'OK (1 test)';;
  *'am start'*) echo 'Status: ok';;
  *) echo Success;;
esac""")
    put("jdk/release", 'JAVA_VERSION="24.0.2"')
    for name in ("git/bin/bash.exe", "jdk/bin/java.exe", "apksim", "scripts/launch-config.sh",
                 "scripts/launch-options.tsv", "scripts/device-profile-args.py", "work/apksim.jar",
                 "work/runtime/android-all-flat.jar", "work/runtime/libandroid_runtime.dll",
                 "work/runtime/robolectric-nativeruntime.dll", "work/cache/private", "apps/private",
                 "work/runtime/lib/lib.jar", "work/experimental/gms.jar", "work/runtime/fonts/fonts.xml",
                 "work/runtime/hyphen-data/data", "work/runtime/icu/icudt.dat"):
        put(name)
    apk = put("apps/base build.apk", "apk")
    split = put("apps/split.apk")
    test = put("apps/test.apk")
    log = tmp / "log"
    env = dict(os.environ, HOME=str(tmp), TMPDIR=str(tmp), JAVA_HOME=str(tmp / "jdk"), ANDROID_HOME=str(tmp / "sdk"),
               LOG=str(log), PATH=f"{tmp}:{tmp}/git/cmd:" + os.environ["PATH"])

    def run(*args, error=False):
        result = subprocess.run(["pwsh", "-NoProfile", "-File", tmp / "apksim.ps1", *args], env=env,
                                cwd=tmp, capture_output=True, text=True, timeout=30)
        assert (result.returncode != 0) == error, (args, result.stdout, result.stderr)
        return result.stderr if error else result.stdout.strip()

    path = r"C:\My builds\app.apk"
    assert run("wsl", "--headless", path).splitlines() == ["--exec", "/bin/bash", str(tmp / "scripts/wsl.sh"), "--headless", path]
    assert "Only an Android emulator" in run("sdk", "--serial", "phone", apk, error=True)
    assert not log.exists()
    run("sdk", "--serial", "emulator-5554", "--instrument", test, "--replace", apk, split)
    assert f"-s emulator-5554 install-multiple -r {apk} {split}" in log.read_text()
    assert "shell am instrument -w dev.test/dev.Runner" in log.read_text()
    run("sdk", "--avd", "Pixel", "--gpu", "host", apk)
    assert "-avd Pixel -read-only -no-snapshot -gpu host -port" in log.read_text()
    assert "android.intent.category.LAUNCHER -p dev.app" in log.read_text()
    config = ET.parse(run("sandbox", "--prepare", apk))
    for key in ("Networking", "VGpu", "ClipboardRedirection", "AudioInput", "VideoInput", "PrinterRedirection"):
        assert config.findtext(key) == "Disable"
    folder, = config.findall("MappedFolders/MappedFolder")
    assert folder.findtext("ReadOnly") == "true"
    stage = Path(folder.findtext("HostFolder"))
    assert stage.is_relative_to(tmp) and (stage / "app.apk").read_text() == "apk"
    assert not list(stage.rglob("private"))
    print("WSL argv, SDK targeting, install, instrumentation and offline Windows Sandbox staging passed")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp:
        check(Path(tmp))
