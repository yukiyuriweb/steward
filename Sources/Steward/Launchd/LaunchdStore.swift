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
    private var services: [String: [String: ServiceStatus]] = [:]
    private var overrides: [String: [String: Bool]] = [:]
    /// Bumped on every status refresh, so views can reload what they derive from it.
    private(set) var generation = 0

    /// Unsaved edits of property lists, by job ID.
    var drafts: [Job.ID: String] = [:]
    var error: ActionError?
    var pendingDeletion: Job?
    var isCreatingAgent = false

    func job(id: Job.ID?) -> Job? {
        guard let id else { return nil }
        return jobs.values.lazy.flatMap { $0 }.first { $0.id == id }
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
    func reload() async {
        jobs = await Task.detached {
            Dictionary(uniqueKeysWithValues: JobSource.allCases.map { ($0, JobScanner.scan($0)) })
        }.value
        await refreshStatus()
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

    /// Creates an agent in ~/Library/LaunchAgents that is not yet loaded, and returns its ID.
    func createAgent(label: String) async -> Job.ID? {
        let url = JobSource.userAgents.directory.appending(path: "\(label).plist")
        let title = String(localized: "Couldn't create \(label)")
        guard !FileManager.default.fileExists(atPath: url.path) else {
            error = ActionError(title: title, message: String(localized: "\(url.lastPathComponent) already exists."))
            return nil
        }
        let log = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/\(label).log").path
        let plist: [String: Any] = [
            "Label": label,
            "ProgramArguments": ["/bin/sh", "-c", "echo \"Hello from \(label)\""],
            "StartCalendarInterval": ["Hour": 9, "Minute": 0],
            "StandardOutPath": log,
            "StandardErrorPath": log,
        ]
        do {
            try FileManager.default.createDirectory(at: JobSource.userAgents.directory, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: url, options: .withoutOverwriting)
        } catch {
            self.error = ActionError(title: title, message: error.localizedDescription)
            return nil
        }
        await reload()
        return url.path
    }

    /// Unloads the job and moves its property list to the Trash.
    func delete(_ job: Job) async {
        if state(of: job).isLoaded {
            _ = await Task.detached { Launchctl.run(["bootout", job.serviceTarget]) }.value
        }
        do {
            try FileManager.default.trashItem(at: job.url, resultingItemURL: nil)
        } catch {
            self.error = ActionError(title: String(localized: "Couldn't move \(job.label) to the Trash"), message: error.localizedDescription)
        }
        drafts[job.id] = nil
        await reload()
    }

    func revealInFinder(_ job: Job) {
        NSWorkspace.shared.activateFileViewerSelecting([job.url])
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
