import SwiftUI

struct MessageDetail: View {
    let id: Message.ID
    let compose: (Draft) -> Void
    let close: () -> Void

    @Environment(MailStore.self) private var store
    @State private var showsAddresses = false

    var body: some View {
        if let message = store[id] {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(alignment: .center, spacing: 12) {
                        Text(message.from.initials)
                            .font(.headline)
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(.indigo.gradient, in: .circle)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading) {
                            Text(message.from.name).font(.headline)
                            Text(message.date, format: .dateTime.year().month().day()).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    DisclosureGroup("Details", isExpanded: $showsAddresses) {
                        VStack(alignment: .leading) {
                            LabeledContent("From", value: message.from.address)
                            LabeledContent("To", value: message.to, format: .list(type: .and))
                        }
                        .font(.footnote)
                    }
                    Text(message.subject).font(.title2.bold())
                    Divider()
                    Text(message.body).textSelection(.enabled)
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(message.subject)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button(message.isFlagged ? "Unflag" : "Flag", systemImage: message.isFlagged ? "flag.slash" : "flag") {
                        store.toggleFlag(id)
                    }
                    .symbolEffect(.bounce, value: message.isFlagged)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        store.move([id], to: .trash)
                        close()
                    }
                    Spacer()
                    Menu("Reply", systemImage: "arrowshape.turn.up.left") {
                        Button("Reply to Sender") { compose(reply(to: message)) }
                        Button("Forward") { compose(forward(message)) }
                    }
                }
            }
            .task {
                try? await Task.sleep(for: .milliseconds(200))
                store.setRead(true, [id])
            }
        }
    }

    private func quoted(_ message: Message) -> String {
        "\n\n" + message.body.split(separator: "\n").map { "> \($0)" }.joined(separator: "\n")
    }

    private func reply(to message: Message) -> Draft {
        let subject = message.subject.hasPrefix("Re: ") ? message.subject : "Re: " + message.subject
        return Draft(to: message.from.address, subject: subject, body: quoted(message))
    }

    private func forward(_ message: Message) -> Draft {
        Draft(subject: "Fwd: " + message.subject, body: quoted(message))
    }
}
