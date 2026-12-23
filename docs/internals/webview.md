# WebView pages

Agent reference notes. What a user sees is in `website/pages/limitations.md` "WebView pages".

On an Apple Silicon Mac a page that an app gives to its WebView as text (`loadData`, `loadDataWithBaseURL`, a `data:`
address) is loaded, laid out, scripted and drawn by the Mac's own WKWebView (issue 903, the first part of the roadmap's
WebView work; issue 916 has the wider design). Before, `android.webkit.WebView` was Robolectric's `ShadowWebView`: it kept
what it was given and loaded nothing. Linux, `apksim beam` and `--jvm -Dapksim.webview=false` still have that stand-in
(`ShadowKnownGaps$ShadowAnnouncedWebView`), which says so once.

**Pages have no network, files, touches, scrolling, typing, cookies or history yet.** Each says so when an app meets it
("Not done" below).

## The parts
- `SimRunner.addLazyShadows` replaces two shadows, named as strings: `WebViewShadows$ShadowSimWebView` (no methods of its
  own but the package query, so the framework's own `WebView` class runs) and `$ShadowSimWebViewFactory`, whose
  `getProvider` makes the providers. The rest of the factory (cookies, storage, statics) answers as before.
- `SimWebView`: the `WebViewProvider`, `ViewDelegate` and `ScrollDelegate` of one WebView, a `java.lang.reflect.Proxy` that
  looks for a method of its own by name, then for the framework's `PrivateAccess.super_NAME`, and else answers a default. A
  call in `NOT_YET` is said once on stderr (`[apksim] webview: WebView.X does nothing yet`).
- `Mac`: loads `libwebview.dylib`, starts two threads: `apksim-webview` (takes what WebKit reported and posts it to the
  app's main thread) and `apksim-webview-bridge` (calls the app's `@JavascriptInterface` methods, on a thread that is not
  the main one, as on a device).
- `native/webview.m`: the WKWebViews, on the AppKit main thread. Java queues blocks there and never waits for one; WebKit's
  reports go into a queue. Neither main thread waits for the other.
- `JsBridge`: the script a page is given for each `addJavascriptInterface` object. A call is a `prompt()` whose text starts
  with a random prefix; the page's script stands still in it until Java answers, so the method's value is returned
  directly (0.6 ms a call, measured in the probe). `prompt()` works before and during the page's first script.

**Nothing until it is needed.** No class of `dev.apksim.webview` is loaded by an app that has no WebView, the library and
WebKit only when a page is first loaded or a script evaluated (`webview-check.py` part `cost`).

## The picture
Each page is in a borderless window of its own at -30000,-30000 with alpha 0, never key and in no menu. Without a window
WebKit takes the page for hidden: `requestAnimationFrame` stopped after one frame and snapshots took 11 to 240 ms, against
~3 ms. The page's `devicePixelRatio` is the Android display's density (`_setOverrideDeviceScaleFactor:`).

`takeSnapshotWithConfiguration` gives the pixels, which `SimWebView.onDraw` draws as a Bitmap: `shot`, `record` and HWUI see
a page as any other view. WebKit has no callback for "painted", so the page is looked at 60 times a second for 0.6 s after
a change, 4 times a second for 5 s, then once a second; a picture equal to the last is dropped. While a page loads or its
picture is not drawn yet `Host.busy()` says so (`Host.drawingElsewhere`), so `settle` and `--snapshot` wait for it.

## No network
WebKit loads in helper processes that launchd starts, **outside the launcher's sandbox**: in the profile of `--no-network` a
plain WKWebView loaded https://example.com/, where `curl` was refused. The network tap does not see them either. So a page is
kept off the network by WebKit itself, always, and if a part of that cannot be put in place there is no page but an
`onReceivedError` (`closeNetwork`, `featuresOff`):
- A content rule list blocks every address but `data:`, `blob:` and `about:`, for documents, images, styles, `fetch`, workers
  and WebSockets.
- WebRTC, which sends UDP whatever the rules say, link and DNS prefetching, preconnects, WebTransport, media devices,
  speech and notifications are switched off by name (`_features`), and each is read back.
- Every navigation of the page's own is refused in `decidePolicyForNavigationAction`: once allowed, WebKit opened a TCP
  connection before the rules stopped the load.
- The data store has a proxy nothing listens on (macOS 14 on; earlier there are no pages). It is a second line only: WebKit
  does not use a proxy for this machine's own addresses.

A page that tries every way out we knew reached a TCP and a UDP listener on this Mac 25 times with none of this, and never
with it (`WebViewPageTest` has the same kind of page). Whether WebKit still asks for a DNS name could not be observed: only that the
setting is off. Files: a page with a `file:` base could read none, in a folder the profile refuses or any other. **The
sandbox profile was not changed.** The data store is a non-persistent one and the rule list is compiled into the run's
scratch folder, so nothing is left in `~/Library`.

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
- `CookieManager` and the page do not share cookies. No back list (`goBack` does nothing), no console messages, downloads,
  find, zoom, `WebMessagePort`. `androidx.webkit`'s feature queries answer as before.
- The `android.software.webview` feature is still absent and the default user agent still Robolectric's.
- WebKit is not Chromium: what a page can use and how it measures text differ. The viewport `meta` tag is ignored. The page's
  language, time zone and clock are the Mac's, not the simulated device's.
- Linux and `beam`: the stand-in.
- Not checked: beside an emulator, in a visible window, in `apksim os`, on an Intel Mac, on macOS 14 or 15, in a signed release.

## Checks and costs
`scripts/webview-check.py` (a Mac with somebody logged in; `skipped` elsewhere, so CI does not run it), over
`WebViewPageTest` (11 tests, only with `-e webview true`) and the test app's screen `apksim://webview`. The lines the
stand-in and the pages say: `known-gaps-check.py`.

Measured on one Mac (macOS 26.1, 2026-12-22), 822x1782:
- A page adds 17 to 19 MB to the app's process at rest, beside another screen of the test app (91 to 95 MB; six launches,
  three of them warm; the roadmap's budget is 40). 5 MB of that is the picture; a second one, for a page that changes, goes after a second. WebKit's own processes
  hold about 32 MB more (page 16, GPU 11, network 5) and end with the app.
- `noSharingServices`: WebKit's first page asks AppKit for the Mac's sharing services, and AppKit draws their icons. In about
  every other run that left 10 MB more in the process for good (118 to 131 MB in all, 8 runs; 111 to 119 since, 10 runs). Only a
  question from a background queue, as WebKit's is, is answered "none": the window's own share menu asks on the main thread
  (not checked in a window).
  A malloc flush after the page went still changed nothing and was not kept.
- The first page in a process takes ~0.6 s to load (probe: AppKit 0.1 s, the view 0.2 s, the load 0.3 s). `settle` answers
  about 2.1 s after the screen was opened.
