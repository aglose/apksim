#!/bin/bash
# Gathers the test app project's APKs in DIR as docker-build.sh --classes takes them (NAME.apk, NAME-androidTest.apk), for
# their classes to be translated ahead for CI's checks. Not the minified app: its first launch is a check of its own.
#   scripts/ci-class-apks.sh DIR
set -euo pipefail
cd "$(dirname "$0")/../testapks/composeapp"
mkdir -p "$1"
cp app/build/outputs/apk/debug/app-debug.apk "$1/app.apk"
cp app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk "$1/app-androidTest.apk"
for m in peer probe uiserver webrtc; do cp "$m/build/outputs/apk/debug/$m-debug.apk" "$1/$m.apk"; done
