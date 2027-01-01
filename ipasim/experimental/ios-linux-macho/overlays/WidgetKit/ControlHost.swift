// The controls that the app's own binary has (those of its extensions are not loaded), as Control Center would show them: on a page of ours, and
// for the `control` command. They run in the app.
import AppIntents
import SwiftUI
import UIKit

@MainActor protocol AnyControlTemplate { func tile(_ t: inout ControlTile) }
@MainActor protocol AnyControlConfiguration { func describe(_ c: Control) }

struct ControlTile {
    var label = AnyView(EmptyView()), value: AnyView?, isOn: Bool?, tint: Color?, disabled = false
    var act: (Bool) async throws -> Void = { _ in }
}
extension ControlWidgetButton: AnyControlTemplate {
    func tile(_ t: inout ControlTile) {
        t.label = AnyView(label())
        if let actionLabel { t.value = AnyView(actionLabel(false)) }
        if let intent = action as? any AppIntent { t.act = { _ in _ = try await _ApxIntents.run(intent, speaks: true) } }
    }
}
extension ControlWidgetToggle: AnyControlTemplate {
    func tile(_ t: inout ControlTile) {
        t.label = AnyView(label())
        t.isOn = isOn
        t.value = valueLabel.map { AnyView($0(isOn)) }
        t.act = set
    }
}
extension ModifiedTemplate: AnyControlTemplate {
    func tile(_ t: inout ControlTile) {
        fill(&t, body)
        if let tint { t.tint = tint }
        t.disabled = t.disabled || disabled
    }
}
@MainActor private func fill<T: ControlWidgetTemplate>(_ t: inout ControlTile, _ template: T) {
    if let known = template as? any AnyControlTemplate { known.tile(&t) } else if T.Body.self != Never.self { fill(&t, template.body) }
}
extension StaticControlConfiguration: AnyControlConfiguration {
    func describe(_ c: Control) {
        c.kind = kind
        c.make = { [content] in
            var t = ControlTile()
            fill(&t, try await content())
            return t
        }
    }
}
extension AppIntentControlConfiguration: AnyControlConfiguration {
    func describe(_ c: Control) {
        c.kind = kind
        c.make = { [content] in
            var t = ControlTile()
            fill(&t, try await content(Configuration()))  // with the values that its parameters begin with
            return t
        }
    }
}
extension ConfiguredControl: AnyControlConfiguration {
    func describe(_ c: Control) {
        visit(body, c)
        switch option {
        case .name(let name): c.name = String(localized: name)
        case .description(let text): c.text = String(localized: text)
        case .prompt: break
        }
    }
}
@MainActor private func visit<C: ControlWidgetConfiguration>(_ configuration: C, _ c: Control) {
    if let known = configuration as? any AnyControlConfiguration { known.describe(c) } else if C.Body.self != Never.self { visit(configuration.body, c) }
}

@MainActor final class Control: ObservableObject, Identifiable {
    var kind = "", name = "", text = ""
    var make: () async throws -> ControlTile = { ControlTile() }
    @Published var tile: ControlTile?
    @Published var problem: String?
    init(_ widget: some ControlWidget) { visit(widget.body, self) }
    static func of(_ type: any ControlWidget.Type) -> Control {
        func make<W: ControlWidget>(_ type: W.Type) -> Control { Control(type.init()) }
        return make(type)
    }
    func load() async {
        do { tile = try await make(); problem = nil } catch { problem = "\(error)" }
    }
    /// nil: a button's press, or the other state of a toggle.
    func press(_ on: Bool?) async -> String {
        if tile == nil { await load() }
        guard let tile else { return "failed: \(problem ?? "")" }
        if tile.disabled { return "failed: it is disabled" }
        do { try await tile.act(on ?? !(tile.isOn ?? false)) } catch {
            problem = "\(error)"
            return "failed: \(error)"
        }
        await load()  // as the system does after each action
        return "ok" + (self.tile?.isOn.map { $0 ? " on" : " off" } ?? "")
    }
}

@MainActor final class ControlHost {
    static let shared = ControlHost()
    private(set) lazy var controls: [Control] = _ApxIntents.conforming(to: "$s7SwiftUI13ControlWidgetMp").compactMap { $0 as? any ControlWidget.Type }
        .map(Control.of).sorted { $0.kind < $1.kind }
    private var window: UIWindow?, last = "none", isLoaded = false

    func reload(_ kind: String?) {
        guard isLoaded else { return }  // nobody has looked at them
        for c in controls where kind == nil || c.kind == kind { Task { await c.load() } }
    }
    func command(_ words: [String]) -> String {
        isLoaded = true
        switch words.first {
        case nil, "list": return controls.isEmpty ? "none" : controls.map(\.kind).joined(separator: " ")
        case "result": return last
        case "page":
            if words.last == "off" { return close() }
            guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return "error: no scene" }
            let w = UIWindow(windowScene: scene)
            w.windowLevel = .alert + 100
            w.rootViewController = UIHostingController(rootView: ControlPage(controls: controls) { _ = self.close() })
            w.isHidden = false
            window = w
            reload(nil)
            return "ok"
        case let kind?:
            guard let c = controls.first(where: { $0.kind == kind }) else { return "error: the app has no control called \(kind)" }
            let on: Bool?
            switch words.dropFirst().first { case nil: on = nil; case "on": on = true; case "off": on = false; default: return "error: control KIND [on|off]" }
            last = "running"
            Task { last = await c.press(on) }
            return "started"
        }
    }
    private func close() -> String {
        window?.isHidden = true
        window = nil
        return "ok"
    }
}

private struct ControlPage: View {
    let controls: [Control], close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Controls").font(.title2.bold())
                Spacer()
                Button("Done", action: close)
            }
            if controls.isEmpty { Text("This app has no controls of its own.").foregroundStyle(.secondary) }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) { ForEach(controls) { ControlCell(control: $0) } }
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .systemGroupedBackground))
    }
}
private struct ControlCell: View {
    @ObservedObject var control: Control
    var body: some View {
        let on = control.tile?.isOn == true
        Button { Task { _ = await control.press(nil) } } label: {
            VStack(alignment: .leading, spacing: 4) {
                if let tile = control.tile {
                    tile.label.font(.headline)
                    if let value = tile.value { value.font(.subheadline) } else if let isOn = tile.isOn { Text(isOn ? "On" : "Off").font(.subheadline) }
                } else { Text(control.problem ?? "…") }
                if !control.name.isEmpty { Text(control.name).font(.caption).opacity(0.7) }
            }
            .foregroundStyle(on ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20).fill(on ? control.tile?.tint ?? .accentColor : Color(uiColor: .secondarySystemGroupedBackground)))
        }
        .buttonStyle(.plain)
        .disabled(control.tile?.disabled ?? false)
    }
}

@_cdecl("apx_command_control") public func _apxControlCommand(_ words: UnsafePointer<CChar>) -> UnsafeMutablePointer<CChar>? {
    let list = String(cString: words).split(separator: " ").map(String.init)
    return MainActor.assumeIsolated { strdup(ControlHost.shared.command(list)) }
}
