// Runs an intent as the system would: it asks for the values that are missing, performs it, asks again when it says so, shows what it says, and
// opens what it opens. The question's sheets are ours, and the user is the one in front of the app: there is no Siri and no Shortcuts.
import Darwin
import Foundation

@_silgen_name("ApxSystemAlert")
private func systemAlert(_ title: NSString?, _ message: NSString?, _ buttons: NSArray, _ done: @escaping @convention(block) (Int) -> Void)
@_silgen_name("ApxSystemAsk")
private func systemAsk(_ title: NSString?, _ message: NSString?, _ keyboard: Int, _ done: @escaping @convention(block) (NSString?) -> Void)

func prompt(_ title: String, _ message: String?, _ buttons: [String]) async throws -> Int {
    await withCheckedContinuation { done in
        DispatchQueue.main.async { systemAlert(title as NSString, message as NSString?, buttons as NSArray) { done.resume(returning: $0) } }
    }
}
@_silgen_name("ApxSystemCard")
private func systemCard(_ title: NSString, _ message: NSString?, _ content: AnyObject, _ buttons: NSArray, _ done: @escaping @convention(block) (Int) -> Void) -> Unmanaged<AnyObject>
@_silgen_name("ApxSystemCardShow") private func systemCardShow(_ card: AnyObject, _ content: AnyObject)

/// The cards on the screen, the last in front, each with the intent that makes its view, if one does.
@MainActor private var cards: [Card] = []
@MainActor private final class Card {
    let card: AnyObject, intent: (any AppIntent)?
    /// How often the view was asked for again, and which of these it shows: an answer that comes after a later one's is of the past.
    var asked = 0, shown = 0
    init(_ card: AnyObject, _ intent: (any AppIntent)?) { (self.card, self.intent) = (card, intent) }
}
/// The index of the button. `from`: the intent that made the view and makes it again.
@MainActor func show(_ view: _SnippetViewContainer, _ title: String, _ message: String?, _ buttons: [String], from intent: (any AppIntent)? = nil) async -> Int {
    var card: AnyObject?
    let i = await withCheckedContinuation { done in
        card = systemCard(title as NSString, message as NSString?, view.make(), buttons as NSArray) { done.resume(returning: $0) }.takeUnretainedValue()
        cards.append(Card(card!, intent))
    }
    cards.removeAll { $0.card === card }
    return i
}
/// The index of the one that the user picks. Cancel ends the intent.
func choose(_ title: String, _ message: String?, _ values: [String]) async throws -> Int {
    let i = try await prompt(title, message, values + ["Cancel"])
    if i == values.count { throw AppIntentError(.cancelled) }
    return i
}
func answer(_ title: String, _ message: String?, _ keyboard: Int) async throws -> String {
    let text: String? = await withCheckedContinuation { done in systemAsk(title as NSString, message as NSString?, keyboard) { done.resume(returning: $0 as String?) } }
    guard let text else { throw AppIntentError(.cancelled) }
    return text
}

public struct AppIntentError: Error, CustomLocalizedStringResourceConvertible {
    enum Kind {
        case needsValue(any AnyParameter, IntentDialog?), needsChoice(IntentDialog?, () async throws -> Void)
        case message(String), cancelled, restart
    }
    let kind: Kind
    init(_ kind: Kind) { self.kind = kind }
    var isCancelled: Bool { if case .cancelled = kind { return true } else { return false } }
    public static var restartPerform: AppIntentError { AppIntentError(.restart) }
    public var localizedStringResource: LocalizedStringResource {
        switch kind {
        case .needsValue(_, let dialog), .needsChoice(let dialog, _): return dialog?.text ?? "A value is missing."
        case .message(let text): return LocalizedStringResource(stringLiteral: text)
        case .cancelled: return "The request was canceled."
        case .restart: return "The action starts again."
        }
    }
}
extension AppIntentError: Equatable {
    /// Those with a question are the same when they are about the same parameter; what a choice is about does not show.
    public static func == (a: Self, b: Self) -> Bool {
        switch (a.kind, b.kind) {
        case (.needsValue(let p, let x), .needsValue(let q, let y)): return p === q && x?.text == y?.text && x?.supporting == y?.supporting
        case (.message(let x), .message(let y)): return x == y
        case (.cancelled, .cancelled), (.restart, .restart): return true
        default: return false
        }
    }
}
extension AppIntentError: CustomStringConvertible { public var description: String { String(localized: localizedStringResource) } }

public struct ConfirmationActionName: Sendable {
    let accept: LocalizedStringResource, deny: LocalizedStringResource
    public static func custom(acceptLabel: LocalizedStringResource, acceptAlternatives: [LocalizedStringResource] = [], denyLabel: LocalizedStringResource,
                              denyAlternatives: [LocalizedStringResource] = [], destructive: Bool = false) -> Self { Self(accept: acceptLabel, deny: denyLabel) }
    private init(accept: LocalizedStringResource, deny: LocalizedStringResource = "Cancel") { (self.accept, self.deny) = (accept, deny) }
    public static let `continue` = Self(accept: "Continue"), add = Self(accept: "Add"), addData = Self(accept: "Add Data"), book = Self(accept: "Book"), buy = Self(accept: "Buy")
    public static let call = Self(accept: "Call"), checkIn = Self(accept: "Check In"), create = Self(accept: "Create"), `do` = Self(accept: "Do"), download = Self(accept: "Download")
    public static let filter = Self(accept: "Filter"), find = Self(accept: "Find"), get = Self(accept: "Get"), go = Self(accept: "Go"), log = Self(accept: "Log")
    public static let open = Self(accept: "Open"), order = Self(accept: "Order"), pay = Self(accept: "Pay"), play = Self(accept: "Play"), playSound = Self(accept: "Play Sound")
    public static let post = Self(accept: "Post"), request = Self(accept: "Request"), run = Self(accept: "Run"), search = Self(accept: "Search"), send = Self(accept: "Send")
    public static let set = Self(accept: "Set"), share = Self(accept: "Share"), start = Self(accept: "Start"), startNavigation = Self(accept: "Start Navigation")
    public static let toggle = Self(accept: "Toggle"), turnOff = Self(accept: "Turn Off"), turnOn = Self(accept: "Turn On"), view = Self(accept: "View")
}
public struct ConfirmationConditions: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
}
extension AppIntent {
    private func confirm(_ message: String?, _ action: ConfirmationActionName, _ view: _SnippetViewContainer? = nil) async throws {
        let title = String(localized: Self.title), buttons = [String(localized: action.deny), String(localized: action.accept)]
        let i = if let view { await show(view, title, message, buttons) } else { try await prompt(title, message, buttons) }
        if i != 1 { throw AppIntentError(.cancelled) }
    }
    /// Returns when the user agrees, and throws otherwise, which ends the intent.
    public func requestConfirmation() async throws { try await confirm(nil, .continue) }
    public func requestConfirmation<Result: IntentResult>(result: Result, confirmationActionName: ConfirmationActionName = .continue, showPrompt: Bool = true) async throws {
        let r = result as? any AnyResult, view = r?.shows as? _SnippetViewContainer
        try await confirm(view == nil ? r?.said?.spoken : r?.said?.beside, confirmationActionName, view)
    }
    public func requestConfirmation(conditions: ConfirmationConditions = [], actionName: ConfirmationActionName = .continue, dialog: IntentDialog) async throws {
        try await confirm(dialog.spoken, actionName)
    }
    @available(iOS 26.0, *)
    public func requestConfirmation<Snippet: SnippetIntent>(conditions: ConfirmationConditions = [], actionName: ConfirmationActionName = .continue,
                                                            dialog: IntentDialog? = nil, showDialogAsPrompt: Bool = true, snippetIntent: Snippet) async throws {
        let maker = _ApxIntents.copy(snippetIntent)
        let result = try await maker.perform()
        let view = (result as? any AnyResult)?.shows as? _SnippetViewContainer
        try await confirm(dialog?.beside ?? (result as? any AnyResult)?.said?.beside, actionName, view)
    }
    @available(iOS 26.0, *)
    @discardableResult
    public func requestConfirmation<Snippet: SnippetIntent>(conditions: ConfirmationConditions = [], actionName: ConfirmationActionName = .continue,
                                                            dialog: IntentDialog? = nil, showDialogAsPrompt: Bool = true, snippetIntent: Snippet) async throws -> Snippet.PerformResult.Value where Snippet.PerformResult: ReturnsValue {
        let maker = _ApxIntents.copy(snippetIntent)
        let result = try await maker.perform()
        let view = (result as? any AnyResult)?.shows as? _SnippetViewContainer
        try await confirm(dialog?.beside ?? (result as? any AnyResult)?.said?.beside, actionName, view)
        guard let value = result.value else { throw AppIntentError(.message("The snippet intent returned no value.")) }
        return value
    }
}
extension ForegroundContinuableIntent {
    /// The app is in the foreground here at all times, so there is nothing to ask unless it has something to say.
    public func requestToContinueInForeground<T: Sendable>(_ dialog: IntentDialog? = nil, continuation: @MainActor () async throws -> T) async throws -> T {
        if let dialog { try await requestConfirmation(dialog: dialog) }
        return try await continuation()
    }
}

/// For the overlays above this one.
public enum _ApxIntents {
    @TaskLocal static var depth = 0
    static func parameters(_ intent: any AppIntent) -> [(name: String, parameter: any AnyParameter)] {
        Mirror(reflecting: intent).children.compactMap { child in
            guard let label = child.label, let p = child.value as? any AnyParameter else { return nil }
            return (label.hasPrefix("_") ? String(label.dropFirst()) : label, p)
        }
    }
    /// The intent with parameters of its own: what a button or a control was made with stays as it is, whatever the user is asked and `perform` sets,
    /// and what `perform` leaves behind keeps its values. A parameter is an object, so its address stands in the intent's own memory.
    static func copy<I: AppIntent>(_ intent: I) -> I {
        guard !(I.self is AnyClass) else { return intent }
        var copy = intent
        let all = parameters(intent).map(\.parameter)
        withUnsafeMutableBytes(of: &copy) { bytes in
            var at = 0
            for p in all {  // in the order of the fields
                let address = Unmanaged.passUnretained(p as AnyObject).toOpaque()
                while at + 8 <= bytes.count, bytes.load(fromByteOffset: at, as: UnsafeMutableRawPointer?.self) != address { at += 8 }
                guard at + 8 <= bytes.count else { return }
                bytes.storeBytes(of: Unmanaged.passRetained(p.copy() as AnyObject).toOpaque(), toByteOffset: at, as: UnsafeMutableRawPointer.self)
                Unmanaged.passUnretained(p as AnyObject).release()
                at += 8
            }
        }
        return copy
    }
    /// What it answered, in words. `speaks`: its dialog and its view are shown. `tapped`: by a button or a toggle, whose view is made again; what
    /// it answers is shown if that is on a card, documented as the next of a sequence of snippets, and has no place otherwise.
    /// UNDOCUMENTED: what becomes of the card before; here it is under the new one.
    @discardableResult public static func run(_ given: any AppIntent, speaks: Bool, tapped: Bool = false) async throws -> String {
        let shows: Bool = if tapped { await !cards.isEmpty } else { speaks }
        let intent = copy(given)
        guard depth < 10 else { throw AppIntentError(.message("The intents open one another without end.")) }
        let result = try await finish(intent)
        if tapped { await again() }
        var words = "ok"
        guard let r = result as? any AnyResult else { return words }
        if let v = r.returned { words += " value: \(shown(v))" }
        if let d = r.said {
            words += " dialog: \(d.spoken)"
        }
        var view: _SnippetViewContainer?, maker: (any AppIntent)?
        // UNDOCUMENTED: what goes round the view; here the intent's title, its dialog and a button.
        if let v = r.shows as? _SnippetViewContainer {
            words += " view"
            view = v
            if #available(iOS 26.0, *), intent is any SnippetIntent { maker = intent }
        } else if let s = (r.shows as? _SnippetIntentContainer)?.intent {
            words += " view of \(name(type(of: s)))"
            if shows {
                maker = copy(s)
                view = try await self.view(of: maker!)
            }
        }
        if let view, shows {
            var buttons = ["Done"]
            if let action = r.actionButtonIntent { buttons.insert(title(action), at: 0) }
            let tappedIdx = await show(view, title(intent), r.said?.beside, buttons, from: maker)
            if let action = r.actionButtonIntent, tappedIdx == 0 {
                let more = try await $depth.withValue(depth + 1) { try await run(action, speaks: speaks, tapped: tapped) }
                words += " actionButton \(name(type(of: action))): \(more)"
            }
        } else if let action = r.actionButtonIntent {
            words += " actionButton \(name(type(of: action)))"
            if speaks {
                let buttons = [title(action), "OK"]
                let tappedIdx = try await prompt(title(intent), r.said?.spoken, buttons)
                if tappedIdx == 0 {
                    let more = try await $depth.withValue(depth + 1) { try await run(action, speaks: speaks, tapped: tapped) }
                    words += ": \(more)"
                }
            }
        } else if let d = r.said, speaks { _ = try await prompt(title(intent), d.spoken, ["OK"]) }
        if let next = r.next {
            let more = try await $depth.withValue(depth + 1) { try await run(next, speaks: speaks, tapped: tapped) }
            words += " opened \(name(type(of: next))): \(more)"
        }
        return words
    }
    /// Asks for what is missing, and performs it until it is content.
    private static func finish(_ intent: any AppIntent) async throws -> any IntentResult {
        for (_, p) in parameters(intent) where p.isMissing { try await p.askForValue(nil) }
        while true {
            do { return try await perform(intent) } catch let e as AppIntentError {
                switch e.kind {
                case .needsValue(let p, let dialog): try await p.askForValue(dialog)
                case .needsChoice(_, let ask): try await ask()
                case .restart: continue
                default: throw e
                }
            }
        }
    }
    private static func view(of intent: any AppIntent) async throws -> _SnippetViewContainer? { (try await finish(intent) as? any AnyResult)?.shows as? _SnippetViewContainer }
    /// Makes the views again that intents have made, those of one type or all: documented after each button and toggle in them.
    @MainActor public static func again(_ type: String? = nil) async {
        for c in cards {
            guard let intent = c.intent, type == nil || fullName(of: Swift.type(of: intent)) == type else { continue }
            c.asked += 1
            let mine = c.asked
            do {
                guard let v = try await view(of: intent), mine > c.shown, cards.contains(where: { $0 === c }) else { continue }
                c.shown = mine
                systemCardShow(c.card, v.make())
            } catch { NSLog("the view of %@ failed: %@", name(Swift.type(of: intent)), String(describing: error)) }
        }
    }
    private static func perform<I: AppIntent>(_ intent: I) async throws -> any IntentResult { try await intent.perform() }
    static func title<I: AppIntent>(_ intent: I) -> String { String(localized: I.title) }
    static func name(_ type: Any.Type) -> String { String(describing: type) }

    /// The intent with this as its value, for one that sets something.
    public static func setting<I: AppIntent>(_ intent: I, to value: Any) -> I {
        func set<S: SetValueIntent>(_ s: S) -> Any {
            var s = copy(s)
            if let v = value as? S.ValueType { s.value = v }
            return s
        }
        return (intent as? any SetValueIntent).map { set($0) as! I } ?? intent
    }

    // ---- The app's own: types of its image that say they are intents ----
    // Swift lists each conformance of an image in __swift5_proto: docs/ABI/TypeMetadata.md of the Swift project.
    public static func conforming(to descriptor: String) -> [Any.Type] {
        guard let wanted = dlsym(UnsafeMutableRawPointer(bitPattern: -2), descriptor) else { return [] }
        func at(_ p: UnsafeRawPointer, _ mask: Int32 = 0) -> UnsafeRawPointer? {
            let offset = p.load(as: Int32.self)
            guard offset != 0 else { return nil }
            let to = p + Int(offset & ~mask)
            return offset & mask == 0 ? to : to.load(as: UnsafeRawPointer?.self)
        }
        var found: [Any.Type] = []
        let home = Bundle.main.bundlePath + "/"
        for i in 0..<dyldCount() {
            guard let path = dyldName(i), String(cString: path).hasPrefix(home), let header = dyldHeader(i) else { continue }
            var size: UInt = 0
            guard let list = sectionData(header, "__TEXT", "__swift5_proto", &size) else { continue }
            for n in 0..<Int(size) / 4 {
                guard let c = at(list + n * 4), at(c, 1) == UnsafeRawPointer(wanted) else { continue }
                let kind = (c + 12).load(as: UInt32.self) >> 3 & 7
                guard kind < 2, let d = at(c + 4).flatMap({ kind == 0 ? $0 : $0.load(as: UnsafeRawPointer?.self) }) else { continue }
                let flags = d.load(as: UInt32.self)
                guard (16...18).contains(flags & 31), flags & 128 == 0, let access = at(d + 12) else { continue }  // no generic ones
                let type = unsafeBitCast(access, to: (@convention(c) (Int) -> UnsafeRawPointer).self)(0)
                found.append(unsafeBitCast(type, to: Any.Type.self))
            }
        }
        return found
    }
    static var all: [any AppIntent.Type] { conforming(to: "$s10AppIntents0A6IntentMp").compactMap { $0 as? any AppIntent.Type }.sorted { name($0) < name($1) } }

    // ---- intent [NAME [KEY=VALUE]...] | intent result ----
    @MainActor private static var last = "none"
    @MainActor static func command(_ words: [String]) -> String {
        guard let first = words.first, first != "list" else {
            let lines = all.map { type -> String in
                let p = parameters(type.init()).map { $0.name + ($0.parameter.isMissing ? "" : "?") }
                return name(type) + (p.isEmpty ? "" : "(" + p.joined(separator: ", ") + ")")
            }
            return lines.isEmpty ? "none" : lines.joined(separator: " ")
        }
        if first == "result" { return last }
        if last == "running" { return "error: another intent is running" }
        guard let type = all.first(where: { name($0) == first || $0.persistentIdentifier == first }) else { return "error: the app has no intent called \(first)" }
        let intent = type.init(), known = parameters(intent)
        var values: [(any AnyParameter, String)] = []
        for word in words.dropFirst() {
            let split = word.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            if split.count == 2, let p = known.first(where: { $0.name == split[0] }) { values.append((p.parameter, String(split[1]))) }
            else if values.isEmpty { return "error: \(first) has no parameter \(split[0]), only \(known.map(\.name).joined(separator: ", "))" }
            else { values[values.count - 1].1 += " " + word }  // a value may have spaces
        }
        last = "running"
        Task { @MainActor in
            do {
                for (p, text) in values {
                    guard try await p.read(text) else { throw AppIntentError(.message("“\(text)” is not a value of the parameter.")) }
                }
                last = try await run(intent, speaks: true)
            } catch {
                // An error that has something to say is told, as a dialog is.
                let text = shown(error)
                last = "failed: \(text)"
                if error is any CustomLocalizedStringResourceConvertible, (error as? AppIntentError)?.isCancelled != true {
                    _ = try? await prompt(String(localized: type.title), text, ["OK"])
                }
            }
        }
        return "started"
    }
}
@_silgen_name("getsectiondata") private func sectionData(_ h: UnsafeRawPointer, _ segment: UnsafePointer<CChar>, _ section: UnsafePointer<CChar>, _ size: UnsafeMutablePointer<UInt>) -> UnsafeRawPointer?
@_silgen_name("_dyld_image_count") private func dyldCount() -> UInt32
@_silgen_name("_dyld_get_image_name") private func dyldName(_ i: UInt32) -> UnsafePointer<CChar>?
@_silgen_name("_dyld_get_image_header") private func dyldHeader(_ i: UInt32) -> UnsafeRawPointer?

/// The control command, which UIKit finds by this name once the app has this library.
@_cdecl("apx_command_intent") public func _apxIntentCommand(_ words: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let list = String(cString: words).split(separator: " ").map(String.init)
    return MainActor.assumeIsolated { strdup(_ApxIntents.command(list)) }
}
