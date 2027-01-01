#!/bin/bash
# Build one unsigned probe offline. No Gradle, signing material or device needed.
set -euo pipefail
[[ $# == 1 ]] || { echo "usage: bash build.sh NEW.apk" >&2; exit 2; }
dest="$1"
[[ "$dest" == /* ]] || dest="$PWD/$dest"
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
bt="$sdk/build-tools/34.0.0"
android="$sdk/platforms/android-34/android.jar"
out="$(mktemp -d "${TMPDIR:-/tmp}/notification-probe.XXXXXXXX")"
trap 'rm -rf "$out"' EXIT
mkdir "$out/dex"
javac -J-Xmx128m --release 11 -cp "$android" -d "$out" MainActivity.java
java -Xmx192m -XX:ActiveProcessorCount=2 -cp "$bt/lib/d8.jar" com.android.tools.r8.D8 \
  --release --min-api 26 --lib "$android" --output "$out/dex" "$out"/dev/apksim/notificationprobe/*.class
"$bt/aapt2" link -o "$out/probe.apk" -I "$android" --manifest AndroidManifest.xml
# Keep the DEX entry's timestamp stable across rebuilds.
(cd "$out/dex" && TZ=UTC touch -t 200001010000 classes.dex && TZ=UTC zip -q -X ../probe.apk classes.dex)
# Refuse an existing destination, including a symlink.
python3 - "$out/probe.apk" "$dest" <<'END'
import shutil, sys
with open(sys.argv[1], "rb") as source, open(sys.argv[2], "xb") as dest:
    shutil.copyfileobj(source, dest)
END
shasum -a 256 "$dest"
