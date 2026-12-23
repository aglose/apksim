#!/bin/bash
# What an app in apksim's ordinary sandbox may write (macOS only: the launcher's sandbox-exec profile, through
# APKSIM_SANDBOX_TEST): its state folder and the temp folder, never what runs outside the sandbox: an installed
# release's folder (Homebrew's is outside the home folder), Homebrew's prefix, /usr/local, /Applications, the link to
# apksim's libraries, the startup cache and the test app training builds it from, a checkout's build outputs. And the
# folder or file an option names, through a link too.
# Stand-ins for an install and a checkout in a temporary folder outside the home folder, and a temporary HOME.
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { echo "check-sandbox-writes: macOS only, skipped"; exit 0; }
cd "$(dirname "$0")/.."
T="$(cd "$(mktemp -d)" && pwd -P)"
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
STATE="$HOME/Library/Application Support/apksim"; mkdir -p "$STATE"; : > "$STATE/app.aot"; : > "$STATE/testapp-9.9.9.apk"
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
  lib ": > \"$CO/work/lib/x.jar\"" \
  runtime ": > \"$CO/work/runtime/x.dylib\"" \
  jdkpath ": > \"$CO/work/jdk.path\"" \
  release ": > \"$CO/work/release\"" \
  source ": > \"$CO/apksim\"")"
check "a checkout: work/ is written" "$out" "cache: wrote"
check "a checkout: work/apksim.jar is not" "$out" "jar: refused"
check "a checkout: work/lib is not" "$out" "lib: refused"
check "a checkout: work/runtime is not" "$out" "runtime: refused"
check "a checkout: work/jdk.path is not" "$out" "jdkpath: refused"
check "a checkout: work/release is not" "$out" "release: refused"
check "a checkout: its launcher is not" "$out" "source: refused"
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
rm -f "$(dirname "$LINK")/apksim-0123456789ab"
exit "$fails"
