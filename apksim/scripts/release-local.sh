#!/bin/bash
# Makes a release's Mac package, draft and Homebrew cask on the owner's Mac, while GitHub checks the tag
# (docs/internals/releases-and-linux.md "Signing on the owner's Mac"). The repository variable RELEASE_SIGNING=local
# makes release.yml leave these steps out.
#   scripts/release-local.sh draft VERSION [NOTES.md]   once the tag is pushed: waits for its promoted package, signs and
#                                                       notarizes it, checks it, makes the draft and tags the images
#   scripts/release-local.sh tap VERSION                once the draft is published: checks the public download and
#                                                       puts it in the Homebrew tap
# Run it from a checkout of the tag. It needs a Developer ID Application identity in the login keychain, the notary
# profile apksim-notary (`xcrun notarytool store-credentials apksim-notary`; APKSIM_NOTARY_PROFILE names another) and gh.
# A failed `draft` can be run again: a package signed for the same commit and run is kept, and a complete draft goes on to
# the image tags. Publish only once it has said that the draft is ready.
set -euo pipefail
usage() { sed -n '2,12s/^# \{0,1\}//p' "$0"; exit 2; }
[[ $# -ge 2 ]] || usage
command=$1 version=$2 notes=${3:-}
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-+][0-9A-Za-z.-]+)?$ ]] || { echo "release-local.sh: $version is not a version" >&2; exit 2; }
[[ -z "$notes" || -f "$notes" ]] || { echo "release-local.sh: no file $notes" >&2; exit 2; }
[[ "$(uname -s)" == Darwin && -z "${GITHUB_ACTIONS:-}" ]] || { echo "release-local.sh: run it in a terminal on a Mac" >&2; exit 1; }
[[ -z "$notes" ]] || notes="$(cd "$(dirname "$notes")" && pwd)/$(basename "$notes")"
cd "$(dirname "$0")/.."
repo=aglose/apksim
tag="v$version"
archive="apksim-$version-macos-arm64.tar.gz"  # for `apksim use` of 0.112.0 and older
small="apksim-$version-macos-arm64.tar.xz"    # what everything else downloads
apk="apksim-testapp-$version.apk"
client=apksim-launcher.jar  # the JVM client, built with the package
work="${APKSIM_RELEASE_DIR:-$HOME/.cache/apksim-release}/$version"
say() { echo "$(date +%T) $*"; }
die() { echo "release-local.sh: $*" >&2; exit 1; }

# "draft NAMES", "published NAMES" or nothing. By the list: a draft has no address by its tag.
# (The Linux tarballs, which linux-tarballs.yml adds once a release is published, are left out.)
release_state() {
  gh api --paginate "repos/$repo/releases?per_page=100" \
    --jq ".[] | select(.tag_name == \"$tag\") | (if .draft then \"draft\" else \"published\" end) + \" \" + ([.assets[] | select(.state == \"uploaded\") | .name | select(contains(\"-linux-\") | not)] | sort | join(\" \"))"
}
wanted="$(printf '%s\n' "$archive" "$small" "$apk" "$client" SHA256SUMS | LC_ALL=C sort | paste -sd ' ' -)"

# Waits until job NAME of run RUN has succeeded; fails when the job or its run ended otherwise, or GitHub cannot be asked
# for five minutes.
wait_job() {
  local run=$1 job=$2 state misses=0
  while :; do
    if state=$(gh run view "$run" -R "$repo" --json status,jobs --jq ".status as \$s | [.jobs[] | select(.name == \"$job\")][0] | \"\(\$s) \(.conclusion // \"\")\""); then
      misses=0
    else
      state="" misses=$((misses + 1))
      [[ $misses -lt 30 ]] || die "could not read run $run"
    fi
    case "$state" in
      *" success") return 0 ;;
      *" failure"|*" cancelled"|*" skipped"|*" timed_out"|"completed "*) die "$job of run $run: $state" ;;
    esac
    sleep 10
  done
}

# Says on GitHub how signing went, in the environment that release.yml's `notarize` job uses. Without it the environment
# kept showing the last thing GitHub did there: 0.103.0 was signed here, and its page stayed red over jobs that GitHub had
# dropped. Only a record: a release does not fail for it.
deployment=
record() {
  local state=$1 text=$2
  if [[ -z "$deployment" ]]; then
    deployment=$(printf '{"ref":"%s","environment":"mac-signing","description":"release-local.sh","auto_merge":false,"required_contexts":[]}' "$tag" |
      gh api "repos/$repo/deployments" --input - --jq .id) || deployment=
  fi
  if [[ ! "$deployment" =~ ^[0-9]+$ ]] ||
     ! gh api "repos/$repo/deployments/$deployment/statuses" -f "state=$state" -f "description=$text" >/dev/null; then
    say "could not record on GitHub that signing is at \"$state\""
  fi
}

# From here until `trap - EXIT`, any way out is a failure of signing. Not before the package is there: one that was built from
# the tag is signed on GitHub, whose own record it would hide.
record_signing() {
  trap 'record failure "Signing on the owner'"'"'s Mac failed"' EXIT
  record in_progress "Signing on the owner's Mac"
}

commit=
tag_commit() {
  # The tag as GitHub has it, and this checkout on it: the scripts and the cask that are used are the tag's.
  commit=$(git ls-remote "https://github.com/$repo" "refs/tags/$tag" "refs/tags/$tag^{}" | awk '{c=$1} END {print c}')
  [[ -n "$commit" ]] || die "GitHub has no tag $tag"
  [[ "$(git rev-parse HEAD)" == "$commit" ]] || die "this checkout is not at $tag (git worktree add --detach DIR $tag)"
}

draft() {
  tag_commit
  local run="" state signed
  # Or GitHub would sign and draft it too.
  [[ "$(gh variable get RELEASE_SIGNING -R "$repo")" == local ]] ||
    die "the repository variable RELEASE_SIGNING is not local, so GitHub signs this release (docs/internals/releases-and-linux.md)"
  state=$(release_state)
  case "$state" in
    published*) die "$tag is published already" ;;
    ""|"draft $wanted") ;;
    *) die "$tag has an incomplete draft ($state): delete it (gh release delete $tag) and run this again" ;;
  esac
  # This commit's run: a tag that was moved has an older one, and a new one is listed some seconds after the push.
  for _ in $(seq 24); do
    run=$(gh run list -R "$repo" --workflow release.yml --event push --branch "$tag" --commit "$commit" --limit 1 \
      --json databaseId --jq '.[0].databaseId // empty') || run=
    [[ -z "$run" ]] || break
    sleep 5
  done
  [[ -n "$run" ]] || die "no release.yml run for $tag at ${commit:0:9}"
  wait_job "$run" promote
  # A full rerun can replace promoted-dist under the same run id.
  local artifact
  artifact=$(gh api "repos/$repo/actions/runs/$run/artifacts?name=promoted-dist" --jq '.artifacts[] | select(.expired == false) | .id')
  [[ "$artifact" =~ ^[0-9]+$ ]] || die "expected one unexpired promoted package and image set. Check whether GitHub is building from the tag instead"
  work="$work/${commit:0:9}-$run-$artifact"
  mkdir -p "$work"
  signed="$work/signed"
  if [[ -z "$state" ]]; then
    if [[ ! -f "$signed/SHA256SUMS" ]]; then
      rm -rf "$work/dist" "$signed"
      gh run download "$run" -R "$repo" -n promoted-dist -D "$work/dist" ||
        die "run $run has no promoted-dist: a package built from the tag is signed on GitHub (release.yml notarize)"
      record_signing
      say "signing and notarizing"
      scripts/notarize-release.sh "$version" "$work/dist" --local
      say "checking the signed package"
      scripts/notarize-release.sh "$version" "$work/dist" --verify
      mv "$work/dist" "$signed"
    else
      record_signing
      say "using the package signed before"
      scripts/notarize-release.sh "$version" "$signed" --verify
    fi
    trap - EXIT
    record success "Signed, notarized and checked on the owner's Mac"
    say "waiting for the tag's full checks"
    python3 scripts/release-gate.py "$tag" "$commit" --release "$run" --wait
    [[ "$(gh api "repos/$repo/actions/runs/$run/artifacts?name=promoted-dist" --jq '.artifacts[] | select(.expired == false) | .id')" == "$artifact" ]] ||
      die "promoted package changed during signing"
    say "making the draft"
    local args=(--generate-notes)
    [[ -z "$notes" ]] || args=(--notes-file "$notes")
    (cd "$signed" && gh release create "$tag" -R "$repo" --draft --verify-tag --title "apksim $version" "${args[@]}" \
      "$archive" "$small" "$apk" "$client" SHA256SUMS >/dev/null) || die "the draft failed: check for a partial one (gh release view $tag) and delete it"
    state=$(release_state)
    [[ "$state" == "draft $wanted" ]] || die "the draft is not complete: $state"
  fi
  # A draft of the tag's older commit is complete too.
  gh release download "$tag" -R "$repo" -p SHA256SUMS -O - > "$work/draft-sums" || die "could not read the draft's SHA256SUMS: run this again"
  cmp -s "$work/draft-sums" "$signed/SHA256SUMS" ||
    die "the draft does not hold the package signed here for ${commit:0:9}: delete it (gh release delete $tag) and run this again"
  python3 scripts/release-gate.py "$tag" "$commit" --release "$run"
  say "tagging the images (do not publish the draft before they are)"
  local before images=""
  before=$(gh run list -R "$repo" --workflow release-images.yml --limit 1 --json databaseId --jq '.[0].databaseId // 0')
  gh workflow run release-images.yml -R "$repo" --ref "$tag" -f "version=$version" -f "run=$run"
  for _ in $(seq 30); do
    sleep 4
    images=$(gh run list -R "$repo" --workflow release-images.yml --branch "$tag" --limit 1 --json databaseId \
      --jq ".[] | select(.databaseId > $before) | .databaseId") || images=
    [[ -z "$images" ]] || break
  done
  [[ -n "$images" ]] || die "release-images.yml did not start: the images are not tagged, so do not publish; run this again"
  (wait_job "$images" tag) || die "the images are not tagged, so do not publish; run this again"
  say "the draft of $tag is ready, its images are tagged: https://github.com/$repo/releases"
}

tap() {
  tag_commit
  python3 scripts/release-gate.py "$tag" "$commit"
  local state sha dir
  state=$(release_state)
  [[ "$state" == "published $wanted" ]] || die "$tag is not published with its five files (${state:-no release})"
  [[ "$(gh api "repos/$repo/releases/latest" --jq .tag_name)" == "$tag" ]] || die "$tag is not the latest release: the tap stays as it is"
  dir=$(mktemp -d)
  trap 'rm -rf "'"$dir"'"' EXIT
  gh release download "$tag" -R "$repo" -D "$dir/dist" -p SHA256SUMS -p "$small"
  scripts/notarize-release.sh "$version" "$dir/dist" --tickets
  sha=$(shasum -a 256 "$dir/dist/$small" | cut -d' ' -f1)
  [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || die "no checksum for $small"
  # The noreply address: the account's own email never goes into public history.
  local who mail=7216340+aglose@users.noreply.github.com
  who=$(git config user.name)
  local cask tap_repo tap_dir probe_err
  for cask in apksim appsim ipasim; do
    tap_repo="aglose/homebrew-$cask"
    if [[ "$cask" != apksim ]]; then
      if ! probe_err="$(gh api "repos/$tap_repo" --jq .name 2>&1)"; then
        if [[ "$probe_err" == *"404"* || "$probe_err" == *"Not Found"* ]]; then
          say "skipping $tap_repo (repository does not exist yet)"
          continue
        fi
        die "could not check $tap_repo: $probe_err"
      fi
    fi
    tap_dir="$dir/tap-$cask"
    gh repo clone "$tap_repo" "$tap_dir" -- -q
    mkdir -p "$tap_dir/Casks"
    python3 scripts/render-cask.py --cask "$cask" --version "$version" --sha256 "$sha" \
      --out "$tap_dir/Casks/$cask.rb"
    (
      cd "$tap_dir"
      git add "Casks/$cask.rb"
      if git diff --cached --quiet; then
        say "$tap_repo already has $version"
      else
        GIT_AUTHOR_NAME="$who" GIT_COMMITTER_NAME="$who" GIT_AUTHOR_EMAIL="$mail" GIT_COMMITTER_EMAIL="$mail" \
          git commit -q -m "$cask $version"
        git push -q origin HEAD
        say "$tap_repo has $version"
      fi
    )
  done
}

case "$command" in
  draft) draft ;;
  tap) tap ;;
  *) usage ;;
esac
