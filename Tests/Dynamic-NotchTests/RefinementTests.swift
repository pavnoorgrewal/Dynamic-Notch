import AppKit
import Combine
import EventKit
import XCTest
@testable import DynamicNotch

final class RefinementTests: XCTestCase {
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
