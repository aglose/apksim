#!/bin/bash
# Rebuilds manifest-fixture.apk from src/ and AndroidManifest.xml (D8, aapt2; unsigned: apksim does not check). The APK
# is committed so scripts/manifest-fixture-check.sh needs no Android SDK. So are its variant and its test APK, which is
# compiled against the runtime's JUnit (work/lib: scripts/setup.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
ANDROID_JAR="$SDK/platforms/android-36/android.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
ROOT="$(cd "$HERE/../.." && pwd)"
javac --release 11 -nowarn -cp "$ANDROID_JAR" -d "$OUT/classes" $(find "$HERE/src" -name "*.java")
(cd "$OUT/classes" && jar cf "$OUT/in.jar" .)
mkdir -p "$OUT/dex"
java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 26 --lib "$ANDROID_JAR" --output "$OUT/dex" "$OUT/in.jar"
# The resources (res/): a bool whose value depends on the API level (values-v34).
"$BT/aapt2" compile --dir "$HERE/res" -o "$OUT/res.zip"
package() {  # MANIFEST APK
  "$BT/aapt2" link -o "$OUT/base.apk" -I "$ANDROID_JAR" --manifest "$1" "$OUT/res.zip"
  (cd "$OUT/dex" && zip -q -X "$OUT/base.apk" classes.dex)
  cp "$OUT/base.apk" "$HERE/$2"
  echo "wrote $2, build-tools $(basename "$BT")"
}
package "$HERE/AndroidManifest.xml" manifest-fixture.apk
# The same app with a process of its own name, and components that name none.
sed 's/<application /<application android:process=":app" /' "$HERE/AndroidManifest.xml" > "$OUT/AndroidManifest.xml"
grep -q 'android:process=":app"' "$OUT/AndroidManifest.xml"
package "$OUT/AndroidManifest.xml" manifest-fixture-process.apk
# The same app without the application's enableOnBackInvokedCallback: the default for targetSdk 36 and up (on).
sed '/<application /,/enableOnBackInvokedCallback="false">/ s/ *android:enableOnBackInvokedCallback="false"//' "$HERE/AndroidManifest.xml" > "$OUT/AndroidManifest.xml"
[[ "$(grep -c 'enableOnBackInvokedCallback="false"' "$OUT/AndroidManifest.xml")" == 1 ]]  # the activity-alias keeps its own
package "$OUT/AndroidManifest.xml" manifest-fixture-default-back.apk
# The same app for a television too: its launcher's activity is the alias, below which a phone's is LowLauncher.
sed '/<activity-alias /,/<\/activity-alias>/ s/category.LAUNCHER/category.LEANBACK_LAUNCHER/' "$HERE/AndroidManifest.xml" > "$OUT/AndroidManifest.xml"
grep -q LEANBACK_LAUNCHER "$OUT/AndroidManifest.xml"
package "$OUT/AndroidManifest.xml" manifest-fixture-tv.apk
# One activity for both, as most apps for phones and televisions have.
sed '/<activity-alias /,/<\/activity-alias>/ s/.*category.LAUNCHER.*/&<category android:name="android.intent.category.LEANBACK_LAUNCHER" \/>/' "$HERE/AndroidManifest.xml" > "$OUT/AndroidManifest.xml"
grep -q 'LAUNCHER.*LEANBACK_LAUNCHER' "$OUT/AndroidManifest.xml"
package "$OUT/AndroidManifest.xml" manifest-fixture-phone-tv.apk
# The test APKs: their own classes only.
tests() {  # SOURCES APK [MANIFEST]
  rm -rf "$OUT/testclasses" "$OUT/dex/classes.dex"
  javac --release 11 -nowarn -cp "$ANDROID_JAR:$OUT/classes:$ROOT/work/lib/junit-4.13.2.jar:$ROOT/work/lib/monitor-1.8.0.jar" \
    -d "$OUT/testclasses" $(find "$HERE/$1" -name "*.java")
  (cd "$OUT/testclasses" && jar cf "$OUT/test.jar" .)
  java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8 --release --min-api 28 --lib "$ANDROID_JAR" --classpath "$OUT/in.jar" \
    --output "$OUT/dex" "$OUT/test.jar"
  package "${3:-$HERE/test/AndroidManifest.xml}" "$2"
}
tests test/src manifest-fixture-test.apk
tests test-commands manifest-fixture-commands-test.apk  # for scripts/service-plugin-check.sh
# One that tests itself, as a library's test APK does.
sed 's/targetPackage="[^"]*"/targetPackage="dev.apksim.manifestfixture.test"/' "$HERE/test/AndroidManifest.xml" > "$OUT/AndroidManifest.xml"
tests test-self manifest-fixture-self-test.apk "$OUT/AndroidManifest.xml"
