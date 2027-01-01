import SwiftUI

struct RoomsView: View {
    @Environment(ParlorModel.self) private var model
    @State private var path: [Room] = []

    var body: some View {
        NavigationStack(path: $path) {
            List(model.conversations) { conversation in
                NavigationLink(value: conversation.room) { RoomRow(conversation: conversation) }
            }
            .overlay { if model.conversations.isEmpty { ProgressView("Connecting") } }
            .navigationTitle("Parlor")
            .navigationDestination(for: Room.self) { room in
                if let conversation = model.conversations.first(where: { $0.id == room.id }) {
                    ConversationView(conversation: conversation)
                }
            }
        }
        .onChange(of: path) { _, path in model.open = path.last?.id }
    }
}

struct RoomRow: View {
    let conversation: ParlorModel.Conversation

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(conversation.room.name).font(.headline)
                Group {
                    if let typing = conversation.typing {
                        Text("\(typing) is typing").italic()
                    } else {
                        Text(conversation.messages.last?.summary ?? conversation.room.topic)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer()
            if conversation.unread > 0 {
                Text(conversation.unread, format: .number)
                    .font(.caption.bold().monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(.red, in: .capsule)
                    .accessibilityLabel("\(conversation.unread) unread")
            }
        }
    }
}
