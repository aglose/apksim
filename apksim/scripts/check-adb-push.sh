#!/bin/bash
# In-memory sync streams on the built runtime, with /data/local/tmp inside a fresh directory.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
CP="$ROOT/work/apksim.jar:$ROOT/work/runtime/lib/*"
# Let the real MediaStoreProvider.markPushed run without starting the Android framework.
echo 'package android.provider; public class MediaStore { public static final String AUTHORITY = "media"; }' > "$OUT/MediaStore.java"
"$JDK/bin/javac" -cp "$CP" -d "$OUT" "$OUT/MediaStore.java" "$ROOT/scripts/AdbPushCheck.java"
"$JDK/bin/java" -Djava.io.tmpdir="$OUT" -Duser.home="$OUT" -cp "$OUT:$CP" dev.apksim.AdbPushCheck
