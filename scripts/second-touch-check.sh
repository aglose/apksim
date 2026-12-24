#!/bin/bash
# Build an unsigned Activity that prints the events received by the app. Requires Android SDK 35 and build-tools 36.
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
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="test.multi">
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
package test.multi;
import android.view.MotionEvent;
public class Probe extends android.app.Activity {
  @Override public boolean dispatchTouchEvent(MotionEvent e) {
    String line = "PTR " + e.getDownTime() + " " + e.getActionMasked() + " " + e.getActionIndex();
    for (int j = 0; j < e.getPointerCount(); j++) {
      line += " " + e.getPointerId(j) + ":" + (int) e.getX(j) + "," + (int) e.getY(j);
    }
    System.err.println(line);
    // Compose takes another tool type in a gesture for another device, and cancels the gesture.
    for (int j = 0; j < e.getPointerCount(); j++) if (e.getToolType(j) != MotionEvent.TOOL_TYPE_FINGER) System.err.println("NOT A FINGER " + line);
    return true;
  }
}
JAVA
javac --release 8 -Xlint:-options -cp "$ANDROID" -d . Probe.java
"$TOOLS/d8" --lib "$ANDROID" test/multi/Probe.class
"$TOOLS/aapt2" link -I "$ANDROID" --manifest AndroidManifest.xml -o test.apk
zip -q test.apk classes.dex
export APKSIM_HOME="$PWD/state" APKSIM_CONFIG_DIR="$PWD/config" APKSIM_STANDBY=0 APKSIM_NO_PIN=1
mkdir state config
python3 - "$ROOT/apksim" <<'PY'
from pathlib import Path
import re
import socket
import subprocess
import sys
import time

steps = [
    ("second-down 10 20", None),
    ("second-up 10 20", None),
    ("down 200 400", "0 0 0:200,400"),
    ("second-down 450 600", "5 1 0:200,400 1:450,600"),
    ("second-down 1 2", None),
    ("move 220 410", "2 0 0:220,410 1:450,600"),
    ("second-up 450 600", "6 1 0:220,410 1:450,600"),
    ("second-up 1 2", None),
    ("up 220 410", "1 0 0:220,410"),
    ("down 100 150", "0 0 0:100,150"),
    ("second-down 300 450", "5 1 0:100,150 1:300,450"),
    ("cancel 100 150", "3 0 0:100,150 1:300,450"),
    ("down 700 900", "0 0 0:700,900"),
    ("second-down 30 40", "5 1 0:700,900 1:30,40"),
    ("up 700 900", "6 1 0:700,900 1:30,40"),
    (None, "1 0 0:700,900"),
    ("down 100 200", "0 0 0:100,200"),
    ("second-down 200 200 1", "5 1 0:100,200 1:200,200"),
    ("second-down 300 200 4", "5 2 0:100,200 1:200,200 4:300,200"),
    ("move 110 210 1 210 220 4 310 230", "2 0 0:110,210 1:210,220 4:310,230"),
    ("move 120 220 4 320 240 7 1 1", "2 0 0:120,220 1:210,220 4:320,240"),
    ("second-up 211 221 1", "6 1 0:120,220 1:211,221 4:320,240"),
    ("second-down 400 500 2", "5 1 0:120,220 2:400,500 4:320,240"),
    ("up 130 230", "6 2 0:130,230 2:400,500 4:320,240"),
    (None, "6 1 0:130,230 2:400,500"),
    (None, "1 0 0:130,230"),
]
log = Path("probe.log")
args = [sys.argv[1], "--headless", "--no-network", "--control", "auto", "--timeout", "35", str(Path("test.apk").resolve())]
with log.open("w") as out, subprocess.Popen(args, stdout=out, stderr=subprocess.STDOUT) as proc:
    try:
        deadline = time.monotonic() + 30
        while True:
            text = log.read_text()
            port = re.search(r"control port (\d+)", text)
            if port and "first-frame" in text:
                break
            if proc.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError(text[-1000:])
            time.sleep(.1)
        with socket.create_connection(("127.0.0.1", int(port[1])), timeout=5) as sock, sock.makefile("rw") as stream:
            for action, expected in steps:
                if action is None:
                    continue
                print("touch", action, file=stream, flush=True)
                assert stream.readline().strip() == "ok", action
                time.sleep(.09)
            print("quit", file=stream, flush=True)
        assert proc.wait(timeout=5) == 0
    finally:
        if proc.poll() is None:
            proc.kill()
assert "NOT A FINGER" not in log.read_text(), re.findall("^NOT A FINGER.*", log.read_text(), re.M)
events = re.findall(r"^PTR (\d+) (.*)$", log.read_text(), re.M)
assert [event for _, event in events] == [expected for _, expected in steps if expected is not None], events
for start, end in ((0, 5), (5, 8), (8, 12), (12, 22)):
    assert len({stamp for stamp, _ in events[start:end]}) == 1, events
print("PASS: nested touch, cancellation, fresh gesture and three moving fingers")
PY
