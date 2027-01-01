import UIKit
import WebKit

var checks = 0, failed = 0
func check(_ good: Bool, line: Int = #line) {
  checks += 1
  if !good { failed += 1; print("FAIL line \(line)") }
}

@MainActor final class Handler: NSObject, WKScriptMessageHandlerWithReply, WKScriptMessageHandler, WKURLSchemeHandler, WKNavigationDelegate {
  var said: [String] = [], finished: CheckedContinuation<Void, Never>?

  // The form with async, which the compiler makes the Objective-C method for.
  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
    try? await Task.sleep(nanoseconds: 10_000_000)
    if let list = message.body as? [Int] { return (list.reduce(0, +), nil) }
    return (nil, "no list but \(message.body)")
  }
  func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) { said.append("\(message.name) \(message.body)") }

  func webView(_ web: WKWebView, start task: any WKURLSchemeTask) {
    guard let url = task.request.url else { return }
    if url.path == "/none" { return task.didFailWithError(URLError(.fileDoesNotExist)) }
    task.didReceive(URLResponse(url: url, mimeType: "text/html", expectedContentLength: -1, textEncodingName: "utf-8"))
    task.didReceive(Data("<title>\(url.path)</title><p>In Swift</p>".utf8))
    task.didFinish()
  }
  func webView(_ web: WKWebView, stop task: any WKURLSchemeTask) { said.append("stop") }

  func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) { finished?.resume(); finished = nil }
  func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
    said.append("failed \((error as? URLError)?.code == .fileDoesNotExist)")
    finished?.resume()
    finished = nil
  }
  func load(_ web: WKWebView, _ url: String) async {
    await withCheckedContinuation { finished = $0; web.load(URLRequest(url: URL(string: url)!)) }
  }
}
func code(_ work: () async throws -> Any?) async -> WKError.Code? {
  do { _ = try await work() } catch { return (error as? WKError)?.code }
  return nil
}

@MainActor func run() async {
  let handler = Handler(), configuration = WKWebViewConfiguration(), own = WKContentWorld.world(name: "own")
  configuration.setURLSchemeHandler(handler, forURLScheme: "apx-app")
  check(configuration.urlSchemeHandler(forURLScheme: "apx-app") === handler)
  let content = configuration.userContentController
  content.addScriptMessageHandler(handler, contentWorld: .page, name: "sum")
  content.add(handler, name: "log")
  let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 300, height: 400), configuration: configuration)
  web.navigationDelegate = handler
  await handler.load(web, "apx-app://host/first")
  check(web.title == "/first" && web.url?.scheme == "apx-app")

  // The async forms, whose value is optional.
  do {
    check(try await web.evaluateJavaScript("document.title + 1") as? String == "/first1")
    check(try await web.evaluateJavaScript("undefined") == nil)
    let page = WKPDFConfiguration()
    check(page.rect == nil)
    page.rect = CGRect(x: 0, y: 0, width: 40, height: 30)
    check(try await web.pdf(configuration: page).starts(with: Data("%PDF".utf8)))
    check(try await web.evaluateJavaScript("var a = 2; a", contentWorld: .page) as? Int == 2)
    check(try await web.evaluateJavaScript("typeof a", in: nil, contentWorld: own) as? String == "undefined")
    check(try await web.evaluateJavaScript("null", contentWorld: own) is NSNull)
    check(try await web.callAsyncJavaScript("return await Promise.resolve(x.y + a)", arguments: ["x": ["y": 40]], contentWorld: .page) as? Int == 42)
    check(try await web.callAsyncJavaScript("a = 3", contentWorld: .page) == nil)
    let reply = try await web.callAsyncJavaScript(
      "let sum = await webkit.messageHandlers.sum.postMessage([1, 2, 3]); try { await webkit.messageHandlers.sum.postMessage('x') } catch (e) { return sum + ' ' + e.message }", contentWorld: .page)
    check(reply as? String == "6 no list but x")
  } catch { check(false); print(error) }
  check(await code { try await web.evaluateJavaScript("nowhere()", contentWorld: .page) } == .javaScriptExceptionOccurred)
  check(await code { try await web.callAsyncJavaScript("throw 1", contentWorld: .page) } == .javaScriptExceptionOccurred)
  check(await code { try await web.evaluateJavaScript("(function() {})") } == .javaScriptResultTypeIsUnsupported)

  // Those with a Result.
  let results: [Result<Any, Error>] = await withCheckedContinuation { done in
    nonisolated(unsafe) var all: [Result<Any, Error>] = []
    let add: @MainActor @Sendable (Result<Any, Error>) -> Void = { all.append($0); if all.count == 4 { done.resume(returning: all) } }
    web.evaluateJavaScript("[1, 'b']", in: nil, in: .page, completionHandler: add)
    web.evaluateJavaScript("throw new Error('no')", in: nil, in: .page, completionHandler: add)
    web.callAsyncJavaScript("return n * 2", arguments: ["n": 4], in: nil, in: own, completionHandler: add)
    web.callAsyncJavaScript("", in: nil, in: own) { add($0) }
  }
  let values = results.map { try? $0.get() }
  check(values.contains { ($0 as? [Any])?.count == 2 } && values.contains { $0 as? Int == 8 })
  check(results.contains { if case .failure(let e) = $0 { return (e as? WKError)?.code == .javaScriptExceptionOccurred } else { return false } })
  check(results.contains { if case .success(let v) = $0 { return v as? Int == nil && v as? [Any] == nil } else { return false } })
  web.evaluateJavaScript("webkit.messageHandlers.log.postMessage(7)", in: nil, in: .page)  // with nobody who waits

  // A task that waits for a page that is gone goes on.
  async let left = code { try await web.callAsyncJavaScript("await new Promise(yes => setTimeout(yes, 60000))", contentWorld: .page) }
  await Task.yield()
  try? await Task.sleep(nanoseconds: 50_000_000)
  await handler.load(web, "apx-app://host/second")
  check(await left == .unknown && web.title == "/second")
  await handler.load(web, "apx-app://host/none")
  check(handler.said == ["log 7", "failed true"])

  content.addUserScript(WKUserScript(source: "var early = 1", injectionTime: .atDocumentStart, forMainFrameOnly: true, in: own))
  content.removeScriptMessageHandler(forName: "log", contentWorld: .page)
  content.removeAllScriptMessageHandlers(from: own)
  content.add(handler, contentWorld: .defaultClient, name: "log")
  await handler.load(web, "apx-app://host/third")
  let early = try? await web.evaluateJavaScript("early", contentWorld: own)
  check(early as? Int == 1)
  _ = try? await web.evaluateJavaScript("webkit.messageHandlers.log.postMessage('client'); 1", contentWorld: .defaultClient)
  check(handler.said.last == "log client")

  // WebPage: Observable Swift wrapper over WKWebView
  let page = WebPage()
  var events: [WebPage.NavigationEvent] = []
  do {
    for try await e in page.load(html: "<title>swift-page</title><p>hi</p>") {
      events.append(e)
    }
  } catch { check(false); print(error) }
  check(events.contains(.startedProvisionalNavigation) && events.contains(.finished) && page.title == "swift-page")
  let jsRes = try? await page.callJavaScript("return document.title + ':' + n", arguments: ["n": 3])
  check(jsRes as? String == "swift-page:3")
}

@MainActor final class Delegate: UIResponder, UIApplicationDelegate {
  func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
    Task { @MainActor in
      await run()
      print("DONE \(checks) checks, \(failed) failed")
      exit(failed == 0 ? 0 : 1)
    }
    return true
  }
}
UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, NSStringFromClass(Delegate.self))
