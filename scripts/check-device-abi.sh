#!/bin/bash
# Checks that host-matching Build ABI fields, ro.product.cpu.* SystemProperties, and VMRuntime instruction set
# (getCurrentInstructionSet + vmInstructionSet) are seeded before Application.attachBaseContext runs in both
# test-run mode and running-instance mode, and that --build SUPPORTED_ABIS=... and --prop still take precedence
# (issue 1400). Exits 1 if any check fails. Works both in a built checkout (with work/runtime/libandroid_runtime.*)
# and inside the apksim Linux Docker image:
#   scripts/check-device-abi.sh [APKSIM_ROOT]
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APKSIM_ROOT="${1:-$ROOT}"
if [[ -n "${APKSIM_JDK:-}" && -x "$APKSIM_JDK/bin/java" ]]; then
  JAVA="$APKSIM_JDK/bin/java"
elif [[ -f "$APKSIM_ROOT/scripts/jdk.sh" ]] && (ROOT="$APKSIM_ROOT"; source "$APKSIM_ROOT/scripts/jdk.sh") >/dev/null 2>&1; then
  ROOT="$APKSIM_ROOT"
  source "$APKSIM_ROOT/scripts/jdk.sh"
  JAVA="$JDK/bin/java"
else
  JAVA="$(command -v java)"
fi
TMP="$(mktemp -d "${TMPDIR:-/tmp}/apksim-abi-check.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
LIBS="$APKSIM_ROOT/work/runtime/lib"
CP="$APKSIM_ROOT/work/apksim.jar:$APKSIM_ROOT/work/runtime/android-all-flat.jar:$(ls "$LIBS"/*.jar | grep -v nativeruntime-dist | grep -v android-all-instrumented- | tr '\n' ':')"
CP="${CP%:}"
BASE_ARGS=(
  -XX:+UseSerialGC
  -XX:TieredStopAtLevel=1
  --add-opens=java.base/java.lang=ALL-UNNAMED
  --add-opens=java.base/java.lang.reflect=ALL-UNNAMED
  --add-opens=java.base/java.io=ALL-UNNAMED
  --add-opens=java.base/java.net=ALL-UNNAMED
  --add-opens=java.base/java.util=ALL-UNNAMED
  --add-opens=java.base/java.nio=ALL-UNNAMED
  --add-exports=java.base/jdk.internal.access=ALL-UNNAMED
  --add-opens=java.base/jdk.internal.access=ALL-UNNAMED
  --add-opens=java.base/jdk.internal.loader=ALL-UNNAMED
  --add-opens=java.base/sun.nio.ch=ALL-UNNAMED
  --add-opens=java.base/sun.net.www.protocol.jar=ALL-UNNAMED
  --add-exports=java.base/sun.nio=ALL-UNNAMED
  --add-opens=java.base/sun.util.calendar=ALL-UNNAMED
  --add-opens=java.base/java.time=ALL-UNNAMED
  --enable-native-access=ALL-UNNAMED
  -Djava.awt.headless=true
  -Dapksim.root="$APKSIM_ROOT"
  -Dapksim.cacheRoot="$TMP/cache"
  -Dapksim.runtime="$APKSIM_ROOT/work/runtime"
  -Dapksim.qualifiers=w412dp-h915dp-420dpi
  -Drobolectric.offline=true
  -Drobolectric.dependency.dir="$LIBS"
  -Drobolectric.enabledSdks=37
  -Drobolectric.graphicsMode=NATIVE
  -Drobolectric.sqliteMode=NATIVE
  -Drobolectric.conscryptMode=OFF
  -Drobolectric.looperMode=PAUSED
  -Drobolectric.pixelCopyRenderMode=hardware
  -Drobolectric.logging.enabled=false
  -cp "$CP"
)
# 1. Test-run mode (ShadowSimVMRuntime)
"$JAVA" "${BASE_ARGS[@]}" \
  -Dapksim.instrument=1 \
  -Dapksim.check.label="test-run" \
  dev.apksim.DeviceAbiCheck
# 2. Test-run mode with explicit --build SUPPORTED_ABIS override
"$JAVA" "${BASE_ARGS[@]}" \
  -Dapksim.instrument=1 \
  -Dapksim.build.SUPPORTED_ABIS=x86_64,arm64-v8a \
  -Dapksim.check.label="build-override" \
  dev.apksim.DeviceAbiCheck
# 3. Running-instance mode (ShadowNativeCountingVMRuntime extending ShadowSimVMRuntime)
"$JAVA" "${BASE_ARGS[@]}" \
  -Dapksim.check.label="running-instance" \
  dev.apksim.DeviceAbiCheck
# 4. --prop ro.product.cpu.abilist, in both modes
"$JAVA" "${BASE_ARGS[@]}" \
  -Dapksim.instrument=1 \
  -Dapksim.prop.0=ro.product.cpu.abilist=armeabi-v7a,x86 \
  -Dapksim.check.label="test-run with --prop" \
  dev.apksim.DeviceAbiCheck
"$JAVA" "${BASE_ARGS[@]}" \
  -Dapksim.prop.0=ro.product.cpu.abilist=armeabi-v7a,x86 \
  -Dapksim.check.label="running-instance with --prop" \
  dev.apksim.DeviceAbiCheck
