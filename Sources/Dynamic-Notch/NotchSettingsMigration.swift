import Foundation

@MainActor
enum NotchSettingsMigration {
    static let versionKey = "Notch.preferencesSchema"
    static let backupKey = "Notch.preferencesBackup.v0"
    static let advancedKey = "Notch.advanced.v1"
    static let version = 1

    static func run(in defaults: UserDefaults) {
        guard defaults.integer(forKey: versionKey) < version else { return }

        // The bundle domain and existing stores stay in place. Back up only values this migration can rewrite.
        var backup = defaults.dictionary(forKey: backupKey) ?? [:]
        var changes: [String: Any] = [:]
        func stage(_ value: Any?, for key: String) {
            if let original = defaults.object(forKey: key), backup[key] == nil { backup[key] = original }
            if let value { changes[key] = value }
        }

        let layoutKey = HomeLayouts.storageKey
        let legacy = DashboardLayout.load(defaults.data(forKey: "Notch.dashboard.v2"))
        let storedLayouts = defaults.data(forKey: layoutKey)
        let decodedLayouts = storedLayouts.flatMap { try? JSONDecoder().decode(HomeLayouts.self, from: $0) }
        let home = HomeLayouts.load(storedLayouts, legacy: legacy)
        if defaults.object(forKey: layoutKey) == nil || (decodedLayouts?.isValid == true && home != decodedLayouts) {
            guard let data = try? JSONEncoder().encode(home) else { return }
            stage(data, for: layoutKey)
        } else if decodedLayouts?.isValid != true {
            stage(nil, for: layoutKey)
        }

        if let data = defaults.data(forKey: advancedKey), var config = try? NotchConfiguration.decode(data) {
            let original = config
            config.experience.hiddenWidgets.remove(.month)
            config.experience.hiddenWidgets.subtract(DashboardWidget.removedWidgets)
            if config != original {
                guard let migrated = try? JSONEncoder().encode(config) else { return }
                stage(migrated, for: advancedKey)
            }
        } else if defaults.object(forKey: advancedKey) != nil {
            stage(nil, for: advancedKey)
        }

        if defaults.object(forKey: "Notch.focusNotifications") == nil,
           let previous = defaults.object(forKey: "Notch.alerts") as? Bool {
            changes["Notch.focusNotifications"] = previous
        }
        if !backup.isEmpty { defaults.set(backup, forKey: backupKey) }
        for (key, value) in changes { defaults.set(value, forKey: key) }
        defaults.set(version, forKey: versionKey)
    }
}
