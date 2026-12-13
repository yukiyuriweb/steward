import SwiftUI

struct NewAgentSheet: View {
    @Environment(LaunchdStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var label = "local."
    let onCreate: (Job.ID) -> Void

    private var isValid: Bool {
        label.range(of: #"^[A-Za-z0-9][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil && !label.hasSuffix(".")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New Agent")
                .font(.headline)
            Form {
                TextField("Label", text: $label)
                    .onSubmit(create)
            }
            Text("Saved as ~/Library/LaunchAgents/\(label).plist, with a sample program and schedule to edit. It isn't loaded until you enable it.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 420)
    }

    private func create() {
        guard isValid else { return }
        let label = label
        Task {
            if let id = await store.createAgent(label: label) {
                dismiss()
                onCreate(id)
            }
        }
    }
}
