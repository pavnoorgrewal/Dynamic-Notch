import AppKit
import SwiftUI

struct DisplayLayout {
    let screenFrame: NSRect
    let visibleFrame: NSRect
    let cameraArea: NSRect?
    let topInset: CGFloat
    let menuBarHeight: CGFloat
    var profile: DisplayProfile
    var radius: CGFloat
    var experience: NotchExperience

    init(screen: NSScreen, profile: DisplayProfile = DisplayProfile(), radius: CGFloat = 23,
         experience: NotchExperience = NotchExperience()) {
        let camera: NSRect?
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea, right.minX > left.maxX {
            camera = NSRect(x: left.maxX, y: screen.frame.maxY - screen.safeAreaInsets.top,
                            width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
        } else {
            camera = nil
        }
        self.init(screenFrame: screen.frame, visibleFrame: screen.visibleFrame, cameraArea: camera,
                  topInset: screen.safeAreaInsets.top, menuBarHeight: NSStatusBar.system.thickness,
                  profile: profile, radius: radius, experience: experience)
    }

    init(screenFrame: NSRect, visibleFrame: NSRect, cameraArea: NSRect? = nil, topInset: CGFloat = 0,
         menuBarHeight: CGFloat = 24, profile: DisplayProfile = DisplayProfile(), radius: CGFloat = 23,
         experience: NotchExperience = NotchExperience()) {
        self.screenFrame = screenFrame
        self.visibleFrame = visibleFrame
        self.cameraArea = cameraArea
        self.topInset = topInset
        self.menuBarHeight = menuBarHeight
        self.profile = profile
        self.radius = radius
        self.experience = experience
    }

    var notchWidth: CGFloat? { cameraArea?.width }

    var anchor: CGFloat {
        if cameraArea != nil || profile.virtualPosition == .atEdge { return screenFrame.maxY }
        return min(visibleFrame.maxY, screenFrame.maxY - menuBarHeight) - 6
    }

    var center: CGFloat {
        cameraArea?.midX ?? screenFrame.midX + profile.virtualOffset * max(0, (screenFrame.width - 620) / 2)
    }

    var idleSize: CGSize {
        CGSize(width: notchWidth.map { $0 + 8 } ?? 106 * experience.compactWidth,
               height: cameraArea.map { $0.height } ?? 23 * experience.compactHeight)
    }

    var compactSize: CGSize { compactSize(for: .playback) }

    func compactSize(for activity: CompactActivity, longTimer: Bool = false) -> CGSize {
        let contentWidth: CGFloat
        switch activity {
        case .focus, .focusPlayback, .namedTimer:
            let font = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
            let countdown = longTimer ? "000:00" : "00:00"
            contentWidth = (countdown as NSString).size(withAttributes: [.font: font]).width
        case .completed, .completedPlayback:
            contentWidth = (NotchInteraction.completionLabel as NSString).size(withAttributes: [
                .font: NSFont.systemFont(ofSize: 10, weight: .semibold)
            ]).width
        case .playback: contentWidth = NotchInteraction.artworkSize
        default: contentWidth = 17
        }
        let wing = max(48 * experience.compactWidth, ceil(contentWidth) + 20)
        return CGSize(width: notchWidth.map { $0 + 2 * wing } ?? max(204 * experience.compactWidth, 2 * wing),
                      height: notchWidth == nil ? 31 * experience.compactHeight : capHeight)
    }

    var showsPanel: Bool { notchWidth != nil || profile.virtualNotch != false }

    var capHeight: CGFloat { idleSize.height }

    var availableWidth: CGFloat { 2 * min(center - screenFrame.minX, screenFrame.maxX - center) }
    var availableHeight: CGFloat { anchor - screenFrame.minY }

    func hasSamePanelGeometry(as other: Self) -> Bool {
        screenFrame == other.screenFrame && cameraArea == other.cameraArea &&
            anchor == other.anchor && radius == other.radius && profile == other.profile &&
            idleSize == other.idleSize && compactSize == other.compactSize
    }

    func chrome(in bounds: CGRect) -> NotchChrome {
        // Give every route the same reveal distance so retargeting cannot reposition
        // the dock or change the silhouette before the window frame moves.
        NotchChrome(bounds: bounds, compactHeight: compactSize.height,
                    expandedHeight: compactSize.height + 48, previewHeight: NotchInteraction.previewExtent)
    }

    func frame(for presentation: NotchPresentation,
               homeWidth: CGFloat? = nil, homeHeight: CGFloat? = nil,
               dropBoxHasFiles: Bool = true, compactTimerLong: Bool = false, detailHeight: CGFloat? = nil) -> NSRect {
        let compact: CGSize
        switch presentation {
        case .compact(let activity), .hover(let activity):
            compact = compactSize(for: activity, longTimer: compactTimerLong)
        default: compact = compactSize
        }
        return Self.frame(for: presentation, center: center, anchor: anchor, availableWidth: availableWidth,
                   availableHeight: availableHeight, idleSize: idleSize, compactSize: compact,
                   profile: profile, homeWidth: homeWidth, homeHeight: homeHeight,
                   dropBoxHasFiles: dropBoxHasFiles, detailHeight: detailHeight)
    }

    static func frame(for presentation: NotchPresentation, center: CGFloat, anchor: CGFloat,
                      availableWidth: CGFloat, availableHeight: CGFloat, idleSize: CGSize,
                      compactSize: CGSize, profile: DisplayProfile,
                      homeWidth: CGFloat? = nil, homeHeight: CGFloat? = nil,
                      dropBoxHasFiles: Bool = true, detailHeight: CGFloat? = nil) -> NSRect {
        func hoverSize(_ base: CGSize) -> CGSize {
            CGSize(width: base.width + NotchInteraction.hoverWidth, height: base.height + NotchInteraction.hoverDepth)
        }
        let size: CGSize
        switch presentation {
        case .idle: size = idleSize
        case .compact: size = compactSize
        case .hover(let activity):
            let base = activity.isIdle ? idleSize : compactSize
            size = hoverSize(base)
        case .mediaPreview:
            let hover = hoverSize(compactSize)
            size = CGSize(width: hover.width + NotchInteraction.previewWidth,
                          height: hover.height + NotchInteraction.previewHeight)
        case .detail(let detail):
            size = CGSize(width: detail.size.width * profile.widthScale,
                          height: idleSize.height + (detailHeight ?? detail.size.height) * profile.heightScale)
        case let .expanded(tab, widget):
            let home = CGSize(width: homeWidth.map { max(idleSize.width + 26, $0 + 26) } ?? 448,
                              height: homeHeight.map { $0 + NotchChrome.dockReserve + 10 } ?? 165)
            let content: CGSize
            switch tab {
            case .media: content = home
            case .clipboard: content = CGSize(width: 586, height: 233)
            case .agenda: content = CGSize(width: 468, height: 242)
            case .library: content = CGSize(width: 464, height: 245)
            case .today where widget == nil:
                content = home
            case .shelf:
                let minimumHeight = ShelfMetrics.contentHeight(hasFiles: dropBoxHasFiles) + NotchChrome.dockReserve + 11
                content = CGSize(width: max(home.width, 401), height: max(home.height, minimumHeight))
            case .today:
                switch widget {
                case .weather, .awake: content = CGSize(width: 432, height: 226)
                case .focus, .timer: content = CGSize(width: 352, height: 179)
                case .camera: content = CGSize(width: 475, height: 295)
                case .notes, .reminders: content = CGSize(width: 504, height: 271)
                default: content = CGSize(width: 520, height: 266)
                }
            default: content = CGSize(width: 524, height: 262)
            }
            size = CGSize(width: content.width * profile.widthScale,
                          height: idleSize.height + content.height * profile.heightScale)
        }
        let width = max(1, min(availableWidth - 12, size.width))
        let height = max(1, min(availableHeight - 10, size.height))
        return NSRect(x: center - width / 2, y: anchor - height, width: width, height: height)
    }
}

struct NotchChrome {
    static let dockHeight: CGFloat = 30
    static let dockGap: CGFloat = 7
    static let dockBottom: CGFloat = 3
    static let dockReserve = dockHeight + dockGap + dockBottom

    let bounds: CGRect
    let compactHeight: CGFloat
    let expandedHeight: CGFloat
    var previewHeight: CGFloat = 0

    private var growth: CGFloat { max(0, bounds.height - compactHeight - previewHeight) }

    var reveal: CGFloat {
        let travel = max(1, min(148, (expandedHeight - compactHeight) * 0.88))
        return Self.ease(growth / travel)
    }

    private var dockTravel: CGFloat {
        let available = max(Self.dockReserve, expandedHeight - compactHeight)
        let start = min(22, (available - Self.dockReserve) * 0.30)
        let distance = max(Self.dockReserve, min(116, available) - start)
        return min(Self.dockReserve, max(0, growth - start) * Self.dockReserve / distance)
    }

    var dockReveal: CGFloat { Self.ease((dockTravel - 20) / (Self.dockReserve - 20)) }
    var dockIsVisible: Bool { dockReveal > 0.45 }

    var contentReveal: CGFloat { Self.ease((reveal - 0.18) / 0.78) }

    /// Lay out at the destination size, then fit the composition within the visible surface.
    /// This keeps fixed-width content and scroll views stable while the native window moves.
    func contentFit(size: CGSize, inset: CGFloat, top: CGFloat, bottom: CGFloat) -> CGFloat {
        let availableWidth = max(0, surface.width - 2 * inset)
        let availableHeight = max(0, surface.height - top - bottom)
        return min(1, availableWidth / max(1, size.width), availableHeight / max(1, size.height))
    }

    var surface: CGRect {
        CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width,
               height: max(0, bounds.height - dockTravel))
    }

    func dock(width: CGFloat) -> CGRect {
        CGRect(x: bounds.midX - width / 2,
               y: surface.maxY + Self.dockGap - (1 - dockReveal) * Self.dockGap,
               width: width, height: Self.dockHeight)
    }

    func contains(_ point: CGPoint, shape: DynamicNotchSilhouette, dockWidth: CGFloat, hover: Bool) -> Bool {
        if shape.path(in: surface).contains(point) { return true }
        guard dockIsVisible else { return false }
        let dock = dock(width: dockWidth)
        if Capsule().path(in: dock).contains(point) { return true }
        guard hover else { return false }
        // The small corridor between the panel and dock keeps pointer travel continuous.
        return CGRect(x: dock.minX - 5, y: surface.maxY - 8, width: dock.width + 10,
                      height: dock.maxY - surface.maxY + 13).contains(point)
    }

    static func ease(_ value: CGFloat) -> CGFloat {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}

struct NotchFrameMotion {
    typealias Sample = (frame: CGRect, velocity: CGSize, settled: Bool)

    private struct Axis {
        let start: CGFloat
        let end: CGFloat
        let velocity: CGFloat

        func sample(spring: Spring, seconds: TimeInterval) -> (position: CGFloat, velocity: CGFloat) {
            let target = end - start
            return (start + spring.value(target: target, initialVelocity: velocity, time: seconds),
                    spring.velocity(target: target, initialVelocity: velocity, time: seconds))
        }
    }

    let target: CGRect
    let startedAt: TimeInterval
    let kind: NotchMotion.TransitionKind
    private let speed: Double
    private let spring: Spring
    private let width: Axis
    private let height: Axis
    private var elapsed: TimeInterval = 0
    private var lastFrameTime: TimeInterval

    var rendered: Sample { sample(elapsed: elapsed) }

    init(from frame: CGRect, to target: CGRect, at now: TimeInterval, replacing previous: Self? = nil,
         speed: Double = 1, kind: NotchMotion.TransitionKind? = nil) {
        let inherited = previous?.rendered.velocity ?? .zero
        let collapsing = target.height < frame.height && target.width <= frame.width
        let resolvedKind = kind ?? (collapsing ? .collapse : .expand)
        self.kind = resolvedKind
        self.speed = speed
        let frequency = resolvedKind.frequency
        spring = Spring(stiffness: frequency * frequency, damping: 2 * frequency)
        func velocity(_ inherited: CGFloat, from start: CGFloat, to end: CGFloat) -> CGFloat {
            let limit = frequency * (end - start)
            return min(max(inherited / speed, min(0, limit)), max(0, limit))
        }
        // Preserve compatible velocity. A critically damped axis stays between its
        // endpoints when the inherited velocity is directed toward the new target and bounded by ω × distance.
        width = Axis(start: frame.width, end: target.width,
                     velocity: velocity(inherited.width, from: frame.width, to: target.width))
        height = Axis(start: frame.height, end: target.height,
                      velocity: velocity(inherited.height, from: frame.height, to: target.height))
        self.target = target
        startedAt = now
        lastFrameTime = now
    }

    mutating func advance(to timestamp: TimeInterval) -> Sample {
        if timestamp > lastFrameTime {
            elapsed += min(timestamp - lastFrameTime, NotchMotion.maximumFrameStep) * speed
            lastFrameTime = timestamp
        }
        return rendered
    }

    func sample(at now: TimeInterval) -> Sample {
        sample(elapsed: max(0, now - startedAt) * speed)
    }

    private func sample(elapsed: TimeInterval) -> Sample {
        let x = width.sample(spring: spring, seconds: elapsed)
        let y = height.sample(spring: spring, seconds: elapsed)
        let settled = elapsed >= kind.minimumDuration &&
            abs(x.position - target.width) < 0.45 && abs(y.position - target.height) < 0.45 &&
            abs(x.velocity) < 10 && abs(y.velocity) < 10
        let size = CGSize(width: max(1, x.position), height: max(1, y.position))
        return (settled ? target : CGRect(x: target.midX - size.width / 2, y: target.maxY - size.height,
                                          width: size.width, height: size.height),
                settled ? .zero : CGSize(width: x.velocity * speed, height: y.velocity * speed), settled)
    }
}
