#!/bin/bash
# Rebuild the unsigned fixture with Android SDK 36, a JDK and the NDK.
# On Linux, ZIG=/path/to/zig (0.13) and JAVA_HOME can replace the NDK for these freestanding libraries.
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
bt="${BUILD_TOOLS:-$(ls -d "$sdk"/build-tools/* | sort -V | tail -1)}"
platform="${ANDROID_JAR:-$sdk/platforms/android-36/android.jar}"
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
lib="$out/lib/arm64-v8a"
mkdir -p "$lib" "$out/classes"
if [[ -n ${ZIG:-} ]]; then
  # jni.h includes stdio.h but uses no stdio declarations. Keep host system headers out.
  touch "$out/stdio.h"
  cc=("$ZIG" cc -target aarch64-linux-android -I"$out" -I"$JAVA_HOME/include" -I"$JAVA_HOME/include/linux")
else
  ndk="${ANDROID_NDK_HOME:-$(ls -d "$sdk"/ndk/* | sort -V | tail -1)}"
  cc=("$ndk"/toolchains/llvm/prebuilt/*/bin/aarch64-linux-android26-clang)
fi
cc+=(-Oz -ffreestanding -fPIC -shared -nostdlib -fno-stack-protector -Wl,-z,max-page-size=16384 -Wl,-z,defs -s)
"${cc[@]}" -Wl,-soname,liboffset.so offset.c -o "$lib/liboffset.so"
"${cc[@]}" -Wl,-soname,libsensor.so sensor.c -L"$lib" -loffset -o "$lib/libsensor.so"
javac --release 11 -nowarn -cp "$platform" -d "$out/classes" Main.java
jar cf "$out/app.jar" -C "$out/classes" .
java -cp "${D8_JAR:-$bt/lib/d8.jar}" com.android.tools.r8.D8 --release --min-api 26 --lib "$platform" --output "$out" "$out/app.jar"
"$bt/aapt2" link -o "$out/arm64-fixture.apk" -I "$platform" --manifest AndroidManifest.xml
(
  cd "$out"
  export TZ=UTC
  touch -t 198001010000 classes.dex lib/arm64-v8a/*.so
  zip -q -X arm64-fixture.apk classes.dex lib/arm64-v8a/*.so
)
cp "$out/arm64-fixture.apk" .
