import AppKit
import SwiftUI
import UniformTypeIdentifiers

let ink = NotchDesign.panel
let raised = NotchDesign.control
let line = NotchDesign.separator
let paper = NotchDesign.primaryText
let muted = NotchDesign.secondaryText
let peach = NotchDesign.timer
let accent = NotchDesign.accent

struct DynamicNotchRoot: View {
    @ObservedObject var state: DynamicNotchState
    @ObservedObject var media: MediaStore
    @ObservedObject var weather: WeatherStore
    let layout: DisplayLayout
    let open: () -> Void
    let close: () -> Void
    var navigate: ((NotchPage) -> Void)?
    var escape: (() -> Bool)?
    var editDashboard: () -> Void = {}
    var settings: () -> Void = {}
    var widgetSettings: (DashboardWidget) -> Void = { _ in }
    @AppStorage("Notch.mediaArtwork") private var playerArtwork = true
    @AppStorage("Notch.compactMediaArtwork") private var compactArtwork: Bool?
    private var showsArtwork: Bool { compactArtwork ?? playerArtwork }
    @AppStorage("Notch.mediaIndicator") private var showsIndicator = true
    @AppStorage("Notch.idleMark") private var idleMark = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.notchMotionReduced) private var reduceMotion
    @State private var retainPreviewRow = false
    private var animationReduced: Bool { reduceMotion || state.experience.reduceMotion }

    private var surfaceMode: NotchSurfaceMode {
        .resolve(prefersGlass: state.experience.glass,
                 solid: state.classicAppearance || reduceTransparency || contrast == .increased)
    }

    private var lightSurroundings: Bool {
        switch state.experience.appearance {
        case .light: true
        case .dark: false
        case .system: NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        }
    }

    var body: some View {
        let target = state.frame(in: layout, presentation: state.expandedPresentation)
        let dropBoxHeaderInCap = state.page == .dropBox &&
            dropBoxHasCapClearance(width: target.width, cameraWidth: layout.notchWidth ?? 0)
        let top = layout.capHeight + ((state.detail != nil || dropBoxHeaderInCap) ? 0 : isHome ? 3 : 1)
        let bottom: CGFloat = dropBoxHeaderInCap ? 4 : 7
        let content = CGSize(width: max(1, target.width - 2 * contentInset),
                             height: max(1, target.height - top - NotchChrome.dockReserve - bottom))
        GeometryReader { geometry in
            let chrome = layout.chrome(in: CGRect(origin: .zero, size: geometry.size))
            let shape = DynamicNotchSilhouette(capHeight: layout.capHeight, notched: layout.notchWidth != nil,
                                       radius: layout.radius, expansion: chrome.reveal)
            let scale = chrome.contentFit(size: content, inset: contentInset, top: top, bottom: bottom)
            // AppKit text and scroll views need an invertible transform even while hidden.
            let visibleScale = animationReduced ? 1 : max(0.05, scale)
            let trayIsReceiving = state.expanded && state.page == .dropBox && chrome.contentReveal > 0.20
            let dock = chrome.dock(width: NotchDock.width)
            let contentReveal = animationReduced ? chrome.contentReveal
                : chrome.contentReveal * NotchChrome.ease((scale - 0.50) / 0.40)
            let canInteract = state.expanded && contentReveal > 0.40 && scale > 0.62
            let capHeight = min(geometry.size.height, layout.compactSize.height)
            let reveal = NotchChrome.ease((geometry.size.height - capHeight - NotchInteraction.hoverDepth) / NotchInteraction.previewHeight)
            let previewRoom = reveal > 0 && chrome.reveal < 0.25
            let peek = state.compactActivity == .playback && (state.compactMediaPreview || retainPreviewRow)
                ? reveal * max(0, 1 - 4 * chrome.reveal) : 0

            ZStack(alignment: .top) {
                ZStack(alignment: .top) {
                    background(shape: shape, reveal: chrome.reveal)
                    if state.expanded || chrome.contentReveal > 0.001 {
                        ZStack(alignment: .top) {
                            panelContent(dropBoxHeaderInCap: dropBoxHeaderInCap)
                                .frame(width: content.width, height: content.height, alignment: .top)
                                .id(state.route)
                                .transition(animationReduced ? .identity : NotchMotion.detailContent)
                        }
                        .animation(animationReduced ? nil : NotchMotion.route, value: state.route)
                        .frame(width: content.width, height: content.height, alignment: .top)
                        .scaleEffect(visibleScale, anchor: .top)
                        .position(x: chrome.surface.midX, y: top + content.height / 2)
                        .opacity(contentReveal)
                        .allowsHitTesting(canInteract || trayIsReceiving)
                        .accessibilityHidden(!canInteract)
                    }
                }
                .frame(width: chrome.surface.width, height: max(1, chrome.surface.height), alignment: .top)
                .clipShape(shape)
                .position(x: chrome.surface.midX, y: chrome.surface.midY)

                if state.expanded || chrome.dockReveal > 0.001 {
                    NotchDock(state: state, lightSurroundings: lightSurroundings, navigate: showPage)
                        .position(x: dock.midX, y: dock.midY)
                        .opacity(chrome.dockReveal)
                        .allowsHitTesting(state.expanded && chrome.dockIsVisible)
                        .accessibilityHidden(!state.expanded || !chrome.dockIsVisible)
                }
                cap(width: min(geometry.size.width, state.compactActivity.isIdle ? layout.idleSize.width : liveCapWidth), height: capHeight,
                    rowWidth: geometry.size.width, previewReveal: peek, contentOpacity: (1 - chrome.reveal) * capReveal(at: geometry.size.width),
                    showsContent: chrome.reveal < 0.96)
                if state.expanded || contentReveal > 0.001 {
                    if dropBoxHeaderInCap {
                        dropBoxCapHeader(contentOpacity: chrome.contentReveal, interactive: canInteract)
                    }
                    IconAction(state.detail == .dynamicWeather ? "Dynamic Weather Settings" : "Settings",
                               icon: "gearshape", diameter: 22) {
                        if state.detail == .dynamicWeather { widgetSettings(.dynamicWeather) }
                        else { settings() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(.top, 4).padding(.trailing, 14)
                    .opacity(contentReveal)
                    .allowsHitTesting(canInteract)
                    .accessibilityHidden(!canInteract)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .clipped()
            .onChange(of: previewRoom) { _, room in
                if !room && !state.compactMediaPreview { retainPreviewRow = false }
            }
            .onChange(of: state.compactMediaPreview, initial: true) { _, visible in
                if visible || !previewRoom { retainPreviewRow = visible }
            }
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(paper)
        .environment(\.reduceNotchMotion, state.experience.reduceMotion)
        .environment(\.notchSurfaceMode, surfaceMode)
        .environment(\.notchIsClosing, !state.expanded)
        .onExitCommand {
            if let escape { _ = escape() }
            else if state.expanded, NotchInteraction.flag("Notch.dismissEscape", in: state.defaults), !state.goBack() { close() }
        }
        .onChange(of: media.track) { previous, current in
            guard previous?.id != current?.id || previous?.title != current?.title ||
                    previous?.artist != current?.artist || previous?.playing != current?.playing else { return }
            NotchPerformance.signpost.emitEvent("Playback view updated")
        }
        .onChange(of: state.expanded) { _, expanded in
            if expanded { state.agenda.reload() }
        }
        .task(id: state.dropPreviewCanRestore) {
            guard state.dropPreviewCanRestore else { return }
            do { try await Task.sleep(for: .milliseconds(290)) } catch { return }
            if state.endDropPreview() { close() }
        }
    }

    private func capReveal(at width: CGFloat) -> CGFloat {
        if state.compactActivity.isIdle { return 1 }
        return NotchChrome.ease((width - layout.idleSize.width) / max(1, (liveCapWidth - layout.idleSize.width) * 0.70))
    }

    private var liveCapWidth: CGFloat { layout.compactSize(for: state.compactActivity, longTimer: state.compactTimerLong).width }

    private var isHome: Bool { state.page == .home && state.detail == nil }
    private var contentInset: CGFloat {
        if isHome { return layout.notchWidth == nil ? 12 : 13 }
        return NotchDesign.inset + (layout.notchWidth == nil ? 0 : 2)
    }

    private func background(shape: DynamicNotchSilhouette, reveal: Double) -> some View {
        GeometryReader { geometry in
            let cameraBand = min(1, layout.capHeight / max(1, geometry.size.height))
            let bodyDepth = 1 - cameraBand
            let amount = state.experience.transparency * NotchChrome.ease(reveal)

            if surfaceMode == .solid || amount <= 0.002 {
                Color.black
            } else {
                ZStack {
                    if #available(macOS 26, *), surfaceMode == .glass {
                        Color.clear.glassEffect(.regular, in: shape)
                    } else {
                        NotchMaterial(silhouette: shape, strength: amount, light: lightSurroundings)
                    }
                    // Keep the camera band black, with most of the glass exposure at the rim.
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: cameraBand),
                        .init(color: .black.opacity(1 - amount * 0.27), location: cameraBand + bodyDepth * 0.24),
                        .init(color: .black.opacity(max(0.63, 1 - amount * 0.64)),
                              location: cameraBand + bodyDepth * 0.78),
                        .init(color: .black.opacity(1 - amount * 0.88), location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                    let cover = state.detail == .nowPlaying && playerArtwork &&
                        state.advanced.options.artworkTint ? media.displayedArtwork : nil
                    NowPlayingBackdrop(artwork: cover, cameraBand: cameraBand, reveal: reveal * 0.54)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func cap(width: CGFloat, height: CGFloat, rowWidth: CGFloat, previewReveal: CGFloat,
                     contentOpacity: Double, showsContent: Bool) -> some View {
        let cameraWidth = layout.notchWidth ?? 0
        let sideWidth = 2 * NotchInteraction.artworkCenter(in: width, cameraWidth: cameraWidth)
        return Button {
            guard !state.expanded, state.advanced.options.openOnClick else { return }
            state.showPage(.home)
            open()
        } label: {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    if showsContent {
                        leadingActivity.frame(width: sideWidth)
                        Color.clear.frame(width: cameraWidth)
                        trailingActivity.frame(width: sideWidth)
                    } else {
                        Color.clear
                    }
                }
                .frame(width: width, height: height)
                .opacity(contentOpacity)
                if previewReveal > 0, let metadata = state.compactMetadata {
                    compactTrackRow(title: metadata.title, artist: metadata.artist, width: rowWidth)
                        .frame(height: NotchInteraction.previewHeight - 4)
                        .opacity(previewReveal)
                        .offset(y: animationReduced ? 0 : (1 - previewReveal) * -3)
                        .padding(.top, NotchInteraction.hoverDepth * previewReveal)
                        .frame(height: previewReveal * NotchInteraction.previewExtent, alignment: .top)
                        .clipped()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(capLabel)
        .accessibilityHidden(state.expanded)
        .contextMenu {
            Button("Settings…", action: settings)
            Button("Edit Home…", action: editDashboard)
        }
        .onDrop(of: [.fileURL, .url], isTargeted: $state.fileDragTargeted) { providers in
            guard state.widgetIsEnabled(.shelf), state.experience.shelfOpensOnDrag,
                  state.acceptFiles(providers) else { return false }
            state.beginDropPreview()
            open()
            return true
        }
        .onChange(of: state.fileDragTargeted) { _, targeted in
            guard targeted else { return }
            guard state.widgetIsEnabled(.shelf), state.experience.shelfOpensOnDrag else {
                state.fileDragTargeted = false
                return
            }
            state.beginDropPreview()
            open()
        }
    }

    private func compactTrackRow(title: String, artist: String, width: CGFloat) -> some View {
        let artistTextWidth = (artist as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11)]).width
        let artistWidth = min(width * 0.40, ceil(artistTextWidth) + 19)
        return HStack(spacing: 8) {
            Label(title, systemImage: "music.note")
                .fontWeight(.semibold)
                .foregroundStyle(paper)
                .layoutPriority(1)
            if !artist.isEmpty {
                Circle().fill(.white.opacity(0.28)).frame(width: 2, height: 2)
                HStack(spacing: 5) {
                    Image(systemName: "person.fill").frame(width: 11)
                    Text(artist)
                }
                .foregroundStyle(muted)
                .frame(width: artistWidth, alignment: .leading)
            }
        }
        .font(.system(size: 11))
        .lineLimit(1)
        .truncationMode(.tail)
        .padding(.horizontal, 15)
        .frame(width: width)
        .accessibilityHidden(true)
    }

    private var capLabel: String {
        switch state.compactActivity {
        case .playback:
            state.compactMetadata.map { [$0.title, $0.artist, "Open Home"].filter { !$0.isEmpty }.joined(separator: ", ") }
                ?? "Open Home"
        case .fileDrop: "Open Drop Box"
        case .meeting: "Open upcoming meeting"
        case .focus, .focusPlayback: "\(state.mode.title), \(state.remaining / 60) minutes \(state.remaining % 60) seconds remaining"
        case .completed, .completedPlayback: NotchInteraction.completionLabel
        case .namedTimer: "Open focus and timers"
        default: "Open Dynamic Notch"
        }
    }

    @ViewBuilder private var leadingActivity: some View {
        switch state.compactActivity {
        case .playback:
            if showsArtwork {
                NotchArtwork(image: media.displayedArtwork?.image,
                             size: NotchInteraction.artworkSize, radius: 6,
                             direction: media.artworkDirection, isTurning: media.artworkIsTurning)
                    .offset(x: animationReduced ? 0 : state.compactTransportFeedback.map { $0 == .previous ? -2 : 2 } ?? 0)
                    .animation(animationReduced ? nil : NotchMotion.selection, value: state.compactTransportFeedback)
                    .accessibilityHidden(true)
            }
        case .fileDrop: activityIcon("tray.and.arrow.down.fill", color: accent)
        case .battery: activityIcon(state.batteryGlance?.externalPower == true ? "bolt.fill" : "battery.25percent",
                                   color: state.batteryGlance?.externalPower == true ? .green : peach)
        case .focus, .namedTimer: activityIcon("timer", color: FocusMode.timerTint)
        case .completed, .completedPlayback: FocusCompletionGlyph()
        case .focusPlayback:
            HStack(spacing: 4) {
                activityIcon("timer", color: FocusMode.timerTint)
                if showsIndicator { PlaybackMark(playing: state.playbackIsLive, color: FocusMode.timerTint, compact: true) }
            }
        case .meeting: activityIcon("video.fill", color: accent)
        case .idleDecoration:
            if let item = state.idleArt {
                IdleNotchArt(url: item.url, animates: !animationReduced).frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else if idleMark { activityIcon("waveform.path", color: accent) }
        case .otherwise: Color.clear
        }
    }

    @ViewBuilder private var trailingActivity: some View {
        switch state.compactActivity {
        case .playback:
            if showsIndicator {
                let tint = NotchDesign.playbackTint(
                    state.advanced.options.artworkTint ? media.displayedArtwork?.accent : nil,
                    fallback: state.experience.accentColor, contrast: contrast)
                ZStack {
                    if let feedback = state.compactTransportFeedback {
                        activityIcon(feedback == .previous ? "backward.fill" : "forward.fill", color: tint)
                            .transition(.opacity)
                    } else {
                        PlaybackMark(playing: state.playbackIsLive, color: tint, compact: true)
                            .transition(.opacity)
                    }
                }
                .animation(animationReduced ? nil : NotchMotion.hover, value: state.compactTransportFeedback)
            }
        case .fileDrop: activityIcon("arrow.down", color: accent)
        case .battery:
            if let battery = state.batteryGlance { activityText("\(battery.percent)%") }
        case .focus, .focusPlayback:
            activityText(state.timeText, color: FocusMode.timerTint)
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(state.remaining)))
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: state.remaining)
        case .namedTimer:
            if let deadline = state.timerBoard.nextDeadline {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    activityText(TimerBoardStore.display(max(0, Int(ceil(deadline.timeIntervalSince(context.date))))), color: FocusMode.timerTint)
                }
            }
        case .meeting:
            if let event = state.nextMeeting {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    activityText("\(max(0, Int(ceil(event.start.timeIntervalSince(context.date) / 60))))m")
                }
            }
        case .completed, .completedPlayback:
            Text(NotchInteraction.completionLabel)
                .font(.system(size: 10, weight: .semibold)).lineLimit(1)
                .foregroundStyle(FocusMode.timerTint)
        case .idleDecoration, .otherwise: Color.clear
        }
    }

    private func activityIcon(_ name: String, color: Color) -> some View {
        Image(systemName: name).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
    }

    private func activityText(_ text: String, color: Color = peach) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(color)
    }

    private func showPage(_ page: NotchPage) {
        if let navigate { navigate(page) }
        else { state.showPage(page) }
    }

    private func dropBoxHasCapClearance(width: CGFloat, cameraWidth: CGFloat) -> Bool {
        if cameraWidth <= 0 { return true }
        let sideWing = (width - cameraWidth) / 2
        return sideWing >= 98
    }

    @State private var confirmClearDropBox = false

    @ViewBuilder private func dropBoxCapHeader(contentOpacity: Double, interactive: Bool) -> some View {
        HStack(spacing: 0) {
            Label("Drop Box", systemImage: "tray")
                .font(NotchDesign.heading)
                .foregroundStyle(paper)
                .lineLimit(1)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if !state.files.isEmpty {
                HStack(spacing: 6) {
                    Text(state.files.count.formatted())
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundStyle(muted)
                        .accessibilityLabel("\(state.files.count) items")
                    Menu {
                        Button("Clear Drop Box…", role: .destructive) { confirmClearDropBox = true }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(paper.opacity(0.85))
                            .accessibilityLabel("Drop Box actions")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
                .padding(.trailing, 30)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 14)
        .frame(height: 22)
        .padding(.top, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(contentOpacity)
        .allowsHitTesting(interactive)
        .accessibilityHidden(!interactive)
        .confirmationDialog("Clear Drop Box references?", isPresented: $confirmClearDropBox) {
            Button("Clear Drop Box", role: .destructive, action: state.clearShelf)
        }
    }

    @ViewBuilder private func panelContent(dropBoxHeaderInCap: Bool) -> some View {
        switch state.page {
        case .home:
            if let detail = state.detail {
                NotchDetailView(state: state, detail: detail, widgetSettings: widgetSettings)
            } else {
                HomeView(state: state, edit: editDashboard, settings: settings)
            }
        case .dropBox:
            if state.widgetIsEnabled(.shelf) { ShelfView(state: state, showsHeader: !dropBoxHeaderInCap) }
            else {
                VStack(spacing: 8) {
                    if !dropBoxHeaderInCap { PanelHeader(tab: .shelf) { EmptyView() } }
                    Button("Enable Drop Box in Settings…") { widgetSettings(.shelf) }.buttonStyle(.borderless)
                }
            }
        }
    }

}

struct NotchDock: View {
    @ObservedObject var state: DynamicNotchState
    var lightSurroundings = false
    var navigate: ((NotchPage) -> Void)?
    @Environment(\.notchMotionReduced) private var reduceMotion
    @Environment(\.notchSurfaceMode) private var mode
    @Namespace private var selection

    static let width: CGFloat = 82
    private let slotWidth: CGFloat = 35
    private let gap: CGFloat = 2
    private let lensHeight: CGFloat = 23

    private var lensOffset: CGFloat {
        (slotWidth + gap) / 2 * (state.page == .home ? -1 : 1)
    }

    var body: some View {
        ZStack {
            rail
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            selectionLens
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            buttons
        }
        .frame(width: Self.width, height: NotchChrome.dockHeight)
        .clipShape(Capsule())
        .animation(reduceMotion ? nil : NotchDesign.lensMotion, value: state.page)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Notch navigation")
    }

    @ViewBuilder private var rail: some View {
        let capsule = Capsule()
        if #available(macOS 26, *), mode == .glass {
            capsule.fill(.clear)
                .glassEffect(.regular, in: capsule)
                .overlay { capsule.fill(.black.opacity(lightSurroundings ? 0.53 : 0.36)) }
        } else if mode == .material {
            capsule.fill(.regularMaterial)
                .overlay { capsule.fill(.black.opacity(lightSurroundings ? 0.58 : 0.38)) }
        } else {
            capsule.fill(.black)
                .overlay { capsule.strokeBorder(.white.opacity(0.24), lineWidth: 0.75) }
        }
    }

    @ViewBuilder private var selectionLens: some View {
        if #available(macOS 26, *), mode == .glass {
            GlassEffectContainer(spacing: 0) {
                ZStack {
                    Color.clear
                        .frame(width: slotWidth, height: lensHeight)
                        .glassEffect(.clear.tint(.white.opacity(0.16)), in: .capsule)
                        .glassEffectID("dockSelection", in: selection)
                        .offset(x: lensOffset)
                }
                .frame(width: Self.width, height: NotchChrome.dockHeight)
            }
        } else {
            Capsule().fill(.white.opacity(mode == .solid ? 0.24 : 0.19))
                .frame(width: slotWidth, height: lensHeight)
                .offset(x: lensOffset)
        }
    }

    private var buttons: some View {
        HStack(spacing: gap) {
            ForEach(NotchPage.allCases) { destination in
                let active = destination == state.page
                Button {
                    if let navigate { navigate(destination) }
                    else { state.showPage(destination) }
                } label: {
                    Image(systemName: destination.symbol)
                        .font(NotchDesign.dockSymbol)
                        .foregroundStyle(active ? paper : paper.opacity(0.77))
                        .frame(width: slotWidth, height: lensHeight)
                        .contentShape(Capsule())
                }
                .buttonStyle(NotchButtonStyle(radius: lensHeight / 2))
                .help(destination.title)
                .accessibilityLabel(destination.title)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
    }
}

struct NotchButtonStyle: ButtonStyle {
    var radius: CGFloat = NotchDesign.controlRadius
    var showsHover = true

    func makeBody(configuration: Configuration) -> some View {
        Feedback(label: configuration.label, pressed: configuration.isPressed, radius: radius, showsHover: showsHover)
    }

    private struct Feedback<Label: View>: View {
        let label: Label
        let pressed: Bool
        let radius: CGFloat
        let showsHover: Bool
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.notchMotionReduced) private var reducedMotion

        private var feedback: Double {
            guard enabled else { return 0 }
            return pressed ? 0.11 : hovering ? 0.06 : 0
        }

        var body: some View {
            label
                .background(.white.opacity(feedback), in: RoundedRectangle(cornerRadius: radius, style: .continuous))
                .opacity(enabled ? 1 : 0.46)
                .scaleEffect(enabled && pressed && !reducedMotion ? 0.97 : 1)
                .onHover { if showsHover { hovering = $0 } }
                .animation(reducedMotion ? nil : NotchMotion.hover, value: hovering)
                .animation(reducedMotion ? nil : NotchMotion.press, value: pressed)
        }
    }
}

private struct IdleNotchArt: NSViewRepresentable {
    let url: URL
    let animates: Bool

    func makeNSView(context: Context) -> NSImageView {
        let view = NSImageView()
        view.imageScaling = .scaleProportionallyUpOrDown
        return view
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func updateNSView(_ view: NSImageView, context: Context) {
        if context.coordinator.loaded != url {
            context.coordinator.loaded = url
            view.image = NSImage(contentsOf: url) ?? NSImage(systemSymbolName: "waveform.path", accessibilityDescription: nil)
        }
        view.animates = animates
    }

    final class Coordinator { var loaded: URL? }
}

private struct NotchMaterial: NSViewRepresentable {
    let silhouette: DynamicNotchSilhouette
    let strength: Double
    let light: Bool

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.wantsLayer = true
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.silhouette = silhouette
        let appearance = light ? NSAppearance.Name.aqua : .darkAqua
        if view.appearance?.name != appearance { view.appearance = NSAppearance(named: appearance) }
        view.alphaValue = min(1, strength * 1.35)
        view.updateMask()
    }

    final class Surface: NSVisualEffectView {
        var silhouette: DynamicNotchSilhouette?
        private let maskLayer = CAShapeLayer()

        override func layout() {
            super.layout()
            updateMask()
        }

        func updateMask() {
            guard let silhouette, let layer else { return }
            let size = CGRect(origin: .zero, size: bounds.size)
            let path = silhouette.path(in: size).cgPath
            var flip = CGAffineTransform(translationX: 0, y: size.height).scaledBy(x: 1, y: -1)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            maskLayer.frame = size
            maskLayer.path = isFlipped ? path : path.copy(using: &flip)
            if layer.mask !== maskLayer { layer.mask = maskLayer }
            CATransaction.commit()
        }
    }
}

struct DynamicNotchSilhouette: Shape {
    let capHeight: CGFloat
    let notched: Bool
    var radius = 23.0
    var expansion: CGFloat?
    var animatableData: Double {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let opening = expansion ?? NotchChrome.ease((rect.height - capHeight) / 92)
        let compactRounding = min(15, rect.height / 2)
        let bottomRadius = compactRounding + (radius - compactRounding) * opening
        guard notched else {
            let islandRadius = min(rect.height / 2, 14 + (radius - 14) * opening)
            return RoundedRectangle(cornerRadius: islandRadius, style: .continuous).path(in: rect)
        }

        let shoulderWidth = min(4 + opening * 4, rect.width / 6, rect.height * 0.28)
        let shoulderHeight = min(4 + opening * 6, rect.height * 0.25)
        let left = rect.minX + shoulderWidth
        let right = rect.maxX - shoulderWidth
        let radius = min(bottomRadius, (right - left) / 2, (rect.height - shoulderHeight) / 2)
        let top = rect.minY
        let bottom = rect.maxY
        let quarterCircle = 0.64
        let lip = shoulderWidth * 0.58
        let lipDepth = shoulderHeight * 0.56
        let corner = radius * quarterCircle

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: top))
        path.addLine(to: CGPoint(x: rect.maxX, y: top))
        path.addCurve(to: CGPoint(x: right, y: top + shoulderHeight),
                      control1: CGPoint(x: rect.maxX - lip, y: top),
                      control2: CGPoint(x: right, y: top + shoulderHeight - lipDepth))
        path.addLine(to: CGPoint(x: right, y: bottom - radius))
        path.addCurve(to: CGPoint(x: right - radius, y: bottom),
                      control1: CGPoint(x: right, y: bottom - radius + corner),
                      control2: CGPoint(x: right - radius + corner, y: bottom))
        path.addLine(to: CGPoint(x: left + radius, y: bottom))
        path.addCurve(to: CGPoint(x: left, y: bottom - radius),
                      control1: CGPoint(x: left + radius - corner, y: bottom),
                      control2: CGPoint(x: left, y: bottom - radius + corner))
        path.addLine(to: CGPoint(x: left, y: top + shoulderHeight))
        path.addCurve(to: CGPoint(x: rect.minX, y: top),
                      control1: CGPoint(x: left, y: top + shoulderHeight - lipDepth),
                      control2: CGPoint(x: rect.minX + lip, y: top))
        path.closeSubpath()
        return path
    }
}

struct PanelHeader<Trailing: View>: View {
    let tab: DynamicNotchTab
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            Label(tab == .shelf ? "Drop Box" : tab.rawValue, systemImage: tab.icon)
                .font(NotchDesign.panelTitle)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.horizontal, 3)
        .frame(height: 28)
    }
}

struct PanelSegments<Option: Hashable>: View {
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let selected = option == selection
                Button {
                    selection = option
                } label: {
                    Text(label(option))
                        .font(.system(size: 11, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? paper : muted)
                        .lineLimit(1)
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(selected ? accent.opacity(0.17) : .clear, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(NotchDesign.card, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

struct IconAction: View {
    let title: String
    let icon: String
    let action: () -> Void
    var diameter: CGFloat

    init(_ title: String, icon: String, diameter: CGFloat = 26, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.diameter = diameter
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(NotchDesign.symbol)
                .frame(width: diameter, height: diameter)
                .notchGlass(in: Circle(), tint: .black.opacity(0.20), interactive: true)
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchButtonStyle())
        .help(title)
        .accessibilityLabel(title)
    }
}

struct Action: View {
    let title: String
    let icon: String
    var color: Color = accent
    let action: () -> Void
    @Environment(\.notchSurfaceMode) private var mode

    init(_ title: String, icon: String, color: Color = accent, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.color = color
        self.action = action
    }

    var body: some View {
        if #available(macOS 26, *), mode == .glass {
            Button(action: action) {
                label.foregroundStyle(paper)
            }
            .buttonStyle(.glass(.regular.tint(color.opacity(0.35)).interactive()))
            .buttonBorderShape(.capsule)
            .controlSize(.small)
        } else {
            Button(action: action) {
                label.foregroundStyle(ink)
                    .padding(.horizontal, 10)
                    .frame(height: 27)
                    .background(color, in: Capsule())
                    .contentShape(Rectangle())
            }
            .buttonStyle(NotchButtonStyle(radius: 13))
        }
    }

    private var label: some View {
        Label(title, systemImage: icon)
            .font(NotchDesign.action)
    }
}

struct SectionLabel: View {
    let title: String
    let icon: String
    var color: Color = accent

    init(_ title: String, icon: String, color: Color = accent) {
        self.title = title
        self.icon = icon
        self.color = color
    }

    var body: some View {
        Label(title, systemImage: icon)
            .font(NotchDesign.action)
            .foregroundStyle(color)
            .accessibilityLabel(title)
    }
}

struct EmptyNotice: View {
    let icon: String
    let title: String
    let detail: String
    var tint: Color = accent
    var loading = false

    var body: some View {
        VStack(spacing: 6) {
            if loading {
                ProgressView().controlSize(.small).accessibilityHidden(true)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 23, weight: .light))
                    .foregroundStyle(tint)
                    .accessibilityHidden(true)
            }
            Text(title).font(NotchDesign.heading)
            if !detail.isEmpty {
                Text(detail)
                    .font(NotchDesign.supporting)
                    .foregroundStyle(muted)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    func dynamicNotchCard() -> some View {
        background(NotchDesign.card, in: RoundedRectangle(cornerRadius: NotchDesign.cardRadius, style: .continuous))
    }
}
