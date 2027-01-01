#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
source scripts/jdk.sh
src=experimental/android-webview
out=work/experimental/android-webview
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
bt="${BUILD_TOOLS:-$sdk/build-tools/37.0.0}"
platform="${ANDROID_JAR:-$sdk/platforms/android-36/android.jar}"
mkdir -p "$out"
if [[ "$(uname -s)" != Darwin ]]; then
  echo "experimental/android-webview/build.sh requires macOS" >&2
  exit 2
fi
tmp="$(mktemp -d "$out/build.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
clang -O2 -Wall -Wextra -Werror -dynamiclib -I"$JDK/include" -I"$JDK/include/darwin" \
  -o "$tmp/librights.dylib" "$src/native/rights.c"
if nm -u "$tmp/librights.dylib" | grep -q setlocale; then
  echo "librights.dylib must not import setlocale" >&2
  exit 1
fi
ndk="${ANDROID_NDK_HOME:-}"
if [[ -z "$ndk" && -d "$sdk/ndk" ]]; then
  ndk="$(ls -1d "$sdk"/ndk/* 2>/dev/null | sort -V | tail -n 1 || true)"
fi
ndk_clang=""
if [[ -n "$ndk" ]]; then
  for candidate in "$ndk"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android29-clang \
                   "$ndk"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android*-clang; do
    if [[ -x "$candidate" ]]; then
      ndk_clang="$candidate"
      break
    fi
  done
fi
if [[ -z "$ndk_clang" ]]; then
  echo "No Android NDK aarch64 clang found under ${ndk:-$sdk/ndk} (set ANDROID_NDK_HOME)" >&2
  exit 2
fi
"$ndk_clang" -O2 -Wall -Wextra -Werror -shared -fPIC \
  -Wl,-soname,libwebviewchromium_plat_support.so \
  -o "$tmp/libwebviewchromium_plat_support.so" "$src/native/plat_support.c"
chmod 444 "$tmp/libwebviewchromium_plat_support.so"
mkdir -p "$tmp/classes"
"$JDK/bin/javac" --release 22 -proc:none -cp 'work/apksim.jar:work/runtime/lib/*' -d "$tmp/classes" "$src"/src/main/java/dev/apksim/*.java
mkdir -p "$tmp/tests"
"$JDK/bin/javac" --release 22 -proc:none -cp "work/apksim.jar:$tmp/classes:work/runtime/android-all-flat.jar:work/runtime/lib/*" -d "$tmp/tests" "$src"/tests/dev/apksim/*.java
"$JDK/bin/java" -cp "$tmp/tests:work/apksim.jar:$tmp/classes:work/runtime/android-all-flat.jar:work/runtime/lib/*" dev.apksim.BridgeCheck
"$JDK/bin/java" \
  --add-opens=java.base/java.io=ALL-UNNAMED \
  --add-opens=java.base/sun.nio.ch=ALL-UNNAMED \
  --enable-native-access=ALL-UNNAMED \
  -cp "$tmp/tests:work/apksim.jar:$tmp/classes:work/runtime/android-all-flat.jar:work/runtime/lib/*" \
  dev.apksim.RightsCheck "$tmp/librights.dylib"
"$JDK/bin/java" \
  --enable-native-access=ALL-UNNAMED \
  -cp "$tmp/tests:work/apksim.jar:$tmp/classes:work/runtime/android-all-flat.jar:work/runtime/lib/*" \
  dev.apksim.RemoteBindersCheck "$tmp/librights.dylib"
for part in helper fixture renderer; do
  mkdir -p "$tmp/$part"
  "$JDK/bin/javac" --release 11 -proc:none -cp "$platform" -d "$tmp/$part" "$src/$part"/*.java
  "$JDK/bin/jar" cf "$tmp/$part.jar" -C "$tmp/$part" .
  "$JDK/bin/java" -cp "$bt/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$platform" --output "$tmp/$part" "$tmp/$part.jar"
  if [[ "$part" != helper ]]; then
    "$bt/aapt2" link -o "$tmp/$part.apk" -I "$platform" --manifest "$src/$part/AndroidManifest.xml"
    (cd "$tmp/$part" && zip -q -X "../$part.apk" classes.dex)
  fi
done
rm -rf "$out/classes"
mkdir -p "$out/classes/dev/apksim"
cp "$tmp"/classes/dev/apksim/*.class "$out/classes/dev/apksim/"
chmod 444 "$tmp/helper/classes.dex"
mv -f "$tmp/librights.dylib" "$tmp/libwebviewchromium_plat_support.so" \
  "$tmp/helper/classes.dex" "$tmp/fixture.apk" "$tmp/renderer.apk" "$out/"
"$src/framework.sh"
