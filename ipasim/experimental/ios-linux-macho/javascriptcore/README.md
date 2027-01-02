# JavaScriptCore

`JSContext`, `JSValue`, `JSExport`, `JSManagedValue`, `JSVirtualMachine` and the C interface under them, over [QuickJS-ng](https://github.com/quickjs-ng/quickjs)
0.19.0 (MIT). `fetch.py` gets the release and checks it; it is not in this repository (`$APKSIM_QUICKJS_TARBALL` names a copy). `python3 build.py javascriptcore`
makes `build/JavaScriptCore.dylib` (1.2 MB). The runner loads that, from beside its executable, for the first image that links JavaScriptCore, for a `dlopen` of it,
or when a web view gets a script that needs an engine. Other apps do not pay for it, and where it is missing an app that links it is refused with a sentence.
`-framework JavaScriptCore` in an app's `LDFLAGS` links it.

Everything here is written from Apple's public documentation, the ECMAScript standard and QuickJS's own interface. Nothing comes from WebKit's sources.

- `Engine.c`: virtual machines (context groups), the lock, contexts, values, strings, exceptions. `Objects.c`: `JSClassDefinition`, functions, properties, typed arrays.
  `Console.c`: `console`, which writes to the runner's log. These see `quickjs.h`; what the rest needs beyond the public C interface is in `Engine.h`.
- `JSContext.m` with the managed references, `JSValue.m` with the conversions, `Export.m`: `JSExport`, blocks as functions, wrappers, and the locale functions.

## Values and lifetimes

- A `JSValueRef` says the whole value in 64 bits (an object is the engine's pointer), so that making one allocates nothing.
- QuickJS counts references, and the C interface promises that what is on the stack, in a register or protected stays. So each value given to C code keeps a
  reference in a list. When the list is long, and in `JSGarbageCollect`, the stack is searched, and what is not found is let go of. Values of other threads
  stay until those end. A value that an app keeps only in its own heap without `JSValueProtect` is lost, as on a device.
- `JSValue` keeps its context, a context its virtual machine, a wrapper its object. The same object has one wrapper in a context while scripts hold it.
- `addManagedReference:withOwner:` makes edges for QuickJS's collector: a value is kept while its owner is reachable from scripts, also through other owners, and
  cycles between the two worlds end. An object goes as soon as nothing refers to it, not at the next collection; a new `JSManagedValue` keeps its value until then.
- One lock for a virtual machine, held while a script runs and during the app's callbacks. Promise reactions run when the outermost call is over.

## What differs from a device

- **There is no JIT**, as in an app on a device; QuickJS is an interpreter with another speed than Apple's.
- **`JSExportAs` of an app that Xcode built does not rename.** Apple does not document how the macro writes the name down. Our header has a form of its own, which works
  for apps built here. In another app the method has its default name, and a gap says so where the protocol looks like a renamed one.
- `Intl` and `WebAssembly` are not there and are gaps. `toLocaleString` and `localeCompare` use Foundation, with the usual options; others are gaps.
- `Error.stack` has QuickJS's form. `line`, `column` and `sourceURL` are taken from it.
- An `NSException` that leaves a callback of a script does not go through the engine in order: the app should not go on after catching it further out.
- Nobody can attach an inspector; `inspectable` is only kept.
- A method or block with a type that no conversion is documented for (a pointer, a structure other than the four) is not exported, and is a gap.
- A subclass in JavaScript of an exported class makes objects of the exported class.

Guesses, `UNDOCUMENTED` in the sources: `evaluateScript:` gives `undefined` after an exception; `context[@"none"]` is `undefined`; `undefined` in an array becomes
`NSNull`; a symbol converts to `nil`; a JavaScript function for a block argument is a `TypeError`; keys of a dictionary that are no strings are left out; `NULL` as a
`JSValueRef` is `null`; callbacks of a class are not asked about symbols; attributes in `JSObjectSetProperty` are for a new property.

## Scripts in a web view

`frameworks/System/WebKit/WKScripts.m` runs the app's own scripts: `evaluateJavaScript`, `callAsyncJavaScript`, `WKUserScript`, message handlers with and without a
reply, and content worlds, each world a context of its own that ends with the page. There is no page engine. `document` has the title, address, text, source
and size of the page, `location`, `navigator.userAgent`, timers, `scrollTo` and the two events of loading are there; everything else that belongs to a page
throws an error and is a gap with its name (`WKWebView: document.querySelector for a script of the app ...`). The page's own scripts do not run, so what they define is
not there either. Questions such as `document.title` are answered without loading the engine. Frames other than the main one do not exist. The Swift forms with a
`Result` and `async` are in `overlays/WebKit`; `pdf(configuration:)` is not.

Every `callAsyncJavaScript` has an end. If its page is replaced, its web view goes, or nothing can settle its promise any more, the answer is an error: while an answer is
waited for, the engine's collector runs after 0.5 s, 1 s, 2 s and so on up to every minute to find that out. Apple gives this error a code of its own and documents no
number for it, so the code here is `WKErrorUnknown`.

`WKURLSchemeHandler` gives a page of the app's own scheme, for the page itself only: images, style sheets and scripts in it are not asked for, as the view shows text.
UNDOCUMENTED: a call of the task in the wrong order raises `NSInternalInconsistencyException`; another address in the response than was asked for is no redirect.

## Checks

`python3 tests/run.py CheckJavaScript CheckSwiftJavaScript CheckWebScripts CheckSwiftWebScripts`: the C interface (values, classes with every callback, lifetimes, typed arrays, promises, global
classes, four threads), the Objective-C one (conversions both ways, exceptions, blocks, `JSExport`, managed values and cycles, eight threads), the Swift names, and the web
view with its scheme handlers, from both languages. The expected answers follow the documentation; no device was asked.

ScriptWidget (a published app that draws widgets from JSX scripts) runs its templates: "An Empty Widget" and "Battery & Brightness" were looked at. Its editor is a web page
that comes through a scheme handler: its text is shown, but its own scripts do not run, so nothing can be edited. For it `UIPasteControl`, `UIPasteConfiguration` and `-[UIPasteboard itemProviders]` came into UIKit (`controls/UIPasteControl.m`, in CheckUIKitCore).
