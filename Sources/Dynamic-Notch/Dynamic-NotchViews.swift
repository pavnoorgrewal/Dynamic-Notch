import AppKit
import SwiftUI
import UniformTypeIdentifiers

let ink = NotchDesign.panel
let raised = Color.white.opacity(0.10)
let line = Color.white.opacity(0.12)
let paper = Color(red: 0.96, green: 0.96, blue: 0.97)
let muted = Color(red: 0.65, green: 0.65, blue: 0.68)
let peach = Color(nsColor: .systemOrange)
let accent = Color(red: 0.69, green: 0.80, blue: 1)

struct DynamicNotchRoot: View {
    @ObservedObject var state: DynamicNotchState
    @ObservedObject var media: MediaStore
    let layout: DisplayLayout
    let open: () -> Void
    let close: () -> Void
    var navigate: ((NotchPage) -> Void)?
    var editDashboard: () -> Void = {}
    var editLibrary: () -> Void = {}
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
    @State private var dropPreview: DropPreview?
    @State private var retainPreviewRow = false
    private struct DropPreview {
        let wasExpanded: Bool
        let route: NotchRoute
    }
    private var animationReduced: Bool { reduceMotion || state.experience.reduceMotion }

    var body: some View {
        GeometryReader { geometry in
            let target = state.frame(in: layout, presentation: state.expandedPresentation)
            let chrome = NotchChrome(bounds: CGRect(origin: .zero, size: geometry.size),
                                     compactHeight: layout.compactSize.height, expandedHeight: target.height,
                                     previewHeight: state.expanded ? 0 : NotchInteraction.previewExtent)
            let shape = DynamicNotchSilhouette(capHeight: layout.capHeight, notched: layout.notchWidth != nil,
                                       radius: layout.radius, expansion: chrome.reveal)
            let dropBoxHeaderInCap = state.expanded && state.page == .dropBox &&
                dropBoxHasCapClearance(width: target.width, cameraWidth: layout.notchWidth ?? 0)
            let top = layout.capHeight + ((state.detail != nil || dropBoxHeaderInCap) ? 0 : isHome ? 3 : 4)
            let content = CGSize(width: max(1, target.width - 2 * contentInset),
                                 height: max(1, target.height - top - NotchChrome.dockReserve - (dropBoxHeaderInCap ? 4 : 7)))
            let scale = chrome.contentFit(size: content, inset: contentInset, top: top, bottom: dropBoxHeaderInCap ? 4 : 7)
            // AppKit text and scroll views need an invertible transform even while hidden.
            let visibleScale = animationReduced ? 1 : max(0.05, scale)
            let trayIsReceiving = state.expanded && state.page == .dropBox && chrome.contentReveal > 0.20
            let dock = chrome.dock(width: NotchDock.width)
            let contentReveal = animationReduced || state.detail == nil ? chrome.contentReveal
                : chrome.contentReveal * NotchChrome.ease((scale - 0.65) / 0.31)
            let canInteract = state.expanded && contentReveal > 0.40 && scale > 0.62

            ZStack(alignment: .top) {
                ZStack(alignment: .top) {
                    background(shape: shape, reveal: chrome.reveal)
                    if state.expanded || chrome.reveal > 0.001 {
                        ZStack(alignment: .top) {
                            panelContent
                                .frame(width: content.width, height: content.height, alignment: .top)
                                .id(state.route)
                                .transition(animationReduced ? .identity : NotchMotion.detailContent)
                        }
                        .frame(width: content.width, height: content.height, alignment: .top)
                        .scaleEffect(visibleScale, anchor: .top)
                        .position(x: chrome.surface.midX, y: top + content.height / 2)
                        .animation(animationReduced ? nil : (state.detail != nil ? NotchMotion.calendarRoute : NotchMotion.route),
                                   value: state.route)
                        .opacity(contentReveal)
                        .allowsHitTesting(canInteract || trayIsReceiving)
                        .accessibilityHidden(!canInteract)
                    }
                }
                .frame(width: chrome.surface.width, height: max(1, chrome.surface.height), alignment: .top)
                .clipShape(shape)
                .position(x: chrome.surface.midX, y: chrome.surface.midY)

                if state.expanded || chrome.dockReveal > 0.001 {
                    NotchDock(state: state, navigate: showPage)
                        .position(x: dock.midX, y: dock.midY)
                        .opacity(chrome.dockReveal)
                        .allowsHitTesting(state.expanded && chrome.dockReveal > 0.40)
                        .accessibilityHidden(!state.expanded || chrome.dockReveal < 0.45)
                }
                let capHeight = min(geometry.size.height, state.expanded ? layout.capHeight : layout.compactSize.height)
                let reveal = NotchChrome.ease((geometry.size.height - capHeight - NotchInteraction.hoverDepth) / NotchInteraction.previewHeight)
                let peek = state.compactActivity == .playback && (state.compactMediaPreview || retainPreviewRow)
                    ? reveal * max(0, 1 - 4 * chrome.reveal) : 0
                cap(width: min(geometry.size.width, state.compactActivity.isIdle ? layout.idleSize.width : liveCapWidth), height: capHeight,
                    rowWidth: geometry.size.width, previewReveal: peek, contentOpacity: (1 - chrome.reveal) * capReveal(at: geometry.size.width),
                    showsContent: chrome.reveal < 0.96)
                if state.expanded {
                    if dropBoxHeaderInCap {
                        dropBoxCapHeader(contentOpacity: chrome.contentReveal, interactive: canInteract)
                    }
                    IconAction("Settings", icon: "gearshape", diameter: 22, action: settings)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 4).padding(.trailing, 14)
                        .opacity(contentReveal)
                        .allowsHitTesting(canInteract)
                        .accessibilityHidden(!canInteract)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .clipped()
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(paper)
        .environment(\.reduceNotchMotion, state.experience.reduceMotion)
        .environment(\.notchGlassEnabled, state.experience.glass && !state.classicAppearance)
        .environment(\.notchIsClosing, !state.expanded)
        .onExitCommand {
            if NotchInteraction.flag("Notch.dismissEscape", in: state.defaults), !state.goBack() { close() }
        }
        .task(id: state.compactMediaPreview) {
            if state.compactMediaPreview {
                retainPreviewRow = true
            } else if retainPreviewRow {
                do { try await Task.sleep(for: .seconds(0.34 / max(0.5, state.advanced.options.motion))) }
                catch { return }
                retainPreviewRow = false
            }
        }
        .onChange(of: media.track?.playing) { _, _ in
            NotchPerformance.signpost.emitEvent("Playback view updated")
        }
        .onChange(of: state.expanded) { _, expanded in
            if expanded { state.agenda.reload() }
        }
        .onChange(of: state.dropAcceptance) { _, _ in dropPreview = nil }
        .onChange(of: state.page) { _, page in if page != .dropBox { dropPreview = nil } }
        .task(id: state.fileDragTargeted || state.shelfDropTargeted) {
            guard !state.fileDragTargeted, !state.shelfDropTargeted, dropPreview != nil else { return }
            do { try await Task.sleep(for: .milliseconds(290)) } catch { return }
            guard let preview = dropPreview, state.page == .dropBox else { return }
            dropPreview = nil
            state.restoreRoute(preview.route)
            if !preview.wasExpanded { close() }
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
            let blackDepth = min(1, layout.capHeight / max(1, geometry.size.height))
            let solid = reduceTransparency || contrast == .increased || state.classicAppearance
            let light = state.experience.appearance == .light ||
                (state.experience.appearance == .system &&
                 NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua)
            let tint = light ? Color(white: 0.095) : NotchDesign.panel
            let amount = solid ? 0 : state.experience.transparency * reveal

            if amount <= 0.002 {
                Color.black
            } else {
                ZStack {
                    if state.experience.glass {
                        if #available(macOS 26, *) {
                            Color.clear.glassEffect(.regular.tint(tint.opacity(0.32)), in: shape)
                        } else {
                            NotchMaterial(silhouette: shape, strength: amount, light: light)
                        }
                    }
                    LinearGradient(stops: [
                        .init(color: .black, location: 0),
                        .init(color: .black, location: blackDepth),
                        .init(color: .black.opacity(1 - amount * 0.15), location: blackDepth + (1 - blackDepth) * 0.34),
                        .init(color: tint.opacity(1 - amount * 0.74), location: blackDepth + (1 - blackDepth) * 0.74),
                        .init(color: tint.opacity(max(0, 1 - amount * 1.15)), location: 1)
                    ], startPoint: .top, endPoint: .bottom)

                    shape.stroke(LinearGradient(colors: [.clear, .clear, .white.opacity(amount * 0.14)],
                                                startPoint: .top, endPoint: .bottom), lineWidth: 0.75)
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
            guard !state.expanded else { return }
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
            state.showPage(.dropBox)
            open()
            return true
        }
        .onChange(of: state.fileDragTargeted) { _, targeted in
            guard targeted else { return }
            guard state.widgetIsEnabled(.shelf), state.experience.shelfOpensOnDrag else {
                state.fileDragTargeted = false
                return
            }
            if dropPreview == nil && (!state.expanded || state.page != .dropBox) {
                dropPreview = DropPreview(wasExpanded: state.expanded, route: state.route)
            }
            state.showPage(.dropBox)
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
                NotchArtwork(image: media.artwork,
                             size: NotchInteraction.artworkSize, radius: 6)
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
                let tint = state.advanced.options.artworkTint
                    ? media.artworkAccent.map(Color.init(nsColor:)) ?? accent : accent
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
                .font(.system(size: 13, weight: .semibold))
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
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .opacity(contentOpacity)
        .allowsHitTesting(interactive)
        .accessibilityHidden(!interactive)
        .confirmationDialog("Clear Drop Box references?", isPresented: $confirmClearDropBox) {
            Button("Clear Drop Box", role: .destructive, action: state.clearShelf)
        }
    }

    @ViewBuilder private var panelContent: some View {
        switch state.page {
        case .home:
            if let detail = state.detail {
                NotchDetailView(state: state, detail: detail)
            } else {
                HomeView(state: state, edit: editDashboard, settings: settings)
            }
        case .dropBox:
            let headerInCap = state.expanded &&
                dropBoxHasCapClearance(width: state.frame(in: layout, presentation: state.expandedPresentation).width,
                                        cameraWidth: layout.notchWidth ?? 0)
            if state.widgetIsEnabled(.shelf) { ShelfView(state: state, showsHeader: !headerInCap) }
            else {
                VStack(spacing: 8) {
                    if !headerInCap { PanelHeader(tab: .shelf) { EmptyView() } }
                    Button("Enable Drop Box in Settings…") { widgetSettings(.shelf) }.buttonStyle(.borderless)
                }
            }
        }
    }

}

struct NotchDock: View {
    @ObservedObject var state: DynamicNotchState
    var navigate: ((NotchPage) -> Void)?
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.notchMotionReduced) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Namespace private var selection

    enum Destination: CaseIterable, Identifiable {
        case home, dropBox
        var id: Self { self }
        var title: String { self == .home ? "Home" : "Drop Box" }
        var symbol: String { self == .home ? "house.fill" : "tray.fill" }
    }

    static let width: CGFloat = 82
    private var selected: Destination { state.page == .dropBox ? .dropBox : .home }

    var body: some View {
        Group {
            if #available(macOS 26, *), !opaque, state.experience.glass {
                GlassEffectContainer(spacing: 0) {
                    buttons.glassEffect(.regular.tint(.black.opacity(0.27)), in: .capsule)
                }
            } else {
                buttons
                    .background(.black.opacity(opaque ? 1 : 0.75), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(contrast == .increased ? 0.30 : 0.085)).allowsHitTesting(false) }
            }
        }
        .clipShape(Capsule())
        .animation(reduceMotion ? nil : NotchMotion.selection, value: selected)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Notch navigation")
    }

    private var opaque: Bool { reduceTransparency || contrast == .increased || state.classicAppearance }

    private var buttons: some View {
        HStack(spacing: 2) {
            ForEach(Destination.allCases) { destination in
                let active = destination == selected
                Button {
                    let page: NotchPage = destination == .home ? .home : .dropBox
                    if let navigate { navigate(page) }
                    else { state.showPage(page) }
                } label: {
                    Image(systemName: destination.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(active ? paper : paper.opacity(0.61))
                        .frame(width: 35, height: 23)
                        .background {
                            if active {
                                if #available(macOS 26, *), !opaque, state.experience.glass {
                                    Color.clear
                                        .glassEffect(.clear.tint(.white.opacity(0.16)), in: .capsule)
                                        .glassEffectID("selection", in: selection)
                                } else {
                                    Capsule().fill(.white.opacity(0.14))
                                        .matchedGeometryEffect(id: "selection", in: selection)
                                }
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(NotchButtonStyle(radius: 11))
                .help(destination.title)
                .accessibilityLabel(destination.title)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .frame(width: Self.width, height: NotchChrome.dockHeight)
    }
}

struct NotchButtonStyle: ButtonStyle {
    var radius: CGFloat = 8

    func makeBody(configuration: Configuration) -> some View {
        Feedback(label: configuration.label, pressed: configuration.isPressed, radius: radius)
    }

    private struct Feedback<Label: View>: View {
        let label: Label
        let pressed: Bool
        let radius: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.notchMotionReduced) private var reducedMotion

        var body: some View {
            label
                .background(.white.opacity(enabled && hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: radius))
                .opacity(enabled ? (pressed ? 0.78 : 1) : 0.46)
                .scaleEffect(enabled && pressed && !reducedMotion ? 0.96 : 1)
                .onHover { hovering = $0 }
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
        view.alphaValue = min(1, strength * 0.46)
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
                .font(.system(size: 14, weight: .semibold))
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
        .background(.black.opacity(0.22), in: Capsule())
        .overlay { Capsule().strokeBorder(line).allowsHitTesting(false) }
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

    init(_ title: String, icon: String, color: Color = accent, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.color = color
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(ink)
                .padding(.horizontal, 10)
                .frame(height: 27)
                .background(color, in: Capsule())
                .contentShape(Rectangle())
        }
        .buttonStyle(NotchButtonStyle(radius: 13))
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
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(color)
            .accessibilityLabel(title)
    }
}

struct EmptyNotice: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 23, weight: .light))
                .foregroundStyle(accent)
            Text(title).font(.system(size: 13, weight: .semibold))
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    func dynamicNotchCard() -> some View {
        background(NotchDesign.card, in: RoundedRectangle(cornerRadius: NotchDesign.cardRadius, style: .continuous))
    }
}
