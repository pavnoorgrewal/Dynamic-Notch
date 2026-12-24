import AppKit
import SwiftUI

enum NotchContextStyle {
    static let cornerRadius: CGFloat = 20
    static let gapBelowAnchor: CGFloat = 10
    static let screenMargin: CGFloat = 12
}

/// Shared borderless rounded glass surface used by all contextual widget overlays (Weather, Camera, etc.).
struct NotchContextGlassContainer<Content: View>: View {
    var tint: Color = .clear
    var padding: CGFloat = 14
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.notchMotionReduced) private var reduceMotion
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: NotchContextStyle.cornerRadius, style: .continuous)
        let inner = content()
            .padding(padding)
            .preferredColorScheme(.dark)
            .foregroundStyle(paper)

        Group {
            if reduceTransparency || contrast == .increased {
                inner
                    .background(Color(red: 0.085, green: 0.085, blue: 0.10), in: shape)
                    .overlay {
                        shape.strokeBorder(.white.opacity(contrast == .increased ? 0.34 : 0.14), lineWidth: contrast == .increased ? 1.2 : 0.75)
                            .allowsHitTesting(false)
                    }
            } else if #available(macOS 26, *) {
                inner
                    .background {
                        ZStack {
                            shape.fill(Color.black.opacity(0.42))
                            shape.fill(tint.opacity(0.14))
                        }
                    }
                    .glassEffect(.regular.tint(.black.opacity(0.32)), in: .rect(cornerRadius: NotchContextStyle.cornerRadius, style: .continuous))
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.18), .white.opacity(0.05)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                    }
            } else {
                inner
                    .background {
                        ContextVisualEffect(cornerRadius: NotchContextStyle.cornerRadius)
                            .overlay {
                                ZStack {
                                    shape.fill(Color.black.opacity(0.56))
                                    shape.fill(tint.opacity(0.14))
                                }
                            }
                    }
                    .clipShape(shape)
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [.white.opacity(0.18), .white.opacity(0.05)],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: 0.75
                        )
                        .allowsHitTesting(false)
                    }
            }
        }
        .clipShape(shape)
        .shadow(color: .black.opacity(0.36), radius: 22, y: 10)
        .animation(reduceMotion ? nil : NotchMotion.soundOutput, value: tint)
    }
}

private struct ContextVisualEffect: NSViewRepresentable {
    let cornerRadius: CGFloat

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.layer?.cornerRadius = cornerRadius
    }
}

private final class ContextOverlayPanel: NSPanel {
    var onEscape: (() -> Void)?

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53,
           (firstResponder as? NSTextInputClient)?.hasMarkedText() != true {
            onEscape?()
            return
        }
        super.keyDown(with: event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting(.capsLock)
        let key = event.charactersIgnoringModifiers?.lowercased()
        let action: Selector? = switch (modifiers, key) {
        case (.command, "a"): #selector(NSText.selectAll(_:))
        case (.command, "c"): #selector(NSText.copy(_:))
        case (.command, "v"): #selector(NSText.paste(_:))
        case (.command, "x"): #selector(NSText.cut(_:))
        default: nil
        }
        if let action, firstResponder is NSTextView, firstResponder?.tryToPerform(action, with: self) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}

private struct AnimatedContextWrapper<Content: View>: View {
    let visible: Bool
    let tint: Color
    let padding: CGFloat
    @ViewBuilder let content: () -> Content
    @Environment(\.notchMotionReduced) private var reduceMotion

    var body: some View {
        NotchContextGlassContainer(tint: tint, padding: padding, content: content)
            .opacity(visible ? 1 : 0)
            .scaleEffect(visible || reduceMotion ? 1 : 0.955, anchor: .top)
            .offset(y: visible || reduceMotion ? 0 : -6)
            .padding(24) // Shadow bleed margin so soft drop shadow never clips at panel edge.
            .animation(reduceMotion ? nil : NotchMotion.soundOutput, value: visible)
    }
}

extension View {
    /// Presents a modern borderless floating glass contextual panel anchored below this view.
    /// Replaces legacy AppKit arrow popovers while keeping hover/outside-click/Escape dismissal native.
    func notchContext<Content: View>(
        isPresented: Binding<Bool>,
        tint: Color = .clear,
        padding: CGFloat = 14,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        background(
            NotchContextAnchor(
                isPresented: isPresented,
                tint: tint,
                padding: padding,
                content: content
            )
        )
    }
}

private struct NotchContextAnchor<Content: View>: NSViewRepresentable {
    @Binding var isPresented: Bool
    let tint: Color
    let padding: CGFloat
    @ViewBuilder let content: () -> Content

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        view.coordinator = context.coordinator
        return view
    }

    func updateNSView(_ view: AnchorView, context: Context) {
        let coordinator = context.coordinator
        coordinator.anchorView = view
        coordinator.isPresented = $isPresented
        coordinator.tint = tint
        coordinator.padding = padding
        coordinator.buildContent = content
        if isPresented {
            coordinator.showIfNeeded()
            coordinator.updateContent()
        } else {
            coordinator.hide()
        }
    }

    static func dismantleNSView(_ view: AnchorView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class AnchorView: NSView {
        weak var coordinator: Coordinator?

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { coordinator?.teardown() }
            super.viewWillMove(toWindow: newWindow)
        }
    }

    @MainActor
    final class Coordinator {
        weak var anchorView: AnchorView?
        var isPresented: Binding<Bool>?
        var tint: Color = .clear
        var padding: CGFloat = 14
        var buildContent: (() -> Content)?

        private var panel: ContextOverlayPanel?
        private var host: NSHostingView<AnyView>?
        private var globalClickMonitor: Any?
        private var localClickMonitor: Any?
        private var dismissTask: Task<Void, Never>?
        private var isClosing = false

        private func makeRoot(visible: Bool) -> AnyView {
            guard let buildContent else { return AnyView(EmptyView()) }
            return AnyView(
                AnimatedContextWrapper(visible: visible, tint: tint, padding: padding, content: buildContent)
            )
        }

        func showIfNeeded() {
            dismissTask?.cancel()
            dismissTask = nil
            isClosing = false
            guard let anchorView, let parent = anchorView.window else { return }

            if panel == nil {
                let child = ContextOverlayPanel(
                    contentRect: .zero,
                    styleMask: [.borderless, .nonactivatingPanel],
                    backing: .buffered,
                    defer: false
                )
                child.isOpaque = false
                child.backgroundColor = .clear
                child.hasShadow = false
                child.animationBehavior = .none
                child.becomesKeyOnlyIfNeeded = true
                child.hidesOnDeactivate = false
                child.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
                child.level = NSWindow.Level(rawValue: parent.level.rawValue + 1)
                child.onEscape = { [weak self] in
                    self?.isPresented?.wrappedValue = false
                }
                let hosting = NSHostingView(rootView: makeRoot(visible: false))
                child.contentView = hosting
                self.panel = child
                self.host = hosting
            }

            guard let panel, let host else { return }
            host.rootView = makeRoot(visible: false)
            position(panel: panel, host: host, anchorView: anchorView, parent: parent)

            if panel.parent !== parent {
                parent.addChildWindow(panel, ordered: .above)
            }
            panel.orderFront(nil)
            installClickMonitors()

            // Flip visible on next runloop turn so the spring entrance runs cleanly.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isClosing, let host = self.host else { return }
                host.rootView = self.makeRoot(visible: true)
            }
        }

        func updateContent() {
            guard !isClosing, let panel, let host, let anchorView, let parent = anchorView.window else { return }
            host.rootView = makeRoot(visible: true)
            position(panel: panel, host: host, anchorView: anchorView, parent: parent)
        }

        private func position(panel: ContextOverlayPanel, host: NSHostingView<AnyView>,
                              anchorView: NSView, parent: NSWindow) {
            let shadowMargin: CGFloat = 24
            host.layoutSubtreeIfNeeded()
            let fitting = host.fittingSize
            let width = max(120, fitting.width)
            let height = max(80, fitting.height)
            let contentWidth = width - 2 * shadowMargin
            let contentHeight = height - 2 * shadowMargin

            let localRect = anchorView.convert(anchorView.bounds, to: nil)
            let anchorScreen = parent.convertToScreen(localRect)
            let screen = parent.screen ?? NSScreen.main ?? NSScreen.screens.first
            let visible = screen?.visibleFrame.insetBy(dx: NotchContextStyle.screenMargin,
                                                       dy: NotchContextStyle.screenMargin)
                ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

            var originX = anchorScreen.midX - contentWidth / 2
            originX = min(max(visible.minX, originX), max(visible.minX, visible.maxX - contentWidth))

            var originY = anchorScreen.minY - NotchContextStyle.gapBelowAnchor - contentHeight
            if originY < visible.minY {
                originY = max(visible.minY, parent.frame.minY - NotchContextStyle.gapBelowAnchor - contentHeight)
            }

            let frame = NSRect(
                x: originX - shadowMargin,
                y: originY - shadowMargin,
                width: width,
                height: height
            )
            if panel.frame != frame {
                panel.setFrame(frame, display: true)
            }
        }

        func hide() {
            removeClickMonitors()
            guard let panel, !isClosing else { return }
            isClosing = true
            host?.rootView = makeRoot(visible: false)
            let delay: Duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? .milliseconds(10) : .milliseconds(170)
            dismissTask = Task { [weak self, weak panel] in
                do { try await Task.sleep(for: delay) } catch { return }
                await MainActor.run {
                    guard let self, self.isClosing, let panel else { return }
                    panel.parent?.removeChildWindow(panel)
                    panel.orderOut(nil)
                    self.panel = nil
                    self.host = nil
                    self.isClosing = false
                }
            }
        }

        func teardown() {
            dismissTask?.cancel()
            dismissTask = nil
            removeClickMonitors()
            if let panel {
                panel.parent?.removeChildWindow(panel)
                panel.orderOut(nil)
            }
            panel = nil
            host = nil
            isClosing = false
        }

        private func installClickMonitors() {
            guard globalClickMonitor == nil else { return }
            let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
                self?.dismissIfOutside(NSEvent.mouseLocation)
            }
            localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
                guard let self else { return event }
                let point = event.window?.convertPoint(toScreen: event.locationInWindow) ?? NSEvent.mouseLocation
                // Keep clicks inside the contextual panel or any menu/sub-panel it spawned.
                if let panel = self.panel, let win = event.window, (win === panel || win.parent === panel) {
                    return event
                }
                self.dismissIfOutside(point)
                return event
            }
        }

        private func dismissIfOutside(_ point: NSPoint) {
            guard let panel, panel.isVisible else { return }
            let contentRect = panel.frame.insetBy(dx: 24, dy: 24)
            if contentRect.contains(point) { return }
            if let anchorView, let parent = anchorView.window {
                let anchorScreen = parent.convertToScreen(anchorView.convert(anchorView.bounds, to: nil))
                // Let the originating widget toggle itself cleanly without double-triggering.
                if anchorScreen.contains(point) { return }
            }
            isPresented?.wrappedValue = false
        }

        private func removeClickMonitors() {
            if let globalClickMonitor {
                NSEvent.removeMonitor(globalClickMonitor)
                self.globalClickMonitor = nil
            }
            if let localClickMonitor {
                NSEvent.removeMonitor(localClickMonitor)
                self.localClickMonitor = nil
            }
        }
    }
}
