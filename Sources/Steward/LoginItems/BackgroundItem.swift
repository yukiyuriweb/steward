import Foundation

/// An entry from macOS Background Task Management (`sfltool dumpbtm`), shown in
/// System Settings → General → Login Items & Extensions.
struct BackgroundItem: Identifiable, Hashable, Sendable {
    let id: String
    let uid: String
    let uuid: String
    let name: String
    let developerName: String?
    let type: String
    let isEnabled: Bool
    let isAllowed: Bool
    let identifier: String
    let bundleIdentifier: String?
    let parentIdentifier: String?
    let resolvedPath: String?
    let executablePath: String?
    let lastUse: String?
    /// Set when the item (or its parent app) points to a path that no longer exists on disk.
    let missingPath: String?

    var isMissing: Bool { missingPath != nil }

    /// The path to reveal in Finder, if one exists on disk.
    var existingPath: String? {
        guard !isMissing else { return nil }
        return resolvedPath ?? executablePath
    }

    var subtitle: String {
        if let missingPath {
            return String(localized: "Missing: \(missingPath)")
        }
        if let developerName {
            return "\(developerName) · \(type)"
        }
        return type
    }
}

enum BTMTool {
    static let resetCommand = "/usr/bin/sfltool resetbtm"

    /// Runs `sfltool dumpbtm` and returns its standard output, or nil if it fails.
    static func dump() -> String? {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/sfltool")
        process.arguments = ["dumpbtm"]
        let stdout = Pipe()
        process.standardOutput = stdout
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// Parses the output of `sfltool dumpbtm` into items for the current user and system (-2, 0).
    static func parse(
        _ output: String,
        currentUID: String = String(getuid()),
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [BackgroundItem] {
        let rawRecords = parseRawRecords(output)
        let relevantUIDs: Set<String> = [currentUID, "-2", "0"]
        let filtered = rawRecords.filter { relevantUIDs.contains($0.uid) && $0.type != "developer" }

        // Resolve absolute paths per UID so relative child URLs (e.g. Contents/PlugIns/...) can
        // be joined against their parent app's URL.
        var byUID: [String: [RawRecord]] = [:]
        for record in filtered {
            byUID[record.uid, default: []].append(record)
        }

        var resolvedByIdentifier: [String: BackgroundItem] = [:]
        // Process system UIDs first so currentUID overrides duplicates with the same identifier.
        for uid in ["-2", "0", currentUID] {
            guard let records = byUID[uid] else { continue }
            var parentURLByID: [String: String] = [:]
            for record in records {
                if let url = record.url, url.hasPrefix("/") {
                    parentURLByID[record.identifier] = expandUIDPath(url, uid: currentUID, homePath: homePath)
                }
            }

            var missingByID: [String: String] = [:]
            var resolvedPaths: [String: String] = [:]
            var resolvedExecs: [String: String] = [:]
            for record in records {
                let path = resolveURL(record.url, parentID: record.parentIdentifier, parentURLByID: parentURLByID,
                                      currentUID: currentUID, homePath: homePath)
                let exec = record.executablePath.map { expandUIDPath($0, uid: currentUID, homePath: homePath) }
                if let path { resolvedPaths[record.id] = path }
                if let exec { resolvedExecs[record.id] = exec }
                if let path, !fileExists(path) {
                    missingByID[record.identifier] = path
                } else if let exec, !fileExists(exec) {
                    missingByID[record.identifier] = exec
                }
            }

            for record in records {
                let path = resolvedPaths[record.id]
                let exec = resolvedExecs[record.id]
                let missing: String? = missingByID[record.identifier]
                    ?? record.parentIdentifier.flatMap { missingByID[$0] }
                let item = BackgroundItem(
                    id: record.id,
                    uid: record.uid,
                    uuid: record.uuid,
                    name: record.name ?? record.identifier,
                    developerName: record.developerName,
                    type: record.type,
                    isEnabled: record.isEnabled,
                    isAllowed: record.isAllowed,
                    identifier: record.identifier,
                    bundleIdentifier: record.bundleIdentifier,
                    parentIdentifier: record.parentIdentifier,
                    resolvedPath: path,
                    executablePath: exec,
                    lastUse: record.lastUse,
                    missingPath: missing
                )
                resolvedByIdentifier[record.identifier] = item
            }
        }

        return resolvedByIdentifier.values.sorted { lhs, rhs in
            if lhs.isMissing != rhs.isMissing { return lhs.isMissing }
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.identifier < rhs.identifier
        }
    }

    // MARK: - Internal Parsing

    private struct RawRecord {
        var uid: String
        var uuid = ""
        var name: String?
        var developerName: String?
        var type = ""
        var isEnabled = false
        var isAllowed = true
        var identifier = ""
        var bundleIdentifier: String?
        var parentIdentifier: String?
        var url: String?
        var executablePath: String?
        var lastUse: String?

        var id: String { "\(uid):\(uuid.isEmpty ? identifier : uuid)" }
    }

    private static func parseRawRecords(_ output: String) -> [RawRecord] {
        var results: [RawRecord] = []
        var currentUID: String?
        var current: RawRecord?

        func flush() {
            if let record = current, !record.identifier.isEmpty {
                results.append(record)
            }
            current = nil
        }

        for rawLine in output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            let line = String(rawLine)
            if line.hasPrefix(" Records for UID ") {
                flush()
                let rest = line.dropFirst(" Records for UID ".count)
                currentUID = rest.split(separator: " ", maxSplits: 1).first.map(String.init)
                continue
            }
            guard let uid = currentUID else { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#"), trimmed.hasSuffix(":"),
               Int(trimmed.dropFirst().dropLast()) != nil {
                flush()
                current = RawRecord(uid: uid)
                continue
            }
            guard var record = current, let colon = trimmed.firstIndex(of: ":") else { continue }
            let key = String(trimmed[..<colon])
            let value = trimmed[trimmed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            let nonNull: String? = (value.isEmpty || value == "(null)") ? nil : value

            switch key {
            case "UUID": record.uuid = value
            case "Name": record.name = nonNull
            case "Developer Name": record.developerName = nonNull
            case "Type": record.type = stripHexSuffix(value)
            case "Disposition":
                record.isEnabled = value.contains("enabled")
                record.isAllowed = !value.contains("disallowed")
            case "Identifier": record.identifier = value
            case "Bundle Identifier": record.bundleIdentifier = nonNull
            case "Parent Identifier": record.parentIdentifier = nonNull
            case "URL": record.url = nonNull
            case "Executable Path": record.executablePath = nonNull
            case "Last Use": record.lastUse = nonNull
            default: break
            }
            current = record
        }
        flush()
        return results
    }

    private static func stripHexSuffix(_ text: String) -> String {
        guard let paren = text.range(of: " (0x", options: .backwards) else { return text }
        return String(text[..<paren.lowerBound])
    }

    /// `sfltool dumpbtm` writes user paths as `/Users/<uid>/...` instead of `/Users/<username>/...`.
    static func expandUIDPath(_ path: String, uid: String, homePath: String) -> String {
        let prefix = "/Users/\(uid)/"
        if path.hasPrefix(prefix) {
            let base = homePath.hasSuffix("/") ? String(homePath.dropLast()) : homePath
            return base + "/" + path.dropFirst(prefix.count)
        }
        return path
    }

    private static func resolveURL(
        _ url: String?,
        parentID: String?,
        parentURLByID: [String: String],
        currentUID: String,
        homePath: String
    ) -> String? {
        guard let url else { return nil }
        if url.hasPrefix("/") {
            return expandUIDPath(url, uid: currentUID, homePath: homePath)
        }
        if let parentID, let parentPath = parentURLByID[parentID] {
            return (parentPath as NSString).appendingPathComponent(url)
        }
        return nil
    }
}
