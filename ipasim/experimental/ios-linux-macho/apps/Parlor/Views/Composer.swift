import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct Attachment: Identifiable {
    let id = UUID()
    let name: String
    let content: ChatMessage.Content
}

struct Composer: View {
    @Environment(ParlorModel.self) private var model
    @Bindable var conversation: ParlorModel.Conversation
    @State private var attachments: [Attachment] = []
    @State private var photos: [PhotosPickerItem] = []
    @State private var isImporting = false
    @State private var isPickingPhotos = false
    @State private var problem: String?
    @FocusState private var isTyping: Bool

    private var text: String { conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(attachments) { attachment in
                            HStack {
                                Text(attachment.name).font(.caption).lineLimit(1)
                                Button("Remove \(attachment.name)", systemImage: "xmark.circle.fill") {
                                    withAnimation { attachments.removeAll { $0.id == attachment.id } }
                                }
                                .labelStyle(.iconOnly)
                            }
                            .padding(6)
                            .background(.fill.tertiary, in: .rect(cornerRadius: 8))
                        }
                    }
                }
                .transition(.push(from: .bottom))
            }
            if let problem { Text(problem).font(.caption).foregroundStyle(.red) }
            HStack(alignment: .bottom) {
                Menu("Attach", systemImage: "paperclip") {
                    Button("File", systemImage: "doc") { isImporting = true }
                    Button("Photo", systemImage: "photo") { isPickingPhotos = true }
                }
                .labelStyle(.iconOnly)
                .padding(.bottom, 6)
                TextField("Message", text: $conversation.draft, axis: .vertical)
                    .lineLimit(1...4)
                    .textFieldStyle(.roundedBorder)
                    .focused($isTyping)
                Button("Send", systemImage: "arrow.up.circle.fill", action: send)
                    .labelStyle(.iconOnly)
                    .font(.title2)
                    .disabled(text.isEmpty && attachments.isEmpty)
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(10)
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.plainText, .pdf], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): urls.forEach(attach)
            case .failure(let error): problem = error.localizedDescription
            }
        }
        .photosPicker(isPresented: $isPickingPhotos, selection: $photos, maxSelectionCount: 3, matching: .images)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            Task {
                for item in items {
                    guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
                    withAnimation { attachments.append(Attachment(name: "Photo", content: .picture(data))) }
                }
            }
        }
    }

    private func attach(_ url: URL) {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            withAnimation { attachments.append(Attachment(name: url.lastPathComponent, content: .file(name: url.lastPathComponent, bytes: size))) }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func send() {
        attachments.forEach { model.send($0.content, in: conversation) }
        if !text.isEmpty { model.send(.text(text), in: conversation) }
        withAnimation { attachments = [] }
        conversation.draft = ""
        problem = nil
    }
}
