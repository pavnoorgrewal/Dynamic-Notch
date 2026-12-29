import AppKit
import XCTest
@testable import DynamicNotch

final class NotchTests: XCTestCase {
    func testHoverDelayAndExitGrace() {
        var hover = NotchHover()
        XCTAssertNil(hover.update(overCap: true, overPanel: false, expanded: false, now: 0))
        XCTAssertNil(hover.update(overCap: true, overPanel: false, expanded: false, now: 0.05))
        XCTAssertEqual(hover.update(overCap: true, overPanel: false, expanded: false, now: 0.13), true)
        hover.reset(suppressUntilExit: false)
        XCTAssertNil(hover.update(overCap: false, overPanel: false, expanded: true, now: 1))
        XCTAssertNil(hover.update(overCap: false, overPanel: true, expanded: true, now: 1.09))
        XCTAssertNil(hover.update(overCap: false, overPanel: false, expanded: true, now: 1.2))
        XCTAssertEqual(hover.update(overCap: false, overPanel: false, expanded: true, now: 1.4), false)
    }

    func testEscapeSuppressesReopenUntilPointerLeaves() {
        var hover = NotchHover()
        hover.reset(suppressUntilExit: true)
        XCTAssertNil(hover.update(overCap: true, overPanel: true, expanded: false, now: 0))
        XCTAssertNil(hover.update(overCap: true, overPanel: true, expanded: false, now: 2))
        XCTAssertNil(hover.update(overCap: false, overPanel: false, expanded: false, now: 2.1))
        XCTAssertNil(hover.update(overCap: true, overPanel: false, expanded: false, now: 2.2))
        XCTAssertEqual(hover.update(overCap: true, overPanel: false, expanded: false, now: 2.5), true)
    }

    func testDashboardLayoutRoundTripsAndMovesAcrossPages() throws {
        var layout = DashboardLayout.standard
        XCTAssertFalse(layout.place(.reminders, page: 0))
        XCTAssertTrue(layout.place(.media, page: 1, before: .reminders))
        layout.resize(.media, page: 1)
        let mediaIndex = try XCTUnwrap(layout.pages[1].firstIndex { $0.widget == .media })
        XCTAssertTrue(layout.pages[1][mediaIndex].wide)
        XCTAssertEqual(layout.pages[1][mediaIndex + 1].widget, .reminders)
        XCTAssertEqual(layout.pages[0].filter { $0.widget == .media }.count, 0)
        XCTAssertEqual(DashboardLayout.load(try JSONEncoder().encode(layout)), layout)
        XCTAssertEqual(DashboardLayout.load(Data([0x01])), .standard)
    }

    func testCompactActivityPriority() {
        XCTAssertEqual(CompactActivity.resolve(dragging: true, battery: true, focus: true, completed: true, playing: true), .fileDrop)
        XCTAssertEqual(CompactActivity.resolve(dragging: false, battery: true, focus: true, completed: false, playing: true), .battery)
        XCTAssertEqual(CompactActivity.resolve(dragging: false, battery: false, focus: true, completed: false, playing: true), .focusPlayback)
        XCTAssertEqual(CompactActivity.resolve(dragging: false, battery: false, focus: true, completed: true, playing: true), .completedPlayback)
        XCTAssertEqual(CompactActivity.resolve(dragging: false, battery: false, focus: false, completed: true, playing: false), .completed)
        XCTAssertEqual(CompactActivity.resolve(dragging: false, battery: false, focus: false, completed: false, playing: true), .playback)
    }

    func testPresentationReturnsToIdleAndKeepsExpandedDestination() {
        XCTAssertEqual(NotchPresentation(expanded: false, activity: .playback, tab: .today, widget: nil), .compact(.playback))
        XCTAssertEqual(NotchPresentation(expanded: false, activity: .otherwise, tab: .media, widget: nil), .idle)
        XCTAssertEqual(NotchPresentation(expanded: true, activity: .playback, tab: .media, widget: nil), .expanded(.media, nil))
        XCTAssertEqual(NotchPresentation(expanded: true, activity: .otherwise, tab: .today, widget: .reminders),
                       .expanded(.today, .reminders))
    }

    @MainActor
    func testPrimaryPagesHandlePlaybackAndFileDrag() {
        let name = "Notch.presentation.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "STOPPED") },
                               musicCover: { _ in nil }, polls: false)
        let state = DynamicNotchState(defaults: defaults, media: media)
        XCTAssertEqual(state.presentation, .idle)
        state.fileDragTargeted = true
        state.refreshCompactActivity()
        state.showPage(.dropBox)
        XCTAssertEqual(state.page, .dropBox)
        state.fileDragTargeted = false
        state.refreshCompactActivity()
        state.showPage(.home)
        XCTAssertEqual(state.page, .home)
        XCTAssertEqual(state.presentation, .idle)
    }

    func testAllPresentationFramesKeepTheSameTopCenter() {
        func frame(_ presentation: NotchPresentation) -> NSRect {
            DisplayLayout.frame(for: presentation, center: 756, anchor: 982, availableWidth: 1512,
                                availableHeight: 982, idleSize: CGSize(width: 194, height: 32),
                                compactSize: CGSize(width: 292, height: 37), profile: DisplayProfile())
        }
        let idle = frame(.idle)
        let live = frame(.compact(.playback))
        let media = frame(.expanded(.media, nil))
        let dashboard = frame(.expanded(.today, nil))
        XCTAssertLessThan(idle.width, live.width)
        XCTAssertLessThan(live.width, media.width)
        XCTAssertEqual(media, dashboard)
        XCTAssertLessThan(idle.height, live.height)
        XCTAssertEqual([live, media, dashboard].map(\.maxY), [idle.maxY, idle.maxY, idle.maxY])
        XCTAssertEqual([live, media, dashboard].map(\.midX), [idle.midX, idle.midX, idle.midX])
    }

    func testClipboardKindsAndLegacyPayload() throws {
        XCTAssertEqual(ClipKind.classify("#17B"), .color)
        XCTAssertEqual(ClipKind.classify("RGB(0, 160, 255)"), .color)
        XCTAssertEqual(ClipKind.classify("https://example.com"), .link)
        XCTAssertEqual(ClipKind.classify("func hello() {\n    print(1)\n}"), .code)
        XCTAssertEqual(ClipKind.classify("rgb(256, 0, 0)"), .text)
        let archived = Data(#"{"id":"321BCBDD-700B-4C40-AA98-D9244BD8A8A1","text":"Legacy note","captured":true}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(WorkspaceClip.self, from: archived).category, .text)
    }

    func testSpringPreservesPositionAndCompatibleVelocityAcrossRapidReversals() {
        let anchor: CGFloat = 982
        let center: CGFloat = 756
        func frame(_ size: CGSize) -> CGRect {
            CGRect(x: center - size.width / 2, y: anchor - size.height, width: size.width, height: size.height)
        }
        let idle = frame(CGSize(width: 194, height: 32))
        let dashboard = frame(CGSize(width: 504, height: 302))
        let media = frame(CGSize(width: 396, height: 226))
        let clipboard = frame(CGSize(width: 650, height: 295))
        var motion = NotchFrameMotion(from: idle, to: dashboard, at: 0)
        var tick = 0.0
        for (time, destination) in [(0.06, media), (0.11, clipboard), (0.17, idle), (0.24, media)] {
            while tick + 1.0 / 120 < time {
                tick += 1.0 / 120
                _ = motion.advance(to: tick)
            }
            let old = motion.advance(to: time)
            tick = time
            motion = NotchFrameMotion(from: old.frame, to: destination, at: time, replacing: motion)
            let new = motion.sample(at: time)
            XCTAssertEqual(new.frame.width, old.frame.width, accuracy: 0.00001)
            XCTAssertEqual(new.frame.height, old.frame.height, accuracy: 0.00001)
            func expectedVelocity(_ velocity: CGFloat, distance: CGFloat) -> CGFloat {
                guard distance * velocity > 0 else { return 0 }
                return abs(velocity) < abs(distance) * motion.kind.frequency ? velocity : distance * motion.kind.frequency
            }
            XCTAssertEqual(new.velocity.width, expectedVelocity(old.velocity.width, distance: destination.width - old.frame.width),
                           accuracy: 0.00001)
            XCTAssertEqual(new.velocity.height, expectedVelocity(old.velocity.height, distance: destination.height - old.frame.height),
                           accuracy: 0.00001)
            XCTAssertEqual(new.frame.midX, center, accuracy: 0.00001)
            XCTAssertEqual(new.frame.maxY, anchor, accuracy: 0.00001)
        }
        XCTAssertEqual(motion.sample(at: 1).frame, media)
        XCTAssertTrue(motion.sample(at: 1).settled)
    }

    func testContentScalesInsideTheMovingSurfaceAndReachesFullSize() {
        let target = CGSize(width: 696, height: 122)
        let start = NotchChrome(bounds: CGRect(x: 0, y: 0, width: 256, height: 34),
                                compactHeight: 34, expandedHeight: 207)
        let moving = NotchChrome(bounds: CGRect(x: 0, y: 0, width: 410, height: 140),
                                 compactHeight: 34, expandedHeight: 207)
        let opened = NotchChrome(bounds: CGRect(x: 0, y: 0, width: 728, height: 207),
                                 compactHeight: 34, expandedHeight: 207)
        XCTAssertEqual(start.contentReveal, 0)
        let scale = moving.contentFit(size: target, inset: 16, top: 36, bottom: 7)
        XCTAssertGreaterThan(scale, 0)
        XCTAssertLessThan(scale, 1)
        XCTAssertLessThanOrEqual(target.width * scale, moving.surface.width - 32)
        XCTAssertLessThanOrEqual(target.height * scale, moving.surface.height - 43 + 0.0001)
        XCTAssertEqual(opened.dockReveal, 1)
        XCTAssertEqual(opened.contentFit(size: target, inset: 16, top: 36, bottom: 7), 1)
    }

    func testDockHoverBridgeAndTransparentCorners() {
        let bounds = CGRect(x: 0, y: 0, width: 504, height: 302)
        let chrome = NotchChrome(bounds: bounds, compactHeight: 37, expandedHeight: 302)
        let shape = DynamicNotchSilhouette(capHeight: 32, notched: true)
        let dock = chrome.dock(width: 198)
        let bridge = CGPoint(x: dock.midX, y: chrome.surface.maxY + 2)
        XCTAssertTrue(chrome.contains(bridge, shape: shape, dockWidth: 198, hover: true))
        XCTAssertFalse(chrome.contains(bridge, shape: shape, dockWidth: 198, hover: false))
        XCTAssertTrue(chrome.contains(CGPoint(x: dock.midX, y: dock.midY), shape: shape, dockWidth: 198, hover: false))
        XCTAssertFalse(chrome.contains(CGPoint(x: 20, y: dock.midY), shape: shape, dockWidth: 198, hover: true))
        XCTAssertFalse(chrome.contains(CGPoint(x: 0, y: chrome.surface.maxY - 1), shape: shape, dockWidth: 198, hover: false))
    }

    func testDockDoesNotPullTheSurfaceUpWhileOpeningShortPanels() {
        for destination in [122, 162, 240] {
            let compactHeight = 34
            var lastSurface = CGFloat(compactHeight)
            for height in compactHeight...destination {
                let chrome = NotchChrome(bounds: CGRect(x: 0, y: 0, width: 320, height: height),
                                         compactHeight: CGFloat(compactHeight), expandedHeight: CGFloat(destination))
                XCTAssertGreaterThanOrEqual(chrome.surface.height, lastSurface)
                lastSurface = chrome.surface.height
                if height == destination {
                    XCTAssertEqual(chrome.dockReveal, 1)
                    XCTAssertEqual(chrome.dock(width: NotchDock.width).maxY + NotchChrome.dockBottom,
                                   CGFloat(height), accuracy: 0.0001)
                }
            }
        }
    }

    func testLayoutsFitScaledDisplaysAndKeepTheirAnchor() {
        let screens: [CGRect] = [
            CGRect(x: 0, y: 0, width: 1024, height: 640),
            CGRect(x: -1440, y: 0, width: 1440, height: 900),
            CGRect(x: 0, y: 0, width: 1512, height: 982),
            CGRect(x: 1512, y: -180, width: 2560, height: 1440)
        ]
        for (index, screen) in screens.enumerated() {
            let camera = index == 2 ? CGRect(x: screen.midX - 94, y: screen.maxY - 32, width: 188, height: 32) : nil
            let layout = DisplayLayout(screenFrame: screen, visibleFrame: screen.insetBy(dx: 0, dy: 24),
                                       cameraArea: camera, topInset: camera?.height ?? 0,
                                       profile: DisplayProfile(widthScale: 1.28, heightScale: 1.28,
                                                               virtualOffset: -0.8, fullscreen: true))
            let presentations = DynamicNotchTab.allCases.map { NotchPresentation.expanded($0, nil) }
                + [.detail(.nowPlaying), .detail(.nowPlayingSound), .detail(.nowPlayingHistory)]
            for presentation in presentations {
                let frame = layout.frame(for: presentation)
                XCTAssertEqual(frame.maxY, layout.anchor, accuracy: 0.00001)
                XCTAssertEqual(frame.midX, layout.center, accuracy: 0.00001)
                XCTAssertTrue(screen.contains(frame))
            }
        }
    }

    @MainActor
    func testShelfBatchKeepsOrderAndDeduplicates() async throws {
        let name = "Notch.drop.test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "STOPPED") },
                               musicCover: { _ in nil }, polls: false)
        let state = DynamicNotchState(defaults: defaults, media: media)
        let first = URL(string: "https://example.com/first")!
        let second = URL(string: "https://example.com/second")!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = folder.appendingPathComponent("audio.m4a")
        try Data("Drop Box file fixture".utf8).write(to: audio)
        let canonicalAudio = audio.resolvingSymlinksInPath()
        let providers = [first, audio, second, first, canonicalAudio].map { NSItemProvider(object: $0 as NSURL) }
        XCTAssertTrue(state.acceptFiles(providers))
        let timeout = Date.now.addingTimeInterval(3)
        while state.shelfReceipt == nil && Date.now < timeout {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(state.files.map { $0.url.resolvingSymlinksInPath() }, [first, canonicalAudio, second])
        XCTAssertEqual(state.shelfReceipt, "Added 3 items")
        let restored = DynamicNotchState(defaults: defaults, media: media)
        let reference = try XCTUnwrap(restored.files.first(where: { $0.url.resolvingSymlinksInPath() == canonicalAudio }))
        restored.removeFile(reference)
        XCTAssertEqual(restored.files.map(\.url), [first, second])
        XCTAssertTrue(FileManager.default.fileExists(atPath: audio.path))
    }
}
