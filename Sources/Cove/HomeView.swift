import AppKit
import SwiftUI

struct HomeView: View {
    @ObservedObject var state: CoveState
    let edit: () -> Void
    var settings: () -> Void = {}
    var immersive: () -> Void = {}
    @State private var showsWorkspace = false

    var body: some View {
        HomeComposition(state: state, layout: state.homePresentationLayout, immersive: immersive)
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
        .popover(isPresented: $showsWorkspace, arrowEdge: .bottom) {
            WorkspaceView(store: state.workspace).frame(width: 450, height: 245).padding(10)
                .preferredColorScheme(.dark)
        }
        .onChange(of: state.homeLayout.contains(.reminders), initial: true) { _, visible in
            state.reminders.setVisible(visible, from: .home)
        }
        .onDisappear { state.reminders.setVisible(false, from: .home) }
    }
}

struct HomeComposition: View {
    @ObservedObject var state: CoveState
    @ObservedObject private var agenda: AgendaStore
    let layout: HomeLayout
    let interactive: Bool
    var immersive: () -> Void
    @Environment(\.notchMotionReduced) private var reduceMotion
    private var availableMedia: Bool { state.hasMediaSession || !interactive }
    private var agendaHasEvents: Bool { !agenda.upcoming.isEmpty || !interactive }

    init(state: CoveState, layout: HomeLayout, interactive: Bool = true, immersive: @escaping () -> Void = {}) {
        self.state = state
        self.agenda = state.agenda
        self.layout = layout
        self.interactive = interactive
        self.immersive = immersive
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
                            HomeTileView(state: state, tile: tile, interactive: interactive, immersive: immersive)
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
    @ObservedObject var state: CoveState
    let tile: HomeLayout.Tile
    let interactive: Bool
    let immersive: () -> Void
    @State private var showsControls = false
    @State private var mediaSection: MediaSection = .player

    var body: some View {
        Group {
            if tile.size == .small {
                smallTile
            } else {
                switch tile.widget {
                case .media: HomeNowPlaying(media: state.media, queue: state.localQueue,
                                            artworkTint: state.advanced.options.artworkTint,
                                            baseTint: state.experience.accentColor, open: open)
                case .agenda: HomeAgenda(agenda: state.agenda, open: open)
                case .month: HomeMonth(agenda: state.agenda, open: open)
                case .focus, .timer: timer
                case .weather: HomeWeather(weather: state.weather, open: open)
                case .notes: HomeNotes(workspace: state.workspace, open: open)
                case .reminders: HomeReminders(store: state.reminders, open: open)
                case .system: HomeSystem(open: open)
                case .clipboard: HomeClipboard(workspace: state.workspace, open: open)
                case .camera where showsControls && tile.size == .wide:
                    CameraMirror(expanded: state.expanded, dismiss: { showsControls = false })
                case .awake: HomeAwake(store: state.awake, open: open)
                case .agents: AgentStatusView(compact: true, open: open)
                default: shortcut(compact: false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .popover(isPresented: Binding(
            get: { showsControls && !(tile.widget == .camera && tile.size == .wide) },
            set: { showsControls = $0 }), arrowEdge: .bottom) {
                widgetControls
                    .padding(11)
                    .preferredColorScheme(.dark)
                    .foregroundStyle(paper)
        }
    }

    private func open() {
        guard interactive else { return }
        switch tile.widget {
        case .agenda, .month: state.showCalendarDetail(tile.widget)
        case .shelf: state.showPage(.dropBox)
        default: showsControls = true
        }
    }

    @ViewBuilder private var widgetControls: some View {
        switch tile.widget {
        case .media:
            MediaView(media: state.media, queue: state.localQueue, preferences: state.advanced,
                      section: $mediaSection, immersive: immersive)
                .frame(width: 330, height: mediaSection == .player ? 148 : 245)
        case .timer, .focus:
            FocusTimerView(state: state, size: .wide, prominent: true)
                .frame(width: 270)
        case .camera:
            CameraMirror(expanded: showsControls && state.expanded, dismiss: { showsControls = false })
                .frame(width: 290, height: 195)
        case .clipboard:
            ClipboardPanel(store: state.workspace).frame(width: 420, height: 210)
        case .notes:
            QuickNotes(store: state.workspace).frame(width: 330, height: 190)
        case .weather:
            NotchWeatherView(store: state.weather).frame(width: 310, height: 175)
        case .system:
            SystemView(weather: state.weather, expanded: showsControls).frame(width: 390, height: 230)
        case .awake:
            StayAwakeView(store: state.awake).frame(width: 260, height: 125)
        case .agents:
            AgentStatusView().frame(width: 330, height: 200)
        case .tools:
            QuickToolsView().frame(width: 350, height: 210)
        case .shortcuts:
            ShortcutsView().frame(width: 350, height: 200)
        case .reminders:
            RemindersPanel(store: state.reminders).frame(width: 350, height: 210)
        case .agenda, .month, .shelf: EmptyView()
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

private struct HomeNowPlaying: View {
    @ObservedObject var media: MediaStore
    @ObservedObject var queue: LocalPlaybackQueue
    let artworkTint: Bool
    var baseTint = accent
    let open: () -> Void
    @AppStorage("Notch.mediaArtwork") private var showsArtwork = true
    @AppStorage("Notch.mediaIndicator") private var showsIndicator = true
    @State private var seekDraft: Double?
    @Environment(\.notchIsClosing) private var isClosing
    private var local: Bool { queue.playing || !media.live && queue.current != nil }
    private var playing: Bool { local ? queue.playing : media.track?.playing == true }
    private var title: String? { local ? queue.current?.title : media.track?.title }
    private var artist: String? { local ? queue.current?.artist : media.track?.artist }
    private var duration: Double { local ? queue.duration : media.track?.duration ?? 0 }
    private var tint: Color { !local && artworkTint ? media.artworkAccent.map(Color.init(nsColor:)) ?? baseTint : baseTint }

    var body: some View {
        if title == nil {
            Button(action: open) {
                HStack(spacing: 7) {
                    Image(systemName: "waveform").font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Now Playing").font(.system(size: 11, weight: .semibold))
                        Text(media.connectionIssue ?? "Idle").font(.system(size: 9)).foregroundStyle(muted).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(NotchButtonStyle(radius: 8))
            .accessibilityLabel("Now Playing, " + (media.connectionIssue ?? "idle"))
            .help("Open Now Playing")
        } else {
            VStack(alignment: .leading, spacing: 6) {
                Button(action: open) {
                    HStack(spacing: 8) {
                        if showsArtwork { NotchArtwork(image: local ? queue.artwork : media.artwork, size: 40, radius: 9) }
                        VStack(alignment: .leading, spacing: 3) {
                            Text(title ?? "Now Playing").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                            if let artist, !artist.isEmpty { Text(artist).font(.system(size: 11)).foregroundStyle(muted).lineLimit(1) }
                        }
                        Spacer(minLength: 0)
                        if showsIndicator && title != nil { PlaybackMark(playing: playing, color: tint) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NotchButtonStyle(radius: 9))
                .help("Open Now Playing")

                if duration > 0 {
                    TimelineView(.animation(minimumInterval: 0.25, paused: !playing || isClosing)) { _ in
                        let canSeek = local || media.canSeek
                        let elapsed = local ? queue.elapsed : media.elapsedPosition()
                        let position = min(duration, max(0, (canSeek ? seekDraft : nil) ?? elapsed))
                        HStack(spacing: 5) {
                            Text(TimerBoardStore.display(Int(position))).frame(minWidth: 27, alignment: .leading)
                            if canSeek {
                                PlaybackScrubber(fraction: position / duration, keyboardStep: min(1, 5 / duration), color: tint) { fraction, done in
                                    if done {
                                        if local { queue.seek(duration * fraction) }
                                        else { media.seek(to: duration * fraction) }
                                        seekDraft = nil
                                    } else { seekDraft = duration * fraction }
                                }.accessibilityLabel("Playback position")
                            } else {
                                ProgressView(value: position, total: duration)
                                    .tint(tint)
                                    .accessibilityLabel("Playback progress")
                            }
                            Text("−" + TimerBoardStore.display(Int(ceil(duration - position)))).frame(minWidth: 29, alignment: .trailing)
                        }
                        .font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(muted)
                    }
                }
                if title != nil {
                    HStack(spacing: 8) {
                        if local || media.supports(.previous) {
                            NotchTransportButton("Previous track", symbol: "backward.fill", compact: true) {
                                media.send(.previous, local: local ? queue : nil)
                            }
                        }
                        if local || media.supports(.toggle) {
                            NotchTransportButton(playing ? "Pause" : "Play", symbol: playing ? "pause.fill" : "play.fill",
                                                 primary: true, compact: true) {
                                media.send(.toggle, local: local ? queue : nil)
                            }
                        }
                        if local || media.supports(.next) {
                            NotchTransportButton("Next track", symbol: "forward.fill", compact: true) {
                                media.send(.next, local: local ? queue : nil)
                            }.disabled(local && queue.order.upcoming.isEmpty)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .onChange(of: media.track?.id) { _, _ in seekDraft = nil }
            .onChange(of: queue.current?.id) { _, _ in seekDraft = nil }
        }
    }
}

private struct HomeAgenda: View {
    @ObservedObject var agenda: AgendaStore
    let open: () -> Void

    var body: some View {
        let date = Date.now.formatted(.dateTime.weekday(.abbreviated).day())
        VStack(alignment: .leading, spacing: 3) {
            Button(action: open) {
                HStack(spacing: 5) {
                    Image(systemName: "calendar").foregroundStyle(DashboardWidget.agenda.tint)
                    Text(date).foregroundStyle(paper)
                }
                .font(.system(size: 11, weight: .semibold))
                .frame(height: 20)
                .contentShape(Rectangle())
            }
            .buttonStyle(NotchButtonStyle(radius: 5))
            .help("Open Calendar")
            .accessibilityLabel("Calendar")
            .accessibilityValue(date)
            if !agenda.connected {
                Button(action: agenda.connect) {
                    HStack(spacing: 4) {
                        Text(agenda.requestFailed ? "Retry Calendar…" : agenda.accessActionTitle).lineLimit(2)
                        Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .semibold))
                    }
                    .foregroundStyle(muted)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(NotchButtonStyle(radius: 5))
                .font(.system(size: 11, weight: .medium))
                .disabled(agenda.requesting)
                Spacer(minLength: 0)
            } else {
                if agenda.upcoming.isEmpty {
                    Text("No upcoming events")
                        .font(.system(size: 10)).foregroundStyle(muted).frame(height: 16)
                } else {
                    ForEach(agenda.upcoming.prefix(3)) { event in
                        eventRow(event)
                    }
                }
                Button {
                    agenda.wantsComposer = true
                    open()
                } label: {
                    Label("Add Event", systemImage: "plus")
                        .font(.system(size: 10, weight: .medium))
                        .frame(maxWidth: .infinity).frame(height: 17)
                        .background(.white.opacity(0.07), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(NotchButtonStyle(radius: 9))
                .help("Create a calendar event")
            }
        }
        .padding(.horizontal, 3)
    }

    private func eventRow(_ event: AgendaEvent) -> some View {
        Button {
            agenda.date = event.start
            open()
        } label: {
            HStack(spacing: 5) {
                Circle().strokeBorder(event.color.map { Color(cgColor: $0) } ?? accent, lineWidth: 1.4)
                    .frame(width: 8, height: 8).accessibilityHidden(true)
                Text(event.title).lineLimit(1)
                Spacer(minLength: 1)
                Text(event.allDay ? "All day" : event.start.formatted(.dateTime.hour().minute()))
                    .foregroundStyle(muted).font(.system(size: 9, design: .monospaced)).fixedSize()
            }
            .font(.system(size: 10.5, weight: .medium))
            .padding(.horizontal, 5).frame(height: 17)
            .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
        }
        .buttonStyle(NotchButtonStyle(radius: 5))
        .help(event.title)
    }
}

private struct HomeMonth: View {
    @ObservedObject var agenda: AgendaStore
    let open: () -> Void
    private let calendar = Calendar.current

    var body: some View {
        let start = calendar.dateInterval(of: .month, for: agenda.date)?.start ?? agenda.date
        let offset = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        let days = calendar.range(of: .day, in: .month, for: start)?.count ?? 0
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                HomeHeading(start.formatted(.dateTime.month(.abbreviated)), icon: "calendar", tint: DashboardWidget.month.tint, action: open)
                Spacer(minLength: 0)
                IconAction("Previous month", icon: "chevron.left", diameter: 20) { month(-1) }
                IconAction("Next month", icon: "chevron.right", diameter: 20) { month(1) }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 6), spacing: 1), count: 7), spacing: 1) {
                ForEach(0..<7) { index in
                    Text(calendar.veryShortStandaloneWeekdaySymbols[(index + calendar.firstWeekday - 1) % 7])
                        .foregroundStyle(muted).frame(height: 10)
                }
                ForEach(0..<(offset + days), id: \.self) { index in
                    if index < offset { Color.clear.frame(height: 12) }
                    else if let date = calendar.date(byAdding: .day, value: index - offset, to: start) {
                        let selected = calendar.isDate(date, inSameDayAs: agenda.date)
                        Button {
                            agenda.date = date
                            open()
                        } label: {
                            Text("\(index - offset + 1)")
                                .foregroundStyle(selected ? .black : paper)
                                .frame(maxWidth: .infinity).frame(height: 12)
                                .background(selected ? DashboardWidget.month.tint : .clear, in: Capsule())
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                            .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                    }
                }
            }.font(.system(size: 9, weight: .medium, design: .monospaced))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 3)
    }

    private func month(_ delta: Int) {
        if let date = calendar.date(byAdding: .month, value: delta, to: agenda.date) { agenda.date = date }
    }
}

private struct HomeWeather: View {
    @ObservedObject var weather: WeatherStore
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HomeHeading(weather.city?.name ?? "Weather", icon: weather.current?.conditions.icon ?? "cloud.sun.fill",
                        tint: DashboardWidget.weather.tint, action: open)
            if let current = weather.current {
                let temperature = weather.fahrenheit ? current.temperature_2m * 1.8 + 32 : current.temperature_2m
                Text("\(Int(temperature.rounded()))°").font(.system(size: 31, weight: .medium, design: .rounded))
                Text(current.conditions.title).font(.system(size: 11)).foregroundStyle(muted)
            } else {
                Text("Open Weather to choose a city.").font(.system(size: 11)).foregroundStyle(muted)
            }
            Spacer(minLength: 0)
        }
        .task { weather.refresh() }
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
