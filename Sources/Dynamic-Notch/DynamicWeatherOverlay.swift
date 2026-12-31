import AppKit
import Combine
import CoreGraphics
import IOKit.ps
import QuartzCore

/// Represents one visible real app window acting as a solid "building" for weather.
/// All coordinates are CALayer coordinates (origin bottom-left of the display).
struct WeatherBuilding: Equatable {
    let windowID: Int
    let rect: CGRect
    let visibleRoofSpans: [ClosedRange<CGFloat>]
    let visibleLeftSpans: [ClosedRange<CGFloat>]
    let visibleRightSpans: [ClosedRange<CGFloat>]

    var topY: CGFloat { rect.maxY }
}

/// Minimal geometry-only window inspection (zero Screen Recording or Accessibility permissions).
/// Never reads window titles or owner names; ignores our own app and Stage Manager thumbnails.
struct WeatherWindowState: Equatable {
    var buildings: [WeatherBuilding] = []
    var hasFullscreenApp = false
}

enum WeatherWindowInspector {
    static func windowList() -> [[String: Any]] {
        CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
    }

    static func inspect(_ list: [[String: Any]], displayBounds: CGRect, finderPID: pid_t?,
                        windowManagerPID: pid_t?) -> WeatherWindowState {
        let selfPID = ProcessInfo.processInfo.processIdentifier
        var state = WeatherWindowState()
        var occluders: [CGRect] = []

        for entry in list {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != selfPID, ownerPID != windowManagerPID else { continue }
            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1
            guard alpha >= 0.85,
                  let windowID = entry[kCGWindowNumber as String] as? Int,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let globalRect = CGRect(dictionaryRepresentation: boundsDict),
                  globalRect.width >= 160, globalRect.height >= 85 else { continue }

            let intersected = globalRect.intersection(displayBounds)
            guard !intersected.isNull else { continue }
            let localRect = CGRect(x: globalRect.minX - displayBounds.minX,
                                   y: displayBounds.maxY - globalRect.maxY,
                                   width: globalRect.width, height: globalRect.height)

            let coversDisplay = intersected.width >= displayBounds.width - 2
                && intersected.height >= displayBounds.height - 2
            if coversDisplay {
                if ownerPID != finderPID { state.hasFullscreenApp = true }
                // Retain the occluder in case fullscreen weather is enabled.
            }

            let nearHorizontalEdge = localRect.minX < 28 || localRect.maxX > displayBounds.width - 28
            if nearHorizontalEdge && localRect.width < 300 && localRect.height < displayBounds.height * 0.55 {
                continue
            }

            let roofVisible = localRect.maxY > 2 && localRect.maxY < displayBounds.height - 2
            let roof = roofVisible ? visibleSpans(
                minX: max(6, localRect.minX + 9), maxX: min(displayBounds.width - 6, localRect.maxX - 9),
                testY: localRect.maxY + 1, occluders: occluders
            ).filter { $0.upperBound - $0.lowerBound >= 12 } : []
            let lowerY = max(0, localRect.minY + 6)
            let upperY = min(displayBounds.height, localRect.maxY - 8)
            let left = visibleSideSpans(minY: lowerY, maxY: upperY, testX: localRect.minX - 1.5,
                                        width: displayBounds.width, occluders: occluders)
            let right = visibleSideSpans(minY: lowerY, maxY: upperY, testX: localRect.maxX + 1.5,
                                         width: displayBounds.width, occluders: occluders)

            state.buildings.append(WeatherBuilding(windowID: windowID, rect: localRect,
                                                  visibleRoofSpans: roof,
                                                  visibleLeftSpans: left, visibleRightSpans: right))
            occluders.append(localRect)
            if state.buildings.count >= 24 { break }
        }
        return state
    }

    private static func visibleSideSpans(minY: CGFloat, maxY: CGFloat, testX: CGFloat, width: CGFloat,
                                         occluders: [CGRect]) -> [ClosedRange<CGFloat>] {
        guard testX > 2, testX < width - 2 else { return [] }
        // Reuse the interval subtraction with the two axes transposed.
        let transposed = occluders.filter { testX >= $0.minX && testX <= $0.maxX }.map {
            CGRect(x: $0.minY, y: 0, width: $0.height, height: 1)
        }
        return visibleSpans(minX: minY, maxX: maxY, testY: 0.5, occluders: transposed)
    }

    static func visibleSpans(minX: CGFloat, maxX: CGFloat, testY: CGFloat,
                             occluders: [CGRect]) -> [ClosedRange<CGFloat>] {
        guard maxX > minX else { return [] }
        var segments: [ClosedRange<CGFloat>] = [minX...maxX]
        for occ in occluders where testY >= occ.minY && testY <= occ.maxY {
            var next: [ClosedRange<CGFloat>] = []
            for seg in segments {
                if occ.maxX <= seg.lowerBound || occ.minX >= seg.upperBound {
                    next.append(seg)
                } else {
                    if occ.minX > seg.lowerBound { next.append(seg.lowerBound...occ.minX) }
                    if occ.maxX < seg.upperBound { next.append(occ.maxX...seg.upperBound) }
                }
            }
            segments = next
            if segments.isEmpty { break }
        }
        return segments
    }
}

/// Deterministic lightweight PRNG so particle placement is evenly distributed across the screen.
private struct WeatherRNG {
    private var state: UInt64
    init(seed: UInt64 = 0x9F1A_3C7E_2D4B_8061) { self.state = seed }
    mutating func unit() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / Double(1 << 53)
    }
    mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
    mutating func int(_ upper: Int) -> Int { upper <= 1 ? 0 : Int(unit() * Double(upper)) % upper }
}

/// Pure spec describing one looping GPU-animated particle layer.
struct WeatherParticleSpec: Equatable {
    let x: Double
    let width: Double
    let height: Double
    let duration: Double
    let phase: Double
    let opacity: Double
    let spinRadians: Double
    let flipsHorizontally: Bool
    let depthTier: Int
    let spriteIndex: Int
}

/// Composes the ambient particle field independently of the window contact particles.
enum DynamicWeatherLayoutBuilder {
    static func particles(
        kind: DynamicWeatherKind,
        size: CGSize,
        intensity: Double,
        densityScale: Double,
        nearCameraDepth: Bool
    ) -> [WeatherParticleSpec] {
        guard size.width > 10, size.height > 10 else { return [] }
        let widthFactor = max(0.65, min(2.2, Double(size.width) / 1440.0))
        let scaled = max(0.10, min(1.0, intensity)) * max(0.25, min(1.0, densityScale)) * widthFactor
        let w = Double(size.width)
        let h = Double(size.height)
        let seed: UInt64 = switch kind {
        case .rainy: 0xAB12
        case .snowy: 0xBC24
        case .autumn: 0xCD36
        }
        var rng = WeatherRNG(seed: 0x2026_1231 ^ seed)
        var result: [WeatherParticleSpec] = []

        switch kind {
        case .rainy:
            // Restores original lush starting rain volume (~280 drops across 1440x900 at default 78% intensity).
            let farCount = max(24, Int((172.0 * scaled).rounded()))
            let midCount = max(18, Int((132.0 * scaled).rounded()))
            let nearCount = nearCameraDepth ? max(8, Int((38.0 * scaled).rounded())) : 0
            result.reserveCapacity(farCount + midCount + nearCount)

            for _ in 0..<farCount {
                let speed = rng.range(430, 540)
                let height = rng.range(22, 34)
                result.append(WeatherParticleSpec(
                    x: rng.range(3, w - 3), width: 2.5, height: height,
                    duration: (h + height + 30) / speed, phase: rng.unit(),
                    opacity: rng.range(0.30, 0.50), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 0, spriteIndex: 0
                ))
            }
            for _ in 0..<midCount {
                let speed = rng.range(660, 820)
                let height = rng.range(36, 54)
                result.append(WeatherParticleSpec(
                    x: rng.range(3, w - 3), width: 3.5, height: height,
                    duration: (h + height + 40) / speed, phase: rng.unit(),
                    opacity: rng.range(0.55, 0.80), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 1, spriteIndex: 1
                ))
            }
            for _ in 0..<nearCount {
                let speed = rng.range(900, 1080)
                let height = rng.range(56, 80)
                result.append(WeatherParticleSpec(
                    x: rng.range(5, w - 5), width: 5.0, height: height,
                    duration: (h + height + 50) / speed, phase: rng.unit(),
                    opacity: rng.range(0.38, 0.62), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 2, spriteIndex: 2
                ))
            }

        case .snowy:
            // Most flakes are soft and distant. A small number of crisp flakes make depth visible.
            let farCount = max(20, Int((112.0 * scaled).rounded()))
            let puffCount = max(16, Int((86.0 * scaled).rounded()))
            let crystalCount = max(4, Int((17.0 * scaled).rounded()))
            let nearCount = nearCameraDepth ? max(4, Int((17.0 * scaled).rounded())) : 0
            result.reserveCapacity(farCount + puffCount + crystalCount + nearCount)

            for _ in 0..<farCount {
                let d = rng.range(2.2, 4.5)
                let speed = rng.range(28, 42)
                result.append(WeatherParticleSpec(
                    x: rng.range(4, w - 4), width: d, height: d,
                    duration: (h + 40) / speed, phase: rng.unit(),
                    opacity: rng.range(0.50, 0.78), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 0, spriteIndex: 0
                ))
            }
            for _ in 0..<puffCount {
                let d = rng.range(4.5, 7.6)
                let speed = rng.range(48, 70)
                result.append(WeatherParticleSpec(
                    x: rng.range(6, w - 6), width: d, height: d,
                    duration: (h + 50) / speed, phase: rng.unit(),
                    opacity: rng.range(0.75, 0.96), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 1, spriteIndex: 1
                ))
            }
            for _ in 0..<crystalCount {
                let d = rng.range(7.0, 10.5)
                let speed = rng.range(52, 78)
                result.append(WeatherParticleSpec(
                    x: rng.range(8, w - 8), width: d, height: d,
                    duration: (h + 60) / speed, phase: rng.unit(),
                    opacity: rng.range(0.72, 0.94), spinRadians: rng.unit() > 0.5 ? .pi * 2 : -.pi * 2,
                    flipsHorizontally: false, depthTier: 1, spriteIndex: 2
                ))
            }
            for _ in 0..<nearCount {
                let d = rng.range(13.0, 23.0)
                let speed = rng.range(82, 116)
                result.append(WeatherParticleSpec(
                    x: rng.range(12, w - 12), width: d, height: d,
                    duration: (h + 80) / speed, phase: rng.unit(),
                    opacity: rng.range(0.45, 0.72), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 2, spriteIndex: 3
                ))
            }

        case .autumn:
            // Restores original lush autumn leaf volume (~58 balanced leaves across 1440x900 at default 78% intensity).
            let count = max(18, Int((74.0 * scaled).rounded()))
            result.reserveCapacity(count)
            for idx in 0..<count {
                let spriteIndex = idx % DynamicWeatherSprites.autumnLeaves.count
                let isNear = nearCameraDepth && rng.unit() > 0.78
                let baseSize = Double(DynamicWeatherSprites.autumnLeaves[spriteIndex].displaySize)
                let d = baseSize * (isNear ? rng.range(1.12, 1.38) : rng.range(0.78, 1.08))
                let speed = isNear ? rng.range(78, 108) : rng.range(48, 76)
                result.append(WeatherParticleSpec(
                    x: rng.range(14, w - 14), width: d, height: d,
                    duration: (h + d * 2 + 40) / speed, phase: rng.unit(),
                    opacity: isNear ? rng.range(0.84, 0.98) : rng.range(0.74, 0.94),
                    spinRadians: rng.unit() > 0.5 ? .pi * 2 : -.pi * 2,
                    flipsHorizontally: true,
                    depthTier: isNear ? 2 : 1,
                    spriteIndex: spriteIndex
                ))
            }
        }
        return result
    }
}

private final class DynamicWeatherWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class DynamicWeatherHostView: NSView {
    private let particleContainer = CALayer()
    private let cutoutMaskLayer = CALayer()
    private let frontParticleContainer = CALayer()
    private let frontCutoutMask = CALayer()
    private var frontAmbient = CALayer()
    private let contactContainer = CALayer()
    private let roofContainer = CALayer()
    private var ambient = CALayer()

    private struct AmbientKey: Equatable {
        let kind: DynamicWeatherKind
        let size: CGSize
        let density: Double
        let depth: Bool
        let wind: Int
    }

    private struct Flight {
        var point: CGPoint
        var velocity: CGVector
        let phase: Double
        let image: CGImage
        let layer: CALayer
    }

    private struct SettledLeaf {
        let fraction: CGFloat
        let image: CGImage
        let layer: CALayer
    }

    private enum Side {
        case left, right
        var direction: CGFloat { self == .left ? -1 : 1 }
    }

    private struct Runoff {
        let side: Side
        var flow: WeatherEdgeFlow
        let phase: CGFloat
        let layer: CALayer
    }

    private struct Release {
        var motion: WeatherReleasedMotion
        let amount: CGFloat
        let phase: Double
        let layer: CALayer
    }

    private final class Roof {
        var building: WeatherBuilding
        var deposit = WeatherRoofDeposit()
        var leftWater: CGFloat = 0
        var rightWater: CGFloat = 0
        var motion: WeatherWindowMotion
        var runoff: [Runoff] = []
        var lastSnowSlip = -Double.infinity
        var leaves: [SettledLeaf] = []
        let root = CALayer()
        let surface = CAShapeLayer()
        let leftEdge = CALayer()
        let rightEdge = CALayer()
        private let leftMask = CAShapeLayer()
        private let rightMask = CAShapeLayer()
        private var runoffSize: CGSize?
        private var renderedLeft: [ClosedRange<CGFloat>] = []
        private var renderedRight: [ClosedRange<CGFloat>] = []

        init(_ building: WeatherBuilding, kind: DynamicWeatherKind, at time: Double) {
            self.building = building
            motion = WeatherWindowMotion(at: time)
            root.anchorPoint = .zero
            surface.fillColor = switch kind {
            case .rainy: NSColor(srgbRed: 0.65, green: 0.83, blue: 0.99, alpha: 0.48).cgColor
            case .snowy: NSColor(srgbRed: 0.91, green: 0.96, blue: 1, alpha: 0.84).cgColor
            case .autumn: NSColor.clear.cgColor
            }
            surface.shadowColor = NSColor.black.cgColor
            surface.shadowOpacity = kind == .snowy ? 0.26 : 0.18
            surface.shadowRadius = 1.4
            surface.shadowOffset = CGSize(width: 0, height: -1)
            root.addSublayer(surface)
            if kind == .rainy {
                leftEdge.mask = leftMask
                rightEdge.mask = rightMask
                root.addSublayer(leftEdge)
                root.addSublayer(rightEdge)
            }
            place(on: building)
        }

        func place(on next: WeatherBuilding) {
            building = next
            root.bounds.size = next.rect.size
            root.position = next.rect.origin
            surface.frame = CGRect(origin: .zero, size: CGSize(width: next.rect.width, height: next.rect.height + 18))
            guard leftEdge.superlayer != nil else { return }
            let height = next.rect.height
            let left = next.visibleLeftSpans.map { ($0.lowerBound - next.rect.minY)...($0.upperBound - next.rect.minY) }
            let right = next.visibleRightSpans.map { ($0.lowerBound - next.rect.minY)...($0.upperBound - next.rect.minY) }
            if runoffSize != next.rect.size || left != renderedLeft || right != renderedRight {
                leftEdge.frame = CGRect(x: -8, y: 0, width: 12, height: height)
                rightEdge.frame = CGRect(x: next.rect.width - 4, y: 0, width: 12, height: height)
                Self.placeMask(leftMask, on: leftEdge, spans: left)
                Self.placeMask(rightMask, on: rightEdge, spans: right)
                runoffSize = next.rect.size
                renderedLeft = left
                renderedRight = right
            }
        }

        func edge(on side: Side) -> CALayer { side == .left ? leftEdge : rightEdge }

        func edgeIsVisible(_ side: Side, at y: CGFloat) -> Bool {
            let spans = side == .left ? building.visibleLeftSpans : building.visibleRightSpans
            return spans.contains { $0.contains(y) }
        }

        private static func placeMask(_ mask: CAShapeLayer, on edge: CALayer, spans: [ClosedRange<CGFloat>]) {
            let path = CGMutablePath()
            for span in spans {
                path.addRect(CGRect(x: 0, y: span.lowerBound, width: edge.bounds.width,
                                    height: span.upperBound - span.lowerBound))
            }
            mask.frame = edge.bounds
            mask.path = path
        }
    }

    private var ambientKey: AmbientKey?
    private var roofs: [Int: Roof] = [:]
    private var buildings: [WeatherBuilding] = []
    private var kind: DynamicWeatherKind?
    private var intensity = 0.0
    private var density = 1.0
    private var atmosphere = DynamicWeatherAtmosphere()
    private var aroundWindows = false
    private var paused = false
    private var flights: [Flight] = []
    private var released: [Release] = []
    private var pooledFlights: [CALayer] = []
    private var rng = WeatherRNG(seed: 0xC0FF_EE42_77AA_1203)
    private var lastStep: CFTimeInterval?
    private var spawnBudget = 0.0
    private var timeSinceSurfaceUpdate = 0.0
    private var gust = 0.0
    private var maskRects: [CGRect] = []
    private var frontMaskRects: [CGRect] = []
    private var maskSize: CGSize = .zero

    var hasContactWork: Bool { !paused && aroundWindows && (!roofs.isEmpty || !flights.isEmpty || !released.isEmpty) }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        let root = CALayer()
        root.masksToBounds = true
        layer = root
        particleContainer.frame = bounds
        roofContainer.frame = bounds
        root.addSublayer(particleContainer)
        root.addSublayer(roofContainer)
        root.addSublayer(frontParticleContainer)
        frontParticleContainer.addSublayer(frontAmbient)
        frontCutoutMask.contentsGravity = .resize
        particleContainer.addSublayer(ambient)
        particleContainer.addSublayer(contactContainer)
        cutoutMaskLayer.contentsGravity = .resize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        particleContainer.frame = bounds
        ambient.frame = bounds
        contactContainer.frame = bounds
        roofContainer.frame = bounds
        cutoutMaskLayer.frame = bounds
        frontParticleContainer.frame = bounds
        frontAmbient.frame = bounds
        frontCutoutMask.frame = bounds
        CATransaction.commit()
    }

    func setPaused(_ shouldPause: Bool) {
        guard paused != shouldPause else { return }
        paused = shouldPause
        lastStep = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for container in [particleContainer, frontParticleContainer, roofContainer] {
            if shouldPause {
                let time = container.convertTime(CACurrentMediaTime(), from: nil)
                container.speed = 0
                container.timeOffset = time
            } else {
                let time = container.timeOffset
                container.speed = 1
                container.timeOffset = 0
                container.beginTime = 0
                container.beginTime = container.convertTime(CACurrentMediaTime(), from: nil) - time
            }
            container.opacity = shouldPause ? 0 : 1
        }
        CATransaction.commit()
    }

    func configure(kind next: DynamicWeatherKind?, intensity: Double, densityScale: Double,
                   nearCameraDepth: Bool, showBuildingEffects: Bool,
                   atmosphere: DynamicWeatherAtmosphere = DynamicWeatherAtmosphere()) {
        let changed = next != kind
        kind = next
        self.intensity = min(1, intensity * atmosphere.intensityScale)
        density = densityScale
        aroundWindows = showBuildingEffects
        self.atmosphere = atmosphere

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if changed || !showBuildingEffects || next == nil {
            roofContainer.sublayers?.forEach { $0.removeFromSuperlayer() }
            roofs.removeAll()
            for flight in flights { flight.layer.removeFromSuperlayer() }
            flights.removeAll()
            for particle in released { particle.layer.removeFromSuperlayer() }
            released.removeAll()
            pooledFlights.removeAll()
            spawnBudget = 0
            timeSinceSurfaceUpdate = 0
            lastStep = nil
        }
        guard let next else {
            ambient.sublayers?.forEach { $0.removeFromSuperlayer() }
            frontAmbient.sublayers?.forEach { $0.removeFromSuperlayer() }
            ambientKey = nil
            particleContainer.mask = nil
            frontParticleContainer.mask = nil
            CATransaction.commit()
            return
        }

        let key = AmbientKey(kind: next, size: bounds.size, density: densityScale, depth: nearCameraDepth,
                             wind: Int((atmosphere.wind * 8).rounded()))
        if ambientKey != key {
            let old = ambient
            let oldFront = frontAmbient
            ambient = CALayer()
            ambient.frame = bounds
            ambient.opacity = 0
            frontAmbient = CALayer()
            frontAmbient.frame = bounds
            frontAmbient.opacity = 0
            particleContainer.insertSublayer(ambient, below: contactContainer)
            frontParticleContainer.addSublayer(frontAmbient)
            populateAmbient(kind: next, depth: nearCameraDepth, wind: Double(key.wind) / 8)
            ambientKey = key
            fade(old, to: 0)
            fade(oldFront, to: 0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.26) {
                old.removeFromSuperlayer()
                oldFront.removeFromSuperlayer()
            }
        }
        let opacity = pow(self.intensity, 0.72) * (atmosphere.daylight ? 1 : 0.79)
        fade(ambient, to: Float(opacity))
        fade(frontAmbient, to: Float(opacity * 0.55))
        CATransaction.commit()
    }

    private func fade(_ effectLayer: CALayer, to opacity: Float, duration: CFTimeInterval = 0.24) {
        guard abs(effectLayer.opacity - opacity) > 0.006 else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = effectLayer.presentation()?.opacity ?? effectLayer.opacity
        animation.toValue = opacity
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        effectLayer.opacity = opacity
        effectLayer.add(animation, forKey: "weatherOpacity")
    }

    private func populateAmbient(kind: DynamicWeatherKind, depth: Bool, wind: Double) {
        let specs = DynamicWeatherLayoutBuilder.particles(kind: kind, size: bounds.size,
                                                          intensity: 0.92, densityScale: density,
                                                          nearCameraDepth: depth)
        let limit = 680
        let indices = specs.count <= limit ? Array(specs.indices) : (0..<limit).map { $0 * specs.count / limit }
        for index in indices {
            let spec = specs[index]
            let target = spec.depthTier == 2 && spec.phase < 0.52 ? frontAmbient : ambient
            let now = target.convertTime(CACurrentMediaTime(), from: nil)
            let p = CALayer()
            p.contents = sprite(for: kind, index: spec.spriteIndex)
            p.bounds = CGRect(x: 0, y: 0, width: spec.width, height: spec.height)
            let start = bounds.height + spec.height
            let end = -spec.height
            p.position = CGPoint(x: spec.x, y: start)
            p.opacity = Float(spec.opacity)
            target.addSublayer(p)

            let drift = wind * bounds.height * (kind == .rainy ? 0.24 : 0.21)
            let sway = kind == .rainy ? 0 : (kind == .snowy ? 13.0 : 27.0) * (spec.phase + 0.4)
            let fall = CAKeyframeAnimation(keyPath: "position")
            fall.values = [
                CGPoint(x: spec.x - drift * 0.5, y: start),
                CGPoint(x: spec.x - drift * 0.16 + sway, y: start + (end - start) / 3),
                CGPoint(x: spec.x + drift * 0.16 - sway, y: start + (end - start) * 2 / 3),
                CGPoint(x: spec.x + drift * 0.5, y: end)
            ]
            fall.calculationMode = kind == .rainy ? .linear : .cubic
            fall.duration = spec.duration
            fall.timeOffset = spec.phase * spec.duration
            fall.beginTime = now
            fall.repeatCount = .infinity
            p.add(fall, forKey: "fall")
            if kind == .rainy {
                p.setAffineTransform(CGAffineTransform(rotationAngle: atan2(drift, start - end)))
            } else if abs(spec.spinRadians) > 0.01 {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0
                spin.toValue = spec.spinRadians
                spin.duration = max(4.5, spec.duration)
                spin.timeOffset = spec.phase * spin.duration
                spin.beginTime = now
                spin.repeatCount = .infinity
                p.add(spin, forKey: "spin")
            }
            if spec.flipsHorizontally {
                let tumble = CABasicAnimation(keyPath: "transform.scale.x")
                tumble.fromValue = 1
                tumble.toValue = 0.32
                tumble.duration = 1.6 + spec.phase * 2
                tumble.autoreverses = true
                tumble.repeatCount = .infinity
                tumble.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                p.add(tumble, forKey: "flutter")
            }
        }
    }

    private func sprite(for kind: DynamicWeatherKind, index: Int) -> CGImage {
        switch kind {
        case .rainy: [DynamicWeatherSprites.rainFar, DynamicWeatherSprites.rainMid, DynamicWeatherSprites.rainNear][index]
        case .snowy:
            [DynamicWeatherSprites.snowFar, DynamicWeatherSprites.snowMidPuff,
             DynamicWeatherSprites.snowCrystal, DynamicWeatherSprites.snowNearBokeh][index]
        case .autumn: DynamicWeatherSprites.autumnLeaves[index % DynamicWeatherSprites.autumnLeaves.count].image
        }
    }

    func updateBuildings(_ next: [WeatherBuilding], clipParticles: Bool, at time: Double = CACurrentMediaTime()) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        buildings = clipParticles ? next : []
        let rects = buildings.map(\.rect)
        let sizeChanged = bounds.size != maskSize
        if rects != maskRects || sizeChanged {
            maskRects = rects
            cutoutMaskLayer.contents = Self.makeBuildingMask(size: bounds.size, rects: rects)
            particleContainer.mask = cutoutMaskLayer.contents == nil ? nil : cutoutMaskLayer
        }
        // The faint near plane sits in front of distant windows and behind the frontmost one.
        let frontRects = Array(rects.prefix(1))
        if frontRects != frontMaskRects || sizeChanged {
            frontMaskRects = frontRects
            frontCutoutMask.contents = Self.makeBuildingMask(size: bounds.size, rects: frontRects)
            frontParticleContainer.mask = frontCutoutMask.contents == nil ? nil : frontCutoutMask
        }
        maskSize = bounds.size
        guard clipParticles, let kind else { return }
        let liveIDs = Set(next.map(\.windowID))
        for id in Array(roofs.keys) where !liveIDs.contains(id) {
            guard let removed = roofs.removeValue(forKey: id) else { continue }
            if !paused { shed(from: removed, kind: kind, at: time) }
            removed.root.removeFromSuperlayer()
        }
        for building in next {
            if let roof = roofs[building.windowID] {
                let slip = roof.motion.move(from: roof.building.rect, to: building.rect, at: time)
                roof.place(on: building)
                if let slip, kind == .snowy, !paused, time - roof.lastSnowSlip > 0.27 {
                    if slipSnow(on: roof, direction: slip, at: time) { roof.lastSnowSlip = time }
                }
                updateSurface(roof, kind: kind)
            } else if !building.visibleRoofSpans.isEmpty {
                let roof = Roof(building, kind: kind, at: time)
                roofs[building.windowID] = roof
                roofContainer.addSublayer(roof.root)
            }
        }
    }

    func stepContacts(at now: CFTimeInterval = CACurrentMediaTime()) {
        guard hasContactWork, let kind else { lastStep = nil; return }
        let dt = min(0.075, max(0, lastStep.map { now - $0 } ?? 1.0 / 30))
        lastStep = now
        let wind = atmosphere.wind + gust
        gust *= exp(-dt / 4.2)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        for index in flights.indices.reversed() {
            let flight = flights[index]
            let sway = kind == .rainy ? 0 : sin(now * 1.6 + flight.phase) * (kind == .snowy ? 15 : 33)
            let vx = flight.velocity.dx + wind * (kind == .rainy ? 95 : 34) + sway
            let next = CGPoint(x: flight.point.x + vx * dt, y: flight.point.y + flight.velocity.dy * dt)
            if let impact = WeatherContactPhysics.firstImpact(from: flight.point, to: next, on: buildings),
               let roof = roofs[impact.windowID] {
                land(flight, at: impact.point.x, on: roof, kind: kind)
                recycleFlight(at: index)
            } else if next.y < -25 || next.x < -25 || next.x > bounds.width + 25 {
                recycleFlight(at: index)
            } else {
                flights[index].point = next
                let angle = kind == .rainy ? atan2(vx, -flight.velocity.dy) : sin(now * 2 + flight.phase) * 0.72
                flight.layer.setAffineTransform(CGAffineTransform(rotationAngle: angle))
                flight.layer.position = next
            }
        }

        if kind == .rainy {
            for roof in roofs.values { stepRunoff(on: roof, seconds: dt, at: now) }
        }
        stepReleases(seconds: dt, wind: wind)

        let spans = buildings.flatMap { building in
            building.visibleRoofSpans.map { (building.topY, $0) }
        }
        if !spans.isEmpty {
            let flow: Double = switch kind { case .rainy: 39; case .snowy: 27; case .autumn: 7 }
            let width = spans.reduce(CGFloat.zero) { $0 + $1.1.upperBound - $1.1.lowerBound }
            spawnBudget += dt * flow * intensity * density * min(1.5, width / 680)
            while spawnBudget >= 1 {
                spawnBudget -= 1
                if flights.count < (kind == .rainy ? 24 : 42) {
                    spawnFlight(on: spans, coverageWidth: width, kind: kind)
                }
            }
        }

        timeSinceSurfaceUpdate += dt
        if timeSinceSurfaceUpdate >= 0.12 {
            timeSinceSurfaceUpdate = 0
            for roof in roofs.values {
                if kind == .rainy { drain(roof, wind: wind, at: now) }
                updateSurface(roof, kind: kind)
            }
        }
    }

    private func spawnFlight(on spans: [(CGFloat, ClosedRange<CGFloat>)], coverageWidth: CGFloat,
                             kind: DynamicWeatherKind) {
        var offset = CGFloat(rng.unit()) * coverageWidth
        for (top, span) in spans {
            let width = span.upperBound - span.lowerBound
            if offset > width { offset -= width; continue }
            let p = pooledFlights.popLast() ?? CALayer()
            let speed: CGFloat = switch kind {
            case .rainy: CGFloat(rng.range(290, 470))
            case .snowy: CGFloat(rng.range(37, 76))
            case .autumn: CGFloat(rng.range(38, 64))
            }
            let lift = kind == .rainy ? rng.range(67, 151) : rng.range(38, 106)
            let y = min(bounds.height + 8, top + lift)
            let x = span.lowerBound + offset - atmosphere.wind * (y - top) * (kind == .rainy ? 0.19 : 0.42)
            let point = CGPoint(x: x, y: y)
            let length = kind == .rainy ? rng.range(14, 25) : rng.range(3.4, kind == .snowy ? 6 : 12)
            let image = sprite(for: kind, index: kind == .autumn ? Int(rng.unit() * 6) : 1)
            p.contents = image
            p.bounds = CGRect(x: 0, y: 0, width: kind == .rainy ? 2.6 : length, height: length)
            p.position = point
            p.opacity = 0
            contactContainer.addSublayer(p)
            fade(p, to: 0.82, duration: 0.09)
            flights.append(Flight(point: point, velocity: CGVector(dx: rng.range(-11, 11), dy: -speed),
                                  phase: rng.range(0, 6.28), image: image, layer: p))
            return
        }
    }

    private func recycleFlight(at index: Int) {
        let flight = flights.remove(at: index)
        flight.layer.removeAllAnimations()
        flight.layer.removeFromSuperlayer()
        pooledFlights.append(flight.layer)
    }

    private func land(_ flight: Flight, at x: CGFloat, on roof: Roof, kind: DynamicWeatherKind) {
        let local = x - roof.building.rect.minX
        let fraction = local / max(1, roof.building.rect.width)
        switch kind {
        case .rainy:
            roof.deposit.collect(0.30, at: fraction)
            if rng.unit() < 0.7 {
                let p = CGPoint(x: x, y: roof.building.topY + 2)
                toss(on: contactContainer, image: DynamicWeatherSprites.waterSplash, from: p, width: 2.7,
                     sideways: CGFloat(rng.range(-8, 8)), leap: 5, drop: 5, duration: 0.31)
            }
        case .snowy:
            roof.deposit.collect(0.20, at: fraction)
        case .autumn:
            guard roof.leaves.count < 12 else { return }
            let leaf = CALayer()
            leaf.contents = flight.image
            leaf.bounds = CGRect(x: 0, y: 0, width: 14, height: 9)
            leaf.position = CGPoint(x: local, y: roof.building.rect.height + 2)
            leaf.setAffineTransform(CGAffineTransform(rotationAngle: rng.range(-0.5, 0.5)))
            roof.root.addSublayer(leaf)
            roof.leaves.append(SettledLeaf(fraction: fraction, image: flight.image, layer: leaf))
        }
    }

    private func updateSurface(_ roof: Roof, kind: DynamicWeatherKind) {
        let building = roof.building
        let width = building.rect.width
        let top = building.rect.height
        if kind == .autumn {
            for leaf in roof.leaves {
                leaf.layer.position = CGPoint(x: leaf.fraction * width, y: top + 2)
                let x = leaf.layer.position.x + building.rect.minX
                leaf.layer.isHidden = !building.visibleRoofSpans.contains { $0.contains(x) }
            }
            return
        }
        let path = CGMutablePath()
        if roof.deposit.total > 0.003 {
            for span in building.visibleRoofSpans {
                let lower = span.lowerBound - building.rect.minX
                let upper = span.upperBound - building.rect.minX
                let samples = max(2, Int((upper - lower) / 8))
                let rain = kind == .rainy
                let stepWidth = (upper - lower) / CGFloat(samples)
                var previous = CGPoint(x: lower, y: top)
                path.move(to: previous)
                for step in 1...samples {
                    let x = lower + stepWidth * CGFloat(step)
                    let level = roof.deposit.level(at: x / width)
                    let height = rain ? max(0, level - 0.08) * 2.65 : level * 7.5
                    let next = CGPoint(x: x, y: top + (step == samples ? 0 : height))
                    path.addCurve(to: next,
                                  control1: CGPoint(x: previous.x + stepWidth * 0.46, y: previous.y),
                                  control2: CGPoint(x: next.x - stepWidth * 0.46, y: next.y))
                    previous = next
                }
                path.closeSubpath()
            }
        }
        roof.surface.path = path
    }

    private func drain(_ roof: Roof, wind: Double, at time: Double) {
        let roofVelocity = roof.motion.velocity(at: time)
        let runoff = roof.deposit.drainRain(wind: wind - roofVelocity.dx / 980)
        roof.leftWater = min(0.42, roof.leftWater + runoff.left)
        roof.rightWater = min(0.42, roof.rightWater + runoff.right)
        let threshold = 0.058 + 0.055 * (1 - intensity)
        if roof.leftWater >= threshold, startRunoff(on: roof, side: .left, amount: roof.leftWater) {
            roof.leftWater = 0
        }
        if roof.rightWater >= threshold, startRunoff(on: roof, side: .right, amount: roof.rightWater) {
            roof.rightWater = 0
        }
    }

    private func startRunoff(on roof: Roof, side: Side, amount: CGFloat) -> Bool {
        let spans = side == .left ? roof.building.visibleLeftSpans : roof.building.visibleRightSpans
        guard !spans.isEmpty, roof.runoff.filter({ $0.side == side }).count < 5 else { return false }
        let width = min(4.8, 2.65 + amount * 6)
        let drop = CALayer()
        drop.contents = DynamicWeatherSprites.waterBead
        drop.bounds = CGRect(x: 0, y: 0, width: width, height: width * 2.4)
        drop.position = CGPoint(x: 6, y: roof.building.rect.height - 7)
        drop.opacity = 0
        roof.edge(on: side).addSublayer(drop)
        let flow = WeatherEdgeFlow(amount: amount, speed: CGFloat(rng.range(12, 34)))
        roof.runoff.append(Runoff(side: side, flow: flow, phase: rng.range(0, 6.28), layer: drop))
        return true
    }

    private func stepRunoff(on roof: Roof, seconds: Double, at time: Double) {
        guard !roof.runoff.isEmpty else { return }
        let windowVelocity = roof.motion.velocity(at: time)
        let height = roof.building.rect.height
        for index in roof.runoff.indices.reversed() {
            var drop = roof.runoff[index]
            drop.flow.advance(seconds: seconds, windowVelocity: windowVelocity)
            let y = height - 7 - drop.flow.distance
            if y < 6 {
                if roof.edgeIsVisible(drop.side, at: roof.building.rect.minY + 7) {
                    detachRunoff(drop, from: roof, y: max(-8, y), velocity: windowVelocity,
                                 sideways: drop.side.direction * 13)
                } else {
                    drop.layer.removeFromSuperlayer()
                }
                roof.runoff.remove(at: index)
                continue
            }

            let lean = min(2.6, max(-2.6, -windowVelocity.dx / 175))
            let wobble = sin(drop.flow.distance / 15 + drop.phase) * 0.72
            drop.layer.position = CGPoint(x: 6 + lean * 0.68 + wobble, y: y)
            drop.layer.setAffineTransform(CGAffineTransform(rotationAngle: lean * 0.075))
            drop.layer.bounds.size.height = min(20, 7 + drop.flow.amount * 15 + drop.flow.speed * 0.044)
            drop.layer.opacity = Float(min(0.77, drop.flow.age * 4.8))
            roof.runoff[index] = drop
        }
    }

    private func runoffPoint(_ drop: Runoff, on roof: Roof, y: CGFloat) -> CGPoint {
        let frame = roof.edge(on: drop.side).frame
        return CGPoint(x: roof.building.rect.minX + frame.minX + drop.layer.position.x,
                       y: roof.building.rect.minY + y)
    }

    private func detachRunoff(_ drop: Runoff, from roof: Roof, y: CGFloat, velocity: CGVector,
                              sideways: CGFloat) {
        let point = runoffPoint(drop, on: roof, y: y)
        let launch = CGVector(dx: velocity.dx * 0.5 + sideways, dy: velocity.dy * 0.42 - drop.flow.speed)
        if !addRelease(.water, at: point, velocity: launch, amount: drop.flow.amount, reusing: drop.layer) {
            drop.layer.removeFromSuperlayer()
        }
    }

    private func shed(from roof: Roof, kind: DynamicWeatherKind, at time: Double) {
        let building = roof.building
        let velocity = roof.motion.velocity(at: time)
        switch kind {
        case .autumn:
            for leaf in roof.leaves.prefix(6) where !leaf.layer.isHidden {
                let point = CGPoint(x: building.rect.minX + leaf.fraction * building.rect.width, y: building.topY)
                toss(on: contactContainer, image: leaf.image, from: point, width: 12,
                     sideways: CGFloat(rng.range(-34, 34)), leap: 8, drop: 120, duration: 1.9)
            }
        case .rainy:
            for drop in roof.runoff {
                let y = drop.layer.position.y
                guard roof.edgeIsVisible(drop.side, at: y + building.rect.minY) else { continue }
                detachRunoff(drop, from: roof, y: y, velocity: velocity, sideways: drop.side.direction * 6)
            }
            let deposits = roof.deposit.levels.indices.filter { roof.deposit.levels[$0] > 0.13 }
            for index in deposits.sorted(by: { roof.deposit.levels[$0] > roof.deposit.levels[$1] }).prefix(7) {
                let x = building.rect.minX + WeatherRoofDeposit.fraction(at: index) * building.rect.width
                guard building.visibleRoofSpans.contains(where: { $0.contains(x) }) else { continue }
                addRelease(.water, at: CGPoint(x: x, y: building.topY + 1),
                           velocity: CGVector(dx: velocity.dx * 0.55 + rng.range(-9, 9), dy: velocity.dy * 0.42),
                           amount: roof.deposit.levels[index] * 0.37, delay: rng.range(0, 0.12))
            }
        case .snowy:
            // Release small groups from the strongest deposits, with space between groups.
            for start in stride(from: 0, to: WeatherRoofDeposit.binCount, by: 4) {
                let end = min(WeatherRoofDeposit.binCount, start + 4)
                let exposed = (start..<end).filter { index in
                    let x = building.rect.minX + WeatherRoofDeposit.fraction(at: index) * building.rect.width
                    return building.visibleRoofSpans.contains(where: { $0.contains(x) })
                }
                guard let bin = exposed.max(by: { roof.deposit.levels[$0] < roof.deposit.levels[$1] }) else { continue }
                let mass = exposed.reduce(0) { $0 + roof.deposit.levels[$1] }
                guard mass > 0.14 else { continue }
                releaseSnow(from: roof, bin: bin, amount: min(1.05, mass * 0.35), velocity: velocity, drift: 0)
            }
        }
    }

    private func slipSnow(on roof: Roof, direction: CGFloat, at time: Double) -> Bool {
        let frame = roof.building.rect
        let bins = Array(roof.deposit.levels.indices)
        let leading = direction > 0 ? Array(bins.suffix(6)) : Array(bins.prefix(6))
        let exposed = leading.filter { index in
            let x = frame.minX + WeatherRoofDeposit.fraction(at: index) * frame.width
            return roof.building.visibleRoofSpans.contains(where: { $0.contains(x) })
        }
        guard let bin = exposed.max(by: { roof.deposit.levels[$0] < roof.deposit.levels[$1] }),
              roof.deposit.levels[bin] > 0.24 else { return false }
        let amount = roof.deposit.take(at: bin, limit: 0.29)
        releaseSnow(from: roof, bin: bin, amount: amount, velocity: roof.motion.velocity(at: time),
                    drift: direction * 38)
        return true
    }

    private func releaseSnow(from roof: Roof, bin: Int, amount: CGFloat, velocity: CGVector, drift: CGFloat) {
        let building = roof.building
        let x = building.rect.minX + WeatherRoofDeposit.fraction(at: bin) * building.rect.width
        let count = amount > 0.64 ? 5 : (amount > 0.28 ? 4 : 3)
        let clusterDelay = rng.range(0, 0.16)
        for piece in 0..<count {
            let offset = CGFloat(piece) - CGFloat(count - 1) / 2
            let point = CGPoint(x: x + offset * 4.4 + rng.range(-1.8, 1.8),
                                y: building.topY + rng.range(1.5, 5.5))
            let speed = CGVector(dx: velocity.dx * 0.32 + drift + offset * 4.5 + rng.range(-12, 12),
                                 dy: velocity.dy * 0.32 + rng.range(-9, 10))
            let fraction = piece == 0 ? 0.35 : 0.65 / CGFloat(count - 1)
            addRelease(.snow, at: point, velocity: speed, amount: amount * fraction,
                       delay: clusterDelay + rng.range(0, 0.11) + Double(piece) * 0.027)
        }
    }

    @discardableResult
    private func addRelease(_ material: WeatherReleaseMaterial, at point: CGPoint, velocity: CGVector,
                            amount: CGFloat, delay: Double = 0, reusing existingLayer: CALayer? = nil) -> Bool {
        guard released.count < 68 else { return false }
        let particleLayer = existingLayer ?? CALayer()
        if existingLayer == nil {
            let water = material == .water
            let width = water ? min(4.4, 2.3 + amount * 4) : min(9.0, 3.1 + amount * 20) * rng.range(0.82, 1.2)
            particleLayer.contents = water ? DynamicWeatherSprites.waterBead : DynamicWeatherSprites.snowMidPuff
            particleLayer.bounds = CGRect(x: 0, y: 0, width: width, height: width * (water ? 2.6 : 0.84))
            particleLayer.opacity = delay > 0 ? 0 : 0.82
        }
        particleLayer.position = point
        contactContainer.addSublayer(particleLayer)
        let fallScale = material == .snow ? min(1.66, 0.63 + amount * 2.0 + rng.range(0.04, 0.36)) : 1
        let motion = WeatherReleasedMotion(material: material, point: point, velocity: velocity,
                                          delay: delay, fallScale: fallScale)
        released.append(Release(motion: motion, amount: amount, phase: rng.range(0, 6.28), layer: particleLayer))
        return true
    }

    private func stepReleases(seconds: Double, wind: CGFloat) {
        for index in released.indices.reversed() {
            var particle = released[index]
            let before = particle.motion.point
            let noise = particle.motion.material == .snow ? sin(particle.phase + particle.motion.age * 3.2) * 0.26 : 0
            particle.motion.advance(seconds: seconds, wind: wind + noise)
            let next = particle.motion.point
            if particle.motion.expired || next.y < -22 || next.x < -32 || next.x > bounds.width + 32 {
                particle.layer.removeFromSuperlayer()
                released.remove(at: index)
                continue
            }
            guard particle.motion.isVisible else {
                released[index] = particle
                continue
            }
            if let hit = WeatherContactPhysics.firstImpact(from: before, to: next, on: buildings),
               let roof = roofs[hit.windowID] {
                let fraction = (hit.point.x - roof.building.rect.minX) / max(1, roof.building.rect.width)
                roof.deposit.collect(particle.amount, at: fraction)
                if particle.motion.material == .water, particle.motion.velocity.dy < -110,
                   particle.amount > 0.04 {
                    toss(on: contactContainer, image: DynamicWeatherSprites.waterSplash,
                         from: CGPoint(x: hit.point.x, y: hit.point.y + 1.5), width: 2.4,
                         sideways: rng.range(-7, 7), leap: 4, drop: 5, duration: 0.26)
                }
                particle.layer.removeFromSuperlayer()
                released.remove(at: index)
                continue
            }
            let velocity = particle.motion.velocity
            let rotation = particle.motion.material == .water
                ? atan2(velocity.dx, max(40, -velocity.dy)) : sin(particle.phase + particle.motion.age * 4.2) * 0.7
            particle.layer.position = next
            if particle.motion.material == .water {
                let height = particle.layer.bounds.height
                let stretched = min(24, particle.layer.bounds.width * 2 + max(0, -velocity.dy) * 0.027)
                particle.layer.bounds.size.height = height + (stretched - height) * (1 - exp(-seconds * 12))
            }
            particle.layer.setAffineTransform(CGAffineTransform(rotationAngle: rotation))
            particle.layer.opacity = Float(particle.motion.opacity * 0.82)
            released[index] = particle
        }
    }

    func triggerWindGust(direction: CGFloat) {
        guard hasContactWork, let kind else { return }
        gust = Double(direction) * 0.43
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for roof in roofs.values where rng.unit() < 0.47 {
            if kind == .autumn {
                if let leaf = roof.leaves.popLast() {
                    if !leaf.layer.isHidden {
                        let p = CGPoint(x: roof.building.rect.minX + leaf.layer.position.x, y: roof.building.topY + 2)
                        toss(on: contactContainer, image: leaf.image, from: p, width: 13,
                             sideways: direction * 39, leap: 10, drop: 97, duration: 1.7)
                    }
                    leaf.layer.removeFromSuperlayer()
                }
            } else if kind == .snowy {
                let index = Int(rng.unit() * Double(WeatherRoofDeposit.binCount))
                let x = roof.building.rect.minX + WeatherRoofDeposit.fraction(at: index) * roof.building.rect.width
                guard roof.building.visibleRoofSpans.contains(where: { $0.contains(x) }) else { continue }
                let amount = roof.deposit.take(at: index, limit: 0.27)
                if amount > 0.12 {
                    let time = lastStep ?? CACurrentMediaTime()
                    releaseSnow(from: roof, bin: index, amount: amount, velocity: roof.motion.velocity(at: time),
                                drift: direction * 25)
                }
            }
        }
    }

    private func toss(on container: CALayer, image: CGImage, from start: CGPoint, width: CGFloat,
                      sideways: CGFloat, leap: CGFloat, drop: CGFloat, duration: Double) {
        guard (container.sublayers?.count ?? 0) < 92 else { return }
        let p = CALayer()
        p.contents = image
        p.bounds = CGRect(x: 0, y: 0, width: width, height: width * CGFloat(image.height) / CGFloat(image.width))
        p.position = start
        container.addSublayer(p)
        let arc = CAKeyframeAnimation(keyPath: "position")
        arc.values = [start, CGPoint(x: start.x + sideways * 0.49, y: start.y + leap),
                      CGPoint(x: start.x + sideways, y: start.y - drop)]
        arc.keyTimes = [0, 0.25, 1]
        arc.calculationMode = .cubic
        let alpha = CAKeyframeAnimation(keyPath: "opacity")
        alpha.values = [0.83, 0.71, 0]
        alpha.keyTimes = [0, 0.35, 1]
        animate(p, using: [arc, alpha], duration: duration)
    }

    private func animate(_ effect: CALayer, using animations: [CAAnimation], duration: CFTimeInterval) {
        for animation in animations { animation.duration = duration }
        let group = CAAnimationGroup()
        group.animations = animations
        group.duration = duration
        group.fillMode = .forwards
        group.isRemovedOnCompletion = false
        effect.add(group, forKey: "contact")
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.045) { effect.removeFromSuperlayer() }
    }

    private static func makeBuildingMask(size: CGSize, rects: [CGRect]) -> CGImage? {
        guard !rects.isEmpty, size.width >= 1, size.height >= 1 else { return nil }
        let scale = min(1, 1800 / max(size.width, size.height))
        let width = Int(ceil(size.width * scale))
        let height = Int(ceil(size.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / size.width, y: CGFloat(height) / size.height)
        context.setBlendMode(.clear)
        for rect in rects {
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 10, cornerHeight: 10, transform: nil))
            context.fillPath()
        }
        return context.makeImage()
    }
}

@MainActor
final class DynamicWeatherOverlayController {
    private let store: DynamicWeatherStore
    private let activeScreenProvider: () -> NSScreen?

    private struct SurfaceKey: Equatable {
        let kind: DynamicWeatherKind
        let intensity: Double
        let density: Double
        let nearCameraDepth: Bool
        let aroundWindows: Bool
        let size: CGSize
        let atmosphere: DynamicWeatherAtmosphere
    }

    private struct ScreenSurface {
        var displayBounds: CGRect
        let window: DynamicWeatherWindow
        let host: DynamicWeatherHostView
        var appliedKey: SurfaceKey?
        var renderedState: WeatherWindowState?
    }

    private var surfaces: [CGDirectDisplayID: ScreenSurface] = [:]
    private var retiring: [DynamicWeatherWindow] = []
    private var subscriptions = Set<AnyCancellable>()
    private var windowWatcher: Timer?
    private var contactTimer: Timer?
    private var powerWatcher: Timer?
    private var gustTimer: Timer?
    private var lastWindowMovement = -Double.infinity
    private var onBattery = false
    private var lowPower = false
    private var sleeping = false
    private var displaysSleeping = false
    private var sessionInactive = false
    private var started = false

    init(store: DynamicWeatherStore, activeScreenProvider: @escaping () -> NSScreen?) {
        self.store = store
        self.activeScreenProvider = activeScreenProvider
    }

    func start() {
        guard !started else { return }
        started = true
        Publishers.MergeMany(
            store.$configuration.map { _ in () }.eraseToAnyPublisher(),
            store.$activeKind.map { _ in () }.eraseToAnyPublisher(),
            store.$atmosphere.map { _ in () }.eraseToAnyPublisher(),
            store.$presentationPaused.map { _ in () }.eraseToAnyPublisher()
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] in self?.reconcile() }
        .store(in: &subscriptions)

        NotificationCenter.default.addObserver(self, selector: #selector(reconcile),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let workspace = NSWorkspace.shared.notificationCenter
        let workspaceEvents = [
            NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
            NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
            NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification
        ]
        for name in workspaceEvents {
            workspace.addObserver(self, selector: #selector(workspaceChanged(_:)), name: name, object: nil)
        }
        reconcile()
    }

    func stop() {
        started = false
        stopSceneTimers()
        powerWatcher?.invalidate()
        powerWatcher = nil
        subscriptions.removeAll()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        clearSurfaces(immediately: true)
    }

    @objc private func workspaceChanged(_ notice: Notification) {
        switch notice.name {
        case NSWorkspace.willSleepNotification: sleeping = true
        case NSWorkspace.didWakeNotification: sleeping = false
        case NSWorkspace.screensDidSleepNotification: displaysSleeping = true
        case NSWorkspace.screensDidWakeNotification: displaysSleeping = false
        case NSWorkspace.sessionDidResignActiveNotification: sessionInactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: sessionInactive = false
        case NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,
             NSWorkspace.didActivateApplicationNotification, NSWorkspace.activeSpaceDidChangeNotification: break
        default: return
        }
        reconcile()
        if notice.name == NSWorkspace.didWakeNotification || notice.name == NSWorkspace.screensDidWakeNotification
            || notice.name == NSWorkspace.sessionDidBecomeActiveNotification {
            store.refreshForecast()
        }
    }

    @objc func reconcile() {
        guard started else { return }
        let config = store.configuration
        onBattery = Self.isRunningOnBattery()
        lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        watchPower(config.enabled && !sleeping && !displaysSleeping && !sessionInactive)

        let reason: String? = if !config.enabled { nil }
        else if sleeping || displaysSleeping || sessionInactive { "Paused while display is inactive" }
        else if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { "Paused (Reduce Motion)" }
        else if config.pauseOnBattery && onBattery { "Paused on battery" }
        else { nil }
        if store.runtimePauseReason != reason { store.runtimePauseReason = reason }

        guard let kind = store.activeKind, store.isActive else {
            stopSceneTimers()
            clearSurfaces(immediately: store.presentationPaused || reason != nil)
            return
        }

        let targetScreens = resolvedScreens(for: config.displays)
        let targetIDs = Set(targetScreens.compactMap(\.displayID))
        for id in Array(surfaces.keys) where !targetIDs.contains(id) {
            surfaces.removeValue(forKey: id)?.window.orderOut(nil)
        }

        let density = config.performance.densityScale(onBattery: onBattery, lowPowerMode: lowPower)
        let aroundWindows = config.layer == .behindActiveWindow
        for screen in targetScreens {
            guard let id = screen.displayID else { continue }
            let quartzBounds = CGDisplayBounds(id)
            var surface: ScreenSurface
            if let existing = surfaces[id] {
                surface = existing
                if surface.window.frame != screen.frame {
                    surface.window.setFrame(screen.frame, display: false)
                    surface.host.frame = CGRect(origin: .zero, size: screen.frame.size)
                }
                if surface.displayBounds != quartzBounds {
                    surface.displayBounds = quartzBounds
                    surface.renderedState = nil
                }
            } else {
                let window = DynamicWeatherWindow(contentRect: screen.frame, styleMask: [.borderless],
                                                  backing: .buffered, defer: false)
                window.isOpaque = false
                window.backgroundColor = .clear
                window.hasShadow = false
                window.ignoresMouseEvents = true
                window.hidesOnDeactivate = false
                window.isReleasedWhenClosed = false
                window.animationBehavior = .none
                let host = DynamicWeatherHostView(frame: NSRect(origin: .zero, size: screen.frame.size))
                host.autoresizingMask = [.width, .height]
                window.contentView = host
                surface = ScreenSurface(displayBounds: quartzBounds, window: window, host: host)
            }
            applyWindowOptions(surface.window, config: config)
            let key = SurfaceKey(kind: kind, intensity: config.intensity, density: density,
                                 nearCameraDepth: config.nearCameraDepth, aroundWindows: aroundWindows,
                                 size: screen.frame.size, atmosphere: store.atmosphere)
            if surface.appliedKey != key {
                if surface.appliedKey?.kind != kind || surface.appliedKey?.aroundWindows != aroundWindows
                    || surface.appliedKey?.size != key.size {
                    surface.renderedState = nil
                }
                surface.host.layout()
                surface.host.configure(kind: kind, intensity: config.intensity, densityScale: density,
                                       nearCameraDepth: config.nearCameraDepth, showBuildingEffects: aroundWindows,
                                       atmosphere: store.atmosphere)
                surface.appliedKey = key
            }
            surfaces[id] = surface
        }

        if updateWindowBuildings() { lastWindowMovement = CACurrentMediaTime() }
        for surface in surfaces.values where !surface.window.isVisible { surface.window.orderFrontRegardless() }
        updateSceneTimers()
    }

    private func clearSurfaces(immediately: Bool) {
        let departing = surfaces.values.map(\.window)
        surfaces.removeAll()
        if immediately {
            (retiring + departing).forEach { $0.orderOut(nil) }
            retiring.removeAll()
            return
        }
        guard !departing.isEmpty else { return }
        retiring += departing
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.18
            for window in departing { window.animator().alphaValue = 0 }
        } completionHandler: { [weak self] in
            Task { @MainActor in
                departing.forEach { $0.orderOut(nil) }
                self?.retiring.removeAll { window in departing.contains { $0 === window } }
            }
        }
    }

    private func watchPower(_ enabled: Bool) {
        if !enabled { powerWatcher?.invalidate(); powerWatcher = nil; return }
        guard powerWatcher == nil else { return }
        let timer = Timer(timeInterval: 4, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Self.isRunningOnBattery() != self.onBattery
                    || ProcessInfo.processInfo.isLowPowerModeEnabled != self.lowPower else { return }
                self.reconcile()
            }
        }
        timer.tolerance = 0.6
        RunLoop.main.add(timer, forMode: .common)
        powerWatcher = timer
    }

    private func updateSceneTimers() {
        let config = store.configuration
        let around = config.layer == .behindActiveWindow
        if !surfaces.isEmpty && (around || config.hideInFullscreen) {
            if windowWatcher == nil { scheduleWindowScan(aroundWindows: around) }
        } else {
            windowWatcher?.invalidate()
            windowWatcher = nil
        }
        let contacts = around && surfaces.values.contains { $0.host.hasContactWork }
        if contacts {
            if contactTimer == nil {
                let timer = Timer(timeInterval: 1.0 / 45, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        let time = CACurrentMediaTime()
                        for surface in self.surfaces.values { surface.host.stepContacts(at: time) }
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                contactTimer = timer
            }
            if gustTimer == nil { scheduleNextGust() }
        } else {
            contactTimer?.invalidate()
            contactTimer = nil
            gustTimer?.invalidate()
            gustTimer = nil
        }
    }

    private func scheduleWindowScan(aroundWindows: Bool) {
        let recentlyMoved = CACurrentMediaTime() - lastWindowMovement < 0.45
        let scanRate = aroundWindows ? (recentlyMoved ? 1.0 / 45 : 0.105) : 0.46
        let timer = Timer(timeInterval: scanRate, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.windowWatcher = nil
                if self.updateWindowBuildings() { self.lastWindowMovement = CACurrentMediaTime() }
                self.updateSceneTimers()
            }
        }
        timer.tolerance = scanRate * 0.16
        RunLoop.main.add(timer, forMode: .common)
        windowWatcher = timer
    }

    private func scheduleNextGust() {
        let timer = Timer(timeInterval: Double.random(in: 26...56), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.gustTimer = nil
                let wind = self.store.atmosphere.wind
                for surface in self.surfaces.values {
                    let direction: CGFloat = abs(wind) > 0.18 ? (wind > 0 ? 1 : -1) : (Bool.random() ? 1 : -1)
                    surface.host.triggerWindGust(direction: direction)
                }
                self.updateSceneTimers()
            }
        }
        timer.tolerance = 2
        RunLoop.main.add(timer, forMode: .common)
        gustTimer = timer
    }

    private func stopSceneTimers() {
        windowWatcher?.invalidate()
        windowWatcher = nil
        contactTimer?.invalidate()
        contactTimer = nil
        gustTimer?.invalidate()
        gustTimer = nil
    }

    @discardableResult
    private func updateWindowBuildings() -> Bool {
        guard !surfaces.isEmpty else { return false }
        let config = store.configuration
        let around = config.layer == .behindActiveWindow
        let needsScan = around || config.hideInFullscreen
        let windowList = needsScan ? WeatherWindowInspector.windowList() : []
        let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier
        let manager = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first?.processIdentifier
        var moved = false

        for id in Array(surfaces.keys) {
            guard var surface = surfaces[id] else { continue }
            let next = WeatherWindowInspector.inspect(windowList, displayBounds: surface.displayBounds,
                                                      finderPID: finder, windowManagerPID: manager)
            surface.host.setPaused(config.hideInFullscreen && next.hasFullscreenApp)
            if next != surface.renderedState {
                if around, let previous = surface.renderedState, previous.buildings.map(\.rect) != next.buildings.map(\.rect) {
                    moved = true
                }
                surface.host.updateBuildings(next.buildings, clipParticles: around)
                surface.renderedState = next
                surfaces[id] = surface
            }
        }
        return moved
    }

    private func applyWindowOptions(_ window: DynamicWeatherWindow, config: DynamicWeatherConfiguration) {
        let level: NSWindow.Level = switch config.layer {
        case .desktopOnly:
            NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        case .behindActiveWindow, .aboveWindows:
            NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        }
        if window.level != level { window.level = level }

        let fullscreenBehavior: NSWindow.CollectionBehavior = config.hideInFullscreen ? .fullScreenNone : .fullScreenAuxiliary
        let desiredBehavior: NSWindow.CollectionBehavior = [.canJoinAllSpaces, .ignoresCycle, .stationary, fullscreenBehavior]
        if window.collectionBehavior != desiredBehavior { window.collectionBehavior = desiredBehavior }

        let sharing: NSWindow.SharingType = config.hideFromCapture ? .none : .readOnly
        if window.sharingType != sharing { window.sharingType = sharing }
    }

    private func resolvedScreens(for mode: DynamicWeatherDisplays) -> [NSScreen] {
        switch mode {
        case .allDisplays: NSScreen.screens
        case .activeDisplay: [activeScreenProvider() ?? NSScreen.main ?? NSScreen.screens.first].compactMap { $0 }
        }
    }

    private static func isRunningOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeRetainedValue() as String? else {
            return false
        }
        return type == kIOPSBatteryPowerValue
    }
}

private extension NSScreen {
    var displayID: CGDirectDisplayID? {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
    }
}
