#!/bin/bash
# Makes the signed APKs VerifiedSigningInfoTest reads (testapks/composeapp/app/src/androidTest/assets/signing), one per
# signature scheme and kind of signer, with Google's own signing tools and keys made for the occasion and thrown away.
# The files are committed: run this only to change them (needs the Android SDK's build tools and a JDK), then put the
# certificate digests it prints into the test. Each file is a tiny APK that installs nowhere of interest.
#   scripts/make-signing-fixtures.sh
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
export JAVA_HOME="$JDK" PATH="$JDK/bin:$PATH"
SDK="${ANDROID_HOME:?set ANDROID_HOME to the Android SDK}"
TOOLS="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
PLATFORM="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)"
OUT="$ROOT/testapks/composeapp/app/src/androidTest/assets/signing"
T="$(mktemp -d "${TMPDIR:-/tmp}/signing-fixtures.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$OUT"

cat > "$T/AndroidManifest.xml" <<'XML'
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="dev.apksim.signed" android:versionCode="1">
  <uses-sdk android:minSdkVersion="21" android:targetSdkVersion="28"/>
  <application android:hasCode="false"/>
</manifest>
XML
"$TOOLS/aapt2" link -o "$T/base.apk" --manifest "$T/AndroidManifest.xml" -I "$PLATFORM/android.jar"
python3 -I - "$T/base.apk" <<'PY'
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1], "a")
def add(name, data, method):
    i = zipfile.ZipInfo(name, (2020, 1, 1, 0, 0, 0))
    i.compress_type = method
    z.writestr(i, data)
add("assets/stored.txt", b"a stored entry\n", zipfile.ZIP_STORED)
add("assets/deflated.txt", b"a deflated entry, long enough to be worth it\n" * 200, zipfile.ZIP_DEFLATED)
add("assets/empty", b"", zipfile.ZIP_STORED)
z.close()
PY
"$TOOLS/zipalign" -f 4 "$T/base.apk" "$T/unsigned.apk"

key() {  # NAME ARGS...: a key pair in its own store
  keytool -genkeypair -keystore "$T/$1.p12" -storetype PKCS12 -storepass fixture -alias "$1" -dname "CN=apksim signing fixture $1" \
    -validity 36500 "${@:2}" 2>/dev/null
}
key rsa -keyalg RSA -keysize 2048
key ec -keyalg EC -groupname secp256r1
key dsa -keyalg DSA -keysize 2048
apksigner() { "$TOOLS/apksigner" -J-enable-native-access=ALL-UNNAMED "$@"; }
signer() { printf '%s\n' --ks "$T/$1.p12" --ks-pass pass:fixture --ks-key-alias "$1"; }
sign() {  # OUT FLAGS...
  local out="$1"; shift
  apksigner sign --out "$OUT/$out.apk" --v4-signing-enabled false "$@" "$T/unsigned.apk"
}
only() { printf '%s\n' --v1-signing-enabled "$1" --v2-signing-enabled "$2" --v3-signing-enabled "$3"; }

rm -f "$OUT"/*.apk
cp "$T/unsigned.apk" "$OUT/unsigned.apk"
# shellcheck disable=SC2046
{
  sign v1-rsa $(only true false false) $(signer rsa)
  sign v1-three $(only true false false) $(signer ec) --next-signer $(signer rsa) --next-signer $(signer dsa)
  sign v1-v2-rsa $(only true true false) $(signer rsa)
  sign v2-ec $(only false true false) --min-sdk-version 24 $(signer ec)
  sign v2-dsa-rsa $(only false true false) --min-sdk-version 24 $(signer dsa) --next-signer $(signer rsa)
  sign v2-verity $(only false true false) --min-sdk-version 24 --verity-enabled true $(signer rsa)
  apksigner rotate --out "$T/lineage" --old-signer $(signer rsa) --new-signer $(signer ec)
  sign v3-rotated $(only false true true) --min-sdk-version 24 --lineage "$T/lineage" $(signer rsa) --next-signer $(signer ec)
}
# The v1 and v2 one with its v2 signature cut out: what is left is a good v1 signature that says a v2 one was made too.
python3 -I - "$OUT/v1-v2-rsa.apk" "$OUT/v2-stripped.apk" <<'PY'
import struct, sys
b = bytearray(open(sys.argv[1], "rb").read())
eocd = b.rfind(b"PK\x05\x06")
cd = struct.unpack_from("<I", b, eocd + 16)[0]
assert b[cd - 16:cd] == b"APK Sig Block 42"
start = cd - struct.unpack_from("<Q", b, cd - 24)[0] - 8
struct.pack_into("<I", b, eocd + 16, start)
open(sys.argv[2], "wb").write(b[:start] + b[cd:])
PY
for f in "$OUT"/*.apk; do
  echo "== $(basename "$f") ($(wc -c < "$f" | tr -d ' ') bytes)"
  apksigner verify --verbose --print-certs --min-sdk-version 24 "$f" 2>&1 |
    grep -E "DOES NOT|ERROR|^Verified using.*true|Signer.*certificate (DN|SHA-256)" || true
done
