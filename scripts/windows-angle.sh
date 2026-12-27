#!/bin/bash
# Install only the x64 EGL and GLES DLLs and their notices from Electron's prebuilt ANGLE.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p work/windows work/runtime/gles
archive=electron-v36.3.2-win32-x64.zip
if [[ ! -f work/windows/$archive ]]; then
  curl -fsSL --retry 3 "https://github.com/electron/electron/releases/download/v36.3.2/$archive" -o "work/windows/$archive"
fi
echo "5475dc725d50c9cee12c0d56e1fd093c3bad75e9dfafd9753fddc3a085532a37  work/windows/$archive" | sha256sum -c -
unzip -qoj "work/windows/$archive" libEGL.dll libGLESv2.dll LICENSE LICENSES.chromium.html -d work/runtime/gles
