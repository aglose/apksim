#!/bin/bash
# Rebuilds guest-app.apk, guest-watch.apk and guest-reader.apk, and guest-service.jar, guest-client.jar, guest-vendor.jar and guest-listener.jar: plugins whose JAR has their classes twice, as .class files for the default engine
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
plugin() {  # FOLDER ID CLASS [LINE]
  local classes="$OUT/$1"
  javac --release 17 -nowarn -cp "$ANDROID_JAR:$OUT/api" -d "$classes" $(find "$HERE/$1" -name '*.java')
  java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 36 --lib "$ANDROID_JAR" --classpath "$OUT/api" \
    --output "$classes" $(find "$classes" -name '*.class')
  mkdir "$classes/META-INF"
  if [[ "$1" == service ]]; then
    mkdir "$classes/META-INF/services"
    echo example.guest.PluginVoice > "$classes/META-INF/services/example.library.Voice"
  fi
  printf '%s\n' api=1 "id=$2" "class=$3" art=dex ${4:+"$4"} > "$classes/META-INF/apksim-plugin.properties"
  jar --create --date=2026-01-01T00:00:00Z --file "$HERE/guest-$1.jar" -C "$classes" .
}
plugin service guest.service example.guest.Service
plugin client guest.client check.GuestClient
plugin vendor guest.vendor check.Vendor shares=example.vendor.wear
plugin listener guest.listener check.Listener 'calls=android.provider.Settings$Secure.getString, android.app.ApplicationPackageManager.getInstalledPackages,android.content.pm.PackageManager.getInstalledPackages,android.app.ContextImpl.sendBroadcast,android.app.ApplicationPackageManager.getSystemAvailableFeatures,android.content.ClipboardManager.getPrimaryClip,android.view.View.performHapticFeedback'
# The app, unsigned as the other fixtures are.
mkdir -p "$OUT/app" "$OUT/apk/META-INF/services"
javac --release 17 -nowarn -cp "$ANDROID_JAR" -d "$OUT/app" $(find "$HERE/app" -name '*.java')
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 28 --lib "$ANDROID_JAR" --output "$OUT/apk" $(find "$OUT/app" -name '*.class')
echo example.app.AppVoice > "$OUT/apk/META-INF/services/example.library.Voice"
"$BT/aapt2" link -o "$HERE/guest-app.apk" -I "$ANDROID_JAR" --manifest "$HERE/app/AndroidManifest.xml"
find "$OUT/apk" -exec touch -d 2026-01-01T00:00:00Z {} +
(cd "$OUT/apk" && zip -q -X -r "$HERE/guest-app.apk" classes.dex META-INF)
# A watch app, whose DEX names a class that only guest-vendor.jar has.
mkdir -p "$OUT/watch" "$OUT/watch-apk"
javac --release 17 -nowarn -cp "$ANDROID_JAR:$OUT/vendor" -d "$OUT/watch" $(find "$HERE/watch" -name '*.java')
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 30 --lib "$ANDROID_JAR" --classpath "$OUT/vendor" --output "$OUT/watch-apk" \
  $(find "$OUT/watch" -name '*.class')
"$BT/aapt2" link -o "$HERE/guest-watch.apk" -I "$ANDROID_JAR" --manifest "$HERE/watch/AndroidManifest.xml"
find "$OUT/watch-apk" -exec touch -d 2026-01-01T00:00:00Z {} +
(cd "$OUT/watch-apk" && zip -q -X "$HERE/guest-watch.apk" classes.dex)
# An app that calls what guest-listener.jar listens for.
mkdir -p "$OUT/reader" "$OUT/reader-apk"
javac --release 17 -nowarn -cp "$ANDROID_JAR" -d "$OUT/reader" $(find "$HERE/reader" -name '*.java')
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 30 --lib "$ANDROID_JAR" --output "$OUT/reader-apk" $(find "$OUT/reader" -name '*.class')
"$BT/aapt2" link -o "$HERE/guest-reader.apk" -I "$ANDROID_JAR" --manifest "$HERE/reader/AndroidManifest.xml"
find "$OUT/reader-apk" -exec touch -d 2026-01-01T00:00:00Z {} +
(cd "$OUT/reader-apk" && zip -q -X "$HERE/guest-reader.apk" classes.dex)
