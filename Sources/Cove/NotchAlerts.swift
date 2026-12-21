import Foundation
import UserNotifications

final class NotchAlerts: NSObject, UNUserNotificationCenterDelegate {
    private let timerIdentifier = "DynamicNotch.timer"
    private let defaults: UserDefaults

    var enabled: Bool { defaults.bool(forKey: "Notch.alerts") }

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func configure() {
        UNUserNotificationCenter.current().delegate = self
    }

    func toggle(completion: @escaping (Bool) -> Void) {
        if enabled {
            defaults.set(false, forKey: "Notch.alerts")
            cancelTimer()
            completion(false)
            return
        }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.defaults.set(granted, forKey: "Notch.alerts")
                completion(granted)
            }
        }
    }

    func scheduleTimer(deadline: Date, isBreak: Bool) {
        let remaining = deadline.timeIntervalSinceNow
        guard enabled, remaining > 0 else { return }
        let body = isBreak ? "Your break timer has ended." : "Your focus session has ended."
        notify(id: timerIdentifier, title: "Timer complete", body: body,
               trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, remaining), repeats: false))
    }

    func cancelTimer() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [timerIdentifier])
    }

    func lowBattery(_ percent: Int) {
        guard enabled else { return }
        notify(id: "DynamicNotch.battery", title: "Low battery", body: "Your Mac has \(percent)% battery remaining.")
    }

    private func notify(id: String, title: String, body: String, trigger: UNNotificationTrigger? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(.banner)
    }
}
