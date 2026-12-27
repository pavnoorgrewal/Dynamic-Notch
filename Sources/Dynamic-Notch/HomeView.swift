import AppKit
import SwiftUI

struct HomeView: View {
    @ObservedObject var state: DynamicNotchState
    let edit: () -> Void
    var settings: () -> Void = {}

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
                if state.workspaceEnabled { Button("Workspace") { state.showDetail(.workspace) } }
                Divider()
                Button("Settings…", action: settings)
            }
        .onChange(of: state.homeLayout.contains(.reminders), initial: true) { _, visible in
            state.reminders.setVisible(visible, from: .home)
        }
        .onDisappear { state.reminders.setVisible(false, from: .home) }
        .task(id: state.expanded && state.route == .home && state.homeLayout.contains(.weather)) {
            guard state.expanded, state.route == .home, state.homeLayout.contains(.weather) else { return }
            await state.weather.refreshWhileVisible()
        }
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

    var body: some View {
        Group {
            if tile.size == .small && tile.widget == .weather {
                SmallWeather(weather: state.weather, open: open)
            } else if tile.size == .small {
                smallTile
            } else {
                switch tile.widget {
                case .media: HomeNowPlaying(media: state.media,
                                            artworkTint: state.advanced.options.artworkTint,
                                            baseTint: state.experience.accentColor, openDetail: state.showDetail)
                case .agenda, .month:
                    HomeCalendar(agenda: state.agenda, wide: tile.size == .wide, open: open,
                                 openComposer: { state.showDetail(.newEvent) },
                                 openEvent: { state.showDetail(.event($0)) })
                case .focus, .timer: timer
                case .weather: HomeWeather(weather: state.weather, open: open)
                case .notes: HomeNotes(workspace: state.workspace, open: open)
                case .reminders: HomeReminders(store: state.reminders, open: open)
                case .system: HomeSystem(open: open)
                case .clipboard: HomeClipboard(workspace: state.workspace, open: open)
                case .camera: HomeCamera(open: open)
                case .awake: HomeAwake(store: state.awake, open: open)
                default: shortcut(compact: false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func open() {
        guard interactive else { return }
        switch tile.widget {
        case .media: state.media.openPlayer()
        case .shelf: state.showPage(.dropBox)
        default:
            if let detail = NotchDetail(widget: tile.widget) { state.showDetail(detail) }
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
                    VStack(spacing: 3) {
                        Image(systemName: "camera.fill").font(.system(size: 15, weight: .medium))
                        Text("Camera").font(.system(size: 9, weight: .semibold))
                    }
                    .foregroundStyle(NotchDesign.camera)
                } else {
                    VStack(spacing: 3) {
                        if tile.widget == .focus || tile.widget == .timer {
                            tile.widget.tint.frame(width: 16, height: 15)
                                .mask { Image(systemName: tile.widget.icon).font(.system(size: 12, weight: .semibold)) }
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
    let openComposer: () -> Void
    let openEvent: (String) -> Void
    @Environment(\.notchMotionReduced) private var reduceMotion

    private var displayedEvents: [AgendaEvent] { agenda.events }

    var body: some View {
        let monthWidth: CGFloat = wide ? 164 : 146

        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                CalendarHeaderView(
                    date: agenda.date,
                    compact: true,
                    onDateTap: open,
                    showAdd: agenda.connected,
                    onAdd: openComposer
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
                    Text("No events on this day")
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
                                    displayDay: agenda.date,
                                    useCalendarColors: agenda.useCalendarColors,
                                    showTimes: agenda.showEventTimes,
                                    compact: true,
                                    useRing: true,
                                    onTap: { openEvent(event.id) }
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
                }
            )
            .frame(width: monthWidth, alignment: .topLeading)
            .frame(maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(.horizontal, 2)
    }
}

private struct SmallWeather: View {
    @ObservedObject var weather: WeatherStore
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 3) {
                if let current = weather.current {
                    WeatherSymbolView(condition: current.condition, size: 14)
                    Text(weather.formatTemperature(celsius: current.temperatureCelsius))
                        .font(NotchDesign.caption.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
                } else {
                    Image(systemName: "cloud.sun").font(.system(size: 15)).foregroundStyle(NotchDesign.weather)
                    Text("Weather").font(NotchDesign.caption).lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background((weather.current?.condition.surfaceTint ?? NotchDesign.weather).opacity(0.15),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(NotchButtonStyle(radius: 11))
        .accessibilityLabel(weather.city?.name ?? "Weather")
        .accessibilityValue(weather.accessibilitySummary)
    }
}

private struct HomeWeather: View {
    @ObservedObject var weather: WeatherStore
    let open: () -> Void

    private var tint: Color {
        weather.current?.condition.surfaceTint ?? NotchDesign.weather
    }

    var body: some View {
        Button(action: open) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: NotchDesign.cardRadius, style: .continuous)
                    .fill(tint.opacity(0.15))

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
                        if weather.isForecastStale {
                            Image(systemName: "clock").font(NotchDesign.symbol).foregroundStyle(muted)
                                .accessibilityHidden(true)
                        }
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
                            .font(.system(size: 26, weight: .light, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(current.condition.title)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.white.opacity(0.78))
                                .lineLimit(1)
                                .minimumScaleFactor(0.78)
                            if let range = weather.temperatureRange {
                                Text(range)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.68))
                                    .monospacedDigit()
                                    .lineLimit(1)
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
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
            .contentShape(RoundedRectangle(cornerRadius: NotchDesign.cardRadius, style: .continuous))
        }
        .buttonStyle(NotchButtonStyle(radius: NotchDesign.cardRadius))
        .help(weather.city.map { "Weather for \($0.label)" } ?? "Open Weather")
        .accessibilityLabel(weather.city?.name ?? "Weather")
        .accessibilityValue(weather.accessibilitySummary)
    }
}

private struct HomeCamera: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 7) {
                Image(systemName: "camera.fill")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(NotchDesign.camera)
                    .frame(width: 34, height: 34)
                    .background(NotchDesign.camera.opacity(0.13), in: Circle())
                Text("Camera").font(NotchDesign.caption)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .dynamicNotchCard()
            .contentShape(RoundedRectangle(cornerRadius: NotchDesign.cardRadius, style: .continuous))
        }
        .buttonStyle(NotchButtonStyle(radius: NotchDesign.cardRadius))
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
            VStack(alignment: .leading, spacing: 8) {
                HomeHeading("System Monitor", icon: "chart.xyaxis.line", tint: NotchDesign.system, action: open)
                if let battery = SystemStats.readBattery() {
                    Label("\(battery.percent)% battery", systemImage: battery.externalPower ? "bolt.fill" : "battery.75percent")
                        .font(.system(size: 12)).foregroundStyle(muted)
                }
                if let bytes = SystemStats.usedMemory() {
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
            if let deadline = store.deadline {
                Text(timerInterval: Date.now...max(.now, deadline), countsDown: true)
                    .font(.system(size: 18, design: .monospaced)).foregroundStyle(peach)
            } else {
                Text(store.active ? "Indefinite" : "Off").font(.system(size: 11)).foregroundStyle(muted)
            }
            if store.active { Button("Stop", action: store.stop).buttonStyle(.borderless) }
            Spacer(minLength: 0)
        }
    }
}
