#!/bin/bash
# Standalone optional engine. A JDK is enough even in a fresh checkout.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/art-jdk.sh
find_art_jdk "$PWD"
jdk="$ART_JDK"
echo "JDK: ${jdk:-javac on PATH}"
mkdir -p work
scratch="$(mktemp -d work/art-build.XXXXXXXX)"
trap 'rm -rf "$scratch"' EXIT
mkdir "$scratch/classes"
# The ARM64 interpreter's memory and a standby's last shutdown hook use the JDK's own classes. --release hides them, so
# those files are built apart.
"${jdk:+$jdk/bin/}javac" -J-XX:TieredStopAtLevel=1 -source 17 -target 17 -Xlint:-options -encoding UTF-8 \
  --add-exports java.base/jdk.internal.misc=ALL-UNNAMED --add-exports java.base/jdk.internal.access=ALL-UNNAMED -d "$scratch/classes" art/raw/*.java
"${jdk:+$jdk/bin/}javac" -J-XX:TieredStopAtLevel=1 --release 17 -encoding UTF-8 -classpath "$scratch/classes" -d "$scratch/classes" \
  runtime/src/main/java/dev/apksim/{Axml,BinderLink,CompatTable,DeviceProfile,NodeSelector,JsonOut,DataSeeds,MicFeed,SdcardSeeds,PropSpec,webview/BrowserProvider,webview/NativeBrowser,webview/PageScripts,dex/DexFile,dex/DexUnits,dex/HiddenApiShape,net/Json,net/Conditions,video/Mp4,video/Mp4Writer,video/WebM,video/OggOpus,video/MediaProbe}.java art/src/dev/apksim/{,art/,net/,video/,webview/}*.java
# Keep the interpreter usable on 17. Only the optional SQLite adapter needs the stable foreign API.
version=$("${jdk:+$jdk/bin/}javac" -version)
if [[ "$version" =~ javac[[:space:]]+([0-9]+) && "${BASH_REMATCH[1]}" -ge 22 ]]; then
  "${jdk:+$jdk/bin/}javac" -J-XX:TieredStopAtLevel=1 --release 22 -encoding UTF-8 -cp "$scratch/classes" -d "$scratch/classes" art/ffm/*.java
else
  echo "JDK 22+ needed for SQLite support, building without SQLite." >&2
fi
echo "Add-Exports: java.base/jdk.internal.misc java.base/jdk.internal.access" > "$scratch/manifest"
# The platform's files one by one, so that the engine reads those an app uses and holds none.
cp -R art/res/. "$scratch/classes/"
cp runtime/src/main/resources/dev/apksim/compat-table.tsv "$scratch/classes/dev/apksim/compat-table.tsv"
if [[ -d runtime/src/main/resources/dev/apksim/skins ]]; then
  cp -R runtime/src/main/resources/dev/apksim/skins "$scratch/classes/dev/apksim/skins"
fi
res="$scratch/classes/dev/apksim/art"
mkdir "$res/framework"
archive="$PWD/art/res/dev/apksim/art/framework.zip"
(cd "$res/framework" && "${jdk:+$jdk/bin/}jar" --extract --file "$archive")
rm "$res/framework.zip"
# The app a standby launches before anybody asks for one (Standby.java).
cp testapks/view-fixture/view-fixture.apk "$res/warm-up.apk"
# The classes for the calls that apps have in common.
"${jdk:+$jdk/bin/}java" -XX:TieredStopAtLevel=1 -cp "$scratch/classes" dev.apksim.art.CallShapes "$scratch/classes"
"${jdk:+$jdk/bin/}jar" --create --file "$scratch/art.jar" --manifest "$scratch/manifest" --main-class dev.apksim.art.Main -C "$scratch/classes" .
# Single pictures are read from the middle of this font, and the others are mapped (JarFiles.java), so all are stored as they are.
"${jdk:+$jdk/bin/}jar" --update --no-compress --file "$scratch/art.jar" -C "$scratch/classes" dev/apksim/art/fonts/NotoColorEmoji.ttf \
  -C "$scratch/classes" dev/apksim/art/kit.dex -C "$scratch/classes" dev/apksim/art/framework/resources.arsc -C "$scratch/classes" dev/apksim/art/platform.txt
# Only explicit plugin launches load the host Android API adapter. Keep it out of guest resolution.
mkdir "$scratch/adapter"
find art/plugin art/kit/src/org/json runtime/src/main/java/dev/apksim/plugin -name '*.java' > "$scratch/adapter.txt"
"${jdk:+$jdk/bin/}javac" -J-XX:TieredStopAtLevel=1 --release 17 -encoding UTF-8 -cp "$scratch/classes" -d "$scratch/adapter" "@$scratch/adapter.txt"
"${jdk:+$jdk/bin/}jar" --create --file "$scratch/art-plugin.jar" -C "$scratch/adapter" .
"${jdk:+$jdk/bin/}jar" --create --file "$scratch/art-plugin-api.jar" -C "$scratch/adapter" dev/apksim/plugin
out=work
if [[ "${1:-}" == --package ]]; then out="${2:?expected a package work folder}"; fi
for file in art-plugin-api.jar art-plugin.jar art.jar; do mv -f "$scratch/$file" "$out/$file"; done
echo "Built $out/art.jar"
fixtures=(testapks/keyboard-fixture/keyboard-fixture.apk testapks/view-fixture/view-fixture.apk testapks/platform-fixture/platform-fixture.apk)
if [[ "${1:-}" == --package ]]; then
  # Use the exact linked image that will read the class list. A broken packaged engine fails the release.
  "$out/jre/bin/java" -XX:TieredStopAtLevel=1 -Dapksim.art.classListOnly=true -cp "$out/art.jar" \
    dev.apksim.art.ClassArchive art/jvm.options "${fixtures[@]}"
  [[ -s "$out/art.classlist" ]]
  exit 0
fi
if [[ -d experimental/portable ]]; then scripts/build-portable-pilots.sh; fi
# Its classes as this JDK lays them out: 15 to 25 MB less for each app, and an earlier first frame. Not needed to run.
"${jdk:+$jdk/bin/}java" -XX:TieredStopAtLevel=1 -cp work/art.jar dev.apksim.art.ClassArchive art/jvm.options \
  "${fixtures[@]}" || echo "No class archive: apps start slower and use more memory." >&2
