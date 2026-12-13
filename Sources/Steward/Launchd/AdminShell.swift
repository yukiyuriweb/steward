import Foundation

/// Runs shell commands as root through AppleScript's `with administrator privileges`, which
/// shows the system's administrator password dialog. Runs in this process, so macOS keeps the
/// authorization for a few minutes.
@MainActor
enum AdminShell {
    enum Outcome: Equatable {
        case succeeded
        case cancelled
        case failed(String)
    }

    static func run(_ command: String) -> Outcome {
        let source = "do shell script \"\(appleScriptEscaped(command))\" with administrator privileges"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
        guard let error else { return .succeeded }
        // -128: the person cancelled the password dialog.
        if (error[NSAppleScript.errorNumber] as? Int) == -128 { return .cancelled }
        return .failed(error[NSAppleScript.errorMessage] as? String ?? String(describing: error))
    }

    nonisolated static func appleScriptEscaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// Builds the root shell command that removes a job: unload it from the system domain, then
/// move its property list and helper tool to your Trash, owned by you so that emptying the
/// Trash needs no password.
enum TrashCommand {
    static func make(job: Job, files: [String], trash: URL, owner: String, fileExists: (String) -> Bool) -> String {
        var steps: [String] = []
        if job.source.domain == "system" {
            // Fails harmlessly when the job isn't loaded.
            steps.append("(/bin/launchctl bootout \(Job.shellQuoted(job.serviceTarget)) || true)")
        }
        var taken = Set<String>()
        for file in files {
            let destination = uniqueDestination(for: file, in: trash) { fileExists($0) || taken.contains($0) }
            taken.insert(destination)
            steps.append("/bin/mv -f \(Job.shellQuoted(file)) \(Job.shellQuoted(destination))")
            steps.append("/usr/sbin/chown -h \(Job.shellQuoted(owner)) \(Job.shellQuoted(destination))")
        }
        return steps.joined(separator: " && ")
    }

    /// A name in the Trash that isn't taken, adding " 2", " 3"… before the extension as Finder does.
    static func uniqueDestination(for file: String, in trash: URL, isTaken: (String) -> Bool) -> String {
        let name = (file as NSString).lastPathComponent
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var candidate = trash.appending(path: name).path
        var number = 2
        while isTaken(candidate) {
            candidate = trash.appending(path: ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)").path
            number += 1
        }
        return candidate
    }
}
