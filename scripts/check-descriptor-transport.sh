#!/bin/bash
# Checks RemoteBinders' optional DescriptorTransport hook (dev.apksim.DescriptorTransportCheck):
# bare-FD request, bare-FD reply, 2-pass pre-validation refusal (zero descriptors sent), absent
# outgoing channel / direct encode() isolation, appendFrom-duplicated descriptor, reply-encode
# Error handling, and legacy deleted-file behavior without a transport. Needs work/apksim.jar.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
fw=""
if [[ -f "$ROOT/work/runtime/android-all-flat.jar" ]]; then
  fw="$ROOT/work/runtime/android-all-flat.jar:"
fi
exec "$JDK/bin/java" \
  --add-opens=java.base/java.lang=ALL-UNNAMED \
  --add-opens=java.base/java.lang.reflect=ALL-UNNAMED \
  --add-opens=java.base/java.io=ALL-UNNAMED \
  --add-opens=java.base/java.net=ALL-UNNAMED \
  --add-opens=java.base/java.nio=ALL-UNNAMED \
  --add-opens=java.base/sun.nio.ch=ALL-UNNAMED \
  --add-exports=java.base/jdk.internal.access=ALL-UNNAMED \
  --enable-native-access=ALL-UNNAMED \
  -Drobolectric.enabledSdks=37 \
  -cp "$ROOT/work/apksim.jar:${fw}$ROOT/work/runtime/lib/*" \
  dev.apksim.DescriptorTransportCheck
