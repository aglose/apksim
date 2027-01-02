// The container of an app's models in SwiftUI: the environment's context, and the modifiers that set it.
import Foundation
@_exported import SwiftData  // in a file with both imports this module stands in for it
import SwiftUI

@_silgen_name("apx_gap") private func apxGap(_ what: UnsafePointer<CChar>)
func gap(_ what: String) { apxGap("SwiftData in SwiftUI: " + what) }

private struct ContextKey: EnvironmentKey {
    /// UNDOCUMENTED: what stands there before an app sets one. A context of no models: each query of it fails, and says so.
    static let defaultValue: ModelContext = {
        do { return ModelContext(try ModelContainer(for: Schema([]), configurations: ModelConfiguration(isStoredInMemoryOnly: true))) }
        catch { fatalError("no empty model container: \(error)") }
    }()
}
extension EnvironmentValues {
    public var modelContext: ModelContext {
        get { self[ContextKey.self] }
        set { self[ContextKey.self] = newValue }
    }
}

/// Makes the container when its views or scenes are first there, and only then: later values of the modifier's arguments are ignored, as documented.
@MainActor final class Maker {
    let types: [any PersistentModel.Type], inMemory: Bool, autosaves: Bool, undoes: Bool, onSetup: (Result<ModelContainer, any Error>) -> Void
    private var made: Result<ModelContainer, any Error>?
    nonisolated init(_ t: [any PersistentModel.Type], _ m: Bool, _ a: Bool, _ u: Bool, _ f: @escaping (Result<ModelContainer, any Error>) -> Void) {
        types = t; inMemory = m; autosaves = a; undoes = u; onSetup = f
    }
    /// nil when it could not be made. UNDOCUMENTED: the callback runs in the turn after that, once.
    var context: ModelContext? {
        if made == nil {
            let r = Result { try ModelContainer(for: Schema(types), configurations: ModelConfiguration(isStoredInMemoryOnly: inMemory)) }
            made = r
            if case .success(let c) = r { c.mainContext.autosaveEnabled = autosaves }
            if case .failure(let e) = r { gap("a model container that cannot be made: \(e)") }
            if undoes { gap("modelContainer(isUndoEnabled:), as changes cannot be undone") }
            let f = onSetup
            DispatchQueue.main.async { f(r) }
        }
        return try? made!.get().mainContext
    }
}
struct ContainerModifier: ViewModifier {
    @State var maker: Maker
    func body(content: Content) -> some View {
        // Without a container the views go on with the context around them.
        content.transformEnvironment(\.modelContext) { if let c = maker.context { $0 = c } }
    }
}
struct ContainerScene<Content: Scene>: Scene {
    @State var maker: Maker
    let content: Content
    @Environment(\.modelContext) private var around
    var body: some Scene { content.environment(\.modelContext, maker.context ?? around) }
}

extension View {
    @MainActor @preconcurrency public func modelContainer(_ container: ModelContainer) -> some View { environment(\.modelContext, container.mainContext) }
    @MainActor @preconcurrency public func modelContext(_ modelContext: ModelContext) -> some View { environment(\.modelContext, modelContext) }
    @MainActor @preconcurrency public func modelContainer(
        for modelType: any PersistentModel.Type, inMemory: Bool = false, isAutosaveEnabled: Bool = true, isUndoEnabled: Bool = false,
        onSetup: @escaping (Result<ModelContainer, any Error>) -> Void = { _ in }
    ) -> some View { modifier(ContainerModifier(maker: Maker([modelType], inMemory, isAutosaveEnabled, isUndoEnabled, onSetup))) }
    @MainActor @preconcurrency public func modelContainer(
        for modelTypes: [any PersistentModel.Type], inMemory: Bool = false, isAutosaveEnabled: Bool = true, isUndoEnabled: Bool = false,
        onSetup: @escaping (Result<ModelContainer, any Error>) -> Void = { _ in }
    ) -> some View { modifier(ContainerModifier(maker: Maker(modelTypes, inMemory, isAutosaveEnabled, isUndoEnabled, onSetup))) }
}
extension Scene {
    @MainActor @preconcurrency public func modelContainer(_ container: ModelContainer) -> some Scene { environment(\.modelContext, container.mainContext) }
    @MainActor @preconcurrency public func modelContext(_ modelContext: ModelContext) -> some Scene { environment(\.modelContext, modelContext) }
    @MainActor @preconcurrency public func modelContainer(
        for modelType: any PersistentModel.Type, inMemory: Bool = false, isAutosaveEnabled: Bool = true, isUndoEnabled: Bool = false,
        onSetup: @escaping (Result<ModelContainer, any Error>) -> Void = { _ in }
    ) -> some Scene { ContainerScene(maker: Maker([modelType], inMemory, isAutosaveEnabled, isUndoEnabled, onSetup), content: self) }
    @MainActor @preconcurrency public func modelContainer(
        for modelTypes: [any PersistentModel.Type], inMemory: Bool = false, isAutosaveEnabled: Bool = true, isUndoEnabled: Bool = false,
        onSetup: @escaping (Result<ModelContainer, any Error>) -> Void = { _ in }
    ) -> some Scene { ContainerScene(maker: Maker(modelTypes, inMemory, isAutosaveEnabled, isUndoEnabled, onSetup), content: self) }
}
