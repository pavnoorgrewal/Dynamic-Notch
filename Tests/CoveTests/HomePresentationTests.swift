import AppKit
import XCTest
@testable import Cove

final class HomePresentationTests: XCTestCase {
    func testLegacyFocusMigratesToOneTimerWithoutChangingLayoutIdentity() throws {
        let legacy = HomeLayout(name: "My timers", columns: [
            [.init(widget: .camera, size: .small), .init(widget: .focus, size: .small)],
            [.init(widget: .timer, size: .wide)]
        ])
        let bytes = try JSONEncoder().encode(HomeLayouts(layouts: [legacy], selected: legacy.id))
        let migrated = HomeLayouts.load(bytes, legacy: .standard)
        XCTAssertEqual(migrated.selected, legacy.id)
        XCTAssertEqual(migrated.current.tiles.map(\.widget), [.camera, .timer])
        XCTAssertEqual(migrated.current.tiles.last?.size, .small)
        XCTAssertFalse(DashboardWidget.visibleCases.contains(.focus))
        XCTAssertTrue(migrated.isValid)
    }

    func testPhysicalLiveActivitiesKeepTheHardwareHeightAndSymmetricWings() {
        let screen = CGRect(x: 100, y: 30, width: 1512, height: 982)
        let camera = CGRect(x: screen.midX - 93, y: screen.maxY - 31, width: 186, height: 31)
        let layout = DisplayLayout(screenFrame: screen, visibleFrame: screen, cameraArea: camera, topInset: 31)
        for activity: CompactActivity in [.playback, .focus, .namedTimer, .battery, .meeting, .fileDrop, .completed] {
            let frame = layout.frame(for: .compact(activity))
            XCTAssertEqual(frame.height, camera.height)
            XCTAssertEqual(frame.midX, camera.midX)
            XCTAssertEqual(frame.minY, camera.minY)
            XCTAssertGreaterThanOrEqual((frame.width - camera.width) / 2, 48)
        }
        let short = layout.frame(for: .compact(.focus))
        let long = layout.frame(for: .compact(.focus), compactTimerLong: true)
        XCTAssertGreaterThan(long.width, short.width)
        XCTAssertEqual(long.height, short.height)
    }

    func testEmptyAgendaAndInactiveMediaHaveSmallerFootprints() {
        let layout = HomeLayout.Preset.compact.makeLayout()
        let populated = layout.measured()
        let noEvents = layout.measured(agendaHasEvents: false)
        let noPlayback = layout.measured(mediaAvailable: false, agendaHasEvents: false)
        XCTAssertLessThan(noEvents.width, populated.width)
        XCTAssertLessThan(noPlayback.width, noEvents.width)
        XCTAssertLessThan(noPlayback.height, populated.height)
        XCTAssertEqual(layout.columns.last?.count, 2)
    }

    func testDropBoxFollowsHomeSizeAndKeepsRoomForFilesOnSmallLayouts() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let display = DisplayLayout(screenFrame: screen, visibleFrame: screen)
        let home = display.frame(for: .expanded(.today, nil), homeWidth: 730, homeHeight: 150)
        for hasFiles in [false, true] {
            let tray = display.frame(for: .expanded(.shelf, nil), homeWidth: 730, homeHeight: 150,
                                     dropBoxHasFiles: hasFiles)
            XCTAssertEqual(tray, home)
        }

        let empty = display.frame(for: .expanded(.shelf, nil), homeWidth: 150, homeHeight: 44, dropBoxHasFiles: false)
        let filled = display.frame(for: .expanded(.shelf, nil), homeWidth: 150, homeHeight: 44, dropBoxHasFiles: true)
        XCTAssertGreaterThanOrEqual(empty.width, 401)
        XCTAssertEqual(filled.width, empty.width)
        XCTAssertGreaterThan(filled.height, empty.height)
    }

    @MainActor
    func testHomeSizesToVisibleColumnsAndAlwaysOffersTwoDockDestinations() throws {
        let suite = "DynamicNotch.HomePresentationTest." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        let state = CoveState(defaults: defaults, media: media)
        let rect = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let layout = DisplayLayout(screenFrame: rect, visibleFrame: rect.insetBy(dx: 0, dy: 32))
        state.expanded = true
        let idle = state.frame(in: layout)
        state.advanced.options.experience.hideInactiveHomeMedia = true
        XCTAssertTrue(state.homeLayout.contains(.media))
        XCTAssertFalse(state.homePresentationLayout.contains(.media))
        XCTAssertLessThan(state.frame(in: layout).width, idle.width)
        state.homeLayouts.add(HomeLayout(name: "Small only", columns: [[.init(widget: .camera, size: .small)]]))
        let small = state.frame(in: layout)
        XCTAssertLessThan(small.height, idle.height)
        XCTAssertEqual(small.midX, idle.midX)
        XCTAssertEqual(small.maxY, idle.maxY)
        state.setWidget(.shelf, enabled: false)
        XCTAssertEqual(NotchDock.Destination.allCases, [.home, .dropBox])
        XCTAssertEqual(NotchDock.Destination.allCases.map(\.title), ["Home", "Drop Box"])
        XCTAssertTrue((78...96).contains(NotchDock.width))
    }
}
