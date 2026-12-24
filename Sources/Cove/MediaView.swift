import AppKit
import SwiftUI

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
    let action: () -> Void
    @Environment(\.notchMotionReduced) private var reduceMotion

    init(_ title: String, symbol: String, primary: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.primary = primary
        self.action = action
    }

    var body: some View {
        let size: CGFloat = primary ? 31 : 28
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: primary ? 19 : 14, weight: .semibold))
                .foregroundStyle(primary ? .white : paper.opacity(0.88))
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: size, height: size)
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

struct HomeNowPlaying: View {
    @ObservedObject var media: MediaStore
    let artworkTint: Bool
    var baseTint = accent
    @AppStorage("Notch.mediaArtwork") private var showsArtwork = true
    @AppStorage("Notch.mediaIndicator") private var showsIndicator = true
    @State private var seekDraft: Double?
    @State private var showOutput = false
    @State private var showRecent = false
    @Environment(\.notchIsClosing) private var isClosing

    private var tint: Color { artworkTint ? media.artworkAccent.map(Color.init(nsColor:)) ?? baseTint : baseTint }

    var body: some View {
        Group {
            if let track = media.track {
                VStack(alignment: .leading, spacing: 3) {
                    Button(action: media.openPlayer) {
                        HStack(spacing: 8) {
                            if showsArtwork { NotchArtwork(image: media.artwork, size: 40, radius: 8) }
                            VStack(alignment: .leading, spacing: 2) {
                                ScrollingTrackTitle(title: track.title)
                                if !track.artist.isEmpty {
                                    Text(track.artist).font(.system(size: 11)).foregroundStyle(muted).lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            if showsIndicator { PlaybackMark(playing: track.playing, color: tint) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(track.title), \(track.artist). Open \(media.source.rawValue)")
                    .help("Open in \(media.source.rawValue)")
                    .contextMenu { playbackMenu }

                    if track.duration > 0 {
                        TimelineView(.animation(minimumInterval: 0.25, paused: !track.playing || isClosing)) { _ in
                            let duration = track.duration
                            let position = min(duration, max(0, seekDraft ?? media.elapsedPosition()))
                            HStack(spacing: 5) {
                                Text(time(position))
                                if media.canSeek {
                                    PlaybackScrubber(fraction: position / duration, keyboardStep: min(1, 5 / duration), color: tint) { fraction, done in
                                        if done { media.seek(to: duration * fraction) }
                                        seekDraft = done ? nil : duration * fraction
                                    }
                                    .accessibilityLabel("Playback position")
                                    .accessibilityValue(time(position))
                                } else {
                                    GeometryReader { bounds in
                                        Capsule().fill(.white.opacity(0.16))
                                            .overlay(alignment: .leading) {
                                                Capsule().fill(tint).frame(width: bounds.size.width * position / duration)
                                            }
                                    }
                                    .frame(height: 4)
                                }
                                Text("−" + time(ceil(duration - position)))
                            }
                            .font(.system(size: 9, weight: .medium)).monospacedDigit().foregroundStyle(muted)
                        }
                    }
                    HStack(spacing: 8) {
                        if media.supports(.previous) {
                            NotchTransportButton("Previous track", symbol: "backward.fill") { media.send(.previous) }
                        }
                        if media.supports(.toggle) {
                            NotchTransportButton(track.playing ? "Pause" : "Play",
                                                 symbol: track.playing ? "pause.fill" : "play.fill", primary: true) {
                                media.send(.toggle)
                            }
                        }
                        if media.supports(.next) {
                            NotchTransportButton("Next track", symbol: "forward.fill") { media.send(.next) }
                        }
                        NotchTransportButton("Sound Output", symbol: "speaker.wave.2") { showOutput.toggle() }
                            .popover(isPresented: $showOutput, arrowEdge: .bottom) {
                                SoundOutputView().preferredColorScheme(.dark)
                            }
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "waveform").foregroundStyle(tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Now Playing").font(.system(size: 11, weight: .semibold))
                        Text(media.connectionIssue ?? "Idle").font(.system(size: 10)).foregroundStyle(muted).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contextMenu { playbackMenu }
            }
        }
        .onChange(of: media.track?.id) { _, _ in seekDraft = nil }
        .popover(isPresented: $showRecent, arrowEdge: .bottom) {
            RecentTracksView(media: media).preferredColorScheme(.dark)
        }
    }

    @ViewBuilder private var playbackMenu: some View {
        if let options = media.musicOptions {
            Toggle("Shuffle", isOn: Binding(get: { options.shuffle }, set: media.setMusicShuffle))
            Picker("Repeat", selection: Binding(get: { options.repeatMode }, set: media.setMusicRepeat)) {
                ForEach(MusicRepeat.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            Toggle("Favorite track", isOn: Binding(get: { options.favorite }, set: media.setMusicFavorite))
            Divider()
        }
        Button("Recent Tracks") { showRecent = true }
    }

    private func time(_ seconds: Double) -> String {
        let value = Int(min(864_000, max(0, seconds)))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

private struct ScrollingTrackTitle: View {
    let title: String
    @State private var start = Date.now
    @Environment(\.notchMotionReduced) private var reduceMotion
    @Environment(\.notchIsClosing) private var isClosing

    var body: some View {
        let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let width = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        GeometryReader { bounds in
            if width <= bounds.size.width || reduceMotion || isClosing {
                Text(title).lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                let span = width + 24
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    let phase = max(0, context.date.timeIntervalSince(start)).truncatingRemainder(dividingBy: span / 24 + 1)
                    HStack(spacing: 24) {
                        Text(title).frame(width: width, alignment: .leading)
                        Text(title).frame(width: width, alignment: .leading)
                    }
                    .fixedSize()
                    .offset(x: -max(0, phase - 1) * 24)
                    .frame(width: bounds.size.width, height: bounds.size.height, alignment: .leading)
                    .mask(LinearGradient(stops: [.init(color: .white, location: 0.0),
                                                 .init(color: .white, location: 0.92),
                                                 .init(color: .clear, location: 1)],
                                         startPoint: .leading, endPoint: .trailing))
                }
            }
        }
        .frame(height: 17)
        .font(Font(font))
        .accessibilityHidden(true)
        .onChange(of: title, initial: true) { _, _ in start = .now }
    }
}

private struct RecentTracksView: View {
    @ObservedObject var media: MediaStore
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Recent Tracks").font(.headline)
                Spacer()
                if !media.history.isEmpty {
                    Button("Clear…") { confirmClear = true }.buttonStyle(.borderless)
                }
            }
            if media.history.isEmpty {
                Text("No recent tracks").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(media.history) { item in
                            HStack {
                                NotchArtwork(image: item.artwork.flatMap(NSImage.init(data:)), size: 28, radius: 5)
                                VStack(alignment: .leading) {
                                    Text(item.track.title)
                                    Text(item.track.artist).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Text(item.source.rawValue).foregroundStyle(.secondary)
                            }
                            .font(.caption).lineLimit(1)
                        }
                    }
                }
                .frame(height: min(CGFloat(media.history.count) * 34, 186))
            }
        }
        .padding(12).frame(width: 280)
        .confirmationDialog("Clear recently played tracks?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive, action: media.clearHistory)
        }
    }
}
