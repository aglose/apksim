#!/bin/bash
# macOS launcher regression: an isolated pair of launches in each direction.
# Requires the built runtime, Android SDK 35, build-tools 36 and NDK r27.
set -euo pipefail
if [[ $(uname -s) != Darwin ]]; then
  echo "SKIP: the AAudio output shim uses macOS AudioToolbox"
  exit 0
fi
ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
source "$ROOT/scripts/jdk.sh"
export JAVA_HOME="$JDK" PATH="$JDK/bin:$PATH"
sdk=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
tools="$sdk/build-tools/36.0.0"
android="$sdk/platforms/android-35/android.jar"
ndk=${ANDROID_NDK_HOME:-$sdk/ndk/27.1.12297006}
tmp="$(mktemp -d)"
cd "$tmp"
export APKSIM_HOME="$(pwd -P)/state" APKSIM_NO_PIN=1 APKSIM_STANDBY=1 APKSIM_STANDBYS=1 APKSIM_STANDBY_REFILL=1
mkdir "$APKSIM_HOME"
cleanup() {
  "$ROOT/apksim" --stop-standbys >/dev/null 2>&1 || true
  rm -rf "$tmp"
}
trap cleanup EXIT
cat > AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="test.audio">
  <uses-sdk android:minSdkVersion="28" android:targetSdkVersion="35"/>
  <application android:theme="@android:style/Theme.Material.Light.NoActionBar">
    <activity android:name=".Probe" android:exported="true">
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
      </intent-filter>
    </activity>
  </application>
</manifest>
XML
cat > Probe.java <<'JAVA'
package test.audio;
public class Probe extends android.app.Activity {
  private static native int probe();
  @Override public void onCreate(android.os.Bundle state) {
    super.onCreate(state);
    System.loadLibrary("audioprobe");
    System.err.println("AAUDIO_PROBE=" + probe());
  }
}
JAVA
cat > probe.c <<'C'
#include <dlfcn.h>
#include <jni.h>
#include <string.h>
#include <sys/system_properties.h>

JNIEXPORT jint JNICALL Java_test_audio_Probe_probe(JNIEnv *env, jclass cls) {
  char sdk[PROP_VALUE_MAX] = {0};
  int length = __system_property_get("ro.build.version.sdk", sdk);
  int bits = length == 0 && !sdk[0] ? 0 : length == 2 && !strcmp(sdk, "37") ? 1 : -8;
  void *handle = dlopen("libaaudio.so", RTLD_NOW);
  if (handle) {
    bits |= 2;
    if (dlsym(handle, "AAudio_createStreamBuilder")) bits |= 4;
    dlclose(handle);
  }
  return bits;
}
C
mkdir -p lib/arm64-v8a
"$ndk/toolchains/llvm/prebuilt/darwin-x86_64/bin/aarch64-linux-android28-clang" \
  -shared -fPIC -Wl,-z,max-page-size=16384 probe.c -ldl -o lib/arm64-v8a/libaudioprobe.so
javac --release 8 -Xlint:-options -cp "$android" -d . Probe.java
"$tools/d8" --lib "$android" test/audio/Probe.class
"$tools/aapt2" link -I "$android" --manifest AndroidManifest.xml -o probe.apk
zip -q probe.apk classes.dex lib/arm64-v8a/libaudioprobe.so
python3 - "$ROOT" <<'PY'
import os, re, socket, subprocess, sys, time
from pathlib import Path

root = Path(sys.argv[1])
launcher = root / "apksim"
key = f"{root}:{os.environ['APKSIM_HOME']}"

def wait_ready():
    path = subprocess.check_output([root / "work/runtime/apksim-client", "sock", key, "", "1"], text=True).strip()
    for _ in range(600):
        try:
            with socket.socket(socket.AF_UNIX) as sock:
                sock.connect(path)
            return
        except OSError:
            time.sleep(.2)
    raise RuntimeError("standby never started")

def launch(enabled, warm):
    env = os.environ.copy()
    if warm:
        env["APKSIM_STANDBY_REFILL"] = "0"  # leave no pending refill when the next cold launch starts
    env.pop("APKSIM_AAUDIO", None)
    if enabled:
        env["APKSIM_AAUDIO"] = "1"
    log = Path("probe.log")
    args = [launcher, "--headless", "--control", "auto", Path("probe.apk").resolve()]
    with log.open("w") as out, subprocess.Popen(args, env=env, stdout=out, stderr=subprocess.STDOUT) as proc:
        try:
            deadline = time.monotonic() + 90
            while True:
                text = log.read_text()
                port = re.search(r"control port (\d+)", text)
                if port and "first-frame" in text:
                    break
                if proc.poll() is not None or time.monotonic() >= deadline:
                    raise RuntimeError(text[-2500:])
                time.sleep(.1)
            with socket.create_connection(("127.0.0.1", int(port[1])), timeout=5) as sock:
                sock.sendall(b"quit\n")
            assert proc.wait(timeout=15) == 0, log.read_text()[-2500:]
        finally:
            if proc.poll() is None:
                proc.terminate()
    assert ("] handoff " in text) == warm, text[-2500:]
    # ro.build.version.sdk always reports 37 (bit 1); libaaudio.so (bits 2 and 4) stays gated by APKSIM_AAUDIO=1.
    assert f"AAUDIO_PROBE={7 if enabled else 1}" in text, text[-2500:]
    print(f"PASS: warm={warm}, AAudio={enabled}", flush=True)

for enabled in (False, True):
    launch(enabled, False)
    wait_ready()
    launch(not enabled, True)
    subprocess.run([launcher, "--stop-standbys"], check=True)
PY
