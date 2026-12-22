import AppKit
import SwiftUI
import Quartz
import QuickLookThumbnailing
import UniformTypeIdentifiers

struct ShelfView: View {
    @ObservedObject var state: CoveState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmClear = false

    private var targeted: Bool { state.fileDragTargeted || state.shelfDropTargeted }

    private var instruction: String {
        if targeted { return "Release to add to Shelf" }
        return state.shelfMessage ?? state.shelfReceipt ?? ""
    }

    var body: some View {
        VStack(spacing: 8) {
            PanelHeader(tab: .shelf) {
                if !state.files.isEmpty {
                    Text(state.files.count.formatted()).font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(muted)
                        .accessibilityLabel("\(state.files.count) items")
                    Menu {
                        Button("Clear Shelf…", role: .destructive) { confirmClear = true }
                    } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Shelf actions") }
                        .menuStyle(.borderlessButton).fixedSize()
                }
            }
            dropArea
        }
        .confirmationDialog("Remove all references from Shelf?", isPresented: $confirmClear) {
            Button("Clear Shelf", role: .destructive, action: state.clearShelf)
        }
    }

    private var dropArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.files.isEmpty {
                EmptyNotice(icon: "tray.and.arrow.down", title: targeted ? "Release to add files" : "Drop files here",
                            detail: state.shelfMessage ?? "Drag them back out when you need them.")
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 108), spacing: 7)], spacing: 7) {
                        ForEach(state.files) { file in
                            ShelfFileRow(file: file) { state.removeFile(file) }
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
        .padding(10)
        .background(targeted ? accent.opacity(0.075) : NotchDesign.card,
                    in: RoundedRectangle(cornerRadius: NotchDesign.cardRadius))
        .overlay {
            RoundedRectangle(cornerRadius: NotchDesign.cardRadius)
                .strokeBorder(accent.opacity(targeted ? 0.54 : state.files.isEmpty ? 0.16 : 0), style: StrokeStyle(dash: targeted ? [] : [4, 4]))
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: targeted)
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
    @Environment(\.accessibilityReduceMotion) private var reducedMotion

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
            Button("Remove from Shelf", action: remove)
        }
        .accessibilityAction(named: "Remove from Shelf", remove)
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
    @State private var composing = false
    @State private var eventTitle = ""
    @State private var eventStart = Date()
    @State private var eventMinutes = 30
    @State private var destinationCalendar = ""
    @State private var details: AgendaEvent?
    @State private var eventError: String?

    var body: some View {
        VStack(spacing: 8) {
            PanelHeader(tab: .agenda) {
                if agenda.connected && !composing {
                    Picker("Calendar filter", selection: $agenda.calendarID) {
                        Text("All calendars").tag("")
                        ForEach(agenda.calendars) { Text($0.title).tag($0.id) }
                    }.labelsHidden().frame(maxWidth: 142)
                    IconAction("New event", icon: "plus") {
                        eventTitle = ""
                        eventError = nil
                        destinationCalendar = agenda.calendars.first(where: { $0.id == agenda.calendarID && $0.writable })?.id ?? ""
                        eventStart = Calendar.current.date(bySettingHour: 9, minute: 0, second: 0, of: agenda.date) ?? agenda.date
                        composing = true
                    }
                }
                IconAction("Today", icon: "calendar.badge.clock") { agenda.date = .now }
            }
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
    }

    private var eventComposer: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionLabel("New event", icon: "calendar.badge.plus")
            TextField("Event title", text: $eventTitle).textFieldStyle(.roundedBorder).onSubmit(saveEvent)
            HStack {
                DatePicker("Starts", selection: $eventStart, displayedComponents: [.date, .hourAndMinute])
                Spacer(minLength: 8)
                Stepper("\(eventMinutes) min", value: $eventMinutes, in: 5...480, step: 5).fixedSize()
            }
            .font(.system(size: 11))
            Picker("Calendar", selection: $destinationCalendar) {
                Text("Default calendar").tag("")
                ForEach(agenda.calendars.filter(\.writable)) { Text($0.title).tag($0.id) }
            }.font(.system(size: 11))
            if let eventError { Text(eventError).font(.system(size: 11)).foregroundStyle(peach) }
            Spacer(minLength: 0)
            HStack {
                Action("Add to Calendar", icon: "plus", action: saveEvent)
                    .disabled(eventTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Cancel") { composing = false }.buttonStyle(.borderless)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coveCard()
    }

    private func saveEvent() {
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
