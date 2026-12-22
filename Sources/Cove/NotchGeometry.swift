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

    init(screen: NSScreen, profile: DisplayProfile = DisplayProfile(), radius: CGFloat = 23) {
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
                  profile: profile, radius: radius)
    }

    init(screenFrame: NSRect, visibleFrame: NSRect, cameraArea: NSRect? = nil, topInset: CGFloat = 0,
         menuBarHeight: CGFloat = 24, profile: DisplayProfile = DisplayProfile(), radius: CGFloat = 23) {
        self.screenFrame = screenFrame
        self.visibleFrame = visibleFrame
        self.cameraArea = cameraArea
        self.topInset = topInset
        self.menuBarHeight = menuBarHeight
        self.profile = profile
        self.radius = radius
    }

    var notchWidth: CGFloat? { cameraArea?.width }

    var anchor: CGFloat {
        if cameraArea != nil { return screenFrame.maxY }
        return min(visibleFrame.maxY, screenFrame.maxY - menuBarHeight) - 6
    }

    var center: CGFloat {
        cameraArea?.midX ?? screenFrame.midX + profile.virtualOffset * max(0, (screenFrame.width - 620) / 2)
    }

    var idleSize: CGSize {
        CGSize(width: notchWidth.map { $0 + 8 } ?? 106, height: notchWidth == nil ? 23 : max(24, topInset))
    }

    var compactSize: CGSize {
        CGSize(width: notchWidth.map { $0 + 76 } ?? 186, height: notchWidth == nil ? 31 : idleSize.height + 3)
    }

    var capHeight: CGFloat { idleSize.height }

    var availableWidth: CGFloat { 2 * min(center - screenFrame.minX, screenFrame.maxX - center) }
    var availableHeight: CGFloat { anchor - screenFrame.minY }

    func frame(for presentation: NotchPresentation, mediaSection: MediaSection = .player,
               homeWidth: CGFloat? = nil) -> NSRect {
        Self.frame(for: presentation, center: center, anchor: anchor, availableWidth: availableWidth,
                   availableHeight: availableHeight, idleSize: idleSize, compactSize: compactSize,
                   profile: profile, mediaSection: mediaSection, homeWidth: homeWidth)
    }

    static func frame(for presentation: NotchPresentation, center: CGFloat, anchor: CGFloat,
                      availableWidth: CGFloat, availableHeight: CGFloat, idleSize: CGSize,
                      compactSize: CGSize, profile: DisplayProfile, mediaSection: MediaSection = .player,
                      homeWidth: CGFloat? = nil) -> NSRect {
        let size: CGSize
        switch presentation {
        case .idle: size = idleSize
        case .compact: size = compactSize
        case let .expanded(tab, widget):
            let content: CGSize
            switch tab {
            case .media:
                content = CGSize(width: 370, height: mediaSection == .player ? 173 : 288)
            case .clipboard: content = CGSize(width: 586, height: 233)
            case .agenda: content = CGSize(width: 468, height: 242)
            case .library: content = CGSize(width: 464, height: 245)
            case .today where widget == nil:
                content = CGSize(width: homeWidth.map { max(idleSize.width + 28, $0 + 68) } ?? 448,
                                 height: homeWidth == nil ? 235 : 167)
            case .shelf: content = CGSize(width: 422, height: 188)
            case .today:
                switch widget {
                case .weather, .awake, .shortcuts: content = CGSize(width: 432, height: 226)
                case .focus: content = CGSize(width: 550, height: 300)
                case .camera: content = CGSize(width: 475, height: 295)
                case .notes, .reminders, .agents: content = CGSize(width: 504, height: 271)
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
    static let dockHeight: CGFloat = 29
    static let dockGap: CGFloat = 6
    static let dockBottom: CGFloat = 3
    static let dockReserve = dockHeight + dockGap + dockBottom

    let bounds: CGRect
    let compactHeight: CGFloat
    let expandedHeight: CGFloat

    var reveal: CGFloat {
        let travel = max(1, min(128, expandedHeight - compactHeight))
        return Self.ease((bounds.height - compactHeight) / travel)
    }

    var dockReveal: CGFloat { Self.ease((reveal - 0.24) / 0.70) }

    var contentReveal: CGFloat { Self.ease((reveal - 0.14) / 0.78) }

    var surface: CGRect {
        CGRect(x: bounds.minX, y: bounds.minY, width: bounds.width,
               height: max(0, bounds.height - Self.dockReserve * dockReveal))
    }

    func dock(width: CGFloat) -> CGRect {
        CGRect(x: bounds.midX - width / 2,
               y: surface.maxY + Self.dockGap - (1 - dockReveal) * Self.dockGap,
               width: width, height: Self.dockHeight)
    }

    func contains(_ point: CGPoint, shape: CoveSilhouette, dockWidth: CGFloat, hover: Bool) -> Bool {
        if shape.path(in: surface).contains(point) { return true }
        guard dockReveal > 0.45 else { return false }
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
    private struct Axis {
        let start: CGFloat
        let end: CGFloat
        let velocity: CGFloat
        let frequency: CGFloat

        func sample(seconds: TimeInterval) -> (position: CGFloat, velocity: CGFloat) {
            let displacement = start - end
            let elapsed = max(0, seconds)
            let slope = velocity + frequency * displacement
            let decay = exp(-frequency * elapsed)
            let offset = displacement + slope * elapsed
            return (end + decay * offset, decay * (slope - frequency * offset))
        }
    }

    let target: CGRect
    let startedAt: TimeInterval
    private let width: Axis
    private let height: Axis

    init(from frame: CGRect, to target: CGRect, at now: TimeInterval, replacing previous: Self? = nil,
         speed: Double = 1) {
        let inherited = previous?.sample(at: now, speed: speed)
        let collapsing = target.height < frame.height && target.width < frame.width
        let frequency: CGFloat = collapsing ? 34 : 27
        width = Axis(start: frame.width, end: target.width, velocity: inherited?.velocity.width ?? 0, frequency: frequency)
        height = Axis(start: frame.height, end: target.height, velocity: inherited?.velocity.height ?? 0, frequency: frequency)
        self.target = target
        startedAt = now
    }

    func sample(at now: TimeInterval, speed: Double = 1)
        -> (frame: CGRect, velocity: CGSize, settled: Bool) {
        let elapsed = max(0, now - startedAt) * speed
        let x = width.sample(seconds: elapsed)
        let y = height.sample(seconds: elapsed)
        let settled = elapsed >= 0.40 ||
            (abs(x.position - target.width) < 0.28 && abs(y.position - target.height) < 0.28 &&
             abs(x.velocity) < 8 && abs(y.velocity) < 8)
        let size = CGSize(width: max(1, x.position), height: max(1, y.position))
        return (settled ? target : CGRect(x: target.midX - size.width / 2, y: target.maxY - size.height,
                                          width: size.width, height: size.height),
                settled ? .zero : CGSize(width: x.velocity, height: y.velocity), settled)
    }
}
