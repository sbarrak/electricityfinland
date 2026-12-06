import Foundation
import UserNotifications
#if os(iOS)
import BackgroundTasks
#endif

/// Local notifications for price alarms and the daily summary.
/// Alarms for already published prices are scheduled with the system, so they fire even when the app is closed.
/// New prices (published 14:15 Finnish time) are picked up when the app opens, while it runs, and on iOS by a
/// background refresh that iOS runs when it chooses (not at an exact time).
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = Notifier()
    static let refreshID = "fi.electricityfinland.refresh"
    private let center = UNUserNotificationCenter.current()

    func setup() { center.delegate = self }

    nonisolated func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]   // show alarms also while the app is open
    }

    func requestPermission() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    /// Replace all pending alarms with the ones that fit the current prices.
    func reschedule(store: PriceStore) async {
        let a = store.alarms
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("alarm-") }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard a.notificationsOn else { return }
        let published = store.points.filter { !$0.isForecast }
        let values = published.map { ($0.date, store.alarmValue($0)) }
        let periods = Alarms.periods(values, step: store.stepSeconds,
                                     high: a.highOn ? store.settings.highLimit : nil,
                                     low: a.lowOn ? store.settings.lowLimit : nil)
        let now = Date()
        var count = 0
        for p in periods where p.end > now && count < 40 {   // iOS keeps at most 64 pending notifications
            let fire = max(p.start.addingTimeInterval(-Double(a.leadMinutes) * 60), now.addingTimeInterval(5))
            let limit = p.kind == .high ? store.settings.highLimit : store.settings.lowLimit
            let c = UNMutableNotificationContent()
            c.title = Alarms.title(p, limit: limit); c.body = Alarms.body(p, limit: limit); c.sound = .default
            let trig = UNTimeIntervalNotificationTrigger(timeInterval: fire.timeIntervalSinceNow, repeats: false)
            try? await center.add(UNNotificationRequest(identifier: "alarm-\(p.kind.rawValue)-\(Int(p.start.timeIntervalSince1970))", content: c, trigger: trig))
            count += 1
        }
    }

    /// Once per day, when tomorrow's prices are published and the send time has passed.
    func sendSummaryIfDue(store: PriceStore) async {
        let a = store.alarms
        guard a.notificationsOn, a.summaryOn else { return }
        let cal = Finland.calendar, now = Date()
        let minutes = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        let tomorrow = store.day(1).filter { !$0.isForecast }
        guard minutes >= a.summaryMinutes, let first = tomorrow.first?.date, let last = tomorrow.last?.date else { return }
        let start = cal.startOfDay(for: first), end = cal.date(byAdding: .day, value: 1, to: start)!
        guard Alarms.coversDay(first: first, last: last, start: start, end: end) else { return }   // wait until all of tomorrow is stored
        let key = ISO8601DateFormatter().string(from: start)
        guard UserDefaults.standard.string(forKey: "summarySent") != key else { return }
        guard let text = Alarms.dayMessage(tomorrow.map { ($0.date, store.alarmValue($0)) }, basis: store.alarmBasisText) else { return }
        let c = UNMutableNotificationContent()
        c.title = "Tomorrow's prices \(dayTime(start).dropLast(6)) 00:00–23:59"; c.body = text; c.sound = .default
        try? await center.add(UNNotificationRequest(identifier: "summary-\(key)", content: c,
                                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)))
        UserDefaults.standard.set(key, forKey: "summarySent")
    }

    /// Next 14:25 Finnish time (or later today/tomorrow), for the iOS background refresh.
    func scheduleBackgroundRefresh(summaryMinutes: Int) {
        #if os(iOS)
        let cal = Finland.calendar, now = Date()
        var next = cal.date(bySettingHour: summaryMinutes / 60, minute: summaryMinutes % 60, second: 0, of: now)!
        if next <= now { next = cal.date(byAdding: .day, value: 1, to: next)! }
        let req = BGAppRefreshTaskRequest(identifier: Self.refreshID)
        req.earliestBeginDate = next
        try? BGTaskScheduler.shared.submit(req)
        #endif
    }
}
