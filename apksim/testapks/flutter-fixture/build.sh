#!/bin/bash
# Builds the Flutter fixture with a pinned Flutter SDK into work/flutter-fixture/ (17 to 92 MB an
# APK, so none is committed).
#   testapks/flutter-fixture/build.sh [release|debug|all]
#   FLUTTER_SDK_ROOT=DIR uses the SDK in DIR/VERSION (worktrees can share one).
#     release  flutter-fixture-arm64-v8a-release.apk and flutter-fixture-x86_64-release.apk (AOT)
#     debug    flutter-fixture-arm64-v8a-debug.apk (kernel and the Dart JIT)
# The SDK is Google's archive, checked against the SHA-256 below and unpacked under FLUTTER_SDK_ROOT (default
# work/flutter-sdk). Flutter's settings, pub's and Gradle's caches stay in that folder too: HOME is moved there for the
# build, so nothing is written to the user's. Analytics are off. Needs an Android SDK with platform 36, build tools and an
# NDK (to strip the libraries), and a JDK 17 or newer (JAVA_HOME); it installs none of them. No CMake: Flutter's Gradle
# plugin asks for one only where the project's NDK is not installed, and FIXTURE_NDK names one that is.
# Runs on Apple Silicon Macs and x86_64 Linux (CI: scripts/ci-flutter-apk.sh). Exit 75 when the SDK could not be fetched,
# which another try may do; 1 for anything else.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WHAT="${1:-all}"
case "$WHAT" in release|debug|all) ;; *) echo "usage: build.sh [release|debug|all]" >&2; exit 2 ;; esac

VERSION=3.50.4
REVISION=fd84ba6db81a704a5cc59ea539c3ecc244c930b3
case "$(uname -s)-$(uname -m)" in
  Darwin-arm64) ARCHIVE="stable/macos/flutter_macos_arm64_$VERSION-stable.zip"
                SHA=1a2b7f8d79929ac65234d9e779f88be6f7ef94b1244abd694637c371ed72f8ed ;;
  Linux-x86_64) ARCHIVE="stable/linux/flutter_linux_$VERSION-stable.tar.xz"
                SHA=42e2c5ae1fb14b1653570b17d5f7b30d11cc3fb412d03e695ef8150bb8abf468 ;;
  *) echo "build.sh: no pinned Flutter SDK for $(uname -s) $(uname -m)" >&2; exit 1 ;;
esac

SDKS="${FLUTTER_SDK_ROOT:-$ROOT/work/flutter-sdk}"
mkdir -p "$SDKS"
SDKS="$(cd "$SDKS" && pwd)"
sha256() { if command -v shasum >/dev/null; then shasum -a 256 "$@"; else sha256sum "$@"; fi; }
export ANDROID_HOME="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
[ -d "$ANDROID_HOME/platforms/android-36" ] || { echo "build.sh: no platform 36 in $ANDROID_HOME (set ANDROID_HOME)" >&2; exit 1; }
FIXTURE_NDK="${FIXTURE_NDK:-$( (ls "$ANDROID_HOME/ndk" 2>/dev/null || true) | sort -V | tail -1)}"
[ -f "$ANDROID_HOME/ndk/$FIXTURE_NDK/source.properties" ] \
  || { echo "build.sh: no Android NDK${FIXTURE_NDK:+ $FIXTURE_NDK} under $ANDROID_HOME/ndk" >&2; exit 1; }
[ -n "$(ls "$ANDROID_HOME/build-tools" 2>/dev/null)" ] || { echo "build.sh: no build tools in $ANDROID_HOME" >&2; exit 1; }
export FIXTURE_NDK
if [ -z "${JAVA_HOME:-}" ]; then
  JAVA_HOME="$(/usr/libexec/java_home -v 17+ 2>/dev/null)" || { echo "build.sh: set JAVA_HOME to a JDK 17 or newer" >&2; exit 1; }
fi
export JAVA_HOME

FLUTTER="$SDKS/$VERSION/flutter"
if [ ! -x "$FLUTTER/bin/flutter" ]; then
  TMP="$(mktemp -d "$SDKS/download.XXXXXX")"
  trap 'rm -rf "$TMP"' EXIT
  echo "downloading Flutter $VERSION"
  rc=0
  said="$(curl -fsSL --retry 3 --connect-timeout 30 --speed-limit 50000 --speed-time 60 -w '%{http_code}' -o "$TMP/sdk" \
    "https://storage.googleapis.com/flutter_infra_release/releases/$ARCHIVE")" || rc=$?
  if [ "$rc" != 0 ]; then
    echo "build.sh: $ARCHIVE could not be fetched (curl's exit $rc, HTTP $said)" >&2
    case "$rc-$said" in 22-408|22-429|22-5??) exit 75 ;; 22-*|23-*) exit 1 ;; *) exit 75 ;; esac  # 23: the disk
  fi
  echo "$SHA  $TMP/sdk" | sha256 -c - >/dev/null || { echo "build.sh: checksum mismatch for $ARCHIVE" >&2; exit 1; }
  mkdir "$TMP/$VERSION"
  case "$ARCHIVE" in *.zip) unzip -q "$TMP/sdk" -d "$TMP/$VERSION" ;; *) tar -xJf "$TMP/sdk" -C "$TMP/$VERSION" ;; esac
  [ -d "$SDKS/$VERSION" ] || mv "$TMP/$VERSION" "$SDKS/$VERSION"  # another build may have been first
  rm -rf "$TMP"  # 1.5 GB the build may need
fi

export HOME="$SDKS/home" XDG_CONFIG_HOME="$SDKS/home/.config" PUB_CACHE="$SDKS/pub-cache" GRADLE_USER_HOME="$SDKS/gradle-home" ANDROID_USER_HOME="$SDKS/home/.android"
export FLUTTER_SUPPRESS_ANALYTICS=true DART_SUPPRESS_ANALYTICS=true CI=true
mkdir -p "$HOME" "$ANDROID_USER_HOME"
flutter() { "$FLUTTER/bin/flutter" --suppress-analytics "$@"; }
flutter config --no-analytics --jdk-dir "$JAVA_HOME" >/dev/null
GOT="$(sed -n 's/.*"frameworkRevision": *"\([0-9a-f]*\)".*/\1/p' <(flutter --version --machine))"
[ "$GOT" = "$REVISION" ] || { echo "build.sh: $FLUTTER is revision $GOT, not $REVISION ($VERSION)" >&2; exit 1; }

OUT="$ROOT/work/flutter-fixture"
APKS="$HERE/build/app/outputs/flutter-apk"
mkdir -p "$OUT"
cd "$HERE"
flutter pub get --enforce-lockfile >/dev/null
if [ "$WHAT" != debug ]; then
  flutter build apk --release --no-pub --split-per-abi --target-platform android-arm64,android-x64
  cp "$APKS/app-arm64-v8a-release.apk" "$OUT/flutter-fixture-arm64-v8a-release.apk"
  cp "$APKS/app-x86_64-release.apk" "$OUT/flutter-fixture-x86_64-release.apk"
fi
if [ "$WHAT" != release ]; then
  flutter build apk --debug --no-pub --split-per-abi --target-platform android-arm64
  cp "$APKS/app-arm64-v8a-debug.apk" "$OUT/flutter-fixture-arm64-v8a-debug.apk"
fi
(cd "$OUT" && ls -l ./*.apk && sha256 ./*.apk)
