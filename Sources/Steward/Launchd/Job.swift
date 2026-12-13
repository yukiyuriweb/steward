import Foundation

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
    /// False when the file couldn't be read as a property list dictionary.
    let isValid: Bool
    let arguments: [String]
    let schedule: Schedule
    let standardOutPath: String?
    let standardErrorPath: String?
    let workingDirectory: String?
    /// The `Disabled` key of the property list.
    let disabledInFile: Bool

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
            isValid = false
            arguments = []
            schedule = Schedule()
            standardOutPath = nil
            standardErrorPath = nil
            workingDirectory = nil
            disabledInFile = false
            return
        }
        label = plist["Label"] as? String ?? fileLabel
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
