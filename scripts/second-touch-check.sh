#!/bin/bash
# Build an unsigned Activity that prints the events received by the app. Requires Android SDK 35 and build-tools 36.
#   scripts/second-touch-check.sh [--engine art]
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
python3 - "$ROOT/apksim" "$@" <<'PY'
import json
from pathlib import Path
import re
import socket
import subprocess
import sys
import time
import zipfile

art = "art" in sys.argv[2:]
# What to send after `touch`, and the event the app gets ("error": a refusal). "!": another command, "?": what the app is behind.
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
    # The first finger lifts first. The other goes on alone, and no move of the first brings it back.
    ("down 100 200", "0 0 0:100,200"),
    ("second-down 300 400 1", "5 1 0:100,200 1:300,400"),
    ("second-up 110 210 0", "6 0 0:110,210 1:300,400"),
    ("move id 1 320 420", "2 0 1:320,420"),
    ("move 999 999", None),
    ("second-down 150 250 0", "5 0 0:150,250 1:320,420"),
    ("move id 0 160 260 1 330 430", "2 0 0:160,260 1:330,430"),
    ("second-up 165 265 0", "6 0 0:165,265 1:330,430"),
    ("up 340 440 1", "1 0 1:340,440"),
    # Three fingers, and a release with no id once the first has lifted: the lowest one left ends the gesture.
    ("down 100 200", "0 0 0:100,200"),
    ("second-down 200 200 1", "5 1 0:100,200 1:200,200"),
    ("second-down 300 200 4", "5 2 0:100,200 1:200,200 4:300,200"),
    ("second-up 100 200 0", "6 0 0:100,200 1:200,200 4:300,200"),
    ("move id 1 210 220 4 310 230", "2 0 1:210,220 4:310,230"),
    ("up 500 600", "6 1 1:500,600 4:310,230"),
    (None, "1 0 1:500,600"),
    # A cancel has only the fingers that are down.
    ("down 100 200", "0 0 0:100,200"),
    ("second-down 300 400 1", "5 1 0:100,200 1:300,400"),
    ("second-up 100 200 0", "6 0 0:100,200 1:300,400"),
    ("cancel 0 0", "3 0 1:300,400"),
    # A gesture that begins with another id than 0.
    ("down 100 200 2", "0 0 2:100,200"),
    ("second-down 300 400 0", "5 0 0:300,400 2:100,200"),
    ("second-up 310 410 0", "6 0 0:310,410 2:100,200"),
    ("up 120 220 2", "1 0 2:120,220"),
    # Out of sequence: the only finger down does not lift as a further one, nor one of two as the last.
    ("down 100 200", "0 0 0:100,200"),
    ("second-up 100 200 0", None),
    ("second-down 300 400 1", "5 1 0:100,200 1:300,400"),
    ("up 100 200 0", None),
    ("move id 1 320 420", "2 0 0:100,200 1:320,420"),
    ("second-up 320 420 1", "6 1 0:100,200 1:320,420"),
    ("up 100 200 0", "1 0 0:100,200"),
    # A finger that comes or lifts can bring where the others are by then, in the same event.
    ("down 100 200", "0 0 0:100,200"),
    ("second-down 300 400 1 0 105 205", "5 1 0:105,205 1:300,400"),
    ("second-up 110 210 0 1 320 420", "6 0 0:110,210 1:320,420"),
    ("second-down 120 220 0 1 330 430", "5 0 0:120,220 1:330,430"),
    ("cancel 0 0" if art else "cancel", "3 0 0:120,220 1:330,430"),
    # `cancel X Y` is where finger 0 is by then (ART: where it was).
    ("down 100 100", "0 0 0:100,100"),
    ("cancel 150 160", "3 0 0:100,100" if art else "3 0 0:150,160"),
    # A wrong line while fingers are down leaves them down.
    ("down 100 200", "0 0 0:100,200"),
    ("cancel 1 2 3", "error"),
    ("move NaN 0", "error"),
    ("move id 0 5 Infinity", "error"),
    ("up NaN 0 0", "error"),
    ("second-down 1 2 1 0 NaN 3", "error"),
    ("second-down 1 2 1 0 3", "error"),
    ("move 130 230", "2 0 0:130,230"),
    ("up 130 230", "1 0 0:130,230"),
]
if not art:
    steps += [
        # A second `down` cancels the touch before it.
        ("down 100 200", "0 0 0:100,200"),
        ("second-down 300 400 1", "5 1 0:100,200 1:300,400"),
        ("down 500 600 3", "3 0 0:100,200 1:300,400"),
        (None, "0 0 3:500,600"),
        # A move that ends in a finger that is not down goes out with the ones that are.
        ("move 7 7 3 510 610", "2 0 3:510,610"),
        ("up 510 610 3", "1 0 3:510,610"),
        # What a refused event says of the others is refused with it: the app does not see it, nor does the recorder.
        ("!rec on input", None),
        ("down 100 200", "0 0 0:100,200"),
        ("second-up 0 0 7 0 999 999", None),
        ("second-down 300 400 1 5 999 999", None),
        ("second-down 300 400 1", "5 1 0:100,200 1:300,400"),
        ("second-down 1 2 1 0 999 999", None),
        ("second-up 300 400 1 0 110 210 5 999 999", None),
        ("second-up 300 400 1 0 120 220", "6 1 0:120,220 1:300,400"),
        ("up 120 220", "1 0 0:120,220"),
        ("!rec save refused.apkrec", None),
        # Home cancels the touch going on. Its fingers' later events are nobody's, also once the app is back.
        ("down 100 200", "0 0 0:100,200"),
        ("second-down 300 400 1", "5 1 0:100,200 1:300,400"),
        ("!home", "3 0 0:100,200 1:300,400"),
        ("second-up 100 200 0", None),
        ("up 300 400 1", None),
        ("up 300 400", None),
        ("?home", None),
        ("!resume", None),
        ("down 100 200", "0 0 0:100,200"),
        ("!home", "3 0 0:100,200"),
        ("!resume", None),
        ("?none", None),
        ("move 110 210", None),
        ("second-down 300 400 1", None),
        ("up 110 210 0", None),
        # A touch of the home screen's own brings the app back as its last finger lifts, with none left down.
        ("!home", None),
        ("down 100 200", None),
        ("second-down 300 400 1", None),
        ("up 300 400 1", None),
        ("second-up 100 200 0", None),
        ("up 100 200 0", None),
        ("?home", None),
        ("up 300 400 1", None),
        ("?none", None),
        ("move id 1 310 410", None),
        ("down 100 200", "0 0 0:100,200"),
        # A restart leaves none down either.
        ("!restart", None),
        ("!settle 5000", None),
        ("move 110 210", None),
        ("up 110 210 0", None),
        ("down 100 200", "0 0 0:100,200"),
        ("up 100 200", "1 0 0:100,200"),
    ]
# A line that is wrong does nothing, whatever comes before the mistake in it.
wrong = ["down 1 2 32", "down 1 2 -1", "down 1", "cancel 1 2 3", "move id 1 5", "move id 0 5 6 1 7", "move id 0 5 6 40 7 8", "move 5 6 1 7", "move id 1 10 10 1 20 20", "move 10 10 1 20 20 1 30 30"]
wrong += ["second-down 1 2 1 0 3 4 0 5 6", "down NaN 2", "up 1 Infinity", "cancel NaN 0", "second-up 1 2 1 1 3 4"]
log = Path("probe.log")
if art:  # refuses a move that names a finger that is not down, where the default runtime leaves that finger out
    steps = [(action and action.replace(" 7 1 1", ""), expected) for action, expected in steps]
args = [sys.argv[1], *sys.argv[2:], "--headless", "--no-network", "--control", "auto", "--timeout", "35", str(Path("test.apk").resolve())]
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
                print("info" if action[0] == "?" else action[1:] if action[0] == "!" else f"touch {action}", file=stream, flush=True)
                answer = stream.readline().strip()
                if action[0] == "?":
                    assert f"behind={action[1:]} " in answer, (action, answer)
                elif expected == "error":
                    assert answer.startswith("error"), (action, answer)
                elif action[0] != "!":
                    # ART says what is wrong with one out of sequence.
                    assert answer == "ok" or art and expected is None and answer.startswith("error"), (action, answer)
                time.sleep(.09)
            for action in wrong:
                print("touch", action, file=stream, flush=True)
                answer = stream.readline().strip()
                assert answer.startswith("error"), (action, answer)
            print("quit", file=stream, flush=True)
        assert proc.wait(timeout=5) == 0
    finally:
        if proc.poll() is None:
            proc.kill()
assert "NOT A FINGER" not in log.read_text(), re.findall("^NOT A FINGER.*", log.read_text(), re.M)
events = re.findall(r"^PTR (\d+) (.*)$", log.read_text(), re.M)
assert [event for _, event in events] == [expected for _, expected in steps if expected not in (None, "error")], events
if not art:
    with zipfile.ZipFile("refused.apkrec") as z:
        recorded = [json.loads(line) for line in z.read("input.jsonl").decode().splitlines()]
    recorded = [(e["ev"], e["x"], e["y"], e["v"]) for e in recorded if "ev" in e]
    assert recorded == [("down", 100, 200, 0), ("second-down", 300, 400, 1), ("pointer-move", 120, 220, 0), ("second-up", 300, 400, 1), ("up", 120, 220, 0)], recorded
gestures = []
for stamp, event in events:
    if event.startswith("0 "):
        gestures.append(stamp)
    assert stamp == gestures[-1], events  # the time the gesture's first finger went down, also once that one has lifted
assert len(set(gestures)) == len(gestures), events
print("PASS: nested touch, cancellation, fresh gesture, three moving fingers, fingers that lift in any order, and a touch that Home ends")
PY
