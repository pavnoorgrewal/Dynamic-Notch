import AppKit
import XCTest
@testable import DynamicNotch

final class SettingsTests: XCTestCase {
    @MainActor
    func testSettingsRestoreAcrossStateRecreationAndArchiveImport() throws {
        let name = "DynamicNotch.SettingsTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: url)
        }

        XCTAssertFalse(NotchInteraction.flag("Notch.hoverEnabled", in: defaults, fallback: false))
        defaults.set(true, forKey: "Notch.hoverEnabled")
        defaults.set(false, forKey: "Notch.mediaArtwork")
        defaults.set(false, forKey: "Notch.mediaSwipes")
        let original = testState(defaults)
        original.advanced.options.experience.appearance = .light
        original.advanced.options.experience.compactWidth = 1.22
        original.advanced.options.experience.defaultPage = .shelf
        original.advanced.options.experience.sessionPolicy = .playingOnly
        original.advanced.options.defaultDisplay.virtualPosition = .atEdge
        original.advanced.options.displays["42"] = DisplayProfile(virtualNotch: false)
        original.setOnHome(.notes, included: true)
        original.editHome { $0.resize(.notes, to: .wide) }
        original.setWidget(.camera, enabled: false)
        original.workspace.excludedApps = "com.example.reader"
        original.workspace.note = "A private note"
        original.workspace.saveClip("A private clip")
        original.selectMode(.focus)
        original.usePreset(35, for: .focus)
        XCTAssertEqual(original.duration, 35 * 60)

        let reopened = testState(UserDefaults(suiteName: name)!)
        XCTAssertTrue(reopened.defaults.bool(forKey: "Notch.hoverEnabled"))
        XCTAssertFalse(NotchInteraction.showsCompactArtwork(in: reopened.defaults))
        XCTAssertEqual(reopened.experience, original.experience)
        XCTAssertEqual(reopened.homeLayouts, original.homeLayouts)
        XCTAssertFalse(reopened.homeLayout.contains(.camera))
        XCTAssertFalse(reopened.libraryLayout.pages.flatMap { $0 }.contains { $0.widget == .camera })
        XCTAssertEqual(reopened.preset(for: .focus), 35)
        reopened.openDefaultPage()
        XCTAssertEqual(reopened.page, .dropBox)

        let backup = SettingsArchive.capture(reopened)
        let data = try JSONEncoder().encode(backup)
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("A private"))
        try data.write(to: url)

        SettingsArchive().apply(to: reopened)
        XCTAssertEqual(reopened.experience, NotchExperience())
        XCTAssertEqual(reopened.preset(for: .focus), 25)
        XCTAssertEqual(reopened.workspace.note, "A private note")
        XCTAssertEqual(reopened.workspace.clips.first?.text, "A private clip")

        try SettingsArchive.read(url).apply(to: reopened)
        XCTAssertTrue(reopened.defaults.bool(forKey: "Notch.hoverEnabled"))
        XCTAssertFalse(NotchInteraction.showsCompactArtwork(in: reopened.defaults))
        XCTAssertFalse(NotchInteraction.flag("Notch.mediaSwipes", in: reopened.defaults))
        XCTAssertEqual(reopened.experience.appearance, .light)
        XCTAssertEqual(reopened.homeLayout.tiles.first { $0.widget == .notes }?.size, .wide)
        XCTAssertEqual(reopened.workspace.excludedApps, "com.example.reader")
        XCTAssertEqual(reopened.advanced.profile("42").virtualNotch, false)

        var invalid = backup
        invalid.values["Cove.note"] = .text("Unrelated data")
        try JSONEncoder().encode(invalid).write(to: url)
        XCTAssertThrowsError(try SettingsArchive.read(url))
    }

    @MainActor
    func testSettingsUsesOneResizableDesktopWindowAndCanReopenAfterClose() throws {
        let name = "DynamicNotch.SettingsWindowTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        _ = NSApplication.shared

        let delegate = DynamicNotchAppDelegate(state: testState(defaults), pointerLocation: { .zero }, defaults: defaults)
        let open = NSSelectorFromString("showSettings")
        let about = NSSelectorFromString("showAbout")
        let identifier = NSUserInterfaceItemIdentifier("DynamicNotch.Settings")
        let openSettings = { NSApp.sendAction(open, to: delegate, from: nil) }
        XCTAssertTrue(openSettings())
        let window = try XCTUnwrap(NSApp.windows.first { $0.identifier == identifier })
        defer { window.close() }
        XCTAssertNil(window.parent)
        XCTAssertFalse(window is NSPanel)
        XCTAssertTrue(window.styleMask.contains([.titled, .resizable, .miniaturizable, .closable]))
        XCTAssertNotNil(window.standardWindowButton(.closeButton))
        XCTAssertNotNil(window.standardWindowButton(.miniaturizeButton))
        XCTAssertNotNil(window.standardWindowButton(.zoomButton))
        let host = window.contentView
        window.setContentSize(NSSize(width: 748, height: 482))
        let size = window.frame.size
        XCTAssertTrue(NSApp.sendAction(about, to: delegate, from: nil))
        XCTAssertTrue(openSettings())
        XCTAssertEqual(NSApp.windows.filter { $0.identifier == identifier }.count, 1)
        XCTAssertTrue(window.contentView === host)
        XCTAssertEqual(window.frame.size, size)

        window.close()
        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(openSettings())
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(window.frame.size, size)
    }

    @MainActor private func testState(_ defaults: UserDefaults) -> DynamicNotchState {
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        return DynamicNotchState(defaults: defaults, media: media)
    }
}
