import AppKit
import SwiftUI

enum CalendarSwatch {
    /// AppKit menu items preserve RGB bitmap colors reliably inside native macOS Pickers and Menus.
    static func dotImage(for cgColor: CGColor?, size: CGFloat = 9) -> NSImage {
        let color = cgColor.flatMap { NSColor(cgColor: $0)?.usingColorSpace(.sRGB) }
            ?? NSColor(srgbRed: 0.44, green: 0.68, blue: 1.0, alpha: 1.0)
        let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
            let inset = rect.insetBy(dx: 0.5, dy: 0.5)
            color.setFill()
            NSBezierPath(ovalIn: inset).fill()
            return true
        }
        image.isTemplate = false
        return image
    }
}

struct CalendarCircleButton: View {
    let title: String
    let symbol: String
    var diameter: CGFloat = 20
    var iconSize: CGFloat = 9.5
    var tint: Color = .white.opacity(0.92)
    var fill: Color = CalendarStyle.controlFill
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.notchMotionReduced) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: diameter, height: diameter)
                .background(hovering ? CalendarStyle.controlHover : fill, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : NotchMotion.hover, value: hovering)
        .help(title)
        .accessibilityLabel(title)
    }
}

struct CalendarChevronButton: View {
    let title: String
    let symbol: String
    var size: CGFloat = 20
    var iconSize: CGFloat = 10
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.notchMotionReduced) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(hovering ? .white : .white.opacity(0.72))
                .frame(width: size, height: size)
                .background(hovering ? .white.opacity(0.12) : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : NotchMotion.hover, value: hovering)
        .help(title)
        .accessibilityLabel(title)
    }
}

struct CalendarHeaderView<Trailing: View>: View {
    let date: Date
    var compact = false
    var showBack = false
    var onBack: () -> Void = {}
    var onDateTap: (() -> Void)? = nil
    var showAdd = false
    var onAdd: () -> Void = {}
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        let weekday = CalendarGridMath.weekdayAbbreviation(for: date)
        let day = CalendarGridMath.dayNumber(for: date)

        HStack(spacing: compact ? 4 : 5) {
            if showBack {
                CalendarCircleButton(title: "Back to Home", symbol: "chevron.left",
                                     diameter: 19, iconSize: 9,
                                     fill: .white.opacity(0.10), action: onBack)
                    .padding(.trailing, 1)
            }
            dateLabel(weekday: weekday, day: day)
            if showAdd {
                CalendarCircleButton(title: "New event", symbol: "plus",
                                     diameter: compact ? 17 : 20,
                                     iconSize: compact ? 8.5 : 9.5,
                                     action: onAdd)
                    .padding(.leading, compact ? 1 : 2)
            }
            trailing()
            Spacer(minLength: 0)
        }
        .frame(height: compact ? 19 : 24)
    }

    @ViewBuilder private func dateLabel(weekday: String, day: String) -> some View {
        let text = HStack(spacing: compact ? 3 : 4) {
            Text(weekday)
                .font(.system(size: compact ? 10.5 : 12, weight: .bold))
                .foregroundStyle(CalendarStyle.red)
            Text(day)
                .font(.system(size: compact ? 10.5 : 12, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.96))
        }
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)

        if let onDateTap {
            Button(action: onDateTap) {
                text
                    .padding(.vertical, 1)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open Calendar")
            .accessibilityLabel("\(weekday) \(day). Open Calendar")
        } else {
            text
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
        }
    }
}

struct CalendarEventCard: View {
    let event: AgendaEvent
    let displayDay: Date
    let useCalendarColors: Bool
    let showTimes: Bool
    var compact = false
    var useRing = false
    var onTap: (() -> Void)? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.notchMotionReduced) private var reduceMotion
    @State private var hovering = false

    private var palette: CalendarStyle.EventPalette {
        CalendarStyle.palette(
            for: event.color,
            useCalendarColors: useCalendarColors,
            opaque: reduceTransparency,
            highContrast: contrast == .increased
        )
    }

    private var isAllDay: Bool {
        CalendarGridMath.spansWholeDay(event, on: displayDay)
    }

    private var singleLine: Bool {
        isAllDay || useRing
    }

    private var timeText: String {
        CalendarGridMath.timeLabel(for: event, on: displayDay, compact: compact)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 7 : CalendarStyle.cardCornerRadius, style: .continuous)
        if let onTap, !singleLine, !compact, let link = event.meetingURL {
            HStack(spacing: 0) {
                Button(action: onTap) {
                    timedBody(includeMeetingLink: false)
                }
                .buttonStyle(.plain)
                .help(accessibilityText)
                .accessibilityLabel(accessibilityText)
                Link("Join", destination: link)
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.indicator.opacity(0.45), in: Capsule())
                    .padding(.trailing, 8)
                    .accessibilityLabel("Join \(event.title)")
            }
            .background { cardBackground(shape: shape) }
            .overlay { cardBorder(shape: shape) }
            .clipShape(shape)
            .contentShape(shape)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : NotchMotion.hover, value: hovering)
        } else {
            let card = Group {
                if singleLine {
                    singleLineBody
                } else {
                    timedBody(includeMeetingLink: true)
                }
            }
            .background { cardBackground(shape: shape) }
            .overlay { cardBorder(shape: shape) }
            .clipShape(shape)
            .contentShape(shape)
            .onHover { hovering = $0 }
            .animation(reduceMotion ? nil : NotchMotion.hover, value: hovering)

            if let onTap {
                Button(action: onTap) { card }
                    .buttonStyle(.plain)
                    .help(accessibilityText)
                    .accessibilityLabel(accessibilityText)
            } else {
                card
                    .help(accessibilityText)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(accessibilityText)
            }
        }
    }

    @ViewBuilder private func cardBackground(shape: RoundedRectangle) -> some View {
        ZStack {
            if !reduceTransparency {
                shape.fill(Color.black.opacity(0.32))
            }
            shape.fill(palette.background)
            if hovering {
                shape.fill(.white.opacity(0.055))
            }
        }
    }

    private func cardBorder(shape: RoundedRectangle) -> some View {
        shape.strokeBorder(palette.border, lineWidth: contrast == .increased ? 1 : 0.5)
            .allowsHitTesting(false)
    }

    private func timedBody(includeMeetingLink: Bool) -> some View {
        HStack(spacing: compact ? 6 : 8) {
            Capsule(style: .continuous)
                .fill(palette.indicator)
                .frame(width: CalendarStyle.indicatorWidth)
                .padding(.vertical, compact ? 4 : 5)
            VStack(alignment: .leading, spacing: compact ? 0.5 : 1) {
                Text(event.title)
                    .font(.system(size: compact ? 10.5 : 12, weight: .semibold))
                    .foregroundStyle(palette.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if showTimes {
                    Text(timeText)
                        .font(.system(size: compact ? 9 : 10, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(palette.time)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            if includeMeetingLink, !compact, let link = event.meetingURL {
                Link("Join", destination: link)
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.indicator.opacity(0.45), in: Capsule())
                    .accessibilityLabel("Join \(event.title)")
            }
        }
        .padding(.leading, compact ? 5 : 6)
        .padding(.trailing, compact ? 6 : 9)
        .padding(.vertical, compact ? 4 : 5.5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var singleLineBody: some View {
        HStack(spacing: compact ? 5 : 7) {
            Circle()
                .strokeBorder(palette.indicator, lineWidth: compact ? 1.5 : 1.9)
                .frame(width: compact ? 8.5 : 11.5, height: compact ? 8.5 : 11.5)
                .accessibilityHidden(true)
            Text(event.title)
                .font(.system(size: compact ? 10.5 : 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            if showTimes {
                Text(timeText)
                    .font(.system(size: compact ? 9 : 10.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.60))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, compact ? 6 : 8.5)
        .padding(.vertical, compact ? 4 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var accessibilityText: String {
        var parts = [event.title]
        if showTimes { parts.append(timeText) }
        if !event.calendarName.isEmpty { parts.append(event.calendarName) }
        if let location = event.location, !location.isEmpty { parts.append(location) }
        return parts.joined(separator: ", ")
    }
}

struct CalendarTodayButton: View {
    let visible: Bool
    var compact = false
    let action: () -> Void
    @Environment(\.notchMotionReduced) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Text("Today")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(CalendarStyle.red)
                .padding(.horizontal, 6)
                .frame(height: compact ? 16 : 19)
                .background(CalendarStyle.red.opacity(0.14), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(width: compact ? 40 : 44, alignment: .leading)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .disabled(!visible)
        .accessibilityHidden(!visible)
        .animation(reduceMotion ? nil : NotchMotion.hover, value: visible)
        .help("Jump to Today")
        .accessibilityLabel("Jump to Today")
    }
}

struct CalendarMonthGrid: View {
    let displayedMonth: Date
    let selectedDate: Date
    let eventDays: Set<Date>
    var compact = false
    var showEventDots = true
    var calendarRevision = 0
    let onSelectDate: (Date) -> Void
    let onShiftMonth: (Int) -> Void
    var onJumpToday: (() -> Void)? = nil
    var onMonthTap: (() -> Void)? = nil
    @Namespace private var daySelection
    @Environment(\.notchMotionReduced) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = calendarRevision
        let calendar = Calendar.current
        let columns = CalendarGridMath.weekdayColumns(calendar: calendar)
        let cells = CalendarGridMath.monthCells(for: displayedMonth, calendar: calendar)
        let monthTitle = CalendarGridMath.monthHeaderLabel(for: displayedMonth, calendar: calendar)
        let monthKey = CalendarGridMath.monthKey(for: displayedMonth, calendar: calendar)
        let selectedInDisplayed = calendar.isDate(selectedDate, equalTo: displayedMonth, toGranularity: .month)
        let gridColumns = Array(repeating: GridItem(.flexible(minimum: compact ? 10 : 18), spacing: compact ? 0 : 1), count: max(1, columns.count))
        let rowHeight: CGFloat = compact ? 13.5 : 22.5
        let rowSpacing: CGFloat = compact ? 0 : 1.5
        let pillDiameter: CGFloat = compact ? 13.5 : 19.5
        let chevronSize: CGFloat = compact ? 16 : 19
        let labelWidth: CGFloat = compact ? 46 : 54

        VStack(alignment: .trailing, spacing: compact ? 2 : 5) {
            HStack(spacing: compact ? 2 : 3) {
                if let onJumpToday {
                    CalendarTodayButton(visible: !calendar.isDateInToday(selectedDate) ||
                                        !calendar.isDate(.now, equalTo: displayedMonth, toGranularity: .month),
                                        compact: compact, action: onJumpToday)
                }
                Spacer(minLength: 0)
                CalendarChevronButton(title: "Previous month", symbol: "chevron.left",
                                      size: chevronSize, iconSize: compact ? 8 : 9.5) {
                    onShiftMonth(-1)
                }
                .frame(width: chevronSize, height: chevronSize)
                CalendarChevronButton(title: "Next month", symbol: "chevron.right",
                                      size: chevronSize, iconSize: compact ? 8 : 9.5) {
                    onShiftMonth(1)
                }
                .frame(width: chevronSize, height: chevronSize)
                monthHeading(monthTitle, width: labelWidth, height: compact ? 16 : 24)
            }
            .frame(height: compact ? 16 : 24)

            VStack(spacing: compact ? 1 : 3) {
                LazyVGrid(columns: gridColumns, spacing: 0) {
                    ForEach(columns) { column in
                        Text(column.symbol)
                            .font(.system(size: compact ? 8.5 : 10.5, weight: .semibold))
                            .foregroundStyle(column.isWeekend ? CalendarStyle.weekendHeader : CalendarStyle.weekdayText)
                            .frame(maxWidth: .infinity)
                            .frame(height: compact ? 10.5 : 16)
                            .accessibilityHidden(true)
                    }
                }

                LazyVGrid(columns: gridColumns, spacing: rowSpacing) {
                    ForEach(Array(cells.enumerated()), id: \.offset) { index, cellDate in
                        let colIndex = columns.isEmpty ? 0 : index % columns.count
                        let weekend = CalendarGridMath.isWeekendColumn(colIndex, columns: columns)
                        if let cellDate {
                            let isSelected = calendar.isDate(cellDate, inSameDayAs: selectedDate)
                            let isToday = calendar.isDateInToday(cellDate)
                            let hasEvents = showEventDots && eventDays.contains(calendar.startOfDay(for: cellDate))
                            dayCell(date: cellDate, selected: isSelected, today: isToday,
                                    weekend: weekend, hasEvents: hasEvents,
                                    rowHeight: rowHeight, pillDiameter: pillDiameter,
                                    animateSelection: selectedInDisplayed)
                        } else {
                            Color.clear.frame(height: rowHeight)
                        }
                    }
                }
                .id(monthKey)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.985)))
            }
            .animation(reduceMotion ? nil : NotchMotion.monthSwitch, value: monthKey)
            .animation(reduceMotion ? nil : NotchMotion.selection, value: selectedDate)
        }
    }

    @ViewBuilder private func monthHeading(_ title: String, width: CGFloat, height: CGFloat) -> some View {
        let spokenMonth = displayedMonth.formatted(.dateTime.month(.wide).year())
        let label = Text(title)
            .font(.system(size: compact ? 10.5 : 12, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(CalendarStyle.red)
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .frame(width: width, height: height, alignment: .trailing)

        if let onMonthTap {
            Button(action: onMonthTap) { label.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .help("Open Calendar")
                .accessibilityLabel(spokenMonth)
                .accessibilityHint("Opens Calendar")
        } else {
            label.accessibilityLabel(spokenMonth)
        }
    }

    private func dayCell(date: Date, selected: Bool, today: Bool, weekend: Bool,
                         hasEvents: Bool, rowHeight: CGFloat, pillDiameter: CGFloat,
                         animateSelection: Bool) -> some View {
        let dayString = CalendarGridMath.dayNumber(for: date)
        let textColor: Color = {
            if selected { return .white }
            if today { return CalendarStyle.red }
            return weekend ? CalendarStyle.weekendText : CalendarStyle.weekdayText
        }()

        return Button {
            onSelectDate(date)
        } label: {
            VStack(spacing: compact ? 0 : 0.5) {
                Text(dayString)
                    .font(.system(size: compact ? 8.2 : 11.2, weight: selected || today ? .bold : .medium))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(textColor)
                    .frame(width: compact ? 15.5 : pillDiameter, height: pillDiameter)
                    .background {
                        if selected {
                            Capsule()
                                .fill(CalendarStyle.red)
                                .modifier(SelectedDayGeometry(enabled: animateSelection && !reduceMotion, namespace: daySelection))
                        } else if today {
                            Capsule()
                                .fill(CalendarStyle.red.opacity(reduceTransparency ? 0.24 : 0.14))
                                .overlay {
                                    Capsule().strokeBorder(CalendarStyle.red.opacity(0.60), lineWidth: compact ? 0.8 : 1.0)
                                }
                        }
                    }
                    .overlay(alignment: .bottom) {
                        if hasEvents && !compact {
                            Circle()
                                .fill(selected ? Color.white.opacity(0.92) : CalendarStyle.red.opacity(0.90))
                                .frame(width: 2.5, height: 2.5)
                                .offset(y: selected || today ? 2.5 : 1.0)
                        } else if hasEvents && compact && !selected {
                            Circle()
                                .fill(CalendarStyle.red.opacity(0.88))
                                .frame(width: 1.8, height: 1.8)
                                .offset(y: 2.2)
                        }
                    }
            }
            .frame(maxWidth: .infinity)
            .frame(height: rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(date: .complete, time: .omitted) + (hasEvents ? ", has events" : ""))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct SelectedDayGeometry: ViewModifier {
    let enabled: Bool
    let namespace: Namespace.ID

    func body(content: Content) -> some View {
        if enabled {
            content.matchedGeometryEffect(id: "calendar-selected-day", in: namespace)
        } else {
            content
        }
    }
}

struct CalendarEventDetailView: View {
    let event: AgendaEvent
    let displayDay: Date
    let useCalendarColors: Bool
    let onOpenCalendar: () -> Void

    var body: some View {
        let palette = CalendarStyle.palette(for: event.color, useCalendarColors: useCalendarColors)
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Capsule().fill(palette.indicator).frame(width: 3.5, height: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(event.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                    Text(event.calendarName.isEmpty ? "Calendar" : event.calendarName)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            Label {
                Text(event.start.formatted(date: .abbreviated, time: .omitted) + " · " + CalendarGridMath.timeLabel(for: event, on: displayDay))
            } icon: {
                Image(systemName: "clock")
            }
            .font(.callout)
            if let location = event.location, !location.isEmpty {
                Label(location, systemImage: "mappin.and.ellipse")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                if let link = event.meetingURL {
                    Link(destination: link) {
                        Label("Join Meeting", systemImage: "video.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .tint(palette.indicator)
                }
                Button("Open Calendar", action: onOpenCalendar)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            .padding(.top, 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .preferredColorScheme(.dark)
    }
}

struct CalendarComposerDraft {
    var title = ""
    var date: Date
    var startTime: Date
    var minutes = 30
    var allDay = false
    var calendarID: String
    var error: String?

    @MainActor
    init(agenda: AgendaStore, now: Date = .now, calendar: Calendar = .current) {
        let writable = agenda.calendars.filter(\.writable)
        calendarID = writable.first { $0.id == agenda.calendarID }?.id
            ?? writable.first { $0.id == agenda.defaultCalendarID }?.id
            ?? writable.first?.id ?? ""
        if calendar.isDate(agenda.date, inSameDayAs: now) {
            let minute = calendar.component(.minute, from: now)
            let rounded = ((minute + 14) / 15) * 15
            startTime = calendar.date(bySettingHour: calendar.component(.hour, from: now),
                                      minute: 0, second: 0, of: now)?
                .addingTimeInterval(Double(rounded * 60)) ?? now
            date = now
        } else {
            date = agenda.date
            startTime = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: date) ?? date
        }
    }
}

struct CalendarEventComposer: View {
    @ObservedObject var agenda: AgendaStore
    let cancel: () -> Void
    let saved: () -> Void
    @Binding var draft: CalendarComposerDraft
    let back: () -> Void
    @FocusState private var titleFocused: Bool

    private var writableCalendars: [AgendaCalendar] {
        agenda.calendars.filter(\.writable)
    }

    private var selectedCalendar: AgendaCalendar? {
        writableCalendars.first { $0.id == draft.calendarID }
    }

    private var combinedStart: Date {
        let calendar = Calendar.current
        if draft.allDay { return calendar.startOfDay(for: draft.date) }
        let dayParts = calendar.dateComponents([.year, .month, .day], from: draft.date)
        let timeParts = calendar.dateComponents([.hour, .minute], from: draft.startTime)
        var merged = DateComponents()
        merged.year = dayParts.year
        merged.month = dayParts.month
        merged.day = dayParts.day
        merged.hour = timeParts.hour
        merged.minute = timeParts.minute
        return calendar.date(from: merged) ?? draft.date
    }

    private var validEvent: Bool {
        !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        (draft.allDay || (5...480).contains(draft.minutes)) &&
        writableCalendars.contains { $0.id == draft.calendarID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                CalendarCircleButton(title: "Back to Calendar", symbol: "chevron.left",
                                     diameter: 19, iconSize: 9,
                                     fill: .white.opacity(0.10), action: back)
                Text("NEW EVENT")
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(CalendarStyle.red)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 4)
                if let calendar = selectedCalendar {
                    HStack(spacing: 4) {
                        Circle()
                            .fill(CalendarStyle.swatchColor(for: calendar.color))
                            .frame(width: 7, height: 7)
                        Text(calendar.title)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                    }
                }
            }
            .frame(height: 22)

            ScrollView {
                VStack(alignment: .leading, spacing: 7) {
                    TextField("Event title", text: $draft.title)
                        .textFieldStyle(.roundedBorder)
                        .focused($titleFocused)
                        .onSubmit(saveEvent)
                        .accessibilityLabel("Event title")

                    HStack(spacing: 10) {
                        DatePicker("Date", selection: $draft.date, displayedComponents: .date)
                        if !draft.allDay {
                            DatePicker("Starts", selection: $draft.startTime, displayedComponents: .hourAndMinute)
                        }
                        Spacer(minLength: 0)
                        Toggle("All-day", isOn: $draft.allDay)
                            .toggleStyle(.checkbox)
                            .fixedSize()
                    }

                    HStack(spacing: 10) {
                        if !draft.allDay {
                            Stepper("\(draft.minutes) min", value: $draft.minutes, in: 5...480, step: 5)
                                .fixedSize()
                                .accessibilityLabel("Duration")
                                .accessibilityValue("\(draft.minutes) minutes")
                            let end = combinedStart.addingTimeInterval(Double(draft.minutes * 60))
                            Text("→ " + end.formatted(date: .omitted, time: .shortened))
                                .font(.system(size: 11, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.white.opacity(0.55))
                                .fixedSize()
                        }
                        Spacer(minLength: 0)
                        Picker("Calendar", selection: $draft.calendarID) {
                            if writableCalendars.isEmpty {
                                Text("No writable calendar").tag("")
                            } else {
                                ForEach(writableCalendars) { calendar in
                                    HStack(spacing: 5) {
                                        Image(nsImage: CalendarSwatch.dotImage(for: calendar.color))
                                        Text(calendar.title)
                                    }
                                    .tag(calendar.id)
                                }
                            }
                        }
                        .frame(maxWidth: draft.allDay ? .infinity : 185)
                    }

                    if let error = draft.error {
                        Text(error)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(peach)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .font(.system(size: 11.5))
                .controlSize(.small)
                .padding(.vertical, 1)
                .padding(.horizontal, 1)
            }
            .scrollBounceBehavior(.basedOnSize)

            HStack(spacing: 10) {
                Button(action: saveEvent) {
                    Label("Add to Calendar", systemImage: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 25)
                        .background(validEvent ? CalendarStyle.red : CalendarStyle.red.opacity(0.35), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!validEvent)

                Button("Cancel", action: cancel)
                    .buttonStyle(.borderless)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.76))

                Spacer(minLength: 0)
            }
            .frame(height: 26)
        }
        .onAppear { titleFocused = true }
        .onChange(of: writableCalendars.map(\.id), initial: true) { _, ids in
            if !ids.contains(draft.calendarID) {
                draft.calendarID = agenda.defaultCalendarID.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first ?? ""
            }
        }
    }

    private func saveEvent() {
        guard validEvent else { return }
        if agenda.create(title: draft.title, start: combinedStart, duration: draft.minutes,
                         allDay: draft.allDay, calendarID: draft.calendarID) {
            saved()
        } else {
            draft.error = "Couldn’t save the event. Check the selected calendar."
        }
    }
}

struct CalendarScrollFadeModifier: ViewModifier {
    let active: Bool
    var bottomHeight: CGFloat = 16

    func body(content: Content) -> some View {
        if active {
            content.mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0.45), .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 3)
                    Rectangle().fill(.black)
                    LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: bottomHeight)
                }
            }
        } else {
            content
        }
    }
}

struct CalendarPermissionNotice: View {
    @ObservedObject var agenda: AgendaStore
    var compact = false

    var body: some View {
        let blocked = agenda.status == .denied || agenda.status == .restricted
        if compact {
            VStack(alignment: .leading, spacing: 4) {
                Button(action: agenda.connect) {
                    HStack(spacing: 4) {
                        Text(agenda.requesting ? "Connecting…" : blocked ? "Allow Calendar…" :
                                agenda.requestFailed ? "Retry Calendar…" : "Connect Calendar…")
                            .lineLimit(2)
                        Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .semibold))
                    }
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(CalendarStyle.red)
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(agenda.requesting)
                if blocked {
                    Text("Access is turned off in System Settings.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(muted)
                        .lineLimit(2)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Spacer(minLength: 4)
                Text(blocked ? "Calendar access is off" : agenda.requestFailed ? "Calendar couldn’t connect" : "Show your events")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.95))
                Text(blocked ? "Allow Calendar access in System Settings to display your schedule and calendar colors." :
                        agenda.requestFailed ? "Try connecting again or open Apple Calendar." :
                        "Allow Calendar access to view events in your actual Apple Calendar colors.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.60))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button(action: agenda.connect) {
                        Label(agenda.requesting ? "Waiting…" : blocked ? "Open Settings" :
                                agenda.requestFailed ? "Try again" : "Connect Calendar",
                              systemImage: blocked ? "gearshape" : "calendar.badge.plus")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(CalendarStyle.red, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(agenda.requesting)
                    if agenda.requestFailed || blocked {
                        Button("Open Calendar", action: agenda.openCalendar)
                            .buttonStyle(.borderless)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.76))
                    }
                }
                .padding(.top, 2)
                Spacer(minLength: 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }
}
