import AppKit
import SwiftUI

struct HomeView: View {
    @ObservedObject var state: CoveState
    let edit: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 7) {
            HomeComposition(state: state, layout: state.homeLayout)
            Menu {
                ForEach(state.homeLayouts.layouts) { layout in
                    Button {
                        state.homeLayouts.selected = layout.id
                    } label: {
                        if layout.id == state.homeLayouts.selected { Label(layout.name, systemImage: "checkmark") }
                        else { Text(layout.name) }
                    }
                }
                Divider()
                Button("Edit Home…", action: edit)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 21, height: 22)
                    .background(.white.opacity(0.075), in: Circle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Home layouts")
            .help("Home layouts and editing")
        }
        .contextMenu { Button("Edit Home…", action: edit) }
        .onChange(of: state.homeLayout.contains(.reminders), initial: true) { _, visible in
            state.reminders.setVisible(visible, from: .home)
        }
        .onDisappear { state.reminders.setVisible(false, from: .home) }
    }
}

struct HomeComposition: View {
    @ObservedObject var state: CoveState
    let layout: HomeLayout
    var interactive = true

    var body: some View {
        if layout.columns.isEmpty {
            EmptyNotice(icon: "house", title: "Home is empty", detail: "Choose widgets in Edit Home.")
        } else {
            GeometryReader { geometry in
                let separation = CGFloat(max(0, layout.columns.count - 1)) * 17 + 6
                let columnsWidth = max(1, layout.idealWidth - (separation - 6))
                let scale = min(1, (geometry.size.width - separation) / columnsWidth)
                if scale >= 0.80 {
                    row(scale: scale)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else {
                    ScrollView(.horizontal) { row(scale: 0.88) }
                        .scrollIndicators(.visible)
                }
            }
        }
    }

    private func row(scale: CGFloat) -> some View {
        HStack(spacing: 8) {
            ForEach(layout.columns.compactMap { $0.first }) { first in
                if let index = layout.columnIndex(first.widget) {
                    if index > 0 {
                        Rectangle().fill(.white.opacity(0.095)).frame(width: 1)
                            .padding(.vertical, 12).accessibilityHidden(true)
                    }
                    let column = layout.columns[index]
                    VStack(spacing: 6) {
                        ForEach(column) { tile in
                            HomeTileView(state: state, tile: tile)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .frame(width: (column.map(\.width).max() ?? 112) * scale, alignment: .top)
                }
            }
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 4)
        .allowsHitTesting(interactive)
    }
}

private struct HomeTileView: View {
    @ObservedObject var state: CoveState
    let tile: HomeLayout.Tile

    var body: some View {
        Group {
            if tile.size == .small {
                if tile.widget == .focus { smallFocus }
                else { shortcut(compact: true) }
            } else {
                switch tile.widget {
                case .media: HomeNowPlaying(media: state.media, queue: state.localQueue, artworkTint: state.advanced.options.artworkTint, open: open)
                case .agenda: HomeAgenda(agenda: state.agenda, open: open)
                case .month: HomeMonth(agenda: state.agenda, open: open)
                case .focus: focus
                case .weather: HomeWeather(weather: state.weather, open: open)
                case .notes: HomeNotes(workspace: state.workspace, open: open)
                case .reminders: HomeReminders(store: state.reminders, open: open)
                case .system: HomeSystem(open: open)
                case .timer: HomeTimers(store: state.timerBoard, open: open)
                case .clipboard: HomeCount(workspace: state.workspace, open: open)
                case .awake: HomeAwake(store: state.awake, open: open)
                case .agents: AgentStatusView(compact: true, open: open)
                default: shortcut(compact: false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func open() { state.openWidget(tile.widget) }

    private var smallFocus: some View {
        HStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 2) {
                HomeHeading("Focus", icon: tile.widget.icon, tint: peach, action: open)
                Text(state.timeText).font(.system(size: 12, weight: .medium, design: .monospaced)).foregroundStyle(peach)
            }
            Spacer(minLength: 0)
            IconAction(state.timerRunning ? "Pause focus" : "Start focus",
                       icon: state.timerRunning ? "pause.fill" : "play.fill", diameter: 21, action: state.toggleTimer)
        }
        .padding(.horizontal, 5)
        .frame(maxHeight: .infinity)
    }

    private var focus: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                HomeHeading("Focus", icon: tile.widget.icon, tint: peach, action: open)
                Spacer(minLength: 0)
                if state.mode != .focus {
                    Text(state.mode.rawValue).font(.system(size: 9)).foregroundStyle(muted)
                }
            }
            Spacer(minLength: 0)
            Text(state.timeText).font(.system(size: 26, weight: .medium, design: .rounded))
                .monospacedDigit().foregroundStyle(peach)
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.13))
                    Capsule().fill(peach).frame(width: geometry.size.width * min(1, max(0, state.progress)))
                }
            }.frame(height: 3)
                .accessibilityLabel("Focus progress")
                .accessibilityValue(state.progress.formatted(.percent.precision(.fractionLength(0))))
            HStack(spacing: 6) {
                IconAction(state.timerRunning ? "Pause focus" : "Start focus",
                           icon: state.timerRunning ? "pause.fill" : "play.fill", diameter: 23, action: state.toggleTimer)
                IconAction("Reset focus timer", icon: "arrow.counterclockwise", diameter: 23, action: state.resetTimer)
            }
        }
        .padding(.horizontal, 3)
        .padding(.vertical, 2)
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
    let open: () -> Void
    @AppStorage("Notch.mediaArtwork") private var showsArtwork = true
    @AppStorage("Notch.mediaIndicator") private var showsIndicator = true
    @State private var seekDraft: Double?
    private var local: Bool { queue.playing || !media.live && queue.current != nil }
    private var playing: Bool { local ? queue.playing : media.track?.playing == true }
    private var title: String? { local ? queue.current?.title : media.track?.title }
    private var artist: String? { local ? queue.current?.artist : media.track?.artist }
    private var duration: Double { local ? queue.duration : media.canSeek ? media.track?.duration ?? 0 : 0 }
    private var tint: Color { !local && artworkTint ? media.artworkAccent.map(Color.init(nsColor:)) ?? accent : accent }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: open) {
                HStack(spacing: 8) {
                    if showsArtwork { NotchArtwork(image: local ? queue.artwork : media.artwork, size: 44, radius: 9) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title ?? "Now Playing").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        if let artist, !artist.isEmpty { Text(artist).font(.system(size: 11)).foregroundStyle(muted).lineLimit(1) }
                        else if title == nil { Text("No active playback").font(.system(size: 10)).foregroundStyle(muted) }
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
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    let position = min(duration, max(0, seekDraft ?? (local ? queue.elapsed : media.elapsedPosition())))
                    HStack(spacing: 5) {
                        Text(TimerBoardStore.display(Int(position))).frame(minWidth: 27, alignment: .leading)
                        PlaybackScrubber(fraction: position / duration, keyboardStep: min(1, 5 / duration), color: tint) { fraction, done in
                            if done {
                                if local { queue.seek(duration * fraction) }
                                else { media.seek(to: duration * fraction) }
                                seekDraft = nil
                            } else { seekDraft = duration * fraction }
                        }.accessibilityLabel("Playback position")
                        Text("−" + TimerBoardStore.display(Int(duration - position))).frame(minWidth: 29, alignment: .trailing)
                    }
                    .font(.system(size: 9, weight: .medium, design: .monospaced)).foregroundStyle(muted)
                }
            }
            if title != nil {
                HStack(spacing: 8) {
                    IconAction("Previous track", icon: "backward.fill", diameter: 25) {
                        if local { queue.restart() } else { media.send(.previous) }
                    }
                    IconAction(playing ? "Pause" : "Play", icon: playing ? "pause.fill" : "play.fill", diameter: 29) {
                        if local { queue.toggle() } else { media.send(.toggle) }
                    }
                    IconAction("Next track", icon: "forward.fill", diameter: 25) {
                        if local { queue.skip() } else { media.send(.next) }
                    }.disabled(local && queue.order.upcoming.isEmpty)
                }
                .frame(maxWidth: .infinity)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .onChange(of: media.track?.id) { _, _ in seekDraft = nil }
        .onChange(of: queue.current?.id) { _, _ in seekDraft = nil }
    }
}

private struct HomeAgenda: View {
    @ObservedObject var agenda: AgendaStore
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                HomeHeading("Agenda", icon: "calendar", tint: DashboardWidget.agenda.tint, action: open)
                Spacer(minLength: 0)
                Text(Date.now, format: .dateTime.weekday(.abbreviated).day())
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(muted)
            }
            if !agenda.connected {
                Button("Open Calendar widget", action: open).buttonStyle(.borderless)
                    .foregroundStyle(accent).font(.system(size: 11))
            } else if agenda.upcoming.isEmpty {
                Text("No upcoming events").font(.system(size: 11)).foregroundStyle(muted)
            } else {
                ForEach(agenda.upcoming.prefix(3)) { event in
                    Button {
                        agenda.date = event.start
                        open()
                    } label: {
                        HStack(spacing: 5) {
                            Circle().fill(event.color.map { Color(cgColor: $0) } ?? accent).frame(width: 5, height: 5)
                            Text(event.title).lineLimit(1)
                            Spacer(minLength: 1)
                            Text(event.allDay ? "All day" : event.start.formatted(.dateTime.hour().minute()))
                                .foregroundStyle(muted).font(.system(size: 9, design: .monospaced)).lineLimit(1)
                        }
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 6).frame(height: 21)
                        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(NotchButtonStyle(radius: 5))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 3)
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
            let text = workspace.notes.first(where: \.pinned)?.body ?? workspace.note
            Text(text.isEmpty ? "Open Notes to write." : text)
                .font(.system(size: 11)).foregroundStyle(muted).lineLimit(4)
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

private struct HomeTimers: View {
    @ObservedObject var store: TimerBoardStore
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HomeHeading("Timers", icon: "timer", tint: peach, action: open)
            if store.timers.isEmpty {
                Text("No timers").font(.system(size: 11)).foregroundStyle(muted)
            }
            TimelineView(.periodic(from: .now, by: 1)) { context in
                ForEach(store.timers.prefix(2)) { timer in
                    HStack(spacing: 5) {
                        Text(timer.title).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(TimerBoardStore.display(timer.seconds(at: context.date)))
                            .monospacedDigit().foregroundStyle(peach)
                        IconAction(timer.deadline == nil ? "Start timer" : "Pause timer",
                                   icon: timer.deadline == nil ? "play.fill" : "pause.fill", diameter: 19) {
                            store.toggle(timer.id)
                        }
                    }.font(.system(size: 10))
                }
            }
            Spacer(minLength: 0)
        }
    }
}

private struct HomeCount: View {
    @ObservedObject var workspace: WorkspaceStore
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HomeHeading("Clipboard", icon: "clipboard", tint: DashboardWidget.clipboard.tint, action: open)
            Text(workspace.clips.count == 1 ? "1 clip" : "\(workspace.clips.count.formatted()) clips").font(.system(size: 14, weight: .semibold))
            if let clip = workspace.clips.first {
                Text(clip.category.rawValue).font(.system(size: 10)).foregroundStyle(muted)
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
