#!/bin/bash
# apksim gles [status|install [--accept-licence]|remove]: the OpenGL ES library that Flutter apps, native code's EGL and
# `--gles on` draw with on a Mac. It is ANGLE, which no apksim release carries: `install` fetches Google's build, two files
# out of the Android emulator's package (4 of its 420 MB, by range), after its user has accepted the licences.
# It goes to ~/.apksim-versions/gles. Not under apksim's state folder: apps' sandboxes may write that, and code is loaded
# from here. Handled ahead of a pinned release (`apksim use`): one that has this command finds the same copy, an older one
# does not look here, which `install` and `status` then say.
# Usage (from the launcher): gles.sh APKSIM_FOLDER [status|install|remove|dir]
# `dir` (scripts/compat.py) prints only the folder a launch would use. Exit codes: 1 no library, or the licences were not
# accepted, 2 usage, 4 the download failed, 5 what was downloaded is not what was tested.
set -euo pipefail
ROOT="$1"; shift
HERE="$HOME/.apksim-versions/gles"
VERSION=37.3.10
URL=https://dl.google.com/android/repository/emulator-darwin_aarch64-16970787.zip
LICENCES=https://dl.google.com/android/repository/repository2-3.xml
# FILE OFFSET PACKED_SIZE SIZE CRC-32 SHA-256, from scripts/gles-pin.py, which also checked Google's signature on both. The offsets are
# of the deflated data in the package. So no unzip or Python is needed, which a new Mac may not have.
FILES="libEGL.dylib 9342812 128680 517040 e2b95291 67440ac043a9ef02eb6855b68141be6f42410530fbc6855d9e6e854aebc512d0
libGLESv2.dylib 24842853 4025553 14248080 3f5d9c7c 7b213202a314b6c9aa70595b20e85f396869cc4111696112ba8c2364bcf77313"

fail() { local code="$1"; shift; echo "apksim gles: $*" >&2; exit "$code"; }
usage() { fail 2 "apksim gles [status | install [--accept-licence] | remove]"; }
[[ "$(uname -s)" == Darwin ]] || fail 2 "for Macs only: on Linux, OpenGL ES is Mesa's (docs: Linux and Docker)"

# The folders a launch looks in, the first with both files wins: as dev.apksim.gl.Gl.libraryDir (scripts/gles-check.py
# compares the two).
both() { [[ -f "$1/libEGL.dylib" && -f "$1/libGLESv2.dylib" ]]; }
find_dir() {
  local d
  for d in "${APKSIM_GLES_DIR:-}" "$ROOT/work/runtime/gles" "$HERE" \
      "${ANDROID_HOME:-${ANDROID_SDK_ROOT:-/nonexistent}}/emulator/lib64/gles_angle" "$HOME/Library/Android/sdk/emulator/lib64/gles_angle"; do
    if [[ -n "$d" ]] && both "$d"; then echo "$d"; return 0; fi
  done
  return 1
}
# Whether folder $1 has the pinned files.
pinned() {
  local name at packed size crc sha
  while read -r name at packed size crc sha; do
    [[ -f "$1/$name" && "$(shasum -a 256 < "$1/$name")" == "$sha "* ]] || return 1
  done <<< "$FILES"
}

status() {
  local dir
  if [[ -n "${APKSIM_GLES_DIR:-}" ]] && ! both "$APKSIM_GLES_DIR"; then
    echo "APKSIM_GLES_DIR is $APKSIM_GLES_DIR, which does not have both libEGL.dylib and libGLESv2.dylib: not used"
  fi
  if ! dir="$(find_dir)"; then
    echo "No OpenGL ES library (ANGLE) on this Mac: Flutter apps do not start. To get it, run: apksim gles install"
    return 1
  fi
  case "$dir" in
    "$HERE") if pinned "$dir"; then echo "ANGLE of Android emulator $VERSION, from apksim gles install: $dir"
             else echo "ANGLE from an earlier apksim gles install (this apksim was tested with Android emulator $VERSION's: apksim gles install): $dir"; fi ;;
    "${APKSIM_GLES_DIR:-}") echo "ANGLE from APKSIM_GLES_DIR: $dir" ;;
    "$ROOT"/*) echo "ANGLE from this copy of apksim: $dir" ;;
    *) echo "ANGLE from the Android SDK's emulator: $dir" ;;
  esac
  if [[ "$dir" != "$HERE" ]] && both "$HERE"; then echo "(not used: the one from apksim gles install, $HERE)"; fi
  if [[ "$dir" == "$HERE" ]]; then older_release; fi
}

angle_licence() { cat <<'TEXT'
Copyright (C) 2002-2013 The ANGLE Project Authors.
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

    Redistributions of source code must retain the above copyright
    notice, this list of conditions and the following disclaimer.

    Redistributions in binary form must reproduce the above
    copyright notice, this list of conditions and the following
    disclaimer in the documentation and/or other materials provided
    with the distribution.

    Neither the name of TransGaming Inc., Google Inc., 3DLabs Inc.
    Ltd., nor the names of their contributors may be used to endorse
    or promote products derived from this software without specific
    prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS
FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE
COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT,
INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING,
BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT
LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN
ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE
POSSIBILITY OF SUCH DAMAGE.
TEXT
}
# Both licences in full. Google's comes from the same place Android Studio and sdkmanager read it.
show_licences() {
  local sdk
  echo; echo "=== ANGLE (BSD 3-Clause) ==="; echo; angle_licence
  echo; echo "=== Android Software Development Kit License Agreement ($LICENCES) ==="; echo
  sdk="$(curl -fsSL --compressed --connect-timeout 30 --max-time 120 "$LICENCES" \
    | sed -n '/<license id="android-sdk-license"/,/<\/license>/p' \
    | sed -e 's/<[^>]*>//g' -e 's/&lt;/</g' -e 's/&gt;/>/g' -e 's/&quot;/"/g' -e "s/&apos;/'/g" -e 's/&amp;/\&/g')" || true
  if [[ -n "$sdk" ]]; then printf '%s\n' "$sdk"
  else echo "(could not be read from Google just now: https://developer.android.com/studio/terms)"; fi
  echo
}

# get URL OFFSET LENGTH FILE: those bytes. A server that would send the whole package instead is left at once.
get() {
  local rc=0 http
  http="$(curl -fL --connect-timeout 30 --speed-limit 1 --speed-time 60 --retry 2 --max-filesize "$3" -r "$2-$(($2 + $3 - 1))" \
    "${BAR[@]}" -w '%{http_code}' -o "$4" "$1")" || rc=$?
  if [[ $rc == 63 || ( $rc == 0 && "$http" == 200 ) ]]; then
    fail 4 "the server, or a proxy on the way, does not send parts of a file. Nothing was installed. The Android emulator has the same library: install it in Android Studio's SDK Manager"
  fi
  [[ $rc == 0 && "$(wc -c < "$4")" -eq "$3" ]] || fail 4 "the download failed (curl: $rc, HTTP ${http:-none}). Nothing was changed"
}
# little_endian HEX8: as four bytes.
little_endian() { printf "\\x${1:6:2}\\x${1:4:2}\\x${1:2:2}\\x${1:0:2}"; }

# fetch FOLDER: the pinned files into it.
fetch() {
  local name at packed size crc sha
  BAR=(-sS); [[ -t 2 ]] && BAR=(--progress-bar)
  while read -r name at packed size crc sha; do
    echo "Downloading $name..."
    get "$URL" "$at" "$packed" "$1/data" < /dev/null
    # What a package holds is a gzip file without its ends.
    { printf '\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\x03'; cat "$1/data"; little_endian "$crc"; little_endian "$(printf '%08x' "$size")"; } \
      | gzip -dc > "$1/$name" 2>/dev/null || true
    rm -f "$1/data"
  done <<< "$FILES"
  pinned "$1" || fail 5 "what was downloaded is not the build apksim was tested with. Nothing was changed"
}

install() {
  local accepted="" answer
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --accept-licence|--accept-license|--accept-licences|--accept-licenses) accepted=1 ;;
      *) usage ;;
    esac
    shift
  done
  if both "$HERE" && pinned "$HERE"; then echo "Already installed: ANGLE of Android emulator $VERSION, $HERE"; return 0; fi
  cat <<TEXT
ANGLE draws OpenGL ES on a Mac's Metal. Flutter apps need it, and so do other apps whose native code draws with
OpenGL ES. apksim does not include it. This downloads Google's build of it.

  From      $URL
            (two files of the Android emulator $VERSION's package)
  Size      4 MB to download, 15 MB on disk
  To        $HERE

  Licences  1. ANGLE: BSD 3-Clause (https://chromium.googlesource.com/angle/angle/+/main/LICENSE)
            2. The package it comes in: Android Software Development Kit License Agreement
               (https://developer.android.com/studio/terms). It lets you use the SDK only to develop apps for
               compatible Android devices, and not pass it on. Its open source parts are under their own licences (3.5).

TEXT
  if [[ -n "$accepted" ]]; then echo "Licences accepted with --accept-licence."
  elif [[ ! -t 0 ]]; then
    fail 1 "nothing was downloaded: nobody can accept the licences here, as this is not a terminal. Run apksim gles install in one. For your own CI, once you have read and accepted them: apksim gles install --accept-licence"
  else
    while true; do
      read -r -p "Do you accept both licences? (yes, no, or read to see them in full) " answer || answer=no
      case "$answer" in
        [Yy][Ee][Ss]) break ;;
        [Rr][Ee][Aa][Dd]) show_licences ;;
        *) fail 1 "not accepted: nothing was downloaded" ;;
      esac
    done
  fi

  mkdir -p "$HOME/.apksim-versions"
  TMP="$(mktemp -d "$HOME/.apksim-versions/.gles.XXXXXX")"  # beside its place: the move below is a rename
  trap 'rm -rf "$TMP"' EXIT
  mkdir "$TMP/new"
  fetch "$TMP/new"
  { echo "ANGLE's libEGL.dylib and libGLESv2.dylib, Google's build, unchanged, from the Android emulator $VERSION's package"
    echo "($URL). Installed by: apksim gles install"
    echo "The package's licence: https://developer.android.com/studio/terms. ANGLE's:"
    echo; angle_licence; } > "$TMP/new/LICENSE.txt"
  chmod 644 "$TMP"/new/*
  # An app that has an earlier copy open keeps it.
  [[ ! -e "$HERE" ]] || mv "$HERE" "$TMP/old"
  mv "$TMP/new" "$HERE"
  echo "Installed. Launch your app again. (apksim gles remove takes it away.)"
  older_release
}

# A release from before this command, pinned with `apksim use`, runs instead of this one and does not look in $HERE.
older_release() {
  local pin=""
  [[ -f "$HOME/.apksim-versions/use" ]] && { read -r pin < "$HOME/.apksim-versions/use" || true; }
  [[ -n "$pin" && -x "$HOME/.apksim-versions/$pin/apksim" && ! -e "$HOME/.apksim-versions/$pin/scripts/gles.sh" ]] || return 0
  echo "But this Mac runs apksim $pin (apksim use), which does not look there: run apksim use default, or set APKSIM_GLES_DIR=$HERE"
}

remove() {
  [[ $# == 0 ]] || usage
  if [[ -e "$HERE" ]]; then rm -rf "$HERE"; echo "Removed $HERE"
  else echo "Nothing to remove: $HERE does not exist"; fi
}

case "${1:-status}" in
  status) [[ $# -le 1 ]] || usage; status ;;
  install) shift; install "$@" ;;
  remove) shift; remove "$@" ;;
  dir) find_dir ;;
  *) usage ;;
esac
