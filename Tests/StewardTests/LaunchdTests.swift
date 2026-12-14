import Foundation
import Testing
@testable import Steward

struct LaunchctlParsingTests {
    @Test func parsesServiceList() {
        let text = """
        gui/501 = {
        \ttype = login
        \tservices = {
        \t\t    1007      - \tcom.example.running
        \t\t       0      0 \tcom.example.idle
        \t\t       0     78 \tcom.example.failed
        \t\t   54259   (pe) \tcom.example.pending
        \t}
        \tunmanaged processes = {
        \t\t     123      - \tnot.a.service
        \t}
        }
        """
        let services = Launchctl.parseServices(text)
        #expect(services.count == 4)
        #expect(services["com.example.running"] == ServiceStatus(pid: 1007, lastExit: nil))
        #expect(services["com.example.idle"] == ServiceStatus(pid: nil, lastExit: "0"))
        #expect(services["com.example.failed"]?.lastExit == "78")
        #expect(services["com.example.pending"]?.pid == 54259)
        #expect(services["not.a.service"] == nil)
    }

    @Test func parsesDisabledOverrides() {
        let text = """
        disabled services = {
        \t"com.example.on" => enabled
        \t"com.example.off" => disabled
        \t"com.example.old" => true
        }
        """
        let overrides = Launchctl.parseDisabled(text)
        #expect(overrides == ["com.example.on": false, "com.example.off": true, "com.example.old": true])
    }

    @Test func parsesTopLevelDetails() {
        let text = "gui/501/com.example = {\n\tstate = running\n\truns = 3\n\tlast exit code = 0\n\tenvironment = {\n\t\tPATH = /usr/bin\n\t}\n}"
        let details = Launchctl.parseDetails(text)
        #expect(details["runs"] == "3")
        #expect(details["last exit code"] == "0")
        #expect(details["PATH"] == nil)
    }
}

struct ScheduleTests {
    let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Tokyo")!
        return calendar
    }()

    func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        // December 2026: the 14th is a Monday.
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    @Test func dailyAtFixedTime() {
        let interval = CalendarInterval(minute: 0, hour: 9)
        #expect(interval.nextFire(after: date(14, 8, 30), calendar: calendar) == date(14, 9, 0))
        #expect(interval.nextFire(after: date(14, 9, 0), calendar: calendar) == date(15, 9, 0))
    }

    @Test func weekdayZeroAndSevenAreSunday() {
        // The 20th is a Sunday.
        #expect(CalendarInterval(minute: 0, hour: 9, weekday: 0).nextFire(after: date(14, 12, 0), calendar: calendar) == date(20, 9, 0))
        #expect(CalendarInterval(minute: 0, hour: 9, weekday: 7).nextFire(after: date(14, 12, 0), calendar: calendar) == date(20, 9, 0))
        #expect(CalendarInterval(minute: 0, hour: 9, weekday: 1).nextFire(after: date(14, 12, 0), calendar: calendar) == date(21, 9, 0))
    }

    @Test func hourWithoutMinuteFiresEveryMinuteOfThatHour() {
        let interval = CalendarInterval(hour: 9)
        #expect(interval.nextFire(after: date(14, 9, 30), calendar: calendar) == date(14, 9, 31))
        #expect(interval.nextFire(after: date(14, 9, 59), calendar: calendar) == date(15, 9, 0))
        #expect(interval.nextFire(after: date(14, 7, 0), calendar: calendar) == date(14, 9, 0))
    }

    @Test func minuteOnlyFiresHourly() {
        #expect(CalendarInterval(minute: 15).nextFire(after: date(14, 9, 30), calendar: calendar) == date(14, 10, 15))
    }

    @Test func readsSingleAndMultipleIntervals() {
        let one = Schedule(plist: ["StartCalendarInterval": ["Hour": 3, "Minute": 30], "RunAtLoad": true])
        #expect(one.calendar == [CalendarInterval(minute: 30, hour: 3)])
        #expect(one.runAtLoad)
        let many = Schedule(plist: ["StartCalendarInterval": [["Hour": 3], ["Weekday": 1]], "KeepAlive": ["SuccessfulExit": false]])
        #expect(many.calendar.count == 2)
        #expect(many.keepAlive)
        #expect(Schedule(plist: [:]).isEmpty)
    }
}

struct JobTests {
    @Test func summarizesShellCommands() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let shell = directory.appending(path: "shell.plist")
        try PropertyListSerialization.data(fromPropertyList: ["Label": "a", "ProgramArguments": ["/bin/zsh", "-lc", "echo hi"]], format: .xml, options: 0).write(to: shell)
        let job = Job(url: shell, source: .userAgents)
        #expect(job.commandSummary == "echo hi")
        #expect(job.commandLine == "/bin/zsh -lc 'echo hi'")

        let broken = directory.appending(path: "broken.plist")
        try Data("<plist><dict>".utf8).write(to: broken)
        let brokenJob = Job(url: broken, source: .userAgents)
        #expect(!brokenJob.isValid)
        #expect(brokenJob.label == "broken")
    }
}

struct LeftoverTests {
    func job(_ plist: [String: Any], source: JobSource = .daemons) throws -> Job {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "job.plist")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
        return Job(url: url, source: source)
    }

    @Test func missingProgramIsLeftover() throws {
        let gone = try job(["Label": "a", "Program": "/Library/PrivilegedHelperTools/no.such.helper"])
        #expect(gone.isLeftover)
        #expect(gone.helperTool == nil)
        let present = try job(["Label": "b", "ProgramArguments": ["/bin/sh", "-c", "true"]])
        #expect(!present.isLeftover)
    }

    @Test func missingAppIsLeftover() throws {
        let orphan = try job(["Label": "a", "Program": "/bin/sh", "AssociatedBundleIdentifiers": ["invalid.example.no-such-app"]])
        #expect(orphan.isLeftover)
        let installed = try job(["Label": "b", "Program": "/bin/sh", "AssociatedBundleIdentifiers": ["com.apple.finder"]])
        #expect(!installed.isLeftover)
    }

    @Test func appleJobsAreNeverLeftovers() throws {
        let apple = try job(["Label": "a", "Program": "/no/such/program"], source: .appleDaemons)
        #expect(!apple.isLeftover)
        #expect(!apple.source.canDelete)
    }
}

struct TrashCommandTests {
    @Test func unloadsDaemonAndMovesFilesWithoutClobbering() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "dev.example.helper.plist")
        try PropertyListSerialization.data(fromPropertyList: ["Label": "dev.example.helper"], format: .xml, options: 0).write(to: url)
        let job = Job(url: url, source: .daemons)
        let trash = URL(filePath: "/Users/me/.Trash")
        let command = TrashCommand.make(job: job, files: [url.path, "/Library/PrivilegedHelperTools/dev.example.helper"],
                                        trash: trash, owner: "501:20",
                                        fileExists: { $0 == "/Users/me/.Trash/dev.example.helper.plist" })
        #expect(command == """
        (/bin/launchctl bootout system/dev.example.helper || true) && \
        /bin/mv -f \(url.path) '/Users/me/.Trash/dev.example.helper 2.plist' && \
        /usr/sbin/chown -h 501:20 '/Users/me/.Trash/dev.example.helper 2.plist' && \
        /bin/mv -f /Library/PrivilegedHelperTools/dev.example.helper /Users/me/.Trash/dev.example.helper && \
        /usr/sbin/chown -h 501:20 /Users/me/.Trash/dev.example.helper
        """)
    }

    @Test func escapesForAppleScript() {
        #expect(AdminShell.appleScriptEscaped(#"mv 'a "b"\c'"#) == #"mv 'a \"b\"\\c'"#)
    }
}

struct DescriptionTests {
    func write(_ plist: [String: Any]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: "job.plist")
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: url)
        return url
    }

    @Test func readsTheDescriptionKey() throws {
        let job = Job(url: try write(["Label": "a", "Description": "  Writes the weekly macro page.\n"]), source: .userAgents)
        #expect(job.jobDescription == "Writes the weekly macro page.")
    }

    @Test func blankOrMissingDescriptionIsNil() throws {
        #expect(Job(url: try write(["Label": "a", "Description": "  "]), source: .userAgents).jobDescription == nil)
        #expect(Job(url: try write(["Label": "a"]), source: .userAgents).jobDescription == nil)
        #expect(Job(url: try write(["Label": "a", "Description": 3]), source: .userAgents).jobDescription == nil)
    }

    @Test func listRowShowsTheDescriptionInsteadOfTheCommand() throws {
        let described = Job(url: try write(["Label": "a", "Description": "Backs up notes", "ProgramArguments": ["/bin/echo", "hi"]]), source: .userAgents)
        #expect(described.subtitle == "Backs up notes")
        let plain = Job(url: try write(["Label": "a", "ProgramArguments": ["/bin/echo", "hi"]]), source: .userAgents)
        #expect(plain.subtitle == "echo hi")
    }

    @Test func settingTheDescriptionKeepsTheOtherKeys() throws {
        let original = try PropertyListSerialization.data(
            fromPropertyList: ["Label": "a", "RunAtLoad": false, "ProgramArguments": ["/bin/echo"]], format: .xml, options: 0)
        let updated = try JobDescription.setting("  Says hello  ", in: original)
        let plist = try #require(try PropertyListSerialization.propertyList(from: updated, format: nil) as? [String: Any])
        #expect(plist["Description"] as? String == "Says hello")
        #expect(plist["Label"] as? String == "a")
        #expect(plist["RunAtLoad"] as? Bool == false)
        #expect(plist["ProgramArguments"] as? [String] == ["/bin/echo"])
        #expect(String(decoding: updated, as: UTF8.self).hasPrefix("<?xml"))

        let cleared = try JobDescription.setting(" ", in: updated)
        let clearedPlist = try #require(try PropertyListSerialization.propertyList(from: cleared, format: nil) as? [String: Any])
        #expect(clearedPlist["Description"] == nil)
        #expect(clearedPlist["Label"] as? String == "a")
    }

    @Test func settingTheDescriptionRejectsNonDictionaries() throws {
        let array = try PropertyListSerialization.data(fromPropertyList: ["a"], format: .xml, options: 0)
        #expect(throws: (any Error).self) { try JobDescription.setting("x", in: array) }
    }
}

@MainActor struct DescriptionSavingTests {
    @Test func savesWhenThePropertyListDraftMatchesTheFile() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "job.plist")
        try PropertyListSerialization.data(fromPropertyList: ["Label": "dev.example.job"], format: .xml, options: 0).write(to: url)
        let job = Job(url: url, source: .userAgents)

        let store = LaunchdStore()
        // Editing the Property List tab and undoing it leaves a draft equal to the file.
        store.drafts[job.id] = LaunchdStore.text(of: url)
        #expect(!store.hasUnsavedChanges(job))

        await store.setDescription("Says hello", for: job)
        #expect(Job(url: url, source: .userAgents).jobDescription == "Says hello")
        #expect(store.drafts[job.id] == nil)
        #expect(store.error == nil)
    }

    @Test func skipsWhileThePropertyListHasUnsavedChanges() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "job.plist")
        try PropertyListSerialization.data(fromPropertyList: ["Label": "dev.example.job"], format: .xml, options: 0).write(to: url)
        let job = Job(url: url, source: .userAgents)
        let before = try Data(contentsOf: url)

        let store = LaunchdStore()
        store.drafts[job.id] = "<plist><dict><key>Label</key><string>changed</string></dict></plist>"
        #expect(store.hasUnsavedChanges(job))

        await store.setDescription("Says hello", for: job)
        #expect(try Data(contentsOf: url) == before)
        #expect(store.drafts[job.id] != nil)
    }
}

struct DescriptionEditTests {
    @Test func leavingWithoutTypingSavesNothing() {
        // The card can disappear before the user types anything; that must not erase the key.
        var edit = DescriptionEdit("Backs up notes")
        #expect(edit.text == "Backs up notes")
        #expect(edit.takeChange() == nil)
    }

    @Test func aChangeIsSavedOnce() {
        var edit = DescriptionEdit(nil)
        edit.text = "  Says hello "
        #expect(edit.takeChange() == "  Says hello ")
        // Return, then losing focus, then disappearing all ask to save the same text.
        #expect(edit.takeChange() == nil)
        edit.text = "Says hello"
        #expect(edit.takeChange() == nil)
        edit.text = ""
        #expect(edit.takeChange() == "")
    }

    @Test func syncsWithTheFile() {
        var edit = DescriptionEdit("Old")
        edit.sync("New")
        #expect(edit.text == "New")
        #expect(edit.takeChange() == nil)
    }
}
