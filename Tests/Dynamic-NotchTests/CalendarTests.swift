import AppKit
import Combine
import EventKit
import SwiftUI
import XCTest
@testable import DynamicNotch

final class CalendarTests: XCTestCase {
    @MainActor func testSelectedDayRetainsOverlappingEventsAndSeparateOccurrences() throws {
        let suite = "DynamicNotch.CalendarOccurrences." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: .now)
        let tomorrow = try XCTUnwrap(calendar.date(byAdding: .day, value: 1, to: day))
        let dayAfter = try XCTUnwrap(calendar.date(byAdding: .day, value: 2, to: day))
        let previous = try XCTUnwrap(calendar.date(byAdding: .day, value: -1, to: day))
        let longTitle = Array(repeating: "Recurring review with the editorial and production teams", count: 7)
            .joined(separator: " ")
        let first = day.addingTimeInterval(3600)
        let second = tomorrow.addingTimeInterval(3600)
        let access = FakeCalendarAccess()
        access.events = [
            .init(id: "multiday", title: "Conference", start: previous, end: dayAfter, allDay: true, meetingURL: nil),
            .init(id: "recurrence|1", title: longTitle, start: first, end: first.addingTimeInterval(3600),
                  allDay: false, meetingURL: nil),
            .init(id: "overlap", title: "Overlapping appointment", start: first.addingTimeInterval(600),
                  end: first.addingTimeInterval(2700), allDay: false, meetingURL: nil),
            .init(id: "recurrence|2", title: longTitle, start: second, end: second.addingTimeInterval(3600),
                  allDay: false, meetingURL: nil)
        ]
        let store = AgendaStore(access: access, defaults: defaults)
        store.selectDate(tomorrow)
        XCTAssertEqual(store.events.map(\.id), ["multiday", "recurrence|2"])
        store.goToToday()
        XCTAssertEqual(store.events.map(\.id), ["multiday", "recurrence|1", "overlap"])
        XCTAssertEqual(store.events[1].title, longTitle)
        XCTAssertTrue(store.create(title: longTitle, start: second, duration: 55, calendarID: "personal"))
        XCTAssertEqual(store.events.first(where: { $0.calendarID == "personal" })?.title, longTitle)
        XCTAssertEqual(store.events.first(where: { $0.calendarID == "personal" })?.color, NSColor.systemPurple.cgColor)
    }

    func testMonthShiftAndGridStayFixedAtSixRowsAcrossYearBoundaries() {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = TimeZone(secondsFromGMT: 0)!
        gregorian.firstWeekday = 2 // Monday

        let jan31 = gregorian.date(from: DateComponents(year: 2026, month: 1, day: 31))!
        let feb = CalendarGridMath.shiftMonth(jan31, by: 1, calendar: gregorian)
        XCTAssertEqual(gregorian.component(.year, from: feb), 2026)
        XCTAssertEqual(gregorian.component(.month, from: feb), 2)
        XCTAssertEqual(gregorian.component(.day, from: feb), 1)

        let dec = gregorian.date(from: DateComponents(year: 2026, month: 12, day: 15))!
        let janNext = CalendarGridMath.shiftMonth(dec, by: 1, calendar: gregorian)
        XCTAssertEqual(gregorian.component(.year, from: janNext), 2027)
        XCTAssertEqual(gregorian.component(.month, from: janNext), 1)

        let jan2026 = CalendarGridMath.shiftMonth(dec, by: -11, calendar: gregorian)
        XCTAssertEqual(gregorian.component(.year, from: jan2026), 2026)
        XCTAssertEqual(gregorian.component(.month, from: jan2026), 1)

        for month in 1...12 {
            let date = gregorian.date(from: DateComponents(year: 2026, month: month, day: 10))!
            let cells = CalendarGridMath.monthCells(for: date, calendar: gregorian)
            XCTAssertEqual(cells.count, 42)
            let actualDays = cells.compactMap { $0 }.count
            XCTAssertEqual(actualDays, gregorian.range(of: .day, in: .month, for: date)?.count)
        }
    }

    func testLocaleFirstWeekdayAndConsistentMonthYearLabels() {
        var mondayCal = Calendar(identifier: .gregorian)
        mondayCal.timeZone = TimeZone(secondsFromGMT: 0)!
        mondayCal.firstWeekday = 2

        let mondayCols = CalendarGridMath.weekdayColumns(calendar: mondayCal)
        XCTAssertEqual(mondayCols.first?.weekday, 2) // Monday
        XCTAssertTrue(mondayCols[5].isWeekend)
        XCTAssertTrue(mondayCols[6].isWeekend)
        XCTAssertFalse(mondayCols[0].isWeekend)

        var sundayCal = Calendar(identifier: .gregorian)
        sundayCal.timeZone = TimeZone(secondsFromGMT: 0)!
        sundayCal.firstWeekday = 1

        let sundayCols = CalendarGridMath.weekdayColumns(calendar: sundayCal)
        XCTAssertEqual(sundayCols.first?.weekday, 1) // Sunday
        XCTAssertTrue(sundayCols[0].isWeekend)
        XCTAssertTrue(sundayCols[6].isWeekend)

        let dec26 = mondayCal.date(from: DateComponents(year: 2026, month: 12, day: 1))!
        let jan27 = mondayCal.date(from: DateComponents(year: 2027, month: 1, day: 1))!
        let feb28 = mondayCal.date(from: DateComponents(year: 2028, month: 2, day: 1))!
        XCTAssertEqual(CalendarGridMath.monthHeaderLabel(for: dec26, calendar: mondayCal, locale: Locale(identifier: "en_US")), "DEC 26")
        XCTAssertEqual(CalendarGridMath.monthHeaderLabel(for: jan27, calendar: mondayCal, locale: Locale(identifier: "en_US")), "JAN 27")
        XCTAssertEqual(CalendarGridMath.monthHeaderLabel(for: feb28, calendar: mondayCal, locale: Locale(identifier: "en_US")), "FEB 28")
        // Leap-year February still uses a fixed 42-cell grid with 29 valid days.
        let feb28Cells = CalendarGridMath.monthCells(for: feb28, calendar: mondayCal)
        XCTAssertEqual(feb28Cells.count, 42)
        XCTAssertEqual(feb28Cells.compactMap { $0 }.count, 29)
    }

    func testEventSortingMultiDayLabelsAndMonthDots() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = cal.date(from: DateComponents(year: 2026, month: 11, day: 25))!
        let t1500 = cal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 15, minute: 0))!
        let t1545 = cal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 15, minute: 45))!
        let t0900 = cal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 9, minute: 0))!
        let t1000 = cal.date(from: DateComponents(year: 2026, month: 11, day: 25, hour: 10, minute: 0))!
        let prevDay = cal.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 22, minute: 0))!
        let nextDay = cal.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 2, minute: 0))!
        let midnightEnd = cal.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 0, minute: 0))!

        let late = AgendaEvent(id: "late", title: "Late", start: t1500, end: t1545, allDay: false, meetingURL: nil)
        let early = AgendaEvent(id: "early", title: "Early", start: t0900, end: t1000, allDay: false, meetingURL: nil)
        let allDay = AgendaEvent(id: "all", title: "Conference", start: day, end: cal.date(byAdding: .day, value: 1, to: day)!, allDay: true, meetingURL: nil)
        let multiEnd = AgendaEvent(id: "multi", title: "Overnight", start: prevDay, end: t1000, allDay: false, meetingURL: nil)
        let multiSpan = AgendaEvent(id: "span", title: "Retreat", start: prevDay, end: nextDay, allDay: false, meetingURL: nil)
        let endMidnight = AgendaEvent(id: "mid", title: "Night", start: t1500, end: midnightEnd, allDay: false, meetingURL: nil)

        let sorted = CalendarGridMath.sortEvents([late, early, allDay])
        XCTAssertEqual(sorted.map(\.id), ["all", "early", "late"])

        XCTAssertEqual(CalendarGridMath.timeLabel(for: allDay, on: day, calendar: cal), "All day")
        XCTAssertTrue(CalendarGridMath.timeLabel(for: multiEnd, on: day, calendar: cal).hasPrefix("Until "))
        XCTAssertEqual(CalendarGridMath.timeLabel(for: multiSpan, on: day, calendar: cal), "All day")

        let dots = CalendarGridMath.eventDays(in: day, events: [endMidnight], calendar: cal)
        XCTAssertTrue(dots.contains(cal.startOfDay(for: day)))
        XCTAssertFalse(dots.contains(cal.startOfDay(for: midnightEnd)))
    }

    func testEventPaletteGuaranteesContrastForExtremeCalendarColors() throws {
        let darkSurface = (r: 0.063, g: 0.067, b: 0.086)
        let extremeColors: [CGColor] = [
            NSColor(srgbRed: 0.02, green: 0.03, blue: 0.08, alpha: 1).cgColor,
            NSColor(srgbRed: 0.12, green: 0.05, blue: 0.02, alpha: 1).cgColor,
            NSColor(srgbRed: 0.0, green: 0.48, blue: 1.0, alpha: 1).cgColor,
            NSColor(srgbRed: 0.69, green: 0.32, blue: 0.87, alpha: 1).cgColor,
            NSColor(srgbRed: 1.0, green: 0.62, blue: 0.04, alpha: 1).cgColor,
            NSColor(srgbRed: 0.19, green: 0.82, blue: 0.35, alpha: 1).cgColor,
            NSColor(white: 0.1, alpha: 1).cgColor
        ]

        for cg in extremeColors {
            let palette = CalendarStyle.palette(for: cg, useCalendarColors: true)
            let titleRGB = try XCTUnwrap(CalendarStyle.sRGBComponents(of: palette.title))
            XCTAssertGreaterThanOrEqual(CalendarStyle.contrastRatio(titleRGB, darkSurface), 5.2)
        }

        let disabled = CalendarStyle.palette(for: extremeColors[4], useCalendarColors: false)
        let nilFallback = CalendarStyle.palette(for: nil, useCalendarColors: true)
        XCTAssertEqual(disabled, nilFallback)
    }

    @MainActor
    func testAgendaStoreSeparatesDisplayedMonthCachesAndReflectsCalendarUpdates() throws {
        let suite = "DynamicNotch.CalendarTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let access = FakeCalendarAccess()
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let noon = cal.date(byAdding: .hour, value: 12, to: today)!
        let nextMonthDay = cal.date(byAdding: .month, value: 1, to: noon)!
        access.events = [
            AgendaEvent(id: "e1", title: "Design sync", start: noon, end: noon.addingTimeInterval(2700),
                        allDay: false, meetingURL: nil, color: NSColor.systemPurple.cgColor,
                        calendarName: "Personal", calendarID: "personal"),
            AgendaEvent(id: "e2", title: "Holiday", start: today, end: cal.date(byAdding: .day, value: 1, to: today)!,
                        allDay: true, meetingURL: nil, color: NSColor.systemGreen.cgColor,
                        calendarName: "Family", calendarID: "family"),
            AgendaEvent(id: "e3", title: "Next month review", start: nextMonthDay, end: nextMonthDay.addingTimeInterval(3600),
                        allDay: false, meetingURL: nil, color: NSColor.systemBlue.cgColor,
                        calendarName: "Work", calendarID: "work")
        ]

        let store = AgendaStore(access: access, defaults: defaults)
        XCTAssertEqual(store.events.map(\.id), ["e2", "e1"])
        let initialReads = access.readCount

        // Clicking another day in the same month hits the cache.
        if let sameMonthDay = cal.date(byAdding: .day, value: today == cal.startOfDay(for: CalendarGridMath.monthStart(for: today)) ? 2 : -1, to: today),
           cal.isDate(sameMonthDay, equalTo: today, toGranularity: .month) {
            store.selectDate(sameMonthDay)
            XCTAssertEqual(access.readCount, initialReads)
        }
        store.selectDate(today)

        // Shifting displayed month preserves selected date and updates eventDays for the new month.
        store.shiftMonth(1)
        XCTAssertTrue(cal.isDate(store.date, inSameDayAs: today))
        XCTAssertFalse(cal.isDate(store.displayedMonth, equalTo: today, toGranularity: .month))
        XCTAssertTrue(store.eventDays.contains(cal.startOfDay(for: nextMonthDay)))
        XCTAssertEqual(store.events.map(\.id), ["e2", "e1"])

        // Hiding all-day events filters immediately.
        store.showAllDayEvents = false
        XCTAssertEqual(store.events.map(\.id), ["e1"])
        store.showAllDayEvents = true
        XCTAssertEqual(store.events.map(\.id), ["e2", "e1"])

        // Hiding a calendar filters immediately.
        store.setCalendarVisible("personal", visible: false)
        XCTAssertEqual(store.events.map(\.id), ["e2"])
        store.setCalendarVisible("personal", visible: true)

        // Preferred default calendar overrides system default when writable.
        store.preferredDefaultCalendarID = "personal"
        XCTAssertEqual(store.defaultCalendarID, "personal")
        store.preferredDefaultCalendarID = "readonly"
        XCTAssertEqual(store.defaultCalendarID, "work")

        // Creating an event adds it with the calendar's actual color and updates date/month.
        XCTAssertTrue(store.create(title: "Demo day", start: nextMonthDay, duration: 45, calendarID: "personal"))
        XCTAssertTrue(cal.isDate(store.date, inSameDayAs: nextMonthDay))
        XCTAssertTrue(cal.isDate(store.displayedMonth, equalTo: nextMonthDay, toGranularity: .month))
        let created = try XCTUnwrap(store.events.first { $0.title == "Demo day" })
        XCTAssertEqual(created.calendarID, "personal")
        XCTAssertEqual(created.color, NSColor.systemPurple.cgColor)

        // Store change notification refreshes updated calendar colors.
        let updatedColor = NSColor.systemOrange.cgColor
        access.calendarColors["personal"] = updatedColor
        access.events = access.events.map { event in
            var copy = event
            if copy.calendarID == "personal" { copy.color = updatedColor }
            return copy
        }
        let refreshed = expectation(description: "Store change refreshed color")
        let cancellable = store.$events.dropFirst().sink { events in
            if events.first(where: { $0.title == "Demo day" })?.color == updatedColor {
                refreshed.fulfill()
            }
        }
        access.changeSubject.send()
        wait(for: [refreshed], timeout: 2.0)
        cancellable.cancel()

        // Permission denied clears events and exposes denied state.
        access.auth = .denied
        store.reload(force: true)
        XCTAssertFalse(store.connected)
        XCTAssertEqual(store.status, .denied)
        XCTAssertTrue(store.events.isEmpty)
        XCTAssertTrue(store.calendars.isEmpty)
    }

    @MainActor
    func testCalendarSettingsArchiveRoundTripAndDropsRetiredKeys() throws {
        let suite = "DynamicNotch.CalendarArchive." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let media = MediaStore(defaults: defaults, running: { _ in false }, run: { _ in (0, "") },
                               musicCover: { _ in nil }, polls: false)
        let access = FakeCalendarAccess()
        let state = DynamicNotchState(defaults: defaults, media: media, agenda: AgendaStore(access: access, defaults: defaults))
        state.agenda.showAllDayEvents = false
        state.agenda.showEventTimes = false
        state.agenda.useCalendarColors = false

        let archive = SettingsArchive.capture(state)
        SettingsArchive().apply(to: state)
        XCTAssertTrue(state.agenda.showAllDayEvents)
        XCTAssertTrue(state.agenda.useCalendarColors)

        // Legacy archives containing retired showMonth/showWeekNumbers remain importable.
        var legacyArchive = archive
        legacyArchive.values["Notch.calendar.showMonth"] = .flag(false)
        legacyArchive.values["Notch.calendar.showWeekNumbers"] = .flag(true)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: url) }
        try JSONEncoder().encode(legacyArchive).write(to: url)
        try SettingsArchive.read(url).apply(to: state)
        XCTAssertFalse(state.agenda.showAllDayEvents)
        XCTAssertFalse(state.agenda.showEventTimes)
        XCTAssertFalse(state.agenda.useCalendarColors)
    }

    func testUnifiedCalendarMigrationAndMotionProfiles() throws {
        XCTAssertFalse(DashboardWidget.visibleCases.contains(.month))
        XCTAssertEqual(DashboardWidget.visibleCases.filter { $0.title == "Calendar" }.count, 1)

        // Layout with both Agenda and Month migrates to ONE unified Calendar keeping the wider size.
        let both = HomeLayout(name: "Old", columns: [
            [.init(widget: .media, size: .regular)],
            [.init(widget: .agenda, size: .regular)],
            [.init(widget: .month, size: .wide)],
            [.init(widget: .timer, size: .regular)]
        ])
        let bothData = try JSONEncoder().encode(HomeLayouts(layouts: [both], selected: both.id))
        let migratedBoth = HomeLayouts.load(bothData, legacy: .standard)
        XCTAssertEqual(migratedBoth.current.tiles.map(\.widget), [.media, .agenda, .timer])
        XCTAssertEqual(migratedBoth.current.tiles[1].size, .wide)

        // Layout with ONLY Month migrates in-place to unified Calendar.
        let onlyMonth = HomeLayout(name: "Month Only", columns: [
            [.init(widget: .month, size: .regular)],
            [.init(widget: .timer, size: .regular)]
        ])
        let monthData = try JSONEncoder().encode(HomeLayouts(layouts: [onlyMonth], selected: onlyMonth.id))
        let migratedMonth = HomeLayouts.load(monthData, legacy: .standard)
        XCTAssertEqual(migratedMonth.current.tiles.map(\.widget), [.agenda, .timer])

        // Transition resolver maps every major notch transition cleanly.
        XCTAssertEqual(NotchMotion.transition(from: .idle, to: .hover(.otherwise)), .hoverEnter)
        XCTAssertEqual(NotchMotion.transition(from: .hover(.otherwise), to: .idle), .hoverExit)
        XCTAssertEqual(NotchMotion.transition(from: .compact(.playback), to: .mediaPreview), .previewEnter)
        XCTAssertEqual(NotchMotion.transition(from: .mediaPreview, to: .compact(.playback)), .previewExit)
        XCTAssertEqual(NotchMotion.transition(from: .idle, to: .expanded(.today, nil)), .expand)
        XCTAssertEqual(NotchMotion.transition(from: .expanded(.today, nil), to: .idle), .collapse)
        XCTAssertEqual(NotchMotion.transition(from: .expanded(.today, nil), to: .expanded(.shelf, nil)), .routeSwitch)
        XCTAssertEqual(NotchMotion.transition(from: .expanded(.today, nil), to: .expanded(.agenda, nil)), .calendarExpand)

        // Verify exact settle timing and monotonic width during metadata reveal.
        let idleRect = CGRect(x: 650, y: 950, width: 200, height: 32)
        let expandedRect = CGRect(x: 420, y: 790, width: 660, height: 192)
        let expand = NotchFrameMotion(from: idleRect, to: expandedRect, at: 0, kind: .expand)
        XCTAssertFalse(expand.sample(at: 0.12).settled)
        let almost = expand.sample(at: 0.40).frame.height - idleRect.height
        XCTAssertGreaterThanOrEqual(almost / (expandedRect.height - idleRect.height), 0.98)
        XCTAssertTrue(expand.sample(at: 0.72).settled)
        XCTAssertEqual(expand.sample(at: 0.72).frame, expandedRect)

        // Drop Box outer dimensions stay identical to Productivity Home and minimum Drop Box floor.
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let camera = CGRect(x: 663.5, y: 950, width: 185, height: 32)
        let layout = DisplayLayout(screenFrame: screen, visibleFrame: screen, cameraArea: camera, topInset: 32)
        let minEmpty = layout.frame(for: .expanded(.shelf, nil), homeWidth: 150, homeHeight: 44, dropBoxHasFiles: false)
        XCTAssertEqual(minEmpty.size, CGSize(width: 401, height: 186))
        let prodHome = layout.frame(for: .expanded(.today, nil), homeWidth: 764, homeHeight: 110)
        let prodShelf = layout.frame(for: .expanded(.shelf, nil), homeWidth: 764, homeHeight: 110, dropBoxHasFiles: false)
        XCTAssertEqual(prodShelf, prodHome)
    }
}

private final class FakeCalendarAccess: AgendaCalendarAccess {
    var auth: EKAuthorizationStatus = .fullAccess
    var authorization: EKAuthorizationStatus { auth }
    let changeSubject = PassthroughSubject<Void, Never>()
    var changes: AnyPublisher<Void, Never> { changeSubject.eraseToAnyPublisher() }
    var defaultCalendarID: String? { "work" }
    var calendarColors: [String: CGColor] = [
        "work": NSColor.systemBlue.cgColor,
        "personal": NSColor.systemPurple.cgColor,
        "family": NSColor.systemGreen.cgColor,
        "readonly": NSColor.systemGray.cgColor
    ]
    var events: [AgendaEvent] = []
    var readCount = 0

    func calendars() -> [AgendaCalendar] {
        [
            AgendaCalendar(id: "work", title: "Work", writable: true, color: calendarColors["work"]),
            AgendaCalendar(id: "personal", title: "Personal", writable: true, color: calendarColors["personal"]),
            AgendaCalendar(id: "family", title: "Family", writable: true, color: calendarColors["family"]),
            AgendaCalendar(id: "readonly", title: "Read only", writable: false, color: calendarColors["readonly"])
        ]
    }

    func readEvents(from start: Date, to end: Date, calendarID: String) -> [AgendaEvent] {
        readCount += 1
        return events.filter { event in
            let overlaps = event.start < end && event.end > start
            let matches = calendarID.isEmpty || event.calendarID == calendarID
            return overlaps && matches
        }
    }

    func save(title: String, start: Date, duration: Int, allDay: Bool, calendarID: String) throws {
        events.append(AgendaEvent(
            id: UUID().uuidString,
            title: title,
            start: start,
            end: allDay ? Calendar.current.date(byAdding: .day, value: 1, to: start)! : start.addingTimeInterval(Double(duration * 60)),
            allDay: allDay,
            meetingURL: nil,
            color: calendarColors[calendarID],
            calendarName: calendarID.capitalized,
            calendarID: calendarID
        ))
    }

    func requestAccess(_ completion: @escaping @Sendable (Bool, (any Error)?) -> Void) { completion(true, nil) }
    func reset() {}
}
