import SwiftUI

struct MessageList: View {
    let mailbox: Mailbox
    @Binding var selection: Set<Message.ID>
    let compose: (Draft) -> Void

    @Environment(MailStore.self) private var store
    @State private var editMode = EditMode.inactive
    @State private var query = ""
    @State private var tokens: [SenderToken] = []
    @State private var scope = SearchScope.mailbox
    @State private var onlyUnread = false
    @State private var isConfirmingDelete = false

    private var isSearching: Bool { !query.isEmpty || !tokens.isEmpty }
    private var shown: [Message] {
        let found = isSearching ? store.search(query, tokens: tokens.map(\.person), scope: scope, in: mailbox) : store.messages(in: mailbox)
        return onlyUnread ? found.filter { !$0.isRead } : found
    }
    private var suggestions: [SenderToken] {
        guard !query.isEmpty, tokens.isEmpty else { return [] }
        return Set(store.messages.map(\.from)).filter { $0.name.localizedStandardContains(query) }.map(SenderToken.init)
            .sorted { $0.person.name < $1.person.name }
    }

    var body: some View {
        List(selection: $selection) {
            ForEach(shown) { message in
                MessageRow(message: message)
                    .swipeActions(edge: .trailing) {
                        Button("Delete", systemImage: "trash", role: .destructive) { move([message.id], to: .trash) }
                        Button("Archive", systemImage: "archivebox") { move([message.id], to: .archive) }
                            .tint(.purple)
                    }
                    .swipeActions(edge: .leading, allowsFullSwipe: true) {
                        Button(message.isRead ? "Unread" : "Read", systemImage: "envelope.open") {
                            store.setRead(!message.isRead, [message.id])
                        }
                        .tint(.blue)
                    }
                    .contextMenu {
                        Button(message.isFlagged ? "Remove Flag" : "Flag", systemImage: "flag") { store.toggleFlag(message.id) }
                        Menu("Move To") {
                            ForEach(Mailbox.allCases.filter { $0 != .flagged && $0 != mailbox }) { target in
                                Button(target.rawValue) { move([message.id], to: target) }
                            }
                        }
                    }
            }
        }
        .listStyle(.plain)
        .overlay {
            if shown.isEmpty {
                if isSearching { ContentUnavailableView.search(text: query) } else {
                    ContentUnavailableView("No Mail", systemImage: mailbox.symbol, description: Text("Nothing in \(mailbox.rawValue)."))
                }
            }
        }
        .searchable(text: $query, tokens: $tokens, prompt: "Search Mail") { Label($0.person.name, systemImage: "person") }
        .searchScopes($scope) { ForEach(SearchScope.allCases, id: \.self) { Text($0.rawValue) } }
        .searchSuggestions {
            ForEach(suggestions) { token in
                Label("From \(token.person.name)", systemImage: "person.crop.circle").searchCompletion(token)
            }
        }
        .refreshable { await store.refresh() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .environment(\.editMode, $editMode)
        .confirmationDialog("Delete \(selection.count) messages?", isPresented: $isConfirmingDelete, titleVisibility: .visible) {
            Button("Move to Trash", role: .destructive) { finish { store.move($0, to: .trash) } }
        }
    }

    private var title: String {
        editMode.isEditing && !selection.isEmpty ? "\(selection.count) Selected" : mailbox.rawValue
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            Button(editMode.isEditing ? "Done" : "Select") {
                withAnimation {
                    selection = []
                    editMode = editMode.isEditing ? .inactive : .active
                }
            }
        }
        ToolbarItemGroup(placement: .bottomBar) {
            if editMode.isEditing {
                Button("Mark Read") { finish { store.setRead(true, $0) } }.disabled(selection.isEmpty)
                Spacer()
                Button("Archive") { finish { store.move($0, to: .archive) } }.disabled(selection.isEmpty)
                Spacer()
                Button("Trash") { isConfirmingDelete = true }.disabled(selection.isEmpty)
            } else {
                Toggle("Only Unread", systemImage: "line.3.horizontal.decrease.circle", isOn: $onlyUnread)
                Spacer()
                Text("\(store.unread(in: mailbox)) Unread").font(.caption)
                Spacer()
                Button("Compose", systemImage: "square.and.pencil") { compose(Draft()) }
            }
        }
    }

    private func move(_ ids: Set<Message.ID>, to target: Mailbox) {
        withAnimation {
            store.move(ids, to: target)
            selection.subtract(ids)
        }
    }

    private func finish(_ action: (Set<Message.ID>) -> Void) {
        withAnimation {
            action(selection)
            selection = []
            editMode = .inactive
        }
    }
}

struct SenderToken: Identifiable, Hashable {
    let person: Person
    var id: String { person.address }
}

struct MessageRow: View {
    let message: Message
    @ScaledMetric private var dot = 9.0

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(message.isRead ? AnyShapeStyle(.clear) : AnyShapeStyle(.tint))
                .frame(width: dot, height: dot)
                .padding(.top, 6)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(message.from.name).font(.headline)
                    if message.isFlagged {
                        Image(systemName: "flag.fill").foregroundStyle(.orange).imageScale(.small).accessibilityLabel("Flagged")
                    }
                    Spacer()
                    Text(message.date, format: .dateTime.day().month(.abbreviated)).font(.caption).foregroundStyle(.secondary)
                }
                Text(message.subject).font(.subheadline).lineLimit(1)
                Text(message.preview).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 4)
    }
}
