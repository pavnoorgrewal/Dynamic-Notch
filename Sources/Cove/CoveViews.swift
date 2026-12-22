import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum NotchDesign {
    static let panel = Color(red: 0.047, green: 0.047, blue: 0.055)
    static let card = Color(red: 0.102, green: 0.102, blue: 0.114).opacity(0.78)
    static let cardRadius: CGFloat = 15
    static let inset: CGFloat = 14
    static let widgetSpacing: CGFloat = 8
    static let routeMotion = Animation.easeInOut(duration: 0.20)
    static let selection = Animation.spring(response: 0.27, dampingFraction: 0.86)
}

let ink = NotchDesign.panel
let raised = Color.white.opacity(0.10)
let line = Color.white.opacity(0.12)
let paper = Color(red: 0.96, green: 0.96, blue: 0.97)
let muted = Color(red: 0.65, green: 0.65, blue: 0.68)
let peach = Color(red: 1, green: 0.74, blue: 0.48)
let accent = Color(red: 0.69, green: 0.80, blue: 1)

struct CoveRoot: View {
    @ObservedObject var state: CoveState
    @ObservedObject var media: MediaStore
    @ObservedObject var localPlayback: LocalPlaybackQueue
    let layout: DisplayLayout
    let open: () -> Void
    let close: () -> Void
    var editDashboard: () -> Void = {}
    var editLibrary: () -> Void = {}
    var settings: () -> Void = {}
    var widgetSettings: (DashboardWidget) -> Void = { _ in }
    var immersive: () -> Void = {}
    @AppStorage("Notch.mediaArtwork") private var showsArtwork = true
    @AppStorage("Notch.mediaIndicator") private var showsIndicator = true
    @AppStorage("Notch.idleMark") private var idleMark = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var destinationID: String { state.widget?.rawValue ?? state.tab.rawValue }

    var body: some View {
        GeometryReader { geometry in
            let shape = CoveSilhouette(capHeight: layout.capHeight, notched: layout.notchWidth != nil, radius: layout.radius)
            let target = state.frame(in: layout, presentation: .expanded(state.tab, state.widget))
            let chrome = NotchChrome(bounds: CGRect(origin: .zero, size: geometry.size),
                                     compactHeight: layout.compactSize.height, expandedHeight: target.height)
            let destinationWidth = target.width - 2 * contentInset
            let contentHeight = max(1, target.height - layout.capHeight - NotchChrome.dockReserve - 11)
            let canInteract = state.expanded && chrome.contentReveal > 0.46
            let dock = chrome.dock(width: NotchDock.width(for: state.visibleTabs.count + 1))

            ZStack(alignment: .top) {
                ZStack(alignment: .top) {
                    background(shape: shape, reveal: chrome.reveal)
                    if state.expanded || chrome.reveal > 0.001 {
                        ZStack(alignment: .top) {
                            panelContent
                                .frame(width: max(1, destinationWidth), height: contentHeight, alignment: .top)
                                .id(destinationID)
                                .transition(.opacity)
                        }
                        .frame(width: max(1, destinationWidth), height: contentHeight, alignment: .top)
                        .offset(y: reduceMotion ? 0 : (1 - chrome.contentReveal) * -5)
                        .position(x: chrome.surface.midX, y: layout.capHeight + 4 + contentHeight / 2)
                        .animation(reduceMotion ? nil : NotchDesign.routeMotion, value: destinationID)
                        .opacity(chrome.contentReveal)
                        .allowsHitTesting(canInteract)
                        .accessibilityHidden(!canInteract)
                    }
                }
                .frame(width: chrome.surface.width, height: max(1, chrome.surface.height), alignment: .top)
                .clipShape(shape)
                .position(x: chrome.surface.midX, y: chrome.surface.midY)

                if state.expanded || chrome.dockReveal > 0.001 {
                    NotchDock(state: state, settings: settings)
                        .position(x: dock.midX, y: dock.midY)
                        .opacity(chrome.dockReveal)
                        .allowsHitTesting(state.expanded && chrome.dockReveal > 0.45)
                        .accessibilityHidden(!state.expanded || chrome.dockReveal < 0.45)
                }
                cap(width: min(geometry.size.width, layout.compactSize.width),
                    height: min(geometry.size.height, state.expanded ? layout.capHeight : layout.compactSize.height),
                    contentOpacity: (1 - chrome.reveal) * capReveal(at: geometry.size.width))
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
            .clipped()
        }
        .preferredColorScheme(.dark)
        .foregroundStyle(paper)
        .onExitCommand(perform: close)
        .onChange(of: state.expanded) { _, expanded in
            if expanded { state.agenda.reload() }
        }
    }

    private func capReveal(at width: CGFloat) -> CGFloat {
        if state.compactActivity.isIdle { return 1 }
        return NotchChrome.ease((width - layout.idleSize.width) / max(1, (layout.compactSize.width - layout.idleSize.width) * 0.70))
    }

    private var contentInset: CGFloat { NotchDesign.inset + (layout.notchWidth == nil ? 0 : 2) }

    private func background(shape: CoveSilhouette, reveal: Double) -> some View {
        ZStack {
            if reduceTransparency || state.classicAppearance {
                Color.black
            } else {
                Color.black
                if reveal > 0.001 {
                    ZStack {
                        NotchMaterial(silhouette: shape)
                        GeometryReader { geometry in
                            let blackDepth = min(1, layout.capHeight / max(1, geometry.size.height))
                            let media = state.tab == .media
                            LinearGradient(stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: blackDepth),
                                .init(color: .black.opacity(0.96), location: min(1, blackDepth + 0.14)),
                                .init(color: NotchDesign.panel.opacity(media ? 0.95 : 0.88), location: min(1, max(0.7, blackDepth + 0.14))),
                                .init(color: NotchDesign.panel.opacity(media ? 0.84 : 0.66), location: 1)
                            ], startPoint: .top, endPoint: .bottom)
                        }
                    }
                    .opacity(reveal)
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func cap(width: CGFloat, height: CGFloat, contentOpacity: Double) -> some View {
        let cameraWidth = layout.notchWidth ?? 0
        let sideWidth = max(0, (width - cameraWidth) / 2)
        return Button {
            guard state.advanced.options.openOnClick, !state.expanded else { return }
            state.openCapDestination(preferMedia: true)
            open()
        } label: {
            HStack(spacing: 0) {
                leadingActivity.frame(width: sideWidth)
                Color.clear.frame(width: cameraWidth)
                trailingActivity.frame(width: sideWidth)
            }
            .frame(width: width, height: height)
            .opacity(contentOpacity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(capLabel)
        .accessibilityHidden(state.expanded)
        .help(capLabel)
        .contextMenu {
            Toggle("Use Classic Black", isOn: $state.classicAppearance)
            Toggle("Show Optional Workspace", isOn: $state.workspaceEnabled)
            Button("Choose Idle Artwork…", action: state.selectIdleArt)
            if state.idleArt != nil { Button("Clear Idle Artwork", action: state.clearIdleArt) }
            Divider()
            Button("Reset Tab Order", action: state.resetTabOrder)
        }
        .onDrop(of: [.fileURL, .url], isTargeted: $state.fileDragTargeted) { providers in
            guard state.acceptFiles(providers) else { return false }
            state.tab = .shelf
            open()
            return true
        }
        .onChange(of: state.fileDragTargeted) { _, targeted in
            guard targeted else { return }
            state.tab = .shelf
            open()
        }
    }

    private var capLabel: String {
        switch state.compactActivity {
        case .playback: localPlayback.playing ? localPlayback.current?.title ?? "Open player" : media.track?.title ?? "Open player"
        case .fileDrop: "Open File Shelf"
        case .meeting: "Open upcoming meeting"
        case .focus, .namedTimer, .completed: "Open focus and timers"
        default: "Open Dynamic Notch"
        }
    }

    @ViewBuilder private var leadingActivity: some View {
        switch state.compactActivity {
        case .playback:
            if showsArtwork {
                NotchArtwork(image: localPlayback.playing || !media.live ? localPlayback.artwork : media.artwork,
                             size: 23, radius: 6).accessibilityHidden(true)
            }
        case .fileDrop: activityIcon("tray.and.arrow.down.fill", color: accent)
        case .battery: activityIcon(state.batteryGlance?.externalPower == true ? "bolt.fill" : "battery.25percent",
                                   color: state.batteryGlance?.externalPower == true ? .green : peach)
        case .focus, .namedTimer: activityIcon("timer", color: peach)
        case .meeting: activityIcon("video.fill", color: accent)
        case .completed: activityIcon("checkmark.circle.fill", color: peach)
        case .idleDecoration:
            if let item = state.idleArt {
                IdleNotchArt(url: item.url, animates: !reduceMotion).frame(width: 22, height: 22)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else if idleMark { activityIcon("waveform.path", color: accent) }
        case .otherwise: Color.clear
        }
    }

    @ViewBuilder private var trailingActivity: some View {
        switch state.compactActivity {
        case .playback:
            if showsIndicator {
                let tint = state.advanced.options.artworkTint && !localPlayback.playing
                    ? media.artworkAccent.map(Color.init(nsColor:)) ?? accent : accent
                PlaybackMark(playing: state.playbackIsLive, color: tint)
            }
        case .fileDrop: activityIcon("arrow.down", color: accent)
        case .battery:
            if let battery = state.batteryGlance { activityText("\(battery.percent)%") }
        case .focus: activityText(state.timeText)
        case .namedTimer:
            if let deadline = state.timerBoard.nextDeadline {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    activityText(TimerBoardStore.display(max(0, Int(ceil(deadline.timeIntervalSince(context.date))))))
                }
            }
        case .meeting:
            if let event = state.nextMeeting {
                TimelineView(.periodic(from: .now, by: 15)) { context in
                    activityText("\(max(0, Int(ceil(event.start.timeIntervalSince(context.date) / 60))))m")
                }
            }
        case .completed, .idleDecoration, .otherwise: Color.clear
        }
    }

    private func activityIcon(_ name: String, color: Color) -> some View {
        Image(systemName: name).font(.system(size: 13, weight: .semibold)).foregroundStyle(color)
    }

    private func activityText(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(peach)
    }

    @ViewBuilder private var panelContent: some View {
        switch state.tab {
        case .today:
            if let widget = state.widget {
                VStack(spacing: 7) {
                    HStack(spacing: 7) {
                        IconAction("Back to Widget Library", icon: "chevron.left") { state.tab = .library }
                        Text(widget.title).font(.system(size: 14, weight: .semibold))
                        Spacer()
                    }
                    widgetContent(widget)
                }
            } else { HomeView(state: state, edit: editDashboard) }
        case .library: DashboardView(state: state, edit: editDashboard, editLibrary: editLibrary, settings: widgetSettings)
        case .shelf: ShelfView(state: state)
        case .agenda: AgendaView(agenda: state.agenda)
        case .media: mediaPanel
        case .system: SystemView(weather: state.weather, expanded: state.expanded)
        case .workspace: WorkspaceView(store: state.workspace)
        case .clipboard: ClipboardPanel(store: state.workspace)
        }
    }

    private var mediaPanel: some View {
        MediaView(media: media, queue: state.localQueue,
                  preferences: state.advanced, section: $state.mediaSection, immersive: immersive)
    }

    @ViewBuilder private func widgetContent(_ widget: DashboardWidget) -> some View {
        switch widget {
        case .weather: NotchWeatherView(store: state.weather)
        case .notes: QuickNotes(store: state.workspace)
        case .focus: TodayView(state: state, agenda: state.agenda)
        case .camera: CameraMirror(expanded: state.expanded)
        case .shortcuts: ShortcutsView()
        case .awake: StayAwakeView(store: state.awake)
        case .agents: AgentStatusView()
        case .tools: QuickToolsView()
        case .reminders: RemindersPanel(store: state.reminders)
        case .system: SystemView(weather: state.weather, expanded: state.expanded)
        case .media: mediaPanel
        case .agenda, .month: AgendaView(agenda: state.agenda)
        case .timer: TimerBoard(store: state.timerBoard)
        case .shelf: ShelfView(state: state)
        case .clipboard: ClipboardPanel(store: state.workspace)
        }
    }

}

struct NotchDock: View {
    @ObservedObject var state: CoveState
    var settings: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selection

    static func width(for count: Int) -> CGFloat {
        CGFloat(count * 26 + max(0, count - 1) * 2 + 8)
    }

    var body: some View {
        Group {
            if #available(macOS 26, *), !reduceTransparency, !state.classicAppearance {
                buttons
                    .background(.black.opacity(0.26), in: Capsule())
                    .glassEffect(.regular.tint(.black.opacity(0.52)), in: .capsule)
            } else {
                buttons
                    .background(.black.opacity(reduceTransparency || state.classicAppearance ? 0.96 : 0.76), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.08)).allowsHitTesting(false) }
            }
        }
        .animation(reduceMotion ? nil : NotchDesign.selection, value: state.tab)
    }

    private var buttons: some View {
        HStack(spacing: 2) {
            ForEach(state.visibleTabs) { tab in
                let selectedTab = state.tab == .today && state.widget != nil || !state.visibleTabs.contains(state.tab)
                    ? .library : state.tab
                let selected = selectedTab == tab
                let title = tab == .today ? "Home" : tab.rawValue
                Button {
                    if tab == .today { state.openWidget(nil) } else { state.tab = tab }
                } label: {
                    Image(systemName: tab.icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(selected ? paper : muted)
                        .frame(width: 26, height: 23)
                        .background {
                            if selected {
                                Capsule().fill(.white.opacity(0.15))
                                    .matchedGeometryEffect(id: "selection", in: selection)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(NotchButtonStyle(radius: 12))
                .help(title)
                .accessibilityLabel(title)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .contextMenu {
                    Button("Move Left") { state.moveTab(tab, by: -1) }
                        .disabled(state.visibleTabs.first == tab)
                    Button("Move Right") { state.moveTab(tab, by: 1) }
                        .disabled(state.visibleTabs.last == tab)
                }
            }
            Button(action: settings) {
                Image(systemName: "gearshape").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(muted).frame(width: 26, height: 23)
                    .contentShape(Capsule())
            }
            .buttonStyle(NotchButtonStyle(radius: 12))
            .help("Settings")
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 4)
        .frame(height: NotchChrome.dockHeight)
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
        @Environment(\.accessibilityReduceMotion) private var reducedMotion

        var body: some View {
            label
                .background(.white.opacity(enabled && hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: radius))
                .opacity(enabled ? (pressed ? 0.78 : 1) : 0.46)
                .scaleEffect(enabled && pressed && !reducedMotion ? 0.96 : 1)
                .onHover { hovering = $0 }
                .animation(reducedMotion ? nil : .easeOut(duration: 0.12), value: hovering)
                .animation(reducedMotion ? nil : .easeOut(duration: 0.1), value: pressed)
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
    let silhouette: CoveSilhouette

    func makeNSView(context: Context) -> Surface {
        let view = Surface()
        view.wantsLayer = true
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ view: Surface, context: Context) {
        view.silhouette = silhouette
        view.updateMask()
    }

    final class Surface: NSVisualEffectView {
        var silhouette: CoveSilhouette?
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

struct CoveSilhouette: Shape {
    let capHeight: CGFloat
    let notched: Bool
    var radius = 23.0
    var animatableData: Double {
        get { radius }
        set { radius = newValue }
    }

    func path(in rect: CGRect) -> Path {
        guard rect.width > 0, rect.height > 0 else { return Path() }
        let opening = NotchChrome.ease((rect.height - capHeight) / 92)
        let compactRounding = min(15, rect.height / 2)
        let bottomRadius = compactRounding + (radius - compactRounding) * opening
        guard notched else {
            let islandRadius = min(rect.height / 2, 14 + (radius - 14) * opening)
            return RoundedRectangle(cornerRadius: islandRadius, style: .continuous).path(in: rect)
        }

        let shoulder = min(4 + opening * 4, rect.width / 6, rect.height / 4)
        let left = rect.minX + shoulder
        let right = rect.maxX - shoulder
        let radius = min(bottomRadius, (right - left) / 2, (rect.height - shoulder) / 2)
        let top = rect.minY
        let bottom = rect.maxY
        let quarterCircle = 0.61
        let lip = shoulder * quarterCircle
        let corner = radius * quarterCircle

        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: top))
        path.addLine(to: CGPoint(x: rect.maxX, y: top))
        path.addCurve(to: CGPoint(x: right, y: top + shoulder),
                      control1: CGPoint(x: rect.maxX - lip, y: top),
                      control2: CGPoint(x: right, y: top + shoulder - lip))
        path.addLine(to: CGPoint(x: right, y: bottom - radius))
        path.addCurve(to: CGPoint(x: right - radius, y: bottom),
                      control1: CGPoint(x: right, y: bottom - radius + corner),
                      control2: CGPoint(x: right - radius + corner, y: bottom))
        path.addLine(to: CGPoint(x: left + radius, y: bottom))
        path.addCurve(to: CGPoint(x: left, y: bottom - radius),
                      control1: CGPoint(x: left + radius - corner, y: bottom),
                      control2: CGPoint(x: left, y: bottom - radius + corner))
        path.addLine(to: CGPoint(x: left, y: top + shoulder))
        path.addCurve(to: CGPoint(x: rect.minX, y: top),
                      control1: CGPoint(x: left, y: top + shoulder - lip),
                      control2: CGPoint(x: rect.minX + lip, y: top))
        path.closeSubpath()
        return path
    }
}

struct PanelHeader<Trailing: View>: View {
    let tab: CoveTab
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 8) {
            Label(tab.rawValue, systemImage: tab.icon)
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
                .font(.system(size: 11, weight: .semibold))
                .frame(width: diameter, height: diameter)
                .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 7))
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
    func coveCard() -> some View {
        background(NotchDesign.card, in: RoundedRectangle(cornerRadius: NotchDesign.cardRadius, style: .continuous))
    }
}

struct TodayView: View {
    @ObservedObject var state: CoveState
    @ObservedObject var agenda: AgendaStore
    @State private var showingTimers = false

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(Date.now, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(muted)
                Spacer()
                IconAction(showingTimers ? "Return to Focus" : "Named timers",
                           icon: showingTimers ? "arrow.uturn.backward" : "timer") { showingTimers.toggle() }
            }
            if showingTimers { TimerBoard(store: state.timerBoard) }
            else {
                HStack(spacing: 8) {
                    focusCard.frame(maxWidth: .infinity)
                    VStack(spacing: 7) {
                        calendarCard
                        shelfShortcut
                    }
                    .frame(width: 214)
                }
            }
        }
    }

    private var focusCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Image(systemName: "timer").foregroundStyle(peach).accessibilityHidden(true)
                Spacer()
                PanelSegments(title: "Timer mode", options: FocusMode.allCases,
                              selection: Binding(get: { state.mode }, set: state.selectMode), label: \.rawValue)
                    .disabled(state.timerRunning)
            }
            Spacer(minLength: 0)
            HStack(spacing: 13) {
                ZStack {
                    Circle().strokeBorder(peach.opacity(0.16), lineWidth: 3)
                    Circle().trim(from: 0, to: state.progress)
                        .stroke(peach, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(1.5)
                    Image(systemName: state.finished ? "checkmark" : state.timerRunning ? "hourglass" : "sparkle")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(peach)
                }
                .frame(width: 50, height: 50)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(state.timeText)
                        .font(.system(size: 39, weight: .medium, design: .monospaced))
                        .tracking(-2)
                        .foregroundStyle(paper)
                        .accessibilityLabel("\(state.remaining / 60) minutes \(state.remaining % 60) seconds")
                    Text(timerStatus).font(.system(size: 11)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Action(state.timerRunning ? "Pause" : state.remaining < state.duration && !state.finished ? "Resume" : "Start",
                       icon: state.timerRunning ? "pause.fill" : "play.fill", color: peach, action: state.toggleTimer)
                IconAction("Reset timer", icon: "arrow.counterclockwise", action: state.resetTimer)
                Menu {
                    ForEach([5, 15, 25, 45, 60], id: \.self) { minutes in
                        Button("\(minutes) min") { state.usePreset(minutes, for: state.mode) }
                    }
                    Button("Save current duration") { state.usePreset(state.duration / 60, for: state.mode) }
                    Divider()
                    Text("\(state.focusTotal.sessions) focus sessions · \(state.focusTotal.minutes) min")
                } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Focus presets and statistics") }
                    .menuStyle(.borderlessButton).fixedSize()
                    .disabled(state.timerRunning)
                Spacer(minLength: 0)
                IconAction("Decrease duration one minute", icon: "minus") { state.stepMinutes(-1) }
                    .disabled(state.timerRunning || state.duration <= 60)
                    .opacity(state.timerRunning || state.duration <= 60 ? 0.45 : 1)
                IconAction("Increase duration one minute", icon: "plus") { state.stepMinutes(1) }
                    .disabled(state.timerRunning || state.duration >= 5400)
                    .opacity(state.timerRunning || state.duration >= 5400 ? 0.45 : 1)
            }
        }
        .padding(13)
        .frame(maxHeight: .infinity)
        .background(alignment: .leading) {
            RadialGradient(colors: [peach.opacity(0.13), .clear], center: .bottomLeading,
                           startRadius: 4, endRadius: 200)
                .clipShape(RoundedRectangle(cornerRadius: 14))
        }
        .coveCard()
    }

    private var timerStatus: String {
        if state.finished { return state.mode == .focus ? "Focus session complete" : "Break complete" }
        if state.timerRunning { return state.mode == .focus ? "Focus in progress" : "Break in progress" }
        if state.remaining < state.duration { return "Paused" }
        return state.mode == .focus ? "Ready to focus" : "Ready for a break"
    }

    private var calendarCard: some View {
        Button {
            agenda.date = Date()
            state.tab = .agenda
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    SectionLabel("Up next", icon: "calendar")
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.system(size: 9)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
                let next = agenda.upcoming.first(where: { $0.end > Date() })
                Text(next?.title ?? (agenda.connected ? "Today’s agenda" : "Connect Calendar"))
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if let next {
                    Text(nextDate(next))
                        .font(.system(size: 11)).foregroundStyle(muted)
                } else {
                    Text(agenda.connected && agenda.today ? "You're clear for today" : "View today’s events")
                        .font(.system(size: 11)).foregroundStyle(muted)
                }
                Spacer(minLength: 0)
            }
            .padding(11)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .coveCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func nextDate(_ event: AgendaEvent) -> String {
        if event.allDay, Calendar.current.isDateInToday(event.start) { return "All day" }
        let relativeDate: Date.FormatStyle.DateStyle = Calendar.current.isDateInToday(event.start) ? .omitted : .abbreviated
        return event.start.formatted(date: relativeDate, time: event.allDay ? .omitted : .shortened)
    }

    private var shelfShortcut: some View {
        Button {
            state.tab = .shelf
        } label: {
            HStack(spacing: 5) {
                Label("Shelf", systemImage: CoveTab.shelf.icon)
                    .font(.system(size: 11, weight: .medium))
                Spacer(minLength: 0)
                Text(state.files.count, format: .number)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(muted)
            }
            .padding(.horizontal, 8)
            .frame(height: 31)
            .coveCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
