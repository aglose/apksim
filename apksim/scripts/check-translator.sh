#!/bin/bash
# Translates the .dex files in testapks/translator-fixture (R8- and D8-built code in shapes the DEX translator once
# miscompiled) and runs them on a plain JVM: exits 1 if any check fails. Needs work/apksim.jar (scripts/build.sh).
#   scripts/check-translator.sh [FILE.dex|FOLDER...]   (a folder of classes.dex, classes2.dex... is one app)
# Without arguments it also runs TimerClockCacheCheck.java (a React Native timer's cached class follows its clock's DEX
# file), ProtectedFieldCacheCheck.java (a protected field's class through the class cache), the split
# methods with locks again with line numbers translated, as --debug does, and D8's debug build with line counters, as --coverage does, with a GC inside a counted method.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
CP="${APKSIM_CHECK_CP:-}$ROOT/work/apksim.jar:$(ls "$ROOT"/work/runtime/lib/*.jar | tr '\n' ':')"
"$JDK/bin/java" -cp "$ROOT/work/apksim.jar" "$ROOT/scripts/FrameTimerClockCheck.java"
# Translated classes carry no stack map frames: apksim loads them unverified, as here. The packages are opened as the
# launcher opens them (dev.apksim.dex.ArtFields).
JAVA=("$JDK/bin/java" --add-opens java.base/java.lang=ALL-UNNAMED --add-opens java.base/java.lang.reflect=ALL-UNNAMED -XX:+UnlockDiagnosticVMOptions -XX:-BytecodeVerificationRemote -cp "$CP")
FIXTURES="$ROOT/testapks/translator-fixture"
[[ $# -eq 0 ]] || exec "${JAVA[@]}" dev.apksim.dex.TranslatorCheck "$@"
"$JDK/bin/java" -cp "$CP" "$ROOT/scripts/EnumLookupCheck.java" "$FIXTURES/enum-name-r8.dex"
"$JDK/bin/java" -cp "$CP" "$ROOT/scripts/TimerClockCacheCheck.java" "$FIXTURES/multidex"
"$JDK/bin/java" -cp "$CP" "$ROOT/scripts/ProtectedFieldCacheCheck.java" "$FIXTURES/fixture-d8-debug.dex"
status=0
"${JAVA[@]}" dev.apksim.dex.TranslatorCheck "$FIXTURES"/*.dex "$FIXTURES"/multidex || status=1
echo "with line numbers (-Dapksim.debugInfo=true):" # Fixed when the JVM starts, so a second one.
"${JAVA[@]}" -Dapksim.debugInfo=true dev.apksim.dex.TranslatorCheck "$FIXTURES"/monitors-*.dex || status=1
echo "with line counters (-Dapksim.coverage=true):"
"${JAVA[@]}" -Dapksim.coverage=true -Dapksim.deps.packages=fixture dev.apksim.dex.TranslatorCheck "$FIXTURES"/fixture-d8-debug.dex || status=1
exit $status
