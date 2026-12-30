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
                    Capsule().strokeBorder(NotchDesign.focus, lineWidth: 1.5)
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
    var primary: Bool
    var expanded: Bool
    var tint: Color?
    let action: () -> Void
    @Environment(\.notchMotionReduced) private var reduceMotion

    init(_ title: String, symbol: String, primary: Bool = false, expanded: Bool = false, tint: Color? = nil,
         action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.primary = primary
        self.expanded = expanded
        self.tint = tint
        self.action = action
    }

    var body: some View {
        let size: CGFloat = expanded ? (primary ? 39 : 36) : (primary ? 31 : 28)
        Button(action: action) {
            Group {
                if primary {
                    Image(systemName: symbol)
                        .font(.system(size: expanded ? 28 : 19, weight: .semibold))
                        .foregroundStyle(.white)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                } else {
                    (tint ?? paper.opacity(0.88))
                        .mask { Image(systemName: symbol).font(.system(size: expanded ? 19 : 14, weight: .semibold)) }
                }
            }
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
    var playing: Bool? = nil
    @Environment(\.notchMotionReduced) private var reduceMotion

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.18), Color(white: 0.09)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            if let image {
                Image(nsImage: image).resizable().scaledToFill()
                    .frame(width: size, height: size)
                    .id(ObjectIdentifier(image))
                    .transition(reduceMotion ? .identity : .asymmetric(insertion: .opacity, removal: .identity))
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.26, weight: .medium)).foregroundStyle(muted)
                    .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .animation(reduceMotion ? nil : NotchMotion.artwork, value: image.map(ObjectIdentifier.init))
        .scaleEffect(playing == false && !reduceMotion ? 0.87 : 1)
        .opacity(playing == false ? 0.79 : 1)
        .animation(reduceMotion ? nil : NotchMotion.artwork, value: playing)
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
                        .frame(width: 2, height: playing ? 4 + weight * (3 + pulse * 8) : 2)
                }
            }
            .frame(width: 18, height: 15)
            .animation(reduceMotion ? nil : NotchMotion.artwork, value: playing)
        }
        .accessibilityLabel(playing ? "Playing" : "Paused")
    }
}

struct HomeNowPlaying: View {
    @ObservedObject var media: MediaStore
    let artworkTint: Bool
    var baseTint = accent
    let openDetail: (NotchDetail) -> Void
    @AppStorage("Notch.mediaArtwork") private var showsArtwork = true
    @AppStorage("Notch.mediaIndicator") private var showsIndicator = true
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.notchMotionReduced) private var reduceMotion

    private var tint: Color {
        NotchDesign.playbackTint(artworkTint ? media.artworkAccent : nil, fallback: baseTint, contrast: contrast)
    }

    var body: some View {
        Group {
            if let track = media.track {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        if showsArtwork {
                            MediaSourceArtwork(media: media, size: 42, radius: 9, playing: track.playing)
                        }
                        Button {
                            openDetail(.nowPlaying)
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                ScrollingTrackTitle(title: track.title, trackIdentity: media.trackIdentity)
                                if !track.artist.isEmpty {
                                    ScrollingTrackTitle(title: track.artist, size: 11, weight: .regular, height: 15,
                                                        trackIdentity: media.trackIdentity)
                                        .foregroundStyle(muted)
                                }
                            }
                            .frame(maxWidth: .infinity, minHeight: 42, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel([track.title, track.artist].filter { !$0.isEmpty }.joined(separator: ", "))
                        .accessibilityHint("Opens Now Playing in Dynamic Notch")
                        .help("Open Now Playing")
                        if showsIndicator { PlaybackMark(playing: track.playing, color: tint) }
                    }

                    PlaybackPositionView(media: media, track: track, tint: tint)

                    HStack(spacing: 8) {
                        PlaybackTransport(media: media)
                        NotchTransportButton("Sound Output", symbol: "speaker.wave.2") {
                            openDetail(.soundOutput)
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
            } else {
                HStack(spacing: 7) {
                    Image(systemName: "waveform").foregroundStyle(tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Now Playing").font(NotchDesign.caption)
                        Text(media.connectionIssue ?? "Nothing playing")
                            .font(NotchDesign.supporting).foregroundStyle(muted).lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .animation(reduceMotion ? nil : NotchMotion.artwork, value: tint)
        .contextMenu {
            if media.live, let options = media.musicOptions {
                Toggle("Shuffle", isOn: Binding(get: { options.shuffle }, set: media.setMusicShuffle))
                Picker("Repeat", selection: Binding(get: { options.repeatMode }, set: media.setMusicRepeat)) {
                    ForEach(MusicRepeat.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Favorite track", isOn: Binding(get: { options.favorite }, set: media.setMusicFavorite))
                Divider()
            }
            Button("Recent Tracks") { openDetail(.recentTracks) }
        }
    }
}

struct MediaSourceArtwork: View {
    @ObservedObject var media: MediaStore
    let size: CGFloat
    let radius: CGFloat
    let playing: Bool

    var body: some View {
        Button(action: media.openPlayer) {
            NotchArtwork(image: media.artwork, size: size, radius: radius, playing: playing)
                .contentShape(.rect(cornerRadius: radius))
        }
        .buttonStyle(.plain)
        .disabled(media.navigationSource == nil)
        .accessibilityLabel("Open in \(media.source.rawValue)")
        .help("Open in \(media.source.rawValue)")
    }
}

struct MediaLabels: Hashable {
    let title: String
    let artist: String
    let album: String?

    init(_ track: MediaTrack) {
        title = track.title
        artist = track.artist
        album = track.album
    }

    var subtitle: String {
        [artist, album ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct PlaybackTransport: View {
    @ObservedObject var media: MediaStore
    var expanded = false

    var body: some View {
        if media.commands.contains(.previous) {
            NotchTransportButton("Previous track", symbol: "backward.fill", expanded: expanded) {
                media.send(.previous)
            }
            .disabled(!media.live)
            .frame(maxWidth: expanded ? .infinity : nil)
        }
        if media.commands.contains(.toggle) {
            let playing = media.track?.playing == true
            NotchTransportButton(playing ? "Pause" : "Play", symbol: playing ? "pause.fill" : "play.fill",
                                 primary: true, expanded: expanded) {
                media.send(.toggle)
            }
            .disabled(!media.live)
            .frame(maxWidth: expanded ? .infinity : nil)
        }
        if media.commands.contains(.next) {
            NotchTransportButton("Next track", symbol: "forward.fill", expanded: expanded) {
                media.send(.next)
            }
            .disabled(!media.live)
            .frame(maxWidth: expanded ? .infinity : nil)
        }
    }
}

struct PlaybackPositionView: View {
    @ObservedObject var media: MediaStore
    let track: MediaTrack
    let tint: Color
    var expanded = false
    @State private var seekDraft: Double?
    @Environment(\.notchIsClosing) private var isClosing
    @Environment(\.notchMotionReduced) private var reduceMotion

    var body: some View {
        Group {
            if track.duration > 0 {
                let revision = media.playbackRevision
                TimelineView(.animation(minimumInterval: 0.08, paused: !track.playing || isClosing)) { _ in
                    let elapsed = media.playbackRevision == revision ? media.elapsedPosition() : track.elapsed
                    let position = min(track.duration, max(0, seekDraft ?? elapsed))
                    HStack(spacing: expanded ? 8 : 5) {
                        if expanded { timestamp(time(position)) }
                        else { Text(time(position)) }
                        bar(position: position, revision: revision)
                        let remaining = "−" + time(ceil(track.duration - position))
                        if expanded { timestamp(remaining) }
                        else { Text(remaining) }
                    }
                }
            }
        }
        .font(.system(size: expanded ? 11 : 9, weight: .medium))
        .monospacedDigit()
        .foregroundStyle(muted)
        .frame(height: expanded ? 22 : 18)
        .onChange(of: media.playbackRevision) { _, _ in seekDraft = nil }
    }

    @ViewBuilder private func bar(position: Double, revision: Int) -> some View {
        let fraction = position / track.duration
        if media.canSeek {
            PlaybackScrubber(fraction: fraction, keyboardStep: min(1, 5 / track.duration), color: tint) { fraction, done in
                guard media.playbackRevision == revision, media.canSeek else { return }
                if done { media.seek(to: track.duration * fraction) }
                seekDraft = done ? nil : track.duration * fraction
            }
            .id(revision)
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(time(position)) of \(time(track.duration))")
        } else {
            GeometryReader { bounds in
                Capsule().fill(.white.opacity(0.18))
                    .overlay(alignment: .leading) {
                        Capsule().fill(tint.opacity(0.90)).frame(width: bounds.size.width * fraction)
                    }
            }
            .frame(height: 4)
            .frame(height: 18)
            .accessibilityHidden(true)
        }
    }

    private func timestamp(_ label: String) -> some View {
        Text(label)
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion || seekDraft != nil ? nil : .easeOut(duration: 0.16), value: label)
    }

    private func time(_ seconds: Double) -> String {
        let value = Int(min(864_000, max(0, seconds)))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

struct TrackTitleMarquee {
    let titleWidth: CGFloat
    let viewportWidth: CGFloat
    static let gap: CGFloat = 24
    private let speed = 24.0
    private let hold = 0.9

    var overflows: Bool { viewportWidth > 0 && titleWidth > viewportWidth }

    func offset(at elapsed: TimeInterval) -> CGFloat {
        guard overflows else { return 0 }
        let distance = titleWidth + Self.gap
        let phase = max(0, elapsed).truncatingRemainder(dividingBy: hold + distance / speed)
        return max(0, phase - hold) * speed
    }
}

struct ScrollingTrackTitle: View {
    let title: String
    var size: CGFloat = 13
    var weight: NSFont.Weight = .semibold
    var height: CGFloat = 17
    var trackIdentity: String?
    @State private var start = Date.now
    @Environment(\.notchMotionReduced) private var reduceMotion
    @Environment(\.notchIsClosing) private var isClosing

    var body: some View {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let width = ceil((title as NSString).size(withAttributes: [.font: font]).width)
        GeometryReader { bounds in
            let marquee = TrackTitleMarquee(titleWidth: width, viewportWidth: bounds.size.width)
            if !marquee.overflows || reduceMotion || isClosing {
                Text(title).lineLimit(1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            } else {
                TimelineView(.animation(minimumInterval: 1 / 30)) { context in
                    let offset = marquee.offset(at: context.date.timeIntervalSince(start))
                    let fade = min(0.22, 9 / bounds.size.width)
                    let leadingOpacity = 1 - min(1, offset / 9, max(0, width + TrackTitleMarquee.gap - offset) / 9)
                    HStack(spacing: TrackTitleMarquee.gap) {
                        Text(title).frame(width: width, alignment: .leading)
                        Text(title).frame(width: width, alignment: .leading)
                    }
                    .lineLimit(1)
                    .fixedSize()
                    .offset(x: -offset)
                    .frame(width: bounds.size.width, height: bounds.size.height, alignment: .leading)
                    .mask(LinearGradient(stops: [.init(color: .white.opacity(leadingOpacity), location: 0),
                                                 .init(color: .white, location: fade),
                                                 .init(color: .white, location: 1 - fade),
                                                 .init(color: .clear, location: 1)],
                                         startPoint: .leading, endPoint: .trailing))
                }
            }
        }
        .frame(height: height)
        .font(Font(font))
        .accessibilityHidden(true)
        .contentTransition(reduceMotion ? .identity : .opacity)
        .animation(reduceMotion ? nil : NotchMotion.artwork, value: title)
        .onChange(of: trackIdentity ?? title, initial: true) { _, _ in start = .now }
    }
}

struct RecentTracksView: View {
    @ObservedObject var media: MediaStore
    @State private var confirmClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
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

            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .confirmationDialog("Clear recently played tracks?", isPresented: $confirmClear) {
            Button("Clear history", role: .destructive, action: media.clearHistory)
        }
    }
}
