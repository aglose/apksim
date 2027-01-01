#!/bin/bash
# Build outside the runtime class path, bind from a second plugin, repeat under instrumentation.
set -Eeuo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
source scripts/jdk.sh
out="$(mktemp -d "$ROOT/work/plugin check.XXXXXX")"
trap 'rm -rf "$out"' EXIT
trap 'cat "$out/run.log" >&2 2>/dev/null || true' ERR
app=testapks/manifest-fixture/manifest-fixture.apk
testapk=testapks/manifest-fixture/manifest-fixture-test.apk
sample=examples/service-plugin
# An Android SDK's android.jar works too. Our instrumented framework additionally needs its marker interfaces.
sandbox=(work/runtime/lib/sandbox-*.jar)
cp="work/plugin-api.jar:${ANDROID_JAR:-work/runtime/android-all-flat.jar:${sandbox[0]}}"
"$JDK/bin/javac" --release 22 -cp "$cp" -d "$out/service" "$sample/Greeting.java"
"$JDK/bin/jar" cf "$out/service.jar" -C "$out/service" . -C "$sample" META-INF
"$JDK/bin/javac" --release 22 -cp "$cp" -d "$out/client" scripts/service-plugin/Probe.java
# Classes of a library's in packages that Android has too, or seems to.
mkdir "$out/library"
echo 'package org.json; class XML {}' > "$out/library/XML.java"
echo 'package android.support; class Bundled {}' > "$out/library/Bundled.java"
"$JDK/bin/javac" --release 22 -d "$out/sharing" "$out/library/"*.java
"$JDK/bin/javac" --release 22 -cp "$cp" -d "$out/sharing" scripts/service-plugin/Sharing.java
mkdir "$out/sharing/META-INF"
printf 'api=1\nid=sharing\nclass=check.Sharing\n' > "$out/sharing/META-INF/apksim-plugin.properties"
"$JDK/bin/jar" cf "$out/sharing.jar" -C "$out/sharing" .
mkdir "$out/client/META-INF"
"$JDK/bin/javac" --release 22 -cp "$cp" -d "$out/lasting" scripts/service-plugin/Lasting*.java
mkdir "$out/lasting/META-INF"
lasting() {  # NAME ID CLASS VALUE
  printf 'api=1\nid=%s\nclass=check.%s\nlasting=%s\n' "$2" "$3" "$4" > "$out/lasting/META-INF/apksim-plugin.properties"
  "$JDK/bin/jar" cf "$out/$1.jar" -C "$out/lasting" .
}
probe() {
  printf 'api=%s\nid=probe\nclass=check.Probe\n' "$1" > "$out/client/META-INF/apksim-plugin.properties"
  "$JDK/bin/jar" cf "$out/probe.jar" -C "$out/client" .
}
run() {
  ./apksim --no-defaults --headless --timeout 40 "$@" "$app" > "$out/run.log" 2>&1
}
refuse() {
  local why="$1"; shift
  if run --exit-after-first-frame "$@"; then echo "expected refusal: $why" >&2; exit 1; fi
  grep -Fq "$why" "$out/run.log"
}
both=(--plugin "$out/service.jar" --plugin "$out/probe.jar" --plugin "$out/sharing.jar")
probe 2
refuse 'expected api=1' "${both[@]}"
refuse 'duplicate plugin id' --plugin "$out/service.jar" --plugin "$out/service.jar"
refuse 'missing META-INF/apksim-plugin.properties' --plugin work/plugin-api.jar
refuse 'cannot read' --plugin "$out/no.jar"
probe 1
refuse 'cannot install service plugin probe' --plugin "$out/probe.jar"
grep -q 'probe closed' "$out/run.log"
run "${both[@]}" --exit-after-first-frame
grep -q 'probe received greeting' "$out/run.log"
grep -q 'sharing checked' "$out/run.log"
grep -q 'probe closed' "$out/run.log"
# ClassRuleArgumentsTest in the manifest fixture reads this argument before the first test.
run "${both[@]}" --instrument "$testapk" -e fixture given
tests=5
grep -q "^OK ($tests tests)" "$out/run.log"
# Bash 3.2 on macOS can continue after a failed [[ ... ]] under set -e.
test "$(grep -c 'probe received greeting' "$out/run.log")" -eq "$tests"
test "$(grep -c 'probe closed' "$out/run.log")" -eq "$tests"
# A service and a client that stay from test to test, and what must be reset all the same.
lasting wrong lasting-service LastingService yes
refuse 'lasting is true or false' --plugin "$out/wrong.jar"
lasting lasting-service lasting-service LastingService true
lasting lasting-client lasting-client LastingClient true
lasting eligibility eligibility LastingEligibility true
lasting eligibility-client eligibility-client 'LastingEligibility$Client' true
run --plugin "$out/lasting-service.jar" --plugin "$out/lasting-client.jar" \
  --plugin "$out/eligibility.jar" --plugin "$out/eligibility-client.jar" "${both[@]}" --instrument "$testapk" -e fixture given
grep -q "^OK ($tests tests)" "$out/run.log"
test "$(grep -c 'probe received greeting' "$out/run.log")" -eq "$tests"
for test in $(seq "$tests"); do
  grep -q "lasting client: test $test passed" "$out/run.log"
  grep -q "lasting eligibility: test $test passed" "$out/run.log"
done
test "$(grep -c 'lasting client: connected again' "$out/run.log")" -eq "$((tests - 1))"
# An install that fails halfway fails its own test only, and leaves nothing.
lasting lasting-broken lasting-broken LastingBroken true
# Without ClassRuleArgumentsTest: its class fixtures fail too when the first test's setup does.
if run --plugin "$out/lasting-broken.jar" --instrument "$testapk" -e notClass dev.apksim.manifestfixture.ClassRuleArgumentsTest; then
  echo "expected a failed test" >&2; exit 1
fi
grep -q '^Tests run: 4,  Failures: 1' "$out/run.log"
test "$(grep -c 'lasting broken: refused' "$out/run.log")" -eq 3
# Another app's activities: a stand-in answers those a running app starts, and those of a test run.
"$JDK/bin/javac" --release 22 -cp "$cp" -d "$out/screens" scripts/service-plugin/Screens.java testapks/result-fixture/Ticket.java
mkdir "$out/screens/META-INF"
printf 'api=1\nid=screens\nclass=check.Screens\n' > "$out/screens/META-INF/apksim-plugin.properties"
"$JDK/bin/jar" cf "$out/screens.jar" -C "$out/screens" .
app=testapks/result-fixture/result-fixture.apk
status=0
APKSIM_LOGCAT=1 run --timeout 15 --permissions grant --plugin "$out/screens.jar" --activity 'dev.apksim.resultfixture.Client$Outside' || status=$?
test "$status" -eq 124  # the app stays, until the time is up
sed -n 's/^I.ResultCheck: outside //p' "$out/run.log" | sort > "$out/results"
printf '%s\n' 'activity 11 -1 null' 'activity 14 -1 answer there and back' 'activity 16 -1 answer' 'activity 18 -1 answer' 'activity 19 0 null' 'activity 21 0 null' 'activity 3 -1 answer' 'activity 4 -1 answer' 'activity 5 0 null' 'activity 7 -1 answer' \
  'activity 8 -1 answer 8' 'fragment 6 -1 answer' 'permission 13 0 null' | sort | diff - "$out/results"
test "$(grep -c 'screen asked from Outside' "$out/run.log")" -eq 14
test "$(grep -c 'screen asked from null' "$out/run.log")" -eq 1
# Rebuilt from its saved state in a new process, the app still gets the answer.
port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
APKSIM_LOGCAT=1 run --plugin "$out/screens.jar" --control "$port" --activity 'dev.apksim.resultfixture.Client$Waiting' &
for _ in $(seq 100); do grep -q 'screen asked from Waiting' "$out/run.log" && break; sleep 0.1; done
python3 scripts/drive.py "$port" process-death > "$out/death"
grep -q 'ok, 1 activity rebuilt' "$out/death"
for _ in $(seq 100); do grep -q 'outside activity 12 -1 answer' "$out/run.log" && break; sleep 0.1; done
# Another app's request that an activity hands on is answered too, once and not cancelled.
python3 scripts/drive.py "$port" "system deliver 77 $(sed -n 's/^forward intent //p' "$out/run.log" | head -1)" > /dev/null
for _ in $(seq 100); do grep -q 'system: result 77' "$out/run.log" && break; sleep 0.1; done
python3 scripts/drive.py "$port" quit > /dev/null
wait $!
grep -q 'outside activity 12 -1 answer' "$out/run.log"
grep -q 'system: result 77 -1 ' "$out/run.log"
test "$(grep -c 'system: result 77' "$out/run.log")" -eq 1
# An answer that waits for an activity under another one outlives the process too: the activity hears of it once it is in front.
APKSIM_LOGCAT=1 run --control "$port" --activity 'dev.apksim.resultfixture.Client$Alone' &
for _ in $(seq 100); do grep -q 'cover focus true' "$out/run.log" && break; sleep 0.1; done
start="$(printf %s "am start -n 'dev.apksim.resultfixture/.Client\$Two' --es stay 1" | base64 | tr -d '\n')"
python3 scripts/drive.py "$port" "tabshell full $start" > "$out/death"
for _ in $(seq 100); do grep -q 'cover check' "$out/run.log" && break; sleep 0.1; done
python3 scripts/drive.py "$port" 'settle' process-death 'settle' stack >> "$out/death"
if grep -q 'alone answered' "$out/run.log"; then echo "the answer came to an activity that is not in front" >&2; exit 1; fi
python3 scripts/drive.py "$port" back 'wait 1000' quit > /dev/null
wait $!
test "$(grep -c 'alone answered 109' "$out/run.log")" -eq 1
# A fragment's request keeps its fragment when an activity started just before it starts the same page. Then 1000 starts
# from a thread, taken while more come in, stay in order.
APKSIM_LOGCAT=1 run --control "$port" --activity 'dev.apksim.resultfixture.Client$Mixed' &
for _ in $(seq 200); do grep -q 'mixed out of turn' "$out/run.log" && break; sleep 0.1; done
python3 scripts/drive.py "$port" quit > /dev/null
wait $!
grep -q 'mixed fragment 31' "$out/run.log"
grep -q 'mixed out of turn 0$' "$out/run.log"
# The settings of a widget that hand on their answer, as they end: the home screen is in front, and hears it.
run --plugin "$out/screens.jar" --control "$port" --launcher --activity 'dev.apksim.resultfixture.Client$Waiting' &
for _ in $(seq 200); do python3 scripts/drive.py "$port" ping 2>/dev/null | grep -q pong && break; sleep 0.1; done
python3 scripts/drive.py "$port" 'settle 10000 300' home 'settle 10000 300' 'widget add .Client$Counter' 'wait 2000' 'settle 10000 300' launcher widget quit > "$out/forwarded"
wait $!
grep -q 'launcher -> home' "$out/forwarded"
grep -q 'Counter' <(sed -n 's/^widget -> //p' "$out/forwarded")
if grep -q configuring "$out/forwarded"; then cat "$out/forwarded" >&2; exit 1; fi
run --plugin "$out/screens.jar" --instrument testapks/result-fixture/result-fixture-test.apk
grep -q '^OK (6 tests)' "$out/run.log"
# 12 starts in each of the two whole runs, 1 before the recreation, 1 in the onCreate that sleeps, 1 beside the monitor,
# which blocks the rest (the Wi-Fi settings), and 201 while another thread's are blocked.
test "$(grep -c 'screen asked from' "$out/run.log")" -eq 228
app=testapks/manifest-fixture/manifest-fixture.apk
# Control commands: over the control port, and from a test's shell.
"$JDK/bin/javac" --release 22 -cp "$cp" -d "$out/commands" scripts/service-plugin/Commands.java
mkdir "$out/commands/META-INF"
printf 'api=1\nid=commands\nclass=check.Commands\n' > "$out/commands/META-INF/apksim-plugin.properties"
"$JDK/bin/jar" cf "$out/commands.jar" -C "$out/commands" .
port="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
run --plugin "$out/commands.jar" --control "$port" --activity dev.apksim.manifestfixture.OtherActivity &  # it stays
python3 - "$port" > "$out/answers" <<'PY'
import socket, sys, time
for _ in range(300):  # the port opens before the app's first frame
    try:
        c = socket.create_connection(("127.0.0.1", int(sys.argv[1])))
        break
    except OSError:
        time.sleep(0.1)
f = c.makefile("rw")
def ask(command):
    f.write(command + "\n")
    f.flush()
    return f.readline().rstrip("\n")
ask("settle")
for command in ("calls", "null"):
    print(ask("plugin commands " + command))
for command in ("plugin commands calls", "plugin commands fail", "plugin commands", "plugin nobody", "plugin"):
    print(ask("checked " + command))
for command in ("throw", "missing", "number s3cret"):
    print(ask("checked plugin commands " + command).split(":")[0])
ask("swipe 300 900 300 600 400")
print(ask("plugin commands lifts"))  # after the input sent before it
ask("quit")
PY
wait $!
diff - "$out/answers" <<'END'
calls 1
ok
ok calls 3
failed error: on purpose
failed usage: calls|lifts|null|fail|throw|number|open|missing
failed error: usage: plugin ID [ARGS...], where ID is one of [commands]
failed error: usage: plugin ID [ARGS...], where ID is one of [commands]
failed error
failed error
failed error
lifts 1
END
grep -q 'plugin commands (5 characters)' "$out/run.log"  # an argument could be a token
grep -q 'service plugin command failed: java.lang.NumberFormatException' "$out/run.log"
if grep s3cret "$out/run.log"; then echo "an argument is in the log" >&2; exit 1; fi
# A command leaves a force-stopped app stopped, unless it opens an activity.
ports="$(python3 -c 'import socket; a = [socket.socket() for _ in "ab"]; [s.bind(("127.0.0.1", 0)) for s in a]; print(*[s.getsockname()[1] for s in a])')"
run --plugin "$out/commands.jar" --control "${ports% *}" --adb "${ports#* }" --activity dev.apksim.manifestfixture.OtherActivity &
python3 scripts/service-plugin/stopped.py ${ports} "$app"
wait $!
run --plugin "$out/commands.jar" --instrument testapks/manifest-fixture/manifest-fixture-commands-test.apk
grep -q '^OK (2 tests)' "$out/run.log"
test "$(grep -c 'commands closed' "$out/run.log")" -eq 2
# System services in place of apksim's, Robolectric's and nobody's, and what was there before again in each second test.
"$JDK/bin/javac" --release 22 -cp "$cp" -d "$out/system" scripts/service-plugin/SystemServices.java
mkdir "$out/system/META-INF"
printf 'api=1\nid=system\nclass=check.SystemServices\nlasting=true\n' > "$out/system/META-INF/apksim-plugin.properties"
"$JDK/bin/jar" cf "$out/system.jar" -C "$out/system" .
run --plugin "$out/system.jar" --exit-after-first-frame
grep -q 'system services 1: cleared' "$out/run.log"
run --plugin "$out/system.jar" --instrument "$testapk" -e fixture given
grep -q "^OK ($tests tests)" "$out/run.log"
printf 'system services %s\n' '1: cleared' '2: refused' '3: cleared' '4: refused' '5: cleared' > "$out/expected"
grep '^system services' "$out/run.log" | sort | diff "$out/expected" -
run --jvm '-Xlog:class+load=info' --exit-after-first-frame
if grep -E 'class,load.*(dev.apksim.ServicePlugins|dev.apksim.plugin\.|example.Greeting|check\.)' "$out/run.log"; then
  echo "ordinary launch loaded plugin classes" >&2; exit 1
fi
echo "service-plugin-check: passed"
