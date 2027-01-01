#!/bin/bash
# apksim use [X.Y.Z|latest|default]: which release this Mac runs. A web app that pins a version older or newer than the
# installed one needs no reinstall: the release is downloaded into ~/.apksim-versions and the installed launcher
# hands everything to it until another `use`. Homebrew's or install.sh's copy is left as it is.
# ~/.apksim-versions is not under ~/.apksim: apps' sandboxes may write that, and what is here runs unsandboxed.
# Usage (from the launcher): use.sh INSTALL_DIR LAUNCHER [X.Y.Z|latest|default]
# The beam agent (VersionSwitch.java: a web page's request its owner confirmed) runs the same steps one at a time, and
# ends itself: --check X.Y.Z (may it be used, does it exist), --fetch X.Y.Z (download and verify, change nothing), --pin X.Y.Z (use a
# fetched one, end the standbys). Exit codes it tells the page apart by: 3 not a release that can be used, 4 the
# download failed, 5 what was downloaded did not verify, 1 anything else.
set -euo pipefail
REPO=aglose/apksim
ROOT="$1" LAUNCHER="$2" WANT="${3:-}" STEP=all
case "$WANT" in --check|--fetch|--pin) STEP="${WANT#--}"; WANT="${4:-none}" ;; esac
VERSIONS="$HOME/.apksim-versions"
# The oldest release whose sandbox keeps an app from writing a Homebrew install of apksim (#693). The launcher does not
# hand off to an older pin either. Raise both when a later release closes something as serious.
MIN=0.71.0
too_old() { local a b; IFS=. read -r a b _ <<< "$1"; (( 10#$a == 0 && 10#$b < 71 )); }
fail() { local code=1; [[ "$1" =~ ^[0-9]$ ]] && { code="$1"; shift; }; echo "apksim use: $*" >&2; exit "$code"; }
# get URL FILE [CURL_OPTION...]: gives up on a server that stops sending. Fails with 3 when there is no such file, else 4.
get() {
  local url="$1" file="$2" http="" rc=0; shift 2
  http="$(curl -fL --connect-timeout 30 --speed-limit 1 --speed-time 60 "$@" -w '%{http_code}' -o "$file" "$url")" || rc=$?
  [[ $rc == 0 ]] && return 0
  [[ "$http" == 404 || $rc == 37 ]] && return 3  # 37: a file:// address (the checks' stand-in for GitHub)
  return 4
}

case "$ROOT" in
  */Caskroom/apksim/*|*/Caskroom/appsim/*|*/Caskroom/ipasim/*|"$HOME/.local/share/apksim/"*|"$HOME/.local/share/appsim/"*) ;;
  *) fail "works with a Homebrew or install.sh install, not $ROOT" ;;
esac
INSTALLED="$(< "$ROOT/work/release")"
PIN=""; [[ -f "$VERSIONS/use" ]] && PIN="$(< "$VERSIONS/use")"
[[ "$PIN" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || PIN=""

if [[ -z "$WANT" ]]; then
  if [[ -n "$PIN" ]] && too_old "$PIN"; then
    echo "apksim $INSTALLED (installed; the pinned $PIN is before $MIN and not used: apksim use default clears the pin)"
  elif [[ -n "$PIN" && -x "$VERSIONS/$PIN/apksim" ]]; then
    echo "apksim $PIN (pinned; installed: $INSTALLED; apksim use default goes back)"
  elif [[ -n "$PIN" ]]; then echo "apksim $INSTALLED (installed; the pinned $PIN is missing: apksim use $PIN fetches it)"
  else echo "apksim $INSTALLED (installed)"; fi
  exit 0
fi
if [[ "$WANT" == latest ]]; then
  WANT="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" | sed -n 's/.*"tag_name": *"v\{0,1\}\([^"]*\)".*/\1/p' | head -1)" || fail "could not find the latest release"
  [[ -n "$WANT" ]] || fail "could not find the latest release"
fi
[[ "$WANT" == default ]] && WANT="$INSTALLED"
WANT="${WANT#v}"
[[ "$WANT" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail 3 "'$WANT' is not a version (apksim use X.Y.Z|latest|default)"
[[ "$WANT" == "$INSTALLED" ]] || ! too_old "$WANT" || fail 3 "releases before $MIN cannot be used: their sandbox lets an app rewrite apksim"
DIR="$VERSIONS/$WANT"
NAME="apksim-$WANT-macos-arm64"
BASE="${APKSIM_DOWNLOAD_URL:-https://github.com/$REPO/releases/download/v$WANT}"
if [[ "$STEP" == check ]]; then
  # One that does not exist is refused before its owner is asked; any other trouble is the download's to report.
  if [[ "$WANT" != "$INSTALLED" && ! -x "$DIR/apksim" ]]; then
    get "$BASE/$NAME.tar.xz" /dev/null -sI --max-time 15 2>/dev/null || [[ $? != 3 ]] \
      || get "$BASE/$NAME.tar.gz" /dev/null -sI --max-time 15 2>/dev/null || [[ $? != 3 ]] || fail 3 "there is no release $WANT"
  fi
  exit 0
fi

# Download first, so a failure changes nothing.
[[ "$STEP" != pin || "$WANT" == "$INSTALLED" || -x "$DIR/apksim" ]] || fail "$WANT is not downloaded"
if [[ "$WANT" != "$INSTALLED" && ! -x "$DIR/apksim" ]]; then
  mkdir -p "$VERSIONS"
  TMP="$(mktemp -d "$VERSIONS/.download.XXXXXX")"
  trap 'rm -rf "$TMP"' EXIT
  echo "Downloading apksim $WANT..."
  BAR=(--progress-bar); [[ "$STEP" == all ]] || BAR=(-sS)
  download() {
    get "$BASE/$1" "$TMP/$1" "${@:2}" || case $? in
      3) fail 3 "could not download $WANT: no such release" ;;
      *) fail 4 "could not download $WANT (no network, or the server failed)" ;;
    esac
  }
  # The checksums first: they say whether the release has the smaller .tar.xz (after 0.112.0).
  download SHA256SUMS -sS
  ARCHIVE="$NAME.tar.gz"
  if grep -q " \*\{0,1\}$NAME.tar.xz\$" "$TMP/SHA256SUMS"; then ARCHIVE="$NAME.tar.xz"; fi
  download "$ARCHIVE" "${BAR[@]}"
  (cd "$TMP" && grep " \*\{0,1\}$ARCHIVE\$" SHA256SUMS | shasum -a 256 -c -) >/dev/null || fail 5 "checksum mismatch"
  # The system's own tar: macOS's reads xz by itself, a GNU tar ahead of it on PATH needs an xz command.
  /usr/bin/tar -xf "$TMP/$ARCHIVE" -C "$TMP" || fail 5 "the download of $WANT does not unpack"
  [[ -x "$TMP/$NAME/apksim" && "$(cat "$TMP/$NAME/work/release" 2>/dev/null)" == "$WANT" ]] || fail 5 "the download is not apksim $WANT"
  rm -rf "${DIR:?}"
  mv "$TMP/$NAME" "$DIR"
fi
[[ "$STEP" == fetch ]] && exit 0

# What runs now: its launcher ends it, below.
OLD="$LAUNCHER"; [[ -n "$PIN" && -x "$VERSIONS/$PIN/apksim" ]] && OLD="$VERSIONS/$PIN/apksim"

# The pin first: a page asking the agent while it is stopped then starts the new release, not the old one again.
mkdir -p "$VERSIONS"
if [[ "$WANT" == "$INSTALLED" ]]; then rm -f "$VERSIONS/use"
else echo "$WANT" > "$VERSIONS/use.$$.tmp" && mv "$VERSIONS/use.$$.tmp" "$VERSIONS/use"; fi

# End the beam agent, with its sessions (it ends itself after --pin), and warm-launch standbys.
[[ "$STEP" == pin ]] || APKSIM_NO_PIN=1 "$OLD" beam stop --force || echo "apksim use: the beam agent did not stop; quit it before using the page" >&2
APKSIM_NO_PIN=1 "$OLD" --stop-standbys >/dev/null 2>&1 || true
echo "Now using apksim $WANT. Reload the page."
