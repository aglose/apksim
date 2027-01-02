#!/bin/bash
# The BuildKit builder ci.yml's image builds use, made once a job (a second call finds it), and with CACHE_REF the pull
# and unpacking of the layers cached there: work that can go on while scripts/build.sh compiles the runtime
# (.github/actions/linux-build's `while-compiling`), so that the image build after it starts with them.
#   GH_TOKEN=... scripts/ci-builder.sh [CACHE_REF [ARCH]]
# What docker/setup-buildx-action did, on host networking: the cached layers' keys include it (docker-build.sh).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if ! docker buildx inspect apksim-ci >/dev/null 2>&1; then
  [[ -z "${GH_TOKEN:-}" ]] || echo "$GH_TOKEN" | docker login ghcr.io -u "${GITHUB_ACTOR:-ci}" --password-stdin || true
  docker buildx create --name apksim-ci --driver docker-container --driver-opt network=host \
    --buildkitd-flags '--allow-insecure-entitlement network.host' --use --bootstrap
fi
[[ -z "${1:-}" ]] || "$ROOT/scripts/docker-build.sh" --prefetch --platform "linux/${2:-amd64}" --cache-from "type=registry,ref=$1"
