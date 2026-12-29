#!/bin/bash
# apksim config: saved launch options, for command-line launches and for opening an APK from Finder.
#   apksim config set [NAME] OPTION...   save the options (NAME, else the defaults every launch starts from)
#   apksim config add [NAME] OPTION...   add to what is saved
#   apksim config show [NAME]            print it     apksim config list     names     apksim config rm [NAME]
#   apksim config path [NAME]            the file's path
# A file is plain text, one `--option value` (or `--flag`) per line; blank lines and # lines are skipped. It is read by the
# launcher (apksim, "saved launch options"), not run. Usage (from the launcher): launch-config.sh CONFIG_DIR WORD ARGS...
set -euo pipefail
DIR="$1"; CMD="${2:-}"; shift 2 || true
die() { echo "apksim config: $*" >&2; exit 2; }
file_of() {  # NAME -> path ("" is the defaults)
  if [[ -z "$1" || "$1" == defaults ]]; then echo "$DIR/defaults.conf"
  else [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || die "a name is letters, digits, . _ - (got '$1')"; echo "$DIR/configs/$1.conf"; fi
}
# The words up to the first option are a name; the rest are options, written one per line: an option, and its value
# when the next word does not start with a dash (so -e KEY VALUE is not supported here; put it on the command line).
parse() {
  NAME=""
  if [[ $# -gt 0 && "$1" != -* ]]; then
    [[ -n "$1" ]] || die "a name cannot be empty"
    NAME="$1"; shift
  fi
  LINES=()
  while [[ $# -gt 0 ]]; do
    [[ "$1" == --* ]] || die "expected an --option, got '$1'"
    case "$1" in
      --help|--config|--no-defaults|--plugin|--webview|--allow-native|--translate-arm64) die "$1 cannot be saved" ;;
      --ez)
        [[ -n "$NAME" && "$NAME" != defaults ]] || die "--ez goes under a name with --engine art, not in the defaults"
        [[ $# -ge 3 && -n "$2" && "$2" != -* && "$2" != *[[:space:]]* ]] || die "expected --ez KEY true|false"
        case "$3" in
          [Tt][Rr][Uu][Ee]|[Ff][Aa][Ll][Ss][Ee]) LINES+=("$1 $2 $3"); shift 3; continue ;;
          *) die "expected --ez KEY true|false" ;;
        esac ;;
    esac
    [[ "$1" == --engine && ( -z "$NAME" || "$NAME" == defaults ) ]] && die "--engine goes under a name, not in the defaults (apksim config set NAME --engine droidsim)"
    # The launcher trims the lines it reads.
    if [[ $# -gt 1 && ( "$2" == [[:space:]]* || "$2" == *[[:space:]] ) ]]; then die "a saved value cannot begin or end with a space: $1 '$2'"; fi
    if [[ $# -gt 1 && "$2" != --* ]]; then LINES+=("$1 $2"); shift 2; else LINES+=("$1"); shift; fi
  done
}
case "$CMD" in
  set|add)
    parse "$@"; F="$(file_of "$NAME")"; mkdir -p "$(dirname "$F")"
    [[ ${#LINES[@]} -gt 0 ]] || die "no options given"
    for L in "${LINES[@]}"; do [[ "$L" != *$'\n'* ]] || die "a value cannot hold a line break"; done
    [[ "$CMD" == set ]] && : > "$F"
    printf '%s\n' "${LINES[@]}" >> "$F"; echo "saved to $F" ;;
  show|path|rm)
    # An omitted name selects the defaults. An explicit empty argument must not do so.
    [[ $# -eq 0 || ( $# -eq 1 && -n "$1" && "$1" != -* ) ]] || die "usage: apksim config $CMD [NAME]"
    F="$(file_of "${1-}")"
    case "$CMD" in
      show) [[ -r "$F" ]] || die "nothing saved at $F"; cat "$F" ;;
      path) echo "$F" ;;
      rm) [[ -e "$F" ]] || die "nothing saved at $F"; rm -f "$F"; echo "removed $F" ;;
    esac ;;
  list)
    [[ -r "$DIR/defaults.conf" ]] && echo "defaults"
    for F in "$DIR"/configs/*.conf; do [[ -e "$F" ]] && { B="${F##*/}"; echo "${B%.conf}"; }; done; exit 0 ;;
  *) die "usage: apksim config set|add [NAME] OPTION..., apksim config show|rm|path [NAME], apksim config list" ;;
esac
