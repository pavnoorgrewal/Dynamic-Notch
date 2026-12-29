import XCTest
@testable import DynamicNotch

@MainActor
final class SettingsMigrationTests: XCTestCase {
    func testExistingValuesAndDataSurviveASecondLaunch() throws {
        let name = "DynamicNotch.migration." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        var config = NotchConfiguration()
        config.openOnClick = false
        config.shortcut = .commandShiftN
        config.experience.glass = false
        config.experience.hiddenWidgets = [.agenda, .agents]
        let oldConfig = try JSONEncoder().encode(config)
        defaults.set(oldConfig, forKey: NotchSettingsMigration.advancedKey)
        let home = HomeLayouts.load(nil, legacy: .standard)
        let encoded = try JSONEncoder().encode(home)
        defaults.set(encoded, forKey: HomeLayouts.storageKey)
        defaults.set(true, forKey: "Notch.alerts")
        defaults.set(false, forKey: "Notch.focusNotifications")
        defaults.set(false, forKey: "Notch.mediaEnabled")
        let savedData = Data([1, 3, 5])
        defaults.set(savedData, forKey: "Cove.files")

        NotchSettingsMigration.run(in: defaults)
        let settings = AdvancedPreferences(defaults: defaults).options
        XCTAssertFalse(settings.openOnClick)
        XCTAssertFalse(settings.experience.glass)
        XCTAssertEqual(settings.shortcut, .commandShiftN)
        XCTAssertEqual(settings.experience.hiddenWidgets, [.agenda])
        XCTAssertEqual(defaults.data(forKey: HomeLayouts.storageKey), encoded)
        XCTAssertEqual(defaults.data(forKey: "Cove.files"), savedData)
        XCTAssertFalse(defaults.bool(forKey: "Notch.mediaEnabled"))
        XCTAssertFalse(defaults.bool(forKey: "Notch.focusNotifications"))
        XCTAssertEqual(defaults.dictionary(forKey: NotchSettingsMigration.backupKey)?[NotchSettingsMigration.advancedKey] as? Data,
                       oldConfig)
        defaults.set(true, forKey: "Notch.focusNotifications")
        NotchSettingsMigration.run(in: defaults)
        XCTAssertTrue(defaults.bool(forKey: "Notch.focusNotifications"))
        XCTAssertEqual(defaults.integer(forKey: NotchSettingsMigration.versionKey), 1)
    }

    func testMalformedValuesStayAvailableAndMissingFieldsUseDefaults() throws {
        let name = "DynamicNotch.migration." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let damaged = Data("unreadable".utf8)
        defaults.set(damaged, forKey: HomeLayouts.storageKey)
        defaults.set(Data(#"{"version":1,"artworkTint":false,"menuBarIcon":false,"customization":{"glass":false,"reduceMotion":true}}"#.utf8),
                     forKey: NotchSettingsMigration.advancedKey)
        NotchSettingsMigration.run(in: defaults)
        XCTAssertEqual(defaults.data(forKey: HomeLayouts.storageKey), damaged)
        XCTAssertEqual(defaults.dictionary(forKey: NotchSettingsMigration.backupKey)?[HomeLayouts.storageKey] as? Data, damaged)
        let options = AdvancedPreferences(defaults: defaults).options
        XCTAssertFalse(options.artworkTint)
        XCTAssertFalse(options.menuBarIcon)
        XCTAssertTrue(options.openOnClick)
        XCTAssertFalse(options.experience.glass)
        XCTAssertTrue(options.experience.reduceMotion)
    }
}
