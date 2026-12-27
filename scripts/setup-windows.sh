#!/bin/bash
# Run from Git Bash with the Windows x64 JDK 24. No SDK, WSL, compiler for C, or Docker.
set -euo pipefail
export PATH="/usr/bin:$PATH"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
[[ "$OSTYPE" == msys* ]] || { echo 'Run setup-windows.sh in Git Bash on Windows.' >&2; exit 2; }
[[ "$ROOT" != *" "* ]] || { echo 'Choose a checkout without spaces for Robolectric.' >&2; exit 2; }
if [[ -z "${JAVA_HOME:-}" ]]; then echo 'Set JAVA_HOME to a Windows x64 JDK 24.' >&2; exit 2; fi
JAVA_HOME="$(cygpath -u "$JAVA_HOME")"
export JAVA_HOME
source scripts/jdk.sh
if [[ "$(jdk_major "$JDK")" != 24 ]] || ! grep -Eq '^OS_ARCH="(amd64|x86_64)"' "$JDK/release"; then
  echo 'The Android DLLs require the x64 Windows JDK 24.' >&2
  exit 2
fi
command -v unzip >/dev/null || { echo 'Install Git for Windows with unzip.' >&2; exit 2; }
# Use the project's wrapper and the same relocated libraries as build.sh on other hosts.
"$JDK/bin/java" -classpath testapks/composeapp/gradle/wrapper/gradle-wrapper.jar org.gradle.wrapper.GradleWrapperMain -q deps --console=plain
for a in work/lib/*.aar; do
  if [[ -e "$a" ]]; then unzip -p "$a" classes.jar > "${a%.aar}.jar"; fi
done
scripts/build.sh
scripts/prepare-windows.sh
echo 'Ready. Run ./apksim app.apk in Git Bash or .\apksim.ps1 native app.apk in PowerShell.'
