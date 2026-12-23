# WebView pages

Agent reference notes. What a user sees is in `website/pages/limitations.md` "WebView pages".

On an Apple Silicon Mac a page that an app gives to its WebView as text (`loadData`, `loadDataWithBaseURL`, a `data:`
address) is loaded, laid out, scripted and drawn by the Mac's own WKWebView (issue 903, the first part of the roadmap's
WebView work; issue 916 has the wider design). Before, `android.webkit.WebView` was Robolectric's `ShadowWebView`: it kept
what it was given and loaded nothing. Linux, `apksim beam` and `--jvm -Dapksim.webview=false` still have that stand-in
(`ShadowKnownGaps$ShadowAnnouncedWebView`), which says so once.

**Pages have no network, files, touches, scrolling, typing or dialogs yet,** and each of these says so when an app meets it.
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

There are two bitmaps while a page changes, and the one not on screen goes after a second without a new picture.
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

## No network
WebKit loads in helper processes that launchd starts, **outside the launcher's sandbox**: in the profile of `--no-network` a
plain WKWebView loaded https://example.com/, where `curl` was refused. The network tap does not see them either. So a page is
kept off the network by WebKit itself, always, and if a part of that cannot be put in place there is no page but an
`onReceivedError` (`closeNetwork`, `featureLeftOn`, `namesAreKept`):
- A content rule list blocks every address but `data:`, `blob:` and `about:`, for documents, images, styles, `fetch`, workers
  and WebSockets.
- WebRTC, which sends UDP whatever the rules say, link and DNS prefetching, preconnects, WebTransport, media devices,
  speech, notifications, shared workers and `navigator.share` are switched off by name (`_features`), and each this WebKit
  has is read back. It must have those for WebRTC and preconnects, and from macOS 26 WebTransport; one of the others that is
  missing is taken for not being there.
- DNS prefetching has no such switch on macOS 27.2: `LinkDNSPrefetchEnabled` is gone, and `_setDNSPrefetchingEnabled:` does
  nothing. By WebKit's own count (`_prefetchedDNSHostnameCountForTesting:`) a page with two `<link rel=dns-prefetch>` had 2
  names looked up in a plain WKWebView, also with a content security policy and with preconnects off, but 0 with the rules
  alone and 0 with the proxy below alone. In place of the switch WebKit is asked about the proxy: no page is made unless
  `_canPrefetchDNSForTesting:` says no. No answer within 20 s refuses pages too, with a message of its own. WebKit's network
  process gives the answer, and if it ends first WebKit answers NO by itself (seen on 27.2, also for a store without a
  proxy). So a store without a proxy is asked right after, and only its YES makes the NO before it count.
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
a DNS name could not be observed on macOS 26: only that the setting is off. On 27.2 WebKit counted none in a plain
WKWebView (above); apksim's own pages were not counted. Files: a page with a `file:` base could read none, in a folder the
profile refuses or any other. **The
sandbox profile was not changed.** The data store is a non-persistent one and the rule list is compiled into the run's
scratch folder, so nothing is left in `~/Library`.

## An app's script is not a touch
WKWebView's public `evaluateJavaScript:` runs a script as if the user had touched the page. With a touch a page may write
the Mac's clipboard, headless too (`navigator.clipboard.writeText` and `execCommand('copy')` both did, in a probe with a
pasteboard of its own), and `execCommand('paste')` did not return. Android's `evaluateJavascript` gives no such right. So
every script goes through the private form with `forceUserGesture: NO` (`evaluate` in webview.m), and without that method
there is no page. Nothing else gives a page a touch yet: when touches come (issue 916), the clipboard must be the simulated
device's.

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
- Touches, scrolling, typing: `webview-input`. `alert`, `confirm`, `prompt`: `webview-dialogs`, each answered as dismissed.
- Arguments of a `@JavascriptInterface` method are converted more kindly than Chromium is known to (`JsBridge.toJava`): `'2'`
  for an `int` is 2, where Chromium gives 0, and `undefined` for a `String` is null, where it gives `"undefined"`. That is
  from what is known of Chromium's code: compare with a device before changing it.
- `getUrl` does not follow `history.pushState` or a move to a `#place`, and `doUpdateVisitedHistory` is not called for them.
- A view that was never in a window but was measured and laid out has a picture too (an app that draws a receipt by
  itself), but a moment after `onPageFinished`: drawn within that call it is still empty.
- `CookieManager` and the page do not share cookies. No back list (`goBack` does nothing), no console messages, downloads,
  find, zoom, `WebMessagePort`. `androidx.webkit`'s feature queries answer as before.
- The `android.software.webview` feature is still absent and the default user agent still Robolectric's.
- WebKit is not Chromium: what a page can use and how it measures text differ. The viewport `meta` tag is ignored. The page's
  language, time zone and clock are the Mac's, not the simulated device's.
- Linux and `beam`: the stand-in.
- Not checked: beside an emulator (so neither what `wrap_content` does to `100vh`, which is from what is known of Chromium), in a visible window, in `apksim os`, on an Intel Mac, on macOS 14 or 15, in a signed release.

## Checks and costs
`scripts/webview-check.py` (a Mac with somebody logged in; `skipped` elsewhere, so CI does not run it), over
`WebViewPageTest` (24 tests, only with `-e webview true`) and the test app's screen `apksim://webview`. The lines the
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
  about 2.1 s after the screen was opened.
