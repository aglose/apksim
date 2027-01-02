#!/bin/bash
# Packages the Linux image's own apksim as a tarball that runs without Docker: the launcher, the runtime and the JRE,
# copied out of a built image, so a tarball and the image of one version hold the same files and the Dockerfile's checks
# of the native libraries cover both. Nothing in the image is run: an arm64 image packages on an amd64 host.
# Usage: scripts/package-linux.sh IMAGE VERSION [OUTDIR] [--testapp APK]
#   e.g. scripts/docker-build.sh apksim:dev && scripts/package-linux.sh apksim:dev 0.0.0-dev
# Writes OUTDIR/apksim-VERSION-linux-ARCH.tar.gz (ARCH: x64 or arm64; default OUTDIR: dist) and prints its SHA-256.
# --testapp names the test app that ships beside the release: its hash goes in, and `apksim --train` without an APK
# downloads and checks it, as on a Mac. The startup cache is not in the tarball: it fits one folder, so it is built
# where the tarball is unpacked (docs/linux-docker.md "Without Docker").
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
usage() { echo "usage: package-linux.sh IMAGE VERSION [OUTDIR] [--testapp APK]" >&2; exit 2; }
fail() { echo "package-linux.sh: $*" >&2; exit 1; }
TESTAPP="" ARGS=()
while [[ $# -gt 0 ]]; do
  case "$1" in
    --testapp) [[ $# -ge 2 ]] || usage; TESTAPP="$2"; shift 2 ;;
    -*) usage ;;
    *) ARGS+=("$1"); shift ;;
  esac
done
[[ ${#ARGS[@]} -eq 2 || ${#ARGS[@]} -eq 3 ]] || usage
IMAGE="${ARGS[0]}" VERSION="${ARGS[1]}" OUTDIR="${ARGS[2]:-$ROOT/dist}"
[[ "$VERSION" =~ ^[0-9A-Za-z][0-9A-Za-z._-]*$ ]] || fail "not a version: $VERSION"
[[ -z "$TESTAPP" || -f "$TESTAPP" ]] || fail "no such file: $TESTAPP"
tar --version 2>/dev/null | grep -q 'GNU tar' || fail "needs GNU tar"

IMAGE_ARCH="$(docker image inspect -f '{{.Architecture}}' "$IMAGE")"
case "$IMAGE_ARCH" in
  amd64) ARCH=x64 ;;
  arm64) ARCH=arm64 ;;
  *) fail "$IMAGE is for $IMAGE_ARCH" ;;
esac
NAME="apksim-$VERSION-linux-$ARCH"
mkdir -p "$OUTDIR"
OUTDIR="$(cd "$OUTDIR" && pwd)"
STAGE="$(mktemp -d "$OUTDIR/stage.XXXXXX")"
CID=""
trap '[[ -z "$CID" ]] || docker rm "$CID" >/dev/null; rm -rf "$STAGE"' EXIT
D="$STAGE/$NAME"
CID="$(docker create --platform "linux/$IMAGE_ARCH" "$IMAGE")"
JRE="$(docker image inspect -f '{{range .Config.Env}}{{println .}}{{end}}' "$IMAGE" | sed -n 's/^JAVA_HOME=//p')"
[[ -n "$JRE" ]] || fail "$IMAGE sets no JAVA_HOME"
docker cp -q "$CID:/opt/apksim" "$D"
docker cp -q "$CID:$JRE" "$D/work/jre"

# What the image wrote for its own folder: the startup cache holds /opt/apksim's paths, and an install keeps its state
# in the user's state folder (work/release, below), not in work/.
rm -rf "$D"/work/app.aot* "$D"/work/cache "$D"/work/tmp "$D"/work/train*
for f in apksim LICENSE NOTICE THIRD-PARTY-NOTICES.md scripts/train.sh scripts/drive.py work/apksim.jar work/jre/bin/java \
         work/runtime/android-all-flat.jar work/runtime/libandroid_runtime.so work/runtime/librobolectric-nativeruntime.so \
         work/runtime/libelfloader.so work/runtime/icu/icudt.dat work/runtime/fonts/fonts.xml; do
  [[ -s "$D/$f" ]] || fail "$IMAGE has no $f"
done
[[ "$(sed -n 's/^JAVA_VERSION="\([0-9]*\).*/\1/p' "$D/work/jre/release")" == 24 ]] \
  || fail "$IMAGE's JRE is not 24 (the startup cache needs 24)"
python3 -I "$ROOT/scripts/notices.py" --package "$D" linux || fail "the package lacks a licence notice"
printf 'work/jre\n' > "$D/work/jdk.path"  # find_java in the launcher, relative to its folder
printf '%s\n' "$VERSION" > "$D/work/release"
if [[ -n "$TESTAPP" ]]; then sha256sum < "$TESTAPP" | cut -d' ' -f1 > "$D/work/testapp.sha256"; fi

TAR="$OUTDIR/$NAME.tar.gz"
GZ=(gzip -6)
if command -v pigz >/dev/null; then GZ=(pigz -6); fi
tar -C "$STAGE" --sort=name --owner=0 --group=0 --numeric-owner -cf - "$NAME" | "${GZ[@]}" -n > "$STAGE/out.tar.gz"
mv -f "$STAGE/out.tar.gz" "$TAR"
(cd "$OUTDIR" && sha256sum "$NAME.tar.gz")
du -h "$TAR" | cut -f1
