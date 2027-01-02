#!/bin/bash
# Build a separate flattened framework JAR for the offline Android WebView experiment, scanning the
# experiment's shadows ahead of work/apksim.jar (plus any optional extra adapter class directories).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
source scripts/jdk.sh
out=work/experimental/android-webview
[[ -d "$out/classes/dev/apksim" ]] || { echo "Run experimental/android-webview/build.sh first." >&2; exit 2; }
tmp="$(mktemp -d "$out/scan.XXXXXX")"
trap 'rm -rf "$tmp"' EXIT
scan=()
for dir in "$out/classes" "$@"; do
  [[ -d "$dir/dev/apksim" ]] || { echo "Missing adapter classes in $dir" >&2; exit 2; }
  jar="$tmp/${#scan[@]}.jar"
  "$JDK/bin/jar" cf "$jar" -C "$dir" dev/apksim
  scan+=("$jar")
done
framework=(work/runtime/lib/android-all-instrumented-*.jar)
[[ ${#framework[@]} == 1 && -f "${framework[0]}" ]] || { echo "Expected one android-all framework" >&2; exit 2; }
"$JDK/bin/java" -XX:+UseSerialGC -Xmx2g -XX:TieredStopAtLevel=1 \
  -cp 'work/apksim.jar:work/runtime/lib/*' dev.apksim.FrameworkFlattener \
  "${framework[0]}" "$out/android-all-flat.jar.new" "${scan[@]}" work/apksim.jar work/runtime/lib
mv -f "$out/android-all-flat.jar.new" "$out/android-all-flat.jar"
