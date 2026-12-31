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
    let leftEdgeVisible: Bool
    let rightEdgeVisible: Bool

    var topY: CGFloat { rect.maxY }
}

/// Minimal geometry-only window inspection (zero Screen Recording or Accessibility permissions).
/// Never reads window titles or owner names; ignores our own app and Stage Manager thumbnails.
struct WeatherWindowState: Equatable {
    var buildings: [WeatherBuilding] = []
    var hasFullscreenApp = false
}

enum WeatherWindowInspector {
    static func inspect(displayBounds: CGRect, finderPID: pid_t?) -> WeatherWindowState {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else {
            return WeatherWindowState()
        }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        let windowManagerPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.WindowManager").first?.processIdentifier
        var state = WeatherWindowState()
        var occluders: [CGRect] = []

        for entry in list {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t,
                  ownerPID != selfPID,
                  ownerPID != windowManagerPID else { continue }
            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha >= 0.85 else { continue }
            guard let windowID = entry[kCGWindowNumber as String] as? Int,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let globalRect = CGRect(dictionaryRepresentation: boundsDict) else { continue }

            let intersected = globalRect.intersection(displayBounds)
            guard !intersected.isNull, intersected.width >= 220, intersected.height >= 110 else { continue }

            // Convert Quartz top-left coordinates to CALayer bottom-left coordinates on this display.
            let localX = intersected.minX - displayBounds.minX
            let localTopY = intersected.minY - displayBounds.minY
            let localBottomY = displayBounds.height - (localTopY + intersected.height)
            let localRect = CGRect(x: localX, y: localBottomY, width: intersected.width, height: intersected.height)

            // Detect real full-screen apps (excluding Finder's desktop wallpaper window).
            let coversScreen = localRect.width >= displayBounds.width - 2
                && localRect.height >= displayBounds.height - 2
            if coversScreen {
                if ownerPID != finderPID { state.hasFullscreenApp = true }
                continue
            }

            // Skip narrow left/right edge Stage Manager thumbnails even if reported under app PIDs.
            let nearHorizontalEdge = localRect.minX < 28 || localRect.maxX > displayBounds.width - 28
            if nearHorizontalEdge && localRect.width < 300 && localRect.height < displayBounds.height * 0.55 {
                continue
            }

            // Compute visible roof spans (only unoccluded segments below the menu bar).
            let roofY = localRect.maxY
            var spans: [ClosedRange<CGFloat>] = []
            if roofY <= displayBounds.height - 34 && roofY >= 80 {
                spans = visibleSpans(
                    minX: localRect.minX + 12,
                    maxX: localRect.maxX - 12,
                    testY: roofY - 2,
                    occluders: occluders
                ).filter { $0.upperBound - $0.lowerBound >= 56 }
            }

            let midY = localRect.midY
            let leftOpen = !occluders.contains { $0.contains(CGPoint(x: localRect.minX - 2, y: midY)) }
            let rightOpen = !occluders.contains { $0.contains(CGPoint(x: localRect.maxX + 2, y: midY)) }

            state.buildings.append(WeatherBuilding(
                windowID: windowID,
                rect: localRect,
                visibleRoofSpans: spans,
                leftEdgeVisible: leftOpen && localRect.minX > 6,
                rightEdgeVisible: rightOpen && localRect.maxX < displayBounds.width - 6
            ))
            occluders.append(localRect)
            if state.buildings.count >= 12 { break }
        }
        return state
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

/// Builds lush deterministic vertical particle layouts matching the original starting volume.
/// Between periodic 30–60 s gusts that clear settled roof deposits, all particles fall calmly with zero breeze.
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
        var rng = WeatherRNG(seed: 0x2026_1231 ^ UInt64(kind.rawValue.hashValue & 0xFFFF))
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
            // Restores original lush snowfall volume (~185 flakes across 1440x900 at default 78% intensity).
            let farCount = max(20, Int((102.0 * scaled).rounded()))
            let puffCount = max(16, Int((76.0 * scaled).rounded()))
            let crystalCount = max(10, Int((40.0 * scaled).rounded()))
            let nearCount = nearCameraDepth ? max(6, Int((22.0 * scaled).rounded())) : 0
            result.reserveCapacity(farCount + puffCount + crystalCount + nearCount)

            for _ in 0..<farCount {
                let d = rng.range(3.5, 6.0)
                let speed = rng.range(28, 42)
                result.append(WeatherParticleSpec(
                    x: rng.range(4, w - 4), width: d, height: d,
                    duration: (h + 40) / speed, phase: rng.unit(),
                    opacity: rng.range(0.50, 0.78), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 0, spriteIndex: 0
                ))
            }
            for _ in 0..<puffCount {
                let d = rng.range(7.0, 11.5)
                let speed = rng.range(48, 70)
                result.append(WeatherParticleSpec(
                    x: rng.range(6, w - 6), width: d, height: d,
                    duration: (h + 50) / speed, phase: rng.unit(),
                    opacity: rng.range(0.75, 0.96), spinRadians: 0,
                    flipsHorizontally: false, depthTier: 1, spriteIndex: 1
                ))
            }
            for _ in 0..<crystalCount {
                let d = rng.range(11.0, 16.5)
                let speed = rng.range(52, 78)
                result.append(WeatherParticleSpec(
                    x: rng.range(8, w - 8), width: d, height: d,
                    duration: (h + 60) / speed, phase: rng.unit(),
                    opacity: rng.range(0.72, 0.94), spinRadians: rng.unit() > 0.5 ? .pi * 2 : -.pi * 2,
                    flipsHorizontally: false, depthTier: 1, spriteIndex: 2
                ))
            }
            for _ in 0..<nearCount {
                let d = rng.range(22.0, 34.0)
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

    /// Generates smooth organic snow mound Bezier paths (separate soft pillows tapering cleanly to 0 at edges).
    static func snowMoundPath(span: ClosedRange<CGFloat>, topY: CGFloat, growth: CGFloat, seed: UInt64) -> CGPath {
        let width = span.upperBound - span.lowerBound
        let path = CGMutablePath()
        guard width >= 44, growth > 0.04 else { return path }

        var rng = WeatherRNG(seed: seed)
        let moundCount = max(2, min(7, Int(width / 115)))
        let slotW = width / CGFloat(moundCount)

        for i in 0..<moundCount {
            let slotStart = span.lowerBound + CGFloat(i) * slotW
            let inset = slotW * CGFloat(rng.range(0.0, 0.06))
            let left = slotStart + inset
            let right = slotStart + slotW - inset
            guard right - left >= 34 else { continue }
            let peakH = CGFloat(rng.range(5.5, 11.5)) * min(1.0, max(0.0, growth))
            let midX = (left + right) / 2 + CGFloat(rng.range(-0.12, 0.12)) * (right - left)
            let baseY = topY - 0.5

            path.move(to: CGPoint(x: left, y: baseY))
            path.addCurve(
                to: CGPoint(x: midX, y: baseY + peakH),
                control1: CGPoint(x: left + (midX - left) * 0.35, y: baseY + peakH * 0.15),
                control2: CGPoint(x: midX - (midX - left) * 0.38, y: baseY + peakH * 1.06)
            )
            path.addCurve(
                to: CGPoint(x: right, y: baseY),
                control1: CGPoint(x: midX + (right - midX) * 0.38, y: baseY + peakH * 1.06),
                control2: CGPoint(x: right - (right - midX) * 0.35, y: baseY + peakH * 0.15)
            )
            path.closeSubpath()
        }
        return path
    }
}

private final class DynamicWeatherWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class DynamicWeatherHostView: NSView {
    private let particleContainer = CALayer()
    private let cutoutMaskLayer = CALayer()
    private let roofContainer = CALayer()

    private struct BuildingRoofGroup {
        var building: WeatherBuilding
        let rootLayer: CALayer
        var snowGrowth: CGFloat = 0.28
        var leafCount = 0
        var puddleLayers: [CALayer] = []
        var leafLayers: [CALayer] = []
        var snowShape: CAShapeLayer?
        var snowGradient: CAGradientLayer?
        var rivuletLayers: [CALayer] = []
    }

    private var roofGroups: [Int: BuildingRoofGroup] = [:]
    private var currentKind: DynamicWeatherKind?
    private var currentShowRoofs = false
    private var paused = false
    private var gustRNG = WeatherRNG(seed: 0xC0FF_EE42_77AA_1203)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        let root = CALayer()
        root.backgroundColor = NSColor.clear.cgColor
        root.masksToBounds = true
        layer = root

        particleContainer.frame = bounds
        particleContainer.backgroundColor = NSColor.clear.cgColor
        root.addSublayer(particleContainer)

        // Roof deposits & side rivulets sit outside the particle interior cutout so they never clip.
        roofContainer.frame = bounds
        roofContainer.backgroundColor = NSColor.clear.cgColor
        root.addSublayer(roofContainer)

        cutoutMaskLayer.frame = bounds
        cutoutMaskLayer.contentsGravity = .resize
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        particleContainer.frame = bounds
        roofContainer.frame = bounds
        cutoutMaskLayer.frame = bounds
        CATransaction.commit()
    }

    func setPaused(_ shouldPause: Bool) {
        guard paused != shouldPause else { return }
        paused = shouldPause
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if shouldPause {
            let pausedTime = particleContainer.convertTime(CACurrentMediaTime(), from: nil)
            particleContainer.speed = 0
            particleContainer.timeOffset = pausedTime
            particleContainer.opacity = 0
            roofContainer.opacity = 0
        } else {
            let pausedTime = particleContainer.timeOffset
            particleContainer.speed = 1
            particleContainer.timeOffset = 0
            particleContainer.beginTime = 0
            particleContainer.beginTime = particleContainer.convertTime(CACurrentMediaTime(), from: nil) - pausedTime
            particleContainer.opacity = 1
            roofContainer.opacity = 1
        }
        CATransaction.commit()
    }

    func configure(kind: DynamicWeatherKind?, intensity: Double, densityScale: Double,
                   nearCameraDepth: Bool, showBuildingEffects: Bool) {
        let kindChanged = (currentKind != kind)
        currentKind = kind
        currentShowRoofs = showBuildingEffects

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        particleContainer.sublayers?.forEach { $0.removeFromSuperlayer() }
        particleContainer.speed = 1
        particleContainer.timeOffset = 0
        particleContainer.beginTime = 0
        paused = false

        if kindChanged || !showBuildingEffects || kind == nil {
            clearAllRoofs()
        }

        guard let kind else {
            particleContainer.mask = nil
            CATransaction.commit()
            return
        }

        let specs = DynamicWeatherLayoutBuilder.particles(
            kind: kind,
            size: bounds.size,
            intensity: intensity,
            densityScale: densityScale,
            nearCameraDepth: nearCameraDepth
        )
        let h = bounds.height
        let now = CACurrentMediaTime()

        for spec in specs {
            let sprite: CGImage = switch kind {
            case .rainy:
                spec.spriteIndex == 0 ? DynamicWeatherSprites.rainFar
                    : (spec.spriteIndex == 1 ? DynamicWeatherSprites.rainMid : DynamicWeatherSprites.rainNear)
            case .snowy:
                switch spec.spriteIndex {
                case 0: DynamicWeatherSprites.snowFar
                case 1: DynamicWeatherSprites.snowMidPuff
                case 2: DynamicWeatherSprites.snowCrystal
                default: DynamicWeatherSprites.snowNearBokeh
                }
            case .autumn:
                DynamicWeatherSprites.autumnLeaves[spec.spriteIndex % DynamicWeatherSprites.autumnLeaves.count].image
            }

            let startY = h + spec.height * 0.65
            let endY = -spec.height * 0.75
            let currentY = startY + (endY - startY) * spec.phase
            let pLayer = CALayer()
            pLayer.contents = sprite
            pLayer.contentsGravity = .resize
            pLayer.bounds = CGRect(x: 0, y: 0, width: spec.width, height: spec.height)
            pLayer.position = CGPoint(x: spec.x, y: currentY)
            pLayer.opacity = Float(spec.opacity)

            let fall = CABasicAnimation(keyPath: "position.y")
            fall.fromValue = startY
            fall.toValue = endY
            fall.duration = spec.duration
            fall.timeOffset = spec.phase * spec.duration
            fall.beginTime = now
            fall.repeatCount = .infinity
            fall.timingFunction = CAMediaTimingFunction(name: .linear)
            fall.isRemovedOnCompletion = false
            pLayer.add(fall, forKey: "fall")

            let alpha = CAKeyframeAnimation(keyPath: "opacity")
            alpha.values = [0.0, Float(spec.opacity), Float(spec.opacity), 0.0]
            alpha.keyTimes = [0.0, 0.04, 0.91, 1.0]
            alpha.duration = spec.duration
            alpha.timeOffset = spec.phase * spec.duration
            alpha.beginTime = now
            alpha.repeatCount = .infinity
            alpha.isRemovedOnCompletion = false
            pLayer.add(alpha, forKey: "fade")

            if abs(spec.spinRadians) > 0.01 {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.fromValue = 0.0
                spin.toValue = spec.spinRadians
                spin.duration = kind == .snowy ? max(6.0, spec.duration * 0.85) : max(4.5, spec.duration * 0.65)
                spin.timeOffset = spec.phase * spin.duration
                spin.beginTime = now
                spin.repeatCount = .infinity
                spin.isRemovedOnCompletion = false
                pLayer.add(spin, forKey: "spin")
            }

            if spec.flipsHorizontally {
                let tumble = CABasicAnimation(keyPath: "transform.scale.x")
                tumble.fromValue = 1.0
                tumble.toValue = 0.28
                tumble.duration = 2.6 + (spec.phase * 1.4)
                tumble.autoreverses = true
                tumble.timeOffset = spec.phase * tumble.duration
                tumble.beginTime = now
                tumble.repeatCount = .infinity
                tumble.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                tumble.isRemovedOnCompletion = false
                pLayer.add(tumble, forKey: "tumble")
            }

            particleContainer.addSublayer(pLayer)
        }

        CATransaction.commit()
    }

    /// Updates building cutouts (so ZERO particles fall through open windows) and positions roof deposits.
    func updateBuildings(_ buildings: [WeatherBuilding], clipParticles: Bool) {
        currentShowRoofs = clipParticles
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        // Build a union alpha mask (never evenOdd) so overlapping open windows NEVER XOR particles back inside!
        if clipParticles && !buildings.isEmpty,
           let maskImage = Self.makeBuildingMask(size: bounds.size, buildings: buildings) {
            cutoutMaskLayer.frame = bounds
            cutoutMaskLayer.contents = maskImage
            particleContainer.mask = cutoutMaskLayer
        } else {
            particleContainer.mask = nil
        }

        guard clipParticles, let kind = currentKind else {
            clearAllRoofs()
            CATransaction.commit()
            return
        }

        let liveIDs = Set(buildings.map(\.windowID))
        for id in Array(roofGroups.keys) where !liveIDs.contains(id) {
            roofGroups[id]?.rootLayer.removeFromSuperlayer()
            roofGroups.removeValue(forKey: id)
        }

        for building in buildings {
            if let existing = roofGroups[building.windowID] {
                let moved = abs(existing.building.rect.minX - building.rect.minX) > 3
                    || abs(existing.building.rect.maxY - building.rect.maxY) > 3
                    || abs(existing.building.rect.width - building.rect.width) > 4
                let spansChanged = existing.building.visibleRoofSpans != building.visibleRoofSpans
                let edgesChanged = existing.building.leftEdgeVisible != building.leftEdgeVisible
                    || existing.building.rightEdgeVisible != building.rightEdgeVisible
                if moved || spansChanged || edgesChanged {
                    existing.rootLayer.removeFromSuperlayer()
                    roofGroups.removeValue(forKey: building.windowID)
                    roofGroups[building.windowID] = makeRoofGroup(for: building, kind: kind, initialFill: !moved)
                } else {
                    roofGroups[building.windowID]?.building = building
                }
            } else {
                roofGroups[building.windowID] = makeRoofGroup(for: building, kind: kind, initialFill: true)
            }
        }

        CATransaction.commit()
    }

    /// Light 1.5 s accumulation tick: gently adds leaves, grows snow mounds, or pops subtle water splashes.
    func stepAccumulation() {
        guard currentShowRoofs, !paused, let kind = currentKind else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for id in Array(roofGroups.keys) {
            guard var group = roofGroups[id] else { continue }
            switch kind {
            case .rainy:
                // Slowly darken puddles slightly up to cap & fire 1 delicate micro-splash per tick.
                for puddle in group.puddleLayers {
                    puddle.opacity = min(0.82, puddle.opacity + 0.06)
                }
                if let span = group.building.visibleRoofSpans.randomElement() {
                    spawnMicroSplash(in: group.rootLayer, span: span, topY: group.building.topY)
                }
            case .snowy:
                if group.snowGrowth < 1.0 {
                    group.snowGrowth = min(1.0, group.snowGrowth + 0.09)
                    updateSnowPath(for: &group)
                }
            case .autumn:
                let totalSpan = group.building.visibleRoofSpans.reduce(CGFloat(0)) { $0 + ($1.upperBound - $1.lowerBound) }
                let cap = max(3, min(16, Int(totalSpan / 46)))
                if group.leafCount < cap, let span = group.building.visibleRoofSpans.randomElement() {
                    let leaf = addSettledLeaf(to: group.rootLayer, span: span, topY: group.building.topY, index: group.leafCount)
                    group.leafLayers.append(leaf)
                    group.leafCount += 1
                }
            }
            roofGroups[id] = group
        }

        CATransaction.commit()
    }

    /// Periodic 30–60 s gentle wind gust that realistically sweeps/resets settled snow, leaves, and water!
    func triggerWindGust(direction: CGFloat? = nil) {
        guard currentShowRoofs, !paused, let kind = currentKind else { return }
        let dir: CGFloat = direction ?? (gustRNG.unit() > 0.5 ? 1 : -1)
        let now = CACurrentMediaTime()

        CATransaction.begin()
        CATransaction.setDisableActions(true)

        for id in Array(roofGroups.keys) {
            guard var group = roofGroups[id] else { continue }
            switch kind {
            case .autumn:
                let leavesToBlow = group.leafLayers
                group.leafLayers.removeAll()
                group.leafCount = 0
                for (i, leaf) in leavesToBlow.enumerated() {
                    let delay = Double(i % 5) * 0.08
                    let dx = dir * CGFloat(gustRNG.range(160, 320))
                    let lift = CGFloat(gustRNG.range(16, 44))
                    let posAnim = CAKeyframeAnimation(keyPath: "position")
                    let p0 = leaf.position
                    posAnim.values = [
                        p0,
                        CGPoint(x: p0.x + dx * 0.35, y: p0.y + lift),
                        CGPoint(x: p0.x + dx, y: p0.y - CGFloat(gustRNG.range(24, 90)))
                    ]
                    posAnim.keyTimes = [0, 0.38, 1]
                    let spinAnim = CABasicAnimation(keyPath: "transform.rotation.z")
                    spinAnim.byValue = dir * CGFloat(gustRNG.range(2.6, 5.8))
                    let fadeAnim = CABasicAnimation(keyPath: "opacity")
                    fadeAnim.fromValue = leaf.opacity
                    fadeAnim.toValue = 0.0
                    let animGroup = CAAnimationGroup()
                    animGroup.animations = [posAnim, spinAnim, fadeAnim]
                    animGroup.duration = 2.0 + gustRNG.range(0.0, 0.6)
                    animGroup.beginTime = now + delay
                    animGroup.fillMode = .forwards
                    animGroup.isRemovedOnCompletion = false
                    leaf.add(animGroup, forKey: "gust")
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.9) { leaf.removeFromSuperlayer() }
                }

            case .snowy:
                // Spawn gentle horizontal puff wisps blowing off the roof while shrinking snow mounds cleanly.
                for span in group.building.visibleRoofSpans {
                    let puffCount = max(3, min(8, Int((span.upperBound - span.lowerBound) / 85)))
                    for _ in 0..<puffCount {
                        let puff = CALayer()
                        puff.contents = DynamicWeatherSprites.snowMidPuff
                        let d = CGFloat(gustRNG.range(6, 12))
                        puff.bounds = CGRect(x: 0, y: 0, width: d, height: d)
                        let x0 = CGFloat(gustRNG.range(Double(span.lowerBound + 12), Double(span.upperBound - 12)))
                        let y0 = group.building.topY + CGFloat(gustRNG.range(2, 9))
                        puff.position = CGPoint(x: x0, y: y0)
                        puff.opacity = 0.72
                        group.rootLayer.addSublayer(puff)

                        let move = CABasicAnimation(keyPath: "position")
                        move.fromValue = CGPoint(x: x0, y: y0)
                        move.toValue = CGPoint(x: x0 + dir * CGFloat(gustRNG.range(95, 220)),
                                               y: y0 + CGFloat(gustRNG.range(-36, 16)))
                        let fade = CABasicAnimation(keyPath: "opacity")
                        fade.fromValue = 0.72
                        fade.toValue = 0.0
                        let ag = CAAnimationGroup()
                        ag.animations = [move, fade]
                        ag.duration = 1.65
                        ag.beginTime = now + gustRNG.range(0, 0.35)
                        ag.fillMode = .forwards
                        ag.isRemovedOnCompletion = false
                        puff.add(ag, forKey: "snowGust")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { puff.removeFromSuperlayer() }
                    }
                }
                group.snowGrowth = 0.10
                updateSnowPath(for: &group)

            case .rainy:
                // Puddles slide downwind slightly and thin out while extra beads race down the downwind edge.
                for puddle in group.puddleLayers {
                    let slide = CABasicAnimation(keyPath: "position.x")
                    slide.byValue = dir * CGFloat(gustRNG.range(22, 48))
                    slide.duration = 1.4
                    slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    puddle.add(slide, forKey: "gustSlide")
                    puddle.opacity = 0.24
                }
                let sideX = dir > 0 ? (group.building.rect.maxX + 1.5) : (group.building.rect.minX - 1.5)
                let sideVisible = dir > 0 ? group.building.rightEdgeVisible : group.building.leftEdgeVisible
                if sideVisible {
                    spawnQuickEdgeRunoff(in: group.rootLayer, x: sideX, topY: group.building.topY,
                                         bottomY: group.building.rect.minY)
                }
            }
            roofGroups[id] = group
        }

        CATransaction.commit()
    }

    private func clearAllRoofs() {
        roofContainer.sublayers?.forEach { $0.removeFromSuperlayer() }
        roofGroups.removeAll()
    }

    private func makeRoofGroup(for building: WeatherBuilding, kind: DynamicWeatherKind, initialFill: Bool) -> BuildingRoofGroup {
        let root = CALayer()
        root.frame = bounds
        roofContainer.addSublayer(root)

        var group = BuildingRoofGroup(building: building, rootLayer: root)
        var rng = WeatherRNG(seed: UInt64(abs(building.windowID)) &* 0x9E37_79B9)

        switch kind {
        case .rainy:
            // Organic glassy meniscus puddles (NO continuous solid blue/white line across window!).
            for span in building.visibleRoofSpans {
                let w = span.upperBound - span.lowerBound
                let count = max(1, min(4, Int(w / 170)))
                let slotW = w / CGFloat(count)
                for i in 0..<count {
                    let pw = min(slotW * 0.68, CGFloat(rng.range(48, 92)))
                    let ph = CGFloat(rng.range(4.5, 7.5))
                    let px = span.lowerBound + CGFloat(i) * slotW + slotW * CGFloat(rng.range(0.32, 0.68))
                    let puddle = CALayer()
                    puddle.contents = DynamicWeatherSprites.waterPuddle
                    puddle.contentsGravity = .resize
                    puddle.bounds = CGRect(x: 0, y: 0, width: pw, height: ph)
                    puddle.position = CGPoint(x: px, y: building.topY + ph * 0.30)
                    puddle.opacity = initialFill ? 0.52 : 0.25
                    root.addSublayer(puddle)
                    group.puddleLayers.append(puddle)
                }
            }
            // Water droplets sliding down LEFT and RIGHT window edges like rain off a building!
            if building.leftEdgeVisible {
                group.rivuletLayers.append(contentsOf: makeEdgeRivulets(
                    in: root, x: building.rect.minX - 1.5, topY: building.topY,
                    bottomY: building.rect.minY, seed: UInt64(abs(building.windowID)) &+ 11
                ))
            }
            if building.rightEdgeVisible {
                group.rivuletLayers.append(contentsOf: makeEdgeRivulets(
                    in: root, x: building.rect.maxX + 1.5, topY: building.topY,
                    bottomY: building.rect.minY, seed: UInt64(abs(building.windowID)) &+ 29
                ))
            }

        case .snowy:
            let shape = CAShapeLayer()
            let grad = CAGradientLayer()
            grad.frame = bounds
            grad.colors = [
                NSColor(red: 0.98, green: 0.99, blue: 1.0, alpha: 0.95).cgColor,
                NSColor(red: 0.86, green: 0.92, blue: 0.98, alpha: 0.88).cgColor
            ]
            grad.startPoint = CGPoint(x: 0.5, y: 1.0)
            grad.endPoint = CGPoint(x: 0.5, y: 0.0)
            grad.shadowColor = NSColor.black.cgColor
            grad.shadowOpacity = 0.28
            grad.shadowRadius = 2.5
            grad.shadowOffset = CGSize(width: 0, height: -1.5)
            grad.mask = shape
            root.addSublayer(grad)
            group.snowShape = shape
            group.snowGradient = grad
            group.snowGrowth = initialFill ? 0.36 : 0.14
            updateSnowPath(for: &group)

        case .autumn:
            let initialCount = initialFill ? min(6, max(2, Int(building.rect.width / 120))) : 1
            for i in 0..<initialCount {
                guard let span = building.visibleRoofSpans.randomElement() else { continue }
                let leaf = addSettledLeaf(to: root, span: span, topY: building.topY, index: i)
                group.leafLayers.append(leaf)
                group.leafCount += 1
            }
        }
        return group
    }

    private func updateSnowPath(for group: inout BuildingRoofGroup) {
        guard let shape = group.snowShape else { return }
        let combined = CGMutablePath()
        for (idx, span) in group.building.visibleRoofSpans.enumerated() {
            let seed = UInt64(abs(group.building.windowID)) &* 131 &+ UInt64(idx)
            combined.addPath(DynamicWeatherLayoutBuilder.snowMoundPath(
                span: span, topY: group.building.topY, growth: group.snowGrowth, seed: seed
            ))
        }
        shape.path = combined
    }

    private func makeEdgeRivulets(in root: CALayer, x: CGFloat, topY: CGFloat, bottomY: CGFloat, seed: UInt64) -> [CALayer] {
        let edgeHeight = max(40, topY - bottomY)
        let count = max(2, min(4, Int(edgeHeight / 140)))
        var rng = WeatherRNG(seed: seed)
        var layers: [CALayer] = []
        let now = CACurrentMediaTime()

        for _ in 0..<count {
            let bead = CALayer()
            bead.contents = DynamicWeatherSprites.waterBead
            bead.contentsGravity = .resize
            let bw = CGFloat(rng.range(4.2, 6.0))
            let bh = CGFloat(rng.range(13.0, 21.0))
            bead.bounds = CGRect(x: 0, y: 0, width: bw, height: bh)
            let startY = topY - 12
            let endY = bottomY + 12
            let duration = Double(edgeHeight) / rng.range(46, 92)
            let phase = rng.unit()
            bead.position = CGPoint(x: x, y: startY + (endY - startY) * CGFloat(phase))
            bead.opacity = 0.78

            let slide = CABasicAnimation(keyPath: "position.y")
            slide.fromValue = startY
            slide.toValue = endY
            slide.duration = duration
            slide.timeOffset = phase * duration
            slide.beginTime = now
            slide.repeatCount = .infinity
            slide.timingFunction = CAMediaTimingFunction(name: .easeIn)
            slide.isRemovedOnCompletion = false
            bead.add(slide, forKey: "slide")

            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.0, 0.80, 0.70, 0.0]
            fade.keyTimes = [0.0, 0.08, 0.82, 1.0]
            fade.duration = duration
            fade.timeOffset = phase * duration
            fade.beginTime = now
            fade.repeatCount = .infinity
            fade.isRemovedOnCompletion = false
            bead.add(fade, forKey: "fade")

            root.addSublayer(bead)
            layers.append(bead)
        }
        return layers
    }

    private func spawnQuickEdgeRunoff(in root: CALayer, x: CGFloat, topY: CGFloat, bottomY: CGFloat) {
        let now = CACurrentMediaTime()
        for i in 0..<2 {
            let bead = CALayer()
            bead.contents = DynamicWeatherSprites.waterBead
            bead.contentsGravity = .resize
            bead.bounds = CGRect(x: 0, y: 0, width: 5.5, height: 19)
            bead.position = CGPoint(x: x, y: topY - 12)
            root.addSublayer(bead)

            let slide = CABasicAnimation(keyPath: "position.y")
            slide.fromValue = topY - 12
            slide.toValue = bottomY + 14
            let fade = CAKeyframeAnimation(keyPath: "opacity")
            fade.values = [0.85, 0.75, 0.0]
            fade.keyTimes = [0, 0.75, 1]
            let g = CAAnimationGroup()
            g.animations = [slide, fade]
            g.duration = 1.2 + Double(i) * 0.35
            g.beginTime = now + Double(i) * 0.14
            g.fillMode = .forwards
            g.isRemovedOnCompletion = false
            bead.add(g, forKey: "runoff")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { bead.removeFromSuperlayer() }
        }
    }

    private func spawnMicroSplash(in root: CALayer, span: ClosedRange<CGFloat>, topY: CGFloat) {
        let x = CGFloat(gustRNG.range(Double(span.lowerBound + 14), Double(span.upperBound - 14)))
        let now = CACurrentMediaTime()
        for side in [-1.0, 1.0] {
            let drop = CALayer()
            drop.contents = DynamicWeatherSprites.waterSplash
            drop.bounds = CGRect(x: 0, y: 0, width: 3.2, height: 3.2)
            drop.position = CGPoint(x: x, y: topY + 1)
            root.addSublayer(drop)

            let arc = CAKeyframeAnimation(keyPath: "position")
            arc.values = [
                CGPoint(x: x, y: topY + 1),
                CGPoint(x: x + CGFloat(side * 4.5), y: topY + CGFloat(gustRNG.range(5.5, 9.5))),
                CGPoint(x: x + CGFloat(side * 8.5), y: topY + 1)
            ]
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.78
            fade.toValue = 0.0
            let g = CAAnimationGroup()
            g.animations = [arc, fade]
            g.duration = 0.28
            g.beginTime = now
            g.fillMode = .forwards
            g.isRemovedOnCompletion = false
            drop.add(g, forKey: "splash")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { drop.removeFromSuperlayer() }
        }
    }

    /// Renders a lightweight alpha mask where every window rect is cleared cleanly (union, never XOR).
    private static func makeBuildingMask(size: CGSize, buildings: [WeatherBuilding]) -> CGImage? {
        let w = max(1, Int(size.width.rounded()))
        let h = max(1, Int(size.height.rounded()))
        guard let ctx = CGContext(
            data: nil, width: w, height: h,
            bitsPerComponent: 8, bytesPerRow: w * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setBlendMode(.clear)
        for b in buildings {
            ctx.addPath(CGPath(roundedRect: b.rect, cornerWidth: 10, cornerHeight: 10, transform: nil))
            ctx.fillPath()
        }
        return ctx.makeImage()
    }

    private func addSettledLeaf(to root: CALayer, span: ClosedRange<CGFloat>, topY: CGFloat, index: Int) -> CALayer {
        let sprite = DynamicWeatherSprites.autumnLeaves[index % DynamicWeatherSprites.autumnLeaves.count]
        let leaf = CALayer()
        leaf.contents = sprite.image
        leaf.contentsGravity = .resizeAspect
        let size = sprite.displaySize * CGFloat(gustRNG.range(0.78, 1.04))
        leaf.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        let x = CGFloat(gustRNG.range(Double(span.lowerBound + 12), Double(span.upperBound - 12)))
        leaf.position = CGPoint(x: x, y: topY + size * 0.16)
        leaf.setAffineTransform(CGAffineTransform(rotationAngle: CGFloat(gustRNG.range(-0.45, 0.45))))
        leaf.opacity = 0.94
        leaf.shadowColor = NSColor.black.cgColor
        leaf.shadowOpacity = 0.34
        leaf.shadowRadius = 2.0
        leaf.shadowOffset = CGSize(width: 0, height: -1.5)
        root.addSublayer(leaf)
        return leaf
    }
}

/// GPU-composited Dynamic Weather controller. Runs zero per-frame timers: WindowServer renders all
/// looping CALayer animations on the Metal GPU while lightweight 2 Hz / 1.5 s / 30–60 s timers manage
/// window buildings, deposits, and gentle reset gusts.
@MainActor
final class DynamicWeatherOverlayController {
    private let store: DynamicWeatherStore
    private let activeScreenProvider: () -> NSScreen?

    private struct SurfaceKey: Equatable {
        let kind: DynamicWeatherKind
        let intensityBucket: Int
        let densityBucket: Int
        let nearCameraDepth: Bool
        let showBuildingEffects: Bool
        let width: Int
        let height: Int
    }

    private struct ScreenSurface {
        let screenID: CGDirectDisplayID
        let displayBounds: CGRect
        let window: DynamicWeatherWindow
        let host: DynamicWeatherHostView
        var appliedKey: SurfaceKey?
        var lastState = WeatherWindowState()
    }

    private var surfaces: [CGDirectDisplayID: ScreenSurface] = [:]
    private var configCancellable: AnyCancellable?
    private var kindCancellable: AnyCancellable?
    private var windowWatcher: Timer?
    private var accumulationTimer: Timer?
    private var gustTimer: Timer?
    private var lastPowerCheck: TimeInterval = 0
    private var onBattery = false
    private var started = false

    init(store: DynamicWeatherStore, activeScreenProvider: @escaping () -> NSScreen?) {
        self.store = store
        self.activeScreenProvider = activeScreenProvider
    }

    func start() {
        guard !started else { return }
        started = true
        configCancellable = store.$configuration
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconcile() }
        kindCancellable = store.$activeKind
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reconcile() }

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(reconcile),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(reconcile),
                       name: NSWorkspace.didWakeNotification, object: nil)
        ws.addObserver(self, selector: #selector(reconcile),
                       name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        ws.addObserver(self, selector: #selector(activeAppChanged),
                       name: NSWorkspace.didActivateApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(activeAppChanged),
                       name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        reconcile()
    }

    func stop() {
        started = false
        stopTimers()
        configCancellable = nil
        kindCancellable = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        for surface in surfaces.values {
            surface.host.configure(kind: nil, intensity: 0, densityScale: 0,
                                   nearCameraDepth: false, showBuildingEffects: false)
            surface.window.orderOut(nil)
        }
        surfaces.removeAll()
    }

    @objc private func activeAppChanged() {
        updateWindowBuildings()
    }

    @objc func reconcile() {
        let config = store.configuration
        let batteryNow = Self.isRunningOnBattery()
        onBattery = batteryNow

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && config.enabled {
            store.runtimePauseReason = "Paused (Reduce Motion)"
        } else if config.enabled && config.pauseOnBattery && batteryNow {
            store.runtimePauseReason = "Paused on battery"
        } else if store.runtimePauseReason == "Paused on battery" || store.runtimePauseReason == "Paused (Reduce Motion)" {
            store.runtimePauseReason = nil
        }

        guard let kind = store.activeKind, store.runtimePauseReason == nil else {
            stopTimers()
            for surface in surfaces.values {
                surface.host.configure(kind: nil, intensity: 0, densityScale: 0,
                                       nearCameraDepth: false, showBuildingEffects: false)
                surface.window.orderOut(nil)
            }
            surfaces.removeAll()
            return
        }

        let targetScreens = resolvedScreens(for: config.displays)
        let targetIDs = Set(targetScreens.compactMap(\.displayID))

        for id in Array(surfaces.keys) where !targetIDs.contains(id) {
            surfaces[id]?.host.configure(kind: nil, intensity: 0, densityScale: 0,
                                         nearCameraDepth: false, showBuildingEffects: false)
            surfaces[id]?.window.orderOut(nil)
            surfaces.removeValue(forKey: id)
        }

        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let densityScale = config.performance.densityScale(onBattery: onBattery, lowPowerMode: lowPower)
        let showBuildingEffects = (config.layer == .behindActiveWindow)

        for screen in targetScreens {
            guard let id = screen.displayID else { continue }
            let quartzBounds = CGDisplayBounds(id)
            var surface: ScreenSurface
            if let existing = surfaces[id] {
                surface = existing
                if surface.window.frame != screen.frame {
                    surface.window.setFrame(screen.frame, display: false)
                }
            } else {
                let window = DynamicWeatherWindow(
                    contentRect: screen.frame,
                    styleMask: [.borderless],
                    backing: .buffered,
                    defer: false
                )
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
                surface = ScreenSurface(screenID: id, displayBounds: quartzBounds, window: window, host: host)
            }

            applyWindowOptions(surface.window, config: config)
            let key = SurfaceKey(
                kind: kind,
                intensityBucket: Int((config.intensity * 20).rounded()),
                densityBucket: Int((densityScale * 20).rounded()),
                nearCameraDepth: config.nearCameraDepth,
                showBuildingEffects: showBuildingEffects,
                width: Int(screen.frame.width.rounded()),
                height: Int(screen.frame.height.rounded())
            )
            if surface.appliedKey != key {
                surface.host.layout()
                surface.host.configure(kind: kind, intensity: config.intensity,
                                       densityScale: densityScale, nearCameraDepth: config.nearCameraDepth,
                                       showBuildingEffects: showBuildingEffects)
                surface.appliedKey = key
                surface.lastState = WeatherWindowState() // force fresh roof rebuild
            }
            surface.window.orderFrontRegardless()
            surfaces[id] = surface
        }

        ensureTimers(buildingMode: showBuildingEffects, needsFullscreen: config.hideInFullscreen)
        updateWindowBuildings()
    }

    private func ensureTimers(buildingMode: Bool, needsFullscreen: Bool) {
        if buildingMode || needsFullscreen {
            if windowWatcher == nil {
                let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
                    Task { @MainActor in self?.watcherTick() }
                }
                timer.tolerance = 0.15
                RunLoop.main.add(timer, forMode: .common)
                windowWatcher = timer
            }
        } else {
            windowWatcher?.invalidate()
            windowWatcher = nil
        }

        if buildingMode {
            if accumulationTimer == nil {
                let acc = Timer(timeInterval: 1.5, repeats: true) { [weak self] _ in
                    Task { @MainActor in
                        guard let self else { return }
                        for surface in self.surfaces.values { surface.host.stepAccumulation() }
                    }
                }
                acc.tolerance = 0.3
                RunLoop.main.add(acc, forMode: .common)
                accumulationTimer = acc
            }
            if gustTimer == nil {
                scheduleNextGust()
            }
        } else {
            accumulationTimer?.invalidate()
            accumulationTimer = nil
            gustTimer?.invalidate()
            gustTimer = nil
        }
    }

    private func scheduleNextGust() {
        gustTimer?.invalidate()
        let delay = TimeInterval.random(in: 30.0...60.0)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                let direction: CGFloat = Bool.random() ? 1 : -1
                for surface in self.surfaces.values {
                    surface.host.triggerWindGust(direction: direction)
                }
                self.scheduleNextGust()
            }
        }
        timer.tolerance = 2.0
        RunLoop.main.add(timer, forMode: .common)
        gustTimer = timer
    }

    private func stopTimers() {
        windowWatcher?.invalidate()
        windowWatcher = nil
        accumulationTimer?.invalidate()
        accumulationTimer = nil
        gustTimer?.invalidate()
        gustTimer = nil
    }

    private func watcherTick() {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastPowerCheck >= 15.0 {
            lastPowerCheck = now
            let batteryNow = Self.isRunningOnBattery()
            if batteryNow != onBattery {
                onBattery = batteryNow
                reconcile()
                return
            }
        }
        updateWindowBuildings()
    }

    private func updateWindowBuildings() {
        let config = store.configuration
        let buildingMode = (config.layer == .behindActiveWindow)
        let needsScan = buildingMode || config.hideInFullscreen
        let finderPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier

        for id in Array(surfaces.keys) {
            guard var surface = surfaces[id] else { continue }
            guard needsScan else {
                if !surface.lastState.buildings.isEmpty || surface.lastState.hasFullscreenApp {
                    surface.host.updateBuildings([], clipParticles: false)
                    surface.host.setPaused(false)
                    surface.lastState = WeatherWindowState()
                    surfaces[id] = surface
                }
                continue
            }

            let next = WeatherWindowInspector.inspect(displayBounds: surface.displayBounds, finderPID: finderPID)
            if next != surface.lastState {
                surface.host.updateBuildings(next.buildings, clipParticles: buildingMode)
                surface.host.setPaused(config.hideInFullscreen && next.hasFullscreenApp)
                surface.lastState = next
                surfaces[id] = surface
            }
        }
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
