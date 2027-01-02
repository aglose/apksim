#!/bin/bash
# What an app in apksim's ordinary sandbox may write (macOS only: the launcher's sandbox-exec profile, through
# APKSIM_SANDBOX_TEST): its state folder and the temp folder, never what runs outside the sandbox: an installed
# release's folder (Homebrew's is outside the home folder), Homebrew's prefix, /usr/local, /Applications, the link to
# apksim's libraries, the startup cache and the test app training builds it from, a checkout's build outputs. And the
# folder or file an option names, through a link too.
# Stand-ins for an install and a checkout in a temporary folder outside the home folder, and a temporary HOME.
set -euo pipefail
unset CDPATH
[[ "$(uname -s)" == Darwin ]] || { echo "check-sandbox-writes: macOS only, skipped"; exit 0; }
cd "$(dirname "$0")/.."
# Check mktemp separately: cd "" can succeed and make the current directory the cleanup target.
T="$(mktemp -d)"
T="$(cd -P -- "${T:?}" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"
unset APKSIM_HOME APKSIM_NO_PIN APKSIM_SANDBOXED APKSIM_NOCACHE
fails=0
check() { if [[ "$2" == *"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: wanted '$3' in: $2"; fails=1; fi; }

# A folder the launcher runs as far as its sandbox: a client that starts no training, a library to link, an APK to name,
# and a java of its own as a release has (a beamed app's sandbox names its folder; CI's Macs have no Homebrew one).
standin() {
  mkdir -p "$1/scripts" "$1/work/runtime/lib" "$1/work/lib" "$1/work/jdk-24/Contents/Home/bin"
  printf '#!/bin/sh\n' > "$1/work/jdk-24/Contents/Home/bin/java"; chmod +x "$1/work/jdk-24/Contents/Home/bin/java"
  cp apksim "$1/"; cp scripts/use.sh "$1/scripts/"
  printf '#!/bin/sh\n' > "$1/work/runtime/apksim-client"; chmod +x "$1/work/runtime/apksim-client"
  : > "$1/work/runtime/lib/stand-in.jar"; : > "$1/work/apksim.jar"
  rm -f "${TMPDIR:-/tmp}"/apksim-rt-"$(printf '%s' "$1" | shasum | cut -c1-12)"
}
: > "$T/app.apk"
# Each line: a label, then a command run inside the sandbox; the command echoes "wrote" when the write got through.
inside() {
  local root="$1" script=""; shift
  while [[ $# -gt 0 ]]; do script+="if ( $2 ) 2>/dev/null; then echo \"$1: wrote\"; else echo \"$1: refused\"; fi
"; shift 2; done
  APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST="$script" "$root/apksim" "$T/app.apk" 2>&1 || true
}

INST="$T/Caskroom/apksim/9.9.9/apksim-9.9.9-macos-arm64"
standin "$INST"; echo 9.9.9 > "$INST/work/release"
STATE="$HOME/Library/Application Support/apksim"; mkdir -p "$STATE/cache/cds"; : > "$STATE/app.aot"; : > "$STATE/testapp-9.9.9.apk"
mkdir -p "$HOME/.apksim-versions/gles"; echo x > "$HOME/.apksim-versions/gles/libEGL.dylib"
# The temp folder outside the stand-in prefix (the prefix is $T, refused as a whole).
TMPROBE="$(cd "${TMPDIR:-/tmp}" && pwd -P)/apksim-sandbox-probe.$$"
trap 'rm -rf "$T" "$TMPROBE"' EXIT
LINK="$(cd "${TMPDIR:-/tmp}" && pwd -P)/apksim-rt-$(printf '%s' "$INST" | shasum | cut -c1-12)"
out="$(inside "$INST" \
  state ": > \"$STATE/tmp/probe\"" \
  temp ": > \"$TMPROBE\"" \
  launcher ": >> \"$INST/apksim\"" \
  scripts ": > \"$INST/scripts/probe\"" \
  prefix ": > \"$T/Caskroom/probe\"" \
  cache ": > \"$STATE/app.aot\"" \
  installedCDS ": > \"$STATE/cache/cds/art.jsa\"" \
  testapp ": > \"$STATE/testapp-9.9.9.apk\"" \
  download ": > \"$STATE/testapp.download.1\"" \
  liblink "rm \"$LINK\" && ln -s \"$T\" \"$LINK\"" \
  otherlink "ln -s \"$T\" \"$(dirname "$LINK")/apksim-rt-0123456789ab\"" \
  oldlink "ln -s \"$T\" \"$(dirname "$LINK")/apksim-0123456789ab\"" \
  trainlog "ln -s \"$HOME/x\" \"$STATE/train.log\"" \
  trainpid ": > \"$STATE/train.pid\"" \
  gles ": > \"$HOME/.apksim-versions/gles/libEGL.dylib\"" \
  home ": > \"$HOME/probe\"")"
check "an install: the state folder is written" "$out" "state: wrote"
check "an install: the temp folder is written" "$out" "temp: wrote"
check "an install: its launcher is not" "$out" "launcher: refused"
check "an install: its scripts are not" "$out" "scripts: refused"
check "an install: Homebrew's prefix is not" "$out" "prefix: refused"
check "an install: the startup cache is not" "$out" "cache: refused"
check "an install: the ART class archive is not written" "$out" "installedCDS: refused"
check "an install: the test app is not" "$out" "testapp: refused"
check "an install: a test app download is not" "$out" "download: refused"
check "an install: the link to its libraries is not replaced" "$out" "liblink: refused"
check "an install: another install's library link is not planted" "$out" "otherlink: refused"
check "an install: nor one by the links' older name (apksim-HASH)" "$out" "oldlink: refused"
check "an install: training's log is not linked elsewhere" "$out" "trainlog: refused"
check "an install: training's pid file is not" "$out" "trainpid: refused"
check "an install: the library of apksim gles is not" "$out" "gles: refused"
check "an install: the home folder is not" "$out" "home: refused"
# A beamed app may read no more of the home folder than the two files it draws with, and write neither.
echo x > "$HOME/.apksim-versions/gles/other"
out="$(APKSIM_BEAM_SANDBOX=1 inside "$INST" \
  angle "cat \"$HOME/.apksim-versions/gles/libEGL.dylib\"" \
  beside "cat \"$HOME/.apksim-versions/gles/other\"" \
  planted ": > \"$HOME/.apksim-versions/gles/libEGL.dylib\"")"
check "a beamed app reads the library of apksim gles" "$out" "angle: wrote"
check "a beamed app reads nothing beside it" "$out" "beside: refused"
check "a beamed app does not write it" "$out" "planted: refused"
mkdir "$HOME/angle"; echo x > "$HOME/angle/libEGL.dylib"; echo x > "$HOME/angle/other"
out="$(APKSIM_BEAM_SANDBOX=1 APKSIM_GLES_DIR="$HOME/angle" inside "$INST" \
  angle "cat \"$HOME/angle/libEGL.dylib\"" \
  beside "cat \"$HOME/angle/other\"" \
  planted ": > \"$HOME/angle/libEGL.dylib\"")"
check "a beamed app reads the library in APKSIM_GLES_DIR" "$out" "angle: wrote"
check "a beamed app reads nothing beside that" "$out" "beside: refused"
check "a beamed app does not write that" "$out" "planted: refused"

# A maestro run's translated classes (scripts/maestro.py): its own folder under cache/maestro-classes/<SHA-256>/classes is
# written; the launcher's cache/classes (the seed) and another APK's folder are not; a folder of another shape gets no rule.
MS="$HOME/Library/Application Support/apksim"
# The folder's name is the SHA-256 of the APK (app.apk is empty here): the launcher refuses any other name.
MA="e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" MB="$(printf 'b%.0s' {1..64})"
mkdir -p "$MS/cache/maestro-classes/$MA/classes" "$MS/cache/maestro-classes/$MB/classes" "$MS/cache/classes/rt1" "$T/maestro-home"
echo pack > "$MS/cache/classes/rt1/Shared.pack"
out="$(APKSIM_HOME="$T/maestro-home" APKSIM_MAESTRO_CLASSES="$MS/cache/maestro-classes/$MA/classes" \
  APKSIM_MAESTRO_SEED="$MS/cache/classes" inside "$INST" \
  own ": > \"$MS/cache/maestro-classes/$MA/classes/probe\"" \
  seed ": > \"$MS/cache/classes/rt1/probe\"" \
  seedpack ": > \"$MS/cache/classes/rt1/Shared.pack\"" \
  other ": > \"$MS/cache/maestro-classes/$MB/classes/probe\"" \
  launcher ": >> \"$INST/apksim\"" \
  home ": > \"$HOME/probe\"")"
check "a maestro run writes its own folder" "$out" "own: wrote"
check "a maestro run does not write the launcher's cache/classes" "$out" "seed: refused"
check "a maestro run does not change a pack in it" "$out" "seedpack: refused"
check "a maestro run does not write another APK's folder" "$out" "other: refused"
check "a maestro run is not given the launcher" "$out" "launcher: refused"
check "a maestro run's home folder is not written" "$out" "home: refused"
out="$(APKSIM_HOME="$T/maestro-home" APKSIM_MAESTRO_CLASSES="$MS/cache/classes" inside "$INST" \
  wrong ": > \"$MS/cache/classes/rt1/probe2\"")"
check "a folder of another shape gets no write rule" "$out" "wrong: refused"
# The APK's folder replaced by a link to another APK's folder: the launcher follows no link, names no folder and gives
# the run no write rule, so neither folder is written.
rm -rf "$MS/cache/maestro-classes/$MA/classes" && ln -s "$MS/cache/maestro-classes/$MB/classes" "$MS/cache/maestro-classes/$MA/classes"
out="$(APKSIM_HOME="$T/maestro-home" APKSIM_MAESTRO_CLASSES="$MS/cache/maestro-classes/$MA/classes" \
  APKSIM_MAESTRO_SEED="$MS/cache/classes" inside "$INST" \
  linked ": > \"$MS/cache/maestro-classes/$MA/classes/probe\"" \
  other ": > \"$MS/cache/maestro-classes/$MB/classes/probe\"")"
check "a linked APK folder is not written through the link" "$out" "linked: refused"
check "a link to another APK's folder is not written" "$out" "other: refused"
check "a linked APK folder is refused by name" "$out" "is not a maestro-classes/<sha256>/classes folder"
# A normal launch (no maestro run) writes no maestro-classes folder: an app under test could otherwise plant packs for
# another APK's maestro run. The folder of this APK is refused too (the same folder a maestro run would write).
mkdir -p "$MS/cache/maestro-classes/$MA/classes"
out="$(APKSIM_HOME="$MS" inside "$INST" \
  plant ": > \"$MS/cache/maestro-classes/$MB/classes/planted\"" \
  own ": > \"$MS/cache/maestro-classes/$MA/classes/planted\"")"
check "a normal launch does not write another APK's maestro folder" "$out" "plant: refused"
check "a normal launch does not write an APK's maestro folder" "$out" "own: refused"
# A well-formed folder named with another APK's SHA-256 (app.apk is MA, the folder is MB): the launcher gives no rule.
out="$(APKSIM_HOME="$MS" APKSIM_MAESTRO_CLASSES="$MS/cache/maestro-classes/$MB/classes" \
  APKSIM_MAESTRO_SEED="$MS/cache/classes" inside "$INST" \
  named ": > \"$MS/cache/maestro-classes/$MB/classes/probe\"")"
check "a folder named with another APK's SHA-256 is refused" "$out" "is not a maestro-classes/<sha256>/classes folder"
check "a folder named with another APK's SHA-256 is not written" "$out" "named: refused"

# The real places other programs run from: only refusals are tried, and anything that got through is removed.
for P in /opt/homebrew /usr/local /Applications; do
  [[ -d "$P" && -w "$P" ]] || continue
  probe="$P/.apksim-sandbox-probe.$$"
  out="$(inside "$INST" "$P" ": > \"$probe\"")"
  [[ -e "$probe" ]] && rm -f "$probe"
  check "an install: $P is not written" "$out" "$P: refused"
done

CO="$T/checkout"
standin "$CO"
out="$(inside "$CO" \
  cache ": > \"$CO/work/cache-probe\"" \
  jar ": > \"$CO/work/apksim.jar\"" \
  artengine ": > \"$CO/work/art.jar\"" \
  artadapter ": > \"$CO/work/art-plugin.jar\"" \
  artopts ": > \"$CO/work/art.options\"" \
  artarchive ": > \"$CO/work/art.jsa\"" \
  lib ": > \"$CO/work/lib/x.jar\"" \
  runtime ": > \"$CO/work/runtime/x.dylib\"" \
  jdkpath ": > \"$CO/work/jdk.path\"" \
  release ": > \"$CO/work/release\"" \
  source ": > \"$CO/apksim\"")"
check "a checkout: work/ is written" "$out" "cache: wrote"
check "a checkout: work/apksim.jar is not" "$out" "jar: refused"
check "a checkout: work/art.jar is not" "$out" "artengine: refused"
check "a checkout: work/art-plugin.jar is not" "$out" "artadapter: refused"
check "a checkout: work/art.options is not" "$out" "artopts: refused"
check "a checkout: work/art.jsa is not" "$out" "artarchive: refused"
check "a checkout: work/lib is not" "$out" "lib: refused"
check "a checkout: work/runtime is not" "$out" "runtime: refused"
check "a checkout: work/jdk.path is not" "$out" "jdkpath: refused"
check "a checkout: work/release is not" "$out" "release: refused"
check "a checkout: its launcher is not" "$out" "source: refused"
# A broad output grant must not expose the JVM options read on a later ART launch.
mkdir "$CO/art"
out="$(APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST="if ( : > \"$CO/art/jvm.options\" ) 2>/dev/null; then echo wrote; else echo refused; fi" \
  "$CO/apksim" --bundles "$CO" "$T/app.apk" 2>&1 || true)"
check "a checkout: ART options inside a bundle directory are protected" "$out" "refused"

# An option's own folder or file, named through a link to a folder of the home folder (the sandbox matches real paths).
mkdir "$HOME/real"; ln -s real "$HOME/link"; echo '{}' > "$HOME/real/replay.har"
for O in "--bundles D" "--coverage D" "--record-dir D" "--replay-out D" "--test-outputs D" "--network record F" \
    "--network replay $HOME/link/replay.har --network-unmatched fetch:F" "--record-profile F"; do
  W="$HOME/link/f"; [[ "$O" == *D ]] && W="$HOME/link/d/f"
  ARGS="${O/ D/ $HOME/link/d}"; ARGS="${ARGS/%F/$HOME/link/f}"
  # shellcheck disable=SC2086  # (split into options; the temporary folder has no spaces)
  out="$(APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST="if ( : > \"$W\" ) 2>/dev/null; then echo wrote; else echo refused; fi
    if ( : > \"$HOME/link/other\" ) 2>/dev/null; then echo other wrote; else echo other refused; fi" "$CO/apksim" $ARGS "$T/app.apk" 2>&1 || true)"
  check "${O%% [DF]} through a link is written, nothing beside it" "$out" "wrote
other refused"
done
# The trust store a --jvm -Djavax.net.ssl.trustStore names (a debugging proxy's CA, often in ~/.config): that file is
# readable, nothing beside it; a folder opens nothing; the last such option wins; a link is followed; NONE and a missing
# file add nothing; and a beamed app gets none of it.
mkdir -p "$HOME/.config/x/dir" "$HOME/.config/x/sub"
echo trust > "$HOME/.config/x/trust.p12"; echo other > "$HOME/.config/x/other.p12"; echo inside > "$HOME/.config/x/dir/inside"
ln -s "$HOME/.config/x/trust.p12" "$HOME/link.p12"
trustrun() {  # the options given, then the probes: the trust store (named), a sibling, a file in a folder named
  local opts=("$@") out
  out="$(APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST="if ( cat \"$HOME/.config/x/trust.p12\" >/dev/null ) 2>/dev/null; then echo trust read; else echo trust refused; fi
    if ( cat \"$HOME/.config/x/other.p12\" >/dev/null ) 2>/dev/null; then echo other read; else echo other refused; fi
    if ( cat \"$HOME/.config/x/dir/inside\" >/dev/null ) 2>/dev/null; then echo dir read; else echo dir refused; fi" \
    "${TRUST_APKSIM:-$CO/apksim}" "${opts[@]}" "$T/app.apk" 2>&1 || true)"
  printf '%s\n' "$out"
}
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$HOME/.config/x/trust.p12")"
check "a trust store named by --jvm is readable" "$out" "trust read"
check "a sibling of the trust store is not" "$out" "other refused"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$HOME/.config/x/dir")"
check "a folder named as the trust store opens nothing in it" "$out" "dir refused"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$HOME/.config/x/trust.p12" --jvm -Djavax.net.ssl.trustStore="$HOME/.config/x/other.p12")"
check "the last trust store option wins: its file is readable" "$out" "other read"
check "the last trust store option wins: the earlier one is not" "$out" "trust refused"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$HOME/link.p12")"
check "a link to the trust store is followed to its target" "$out" "trust read"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore=NONE)"
check "a trust store of NONE adds no rule" "$out" "trust refused"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$HOME/.config/x/missing.p12")"
check "a missing trust store adds no rule" "$out" "trust refused"
out="$(APKSIM_BEAM_SANDBOX=1 trustrun --jvm -Djavax.net.ssl.trustStore="$HOME/.config/x/trust.p12")"
check "a beamed app is not given the trust store" "$out" "trust refused"
# A link an app could have planted (outside the home folder, or in STATE) that leads into a denied folder gives no access.
ln -s "$HOME/.config/x/trust.p12" "$T/planted.p12"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$T/planted.p12")"
check "a link outside the home folder into a denied one gives no access" "$out" "trust refused"
ln -s "$HOME/.config/x/trust.p12" "$CO/work/planted.p12"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$CO/work/planted.p12")"
check "a link in STATE into a denied folder gives no access" "$out" "trust refused"
# A folder link as written outside the home folder (or inside STATE), leading into a denied folder: the path as written
# must satisfy the same rule, so the file is refused though its resolved path lies under the home folder.
ln -s "$HOME/.config/x" "$T/linkdir"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$T/linkdir/trust.p12")"
check "a folder link outside the home folder into a denied one gives no access" "$out" "trust refused"
ln -s "$HOME/.config/x" "$CO/work/linkdir"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$CO/work/linkdir/trust.p12")"
check "a folder link in STATE into a denied folder gives no access" "$out" "trust refused"
# The JVM opens the trust store by the path the rule names: a link inside a denied folder, or a linked folder, gives the
# resolved path (a stand-in java records the options it is started with).
cat > "$T/java" <<EOF
#!/bin/sh
printf '%s\n' "\$@" > "$T/jvm-args"
EOF
chmod +x "$T/java"
ln -s "$HOME/.config/x/trust.p12" "$HOME/.config/x/alias.p12"
ln -s "$HOME/.config" "$HOME/cfg"
jvmargs() {
  rm -f "$T/jvm-args"
  APKSIM_STANDBY=0 APKSIM_JAVA="$T/java" "$CO/apksim" "$@" "$T/app.apk" >/dev/null 2>&1 || true
  cat "$T/jvm-args" 2>/dev/null || true
}
out="$(jvmargs --jvm -Djavax.net.ssl.trustStore="$HOME/.config/x/alias.p12")"
check "a link inside a denied folder: the JVM gets the resolved trust store" "$out" "-Djavax.net.ssl.trustStore=$HOME/.config/x/trust.p12"
out="$(jvmargs --jvm -Djavax.net.ssl.trustStore="$HOME/cfg/x/trust.p12")"
check "a linked folder: the JVM gets the resolved trust store" "$out" "-Djavax.net.ssl.trustStore=$HOME/.config/x/trust.p12"
# The trust store is walked one component at a time: a relative link with "..", a link in a denied folder to a file
# outside the home folder, and links an app could have changed (a folder link into a folder it may write, which leads
# back into a denied folder) are followed to the real file. A read rule only when no such link was on the way.
mkdir -p "$HOME/lk/sub"; ln -s ../../.config/x/trust.p12 "$HOME/lk/sub/trust.p12"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$HOME/lk/sub/trust.p12")"
check "a relative link with .. to a trust store in a denied folder is readable" "$out" "trust read"
out="$(jvmargs --jvm -Djavax.net.ssl.trustStore="$HOME/lk/sub/trust.p12")"
check "a relative link with ..: the JVM gets the resolved trust store" "$out" "-Djavax.net.ssl.trustStore=$HOME/.config/x/trust.p12"
mkdir -p "$T/outside"; echo trust > "$T/outside/trust.p12"; ln -s "$T/outside/trust.p12" "$HOME/.config/x/out.p12"
out="$(jvmargs --jvm -Djavax.net.ssl.trustStore="$HOME/.config/x/out.p12")"
check "a link in a denied folder to a file outside the home folder: the JVM gets the resolved path" "$out" "-Djavax.net.ssl.trustStore=$T/outside/trust.p12"
mkdir -p "$T/shared"; ln -s "$HOME/.config/x" "$T/shared/certs"; ln -s "$T/shared/certs" "$HOME/certs"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$HOME/certs/trust.p12")"
check "a folder link in the home folder to a folder the app may write that links into a denied one: trust refused" "$out" "trust refused"
mkdir -p "$T/shared2"; ln -s "$HOME/.config/x/trust.p12" "$T/shared2/trust.p12"; ln -s "$T/shared2" "$HOME/certs2"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$HOME/certs2/trust.p12")"
check "a folder link in the home folder to an app-writable folder holding a link into a denied one: trust refused" "$out" "trust refused"
# One stderr line when a named trust store gets no read rule (refused or missing, or a quote or backslash); none for NONE,
# an accepted one, or a file outside the home folder; none for a beamed app.
errlines() {  # the launcher's stderr lines about a trust store, for the options given (nothing runs), as a count
  local err
  err="$(APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST=":" "$CO/apksim" "$@" "$T/app.apk" 2>&1 >/dev/null | grep 'trust store' || true)"
  if [[ -z "$err" ]]; then echo 0; else printf '%s\n' "$err" | wc -l | tr -d ' '; fi
}
check_eq() { if [[ "$2" == "$3" ]]; then echo "ok   $1"; else echo "FAIL $1: wanted '$3', got '$2'"; fails=1; fi; }
check_eq "a refused trust store (a folder link into a denied one) prints one line" \
  "$(errlines --jvm -Djavax.net.ssl.trustStore="$HOME/certs/trust.p12")" 1
check_eq "a missing trust store prints one line" \
  "$(errlines --jvm -Djavax.net.ssl.trustStore="$HOME/.config/x/missing.p12")" 1
check_eq "a trust store with a quote prints one line" \
  "$(errlines --jvm -Djavax.net.ssl.trustStore="$HOME/q\"x.p12")" 1
check_eq "NONE prints nothing" \
  "$(errlines --jvm -Djavax.net.ssl.trustStore=NONE)" 0
check_eq "an accepted trust store prints nothing" \
  "$(errlines --jvm -Djavax.net.ssl.trustStore="$HOME/.config/x/trust.p12")" 0
check_eq "a file outside the home folder prints nothing" \
  "$(errlines --jvm -Djavax.net.ssl.trustStore="$T/outside/trust.p12")" 0
check_eq "a beamed app prints nothing about its trust store" \
  "$(APKSIM_BEAM_SANDBOX=1 errlines --jvm -Djavax.net.ssl.trustStore="$HOME/certs/trust.p12")" 0
# A folder with a space and a star in its name is walked as it is (no glob, no word splitting).
mkdir -p "$HOME/a b*"; ln -s ../.config/x/trust.p12 "$HOME/a b*/trust store.p12"
out="$(trustrun --jvm -Djavax.net.ssl.trustStore="$HOME/a b*/trust store.p12")"
check "a trust store in a folder with a space and a star is readable through its link" "$out" "trust read"
# A link an app planted in a folder it may write (under the home folder) gets no read rule: the state folder, another
# option's folder, a trace file's temporary name, and the state folder named in another letter case on a
# case-insensitive file system (where the same folder has a different path text).
ln -s "$HOME/.config/x/trust.p12" "$STATE/planted-state.p12"
out="$(TRUST_APKSIM="$INST/apksim" trustrun --jvm -Djavax.net.ssl.trustStore="$STATE/planted-state.p12")"
check "a link planted in the state folder under the home folder into a denied one: trust refused" "$out" "trust refused"
mkdir -p "$HOME/out"; ln -s "$HOME/.config/x/trust.p12" "$HOME/out/planted-out.p12"
out="$(trustrun --test-outputs "$HOME/out" --jvm -Djavax.net.ssl.trustStore="$HOME/out/planted-out.p12")"
check "a link planted in a --test-outputs folder under the home folder into a denied one: trust refused" "$out" "trust refused"
ln -s "$HOME/.config/x/trust.p12" "$HOME/tr.apksim-tmp"
out="$(trustrun --trace "$HOME/tr" --jvm -Djavax.net.ssl.trustStore="$HOME/tr.apksim-tmp")"
check "a link planted at a trace file's temporary name under the home folder into a denied one: trust refused" "$out" "trust refused"
LOWER="$HOME/$(printf '%s' 'Library/Application Support/apksim' | tr '[:upper:]' '[:lower:]')"
if [[ "$LOWER" != "$STATE" && -d "$LOWER" && "$LOWER" -ef "$STATE" ]]; then
  ln -s "$HOME/.config/x/trust.p12" "$STATE/planted-case.p12"
  out="$(TRUST_APKSIM="$INST/apksim" trustrun --jvm -Djavax.net.ssl.trustStore="$LOWER/planted-case.p12")"
  check "the state folder in another letter case (case-insensitive file system): trust refused" "$out" "trust refused"
else
  echo "ok   the state folder in another letter case: skipped (the file system is case sensitive)"
fi
rm -f "$(dirname "$LINK")/apksim-0123456789ab"
exit "$fails"
