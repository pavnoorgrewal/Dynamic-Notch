import AppKit
import CoreAudio
import SwiftUI
import UniformTypeIdentifiers

enum MediaSection: Equatable {
    case player, queue, output, lyrics, recent

    var title: String {
        switch self {
        case .player: "Now Playing"
        case .queue: "Playing Next"
        case .output: "Sound Output"
        case .lyrics: "Lyrics"
        case .recent: "Recent Tracks"
        }
    }
}

struct MediaView: View {
    @ObservedObject var media: MediaStore
    @ObservedObject var queue: LocalPlaybackQueue
    @ObservedObject var preferences: AdvancedPreferences
    @Binding var section: MediaSection
    var immersive: () -> Void = {}
    @AppStorage("Notch.mediaArtwork") private var showsArtwork = true
    @AppStorage("Notch.mediaIndicator") private var showsIndicator = true
    private var localPlayer: Bool {
        queue.playing || !media.live && (queue.current != nil || !queue.order.upcoming.isEmpty)
    }
    @State private var seekDraft: Double?
    @State private var confirmClear = false
    @State private var outputs: [OutputDevice] = []
    @State private var selectedOutput: AudioDeviceID = 0
    @Environment(\.notchMotionReduced) private var reduceMotion
    @Environment(\.notchIsClosing) private var isClosing

    var body: some View {
        VStack(spacing: 7) {
            if section == .recent || section == .lyrics {
                HStack(spacing: 7) {
                    IconAction("Back to player", icon: "chevron.left") { section = .player }
                    Text(section.title).font(.system(size: 13, weight: .semibold))
                    Spacer()
                }
                .transition(.opacity)
                if section == .recent { recent.transition(.opacity) }
                else { lyrics.transition(.opacity) }
            } else {
                player
                if section == .queue { playbackQueue.transition(.opacity) }
                if section == .output { outputPicker.transition(.opacity) }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: section)
        .task(id: section == .output) {
            refreshOutputs()
            guard section == .output else { return }
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(3)) }
                catch { return }
                refreshOutputs()
            }
        }
        .onChange(of: preferences.options) { _, options in
            if (!options.showQueue && section == .queue) || (!options.showLyrics && section == .lyrics) {
                section = .player
            }
        }
        .onChange(of: queue.current?.id) { _, _ in seekDraft = nil }
        .onChange(of: localPlayer) { _, _ in seekDraft = nil }
        .onChange(of: media.track?.id) { _, _ in
            seekDraft = nil
            if section == .lyrics { media.fetchLyrics() }
        }
        .confirmationDialog("Clear recently played tracks?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive, action: media.clearHistory)
        }
    }

    private var playbackQueue: some View {
        LocalQueuePanel(queue: queue)
    }

    private var lyrics: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                SectionLabel("Lyrics", icon: "quote.bubble")
                Spacer()
                Button("Import timed lyrics…", action: importLyricFile)
                    .buttonStyle(.borderless).font(.system(size: 11))
            }
            if let lyricMessage = media.lyricImportMessage { Text(lyricMessage).font(.system(size: 11)).foregroundStyle(peach) }
            let timed = media.timedLyrics.isEmpty ? TimedLyric.parse(media.lyrics ?? "") : media.timedLyrics
            if !timed.isEmpty {
                TimelineView(.periodic(from: .now, by: 0.3)) { _ in
                    let active = TimedLyric.activeLine(in: timed, at: media.elapsedPosition())
                    ScrollViewReader { scroll in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 7) {
                                ForEach(timed) { line in
                                    Text(line.text).font(.system(size: 14, weight: line.id == active ? .semibold : .regular))
                                        .foregroundStyle(line.id == active ? paper : muted)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .id(line.id)
                                }
                            }
                        }
                        .onChange(of: active, initial: true) { _, id in
                            if let id {
                                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.24)) {
                                    scroll.scrollTo(id, anchor: .center)
                                }
                            }
                        }
                    }
                }
            } else if let text = media.lyrics {
                ScrollView {
                    Text(text).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            } else {
                EmptyNotice(icon: "quote.bubble", title: media.loadingLyrics ? "Loading lyrics…" : "Lyrics unavailable",
                            detail: "Import an LRC file to follow the track in time.")
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coveCard()
    }

    private func importLyricFile() {
        let panel = NSOpenPanel()
        panel.title = "Import Lyrics for This Track"
        panel.allowedContentTypes = [UTType(filenameExtension: "lrc") ?? .plainText, .plainText]
        if panel.runModal() == .OK, let url = panel.url { media.importLyrics(from: url) }
    }

    private var recent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionLabel("Recently played", icon: "clock.arrow.circlepath")
                Spacer()
                if !media.history.isEmpty {
                    Button("Clear") { confirmClear = true }.buttonStyle(.borderless)
                        .font(.system(size: 11))
                }
            }
            if media.history.isEmpty {
                EmptyNotice(icon: "music.note", title: "No recent tracks", detail: "Play a track in a supported desktop player.")
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(media.history) { entry in
                            HStack(spacing: 8) {
                                if let data = entry.artwork, let cover = NSImage(data: data) {
                                    Image(nsImage: cover).resizable().scaledToFill().frame(width: 28, height: 28)
                                        .clipShape(RoundedRectangle(cornerRadius: 5)).accessibilityHidden(true)
                                } else {
                                    Image(systemName: "music.note").foregroundStyle(accent).frame(width: 28, height: 28)
                                        .accessibilityHidden(true)
                                }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(entry.track.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    Text(entry.track.artist).font(.system(size: 10)).foregroundStyle(muted).lineLimit(1)
                                }
                                Spacer()
                                Text(entry.source.rawValue).font(.system(size: 10)).foregroundStyle(muted)
                            }
                            .padding(.horizontal, 7).padding(.vertical, 3)
                            .background(raised, in: RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(11)
        .coveCard()
    }

    private var playerActions: some View {
        Menu {
            if !localPlayer {
                if preferences.options.showLyrics && media.allowsLyrics {
                    Button("Lyrics") { section = .lyrics; media.fetchLyrics() }
                }
                Button("Recent Tracks") { section = .recent }
                if media.track != nil { Button("Fullscreen Player", action: immersive) }
                if let options = media.musicOptions {
                    Divider()
                    Toggle("Shuffle", isOn: Binding(get: { options.shuffle }, set: media.setMusicShuffle))
                    Picker("Repeat", selection: Binding(get: { options.repeatMode }, set: media.setMusicRepeat)) {
                        ForEach(MusicRepeat.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Toggle("Favorite track", isOn: Binding(get: { options.favorite }, set: media.setMusicFavorite))
                }
            }
            Divider()
            Button("Add Audio Files…", action: queue.addFiles)
            if preferences.options.showQueue { Button("Local Audio Queue") { section = .queue } }
        } label: {
            Image(systemName: "ellipsis.circle").font(.system(size: 13, weight: .medium)).foregroundStyle(muted)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .accessibilityLabel("Player options")
        .help("Player options")
    }

    private var player: some View {
        let external = media.track
        let local = queue.current
        let title = localPlayer ? local?.title : external?.title
        let artist = localPlayer ? local?.artist : external?.artist
        let playing = localPlayer ? queue.playing : media.live && external?.playing == true
        let artwork = localPlayer ? queue.artwork : media.artwork
        let duration = localPlayer ? queue.duration : external?.duration ?? 0
        let baseTint = preferences.options.experience.accentColor
        let tint = preferences.options.artworkTint && !localPlayer ? media.artworkAccent.map(Color.init(nsColor:)) ?? baseTint : baseTint
        if title == nil {
            return AnyView(HStack(spacing: 9) {
                Image(systemName: media.connectionIssue == nil ? "waveform" : "exclamationmark.circle")
                    .font(.system(size: 17, weight: .medium)).foregroundStyle(baseTint)
                VStack(alignment: .leading, spacing: 3) {
                    Text(media.connectionIssue == nil ? "Now Playing" : "Playback connection")
                        .font(.system(size: 13, weight: .semibold))
                    Text(media.connectionIssue ?? "Play media in a supported app.")
                        .font(.system(size: 10)).foregroundStyle(muted).lineLimit(3)
                    if media.connectionIssue != nil {
                        Button("Check Connection", action: media.retryAutomation)
                            .buttonStyle(.borderless).font(.system(size: 10))
                    }
                }
                Spacer(minLength: 3)
                playerActions
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, alignment: .leading))
        }

        return AnyView(VStack(spacing: 6) {
            HStack(spacing: 10) {
                if showsArtwork { cover(artwork) }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title ?? "Now Playing")
                        .font(.system(size: 15, weight: .semibold)).lineLimit(1)
                    if let artist, !artist.isEmpty {
                        Text(artist).font(.system(size: 11)).foregroundStyle(muted).lineLimit(1)
                    }
                    if !localPlayer, let album = external?.album, album != artist {
                        Text(album).font(.system(size: 10)).foregroundStyle(muted.opacity(0.86)).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if showsIndicator, title != nil { PlaybackMark(playing: playing, color: tint) }
                playerActions
            }
            if duration > 0 {
                TimelineView(.animation(minimumInterval: 0.25, paused: !playing || isClosing)) { _ in
                    scrubber(duration: duration, color: tint)
                }
            }

            ZStack {
                HStack {
                    if localPlayer, preferences.options.showQueue {
                        sideButton("Playing Next", "list.bullet", selected: section == .queue) {
                            section = section == .queue ? .player : .queue
                        }
                    }
                    Spacer(minLength: 0)
                    if !outputs.isEmpty || section == .output {
                        sideButton("Sound output", "speaker.wave.2", selected: section == .output) {
                            refreshOutputs()
                            section = section == .output ? .player : .output
                        }
                    }
                }
                transport(playing: playing)
            }
            .frame(height: 30)
        }
        .padding(.horizontal, 2)
        .animation(reduceMotion ? nil : NotchMotion.route, value: title))
    }

    private func scrubber(duration: Double, color: Color) -> some View {
        let position = localPlayer ? queue.elapsed : media.elapsedPosition()
        let canSeek = localPlayer || media.canSeek
        let elapsed = min(duration, max(0, (canSeek ? seekDraft : nil) ?? position))
        return HStack(spacing: 7) {
            Text(time(elapsed)).frame(minWidth: 29, alignment: .leading)
            if canSeek {
                PlaybackScrubber(fraction: elapsed / duration, keyboardStep: 5 / duration, color: color) { fraction, finished in
                    let value = fraction * duration
                    if finished { seek(value); seekDraft = nil }
                    else { seekDraft = value }
                }
                .accessibilityLabel("Playback position")
                .accessibilityValue(time(elapsed))
                .accessibilityAdjustableAction { direction in
                    if direction == .increment || direction == .decrement {
                        seek(min(duration, max(0, elapsed + (direction == .increment ? 10 : -10))))
                    }
                }
            } else {
                ProgressView(value: elapsed, total: duration)
                    .tint(color)
                    .accessibilityLabel("Playback progress")
            }
            Text("−" + time(ceil(duration - elapsed))).frame(minWidth: 33, alignment: .trailing)
        }
        .font(.system(size: 10, weight: .medium, design: .monospaced))
        .foregroundStyle(muted)
    }

    private func seek(_ seconds: Double) {
        if localPlayer { queue.seek(seconds) } else { media.seek(to: seconds) }
    }

    @ViewBuilder private func cover(_ image: NSImage?) -> some View {
        let art = NotchArtwork(image: image, size: 56, radius: 11)
            .accessibilityHidden(true)

        if localPlayer { art }
        else {
            Button(action: media.openPlayer) { art }
                .buttonStyle(.plain)
                .disabled(!media.live || media.source.applicationURL == nil)
                .help("Open \(media.source.rawValue)")
                .accessibilityLabel("Open \(media.source.rawValue) from artwork")
                .simultaneousGesture(DragGesture(minimumDistance: 32).onEnded { drag in
                    guard preferences.options.experience.navigationGestures, media.live,
                          abs(drag.translation.width) > abs(drag.translation.height) * 1.5 else { return }
                    media.send(drag.translation.width < 0 ? .next : .previous)
                })
        }
    }

    private func transport(playing: Bool) -> some View {
        HStack(spacing: 9) {
            if localPlayer || media.supports(.previous) {
                NotchTransportButton(localPlayer ? "Restart track" : "Previous track", symbol: "backward.fill") {
                    media.send(.previous, local: localPlayer ? queue : nil)
                }.disabled(localPlayer && queue.current == nil)
            }
            if localPlayer || media.supports(.toggle) {
                NotchTransportButton(playing ? "Pause" : "Play", symbol: playing ? "pause.fill" : "play.fill", primary: true) {
                    media.send(.toggle, local: localPlayer ? queue : nil)
                }
            }
            if localPlayer || media.supports(.next) {
                NotchTransportButton("Next track", symbol: "forward.fill") {
                    media.send(.next, local: localPlayer ? queue : nil)
                }.disabled(localPlayer && queue.order.upcoming.isEmpty)
            }
        }
    }

    private func sideButton(_ title: String, _ symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? paper : muted)
                .frame(width: 28, height: 26)
                .background(.white.opacity(selected ? 0.16 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(NotchButtonStyle(radius: 14))
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(title)
    }

    private var outputPicker: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("Sound Output").font(.system(size: 12, weight: .semibold))
                Spacer()
                Button("Sound Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.borderless)
                .font(.system(size: 10))
            }
            if outputs.isEmpty {
                Text("No available output devices").font(.system(size: 11)).foregroundStyle(muted)
            } else {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(outputs) { device in
                            let selected = selectedOutput == device.id
                            Button {
                                AudioSettings.select(device.id)
                                refreshOutputs()
                            } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: outputIcon(device.name)).frame(width: 16)
                                    Text(device.name).lineLimit(1)
                                    Spacer(minLength: 3)
                                    if selected { Image(systemName: "checkmark").foregroundStyle(accent) }
                                }
                                .font(.system(size: 11, weight: selected ? .semibold : .medium))
                                .padding(.horizontal, 8).frame(height: 24)
                                .background(.white.opacity(selected ? 0.13 : 0.035), in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(NotchButtonStyle())
                            .accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                }
            }
        }
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func outputIcon(_ name: String) -> String {
        if name.localizedCaseInsensitiveContains("AirPods") { return "airpods" }
        if name.localizedCaseInsensitiveContains("headphone") { return "headphones" }
        if name.localizedCaseInsensitiveContains("MacBook") { return "laptopcomputer" }
        return "speaker.wave.2"
    }

    private func refreshOutputs() {
        outputs = AudioSettings.outputs()
        selectedOutput = AudioSettings.currentOutput()
    }

    private func time(_ seconds: Double) -> String {
        guard seconds.isFinite, (0...864_000).contains(seconds) else { return "–:––" }
        let value = Int(seconds)
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

struct PlaybackScrubber: View {
    let fraction: Double
    let keyboardStep: Double
    let color: Color
    let change: (Double, Bool) -> Void
    @State private var interacting = false
    @State private var pointerFocus = false
    @FocusState private var focused: Bool

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.16)).frame(height: 4)
                Capsule().fill(color.opacity(0.9))
                    .frame(width: max(0, width * fraction), height: 4)
                if interacting {
                    Circle().fill(color).frame(width: 8, height: 8)
                        .offset(x: min(max(0, width - 8), max(0, width * fraction - 4)))
                }
                if focused && !pointerFocus {
                    Capsule().strokeBorder(color.opacity(0.85), lineWidth: 1)
                        .frame(height: 8)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .frame(height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged {
                    pointerFocus = true
                    interacting = true
                    change(min(1, max(0, $0.location.x / max(1, width))), false)
                }
                .onEnded {
                    change(min(1, max(0, $0.location.x / max(1, width))), true)
                    interacting = false
                })
        }
        .frame(height: 18)
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onChange(of: focused) { _, value in if !value { pointerFocus = false } }
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: .down) { press in
            pointerFocus = false
            let delta = press.key == .leftArrow ? -keyboardStep : keyboardStep
            change(min(1, max(0, fraction + delta)), true)
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAdjustableAction { direction in
            if direction == .increment || direction == .decrement {
                let delta = direction == .increment ? keyboardStep : -keyboardStep
                change(min(1, max(0, fraction + delta)), true)
            }
        }
    }
}

struct NotchTransportButton: View {
    let title: String
    let symbol: String
    var primary = false
    var compact = false
    let action: () -> Void
    @Environment(\.notchMotionReduced) private var reduceMotion

    init(_ title: String, symbol: String, primary: Bool = false, compact: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.primary = primary
        self.compact = compact
        self.action = action
    }

    var body: some View {
        let size: CGFloat = compact ? (primary ? 29 : 25) : (primary ? 36 : 32)
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: primary ? (compact ? 14 : 17) : (compact ? 11 : 13), weight: .semibold))
                .foregroundStyle(primary ? .white : paper.opacity(0.88))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(.white.opacity(primary ? 0.12 : 0), in: Circle())
                .contentShape(Circle())
                .animation(reduceMotion ? nil : NotchMotion.press, value: symbol)
        }
        .buttonStyle(NotchButtonStyle(radius: size / 2))
        .help(title)
        .accessibilityLabel(title)
    }
}

struct NotchArtwork: View {
    let image: NSImage?
    let size: CGFloat
    let radius: CGFloat
    @State private var current: NSImage?
    @State private var previous: NSImage?
    @State private var blend: Double = 1
    @Environment(\.notchMotionReduced) private var reduceMotion

    init(image: NSImage?, size: CGFloat, radius: CGFloat) {
        self.image = image
        self.size = size
        self.radius = radius
        _current = State(initialValue: image)
    }

    var body: some View {
        ZStack {
            LinearGradient(colors: [raised, Color(white: 0.10)], startPoint: .topLeading, endPoint: .bottomTrailing)
            cover(previous)
            cover(current).opacity(blend)
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .task(id: image.map(ObjectIdentifier.init)) {
            guard image !== current else { return }
            if image == nil && current != nil && !reduceMotion {
                do { try await Task.sleep(for: NotchMotion.artworkGrace) }
                catch { return }
            }
            guard !Task.isCancelled else { return }
            if reduceMotion {
                previous = nil
                current = image
                blend = 1
            } else {
                previous = current
                blend = 0
                current = image
                withAnimation(NotchMotion.artwork) { blend = 1 }
                do { try await Task.sleep(for: .milliseconds(260)) }
                catch { return }
                previous = nil
            }
        }
    }

    @ViewBuilder private func cover(_ image: NSImage?) -> some View {
        if let image {
            Image(nsImage: image).resizable().scaledToFill().frame(width: size, height: size)
        } else {
            ZStack {
                Color(white: 0.13)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.43, weight: .medium)).foregroundStyle(muted)
            }
        }
    }
}

struct PlaybackMark: View {
    let playing: Bool
    var color = accent
    @Environment(\.notchMotionReduced) private var reduceMotion
    @Environment(\.notchIsClosing) private var isClosing
    var compact = false

    var body: some View {
        let animates = playing && !reduceMotion && (!isClosing || compact)
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animates)) { context in
            HStack(spacing: 2) {
                ForEach(0..<5) { index in
                    let weight = 1 - Double(abs(index - 2)) * 0.19
                    let phase = animates ? context.date.timeIntervalSinceReferenceDate * 6 : 0
                    let pulse = playing ? (1 + sin(phase + Double(index) * 1.12)) / 2 : 0
                    Capsule().fill(color.opacity(playing ? 0.94 : 0.45))
                        .frame(width: 2, height: playing ? 4 + weight * (3 + pulse * 8) : 4)
                }
            }
            .frame(width: 18, height: 15)
        }
        .accessibilityLabel(playing ? "Playing" : "Paused")
    }
}

struct TimedLyric: Identifiable {
    let id: Int
    let start: TimeInterval
    let text: String

    static func parse(_ text: String) -> [Self] {
        let expression = #/\[([0-9]{1,3}):([0-9]{2})(?:[.:]([0-9]{1,3}))?\]/#
        var offset = 0.0
        var values: [(start: TimeInterval, text: String)] = []
        for line in text.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("[offset:"), let end = line.firstIndex(of: "]"),
               let milliseconds = Double(line[line.index(line.startIndex, offsetBy: 8)..<end]) {
                offset = milliseconds / 1000
                continue
            }
            let stamps = line.matches(of: expression)
            guard let last = stamps.last else { continue }
            let lyric = line[last.range.upperBound...].trimmingCharacters(in: .whitespaces)
            for stamp in stamps {
                guard let minutes = Double(stamp.1), let seconds = Double(stamp.2), seconds < 60 else { continue }
                let fraction = stamp.3.flatMap { Double("0." + $0) } ?? 0
                values.append((minutes * 60 + seconds + fraction, lyric))
            }
        }
        return values.enumerated().sorted { first, second in
            first.element.start == second.element.start ? first.offset < second.offset : first.element.start < second.element.start
        }.map { Self(id: $0.offset, start: max(0, $0.element.start + offset), text: $0.element.text) }
    }

    static func activeLine(in lines: [Self], at position: TimeInterval) -> Int? {
        lines.last { $0.start <= position }?.id
    }
}
