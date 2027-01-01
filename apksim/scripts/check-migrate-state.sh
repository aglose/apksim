#!/bin/bash
# Exercise migration in disposable homes, directly and through a stand-in launcher (no JVM).
set -euo pipefail
unset CDPATH
cd "$(dirname "$0")"
# Check mktemp separately: cd "" can succeed and make the current directory the cleanup target.
root="$(mktemp -d)"
root="$(cd -P -- "${root:?}" && pwd -P)"
trap 'rm -rf "$root"' EXIT
export HOME="$root/home" XDG_STATE_HOME="$root/new state" TMPDIR="$root"
unset APKSIM_HOME APKSIM_SANDBOXED APKSIM_BEAM_SANDBOX APKSIM_NOCACHE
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
if [ "$1" = -n ]; then shift; fi
case "$1" in
  */cache/data)
    if [ -n "$PARTIAL" ]; then mkdir -p "$2"; echo partial > "$2/piece"; fi
    exit 1 ;;
  */late) exit 1 ;;
esac
exec /bin/mv -n "$@"
SH
chmod +x "$root/bin/mv"
PATH="$root/bin:$PATH" PARTIAL="" incomplete "failed move"
[[ -f "$old/cache/data/db" && -f "$old/late" && -f "$new/app.aot" ]] || fail "partial move"
echo newer > "$new/late"
incomplete "new destination after failure"
[[ $(cat "$old/late") == old && $(cat "$new/late") == newer ]] || fail "retry overwrote data"
mv "$new/late" "$new/saved"
migrate
[[ -f "$new/.migrated" && ! -e "$new/.migrating" && ! -e "$old/cache/data" && $(cat "$new/cache/data/db") == db ]] ||
  fail "retry did not finish the move"
[[ $(cat "$new/late") == old && $(cat "$new/saved") == newer && $(cat "$new/app.aot") == first ]] || fail "retry lost data"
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

# A stand-in install, as in check-state-folders.sh. The sandbox probe stands in for opening a slot.
inst="$root/install"
mkdir -p "$inst/work/runtime/lib" "$inst/scripts"
cp ../apksim "$inst/"
cp migrate-state.sh "$inst/scripts/"
echo 9.9.9 > "$inst/work/release"
: > "$inst/work/runtime/lib/stub.jar"
: > "$inst/work/apksim.jar"
: > "$root/app.apk"
launch() {
  # shellcheck disable=SC2016  # The probe expands SLOT inside the sandbox.
  APKSIM_STANDBY=0 APKSIM_NO_TRAIN=1 APKSIM_SANDBOX_TEST='mkdir -p "$SLOT" && echo ran > "$SLOT/ran"' \
    "$inst/apksim" --headless "$root/app.apk"
}
for mode in retry other partial; do
  export HOME="$root/$mode-home" XDG_STATE_HOME="$root/$mode-state"
  old="$HOME/.apksim"
  new="$XDG_STATE_HOME/apksim"
  if [[ "$OSTYPE" == darwin* ]]; then new="$HOME/Library/Application Support/apksim"; fi
  export SLOT="$new/cache/data/pkg/default"
  mkdir -p "$old/cache/data/pkg/default"
  echo db > "$old/cache/data/pkg/default/db"
  partial=""
  if [[ "$mode" == partial ]]; then partial=1; fi
  if PATH="$root/bin:$PATH" PARTIAL="$partial" launch >"$root/log" 2>&1; then fail "$mode continued after failure"; fi
  [[ ! -e "$new/.migrated" && ! -e "$SLOT" && -f "$old/cache/data/pkg/default/db" ]] || fail "$mode opened a fresh slot"
  grep -q 'incomplete move' "$root/log" || fail "$mode failed outside migration"
  if [[ "$mode" == other ]]; then
    mkdir -p "$new/cache/data/other/default"
    echo other > "$new/cache/data/other/default/db"
  fi
  if [[ "$mode" != retry ]]; then
    if launch >"$root/log" 2>&1; then fail "$mode conflict accepted"; fi
    grep -Fq "$old/cache/data" "$root/log" || fail "$mode source path missing"
    grep -Fq "$new/cache/data" "$root/log" || fail "$mode destination path missing"
    [[ ! -e "$new/.migrated" && ! -e "$SLOT" && -f "$old/cache/data/pkg/default/db" ]] || fail "$mode conflict lost"
    if [[ "$mode" == other ]]; then
      [[ $(cat "$new/cache/data/other/default/db") == other ]] || fail "changed other slot"
    else
      [[ $(cat "$new/cache/data/piece") == partial ]] || fail "changed partial output"
    fi
    mv "$new/cache/data" "$new/saved"
  fi
  launch
  [[ -f "$new/.migrated" && ! -e "$new/.migration-pending" && -f "$SLOT/ran" && -f "$SLOT/db" &&
     $(cat "$SLOT/db") == db ]] || fail "$mode did not open the original slot"
done

# Simulate the full wait for a legacy lock without sleeping. An active owner keeps its lock.
old="$HOME/legacy"
new="$XDG_STATE_HOME/legacy"
mkdir -p "$old" "$new/.migrating"
echo legacy > "$old/item"
printf '#!/bin/sh\nexit 0\n' > "$root/bin/sleep"
chmod +x "$root/bin/sleep"
if PATH="$root/bin:$PATH" migrate >"$root/log" 2>&1; then fail "legacy lock timeout accepted"; fi
[[ -d "$new/.migrating" && ! -e "$new/.migrated" && -f "$old/item" ]] || fail "legacy lock stolen"

# Hold the same kernel lock as another launch. A waiter must observe completion under the lock,
# or retry immediately when the first mover exits without marking complete.
python3 - "$root" <<'PYTHON'
import fcntl, os, pathlib, select, subprocess, sys

for complete in (True, False):
    home = pathlib.Path(sys.argv[1]) / f"concurrent-{complete}"
    old, new = home / ".apksim", home / "state"
    old.mkdir(parents=True)
    new.mkdir()
    (old / "late").touch()
    fd = os.open(new, os.O_RDONLY)
    fcntl.flock(fd, fcntl.LOCK_EX)
    with subprocess.Popen(["./migrate-state.sh", old, new], stderr=subprocess.PIPE) as waiter:
        try:
            if not select.select([waiter.stderr], [], [], 5)[0] or b"waiting" not in waiter.stderr.readline():
                sys.exit("migration did not wait for the lock")
            if complete:
                (new / ".migrated").touch()
        finally:
            os.close(fd)
        if waiter.wait(timeout=5) or not (new / ".migrated").exists() or (old / "late").exists() != complete:
            sys.exit("waiter did not recheck completion")
PYTHON

(( failed == 0 )) || exit 1
echo "ok   state migration, scratch cleanup and retries"
