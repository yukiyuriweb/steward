import SwiftUI

/// The sections of the sidebar. Each area of the Mac that Steward looks after gets its own cases.
enum SidebarItem: Hashable {
    case jobs(JobSource)
    /// Jobs left behind by apps that were removed.
    case leftovers
    /// Login and background items tracked by macOS (`sfltool dumpbtm`).
    case loginItems

    var title: LocalizedStringResource {
        switch self {
        case .jobs(let source): source.title
        case .leftovers: "Leftovers"
        case .loginItems: "Login Items"
        }
    }

    var systemImage: String {
        switch self {
        case .jobs(let source): source.systemImage
        case .leftovers: "shippingbox"
        case .loginItems: "list.bullet.rectangle"
        }
    }
}

enum DetailTab: Hashable {
    case overview, propertyList, output, errors
}

struct ContentView: View {
    @Environment(LaunchdStore.self) private var store
    @State private var sidebar: SidebarItem? = .jobs(.userAgents)
    @State private var selection: Job.ID?
    @State private var btmSelection: BackgroundItem.ID?
    @State private var detailTab = DetailTab.overview

    var body: some View {
        NavigationSplitView {
            List(selection: $sidebar) {
                Section("Launch Agents & Daemons") {
                    ForEach([JobSource.userAgents, .agents, .daemons]) { sourceRow($0) }
                }
                Section("Apple") {
                    ForEach([JobSource.appleAgents, .appleDaemons]) { sourceRow($0) }
                }
                Section("Cleanup") {
                    sidebarRow(.leftovers)
                    sidebarRow(.loginItems)
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } content: {
            if let sidebar {
                switch sidebar {
                case .loginItems:
                    BackgroundItemList(selection: $btmSelection)
                case .jobs, .leftovers:
                    JobList(item: sidebar, selection: $selection, detailTab: $detailTab)
                }
            } else {
                ContentUnavailableView("Nothing Selected", systemImage: "sidebar.left")
            }
        } detail: {
            if sidebar == .loginItems {
                if let item = store.backgroundItem(id: btmSelection) {
                    BackgroundItemDetail(item: item)
                } else {
                    ContentUnavailableView("No Item Selected", systemImage: SidebarItem.loginItems.systemImage,
                                           description: Text("Select a login item to inspect its path and status."))
                }
            } else if let job = store.job(id: selection) {
                JobDetail(job: job, tab: $detailTab)
            } else {
                ContentUnavailableView("No Job Selected", systemImage: "gearshape.2",
                                       description: Text("Select a job to see its schedule, property list and logs."))
            }
        }
        .onChange(of: sidebar) {
            if let sidebar, !store.jobs(for: sidebar).contains(where: { $0.id == selection }) { selection = nil }
        }
        .task {
            await store.reload()
            // launchd changes on its own as jobs start and exit.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                await store.refreshStatus()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await store.reload() }
        }
        .confirmationDialog(
            String(localized: "Move \(store.pendingDeletion?.label ?? "") to the Trash?"),
            isPresented: Binding(get: { store.pendingDeletion != nil }, set: { if !$0 { store.pendingDeletion = nil } }),
            presenting: store.pendingDeletion
        ) { job in
            Button("Move to Trash", role: .destructive) {
                Task { await store.delete(job) }
            }
        } message: { job in
            Text(deletionMessage(for: job))
        }
        .confirmationDialog(
            String(localized: "Reset Login Items Database?"),
            isPresented: Binding(get: { store.pendingBTMReset }, set: { store.pendingBTMReset = $0 })
        ) {
            Button("Reset Database", role: .destructive) {
                Task { await store.resetBackgroundItems() }
            }
        } message: {
            Text(btmResetMessage())
        }
        .alert(store.error?.title ?? "", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } }),
               presenting: store.error) { _ in
            Button("OK") {}
        } message: { error in
            Text(error.message)
        }
        .alert(store.notice?.title ?? "", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } }),
               presenting: store.notice) { _ in
            Button("OK") {}
        } message: { notice in
            Text(notice.message)
        }
    }

    private func sourceRow(_ source: JobSource) -> some View {
        sidebarRow(.jobs(source))
    }

    private func sidebarRow(_ item: SidebarItem) -> some View {
        Label { Text(item.title) } icon: { Image(systemName: item.systemImage) }
            .badge(store.badgeCount(for: item))
            .tag(item)
    }

    private func btmResetMessage() -> String {
        var lines = [
            String(localized: "This runs \"sfltool resetbtm\" with administrator privileges. Restart your Mac afterward so removed apps disappear from System Settings → General → Login Items & Extensions."),
            String(localized: "Installed apps and your LaunchAgents are registered again automatically."),
        ]
        let disallowedNames = Array(NSOrderedSet(array: store.disallowedBackgroundItems.map(\.name)))
            .compactMap { $0 as? String }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        if !disallowedNames.isEmpty {
            lines.append("")
            lines.append(String(localized: "These items are currently turned off and will reset to their default state:"))
            lines.append(disallowedNames.joined(separator: ", "))
        }
        return lines.joined(separator: "\n")
    }

    private func deletionMessage(for job: Job) -> String {
        var lines = [String(localized: "The job is unloaded first, and its file is moved to the Trash:"), job.url.path]
        if job.source.deletionNeedsAdmin, let helper = job.helperTool {
            lines.append(helper)
        }
        if job.source.deletionNeedsAdmin {
            lines.append("")
            lines.append(String(localized: "This needs an administrator password. Finder's Put Back won't work for these files; move them back yourself if you need them."))
        }
        return lines.joined(separator: "\n")
    }
}
