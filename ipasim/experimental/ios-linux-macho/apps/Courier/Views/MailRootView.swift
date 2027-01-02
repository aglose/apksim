import SwiftUI

struct MailRootView: View {
    @Environment(MailStore.self) private var store
    @State private var mailbox: Mailbox? = .inbox
    @State private var selection: Set<Message.ID> = []
    @State private var columns = NavigationSplitViewVisibility.all
    @State private var compactColumn = NavigationSplitViewColumn.content
    @State private var draft: Draft?

    var body: some View {
        NavigationSplitView(columnVisibility: $columns, preferredCompactColumn: $compactColumn) {
            MailboxList(selection: $mailbox)
        } content: {
            if let mailbox {
                MessageList(mailbox: mailbox, selection: $selection, compose: { draft = $0 })
                    .id(mailbox)
            } else {
                ContentUnavailableView("No Mailbox Selected", systemImage: "tray.2")
            }
        } detail: {
            if selection.count > 1 {
                ContentUnavailableView("\(selection.count) Messages Selected", systemImage: "envelope.badge")
            } else if let id = selection.first, store[id] != nil {
                MessageDetail(id: id, compose: { draft = $0 }, close: { selection = [] })
                    .id(id)
            } else {
                ContentUnavailableView("No Message Selected", systemImage: "envelope")
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: mailbox) { selection = [] }
        .sheet(item: $draft) { ComposeView(draft: $0) }
    }
}

struct MailboxList: View {
    @Environment(MailStore.self) private var store
    @Binding var selection: Mailbox?

    var body: some View {
        List(selection: $selection) {
            Section("Mailboxes") {
                ForEach(Mailbox.allCases) { mailbox in
                    NavigationLink(value: mailbox) {
                        Label(mailbox.rawValue, systemImage: mailbox.symbol)
                    }
                    .badge(store.unread(in: mailbox))
                    .accessibilityIdentifier("mailbox-\(mailbox.rawValue)")
                }
            }
        }
        .listStyle(.sidebar)
        .navigationTitle("Courier")
        .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 300)
        .safeAreaInset(edge: .bottom) {
            if let date = store.lastRefresh {
                Text("Updated \(date, style: .time)").font(.footnote).foregroundStyle(.secondary).padding(8)
            }
        }
    }
}
