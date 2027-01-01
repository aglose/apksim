// WebPage: the iOS 26 Observable Swift wrapper over WKWebView.
import Foundation
import Observation
import UIKit

@MainActor
public final class WebPage: Observable {
  private let _$observationRegistrar = ObservationRegistrar()
  public let _apxWebView: WKWebView
  private let bridge: _ApxWebPageBridge
  private nonisolated(unsafe) var navigationStreams: [UUID: AsyncThrowingStream<NavigationEvent, any Error>.Continuation] = [:]

  public struct CSSMediaType: Hashable, RawRepresentable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }
    public static let all = CSSMediaType(rawValue: "all")
    public static let print = CSSMediaType(rawValue: "print")
    public static let screen = CSSMediaType(rawValue: "screen")
  }

  public enum NavigationEvent: Hashable, Sendable {
    case startedProvisionalNavigation
    case receivedServerRedirect
    case committed
    case finished
  }

  public enum NavigationError: Error {
    case failedProvisionalNavigation(any Error)
    case invalidURL
    case pageClosed
    case webContentProcessTerminated
  }

  public enum JavaScriptConfirmResult: Hashable, Sendable {
    case ok
    case cancel
  }

  public enum JavaScriptPromptResult: Hashable, Sendable {
    case ok(String)
    case cancel
  }

  public struct NavigationPreferences: Sendable {
    public enum ContentMode: Hashable, Sendable {
      case recommended
      case mobile
      case desktop
    }
    public enum UpgradeToHTTPSPolicy: Hashable, Sendable {
      case keepAsRequested
      case automaticFallbackToHTTP
      case userMediatedFallbackToHTTP
      case errorOnFailure
    }
    public enum SecurityRestrictionMode: Hashable, Sendable {
      case none
      case maximizeCompatibility
    }
    public var allowsContentJavaScript: Bool = true
    public var preferredContentMode: ContentMode = .recommended
    public var preferredHTTPSNavigationPolicy: UpgradeToHTTPSPolicy = .keepAsRequested
    public var securityRestrictionMode: SecurityRestrictionMode = .none
    public var isLockdownModeEnabled: Bool = false
    public var isGlobalPrivacyControlEnabled: Bool = false
    public var overrideReferrer: String?
    public var alternateRequest: URLRequest?
    public init() {}
  }

  public struct Configuration {
    private final class _Storage {
      var websiteDataStore: WKWebsiteDataStore?
      var userContentController: WKUserContentController?
      nonisolated init() {}
    }
    private let _storage = _Storage()
    @MainActor public var websiteDataStore: WKWebsiteDataStore {
      get {
        if let s = _storage.websiteDataStore { return s }
        let s = WKWebsiteDataStore.default()
        _storage.websiteDataStore = s
        return s
      }
      set { _storage.websiteDataStore = newValue }
    }
    @MainActor public var userContentController: WKUserContentController {
      get {
        if let c = _storage.userContentController { return c }
        let c = WKUserContentController()
        _storage.userContentController = c
        return c
      }
      set { _storage.userContentController = newValue }
    }
    public var defaultNavigationPreferences: NavigationPreferences = NavigationPreferences()
    public var applicationNameForUserAgent: String? = nil
    public var allowsAirPlayForMediaPlayback: Bool = true
    public var allowsInlinePredictions: Bool = false
    public var ignoresViewportScaleLimits: Bool = false
    public var limitsNavigationsToAppBoundDomains: Bool = false
    public var loadsSubresources: Bool = true
    public var dataDetectorTypes: WKDataDetectorTypes = []

    nonisolated public init() {}
  }

  @MainActor
  public struct FrameInfo {
    public let isMainFrame: Bool
    public let request: URLRequest
    public let securityOrigin: WKSecurityOrigin
    internal let _wkFrame: WKFrameInfo?
    internal init(_ f: WKFrameInfo) {
      isMainFrame = f.isMainFrame
      request = f.request
      securityOrigin = f.securityOrigin
      _wkFrame = f
    }
  }

  @MainActor
  public struct NavigationAction {
    public let navigationType: WKNavigationType
    public let request: URLRequest
    public let shouldPerformDownload: Bool
    public let source: FrameInfo
    internal init(_ a: WKNavigationAction) {
      navigationType = a.navigationType
      request = a.request
      shouldPerformDownload = a.shouldPerformDownload
      source = FrameInfo(a.sourceFrame)
    }
  }

  @MainActor
  public struct NavigationResponse {
    public let canShowMimeType: Bool
    public let response: URLResponse
    internal init(_ r: WKNavigationResponse) {
      canShowMimeType = r.canShowMIMEType
      response = r.response
    }
  }

  @MainActor
  public struct BackForwardList: Equatable {
    @MainActor
    public struct Item: Identifiable, Equatable {
      public struct ID: Hashable, Sendable {
        fileprivate let value: ObjectIdentifier
      }
      public let id: ID
      public let initialURL: URL
      public let title: String?
      public let url: URL
      internal let _wkItem: WKBackForwardListItem
      internal init(_ item: WKBackForwardListItem) {
        id = ID(value: ObjectIdentifier(item))
        initialURL = item.initialURL
        title = item.title
        url = item.url
        _wkItem = item
      }
      nonisolated public static func == (lhs: Item, rhs: Item) -> Bool { lhs.id == rhs.id }
    }
    public let backList: [Item]
    public let currentItem: Item?
    public let forwardList: [Item]
    internal init(_ list: WKBackForwardList) {
      backList = list.backList.map(Item.init)
      currentItem = list.currentItem.map(Item.init)
      forwardList = list.forwardList.map(Item.init)
    }
    nonisolated public static func == (lhs: BackForwardList, rhs: BackForwardList) -> Bool {
      lhs.backList == rhs.backList && lhs.currentItem == rhs.currentItem && lhs.forwardList == rhs.forwardList
    }
    public subscript(_ index: Int) -> Item? {
      if index == 0 { return currentItem }
      if index < 0 {
        let i = backList.count + index
        return i >= 0 && i < backList.count ? backList[i] : nil
      }
      let i = index - 1
      return i >= 0 && i < forwardList.count ? forwardList[i] : nil
    }
  }

  @MainActor
  public protocol NavigationDeciding {
    func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy
    func decidePolicy(for response: WebPage.NavigationResponse) async -> WKNavigationResponsePolicy
    func decideAuthenticationChallengeDisposition(for challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?)
  }

  @MainActor
  public protocol DialogPresenting {
    func handleJavaScriptAlert(message: String, initiatedBy frame: WebPage.FrameInfo) async
    func handleJavaScriptConfirm(message: String, initiatedBy frame: WebPage.FrameInfo) async -> WebPage.JavaScriptConfirmResult
    func handleJavaScriptPrompt(message: String, defaultText: String?, initiatedBy frame: WebPage.FrameInfo) async -> WebPage.JavaScriptPromptResult
  }

  internal init(_internalConfiguration configuration: Configuration,
                navigationDecider: (any NavigationDeciding)?,
                dialogPresenter: (any DialogPresenting)?) {
    let wk = WKWebViewConfiguration()
    wk.websiteDataStore = configuration.websiteDataStore
    wk.userContentController = configuration.userContentController
    wk.applicationNameForUserAgent = configuration.applicationNameForUserAgent
    wk.allowsAirPlayForMediaPlayback = configuration.allowsAirPlayForMediaPlayback
    wk.dataDetectorTypes = configuration.dataDetectorTypes
    let prefs = WKWebpagePreferences()
    prefs.allowsContentJavaScript = configuration.defaultNavigationPreferences.allowsContentJavaScript
    wk.defaultWebpagePreferences = prefs
    _apxWebView = WKWebView(frame: .zero, configuration: wk)
    bridge = _ApxWebPageBridge(navigationDecider: navigationDecider, dialogPresenter: dialogPresenter)
    bridge.page = self
    _apxWebView.navigationDelegate = bridge
    _apxWebView.uiDelegate = bridge
  }

  public convenience init(configuration: Configuration = Configuration()) {
    self.init(_internalConfiguration: configuration, navigationDecider: nil, dialogPresenter: nil)
  }

  public convenience init(configuration: Configuration = Configuration(), navigationDecider: some NavigationDeciding) {
    self.init(_internalConfiguration: configuration, navigationDecider: navigationDecider, dialogPresenter: nil)
  }

  public convenience init(configuration: Configuration = Configuration(), dialogPresenter: some DialogPresenting) {
    self.init(_internalConfiguration: configuration, navigationDecider: nil, dialogPresenter: dialogPresenter)
  }

  public convenience init(configuration: Configuration = Configuration(),
                          navigationDecider: some NavigationDeciding,
                          dialogPresenter: some DialogPresenting) {
    self.init(_internalConfiguration: configuration, navigationDecider: navigationDecider, dialogPresenter: dialogPresenter)
  }

  deinit {
    let streams = Array(navigationStreams.values)
    for c in streams { c.finish(throwing: NavigationError.pageClosed) }
    let b = bridge
    Task { @MainActor in b.finishAll(throwing: NavigationError.pageClosed) }
  }

  public var title: String {
    _$observationRegistrar.access(self, keyPath: \.title)
    return _apxWebView.title ?? ""
  }

  public var url: URL? {
    _$observationRegistrar.access(self, keyPath: \.url)
    return _apxWebView.url
  }

  public var isLoading: Bool {
    _$observationRegistrar.access(self, keyPath: \.isLoading)
    return _apxWebView.isLoading
  }

  public var estimatedProgress: Double {
    _$observationRegistrar.access(self, keyPath: \.estimatedProgress)
    return _apxWebView.estimatedProgress
  }

  public var hasOnlySecureContent: Bool {
    _$observationRegistrar.access(self, keyPath: \.hasOnlySecureContent)
    return _apxWebView.hasOnlySecureContent
  }

  public var backForwardList: BackForwardList {
    _$observationRegistrar.access(self, keyPath: \.backForwardList)
    return BackForwardList(_apxWebView.backForwardList)
  }

  public var customUserAgent: String? {
    get {
      _$observationRegistrar.access(self, keyPath: \.customUserAgent)
      return _apxWebView.customUserAgent
    }
    set {
      _$observationRegistrar.withMutation(of: self, keyPath: \.customUserAgent) {
        _apxWebView.customUserAgent = newValue
      }
    }
  }

  public var isInspectable: Bool {
    get {
      _$observationRegistrar.access(self, keyPath: \.isInspectable)
      return _apxWebView.isInspectable
    }
    set {
      _$observationRegistrar.withMutation(of: self, keyPath: \.isInspectable) {
        _apxWebView.isInspectable = newValue
      }
    }
  }

  public var mediaType: CSSMediaType? {
    get {
      _$observationRegistrar.access(self, keyPath: \.mediaType)
      return _apxWebView.mediaType.map(CSSMediaType.init(rawValue:))
    }
    set {
      _$observationRegistrar.withMutation(of: self, keyPath: \.mediaType) {
        _apxWebView.mediaType = newValue?.rawValue
      }
    }
  }

  public var navigations: some AsyncSequence<NavigationEvent, any Error> {
    let id = UUID()
    return AsyncThrowingStream { cont in
      self.navigationStreams[id] = cont
      cont.onTermination = { [weak self] _ in
        Task { @MainActor in self?.navigationStreams.removeValue(forKey: id) }
      }
    }
  }

  private func track(_ start: () -> WKNavigation?) -> AsyncThrowingStream<NavigationEvent, any Error> {
    AsyncThrowingStream { cont in
      let id = UUID()
      let b = bridge
      cont.onTermination = { _ in
        Task { @MainActor in b.cancel(id: id) }
      }
      bridge.beginPending(id: id, cont: cont)
      let nav = start()
      bridge.commitPending(id: id, nav: nav)
    }
  }

  @discardableResult
  public func load(_ url: URL?) -> some AsyncSequence<NavigationEvent, any Error> {
    guard let url else {
      return AsyncThrowingStream { $0.finish(throwing: NavigationError.invalidURL) }
    }
    return track { _apxWebView.load(URLRequest(url: url)) }
  }

  @discardableResult
  public func load(_ request: URLRequest) -> some AsyncSequence<NavigationEvent, any Error> {
    track { _apxWebView.load(request) }
  }

  @discardableResult
  public func load(html: String, baseURL: URL = URL(string: "about:blank")!) -> some AsyncSequence<NavigationEvent, any Error> {
    track { _apxWebView.loadHTMLString(html, baseURL: baseURL) }
  }

  @discardableResult
  public func load(_ data: Data, mimeType: String, characterEncoding: String.Encoding, baseURL: URL) -> some AsyncSequence<NavigationEvent, any Error> {
    let name: String
    switch characterEncoding {
    case .utf8: name = "utf-8"
    case .ascii: name = "us-ascii"
    case .isoLatin1: name = "iso-8859-1"
    case .utf16: name = "utf-16"
    case .utf16BigEndian: name = "utf-16be"
    case .utf16LittleEndian: name = "utf-16le"
    default: name = "utf-8"
    }
    return track { _apxWebView.load(data, mimeType: mimeType, characterEncodingName: name, baseURL: baseURL) }
  }

  @discardableResult
  public func load(_ item: BackForwardList.Item) -> some AsyncSequence<NavigationEvent, any Error> {
    track { _apxWebView.go(to: item._wkItem) }
  }

  @discardableResult
  public func load(simulatedRequest: URLRequest, responseHTML: String) -> some AsyncSequence<NavigationEvent, any Error> {
    track { _apxWebView.loadSimulatedRequest(simulatedRequest, responseHTMLString: responseHTML) }
  }

  @discardableResult
  public func load(simulatedRequest: URLRequest, response: URLResponse, responseData: Data) -> some AsyncSequence<NavigationEvent, any Error> {
    track { _apxWebView.loadSimulatedRequest(simulatedRequest, response: response, responseData: responseData) }
  }

  @discardableResult
  public func reload(fromOrigin: Bool = false) -> some AsyncSequence<NavigationEvent, any Error> {
    track { fromOrigin ? _apxWebView.reloadFromOrigin() : _apxWebView.reload() }
  }

  public func stopLoading() {
    _apxWebView.stopLoading()
    bridge.finishAll(throwing: nil)
    notifyChanged()
  }

  @discardableResult
  public func callJavaScript(_ functionBody: String, arguments: [String: Any] = [:], in frame: FrameInfo? = nil, contentWorld: WKContentWorld? = nil) async throws -> Any? {
    try await _apxWebView.callAsyncJavaScript(functionBody, arguments: arguments, in: frame?._wkFrame, contentWorld: contentWorld ?? .page)
  }

  fileprivate func notifyChanged() {
    _$observationRegistrar.withMutation(of: self, keyPath: \.title) {}
    _$observationRegistrar.withMutation(of: self, keyPath: \.url) {}
    _$observationRegistrar.withMutation(of: self, keyPath: \.isLoading) {}
    _$observationRegistrar.withMutation(of: self, keyPath: \.estimatedProgress) {}
    _$observationRegistrar.withMutation(of: self, keyPath: \.hasOnlySecureContent) {}
    _$observationRegistrar.withMutation(of: self, keyPath: \.backForwardList) {}
  }

  fileprivate func emit(_ event: NavigationEvent) {
    notifyChanged()
    for c in navigationStreams.values { c.yield(event) }
  }

  fileprivate func emitFailure(_ error: any Error) {
    notifyChanged()
    for c in navigationStreams.values { c.finish(throwing: error) }
    navigationStreams.removeAll()
  }
}

public extension WebPage.NavigationDeciding {
  func decidePolicy(for action: WebPage.NavigationAction, preferences: inout WebPage.NavigationPreferences) async -> WKNavigationActionPolicy { .allow }
  func decidePolicy(for response: WebPage.NavigationResponse) async -> WKNavigationResponsePolicy { .allow }
  func decideAuthenticationChallengeDisposition(for challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
    (.performDefaultHandling, nil)
  }
}

public extension WebPage.DialogPresenting {
  func handleJavaScriptAlert(message: String, initiatedBy frame: WebPage.FrameInfo) async {}
  func handleJavaScriptConfirm(message: String, initiatedBy frame: WebPage.FrameInfo) async -> WebPage.JavaScriptConfirmResult { .cancel }
  func handleJavaScriptPrompt(message: String, defaultText: String?, initiatedBy frame: WebPage.FrameInfo) async -> WebPage.JavaScriptPromptResult { .cancel }
}

@MainActor
private final class _ApxWebPageBridge: NSObject, WKNavigationDelegate, WKUIDelegate {
  weak var page: WebPage?
  let navigationDecider: (any WebPage.NavigationDeciding)?
  let dialogPresenter: (any WebPage.DialogPresenting)?
  private struct Entry {
    var nav: ObjectIdentifier?
    let cont: AsyncThrowingStream<WebPage.NavigationEvent, any Error>.Continuation
  }
  private var entries: [UUID: Entry] = [:]
  private var pendingID: UUID?
  private var pendingDone = false

  init(navigationDecider: (any WebPage.NavigationDeciding)?, dialogPresenter: (any WebPage.DialogPresenting)?) {
    self.navigationDecider = navigationDecider
    self.dialogPresenter = dialogPresenter
  }

  func beginPending(id: UUID, cont: AsyncThrowingStream<WebPage.NavigationEvent, any Error>.Continuation) {
    entries[id] = Entry(nav: nil, cont: cont)
    pendingID = id
    pendingDone = false
  }

  func commitPending(id: UUID, nav: WKNavigation?) {
    let done = pendingDone
    if pendingID == id { pendingID = nil; pendingDone = false }
    guard var entry = entries[id] else { return }
    if done { entries.removeValue(forKey: id); return }
    if let nav {
      entry.nav = ObjectIdentifier(nav)
      entries[id] = entry
    } else {
      entries.removeValue(forKey: id)
      entry.cont.finish()
    }
  }

  func cancel(id: UUID) {
    entries.removeValue(forKey: id)
    if pendingID == id { pendingID = nil; pendingDone = true }
  }

  func finishAll(throwing error: (any Error)?) {
    let all = Array(entries.values)
    entries.removeAll()
    pendingID = nil
    pendingDone = true
    for e in all {
      if let error { e.cont.finish(throwing: error) } else { e.cont.finish() }
    }
  }

  private func match(nav: WKNavigation?) -> UUID? {
    if let nav {
      let oid = ObjectIdentifier(nav)
      if let found = entries.first(where: { $0.value.nav == oid })?.key { return found }
    }
    return pendingID
  }

  private func yield(_ event: WebPage.NavigationEvent, for nav: WKNavigation?, finish: Bool = false) {
    page?.emit(event)
    if let id = match(nav: nav), let entry = entries[id] {
      entry.cont.yield(event)
      if finish {
        entry.cont.finish()
        entries.removeValue(forKey: id)
        if pendingID == id { pendingDone = true }
      }
    }
  }

  private func fail(_ error: any Error, for nav: WKNavigation?) {
    page?.notifyChanged()
    if let id = match(nav: nav), let entry = entries.removeValue(forKey: id) {
      entry.cont.finish(throwing: error)
      if pendingID == id { pendingDone = true }
    }
  }

  func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
    yield(.startedProvisionalNavigation, for: navigation)
  }

  func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
    yield(.receivedServerRedirect, for: navigation)
  }

  func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
    yield(.committed, for: navigation)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    yield(.finished, for: navigation, finish: true)
  }

  func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
    fail(WebPage.NavigationError.failedProvisionalNavigation(error), for: navigation)
  }

  func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
    fail(error, for: navigation)
  }

  func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
    finishAll(throwing: WebPage.NavigationError.webContentProcessTerminated)
    page?.emitFailure(WebPage.NavigationError.webContentProcessTerminated)
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences, decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
    guard let decider = navigationDecider else {
      decisionHandler(.allow, preferences)
      return
    }
    let action = WebPage.NavigationAction(navigationAction)
    var prefs = WebPage.NavigationPreferences()
    prefs.allowsContentJavaScript = preferences.allowsContentJavaScript
    Task { @MainActor in
      let policy = await decider.decidePolicy(for: action, preferences: &prefs)
      preferences.allowsContentJavaScript = prefs.allowsContentJavaScript
      if policy != .allow { self.finishAll(throwing: nil) }
      decisionHandler(policy, preferences)
    }
  }

  func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
    guard let decider = navigationDecider else {
      decisionHandler(.allow)
      return
    }
    let resp = WebPage.NavigationResponse(navigationResponse)
    Task { @MainActor in
      let policy = await decider.decidePolicy(for: resp)
      if policy != .allow { self.finishAll(throwing: nil) }
      decisionHandler(policy)
    }
  }

  func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
    guard let decider = navigationDecider else {
      completionHandler(.performDefaultHandling, nil)
      return
    }
    Task { @MainActor in
      let (disp, cred) = await decider.decideAuthenticationChallengeDisposition(for: challenge)
      completionHandler(disp, cred)
    }
  }

  func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
    guard let presenter = dialogPresenter else { completionHandler(); return }
    let f = WebPage.FrameInfo(frame)
    Task { @MainActor in
      await presenter.handleJavaScriptAlert(message: message, initiatedBy: f)
      completionHandler()
    }
  }

  func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
    guard let presenter = dialogPresenter else { completionHandler(false); return }
    let f = WebPage.FrameInfo(frame)
    Task { @MainActor in
      let r = await presenter.handleJavaScriptConfirm(message: message, initiatedBy: f)
      completionHandler(r == .ok)
    }
  }

  func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
    guard let presenter = dialogPresenter else { completionHandler(nil); return }
    let f = WebPage.FrameInfo(frame)
    Task { @MainActor in
      let r = await presenter.handleJavaScriptPrompt(message: prompt, defaultText: defaultText, initiatedBy: f)
      switch r {
      case .ok(let text): completionHandler(text)
      case .cancel: completionHandler(nil)
      }
    }
  }
}
