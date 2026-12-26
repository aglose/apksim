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
# A destination present before a move wins. One left by a failed move might be partial, so leave both
# copies alone and stop until the conflict is resolved. NEW's path has a space on a Mac: every use is quoted.
set -uo pipefail
OLD="${1:?usage: migrate-state.sh OLD NEW}"
NEW="${2:?usage: migrate-state.sh OLD NEW}"
[[ -d "$OLD" && ! -L "$OLD" ]] || exit 0
mkdir -p "$NEW" || exit 1
[[ -e "$NEW/.migrated" ]] && exit 0
# Hold a kernel lock on the state directory until exit, including across mv. A timeout must never
# evict another mover. As in avd.sh, macOS has no flock command, so system Perl locks the shared fd.
exec 9< "$NEW" || exit 1
lock_state() {
  if [[ "$OSTYPE" == darwin* ]]; then
    /usr/bin/perl -e 'use Fcntl ":flock"; open(F, "<&=9") or exit 1;
      exit 0 if flock(F, LOCK_EX | LOCK_NB);
      warn "[apksim] waiting for another migration (up to 60 s)\n";
      alarm 60; flock(F, LOCK_EX) or exit 1'
  else
    flock -n 9 && return 0
    echo "[apksim] waiting for another migration (up to 60 s)" >&2
    flock -w 60 9
  fi
}
if ! lock_state; then
  echo "[apksim] cannot lock $NEW for migration; retry after the other launch finishes" >&2
  exit 1
fi
# An earlier release can still be using its directory lock. Never take that lock from it.
for ((i=0; i<120; i++)); do
  [[ -d "$NEW/.migrating" && ! -e "$NEW/.migrated" ]] || break
  sleep 0.5
done
[[ -e "$NEW/.migrated" ]] && exit 0
if [[ -d "$NEW/.migrating" ]]; then
  echo "[apksim] an earlier migration still holds $NEW/.migrating; check it before retrying" >&2
  exit 1
fi

# Record the names attempted before touching the destination. Empty directories mirror the top-level
# names and cache children without parsing filenames or following metadata links.
pending="$NEW/.migration-pending"
if [[ -L "$pending" || -L "$pending/cache" ]]; then
  echo "[apksim] cannot track migration through a link at $pending or its cache" >&2
  exit 1
fi
moved=0
failed=0
move() {
  local rel="$1"
  [[ -e "$OLD/$rel" || -L "$OLD/$rel" ]] || return 0
  if [[ -e "$NEW/$rel" || -L "$NEW/$rel" ]]; then
    if [[ -d "$pending/$rel" ]]; then
      echo "[apksim] interrupted move: both $OLD/$rel and $NEW/$rel exist; back up both and resolve the conflict before retrying" >&2
      failed=1
    fi
    return 0
  fi
  mkdir -p "$pending/$rel" || { failed=1; return; }
  if [[ "$rel" == cache/* && ! -d "$NEW/cache" ]]; then
    mkdir -p "$NEW/cache" || { failed=1; return; }
  fi
  # Some mv implementations return success when -n skips an entry.
  if mv -n "$OLD/$rel" "$NEW/$rel" && [[ ! -e "$OLD/$rel" && ! -L "$OLD/$rel" ]]; then
    moved=$((moved + 1))
    rmdir "$pending/$rel" || failed=1
  else
    failed=1
  fi
}

shopt -s dotglob nullglob
for p in "$OLD"/*; do
  name="${p##*/}"
  case "$name" in
    .migrated|.migration-pending|.migrating) ;;  # reserved for migration
    run) ;;                                   # droidsim's
    cache)
      [[ -d "$p" && ! -L "$p" ]] || { move "$name"; continue; }
      for c in "$p"/*; do
        cname="${c##*/}"
        [[ "$cname" == webview ]] && continue  # droidsim's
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
  echo "[apksim] incomplete move from $OLD to $NEW; stopping before opening app data" >&2
  exit 1
fi
rmdir "$pending/cache" "$pending" 2>/dev/null
printf '%s\n' "moved from $OLD" > "$NEW/.migrated" || exit 1
rmdir "$OLD" 2>/dev/null   # gone with its last file, if droidsim has none there
[[ "$moved" -gt 0 ]] && echo "[apksim] moved its files from $OLD to $NEW ($moved items; droidsim's stay where they are)"
exit 0
