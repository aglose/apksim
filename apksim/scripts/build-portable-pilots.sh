#!/bin/bash
# Compile the same opt-in plugins for either runtime. No Android SDK or Play services dependencies.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/art-jdk.sh
find_art_jdk "$PWD"
api="${1:-work/art-plugin-api.jar}"
tmp="$(mktemp -d work/pilots.XXXXXXXX)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p work/experimental "$tmp/classes"
"${ART_JDK:+$ART_JDK/bin/}javac" -J-XX:TieredStopAtLevel=1 --release 17 -cp "$api" -d "$tmp/classes" experimental/portable/*.java runtime/src/main/java/dev/apksim/wear/Proto.java
for pilot in Fused Wearable CloudMessaging Measure; do
  root="$tmp/$pilot"
  mkdir -p "$root/META-INF"
  if [[ "$pilot" == Measure ]]; then
    pkg=dev.apksim.wear
    cp -R "$tmp/classes/dev" "$root/"
  else
    pkg=pilot
    mkdir "$root/pilot"
    cp "$tmp/classes/pilot/PlayServices"*.class "$tmp/classes/pilot/$pilot"*.class "$root/pilot/"
  fi
  id="portable-$(echo "$pilot" | tr A-Z a-z)"
  printf 'api=1\nid=%s\nclass=%s.%s\n' "$id" "$pkg" "$pilot" > "$root/META-INF/apksim-plugin.properties"
  "${ART_JDK:+$ART_JDK/bin/}jar" cf "$tmp/$id.jar" -C "$root" .
  mv "$tmp/$id.jar" "work/experimental/$id.jar"
done
