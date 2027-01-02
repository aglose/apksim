// WebView: SwiftUI's view over WebPage and WKWebView.
@_exported import WebKit
import Foundation
import SwiftUI
import UIKit

@MainActor @preconcurrency
public struct WebView: View {
  public struct BackForwardNavigationGesturesBehavior: Equatable, Hashable, Sendable {
    fileprivate let raw: Int
    public static let automatic = Self(raw: 0)
    public static let enabled = Self(raw: 1)
    public static let disabled = Self(raw: 2)
  }
  public struct MagnificationGesturesBehavior: Equatable, Hashable, Sendable {
    fileprivate let raw: Int
    public static let automatic = Self(raw: 0)
    public static let enabled = Self(raw: 1)
    public static let disabled = Self(raw: 2)
  }
  public struct LinkPreviewBehavior: Equatable, Hashable, Sendable {
    fileprivate let raw: Int
    public static let automatic = Self(raw: 0)
    public static let enabled = Self(raw: 1)
    public static let disabled = Self(raw: 2)
  }
  public struct ElementFullscreenBehavior: Equatable, Hashable, Sendable {
    fileprivate let raw: Int
    public static let automatic = Self(raw: 0)
    public static let enabled = Self(raw: 1)
    public static let disabled = Self(raw: 2)
  }

  private let page: WebPage?
  private let url: URL?

  public init(_ page: WebPage) {
    self.page = page
    self.url = nil
  }

  public init(url: URL?) {
    self.page = nil
    self.url = url
  }

  public var body: some View {
    _ApxWebViewHost(page: page, url: url)
  }
}

extension WebPage {
  @MainActor public var themeColor: Color? { nil }
}

@MainActor
private struct _ApxWebViewHost: UIViewRepresentable {
  let page: WebPage?
  let url: URL?
  @Environment(\._apxWebBackForward) private var backForward
  @Environment(\._apxWebLinkPreviews) private var linkPreviews

  @MainActor final class Coordinator {
    var ownedPage: WebPage?
    var loadedURL: URL?
    var hasLoaded = false
    func resolve(_ given: WebPage?) -> WebPage {
      if let given { return given }
      if let ownedPage { return ownedPage }
      let p = WebPage()
      ownedPage = p
      return p
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator() }

  func makeUIView(context: Context) -> WKWebView {
    let active = context.coordinator.resolve(page)
    let v = active._apxWebView
    applyOptions(to: v)
    if let url {
      context.coordinator.loadedURL = url
      context.coordinator.hasLoaded = true
      _ = active.load(url)
    }
    return v
  }

  func updateUIView(_ v: WKWebView, context: Context) {
    let active = context.coordinator.resolve(page)
    applyOptions(to: v)
    if let url, (!context.coordinator.hasLoaded || context.coordinator.loadedURL != url) {
      context.coordinator.loadedURL = url
      context.coordinator.hasLoaded = true
      _ = active.load(url)
    }
  }

  private func applyOptions(to v: WKWebView) {
    switch backForward {
    case .enabled: v.allowsBackForwardNavigationGestures = true
    case .disabled: v.allowsBackForwardNavigationGestures = false
    default: break
    }
    switch linkPreviews {
    case .enabled: v.allowsLinkPreview = true
    case .disabled: v.allowsLinkPreview = false
    default: break
    }
  }
}

private struct BackForwardKey: EnvironmentKey { static let defaultValue = WebView.BackForwardNavigationGesturesBehavior.automatic }
private struct MagnificationKey: EnvironmentKey { static let defaultValue = WebView.MagnificationGesturesBehavior.automatic }
private struct LinkPreviewsKey: EnvironmentKey { static let defaultValue = WebView.LinkPreviewBehavior.automatic }
private struct FullscreenKey: EnvironmentKey { static let defaultValue = WebView.ElementFullscreenBehavior.automatic }

private extension EnvironmentValues {
  var _apxWebBackForward: WebView.BackForwardNavigationGesturesBehavior {
    get { self[BackForwardKey.self] }
    set { self[BackForwardKey.self] = newValue }
  }
  var _apxWebMagnification: WebView.MagnificationGesturesBehavior {
    get { self[MagnificationKey.self] }
    set { self[MagnificationKey.self] = newValue }
  }
  var _apxWebLinkPreviews: WebView.LinkPreviewBehavior {
    get { self[LinkPreviewsKey.self] }
    set { self[LinkPreviewsKey.self] = newValue }
  }
  var _apxWebFullscreen: WebView.ElementFullscreenBehavior {
    get { self[FullscreenKey.self] }
    set { self[FullscreenKey.self] = newValue }
  }
}

public extension View {
  func webViewBackForwardNavigationGestures(_ behavior: WebView.BackForwardNavigationGesturesBehavior) -> some View {
    environment(\._apxWebBackForward, behavior)
  }
  func webViewMagnificationGestures(_ behavior: WebView.MagnificationGesturesBehavior) -> some View {
    environment(\._apxWebMagnification, behavior)
  }
  func webViewLinkPreviews(_ behavior: WebView.LinkPreviewBehavior) -> some View {
    environment(\._apxWebLinkPreviews, behavior)
  }
  func webViewElementFullscreen(_ behavior: WebView.ElementFullscreenBehavior) -> some View {
    environment(\._apxWebFullscreen, behavior)
  }
}
