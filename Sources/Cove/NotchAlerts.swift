import Foundation
import UserNotifications

final class NotchAlerts: NSObject, UNUserNotificationCenterDelegate {
    private let timerIdentifiers = ["DynamicNotch.timer", "DynamicNotch.timer.focus", "DynamicNotch.timer.break"]
    private let defaults: UserDefaults
    private var center: UNUserNotificationCenter?

    var enabled: Bool { defaults.bool(forKey: "Notch.alerts") }
    var focusEnabled: Bool { defaults.object(forKey: "Notch.focusNotifications") as? Bool ?? enabled }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if defaults.object(forKey: "Notch.focusNotifications") == nil {
            defaults.set(defaults.bool(forKey: "Notch.alerts"), forKey: "Notch.focusNotifications")
        }
    }

    func configure() {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.removePendingNotificationRequests(withIdentifiers: ["DynamicNotch.timer"])
        self.center = center
    }

    func toggle() {
        if enabled {
            defaults.set(false, forKey: "Notch.alerts")
            return
        }
        center?.requestAuthorization(options: [.alert]) { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.defaults.set(granted, forKey: "Notch.alerts")
            }
        }
    }

    func setFocusEnabled(_ enabled: Bool, schedule: @escaping () -> Void) {
        if !enabled {
            defaults.set(false, forKey: "Notch.focusNotifications")
            cancelTimer()
            return
        }
        center?.requestAuthorization(options: [.alert]) { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.defaults.set(granted, forKey: "Notch.focusNotifications")
                if granted { schedule() }
            }
        }
    }

    func scheduleTimer(deadline: Date, isBreak: Bool) {
        let remaining = deadline.timeIntervalSinceNow
        guard focusEnabled, remaining > 0 else { return }
        let body = isBreak ? "Your break timer has ended." : "Your timer has ended."
        notify(id: timerIdentifiers[isBreak ? 2 : 1], title: "Timer complete", body: body,
               trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, remaining), repeats: false))
    }

    func cancelTimer() {
        center?.removePendingNotificationRequests(withIdentifiers: timerIdentifiers)
    }

    func completeNamedTimer(_ timer: NamedTimer) {
        guard focusEnabled else { return }
        notify(id: "DynamicNotch.timer." + timer.id.uuidString, title: "Timer complete", body: timer.title)
    }

    func lowBattery(_ percent: Int) {
        guard enabled else { return }
        notify(id: "DynamicNotch.battery", title: "Low battery", body: "Your Mac has \(percent)% battery remaining.")
    }

    private func notify(id: String, title: String, body: String, trigger: UNNotificationTrigger? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        center?.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler(.banner)
    }
}
