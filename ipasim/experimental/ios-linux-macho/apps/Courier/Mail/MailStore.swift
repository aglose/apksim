import Foundation
import Observation

struct Draft: Identifiable, Equatable {
    let id = UUID()
    var to = ""
    var subject = ""
    var body = ""

    var isEmpty: Bool { to.isEmpty && subject.isEmpty && body.isEmpty }
    var recipients: [String] {
        to.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
    var canBeSent: Bool { !recipients.isEmpty && recipients.allSatisfy { $0.wholeMatch(of: /[^@\s]+@[^@\s]+\.[a-z]+/) != nil } }
}

enum SearchScope: String, CaseIterable {
    case mailbox = "This Mailbox", everywhere = "All Mail"
}

@MainActor @Observable
final class MailStore {
    private(set) var messages: [Message]
    private(set) var lastRefresh: Date?
    @ObservationIgnored private var arriving = [
        Message(from: Person(name: "Cleo Park", address: "cleo@example.com"), to: [Person.me.address], subject: "Welcome aboard",
                body: "Your desk is on the third floor.", date: Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 15))!),
    ]

    init(messages: [Message]) {
        self.messages = messages
    }

    subscript(id: Message.ID) -> Message? {
        get { messages.first { $0.id == id } }
        set {
            guard let i = messages.firstIndex(where: { $0.id == id }) else { return }
            if let newValue { messages[i] = newValue } else { messages.remove(at: i) }
        }
    }

    func messages(in mailbox: Mailbox) -> [Message] {
        messages
            .filter { mailbox == .flagged ? $0.isFlagged && $0.mailbox != .trash : $0.mailbox == mailbox }
            .sorted { $0.date > $1.date }
    }

    func search(_ text: String, tokens: [Person], scope: SearchScope, in mailbox: Mailbox) -> [Message] {
        let pool = scope == .everywhere ? messages.sorted { $0.date > $1.date } : messages(in: mailbox)
        return pool.filter { message in
            (tokens.isEmpty || tokens.contains(message.from))
                && (text.isEmpty || [message.subject, message.body, message.from.name].contains { $0.localizedStandardContains(text) })
        }
    }

    func unread(in mailbox: Mailbox) -> Int { messages(in: mailbox).count { !$0.isRead } }

    func move(_ ids: Set<Message.ID>, to mailbox: Mailbox) {
        for id in ids {
            if self[id]?.mailbox == .trash, mailbox == .trash { self[id] = nil } else { self[id]?.mailbox = mailbox }
        }
    }

    func setRead(_ isRead: Bool, _ ids: Set<Message.ID>) {
        for id in ids where self[id]?.isRead != isRead { self[id]?.isRead = isRead }
    }

    func toggleFlag(_ id: Message.ID) { self[id]?.isFlagged.toggle() }

    func send(_ draft: Draft) {
        messages.append(Message(from: .me, to: draft.recipients, subject: draft.subject.isEmpty ? "(No Subject)" : draft.subject,
                                body: draft.body, date: .now, mailbox: .sent, isRead: true))
    }

    func keep(_ draft: Draft) {
        messages.append(Message(from: .me, to: draft.recipients, subject: draft.subject.isEmpty ? "(No Subject)" : draft.subject,
                                body: draft.body, date: .now, mailbox: .drafts, isRead: true))
    }

    func refresh() async {
        try? await Task.sleep(for: .milliseconds(300))
        messages += arriving
        arriving = []
        lastRefresh = .now
    }
}
