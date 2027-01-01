#!/usr/bin/env bash
# Only these files go to Docker. Neither the checkout nor any credentials enter the build context.
set -euo pipefail
cd "$(dirname "$0")"
ctx=$(mktemp -d)
trap 'rm -rf "$ctx"' EXIT
cp Dockerfile gateway.py "$ctx/"
curl -fsSL --retry 3 https://github.com/aglose/apksim/releases/download/v0.95.0/apksim-testapp-0.95.0.apk -o "$ctx/sample.apk"
curl -fsSL --retry 3 https://files.pythonhosted.org/packages/fa/a8/5b41e0da817d64113292ab1f8247140aac61cbf6cfd085d6a0fa77f4984f/websockets-15.0.1-py3-none-any.whl -o "$ctx/websockets.whl"
cd "$ctx"
shasum -a 256 -c - <<'SUMS'
02fbc512062428d709cb832311584fe75cff9853bb33df1f6934af480bbcddc2  sample.apk
f7a866fbc1e97b5c617ee4116daaa09b722101d4a3c170c787450ba409f9736f  websockets.whl
SUMS
docker build --platform linux/amd64 -t "${1:?supply an image tag}" .
