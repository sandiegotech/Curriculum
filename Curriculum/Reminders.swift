import Foundation
import UserNotifications

/// The daily question: one notification a day, at a time the learner picks,
/// carrying the question their next lesson ends on. Off until they turn it on.
///
/// Quiet by design. Nothing is sent on a day already worked, nothing when the
/// learner is up to date with what has been published, and only a week is
/// queued at a time, so a learner who stops opening the app stops hearing
/// from it.
enum Reminders {
    private static let defaults = UserDefaults.standard
    private static let onKey = "reminder.on"
    private static let hourKey = "reminder.hour"
    private static let minuteKey = "reminder.minute"
    private static let prefix = "daily-question-"
    private static let daysAhead = 7

    static var isOn: Bool {
        get { defaults.bool(forKey: onKey) }
        set { defaults.set(newValue, forKey: onKey) }
    }

    /// The time of day, as hour and minute. Eight in the morning until changed.
    static var time: (hour: Int, minute: Int) {
        get {
            defaults.object(forKey: hourKey) == nil
                ? (8, 0)
                : (defaults.integer(forKey: hourKey), defaults.integer(forKey: minuteKey))
        }
        set {
            defaults.set(newValue.hour, forKey: hourKey)
            defaults.set(newValue.minute, forKey: minuteKey)
        }
    }

    /// Ask iOS for permission. False if the learner said no, now or before.
    static func requestPermission() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        case .denied: return false
        default: return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        }
    }

    /// What one notification says.
    static func content(for pick: AppModel.TodayPick) -> (title: String, body: String) {
        let title = "\(pick.course.code) · Day \(pick.day.n)"
        let question = (pick.question ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (title, question.isEmpty ? pick.day.title : question)
    }

    /// The days to notify on, from today: skips today if it is already worked
    /// or the time has passed.
    static func fireDates(from now: Date, workedToday: Bool, calendar: Calendar = .current) -> [DateComponents] {
        let (hour, minute) = time
        return (0..<daysAhead).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: now) else { return nil }
            var parts = calendar.dateComponents([.year, .month, .day], from: day)
            parts.hour = hour
            parts.minute = minute
            guard let at = calendar.date(from: parts), at > now else { return nil }
            if offset == 0, workedToday { return nil }
            return parts
        }
    }

    /// Clear what is queued and, if the question is on and there is a next
    /// day to read, queue the coming week.
    static func reschedule(pick: AppModel.TodayPick?, workedToday: Bool) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: (0..<daysAhead).map { prefix + String($0) })
        guard isOn, let pick else { return }
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else { return }

        let said = content(for: pick)
        let content = UNMutableNotificationContent()
        content.title = said.title
        content.body = said.body
        content.sound = .default
        for (i, parts) in fireDates(from: Date(), workedToday: workedToday).enumerated() {
            let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: prefix + String(i), content: content, trigger: trigger))
        }
    }
}
