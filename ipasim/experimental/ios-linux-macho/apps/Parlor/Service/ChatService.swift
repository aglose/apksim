import Foundation

struct Room: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var topic: String
}

struct ChatMessage: Identifiable, Hashable, Sendable {
    enum Status: Int, Comparable, Sendable {
        case sending, delivered, read
        static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }
    enum Content: Hashable, Sendable {
        case text(String)
        case file(name: String, bytes: Int)
        case picture(Data)
    }

    let id: Int
    let room: Room.ID
    let author: String
    let content: Content
    let sentAt: Date
    var status = Status.delivered
    var reactions: [String: Int] = [:]

    var isMine: Bool { author == "me" }
    var summary: String {
        switch content {
        case .text(let text): text
        case .file(let name, _): "File: \(name)"
        case .picture: "Picture"
        }
    }
}

enum ChatEvent: Sendable {
    case message(ChatMessage)
    case status(ChatMessage.ID, room: Room.ID, ChatMessage.Status)
    case typing(String?, room: Room.ID)
}

protocol ChatService: Sendable {
    var rooms: [Room] { get async }
    func events() async -> AsyncStream<ChatEvent>
    func history(of room: Room.ID, before id: ChatMessage.ID?) async throws -> [ChatMessage]
    func send(_ content: ChatMessage.Content, to room: Room.ID) async
}

/// Everything happens in the process: the others answer to what is sent. As long as there is a file `wait` in Documents, nobody does,
/// and nothing older comes: so that check.py can look at the app meanwhile, however slow the machine is.
actor LocalChatService: ChatService {
    private let wait = URL.documentsDirectory.appending(path: "wait")
    private func others(after delay: Duration) async throws {
        repeat { try await Task.sleep(for: delay) } while FileManager.default.fileExists(atPath: wait.path)
    }
    private var listeners: [UUID: AsyncStream<ChatEvent>.Continuation] = [:]
    private var nextID = 1000
    private let start = Date(timeIntervalSince1970: 1_767_258_000)
    let rooms = [
        Room(id: "garden", name: "Garden Club", topic: "Seeds, soil and slugs"),
        Room(id: "books", name: "Book Circle", topic: "This month: The Sea Road"),
    ]

    func events() -> AsyncStream<ChatEvent> {
        let id = UUID()
        let (stream, continuation) = AsyncStream.makeStream(of: ChatEvent.self, bufferingPolicy: .bufferingNewest(50))
        listeners[id] = continuation
        continuation.onTermination = { [weak self] _ in
            Task { await self?.forget(id) }
        }
        return stream
    }

    private func forget(_ id: UUID) { listeners[id] = nil }
    private func emit(_ event: ChatEvent) { listeners.values.forEach { $0.yield(event) } }

    func history(of room: Room.ID, before id: ChatMessage.ID?) async throws -> [ChatMessage] {
        try await others(after: .milliseconds(150))
        let end = id ?? 60
        guard end > 0, end <= 60 else { return [] }
        return (max(0, end - 20)..<end).map { i in
            ChatMessage(id: i, room: room, author: ["Iris", "Tom", "me"][i % 3], content: .text(line(i, in: room)),
                        sentAt: start.addingTimeInterval(Double(i) * 3 * 3600), status: .read)
        }
    }

    private func line(_ i: Int, in room: Room.ID) -> String {
        let lines = room == "garden"
            ? ["The tomatoes are up.", "Slugs again. I put out a saucer of beer, a ring of copper tape and in the end a torch at midnight.", "Who has seeds to swap?"]
            : ["I am at chapter nine.", "No spoilers, please.", "The ending is worth it."]
        return "\(i): \(lines[i % lines.count])"
    }

    func send(_ content: ChatMessage.Content, to room: Room.ID) async {
        nextID += 1
        let sent = ChatMessage(id: nextID, room: room, author: "me", content: content, sentAt: .now, status: .sending)
        emit(.message(sent))
        try? await Task.sleep(for: .milliseconds(200))
        emit(.status(sent.id, room: room, .delivered))
        emit(.typing("Iris", room: room))
        try? await others(after: .milliseconds(700))
        emit(.typing(nil, room: room))
        emit(.status(sent.id, room: room, .read))
        nextID += 1
        let answer = switch content {
        case .text(let text) where text.hasSuffix("?"): "Good question."
        case .text(let text): "You said \(text.split(separator: " ").count) words."
        case .file(let name, let bytes): "Got \(name), \(bytes.formatted(.byteCount(style: .file)))."
        case .picture: "What a picture!"
        }
        emit(.message(ChatMessage(id: nextID, room: room, author: "Iris", content: .text(answer), sentAt: .now)))
    }
}
