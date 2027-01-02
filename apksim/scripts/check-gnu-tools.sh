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
for a; do case "$a" in --*) ;; -*[Dbo]*) echo "base64: invalid option -- '${a:1}'" >&2; exit 1 ;; esac; done
exec /usr/bin/base64 "$@"
EOF
  chmod 755 "$1"/{stat,cp,date,mktemp,base64}
}
if [[ "${1:-}" == --shims ]]; then shims "${2:?--shims takes a folder}"; exit 0; fi  # DIR as the caller means it: before the cd
cd "$(dirname "$0")/.."

T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
fails=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fails=1; }

# 1. Each BSD-only form, as an extended regular expression after a tool name that no path precedes.
W='(^|[^A-Za-z0-9_./$-])'  # not /usr/bin/stat, not a longer name
A="[[:space:]]+('[^']*'|\"[^\"]*\"|[^][:space:]'\"|;&)-][^][:space:]|;&)]*)"  # an option's value
O='([[:space:]]+-[A-Za-z0-9]+)*[[:space:]]+-[A-Za-z0-9]*'  # options before, then the letters before the telling one
V="([[:space:]]+-[A-Za-z0-9]+($A)?)*[[:space:]]+-[A-Za-z0-9]*"  # the same for a tool whose options take values
# xargs: a word is a value only after an option that takes one, else it is the command, with options of its own.
X="([[:space:]]+-([^[:space:]]*[EILPRSJns]$A|[^[:space:]]+))*[[:space:]]+-[0oprtx]*"
Q="[\"'](,[[:space:]]*[\"']-[A-Za-z0-9]+[\"'])*,[[:space:]]*[\"']-[A-Za-z0-9]*"  # O between the words of a Python or Java list
RULES=(
  "${W}stat${V}f" "[\"']stat${Q}f"                    # GNU: file system status; a format is -c
  "${W}cp${O}c" "[\"']cp${Q}c"                        # GNU: refused; a clone is --reflink
  "${W}date${O}[rvj]([[:space:]\"']|[+-]?[0-9])" "[\"']date${Q}[rvj]"  # GNU: -r is a file's time, no -v, no -j
  "${W}base64${V}[Dbo]" "[\"']base64${Q}[Dbo]"        # GNU: refused; both take -d, and > for -o
  "${W}mktemp${V}t[[:space:]]+[\"']?[A-Za-z0-9_.-]+([\"')[:space:]]|$)"  # GNU: a template needs its X's
  "${W}sed[[:space:]](.*[[:space:]])?-[A-Za-z]*i[[:space:]]+(''|\"\")"  # GNU: the empty suffix is the script
  "${W}(md5|jot)[[:space:]]+-" "${W}tail${V}r"        # not in coreutils, or refused
  "${W}ln${O}h" "${W}xargs${X}[JRS]" "${W}find[[:space:]]+(-[HLP]+[[:space:]]+)*-[HLP]*[EXdsx]+[[:space:]]"
)
args=(); for r in "${RULES[@]}"; do args+=(-e "$r"); done
scan() { grep -nE "${args[@]}" "$@" /dev/null | grep -vE '^[^:]*:[0-9]+:[[:space:]]*(#|//|\*)' || true; }
# The patterns find what they are for, and leave the portable and the qualified forms alone.
cat > "$T/bsd" <<'EOF'
n=$(stat -L -f '%i' "$f")
n=$((n + $(stat -f %z "$f")))
stat -t '%F %T' -f %Sm f
List.of("stat", "-L", "-f", "%z", src)
cp -Rc a b
subprocess.run(["cp", "-cR", src, dst])
List.of("cp", "-c", src, dst)
touch -t "$(date -r "$t" +%H)" f
date -v-1d
subprocess.run(["date", "-u", "-r", "0"])
printf x | base64 -D
base64 -i f -D
base64 -i f -o out
subprocess.run(["base64", "-D", src])
LOG="$(mktemp -t name)"
D="$(mktemp -d -t name)"
sed -i '' s/a/b/ f
sed -E -e 's/a b/c/' -i "" f
md5 -q f
tail -r f
tail -n 5 -r f
ln -sfh a b
find d -print0 | xargs -0 -J % cp % out/
find d -print0 | xargs -0 -R 3 echo
find d | xargs -n 1 -P8 -J % cp % out/
find -E d -regex x
find -L -E d -regex x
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
base64 -i f
base64 -w0 f > out
tail -n 5 f
ln -sfn a b
find d -print0 | xargs -0 grep -R x
find d | xargs -n 1 -P8 -I{} cp -R {} out/
find -L d -type d -exec ls {} +
EOF
missed="$(grep -vE "${args[@]}" "$T/bsd" || true)"
for r in "${RULES[@]}"; do grep -qE -e "$r" "$T/bsd" || missed+=$'\n'"(no line above for the pattern $r)"; done
if [[ -z "$missed" && -z "$(scan "$T/both")" ]]; then ok "the patterns find BSD-only calls and nothing else"
else bad "the patterns miss BSD-only calls: $missed; and find portable ones: $(scan "$T/both")"; fi
FILES=()
while IFS= read -r f; do
  case "$f" in
    scripts/check-gnu-tools.sh) ;;
    *.py|*.sh|*.bash|*.yml|*.yaml|*.java|*.kts|*/Dockerfile*) FILES+=("$f") ;;
    *) [[ -f "$f" && ! -L "$f" ]] && IFS= read -r l 2>/dev/null < "$f" && [[ "$l" == '#!'*sh* ]] && FILES+=("$f") ;;
  esac
done < <({ git ls-files -- apksim ../install.sh scripts ../scripts docker packaging ../.github testapks runtime native build.gradle.kts || true; } 2>/dev/null)
[[ ${#FILES[@]} -gt 100 ]] || bad "only ${#FILES[@]} files to look at: not a git checkout?"
calls="$(scan "${FILES[@]}")"
if [[ -z "$calls" ]]; then ok "no BSD-only call through PATH in ${#FILES[@]} files"
else bad "BSD-only calls through PATH (name the system's tool, /usr/bin/stat, or use a form GNU's takes too):"; echo "$calls"; fi

# 2. The launcher's own function, over files of a stand-in install.
self="$PWD/scripts/check-gnu-tools.sh"
(cd "$T" && "$self" --shims gnubin)  # a relative DIR is the caller's
[[ -x "$T/gnubin/stat" ]] || bad "--shims DIR did not write into the caller's folder"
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
# Nor may a line more than was asked for: it would go into the key as a test APK's.
printf '#!/bin/bash\nfor i in 1 2 3 4; do echo "${i}_2_3"; done; echo "noise: ../x y"\n' > "$T/odd/stat"
got="$(info "$T/odd" "$T/app.apk")"
if [[ "$got" == "key=1_2_3 runtime=2_2_3:3_2_3:4_2_3" ]]; then ok "a stat's extra line stays out of the key"; else bad "a stat's extra line in the key: $got"; fi

[[ "$fails" == 0 ]] && echo "gnu tools: ok"
exit "$fails"
