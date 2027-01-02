#!/bin/bash
# Compiles the runtime into work/apksim.jar.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
# The runtime's class path: work/lib's jars with the runtime's own third-party libraries relocated (Guava answers as
# apksim.relocated.com.google.common), so an app's copy of one is the one its code gets. Per checkout (work/runtime),
# rebuilt only when work/lib or the script changes. docs/internals/translator-and-caches.md "The runtime's libraries".
"$JDK/bin/java" -XX:+UseSerialGC -XX:TieredStopAtLevel=1 -cp "$(ls "$ROOT"/work/lib/asm*.jar | tr '\n' ':')" \
  "$ROOT/scripts/relocate-libs.java" "$ROOT/work/lib" "$ROOT/work/runtime/lib" "$ROOT/scripts/relocate-libs.java"
CP="$(ls "$ROOT"/work/runtime/lib/*.jar | tr '\n' ':')"
rm -rf "$ROOT/work/classes"
mkdir -p "$ROOT/work/classes"
# Signatures of libraries that APKs bring (libwebrtc), compiled against but not packaged.
rm -rf "$ROOT/work/stubs"
mkdir -p "$ROOT/work/stubs"
"$JDK/bin/javac" -nowarn -Xlint:none --release 22 -cp "$CP" -d "$ROOT/work/stubs" $(find "$ROOT/runtime/stubs" -name "*.java")
find "$ROOT/runtime/src/main/java" -name "*.java" | sed "s/.*/\"&\"/" > "$ROOT/work/sources.txt"
"$JDK/bin/javac" -nowarn -Xlint:none --release 22 -cp "$CP:$ROOT/work/stubs" -d "$ROOT/work/classes" @"$ROOT/work/sources.txt"
cp -R "$ROOT/runtime/src/main/resources/." "$ROOT/work/classes/"
# Write beside it and rename, so instances already running keep reading the jar they started with.
"$JDK/bin/jar" cf0 "$ROOT/work/apksim.jar.new" -C "$ROOT/work/classes" .
mv -f "$ROOT/work/apksim.jar.new" "$ROOT/work/apksim.jar"
# The standalone compile-time API contains no runtime implementation or Android classes.
"$JDK/bin/jar" cf "$ROOT/work/plugin-api.jar.new" -C "$ROOT/work/classes" dev/apksim/plugin
mv -f "$ROOT/work/plugin-api.jar.new" "$ROOT/work/plugin-api.jar"
# Optional experimental pilot jars, kept outside work/apksim.jar and added to -cp only when opted in.
if [[ -d "$ROOT/experimental" ]]; then
  mkdir -p "$ROOT/work/experimental"
  for dir in "$ROOT/experimental"/*; do
    [[ -d "$dir/src/main/java" ]] || continue
    name="$(basename "$dir")"
    rm -rf "$ROOT/work/exp-classes-$name"
    mkdir -p "$ROOT/work/exp-classes-$name"
    "$JDK/bin/javac" -nowarn -Xlint:none --release 22 -cp "$ROOT/work/apksim.jar:$CP" \
      -d "$ROOT/work/exp-classes-$name" $(find "$dir/src/main/java" -name "*.java")
    "$JDK/bin/jar" cf0 "$ROOT/work/experimental/$name.jar.new" -C "$ROOT/work/exp-classes-$name" .
    mv -f "$ROOT/work/experimental/$name.jar.new" "$ROOT/work/experimental/$name.jar"
  done
fi
if [[ -d "$ROOT/experimental/portable" ]]; then
  APKSIM_JDK="$JDK" "$ROOT/scripts/build-portable-pilots.sh" work/plugin-api.jar
fi
# Offline framework-jar trampoline flattener (B2): builds work/runtime/android-all-flat.jar when shadows or the jar change.
ALL_JAR="$(ls "$ROOT"/work/runtime/lib/android-all-instrumented-*.jar 2>/dev/null | sort -V | tail -1 || true)"
if [[ -n "$ALL_JAR" && "${APKSIM_SKIP_FLATTEN:-0}" != 1 ]]; then
  mkdir -p "$ROOT/work/runtime"
  "$JDK/bin/java" -XX:+UseSerialGC -Xmx2g -XX:TieredStopAtLevel=1 \
    -cp "$ROOT/work/apksim.jar:$CP" dev.apksim.FrameworkFlattener \
    "$ALL_JAR" "$ROOT/work/runtime/android-all-flat.jar" "$ROOT/work/apksim.jar" "$ROOT/work/runtime/lib"
  # MimeMap reads these as class resources from the flat jar (issue 599): dropping them breaks MimeTypeMap.
  for f in android debian vendor; do
    unzip -Z1 "$ROOT/work/runtime/android-all-flat.jar" "res/$f.mime.types" >/dev/null \
      || { echo "build.sh: res/$f.mime.types missing from android-all-flat.jar" >&2; exit 1; }
  done
fi
# The launcher runs the JDK it was built with (it reads this with a builtin: no fork per launch).
# A JDK inside this folder (setup's work/jdk-24) is recorded relative to it, so moving the folder keeps it.
if [[ "$(uname -s)" == Darwin ]]; then printf '%s\n' "${JDK#"$ROOT/"}" > "$ROOT/work/jdk.path"; fi
