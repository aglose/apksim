#!/bin/bash
# Rebuilds guest-app.apk, and guest-service.jar and guest-client.jar: plugins whose JAR has their classes twice, as .class files for the default engine
# and as classes.dex for --engine art (art=dex). They are committed so that scripts/art_plugin_check.py needs no Android SDK.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
javac --release 17 -nowarn -cp "$ANDROID_JAR" -d "$OUT/api" $(find "$ROOT/runtime/src/main/java/dev/apksim/plugin" -name '*.java')
plugin() {  # FOLDER ID CLASS
  local classes="$OUT/$1"
  javac --release 17 -nowarn -cp "$ANDROID_JAR:$OUT/api" -d "$classes" $(find "$HERE/$1" -name '*.java')
  java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 36 --lib "$ANDROID_JAR" --classpath "$OUT/api" \
    --output "$classes" $(find "$classes" -name '*.class')
  mkdir "$classes/META-INF"
  if [[ "$1" == service ]]; then
    mkdir "$classes/META-INF/services"
    echo example.guest.PluginVoice > "$classes/META-INF/services/example.library.Voice"
  fi
  printf '%s\n' api=1 "id=$2" "class=$3" art=dex > "$classes/META-INF/apksim-plugin.properties"
  jar --create --date=2026-01-01T00:00:00Z --file "$HERE/guest-$1.jar" -C "$classes" .
}
plugin service guest.service example.guest.Service
plugin client guest.client check.GuestClient
# The app, unsigned as the other fixtures are.
mkdir -p "$OUT/app" "$OUT/apk/META-INF/services"
javac --release 17 -nowarn -cp "$ANDROID_JAR" -d "$OUT/app" $(find "$HERE/app" -name '*.java')
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 28 --lib "$ANDROID_JAR" --output "$OUT/apk" $(find "$OUT/app" -name '*.class')
echo example.app.AppVoice > "$OUT/apk/META-INF/services/example.library.Voice"
"$BT/aapt2" link -o "$HERE/guest-app.apk" -I "$ANDROID_JAR" --manifest "$HERE/app/AndroidManifest.xml"
find "$OUT/apk" -exec touch -d 2026-01-01T00:00:00Z {} +
(cd "$OUT/apk" && zip -q -X -r "$HERE/guest-app.apk" classes.dex META-INF)
