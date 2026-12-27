import AppKit
import SwiftUI

struct MinuteRulerScale {
    let minutes: ClosedRange<Int>
    let spacing: CGFloat

    func offset(for minute: Int) -> CGFloat {
        CGFloat(min(max(minute, minutes.lowerBound), minutes.upperBound) - minutes.lowerBound) * spacing
    }

    func minute(at offset: CGFloat) -> Int {
        let bounded = min(max(0, offset), self.offset(for: minutes.upperBound))
        return minutes.lowerBound + Int((bounded / spacing).rounded())
    }

    func edgeInset(for viewportWidth: CGFloat) -> CGFloat {
        max(0, (viewportWidth - spacing) / 2)
    }

    func scrollOffset(for minute: Int, viewportWidth: CGFloat) -> CGFloat {
        edgeInset(for: viewportWidth) + offset(for: minute) + spacing / 2 - viewportWidth / 2
    }

    func centeredMinute(scrollOffset: CGFloat, viewportWidth: CGFloat) -> Int {
        let inset = edgeInset(for: viewportWidth)
        return minute(at: scrollOffset + viewportWidth / 2 - inset - spacing / 2)
    }

    func clickedMinute(scrollOffset: CGFloat, location: CGFloat, viewportWidth: CGFloat) -> Int {
        minute(at: scrollOffset + location - edgeInset(for: viewportWidth) - spacing / 2)
    }
}

private struct MinuteScrollTarget: ScrollTargetBehavior {
    let scale: MinuteRulerScale

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let viewportWidth = context.containerSize.width
        target.rect.origin.x = scale.scrollOffset(for: scale.minute(at: target.rect.minX),
                                                  viewportWidth: viewportWidth)
    }
}

struct FocusRuler: View {
    @Binding var minutes: Int
    let color: Color
    let large: Bool
    var range = FocusSession.minutes
    var interactive = true
    let scroll: RulerScrollInput
    @AppStorage("Notch.focusHaptics") private var haptics = false
    @Environment(\.notchMotionReduced) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @FocusState private var focused: Bool
    @State private var pointerFocus = false
    @State private var trackOffset = false
    @State private var sampledMinute: Int?
    @State private var dragStart: CGFloat?

    private var scale: MinuteRulerScale { .init(minutes: range, spacing: large ? 13 : 11) }
    private var enabled: Bool { isEnabled && interactive }

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { reader in
                let inset = scale.edgeInset(for: geometry.size.width)
                ScrollView(.horizontal) {
                    HStack(spacing: 0) {
                        ForEach(range, id: \.self) { minute in
                            tick(minute).frame(width: scale.spacing).id(minute)
                        }
                    }
                    .padding(.horizontal, inset)
                    .background(RulerScrollProbe(input: scroll, enabled: enabled, step: scale.spacing, start: {
                        pointerFocus = true
                        trackOffset = true
                    }, moved: {
                        if trackOffset { sample(scroll.offset, viewportWidth: geometry.size.width) }
                    }, settle: {
                        settle(using: reader, viewportWidth: geometry.size.width)
                    }))
                }
                .scrollIndicators(.hidden)
                .scrollDisabled(!enabled)
                .scrollTargetBehavior(MinuteScrollTarget(scale: scale))
                .mask {
                    LinearGradient(stops: [.init(color: .clear, location: 0),
                                           .init(color: .black, location: 0.19),
                                           .init(color: .black, location: 0.81),
                                           .init(color: .clear, location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                }
                .overlay(alignment: .top) { marker.allowsHitTesting(false).accessibilityHidden(true) }
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        guard enabled, scroll.isConnected else { return }
                        if dragStart == nil {
                            pointerFocus = true
                            focused = true
                            trackOffset = true
                            dragStart = scroll.offset
                        }
                        if let dragStart { scroll.move(to: dragStart - value.translation.width) }
                    }
                    .onEnded { _ in
                        guard dragStart != nil else { return }
                        dragStart = nil
                        settle(using: reader, viewportWidth: geometry.size.width)
                    })
                .simultaneousGesture(SpatialTapGesture().onEnded { value in
                    guard enabled, scroll.isConnected else { return }
                    pointerFocus = true
                    focused = true
                    select(to: scale.clickedMinute(scrollOffset: scroll.offset,
                                                   location: value.location.x,
                                                   viewportWidth: geometry.size.width))
                })
                .task {
                    await Task.yield()
                    if !Task.isCancelled && !trackOffset {
                        position(minutes, using: reader, viewportWidth: geometry.size.width)
                    }
                }
                .onChange(of: geometry.size.width) { _, _ in
                    trackOffset = false
                    position(minutes, using: reader, viewportWidth: geometry.size.width)
                }
                .onChange(of: enabled) { _, value in
                    trackOffset = false
                    dragStart = nil
                    if !value { position(minutes, using: reader, viewportWidth: geometry.size.width) }
                }
                .onChange(of: minutes) { _, value in
                    if sampledMinute == value {
                        sampledMinute = nil
                        return
                    }
                    sampledMinute = nil
                    trackOffset = false
                    position(value, using: reader, viewportWidth: geometry.size.width, animated: true)
                }
            }
        }
        .frame(height: large ? 52 : 43)
        .focusable(enabled)
        .focused($focused)
        .focusEffectDisabled()
        .onChange(of: focused) { _, value in if !value { pointerFocus = false } }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .home, .end, .pageUp, .pageDown]) { press in
            guard enabled else { return .ignored }
            pointerFocus = false
            switch press.key {
            case .home: select(to: range.lowerBound)
            case .end: select(to: range.upperBound)
            case .pageUp: select(to: minutes + 5)
            case .pageDown: select(to: minutes - 5)
            case .rightArrow, .upArrow: select(to: minutes + 1)
            default: select(to: minutes - 1)
            }
            return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timer duration")
        .accessibilityValue(Text("\(minutes) minutes"))
        .accessibilityAdjustableAction { direction in
            guard enabled else { return }
            switch direction {
            case .increment: select(to: minutes + 1)
            case .decrement: select(to: minutes - 1)
            @unknown default: break
            }
        }
        .help(enabled ? "Scroll, drag or click to set minutes. Use arrow keys for one-minute changes." : "Duration is locked while the timer is running.")
    }

    private func tick(_ minute: Int) -> some View {
        let major = minute.isMultiple(of: 5)
        return VStack(spacing: large ? 4 : 3) {
            Color.clear.frame(height: large ? 12 : 10)
            Capsule().fill(color.opacity(minute <= minutes ? (major ? 0.96 : 0.70) : (major ? 0.46 : 0.32)))
                .frame(width: major ? 2 : 1.4, height: major ? (large ? 24 : 19) : (large ? 18 : 14))
                .frame(height: large ? 24 : 19, alignment: .top)
            Spacer(minLength: 0)
        }
        .overlay(alignment: .top) {
            if major {
                Text(minute, format: .number)
                    .font(.system(size: large ? 10 : 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(color.opacity(minute <= minutes ? 0.92 : 0.59))
                    .fixedSize()
            }
        }
    }

    private var marker: some View {
        VStack(spacing: large ? 4 : 3) {
            Color.clear.frame(height: large ? 12 : 10)
            Capsule().fill(color).frame(width: large ? 2.8 : 2.3, height: large ? 24 : 19)
            Image(systemName: "triangle.fill")
                .font(.system(size: large ? 8 : 7, weight: .semibold))
                .foregroundStyle(color)
        }
        .overlay(alignment: .bottom) {
            if focused && enabled && !pointerFocus {
                Capsule().fill(color).frame(width: 13, height: 1.5).offset(y: 3)
            }
        }
    }

    private func change(to proposed: Int) {
        let value = min(range.upperBound, max(range.lowerBound, proposed))
        guard value != minutes else { return }
        minutes = value
        if haptics { NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now) }
    }

    private func select(to proposed: Int) {
        trackOffset = false
        sampledMinute = nil
        change(to: proposed)
    }

    private func sample(_ offset: CGFloat, viewportWidth: CGFloat) {
        let minute = scale.centeredMinute(scrollOffset: offset, viewportWidth: viewportWidth)
        guard minute != minutes else { return }
        sampledMinute = minute
        NotchPerformance.signpost.emitEvent("Timer ruler selection")
        change(to: minute)
    }

    private func settle(using reader: ScrollViewProxy, viewportWidth: CGFloat) {
        guard trackOffset, dragStart == nil, !scroll.selectionLocked else { return }
        let minute = scale.centeredMinute(scrollOffset: scroll.offset, viewportWidth: viewportWidth)
        trackOffset = false
        sampledMinute = minute == minutes ? nil : minute
        change(to: minute)
        position(minute, using: reader, viewportWidth: viewportWidth, animated: true)
    }

    private func position(_ minute: Int, using reader: ScrollViewProxy, viewportWidth: CGFloat,
                          animated: Bool = false) {
        if scroll.isConnected {
            scroll.move(to: scale.scrollOffset(for: minute, viewportWidth: viewportWidth),
                        animated: animated && !reduceMotion)
        } else {
            withAnimation(animated && !reduceMotion ? NotchDesign.selection : nil) {
                reader.scrollTo(minute, anchor: .center)
            }
        }
    }
}

// Native horizontal trackpad events stay with SwiftUI. An AppKit scroll view
// also supplies precise positions for a pointer drag or a vertical-only wheel.
final class RulerScrollInput {
    weak var view: NSScrollView?
    var isConnected: Bool { view != nil }
    var offset: CGFloat { view?.contentView.bounds.minX ?? 0 }
    var selectionLocked = false

    func move(to x: CGFloat, animated: Bool = false) {
        guard let view, let document = view.documentView else { return }
        let clip = view.contentView
        let limit = max(0, document.frame.width - clip.bounds.width)
        let destination = NSPoint(x: min(limit, max(0, x)), y: clip.bounds.minY)
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                context.timingFunction = CAMediaTimingFunction(name: .easeOut)
                clip.animator().setBoundsOrigin(destination)
            }
        } else {
            clip.scroll(to: destination)
            view.reflectScrolledClipView(clip)
        }
    }
}

private struct RulerScrollProbe: NSViewRepresentable {
    let input: RulerScrollInput
    let enabled: Bool
    let step: CGFloat
    let start: () -> Void
    let moved: () -> Void
    let settle: () -> Void

    func makeNSView(context: Context) -> Probe { Probe() }

    func updateNSView(_ view: Probe, context: Context) {
        view.input = input
        view.enabled = enabled
        view.step = step
        view.start = start
        view.moved = moved
        view.settle = settle
        view.connect()
    }

    static func dismantleNSView(_ view: Probe, coordinator: ()) { view.disconnect() }

    final class Probe: NSView {
        weak var input: RulerScrollInput?
        var enabled = true
        var step: CGFloat = 11
        var start: () -> Void = {}
        var moved: () -> Void = {}
        var settle: () -> Void = {}
        private var monitor: Any?
        private var boundsObserver: NSObjectProtocol?
        private var pendingSnap: DispatchWorkItem?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { disconnect() }
            else { connect() }
        }

        func connect() {
            guard let window, let scrollView = enclosingScrollView else { return }
            input?.view = scrollView
            guard monitor == nil else { return }
            let clip = scrollView.contentView
            clip.postsBoundsChangedNotifications = true
            // Read AppKit's live bounds, which change during both scroll and momentum.
            boundsObserver = NotificationCenter.default.addObserver(
                forName: NSView.boundsDidChangeNotification, object: clip, queue: nil
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.enabled, self.input?.selectionLocked != true else { return }
                    self.moved()
                }
            }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self, weak window, weak scrollView] event in
                guard let self, self.enabled, let scrollView, let window, window.isVisible else { return event }
                let location: NSPoint
                if event.window === window {
                    location = event.locationInWindow
                } else if event.window == nil {
                    // Some wheel events reach a nonactivating panel in screen coordinates.
                    location = window.convertPoint(fromScreen: event.locationInWindow)
                } else {
                    return event
                }
                let clip = scrollView.contentView
                guard clip.bounds.contains(clip.convert(location, from: nil)) else { return event }
                if self.input?.selectionLocked == true { return nil }
                let x = event.scrollingDeltaX
                let y = event.scrollingDeltaY
                let horizontal = x != 0 && abs(x) >= abs(y)
                if event.hasPreciseScrollingDeltas {
                    if x != 0 || y != 0 { self.start() }
                    let phase = event.momentumPhase.isEmpty ? event.phase : event.momentumPhase
                    if phase.isEmpty || phase.contains(.ended) || phase.contains(.cancelled) {
                        self.scheduleSettle()
                    } else {
                        self.pendingSnap?.cancel()
                    }
                    guard !horizontal, y != 0, let input = self.input else { return event }
                    input.move(to: input.offset - y)
                    return nil
                }
                let delta = horizontal ? x : y
                guard delta != 0, let input = self.input else { return event }
                let movement = max(self.step, abs(delta))
                self.start()
                input.move(to: input.offset + (delta < 0 ? movement : -movement))
                self.scheduleSettle()
                return nil
            }
        }

        private func scheduleSettle(delay: Double = 0.12) {
            pendingSnap?.cancel()
            let snap = DispatchWorkItem { [weak self] in
                guard let self, self.enabled, self.input?.selectionLocked != true else { return }
                self.settle()
            }
            pendingSnap = snap
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: snap)
        }

        func disconnect() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            if let boundsObserver { NotificationCenter.default.removeObserver(boundsObserver) }
            boundsObserver = nil
            pendingSnap?.cancel()
            if input?.view === enclosingScrollView { input?.view = nil }
        }
    }
}
