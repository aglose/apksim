# Releases (Homebrew, install.sh) and the Linux image

Agent reference notes, moved out of AGENTS.md so they are read only when needed. A section another doc or a
code comment cites as `AGENTS.md "Name"` is in one of these files: AGENTS.md's index says which.

## Releases (Homebrew, install.sh)
`install.sh` and `apksim use` fetch SHA256SUMS first, then the `.tar.xz` if it lists one, else the
`.tar.gz` ("Two archives" below). Check the archive before extracting even on an
offline mirror. `scripts/first-use-check.py` runs the installer against a local mirror with
both files, each missing in turn, and a wrong checksum, for a release of each kind. For the measured download and action times
see [installation](../../website/docs/installation.md#measure-time-to-the-first-successful-tap).

The Mac package and both Linux images ship `scripts/throughput.py` beside `instrument.py` so an app can
measure its own suites without a checkout. The release checks run `--machine` from the package and the
images. The manual throughput workflow uses the image's own copy.

The Mac package includes the standalone interpreter behind `--engine art`. The default launch still uses
Robolectric. After jlink, `scripts/build-art.sh --package` builds `art.jar` (including SQLite), `art-plugin.jar`
and `art-plugin-api.jar` directly into the staged `work/`. The three JVM option files live in `art/`. Offline
WebView uses `work/runtime/libwebview.dylib` and native ARM64 libraries `work/runtime/libartelf.dylib`. Maestro can run the shipped `scripts/ArtMaestro.java` with
the linked JDK's compiler and a user's local Maestro jars. Explicit `APKSIM_JAVA` or `APKSIM_JDK` overrides
still work for the engine. The installed JDK takes precedence over `JAVA_HOME`.

HotSpot's CDS archive records the engine jar's path and modification time. Packaging runs ClassArchive's
three headless, offline fixtures with the linked Java and ships only `work/art.classlist`. On first use of
the bundled engine, `scripts/art-jdk.sh` runs `-Xshare:dump` synchronously against the installed jar, offline
and without running the user's APK. The archive goes into `STATE/cache/cds/art.jsa`, protected by the same
write restrictions as the default engine's per-APK cache. A move, upgrade or replaced jar invalidates the
stamp. Each replacement uses a private temporary folder and a rename, so existing launches keep their
mappings. A failed dump costs memory and launch time but leaves the engine usable. A source build still
produces its own `work/art.jsa` and `work/art.options`. `scripts/art-release-check.py` checks the read-only
install with a relative APK path and verifies that the packaged interpreter loads from shared classes.
The packaged class list is mode 0644 so each user can build a private archive. The check moves a
copy between launches, checks archive reuse and replacement, loads the SQLite and WebView adapters
through an offline plugin and verifies that the sandbox denies writes to the archive.
The default engine still launches before and after ART. The Mac package job then runs
`scripts/art-guest-check.py --art-install` on the read-only install with both Compose APKs.
The checks include translated GLES, file descriptors, remote providers and offline WebKit.

`scripts/package-release.sh VERSION` turns a built checkout (`scripts/setup.sh --no-train`) into
`dist/apksim-VERSION-macos-arm64.tar.gz`: the launcher, `apksim.jar`, `work/runtime/lib` (the runtime's class path,
with its own libraries relocated: translator-and-caches.md "The runtime's libraries"; `work/lib` does not ship; without `nativeruntime-dist`, whose
fonts and natives are already in `work/runtime`; android-all without its `native/` and `icu/`, which FastNativeLoader
reads from `work/runtime`, and Conscrypt with only its osx-aarch_64 library), `work/runtime` (only the fonts `fonts.xml`
names: six of the seven Noto Sans CJK weights and some Latin families are never opened), a jlink'ed JDK 24 in
`work/jre` (`work/jdk.path`), `work/testapp.sha256`, and `work/release` (the version). The test app is not in it
(`dist/apksim-testapp-VERSION.apk` beside it, a release file of its own): the first `train.sh` of an install downloads
it into `STATE/testapp-VERSION.apk` (`APKSIM_DOWNLOAD_URL` for a mirror or `file://` folder) and checks it against
that hash; offline, training fails with a line saying so and touches `STATE/train.failed` (so does a failed record or create stage of a background training): a launch tries again at most once an hour (the launcher passes `--background` and stays quiet meanwhile), `apksim --train` at once. 471 MB → ~312 MB (0.32.0 against this
change, measured locally). `work/release` makes the launcher keep its state (`STATE`: AOT cache,
`cache/`, `tmp/`, screenshots, autofill) in `~/Library/Application Support/apksim` (Linux: `$XDG_STATE_HOME/apksim`, else `~/.local/state/apksim`; `~/.apksim` before 0.99.0, moved once by `scripts/migrate-state.sh`: launch.md "State folders") rather than `work/` (`APKSIM_HOME` overrides either way;
`train.sh` and `ctl.py` follow the same rule), so the install folder can be read-only. The sandbox allows writes to
`STATE`, but never to what runs outside it (`scripts/check-sandbox-writes.sh`, Mac only, in CI's `startup-gate`
job and the release's Mac job): the install folder (a Homebrew install is outside the home folder, which alone was
denied before 0.71.0, so an app could rewrite its launcher), Homebrew's prefix, `/usr/local` and `/Applications`,
every `$TMPDIR/apksim-rt-<12 hex>` link to a `work/runtime/lib` (and the older `apksim-<12 hex>` ones) (training's launches load the jars it names; the launcher also
replaces one that points anywhere else), in `STATE` the startup cache (`app.aot*`), `testapp-*` and training's logs
and pid file, and in a checkout `work/`'s build outputs (`apksim.jar`, `art.*`, `art-*`, `lib`, `runtime`, the JDK and `jdk.path`,
`release`). The folder or file an option names (`--bundles`, `--network record`, `--record-profile`...) is opened by its
real path (`pwd -P`): the sandbox does not match one that goes through a link. Training's stages run outside the sandbox, so on macOS they work in a folder of their own in the home
folder (`~/.apksim-train.XXXXXX`, removed after), on a copy of the test app checked against the release's hash, with
a class cache, extracted libraries and resource table made there rather than read from `STATE/cache`, which apps may
write; the files of the class cache and table that `STATE` lacks are then put there, each by rename (a running
instance maps the table). Still app-writable, and only read by sandboxed launches: most of `STATE/cache` (except `cds` and `maestro-classes`; one app could plant translated classes
for another), and the standby sockets in `$TMPDIR`. A standby keeps the profile it booted with (`--stop-standbys`). Standbys are keyed by install folder plus `STATE`. A release has no AOT cache (it is tied to its folder and
JDK): the first launch without one, and the beam agent when it starts (`start_training` in the launcher; never a beamed launch, whose sandbox refuses the record stage's writes: issue 559; beside a test run too, which pays in all but short ones: docs/parallel.md "On CI"), starts `train.sh --headless` detached (`STATE/train.pid`, log `STATE/train.log`)
and goes on without it; a headless-trained cache is as fast as a windowed one (1.73 against 1.72 s). The launcher
follows a symlink to itself (Homebrew's and install.sh's `bin/apksim`). The tarball's `scripts/` must hold every sibling a shipped script imports or opens by
name (`package-release.sh` fails otherwise: 0.60.0 lacked `subsystem-audit.py`, which `crawl.py --keep-data` loads), and
release.yml's installed-release check runs a short `crawl.py --keep-data` from the unpacked, read-only tree.
The Mac release and Linux image ship `compat.py`, its public framework table `compat-stubs.tsv`, `subsystem-audit.py`
and `so-imports.py`. The packagers run `so-imports.py --loader-tables mac|linux` to freeze what the target's loader
binds (the shims' names and the census's `host-same` ones, per ABI) and the system library names, from the C sources and
`scripts/native-census.tsv`, in `scripts/compat-loader.json`. A source checkout reads them directly.
`.github/workflows/release.yml` builds a release candidate on every push to `main` that changes more than the docs, and
a `v*` tag makes the *draft* release out of it ("Releases from candidates" below). Container images in `release.yml`,
`release-images.yml`, `linux-tarballs.yml`, `ci.yml`, `corpus.yml`, and `throughput.yml` pin their GHCR namespace to
`ghcr.io/aglose/apksim` (overrideable via `vars.IMAGE_REPO`; forks still use `github.repository`) so existing pulls of
`ghcr.io/aglose/apksim` survive a repository rename. `packaging/homebrew/apksim.rb` is rendered by
`scripts/render-cask.py` (exposing `apksim`, `appsim`, and `ipasim` with `conflicts_with cask:` for the other two
casks) and pushed once the draft is published, by `scripts/release-local.sh tap` ("Signing on the owner's Mac" below)
or, without `RELEASE_SIGNING=local`, by the `tap` job (`TAP_DEPLOY_KEY` for `aglose/homebrew-apksim`, plus optional
`APPSIM_TAP_DEPLOY_KEY` / `IPASIM_TAP_DEPLOY_KEY` for `aglose/homebrew-appsim` and `aglose/homebrew-ipasim`); the
launcher and `scripts/use.sh` recognize `Caskroom/apksim`, `Caskroom/appsim`, and `Caskroom/ipasim`. Users run
`brew install aglose/apksim/apksim`. The full name adds the tap and trusts that one cask (Homebrew's `trust_fully_qualified_items!`):
in a terminal it asks y/n once (from 7.0.21), reading single keys, so commands to paste after it go on the same line with `&&`. Checked with Homebrew
7.0.22 in a fresh prefix and home folder; afterwards `brew upgrade apksim` works by the short name. The bare `brew install apksim` first
needs `brew tap aglose/apksim` and `brew trust aglose/apksim` ("Refusing to load cask ... from untrusted tap"; a local `brew tap-new`
tap is trusted, so a local test does not show it).
A cask, not a formula: Homebrew installs a bottle-less formula
only with current Command Line Tools ("CLT does not support macOS 26" stopped it here). The cask leaves quarantine in place. On publication the tap job downloads
the Mac tarball and checks its checksum and tickets before pushing the new cask.

### Two archives

A Mac release after 0.112.0 has the same tree twice: `apksim-VERSION-macos-arm64.tar.xz`, which Homebrew, `install.sh` and
`apksim use` download, and `.tar.gz`, the only name that `apksim use` and the beam page's version switch of 0.112.0 and older ask
for. Drop the `.tar.gz` once those need not reach new releases (`use.sh --check` takes either).
- **Why it is smaller.** Most of a release is jars, and deflated jars do not compress again. `scripts/store-jars.py` (from
  `package-release.sh`, once all jars are in place) stores their entries uncompressed, and xz then sees the classes. Measured on
  0.112.0's files: 352 MB as released, 311 MB with xz alone, 308 MB with stored jars and gzip, 206 MB with both (xz -9; 222 MB with -6).
- **What it costs.** The installed folder is 757 MB instead of 524, and macOS's tar takes ~9 s to unpack the xz against 1.2 s, so above
  roughly 150 Mbit/s an install takes as long as before. Launches of the test app were as fast, with and without the startup cache
  (1.06-1.42 s against 1.05-1.42 s; 1.44-1.46 s against 1.49-1.53 s), on few runs each and a busy Mac.
- **Where it is made.** Only `notarize-release.sh`'s `repack` writes the `.tar.xz`, from the tree it has just signed: candidates,
  `promote-release.py` and the `package` job keep the `.tar.gz` alone. `--verify` compares the two archives' entries and bytes and
  runs the rest of its checks on the `.tar.xz`; `--tickets` needs that one only. xz -9 took ~4.5 min of CPU on the owner's Mac.
- Unpack with `/usr/bin/tar`: macOS's reads xz by itself, a GNU tar on PATH needs an `xz` command.
- Not done: the Linux tarballs and images, and downloading parts after the install. The parts a default launch of the test app
  does not read (`art.jar`, the CJK font, the JDK's `ct.sym`) are ~34 MB of the xz together, and each would need a way to work offline.

### The JVM client

`package-release.sh` also runs `scripts/build-client.sh` and puts `apksim-launcher.jar` (docs/jvm-client.md) beside the
tarball, so the jar is built once, from the candidate's commit (`client/` is not in `INERT`, so its source is the tag's),
and goes wherever the test app goes: the `dist` artifact, `promote-release.py mac` (which checks its hash and copies its bytes),
`notarize-release.sh` (which checks it and lists it again in `SHA256SUMS`; it is Java classes alone, with nothing to sign), and
the one `gh release create --draft` of whichever path makes the draft: `release-local.sh`, `promoted-draft` or `draft`. Nothing
adds it afterwards. A draft without it is incomplete to `release-local.sh`. Its name has no version, as
nothing in it does, so promoting does not rename it and `releases/latest/download/apksim-launcher.jar` works.
`APKSIM_PACKAGE_DIR_ONLY=1` leaves it out. The `package` job runs `client-check.sh --jar` with it against the installed release.
`startup-gate.yml` checks all of its anchor's `SHA256SUMS`, so it fetches the jar too: a file added to the list must be added
there first, or the gate fails once such a release becomes the anchor. Releases up to 0.111.0 have no jar.

### Local Developer ID signing and notarization

On a Mac with a Developer ID Application identity, use its hash from
`security find-identity -v -p codesigning` as `APKSIM_SIGN_IDENTITY` for `scripts/package-release.sh`.
It signs the staging copy before making the tarball or returning a directory. With
`APKSIM_NOTARY_PROFILE` set too, it sends a ZIP of that tree to Apple and waits for acceptance before packaging.
Create the profile once with `xcrun notarytool store-credentials apksim-notary` and follow the prompts.
Keep credentials in Keychain. Neither variable is set by release.yml.

For a trial on a disposable, unpacked Mac release, run
`python3 -I scripts/sign-macos.py DIR --identity HASH` once. Then run
`python3 -I scripts/sign-macos.py DIR --already-signed` to check signatures, adding
`--profile apksim-notary` to submit the checked tree. After acceptance the script checks each binary with
`codesign --verify -R=notarized --check-notarization`, as Homebrew does for a standalone executable.
Ticket lookups retry with backoff for up to ten minutes across the tree without resubmitting.
Use `--already-signed --check-notarization` on an unpacked tarball to repeat that check without submitting.
The ZIP is for Apple only. The tarball has the
same signed binaries and no stapled ticket. Check an actual quarantined install before changing the tap.

The script signs the JDK and native runtime, including Conscrypt's library inside its jar, and removes
the Intel-only sqlite4java library from the staged shadows jar. Java and the JDK's tools beside it get
`JAVA_ENTITLEMENTS` for JIT, executable memory, the launcher's dyld preloads and libraries signed by others.
The last (`com.apple.security.cs.disable-library-validation`) is for libraries the user chooses: ANGLE from the Android
SDK's emulator or `APKSIM_GLES_DIR`, which Flutter apps need, and `--jvm -agentpath:...`. Temurin's own signature has it;
re-signing replaces that list, and releases 0.99.0 to 0.103.0 went out without it, so their java refused every ANGLE
("different Team IDs") and Flutter apps exited with 10 (issue 1207). It is no new exposure: whoever
can start this java can already have it run any class, which may call native functions and make memory executable, and
the ELF loader runs an APK's own machine code.
The check is `sign-macos.py DIR --check-java signed`: it reads the entitlements back, then has java load
a one-line agent that `cc` just built. `--check-java ad-hoc` does so with a copy of java signed the same way but by
nobody, which needs no key; without that entitlement the copy does not even start, as the JDK's own libraries are
someone else's to it. The check tries that first, and warns on a Mac that lets it start: there it shows only that the list is right. Checked on 0.103.0: `signed` refuses it, and a copy whose java was re-signed ad hoc with the new
list shows a Flutter release app.
The tools (`jcmd`, `jfr`, `keytool`, `javac`...) start a JVM each, so they need the same list. 0.99.0 to 0.103.0 gave it to
java alone, and each of the 13 tools tried in the published 0.103.0 crashed as it started (exit 133); apksim uses none of them,
so nothing failed. `--check-java signed` reads every tool's list too and starts `jcmd`.
The one other program with a hardened runtime exception is `work/runtime/apksim-jsengine`. It gets only
`com.apple.security.cs.allow-jit` (`JSENGINE_ENTITLEMENTS`) so JavaScriptCore can compile scripts. Both
`build-native.sh` and release signing give it that entitlement, and `--check-java signed` checks its list too.
Two rules keep signing from breaking what was tested before it:
- **Nothing is taken unseen.** Before the first signature, `check_dropped` compares what each program came with to what it
  will get, and stops at a difference that `NOT_KEPT` (`debugger`, for `jhsdb` on a running process, and two that only Homebrew's openjdk has) or `NEEDS_NONE`
  (`jspawnhelper`) does not give a reason for. Libraries are left out: only the program's entitlements count.
- **The `package` job tests a signed copy.** `sign-macos.py DIR --ad-hoc` signs the unpacked release as a real one is, but by
  nobody (no key, no timestamp), before the training, launch, crawl and evidence checks run on it. The tarball stays
  unsigned. An ad hoc signature has no team, so it says nothing about the certificate or Apple's tickets: `--verify` does.
Checked on 0.98.0 signed ad hoc (it has Temurin's signatures): 12 tools start, it trains and reaches its first frame.
A signed 0.98.0 copy trained headlessly and
reached first frame with `--no-network`. All 24 loader and bitmap cases in the local test APK passed across
the default, `--move-shared-data` and `--skip-library` runs. Signature verification passed after a ZIP round trip and failed on a
copy with the client signature removed. Apple accepted the test ZIP without issues. All 86 binaries passed
the ticket check after unpacking the local tarball. The read-only copy with quarantine set reached first frame
through a symlink with a canonical APK path (a path containing `/../` failed adding the APK asset path).

### Signing on the owner's Mac

How releases are made since 0.103.0, whose signing job GitHub dropped three times for want of a Mac ("not acquired by
Runner of type hosted"). The repository variable `RELEASE_SIGNING=local` makes release.yml skip `notarize`,
`promoted-draft` and `tap`; the tag's run still promotes the candidate and runs the legs on the images, all on
Linux. The separate tag CI and startup workflows still need Macs ("Release branches" says which). From a checkout of the tag:
- `scripts/release-local.sh draft VERSION [NOTES.md]` waits for the `promote` job, downloads its `promoted-dist`
  artifact, signs and notarizes it (`notarize-release.sh --local`: the login keychain's one Developer ID Application
  identity and the notary profile `apksim-notary`), runs the same `--verify` as the workflow (tickets, quarantine, a
  read-only install's first frame, `--check-java signed`), makes the draft, then starts `release-images.yml` on the tag and waits for it.
  `release-images.yml` (Linux, about a minute) takes the digests from the run's `promoted-images` artifact, checks
  each image's version and tags `VERSION-amd64`, `VERSION-arm64` and `VERSION`, only while the release is a draft:
  a published version's tags never move. The registry is written by the workflow's token, so the Mac needs none.
- `scripts/release-local.sh tap VERSION`, after publishing, checks the public download as the `tap` job does
  (`--tickets`) and pushes the cask, only for the latest release and with the noreply address.

`draft` records how signing went as a deployment of the tag to the `mac-signing` environment (in progress, then success or
failure), as the `notarize` job does by itself. Without that the environment kept showing GitHub's last attempt: 0.103.0
was published while its page stayed red over jobs that GitHub had dropped. A record that cannot be made is only a message.
Tried against a stand-in for `gh`, not yet in a release.

It works in `~/.cache/apksim-release/VERSION` (`APKSIM_RELEASE_DIR`), about 1 GB to delete afterwards. A failed `draft`
is run again: a package signed and checked for the same commit and run is kept, never one of a tag that was moved since.
Publish only once `draft` has said that the draft is ready: `:latest` needs the version's image tags, and
`release-images.yml` tags nothing for a published release.

The credentials stay in the login keychain, never in the repository's secrets. What keeps workflows from them is that a
self-hosted job runs in a virtual machine of its own, or as a separate user that holds no keys (docs/startup-gate.md "A
self-hosted Mac"); that `--local` refuses
to run in a workflow only stops an accident. Main's candidates and tags are still packaged on GitHub's machines, a release branch's candidate on the owner's. One thing is
weaker than on GitHub: `--verify` launches the packaged app, in apksim's sandbox, and the packaged java (`--check-java`), outside it, on the Mac that has the identity, where
the workflow removes its keychain first. Signing 0.103.0 this way took about 7 minutes from the promoted package to the checked one.

Without the variable everything is signed on GitHub as below, and so is a package built from the tag because its
promotion failed. To go back for one release: `gh variable delete RELEASE_SIGNING`, then rerun the whole tag run
(`gh run rerun RUN`) while it has no release.

`gh workflow run release-images.yml -f version=0.0.0-dryrun.SHA7 -f run=RUN -f check-only=true` checks the images of a
manual `promote` run of release.yml and tags nothing.

### Release signing in Actions

Only a push of a release tag runs `notarize` on a hosted Mac, and not with `RELEASE_SIGNING=local` (above). Restrict the `mac-signing` environment
to tags matching `v*`. Its four environment secrets are `MAC_CERTIFICATE` (base64 of a password-protected
PKCS#12 export containing one Developer ID Application certificate and private key),
`MAC_CERTIFICATE_PASSWORD`, `MAC_APPLE_ID` and `MAC_APP_PASSWORD` (a dedicated app-specific password).
Keep these out of repository secrets. The signing job reads the team from the identity and uses a temporary
keychain. It puts that keychain first on the hosted runner’s search list during signing and restores the list
on exit. With only `codesign --keychain`, the first 0.99.0 run found the identity with `security find-identity`
but failed signing Conscrypt with “The specified item could not be found in the keychain”. The certificate
chain lookup uses the search list even with an explicit identity. Only the signing step receives those secrets. Missing credentials or a rejected submission stop the tag.

`scripts/notarize-release.sh VERSION dist` checks the hashes of its three files, unpacks the promoted or rebuilt tarball, signs
and submits it, then repacks it as the two archives and updates SHA256SUMS. A fresh step runs the same script with `--verify` to
check the final archives, including all tickets, and launch the test APK headlessly through a symlink with quarantine
and a read-only installation, then `--check-java signed`. Only `notarized-dist` feeds either draft job. The tap uses `--tickets` on the
published download (the `.tar.xz`) without the other files. PRs, main builds and manual dry runs have no signing step;
the `package` job signs a copy ad hoc and tests that (above), and runs `--check-java ad-hoc`, so a missing entitlement fails before a tag.

### Releases from candidates
A tag used to build and check everything itself: ~20 min from tag to draft (20.6 min on average over 0.79-0.82, 22.9
over the 20 releases to 0.82), most of it the image legs (10-14 min; crawl the longest) after a ~6 min build. Every
release tag is on the docs commit 1-7 min (median ~2.4) after the last code merge, so nothing that waits for a build
started at the merge, let alone its legs, can be much faster; a build started *by* the merge can.
- **Candidates.** A push to `main` builds the release as version `0.0.0-ci.SHA7`: `apks` (the test app, once),
  `image` per architecture, pushed as `ghcr.io/aglose/apksim-candidate:ARCH` (a tag each push moves) with the digest
  in the `candidate-ARCH` artifact, and `package` (the tarball, checked as an installed copy as before; the `dist`
  artifact). Artifacts are kept 7 days. No legs on `main`: ci.yml checks every change, and the legs run on what is
  released. `image` and `package` start after `apks` (beside it, they waited for its artifact on their runners, up to half
  an hour while it was queued: scripts-docs-ci.md "How long a pull request waits"), and the Mac job no longer builds a
  test app of its own (4.7 of its 8.6 min): the tarball's `testapp.sha256` and the release's test app are `apks`'s,
  the one the images train on. A newer push to `main` cancels the older run. A push that changes only `docs/`,
  `website/`, `.claude/`, README.md, AGENTS.md or CLAUDE.md builds none (`paths-ignore`; path filters never apply to
  tags), and `promote-release.py`'s `INERT` is the same list: keep them in step.
- **Promotion.** On a tag, `promote` (`scripts/promote-release.py promote`) takes main's newest release.yml run whose
  commit is the tag's or comes before it with only `INERT` paths changed since (GitHub's compare API: no clone), waits
  for its artifacts, and gives the candidate the version. The tarball is re-packed with `work/release` and the top
  folder renamed and README.md the tag's, every other entry's header and bytes as they were; it refuses a candidate
  whose files name its version anywhere else, entries outside the top folder, or a test app whose hash is not
  `work/testapp.sha256`. Each image gets one layer on top that rewrites the files the Dockerfile's last RUN stamps
  (`work/release`, `app.aot.release`, checked to be the only files there) and the version label, through the registry
  API: only manifests, the config and that layer are read or sent, so it takes seconds, and the candidate's layers are
  the release's (gzip or plain tar: a push of a loaded image can send them as they are, as `promote-check`'s arm64 one,
  loaded on an amd64 runner, did). The candidates are in a package of their own (below), so each layer the released
  image's package lacks is first mounted from theirs (`POST .../blobs/uploads/?mount=DIGEST&from=aglose/apksim-candidate`,
  with a token that may also pull there): the registry links the blob and no bytes move. A registry that opens an
  upload instead gets the layer copied through a temporary file, checked against its digest (the upload is deleted if
  that fails). Both images and their OCI index are pushed by digest and checked by reading them back.
  After Mac notarization and verification, `promoted-draft` creates the draft and applies the tags `VERSION-ARCH` (now plain image manifests, without the build's provenance attestation) and
  `VERSION` (the index), last, so that no tag names a release that was not made. The stamp layer keeps the candidate's
  file times and the history entry its creation time, so promoting a candidate as the same version again gives the
  same digests. Measured locally on 0.82.0's files: the tarball re-pack 11 s, byte-identical runs, and the re-packed
  0.82.1 trained and reached its first frame as an installed copy; the image steps against a fake registry seeded with
  0.82.0's manifests. `scripts/promote-release-check.py` (CI quick check) does the same on made-up data.
- **Alongside notarization**, `check` runs the legs on the released images (pulled by digest) with the candidate's test app:
  on each architecture the smoke test in six and the androidTest suite in four (a pull request runs one of the
  x86_64 ones; scripts-docs-ci.md "How long a pull request waits").
  The tag also runs full CI and startup-gate independently of main's queues and path selection. The startup job
  uses the self-hosted Mac when `STARTUP_GATE_RUNNER` is set. `verified-release` checks every image leg and waits up to two hours for both workflows.
  `scripts/release-gate.py` checks job names and conclusions (including Flutter and Mac native), the current tag,
  and ancestry on main or the version's release branch. A skipped, missing or cancelled test blocks both drafting paths and versioned image tags.
  Hosted runner acquisition failures on all three workflows get the same two retries as main. For other
  failures, re-run the failed tag checks first, then the failed release jobs. For a skipped job re-run the
  entire tag CI workflow. Expired candidate or promotion artifacts require a rebuild before drafting. A renamed or added matrix leg needs the list in
  release-gate.py updated. Local signing keys its cache by promoted artifact id too, since a rerun can replace it.
  Run the gate again before publishing. It also guards release-images, the tap and latest. GitHub's manual Publish
  button itself is outside Actions. The older tag-to-draft timings below predate these checks.
- **Release branches.** A release from a branch `release/X.Y.Z`, so that `main` keeps taking merges while it is made (a
  code merge cancels main's candidate: 27 of the 30 newest runs on 28 December 2026 ended that way, and 0.109.0 had to
  hold every merge while its Mac job waited for GitHub). A manual run of release.yml on such a branch builds a
  candidate. `find_candidate` takes the tag's version's branch first, then `main`. Pushes to the branch start nothing, so a
  code fix there needs a new manual run, which cancels the older one, and a docs commit needs none (`INERT`). Its image
  tags are `apksim-candidate:ARCH-release`, as main's could move between the push and the reading of the digest.
  `release-gate.py` takes a tag on `main` or on its version's branch, so the branch stays until the release is
  published and in the tap. The branch has no required checks: what guards the release is the tag's own full run.
  - **ci.yml runs on the branch before the tag** (`gh workflow run ci.yml --ref release/X.Y.Z`), since a tag needs jobs that no
    pull request waits for. `release-gate.py vX.Y.Z SHA --before-tag` asks for that run's success at SHA, or at a commit that
    only `INERT` paths follow, with every job of the tag's list but `visual-diff` (it compares with main, and a manual run has
    none). `scripts/hooks/pre-push` runs it for a version tag; `APKSIM_TAG_UNCHECKED=1` passes over it. The tag's own run is
    still needed in full. Why: `mac-native` had failed in each of main's runs for seven hours when 0.112.0 was tagged, the last
    time 13 minutes before, in the very test that then failed on the tag. Nobody had looked, as `main-triage.py` took the job for
    advisory (it no longer does), and the public tag was moved. In the
    last days of December 2026 about one finished `mac-native` in three failed on main and on tags, by at least seven different
    faults, several of them checks that a slow Mac was too late for. A docs commit can still fail the tag's quick checks that
    read docs: the release skill runs `known-gaps-check.py --static` by hand and leaves `docs/stub-census*` alone.
  - `package` goes to the self-hosted Mac (`PACKAGE_RUNNER`) and `apks` to the Linux machine (`LINUX_RUNNER`), and the
    tag's `startup-gate` to the Mac (`STARTUP_GATE_RUNNER`) and its `minified`, `instrument-checks` and `quick-checks` to
    the Linux machine. Another attempt of each uses GitHub's.
  - Still on GitHub: the images (they need a token that writes packages, and one an arm64 Linux machine), the legs, the
    tag's other CI, and `mac-native`, which needs a hosted Mac: the self-hosted Mac's virtual machine refuses
    VideoToolbox's Constrained Baseline profile.
  - The Mac that packages may run a newer macOS than users have (27.3 when this was written): clang then builds for that
    version alone, and the check of the installed release, on the same machine, passes. So `build-native.sh` sets
    `MACOSX_DEPLOYMENT_TARGET` to 15.0, what `macos-15` gave every release before, `package-release.sh` refuses a native
    file that needs more, and the job records SDK 15.5 as before, since AppKit goes by it.
  - Checked offline only (`promote-release-check.py`, `release-gate-check.py`, `runner-hook-check.py`), not yet in a release.
- **Fallback.** No candidate (none built, its run failed or was cancelled, its artifacts expired, or the commits since
  change more than `INERT`), or promotion fails. In those cases the tag rebuilds, checks and signs the package, its tags
  moving only once every leg and Mac notarization and verification passed. The fallback starts when `promote` gives up, not before: a candidate still
  building is waited for (up to 40 min), since a fallback would need the same runners. A tag that has a release
  already, draft or published, fails in `promote` and builds nothing, so a re-run never moves a made release's image
  tags (the release list is read first, and a failure to read it fails too): delete the release, then push the tag
  again. A failure after promotion in signing, drafting or image tagging stops the workflow. The promoted draft
  is deleted if image tagging fails.
- **Trying it.** Pull requests that build both the tarball and the images run `promote-check`: the same commands
  against a `registry:2` service, then the promoted amd64 image's `--version` and the unpacked tarball. A manual run
  with `promote` set promotes main's candidate for its commit as `0.0.0-dryrun.SHA7` by digest only (no tag, no
  release) and runs the legs on that: the tag's path on ghcr.io without releasing. `promote-release.py candidate
  [--commit SHA] [--version VERSION]` says which run a tag would promote.
- **Mac runners** are now on the release's critical path when the tag comes soon after the merge: the candidate is
  ready when its slowest job is, and its Mac job can wait for a `macos-15` runner. Most wait seconds (median 4 s over
  12 release.yml runs before #747); 0.82.0's waited 5 min and #746's candidate 5.1 (its tarball then came 10.1 min
  after its run was created, its images at 3.3 and 3.9), and this change's own pull request waited 10+ min with no
  other macOS job of the account running (GitHub's capacity). The old flow hid such a wait behind the 10-14 min of
  legs.
- **Measured** on the first candidate (#747's merge, 2026-12-04): main's run, created 12 s after the merge, had the
  test app 2.0 min after that, the Mac tarball 3.7, the arm64 image 4.0 and the amd64 one, pushed, 4.5. A manual
  `promote` run started 2.75 min after the merge (the median gap from the last code merge to the tag over the last 20
  releases is 2.7) found it, waited 97 s for it, re-packed the 329 MB tarball in 15 s and promoted both images on
  ghcr.io: its promote step ended 2.4 min after the run was created, and all 12 legs then passed on the promoted
  images, pulled by digest. A second one, on a docs commit after the merge (where releases are tagged), found the same
  candidate across that commit and, with nothing to wait for, ended 1.2 min after it was created (the tarball's
  download and re-pack 43 s, both images 16 s). A third, from a copy of release.yml that walks a tag's whole path on
  main's head (#748's docs commit) under the name `dryrun-SHA7`, timed it end to end: the guard, the promotion, the
  draft with its three files (`gh release create --draft`, deleted after) and the three image manifests (written back
  by digest, not tagged) were done 1.26 min after the run was created, the draft step taking 19.5 s and the image
  writes 3.7 s. That is ~1.3 min from tag to draft with the candidate built and ~2.8 with it still building, as in
  the first run, against 20.6 on average over the last four releases. With these times (and the second run's slower
  1.2 min of promotion when the candidate is built) and the last 20 releases' gaps: 2.8 min on average, 4.65 at worst
  (a tag 0.9 min after the merge), all under a quarter of 20.6.
- **0.83.0**, the first release made this way, tagged on its docs commit 23 min after #746's merge (whose candidate
  was built): from the tag's `git push` to the complete draft with the image tags moved, 1.27 min (the run created
  5 s after the push began, its runner 5 s later, the guard 1.2 s, the promotion 45 s, the draft with its three files
  12.6 s, the three image tags 4.1 s), against 20.6. All 12 legs then passed on the released images, 12 min after
  the draft.
- **The candidates' own package** (`ghcr.io/aglose/apksim-candidate`, tags `amd64` and `arm64`; through release
  0.96.0 they were `ghcr.io/aglose/apksim:candidate-ARCH`). The package's page on GitHub offers its newest pushed tag to pull, so
  after every merge it said `docker pull ghcr.io/aglose/apksim:candidate-amd64`, not a release. Now the released
  image's package gets pushes from releases only (and a dry run's untagged ones). The first push from `main` makes the
  new package with the workflow's token, which gives this repository's workflows access to it; it is private until
  made public in its settings, which nothing needs (only `promote` reads it). Checked: `promote-release-check.py`
  (a fake registry with two repositories: mounted, not mounted and copied, a mount answered 403, a read that ends
  early, a `PATCH` stored and answered 502, a layer that reads back wrong), and by hand against `registry:2` with a
  released arm64 image as the candidate: 14 layers mounted in 0.1 s, the same digest as promoting within one
  repository; with an upload opened instead, and with the mount answered 403, 14 layers copied in 3.3 s (under
  50 MB peak memory); with one `PATCH`'s answer lost, that upload deleted and the layer sent again; the same digest
  each time and the result pulled and run. A copied layer's `PATCH` and `PUT` are never sent twice to one upload
  (registry:2 appends: the layer would be there twice and fail its digest): a failed upload is deleted and a new
  one opened, three times at most. A candidate is taken from the target's repository or from `TARGET-candidate`
  and no other. `promote-check` does the mounted case in CI. Not checked before it ran on `main`: that
  ghcr.io lets the workflow's token create the package, and that it honours the mount (else the copy runs, ~1 GB an
  image); `promote` failing either way builds the release from the tag, as before. The two old `candidate-ARCH` tags
  stay in the released image's package, on the last build pushed to them, until deleted by hand (its page, "Manage
  versions").
- **Not done:** the images still compile FFmpeg on every build (~64 s on amd64, in the candidate's critical path);
  the untagged candidate and dry-run images stay in their ghcr packages (nothing deletes old versions).

## Notices
`licenses/components.tsv` lists what the Mac package and the Linux image redistribute, `licenses/*.txt` holds the texts,
and `THIRD-PARTY-NOTICES.md`'s tables are written from the list (`scripts/notices.py --write`). Both packages ship all
three, so a tool that bundles apksim copies one folder. Before this the file named the jars but not what is inside them:
Android's `libandroid_runtime` alone has Skia, FreeType, HarfBuzz, ICU, Adobe's DNG and XMP SDKs, libjxl, TensorFlow Lite
and some twenty Rust crates, and the framework jar has Bouncy Castle, Media3, Cronet and Kotlin under Android's names.

- **Checks.** `--check` (the `changes` job, so also for a change of texts alone): list, texts and tables agree.
  `--artifacts work/runtime` (a quick check, about 2 s): every jar, every Java library in them (repackaged ones
  too, where their own name is left in the longer one), source path left in a native library (`external/PROJECT`,
  `crates/NAME`, `rust/deps/NAME`), font licence and hyphenation file is on the list. `--package DIR mac|linux`:
  `package-release.sh` before it packs, and `ci-smoke.sh`'s `device` part in the image, which also looks for the licence
  of each Ubuntu package and of the Java runtime. `package-linux.sh` runs it too, on the tarball it copies out of the
  image; that has none of the image's Ubuntu packages.
- **What it cannot see.** A Java library repackaged under a name of Android's own (RAPPOR), code pasted into another
  project (RSA's MD5 in Adobe's SDKs), and a C library that leaves no path in a binary (FreeType, HarfBuzz, SQLite,
  GCC's own runtime). They were
  found by their symbols: `llvm-nm` of the Mac's `libandroid_runtime.dylib` and of Linux's
  `librobolectric-nativeruntime.so`, which are not stripped. Do the same after a Robolectric upgrade.
- **Where the texts are from.** AOSP's `external/PROJECT` at `android-17.0.0_r1`; for what is not AOSP's, the project's
  own repository or the jar itself. `fonts.txt` is `--fonts work/runtime`; `hyphenation.txt` joins the `NOTICE` of
  each language in `external/hyphenation-patterns`.
- **Not done.** No archive of the GPL, LGPL and MPL sources is published beside a release: the notices say where each
  source is.

## Linux / Docker
`docker/Dockerfile` builds a headless image for linux/amd64 (`scripts/docker-build.sh`; Colima with Rosetta on this
Mac) or linux/arm64 (`scripts/docker-build.sh TAG --platform linux/arm64`: native in Colima here, no Rosetta).
`HostOs` picks `.so` vs `.dylib` and the APK ABI (`x86_64` on x86_64 Linux, `arm64-v8a` on the Mac and arm64 Linux);
on Linux the window, Metal and VideoToolbox are skipped (headless, CPU shaders; MediaCodec's video decoders are
libavcodec there, see "Video"). `native/linux/` holds the
bionic→glibc shim and a JNI bridge; `elfloader.c` is shared, with `#ifdef`s. On arm64 Linux, glibc owns TPIDR_EL0,
and on the Mac Darwin's TPIDRRO_EL0 belongs to the host, so the loader rewrites Android code's `mrs xN, tpidr_el0`
into `adrp` of a read-only page after each module (stack guard at +0x28, TLSDESC offsets from it), and on Linux the
shim boxes `pthread_mutex_t`/`pthread_attr_t` (glibc's are bigger there).
Robolectric's Android 15+ runtime is android-all's `libandroid_runtime`, which ships `native/linux/aarch64/` directly
in the Android 17 jar. Google's Android
build tools are x86_64-only on Linux: arm64 CI jobs get the test APKs from an
x86_64 job, and have no adb. Use JDK 24 there: JDK 25's AOT record mode rejects translated classes. See docs/linux-docker.md.
Memory in the image (docs/linux-docker.md "Memory", docs/perf-plan.md "Memory in the Linux image"): an idle instance of
the test app is ~330 MB resident on arm64, ~200 of it private (413 and 324 before the heap trim, the cache in place and
the launcher's `-XX:TrimNativeHeapInterval=5000`). `stats` footprintMb is VmRSS there, which counts shared file pages:
compare the anonymous part (`/proc/PID/smaps_rollup`) or PSS when the question is what one more instance costs, and
read it 40 s after the first frame (settling work refills eden once after the first trim). Under Rosetta the amd64
image holds 160-180 MB more, the translator's. `apksim serve` keeps one warm-launch standby by default in the image
(~56 MB of cgroup memory on arm64, ~105 MB on amd64; launch.md "Warm launches"). A cache volume must be writable
(`cache/apk-cache.lock`, the per-APK entries, `cache/data`); only `cache/classes` may be mounted read-only.
zlib imports (`libz.so` is a system library to the loader) resolve in the host's `libz.so.1` (`bionic_lookup`'s last step): a Temurin JVM keeps
its zlib private, so `dlsym(RTLD_DEFAULT)` found none and inflate/deflate were stubs (issue 148). Not built or run on a Linux host yet.
Colima shares only the home folder with its VM, so mount folders under it (`work/...`), not the scratchpad in
/private/tmp: those mounts are empty in the container. Tag images you build for a check with a name of your own
(`apksim:ci` and `apksim:latest` are shared). Releases publish the image as `ghcr.io/aglose/apksim:VERSION`, both architectures under one tag (`release.yml`
promotes main's candidates, `ghcr.io/aglose/apksim-candidate:amd64` and `:arm64`, to `VERSION-amd64` and `VERSION-arm64` and joins them, then checks each in parallel legs; see "Releases from candidates"; `:latest` moves on publishing), with `instrument.py`, `snapshot.py` and `drive.py` on its `PATH` for other
repositories' CI (`--entrypoint instrument.py`, `--entrypoint snapshot.py`). `.github/actions/linux-build` is the Linux build both workflows share.
**Tarball without Docker** (issue 1050, `scripts/package-linux.sh`, docs/linux-docker.md "Without Docker"): `docker
cp` of `/opt/apksim` and the JRE out of a created, never started, container. Built from the image and not from a checkout
so that there is one recipe for the Linux natives (FFmpeg's decoders and their checks are in the Dockerfile only) and an
arm64 image packages on amd64. `find_java` takes `work/jdk.path` on Linux only with `work/release` beside it, ahead of
`JAVA_HOME`: a host's JDK 21 or 25 there would fail or ignore the startup cache. `train.sh` hashes with `sha256sum` where
Perl's `shasum` is missing. glibc 2.38 comes from `libelfloader.so` and `apksim-client` (built on Ubuntu 24.04); the rest
needs 2.35. `package-linux-check.sh` checks one in release.yml's `check` job (`app` leg: arm64 for a pull request
that changes how the images or tarballs are made, both architectures for a manual run, neither for a tag). A change to
`apksim` or `train.sh` alone does not build the images on a pull request, so what it breaks shows in `linux-tarballs.yml`. `linux-tarballs.yml` makes the released ones
after publishing, from the tagged images, and adds each with a `.sha256` of its own. Its `package` job runs the packaged
software, so it can only read, and holds no token while it does. `add` can write to the release, and runs nothing of the
tarballs or the repository. Both architectures are added, or neither: signing, the draft and the images'
tags stay as they are, and a tarball that fails holds up no release. So for some minutes a new release has none, and
`SHA256SUMS` does not list them (`startup-gate.yml` checks every line of it but the `.tar.xz`'s). `release-local.sh`'s `release_state` leaves
them out, as `tap` counts a release's files. WebView needs WebKitGTK and Xvfb from the host; without them pages stay
blank, and the log says so. The launcher drops `DISPLAY` and `WAYLAND_DISPLAY` for a packaged release: `webview_linux.c` starts
an Xvfb of its own only without a display, and would otherwise open windows and click on the user's.
It sets `EGL_PLATFORM=surfaceless` as the image does, and a UTF-8 `C` locale in place of `C` or none: Java
opens no path that is not ASCII there. `package-linux-check.sh` runs with `LC_ALL=C` and an APK of such a name.
Not done: `apksim use` and `install.sh` on Linux (both name the Mac tarball), a background
training on the first launch as on a Mac, fonts `fonts.xml` never names (~107 MB; `package-release.sh` drops them).

## Cloud Run sample

`docker/playground/build.sh IMAGE` builds a separate amd64 image for the interactive playground. Run with
Docker Buildx, tag with a fresh version and push to Artifact Registry. Bump the pinned runtime, test APK
and digest together. The non-root build pretranslates the sample and removes the app data. No standby,
background warm-up or automatic per-APK AOT build in this one-session container. The latter started extra
JVMs after the visitor left. The framework cache stays in use.

`gateway.py` binds the Python WebSocket listener to PORT. Serve and its management API stay on loopback.
A browser from apksim.dev can request /vp9 or /jpeg. The gateway selects the app, allows only sample
interactions and sends frames and codec changes back. No client URLs, shell, uploads or log access.
The origin check limits browser embedding. The service is anonymous. Use a dedicated runtime identity with
no project roles. One request per instance, scale to zero, three instances maximum, 60 s idle, 300 s total
and 48 MiB of frame payload per connection.

The monthly project demo budget uses a Pub/Sub guard to pause public ingress on Cloud Run services
labelled `cost-guard=pause` when reported spend reaches the threshold and restore it below the threshold.
A separate, lower Cloud Billing spend cap for Cloud Run pauses new usage based on gross costs
before credits and resets monthly. This covers other Cloud Run services in the same project too. The
difference leaves room for delayed enforcement and in-flight requests. Neither mechanism guarantees the
invoice total. Keep the preview and install guide on Firebase Hosting, independent of Cloud Run.
Set `DEMO_ORIGIN` for a different site. Keep the service URL in
`website/assets/playground/live.js` in sync. The docs workflow deploys only the website.

Deploy the public **gateway image only**. With PROJECT, IMAGE and ACCOUNT set to the project, image and
runtime service account respectively, use:

```bash
gcloud run deploy apksim-demo --project="$PROJECT" --region=us-central1 --image="$IMAGE" \
  --service-account="$ACCOUNT" --update-labels=cost-guard=pause --execution-environment=gen2 --no-invoker-iam-check \
  --port=8080 --startup-probe=httpGet.path=/ready,httpGet.port=8080,periodSeconds=3,timeoutSeconds=2,failureThreshold=10 \
  --concurrency=1 --cpu=1 --memory=1Gi --min=0 --max=3 --timeout=320 --cpu-throttling --no-cpu-boost
```

With Python 3.11+ and websockets 15, `python3 docker/playground/check.py wss://SERVICE` checks first frame,
input and rotation. Repeat with `--restart` (back-to-back), `--codec jpeg` and `--idle` (the shader should stop after a minute).
The Pixel 10 Pro XL layout uses 420 × 935 dp at 1.2x (504 × 1122). Both axes must be even for video.
The local amd64 image streamed and rotated with both JPEG and VP9. The website and image deploy separately.
The gateway waits for the loopback status list to empty after Stop, since the socket closes before
the JVM exits. A check on entry covers a disconnected tab whose cleanup lost CPU. For Docker, publish
the container port on loopback only and use a ws URL. Cloud Run logs report the container
cgroup in MiB every session. `working` is current usage less inactive file cache. Peaks are sampled every
250 ms, not hard bounds. On a 512 MiB instance, 0.95.0 at 600×1140, cold ready was 57 MiB working,
rotation over JPEG peaked at 351 MiB and VP9 rotation at 416 MiB. Restarting immediately and running the
shader until idle expiry peaked at 480 MiB working (349 MiB anonymous). Total including file cache reached
511 MiB. First frames took 4–8 s over the network. Test with the release sample again when changing the image.
Over 1,538 public sessions the median peak was 511 MiB total and 340 MiB anonymous (the highest anonymous peak: 473
MiB): no container was killed, but there was no room left, so the service has 1 GiB.

**Failed starts.** In the first 154 starts the gateway was ready in 2.9 s (median), 5.0 s (95th percentile) and 17.3
s at most. One container never listened and logged nothing, so its cause is unknown: Cloud Run held the visitor's
request for 29 s and answered 503. The gateway now logs `boot` as soon as Python runs, `ready` with the seconds it
took, and `start_failed` with serve's last lines when serve has not come up after 23 s, then exits. A failed start
with no `boot` line never got as far as running `gateway.py`. `demo` has `first`, the seconds from the session's
start to its first frame. The page's side is one retry (scripts-docs-ci.md "Live sample"), because a new request can
get another container (it did within 0.4 s in the case above). With all three instances in use a visitor's socket
can still open and close with nothing sent (18 of about 2,000 requests, all on the two busiest days); the retry
helps only if a session ends meanwhile.
To deploy without risk to visitors, add `--no-traffic --tag=candidate`, run `check.py` on the tag's URL, then
`gcloud run services update-traffic apksim-demo --project="$PROJECT" --region=us-central1 --to-latest`.
