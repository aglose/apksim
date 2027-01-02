#!/bin/bash
# Sourced by the standalone engine's launcher and builds, run by art_jdk.py on Unix.
# Prefer a full JDK with the stable foreign API (SQLite), retaining 17+ for the core.
find_art_jdk() {
  local root="$1" saved="" home line fallback="" compiler
  # The compiler takes tens of megabytes for a few of an app's largest methods, which run about as well interpreted.
  # An older JDK does not know this command and prints its whole usage.
  ART_LIMIT=()
  ART_JDK="${APKSIM_JDK:-}"
  [[ -z "$ART_JDK" ]] || return 0
  # Installed releases have their own matched runtime. JAVA_HOME may point to a different JDK or a stub.
  if [[ -f "$root/work/release" && -x "$root/work/jre/bin/java" ]]; then
    ART_JDK="$root/work/jre" ART_LIMIT=("-XX:CompileCommand=MemLimit,dev.apksim.art.Compiled*::call,8m~stop")
    return 0
  fi
  if [[ -r "$root/work/jdk.path" ]]; then
    IFS= read -r saved < "$root/work/jdk.path" || true
    saved="${saved%$'\r'}"
    [[ -n "$saved" && "$saved" != /* ]] && saved="$root/$saved"
  fi
  for home in "${JAVA_HOME:-}" "$saved" "$root/work/jdk-24/Contents/Home" "$root/work/jdk-24" \
              /opt/homebrew/opt/openjdk/libexec/openjdk.jdk/Contents/Home \
              /usr/local/opt/openjdk/libexec/openjdk.jdk/Contents/Home installed; do
    if [[ "$home" == installed ]]; then
      # /usr/bin/javac on macOS is a stub. Its parent has no JNI headers.
      if [[ "$OSTYPE" == darwin* ]]; then
        home="$(/usr/libexec/java_home 2>/dev/null)" || continue
      else
        compiler="$(command -v javac)" || continue
        compiler="$(readlink -f "$compiler")" || continue
        home="${compiler%/bin/javac}"
      fi
    fi
    [[ -n "$home" && -x "$home/bin/java" && -x "$home/bin/javac" ]] || continue
    [[ -n "$fallback" ]] || fallback="$home"
    [[ -r "$home/release" ]] || continue
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ "$line" =~ ^JAVA_VERSION=\"([0-9]+) ]] || continue
      if (( BASH_REMATCH[1] >= 22 )); then ART_JDK="$home" ART_LIMIT=("-XX:CompileCommand=MemLimit,dev.apksim.art.Compiled*::call,8m~stop"); return 0; fi
      break
    done < "$home/release"
  done
  ART_JDK="$fallback"
}

# A CDS file names the jar's installed path and checks its timestamp. Use the protected cache
# (also used for the default engine's per-APK archives), never an @file supplied by writable state.
# Only the release's class list and jar go into the dump, never the app or the user's launch options.
art_package_archive() {
  local root="$1" cache="$2/cache/cds" stamp tmp
  [[ -z "${APKSIM_NOCACHE:-}" && ! -L "$2/cache" && ! -L "$cache" ]] || return 1
  stamp="$(/usr/bin/stat -L -f '%i_%z_%m' "$root/work/art.jar")" || return 1
  stamp="$root $stamp $(<"$root/work/release")"
  if [[ -s "$cache/art.jsa" && ! -L "$cache/art.jsa" && -f "$cache/art.jsa.root" &&
        "$(<"$cache/art.jsa.root")" == "$stamp" ]]; then return 0; fi
  mkdir -p "$cache" || return 1
  tmp="$(mktemp -d "$cache/art.XXXXXXXX")" || return 1
  # Keep the dump flags in sync with ClassArchive.java. Rename a complete file, even when two
  # first launches race or an older launch still has the previous archive mapped.
  if "$root/work/jre/bin/java" "@$root/art/jvm.options" -XX:SharedBaseAddress=0x100000000000 \
      -Xshare:dump '-Xlog:cds*=error' "-XX:SharedClassListFile=$root/work/art.classlist" \
      "-XX:SharedArchiveFile=$tmp/art.jsa" -cp "$root/work/art.jar" >/dev/null &&
      [[ -s "$tmp/art.jsa" ]] && printf '%s\n' "$stamp" > "$tmp/art.jsa.root" &&
      mv -f "$tmp/art.jsa" "$cache/art.jsa" && mv -f "$tmp/art.jsa.root" "$cache/art.jsa.root"; then
    rmdir "$tmp"
    return 0
  fi
  rm -rf "$tmp"
  echo "[apksim] art: could not create the class archive, starting without it" >&2
  return 1
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  find_art_jdk "$1"
  printf '%s\n' "$ART_JDK"
fi
