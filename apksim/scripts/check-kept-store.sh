#!/bin/bash
# Kept data read failures and retention, in a private folder with no server or APK. Needs scripts/build.sh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
"$JDK/bin/javac" -cp "$ROOT/work/apksim.jar" -d "$TMP" "$ROOT/scripts/KeptStoreCheck.java"
"$JDK/bin/java" -cp "$TMP:$ROOT/work/apksim.jar" dev.apksim.serve.KeptStoreCheck "$TMP"
