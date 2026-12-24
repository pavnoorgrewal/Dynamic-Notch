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
    @ObservedObject var state: DynamicNotchState
    var showsHeader = true
    @Environment(\.notchMotionReduced) private var reduceMotion
    @State private var confirmClear = false

    private var targeted: Bool { state.fileDragTargeted || state.shelfDropTargeted }

    private var instruction: String {
        if targeted { return "Release to add to Drop Box" }
        return state.shelfMessage ?? state.shelfReceipt ?? ""
    }

    var body: some View {
        VStack(spacing: showsHeader ? ShelfMetrics.gap : 0) {
            if showsHeader {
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
            }
            dropArea
                .padding(.top, showsHeader ? 0 : 2)
                .padding(.bottom, showsHeader ? 8 : 4)
        }
        .confirmationDialog("Clear Drop Box references?", isPresented: $confirmClear) {
            Button("Clear Drop Box", role: .destructive, action: state.clearShelf)
        }
    }

    private var dropArea: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.files.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down")
                        .font(.system(size: 24, weight: .regular)).foregroundStyle(accent)
                        .accessibilityHidden(true)
                    Text(targeted ? "Release to add files" : "Drop files here")
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(state.shelfMessage ?? "Drag them back out when you need them.")
                        .font(.system(size: 10.5)).foregroundStyle(muted).lineLimit(1)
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
                .scrollBounceBehavior(.basedOnSize)
                if !instruction.isEmpty {
                    Label(instruction, systemImage: targeted ? "tray.and.arrow.down" : state.shelfReceipt != nil ? "checkmark.circle" : "tray")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(state.shelfMessage == nil ? muted : peach)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(targeted ? accent.opacity(0.085) : NotchDesign.card,
                    in: RoundedRectangle(cornerRadius: NotchDesign.cardRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: NotchDesign.cardRadius, style: .continuous)
                .strokeBorder(accent.opacity(targeted ? 0.58 : state.files.isEmpty ? 0.18 : 0),
                              style: StrokeStyle(dash: targeted ? [] : [4, 4]))
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : NotchMotion.route, value: state.files.map(\.id))
        .animation(reduceMotion ? nil : NotchMotion.selection, value: targeted)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: state.shelfReceipt)
        .contentShape(RoundedRectangle(cornerRadius: NotchDesign.cardRadius, style: .continuous))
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
    @State private var composing: Bool
    @State private var details: AgendaEvent?
    @Environment(\.notchMotionReduced) private var reduceMotion

    init(agenda: AgendaStore, title: String = "Agenda", goBack: @escaping () -> Void = {}) {
        self.agenda = agenda
        self.title = title
        self.goBack = goBack
        _composing = State(initialValue: agenda.wantsComposer && agenda.connected)
    }

    var body: some View {
        Group {
            if composing {
                CalendarEventComposer(
                    agenda: agenda,
                    cancel: {
                        withAnimation(reduceMotion ? nil : NotchMotion.selection) {
                            composing = false
                        }
                    },
                    saved: {
                        withAnimation(reduceMotion ? nil : NotchMotion.selection) {
                            composing = false
                        }
                    }
                )
                .transition(.opacity)
            } else {
                twoColumnContent
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.top, 2)
        .animation(reduceMotion ? nil : NotchMotion.selection, value: composing)
        .onAppear { consumeComposerRequest() }
        .onChange(of: agenda.wantsComposer) { _, _ in consumeComposerRequest() }
    }

    private func consumeComposerRequest() {
        guard agenda.wantsComposer else { return }
        DispatchQueue.main.async {
            guard agenda.wantsComposer else { return }
            agenda.wantsComposer = false
            if agenda.connected { composing = true }
        }
    }

    private var viewingTodayMonth: Bool {
        Calendar.current.isDate(agenda.displayedMonth, equalTo: .now, toGranularity: .month)
    }

    private var twoColumnContent: some View {
        GeometryReader { geometry in
            let gap: CGFloat = 14
            let monthWidth: CGFloat = min(204, max(172, geometry.size.width * 0.455))
            let agendaWidth = max(120, geometry.size.width - monthWidth - gap)
            let showsToday = !agenda.today || !viewingTodayMonth

            HStack(alignment: .top, spacing: gap) {
                VStack(alignment: .leading, spacing: 6) {
                    CalendarHeaderView(
                        date: agenda.date,
                        showBack: true,
                        onBack: goBack,
                        showAdd: agenda.connected,
                        onAdd: {
                            withAnimation(reduceMotion ? nil : NotchMotion.calendarRoute) {
                                composing = true
                            }
                        }
                    ) {
                        if agenda.connected && agenda.calendars.count > 1 {
                            calendarFilterMenu
                        }
                        // Reserve a fixed trailing slot so Today never shifts neighboring controls.
                        Button {
                            withAnimation(reduceMotion ? nil : NotchMotion.selection) {
                                agenda.goToToday()
                            }
                        } label: {
                            Text("Today")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(CalendarStyle.red)
                                .padding(.horizontal, 6)
                                .frame(height: 19)
                                .background(CalendarStyle.red.opacity(0.14), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .frame(width: 44, alignment: .leading)
                        .opacity(showsToday ? 1 : 0)
                        .allowsHitTesting(showsToday)
                        .accessibilityHidden(!showsToday)
                        .animation(reduceMotion ? nil : NotchMotion.hover, value: showsToday)
                        .help("Jump to Today")
                        .accessibilityLabel("Jump to Today")
                    }

                    agendaBody
                }
                .frame(width: agendaWidth, alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .topLeading)

                CalendarMonthGrid(
                    displayedMonth: agenda.displayedMonth,
                    selectedDate: agenda.date,
                    eventDays: agenda.eventDays,
                    calendarRevision: agenda.calendarRevision,
                    onSelectDate: { date in
                        withAnimation(reduceMotion ? nil : NotchMotion.selection) {
                            agenda.selectDate(date)
                        }
                    },
                    onShiftMonth: { offset in
                        withAnimation(reduceMotion ? nil : NotchMotion.monthSwitch) {
                            agenda.shiftMonth(offset)
                        }
                    },
                    onJumpToday: {
                        withAnimation(reduceMotion ? nil : NotchMotion.selection) {
                            agenda.goToToday()
                        }
                    }
                )
                .frame(width: monthWidth, alignment: .topLeading)
                .frame(maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var calendarFilterMenu: some View {
        let activeCalendar = agenda.calendars.first { $0.id == agenda.calendarID }
        return ZStack {
            Circle()
                .fill(CalendarStyle.controlFill)
                .frame(width: 20, height: 20)
            Group {
                if let activeCalendar {
                    Circle()
                        .fill(CalendarStyle.swatchColor(for: activeCalendar.color))
                        .frame(width: 8, height: 8)
                } else {
                    Image(systemName: "line.3.horizontal.decrease")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
            .allowsHitTesting(false)

            Menu {
                Button {
                    agenda.calendarID = ""
                } label: {
                    if agenda.calendarID.isEmpty { Label("All Calendars", systemImage: "checkmark") }
                    else { Text("All Calendars") }
                }
                Divider()
                ForEach(agenda.visibleCalendars) { calendar in
                    Button {
                        agenda.calendarID = calendar.id
                    } label: {
                        HStack(spacing: 6) {
                            Image(nsImage: CalendarSwatch.dotImage(for: calendar.color))
                            Text(calendar.title)
                            if calendar.id == agenda.calendarID {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
                Divider()
                Button("Open Apple Calendar", action: agenda.openCalendar)
            } label: {
                Color.clear.frame(width: 20, height: 20)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .opacity(0.015)
            .frame(width: 20, height: 20)
        }
        .frame(width: 20, height: 20)
        .clipShape(Circle())
        .help(activeCalendar.map { "Filtered to \($0.title)" } ?? "Filter calendars")
        .accessibilityLabel(activeCalendar.map { "Calendar filter: \($0.title)" } ?? "Filter calendars")
    }

    @ViewBuilder private var agendaBody: some View {
        if !agenda.connected {
            CalendarPermissionNotice(agenda: agenda)
        } else if agenda.isLoading && agenda.events.isEmpty {
            VStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Loading events…")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if agenda.loadFailed && agenda.events.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 18, weight: .light))
                    .foregroundStyle(peach)
                Text("Couldn’t load events")
                    .font(.system(size: 12, weight: .semibold))
                Button("Try again") { agenda.reload(force: true) }
                    .buttonStyle(.borderless)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(CalendarStyle.red)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if agenda.events.isEmpty {
            VStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(CalendarStyle.red.opacity(0.75))
                Text("No events")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                Text(agenda.today ? "The rest of your day is clear." : "Nothing scheduled for this day.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.50))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical) {
                LazyVStack(spacing: 5) {
                    ForEach(agenda.events) { event in
                        CalendarEventCard(
                            event: event,
                            displayDay: agenda.date,
                            useCalendarColors: agenda.useCalendarColors,
                            showTimes: agenda.showEventTimes,
                            onTap: { details = event }
                        )
                        .notchContext(isPresented: Binding(
                            get: { details?.id == event.id },
                            set: { if !$0 { details = nil } }
                        ), tint: CalendarStyle.swatchColor(for: event.color), padding: 0) {
                            CalendarEventDetailPopover(
                                event: event,
                                displayDay: agenda.date,
                                useCalendarColors: agenda.useCalendarColors,
                                onOpenCalendar: agenda.openCalendar
                            )
                        }
                        .transition(.opacity.combined(with: .offset(y: 3)))
                    }
                }
                .padding(.bottom, 6)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .modifier(CalendarScrollFadeModifier(active: agenda.events.count > 4))
            .animation(reduceMotion ? nil : NotchMotion.selection, value: agenda.events.map(\.id))
        }
    }
}
