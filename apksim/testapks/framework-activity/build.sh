#!/bin/bash
# No DEX. The framework Activity displays the theme's window background.
set -euo pipefail
cd "$(dirname "$0")"
sdk="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
aapt="$sdk/build-tools/36.0.0/aapt2"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
"$aapt" compile --dir res -o "$out/res.zip"
"$aapt" link -o framework-activity.apk -I "$sdk/platforms/android-36/android.jar" --manifest AndroidManifest.xml "$out/res.zip"
