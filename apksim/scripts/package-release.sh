#!/bin/bash
# Packages a built checkout as a self-contained release for Apple Silicon Macs: the launcher, the runtime jar and
# libraries, the native runtime and a JDK 24 runtime (jlink). Users need nothing else installed, not even the Xcode
# command-line tools. The test app, which trains the startup cache, is a separate file the first launch downloads.
# Usage: scripts/package-release.sh VERSION [OUTDIR]   (after scripts/setup.sh, or its steps without training)
# Writes OUTDIR/apksim-VERSION-macos-arm64.tar.gz, OUTDIR/apksim-testapp-VERSION.apk and OUTDIR/apksim-launcher.jar, the
# JVM client (docs/jvm-client.md; default OUTDIR: dist), and prints their SHA-256. A release's smaller .tar.xz is made
# of the tarball once that is signed (scripts/notarize-release.sh).
# An installed release keeps what it writes in its state folder (~/Library/Application Support/apksim on a Mac), not in
# its own folder (see the launcher), so the folder can be read-only, as under Homebrew.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="${1:?usage: package-release.sh VERSION [OUTDIR]}"
OUTDIR="${2:-$ROOT/dist}"
fail() { echo "package-release.sh: $*" >&2; exit 1; }
source "$ROOT/scripts/jdk.sh"
[[ "$(jdk_major "$JDK")" == 24 ]] || fail "$JDK is not a JDK 24 (the startup cache needs 24)"
for f in work/apksim.jar work/runtime/apksim-client work/runtime/libsimwindow.dylib work/runtime/libandroid_runtime.dylib \
         work/runtime/libwebview.dylib work/runtime/libartmetal.dylib work/runtime/libartelf.dylib work/runtime/apksim-jsengine work/runtime/icu/icudt.dat; do
  [[ -e "$ROOT/$f" ]] || fail "$f is missing: run scripts/setup.sh first"
done
TESTAPK="$ROOT/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk"
[[ -f "$TESTAPK" ]] || TESTAPK="$ROOT/work/testapp.apk"
[[ -f "$TESTAPK" ]] || fail "no test app: build testapks/composeapp or run scripts/fetch-testapp.sh"

NAME="apksim-$VERSION-macos-arm64"
mkdir -p "$OUTDIR"
OUTDIR="$(cd "$OUTDIR" && pwd)"
STAGE="$(mktemp -d "$OUTDIR/stage.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT
D="$STAGE/$NAME"
mkdir -p "$D/scripts" "$D/work"

# README.md is the one file here from what promote-release.py's INERT calls docs (a docs-only commit builds no release
# candidate, and a tag after it promotes the one before, with the tag's README.md): ship nothing else from docs/,
# website/ or .claude/ without taking it out of INERT and release.yml's paths-ignore.
cp "$ROOT/apksim" "$ROOT/LICENSE" "$ROOT/NOTICE" "$ROOT/THIRD-PARTY-NOTICES.md" "$ROOT/../README.md" "$D/"
mkdir "$D/licenses" && cp "$ROOT"/licenses/* "$D/licenses/"
# train.sh builds the startup cache; ctl.py and drive.py drive running instances; instrument.py (with affected.py and accounting.py) runs
# test suites; snapshot.py screenshot tests; crawl.py reads an APK's package with subsystem-audit.py's manifest reader.
# pr-evidence.py (docs/bug-to-pr.md) runs crawl.py and crawl-select.py beside it; appmap.py (`apksim map`, and crawl.py's report) fills
# in appmap.html, with its font.
cp "$ROOT/scripts/art-jdk.sh" "$ROOT/scripts/art_jdk.py" "$ROOT/scripts/art-sandbox.sh" "$ROOT/scripts/use.sh" "$ROOT/scripts/gles.sh" "$ROOT/scripts/launch-config.sh" "$ROOT/scripts/finder.sh" "$ROOT/scripts/avd.sh" "$ROOT/scripts/migrate-state.sh" "$ROOT/scripts/train.sh" "$ROOT/scripts/ctl.py" "$ROOT/scripts/drive.py" "$ROOT/scripts/instrument.py" "$ROOT/scripts/throughput.py" \
  "$ROOT/scripts/affected.py" "$ROOT/scripts/suitetimes.py" "$ROOT/scripts/suites.py" "$ROOT/scripts/launch-options.tsv" "$ROOT/scripts/capacity.py" "$ROOT/scripts/workers.py" "$ROOT/scripts/accounting.py" "$ROOT/scripts/coverage.py" "$ROOT/scripts/baseline-profile.py" "$ROOT/scripts/snapshot.py" "$ROOT/scripts/crawl.py" "$ROOT/scripts/appmap.py" "$ROOT/scripts/appmap.html" "$ROOT/scripts/appmap.woff2" "$ROOT/scripts/appmap-font-OFL.txt" "$ROOT/scripts/crawl-select.py" "$ROOT/scripts/pr-evidence.py" "$ROOT/scripts/device-profile.py" "$ROOT/scripts/device-profile-args.py" "$ROOT/scripts/droidsim-engine.py" "$ROOT/scripts/replay-adb.py" "$ROOT/scripts/headless-os.py" "$ROOT/scripts/maestro.py" "$ROOT/scripts/ArtMaestro.java" "$ROOT/scripts/mcp.py" \
  "$ROOT/scripts/layout.py" "$ROOT/scripts/layout.html" "$ROOT/scripts/smoke.py" "$ROOT/scripts/webcam.py" "$ROOT/scripts/ble-bridge.py" \
  "$ROOT/scripts/subsystem-audit.py" "$ROOT/scripts/compat.py" "$ROOT/scripts/compat-stubs.tsv" "$ROOT/scripts/so-imports.py" "$D/scripts/"
python3 -I "$ROOT/scripts/so-imports.py" --loader-tables mac > "$D/scripts/compat-loader.json"
"$ROOT/scripts/shipped-scripts-check.sh" "$D/scripts" "the release" || fail "a script is missing from the list above"
cp "$ROOT/work/apksim.jar" "$D/work/"
# The runtime's class path is work/runtime/lib (build.sh: work/lib with the runtime's own libraries relocated); work/lib,
# what Gradle fetched, is never read by a launch and does not ship. Robolectric's native runtime is unpacked into
# work/runtime (prepare-runtime.sh) and never read from its jar.
[[ -f "$ROOT/work/runtime/lib/.stamp" ]] || fail "work/runtime/lib is missing: run scripts/build.sh"
cp -RL "$ROOT/work/runtime" "$D/work/runtime"
rm -f "$D"/work/runtime/lib/nativeruntime-dist-*.jar "$D/work/runtime/lib/.stamp"

# What a Mac never reads, taken out of the staged copy only (the checkout keeps everything):
# - android-all's natives (Windows, Linux, both Macs) and ICU data: FastNativeLoader loads them from work/runtime,
#   unpacked by prepare-runtime.sh. The Linux image drops them the same way (docker/Dockerfile).
# - Conscrypt's natives for other systems: it loads its own from the jar by OS and CPU, osx-aarch_64 here.
# Neither jar is signed, so taking entries out breaks nothing.
ALL_JAR="$(ls "$D"/work/runtime/lib/android-all-instrumented-*.jar | sort -V | tail -1)"
zip -q -d "$ALL_JAR" 'native/*' 'icu/*'
[[ -z "$(unzip -Z1 "$ALL_JAR" | grep -E '^(native|icu)/' || true)" ]] || fail "$(basename "$ALL_JAR") still has native/ or icu/ entries"
# Flattened framework classes ship in work/runtime/android-all-flat.jar (build.sh); strip duplicate .class entries from
# the staged copy of android-all-instrumented-*.jar (which Robolectric's dependency.dir still reads for resources.arsc
# and res/), so the release tarball and install stay smaller than before rather than shipping framework classes twice.
if [[ -f "$D/work/runtime/android-all-flat.jar" ]]; then
  zip -q -d "$ALL_JAR" '*.class'
  rm -f "$D/work/runtime/android-all-flat.jar.stamp"
fi
for j in "$D"/work/runtime/lib/conscrypt-openjdk-uber-*.jar; do
  OTHERS=($(unzip -Z1 "$j" 'META-INF/native/*' 2>/dev/null | grep -v 'osx-aarch_64' || true))
  [[ ${#OTHERS[@]} -gt 0 ]] && zip -q -d "$j" "${OTHERS[@]}"
  [[ "$(unzip -Z1 "$j" 'META-INF/native/*' 2>/dev/null | wc -l | tr -d ' ')" == 1 ]] \
    || fail "$(basename "$j") should keep exactly its osx-aarch_64 library"
done
# Whatever Mac built them, the libraries must load on macOS 15 (build-native.sh sets it).
MACHO=0
while IFS= read -r f; do
  MIN="$(/usr/bin/otool -l "$f" 2>/dev/null | awk '$1 == "minos" && !m { m = $2 } END { print m }')"
  [[ -n "$MIN" ]] || continue
  MACHO=$((MACHO + 1))
  [[ "${MIN%%.*}" -le 15 && "$MIN" != 15.[1-9]* ]] || fail "work/runtime/${f#"$D/work/runtime/"} needs macOS $MIN: rebuild it with scripts/build-native.sh --clean"
done < <(find "$D/work/runtime" -type f \( -name '*.dylib' -o -perm -100 \))
[[ "$MACHO" -ge 10 ]] || fail "read the oldest macOS of only $MACHO native files"
echo "native files: $MACHO, all for macOS 15 or older"
for f in libandroid_runtime.dylib librobolectric-nativeruntime.dylib icu/icudt.dat hyphen-data fonts/fonts.xml; do
  [[ -e "$D/work/runtime/$f" ]] || fail "work/runtime/$f is missing: run scripts/prepare-runtime.sh"
done
# - Font files fonts.xml never names: Android's SystemFonts maps only what it lists, so these are never opened (six of
#   the seven Noto Sans CJK weights, ~107 MB, and some Latin families). By rule, not by list, to follow Robolectric
#   upgrades.
FONTS="$D/work/runtime/fonts"
DROPPED=0; DROPPED_BYTES=0
for f in "$FONTS"/*.ttf "$FONTS"/*.ttc "$FONTS"/*.otf; do
  [[ -e "$f" ]] || continue
  n="$(basename "$f")"
  # A <font> element's text is the file name, then its end tag, an <axis> child or a line break.
  awk -v n="$n" '{ i = index($0, ">" n); if (i) { c = substr($0, i + 1 + length(n), 1); if (c == "<" || c == "" || c ~ /[ \t\r]/) f = 1 } } END { exit !f }' \
    "$FONTS/fonts.xml" && continue
  DROPPED_BYTES=$((DROPPED_BYTES + $(/usr/bin/stat -f %z "$f"))); DROPPED=$((DROPPED + 1)); rm "$f"
done
for keep in Roboto-Regular.ttf NotoSansCJK-Regular.ttc NotoColorEmoji.ttf; do
  [[ -f "$FONTS/$keep" ]] || fail "fonts/$keep was pruned: fonts.xml no longer names it as expected"
done
LEFT="$(ls "$FONTS" | grep -cE '\.(ttf|ttc|otf)$')"
[[ "$LEFT" -ge 100 ]] || fail "only $LEFT fonts left after pruning: fonts.xml is not what this expects"
echo "fonts: $LEFT kept, $DROPPED not named in fonts.xml left out ($((DROPPED_BYTES / 1000000)) MB)"

# The test app trains the startup cache on the first launch (train.sh), which downloads it from the release and checks
# it against this hash: the tarball, which brew and install.sh verify, carries it, so the download needs no other
# trust. It goes beside the tarball as the release's apksim-testapp-VERSION.apk.
shasum -a 256 "$TESTAPK" | cut -d' ' -f1 > "$D/work/testapp.sha256"

# The JDK: every module, so --debug (JDWP), the foreign function API and anything an app's libraries reach for work,
# except jlink and jpackage (which needs it). Temurin 24 has no jmods: jlink then links from the JDK's own run-time
# image (JEP 493), which cannot include jdk.jlink.
# Not compressed (a compressed image loads classes more slowly; the tarball is compressed anyway).
MODULES="$("$JDK/bin/java" --list-modules | sed 's/@.*//' | grep -vx 'jdk.jlink\|jdk.jpackage' | paste -sd, -)"
MP=(); [[ -d "$JDK/jmods" ]] && MP=(--module-path "$JDK/jmods")
"$JDK/bin/jlink" "${MP[@]+"${MP[@]}"}" --add-modules "$MODULES" --strip-debug --no-man-pages --no-header-files \
  --output "$D/work/jre"
# Build the optional engine afresh, including the JDK 22 SQLite adapter. Only the list of classes
# is portable: a CDS archive records its build paths and is made on first launch after installation.
mkdir "$D/art"
cp "$ROOT"/art/{jvm,jvm-native,jvm-c2}.options "$D/art/"
APKSIM_JDK="$JDK" "$ROOT/scripts/build-art.sh" --package "$D/work"
# ClassArchive copies a private temporary file (0600). In a shared install every user needs
# to read this list to build their own archive, just as they need to read the engine jar.
chmod 644 "$D/work/art.classlist"
python3 -I "$ROOT/scripts/notices.py" --package "$D" mac || fail "the package lacks a licence notice"
# Once every jar is in place: stored, not deflated, so that the archive's own compression works on the classes
# (notarize-release.sh's .tar.xz is two fifths smaller for it, and a launch reads them as fast).
python3 -I "$ROOT/scripts/store-jars.py" "$D/work"
# The launcher reads the JDK from work/jdk.path, relative to its folder.
printf 'work/jre\n' > "$D/work/jdk.path"
# Marks an installed release: state goes to ~/Library/Application Support/apksim. Also what --version prints.
printf '%s\n' "$VERSION" > "$D/work/release"

# Local opt-in. Finish signing before either output path and before checksums.
if [[ -n "${APKSIM_SIGN_IDENTITY:-}" || -n "${APKSIM_NOTARY_PROFILE:-}" ]]; then
  [[ -n "${APKSIM_SIGN_IDENTITY:-}" ]] || fail "APKSIM_NOTARY_PROFILE requires APKSIM_SIGN_IDENTITY"
  SIGN=(--identity "$APKSIM_SIGN_IDENTITY")
  if [[ -n "${APKSIM_NOTARY_PROFILE:-}" ]]; then SIGN+=(--profile "$APKSIM_NOTARY_PROFILE"); fi
  python3 -I "$ROOT/scripts/sign-macos.py" "$D" "${SIGN[@]}"
fi

cp "$TESTAPK" "$OUTDIR/apksim-testapp-$VERSION.apk"
if [[ "${APKSIM_PACKAGE_DIR_ONLY:-0}" == 1 ]]; then
  rm -rf "$OUTDIR/$NAME"
  mv "$D" "$OUTDIR/$NAME"
  echo "$OUTDIR/$NAME"
  exit 0
fi

TAR="$OUTDIR/$NAME.tar.gz"
if command -v pigz >/dev/null 2>&1; then
  tar -C "$STAGE" -cf - "$NAME" | pigz -6 > "$TAR.tmp"
else
  tar -C "$STAGE" -czf "$TAR.tmp" "$NAME"
fi
mv -f "$TAR.tmp" "$TAR"
# The JVM client, a release file of its own: a program that drives an installed apksim needs no checkout. It holds no
# version, so its name has none and releases/latest/download/apksim-launcher.jar stays one address.
"$ROOT/scripts/build-client.sh"
cp "$ROOT/work/dist/apksim-launcher.jar" "$OUTDIR/apksim-launcher.jar"
(cd "$OUTDIR" && shasum -a 256 "$NAME.tar.gz" "apksim-testapp-$VERSION.apk" apksim-launcher.jar)
du -h "$TAR" | cut -f1
