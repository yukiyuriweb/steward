import SwiftUI

struct JobList: View {
    @Environment(LaunchdStore.self) private var store
    let item: SidebarItem
    @Binding var selection: Job.ID?
    @Binding var detailTab: DetailTab
    @State private var search = ""

    private var jobs: [Job] {
        let all = store.jobs(for: item)
        guard !search.isEmpty else { return all }
        return all.filter {
            $0.label.localizedCaseInsensitiveContains(search)
                || $0.commandLine.localizedCaseInsensitiveContains(search)
                || ($0.jobDescription?.localizedCaseInsensitiveContains(search) ?? false)
        }
    }

    var body: some View {
        List(selection: $selection) {
            ForEach(jobs) { job in
                JobRow(job: job, state: store.state(of: job))
            }
        }
        .contextMenu(forSelectionType: Job.ID.self) { ids in
            if let job = store.job(id: ids.first) {
                JobActions(job: job)
            }
        } primaryAction: { _ in
            detailTab = .propertyList
        }
        .onCopyCommand {
            guard let job = store.job(id: selection) else { return [] }
            return [NSItemProvider(object: job.label as NSString)]
        }
        .onDeleteCommand {
            if let job = store.job(id: selection), job.source.canDelete { store.pendingDeletion = job }
        }
        .searchable(text: $search)
        .overlay {
            if jobs.isEmpty {
                if search.isEmpty {
                    switch item {
                    case .jobs(let source):
                        ContentUnavailableView("No Jobs", systemImage: source.systemImage,
                                               description: Text(source.directory.path))
                    case .leftovers:
                        ContentUnavailableView("No Leftovers", systemImage: item.systemImage,
                                               description: Text("No job points to a missing program or to an app that isn't installed."))
                    case .loginItems:
                        EmptyView()
                    }
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .navigationTitle(Text(item.title))
        .navigationSplitViewColumnWidth(min: 260, ideal: 320)
    }
}

struct JobRow: View {
    let job: Job
    let state: JobState

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            StatusDot(job: job, state: state)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(job.label)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    if state.isLoaded, let next = job.schedule.nextRun(after: .now) {
                        Text(ShortDate.string(for: next))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .help(next.formatted(date: .complete, time: .shortened))
                    }
                }
                Text(job.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(job.isLeftover ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    // A description reads best cut at the end; a command keeps both ends.
                    .truncationMode(job.subtitle == job.jobDescription ? .tail : .middle)
            }
        }
        .padding(.vertical, 2)
    }
}

/// A dot for the job's state: green while it runs, red after a failed run, hollow when
/// launchd doesn't have it loaded, and none when it waits normally.
struct StatusDot: View {
    let job: Job
    let state: JobState

    var body: some View {
        Group {
            switch state {
            case .running:
                Circle().fill(.green)
            case .loaded(let lastExit) where lastExit != nil && lastExit != "0":
                Circle().fill(.red)
            case .loaded:
                Circle().fill(.clear)
            case .unloaded, .disabled:
                Circle().strokeBorder(.secondary, lineWidth: 1)
            }
        }
        .frame(width: 8, height: 8)
        .help(StateText.string(for: state))
        .accessibilityLabel(StateText.string(for: state))
    }
}

enum StateText {
    static func string(for state: JobState) -> String {
        switch state {
        case .running(let pid): String(localized: "Running (PID \(pid))")
        case .loaded(nil): String(localized: "Loaded, waiting")
        case .loaded(let exit?) where exit == "0": String(localized: "Loaded, waiting")
        case .loaded(let exit?): String(localized: "Loaded; last run exited with \(exit)")
        case .unloaded: String(localized: "Not loaded")
        case .disabled: String(localized: "Disabled")
        }
    }
}

/// A date in the style of Mail's list: the time today, then "Tomorrow", the weekday within
/// a week, and the date after that.
enum ShortDate {
    static func string(for date: Date, now: Date = .now) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInTomorrow(date) {
            return String(localized: "Tomorrow")
        }
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: date).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }
}

/// The actions on a job, for the context menu and the toolbar's menu.
struct JobActions: View {
    @Environment(LaunchdStore.self) private var store
    let job: Job

    var body: some View {
        let state = store.state(of: job)
        let controllable = job.source.isControllable && job.isValid
        Group {
            if case .running = state {
                Button("Stop", systemImage: "stop") { Task { await store.stop(job) } }
                Button("Restart", systemImage: "arrow.clockwise") { Task { await store.restart(job) } }
            } else {
                Button("Run Now", systemImage: "play") { Task { await store.runNow(job) } }
                    .disabled(!state.isLoaded)
            }
            if state.isLoaded {
                Button("Disable", systemImage: "pause.circle") { Task { await store.setEnabled(false, job) } }
            } else {
                Button("Enable", systemImage: "checkmark.circle") { Task { await store.setEnabled(true, job) } }
            }
        }
        .disabled(!controllable)
        Divider()
        Button("Show in Finder", systemImage: "folder") { store.revealInFinder(job) }
        Button("Copy Label", systemImage: "doc.on.doc") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(job.label, forType: .string)
        }
        if job.source.canDelete {
            Divider()
            Button("Move to Trash…", systemImage: "trash", role: .destructive) { store.pendingDeletion = job }
        }
    }
}
