#!/bin/bash
# ci-smoke.sh's inspect container finds this before Xvfb on PATH. First simulate a
# server that dies mid-reply. On retry, forward a real server's two writes with a
# gap wide enough to catch a reader that closes the pipe before the newline.
set -eu
[[ $1 == -displayfd ]]
echo "Xvfb stdout probe"
fd=$2
shift 2
if mkdir /tmp/xvfb-first 2>/dev/null; then
  printf 9 >&"$fd"
  echo "injected Xvfb startup failure" >&2
  exit 1
fi
exec /usr/bin/Xvfb -displayfd 3 "$@" 3> >(
  read -r number
  printf '%s' "$number" >&"$fd"
  sleep 0.1
  printf '\n' >&"$fd"
  touch /tmp/xvfb-reply-complete
)
