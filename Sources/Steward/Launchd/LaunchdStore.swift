import AppKit
import Observation

/// What launchd is doing with a job.
enum JobState: Hashable {
    case running(pid: Int)
    /// Loaded and waiting for its next start.
    case loaded(lastExit: String?)
    case unloaded
    case disabled

    var isLoaded: Bool {
        switch self {
        case .running, .loaded: true
        case .unloaded, .disabled: false
        }
    }
}

struct ActionError: Identifiable {
    let id = UUID()
    let title: String
    let message: String
}

@MainActor @Observable
final class LaunchdStore {
    private(set) var jobs: [JobSource: [Job]] = [:]
    private(set) var backgroundItems: [BackgroundItem] = []
    private(set) var hasLoadedBackgroundItems = false
    private(set) var isLoadingBackgroundItems = false
    private var services: [String: [String: ServiceStatus]] = [:]
    private var overrides: [String: [String: Bool]] = [:]
    /// Bumped on every status refresh, so views can reload what they derive from it.
    private(set) var generation = 0

    /// Unsaved edits of property lists, by job ID.
    var drafts: [Job.ID: String] = [:]
    var error: ActionError?
    var notice: ActionError?
    var pendingDeletion: Job?
    var pendingBTMReset = false

    func job(id: Job.ID?) -> Job? {
        guard let id else { return nil }
        return jobs.values.lazy.flatMap { $0 }.first { $0.id == id }
    }

    func backgroundItem(id: BackgroundItem.ID?) -> BackgroundItem? {
        guard let id else { return nil }
        return backgroundItems.first { $0.id == id }
    }

    var missingBackgroundItems: [BackgroundItem] {
        backgroundItems.filter(\.isMissing)
    }

    /// Items currently disallowed (turned off) in System Settings, excluding missing ones.
    var disallowedBackgroundItems: [BackgroundItem] {
        backgroundItems.filter { !$0.isAllowed && !$0.isMissing }
    }

    func state(of job: Job) -> JobState {
        if let service = services[job.source.domain]?[job.label] {
            if let pid = service.pid { return .running(pid: pid) }
            return .loaded(lastExit: service.lastExit)
        }
        let override = overrides[job.source.domain]?[job.label]
        if override == true || (override == nil && job.disabledInFile) { return .disabled }
        return .unloaded
    }

    // MARK: Loading

    /// Rescans the property lists and refreshes their status.
    /// Login items (`sfltool dumpbtm`) ask macOS for administrator authorization, so they are
    /// loaded only when the user explicitly requests it via `loadBackgroundItems()`.
    func reload() async {
        jobs = await Task.detached {
            Dictionary(uniqueKeysWithValues: JobSource.allCases.map { ($0, JobScanner.scan($0)) })
        }.value
        await refreshStatus()
    }

    /// Runs `sfltool dumpbtm` once on explicit user action.
    func loadBackgroundItems() async {
        guard !isLoadingBackgroundItems else { return }
        isLoadingBackgroundItems = true
        defer { isLoadingBackgroundItems = false }
        let output = await Task.detached { BTMTool.dump() }.value
        if let output {
            backgroundItems = BTMTool.parse(output)
            hasLoadedBackgroundItems = true
        }
    }

    func refreshStatus() async {
        let gui = Launchctl.guiDomain
        let (guiServices, systemServices, guiOverrides, systemOverrides) = await Task.detached {
            (Launchctl.services(in: gui), Launchctl.services(in: "system"),
             Launchctl.disabledOverrides(in: gui), Launchctl.disabledOverrides(in: "system"))
        }.value
        services = [gui: guiServices, "system": systemServices]
        overrides = [gui: guiOverrides, "system": systemOverrides]
        generation += 1
    }

    // MARK: Property list text

    /// The file as XML text. Binary property lists are shown as XML and saved as XML.
    nonisolated static func text(of url: URL) -> String {
        guard let data = try? Data(contentsOf: url) else { return "" }
        if data.starts(with: Array("bplist".utf8)),
           let plist = try? PropertyListSerialization.propertyList(from: data, format: nil),
           let xml = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
            return String(decoding: xml, as: UTF8.self)
        }
        return String(decoding: data, as: UTF8.self)
    }

    func text(for job: Job) -> String {
        drafts[job.id] ?? Self.text(of: job.url)
    }

    func hasUnsavedChanges(_ job: Job) -> Bool {
        guard let draft = drafts[job.id] else { return false }
        return draft != Self.text(of: job.url)
    }

    func revert(_ job: Job) {
        drafts[job.id] = nil
    }

    // MARK: Actions

    func runNow(_ job: Job) async {
        await perform(String(localized: "Couldn't start \(job.label)"), [["kickstart", job.serviceTarget]])
    }

    func restart(_ job: Job) async {
        await perform(String(localized: "Couldn't restart \(job.label)"), [["kickstart", "-k", job.serviceTarget]])
    }

    func stop(_ job: Job) async {
        await perform(String(localized: "Couldn't stop \(job.label)"), [["kill", "SIGTERM", job.serviceTarget]])
    }

    /// Enables the job and loads it, or unloads it and keeps it from loading at the next login.
    func setEnabled(_ enabled: Bool, _ job: Job) async {
        if enabled {
            await perform(String(localized: "Couldn't enable \(job.label)"), [
                ["enable", job.serviceTarget],
                ["bootstrap", job.source.domain, job.url.path],
            ])
        } else {
            await perform(String(localized: "Couldn't disable \(job.label)"), [
                ["bootout", job.serviceTarget],
                ["disable", job.serviceTarget],
            ])
        }
    }

    /// Writes the draft back to the file. A job that was loaded is reloaded so that the change
    /// takes effect.
    func save(_ job: Job) async {
        guard let text = drafts[job.id] else { return }
        let title = String(localized: "Couldn't save \(job.label)")
        let data = Data(text.utf8)
        let plist: [String: Any]
        do {
            guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
                error = ActionError(title: title, message: String(localized: "The top level of a launchd property list must be a dictionary."))
                return
            }
            plist = dict
        } catch {
            let reason = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String ?? error.localizedDescription
            self.error = ActionError(title: title, message: String(localized: "The text isn't a valid property list: \(reason)"))
            return
        }
        guard let newLabel = plist["Label"] as? String, !newLabel.isEmpty else {
            error = ActionError(title: title, message: String(localized: "The property list needs a Label string."))
            return
        }

        let wasLoaded = state(of: job).isLoaded
        if wasLoaded {
            _ = await Task.detached { Launchctl.run(["bootout", job.serviceTarget]) }.value
        }
        do {
            try data.write(to: job.url, options: .atomic)
        } catch {
            self.error = ActionError(title: title, message: error.localizedDescription)
            await reload()
            return
        }
        drafts[job.id] = nil
        if wasLoaded {
            await perform(String(localized: "Saved, but couldn't reload \(newLabel)"), [
                ["enable", "\(job.source.domain)/\(newLabel)"],
                ["bootstrap", job.source.domain, job.url.path],
            ])
        } else {
            await reload()
        }
    }

    /// Writes what the job is for into its property list's `Description` key, or removes the key
    /// when the text is blank. launchd ignores the key, so the job isn't reloaded.
    func setDescription(_ text: String, for job: Job) async {
        guard job.source.isEditable, !hasUnsavedChanges(job),
              JobDescription.normalized(text) != job.jobDescription else { return }
        do {
            let data = try JobDescription.setting(text, in: Data(contentsOf: job.url))
            try data.write(to: job.url, options: .atomic)
            // A draft left equal to the old file would show the old text in the Property List tab.
            drafts[job.id] = nil
        } catch {
            self.error = ActionError(title: String(localized: "Couldn't save the description of \(job.label)"),
                                     message: error.localizedDescription)
        }
        await reload()
    }

    /// Unloads the job and moves its property list to the Trash. Jobs outside your home folder
    /// need an administrator password; their helper tool goes to the Trash with them.
    func delete(_ job: Job) async {
        guard job.source.canDelete else { return }
        let title = String(localized: "Couldn't move \(job.label) to the Trash")
        if job.source.domain != "system", state(of: job).isLoaded {
            _ = await Task.detached { Launchctl.run(["bootout", job.serviceTarget]) }.value
        }
        if job.source.deletionNeedsAdmin {
            let trash = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash", directoryHint: .isDirectory)
            let command = TrashCommand.make(job: job, files: [job.url.path] + [job.helperTool].compactMap { $0 },
                                            trash: trash, owner: "\(getuid()):\(getgid())",
                                            fileExists: { FileManager.default.fileExists(atPath: $0) })
            switch AdminShell.run(command) {
            case .succeeded, .cancelled: break
            case .failed(let message): error = ActionError(title: title, message: message)
            }
        } else {
            do {
                try FileManager.default.trashItem(at: job.url, resultingItemURL: nil)
            } catch {
                self.error = ActionError(title: title, message: error.localizedDescription)
            }
        }
        drafts[job.id] = nil
        await reload()
    }

    /// Resets macOS Background Task Management (`sfltool resetbtm`) as administrator.
    func resetBackgroundItems() async {
        switch AdminShell.run(BTMTool.resetCommand) {
        case .succeeded:
            notice = ActionError(
                title: String(localized: "Login Items Database Reset"),
                message: String(localized: "Restart your Mac to finish clearing removed apps from System Settings → General → Login Items & Extensions.")
            )
            await reload()
        case .cancelled:
            break
        case .failed(let message):
            error = ActionError(title: String(localized: "Couldn't reset the login items database"), message: message)
        }
    }

    /// Jobs that look left behind by apps that were removed.
    var leftovers: [Job] {
        JobSource.allCases.flatMap { jobs[$0] ?? [] }.filter(\.isLeftover)
    }

    func jobs(for item: SidebarItem) -> [Job] {
        switch item {
        case .jobs(let source): jobs[source] ?? []
        case .leftovers: leftovers
        case .loginItems: []
        }
    }

    func badgeCount(for item: SidebarItem) -> Int {
        switch item {
        case .jobs(let source): jobs[source]?.count ?? 0
        case .leftovers: leftovers.count
        case .loginItems: missingBackgroundItems.count
        }
    }

    func revealInFinder(_ job: Job) {
        NSWorkspace.shared.activateFileViewerSelecting([job.url])
    }

    func revealInFinder(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)])
    }

    /// Runs launchctl commands in order, stopping at the first that fails, then reloads.
    private func perform(_ title: String, _ commands: [[String]]) async {
        let failure = await Task.detached { () -> Launchctl.Output? in
            for command in commands {
                let output = Launchctl.run(command)
                if !output.succeeded { return output }
            }
            return nil
        }.value
        if let failure {
            var message = failure.message
            if message.contains("Input/output error") {
                message += "\n\n" + String(localized: "launchctl gives this error when the job is already loaded, is disabled, or has a property list launchd can't use.")
            }
            error = ActionError(title: title, message: message)
        }
        await reload()
    }
}
