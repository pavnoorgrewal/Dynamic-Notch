import AppKit
import SwiftUI

enum CalendarDefaultsKey {
    static let showAllDay = "Notch.calendar.showAllDay"
    static let showTimes = "Notch.calendar.showTimes"
    static let useCalendarColors = "Notch.calendar.useCalendarColors"
    static let hiddenCalendars = "Notch.calendar.hiddenCalendarIDs"
    static let defaultCalendar = "Notch.calendar.defaultCalendarID"
}

enum CalendarStyle {
    /// Apple Calendar dark-mode coral-red accent used for weekdays, month labels, and day selection.
    static let red = Color(red: 1.0, green: 0.345, blue: 0.335)
    static let mutedRed = Color(red: 1.0, green: 0.345, blue: 0.335).opacity(0.60)
    static let fallback = Color(red: 0.44, green: 0.68, blue: 1.0)
    static let weekendText = Color.white.opacity(0.42)
    static let weekendHeader = Color.white.opacity(0.48)
    static let weekdayText = Color.white.opacity(0.95)
    static let controlFill = Color.white.opacity(0.14)
    static let controlHover = Color.white.opacity(0.22)
    static let cardCornerRadius: CGFloat = 8
    static let indicatorWidth: CGFloat = 3

    struct EventPalette: Equatable {
        let indicator: Color
        let title: Color
        let time: Color
        let background: Color
        let border: Color
    }

    static func swatchColor(for cgColor: CGColor?) -> Color {
        guard let cgColor, let rgb = sRGBColor(from: cgColor) else { return fallback }
        return Color(nsColor: rgb)
    }

    static func palette(for cgColor: CGColor?, useCalendarColors: Bool,
                        opaque: Bool = false, highContrast: Bool = false) -> EventPalette {
        let base = (useCalendarColors ? cgColor.flatMap(sRGBColor(from:)) : nil) ?? sRGBFallback
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 1
        base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)

        let isNeutral = saturation < 0.08
        let indicatorSat = isNeutral ? saturation : min(1, max(0.58, saturation))
        let indicatorBri = min(1, max(0.76, brightness))
        let indicatorNS = NSColor(calibratedHue: hue, saturation: indicatorSat, brightness: indicatorBri, alpha: 1)
            .usingColorSpace(.sRGB) ?? base

        // Ensure readable title and time colors against the dark notch surface (~#101116).
        let referenceSurface = (r: 0.063, g: 0.067, b: 0.086)
        let titleTarget = highContrast ? 7.0 : 5.4
        let timeTarget = highContrast ? 4.8 : 4.0

        let titleBase = NSColor(calibratedHue: hue,
                                saturation: isNeutral ? 0 : min(0.74, max(0.40, saturation * 0.88)),
                                brightness: min(1, max(0.84, brightness)),
                                alpha: 1).usingColorSpace(.sRGB) ?? indicatorNS
        let titleNS = lifted(titleBase, towardWhiteUntilContrast: titleTarget, against: referenceSurface)

        let timeBase = NSColor(calibratedHue: hue,
                               saturation: isNeutral ? 0 : min(0.56, max(0.28, saturation * 0.68)),
                               brightness: min(0.90, max(0.68, brightness * 0.88)),
                               alpha: 1).usingColorSpace(.sRGB) ?? titleNS
        let timeNS = lifted(timeBase, towardWhiteUntilContrast: timeTarget, against: referenceSurface)

        let bgBase = NSColor(calibratedHue: hue,
                             saturation: isNeutral ? 0 : min(0.78, max(0.42, saturation)),
                             brightness: opaque ? 0.25 : 0.62,
                             alpha: 1).usingColorSpace(.sRGB) ?? base
        let bgOpacity: Double = opaque ? 1.0 : highContrast ? 0.28 : 0.165
        let borderOpacity: Double = highContrast ? 0.42 : 0.11

        return EventPalette(
            indicator: Color(nsColor: indicatorNS),
            title: Color(nsColor: titleNS),
            time: Color(nsColor: timeNS).opacity(opaque ? 0.92 : 0.84),
            background: Color(nsColor: bgBase).opacity(bgOpacity),
            border: Color(nsColor: indicatorNS).opacity(borderOpacity)
        )
    }

    static func contrastRatio(_ a: (r: Double, g: Double, b: Double),
                              _ b: (r: Double, g: Double, b: Double)) -> Double {
        let la = relativeLuminance(a)
        let lb = relativeLuminance(b)
        return (max(la, lb) + 0.05) / (min(la, lb) + 0.05)
    }

    static func sRGBComponents(of color: Color) -> (r: Double, g: Double, b: Double)? {
        guard let ns = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        return (Double(ns.redComponent), Double(ns.greenComponent), Double(ns.blueComponent))
    }

    private static let sRGBFallback = NSColor(srgbRed: 0.44, green: 0.68, blue: 1.0, alpha: 1.0)

    private static func sRGBColor(from cgColor: CGColor) -> NSColor? {
        NSColor(cgColor: cgColor)?.usingColorSpace(.sRGB)
    }

    private static func relativeLuminance(_ c: (r: Double, g: Double, b: Double)) -> Double {
        func linear(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(c.r) + 0.7152 * linear(c.g) + 0.0722 * linear(c.b)
    }

    private static func lifted(_ color: NSColor, towardWhiteUntilContrast target: Double,
                               against background: (r: Double, g: Double, b: Double)) -> NSColor {
        let r0 = Double(color.redComponent)
        let g0 = Double(color.greenComponent)
        let b0 = Double(color.blueComponent)
        if contrastRatio((r0, g0, b0), background) >= target { return color }
        var step = 0.05
        while step <= 1.0 {
            let candidate = (r0 + (1 - r0) * step, g0 + (1 - g0) * step, b0 + (1 - b0) * step)
            if contrastRatio(candidate, background) >= target {
                return NSColor(srgbRed: candidate.0, green: candidate.1, blue: candidate.2, alpha: 1)
            }
            step += 0.05
        }
        return NSColor(srgbRed: 0.94, green: 0.94, blue: 0.96, alpha: 1)
    }
}

enum CalendarGridMath {
    struct WeekdayColumn: Equatable, Identifiable {
        let id: Int
        let symbol: String
        let weekday: Int
        let isWeekend: Bool
    }

    static func monthStart(for date: Date, calendar: Calendar = .current) -> Date {
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? calendar.startOfDay(for: date)
    }

    static func monthKey(for date: Date, calendar: Calendar = .current) -> String {
        let components = calendar.dateComponents([.year, .month], from: date)
        return "\(components.year ?? 0)-\(components.month ?? 0)"
    }

    /// Always shifts from the 1st of the month so dates like Jan 31 never skip February.
    static func shiftMonth(_ date: Date, by offset: Int, calendar: Calendar = .current) -> Date {
        let start = monthStart(for: date, calendar: calendar)
        return calendar.date(byAdding: .month, value: offset, to: start) ?? start
    }

    static func weekdayColumns(calendar: Calendar = .current) -> [WeekdayColumn] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        let count = symbols.count
        guard count > 0 else { return [] }
        // Determine weekend membership via Calendar's locale-aware isDateInWeekend.
        let anchor = monthStart(for: Date(timeIntervalSinceReferenceDate: 700_000_000), calendar: calendar)
        var weekendWeekdays = Set<Int>()
        for offset in 0..<count {
            if let day = calendar.date(byAdding: .day, value: offset, to: anchor), calendar.isDateInWeekend(day) {
                weekendWeekdays.insert(calendar.component(.weekday, from: day))
            }
        }
        return (0..<count).map { index in
            let zeroBased = (index + calendar.firstWeekday - 1) % count
            let weekdayNumber = zeroBased + 1
            return WeekdayColumn(
                id: index,
                symbol: symbols[zeroBased],
                weekday: weekdayNumber,
                isWeekend: weekendWeekdays.contains(weekdayNumber)
            )
        }
    }

    static func isWeekendColumn(_ index: Int, columns: [WeekdayColumn]) -> Bool {
        columns.indices.contains(index) ? columns[index].isWeekend : false
    }

    /// Always returns 42 slots (6 weeks × 7 columns) so panel height stays constant across months.
    static func monthCells(for displayedMonth: Date, calendar: Calendar = .current) -> [Date?] {
        let start = monthStart(for: displayedMonth, calendar: calendar)
        guard let range = calendar.range(of: .day, in: .month, for: start) else { return Array(repeating: nil, count: 42) }
        let weekLength = calendar.veryShortStandaloneWeekdaySymbols.count
        guard weekLength > 0 else { return [] }
        let firstWeekdayOfMonth = calendar.component(.weekday, from: start)
        let leading = (firstWeekdayOfMonth - calendar.firstWeekday + weekLength) % weekLength
        let dates: [Date?] = (0..<range.count).map { calendar.date(byAdding: .day, value: $0, to: start) }
        let total = max(6 * weekLength, leading + dates.count)
        let trailing = max(0, total - leading - dates.count)
        return Array(repeating: nil, count: leading) + dates + Array(repeating: nil, count: trailing)
    }

    /// Consistent month and two-digit year format across all months so header width stays stable.
    static func monthHeaderLabel(for displayedMonth: Date,
                                 calendar: Calendar = .current, locale: Locale = .current) -> String {
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated).locale(locale)
        let monthText = displayedMonth.formatted(style)
            .uppercased(with: locale)
            .replacingOccurrences(of: ".", with: "")
        let year = calendar.component(.year, from: displayedMonth) % 100
        return "\(monthText) \(String(format: "%02d", year))"
    }

    static func weekdayAbbreviation(for date: Date, calendar: Calendar = .current, locale: Locale = .current) -> String {
        let style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).locale(locale)
        return date.formatted(style)
            .uppercased(with: locale)
            .replacingOccurrences(of: ".", with: "")
    }

    static func dayNumber(for date: Date, calendar: Calendar = .current) -> String {
        String(calendar.component(.day, from: date))
    }

    static func sortEvents(_ events: [AgendaEvent]) -> [AgendaEvent] {
        events.sorted { lhs, rhs in
            if lhs.allDay != rhs.allDay { return lhs.allDay }
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            if lhs.end != rhs.end { return lhs.end < rhs.end }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    static func spansWholeDay(_ event: AgendaEvent, on day: Date, calendar: Calendar = .current) -> Bool {
        if event.allDay { return true }
        let startOfDay = calendar.startOfDay(for: day)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else { return false }
        return event.start <= startOfDay && event.end >= nextDay
    }

    static func timeLabel(for event: AgendaEvent, on day: Date, calendar: Calendar = .current,
                          locale: Locale = .current) -> String {
        if spansWholeDay(event, on: day, calendar: calendar) { return "All day" }
        let startOfDay = calendar.startOfDay(for: day)
        guard let nextDay = calendar.date(byAdding: .day, value: 1, to: startOfDay) else {
            return event.timeLabel
        }
        let format = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).hour().minute().locale(locale)
        let startedEarlier = event.start < startOfDay
        let endsLater = event.end > nextDay
        if startedEarlier {
            return "Until \(event.end.formatted(format))"
        }
        if endsLater {
            return "Starts \(event.start.formatted(format))"
        }
        return "\(event.start.formatted(format)) – \(event.end.formatted(format))"
    }

    static func compactTimeLabel(for event: AgendaEvent, relativeTo referenceDay: Date,
                                 calendar: Calendar = .current, locale: Locale = .current) -> String {
        if event.allDay { return "All day" }
        let timeFormat = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).hour().minute().locale(locale)
        let sameDay = calendar.isDate(event.start, inSameDayAs: referenceDay)
        if sameDay { return event.start.formatted(timeFormat) }
        let dayFormat = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).locale(locale)
        return "\(event.start.formatted(dayFormat)) \(event.start.formatted(timeFormat))"
    }

    static func eventDays(in month: Date, events: [AgendaEvent], calendar: Calendar = .current) -> Set<Date> {
        let start = monthStart(for: month, calendar: calendar)
        guard let interval = calendar.dateInterval(of: .month, for: start) else { return [] }
        var days = Set<Date>()
        for event in events {
            let clampedStart = max(event.start, interval.start)
            var day = calendar.startOfDay(for: clampedStart)
            let clampedEnd = min(event.end, interval.end)
            if event.start == event.end && event.start >= interval.start && event.start < interval.end {
                days.insert(calendar.startOfDay(for: event.start))
                continue
            }
            while day < clampedEnd {
                days.insert(day)
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }
        return days
    }
}
