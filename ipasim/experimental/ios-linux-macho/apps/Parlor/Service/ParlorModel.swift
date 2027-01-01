import Foundation
import Observation

@MainActor @Observable
final class ParlorModel {
    @MainActor @Observable
    final class Conversation: Identifiable {
        let room: Room
        var messages: [ChatMessage] = []
        var draft = ""
        var typing: String?
        var unread = 0
        var isLoading = false
        var hasOlder = true
        var id: Room.ID { room.id }

        init(room: Room) { self.room = room }

        struct Day: Identifiable {
            let id: Date
            var messages: [ChatMessage]
        }

        var days: [Day] {
            messages.reduce(into: []) { days, message in
                let day = Calendar.current.startOfDay(for: message.sentAt)
                if days.last?.id == day { days[days.count - 1].messages.append(message) } else { days.append(Day(id: day, messages: [message])) }
            }
        }
    }

    private(set) var conversations: [Conversation] = []
    var open: Room.ID? { didSet { conversations.first { $0.id == open }?.unread = 0 } }
    @ObservationIgnored let service: any ChatService

    init(service: any ChatService) { self.service = service }

    func listen() async {
        let events = await service.events()
        conversations = await service.rooms.map(Conversation.init)
        await withTaskGroup(of: Void.self) { group in
            for conversation in conversations {
                group.addTask { await self.loadOlder(in: conversation) }
            }
        }
        for await event in events { apply(event) }
    }

    func loadOlder(in conversation: Conversation) async {
        guard conversation.hasOlder, !conversation.isLoading else { return }
        conversation.isLoading = true
        defer { conversation.isLoading = false }
        do {
            let older = try await service.history(of: conversation.id, before: conversation.messages.first?.id)
            conversation.messages.insert(contentsOf: older, at: 0)
            conversation.hasOlder = !older.isEmpty && older[0].id > 0
        } catch {
            conversation.hasOlder = !(error is CancellationError)
        }
    }

    func send(_ content: ChatMessage.Content, in conversation: Conversation) {
        Task { [service] in await service.send(content, to: conversation.id) }
    }

    func react(_ emoji: String, to message: ChatMessage) {
        change(message.id, in: message.room) { $0.reactions[emoji, default: 0] += 1 }
    }

    private func apply(_ event: ChatEvent) {
        switch event {
        case .message(let message):
            guard let conversation = conversations.first(where: { $0.id == message.room }) else { return }
            conversation.messages.append(message)
            if !message.isMine, open != message.room { conversation.unread += 1 }
        case .status(let id, let room, let status):
            change(id, in: room) { $0.status = max($0.status, status) }
        case .typing(let name, let room):
            conversations.first { $0.id == room }?.typing = name
        }
    }

    private func change(_ id: ChatMessage.ID, in room: Room.ID, _ body: (inout ChatMessage) -> Void) {
        guard let conversation = conversations.first(where: { $0.id == room }),
              let i = conversation.messages.lastIndex(where: { $0.id == id }) else { return }
        body(&conversation.messages[i])
    }
}
