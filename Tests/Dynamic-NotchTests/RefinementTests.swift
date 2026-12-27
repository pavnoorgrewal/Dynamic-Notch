import AppKit
import Combine
import EventKit
import XCTest
@testable import DynamicNotch

final class RefinementTests: XCTestCase {
    func testNotchSurfaceHonorsAvailabilityAndAppearanceOverrides() {
        XCTAssertEqual(NotchSurfaceMode.resolve(prefersGlass: true, solid: false, supportsGlass: true), .glass)
        XCTAssertEqual(NotchSurfaceMode.resolve(prefersGlass: true, solid: false, supportsGlass: false), .material)
        XCTAssertEqual(NotchSurfaceMode.resolve(prefersGlass: false, solid: false, supportsGlass: true), .material)
        XCTAssertEqual(NotchSurfaceMode.resolve(prefersGlass: true, solid: true, supportsGlass: true), .solid)
        XCTAssertEqual(NotchSurfaceMode.resolve(prefersGlass: false, solid: true, supportsGlass: false), .solid)
    }

    func testAcknowledgmentKeepsTheHardwareAnchorAndLeavesTheDockHidden() {
        let display = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let camera = NSRect(x: 663.5, y: 950, width: 185, height: 32)
        let layout = DisplayLayout(screenFrame: display, visibleFrame: display, cameraArea: camera, topInset: 32)
        for activity in [CompactActivity.otherwise, .playback, .focusPlayback] {
            let idle = layout.frame(for: activity.isIdle ? .idle : .compact(activity))
            let hover = layout.frame(for: .hover(activity))
            XCTAssertEqual(hover.midX, idle.midX)
            XCTAssertEqual(hover.maxY, idle.maxY)
            XCTAssertEqual(hover.width - idle.width, 20)
            XCTAssertEqual(hover.height - idle.height, 8)
            XCTAssertEqual(idle.height, camera.height)
            let chrome = NotchChrome(bounds: CGRect(origin: .zero, size: hover.size),
                                     compactHeight: layout.compactSize.height, expandedHeight: 250,
                                     previewHeight: NotchInteraction.previewHeight)
            XCTAssertEqual(chrome.contentReveal, 0)
            XCTAssertEqual(chrome.dockReveal, 0)
        }
        XCTAssertEqual(NotchPresentation(expanded: false, activity: .playback, tab: .today, widget: nil,
                                         preview: true, acknowledgesHover: true), .mediaPreview)
    }

    @MainActor
    func testIntegratedDetailsRestoreHomeAndCalendarWithoutResizingCalendar() {
        let name = "DynamicNotch.Detail." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        let state = DynamicNotchState(defaults: defaults, media: media, agenda: AgendaStore(access: TestAgendaAccess()))
        let screen = CGRect(x: 0, y: 0, width: 1280, height: 800)
        let layout = DisplayLayout(screenFrame: screen, visibleFrame: screen,
                                   cameraArea: CGRect(x: 548, y: 768, width: 184, height: 32), topInset: 32)
        state.expanded = true
        for widget in DashboardWidget.visibleCases {
            state.setOnHome(widget, included: true)
            guard let detail = NotchDetail(widget: widget) else { continue }
            state.showDetail(detail)
            XCTAssertEqual(state.route, .detail(detail))
            XCTAssertEqual(state.page, .home)
            let frame = state.frame(in: layout)
            XCTAssertEqual(frame.midX, layout.center)
            XCTAssertEqual(frame.maxY, layout.anchor)
            XCTAssertTrue(screen.contains(frame))
            XCTAssertTrue(state.goBack())
            XCTAssertEqual(state.route, .home)
        }
        state.showDetail(.calendar)
        let calendar = state.frame(in: layout)
        state.showDetail(.newEvent)
        XCTAssertEqual(state.frame(in: layout), calendar)
        XCTAssertTrue(state.goBack())
        state.showDetail(.event("fixture"))
        XCTAssertEqual(state.frame(in: layout), calendar)
        XCTAssertTrue(state.goBack())
        XCTAssertEqual(state.route, .detail(.calendar))
        state.showPage(.dropBox)
        XCTAssertFalse(state.goBack())
        XCTAssertEqual(state.route, .dropBox)
    }

    func testInterruptedHoverAndArtworkRevealAlwaysMoveTowardTheirTargets() {
        let idle = CGRect(x: 650, y: 950, width: 212, height: 32)
        let hover = CGRect(x: idle.minX - 10, y: idle.minY - 8, width: idle.width + 20, height: idle.height + 8)
        let preview = CGRect(x: hover.minX, y: hover.minY - 27, width: hover.width, height: hover.height + 27)
        let home = CGRect(x: 420, y: 790, width: 672, height: 192)
        var motion = NotchFrameMotion(from: preview, to: idle, at: 0, kind: .previewExit)
        let transitions: [(TimeInterval, CGRect, NotchMotion.TransitionKind)] = [
            (0.04, preview, .previewEnter), (0.07, idle, .hoverExit),
            (0.09, hover, .hoverEnter), (0.11, preview, .previewEnter),
            (0.13, idle, .previewExit), (0.15, home, .expand)
        ]
        for (time, target, kind) in transitions {
            let current = motion.sample(at: time).frame
            motion = NotchFrameMotion(from: current, to: target, at: time, replacing: motion, kind: kind)
            var previous = current
            for step in 1...16 {
                let next = motion.sample(at: time + Double(step) / 240).frame
                XCTAssertEqual(next.midX, idle.midX, accuracy: 0.0001)
                XCTAssertEqual(next.maxY, idle.maxY, accuracy: 0.0001)
                XCTAssertGreaterThanOrEqual((next.width - previous.width) * (target.width - current.width), -0.0001)
                XCTAssertGreaterThanOrEqual((next.height - previous.height) * (target.height - current.height), -0.0001)
                previous = next
            }
            XCTAssertEqual(motion.sample(at: time + 1).frame, target)
        }
    }

    func testDisplayLinkStepAndRetargetUseTheLastRenderedFrame() {
        let home = CGRect(x: 400, y: 790, width: 712, height: 192)
        let compact = CGRect(x: 656, y: 950, width: 200, height: 32)
        var opening = NotchFrameMotion(from: compact, to: home, at: 12, kind: .expand)
        let first = opening.advance(to: 12 + 1.0 / 60)
        XCTAssertGreaterThan(first.frame.width, compact.width)
        let stalled = opening.advance(to: 14)
        XCTAssertEqual(stalled.frame.width, opening.sample(at: 12.05).frame.width, accuracy: 0.0001)
        XCTAssertEqual(opening.advance(to: 13).frame, stalled.frame)
        XCTAssertFalse(stalled.settled)

        var collapse = NotchFrameMotion(from: stalled.frame, to: compact, at: 14, replacing: opening, kind: .collapse)
        XCTAssertEqual(collapse.rendered.frame, stalled.frame)
        let closing = collapse.advance(to: 14.016).frame
        XCTAssertLessThan(closing.width, stalled.frame.width)
        XCTAssertLessThan(closing.height, stalled.frame.height)

        var reopening = NotchFrameMotion(from: closing, to: home, at: 14.02, replacing: collapse, kind: .expand)
        var last = closing
        for index in 1...30 {
            let frame = reopening.advance(to: 14.02 + Double(index) / 60).frame
            XCTAssertGreaterThanOrEqual(frame.width + 0.0001, last.width)
            XCTAssertGreaterThanOrEqual(frame.height + 0.0001, last.height)
            XCTAssertLessThanOrEqual(frame.width, home.width)
            XCTAssertLessThanOrEqual(frame.height, home.height)
            XCTAssertEqual(frame.midX, home.midX, accuracy: 0.0001)
            XCTAssertEqual(frame.maxY, home.maxY, accuracy: 0.0001)
            last = frame
        }
        XCTAssertEqual(last, home)
        XCTAssertTrue(reopening.rendered.settled)
    }

    func testChromeFollowsRenderedHeightAcrossCompactAndExpandedRoutes() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let camera = CGRect(x: 656, y: 950, width: 200, height: 32)
        let layouts = [
            DisplayLayout(screenFrame: screen, visibleFrame: screen, cameraArea: camera),
            DisplayLayout(screenFrame: screen, visibleFrame: screen)
        ]
        for layout in layouts {
            let preview = layout.frame(for: .mediaPreview).height
            let home = layout.frame(for: .expanded(.today, nil), homeHeight: 48).height
            let size = { (height: CGFloat) in CGRect(x: 0, y: 0, width: 480, height: height) }
            XCTAssertEqual(layout.chrome(in: size(preview)).dockReveal, 0)
            var previous = layout.chrome(in: size(preview))
            for step in stride(from: preview, through: home, by: 0.25) {
                let chrome = layout.chrome(in: size(step))
                XCTAssertGreaterThanOrEqual(chrome.surface.height, previous.surface.height)
                XCTAssertGreaterThanOrEqual(chrome.reveal, previous.reveal)
                XCTAssertGreaterThanOrEqual(chrome.dockReveal, previous.dockReveal)
                previous = chrome
            }
            let settled = layout.chrome(in: size(home))
            XCTAssertEqual(settled.dockReveal, 1)
            XCTAssertEqual(settled.dock(width: NotchDock.width).maxY + NotchChrome.dockBottom, home, accuracy: 0.001)
        }
    }

    func testNestedReturnsUseTheReturnMotion() {
        let routes: [(NotchDetail, NotchDetail)] = [
            (.calendar, .newEvent), (.calendar, .event("sample")), (.system, .systemCamera), (.system, .systemSound)
        ]
        for (parent, child) in routes {
            XCTAssertEqual(NotchMotion.transition(from: .detail(parent), to: .detail(child)), .detailEnter)
            XCTAssertEqual(NotchMotion.transition(from: .detail(child), to: .detail(parent)), .detailReturn)
        }
    }

    @MainActor
    func testCameraRouteStopsPermissionRequestWhenLeavingOrCollapsing() {
        let name = "DynamicNotch.CameraLifetime." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var callbacks: [@MainActor @Sendable (Bool) -> Void] = []
        let mirror = MirrorSession(authorization: { .notDetermined }, requestAccess: { callbacks.append($0) })
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        let state = DynamicNotchState(defaults: defaults, media: media, agenda: AgendaStore(access: TestAgendaAccess()),
                                      camera: mirror)
        state.setOnHome(.camera, included: true)
        state.expanded = true
        state.activateCamera(for: .camera)
        XCTAssertTrue(callbacks.isEmpty)
        state.showDetail(.camera)
        state.activateCamera(for: .camera)
        XCTAssertTrue(mirror.starting)
        state.showPage(.dropBox)
        XCTAssertFalse(mirror.starting)
        state.showPage(.home)
        state.showDetail(.camera)
        state.activateCamera(for: .camera)
        guard callbacks.count == 2 else { return XCTFail("Expected two intentional camera openings") }
        callbacks[0](false)
        XCTAssertTrue(mirror.starting)
        XCTAssertFalse(mirror.permissionDenied)
        state.expanded = false
        callbacks[1](false)
        XCTAssertFalse(mirror.starting)
        XCTAssertNil(mirror.error)
        XCTAssertFalse(mirror.running)
    }

    @MainActor
    func testClosingAndReopeningCameraRejectsAnObsoletePermissionCallback() {
        var callbacks: [@MainActor @Sendable (Bool) -> Void] = []
        let mirror = MirrorSession(authorization: { .notDetermined }, requestAccess: { callbacks.append($0) })
        mirror.start()
        XCTAssertTrue(mirror.starting)
        mirror.stop()
        XCTAssertFalse(mirror.starting)
        mirror.start()
        guard callbacks.count == 2 else { return XCTFail("Expected two permission attempts") }

        callbacks[0](false)
        XCTAssertTrue(mirror.starting)
        XCTAssertNil(mirror.error)

        callbacks[1](false)
        XCTAssertFalse(mirror.starting)
        XCTAssertFalse(mirror.running)
        XCTAssertFalse(mirror.snapshotAvailable)
        XCTAssertNotNil(mirror.error)
    }

    @MainActor
    func testDisablingCameraClosesDirectAndSystemCameraRoutes() {
        let name = "DynamicNotch.CameraRoute." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        let state = DynamicNotchState(defaults: defaults, media: media, agenda: AgendaStore(access: TestAgendaAccess()))
        state.setOnHome(.camera, included: true)
        state.setOnHome(.system, included: true)
        state.expanded = true
        state.showDetail(.camera)
        XCTAssertEqual(state.detail, .camera)
        state.setWidget(.camera, enabled: false)
        XCTAssertEqual(state.route, .home)

        state.setWidget(.camera, enabled: true)
        state.showDetail(.systemCamera)
        XCTAssertEqual(state.detail, .systemCamera)
        state.setWidget(.camera, enabled: false)
        XCTAssertEqual(state.route, .detail(.system))
        state.showDetail(.systemCamera)
        XCTAssertEqual(state.route, .detail(.system))
    }

    @MainActor
    func testHomeCalendarDetailKeepsTheOriginalAgendaFrame() {
        let name = "DynamicNotch.Refinement." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        let state = DynamicNotchState(defaults: defaults, media: media, agenda: AgendaStore(access: TestAgendaAccess()))
        state.setOnHome(.agenda, included: true)
        state.setOnHome(.month, included: true)
        let display = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let camera = NSRect(x: 663.5, y: 950, width: 185, height: 32)
        let layout = DisplayLayout(screenFrame: display, visibleFrame: display, cameraArea: camera, topInset: 32)
        let agendaFrame = layout.frame(for: .expanded(.agenda, nil))
        state.expanded = true
        XCTAssertEqual(NotchPage.allCases, [.home, .dropBox])
        for widget in [DashboardWidget.agenda, .month] {
            state.showCalendarDetail(widget)
            XCTAssertEqual(state.page, .home)
            XCTAssertEqual(state.detail, .calendar)
            XCTAssertEqual(state.frame(in: layout), agendaFrame)
        }
        state.showPage(.dropBox)
        state.showCalendarDetail(.agenda)
        XCTAssertNil(state.detail)
        XCTAssertEqual(state.page, .dropBox)
        state.showPage(.home)
        state.showCalendarDetail(.timer)
        XCTAssertNil(state.detail)
    }

    @MainActor
    func testAgendaSavesOnlyValidDraftsAndKeepsCalendarFailuresVisible() {
        let access = TestAgendaAccess()
        let agenda = AgendaStore(access: access)
        let when = Date.now.addingTimeInterval(3600)
        XCTAssertFalse(agenda.create(title: "  ", start: when, duration: 30))
        XCTAssertFalse(agenda.create(title: "Review", start: when, duration: 4))
        XCTAssertFalse(agenda.create(title: "Review", start: when, duration: 30, calendarID: "readonly"))
        XCTAssertTrue(access.saved.isEmpty)
        access.fail = true
        XCTAssertFalse(agenda.create(title: "Review", start: when, duration: 30))
        XCTAssertNotEqual(agenda.date, when)
        access.fail = false
        XCTAssertTrue(agenda.create(title: " Review ", start: when, duration: 30))
        XCTAssertEqual(access.saved, ["Review"])
        XCTAssertEqual(agenda.date, when)
    }

    @MainActor
    func testLiveTimerSelectionUsesLatestValueBeforePersistence() {
        let name = "DynamicNotch.TimerSelection." + UUID().uuidString
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        let state = DynamicNotchState(defaults: defaults, media: media, agenda: AgendaStore(access: TestAgendaAccess()))
        let previous = defaults.data(forKey: FocusSession.storageKey)
        for minute in [5, 6, 7, 8, 9, 10, 9, 8] {
            state.setTimerMinutes(minute)
            XCTAssertEqual(state.remaining, minute * 60)
            XCTAssertEqual(defaults.data(forKey: FocusSession.storageKey), previous)
        }
        state.toggleTimer()
        XCTAssertEqual(state.duration, 480)
        XCTAssertTrue(state.timerRunning)
        XCTAssertEqual(FocusSession.restore(from: defaults).duration, 480)
        state.cancelTimer()
    }
}

private final class TestAgendaAccess: AgendaCalendarAccess {
    var authorization: EKAuthorizationStatus { .fullAccess }
    var changes: AnyPublisher<Void, Never> { Empty().eraseToAnyPublisher() }
    let defaultCalendarID: String? = "local"
    var saved: [String] = []
    var fail = false

    func calendars() -> [AgendaCalendar] {
        [AgendaCalendar(id: "local", title: "Local", writable: true),
         AgendaCalendar(id: "readonly", title: "Read only", writable: false)]
    }
    func readEvents(from start: Date, to end: Date, calendarID: String) -> [AgendaEvent] { [] }
    func save(title: String, start: Date, duration: Int, allDay: Bool, calendarID: String) throws {
        if fail { throw CocoaError(.fileWriteUnknown) }
        saved.append(title)
    }
    func requestAccess(_ completion: @escaping @Sendable (Bool, (any Error)?) -> Void) { completion(true, nil) }
    func reset() {}
}
