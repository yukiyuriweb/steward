import SwiftUI

/// The sections of the sidebar. Each area of the Mac that Steward looks after gets its own cases.
enum SidebarItem: Hashable {
    case jobs(JobSource)
}

enum DetailTab: Hashable {
    case overview, propertyList, output, errors
}

struct ContentView: View {
    @Environment(LaunchdStore.self) private var store
    @State private var sidebar: SidebarItem? = .jobs(.userAgents)
    @State private var selection: Job.ID?
    @State private var detailTab = DetailTab.overview

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            List(selection: $sidebar) {
                Section("Launch Agents & Daemons") {
                    ForEach([JobSource.userAgents, .agents, .daemons]) { sourceRow($0) }
                }
                Section("Apple") {
                    ForEach([JobSource.appleAgents, .appleDaemons]) { sourceRow($0) }
                }
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } content: {
            switch sidebar {
            case .jobs(let source):
                JobList(source: source, selection: $selection, detailTab: $detailTab)
            case nil:
                ContentUnavailableView("Nothing Selected", systemImage: "sidebar.left")
            }
        } detail: {
            if let job = store.job(id: selection) {
                JobDetail(job: job, tab: $detailTab)
            } else {
                ContentUnavailableView("No Job Selected", systemImage: "gearshape.2",
                                       description: Text("Select a job to see its schedule, property list and logs."))
            }
        }
        .onChange(of: sidebar) {
            if case .jobs(let source) = sidebar, store.job(id: selection)?.source != source { selection = nil }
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
        .sheet(isPresented: $store.isCreatingAgent) {
            NewAgentSheet { id in
                sidebar = .jobs(.userAgents)
                selection = id
                detailTab = .propertyList
            }
        }
        .confirmationDialog(
            String(localized: "Move \(store.pendingDeletion?.label ?? "") to the Trash?"),
            isPresented: Binding(get: { store.pendingDeletion != nil }, set: { if !$0 { store.pendingDeletion = nil } }),
            presenting: store.pendingDeletion
        ) { job in
            Button("Move to Trash", role: .destructive) {
                Task { await store.delete(job) }
            }
        } message: { _ in
            Text("The job is unloaded first. You can put the file back from the Trash.")
        }
        .alert(store.error?.title ?? "", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } }),
               presenting: store.error) { _ in
            Button("OK") {}
        } message: { error in
            Text(error.message)
        }
    }

    private func sourceRow(_ source: JobSource) -> some View {
        Label { Text(source.title) } icon: { Image(systemName: source.systemImage) }
            .badge(store.jobs[source]?.count ?? 0)
            .tag(SidebarItem.jobs(source))
    }
}
