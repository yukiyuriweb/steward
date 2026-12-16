import AppKit
import SwiftUI

struct BackgroundItemList: View {
    @Environment(LaunchdStore.self) private var store
    @Binding var selection: BackgroundItem.ID?
    @State private var search = ""

    private var filtered: [BackgroundItem] {
        let all = store.backgroundItems
        guard !search.isEmpty else { return all }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(search)
                || $0.identifier.localizedCaseInsensitiveContains(search)
                || ($0.developerName?.localizedCaseInsensitiveContains(search) ?? false)
                || ($0.resolvedPath?.localizedCaseInsensitiveContains(search) ?? false)
                || ($0.executablePath?.localizedCaseInsensitiveContains(search) ?? false)
        }
    }

    private var missing: [BackgroundItem] { filtered.filter(\.isMissing) }
    private var registered: [BackgroundItem] { filtered.filter { !$0.isMissing } }

    var body: some View {
        List(selection: $selection) {
            if !missing.isEmpty {
                Section("Missing") {
                    ForEach(missing) { item in
                        BackgroundItemRow(item: item)
                    }
                }
            }
            if !registered.isEmpty {
                Section(missing.isEmpty ? "" : "Registered") {
                    ForEach(registered) { item in
                        BackgroundItemRow(item: item)
                    }
                }
            }
        }
        .contextMenu(forSelectionType: BackgroundItem.ID.self) { ids in
            if let item = store.backgroundItem(id: ids.first) {
                if let path = item.existingPath {
                    Button("Show in Finder", systemImage: "folder") { store.revealInFinder(path: path) }
                }
                Button("Copy Identifier", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.identifier, forType: .string)
                }
            }
        }
        .onCopyCommand {
            guard let item = store.backgroundItem(id: selection) else { return [] }
            return [NSItemProvider(object: item.identifier as NSString)]
        }
        .searchable(text: $search)
        .toolbar {
            Button("Load", systemImage: "arrow.clockwise") {
                Task { await store.loadBackgroundItems() }
            }
            .disabled(store.isLoadingBackgroundItems)
            .help("Read login items using sfltool dumpbtm (asks for administrator access)")
            Button("Reset Database…", systemImage: "arrow.counterclockwise") {
                store.pendingBTMReset = true
            }
            .help("Reset the login items database (sfltool resetbtm) to remove stale entries")
        }
        .overlay {
            if store.isLoadingBackgroundItems {
                ProgressView("Loading Login Items…")
            } else if !store.hasLoadedBackgroundItems {
                ContentUnavailableView {
                    Label("Login Items Not Loaded", systemImage: SidebarItem.loginItems.systemImage)
                } description: {
                    Text("Reading macOS login items runs \"sfltool dumpbtm\", which asks for administrator access.")
                } actions: {
                    Button("Load Login Items") {
                        Task { await store.loadBackgroundItems() }
                    }
                    .buttonStyle(.borderedProminent)
                }
            } else if filtered.isEmpty {
                if search.isEmpty {
                    ContentUnavailableView("No Login Items", systemImage: SidebarItem.loginItems.systemImage,
                                           description: Text("No entries were returned by sfltool dumpbtm."))
                } else {
                    ContentUnavailableView.search(text: search)
                }
            }
        }
        .navigationTitle(Text(SidebarItem.loginItems.title))
        .navigationSplitViewColumnWidth(min: 260, ideal: 320)
    }
}

struct BackgroundItemRow: View {
    let item: BackgroundItem

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            statusDot
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.name)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 4)
                    if !item.isAllowed && !item.isMissing {
                        Text("Off")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(item.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(item.isMissing ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(.vertical, 2)
    }

    private var statusDot: some View {
        Group {
            if item.isMissing {
                Circle().fill(.orange)
            } else if !item.isAllowed {
                Circle().strokeBorder(.secondary, lineWidth: 1)
            } else if item.isEnabled {
                Circle().fill(.green)
            } else {
                Circle().fill(.clear)
            }
        }
        .frame(width: 8, height: 8)
    }
}

struct BackgroundItemDetail: View {
    @Environment(LaunchdStore.self) private var store
    let item: BackgroundItem

    var body: some View {
        Form {
            if let missingPath = item.missingPath {
                Section {
                    Label {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("This entry points to a file that no longer exists.")
                            Text(missingPath)
                                .font(.callout.monospaced())
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            Text("macOS keeps removed apps in its login items database until the database is reset and you restart your Mac.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Button("Reset Login Items Database…") {
                                store.pendingBTMReset = true
                            }
                            .padding(.top, 2)
                        }
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }
            Section {
                LabeledContent("Status", value: statusDescription)
                LabeledContent("Type", value: item.type)
                if let developer = item.developerName {
                    LabeledContent("Developer", value: developer)
                }
                if let lastUse = item.lastUse {
                    LabeledContent("Last Use", value: lastUse)
                }
            }
            Section("Identifier") {
                LabeledContent("Identifier") { Text(item.identifier).textSelection(.enabled) }
                if let bundleID = item.bundleIdentifier {
                    LabeledContent("Bundle Identifier") { Text(bundleID).textSelection(.enabled) }
                }
                if let parentID = item.parentIdentifier {
                    LabeledContent("Parent") { Text(parentID).textSelection(.enabled) }
                }
            }
            if item.resolvedPath != nil || item.executablePath != nil {
                Section("File") {
                    if let path = item.resolvedPath {
                        LabeledContent("Location") { Text(path).textSelection(.enabled) }
                    }
                    if let exec = item.executablePath {
                        LabeledContent("Executable") { Text(exec).textSelection(.enabled) }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle(item.name)
        .toolbar {
            if let path = item.existingPath {
                Button("Show in Finder", systemImage: "folder") {
                    store.revealInFinder(path: path)
                }
            }
            Button("Reset Database…", systemImage: "arrow.counterclockwise") {
                store.pendingBTMReset = true
            }
        }
    }

    private var statusDescription: String {
        let state = item.isEnabled ? String(localized: "Enabled") : String(localized: "Disabled")
        let permission = item.isAllowed ? String(localized: "Allowed") : String(localized: "Disallowed")
        return "\(state) · \(permission)"
    }
}
