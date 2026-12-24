import AppKit
import SwiftUI

struct SettingsAppearancePreview: View {
    @ObservedObject var state: DynamicNotchState
    @ObservedObject var media: MediaStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    private var artworkColor: Color {
        if state.advanced.options.artworkTint, let color = media.artworkAccent {
            return Color(nsColor: color)
        }
        return state.experience.accentColor
    }

    private var glassOpacity: Double {
        if state.classicAppearance || reduceTransparency { return 1 }
        return (state.experience.glass ? 0.94 : 0.97) - state.experience.transparency * 0.43
    }

    var body: some View {
        let base = scheme == .dark ? Color(red: 0.13, green: 0.15, blue: 0.20) : Color(red: 0.40, green: 0.48, blue: 0.62)
        HStack(alignment: .top, spacing: 0) {
            preview("Compact") { compact }
            preview("Expanded") { expanded }
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.white)
        .frame(height: 118)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 10).fill(LinearGradient(colors: [base, artworkColor.opacity(0.66), base],
                                                                    startPoint: .topLeading, endPoint: .bottomTrailing))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Live preview of the compact and expanded notch")
    }

    private func preview<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 8) {
            content()
            Spacer()
            Text(title)
        }
        .frame(maxWidth: .infinity)
    }

    private var compact: some View {
        DynamicNotchSilhouette(capHeight: 12, notched: true, radius: 10)
            .fill(.black)
            .frame(width: 102 * state.experience.compactWidth, height: 23 * state.experience.compactHeight)
            .overlay(alignment: .trailing) {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(artworkColor)
                    .padding(.trailing, 10)
            }
    }

    private var expanded: some View {
        let profile = state.advanced.options.defaultDisplay
        let shape = DynamicNotchSilhouette(capHeight: 16, notched: true, radius: state.advanced.options.radius * 0.64)
        let gradient = LinearGradient(colors: [.black, .black, Color.black.opacity(glassOpacity)],
                                      startPoint: .top, endPoint: .bottom)
        return VStack(spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "music.note").foregroundStyle(artworkColor)
                Text("Now Playing").fontWeight(.semibold)
                Spacer()
                Image(systemName: "waveform").foregroundStyle(artworkColor)
            }
            Capsule().fill(.white.opacity(0.18)).frame(height: 3)
                .overlay(alignment: .leading) { Capsule().fill(artworkColor).frame(width: 38) }
            HStack(spacing: 12) {
                Image(systemName: "backward.fill")
                Image(systemName: "play.fill")
                Image(systemName: "forward.fill")
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, 15)
        .padding(.bottom, 9)
        .frame(width: 160 * profile.widthScale, height: 76 * profile.heightScale)
        .background { shape.fill(gradient) }
    }
}

struct SettingsHomePreview: View {
    @ObservedObject var state: DynamicNotchState
    @ObservedObject private var agenda: AgendaStore

    init(state: DynamicNotchState) {
        self.state = state
        self.agenda = state.agenda
    }

    var body: some View {
        let layout = state.homePresentationLayout
        let agendaHasEvents = !agenda.upcoming.isEmpty
        let width = max(1, layout.measured(mediaAvailable: state.hasMediaSession, agendaHasEvents: agendaHasEvents).width)
        GeometryReader { geometry in
            let proportion = min(0.60, max(0.16, (geometry.size.width - 27) / width))
            ScrollView(.horizontal) {
                HStack(spacing: 5) {
                    ForEach(layout.columns.compactMap(\.first)) { first in
                        if let index = layout.columnIndex(first.widget) {
                            let column = layout.columns[index]
                            VStack(spacing: 5) {
                                ForEach(column) { tile in
                                    VStack(spacing: 4) {
                                        Image(systemName: tile.widget.icon).foregroundStyle(tile.widget.tint)
                                        if proportion >= 0.34 {
                                            Text(tile.widget.title).font(.system(size: 9)).lineLimit(1)
                                        }
                                    }
                                    .padding(.horizontal, 3)
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .background(.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 7))
                                }
                            }
                            .frame(width: layout.columnWidth(column, mediaAvailable: state.hasMediaSession,
                                                             agendaHasEvents: agendaHasEvents) * proportion)
                        }
                    }
                    if layout.tiles.isEmpty { Text("Home is empty").font(.caption) }
                }
                .padding(10)
                .frame(minWidth: geometry.size.width, minHeight: geometry.size.height)
            }
            .scrollIndicators(.hidden)
        }
        .frame(height: 100)
        .foregroundStyle(.white)
        .background(.black, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Home layout preview")
        .accessibilityValue(layout.tiles.map { $0.widget.title }.joined(separator: ", "))
    }
}
