import Foundation
import SwiftUI

enum AppTab: Hashable { case today, courses, portfolio, card }

enum Route: Hashable {
    case course(String)
    case web(path: String, title: String)

    static func lesson(_ day: Course.Day) -> Route {
        .web(path: day.path + ".html", title: "Day \(day.n)")
    }
}

/// Everything the screens share: the catalog, the session, and what the
/// signed-in learner has added and done. The server holds all of it; this only
/// keeps a copy for the screen.
@MainActor
final class AppModel: ObservableObject {
    @Published var catalog: Catalog?
    @Published var catalogFailed = false
    @Published private(set) var profile: Profile?
    @Published private(set) var enrolled: [String] = []
    @Published private(set) var progress = WorkProgress()
    @Published var showSignIn = false
    /// Whether the sign-in sheet was opened to make a new account. The steps
    /// are the same either way; only the words differ.
    @Published var signingUp = false
    @Published var tab: AppTab = .today
    /// Bumped on sign-in and sign-out so open web pages are rebuilt with the
    /// new session.
    @Published private(set) var webEpoch = 0

    private(set) var token: String?
    private let defaults = UserDefaults.standard
    private let profileKey = "profile.v1"

    var isSignedIn: Bool { profile != nil && token != nil }
    private var api: API { API(token: token) }

    init() {
        token = Keychain.token
        if token != nil, let data = defaults.data(forKey: profileKey) {
            profile = try? JSONDecoder().decode(Profile.self, from: data)
        }
        if let data = try? Data(contentsOf: AppModel.catalogCache) {
            catalog = try? JSONDecoder().decode(Catalog.self, from: data)
        }
        #if DEBUG
        applyDebugHooks()
        #endif
    }

    func start() async {
        async let catalog: Void = loadCatalog()
        async let account: Void = refreshAccount()
        _ = await (catalog, account)
        syncReminder()
    }

    // ── Catalog ──────────────────────────────────────────────────────────────

    private static var catalogCache: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("catalog.json")
    }

    func loadCatalog() async {
        do {
            let data = try await API.catalogData()
            catalog = try JSONDecoder().decode(Catalog.self, from: data)
            catalogFailed = false
            try? data.write(to: AppModel.catalogCache, options: .atomic)
        } catch {
            // Keep showing the last copy if there is one.
            catalogFailed = catalog == nil
        }
    }

    // ── Session ──────────────────────────────────────────────────────────────

    func requestCode(email: String) async throws {
        try await API().requestCode(email: email)
    }

    func verify(email: String, code: String) async throws {
        let result = try await API().verify(email: email, code: code)
        token = result.token
        Keychain.token = result.token
        setProfile(result.profile)
        await WebSession.signIn(token: result.token)
        webEpoch += 1
        await refreshAccount()
    }

    func beginSignIn(signUp: Bool = false) {
        signingUp = signUp
        showSignIn = true
    }

    /// Save the learner's name, address, or whether the address is public.
    func updateProfile(name: String? = nil, handle: String? = nil, isPublic: Bool? = nil) async throws {
        #if DEBUG
        if debugStub {
            var p = profile
            if let name { p?.name = name }
            if let handle { p?.handle = handle }
            if let isPublic { p?.isPublic = isPublic }
            setProfile(p)
            return
        }
        #endif
        setProfile(try await api.updateProfile(name: name, handle: handle, isPublic: isPublic))
    }

    func walletPass() async throws -> Data { try await api.walletPass() }

    func signOut() async {
        token = nil
        Keychain.token = nil
        setProfile(nil)
        enrolled = []
        progress = WorkProgress()
        // Answers a signed-out browser keeps on the device would otherwise be
        // picked up by whoever signs in next.
        await WebSession.signOut()
        webEpoch += 1
        syncReminder()
    }

    private func setProfile(_ value: Profile?) {
        profile = value
        if let value, let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: profileKey)
        } else {
            defaults.removeObject(forKey: profileKey)
        }
    }

    /// Re-read the profile, progress and courses. Only a definite 401 signs the
    /// learner out; a network blip or a cold start must not.
    func refreshAccount() async {
        guard token != nil else { return }
        #if DEBUG
        if debugStub { return }
        #endif
        do {
            setProfile(try await api.me())
        } catch let error as APIError where error.isUnauthorized {
            await signOut()
            return
        } catch {}
        async let lessons = try? await api.progress()
        async let courses = try? await api.enrollments()
        let (l, c) = await (lessons, courses)
        if let l { progress = WorkProgress(lessons: l) }
        if let c { enrolled = c }
    }

    func refreshProgress() async {
        guard token != nil else { return }
        #if DEBUG
        if debugStub { return }
        #endif
        if let lessons = try? await api.progress() { progress = WorkProgress(lessons: lessons) }
        syncReminder()
    }

    // ── Courses ──────────────────────────────────────────────────────────────

    func isEnrolled(_ course: String) -> Bool { enrolled.contains(course) }

    /// Add or remove a course. The screen changes at once and is put back if
    /// the server refuses.
    func toggleEnrollment(_ course: String) async {
        guard isSignedIn else { beginSignIn(signUp: true); return }
        let before = enrolled
        let adding = !before.contains(course)
        enrolled = adding ? before + [course] : before.filter { $0 != course }
        do {
            if adding { try await api.enroll(course) } else { try await api.unenroll(course) }
        } catch {
            enrolled = before
        }
    }

    /// The learner's courses: the ones they added, then any other they have
    /// written in, most recent first.
    var myCourses: [Course] {
        guard let catalog else { return [] }
        var ids = enrolled
        for id in progress.recentCourses where !ids.contains(id) { ids.append(id) }
        return ids.compactMap(catalog.course)
    }

    /// The one thing to do today: the next unfinished day in the course most
    /// recently worked on, with the question it ends on.
    struct TodayPick: Equatable {
        let course: Course
        let day: Course.Day
        let question: String?
        let begun: Bool
    }

    var todayPick: TodayPick? {
        for course in myCourses {
            let done = progress.days(in: course.id)
            guard let day = course.nextDay(done: done) else { continue }
            let question = course.planned.first { $0.n == day.n }?.question
            return TodayPick(course: course, day: day, question: question, begun: !done.isEmpty)
        }
        return nil
    }

    var level: Level { Level.at(days: progress.totalDays) }

    /// Keep the daily question in step with where the learner now is.
    func syncReminder() {
        let pick = isSignedIn ? todayPick : nil
        let workedToday = progress.worked(on: Date())
        Task { await Reminders.reschedule(pick: pick, workedToday: workedToday) }
    }

    // ── Debug hooks (screenshots in CI; never in a release build) ────────────

    #if DEBUG
    private var debugStub = false
    private(set) var debugRoute: Route?
    private(set) var debugTitle: String?

    private func applyDebugHooks() {
        let env = ProcessInfo.processInfo.environment
        switch env["CURRICULUM_DEBUG_TAB"] {
        case "courses": tab = .courses
        case "portfolio": tab = .portfolio
        case "card": tab = .card
        default: break
        }
        if let id = env["CURRICULUM_DEBUG_COURSE"] { debugRoute = .course(id) }
        if let path = env["CURRICULUM_DEBUG_OPEN"] { debugRoute = .web(path: path, title: "") }
        if let mode = env["CURRICULUM_DEBUG_SIGNIN"] { beginSignIn(signUp: mode == "signup") }
        if env["CURRICULUM_DEBUG_STUB"] != nil {
            // A made-up learner, so the signed-in screens can be seen without a code.
            debugStub = true
            token = "stub"
            profile = Profile(email: "learner@example.com", role: "visitor", tester: false,
                              name: env["CURRICULUM_DEBUG_STUB"] == "new" ? nil : "Ana Reyes",
                              handle: env["CURRICULUM_DEBUG_STUB"] == "new" ? nil : "ana-reyes",
                              isPublic: env["CURRICULUM_DEBUG_STUB"] != "new",
                              since: "2026-12-01T18:00:00.000Z")
            enrolled = ["HUM-101", "CS-110", "MATH-110"]
            // CURRICULUM_DEBUG_DAYS=<n> fills in n days of work, to see a level.
            let count = Int(env["CURRICULUM_DEBUG_DAYS"] ?? "") ?? 1
            let courses = ["HUM-101", "CS-110", "MATH-110", "PHYS-110", "RHET-110", "SIG-101", "WKSP-101"]
            let stamps = ["2026-12-21T18:00:00Z", "2026-12-22T18:00:00Z", "2026-12-24T18:00:00Z"]
            progress = WorkProgress(lessons: (0..<count).map { i in
                let course = i < 15 * courses.count ? courses[i / 15] : "X-\(100 + i / 15)"
                return LessonStamp(lesson: String(format: "/courses/%@/day-%02d", course, i % 15 + 1),
                                   updatedAt: stamps[i % stamps.count])
            })
        }
    }
    #endif
}
