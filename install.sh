#!/bin/bash
# Installs the latest apksim release (or APKSIM_VERSION) without Homebrew:
#   curl -fsSL https://raw.githubusercontent.com/aglose/apksim/main/install.sh | bash
# It downloads the release for Apple Silicon Macs, checks it against the release's SHA256SUMS, unpacks it into
# ~/.local/share/apksim/VERSION (APKSIM_PREFIX for another folder) and links ~/.local/bin/apksim (APKSIM_BIN) plus
# non-conflicting appsim and ipasim links to it.
# apksim keeps what it writes (caches, app data) in its state folder (~/Library/Application Support/apksim on a Mac,
# $XDG_STATE_HOME/apksim, else ~/.local/state/apksim, elsewhere; ~/.apksim before 0.99.0, which the droidsim CLI also
# uses: apksim moves its own files out of it once), and `apksim use`'s releases in ~/.apksim-versions. To uninstall,
# delete the install folder, those links in APKSIM_BIN, the state folder, and ~/.apksim-versions.
set -euo pipefail
REPO=aglose/apksim
PREFIX="${APKSIM_PREFIX:-$HOME/.local/share/apksim}"
BIN="${APKSIM_BIN:-$HOME/.local/bin}"
fail() { echo "install.sh: $*" >&2; exit 1; }

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || fail "apksim releases are for Apple Silicon Macs (on Linux, see docs/linux-docker.md)"
VERSION="${APKSIM_VERSION:-}"
if [[ -z "$VERSION" ]]; then
  VERSION="$(curl -fsSL "https://api.github.com/repos/$REPO/releases/latest" | sed -n 's/.*"tag_name": *"v\{0,1\}\([^"]*\)".*/\1/p' | head -1)"
  [[ -n "$VERSION" ]] || fail "could not find the latest release of $REPO"
fi
VERSION="${VERSION#v}"
NAME="apksim-$VERSION-macos-arm64"
BASE="${APKSIM_DOWNLOAD_URL:-https://github.com/$REPO/releases/download/v$VERSION}"  # a mirror, or a local test

mkdir -p "$PREFIX" "$BIN"
TMP="$(mktemp -d "$PREFIX/.download.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
echo "Downloading apksim $VERSION..."
# The checksums first: they say whether the release has the smaller .tar.xz (after 0.112.0).
curl -fsSL -o "$TMP/SHA256SUMS" "$BASE/SHA256SUMS"
ARCHIVE="$NAME.tar.gz"
if grep -q " \*\{0,1\}$NAME.tar.xz\$" "$TMP/SHA256SUMS"; then ARCHIVE="$NAME.tar.xz"; fi
curl -fL --progress-bar -o "$TMP/$ARCHIVE" "$BASE/$ARCHIVE"
(cd "$TMP" && grep " \*\{0,1\}$ARCHIVE\$" SHA256SUMS | shasum -a 256 -c -) >/dev/null \
  || fail "checksum mismatch for $ARCHIVE"
# macOS's own tar, which reads xz by itself: a GNU tar ahead of it on PATH needs an xz command.
/usr/bin/tar -xf "$TMP/$ARCHIVE" -C "$TMP"
# Only folders that are apksim installs (work/release marks one) are replaced or removed: APKSIM_PREFIX may be shared.
is_install() { [[ -f "$1/work/release" && -x "$1/apksim" ]]; }
if [[ -e "$PREFIX/$VERSION" ]] && ! is_install "$PREFIX/$VERSION"; then
  fail "$PREFIX/$VERSION exists and is not an apksim install; set APKSIM_PREFIX to another folder"
fi
OLD=()
for d in "$PREFIX"/*/; do
  d="${d%/}"
  [[ "$(basename "$d")" != "$VERSION" ]] && is_install "$d" && OLD+=("$d")
done
rm -rf "${PREFIX:?}/$VERSION"
mv "$TMP/$NAME" "$PREFIX/$VERSION"
ln -sfn "$PREFIX/$VERSION/apksim" "$BIN/apksim"
# Expose appsim and ipasim alongside apksim without overwriting an unrelated existing binary.
for alias in appsim ipasim; do
  target="$BIN/$alias"
  if [[ ! -e "$target" && ! -L "$target" ]]; then
    ln -s "$PREFIX/$VERSION/apksim" "$target"
  elif [[ -L "$target" ]]; then
    dest="$(readlink "$target")"
    if [[ "$dest" == "$PREFIX/"* || "$dest" == "apksim" || "$dest" == "$BIN/apksim" ]]; then
      ln -sfn "$PREFIX/$VERSION/apksim" "$target"
    else
      echo "install.sh: leaving existing symlink $target -> $dest untouched (remove it and re-run to link $alias)" >&2
    fi
  else
    echo "install.sh: leaving existing file $target untouched (remove it and re-run to link $alias)" >&2
  fi
done
# Earlier versions: stop their standbys (background JVMs that make launches warm), then remove them.
for d in "${OLD[@]+"${OLD[@]}"}"; do
  APKSIM_NO_PIN=1 "$d/apksim" --stop-standbys >/dev/null 2>&1 || true
  rm -rf "$d"
done

echo "Installed apksim $VERSION in $PREFIX/$VERSION"
if [[ "$PREFIX" == "$HOME/.local/share/apksim" && -f "$HOME/.apksim-versions/use" ]]; then
  echo "apksim is pinned to $(< "$HOME/.apksim-versions/use"), which it runs if that is 0.71.0 or later: apksim use default runs $VERSION"
fi
case ":$PATH:" in
  *":$BIN:"*) echo "Try:  apksim app.apk" ;;
  *) echo "Add $BIN to your PATH (for zsh: echo 'export PATH=\"$BIN:\$PATH\"' >> ~/.zshrc), then:  apksim app.apk" ;;
esac
echo "The first launch builds a startup cache in the background (1-2 minutes, once, downloading the 22 MB test app it"
echo "trains on); apksim --train builds it now."
