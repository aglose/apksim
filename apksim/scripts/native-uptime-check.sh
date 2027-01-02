#!/bin/bash
# Check the Mac monotonic origin, startup deadlines, and recovery from a blocked UI thread.
set -euo pipefail
if [[ $(uname -s) != Darwin ]]; then echo 'native uptime check requires macOS'; exit 0; fi
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
export JAVA_HOME="$JDK" PATH="$JDK/bin:$PATH"
SDK=${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}
TOOLS="$SDK/build-tools/36.0.0"
ANDROID="$SDK/platforms/android-35/android.jar"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
cat > AndroidManifest.xml <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="test.uptime">
  <uses-sdk android:minSdkVersion="24" android:targetSdkVersion="35"/>
  <application android:name=".Probe" android:theme="@android:style/Theme.Material.Light.NoActionBar">
    <activity android:name=".Probe$Screen" android:exported="true">
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
      </intent-filter>
    </activity>
  </application>
</manifest>
XML
cat > Probe.java <<'JAVA'
package test.uptime;

import android.os.SystemClock;

public class Probe extends android.app.Application {
  private static Screen screen;
  private static boolean done;

  @Override public void onCreate() {
    super.onCreate();
    long start = android.os.Process.getStartUptimeMillis();
    long up = SystemClock.uptimeMillis();
    long wall = System.currentTimeMillis();
    try {
      Thread.sleep(450);
    } catch (InterruptedException e) {
      throw new AssertionError(e);
    }
    new android.os.Handler(getMainLooper()).postDelayed(() -> {
      long elapsed = SystemClock.uptimeMillis() - up;
      System.err.println("UPTIME " + start + " " + up + " " + elapsed + " " + (System.currentTimeMillis() - wall));
      // Simulate work which blocked the main thread while a frame was pending. The next callback
      // should see the elapsed time without waiting for another full second of simulated time.
      long before = SystemClock.uptimeMillis();
      long wallBefore = System.currentTimeMillis();
      new android.os.Handler(getMainLooper()).postDelayed(() -> {
        System.err.println("STALL " + (SystemClock.uptimeMillis() - before) + " " +
            (System.currentTimeMillis() - wallBefore));
        done = true;
        if (screen != null) screen.finish();
      }, 250);
      try {
        Thread.sleep(750);
      } catch (InterruptedException e) {
        throw new AssertionError(e);
      }
    }, 1000);
  }

  public static class Screen extends android.app.Activity {
    @Override protected void onCreate(android.os.Bundle state) {
      super.onCreate(state);
      screen = this;
      long actUp = SystemClock.uptimeMillis();
      long actWall = System.currentTimeMillis();
      new android.os.Handler(getMainLooper()).postDelayed(() -> {
        System.err.println("ACTIVITY " + (SystemClock.uptimeMillis() - actUp) + " " +
            (System.currentTimeMillis() - actWall));
      }, 400);
      if (done) finish();
    }
  }
}
JAVA
javac --release 8 -cp "$ANDROID" -d . Probe.java
"$TOOLS/d8" --lib "$ANDROID" --min-api 24 --output . test/uptime/*.class
"$TOOLS/aapt2" link -I "$ANDROID" --manifest AndroidManifest.xml -o test.apk
zip -q test.apk classes.dex
export APKSIM_HOME="$PWD/state" APKSIM_CONFIG_DIR="$PWD/config" APKSIM_STANDBY=0 APKSIM_NO_PIN=1
mkdir state config
native_ms() {
  python3 - <<'PY'
import ctypes
now = ctypes.CDLL(None).clock_gettime_nsec_np
now.restype = ctypes.c_uint64
print(now(6) // 1_000_000)
PY
}
for mode in default enabled; do
  options=()
  if [[ $mode == enabled ]]; then options=(--jvm -Dapksim.nativeUptime=true); fi
  before=$(native_ms)
  "$ROOT/apksim" --headless --no-network --no-autofill --timeout 20 ${options[@]+"${options[@]}"} "$PWD/test.apk" >probe.log 2>&1 || { tail -30 probe.log; exit 1; }
  after=$(native_ms)
  awk -v mode="$mode" -v lo="$before" -v hi="$after" '
    /^UPTIME / {
      print mode, $0
      start_ok = (mode == "enabled" ? $2 >= lo && $3 <= hi : $2 < 10000)
      ok = start_ok && $3 >= $2 && $4 >= 1000 && $4 < 3000 && $5 >= 980
    }
    /^ACTIVITY / {
      print mode, $0
      act_ok = $2 >= 400 && $3 >= 250
    }
    /^STALL / {
      print mode, $0
      lag = $3 - $2
      stall_ok = $3 >= 730 && (mode == "enabled" ? $2 >= 650 && lag < 150 : $2 >= 250 && $2 < 500)
    }
    END { exit !(ok && act_ok && stall_ok) }' probe.log
done
