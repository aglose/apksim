#!/bin/bash
# Also works on a Linux or Mac build host. Never delete the host's own native libraries.
set -euo pipefail
cd "$(dirname "$0")/../work/runtime"
all=(lib/android-all-instrumented-*.jar)
dist=(lib/nativeruntime-dist-compat-*.jar)
[[ ${#all[@]} == 1 && ${#dist[@]} == 1 ]] || { echo 'Ambiguous runtime jars, run Gradle deps and rebuild.' >&2; exit 1; }
mkdir -p icu
for jar in "${all[0]}" "${dist[0]}"; do
  for dir in fonts hyphen-data; do
    # Some jars contain only one of the two directories. unzip returns 11 for an absent entry.
    unzip -qo "$jar" "$dir/*" || [[ $? == 11 ]]
  done
  unzip -qoj "$jar" 'native/windows/x86_64/*.dll'
done
unzip -p "${all[0]}" 'icu/icudt*.dat' > icu/icudt.dat
for file in libandroid_runtime.dll robolectric-nativeruntime.dll fonts/fonts.xml icu/icudt.dat; do
  [[ -s "$file" ]] || { echo "missing Windows runtime file: $file" >&2; exit 1; }
done
