import SwiftUI

struct ComposeView: View {
    enum Field: Hashable { case to, subject, body }

    @Environment(MailStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Draft
    @State private var asksToKeep = false
    @FocusState private var focus: Field?
    private let original: Draft

    init(draft: Draft) {
        _draft = State(initialValue: draft)
        original = draft
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("To:") {
                        TextField("Recipients", text: $draft.to)
                            .textContentType(.emailAddress)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .to)
                            .submitLabel(.next)
                            .onSubmit { focus = .subject }
                    }
                    LabeledContent("Subject:") {
                        TextField("Subject", text: $draft.subject)
                            .focused($focus, equals: .subject)
                            .submitLabel(.next)
                            .onSubmit { focus = .body }
                    }
                } footer: {
                    if !draft.to.isEmpty && !draft.canBeSent && focus != .to {
                        Label("This is not an address.", systemImage: "exclamationmark.triangle").foregroundStyle(.red)
                    }
                }
                Section {
                    TextEditor(text: $draft.body)
                        .frame(minHeight: 160)
                        .focused($focus, equals: .body)
                        .accessibilityLabel("Message")
                }
            }
            .navigationTitle(draft.subject.isEmpty ? "New Message" : draft.subject)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        if draft == original { dismiss() } else { asksToKeep = true }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") {
                        store.send(draft)
                        dismiss()
                    }
                    .disabled(!draft.canBeSent)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Text(focusName).font(.caption)
                    Spacer()
                    Button("Hide Keyboard") { focus = nil }
                }
            }
            .confirmationDialog("Keep this draft?", isPresented: $asksToKeep) {
                Button("Save Draft") {
                    store.keep(draft)
                    dismiss()
                }
                Button("Delete Draft", role: .destructive) { dismiss() }
            }
        }
        .interactiveDismissDisabled(draft != original)
        .defaultFocus($focus, draft.to.isEmpty ? .to : .body)
        .onAppear { focus = draft.to.isEmpty ? .to : .body }
    }

    private var focusName: String {
        switch focus {
        case .to: "Recipients of the message"
        case .subject: "What it is about"
        case .body: "\(draft.body.count) characters"
        case nil: ""
        }
    }
}
