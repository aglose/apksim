import SwiftUI

struct ConversationView: View {
    @Environment(ParlorModel.self) private var model
    @Bindable var conversation: ParlorModel.Conversation
    @State private var position: ChatMessage.ID?
    @State private var looksAt: ChatMessage?

    private var isAtEnd: Bool { position == nil || position == conversation.messages.last?.id }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 6, pinnedViews: .sectionHeaders) {
                if conversation.hasOlder {
                    ProgressView()
                        .padding()
                        .onAppear { loadOlder() }
                }
                ForEach(conversation.days) { day in
                    Section {
                        ForEach(day.messages) { message in
                            Bubble(message: message) { model.react($0, to: message) }
                                .id(message.id)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    } header: {
                        Text(day.id, format: .dateTime.weekday(.wide).day().month())
                            .font(.caption)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.thinMaterial, in: .capsule)
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal)
        }
        .defaultScrollAnchor(.bottom)
        .scrollPosition(id: $position, anchor: .bottom)
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .bottomTrailing) {
            if !isAtEnd {
                Button("Latest", systemImage: "chevron.down") {
                    withAnimation { position = conversation.messages.last?.id }
                }
                .labelStyle(.iconOnly)
                .padding(10)
                .background(.regularMaterial, in: .circle)
                .padding()
                .transition(.scale)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                if let typing = conversation.typing {
                    Text("\(typing) is typing").font(.caption).foregroundStyle(.secondary).padding(.horizontal).padding(.top, 6)
                }
                Composer(conversation: conversation)
            }
            .background(.bar)
        }
        .onChange(of: conversation.messages.last?.id) { _, last in
            withAnimation(.snappy) { position = last }
        }
        .navigationTitle(conversation.room.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                VStack {
                    Text(conversation.room.name).font(.headline)
                    Text(conversation.room.topic).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func loadOlder() {
        Task {
            let first = conversation.messages.first?.id
            await model.loadOlder(in: conversation)
            if let first, !isAtEnd { position = position ?? first }
        }
    }
}

struct Bubble: View {
    let message: ChatMessage
    let react: (String) -> Void

    var body: some View {
        VStack(alignment: message.isMine ? .trailing : .leading, spacing: 2) {
            if !message.isMine { Text(message.author).font(.caption2).foregroundStyle(.secondary) }
            content
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .foregroundStyle(message.isMine ? .white : .primary)
                .background(message.isMine ? AnyShapeStyle(.blue) : AnyShapeStyle(.fill.secondary), in: shape)
                .contentShape(.contextMenuPreview, shape)
                .contextMenu {
                    ControlGroup {
                        ForEach(["👍", "🌱"], id: \.self) { emoji in Button(emoji) { react(emoji) } }
                    }
                    Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = message.summary }
                }
                .onTapGesture(count: 2) { react("👍") }
            HStack(spacing: 4) {
                ForEach(message.reactions.sorted { $0.key < $1.key }, id: \.key) { emoji, count in
                    Text("\(emoji) \(count)").font(.caption2)
                }
                if message.isMine { Text(status).font(.caption2).foregroundStyle(.secondary) }
            }
        }
        .frame(maxWidth: 280, alignment: message.isMine ? .trailing : .leading)
        .frame(maxWidth: .infinity, alignment: message.isMine ? .trailing : .leading)
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: message.isMine ? 16 : 4,
                               bottomTrailingRadius: message.isMine ? 4 : 16, topTrailingRadius: 16, style: .continuous)
    }

    @ViewBuilder
    private var content: some View {
        switch message.content {
        case .text(let text): Text(text)
        case .file(let name, let bytes):
            Label {
                VStack(alignment: .leading) {
                    Text(name)
                    Text(Int64(bytes), format: .byteCount(style: .file)).font(.caption)
                }
            } icon: { Image(systemName: "doc") }
        case .picture(let data):
            if let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 180).clipShape(.rect(cornerRadius: 8)).accessibilityLabel("Picture")
            }
        }
    }

    private var status: LocalizedStringKey {
        switch message.status {
        case .sending: "Sending"
        case .delivered: "Delivered"
        case .read: "Read"
        }
    }
}
