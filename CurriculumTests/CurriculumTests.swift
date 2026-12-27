import XCTest
@testable import Curriculum

final class CatalogTests: XCTestCase {
    private func siteCatalog() throws -> Catalog {
        let url = try XCTUnwrap(Bundle(for: CatalogTests.self).url(forResource: "catalog", withExtension: "json"))
        return try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: url))
    }

    /// The catalog the site serves today decodes, whole.
    func testSiteCatalogDecodes() throws {
        let catalog = try siteCatalog()
        XCTAssertGreaterThan(catalog.courses.count, 40)

        let hum = try XCTUnwrap(catalog.course("HUM-101"))
        XCTAssertEqual(hum.code, "HUM 101")
        XCTAssertEqual(hum.name, "The Ancient World")
        XCTAssertEqual(hum.semester, 1)
        XCTAssertEqual(hum.year, 1)
        XCTAssertEqual(hum.threadName, "The Canon")
        XCTAssertEqual(hum.days.first?.path, "/courses/HUM-101/day-01")
        XCTAssertEqual(hum.planned.count, hum.plannedDays)
    }

    /// Every released day has a path the progress parser understands, so a
    /// saved answer can always be matched back to its day.
    func testEveryReleasedDayParses() throws {
        for course in try siteCatalog().courses {
            for day in course.days {
                let parsed = try XCTUnwrap(WorkProgress.parse(day.path), day.path)
                XCTAssertEqual(parsed.course, course.id)
                XCTAssertEqual(parsed.day, day.n)
            }
        }
    }

    func testSemestersAreInOrder() throws {
        let semesters = try siteCatalog().bySemester.map(\.semester)
        XCTAssertEqual(semesters, semesters.sorted())
        XCTAssertEqual(semesters.first, 1)
    }

    /// A field the site drops or adds must not blank the app.
    func testLenientDecoding() throws {
        let json = #"{"courses":{"NEW-999":{"name":"A New Course","extra":{"x":1}}}}"#
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(json.utf8))
        let course = try XCTUnwrap(catalog.course("NEW-999"))
        XCTAssertEqual(course.code, "NEW 999")
        XCTAssertEqual(course.plannedDays, 15)
        XCTAssertTrue(course.days.isEmpty)
    }

    func testNextDaySkipsDoneDays() {
        let body = Course.Body(days: [
            .init(n: 1, path: "/courses/X-100/day-01", title: "One"),
            .init(n: 2, path: "/courses/X-100/day-02", title: "Two"),
        ])
        let course = Course(id: "X-100", body: body)
        XCTAssertEqual(course.nextDay(done: [])?.n, 1)
        XCTAssertEqual(course.nextDay(done: [1])?.n, 2)
        XCTAssertNil(course.nextDay(done: [1, 2]))
    }
}

final class ProgressTests: XCTestCase {
    func testParse() {
        XCTAssertEqual(WorkProgress.parse("/courses/HUM-101/day-01")?.course, "HUM-101")
        XCTAssertEqual(WorkProgress.parse("/courses/HUM-101/day-01")?.day, 1)
        XCTAssertEqual(WorkProgress.parse("/courses/CS-110/day-12.html")?.day, 12)
        XCTAssertNil(WorkProgress.parse("/begin"))
        XCTAssertNil(WorkProgress.parse("/courses/HUM-101"))
        XCTAssertNil(WorkProgress.parse("/courses/HUM-101/day-1"))
    }

    func testDoneDaysAndRecency() {
        let progress = WorkProgress(lessons: [
            LessonStamp(lesson: "/courses/HUM-101/day-01", updatedAt: "2026-12-01T10:00:00Z"),
            LessonStamp(lesson: "/courses/HUM-101/day-02", updatedAt: "2026-12-03T10:00:00Z"),
            LessonStamp(lesson: "/courses/CS-110/day-01", updatedAt: "2026-12-20T10:00:00Z"),
            LessonStamp(lesson: "/begin", updatedAt: "2026-12-22T10:00:00Z"),
        ])
        XCTAssertEqual(progress.days(in: "HUM-101"), [1, 2])
        XCTAssertEqual(progress.days(in: "CS-110"), [1])
        XCTAssertEqual(progress.days(in: "MATH-110"), [])
        XCTAssertEqual(progress.recentCourses, ["CS-110", "HUM-101"])
    }

    func testPublishDate() {
        XCTAssertNotNil(PublishDate.label("2027-01-11"))
        XCTAssertNil(PublishDate.label(nil))
        XCTAssertNil(PublishDate.label("soon"))
    }
}

final class WebSessionTests: XCTestCase {
    /// header.payload.signature, with exp = 2000000000.
    private let token = "eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJhQGIuY28iLCJleHAiOjIwMDAwMDAwMDB9.c2ln"

    func testCookieMatchesTheSites() throws {
        let cookie = try XCTUnwrap(WebSession.cookie(token: token))
        XCTAssertEqual(cookie.name, "sdit_session")
        XCTAssertEqual(cookie.value, token)
        XCTAssertEqual(cookie.domain, "learn.sandiegotech.org")
        XCTAssertEqual(cookie.path, "/")
        XCTAssertTrue(cookie.isSecure)
        XCTAssertTrue(cookie.isHTTPOnly)
        // iOS caps a cookie's life at 400 days, so it may lapse before the token.
        let expires = try XCTUnwrap(cookie.expiresDate)
        XCTAssertGreaterThan(expires, Date())
        XCTAssertLessThanOrEqual(expires, Date(timeIntervalSince1970: 2_000_000_000))
    }

    func testExpiryReadsTheTokensClaim() {
        XCTAssertEqual(WebSession.expiry(of: token), Date(timeIntervalSince1970: 2_000_000_000))
    }

    func testExpiryOfAMalformedTokenIsNil() {
        XCTAssertNil(WebSession.expiry(of: "not-a-token"))
        XCTAssertNil(WebSession.expiry(of: "a.b.c"))
    }

    func testProfileDecodesWithAndWithoutTheCardsOwnDetails() throws {
        let old = try JSONDecoder().decode(Profile.self, from: Data(#"{"email":"a@b.co","role":"visitor","tester":false}"#.utf8))
        XCTAssertNil(old.displayName)
        XCTAssertNil(old.address)

        let json = #"{"email":"a@b.co","role":"student","tester":false,"name":" Ana Reyes ","handle":"ana-reyes","public":true,"since":"2026-12-01T18:00:00.000Z"}"#
        let full = try JSONDecoder().decode(Profile.self, from: Data(json.utf8))
        XCTAssertEqual(full.displayName, "Ana Reyes")
        XCTAssertEqual(full.address, "learn.sandiegotech.org/ana-reyes")
        XCTAssertEqual(full.isPublic, true)
        XCTAssertNotNil(full.sinceLabel)
        // The cached copy must read back the same.
        XCTAssertEqual(try JSONDecoder().decode(Profile.self, from: JSONEncoder().encode(full)), full)
    }

    func testSuggestedHandle() {
        XCTAssertEqual(Profile.suggestedHandle(from: "Brandon Nelson"), "brandon-nelson")
        XCTAssertEqual(Profile.suggestedHandle(from: "  José  O'Neil-Peña "), "jose-o-neil-pena")
        XCTAssertEqual(Profile.suggestedHandle(from: ""), "")
        XCTAssertTrue(Profile.isValidHandle("brandon-nelson"))
        for bad in ["ab", "Brandon", "a--b", "-abc", "abc-", "a b c"] {
            XCTAssertFalse(Profile.isValidHandle(bad), bad)
        }
    }

    func testTotalDays() {
        let progress = WorkProgress(lessons: [
            LessonStamp(lesson: "/courses/HUM-101/day-01", updatedAt: "2026-12-20T10:00:00Z"),
            LessonStamp(lesson: "/courses/HUM-101/day-02", updatedAt: "2026-12-21T10:00:00Z"),
            LessonStamp(lesson: "/courses/CS-110/day-01.html", updatedAt: "2026-12-21T10:00:00Z"),
            LessonStamp(lesson: "/begin", updatedAt: "2026-12-19T10:00:00Z"),
        ])
        XCTAssertEqual(progress.totalDays, 3)
    }

    func testLevels() {
        XCTAssertEqual(Level.at(days: 0).name, "Begun")
        XCTAssertEqual(Level.at(days: 14).number, 1)
        XCTAssertEqual(Level.at(days: 15).name, "One Course")
        XCTAssertEqual(Level.at(days: 330).name, "The Foundation")
        XCTAssertEqual(Level.at(days: 659).number, 6)
        XCTAssertTrue(Level.at(days: 660).isComplete)
        XCTAssertTrue(Level.at(days: 700).isComplete)
        XCTAssertEqual(Level.at(days: 45).fraction(days: 45), 0.5, accuracy: 0.001)
        XCTAssertEqual(Level.at(days: 660).fraction(days: 660), 1)
        // Each level starts after the one before it.
        XCTAssertEqual(Level.all.map(\.from), Level.all.map(\.from).sorted())
    }

    func testWeekMarksTheDaysWorked() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let progress = WorkProgress(lessons: [
            LessonStamp(lesson: "/courses/HUM-101/day-01", updatedAt: "2026-12-21T18:00:00Z"),      // Monday
            LessonStamp(lesson: "/courses/HUM-101/day-02", updatedAt: "2026-12-24T18:00:00.123Z"),  // Thursday
            LessonStamp(lesson: "/courses/CS-110/day-01", updatedAt: "2026-12-14T18:00:00Z"),       // the week before
        ], calendar: cal)
        let thursday = cal.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 12))!
        let week = progress.week(of: thursday, calendar: cal)
        XCTAssertEqual(week.map(\.worked), [true, false, false, true, false, false, false])
        XCTAssertTrue(progress.worked(on: thursday, calendar: cal))
    }

    func testReminderSkipsADayAlreadyWorked() {
        let cal = Calendar.current
        let morning = cal.date(bySettingHour: 0, minute: 1, second: 0, of: Date())!
        XCTAssertEqual(Reminders.fireDates(from: morning, workedToday: false).count, 7)
        XCTAssertEqual(Reminders.fireDates(from: morning, workedToday: true).count, 6)
    }

    func testPublishingThisWeek() throws {
        let json = #"{"courses":{"HUM-101":{"semester":1,"thread":"canon","days":[{"n":1,"path":"/courses/HUM-101/day-01","title":"One"}],"planned":[{"n":1,"title":"One","publishes":"2027-01-04"},{"n":2,"title":"Two","publishes":"2027-01-05"},{"n":6,"title":"Six","publishes":"2027-01-11"}]}}}"#
        let catalog = try JSONDecoder().decode(Catalog.self, from: Data(json.utf8))
        let wednesday = PublishDate.date("2027-01-06")!
        let week = catalog.publishing(inWeekOf: wednesday)
        XCTAssertEqual(week.map(\.n), [1, 2])
        XCTAssertNotNil(week[0].released)
        XCTAssertNil(week[1].released)
    }

    /// The token must never reach a place page scripts can read.
    func testBootstrapCarriesTheProfileButNeverTheToken() {
        let profile = Profile(email: "a@b.co", role: "visitor", tester: false)
        let script = WebSession.bootstrapScript(profile: profile)
        XCTAssertTrue(script.contains("a@b.co"))
        XCTAssertTrue(script.contains("sdit:cookie-session"))
        XCTAssertFalse(script.contains(token))

        let signedOut = WebSession.bootstrapScript(profile: nil)
        XCTAssertTrue(signedOut.contains("var profile = null;"))
    }

    @MainActor
    func testTitleCleaning() {
        XCTAssertEqual(WebState.clean("The Path — San Diego Institute of Technology"), "The Path")
        XCTAssertEqual(WebState.clean("Day 01 — The Oldest Story Is About You"), "Day 01 — The Oldest Story Is About You")
    }
}
