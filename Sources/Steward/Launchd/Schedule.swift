import Foundation

/// One entry of `StartCalendarInterval`. A missing field is a wildcard, as in cron.
struct CalendarInterval: Hashable, Sendable {
    var minute: Int?
    var hour: Int?
    var day: Int?
    /// launchd's weekday: 0 and 7 are Sunday.
    var weekday: Int?
    var month: Int?

    init(minute: Int? = nil, hour: Int? = nil, day: Int? = nil, weekday: Int? = nil, month: Int? = nil) {
        self.minute = minute
        self.hour = hour
        self.day = day
        self.weekday = weekday
        self.month = month
    }

    init(_ dict: [String: Any]) {
        func int(_ key: String) -> Int? { (dict[key] as? NSNumber)?.intValue }
        self.init(minute: int("Minute"), hour: int("Hour"), day: int("Day"), weekday: int("Weekday"), month: int("Month"))
    }

    /// The next time this interval fires after `date`.
    func nextFire(after date: Date, calendar: Calendar = .current) -> Date? {
        var components = DateComponents()
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        // Calendar counts weekdays from 1 (Sunday).
        components.weekday = weekday.map { $0 % 7 + 1 }
        components.second = 0
        if minute == nil, hour != nil {
            // A fixed hour with no minute fires every minute of that hour.
            let current = calendar.dateComponents([.month, .day, .hour, .weekday], from: date)
            let matchesNow = current.hour == hour
                && (month == nil || current.month == month)
                && (day == nil || current.day == day)
                && (components.weekday == nil || current.weekday == components.weekday)
            if matchesNow {
                let next = calendar.nextDate(after: date, matching: DateComponents(second: 0), matchingPolicy: .nextTime)
                if let next, calendar.component(.hour, from: next) == hour { return next }
            }
            components.minute = 0
        }
        return calendar.nextDate(after: date, matching: components, matchingPolicy: .nextTime)
    }

    var summary: String {
        let hasDay = day != nil || weekday != nil || month != nil
        if !hasDay {
            switch (hour, minute) {
            case let (hour?, minute?): return String(localized: "Every day at \(Self.time(hour: hour, minute: minute))")
            case let (nil, minute?): return String(localized: "Every hour at minute \(minute)")
            case let (hour?, nil): return String(localized: "Every minute during hour \(hour)")
            case (nil, nil): return String(localized: "Every minute")
            }
        }
        let days: String
        if let weekday {
            let name = Calendar.current.weekdaySymbols[weekday % 7]
            days = String(localized: "Weekly on \(name)")
        } else if let month, let day {
            days = String(localized: "Every year on \(Self.monthDay(month: month, day: day))")
        } else if let month {
            days = String(localized: "Every day in \(Calendar.current.monthSymbols[(month - 1) % 12])")
        } else {
            days = String(localized: "Day \(day ?? 1) of every month")
        }
        let time: String = switch (hour, minute) {
        case let (hour?, minute?): String(localized: "at \(Self.time(hour: hour, minute: minute))")
        case let (nil, minute?): String(localized: "every hour at minute \(minute)")
        case let (hour?, nil): String(localized: "every minute during hour \(hour)")
        case (nil, nil): String(localized: "every minute")
        }
        return String(localized: "\(days) \(time)", comment: "A schedule: the days, then the time of day")
    }

    private static func time(hour: Int, minute: Int) -> String {
        let date = Calendar.current.date(from: DateComponents(year: 2001, month: 1, day: 1, hour: hour, minute: minute)) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }

    private static func monthDay(month: Int, day: Int) -> String {
        let date = Calendar.current.date(from: DateComponents(year: 2001, month: month, day: day)) ?? .now
        return date.formatted(.dateTime.month(.wide).day())
    }
}

/// What makes launchd start a job.
struct Schedule: Hashable, Sendable {
    var calendar: [CalendarInterval] = []
    var interval: Int?
    var runAtLoad = false
    var keepAlive = false
    var watchPaths: [String] = []
    var queueDirectories: [String] = []
    var startOnMount = false

    init() {}

    init(plist: [String: Any]) {
        if let one = plist["StartCalendarInterval"] as? [String: Any] {
            calendar = [CalendarInterval(one)]
        } else if let many = plist["StartCalendarInterval"] as? [[String: Any]] {
            calendar = many.map(CalendarInterval.init)
        }
        interval = (plist["StartInterval"] as? NSNumber)?.intValue
        runAtLoad = plist["RunAtLoad"] as? Bool ?? false
        // A dictionary means "keep alive while these conditions hold".
        keepAlive = (plist["KeepAlive"] as? Bool) ?? (plist["KeepAlive"] is [String: Any])
        watchPaths = plist["WatchPaths"] as? [String] ?? []
        queueDirectories = plist["QueueDirectories"] as? [String] ?? []
        startOnMount = plist["StartOnMount"] as? Bool ?? false
    }

    var isEmpty: Bool {
        calendar.isEmpty && interval == nil && !runAtLoad && !keepAlive && watchPaths.isEmpty && queueDirectories.isEmpty && !startOnMount
    }

    /// The next calendar-based start after `date`. Intervals and other triggers have no
    /// predictable time, since launchd doesn't say when a job last ran.
    func nextRun(after date: Date) -> Date? {
        calendar.compactMap { $0.nextFire(after: date) }.min()
    }

    /// One line per trigger, for people to read.
    var summaries: [String] {
        var lines = calendar.map(\.summary)
        if let interval {
            let every = Duration.seconds(interval).formatted(.units(allowed: [.days, .hours, .minutes, .seconds], width: .wide))
            lines.append(String(localized: "Every \(every)"))
        }
        if runAtLoad { lines.append(String(localized: "When loaded (at login or boot)")) }
        if keepAlive { lines.append(String(localized: "Kept running: restarted when it exits")) }
        for path in watchPaths { lines.append(String(localized: "When \(path) changes")) }
        for path in queueDirectories { lines.append(String(localized: "When files arrive in \(path)")) }
        if startOnMount { lines.append(String(localized: "When a volume is mounted")) }
        return lines
    }
}
