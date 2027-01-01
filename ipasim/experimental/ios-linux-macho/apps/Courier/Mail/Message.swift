import Foundation

enum Mailbox: String, CaseIterable, Identifiable, Hashable {
    case inbox = "Inbox", flagged = "Flagged", drafts = "Drafts", sent = "Sent", archive = "Archive", trash = "Trash"

    var id: Self { self }
    var symbol: String {
        switch self {
        case .inbox: "tray"
        case .flagged: "flag"
        case .drafts: "doc"
        case .sent: "paperplane"
        case .archive: "archivebox"
        case .trash: "trash"
        }
    }
}

struct Person: Hashable {
    var name: String
    var address: String

    var initials: String {
        name.split(separator: " ").compactMap(\.first).prefix(2).map(String.init).joined()
    }
}

struct Message: Identifiable, Hashable {
    let id: UUID
    var from: Person
    var to: [String]
    var subject: String
    var body: String
    var date: Date
    var mailbox: Mailbox
    var isRead = false
    var isFlagged = false

    init(id: UUID = UUID(), from: Person, to: [String], subject: String, body: String, date: Date, mailbox: Mailbox = .inbox,
         isRead: Bool = false, isFlagged: Bool = false) {
        self.id = id
        self.from = from
        self.to = to
        self.subject = subject
        self.body = body
        self.date = date
        self.mailbox = mailbox
        self.isRead = isRead
        self.isFlagged = isFlagged
    }

    var preview: String { body.replacingOccurrences(of: "\n", with: " ") }
}

extension Person {
    static let me = Person(name: "Robin Field", address: "robin@example.com")
}

extension Message {
    static var samples: [Message] {
        let ada = Person(name: "Ada Moss", address: "ada@example.com")
        let ben = Person(name: "Ben Ortiz", address: "ben@example.com")
        let rail = Person(name: "Northern Rail", address: "tickets@example.com")
        let day: TimeInterval = 86_400
        let start = Calendar.current.date(from: DateComponents(year: 2026, month: 3, day: 14, hour: 9, minute: 30))!
        return [
            Message(from: ada, to: [Person.me.address], subject: "Trail map",
                    body: "Here is the map for Saturday.\nBring water, there is none after the second hut.", date: start),
            Message(from: rail, to: [Person.me.address], subject: "Your tickets",
                    body: "Coach B, seats 21 and 22.\nThe train leaves at 07:42 from platform 3.", date: start - day),
            Message(from: ben, to: [Person.me.address], subject: "Quarterly numbers",
                    body: "The draft is attached. Page four still needs a look.", date: start - 2 * day, isFlagged: true),
            Message(from: ada, to: [Person.me.address], subject: "Re: Dinner",
                    body: "Eight works. I will book the table by the window.", date: start - 3 * day, isRead: true),
            Message(from: ben, to: [Person.me.address], subject: "Printer",
                    body: "It is out of toner again.", date: start - 4 * day),
            Message(from: .me, to: [ada.address], subject: "Dinner",
                    body: "Shall we say eight?", date: start - 5 * day, mailbox: .sent, isRead: true),
        ]
    }
}
