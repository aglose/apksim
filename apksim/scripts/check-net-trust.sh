#!/bin/bash
# Checks what is said of a server whose certificate comes from an authority the app does not trust (dev.apksim.net.TrustCheck,
# docs/internals/network.md "Certificate authorities"): one failure a request and the authority once in the log, directly, with
# the inspector, while recording and while a replay fetches; nothing with --network-trust or a trust store that has it.
# Needs work/apksim.jar (scripts/build.sh). Exits 1 on any failure.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
DIR="$(mktemp -d)"
FAILED=""
trap 'rm -rf "$DIR"' EXIT
for mode in direct record fetch trust store; do
  echo "== $mode"
  "$JDK/bin/java" -Dapksim.netCheckLoopback=true -cp "$ROOT/work/apksim.jar" dev.apksim.net.TrustCheck "$mode" "$DIR" || FAILED=1
done
[[ -z "$FAILED" ]]
