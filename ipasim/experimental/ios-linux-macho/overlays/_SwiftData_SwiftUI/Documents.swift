// DocumentGroup for models: each document is a store of its own.
import Foundation
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// UNDOCUMENTED: it has no members.
public struct ModelDocument {}

/// How the documents of a group are opened and made.
@MainActor private final class Stores {
    typealias Opened = Result<ModelContainer, any Error>
    let types: [any PersistentModel.Type], plan: (any SchemaMigrationPlan.Type)?, saves: Bool, prepare: ((ModelContext) -> Void)?
    nonisolated init(_ t: [any PersistentModel.Type], _ p: (any SchemaMigrationPlan.Type)?, _ s: Bool, _ f: ((ModelContext) -> Void)?) { types = t; plan = p; saves = s; prepare = f }
    private func container(_ url: URL, _ saves: Bool) throws -> ModelContainer {
        try ModelContainer(for: Schema(types), migrationPlan: plan, configurations: ModelConfiguration(url: url, allowsSave: saves))
    }
    func create(_ url: URL) throws {
        let c = try container(url, true)
        prepare?(c.mainContext)
        try c.mainContext.save()
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url) }
    }
    func open(_ url: URL) -> Opened {
        let opened = Result { try container(url, saves) }
        if case .failure(let e) = opened { gap("a document that is no store of the app's: \(e)") }
        return opened
    }
    func close(_ opened: Opened) {
        guard case .success(let c) = opened, saves, c.mainContext.hasChanges else { return }
        do { try c.mainContext.save() } catch { gap("a document that cannot be saved: \(error)") }
    }
}
private struct Page<Content: View>: View {
    let opened: Stores.Opened, content: () -> Content
    var body: some View {
        switch opened {
        case .success(let c): content().modelContext(c.mainContext)
        case .failure: Text("The document could not be opened.")
        }
    }
}

/// `prepareDocument` fills a new one before it is opened.
extension DocumentGroup where Document == ModelDocument {
    nonisolated private init(_ s: Stores, _ type: UTType, _ content: @escaping () -> Content) {
        self.init(_apxStores: type, isEditable: s.saves, create: { u in try MainActor.assumeIsolated { try s.create(u) } },
                  open: { u in MainActor.assumeIsolated { s.open(u) } }, close: { o in MainActor.assumeIsolated { s.close(o) } }) {
            Page(opened: $0, content: content)
        }
    }
    nonisolated public init(editing modelType: any PersistentModel.Type, contentType: UTType, @ViewBuilder editor: @escaping () -> Content, prepareDocument: @escaping (ModelContext) -> Void = { _ in }) {
        self.init(Stores([modelType], nil, true, prepareDocument), contentType, editor)
    }
    nonisolated public init(editing modelTypes: [any PersistentModel.Type], contentType: UTType, @ViewBuilder editor: @escaping () -> Content, prepareDocument: @escaping (ModelContext) -> Void = { _ in }) {
        self.init(Stores(modelTypes, nil, true, prepareDocument), contentType, editor)
    }
    nonisolated public init(editing contentType: UTType, migrationPlan: any SchemaMigrationPlan.Type, @ViewBuilder editor: @escaping () -> Content, prepareDocument: @escaping (ModelContext) -> Void = { _ in }) {
        self.init(Stores(migrationPlan.schemas.last?.models ?? [], migrationPlan, true, prepareDocument), contentType, editor)
    }
    nonisolated public init(viewing modelType: any PersistentModel.Type, contentType: UTType, @ViewBuilder viewer: @escaping () -> Content) {
        self.init(Stores([modelType], nil, false, nil), contentType, viewer)
    }
    nonisolated public init(viewing modelTypes: [any PersistentModel.Type], contentType: UTType, @ViewBuilder viewer: @escaping () -> Content) {
        self.init(Stores(modelTypes, nil, false, nil), contentType, viewer)
    }
    nonisolated public init(viewing contentType: UTType, migrationPlan: any SchemaMigrationPlan.Type, @ViewBuilder viewer: @escaping () -> Content) {
        self.init(Stores(migrationPlan.schemas.last?.models ?? [], migrationPlan, false, nil), contentType, viewer)
    }
}
