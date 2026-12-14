import SwiftUI

struct JobDetail: View {
    @Environment(LaunchdStore.self) private var store
    let job: Job
    @Binding var tab: DetailTab

    var body: some View {
        let state = store.state(of: job)
        let controllable = job.source.isControllable && job.isValid
        TabView(selection: $tab) {
            JobOverview(job: job, state: state)
                .tabItem { Text("Overview") }
                .tag(DetailTab.overview)
            PropertyListEditor(job: job)
                .tabItem { Text("Property List") }
                .tag(DetailTab.propertyList)
            LogView(path: job.standardOutPath, key: "StandardOutPath")
                .tabItem { Text("Output") }
                .tag(DetailTab.output)
            LogView(path: job.standardErrorPath, key: "StandardErrorPath")
                .tabItem { Text("Errors") }
                .tag(DetailTab.errors)
        }
        .padding()
        .navigationTitle(job.label)
        .toolbar {
            if tab == .propertyList, job.source.isEditable {
                Button("Save", systemImage: "square.and.arrow.down") { Task { await store.save(job) } }
                    .keyboardShortcut("s")
                    .disabled(!store.hasUnsavedChanges(job))
                    .help("Save the property list and reload the job if it's loaded")
            }
            if case .running = state {
                Button("Stop", systemImage: "stop.fill") { Task { await store.stop(job) } }
                    .disabled(!controllable)
            } else {
                Button("Run Now", systemImage: "play.fill") { Task { await store.runNow(job) } }
                    .disabled(!controllable || !state.isLoaded)
            }
            if state.isLoaded {
                Button("Disable", systemImage: "pause.circle") { Task { await store.setEnabled(false, job) } }
                    .disabled(!controllable)
                    .help("Unload the job and keep it from loading at login")
            } else {
                Button("Enable", systemImage: "checkmark.circle") { Task { await store.setEnabled(true, job) } }
                    .disabled(!controllable)
                    .help("Load the job and let it load at login")
            }
            Menu("More", systemImage: "ellipsis.circle") {
                if store.hasUnsavedChanges(job) {
                    Button("Revert Changes", systemImage: "arrow.uturn.backward") { store.revert(job) }
                    Divider()
                }
                JobActions(job: job)
            }
        }
    }
}

struct JobOverview: View {
    @Environment(LaunchdStore.self) private var store
    let job: Job
    let state: JobState
    @State private var details: [String: String]?

    var body: some View {
        VStack(spacing: 0) {
            DescriptionCard(job: job)
                .id(job.id)
            form
        }
        .task(id: "\(job.id) \(store.generation)") {
            let target = job.serviceTarget
            details = await Task.detached { Launchctl.details(of: target) }.value
        }
    }

    private var form: some View {
        Form {
            if let reason = job.leftoverReason {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("This job looks left behind by an app that was removed.")
                            Text(reason).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
            Section {
                LabeledContent("Status", value: StateText.string(for: state))
                if let runs = details?["runs"] {
                    LabeledContent("Runs Since Loaded", value: runs)
                }
                if let exit = details?["last exit code"] {
                    LabeledContent("Last Exit", value: exit)
                }
                if !job.source.isControllable {
                    Text(job.source.isApple
                         ? "This job is part of macOS, so Steward only shows it."
                         : "Starting, stopping and editing this job need administrator rights, so Steward only lets you move it to the Trash.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Schedule") {
                if job.schedule.isEmpty {
                    Text("Starts only when asked to, by launchctl or another program.")
                        .foregroundStyle(.secondary)
                }
                ForEach(job.schedule.summaries, id: \.self) { Text($0) }
                if let next = job.schedule.nextRun(after: .now) {
                    LabeledContent("Next Run") {
                        Text(next.formatted(date: .complete, time: .shortened))
                            .foregroundStyle(state.isLoaded ? .primary : .secondary)
                    }
                }
            }
            Section("Program") {
                Text(job.commandLine.isEmpty ? String(localized: "None") : job.commandLine)
                    .font(.body.monospaced())
                    .textSelection(.enabled)
                if let directory = job.workingDirectory {
                    LabeledContent("Working Directory") { Text(directory).textSelection(.enabled) }
                }
            }
            Section("File") {
                LabeledContent("Location") { Text(job.url.path).textSelection(.enabled) }
                LabeledContent("Domain", value: job.serviceTarget)
            }
        }
        .formStyle(.grouped)
    }
}

/// What the job is for, from its `Description` key, on a pale tint of the accent color above
/// the overview, so it's the first thing you read. Your own agents' descriptions can be edited
/// here; the text is saved when you press Return or leave the field.
struct DescriptionCard: View {
    @Environment(LaunchdStore.self) private var store
    let job: Job
    @State private var edit: DescriptionEdit
    @FocusState private var focused: Bool

    init(job: Job) {
        self.job = job
        // Start from the job's description, so leaving the card before typing saves nothing.
        _edit = State(initialValue: DescriptionEdit(job.jobDescription))
    }

    var body: some View {
        if job.source.isEditable && job.isValid {
            VStack(alignment: .leading, spacing: 6) {
                TextField("Description", text: $edit.text, prompt: Text("What is this job for?"), axis: .vertical)
                    .labelsHidden()
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .lineLimit(1...6)
                    .focused($focused)
                    .onSubmit(save)
                    .onChange(of: focused) { if !focused { save() } }
                    // Choosing another job or tab while typing removes the field without
                    // taking its focus away first.
                    .onDisappear(perform: save)
                    .disabled(store.hasUnsavedChanges(job))
                if store.hasUnsavedChanges(job) {
                    Text("Save or revert the property list first.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            .modifier(CardStyle())
            .help("Kept in the property list's Description key, which launchd ignores.")
            .onChange(of: job.jobDescription) { edit.sync(job.jobDescription) }
        } else if let description = job.jobDescription {
            Text(description)
                .font(.title3)
                .textSelection(.enabled)
                .modifier(CardStyle())
        }
    }

    private func save() {
        guard !store.hasUnsavedChanges(job), let text = edit.takeChange() else { return }
        Task { await store.setDescription(text, for: job) }
    }

    /// A pale tint of the accent color, inset like the form's sections below it. The inset is
    /// part of the card, so a job without one leaves no gap.
    private struct CardStyle: ViewModifier {
        func body(content: Content) -> some View {
            content
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.accentColor.opacity(0.12), in: .rect(cornerRadius: 12))
                .padding([.horizontal, .top], 20)
        }
    }
}

struct PropertyListEditor: View {
    @Environment(LaunchdStore.self) private var store
    let job: Job

    var body: some View {
        CodeEditor(
            text: Binding(get: { store.text(for: job) }, set: { store.drafts[job.id] = $0 }),
            isEditable: job.source.isEditable
        )
        .id(job.id)
    }
}

struct LogView: View {
    let path: String?
    let key: String
    @State private var text: String?

    var body: some View {
        Group {
            if path == nil {
                ContentUnavailableView("No Log File", systemImage: "doc.text",
                                       description: Text("The job's property list doesn't set \(key)."))
            } else if let text {
                CodeEditor(text: .constant(text), isEditable: false, highlightsXML: false, followsEnd: true)
            } else {
                ContentUnavailableView("Nothing Logged Yet", systemImage: "doc.text",
                                       description: Text(path ?? ""))
            }
        }
        .task(id: path) {
            guard let path else { return }
            while !Task.isCancelled {
                text = await Task.detached { Self.tail(of: path) }.value
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    /// The last part of the file, up to 256 KB.
    nonisolated static func tail(of path: String, maxBytes: UInt64 = 256 * 1024) -> String? {
        let expanded = (path as NSString).expandingTildeInPath
        guard let handle = FileHandle(forReadingAtPath: expanded) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let start = size > maxBytes ? size - maxBytes : 0
        try? handle.seek(toOffset: start)
        let data = (try? handle.readToEnd()) ?? Data()
        var text = String(decoding: data, as: UTF8.self)
        if start > 0, let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...])
        }
        return text
    }
}
