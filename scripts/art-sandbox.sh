#!/bin/bash
# Sourced by the launcher for `--engine art` on a Mac. Its sandbox-exec profile (docs/internals/launch.md, "The ART
# sandbox"). Later rules win. The sandbox matches real paths in the disk's own letter case, which /bin/realpath prints.
# art_sandbox APK OPTION... reads the launcher's ROOT, STATE, JAVA, ART_WEBVIEW, NO_NET, CONTROL_TOKEN_FILE and TEST_APK.
# OPTIONs are the -D properties its option loop made. It sets ART_SANDBOX (the
# command in front of java) and ART_PROPS, and moves to /.

art_sandbox_die() { echo "apksim: $1" >&2; exit 2; }

# Bash 3 needs eval for numbered redirections. Only descriptor numbers go into its text.
art_exec() {
  # A descriptor that the caller left open would pass every rule above. Closed by the exec: one of them is this script.
  local e close=""
  for e in /dev/fd/*; do
    e="${e##*/}"
    [[ "$e" =~ ^[0-9]+$ && "$e" -gt 2 ]] && close="$close $e>&-"
  done
  eval 'exec "$@"'"$close"
}

# The real paths of files that exist, one per element of ART_REAL. One process for all of them.
art_real() {
  local p line
  for p in "$@"; do
    # What would end a string of the profile, or hide the rest of it. Nothing of a path is ever escaped.
    [[ "$p" != *[\"\\]* && "$p" != *$'\n'* && "$p" != *$'\r'* ]] || art_sandbox_die "the ART sandbox takes no path with a quote, backslash or line break: $p"
  done
  ART_REAL=()
  while IFS= read -r line; do ART_REAL+=("$line"); done < <(/bin/realpath -- "$@" 2>/dev/null)
  [[ ${#ART_REAL[@]} -eq $# ]] || art_sandbox_die "the ART sandbox cannot resolve one of: $*"
  for p in "${ART_REAL[@]}"; do  # a link can lead to such a name
    [[ "$p" != *[\"\\]* && "$p" != *$'\r'* ]] || art_sandbox_die "the ART sandbox takes no path with a quote, backslash or line break: $p"
  done
}

art_sandbox() {
  local apk="$1" e shot="" shot_name="" slots="" adb="" control="" replay="" java="$JAVA" ro="" rw="" i sdk pkg
  local -a files=()
  shift
  [[ -z "$apk" || "$apk" == /* ]] || apk="$PWD/$apk"
  for e in "$@"; do
    case "$e" in
      -Dapksim.screenshot=*) shot="${e#*=}" ;;
      -Dapksim.dataSlots=*) slots="${e#*=}" ;;
      -Dapksim.adb=*) adb=1 ;;
      -Dapksim.control=*) control=1 ;;
      -Dapksim.network=replay:*) replay=1; files+=("${e#*=replay:}") ;;
      -Dapksim.plugin.*=*) files+=("${e#*=}") ;;
    esac
  done
  [[ "$java" == */* ]] || java="$(type -P "$java")" || art_sandbox_die "no java on PATH"
  # Input files, each readable by itself. What is missing is the engine's to report.
  for e in "$apk" "${TEST_APK:-}" "${CONTROL_TOKEN_FILE:-}" "${APKSIM_ART_FFMPEG:-}"; do [[ -n "$e" ]] && files+=("$e"); done
  for i in "${!files[@]}"; do [[ -f "${files[i]}" ]] || unset "files[i]"; done
  # A new scratch folder: one that a killed launch with this PID left may hold links.
  [[ ! -L "$STATE/tmp" ]] || art_sandbox_die "$STATE/tmp is a link"
  if [[ -e "$STATE/tmp/$$" || -L "$STATE/tmp/$$" ]]; then rm -rf "${STATE:?}/tmp/$$"; fi
  mkdir -p "$STATE/tmp" ${control:+"$STATE/screenshots"} && mkdir -m 700 "$STATE/tmp/$$" || art_sandbox_die "cannot make $STATE/tmp/$$"
  trap 'rmdir "$STATE/tmp/$$" 2>/dev/null || true' EXIT
  if [[ -n "$shot" ]]; then
    [[ "$shot" == /* ]] || shot="$PWD/$shot"
    [[ ! -d "$shot" && ( ! -L "$shot" || -e "$shot" ) ]] || art_sandbox_die "--shot: cannot write $shot"
    shot_name="${shot##*/}"
    if [[ -e "$shot" ]]; then shot_name=""; else shot="${shot%/*}/"; mkdir -p "$shot" || art_sandbox_die "--shot: no folder $shot"; fi
  fi
  art_real "$HOME" "$ROOT" "$ROOT/work" "$STATE" "$java" "$PWD" ${shot:+"$shot"} ${files[@]+"${files[@]}"}
  local home="${ART_REAL[0]}" root="${ART_REAL[1]}" work="${ART_REAL[2]}" state="${ART_REAL[3]}" cwd="${ART_REAL[5]}"
  java="${ART_REAL[4]}"
  local jdk="${java%/bin/*}" n=6
  [[ -f "$jdk/lib/modules" ]] || art_sandbox_die "the ART sandbox needs the java of a JDK, got $java"
  JAVA="$java" STATE="$state"
  if [[ -n "$shot" ]]; then
    shot="${ART_REAL[6]}${shot_name:+/$shot_name}" n=7
    [[ "$shot_name" != *[\"\\]* && "$shot_name" != *$'\n'* && "$shot_name" != *$'\r'* ]] || art_sandbox_die "--shot: no quotes, backslashes or line breaks: $shot_name"
    # Naming a file lets the app write it. Never one of apksim's: nothing in an install, and only a picture elsewhere here.
    if [[ "$shot" == "$state/cache/"* || "$shot" == "$root/"* && "$shot" != "$state/"* && -f "$root/work/release" ||
          ( "$shot" == "$root/"* || "$shot" == "$state/"* ) && "$shot" != *.png ]]; then
      art_sandbox_die "--shot: $shot is among apksim's own files"
    fi
    rw="(allow file-write* (require-all (literal \"$shot\") (vnode-type REGULAR-FILE)))"
  fi
  for ((; n < ${#ART_REAL[@]}; n++)); do ro="$ro (literal \"${ART_REAL[n]}\")"; done
  if [[ -n "$adb" ]]; then  # apksigner.jar, for adb install
    for sdk in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}"; do
      [[ "$sdk" == /* && -d "$sdk/build-tools" ]] || continue
      art_real "$sdk/build-tools"
      ro="$ro (subpath \"${ART_REAL[0]}\")"
    done
  fi
  # A control client names its pictures: temporary folders and the state folder's own, not app data or scratch.
  [[ -z "$control" ]] || rw="$rw
(allow file-write* (require-all (regex #\"[.]png\$\") (vnode-type REGULAR-FILE) (require-any
  (subpath \"$state/screenshots\") (subpath \"$state/mcp-out\") (subpath \"$state/mcp-tmp\")
  (require-all (require-any (subpath \"/private/tmp\") (regex #\"^/private/var/folders/[^/]+/[^/]+/T/\"))
    (require-not (subpath \"$home\")) (require-not (subpath \"$root\")) (require-not (subpath \"$state\"))))))"
  # WebKit compiles the rules that keep a page offline in the user's temporary folder, whatever TMPDIR says.
  [[ -z "$ART_WEBVIEW" ]] || rw="$rw
(allow file-read* file-write* (require-all (vnode-type REGULAR-FILE)
  (regex #\"^/private/var/folders/[^/]+/[^/]+/T/(ContentRuleList|SerializedNFA)[^/]+\$\")))"
  local net="(deny network-outbound (remote unix-socket))
(allow network-outbound (remote unix-socket (path-literal \"/private/var/run/mDNSResponder\") (path-literal \"/private/var/run/syslog\")))"
  # Loopback too: the control and adb ports only accept. Accepting stays allowed, since no rule for inbound can tell Java's
  # 127.0.0.1 (::ffff:127.0.0.1 on an IPv6 socket) from every address.
  if [[ -n "${NO_NET:-}$replay" ]]; then
    net="(deny network-outbound)"
    # nsurlsessiond makes connections for other processes. WebKit fails without it, and has a network process of its own.
    [[ -n "$ART_WEBVIEW" ]] || net="$net
(deny mach-lookup (global-name-prefix \"com.apple.nsurlsession\"))"
  fi
  local profile="(version 1)(allow default)
(deny file-write*)
(deny file-read* (subpath \"/Users\") (subpath \"/Volumes\") (subpath \"$home\") (subpath \"$state\")
  (subpath \"/private/tmp\") (subpath \"/private/var/tmp\") (regex #\"^/private/var/folders/[^/]+/[^/]+/T(/|\$)\"))
(deny file-read* (subpath \"$root\") (subpath \"$work\"))
(allow file-read* (literal \"$root/art/jvm.options\") (literal \"$root/art/jvm-native.options\") (literal \"$root/art/jvm-c2.options\"))
(allow file-read* (subpath \"$jdk\") (subpath \"$work/runtime\") (literal \"$work/art.jar\") (literal \"$work/art.jsa\") (literal \"$work/art.options\")
  (literal \"$work/art-plugin.jar\") (literal \"$work/art-plugin-api.jar\") (literal \"$state/cache/cds/art.jsa\")$ro)
(allow file-read-metadata)
(deny file-read* (literal \"/dev/tty\") (regex #\"^/dev/ttys[0-9]+\$\"))
(deny file-ioctl (literal \"/dev/tty\") (regex #\"^/dev/ttys[0-9]+\$\"))
(allow file-read* file-write* (subpath \"$state/tmp/$$\"))
(allow file-write* (literal \"/dev/null\"))
(deny signal)
(allow signal (target same-sandbox))
(deny lsopen)
(deny appleevent-send)
(deny job-creation)
(deny user-preference-write)
(deny mach-lookup (global-name-prefix \"com.apple.metadata.mds\") (global-name \"com.apple.pasteboard.1\"))
$rw
$net"
  # The JVM reads its working folder, and that one may be denied. Names stay relative to where the launch began.
  cd /
  if [[ "$slots" =~ ^[a-z][a-z0-9]{0,15}$ && "$slots" != instance && -f "$apk" ]]; then
    # An app reads and writes its own package's slots. The package is in the APK, so a JVM in this sandbox, offline, says.
    pkg="$(art_exec /usr/bin/sandbox-exec -p "$profile
(deny network*)" "$JAVA" "@$ROOT/art/jvm.options" ${ART_ARCHIVE[@]+"${ART_ARCHIVE[@]}"} "-Djava.io.tmpdir=$state/tmp/$$" "-Duser.dir=$cwd" \
      -cp "$ROOT/work/art.jar" dev.apksim.art.Apk "$apk")" || art_sandbox_die "--data-slots: cannot read the package of $apk"
    [[ "$pkg" =~ ^[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)*$ ]] || art_sandbox_die "--data-slots: bad package name"
    mkdir -p "$state/cache/art-data/pkg-$pkg"
    art_real "$state/cache/art-data/pkg-$pkg"
    [[ "${ART_REAL[0]}" == "$state/cache/art-data/pkg-$pkg" ]] || art_sandbox_die "--data-slots: ${ART_REAL[0]} is not $pkg's own folder"
    profile="$profile
(allow file-read* file-write* (require-all (subpath \"${ART_REAL[0]}\") (vnode-type REGULAR-FILE) (regex #\"/$slots-[0-9]+[.](bin|lock|bin-[0-9]+[.]tmp)\$\")))"
  fi
  export TMPDIR="$state/tmp/$$"
  unset APKSIM_SECRETS_KEY_FILE
  ART_SANDBOX=(/usr/bin/sandbox-exec -p "$profile")
  ART_PROPS=("-Djava.io.tmpdir=$TMPDIR" "-Duser.dir=$cwd" -Dapksim.sandbox=true "-XX:ErrorFile=$TMPDIR/hs_err_pid%p.log")
}
