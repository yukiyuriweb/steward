import AppKit

/// Where a launchd job's property list lives, which decides the launchd domain it runs in
/// and what Steward lets you do with it.
enum JobSource: String, CaseIterable, Identifiable, Hashable, Sendable {
    case userAgents, agents, daemons, appleAgents, appleDaemons

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .userAgents: "My Agents"
        case .agents: "Agents"
        case .daemons: "Daemons"
        case .appleAgents: "Apple Agents"
        case .appleDaemons: "Apple Daemons"
        }
    }

    var systemImage: String {
        switch self {
        case .userAgents: "person"
        case .agents: "person.2"
        case .daemons: "gearshape.2"
        case .appleAgents: "apple.logo"
        case .appleDaemons: "cpu"
        }
    }

    var directory: URL {
        switch self {
        case .userAgents:
            FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/LaunchAgents", directoryHint: .isDirectory)
        case .agents: URL(filePath: "/Library/LaunchAgents", directoryHint: .isDirectory)
        case .daemons: URL(filePath: "/Library/LaunchDaemons", directoryHint: .isDirectory)
        case .appleAgents: URL(filePath: "/System/Library/LaunchAgents", directoryHint: .isDirectory)
        case .appleDaemons: URL(filePath: "/System/Library/LaunchDaemons", directoryHint: .isDirectory)
        }
    }

    /// The launchd domain target the jobs are loaded into: agents run in the logged-in user's
    /// GUI domain, daemons in the system domain.
    var domain: String {
        switch self {
        case .userAgents, .agents, .appleAgents: Launchctl.guiDomain
        case .daemons, .appleDaemons: "system"
        }
    }

    /// Only your own agents can be edited, created and deleted; the rest need root to change.
    var isEditable: Bool { self == .userAgents }

    /// Apple's folders are on the sealed system volume, which even root can't change.
    var isApple: Bool { self == .appleAgents || self == .appleDaemons }

    /// Whether the job can be moved to the Trash, and whether that needs administrator rights.
    var canDelete: Bool { !isApple }
    var deletionNeedsAdmin: Bool { self == .agents || self == .daemons }

    /// Agents in your GUI domain can be started, stopped, enabled and disabled without root.
    /// Apple's own agents are left alone.
    var isControllable: Bool { self == .userAgents || self == .agents }
}

/// A launchd job read from its property list.
struct Job: Identifiable, Hashable, Sendable {
    var id: String { url.path }
    let url: URL
    let source: JobSource
    let label: String
    /// What the job is for, from the property list's `Description` key. launchd ignores the key.
    let jobDescription: String?
    /// False when the file couldn't be read as a property list dictionary.
    let isValid: Bool
    let arguments: [String]
    let schedule: Schedule
    let standardOutPath: String?
    let standardErrorPath: String?
    let workingDirectory: String?
    /// The `Disabled` key of the property list.
    let disabledInFile: Bool
    /// The program's absolute path, if the property list gives one.
    let programPath: String?
    let programExists: Bool
    /// `AssociatedBundleIdentifiers`: the apps the job belongs to.
    let associatedBundleIDs: [String]
    /// True when none of the associated apps is installed.
    let associatedAppsMissing: Bool
    /// The target path if the property list itself is a broken symbolic link.
    let brokenSymlinkTarget: String?

    /// Why the job looks left behind by an app that was removed, or nil. Only for jobs outside
    /// Apple's folders.
    var leftoverReason: String? {
        guard !source.isApple else { return nil }
        if let target = brokenSymlinkTarget {
            return String(localized: "Broken symbolic link: \(target)")
        }
        guard isValid else { return nil }
        if associatedAppsMissing {
            return String(localized: "Its app isn't installed (\(associatedBundleIDs.joined(separator: ", "))).")
        }
        if let programPath, !programExists {
            return String(localized: "Its program doesn't exist: \(programPath)")
        }
        return nil
    }

    var isLeftover: Bool { leftoverReason != nil }

    /// The second line of the job's row: why it's broken or left behind, else its description,
    /// else its command.
    var subtitle: String {
        if let reason = leftoverReason { return reason }
        if !isValid { return String(localized: "Not a valid property list") }
        return jobDescription ?? commandSummary
    }

    var serviceTarget: String { "\(source.domain)/\(label)" }

    /// The command line, quoted as a shell would need it.
    var commandLine: String {
        arguments.map(Self.shellQuoted).joined(separator: " ")
    }

    /// A short form of the command for list rows: the script of `sh -c`, or the program's
    /// name followed by its arguments.
    var commandSummary: String {
        guard let first = arguments.first else { return "" }
        let program = (first as NSString).lastPathComponent
        if arguments.count >= 3, ["sh", "bash", "zsh"].contains(program), arguments[1].hasPrefix("-"), arguments[1].hasSuffix("c") {
            return arguments[2]
        }
        return ([program] + arguments.dropFirst()).joined(separator: " ")
    }

    static func shellQuoted(_ argument: String) -> String {
        let safe = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "@%+=:,./-_~"))
        if !argument.isEmpty, argument.unicodeScalars.allSatisfy(safe.contains) { return argument }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

extension Job {
    /// Reads a job from its property list. A file that isn't a valid property list still
    /// becomes a job, named after the file, so that it can be found and fixed.
    init(url: URL, source: JobSource) {
        self.url = url
        self.source = source
        let fileLabel = url.deletingPathExtension().lastPathComponent
        guard let data = try? Data(contentsOf: url),
              let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            label = fileLabel
            jobDescription = nil
            isValid = false
            arguments = []
            schedule = Schedule()
            standardOutPath = nil
            standardErrorPath = nil
            workingDirectory = nil
            disabledInFile = false
            programPath = nil
            programExists = true
            associatedBundleIDs = []
            associatedAppsMissing = false
            if let destination = try? FileManager.default.destinationOfSymbolicLink(atPath: url.path),
               !FileManager.default.fileExists(atPath: url.path) {
                brokenSymlinkTarget = destination
            } else {
                brokenSymlinkTarget = nil
            }
            return
        }
        brokenSymlinkTarget = nil
        label = plist["Label"] as? String ?? fileLabel
        jobDescription = JobDescription.normalized(plist[JobDescription.key] as? String)
        isValid = true
        if let args = plist["ProgramArguments"] as? [String], !args.isEmpty {
            arguments = args
        } else if let program = plist["Program"] as? String {
            arguments = [program]
        } else {
            arguments = []
        }
        schedule = Schedule(plist: plist)
        standardOutPath = plist["StandardOutPath"] as? String
        standardErrorPath = plist["StandardErrorPath"] as? String
        workingDirectory = plist["WorkingDirectory"] as? String
        disabledInFile = plist["Disabled"] as? Bool ?? false
        let program = (plist["Program"] as? String) ?? arguments.first
        programPath = program.flatMap { $0.hasPrefix("/") ? $0 : nil }
        programExists = programPath.map { FileManager.default.fileExists(atPath: $0) } ?? true
        associatedBundleIDs = plist["AssociatedBundleIdentifiers"] as? [String]
            ?? (plist["AssociatedBundleIdentifiers"] as? String).map { [$0] } ?? []
        associatedAppsMissing = !associatedBundleIDs.isEmpty && associatedBundleIDs.allSatisfy {
            NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) == nil
        }
    }

    /// The helper tool an app installed for this job, if it's still on disk: a program in
    /// /Library/PrivilegedHelperTools. It goes to the Trash with the job.
    var helperTool: String? {
        guard let programPath, programExists, programPath.hasPrefix("/Library/PrivilegedHelperTools/") else { return nil }
        return programPath
    }
}

/// The `Description` key: a free-text note on what a job is for. launchd has no key for this
/// and ignores keys it doesn't know, so the note can live in the property list itself.
enum JobDescription {
    static let key = "Description"

    struct NotADictionary: LocalizedError {
        var errorDescription: String? {
            String(localized: "The top level of a launchd property list must be a dictionary.")
        }
    }

    /// The text trimmed, or nil when nothing is left.
    static func normalized(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// The property list with its description set, or removed when the text is blank, written
    /// back as XML. The other keys are kept as they are.
    static func setting(_ text: String, in data: Data) throws -> Data {
        guard var plist = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw NotADictionary()
        }
        plist[key] = normalized(text)
        return try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    }
}

/// The description being edited in the overview, and the one last saved, so that a field
/// that disappears untouched saves nothing and one change is written only once.
struct DescriptionEdit: Equatable {
    var text: String
    private(set) var saved: String?

    init(_ description: String?) {
        text = description ?? ""
        saved = description
    }

    /// The text to write if it differs from what was last saved, marking it saved; else nil.
    mutating func takeChange() -> String? {
        let normalized = JobDescription.normalized(text)
        guard normalized != saved else { return nil }
        saved = normalized
        return text
    }

    /// Follows a description that changed in the file.
    mutating func sync(_ description: String?) {
        guard description != saved else { return }
        self = DescriptionEdit(description)
    }
}

enum JobScanner {
    static func scan(_ source: JobSource) -> [Job] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: source.directory, includingPropertiesForKeys: nil)) ?? []
        return urls
            .filter { $0.pathExtension == "plist" }
            .map { Job(url: $0, source: source) }
            .sorted { $0.label.localizedStandardCompare($1.label) == .orderedAscending }
    }
}
