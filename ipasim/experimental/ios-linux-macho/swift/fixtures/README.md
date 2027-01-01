# Test apps in Swift and SwiftUI

Xcode builds the device binaries. The Linux toolchain builds them too, for local checks, but for Notebook and CheckSwiftDataModel, whose `@Model`
is a macro that only Xcode has. From Xcode 16.4, 26.3 and 27.2 there are 104 packages: `tests/run.py` runs 100 of them and they
pass, and the 4 of LayoutProbe have no check there and are for `tests/layouts.py`. `.github/workflows/ios-swift-fixtures.yml` runs Xcode on a Mac
(started by hand, or by a push that changes this folder) and keeps the unsigned `.ipa` files as the artifact `swift-fixtures`. Put them into
`build/swift-fixtures/`, and `python3 tests/run.py Counter-ios15` runs one, without a name all of them. On a Mac:
`python3 build.py [NAME...] --targets 15.0 17.0`. An app is built once for each deployment target that it can have (CheckCharts, which needs a
newer one, for iOS 18; CheckMedia has not been built with Xcode yet), as the compiler
calls other functions of the system's libraries for each. Counter and Layouts are built in Debug too (`Counter-ios15-debug.ipa`): such a
build calls much that an optimized one has inside.

**Not tried with a fixture: the Debug layout of Xcode 16 and later.** Xcode by itself puts all code of a Debug build into `NAME.debug.dylib`, and starts it from
a small program that has a piece of Xcode inside. We may not pass that on, so the fixtures switch it off (`ENABLE_DEBUG_DYLIB = NO`). One
published app of that kind, Pachyderm, finds its library here and shows its first pages (`swift/SwiftUI/DESIGN.md`, section 8). On a Mac with Xcode,
`python3 build.py --debug-dylib Counter Layouts` builds them that way too (`Counter-ios15-debug-dylib.ipa`), for use on that machine only.

| App | From iOS | What it needs |
|---|---|---|
| HelloSwift | 15 | UIKit from Swift: one class, a button, string interpolation |
| SwiftCheck | 15 | the core library, concurrency, Foundation's Swift side and bridging: some 160 assertions in 16 groups, no SwiftUI |
| HelloUI | 15 | the least of SwiftUI: `App`, `WindowGroup`, `Text` |
| Counter | 15 | `@State`, stacks, buttons, `Stepper`, a view that comes and goes |
| Feed | 15 | UIKit: scenes, a table with a diffable data source, search, alerts, `URLSession`, `Codable`, user defaults |
| Classic | 15 | `ObservableObject`, `@Published`, Combine, `NavigationView`, `Form`, sheet, alert, `LazyVGrid`, `@AppStorage`, `@FocusState` |
| Quotes | 15 | an actor, a task group, `AsyncStream`, `@MainActor`, `.task`, `.searchable`, Combine's `debounce` |
| CheckLedger | 15 | Programmatic Core Data model, background writer, typed fetch, Combine, deletion and disk relaunch |
| CheckSwiftDataModel | 17 | Xcode-generated `@Model`, inverse relationship, predicate, sorting, cascade deletion and disk relaunch |
| CheckCryptoKit | 15 | Digest, HMAC, HKDF, authenticated encryption and signing vectors |
| CheckNW | 15 | Path monitor, a two-way TCP loopback exchange, protocol definitions and metadata |
| CheckCompressionSwift | 15 | ZLIB, LZ4, LZMA and Brotli filters with small buffers |
| CheckDeviceAudio | 15 | PCM conversion, buffer layout, graph connections, haptic and payment availability |
| CheckStore | 15 | Price and verification key paths, discount copying, empty products, entitlements and subscription status, unsupported sync |
| CheckActivities | 17 | Intent parameters, timeline values and unavailable system services |
| CheckIntents | 18 | App Intents that ask for their values, confirm, answer, fail and open one another, and controls: all by the runner's `intent` and `control` commands |
| CheckSignposts | 15 | Log IDs, interval coding, disabled recording and closure execution |
| CheckWidgets | 17 | Widget, Live Activity and Dynamic Island configurations, controls from iOS 18 |
| CheckUIBridges | 17 | The modules between SwiftUI and AppIntents, AVKit, MapKit, PhotosUI, QuickLook, StoreKit and AuthenticationServices |
| CheckReader | 18 | Values that go in registers where Apple's types are `@frozen`: the reader's cursor, labelled pairs, zoom, shapes' roles, a mesh; `CLLocationUpdate`, `CLMonitor`, a background session |
| CheckPDFKit | 16 | PDFKit: documents, text, searches, annotations, forms and writing, the numbers of its enumerations, and `PDFView` by touches |
| CheckTabs | 18.4 | The tabs of an iPad with UIKit and SwiftUI: the bar at the top, the sidebar, groups and sections, what the user arranges, the numbers of the enumerations |
| CheckMedia | 17 | AVFoundation: `load(.duration, .tracks)`, `status(of:)`, metadata, pictures, seeks with `await`, the order of a player's changes; `VideoPlayer` with its controls |
| CheckShaders | 15 | Metal: 23 small shaders, compute and drawing, each compared with the same sums in Swift; an argument buffer, function constants |
| CheckEffects | 17 | `colorEffect`, `distortionEffect`, `layerEffect` and a shader as a style, each on a view |
| CheckShaderArguments | 17 | Every kind of argument that SwiftUI gives to a shader, shaders in a visual effect and in text, `Shader.compile` |
| ShaderMaths, ShaderTextures, ShaderSamplers, ShaderBorders, ShaderStages | 15 | Shaders that each use one function, method, property or attribute of the language, to see what Xcode makes of it; five apps, as one mistake takes a whole library |
| ShaderOld, ShaderOld21, ShaderOld11 | 15 | One text in older versions of the language, 1.2, 2.1, and 1.2 for iOS 11 to 14, as engines have them (Flutter's is the one for iOS 11): `METAL_FLAGS` and `METAL_SYSTEMS` in `build.py`. The form of some calls depends on the system, not on the language |
| MetalNumbers | 15 | The numbers of Metal's enumerations and the sizes of its structures against those of our headers |
| CheckCharts | 18 | Swift Charts: 43 pages with all marks, axes, scales, selection, scrolling, gestures, plots of functions |
| Ledger | 15 | Core Data: `NSManagedObject`, a background context, `@FetchRequest` |
| Todo | 17 | `@Observable`, `@Bindable`, `NavigationStack` with a path, form controls, `Grid`, swipe actions, error alerts |
| Layouts | 17 | `Layout`, `PreferenceKey`, `ViewModifier`, `Shape`, styles, `Canvas`, gestures, animations, `AsyncImage`, UIKit views |
| Notebook | 17 | SwiftData: `@Model`, `@Query`, `#Predicate`, a relationship |
| CheckFlutter | 15 | Flutter 3.50.4: text, buttons, a text field, a slider, a dialog, an animation, a picture, Hebrew, a second page with 200 rows. `CheckFlutter/build.py` builds it on a Mac, in a job of its own (artifact `swift-fixtures-flutter`) |
| LayoutProbe | 15 | nothing on the screen but "done": it prints what is said below |

**LayoutProbe** finds out how large the value types of SwiftUI, Combine, Foundation, UIKit and Swift Charts (not built by Xcode yet) are to an app, and where their fields
are. An app is compiled with that knowledge (`@frozen` types), so our libraries need the same. It is our own code, it runs on our
runner, and it prints `MemoryLayout` of a type, the bytes of values that it makes itself with telling numbers (`padding(.leading, 11)`),
and which words of a value are references. Each line about a frozen type comes from the compiler and does not depend on the library that
is there at run time: run it with two different ones, and what differs is not frozen. Output: standard output and `Documents/layouts.txt`.
Names that an Xcode does not know are taken out by `build.py`, a line at a time; it says which. A step at which the app ends is left
out at the next start, so it is started until the last line is `done`: `../../tests/layouts.py run IPA OUT` does that and leaves out what
our libraries do not have (`DocumentGroup` and others: a line `skipped` says which), and `../../tests/layouts.py diff XCODE OURS` compares the one from Xcode with the one built here.

**CheckShaders, CheckEffects, CheckShaderArguments and the eight Shader... apps** are also where we learn what Xcode makes of a shader: their `default.metallib` is made from our text alone, which
stands beside it. Nothing else may be read to find out how such a file is laid out (`../../frameworks/System/Metal/DESIGN.md`).

`check.py` drives an app as those of `apps/` do; `server.py` is the small server that the network apps are pointed at with a link.
SwiftCheck's `Checks.swift` needs no UIKit and compiles with swift.org's compiler on Linux too, which shows whether a check is right.

`../demand.py` lists what apps import from the system's libraries, for these and for any other `.ipa`; `../../tests/demand.py`
checks it.
