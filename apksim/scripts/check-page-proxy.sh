#!/bin/bash
# The proxy a WebView's pages reach the network through (issue 916, docs/internals/network.md "The page proxy"),
# without WebKit or Android: dev.apksim.net.PageProxyCheck drives it with the JDK's HTTP client and plain sockets
# against servers on this machine. Eight processes: nothing on, recording and rules, replaying that recording with the
# servers gone, a proxy of the JVM's, --no-network, an app that answers requests itself (shouldInterceptRequest), one without the INTERNET permission too, and requests that reach us without a connection of the page's (PageFetch). Needs work/apksim.jar (scripts/build.sh). Exits 1 on any failure.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
DIR="$(mktemp -d)"
FAILED=""
trap 'rm -rf "$DIR"' EXIT
run() {  # MODE [JVM OPTION...]
  local mode="$1"
  shift
  echo "== $mode"
  # The JDK's client sends no password for a CONNECT unless told that it may.
  "$JDK/bin/java" -Djdk.http.auth.tunneling.disabledSchemes= "$@" -cp "$ROOT/work/apksim.jar" dev.apksim.net.PageProxyCheck "$mode" "$DIR" || FAILED=1
}
run live -Dapksim.netCheckLoopback=true
run record -Dapksim.netCheckLoopback=true
run replay -Dapksim.netCheckLoopback=true
run proxied
run nonetwork
run asked -Dapksim.netCheckLoopback=true
run answered -Dapksim.netCheckLoopback=true
run fetched -Dapksim.netCheckLoopback=true
[[ -z "$FAILED" ]]
