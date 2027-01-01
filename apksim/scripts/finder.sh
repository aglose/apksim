#!/bin/bash
# apksim finder install [--default] | remove | status: open .apk files from Finder (double-click or Open With).
# install makes ~/Applications/apksim Open.app, a small app that starts apksim on each file it is given (paths with
# spaces included) and lists it under Open With. It does NOT take over double-click: existing .apk associations stay
# unless --default is given (needs `duti`, brew install duti). The launch uses the saved options (apksim config).
# Usage (from the launcher): finder.sh LAUNCHER install|remove|status [--default]
set -euo pipefail
LAUNCHER="$1"; CMD="${2:-status}"; OPT="${3:-}"
APP="${APKSIM_FINDER_APP:-$HOME/Applications/apksim Open.app}"; ID=dev.apksim.opener
[[ "$APP" == *.app ]] || { echo "apksim finder: APKSIM_FINDER_APP must end in .app" >&2; exit 1; }
die() { echo "apksim finder: $*" >&2; exit 1; }
[[ "$(uname -s)" == Darwin ]] || die "macOS only"
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
case "$CMD" in
  install)
    [[ -z "$OPT" || "$OPT" == --default ]] || die "install [--default]"
    [[ "$LAUNCHER" == /* ]] || LAUNCHER="$PWD/$LAUNCHER"
    mkdir -p "$(dirname "$APP")"; rm -rf "$APP"
    # One launch per file; the path is quoted by AppleScript, so spaces and quotes survive.
    SCRIPT="$(mktemp -d)/open.applescript"
    cat > "$SCRIPT" <<AS
on open theFiles
	repeat with f in theFiles
		do shell script quoted form of "$LAUNCHER" & " " & quoted form of POSIX path of f & " >/dev/null 2>&1 &"
	end repeat
end open
on run
	display dialog "Open an .apk with this app: drop it on the icon, or choose Open With in Finder." buttons {"OK"} default button 1
end run
AS
    osacompile -o "$APP" "$SCRIPT"; rm -rf "$(dirname "$SCRIPT")"
    P="$APP/Contents/Info.plist"; PB=/usr/libexec/PlistBuddy
    "$PB" -c "Delete :CFBundleDocumentTypes" "$P" 2>/dev/null || true
    "$PB" -c "Add :CFBundleDocumentTypes array" -c "Add :CFBundleDocumentTypes:0 dict" \
      -c "Add :CFBundleDocumentTypes:0:CFBundleTypeName string Android package" \
      -c "Add :CFBundleDocumentTypes:0:CFBundleTypeRole string Viewer" \
      -c "Add :CFBundleDocumentTypes:0:LSHandlerRank string Alternate" \
      -c "Add :CFBundleDocumentTypes:0:CFBundleTypeExtensions array" \
      -c "Add :CFBundleDocumentTypes:0:CFBundleTypeExtensions:0 string apk" "$P"
    "$PB" -c "Set :CFBundleIdentifier $ID" "$P" 2>/dev/null || "$PB" -c "Add :CFBundleIdentifier string $ID" "$P"
    codesign --force --sign - "$APP" >/dev/null 2>&1 || true
    "$LSREG" -f "$APP"
    echo "installed $APP (Open With in Finder; double-click is unchanged)"
    if [[ "$OPT" == --default ]]; then
      command -v duti >/dev/null || die "--default needs duti (brew install duti); the app is installed without it"
      duti -s "$ID" .apk all || die "duti could not set the association"; echo "double-clicking .apk now opens apksim (apksim finder remove undoes it by removing the app)"
    fi ;;
  remove)
    if [[ -d "$APP" ]]; then "$LSREG" -u "$APP" 2>/dev/null || true; rm -rf "$APP"; echo "removed $APP"; else echo "not installed"; fi ;;
  status) [[ -d "$APP" ]] && echo "installed: $APP" || echo "not installed" ;;
  *) die "usage: apksim finder install [--default] | remove | status" ;;
esac
