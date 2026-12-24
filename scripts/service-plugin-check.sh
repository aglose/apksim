#!/bin/bash
# Build outside the runtime class path, bind from a second plugin, repeat under instrumentation.
set -euo pipefail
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
mkdir "$out/client/META-INF"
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
both=(--plugin "$out/service.jar" --plugin "$out/probe.jar")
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
grep -q 'probe closed' "$out/run.log"
run "${both[@]}" --instrument "$testapk"
grep -q '^OK (4 tests)' "$out/run.log"
[[ "$(grep -c 'probe received greeting' "$out/run.log")" == 4 ]]
[[ "$(grep -c 'probe closed' "$out/run.log")" == 4 ]]
run --jvm '-Xlog:class+load=info' --exit-after-first-frame
if grep -E 'class,load.*(dev.apksim.ServicePlugins|dev.apksim.plugin\.|example.Greeting|check.Probe)' "$out/run.log"; then
  echo "ordinary launch loaded plugin classes" >&2; exit 1
fi
echo "service-plugin-check: passed"
