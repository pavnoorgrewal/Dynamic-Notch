import AppKit
import CoreGraphics
import Foundation

struct WeatherWindowShelf: Equatable, Hashable {
    let id: Int64
    let windowID: Int
    let minX: CGFloat
    let maxX: CGFloat
    let topY: CGFloat
    let bottomY: CGFloat
    let isFocused: Bool

    var width: CGFloat { max(0, maxX - minX) }
}

struct WeatherWindowSnapshot: Equatable {
    var shelves: [WeatherWindowShelf] = []
    var focusedCutout: CGRect?
    var hasFullscreenApp = false
}

enum WeatherWindowScanner {
    /// Reads only geometry, layer, alpha, window number, and owner PID (never window titles or names),
    /// so macOS never requires Screen Recording or Accessibility permissions.
    static func scan(displayBounds: CGRect, focusedPID: pid_t?, finderPID: pid_t?) -> WeatherWindowSnapshot {
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else {
            return WeatherWindowSnapshot()
        }

        let selfPID = ProcessInfo.processInfo.processIdentifier
        var snapshot = WeatherWindowSnapshot()
        var occluders: [CGRect] = []
        let displayArea = displayBounds.width * displayBounds.height
        guard displayArea > 1 else { return snapshot }

        for entry in list {
            guard let layer = entry[kCGWindowLayer as String] as? Int, layer == 0 else { continue }
            guard let ownerPID = entry[kCGWindowOwnerPID as String] as? pid_t, ownerPID != selfPID else { continue }
            let alpha = entry[kCGWindowAlpha as String] as? Double ?? 1.0
            guard alpha >= 0.85 else { continue }
            guard let windowNumber = entry[kCGWindowNumber as String] as? Int,
                  let boundsDict = entry[kCGWindowBounds as String] as? NSDictionary,
                  let globalRect = CGRect(dictionaryRepresentation: boundsDict) else { continue }

            let intersected = globalRect.intersection(displayBounds)
            guard !intersected.isNull, intersected.width >= 110, intersected.height >= 56 else { continue }

            let localRect = CGRect(
                x: intersected.minX - displayBounds.minX,
                y: intersected.minY - displayBounds.minY,
                width: intersected.width,
                height: intersected.height
            )

            // Detect full-screen apps (excluding Finder desktop windows).
            if ownerPID != finderPID,
               localRect.width >= displayBounds.width - 2,
               localRect.height >= displayBounds.height - 2 {
                snapshot.hasFullscreenApp = true
            }

            let isFocused = (ownerPID == focusedPID && snapshot.focusedCutout == nil && ownerPID != finderPID)
            if isFocused {
                snapshot.focusedCutout = localRect
            }

            // Compute visible horizontal spans of the top edge (not hidden behind higher windows).
            let rawTopY = globalRect.minY - displayBounds.minY
            if rawTopY >= 18 && rawTopY <= displayBounds.height - 16 {
                let spans = visibleSpans(
                    minX: localRect.minX + 6,
                    maxX: localRect.maxX - 6,
                    testY: rawTopY + 1,
                    occluders: occluders
                )
                for (segIndex, span) in spans.enumerated() where span.upperBound - span.lowerBound >= 42 {
                    let shelfID = (Int64(windowNumber) << 8) | Int64(min(255, segIndex))
                    snapshot.shelves.append(WeatherWindowShelf(
                        id: shelfID,
                        windowID: windowNumber,
                        minX: span.lowerBound,
                        maxX: span.upperBound,
                        topY: rawTopY,
                        bottomY: localRect.maxY,
                        isFocused: isFocused
                    ))
                }
            }

            occluders.append(localRect)
            if snapshot.shelves.count >= 24 { break }
        }

        return snapshot
    }

    private static func visibleSpans(minX: CGFloat, maxX: CGFloat, testY: CGFloat,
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

struct SeededRNG {
    private var state: UInt64

    init(seed: UInt64 = 0x5EED_CAFE_1234_5678) {
        self.state = seed
    }

    mutating func nextUnit() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z = z ^ (z >> 31)
        return Double(z >> 11) / Double(1 << 53)
    }

    mutating func range(_ lower: Double, _ upper: Double) -> Double {
        lower + (upper - lower) * nextUnit()
    }

    mutating func int(_ upperBound: Int) -> Int {
        guard upperBound > 1 else { return 0 }
        return Int(nextUnit() * Double(upperBound)) % upperBound
    }
}

struct DynamicWeatherSimulation {
    struct RainDrop {
        var x: Double
        var y: Double
        var length: Double
        var speed: Double
        var depth: Double
        var opacity: Double
    }

    struct RainSplash {
        var x: Double
        var y: Double
        var age: Double
        var lifetime: Double
        var scale: Double
        var vx1: Double
        var vx2: Double
    }

    struct SnowFlake {
        var x: Double
        var y: Double
        var radius: Double
        var speed: Double
        var depth: Double // 0 = far, 1 = mid, 2 = near bokeh
        var phase: Double
        var swayFreq: Double
        var swayAmp: Double
        var opacity: Double
        var vx: Double = 0
        var isShed = false
    }

    enum LeafKind: Int, CaseIterable {
        case maple, oak, birch
    }

    struct FallingLeaf {
        var x: Double
        var y: Double
        var size: Double
        var speed: Double
        var depth: Double
        var phase: Double
        var swayFreq: Double
        var swayAmp: Double
        var spinAngle: Double
        var spinSpeed: Double
        var tumblePhase: Double
        var tumbleSpeed: Double
        var kind: LeafKind
        var colorIndex: Int
        var vx: Double = 0
        var vyBonus: Double = 0
    }

    struct SettledLeaf {
        var offsetX: Double // relative to shelf.minX
        var size: Double
        var angle: Double
        var kind: LeafKind
        var colorIndex: Int
        var age: Double
    }

    struct ShelfAccumulation {
        var shelf: WeatherWindowShelf
        var snowHeights: [Double] // bucket width = 8 pt
        var wetLevel: Double = 0
        var ripplePhase: Double = 0
        var settledLeaves: [SettledLeaf] = []
    }

    struct SunMote {
        var x: Double
        var y: Double
        var radius: Double
        var speedY: Double
        var phase: Double
        var opacity: Double
    }

    struct WindWisp {
        var x: Double
        var y: Double
        var length: Double
        var speed: Double
        var opacity: Double
        var curve: Double
    }

    static let snowBucketWidth: Double = 8.0
    static let maxSnowHeight: Double = 13.0

    private(set) var rainDrops: [RainDrop] = []
    private(set) var splashes: [RainSplash] = []
    private(set) var snowFlakes: [SnowFlake] = []
    private(set) var fallingLeaves: [FallingLeaf] = []
    private(set) var dustMotes: [SunMote] = []
    private(set) var windWisps: [WindWisp] = []
    private(set) var shelves: [Int64: ShelfAccumulation] = [:]
    private(set) var elapsedTime: Double = 0
    private(set) var fade: Double = 0
    private(set) var currentWindX: Double = 0

    private var rng: SeededRNG
    private var lastSize: CGSize = .zero

    init(seed: UInt64 = 0xD7A4_1C0E_9B31_7721) {
        self.rng = SeededRNG(seed: seed)
    }

    mutating func reset() {
        rainDrops.removeAll()
        splashes.removeAll()
        snowFlakes.removeAll()
        fallingLeaves.removeAll()
        dustMotes.removeAll()
        windWisps.removeAll()
        shelves.removeAll()
        fade = 0
        elapsedTime = 0
        currentWindX = 0
    }

    mutating func step(
        dt rawDt: Double,
        mix: DynamicWeatherMix,
        size: CGSize,
        visibleShelves: [WeatherWindowShelf],
        pointer: CGPoint?,
        pointerVelocity: CGVector,
        settleOnWindows: Bool,
        cursorInteraction: Bool,
        nearCameraDepth: Bool,
        particleScale: Double,
        reduceMotion: Bool
    ) {
        guard size.width > 10, size.height > 10 else { return }
        let dt = min(0.05, max(0.001, rawDt))
        let w = Double(size.width)
        let h = Double(size.height)

        if lastSize != size {
            lastSize = size
        }

        elapsedTime += dt

        let targetFade = mix.isEmpty ? 0.0 : 1.0
        let fadeRate = targetFade > fade ? 2.6 : 2.2
        if fade < targetFade { fade = min(targetFade, fade + dt * fadeRate) }
        else if fade > targetFade { fade = max(targetFade, fade - dt * fadeRate) }

        if mix.isEmpty && fade <= 0.01 {
            rainDrops.removeAll()
            splashes.removeAll()
            snowFlakes.removeAll()
            fallingLeaves.removeAll()
            dustMotes.removeAll()
            windWisps.removeAll()
            shelves.removeAll()
            return
        }

        // Smooth dual-sine wind gusting.
        let baseWind = mix.wind * 260.0
        let gust = sin(elapsedTime * 0.65) * 0.55 + sin(elapsedTime * 1.43 + 1.1) * 0.30
        let targetWind = baseWind * (0.65 + 0.55 * gust)
        currentWindX += (targetWind - currentWindX) * min(1, dt * 3.0)

        reconcileShelves(settleOnWindows ? visibleShelves : [], mix: mix, snowEnabled: mix.snow > 0.01)

        // Reduced motion keeps serene atmospheric tints without rushing particles.
        let motionScale = reduceMotion ? 0.12 : 1.0
        let areaFactor = max(0.5, min(2.0, (w * h) / (1440.0 * 900.0)))
        let budget = max(0.2, min(1.0, particleScale)) * areaFactor * (reduceMotion ? 0.35 : 1.0)

        let activeShelves = settleOnWindows ? Array(shelves.keys) : []

        // ── Rain ──────────────────────────────────────────────────────────────
        let desiredRain = Int((mix.rain * 280.0 * budget).rounded())
        while rainDrops.count < desiredRain {
            rainDrops.append(makeRainDrop(width: w, height: h, initialSpread: true, nearCamera: nearCameraDepth))
        }
        if rainDrops.count > desiredRain {
            rainDrops.removeLast(rainDrops.count - desiredRain)
        }
        let rainAngleX = currentWindX * 0.92 * motionScale
        for i in rainDrops.indices {
            var drop = rainDrops[i]
            let prevY = drop.y
            drop.x += rainAngleX * (0.55 + drop.depth * 0.45) * dt
            drop.y += drop.speed * motionScale * dt

            var hitShelf = false
            if !activeShelves.isEmpty {
                for id in activeShelves {
                    guard let shelf = shelves[id]?.shelf else { continue }
                    if drop.x >= Double(shelf.minX) && drop.x <= Double(shelf.maxX),
                       prevY <= Double(shelf.topY) && drop.y >= Double(shelf.topY) {
                        if let acc = shelves[id] {
                            var updated = acc
                            updated.wetLevel = min(1.0, updated.wetLevel + 0.055)
                            updated.ripplePhase = elapsedTime
                            shelves[id] = updated
                        }
                        if splashes.count < 85 && rng.nextUnit() < 0.55 {
                            splashes.append(makeSplash(x: drop.x, y: Double(shelf.topY), scale: 0.65 + drop.depth * 0.35))
                        }
                        hitShelf = true
                        break
                    }
                }
            }

            if !hitShelf && drop.y >= h {
                if splashes.count < 85 && rng.nextUnit() < 0.25 {
                    splashes.append(makeSplash(x: drop.x, y: h - 1, scale: 0.75))
                }
                hitShelf = true
            }

            if hitShelf || drop.x < -60 || drop.x > w + 60 {
                drop = makeRainDrop(width: w, height: h, initialSpread: false, nearCamera: nearCameraDepth)
            }
            rainDrops[i] = drop
        }

        // Update rain splashes.
        for i in stride(from: splashes.count - 1, through: 0, by: -1) {
            splashes[i].age += dt
            if splashes[i].age >= splashes[i].lifetime {
                splashes.remove(at: i)
            }
        }

        // ── Snow ──────────────────────────────────────────────────────────────
        let desiredSnow = Int((mix.snow * 165.0 * budget).rounded())
        while snowFlakes.filter({ !$0.isShed }).count < desiredSnow {
            snowFlakes.append(makeSnowFlake(width: w, height: h, initialSpread: true, nearCamera: nearCameraDepth))
        }
        var activeCount = 0
        for i in stride(from: snowFlakes.count - 1, through: 0, by: -1) {
            var flake = snowFlakes[i]
            if !flake.isShed {
                activeCount += 1
                if activeCount > desiredSnow && flake.y < 10 {
                    snowFlakes.remove(at: i)
                    continue
                }
            }
            let prevY = flake.y
            flake.phase += flake.swayFreq * dt
            let depthSpeed = flake.depth == 2 ? 1.35 : (flake.depth == 1 ? 1.0 : 0.68)
            var pushX = sin(flake.phase) * flake.swayAmp + currentWindX * 0.42 * depthSpeed

            if cursorInteraction, let pointer, !reduceMotion {
                let dx = flake.x - Double(pointer.x)
                let dy = flake.y - Double(pointer.y)
                let distSq = dx * dx + dy * dy
                if distSq < 92 * 92 && distSq > 1 {
                    let dist = sqrt(distSq)
                    let strength = (1.0 - dist / 92.0) * 140.0
                    let pointerPush = min(220.0, max(-220.0, Double(pointerVelocity.dx) * 0.35))
                    flake.vx += ((dx / dist) * strength + pointerPush) * dt * 2.5
                }
            }
            flake.vx *= max(0, 1.0 - dt * 3.0)
            pushX += flake.vx

            flake.x += pushX * motionScale * dt
            flake.y += flake.speed * motionScale * dt

            var landed = false
            if !flake.isShed && !activeShelves.isEmpty && flake.depth < 2 {
                for id in activeShelves {
                    guard let shelf = shelves[id]?.shelf else { continue }
                    if flake.x >= Double(shelf.minX) + 4 && flake.x <= Double(shelf.maxX) - 4,
                       prevY <= Double(shelf.topY) + 1 && flake.y >= Double(shelf.topY) {
                        addSnowToShelf(id: id, x: flake.x, amount: 1.15 + flake.radius * 0.24)
                        landed = true
                        break
                    }
                }
            }

            if landed || flake.y > h + 24 {
                if flake.isShed || activeCount > desiredSnow {
                    snowFlakes.remove(at: i)
                } else {
                    snowFlakes[i] = makeSnowFlake(width: w, height: h, initialSpread: false, nearCamera: nearCameraDepth)
                }
                continue
            }

            if flake.x < -30 { flake.x = w + 25 }
            else if flake.x > w + 30 { flake.x = -25 }
            snowFlakes[i] = flake
        }

        // ── Autumn Leaves ─────────────────────────────────────────────────────
        let desiredLeaves = Int((mix.leaves * 56.0 * budget).rounded())
        while fallingLeaves.count < desiredLeaves {
            fallingLeaves.append(makeLeaf(width: w, height: h, initialSpread: true, nearCamera: nearCameraDepth))
        }
        for i in stride(from: fallingLeaves.count - 1, through: 0, by: -1) {
            var leaf = fallingLeaves[i]
            let prevY = leaf.y
            leaf.phase += leaf.swayFreq * dt
            leaf.tumblePhase += leaf.tumbleSpeed * dt
            leaf.spinAngle += leaf.spinSpeed * (0.5 + mix.wind) * motionScale * dt

            let flutterX = sin(leaf.phase) * leaf.swayAmp
            let windPush = currentWindX * (0.48 + leaf.depth * 0.32)

            if cursorInteraction, let pointer, !reduceMotion {
                let dx = leaf.x - Double(pointer.x)
                let dy = leaf.y - Double(pointer.y)
                let distSq = dx * dx + dy * dy
                if distSq < 110 * 110 && distSq > 1 {
                    let dist = sqrt(distSq)
                    let strength = (1.0 - dist / 110.0) * 190.0
                    let pointerPush = min(260.0, max(-260.0, Double(pointerVelocity.dx) * 0.45))
                    leaf.vx += ((dx / dist) * strength + pointerPush) * dt * 3.0
                    leaf.vyBonus = min(40, leaf.vyBonus + (dy / dist) * strength * dt * 0.6)
                }
            }
            leaf.vx *= max(0, 1.0 - dt * 2.4)
            leaf.vyBonus *= max(0, 1.0 - dt * 2.0)

            leaf.x += (flutterX + windPush + leaf.vx) * motionScale * dt
            leaf.y += (leaf.speed + cos(leaf.phase * 1.3) * 10.0 + leaf.vyBonus) * motionScale * dt

            var landed = false
            if !activeShelves.isEmpty && leaf.depth < 1.65 {
                for id in activeShelves {
                    guard let acc = shelves[id] else { continue }
                    let shelf = acc.shelf
                    let maxLeavesOnShelf = max(2, min(14, Int(shelf.width / 46)))
                    if acc.settledLeaves.count < maxLeavesOnShelf,
                       leaf.x >= Double(shelf.minX) + 10 && leaf.x <= Double(shelf.maxX) - 10,
                       prevY <= Double(shelf.topY) + 2 && leaf.y >= Double(shelf.topY),
                       rng.nextUnit() < 0.62 {
                        var updated = acc
                        updated.settledLeaves.append(SettledLeaf(
                            offsetX: leaf.x - Double(shelf.minX),
                            size: leaf.size * 0.88,
                            angle: rng.range(-0.34, 0.34),
                            kind: leaf.kind,
                            colorIndex: leaf.colorIndex,
                            age: 0
                        ))
                        shelves[id] = updated
                        landed = true
                        break
                    }
                }
            }

            if landed || leaf.y > h + 30 {
                if fallingLeaves.count > desiredLeaves {
                    fallingLeaves.remove(at: i)
                } else {
                    fallingLeaves[i] = makeLeaf(width: w, height: h, initialSpread: false, nearCamera: nearCameraDepth)
                }
                continue
            }

            if leaf.x < -40 { leaf.x = w + 35 }
            else if leaf.x > w + 40 { leaf.x = -35 }
            fallingLeaves[i] = leaf
        }

        // ── Sun Dust Motes ────────────────────────────────────────────────────
        let desiredMotes = Int((mix.sunlight * 30.0 * budget).rounded())
        while dustMotes.count < desiredMotes {
            dustMotes.append(SunMote(
                x: rng.range(0, w),
                y: rng.range(0, h * 0.85),
                radius: rng.range(1.1, 2.7),
                speedY: rng.range(-5.5, 6.5),
                phase: rng.range(0, .pi * 2),
                opacity: rng.range(0.14, 0.42)
            ))
        }
        if dustMotes.count > desiredMotes {
            dustMotes.removeLast(dustMotes.count - desiredMotes)
        }
        for i in dustMotes.indices {
            dustMotes[i].phase += dt * 0.7
            dustMotes[i].x += (sin(dustMotes[i].phase) * 9.0 + currentWindX * 0.12) * motionScale * dt
            dustMotes[i].y += dustMotes[i].speedY * motionScale * dt
            if dustMotes[i].y < -10 { dustMotes[i].y = h * 0.85 }
            if dustMotes[i].y > h * 0.90 { dustMotes[i].y = -5 }
            if dustMotes[i].x < -10 { dustMotes[i].x = w + 10 }
            if dustMotes[i].x > w + 10 { dustMotes[i].x = -10 }
        }

        // ── Wind Wisps ────────────────────────────────────────────────────────
        let desiredWisps = mix.wind >= 0.40 ? Int(((mix.wind - 0.35) * 14.0 * budget).rounded()) : 0
        while windWisps.count < desiredWisps {
            windWisps.append(WindWisp(
                x: rng.range(-200, w),
                y: rng.range(40, h - 60),
                length: rng.range(90, 210),
                speed: rng.range(240, 420),
                opacity: rng.range(0.05, 0.12),
                curve: rng.range(-12, 12)
            ))
        }
        if windWisps.count > desiredWisps {
            windWisps.removeLast(windWisps.count - desiredWisps)
        }
        for i in windWisps.indices {
            windWisps[i].x += windWisps[i].speed * (0.5 + mix.wind * 0.8) * motionScale * dt
            if windWisps[i].x > w + 220 {
                windWisps[i].x = -windWisps[i].length - rng.range(40, 220)
                windWisps[i].y = rng.range(30, h - 60)
            }
        }

        // Age wetness, gentle snow melt when snow stops, and settled leaf lifetimes.
        for id in Array(shelves.keys) {
            guard var acc = shelves[id] else { continue }
            if mix.rain < 0.05 {
                acc.wetLevel = max(0, acc.wetLevel - dt * 0.16)
            } else {
                acc.wetLevel = max(0, acc.wetLevel - dt * 0.03)
            }
            if mix.snow < 0.05 {
                var anySnow = false
                for b in acc.snowHeights.indices where acc.snowHeights[b] > 0 {
                    acc.snowHeights[b] = max(0, acc.snowHeights[b] - dt * 1.4)
                    if acc.snowHeights[b] > 0.05 { anySnow = true }
                }
                if !anySnow { acc.snowHeights = Array(repeating: 0, count: acc.snowHeights.count) }
            }
            for leafIdx in stride(from: acc.settledLeaves.count - 1, through: 0, by: -1) {
                acc.settledLeaves[leafIdx].age += dt
                if mix.leaves < 0.05 && acc.settledLeaves[leafIdx].age > 8 {
                    let removed = acc.settledLeaves.remove(at: leafIdx)
                    releaseLeaf(removed, from: acc.shelf)
                }
            }
            shelves[id] = acc
        }
    }

    private mutating func reconcileShelves(_ incoming: [WeatherWindowShelf], mix: DynamicWeatherMix, snowEnabled: Bool) {
        let incomingMap = Dictionary(uniqueKeysWithValues: incoming.map { ($0.id, $0) })

        // Shed snow and release leaves from shelves that vanished or moved significantly.
        for (id, existing) in Array(shelves) {
            guard let updated = incomingMap[id] else {
                shedAccumulation(existing)
                shelves.removeValue(forKey: id)
                continue
            }
            let moved = abs(updated.topY - existing.shelf.topY) > 3.5
                || abs(updated.minX - existing.shelf.minX) > 4.0
                || abs(updated.maxX - existing.shelf.maxX) > 4.0
            if moved {
                shedAccumulation(existing)
                let count = max(2, Int(ceil(Double(updated.width) / Self.snowBucketWidth)))
                shelves[id] = ShelfAccumulation(
                    shelf: updated,
                    snowHeights: Array(repeating: 0, count: count),
                    wetLevel: 0
                )
            } else {
                var refreshed = existing
                refreshed.shelf = updated
                shelves[id] = refreshed
            }
        }

        // Add brand-new shelves.
        for shelf in incoming where shelves[shelf.id] == nil {
            let count = max(2, Int(ceil(Double(shelf.width) / Self.snowBucketWidth)))
            shelves[shelf.id] = ShelfAccumulation(
                shelf: shelf,
                snowHeights: Array(repeating: 0, count: count)
            )
        }
    }

    private mutating func shedAccumulation(_ acc: ShelfAccumulation) {
        // Turn snow piles into falling puffs when a window moves or closes.
        if snowFlakes.count < 260 {
            for (index, height) in acc.snowHeights.enumerated() where height >= 1.5 && rng.nextUnit() < 0.35 {
                let x = Double(acc.shelf.minX) + Double(index) * Self.snowBucketWidth
                snowFlakes.append(SnowFlake(
                    x: x,
                    y: Double(acc.shelf.topY) - height * 0.5,
                    radius: rng.range(1.6, 3.0),
                    speed: rng.range(60, 120),
                    depth: 1,
                    phase: rng.range(0, .pi * 2),
                    swayFreq: rng.range(1.2, 2.2),
                    swayAmp: rng.range(6, 18),
                    opacity: rng.range(0.55, 0.85),
                    vx: rng.range(-25, 25),
                    isShed: true
                ))
            }
        }
        // Release settled leaves so they flutter away naturally.
        for leaf in acc.settledLeaves {
            releaseLeaf(leaf, from: acc.shelf)
        }
    }

    private mutating func releaseLeaf(_ leaf: SettledLeaf, from shelf: WeatherWindowShelf) {
        fallingLeaves.append(FallingLeaf(
            x: Double(shelf.minX) + leaf.offsetX,
            y: Double(shelf.topY) + 1,
            size: leaf.size / 0.88,
            speed: rng.range(48, 86),
            depth: 1.0,
            phase: rng.range(0, .pi * 2),
            swayFreq: rng.range(1.4, 2.4),
            swayAmp: rng.range(18, 40),
            spinAngle: leaf.angle,
            spinSpeed: rng.range(-2.2, 2.2),
            tumblePhase: rng.range(0, .pi * 2),
            tumbleSpeed: rng.range(1.2, 2.8),
            kind: leaf.kind,
            colorIndex: leaf.colorIndex,
            vx: rng.range(-30, 30),
            vyBonus: 12
        ))
    }

    private mutating func addSnowToShelf(id: Int64, x: Double, amount: Double) {
        guard var acc = shelves[id], !acc.snowHeights.isEmpty else { return }
        let idx = min(acc.snowHeights.count - 1, max(0, Int((x - Double(acc.shelf.minX)) / Self.snowBucketWidth)))
        acc.snowHeights[idx] = min(Self.maxSnowHeight, acc.snowHeights[idx] + amount)
        if idx > 0 { acc.snowHeights[idx - 1] = min(Self.maxSnowHeight, acc.snowHeights[idx - 1] + amount * 0.42) }
        if idx + 1 < acc.snowHeights.count {
            acc.snowHeights[idx + 1] = min(Self.maxSnowHeight, acc.snowHeights[idx + 1] + amount * 0.42)
        }
        // Subtle neighbor diffusion creates soft scalloped snowdrifts instead of sharp spikes.
        if acc.snowHeights.count >= 3 {
            let left = idx > 0 ? acc.snowHeights[idx - 1] : acc.snowHeights[idx]
            let right = idx + 1 < acc.snowHeights.count ? acc.snowHeights[idx + 1] : acc.snowHeights[idx]
            let avg = (left + acc.snowHeights[idx] * 2 + right) / 4.0
            acc.snowHeights[idx] = min(Self.maxSnowHeight, avg)
        }
        shelves[id] = acc
    }

    private mutating func makeRainDrop(width: Double, height: Double, initialSpread: Bool, nearCamera: Bool) -> RainDrop {
        let depthRoll = rng.nextUnit()
        let depth = (nearCamera && depthRoll > 0.84) ? rng.range(0.85, 1.0) : rng.range(0.18, 0.72)
        let length = 11.0 + depth * 22.0
        return RainDrop(
            x: rng.range(-40, width + 40),
            y: initialSpread ? rng.range(-length, height) : -rng.range(length, length + 80),
            length: length,
            speed: 520.0 + depth * 490.0,
            depth: depth,
            opacity: 0.16 + depth * 0.38
        )
    }

    private mutating func makeSplash(x: Double, y: Double, scale: Double) -> RainSplash {
        RainSplash(
            x: x,
            y: y,
            age: 0,
            lifetime: rng.range(0.18, 0.30),
            scale: scale,
            vx1: rng.range(-26, -8),
            vx2: rng.range(8, 26)
        )
    }

    private mutating func makeSnowFlake(width: Double, height: Double, initialSpread: Bool, nearCamera: Bool) -> SnowFlake {
        let roll = rng.nextUnit()
        let depth: Double
        let radius: Double
        let speed: Double
        let opacity: Double
        if nearCamera && roll > 0.86 {
            depth = 2
            radius = rng.range(5.8, 11.2)
            speed = rng.range(68, 112)
            opacity = rng.range(0.24, 0.44)
        } else if roll > 0.45 {
            depth = 1
            radius = rng.range(2.0, 3.6)
            speed = rng.range(38, 66)
            opacity = rng.range(0.55, 0.86)
        } else {
            depth = 0
            radius = rng.range(1.1, 2.0)
            speed = rng.range(20, 38)
            opacity = rng.range(0.32, 0.56)
        }
        return SnowFlake(
            x: rng.range(-20, width + 20),
            y: initialSpread ? rng.range(-12, height) : -rng.range(8, 42),
            radius: radius,
            speed: speed,
            depth: depth,
            phase: rng.range(0, .pi * 2),
            swayFreq: rng.range(0.7, 1.8),
            swayAmp: rng.range(10, 32),
            opacity: opacity
        )
    }

    private mutating func makeLeaf(width: Double, height: Double, initialSpread: Bool, nearCamera: Bool) -> FallingLeaf {
        let roll = rng.nextUnit()
        let depth = (nearCamera && roll > 0.84) ? rng.range(1.4, 1.85) : rng.range(0.65, 1.25)
        return FallingLeaf(
            x: rng.range(-30, width + 30),
            y: initialSpread ? rng.range(-24, height) : -rng.range(18, 64),
            size: rng.range(10.0, 16.5) * (0.78 + depth * 0.22),
            speed: rng.range(34, 68) * (0.75 + depth * 0.25),
            depth: depth,
            phase: rng.range(0, .pi * 2),
            swayFreq: rng.range(0.85, 1.9),
            swayAmp: rng.range(22, 54),
            spinAngle: rng.range(0, .pi * 2),
            spinSpeed: rng.range(-1.9, 1.9),
            tumblePhase: rng.range(0, .pi * 2),
            tumbleSpeed: rng.range(1.1, 2.6),
            kind: LeafKind.allCases[rng.int(LeafKind.allCases.count)],
            colorIndex: rng.int(6)
        )
    }
}
