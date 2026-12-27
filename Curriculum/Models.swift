import Foundation

// The Swift mirror of what the site serves. `Catalog` is /assets/catalog.json
// (built by scripts/build_catalog.py); the rest are the account API's shapes
// (account/src/index.mjs). Decoding is lenient on purpose: a field the site adds
// or drops must not blank the app.

struct Catalog {
    var courses: [Course]

    func course(_ id: String) -> Course? { courses.first { $0.id == id } }

    /// Semesters in order, each with its courses in the catalog's thread order.
    var bySemester: [(semester: Int, courses: [Course])] {
        Dictionary(grouping: courses, by: \.semester)
            .sorted { $0.key < $1.key }
            .map { ($0.key, $0.value.sorted(by: Course.catalogOrder)) }
    }

    /// One day of a course that publishes on a known date.
    struct Publishing: Hashable {
        let course: Course
        let n: Int
        let title: String
        let publishes: String
        /// The day itself, once it is out.
        let released: Course.Day?
    }

    /// The days that publish in the week (Monday to Sunday) holding `date`.
    func publishing(inWeekOf date: Date) -> [Publishing] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles") ?? .current
        cal.firstWeekday = 2
        guard let week = cal.dateInterval(of: .weekOfYear, for: date) else { return [] }
        var found: [Publishing] = []
        for course in courses {
            for day in course.planned {
                // The interval's end is next Monday's midnight, which is not this week.
                guard let iso = day.publishes, let at = PublishDate.date(iso),
                      at >= week.start, at < week.end else { continue }
                found.append(Publishing(course: course, n: day.n, title: day.title, publishes: iso,
                                        released: course.released(day.n)))
            }
        }
        return found.sorted { $0.publishes == $1.publishes ? Course.catalogOrder($0.course, $1.course) : $0.publishes < $1.publishes }
    }

    /// Courses with at least one released day.
    var open: [Course] { courses.filter { !$0.days.isEmpty }.sorted(by: Course.catalogOrder) }
}

extension Catalog: Decodable {
    private enum Keys: String, CodingKey { case courses }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: Keys.self)
        let raw = try box.decode([String: Course.Body].self, forKey: .courses)
        courses = raw.map { Course(id: $0.key, body: $0.value) }.sorted(by: Course.catalogOrder)
    }
}

struct Course: Identifiable, Hashable {
    /// The directory name and the id the API uses, e.g. "HUM-101".
    let id: String
    /// The printed code, e.g. "HUM 101".
    let code: String
    let name: String
    let units: Int
    let thread: String
    let semester: Int
    let plannedDays: Int
    /// Released days only: the release gate has already been applied.
    let days: [Day]
    /// The whole planned arc, released or not.
    let planned: [PlannedDay]

    struct Day: Hashable, Decodable {
        let n: Int
        let path: String
        let title: String
    }

    struct PlannedDay: Hashable, Decodable {
        let n: Int
        let title: String
        let question: String?
        let publishes: String?
    }

    struct Body: Decodable {
        var code: String?
        var name: String?
        var units: Int?
        var thread: String?
        var semester: Int?
        var plannedDays: Int?
        var days: [Day]?
        var planned: [PlannedDay]?
    }

    init(id: String, body: Body) {
        self.id = id
        code = body.code ?? id.replacingOccurrences(of: "-", with: " ")
        name = body.name ?? id
        units = body.units ?? 0
        thread = body.thread ?? ""
        semester = body.semester ?? 0
        plannedDays = max(body.plannedDays ?? 15, 1)
        days = (body.days ?? []).sorted { $0.n < $1.n }
        planned = (body.planned ?? []).sorted { $0.n < $1.n }
    }

    var year: Int { (max(semester, 1) + 1) / 2 }

    var threadName: String { Course.threadNames[thread] ?? thread.capitalized }

    /// The first released day with no saved work, if any.
    func nextDay(done: Set<Int>) -> Day? { days.first { !done.contains($0.n) } }

    func released(_ n: Int) -> Day? { days.first { $0.n == n } }

    /// Thread names and their order, from knowledge/catalog.yaml.
    static let threadOrder = [
        "canon", "math-science", "computation", "rhetoric",
        "signal", "workshop", "field-capstone", "depth",
    ]
    static let threadNames = [
        "canon": "The Canon",
        "math-science": "Mathematics & Science",
        "computation": "Computation & Intelligent Systems",
        "rhetoric": "Rhetoric & Epistemics",
        "signal": "Culture & Signal",
        "workshop": "The Workshop",
        "field-capstone": "Field Term & Capstone",
        "depth": "The Depths",
    ]

    static func catalogOrder(_ a: Course, _ b: Course) -> Bool {
        if a.semester != b.semester { return a.semester < b.semester }
        let ta = threadOrder.firstIndex(of: a.thread) ?? threadOrder.count
        let tb = threadOrder.firstIndex(of: b.thread) ?? threadOrder.count
        if ta != tb { return ta < tb }
        return a.id < b.id
    }
}

struct Profile: Codable, Equatable {
    let email: String
    let role: String
    var tester: Bool?
    /// What the learner chose to be called. Empty until they say.
    var name: String? = nil
    /// The address of their profile: learn.sandiegotech.org/<handle>.
    var handle: String? = nil
    /// Whether that address shows their progress to anyone with the link.
    var isPublic: Bool? = nil
    /// When the account was made, as the server's ISO timestamp.
    var since: String? = nil

    private enum CodingKeys: String, CodingKey {
        case email, role, tester, name, handle, since
        case isPublic = "public"
    }

    var displayName: String? {
        let trimmed = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// "learn.sandiegotech.org/brandon-nelson", as shown and as shared.
    var address: String? { handle.map { Site.host + "/" + $0 } }
    var addressURL: URL? { handle.flatMap { URL(string: "https://" + Site.host + "/" + $0) } }

    /// "December 2026"
    var sinceLabel: String? {
        guard let since else { return nil }
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = parser.date(from: since) ?? ISO8601DateFormatter().date(from: since) else { return nil }
        let printer = DateFormatter()
        printer.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        return printer.string(from: date)
    }

    /// An address made from a name: "Brandon Nelson" → "brandon-nelson".
    static func suggestedHandle(from name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .init(identifier: "en_US"))
            .lowercased()
        let dashed = folded.map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        let collapsed = String(dashed).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        return String(collapsed.prefix(30)).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    /// The same rule the server applies, so a bad address is caught while typing.
    static func isValidHandle(_ handle: String) -> Bool {
        handle.range(of: #"^[a-z0-9][a-z0-9-]{1,28}[a-z0-9]$"#, options: .regularExpression) != nil
            && !handle.contains("--")
    }

    var roleLabel: String {
        switch role {
        case "subscriber": return "Subscriber"
        case "visitor": return "Visitor"
        case "student": return "Student"
        case "fellow": return "Fellow"
        case "professor": return "Professor"
        default: return "Member"
        }
    }
}

/// One row of GET /progress: a lesson the learner has saved work in.
struct LessonStamp: Decodable, Equatable {
    let lesson: String
    let updatedAt: String?
}

/// Which days are done in which course. A day counts as done once it holds
/// saved work, the same rule the site's course strip uses.
struct WorkProgress: Equatable {
    private(set) var done: [String: Set<Int>] = [:]
    private(set) var latest: [String: String] = [:]
    /// The calendar days (local, "yyyy-MM-dd") on which a lesson was last worked on.
    private(set) var workedOn: Set<String> = []

    init(lessons: [LessonStamp] = [], calendar: Calendar = .current) {
        for row in lessons {
            guard let (course, day) = WorkProgress.parse(row.lesson) else { continue }
            done[course, default: []].insert(day)
            let stamp = row.updatedAt ?? ""
            if stamp >= (latest[course] ?? "") { latest[course] = stamp }
            if let date = WorkProgress.date(stamp) { workedOn.insert(WorkProgress.key(date, calendar)) }
        }
    }

    func worked(on date: Date, calendar: Calendar = .current) -> Bool {
        workedOn.contains(WorkProgress.key(date, calendar))
    }

    /// Monday to Sunday of the week holding `date`, each with whether it was worked.
    func week(of date: Date = Date(), calendar: Calendar = .current) -> [(day: Date, worked: Bool)] {
        var cal = calendar
        cal.firstWeekday = 2
        guard let start = cal.dateInterval(of: .weekOfYear, for: date)?.start else { return [] }
        return (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: start) }
            .map { ($0, worked(on: $0, calendar: calendar)) }
    }

    /// Courses in which every planned day holds work.
    func finished(in catalog: Catalog?) -> Int {
        guard let catalog else { return 0 }
        return catalog.courses.filter { days(in: $0.id).count >= $0.plannedDays }.count
    }

    static func date(_ iso: String) -> Date? {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return parser.date(from: iso) ?? ISO8601DateFormatter().date(from: iso)
    }

    static func key(_ date: Date, _ calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    func days(in course: String) -> Set<Int> { done[course] ?? [] }

    /// Days with saved work, across every course.
    var totalDays: Int { done.values.reduce(0) { $0 + $1.count } }

    /// Courses with saved work, most recently touched first.
    var recentCourses: [String] {
        latest.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
    }

    private static let lessonPattern = try! NSRegularExpression(
        pattern: #"/courses/([A-Z]+-\d+)/day-(\d{2})(?:\.html)?$"#
    )

    /// "/courses/HUM-101/day-01" → ("HUM-101", 1)
    static func parse(_ lesson: String) -> (course: String, day: Int)? {
        let range = NSRange(lesson.startIndex..., in: lesson)
        guard let match = lessonPattern.firstMatch(in: lesson, range: range),
              let courseRange = Range(match.range(at: 1), in: lesson),
              let dayRange = Range(match.range(at: 2), in: lesson),
              let day = Int(lesson[dayRange])
        else { return nil }
        return (String(lesson[courseRange]), day)
    }
}

/// How far through the degree a learner is, by days of finished work. The
/// Card takes the level's colour, so a glance says how far someone has come.
/// The same steps are in the site's assets/js/profile.js; change both together.
struct Level: Equatable {
    let number: Int
    let name: String
    /// Days of work at which this level begins.
    let from: Int
    /// The Card's two colours, as hex.
    let dark: UInt32
    let light: UInt32

    /// Four years: 44 courses, 660 days.
    static let degreeDays = 660

    static let all = [
        Level(number: 1, name: "Begun", from: 0, dark: 0x101C2C, light: 0x1A3552),
        Level(number: 2, name: "One Course", from: 15, dark: 0x173B57, light: 0x2B6490),
        Level(number: 3, name: "One Semester", from: 75, dark: 0x153B2C, light: 0x2A6A4F),
        Level(number: 4, name: "Year One", from: 165, dark: 0x4A1A26, light: 0x7C3040),
        Level(number: 5, name: "The Foundation", from: 330, dark: 0x33244D, light: 0x5A4283),
        Level(number: 6, name: "Year Three", from: 495, dark: 0x4F3512, light: 0x86602A),
        Level(number: 7, name: "The Degree", from: degreeDays, dark: 0x8A6A1F, light: 0xC9A548),
    ]

    static func at(days: Int) -> Level { all.last { days >= $0.from } ?? all[0] }

    var next: Level? { Level.all.first { $0.number == number + 1 } }
    var isComplete: Bool { next == nil }

    /// How far from this level's start to the next one's, 0 to 1.
    func fraction(days: Int) -> Double {
        guard let next else { return 1 }
        return min(1, max(0, Double(days - from) / Double(next.from - from)))
    }
}

enum PublishDate {
    private static let parser: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "America/Los_Angeles")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    private static let printer: DateFormatter = {
        let f = DateFormatter()
        f.timeZone = TimeZone(identifier: "America/Los_Angeles")
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f
    }()

    static func date(_ iso: String?) -> Date? { iso.flatMap(parser.date(from:)) }

    /// "2027-01-11" → "Jan 11"
    static func label(_ iso: String?) -> String? {
        guard let iso, let date = parser.date(from: iso) else { return nil }
        return printer.string(from: date)
    }
}
