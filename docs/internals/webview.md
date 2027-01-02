# WebView pages

Agent reference notes. What a user sees is in `website/pages/limitations.md` "WebView pages".

On an Apple Silicon Mac (WKWebView) and in the Linux image (WebKitGTK 4.1), a page that an app gives to its WebView, as text (`loadData`, `loadDataWithBaseURL`, a `data:`
address) or as a web address (issue 916), is loaded, laid out, scripted and drawn by WebKit (issue 903, the first part of the roadmap's
WebView work; issue 916 has the wider design). Before, `android.webkit.WebView` was Robolectric's `ShadowWebView`: it kept
what it was given and loaded nothing. `apksim beam`, Linux images built with `--build-arg ENABLE_WEBVIEW=0`, and `--jvm -Dapksim.webview=false` still have that stand-in
(`ShadowKnownGaps$ShadowAnnouncedWebView`), which says so once.

**`shouldInterceptRequest` is not called for this Mac's own addresses and sites WebKit takes only the real certificate for.** apksim says so when an app meets it.
Message ports only reach the other end in the app ("Not done" below).

## The shared browser provider and standalone ART

Both jars compile the JDK-only `BrowserProvider`, `NativeBrowser` and `PageScripts`. Each engine's `Mac`
keeps the existing JNI symbols and loads the library. The shared provider owns page handles, the
event thread and per-page script replies. It copies no frames. Listeners copy BGRA pixels before
returning and acknowledge the frame after the app has taken it. A weak handle and Cleaner release a
page even without destroy. The default engine keeps its own network, cookie, file and request policy.
The listener has a weak view reference before native creation, so an immediate profile-store failure
can post the crash to the main looper before the page ID enters the lookup table.
Its main looper, bridge thread and outstanding evaluation failure callbacks stay in its `Mac`.

`--engine art --webview offline` requires macOS 14 or newer on Apple Silicon, a login session and
`runtime/libwebview.dylib` beside the ART jar. No discovery from app classes, properties or PATH.
The guest Web sends bytes from loadData, loadDataWithBaseURL, data URLs and guest-readable HTML
files to a new page. An explicit HTTPS base with a valid host and no credentials on macOS gives the
in-memory document its origin. Other bases use `about:blank`. The history address is independent.
The bytes always go through WebKit's in-memory loader. The ART adapter has no nativeOpen binding.
WebKit refuses navigation and file and content tasks. `Web` offers main-frame GET links to
the guest client on its main looper. It loads about:blank locally. An unhandled scheme delivers
an error unless a callback has already replaced the page. The native policy stays closed throughout.
For a page replacement, pending script callbacks receive JSON null once. Destroying the view
discards them. `WebViewTest` exercises reentrant loads and late script replies. It never uses the host browser’s cookie store.
Use `--no-network` for the rest of the APK. Without opt-in, ART keeps its portable WebText path.

`WebView.getCurrentWebViewPackage` and `Packages` expose the built-in provider as `com.android.webview`
version `1.0-apksim` on every host. WebText exposes only the per-view AndroidX darkening preference.
The kit checks the adapter directly before advertising proxy support, independently of guest feature
overrides. The default `android.software.webview` feature requires `runtime/libwebview.dylib` on macOS
or the `--webview offline|on` launch option. `WebControllersTest` checks package, UID, feature and binding consistency.
`--webview on` routes `http`/`https` `WKURLSchemeTask` requests and RFC 6455 WebSockets through
`WebTransport`/`WebRequests`/`WebSockets` while keeping WebKit's direct network proxy closed.
ART answers a pending WebKit navigation decision with a refusal if the guest view has been
collected before delivery or while the decision waits on the main queue.
Each secure document checks for a worker at startup. WebKit supplies the frame origin for every
operation. Script, scope and fetch URLs must match it because the adapter does not implement CORS.
`WebServiceWorkers` keeps registrations in the VM by profile and origin and selects the longest
matching scope. WebKit's scheme handler supplies the page, so a script in that page implements
registration and dispatches fetch events. Worker script requests use the guest's service worker
client and transport. There is no separate worker thread or interception of HTML resource tags.
`WebViewTest` and `WebOnlineTest` exercise the adapter and its transport.
Tracing records at most 1,024 local navigation timestamps, without URLs or page contents.
There are no Chromium events.
AndroidX loads the kit's `SupportLibReflectionUtil` in the guest. In offline mode the converter
shares the algorithmic darkening preference with each view's framework settings.
For apps targeting API 33 or later, an explicitly dark view theme and opt-in let WebKit
apply its native dark palette to unstyled HTML. The isolated script runs after loading,
so the first paint may be light. Authored styles and color schemes take precedence.
An unresolved theme is light. Custom elements and visible shadow roots suppress the
override, including when added later. Changes made only through CSSOM or a closed
shadow root attached to an existing ordinary element can go undetected.
This does not implement Chromium's general recoloring of styled pages.

AndroidX names select per-guest profiles. Each profile has its own temporary WebKit store and
cookie manager. The guest persists a generated key per named cookie jar. Profile names never enter
a path. Deleting and recreating a name starts a fresh store. DOM storage stays in memory.
A guest clock change reconciles deadlines on the next snapshot. WebKit runs on the host clock.

The ART kit's `CookieManager` lives in each guest VM. Before the first offline page, `Web.showHtml`
attaches the singleton to the temporary WebKit store. `Mac` checks the calling VM under the reset lock.
The first page gets the guest's cookies before its scripts run. WebKit applies domain and path checks
to `document.cookie` at the HTTPS base, independent of the history URL. Writes to a loaded page can
take another evaluation to appear. Reads, mutations and flush take a snapshot of WebKit's cookies
(250 ms limit, last known state on timeout). Disabling cookies removes them from pages only.
In a local page WebKit let script overwrite an HttpOnly cookie even though it hid the value.
Keep those cookies in the guest alone. A page can see its own same-name write until the next
snapshot deletes it. `WebViewTest` checks both directions, deletion, acceptance, HttpOnly, host and
path boundaries and a new VM after reset on macOS.
`flush()` writes app cookies, including session cookies, through `AtomicFile` to the guest data
directory in the same tab-separated format as the default runtime. They survive an orderly restart
with a data slot, and `--fresh` clears that slot. Deleting cookies through the manager updates the file.
`CookieManagerTest` covers host and path parsing, UTF-8 size, secure origins, callback delivery,
expiration, loading and removal.

As in the default engine, `createWebMessageChannel` pairs two ports in the app. ART's kit queues
messages until a callback is registered, then posts them to its Handler or the main looper. Closing
a port drops pending deliveries to it. On macOS WKWebView pages, `WebMessages` also connects
`WebView.postWebMessage(WebMessage, Uri)`, `WebMessagePort` transfer (in both directions via real
browser `MessageChannel` and `window.postMessage`), and AndroidX `WebViewCompat.addWebMessageListener`
(`WEB_MESSAGE_LISTENER` in `SupportLibReflectionUtil`) over the random `bridgePrefix` prompt channel
to the guest main looper. AndroidX looks up the class of a method it is asked for among the app's, so
`SupportLibReflectionUtil.boundary` takes each from the app's own copy of Chromium's interfaces: one of ART's own
made it throw, and no message arrived (#1897). A message comes without the ports that the page sent with it, as on the default
engine: each frame numbers its ports from the same number, so those of two frames would be mixed up (#1906). `Web.createPrintDocumentAdapter` returns a `PrintDocumentAdapter` that
lays out a page and writes the current WebView bitmap to a `PdfDocument` (`PrintManager.print`
returns `null`). `Mac.busy` records per-page deadlines so stalled input gives up after 5 s
(`LOST_NANOS`), matching `SimWebView`. Under `--webview on --no-network`, `Web.reaches()` still
routes HTTP/HTTPS navigations through `WebRequests`/`WebTransport` (which immediately refuses with
`ERR_INTERNET_DISCONNECTED` without opening any socket), preserving the zero-leak proxy policy and
delivering the error page callbacks expected by `WebViewNavigationTest`.

The guest main looper handles input replies, client callbacks and pictures. At `EV_COMMITTED` the
client gets `doUpdateVisitedHistory` and `onPageCommitVisible`, both with the base address. A replacement load in the first callback suppresses the second. The initial empty
script document sends neither. `WebViewTest` checks the order and addresses, port callbacks
on the main looper and a supplied Handler, JS `postWebMessage` / `WebMessagePort` transfer,
`addWebMessageListener`, and `createPrintDocumentAdapter`. Settle tracks loads,
first visible paint, evaluations and input through the corresponding picture or unchanged frame.
Each new document gets its own handle. Queued replies from an older one cannot update it.
`ArtJsBridge` exposes public annotated DEX methods, including class statics and inherited defaults, on the next script-enabled document,
checking the document number and method again on a per-view guest HandlerThread. Its Looper
dispatches work posted by guest methods and quits on destroy. An override without the
annotation hides the inherited method. Calls are synchronous from JavaScript. Trust the whole page
and the app. A bridge method runs as the guest and can exercise the app's permissions. Static interface methods are not inherited. Only the selected implementation can expose a method.
A pending JavaScript dialog holds the page open but does not keep settle busy.
When the chrome client declines, an activity can show the framework dialog. Without a
client the request is cancelled. A new document cancels an outstanding reply and closes
the fallback dialog. An in-page move keeps it. The page behind an error cannot ask again.
`scripts/art-guest-check.py --webview` checks all eleven WebViewDialogsTest cases and the
interception group, including a bridge whose class refers to a missing optional dependency.

ART's `Web` says the same as the default runtime of a text's address in `doUpdateVisitedHistory` (its base), of the title of an untitled
page and of a title after `reload()` (`untitled`), of a text with a `javascript:` base (`instead`), and of `onLoadResource` for the app's
own assets, resources and `content:` (only where there is nothing, `WebRequests.unasked`). `WebViewTest` and
`scripts/art-guest-check.py --webview-callbacks-only` check this. Its icons are `WebIcons`, with the same discovery and cache rules, but
they are asked for over http only where the app overrides `onReceivedIcon`, where `PageIcons` asks for any app once pages have the web.
ART also asks a text's site, where the default runtime does so only if something else has wanted the web (`Mac.wanted`). Issue 1871.

`BrowserProviderTest` checks frame ownership and bridge filtering without native code. `WebViewTest`
runs with `APKSIM_TEST_ART_WEBVIEW=1` in scripts/art-check.py. On Mac the guest page, input, script
settings and loopback refusal were checked headless. Relative image, fetch and navigation attempts from
a document given an HTTPS base must leave the local test listener untouched. An evaluation before
navigation creates an empty document with no history entry or load callbacks. An explicit `about:blank`
load gets ordinary page callbacks. With the Compose debug APK present the test also
calls its annotated Bridge and checks removal on reload. For an app check on either engine use
`--headless --no-network --activity dev.apksim.composeapp.WebViewActivity` and the Compose APK.
ART also needs `--engine art --webview offline`.

## The parts
- `SimRunner.addLazyShadows` replaces three shadows, named as strings: `WebViewShadows$ShadowSimWebSettings` (the user agent), `$ShadowSimWebView` (no methods of its
  own but the package query, so the framework's own `WebView` class runs) and `$ShadowSimWebViewFactory`, whose
  `getProvider` makes the providers. The rest of the factory (storage, statics) answers as before; `CookieManager` is `ShadowSimCookieManager` (Cookies, below).
- `SupportLibGlue`, `SimServiceWorkers`, `SimTracing`: "What androidx.webkit asks", below. The stand-in has them too (`$ShadowStandInWebViewFactory`).
- `SimWebView`: the `WebViewProvider`, `ViewDelegate` and `ScrollDelegate` of one WebView, a `java.lang.reflect.Proxy` that
  looks for a method of its own by name, then for the framework's `PrivateAccess.super_NAME`, and else answers a default. A
  call in `NOT_YET` is said once on stderr (`[apksim] webview: WebView.X does nothing yet`).
- `Mac`: loads `libwebview.dylib` and starts `apksim-webview`, the thread that takes what WebKit reported and posts it to
  the app's main thread. The first call of an app's `@JavascriptInterface` method starts `apksim-webview-bridge`, a
  HandlerThread these methods run on, as on a device: without a Looper a method that shows a Toast threw. What `addJavascriptInterface` and
  `removeJavascriptInterface` do is for the next page loaded (`JsBridge.loaded`).
- `native/webview.m`: the WKWebViews, on the AppKit main thread. Java queues blocks there and never waits for one; WebKit's
  reports go into a queue. Neither main thread waits for the other.
- `PageInput` (touches, the wheel, scrolling), `PageField` (keys, the input method), `PageScripts` (the two scripts every frame
  starts with), `SelectDialog` (`<select>`): "Input" below.
- `JsBridge`: the script a page is given for each `addJavascriptInterface` object. A call is a `prompt()` whose text starts
  with a random prefix; the page's script stands still in it until Java answers, so the method's value is returned
  directly (0.6 ms a call, measured in the probe). `prompt()` works before and during the page's first script.

**What androidx.webkit asks** (issue 1326). The library counts a feature as supported when the framework or the WebView has it, then
calls the one that has it. Three things behind that were null, so an app that asked first still ended:
- `WebView.getWebViewClassLoader()`. The library loads `org.chromium.support_lib_glue.SupportLibReflectionUtil` from it, the way into the WebView's half
  (`SupportLibGlue`): handlers it casts to its own copies of Chromium's boundary interfaces, so methods go by name. All providers list `ALGORITHMIC_DARKENING`: "there" from Android 13 on, but
  called only in the WebView's half. A feature is added to `SupportLibGlue.FEATURES` with its methods, never by itself. The class is in the runtime's jar under Chromium's name, so an app that looks for it in its
  own loader finds it, which on a device it does not.
  `WEB_MESSAGE_LISTENER` (`WebMessageListeners`) is listed where there are pages. The page's object calls through `prompt()` like `JsBridge`'s, but answers at once and the app hears it on
  its main thread. The app may trust the origin and frame it is told. On a Mac they are WebKit's (`EV_BRIDGE`), and the rules are checked against those. **On Linux they are the script's**, as WebKitGTK
  does not say who called `prompt()`: read before any of the page's runs, but a page that prepares a frame before it goes elsewhere might plant them. A message or a reply counts only with its load's
  key. The script is strict and keeps the key out of the text of every function a page can reach: `arguments` and `toString()` gave it away. The origin is `window.origin`, as a `srcdoc` frame's `location.origin` is `null`, with `file://` for the `apksim-file://` of a text's frame ("Files").
  A move within the page (`goBack()` over `pushState()`, `loadUrl("#x")`) is a load with a script of its own, but the document keeps its first: loads are kept until another document is there.
  Going back to another document loads it again, with a script of its own: WebKit keeps no pages (`_setUsesPageCache:`, and `enable-page-cache` on Linux).
  A page from a file is under the rule `file://`, and the app is told the origin `null`, as on an API 36 emulator. So does ART (`WebMessages.handle`).
  A reply is for the document that sent the message (#1890). It is dropped once another document is there, and its script looks at `location.origin` first, which no page can replace, as the next page may have come before Java hears of it. In that moment pages that share an origin, or have none (`data:`, files), are not told apart.
  The name of the function it calls is only in pages that have an object, and in no frame. Before, a page that had seen the name in one load defined it in the next and read the replies for the page between.
  A document has one reply proxy, for all its messages. Anything but a string throws, as in Chromium. Not here: ports, ArrayBuffers (a feature of their own, not listed), and replies to a frame
  inside the page (said on stderr).
- `ServiceWorkerController.getInstance()` (`SimServiceWorkers`): the settings are kept, nothing goes by them.
- `TracingController.getInstance()` (`SimTracing`): starts, stops and refuses; the trace is `{"traceEvents":[]}`.

Defaults, exceptions and their texts, and that a trace ends on the main thread after `stop` returned, are an API 37 emulator's. `WebViewProviderTest` calls every feature that
androidx.webkit 1.16.0 says is there and fails for one it does not know. All of it is made at the first call and goes with the test (`WebViewShadows.reset`). CI runs that class with pages and with `-Dapksim.webview=false` (`ci-tests.sh`).

**Nothing until it is needed.** No class of `dev.apksim.webview` is loaded by an app that has no WebView (but `WebViewShadows` for one that asks for `WebSettings.getDefaultUserAgent`), the library and
WebKit only when a page is first loaded or a script evaluated (`webview-check.py` part `cost`). `loadUrl("about:blank")` in a
view that has had no page starts neither (`SimWebView.blank`): apps warm a WebView up with it, or empty one before
`destroy()`. The app hears of it as of any page, and a script asked for later finds WebKit's own first page, which is
about:blank. With a `@JavascriptInterface` object it is loaded, as the object must be there.

A page that cannot be made, or whose process ends, answers the scripts asked of it with `null` (`Mac.answerAll`); after
`destroy()` nothing is answered.

## The picture
Each page is in a borderless window of its own at -30000,-30000 with alpha 0, never key and in no menu. Without a window
WebKit takes the page for hidden: `requestAnimationFrame` stopped after one frame and snapshots took 11 to 240 ms, against
~3 ms. The page's `devicePixelRatio` is the Android display's density (`_setOverrideDeviceScaleFactor:`).

`takeSnapshotWithConfiguration` gives the pixels, which `SimWebView.onDraw` draws as a Bitmap: `shot`, `record` and HWUI see
a page as any other view. WebKit has no callback for "painted", so the page is looked at 60 times a second for 0.6 s after
a change, 4 times a second for 5 s, then once a second; a picture equal to the last is dropped. A change while a look is already
due within one 60 Hz step extends the 0.6 s window without cancelling that timer (`changed` in `webview.m`, `view_changed` in
`webview_linux.c`): pushing it back on every 120 Hz scroll step starved snapshots until the fling ended. While a page loads or its
picture is not drawn yet `Host.busy()` says so (`Host.drawingElsewhere`), so `settle` and `--snapshot` wait for it: from the app's
load on, or from the moment a page is let go where a link leads. The end of the page before, which may come after that, does not end the
wait (`coming`), nor does an address that page was refused while it still loaded. In a view nobody sees only a load from memory
counts, which always ends (an app may show the view in `onPageFinished`): one of a server may never do so (`served`). Shown while its
page is on its way, it is waited for from then on.

There are two bitmaps while a page changes, and the one not on screen goes after a second without a new picture (`EV_STILL`; a
delayed message of the app's kept `settle` waiting a second longer after each touch).
`pictures` counts them as they are copied, not as they are shown: counted at the swap, a picture copied just as the second
passed was recycled and then drawn, which ended the app (`webview-check.py` part `clock`).

**A view as high as its page.** With `wrap_content`, or in a ScrollView, the view asks the page for its height. A page that
asks back (`100vh` and a line of text, `height: 100%` and a margin) grew by that line with every answer. So such a page is
laid out for a viewport 1 CSS pixel high, near Chromium's 0 for `wrap_content`, by WebKit's fixed layout size
(`applyLayout`): `100vh` is next to nothing there, `innerHeight` is still the view's. As in Chromium, the layout params
decide, not the measured height: a Compose `AndroidView` leaves them at `wrap_content` unless told otherwise. A view of
open width (HorizontalScrollView) is laid out for the display's width.

A picture has at most 16384 pixels a side and 16 million in all (HWUI throws for a bitmap over 100 MB): a longer page has
its full height in the layout and is drawn from the top as far as that, which stderr says once.

On Linux a page longer than its `wrap_content` view (there is no more room), or than 16000 pixels, is laid out for the view's
height, 4096 pixels at most, and scrolls in it (`view_is_giant`). A picture is of the part it has scrolled to; one of the
whole document only ever showed its top (`aViewWithThePagesSizeShowsWhereItIs`). So `100vh` is the view's height in such a
page, not next to nothing. The next page that is committed, and a view that becomes `wrap_content` with its page there
(`aViewThatTakesThePagesHeightLater`), are measured at 1 CSS pixel again (`remeasure`), or a `100vh` part and a footer would
stay longer than the view for good (`aPageAfterALongOneIsAsHighAsAFirstOne`). A page that is longer than the view in the one
layout and fits in the other (`@media (min-height)`) keeps the view's height, or it would switch with every picture
(`stays_giant`, `aPageThatFitsAtOneHeightOnlyKeepsItsLayout`), until the next page or another size of the view; in a
HorizontalScrollView it keeps the 1 CSS pixel instead and is pictured whole (`aPageOfTwoWidthsKeepsItsLayout`). So is one in a
view wider or higher than its window can be, 4096 pixels (`aVeryLargeViewIsDrawnToItsEnd`): such a view does not show what the
page has scrolled to. Not done: a page wider than the display in a HorizontalScrollView is still one picture from its top up
to 16000 pixels, as its right side would be missing otherwise (`aWideAndLongPageKeepsItsRightSide`); a page that loses its
long part by script, without a load, and keeps such a `100vh` part stays as long as that; a `wrap_content` page that fits in
height but is wider than its view is still drawn from its left edge. A page whose height is partly the view's is asked for its
own again when there is more room (`aViewThatGetsMoreRoomIsMeasuredAgain`), and every page longer than its view at another
width (`aViewOfAnotherWidthIsMeasuredAgain`), and while the window is higher for a tap nothing is measured
(`aTapDoesNotChangeTheLayout`). A page that keeps switching, as its script answers a new height a while later, is pictured
whole from its top after three switches within five seconds of each other, until the next page or another width
(`aPageThatChangesLateKeepsItsLayout`). Not done: a page that had been scrolled in a view that then shows all of it keeps its
own scroll position. A page that grows is longer than its view until the next layout, also where there is room or no end to it
(a ScrollView): `Page.room` tells whether the last layout gave the view the page's height, and only where it did not is the
page laid out for the view's (`aPageThatAddsToItselfIsNotResized`). What the user does starts the count of switches again.

## Input
What a view gets as a MotionEvent or KeyEvent goes to the page, so control commands, the window, Espresso, UiAutomator and
`adb shell input` all take one way. Chromium's behaviour was read from its source (GestureDetector, AwScrollOffsetManager,
ImeAdapterImpl, ImeUtils, ContentUiEventHandler), not compared with a device.

**The queue.** Java sends each thing with a token (`Mac.nativeCall`, `nativeTap`, `nativeText`, `nativeKey` and so on) and goes on.
webview.m does one after another (`input:do:`), as WebKit has a queue for mouse events, one for keys and none for scripts.
Each ends with a script in the page, so what the page said of its focused field is in Java before the answer is
(`EV_INPUT`). `settle` waits for the answers and for a picture taken after the last (`EV_FRAME` with the count, `EV_SAME` when the
picture did not change), at most 5 s after the last input: a page in an endless loop takes none on a device either.

**Two scripts.** WebKit on a Mac has no `TouchEvent`, no `ontouchstart` and `maxTouchPoints` 0. `PageScripts.PAGE`, in the page's own
world, adds them and makes a finger's pointer and touch events (`isTrusted` is false for these). `PageScripts.WATCH`, in a world
of its own, tells Java of the focused field, `<select>` and the scroll position. Both also run in a page without JavaScript.

**A tap** is the finger's events and then a real mouse event of WebKit's (`clickAt:`), which gives the page a trusted click, the
focus, links, forms and the user's activation. The pointer events WebKit makes of that mouse are kept from the page. No click
follows a prevented `touchstart` or `touchend`; a prevented `pointerdown` takes away the mouse events only. A tap that stops
a fling is none. A link asks `shouldOverrideUrlLoading`. A long press asks the app first (`performLongClick`), then the page
(`contextmenu`).

**Scrolling.** Every move past the slop goes to the page first. If neither `preventDefault` nor `touch-action` keeps it, the
innermost element that can go that way scrolls in the page, else the page, and the page's events end with `pointercancel`. The
page's own scroll is the View's: `overScrollBy`, `onOverScrolled`, `getScrollY`, `onScrollChanged`, `canScrollVertically`, flings by
an OverScroller on the app's clock. Java leads and numbers its orders (`apksimScrollTo`); a report of an older order is
dropped, or a drag would jump back. `window.scrollY` is a whole number of CSS pixels, so the two can differ by less than one.
- How far the page goes is its size less the visual viewport (`scrolled`). `clientHeight` is the layout's, 1 for a view with
  `wrap_content`: `getScrollY` then ran a whole view past the end.
- `overflow: hidden` or `clip` on the root, or on the body where the root has none, keeps a finger and the wheel from the page, not
  `scrollTo` (`ways`). The body's own overflow is the document's then: with `overflow: auto` on it a drag scrolled nothing.
  As on a phone for a page as wide as the screen. One that is wider a phone shows smaller, and there a finger moves over the picture whatever `overflow` says, unless both the root and the body are `hidden`; here no page is shown smaller.
  An app's `scrollTo` moves such a page here; on a phone the View says that it has and the page stays.
- **How far a finger moves the page** is the finger's way less the touch slop, each time the same. On a phone the same drag of 200 dp gave 447 and 498 px in two runs, so there is no number to copy. A turn of the wheel is 64 dp on both.
- A page with `scroll-snap` stops elsewhere than it was told. The View takes that place once no finger or fling moves it
  (`rest`); taken after every step, a slow drag would never leave the first place.
- A finger a parent took, or whose document went, scrolls and flings nothing with the answers that still come
  (`Finger.cancelled`); nor does the one before a finger that is down.
- The end of a swipe is no user activation: webview.m asks the page first whether it has begun to scroll (`own`), as
  Java may not have heard.

`requestDisallowInterceptTouchEvent` is not called: Chromium calls it for selection handles and a stylus only. A parent that
intercepts gives the page `touchcancel`, also when the page had prevented the touch.

**Keys** are NSEvents given to the WKWebView, never posted to the Mac. WebKit asks an `NSTextInputContext` what a key does, which
would pass it to the Mac's input methods and layout: `PageInputContext` stands there and does what Java said (`PageField.command`).
WebKit sends a key the page has no use for to `NSApp` again; the hook in `keepInputIn` takes it, and it moves the
focus or goes to `onUnhandledKeyEvent`. Back, volume and the like never go to the page. Ctrl+A, C, X, V, Z and Y are editing
commands after the page has left the key alone.

**An input method** gets an InputConnection for the focused field, with Chromium's `inputType` and action for it. A sentence's first letter
is capital unless `autocapitalize` says otherwise, on the field or on the form of an `input` or `textarea` (not of a `contenteditable`), and never in an
address or a password (`capitals` in `PageScripts`; compared with WebView 159 on a phone, `WebViewInputTest`).
An `inputmode` counts for text, `search`, a password, a `textarea` and a `contenteditable`, not for an address or a number (`mode`, Chromium's
`SupportsInputModeAttribute`). A field that was a password once is one still, also where the page showed it before its first focus (`types` in `PageScripts` watches
that), but a script that makes and changes an element before it is in the page, or does so in a shadow root, is not seen. A recording leaves such a field out whatever
its `inputmode` (`password`). The keyboard comes with the focus, also where the same field had it a moment ago (`again`), not with a change of the field. Of 101 kinds and changes compared with that phone the `inputType`
is another for the six date, time and colour fields alone: no text fields there, and here they take text for want of a picker ("Date, time and colour" below).
Next is Chromium's (`beside`, `NextFocusableElementForImeAndAutofill`): on the way of the Tab key, `tabindex` included, the first field, `contenteditable` or `<select>` of the same form, or of none where the field has none. What is disabled, read-only,
unseen or no field is passed over, and a button that submits ends the way, in a form or not. All 33 pages compared with that phone say the same. Unlike a device's, it does not go into or out of a frame or a shadow root. The field's text is
a copy, changed at once by its own edits and by the page's when no input is on its way. A commit has `keydown` and `keyup` 229 around
it, and "\n" is Enter. A key that comes to the page itself has `keydown`, `keypress` and `keyup` on both; one that is injected on a phone goes through its keyboard app first, which may put the text in instead, and then there is no `keypress`. The keyboard is asked for when a field gets the focus and the page has had a touch or key, and again
by a tap on it; it is hidden when no field has the focus, unless another view has it by then. An edit is always followed by the
page's own text (`apksimReport`'s `edited`), as `maxlength` or a script may have left it out. `deleteSurroundingText` selects and deletes
each side in the page (`apksimDelete`): the selection stays, and a count of any size costs no more than the text there is.

**The flight recorder** leaves out what is typed in a password field, which `inputType` alone does not say: `inputmode` takes its place
there, as in Chromium. So `FlightRecorder.passwordFocused` asks the page's field (`Mac.passwordFocused`). While the page has not
answered an input its focus may be moving (a code whose last digit goes on to the next field), and what is typed counts as
a password. For that not to happen to plain text, each typed character waits for the answer to the one before, at most 100 ms
(`Host.pageUnanswered`). A page answered in less than the 8 ms there are between two characters anyway. A replay waits as long before it
types a kept password, and types the placeholder if the page has not said by then that a password field has the focus.

**Which field has the focus** is said by the frame that has it (`WATCH`'s `report`). The top frame asks the frames it can reach, and answers
with each input. A frame of another origin, or one inside such a frame, says it itself (`apart`), at once as it gets the focus and so
before that input is answered, and as it loses it (`left`: the next one may be a frame with `sandbox=""`, where no script runs); the top frame then only says that the focus is `elsewhere`. Each forgets what it said (`last`) when the
focus leaves it, or it would not say the same field again. Where nobody can tell (`PageField.unknown`: such a frame has said nothing, or
the element is in a closed shadow root) there is no field for an input method, and the recorder leaves out what is typed. A custom element
that takes the focus itself and has no open shadow root counts as one with a closed root. Not told: a closed root in a plain element
(a `div`) that has a `tabindex` of its own. That looks like a widget that takes keys, and what is typed in it is recorded.

**Nothing reaches the Mac.** Each of these was seen to happen in a probe (macOS 26.1), and is kept back for pages only:
- The clipboard: WebKit asks for the general pasteboard by name and gets one of apksim's own, empty but during a copy or paste. A
  copy goes to the simulated device's clipboard, and a paste comes from it. With a window that one follows the Mac's, for every app.
  A page's own `readText` and `execCommand('paste')` are refused: WebKit would ask with a menu.
- A focused password field turns on secure keyboard entry for the whole Mac; it is turned off again in the same call.
- Typing hides the mouse pointer, a hover changes it.
- `<select>` opens a menu, an unfilled form a bubble. The first is an AlertDialog of the app's, as in Chromium; the second is dropped.
- Date, time and colour fields and `<datalist>` open pickers: switched off (`offFeatures`), so such a field takes text.
- Spelling correction, smart quotes and text replacement change what is typed: off for this process.

## The network
WebKit loads in helper processes that launchd starts, **outside the launcher's sandbox**: in the profile of `--no-network` a
plain WKWebView loaded https://example.com/, where `curl` was refused. The network tap does not see them either. So a page is
kept off the network by WebKit itself until it needs the web, and from then on it gets there through `net/PageProxy` in this process alone,
which connects as the app's own sockets do (network.md "The page proxy"). If a part of either cannot be put in place there is no page but an
`onReceivedError` (`closeNetwork`, `nativeOpen`, `featureLeftOn`, `namesAreKept`).

**Until then** (an app that only shows its own texts stays here, and pays for nothing below):
- A content rule list blocks every address but `data:`, `blob:`, `about:`, and `file:` and `content:`, which the app answers ("Files"), for documents, images, styles, `fetch`, workers
  and WebSockets.
- WebRTC, which sends UDP whatever the rules say, link and DNS prefetching, preconnects, WebTransport, media devices,
  speech, notifications, shared workers and `navigator.share` are switched off by name (`_features`), and each this WebKit
  has is read back. It must have those for WebRTC and preconnects, and from macOS 26 WebTransport; one of the others that is
  missing is taken for not being there.
- On macOS 15.7.7 (WebKit 20621.3.11.11.3) the switch is `DNSPrefetchingEnabled`. Its feature readback and
  `_dnsPrefetchingEnabled` both followed changes in both directions. `dnsPrefetchFeature` recognizes that name and
  `LinkDNSPrefetchEnabled` both when configuring each page and when deciding whether the store needs a separate
  check. Without the older name even `WebViewPageTest.callbacksComeInOrder` got a load error for about:blank.
- DNS prefetching has no such switch on macOS 27.2: `LinkDNSPrefetchEnabled` is gone, and `_setDNSPrefetchingEnabled:` does
  nothing. By WebKit's own count (`_prefetchedDNSHostnameCountForTesting:`) a page with two `<link rel=dns-prefetch>` had 2
  names looked up in a plain WKWebView, also with a content security policy and with preconnects off, but 0 with the rules
  alone and 0 with the proxy below alone. In place of the switch WebKit is asked about the proxy: no page is made unless
  `_canPrefetchDNSForTesting:` says no. No answer within 20 s refuses pages too, with a message of its own. WebKit's network
  process gives the answer, and if it ends first WebKit answers NO by itself (seen on 27.2, also for a store without a
  proxy). So a store without a proxy is asked right after, and only its YES makes the NO before it count.
- Of a page's own navigations only those to the same are ever allowed; one to a web address is cancelled
  in `decidePolicyForNavigationAction`: once allowed, WebKit opened a TCP connection before the rules stopped the load. The app's own loads are told from them by the `WKNavigation` each was given
  (`isAppLoad`), as an app may load twice in a row or while the page is leaving. One flag for "the next is the app's"
  refused the second load and let the page's own through.
- WebKit asks a service of the Mac's (Safe Browsing) about the address of every page while `fraudulentWebsiteWarningEnabled` is
  on, as it is by default: also about the base URL of a page from memory. It is off. The message WebKit sends for a click on an
  advert (`PrivateClickMeasurementEnabled`) is off with the features above.
- The data store has a proxy nothing listens on (macOS 14 on; earlier there are no pages). It is a second line only: WebKit
  does not use a proxy for this machine's own addresses.

**What opens the web** (`SimWebView.openWeb`, once in a run): `loadUrl` of an http(s) address, a page that goes to one, and a text or script that
names one, or something relative where the page has one for its base (`needsWeb`). A script that puts an address together out of parts finds its page
closed: that request fails, which stderr says once, and what comes after it goes through. A client with a `shouldInterceptRequest` opens it in the same way. Without the INTERNET permission in the
manifest only such a client does, and then with rules for names alone and a proxy that connects to no server (`noServer`); else each address is then the error a device gives, `net::ERR_INTERNET_DISCONNECTED`, and stderr says once why. `Mac.open` starts the proxy and
makes its keys on a thread of its own (`apksim-webview-open`); what is asked of WebKit meanwhile waits (`whenReady`). `nativeOpen` then puts the
proxy into the data store and reads it back (one, no going round it), asks again whether names are kept, compiles the new rules, and
only then lets them take the place of the closed ones in every page.
- **Rules:** http, https, ws and wss are let through too. WebKit asks the proxy for all of them but this machine's own addresses (loopback and the
  ones it has on its networks), which it connects to by itself.
- **An address is WebKit's own reading of it** (`webAddress`): the app's goes through the parser WebKit has (`WKURLCreateWithBaseURL`, a C
  function of its framework; without it the web does not open) before it is looked at or loaded. `https://3232235777/`, `https:/HOST`, `https:\\HOST` and a
  dot at the end are all the same address to it, and an accent is encoded once: the bytes of an NSURL are Latin-1 to WebKit, so `/é` was asked for as
  `/%C3%83%C2%A9`, and `bücher` was another host.
- **`--no-network`** (`-Dapksim.noNetwork`, which the launcher adds; a standby for it has it) opens as well, for mapped hosts, a replayed recording
  and `*.localhost`. The proxy refuses every other name without a lookup. What WebKit would connect to by itself is blocked in the rules
  (`closedAddresses`): https and wss to any address in digits and to `localhost`, http and ws to any but loopback. Not one that is mapped or recorded and is none of this
  Mac's as the web opens (`PageProxy.answeredAddresses`, `10.0.2.2` say): the proxy gets those. What is let through
  is matched as the whole host: `http://127.0.0.1:x@192.168.1.2/` has it as a name and password only, and reached that server. `https://x.localhost` goes
  through the proxy (seen with lsof), to this Mac. Reason: for https WebKit has the
  Mac's `trustd` look at the certificate, and that fetches a missing issuer from whatever address the certificate names, in a process no profile of
  ours holds. A server at the Mac's own LAN address got such a fetch out. The same is asked before a page goes anywhere (`barred`), as
  WebKit connects for a document it is allowed to load before it looks at the rules, and for a load of the app's even before it asks.
- **Certificates:** the page takes one with `PageProxy.leafKey()` in it, a key made in this run, and else WebKit judges for itself. No trust setting of the Mac
  changes. For a host WebKit knows as https-only from its own list it takes no certificate but the server's: `nativeOnlyItsOwn` asks CFNetwork
  (private, `_CFNetworkIsKnownHSTSHostWithSession`), and the proxy carries such a host as it is. Without that function those hosts fail.
- **App Transport Security** would refuse http and our certificates, as `java` has no word against it in its Info.plist. `nativeInit` puts one in
  before anything else, as CFNetwork reads it once. Should something in the process have used CFNetwork first, pages fail with -1022, and stderr says that "the
  switch for it did not hold".
- Cache and storage are the run's; cookies are the app's (below). A test's reset closes the proxy's connections and gives the next pages a new store.

A page that tries every way out we knew reached a TCP and a UDP listener on this Mac 25 times with none of this, and never
while closed (`WebViewPageTest#noNetworkForAnyAddress`, run in the test app without its permission). With the web open and `--no-network`, `webview-check.py` part
`web` has a page try a server at this Mac's own address by https with a style sheet, picture, background, font, frame, form, script, `fetch`, beacon, worker, WebSocket, video,
playlist, preconnect and WebRTC (a UDP listener), and the app load it in eleven spellings, by a link and by redirects; pictures and pages of https servers at `::1` and `localhost` and
of a plain one at the Mac's address too. None of them nor the address in the certificate heard anything, and `lsof` showed WebKit's network process connected to the proxy and to loopback only. Without `--no-network` the same page reaches both. The rules also held for what is not loaded by the page itself: a
SharedWorker's `fetch` and WebSocket (they are off all the same), and the parts of an HLS playlist given as a `data:`
address (a `blob:` one does not play). Without the rules each of these reached the listener. Whether WebKit still asks for
a DNS name could not be observed on macOS 26: only that the setting is off. On 27.2 WebKit counted none in a plain
WKWebView (above); apksim's own pages were not counted. Files: a page with a `file:` base could read none, in a folder the
profile refuses or any other. **The
sandbox profile was not changed.** The data store is a non-persistent one and the rule list is compiled into the run's
scratch folder, so nothing is left in `~/Library`.

## Where a page goes
**A decision waits for Java.** `decidePolicyForNavigationAction` puts WebKit's answer block away under a number and reports `EV_POLICY`
(main frame, redirect, gesture, history, new window; address, method). WebKit holds the navigation, no thread waits.
`SimWebView.policy` asks the app where Android does and answers with `nativeDecide`. Not asked in Java at all: the app's own loads,
a place in the document, `javascript:`, and a frame's about:blank or `srcdoc`.
- `shouldOverrideUrlLoading` is asked for a GET; in a frame only for what is neither http(s) nor about:; not for back and
  forward; for a redirect always, the app's own load's too. That is `ShouldOverrideUrlLoading` in Chromium's source.
- True: cancelled, and nothing else is heard. False: http(s), `data:`, `blob:` and `about:` load, everything else is the error it was.
- The app may load, stop or destroy the view from within it: the navigation is cancelled first, whatever the app answers
  (`overtake`). An app that throws crashes as in any callback, with the decision cancelled before.
- WebKit raises for a decision that is answered twice or never. `SimWebView.policy` always answers, also after the page's process
  has ended; for a view that goes first `decideAll` does (`destroy()`, a view that was collected, the ones a test leaves), and for
  a page the app replaces.
- A new window (`target=_blank`, `window.open`) is asked about as well, then its page takes the view's place, as on a device without
  `setSupportMultipleWindows`. A form's is sent as WebKit has the request, body and all (`forms`). One that no touch opened is dropped unless `setJavaScriptCanOpenWindowsAutomatically`. The page gets null from
  `window.open`, and `onCreateWindow` is not called.
- Refusing a navigation makes WebKit print a backtrace to stderr (macOS 26), which reads like a crash; `refusing` drops its lines. **Not
  caught:** the one WebKit prints when it gives up a held navigation itself, as the page asks for another before Java has answered, or
  its process ends.

**One load at a time** (`load:`). Two at once, and WebKit drops one: the first while it is still deciding on it, with a
backtrace, or, once the first has started and waits for a process of its own (another origin than the page before), the
second without a word. So a load that comes while another has not committed is held and the other is stopped as soon as it
has started (`begun`; sooner, WebKit says nothing of the stop). It then fails, and the held one runs in the next turn of the
main thread, not within WebKit's call. The last one held counts, and the app hears of that one only (`superseded:`).
`stopLoading()` and a `loadUrl` or `postUrl` that is refused take their turn the same way (`stop:`, `EV_STOPPED`). A page that has come by the
time `stopLoading()` has its turn is there, so the app hears of it as if it had stopped too late (`unsaid`). Should
WebKit never say that the first has ended, the held one runs once WebKit has no load any more, after 20 s at most
(`release:of:`); no run of the tests came to that.

**A load WebKit drops without a word.** Three cases of a load that never starts:
- The app's, when a script of the page before goes elsewhere in the milliseconds between WebKit's decision and the start,
  even if that is refused. A page that does so every few milliseconds lost the app's load in most runs. WebKit lets go of the
  `WKNavigation` then, which `Dropped` tells of, and it is loaded again. After 100 times in a row in which
  the page asked for nothing it is an error (`net::ERR_FAILED`): a load that is dropped each time kept a core busy
  for good (a text with a `javascript:` base URL was one, before it was given to WebKit as `about:blank`, below). A page that never rests can cost a load as many tries on a busy Mac, and then more: that is no error. Once the app's load is on its way the old page's
  own moves are refused without asking the app, unless the user touched it or it is a redirect.
- The page's own, let go and then stopped by `window.stop()`, or followed by a move the app takes. WebKit keeps the
  `WKNavigation` of that one. So `expect:to:` looks after 0.25 s, asks the page's process for an answer, and after another
  0.25 s without a start takes it for ended: `onPageFinished`, and `settle` goes on.
- A link the app allowed, left for another link before WebKit started it (issue 1303). `waitingLinks` keeps each
  `PageLink` by decision, even if two have the same address. When WebKit reports a later link, `reports:` ends any
  it skipped with the usual provisional cancellation. One that started gets WebKit's own failure instead. A page
  that went elsewhere while the app was still answering (`lastLink` changed) gets no extra end for that first
  question (`aPageThatChangesItsMindSettles`). A late start of the first can also reach Java after it allowed the
  second. Both sides keep waiting for the newer decision.
  `WebViewNavigationTest#slowLinkIsLeftForAnother` checks the order and `settle` even with no delay between the links.

**A load of the app's whose address differs from the page's only behind the '#'.** To WebKit that is a move in the page, also for a
base URL: the second of two `loadDataWithBaseURL("https://a/#x", ...)` was not loaded, nothing was heard of it and `settle` waited for good. A
text is a new page, as in Chromium: it is loaded without the '#x', which a script puts back before the page's first one runs
(`history.replaceState`, taken away at the commit). So is any address loaded over a text. Else it is a move for Chromium too, and
WebKit's private `didSameDocumentNavigation` tells of it (`EV_PLACE`): `doUpdateVisitedHistory` and `onPageFinished`, no `onPageStarted`. If the page
was still loading then, its own end is not heard any more. `NSURL` has no `fragment` for `data:` and `about:` and writes their '#' as
"%23", so `urlString` reads the URL's bytes.

**Which load an error is of.** WebKit says that a link's load has failed after the app was asked about the next link. `EV_STARTED` and
`EV_ERROR` name the decision that let it go (`of:`, 0 for the app's own), so Java can tell it from the one it waits for (`left`).

## An app's script is not a touch
WKWebView's public `evaluateJavaScript:` runs a script as if the user had touched the page. With a touch a page may write
the Mac's clipboard, headless too (`navigator.clipboard.writeText` and `execCommand('copy')` both did, in a probe with a
pasteboard of its own), and `execCommand('paste')` did not return. Android's `evaluateJavascript` gives no such right. So
every script goes through the private form with `forceUserGesture: NO` (`evaluate` in webview.m), and without that method
there is no page. A tap and a key do give a page that right, and the clipboard it then writes is the simulated device's ("Input").

## What the app hears
- `shouldOverrideUrlLoading` (a page's own navigation), then, once the page is there: `onPageStarted`, `doUpdateVisitedHistory`,
  `onPageCommitVisible`, `onReceivedTitle`, `onPageFinished`, on the app's main thread, with `onProgressChanged` between. This is
  Chromium's order from its source: `onPageStarted` comes at the commit, not when the load starts (`EV_STARTED`, which only `settle` needs).
  The title comes before `onPageFinished`: WebKit's own property is late, so the document is asked. The progress is 100 by then.
  The address in `doUpdateVisitedHistory` is the page's: for a text that is its base, also where `getUrl()` is its history address or `about:blank`.
- A page without a title has one all the same, which `getTitle()` gives and `onReceivedTitle` says (`untitled`): its address without `http://` or `https://`, a file's name, or the whole of any other.
  It is said only where it is not what the app heard last, as is any title after `reload()`.
- A text whose base is a `javascript:` address is a page as any other. WebKit drops such a load, so it gets `about:blank` for a base, and the app hears the one it gave (`instead`). To the page `location.href` is `about:blank`, on a phone the base.
- After `onPageFinished` a site is asked for the page's icon (`PageIcons`), as Chromium does: each `<link rel=icon>` that is a child of the head, the last first, or else `/favicon.ico`. The app hears of it as of any part: `shouldInterceptRequest`,
  `onLoadResource`, an error; and `onReceivedIcon` with the picture, which `getFavicon()` and the next `onPageStarted` have until another comes. One that is a 404 is not asked for again by that view, after a reload neither. A `data:` address is the picture itself, and an `http:` one of an `https:` page is left out as `setMixedContentMode` says. What a server has not answered yet ends with the page (`left`). WebKit has none for a WKWebView, so it is fetched in Java (`net/PageFetch`).
  Under `--no-network` a page at `http://127.0.0.1:PORT` or `[::1]` has its icon too, as WebKit loads that page without the proxy (`PageProxy.connected`).
  A view remembers up to 16 decoded icons of at most 256 KiB each, by address and user agent. Only a direct 200 with
  explicit `public, max-age=...` is reused, for at most five minutes, accounting for Date and Age. Vary, Set-Cookie,
  Pragma or extra cache directives rule it out. A hit delivers the icon again without another request to the app or site.
  Only what a server answered is kept: an icon the app answers itself (`shouldInterceptRequest`) is asked for again by the next page.
  Changing the client, clearing the cache or destroying the view drops these entries. Checked in WebViewInterceptTest.
  At most 16 distinct addresses per page, last first. Read at most 4 MiB plus one byte to detect overflow and check the dimensions
  before decoding (at most 1,048,576 pixels). A test starts with the web closed even when the previous test started the proxy.
  Only where the pages' web is open already: an app that shows its own texts is not made to open it, so such a text's site is not asked, as a device does. Nothing is asked of a replayed recording that lacks it, as that would fail the run, but with `--network-unmatched fetch:FILE`, which fetches it into FILE.
- A load that ends before its page is there (`stopLoading()`, a redirect the app takes): only `onPageFinished` with its address.
  `getUrl` is the load's until then and the page's again afterwards. So does a link that is left for another before its page is there: its
  `onPageFinished` comes before the other's `onPageStarted`.
- A web address: `onLoadResource` first, then `shouldOverrideUrlLoading` for each redirect, then as above for where it ended. `reload()` is WebKit's own
  for a web page (`isReload` true, as for `loadUrl` of the page there is), and asks `onFormResubmission` each time for one that came by a POST, or that a POST did not get to (webview.m keeps the last few
  requests, `forms`). Where a first load ended without a page it loads that again. `isReload` goes by the address asked for, not by where a redirect ended. An error of 400 or
  more is `onReceivedHttpError`, before `onPageStarted`; its reason is the usual one for the number, as WebKit does not say the server's. A server
  that wants a password gets none, so its 401 page shows.
- 204 and 205: only `onPageFinished`. A file (`Content-Disposition: attachment`, a type WebKit cannot show, or one that only WebKit shows, as a PDF: `onlyWebKitShows`): the app's
  `DownloadListener` ("Posts, headers and files" below). The page stays for both. If that was still loading WebKit has given up the rest of it, without a word, so its
  `onPageFinished` comes then (`endsWithout`). A page that breaks off after it is there: `onPageFinished`, no error.
- A page that fails: started, `onReceivedError`, finished. `PageErrors` has Android's code and Chromium's name: WebKit says of every connection
  the proxy did not get only that it was lost, so the proxy is asked why (`PageProxy.failure`), then WebKit's own number is used. A
  certificate that is not good is `ERROR_FAILED_SSL_HANDSHAKE` with `net::ERR_CERT_...`, not `onReceivedSslError`.
- What a page's own requests come to is told by `_WKResourceLoadDelegate`, which is private; without it only what is said of the page itself is heard:
  `onLoadResource` for each, `onReceivedError` and `onReceivedHttpError` not for the main frame. A socket's failure is the page's alone.
- `history.pushState` and `replaceState`: `doUpdateVisitedHistory`, and `getUrl` follows. A move to a `#place`: `onPageFinished` too. For
  pages from the web and from files only; of a text's own moves nothing is heard. Where the page has no title its new address is said as one after that. All of it is read from `_committedURL`: WKWebView's `URL` is that of a link on its way.
- After the `onPageFinished` of a load that failed the app hears of WebView's own error page, as on a phone (WebView 159): `doUpdateVisitedHistory`,
  `onReceivedTitle`, `onPageCommitVisible` (`errorPage`). `loadUrl()` of the address that has just failed is a reload to it too; after `reload()`, back and
  forward the title is said only where the app had last heard another one. Its title is Chromium's translation for the default locale
  (`ErrorPage`, `webview-error-titles.tsv`, 82 languages of the version in `Mac.CHROMIUM`, the same words on Chromium's main in December 2026); a device reads its own once, when it starts the app. An app that loads something else from within
  these hears of that instead. Even if the next address fails at once, only the last load gets the error page: `fail` keeps the load number
  from before it posted the callbacks (`WebViewNavigationTest.aFallbackThatAlsoFailsHasItsOwnErrorPage`). Back from an error to a
  `pushState` entry in the document WebKit kept, `EV_PLACE` tells the app the entry's title again when it differs from the error title
  (`returningFromAnErrorRestoresTheTitleToTheApp`).
  Not done: the page itself is not drawn, `document.title` is the page before's, and `getTitle` is the address and not
  the page before's title until the error page is there. A link to a scheme nobody knows leaves the page (below), where a phone has the error page.
- After a failed load the page before is gone to the app, though WebKit still has it (`gone`): an address in it with a `#place` is loaded, not moved to.
- `file:` and `content:`: as a web address ("Files" below). A redirect to `content:` is `net::ERR_UNSAFE_REDIRECT`, after `shouldOverrideUrlLoading`; one to `file:` WebKit refuses itself, `net::ERR_FAILED` of the address asked for.
- Any other address: started, `onReceivedError`, finished (`ERROR_UNSUPPORTED_SCHEME`). The page stays; if it was still loading
  its own `onPageFinished` is not heard after that, as a device has its error page in that place. None of the codes was compared with a device.
- The user agent is an Android WebView's of the version the stand-in package has (`Mac.CHROMIUM`), with this device's Android version, model and build, "Mobile"
  on a phone, unless the app sets one. `WebSettings.getDefaultUserAgent` says the same.
- `evaluateJavascript` gives JSON as Chromium does (`undefined` is `null`; numbers in their shortest form). `loadData` decodes
  percent escapes and base64, and takes a charset in the MIME type.

## alert, confirm and prompt
`EV_DIALOG`, with a call that the page's script waits for (issue 1676). `SimWebView.dialog` asks `WebChromeClient` first (`onJsAlert`, `onJsConfirm`, `onJsPrompt`), which may
answer at once or later. If it returns false, the framework's own `JsDialogHelper` shows its AlertDialog; without a client, or an activity to show it in, the page's dialog is
cancelled. `answerBridge` takes the answer back, as for a `@JavascriptInterface` call: null is cancelled, else what was typed, or "".
- **Native side:** Linux keeps the `WebKitScriptDialog` (`webkit_script_dialog_ref`), a Mac the panel's completion handler, both in the table of bridge calls, so a view that is
  destroyed answers what is open. An answer for a call that is over does nothing.
- **Robolectric's shadows** of `JsResult` and `JsPromptResult` tell nobody of `cancel()`: `ShadowSimJsResult` is empty, so the framework's own code runs.
- **While one is open** the page's scripts stand still, and with them `evaluateJavascript`, input and pictures, so `settle` does not wait for the page.
- **A load of the app's cancels it** (`dismiss`), and those the page opens before that load has begun: WebKit would not begin it before the answer. The framework's AlertDialog stays on screen, and its answer is for nobody. Not a load that stays
  in the document (`within`: an entry of the same one, or a `#place`, but not one over a text): WebKit runs `popstate` before it tells of the move, so that dialog is the app's, and the move waits for its answer.
- The page WebKit keeps behind an error page asks nobody: its dialogs are cancelled (`gone`), as they would have the failed address.
- A tree asked for while one is open comes after the answer, and nothing waits for it before (`looking`).
- **The address** is the page's (a text's base address). On a Mac it is, but for a text, the one WebKit gives, which in `popstate` is already where the page has moved to; WebKitGTK gives where the view is going, but tells of the move first. For a frame it is the frame's on a Mac; WebKitGTK does not say which frame asked, so there it is the page's.
- `WebViewDialogsTest` (11 tests, only with `-e webview true`). Not compared with a device. The interpreter (`--engine art`) asks the client too, and dismisses what it leaves alone.

## Back and forward
`PageHistory` is the list (`canGoBack`, `goBack`, `copyBackForwardList`, `clearHistory`, `saveState`...). WebKit's own is not enough: it has no item for
`loadDataWithBaseURL`'s texts, which leaves it at the page before, nor for a load that failed, whose error page has an entry on a device.
- **An entry knows WebKit's item** by a number webview.m gives each (`numberOf`). `EV_COMMITTED` and `EV_PLACE` say which one WebKit is at, and whether the
  one said before has gone (`item`). `PageHistory.arrived` places the page by that: a known item is the page's own `history.back()` or something put in
  its own place (`location.replace`, `replaceState` keep the item); a new one comes after the current entry and ends what was ahead of it.
- **Going there** (`SimWebView.go`): to the item, while WebKit has it; else the text or the address is loaded again, and also from a text to any but the item WebKit is at
  (it took a `#place` of the page before for a move in that page, and the text stayed). It is a load of the app's like any
  other, so it is queued, stopped and replaced like one, and `target` is the entry it will take. Until it is there `goBack` counts from the target,
  as in Chromium: two at once go back two.
- **The app hears** of a load without `shouldOverrideUrlLoading`, but for a redirect. Over a `pushState` it is only `doUpdateVisitedHistory`, over a `#place`
  `onPageFinished` too (WebKit's type 3, and for the latter a type 0 after it, which `itemPlace` drops).
- **An answer to a form** is `net::ERR_CACHE_MISS`, a POST, as on a device for one that may not be cached; `reload()` then asks `onFormResubmission`. WebKit would post
  it again by itself, for the page's own `history.back()` as well: `policy` refuses that. What had been sent is not known after `restoreState` or a crash: then
  it stays that error. A `pushState` or `#place` within such a page is reached without a load (`Entry.document`),
  and from another page it is an ordinary address (`Entry.moved`).
- WebKit's page cache is off (`_setUsesPageCache:`): a page gone back to starts anew, as in a device's WebView, and WebKit scrolls it to where it was. A text, or an entry
  restored or failed, has no item and starts at the top.
- `saveState` writes addresses, titles and texts, not what forms had sent. `restoreState` loads the current entry. 50 entries at most, Chromium's number.

## AndroidX profiles
On the Mac's JVM provider `SupportLibGlue` lists `MULTI_PROFILE` and `MULTI_PROCESS_QUERY` together (issue 1524).
AndroidX checks the latter before accepting the former. WKWebView renders in another process. Linux and the
stand-in (including beam) list neither. `PROXY_OVERRIDE` and reverse bypass remain unsupported everywhere.

- `WebProfile` answers the store and profile boundaries. Only requesting profiles reads the app's
  `apksim-web-profiles` preferences. They map names to UUIDs for the cookie files. Default has no entry and
  uses the ordinary managers. A loaded profile cannot be deleted, even after its views are destroyed. A name
  from an earlier launch can be deleted before opening it. The library can keep its store handler across tests,
  so that handler resolves the app each time.
- `SimWebView.boundary` binds once, before a load, evaluation or profile query. Every replacement page uses
  the same profile. `Mac.prepare` queues a new non-persistent WKWebsiteDataStore and fills its cookies only
  at the first page. The native id is unique for the life of the process. An unknown id fails the page.
- Each store takes the current proxy, including the closed one, with failover off and the same DNS check.
  Opening the web checks every existing store again before changing the rules. No profile chooses its own
  route. `PageProxy` and its restrictions are shared. Cookie policy, fill completion and the network process
  identifier used to detect a lost jar belong to one store. Reset drops all of them.
- As for Default, cache and DOM storage are in WebKit for the run. A second view of the same profile can fetch
  a response that the first still has cached. WebStorage's management methods remain
  stand-ins. Geolocation grants and service worker settings are separate but do not control pages.
- `WebViewProviderTest` checks the boundaries and binding errors. `WebViewNetworkTest.profilesIsolateCookiesAndStorage`
  checks cookie headers, script and server changes, local storage and cache between four views of one mapped
  HTTPS origin. It skips providers without the feature. The Mac driver requires it and repeats the test with
  `--no-network` and an unmapped address. The two reset tests reuse a profile name and origin in one JVM.
  `webview-check.py` part `web` also opens the test app twice in one slot, checking different server cookies
  for Default and two named profiles after the process ends.

## Cookies
Each profile has one set of cookies: what it gives `CookieManager` is in its pages' requests, and a sign-in on a page is there for `getCookie`.
- **Before the first page** they are `ShadowSimCookieManager`'s list, so an app that only sets cookies starts no WebKit. `Mac.prepare` gives WebKit
  that list and the acceptance policy before creating a page, including Default. Another profile may already have opened the network, and
  even a text where `needsWeb` sees no request can send one. From then on a change goes to both, and reads ask WebKit first (`look`).
- **They are read each time**, as nothing in WebKit says that a page has changed them: an observer of its store hears of one change and never again. A read takes under
  1 ms and waits for 250 ms at most (`COOKIES_MS`), then the list as last seen answers and stderr says so. WebKit answers in the order it was asked, loads
  included, and its thread never calls into Java, so the app's main thread can wait for it. The same limit includes waiting for other views'
  rule lists or store setup (`whenReady`). Otherwise removal could miss a cookie set by a page. A read checks the store object before
  querying and again at completion, since reset reuses id zero for a new Default store.
- WebKit's network process has them in memory alone. When it has ended (`_networkProcessIdentifier`, private, is another), an empty answer is not taken for a
  sign-out: pages get the list as last seen, but for what they have set since. The first page after that may have gone without.
- A cookie WebKit does not take, one without a name, stays the app's alone (`notInPages`).
- To remove a cookie WebKit wants all of it: without `HttpOnly` it leaves such a one in place.
- **`setAcceptCookie(false)`** is about pages, as in Chromium: they send none and set none, while `setCookie` and `getCookie` go on. With WebKit's policy "disallow" those
  there are would still be sent, so they are taken out, and given back with `true`.
- **They last:** `flush()`, a page that has loaded and the app's end (`SlotDevice.flush`, not its check every 250 ms) write them to `apksim-cookies.tsv` (named profiles: `apksim-cookies-UUID.tsv`) in its data folder, those without a date too, as Android's
  WebView does.
- Callbacks come later, on the Looper of the thread that asked; without one it is an `IllegalStateException`.

`WebViewNetworkTest` has a script set a cookie and call the app at once, 2,000 times: `getCookie` had it each time, or on a busy Mac all but one or two. In a trial outside apksim 1 in 200 came too late
(WebKit's page process hands it on by itself), so that may happen on a Mac. On Linux it was far more often, and the setter waits now ("A script's cookie" in the Linux section).

## Posts, headers and files
- `postUrl` is a page's form that the app fills in: `nativePost` puts the request among `forms`, by a number no decision has, and the load is the
  one that sends a form again. So a reload asks `onFormResubmission`, going back is `ERR_CACHE_MISS`, and an error is a `POST`'s. One to the
  address of the page there is no reload. An address that is none of the web goes to `loadUrl`, which the framework sees to itself.
- `loadUrl`'s headers go on the request. As in Chromium they are kept by address (`SimWebView.headers`, the last 100 of the view), so `goBack()` and a load that is tried again send them, and
  `loadUrl` of the address without any forgets them, however the app writes it (`written`). By the address asked for: not where a redirect led, nor after `restoreState`. A new window the page opens has none. WebKit's own `reload` sends them by itself, but its list does not: an entry with headers is loaded, not gone to,
  so what was typed there is lost, and the page's own `history.forward()` has nothing. `User-Agent` stays the settings', and NUL, CR or LF is an `IllegalArgumentException`.
- **They stay on their site.** WebKit sends them along wherever a redirect leads, a sign-in's token too; Chromium drops them on another site. So
  that redirect, once the app has let it go, is refused and its address loaded without them (`leaves:`). It takes the place of the load as any
  second one does ("One load at a time"), and Java hears of one load. `thereWith` has the same for the app's `reload()`: a session may have ended since, whose
  server then redirects to a sign-in elsewhere. For a page's own `location.reload()` WebKit sends none. https and http are one site, as in Chromium. A site is what `_CFHostIsDomainTopLevel` (private, Apple's list of public
  suffixes) leaves of a host's name; without it, the host.
- A file is known by its response, which is refused. A page's own link to one is asked about first, as any. `<a download>` is no navigation: It
  becomes a `WKDownload`: of the web by a request of its own (`fetches:`), as WebKit drops the click's when the same script goes on to another page, and after Java has opened the web where
  that is closed yet (`GOES_FILE`); for `blob:` and `data:` WebKit's own, which such a script does lose. It is ended as soon as its response says what it is. Nothing is saved: a device leaves that to the app too. The
  listener is called once the page is back in its place, so `getUrl` is the page's. The size is the server's `Content-Length`, -1 without. A server's error to `<a download>` is not heard.
  With no listener a line on stderr says so, once for each address.

## Files
- **Who reads them.** WebKit gives `file:` and `content:` to a handler of ours, `PageTasks`, and does not read the Mac's disk for them (but for the video of an allowed file, below). It takes none for a
  scheme it loads itself, and asks its own class which those are: that says no for `file:` (`filesAreTheApps`). Each request is an `EV_TASK`, answered by `PageFiles`
  on threads of its own (`apksim-webview-io-N`), as a provider may take its time. At most 8 pieces of 64 KB of one file are on their way to WebKit.
- `file:///android_asset/` and `file:///android_res/TYPE/NAME` are always there. Other files need `setAllowFileAccess`, off by default for an app that targets
  Android 11 or later, and `content:` `setAllowContentAccess`, on by default. The app's own file calls read them, so `/sdcard` is the device's. Robolectric's settings
  allow all of it, so `SimWebView` sets those defaults.
- None there is `ERROR_UNKNOWN` with `net::ERR_FILE_NOT_FOUND`, not allowed `net::ERR_ACCESS_DENIED`. For a part of a page `onReceivedError` too, not for the main frame.
- The type goes by the name, else by how the file begins. A page that does not say its encoding has the settings' (`setDefaultTextEncodingName`, UTF-8), one from the web too.
- **Whose they are.** A page from a file, or a text with such a base, may show them; a page of the web's may not, and its link to one does nothing, without a word.
  WebKit does so for `file:`. For `content:`, an address like any to it, `policy` and `PageTasks` do, by the frame that asks.
- **Texts with another base** (`loadDataWithBaseURL` with `http:`, `https:`, `about:blank` or a scheme of the app's) may show, frame and link to them too, on a phone and here: `AwContents.loadUrl` says so on purpose. `loadData` and a `data:` base
  may not. WebKit refuses such a page `file:` before it asks anybody, and what tells it otherwise (`_setCORSDisablingPatterns:`) holds for the whole process and for good: tried, a server's page after a text had the app's files, and a worker read them.
  So `PageTexts` writes `apksim-file:` for `file:` in the text's tags and style sheets, not in what it says nor in its scripts, and `webview.m` (`urlString`, `frameOrigin`) and `PageScripts` say `file:` of it again to Java and the app, a message listener's rule `file://` too. In `svg` and `math` a tag that ends in `/>` has nothing in it, as in XML, and in the HTML inside them (`foreignObject`, `mi`) it only begins. To WebKit that is another site's: the page
  shows it, and `fetch`, `XMLHttpRequest`, a worker and a canvas read nothing. `textMayShow` gives it, and `content:`, to the text's own frame and to a frame the text sends there (`sends:to:`), not to somebody else's in it nor to the page before or after.
  WebKit's memory asks nobody, so these answers are `no-store`, and so are those to a file in the text's frames and, for any page, those to `content:`. A link's page is loaded by Java, by its own address (`GOES_TEXT`).
  They hold for the text as the app loads it. By `reload()`, back, forward and `restoreState` it comes without them, as on a phone (WebView 159): nothing shown, asked or gone to, and no error. A `reload()` before the text has been there keeps them, and so does a text with a
  file's base, always (`files` of `nativeLoad`). Both engines do this with the same code (`SimWebView.load`, ART's `Web.loadNative`).
- **What a page's scripts may read.** On a Mac WebKit lets a page from a file show only what is on the same disk volume, by `stat` in the page's own process, and `/android_asset` is on none: no picture,
  script or link worked. Only universal access is looked at before that, so each view has it (`create`), and `PageScripts.NO_READING` takes from the page what a device does not give: `fetch` and
  `XMLHttpRequest` of a file or content fail, unless the app calls `setAllowFileAccessFromFileURLs` or `setAllowUniversalAccessFromFileURLs`. A server's answer that a device would
  keep from the script (no `Access-Control-Allow-Origin`) is read all the same, and a line on stderr says so.
- Video and audio: a request with `Range` gets its part, which the Mac's media system wants, so `content:` plays. A `file:` address it opens itself: it asks
  for the first piece, takes the answer for an error (4), and a page from assets has no video. Seen to work: a page that is itself an allowed file, whose
  video WebKit reads from the disk without asking us (nothing is heard of it), and a `blob:` that a script made of the file.
- The first page from a file opens the web, as its parts may be there.

## Requests the app answers
`shouldInterceptRequest` (`PageRequests`, `SimWebView.intercept`), either form of it. WebKit has no such question for http(s). The proxy reads the requests in its place
(network.md "Read, once somebody asks"), from the first page of a client whose class has such a method of its own (`asks`) until the test's reset. An app without one is as before: a pipe, HTTP/2.
A client with a public method that names a class the app lacks counts as having one: the JVM resolves the types of all public methods to answer, and throws
(`aClientMayNameAClassTheAppLacks`). An object given to `addJavascriptInterface` may be of such a class too: its methods are then read in the DEX file
(`AnnotatedMethods`, `anObjectMayNameAClassTheAppLacks`). A method that a class (of the framework too) or a lower interface overrides in public without the annotation is not one of them. One that itself takes or gives the missing class is not offered to the page, and the log says so.
Such a list is made again once the files on the app's path have changed: a dynamic feature may bring the class (`aMethodWhoseClassComesLaterIsThereThen`).
- **Whose request it is:** all pages share the one proxy, so each view's rule list has one more rule, which puts the header `X-Apksim-View` with the view's random number on every request
  (`modify-headers`, whose patterns `_setActiveContentRuleListActionPatterns:` allows; private). Workers, `srcdoc` frames and synchronous requests have it as well. The proxy takes it out again.
  `PageRequests` checks that the marked view belongs to the connection's profile before calling its client.
  For localhost, `PageHandled` takes the profile from the view and keeps it on redirects and downloads.
  Two kinds have none: a WebSocket, which is not asked about, and the `OPTIONS` before a request to another site. The latter goes to the only
  view in the connection's profile, or one in that profile that asks and is at that `Origin`. Two views of one origin in the same profile
  are still indistinguishable for that preflight. `WebViewInterceptTest.eachViewAsksItsOwnClient` gives two profiles different allowed headers.
  The compile costs 7 to 14 ms, once a view that asks. A client that comes when its page is there already gets the mark into that page (`_updateWebpagePreferences:`, private). So that no page is without one, a view
  that asks opens the web with its first load, whatever that is.
- **Who else sees the mark:** a host whose TLS is relayed because it is on WebKit's https-only list, as nobody can take it out there: a random number of this run and the view's. Not localhost, this Mac's own addresses,
  IPv6 addresses and names with an underscore, for which a rule leaves it off.
- **What the app sees:** address (with the '#' of a page's own load), method, main frame, gesture, and the headers but for `Host`, `Cookie`, `Accept-Encoding`, `Accept-Language`, `Priority` and `Sec-Fetch-*`, which
  Chromium adds after it has asked. A device also gives `sec-ch-ua` and its like, which WebKit has not. `Upgrade-Insecure-Requests` is put in for a page, as WebKit sends none for the app's loads. The body of a POST is not there, as on a device.
- **On threads of its own** (`PageFiles.pool`), one a request, so a slow answer holds up no other and may wait for the main thread. An exception is thrown again on the main thread: the app's crash.
- **What it answers:** status, reason, headers, type and a stream, which is read as the page takes it and closed when the page goes. No stream is a 404 to the page and
  `onReceivedError(-1, "There was a network error.")`. Of a `Range` only the beginning counts: that much of the stream is skipped, and all the rest comes; the status and headers stay the app's, 200 or 206 with a `Content-Range` (Capacitor's, over the whole file).
  Where a part begins after 0, a stream with nothing from there is an error, so on a device an app that cuts the part itself mostly has none but the first. Not so for the Mac's media player (told by its `X-Playback-Session-Id`), which plays only a
  206 with `Content-Range`: there the length has to be known, so a stream that does not say it is read first, up to 64 MB (an app's own `Content-Range` says it too, and then a longer one plays as well). That player also asks for more parts than a device's (`bytes=0-1` first), so a stream already skipped, or cut, to the part its `Content-Range` names is taken as it is there. One of 64 MB or more that does not say its length cannot be told from the whole file, and is taken for that.
- **Null:** the server's, and `onLoadResource` comes then. For what the app has answered it does not come, as in Chromium's source.
- `file:` is asked about first, but not at all without `setAllowFileAccess(true)`; `file:///android_asset/`, `android_res` and `content:` only where there is nothing, and `onLoadResource` too is said of these only then (`PageFiles.unasked`), as on a phone. Of `content:` that is denied nothing is said for a part, on a phone neither.
- While requests are read a page has HTTP/1.1 and six connections a host.

### An app's own pages at localhost
Capacitor and Cordova have their pages at `https://localhost/` or `http://localhost/`, where no server is. WebKit goes there without asking any proxy, so nobody would hear of the request. A view about to load such an address
(no port, or the scheme's own) for a client that asks gets a new WKWebView with a `WKURLSchemeHandler` for that scheme (`SimWebView.handles` and `renew`, webview.m `WebTasks`): WebKit refuses one for a scheme it loads itself, but asks
`handlesURLScheme:`, which says no only while such a view is made. `PageHandled` then asks the app as above and gives the answer to the task.
- **It is for the scheme, not the host:** everything of it in that view comes here, and what the app leaves is fetched in Java (`net/PageFetch`, network.md). Other views load as ever. So does this one again once the app loads an address elsewhere, or a text; where the
  page goes by itself, and back and forward, it stays, unless it goes to localhost from a view that leaves nothing to us yet (a splash screen's script): `policy` makes that a load of its own, as for a new window, so `location.replace()` adds to the list there.
  The list of the view before is kept (`PageHistory`), by address; `sessionStorage`, scroll positions and moves by `pushState` are not.
- **The page before stays until the next one is there** (`arriving`, `arrive`, `dropArriving`): both WKWebViews are alive meanwhile, scripts and touches go to the old one, and a load that ends as a file, a 204, by `stopLoading()` or with an error leaves it as it was.
  Only the old one takes pictures until the new one commits. Both would otherwise write to the same back bitmap.
  While the other is on its way the old one cannot go anywhere itself. A client set after `loadUrl` in the same turn has the load begun again for it (`setWebViewClient`).
- **A file** as the page itself is told of (`EV_DOWNLOAD`) before the load's end (`EV_ERROR`), after which nothing of that view arrives any more; the app hears of it after both.
- **Redirects** are followed here: `_willPerformRedirection:newRequest:completionHandler:` (private) has WebKit ask about a page's way as about any. For another origin `Authorization` goes and `Referer` is its origin alone;
  a POST that becomes a GET loses its body and `Content-*`. For another site WebKit may start the request anew in another process: `PageProxy.ledTo` then knows that the app is not to be asked. 20 at most.
- **Blob, File and FormData** bodies WebKit does not hand over. `PageScripts.BODIES` has fetch, XMLHttpRequest and `sendBeacon` read them into bytes first. A form or worker that posts files all the same is refused with a line on stderr; a Blob from a worker,
  or by a synchronous XMLHttpRequest, arrives empty, and a beacon with one is lost while the page goes. A beacon of more than 64 KB
  is refused (false), as by the browser. An `abort()` before the bytes are read is heard as after `send()`. A retry in `onabort` starts a new request.
- `_WKResourceLoadDelegate` hears nothing of these: webview.m tells of HTTP errors and failed parts, `intercept` or `leaves` of `onLoadResource`. `<a download>` of such an address is looked at in Java too (`EV_FETCH`), as WebKit's own download would go there itself.
- **Not yet:** cookies (none are sent or kept for what comes this way, `document.cookie` works), the question before a request to another site (it is sent without one; the answer's CORS headers count as ever), kept connections. Under `--no-network` and without
  the permission a page at localhost is refused as before, as this lets WebKit's rules through for the scheme. Service workers are off in such a view: one would go past the handler. A page at localhost behind a text's base URL has its parts by the old way.
- As on a device the app is not asked about where a server's redirect leads, localhost included. WebKit gets the resolved address directly, as NSURL would escape `|` and braces in a query.
- A program of this Mac's own at port 443 or 80 is asked for what the app leaves, at 127.0.0.1 and then ::1.

`PageHandled` passes each read straight to WebKit. A second buffer would wait for the next chunk or gzip block with the first event still in hand.
Only an answer without a content type needs a look at the first 16 bytes, which may come in several reads.
It closes an app's stream once when it finishes. Cancelling a fetch closes a server connection straight away. An app's own blocked read has to return first, as on the device.

`WebViewLocalhostTest` (18 tests) says the same on the API 36 emulator. `WebViewInterceptTest` was run on an API 36 emulator as well (WebView 133, 2026-12-23), and what it says there is what is written above. What differs: a device asks about `data:` too,
gives a page the first of a stream only once it has some of it (1 byte was not enough, 4,096 were), cannot seek in a video that the app answers, and says no `onPageFinished` of a page whose answer had no stream.

## The tree
`PageTree` is the WebView's `AccessibilityNodeProvider`, so `nodes`, `ui`, `tap-text`, `uiautomator dump`, UiAutomation and `screenreader` have the page's
elements without knowing of pages. It was one empty view before.
- *Who makes it*: `PageScripts.TREE`, a walk over the document in the world of our own scripts (`Mac.evaluate(..., watch)`), which a page cannot see or
  change, at most 5000 elements. Same-origin frames and open shadow roots are in it. WebKit's own accessibility tree was not used: it is asked across processes, element
  by element, and its roles are the Mac's.
- A closed `<details>` is walked for its first `<summary>` and the elements `checkVisibility()` says are drawn; its bare
  text is left out. macOS 15's WebKit appears to give that text boxes (inferred from the release package check on
  `macos-15`, which passed on macOS 26). Text the page's CSS forces visible there is not told.
- Before the tree crosses to Java, the page limits its strings to 65,536 UTF-16 code units each and 1,048,576 in all,
  apart from the fixed class, role and input type names. A cut leaves a surrogate pair whole. An id or URL that does not fit is omitted.
  These limits bound the text transferred, not the size of the DOM or the work of computing a label.
- *The rules are Chromium's for Android*, as a device with a screen reader has them: the class by role, an element that only groups is left out unless it has an id,
  a name or something to do; the HTML id is the resource name; a password's text is bullets; a text field's label is its hint, a link's its description. What is scrolled out
  of view is there with no area (`AccessibilityNodeInfo.offscreen` in its extras). Read from Chromium's sources, and one page was compared with a recording from a device.
  `Nodes.Node.onScreen` checks that extra as well as `isVisibleToUser` for selectors, audits, journeys, screen reader labels and both forms of `nodes`.
  A `display: contents` wrapper has no box to clip its children, even with `overflow: hidden`.
  A wrapper with no area takes the union of its visible children's clipped boxes. Otherwise the crawler would skip the
  whole subtree. Part `screen` checks nested wrappers, a link below the fold and that a paragraph there is not read with its visible group.
  UiAutomation still receives the node so it can scroll it into view.
- *When*: nothing runs in a page until somebody reads the screen. After that the page says once that it has changed (a `MutationObserver`), and is walked again at the next reading.
  A control command waits (`LateTrees.waking`) for the page to have taken the input before it, then for a tree not older than 100 ms, 1 s at most. A test's reading does not
  wait, as on a device: it gets the last tree and asks for the next.
- *UiAutomator's waits*: the page is another process, and a test's clock jumps. A wait of 10 s passed in 0.3 s, before the first page of a run had
  loaded. While a page loads, draws, takes an input or tells its tree (`UiaWorkers.pageBusy`), the sleep between two looks therefore lasts in real time too, at most its own length,
  with `--uia classic` as well. A test's own loop with `SystemClock.sleep` has to give real time itself.
- *Actions*: click, focus, set text (with `input` and `change`), selection, scroll, show on screen, expand and collapse, by the element's number in the page. A number is never used
  again by a later page, so a node kept from the page before does nothing. A click gives the page user activation, even after a swipe.
  Only a finger's end needs `own()`, which lives in the page's world and knows nothing of accessibility clicks in the client world.
- One element that throws is left out and its children stay: a form's fields hide the form's own properties (a field named `title` is `form.title`), which took the tree of a
  whole site. `inside` uses the DOM getters directly so fields named `childNodes` or `shadowRoot` cannot break that fallback.
- An `input` of type `password` is always a text field with bullets, even with `contenteditable` or an ARIA role that would
  expose its value as text or a number. `WebViewTreeTest` (12 tests, only with `-e webview true`), in part `tests` of `webview-check.py`.
- Autofill skips the WebView's provider and visits native children added by the app. `autofill fill` still waits for Flutter, but never for a page.
  Part `cost` checks that a native field inside the WebView is filled (`?login=child`) and the first `PageTree$Node` comes
  only with a later `nodes` command. Part `screen` checks that
  only the app's form is filled and submitted when the page above it uses the same labels (`apksim://webview?login`).

## Not done
- A text with another base than a file's ("Files"): a file that its script asks for (`img.src = 'file:///android_asset/…'`) is not shown, nor one that a style sheet of the assets or a page of theirs in a frame names in full, a `<meta refresh>`, a form or a `srcdoc` frame leads to; a tag that ends an `svg` or `math` by itself (a `<div>` in one) is not looked for; a script that reads `img.src` or `innerHTML` back finds `apksim-file:`, and of a `fetch` that fails the app hears no
  `onReceivedError`, as it does on a phone. On Linux (WebKitGTK) such a text shows no files at all.
- `<video>` and `<audio>` from `file:///android_asset/` and `android_res` ("Files").
- A page from a file may do more than on a device: `import` a module from a file, start a `Worker` from one, reach into its frames, and send another site any request without asking it first.
- A page cannot go to a `data:` address in its main frame: WebKit itself refuses it after the decision. The app hears
  `shouldOverrideUrlLoading` and `onPageFinished`, no error; what a device does was not compared.
- Without a `WebViewClient` a page's own navigation starts no other app, as it would on a device.
- `isReload` is false for a page that reloads itself (`location.reload()`).
- `shouldInterceptRequest` for localhost with a port or without a network, this Mac's own addresses, IPv6 literals, https names with an underscore and HSTS-preloaded hosts: known gap `webview-network`, at the first such request of a client that has such a method. `X-Requested-With` is not sent.
- `ServiceWorkerController`'s client is never asked (said once): a service worker's requests are asked of the page's view. Its settings change nothing.
- Algorithmic darkening is kept and read back, but WebKit has nothing that darkens a page without a dark theme of its own. A page that has one gets it by the app's theme (`SimWebView.dark`).
- `setBlockNetworkLoads(true)` of a view's settings holds back the page's icon and nothing else.
- A page's icon: a page's content security policy is not looked at (a phone asks for none that `img-src` refuses), one a script puts in later is not asked for, nor one with a `file:` address, no cookies go with it, and `onReceivedTouchIconUrl` is never called.
- `loadUrl("javascript:'text'")` does not put the text in the page's place, and `loadUrl("javascript:1")` on a new view goes nowhere, where a phone tries `http://javascript:1/`.
- `setBlockNetworkLoads(false)` of a view's settings does not throw in an app without the `INTERNET` permission, as an API 37 emulator's does.
- Back and forward: an answer to a form is never shown from a cache, and a page's own `history.back()` to one does nothing. A page's `history.back()` goes by
  WebKit's list, so it passes over texts and failed pages; `history.length` counts none of them either. Entries a page left without a touch are not
  skipped: on a phone `canGoBack()` and `canGoBackOrForward(-1)` are false after a link that a script clicked, with the entry in the list, and true after a `loadUrl`. Moves within a text, and of a frame, are not entries. WebKit's list is in the order pages came: after a restored entry was gone back to,
  the page's own `history.back()` may lead to one ahead of it. Only the entries without a touch were compared with a phone.
- On macOS 15 (15.8.3) WebKit's list loses pages after a text's `#place`: with a text loaded over an item, then `#place`, then
  `about:blank`, the last two each took the place of the one before, and so did what came next. macOS 26.1 keeps the place and what
  follows. Without the `#place` both replace. A page's own `history.back()` then goes past them, to a `blob:` that is gone in one
  case (`net::ERR_FAILED`). Seen in a plain WKWebView as well, so nothing here causes it. A page with an address in between ends it.
- A `Secure` cookie of `http://localhost` is there for `getCookie`, as in Chromium, but WebKit sends it to `https:` only.
- `setAcceptThirdPartyCookies` does nothing: WebKit keeps cookies of others from a page, as Android does by default, and can be told otherwise only for all
  pages at once. A cookie that does not say `SameSite` goes along from other sites; Chromium takes it for `Lax` in an app that targets Android 12.
- `onReceivedSslError`, `onReceivedHttpAuthRequest`, `onCreateWindow` are never called. The app's `network_security_config` does not hold for pages, nor for its
  own sockets.
- A server that leaves out an intermediate certificate fails, as the JDK fetches none; Chromium does.
- This Mac's own addresses are not seen by the proxy: they are not recorded, shaped or taken offline. An address with a port browsers do not go to
  (`http://127.0.0.1:1/`) shows about:blank and no error.
- Known gap `webview-input`: pickers for date, time, colour and files, pinch zoom, and selecting text with a long press (no handles,
  no copy and paste menu). `beforeunload`: `webview-dialogs`; `WebChromeClient.onJsBeforeUnload` is never called.
- Arguments of a `@JavascriptInterface` method are converted more kindly than Chromium is known to (`JsBridge.toJava`): `'2'`
  for an `int` is 2, where Chromium gives 0, and `undefined` for a `String` is null, where it gives `"undefined"`. That is
  from what is known of Chromium's code: compare with a device before changing it.
- A view that was never in a window but was measured and laid out has a picture too (an app that draws a receipt by
  itself), but a moment after `onPageFinished`: drawn within that call it is still empty.
- Touch and pointer events of a finger, and the `keydown` and `keyup` 229 around an input method's text, are not trusted here, though they are on a phone: a page that asks `isTrusted` of them sees it, and WebKit lets no script change it. A second tap is a click of
  its own, not `dblclick`. `matchMedia('(pointer: coarse)')` and `hover` answer for a Mac's mouse.
- A frame of another origin gets the click and the keys, not the touch events, and nothing scrolls in it by a drag.
- The tree ("The tree"): what is in a frame of another origin (the frame itself is there, empty), text of CSS `::before` and `::after`, list markers, tables' rows and columns
  (`CollectionInfo`), a page's live regions as events, and a click listener added by script on an element that says nothing of it. Compared with a device
  for one page only.
- An input method's `setSelection` does nothing in a `contenteditable`.
- No console messages, find, zoom or `WebMessagePort` connection to a page.
- The `android.software.webview` feature is still absent.
- WebKit is not Chromium: what a page can use and how it measures text differ. The viewport `meta` tag is ignored. The page's
  language (`Accept-Language` too), time zone and clock are the Mac's, not the simulated device's.
- `beam` (and Linux images built with `--build-arg ENABLE_WEBVIEW=0`): the stand-in.
- On Linux, `<video>` with H.264 inside a WebView does not play in the published image because Ubuntu's GStreamer H.264 plugins (`gstreamer1.0-libav`, `gstreamer1.0-plugins-bad`) pull in GPL/HEVC packages that the published image intentionally omits.
- Not checked: beside an emulator (so neither what `wrap_content` does to `100vh`, which is from what is known of Chromium), in a visible window, in `apksim os`, on an Intel Mac, on macOS 14, in a signed release.

## Linux (WebKitGTK 4.1)
In the Linux Docker image (`docker/Dockerfile`, `ARG ENABLE_WEBVIEW=1`), `SimRunner` enables `WebViewShadows` whenever `work/runtime/libwebview.so` is present (and not `beamSandbox` or `-Dapksim.webview=false`). `libwebview.so` is compiled from `native/linux/webview_linux.c` against GTK 3 + WebKitGTK 4.1 (`libwebkit2gtk-4.1-0`), paired with a WebProcess extension `work/runtime/webview-ext/libwebview_ext.so` (`native/linux/webview_ext_linux.c`). Both are built with `-fvisibility=hidden` and checked at image build time to export only the 38 `Java_dev_apksim_webview_Mac_native*` JNI entry points (`libwebview.so`) and `webkit_web_extension_initialize_with_user_data` (`libwebview_ext.so`), and import no `setlocale` (`gtk_disable_setlocale()` is called before `gtk_init_check()`). WebKitGTK runs with `WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1` inside the container (bubblewrap is unavailable in unprivileged containers), relying on the container boundary for isolation.

- **The app's own loads** are told from the page's by `is_app_load`, as WebKitGTK gives a navigation no identity: a commit ends it. An earlier load's commit can arrive after the app has issued the next, before WebKit asks about that one, which the app was then asked about (`asked` in `shouldOverrideUrlLoading`; main, 2026-12-29). So `app_undecided` keeps the flag until the question for the latest address has come. `WebViewNavigationTest#aLoadAsAnotherEndsIsStillTheAppsOwn` failed in 9 of 10 runs without it (arm64, `--cpus 1.5`) and passed 25 of 25 with it. Not covered: the earlier load asked about the same address arriving after the later one was issued. An address that WebKit rewrites (an explicit `:80`, capitals in the host) never matches, so its commit leaves `is_app_load` set until the next navigation that resets it; page navigations are still asked.
- **Lazy Xvfb & thread:** If `DISPLAY` is unset when an app first loads a non-blank page or evaluates JS, `webview_linux.c` spawns a private `Xvfb -displayfd` child with `PR_SET_PDEATHSIG(SIGTERM)` so the kernel terminates Xvfb automatically on process exit (never `atexit(kill)`, which would trigger libX11's `XIOError` during `System.exit(0)`). All GTK and WebKitGTK calls run on one `apksim-webview-gtk` thread; JNI calls marshal work via `g_idle_add` and push events back to `nativeNextEvent`.
  Xvfb writes the number and newline separately. A single read can get just the digits, then closing the pipe
  makes the server's newline fail with EPIPE and Xvfb exits. Delaying the real server between writes reproduced
  the blank page and missing callbacks in the Linux image. Read through the newline. The two reads share 3 s
  under the main thread's 5 s watchdog, reserving 750 ms for a retry if the first child stalls. On failure report
  the stage and the last 2 KiB of Xvfb's stderr, reap the child and try once more if time remains. Keep stdout
  free for instrumentation results. An existing DISPLAY is the caller's and is never replaced.
- **When the page stays.** A page that tries to replace itself with a `data:` address (`do_decide_ready`) and a
  main-frame load that ends in a download (`on_load_failed`) both need a picture after cancellation, as in
  `expect_start_cb`. `SimWebView.endsWithout` clears `loading`, but only the picture clears `undrawn`. Without
  `force_frame`, identical pixels were dropped and `settle` kept waiting. `aPageThatChangesItsMindSettles` and
  `aLoadWithoutAPageLeavesTheOneThereIs` wait for the first picture before navigating so a late one cannot hide this.
- **Isolated world & extension (`webview_ext_linux.c`):** Hosts one persistent `WebKitScriptWorld` (`g_watch_world`), injects `PageScripts.WATCH` and a `__apksimPost` -> `WebKitUserMessage("page")` bridge into every frame via `window-object-cleared`, rewrites subresource `file://` requests to `apksim-file://` while keeping `file://` as `location.href` for main-frame loads, tags HTTP/HTTPS requests with `X-Apksim-View` via a per-process `<rules_dir>/mark-<page_id>`, strips `X-Apksim-Post` on redirects and non-document requests, evaluates scripts via `WebKitUserMessage("eval")` without forcing user activation, and classifies iframes, `<a download>`, and POST forms (only on form submissions, using `getAttribute` and checking form `target` against named frames) via `WebKitUserMessage("is-subframe")`.
- **A script's cookie** is with the network process when `document.cookie = ` returns (issue 1677), as in Chromium. WebKit only queues it: seen with `strace`, a thread of the page's
  process sends it to the network process while the main thread sends the next `prompt()` (the bridge) to the app's, sometimes first, and then the app's
  question for the cookies is there before the cookie. Before, 2 to 13 of 2,000 calls of a @JavascriptInterface came too early (4 busy cores, x86-64), up to 129 with the
  libraries of the 0.111.0 image, and some `evaluateJavascript` callbacks and alerts. Now none of any, in 10 runs of 2,500 calls, 500 callbacks and 500 alerts.
  - `COOKIE_SET` in the extension puts a Proxy over the property's setter in each frame's own world, before its scripts run. After the setter it asks for the size of a new `Blob`:
    WebKit asks the network process that, synchronously and over the same connection, so the answer comes after the cookie is in. Reading `document.cookie` or
    `navigator.cookieEnabled` is no such question (answered in the page's process; as many came late).
  - The setter is the place because every way to tell the app something comes after it, and a call of the app costs nothing more. Asked at each call instead, a loop of 20,000 calls
    went from 0.2 to 3 ms each: WebKit looks at every Blob that is not collected yet whenever a dialog opens.
  - **Cost:** 0.13 ms for a write (1 to 3 us before). 5,000 writes in one go make a bridge call after them take 0.8 ms instead of 0.05 until they are collected, some seconds later.
  - **No deadlock:** the network process waits for neither the page nor the app, and the app waits for nobody here. Killed in the middle of 20,000 writes, WebKit starts another and the
    script goes on; stopped for 2 s, the one write took 2 s.
  - Not done: the same on a Mac, where 1 or 2 of 2,000 come late (issue 1797). `cookieStore.set` is as it was: its promise is for that. ART has no WebView on Linux.
  - `WebViewPageTest#aScriptsCookieIsThereForWhatThePageSaysNext` and `#aPageFindsTheCookiePropertyAsItIs` run in CI; the one in `WebViewNetworkTest` needs the fixture's servers.
- **Network & SOCKS5 (`PageProxy` / `PageReader`):** Before `nativeOpen`, a content filter blocks `^https?:` and `^wss?:` and a dead SOCKS5 proxy (`127.0.0.1:1`) prevents any leak. After `nativeOpen`, `WebKitNetworkProxySettings` routes all HTTP/HTTPS/WS/WSS traffic through `PageProxy` via authenticated RFC 1928/1929 SOCKS5 (`Conn.socks`), preserving HTTP/2 unless `shouldInterceptRequest` or an armed POST requires `PageReader`. Relayed unverified TLS is disabled on `Conn.socks` because WebKitGTK ignores TLS errors and relies on `PageProxy` to verify every upstream certificate. Because SOCKS5 proxies `localhost` directly through `PageProxy`, `SimWebView.handles()` returns `Set.of()` on Linux (`PageHandled` is not needed for `localhost`, and `PageReader` sends `Connection: close` on Linux `localhost` answers to avoid libsoup 3 hanging on a TCP RST of a reused keep-alive TLS socket). `WebView.postUrl` and form resubmissions arm a one-time origin-bound body in `PageProxy` right before `nativeLoad` (closing open H2 SOCKS5 pipes to the POST's target host:port and retiring others with GOAWAY so the load enters `PageReader`) and pass `X-Apksim-Post: <proxy_password>:<form_id>`, which `PageReader` strips, validates, and rewrites into a real HTTP `POST` (stripped on redirects including 307/308, so 307/308 redirects after `postUrl` drop the body). `on_local_scheme` checks the top document's scheme and any `Referer` header for `content://` and `apksim-file://` subresources (`WebKitURISchemeRequest` in WebKitGTK 4.1 does not expose the requesting `WebKitFrame` or `WebKitSecurityOrigin`, so a `referrerpolicy="no-referrer"` web iframe inside a local `file://` page is not distinguishable from its parent local document).
- **Input & dialogs:** Taps run `PageScripts.PAGE` touch events via `WebKitUserMessage("eval")` followed by a trusted `XTest` mouse click synchronized on `button-release-event` (temporarily growing `wrap_content` windows around the click and restoring `apply_size` before measurement). Native GTK `run-file-chooser`, `run-color-chooser`, and `context-menu` signals are cancelled/suppressed so no modal GTK window ever appears on Xvfb.
- **Verification (arm64 Linux image, 2026-12):** 199/199 non-video tests pass across all 8 WebView androidTest suites (`WebViewPageTest` 28/28, `WebViewProviderTest` 3/3, `WebViewNavigationTest` 25/25, `WebViewInputTest` 45/45 including `wrap_content` tap, `WebViewNetworkTest` 58/58, `WebViewFilesTest` 8/8 non-video, `WebViewInterceptTest` 15/15 non-video, `WebViewLocalhostTest` 17/17 non-video), plus `PageProxyCheck` on Linux, `known-gaps-check.py`, `apksim://webview` screenshot pixel check (`ci-smoke.sh`), and 7 suites (`WebViewPageTest`, `WebViewProviderTest`, `WebViewNavigationTest`, `WebViewInputTest`, `WebViewFilesTest`, `WebViewInterceptTest`, `WebViewLocalhostTest`) in `ci-tests.sh`. Image delta: ~115 MB compressed (`~680 MB` vs `~565 MB` with `ENABLE_WEBVIEW=0`).

## Checks and costs
`scripts/webview-check.py` (a Mac with somebody logged in; `skipped` elsewhere, so CI does not run it), over
`WebViewPageTest` (30 tests, only with `-e webview true`), `WebViewInputTest` (67, the same), `WebViewNavigationTest` (34, the same),
`WebViewInterceptTest` (24, the same), `WebViewMessageListenerTest` (17, the same), `WebViewLocalhostTest` (18, the same), `WebViewTreeTest` (12, the same), `WebViewNetworkTest` (65, with `-e webviewWeb PORT` and the servers of `scripts/webview-fixture.py`, on this machine) and the
test app's screen `apksim://webview`. The lines the stand-in and the pages say: `known-gaps-check.py`.

A page from memory is there at once, so 8 of `WebViewNavigationTest`'s cases need pages that take their time: with
`--jvm -Dapksim.webview.testPages=true` (and `-e webviewSlow true`) webview.m answers `apksim-test:` addresses itself (`TestPages`: a page
after N ms, a redirect, one that never answers, one that ends the page's process), and says on stderr each address that the Mac's Safe
Browsing is asked about. No network is used. Part `slow` runs them, and `settle` behind a tapped link.

Measured on one Mac (macOS 26.1, 2026-12-22), 822x1782:
- A page adds 17 to 21 MB to the app's process at rest, beside another screen of the test app (91 to 95 MB; six launches,
  three of them warm; the roadmap's budget is 40). 5 MB of that is the picture; a second one, for a page that changes, goes after a second. WebKit's own processes
  hold about 32 MB more (page 16, GPU 11, network 5) and end with the app.
- `noSharingServices`: WebKit's first page asks AppKit for the Mac's sharing services, and AppKit draws their icons. In about
  every other run that left 10 MB more in the process for good (118 to 131 MB in all, 8 runs; 111 to 119 since, 10 runs). Only a
  question from a background queue, as WebKit's is, is answered "none": the window's own share menu asks on the main thread
  (not checked in a window).
  A malloc flush after the page went still changed nothing and was not kept.
- The first page in a process takes ~0.6 s to load (probe: AppKit 0.1 s, the view 0.2 s, the load 0.3 s). `settle` answers
  about 0.5 s after the screen was opened (2.1 s until the second bitmap went by `EV_STILL`).
- An app that opens a hidden WebView on a web page as it starts (the test app with that line in `onCreate`, the page from this machine; cold, 5
  launches each, 2026-12-23): before, when such an address was refused without starting WebKit, first frame 748 ms, 74 MB in the app; now 777 ms,
  97 MB, and 34 MB in WebKit's three processes. The test app itself, which has no such page, is as before (`bench.py`, 5 of each in turn: cold 989 ms
  before and 816 after, warm 298 and 317, 88 MB both).
- Each tap, key or drag: `settle` answers in 0.2 to 0.4 s, after a fling in up to 2 s. A page with the focus in a field and one without
  cost about 1% of a core at rest.

## androidx.javascriptengine
On ART, `Packages.webView` advertises a compatible version only with the Mac adapter and executable
helper. Otherwise the provider reports version code 1 and refuses binding.
`Services` owns a `dev.apksim.art.JsSandbox` per binding. It exposes string evaluation and isolate
termination. Each isolate queues scripts serially, starts the packaged helper on demand with a cleared
environment and closes its input on shutdown. Unbinding closes all isolates in that binding.
A helper exit at the 1 GiB limit disconnects the binding. ART does not deliver the default engine's
`MEMORY_LIMIT_EXCEEDED` callback to each pending evaluation. The ART
`WebControllersTest` checks state and teardown. The rest of this section describes the default engine.

`JavaScriptSandbox.isSupported()` looks only at the WebView package's version, which `InstallState.standInWebView` gives, and then binds
`org.chromium.android_webview.js_sandbox.service.JsSandboxService0` in it. On a Mac `JsSandbox` is that service (issue 1378): scripts, no pages.
On Linux there is no engine: the bind is refused, with one line that says so, and `isSupported()` stays true, as other apps read the same version.

- **An isolate is a process**, `apksim-jsengine` (`native/jsengine.c`), which runs JavaScriptCore and talks to its worker thread
  (`apksim-js-isolate-N`) over its standard input and output. A device's service is a process too. In apksim's own process a script could not
  always be stopped: JavaScriptCore's execution time limit (a private call) never fired in a chain of promise jobs or in a WebAssembly loop
  (macOS 26.1), and a script that fills the memory would end the app. No JNI: nothing of an isolate lives in the JVM but its pipes and thread.
- **Stopping** (`isolate.close()`, `sandbox.close()`, an unbind, the end of the app however it comes): the pipe closes, and the engine, which looks
  every 20 ms while a script runs, ends itself. `destroyForcibly` is only quicker: a beamed app's sandbox denies signals to other processes.
  The library answers its waiting evaluations itself then, so the service calls nobody back, as a device's does.
  In a shared desktop each binding belongs to the caller. `DesktopIpc.teardown` ends that package's bindings even if a crash
  prevented an unbind. The other guests keep theirs. The guest keeps its class loader for revival. AndroidX 1.1.1
  resets its one-sandbox guard only on close (or a failed connection), so close the client held in
  `JavaScriptSandbox$ConnectionSetup.mJsSandbox` before forgetting the instrumentation's connection. On service
  death `killImmediatelyOnThread` unbinds without resetting the guard. `CLIENTS` keeps the owner of each
  AndroidX connection by weak key so teardown can still close that client. A pending bind gets a disconnect
  instead. A raw service connection needs no library cleanup.
- **Files.** `RemoteFds.send` makes one duplicate per write. Two submissions can write the very same descriptor
  before either calls transact. The copies share their position with the app, so read each slice by position, even
  at offset zero. A pipe is read in order and can still be interrupted by closing the isolate. If the script ends before the declared length,
  the library reports `DataInputException`. Even with `--peer`, the library's asynchronous script writer
  (`androidx.javascriptengine.common.Utils`) and the service's result writer (`LocalSockets.localPipe`) need real
  pipes. A caller can also submit its own `createPipe()`, even one made before binding. With peers this
  stays a file another app can reopen. Its reader reports unknown size so AndroidX does not freeze the length
  at submission. `LocalSockets.awaitScript` checks every 10 ms for the declared number of unread bytes
  or the last local writer closing. The wait is interruptible. A consumed header no longer counts toward
  the script. This tracks ParcelFileDescriptor copies including `fromFd`, not detached numbers, native duplicates or a
  writer in another process. Recheck the writer and connection names at library upgrades. R8 can rename them.
- **Answers.** The service can ignore an exception thrown by the app's callback. If it cannot prepare the result pipe
  or send the answer, it disconnects the service so the library fails pending evaluations with `SandboxDeadException`.
  Recycling the callback Parcel closes its unread duplicate even if the callback rejects the transaction.
  Otherwise a large answer leaves `apksim-js-result` blocked even after service death.
- **Memory:** past 1 GB of its own footprint the engine ends with status 9, and what waited in that isolate gets
  `MEMORY_LIMIT_EXCEEDED`, on which the library ends the sandbox. A crash of the engine is `onServiceDisconnected`: the library fails
  every evaluation in every isolate with `SandboxDeadException`. The service is not started again by itself, as Android would for a bind that stays.
- **Features offered:** `ISOLATE_TERMINATION`, `EVALUATE_WITHOUT_TRANSACTION_LIMIT` and `EVALUATE_FROM_FD`. Not done:
  `WASM_FROM_ARRAY_BUFFER` (one flag for awaited promises, named data and WebAssembly from it), `ISOLATE_MAX_HEAP_SIZE_LIMIT`, `ISOLATE_CLIENT`,
  `CONSOLE_MESSAGING` and `MESSAGE_PORTS`. The library leaves them out, so a heap limit an app sets is not kept and a promise gives an empty string.
- **What a script can reach:** the language. There is no `fetch`, timer, file or module loader in the context. The engine inherits the app's
  own sandbox (`--no-network`, beam), and starts with only `TZ` in its environment. Each isolate takes the device's zone
  when it starts. JavaScriptCore accepts region names and whole-hour offsets after stripping the trailing `:00`.
  A fractional offset like `GMT+05:30` falls back to the Mac's zone. Use a region such as `Asia/Kolkata` instead.
  Script locale defaults come from the Mac, independently of `--locale`.
- **An ordinary launch** pays one string comparison, and only for a bind that names a component nobody else took (`TestActivities.bindHere`).
  It is no `ExternalBinders` entry, so `hasEntries()` stays false; the class is loaded, and a process started, only for an app that binds it.
- **Signing:** JavaScriptCore compiles nothing in a program without `allow-jit` (a loop of ten million turns took 2.6 s instead of 0.12 s, macOS 26.1), so `build-native.sh` signs the engine with it
  and `sign-macos.py` keeps it.
- Error texts begin as V8's do (`Uncaught Error: boom`), then have JavaScriptCore's stack. The wording after `Uncaught SyntaxError: ` is JavaScriptCore's.

`scripts/jsengine-check.py` (a Mac; in CI's `mac-native`): the engine alone, a launch that loads no sandbox service, and `JavaScriptSandboxTest` with the
library itself in the ordinary sandbox, with `--no-network` and as beamed. It submits one descriptor concurrently
(including one just read by `CREATOR`), forces `EMFILE`, rejects a large answer without reading its Parcel
and reconnects after desktop teardown both before and after service death. `LinkedSandboxActivity` runs
separately with `--peer`. It delays the library's first write, reads the three-million-byte answer and submits
a caller's pipe before writing its script in two parts. It repeats with both ends copied by number,
replaces each end using `Os.dup2`, then reads a four-byte header before submitting a four-byte script
while the writer stays open. `crossapp-check.py` also sends a pipe to the peer.

## Experimental Chromium Android WebView provider (#1403)
`experimental/android-webview/` holds an opt-in, Apple Silicon macOS-first experiment for the default engine that loads
a locally supplied arm64 `com.android.webview` APK for Chromium compatibility without touching the default `WKWebView` /
`WebKitGTK` backends or `work/apksim.jar`. It activates only when `./apksim` is passed
`--no-network --jvm -Dapksim.experimental.androidWebView.path=...` outside `beam` on macOS on the default engine with
the sandbox active (the launcher clears `EXP_WEBVIEW`, `NO_NET`, and `NO_SANDBOX` from the environment and refuses the
option without `--no-network`, with `--no-sandbox` / `APKSIM_NOCACHE` / `APKSIM_SANDBOXED`, with
`--engine art|droidsim`, or on non-macOS hosts where the launcher has no network sandbox),
running cold with `work/experimental/android-webview/classes` appended to the classpath and its own
`work/experimental/android-webview/android-all-flat.jar` (built by `experimental/android-webview/build.sh` and
`framework.sh`). Core provides a small bidirectional `DescriptorTransport` interface used by `RemoteBinders` /
`RemoteFds` / `BinderLink` (checked by `scripts/check-descriptor-transport.sh`) so the plugin's `Rights` (`SCM_RIGHTS`)
plugs in for both requests and replies without forking any core class; minimal gated hooks also live in `apksim`,
`ElfLoader` / `native/elfloader.c` / `native/externaltex.c`, `InstallState`, `SimRunner`, `SysFiles`, and
`TestActivities` (`bindIsolatedService` delegation via `MethodHandle`, zero classloading when disabled).
- **Portable checks:** `scripts/check-experimental-webview.sh` (in `run-quick-checks.py`) compiles `rights.c` and the
  plugin classes/tests, runs `BridgeCheck` and `RemoteBindersCheck` (using `ShadowSimParcel` + core `RemoteBinders`),
  and verifies the launcher's `EXP_WEBVIEW` env-var and `--no-network` guards.
- **Offline demo only:** `experimental/android-webview/check.py` verifies package lookup, isolated renderer binding over
  `SCM_RIGHTS` (`Rights` + core `RemoteBinders`/`RemoteFds`), `@JavascriptInterface`, `CookieManager`, rendered pixels,
  tap, text input, scroll, and teardown against a SHA-256-verified provider APK.
- **Not done:** Network isolation for Chromium's own network stack is follow-up work before wider or online use, no public
  CLI flag is exposed, ART engine support is separate, and the renderer JVM shares the host user without Android UID
  isolation.
