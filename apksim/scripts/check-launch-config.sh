#!/bin/bash
# Saved launch options: the loader block of the launcher (between its two marker comments) and scripts/launch-config.sh,
# in a temporary config folder. Nothing is launched.
set -euo pipefail
cd "$(dirname "$0")/.."
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
export APKSIM_CONFIG_DIR="$T/c" HOME="$T/h"
fail() { echo "FAIL: $*" >&2; exit 1; }
C=scripts/launch-config.sh
$C "$T/c" set --anim-scale 0.5 --window "hidden x" >/dev/null
$C "$T/c" set fast --appearance dark --window front >/dev/null
$C "$T/c" set 'bad name' --x 2>/dev/null && fail "bad name accepted"
$C "$T/c" set --config x 2>/dev/null && fail "--config saved"
[[ "$($C "$T/c" list | tr '\n' ' ')" == "defaults fast " ]] || fail list
# The launcher's loader, run as a function over the real text.
{ echo 'STANDBY_SOCK=""; load() {'; sed -n '/^# Saved launch options (docs/,/^# A team.s default device/p' apksim | sed '$d'; echo 'printf "%s|" "$@"; echo; }'; echo 'load "$@"'; } > "$T/load.sh"
run() { bash "$T/load.sh" "$@"; }
[[ "$(run --activity A "path with space.apk")" == "--anim-scale|0.5|--window|hidden x|--activity|A|path with space.apk|" ]] || fail "defaults first"
[[ "$(run --config fast --window back a.apk)" == "--anim-scale|0.5|--window|hidden x|--appearance|dark|--window|front|--window|back|a.apk|" ]] || fail "config then command line"
[[ "$(run --no-defaults a.apk)" == "a.apk|" ]] || fail "--no-defaults"
$C "$T/c" set art --engine art --renderer software --ez first TRUE >/dev/null
$C "$T/c" add art --ez second fAlSe >/dev/null
[[ "$(run --no-defaults --config art a.apk)" == "--engine|art|--renderer|software|--ez|first|TRUE|--ez|second|fAlSe|a.apk|" ]] || fail "art extras"
echo "--ez broken" >> "$T/c/configs/art.conf"
run --config art a.apk 2>/dev/null && fail "incomplete saved extra"
for opt in --allow-native --no-native --translate-arm64 --webview; do
  for line in "$opt" "--headless  $opt" "--ez $opt true" "--ez key $opt"; do
    echo "$line" > "$T/c/configs/art.conf"
    run --config art a.apk 2>/dev/null && fail "accepted saved $line"
  done
done
for opt in --engine --renderer --plugin --ez; do
  echo "--headless $opt" > "$T/c/configs/art.conf"
  run --config art a.apk 2>/dev/null && fail "accepted option in second word: $opt"
done
run --config nope a.apk 2>/dev/null && fail "missing config accepted"
[[ "$(run a.apk)" == "--anim-scale|0.5|--window|hidden x|a.apk|" ]] || fail "one argument"
printf -- "--headless \r\n" >> "$T/c/defaults.conf"
[[ "$(run a.apk)" == *"--headless|a.apk|" ]] || fail "trailing whitespace"
APKSIM_NO_DEFAULTS=1 bash "$T/load.sh" a.apk | grep -qx "a.apk|" || fail "APKSIM_NO_DEFAULTS"
$C "$T/c" set fast --plugin service.jar 2>/dev/null && fail "--plugin saved"
$C "$T/c" set --renderer software 2>/dev/null && fail "--renderer saved in defaults"
echo "--renderer software" > "$T/c/defaults.conf"
run a.apk 2>/dev/null && fail "renderer from defaults"
$C "$T/c" set --ez flag true 2>/dev/null && fail "--ez saved in defaults"
$C "$T/c" add defaults --ez flag true 2>/dev/null && fail "--ez added to defaults"
echo "--ez flag true" > "$T/c/defaults.conf"
run a.apk 2>/dev/null && fail "ART extra from defaults"
echo "--plugin service.jar" > "$T/c/defaults.conf"
run a.apk 2>/dev/null && fail "plugin from defaults"
# Only set and add take launch options. In particular, rm --help used to remove the defaults.
$C "$T/c" set defaults --headless >/dev/null
$C "$T/c" add --window front >/dev/null
$C "$T/c" add fast --headless >/dev/null
printf '%s\n' --headless '--window front' > "$T/defaults"
printf '%s\n' '--appearance dark' '--window front' --headless > "$T/fast"
reject() {
  local rc=0
  $C "$T/c" "$@" >/dev/null 2>&1 || rc=$?
  cmp -s "$T/defaults" "$T/c/defaults.conf" || fail "$* changed defaults"
  cmp -s "$T/fast" "$T/c/configs/fast.conf" || fail "$* changed fast"
  [[ $rc == 2 ]] || fail "$* returned $rc"
}
for cmd in rm show path; do
  reject "$cmd" --help
  reject "$cmd" ""
  reject "$cmd" fast --help
  reject "$cmd" defaults extra
done
reject rm --
reject rm defaults --window front
reject rm 'bad name'
for cmd in set add; do
  reject "$cmd" --help
  reject "$cmd" fast --help
  reject "$cmd" --window back --help
  reject "$cmd" defaults --headless --help
  reject "$cmd" fast --window back --help
  reject "$cmd" "" --window back
  reject "$cmd" fast --ez key
  reject "$cmd" fast --ez key 1
  reject "$cmd" fast --ez "two words" true
  reject "$cmd" fast --allow-native
  reject "$cmd" fast --no-native
  reject "$cmd" fast --translate-arm64
  reject "$cmd" fast --webview offline
  reject "$cmd" --webview offline
done
[[ "$($C "$T/c" path)" == "$T/c/defaults.conf" ]] || fail path
$C "$T/c" show fast | cmp -s "$T/fast" - || fail show
$C "$T/c" rm defaults >/dev/null
[[ ! -e "$T/c/defaults.conf" ]] || fail "rm defaults left defaults"
cmp -s "$T/fast" "$T/c/configs/fast.conf" || fail "rm defaults changed fast"
cp "$T/defaults" "$T/c/defaults.conf"
$C "$T/c" rm fast >/dev/null
[[ ! -e "$T/c/configs/fast.conf" ]] || fail "fast still present"
cmp -s "$T/defaults" "$T/c/defaults.conf" || fail "rm fast changed defaults"
$C "$T/c" rm >/dev/null
[[ ! -e "$T/c/defaults.conf" ]] || fail "defaults still present"
# Repeatable --prop values (URLs, spaces, empty clear) round-trip through defaults.conf.
$C "$T/c" set --prop debug.myapp.api=http://127.0.0.1:8080/ --prop "debug.msg=hello world" --prop debug.empty= >/dev/null
[[ "$(run a.apk)" == "--prop|debug.myapp.api=http://127.0.0.1:8080/|--prop|debug.msg=hello world|--prop|debug.empty=|a.apk|" ]] || fail "--prop in defaults"
! $C "$T/c" add --prop "debug.x=a " >/dev/null 2>&1 || fail "a value whose last space the launcher would trim was saved"
$C "$T/c" rm >/dev/null
echo "launch-config: ok"
