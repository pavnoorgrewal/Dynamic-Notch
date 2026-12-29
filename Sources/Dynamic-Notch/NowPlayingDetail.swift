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
        GeometryReader { geometry in
            if geometry.size.height < 270, let track = media.track {
                ScrollView {
                    layout(artworkSize: min(175, max(1, geometry.size.width - 16)), track: track)
                }
                .scrollBounceBehavior(.basedOnSize)
            } else {
                let size = max(1, min(300, geometry.size.width - 16, geometry.size.height - 181))
                layout(artworkSize: size, track: media.track)
            }
        }
    }

    private func layout(artworkSize: CGFloat, track: MediaTrack?) -> some View {
        VStack(spacing: 7) {
            HStack(spacing: 7) {
                IconAction("Back to Home", icon: "chevron.left", diameter: 24, action: back)
                Text("Now Playing").font(NotchDesign.caption).foregroundStyle(muted)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if track == nil { moreOptions }
            }
            .frame(height: 26)

            if let track {
                VStack(spacing: 8) {
                    if showsArtwork {
                        MediaSourceArtwork(media: media, size: artworkSize, radius: 16, playing: track.playing)
                            .shadow(color: .black.opacity(0.29), radius: 11, y: 6)
                    } else {
                        Rectangle().fill(.clear)
                            .frame(width: artworkSize, height: artworkSize)
                            .overlay {
                                Image(systemName: "waveform")
                                    .font(.system(size: min(artworkSize * 0.28, 54), weight: .medium))
                                    .foregroundStyle(muted)
                            }
                            .accessibilityHidden(true)
                    }
                    metadata(track)
                    PlaybackPositionView(media: media, track: track, tint: tint, expanded: true)
                    transport
                }
                .padding(.horizontal, 5)
                .frame(maxWidth: .infinity)
            } else {
                EmptyNotice(icon: "waveform", title: "Nothing playing",
                            detail: media.connectionIssue ?? "Start playback in a supported app.", tint: tint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.top, 4)
    }

    private func metadata(_ track: MediaTrack) -> some View {
        let labels = MediaLabels(track)
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                ScrollingTrackTitle(title: labels.title, size: 19, height: 23)
                if !labels.subtitle.isEmpty {
                    ScrollingTrackTitle(title: labels.subtitle, size: 12, weight: .regular, height: 16)
                        .foregroundStyle(muted)
                }
            }
            .id(labels)
            .transition(reduceMotion ? .identity : .opacity)
            .modifier(MediaLabelTransition(labels: labels))
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([labels.title, labels.subtitle].filter { !$0.isEmpty }.joined(separator: ", "))
            if showsIndicator { PlaybackMark(playing: track.playing, color: tint) }
            if let options = media.musicOptions {
                let label = options.favorite ? "Remove favorite" : "Favorite track"
                Button {
                    media.setMusicFavorite(!options.favorite)
                } label: {
                    Image(systemName: options.favorite ? "star.fill" : "star")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(options.favorite ? tint : paper)
                        .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                        .frame(width: 26, height: 26)
                        .contentShape(Circle())
                        .notchGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(NotchButtonStyle(radius: 13))
                .animation(reduceMotion ? nil : NotchMotion.selection, value: options.favorite)
                .help(label)
                .accessibilityLabel(label)
                .accessibilityAddTraits(options.favorite ? .isSelected : [])
            }
            moreOptions
        }
        .frame(height: 40)
    }

    private var transport: some View {
        HStack(spacing: 0) {
            if let options = media.musicOptions {
                NotchTransportButton(options.shuffle ? "Turn shuffle off" : "Turn shuffle on", symbol: "shuffle",
                                     expanded: true, tint: options.shuffle ? tint : muted) {
                    media.setMusicShuffle(!options.shuffle)
                }
                .accessibilityAddTraits(options.shuffle ? .isSelected : [])
                .frame(maxWidth: .infinity)
            }
            PlaybackTransport(media: media, expanded: true)
            if let options = media.musicOptions {
                NotchTransportButton(options.repeatMode.title, symbol: options.repeatMode == .one ? "repeat.1" : "repeat",
                                     expanded: true, tint: options.repeatMode == .off ? muted : tint) {
                    media.setMusicRepeat(options.repeatMode.next)
                }
                .accessibilityHint("Cycles the repeat mode")
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 48)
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
                .frame(width: 27, height: 27)
                .notchGlass(in: Circle(), interactive: true)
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
