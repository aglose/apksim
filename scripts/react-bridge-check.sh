#!/bin/bash
# Check the opt-in class initialization order with a synthetic APK. Requires Android SDK 35 and build-tools 36.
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
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="test.bridge">
  <uses-sdk android:minSdkVersion="23" android:targetSdkVersion="34"/>
  <application android:name=".App" android:theme="@android:style/Theme.Material.Light.NoActionBar">
    <activity android:name=".Probe" android:exported="true">
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
      </intent-filter>
    </activity>
  </application>
</manifest>
XML
cat > App.java <<'JAVA'
package test.bridge;
public class App extends android.app.Application {
  @Override public void onCreate() {
    super.onCreate();
    System.err.println("ORDER app");
  }
}
JAVA
cat > Probe.java <<'JAVA'
package test.bridge;
public class Probe extends android.app.Activity {
  @Override protected void onCreate(android.os.Bundle state) {
    super.onCreate(state);
    System.err.println("ORDER activity");
  }
}
JAVA
for name in NativeMap NativeArray; do
  cat > "$name.java" <<JAVA
package com.facebook.react.bridge;
public class $name {
  static { System.err.println("ORDER $name"); }
}
JAVA
done
javac --release 8 -Xlint:-options -cp "$ANDROID" -d . *.java
"$TOOLS/d8" --lib "$ANDROID" test/bridge/*.class com/facebook/react/bridge/*.class
"$TOOLS/aapt2" link -I "$ANDROID" --manifest AndroidManifest.xml -o test.apk
zip -q test.apk classes.dex
export APKSIM_HOME="$PWD/state" APKSIM_CONFIG_DIR="$PWD/config" APKSIM_STANDBY=0 APKSIM_NO_PIN=1
mkdir state config
for mode in false true; do
  "$ROOT/apksim" --window hidden --no-network --exit-after-first-frame --timeout 30 --jvm "-Dapksim.preloadReactBridge=$mode" "$PWD/test.apk" >"$mode.log" 2>&1 || { tail -100 "$mode.log"; exit 1; }
  grep '^ORDER ' "$mode.log" >"$mode.actual"
done
printf 'ORDER %s\n' app activity | diff -u - false.actual
printf 'ORDER %s\n' app NativeMap NativeArray activity | diff -u - true.actual
echo 'PASS: opt-in React bridge initialization between application and activity'
