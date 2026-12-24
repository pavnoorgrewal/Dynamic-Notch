import AppKit
import SwiftUI

struct HomeView: View {
    @ObservedObject var state: DynamicNotchState
    let edit: () -> Void
    var settings: () -> Void = {}
    @State private var showsWorkspace = false

    var body: some View {
        HomeComposition(state: state, layout: state.homePresentationLayout)
            .contextMenu {
                Menu("Home Layout") {
                    ForEach(state.homeLayouts.layouts) { layout in
                        Button {
                            state.homeLayouts.selected = layout.id
                        } label: {
                            if layout.id == state.homeLayouts.selected { Label(layout.name, systemImage: "checkmark") }
                            else { Text(layout.name) }
                        }
                    }
                }
                Button("Edit Home…", action: edit)
                if state.workspaceEnabled { Button("Workspace") { showsWorkspace = true } }
                Divider()
                Button("Settings…", action: settings)
            }
        .notchContext(isPresented: $showsWorkspace, padding: 10) {
            WorkspaceView(store: state.workspace).frame(width: 450, height: 245)
        }
        .onChange(of: state.homeLayout.contains(.reminders), initial: true) { _, visible in
            state.reminders.setVisible(visible, from: .home)
        }
        .onDisappear { state.reminders.setVisible(false, from: .home) }
    }
}

struct HomeComposition: View {
    @ObservedObject var state: DynamicNotchState
    @ObservedObject private var agenda: AgendaStore
    let layout: HomeLayout
    let interactive: Bool
    @Environment(\.notchMotionReduced) private var reduceMotion
    private var availableMedia: Bool { state.hasMediaSession || !interactive }
    private var agendaHasEvents: Bool {
        !agenda.upcoming.isEmpty || (!agenda.today && !agenda.events.isEmpty) || !interactive
    }

    init(state: DynamicNotchState, layout: HomeLayout, interactive: Bool = true) {
        self.state = state
        self.agenda = state.agenda
        self.layout = layout
        self.interactive = interactive
    }

    var body: some View {
        if layout.columns.isEmpty {
            VStack(spacing: 5) {
                Image(systemName: "house").foregroundStyle(muted)
                Text("Choose widgets in Settings").font(.system(size: 11, weight: .medium)).foregroundStyle(paper)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            GeometryReader { geometry in
                let metrics = layout.measured(mediaAvailable: availableMedia, agendaHasEvents: agendaHasEvents)
                let scale = min(1, max(0.01, (geometry.size.width - 2) / metrics.width))
                if scale >= 0.89 {
                    row(scale: scale, height: metrics.height)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    ScrollView(.horizontal) { row(scale: 0.92, height: metrics.height) }
                        .scrollIndicators(.visible)
                        .defaultScrollAnchor(.leading)
                }
            }
            .animation(reduceMotion ? nil : NotchMotion.selection, value: layout)
        }
    }

    private func row(scale: CGFloat, height: CGFloat) -> some View {
        HStack(alignment: .center, spacing: (HomeLayout.columnGap - 1) / 2) {
            ForEach(layout.columns.compactMap { $0.first }) { first in
                if let index = layout.columnIndex(first.widget) {
                    if index > 0 {
                        Capsule().fill(.white.opacity(0.085)).frame(width: 1, height: min(68, height * 0.72))
                            .accessibilityHidden(true)
                    }
                    let column = layout.columns[index]
                    VStack(spacing: HomeLayout.stackGap) {
                        ForEach(column) { tile in
                            HomeTileView(state: state, tile: tile, interactive: interactive)
                                .frame(height: layout.tileHeight(tile, mediaAvailable: availableMedia, agendaHasEvents: agendaHasEvents))
                        }
                    }
                    .frame(width: layout.columnWidth(column, mediaAvailable: availableMedia, agendaHasEvents: agendaHasEvents) * scale)
                    .frame(height: height, alignment: first.widget == .agenda ? .top : .center)
                }
            }
        }
        .allowsHitTesting(interactive)
    }
}

private struct HomeTileView: View {
    @ObservedObject var state: DynamicNotchState
    let tile: HomeLayout.Tile
    let interactive: Bool
    @State private var showsControls = false

    var body: some View {
        Group {
            if tile.size == .small {
                smallTile
            } else {
                switch tile.widget {
                case .media: HomeNowPlaying(media: state.media,
                                            artworkTint: state.advanced.options.artworkTint,
                                            baseTint: state.experience.accentColor)
                case .agenda, .month: HomeCalendar(agenda: state.agenda, wide: tile.size == .wide, open: open)
                case .focus, .timer: timer
                case .weather: HomeWeather(weather: state.weather, open: open)
                case .notes: HomeNotes(workspace: state.workspace, open: open)
                case .reminders: HomeReminders(store: state.reminders, open: open)
                case .system: HomeSystem(open: open)
                case .clipboard: HomeClipboard(workspace: state.workspace, open: open)
                case .camera where showsControls && tile.size == .wide:
                    CameraMirror(expanded: state.expanded, dismiss: { showsControls = false })
                case .camera: HomeCamera(open: open)
                case .awake: HomeAwake(store: state.awake, open: open)
                default: shortcut(compact: false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .notchContext(isPresented: Binding(
            get: { showsControls && state.expanded && !(tile.widget == .camera && tile.size == .wide) },
            set: { showsControls = $0 }),
            tint: contextTint,
            padding: contextPadding) {
                widgetControls
        }
        .onChange(of: state.expanded) { _, open in
            if !open { showsControls = false }
        }
    }

    private func open() {
        guard interactive else { return }
        switch tile.widget {
        case .media: state.media.openPlayer()
        case .agenda, .month: state.showCalendarDetail(tile.widget)
        case .shelf: state.showPage(.dropBox)
        default: showsControls = true
        }
    }

    private var contextTint: Color {
        switch tile.widget {
        case .weather: state.weather.current?.condition.surfaceTint ?? Color(red: 0.36, green: 0.56, blue: 0.86)
        case .camera: Color(red: 0.52, green: 0.42, blue: 0.90)
        case .timer, .focus: FocusMode.timerTint.opacity(0.45)
        case .awake: peach.opacity(0.45)
        default: .clear
        }
    }

    private var contextPadding: CGFloat {
        switch tile.widget {
        case .camera: 8
        case .weather: 14
        default: 12
        }
    }

    @ViewBuilder private var widgetControls: some View {
        switch tile.widget {
        case .timer, .focus:
            FocusTimerView(state: state, size: .wide, prominent: true)
                .frame(width: 270)
        case .camera:
            CameraMirror(expanded: showsControls && state.expanded, dismiss: { showsControls = false })
                .frame(width: 316, height: 206)
        case .clipboard:
            ClipboardPanel(store: state.workspace).frame(width: 420, height: 210)
        case .notes:
            QuickNotes(store: state.workspace).frame(width: 330, height: 190)
        case .weather:
            NotchWeatherView(store: state.weather).frame(width: 332)
        case .system:
            SystemView(weather: state.weather, expanded: showsControls).frame(width: 390, height: 230)
        case .awake:
            StayAwakeView(store: state.awake).frame(width: 260, height: 125)
        case .reminders:
            RemindersPanel(store: state.reminders).frame(width: 350, height: 210)
        case .media, .agenda, .month, .shelf, .agents, .tools, .shortcuts: EmptyView()
        }
    }

    private var timer: some View {
        FocusTimerView(state: state, size: tile.size, interactive: interactive)
            .frame(maxHeight: .infinity)
    }

    private var smallTile: some View {
        Button(action: open) {
            Group {
                if tile.widget == .camera {
                    DashboardGlyph(widget: .camera, side: 40)
                } else {
                    VStack(spacing: 3) {
                        if tile.widget == .focus || tile.widget == .timer {
                            Image(systemName: tile.widget.icon).font(.system(size: 12, weight: .semibold))
                            Text(state.timeText).contentTransition(.numericText())
                        } else {
                            Image(systemName: tile.widget.icon).font(.system(size: 15, weight: .semibold))
                            Text(tile.widget.title)
                        }
                    }
                    .font(.system(size: 9, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(tile.widget.tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, 3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.095), .white.opacity(0.035)],
                                          startPoint: .top, endPoint: .bottom))
            }
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(NotchButtonStyle(radius: 11))
        .help(tile.widget.title)
        .accessibilityLabel(tile.widget.title)
        .accessibilityValue(tile.widget == .timer ? state.timeText : "")
    }

    private func shortcut(compact: Bool) -> some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: compact ? 4 : 10) {
                HStack(spacing: 6) {
                    Image(systemName: tile.widget.icon)
                        .font(.system(size: compact ? 12 : 18, weight: .semibold)).foregroundStyle(tile.widget.tint)
                    Text(tile.widget.title).font(.system(size: compact ? 10 : 12, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                }
                if let summary {
                    Text(summary).font(.system(size: compact ? 10 : 13, weight: .medium, design: .rounded))
                        .foregroundStyle(muted).lineLimit(compact ? 1 : 2).monospacedDigit()
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(NotchButtonStyle(radius: 11))
        .help(tile.widget.title)
    }

    private var summary: String? {
        switch tile.widget {
        case .focus: state.timeText
        case .timer: state.timerBoard.nextDeadline.map { TimerBoardStore.display(max(0, Int(ceil($0.timeIntervalSinceNow)))) }
        case .shelf: state.files.count == 1 ? "1 item" : state.files.count.formatted() + " items"
        case .clipboard: state.workspace.clips.count == 1 ? "1 clip" : state.workspace.clips.count.formatted() + " clips"
        case .awake: "Sleep controls"
        case .camera: "Open preview"
        default: nil
        }
    }
}

private struct HomeHeading: View {
    let title: String
    let icon: String
    let tint: Color
    let action: () -> Void

    init(_ title: String, icon: String, tint: Color = accent, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon).foregroundStyle(tint)
                Text(title).lineLimit(1)
            }
            .font(.system(size: 11, weight: .semibold))
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(NotchButtonStyle(radius: 5))
        .help("Open " + title)
    }
}

private struct HomeCalendar: View {
    @ObservedObject var agenda: AgendaStore
    let wide: Bool
    let open: () -> Void
    @Environment(\.notchMotionReduced) private var reduceMotion

    private var showsSelectedDay: Bool { !agenda.today }
    private var headerDate: Date { showsSelectedDay ? agenda.date : .now }
    private var displayedEvents: [AgendaEvent] { showsSelectedDay ? agenda.events : agenda.upcoming }

    var body: some View {
        let monthWidth: CGFloat = wide ? 164 : 146

        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                CalendarHeaderView(
                    date: headerDate,
                    compact: true,
                    onDateTap: open,
                    showAdd: agenda.connected,
                    onAdd: {
                        agenda.wantsComposer = true
                        open()
                    }
                ) {
                    CalendarCircleButton(
                        title: "Expand Calendar",
                        symbol: "arrow.up.left.and.arrow.down.right",
                        diameter: 17,
                        iconSize: 7.5,
                        action: open
                    )
                }

                if !agenda.connected {
                    CalendarPermissionNotice(agenda: agenda, compact: true)
                    Spacer(minLength: 0)
                } else if agenda.isLoading && displayedEvents.isEmpty {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.mini)
                        Text("Loading…").font(.system(size: 10)).foregroundStyle(muted)
                    }
                    .padding(.top, 2)
                    Spacer(minLength: 0)
                } else if agenda.loadFailed && displayedEvents.isEmpty {
                    Button("Retry Calendar") { agenda.reload(force: true) }
                        .buttonStyle(.plain)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(peach)
                        .padding(.top, 2)
                    Spacer(minLength: 0)
                } else if displayedEvents.isEmpty {
                    Text(showsSelectedDay ? "No events on this day" : "No upcoming events")
                        .font(.system(size: 10))
                        .foregroundStyle(muted)
                        .padding(.top, 2)
                    Spacer(minLength: 0)
                } else {
                    ScrollView(.vertical) {
                        LazyVStack(spacing: 3.5) {
                            ForEach(displayedEvents) { event in
                                CalendarEventCard(
                                    event: event,
                                    displayDay: showsSelectedDay ? agenda.date : .now,
                                    useCalendarColors: agenda.useCalendarColors,
                                    showTimes: agenda.showEventTimes,
                                    compact: true,
                                    useRing: true,
                                    relativeToUpcoming: !showsSelectedDay,
                                    onTap: {
                                        agenda.selectDate(event.start)
                                        open()
                                    }
                                )
                            }
                        }
                        .padding(.bottom, 2)
                    }
                    .scrollIndicators(.hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .modifier(CalendarScrollFadeModifier(active: displayedEvents.count > 3, bottomHeight: 12))
                    .animation(reduceMotion ? nil : NotchMotion.selection, value: displayedEvents.map(\.id))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Capsule()
                .fill(.white.opacity(0.075))
                .frame(width: 1, height: 74)
                .padding(.top, 14)
                .padding(.horizontal, 6)
                .accessibilityHidden(true)

            CalendarMonthGrid(
                displayedMonth: agenda.displayedMonth,
                selectedDate: agenda.date,
                eventDays: agenda.eventDays,
                compact: true,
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
                },
                onHeaderTap: open
            )
            .frame(width: monthWidth, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 2)
    }
}

private struct HomeWeather: View {
    @ObservedObject var weather: WeatherStore
    let open: () -> Void
    @State private var hovering = false

    private var tint: Color {
        weather.current?.condition.surfaceTint ?? Color(red: 0.36, green: 0.56, blue: 0.86)
    }

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(hovering ? 0.28 : 0.20), tint.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(.white.opacity(hovering ? 0.16 : 0.08), lineWidth: 0.65)
                    }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: "location.fill")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(weather.current?.condition.primaryColor ?? .white.opacity(0.65))
                        Text(weather.city?.name ?? "Weather")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.95))
                            .lineLimit(1)
                        Spacer(minLength: 2)
                        if let current = weather.current {
                            WeatherSymbolView(condition: current.condition, size: 15)
                        } else {
                            Image(systemName: "cloud.sun.fill")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white.opacity(0.88), Color(red: 1.0, green: 0.78, blue: 0.28))
                                .font(.system(size: 14))
                        }
                    }

                    if let current = weather.current {
                        Spacer(minLength: 0)
                        Text(weather.formatTemperature(celsius: current.temperatureCelsius))
                            .font(.system(size: 28, weight: .light, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        HStack(spacing: 5) {
                            Text(current.condition.title)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)
                            Spacer(minLength: 2)
                            if let high = weather.highCelsius, let low = weather.lowCelsius {
                                Text("H:\(weather.formatTemperature(celsius: high, includeUnit: false)) L:\(weather.formatTemperature(celsius: low, includeUnit: false))")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.68))
                                    .monospacedDigit()
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                        }
                    } else if weather.busy {
                        Spacer(minLength: 0)
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("Updating…")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.65))
                        }
                        Spacer(minLength: 0)
                    } else {
                        Spacer(minLength: 0)
                        Text(weather.city == nil ? "Choose a city" : "Weather unavailable")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)
                        Text(weather.city == nil ? "Click to search" : "Click to retry")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.white.opacity(0.50))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(weather.city.map { "Weather for \($0.label)" } ?? "Open Weather")
        .accessibilityLabel(weather.city?.name ?? "Weather")
        .accessibilityValue(weather.current.map { "\(weather.formatTemperature(celsius: $0.temperatureCelsius)), \($0.condition.title)" } ?? "Not loaded")
        .task { weather.refresh() }
    }
}

private struct HomeCamera: View {
    let open: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: open) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.56, green: 0.45, blue: 0.96).opacity(hovering ? 0.24 : 0.14),
                                Color.white.opacity(hovering ? 0.08 : 0.04)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(.white.opacity(hovering ? 0.16 : 0.08), lineWidth: 0.65)
                    }

                VStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(.black.opacity(0.75))
                            .overlay { Circle().strokeBorder(.white.opacity(0.24), lineWidth: 0.85) }
                        Circle()
                            .fill(
                                RadialGradient(
                                    colors: [Color(red: 0.72, green: 0.63, blue: 1.0), Color(red: 0.28, green: 0.22, blue: 0.66), .black],
                                    center: .topLeading, startRadius: 1, endRadius: 20
                                )
                            )
                            .padding(4)
                        Circle()
                            .fill(.white.opacity(0.88))
                            .frame(width: 4, height: 4)
                            .offset(x: -5, y: -5)
                    }
                    .frame(width: 34, height: 34)

                    Text("Camera")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Open Camera Mirror")
        .accessibilityLabel("Camera Mirror")
    }
}

private struct HomeNotes: View {
    @ObservedObject var workspace: WorkspaceStore
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HomeHeading("Notes", icon: "note.text", tint: DashboardWidget.notes.tint, action: open)
            TextField("Write a note…", text: $workspace.note, axis: .vertical)
                .font(.system(size: 11)).foregroundStyle(paper)
                .textFieldStyle(.plain).lineLimit(1...3)
                .accessibilityLabel("Quick note")
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HomeReminders: View {
    @ObservedObject var store: RemindersStore
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HomeHeading("Reminders", icon: "checklist", action: open)
            if store.entries.isEmpty {
                Text(store.access == .fullAccess ? "No reminders" : "Open Reminders to connect.")
                    .font(.system(size: 11)).foregroundStyle(muted)
            }
            ForEach(store.entries.filter { !$0.completed }.prefix(3)) { item in
                Button { store.toggle(item) } label: {
                    Label(item.title, systemImage: "circle").font(.system(size: 11)).lineLimit(1)
                }.buttonStyle(.borderless)
            }
            Spacer(minLength: 0)
        }

    }
}

private struct HomeSystem: View {
    let open: () -> Void
    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { _ in
            let stats = SystemStats.read()
            VStack(alignment: .leading, spacing: 8) {
                HomeHeading("System Monitor", icon: "chart.xyaxis.line", action: open)
                if let battery = stats.battery {
                    Label("\(battery.percent)% battery", systemImage: battery.externalPower ? "bolt.fill" : "battery.75percent")
                        .font(.system(size: 12)).foregroundStyle(muted)
                }
                if let bytes = stats.memoryInUse {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .memory) + " RAM used")
                        .font(.system(size: 10)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

private struct HomeClipboard: View {
    @ObservedObject var workspace: WorkspaceStore
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HomeHeading("Clipboard", icon: "clipboard", tint: DashboardWidget.clipboard.tint, action: open)
            if workspace.clips.isEmpty {
                Text("No clips yet").font(.system(size: 11)).foregroundStyle(muted)
            }
            ForEach(workspace.clips.prefix(3)) { clip in
                Button { workspace.copy(clip) } label: {
                    Label(clip.text.isEmpty ? clip.category.rawValue : clip.text, systemImage: "document.on.document")
                        .font(.system(size: 10)).lineLimit(1).padding(.vertical, 2)
                }
                .buttonStyle(NotchButtonStyle(radius: 5))
                .help("Copy clip")
            }
            Spacer(minLength: 0)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct HomeAwake: View {
    @ObservedObject var store: StayAwake
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HomeHeading("Stay Awake", icon: "cup.and.saucer", tint: peach, action: open)
            if let deadline = store.deadline, deadline > .now {
                Text(timerInterval: Date.now...deadline, countsDown: true)
                    .font(.system(size: 18, design: .monospaced)).foregroundStyle(peach)
            } else {
                Text(store.active ? "Indefinite" : "Off").font(.system(size: 11)).foregroundStyle(muted)
            }
            if store.active { Button("Stop", action: store.stop).buttonStyle(.borderless) }
            Spacer(minLength: 0)
        }
    }
}
