// What an app does while nobody looks at it. The system wakes no app here: the runner asks (`apx_command_background` at the end of this file), or
// UIKit, when a background URL session is through. Nothing here knows of the kit but the end.
import Foundation

/// Which work a scene's action is for, and what that action is given.
public struct BackgroundTask<Request, Response>: Sendable {                       // LAYOUT: apps ask the library for it
  let kind: _ApxBackground.Kind
  /// nil: the work of that name is not for this action.
  let request: @Sendable (String) -> Request?
  init(_ k: _ApxBackground.Kind, _ r: @escaping @Sendable (String) -> Request?) { kind = k; request = r }
  private static func named(_ k: _ApxBackground.Kind, _ name: String) -> BackgroundTask<Void, Void> {
    BackgroundTask<Void, Void>(k) { n -> Void? in
      if n == name { return .some(()) }
      return .none
    }
  }
  public static func appRefresh(_ identifier: String) -> BackgroundTask<Void, Void> { named(.refresh, identifier) }
  public static func processingTask(_ identifier: String) -> BackgroundTask<Void, Void> { named(.processing, identifier) }
  public static func urlSession(_ identifier: String) -> BackgroundTask<Void, Void> { named(.urlsession, identifier) }
  /// Of every background session: the action is given its identifier.
  public static var urlSession: BackgroundTask<String, Void> { BackgroundTask<String, Void>(.urlsession) { n -> String? in n } }
  public static func urlSession(matching: @escaping @Sendable (String) -> Bool) -> BackgroundTask<String, Void> {
    BackgroundTask<String, Void>(.urlsession) { n -> String? in matching(n) ? n : nil }
  }
}

struct _ApxBackgroundScene<S: Scene, D: Sendable, R: Sendable>: Scene {
  typealias Body = Never
  let scene: S, task: BackgroundTask<D, R>, action: @Sendable (D) async -> R
  static func _apxPart(_ s: Self, _ old: _ApxPartNode?, _ cx: _ApxContext) -> _ApxPartNode {
    let n = old as? _ApxBackgroundPart ?? _ApxBackgroundPart(cx), task = s.task, action = s.action
    n.context = cx
    n.work = { kind, name in
      guard task.kind == kind, let d = task.request(name) else { return nil }
      return { _ = await action(d) }
    }
    n.children = [S._apxPart(s.scene, n.children.first, cx)]; return n
  }
}
final class _ApxBackgroundPart: _ApxPartNode { var work: (_ApxBackground.Kind, String) -> (@Sendable () async -> Void)? = { _, _ in nil } }
extension Scene {
  /// Runs while the system lets the app work in the background, and is cancelled when that is over. The work is done when the action returns.
  nonisolated public func backgroundTask<D: Sendable, R: Sendable>(_ task: BackgroundTask<D, R>, action: @escaping @Sendable (D) async -> R) -> some Scene { _ApxBackgroundScene(scene: self, task: task, action: action) }
}

/// The actions of the app's scenes, by the work that they are for. On the main thread.
enum _ApxBackground {
  enum Kind: String, Sendable { case refresh, processing, urlsession }
  /// As documented every action whose task matches is run.
  static func work(_ k: Kind, _ name: String, in n: _ApxPartNode) -> [@Sendable () async -> Void] {
    var all: [@Sendable () async -> Void] = []
    if let part = n as? _ApxBackgroundPart, let f = part.work(k, name) { all.append(f) }
    for c in n.children { all += work(k, name, in: c) }
    return all
  }
  nonisolated(unsafe) private static var last: _ApxBackgroundRun?
  /// False: no action is for it. `done` is called once, when all have returned or the time is up.
  static func start(_ k: Kind, _ name: String, in scenes: [_ApxPartNode], seconds: Double = 30, _ done: @escaping () -> Void = {}) -> Bool {
    let all = scenes.flatMap { work(k, name, in: $0) }
    if all.isEmpty { return false }
    let run = _ApxBackgroundRun(done)
    last = run
    run.start(all, seconds); return true
  }
  /// `refresh|processing|urlsession NAME [SECONDS]`: does that work and lets it take so long, 30 s if nothing is said. UNDOCUMENTED: how long the
  /// system gives, but that it is short. `result`: what became of the last one.
  static func command(_ words: [String], in scenes: [_ApxPartNode]) -> String {
    if words == ["result"] { return last?.state.rawValue ?? "none" }
    let limit: Double? = words.count == 3 ? Double(words[2]) : 30
    guard words.count == 2 || words.count == 3, let k = Kind(rawValue: words[0]), let seconds = limit, seconds.isFinite, seconds > 0, seconds < 1e6 else {
      return "error: background refresh|processing|urlsession NAME [SECONDS], or background result"
    }
    if last?.state == .running { return "error: another background task is running" }
    return start(k, words[1], in: scenes, seconds: seconds) ? "started" : "error: no scene has a background task \(words[0]) \(words[1])"
  }
}
/// One time that the app was woken for something. All but the actions themselves is on the main thread.
final class _ApxBackgroundRun: @unchecked Sendable {
  enum State: String { case running, done, expired }
  private(set) var state = State.running
  private var jobs: [Task<Void, Never>] = [], clock: Task<Void, Never>?, left = 0
  private let done: () -> Void
  init(_ d: @escaping () -> Void) { done = d }
  func start(_ work: [@Sendable () async -> Void], _ seconds: Double) {
    left = work.count
    jobs = work.map { f in Task.detached { await f(); _apxOnMain { self.returned() } } }
    clock = Task.detached {
      do { try await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) } catch { return }
      _apxOnMain { self.end(.expired) }
    }
  }
  private func returned() { left -= 1; if left == 0 { end(.done) } }
  private func end(_ s: State) {
    if state != .running { return }                            // an action that was cancelled returns as well, later
    state = s
    if s == .expired { for j in jobs { j.cancel() } }
    clock?.cancel(); clock = nil; jobs = []
    done()
  }
}

#if canImport(UIKit)
/// The control command `background`, which UIKit finds by this name once the app has SwiftUI. An app can call it too: it is how a test wakes one.
@_cdecl("apx_command_background") public func _apxBackgroundCommand(_ words: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
  let list = String(cString: words).split(separator: " ").map(String.init)
  return strdup(_ApxBackground.command(list, in: _ApxAppRunner.all.compactMap(\.scenes)))
}
#else
/// A scene without an app, for the native tests.
public final class _ApxTestScene {
  /// Has nothing in it: its turns are the scene's.
  public let window: _ApxTestWindow
  private let part: _ApxPartNode
  public init<S: Scene>(_ s: S) {
    window = _ApxTestWindow(EmptyView())
    part = S._apxPart(s, nil, _ApxContext(environment: EnvironmentValues(), host: window.host))
  }
  public var windows: Int { _apxWindows(part).count }
  public func background(_ words: String) -> String { _ApxBackground.command(words.split(separator: " ").map(String.init), in: [part]) }
}
#endif
