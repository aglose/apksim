#!/bin/sh
# Compiles the plugin's own programs for ARCH (amd64 or arm64) on any machine: build.sh ARCH SYSROOT OUT. SYSROOT is by `bundle.py sysroot`.
set -e
here=$(cd "$(dirname "$0")" && pwd)
case $1 in amd64) t=x86_64-linux-gnu ;; arm64) t=aarch64-linux-gnu ;; *) sed -n 2p "$0"; exit 64 ;; esac
S=$2; O=$3
mkdir -p "$O"
gcc=$(ls -d "$S"/usr/lib/gcc/$t/* | sort -V | tail -1)
CC="${CLANG:-clang-18} --target=$t --sysroot=$S --gcc-install-dir=$gcc -fuse-ld=lld -std=gnu11 -O2 -g0 -fstack-protector-strong -D_FORTIFY_SOURCE=2 -Wall -Wextra -Werror -I$O -I$here $APXWEB_CFLAGS"
I="-isystem $S/usr/include/wpe-webkit-2.0 -isystem $S/usr/include/wpe-webkit-2.0/wpe-platform -isystem $S/usr/include/glib-2.0 -isystem $S/usr/lib/$t/glib-2.0/include -isystem $S/usr/include/gio-unix-2.0 -isystem $S/usr/include/libsoup-3.0 -isystem $S/usr/include/wpe-1.0"
G="-lgio-2.0 -lgobject-2.0 -lglib-2.0"
{ printf 'static const char FRAMES_JS[] = {'; od -An -v -tu1 "$here/frames.js" | sed 's/  */,/g;s/^,//;s/$/,/'; echo '0};'; } > "$O/frames.js.h"
echo "#define ENGINE_PROCESSES \"/usr/lib/$t/wpe-webkit-2.0\"" > "$O/engine-paths.h"
# frames.js has a character outside ASCII, so its bytes are unsigned
sed -i '1s/static const char FRAMES_JS\[\]/static const unsigned char FRAMES_JS_[]/;$a #define FRAMES_JS ((const char *)FRAMES_JS_)' "$O/frames.js.h"
$CC -static -o "$O/apksim-web-engine" "$here/launch.c"
$CC -shared -fPIC -o "$O/paths.so" "$here/paths.c"
$CC $I -pie -fPIE -Wl,--allow-shlib-undefined -o "$O/apksim-web-helper" "$here/helper.c" "$here/requests.c" -lWPEWebKit-2.0 -lsoup-3.0 -lgnutls $G
$CC $I -shared -fPIC -Wl,--allow-shlib-undefined -o "$O/extension.so" "$here/extension.c" -lWPEWebKit-2.0 $G
# For tests/sandbox.py: it runs in place of the engine, with the engine's C library
$CC -o "$O/probe" "$here/tests/probe.c"
