#!/bin/bash
# Checks SimKeyStore's KeyStore.Entry API (dev.apksim.SimKeyStoreCheck, on a plain JVM): getEntry(alias, null),
# setEntry (with null and non-PasswordProtection parameters), entryInstanceOf, alias overwrite transitions,
# load(LoadStoreParameter), certificate chains, getCertificateAlias, and persistence across reloads.
# Exits 1 if any check fails. Needs work/apksim.jar.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
source "$ROOT/scripts/jdk.sh"
exec "$JDK/bin/java" -cp "$ROOT/work/apksim.jar" dev.apksim.SimKeyStoreCheck
