import Foundation

/// A job's entry in a launchd domain's service list.
struct ServiceStatus: Hashable, Sendable {
    /// The process ID while the job runs.
    var pid: Int?
    /// The last exit status as launchctl prints it (a number, or a code such as `(pe)`),
    /// or nil if the job hasn't exited since it was loaded.
    var lastExit: String?
}

/// Runs `launchctl` and reads its output.
enum Launchctl {
    struct Output: Sendable {
        let status: Int32
        let standardOutput: String
        let standardError: String

        var succeeded: Bool { status == 0 }
        /// What launchctl said, for an error message.
        var message: String {
            let text = [standardError, standardOutput]
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first { !$0.isEmpty }
            return text ?? String(localized: "launchctl exited with status \(Int(status)).")
        }
    }

    static let guiDomain = "gui/\(getuid())"

    static func run(_ arguments: [String]) -> Output {
        let process = Process()
        process.executableURL = URL(filePath: "/bin/launchctl")
        process.arguments = arguments
        let out = Pipe(), err = Pipe()
        process.standardOutput = out
        process.standardError = err
        do {
            try process.run()
        } catch {
            return Output(status: -1, standardOutput: "", standardError: error.localizedDescription)
        }
        // Read before waiting: `launchctl print system` outputs more than a pipe holds.
        let outData = out.fileHandleForReading.readDataToEndOfFile()
        let errData = err.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Output(status: process.terminationStatus,
                      standardOutput: String(decoding: outData, as: UTF8.self),
                      standardError: String(decoding: errData, as: UTF8.self))
    }

    /// The loaded services of a domain, by label.
    static func services(in domain: String) -> [String: ServiceStatus] {
        parseServices(run(["print", domain]).standardOutput)
    }

    /// The overrides set with `launchctl enable` and `disable`, by label: true if disabled.
    static func disabledOverrides(in domain: String) -> [String: Bool] {
        parseDisabled(run(["print-disabled", domain]).standardOutput)
    }

    /// The top-level `key = value` lines of `launchctl print <service>`.
    static func details(of serviceTarget: String) -> [String: String]? {
        let output = run(["print", serviceTarget])
        guard output.succeeded else { return nil }
        return parseDetails(output.standardOutput)
    }

    // MARK: Parsing

    static func parseServices(_ text: String) -> [String: ServiceStatus] {
        var result: [String: ServiceStatus] = [:]
        var inServices = false
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !inServices {
                if line.hasPrefix("\tservices = {") { inServices = true }
                continue
            }
            if trimmed == "}" { break }
            let fields = trimmed.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 3 else { continue }
            let pid = Int(fields[0]).flatMap { $0 > 0 ? $0 : nil }
            let exit = fields[1] == "-" ? nil : String(fields[1])
            let label = fields[2...].joined(separator: " ")
            result[label] = ServiceStatus(pid: pid, lastExit: exit)
        }
        return result
    }

    static func parseDisabled(_ text: String) -> [String: Bool] {
        var result: [String: Bool] = [:]
        for line in text.split(separator: "\n") {
            let parts = line.components(separatedBy: " => ")
            guard parts.count == 2 else { continue }
            let label = parts[0].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let value = parts[1].trimmingCharacters(in: .whitespaces)
            result[label] = value == "disabled" || value == "true"
        }
        return result
    }

    static func parseDetails(_ text: String) -> [String: String] {
        var result: [String: String] = [:]
        for line in text.split(separator: "\n") where line.hasPrefix("\t") && !line.hasPrefix("\t\t") {
            let parts = line.dropFirst().components(separatedBy: " = ")
            guard parts.count >= 2 else { continue }
            result[parts[0]] = parts[1...].joined(separator: " = ")
        }
        return result
    }
}
