import CoreGraphics

struct WeatherRoofImpact: Equatable {
    let windowID: Int
    let point: CGPoint
}

enum WeatherContactPhysics {
    static func firstImpact(from previous: CGPoint, to next: CGPoint,
                            on buildings: [WeatherBuilding]) -> WeatherRoofImpact? {
        let fall = previous.y - next.y
        guard fall > 0 else { return nil }
        var earliest: CGFloat = 2
        var hit: WeatherRoofImpact?
        for building in buildings {
            let time = (previous.y - building.topY) / fall
            guard time >= 0, time <= 1, time < earliest else { continue }
            let x = previous.x + (next.x - previous.x) * time
            guard building.visibleRoofSpans.contains(where: { $0.contains(x) }) else { continue }
            hit = WeatherRoofImpact(windowID: building.windowID, point: CGPoint(x: x, y: building.topY))
            earliest = time
        }
        return hit
    }
}

struct WeatherRoofDeposit: Equatable {
    static let binCount = 24

    // Position is relative to the window, so neither moving it nor changing z-order recreates the deposit.
    private(set) var levels = Array(repeating: CGFloat.zero, count: Self.binCount)
    private(set) var total: CGFloat = 0

    static func fraction(at index: Int) -> CGFloat { (CGFloat(index) + 0.5) / CGFloat(binCount) }

    mutating func collect(_ amount: CGFloat, at fraction: CGFloat) {
        let center = Int(min(0.999, max(0, fraction)) * CGFloat(Self.binCount))
        for index in max(0, center - 1)...min(Self.binCount - 1, center + 1) {
            let next = min(1, levels[index] + amount * (index == center ? 1 : 0.26))
            total += next - levels[index]
            levels[index] = next
        }
    }

    mutating func take(at index: Int, limit: CGFloat) -> CGFloat {
        let removed = min(levels[index], limit)
        levels[index] -= removed
        total = max(0, total - removed)
        return removed
    }

    mutating func drainRain(wind: CGFloat) -> (left: CGFloat, right: CGFloat) {
        guard total > 0.002 else { return (0, 0) }
        let ridge = min(0.8, max(0.2, 0.5 - wind * 0.26))
        var next = levels
        var left: CGFloat = 0
        var right: CGFloat = 0
        for index in levels.indices {
            let amount = levels[index]
            let flow = amount * 0.35
            next[index] -= flow + amount * 0.035
            let target = index + (Self.fraction(at: index) < ridge ? -1 : 1)
            if levels.indices.contains(target) {
                next[target] += flow
            } else if target < 0 {
                left += flow
            } else {
                right += flow
            }
        }
        levels = next.map { min(1, max(0, $0)) }
        total = levels.reduce(0, +)
        return (left, right)
    }

    func level(at fraction: CGFloat) -> CGFloat {
        let index = min(CGFloat(Self.binCount - 1), max(0, fraction * CGFloat(Self.binCount) - 0.5))
        let lower = Int(index)
        let upper = min(Self.binCount - 1, lower + 1)
        return levels[lower] + (levels[upper] - levels[lower]) * (index - CGFloat(lower))
    }
}
