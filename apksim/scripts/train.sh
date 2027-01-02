#!/bin/bash
# Records which classes a launch touches and builds the JVM ahead-of-time cache from them.
# The cache holds the framework only, so it works for every APK. Rebuild it after changing the runtime.
# Usage: train.sh [--headless] [APK]. --headless trains without opening a window (an installed release trains in the
# background on its first launch, see the launcher). Exits 1 when the cache was not built, 3 when only the trained
# APK's own is missing (at the end).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# This install's own cache: a pin set while it trains must not hand its stages to another release (apksim use).
export APKSIM_NO_PIN=1
HEADLESS=()
if [[ "${1:-}" == --headless ]]; then HEADLESS=(--headless); shift; fi
# --background: started by the launcher on a launch (see there), which may happen at every launch while offline.
BACKGROUND=""
if [[ "${1:-}" == --background ]]; then BACKGROUND=1; shift; fi
# Where the launcher keeps its state (see "STATE" there): work/ in a checkout; for an installed release ~/Library/Application
# Support/apksim on a Mac (a space in it: every use below is quoted), $XDG_STATE_HOME/apksim (else ~/.local/state/apksim) elsewhere.
if [[ -n "${APKSIM_HOME:-}" ]]; then STATE="$APKSIM_HOME"
elif [[ -f "$ROOT/work/release" ]]; then
  if [[ "$(uname -s)" == Darwin ]]; then STATE="$HOME/Library/Application Support/apksim"
  else STATE="${XDG_STATE_HOME:-$HOME/.local/state}/apksim"; fi
else STATE="$ROOT/work"; fi
mkdir -p "$STATE"
# A minimal Linux has coreutils' sha256sum and no shasum (Perl's); a Mac has shasum.
sha256() { if command -v shasum >/dev/null; then shasum -a 256 "$1"; else sha256sum "$1"; fi; }
# A failed training (the test app download, or a stage: train.failed) is tried again from a launch at most once an hour; apksim --train always.
if [[ -n "$BACKGROUND" && -n "$(find "$STATE/train.failed" -mmin -60 2>/dev/null)" ]]; then
  echo "train.sh: the training failed less than an hour ago (see train.log); not trying again yet (apksim --train does)" >&2
  exit 0
fi
# Default: the test app as built here, else the released one (scripts/setup.sh fetches it into a checkout; an
# installed release downloads it below, once).
APK="${1:-$ROOT/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk}"
[[ $# -eq 0 && ! -f "$APK" && -f "$ROOT/work/testapp.apk" ]] && APK="$ROOT/work/testapp.apk"
# A git worktree has no build outputs of its own: the test app the main checkout built or fetched does as well (the
# cache holds the framework only).
if [[ $# -eq 0 && ! -f "$APK" && ! -f "$ROOT/work/release" ]]; then
  COMMON="$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"
  MAIN="${COMMON%/.git}"
  if [[ -n "$COMMON" && "$MAIN" != "$COMMON" && "$MAIN" != "$ROOT" ]]; then
    for f in "$MAIN/apksim/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk" "$MAIN/apksim/work/testapp.apk" "$MAIN/testapks/composeapp/app/build/outputs/apk/debug/app-debug.apk" "$MAIN/work/testapp.apk"; do
      [[ -f "$f" ]] && { APK="$f"; break; }
    done
  fi
fi
RELEASE_APK=""
if [[ $# -eq 0 && ! -f "$APK" && -f "$ROOT/work/release" && -f "$ROOT/work/testapp.sha256" ]]; then
  VERSION="$(cat "$ROOT/work/release")"
  RELEASE_APK="$STATE/testapp-$VERSION.apk"
  APK="$RELEASE_APK"
fi
# Training runs its launches outside the sandbox (the record stage writes where an app may not), so nothing it reads
# or writes may be a file an app could have put there: a link planted in STATE is removed before it is written through.
for f in "$STATE/train.pid" "$STATE/train-record.log" "$STATE/train-create.log"; do [[ -L "$f" ]] && rm -f "$f"; done
# One training at a time per state folder: the launcher reads train.pid before starting one.
if ! (set -C; echo $$ > "$STATE/train.pid") 2>/dev/null; then
  OTHER="$(cat "$STATE/train.pid" 2>/dev/null || true)"
  if [[ -n "$OTHER" ]] && kill -0 "$OTHER" 2>/dev/null; then
    echo "train.sh: already training (pid $OTHER)" >&2; exit 1
  fi
  echo $$ > "$STATE/train.pid"
fi
# This trainer's own files, so that two trainers (a stale train.pid taken over by two launches at once) cannot
# clobber or delete each other's output: each builds a whole cache and renames it into place. The pid file is
# removed only by its owner.
CONF="$STATE/app.aotconf.$$"
NEW="$STATE/app.aot.new.$$"
REL="$STATE/app.aot.release.$$"
DL="$STATE/testapp.download.$$"
trap 'rm -f "$CONF" "$NEW" "$REL" "$DL"; [[ "$(cat "$STATE/train.pid" 2>/dev/null)" == "$$" ]] && rm -f "$STATE/train.pid"; true' EXIT
# An installed release does not ship the test app (22 MB of its download): the first training fetches it from the
# release, checked against the hash the release carries (work/testapp.sha256), and keeps it in STATE.
# APKSIM_DOWNLOAD_URL points at a mirror or a local folder (file://), as for install.sh.
# A kept one is checked too, each time: training runs it outside the sandbox, so one an app replaced is fetched again.
if [[ -n "$RELEASE_APK" && -f "$RELEASE_APK" ]] \
    && [[ "$(sha256 "$RELEASE_APK" | cut -d' ' -f1)" != "$(tr -d ' \n' < "$ROOT/work/testapp.sha256")" ]]; then
  echo "train.sh: $RELEASE_APK does not match the release's test app; fetching it again" >&2
  rm -f "$RELEASE_APK"
fi
if [[ -n "$RELEASE_APK" && ! -f "$RELEASE_APK" ]]; then
  URL="${APKSIM_DOWNLOAD_URL:-https://github.com/aglose/apksim/releases/download/v$VERSION}/apksim-testapp-$VERSION.apk"
  WANT="$(tr -d ' \n' < "$ROOT/work/testapp.sha256")"
  echo "train.sh: downloading the test app the startup cache is trained on (once): $URL" >&2
  if ! curl -fsSL --connect-timeout 10 --max-time 600 -o "$DL" "$URL"; then
    echo "train.sh: could not download the test app; the startup cache is not built. apksim works without it." >&2
    echo "train.sh: a launch tries again in an hour, or run apksim --train (apksim --train APP.apk trains offline on any APK)" >&2
    touch "$STATE/train.failed"; exit 1
  fi
  GOT="$(sha256 "$DL" | cut -d' ' -f1)"
  if [[ "$GOT" != "$WANT" ]]; then
    echo "train.sh: checksum mismatch for the downloaded test app (got $GOT, expected $WANT); not used" >&2
    touch "$STATE/train.failed"; exit 1
  fi
  for old in "$STATE"/testapp-*.apk; do [[ -e "$old" ]] && rm -f "$old"; done
  mv -f "$DL" "$RELEASE_APK"
fi
if [[ ! -f "$APK" ]]; then
  echo "train.sh: no APK to train on: $APK does not exist" >&2
  [[ -n "$BACKGROUND" ]] && touch "$STATE/train.failed"
  echo "train.sh: build the test app (./gradlew :app:assembleDebug in testapks/composeapp), run scripts/fetch-testapp.sh, or pass an APK: train.sh [--headless] APP.apk" >&2
  exit 1
fi
rm -f "$STATE/train.failed"
# On macOS the stages run in a folder of their own in the home folder, which apps' sandboxes may not write (they may
# write STATE): its own copy of the APK (checked again, for a release), and a class cache, extracted libraries and
# resource table made fresh, not ones an app could have planted in STATE/cache. Its class cache and resource table go
# to STATE after, as before. Elsewhere (Linux: no sandbox) the stages use STATE as they always did.
ORIG_APK="$APK"
TS="$STATE"
if [[ "$(uname -s)" == Darwin ]]; then
  # A training killed outright (SIGKILL, power loss) leaves its folder: those over a day old go.
  find "$HOME" -maxdepth 1 -type d -name '.apksim-train.??????' -mmin +1440 -exec rm -rf {} + 2>/dev/null || true
  TS="$(mktemp -d "$HOME/.apksim-train.XXXXXX")"
  trap 'rm -f "$CONF" "$NEW" "$REL" "$DL" "$STATE/app.aot.new.$$" "$STATE/app.aot.root.$$"; rm -rf "$TS"; [[ "$(cat "$STATE/train.pid" 2>/dev/null)" == "$$" ]] && rm -f "$STATE/train.pid"; true' EXIT
  cp "$APK" "$TS/train.apk"; APK="$TS/train.apk"
  if [[ -n "$RELEASE_APK" && "$(sha256 "$APK" | cut -d' ' -f1)" != "$(tr -d ' \n' < "$ROOT/work/testapp.sha256")" ]]; then
    echo "train.sh: the test app changed while training started; not used" >&2
    [[ -n "$BACKGROUND" ]] && touch "$STATE/train.failed"
    exit 1
  fi
  CONF="$TS/app.aotconf"; NEW="$TS/app.aot.new"
fi
# Each stage keeps its output, and a failure says which stage and where to look, rather than ending silently.
stage() {
  local name="$1"; shift
  if ! APKSIM_NOCACHE=1 APKSIM_HOME="$TS" "$ROOT/apksim" "$@" > "$STATE/train-$name.log" 2>&1 || [[ "$name" == create && ! -s "$NEW" ]]; then
    echo "train.sh: the $name stage failed; see $STATE/train-$name.log" >&2
    # Not started again beside every launch: a launch tries again in an hour (apksim --train at once).
    [[ -n "$BACKGROUND" ]] && touch "$STATE/train.failed"
    tail -5 "$STATE/train-$name.log" >&2
    exit 1
  fi
}
# Where launches map the cache (the launcher's -XX:ArchiveRelocationMode=0: mapped there, its pages need no rewriting
# and stay shared file pages; anywhere else costs each process ~45 MB). The JDK's default, 32 GB, is inside the range
# macOS spreads malloc's regions and the Java heap over, and was taken in most launches; nothing is placed near 16 TB
# (64 of 64 launches mapped there, macOS 26.1). On Linux the default stands: the JVM puts the heap below it and the
# kernel everything else near the top of the address space (60 of 60 launches in the two images). APKSIM_AOT_BASE overrides.
AOT_BASE="${APKSIM_AOT_BASE:-}"
[[ -z "$AOT_BASE" && "$(uname -s)" == Darwin ]] && AOT_BASE=0x100000000000
# Seed the temp cache's translated class packs and fontmap from STATE when present, then run a pre-warm pass so
# `stage record` hits 100% cached classes and fontmap without archiving ASM/ClassTranslator/MethodTranslator/DexFile
# or fonts.xml XML/SharedMemory classes into every process's RW.
if [[ "$TS" != "$STATE" ]]; then
  mkdir -p "$TS/cache"
  for sub in classes framework; do
    if [[ -d "$STATE/cache/$sub" && ! -L "$STATE/cache/$sub" ]]; then
      /bin/cp -Rc "$STATE/cache/$sub" "$TS/cache/$sub" 2>/dev/null || cp -R "$STATE/cache/$sub" "$TS/cache/$sub" 2>/dev/null || true
    fi
  done
fi
stage prewarm --jvm -XX:TieredStopAtLevel=1 --jvm -Dapksim.mappedClassPath=false --jvm -Dapksim.exitAfterSettleMs=700 "${HEADLESS[@]+"${HEADLESS[@]}"}" "$APK"
stage record --jvm -XX:AOTMode=record --jvm "-XX:AOTConfiguration=$CONF" --jvm -XX:TieredStopAtLevel=1 --jvm -Dapksim.mappedClassPath=false "${HEADLESS[@]+"${HEADLESS[@]}"}" --exit-after-first-frame "$APK"
stage create --jvm -XX:AOTMode=create --jvm "-XX:AOTConfiguration=$CONF" --jvm "-XX:AOTCache=$NEW" --jvm -Dapksim.mappedClassPath=false ${AOT_BASE:+--jvm "-XX:SharedBaseAddress=$AOT_BASE"} "${HEADLESS[@]+"${HEADLESS[@]}"}" --exit-after-first-frame "$APK"
# Into place by rename, so running instances keep the cache they mapped; the root last, as launches check it. From the
# private folder, a copy beside it first (another volume than the home folder is possible with APKSIM_HOME).
if [[ "$TS" != "$STATE" ]]; then
  cp "$NEW" "$STATE/app.aot.new.$$" || { echo "train.sh: could not copy the startup cache into $STATE" >&2; exit 1; }
  NEW="$STATE/app.aot.new.$$"
  # The test app's translated classes and the framework's resource table, so its next launch is warm, as before. Only
  # files STATE lacks (both are named by what they hold), each by rename: a running instance maps the table, and a
  # file copied over in place is truncated under it. Not through a link an app put in place of a folder.
  if [[ ! -L "$STATE/cache" ]]; then
    # (Either folder may be missing: a launch that translated nothing has no classes/. Not an error under pipefail.)
    { (cd "$TS/cache" 2>/dev/null && find classes framework -type f 2>/dev/null) || true; } | while IFS= read -r f; do
      d="$STATE/cache/$f"
      [[ -e "$d" || -L "$d" || -L "$(dirname "$d")" ]] && continue
      mkdir -p "$(dirname "$d")" && cp "$TS/cache/$f" "$d.train.$$" && mv -f "$d.train.$$" "$d" || rm -f "$d.train.$$"
    done || true
  fi
fi
mv -f "$NEW" "$STATE/app.aot"
# An installed release's cache is for that release too (the launcher compares app.aot.release with work/release).
# Written through a temp file rather than `cp`: work/release in a read-only install (Homebrew) is 0444, so a copied
# stamp would be read-only and the next training would fail to overwrite it.
if [[ -f "$ROOT/work/release" ]]; then cat "$ROOT/work/release" > "$REL"; else : > "$REL"; fi
mv -f "$REL" "$STATE/app.aot.release"
printf '%s' "$ROOT" > "$STATE/app.aot.root.$$" && mv -f "$STATE/app.aot.root.$$" "$STATE/app.aot.root"
ls -la "$STATE/app.aot"
# Build the per-APK Leyden AOT cache for the trained APK so its cold launches immediately map startup APK classes
# from clean shared file pages (dev.apksim.ApkAot); other APKs build theirs in the background after their first launch.
# Without it training ends with 3 (1: nothing was built). Not asked for by launches that use no such cache.
if [[ -z "$BACKGROUND" && "${APKSIM_APK_AOT:-1}" != 0 && "${APKSIM_FLAT_FRAMEWORK:-1}" != 0 && "$ORIG_APK" == *.apk ]]; then
  APKSIM_HOME="$STATE" "$ROOT/apksim" --build-apk-aot "$ORIG_APK" || {
    echo "train.sh: the startup cache is built, but not the one for $ORIG_APK (above); launches work without that one" >&2
    exit 3
  }
fi
