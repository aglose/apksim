#!/usr/bin/env bash
set -eo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
mkdir -p "$ROOT/work/runtime"
[[ $(uname -s) == Darwin ]] || { echo "Use the Linux Dockerfile on Linux." >&2; exit 2; }
# Diet Headless CoreSimulator runner (`--ios-backend coresim`).
clang -O2 -fobjc-arc -Wall -Wextra -I"$ROOT/native/ios/common" \
  -framework Foundation -framework CoreFoundation -framework CoreGraphics \
  -framework ImageIO -framework IOSurface -framework VideoToolbox \
  -framework CoreMedia -framework CoreVideo \
  -o "$ROOT/work/runtime/apksim-ios-coresim.new" \
  "$ROOT/native/ios/coresim/main.m" \
  "$ROOT/native/ios/coresim/sim_pool.m" \
  "$ROOT/native/ios/coresim/sim_install.c" \
  "$ROOT/native/ios/coresim/sim_app.c" \
  "$ROOT/native/ios/coresim/sim_diet.c" \
  "$ROOT/native/ios/coresim/sim_capture.m" \
  "$ROOT/native/ios/coresim/sim_input.m" \
  "$ROOT/native/ios/coresim/sim_a11y.m" \
  "$ROOT/native/ios/coresim/sim_controls.m" \
  "$ROOT/native/ios/common/ios_protocol.c" \
  "$ROOT/native/ios/common/ios_encoder.m" \
  "$ROOT/native/ios/common/ios_archive.m"
# Single-process Apple Silicon iOS-on-Mac launcher (`--ios-backend uikitmac`).
clang -O2 -fobjc-arc -Wall -Wextra -I"$ROOT/native/ios/common" \
  -framework Foundation -framework CoreFoundation -framework Security \
  -o "$ROOT/work/runtime/apksim-ios-uikitmac.new" \
  "$ROOT/native/ios/uikitmac/launcher.m" \
  "$ROOT/native/ios/uikitmac/wrapper.m" \
  "$ROOT/native/ios/uikitmac/codesign.m" \
  "$ROOT/native/ios/common/ios_archive.m"
# In-process UIKitForMac shim injected via DYLD_INSERT_LIBRARIES on Apple Silicon (Mac Catalyst ABI).
if [[ "$(uname -m)" == arm64 ]]; then
  MAC_SDK="$(xcrun --show-sdk-path)"
  clang -O2 -fobjc-arc -dynamiclib -Wall -Wextra \
    -target arm64-apple-ios15.0-macabi \
    -isysroot "$MAC_SDK" \
    -iframework "$MAC_SDK/System/iOSSupport/System/Library/Frameworks" \
    -L"$MAC_SDK/System/iOSSupport/usr/lib" \
    -install_name @rpath/libapksim_ios_shim.dylib \
    -I"$ROOT/native/ios/common" \
    -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics \
    -framework CoreFoundation -framework Security -framework ImageIO \
    -framework VideoToolbox -framework CoreMedia -framework CoreVideo \
    -o "$ROOT/work/runtime/libapksim_ios_shim.dylib.new" \
    "$ROOT/native/ios/uikitmac/shim_init.m" \
    "$ROOT/native/ios/uikitmac/shim_capture.m" \
    "$ROOT/native/ios/uikitmac/shim_input.m" \
    "$ROOT/native/ios/uikitmac/shim_tree.m" \
    "$ROOT/native/ios/uikitmac/shim_net.m" \
    "$ROOT/native/ios/uikitmac/shim_controls.m" \
    "$ROOT/native/ios/common/ios_protocol.c" \
    "$ROOT/native/ios/common/ios_encoder.m" \
    "$ROOT/native/ios/common/ios_archive.m"
fi
SIM_SDK="$(xcrun --sdk iphonesimulator --show-sdk-path 2>/dev/null || true)"
if [[ -n "$SIM_SDK" ]]; then
  clang -O2 -fobjc-arc -dynamiclib -Wall -Wextra -Werror \
    -target arm64-apple-ios15.0-simulator \
    -isysroot "$SIM_SDK" \
    -DAPKSIM_SIM_SHIM_ONLY=1 \
    -install_name @rpath/libapksim_ios_sim_shim.dylib \
    -I"$ROOT/native/ios/common" \
    -framework Foundation -framework UIKit -framework QuartzCore -framework CoreGraphics \
    -framework CoreFoundation -framework Security \
    -o "$ROOT/work/runtime/libapksim_ios_sim_shim.dylib.new" \
    "$ROOT/native/ios/coresim/sim_shim.m" \
    "$ROOT/native/ios/uikitmac/shim_tree.m" \
    "$ROOT/native/ios/uikitmac/shim_net.m"
  codesign --force --sign - "$ROOT/work/runtime/libapksim_ios_sim_shim.dylib.new" >/dev/null 2>&1 || true
fi

mv -f "$ROOT/work/runtime/apksim-ios-coresim.new" "$ROOT/work/runtime/apksim-ios-coresim"
mv -f "$ROOT/work/runtime/apksim-ios-uikitmac.new" "$ROOT/work/runtime/apksim-ios-uikitmac"
if [[ -f "$ROOT/work/runtime/libapksim_ios_shim.dylib.new" ]]; then
  mv -f "$ROOT/work/runtime/libapksim_ios_shim.dylib.new" "$ROOT/work/runtime/libapksim_ios_shim.dylib"
fi
if [[ -f "$ROOT/work/runtime/libapksim_ios_sim_shim.dylib.new" ]]; then
  mv -f "$ROOT/work/runtime/libapksim_ios_sim_shim.dylib.new" "$ROOT/work/runtime/libapksim_ios_sim_shim.dylib"
fi
