import SwiftUI

struct NowPlayingDetail: View {
    @ObservedObject var media: MediaStore
    let artworkTint: Bool
    let baseTint: Color
    let back: () -> Void
    let openDetail: (NotchDetail) -> Void
    @AppStorage("Notch.mediaArtwork") private var showsArtwork = true
    @AppStorage("Notch.mediaIndicator") private var showsIndicator = true
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.notchMotionReduced) private var reduceMotion

    private var tint: Color {
        NotchDesign.playbackTint(artworkTint ? media.artworkAccent : nil, fallback: baseTint, contrast: contrast)
    }

    var body: some View {
        ViewThatFits(in: .vertical) {
            layout
                .fixedSize(horizontal: false, vertical: true)
            ScrollView { layout }
                .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var layout: some View {
        VStack(spacing: 6) {
            HStack(spacing: 7) {
                IconAction("Back to Home", icon: "chevron.left", diameter: 23, action: back)
                Text("Now Playing").font(NotchDesign.caption).foregroundStyle(muted)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if media.isReconnecting {
                    Label("Reconnecting…", systemImage: "arrow.clockwise")
                        .font(NotchDesign.supporting)
                        .foregroundStyle(muted)
                }
                if media.track == nil { moreOptions }
            }
            .frame(height: 23)

            if let track = media.track {
                HStack(spacing: 11) {
                    if showsArtwork {
                        MediaSourceArtwork(media: media, size: 57, radius: 11, playing: track.playing)
                    }
                    metadata(track)
                    if showsIndicator { PlaybackMark(playing: track.playing, color: tint) }
                    if let options = media.musicOptions { favorite(options) }
                    moreOptions
                }
                .frame(height: 57)
                PlaybackPositionView(media: media, track: track, tint: tint, expanded: true)
                transport
            } else {
                EmptyNotice(icon: "waveform", title: "Nothing playing",
                            detail: media.connectionIssue ?? "Start playback in a supported app.", tint: tint)
                    .frame(maxWidth: .infinity, minHeight: 105)
            }
        }
        .padding(.horizontal, 5)
        .padding(.top, 2)
    }

    private func metadata(_ track: MediaTrack) -> some View {
        let labels = MediaLabels(track)
        return VStack(alignment: .leading, spacing: 2) {
            ScrollingTrackTitle(title: labels.title, size: 19, height: 23)
            if !labels.subtitle.isEmpty {
                ScrollingTrackTitle(title: labels.subtitle, size: 12, weight: .regular, height: 16)
                    .foregroundStyle(muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([labels.title, labels.subtitle].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private func favorite(_ options: MusicPlaybackOptions) -> some View {
        let label = options.favorite ? "Remove favorite" : "Favorite track"
        return Button {
            media.setMusicFavorite(!options.favorite)
        } label: {
            Image(systemName: options.favorite ? "star.fill" : "star")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(options.favorite ? tint : muted)
                .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                .frame(width: 25, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchButtonStyle(radius: 13))
        .disabled(!media.live)
        .animation(reduceMotion ? nil : NotchMotion.selection, value: options.favorite)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(options.favorite ? .isSelected : [])
    }

    private var transport: some View {
        GeometryReader { bounds in
            let side = min(87, bounds.size.width * 0.25)
            HStack(spacing: 0) {
                HStack {
                    if let options = media.musicOptions {
                        NotchTransportButton(options.shuffle ? "Turn shuffle off" : "Turn shuffle on", symbol: "shuffle",
                                             expanded: true, tint: options.shuffle ? tint : muted) {
                            media.setMusicShuffle(!options.shuffle)
                        }
                        .disabled(!media.live)
                        .accessibilityAddTraits(options.shuffle ? .isSelected : [])
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: side)
                HStack(spacing: 0) { PlaybackTransport(media: media, expanded: true) }
                    .frame(maxWidth: .infinity)
                HStack(spacing: 0) {
                    Spacer(minLength: 0)
                    if let options = media.musicOptions {
                        NotchTransportButton(options.repeatMode.title, symbol: options.repeatMode == .one ? "repeat.1" : "repeat",
                                             expanded: true, tint: options.repeatMode == .off ? muted : tint) {
                            media.setMusicRepeat(options.repeatMode.next)
                        }
                        .disabled(!media.live)
                        .accessibilityHint("Cycles the repeat mode")
                    }
                    NotchTransportButton("Sound Output", symbol: "speaker.wave.2", expanded: true) { openDetail(.nowPlayingSound) }
                }
                .frame(width: side)
            }
        }
        .frame(height: 39)
    }

    private var moreOptions: some View {
        Menu {
            if let source = media.navigationSource {
                Button("Open in \(source.rawValue)", systemImage: "arrow.up.right.square", action: media.openPlayer)
                Divider()
            }
            Button("Sound Output", systemImage: "speaker.wave.2") { openDetail(.nowPlayingSound) }
            Button("Recent Tracks", systemImage: "clock.arrow.circlepath") { openDetail(.nowPlayingHistory) }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .frame(width: 24, height: 27)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More playback options")
        .accessibilityLabel("More playback options")
    }
}

struct NowPlayingBackdrop: View {
    let artwork: MediaArtwork?
    let cameraBand: CGFloat
    let reveal: CGFloat
    @Environment(\.notchMotionReduced) private var reduceMotion

    var body: some View {
        ZStack {
            if let artwork, let blurred = artwork.backdrop, !artwork.colors.isEmpty {
                GeometryReader { geometry in
                    ZStack {
                        LinearGradient(colors: artwork.colors.map(Color.init(nsColor:)),
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(nsImage: blurred)
                            .resizable()
                            .interpolation(.high)
                            .scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height)
                            .clipped()
                            .opacity(0.27)
                        LinearGradient(colors: [.black.opacity(0.58), .black.opacity(0.22), .black.opacity(0.40)],
                                       startPoint: .top, endPoint: .bottom)
                    }
                }
                .id(ObjectIdentifier(artwork.image))
                .transition(reduceMotion ? .identity : .opacity)
            }
        }
        .mask {
            LinearGradient(stops: [.init(color: .clear, location: 0),
                                   .init(color: .clear, location: cameraBand),
                                   .init(color: .white, location: cameraBand + (1 - cameraBand) * 0.21)],
                           startPoint: .top, endPoint: .bottom)
        }
        .opacity(reveal)
        .animation(reduceMotion ? nil : NotchMotion.artwork, value: artwork.map { ObjectIdentifier($0.image) })
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
