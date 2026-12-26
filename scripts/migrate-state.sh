#!/bin/bash
# Moves what an older release kept in ~/.apksim to the state folder of this one, once (docs/internals/launch.md
# "State folders"). Run outside the sandbox when the launcher finds OLD and no NEW/.migrated mark. A failed
# transfer leaves the mark unset for the next launch. Usage: scripts/migrate-state.sh OLD NEW
# (OLD: ~/.apksim; NEW: ~/Library/Application Support/apksim, or $XDG_STATE_HOME/apksim on Linux).
#
# ~/.apksim is also the default root of the droidsim CLI, which keeps `run/` and `cache/webview/` there: those two stay
# where they are, and so does anything else the move would clobber (NEW's own file wins). Everything else is apksim's:
# the startup cache, `cache/` (class caches, app data), `serve/`, `beam/`, `skins/`, screenshots, training's files.
# In a real `tmp/` directory, scratch folders of instances still running stay and the rest goes.
#
# Moves are renames inside one volume (the home folder), so a big cache costs nothing. The mark NEW/.migrated is written
# last, and a launch that finds another migration running (NEW/.migrating, a folder made atomically) waits for it up
# to 60 s, then goes on without. NEW's path has a space on a Mac: every use is quoted.
set -uo pipefail
OLD="${1:?usage: migrate-state.sh OLD NEW}"
NEW="${2:?usage: migrate-state.sh OLD NEW}"
[[ -d "$OLD" && ! -L "$OLD" ]] || exit 0
mkdir -p "$NEW" || exit 1
[[ -e "$NEW/.migrated" ]] && exit 0
if ! mkdir "$NEW/.migrating" 2>/dev/null; then
  echo "[apksim] another launch is moving its files from $OLD; waiting for it (up to 60 s)" >&2
  for _ in $(seq 1 120); do [[ -e "$NEW/.migrated" ]] && exit 0; sleep 0.5; done
  # A migration that died (killed: its trap did not run): take its lock and move what is left, here and now.
  rmdir "$NEW/.migrating" 2>/dev/null
  mkdir "$NEW/.migrating" 2>/dev/null || exit 0
fi
trap 'rmdir "$NEW/.migrating" 2>/dev/null' EXIT

moved=0
failed=0
# Moves OLD/PATH to NEW/PATH unless NEW has it already (then OLD's copy stays: nothing is overwritten).
move() {
  local rel="$1"
  [[ -e "$OLD/$rel" || -L "$OLD/$rel" ]] || return 0
  if [[ -e "$NEW/$rel" || -L "$NEW/$rel" ]]; then return 0; fi
  # The caller has already made the parent (NEW or NEW/cache).
  if mv "$OLD/$rel" "$NEW/$rel"; then
    moved=$((moved + 1))
  else
    failed=1
  fi
}

shopt -s dotglob nullglob
for p in "$OLD"/*; do
  name="${p##*/}"
  case "$name" in
    .migrated) ;;                             # only this run can mark NEW complete
    run) ;;                                   # droidsim's
    cache)
      [[ -d "$p" && ! -L "$p" ]] || { move "$name"; continue; }
      for c in "$p"/*; do
        cname="${c##*/}"
        [[ "$cname" == webview ]] && continue  # droidsim's
        [[ -d "$NEW/cache" ]] || mkdir -p "$NEW/cache" || { failed=1; break; }
        move "cache/$cname"
      done
      rmdir "$p" 2>/dev/null ;;
    tmp)
      [[ ! -L "$p" && -d "$p" ]] || continue
      # Scratch of an instance still running (its folder is its PID) stays; the dead ones' go.
      for t in "$p"/*; do
        tn="${t##*/}"
        if [[ "$tn" =~ ^[0-9]+$ ]] && kill -0 "$tn" 2>/dev/null; then continue; fi
        rm -rf "$t"
      done
      rmdir "$p" 2>/dev/null ;;
    *) move "$name" ;;
  esac
done
if (( failed )); then
  echo "[apksim] incomplete move from $OLD to $NEW; the next launch will retry and keep existing destinations" >&2
  exit 1
fi
rmdir "$OLD" 2>/dev/null   # gone with its last file, if droidsim has none there
printf '%s\n' "moved from $OLD" > "$NEW/.migrated" || exit 1
[[ "$moved" -gt 0 ]] && echo "[apksim] moved its files from $OLD to $NEW ($moved items; droidsim's stay where they are)"
exit 0
