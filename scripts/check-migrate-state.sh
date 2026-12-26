#!/bin/bash
# Exercise the migration directly in a disposable home, without an install or a launcher.
set -euo pipefail
cd "$(dirname "$0")"
root="$(mktemp -d)"
trap 'rm -rf "$root"' EXIT
export HOME="$root/home" XDG_STATE_HOME="$root/new state" TMPDIR="$root"
unset APKSIM_HOME
old="$HOME/.apksim"
new="$XDG_STATE_HOME/apksim"
failed=0
fail() { echo "FAIL $*" >&2; failed=1; }
migrate() { ./migrate-state.sh "$old" "$new"; }
incomplete() {
  if migrate >"$root/log" 2>&1; then fail "$1 reported success"; fi
  [[ ! -e "$new/.migrated" ]] || fail "$1 marked complete"
  [[ ! -e "$new/.migrating" ]] || fail "$1 left the lock"
  grep -q 'incomplete move' "$root/log" || fail "$1 did not warn about the incomplete migration"
}

# A linked tmp must be skipped before the glob can see even hidden children of its target.
mkdir -p "$old" "$root/outside"
ln -s "$root/outside" "$old/tmp"
echo keep > "$root/outside/sentinel"
echo hidden > "$root/outside/.hidden"
echo move > "$old/my file"
echo obsolete > "$old/.migrated"
migrate
[[ -f "$old/.migrated" ]] || fail "copied a legacy completion mark"
[[ -L "$old/tmp" && -f "$root/outside/sentinel" && -f "$root/outside/.hidden" &&
   $(cat "$root/outside/sentinel") == keep && $(cat "$root/outside/.hidden") == hidden ]] ||
  fail "linked tmp or its target changed"
[[ -f "$new/.migrated" && $(cat "$new/my file") == move ]] || fail "linked tmp blocked migration"

# Fail selected transfers even as root. The launcher can create a new file before it retries.
export HOME="$root/retry" XDG_STATE_HOME="$root/retry state"
old="$HOME/.apksim"
new="$XDG_STATE_HOME/apksim"
mkdir -p "$old/cache/data" "$old/cache/webview" "$old/run" "$old/tmp/$$" "$old/tmp/99999999" "$new/cache" "$root/bin"
echo live > "$old/tmp/$$/scratch"
echo db > "$old/cache/data/db"
echo first > "$old/app.aot"
echo old > "$old/late"
echo original > "$old/cache/exists"
echo current > "$new/cache/exists"
cat > "$root/bin/mv" <<'SH'
#!/bin/sh
case "$1" in */cache/data|*/late) exit 1 ;; esac
exec /bin/mv "$@"
SH
chmod +x "$root/bin/mv"
PATH="$root/bin:$PATH" incomplete "failed move"
[[ -f "$old/cache/data/db" && -f "$old/late" && -f "$new/app.aot" ]] || fail "partial move"
echo newer > "$new/late"
migrate
[[ -f "$new/.migrated" && ! -e "$new/.migrating" && ! -e "$old/cache/data" && $(cat "$new/cache/data/db") == db ]] ||
  fail "retry did not finish the move"
[[ $(cat "$old/late") == old && $(cat "$new/late") == newer && $(cat "$new/app.aot") == first ]] || fail "retry overwrote data"
[[ $(cat "$old/cache/exists") == original && $(cat "$new/cache/exists") == current ]] || fail "cache collision"
[[ -d "$old/run" && -d "$old/cache/webview" ]] || fail "shared folders moved"
[[ -f "$old/tmp/$$/scratch" && ! -e "$old/tmp/99999999" ]] || fail "ordinary scratch cleanup"
echo later > "$old/again"
migrate
[[ -f "$old/again" && ! -e "$new/again" ]] || fail "moved again after completion"

# The new root is writable but its cache directory cannot be made.
old="$HOME/blocked"
new="$XDG_STATE_HOME/blocked"
mkdir -p "$old/cache" "$new"
echo source > "$old/cache/item"
echo blocker > "$new/cache"
incomplete "blocked cache"
[[ $(cat "$new/cache") == blocker && -f "$old/cache/item" ]] || fail "blocked cache lost data"
mv "$new/cache" "$new/saved"
migrate
[[ -f "$new/.migrated" && ! -e "$old" && $(cat "$new/cache/item") == source ]] || fail "blocked cache retry"

# No destination directory is required for shared files alone.
old="$HOME/shared"
new="$XDG_STATE_HOME/shared"
mkdir -p "$old/cache/webview" "$new"
echo blocker > "$new/cache"
migrate
[[ -f "$new/.migrated" && -d "$old/cache/webview" && $(cat "$new/cache") == blocker ]] || fail "shared cache only"

(( failed == 0 )) || exit 1
echo "ok   state migration, scratch cleanup and retries"
