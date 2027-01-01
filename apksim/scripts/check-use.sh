#!/bin/bash
# `apksim use` against a stand-in install and release in a temporary HOME: pin, hand-off, back, refusals, and (on a Mac)
# that an app's sandbox cannot write the pin or the releases. No network, no JDK.
set -euo pipefail
unset CDPATH
cd "$(dirname "$0")/.."
# Check mktemp separately: cd "" can succeed in the checkout and make it the cleanup target.
T="$(mktemp -d)"
T="$(cd -- "${T:?}" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home" TMPDIR="$T"
# The launcher and the fake pin below must agree on a private state folder before the first use.
export XDG_STATE_HOME="$T/state"
if [[ "$(uname -s)" == Darwin ]]; then SF="$HOME/Library/Application Support/apksim"; else SF="$XDG_STATE_HOME/apksim"; fi
[[ "$SF" == "$T/"* ]] || { echo "Refusing to use state outside the temporary folder" >&2; exit 1; }
INST="$HOME/.local/share/apksim/1.0.0"
mkdir -p "$INST/scripts" "$INST/work" "$T/mirror"
cp apksim "$INST/"; cp scripts/use.sh "$INST/scripts/"; echo 1.0.0 > "$INST/work/release"
A="$INST/apksim"
fails=0
check() { if [[ "$2" == *"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: wanted '$3' in: $2"; fails=1; fi; }
# Even a stand-in runs the launcher's file probes. Give it only the check's settings and no JVM.
unset APKSIM_NO_PIN
fixture() {
  env -i PATH="$PATH" OSTYPE="$OSTYPE" HOME="$HOME" TMPDIR="$TMPDIR" XDG_STATE_HOME="$XDG_STATE_HOME" \
    APKSIM_JAVA=/usr/bin/false APKSIM_NO_PIN="${APKSIM_NO_PIN:-}" APKSIM_DOWNLOAD_URL="$APKSIM_DOWNLOAD_URL" "$@"
}
run() { fixture "$A" "$@" 2>&1 || echo "status $?"; }

# A stand-in release that says what it was asked.
release() {
  local n="apksim-$1-macos-arm64"
  mkdir -p "$T/mirror/$n/work"
  printf '#!/bin/bash\necho "stub %s: $*"\n' "$1" > "$T/mirror/$n/apksim"; chmod +x "$T/mirror/$n/apksim"
  echo "${2:-$1}" > "$T/mirror/$n/work/release"
  rm -f "$T/mirror/$n".tar.*
  # A release after 0.112.0 has both archives. Here the .tar.gz is then a broken one: it must not be what is used.
  if [[ -n "${XZ:-}" ]]; then
    /usr/bin/tar -cJf "$T/mirror/$n.tar.xz" -C "$T/mirror" "$n"
    echo broken > "$T/mirror/$n.tar.gz"
  else
    tar -czf "$T/mirror/$n.tar.gz" -C "$T/mirror" "$n"
  fi
  (cd "$T/mirror" && shasum -a 256 "$n".tar.* > SHA256SUMS)
}
export APKSIM_DOWNLOAD_URL="file://$T/mirror"

check "shows the installed release" "$(run use)" "apksim 1.0.0 (installed)"
release 8.0.0
check "pins a release" "$(run use v8.0.0)" "Now using apksim 8.0.0"
check "hands off to the pin" "$(run --version)" "stub 8.0.0: --version"
check "shows the pin" "$(run use)" "apksim 8.0.0 (pinned"
check "inspect goes to the pin" "$(run inspect)" "stub 8.0.0: beam config inspect-network optional"
check "beam install stays with the install" "$(run beam install)" "status"
# Keep the crash marker here and make --standby find its slot already claimed.
: > "$T/probe"; : > "$T/probe.pid"
for own in --crash-summary --spawn-standby --standby; do
  check "$own stays with the install" "$(run $own "$T/probe" | grep -c stub || true)" "0"
done
check "APKSIM_NO_PIN stays with the install" "$(APKSIM_NO_PIN=1 run --version)" "1.0.0"
check "a missing release fails" "$(run use 7.7.7)" "could not download 7.7.7"
check "and keeps the pin" "$(run use)" "apksim 8.0.0 (pinned"
release 9.0.0; echo "0000  apksim-9.0.0-macos-arm64.tar.gz" > "$T/mirror/SHA256SUMS"
check "a bad checksum fails" "$(run use 9.0.0)" "checksum mismatch"
release 9.1.0 9.0.9
check "an archive of another release fails" "$(run use 9.1.0)" "is not apksim 9.1.0"
check "and none of them changed the pin" "$(run use)" "apksim 8.0.0 (pinned"
XZ=1 release 9.3.0
check "takes the .tar.xz of a release that has one" "$(run use 9.3.0)" "Now using apksim 9.3.0"
check "and runs it" "$(run --version)" "stub 9.3.0: --version"
rm "$T/mirror/apksim-9.3.0-macos-arm64.tar.gz"; rm -rf "$HOME/.apksim-versions/9.3.0"
check "--check takes a release with the .tar.xz alone" "$(fixture "$INST/scripts/use.sh" "$INST" "$A" --check 9.3.0 2>&1; echo "done $?")" "done 0"
XZ=1 release 9.4.0; echo more >> "$T/mirror/apksim-9.4.0-macos-arm64.tar.xz"
check "a .tar.xz that is not the one listed fails" "$(run use 9.4.0)" "checksum mismatch"
release 8.0.0; run use 8.0.0 >/dev/null
# The agent's steps (VersionSwitch.java): each does its part only, with a code per reason.
U="$INST/scripts/use.sh"
step() { fixture "$U" "$INST" "$A" "$@" 2>&1 || echo "status $?"; }
check "--check takes a release" "$(step --check 9.1.0; echo "done $?")" "done 0"
check "--check without a server leaves it to the download" "$(APKSIM_DOWNLOAD_URL=http://127.0.0.1:9 step --check 7.7.7; echo "done $?")" "done 0"
check "--check refuses one that does not exist" "$(step --check 7.7.7)" "there is no release 7.7.7"
check "--check refuses an old one" "$(step --check 0.70.9)" "status 3"
check "--check refuses latest" "$(step --check latest.x)" "status 3"
check "--fetch of a missing release" "$(step --fetch 7.7.7)" "status 3"
check "--fetch without a server" "$(APKSIM_DOWNLOAD_URL=http://127.0.0.1:9 step --fetch 7.7.7)" "status 4"
check "--fetch of a bad archive" "$(step --fetch 9.1.0)" "status 5"
check "--pin of one not fetched" "$(step --pin 9.2.0)" "status 1"
release 9.2.0
step --fetch 9.2.0 >/dev/null
check "--fetch leaves the pin" "$(run use)" "apksim 8.0.0 (pinned"
check "--pin does not stop the agent" "$(step --pin 9.2.0)" "Now using apksim 9.2.0"
check "--pin pins" "$(run use)" "apksim 9.2.0 (pinned"
check "no download is left behind" "$(ls -A "$HOME/.apksim-versions" | grep -c download || true)" "0"
run use 8.0.0 >/dev/null
check "an old release is refused" "$(run use 0.70.9)" "before 0.71.0"
echo 0.70.0 > "$HOME/.apksim-versions/use"; mkdir -p "$HOME/.apksim-versions/0.70.0"
printf '#!/bin/bash\necho "stub 0.70.0: $*"\n' > "$HOME/.apksim-versions/0.70.0/apksim"; chmod +x "$HOME/.apksim-versions/0.70.0/apksim"
check "a pin made before the minimum is not run" "$(run --version)" "before 0.71.0"
check "but the installed one is" "$(run --version)" "apksim 1.0.0"
check "and use says so" "$(run use)" "is before 0.71.0 and not used"
release 0.71.0
check "the minimum itself is taken" "$(run use 0.71.0)" "Now using apksim 0.71.0"
check "and run" "$(run --version)" "stub 0.71.0: --version"
release 8.0.0; run use 8.0.0 >/dev/null
check "a bad version is refused" "$(run use ../x)" "is not a version"
check "a bad inspect value is refused" "$(run inspect maybe)" "status 2"
rm -rf "$HOME/.apksim-versions/8.0.0"
check "a missing pin falls back" "$(run --version)" "is missing"
check "goes back" "$(run use default)" "Now using apksim 1.0.0"
check "and the pin is gone" "$(run use)" "apksim 1.0.0 (installed)"
# The install's state folder (the launcher's STATE), and the pin in it: ignored.
mkdir -p "$SF"; echo 8.0.0 > "$SF/use"
check "a pin in the state folder is ignored" "$(run --version)" "1.0.0"

# All three Homebrew cask names (apksim, appsim, ipasim) honor pins and `use`.
release 8.0.0
for cask in apksim appsim ipasim; do
  CINST="$T/Caskroom/$cask/1.0.0/apksim-1.0.0-macos-arm64"
  mkdir -p "$CINST/scripts" "$CINST/work"
  cp apksim "$CINST/"; cp scripts/use.sh "$CINST/scripts/"; echo 1.0.0 > "$CINST/work/release"
  check "Caskroom/$cask shows installed" "$(fixture "$CINST/apksim" use 2>&1)" "apksim 1.0.0 (installed)"
  check "Caskroom/$cask pins release" "$(fixture "$CINST/apksim" use 8.0.0 2>&1)" "Now using apksim 8.0.0"
  check "Caskroom/$cask hands off to pin" "$(fixture "$CINST/apksim" --version 2>&1)" "stub 8.0.0: --version"
  check "Caskroom/$cask APKSIM_NO_PIN stays" "$(APKSIM_NO_PIN=1 fixture "$CINST/apksim" --version 2>&1)" "1.0.0"
  fixture "$CINST/apksim" use default >/dev/null
done
rm -rf "$HOME/.apksim-versions/8.0.0"

# install.sh links apksim, appsim, and ipasim, and preserves unrelated existing files.
if [[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]]; then
  IPREF="$T/install-prefix" IBIN="$T/install-bin"
  mkdir -p "$IPREF" "$IBIN"
  release 2.0.0
  out="$(fixture APKSIM_VERSION=2.0.0 APKSIM_PREFIX="$IPREF" APKSIM_BIN="$IBIN" bash ./install.sh 2>&1)"
  check "install.sh installs apksim 2.0.0" "$out" "Installed apksim 2.0.0"
  for cmd in apksim appsim ipasim; do
    check "install.sh links $cmd" "$(readlink "$IBIN/$cmd" 2>&1 || true)" "$IPREF/2.0.0/apksim"
  done
  # Put an unrelated file at ipasim and an unrelated symlink at appsim; upgrade must leave both alone.
  rm -f "$IBIN/ipasim" "$IBIN/appsim"
  echo "keep-me" > "$IBIN/ipasim"
  ln -s "/usr/bin/true" "$IBIN/appsim"
  release 2.1.0
  out="$(fixture APKSIM_VERSION=2.1.0 APKSIM_PREFIX="$IPREF" APKSIM_BIN="$IBIN" bash ./install.sh 2>&1)"
  check "install.sh upgrades apksim" "$(readlink "$IBIN/apksim")" "$IPREF/2.1.0/apksim"
  check "install.sh preserves unrelated file at ipasim" "$(cat "$IBIN/ipasim")" "keep-me"
  check "install.sh warns about ipasim collision" "$out" "leaving existing file"
  check "install.sh preserves unrelated symlink at appsim" "$(readlink "$IBIN/appsim")" "/usr/bin/true"
  check "install.sh warns about appsim collision" "$out" "leaving existing symlink"
fi

if [[ "$(uname -s)" == Darwin ]]; then
  # Just enough for a launch to reach the sandbox: an APK to name, and a client that starts no background training.
  : > "$T/app.apk"
  mkdir -p "$INST/work/runtime/lib" "$INST/work/lib"; printf '#!/bin/sh\n' > "$INST/work/runtime/apksim-client"; chmod +x "$INST/work/runtime/apksim-client"
  : > "$INST/work/runtime/lib/stand-in.jar"
  mkdir -p "$HOME/.apksim-versions"
  out="$(fixture APKSIM_STANDBY=0 APKSIM_SANDBOX_TEST='
    : > "$HOME/Library/Application Support/apksim/probe" && echo state-writable
    echo 8.0.0 > "$HOME/.apksim-versions/use" || echo pin-refused
    mkdir "$HOME/.apksim-versions/8.0.0" || echo release-refused' "$A" "$T/app.apk" 2>&1 || true)"
  check "the sandbox writes the state folder" "$out" "state-writable"
  check "the sandbox cannot write the pin" "$out" "pin-refused"
  check "the sandbox cannot add a release" "$out" "release-refused"
fi
exit "$fails"
