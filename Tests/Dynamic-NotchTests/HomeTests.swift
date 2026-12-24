import XCTest
@testable import DynamicNotch

final class HomeTests: XCTestCase {
    func testPresetsAndLegacyLayoutMigration() throws {
        let fresh = HomeLayouts.load(nil, legacy: .standard)
        XCTAssertEqual(fresh.layouts.map(\.name), ["Compact", "Productivity", "Minimal"])
        XCTAssertEqual(fresh.current.columns.last?.map(\.widget), [.camera, .timer])

        var legacy = DashboardLayout.standard
        legacy.remove(.media)
        legacy.resize(.agenda, page: 0)
        let migrated = HomeLayouts.load(nil, legacy: legacy)
        XCTAssertEqual(migrated.current.name, "Previous Layout")
        XCTAssertEqual(migrated.current.tiles.map(\.widget), legacy.pages[0].map(\.widget))
        XCTAssertEqual(migrated.current.tiles.first?.size, .wide)
        XCTAssertFalse(migrated.current.contains(.media))
        XCTAssertEqual(try HomeLayouts.load(JSONEncoder().encode(migrated), legacy: .standard), migrated)
    }

    func testHomeOrderingStackSizingAndRemoval() {
        var layout = HomeLayout.Preset.compact.makeLayout()
        layout.place(.timer, before: .camera)
        XCTAssertEqual(layout.columns.last?.map(\.widget), [.timer, .camera])
        layout.unstack(.camera)
        XCTAssertTrue(layout.canStack(.camera))
        layout.stack(.camera)
        XCTAssertEqual(layout.columns.count, 3)
        XCTAssertTrue(layout.isValid)

        layout.resize(.timer, to: .wide)
        XCTAssertEqual(layout.columns.count, 4)
        XCTAssertEqual(layout.tiles.first { $0.widget == .timer }?.size, .wide)
        layout.resize(.media, to: .small)
        XCTAssertEqual(layout.tiles.first { $0.widget == .media }?.size, .regular)

        let before = layout.idealWidth
        layout.place(.camera, before: .media)
        XCTAssertEqual(layout.tiles.first?.widget, .camera)
        layout.place(.camera, before: .agenda)
        XCTAssertEqual(layout.tiles.filter { $0.widget == .camera }.count, 1)
        layout.remove(.agenda)
        XCTAssertLessThan(layout.idealWidth, before)
        XCTAssertTrue(layout.isValid)
    }

    func testSavedLayoutSwitchesAndSurvivesInvalidPayload() throws {
        var layouts = HomeLayouts.load(nil, legacy: .standard)
        let original = layouts.current
        var draft = HomeLayout.Preset.minimal.makeLayout()
        draft.name = "Studio"
        draft.place(.notes)
        layouts.add(draft)
        XCTAssertEqual(layouts.current, draft)
        layouts.remove(draft.id)
        XCTAssertEqual(layouts.current, original)
        layouts.selected = UUID()
        let repaired = try HomeLayouts.load(JSONEncoder().encode(layouts), legacy: .standard)
        XCTAssertEqual(repaired.current.name, "Compact")
        XCTAssertTrue(repaired.layouts.allSatisfy(\.isValid))
    }

    @MainActor
    func testHomeUsesLiveDimensionsAndRemovalPreservesLibrary() throws {
        let suite = "DynamicNotch.HomeTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "STOPPED") },
                               musicCover: { _ in nil }, polls: false)
        let state = DynamicNotchState(defaults: defaults, media: media)
        state.expanded = true
        let screen = CGRect(x: -300, y: 20, width: 1000, height: 620)
        let display = DisplayLayout(screenFrame: screen, visibleFrame: screen)
        let compact = state.frame(in: display)
        let wide = try XCTUnwrap(state.homeLayouts.layouts.first { $0.name == "Productivity" })
        state.homeLayouts.selected = wide.id
        XCTAssertGreaterThan(state.frame(in: display).width, compact.width)
        XCTAssertEqual(state.frame(in: display).maxY, compact.maxY)
        XCTAssertEqual(state.frame(in: display).midX, compact.midX)

        state.setOnHome(.media, included: false)
        XCTAssertFalse(state.homeLayout.contains(.media))
        XCTAssertTrue(state.libraryLayout.pages.flatMap { $0 }.contains { $0.widget == .media })
        XCTAssertTrue(state.libraryLayout.pages.flatMap { $0 }.contains { $0.widget == .timer })
        XCTAssertFalse(state.libraryLayout.pages.flatMap { $0 }.isEmpty)
        let reopened = DynamicNotchState(defaults: defaults, media: media)
        XCTAssertEqual(reopened.homeLayout, state.homeLayout)

        var all = HomeLayout(name: "All widgets", columns: [])
        for widget in DashboardWidget.visibleCases { all.place(widget) }
        state.homeLayouts.add(all)
        XCTAssertTrue(screen.contains(state.frame(in: display)))
        state.showPage(.dropBox)
        XCTAssertEqual(state.frame(in: display).height, compact.height)
    }
}
