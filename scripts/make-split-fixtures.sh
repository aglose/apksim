#!/bin/bash
# Makes the split APKs PackageManagerCallsTest reads as one folder (testapks/composeapp/app/src/androidTest/assets/splits):
# a base, two feature splits with components of their own and a config split, signed with a key made for the occasion and thrown
# away. The files are committed: run this only to change them (needs the Android SDK's build tools and a JDK).
#   scripts/make-split-fixtures.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
export JAVA_HOME="$JDK" PATH="$JDK/bin:$PATH"
SDK="${ANDROID_HOME:?set ANDROID_HOME to the Android SDK}"
TOOLS="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
PLATFORM="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)"
OUT="$ROOT/testapks/composeapp/app/src/androidTest/assets/splits"
T="$(mktemp -d "${TMPDIR:-/tmp}/split-fixtures.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$OUT"
keytool -genkeypair -keystore "$T/key.p12" -storetype PKCS12 -storepass fixture -alias key -dname "CN=apksim split fixture" \
  -validity 36500 -keyalg EC -groupname secp256r1 2>/dev/null

mkdir -p "$T/res/values"
echo '<resources><bool name="on">true</bool><string name="text">of the split</string></resources>' > "$T/res/values/values.xml"
"$TOOLS/aapt2" compile -o "$T" "$T/res/values/values.xml"

apk() {  # NAME MANIFEST_ATTRIBUTES LINK_OPTIONS...: the rest of the manifest comes from stdin
  { echo "<manifest xmlns:android=\"http://schemas.android.com/apk/res/android\" package=\"dev.apksim.splits\" android:versionCode=\"5\" $2>"
    echo '<uses-sdk android:minSdkVersion="26" android:targetSdkVersion="36"/>'
    cat; echo "</manifest>"; } > "$T/AndroidManifest.xml"
  "$TOOLS/aapt2" link -o "$T/linked.apk" --manifest "$T/AndroidManifest.xml" -I "$PLATFORM/android.jar" "${@:3}"
  "$TOOLS/zipalign" -f 4 "$T/linked.apk" "$T/aligned.apk"
  "$TOOLS/apksigner" sign --out "$OUT/$1.apk" --v1-signing-enabled false --v3-signing-enabled false --v4-signing-enabled false \
    --ks "$T/key.p12" --ks-pass pass:fixture "$T/aligned.apk"
}
apk base 'android:versionName="1.5" android:revisionCode="3"' <<'XML'
  <supports-screens android:smallScreens="false"/>
  <application android:label="Splits" android:hasCode="false" android:hardwareAccelerated="false" android:allowTaskReparenting="true"
      android:backupAgent=".Agent" android:fullBackupOnly="true" android:restoreAnyVersion="true" android:killAfterRestore="false"
      android:usesCleartextTraffic="true" android:extractNativeLibs="false" android:multiArch="true" android:allowClearUserData="false">
    <meta-data android:name="from" android:value="base"/>
    <activity android:name=".Base" android:configChanges="orientation" android:recreateOnConfigChanges="mcc" android:maxRecents="3"/>
    <activity android:name=".Flags" android:exported="true" android:hardwareAccelerated="true" android:allowTaskReparenting="false"
        android:multiprocess="true" android:finishOnTaskLaunch="true" android:clearTaskOnLaunch="true" android:alwaysRetainTaskState="true"
        android:stateNotNeeded="true" android:excludeFromRecents="true" android:noHistory="true" android:finishOnCloseSystemDialogs="true"
        android:showForAllUsers="true" android:immersive="true" android:relinquishTaskIdentity="true" android:autoRemoveFromRecents="true"
        android:resumeWhilePausing="true" android:supportsPictureInPicture="true" android:showWhenLocked="true" android:turnScreenOn="true"
        android:preferMinimalPostProcessing="true" android:allowUntrustedActivityEmbedding="true" android:allowEmbedded="true"
        android:canDisplayOnRemoteDevices="false"/>
    <activity-alias android:name=".Alias" android:targetActivity=".Base" android:exported="true">
      <intent-filter>
        <action android:name="android.intent.action.VIEW"/>
        <category android:name="android.intent.category.BROWSABLE"/>
        <data android:scheme="splits"/>
      </intent-filter>
    </activity-alias>
    <receiver android:name=".Receiver" android:exported="true">
      <intent-filter><action android:name="android.intent.action.SEND"/></intent-filter>
    </receiver>
    <service android:name=".Service" android:stopWithTask="true" android:isolatedProcess="true" android:externalService="true"
        android:useAppZygote="true" android:allowSharedIsolatedProcess="true" android:visibleToInstantApps="true" android:exported="true"/>
    <provider android:name=".Provider" android:authorities="dev.apksim.splits" android:visibleToInstantApps="true" android:exported="true"/>
  </application>
XML
apk feature 'split="feature" android:revisionCode="4" android:isFeatureSplit="true"' --package-id 0x7e --allow-reserved-package-id "$T/values_values.arsc.flat" <<'XML'
  <application android:label="Not read" android:hasCode="false" android:allowBackup="false">
    <meta-data android:name="from" android:value="feature"/>
    <meta-data android:name="more" android:value="@string/text"/>
    <activity android:name=".Feature" android:exported="true">
      <intent-filter><action android:name="dev.apksim.splits.OPEN"/></intent-filter>
    </activity>
    <service android:name=".Work" android:enabled="@bool/on"/>
    <service android:name=".Other" android:splitName="other"/>
  </application>
XML
# After the other by name, with a resource of its own too.
apk payments 'split="payments" android:isFeatureSplit="true"' --package-id 0x7d --allow-reserved-package-id "$T/values_values.arsc.flat" <<'XML'
  <application android:hasCode="false">
    <service android:name=".Pay" android:enabled="@bool/on"/>
  </application>
XML
apk config 'split="config.de"' <<'XML'
  <application android:hasCode="false"/>
XML
ls -l "$OUT"
