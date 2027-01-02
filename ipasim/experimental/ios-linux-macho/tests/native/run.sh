#!/bin/bash
# The kernel of SwiftUI on this machine, without the runner: `tests/native/run.sh [TEST...]`, about a minute. Combine is compiled for it from
# swift/Combine, SwiftUI twice, with our requirements and without. The tests are an app compiled against the second, optimised and as a Debug
# build is, and the build fails when that app names a requirement of ours. SWIFT: the toolchain's usr folder.
set -euo pipefail
cd "$(dirname "$0")/../.."
SWIFT=${SWIFT:-${APKSIM_SWIFT_TOOLCHAIN:-/usr}} OUT=${OUT:-build/native}
src=(swift/SwiftUI/{Core,Layout,Draw,Controls,Motion,Lists}/*.swift swift/SwiftUI/App/{Scene,BackgroundTasks}.swift)
flags=(-module-name SwiftUI -parse-as-library -swift-version 5 -enable-library-evolution -suppress-warnings)
mkdir -p "$OUT/lib" "$OUT/client" && OUT=$(realpath "$OUT")
"$SWIFT/bin/swiftc" -module-name Combine -swift-version 5 -enable-library-evolution -suppress-warnings -O -wmo -emit-module -emit-module-path "$OUT/lib/Combine.swiftmodule" \
  -emit-library -o "$OUT/lib/libCombine.so" swift/Combine/*.swift
flags+=(-I "$OUT/lib" -L "$OUT/lib" -lCombine -Xlinker -rpath -Xlinker "$OUT/lib")
"$SWIFT/bin/swiftc" "${flags[@]}" -O -wmo -emit-module -emit-module-path "$OUT/lib/SwiftUI.swiftmodule" -emit-library -o "$OUT/lib/libSwiftUI.so" "${src[@]}"
"$SWIFT/bin/swiftc" "${flags[@]}" -DAPX_CLIENT -wmo -emit-module -emit-module-path "$OUT/client/SwiftUI.swiftmodule" "${src[@]}"
for mode in -O -Onone; do
  "$SWIFT/bin/swiftc" -swift-version 5 -suppress-warnings -parse-as-library $mode -wmo -module-name App -I "$OUT/client" -I "$OUT/lib" -c -o "$OUT/App$mode.o" tests/native/*.swift
  if nm "$OUT/App$mode.o" | grep -E ' U .*(_apxNode|_apxAttach|_apxFill|_apxPart|_apxGesture|_apxRoot)'; then echo "the app names a requirement of ours"; exit 1; fi
  "$SWIFT/bin/swiftc" -o "$OUT/App$mode" "$OUT/App$mode.o" -L "$OUT/lib" -lSwiftUI -lCombine -Xlinker -rpath -Xlinker "$OUT/lib"
  echo "== $mode"
  "$OUT/App$mode" "$@"
done
