# iOS apps on Linux

Runs unmodified arm64 iOS apps written in Objective-C, Objective-C++ or Swift, with UIKit or SwiftUI, in an ordinary Linux container: no Mac,
no virtual machine, no Xcode, nothing of Apple's in the image. It is made for CI: an app is started, driven over apksim's control
channel (tap, type, read the view tree, take screenshots) and judged by its answers and its exit status.

It takes device builds (`iphoneos`) and simulator builds (`iphonesimulator`) alike, as long as they have arm64 code, so what a Mac
with an Apple processor builds for its simulator, test binaries of Kotlin/Native included, runs here as it is.

**What it does not run:** App Store builds (encrypted, so they run on their owner's devices only), simulator builds for x86_64 alone
and apps built with the C++ library of iOS 6. Each is refused at start with a sentence that says why. An app that needs a Swift library which is not there starts, and ends with the name of the first thing of it
that it uses ("Swift" below). Films show their pictures with the
plugin `video`, and web pages are drawn with the plugin `web` ([PLUGINS.md](PLUGINS.md)); without them a film plays without pictures, and a web view
shows only the text of its page. A map has only what the app puts on it; see "Gaps". What SwiftUI lacks is in `swift/SwiftUI/DESIGN.md`, sections 8 and 9.

The Linux runner is experimental. UIKit and SwiftUI here are written from their public behaviour, so a passing test says that
the app's own logic works with it, not that a screen is pixel for pixel what a phone shows.

## Use
From the ipasim directory, on an arm64 machine, or on x86_64 with QEMU registered (`docker/setup-qemu-action`):
```bash
docker buildx build --platform linux/arm64 --load -t apksim-ios-linux -f experimental/ios-linux-macho/Dockerfile .
docker run --rm -v "$PWD:/w" apksim-ios-linux --exit-after-first-frame --shot /w/first.png /w/MyApp.ipa
docker run --rm -p 127.0.0.1:7600:7600 -v "$PWD:/w" apksim-ios-linux --control 7600 --control-bind 0.0.0.0 /w/MyApp.ipa
python3 ../scripts/drive.py 7600 'settle' 'tap-text Continue' 'settle' 'nodes' 'quit'
```
`--control-bind 0.0.0.0` lets everyone who reaches the port drive the app, so publish it to `127.0.0.1` as here, or use
`--control-token-file`. `apksim-ios-linux --help` lists the options, docs/internals/ios-protocol.md the commands. Files
named in commands (`shot`) are on the runner's side. What follows `--` after the app are the arguments of the app itself, as in a scheme
of Xcode: `MyApp.ipa -- -AppleLanguages '(fr)' -Skip YES`.

**The version of iOS.** The runner is like iOS 17.0 and says so, or says the oldest version that the app is made for when that is newer.
`--ios-version 26.0` tells the app another one, so that it takes what it has behind `if #available(iOS 26.0, *)`; what the runner lacks of
that system is a gap then. It refuses a version that the app is not made for.

**The date.** `--clock` and the command `clock` choose the date that the app sees: `clock 2026-01-01T09:41:00Z` sets it and it runs on, `clock freeze`
(with an instant or without) stops it, `clock advance 1h30m` moves it, `clock run` lets it go on, `clock real` gives it back. An instant needs its `Z`
or offset, or is in milliseconds since 1970. `restart` keeps the setting. As apksim's own `clock` for Android, which can only set it.
- *What moves*: `time`, `gettimeofday`, `CLOCK_REALTIME`, `CFAbsoluteTimeGetCurrent`, `NSDate`, `Date`, SQLite's `'now'`, `kern.boottime`, SwiftUI's
  texts and `TimelineView`, date pickers, cookies, `URLCache`, and "now" of `kSecMatchValidOnDate`.
- *What does not*: uptime. `mach_absolute_time`, `CLOCK_MONOTONIC`, `CACurrentMediaTime`, `systemUptime`, `ContinuousClock`, `asyncAfter(deadline:)`,
  `Task.sleep`, animations, display links, films, the timeouts of `URLSession`, `settle` and `--timeout` go on while the date stands. A user who sets the date of a phone
  does not touch them either, and an app whose uptime stood would never end its first animation.
- *What comes due*: `dispatch_after` and sources with a wall time, absolute kqueue timers and local notifications wait for the date, so not while it stands, and at once
  when it jumps past theirs. A blocking wait with a date for its end (`pthread_cond_timedwait`, `-waitUntilDate:`, `runUntilDate:`, a semaphore with a wall
  time) takes as long as that date was away when it began, also while the clock stands. UNDOCUMENTED. A `Timer` fires when its interval has passed, or when the clock is set
  to its `fireDate` or past it, once however many times it repeats; one that waits for the end of a scroll fires after that. UNDOCUMENTED: Apple says only that a repeating one fires once for the times it missed.
- *What is told*: a jump posts `NSSystemClockDidChangeNotification`; `NSCalendarDayChangedNotification` once if the day is another, however many went by; and the
  significant time change, to the notification and the delegate, also at midnight and when daylight saving time begins or ends. An app in the background hears the last of those when it
  is back. All has been told when the command answers. Freezing and letting go move nothing and tell nothing. UNDOCUMENTED: that every jump is
  a significant change, the order of the three, and that the notification comes before the delegate's method.
- *TLS*: connections and `SecTrust` compare certificates with the machine's real date, so a server is reached from any date; a date that an app gives
  `SecTrustSetVerifyDate` counts as given. A phone with a wrong date would refuse them.
- *Limits*: files keep the times of the machine, and pages with the plugin `web` its `Date`; an app that asks for the date in a loop until some
  time has passed never ends while it stands; durations that an app takes from two dates, `URLSessionTaskMetrics` among them, are 0 then; the `renewalDate` of a resource loader's request
  is waited for as long as it was away when it was given. No status bar with a time is drawn.

| Exit status | Meaning |
|---|---|
| 0 | `quit`, `--exit-after-first-frame`, or the app's `main` returned 0 |
| 1 | the app cannot run here; the last line says why |
| 2 | wrong options, or a file that is not an app |
| 124 | `--timeout` was reached |
| 134 | the app crashed, or an exception nobody caught; the log has the reason and the stack |
| other | what the app gave to `exit` |

When the main thread does not answer a command, or `--timeout` finds it busy, the log says `the main thread is busy at:`
with its stack.

**Plugins.** What is large, has a licence question of its own or needs updates of its own is not in the image but in a folder that is added and named:
`--plugin opengl`, or `APKSIM_IOS_PLUGINS=opengl` in a Dockerfile. It is checked before the app starts, opened when the app first needs it, and
trusted code. [PLUGINS.md](PLUGINS.md) says how to add one and how to write one; the command `plugins` lists them.

**Gaps.** What the runner lacks is not silent: the first use of a missing class, function, method or constant writes
`[apksim] gap: ...`, the exit lines repeat them all, and the command `gaps` lists them. Classes an app links but never
uses are listed as well. A test can assert that the list is empty; `tests/run.py` does. A missing constant is told from
a missing function by its name (`looks_like_constant` in `runtime/macho.c`) and stands for that name, so an app can
still put it into an array or a set. A missing class whose name ends in `View` or `ViewController` is an empty one
(`stand_in_base` in `runtime/objc.c`), so the rest of the screen is there.

A command answers within 25 s (`APKSIM_COMMAND_SECONDS`): if the app keeps its main thread busy for longer, the answer is an error, and the log has the
stack of that thread; the command is not run later then, unless it had begun, which the answer says. A layout that asks for itself again and again ends
after a hundred rounds, and mostly after four in the next runs; the log names the views. A change of traits lays out again only the views whose last
layout looked at them, and counts as any other round.

## How it works
- `runtime/` (C, one ELF executable): the host.
  - `macho.c` maps the app and its embedded frameworks, applies both forms of fixups (chained, and `LC_DYLD_INFO` of
    older Xcodes) and binds names; `archive.c` unpacks `.ipa` files. Both treat their input as hostile: `tests/loader.py`
    feeds them damaged files under the address and undefined-behaviour sanitizers.
  - `objc.c`, `msgsend.S`: the Objective-C runtime with Apple's ABI (classes and categories from the binary, ivar
    sliding, ARC entry points, weak references, associated objects, `+load`/`+initialize`, forwarding). A class that counts its own references
    (Kotlin/Native's do, for the objects its collector owns) is asked by `retainWeakReference`, and through it `_tryRetain`,
    before a weak reference gives the object out.
  - `eh.c`: exceptions. Apple's compact unwind tables are turned into the DWARF that Linux's unwinder reads.
  - `cxx.c`: what C++ needs of the system: `atexit` and `thread_local` destructors, dyld's list of images, locales.
  - `libc.c`, `thunks.c`: the C library calls whose types, constants or calling convention differ (Apple passes variadic
    arguments on the stack). `dispatch.c`: GCD and the main loop. The main loop runs the blocks
    of `CFRunLoopPerformBlock` before and after its sources, as Apple's does (`NSRunLoop.m`): Compose's frames wait for each other through both. `net.c`, `regex.c`, `gfx.c`: curl, PCRE and cairo for
    the frameworks.
  - `plugin.c`: which plugins a launch was given, their descriptors, and opening one at its first use.
  - `main.c`: options, the control server (with `native/ios/common/`, shared with the Mac runners), crash reports.
- `frameworks/` (Objective-C with ARC, one Mach-O `ApksimKit.dylib`): Foundation, CoreGraphics, QuartzCore, UIKit and
  smaller system frameworks. Apps bind to it as they would to Apple's. Those that few apps use (`PARTS` in build.py) are
  libraries of their own, `ApksimKit-HealthKit.dylib`, loaded with what is linked with them or by `dlopen`. `UIKit/resources/` reads asset catalogs
  (`ApxCar.c`), nibs (`ApxNib.c`, `NibDecoder.m`) and storyboards, `ImageIO/` GIF and PNG files, whose frames are
  decoded when they are asked for, and TIFF and BMP files, `CoreGraphics/CGPDF*` PDF files; `tests/resources.py` feeds these readers damaged files and small ones that ask for much.
- `cxx/`: LLVM's libc++ and libc++abi, compiled for arm64 iOS into one `libc++.1.dylib` with Apple's ABI (its
  `std::string` layout, 64-bit `long double`). `fetch.py` gets the sources from Ubuntu's package archive and checks them;
  they are not in this repository. The runner loads the library, from beside its executable, for the first image that links
  `/usr/lib/libc++.1.dylib` or `libc++abi.dylib`; other apps do not pay for it, and where it is missing an app that needs it
  is refused with a sentence. From then on an Objective-C exception is a C++ one, as on iOS, so `@catch (...)` and
  `catch (...)` see both. Its locales are `C` and `C.UTF-8`: other names with UTF-8 get the latter, with a gap. Not there:
  the time zones of `<chrono>`, and exceptions thrown by other languages' runtimes.
- `javascriptcore/`: JavaScriptCore over QuickJS-ng 0.19.0 (MIT; fetched and checked, not in this repository), a library of its own that the runner loads for
  apps that link it, and for scripts of an app in a web view. [Its README](javascriptcore/README.md) says what is there, what is refused and what is guessed.
- `swift/`: Swift's own libraries, compiled for arm64 iOS from the open-source release ("Swift" below).
- `sdk/include/`: the headers that the frameworks and the test apps are compiled against. The C ones serve C++ as well, and
  `module.modulemap` makes modules of them for `@import` and for Swift. They say what Apple's documentation says of each name:
  what may be nil, enumerations and option sets, Swift names, designated initializers, what runs on the main actor.
- `overlays/`: what `import UIKit`, `import Dispatch` and so on add to these headers for Swift ("Swift headers and overlays").
- `apps/`: test apps, each with a `check.py` that drives it. `Check*` are assertion programs for one framework; the
  others are ordinary apps in different styles (with and without ARC, storyboards, code, C, old and new API).
- `fixtures/`: apps built by Xcode, and a bundle of UI tests, so that not everything tested was compiled here.
- `swift/fixtures/`: test apps in Swift and SwiftUI, which a workflow builds with Xcode (its README). `swift/demand.py` lists what
  `.ipa` files import from the system's libraries and what of that is not here yet; `tests/demand.py` checks it.

## Swift
An app written in Swift binds to the libraries in `/usr/lib/swift` by their mangled names, so the ones here are compiled from the
sources that Apple's are: `swift/build.py` takes the Swift project's release 6.2.4 (`swift/fetch.py`: the toolchain for Linux and the
sources, 1 GB to download and 3.6 GB unpacked, checked by SHA-256, not in this repository) and makes `libswiftCore`,
`libswift_Concurrency`, `SwiftOnoneSupport` (debug builds), `_RegexParser`, `_StringProcessing`, `RegexBuilder`, `Synchronization`,
`Observation`, `Distributed` and `_Builtin_float`, in `build/swift/lib`.
It takes 12 to 19 minutes on CI's machines; each step is done again only when a file that it read has changed. The runner loads them from `swift/lib` beside its executable, or from `$APKSIM_IOS_SWIFT`, for the first image that
links one. The copies that an app brings for older systems are not used. Three places of the sources are changed when they are compiled
(`PATCHES` in `swift/build.py`): how much of an object's first word is its class, how the runtime makes the object that boxes a Swift value for
Objective-C, and the unit of the clock that timers use.

- **What is checked.** `swift/check_abi.py` compares the names that the libraries export with the lists that the Swift project keeps of
  Apple's (`test/abi`, macOS on arm64). One that is missing fails it, unless `swift/abi-accepted.txt` has it with the reason: only
  directives for Apple's linker, two functions for Mac programs, and two of the crash reporter. `apps/CheckSwift*` are
  programs that assert what the language does: its library, Objective-C classes used from Swift and the other way round, concurrency with
  the main actor on the main run loop, a program with an asynchronous `main`, and frameworks, one of them with library evolution.
  `tests/swift_suite.py` runs the Swift project's own tests of its library, its runtime and concurrency: 652 pass, 4 fail and
  33 do not compile here (most need the project's own helper modules or a compiler for development) for reasons that `tests/swift_suite.txt`
  gives, and the others need another system or tools of the compiler. What the list does not have, or has otherwise, fails the run.
  The compiler, linker and test bundle all target iOS 26 so Swift's runtime version checks agree with the compiler.
- **Combine** is ours (`swift/Combine`), written from Apple's documentation, as its sources were never open. Apps are linked with the names
  in it, so `swift/Combine/names.txt` has them all, as the documentation gives them for its links, and `swift/check_abi.py` compares.
  Where the documentation leaves open what happens, the code says `UNDOCUMENTED:` and what it does. What lies between Combine and other
  frameworks is in their overlays, most of it from the Swift project: `DispatchQueue`, `RunLoop` and `OperationQueue` as schedulers, the
  publishers of notifications, timers, transfers and observed properties, the coders. `tests/combine.py` runs the checks of
  `apps/CheckCombine` on Linux itself in seconds (`--thread`: with the thread sanitizer); the app has those of the overlays too.
- **Foundation** is one library, `libswiftFoundation` (`swift/foundation.py`), of three origins: swift-foundation of the same release,
  compiled as its authors do it for Apple's framework (`FOUNDATION_FRAMEWORK`), so that a `Date` is an `NSDate` to Objective-C; the old
  overlay of 5.4 for what that leaves out (`OLD`, `WITHOUT` and `PATCHES` in `swift/Foundation/patches.py` say who gives what); and
  `swift/Foundation/*.swift`, ours, written from the documentation, for what neither has: Markdown, `LocalizedStringResource`, sequences of
  notifications and bytes, `URLSession`'s asynchronous methods, reading URLs. ICU 74 with its data (32 MB) and swift-collections are inside,
  hidden; the runner maps them from the file, so that only what an app reads takes memory. All are fetched as releases with their SHA-256 and keep their licences; none is in this repository.
  `swift/Foundation/names.txt` has the names that apps were seen to import, for `swift/check_abi.py`: all are there.
  `apps/CheckSwiftFoundation` compares with what the documentation says, and `tests/foundation_suite.py` runs swift-foundation's own tests:
  1,219 pass, 9 fail, and 196 tests and 11 files are left out for reasons that `tests/foundation_suite.txt` gives, most of them being about
  what the module has only for itself. The test host builds in the Foundation package to use the package's path, formatter and
  numeric conversion code. The public module keeps the same API. An app without Swift uses `frameworks/Foundation`, whose
  dates and numbers do not come from this ICU. CheckFoundation covers ISO-2022-JP and NeXTSTEP conversion. Short ASCII
  strings use a heap object here. A bounded table of weak references lets Swift recover that object when bridging an inline
  value back to NSString. A collision can evict the reference, in which case the bridge makes a new object with the same bytes.
- **SwiftUI** is ours too (`swift/SwiftUI`), from Apple's documentation, and is loaded only for apps that link it. `swift/swiftui-names.txt`
  has the names that apps import. What is not implemented yet has a declaration in `swift/SwiftUI/Surface`: a type keeps what it is given,
  a function says `gap: SwiftUI NAME` and leaves the view as it is or, where it has to give a value, ends the app with that message.
  `swift/surface.py write` makes these from the names (`Types.swift`, `Protocols.swift` and `Documented.swift` there are by hand), and
  `swift/surface.py prune` takes out what is declared elsewhere: what gets implemented goes into another folder, and prune does the rest.
  `swift/check_swiftui.py`, in every build, compares the names; those in `swift/swiftui-missing.txt` are known to be missing. `LAYOUT: guess`
  marks the types whose bytes the compiler puts into the apps and that nobody has measured: `swift/fixtures/LayoutProbe`, built with Xcode, does,
  and `tests/layouts.py` runs it and compares. `Symbols`, `Accessibility` and `CoreTransferable`, which its interface names, are small modules in `overlays/`, and so is the Swift side of `CoreText` (the height of lines).
  **SwiftUI apps that Xcode built run**: all our fixtures from Xcode 16.4, 26.3 and 27.2, for iOS 15 and 17, pass their checks: HelloUI, Counter,
  Classic, Quotes, Ledger, and for iOS 17 Todo, Layouts and Notebook, with lists, forms, navigation, tabs, sheets, search, pickers, drawing,
  gestures, animation, Core Data and SwiftData. The same sources compile here too, but for Notebook, whose macro only Xcode has. `apps/CheckUI*`
  check each area, and six larger apps written from the documentation (Courier, Storefront, Streaks, Parlor, Turntable, Wayfarer) are used as a person would. In the original run of twenty-eight published apps,
  unmodified, twenty-three show their interface, most on several pages, twenty-one of them in SwiftUI; the others stop earlier: `swift/SwiftUI/DESIGN.md`, section 8, has each, and section 9 what is not there by decision.
  An offline repeat with public downloads covered 21 of those app names. Nineteen reached a screenshot on that run.
  Separate retests of the two that failed reached Clip's empty list and RetroArch's main menu. These were launch checks.
  Pictures are not a phone's to the pixel. Of the layout of Debug builds of Xcode 16 and later, all code in `NAME.debug.dylib`, one
  published app was tried, which runs (`swift/fixtures/README.md`).
- **What the host does for it.** `objc.c` reads Swift's class metadata: classes that are laid out at run time, and their stubs; names that
  are made when somebody asks; objects of classes without an Objective-C ancestor, which count their references themselves. A class is `Module.Name` to `NSStringFromClass` and
  `NSClassFromString`. `libc.c` has the thread keys that Swift reads straight from the thread register, `eh.c` and the crash trace
  know the frames of asynchronous functions; the trace goes on with `awaited by:`. A fatal error's message is the reason of exit 134.
- **What a Swift app gets of the frameworks.** Its `UIKit` is two libraries: the frameworks (`ApksimKit.dylib`) and Swift's side of them
  (`libswiftUIKit.dylib`; "Swift headers and overlays"). An app imports a Swift name either from `/usr/lib/swift/libswiftUIKit.dylib` or,
  when it was built for a newer iOS, from UIKit.framework itself, and finds it in that library both ways. `macho.c` loads the Swift side of a
  framework when an image that has Swift code links the framework, so an Objective-C app loads none of them. A framework that only exists
  for Swift is `build/swift/lib/<Name>.dylib` when we have it; SwiftUI and SwiftUICore are both `SwiftUI.dylib`.
- **What is missing.** An app starts without what it links and we lack, strongly or weakly linked: an address that nobody can read stands for
  metadata, protocols and constants, a function that says its name for each function, and nothing (NULL) for the descriptor of a type, of a
  property or of a requirement, by which Swift knows a thing that is newer than the system. The log has a gap per library with the names, readable. Using
  one ends the app with exit 134 and `the app used type metadata for SwiftUI.App, which the Linux runner does not have`. Refusing such
  an app at start would say it sooner, but would also stop those that need the library for one screen only.
- **Work on it.** `python3 build.py` builds everything in the order needed; `python3 swift/build.py [LIBRARY...]` only Swift's libraries
  (`UIKit` and the others of `overlays/modules.py` are names too), and the end of it is an error when one of them imports what neither they nor
  the frameworks have. The apps of `swift/fixtures/` whose views are all there (`UI_READY` in `build.py`) or that need no SwiftUI, SwiftData or Core Data are built with those of `apps/`; others, such as LayoutProbe, by name. `$APKSIM_SWIFT_HOME` names a folder that has the toolchain
  (`toolchain/`) and the sources (`swift-src/`, `string-processing/`) already. A test app's `.swift` files need no more than being there;
  `build.py --help` has the files that change how.

The system font uses Inter with spacing fitted to measured iOS string widths (`runtime/SystemFontWidths.inc.h`).
The tools under `tests/tools` generate the spacing and symbol metrics from numeric measurements
(see [third-party notices](../../THIRD-PARTY-NOTICES.md)). Symbol measurements set the image size,
alignment and baseline separately from our drawings. Unmeasured symbols use estimated sizes.
Even with this adjustment, text is a little wider or narrower than on a phone. The image has fonts for
emoji, Chinese and Japanese too, which also stand in for PingFang, Hiragino, Apple SD Gothic Neo and Apple Color Emoji:
those have the names and sizes of iOS's fonts, not their shapes. Text in a script without a font shows as boxes: install one, or put it into
`/usr/local/share/fonts` (Korean: `fonts-nanum`). Text is ordered by the Unicode bidirectional
algorithm (`frameworks/UIKit/gfx/Bidi.c`), and Arabic is joined through the characters for its joined shapes, which a font
must have (DejaVu Sans does). HarfBuzz shapes runs of Indic scripts, Thai, Lao, Tibetan, Myanmar and Khmer in the
selected font. The image includes 15 Noto faces for these runs. Glyphs in a cluster share a UTF-16 position and their advances add up there.
The system font in other widths (`systemFontOfSize:weight:width:`) is Inter stretched sideways. A font takes OpenType features, by tag or by the
type and selector they are known under, values for the axes of a variable font, and a matrix.

Dates, numbers, units and lists follow CLDR 43, the generation of iOS 17, for 21 languages; others fall back to English
with a gap. `frameworks/Foundation/format/gen/gen_locale.py` writes the tables (`LocaleData.c`) from the CLDR JSON packages,
and `apps/CheckFormat/expect.js` what ICU 73 formats in 24 locales, for CheckFormat to compare with. Where iOS is known to
differ from CLDR (English medium dates joined with "at"), both say so.

## Swift headers and overlays
`sdk` is laid out as `swiftc -sdk` expects. Apple's Swift libraries are overlays: a module of Swift code of the same name as the
Objective-C framework, which it exports. Their sources were in the Swift project until 5.4. `overlays/fetch.py` gets the files that are
used of the pinned releases (Apache License 2.0) and checks them; they are not in this repository. `overlays/modules.py` says which
overlay is made of which, with what has to be changed in them; `overlays/<Name>/` is ours, written from the documentation, for what
came later (`UIButton.Configuration`, `UICollectionView.CellRegistration`, diffable data sources, `Logger`, `UTType`,
`PHPickerViewController`, ...). `swift/build.py` makes `build/swift/lib/libswift<Name>.dylib` of each, its module, and its list of names in
`build/swift/symbols/<Name>.txt`.
```bash
python3 swift/build.py UIKit os                # these two; no name: Swift's libraries and all overlays
python3 tests/swift_sdk.py                     # each module imports alone, and tests/swift/*.swift type-checks
```
- **The names of an overlay's symbols hold the types of the headers.** A wrong `nullable`, or an enumeration that is an integer, gives a
  function another name than the one an app imports, so a change to a header is a change to the ABI. `tests/swift/types.swift` checks
  types to the letter, and that what may be nil has to be unwrapped.
- **A conformance is a symbol too.** An app that uses one which is missing ends at start or at first use, and one that only ours has lets
  code compile here that Xcode refuses. `tests/conformances.py` compares both ways; `tests/conformances.txt` has the differences that
  stay, each with its reason, and `apps/CheckConformances` uses what the documentation lists.
- A method that Swift code reaches through an overlay is `NS_REFINED_FOR_SWIFT` (`__name` in Swift). Frameworks with structs in Swift
  where Objective-C has classes (configurations, `UTType`) have them in the overlay, around the Objective-C object, copied when a
  shared one is written to (`overlays/UIKit/SharedObject.swift`).
- **A struct is `@frozen` only if Apple's is.** The names are the same either way, but not where the value travels: an app that thinks
  `Logger` resilient gives the address of one, and a frozen one takes the object itself. An app shows which it is by importing `…VMa`.
- **Drawing** (`apps/CheckGraphics`). A path or clip gets smooth edges only when both the context and the saved
  graphics state allow it. Edge coverage can still differ from Quartz. An uncolored repeating pattern takes its
  tint opacity once per tile, combined with the context opacity.
- **PDF files** are read and written by our own code from ISO 32000 (`frameworks/CoreGraphics/CGPDFInternal.h` lists the parts). Reading: damaged files, passwords
  (RC4 and AES), all filters but `Crypt`, embedded and standard fonts, shadings, patterns, soft masks and blend modes. Writing: cairo draws the pages, and boxes, links,
  destinations, the outline, metadata and passwords are added when the file is closed. Not there: annotations are not drawn, colours of CMYK and ICC
  profiles are converted by formula. `apps/CheckPDF` has the checks, and its app draws any file: `apksim-ios-linux CheckPDF.ipa -- render FILE.pdf OUT`.
  Tags (`CGPDFContextBeginTag`) become the structure tree of a tagged PDF, with marked content in the pages. What a transparency layer holds belongs to the element that is
  open when the layer ends, and a page that cairo turns into a picture has no tags. "Plus darker" is drawn as colour burn, as PDF has no such mode.
- **Pixels, archives and symbols** (`apps/CheckGraphicsMore`). `frameworks/CoreGraphics/CGPixels.m` converts the pixel formats that cairo does not have: components of 5, 6, 10, 16
  and 32 bits, floating point and indexed colours. Such a bitmap is drawn with 8 bits a component. Views, layers, animations, view controllers and bar items can be archived
  with `NSKeyedArchiver`: what the nib decoder has a key for has that key, the rest has one that begins with `apx.`. Targets and actions, delegates, running animations and
  what a view changed only on its layer are not in an archive. Symbols have up to three parts for palettes and hierarchical colours; only the few symbols in `natural()`
  (`frameworks/UIKit/gfx/UIImage.m`) have colours of their own.
- `pdf(configuration:)` of a web view gives a page with a picture of what the view shows, so its text cannot be searched. `UICornerConfiguration` rounds what is
  drawn and clipped; which view counts as the container of a concentric corner is UNDOCUMENTED (`frameworks/UIKit/core/UICornerConfiguration.m` says what was chosen).

## System frameworks on Linux

`python3 swift/wanted/coverage.py [--missing]` compares the import lists of twelve apps against the libraries in this build.
A name can bind even when the device has no such service. The checks below exercise behavior, including errors and gaps.
To check the ABI, copy the unsigned apps built by `swift/fixtures/build.py` into `build/swift-fixtures` and use
`python3 tests/run.py CheckLedger-ios17 CheckSwiftDataModel-ios17 CheckCryptoKit-ios17 CheckNW-ios17`.
The Objective-C checks need no Swift libraries.

- **[Core Data](frameworks/System/CoreData/README.md)** supports a model made in code or the basic entity, attribute and relationship records in a compiled
  `.mom` or `.momd`. CheckCoreData's Inventory model and its compiled copy are in the app. Each context has its own
  objects, faults and pending changes. A child saves into its parent. Contexts can merge changes from other saves.
  `@FetchRequest` observes `NSManagedObjectContextObjectsDidChangeNotification` on the context and fetches again.
  Values send Combine's `objectWillChange` before mutation. Context notifications coalesce until save, merge,
  `processPendingChanges` or the next turn on the context queue. A merge delivers changes before returning.
  A child sees no transient state from its parent. Its saves transfer only edited transient values, including
  explicit clears. Those values stay out of store snapshots. Fetches filter and sort in
  memory, including those of a sectioned fetched results controller. There is no disk cache for results.
  To-many setters maintain inverses for sets and ordered sets. Indexed replacements accept the documented KVC
  order and the reversed arguments needed by a macOS Core Data test. The runner applies bulk replacements together,
  allowing swaps. The macOS test did not reliably swap existing members.
  An in-memory or SQLite store holds a property list snapshot with a revision. This is for small test data.
  Contexts and containers that save different objects do not disturb each other. Two saves of one object are a
  conflict for the merge policy. The runner supports adding fields with defaults and renaming attributes.
  Batch inserts from dictionaries, constant updates and deletes work on SQLite entities without relationships.
  Merge their returned IDs into existing contexts explicitly. Enable persistent history before opening the store
  to fetch change IDs by author, date or token. The history and store commit together. Query generations pin an
  in-process snapshot. CheckCoreData covers history, inferred migration, fetched properties and projections.
  CheckCoreData and CheckLedger read the saved file again in a new process. CheckLedger also writes on a private queue.
  Constraints, validation, inheritance and transformables work. Migrations take mappings made in code and entity policies. Apple's stores and compiled mapping models are unsupported.
  Attribute and relationship descriptions default to optional,
  as observed in a small macOS client. Child saves and merge timing were checked on macOS only.
- **[SwiftData](overlays/SwiftData/README.md)** accepts Xcode-generated model code and keeps its own versioned JSON
  store. `ModelContext._apxModelsDidChange` signals pending edits. CheckSwiftData tests disk storage and conflicts.
  CheckSwiftDataModel uses Xcode's macros to check predicates, sorting, optional arrays, inverse relationships,
  cascade deletion and relaunch.
- **CryptoKit** uses OpenSSL 3 in the host (`libssl-dev` to build). CheckCryptoKit covers incremental hashes, HMAC,
  HKDF, AES-GCM, ChaChaPoly, Ed25519 and P-256 signing and verification, including rejected signatures and altered
  tags. CheckKeys has the keys of P-256, P-384, P-521 and Curve25519 in all their forms (raw, X9.63, compact, compressed, DER, PEM), signatures,
  key agreement with HKDF and X9.63, AES key wrap and HPKE, against the vectors of RFC 3394, 5869, 5903, 6979, 7748, 9180 and 9500, and
  damaged keys. There is no Secure Enclave: `isAvailable` is false and making a key there throws, with an error that is a guess, as are
  the errors for points beside a curve. ML-KEM, ML-DSA and X-Wing are not there. This is a test process with no key isolation.
- **Network** has path monitoring, TCP and UDP clients and listeners, and client TLS. CheckNW sends data both ways
  on loopback. Listeners default to loopback. Lookup uses the first IPv4 address unless IPv6 is selected.
  TCP and UDP clients can bind a source address and port with `requiredLocalEndpoint`. Port zero lets the system choose.
  A UDP listener hands the first datagram from each sender to a new connection. Further packets from that address and port
  go to the same connection until it closes. Cancelling the listener stops new arrivals while accepted peers can still
  exchange messages. The runner keeps up to 256 peers per port and queues up to 64 datagrams or 256 KiB per peer,
  dropping new packets on overflow. To send one datagram in pieces, reuse the same content context and set
  `isComplete` on the last piece. The runner buffers up to 64 unfinished messages per connection.
  If a piece exceeds the size or message limit, the remaining pieces return the same error through
  the final piece. The next message can reuse that context.
  The runner holds a connection while operations are outstanding and through the state callback. The lifetime of
  an idle connection is up to the caller. CheckSockets exercises batched sends, discontiguous receives, finite listener limits
  and a custom framer over TCP. One framer can run above a stream, including a TLS client. It can defer readiness, schedule a
  wakeup and deliver messages with metadata across multiple reads. The runner limits a pending frame and the bytes queued for
  delivery to 16 MiB each. Stacking application protocols, TLS listeners and DTLS are refused, each with a gap.
  Bonjour TXT records preserve binary values and distinguish absent keys, keys without values and keys with empty values. An
  `NWConnection` over TCP asks the proxy of `--ios-net-proxy` for a tunnel (`CONNECT`, names are left to the proxy), unless it goes to this device or to a
  Bonjour service; one over UDP and the app's own sockets do not. TCP, UDP, IP and TLS have their `definition`, options and metadata
  (buffers of a TCP connection, time of arrival of a datagram); TLS has no `sec_protocol` options, and there is no QUIC. UNDOCUMENTED: that a refused tunnel is ECONNREFUSED.
  Establishment reports time the attempt, host lookup and handshakes, including through a proxy. The system resolver
  does not tell whether it used a cache or which DNS transport it used. The report uses `query` and `unknown`.
  Transfer reports take independent intervals on the connection's queue. They count bytes delivered to the app and
  bytes read or written at the stream boundary, including framing but excluding TLS overhead. Linux TCP_INFO supplies
  packet counts, retransmitted bytes and round-trip times. Some QEMU user-mode versions return only four bytes
  for TCP_INFO. Those metrics then read zero. CheckSockets probes the host separately and checks the byte
  counts after cancellation in both cases. Duplicate and out-of-order byte counts are unavailable
  and report zero. UDP counts one packet per datagram. There is no radio type on the simulated interfaces.
- **The calls of a URL session.** Its delegate queue should be serial, but some apps give one that runs several operations at once. UNDOCUMENTED: there
  too the calls about one task come one at a time and in order, with its end last (`-[NSURLSessionTask _apxEnqueue:]`); those of different tasks may overlap.
  So a call that blocks until a later one about the same task has come waits for ever, as on a serial queue. A session tells that it is invalid when
  the last call about every task is over.
- **Numbers of an app's own.** A subclass of `NSNumber` need only have `objCType`, `getValue:` and the accessor of that type, as Kotlin/Native's boxed
  numbers do; every other accessor, comparisons and texts are made from that one (`read_subclass` in `NSNumber.m`).
- **Scroll views under bars.** With `UIScrollViewContentInsetAdjustmentAutomatic` short content keeps clear of the bars in the content of a page of a
  navigation controller. The page finds it whenever its safe area changes: its view, or the first scroll view from there down through first subviews. So one in a
  container counts, one after a background does not, nor one that the app adds when the page is already there. What was found once stays so. Tables, and collections
  with a flow or compositional layout that goes down, always keep clear; with a layout of the app's own a collection is like any scroll view. UNDOCUMENTED: Apple's
  text says "the content view" and names tab bar controllers too; this is what the simulator of iOS 26.1 did with an app of ours (CheckUIKitCore, `scrolling.m`).
- **Web sockets** (`runtime/websocket.c`, RFC 6455) are `URLSessionWebSocketTask` and Network's `NWProtocolWebSocket`, as a client and as a listener.
  The task's handshake is a request like others: cookies, `--ios-ca-cert`, `--ios-net-proxy`, App Transport Security and `--no-network` count for it. A
  message over the limit, a frame against the rules or a text that is no UTF-8 closes the connection with 1009, 1002 or 1007. There is no
  compression. UNDOCUMENTED: that a redirection is followed, and which errors a broken connection has. `apps/CheckSockets` uses both against a
  server of ours, and `tests/websocket.py` checks the frames, whole and damaged, under the sanitizers.
  The server floods each client with 125-byte pings and reports the first matching pong on the same stream.
  A small send buffer limits how many pings an emulated client must process before it sees that report.
  Behind a close of either side a message is refused with ENOTCONN (UNDOCUMENTED: which error). A server that never pauses keeps neither the app's
  messages nor its cancel waiting, and what nobody receives is read only up to a limit, in which empty messages count too.
- **Bonjour** (`NWBrowser`, `NWListener.service`, `NetService`, `NetServiceBrowser`, `CFNetService`) knows the services of the apps that run with the same `--state` folder,
  and never asks the network: nothing leaves the machine, and `includePeerToPeer` is a gap. As on a phone the type has to be in the app's
  `NSBonjourServices`, and the user is asked once (`local-network` in `permission` and `--permissions`). A name that is taken gets a number. The
  domain is `local.` only. The TXT record on an endpoint reads the current advertisement while permission is granted.
  `apps/CheckNearby` checks changes, revocation and withdrawal between apps. `apps/CheckNet` checks CF registration,
  name collisions, TXT bytes, synchronous and asynchronous resolution, timeout and cancellation. CF clients use the
  modes of one run loop per service. Port zero reserves a name without appearing in a browse result.
- **Passkeys and security keys.** `ASAuthorizationController` makes and uses WebAuthn credentials with an authenticator of ours: a sheet asks, Face ID
  (`--biometrics`) says who is there, and the keys (ES256) stay in the app's data. **They are for tests**: anybody who can read that folder has them,
  the attestation is `none`, and the relying party's associated domain is not looked up. A security key is the same with a counter and without a name to
  find it by. A passkey also gives keys of its own (WebAuthn's `prf`) and keeps data (`largeBlob`, up to 1 MB); in Swift these are the classes of Objective-C,
  not structures. AutoFill of passkeys (its request waits, with a gap, until it is cancelled), other algorithms and the client data of a browser are not there. `apps/CheckPasskeys` checks what comes back with openssl, as a server does, and what a cancelled, excluded or withdrawn request answers. Sign in with Apple and saved passwords answer `notHandled` with a gap.
- **Compression** supports raw DEFLATE for COMPRESSION_ZLIB, Brotli, XZ for COMPRESSION_LZMA and framed
  LZ4 through both C streams and Swift filters. Raw LZ4 is buffer-only. Linux builds need zlib1g-dev,
  libbrotli-dev, liblzma-dev and liblz4-dev. The XZ decoder allows 128 MiB of working memory. Framed LZ4
  accepts up to 64 KiB per block and retains the previous window for matches. CheckCompression decodes macOS
  samples and tests short buffers. CheckCompressionSwift round-trips multi-block messages with small filters.
  Encoded bytes can differ across implementations. LZFSE and LZBITMAP report gaps.
- **Files.** `UIDocumentPickerViewController` shows the folder `Files` in the app's container (`--data`), which stands for
  the phone's file providers: put files there for an app to open, and find there what it exports. A copy that the app
  asks for goes to `tmp/<bundle identifier>-Inbox`. `UIDocument` and `NSFileWrapper` read and write files and packages
  in the container; there is no iCloud. QuickLook shows pictures, PDF files and text, anything else by its name with a gap.
  Bundle resource searches by extension and lists of resources return file URLs relative to the containing directory.
  A lookup by name gives an absolute URL. CheckFoundation verifies both forms and the resolved paths.
- **Finding text** (`UIFindInteraction`, `UITextView.isFindInteractionEnabled`, SwiftUI's `findNavigator` and `FindContext`) has a panel above the
  keyboard with next and previous, options and replacing; Command-F and Command-G work as well. Other views bring a `UIFindSession` of their own.
  How the panel looks is a guess, its words are English except "Done", and Swift's own form of `UITextSearching`, with a type for documents, is
  not there. CheckText and CheckUIRest cover it.
- **More about text.** Text fields and text views show marked text, for input methods with several steps; a search field's tokens have positions in front of its text.
  A text view that is not editable makes links of the web addresses, e-mail addresses, phone numbers, postal addresses,
  dates, flights and parcels that `NSDataDetector` finds (`frameworks/Foundation/net/NSDataDetector.m`: only common Western forms, and numbers that their check digit confirms; no names, money or
  measures). Attributed strings take
  writing directions, expansion, letterpress and ruby above, below, beside or in the line, Core Text's paragraphs hanging punctuation.
  Columns from top to bottom stand or lie as Unicode says (`gfx/Upright.c`), without a font's own vertical forms. Words are broken
  at soft hyphens (U+00AD) only, as there is no dictionary. Rich text (RTF, RTFD) is read and written with PNG and JPEG pictures; tables are read with their borders and
  colours, and text wraps in its cell (`frameworks/UIKit/gfx/RichText.m`, `ApxTextCells`); written again they are columns with tabs. An app's own tables and blocks (`NSTextTable`, `NSTextBlock`)
  have columns, spans, borders, margins and vertical alignment in TextKit 1, string drawing and labels without a limit of lines; blocks in blocks do not show, and rich text does not keep them. A flat RTFD has a form of our own, which only this kit reads. HTML can be written (`gfx/HtmlWriting.m`), and shows
  images from `data:` addresses and from files in the document's own folder, none from the network. `UIFontPickerViewController` lists the fonts there are. `apps/CheckTextMore` and `apps/CheckRestMore` cover it.
- **What bars and pages do since iOS 16**: the styles of a navigation item with its title menu, renaming and `UIDocumentProperties`, `preferredTransition = .zoom` with its gestures
  (`frameworks/UIKit/vc/ZoomTransition.m`), a tab bar that becomes small while its page scrolls, an accessory over it, the edges of a scroll view, badges of bar items, palettes and inline
  sections of menus. How far and how fast things move is UNDOCUMENTED and looks as on a phone at best. `apps/CheckUIRemaining`, `CheckUINew` and, for what a finger takes hold of, `CheckHands` cover them.
- **A calendar and TextKit 2.** `UICalendarView` with its decorations and both ways to choose days (`pickers/UICalendarView.m`; `apps/CheckCalendar`). `NSTextLayoutManager`, `NSTextContentStorage`, their fragments,
  selections and the viewport controller lay text out by paragraphs (`text/NSTextLayoutManager.m`; `apps/CheckTextKit2`). A `UITextView` that is asked for TextKit 2 draws with it, and its caret,
  selection and size follow the app's own fragments and the paragraphs that it leaves out. The markers of lists (`NSTextList`) stand in front of their items in both.
- **Newer parts of UIKit**, checked by `apps/CheckKitNew`: `UIArrangementViewController` and the fold as a reserved region (`vc/UIArrangementViewController.m`; the command `hinge` folds the
  device), menu elements that the responders fill, the main menu's configuration, a navigation bar that scrolling puts away, printers of an extension in the picker, the font panel, suggestions and
  dictated phrases (`suggest`, `dictate`), shadows of backgrounds and the restriction to share no copies.
- **Smaller parts of UIKit**, each with a page in `apps/CheckKitMore`. The focus of a hardware keyboard on an iPad with groups, guides and the halo (`core/UIFocusSystem.m`); glass (refraction and a highlighted rim on the CPU, without merging adjacent shapes), the ticks and the
  neutral value of a slider, a page control that runs by a timer, search suggestions, items of a text with their menus, the large content viewer, `UIUpdateLink`, `UIImageAsset` and `UIImageReader`, placeholders of drops,
  `UICollectionViewTransitionLayout`, the document browser (a plain list of the app's documents), `UIDocumentViewController` and `UIManagedDocument`. In UIKit Dynamics: fields of forces, regions and item groups, which collide
  as the convex outline of their items (`dynamics/`). Text is dragged out of a selection and dropped with a proposal, and pasted through `UITextPasteDelegate` (`drag/`); a drag that rests opens what is `springLoaded`
  (buttons, segments, tabs, rows and items). `prefersInterfaceOrientationLocked` holds the interface when the device turns, and a scene tells its `effectiveGeometry`.
- **Menus and what is shared**, with a page in `apps/CheckTables`: the main menu of `UIMenuSystem` and `UIMenuBuilder`, which nobody sees but whose key commands work, `UIDocumentMenuViewController` in front of the document picker,
  the menu of a cell (`UICellAccessoryPopUpMenu`), and `UIActivityItemsConfiguration` in a `UIActivityViewController`. An app is never asked to build the context menu system.
- **What stands for a thing outside the app.** The control commands `pencil`, `band` and `hinge` (docs/internals/ios-protocol.md) are a pencil's tap and squeeze, a pointer's band, and the hinge of a device that folds. There is one window
  scene: a request for another one gets an error, and a `UIWindowSceneActivationAction` gives its place in a menu to its alternate. There are no Writing Tools and no replies suggested by a keyboard, and nothing begins of `UIPreviewInteraction`, for no
  finger here presses harder. `UICloudSharingController` shows that there is no iCloud and tells its delegate (a gap). Lists do not set `listEnvironment` in the traits of their cells.
- **The tabs of an iPad (iOS 18).** `UITab`, `UITabGroup` and `UISearchTab` (`frameworks/UIKit/vc/UITab.m`, `TabObjects.inc.h`), the bar at the top, in one row with the navigation bar
  (`TopTabs.m`), and the sidebar with sections, actions, swipes, menus, drops, a header, a footer and a bar below (`TabSidebar.m`). What the user hides, moves and pins is kept by the
  `customizationIdentifier`. An app gets that bar with tabs, and, with plain `viewControllers`, when it is told that it runs on iOS 18 or later, which is so when it is made for no older one. How wide the sidebar is, when it lies beside or over the page by itself, and all
  sizes are UNDOCUMENTED. `swift/fixtures/CheckTabs` covers it with UIKit and SwiftUI.
- **Lists, movement and bars that the user arranges.** Section index titles, and two fingers that choose many rows or items (`controls/SelectMany.m`); interactive transitions that pause, start later
  or run by an interruptible animator (which the kit starts itself); keyframes with all their curves; page curls of views, of `UIPageViewController` with one page or two, and partly over what is
  presented (`vc/PageCurl.m`); the pages where the user arranges a tab bar and, on an iPad, the middle groups of a navigation bar ("Customize Toolbar"), kept by the item's
  `customizationIdentifier`. A search bar's own icons, an alert's picture, `UIPopoverController`, popovers that an app draws (`popoverBackgroundViewClass`), the lines of a menu's titles, symbols that give way to others in
  buttons and bars, `UITextInteraction` in a view of the app's own (caret, words, handles and the edit menu; no magnifier), and `UITextFormattingViewController` as one plain page, without one to
  choose a font (a gap). How these look, and how far and fast they move, is UNDOCUMENTED. `apps/CheckControlsMore` covers them.
- **Pasteboard notifications.** A process can listen for changes of its general pasteboard. The opt-in notification
  carries no clipboard data. Named boards are separate and the host clipboard is never involved. A swipe down
  or long press expands a notification banner to show its actions and, when the app bundles a matching
  `com.apple.usernotifications.content-extension` under `PlugIns/*.appex`, loads and hosts its `UserNotificationsUI`
  view controller inside the banner. CheckSystem covers it.
- **Drag and drop** works within the app, by a long press, between views, and out of and into tables and collections.
  A list does not open a space while something hovers over it. There is one drag at a time, and no other app.
- **Films' pictures** need the [plugin](PLUGINS.md) [`video`](plugins/video/README.md), FFmpeg's decoders for H.264, AAC and MP3, and for HEVC and VP9 when it is
  built with them. With it `AVPlayerLayer`, `AVPlayerViewController` and SwiftUI's `VideoPlayer` show the picture of the time that the player is at, turned, cut
  to its clean aperture and in its own colours; one that comes too late is left out. `AVPlayerItemVideoOutput`, `AVAssetImageGenerator`, `AVAssetReader` (samples as
  they are, pictures, and sounds as PCM) and `VTDecompressionSession` work too. Of a film only the pictures that the decoder needs are kept, however long it is (a 1080p one of a minute: 160 MB for the whole process), and a `shot` waits for the
  right one. Not there, each with a gap: tone mapping for HDR (its colours are flat), edit lists with several parts in a film in fragments, or with another speed, pixel formats other
  than BGRA, 420v, 420f and x420. A read that fails is tried again every second while the film goes on. `AVAssetReaderAudioMixOutput` mixes audio tracks on `ApxSoundLine`, and `AVAudioFile`, `ExtAudioFile`, `AudioConverter` and `AVAudioConverter` read and convert PCM (and decode compressed audio with `video`).
  `apps/CheckVideo` covers it when the plugin is there (`python3 plugins/video/build.py`; `APKSIM_TEST_VIDEO=1` insists), `tests/video.py` damaged films.
- **AVPlayer sound** is off by default. `--audio on` sends the first enabled audio track (file playback, HLS transport-stream/fMP4/packed audio, and `AVSampleBufferAudioRenderer`) to the default ALSA device in stereo at 48 kHz.
  Compressed audio needs `video`. The device must be visible inside the container. `--audio mute` and `--audio off` leave it closed.
  A seek or pause stops the old output. Forward speeds from 1/8 to 8 change pitch as well. Switching tracks
  while playing is outside this path. CheckVideo records test tones through ALSA's file output and checks the samples without a speaker.
- **Without the decoders**, time passes, items get ready, end,
  loop (`AVPlayerLooper`) and follow each other (`AVQueuePlayer`), seeks and observers of time work, and an `AVPlayerLayer` is black where the film
  would be, with the line "No video decoder: H.264 1280x720" and a gap in the log that names the plugin. `MediaFile.c` reads the headers of MP4 and QuickTime files, whole or in
  fragments; WAV, AIFF, CAF, MP3, AAC and FLAC are read as well. From a server only the parts that are needed are
  asked for (`Range`, a megabyte at a time), or all of it when the server knows no ranges, with an asset's own header fields, user agent and cookies, each
  of which goes only where it belongs; URLs with a scheme of the app's own go to its `AVAssetResourceLoader`, and on to where it redirects. Local films use positional reads from an open descriptor. A truncated file fails the read safely. An asset that is dropped or cancelled ends its request. A station
  that never ends counts as live. Titles, artists and covers are
  `AVMetadataItem`s, from ID3 and FLAC too, languages are `AVMediaSelectionGroup`s. Subtitles that are chosen (text tracks, WebVTT of a stream) are drawn at the lower edge of the picture; captions inside of pictures are a gap. Access logs have an entry for each variant that was played, error logs one for each failed request.
  Swift's `asset.load(.duration, .tracks)`, `status(of:)` and `images(for:)` are in `overlays/AVFoundation` (CheckMedia).
  `AVPlayerViewController` has play, skip, mute, a scrubber, a menu for speeds, subtitles and languages, and Close, which do not fade away; one inside of a view has a button for the whole
  screen, where the title of the item's `externalMetadata` or the film's is shown, and tells its delegate; there is no picture in picture and nothing for the lock screen, and how they look is a guess, as is which of them a small player leaves out. An item
  fails, each with a gap of its own, for protected tracks, for VP9 and AV1 video (with the plugin too, as phones do not play those files) and for sounds of unknown kinds alone; pictures from
  `AVAssetImageGenerator` fail with `AVErrorDecoderNotFound` without the plugin. The control command `media [N] state|play|pause|seek SECONDS|volume 0..1|mute on|off` holds a film where a
  screenshot is to be taken; `settle` does not wait for one that plays, but it does for a label that an app changes more often than
  five times a second: use `media pause` there. UNDOCUMENTED, so guesses marked in the sources: the order of what KVO tells, the reasons for waiting, which error a
  server's answer becomes, how long a seek takes. `apps/CheckPlayer` covers it, `tests/resources.py` the damaged files
  and tags, with limits for memory and time.
- **HTTP Live Streaming** plays from playlists (RFC 8216) with segments as transport streams or fragmented MPEG-4, open or locked with AES-128, also as parts of one file, over
  discontinuities, and while they still grow; with the plugin `video` its pictures are seen. The first variant of the main playlist that can be read, and whose `CODECS` name
  pictures that can be decoded here, and that is within `preferredPeakBitRate` and `preferredMaximumResolution`, is played, whatever the network does. Other sounds and subtitles
  (`EXT-X-MEDIA`) are in the media selection groups and are streams beside it, and variables (`EXT-X-DEFINE`) are filled in. Three segments are kept. When the next one is late the player waits and
  `AVPlayerItemPlaybackStalledNotification` is posted. A growing stream is played from three segments before its end, also after a seek to its end, and
  after a pause that was longer than the stream keeps its segments. A playlist from a server names no files of the device (a gap), and lengths, keys, headers and
  playlists have limits: what is beyond them fails as damaged. UNDOCUMENTED, so guesses: that `asset.tracks` is empty and only the item has tracks, where the time of a growing stream begins, how a segment's clock
  becomes the film's time. Not there: keys of FairPlay and SAMPLE-AES
  (the item fails as protected, and an `AVContentKeySession`'s key requests end with an error), low latency parts, and reading or exporting a stream's samples. **Timed metadata** (ID3 in transport
  streams, fMP4's event messages) and **date ranges** (`EXT-X-DATERANGE`) reach `AVPlayerItemMetadataOutput` and `AVPlayerItemMetadataCollector`, and `currentDate` and `seekToDate:` follow the playlist's dates. **Interstitials**
  come from the playlist (`X-ASSET-URI`, `X-ASSET-LIST`, cues, limits) or from an app's `AVPlayerInterstitialEventController`. `AVAssetDownloadTask` and its configurations save a stream as a folder
  `Library/Media Downloads/*.movpkg` that plays without a network; its keys lie beside it, and interstitials are not saved with it. A **playback coordinator** keeps the players of one `AVPlaybackCoordinationMedium` together; there is nobody to share with outside the app.
  **What a player tells**: an `AVMetricEventStream` hears of requests (playlists, segments, keys), the first moment that is likely to keep up, waits, seeks, variants, and the sums at the end, also of a download.
  A resource loader's delegate is asked for sign-in and renewals, and `sendsCommonMediaClientDataAsHTTPHeaders` sends what is known. UNDOCUMENTED, so guesses: when a session of these events ends, and what of an event is archived.
  `tests/resources.py` feeds damaged playlists and transport streams.
- **Films and sounds that an app reads by itself.** `AVSampleBufferDisplayLayer`, its `sampleBufferRenderer`, `AVSampleBufferAudioRenderer` and
  `AVSampleBufferRenderSynchronizer` take sample buffers, ask for more, and go by a `CMTimebase` or `CMClock` as documented. Pixel buffers are shown without a
  plugin, compressed pictures and compressed audio with `video`, and audio plays over ALSA under `--audio on`. A time may run backwards, a buffer may have several pictures, and one is cut to the clean aperture of its
  format. `VTDecompressionSession` gives B-frames later than their data only when it may (`kVTDecodeFrame_EnableTemporalProcessing`; without the flag it does the same, with a gap). iOS 27's receivers and Swift's own names for `CMTimebase` are not there. UNDOCUMENTED, so guesses: how many
  buffers are enough, when the app is asked again, on which queues it is called, and that a damaged picture makes the renderer fail until it is flushed.
  `apps/CheckVideo` covers it.
- **Films that an app makes.** `AVMutableComposition` puts parts of films and sounds after and beside each other, at other speeds too, and the player, `AVAssetReader` and
  `AVAssetImageGenerator` take it as they take a file. An `AVVideoComposition` draws several tracks into one picture: transforms, opacity and crop rectangles with their ramps, a compositor of
  the app's, a block with a `CIImage` filter, and layers with their animations; an `AVAudioMix` sets volumes and ramps. `AVAssetWriter` writes `.mp4`, `.m4v`, `.m4a`, `.mov`, `.wav`, `.aiff`, `.aifc` and `.caf` from
  sample buffers and pixel buffers, and `AVAssetExportSession` copies a film's samples when it can and encodes them when it must. A film is written in fragments that
  can be read before it is complete (`movieFragmentInterval`), or given to a delegate as segments with their reports, on a grid or by `flushSegment`. The video encoder is our own (`H264Encoder.c`: H.264 Constrained
  Baseline, a key frame and predicted ones, up to 4096 pixels). Limits: HEVC is asked for and H.264 written, AAC is asked for and PCM written, each with a gap; no tracks of timecode, no ProRes, no second pass. Reading compressed parts needs the plugin `video`. CheckCompose and CheckWriter cover it.
- **More in a film than pictures and sound.** Tracks of metadata (`mebx`) are written with `AVAssetWriterInputMetadataAdaptor` and read as groups. `AVMovie`, `AVMutableMovie` and `AVFragmentedMovie` open a film, move, scale and remove parts of
  its tracks, and write a new header into the file or into one of its own that refers to it; the old header stays in the file as free space. `AVCaption`s have styles, regions and times, are written and read as tracks of 3GPP timed text and WebVTT and as files of iTunes timed text, and are drawn.
  Limits: samples of one track in several files, sounds at another speed and references to servers are refused; ruby and backgrounds are lost in tracks, each with a gap; no SCC, no captions of CEA-608 in films. CheckMovies covers it.
- **Beside the film.** `AVPlayerItemLegibleOutput` gives the texts as attributed strings, `AVSynchronizedLayer` keeps an item's time. The phone has no camera and no microphone: the types for formats, ports, several cameras, sound and film outputs are there,
  no device is found, and recording raises as without a connection. There is no picture in picture. **Speech** asks for permission and has a recognizer that is not available: a task ends with an error.
  **SoundAnalysis** has no classifier: making a request fails. Both say so in a gap.
- **Media buffers.** Core Video's pixel buffers and pools and Core Media's block buffers, format descriptions (with the
  size read from H.264 parameter sets) and sample buffers work on plain memory. `VTCompressionSession` finds no encoder (`AVAssetWriter` has one), and there is a decoder only with
  the plugin `video`: VideoToolbox answers that none was found. CheckMediaBuffers covers sample buffers and PCM conversion.
- **[HealthKit](frameworks/System/HealthKit/README.md)** has a store in the app's container, a sheet that asks for access, the queries
  with their Swift descriptors, workouts, and medical documents (CDA) with their title and names. `--health` and the control command `health` put samples in. CheckHealth and
  CheckHealthStore cover it.
- **[Printing, LinkPresentation, QuickLookThumbnailing, MetricKit, HomeKit, CarPlay, TipKit](frameworks/UIKit/printing/README.md)**: printing makes
  a PDF in the app's container; there are no homes, cars or metrics, as on a device without them (a home can be asked to add an accessory, and says that it cannot); tips keep to their rules.
- **Other devices** are played by control commands (docs/internals/ios-protocol.md), and until one adds something there is nothing near. **CoreBluetooth** scans, connects,
  reads, writes and subscribes to devices described in JSON (`bluetooth add`), and `bluetooth central` is the other side of a `CBPeripheralManager`; L2CAP channels, channel sounding, ANCS and
  restoring after a launch are not there. **GameController** has pads (extended, micro, Xbox, DualShock, DualSense), a keyboard, mice and the virtual controller on the screen (`gamepad`), with handlers,
  polling, snapshots, live input, motion, light and battery; no pad has haptics. **CoreNFC** reads and writes NDEF, MiFare, ISO 7816, ISO 15693 and FeliCa tags (`nfc tag`): a tag's memory and its
  answers are what the JSON says, and nothing is encrypted or authenticated. **WatchConnectivity** has the phone's half (`watch pair`, `install`, `reach`). `apps/CheckRadios` covers these four and the next item.
- **MultipeerConnectivity** connects apps in several runners with the same `--state`, or sessions of one app: finding, inviting, up to 8 peers that all know each other, data, streams, resources,
  the two views of the framework and connections that an app arranges by itself. It goes over 127.0.0.1 and is not encrypted, whatever the session asks for, and peers get no certificate.
- **CallKit and PushKit**: calls that an app reports or starts, with a banner while one rings, groups, holding, DTMF, the audio session's activation, and the directory's extensions (`call`, `push voip`). An app that
  gets a VoIP push and reports no call is ended, as documented. **CoreTelephony** knows no carrier, no plan and no quick switch, and says so. `apps/CheckCalls` covers them.
- **GameKit** has a Game Center of one device: the player signs in by the control command `gamecenter` or on a sheet, and friends, leaderboards, achievements, challenges and
  saved games are kept in the app's container. Matches in real time connect apps in several runners with the same `--state`, or players whom `gamecenter` plays; turn-based matches go on
  with players whom it plays. The access point, the dashboard and the matchmakers have screens of ours. There is no voice chat: `isVoIPAllowed` says no, and a match gives none. `apps/CheckGames` covers it.
- **CoreML** runs public models on the CPU, in 32-bit floats: `.mlmodel` files (linear models, vector machines, tree ensembles, nearest neighbours, feature transforms, pipelines, neural networks with loops,
  branches and layers of the app's own, `MLCustomLayer`) and ML programs (`.mlpackage` with its weights, about 130 operations, functions, states, lists). `MLUpdateTask` teaches nearest neighbours and networks
  (inner products and convolutions, SGD and Adam, also through recurrent layers that stay as they are). `MLModelStructure` and `MLComputePlan` say what a model is made of and what share of the work each operation of a program is, on the one device there is, the CPU. An operation or a layer that does not run is refused by name when the model is compiled. **A `.mlmodelc` that Xcode compiled is refused**, as its form is not
  documented: an error and a gap that say so, so an app needs its `.mlmodel` or `.mlpackage` beside it or downloaded. So are Apple's own models (sound, words, detectors). **ARKit** has its sessions, configurations, anchors, geometry and the arithmetic of a camera, and says that
  no configuration is supported, as on a device that cannot. The joints of a body's skeleton have their documented names and order of descent, and a neutral pose with measures of ours. `ARSCNView` and `ARSKView` show their scenes over black, with the camera at the origin. World maps and scanned objects are read, changed and kept
  in a form of ours; Apple's own archives of them are refused. `apps/CheckModels` covers both.
- **Siri's phrases, previews, file providers, cards**: `INUIAddVoiceShortcutViewController` and its button keep an app's phrases, which nobody listens for. `QLPreviewController` asks the preview extensions
  in the app's own package for the types that they name (a view, a drawing, data or a file). **File providers** run in the app's own process (`NSFileProviderManager`): a replicated one's items are files in the app's container, what the app changes there through
  `NSFileCoordinator` goes to the provider, and the steps of a test (`NSFileProviderTestingOperation`) run one by one. An item that is not downloaded comes when it is read with a coordinator. There is no Files app, so nobody asks for
  a provider's actions, and symbolic links and packages are kept as files. **Wallet** can add no card, as there is no chip, and has no identity documents; the control command `wallet` asks an app's extensions of a bank
  (`PKIssuerProvisioningExtensionHandler`) and for payment codes in its place. **Matter's setup codes** (QR and by hand) are read and written, and no accessory can be set up. What a
  password manager's extension is made of is there, with no keyboard that would start it. `apps/CheckServices` covers these, and Health's samples of several values, records, medication, files and effort scores.
- **What this phone does not have**: ReplayKit records nothing, ExternalAccessory finds nothing, DeviceCheck, App Attest and AdServices are not supported, Social and MessageUI have no accounts, Safari has no reading list
  and no content blockers. Each answers with its documented error, and what an app waits for ends. `SLComposeServiceViewController`, `SLRequest`, `LARight` with its store and `LADomainState` work.
  Numbers of enumerations, texts of keys and error domains that the documentation does not give are in the order of the names or like them, in all of these.
- **IOSurface** (`frameworks/System/IOSurface`), from Apple's public documentation: creating, planes, locking (which waits for Metal work that was committed, and refuses with
  `avoidSync`), seeds, values, use counts, looking one up by its number. Core Video's buffers have one when they are asked to, Metal's textures can lie over one, and one can be a layer's
  contents: 32BGRA is shown as it lies there, 32RGBA and 64RGBAHalf are converted, other formats are a gap. There is one process, so ports and archives are not there, and "purgeable" is only
  remembered. GUESSED: the numbers of the options and errors, the text of the keys, rows of 64 bytes, the largest sizes, that a new colour space does not change the seed. Checked by CheckSurface.
  The same check samples material and glass with the background both inside and outside a fading group, a masked and a
  projected material, and a snapshot of an attached effect view. Backdrop filters composite the surfaces beneath the
  group on demand. Snapshots replay ancestor content and preceding siblings in the view's coordinates. Ancestor
  transforms in this replay are affine approximations, and a detached view has no external backdrop.
- **Engines that draw their own screen**, as Flutter's: `CADisplayLink` on a thread's own run loop, layers that take the picture of an IOSurface, a hidden view for the text,
  and what they say of their screen for `nodes` and `tap-text`: Flutter's from the first question on, others after `voiceover on`. CheckEmbedder does these as Flutter's public embedder does, and CheckFlutter (`swift/fixtures`) is an app of Flutter's, built on a Mac. A gap by name: the spelling checker's
  dictionary. `UIFocusItem` for keyboards is not there. Core Text's glyphs have the numbers of the font's file, so text that an app shapes itself comes
  out right; glyph 0, which on a device is the box for a missing character, draws nothing, and a variable font has only its default values (a gap).
- **ScreenCaptureKit** (`frameworks/System/ScreenCaptureKit`), as on a phone whose owner does not let the app record: the picker is not available, a stream does not start (`userDeclined`).
- **[Metal and MetalKit](frameworks/System/Metal/DESIGN.md)** in software: buffers, textures, encoders, events, drawing with depth, stencil, blending and
  samples, computing, `CAMetalLayer`, `MTKView` and `MTKTextureLoader`; textures in ASTC and PVRTC are decoded (`runtime/blocks.c`). Shaders run as text (`makeLibrary(source:)`)
  and as Xcode compiled them (`.metallib`), also SwiftUI's, for `colorEffect`, `distortionEffect`, `layerEffect` and styles. What a compiled one needs that is not
  there is a gap with its name when the app asks for the function. Textures in blocks (BC, ETC2, EAC, ASTC with HDR), indirect command buffers, times,
  residency sets, binary archives and file loading work, the classes of Metal 4 for an app that asks for them, and MetalPerformanceShaders' filters for images and products of
  matrices. `--ios-metal off` takes the device away. It is a library of its own, `Metal.dylib`, loaded on first use.
  CheckMetal, CheckMetalMore and the fixtures CheckShaders, CheckEffects and CheckShaderArguments cover it, and `tests/metal/run.sh` its engine without the runner.
- **[Vision, VisionKit and Core Image's detectors](frameworks/System/Vision/README.md)** read codes (QR, Aztec, Data Matrix, PDF417 and codes of bars) and find
  rectangles. Text, faces and the rest fail as Vision's errors say, with a gap; the scanners of VisionKit are not supported.
- **Core Image and files of pictures.** A `CIContext` renders to bitmaps, images, pixel buffers and PNG, JPEG or TIFF data in the formats with 8 and 16 bits, half and full floats and in RGB and
  gray color spaces; filters always work on linear sRGB (another working space is a gap), and drawing needs a `CGContext`. `CGImageDestination` writes PNG, JPEG, GIF, TIFF (several pages, uncompressed)
  and BMP; of these two only files without compression or in PackBits are read. WebP, moving ones too, is read when `libwebp.so.7` is installed, as in the image (`runtime/webp.c`). `UIImage` takes the first page of a PDF. `vImageConverter` goes between the RGB and gray spaces that Core Graphics
  has here. CheckMediaMore covers it. `CIRAWFilter` develops DNG files with a Bayer mosaic or with linear colours, of 8 to 16 bits, uncompressed or in lossless JPEG, with exposure, white balance, shadows,
  a tone curve and the orientation. Not decoded, with a gap: the makers' own raw files (CR2, NEF, ARW and the like), DNG in lossy JPEG, JPEG XL or floating point, and raw pixel buffers;
  sharpness, noise reduction and lens correction say that they are not supported. `CIFilterGenerator` makes one filter of a chain and keeps it in a file of our own form. CheckLeftovers covers both.
- **Small classes of UIKit** (`apps/CheckLeftovers`): `UIScreenshotService` (the command `screenshot [FILE.pdf]` is the user's screenshot, and asks the app for its PDF),
  `UISearchContainerViewController`, `UIVideoEditorController` (two sliders cut a piece out of a film; it needs the plugin `video` to show frames), `UIViewLayoutRegion` (the corners have no
  system controls to keep away from), `NSAdaptiveImageGlyph` (whatever ImageIO reads; not HEIC, which the system's own glyphs are in) and `UILexicon` (the names of the contacts, if the app may
  read them; there are no text shortcuts here).
- **[PDFKit](frameworks/System/PDFKit/README.md)** has documents, pages with their text, annotations, forms and writing them again (with passwords in any
  letters and smaller pictures, if asked), and the view with its finger's work, finding and
  thumbnails. The fixture CheckPDFKit covers it.
- **[PencilKit](frameworks/System/PencilKit/README.md)** draws with a finger, erases, undoes and shows its tool picker, whose state is kept by name. The lasso moves, scales, turns, copies and deletes
  strokes, and strokes follow the ruler. A saved drawing has a form of our own.
- **[OpenGL ES 2 and 3](frameworks/OpenGLES/README.md)** and GLKit (its view, effects and texture loader) work with the [plugin](PLUGINS.md) `opengl`, Mesa's software renderer. It is not in the
  image (152 MB); without it there is no `EAGLContext`, with a gap that names it.
- **[StoreKit](overlays/StoreKit/README.md)** has no storefront or payment service. Products and entitlements are empty, event streams finish
  and purchases and sync throw. CheckStore verifies that startup can continue. Discounts keep the supplied fields.
  A compact promotional offer is kept as two opaque options. Only the option count was checked on macOS.
  A price style carries its currency and locale. There is no signature validation or receipt generation.
- **[The modules between SwiftUI and another framework](overlays/SwiftUIBridges.md)** (`_SwiftData_SwiftUI` and eight more) come with the two
  imports, as in Xcode. CheckUIData covers SwiftData's and the fixture CheckUIBridges the others.
- **[AppIntents, Intents, WidgetKit and ActivityKit](overlays/AppIntents/README.md)** support local values and
  running an app's own intent, with its questions, dialogs and errors, also by the control command `intent`. CheckIntents covers that and
  controls (`control`), CheckActivities the absence of widget, Siri and Live Activity services.
  CheckWidgets constructs [widget configurations](overlays/WidgetKit/README.md) and Dynamic Island regions. There is no widget host to render them.
- **[Charts](overlays/Charts/README.md)** draws all marks, axes and legends of iOS 16 to 18, with selection, scrolling and the plots of functions.
  Charts in three dimensions are missing. The fixture CheckCharts covers it.
- **AlarmKit** has its values and a manager that declines: there is no alarm service. CheckAlarms covers it.
- **Stores in the app's container**: `CNContactStore`, `EKEventStore`, `PHPhotoLibrary` and `CSSearchableIndex` keep what the app saves in
  `Library/.apksim`, and find nothing else: no accounts, no calendars or pictures of a person. Permissions are asked as before.
  `CSUserQuery` finds the items that have the words a person types, and suggests words of them.
  The contact picker, `PHPickerViewController`, `UIImagePickerController` and `UIImageWriteToSavedPhotosAlbum` use the same data.
  Contacts have groups, vCards and a history of changes, events and reminders repeat by the rules of RFC 5545 (`frameworks/System/EventKit/Recurrence.m`)
  and events have their pages (`EventKitUI`), pictures and videos are edited with
  adjustment data, and put back, and `UIImagePickerController` lets a square be moved and scaled. Not there: the alarms of events do not ring, Live Photos (the video
  is only kept), trimming a video in the picker, and `AssetsLibrary` is empty. Deleting pictures asks nobody.
- **Files that must not change** (`NSFileImmutable`, `NSFileAppendOnly`) are refused by the host's `open`, `fopen`, `rename`, `unlink` and `truncate` with `EPERM`; SQLite's own
  files and a folder's contents are not looked after. Numbers and dates are written with the digits that a locale asks for (`@numbers=roman` too).
  The sections of Chinese names need ICU (`libicu74` or another version), which the image does not have.
  `apps/CheckLastMore` covers these, with WebP, compressed textures, tables of rich text and groups.
- **A contact's card** (`CNContactViewController`) shows, edits and makes contacts of that store. `LAEnvironment` tells whether a face or a passcode is there, and `spotlight reindex` and
  `spotlight import FILE` ask the app's own Spotlight extensions.
- **`AVAudioSession`** has ports, data sources, routes and modes; the control command `audio` connects headphones and other ports, interrupts, resumes, mutes the microphone and plays other
  audio. Nothing is recorded, and the volume only changes what the app reads. `apps/CheckServices` covers this and the item above.
- **BGTaskScheduler** keeps requests over launches and starts none by itself: `background tasks` lists them, `background launch ID` runs one
  and `background expire ID` ends its time. A continued processing task starts at once.
- **Keys and streams**: `SecKey` makes, imports, stores and uses RSA and P-256 to P-521 keys with the host's libcrypto, `SecPKCS12Import` gives
  identities, and a stream may go through a SOCKS proxy or be the server's side of TLS. A key of the Secure Enclave is an ordinary one that cannot be
  exported. CheckDataMore covers all of these, the ciphers of CommonCrypto, Core Data's migrations and the index sections of other scripts.
- **CheckUnavailable** checks Sign in with Apple and OSLog. The runner cannot open a sign-in session, store credentials
  or read a system log. It reports these as unavailable. CheckSignposts exercises [signpost IDs and intervals](https://developer.apple.com/documentation/os/ossignposter)
  without a recorder. The archive format is local. The runner tracks consumed intervals without validating
  log and name pairs. It does not support metadata messages or Instruments.
  **CheckDeviceServices** covers CoreHaptics, MediaPlayer and PassKit. There is no haptic engine,
  system media picker, remote control service or payment authorization. Now Playing state is local to the app.
- **[JavaScriptCore](javascriptcore/README.md)** is there with its Objective-C, Swift and C interfaces. `Intl`, `WebAssembly` and the names that `JSExportAs`
  gives in apps built by Xcode are gaps. A **web view** runs the app's scripts with it (user scripts, `evaluateJavaScript`, messages, content worlds) and loads pages of its own schemes. A link's
  context menu is the app's (`WKUIDelegate`) when it answers at once. Of **web extensions** (`WKWebExtension`) the manifest is read, from a folder or a ZIP, in the user's
  language, and match patterns, permissions with their ends, windows, tabs, commands and the extension's own pages work; its background content, injected scripts, rules
  and button do not run, which the context's `errors` and a gap say. Whole pages need the plugin `web`
  ([more](webengine/README.md)). Without it there is no page engine: what they want of the document beyond its title, text, source, address and size throws and is a gap with its name, and the page's own scripts do not run.
- **AVFAudio** has an engine that mixes: `AVAudioEngine` pulls source, player, mixer, effect and sink nodes, in time with the ALSA device under `--audio on` (with a clock when it is closed) or by
  hand (`enableManualRenderingMode`). Player nodes keep to start times, loops, interrupts and their completion types; volume, pan, rate, taps and nodes that go to
  several others work. Effects are the EQ (biquads), delay, varispeed and time pitch; reverb is a plain one of our own, `AVAudioEnvironmentNode` places mono sources around a listener (the documented distance models, equal-power panning whatever algorithm is chosen, a room), and distortion bends loud parts, the same way for all its presets (a gap). Buffers convert between all PCM layouts,
  rates and channel layouts, and `AudioFormatGetProperty` answers about formats, layouts and decoders. The numbers of its properties are UNDOCUMENTED and our own: an app
  that Xcode built asks with others, and a gap names them. Not there: input, voice processing, audio units by their description, a model of the head (HRTF), MIDI devices.
  **Music**: `AVAudioSequencer` reads and writes Standard MIDI Files, edits and loops tracks and plays them to the frame, also by hand; `AVAudioUnitSampler` and `AVMIDIPlayer` play SoundFont 2 banks (with their filter, both envelopes, LFOs and modulators; not their reverb and chorus),
  WAVE files by their `smpl` and `inst` chunks, and simple tones of our own when no sound is loaded. DLS banks, `.aupreset` and EXS24 files are not read (gaps). CheckPlayback covers it. CheckAudioEngine and CheckMediaMore cover it.
  CheckAudioMessages targets iOS 27 using the local compiler. Activating or
  deactivating a session sends one typed message per transition on the main queue. That timing is a runner
  choice. There are no system interruptions.
- **XCTest on Linux** (`ApksimKit-XCTest.dylib` + `overlays/XCTest`): `--xctest [--only FILTER] [--skip FILTER] [--junit FILE.xml]`
  runs Objective-C and Swift `XCTestCase` suites directly in `apksim-ios-linux`, supporting bundles without `LC_MAIN`,
  `XCTestExpectation`/`XCTWaiter`, `XCTSkip`, `XCTestObservationCenter`, `@rpath/XCTest.framework/XCTest` normalization,
  and XML 1.0-safe UTF-8 JUnit output. CheckXCTest covers it.
- **XCUITest on Linux** (`frameworks/System/XCTest`, `runtime/uitest.c`, `frameworks/UIKit/core/UITestTree.m`): `--xcuitest TESTS [--only FILTER] [--skip FILTER] [--junit FILE.xml]
  [--attachments DIR] [--xcui-app HELPER] APP` runs a UI test bundle that Xcode built, unmodified. Repeat `--xcui-app` to register
  more bundle identifiers. End one app before launching another. The tests run in this process, and the app in one of its own, which they start, end and drive with the
  commands of the control channel, over sockets that nobody else has. The [design](frameworks/System/XCTest/DESIGN.md) says why. What is missing fails
  the test that uses it, by name. `ios_app/UITests` is the fixture: `build.py --install --record DEVICE` builds it with Xcode, runs it on Apple's simulator and keeps what became of every
  test, and `tests/fixtures/UITestApp.py` asks for the same here, with the tests that have to fail.
- **Background tasks** (`Scene.backgroundTask`): the control command `background refresh|processing|urlsession NAME [SECONDS]`
  triggers matching SwiftUI scene background tasks (those of `BGTaskScheduler` have `background launch ID`) and `background result` reports `none|running|done|expired`. CheckUIRest covers it.
- **A reader's cursor** (`frameworks/UIKit/core/VoiceOver.m`): after `voiceover on`, the command `voiceover elements|next|previous|focus TEXT|focused`
  goes through the screen, and `activate`, `action NAME`, `increment`, `decrement`, `scroll DIRECTION`, `zoom in|out`, `escape` and `magic-tap` act on
  the element under the cursor, or else on what it is in, controllers too. Apps hear of it (`accessibilityElementDidBecomeFocused`,
  `elementFocusedNotification`, SwiftUI's `AccessibilityFocusState`) and move it by posting `screenChanged` or `layoutChanged`; when a controller comes
  or goes and takes the element away, it begins again. `voiceover drag SOURCE > PLACE` drags between the places that views name with `UIAccessibilityLocationDescriptor`. Nobody speaks. The order is the views' in the tree, a navigation bar first and the cells of a
  list by their place, then `accessibilitySortPriority`; a phone goes by where things lie, so views that stand elsewhere than in the tree come in
  another order here. CheckVoiceOver covers it.
- **Location** (`frameworks/System/CoreLocation`, `overlays/CoreLocation`): `location` moves the phone for `CLLocationManager`, `CLLocationUpdate`,
  `CLMonitor`, circular regions and `UNLocationNotificationTrigger`; regions tell only crossings, and only while the app runs. What an app in the
  background was not told it hears on return, or at once with a `CLBackgroundActivitySession` and the background mode. Reading updates asks
  for permission, and so do making a `CLMonitor` and a `CLServiceSession`. A stay near one place is a visit. `CLGeocoder` answers from the places of `map` (below). Not there: beacons, a compass, starting an app that is not running, and conditions
  of a `CLMonitor` that outlive the app. CheckLocation, CheckReader and CheckKitsRest cover it.
- **MapKit** (`frameworks/System/MapKit`): `MKMapView` has every overlay and renderer, annotations that cluster, collide, are dragged and have callouts, configurations, a camera
  that turns, zoom ranges and boundaries, selectable places, following the user, and the controls (compass, scale, zoom, tracking). It draws no map but a grid of coordinates. Searches, completions, requests for
  addresses, places and routes, `MKLookAroundSceneRequest` and `MKMapSnapshotter` work with what `--map` or the command `map` says, and end with the documented errors without. GeoJSON is read, and
  distances are formatted. Not there: a map tilted in perspective, traffic, street pictures and the Maps app. CheckMaps covers it.
- **Sensors** (`frameworks/System/CoreMotion`): a phone has none until `--motion` or the command `motion` says what they tell: `motion on|none`,
  `tilt ROLL PITCH YAW`, `shake X Y Z`, `steps N`, `altitude METRES`, `activity NAME`. Then `CMMotionManager`, the pedometer, the altimeter and the activity
  manager report it. `motion headphones on|off` is for `CMHeadphoneMotionManager` and `CMHeadphoneActivityManager`: the head is held as `tilt` says. What only a watch
  has (batches of values, falls, tremor, depth under water) is not available, as documented for a phone, and who asks anyway gets `CMErrorNotAvailable`. CheckKitsRest covers it, with kernels in Core Image's own language, processors and destinations, passes read from `.pkpass` files
  (a signature is not checked: a gap), and the accounts of a password manager.
- **SpriteKit** (`frameworks/System/SpriteKit`) draws with Core Graphics: sprites, shapes, labels, crops, tiles, emitters, actions, constraints, transitions between scenes,
  and bodies with contacts, joints, fields and rays. `SKShader` reads GLSL ES (`frameworks/CoreImage/ShaderText.c` is its preprocessor, `KernelLanguage.c` runs it) on
  the processor: at most 512×512 pixels of a picture are computed and drawn larger, and a shader that takes too many steps is given up with a gap. Also lights with
  normal maps and shadows, warps, `SKTransformNode`, `SK3DNode` and `SKRenderer`, and GLKit's mathematics (its effects and texture loader are with OpenGL ES). `SKAudioNode` plays through the scene's `audioEngine`, with obstacles and reverb.
  Archives keep actions, except for the code of an app. Not there: `.sks` files and compiled atlases. CheckSprites covers it.
- **SceneKit** (`frameworks/System/SceneKit`) draws on the processor (`Raster.c`): shapes, geometry from an app's own data, text, materials of all lighting models, images
  around the scene, light probes, lights with shadows and the profiles of `.ies` files, fog, morphs, skins, levels of detail, finer and displaced surfaces, particles, actions,
  animations, constraints, hit tests, films as contents, transitions and the camera controller; cameras with focus, motion blur and ambient occlusion (`Effects.c`). `Bodies.c`
  moves bodies with contacts, joints, fields and vehicles. `SCNProgram`, shader modifiers and `SCNTechnique` run functions in Metal's language; in GLSL they are a gap.
  It reads `.dae`, `.obj` with `.mtl`, `.usda`, `.usdc`, `.usdz` by the public specification (`Stage.c`: the layers, `SCNStage.m`: the scene, with curves, points, skins and blend shapes; not patches, volumes and MaterialX),
  and `.scn` files that it wrote itself; those of Xcode (no public description) and `.abc` end in the documented error. Core Image's filters of
  nodes, reflections of what is on the screen and all options for debugging (`SCNDebug.m`) are drawn. Not there, with a gap: drawing into OpenGL ES. CheckSceneKit covers it.
- **ModelIO** (`frameworks/System/ModelIO`) reads and writes `.obj` with `.mtl`, `.stl` and `.ply`, reads the `.usd` files that SceneKit reads, and makes meshes: boxes,
  ellipsoids, cylinders, capsules, cones, planes, icosahedra, finer surfaces. Meshes change their layout, get normals, tangents and unwrapped texture coordinates;
  light and ambient occlusion are baked into points and textures. Also transforms over time, skeletons, materials with their graphs, textures (pictures, checkers, skies, noise, normal maps),
  cameras and lights. `MTKMesh` and `MTKTextureLoader` take them to Metal, `<SceneKit/ModelIO.h>` to scenes and back (`MDLScene.m`). Not there: `MDLVoxelArray`, `MDLUtility`,
  light probes taken from a scene, `.abc`. CheckModelIO covers it.
- **GameplayKit** (`frameworks/System/GameplayKit`) has random sources and distributions, state machines, entities, ways through grids and round obstacles, rule systems,
  quad-, oct- and R-trees, noise and its maps, strategists, decision trees (their files are of our own form) and agents in the plane and in space, which move
  the nodes of SpriteKit and SceneKit, and nets over an area (`GKMeshGraph`, a grid of triangles clear of the obstacles). A seed gives the same
  numbers here each time; only those of the linear congruential source and the Mersenne twister follow published algorithms with known results. Not there:
  files of Xcode's scene editor. CheckGameplay covers it.
- **NaturalLanguage**, `NSLinguisticTagger`, Markdown in `NSAttributedString`, `NSURLSessionStreamTask` and the small classes of Foundation, Core Data and Contacts:
  language and words are found by script, short lists and rules, so tags are often plainer than a phone's; stems, moods and the system's word vectors are gaps. CheckFoundationRest covers them.

## Work on it

Start in the [ipasim project](../../README.md) to build the image. Run the source commands below from this directory.
Pass `--junit build/results.xml` to `tests/run.py` for a CI report with one timed case per package and failure details.
```bash
python3 build.py                      # host, frameworks, libc++, JavaScriptCore, Swift, apps; needs clang and lld 18, on any CPU; downloads 1.2 GB once
./run-dev.sh --shot build/x.png --exit-after-first-frame fixtures/DemoApp.ipa     # in the image's `dev` stage
./run-dev.sh --exec python3 tests/run.py -v Notes       # one app's check; no name: all of them
python3 swift/check_abi.py            # the names of Swift's libraries against the lists of Apple's
python3 tests/swift_sdk.py            # the headers as Swift sees them
python3 tests/symbols.py --fetch --only-missing Network  # compare Swift exports with the public documentation
python3 tests/conformances.py         # the protocols of our Swift types against those in Apple's documentation; --fetch gets the pages once
./run-dev.sh --exec python3 tests/foundation_suite.py    # swift-foundation's own tests, four minutes under emulation
./run-dev.sh --exec python3 tests/swift_suite.py stdlib/  # the Swift project's own tests; no name: all, ten minutes under emulation
./run-dev.sh --exec python3 tests/suites.py              # the two themselves: that a failure is one, also before an expected crash
python3 build.py cxx                  # one part, here libc++: downloads 155 MB once; $APKSIM_LLVM_TARBALL names a copy
python3 build.py javascriptcore       # downloads 1 MB once; $APKSIM_QUICKJS_TARBALL names a copy
python3 tests/host.py build && ./run-dev.sh --exec python3 tests/host.py run      # runtime, exceptions, GCD, C and C++ library
./run-dev.sh --exec python3 tests/control.py                                       # `restart` and open connections
python3 tests/plugins.py build && ./run-dev.sh --exec python3 tests/plugins.py run  # what PLUGINS.md promises
./run-dev.sh --exec python3 tests/monkey.py -s 60 --seed 7                             # random input: nothing may end or hang
python3 tests/loader.py 4000 && python3 tests/resources.py                        # damaged files
python3 tests/stage.py                # layers of OpenUSD, whole and damaged, with the sanitizers
./run-dev.sh --exec python3 tests/xcui_launch.py   # launch failures, companion app switching and data isolation
python3 tests/results.py              # the JUnit report of a run that ends while its tests go on
CHECK_PART=3 CHECK_ROUNDS=20000 CHECK_SEED=1 tests/sanitized.py ModelIO CheckModelIO   # in the dev image: an app's test with one of the part
                                      # libraries under the sanitizers; here damaged .obj, .mtl, .stl and .ply files
python3 tests/websocket.py            # web socket frames, whole and damaged; natively, with the sanitizers
python3 tests/video.py                # the plugin `video`: damaged films with the sanitizers, and arm64's decoders against this machine's
python3 tests/bonjour.py              # the services of runtime/bonjour.c, which one process rewrites while others look; the same
python3 swift/check_swiftui.py        # the names that apps import of SwiftUI; tests/layouts.py compares its layouts with Xcode's
SWIFT=build/swift/from/toolchain/usr tests/native/run.sh  # SwiftUI's kernel on Linux itself, without the runner
python3 tests/headers.py              # after `build.py frameworks`: every declared method is there, private ones say `_apx`,
                                      # and each header compiles alone
```
The symbol audit returns a nonzero status for new differences. The Network audit found 20 missing names among 583 documented
Swift symbols, including QUIC, Wi-Fi Aware and connection groups. This measures a wider API surface than the apps exercise.
All six Xcode builds of CheckNW pass. The separate SwiftUI import check resolved all 3,470 names used by the fixtures.

On x86_64 the host is cross-compiled and needs `APKSIM_ARM64_SYSROOT`, a copy of the `dev` stage's `/usr`. Everything runs
under emulation there, several times slower than on arm64: `APKSIM_TEST_SLOW=3` multiplies the tests' waits.

**What is slow, and what is done for nothing.** Two control commands say it. `counts` gives how often each kind of work was done since the start: SwiftUI's bodies,
sizes, places, turns and questions for a preference; commits, layouts and displays of layers; texts laid out, symbols, pictures and catalogs decoded,
blurs, frames. The same step twice, or a step that changes one word, and the difference tells what is repeated though nothing changed; it does not depend on
the machine, so a check can ask for it (`app.counts()` in `apptest.py`; the page "Calm" of `CheckUIDraw`, `tests/native/Counts.swift`).
`profile start [MS]` and `profile stop FILE` give where the main thread was, as folded stacks for a flame graph; a function of the app's is only `app` there.
Under emulation what works on every pixel with floating-point numbers is dearest.

To measure rendering during a 5,000-row scroll, run `python3 tests/bench_scroll.py` in the test image.
It compares a plain table with material and glass overlays. The `frametimes` window covers up to
256 draws. The reciprocal of mean rendering time estimates rendering capacity, not displayed frames
per second. Set `APKSIM_FRAME_TRACE` to a duration in milliseconds to log slow draws.
The renderer caches up to 32 MB of source and scaled images on the main thread. Changing surfaces
and pairs over 16 MB skip the cache.

A second `shot` of an unchanged screen reuses the last picture. With no stream, `settle` normally commits pending changes without painting.
If an engine keeps presenting frames after the graphics wait, the runner compares rendered pixels. This lets an editor with a blinking caret
settle between changes. If another presentation is always queued by the time the draw finishes, the runner requires
matching pixels at every probe for five quiet intervals and still waits for one-shot timers within the requested horizon.
`CheckEmbedder` exercises repeated IOSurface frames, and `CheckFlutter` covers typing in the actual engine.

The `test` stage of the Dockerfile holds the runner, the apps (those of `thirdparty/` too) and their checks; running it runs
`tests/all.py`: `tests/host.py`, `tests/control.py`, `tests/plugins.py`, `tests/results.py`, `tests/xcui_launch.py` and `tests/run.py`. Split large suites with `tests/all.py --shard 1/3`, then run the other two shares.

Run untrusted published IPAs only in separate, unprivileged offline containers. Mount the IPA, runner, libraries
and trusted plugins read-only. Give each run a new output directory and treat its logs and screenshots as untrusted.
A screenshot and a clean exit establish launch only.

`python3 build.py thirdparty` fetches well-known Objective-C libraries (AFNetworking, SDWebImage, Masonry, FMDB,
MBProgressHUD, CocoaLumberjack, Mantle, IQKeyboardManager, DZNEmptyDataSet, FDFullscreenPopGesture,
FDTemplateLayoutCell, MJRefresh, SVProgressHUD, SDCycleScrollView, HMSegmentedControl, Toast, FSCalendar, iCarousel,
PureLayout, SWRevealViewController, MMDrawerController, YYKit, TTTAttributedLabel, pop, Lottie 2.5.3, FLEX,
ReactiveObjC, KVOController, JSONModel, MJExtension, SSZipArchive, GCDWebServer, CocoaAsyncSocket,
WebViewJavascriptBridge) at fixed commits, compiles them unmodified and builds the apps of `thirdparty/apps/`:
`Use<Library>` uses one or several as an app does, `Test<Library>` runs the library's own XCTest tests with
`thirdparty/xctest/`, a small XCTest of ours. Its `check.py` says which tests fail here and why.

A new test app is a folder in `apps/`: sources, `Info.plist`, `Resources/`, `check.py` (tests/apptest.py describes what it
can do). For an app whose `main` returns by itself, `check.py` is only `EXITS = 0`. One that is about today or tomorrow says `TODAY = True`, and
does not start just before midnight. Storyboards, nibs and `Assets.car`
are written without Xcode by a `resources.py` in the app's folder, with `tests/tools/make_nib.py` and `make_car.py` (they
describe how; `apps/CheckStoryboard`, `apps/CheckAssets`). `build.py` says which other files change the build.
