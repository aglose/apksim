#!/bin/bash
# ci.yml's `flutter-apk`: the Flutter fixture's release APKs, built when Actions' cache has none for its sources.
# Writes `ready=true` or `ready=false` to $GITHUB_OUTPUT. The build fetches ~2 GB from hosts that are not GitHub's (the
# SDK, pub.dev, Maven repositories). When one of them does not answer, it tries again twice, and then ends with
# `ready=false`, a warning and exit 0: the checks that read the APKs are left out, and a change that has nothing to do
# with Flutter gets no failure for it (on `main`, the next run tries again). A pull request that changes the fixture
# itself fails: no other run checks it before it lands. So does any other failure of the build.
#   scripts/ci-flutter-apk.sh           (a pull request's checkout needs the merge commit's parents: fetch-depth 2)
#   scripts/ci-flutter-apk.sh --check   against a stand-in build, and build.sh with a curl that fails (a quick check)
set -euo pipefail
FIXTURE=testapks/flutter-fixture

if [[ "${1:-}" == --check ]]; then
  repo="$(mktemp -d)"; trap 'rm -rf "$repo"' EXIT
  mkdir -p "$repo/scripts" "$repo/$FIXTURE" "$repo/real/$FIXTURE" "$repo"/{bin,sdk/platforms/android-36,sdk/ndk/1,sdk/build-tools/36.0.0}
  cp "$(dirname "$0")/../$FIXTURE/build.sh" "$repo/real/$FIXTURE/"
  cp "$0" "$repo/scripts/"
  # Fails with $FAILS's Nth line at the Nth try ("STATUS MESSAGE", where \n ends a line), and builds once there is none.
  cat > "$repo/$FIXTURE/build.sh" <<'BUILD'
#!/bin/bash
cd "$(dirname "$0")/../.."; echo x >> tries
fails="$(sed -n "$(($(wc -l < tries)))p" <<<"$FAILS")"
[ -z "$fails" ] || { printf '%b\n' "${fails#* }"; exit "${fails%% *}"; }
[ "$1" = release ] && mkdir -p work/flutter-fixture || exit 1
for abi in arm64-v8a x86_64; do [ "$abi" = "${WITHOUT:-}" ] || echo apk > "work/flutter-fixture/flutter-fixture-$abi-release.apk"; done
BUILD
  chmod +x "$repo/$FIXTURE/build.sh"
  cd "$repo"
  export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_{AUTHOR,COMMITTER}_NAME=check GIT_{AUTHOR,COMMITTER}_EMAIL=check@example.com
  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
  git init -q -b main . && git add "$FIXTURE" && git commit -qm base
  git switch -qc other && git commit -q --allow-empty -m other && git switch -q main && git merge -q --no-ff --no-edit other && git tag other-pr
  git reset -q --hard HEAD^1 && git switch -qc fixture && echo "# a change" >> "$FIXTURE/build.sh" && git commit -qam fixture
  git switch -q main && git merge -q --no-ff --no-edit fixture && git tag fixture-pr
  failed=0
  want() {  # want WHAT COMMIT EXIT READY TRIES FAILS
    local rc=0
    rm -rf work tries out; git checkout -q "$2"
    FAILS="$6" CI_FLUTTER_WAITS="0 0" GITHUB_OUTPUT="$PWD/out" scripts/ci-flutter-apk.sh > log 2>&1 || rc=$?
    local got; got="$rc $(cat out 2>/dev/null) $(wc -l < tries | tr -d ' ')"
    [[ "$got" == "$3 ${4:+ready=$4} $5" ]] || { echo "FAIL $1: exit, output, tries: $got, expected $3 ${4:+ready=$4} $5" >&2; cat log >&2; failed=1; }
  }
  gone='75 build.sh: no SDK'
  busy="1 > Could not GET 'https://repo.maven.apache.org/x.pom'. Received status code 429 from server: Too Many Requests"
  engine='1 Failed to download https://storage.googleapis.com/flutter_infra_release/x.zip. Ensure you have network connectivity and then try again.\nException:'
  pub='69 503 Service Unavailable trying to find package meta at https://pub.dev.'
  wrapper='1 Exception in thread "main" java.io.IOException: Server returned HTTP response code: 503 for URL: https://services.gradle.org/distributions/x.zip'
  broken='1 lib/main.dart:1:1: Error: Expected an identifier'
  want "a build" other-pr 0 true 1 ""
  want "a repository that was busy" other-pr 0 true 3 "$gone"$'\n'"$busy"
  want "Google's storage and pub.dev busy" other-pr 0 true 3 "$engine 503"$'\n'"$pub"
  want "Gradle's own download busy" other-pr 0 true 2 "$wrapper"
  want "an engine archive that is not there" other-pr 1 "" 1 "$engine 404"
  want "no SDK to be had" other-pr 0 false 3 "$gone"$'\n'"$gone"$'\n'"$gone"
  want "no SDK for the pull request that changes the fixture" fixture-pr 1 false 3 "$gone"$'\n'"$gone"$'\n'"$gone"
  want "no SDK on main, for the commit that changed the fixture" fixture 0 false 3 "$gone"$'\n'"$gone"$'\n'"$gone"
  want "a build that fails" other-pr 1 "" 1 "$broken"
  WITHOUT=x86_64 want "a build without one of the APKs" other-pr 1 "" 1 ""
  # The real build.sh tells a host that is busy or gone (75) from an archive that is not there, with a curl that fails.
  touch sdk/ndk/1/source.properties
  printf '#!/bin/sh\n[ "$1" = -s ] && echo Linux || echo x86_64\n' > bin/uname
  printf '#!/bin/sh\necho x >> "$CURLS"; printf %%s "$HTTP"; exit "$CURL"\n' > bin/curl
  chmod +x bin/uname bin/curl
  for case in "22 503 75" "22 429 75" "6 000 75" "28 200 75" "22 404 1" "23 200 1"; do
    read -r curl http expected <<<"$case"
    rc=0; rm -f curls
    env -u FIXTURE_NDK -u FLUTTER_SDK_ROOT PATH="$PWD/bin:$PATH" ANDROID_HOME="$PWD/sdk" JAVA_HOME=/ CURLS="$PWD/curls" CURL="$curl" HTTP="$http" \
      "real/$FIXTURE/build.sh" release > log 2>&1 || rc=$?
    [[ "$rc" == "$expected" && -s curls ]] || { echo "FAIL build.sh when curl ends with $curl, HTTP $http: exit $rc, expected $expected" >&2; cat log >&2; failed=1; }
  done
  [[ "$failed" == 0 ]] && echo "ci-flutter-apk.sh: ok"
  exit "$failed"
fi

cd "$(dirname "$0")/.."
output() { echo "$1" | tee -a "${GITHUB_OUTPUT:-/dev/null}"; }
log="$(mktemp)"; trap 'rm -f "$log"' EXIT
# What Gradle, its wrapper, Dart's pub and the Flutter tool say when a host is busy or gone (the SDK's own download: exit 75). The
# last three were tried against a server that answers 503 and 429.
busy='(408|429|5[0-9][0-9])'
gone="(status code|response code:|HTTP error|Exception:) $busy([^0-9]|\$)|$busy .*trying to find package"
gone+='|TLS error trying to find package|Remote host (terminated|closed)|failed to respond'
gone+='|Connection (reset|refused|timed out|closed|terminated)|([Cc]onnect|[Rr]ead) timed out|SocketException|[Ss]ocket error|UnknownHostException|server unavailable|name resolution'
for wait in ${CI_FLUTTER_WAITS:-30 120} last; do
  rc=0
  "$FIXTURE/build.sh" release 2>&1 | tee "$log" || rc=$?
  if [[ "$rc" == 0 ]]; then
    for abi in arm64-v8a x86_64; do
      [[ -s "work/flutter-fixture/flutter-fixture-$abi-release.apk" ]] \
        || { echo "ci-flutter-apk.sh: build.sh made no $abi release APK" >&2; exit 1; }
    done
    output ready=true
    exit 0
  fi
  if [[ "$rc" != 75 ]] && ! grep -qE "$gone" "$log"; then
    df -h . >&2
    exit 1
  fi
  [[ "$wait" == last ]] || { echo "::warning::the Flutter fixture's downloads failed; trying again in $wait s"; sleep "$wait"; }
done
output ready=false
# (A pull request's checkout is its merge with the base, which is the first parent.)
if git rev-parse -q --verify 'HEAD^2' >/dev/null && ! git diff --quiet 'HEAD^1' HEAD -- "$FIXTURE"; then
  echo "::error::the Flutter fixture could not be built: its downloads failed three times. This pull request changes it, so it needs the checks: run the job again."
  exit 1
fi
echo "::warning::the Flutter fixture could not be built (its downloads failed three times): the Flutter checks do not run this time"
