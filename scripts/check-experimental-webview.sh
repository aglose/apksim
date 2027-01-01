#!/bin/bash
# Portable checks for the opt-in experimental Chromium Android WebView plugin (#1403):
# compiles native/rights.c, compiles the plugin and its JVM checks against core work/apksim.jar
# (verifying zero experimental classes in work/apksim.jar), runs BridgeCheck and RemoteBindersCheck
# (with ShadowSimParcel + core RemoteBinders/RemoteFds; plus RightsCheck on macOS), and verifies
# the launcher refuses EXP_WEBVIEW from the environment, activation without --no-network, disabled
# sandbox, non-default --engine, and non-macOS hosts (where the launcher has no network sandbox).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
source scripts/jdk.sh

src=experimental/android-webview
tmp="$(mktemp -d "${TMPDIR:-/tmp}/apksim-exp-webview.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT

# 1. Compile native/rights.c for this host and verify no setlocale import.
os="$(uname -s)"
if [[ "$os" == Darwin ]]; then
  lib="$tmp/librights.dylib"
  "${CC:-clang}" -O2 -Wall -Wextra -Werror -dynamiclib \
    -I"$JDK/include" -I"$JDK/include/darwin" -o "$lib" "$src/native/rights.c"
else
  lib="$tmp/librights.so"
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -shared -fPIC \
    -I"$JDK/include" -I"$JDK/include/linux" -o "$lib" "$src/native/rights.c"
fi
if nm -u "$lib" | grep -qw setlocale; then
  echo "rights native library must not import setlocale" >&2
  exit 1
fi

# 2. Verify core work/apksim.jar stays free of experimental WebView plugin classes.
if "$JDK/bin/jar" tf work/apksim.jar | grep -qE '^dev/apksim/(Bridge|ProviderCookies|ProviderWebView|ProviderZoom|Rights)(\$|\.)'; then
  echo "work/apksim.jar must not contain experimental/android-webview classes" >&2
  exit 1
fi

# 3. Compile plugin classes and tests against core work/apksim.jar.
mkdir -p "$tmp/classes" "$tmp/tests"
"$JDK/bin/javac" --release 22 -proc:none \
  -cp 'work/apksim.jar:work/runtime/lib/*' \
  -d "$tmp/classes" "$src"/src/main/java/dev/apksim/*.java

# Prefer the flattened framework jar when present, else fall back to work/runtime/lib/*.
fw_cp=""
if [[ -f work/runtime/android-all-flat.jar ]]; then
  fw_cp="work/runtime/android-all-flat.jar:"
fi
rt_cp="work/apksim.jar:$tmp/classes:${fw_cp}work/runtime/lib/*"

"$JDK/bin/javac" --release 22 -proc:none \
  -cp "$rt_cp" -d "$tmp/tests" "$src"/tests/dev/apksim/*.java

# 4. Run portable JVM checks (BridgeCheck and multi-JVM RemoteBindersCheck on ShadowSimParcel).
"$JDK/bin/java" -cp "$tmp/tests:$rt_cp" dev.apksim.BridgeCheck
"$JDK/bin/java" --enable-native-access=ALL-UNNAMED \
  -cp "$tmp/tests:$rt_cp" dev.apksim.RemoteBindersCheck "$lib"
if [[ "$os" == Darwin ]]; then
  "$JDK/bin/java" \
    --add-opens=java.base/java.io=ALL-UNNAMED \
    --add-opens=java.base/sun.nio.ch=ALL-UNNAMED \
    --enable-native-access=ALL-UNNAMED \
    -cp "$tmp/tests:$rt_cp" dev.apksim.RightsCheck "$lib"
fi

# 5. Launcher guards:
#    a) EXP_WEBVIEW=1 in environment must be cleared before reaching the option guards / build_base_cp.
set +e
err="$(EXP_WEBVIEW=1 ./apksim --headless /dev/null 2>&1)"
rc=$?
set -e
if [[ "$err" == *"requires --no-network"* || "$err" == *"experimental/android-webview is not built"* || "$err" == *"experimental Android WebView"* ]]; then
  echo "EXP_WEBVIEW=1 from environment leaked into launcher: rc=$rc err=$err" >&2
  exit 1
fi
#    b) Enabling via --jvm without --no-network must be refused with exit 2.
set +e
err="$(./apksim --headless --jvm -Dapksim.experimental.androidWebView.path=/nonexistent /dev/null 2>&1)"
rc=$?
set -e
if [[ "$rc" -ne 2 || "$err" != *"requires --no-network"* ]]; then
  echo "expected exit 2 mentioning 'requires --no-network', got rc=$rc err=$err" >&2
  exit 1
fi
#    c) Enabling with --no-sandbox, APKSIM_NOCACHE, or APKSIM_SANDBOXED must be refused with exit 2.
for mode in no-sandbox nocache sandboxed; do
  set +e
  case "$mode" in
    no-sandbox) err="$(./apksim --headless --no-network --no-sandbox --jvm -Dapksim.experimental.androidWebView.path=/nonexistent /dev/null 2>&1)"; rc=$? ;;
    nocache) err="$(APKSIM_NOCACHE=1 ./apksim --headless --no-network --jvm -Dapksim.experimental.androidWebView.path=/nonexistent /dev/null 2>&1)"; rc=$? ;;
    sandboxed) err="$(APKSIM_SANDBOXED=1 ./apksim --headless --no-network --jvm -Dapksim.experimental.androidWebView.path=/nonexistent /dev/null 2>&1)"; rc=$? ;;
  esac
  set -e
  if [[ "$rc" -ne 2 || "$err" != *"requires the sandbox"* ]]; then
    echo "$mode: expected exit 2 mentioning 'requires the sandbox', got rc=$rc err=$err" >&2
    exit 1
  fi
done
#    d) Enabling with --engine art must be refused with exit 2.
set +e
err="$(./apksim --headless --no-network --engine art --jvm -Dapksim.experimental.androidWebView.path=/nonexistent /dev/null 2>&1)"
rc=$?
set -e
if [[ "$rc" -ne 2 || "$err" != *"default engine only"* ]]; then
  echo "expected exit 2 mentioning 'default engine only', got rc=$rc err=$err" >&2
  exit 1
fi
#    e) Enabling on non-macOS (Linux has no launcher network sandbox) must be refused with exit 2.
if [[ "$os" != Darwin ]]; then
  set +e
  err="$(./apksim --headless --no-network --jvm -Dapksim.experimental.androidWebView.path=/nonexistent /dev/null 2>&1)"
  rc=$?
  set -e
  if [[ "$rc" -ne 2 || "$err" != *"requires macOS"* ]]; then
    echo "expected exit 2 mentioning 'requires macOS' on $os, got rc=$rc err=$err" >&2
    exit 1
  fi
fi

echo "check-experimental-webview: ok"
