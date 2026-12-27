#!/bin/bash
# Offline WSL run. Only the screenshot and a log leave the namespaces.
# Never bind a writable host folder or expose the user's existing APK state.
set -euo pipefail
if [[ "$0" == /capture.sh ]]; then
  # Inside the namespace. The control socket is only reachable on private loopback.
  mkdir /tmp/home
  : > /tmp/log
  /opt/apksim/apksim --headless --gles on --control 7400 --no-defaults --no-autofill --timeout 100 /app.apk > /tmp/log 2>&1 &
  pid=$!
  trap 'cat /tmp/log >&2' EXIT
  for ((i=0; i<75; i++)); do
    if grep -q 'first-frame' /tmp/log; then
      python3 /opt/apksim/scripts/drive.py 7400 'wait 5000' "$@" 'shot /tmp/screen.png' activity quit >&2
      wait "$pid"
      test -s /tmp/screen.png
      cat /tmp/screen.png
      exit 0
    fi
    kill -0 "$pid" 2>/dev/null || exit 1
    sleep 1
  done
  exit 1
fi
dest=$1
shift
[[ $# -gt 0 && -f "$1" ]] || { echo 'Usage: apksim.ps1 wsl sandbox app.apk [control-command ...]' >&2; exit 2; }
command -v bwrap >/dev/null || { echo 'Install bubblewrap in WSL first.' >&2; exit 2; }
apk="$(realpath -- "$1")"
shift
out="$(mktemp -d ./apksim-result.XXXXXXXX)"
echo "Writing screen.png and run.log to $out"
# The appliance only needs system libraries and fonts, its own JDK and one APK.
# /mnt, /run, user profiles, WSL interop sockets and GPU devices stay outside.
if ! timeout 120 bwrap --unshare-all --unshare-user --disable-userns --die-with-parent --new-session --clearenv \
    --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/lib /lib --symlink usr/lib64 /lib64 \
    --ro-bind-try /etc/fonts /etc/fonts --ro-bind-try /etc/ld.so.cache /etc/ld.so.cache \
    --dev /dev --proc /proc --tmpfs /tmp --chdir /tmp \
    --ro-bind "$JAVA_HOME" /jdk --ro-bind "$dest/apksim" /opt/apksim/apksim \
    --ro-bind "$dest/scripts" /opt/apksim/scripts --ro-bind "$dest/work/runtime" /opt/apksim/work/runtime \
    --ro-bind "$dest/work/experimental" /opt/apksim/work/experimental --ro-bind "$dest/work/apksim.jar" /opt/apksim/work/apksim.jar \
    --ro-bind "$apk" /app.apk --ro-bind "$0" /capture.sh \
    --setenv HOME /tmp/home --setenv JAVA_HOME /jdk --setenv PATH /jdk/bin:/usr/bin:/bin \
    --setenv LANG C.UTF-8 --setenv APKSIM_HOME /tmp/state --setenv EGL_PLATFORM surfaceless \
    --setenv LIBGL_ALWAYS_SOFTWARE 1 --setenv LD_LIBRARY_PATH /opt/apksim/work/runtime \
    /bin/bash /capture.sh "$@" </dev/null > "$out/screen.png" 2> "$out/run.log"; then
  echo "Sandbox failed. See $out/run.log. No unsandboxed fallback." >&2
  exit 1
fi
test -s "$out/screen.png"
