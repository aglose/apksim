#!/bin/bash
# Sourced by the launcher for `--engine art` on a Mac. Its sandbox-exec profile (docs/internals/launch.md, "The ART
# sandbox"). Later rules win. The sandbox matches real paths in the disk's own letter case, which /bin/realpath prints.
# art_sandbox APK OPTION... reads the launcher's ROOT, STATE, JAVA, ART_WEBVIEW, NO_NET, CONTROL_TOKEN_FILE, TEST_APK, ART_GLES and ART_RENDERER.
# OPTIONs are the -D properties its option loop made. It sets ART_SANDBOX (the
# command in front of java) and ART_PROPS, and moves to /.

art_sandbox_die() { echo "apksim: $1" >&2; exit 2; }

# Bash 3 needs eval for numbered redirections. Only descriptor numbers go into its text.
art_exec() {
  # Open descriptors bypass path checks. Close them on exec, including the descriptor for this script.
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
  local apk="$1" e shot="" shot_name="" trace="" trace_name="" rec="" rec_crash_dir="" slots="" adb="" adb_emu="" adb_server_port="5037" console_token="" control="" replay="" record="" fetch_out="" java="$JAVA" ro="" rw="" i sdk pkg
  local -a files=()
  local processes="" binder="" storage="" instrument="" bundles="" coverage="" movies="" skin="" skins_dir="" skins_shared=""
  shift
  [[ -z "$apk" || "$apk" == /* || "$apk" == http://* || "$apk" == https://* ]] || apk="$PWD/$apk"
  i=0
  for e in "$@"; do
    i=$((i + 1))
    [[ -z "${ART_JVM_ARG[i-1]:-}" ]] || continue
    case "$e" in
      -Dapksim.screenshot=*) shot="${e#*=}" ;;
      -Dapksim.trace=*) trace="${e#*=}" ;;
      -Dapksim.rec=*) rec="${e#*=}" ;;
      -Dapksim.rec.crashDir=*) rec_crash_dir="${e#*=}" ;;
      -Dapksim.dataSlots=*) slots="${e#*=}" ;;
      -Dapksim.processes=*) processes="${e#*=}" ;;
      -Dapksim.instrument=*) instrument=1 ;;
      -Dapksim.record.dir=*) movies="${e#*=}" ;;
      -Dapksim.bundles=*) bundles="${e#*=}" ;;
      -Dapksim.coverage.dir=*) coverage="${e#*=}" ;;
      -Dapksim.testOutputs=*) storage="${e#*=}" ;;
      -Dapksim.adb=emulator) adb=1; adb_emu=1 ;;
      -Dapksim.adb=*) adb=1 ;;
      -Dapksim.adbServerPort=*) [[ "${e#*=}" =~ ^[0-9]+$ ]] && (( 10#${e#*=} >= 1 && 10#${e#*=} <= 65535 )) && adb_server_port="${e#*=}" ;;
      -Dapksim.consoleTokenFile=*) console_token="${e#*=}" ;;
      -Dapksim.control=*) control=1 ;;
      -Dapksim.network=replay:*)
        replay=1
        files+=("${e#*=replay:}")
        [[ -f "${e#*=replay:}.secrets" && ! -L "${e#*=replay:}.secrets" ]] && files+=("${e#*=replay:}.secrets") ;;
      -Dapksim.network=record:*) record="${e#*=record:}" ;;
      -Dapksim.networkUnmatched=fetch:*) fetch_out="${e#*=fetch:}" ;;
      -Dapksim.downloadNetrc=true) [[ -f "$HOME/.netrc" ]] && files+=("$HOME/.netrc") ;;
      -Dapksim.camera=fake=*) files+=("${e#*=fake=}") ;;
      -Dapksim.mic=*)
        case "${e#*=}" in
          off|synthetic|live) ;;
          *) files+=("${e#*=}") ;;
        esac ;;
      -Dapksim.deviceProfile.*=*) files+=("${e#*=}") ;;
      -Dapksim.skin=*) [[ "${e#*=}" == off || -z "${e#*=}" ]] || skin=1 ;;
      -Dapksim.skinsDir=*) skins_dir="${e#*=}" ;;
      -Dapksim.skinsShared=*) skins_shared="${e#*=}" ;;
      -Dapksim.networkTrust=*) [[ "${e#*=}" == inline:* ]] || files+=("${e#*=}") ;;
      -Dapksim.experimental.gmsLocation=true) files+=("$ROOT/work/experimental/portable-fused.jar") ;;
      -Dapksim.experimental.gmsWearable=true) files+=("$ROOT/work/experimental/portable-wearable.jar") ;;
      -Dapksim.peer.*=*|-Dapksim.plugin.*=*|-Dapksim.watchfaceApk=*) files+=("${e#*=}") ;;
      -Dapksim.ble.*=*)
        case "${e#*=}" in
          battery|battery:*|heart-rate|heart-rate:*|'{'*|'['*) ;;
          *) files+=("${e#*=}") ;;
        esac ;;
    esac
  done
  [[ "$java" == */* ]] || java="$(type -P "$java")" || art_sandbox_die "no java on PATH"
  # Input files, each readable by itself. What is missing is the engine's to report.
  for e in "$apk" "${TEST_APK:-}" "${CONTROL_TOKEN_FILE:-}" "${APKSIM_ART_FFMPEG:-}" "${HEADERS_FILE:-}"; do [[ -n "$e" ]] && files+=("$e"); done
  [[ -z "${ART_GLES:-}" ]] || files+=("$ART_GLES/libEGL.dylib" "$ART_GLES/libGLESv2.dylib")
  for i in "${!files[@]}"; do [[ -f "${files[i]}" ]] || unset "files[i]"; done
  # Let the VM list a split folder and read its APKs, without granting access to unrelated files.
  if [[ -d "$apk" ]]; then
    files+=("$apk")
    for e in "$apk"/*.[aA][pP][kK] "$apk"/.*.[aA][pP][kK]; do
      [[ ! -L "$e" ]] || art_sandbox_die "a split APK cannot be a symbolic link: $e"
      [[ -f "$e" ]] || continue
      files+=("$e")
    done
  fi
  # A new scratch folder: one that a killed launch with this PID left may hold links.
  [[ ! -L "$STATE/tmp" ]] || art_sandbox_die "$STATE/tmp is a link"
  local keep_headers=""
  if [[ -n "${HEADERS_FILE:-}" && "$HEADERS_FILE" == "$STATE/tmp/$$/"* && -f "$HEADERS_FILE" && ! -L "$HEADERS_FILE" && ! -L "$STATE/tmp/$$" ]]; then
    keep_headers=1
  fi
  if [[ -z "$keep_headers" ]]; then
    if [[ -e "$STATE/tmp/$$" || -L "$STATE/tmp/$$" ]]; then rm -rf "${STATE:?}/tmp/$$"; fi
    mkdir -p "$STATE/tmp" ${control:+"$STATE/screenshots"} ${rec:+"$STATE/screenshots"} && mkdir -m 700 "$STATE/tmp/$$" || art_sandbox_die "cannot make $STATE/tmp/$$"
  else
    mkdir -p "$STATE/tmp" ${control:+"$STATE/screenshots"} ${rec:+"$STATE/screenshots"} || art_sandbox_die "cannot make $STATE/tmp"
  fi
  trap 'rmdir "$STATE/tmp/$$" 2>/dev/null || true' EXIT
  # The one file for the engine's record of a crash (CrashRecord), below. Without the folder there is no record.
  [[ -d "$STATE/cache/crashes" ]] || mkdir -p "$STATE/cache/crashes" 2>/dev/null || true
  if [[ -n "$shot" ]]; then
    [[ "$shot" == /* ]] || shot="$PWD/$shot"
    [[ ! -L "$shot" && ( ! -e "$shot" || -f "$shot" ) ]] || art_sandbox_die "--shot: cannot write $shot"
    shot_name="${shot##*/}"
    if [[ -e "$shot" ]]; then shot_name=""; else shot="${shot%/*}/"; mkdir -p "$shot" || art_sandbox_die "--shot: no folder $shot"; fi
  fi
  if [[ -n "$trace" ]]; then
    [[ "$trace" == /* ]] || trace="$PWD/$trace"
    [[ ! -L "$trace" && ( ! -e "$trace" || -f "$trace" ) ]] || art_sandbox_die "--trace: cannot write $trace"
    trace_name="${trace##*/}"
    if [[ -e "$trace" ]]; then trace_name=""; else trace="${trace%/*}/"; mkdir -p "$trace" || art_sandbox_die "--trace: no folder $trace"; fi
  fi
  art_real "$HOME" "$ROOT" "$ROOT/work" "$STATE" "$java" "$PWD" ${shot:+"$shot"} ${trace:+"$trace"} ${files[@]+"${files[@]}"}
  local home="${ART_REAL[0]}" root="${ART_REAL[1]}" work="${ART_REAL[2]}" state="${ART_REAL[3]}" cwd="${ART_REAL[5]}"
  java="${ART_REAL[4]}"
  local jdk="${java%/bin/*}" n=6
  [[ -f "$jdk/lib/modules" ]] || art_sandbox_die "the ART sandbox needs the java of a JDK, got $java"
  JAVA="$java" STATE="$state"
  if [[ -n "$shot" ]]; then
    shot="${ART_REAL[n]}${shot_name:+/$shot_name}" n=$((n + 1))
    [[ "$shot_name" != *[\"\\]* && "$shot_name" != *$'\n'* && "$shot_name" != *$'\r'* ]] || art_sandbox_die "--shot: no quotes, backslashes or line breaks: $shot_name"
    # Naming a file lets the app write it. Never one of apksim's: nothing in an install, and only a picture elsewhere here.
    if [[ "$shot" == "$state/cache/"* || "$shot" == "$root/"* && "$shot" != "$state/"* && -f "$root/work/release" ||
          ( "$shot" == "$root/"* || "$shot" == "$state/"* ) && "$shot" != *.png ]]; then
      art_sandbox_die "--shot: $shot is among apksim's own files"
    fi
    rw="(allow file-write* (require-all (literal \"$shot\") (vnode-type REGULAR-FILE)))"
  fi
  if [[ -n "$trace" ]]; then
    trace="${ART_REAL[n]}${trace_name:+/$trace_name}" n=$((n + 1))
    [[ "$trace_name" != *[\"\\]* && "$trace_name" != *$'\n'* && "$trace_name" != *$'\r'* ]] || art_sandbox_die "--trace: no quotes, backslashes or line breaks: $trace_name"
    if [[ "$trace" == "$state/cache/"* || "$trace" == "$root/"* && "$trace" != "$state/"* && -f "$root/work/release" ||
          ( "$trace" == "$root/"* || "$trace" == "$state/"* ) && "$trace" != *.perfetto-trace && "$trace" != *.pftrace ]]; then
      art_sandbox_die "--trace: $trace is among apksim's own files"
    fi
    rw="$rw
(allow file-write* (require-all (require-any (literal \"$trace\") (literal \"$trace.apksim-tmp\")) (vnode-type REGULAR-FILE)))"
  fi
  for ((; n < ${#ART_REAL[@]}; n++)); do ro="$ro (literal \"${ART_REAL[n]}\")"; done
  # --network record FILE and --network-unmatched fetch:OUT write only the named file and its atomic temp (plus .secrets for fetch).
  local out_kind out_path out_dir out_name out_real
  for out_kind in record fetch; do
    if [[ "$out_kind" == record ]]; then out_path="$record"; else out_path="$fetch_out"; fi
    [[ -n "$out_path" ]] || continue
    [[ "$out_path" == /* ]] || out_path="$cwd/$out_path"
    [[ ! -L "$out_path" && ( ! -e "$out_path" || -f "$out_path" ) ]] || art_sandbox_die "--network $out_kind: cannot write $out_path"
    out_name="${out_path##*/}"
    [[ "$out_name" != *[\"\\]* && "$out_name" != *$'\n'* && "$out_name" != *$'\r'* ]] || art_sandbox_die "--network $out_kind: invalid filename: $out_name"
    out_dir="${out_path%/*}"
    [[ -d "$out_dir" ]] || art_sandbox_die "--network $out_kind: no folder $out_dir"
    art_real "$out_dir"
    out_real="${ART_REAL[0]}/$out_name"
    if [[ "$out_real" == "$state/cache/"* || "$out_real" == "$work/runtime/"* || "$out_real" == "$work/lib/"* ||
          "$out_real" == "$state/autofill/"* || ( "$out_real" == "$root/"* && "$out_real" != "$state/"* && -f "$root/work/release" ) ||
          ( ( "$out_real" == "$root/"* || "$out_real" == "$state/"* ) && "$out_real" != *.har ) ]]; then
      art_sandbox_die "--network $out_kind: $out_real is among apksim's own files"
    fi
    rw="$rw
(allow file-read* file-write* (require-all (vnode-type REGULAR-FILE) (require-any (literal \"$out_real\") (literal \"$out_real.apksim-tmp\"))))"
    if [[ "$out_kind" == fetch ]]; then
      rw="$rw
(allow file-read* file-write* (require-all (vnode-type REGULAR-FILE) (require-any (literal \"$out_real.secrets\") (literal \"$out_real.secrets.apksim-tmp\"))))"
    fi
  done
  if [[ -n "$skin" ]]; then
    local -a sdirs=()
    local sd="${skins_dir:-$HOME/.apksim/skins}"
    [[ -n "$sd" && -d "$sd" ]] && sdirs+=("$sd")
    if [[ -n "$skins_shared" ]]; then
      local IFS=:
      for sd in $skins_shared; do [[ -n "$sd" && -d "$sd" ]] && sdirs+=("$sd"); done
    fi
    for sd in ${sdirs[@]+"${sdirs[@]}"}; do
      art_real "$sd"
      sd="${ART_REAL[0]}"
      if [[ "$sd" != / && "$home/" != "$sd/"* && "$root/" != "$sd/"* && "$state/" != "$sd/"* && "$work/" != "$sd/"* && "$jdk/" != "$sd/"* ]]; then
        ro="$ro (subpath \"$sd\")"
      fi
    done
  fi
  if [[ -n "$rec_crash_dir" ]]; then
    [[ "$rec_crash_dir" == /* ]] || rec_crash_dir="$PWD/$rec_crash_dir"
    mkdir -p "$rec_crash_dir" || art_sandbox_die "--rec-crash-dir: cannot create $rec_crash_dir"
    art_real "$rec_crash_dir"
    rec_crash_dir="${ART_REAL[0]}"
    if [[ "$rec_crash_dir" == / || "$rec_crash_dir" == /private/tmp || "$rec_crash_dir" == /private/var/tmp || "$home/" == "$rec_crash_dir/"* || "$state/" == "$rec_crash_dir/"* || "$root/" == "$rec_crash_dir/"* ||
          "$work/" == "$rec_crash_dir/"* || "$jdk/" == "$rec_crash_dir/"* || "$rec_crash_dir" == "$jdk/"* ||
          "$rec_crash_dir/" == "$root/"* && ( "$rec_crash_dir/" != "$work/"* || -f "$root/work/release" ) ||
          "$rec_crash_dir/" == "$work/runtime/"* || "$rec_crash_dir/" == "$work/lib/"* || "$rec_crash_dir/" == "$state/cache/"* ||
          "$rec_crash_dir/" == "$state/autofill/"* ]]; then
      art_sandbox_die "use a dedicated --rec-crash-dir outside apksim's own files: $rec_crash_dir"
    fi
    rw="$rw
(allow file-read* file-write* (subpath \"$rec_crash_dir\"))"
  fi
  # Only the test invocation gets these grants. Resolve before cd /, and never grant a whole install,
  # state folder, checkout, home or filesystem because the output path names (or links to) one.
  if [[ -n "$instrument" ]]; then
    for e in "$bundles" "$coverage" "$movies" "$storage"; do
      [[ -n "$e" ]] || continue
      art_real "$e"
      e="${ART_REAL[0]}"
      if [[ "$e" == / || "$e" == /private/tmp || "$e" == /private/var/tmp || "$home/" == "$e/"* || "$state/" == "$e/"* || "$root/" == "$e/"* ||
            "$work/" == "$e/"* || "$jdk/" == "$e/"* || "$e" == "$jdk/"* ||
            "$e/" == "$root/"* && ( "$e/" != "$work/"* || -f "$root/work/release" ) ||
            "$e/" == "$work/runtime/"* || "$e/" == "$work/lib/"* || "$e/" == "$state/cache/"* ||
            "$e/" == "$state/autofill/"* ]]; then
        art_sandbox_die "use a dedicated test output folder outside apksim's own files: $e"
      fi
    done
    storage="${storage:-$state/cache/test-outputs}/googletest"
    if [[ "$storage" == "$state/cache/test-outputs/googletest" && ( -L "$state/cache" || -L "$state/cache/test-outputs" ) ]]; then
      art_sandbox_die "test storage must not be a link: $storage"
    fi
    mkdir -p "$storage" || art_sandbox_die "cannot create $storage"
    art_real "$storage"
    [[ "${ART_REAL[0]}" == "$storage" ]] || art_sandbox_die "test storage must not be a link: $storage"
    for e in "$bundles" "$coverage" "$movies" "$storage"; do
      [[ -n "$e" ]] || continue
      art_real "$e"
      rw="$rw
(allow file-read* file-write* (subpath \"${ART_REAL[0]}\"))"
    done
  fi
  if [[ -n "$adb" ]]; then  # apksigner.jar, for adb install
    for sdk in "${ANDROID_HOME:-}" "${ANDROID_SDK_ROOT:-}"; do
      [[ "$sdk" == /* && -d "$sdk/build-tools" ]] || continue
      art_real "$sdk/build-tools"
      ro="$ro (subpath \"${ART_REAL[0]}\")"
    done
  fi
  if [[ -n "$adb_emu" && -n "$console_token" ]]; then
    [[ "$console_token" == /* && ! -L "$console_token" ]] || art_sandbox_die "--adb emulator: invalid console token path: $console_token"
    local tok_name="${console_token##*/}" tok_dir="${console_token%/*}"
    [[ -n "$tok_name" && "$tok_name" != *[\"\\]* && "$tok_name" != *$'\n'* && "$tok_name" != *$'\r'* ]] || art_sandbox_die "--adb emulator: invalid console token name: $tok_name"
    [[ -d "${tok_dir:-/}" ]] || art_sandbox_die "--adb emulator: missing console token folder: ${tok_dir:-/}"
    art_real "${tok_dir:-/}"
    local tok_real="${ART_REAL[0]}"
    [[ "$tok_real" == / ]] && tok_real=""
    ro="$ro (literal \"$tok_real/$tok_name\")"
  fi
  # A control client names its pictures, traces, recordings and UI exports: temporary folders and the state folder's own.
  [[ -z "$control" ]] || rw="$rw
(allow file-write* (require-all (regex #\"([.](png|perfetto-trace|pftrace|apkrec|json|apksim-tmp)|/[.]apksim-(ui|rec)-[^/]+[.]tmp)\$\") (vnode-type REGULAR-FILE) (require-any
  (subpath \"$state/screenshots\") (subpath \"$state/mcp-out\") (subpath \"$state/mcp-tmp\")
  (require-all (require-any (subpath \"/private/tmp\") (regex #\"^/private/var/folders/[^/]+/[^/]+/T/\"))
    (require-not (subpath \"$home\")) (require-not (subpath \"$root\")) (require-not (subpath \"$state\"))))))"
  [[ -z "$rec" || -n "$control" ]] || rw="$rw
(allow file-write* (require-all (regex #\"([.]apkrec|/[.]apksim-rec-[^/]+[.]tmp)\$\") (vnode-type REGULAR-FILE) (subpath \"$state/screenshots\")))"
  # Metal's compiled shaders. Without them each launch compiles ANGLE's library again: seconds. macOS keeps them by the
  # identifier inside the program, here java's, so only that folder is writable. Files and folders only, no links. Not for
  # --renderer software, which opens no GPU. Without an identifier the launch goes on, with slow shaders.
  local ucache="" program=""
  if [[ "${ART_RENDERER:-}" != software ]]; then
    ucache="$(/usr/bin/getconf DARWIN_USER_CACHE_DIR 2>/dev/null)" || ucache=""
    program="$(LC_ALL=C /usr/bin/grep -aA1 -m1 '<key>CFBundleIdentifier</key>' "$java" 2>/dev/null)" || program=""
    program="${program##*<string>}"; program="${program%%</string>*}"
  fi
  ucache="${ucache%/}"
  [[ "$ucache" != /var/folders/* || "$ucache" == *[\"\\]* || -z "$program" || "$program" == .* || "$program" == *[!A-Za-z0-9._-]* ]] || rw="$rw
(allow file-write-create (require-all (literal \"/private$ucache/$program\") (vnode-type DIRECTORY)))
(allow file-write* (require-all (subpath \"/private$ucache/$program/com.apple.metal\")
  (require-any (vnode-type REGULAR-FILE) (vnode-type DIRECTORY))))"
  # WebKit compiles the rules that keep a page offline in the user's temporary folder, whatever TMPDIR says.
  [[ -z "$ART_WEBVIEW" ]] || rw="$rw
(allow file-read* file-write* (require-all (vnode-type REGULAR-FILE)
  (regex #\"^/private/var/folders/[^/]+/[^/]+/T/(ContentRuleList|SerializedNFA)[^/]+\$\")))"
  local net="(deny network-outbound (remote unix-socket))
(allow network-outbound (remote unix-socket (path-literal \"/private/var/run/mDNSResponder\") (path-literal \"/private/var/run/syslog\")))"
  # Loopback too: the control and adb ports only accept. Accepting stays allowed, since no rule for inbound can tell Java's
  # 127.0.0.1 (::ffff:127.0.0.1 on an IPv6 socket) from every address.
  local net_off="${NO_NET:-}"
  [[ -n "$replay" && -z "$fetch_out" ]] && net_off=1
  if [[ -n "$net_off" ]]; then
    net="(deny network-outbound)"
    [[ -z "$adb_emu" ]] || net="$net
(allow network-outbound (remote tcp \"localhost:$adb_server_port\"))"
    # nsurlsessiond makes connections for other processes. WebKit fails without it, and has a network process of its own.
    [[ -n "$ART_WEBVIEW" ]] || net="$net
(deny mach-lookup (global-name-prefix \"com.apple.nsurlsession\"))"
  fi
  # Binder normally uses loopback. Offline, permit only Unix domain sockets in this launch's private
  # folder. Keep names short even in deep checkouts (macOS sockaddr_un holds 104 bytes).
  if [[ "$processes" == declared && -n "$net_off" ]]; then
    binder="$(mktemp -d /private/tmp/apksim-binder.XXXXXXXX)" || art_sandbox_die "cannot create Binder directory"
    # Until exec, even a failed --data-slots manifest read must release this launch's directory.
    ART_BINDER="$binder"
    trap 'rmdir "$ART_BINDER" "$STATE/tmp/$$" 2>/dev/null || true' EXIT
    rw="$rw
(allow file-read* file-write* (subpath \"$binder\"))"
    net="$net
(allow network-outbound (remote unix-socket (path-prefix \"$binder/\")))"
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
(allow file-write* (require-all (literal \"$state/cache/crashes/art.txt\") (vnode-type REGULAR-FILE)))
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
  if [[ "$slots" =~ ^[a-z][a-z0-9]{0,15}$ && "$slots" != instance && ( -f "$apk" || -d "$apk" ) ]]; then
    # An app reads and writes its own package's slots. The package is in the APK, so a JVM in this sandbox, offline, says.
    # Only the package belongs on stdout. During a rebuild the JVM may warn that the old archive no longer fits.
    pkg="$(art_exec /usr/bin/sandbox-exec -p "$profile
(deny network*)" "$JAVA" '-Xlog:all=off:stdout' '-Xlog:all=warning:stderr' "@$ROOT/art/jvm.options" ${ART_ARCHIVE[@]+"${ART_ARCHIVE[@]}"} "-Djava.io.tmpdir=$state/tmp/$$" "-Duser.dir=$cwd" \
      -cp "$ROOT/work/art.jar" dev.apksim.art.Apk "$apk")" || art_sandbox_die "--data-slots: cannot read the package of $apk"
    [[ "$pkg" =~ ^[a-zA-Z0-9_]+(\.[a-zA-Z0-9_]+)*$ ]] || art_sandbox_die "--data-slots: bad package name"
    [[ ! -L "$state/cache" && ! -L "$state/cache/art-data" ]] || art_sandbox_die "--data-slots: linked cache folder"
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
  if [[ -n "$binder" ]]; then
    # exec keeps our PID. Children inherit it, so a failed child cannot remove its parent's directory.
    local inode
    inode="$(/usr/bin/stat -f %i "$binder")" || art_sandbox_die "cannot identify Binder directory"
    ART_PROPS+=("-Dapksim.art.binderDir=$binder" "-Dapksim.art.binderOwner=$$" "-Dapksim.art.binderInode=$inode")
  fi
}
