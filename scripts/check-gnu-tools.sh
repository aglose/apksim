#!/bin/bash
# apksim with GNU's command-line tools ahead of macOS's own in PATH (Homebrew coreutils' gnubin; issue 1113: GNU `stat -f`
# answered the launcher's BSD call with file system text, which became a cache file's name). A call only the BSD tool
# understands names the system's (/usr/bin/stat); any other must mean the same to both. Checks:
#   1. no script, workflow or runtime class calls a BSD-only form of a tool through PATH (the list below; by pattern, so a
#      command put together from variables is not seen);
#   2. the launcher's apk_cds_info gives a numeric key and stamp with GNU-style stand-ins first in PATH (on a Mac its
#      Darwin branch, on Linux the other), and none at all from a stat that answers something else.
# The per-APK startup cache itself, built with the stand-ins in PATH, is checked by release.yml's package job.
# Usage: scripts/check-gnu-tools.sh             (CI quick check)
#        scripts/check-gnu-tools.sh --shims DIR  only write the stand-ins into DIR, to put before /usr/bin in PATH
set -euo pipefail
cd "$(dirname "$0")/.."

# What GNU coreutils' stat, cp, date, mktemp and base64 do with the options macOS's give another meaning; anything else
# goes to the system's own tool. Not the GNU programs: none is needed to run this.
shims() {
  mkdir -p "$1"
  cat > "$1/stat" <<'EOF'
#!/bin/bash
# GNU: -f takes no value (file system status), so a BSD format string is one more file, and a missing one.
fs="" files=() args=("$@")
while [[ $# -gt 0 ]]; do
  case "$1" in
    --) shift; files+=("$@"); break ;;
    -c|--format|--printf) shift ;;
    --*) ;;
    -*) [[ "$1" == *f* ]] && fs=1 ;;
    *) files+=("$1") ;;
  esac
  shift
done
[[ -n "$fs" ]] || exec /usr/bin/stat "${args[@]}"
rc=0
for f in "${files[@]}"; do
  if [[ ! -e "$f" ]]; then echo "stat: cannot read file system information for '$f': No such file or directory" >&2; rc=1; continue; fi
  printf '  File: "%s"\n    ID: 100001100000019 Namelen: ?        Type: apfs\n' "$f"
  printf 'Block size: 4096       Fundamental block size: 4096\nBlocks: Total: 120699413  Free: 9114712    Available: 9114712\n'
  printf 'Inodes: Total: 366743840  Free: 364588480\n'
done
exit $rc
EOF
  cat > "$1/cp" <<'EOF'
#!/bin/bash
for a; do case "$a" in --*) ;; -*c*) echo "cp: invalid option -- 'c'" >&2; exit 1 ;; esac; done
exec /bin/cp "$@"
EOF
  cat > "$1/date" <<'EOF'
#!/bin/bash
# GNU: -r FILE is that file's time, and there is no -v or -j.
prev=""
for a; do
  [[ "$prev" == -r && ! -e "$a" ]] && { echo "date: '$a': No such file or directory" >&2; exit 1; }
  case "$a" in -[vj]*) echo "date: invalid option -- '${a:1:1}'" >&2; exit 1 ;; esac
  prev="$a"
done
exec /bin/date "$@"
EOF
  cat > "$1/mktemp" <<'EOF'
#!/bin/bash
prev=""
for a; do
  [[ "$prev" == -t && "$a" != *XXX* ]] && { echo "mktemp: too few X's in template '$a'" >&2; exit 1; }
  prev="$a"
done
exec /usr/bin/mktemp "$@"
EOF
  cat > "$1/base64" <<'EOF'
#!/bin/bash
for a; do case "$a" in --*) ;; -*D*) echo "base64: invalid option -- 'D'" >&2; exit 1 ;; esac; done
exec /usr/bin/base64 "$@"
EOF
  chmod 755 "$1"/{stat,cp,date,mktemp,base64}
}
if [[ "${1:-}" == --shims ]]; then shims "${2:?--shims takes a folder}"; exit 0; fi

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=1; }

# 1. Each BSD-only form, as an extended regular expression after a tool name that no path precedes.
W='(^|[^A-Za-z0-9_./$-])'  # not /usr/bin/stat, not a longer name
O='([[:space:]]+-[A-Za-z]+)*[[:space:]]+-[A-Za-z]*'  # options before, then the letters before the telling one
Q="[\"'],[[:space:]]*[\"']-[A-Za-z]*"  # the same between the words of a Python or Java list
RULES=(
  "${W}stat${O}f" "[\"']stat${Q}f"                    # GNU: file system status; a format is -c
  "${W}cp${O}c" "[\"']cp${Q}c"                        # GNU: refused; a clone is --reflink
  "${W}date${O}[rvj]([[:space:]\"']|[+-]?[0-9])" "[\"']date${Q}[rvj]"  # GNU: -r is a file's time, no -v, no -j
  "${W}base64${O}D"                                   # GNU: refused; both take -d
  "${W}mktemp${O}t[[:space:]]+[\"']?[A-Za-z0-9_.-]+([\"')[:space:]]|$)"  # GNU: a template needs its X's
  "${W}sed${O}i[[:space:]]+(''|\"\")"                 # GNU: the empty suffix is the script
  "${W}(md5|jot)[[:space:]]+-" "${W}tail${O}r"        # not in coreutils, or refused
  "${W}ln${O}h" "${W}xargs${O}[JR]" "${W}find[[:space:]]+-[EXdsx]+[[:space:]]"
)
args=(); for r in "${RULES[@]}"; do args+=(-e "$r"); done
scan() { grep -nE "${args[@]}" "$@" /dev/null | grep -vE '^[^:]*:[0-9]+:[[:space:]]*(#|//|\*)' || true; }
# The patterns find what they are for, and leave the portable and the qualified forms alone.
cat > "$T/bsd" <<'EOF'
n=$(stat -L -f '%i' "$f")
n=$((n + $(stat -f %z "$f")))
cp -Rc a b
subprocess.run(["cp", "-cR", src, dst])
List.of("cp", "-c", src, dst)
touch -t "$(date -r "$t" +%H)" f
date -v-1d
printf x | base64 -D
LOG="$(mktemp -t name)"
D="$(mktemp -d -t name)"
sed -i '' s/a/b/ f
EOF
cat > "$T/both" <<'EOF'
/usr/bin/stat -L -f '%i' "$f"
stat -L -c '%i' "$f"
/bin/cp -Rc a b
cp -R a-c b
subprocess.run(["/bin/cp", "-cR", src, dst])
subprocess.run(["cp", "-a", "--reflink=auto", src, dst])
date -u +%G
printf x | base64 -d
D="$(mktemp -d "${TMPDIR:-/tmp}/name.XXXXXX")"
sed -i s/a/b/ f
EOF
found="$(scan "$T/bsd" | wc -l | tr -d ' ')"
if [[ "$found" == "$(wc -l < "$T/bsd" | tr -d ' ')" && -z "$(scan "$T/both")" ]]; then ok "the patterns find BSD-only calls and nothing else"
else bad "the patterns find $found BSD-only calls of $(wc -l < "$T/bsd" | tr -d ' '), and in portable ones: $(scan "$T/both")"; fi
FILES=()
while IFS= read -r f; do
  case "$f" in
    scripts/check-gnu-tools.sh) ;;
    *.py|*.sh|*.bash|*.yml|*.yaml|*.java|*.kts|*/Dockerfile*) FILES+=("$f") ;;
    *) [[ -f "$f" && ! -L "$f" ]] && IFS= read -r l 2>/dev/null < "$f" && [[ "$l" == '#!'*sh* ]] && FILES+=("$f") ;;
  esac
done < <({ git ls-files -- apksim install.sh scripts docker packaging .github testapks runtime native build.gradle.kts || true; } 2>/dev/null)
[[ ${#FILES[@]} -gt 100 ]] || bad "only ${#FILES[@]} files to look at: not a git checkout?"
calls="$(scan "${FILES[@]}")"
if [[ -z "$calls" ]]; then ok "no BSD-only call through PATH in ${#FILES[@]} files"
else bad "BSD-only calls through PATH (name the system's tool, /usr/bin/stat, or use a form GNU's takes too):"; echo "$calls"; fi

# 2. The launcher's own function, over files of a stand-in install.
shims "$T/gnubin"
mkdir -p "$T/root/work/runtime" "$T/state" "$T/odd"
for f in app.apk test.apk root/work/apksim.jar root/work/runtime/android-all-flat.jar state/app.aot; do echo "$f" > "$T/$f"; done
{
  echo 'set -euo pipefail'
  sed -n '/^apk_cds_info() {/,/^}/p' apksim
  echo 'ROOT="$1" STATE="$2"; case "$OSTYPE" in darwin*) OS=Darwin ;; *) OS=Linux ;; esac; shift 2'
  echo 'if apk_cds_info "$@"; then echo "key=$APK_CDS_KEY runtime=$APK_CDS_RT_STAT"; else echo "none key=$APK_CDS_KEY runtime=$APK_CDS_RT_STAT"; fi'
} > "$T/info.sh"
grep -q '^apk_cds_info() {' "$T/info.sh" || bad "the launcher has no apk_cds_info() any more: point this check at what took its place"
info() { local p="$1"; shift; PATH="$p:$PATH" /bin/bash "$T/info.sh" "$T/root" "$T/state" "$@"; }
N='[0-9]+_[0-9]+_[0-9]+'
want="$(info "$T/none" "$T/app.apk")"
if [[ "$want" =~ ^key=$N\ runtime=$N:$N:$N$ ]]; then ok "the cache key with the system's tools"; else bad "the cache key with the system's tools: $want"; fi
got="$(info "$T/gnubin" "$T/app.apk")"
if [[ "$got" == "$want" ]]; then ok "the same with GNU's first in PATH"; else bad "with GNU's tools first in PATH: $got"; fi
got="$(info "$T/gnubin" "$T/app.apk" "$T/test.apk")"
if [[ "$got" =~ ^key=$N-$N\ runtime=$N:$N:$N$ ]]; then ok "a test pair's key"; else bad "a test pair's key: $got"; fi
if [[ "$(info "$T/gnubin" "$T/gone.apk")" == "none key= runtime=" ]]; then ok "no key for an APK that is not there"; else bad "a key for an APK that is not there"; fi
# A stat that answers with anything else (a wrapper, another system's) must not name a file. The Darwin branch names the
# system's stat, so there the function's own call is pointed at it.
printf '#!/bin/bash\nfor i in 1 2 3 4 5; do echo "  File: ../x y"; done\n' > "$T/odd/stat"; chmod 755 "$T/odd/stat"
sed "s#/usr/bin/stat#stat#" "$T/info.sh" > "$T/info2.sh"; mv "$T/info2.sh" "$T/info.sh"
got="$(info "$T/odd" "$T/app.apk")"
if [[ "$got" == "none key= runtime=" ]]; then ok "no key from a stat that answers something else"; else bad "a key from a stat that answers something else: $got"; fi

[[ "$fails" == 0 ]] && echo "gnu tools: ok"
exit "$fails"
