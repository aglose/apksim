# SwiftUI for the Linux runner

One Swift module `SwiftUI`, written here from public documentation, compiled on Linux into one Mach-O library, to which apps built by
Xcode bind by symbol name. Inside is a tree of nodes that is kept and brought up to date, drawn and controlled by the runner's own UIKit.

This is the design that the folders beside it are built from; read it before changing them. `Core/Node.swift`, `Core/Host.swift` and
`Core/View.swift` are the kernel, `Core/Seams.swift` is where the parts meet. Section 8 says how far it is, section 9 what will not work.

## 1. What was decided

| Question | Decision | Why |
|---|---|---|
| Engine | a retained tree of nodes; no dependency graph, no display list | nothing forces a graph if we never call `_makeView`. The speed comes from skipping equal values and keeping sizes: of 1000 rows with one changed, 2 texts are measured |
| Drawing and controls | every leaf is a `UIView` | `nodes`, `tap-text`, touches, keyboard and screenshots work as they are, and bugs are fixed once |
| Entry into an app's view | our own requirement `_apxNode` with a default | 3.2 |
| `@Environment` | written into the property's memory before `body`, on a copy of the view | the getter is inlined into apps |
| Equality, order of updates | field by field, never whole values; outermost first | bytes between fields are garbage |
| Descriptors we lack | bound to NULL | the runtime skips NULL and aborts on anything else |
| Names for Debug builds | everything `@inlinable` is exported too | `-Onone` calls it |
| Tests without UIKit | the kernel builds and runs natively | seconds instead of emulation |
| Library | one module, one library; `SwiftUICore` is another path to it | no app names it |
| Surface | generated once from the names that apps want (`../surface.py`), then replaced by hand | |
| Frozen layouts | only from our own probe app, by what it prints | reads no binary (3.4, which names the one exception: a fixture of ours) |

**The trap that shaped it.** An app compiled against a module in which our requirement is visible works, and the same app from Xcode dies at
its first `UIViewRepresentable`: the runtime can only fill in the default of `extension View`, never a more special one of
`extension UIViewRepresentable`. The rules that repair it are 3.2.2, 3.2.3 and 3.2.5.

## 2. Clean room: what may be used

Allowed: public documentation; the names and imports in apps' binaries; the open Swift project; experiments with code that we wrote.

Not: metadata tables or instructions of other people's apps, interface files of Apple's, other projects that imitate SwiftUI. Do not write a
layout "from memory" either: a memory of an interface file is that file.

## 3. ABI rules for every builder

### 3.1 Names
1. Every name in `../swiftui-names.txt` is to be exported, and everything public that the documentation shows as a modifier or initializer, also when it is
   absent from the list: the list comes from release builds. `padding`, `environment` and `Environment.wrappedValue` appear only in Debug builds.
2. Write signatures as the demangled name has them: `@MainActor(unsafe)`, `@Sendable`, `__owned`, `@autoclosure`, argument labels, defaults and generic order all change the name.
3. An opaque result is a function and a descriptor `...QOMQ`. The type behind it is ours to choose, unless rule 3.3.1 applies.
4. Members of a type stand in the module `SwiftUI` itself. Types of others are named by their real module: `CGFloat` is `12CoreGraphics7CGFloatV`.
5. Everything public of ours is called `_Apx...` / `_apx...`. A plain name such as `Context` or `Node` hides the app's own.

### 3.2 Protocols, and the trap in them
1. An app's conformance is a list (requirement descriptor, function). Order and number in our protocol are free. A requirement the app does not list gets **the default in
   the extension of that very protocol**. A default in a constrained extension, or in the extension of a refining protocol, is **never** chosen for an app's type.
2. So: each requirement of ours has one default, unconditional, in the base extension, and it works from what the app wrote: `body`, `makeBody`, `resolve(in:)`, `path(in:)`.
3. If `Body` is `Never`, the default asks `_apxFamilies`, a list of casts (`UIViewRepresentable`, `UIViewControllerRepresentable`, ...), once for each type. The names say which
   families there are: `UIViewRepresentable.body` returns `Never`, while `Shape.body` returns `_ShapeView<Self, ForegroundStyle>`, so shapes come in as ordinary views.
4. Our own types (`Text`, `VStack`, `_PaddingLayout`) implement `_apxNode` directly.
5. Requirements of ours stand behind `#if !APX_CLIENT`. `build.py` makes two module files from the same sources: the library's own, and `client/` without our
   requirements. **Test apps are compiled against `client/`, always.** `../build.py` offers no other way, and fails if an app object imports `_apxNode`, `_apxAttach`, `_apxFill`, `_apxPart` or `_apxGesture`.
6. Apple's hidden requirements (`_makeView`, `_makeViewList`, `_viewListCount`, `_makeProperty`, `_makeToolbar`, ...) exist with the same signature and trap or
   answer nil. `_GraphValue`, `_ViewInputs` and the like are public, not frozen, empty.

### 3.3 Fixed or free layout
1. A type is `@frozen`, and part of the interface with all its fields, when an app builds it itself: 41 non-generic types whose metadata is imported directly (`...VN`:
   `_PaddingLayout`, `_FrameLayout`, `_FlexFrameLayout`, `_OffsetEffect`, `_OpacityEffect`, `EdgeInsets`, `Color`, `Text`, `Image`, `Path`, `AnyView`, `AnyShapeStyle`, `Spacer`, `Transaction` ...). For the non-generic ones with
   an accessor (`...VMa`, 225 names) the layout is free. No type is in both lists. One exception: a frozen type with a field of another library's resilient type (`_TaskModifier`, `TaskPriority`) has an accessor too. An enum with `...WC` names (50 of them) is resilient: its case order is free.
2. A generic type (`State`, `Binding`, `ModifiedContent`, `VStack`, `_ConditionalContent`) gives no answer by name. The probe does (3.4). Until then treat those with inlined use as frozen.
3. **References in a frozen type are to native Swift classes, never to Objective-C objects.** The app copies the value with `swift_retain`. `Color` holds a Swift box that holds the `UIColor`.
4. Until the probe agrees, the fields are a guess: those of the public initializer, in its order. Mark each with `// LAYOUT: guess`, which `../check_swiftui.py` counts, and with
   `// LAYOUT: probed` once LayoutProbe from Xcode and from here print the same for it, and the one from Xcode has the size as a constant.
   With `// LAYOUT: apps ask the library for it` that one reads the size from the type's metadata: any layout is right then.
5. `@frozen` on the types inside too: a frozen struct with a field of an `@usableFromInline` type that is not frozen is passed by reference, and an app from
   Xcode passes it in registers. Only an Xcode-built app shows that.
6. A wrong layout can show wrong numbers with exit status 0. Never explain a strange value by the engine before the probe agrees on that type.

### 3.4 LayoutProbe: how layouts become known
A fixture of ours, `../fixtures/LayoutProbe`, built by the Xcode workflow and run on **our** runner. It prints, and the output is all we use:
- size, stride and alignment of each frozen type. For a frozen type these are constants of Xcode's compiler, whatever library is there at run time;
- the bytes of values made by inlined initializers with telling numbers: `padding(.leading, 11)`, `frame(minWidth: 13)`;
- which words the app retains when it copies a value: one word points to an object of ours, the rest are 0, copy, and compare its retain count.

**How to use it.** `build.py LayoutProbe` builds the same source here against `client/`; `tests/layouts.py run` runs each with the same library and `diff` compares them. What is resilient they both ask the library for, so
**every line that differs is a wrong layout or a wrong initializer of ours.** Bytes between fields are garbage and differ between runs: compare numbers and pointers, not those.
**What the probe does not see:** a frozen type that has a field of a type that is not (`AccessibilityFocusState` has an `AccessibilityTechnologies?`). The app asks the library for its size and for the places of
its fields, but copies them one by one, and has the wrong ones if ours are others. CheckReader, built by Xcode, showed it: a state that heard of nothing. The four fields come from the code of that app of ours,
read once for this; what it prints with them agrees with all three Xcodes.
A word that Xcode's probe prints as a value and never retains is not a reference, whatever the public initializer takes: that is how an alignment, which is made
from a type and its conformance, turned out to be one word.
**Which types are frozen at all** the diff cannot say, since a type that Xcode asks the library for is always ours. Two ways did: build SwiftUI once with three more fields in every `@frozen` type and run
Xcode's probe on it, where a line that changes is not fixed in Xcode; and look in our own probe at a call that makes the value: one that is handed the place to put it (`x8`) has a type without a fixed layout.
`AsyncImage` and `AccessibilityFocusState` were frozen here by mistake, and crashed. A third way, for all that is documented: the declaration on the page
says `@frozen`, and `../../tests/conformances.py` compares that (three enums and `AccessibilityFocusState.Binding` were free here, which would have crashed
the first app from Xcode that passed one). A frozen type with a field that is not, as `RoundedRectangle` with its style, goes by address all the same.
Limits: the retain test sees only the enum case whose tag is 0; other cases need values from inlined code.  `Path` was found by giving a path of the library each tag in turn.

### 3.5 Loader (`runtime/macho.c`)
1. A missing name of an app that ends in `Tq`, `Tl`, `Tn`, `Tb`, `Mn` or `MV` is bound to NULL and logged as a gap: NULL runs, a stub address ends in "contains out-of-bounds
   requirement descriptor". The runtime's source says the same (`Metadata.cpp`, `initializeResilientWitnessTable`). When a type's name leads to a missing descriptor the runtime ends and names
   whatever symbol is near; the loader remembers for which name each such pointer is 0 (`apx_absent_at`), and the report says that name.
2. `SwiftUI.framework/SwiftUI` and `SwiftUICore.framework/SwiftUICore` are one file, `build/swift/lib/SwiftUI.dylib`, loaded only for images that link either. Objective-C apps
   must not load it: check their start time before and after.
3. Other missing data (`N`, `Mc`, `QOMQ`) is an address that cannot be read: the app starts, and ends by the name when it uses it.

### 3.6 Compiler
`command` in `build.py`: `-enable-library-evolution`, `-O -wmo`, target `arm64-apple-ios15.0`, `-no-serialize-debugging-options` so that no path of the machine gets into the module. In the module that defines `CGFloat`, write
`a.native.isLess(than: b.native)`: `<` and `==` call themselves for ever. `objc_sync_enter` must take a nonnull object, or the optimizer stops on any module that imports UIKit.

## 4. The kernel (`Core/`)

**`_ApxNode`** a place in the tree. Class and position are the identity. It has `children`, `context`, `slots` (state by slot) and lives until `end()`.
**`_ApxContext`** goes down by value: environment, host, transaction. **`_ApxHost`** one tree in one `UIView`, with the queue. **`_ApxLocation`** what a body reads and can write.

`static func _apxNode(_ v: Self, _ old: _ApxNode?, _ cx: _ApxContext) -> _ApxNode` makes a node, or brings `old` to a new value and returns it. Nothing else enters a view.

| To write | Take | Must |
|---|---|---|
| a view with a body | nothing: `_ApxBodyNode` is the default | |
| structure (tuple, branch, `Group`, `ForEach`) | `_ApxListNode.set(children)` | keep nodes by position or id |
| a container | `_ApxLayoutNode.make(layout, content, old, cx)` | be a public `Layout` |
| a modifier that sizes or moves | `_ApxLayoutWrapper.make` | |
| a modifier with a view, trait or gesture | subclass `_ApxWrapper`, `_ApxEachNode.make(new:tune:)` | not touch `children` |
| a modifier of the environment | `_ApxEnvironmentNode.make` | never change the context any other way |
| a leaf | subclass `_ApxLeaf<UIThing>` | override `measure`; call `sizeChanged()` when it can answer differently |
| a dynamic property | `_apxAttach(owner, slot)` | keep what lives on in `owner.slots[slot]` |

Rules inside it, each with the reason found on the way:
1. **The value stays as the parent gave it; properties are attached to a copy.** After `@Environment` is attached it holds a value and has lost its key, so the next change would be missed.
2. **A node is skipped when its value is the same and its environment is the same object.** Hence the environment node: it hands down the same object while nothing changed. Correctness does not depend on skipping.
3. **`_apxSame` is never wrongly true.** Field by field: closures by their bits, objects by identity (but strings, dates, fonts and the like of the kit), `==` only for types of Swift, Foundation and ours that hold nothing
   of the app's. Optionals, arrays, sets and dictionaries go element by element. An app's own `==` is not asked, as it often compares only an `id`: the documentation gives it a say in `equatable()`, `EquatableView`, `onChange` and
   `onPreferenceChange`, and nowhere else. A write to `@State` is stored in any case; what is the same only makes no view run.
4. **Sizes are kept by proposal, a place is skipped when the rectangle is the same.** `sizeChanged()` and `viewsChanged()` go up and are the only invalidation.
5. **A modifier of several views is one of each** (`Group { a; b }.padding()`): a wrapper around each element. Changes go up through `above`, that is through the wrapper if there is one.
6. **Views are given to the nearest view above** (`drawn`, `collect`), only where they changed.
7. **Another environment is not another look.** A value that changes far above reaches all nodes below that carry the environment, and most do not look at it. So what a node writes to its
   view, its wrapper or its layout is compared with what is there: a text with the same runs, a gradient with the same colors at the same path (`_ApxFill.looks(like:)`), a frame of the same size
   are left alone, neither measured nor drawn again. Mizu painted four glows as large as the screen again when a button was tapped, ten seconds under emulation.
8. **A node remembers which preferences nothing below it writes** (`_ApxNode.without`), until something new comes below it. Pages read their title and toolbar after every update, over the
   whole tree. An override of `preference` whose answer can come without a new node (another page, a view without a place yet) gives it through `orLater`, and nobody above remembers it.

**One turn:** bodies, outermost first → layout → views (what the transaction animates starts from what is on the screen) → actions in order (`onDisappear`, `onAppear`, `onChange`, preferences, `task`, presentations). What they write is another round,
at most 10, then a gap line and the next turn.

**When a turn runs.** A change calls `enqueue`; from another thread it goes to the main one. The runner calls `ApxCABeforeCommit` ahead of each commit of the layers
(`QuartzCore/CACommit.m`), so that what a tap changed is in the frame that follows it, and wakes the run loop when nothing else does. `settle` waits while a turn is waited for.
Counted as such are actions and animations with an end; an animation that repeats for ever is not.

**What keeps an object or a value.** `State`, `LazyState`, `StateObject` and `ObservedObject` have a box in `owner.slots[slot]`, made when they are first attached. A `StateObject` in an app is
an enum whose first case is the closure that makes the object. When it is attached it gets another closure, which returns the object of the box; so no other case is ever needed.
A subscription to `objectWillChange` belongs to the box, and ends with the node.

**What comes late.** A call of the kit, a timer, a task or the app's own code can take away the node that it was for, and the screen with its host.
- `context.host` is not counted: only a node with `isAlive` may ask for it. `after`, `invalidate`, `sizeChanged`, `viewsChanged` and `place` of a node look first; after a call of the app's code look again.
- What UIKit, a watcher or a timer keeps has its node `weak`. `unowned` is for the closures of the node's own parts and of its animations, which are not called once it ended.
- Nothing is lent (`inout`, a mutating method, a loop over something that is stored) while code of the app runs: it gets a copy, and what changed meanwhile is asked for afterwards.
- A node that is not laid out keeps nothing that ended: rows out of sight clear up after the layout (`tidy`), a layout whose cache is of views says so (`_ApxCachesViews`).

`tests/native/Lifetimes.swift` has a test for each, and one that makes, moves and drops all kinds of views at random (`SEED=7 STEPS=5000 App-O "coming and going"`).

**`@Observable`** (`_ApxRun` in `Core/Reflection.swift`): each time that code of the app runs for a node - a body, the closures of a `ForEach`, a button's label or style, the rows
that a container asks for later, `update()` of an app's own property - it runs in a watch, and the watch before it ends. A watch belongs to one node; a change from another thread is only
noted there. What draws or places is watched too: a `Canvas`, the path of a `Shape`, a `GeometryEffect`, `visualEffect`, `alignmentGuide`. Not watched: `transformEnvironment` closures, the methods of an app's own
`Layout`, and what draws an `Image(size:)`.

**The environment that Xcode writes.** `.lineLimit(1)`, `.tint(.red)` and the like are inlined into the app as `environment(\.lineLimit, 1)`, so a key is as much of the interface as the
modifier, and has to be read by what it is about (`Draw/TextEnvironment.swift`). A key that nothing reads yet says so when something else than the default is written (`_apxUnread`).
What the system decides (color scheme, size classes, scale, type size) comes from the hosting view's traits (`Bridge/Traits.swift`). A page, a tab or a sheet
is a hosting view with traits of its own: it takes from them only what the app has not set around it, which is told by the value of the traits outside.

From right to left (`Core/Direction.swift`): a layout mirrors its views, a shape its path, and a `UnitPoint` of the app goes through `EnvironmentValues.seen`
before anything is drawn or scrolled by it, once. A view of the kit fills from its own side: where the app gives a part of the screen another direction than
the rest, each view below is told (`ApxViewSetDirection`) when it is placed. A stack, tabs and a split view tell the view of their controller, and a page the view that it
is, so that bars, sheets and the swipe back begin on that side too. Another direction makes every place below stale, also those that wrappers inside of
the modifier keep (`directionChanged`). No public word says whether a gesture's place and translation,
the frames of a `GeometryProxy`, the turn of a `rotationEffect` and the offset of a shadow are mirrored; they are as on the screen. What an app puts at such a
point has to be there, so `offset`, `position` and the `offset` of a `VisualEffect` are not mirrored either, and a `GeometryReader` has its content at the
upper left, where its coordinates begin (`_ApxAsSeen`). In that content the layouts are mirrored as anywhere.

**`Core/Seams.swift`:** `_ApxFill` (Draw), `_ApxAction` (Controls; read by alerts, menus, bars, swipes), `_ApxRowSource`, `_ApxScroller` (Lists),
`_apxPart` for scenes, toolbars, commands and tabs. Those that nothing uses yet will change when something does.

## 5. What each part becomes

Public behaviour comes from the documentation. Where it says nothing (default spacing, order of `onAppear` among siblings), choose the simple thing and write `// UNDOCUMENTED:` beside it.

- **App, scenes:** `App.main()` makes the app, attaches its properties, finds the first `WindowGroup`, calls `UIApplicationMain` with our delegate, which forwards to the `UIApplicationDelegateAdaptor`'s. That one, and the app's scene delegate, are in the environment when they are observable. The scene's callbacks give `scenePhase`, `onOpenURL`, user activities. `Settings`, `Commands`, widgets: bind, do nothing.
- **Stacks:** by priority, then least flexible first (answers to 0 and infinity), each an equal share of the rest. Spacing 8 until measured. `position`, `offset`, grids, `ViewThatFits`, `safeAreaInset`, `GeometryReader` are layouts. Right to left mirrors in `arrange`.
- **Text:** a list of runs that resolves with the environment into an `NSAttributedString` in a `UILabel`. Keys (`%@`, `%lld`) through `NSBundle`, plurals from `.stringsdict`. **Symbols:** none of Apple's; the runner's 418 drawings, else a box with a letter and a gap.
- **Layout:** `below` of a node is its children and the wrappers it made for their elements; what goes through a whole tree (appearance, preferences) goes over it. A node that sets `absorbs`
  while it is arranged may make content then, and nothing around it is measured again for that (`GeometryReader`). `frameInWindow` is where a node is, also in a scroll view and in a row's own
  tree. A scroll view conforms to `_ApxScroller` and calls `scrollMoved()`, for `containerRelativeFrame`, `onGeometryChange` and what else asked for a place outside. A node that takes from
  the safe area is a `_ApxSafeAreaSource`. Stacks and grids give on the guides that views in them set (`_ApxMergesGuides`); an app's own layout does not.
- **Keyboard:** the content of a page gets the room above it (`Host.withoutKeyboard`), at once and not along with the keyboard's own movement, and the scroll view around the field in use brings that into sight.
- **Drawing:** a shape is a `CAShapeLayer`, or painted by a view in it where its style is more than one color (`Paint.swift`); clips are corner radii or masks, `Canvas` a `drawRect:`; a linear gradient, and one of circles around one point, is filled
  by `draw_ramp_here` in `CGContext.m`; opacity, transforms and shadows one view
  with that property (`Effects.swift`). Blur, color effects, blend modes and what a material does with what is behind are `filters`, `compositingFilter` and `backgroundFilters` of a layer, in a form of our own that the
  renderer knows ("Effects" in `frameworks/QuartzCore/CARenderer.m`). Glass is a material with an edge. `visualEffect` and `scrollTransition` ask for the
  place of their view after each layout and scroll (`PlacedEffect.swift`).
- **Lists:** `ScrollView` is a `UIScrollView`. `List` and `Form` are one too (`_ApxListViewNode`), with rows of ours in the same tree and no table view: `_ApxListRows` puts a `_ApxCellNode` around each row and a
  `_ApxListEdge` around headers and footers. Like the lazy stacks (`RowWindow.swift`) it makes rows on first sight, around what is visible, and keeps them by id.
- **Navigation:** `UINavigationController`, `UITabBarController`, `UISplitViewController`; each page a hosting controller with a tree of its own, which the container's node names in `trees` and gives its environment at every update. What a page says of its bars, title and sheet goes up as preferences, which its controller reads after each update. Going back by hand shortens the path binding. Sheets, covers, popovers with detents are presentations; alerts, dialogs and menus are built from `_ApxAction`s.
- **Controls:** `Button` is a `UIControl` around the label's views; the rest are UIKit's. The control is written after an update, the binding by the control's event, never both at once. A style is a value in the environment that gets the parts of the control (`Controls/Styling.swift`). Menus and pickers read their choices from nodes that are never shown.
- **Motion:** one animator for all (`Motion/Animator.swift`), ticked by a display link ahead of each frame; `UIView.animate` is not used, since only we know `CustomAnimation`, merging springs and completions. A node calls
  `animate(key, to:, from:, apply:)` for a value of its own; frames, `Animatable` modifiers, layouts and views do so in Core. A run holds the new value and what of each change is still missing, so overlapping changes add up without a jump.
  A layout decides on the goal at once (`goal`), what moves is the frame shown (`framed(_:)`). A node that is taken out stays with its parent as a ghost until its transition is over. `settle` waits for all but endless ones.
  Gestures are machines fed with fingers (`Motion/Gestures.swift`), which know nothing of the kit; one recognizer for each modifier runs one and leaves the choice between several to the kit, with scroll views and controls (`Motion/Recognizer.swift`).
  A tentative word (a long press that is not over yet, `onPressingChanged`) is said at once, the others when the kit lets the recognizer begin. Accessibility goes to a view around the content (`Motion/Accessibility.swift`). Drag and drop is ours, within the app only.
- **Hosting:** `UIHostingController` is a generic class that apps subclass. A representable is a leaf whose view the app makes; it is measured again when that view calls `invalidateIntrinsicContentSize` (`ApxViewTellSize`); the coordinator lives in the node; `dismantleUIView` runs in `end()`.
- **Combine** is its own module from the documentation. **Observation** is the open one, built already.

## 6. The surface and its check

- `../surface.py` writes what is not implemented: `Surface/<Area>.swift`. A stand-in modifier calls `_apxGap("View.accessibilityRotor")` and returns `self`; a view is empty; a getter gives
  the documented default. By hand from the documentation are the constraints and frozen or free of the types (`Surface/Types.swift`) and the protocols (`Surface/Protocols.swift`).
  What is implemented **moves** out of `Surface/`; nobody leaves a copy.
- `../check_swiftui.py`, in every build, fails when a wanted name is not exported (`../swiftui-missing.txt` may only shrink), a type is frozen against 3.3.1, or a frozen type holds an
  Objective-C class. `check_app` in `build.py` fails for an app that imports a requirement of ours.
- When a fixture exists from both, its imports built here and by Xcode are compared: each difference is a wrong annotation of ours.
- `../swiftui-names.txt` has what published apps import and what our fixtures built by Xcode do. LayoutProbe names all that it can, so a signature that is not Apple's shows there before an app
  needs it. A name may only be in `../swiftui-missing.txt` when its type is not here at all.

## 7. Eight areas

A change to `Core/` or `Surface/Types`, `Surface/Protocols` concerns all of them. One file per family of types.

| | Owns | Files | First |
|---|---|---|---|
| 1 | kernel, state, environment, preferences, structure, `ForEach`, app, scenes, hosting, representables | `Core/`, `App/`, `Bridge/`, `Surface/Types.swift`, `Surface/Protocols.swift`, `tests/native/` | milestone 0 |
| 2 | stacks, frame, padding, alignment, grids, safe area, geometry, `ViewThatFits`, `AnyLayout` | `Layout/`, `Surface/Layout.swift` | stacks, natively, against positions worked out by hand |
| 3 | text, keys, fonts, images, colours, styles, shapes, paths, gradients, effects, `Canvas` | `Draw/`, `Surface/Draw.swift` | `Text`, `Color`, `Image` |
| 4 | buttons, toggles, pickers, fields, menus, progress, their styles, focus | `Controls/`, `Surface/Controls.swift` | `Button`, `TextField`, `_ApxAction` |
| 5 | scroll views, `List`, `Form`, `Section`, lazy containers, swipe, refresh, search | `Lists/`, `Surface/Lists.swift` | `List` of a `ForEach` |
| 6 | navigation, tabs, split view, toolbars, sheets, alerts, popovers, file and photo pickers | `Navigation/`, `Surface/Navigation.swift` | `NavigationStack`, `sheet` |
| 7 | animation, transitions, gestures, accessibility, timeline, haptics, drag and drop | `Motion/`, `Surface/Motion.swift` | the animator, natively |
| 8 | the tools and LayoutProbe; `AppStorage`, `SceneStorage`, `FetchRequest`; the small `_X_SwiftUI` modules | `Data/`, `Surface/Data.swift`, `../surface.py`, `../check_swiftui.py`, `../../tests/layouts.py`, `../fixtures/LayoutProbe/` | LayoutProbe |

Each area also has `apps/CheckUI<Area>/` with its `check.py`. On a small machine `python3 swift/SwiftUI/build.py check` type-checks while writing, and `tests/native/run.sh` runs the
kernel without the runner.

## 8. How far it is

| | Contains | Test |
|---|---|---|
| **0, done** | the kernel, the surface, `client/`, the checks, the loader's rules, two paths | `tests/native/run.sh`; `swift/check_swiftui.py`; `tests/run.py CheckUICore CheckUICoreDebug HelloUI Counter` |
| **1, done** | apps **from Xcode** 16.4, 26.3 and 27.2, for iOS 15 and 17, Release and Debug. LayoutProbe from 16.4 and 26.3 finds no type with another layout; what is still marked `LAYOUT: guess` no line of it settles (`FillShapeView`, `_AnimationView`, a few styles) | `tests/layouts.py run`, `diff`; `tests/run.py` with the packages in `build/swift-fixtures` |
| **2, done** | lists, forms, `NavigationView`, sheet, alert, lazy grid, `AppStorage`, focus, search | `Classic`, `Quotes`; `CheckUILists`, `CheckUINavigation`, `CheckUIControls`, `CheckUIText` |
| **3, done** | layouts, shapes, styles, gestures, animation, transitions, `Canvas`, pictures, UIKit views | `Layouts`; `CheckUILayout`, `CheckUIDraw`, `CheckUIMotion` |
| **4, done** | `NavigationStack` with a path, tabs, swipe actions, pickers, `Grid`, `Gauge`; Core Data and SwiftData in views | `Todo`, `Ledger`, `Notebook`; `CheckUIData`, `CheckUIBridges`, `CheckUIMore`, `CheckUINew`, `CheckUIBetween`, `CheckUIDirection` |
| **six apps** | written from the documentation, without a look at this library, each several screens: mail, shop, habits on Core Data, chat, music, places in three languages. What they showed to be wrong has a page each in `CheckUIApps` | `Courier`, `Storefront`, `Streaks`, `Parlor`, `Turntable`, `Wayfarer`; `CheckUIApps` |
| **5, begun** | apps of others: start, first screens by `nodes`, `gaps` empty on the way | below |

All 3,470 imports in `../swiftui-names.txt` resolve, including the table protocols and `PaletteSelectionEffect`. The palette uses a segmented picker on the phone.
LayoutProbe finds no size or alignment differences for the types compared across the six Xcode packages. Seven to nine expressions per package
still have differently sized results, including `Group` and `tag`. Some steps are skipped when a type is unavailable.

What iOS 18 and 26 added is here as far as the documentation tells it (`tests/native/Recent.swift`, `CheckUINew`):

- `CheckUIDraw` exercises `GraphicsContext.Filter.alphaMultiply` and `alphaThreshold`. `CheckUINew` covers
  tick alignment with the slider thumb, current labels and neutral fill. A slider waits for its window
  to apply the track tint before hiding it, so removing the neutral value restores the original tint.
  Stepped sliders built here without a tick closure skip tick generation. An explicit closure, including one
  supplied by a precompiled app, runs at most 4,096 times per update.
- of effect: `ConcentricRectangle` (`Draw/Concentric.swift`), `glassEffectID` and `glassEffectUnion` (`GlassGroups.swift`; the plates are flat, and views fade where Apple's flow into each other),
  `backgroundExtensionEffect` (pictures of the view, which is there once: `ApxEchoLayer` in QuartzCore), `Text.Layout` and `TextRenderer` (`TextLayout.swift`, laid out by TextKit: a letter is a character, not a glyph; two layouts are the same when they look the same, as an app may keep one in its state), `lineHeight` (`Paragraph.swift`; its types belong to CoreText,
  so there is an overlay for that), `Text(.currentDate, format:)` with its formats (`TimeText.swift`), `sectionActions`, `listSectionMargins`, `listRowInsets(_:_:)` and the index of a list
  (`Lists/SectionExtras.swift`), `DefaultToolbarItem(kind: .search)` with `searchToolbarBehavior` (`Lists/SearchToolbar.swift`), `tabViewCustomization` with its storage, `tabViewSearchActivation`;
- accepted, as a phone has nothing for it: what a pointer, the edge of a window or hands do;
- accepted, with a gap: `textInputSuggestions` (documented for other platforms only), `onPencilSqueeze` and `onPencilDoubleTap`, HDR (`allowedDynamicRange`),
  a second window (`openWindow`), `toolbar(removing:)` for kinds that nothing here shows.

What was left out for longer (`CheckUIRemaining`, on an iPhone and an iPad):

- **`Table`** (`Lists/Table.swift`, `TableColumns.swift`, `TableRows.swift`) has columns with headers where there is room for them, sorting by `sortOrder`, widths, alignment, rows within rows
  and conditional columns. On an iPhone only the first column is shown, as documented. UNDOCUMENTED: how the room is shared among columns without a width.
- **Titles**: a menu under the title, renaming, a document with its share and drag preview, subtitles, the roles `.editor` and `.browser` (`Navigation/Page.swift`; UIKit's `UINavigationItem.style`,
  `UIDocumentProperties`).
- **Movement**: the zoom from a view to its page (`Navigation/Zoom.swift`, `frameworks/UIKit/vc/ZoomTransition.m`), a pinch or a drag back; glass that comes out of its neighbor
  (`matchedGeometry`, `Draw/GlassGroups.swift`), which moves a flat plate; the course of a symbol effect with its options.
- **Bars**: a tab bar that becomes small while its page scrolls, with the accessory beside it; soft and hard edges of a scroll view; the badges of toolbar items.
- **The tabs of an iPad** (`Navigation/TabSidebar.swift` on UIKit's sidebar): sections with headers, actions, swipes and menus, `.sidebarAdaptable`, `tabPlacement`, `defaultVisibility`, `customizationID`
  with `TabViewCustomization`, the sidebar's header, footer, bottom bar and `contentToolbar`. UNDOCUMENTED: a section below another one is a part of it. On an iPhone a section's tabs stand by themselves.
- **Text**: sizes that a `Text` picks by its room (`sizeDependent`), typesetting languages, bold, italic and underline from the menu, the keyboard and `TextFormattingCommands`.
- **Drawing**: in a `GraphicsContext` the blend modes, what a layer lies on, parts of a canvas as a shading, shadows of all kinds; `plusDarker`; opaque blurs; a style spread over another rectangle.
- **Rows swiped outside of a List** (`swipeActionsContainer`), and an arrangement that splits a page (`Layout/Arrangement.swift`).

`TextEditor` of an `AttributedString` (`Controls/RichText.swift`) shows the text as `Text` would, in the kit's text view, and finds what was typed by comparing: it gets the
attributes that are chosen, or those of the letter before it. `AttributedTextSelection`, `transformAttributes(in:)`, `replaceSelection` and formatting definitions with their constraints
work. UNDOCUMENTED: that a definition counts for what the editor shows and writes with the next letter; the rest of the app's text it leaves alone until then. Text that is pasted is plain,
and several ranges are shown as one. `SpatialEventGesture` (`Motion/SpatialEvents.swift`) has fingers only. `apps/CheckUIRest` checks these and the next ones.

Drags have sessions (`Motion/DragTypes.swift`, `Motion/DragCourse.swift`): `dragConfiguration`, `dropConfiguration`, `onDragSessionUpdated`, `onDropSessionUpdated`, the
`dropDestination(for:isEnabled:action:)` that gets the session, and containers (`dragContainer`, `dragContainerSelection`, `draggable(containerItemID:)` and the other forms for items with an id).
A modifier around a source or a destination is a node that is only structure (`_ApxMarkNode`); the course of a drag looks for the nearest ones when it begins, or comes over a destination.
The course knows nothing of the kit, so `tests/native/Drags.swift` runs it with a finger that is a call; the long press and the item providers are in `Motion/Drops.swift`. UNDOCUMENTED: what is
chosen without a `dropConfiguration` (a copy), and that a listener around another source or destination hears of that one only. Not there: drags to and from other apps (`OperationsOutsideApp` is
kept, not asked), reordering (iOS 27), and what is a Mac's (`alias`, `delete`, formations of previews).
The preview that an app gives a drag lies over the middle of the source and goes with the finger. `DynamicViewContent.dropDestination` and `onInsert` take what is dropped between the rows of a List: each row is a
destination, whose upper half is the place before it. A tab's `draggable`, `dropDestination` and `popover` are the modifiers of a view that nobody sees over its button in the bar. UNDOCUMENTED: a line shows the
place between two rows, which stay where they are, and content without rows takes nothing. `springLoadingBehavior` presses a button or a tab that a drag rests on, once and after 0.8 seconds (UNDOCUMENTED).
The drag goes on in the page that a tab opened, though its source has left the screen. `menuActionDismissBehavior(.disabled)` keeps a menu open with the words it had, and `SymbolEffectTransition` fades symbols, whichever effect it is given.

`UIHostingSceneDelegate` (`Bridge/HostingScene.swift`) brings a scene as a delegate of UIKit's: `_ApxSceneDelegate` makes the app's class, runs its `rootScene` in a tree as an app's own, and hands
the calls on. That works both for SwiftUI apps and for UIKit-lifecycle apps via `apx_hosting_scene_delegate` in `UIScene.m`. The initializers of `UISceneSessionActivationRequest` answer nil for a window that the scene does not have; activating one fails, as there is one scene.

Still missing of them: `AssistiveAccess`, the launch scene of documents, and the
modifiers that other frameworks bring (MapKit, StoreKit, Translation, Image Playground). `LevelOfDetail` and `EnvironmentValues.levelOfDetail` are in `overlays/WidgetKit/Configurations.swift`.

Older: `fileExporter` for `Transferable` items (`Navigation/ItemExport.swift`), `accessibilityChildren` (their elements are in the tree where they stand, unseen, for `nodes` and
`tap-text`), and `DocumentGroup` for SwiftData models (`App/ModelDocuments.swift` and `overlays/_SwiftData_SwiftUI/Documents.swift`): each document is a store in the format of our
SwiftData, saved as its context saves and when it is closed (its page only being covered by another is no end). One of
`DocumentGroup(viewing:)` is never written, also when a migration plan brings it to a newer schema. A document of a phone cannot be opened, there is no undo, and no package with other files.

`Scene.backgroundTask` (`App/BackgroundTasks.swift`) keeps its action in the scene's tree, and runs all whose task matches, off the main thread, until they return or their time is up. Nothing
wakes an app here by itself: `BGTaskScheduler` starts nothing (the commands `background tasks|launch|expire` are for what was registered with it). Who wants the work done calls `apx_command_background` (C, a line in and a line out, as `apx_command_intent`): `refresh NAME [SECONDS]`,
`processing NAME [SECONDS]`, `urlsession NAME [SECONDS]`, and `result` (`none`, `running`, `done`, `expired`). UNDOCUMENTED: the 30 s without a number. UIKit's
`application(_:handleEventsForBackgroundURLSession:completionHandler:)` runs those for `urlSession` too, before the app's own delegate is asked. The tasks of a watch are not there.

Older and missing: `openDocument` and `newDocument` (for a Mac).

**What is for documents, keys and assistive technology** has no counterpart in the kit here, or nobody who asks for it:

- `DocumentGroup` (`App/Documents.swift`) is a window whose content is a list of the files in the app's `Documents` folder and the open one above it, over the kit's `UIDocument`: that
  reads, saves some seconds after a change and when the page closes, and undoes. Each change of a `FileDocument`'s binding registers its undo; a `ReferenceFileDocument` has changed when the
  app registers one. The page may still write to it in `onDisappear`: the document closes after that. One that cannot be saved then stays in memory until the user, asked by an alert, says
  what becomes of it. Apple's browser of documents is not here, and how ours looks is a guess. Only the first scene of an app has a window, so a `DocumentGroup` behind a `WindowGroup` is not seen.
- Commands (`Controls/Commands.swift`) are answered by a view in the chain of responders around the content, so they come only while the focus is inside: `copyable`, `cuttable`, `pasteDestination`,
  `onCommand`, `onKeyPress`. A key that was handled is not typed into the field that has the focus, but
  `onMoveCommand` and `onDeleteCommand` leave their keys to one. `focusable` makes a view that can have it (`Controls/FocusViews.swift`).
- `commands` of a scene shows no menu; its buttons stand unseen behind each window's content, so that their keyboard shortcuts work. Those of the standard groups are there as well
  (`App/StandardCommands.swift`): the sidebar, the inspector, editing and formatting text.
- Rotors, charts and custom content end as the kit's and the module Accessibility's values (`Motion/Rotors.swift`, `Motion/AccessibilityMore.swift`). Only tests ask for them.
- What a reader's cursor asks for (`Motion/AccessibilityReader.swift`): `AccessibilityFocusState` follows the cursor of `voiceover` and moves it, and is false or nil while no reader runs. A scroll view scrolls by itself, and `accessibilityScrollAction` runs where it cannot go further: UNDOCUMENTED which comes first on a phone. The words after a scroll and the points of a drag are not asked for.

**Published apps**, twenty-eight open ones, unmodified, in a container without a network, under emulation (December 2026):

| App | What happens |
|---|---|
| OpenJoystickDriver (SwiftUI, SDK of iOS 27) | shows its first screen, a form with a button and a field |
| iGo (SwiftUI) | home, search and profile, and says that its server is not found |
| WizardChat (SwiftUI) | its login with the menu of servers, the page to register, and says that it cannot reach one |
| Bluejay (SwiftUI) | its form for a server: fields, segments that bring other rows, disclosure |
| Kiwix (SwiftUI, Core Data) | its first page, its settings, and its library with the categories; one of them opens, with nothing in it, as there is no network |
| VLC (UIKit) | its library, settings, network page and a sheet |
| AltStore (UIKit, SwiftUI, Core Data) | asks for notifications, shows News, Browse and My Apps with itself in the list; in 2.3 the Browse page shows search and category headings offline. Its tab item decodes without an image and the icon is missing |
| Agora | stays up; its page comes from a scheme of its own into a `WKWebView`, and there is no engine. That its storyboard's class was not found is over (`NSClassFromString` finds classes that nothing has used) |
| Delta (UIKit, SwiftUI) | with `--plugin opengl` its sheet of news, its empty library and its settings. In 2.0.1 the footer now centers across the full width after scrolling. No game was tried. Without the plugin it ends in a trap of its own code, after it was told that there is no OpenGL ES |
| Clip | 1.0 with the video plugin shows its empty list and the notification prompt. After allowing notifications, a local clipboard change brings up its banner; swiping down runs its `ClipboardReader.appex` notification content extension, saves the clipping to Core Data, and shows it in the main list. |
| klit (Flutter) | its pages, tabs, search field and typing work, without content as the container has no network; a frame takes half a second to two and a half under emulation |
| RetroArch | 1.22.2 with the video and OpenGL plugins reaches its main menu through Vulkan and the software Metal renderer. The runner needs room to unpack both the app and its assets (tested with a 2130 MiB temporary filesystem). The local network prompt can be dismissed. No game was run. |

Sixteen more, all in Swift and mostly SwiftUI, from their projects' releases on GitHub (December 2026). All show their interface. Ten of them were used again, on several pages each, after what the
first round found was repaired; before, five of those ended before their first page:

| App | What happens |
|---|---|
| CatholicDaily 1.0 (SwiftData) | the day's text, which scrolls, the books of the Bible with their chapters, the readings, its settings |
| Dabble 1.2.0 | asks for notifications; its lists, a project with its to-dos, the choice of a day, and the sheet for a new to-do above the keyboard |
| CasaNative 0.3.1 | the form for a server; its demo with the dashboard, the drives, the apps, the files and the settings. The terminal over SSH was not tried |
| MensaKA 2.0.0 | the page of the menus, search and settings; says that the server is not found |
| Mizu 1.3.0 (AlarmKit, HealthKit) | the first page and the first two steps of its setup. The first page is there after 1.5 s and a step at once, under emulation; before a gradient was filled by us and kept while it is the same, after 12 s and some 11. The moon and the alarm bell on the first page now have drawings |
| Axolotl 1.3.0 | its folders, the list of notes, a note in the editor, settings |
| Hackers 5.6.4 | its feed, empty without a network, the menu of its title, search, settings. The mark and the arrow of the row "Donate" are not to be seen; why is not known |
| AfterFees 1.0 (SDK of iOS 15.2) | the form, results as one types, its menus |
| Gust 0.2.5 | says that it has no weather; its places, menu and settings |
| Imposter 0.3.0 | home, rules, the players' page with the keyboard. In its rules the background of the sheet shows at both sides, 4 points wide, as its scroll view is as wide as its content: on a dark screen the gray of what lies above it, no longer black |
| Downloader 1.3.0 | its list, the sheet for an address, its settings, and its browser, which waits for the network |
| ScriptWidget 27.2.7 | its start page, library, settings and templates with search. No widget runs: no JavaScriptCore |
| PennyNote 1.13.2 | the form to sign in and the one to register; the rest needs its server |
| BitClient 1.0.2 (SDK of iOS 15) | its lists, the page about it, a form, and says that a request failed |
| Pachyderm 0.1.1 (a Debug build, `Pachyderm.debug.dylib`) | the welcome page; takes the name of a server and says that it is not found |
| HomeRoll 1.0.36 | the form to sign in, which moves up for the keyboard; the rest needs its server |

An offline repeat with public builds covered 21 of these 28 names. Nineteen reached screenshots in that run. Separate retests of Clip and RetroArch reached screenshots after the fixes above.
The 21 have not been run together again on one revision.
OpenJoystickDriver, iGo, WizardChat, Bluejay, Kiwix, Agora and Imposter were unavailable for this run. Their rows above record the earlier run.
These are offline screen checks. They do not establish that the builds are identical to those in the first run.

What had stopped or spoiled them, and what each came to; the pages of `CheckUIBetween` (`Published.swift`) call the same things as Xcode's builds do:

1. **Tabs written as `Tab { }`**: the builder that Xcode puts into the app gives `_TupleTabContent` what `_identifiedView` of each `Tab` returns, so that is a view that still carries its tab.
2. **A scroll view inside a view of ours** (an identifier, a gesture, any wrapper) began under the bar: UIKit gave the view around it no safe area. It is handed on now for every wrapper.
3. **Names that differ by an attribute** (`@Sendable`, a function that the library did not export): all names that these apps import were compared with ours by `tests/demand.py`.
4. **The keyboard**: a background goes on below it, and a sheet goes up with it. UNDOCUMENTED what a phone does in either.
5. **Gestures and scrolling**: a scroll view inside a view with a drag scrolls, a long press that failed claims nothing for the tap after it, and a swipe from the edge of the screen goes back before
   a row shows its actions. UNDOCUMENTED, all three.
6. **The version**: an app for iOS 18 or 26 is told that this is the oldest system that it is for (`runtime/main.c`), as its compiler left out the questions for older ones.
7. **Other frameworks**, missing and not reached on the pages above: App Intents' dialogs and errors; CryptoKit's key agreement (CasaNative, Dabble);
   HealthKit (Mizu, ScriptWidget); VisionKit, Vision and PencilKit (HomeRoll, Axolotl); WebSocket in Network (Imposter, to host a game); passkeys (PennyNote); printing (HomeRoll,
   Axolotl); `LPLinkMetadata` (Hackers); HomeKit, JavaScriptCore (ScriptWidget); Metal (CasaNative).

Nobody has gone further into these apps than the pages named.

A milestone is done when its command passes from a clean build, and `tests/run.py DemoApp Notes Reader` still passes with a start no slower than before. Apps compiled here
against `client/` prove behaviour, **not** compatibility with Xcode's builds: Counter compiled here ran while the one from Xcode crashed in its first stack.

## 9. What will not work, by decision

- pictures identical to a phone's: spacing, control sizes, glass, symbols and fonts differ. Tests that read text and order are the aim;
- widgets, Live Activities and App Intents running by themselves: their names bind, nothing calls them;
- an app that overrides `_makeView` itself: the override is never called, its body or a gap is shown;
- shaders whose compiled functions use what `frameworks/System/Metal/DESIGN.md` calls not yet known (other effects and styles run), maps with streets and web pages beyond their text: gaps;
- behaviour that depends on the SDK an app was built with: not modelled; the version is in the app's header if it is needed;
- App Store builds (encrypted), simulator builds.

Speed on real arm64 has not been measured, only under emulation.
