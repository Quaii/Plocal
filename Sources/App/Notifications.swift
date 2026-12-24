import Observation
import SwiftData
import UserNotifications

/// Reminders for open tasks, and a message when a note is ready. All of them are made on this iPhone.
@MainActor @Observable
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
    enum Target: Equatable { case tasks, note(String) }

    /// What a tapped notification wants to open. Home opens it and sets this back.
    var target: Target?
    private(set) var status = UNAuthorizationStatus.notDetermined
    var remindsTasks = UserDefaults.standard.object(forKey: "remindsTasks") as? Bool ?? true { didSet { UserDefaults.standard.set(remindsTasks, forKey: "remindsTasks") } }
    var announcesNotes = UserDefaults.standard.object(forKey: "announcesNotes") as? Bool ?? true { didSet { UserDefaults.standard.set(announcesNotes, forKey: "announcesNotes") } }
    var hour = UserDefaults.standard.object(forKey: "reminderHour") as? Int ?? 9 { didSet { UserDefaults.standard.set(hour, forKey: "reminderHour") } }
    var isAllowed: Bool { [.authorized, .provisional, .ephemeral].contains(status) }

    @ObservationIgnored private let center = UNUserNotificationCenter.current()

    func start() async { center.delegate = self; await readStatus() }
    func readStatus() async { status = await center.notificationSettings().authorizationStatus }

    func ask() async {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        await readStatus()
    }

    // MARK: Tasks

    struct Reminder: Equatable { let date: Date, titles: [String] }

    /// An open task is brought up one, three and seven days after it was added. Tasks that fall on the same day share one reminder.
    nonisolated static func plan(_ tasks: [(title: String, added: Date)], now: Date, hour: Int, calendar: Calendar = .current) -> [Reminder] {
        var days: [Date: [String]] = [:]
        for task in tasks {
            for wait in [1, 3, 7] {
                guard let day = calendar.date(byAdding: .day, value: wait, to: calendar.startOfDay(for: task.added)),
                      let date = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day), date > now else { continue }
                days[date, default: []].append(task.title)
            }
        }
        return days.map { Reminder(date: $0.key, titles: $0.value) }.sorted { $0.date < $1.date }
    }

    /// Plans everything anew, so ticked-off tasks are never brought up.
    func planReminders(_ library: ModelContext) async {
        await readStatus()
        let old = await center.pendingNotificationRequests().map(\.identifier).filter { $0.hasPrefix("tasks-") }
        center.removePendingNotificationRequests(withIdentifiers: old)
        guard remindsTasks else { return }
        let open = ((try? library.fetch(FetchDescriptor<TaskItem>(predicate: #Predicate { !$0.done }))) ?? []).filter { $0.recording?.isTrashed != true }
        guard !open.isEmpty else { return }
        if status == .notDetermined { await ask() }
        guard isAllowed else { return }
        // iOS keeps at most 64 planned notifications.
        for reminder in Self.plan(open.map { ($0.title, $0.createdAt ?? $0.addedOn) }, now: .now, hour: hour).prefix(40) {
            let content = UNMutableNotificationContent()
            content.title = reminder.titles.count == 1 ? tr("Still to do") : tr("\(reminder.titles.count) tasks still to do")
            content.body = reminder.titles.prefix(4).joined(separator: "\n") + (reminder.titles.count > 4 ? "\n" + tr("and \(reminder.titles.count - 4) more") : "")
            content.sound = .default
            let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.date)
            try? await center.add(UNNotificationRequest(identifier: "tasks-\(Int(reminder.date.timeIntervalSince1970))", content: content,
                                                        trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)))
        }
    }

    // MARK: Notes

    func noteIsReady(key: String, title: String) {
        guard announcesNotes, isAllowed else { return }
        let content = UNMutableNotificationContent()
        content.title = tr("Your note is ready")
        content.body = title
        content.sound = .default
        center.add(UNNotificationRequest(identifier: "note-\(key)", content: content, trigger: nil))
    }

    // MARK: Recordings

    /// The recorder was started with its own button while the app was in the background.
    static func recordingStarted(on recorder: String) {
        let content = UNMutableNotificationContent()
        content.title = tr("\(recorder) is recording")
        content.body = tr("Tap to show it in the Dynamic Island and on the Lock Screen.")
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "recording", content: content, trigger: nil))
    }

    // MARK: Tapping one

    // Not the async versions: those answer iOS from a background thread, and iOS closes the app for that.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let id = response.notification.request.identifier
        DispatchQueue.main.async {
            MainActor.assumeIsolated { if id != "recording" { self.target = id.hasPrefix("note-") ? .note(String(id.dropFirst("note-".count))) : .tasks } }
            done()
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        DispatchQueue.main.async { done([.banner, .sound]) }
    }
}
