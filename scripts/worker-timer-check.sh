#!/bin/bash
# Build a worker timer probe for normal launches. Requires Android SDK 35 and build-tools 36.
set -euo pipefail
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
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="test.timer">
  <uses-sdk android:minSdkVersion="23" android:targetSdkVersion="34"/>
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
package test.timer;
import com.facebook.react.modules.core.JavaTimerManager;
public class Probe extends android.app.Activity {
  @Override protected void onCreate(android.os.Bundle state) {
    super.onCreate(state);
    new android.os.Handler(getMainLooper()).postDelayed(() -> {
      // Hold the main looper in one turn as a worker creates two identical timers.
      Thread worker = new Thread(() -> {
        long first = JavaTimerManager.createTimer(true, 500);
        long start = System.nanoTime();
        while (System.nanoTime() - start < 32_000_000L) Thread.yield();
        long second = JavaTimerManager.createTimer(false, 500);
        System.err.println("WORKER_DELTA " + (second - first));
      });
      worker.start();
      try { worker.join(5000); } catch (InterruptedException e) { throw new AssertionError(e); }
      finish();
    }, 200);
  }
}
JAVA
src="$ROOT/testapks/composeapp/app/src/androidTest"
javac --release 8 -Xlint:-options -cp "$ANDROID" -d . Probe.java $(find "$src" -path '*/com/facebook/react/*' \( -name JavaTimerManager.java -o -name SystemClock.java \))
"$TOOLS/d8" --lib "$ANDROID" $(find . -name '*.class')
"$TOOLS/aapt2" link -I "$ANDROID" --manifest AndroidManifest.xml -o test.apk
zip -q test.apk classes.dex
export APKSIM_HOME="$PWD/state" APKSIM_CONFIG_DIR="$PWD/config" APKSIM_STANDBY=0 APKSIM_NO_PIN=1
mkdir state config
"$ROOT/apksim" --window hidden --no-network --timeout 30 "$PWD/test.apk" >probe.log 2>&1 || { tail -40 probe.log; exit 1; }
grep '^WORKER_DELTA ' probe.log
awk '/^WORKER_DELTA / && $2 >= 20 { ok = 1 } END { exit !ok }' probe.log
