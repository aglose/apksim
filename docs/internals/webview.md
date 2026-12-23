# WebView pages

Agent reference notes. What a user sees is in `website/pages/limitations.md` "WebView pages".

On an Apple Silicon Mac a page that an app gives to its WebView as text (`loadData`, `loadDataWithBaseURL`, a `data:`
address) is loaded, laid out, scripted and drawn by the Mac's own WKWebView (issue 903, the first part of the roadmap's
WebView work; issue 916 has the wider design). Before, `android.webkit.WebView` was Robolectric's `ShadowWebView`: it kept
what it was given and loaded nothing. Linux, `apksim beam` and `--jvm -Dapksim.webview=false` still have that stand-in
(`ShadowKnownGaps$ShadowAnnouncedWebView`), which says so once.

**Pages have no network, files or dialogs yet,** and each of these says so when an app meets it. Touches, scrolling and typing
work ("Input" below, the next part of issue 916).
Back, downloads, cookies and message ports are missing without a word ("Not done" below).

## The parts
- `SimRunner.addLazyShadows` replaces two shadows, named as strings: `WebViewShadows$ShadowSimWebView` (no methods of its
  own but the package query, so the framework's own `WebView` class runs) and `$ShadowSimWebViewFactory`, whose
  `getProvider` makes the providers. The rest of the factory (cookies, storage, statics) answers as before.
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

**Nothing until it is needed.** No class of `dev.apksim.webview` is loaded by an app that has no WebView, the library and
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
a change, 4 times a second for 5 s, then once a second; a picture equal to the last is dropped. While a page loads or its
picture is not drawn yet `Host.busy()` says so (`Host.drawingElsewhere`), so `settle` and `--snapshot` wait for it.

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

**An input method** gets an InputConnection for the focused field, with Chromium's `inputType` and action for it. Its text is
a copy, changed at once by its own edits and by the page's when no input is on its way. A commit has `keydown` and `keyup` 229 around
it, and "\n" is Enter. The keyboard is asked for when a field gets the focus and the page has had a touch or key, and again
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

## No network
WebKit loads in helper processes that launchd starts, **outside the launcher's sandbox**: in the profile of `--no-network` a
plain WKWebView loaded https://example.com/, where `curl` was refused. The network tap does not see them either. So a page is
kept off the network by WebKit itself, always, and if a part of that cannot be put in place there is no page but an
`onReceivedError` (`closeNetwork`, `featuresOff`):
- A content rule list blocks every address but `data:`, `blob:` and `about:`, for documents, images, styles, `fetch`, workers
  and WebSockets.
- WebRTC, which sends UDP whatever the rules say, link and DNS prefetching, preconnects, WebTransport, media devices,
  speech, notifications, shared workers and `navigator.share` are switched off by name (`_features`), and each this WebKit
  has is read back. It must have those for WebRTC, DNS prefetching and preconnects, and on macOS 26 WebTransport; one of the
  others that is missing is taken for not being there.
- Every navigation of the page's own is refused in `decidePolicyForNavigationAction`: once allowed, WebKit opened a TCP
  connection before the rules stopped the load. The app's own loads are told from them by the `WKNavigation` each was given
  (`isAppLoad`), as an app may load twice in a row or while the page is leaving. One flag for "the next is the app's"
  refused the second load and let the page's own through.
  A load right after another is held until the first has committed or failed (`load:`; the last one held counts). Sooner,
  WebKit drops one of them: a load it is still deciding on, with a backtrace in the log, or, once the first has started
  and waits for a process of its own (another origin than the page before), the second without a word. Held only until
  the first had started, a page never came in about one run of three of `aLoadRightAfterAnotherTakesItsPlace`. The app
  hears of the last one only (`superseded:`).
- `stopLoading()`, and a `loadUrl` or `postUrl` that is refused, wait their turn as a load does (`stop:`), and `EV_STOPPED`
  says when it was done. Asked in the same turn as a load, WebKit said nothing of it, or loaded the page all the same:
  `settle` then waited for good, and the next load up to 20 s. So the page of a load that is stopped at once can still
  appear, without its `onPageStarted`.
- The data store has a proxy nothing listens on (macOS 14 on; earlier there are no pages). It is a second line only: WebKit
  does not use a proxy for this machine's own addresses.

A page that tries every way out we knew reached a TCP and a UDP listener on this Mac 25 times with none of this, and never
with it (`WebViewPageTest` has the same kind of page). The rules also held for what is not loaded by the page itself: a
SharedWorker's `fetch` and WebSocket (they are off all the same), and the parts of an HLS playlist given as a `data:`
address (a `blob:` one does not play). Without the rules each of these reached the listener. Whether WebKit still asks for
a DNS name could not be observed: only that the setting is off. Files: a page with a `file:` base could read none, in a folder the profile refuses or any other. **The
sandbox profile was not changed.** The data store is a non-persistent one and the rule list is compiled into the run's
scratch folder, so nothing is left in `~/Library`.

## An app's script is not a touch
WKWebView's public `evaluateJavaScript:` runs a script as if the user had touched the page. With a touch a page may write
the Mac's clipboard, headless too (`navigator.clipboard.writeText` and `execCommand('copy')` both did, in a probe with a
pasteboard of its own), and `execCommand('paste')` did not return. Android's `evaluateJavascript` gives no such right. So
every script goes through the private form with `forceUserGesture: NO` (`evaluate` in webview.m), and without that method
there is no page. A tap and a key do give a page that right, and the clipboard it then writes is the simulated device's ("Input").

## What the app hears
- `onPageStarted`, `onProgressChanged`, `onReceivedTitle`, `onPageFinished`, in WebKit's order, on the app's main thread. The
  title comes before `onPageFinished`: WebKit's own property is late, so the document is asked.
- A page's own navigation asks `shouldOverrideUrlLoading` first. If the app leaves it, and for `loadUrl` or `postUrl` with
  any address that is not `data:`, `about:` or `javascript:`: started, `onReceivedError`, finished, and the known gap
  `webview-network` once. The errors are `ERROR_HOST_LOOKUP` with `net::ERR_INTERNET_DISCONNECTED` for http(s), `ERROR_UNKNOWN`
  with `net::ERR_ACCESS_DENIED` for `file:` and `content:`, `ERROR_UNSUPPORTED_SCHEME` for the rest. The choice of
  codes was not compared with a device.
- A blocked image, script or `fetch` is an `onReceivedError` that is not for the main frame.
- `evaluateJavascript` gives JSON as Chromium does (`undefined` is `null`; numbers in their shortest form). `loadData` decodes
  percent escapes and base64, and takes a charset in the MIME type.
- WebKit prints a backtrace to stderr when a navigation is refused (macOS 26); `refusing` drops its lines, which read like a
  crash.

## Not done
- Network addresses, `file:`, `content:`, `file:///android_asset/`, `shouldInterceptRequest`, custom headers: known gap
  `webview-network`. The next step needs them to go through apksim's own network layer, for the tap and `--no-network`.
- Known gap `webview-input`: pickers for date, time, colour and files, pinch zoom, and selecting text with a long press (no handles,
  no copy and paste menu). `alert`, `confirm`, `prompt`: `webview-dialogs`, each answered as dismissed.
- Arguments of a `@JavascriptInterface` method are converted more kindly than Chromium is known to (`JsBridge.toJava`): `'2'`
  for an `int` is 2, where Chromium gives 0, and `undefined` for a `String` is null, where it gives `"undefined"`. That is
  from what is known of Chromium's code: compare with a device before changing it.
- `getUrl` does not follow `history.pushState` or a move to a `#place`, and `doUpdateVisitedHistory` is not called for them.
- A view that was never in a window but was measured and laid out has a picture too (an app that draws a receipt by
  itself), but a moment after `onPageFinished`: drawn within that call it is still empty.
- Touch and pointer events of a finger are not trusted ones; a page that asks `isTrusted` of them sees it. A second tap is a click of
  its own, not `dblclick`. `matchMedia('(pointer: coarse)')` and `hover` answer for a Mac's mouse.
- A frame of another origin gets the click and the keys, not the touch events, and nothing scrolls in it by a drag.
- The page is not in the accessibility tree: `nodes` and `tap-text` do not see its text.
- An input method's `setSelection` does nothing in a `contenteditable`.
- `CookieManager` and the page do not share cookies. No back list (`goBack` does nothing), no console messages, downloads,
  find, zoom, `WebMessagePort`. `androidx.webkit`'s feature queries answer as before.
- The `android.software.webview` feature is still absent and the default user agent still Robolectric's.
- WebKit is not Chromium: what a page can use and how it measures text differ. The viewport `meta` tag is ignored. The page's
  language, time zone and clock are the Mac's, not the simulated device's.
- Linux and `beam`: the stand-in.
- Not checked: beside an emulator (so neither what `wrap_content` does to `100vh`, which is from what is known of Chromium), in a visible window, in `apksim os`, on an Intel Mac, on macOS 14 or 15, in a signed release.

## Checks and costs
`scripts/webview-check.py` (a Mac with somebody logged in; `skipped` elsewhere, so CI does not run it), over
`WebViewPageTest` (24 tests, only with `-e webview true`), `WebViewInputTest` (39, the same) and the test app's screen `apksim://webview`. The lines the
stand-in and the pages say: `known-gaps-check.py`.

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
- Each tap, key or drag: `settle` answers in 0.2 to 0.4 s, after a fling in up to 2 s. A page with the focus in a field and one without
  cost about 1% of a core at rest.
