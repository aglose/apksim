#!/bin/bash
# Checks how a recording's passwords are sealed and opened (dev.apksim.SecretsCheck, on a plain JVM) and `apksim rec
# secrets`, with a key file in a temporary folder (never the Keychain). Needs work/apksim.jar. Exits 1 on any failure.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
"$JDK/bin/java" -cp "$ROOT/work/apksim.jar" dev.apksim.SecretsCheck
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
mkdir -p "$T/state/secrets"
run() { APKSIM_SECRETS_KEY_FILE="$T/key" "$JDK/bin/java" -Dapksim.state="$T/state" -Dapksim.secrets.dir="$T/dir" -cp "$ROOT/work/apksim.jar" dev.apksim.Secrets "$@" 2>&1 || true; }
fails=0
check() { if [[ "$2" == *"$3"* ]]; then echo "ok   $1"; else echo "FAIL $1: wanted '$3' in: $2"; fails=1; fi; }
check "the launcher passes the key file on" "$(HOME="$T/home" APKSIM_HOME="$T/state2" APKSIM_SECRETS_KEY_FILE="$T/key2" "$ROOT/apksim" rec secrets on 2>&1 || true)" "on: the private key is in $T/key2"
check "off at first" "$(run)" "off:"
check "on makes a key" "$(run on)" "on: the private key is in $T/key"
check "its file is the owner's alone" "$(ls -l "$T/key")" "-rw-------"
check "the output does not show it" "x$(run on | grep -cF "$(cat "$T/key")" || true)" "x0"
PUB="$(cat "$T/dir/public.key")"
run off >/dev/null
check "off" "$(run)" "off:"
run on >/dev/null
check "on again uses the same key" "$(cat "$T/dir/public.key")" "$PUB"
: > "$T/state/secrets/0123456789abcdef0123456789abcdef.sealed"
check "list" "$(run list)" "0123456789abcdef0123456789abcdef"
check "forget refuses a path" "$(run forget ../x)" "usage"
check "forget all" "$(run forget all)" "forgot 1 and the key"
check "and the key is gone" "$(ls "$T/key" "$T/dir/public.key" 2>&1 || true)" "No such file"
if [[ "$(uname -s)" == Darwin ]]; then
  # An instance does not learn where the key file is; in the launcher's own sandbox (a stand-in checkout).
  CO="$T/checkout"; mkdir -p "$CO/scripts" "$CO/work/runtime/lib" "$CO/work/lib"; cp "$ROOT/apksim" "$CO/"
  printf '#!/bin/sh\n' > "$CO/work/runtime/apksim-client"; chmod +x "$CO/work/runtime/apksim-client"
  : > "$CO/work/apksim.jar"; : > "$CO/work/runtime/lib/a.jar"; : > "$T/a.apk"
  inside() { APKSIM_STANDBY=0 APKSIM_SECRETS_KEY_FILE="$T/key" APKSIM_SANDBOX_TEST="$1" "$CO/apksim" "$T/a.apk" 2>&1 || true; }
  check "an instance is not told where the key file is" "$(inside 'echo "key=[${APKSIM_SECRETS_KEY_FILE:-}]"')" "key=[]"
  if [[ "${1:-}" == --keychain ]]; then
    # By hand: a throwaway item in the login Keychain must not be readable from the app sandbox (removed after).
    S="apksim-probe-$$"; printf 'add-generic-password -a probe -s %s -w probe-value\n' "$S" | security -i
    trap 'security delete-generic-password -a probe -s "$S" >/dev/null 2>&1; rm -rf "$T"' EXIT
    KC="$HOME/Library/Keychains/login.keychain-db"
    check "outside the sandbox the probe item is read" "$(security find-generic-password -a probe -s "$S" -w 2>&1)" "probe-value"
    for c in "find-generic-password -a probe -s $S -w" "find-generic-password -a probe -s $S -w $KC" "dump-keychain -d $KC"; do
      r="$(inside "security $c; echo \"done\"")"
      if [[ "$r" == *probe-value* || "$r" != *done* ]]; then echo "FAIL inside it: security ${c%% *}"; fails=1; else echo "ok   inside it: refused (security ${c%% *})"; fi
    done
    check "nor is the Keychain's file" "$(inside "cp '$KC' '$T/kc' && echo copied || echo refused")" "refused"
  fi
fi
rm -f "${TMPDIR:-/tmp}/apksim-rt-$(printf '%s' "${CO:-none}" | shasum | cut -c1-12)"
exit "$fails"
