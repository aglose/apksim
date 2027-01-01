#!/bin/bash
# What a pull request or push to main changed, as the job outputs of ci.yml and release.yml, so that only the checks it
# can affect run (a manual run, or a diff that cannot be read, runs all). A push to main is compared with the last commit of
# main whose run of the same workflow passed, not with the push before it: main checks the newest of the pushes that came
# during a run, and what failed or was left out is the next run's to check. The outputs:
# - code: anything but docs and text files (Markdown, .txt, docs/, licence and notice files but for licenses/, .claude/).
#   Without it no job runs but `linux-smoke`, which still holds the privacy check.
# - startup: anything a packaged Mac launch is built from or reads (not the test app, the Linux image, Linux-only
#   natives, CI's own check scripts or Python tools: the gate launches the anchor's test app). Else no Mac runner.
#   (scripts/relocate-libs.java is no tool: build.sh makes work/runtime/lib with it. Nor is store-jars.py: it writes the
#   jars that the startup gate's package launches from.)
# - arm64: on pull requests, what can differ on arm64 Linux (natives, Libc's flags, the image, the Gradle build, the Linux build
#   action, the native and Flutter fixtures) and the scripts its jobs run; on main, every code change runs arm64.
# - loader: on pull requests, what the Mac's ELF loader and bionic shim are made of and tested with (native/, the
#   Java beside them, android.system.Os's calls, the fixture libraries and their tests), MediaCodec's encoders, indexed video frames, the SAX parser, PDF pages and the cross-engine tests; on main, every code change runs `mac-native`.
# - affected: on pull requests, what scripts/affected-check.py exercises: the selection scripts, instrument.py and what it
#   imports, the runtime's class and resource recorders (the probes the translator puts in, the resources the asset manager
#   reports), the test app's files and build it changes and reads, and every device test: it runs them all, and one with no
#   record, or that notices a file it breaks, makes it fail; on main, every code change runs it.
# - cpu: on pull requests, what most of a test run's CPU goes to (the DEX translator, class loading and its caches, the
#   framework jar, the Robolectric copies, the test runner, the image's recipe) and the gate itself: `test-cpu-gate`, which is
#   advisory, runs for those; on main, every code change runs it.
# - flutter: on pull requests, what scripts/flutter-check.py's cases reach: native code, the Java beside it, surfaces and
#   GL, frames, input and text, the nodes a view publishes, recordings, the CA folder, the control commands they use
#   (`open`, `rotate`, `clipboard`, `ui`...); the Flutter fixture, the check and the scripts that run it; on main, every
#   code change runs it.
# - app: whether the test app's own sources changed (what `changed-lines` reports on).
# - image: on pull requests, which of the release images release.yml builds and checks. `true`: both, for how they are
#   built, loaded, checked and promoted (docker/Dockerfile, but not docker/scripts.list: a script more, like a change to one
#   that is there, reaches ci.yml's image, and is the same file on both architectures). `compat`: the arm64 one and the leg
#   that reads its report, for `apksim compat`, which looks at the APK's libraries for the machine it runs on. `false`:
#   other changes reach the same Dockerfile's image through ci.yml's legs.
# - package: on pull requests, what the Mac package is built from or ships (the launcher, setup, training, packaging, the
#   scripts), and the JVM client, a release file built beside it.
#   scripts/ci-changes.sh EVENT REF BASE HEAD   (writes to $GITHUB_OUTPUT; BASE is a pull request's; GH_TOKEN with
#                                                actions: read for main's; GREEN_BASE=SHA in place of asking)
#   scripts/ci-changes.sh --files < LIST        (prints them for a pull request that changed the files on stdin)
set -euo pipefail
code=true startup=true arm64=true loader=true affected=true cpu=true flutter=true app=true image=true package=true
files="" pr="" base=""
if [[ "$1" == --files ]]; then
  files="$(cat)" pr=1
else
  EVENT="$1" REF="$2" BASE="$3" HEAD_SHA="$4"
  if [[ "$EVENT" == pull_request ]]; then
    pr=1
    files="$(git diff --no-renames --name-only "$BASE...$HEAD_SHA")"
  elif [[ "$EVENT" == push && "$REF" == refs/heads/main ]]; then
    workflow="${GITHUB_WORKFLOW_REF:-ci.yml}"; workflow="${workflow%%@*}"  # OWNER/REPO/.github/workflows/FILE@REF
    runs="repos/${GITHUB_REPOSITORY:-}/actions/workflows/${workflow##*/}/runs?branch=main&event=push&status=success&per_page=1"
    base="${GREEN_BASE-$(gh api "$runs" --jq '.workflow_runs[0].head_sha // empty' || true)}"
    if [[ "$base" =~ ^[0-9a-f]{40}$ ]] && git merge-base --is-ancestor "$base" "$HEAD_SHA" 2>/dev/null; then
      files="$(git diff --no-renames --name-only "$base..$HEAD_SHA")"
    else
      echo "no passed run of main to compare with ('$base'): everything runs" >&2
      base=""
    fi
  fi
fi
# Git reports names relative to the repository. The Android rules below also
# accept the old layout when a diff crosses the directory move.
files="$(printf '%s\n' "$files" | sed 's|^apksim/||')"
docs='(\.md|\.txt)$|^docs/|^\.claude/|^website/|^scripts/docs-site\.py$|^\.github/workflows/docs\.yml$|^(LICENSE|NOTICE)(\.md|\.txt)?$'
linux_only='^(ipasim/|licenses/|testapks/|wear-tile-host/|docker/|native/linux/|packaging/|\.github/actions/|\.github/workflows/(ci|release|linux-tarballs|corpus|main-commits|retry-hosted-runner|throughput|visual-diff)\.yml$|scripts/hooks/|scripts/jdi/|scripts/crash-capture/[^/]+\.java$|scripts/native-(tmpfile|maps)-check\.c$)|^scripts/([^/]+\.(py|java|json)|layout\.html|appmap(\.html|\.woff2|-font-OFL\.txt))$|^scripts/(ci-[a-z-]+|docker-build|package-linux|build-tile-host|check-[a-z0-9-]+|[a-z0-9-]+-check)\.sh$'
arm='^(native/|runtime/src/main/java/dev/apksim/(Libc|LinuxVpn)\.java$|docker/Dockerfile$|build\.gradle\.kts$|settings\.gradle|gradle/|\.github/actions/linux-build/|testapks/(loader|bitmap|media|fd|flutter|nativeactivity)-fixture/|scripts/((docker-build|ci-(smoke|lanes|load-image|builder|class-apks|flutter-apk))\.sh|(ci-fetch-artifact|flutter-check)\.py)$)'
loader_re='^(apksim$|native/[^/]+$|scripts/((build-native|prepare-runtime|setup|native-loader-check|native-overflow-check|gl-cache-check)\.sh|native-(tmpfile|maps)-check\.c|gl-cache-check\.m|(instrument|canvas-check|ctl|native-census|native-stubs-check|nativeactivity-check|so-imports)\.py)$|runtime/src/main/java/dev/apksim/(AdbLog|AppLoader|Descriptors|DexLoading|ElfLoader|Errnos|ExternalBinders|FastNativeLoader|FileAttributes|JniNames|Libc|LocalSockets|Native[A-Za-z]*|Os(Env|Files|Memory)|ParcelBuffer|RemoteFds|ReplacedClasses|ShadowSim(Parcel|Pdf(Document|Writer)|Process|SharedMemory|StatFs|NativeActivity)|SystemLoader|SysProps|DevicePaths|Crashes|SimWindow|Restarts|Main|net/DeviceCa|gl/(Gl|ShadowSimEGL14))\.java$|runtime/src/main/java/dev/apksim/video/(Frames|MediaFacts|MediaInput|Mp4|ShadowSimMediaMetadataRetriever|VideoToolbox|SimAudio|SimEncoder|H264Encoder|InputSurface|ShadowSimMediaCodec|EglWindow|VideoSurfaces|SurfaceTarget|TakenSurface|GraphicFrame|PicturePool|ShadowSim(Surface|SurfaceTexture|HardwareBuffer))\.java$|testapks/(loader|bitmap|fd|nativeactivity)-fixture/|testapks/composeapp/plugin/src/main/jniLibs/|testapks/composeapp/app/src/main/(jniLibs/|assets/loader-fixture/|kotlin/.*/(Loader|OnLoad|OnLoadDeps|OnLoadResult|Critical|DepJava|Page|Bitmap|Fd|FileDescriptorField|Egl|Env|Inotify|Code|Fortify|Fpos|Missing|Raw|Go|Property|Unwind|Scope|Soname|Aconfig)Fixtures?\.kt$)|testapks/composeapp/app/src/androidTest/kotlin/.*/(Native[A-Za-z]*|Gles|DexLoading|DescriptorOwnership|FileDescriptorField|FrameworkNatives|ProcFiles|CaFolder|TimeZoneFile|Inotify|Fpos|LogTag|MediaCodecs|MediaFiles|Os(Env|Files|Memory|Descriptors)|Pdf(Document|Renderer)|XmlSax)Test\.kt$|\.github/workflows/ci\.yml$)'
# The standalone engine's sources and resources ship in the Mac package. Include the shared code that build-art.sh
# compiles into its jars, the training fixtures, and the tests of the installed package.
art_re='^(native/((webview|artmetal)\.m|(artbridge|elfloader|bionic[^/]*|rawsyscalls|crashnotes)\.[ch]|altstack\.h)$|art/(src/|plugin/|ffm/|raw/|kit/|res/|jvm[^/]*\.options$)|scripts/((build-art|art-jdk|art-sandbox)\.sh|(art(-guest-check|-release-check|-ready|_jdk)|maestro)\.py|ArtMaestro\.java)$|testapks/(arm64|keyboard|nativeinput|platform|view)-fixture/|runtime/src/main/(resources/dev/apksim/(compat-table\.tsv$|skins/)|java/dev/apksim/(plugin/|(Axml|Answers|Splits|BinderLink|CameraFeed|CommandLog|FrameStream|SharedSurface|SystemLibraries|ApkDigests|PermissionTable|HostLinks|HostOs|BeamSandbox|CompatTable|DeviceProfile|EmulatorConsole|NodeSelector|JsonOut|WidgetScreen|DataSeeds|BleFeed|MicFeed|SdcardSeeds|PropSpec|WriteLease|ZoneData|webview/(BrowserProvider|NativeBrowser|PageScripts)|dex/(DexFile|DexUnits|HiddenApiShape)|net/(Json|Conditions|ForwardSend)|video/(Flac|Mp4|Mp4Writer|WebM|OggOpus|MediaProbe|VideoEncoder|AudioTap|OpusTap|OpusEncoder|Pcm|Resampler))\.java$)))'
art_tests_re='^(art/test/|testapks/sound-fixture/(res/raw/(webm\.webm|flac\.flac)|files/(opus\.mp4|stereo\.flac|flac\.mp4|high\.mp4))$|experimental/portable/|testapks/(fusedloc|wearable|portable|split)-fixture/|scripts/(portable-pilot-check\.py|build-portable-pilots\.sh)$|runtime/src/main/java/dev/apksim/PortableRuntimeRegistry\.java$|examples/service-plugin/|scripts/((art(-check|-os-check|-serve-check|-processes-check|-sandbox-check|-automation-check|-cycle-check|-issues|_plugin_check)|mcp|workers|instrument|workers-check|coverage-check|bundle-check|record-check|observer-gate)\.py|service-plugin-check\.sh|service-plugin/)|testapks/(framework-activity|launch-priority|(credentials|focus|gaps|issues|java-core|legacy-camera|locale|manifest|process|replaced-class|result)-fixture)/|testapks/composeapp/(probe/|device-probe-art-known\.tsv$|app/src/androidTest/(network/greeting\.har$|kotlin/.*/(Bluetooth|FailureBundle|HomeScreen|InstrumentationInput|NetworkReplay|NoSimTelephony|PermissionGuards|Sensors|UiAutomator)Test\.kt$))|runtime/src/main/java/dev/apksim/ServicePlugins\.java$)'
jsengine_re='^(scripts/jsengine-check\.py|runtime/src/main/java/dev/apksim/webview/JsSandbox\.java|testapks/composeapp/app/src/(main/kotlin/.*/LinkedSandboxActivity|androidTest/kotlin/.*/JavaScriptSandboxTest)\.kt)$'
affected_re='^(scripts/(affected[a-z-]*|instrument|accounting|capacity|coverage|subsystem-audit|suites|suitetimes|workers)\.py$|runtime/src/main/java/(dev/apksim/(Instrument|ResourceHits|ClassCache|dex/(Probes|Coverage|ClassTranslator))|org/robolectric/res/android/CppAssetManager2)\.java$|testapks/composeapp/(gradlew$|[^/]+\.(kts|properties)$|gradle/|app/[^/]+\.(kts|pro)$|app/src/main/kotlin/dev/apksim/composeapp/(NullBindingService|MainActivity)\.kt$|app/src/androidTest/)|\.github/workflows/ci\.yml$)'
cpu_re='^(docker/Dockerfile$|build\.gradle\.kts$|scripts/(test-cpu-gate[^/]*|train\.sh|instrument\.py)$|runtime/src/main/java/(org/robolectric/|dev/apksim/(dex/|(AppClasses|ApkCache|ClassCache|DexLoading|FrameworkFlattener|Instrument)\.java$)))'
flutter_re='^(apksim$|native/(linux/|[^/]+\.[ch]$)|docker/Dockerfile$|build\.gradle\.kts$|\.github/actions/linux-build/|testapks/flutter-fixture/|scripts/(flutter-check\.py|docker-build\.sh|ci-(smoke|lanes|leg|load-image|flutter-apk)\.sh)$|runtime/src/main/java/(org/robolectric/shadows/|dev/apksim/((gl|gpu|video)/|(AccessibleWindows|AdbLog|AppLoader|Control|Descriptors|DeviceControls|DevicePaths|ElfLoader|Errnos|FastNativeLoader|FileAttributes|FlightRecorder|Host|HwRenderer|Inspect|InspectTree|JniNames|LateTrees|Libc|Native[A-Za-z]*|Nodes|Os(Files|Memory)|ReplacedClasses|Replay|ScreenReader|Secrets|Selector|ShadowDeviceKeyCharacterMap|ShadowSim(DisplayEventReceiver|InputMethodManager|KeyEvent|MotionEvent|SharedMemory|ViewRootImpl|WindowMetricsController)|SlotDevice|SoftKeyboard|SysFiles|SystemBars|SystemLoader|UserCaTrust|ViewTree|WaitUntil|camera/ShadowSimImageReader|net/DeviceCa)\.java$))|\.github/workflows/ci\.yml$)'
image_re='^(\.github/workflows/release\.yml|docker/Dockerfile|scripts/(docker-build\.sh|package-linux(-check)?\.sh|package-linux-client\.py|ci-(builder|class-apks|load-image)\.sh|ci-fetch-artifact\.py|promote-release\.py|throughput\.py))$|^\.github/actions/linux-build/'
compat_re='^scripts/(compat-stubs\.tsv|(compat|compat-check|so-imports|subsystem-audit)\.py)$'
# The installed Mac package runs AndroidX tests from these source files via scripts/art-guest-check.py.
art_guest_re='^testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/(AppTask|AppWidget|AudioDevices|AudioRecordProbe|BindService|Biometrics|Ble|BleFilter|BroadcastQueue|CaFolder|Camera|CameraLeftOpen|Cipher|CompatChange|ComposeEspressoIdle|Connectivity|ContentProviderStartup|CookieManager|CoveredWindows|DescriptorOwnership|DeviceIdentity|DexLoading|DialogFocus|DisplayDetails|FileObserver|FinishLifecycle|Fold|FrameOrder|Gles|HealthConnect|HomeScreen|Inotify|InputConnection|InputMethodManager|InstrumentationInput|KeyStore|LocationUpdates|MediaCapture|MediaCodecs|MediaFiles|MediaPlayerParams|MediaStore|MediaStoreTarget|Microphone|NativeBitmap|NativeEgl|NativeLoader|NativeLog|NetworkDetails|NetworkReplay|NoSimTelephony|OnceOnlyProvider|OsDescriptors|OsEnv|OsFiles|OsLinuxFd|OsMemory|PdfDocument|PermissionGuards|Pinch|ProcFiles|Radios|RealTimeClock|RealTimeSwipe|Sensors|ServiceAnswers|SlotState|StackWindows|StartActivity|SurfaceProducer|SystemBars|SystemServiceManagers|SystemSources|Thermal|TlsAlpn|ToastListener|TouchMode|TouchModeInput|TrafficStats|TrustManagerExtensions|UiaEngine|Visualizer|WearAmbient|WebViewDialogs|WebViewFiles|WebViewInput|WebViewIntercept|WebViewLocalhost|WebViewMessageListener|WebViewNavigation|WebViewNetwork|WebViewPage|WebViewProvider|WebViewTree|WindowDraw|conformance/(Activity|ChoreographerThread|ComposeFoundation|ComposeUi|DataStore|Espresso|Fragment|Latch|Lifecycle|Material3|Navigation|NavigationCompose|RecyclerView|Room|Rotation|UiAutomator|ValueAnimator|WorkManager)Conformance|upgrade/(AppJourney|AppUiAutomator)Upgrade)Test[.]kt$'
package_re='^(\.github/workflows/release\.yml|scripts/(build-native|build-client|client-check|package-release|shipped-scripts-check|notarize-release|release-local|setup|train|jdk|use|gles)\.sh|apksim|install\.sh|scripts/(ctl|drive|instrument|throughput|affected|accounting|suites|suitetimes|workers|coverage|snapshot|smoke|layout|crawl|appmap|crawl-select|pr-evidence|device-profile|replay-adb|mcp|sign-macos|sign-macos-check|store-jars|store-jars-check|promote-release)\.py|scripts/notices\.py|scripts/layout\.html|scripts/appmap(\.html|\.woff2|-font-OFL\.txt))$|^(packaging|licenses|client/src|scripts/client-check)/'
art_guest_re+='|^testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/FinishTaskTest\.kt$'
art_guest_re+='|^testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/NavigateUpTest\.kt$'
if [[ -n "$files" ]]; then
  art_tests_re+='|^testapks/guest-plugin/' # on a line of its own: two changes to the long one above conflict
  has() { grep -qE "$1" <<<"$files"; }
  # A line of its own: two changes to one of the long lines above conflict.
  art_re+='|^runtime/src/main/java/dev/apksim/webview/PageTexts\.java$'
  art_re+='|^runtime/src/main/java/dev/apksim/TimedPattern\.java$'
  art_re+='|^runtime/src/main/java/dev/apksim/(PerApk|PlatformPackage)\.java$'
  art_re+='|^runtime/src/main/java/dev/apksim/net/TlsTrust\.java$'
  # (licenses/*.txt too are compared with what ships, by the quick checks and the packages.)
  # Text resources in art/res are runtime inputs, and expected.txt files are assertions.
  grep -qvE "$docs" <<<"$files" || has '^licenses/|^art/res/|^testapks/(view|platform|manifest)-fixture/expected\.txt$' || code=false
  mac="$(grep -vE "$docs" <<<"$files" | grep -vE "$linux_only" || true)"
  [[ -n "$mac" ]] || has '^scripts/((startup|footprint)-gate|relocate-libs\.java$|store-jars\.py$)' || startup=false
  has '^testapks/composeapp/app/src/main/' || app=false
  if [[ -n "$pr" ]]; then
    # Classic Bluetooth, on lines of its own: two changes to one of the long lines above conflict.
    art_re+='|^runtime/src/main/java/dev/apksim/(ClassicDevices|RfcommSockets)\.java$'
    art_tests_re+='|^testapks/composeapp/app/src/androidTest/kotlin/.*/ClassicBluetoothTest\.kt$'
    art_guest_re+='|^testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/ClassicBluetoothTest\.kt$'
    # Each lifecycle callback once and in order.
    art_guest_re+='|^testapks/composeapp/app/src/androidTest/kotlin/dev/apksim/composeapp/LifecycleOrderTest\.kt$'
    has "$arm" || arm64=false
    has "$loader_re" || has "$jsengine_re" || has "$art_re" || has "$art_tests_re" || loader=false
    has "$affected_re" || affected=false
    has "$cpu_re" || cpu=false
    has "$flutter_re" || flutter=false
    has "$package_re" || has "$art_guest_re" || has "$compat_re" || has "$art_re" || package=false
    if ! has "$image_re"; then if has "$compat_re"; then image=compat; else image=false; fi; fi
  fi
fi
[[ -z "$base" ]] || echo "compared with $base, the last commit of main whose run passed" >&2
for o in code startup arm64 loader affected cpu flutter app image package; do echo "$o=${!o}"; done | tee -a "${GITHUB_OUTPUT:-/dev/null}"
