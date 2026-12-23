import AppKit
import SwiftUI
import Quartz
import QuickLookThumbnailing
import UniformTypeIdentifiers

enum ShelfMetrics {
    static let header: CGFloat = 28
    static let gap: CGFloat = 6
    static let empty: CGFloat = 69
    static let filled: CGFloat = 103

    static func contentHeight(hasFiles: Bool) -> CGFloat { header + gap + (hasFiles ? filled : empty) }
}

struct ShelfView: View {
    @ObservedObject var state: CoveState
    @Environment(\.notchMotionReduced) private var reduceMotion
    @State private var confirmClear = false

    private var targeted: Bool { state.fileDragTargeted || state.shelfDropTargeted }

    private var instruction: String {
        if targeted { return "Release to add to Drop Box" }
        return state.shelfMessage ?? state.shelfReceipt ?? ""
    }

    var body: some View {
        VStack(spacing: ShelfMetrics.gap) {
            PanelHeader(tab: .shelf) {
                if !state.files.isEmpty {
                    Text(state.files.count.formatted()).font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(muted)
                        .accessibilityLabel("\(state.files.count) items")
                    Menu {
                        Button("Clear Drop Box…", role: .destructive) { confirmClear = true }
                    } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Drop Box actions") }
                        .menuStyle(.borderlessButton).fixedSize()
                }
            }
            .frame(height: ShelfMetrics.header)
            dropArea
                .padding(.bottom, 8)
        }
        .confirmationDialog("Clear Drop Box references?", isPresented: $confirmClear) {
            Button("Clear Drop Box", role: .destructive, action: state.clearShelf)
        }
    }

    private var dropArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.files.isEmpty {
                VStack(spacing: 4) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 21, weight: .regular)).foregroundStyle(accent)
                        .accessibilityHidden(true)
                    Text(targeted ? "Release to add files" : "Drop files here")
                        .font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(state.shelfMessage ?? "Drag them back out when you need them.")
                        .font(.system(size: 10)).foregroundStyle(muted).lineLimit(1)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 7)], spacing: 7) {
                        ForEach(state.files) { file in
                            ShelfFileRow(file: file) { state.removeFile(file) }
                                .transition(.opacity.combined(with: .offset(y: 4)))
                        }
                    }
                    .padding(1)
                }
                if !instruction.isEmpty {
                    Label(instruction, systemImage: targeted ? "tray.and.arrow.down" : state.shelfReceipt != nil ? "checkmark.circle" : "tray")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(state.shelfMessage == nil ? muted : peach)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(targeted ? accent.opacity(0.075) : NotchDesign.card,
                    in: RoundedRectangle(cornerRadius: NotchDesign.cardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: NotchDesign.cardRadius)
                .strokeBorder(accent.opacity(targeted ? 0.54 : state.files.isEmpty ? 0.16 : 0), style: StrokeStyle(dash: targeted ? [] : [4, 4]))
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : NotchMotion.route, value: state.files.map(\.id))
        .animation(reduceMotion ? nil : NotchMotion.selection, value: targeted)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: state.shelfReceipt)
        .contentShape(RoundedRectangle(cornerRadius: 13))
        .onDrop(of: [.fileURL, .url], isTargeted: $state.shelfDropTargeted, perform: state.acceptFiles)
    }
}

private struct ShelfFileRow: View {
    let file: ShelfFile
    let remove: () -> Void
    @State private var resolvedURL: URL?
    @State private var thumbnail: NSImage?
    @State private var hovered = false
    @Environment(\.notchMotionReduced) private var reducedMotion

    var body: some View {
        let url = resolvedURL ?? file.originalURL
        VStack(spacing: 5) {
            Group {
                if let thumbnail { Image(nsImage: thumbnail).resizable().scaledToFit() }
                else {
                    Image(systemName: url.isFileURL ? "doc" : "link")
                        .font(.system(size: 19, weight: .medium)).foregroundStyle(accent)
                }
            }
            .frame(width: 34, height: 34)
            .accessibilityHidden(true)
            Text(url.isFileURL ? url.lastPathComponent : url.host ?? url.absoluteString)
                .font(.system(size: 10, weight: .medium))
                .lineLimit(1).truncationMode(.middle)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 66)
        .background(.white.opacity(hovered ? 0.11 : 0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 10))
        .onHover { hovered = $0 }
        .animation(reducedMotion ? nil : .easeOut(duration: 0.12), value: hovered)
        .task(id: file.id) {
            let url = file.url
            resolvedURL = url
            guard url.isFileURL else { return }
            thumbnail = NSWorkspace.shared.icon(forFile: url.path)
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 44, height: 44),
                                                       scale: NSScreen.main?.backingScaleFactor ?? 2,
                                                       representationTypes: .thumbnail)
            if let preview = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request),
               !Task.isCancelled {
                thumbnail = preview.nsImage
            }
        }
        .onDrag { NSItemProvider(object: url as NSURL) }
        .contextMenu {
            if url.isFileURL {
                Button("Quick Look") { ShelfPreview.shared.open(url) }
                Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } else {
                Button("Open Link") { NSWorkspace.shared.open(url) }
            }
            ShareLink(item: url)
            Button("Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([url as NSURL])
            }
            Divider()
            Button("Remove from Drop Box", action: remove)
        }
        .accessibilityAction(named: "Remove from Drop Box", remove)
        .help(url.isFileURL ? url.lastPathComponent : url.absoluteString)
    }
}

@MainActor
private final class ShelfPreview {
    static let shared = ShelfPreview()
    var window: NSWindow?

    func open(_ url: URL) {
        guard FileManager.default.fileExists(atPath: url.path),
              let preview = QLPreviewView(frame: NSRect(x: 0, y: 0, width: 670, height: 440), style: .normal) else { return }
        window?.close()
        let window = NSWindow(contentRect: preview.frame, styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = url.lastPathComponent
        window.isReleasedWhenClosed = false
        window.contentView = preview
        preview.previewItem = url as NSURL
        self.window = window
        window.center()
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }
}

struct AgendaView: View {
    @ObservedObject var agenda: AgendaStore
    var title = "Agenda"
    var goBack: () -> Void = {}
    @State private var composing = false
    @State private var eventTitle = ""
    @State private var eventStart = Date()
    @State private var eventMinutes = 30
    @State private var destinationCalendar = ""
    @State private var details: AgendaEvent?
    @State private var eventError: String?

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 7) {
                IconAction("Back to Home", icon: "chevron.left", diameter: 21, action: goBack)
                Text(title).font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if agenda.connected && !composing {
                    Picker("Calendar filter", selection: $agenda.calendarID) {
                        Text("All calendars").tag("")
                        ForEach(agenda.calendars) { Text($0.title).tag($0.id) }
                    }.labelsHidden().frame(maxWidth: 142)
                    IconAction("New event", icon: "plus", action: beginEvent)
                }
                if !composing {
                    IconAction("Today", icon: "calendar.badge.clock", diameter: 23) { agenda.date = .now }
                }
            }
            .frame(height: 24)
            if composing { eventComposer }
            else {
                GeometryReader { geometry in
                    let columnHeight = max(0, geometry.size.height - 3)
                    HStack(spacing: 8) {
                        selectedDay
                        month(rowHeight: min(18, max(12, (columnHeight - 66) / 6)))
                            .frame(width: min(224, max(141, geometry.size.width * 0.45)))
                    }
                    .frame(height: columnHeight, alignment: .top)
                }
            }
        }
        .onChange(of: agenda.wantsComposer, initial: true) { _, wants in
            if wants {
                agenda.wantsComposer = false
                if agenda.connected { beginEvent() }
            }
        }
    }

    private func beginEvent() {
        eventTitle = ""
        eventError = nil
        let writable = agenda.calendars.filter(\.writable)
        destinationCalendar = writable.first { $0.id == agenda.calendarID }?.id
            ?? writable.first { $0.id == agenda.defaultCalendarID }?.id ?? writable.first?.id ?? ""
        eventStart = agenda.today ? .now : Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: agenda.date) ?? agenda.date
        composing = true
    }
    private var validEvent: Bool {
        let writable = agenda.calendars.filter(\.writable)
        return !eventTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (5...480).contains(eventMinutes) &&
            writable.contains { $0.id == destinationCalendar }
    }

    private var eventComposer: some View {
        VStack(alignment: .leading, spacing: 5) {
            SectionLabel("New event", icon: "calendar.badge.plus")
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    TextField("Event title", text: $eventTitle)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(saveEvent)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            startDate
                            Spacer(minLength: 0)
                            eventDuration
                        }
                        VStack(alignment: .leading, spacing: 5) {
                            startDate
                            eventDuration
                        }
                    }
                    Picker("Calendar", selection: $destinationCalendar) {
                        if destinationCalendar.isEmpty { Text("No writable calendar").tag("") }
                        ForEach(agenda.calendars.filter(\.writable)) { Text($0.title).tag($0.id) }
                    }
                    if let eventError { Text(eventError).foregroundStyle(peach) }
                }
                .font(.system(size: 12))
                .controlSize(.small)
                .padding(1)
            }
            .scrollBounceBehavior(.basedOnSize)
            HStack(spacing: 9) {
                Action("Add to Calendar", icon: "plus", action: saveEvent).disabled(!validEvent)
                Button("Cancel") { composing = false }.buttonStyle(.borderless).keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coveCard()
    }

    private var startDate: some View {
        DatePicker("Starts", selection: $eventStart, displayedComponents: [.date, .hourAndMinute])
    }

    private var eventDuration: some View {
        Stepper("\(eventMinutes) min", value: $eventMinutes, in: 5...480, step: 5).fixedSize()
            .accessibilityLabel("Duration")
            .accessibilityValue("\(eventMinutes) minutes")
    }

    private func saveEvent() {
        guard validEvent else { return }
        if agenda.create(title: eventTitle, start: eventStart, duration: eventMinutes, calendarID: destinationCalendar) {
            composing = false
        } else {
            eventError = "Couldn’t save the event. Check your default calendar."
        }
    }

    private var selectedDay: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(agenda.date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                .font(.system(size: 14, weight: .semibold))
                .lineLimit(1)
            if agenda.connected {
                events
            } else {
                Spacer(minLength: 2)
                let blocked = agenda.status == .denied || agenda.status == .restricted
                Text(blocked ? "Calendar access is off" : agenda.requestFailed ? "Calendar couldn’t connect" : "Show your events")
                    .font(.system(size: 12, weight: .semibold))
                Text(blocked ? "Allow Calendar access in System Settings." :
                        agenda.requestFailed ? "Try again or open Calendar." : "Allow Calendar access to view events for this day.")
                    .font(.system(size: 11))
                    .foregroundStyle(muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Action(agenda.requesting ? "Waiting…" : blocked ? "Open Settings" :
                            agenda.requestFailed ? "Try again" : "Connect Calendar",
                           icon: blocked ? "gearshape" : "calendar.badge.plus", action: agenda.connect)
                    .disabled(agenda.requesting)
                    if agenda.requestFailed || blocked {
                        Button("Open Calendar", action: agenda.openCalendar)
                            .buttonStyle(.borderless)
                            .font(.system(size: 11, weight: .semibold))
                    }
                }
                Spacer(minLength: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(12)
        .coveCard()
    }

    private func month(rowHeight: CGFloat) -> some View {
        let calendar = Calendar.current
        let weekdays = calendar.veryShortStandaloneWeekdaySymbols
        let days = monthDays(for: agenda.date, calendar: calendar)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(agenda.date, format: .dateTime.month(.abbreviated).year())
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 0)
                IconAction("Previous month", icon: "chevron.left", diameter: 23) { shiftMonth(-1) }
                IconAction("Next month", icon: "chevron.right", diameter: 23) { shiftMonth(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: weekdays.count),
                      spacing: 2) {
                ForEach(weekdays.indices, id: \.self) { index in
                    let day = weekdays[(index + calendar.firstWeekday - 1) % weekdays.count]
                    Text(day).font(.system(size: 10, weight: .semibold)).foregroundStyle(muted)
                        .frame(height: 13)
                }
                ForEach(days.indices, id: \.self) { index in
                    if let date = days[index] {
                        let selected = calendar.isDate(date, inSameDayAs: agenda.date)
                        let today = calendar.isDateInToday(date)
                        Button { agenda.date = date } label: {
                            Text(date, format: .dateTime.day())
                                .font(.system(size: 11, weight: selected || today ? .semibold : .regular))
                                .monospacedDigit()
                                .foregroundStyle(selected ? ink : today ? accent : paper)
                                .frame(maxWidth: .infinity)
                                .frame(height: rowHeight)
                                .background {
                                    Capsule().fill(selected ? accent : today ? accent.opacity(0.10) : .clear)
                                        .frame(maxWidth: 26)
                                }
                                .overlay(alignment: .bottom) {
                                    if agenda.eventDays.contains(calendar.startOfDay(for: date)) {
                                        Circle().fill(selected ? ink : accent).frame(width: 2.5, height: 2.5)
                                    }
                                }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(NotchButtonStyle(radius: 8))
                        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    } else {
                        Color.clear.frame(height: rowHeight)
                    }
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coveCard()
    }

    private var events: some View {
        Group {
            if agenda.events.isEmpty {
                EmptyNotice(icon: "calendar.badge.checkmark", title: "No events", detail: "This day is clear.")
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(agenda.events) { event in
                            HStack(spacing: 9) {
                                Capsule().fill(event.color.map { Color(cgColor: $0) } ?? accent).frame(width: 3, height: 26)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(event.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    Text(event.timeLabel)
                                        .font(.system(size: 10, design: .monospaced)).foregroundStyle(muted)
                                }
                                Spacer()
                                IconAction("Event details", icon: "info.circle", diameter: 22) { details = event }
                                    .popover(isPresented: Binding(get: { details?.id == event.id }, set: { if !$0 { details = nil } })) {
                                        VStack(alignment: .leading, spacing: 7) {
                                            Text(event.title).font(.headline)
                                            Text(event.calendarName).foregroundStyle(.secondary)
                                            if let location = event.location { Text(location) }
                                            Text(event.start, format: .dateTime.month().day().hour().minute())
                                        }.padding(14).frame(minWidth: 200, maxWidth: 275, alignment: .leading)
                                    }
                                if let link = event.meetingURL {
                                    Link("Join", destination: link)
                                        .font(.system(size: 11, weight: .semibold))
                                        .tint(accent)
                                }
                            }
                            .padding(6)
                            .background((event.color.map { Color(cgColor: $0) } ?? accent).opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }
        }
    }

    private func shiftMonth(_ offset: Int) {
        if let date = Calendar.current.date(byAdding: .month, value: offset, to: agenda.date) {
            agenda.date = date
        }
    }

    private func monthDays(for date: Date, calendar: Calendar) -> [Date?] {
        guard let month = calendar.dateInterval(of: .month, for: date),
              let range = calendar.range(of: .day, in: .month, for: date) else { return [] }
        let weekday = calendar.component(.weekday, from: month.start)
        let weekLength = calendar.veryShortStandaloneWeekdaySymbols.count
        guard weekLength > 0 else { return [] }
        let leading = (weekday - calendar.firstWeekday + weekLength) % weekLength
        let dates = (0..<range.count).map { calendar.date(byAdding: .day, value: $0, to: month.start) }
        let trailing = max(0, 6 * weekLength - leading - dates.count)
        return Array(repeating: nil, count: leading) + dates + Array(repeating: nil, count: trailing)
    }
}
